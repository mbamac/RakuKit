// String operators without an instruction of their own: `prefix:<~>`, the
// string comparisons, repetition and the string bitwise infixes.

import Foundation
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
		// Repetition has no identity: an undefined target of `x=` is an
		// error. The bitwise infixes of `~|` and `~^` start from the empty
		// string; `~&` has nothing to start from.
		runtime.registerRoutine("infix:<x>", infixRepeat)
		runtime.registerRoutine("infix:<~|>", infixStringOr, identity: .string(""))
		runtime.registerRoutine("infix:<~&>", infixStringAnd)
		runtime.registerRoutine("infix:<~^>", infixStringXor, identity: .string(""))
	}

	// The texts of both operands. Each is copied out as a Swift string, so
	// nothing on the heap has to survive the second coercion.
	static func texts(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String) throws(Raise) -> (String, String) {
		try Support.expect(2, arguments, name, &runtime)
		let left = try Support.operandText(&runtime, arguments[0])
		let right = try Support.operandText(&runtime, arguments[1])
		return (left, right)
	}

	static func prefixTilde(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "prefix:<~>", &runtime)
		if Support.isMuTypeObject(runtime, arguments[0]) {
			throw Support.noCandidateForMu(&runtime, "prefix:<~>")
		}
		let value = runtime.heap.decont(arguments[0])
		// Only an exact `Str` is returned as it is: an allomorph also holds
		// a string, but its result has to be a plain `Str`.
		if runtime.heap.isStr(value) && runtime.heap.typeID(of: value) == .str {
			return value
		}
		// The operator is the call of `Stringy`, which calls `Str` unless
		// the class says otherwise: the answer of a method of the program
		// is handed on as it is, even when it is no string. A string of a
		// derived type is asked only for its `Str`.
		if !runtime.heap.isStr(value), let answer = try Support.ownAnswer(&runtime, "Stringy", of: value) {
			return answer
		}
		if let answer = try Support.ownAnswer(&runtime, "Str", of: value) {
			return answer
		}
		if runtime.heap.isStr(value), !Allomorphs.isAllomorph(runtime, value), !runtime.isEnumerationValue(value) {
			// An instance of a class derived from `Str` is its own text.
			return value
		}
		return runtime.heap.makeStr(try runtime.stringify(value))
	}

	// Strings compare by code points of their canonical composition, which
	// is the order of Swift's `String` comparison operators; equality is
	// canonical equivalence.

	static func infixEq(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		// Two buffers are equal when their bytes are; they have no text.
		if arguments.count == 2, let same = BufferForms.sameBytes(runtime, arguments[0], arguments[1]) {
			return .bool(same)
		}
		let (left, right) = try texts(&runtime, arguments, "infix:<eq>")
		return .bool(left == right)
	}

	static func infixNe(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 2, let same = BufferForms.sameBytes(runtime, arguments[0], arguments[1]) {
			return .bool(!same)
		}
		do {
			let (left, right) = try texts(&runtime, arguments, "infix:<ne>")
			return .bool(left != right)
		} catch {
			// With a junction among the operands the answer is the
			// negation of `eq` as a whole: a truth value, not a junction
			// of negations.
			guard let each = try runtime.autothreaded(infixEq, arguments) else {
				throw Raise()
			}
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			return .bool(!(try runtime.truth(of: runtime.heap.keep(each))))
		}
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

	// MARK: Repetition

	// The longest string, in graphemes, the repetition builds.
	static let maxGraphemes: UInt64 = 4_294_967_295

	/// The number of repetitions an operand asks for, as a machine integer
	/// below which nothing is repeated: anything under 1 comes back as 0.
	///
	/// A `Bool` counts as itself, a number is truncated toward zero, an
	/// object of a class is asked for its `Int`, and a string or a type
	/// object goes through its numeric value. A count that does not fit in
	/// 64 bits is an error, as is infinity.
	static func repeatCount(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> Int64 {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		// An `Int` object that fits 64 bits is one a role was mixed into.
		var value = runtime.heap.plainInt(try Support.operandNumber(&runtime, operand, by: "Int"))
		runtime.heap.protect(value)
		if value.isBool {
			return value.boolValue ? 1 : 0
		}
		if !value.isInt && runtime.heap.isRational(value) {
			let parts = runtime.rationalParts(of: value)
			runtime.heap.protect(parts.numerator)
			runtime.heap.protect(parts.denominator)
			if runtime.intIsZero(parts.denominator) {
				throw Support.divisionByZero(&runtime, dividend: nil, numerator: nil, "when calling .Int on Rational")
			}
			// A negative fraction truncates to zero or below, so it asks for
			// no repetition at all; a non-negative one truncates to its floor.
			if runtime.intSign(parts.numerator) < 0 {
				return 0
			}
			value = runtime.intFloorDivide(parts.numerator, parts.denominator)
			runtime.heap.protect(value)
		} else if !value.isInt && !runtime.heap.isInteger(value) {
			let number = value.numValue
			if number.isNaN {
				throw runtime.raise(.numericCannotConvert, "Cannot convert NaN to Int")
			}
			if number == .infinity {
				throw runtime.raise(.notYetImplemented, "Cat object not yet implemented. Sorry.")
			}
			if number == -.infinity {
				throw runtime.raise(.numericCannotConvert, "Cannot convert -Inf to Int")
			}
			guard let whole = runtime.intFromNum(number) else {
				throw runtime.raise(.numericCannotConvert, "Cannot convert \(number) to Int")
			}
			value = whole
			runtime.heap.protect(value)
		}
		if value.isInt {
			return max(value.intValue, 0)
		}
		// A big Int: report the width of its magnitude, with the sign bit
		// not counted.
		let view = runtime.heap.bigIntView(value)
		let top = view.limbs[view.count - 1]
		let width = 64 * (view.count - 1) + (64 - top.leadingZeroBitCount)
		throw runtime.raise(
			.adHoc,
			"Cannot unbox \(width) bit wide bigint into native integer. Did you mix int and Int or literals?"
		)
	}

	static func infixRepeat(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let answer = try runtime.fewOperands(arguments, "infix:<x>", identity: nil, single: .text) {
			return answer
		}
		try Support.expect(2, arguments, "infix:<x>", &runtime)
		let text = normalizedComposition(try Support.operandText(&runtime, arguments[0]))
		let count = try repeatCount(&runtime, arguments[1])
		if count < 1 || text.isEmpty {
			return runtime.heap.makeStr("")
		}
		// Checked before anything is built: the limit is on the length in
		// graphemes of the result.
		let graphemes = UInt64(text.count)
		let (total, overflow) = graphemes.multipliedReportingOverflow(by: UInt64(count))
		if overflow || total > maxGraphemes {
			if graphemes == 1 {
				throw runtime.raise(
					.adHoc,
					"Repeat count (\(count)) cannot be greater than max allowed number of graphemes \(maxGraphemes)"
				)
			}
			throw runtime.raise(
				.adHoc,
				"Can't repeat string, required number of graphemes (\(graphemes) * \(count)) greater than max allowed of \(maxGraphemes)"
			)
		}
		let repeated = String(repeating: text, count: Int(count))
		// Where one copy meets the next, marks of one character can come
		// together and need their canonical order again.
		if text.unicodeScalars.allSatisfy({ $0.isASCII }) {
			return runtime.heap.makeStr(repeated)
		}
		return runtime.heap.makeStr(normalizedComposition(repeated))
	}

	// MARK: Bitwise infixes

	enum BitwiseStringOperation {
		case or, and, xor
	}

	/// The canonical composition of a text: the form the bitwise infixes
	/// read and the form they return.
	static func normalizedComposition(_ text: String) -> String {
		text.precomposedStringWithCanonicalMapping
	}

	// The operation runs on the code points of the composed forms, not on
	// grapheme clusters. `~&` is as long as the shorter operand; `~|` and
	// `~^` are as long as the longer one, whose tail is copied unchanged.
	// A result outside the code space, or a surrogate, cannot be a string
	// and is an error at creation, whichever operator made it.
	static func bitwise(
		_ operation: BitwiseStringOperation,
		_ name: String,
		_ runtime: inout Runtime,
		_ arguments: Arguments
	) throws(Raise) -> Value {
		let (leftText, rightText) = try texts(&runtime, arguments, name)
		let left = normalizedComposition(leftText).unicodeScalars.map { $0.value }
		let right = normalizedComposition(rightText).unicodeScalars.map { $0.value }
		let shared = min(left.count, right.count)
		var result: [UInt32] = []
		result.reserveCapacity(operation == .and ? shared : max(left.count, right.count))
		for index in 0..<shared {
			switch operation {
			case .or: result.append(left[index] | right[index])
			case .and: result.append(left[index] & right[index])
			case .xor: result.append(left[index] ^ right[index])
			}
		}
		if operation != .and {
			if left.count > shared {
				result.append(contentsOf: left[shared...])
			} else if right.count > shared {
				result.append(contentsOf: right[shared...])
			}
		}
		var scalars = String.UnicodeScalarView()
		for code in result {
			if code > 0x10FFFF {
				throw runtime.raise(
					.adHoc,
					"chr codepoint \(code) (0x\(String(code, radix: 16, uppercase: true))) is out of bounds"
				)
			}
			guard let scalar = Unicode.Scalar(code) else {
				throw runtime.raise(
					.adHoc,
					"Error encoding UTF-8 string: could not encode Unicode Surrogate codepoint \(code) (0x\(String(code, radix: 16, uppercase: true)))"
				)
			}
			scalars.append(scalar)
		}
		return runtime.heap.makeStr(normalizedComposition(String(scalars)))
	}

	// Fewer than two operands, as a reduction passes them: the identity of
	// the operator, or the one operand as it is.
	static func infixStringOr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let answer = try runtime.fewOperands(arguments, "infix:<~|>", identity: .string(""), single: .itself) {
			return answer
		}
		return try bitwise(.or, "infix:<~|>", &runtime, arguments)
	}

	static func infixStringAnd(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let answer = try runtime.fewOperands(arguments, "infix:<~&>", identity: nil, single: .itself) {
			return answer
		}
		return try bitwise(.and, "infix:<~&>", &runtime, arguments)
	}

	static func infixStringXor(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let answer = try runtime.fewOperands(arguments, "infix:<~^>", identity: .string(""), single: .itself) {
			return answer
		}
		return try bitwise(.xor, "infix:<~^>", &runtime, arguments)
	}
}
