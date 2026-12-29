// The type an enumeration declares: its maps and lists, the coercion of a
// value into a member, random members, its package, its use in signatures and
// containers, and the enumerations of the language.
//
// Expected values come from running the language.

import RakuKit
import Testing

private let numbered = "enum E <a b c>; "

@Suite("Programs: what an enumeration type lists")
struct EnumTypeListingProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(numbered + #"say E.enums.^name, " ", E.enums.sort.raku"#, "Map (:a(0), :b(1), :c(2)).Seq\n"),
		PrintedCase(numbered + #"say E.^enum_values.^name, " ", E.^enum_values<b>"#, "Hash 1\n"),
		PrintedCase(numbered + #"say E.^enum_value_list.raku; say E.^elems, " ", E.elems"#, "(E::a, E::b, E::c)\n3 1\n"),
		PrintedCase(numbered + #"say E.^enum_from_value(1), " ", E.^enum_from_value(9).raku"#, "b Mu\n"),
		PrintedCase(numbered + #"say E.keys.sort.raku; say E.values.sort.raku"#, #"("a", "b", "c").Seq"# + "\n(0, 1, 2).Seq\n"),
		PrintedCase(numbered + #"say E.pairs.sort.raku; say E.antipairs.sort.raku"#, "(:a(0), :b(1), :c(2)).Seq\n(0 => \"a\", 1 => \"b\", 2 => \"c\").Seq\n"),
		PrintedCase(numbered + #"say E.kv.elems, " ", E.invert.elems"#, "6 3\n"),
		PrintedCase(numbered + #"say E.gist, " ", E.raku, " ", E.defined, " ", ?E"#, "(E) E False False\n"),
	]

	@Test("the maps and lists of the type", arguments: EnumTypeListingProgramTests.cases)
	func listing(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let randomCases: [PrintedCase] = [
		PrintedCase(numbered + #"say E.pick ~~ E, " ", E.roll ~~ E, " ", E.pick.^name"#, "True True E\n"),
		PrintedCase(numbered + #"say E.pick(2).elems, " ", E.roll(5).elems, " ", E.pick(*).^name"#, "2 5 Seq\n"),
		PrintedCase(numbered + #"say E.roll(20).map(*.^name).unique"#, "(E)\n"),
		PrintedCase(#"my @k; enum E (@k); say E.pick.raku, " ", E.roll.raku"#, "Nil Nil\n"),
	]

	@Test("pick and roll give members", arguments: EnumTypeListingProgramTests.randomCases)
	func random(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(numbered + #"E.new"#, "X::Constructor::BadType", "Enum 'E' is insufficiently type-like to be instantiated. Did you mean\n'class'?"),
		RaisedCase(numbered + #"say E + 1"#, "X::Numeric::Uninitialized", nil),
		RaisedCase(numbered + #"E.key"#, "X::Parameter::InvalidConcreteness", nil),
		RaisedCase(numbered + #"E.value"#, "X::Parameter::InvalidConcreteness", nil),
		RaisedCase(numbered + #"E.succ"#, "X::Parameter::InvalidConcreteness", nil),
	]

	@Test("what the type object does not do", arguments: EnumTypeListingProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: calling an enumeration with a value")
struct EnumCoercionProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(numbered + #"say E(1), E("1"), E(1.0), E(1e0), E([1]), E(b)"#, "bbbbbb\n"),
		PrintedCase(numbered + #"say E(1).^name, " ", E(1) === b"#, "E True\n"),
		// The key, a number without a member and a Bool give a failure.
		PrintedCase(numbered + #"say E("b").defined, " ", E(7).defined, " ", E(True).defined"#, "False False False\n"),
		PrintedCase(numbered + #"my $f = E(7); say $f.^name, " ", $f.defined, " ", $f.exception.^name, " ", $f.exception.value"#, "Failure False X::Enum::NoValue 7\n"),
		// A member of another enumeration is searched by its text.
		PrintedCase(numbered + #"enum F <p q>; say E(q).defined"#, "False\n"),
		PrintedCase(numbered + #"say E(Int).^name, " ", E(Nil).^name, " ", E().^name"#, "E(Int) E(Nil) E(Any)\n"),
		PrintedCase(numbered + #"sub f(E() $x) { $x }; say f(1), f("2"), " ", E.COERCE(1)"#, "bc b\n"),
		PrintedCase(numbered + #"sub f(E() $x) { $x.^name }; say f(7)"#, "Failure\n"),
		PrintedCase(numbered + #"sub E($x) { "sub" }; say E(1)"#, "b\n"),
		PrintedCase(#"enum E (a => "x", b => "y"); say E("y"), " ", E("b").defined"#, "b False\n"),
	]

	@Test("the value is searched by its text", arguments: EnumCoercionProgramTests.cases)
	func coercion(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(numbered + #"say E(7)"#, "X::Enum::NoValue", "No value '7' found in enum E"),
	]

	@Test("a failure that is used throws", arguments: EnumCoercionProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: the package of an enumeration")
struct EnumPackageProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(numbered + #"say E::a, E::<a>, E::{'a'}, E::("a"), ::("E::a"), ::("E")::a, E.WHO<a>"#, "aaaaaaa\n"),
		PrintedCase(numbered + #"say E::<a b>"#, "(a b)\n"),
		PrintedCase(numbered + #"say E::.keys.sort.raku"#, #"("a", "b", "c").Seq"# + "\n"),
		PrintedCase(numbered + #"say E::<zz>.raku, " ", E::("zz").defined, " ", E::<a>:exists"#, "Any False True\n"),
		PrintedCase(numbered + #"my $f = E::("zz"); say $f.exception.^name, " ", $f.exception.symbol"#, "X::NoSuchSymbol E::zz\n"),
		PrintedCase(numbered + #"say &E::("b")"#, "b\n"),
		PrintedCase(numbered + #"class E::Z { }; say E::Z.^name, " ", E::a"#, "E::Z a\n"),
		PrintedCase(numbered + #"say E::b(1), " ", E::c(0)"#, "b a\n"),
	]

	@Test("the keys stand in the package of the type", arguments: EnumPackageProgramTests.cases)
	func package(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(numbered + #"say E::zz"#, "X::AdHoc", "Could not find symbol '&zz' in 'E'"),
		RaisedCase(numbered + #"say E::("zz")"#, "X::NoSuchSymbol", "No such symbol 'E::zz'"),
	]

	@Test("a key the enumeration does not have", arguments: EnumPackageProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: an enumeration as a type of variables and parameters")
struct EnumTypingProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(numbered + #"my E $x; say $x.raku; $x = b; say $x; $x = Nil; say $x.raku"#, "E\nb\nE\n"),
		PrintedCase(numbered + #"my E $x is default(b); say $x; $x = c; $x = Nil; say $x"#, "b\nb\n"),
		PrintedCase(numbered + #"my E @a = a, b; say @a.^name, " ", @a[9].raku"#, "Array[E] E\n"),
		PrintedCase(numbered + #"my E %h; %h<k> = c; say %h<k>, " ", %h.of.^name"#, "c E\n"),
		PrintedCase(numbered + #"class C { has E $.v }; say C.new(v => b).v, " ", C.new.v.raku"#, "b E\n"),
		PrintedCase(numbered + #"sub f(E:D $x) { $x }; sub g(E:U $x) { $x.raku }; say f(a), " ", g(E)"#, "a E\n"),
		PrintedCase(numbered + #"sub f(--> E) { c }; say f()"#, "c\n"),
		PrintedCase(numbered + #"sub f(--> E::b) { 3 }; say f()"#, "b\n"),
		PrintedCase(numbered + #"sub f(--> a) { return }; say f()"#, "a\n"),
		PrintedCase(#"sub f(--> True) { 3 }; say f()"#, "True\n"),
	]

	@Test("the type works as a class does", arguments: EnumTypingProgramTests.cases)
	func typed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let multiCases: [PrintedCase] = [
		PrintedCase(numbered + #"multi f(a) { "lit" }; multi f(E $x) { "E" }; multi f(Int $x) { "Int" }; say join " ", f(a), f(b), f(0)"#, "lit E Int\n"),
		PrintedCase(numbered + #"enum F <p q>; multi f(E $x) { "E" }; multi f(F $x) { "F" }; say f(a), f(p)"#, "EF\n"),
		PrintedCase(numbered + #"multi f(E $x where * > 0) { "big" }; multi f(E $x) { "any" }; say f(a), " ", f(c)"#, "any big\n"),
		PrintedCase(numbered + #"multi f(Int $x) { "int" }; say f(a)"#, "int\n"),
	]

	@Test("a literal is narrower than the type, the type narrower than the base", arguments: EnumTypingProgramTests.multiCases)
	func multi(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(numbered + #"my E $x; $x = "a""#, "X::TypeCheck::Assignment", #"Type check failed in assignment to $x; expected E but got Str ("a")"#),
		RaisedCase(numbered + #"my E $x; my $v = 1; $x = $v"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $x; expected E but got Int (1)"),
		RaisedCase(
			#"say "x"; "# + numbered + #"my E $x = 1"#, "X::Syntax::Number::LiteralType",
			"Cannot assign a literal of type Int (1) to a variable ($x) of type E. You can declare the variable to be of type Int, or try to coerce the value with 1.E or E(1)."),
		RaisedCase(numbered + #"sub f(E $x) { }; my $v = 1; f($v)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected E but got Int (1)"),
		RaisedCase(#"say "x"; "# + numbered + #"sub f(--> a) { return 5 }"#, "X::Comp::AdHoc", "No return arguments allowed when return value a is already specified in the signature"),
	]

	@Test("what is not a member of the type", arguments: EnumTypingProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: the enumerations of the language")
struct BuiltinEnumProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say Order(-1), " ", Less.succ, " ", More.pred"#, "Less Same Same\n"),
		PrintedCase(#"say Order.enums.sort.raku"#, "(:Less(-1), :More(1), :Same(0)).Seq\n"),
		PrintedCase(#"say Less.^mro.raku, " ", Less.^roles.raku"#, "(Order, Int, Cool, Any, Mu) ()\n"),
		PrintedCase(#"say Less ~~ Enumeration, " ", Bool ~~ Enumeration, " ", True ~~ Enumeration"#, "True False False\n"),
		PrintedCase(#"say True.pred, " ", False.succ, " ", Bool(5), " ", False ~~ True"#, "False True True True\n"),
		PrintedCase(#"say True.raku, " ", True.key, " ", Bool.enums.sort.raku"#, "Bool::True True (:False(0), :True(1)).Seq\n"),
		PrintedCase(#"my $x = False; $x++; say $x.^name"#, "Bool\n"),
		PrintedCase(#"say Endian.enums.elems >= 3, " ", BigEndian.^name"#, "True Endian\n"),
	]

	@Test("they are enumerations like those of a program", arguments: BuiltinEnumProgramTests.cases)
	func builtin(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"Bool.new"#, "X::Constructor::BadType", nil),
		RaisedCase(#"Order.new"#, "X::Constructor::BadType", nil),
	]

	@Test("they cannot be constructed", arguments: BuiltinEnumProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
