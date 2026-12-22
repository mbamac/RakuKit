// A `take` in the code that `map`, `grep`, `X`, `Z` and the other lazy forms
// of the library call belongs to the `gather` around them, not to the
// sequence they make; and outside of a `gather` it is an error. Run as whole
// programs through the public API.
//
// Expected values come from running the language.

import RakuKit
import Testing

private func expectPrinted(_ testCase: PrintedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

@Suite("Programs: take in the code of map and grep")
struct TakeInMapProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say gather { (^10).map: *.take; Nil }"#, "(0 1 2 3 4 5 6 7 8 9)\n"),
		PrintedCase(#"my @m; say gather { @m = (^3).map({ take $_; 'x' }) }; say @m"#, "(0 1 2)\n[x x x]\n"),
		PrintedCase(#"my @m; say gather { @m = (^3).grep({ take $_ * 10; True }) }; say @m"#, "(0 10 20)\n[0 1 2]\n"),
		PrintedCase(#"try (^3).map({ take $_ }).eager; say $!.^name; say $!.message"#, "X::ControlFlow\ntake without gather\n"),
		PrintedCase(#"say gather { (^3).map({ take $_; $_ }).grep({ take -$_; True }).eager }"#, "(0 0 1 -1 2 -2)\n"),
		PrintedCase(#"say gather { my @a = (^3).map({ take $_; $_ }); take @a.elems }"#, "(0 1 2 3)\n"),
		PrintedCase(#"say gather { (^3).map({ take $_ }).elems }"#, "(0 1 2)\n"),
		PrintedCase(#"say gather { for (^3).map({ take $_; 'x' }) { } }"#, "(0 1 2)\n"),
		PrintedCase(#"say gather { for (^3).map({ take $_; 'x' }) { take $_ } }"#, "(0 x 1 x 2 x)\n"),
		PrintedCase(#"say gather { (^3).map({ take $_; $_ }).join('-').say }"#, "0-1-2\n(0 1 2)\n"),
		PrintedCase(#"say gather { my $s = (^3).map({ take $_; $_ }); say $s[1]; say $s[2] }"#, "1\n2\n(0 1 2)\n"),
		PrintedCase(#"say gather { my $s = (^3).map({ take $_; $_ }); say $s.cache; say $s.cache }"#, "(0 1 2)\n(0 1 2)\n(0 1 2)\n"),
		PrintedCase(#"say gather { say (^3).map({ take $_; $_ + 1 }).elems }"#, "3\n(0 1 2)\n"),
		PrintedCase(#"say gather { (^3).map({ take $_ * 2; $_ }).sink }"#, "(0 2 4)\n"),
		PrintedCase(#"say gather { (^3).map({ take $_; $_ }).Str.say }"#, "0 1 2\n(0 1 2)\n"),
		PrintedCase(#"say gather { say (^3).map({ take $_; $_ }).gist }"#, "(0 1 2)\n(0 1 2)\n"),
		PrintedCase(#"say gather { say (^3).map({ take $_; $_ }).raku }"#, "(0, 1, 2).Seq\n(0 1 2)\n"),
		PrintedCase(#"say gather { say so (^3).map({ take $_; $_ }) }"#, "True\n(0)\n"),
		PrintedCase(#"say gather { say +(^3).map({ take $_; $_ }) }"#, "3\n(0 1 2)\n"),
		PrintedCase(#"say gather { (^3).map({ take $_; $_ }).tail.say }"#, "2\n(0 1 2)\n"),
		PrintedCase(#"say gather { (^3).map({ take $_; $_ }).reverse.say }"#, "(2 1 0)\n(0 1 2)\n"),
		PrintedCase(#"say gather { (^3).map({ take $_; $_ }).sort.say }"#, "(0 1 2)\n(0 1 2)\n"),
		PrintedCase(#"say gather { say ((^3).map({ take $_; $_ }) ~~ (0, 1, 2)) }"#, "True\n(0 1 2)\n"),
		PrintedCase(#"say gather { my %h = (^3).map({ take $_; $_ => 1 }); say %h.keys.sort }"#, "(0 1 2)\n(0 1 2)\n"),
	]

	@Test("a take in the block of map reaches the gather around it", arguments: TakeInMapProgramTests.cases)
	func takeInMap(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: take, last and next in the code of a lazy form")
struct TakeWithControlProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say gather { (^5).map({ take $_; last if $_ == 2; $_ }).eager }"#, "(0 1 2)\n"),
		PrintedCase(#"say gather { (^5).map({ take $_; next if $_ == 1; $_ }).eager }"#, "(0 1 2 3 4)\n"),
		PrintedCase(#"say gather { (^2).map({ my @i = gather { take $_ * 10 }; take @i.join }).eager }"#, "(0 10)\n"),
		PrintedCase(#"say gather { (^6).map({ take $_; $_ }).grep(* %% 2).map({ take $_ * 10; $_ }).eager }"#, "(0 0 1 2 20 3 4 40 5)\n"),
		PrintedCase(#"say gather { (^3).kv.map({ take $_; 1 }).eager }"#, "(0 0 1 1 2 2)\n"),
		PrintedCase(#"say gather { (^3).keys.map({ take $_; 1 }).eager }"#, "(0 1 2)\n"),
		PrintedCase(#"say gather { ((1, 2).map({ take $_; $_ }) X (3, 4)).eager }"#, "(1 2)\n"),
		PrintedCase(#"say gather { ((1, 2).map({ take $_; $_ }) Z (3, 4)).eager }"#, "(1 2)\n"),
		PrintedCase(#"say gather { my @a = [\+] (1, 2, 3).map({ take $_; $_ }); say @a }"#, "[1 3 6]\n(1 2 3)\n"),
		PrintedCase(#"say gather { (^2).map({ take-rw $_; $_ }).eager }"#, "(0 1)\n"),
		PrintedCase(#"my @a = 1, 2; say gather { for @a.map({ take $_; $_ }) { $_ *= 2 } }; say @a"#, "(1 2)\n[2 4]\n"),
		PrintedCase(#"my $c = 0; say gather { (^3).map({ $c++; take $_ }).eager }; say $c"#, "(0 1 2)\n3\n"),
		PrintedCase(#"say gather { my $s = (^3).map({ take $_; $_ }); say $s.head(2) }"#, "(0 1)\n(0 1)\n"),
		PrintedCase(#"say gather { Seq.from-loop({ take 1; 2 }, { state $i = 0; $i++ < 2 }).eager }"#, "(1 1)\n"),
		PrintedCase(#"say gather { say Seq.from-loop({ take 1; 2 }, { state $i = 0; $i++ < 2 }).eager }"#, "(2 2)\n(1 1)\n"),
	]

	@Test("take, last and next in a lazy form behave as in a loop", arguments: TakeWithControlProgramTests.cases)
	func takeWithControl(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: a take that went wrong leaves the next reader right")
struct TakeFailureProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"my $s = (^3).map({ take $_; $_ }); try for @$s { }; say $!.^name; try for @$s { }; say $!.^name"#,
			"X::ControlFlow\nX::ControlFlow\n"),
		PrintedCase(
			#"my @r = gather { try (^3).map({ take $_ }).eager; (^2).map({ take $_ + 10; $_ }).eager }; say @r"#,
			"[0 1 2 10 11]\n"),
		PrintedCase(
			#"my $s = (^3).map({ take $_; $_ }); my @out = gather { try $s.eager; take 99 }; say @out"#,
			"[0 1 2 99]\n"),
	]

	@Test("a take that found no gather does not spoil the Seq", arguments: TakeFailureProgramTests.cases)
	func takeFailure(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: a take that found no gather, read twice")
struct TakeFailureTwiceProgramTests {
	@Test("the second read of the sequence says it was consumed")
	func secondRead() throws {
		try expectPrinted(
			PrintedCase(
				#"my $s = (^3).map({ take $_; $_ }); try $s.eager; say $!.^name; try $s.eager; say $!.^name"#,
				"X::ControlFlow\nX::Seq::Consumed\n"))
	}
}

@Suite("Programs: a lazy loop that takes")
struct LazyLoopTakeProgramTests {
	@Test("the take in the body of lazy for goes to the gather around it")
	func lazyFor() throws {
		try expectPrinted(PrintedCase(#"say gather { lazy for ^3 { take $_ * 2 } }"#, "(0 2 4)\n"))
	}
}
