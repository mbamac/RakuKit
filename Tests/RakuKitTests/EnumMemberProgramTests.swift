// A value of an enumeration: its text, its accessors, its neighbours, its
// identity, the comparisons and arithmetic on it, its use as a key and in
// smartmatching, and what it binds to.
//
// Expected values come from running the language.

import RakuKit
import Testing

private let numbered = "enum E <a b c>; "
private let lettered = #"enum E (a => "x", b => "y"); "#
private let twins = "enum E (a => 1, b => 1); "

@Suite("Programs: the text and the accessors of an enum value")
struct EnumMemberTextProgramTests {
	static let textCases: [PrintedCase] = [
		PrintedCase(numbered + #"say a; say b.gist; say [a, b]"#, "a\nb\n[a b]\n"),
		PrintedCase(numbered + #"say ~b, " ", "{b}", " ", b.Str; put b; say b.raku"#, "b b b\nb\nE::b\n"),
		PrintedCase(lettered + #"say a; say a.gist; say [a, b]"#, "a\na\n[a b]\n"),
		PrintedCase(lettered + #"say ~a, "<{a}>", a.Str; put a; say a.raku"#, "x<x>x\nx\nE::a\n"),
		PrintedCase(numbered + #"say b.key, " ", b.value, " ", b.value.^name"#, "b 1 Int\n"),
		PrintedCase(numbered + #"say b.pair.raku, " ", b.kv.raku"#, #":b(1) ("b", 1)"# + "\n"),
		PrintedCase(lettered + #"say b.key, " ", b.value, " ", b.pair.raku"#, #"b y :b("y")"# + "\n"),
		PrintedCase(numbered + #"say b.Int.^name, " ", (+b).^name, " ", b.Numeric, " ", ?a, " ", ?b"#, "Int Int 1 False True\n"),
		PrintedCase(#"enum E (a => "", b => "z"); say ?a, ?b"#, "FalseTrue\n"),
		PrintedCase(#"enum E (A => 65, B => 7); say A.chr, " ", B.is-prime, " ", B.fmt('%03d')"#, "A True 007\n"),
		PrintedCase(#"enum E (bee => 65); say bee.uc, " ", bee.chars"#, "BEE 3\n"),
	]

	@Test("a value shows its key and holds its value", arguments: EnumMemberTextProgramTests.textCases)
	func text(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let typeCases: [PrintedCase] = [
		PrintedCase(numbered + #"say a.^name, " ", a.WHAT === E, " ", a.VAR.^name, " ", a.^roles.raku"#, "E True E ()\n"),
		PrintedCase(numbered + #"say a.HOW.^name"#, "Perl6::Metamodel::EnumHOW\n"),
		PrintedCase(numbered + #"say a ~~ Enumeration, " ", a ~~ NumericEnumeration"#, "True True\n"),
		PrintedCase(lettered + #"say a ~~ Enumeration, " ", a ~~ StringyEnumeration"#, "True True\n"),
		PrintedCase(numbered + #"say a.clone === a, " ", a.pick.raku"#, "True (E::a,).Seq\n"),
		PrintedCase(numbered + #"say a.enums.sort.raku"#, "(:a(0), :b(1), :c(2)).Seq\n"),
	]

	@Test("a value is an object of the enumeration", arguments: EnumMemberTextProgramTests.typeCases)
	func typed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the neighbours of an enum value")
struct EnumMemberNeighbourProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(numbered + #"say join " ", b.succ, b.pred, c.succ, a.pred"#, "c a c a\n"),
		// The order is that of the declaration, not of the values.
		PrintedCase(#"enum E (x => 10, y => 3, z => 7); say y.succ, " ", y.pred"#, "z x\n"),
		PrintedCase(numbered + #"my E $x = a; $x .= succ; say $x, " ", $x.^name"#, "b E\n"),
		// Increment and the assigning operators are arithmetic on the number.
		PrintedCase(numbered + #"my $x = a; $x++; say $x, " ", $x.^name"#, "1 Int\n"),
		PrintedCase(numbered + #"my $x = b; $x += 1; say $x.raku"#, "2\n"),
		PrintedCase(numbered + #"my E $x = a; try { $x++ }; say $!.^name"#, "X::TypeCheck::Assignment\n"),
		PrintedCase(numbered + #"say (a ... c).raku; say (c ... a).raku"#, "(E::a, E::b, E::c).Seq\n(E::c, E::b, E::a).Seq\n"),
		PrintedCase(numbered + #"my $r = a..c; say $r.min, " ", $r.max, " ", $r.list.raku"#, "a c (0, 1, 2)\n"),
		PrintedCase("enum E <a b c d>; say (a, b ... d).map(*.raku).join(\" \")", "E::a 1 2 3\n"),
	]

	@Test("succ, pred, ranges and sequences walk the declaration", arguments: EnumMemberNeighbourProgramTests.cases)
	func neighbours(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: comparing and computing with enum values")
struct EnumMemberOperationProgramTests {
	static let compareCases: [PrintedCase] = [
		PrintedCase(numbered + #"say a === a, " ", a === b, " ", a === 0, " ", a =:= E::a"#, "True False False True\n"),
		PrintedCase(twins + #"say a === b, " ", a == b, " ", a eqv b, " ", a eqv 1"#, "False True True False\n"),
		PrintedCase(numbered + #"enum F <p q>; say a eqv p, " ", a == p, " ", b < q, " ", a < q"#, "False True False True\n"),
		PrintedCase(numbered + #"say a < b, " ", b <=> a, " ", a eq "a", " ", a eq "0", " ", a leg b, " ", a cmp b"#, "True More True False Less Less\n"),
		PrintedCase(numbered + #"say (c, a, b).sort, " ", max(a, b)"#, "(a b c) b\n"),
		PrintedCase(#"enum E (a => "y", b => "x"); say (a, b).sort, " ", a eq "y""#, "(b a) True\n"),
		PrintedCase(twins + #"say (a, b, 1, a).unique.elems, " ", (a, b).Set.elems"#, "3 2\n"),
	]

	@Test("identity, equality and order", arguments: EnumMemberOperationProgramTests.compareCases)
	func comparisons(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let arithmeticCases: [PrintedCase] = [
		PrintedCase(numbered + #"say (b + 1).^name, " ", b + c, " ", -b, " ", (a, b, c).sum, " ", b +| c"#, "Int 3 -1 3 3\n"),
		PrintedCase(numbered + #"say (b / c).^name, " ", ((b, c) >>+>> 1).raku"#, "Rat (2, 3)\n"),
		PrintedCase(lettered + #"say a ~ b, " ", a x 2"#, "xy xx\n"),
	]

	@Test("arithmetic gives a plain value", arguments: EnumMemberOperationProgramTests.arithmeticCases)
	func arithmetic(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let keptCases: [PrintedCase] = [
		PrintedCase(numbered + #"say max(a, b).^name, " ", min(b, c).^name, " ", ([max] a, b).^name"#, "E E E\n"),
		PrintedCase(numbered + #"say (a || b).^name, " ", (b // c).^name, " ", b.item.^name, " ", b.floor.^name"#, "E E E E\n"),
		PrintedCase(numbered + #"say Int(b).^name; sub f(Int() $x) { $x.^name }; say f(b)"#, "E\nE\n"),
	]

	@Test("choosing among values keeps the value", arguments: EnumMemberOperationProgramTests.keptCases)
	func kept(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: enum values as keys and in smartmatching")
struct EnumMemberMatchingProgramTests {
	static let keyCases: [PrintedCase] = [
		PrintedCase(numbered + #"my %h; %h{b} = 5; say %h<b>, " ", %h.keys, " ", %h.keys[0].^name"#, "5 (b) Str\n"),
		PrintedCase(lettered + #"my %h; %h{a} = 5; say %h<x>"#, "5\n"),
		PrintedCase(numbered + #"my %h = (b) => 5, c => 6; say %h<b>, %h<c>"#, "56\n"),
		PrintedCase(numbered + #"my %h{E}; %h{a} = 1; say %h.keys[0].^name, " ", %h{a}"#, "E 1\n"),
		PrintedCase(numbered + #"my %h{E}; try { %h{1} = 2 }; say $!.^name, " ", $!.symbol"#, "X::TypeCheck::Binding::Parameter key\n"),
		PrintedCase(numbered + #"my %h{E}; try { %h<a> = 2 }; say $!.^name"#, "X::TypeCheck::Binding::Parameter\n"),
		PrintedCase(numbered + #"my @l = <x y z>; say @l[c]"#, "z\n"),
	]

	@Test("a hash takes the text of a value, an array its number", arguments: EnumMemberMatchingProgramTests.keyCases)
	func keys(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let matchCases: [PrintedCase] = [
		PrintedCase(numbered + #"say join " ", b ~~ b, 1 ~~ b, 1.0 ~~ b, "1" ~~ b, "b" ~~ b"#, "True True True True False\n"),
		PrintedCase(numbered + #"say join " ", b ~~ 1, b ~~ "b", b ~~ "1", so(b ~~ /b/)"#, "True True False True\n"),
		PrintedCase(numbered + #"say join " ", E ~~ a, Int ~~ a, Nil ~~ a, 1 ~~ E, a ~~ E, a ~~ Int"#, "False False False False True True\n"),
		PrintedCase(twins + #"say a ~~ b, " ", a ~~ a"#, "False True\n"),
		PrintedCase(numbered + #"enum F <p q>; say q ~~ b, " ", p ~~ b"#, "True False\n"),
		PrintedCase(lettered + #"say "x" ~~ a, " ", "a" ~~ a"#, "True False\n"),
		PrintedCase(numbered + #"for a, c, 1 { when b { say "b" }; when c { say "c" }; default { say "d" } }"#, "d\nc\nb\n"),
		PrintedCase(twins + #"given a { when b { say "b" }; default { say "no" } }"#, "no\n"),
		PrintedCase(numbered + #"say (a, b, 1, "b").grep(b).elems"#, "2\n"),
	]

	@Test("a value matches itself, and other things by the value it holds", arguments: EnumMemberMatchingProgramTests.matchCases)
	func matching(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: passing enum values")
struct EnumMemberBindingProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(numbered + #"sub f(Int $x) { $x.^name }; sub g(Cool $x) { $x.^name }; say f(b), g(b)"#, "EE\n"),
		PrintedCase(numbered + #"sub f(int $x) { $x.^name }; say f(b)"#, "Int\n"),
		PrintedCase(numbered + #"my int @n = a, b; say @n.raku"#, "array[int].new(0, 1)\n"),
		PrintedCase(numbered + #"sub f(Str() $x) { $x.raku }; say f(b)"#, #""b""# + "\n"),
		PrintedCase(numbered + #"my Int $x = b; say $x.^name"#, "E\n"),
		PrintedCase(numbered + #"sub f(a) { "ok" }; say f(a)"#, "ok\n"),
		PrintedCase(numbered + #"sub f($x where a) { "ok" }; say f(a), " ", f(0)"#, "ok ok\n"),
	]

	@Test("a value binds where its base type does, and stays a value", arguments: EnumMemberBindingProgramTests.cases)
	func binding(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(numbered + #"sub f(Str $x) { }; my $v = b; f($v)"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(numbered + #"sub f(a) { }; my $v = 0; f($v)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '<anon>'; expected E but got Int (0)"),
		RaisedCase(numbered + #"sub f(a) { }; f(b)"#, "X::TypeCheck::Binding::Parameter", "Constraint type check failed in binding to parameter '<anon>'; expected E::a but got E::b"),
		RaisedCase(twins + #"sub f(a) { }; f(b)"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(numbered + #"a = 5"#, "X::Assignment::RO", "Cannot modify an immutable E (a)"),
		RaisedCase(#"say "x"; "# + numbered + #"a := 5"#, "X::Bind::Rebind", "Cannot bind to 'a' because it is a term and terms cannot be rebound"),
		RaisedCase(numbered + #"E.a"#, "X::Method::NotFound", nil),
		RaisedCase(numbered + #"a.new"#, "X::Constructor::BadType", "Enum 'E' is insufficiently type-like to be instantiated. Did you mean\n'class'?"),
	]

	@Test("what a value does not bind to or allow", arguments: EnumMemberBindingProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
