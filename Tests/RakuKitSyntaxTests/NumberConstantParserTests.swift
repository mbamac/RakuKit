// Tests of the words that stand for numbers (`pi`, `tau`, `e`, their letters
// and the imaginary unit `i`), of what takes such a word over, of the refused
// forms of `rand`, of `sigil::( … )` and of the number names in front of an
// unspace. Expected values come from running the language.

import RakuKitSyntax
import Testing

// The names without a number literal in their tree: a program's own name of
// one of the words.
private func expectNoConstant(_ code: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let shown = try tree(code, declared: syntaxVariables)
	#expect(!shown.contains("(num "), "parsing \(code.debugDescription): \(shown)", sourceLocation: sourceLocation)
	#expect(!shown.contains("(imaginary "), "parsing \(code.debugDescription): \(shown)", sourceLocation: sourceLocation)
}

// MARK: - The words

@Suite("Parser: named numbers")
struct NamedNumberParserTests {
	static let cases: [TreeCase] = [
		TreeCase("pi", "(num pi)"),
		TreeCase("π", "(num π)"),
		TreeCase("tau", "(num tau)"),
		TreeCase("τ", "(num τ)"),
		TreeCase("e", "(num e)"),
		TreeCase("𝑒", "(num 𝑒)"),
		TreeCase("i", "(imaginary (int 1))"),
		TreeCase("pi + 3", "(infix + (num pi) (int 3))"),
		TreeCase("3 + pi", "(infix + (int 3) (num pi))"),
		TreeCase("-pi", "(prefix - (num pi))"),
		TreeCase("i * i", "(infix * (imaginary (int 1)) (imaginary (int 1)))"),
		TreeCase("1 - i", "(infix - (int 1) (imaginary (int 1)))"),
		TreeCase("1 < pi < 4", "(chain (int 1) < (num pi) < (int 4))"),
		TreeCase("say pi", "(call say (num pi))"),
		TreeCase("say i", "(call say (imaginary (int 1)))"),
		TreeCase("pi.raku", "(method raku (num pi))"),
	]

	@Test("a word for a number is a literal, and nothing after it is its argument", arguments: NamedNumberParserTests.cases)
	func literals(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("an unspace after a number name leaves the number, and an i behind it is the postfix", arguments: [
		TreeCase(#"pi\ + 1"#, "(infix + (num pi) (int 1))"),
		TreeCase(#"Inf\ + 1"#, "(infix + (num Inf) (int 1))"),
		TreeCase(#"pi\i"#, "(postfix i (num pi))"),
		TreeCase(#"e\i"#, "(postfix i (num e))"),
		TreeCase(#"Inf\i"#, "(postfix i (num Inf))"),
		TreeCase(#"NaN\i"#, "(postfix i (num NaN))"),
	])
	func unspaced(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a word in a string block is the number")
	func interpolated() throws {
		let shown = try tree(#""{pi}""#)
		#expect(shown.contains("(num pi)"), "\(shown)")
	}

	@Test("two terms in a row", arguments: ["say pi 3", "say pi (3)", "say e 1", "say rand (3)"])
	func twoTerms(_ code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .confused(reason: "Two terms in a row"), "parsing \(code)")
	}

	@Test("pi, tau and e called with parentheses are undeclared variables", arguments: ["pi", "tau", "e"])
	func calledConstant(_ word: String) {
		let rejected = failure(of: "3 + \(word)()")
		#expect(rejected?.primary.kind == .undeclared(what: "Variable", symbol: word), "parsing \(word)()")
		#expect(rejected?.typeName == "X::Undeclared")
	}

	// The compiler reports the routine nobody declared.
	@Test("the letters and i called with parentheses are calls", arguments: ["i", "π", "τ", "𝑒"])
	func calledLetter(_ word: String) throws {
		let shown = try tree("\(word)()")
		#expect(shown == "(call \(word))", "\(shown)")
	}
}

// MARK: - A name of the program

@Suite("Parser: a name of the program takes a number word over")
struct NamedNumberShadowingParserTests {
	@Test("a routine of the name is reached only with parentheses", arguments: [
		("sub pi() { 3 }\nsay pi + 4;\nsay pi()", "(call say (infix + (num pi) (int 4)))\n(call say (call pi))"),
		("sub i { 5 }\nsay i + 1;\nsay i()", "(call say (infix + (imaginary (int 1)) (int 1)))\n(call say (call i))"),
		("sub e($x) { $x }\nsay e(4);\nsay e + 4", "(call say (call e (int 4)))\n(call say (infix + (num e) (int 4)))"),
	])
	func routines(_ code: String, _ end: String) throws {
		let shown = try tree(code, declared: [])
		#expect(shown.hasSuffix(end), "parsing \(code.debugDescription): \(shown)")
	}

	@Test("a sigilless name, a constant, a parameter, an enum, a class, a label or a term hides the word", arguments: [
		#"my \e = 5; say e + 1"#,
		#"my \i = 5; say i + 1"#,
		"constant e = 3; say e * 2",
		"constant pi = 3; say pi",
		#"say (-> \i { i + 1 })(3)"#,
		#"for 1..3 -> \e { print e }"#,
		"enum E <e i>; say e + i",
		"class e {}; say e.new",
		#"e: for 1..2 { next e }; say "ok""#,
		"sub term:<e> { 99 }; say e + 1",
		#"my \term:<pi> = 5; say pi + 1"#,
	])
	func hidden(_ code: String) throws {
		try expectNoConstant(code)
	}

	@Test("in other places the word keeps its meaning", arguments: [
		"my %h = e => 1, i => 2, pi => 3; say %h<e>",
		"say (:e, :i, :pi)",
		"class A { method e { 1 }; method i { 2 }; method pi { 3 } }; say A.e + A.i + A.pi",
		#"say "abc" ~~ m:i/B/"#,
		"say <e i pi>",
		#"say "e".IO.e"#,
	])
	func elsewhere(_ code: String) throws {
		try expectNoConstant(code)
	}
}

// MARK: - rand

struct RandCase: Sendable, CustomTestStringConvertible {
	let code: String
	let old: String

	init(_ code: String, _ old: String) {
		self.code = code
		self.old = old
	}

	var testDescription: String { code }
}

@Suite("Parser: the forms of rand of other languages")
struct RandParserTests {
	static let cases: [RandCase] = [
		RandCase("rand()", "rand()"),
		RandCase("say rand()", "rand()"),
		RandCase("rand(3)", "rand(N)"),
		RandCase("rand($x)", "rand(N)"),
		RandCase("rand(3 + 4)", "rand(N)"),
		RandCase("rand 3", "rand(N)"),
		RandCase("rand $x", "rand(N)"),
		RandCase(#"my \rand = 4; rand()"#, "rand()"),
		RandCase("sub rand($x) { $x }; rand(3)", "rand(N)"),
	]

	@Test("they are X::Obsolete with what to write instead", arguments: RandParserTests.cases)
	func obsolete(_ testCase: RandCase) {
		let rejected = failure(of: testCase.code, declared: syntaxVariables)
		let replacement = testCase.old == "rand()" ? "rand" : "N.rand for Num or (^N).pick for Int result"
		#expect(rejected?.typeName == "X::Obsolete", "parsing \(testCase.code)")
		#expect(
			rejected?.primary.kind == .obsolete(old: testCase.old, replacement: replacement, when: "in Raku"),
			"parsing \(testCase.code)")
	}

	@Test("the error stands behind the word")
	func position() {
		let rejected = failure(of: "rand(3)")
		#expect(rejected?.primary.position == 4)
	}

	@Test("the message names both forms")
	func message() {
		let rejected = failure(of: "rand()")
		#expect(rejected?.primary.message.contains("Unsupported use of rand(). In Raku please use: rand.") == true)
	}

	@Test("the word alone is a term", arguments: ["rand", "rand < 1", "rand.WHAT", "rand( )", "say rand < 1"])
	func term(_ code: String) throws {
		_ = try tree(code)
	}
}

// MARK: - A word that is a number

@Suite("Parser: a word in angles that is a number")
struct NumberWordParserTests {
	@Test("one word with no space inside the angles and the spelling of a number is the number", arguments: [
		"<1+2i>", "<+1+2i>", "<1.5-2.5i>", "<1e0+2e0i>", "<1e-3-2e+3i>", "<.5+.5i>", "<0x1+2i>", "<0b1+0o7i>",
		"<\u{2212}1+2i>", "<-0-0i>", "<Inf+2i>", "<NaN+1i>", #"<Inf-Inf\i>"#, #"<1+Inf\i>"#, #"<1+2\i>"#,
		"<1/2>", "<-1/2>", "<+1/2>", "<\u{2212}1/2>", "<1/0>", "<0x10/2>", "<:13<01>/:13<07>>", "<:12<1a>/:12<7b>>",
		"<:16<10>+2i>",
	])
	func numbers(_ code: String) throws {
		let shown = try tree(code)
		#expect(shown.contains("(number-word "), "parsing \(code): \(shown)")
	}

	@Test("spaces inside the angles, or another spelling, leave a word", arguments: [
		"< 1+2i >", "<1+2i >", "< 1+2i>", "<2i>", "<1/2+3i>", "<1/2i>", "<1_0+2i>", "<1+-2i>", "<1.+2i>",
		"<1+2i+3i>", "<1+2I>", "<1+Infi>", "< 1/2 >", "<1/2 >", "<1.5/2>", "<1_0/2>", "<1/-2>", "<1/2/3>",
		"<:16<FF>+2i>", "<a b>",
	])
	func words(_ code: String) throws {
		let shown = try tree(code)
		#expect(!shown.contains("(number-word "), "parsing \(code): \(shown)")
		#expect(shown.contains("(words "), "parsing \(code): \(shown)")
	}

	@Test("the node shows the spelling", arguments: [
		TreeCase("<1+2i>", #"(number-word "1+2i")"#),
		TreeCase("<1/2>", #"(number-word "1/2")"#),
		TreeCase("< 1/2 >", #"(words "1/2")"#),
	])
	func spelled(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - sigil::( … )

@Suite("Parser: sigil::( … )")
struct IndirectVariableParserTests {
	@Test("a sigil in front of ::( … ) is a lookup that carries the sigil", arguments: [
		TreeCase("&::($x)", #"(call INDIRECT-NAME-LOOKUP (var $x) (str "&"))"#),
		TreeCase(#"&::("floor")"#, #"(call INDIRECT-NAME-LOOKUP (str "floor") (str "&"))"#),
		TreeCase(#"$::("x")"#, #"(call INDIRECT-NAME-LOOKUP (str "x") (str "$"))"#),
		TreeCase(#"@::("a")"#, #"(call INDIRECT-NAME-LOOKUP (str "a") (str "@"))"#),
		TreeCase(#"%::("h")"#, #"(call INDIRECT-NAME-LOOKUP (str "h") (str "%"))"#),
	])
	func lookups(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the result can be called")
	func called() throws {
		let shown = try tree(#"&::("floor")(3.5)"#)
		#expect(shown.contains(#"(call INDIRECT-NAME-LOOKUP (str "floor") (str "&"))"#), "\(shown)")
	}
}
