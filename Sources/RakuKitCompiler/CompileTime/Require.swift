// Loading a module while a program runs: `require`.
//
// `use` loads its module while the unit that names it is read; `require`
// loads it when the statement is reached. The module is found, compiled
// and run by the same code either way (`CompilerEnvironment.loadModule`):
// the runtime is free while a native routine runs, exactly as it is while
// the parser waits for a `use`. The record of the module is the one every
// `use` reads, so a module is run once for a runtime whichever statement
// asked first.
//
// What the statement declares is declared while the unit is read
// (`CompilerEnvironment.declareRequired`): the name of the module and the
// names in its list are names of the scope from its entry on, and the
// code generated for the statement fills them.

import RakuKitCore
import RakuKitSyntax

extension Compiler {
	/// Gives a runtime the routines `require` is compiled into
	/// (``Runtime/requireRoutineName``,
	/// ``Runtime/requiredSymbolRoutineName``). A unit compiled for a
	/// runtime without them is refused where it says `require`.
	///
	/// A second call on one runtime changes nothing.
	///
	/// - Parameters:
	///   - runtime: The runtime to extend.
	///   - sources: Where the source of a module comes from.
	public static func installRequire(into runtime: inout Runtime, sources: ModuleSources) {
		guard runtime.findRoutine(Runtime.requireRoutineName) == nil else {
			return
		}
		runtime.registerRoutine(Runtime.requireRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Compiler.requireRoutine(&runtime, arguments, sources)
		}
		runtime.registerRoutine(Runtime.requiredSymbolRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Compiler.requiredSymbolRoutine(&runtime, arguments)
		}
	}

	// The name of a module as the code of `require` hands it over: a
	// string, or a type object, which stands for its name.
	static func requiredName(_ value: Value, _ runtime: inout Runtime) throws(Raise) -> String {
		let named = runtime.heap.decont(value)
		if runtime.heap.isStr(named) {
			return runtime.heap.string(of: named)
		}
		if named.isObject, !runtime.heap.isDefined(named) {
			return runtime.types.name(of: runtime.heap.typeID(of: named))
		}
		let feature = "'require' of what is neither the name of a module nor a type"
		throw runtime.raise(.notYetImplemented, "\(feature) not yet implemented. Sorry.", fields: [FaultField("feature", .string(feature))])
	}

	// See `Runtime.requireRoutineName`.
	@inline(never)
	static func requireRoutine(_ runtime: inout Runtime, _ arguments: Arguments, _ sources: ModuleSources) throws(Raise) -> Value {
		try runtime.requireNativeStack()
		guard arguments.count >= 1 else {
			throw runtime.fail(.wrongArgumentCount, "\(Runtime.requireRoutineName) takes at least 1 argument, but got 0")
		}
		let name = try requiredName(arguments[0], &runtime)
		guard ModuleSources.isModuleName(name) else {
			// A path, or anything else that is no name: a module is only
			// loaded by its name.
			let feature = "'require' of the file '\(name)'"
			throw runtime.raise(
				.notYetImplemented, "\(feature) not yet implemented. Sorry.", fields: [FaultField("feature", .string(feature))])
		}
		// The names are read before anything runs: the arguments lie in
		// registers, and strings of the host are what is kept of them.
		var wanted: [String] = []
		var index = 1
		while index < arguments.count {
			let symbol = runtime.heap.decont(arguments[index])
			if runtime.heap.isStr(symbol) {
				wanted.append(runtime.heap.string(of: symbol))
			}
			index += 1
		}
		try loadForRun(name, sources, &runtime)
		if !wanted.isEmpty {
			var exported: Set<String> = []
			for export in runtime.exports(ofModule: name, tags: []) {
				exported.insert(export.name)
			}
			var missing: [String] = []
			for symbol in wanted where !exported.contains(symbol) {
				missing.append(symbol)
			}
			if !missing.isEmpty {
				let listed = missing.joined(separator: ", ")
				throw runtime.raise(
					ExceptionName("X::Import::MissingSymbols"),
					"Trying to import from '\(name)', but the following symbols are missing: \(listed)",
					fields: [FaultField("from", .string(name))])
			}
		}
		guard let module = runtime.loadedModulePackage(named: name) else {
			throw runtime.raise(.internalError, "The module '\(name)' was loaded and has no record")
		}
		return module
	}

	// See `Runtime.requiredSymbolRoutineName`.
	static func requiredSymbolRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 else {
			throw runtime.fail(
				.wrongArgumentCount, "\(Runtime.requiredSymbolRoutineName) takes 2 arguments, but got \(arguments.count)")
		}
		let name = try requiredName(arguments[0], &runtime)
		let wanted = runtime.heap.decont(arguments[1])
		let symbol = runtime.heap.isStr(wanted) ? runtime.heap.string(of: wanted) : ""
		for export in runtime.exports(ofModule: name, tags: []) where export.name == symbol {
			return export.value
		}
		throw runtime.raise(
			ExceptionName("X::Import::MissingSymbols"),
			"Trying to import from '\(name)', but the following symbols are missing: \(symbol)",
			fields: [FaultField("from", .string(name))])
	}

	// Loads a module for a running program: what the loader throws for a
	// module that cannot be found, does not compile or fails while it
	// runs becomes an exception of the program, of the class the error
	// names.
	@inline(never)
	static func loadForRun(_ name: String, _ sources: ModuleSources, _ runtime: inout Runtime) throws(Raise) {
		if case .loaded? = runtime.moduleState(name) {
			// Nothing to compile: the record is the module. A program
			// that had not used the module yet runs its `END` blocks
			// from now on.
			runtime.armModule(name)
			return
		}
		let source = Source("", name: "require")
		var failure: (any Error)?
		withUnsafeMutablePointer(to: &runtime) { (live: UnsafeMutablePointer<Runtime>) in
			let environment = CompilerEnvironment(source: source, liveRuntime: live, sources: sources)
			defer { environment.releaseCompileTimeRoots() }
			do {
				try environment.loadModule(name, at: CompilerEnvironment.Place(position: 0, source: source))
			} catch {
				failure = error
			}
		}
		guard let failure else {
			return
		}
		if failure is CompileTimeExit {
			// The unit of the module ended the program. The status is in
			// the runtime; the exit goes on from here.
			throw runtime.raiseExit(status: runtime.exitStatus ?? 0)
		}
		if let raise = failure as? Raise {
			// A failure of the runtime itself; its description is pending.
			throw raise
		}
		guard let error = failure as? SyntaxError else {
			throw runtime.raise(.internalError, "Loading the module '\(name)' failed: \(failure)")
		}
		if case .adHoc(let payload) = error.kind {
			// What the unit of the module died of, or the report of a
			// unit that does not compile: no error of a compilation the
			// program is in.
			throw runtime.raise(.adHoc, payload)
		}
		var fields: [FaultField] = []
		for field in error.exceptionFields {
			switch field.value {
			case .string(let text):
				fields.append(FaultField(field.name, .string(text)))
			case .integer(let number):
				fields.append(FaultField(field.name, .integer(number)))
			case .boolean(let flag):
				fields.append(FaultField(field.name, .boolean(flag)))
			case .type(let typeName):
				fields.append(FaultField(field.name, .type(typeName)))
			case .number(let text):
				fields.append(FaultField(field.name, .number(text)))
			case .undefined:
				break
			}
		}
		if error.kind == .nestedTooDeep {
			return try raiseTooDeep(error, fields, &runtime)
		}
		throw runtime.raise(ExceptionName(error.typeName), error.message, fields: fields)
	}

	// A module read too deep on the native stack says nothing about a
	// value: native code that takes a failure for "no" has to pass this
	// one on.
	static func raiseTooDeep(_ error: SyntaxError, _ fields: [FaultField], _ runtime: inout Runtime) throws(Raise) {
		throw runtime.raiseExhaustion(ExceptionName(error.typeName), error.message, fields: fields)
	}
}
