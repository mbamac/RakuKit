// `===`: whether two values are the same thing.

import RakuKitCore

enum ValueIdentity {
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("infix:<===>", infixIdentical)
	}

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func installWhich(into runtime: inout Runtime) {
		runtime.addMethod("WHICH", to: .mu, muWhich)
	}

	// `.WHICH`: the text of the identity of the invocant, the one a hash
	// that keeps its keys as objects keys it by. A range is a value, told
	// by its type and the text that makes it.
	static func muWhich(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.isRange(invocant) {
			let text = try RangeForms.text(&runtime, invocant.ref)
			return runtime.heap.makeStr(runtime.typeName(of: invocant) + "|" + text)
		}
		if invocant.isNum {
			// Shown by its text, which tells `0e0` from `-0e0` too.
			return runtime.heap.makeStr("Num|" + (try runtime.stringify(invocant)))
		}
		return runtime.heap.makeStr(try runtime.identityText(of: invocant))
	}

	// With fewer than two operands nothing can differ.
	static func infixIdentical(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count < 2 {
			return .bool(true)
		}
		try Support.expect(2, arguments, "infix:<===>", &runtime)
		// A junction is compared through each of its values, even with
		// itself.
		if runtime.isJunction(arguments[0]) {
			throw runtime.junctionRefused(arguments[0])
		}
		if runtime.isJunction(arguments[1]) {
			throw runtime.junctionRefused(arguments[1])
		}
		// A class with a method `WHICH` of its own says what its objects
		// are the same as.
		if let answer = try runtime.identityThroughMethod(arguments[0], arguments[1]) {
			return .bool(answer)
		}
		return .bool(identical(&runtime, arguments[0], arguments[1]))
	}

	/// Two values are identical when they are the same object, or when both
	/// are values of the same type with the same content: numbers, strings,
	/// allomorphs, rationals and versions compare by what they hold, not by
	/// where they live.
	/// Types differ for `1 === 1.0` and `1 === True`; a `Num` compares its
	/// bits, so `0e0` and `-0e0` differ while every NaN is identical.
	static func identical(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) -> Bool {
		let a = runtime.heap.decont(lhs)
		let b = runtime.heap.decont(rhs)
		if a.isNum && b.isNum {
			if a.numValue.isNaN && b.numValue.isNaN {
				return true
			}
			return a.numValue.bitPattern == b.numValue.bitPattern
		}
		if a == b {
			return true
		}
		guard a.holdsReference && b.holdsReference else {
			return false
		}
		guard runtime.heap.typeID(of: a) == runtime.heap.typeID(of: b) else {
			return false
		}
		let leftIsType = Support.isTypeObject(runtime, a)
		let rightIsType = Support.isTypeObject(runtime, b)
		if leftIsType || rightIsType {
			return false
		}
		if runtime.heap.isStr(a) && runtime.heap.isStr(b) {
			guard runtime.heap.string(of: a) == runtime.heap.string(of: b) else {
				return false
			}
			// An allomorph is also its number: `IntStr.new(1, "x")` and
			// `IntStr.new(2, "x")` differ.
			if Allomorphs.isAllomorph(runtime, a) && Allomorphs.isAllomorph(runtime, b) {
				return identical(&runtime, Allomorphs.numericPart(runtime, a), Allomorphs.numericPart(runtime, b))
			}
			return true
		}
		if Versions.isVersion(runtime, a) && Versions.isVersion(runtime, b) {
			return Versions.identical(runtime, a, b)
		}
		// A range is a value: two with the same ends are one.
		if runtime.isRange(a) && runtime.isRange(b) {
			return RangeMethods.identical(&runtime, a, b)
		}
		if runtime.heap.isBigInt(a) && runtime.heap.isBigInt(b) {
			return runtime.intCompare(a, b) == 0
		}
		if runtime.heap.isRational(a) && runtime.heap.isRational(b) {
			let x = runtime.rationalParts(of: a)
			let y = runtime.rationalParts(of: b)
			if runtime.intCompare(x.numerator, y.numerator) != 0 {
				return false
			}
			return runtime.intCompare(x.denominator, y.denominator) == 0
		}
		return false
	}
}
