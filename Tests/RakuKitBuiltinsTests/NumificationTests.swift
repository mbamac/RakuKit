// `.Numeric` of strings and of the other core types, and numeric coercion
// through the operators of the core.
//
// Expected values and messages come from running the language, not from the
// code under test; scripts/vectors/builtins-vectors.raku reproduces them.

import RakuKitCore
import Testing

/// A string and the number it converts to, or the failure.
struct NumifyCase: Sendable, CustomTestStringConvertible {
	let source: String
	let expected: Expected

	init(_ source: String, _ expected: Expected) {
		self.source = source
		self.expected = expected
	}

	var testDescription: String { "\(source.debugDescription) -> \(expected.testDescription)" }
}

// The reasons of the language's numification failures.
private let mustBeginWithDigits = "base-10 number must begin with valid digits or '.'"
private let trailingCharacters = "trailing characters after number"
private let radixPointNeedsDigits = "radix point must be followed by one or more valid digits"
private let exponentNeedsInteger = "'E' or 'e' must be followed by decimal (base-10) integer"

/// The `Failure` a string that is not a number gives (it is thrown only when
/// it is used): the reason, and the string as given with `<HERE>` where
/// reading stopped.
private func notANumber(_ reason: String, _ marked: String) -> Expected {
	.failureMessage(
		"X::Str::Numeric",
		"Cannot convert string to number: \(reason) in '\(marked)' (indicated by <HERE>)"
	)
}

/// Strings that convert to a number. An integer form gives an `Int`; an
/// exponent gives a `Num`; white space around the number is ignored.
let numifyValueCases: [NumifyCase] = [
	// Prefixes in any of the four bases.
	NumifyCase("0x0a", .int(10)),
	NumifyCase("0xA", .int(10)),
	NumifyCase("0b1010", .int(10)),
	NumifyCase("0o6", .int(6)),
	NumifyCase("0d13", .int(13)),
	NumifyCase("-0x0a", .int(-10)),
	NumifyCase("-0b101", .int(-5)),
	NumifyCase("0x7FFFFFFFFFFFFFFF", .int(Int64.max)),
	// Underscores between digits, and one after a prefix.
	NumifyCase("1_000", .int(1000)),
	NumifyCase("0_1", .int(1)),
	NumifyCase("0x_a", .int(10)),
	NumifyCase("0x0a_b", .int(171)),
	// Plain decimal integers, signs and white space.
	NumifyCase("12", .int(12)),
	NumifyCase("+12", .int(12)),
	NumifyCase("-12", .int(-12)),
	NumifyCase("\u{2212}5", .int(-5)),
	NumifyCase("0", .int(0)),
	NumifyCase("-0", .int(0)),
	NumifyCase("00", .int(0)),
	NumifyCase("010", .int(10)),
	NumifyCase(" 12 ", .int(12)),
	NumifyCase("\t12\n", .int(12)),
	NumifyCase(" 0x0a", .int(10)),
	NumifyCase("0x0a ", .int(10)),
	// A number written with its radix: digits of any case, a sign before
	// the colon, underscores between digits. An "e" is a digit in radix 16.
	NumifyCase(":16<FF>", .int(255)),
	NumifyCase("-:16<FF>", .int(-255)),
	NumifyCase("+:16<FF>", .int(255)),
	NumifyCase(" :2<1_01> ", .int(5)),
	NumifyCase(":36<Zz>", .int(1295)),
	NumifyCase(":0016<FF>", .int(255)),
	NumifyCase(":16<F_F>", .int(255)),
	NumifyCase(":16<1e3>", .int(483)),
	// Empty and blank strings are zero.
	NumifyCase("", .int(0)),
	NumifyCase(" ", .int(0)),
	// Digits of other scripts.
	NumifyCase("\u{661}\u{662}", .int(12)),
	// The limits of a 64-bit integer.
	NumifyCase("9223372036854775807", .int(Int64.max)),
	NumifyCase("-9223372036854775808", .int(Int64.min)),
	// An exponent makes a Num.
	NumifyCase("1e3", .num(1000)),
	NumifyCase("1E3", .num(1000)),
	NumifyCase("1e+3", .num(1000)),
	NumifyCase("1e3 ", .num(1000)),
	NumifyCase("1e-3", .num(0.001)),
	NumifyCase("2.5E-2", .num(0.025)),
	NumifyCase("1.5e3", .num(1500)),
	NumifyCase("1e3_0", .num(1e30)),
	// Infinity and not-a-number.
	NumifyCase("Inf", .num(Double.infinity)),
	NumifyCase("+Inf", .num(Double.infinity)),
	NumifyCase("-Inf", .num(-Double.infinity)),
	NumifyCase("Inf ", .num(Double.infinity)),
	NumifyCase("NaN", .nan),
]

/// Strings that are not numbers: the failure carries the position where
/// reading stopped, counted in the string as given.
let numifyFailureCases: [NumifyCase] = [
	NumifyCase("abc", notANumber(mustBeginWithDigits, "<HERE>abc")),
	NumifyCase("inf", notANumber(mustBeginWithDigits, "<HERE>inf")),
	NumifyCase("True", notANumber(mustBeginWithDigits, "<HERE>True")),
	NumifyCase("_1", notANumber(mustBeginWithDigits, "<HERE>_1")),
	NumifyCase("- 12", notANumber(mustBeginWithDigits, "-<HERE> 12")),
	NumifyCase("--1", notANumber(mustBeginWithDigits, "-<HERE>-1")),
	NumifyCase("+-1", notANumber(mustBeginWithDigits, "+<HERE>-1")),
	NumifyCase("-NaN", notANumber(mustBeginWithDigits, "-<HERE>NaN")),
	NumifyCase("+NaN", notANumber(mustBeginWithDigits, "+<HERE>NaN")),
	NumifyCase("12abc", notANumber(trailingCharacters, "12<HERE>abc")),
	NumifyCase("  12abc ", notANumber(trailingCharacters, "  12<HERE>abc ")),
	NumifyCase("1 2", notANumber(trailingCharacters, "1<HERE> 2")),
	NumifyCase("1__000", notANumber(trailingCharacters, "1<HERE>__000")),
	NumifyCase("1_e3", notANumber(trailingCharacters, "1<HERE>_e3")),
	NumifyCase("0X0a", notANumber(trailingCharacters, "0<HERE>X0a")),
	NumifyCase("0xa_", notANumber(trailingCharacters, "0xa<HERE>_")),
	NumifyCase("0x", notANumber("base-16 number must begin with valid digits or '.'", "0x<HERE>")),
	NumifyCase("0b", notANumber("base-2 number must begin with valid digits or '.'", "0b<HERE>")),
	NumifyCase("0b2", notANumber("base-2 number must begin with valid digits or '.'", "0b<HERE>2")),
	NumifyCase("0o8", notANumber("base-8 number must begin with valid digits or '.'", "0o<HERE>8")),
	NumifyCase("0d", notANumber(mustBeginWithDigits, "0d<HERE>")),
	NumifyCase("5.", notANumber(radixPointNeedsDigits, "5.<HERE>")),
	NumifyCase("1.e3", notANumber(radixPointNeedsDigits, "1.<HERE>e3")),
	NumifyCase("1e", notANumber(exponentNeedsInteger, "1e<HERE>")),
	NumifyCase("1e_3", notANumber(exponentNeedsInteger, "1e<HERE>_3")),
]

/// Integers that do not fit in 64 bits give a big integer, exact whatever
/// the base the digits are written in.
let numifyBigIntCases: [NumifyCase] = [
	NumifyCase("9223372036854775808", .bigInt("9223372036854775808")),
	NumifyCase("-9223372036854775809", .bigInt("-9223372036854775809")),
	NumifyCase("99999999999999999999", .bigInt("99999999999999999999")),
	NumifyCase("99999999999999999999999", .bigInt("99999999999999999999999")),
	NumifyCase("-99999999999999999999999", .bigInt("-99999999999999999999999")),
	NumifyCase("1_000_000_000_000_000_000_000", .bigInt("1000000000000000000000")),
	NumifyCase("0xFFFFFFFFFFFFFFFF", .bigInt("18446744073709551615")),
	NumifyCase("0o2000000000000000000000", .bigInt("18446744073709551616")),
	NumifyCase(":16<FFFFFFFFFFFFFFFFFF>", .bigInt("4722366482869645213695")),
	NumifyCase("  12345678901234567890123456789012345678901234567890  ", .bigInt("12345678901234567890123456789012345678901234567890")),
	// A number that comes back into 64 bits is a plain Int.
	NumifyCase("-0x8000000000000000", .int(Int64.min)),
]

/// Forms whose value is a `Rat`: a decimal point, in any base, or two
/// integers around a slash. The fraction is reduced, a denominator of any
/// size is kept, and a zero denominator is allowed.
let numifyRatCases: [NumifyCase] = [
	NumifyCase("1.5", .rat("3", "2")),
	NumifyCase(".5", .rat("1", "2")),
	NumifyCase("+.5", .rat("1", "2")),
	NumifyCase("-.5", .rat("-1", "2")),
	NumifyCase("  1.5  ", .rat("3", "2")),
	NumifyCase("1_000.5", .rat("2001", "2")),
	NumifyCase("1.0", .rat("1", "1")),
	NumifyCase("0.0", .rat("0", "1")),
	NumifyCase("-0.0", .rat("0", "1")),
	NumifyCase("1.10", .rat("11", "10")),
	NumifyCase("123456789012345678901234567890.5", .rat("246913578024691357802469135781", "2")),
	NumifyCase("0.1234567890123456789012345", .rat("246913578024691357802469", "2000000000000000000000000")),
	NumifyCase("\u{663}.\u{665}", .rat("7", "2")),
	NumifyCase("1/2", .rat("1", "2")),
	NumifyCase("1/3", .rat("1", "3")),
	NumifyCase("-1/3", .rat("-1", "3")),
	NumifyCase("2/4", .rat("1", "2")),
	NumifyCase("1/0", .rat("1", "0")),
	NumifyCase("0/0", .rat("0", "0")),
	NumifyCase("-1/0", .rat("-1", "0")),
	NumifyCase("0x1.8", .rat("3", "2")),
	NumifyCase("0b1.1", .rat("3", "2")),
	NumifyCase("0x1F.8", .rat("63", "2")),
	NumifyCase(":16<FF.8>", .rat("511", "2")),
	NumifyCase(":16<0.1>", .rat("1", "16")),
	NumifyCase(":10<1.5>", .rat("3", "2")),
	NumifyCase(":3<0.1>", .rat("1", "3")),
	// A quotient with an exponent is a Num.
	NumifyCase("1/3e0", .num(1.0 / 3.0)),
	NumifyCase(".5e1", .num(5)),
	NumifyCase("1.5e0", .num(1.5)),
	NumifyCase("1e400", .num(Double.infinity)),
]

/// Strings with a sign on the denominator or a fractional part on one side of
/// the slash are not numbers; a quotient takes two plain integers.
let numifyBadQuotientCases: [NumifyCase] = [
	NumifyCase("3/-2", .failureOf("X::Str::Numeric")),
	NumifyCase("-3/-2", .failureOf("X::Str::Numeric")),
	NumifyCase("+3/-2", .failureOf("X::Str::Numeric")),
	NumifyCase("3.0/2", .failureOf("X::Str::Numeric")),
	NumifyCase("3/2.0", .failureOf("X::Str::Numeric")),
	NumifyCase("1/3x", notANumber(trailingCharacters, "1/3<HERE>x")),
	NumifyCase("1.2.3", notANumber(trailingCharacters, "1.2<HERE>.3")),
	NumifyCase("0x1p4", notANumber(trailingCharacters, "0x1<HERE>p4")),
	NumifyCase("\u{221E}", notANumber(mustBeginWithDigits, "<HERE>\u{221E}")),
]

/// A core type whose type object is converted to a number.
struct NumericTypeObjectCase: Sendable, CustomTestStringConvertible {
	let name: String
	let type: TypeID
	/// The number of the conversion: `Num` gives a `Num` zero, the others an
	/// `Int` zero.
	let zero: Expected

	init(_ name: String, _ type: TypeID, _ zero: Expected) {
		self.name = name
		self.type = type
		self.zero = zero
	}

	var testDescription: String { name }
}

let numericTypeObjects: [NumericTypeObjectCase] = [
	NumericTypeObjectCase("Mu", .mu, .int(0)),
	NumericTypeObjectCase("Any", .any, .int(0)),
	NumericTypeObjectCase("Cool", .cool, .int(0)),
	NumericTypeObjectCase("Int", .int, .int(0)),
	NumericTypeObjectCase("Num", .num, .num(0)),
	NumericTypeObjectCase("Str", .str, .int(0)),
]

struct NumificationTests {
	/// Runs `.Numeric` on each string and expects its result, in one runtime.
	private func expectNumeric(_ cases: [NumifyCase], _ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		for numifyCase in cases {
			let source = rootedText(&runtime, numifyCase.source)
			let reply = callMethodNamed(&runtime, "Numeric", on: source)
			let matches = reply.matches(numifyCase.expected)
			#expect(matches, "\(numifyCase.testDescription); got \(reply)")
		}
		let errors = sink.standardError
		#expect(errors.isEmpty)
	}

	// MARK: Strings

	@Test("Str.Numeric reads numbers", arguments: HeapMode.allCases)
	func strNumericReadsNumbers(_ mode: HeapMode) throws {
		try expectNumeric(numifyValueCases, mode)
	}

	@Test("Str.Numeric of a non-number fails with the position of the first bad character", arguments: HeapMode.allCases)
	func strNumericFailsForNonNumbers(_ mode: HeapMode) throws {
		try expectNumeric(numifyFailureCases, mode)
	}

	@Test("Str.Numeric of an integer beyond 64 bits is a big Int", arguments: HeapMode.allCases)
	func strNumericGivesBigInts(_ mode: HeapMode) throws {
		try expectNumeric(numifyBigIntCases, mode)
	}

	@Test("Str.Numeric of a fraction is a Rat, reduced and without a limit on the denominator", arguments: HeapMode.allCases)
	func strNumericGivesRats(_ mode: HeapMode) throws {
		try expectNumeric(numifyRatCases, mode)
	}

	@Test("Str.Numeric rejects a quotient that is not two plain integers, and other malformed forms", arguments: HeapMode.allCases)
	func strNumericRejectsBadQuotients(_ mode: HeapMode) throws {
		try expectNumeric(numifyBadQuotientCases, mode)
	}

	// MARK: Other types

	@Test("Int.Numeric and Num.Numeric return the number itself", arguments: HeapMode.allCases)
	func numbersAreTheirOwnNumeric(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let intReply = callMethodNamed(&runtime, "Numeric", on: Value.int(-3))
		let numReply = callMethodNamed(&runtime, "Numeric", on: Value.num(2.5))
		let negativeZero = callMethodNamed(&runtime, "Numeric", on: Value.num(-0.0))
		#expect(intReply.matches(.int(-3)), "got \(intReply)")
		#expect(numReply.matches(.num(2.5)), "got \(numReply)")
		#expect(negativeZero.matches(.num(-0.0)), "got \(negativeZero)")
		let errors = sink.standardError
		#expect(errors.isEmpty)
	}

	@Test("Bool.Numeric is 1 for True and 0 for False, as an Int", arguments: HeapMode.allCases)
	func boolNumericIsAnInt(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let trueReply = callMethodNamed(&runtime, "Numeric", on: Value.bool(true))
		let falseReply = callMethodNamed(&runtime, "Numeric", on: Value.bool(false))
		#expect(trueReply.matches(.int(1)), "got \(trueReply)")
		#expect(falseReply.matches(.int(0)), "got \(falseReply)")
		let errors = sink.standardError
		#expect(errors.isEmpty)
	}

	@Test("Nil.Numeric is zero with a warning on the error channel", arguments: HeapMode.allCases)
	func nilNumericIsZeroWithWarning(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let nilValue = runtime.nilValue
		let reply = callMethodNamed(&runtime, "Numeric", on: nilValue)
		#expect(reply.matches(.int(0)), "got \(reply)")
		let errors = sink.standardError
		let output = sink.standardOutput
		#expect(errors.hasPrefix("Use of Nil in numeric context\n"))
		#expect(output.isEmpty)
	}

	private func expectTypeObjectNumeric(_ typeCase: NumericTypeObjectCase, _ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let value = typeObjectValue(&runtime, typeCase.type)
		let reply = callMethodNamed(&runtime, "Numeric", on: value)
		#expect(reply.matches(typeCase.zero), "got \(reply)")
		let errors = sink.standardError
		let output = sink.standardOutput
		#expect(errors.hasPrefix(undefinedNumericWarning(typeCase.name)))
		#expect(output.isEmpty)
	}

	@Test("a type object is zero in numeric context, with a warning", arguments: HeapMode.allCases, numericTypeObjects)
	func typeObjectNumericIsZeroWithWarning(_ mode: HeapMode, _ typeCase: NumericTypeObjectCase) throws {
		try expectTypeObjectNumeric(typeCase, mode)
	}

	// The type object of Bool has no Numeric in the language: converting it
	// is an error, not a zero.
	@Test("Numeric of the Bool type object fails", arguments: HeapMode.allCases)
	func boolTypeObjectNumericFails(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let value = typeObjectValue(&runtime, .bool)
		let reply = callMethodNamed(&runtime, "Numeric", on: value)
		let fault = reply.fault
		#expect(fault?.typeName == "X::Multi::NoMatch", "got \(reply)")
		#expect(fault?.message.hasPrefix("Cannot resolve caller Numeric(Bool:U: )") == true, "got \(reply)")
	}

	@Test("a defined object without a Numeric method cannot be converted", arguments: HeapMode.allCases)
	func instanceWithoutNumericFails(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let type = try runtime.defineType(name: "Counter", parents: [.any])
		let instance = makeInstance(&runtime, of: type)
		let reply = callMethodNamed(&runtime, "Numeric", on: instance)
		let fault = reply.fault
		#expect(fault?.typeName == "X::Multi::NoMatch", "got \(reply)")
		#expect(fault?.message.hasPrefix("Cannot resolve caller Numeric(Counter:D: )") == true, "got \(reply)")
	}

	// MARK: Through the operators of the core

	@Test("numeric operators convert strings through Str.Numeric", arguments: HeapMode.allCases, coercionCases)
	func operatorsConvertStrings(_ mode: HeapMode, _ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, mode)
	}
}

let coercionCases: [RoutineCase] = [
	RoutineCase("infix:<+>", [.text("0b1010"), .int(1)], .int(11)),
	RoutineCase("infix:<*>", [.text("0o6"), .text("0b10")], .int(12)),
	RoutineCase("infix:<+>", [.text("3"), .text("4")], .int(7)),
	RoutineCase("infix:<+>", [.bool(true), .int(1)], .int(2)),
	RoutineCase("infix:<+>", [.text("1e3"), .int(1)], .num(1001)),
	RoutineCase("infix:<==>", [.text("0"), .text("0")], .bool(true)),
	RoutineCase("infix:<!=>", [.text("0"), .text("0")], .bool(false)),
	RoutineCase("infix:<+>", [.text("12abc"), .int(1)], .exceptionMessage(
		"X::Str::Numeric",
		"Cannot convert string to number: trailing characters after number in '12<HERE>abc' (indicated by <HERE>)"
	)),
	RoutineCase("infix:<+>", [.text("abc"), .int(1)], .exception("X::Str::Numeric")),
]
