// `.gist` and `.Str` of the core types: integers, numbers, strings, booleans,
// `Nil` and type objects, and the decimal form of a `Num`.
//
// Expected texts come from running the language, not from the code under
// test; scripts/vectors/builtins-vectors.raku reproduces them.

@testable import RakuKitBuiltins
import RakuKitCore
import Testing

/// A `Num` and the text its `.Str` and `.gist` give.
struct NumFormCase: Sendable, CustomTestStringConvertible {
	let number: Double
	let text: String

	init(_ number: Double, _ text: String) {
		self.number = number
		self.text = text
	}

	var testDescription: String { "\(number) -> \(text)" }
}

/// Forms of `Num`: fixed notation from 1e-4 up to (not including) 1e16,
/// exponent notation with a sign and two digits outside, shortest digits
/// that read back as the same number.
let numFormCases: [NumFormCase] = [
	// Whole numbers print without a fraction.
	NumFormCase(1, "1"),
	NumFormCase(3, "3"),
	NumFormCase(125, "125"),
	NumFormCase(1.5, "1.5"),
	NumFormCase(123_456_789_012_345, "123456789012345"),
	// The upper switching point.
	NumFormCase(1e15, "1000000000000000"),
	NumFormCase(9.99e15, "9990000000000000"),
	NumFormCase(1.5e15, "1500000000000000"),
	NumFormCase(9_999_999_999_999_998, "9999999999999998"),
	NumFormCase(1e16, "1e+16"),
	NumFormCase(1.5e16, "1.5e+16"),
	NumFormCase(-1e16, "-1e+16"),
	// 12345678901234567 itself is not a Double; its nearest neighbour is.
	NumFormCase(12_345_678_901_234_568.0, "1.2345678901234568e+16"),
	NumFormCase(9_223_372_036_854_775_808, "9.223372036854776e+18"),
	// The lower switching point.
	NumFormCase(1e-4, "0.0001"),
	NumFormCase(1.5e-4, "0.00015"),
	NumFormCase(-0.00012, "-0.00012"),
	NumFormCase(9.9e-5, "9.9e-05"),
	NumFormCase(1e-5, "1e-05"),
	// Large exponents and the extremes of the type.
	NumFormCase(1e100, "1e+100"),
	NumFormCase(1e-100, "1e-100"),
	NumFormCase(2.5e-10, "2.5e-10"),
	NumFormCase(Double.leastNonzeroMagnitude, "5e-324"),
	NumFormCase(Double.greatestFiniteMagnitude, "1.7976931348623157e+308"),
	// Shortest round trip: not the exact binary expansion.
	NumFormCase(0.1 + 0.2, "0.30000000000000004"),
	// Zeros keep their sign.
	NumFormCase(0.0, "0"),
	NumFormCase(-0.0, "-0"),
	// Non-finite numbers.
	NumFormCase(Double.infinity, "Inf"),
	NumFormCase(-Double.infinity, "-Inf"),
	NumFormCase(Double.nan, "NaN"),
]

/// A core type whose type object is shown and stringified.
struct TypeObjectCase: Sendable, CustomTestStringConvertible {
	let name: String
	let type: TypeID

	init(_ name: String, _ type: TypeID) {
		self.name = name
		self.type = type
	}

	var testDescription: String { name }
}

/// The type objects whose `.Str` gives the empty string with a warning.
let stringifiableTypeObjects: [TypeObjectCase] = [
	TypeObjectCase("Mu", .mu),
	TypeObjectCase("Any", .any),
	TypeObjectCase("Cool", .cool),
	TypeObjectCase("Num", .num),
	TypeObjectCase("Str", .str),
	TypeObjectCase("Bool", .bool),
]

struct TextFormTests {
	// MARK: Num

	@Test("the decimal form of a Num", arguments: numFormCases)
	func numFormatGivesTheLanguageText(_ formCase: NumFormCase) {
		let text = NumText.format(formCase.number)
		#expect(text == formCase.text)
	}

	@Test("Num.Str and Num.gist give the same text", arguments: HeapMode.allCases)
	func numStrAndGistGiveTheLanguageText(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		for formCase in numFormCases {
			let value = Value.num(formCase.number)
			let str = callMethodNamed(&runtime, "Str", on: value)
			let gist = callMethodNamed(&runtime, "gist", on: value)
			#expect(str.text == formCase.text, "Str of \(formCase.testDescription)")
			#expect(gist.text == formCase.text, "gist of \(formCase.testDescription)")
		}
		let errors = sink.standardError
		#expect(errors.isEmpty)
	}

	// MARK: Defined values

	@Test("Int.Str and Int.gist are the decimal digits", arguments: HeapMode.allCases)
	func intFormsAreDecimalDigits(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let cases: [(Int64, String)] = [
			(42, "42"),
			(-7, "-7"),
			(0, "0"),
			(Int64.max, "9223372036854775807"),
			(Int64.min, "-9223372036854775808"),
		]
		for (number, expected) in cases {
			let str = callMethodNamed(&runtime, "Str", on: Value.int(number))
			let gist = callMethodNamed(&runtime, "gist", on: Value.int(number))
			#expect(str.text == expected, "Str of \(number)")
			#expect(gist.text == expected, "gist of \(number)")
		}
		let errors = sink.standardError
		#expect(errors.isEmpty)
	}

	@Test("Str.Str and Str.gist keep the text unchanged", arguments: HeapMode.allCases)
	func strFormsKeepTheText(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let texts = ["abc", "", " ", "0", "a\nb", "\u{17C}\u{F3}\u{142}\u{107} \u{65E5}\u{672C}"]
		for text in texts {
			let value = rootedText(&runtime, text)
			let str = callMethodNamed(&runtime, "Str", on: value)
			let gist = callMethodNamed(&runtime, "gist", on: value)
			#expect(str.text == text, "Str of \(text.debugDescription)")
			#expect(gist.text == text, "gist of \(text.debugDescription)")
		}
		let errors = sink.standardError
		#expect(errors.isEmpty)
	}

	@Test("Bool.Str and Bool.gist are True and False", arguments: HeapMode.allCases)
	func boolFormsAreTheirNames(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		for (flag, expected) in [(true, "True"), (false, "False")] {
			let str = callMethodNamed(&runtime, "Str", on: Value.bool(flag))
			let gist = callMethodNamed(&runtime, "gist", on: Value.bool(flag))
			#expect(str.text == expected, "Str of \(expected)")
			#expect(gist.text == expected, "gist of \(expected)")
		}
		let errors = sink.standardError
		#expect(errors.isEmpty)
	}

	@Test("a defined object of a type without its own gist shows as a constructor call", arguments: HeapMode.allCases)
	func instanceWithoutOwnGistShowsConstructorCall(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let type = try runtime.defineType(name: "Counter", parents: [.any])
		let instance = makeInstance(&runtime, of: type)
		let gist = callMethodNamed(&runtime, "gist", on: instance)
		#expect(gist.text == "Counter.new")
	}

	// MARK: Nil

	@Test("Nil.gist is Nil without a warning", arguments: HeapMode.allCases)
	func nilGistIsNil(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let nilValue = runtime.nilValue
		let gist = callMethodNamed(&runtime, "gist", on: nilValue)
		#expect(gist.text == "Nil")
		let errors = sink.standardError
		#expect(errors.isEmpty)
	}

	@Test("Nil.Str is the empty string and warns on the error channel", arguments: HeapMode.allCases)
	func nilStrIsEmptyWithWarning(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let nilValue = runtime.nilValue
		let str = callMethodNamed(&runtime, "Str", on: nilValue)
		#expect(str.text == "")
		let errors = sink.standardError
		let output = sink.standardOutput
		#expect(errors.hasPrefix("Use of Nil in string context\n"))
		#expect(output.isEmpty)
	}

	// MARK: Type objects

	@Test("a type object shows its name in parentheses", arguments: HeapMode.allCases)
	func typeObjectGistIsTheNameInParentheses(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let all = stringifiableTypeObjects + [TypeObjectCase("Int", .int)]
		for typeCase in all {
			let value = typeObjectValue(&runtime, typeCase.type)
			let gist = callMethodNamed(&runtime, "gist", on: value)
			#expect(gist.text == "(\(typeCase.name))", "gist of \(typeCase.name)")
		}
		let errors = sink.standardError
		#expect(errors.isEmpty)
	}

	@Test("Str of a type object is empty and warns on the error channel", arguments: HeapMode.allCases, stringifiableTypeObjects)
	func typeObjectStrIsEmptyWithWarning(_ mode: HeapMode, _ typeCase: TypeObjectCase) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let value = typeObjectValue(&runtime, typeCase.type)
		let str = callMethodNamed(&runtime, "Str", on: value)
		#expect(str.text == "")
		let errors = sink.standardError
		let output = sink.standardOutput
		#expect(errors.hasPrefix(undefinedStringWarning(typeCase.name)))
		#expect(output.isEmpty)
	}

	// The core registers its own `Int.Str`, which does not handle the type
	// object (it fails with an "implemented only for a small defined Int"
	// error); kept apart from the other type objects for that reason.
	@Test("Str of the Int type object is empty and warns on the error channel", arguments: HeapMode.allCases)
	func intTypeObjectStrIsEmptyWithWarning(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let value = typeObjectValue(&runtime, .int)
		let str = callMethodNamed(&runtime, "Str", on: value)
		#expect(str.text == "", "got \(str)")
		let errors = sink.standardError
		#expect(errors.hasPrefix(undefinedStringWarning("Int")))
	}
}
