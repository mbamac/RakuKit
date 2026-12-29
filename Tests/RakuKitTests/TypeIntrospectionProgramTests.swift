// `.^mro`, `.^parents`, `.^roles`, `.^methods`, `.can` and `.^can`,
// `.^candidates`, `.HOW.^name` of every kind of type, and `DEFINITE`.
//
// Expected values come from running the language.

import RakuKit
import Testing

// Shows a tree of types as nested brackets.
private let show = #"sub show(Mu $x) { $x ~~ Array ?? "[" ~ $x.map({ show($_) }).join(" ") ~ "]" !! $x.^name }; "#

private let names = #"sub nm(@l) { @l.map(*.^name).join(" ") }; "#

@Suite("Programs: the parents and the order of a type")
struct ParentsAndOrderProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(names + #"say nm(Int.^parents), "|", nm(Int.^parents(:all)), "|", Int.^parents.^name"#, "|Cool Any Mu|List\n"),
		PrintedCase(names + #"grammar G { }; say nm(G.^parents)"#, "Grammar Match Capture\n"),
		PrintedCase(names + #"class A { }; say nm(A.^parents(:local)), "|", nm(Mu.^parents(:local)), "|", nm(A.^parents(:excl))"#, "Any||\n"),
		PrintedCase(show + #"class A { }; say show(A.^parents(:tree)); say Mu.^parents(:tree).elems"#, "[Any [Mu]]\n0\n"),
		PrintedCase(show + #"class A { }; class B is A { }; class C is A { }; class D is B is C { }; say show(D.^parents(:tree)[0]), " ", show(D.^parents(:tree)[1])"#, "[B [A [Any [Mu]]]] [C [A [Any [Mu]]]]\n"),
		PrintedCase(names + #"class P { }; role R is P { }; say R.^parents.elems, " ", nm(R.^parents(:local))"#, "0 P\n"),
		PrintedCase(names + #"role R { }; say nm((5 but R).^mro), "|", nm((5 but R).^parents)"#, "Int+{R} Int Cool Any Mu|Int\n"),
		PrintedCase(names + #"class P { method m { } }; class Q is P is hidden { }; class A is Q { }; say nm(A.^mro), "|", nm(A.^parents)"#, "A Q P Any Mu|Q P\n"),
		PrintedCase(names + #"class A { }; say A.^mro.^name, " ", A.^mro === A.^mro"#, "List False\n"),
		PrintedCase(names + #"role R { }; class B { }; class A is B does R { }; say nm(A.^mro(:roles))"#, "A R B Any Mu\n"),
		PrintedCase(names + #"enum E <a b>; subset S of Int; say nm(E.^mro), "|", nm(S.^mro)"#, "E Int Cool Any Mu|S Int Cool Any Mu\n"),
	]

	@Test("parents, :tree and mro", arguments: ParentsAndOrderProgramTests.cases)
	func order(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"role R { }; R.^mro"#, "X::Method::NotFound", nil),
		RaisedCase(#"module M { }; M.^mro"#, "X::Method::NotFound", nil),
	]

	@Test("a type without a method resolution order", arguments: ParentsAndOrderProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: the roles of a type")
struct RolesOfTypeProgramTests {
	static let cases: [PrintedCase] = [
		// In the order opposite to writing, the roles of a role behind it.
		PrintedCase(names + #"role R1 { }; role R2 { }; class A does R1 does R2 { }; say nm(A.^roles)"#, "R2 R1\n"),
		PrintedCase(names + #"role A { }; role B does A { }; role C does B { }; class K does C { }; say nm(K.^roles), "|", nm(K.^roles(:!transitive))"#, "C B A|C\n"),
		PrintedCase(names + #"role R { }; role Q { }; class P does R { }; class K is P does Q { }; say nm(K.^roles), "|", nm(K.^roles(:local))"#, "Q R|Q\n"),
		PrintedCase(names + #"role A { }; role B does A { }; class K does A does B { }; say K.^roles.elems, " ", K.^roles(:mro).elems"#, "3 2\n"),
		PrintedCase(#"role R[::T] { }; class K does R[Int] { }; say K.^roles[0] === R[Int], " ", K.^roles[0] === R[Str], " ", K.^roles[0].^name"#, "True False R[Int]\n"),
		PrintedCase(names + #"role A { }; role B does A { }; say nm(B.new.^roles), "|", nm(B.new.^roles(:!transitive))"#, "B A|B\n"),
		PrintedCase(names + #"role R { }; say nm((5 but R).^roles)"#, "R Real Numeric\n"),
		PrintedCase(names + #"say nm(Int.^roles), "|", nm(Complex.^roles), "|", nm(Str.^roles), "|", Bool.^roles.elems, Any.^roles.elems"#, "Real Numeric|Numeric|Stringy|00\n"),
		PrintedCase(names + #"say nm(List.^roles), "|", nm(Array.^roles), "|", Array.^roles(:local).elems, "|", nm(Range.^roles)"#, "Positional Iterable|Positional Iterable|0|Positional Iterable\n"),
		PrintedCase(names + #"say nm(Hash.^roles), "|", nm(Pair.^roles), "|", nm(Seq.^roles), "|", nm(Sub.^roles), "|", nm(Real.^roles)"#, "Associative Iterable|Associative|Iterable|Callable|Numeric\n"),
		PrintedCase(#"class A does Positional[Int] { }; say A.^roles.map(*.^name).join(" ")"#, "Positional[Int]\n"),
	]

	@Test("own roles, roles of parents and :transitive", arguments: RolesOfTypeProgramTests.cases)
	func roles(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"module M { }; M.^roles"#, "X::Method::NotFound", nil),
		RaisedCase(#"subset S of Int; S.^roles"#, "X::Method::NotFound", nil),
	]

	@Test("a type without roles to list", arguments: RolesOfTypeProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

private let listed = #"sub nm(@l) { @l.map(*.name).join(" ") }; "#

@Suite("Programs: the methods of a type")
struct MethodsOfTypeProgramTests {
	static let cases: [PrintedCase] = [
		// Methods as written, then the accessors; where a submethod stands
		// among them is not asked.
		PrintedCase(#"class A { has $.y; method a { }; has $.x; submethod s { }; method b { } }; say A.^methods(:local).grep(*.name ne "s").map(*.name).join(" "), "|", A.^methods(:local).elems"#, "a b y x|5\n"),
		PrintedCase(listed + #"class A { method a { } }; class B is A { method b { } }; say nm(B.^methods), "|", nm(B.^methods(:local)), "|", B.^methods.^name"#, "b a|b|List\n"),
		PrintedCase(listed + #"class A { method foo { } }; class B is A { method foo { } }; say nm(B.^methods)"#, "foo foo\n"),
		PrintedCase(listed + #"class A { method !p { }; our method o { }; my method m { }; method ^x($t) { }; method r { } }; say nm(A.^methods(:local))"#, "r\n"),
		// Every delegation is listed; where they stand is not asked.
		PrintedCase(#"class A { has $.q; method m handles <b a> { "" }; has $.x handles <y> }; say A.^methods(:local).map(*.name).sort.join(" "), "|", A.^methods(:local).grep({ .name ne "a" and .name ne "b" and .name ne "y" }).map(*.name).join(" ")"#, "a b m q x y|m q x\n"),
		PrintedCase(listed + #"class A { submethod s { } }; class B is A { }; class C is B { }; say C.^methods.grep(*.name eq "s").elems"#, "1\n"),
		PrintedCase(#"class A { multi method m(Int) { }; multi method m(Str) { }; method o { } }; say A.^methods(:local).map({ .name ~ ':' ~ .is_dispatcher }).join(" ")"#, "o:False m:True\n"),
		PrintedCase(#"class A { method m { } }; say A.^methods(:local)[0] === A.^lookup("m"), " ", A.^methods(:local)[0].gist, " ", A.^methods(:local)[0].^name"#, "True m Method\n"),
		PrintedCase(listed + #"class A { has $.x is rw; method m(--> Int) { } }; say A.^methods(:local)[1].rw, " ", A.^methods(:local)[0].returns.^name"#, "True Int\n"),
		PrintedCase(listed + #"role R { method r { }; method s { } }; say nm(R.^methods)"#, "r s\n"),
		PrintedCase(listed + #"grammar G { token TOP { a } }; say nm(G.^methods(:local))"#, "TOP\n"),
		PrintedCase(#"say List.^methods(:all).elems > Any.^methods(:all).elems, " ", Any.^methods(:all).elems > Mu.^methods(:all).elems"#, "True True\n"),
		PrintedCase(#"say Str.^methods.grep(*.name eq "uc").elems, " ", Str.^methods.grep(*.name eq "uc")[0].^name"#, "1 Method\n"),
		PrintedCase(listed + #"class A { method foo { } }; class B is A { method bar { } }; say B.^methods(:tree).elems, " ", B.^methods(:tree)[0].name, " ", B.^methods(:tree)[1].^name"#, "2 bar Array\n"),
		PrintedCase(#"sub show($x) { $x ~~ Array ?? "[" ~ $x.map({ show($_) }).join(" ") ~ "]" !! $x.name }; class A { method foo { } }; class B is A { method foo { } }; class C is B { method foo { } }; class D is A { method bar { } }; class E is C is D { method x { } }; say E.^methods(:tree).map({ show($_) }).join(" ")"#, "x [foo [foo [foo]]] [bar [foo]]\n"),
		PrintedCase(listed + #"class P { method !pm1 { }; method foo { } }; class T is P { method !pm2 { }; method bar { } }; say nm(T.^methods(:private)), "|", nm(T.^methods(:local, :private))"#, "bar !pm2 foo !pm1|bar !pm2\n"),
	]

	@Test("the list, its order and its adverbs", arguments: MethodsOfTypeProgramTests.cases)
	func methods(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"class A { }; A.^methods(:nope)"#, "X::AdHoc", "Unexpected named argument 'nope' passed"),
		RaisedCase(#"module M { }; M.^methods"#, "X::Method::NotFound", nil),
	]

	@Test("an unknown adverb and a type without methods", arguments: MethodsOfTypeProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: can and the lookup of a method")
struct CanProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { method m { } }; class B is A { method m { } }; say B.can("m").elems, B.^can("m").elems, B.HOW.can(B, "m").elems, " ", B.can("zz").elems, " ", so B.can("zz")"#, "222 0 False\n"),
		PrintedCase(#"class A { submethod x { } }; class B is A { }; say A.^can("x").elems, B.^can("x").elems; class C is A { method x { } }; say C.^can("x").elems"#, "10\n1\n"),
		PrintedCase(#"class A { method !p { }; method FALLBACK($n) { }; method ^q($t) { } }; say A.can("p").elems, A.can("zz").elems, A.can("q").elems"#, "000\n"),
		PrintedCase(#"class A { has $.x; multi method m(Int) { }; multi method m(Str) { } }; say A.can("x").elems, " ", A.can("m")[0].candidates.elems"#, "1 2\n"),
		// A method of a built-in type is a list of values that can be called.
		PrintedCase(#"say Str.can("uc") ~~ Positional, " ", Str.^can("uc") ~~ Positional, " ", so Str.can("uc")"#, "True True True\n"),
		PrintedCase(#"say Int.^can("abs").gist.contains("abs"), " ", Str.can("split")[0]("a b", " ").join(",")"#, "True a,b\n"),
		PrintedCase(#"say Str.can("uc")[0]("x"), " ", Str.^lookup("uc")("y")"#, "X Y\n"),
		PrintedCase(#"class A { submethod s { "A" } }; class B is A { }; say B.^lookup("s")(B), " ", B.^find_method("s").raku"#, "A Mu\n"),
		PrintedCase(#"class A { method m { } }; say A.^lookup("m") === A.^find_method("m"), " ", A.^lookup("zz").raku"#, "True Mu\n"),
		PrintedCase(#"class A { method FALLBACK($n) { "F" } }; say A.^find_method("zz").defined, " ", A.^find_method("zz", :no_fallback).raku"#, "True Mu\n"),
	]

	@Test("lists, submethods and lookup", arguments: CanProgramTests.cases)
	func can(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the kind of a metaobject and the candidates of a role")
struct MetaobjectNameProgramTests {
	private static let tail = #"sub k($t) { $t.HOW.^name.split("::").tail }; "#

	static let cases: [PrintedCase] = [
		PrintedCase(tail + #"class A { }; role R[::T = Int] { }; say k(A), " ", k(R), " ", k(R[Int]), " ", k(Positional), " ", k(Positional[Int])"#, "ClassHOW ParametricRoleGroupHOW CurriedRoleHOW ParametricRoleGroupHOW CurriedRoleHOW\n"),
		PrintedCase(tail + #"grammar G { }; module M { }; package P { }; say k(G), " ", k(Grammar), " ", k(M), " ", k(P), " ", k(Metamodel)"#, "GrammarHOW ClassHOW ModuleHOW PackageHOW PackageHOW\n"),
		PrintedCase(tail + #"enum E <a b>; subset S of Int; say k(E), " ", k(a), " ", k(Bool), " ", k(S), " ", k(UInt)"#, "EnumHOW EnumHOW EnumHOW SubsetHOW SubsetHOW\n"),
		PrintedCase(tail + #"say k(Int:D), " ", k(Int:U), " ", k(Int:_), " ", k(Int()), " ", k(int), " ", k(Array[Int]), " ", k(Int)"#, "DefiniteHOW DefiniteHOW ClassHOW CoercionHOW ClassHOW ClassHOW ClassHOW\n"),
		PrintedCase(#"role R { }; say Int.HOW.^name; my class A { }; say A.HOW.^name; say (5 but R).HOW.^name; say R.HOW.^name"#, "Perl6::Metamodel::ClassHOW\nPerl6::Metamodel::ClassHOW\nPerl6::Metamodel::ClassHOW\nPerl6::Metamodel::ParametricRoleGroupHOW\n"),
		PrintedCase(#"class A { }; say A.HOW === A.HOW, " ", A.new.HOW === A.HOW, " ", HOW(A) === A.HOW, " ", Int.HOW === Str.HOW, " ", A.HOW.defined, " ", A.HOW ~~ Any"#, "True True True False True True\n"),
		PrintedCase(#"class A { }; say Metamodel::ClassHOW.^name, " ", A.HOW ~~ Metamodel::ClassHOW, " ", A.HOW ~~ Metamodel::GrammarHOW"#, "Perl6::Metamodel::ClassHOW True False\n"),
		PrintedCase(#"grammar G { }; say G.HOW ~~ Metamodel::ClassHOW, " ", G.HOW ~~ Metamodel::GrammarHOW"#, "True True\n"),
		PrintedCase(#"enum E <a>; say E.HOW ~~ Metamodel::ClassHOW, " ", E.HOW ~~ Metamodel::EnumHOW"#, "True True\n"),
		PrintedCase(#"class A { }; say A.HOW.HOW.^name.defined"#, "True\n"),
		PrintedCase(#"role R[::T] { }; role R[::T, ::U] { }; say R.^candidates.elems, " ", R.HOW.candidates(R).elems, " ", R.^candidates[0].^name, " ", R.^candidates.^name"#, "2 2 R List\n"),
		PrintedCase(#"class K { }; K.HOW does role { method extra($t) { "x" } }; say K.HOW.extra(K), " ", K.^extra, " ", K.^name"#, "x x K\n"),
		PrintedCase(#"class K { }; K.^set_name("N"); say K.^name, " ", K.new.^name"#, "N N\n"),
		PrintedCase(#"class A::B::C { }; say A::B::C.^shortname, " ", A::B::C.gist"#, "C (C)\n"),
		PrintedCase(#"class K:ver<1.2>:auth<me> { }; say K.^ver.^name, " ", K.^ver, " ", K.^auth, "|", K.^api"#, "Version v1.2 me|\n"),
	]

	@Test("names of metaobjects and candidates", arguments: MetaobjectNameProgramTests.cases)
	func names(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let ownRoleCases: [PrintedCase] = [
		PrintedCase(tail + #"role R { method m { k($?ROLE) } }; class C does R { }; say C.m"#, "ParametricRoleHOW\n"),
	]

	@Test("the role a method is written in is the candidate, not the group", arguments: MetaobjectNameProgramTests.ownRoleCases)
	func ownRole(_ testCase: PrintedCase) {
		withKnownIssue("the role a method is written in is still the whole group of that name") {
			try expectListProgram(testCase)
		}
	}

	static let globalCases: [PrintedCase] = [
		PrintedCase(tail + #"say k(GLOBAL)"#, "PackageHOW\n"),
	]

	@Test("GLOBAL is a package with a metaobject", arguments: MetaobjectNameProgramTests.globalCases)
	func global(_ testCase: PrintedCase) {
		withKnownIssue("GLOBAL cannot stand as a value yet") {
			try expectListProgram(testCase)
		}
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"class C { }; my $n = "name"; say C.^$n"#, "X::NYI", nil),
		RaisedCase(#"class K { }; K.HOW(5)"#, "X::Syntax::Argument::MOPMacro", "Cannot give arguments to HOW"),
		RaisedCase(#"package P:ver<1> { }; P.^ver"#, "X::Method::NotFound", nil),
	]

	@Test("macros and metaobjects without a version", arguments: MetaobjectNameProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: DEFINITE and the macros")
struct DefiniteProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { method DEFINITE { "mine" } }; say A.DEFINITE, " ", A.new.DEFINITE, " ", A."DEFINITE"()"#, "False True mine\n"),
		PrintedCase(#"class A { method WHAT { "w" } }; say A.WHAT.^name, " ", A."WHAT"()"#, "A w\n"),
		PrintedCase(#"my $a; say DEFINITE($a), " ", DEFINITE(1)"#, "False True\n"),
		PrintedCase(#"my $a = 1; say $a.DEFINITE, " ", $a.VAR.^name; $a = 2; say $a"#, "True Scalar\n2\n"),
	]

	@Test("they cannot be replaced, and do not take the container", arguments: DefiniteProgramTests.cases)
	func definite(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
