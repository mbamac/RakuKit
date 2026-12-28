// `tail` of a sequence: iterators with and without a count, empty, lazy and
// consumed sequences, lists and arrays, and subclasses with their own `tail`.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: tail of a sequence")
struct SeqTailProgramTests {
	static let tailCases: [PrintedCase] = [
		// An iterator that cannot predict.
		PrintedCase(#"say (1..5).map(* + 1).tail; say (1..5).map(* + 1).tail(2).raku; say (1..5).grep(* > 9).tail.raku; say (1..5).grep(* > 9).tail(2).raku"#, "6\n(5, 6).Seq\nNil\n().Seq\n"),
		PrintedCase(#"class I does Iterator { has $.i = 0; method pull-one { $!i < 4 ?? ++$!i !! IterationEnd } }; say Seq.new(I.new).tail, " ", Seq.new(I.new).tail(2).raku"#, "4 (3, 4).Seq\n"),
		PrintedCase(#"class I does Iterator { has $.i = 0; method pull-one { $!i < 3 ?? ++$!i !! IterationEnd }; method count-only { 3 - $!i } }; say Seq.new(I.new).tail, " ", Seq.new(I.new).tail(2).raku, " ", Seq.new(I.new).tail(9).raku, " ", Seq.new(I.new).tail(0).raku"#, "3 (2, 3).Seq (1, 2, 3).Seq ().Seq\n"),
		PrintedCase(#"class I does PredictiveIterator { has $.i = 0; method pull-one { $!i < 3 ?? ++$!i !! IterationEnd }; method count-only { 3 - $!i } }; say Seq.new(I.new).tail, " ", Seq.new(I.new).tail(2).raku, " ", Seq.new(I.new).tail(*-1).raku"#, "3 (2, 3).Seq (2, 3).Seq\n"),
		PrintedCase(#"class I does PredictiveIterator { method pull-one { IterationEnd }; method count-only { 0 } }; say Seq.new(I.new).tail.raku, " ", Seq.new(I.new).tail(2).raku"#, "Nil ().Seq\n"),
		PrintedCase(#"say ().Seq.tail.raku, " ", ().Seq.tail(2).raku; say Seq.new(().iterator).tail.raku"#, "Nil ().Seq\nNil\n"),
		PrintedCase(#"say (1, 2, 3).Seq.tail, " ", (1, 2, 3).Seq.tail(2).raku, " ", (1, 2, 3).Seq.tail(0).raku, " ", (1, 2, 3).Seq.tail(*).raku, " ", (1, 2, 3).Seq.tail(Inf).raku"#, "3 (2, 3).Seq ().Seq (1, 2, 3).Seq (1, 2, 3).Seq\n"),
		PrintedCase(#"my $s = (1, 2, 3).map(* + 0); $s.cache; say $s.tail, " ", $s.tail(2).raku, " ", $s.elems"#, "3 (2, 3).Seq 3\n"),
		PrintedCase(#"say (1, 2, 3).tail, " ", (1, 2, 3).tail(2).raku, " ", ().tail.raku, " ", ().tail(2).raku"#, "3 (2, 3).Seq Nil ().Seq\n"),
		PrintedCase(#"my @a = 1, 2, 3; say @a.tail, " ", @a.tail(2).raku, " ", @a.tail(*-1).raku; my @e; say @e.tail.raku, " ", @e.tail(2).raku"#, "3 (2, 3).Seq (2, 3).Seq\nNil ().Seq\n"),
	]

	@Test("the last elements", arguments: SeqTailProgramTests.tailCases)
	func tail(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let sequenceSubclassCases: [PrintedCase] = [
		PrintedCase(#"class S is Seq { method tail(|) { "own" } }; say S.new((1, 2).iterator).tail"#, "own\n"),
		PrintedCase(#"class S is Seq { multi method tail() { "own " ~ callsame } }; say S.new((1, 2).iterator).tail"#, "own 2\n"),
		PrintedCase(#"class S is Seq { }; say S.new((1, 2, 3).iterator).tail, " ", S.new((1, 2, 3).iterator).tail(2).raku"#, "3 (2, 3).Seq\n"),
	]

	@Test("a subclass of a sequence", arguments: SeqTailProgramTests.sequenceSubclassCases)
	func sequenceSubclass(_ testCase: PrintedCase) {
		withKnownIssue("a class that inherits from Seq has no instances yet") {
			try expectListProgram(testCase)
		}
	}

	static let subclassCases: [PrintedCase] = [
		PrintedCase(#"class L is List { method tail(|) { "own list" } }; say L.new(1, 2).tail"#, "own list\n"),
		PrintedCase(#"class A is Array { method tail(|) { "own array" } }; my @a is A = 1, 2; say @a.tail, " ", @a.tail(2)"#, "own array own array\n"),
	]

	@Test("a subclass keeps its own tail", arguments: SeqTailProgramTests.subclassCases)
	func subclass(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say (1..*).map(* + 1).tail"#, "X::Cannot::Lazy", "Cannot tail a lazy list"),
		RaisedCase(#"say (1..*).map(* + 1).tail(2)"#, "X::Cannot::Lazy", "Cannot tail a lazy list"),
		RaisedCase(#"say (1..*).tail"#, "X::Cannot::Lazy", "Cannot tail a lazy list"),
		RaisedCase(#"my $s = (1, 2, 3).map(* + 0); $s.tail; $s.tail"#, "X::Seq::Consumed", nil),
		RaisedCase(#"my $s = (1, 2, 3).map(* + 0); $s.eager; $s.tail"#, "X::Seq::Consumed", nil),
	]

	@Test("a lazy or consumed sequence", arguments: SeqTailProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
