// Parser tests of two forms: a pair after a subscript that stands under a
// prefix operator (the pair is an argument of the operator, not of the
// subscript, unless the prefix is loose or the expression takes no pair), and
// a term before `.&{ }` or `.&( )` (taken as the invocant, so a star there
// makes code).
//
// Expected values come from running the language: which operation gets the
// pair, and the number of parameters of the code. Programs that run the forms
// are in `RakuKitTests` (`PrefixAdverbProgramTests`,
// `StarInvocantAmpersandProgramTests`).

import RakuKitSyntax
import Testing

@Suite("Parser: a pair after a subscript under a prefix operator")
struct PrefixAdverbParserTests {
	@Test("a tight prefix gets the pair as a named argument and the subscript has none", arguments: [
		TreeCase("!%h<a>:exists", #"(call prefix:<!> (key (var %h) (words "a")) (named exists (name True)))"#),
		TreeCase("! %h<a>:exists", #"(call prefix:<!> (key (var %h) (words "a")) (named exists (name True)))"#),
		TreeCase("!%h<a> :exists", #"(call prefix:<!> (key (var %h) (words "a")) (named exists (name True)))"#),
		TreeCase("!@a[0]:exists", "(call prefix:<!> (index (var @a) (int 0)) (named exists (name True)))"),
		TreeCase("!%h<a>:!exists", #"(call prefix:<!> (key (var %h) (words "a")) (named exists (name False)))"#),
		TreeCase("-%h<a>:delete", #"(call prefix:<-> (key (var %h) (words "a")) (named delete (name True)))"#),
		TreeCase("?%h<a>:k", #"(call prefix:<?> (key (var %h) (words "a")) (named k (name True)))"#),
		TreeCase(
			"!%h<a>:exists:k",
			#"(call prefix:<!> (key (var %h) (words "a")) (named exists (name True)) (named k (name True)))"#),
		TreeCase(
			"!!%h<a>:exists",
			#"(call prefix:<!> (prefix ! (key (var %h) (words "a"))) (named exists (name True)))"#),
	])
	func tightPrefix(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a subscript with a curly index under a prefix gives the pair to the prefix too")
	func curlyIndex() throws {
		let text = try tree(#"!%h{"a"}:exists"#, declared: syntaxVariables)
		#expect(text.hasPrefix("(call prefix:<!> (key (var %h) "), "parsing: \(text)")
		#expect(text.hasSuffix("(named exists (name True)))"), "parsing: \(text)")
		#expect(!text.contains("(adverb"), "parsing: \(text)")
	}

	@Test("a loose prefix, parentheses, a list and an assignment leave the pair to the subscript", arguments: [
		TreeCase("%h<a>:exists", #"(key (var %h) (words "a") (adverb exists (name True)))"#),
		TreeCase("!(%h<a>:exists)", #"(prefix ! (group (key (var %h) (words "a") (adverb exists (name True)))))"#),
	])
	func subscriptKeepsPair(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("so and not are loose, the pair stays with the subscript", arguments: ["so %h<a>:exists", "not %h<a>:exists"])
	func loosePrefix(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(text.contains(#"(key (var %h) (words "a") (adverb exists (name True)))"#), "parsing \(code): \(text)")
		#expect(!text.contains("prefix:<!>"), "parsing \(code): \(text)")
	}

	@Test("a tight prefix inside a loose one still takes the pair")
	func looseOverTight() throws {
		let text = try tree("so !%h<a>:exists", declared: syntaxVariables)
		#expect(text.hasPrefix("(prefix so (call prefix:<!> "), "parsing: \(text)")
		#expect(!text.contains("(adverb"), "parsing: \(text)")
	}

	@Test("a method call between the subscript and the pair takes the pair as its argument")
	func methodTakesPair() throws {
		let text = try tree("!%h<a>.self:exists", declared: syntaxVariables)
		#expect(text.hasPrefix("(prefix ! (method self "), "parsing: \(text)")
		#expect(text.contains("(named exists (name True))"), "parsing: \(text)")
		#expect(!text.contains("prefix:<!>"), "parsing: \(text)")
	}

	@Test("the pair goes to an infix operator, not to the negation it follows")
	func infixTakesPair() throws {
		try expectParsed(
			TreeCase(
				"1 + !%h<a>:exists",
				#"(call infix:<+> (int 1) (prefix ! (key (var %h) (words "a"))) (named exists (name True)))"#))
	}

	@Test("an expression that takes no pair, such as a where clause, leaves the pair to the subscript")
	func whereClause() throws {
		let text = try tree("sub f($x where !%h<a>:exists) { }", declared: syntaxVariables)
		#expect(text.contains("(adverb exists (name True))"), "parsing: \(text)")
		#expect(!text.contains("prefix:<!>"), "parsing: \(text)")
	}

	@Test("a pair in the middle of ?? !! is still too loose")
	func conditionalMiddle() {
		let rejected = failure(of: "1 ?? !%h<a>:exists !! 2", declared: syntaxVariables)
		#expect(rejected?.typeName == "X::Syntax::ConditionalOperator::PrecedenceTooLoose")
	}

	@Test("a localizer keeps the pair on the subscript")
	func localizer() throws {
		try expectParsed(TreeCase("temp %h<a>:delete", #"(temp (key (var %h) (words "a") (adverb delete (name True))))"#))
	}
}

@Suite("Parser: a term before .& is the invocant")
struct AmpersandInvocantCodeParserTests {
	@Test("a star as the invocant makes code with one parameter that calls the block or the code", arguments: [
		"*.&{ $_ ~ 'one' }", "*.&{ $^a ~ $^b }('x')", "*.&($f)", "*.&(*.tc)", "*.&{ $^a }(*)", "(* + 1).&{ $_ }",
	])
	func oneParameter(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(text.hasPrefix("(whatever-code 1 "), "parsing \(code): \(text)")
		#expect(text.contains("(invoke "), "parsing \(code): \(text)")
	}

	@Test("a code in the parentheses after .& is a value and adds no parameter")
	func calledCodeIsValue() throws {
		let text = try tree("*.&(*.tc)")
		#expect(text.hasPrefix("(whatever-code 1 (invoke "), "parsing: \(text)")
		#expect(text.contains("(method tc"), "parsing: \(text)")
	}

	@Test("another star in the expression adds a parameter")
	func secondStar() throws {
		let text = try tree("*.&{ $_ + 1 } + *")
		#expect(text.hasPrefix("(whatever-code 2 "), "parsing: \(text)")
	}

	@Test("a star in the arguments of a value is a value")
	func valueInvocant() throws {
		let text = try tree("5.&{ $^a }(*)")
		#expect(!text.contains("whatever-code"), "parsing: \(text)")
	}

	@Test("one code serves the whole chain of methods and calls")
	func chain() throws {
		let text = try tree("*.uc.&{ $_ }.flip")
		#expect(text.hasPrefix("(whatever-code 1 "), "parsing: \(text)")
		let count = text.components(separatedBy: "whatever-code").count - 1
		#expect(count == 1, "parsing: \(text)")
	}

	@Test("the invocant of a call of a block is marked as such in the node")
	func marked() throws {
		let statements = try parsedStatements("$x.&{ $_ }")
		guard case .expression(let expression) = try #require(statements.first).kind,
			case .invocation(let invocation) = expression.kind
		else {
			Issue.record("not an invocation")
			return
		}
		#expect(invocation.hasInvocantArgument)
		let plain = try parsedStatements("$f(1)")
		if case .expression(let other) = try #require(plain.first).kind, case .invocation(let call) = other.kind {
			#expect(!call.hasInvocantArgument)
		}
	}
}
