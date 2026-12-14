// The reduction metaoperator `[op]`, run as whole programs through the public
// API: operators of every associativity, the triangle form `[\op]`, the
// negated form `[!op]`, an empty list and a list of one for each operator
// (the identity of the operator, or the one value), a routine in brackets as
// an infix operator, and the refusals.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends.

import RakuKit
import Testing

@Suite("Programs: reduction")
struct ReductionProgramTests {
	static let manyCases: [PrintedCase] = [
		PrintedCase("say [+] 1,2,3; say [*] 1..5; say [~] <a b c>; say [-] 10,2,3; say [/] 100,5,2; say [**] 2,3,2", "6\n120\nabc\n5\n10\n512\n"),
		PrintedCase("say [%] 17,5,3; say [lcm] 4,6; say [gcd] 12,18; say [+&] 12,10; say [+|] 12,10; say [+^] 12,10", "2\n12\n6\n8\n14\n6\n"),
		PrintedCase(
			"say [<] 1,2,3; say [<] 1,3,2; say [==] 1,1,1; say [==] 1,1,2; say [eq] <a a>; say [!=] 1,2,3; say [<=] 1,1,2; say [>] 3,2,1",
			"True\nFalse\nTrue\nFalse\nTrue\nTrue\nTrue\nTrue\n"),
		PrintedCase("say [min] 3,1,2; say [max] 3,1,2; say [min] <b a c>; say [max] <b a c>", "1\n3\na\nc\n"),
		PrintedCase("say [&&] 1,2,3; say [&&] 1,0,3; say [||] 0,'',5; say [||] 0,'',''; say [//] Any,Nil,3; say [//] Any,0,3", "3\n0\n5\n\n3\n0\n"),
		PrintedCase("say [,] 1,2,3", "(1 2 3)\n"),
		PrintedCase("say ([,] 1,2,3).^name", "List\n"),
		PrintedCase("my @a = 1,2,3; say [+] @a; say [*] @a; say [~] @a", "6\n6\n123\n"),
		PrintedCase("my @a = 1,2,3; say [+] @a, 4", "7\n"),
		PrintedCase("say [+] 1..10", "55\n"),
		PrintedCase("say [+] (1,2), (3,4)", "4\n"),
		PrintedCase("say [~] 1..3", "123\n"),
		PrintedCase("say [=>] 1,2,3", "1 => 2 => 3\n"),
		PrintedCase("say [x] 'a', 2, 2", "aaaa\n"),
		PrintedCase("say [xx] 'a', 2", "(a a)\n"),
		PrintedCase("say [*] 1..20; say [*] 1..25", "2432902008176640000\n15511210043330985984000000\n"),
		PrintedCase("say [+] 0.1, 0.2; say [+] 1, 2.5; say [~] 'a', 1, 2.5", "0.3\n3.5\na12.5\n"),
		PrintedCase("say [-] 1,2,3,4; say [/] 64,2,2,2; say [**] 2,2,3; say [**] 3,2", "-8\n8\n256\n9\n"),
		PrintedCase("say [%] 100,7,4; say [div] 100,7,2; say [mod] 100,7,4", "2\n7\n2\n"),
		PrintedCase("say [===] 1,1,1; say [eqv] 1,1,1; say [eqv] (1,2),(1,2); say [==] 1.0,1,1e0", "True\nTrue\nTrue\nTrue\n"),
		PrintedCase("say [lt] 'a','b','c'; say [lt] 'a','c','b'; say [gt] 'c','b','a'", "True\nFalse\nTrue\n"),
		PrintedCase("say [and] 1,2,3; say [or] 0,0; say [xor] 0,1", "3\n0\n1\n"),
		PrintedCase("say [after] 3,2,1; say [before] 1,2,3; say [?|] 0,0,1; say [?&] 1,1,0", "True\nTrue\nTrue\nFalse\n"),
		PrintedCase("say [^^] 0,1,0; say [^^] 1,1", "1\nNil\n"),
		PrintedCase("say [+](1,2,3); say [+](1,2,3) + 1; say ([+] 1,2,3) + 1", "6\n7\n7\n"),
		PrintedCase("my @a = [+] 1,2,3; say @a", "[6]\n"),
	]

	// The cross and zip operators reduce a list of lists.
	static let zipAndCrossCases: [PrintedCase] = [
		PrintedCase("say [Z] (1,2),(3,4)", "((1 3) (2 4))\n"),
		PrintedCase("say [X] (1,2),(3,4)", "((1 3) (1 4) (2 3) (2 4))\n"),
		PrintedCase("say [Z] (1,2),(3,4),(5,6)", "((1 3 5) (2 4 6))\n"),
	]

	@Test("zip and cross reduce a list of lists", arguments: ReductionProgramTests.zipAndCrossCases)
	func zipAndCross(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// A metaoperator applied to another operator inside a reduction.
	static let metaoperatorCases: [PrintedCase] = [
		PrintedCase("say [Z+] (1,2),(3,4)", "(4 6)\n"),
		PrintedCase("say [Zcmp] (1,2),(1,3)", "(Same Less)\n"),
		PrintedCase("say [Z~] <a b>, <c d>", "(ac bd)\n"),
		PrintedCase("say [X~] <a b>,<c d>", "(ac ad bc bd)\n"),
		PrintedCase("say [X*] (1,2),(3,4)", "(3 4 6 8)\n"),
		PrintedCase("say [R-] 1,2,3; say [R~] <a b c>; say [R+] 1,2,3", "0\ncba\n6\n"),
		PrintedCase("say [R,] 1,2,3", "(3 2 1)\n"),
		PrintedCase("say [!==] 1,2; say [+] (1,2,3) »*« (4,5,6)", "True\n32\n"),
		PrintedCase("say [\\R-] 1,2,3", "(3 1 0)\n"),
		PrintedCase("say [\\X+] (1,2),(10,20); say [\\Z+] (1,2),(10,20)", "((3) (11 21 12 22))\n((3) (11 22))\n"),
		PrintedCase("say [S+] 1,2", "3\n"),
	]

	@Test("a reduction over a metaoperator", arguments: ReductionProgramTests.metaoperatorCases)
	func metaoperators(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("a reduction of a list of several values", arguments: ReductionProgramTests.manyCases)
	func many(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// A binding in a declaration takes the whole list after it.
	static let bindingListCases: [PrintedCase] = [
		PrintedCase("sub p(|c) { c.raku }; say p +my @t := 1, 2, 3", "\\(3)\n"),
		PrintedCase("my $b := 7, 8; say $b", "(7 8)\n"),
		PrintedCase("my @t; sub p(|c) { c.raku }; say p +my @u := 1, 2, 3; say @u.elems", "\\(3)\n3\n"),
	]

	@Test("a binding in a declaration takes the whole list", arguments: ReductionProgramTests.bindingListCases)
	func bindingLists(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let triangleCases: [PrintedCase] = [
		PrintedCase("say [\\+] 1..5", "(1 3 6 10 15)\n"),
		PrintedCase("say [\\*] 1..5", "(1 2 6 24 120)\n"),
		PrintedCase("say [\\~] <a b c>", "(a ab abc)\n"),
		PrintedCase("say [\\-] 10,2,3", "(10 8 5)\n"),
		PrintedCase("say [\\**] 2,3,2", "(2 9 512)\n"),
		PrintedCase("say [\\<] 1,2,2,3", "(True True False False)\n"),
		PrintedCase("say [\\,] 1,2,3", "((1) (1 2) (1 2 3))\n"),
		PrintedCase("say [\\+] (); say [\\+] 5; say [\\~] 'a'", "()\n(5)\n(a)\n"),
	]

	@Test("the triangle form gives every partial result", arguments: ReductionProgramTests.triangleCases)
	func triangles(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let negatedCases: [PrintedCase] = [
		PrintedCase("say [!==] 1,2; say [!==] 1,1; say [!eq] <a b>; say [!<] 1,2", "True\nFalse\nTrue\nFalse\n"),
		PrintedCase("say [!eqv] 1,2", "True\n"),
	]

	@Test("the negated form", arguments: ReductionProgramTests.negatedCases)
	func negated(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// An empty list gives the identity of the operator; a list of one gives
	// that one value. These are the values of the language; the operator
	// value is asked for no values, one or two.
	static let fewCases: [PrintedCase] = [
		PrintedCase("say [+] (); say [*] (); say [~] ().raku; say [-] (); say [**] (); say [min] (); say [max] ()", "0\n1\n()\n0\n1\nInf\n-Inf\n"),
		PrintedCase("say [+] 5; say [*] 5; say [~] 5; say [min] 5; say [max] 5; say [-] 5; say [/] 5; say [**] 5", "5\n5\n5\n5\n5\n5\n5\n5\n"),
		PrintedCase(
			"say [<] (); say [<] 1; say [==] (); say [eq] <a>; say [&&] (); say [||] (); say [//] ().raku; say [&&] 7; say [||] 7; say [,] ().raku; say [,] 1",
			"True\nTrue\nTrue\nTrue\nTrue\nFalse\n()\n7\n7\n(())\n(1)\n"),
	]

	@Test("an empty list and a list of one", arguments: ReductionProgramTests.fewCases)
	func few(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let infixedCases: [PrintedCase] = [
		PrintedCase("sub f($a, $b) { \"($a $b)\" }; say [[&f]] 1,2,3", "((1 2) 3)\n"),
		PrintedCase("sub f($a, $b) { \"($a $b)\" }; say 1 [&f] 2; say 1 [&f] 2 [&f] 3", "(1 2)\n((1 2) 3)\n"),
		PrintedCase("say 3 [&atan2] 4; say (3 [&atan2] 4).round(0.01)", "0.6435011087932844\n0.64\n"),
		// Binds like +
		PrintedCase("sub f($a, $b) { $a + $b * 10 }; say 1 [&f] 2 + 1", "22\n"),
		PrintedCase("say atan2(1, 1).round(0.0001); say atan2(1).round(0.0001); say 1.atan2(1).round(0.0001)", "0.7854\n0.7854\n0.7854\n"),
	]

	@Test("a routine in brackets is an infix operator", arguments: ReductionProgramTests.infixedCases)
	func infixed(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// The refusals are compile errors with a class of their own.
	static let refusalCases: [PrintedCase] = [
		PrintedCase("try { EVAL '[cmp] 1,2' }; say $!.^name", "X::Syntax::CannotMeta\n"),
		PrintedCase("try { EVAL '[<=>] 1,2' }; say $!.^name", "X::Syntax::CannotMeta\n"),
		PrintedCase("try { EVAL '[leg] 1,2' }; say $!.^name", "X::Syntax::CannotMeta\n"),
		PrintedCase("try { EVAL '[!+] 1,2' }; say $!.^name", "X::Syntax::CannotMeta\n"),
	]

	@Test("an operator that cannot be reduced with is refused", arguments: ReductionProgramTests.refusalCases)
	func refusals(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
