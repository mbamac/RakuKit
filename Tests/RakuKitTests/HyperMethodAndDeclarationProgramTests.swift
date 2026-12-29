// Hyper method calls on single values, lists and matches, the pun of a role,
// the class of the hash of a match, typed `our` variables, a `where` in a list
// of declarations, a list given to an array attribute as an item, `fmt` and
// `pop` on what is no list; the conversion to a version, `BEGIN` and `EVAL` in
// the body of a class, representations, coercion type objects in operations and
// the identity of the values of an enumeration in a routine.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: hyper method calls")
struct HyperMethodCallProgramTests {
	static let valueCases: [PrintedCase] = [
		PrintedCase(#"say 5».abs"#, "(5)\n"),
		PrintedCase(#"say (-5)».abs.raku"#, "(5,)\n"),
		PrintedCase(#"say "a"».uc"#, "(A)\n"),
		PrintedCase(#"say 5».elems"#, "(1)\n"),
		PrintedCase(#"say (1,2)».elems"#, "(1 1)\n"),
	]

	@Test("a method on a single value or on each value of a list", arguments: HyperMethodCallProgramTests.valueCases)
	func values(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let matchCases: [PrintedCase] = [
		PrintedCase(#""ab" ~~ /(a)(b)/; say $/».Str.raku"#, "(\"a\", \"b\")\n"),
		PrintedCase(#""ab" ~~ /(a)(b)/; say $/».hash.raku"#, "(Map.new, Map.new)\n"),
		PrintedCase(#"say ("a1".match(/\d/), "b2".match(/\d/))».Str"#, "(1 2)\n"),
		PrintedCase(#"say ("a1".match(/\d/), "b2".match(/\d/))».hash.raku"#, "(Map.new, Map.new)\n"),
	]

	@Test("a method on each part of a match or each match of a list", arguments: HyperMethodCallProgramTests.matchCases)
	func matches(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: puns, match hashes, typed our variables and where in a list of declarations")
struct PunAndDeclarationProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"role R { method m { 7 } }; say R.^pun.^name, " ", R.^pun.new.m, " ", R.^pun =:= R"#, "R 7 False\n"),
		PrintedCase(#""a" ~~ /a/; say $/.hash.^name; say (%$/).^name"#, "Map\nMap\n"),
		PrintedCase(#"our Int $x; say $x.raku; $x = 3; say $x; try $x = "a"; say $!.^name"#, "Int\n3\nX::TypeCheck::Assignment\n"),
		PrintedCase(#"our Int() $y; say $y.raku; $y = "5"; say $y.raku"#, "Int\n5\n"),
		PrintedCase(#"my ($a where 2) = 2; say $a"#, "2\n"),
	]

	@Test("what each form gives", arguments: PunAndDeclarationProgramTests.cases)
	func form(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a list in an item container given to new")
struct ItemizedArgumentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { has @.a }; my $l = (1,2); say A.new(a => $l).a.raku"#, "[(1, 2),]\n"),
		PrintedCase(#"class A { has @.a }; my %h = x => (1,2); say A.new(a => %h<x>).a.raku"#, "[(1, 2),]\n"),
		PrintedCase(#"class A { has @.a }; my %o = a => (1,2); say A.new(|%o).a.raku"#, "[(1, 2),]\n"),
		PrintedCase(#"class A { has @.a }; my $l = (1,2); my %o = a => $l; say A.new(|%o).a.raku"#, "[(1, 2),]\n"),
	]

	@Test("it is one element of an array attribute", arguments: ItemizedArgumentProgramTests.cases)
	func oneElement(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: fmt of a single value and pop of what is no list")
struct FmtAndPopProgramTests {
	static let formatCases: [PrintedCase] = [
		PrintedCase(#"say 5.fmt("%03d")"#, "005\n"),
		PrintedCase(#"say "a".fmt("%3s").raku"#, "\"  a\"\n"),
	]

	@Test("fmt formats the value itself", arguments: FmtAndPopProgramTests.formatCases)
	func format(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let popCases: [RaisedCase] = [
		RaisedCase(#"my $x = 5; $x.pop"#, "X::Method::NotFound", nil),
		RaisedCase(#""a".pop"#, "X::Method::NotFound", nil),
		RaisedCase(#"5.pop"#, "X::Method::NotFound", nil),
	]

	@Test("pop is no method of what is no list", arguments: FmtAndPopProgramTests.popCases)
	func pop(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: the conversion to a version")
struct VersionConversionProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say "1.2.3".Version.raku; say "1.2.3".Version.^name"#, "v1.2.3\nVersion\n"),
		PrintedCase(#"my Str $s = "2.0"; say Version($s).raku"#, "v2.0\n"),
		PrintedCase(#"sub f(Version() $v) { $v.raku }; say f("3.1")"#, "v3.1\n"),
	]

	@Test("a string converts to a version", arguments: VersionConversionProgramTests.cases)
	func conversion(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: BEGIN and EVAL in the body of a class")
struct ClassBodyCompileTimeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { BEGIN say ::?CLASS.^name }; say "x""#, "A\nx\n"),
		PrintedCase(#"class A { my $n = BEGIN ::?CLASS.^name; method n { $n } }; say A.n"#, "A\n"),
		PrintedCase(#"class X { BEGIN EVAL q[has $.x] }; say X.new(x => 3).x"#, "3\n"),
		// Run with the program, EVAL adds no attribute.
		PrintedCase(#"class X { EVAL q[has $.x] }; try X.new.x; say $!.^name"#, "X::Method::NotFound\n"),
	]

	@Test("::?CLASS and has at compile time and at run time", arguments: ClassBodyCompileTimeProgramTests.cases)
	func form(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a class with a representation")
struct RepresentationProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class C is repr('CStruct') { has uint8 $.a }; say C.new(a => 255).a; say C.new.a"#, "255\n0\n"),
		PrintedCase(#"class C is repr('P6opaque') { has uint8 $.a }; say C.new(a => 255).a; say C.new.a"#, "255\n0\n"),
	]

	@Test("objects are made and read as of any class", arguments: RepresentationProgramTests.cases)
	func representation(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a coercion type object in operations")
struct CoercionTypeObjectOperationProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"quietly { say Int() == 0; say ~Int(); say Int() + 1; say Str() ~ "x" }"#, "True\n\n1\nx\n")
	]

	@Test("it stands for an undefined value of the type", arguments: CoercionTypeObjectOperationProgramTests.cases)
	func operations(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let returnCases: [RaisedCase] = [
		RaisedCase(#"subset S of Str:D(Int:D); sub f(--> S) { Int }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected S but got Int (Int)")
	]

	@Test("a type object returned through a subset of a coercion", arguments: CoercionTypeObjectOperationProgramTests.returnCases)
	func refusedReturn(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: the values of an enumeration declared in a routine")
struct EnumInRoutineProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f { enum E <a b>; a }; say f() === f()"#, "True\n"),
		PrintedCase(#"sub f { my enum E <a b>; (a, b) }; my @x = f(); my @y = f(); say @x[0] === @y[0], " ", @x[1] === @y[1]"#, "True True\n"),
	]

	@Test("every call gives the same keys", arguments: EnumInRoutineProgramTests.cases)
	func identity(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
