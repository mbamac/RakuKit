// Tests of the placeholder variables (`$^a`), the branches and modifiers that
// test definedness (`with`, `orwith`, `without`), `do`, and the class without
// a name.

import RakuKitSyntax
import Testing

private func fieldText(_ error: SyntaxError?, _ name: String) -> String? {
	guard let field = error?.fields.first(where: { $0.name == name }) else {
		return nil
	}
	if case .string(let text) = field.value {
		return text
	}
	return nil
}

// MARK: - Placeholder variables

@Suite("Parser: placeholder variables")
struct PlaceholderParserTests {
	@Test("a block takes its placeholders as parameters, in the order of their names", arguments: [
		TreeCase("$f = { $^a + $^b }", "(assign item (var $f) (block (placeholders $^a $^b) (infix + (var $^a) (var $^b))))"),
		TreeCase("$f = { $^b - $^a }", "(assign item (var $f) (block (placeholders $^a $^b) (infix - (var $^b) (var $^a))))"),
		TreeCase("$f = { $^a + $^a }", "(assign item (var $f) (block (placeholders $^a) (infix + (var $^a) (var $^a))))"),
		TreeCase("$f = { $^a + $a }", "(assign item (var $f) (block (placeholders $^a) (infix + (var $^a) (var $a))))"),
		TreeCase("{ $^a }", "(block (placeholders $^a) (var $^a))"),
		TreeCase("{ $^a; { $^b } }", "(block (placeholders $^a) (var $^a) (block (placeholders $^b) (var $^b)))"),
	])
	func blocks(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: ["$f"])
	}

	@Test("a routine without a signature and a block of a statement take placeholders as well", arguments: [
		TreeCase("sub f { $^a }", "(sub f (block (placeholders $^a) (var $^a)))"),
		TreeCase("if 5 { say $^a }", "(cond (if (int 5) (block (placeholders $^a) (call say (var $^a)))))"),
	])
	func routinesAndStatements(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("a block that starts with a placeholder and a fat arrow is a block, not a hash")
	func blockNotHash() throws {
		let shown = try tree("my $g = { $^a => 1 }", declared: [])
		#expect(shown.hasPrefix("(my $g (= (block (placeholders $^a)"), "\(shown)")
	}

	@Test("the environment hears each placeholder once, at its first use")
	func declaredOnce() throws {
		let environment = TestEnvironment()
		_ = try Parser.parse("my $g = { $^b + $^a + $^b + $a }", environment: environment)
		#expect(environment.declarationLog.filter { $0.hasPrefix("placeholder") } == ["placeholder $^b", "placeholder $^a"])
	}

	@Test("a placeholder where nothing takes parameters is an error, typed by the place", arguments: [
		("$^a", "X::Placeholder::Mainline"),
		("class A { $^a }", "X::Placeholder::Block"),
		("CATCH { $^a }", "X::Placeholder::Block"),
		("class A { has $.x = $^a }", "X::Placeholder::Attribute"),
		("sub f($y) { $^a }", "X::Signature::Placeholder"),
		("my $g = -> $y { $^a }", "X::Signature::Placeholder"),
		("my $g = -> { $^a }", "X::Signature::Placeholder"),
	])
	func errors(code: String, typeName: String) {
		let rejected = failure(of: code, declared: [])
		#expect(rejected?.primary.typeName == typeName, "parsing \(code)")
		#expect(fieldText(rejected?.primary, "placeholder") == "$^a", "parsing \(code)")
	}
}

// MARK: - with, orwith, without

@Suite("Parser: branches that test definedness")
struct WithBranchParserTests {
	@Test("with, orwith and without are branches of a conditional statement", arguments: [
		TreeCase("with 1 { 2 }", "(cond (with (int 1) (block (int 2))))"),
		TreeCase("without 1 { 2 }", "(cond (without (int 1) (block (int 2))))"),
		TreeCase("with 5 -> $y { }", "(cond (with (int 5) (sig (param $y)) (block)))"),
		TreeCase(
			"with 1 { 2 } orwith 3 { 4 } else { 5 }",
			"(cond (with (int 1) (block (int 2))) (orwith (int 3) (block (int 4))) (else (block (int 5))))"),
		TreeCase("with 1 { } elsif 2 { } else { }", "(cond (with (int 1) (block)) (elsif (int 2) (block)) (else (block)))"),
		TreeCase("if 1 { } orwith 2 { }", "(cond (if (int 1) (block)) (orwith (int 2) (block)))"),
		TreeCase("with $x { .say }", "(cond (with (var $x) (block (method say (var $_)))))"),
	])
	func branches(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the keyword of a branch says that it tests definedness")
	func keywords() throws {
		// A statement that ends with a block needs a line end or a semicolon
		// before the next one on the same line.
		let statements = try parsedStatements("with 1 { } orwith 2 { }\nwithout 3 { }")
		guard case .conditional(let first) = statements[0].kind, case .conditional(let second) = statements[1].kind else {
			Issue.record("not conditionals")
			return
		}
		#expect(first.branches.map { $0.keyword } == [.with, .orwith])
		#expect(first.branches.allSatisfy { $0.keyword.testsDefinedness })
		#expect(second.branches.map { $0.keyword } == [.without])
	}

	@Test("a modifier tests definedness and may be followed by a loop", arguments: [
		TreeCase("say $_ with 5", "(mod (call say (var $_)) (with (int 5)))"),
		TreeCase("say $_ without 5", "(mod (call say (var $_)) (without (int 5)))"),
		TreeCase(
			"say $_ with 5 for 1, 2",
			"(mod (call say (var $_)) (with (int 5)) (for (list , (int 1) (int 2))))"),
		TreeCase("($_ with $x)", "(group (mod (var $_) (with (var $x))))"),
	])
	func modifiers(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a modifier after a with modifier is a missing semicolon")
	func secondModifier() {
		let rejected = failure(of: "say 1 with 5 if 1")
		#expect(rejected?.primary.kind == .confused(reason: "Missing semicolon"))
	}

	@Test("without takes no else or orwith", arguments: ["else", "orwith"])
	func withoutElse(word: String) {
		let rejected = failure(of: "without 1 { } \(word) { }")
		#expect(rejected?.primary.typeName == "X::Syntax::WithoutElse", "after \(word)")
		#expect(fieldText(rejected?.primary, "keyword") == word)
	}

	@Test("unless takes no orwith")
	func unlessOrwith() {
		#expect(failure(of: "unless 1 { } orwith 2 { }")?.primary.typeName == "X::Syntax::UnlessElse")
	}
}

// MARK: - do

@Suite("Parser: do")
struct DoParserTests {
	@Test("do runs a block or a statement where it stands", arguments: [
		TreeCase("do { 1 }", "(do (block (int 1)))"),
		TreeCase("do { }", "(do (block))"),
		TreeCase("do 6", "(do (int 6))"),
		TreeCase("my $y = do { 1; 2 }", "(my $y (= (do (block (int 1) (int 2)))))"),
		TreeCase("do if 1 { 2 }", "(do (cond (if (int 1) (block (int 2)))))"),
	])
	func forms(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - A class without a name

@Suite("Parser: the class without a name")
struct AnonymousClassParserTests {
	@Test("a class without a name has the name of an anonymous one", arguments: [
		TreeCase("class { }", "(class <anon> (block))"),
		TreeCase("class { method m { 1 } }", "(class <anon> (block (method m (block (int 1)))))"),
		TreeCase("my $c = class { }", "(my $c (= (class <anon> (block))))"),
	])
	func forms(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the class declares no type, so two of them do not clash and a later class of any name is free")
	func declaresNothing() throws {
		let environment = TestEnvironment()
		_ = try Parser.parse("my $c = class { }; my $d = class { }; class A { }", environment: environment)
		#expect(environment.declaredTypes.map { $0.symbol.name.text } == ["A"])
	}

	@Test("the body is a scope of a class")
	func bodyScope() throws {
		let environment = TestEnvironment()
		_ = try Parser.parse("my $c = class { method m { $?CLASS } }", environment: environment)
		#expect(environment.openedKinds.contains { kind in
			if case .classBody = kind {
				return true
			}
			return false
		})
	}
}
