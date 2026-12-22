// `gather` and `take`, the sequence they make, and ranges, run as whole
// programs through the public API.
//
// Expected output comes from running the language; the programs are
// kept outside the repository.
// The cases where this program differs from the language on purpose say so.

import RakuKit
import Testing

/// Runs a program in a new interpreter and checks that it ended without an
/// error and printed what it should.
private func expectOutput(_ testCase: PrintedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

@Suite("Programs: gather and take")
struct GatherProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my @a = gather { take 1; take 2 }; say @a.elems; say @a[0]; say @a[1]", "2\n1\n2\n"),
		PrintedCase("my @a = gather for 1..3 { take $_ * 2 }; say @a.join(',')", "2,4,6\n"),
		PrintedCase("my @a = gather take 5; say @a[0]", "5\n"),
		// What the body does runs only as far as the values are asked for
		PrintedCase("for gather { say 'a'; take 1; say 'b'; take 2 } { say $_ }", "a\n1\nb\n2\n"),
		PrintedCase(
			"my $s = gather { say 'p'; take 1; say 'q'; take 2 }; say 'start'; say $s[0]; say 'mid'; say $s[1]",
			"start\np\n1\nmid\nq\n2\n"),
		// take gives back its argument
		PrintedCase("my @a = gather { my $r = take 7; take $r + 1 }; say @a.join(',')", "7,8\n"),
		// take in a procedure the body calls, and a gather inside a gather
		PrintedCase("sub t($x) { take $x * 10 }; my @a = gather { t(1); t(2) }; say @a.join(',')", "10,20\n"),
		PrintedCase(
			"my @a = gather { take 1; my @b = gather { take 2; take 3 }; take @b.elems; take 4 }; say @a.join(',')",
			"1,2,4\n"),
		// Leaving a loop inside the body, and leaving a loop over the sequence
		PrintedCase("my @a = gather { for 1..5 { last if $_ > 2; take $_ } }; say @a.join(',')", "1,2\n"),
		PrintedCase("for gather { take 1; take 2; take 3 } { last if $_ == 2; say $_ }", "1\n"),
		// A list taken is one element; the value of the last statement is not an element
		PrintedCase("my @a = gather { take 1, 2 }; say @a.elems", "1\n"),
		PrintedCase("my @a = gather { take 1; my $z = 99 }; say @a.join(',')", "1\n"),
		// What can be asked of the sequence
		PrintedCase("my $s = gather { take 1; take 2; take 3 }; say $s.elems", "3\n"),
		PrintedCase("my $s = gather { take 1; take 2; take 3 }; say $s.eager.elems", "3\n"),
		PrintedCase("my $s = gather { take 1; take 2; take 3 }; say $s.list.elems", "3\n"),
		// A sequence in a scalar is walked, not taken for one value
		PrintedCase("my $s = gather { take 1; take 2 }; my $n = 0; for $s { $n++ }; say $n", "1\n"),
	]

	@Test("gather makes a sequence that is produced as it is asked for", arguments: GatherProgramTests.cases)
	func gather(_ testCase: PrintedCase) throws {
		try expectOutput(testCase)
	}

	@Test("an error of the body comes out where the value that needs it is asked for", arguments: [
		PrintedCase("my $s = gather { take 1; die 'boom' }; say $s[0]; try { say $s[1] }; say $!.message", "1\nboom\n"),
		// Assigned to an array, the sequence is produced at once
		PrintedCase(
			"my $r = 'no'; try { my @a = gather { take 1; die 'boom' }; $r = 'assigned' }; say $r; say $!.message",
			"no\nboom\n"),
	])
	func bodyError(_ testCase: PrintedCase) throws {
		try expectOutput(testCase)
	}

	@Test("take outside gather is a control exception that says so", arguments: [
		PrintedCase("try take 1; say $!.^name; say $!.message", "X::ControlFlow\ntake without gather\n"),
		PrintedCase("sub f { take 1 }; try f(); say $!.^name", "X::ControlFlow\n"),
	])
	func takeOutside(_ testCase: PrintedCase) throws {
		try expectOutput(testCase)
	}

	@Test("take outside gather ends a program with that exception")
	func takeOutsideEndsTheProgram() throws {
		let host = try CollectedInterpreter()
		let result = host.run("say 'before'; take 1; say 'after'")
		#expect(result.error?.typeName == "X::ControlFlow", "\(String(describing: result.error))")
		#expect(result.error?.message == "take without gather", "\(String(describing: result.error))")
		#expect(result.printed == "before\n")
	}

	// The first walk consumes the sequence
	@Test("a sequence walked a second time throws")
	func walkedTwice() throws {
		try expectOutput(
			PrintedCase(
				"my $s = gather { take 1; take 2 }; my $n = 0; for $s.list { $n++ }; try { for $s.list { $n++ } }; say $!.^name; say $n",
				"X::Seq::Consumed\n2\n"))
	}

	@Test("a cached sequence can be walked a second time")
	func cachedWalkedTwice() throws {
		try expectOutput(
			PrintedCase(
				"my $s = (gather { take 1; take 2 }).cache; my $n = 0; for $s.list { $n++ }; for $s.list { $n++ }; say $n",
				"4\n"))
	}

	@Test("many sequences one after another")
	func manySequences() throws {
		let source = """
			my $total = 0;
			my $i = 0;
			while $i < 200 {
				my $s = gather { take $i; take 1 };
				$total += $s[0] + $s[1];
				$i++;
			}
			say $total
			"""
		try expectOutput(PrintedCase(source, "20100\n"))
	}
}

@Suite("Programs: ranges")
struct RangeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("for 1..3 { say $_ }", "1\n2\n3\n"),
		PrintedCase("for ^3 { say $_ }", "0\n1\n2\n"),
		PrintedCase("for 1..^3 { say $_ }", "1\n2\n"),
		PrintedCase("for 1^..3 { say $_ }", "2\n3\n"),
		PrintedCase("for 1^..^4 { say $_ }", "2\n3\n"),
		// Ends that are variables
		PrintedCase("my $a = 2; my $b = 4; for $a..$b { say $_ }", "2\n3\n4\n"),
		PrintedCase("my $n = 2; for ^$n { say $_ }", "0\n1\n"),
		// No end: the loop ends by itself
		PrintedCase("for 1..* { last if $_ > 3; say $_ }", "1\n2\n3\n"),
		// An empty range makes no turn
		PrintedCase("for 3..1 { say 'x' }; say 'done'", "done\n"),
		PrintedCase("my @a = 1..5; say @a.join(',')", "1,2,3,4,5\n"),
		PrintedCase("my $r = 1..5; say $r[2]", "3\n"),
		PrintedCase("my $r = 1..3; say $r.elems", "3\n"),
		PrintedCase("my $r = 1^..^4; say $r.elems", "2\n"),
		PrintedCase("my $r = 1..*; try { say $r.elems }; say $!.^name", "X::Cannot::Lazy\n"),
	]

	@Test("a range gives the numbers between its ends, as many as the ends and the exclusions leave", arguments: RangeProgramTests.cases)
	func ranges(_ testCase: PrintedCase) throws {
		try expectOutput(testCase)
	}

	// A range with no end makes a lazy array: its elements are computed when
	// they are asked for, and its count cannot be known.
	@Test("a range with no end put into an array makes a lazy array")
	func infiniteIntoArray() throws {
		try expectOutput(PrintedCase("my @a = 1..*; say @a[^3]; say @a.is-lazy; try { say @a.elems }; say $!.^name", "(1 2 3)\nTrue\nX::Cannot::Lazy\n"))
	}

	// Two strings give the strings between them, and the range itself is a
	// `Range` that knows its ends.
	@Test("a range of two strings gives the strings between them")
	func stringEnds() throws {
		try expectOutput(PrintedCase("my @r = 'a'..'e'; say @r.elems; say @r[0]; say @r[4]", "5\na\ne\n"))
		try expectOutput(PrintedCase("my $r = 'a'..'e'; say $r.^name; say $r.min; say $r.max", "Range\na\ne\n"))
	}

	@Test("a range whose ends are fractions keeps them")
	func endsNotInt() throws {
		try expectOutput(PrintedCase("my $r = 1.5..3; say $r.raku; say $r.min; say $r.max; say $r.elems; say $r.list", "1.5..3\n1.5\n3\n2\n(1.5 2.5)\n"))
	}
}
