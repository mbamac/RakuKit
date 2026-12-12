// Composition of routines (`∘` and `o`) and the operators as values, run as
// whole programs through the public API: the order of the calls, chains,
// the arity of the result, an operator called with no argument, one or
// several, an operator handed to `reduce`, `sort` and `min`, `sort` as a
// routine, and a routine turned into text.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends.

import RakuKit
import Testing

@Suite("Programs: composition")
struct CompositionProgramTests {
	static let composeCases: [PrintedCase] = [
		PrintedCase("my &f = { $_ + 1 }; my &g = { $_ * 2 }; say (&f ∘ &g)(3); say (&f o &g)(3); say (&g ∘ &f)(3)", "7\n7\n8\n"),
		PrintedCase("my &f = { $_ + 1 }; my &g = { $_ * 2 }; say (&f ∘ &g ∘ &f)(1); say (&f ∘ (&g ∘ &f))(1); say ((&f ∘ &g) ∘ &f)(1)", "5\n5\n5\n"),
		PrintedCase("my &f = { $_ + 1 }; my &g = { $_ * 2 }; my &h = &f ∘ &g; say h(5); say h.^name; say &h ~~ Callable", "11\nInt\nTrue\n"),
		PrintedCase("my &f = -> $x { $x ~ 'f' }; my &g = -> $x { $x ~ 'g' }; say (&f ∘ &g)('x'); say (&g ∘ &f)('x')", "xgf\nxfg\n"),
		PrintedCase("my &f = { $_ + 1 }; my &g = { $_ * 2 }; say &infix:<o>(&f, &g)(3); say &infix:<∘>(&f, &g)(3)", "7\n7\n"),
		PrintedCase("my &f = { $_ + 1 }; say (&f ∘ &f ∘ &f)(0)", "3\n"),
		// The composed routine takes what the last one takes
		PrintedCase("sub add($a, $b) { $a + $b }; sub dbl($x) { $x * 2 }; say (&dbl ∘ &add)(1, 2)", "6\n"),
		PrintedCase("sub add($a, $b) { $a + $b }; sub dbl($x) { $x * 2 }; say (&dbl ∘ &add).arity; say (&dbl ∘ &add).count; say (&dbl ∘ &dbl).arity", "2\n2\n1\n"),
		// Built-in routines and operators compose
		PrintedCase("say (&chars ∘ &uc)(\"abc\"); say (&uc ∘ &lc)(\"Ab\")", "3\nAB\n"),
		PrintedCase("say (&abs ∘ &infix:<->)(3, 10)", "7\n"),
		PrintedCase("say (&sqrt ∘ &abs)(-16)", "4\n"),
	]

	@Test("the right routine is called first", arguments: CompositionProgramTests.composeCases)
	func composing(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let valueCases: [PrintedCase] = [
		// An operator as a value takes no argument, one, or as many as the
		// operator takes
		PrintedCase("say (&infix:<+>).arity; say (&infix:<+>).count; say (&infix:<~>).arity; say (&infix:<cmp>).arity; say (&infix:<cmp>).count", "0\n2\n0\n0\n2\n"),
		PrintedCase("say &infix:<+>(); say &infix:<*>(); say &infix:<~>(5); say &infix:<+>(5); say &infix:<*>(5); say &infix:<+>(1, 2); say &infix:<~>('a', 'b', 'c')", "0\n1\n5\n5\n5\n3\nabc\n"),
		PrintedCase("say (1, 2, 3).reduce(&infix:<+>); say (1, 2, 3).reduce(&infix:<*>); say <b a c>.sort(&infix:<cmp>); say <b a c>.sort(&infix:<leg>)", "6\n6\n(a b c)\n(a b c)\n"),
		PrintedCase("say (1, 2, 3).map(&infix:<+>.assuming(10)).raku", "(11, 12, 13).Seq\n"),
		PrintedCase("say <10 9 100>.min(&infix:<cmp>)", "9\n"),
		PrintedCase("say infix:<+>(1, 2)", "3\n"),
	]

	@Test("an operator as a value", arguments: CompositionProgramTests.valueCases)
	func values(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let routineCases: [PrintedCase] = [
		// sort called as a routine
		PrintedCase("say sort(<3 1 2>); say sort({ $^b <=> $^a }, <3 1 2>)", "(1 2 3)\n(3 2 1)\n"),
		PrintedCase("say \"abc\".match('b').from; say \"abc\".match('b').pos; say \"abc\".match('z').defined; say \"abcb\".match('b', :g).elems", "1\n2\nFalse\n2\n"),
	]

	@Test("sort as a routine and match with a string", arguments: CompositionProgramTests.routineCases)
	func routines(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// The text of a routine is its name (and the language warns on the
	// error stream, which this test does not read).
	@Test("a routine turned into text is its name")
	func routineText() throws {
		let host = try CollectedInterpreter()
		let result = host.run("say ~&infix:<+>")
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed == "infix:<+>\n")
	}
}
