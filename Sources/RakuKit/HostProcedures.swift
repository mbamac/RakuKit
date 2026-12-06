// Procedures of the host that a program calls: how one is registered, and
// what happens on the interpreter's thread when the program calls it.
//
// A procedure of the host is a built-in routine of its interpreter: a
// native function that turns the arguments into handles, calls the closure
// of the host and turns its result, or its error, back. While the closure
// runs, the bridge of the thread holds the runtime, so that the closure can
// use the handles it was given: an operation it makes on one runs at once,
// nested in the call the program made, on top of the frames that are
// running. It is the ordinary way native code calls back into the machine,
// with its ordinary limit: nothing can be suspended or resumed across the
// procedure.

import Foundation
import RakuKitCompiler
import RakuKitCore

extension InterpreterCore {
	// What a procedure of the host answered.
	enum HostAnswer {
		case value(RakuValue)
		case failure(any Error)
	}

	// Makes a procedure of the host a routine of the interpreter. Returns
	// the reason when it cannot be done.
	static func register(
		_ name: String,
		_ procedure: @escaping Interpreter.HostProcedure,
		_ bridge: ThreadBridge,
		_ runtime: inout Runtime
	) -> RakuError? {
		guard isIdentifier(name) else {
			return RakuError.invalidArgument("'\(name)' is not a name a routine can have")
		}
		// A name means one thing to every unit compiled from now on: a
		// built-in routine, a procedure registered before, a type, or a
		// routine the program has declared.
		var isTaken = runtime.findRoutine(name) != nil || runtime.findType(named: name) != nil
		if !isTaken {
			isTaken = runtime.exports(ofModule: Compiler.sessionModule).contains { $0.name == name }
		}
		if isTaken {
			return RakuError(typeName: "X::Redeclaration", message: "Redeclaration of routine '\(name)'", line: nil)
		}
		runtime.registerRoutine(name) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try InterpreterCore.callHost(procedure, bridge, &runtime, arguments)
		}
		return nil
	}

	// The native function of every procedure of the host.
	static func callHost(
		_ procedure: Interpreter.HostProcedure,
		_ bridge: ThreadBridge,
		_ runtime: inout Runtime,
		_ arguments: Arguments
	) throws(Raise) -> Value {
		guard let core = bridge.core else {
			throw runtime.raise(.internalError, "A procedure of the host was called without its interpreter")
		}
		let answer = askHost(procedure, core, &runtime, arguments)
		// The handles of the arguments died with the call, unless the
		// procedure kept them; their roots are given back now rather than
		// at the next job, which a long program would make wait.
		bridge.drainReleases(&runtime)
		if bridge.exitIsPending {
			// The program ended itself in a call the procedure made.
			// Whatever the procedure did about it, the program ends.
			bridge.exitIsPending = false
			throw runtime.raiseExit(status: runtime.exitStatus ?? 0)
		}
		switch answer {
		case .value(let result):
			switch materialize(result, in: core, &runtime) {
			case .success(let value):
				return value
			case .failure(let error):
				throw runtime.raise(.adHoc, error.message)
			}
		case .failure(let error):
			throw hostFailure(error, &runtime)
		}
	}

	// Hands the arguments to the closure of the host and lets it run. The
	// arguments reach it as handles to the values without their
	// containers, each a root of its own: the closure may keep them.
	@inline(never)
	static func askHost(
		_ procedure: Interpreter.HostProcedure,
		_ core: InterpreterCore,
		_ runtime: inout Runtime,
		_ arguments: Arguments
	) -> HostAnswer {
		var positional: [RakuValue] = []
		positional.reserveCapacity(arguments.count)
		var index = 0
		while index < arguments.count {
			positional.append(RakuValue(core: core, rooted: rooted(arguments[index], &runtime)))
			index += 1
		}
		// Of several arguments passed under one name the last one counts.
		var named: [String: RakuValue] = [:]
		let namedCount = runtime.namedArgumentCount(of: arguments)
		index = 0
		while index < namedCount {
			let name = runtime.namedArgumentName(at: index, of: arguments)
			let value = runtime.namedArgumentValue(at: index, of: arguments)
			named[name] = RakuValue(core: core, rooted: rooted(value, &runtime))
			index += 1
		}
		let host = Interpreter.HostArguments(positional: positional, named: named)
		let bridge = core.bridge
		let outer = bridge.hostRuntime
		// For the time of the closure the runtime is reached through this
		// pointer alone: by the operations the closure makes on handles.
		return withUnsafeMutablePointer(to: &runtime) { (live: UnsafeMutablePointer<Runtime>) -> HostAnswer in
			bridge.hostRuntime = live
			defer { bridge.hostRuntime = outer }
			do {
				return .value(try procedure(host))
			} catch {
				return .failure(error)
			}
		}
	}

	// The error of a procedure of the host as an exception of the program,
	// thrown where the procedure was called. A `RakuError` keeps its class
	// when the interpreter has an exception class of that name, so the
	// failure of a call the procedure made passes through it unchanged in
	// kind; everything else is an `X::AdHoc` with the description of the
	// error.
	static func hostFailure(_ error: any Error, _ runtime: inout Runtime) -> Raise {
		if let failure = error as? RakuError {
			if let type = runtime.findType(named: failure.typeName), runtime.types.isSubtype(type, of: .exception) {
				return runtime.raise(ExceptionName(failure.typeName), failure.message)
			}
			return runtime.raise(.adHoc, failure.message)
		}
		if let localized = error as? LocalizedError, let description = localized.errorDescription {
			return runtime.raise(.adHoc, description)
		}
		return runtime.raise(.adHoc, String(describing: error))
	}
}
