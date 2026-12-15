// Parser tests of the index that counts from the end the way another
// language does (`@a[0..-1]`, `@a[-1]`) and of the second type on a variable
// in a list of declarations.
//
// Which forms are refused and which are accepted comes from running the
// language (default front-end, time limit of 30 seconds); a form that is
// accepted by the parser may still fail when it runs, which is not the
// concern of these tests.

import RakuKitSyntax
import Testing

private let negativeIndexVariables = syntaxVariables

@Suite("Parser: a negative literal at the end of an index is obsolete")
struct NegativeRangeSubscriptParserTests {
	@Test("an index that is a negative literal or ends a range with one is refused", arguments: [
		"@a[0..-1]", "@a[ 0 .. -42 ]", "@a[1..-2]", "@a[-1..-2]", "@a[$x..-1]", "@a[*..-1]", "@a[*-3..-1]",
		"@a[1+1..-1]", "@a[0..- 1]", "@a[- 1]", "@a[0..-1 ]", "@a[0..-1]:exists", "@a[0..-1] = 1",
		"(1,2)[0..-1]", "@a.[0..-1]", "$a[0..-1]", "@a[0][0..-1]",
	])
	func refused(code: String) {
		let rejected = failure(of: code, declared: negativeIndexVariables)
		#expect(rejected?.typeName == "X::Obsolete", "parsing \(code)")
	}

	@Test("the value of the literal is written in decimal in the message", arguments: [
		(code: "@a[0..-42]", number: "-42"), (code: "@a[0..-0x1F]", number: "-31"),
		(code: "@a[-0b11]", number: "-3"), (code: "@a[0..-1_0]", number: "-10"),
	])
	func value(code: String, number: String) {
		let rejected = failure(of: code, declared: negativeIndexVariables)
		guard case .obsolete(let old, let replacement, let when)? = rejected?.primary.kind else {
			Issue.record("expected obsolete for \(code), got \(String(describing: rejected?.primary.kind))")
			return
		}
		#expect(old == "a negative \(number) subscript to index from the end", "parsing \(code)")
		#expect(replacement == "a function such as *\(number)", "parsing \(code)")
		#expect(when == "in Raku", "parsing \(code)")
	}

	@Test("a form that does not end in a negative literal is accepted", arguments: [
		"@a[0..^-1]", "@a[-1..2]", "@a[0..-1.5]", "@a[-1e0]", "@a[-1.5]", "@a[0..-1, 2]", "@a[-1, 2]",
		"@a[0..-1+3]", "@a[-1+2]", "@a[(0..-1)]", "@a[0..(-1)]", "@a[0..$x]", "@a[0..*-1]", "@a[*-1]",
		"%h{0..-1}",
	])
	func accepted(code: String) throws {
		_ = try tree(code, declared: negativeIndexVariables)
	}
}

@Suite("Parser: a second type in a list of declarations")
struct SecondTypeInListParserTests {
	@Test("two types after is on one variable of a list are a conflict, whatever else is written", arguments: [
		"my (%h is Map is Map)", "my ($a is Int is Str)", "my (@a is Int is copy is Str)", "my (@a is copy is Int is Str)",
	])
	func conflict(code: String) {
		#expect(failure(of: code, declared: syntaxVariables)?.typeName == "X::Syntax::Variable::ConflictingTypes", "parsing \(code)")
	}

	@Test("the conflict of a list names both types", arguments: ["my (@a is Int is Str)"])
	func fields(code: String) {
		let fields = failure(of: code, declared: syntaxVariables)?.errors.first?.fields ?? []
		#expect(fields.contains { $0.name == "outer" && $0.value == .type("Int") }, "parsing \(code)")
		#expect(fields.contains { $0.name == "inner" && $0.value == .type("Str") }, "parsing \(code)")
	}
}
