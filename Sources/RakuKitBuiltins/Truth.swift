// `.Bool`, `.so`, `.not` and the loose-precedence truth operators `so` and
// `not`.

import RakuKitCore

enum Truth {
	static func install(into runtime: inout Runtime) {
		let defined = runtime.symbols.intern("defined")
		runtime.addMethod("Bool", to: .mu) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try muBool(&runtime, arguments, defined: defined)
		}
		runtime.addMethod("so", to: .mu, muSo)
		runtime.addMethod("not", to: .mu, muNot)
		runtime.registerRoutine("prefix:<so>", prefixSo)
		runtime.registerRoutine("prefix:<not>", prefixNot)
	}

	// `Mu.Bool`. The runtime decides the truth of numbers, strings and type
	// objects itself without calling a method, so those go through it; any
	// other object is true when defined, which a class can answer with a
	// method `defined` of its own. Asking the runtime about such an
	// object would call this method again. An `Int` object (a big number,
	// or a small one in an object of a derived type such as `Order`) is a
	// number to the runtime too.
	//
	// `defined` is the symbol of that name, found once when the method is
	// installed: every condition on an object comes through here.
	static func muBool(_ runtime: inout Runtime, _ arguments: Arguments, defined: Symbol) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if invocant.holdsReference && !runtime.heap.isStr(invocant) && !runtime.heap.isBigInt(invocant)
			&& !Support.isTypeObject(runtime, invocant)
		{
			if runtime.isNumBox(invocant) {
				// An instance of a class derived from `Num` is as true as
				// its number.
				return .bool(runtime.plainNum(invocant).numValue != 0)
			}
			guard runtime.findMethod(defined, on: invocant).kind == .code else {
				return .bool(true)
			}
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let answer = runtime.heap.keep(try runtime.callMethod(defined, on: invocant))
			return .bool(try runtime.truth(of: answer))
		}
		// A string or an integer of a class is told here by what it holds:
		// asked about it, the runtime would ask for the method `Bool` of
		// the class again, which may have come here.
		if runtime.heap.isStr(invocant) {
			return .bool(!runtime.heap.string(of: invocant).isEmpty)
		}
		if runtime.heap.isBigInt(invocant) {
			return .bool(runtime.heap.bigIntView(invocant).count != 0)
		}
		if Support.isTypeObject(runtime, invocant), !runtime.isFailure(invocant) {
			return .bool(false)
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
