// The operators the virtual machine has instructions for: their complete
// semantics, callable as routines, and the pattern for adding more.

/// The operators of the core, as native functions.
///
/// This file is the pattern for built-in routines: operators and functions
/// that compiled code calls by name.
///
/// **A routine without an instruction** (most of them: `abs`, `say`,
/// `infix:<+|>`, `infix:<eq>`) is one native function and one registration:
///
/// ```swift
/// static func prefixNot(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
/// 	try expect(1, arguments, "prefix:<!>", &runtime)
/// 	return .bool(!(try runtime.truth(of: arguments[0])))
/// }
/// …
/// runtime.registerRoutine("prefix:<!>", prefixNot)
/// ```
///
/// The compiler finds the routine with `findRoutine` and emits a native
/// call. The rules of ``CoreMethods`` apply unchanged: arguments are rooted
/// by the caller, values the function creates and keeps across an
/// allocation are protected in a scope, failure is a thrown `Raise`. Unlike
/// a method's invocant, *every* argument of a routine can be a container:
/// read values with `runtime.heap.decont(_:)`.
///
/// A module outside the core (the built-in library) offers one public
/// function, `installBuiltins(into: inout Runtime)`, that makes all its
/// `registerRoutine` and `addMethod` calls. Whoever creates the runtime
/// calls it right after `Runtime.init`; there is no global list of
/// built-ins.
///
/// **A routine with an inline path** has, in addition, an opcode. The rule
/// that keeps the two honest: *the native function is the definition, the
/// instruction is a shortcut*. The case in the loop handles the operand
/// kinds worth handling inline (two small `Int`s, two `Num`s) and for
/// everything else, overflow included, calls the same Swift function the
/// routine is registered with. To add one:
///
/// 1. write the full semantics as a function here (`arithmetic`, `compare`
///    and `concat` are the examples) and register its routine in
///    `installCoreOperators`;
/// 2. add the opcode to `Opcode` with its operand shape;
/// 3. add the case to the loop in `Execute.swift`: inline path first, then
///    the call of the function from step 1;
/// 4. have the benchmark guard measured before and after — a new case
///    changes the code of the whole loop.
///
/// Coercions go through methods, as the language defines them: an operand
/// that is not a number is asked for `.Numeric`, one that is not a string
/// for `.Str`. An operator therefore learns a new type when that type gets
/// the method, not by growing a case here.
enum CoreOperators {
	enum Arithmetic {
		case add, sub, mul, mod
	}

	enum Relation {
		case equal, less, lessOrEqual, greater, greaterOrEqual
	}

	// Two operands after numeric coercion.
	enum NumericPair {
		case ints(Int64, Int64)
		case nums(Double, Double)
	}

	// MARK: Coercion

	// The numeric value of one operand: a small Int or a Num. `Bool` is an
	// `Int` and needs no method call; anything else is asked for `.Numeric`.
	static func numeric(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> Value {
		let value = runtime.heap.decont(operand)
		if value.isInt || value.isNum {
			return value
		}
		if value.isBool {
			return .int(value.boolValue ? 1 : 0)
		}
		if value.isNativeInt {
			return .int(value.intValue)
		}
		if value.isNativeNum {
			return .num(value.numValue)
		}
		let answer = try runtime.callMethod(runtime.names.numeric, on: value)
		let coerced = runtime.heap.decont(answer)
		guard coerced.isInt || coerced.isNum else {
			throw runtime.fail(.invalidOperand, "Numeric of \(runtime.typeName(of: value)) returned \(runtime.typeName(of: coerced)), which the interpreter cannot compute with yet")
		}
		return coerced
	}

	static func numericPair(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> NumericPair {
		// Both results are immediate values, so the first needs no
		// protection while the second is coerced. Once a coercion can
		// return a heap object (a big Int), the first result has to be
		// protected across the second call.
		let left = try numeric(&runtime, lhs)
		let right = try numeric(&runtime, rhs)
		if left.isInt && right.isInt {
			return .ints(left.intValue, right.intValue)
		}
		let leftNum = left.isInt ? Double(left.intValue) : left.numValue
		let rightNum = right.isInt ? Double(right.intValue) : right.numValue
		return .nums(leftNum, rightNum)
	}

	// The text of one operand: a string as it is, anything else through
	// its `.Str` method.
	static func string(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> String {
		let value = runtime.heap.decont(operand)
		if runtime.heap.isStr(value) {
			return runtime.heap.string(of: value)
		}
		let answer = try runtime.callMethod(runtime.names.str, on: value)
		let coerced = runtime.heap.decont(answer)
		guard runtime.heap.isStr(coerced) else {
			throw runtime.fail(.invalidOperand, "Str of \(runtime.typeName(of: value)) returned \(runtime.typeName(of: coerced)) instead of a Str")
		}
		return runtime.heap.string(of: coerced)
	}

	// MARK: Semantics

	// The remainder with the sign of the divisor. The divisor is neither 0
	// nor -1: the first has no remainder, the second overflows the hardware
	// operation for the smallest Int.
	@inline(__always)
	static func flooredRemainder(_ dividend: Int64, _ divisor: Int64) -> Int64 {
		let remainder = dividend % divisor
		return remainder != 0 && (remainder ^ divisor) < 0 ? remainder + divisor : remainder
	}

	/// `+`, `-`, `*` and `%` on any two operands.
	static func arithmetic(_ operation: Arithmetic, _ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Value {
		switch try numericPair(&runtime, lhs, rhs) {
		case .ints(let left, let right):
			let outcome: (partialValue: Int64, overflow: Bool)
			switch operation {
			case .add:
				outcome = left.addingReportingOverflow(right)
			case .sub:
				outcome = left.subtractingReportingOverflow(right)
			case .mul:
				outcome = left.multipliedReportingOverflow(by: right)
			case .mod:
				if right == 0 {
					throw runtime.fail(.divisionByZero, "Attempt to divide \(left) by zero using %")
				}
				return .int(right == -1 ? 0 : flooredRemainder(left, right))
			}
			if outcome.overflow {
				throw runtime.fail(.integerOverflow, "Int overflow in \(left) \(symbol(of: operation)) \(right); big integers are not implemented yet")
			}
			return .int(outcome.partialValue)
		case .nums(let left, let right):
			switch operation {
			case .add:
				return .num(left + right)
			case .sub:
				return .num(left - right)
			case .mul:
				return .num(left * right)
			case .mod:
				if right == 0 {
					// Not a NaN: a remainder by zero is an error for every
					// kind of number.
					throw runtime.fail(.divisionByZero, "Attempt to divide \(describe(left)) by zero using %")
				}
				// The remainder with the sign of the divisor, as for Int.
				return .num(left - (left / right).rounded(.down) * right)
			}
		}
	}

	// A floating-point operand as a message shows it: without a fraction
	// when it has none.
	static func describe(_ number: Double) -> String {
		if number == number.rounded() && abs(number) < 1e15 {
			return String(Int64(number))
		}
		return String(number)
	}

	static func symbol(of operation: Arithmetic) -> String {
		switch operation {
		case .add: return "+"
		case .sub: return "-"
		case .mul: return "*"
		case .mod: return "%"
		}
	}

	/// Unary minus on any operand.
	static func negate(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> Value {
		let value = try numeric(&runtime, operand)
		if value.isInt {
			let (result, overflow) = (0 as Int64).subtractingReportingOverflow(value.intValue)
			if overflow {
				throw runtime.fail(.integerOverflow, "Int overflow in -\(value.intValue); big integers are not implemented yet")
			}
			return .int(result)
		}
		return .num(-value.numValue)
	}

	/// `==`, `<`, `<=`, `>` and `>=` on any two operands; `!=` is the
	/// negation of `==`.
	static func compare(_ relation: Relation, _ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Bool {
		switch try numericPair(&runtime, lhs, rhs) {
		case .ints(let left, let right):
			switch relation {
			case .equal: return left == right
			case .less: return left < right
			case .lessOrEqual: return left <= right
			case .greater: return left > right
			case .greaterOrEqual: return left >= right
			}
		case .nums(let left, let right):
			switch relation {
			case .equal: return left == right
			case .less: return left < right
			case .lessOrEqual: return left <= right
			case .greater: return left > right
			case .greaterOrEqual: return left >= right
			}
		}
	}

	/// `~` on any two operands.
	static func concat(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Value {
		// Both texts are copied out as Swift strings, so nothing on the heap
		// has to survive between the two coercions and the allocation.
		let left = try string(&runtime, lhs)
		let right = try string(&runtime, rhs)
		return runtime.heap.makeStr(left + right)
	}

	/// The truth of any value.
	static func truth(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> Bool {
		let value = runtime.heap.decont(operand)
		if value.isBool {
			return value.boolValue
		}
		if value.isInt || value.isNativeInt {
			return value.intValue != 0
		}
		if value.isNum || value.isNativeNum {
			// A NaN is true: it is not equal to zero.
			return value.numValue != 0
		}
		if value.isNativeUInt {
			return value.uintValue != 0
		}
		if value.isAbsent {
			return false
		}
		if runtime.heap.header(of: value.ref).isTypeObject {
			return false
		}
		if runtime.heap.isStr(value) {
			// Only the empty string is false; "0" is true.
			return !runtime.heap.string(of: value).isEmpty
		}
		let entry = runtime.findMethod(runtime.names.bool, on: value)
		guard entry.isPresent else {
			// A defined object without an opinion is true.
			return true
		}
		let returned = try runtime.callMethod(runtime.names.bool, on: value)
		let answer = runtime.heap.decont(returned)
		guard answer.isBool else {
			throw runtime.fail(.invalidOperand, "Bool of \(runtime.typeName(of: value)) returned \(runtime.typeName(of: answer)) instead of a Bool")
		}
		return answer.boolValue
	}

	/// `++` and `--` on a container.
	///
	/// An undefined content counts as 0, and that 0 is also what the
	/// postfix forms return. A content that is not a number is asked for
	/// `.succ` or `.pred`.
	static func step(_ runtime: inout Runtime, _ target: Value, by delta: Int64, returningOld: Bool) throws(Raise) -> Value {
		guard target.isContainer else {
			throw runtime.fail(.readOnlyAssignment, "Cannot resolve caller \(delta > 0 ? "++" : "--")(\(runtime.typeName(of: target)):D); the argument is not a writable container")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var old = runtime.heap.decont(target)
		let updated: Value
		if !runtime.heap.isDefined(old) {
			old = .int(0)
			updated = .int(delta)
		} else if old.isInt {
			let outcome = old.intValue.addingReportingOverflow(delta)
			if outcome.overflow {
				throw runtime.fail(.integerOverflow, "Int overflow in \(delta > 0 ? "++" : "--") of \(old.intValue); big integers are not implemented yet")
			}
			updated = .int(outcome.partialValue)
		} else if old.isNum {
			updated = .num(old.numValue + Double(delta))
		} else {
			// The old value has to outlive the assignment below, which
			// drops it from the container; the new one is fresh.
			runtime.heap.protect(old)
			let method = delta > 0 ? runtime.names.succ : runtime.names.pred
			let answer = try runtime.callMethod(method, on: old)
			updated = runtime.heap.decont(answer)
			runtime.heap.protect(updated)
		}
		try runtime.assign(updated, to: target)
		return returningOld ? old : updated
	}

	// MARK: Routines

	// Checks the argument count of a routine with a fixed arity.
	static func expect(_ count: Int, _ arguments: Arguments, _ name: String, _ runtime: inout Runtime) throws(Raise) {
		if arguments.count != count {
			throw runtime.fail(.wrongArgumentCount, "\(name) takes \(count) arguments, but got \(arguments.count)")
		}
	}

	static func infixPlus(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(2, arguments, "infix:<+>", &runtime)
		return try arithmetic(.add, &runtime, arguments[0], arguments[1])
	}

	static func infixMinus(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(2, arguments, "infix:<->", &runtime)
		return try arithmetic(.sub, &runtime, arguments[0], arguments[1])
	}

	static func infixTimes(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(2, arguments, "infix:<*>", &runtime)
		return try arithmetic(.mul, &runtime, arguments[0], arguments[1])
	}

	static func infixModulo(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(2, arguments, "infix:<%>", &runtime)
		return try arithmetic(.mod, &runtime, arguments[0], arguments[1])
	}

	static func prefixMinus(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(1, arguments, "prefix:<->", &runtime)
		return try negate(&runtime, arguments[0])
	}

	static func infixConcat(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(2, arguments, "infix:<~>", &runtime)
		return try concat(&runtime, arguments[0], arguments[1])
	}

	static func infixEqual(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(2, arguments, "infix:<==>", &runtime)
		return .bool(try compare(.equal, &runtime, arguments[0], arguments[1]))
	}

	static func infixNotEqual(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(2, arguments, "infix:<!=>", &runtime)
		return .bool(!(try compare(.equal, &runtime, arguments[0], arguments[1])))
	}

	static func infixLess(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(2, arguments, "infix:«<»", &runtime)
		return .bool(try compare(.less, &runtime, arguments[0], arguments[1]))
	}

	static func infixLessOrEqual(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(2, arguments, "infix:«<=»", &runtime)
		return .bool(try compare(.lessOrEqual, &runtime, arguments[0], arguments[1]))
	}

	static func infixGreater(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(2, arguments, "infix:«>»", &runtime)
		return .bool(try compare(.greater, &runtime, arguments[0], arguments[1]))
	}

	static func infixGreaterOrEqual(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(2, arguments, "infix:«>=»", &runtime)
		return .bool(try compare(.greaterOrEqual, &runtime, arguments[0], arguments[1]))
	}

	static func prefixSo(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(1, arguments, "prefix:<?>", &runtime)
		return .bool(try truth(&runtime, arguments[0]))
	}

	static func prefixNot(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(1, arguments, "prefix:<!>", &runtime)
		return .bool(!(try truth(&runtime, arguments[0])))
	}

	static func prefixIncrement(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(1, arguments, "prefix:<++>", &runtime)
		return try step(&runtime, arguments[0], by: 1, returningOld: false)
	}

	static func prefixDecrement(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(1, arguments, "prefix:<-->", &runtime)
		return try step(&runtime, arguments[0], by: -1, returningOld: false)
	}

	static func postfixIncrement(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(1, arguments, "postfix:<++>", &runtime)
		return try step(&runtime, arguments[0], by: 1, returningOld: true)
	}

	static func postfixDecrement(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try expect(1, arguments, "postfix:<-->", &runtime)
		return try step(&runtime, arguments[0], by: -1, returningOld: true)
	}
}

extension Runtime {
	/// Registers the routines of the operators that have instructions.
	/// Called once, when the runtime is created. See ``CoreOperators`` for
	/// the pattern.
	mutating func installCoreOperators() {
		registerRoutine("infix:<+>", CoreOperators.infixPlus)
		registerRoutine("infix:<->", CoreOperators.infixMinus)
		registerRoutine("infix:<*>", CoreOperators.infixTimes)
		registerRoutine("infix:<%>", CoreOperators.infixModulo)
		registerRoutine("prefix:<->", CoreOperators.prefixMinus)
		registerRoutine("infix:<~>", CoreOperators.infixConcat)
		registerRoutine("infix:<==>", CoreOperators.infixEqual)
		registerRoutine("infix:<!=>", CoreOperators.infixNotEqual)
		// A symbol that contains an angle bracket is quoted with « », as
		// the parser derives the name of an operator's routine.
		registerRoutine("infix:«<»", CoreOperators.infixLess)
		registerRoutine("infix:«<=»", CoreOperators.infixLessOrEqual)
		registerRoutine("infix:«>»", CoreOperators.infixGreater)
		registerRoutine("infix:«>=»", CoreOperators.infixGreaterOrEqual)
		registerRoutine("prefix:<?>", CoreOperators.prefixSo)
		registerRoutine("prefix:<!>", CoreOperators.prefixNot)
		registerRoutine("prefix:<++>", CoreOperators.prefixIncrement)
		registerRoutine("prefix:<-->", CoreOperators.prefixDecrement)
		registerRoutine("postfix:<++>", CoreOperators.postfixIncrement)
		registerRoutine("postfix:<-->", CoreOperators.postfixDecrement)
	}

	/// The Raku truth of a value: what `?` and conditions test.
	///
	/// - Throws: ``Raise`` when a `Bool` method of the value fails.
	public mutating func truth(of value: Value) throws(Raise) -> Bool {
		try CoreOperators.truth(&self, value)
	}

	/// The text of a value: a string as it is, anything else through its
	/// `.Str` method.
	///
	/// - Throws: ``Raise`` when the value has no usable `.Str`.
	public mutating func stringify(_ value: Value) throws(Raise) -> String {
		try CoreOperators.string(&self, value)
	}

	/// The numeric value of a value: a small `Int` or a `Num` as it is,
	/// anything else through its `.Numeric` method.
	///
	/// - Throws: ``Raise`` when the value has no usable `.Numeric`.
	public mutating func numify(_ value: Value) throws(Raise) -> Value {
		try CoreOperators.numeric(&self, value)
	}
}
