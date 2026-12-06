// Tests of `RakuValue`: the values a host builds, what it reads back from a
// handle, and the operations that run in the interpreter (calls, method
// calls, elements, attributes), including how they end when the program dies,
// fails or ends itself.
//
// Expected decimal forms of large numbers come from `bc` (`2^100`, `2^64`).

import Foundation
import RakuKit
import Testing

// MARK: Built by the host

/// A text given to `RakuValue.int(decimal:)`, the digits expected back (`nil`
/// when the text must be refused) and the `Int` expected back (`nil` when the
/// number does not fit in 64 bits).
struct DecimalCase: Sendable, CustomTestStringConvertible {
	let text: String
	let digits: String?
	let small: Int?

	init(_ text: String, _ digits: String?, _ small: Int? = nil) {
		self.text = text
		self.digits = digits
		self.small = small
	}

	var testDescription: String {
		text.debugDescription
	}
}

@Suite("RakuValue: built by the host")
struct HostBuiltValueTests {
	static let decimalCases: [DecimalCase] = [
		DecimalCase("0", "0", 0),
		DecimalCase("+7", "7", 7),
		DecimalCase("-7", "-7", -7),
		DecimalCase("007", "7", 7),
		DecimalCase("-0", "0", 0),
		DecimalCase("+0", "0", 0),
		DecimalCase("0000", "0", 0),
		DecimalCase("-0012", "-12", -12),
		DecimalCase("9223372036854775807", "9223372036854775807", Int.max),
		DecimalCase("-9223372036854775808", "-9223372036854775808", Int.min),
		// One past either end of the range of Int.
		DecimalCase("9223372036854775808", "9223372036854775808"),
		DecimalCase("-9223372036854775809", "-9223372036854775809"),
		DecimalCase("123456789012345678901234567890", "123456789012345678901234567890"),
		DecimalCase("-00123456789012345678901234567890", "-123456789012345678901234567890"),
		// Refused: no digits, other signs, spaces, separators, a point, an exponent, other scripts.
		DecimalCase("", nil),
		DecimalCase("+", nil),
		DecimalCase("-", nil),
		DecimalCase("--1", nil),
		DecimalCase("+-1", nil),
		DecimalCase("1.5", nil),
		DecimalCase("1e3", nil),
		DecimalCase(" 1", nil),
		DecimalCase("1 ", nil),
		DecimalCase("12a", nil),
		DecimalCase("1_000", nil),
		DecimalCase("\u{0663}", nil),
	]

	@Test("an Int is made from its decimal digits, of any size and in one spelling", arguments: HostBuiltValueTests.decimalCases)
	func decimalFactory(_ testCase: DecimalCase) {
		let value = RakuValue.int(decimal: testCase.text)
		#expect(value?.decimalString == testCase.digits, "\(testCase.testDescription)")
		#expect(value?.int == testCase.small, "\(testCase.testDescription)")
		if let value {
			#expect(value.typeName == "Int")
			#expect(value.isDefined)
			#expect(value.double == nil)
			#expect(value.string == nil)
			#expect(value.bool == nil)
		}
	}

	@Test("the simple factories give values that only the matching accessor reads")
	func simpleFactories() {
		let int = RakuValue.int(-3)
		#expect(int.int == -3)
		#expect(int.double == nil)
		#expect(int.string == nil)
		#expect(int.bool == nil)
		#expect(int.decimalString == "-3")
		let double = RakuValue.double(2.5)
		#expect(double.double == 2.5)
		#expect(double.int == nil)
		#expect(double.decimalString == nil)
		let string = RakuValue.string("zażółć")
		#expect(string.string == "zażółć")
		#expect(string.int == nil)
		#expect(string.decimalString == nil)
		let truth = RakuValue.bool(true)
		#expect(truth.bool == true)
		#expect(truth.int == nil)
		#expect(RakuValue.bool(false).bool == false)
	}

	@Test("every factory knows the name of its type and whether its value is defined")
	func typeNames() {
		#expect(RakuValue.int(1).typeName == "Int")
		#expect(RakuValue.int(decimal: "100000000000000000000")?.typeName == "Int")
		#expect(RakuValue.double(1).typeName == "Num")
		#expect(RakuValue.string("").typeName == "Str")
		#expect(RakuValue.bool(false).typeName == "Bool")
		#expect(RakuValue.list([]).typeName == "List")
		#expect(RakuValue.hash([:]).typeName == "Hash")
		#expect(RakuValue.nilValue.typeName == "Nil")
		for value in [RakuValue.int(0), .double(0), .string(""), .bool(false), .list([]), .hash([:])] {
			#expect(value.isDefined, "\(value.typeName)")
		}
		#expect(!RakuValue.nilValue.isDefined)
	}

	@Test("a list, a hash and Nil are read by none of the simple accessors")
	func compoundValuesReadAsNothing() {
		for value in [RakuValue.list([.int(1)]), .hash(["a": .int(1)]), .nilValue] {
			#expect(value.int == nil, "\(value.typeName)")
			#expect(value.double == nil, "\(value.typeName)")
			#expect(value.string == nil, "\(value.typeName)")
			#expect(value.bool == nil, "\(value.typeName)")
			#expect(value.decimalString == nil, "\(value.typeName)")
		}
	}

	@Test("a value the host built belongs to no interpreter, so nothing can be asked of it there")
	func operationsRefuseAHostValue() {
		let value = RakuValue.list([.int(1), .int(2)])
		let attempts: [(String, () throws -> Void)] = [
			("call", { _ = try value.call() }),
			("call(with:)", { _ = try value.call(with: [.int(1)]) }),
			("invoke", { _ = try value.invoke("elems") }),
			("count", { _ = try value.count() }),
			("element(at:)", { _ = try value.element(at: 0) }),
			("element(forKey:)", { _ = try value.element(forKey: "a") }),
			("elements", { _ = try value.elements() }),
			("pairs", { _ = try value.pairs() }),
			("makeElementIterator", { _ = try value.makeElementIterator() }),
			("attribute", { _ = try value.attribute("$!x") }),
		]
		for (name, attempt) in attempts {
			let error = thrownError(attempt)
			#expect(error?.typeName == "RakuKit::InvalidArgument", "\(name): \(String(describing: error))")
			#expect(error?.kind == .execution, "\(name)")
		}
	}
}

// MARK: Reading what a program made

/// A program and the decimal digits of the `Int` it gives (`nil` when its
/// value is no `Int`).
struct DigitsCase: Sendable, CustomTestStringConvertible {
	let source: String
	let digits: String?

	init(_ source: String, _ digits: String?) {
		self.source = source
		self.digits = digits
	}

	var testDescription: String {
		source.debugDescription
	}
}

@Suite("RakuValue: what a handle reads")
struct HandleReadingTests {
	static let digitCases: [DigitsCase] = [
		DigitsCase("0", "0"),
		DigitsCase("42", "42"),
		DigitsCase("-5", "-5"),
		DigitsCase("9223372036854775807", "9223372036854775807"),
		DigitsCase("9223372036854775808", "9223372036854775808"),
		DigitsCase("2 ** 63", "9223372036854775808"),
		DigitsCase("2 ** 64", "18446744073709551616"),
		DigitsCase("2 ** 100", "1267650600228229401496703205376"),
		DigitsCase("-(2 ** 100)", "-1267650600228229401496703205376"),
		DigitsCase("-(2 ** 63)", "-9223372036854775808"),
		DigitsCase("-(2 ** 63) - 1", "-9223372036854775809"),
		// Not an Int, or not defined: no digits.
		DigitsCase("1.5", nil),
		DigitsCase("1e1", nil),
		DigitsCase("7 / 2", nil),
		DigitsCase("'12'", nil),
		DigitsCase("True", nil),
		DigitsCase("Nil", nil),
		DigitsCase("Int", nil),
		DigitsCase("[1]", nil),
	]

	@Test("decimalString gives the digits of an Int of any size and nothing for any other value", arguments: HandleReadingTests.digitCases)
	func decimalString(_ testCase: DigitsCase) throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate(testCase.source)
		#expect(value.decimalString == testCase.digits, "\(testCase.testDescription)")
		if let small = value.int {
			// Where the number fits, the two readings agree.
			#expect(value.decimalString == String(small), "\(testCase.testDescription)")
		}
	}

	@Test("a big Int read from a program is the same number when it is handed back")
	func bigIntRoundTrip() throws {
		let host = try CollectedInterpreter()
		let big = try host.evaluate("2 ** 100")
		let digits = try #require(big.decimalString)
		let again = try #require(RakuValue.int(decimal: digits))
		let sum = try host.evaluate("-> $n { $n + 1 }").call(again)
		#expect(sum.decimalString == "1267650600228229401496703205377")
	}

	/// A program, the name of the type of its value and whether the value is
	/// an instance.
	struct TypeCase: Sendable, CustomTestStringConvertible {
		let source: String
		let typeName: String
		let isDefined: Bool

		init(_ source: String, _ typeName: String, _ isDefined: Bool) {
			self.source = source
			self.typeName = typeName
			self.isDefined = isDefined
		}

		var testDescription: String {
			source.debugDescription
		}
	}

	static let typeCases: [TypeCase] = [
		TypeCase("5", "Int", true),
		TypeCase("'a'", "Str", true),
		TypeCase("1.5e0", "Num", true),
		TypeCase("1.5", "Rat", true),
		TypeCase("True", "Bool", true),
		TypeCase("[1, 2]", "Array", true),
		TypeCase("1..3", "Range", true),
		TypeCase("'a' => 1", "Pair", true),
		TypeCase("my %h = a => 1; %h", "Hash", true),
		TypeCase("gather { take 1 }", "Seq", true),
		TypeCase("class Point { has $.x }; Point.new(x => 1)", "Point", true),
		TypeCase("Int", "Int", false),
		TypeCase("Str", "Str", false),
		TypeCase("Nil", "Nil", false),
	]

	@Test("typeName names the type of the value and isDefined tells an instance from a type object", arguments: HandleReadingTests.typeCases)
	func typeName(_ testCase: TypeCase) throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate(testCase.source)
		#expect(value.typeName == testCase.typeName, "\(testCase.testDescription)")
		#expect(value.isDefined == testCase.isDefined, "\(testCase.testDescription)")
	}
}

// MARK: Calls

@Suite("RakuValue: calling code and methods")
struct HandleCallTests {
	@Test("a block is called with positional arguments, as variadic arguments or as an array")
	func positionalArguments() throws {
		let host = try CollectedInterpreter()
		let add = try host.evaluate("-> $a, $b { $a + $b }")
		#expect(try add.call(.int(2), .int(3)).int == 5)
		#expect(try add.call(with: [.int(40), .int(2)]).int == 42)
		let none = try host.evaluate("-> { 7 }")
		#expect(try none.call().int == 7)
		#expect(try none.call(with: []).int == 7)
	}

	@Test("named arguments reach the code under their names")
	func namedArguments() throws {
		let host = try CollectedInterpreter()
		let code = try host.evaluate("my $f = sub (:$x, :$y) { $x * 10 + $y }; $f")
		#expect(try code.call(named: ["x": .int(1), "y": .int(2)]).int == 12)
		#expect(try code.call(named: ["y": .int(5), "x": .int(3)]).int == 35)
		let mixed = try host.evaluate("my $g = sub ($a, :$scale) { $a * $scale }; $g")
		#expect(try mixed.call(.int(4), named: ["scale": .int(10)]).int == 40)
		#expect(try mixed.call(with: [.int(6)], named: ["scale": .int(2)]).int == 12)
	}

	@Test("arguments of every kind the host builds arrive as values of that kind")
	func argumentKinds() throws {
		let host = try CollectedInterpreter()
		let nameOf = try host.evaluate("-> $v { $v.^name }")
		let cases: [(RakuValue, String)] = [
			(.int(1), "Int"), (.string("s"), "Str"), (.double(1.5), "Num"), (.bool(true), "Bool"),
			(.list([.int(1), .int(2)]), "List"), (.hash(["a": .int(1)]), "Hash"),
		]
		for (argument, expected) in cases {
			#expect(try nameOf.call(argument).string == expected, "\(expected)")
		}
		let isDefined = try host.evaluate("-> $v { $v.defined }")
		#expect(try isDefined.call(.nilValue).bool == false)
		#expect(try isDefined.call(.int(0)).bool == true)
	}

	@Test("a list and a hash the host builds can be read by the program")
	func compoundArguments() throws {
		let host = try CollectedInterpreter()
		let join = try host.evaluate("-> $list { $list.join('-') }")
		#expect(try join.call(.list([.int(1), .string("b"), .bool(true)])).string == "1-b-True")
		let nested = try host.evaluate("-> $v { $v[1][0] ~ $v[2]<k> }")
		let argument = RakuValue.list([.int(0), .list([.string("a")]), .hash(["k": .string("z")])])
		#expect(try nested.call(argument).string == "az")
	}

	@Test("text of the host reaches the program in composed form")
	func textIsComposed() throws {
		let host = try CollectedInterpreter()
		let length = try host.evaluate("-> $s { $s.chars }")
		#expect(try length.call(.string("e\u{0301}")).int == 1)
		let same = try host.evaluate("-> $s { $s eq 'é' }")
		#expect(try same.call(.string("e\u{0301}")).bool == true)
	}

	@Test("a value that is not code is an error of the program, not a crash")
	func notCode() throws {
		let host = try CollectedInterpreter()
		let number = try host.evaluate("5")
		let error = thrownError { try number.call() }
		#expect(error != nil)
		#expect(error?.kind == .execution)
		#expect(try host.evaluate("1 + 1").int == 2)
	}

	@Test("code that dies makes the call throw, and is never returned as a Failure")
	func dieThrows() throws {
		let host = try CollectedInterpreter()
		let code = try host.evaluate("-> { die 'boom' }")
		let error = thrownError { try code.call() }
		#expect(error?.typeName == "X::AdHoc")
		#expect(error?.message == "boom")
		#expect(error?.kind == .execution)
		// The interpreter goes on, and the next call of the same code dies again.
		#expect(thrownError { try code.call() }?.message == "boom")
		#expect(try host.evaluate("1 + 1").int == 2)
	}

	@Test("an exception of a method call throws too")
	func methodDieThrows() throws {
		let host = try CollectedInterpreter()
		let object = try host.evaluate("class Bomb { method go { die 'method boom' } }; Bomb.new")
		let error = thrownError { try object.invoke("go") }
		#expect(error?.typeName == "X::AdHoc")
		#expect(error?.message == "method boom")
	}

	@Test("a Failure the code returns comes back as a handle that is not defined")
	func failureIsReturned() throws {
		let host = try CollectedInterpreter()
		let code = try host.evaluate("my $f = sub { fail 'oops' }; $f")
		let result = try code.call()
		#expect(!result.isDefined)
		#expect(result.typeName == "Failure")
		let object = try host.evaluate("class Failing { method m { fail 'again' } }; Failing.new")
		let fromMethod = try object.invoke("m")
		#expect(!fromMethod.isDefined)
		#expect(fromMethod.typeName == "Failure")
	}

	@Test("nothing is written on behalf of an error of a call")
	func noOutputForErrors() throws {
		let host = try CollectedInterpreter()
		let code = try host.evaluate("-> { die 'quiet' }")
		_ = thrownError { try code.call() }
		#expect(host.output.text.isEmpty)
		#expect(host.errors.text.isEmpty, "\(host.errors.text.debugDescription)")
	}

	@Test("a method is called with variadic arguments, with an array and with named arguments")
	func methodCalls() throws {
		let host = try CollectedInterpreter()
		let list = try host.evaluate("(1, 2, 3)")
		#expect(try list.invoke("join", .string("-")).string == "1-2-3")
		#expect(try list.invoke("join", with: [.string("+")]).string == "1+2+3")
		#expect(try list.invoke("elems").int == 3)
		let object = try host.evaluate("class Scaler { method m($a, :$b = 0) { $a * 10 + $b } }; Scaler.new")
		#expect(try object.invoke("m", .int(4)).int == 40)
		#expect(try object.invoke("m", .int(4), named: ["b": .int(2)]).int == 42)
		#expect(try object.invoke("m", with: [.int(5)], named: ["b": .int(1)]).int == 51)
	}

	@Test("a method the value does not have is X::Method::NotFound")
	func missingMethod() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("5")
		let error = thrownError { try value.invoke("nonesuch") }
		#expect(error?.typeName == "X::Method::NotFound")
		#expect(error?.message.contains("nonesuch") == true, "\(String(describing: error))")
	}

	@Test("only the plain name of a method is accepted", arguments: ["^name", "", "a b", "Foo::bar", "1abc", "x.y", "m(1)"])
	func methodNames(_ name: String) throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("5")
		let error = thrownError { try value.invoke(name) }
		#expect(error?.typeName == "RakuKit::InvalidArgument", "\(name.debugDescription): \(String(describing: error))")
	}

	@Test("a name with a hyphen or an apostrophe is a plain name")
	func hyphenatedMethodName() throws {
		let host = try CollectedInterpreter()
		let object = try host.evaluate("class Hyphen { method do-it { 'done' } }; Hyphen.new")
		#expect(try object.invoke("do-it").string == "done")
	}

	@Test("a call keeps working after many calls and the garbage they make")
	func manyCalls() throws {
		let host = try CollectedInterpreter()
		let code = try host.evaluate("-> $n { 'text ' ~ $n }")
		for round in 0..<200 {
			#expect(try code.call(.int(round)).string == "text \(round)")
		}
	}
}

// MARK: Values of other interpreters

@Suite("RakuValue: values of another interpreter")
struct ForeignValueTests {
	@Test("a simple value of another interpreter is copied when it is handed over")
	func simpleValuesAreCopied() throws {
		let first = try CollectedInterpreter()
		let second = try CollectedInterpreter(sharingSlotWith: first)
		let increment = try first.evaluate("-> $x { $x + 1 }")
		#expect(try increment.call(try second.evaluate("41")).int == 42)
		let describe = try first.evaluate("-> $x { $x.^name ~ ':' ~ $x }")
		#expect(try describe.call(try second.evaluate("'text'")).string == "Str:text")
		#expect(try describe.call(try second.evaluate("2.5e0")).string == "Num:2.5")
		#expect(try describe.call(try second.evaluate("True")).string == "Bool:True")
		#expect(try describe.call(try second.evaluate("2 ** 100")).string == "Int:1267650600228229401496703205376")
		let isDefined = try first.evaluate("-> $x { $x.defined }")
		#expect(try isDefined.call(try second.evaluate("Nil")).bool == false)
	}

	@Test("a compound value of another interpreter is refused")
	func compoundValuesAreRefused() throws {
		let first = try CollectedInterpreter()
		let second = try CollectedInterpreter(sharingSlotWith: first)
		let code = try first.evaluate("-> $x { 1 }")
		let foreign = try second.evaluate("[1, 2, 3]")
		let error = thrownError { try code.call(foreign) }
		#expect(error?.typeName == "RakuKit::InvalidArgument", "\(String(describing: error))")
		// Neither interpreter is any worse for it.
		#expect(try code.call(.int(0)).int == 1)
		#expect(try foreign.count() == 3)
	}
}

// MARK: Elements

@Suite("RakuValue: elements")
struct ElementTests {
	@Test("a list and an array have a count, elements and elements by position")
	func positionalValues() throws {
		let host = try CollectedInterpreter()
		for source in ["(10, 20, 30)", "[10, 20, 30]"] {
			let value = try host.evaluate(source)
			#expect(try value.count() == 3, "\(source)")
			#expect(try value.elements().map(brief) == ["10", "20", "30"], "\(source)")
			#expect(try value.element(at: 0).int == 10, "\(source)")
			#expect(try value.element(at: 2).int == 30, "\(source)")
			let pairs = try value.pairs()
			#expect(pairs.map { brief($0.key) } == ["0", "1", "2"], "\(source)")
			#expect(pairs.map { brief($0.value) } == ["10", "20", "30"], "\(source)")
		}
	}

	@Test("a position behind the last element gives an undefined value, not an error")
	func positionBehindTheEnd() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("[1, 2]")
		let behind = try value.element(at: 5)
		#expect(!behind.isDefined)
		#expect(behind.int == nil)
		#expect(try value.count() == 2)
	}

	@Test("an empty list has no elements")
	func emptyList() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("[]")
		#expect(try value.count() == 0)
		#expect(try value.elements().isEmpty)
		#expect(try value.pairs().isEmpty)
	}

	@Test("an element that is an array is that array: later changes show in later reads")
	func elementsAreNotCopies() throws {
		let host = try CollectedInterpreter()
		let outer = try host.evaluate("our @outer = [1, 2], [3]; @outer")
		let inner = try outer.element(at: 0)
		#expect(inner.typeName == "Array")
		#expect(try inner.count() == 2)
		try host.evaluate("our @outer; @outer[0].push(99)")
		#expect(try inner.count() == 3)
		#expect(try inner.element(at: 2).int == 99)
		#expect(try outer.element(at: 1).element(at: 0).int == 3)
	}

	@Test("the array a program keeps in a variable is the one the host reads")
	func arrayIsShared() throws {
		let host = try CollectedInterpreter()
		let array = try host.evaluate("our @shared = 1, 2; @shared")
		#expect(try array.count() == 2)
		try host.evaluate("our @shared; @shared.push(3)")
		#expect(try array.count() == 3)
		#expect(try array.elements().map(brief) == ["1", "2", "3"])
	}

	@Test("a hash has a count, elements under keys, and entries as pairs")
	func hashes() throws {
		let host = try CollectedInterpreter()
		let hash = try host.evaluate("my %h = a => 1, b => 2; %h")
		#expect(try hash.count() == 2)
		#expect(try hash.element(forKey: "a").int == 1)
		#expect(try hash.element(forKey: "b").int == 2)
		let missing = try hash.element(forKey: "zz")
		#expect(!missing.isDefined)
		var entries: [String: Int] = [:]
		for pair in try hash.pairs() {
			#expect(pair.key.typeName == "Str")
			if let key = pair.key.string, let value = pair.value.int {
				entries[key] = value
			}
		}
		#expect(entries == ["a": 1, "b": 2])
		let all = try hash.elements()
		#expect(all.count == 2)
		#expect(all.allSatisfy { $0.typeName == "Pair" })
	}

	@Test("a key of the host and a key of the program meet in composed form")
	func keysAreComposed() throws {
		let host = try CollectedInterpreter()
		let hash = try host.evaluate("my %h = 'é' => 7; %h")
		#expect(try hash.element(forKey: "e\u{0301}").int == 7)
		#expect(try hash.element(forKey: "\u{00E9}").int == 7)
	}

	@Test("a Seq produces its elements, and a Range counts through its numbers")
	func sequencesAndRanges() throws {
		let host = try CollectedInterpreter()
		let seq = try host.evaluate("gather { take 1; take 2; take 3 }")
		#expect(try seq.elements().map(brief) == ["1", "2", "3"])
		#expect(try seq.count() == 3)
		let range = try host.evaluate("1..4")
		#expect(try range.elements().map(brief) == ["1", "2", "3", "4"])
		#expect(try range.count() == 4)
		let pairs = try host.evaluate("gather { take 'a'; take 'b' }").pairs()
		#expect(pairs.map { brief($0.key) } == ["0", "1"])
		#expect(pairs.map { brief($0.value) } == ["a", "b"])
	}

	@Test("a value that is not a collection is its own single element")
	func singleValue() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("42")
		let all = try value.elements()
		#expect(all.count == 1)
		#expect(all.first?.int == 42)
		#expect(try value.count() == 1)
	}

	@Test("a range without an end cannot be turned into a list: it is an error, not a hang", .timeLimit(.minutes(1)))
	func unboundedRangeIsAnError() throws {
		let host = try CollectedInterpreter()
		let range = try host.evaluate("1..*")
		let error = thrownError { try range.count() }
		#expect(error != nil)
		#expect(error?.kind == .execution)
	}
}

// MARK: Walking one element at a time

@Suite("RakuValue: the element iterator")
struct ElementIteratorTests {
	@Test("an iterator walks a list to its end and then keeps saying so")
	func finiteList() throws {
		let host = try CollectedInterpreter()
		let iterator = try host.evaluate("[7, 8]").makeElementIterator()
		#expect(try iterator.next()?.int == 7)
		#expect(try iterator.next()?.int == 8)
		#expect(try iterator.next() == nil)
		#expect(try iterator.next() == nil)
	}

	@Test("an iterator over an empty list is at its end at once")
	func emptyList() throws {
		let host = try CollectedInterpreter()
		let iterator = try host.evaluate("[]").makeElementIterator()
		#expect(try iterator.next() == nil)
	}

	@Test("an iterator over a finite Seq gives every element once")
	func finiteSeq() throws {
		let host = try CollectedInterpreter()
		let iterator = try host.evaluate("gather { take 'x'; take 'y'; take 'z' }").makeElementIterator()
		var seen: [String] = []
		while let element = try iterator.next() {
			seen.append(brief(element))
			if seen.count > 10 {
				break
			}
		}
		#expect(seen == ["x", "y", "z"])
	}

	@Test("an iterator over a Seq without an end gives its first elements and no more are produced than were asked for", .timeLimit(.minutes(1)))
	func infiniteSeq() throws {
		let host = try CollectedInterpreter()
		let sequence = try host.evaluate("gather { for 1..* { say 'made ' ~ $_; take $_ * $_ } }")
		let iterator = try sequence.makeElementIterator()
		var squares: [Int] = []
		for _ in 0..<5 {
			if let element = try iterator.next(), let number = element.int {
				squares.append(number)
			}
		}
		#expect(squares == [1, 4, 9, 16, 25])
		// The producer stopped at the element after the last one asked for:
		// it did not run ahead of the reader.
		#expect(host.output.lines.count <= 6, "\(host.output.lines)")
		#expect(try iterator.next()?.int == 36)
	}

	@Test("an iterator over a Range without an end walks it as far as it is asked", .timeLimit(.minutes(1)))
	func infiniteRange() throws {
		let host = try CollectedInterpreter()
		let iterator = try host.evaluate("5..*").makeElementIterator()
		#expect(try iterator.next()?.int == 5)
		#expect(try iterator.next()?.int == 6)
		#expect(try iterator.next()?.int == 7)
	}

	@Test("an iterator over a finite Range ends where the Range does")
	func finiteRange() throws {
		let host = try CollectedInterpreter()
		let iterator = try host.evaluate("2..4").makeElementIterator()
		#expect(try iterator.next()?.int == 2)
		#expect(try iterator.next()?.int == 3)
		#expect(try iterator.next()?.int == 4)
		#expect(try iterator.next() == nil)
	}

	@Test("an iterator over a hash walks the pairs it had when the iterator was made")
	func hashIterator() throws {
		let host = try CollectedInterpreter()
		let hash = try host.evaluate("our %inventory = a => 1, b => 2; %inventory")
		let iterator = try hash.makeElementIterator()
		try host.evaluate("our %inventory; %inventory<c> = 3")
		var keys: [String] = []
		while let pair = try iterator.next() {
			#expect(pair.typeName == "Pair")
			keys.append(try pair.invoke("key").string ?? "?")
			if keys.count > 5 {
				break
			}
		}
		#expect(keys.sorted() == ["a", "b"])
	}

	@Test("an iterator over a value that is not a collection gives that value once")
	func singleValue() throws {
		let host = try CollectedInterpreter()
		let iterator = try host.evaluate("'only'").makeElementIterator()
		#expect(try iterator.next()?.string == "only")
		#expect(try iterator.next() == nil)
	}

	@Test("two threads sharing an iterator get different elements")
	func sharedIterator() throws {
		let host = try CollectedInterpreter()
		let iterator = try host.evaluate("[1, 2, 3, 4, 5, 6, 7, 8]").makeElementIterator()
		let taken = Notes()
		DispatchQueue.concurrentPerform(iterations: 4) { _ in
			for _ in 0..<2 {
				if let element = try? iterator.next() {
					taken.add(brief(element))
				}
			}
		}
		#expect(taken.all.sorted() == ["1", "2", "3", "4", "5", "6", "7", "8"])
	}
}

// MARK: Attributes

@Suite("RakuValue: attributes")
struct AttributeTests {
	static let classes = "class Shape { has $.x; has @!items; has $!secret = 'shh'; method fill { @!items = 1, 2, 3; self } }; class Circle is Shape { has $.radius }; "

	@Test("a public attribute and a private one are read by their names with the twigil")
	func readAttributes() throws {
		let host = try CollectedInterpreter()
		let shape = try host.evaluate(AttributeTests.classes + "Shape.new(x => 5)")
		#expect(try shape.attribute("$!x").int == 5)
		#expect(try shape.attribute("$!secret").string == "shh")
	}

	@Test("an array attribute is read as the array")
	func arrayAttribute() throws {
		let host = try CollectedInterpreter()
		let shape = try host.evaluate(AttributeTests.classes + "Shape.new(x => 5).fill")
		let items = try shape.attribute("@!items")
		#expect(items.typeName == "Array")
		#expect(try items.elements().map(brief) == ["1", "2", "3"])
	}

	@Test("an attribute of a parent class is read from an instance of its child")
	func inheritedAttribute() throws {
		let host = try CollectedInterpreter()
		let circle = try host.evaluate(AttributeTests.classes + "Circle.new(x => 1, radius => 2)")
		#expect(try circle.attribute("$!x").int == 1)
		#expect(try circle.attribute("$!radius").int == 2)
		#expect(try circle.attribute("$!secret").string == "shh")
	}

	@Test("an attribute that was never given a value is read as it is: not defined")
	func unsetAttribute() throws {
		let host = try CollectedInterpreter()
		let shape = try host.evaluate(AttributeTests.classes + "Shape.new")
		let value = try shape.attribute("$!x")
		#expect(!value.isDefined)
		#expect(value.int == nil)
	}

	@Test("reading an attribute does not call the accessor of the class")
	func accessorIsNotCalled() throws {
		let host = try CollectedInterpreter()
		let object = try host.evaluate("class Guarded { has $.v = 3; method v { die 'accessor called' } }; Guarded.new")
		#expect(try object.attribute("$!v").int == 3)
		#expect(host.errors.text.isEmpty)
	}

	@Test("an attribute no class of the object declares is an error of the program")
	func missingAttribute() throws {
		let host = try CollectedInterpreter()
		let shape = try host.evaluate(AttributeTests.classes + "Shape.new")
		let error = thrownError { try shape.attribute("$!nope") }
		#expect(error != nil)
		#expect(error?.kind == .execution)
		#expect(try shape.attribute("$!x").isDefined == false)
	}

	@Test("a value that is not an instance of a class has no attributes")
	func notAnInstance() throws {
		let host = try CollectedInterpreter()
		for source in ["5", "'text'", "[1, 2]"] {
			let value = try host.evaluate(source)
			let error = thrownError { try value.attribute("$!x") }
			#expect(error != nil, "\(source)")
			#expect(error?.kind == .execution, "\(source)")
		}
	}
}

// MARK: How a call ends

@Suite("RakuValue: the end of the program during a call")
struct CallEndTests {
	@Test("blocks the program queued for its end run when a call is over, once")
	func endRunsAfterACall() throws {
		let host = try CollectedInterpreter()
		let code = try host.evaluate(#"-> { say 'in call'; EVAL 'END { say "late end" }'; 7 }"#)
		#expect(host.output.text.isEmpty)
		#expect(try code.call().int == 7)
		#expect(host.output.text == "in call\nlate end\n", "\(host.output.text.debugDescription)")
		// The block ran with the first call; the second one queues its own.
		#expect(try code.call().int == 7)
		#expect(host.output.text == "in call\nlate end\nin call\nlate end\n", "\(host.output.text.debugDescription)")
	}

	@Test("blocks queued for the end run after a method call too, and after one that died")
	func endRunsAfterAMethodCall() throws {
		let host = try CollectedInterpreter()
		let object = try host.evaluate(#"class Queues { method go { EVAL 'END { say "after go" }'; 1 }; method boom { EVAL 'END { say "after boom" }'; die 'x' } }; Queues.new"#)
		#expect(try object.invoke("go").int == 1)
		#expect(host.output.text == "after go\n")
		_ = thrownError { try object.invoke("boom") }
		#expect(host.output.text == "after go\nafter boom\n")
	}

	@Test("a program that ends itself in a call gives Nil, and its end blocks run")
	func exitInACall() throws {
		let host = try CollectedInterpreter()
		let code = try host.evaluate(#"-> { EVAL 'END { say "tidy" }'; say 'bye'; exit 3 }"#)
		let result = try code.call()
		#expect(!result.isDefined)
		#expect(result.typeName == "Nil")
		#expect(host.output.text == "bye\ntidy\n", "\(host.output.text.debugDescription)")
		// The interpreter is usable afterwards, and the exit is forgotten.
		#expect(try host.evaluate("1 + 1").int == 2)
		#expect(try code.call().typeName == "Nil")
	}

	@Test("a method call that ends the program gives Nil as well")
	func exitInAMethodCall() throws {
		let host = try CollectedInterpreter()
		let object = try host.evaluate("class Quitter { method stop { exit 2 } }; Quitter.new")
		let result = try object.invoke("stop")
		#expect(result.typeName == "Nil")
		#expect(try host.evaluate("2 + 2").int == 4)
	}

	@Test("an operation that has no value to give throws RakuKit::Exit when the program ends itself")
	func exitWithoutAValue() throws {
		let host = try CollectedInterpreter()
		let object = try host.evaluate("class Sudden { method elems { exit 2 } }; Sudden.new")
		let error = thrownError { try object.count() }
		#expect(error?.typeName == "RakuKit::Exit", "\(String(describing: error))")
		#expect(error?.kind == .execution)
		#expect(try host.evaluate("3 + 3").int == 6)
	}
}

// MARK: Kinds of error

@Suite("RakuError: kind")
struct ErrorKindTests {
	@Test("a source that does not compile is a compilation error", arguments: ["my $x = ;", "{", "$nope"])
	func compilation(_ source: String) throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, source)
		#expect(error.kind == .compilation, "\(source.debugDescription): \(error)")
		let result = host.interpreter.run(source)
		#expect(result.error?.kind == .compilation, "\(source.debugDescription)")
	}

	@Test("a program that dies, divides by zero or calls what is not there is an execution error", arguments: [
		"die 'x'", "7 % 0; 1", "5.nonesuch", "my $f = 5; $f()", "sub f { die 'in f' }; f()",
	])
	func execution(_ source: String) throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, source)
		#expect(error.kind == .execution, "\(source.debugDescription): \(error)")
		let result = host.interpreter.run(source)
		#expect(result.error?.kind == .execution, "\(source.debugDescription)")
	}

	@Test("a text the program compiles itself is part of the running program: its errors are execution errors", arguments: [
		"EVAL 'my $x = ;'", "EVAL '$nope'", "EVAL 'die \"inner\"'",
	])
	func evalErrors(_ source: String) throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, source)
		#expect(error.kind == .execution, "\(source.debugDescription): \(error)")
	}

	@Test("a misuse of the API and a failing call are execution errors")
	func apiErrors() throws {
		let host = try CollectedInterpreter()
		let misuse = thrownError { try RakuValue.int(1).call() }
		#expect(misuse?.typeName == "RakuKit::InvalidArgument")
		#expect(misuse?.kind == .execution)
		let code = try host.evaluate("-> { die 'x' }")
		#expect(thrownError { try code.call() }?.kind == .execution)
	}

	@Test("the kind of an error survives being caught and compared")
	func kindIsStable() throws {
		let host = try CollectedInterpreter()
		let first = try raisedError(host.interpreter, "die 'same'")
		let second = try raisedError(host.interpreter, "die 'same'")
		#expect(first == second)
		#expect(first.kind == .execution)
	}
}
