// Searching in text (`index`, `rindex`, `indices`), `substr` with fewer or
// other arguments than a start and a length, and what the list methods do
// with a list that is lazy: nothing is cut off silently, a method that needs
// all the values refuses, and a method that can stay lazy does.
//
// Expected values come from running the language, not from the code under
// test; the programs and the script that runs them in both front-ends of the
// reference are in `t/agents/test-writer/e21e/` (`cases.txt`, `run.pl`).

import RakuKit
import Testing

@Suite("Programs: index, rindex and indices")
struct TextSearchProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"say "abcbd".index("b"); say "abcbd".rindex("b"); say "abcbd".rindex("b", 2); say "abcbd".index("b", 2)"#,
			"1\n3\n1\n3\n"),
		PrintedCase(#"say index("abcd", "b", 2); say index(12345, 3); say index("abcd", "z").gist"#, "Nil\n2\nNil\n"),
		PrintedCase(
			#"say "aaaa".indices("aa"); say "aaaa".indices("aa", :overlap); say "aaaa".indices("aa", 1); say "abc".indices("")"#,
			"(0 2)\n(0 1 2)\n(1)\n(0 1 2 3)\n"),
		// A negative start is a failure that names the routine.
		PrintedCase(
			#"say "abc".index("b", -1).exception.message; say "abc".rindex("b", -1).exception.message; say "abc".indices("b", -1).exception.message"#,
			"Position in calling 'index' out of range. Is: -1, should be in 0..3\nPosition in calling 'rindex' out of range. Is: -1, should be in 0..3\nPosition in calling 'indices' out of range. Is: -1, should be in 0..3\n"),
		PrintedCase(#"say "abc".index("b", 9).gist; say "abc".index("", 3); say "abc".indices("b", 9)"#, "Nil\n3\n()\n"),
		PrintedCase(
			#"say index("abcd", "b"|"c"); say "abc".index("b"|"c"); say index("abcd", "b", 1|2)"#,
			"any(1, 2)\nany(1, 2)\nany(1, Nil)\n"),
		// A list of needles gives the first (or the last) position of any of them.
		PrintedCase(#"say "abxc".index(<x c>); say "abxc".rindex(<a b>)"#, "2\n1\n"),
	]

	@Test("positions of a needle, with a start, with junctions and with a list of needles", arguments: TextSearchProgramTests.cases)
	func textSearch(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: substr with a single argument or a range")
struct SubstrFormProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say "abcdef".substr; say substr("abcd"); say substr(12345).raku"#, "abcdef\nabcd\n\"12345\"\n"),
		// A start or a length that is code gets the number of characters it may use.
		PrintedCase(#"say "abcdef".substr(* div 2); say "abcdef".substr(2, * div 2); say "abcdef".substr(*-2)"#, "def\ncd\nef\n"),
		PrintedCase(
			#"say "abcdef".substr(2..4); say "abcdef".substr(2^..4); say "abcdef".substr(2..^4); say "abcdef".substr(2..*); say "abcdef".substr(2..10); say "abcdef".substr(4..2)"#,
			"cde\nde\ncd\ncdef\ncdef\nef\n"),
		PrintedCase(#"say "abcdef".substr(2, Inf); say "abcdef".substr(2, *); say "abcdef".substr(1, 2)"#, "cdef\ncdef\nbc\n"),
		PrintedCase(#"try "abcdef".substr(1, 2, 3); say $!.message.chars > 0"#, "True\n"),
	]

	@Test("substr takes the whole text, a range, or code for the start and the length", arguments: SubstrFormProgramTests.cases)
	func substrForms(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: lazy lists in text forms")
struct LazyListTextProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my @a = 1..*; say @a[^3]; say @a.join(\",\"); say @a.Str", "(1 2 3)\n1,2,3,...\n1 2 3 ...\n"),
		PrintedCase("my @a = (1, 2, 3).lazy; say @a.join(\",\"); say @a.Str; say @a.raku", "...\n...\n[...]\n"),
		PrintedCase(
			"my @a = 1..*; say @a[^3]; say @a.raku; say @a.is-lazy; say @a.Seq.is-lazy; say @a.Bool",
			"(1 2 3)\n[...]\nTrue\nTrue\nTrue\n"),
	]

	@Test("only the values already computed are shown, then three dots", arguments: LazyListTextProgramTests.cases)
	func lazyText(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: lazy lists stay lazy")
struct LazyListStayProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"say (1..*).Seq.is-lazy; say (1..*).lazy.is-lazy; say (1..*).flat.is-lazy; say (1..*).values.is-lazy; say (1..*).list.is-lazy",
			"True\nTrue\nTrue\nTrue\nTrue\n"),
		PrintedCase("say (1..*).Seq[^3]; say (1..*).flat[^3]; say (1..*).values[^2]", "(1 2 3)\n(1 2 3)\n(1 2)\n"),
	]

	@Test("conversions of an endless range give a lazy sequence", arguments: LazyListStayProgramTests.cases)
	func lazyStays(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: methods that refuse a lazy list")
struct LazyListRefusalProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"my @l = 1..*; try @l.sort; say $!.^name; say $!.message",
			"X::Cannot::Lazy\nCannot .sort a lazy list onto a Array\n"),
		PrintedCase("my @l = 1..*; say @l.reverse.^name; say (1..*).reverse.^name", "Failure\nFailure\n"),
		PrintedCase(
			"my @l = 1..*; try @l.max; say $!.^name; try @l.min; say $!.^name; try @l.minmax; say $!.^name",
			"X::Cannot::Lazy\nX::Cannot::Lazy\nX::Cannot::Lazy\n"),
		// Taking the first element is allowed, taking the last is not.
		PrintedCase(
			"my @l = 1..*; try @l.pop; say $!.^name; say $!.message; say @l.shift",
			"X::Cannot::Lazy\nCannot pop from a lazy list onto a Array\n1\n"),
		PrintedCase(
			"my @l = 1..*; try @l.end; say $!.message; try (1..*).Seq.end; say $!.message",
			"Cannot .elems a lazy list\nCannot .end a lazy list\n"),
	]

	@Test("a method that needs every value refuses a lazy list", arguments: LazyListRefusalProgramTests.cases)
	func lazyRefusal(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the last index")
struct EndMethodProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"say (1, 2, 3).end; say ().end; say 5.end; say (1..5).end; say end((1, 2, 3)); say "abc".end; say %(a => 1, b => 2).end"#,
			"2\n-1\n0\n4\n2\n0\n1\n"),
	]

	@Test("end is the number of elements less one", arguments: EndMethodProgramTests.cases)
	func end(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
