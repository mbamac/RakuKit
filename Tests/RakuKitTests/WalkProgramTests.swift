// `.WALK`: the methods of a name in every class of an object, the orders and
// filters, `:roles`, and the `WalkList` that calls them.
//
// Expected values come from running the language.

import RakuKit
import Testing

// E is C is D; C is A is B; D is A. Every class has a method `m` and a
// submethod `s` giving its own name.
private let tree = #"class A { method m { "A" }; submethod s { "a" }; method f($x) { "A$x" } }; class B { method m { "B" }; submethod s { "b" }; method f($x) { "B$x" } }; class C is A is B { method m { "C" }; submethod s { "c" }; method n { } }; class D is A { method m { "D" }; submethod s { "d" } }; class E is C is D { method m { "E" }; submethod s { "e" } }; my $o = E.new; "#

@Suite("Programs: the order and the filters of WALK")
struct WalkOrderProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(tree + #"say $o.WALK(:name<m>).map({ $_($o) }).join, " ", $o.WALK("m", :canonical).map({ $_($o) }).join"#, "ECDAB ECDAB\n"),
		PrintedCase(tree + #"say $o.WALK(:name<s>).map({ $_($o) }).join"#, "ecdab\n"),
		PrintedCase(tree + #"say $o.WALK(:name<m>, :super).map({ $_($o) }).join"#, "CD\n"),
		PrintedCase(tree + #"say $o.WALK(:name<m>, :breadth).map({ $_($o) }).join"#, "ECDAB\n"),
		PrintedCase(tree + #"say $o.WALK(:name<m>, :descendant).map({ $_($o) }).join"#, "ABCDE\n"),
		PrintedCase(tree + #"say $o.WALK(:name<m>, :ascendant).map({ $_($o) }).join, " ", $o.WALK(:name<m>, :preorder).map({ $_($o) }).join"#, "ECABD ECABD\n"),
		PrintedCase(tree + #"say $o.WALK(:name<m>, :super, :descendant).map({ $_($o) }).join, " ", $o.WALK(:name<m>, :breadth, :preorder).map({ $_($o) }).join"#, "CD ECDAB\n"),
		PrintedCase(tree + #"say $o.WALK(:name<m>, :omit({ .^can("n") })).map({ $_($o) }).join"#, "DAB\n"),
		PrintedCase(tree + #"say $o.WALK(:name<m>, :include({ $^c.gist ~~ /<[CDE]>/ })).map({ $_($o) }).join"#, "ECD\n"),
		PrintedCase(tree + #"say $o.WALK(:name<m>, :include({ $^c.gist ~~ /<[CDE]>/ }), :omit({ .^can("n") })).map({ $_($o) }).join"#, "D\n"),
		PrintedCase(tree + #"say $o.WALK(:name<m>, :!methods).elems, " ", $o.WALK(:name<s>, :!submethods).elems"#, "0 0\n"),
		PrintedCase(tree + #"say $o.WALK(:name<n>).elems, " ", $o.WALK(:name<zz>).elems, " ", $o.WALK(:name<m>, :nope).elems"#, "1 0 5\n"),
		PrintedCase(tree + #"say E.WALK("m").elems, " ", E.WALK(:name<m>).elems"#, "5 5\n"),
		PrintedCase(tree + #"say $o.WALK(:name<m>) ~~ WalkList, " ", $o.WALK(:name<m>) ~~ List, " ", $o.WALK(:name<m>).invocant === $o"#, "True True True\n"),
		PrintedCase(tree + #"say $o.WALK(:name<m>)[0]($o)"#, "E\n"),
		PrintedCase(#"grammar G { }; say G.WALK(:name<parse>)[0].name; say 5.WALK("Str").elems > 0"#, "parse\nTrue\n"),
		PrintedCase(#"class A { method WALK($x) { "mine $x" } }; say A.WALK("m")"#, "mine m\n"),
	]

	@Test("orders, adverbs and filters", arguments: WalkOrderProgramTests.cases)
	func order(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"class A { }; A.new.WALK"#, "X::Multi::NoMatch", nil)
	]

	@Test("a name is required", arguments: WalkOrderProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: calling what a WalkList holds")
struct WalkListProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(tree + #"say $o.WALK(:name<m>).invoke.join, " ", $o.WALK(:name<m>)().join, " ", $o.WALK(:name<m>).invoke.^name"#, "ECDAB ECDAB Seq\n"),
		PrintedCase(tree + #"say $o.WALK(:name<m>).reverse.invoke.join, " ", $o.WALK(:name<m>).reverse ~~ WalkList"#, "BADCE True\n"),
		PrintedCase(tree + #"say $o.WALK("f").invoke(1).join(" "), " ", $o.WALK("f")(2).join(" ")"#, "A1 B1 A2 B2\n"),
		// Each `Seq` keeps the arguments it was made with.
		PrintedCase(tree + #"my $w = $o.WALK("f"); my $a = $w.invoke(1); my $b = $w.invoke(2); say $a.join(" "), "|", $b.join(" ")"#, "A1 B1|A2 B2\n"),
		PrintedCase(#"class P { method g(|c) { c.raku } }; say P.new.WALK("g").invoke(\(3)).head; say P.new.WALK("g").($(\(3))).head"#, "\\(3)\n\\(\\(3))\n"),
		// A method is called only when its result is asked for.
		PrintedCase(#"my @order; class C1 { method foo { @order.push("C1") } }; class C2 is C1 { method foo { @order.push("C2") } }; class C3 is C2 { method foo { @order.push("C3") } }; for C3.new.WALK("foo")() { print @order.join(","), ";" }"#, "C3;C3,C2;C3,C2,C1;"),
		PrintedCase(#"class A { method f { |(1, 2) } }; class B is A { method f { () } }; say B.new.WALK("f").invoke.elems, " ", B.new.WALK("f").invoke[0].raku"#, "2 ()\n"),
		PrintedCase(#"class A { method f(Int $x) { $x } }; class B is A { method f(Str $x) { $x } }; try B.new.WALK("f").invoke(1).eager; say $!.^name"#, "X::TypeCheck::Binding::Parameter\n"),
		PrintedCase(#"class A { method f(Int $x) { $x } }; class B is A { method f(Str $x) { $x } }; my @r = B.new.WALK("f").quiet.invoke(1); say @r[0].^name, " ", @r[0].exception ~~ X::TypeCheck::Binding, " ", @r[1]"#, "Failure True 1\n"),
		PrintedCase(tree + #"say $o.WALK(:name<m>).is-quiet, " ", $o.WALK(:name<m>).quiet.is-quiet, " ", $o.WALK(:name<m>).quiet.quiet(False).is-quiet"#, "False True False\n"),
		PrintedCase(#"class A { method m { "A" } }; class B is A { method m { "B" ~ callsame } }; say B.new.WALK("m").invoke.join(" ")"#, "BA A\n"),
	]

	@Test("invoke, arguments, quiet and laziness", arguments: WalkListProgramTests.cases)
	func invoked(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

private let roles = #"role R1 { submethod sm { $?PACKAGE.^name }; method m { $?PACKAGE.^name.lc } }; role R2 { submethod sm { $?PACKAGE.^name }; method m { $?PACKAGE.^name.lc } }; class C1 does R1 { submethod sm { $?PACKAGE.^name }; method m { $?PACKAGE.^name.lc } }; class C2 does R2 is C1 { submethod sm { $?PACKAGE.^name }; method m { $?PACKAGE.^name.lc } }; "#

@Suite("Programs: WALK with the submethods of roles")
struct WalkRoleProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(roles + #"say C2.new.WALK("sm", :roles).invoke.join(" ")"#, "C2 R2 C1 R1\n"),
		// Methods of roles are in the classes already.
		PrintedCase(roles + #"say C2.new.WALK("m", :roles).invoke.join(" ")"#, "c2 c1\n"),
	]

	@Test(":roles", arguments: WalkRoleProgramTests.cases)
	func roleSubmethods(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
