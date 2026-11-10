// String operators without an instruction of their own: `prefix:<~>` and the
// string comparisons.

import RakuKitCore

enum StringOperators {
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("prefix:<~>", prefixTilde)
		runtime.registerRoutine("infix:<eq>", infixEq)
		runtime.registerRoutine("infix:<ne>", infixNe)
		runtime.registerRoutine("infix:<lt>", infixLt)
		runtime.registerRoutine("infix:<le>", infixLe)
		runtime.registerRoutine("infix:<gt>", infixGt)
		runtime.registerRoutine("infix:<ge>", infixGe)
	}

	// The texts of both operands. Each is copied out as a Swift string, so
	// nothing on the heap has to survive the second coercion.
	static func texts(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String) throws(Raise) -> (String, String) {
		try Support.expect(2, arguments, name, &runtime)
		let left = try runtime.stringify(arguments[0])
		let right = try runtime.stringify(arguments[1])
		return (left, right)
	}

	static func prefixTilde(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "prefix:<~>", &runtime)
		let value = runtime.heap.decont(arguments[0])
		if runtime.heap.isStr(value) {
			return value
		}
		return runtime.heap.makeStr(try runtime.stringify(value))
	}

	// Strings compare by code points of their canonical composition, which
	// is the order of Swift's `String` comparison operators; equality is
	// canonical equivalence.

	static func infixEq(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let (left, right) = try texts(&runtime, arguments, "infix:<eq>")
		return .bool(left == right)
	}

	static func infixNe(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let (left, right) = try texts(&runtime, arguments, "infix:<ne>")
		return .bool(left != right)
	}

	static func infixLt(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let (left, right) = try texts(&runtime, arguments, "infix:<lt>")
		return .bool(left < right)
	}

	static func infixLe(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let (left, right) = try texts(&runtime, arguments, "infix:<le>")
		return .bool(left <= right)
	}

	static func infixGt(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let (left, right) = try texts(&runtime, arguments, "infix:<gt>")
		return .bool(left > right)
	}

	static func infixGe(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let (left, right) = try texts(&runtime, arguments, "infix:<ge>")
		return .bool(left >= right)
	}
}
