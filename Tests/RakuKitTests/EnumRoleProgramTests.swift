// An enumeration as a role: mixing a member or the whole type into a value, the
// questions asked about a mixed value, a class that does an enumeration, and
// augmenting an enumeration.
//
// Expected values come from running the language.

import RakuKit
import Testing

private let days = "enum Day <Mon Tue Wed>; "

@Suite("Programs: a member mixed into a value")
struct EnumMixinProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(days + #"my $x = "Today" but Day::Mon; say $x, " ", $x.Day, " ", $x.Mon, " ", $x.Tue, " ", $x.^name"#, "Today Mon True False Str+{Day}\n"),
		PrintedCase(days + #"my $x = 5 but Tue; say $x + 1, " ", $x.Day, " ", $x.Tue"#, "6 Tue True\n"),
		PrintedCase(days + #"my $x = 1 but Day(2); say $x.Day"#, "Wed\n"),
		PrintedCase(days + #"my $x = 1; $x does Tue; say $x.Day, " ", $x + 1"#, "Tue 2\n"),
		PrintedCase(days + #"my $x = "s"; $x does Day::Wed; say $x, " ", $x.Wed"#, "s True\n"),
		PrintedCase(days + #"class C { }; my $o = C.new but Tue; say $o.^name, " ", $o.Day, " ", $o.Tue, " ", $o.Mon"#, "C+{Day} Tue True False\n"),
		PrintedCase(days + #"my $x = 5 but Mon; $x does Tue; say $x.Day, " ", $x.Tue, " ", $x.Mon"#, "Tue True False\n"),
		PrintedCase(#"enum E (a => 1, b => 1); my $o = "o" but a; say $o.a, " ", $o.b"#, "True True\n"),
	]

	@Test("the mix gives an accessor and a question for each key", arguments: EnumMixinProgramTests.cases)
	func mixed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let questionCases: [PrintedCase] = [
		PrintedCase(days + #"my $x = 3 but Tue; say join " ", $x ~~ Day, $x.does(Day), $x ~~ Tue, $x ~~ Wed, $x.does(Tue), $x.does(Wed)"#, "True True True False True False\n"),
		PrintedCase(days + #"my $x = "Today" but Mon; given $x { when Tue { say "Tue" }; when Mon { say "Mon" }; default { say "none" } }"#, "Mon\n"),
		PrintedCase(days + #"my $x = 5 but Mon; given $x { when Day { say "Day" } }"#, "Day\n"),
		PrintedCase(days + #"say 5.does(Tue), " ", Mon.does(Day)"#, "False True\n"),
	]

	@Test("a mixed value is asked for the member it was given", arguments: EnumMixinProgramTests.questionCases)
	func questions(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let copyCases: [PrintedCase] = [
		PrintedCase(#"enum E <a b>; role R { method r { 1 } }; my $x = a but R; say join " ", $x.r, a.^can("r").elems, $x ~~ E, $x ~~ a, $x === a"#, "1 0 True True False\n"),
		// `does` changes the one object every name of the member gives.
		PrintedCase(#"enum E <a b>; role R { method r { 1 } }; a does R; say E::a.r, E(0).r"#, "11\n"),
	]

	@Test("but copies a member, does changes it", arguments: EnumMixinProgramTests.copyCases)
	func copies(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let typeCases: [PrintedCase] = [
		PrintedCase(days + #"my $x = 4 does Day; try { $x.Tue }; say $!.^name"#, "X::Numeric::Uninitialized\n"),
		PrintedCase(days + #"my $x = 4 does Day; $x.Day = Tue; say $x.Day, " ", $x.Tue, " ", $x.Mon"#, "Tue True False\n"),
		PrintedCase(days + #"my $x = 4 but Day; $x.Day = Wed; say $x.Day"#, "Wed\n"),
		PrintedCase(days + #"my $x = 4 does Day; try { $x.Day = 5 }; say $!.^name"#, "X::TypeCheck::Assignment\n"),
		PrintedCase(days + #"my $x = 4 but Mon; try { $x.Day = Tue }; say $!.^name"#, "X::Assignment::RO\n"),
		PrintedCase(#"class T { }; say (T but True).Bool, " ", (5 but True) ~~ Bool"#, "True False\n"),
	]

	@Test("the whole enumeration mixed in gives a writable accessor", arguments: EnumMixinProgramTests.typeCases)
	func wholeType(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(days + #"sub f(Day $d) { }; my $v = 5 but Tue; f($v)"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(days + #"class A { }; my $x = A but Day::Mon"#, "X::Mixin::NotComposable", "Cannot mix in non-composable type Day into object of type A"),
		RaisedCase(days + #"class A { }; A does Mon"#, "X::Does::TypeObject", nil),
		RaisedCase(days + #"my $x = 5 but (Mon, Tue)"#, "X::Role::Unresolved::Method", nil),
		RaisedCase(days + #"my $x = 5 but Day(7)"#, "X::TypeCheck::Assignment", nil),
	]

	@Test("mixes that are refused", arguments: EnumMixinProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: a class that does an enumeration")
struct EnumClassRoleProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(days + #"class C does Day { }; my $c = C.new(Day => Tue); say join " ", $c.Day, $c.Tue, $c.Mon"#, "Tue True False\n"),
		PrintedCase(days + #"class C does Day { }; say C.new(Day => Tue) ~~ Day, " ", C.new(Day => Tue) ~~ Tue"#, "True True\n"),
		PrintedCase(days + #"role R does Day { }; class C does R { }; say C.new(Day => Wed).Day"#, "Wed\n"),
		PrintedCase(days + #"class C does Day { method Mon { "own" } }; say C.new(Day => Mon).Mon"#, "own\n"),
		PrintedCase(days + #"class C does Day { }; my $c = C.new(Day => Tue); try { $c.Day = Mon }; say $!.^name"#, "X::Assignment::RO\n"),
		PrintedCase(days + #"class C does Day { }; try { C.new(Day => 1) }; say $!.^name, " ", $!.symbol"#, "X::TypeCheck::Assignment $!Day\n"),
	]

	@Test("the class gets the attribute, the accessor and the questions", arguments: EnumClassRoleProgramTests.cases)
	func composed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say "x"; "# + days + #"class C does Day { has $.Day }"#, "X::Role::Attribute::Exists", nil),
		RaisedCase(#"say "x"; "# + days + #"class C does Tue { }"#, "X::Composition::NotComposable", nil),
	]

	@Test("classes that cannot do it", arguments: EnumClassRoleProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: augmenting an enumeration")
struct EnumAugmentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-TYPING; enum E <a b>; augment class E { method m { self.defined ?? self.key !! "type" } }; say b.m, " ", E::a.m, " ", E.m"#, "b a type\n"),
		PrintedCase(#"use MONKEY-TYPING; augment class Order { method m { "o" ~ self.key } }; say Less.m"#, "oLess\n"),
		PrintedCase(#"use MONKEY-TYPING; augment class Bool { method yn { self ?? "y" !! "n" } }; say True.yn, False.yn"#, "yn\n"),
		PrintedCase(#"enum E <a b>; E.^add_method("m", method () { "added" }); say a.m"#, "added\n"),
	]

	@Test("a method added to the type is on every value", arguments: EnumAugmentProgramTests.cases)
	func added(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say "x"; use MONKEY-TYPING; enum E <a b>; augment class E { method key { } }"#, "X::Method::Duplicate", nil),
	]

	@Test("a method the type already has", arguments: EnumAugmentProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	@Test("augment enum is not a declaration")
	func augmentEnum() throws {
		try expectNotCompiled(#"use MONKEY-TYPING; enum E <a b>; augment enum E { }"#)
	}
}
