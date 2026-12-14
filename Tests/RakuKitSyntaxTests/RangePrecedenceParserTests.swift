// Tests of the warning about a prefix `|` or `~` in front of the left end of a
// range: which forms give it, which do not, and what it becomes under the
// pragma that makes warnings fatal and after the pragma is taken off.
//
// Expected values come from running the language.

import RakuKitSyntax
import Testing

/// The warnings the parser collected for code that parsed.
private func worries(of code: String) throws -> [SyntaxError.Kind] {
	var parser = Parser(source: Source(code), environment: TestEnvironment(declared: syntaxVariables))
	_ = try parser.parseProgram()
	return parser.worries.map { $0.kind }
}

@Suite("Parser: a prefix in front of the left end of a range")
struct RangePrecedenceWarningParserTests {
	@Test("a slip or a stringifying prefix on the left end gives one warning", arguments: [
		("|1..3", "apply a Slip flattener to"), ("~1..3", "stringify"), ("|1 ^.. 3", "apply a Slip flattener to"),
		("|1 ..^ 3", "apply a Slip flattener to"), ("~1 ^..^ 3", "stringify"), ("|$a..$b", "apply a Slip flattener to"),
		("|@a..3", "apply a Slip flattener to"), ("|4.abs .. 5", "apply a Slip flattener to"), ("~4 ** 2 .. 5", "stringify"),
	])
	func warns(code: String, action: String) throws {
		let kinds = try worries(of: code)
		#expect(kinds == [.rangePrecedence(action: action)], "parsing \(code)")
	}

	@Test("the operator may be reversed or negated", arguments: ["~1 R..^ 3", "|1 R.. 3", "~1 R^..^ 3"])
	func reversed(code: String) throws {
		let kinds = try worries(of: code)
		#expect(kinds.count == 1, "parsing \(code)")
		#expect(kinds.first?.typeName == "X::Worry::Precedence::Range", "parsing \(code)")
	}

	@Test("the warning points at the prefix and the class is a warning of its own")
	func position() throws {
		var parser = Parser(source: Source("1; |1..3"), environment: TestEnvironment())
		_ = try parser.parseProgram()
		let worry = try #require(parser.worries.first)
		#expect(worry.typeName == "X::Worry::Precedence::Range")
		#expect(worry.fields == [SyntaxError.Field("action", .string("apply a Slip flattener to"))])
	}

	@Test("parentheses, other operators, a prefix on the other end or a range that is whole give no warning", arguments: [
		"|(1..3)", "(|1)..3", "|1+1 .. 3", "-1..3", "1 .. |3", "|1 ... 3", "|1 minmax 3", "|1 X.. 3", "~(1..3)", "(~1)..3", "1..3",
	])
	func quiet(code: String) throws {
		let kinds = try worries(of: code)
		#expect(kinds.isEmpty, "parsing \(code)")
	}

	@Test("a program with the warning still parses to the tree of the range")
	func program() throws {
		let text = try tree("|1..3")
		#expect(text.contains("(infix .. "), "parsing: \(text)")
	}
}

@Suite("Parser: the warning under the pragma that makes warnings fatal")
struct RangePrecedenceFatalParserTests {
	@Test("under use fatal the warning is an error of its own class that carries the action", arguments: [
		("use fatal; |1..3", "apply a Slip flattener to"), ("{ use fatal; ~1..3 }", "stringify"),
		("use fatal; |1 R.. 3", "apply a Slip flattener to"),
	])
	func fatal(code: String, action: String) throws {
		let rejected = try #require(failure(of: code, declared: syntaxVariables))
		#expect(rejected.typeName == "X::Worry::Precedence::Range", "parsing \(code)")
		#expect(rejected.primary.kind == .rangePrecedence(action: action), "parsing \(code)")
	}

	@Test("under use fatal the forms with no warning still parse", arguments: ["use fatal; (|1)..3", "use fatal; |(1..3)", "use fatal; 1..3"])
	func quiet(code: String) throws {
		_ = try tree(code, declared: syntaxVariables)
	}

	@Test("the pragma ends with its block and with no fatal", arguments: [
		"{ use fatal; }; |1..3", "{ use fatal; { no fatal; |1..3 } }", "use fatal; no fatal; |1..3",
	])
	func ended(code: String) throws {
		let kinds = try worries(of: code)
		#expect(kinds == [.rangePrecedence(action: "apply a Slip flattener to")], "parsing \(code)")
	}
}
