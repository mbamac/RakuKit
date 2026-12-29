// Types built while the program runs, through `new_type` and the methods of the
// metaobject, and a metaclass of the program: the calls it gets when a class is
// declared and what `callsame` reaches.
//
// Expected values come from running the language.

import RakuKit
import Testing

private let newT = #"my $t = Metamodel::ClassHOW.new_type(:name<T>); "#

@Suite("Programs: a type made by new_type")
struct NewTypeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(newT + #"say $t.^name, " ", $t.HOW ~~ Metamodel::ClassHOW, " ", $t.^compose === $t"#, "T True True\n"),
		PrintedCase(#"my $a = Metamodel::ClassHOW.new_type(:name<T>); my $b = Metamodel::ClassHOW.new_type(:name<T>); say $a === $b, " ", $a.HOW === $b.HOW"#, "False False\n"),
		PrintedCase(#"my $t = Metamodel::ClassHOW.new_type; say so $t.^name ~~ /^ '<anon|' \d+ '>' $/"#, "True\n"),
		PrintedCase(#"my $t = Metamodel::ClassHOW.new_type(:name<T>, :ver("1.2"), :auth<me>); $t.^compose; say $t.^ver.raku, " ", $t.^auth"#, "\"1.2\" me\n"),
		PrintedCase(newT + #"$t.^compose; say $t ~~ Any, " ", $t.^mro.map(*.^name).join(" "), " ", $t.new.^name"#, "True T Any Mu T\n"),
		// Before composing only the parents that were added are there.
		PrintedCase(newT + #"say $t ~~ Mu, " ", $t ~~ Any, " ", $t.^mro.map(*.^name).join(" "), " ", $t.^parents(:all).elems"#, "True True T Any Mu 2\n"),
		// It inherits from `Any` at once, so it has a constructor already.
		PrintedCase(newT + "say $t.new.^name", "T\n"),
		PrintedCase(newT + #"$t.^add_method("m", method () { "M" }); say $t.m, " ", $t.^lookup("m").defined, " ", $t.^can("m").elems"#, "M True 1\n"),
		PrintedCase(newT + #"$t.^add_method("m", method () { "M" }); $t.^compose; say $t.new.m"#, "M\n"),
		// The name of the block stays its own.
		PrintedCase(newT + #"sub foo($self) { "s" }; $t.^add_method("bar", &foo); $t.^compose; say $t.new.bar, " ", $t.^lookup("bar").name"#, "s foo\n"),
		PrintedCase(newT + #"$t.^add_method("m", -> $self, $x { "b$x" }); $t.^compose; say $t.new.m(1)"#, "b1\n"),
		PrintedCase(newT + #"$t.^add_method("gist", method () { "my gist" }); $t.^compose; say $t.new"#, "my gist\n"),
	]

	@Test("names, parents and methods", arguments: NewTypeProgramTests.cases)
	func made(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"Metamodel::ClassHOW.new_type(:repr<Nope>)"#, "X::AdHoc", "Lookup by name of unknown REPR: Nope"),
		RaisedCase(#"my $t = Metamodel::ClassHOW.new_type(:name<T>, :repr<Uninstantiable>); $t.^compose; $t.new"#, "X::AdHoc", "You cannot create an instance of this type (T)"),
		RaisedCase(newT + #"$t.^add_method("m", method () { }); $t.^add_method("m", method () { })"#, "X::Method::Duplicate", "Package 'T' already has a method 'm' (did you mean to declare a multi method?)"),
	]

	@Test("what new_type and add_method refuse", arguments: NewTypeProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: multi methods, attributes, parents and roles added to a built type")
struct BuiltTypeMemberProgramTests {
	static let cases: [PrintedCase] = [
		// A multi candidate is seen only after composing.
		PrintedCase(newT + #"$t.^add_multi_method("m", method (Int $x) { "int" }); $t.^add_multi_method("m", method (Str $x) { "str" }); $t.^compose; say $t.m(1), " ", $t.m("a")"#, "int str\n"),
		PrintedCase(newT + #"$t.^add_multi_method("m", method ($x) { "one" }); $t.^compose; say $t.m(1)"#, "one\n"),
		PrintedCase(#"class P { multi method m(Int) { "P" } }; "# + newT + #"$t.^add_parent(P); $t.^add_multi_method("m", my method m(Str) { "T" }); $t.^compose; say $t.m(1), " ", $t.m("a")"#, "P T\n"),
		PrintedCase(newT + #"$t.^add_multi_method("m", method (Int $x) { "i" }); $t.^compose; $t.^add_multi_method("m", method (Str $x) { "s" }); $t.^compose; say $t.m(1), $t.m("a")"#, "is\n"),
		PrintedCase(#"class P { method p { "P" } }; class Q { method q { "Q" } }; "# + newT + #"$t.^add_parent(P); $t.^add_parent(Q); $t.^compose; say $t.p, $t.q, " ", $t.^mro.map(*.^name).join(" ")"#, "PQ T P Q Any Mu\n"),
		PrintedCase(newT + #"$t.^add_attribute(Attribute.new(:name<$!x>, :type(Int), :package($t), :has_accessor)); $t.^compose; say $t.new(x => 5).x, " ", $t.new(x => 5).raku"#, "5 T.new(x => 5)\n"),
		PrintedCase(newT + #"my $a = Attribute.new(:name<$!x>, :type(Int), :package($t), :has_accessor); $a.set_build(9); $t.^add_attribute($a); $t.^compose; say $t.new.x"#, "9\n"),
		PrintedCase(newT + #"my $a = Attribute.new(:name<$!x>, :type(Any), :package($t), :has_accessor); $a.set_build(-> | { "built" }); $t.^add_attribute($a); $t.^compose; say $t.new.x"#, "built\n"),
		PrintedCase(newT + #"$t.^add_attribute(Attribute.new(:name<@!x>, :type(Positional), :package($t), :has_accessor)); $t.^compose; my $o = $t.new; $o.x.push(1); say $o.x.^name, " ", $o.x.elems"#, "Array 1\n"),
		PrintedCase(newT + #"$t.^add_attribute(Attribute.new(:name<$!x>, :type(Any), :package(Int), :has_accessor)); $t.^compose; say $t.^attributes[0].package === $t"#, "True\n"),
		PrintedCase(newT + #"$t.^add_attribute(Attribute.new(:name<$!x>, :type(Int), :package($t), :has_accessor, :rw)); $t.^compose; my $o = $t.new; $o.x = 3; say $o.x"#, "3\n"),
		// A role added to a type is its role before composing already.
		PrintedCase(#"role R { method r { "r" } }; "# + newT + #"$t.^add_role(R); say $t ~~ R, " ", $t.^roles.elems; $t.^compose; say $t.r, " ", $t ~~ R, " ", $t.^roles.map(*.^name).join"#, "True 1\nr True R\n"),
		// A parent that is hidden is added all the same, and a named argument
		// `new_type` does not know is left alone.
		PrintedCase(#"class A { }; class B is hidden { }; "# + newT + #"$t.^add_parent(A); $t.^add_parent(B, :hides); $t.^compose; say $t.^parents.map(*.^name).join(" ")"#, "A B\n"),
		PrintedCase(#"my $t = Metamodel::ClassHOW.new_type(:name<T>, :nope<1>); say $t.^name"#, "T\n"),
		PrintedCase(#"role R[::T] { method t { T.^name } }; "# + newT + #"$t.^add_role(R[Int]); $t.^compose; say $t.t"#, "Int\n"),
		// A role added to a composed class reaches the objects after composing.
		PrintedCase(#"role R { method r { "r" } }; class C { }; my $o = C.new; C.^add_role(R); C.^compose; say $o.r"#, "r\n"),
		PrintedCase(newT + #"say $t.^is_composed; $t.^compose; say $t.^is_composed"#, "0\n1\n"),
	]

	@Test("what composing takes in", arguments: BuiltTypeMemberProgramTests.cases)
	func members(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(newT + #"$t.^add_method("m", method () { }); $t.^add_multi_method("m", my method m(Int) { }); $t.^compose"#, "X::AdHoc", "Cannot have a multi candidate for 'm' when an only method is also in the package 'T'"),
		RaisedCase(newT + #"my $a = Attribute.new(:name<$!x>, :type(Any), :package($t)); $t.^add_attribute($a); $t.^add_attribute($a)"#, "X::AdHoc", "Package 'T' already has an attribute named '$!x'"),
		RaisedCase(newT + #"$t.^add_parent($t)"#, "X::AdHoc", "Class T cannot inherit from itself"),
		RaisedCase(#"class P { }; "# + newT + #"$t.^add_parent(P); $t.^add_parent(P)"#, "X::AdHoc", "Package 'T' already has parent 'P'"),
		RaisedCase(#"my $p = Metamodel::ClassHOW.new_type(:name<P>); "# + newT + #"$t.^add_parent($p)"#, "X::Inheritance::NotComposed", "'T' cannot inherit from 'P' because 'P' isn't composed yet (maybe it is stubbed)"),
		RaisedCase(#"class P { }; "# + newT + #"$t.^compose; $t.^add_parent(P)"#, "X::AdHoc", "Parents cannot be added to class 'T'after it has been composed"),
		RaisedCase(#"role R { method r {...} }; "# + newT + #"$t.^add_role(R); $t.^compose"#, "X::AdHoc", "Method 'r' must be implemented by T because it is required by roles: R."),
		RaisedCase(newT + #"$t.^compose; $t.^add_attribute(Attribute.new(:name<$!x>, :type(Any), :package($t)))"#, "X::NYI", nil),
		RaisedCase(#"Int.^nosuch"#, "X::Method::NotFound", nil),
	]

	@Test("what a built type refuses", arguments: BuiltTypeMemberProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: a grammar built while the program runs")
struct BuiltGrammarProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $g = Metamodel::GrammarHOW.new_type(:name<G>); $g.^add_method("TOP", token { \d+ }); $g.^compose; say so $g.parse("12"), " ", so $g.parse("a"), " ", $g ~~ Grammar"#, "True False True\n"),
		// A token is called by the name it was added under.
		PrintedCase(#"my $g = Metamodel::GrammarHOW.new_type(:name<G>); $g.^add_method("TOP", token { <num> }); $g.^add_method("num", token { \d+ }); $g.^compose; say ~$g.parse("34")<num>"#, "34\n"),
		PrintedCase(#"my $g = Metamodel::ClassHOW.new_type(:name<G>); $g.^add_parent(Grammar); $g.^add_method("TOP", token { x }); $g.^compose; say so $g.parse("x")"#, "True\n"),
		PrintedCase(#"my $g = Metamodel::GrammarHOW.new_type(:name<G>); $g.^compose; say $g.HOW.^name.split("::").tail"#, "GrammarHOW\n"),
	]

	@Test("GrammarHOW and tokens added by name", arguments: BuiltGrammarProgramTests.cases)
	func grammar(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a metaclass of the program")
struct OwnMetaclassProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class H is Metamodel::ClassHOW { method new_type(*%n) { say "new ", %n<name>; callsame }; method compose(Mu \t) { say "compose"; callsame } }; my $t = H.new_type(:name<Q>); $t.^compose; say $t.^name, " ", $t.HOW ~~ H, " ", $t.HOW ~~ Metamodel::ClassHOW"#, "new Q\ncompose\nQ True True\n"),
		PrintedCase(#"class H is Metamodel::ClassHOW { has @.seen is rw; method add_method(Mu \t, $n, $c) { @!seen.push($n); callsame } }; my $t = H.new_type(:name<Q>); $t.^add_method("m", method () { "M" }); $t.^compose; say $t.HOW.seen.grep(* eq "m").elems, " ", $t.m"#, "1 M\n"),
		PrintedCase(#"class H is Metamodel::ClassHOW { method compose(Mu \t) { self.add_method(t, "extra", method () { "extra" }); callsame } }; my $t = H.new_type(:name<Q>); $t.^compose; say $t.new.extra"#, "extra\n"),
		PrintedCase(#"class H is Metamodel::ClassHOW { has $.memo = "dflt" }; my $t = H.new_type(:name<Q>); say $t.HOW.memo"#, "dflt\n"),
		PrintedCase(#"class H is Metamodel::ClassHOW { method name(Mu \t) { "shown" } }; my $t = H.new_type(:name<Q>); $t.^compose; say $t.^name"#, "shown\n"),
	]

	@Test("its methods, attributes and callsame", arguments: OwnMetaclassProgramTests.cases)
	func own(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
