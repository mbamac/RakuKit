// Tests of the parser for the forms of a program's own operators and traits:
// the name of an operator written as quoted words or as an expression, its
// errors, terms and constants that name an operator, traits a program writes
// itself, a unit-scoped `MAIN`, and a regex literal in a condition.
//
// Expected values come from running the language; where the parser leaves a
// decision to a later pass, the test says what the tree holds instead.

import RakuKitSyntax
import Testing

/// The tree of the last statement of a program.
private func lastTree(_ code: String) throws -> String {
	let shown = try tree(code, declared: syntaxVariables)
	return shown.components(separatedBy: "\n").last ?? ""
}

private func field(_ name: String, of failure: ParseFailure?) -> SyntaxError.FieldValue? {
	return failure?.primary.fields.first { $0.name == name }?.value
}

@Suite("Parser: the written forms of an operator name")
struct OperatorNameFormParserTests {
	@Test("the name in any form is the routine a use looks for", arguments: [
		("sub infix:['+++']($a, $b) { 1 }; 1 +++ 2", "infix +++"),
		(#"sub prefix:["\x[2213]"]($x) { 1 }; ∓1"#, "∓"),
		(#"sub infix:["\c[MINUS-OR-PLUS SIGN]"]($a, $b) { 1 }; 1 ∓ 2"#, "infix ∓"),
		("sub circumfix:['@', '@']($a) { 1 }; @ 5 @", "circumfix:<@ @>"),
		("sub infix:['+']($a, $b) { 1 }; infix:['+'](2, 3)", "infix:<+>"),
		("sub infix:<<+++>>($a, $b) { 1 }; &infix:['+++']", "infix:<+++>"),
	])
	func forms(code: String, part: String) throws {
		let shown = try lastTree(code)
		#expect(shown.contains(part), "parsing \(code): \(shown)")
	}

	@Test("a name with the wrong number of parts is refused with the category and the number", arguments: [
		("sub infix:['o p']($a, $b) { }", "X::Syntax::AddCategorical::TooManyParts", "infix"),
		("sub infix:<a b>($a, $b) { }", "X::Syntax::AddCategorical::TooManyParts", "infix"),
		("sub prefix:<a b>($a) { }", "X::Syntax::AddCategorical::TooManyParts", "prefix"),
		("sub circumfix:< a | b >($a) { }", "X::Syntax::AddCategorical::TooManyParts", "circumfix"),
		("sub circumfix:<⌊⌋>($a) { }", "X::Syntax::AddCategorical::TooFewParts", "circumfix"),
		("sub postcircumfix:<a>($a, $b) { }", "X::Syntax::AddCategorical::TooFewParts", "postcircumfix"),
	])
	func parts(code: String, typeName: String, category: String) {
		let rejected = failure(of: code, declared: syntaxVariables)
		#expect(rejected?.typeName == typeName, "parsing \(code)")
		#expect(field("category", of: rejected) == .string(category), "parsing \(code)")
	}

	@Test("an empty, unknown or special name is refused", arguments: [
		("sub infix:<>($a, $b) { }", "X::Syntax::Extension::Null"),
		("sub infix:['']($a, $b) { }", "X::Syntax::Extension::Null"),
		("sub meow:<bar>($a) { }", "X::Syntax::Extension::Category"),
		("sub infix:<~~>($a, $b) { }", "X::Syntax::Extension::SpecialForm"),
		("sub infix:<:=>($a, $b) { }", "X::Syntax::Extension::SpecialForm"),
		("sub prefix:<|>($a) { }", "X::Syntax::Extension::SpecialForm"),
		("sub infix:[/./]($a, $b) { }", "X::Syntax::Extension::TooComplex"),
		("sub infix:[42]($a, $b) { }", "X::Syntax::Extension::TooComplex"),
		("sub infix:[$x]($a, $b) { }", "X::Syntax::Extension::TooComplex"),
		("sub a:sym<b> { }", "X::Syntax::Reserved"),
		("sub foo:sym<bar>() { }", "X::Syntax::Reserved"),
	])
	func refused(code: String, typeName: String) {
		#expect(failure(of: code, declared: syntaxVariables)?.typeName == typeName, "parsing \(code)")
	}

	@Test("infix:<;> declares a routine and leaves the table alone")
	func semicolon() throws {
		let shown = try tree("sub infix:<;>($a, $b) { }; my @c = 1; 2", declared: syntaxVariables)
		#expect(shown.components(separatedBy: "\n").count == 3, "\(shown)")
	}

	@Test("a term or a constant named like an operator is used like one", arguments: [
		"constant \\term:<ℵ₀> = 1; ℵ₀",
		"constant term:<zz> = 1; zz",
		"constant &infix:<op> = &infix:<*>; 1 op 2",
		"constant &postfix:<op> = &prefix:<?>; 1op",
		"my &infix:<op> = { 1 }; 1 op 2",
	])
	func declaredByConstant(code: String) throws {
		_ = try tree(code, declared: syntaxVariables)
	}

	@Test("a circumfix or postcircumfix variable adds no symbol", arguments: [
		"my &circumfix:<op po> = { 1 }; op 1 po", "my &postcircumfix:<op po> = { 1 }; 1op 2 po",
	])
	func circumfixVariable(code: String) {
		#expect(failure(of: code, declared: syntaxVariables) != nil, "parsing \(code)")
	}

	@Test("the precedence of a constant copies the operator it names")
	func copiedPrecedence() throws {
		#expect(
			try lastTree("constant &infix:<op> = &infix:<*>; 1 + 2 op 3") == "(infix + (int 1) (infix op (int 2) (int 3)))")
	}

	@Test("a tighter or looser operator named by its symbol groups around the standard one", arguments: [
		("sub infix:<op>($a, $b) is tighter<+> { }; 1 + 2 op 3", "(infix + (int 1) (infix op (int 2) (int 3)))"),
		("sub infix:<op>($a, $b) is looser«+» { }; 1 op 2 + 3", "(infix op (int 1) (infix + (int 2) (int 3)))"),
		("sub infix:<op>($a, $b) is equiv('*') { }; 1 + 2 op 3", "(infix + (int 1) (infix op (int 2) (int 3)))"),
		("sub infix:<op>($a, $b) is looser<*> is tighter<*> { }; 1 * 2 op 3", "(infix * (int 1) (infix op (int 2) (int 3)))"),
	])
	func symbolTraits(code: String, expected: String) throws {
		#expect(try lastTree(code) == expected, "parsing \(code)")
	}

	@Test("trait arguments that cannot be applied are refused", arguments: [
		("sub infix:<op>($a, $b) is tighter<nosuch> { }", "X::NoSuchSymbol"),
		("sub infix:<op>($a, $b) is tighter { }", "X::Comp::Trait::Invalid"),
		("sub infix:<op>($a, $b) is assoc<bogus> { }", "X::Comp::Trait::Invalid"),
		("sub infix:<op>($a, $b) is tighter(&uc) { }", "X::AdHoc"),
		("sub f is tighter<+> { }", "X::AdHoc"),
	])
	func refusedTraits(code: String, typeName: String) {
		#expect(failure(of: code, declared: syntaxVariables)?.typeName == typeName, "parsing \(code)")
	}

	@Test("another spelling of a standard operator is an operator of its own")
	func unicodeSpelling() throws {
		let code = "sub infix:<×>($a, $b) { }; 3 × 4; 3 * 4"
		let shown = try tree(code, declared: syntaxVariables).components(separatedBy: "\n")
		#expect(shown.count == 3)
		#expect(shown.dropFirst().first?.contains("×") == true, "\(shown)")
		#expect(shown.last?.contains("*") == true, "\(shown)")
	}
}

@Suite("Parser: traits of a program and built-in traits kept as data")
struct CustomTraitParserTests {
	private static let modifier = "multi trait_mod:<is>(Mu $r, :$foo!) { }; "

	@Test("a custom trait is accepted on every kind of declaration that takes it", arguments: [
		"sub f is foo(1) { }",
		"sub f is foo() { }",
		"sub f($a is foo) { }",
		"my $f = -> $a is foo(1) { }",
		"my $v is foo",
		"class A { method m is foo[1, 2] { } }",
		"class A { has $.x is rw is foo = 16 }",
	])
	func accepted(code: String) throws {
		_ = try tree(Self.modifier + code, declared: syntaxVariables)
	}

	@Test("without a trait_mod in sight the trait is unknown", arguments: [
		"sub f is foo { }", "class A { method m is foo { } }", "class A { has $.x is foo }", "my $v is foo", "sub f($a is foo) { }",
	])
	func withoutModifier(code: String) {
		#expect(failure(of: code, declared: [])?.typeName == "X::Comp::Trait::Unknown", "parsing \(code)")
	}

	@Test("hidden-from-USAGE, nodal and implementation-detail are read", arguments: [
		"sub f is hidden-from-USAGE { }", "class A { method m is nodal { } }", "sub f is implementation-detail { }",
	])
	func marks(code: String) throws {
		_ = try tree(code, declared: syntaxVariables)
	}

	@Test("trait_mod of a category the language has not is refused")
	func otherCategory() {
		#expect(failure(of: "sub trait_xx:<is>($a) { }", declared: [])?.typeName == "X::Syntax::Extension::Category")
	}
}

@Suite("Parser: a unit-scoped MAIN and require")
struct UnitMainParserTests {
	@Test("a unit-scoped sub is refused outside its place", arguments: [
		("class C { }; unit sub MAIN($x);", "X::UnitScope::TooLate"),
		("unit sub MAIN($x); unit sub MAIN($y);", "X::UnitScope::TooLate"),
		("unit sub foo($x);", "X::UnitScope::Invalid"),
		("unit multi sub MAIN($x);", "X::UnitScope::Invalid"),
		("proto sub MAIN; say 5", "X::UnitScope::Invalid"),
		("{ sub MAIN; }", "X::UnitScope::Invalid"),
	])
	func refused(code: String, typeName: String) {
		#expect(failure(of: code, declared: [])?.typeName == typeName, "parsing \(code)")
	}

	@Test("::?ROLE is a type of a parameter", arguments: [
		"role R { method m(::?ROLE:U:) { } }", "role R { method n(::?ROLE $o) { } }",
	])
	func roleType(code: String) throws {
		_ = try tree(code, declared: syntaxVariables)
	}

	@Test("require of a name alone is a statement that loads the module", arguments: ["require Foo::Bar;", "{ require Foo }"])
	func require(code: String) throws {
		let shown = try tree(code, declared: [])
		#expect(shown.contains("(require Foo"), "parsing \(code): \(shown)")
	}
}

@Suite("Parser: where clauses that give code twice")
struct StarBlockWhereParserTests {
	@Test("a block that is a star closure is refused in a parameter", arguments: [
		"sub f($a where { * < 5 }) { }",
		"sub f($a where { * < 5 or 1 }) { }",
		"sub f($a where { * < 5 || 1 }) { }",
		"sub f($a where { * < 5 && 1 }) { }",
		"sub f($a where { * < 5 // 1 }) { }",
	])
	func refused(code: String) {
		#expect(failure(of: code, declared: [])?.typeName == "X::Syntax::Malformed", "parsing \(code)")
	}

	@Test("a star closure in parentheses is a value of the block")
	func parenthesized() throws {
		_ = try tree("sub f($a where { (* < 5) }) { }", declared: [])
	}
}

@Suite("Parser: a regex literal where truth is tested")
struct RegexConditionParserTests {
	@Test("the literal is a match of the topic", arguments: [
		"if /a/ { }",
		"if 0 { } elsif /a/ { }",
		"unless /a/ { }",
		"while /a/ { }",
		"until /a/ { }",
		"repeat { } while /a/",
		"repeat while /a/ { }",
		"say 1 if /a/",
		"so /a/",
		"so(/a/)",
		"?/a/",
		"!/a/",
		"not /a/",
		"not(/a/)",
		"/a/ ?? 1 !! 2",
	])
	func condition(code: String) throws {
		let shown = try tree(code, declared: syntaxVariables)
		#expect(shown.contains("(match "), "parsing \(code): \(shown)")
	}

	@Test("a regex that is a value stays a regex", arguments: ["my $r = /a/", "say /a/ || 5"])
	func value(code: String) throws {
		let shown = try tree(code, declared: syntaxVariables)
		#expect(!shown.contains("(match "), "parsing \(code): \(shown)")
	}
}
