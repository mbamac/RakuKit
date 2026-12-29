// Declaring an enumeration: the forms of the list of keys, the values the keys
// get, the type the values are based on, the anonymous forms, and what is
// refused.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: the list of an enumeration")
struct EnumListProgramTests {
	static let formCases: [PrintedCase] = [
		PrintedCase(#"enum E <a b c>; say join " ", a.value, b.value, c.value"#, "0 1 2\n"),
		PrintedCase(#"enum E << a b >>; say b.value"#, "1\n"),
		PrintedCase(#"enum E «a b»; say b.value"#, "1\n"),
		PrintedCase(#"enum E<a b>; say b.value"#, "1\n"),
		PrintedCase(#"enum E(<a b>); say b.value"#, "1\n"),
		PrintedCase(#"constant K = <p q>; enum E (K); say q.value"#, "1\n"),
		PrintedCase(#"constant @k = <p q>; enum E (|@k, 'r'); say r.value"#, "2\n"),
		PrintedCase(#"enum E ('a'..'c'); say c.value"#, "2\n"),
		PrintedCase(#"enum E (<a b> X~ <x y>); say by.value"#, "3\n"),
		PrintedCase(#"enum E (<a b> Z=> 7, 9); say b.value"#, "9\n"),
		PrintedCase(#"enum E (do { 'a', 'b' }); say b.value"#, "1\n"),
		// Pairs of the colon form count inside quoting, not inside angle brackets.
		PrintedCase(#"enum E «:a(3) b»; say a.value, " ", b.value"#, "3 4\n"),
		PrintedCase(#"enum E «:a<x> b»; say a.value, " ", b.value"#, "x y\n"),
		PrintedCase(#"enum E <:a(1) b>; say E::{':a(1)'}.value, " ", b.value"#, "0 1\n"),
		PrintedCase(#"enum E <<a 'b c' d>>; say E::{'b c'}.value, " ", d.value"#, "1 2\n"),
		PrintedCase(#"enum E ('a b', '+', '1x'); say E::{'a b'}.value, E::{'+'}.value, E::{'1x'}.value"#, "012\n"),
		PrintedCase(#"enum E <a-b c>; say E::<a-b>.raku"#, "E::<a-b>\n"),
	]

	@Test("every form of the list names the keys", arguments: EnumListProgramTests.formCases)
	func forms(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let countingCases: [PrintedCase] = [
		PrintedCase(#"enum E (:a(5), 'b', :c(2), 'd'); say join " ", a.value, b.value, c.value, d.value"#, "5 6 2 3\n"),
		PrintedCase(#"enum E (a => 'x', 'b'); say a.value, " ", b.value"#, "x y\n"),
		PrintedCase(#"enum E (a => 1.5, 'b'); say b.value, " ", b.value.^name"#, "2.5 Rat\n"),
		PrintedCase(#"enum E (a => 18446744073709551615, 'b'); say b.value"#, "18446744073709551616\n"),
		PrintedCase(#"enum E (a => 1, b => 1); say E(1), " ", E.enums.elems"#, "b 2\n"),
		PrintedCase(#"enum E <a a>; say E.^enum_value_list.elems, " ", E.enums<a>"#, "2 1\n"),
		PrintedCase(#"my @k = <a b>; enum E (@k); say E.enums.elems"#, "0\n"),
		// A list element that is neither a string nor a pair gives its text as a key.
		PrintedCase(#"enum E (1, 2); say E::{'2'}.value"#, "1\n"),
	]

	@Test("a key without a value follows the one before", arguments: EnumListProgramTests.countingCases)
	func counting(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// The list is worked out once, while the program is compiled.
	static let timeCases: [PrintedCase] = [
		PrintedCase(#"say "run"; enum E (do { say "build"; <a b> })"#, "build\nrun\n"),
		PrintedCase(#"for 1..3 { enum E (do { say "build"; <a b> }) }; say "end""#, "build\nend\n"),
		PrintedCase(#"sub f { enum E (do { say "build"; <a b> }); b.value }; say f(), f()"#, "build\n11\n"),
		PrintedCase(#"BEGIN my $n = 7; enum E (a => $n); say a.value"#, "7\n"),
	]

	@Test("the expression is evaluated once, before the program runs", arguments: EnumListProgramTests.timeCases)
	func compileTime(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the base type of an enumeration")
struct EnumBaseTypeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"enum E <a b>; say a.^mro.raku"#, "(E, Int, Cool, Any, Mu)\n"),
		PrintedCase(#"enum E (a => "x"); say a.^mro.raku"#, "(E, Str, Cool, Any, Mu)\n"),
		PrintedCase(#"enum E (a => 1.5, "b"); say a.^mro.raku; say (a + b).^name, " ", a ~~ Int, " ", a.numerator"#, "(E, Rat, Cool, Any, Mu)\nRat False 3\n"),
		PrintedCase(#"enum E (a => 1e0, "b"); say (a + b).^name, " ", a.^mro.raku"#, "Num (E, Num, Cool, Any, Mu)\n"),
		PrintedCase(#"enum E (a => [1, 2]); say a.elems, " ", a ~~ Array"#, "2 True\n"),
		PrintedCase(#"class C { has $.v; method m { "m" } }; enum E (a => C.new(v => 3)); say a.m, a.v, " ", a.value.^name"#, "m3 C\n"),
		PrintedCase(#"enum E (Lies => False, Truth => True); say Truth + 1, " ", Truth == True, " ", Truth ~~ Int, " ", Truth.value"#, "2 True True True\n"),
		PrintedCase(#"enum E (Lies => False, Truth => True); say Truth.^mro.map(*.^name).join(" "); say Truth ~~ Enumeration, " ", Truth.pair.key, " ", Truth.pair.value.raku"#, "E Bool Int Cool Any Mu\nTrue Truth Bool::True\n"),
		PrintedCase(#"enum E (Lies => False, Truth => True); say Truth, " ", Lies.succ, " ", Truth.pred, " ", E(True), " ", True ~~ E"#, "Truth Truth Lies Truth False\n"),
		PrintedCase(#"enum E (Lies => False, Truth => True); say (so Lies).^name, " ", (?Truth).raku, " ", (5 ~~ Truth).raku"#, "Bool Bool::True Bool::True\n"),
		PrintedCase(#"enum E (a => <42>); say a + 1, " ", a ~ "x", " ", a.Str, " ", a eq "42", " ", a ~~ Int, " ", a ~~ Str"#, "43 42x a True True True\n"),
		PrintedCase(#"enum E (a => <42>); say E(42), E("42"), " ", 42 ~~ a, " ", "42" ~~ a, " ", a === a"#, "aa True False True\n"),
		PrintedCase(#"my Int enum E <a b>; say b.value, " ", b ~~ Int"#, "1 True\n"),
		PrintedCase(#"my Cool enum C (a => 1, b => "bar"); say a, " ", b, " ", a.Str, " ", b.Str, " ", b ~~ Str"#, "a b a bar False\n"),
		PrintedCase(#"my Cool enum C (a => 1, b => "bar"); say a.^mro.raku"#, "(C, Cool, Any, Mu)\n"),
	]

	@Test("the values are of the type of the first value", arguments: EnumBaseTypeProgramTests.cases)
	func based(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: enumerations without a name, and the value of a declaration")
struct AnonymousEnumProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $m = enum <a b c>; say $m.^name, " ", $m<c>, " ", b.value, " ", $m<c>.^name"#, "Map 2 1 Int\n"),
		PrintedCase(#"enum <a b>; say a.raku, " ", a.^name eq """#, "::a True\n"),
		PrintedCase(#"enum :: <a b>; say b.value"#, "1\n"),
		PrintedCase(#"anon enum E <a b>; say b.value"#, "1\n"),
		PrintedCase(#"anon enum E <a b>; enum E <c d>; say d.value"#, "1\n"),
		PrintedCase(#"my $m = enum Foo <x y>; say $m<y>, " ", $m.^name"#, "1 Map\n"),
		PrintedCase(#"sub f { enum E <a b> }; say f().^name, " ", f()<b>"#, "Map 1\n"),
		PrintedCase(#"say (enum E <a b>).sort.raku"#, "(:a(0), :b(1)).Seq\n"),
		PrintedCase(#"my enum Foo::E <a b>; say Foo::E.^name, " ", Foo::E.gist, " ", Foo::E.raku; say b.value"#, "Foo::E (E) Foo::E\n1\n"),
	]

	@Test("a declaration is a map of keys to values", arguments: AnonymousEnumProgramTests.cases)
	func anonymous(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: traits of the declaration of an enumeration")
struct EnumDeclarationTraitProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"role R { method m { "r" ~ self.key } }; enum E does R <a b>; say b.m, " ", a ~~ R, " ", a.^roles.raku"#, "rb True ()\n"),
		PrintedCase(#"role R { method m { 1 } }; my enum E does R <a b>; say E::a.m + b.m"#, "2\n"),
	]

	@Test("a role composed by an enumeration serves its values", arguments: EnumDeclarationTraitProgramTests.cases)
	func composed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: enumerations that are refused")
struct EnumDeclarationRefusalProgramTests {
	private static let noList = "An enum must supply an expression using <>, «», or ()"

	static let listCases: [RaisedCase] = [
		RaisedCase(#"say "x"; enum E;"#, "X::Comp::AdHoc", noList),
		RaisedCase(#"say "x"; enum E 'a';"#, "X::Comp::AdHoc", noList),
		RaisedCase(#"say "x"; enum E [1, 2];"#, "X::Comp::AdHoc", noList),
		RaisedCase(#"say "x"; enum E :a(1);"#, "X::Comp::AdHoc", noList),
		RaisedCase(#"say "x"; enum E 5;"#, "X::Comp::AdHoc", noList),
		RaisedCase(#"say "x"; enum E of Int <a b>"#, "X::Comp::AdHoc", nil),
		RaisedCase(#"say "x"; enum E <a b> of Int"#, "X::Comp::AdHoc", nil),
	]

	@Test("a declaration without a list", arguments: EnumDeclarationRefusalProgramTests.listCases)
	func list(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let valueCases: [RaisedCase] = [
		RaisedCase(#"say "x"; enum E (a => 1, b => "x")"#, "X::Comp::TypeCheck", #"Type check failed in enum E::b definition; expected Int but got Str ("x")"#),
		RaisedCase(#"say "x"; enum E (a => 1.5, b => 2)"#, "X::Comp::TypeCheck", nil),
		RaisedCase(#"say "x"; enum E (a => True, b => 1)"#, "X::Comp::TypeCheck", nil),
		RaisedCase(#"say "x"; enum E (a => 1, b => True)"#, "X::Comp::TypeCheck", nil),
		RaisedCase(#"say "x"; enum E (a => <42>, "b")"#, "X::Comp::TypeCheck", nil),
		RaisedCase(#"say "x"; my Str enum E <a b>"#, "X::Comp::TypeCheck", nil),
		RaisedCase(#"say "x"; enum E (a => Int)"#, "X::NYI", "Using a type object as a value for an enum not yet implemented. Sorry."),
	]

	@Test("values that do not go together", arguments: EnumDeclarationRefusalProgramTests.valueCases)
	func values(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let scopeCases: [RaisedCase] = [
		RaisedCase(#"say "x"; state enum E <a>"#, "X::Declaration::Scope", "Cannot use 'state' with enum declaration"),
		RaisedCase(#"say "x"; class C { has enum E <a> }"#, "X::Declaration::Scope", "Cannot use 'has' with enum declaration"),
		RaisedCase(#"say "x"; role R { enum E <a> }"#, "X::Declaration::OurScopeInRole", nil),
		RaisedCase(#"say "x"; subset E of Int; enum E <a>"#, "X::Redeclaration", "Redeclaration of symbol 'E'."),
	]

	@Test("a declaration in the wrong place", arguments: EnumDeclarationRefusalProgramTests.scopeCases)
	func scope(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	@Test("unknown words in the list do not compile")
	func unknownWords() throws {
		try expectNotCompiled("enum E (Cat, Dog)")
	}

	static let traitCases: [RaisedCase] = [
		RaisedCase(#"say "x"; enum E is nosuch <a>"#, "X::Inheritance::UnknownParent", nil),
		RaisedCase(#"say "x"; class C { }; enum E is C <a>"#, "X::AdHoc", "Base type has already been set for E"),
		RaisedCase(#"say "x"; enum E does Nope <a>"#, "X::InvalidType", "Invalid typename 'Nope'"),
		RaisedCase(#"say "x"; enum E does Int <a>"#, "X::Composition::NotComposable", "Int is not composable, so E cannot compose it"),
	]

	@Test("a trait that does not fit", arguments: EnumDeclarationRefusalProgramTests.traitCases)
	func traits(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
