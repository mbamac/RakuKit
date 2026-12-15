// `Lock` for code that runs as one task: `Lock.new`, `.lock`, `.unlock`,
// `.protect` and `.raku`. Raku code runs on the one thread of the interpreter, and
// until tasks exist nothing else can hold a lock, so taking one always
// succeeds at once and `.protect` simply runs its code. The lock is
// reentrant, as the real one is. `.condition` stays with the stand-in of
// the type (`StubTypes`) and fails with `X::NYI`.

import RakuKitCore

enum Locks {
	static let typeName = "Lock"

	// Installed last, so that the native functions registered before keep
	// their numbers. The type is the stand-in `StubTypes` declares, which
	// keeps its number too.
	static func install(into runtime: inout Runtime) {
		guard let type = runtime.findType(named: typeName) else {
			return
		}
		runtime.addMethod("new", to: type, lockNew)
		runtime.addMethod("lock", to: type) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try lockSelf(&runtime, arguments, "lock")
		}
		runtime.addMethod("unlock", to: type) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try lockSelf(&runtime, arguments, "unlock")
		}
		runtime.addMethod("protect", to: type, lockProtect)
		runtime.addMethod("raku", to: type, lockRaku)
	}

	// `.raku`: a lock shows as the call that makes one, as `.gist` does; the
	// type object as its name. `Mu.raku` writes out only instances of
	// classes, and the type of a lock is none.
	static func lockRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let name = runtime.typeName(of: invocant)
		return runtime.heap.makeStr(runtime.heap.isDefined(invocant) ? "\(name).new" : name)
	}

	// `Lock.new`: a lock nobody holds.
	static func lockNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		return .object(runtime.heap.allocate(type: runtime.heap.typeID(of: invocant)))
	}

	// `.lock` and `.unlock` of a lock: nothing waits, and the lock comes
	// back.
	static func lockSelf(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.heap.isDefined(invocant) else {
			throw Support.typeObjectInvocant(&runtime, method, typeName, invocant)
		}
		return invocant
	}

	// `.protect(&code)`: what the code gives, called without arguments
	// while the lock is held.
	static func lockProtect(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.heap.isDefined(invocant), arguments.count == 2,
			Trees.isCallable(runtime, runtime.heap.decont(arguments[1]))
		else {
			var shown: [String] = []
			var index = 1
			while index < arguments.count {
				let content = runtime.heap.decont(arguments[index])
				shown.append("\(runtime.typeName(of: content)):\(runtime.heap.isDefined(content) ? "D" : "U")")
				index += 1
			}
			let definite = runtime.heap.isDefined(invocant) ? "D" : "U"
			throw runtime.raise(
				.multiNoMatch,
				"Cannot resolve caller protect(\(runtime.typeName(of: invocant)):\(definite): \(shown.joined(separator: ", ")));"
					+ " none of these signatures matches:\n    (Lock:D $:: &code, *%_)")
		}
		return try runtime.call(arguments[1])
	}
}
