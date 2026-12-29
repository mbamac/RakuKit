// Subsets in the choice of a multi candidate.
//
// Expected values come from running the language.

import RakuKit
import Testing

private let even = "subset Ev of Int where * %% 2; "

@Suite("Programs: multi candidates with subsets")
struct SubsetMultiProgramTests {
	static let orderCases: [PrintedCase] = [
		// A subset is narrower than its base even without a condition.
		PrintedCase(#"subset S of Int; multi f(Int $x) { "int" }; multi f(S $x) { "S" }; say f(1)"#, "S\n"),
		PrintedCase(#"multi f(Int $x) { "int" }; multi f(Int $x where * > 0) { "pos" }; say f(1), " ", f(-1)"#, "pos int\n"),
		// Among constrained candidates the first declared wins.
		PrintedCase(even + #"subset Big of Int where * > 10; multi f(Ev $x) { "ev" }; multi f(Big $x) { "big" }; say f(12), " ", f(11)"#, "ev big\n"),
		PrintedCase(even + #"subset Big of Int where * > 10; multi f(Big $x) { "big" }; multi f(Ev $x) { "ev" }; say f(12), " ", f(2)"#, "big ev\n"),
		PrintedCase(even + #"subset Sm of Ev where * < 10; multi f(Ev $x) { "ev" }; multi f(Sm $x) { "sm" }; say f(2)"#, "ev\n"),
		PrintedCase(even + #"subset Sm of Ev where * < 10; multi f(Sm $x) { "sm" }; multi f(Ev $x) { "ev" }; say f(2), " ", f(20)"#, "sm ev\n"),
		PrintedCase(even + #"multi f(Ev $x) { "ev" }; multi f(2) { "two" }; say f(2)"#, "ev\n"),
		PrintedCase(even + #"multi f(2) { "two" }; multi f(Ev $x) { "ev" }; say f(2), " ", f(4)"#, "two ev\n"),
		PrintedCase(even + #"multi f(Int $x where * > 0) { "pos" }; multi f(Ev $x) { "ev" }; say f(2), " ", f(-2)"#, "pos ev\n"),
		PrintedCase(even + #"multi f(Ev $x) { "ev" }; multi f(Int $x) is default { "def" }; say f(2)"#, "ev\n"),
	]

	@Test("constrained candidates come first, in the order of declaration", arguments: SubsetMultiProgramTests.orderCases)
	func order(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let askingCases: [PrintedCase] = [
		PrintedCase(#"subset S of Int where { say "asked $_"; True }; multi f(S $x) { say "S" }; f(1); f(2)"#, "asked 1\nS\nasked 2\nS\n"),
		PrintedCase(#"my $ok = True; subset S of Int where { $ok }; multi f(S $x) { "S" }; multi f(Int $x) { "int" }; say f(1); $ok = False; say f(1)"#, "S\nint\n"),
		PrintedCase(#"subset S of Int where { say "asked"; False }; multi f(S $x, S $y) { }; multi f(Int $x, Int $y) { say "int" }; f(1, 2)"#, "asked\nint\n"),
		PrintedCase(#"subset S of Int where { say "asked"; True }; proto f(S $) {*}; multi f(Int $x) { say "int" }; f(1)"#, "asked\nint\n"),
	]

	@Test("the condition is asked once for an argument, every time", arguments: SubsetMultiProgramTests.askingCases)
	func asking(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let typeObjectCases: [PrintedCase] = [
		PrintedCase(#"subset P of Int where * > 0; multi f(P:D $x) { "D" }; multi f(Int:U $x) { "U" }; multi f(Any $x) { "any" }; say join " ", f(5), f(Int), f(-5)"#, "D U any\n"),
		PrintedCase(even + #"multi f(Ev :$x!) { "ev" }; multi f(Int :$x!) { "int" }; say f(x => 2), " ", f(x => 3)"#, "ev int\n"),
	]

	@Test("a type object and a named argument", arguments: SubsetMultiProgramTests.typeObjectCases)
	func typeObject(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(even + #"multi f(Ev $x) { }; my $v = 3; f($v)"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"subset S of Int where * > 0; proto f(S $) {*}; multi f(Int $x) { }; my $v = -1; f($v)"#, "X::TypeCheck::Binding::Parameter", nil),
	]

	@Test("no candidate takes what the subset refuses", arguments: SubsetMultiProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
