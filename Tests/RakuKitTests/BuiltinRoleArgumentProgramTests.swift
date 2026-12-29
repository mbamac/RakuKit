// The roles of the language that a class of a program can do: `Positional`,
// `Associative` and `Callable` with and without their types, `Real` with
// `Numeric`, and `Iterable`.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: Positional, Associative and Callable with their types")
struct BuiltinRoleArgumentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A does Positional[Int] { }; say A.of.^name, " ", A ~~ Positional, " ", A ~~ Positional[Cool], " ", A ~~ Positional[Str]"#, "Int True True False\n"),
		PrintedCase(#"class A does Positional { }; say A.of.^name"#, "Mu\n"),
		PrintedCase(#"class A does Associative[Int, Str] { }; say A.of.^name, " ", A.keyof.^name"#, "Int Str\n"),
		PrintedCase(#"class A does Associative { }; say A.of.^name, " ", A.keyof.^name"#, "Mu Str(Any)\n"),
		PrintedCase(#"class A does Associative[Int, Str] { }; say A ~~ Associative[Int]"#, "False\n"),
		PrintedCase(#"class A does Associative[Int] { }; say A ~~ Associative[Int], " ", A ~~ Associative[Cool]"#, "True True\n"),
		PrintedCase(#"class A does Callable[Int] { }; say A.of.^name, " ", A.returns.^name"#, "Int Int\n"),
		PrintedCase(#"say Positional[Int].of.^name, " ", Associative.keyof.^name"#, "Int Str(Any)\n"),
		PrintedCase(#"say (5 but Positional).of.^name"#, "Mu\n"),
		PrintedCase(#"class A does Positional[Int] { }; say A.^roles.map(*.^name).join(" ")"#, "Positional[Int]\n"),
		PrintedCase(#"class A does Positional[Int] does Associative[Str] { method of { "own" } }; say A.of, " ", A.new.Positional::of.^name, " ", A.new.Associative::of.^name"#, "own Int Str\n"),
	]

	@Test("of, keyof and what passes", arguments: BuiltinRoleArgumentProgramTests.cases)
	func arguments(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let bindingCases: [PrintedCase] = [
		PrintedCase(#"class A does Positional { method AT-POS($i) { $i * 2 }; method elems { 3 } }; my @a := A.new; say @a[2], " ", @a[*-1]"#, "4 4\n"),
		PrintedCase(#"sub f(@x) { @x[1] }; class A does Positional { method AT-POS($i) { "p$i" } }; say f(A.new)"#, "p1\n"),
		PrintedCase(#"sub g(Int @x) { @x.of.^name }; class A does Positional[Int] { }; say g(A.new)"#, "Int\n"),
		PrintedCase(#"class A does Associative { method AT-KEY($k) { "k$k" } }; my %h := A.new; say %h<x>"#, "kx\n"),
	]

	@Test("a class with the role binds to the sigil of the role", arguments: BuiltinRoleArgumentProgramTests.bindingCases)
	func binding(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"class K { }; sub f(@x) { }; f(K.new)"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"class A does Positional[Int] does Associative[Str] { }"#, "X::Role::Unresolved::Method", nil),
	]

	@Test("a class without the role, and two roles with one method", arguments: BuiltinRoleArgumentProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: Associative with one argument and with two")
struct AssociativeArgumentCountProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say Associative[Int,Str] ~~ Associative[Int], " ", Associative[Int] ~~ Associative[Int,Str]"#, "False False\n"),
	]

	@Test("they are not compared with each other", arguments: AssociativeArgumentCountProgramTests.cases)
	func compared(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: Real, Numeric and Iterable done by a class")
struct BuiltinRoleNumericProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A does Real { method Bridge { 2e0 } }; say A ~~ Real, " ", A ~~ Numeric, " ", A.new + 1"#, "True True 3\n"),
		PrintedCase(#"class A does Real { method Bridge { 2e0 } }; say A.new ~~ Numeric, " ", A.new.Int"#, "True 2\n"),
		PrintedCase(#"class A does Iterable { method iterator { (1, 2).iterator } }; my $a = A.new; for $a<> { print $_, " " }; say ""; say [|$a].elems"#, "1 2 \n1\n"),
		PrintedCase(#"class A does Iterable { method iterator { (1, 2).iterator } }; say A.new.map(* + 1)"#, "(2 3)\n"),
	]

	@Test("the role gives what the language gives for it", arguments: BuiltinRoleNumericProgramTests.cases)
	func done(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
