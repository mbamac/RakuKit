// The routines of operators that compiled code evaluates in place: the
// short-circuit operators, exclusive or, and assignment. Code calls them
// only through their names (`infix:<&&>(…)`, `&infix:<||>`), with every
// operand already evaluated; an operand that is code stands for a thunk
// (`reachedOperand`). Also the Boolean operators `?|`, `?&`, `?^`,
// and `not` and `so` as routines.

import RakuKitCore

enum OperatorRoutines {
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("infix:<=>", infixAssign)
		runtime.registerRoutine("infix:<&&>", infixAnd)
		runtime.registerRoutine("infix:<and>", infixAnd)
		runtime.registerRoutine("infix:<||>", infixOr)
		runtime.registerRoutine("infix:<or>", infixOr)
		runtime.registerRoutine("infix:<//>", infixDefinedOr)
		runtime.registerRoutine("infix:<^^>", infixExclusiveOr)
		runtime.registerRoutine("infix:<xor>", infixExclusiveOr)
		runtime.registerRoutine("infix:<?|>", infixTruthOr)
		runtime.registerRoutine("infix:<?&>", infixTruthAnd)
		runtime.registerRoutine("infix:<?^>", infixTruthXor)
		runtime.registerRoutine("prefix:<?^>", prefixTruthNot)
		runtime.registerRoutine("not", routineNot)
		runtime.registerRoutine("so", routineSo)
	}

	// `infix:<=>(target, value)`: assigns the value to the container
	// passed first and gives the container.
	static func infixAssign(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "infix:<=>", &runtime)
		try runtime.assign(runtime.heap.decont(arguments[1]), to: arguments[0])
		return arguments[0]
	}

	// The operand at an index, without its container. Called as a routine,
	// a short-circuit operator stands in for the thunk the operator form
	// makes: an operand that is code is called without arguments when it is
	// reached. With two operands that is only the second; with more, every
	// one (`firstIsCalled`) or every one after the first. A lone operand is
	// given back as it is. The result is kept alive until the caller's
	// scope closes.
	static func reachedOperand(
		_ runtime: inout Runtime, _ arguments: Arguments, _ index: Int, firstIsCalled: Bool
	) throws(Raise) -> Value {
		let operand = runtime.heap.decont(arguments[index])
		let called = arguments.count == 2 ? index == 1 : arguments.count > 2 && (index > 0 || firstIsCalled)
		guard called, Trees.isCallable(runtime, operand) else {
			return operand
		}
		let result = try runtime.call(operand)
		return runtime.heap.keep(runtime.heap.decont(result))
	}

	// `&&` and `and`: the first false operand, else the last; `True`
	// without operands.
	static func infixAnd(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var index = 0
		while index < arguments.count {
			let operand = try reachedOperand(&runtime, arguments, index, firstIsCalled: true)
			if index == arguments.count - 1 {
				return operand
			}
			if !(try runtime.truth(of: operand)) {
				return operand
			}
			index += 1
		}
		return .bool(true)
	}

	// `||` and `or`: the first true operand, else the last; `False`
	// without operands.
	static func infixOr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var index = 0
		while index < arguments.count {
			let operand = try reachedOperand(&runtime, arguments, index, firstIsCalled: true)
			if index == arguments.count - 1 {
				return operand
			}
			if try runtime.truth(of: operand) {
				return operand
			}
			index += 1
		}
		return .bool(false)
	}

	// `//`: the first defined operand, else the last; `Any` without
	// operands.
	static func infixDefinedOr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var index = 0
		while index < arguments.count {
			let operand = try reachedOperand(&runtime, arguments, index, firstIsCalled: true)
			if index == arguments.count - 1 || runtime.heap.isDefined(operand) {
				return operand
			}
			index += 1
		}
		return .object(runtime.core.anyObject)
	}

	// `^^` and `xor`: the only true operand; `Nil` as soon as a second one
	// is true; the last operand when none is; `False` without operands.
	static func infixExclusiveOr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 0 {
			return .bool(false)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var chosen = runtime.heap.decont(arguments[0])
		var chosenIsTrue = try runtime.truth(of: chosen)
		var index = 1
		while index < arguments.count {
			let operand = try reachedOperand(&runtime, arguments, index, firstIsCalled: false)
			index += 1
			if try runtime.truth(of: operand) {
				if chosenIsTrue {
					return runtime.nilValue
				}
				chosen = operand
				chosenIsTrue = true
			} else if !chosenIsTrue {
				chosen = operand
			}
		}
		return chosen
	}

	// `?|`, `?&`, `?^`: the truth of the operands combined, always a
	// `Bool`. Without operands they are `False`, `True` and `False`.
	static func infixTruthOr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var result = false
		var index = 0
		while index < arguments.count {
			if try runtime.truth(of: arguments[index]) {
				result = true
			}
			index += 1
		}
		return .bool(result)
	}

	static func infixTruthAnd(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var result = true
		var index = 0
		while index < arguments.count {
			if !(try runtime.truth(of: arguments[index])) {
				result = false
			}
			index += 1
		}
		return .bool(result)
	}

	static func infixTruthXor(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var result = false
		var index = 0
		while index < arguments.count {
			if try runtime.truth(of: arguments[index]) {
				result = !result
			}
			index += 1
		}
		return .bool(result)
	}

	static func prefixTruthNot(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "prefix:<?^>", &runtime)
		return .bool(!(try runtime.truth(of: arguments[0])))
	}

	// `not(…)` and `so(…)` written as calls.
	static func routineNot(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "not", &runtime)
		return .bool(!(try runtime.truth(of: arguments[0])))
	}

	static func routineSo(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "so", &runtime)
		return .bool(try runtime.truth(of: arguments[0]))
	}
}
