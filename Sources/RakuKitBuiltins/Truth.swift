// `.Bool`, `.so`, `.not` and the loose-precedence truth operators `so` and
// `not`.

import RakuKitCore

enum Truth {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("Bool", to: .mu, muBool)
		runtime.addMethod("so", to: .mu, muSo)
		runtime.addMethod("not", to: .mu, muNot)
		runtime.registerRoutine("prefix:<so>", prefixSo)
		runtime.registerRoutine("prefix:<not>", prefixNot)
	}

	// `Mu.Bool`. The runtime decides the truth of numbers, strings and type
	// objects itself without calling a method, so those go through it; any
	// other object is true when defined. Asking the runtime about such an
	// object would call this method again. An `Int` object (a big number,
	// or a small one in an object of a derived type such as `Order`) is a
	// number to the runtime too.
	static func muBool(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if invocant.holdsReference && !runtime.heap.isStr(invocant) && !runtime.heap.isBigInt(invocant)
			&& !Support.isTypeObject(runtime, invocant)
		{
			return .bool(true)
		}
		return .bool(try runtime.truth(of: invocant))
	}

	// `.so` and `.not`: the truth of the invocant, and its opposite.
	static func muSo(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "so", &runtime)
		return .bool(try runtime.truth(of: arguments[0]))
	}

	static func muNot(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "not", &runtime)
		return .bool(!(try runtime.truth(of: arguments[0])))
	}

	static func prefixSo(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "prefix:<so>", &runtime)
		return .bool(try runtime.truth(of: arguments[0]))
	}

	static func prefixNot(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "prefix:<not>", &runtime)
		return .bool(!(try runtime.truth(of: arguments[0])))
	}
}
