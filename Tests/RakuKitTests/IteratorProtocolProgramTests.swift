// The protocol of iterators for a class of the program: a class that does
// `Iterator` with nothing but `pull-one` is read by `Seq.new`, `for`,
// `.list`, `.elems` and the other readers; the methods the role gives it;
// `PredictiveIterator`; a class with a method `iterator`; and
// `IterationBuffer`, run as whole programs through the public API.
//
// Expected values come from running the language. The end marker is compared
// with `=:=` rather than named, because its type is called differently
// here.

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

/// A class that counts to `n` through `pull-one` and nothing else.
private let countingClass = #"class It does Iterator { has $.n = 3; has $!i = 0; method pull-one { $!i < $!n ?? ++$!i !! IterationEnd } }; "#

/// The same class with a global that counts the calls of `pull-one`.
private let callCountingClass = #"my $calls = 0; class It does Iterator { has $.n = 3; has $!i = 0; method pull-one { $calls++; $!i < $!n ?? ++$!i !! IterationEnd } }; "#

/// A class that does `PredictiveIterator` and counts the calls of `pull-one`.
private let predictiveClass = #"my $pulls = 0; class P does PredictiveIterator { has $!i = 0; method pull-one { $pulls++; $!i < 4 ?? ++$!i !! IterationEnd }; method count-only { 4 - $!i } }; "#

@Suite("Programs: an iterator of the program is read as a Seq")
struct ForeignIteratorReadProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(countingClass + "for Seq.new(It.new) { .say }", "1\n2\n3\n"),
		PrintedCase(countingClass + "say Seq.new(It.new).list", "(1 2 3)\n"),
		PrintedCase(countingClass + "say Seq.new(It.new).Array", "[1 2 3]\n"),
		PrintedCase(countingClass + "say Seq.new(It.new).elems", "3\n"),
		PrintedCase(countingClass + "my $it = It.new; say Seq.new($it).iterator =:= $it", "False\n"),
		PrintedCase(countingClass + "say It.new ~~ Iterator; say It.new ~~ Iterable", "True\nFalse\n"),
		PrintedCase(countingClass + "for It.new { .say }", "It.new(n => 3)\n"),
		PrintedCase(countingClass + "my @a = Seq.new(It.new); say @a", "[1 2 3]\n"),
		PrintedCase(
			countingClass + "say Seq.new(It.new).map(* * 2); say Seq.new(It.new).grep(* > 1); say Seq.new(It.new).join('-')",
			"(2 4 6)\n(2 3)\n1-2-3\n"),
		PrintedCase(countingClass + "my $s = Seq.new(It.new); say $s[1]; say $s.tail; say $s.elems", "2\n3\n3\n"),
		PrintedCase(
			#"my $calls = 0; class It does Iterator { has $!i = 0; method pull-one { $calls++; $!i < 2 ?? ++$!i !! IterationEnd } }; my $s = Seq.new(It.new); say $s.cache; say $s.cache; say $calls"#,
			"(1 2)\n(1 2)\n3\n"),
		PrintedCase(
			#"class It does Iterator { has $!i = 0; method pull-one { $!i < 2 ?? ++$!i !! IterationEnd } }; my $s = Seq.new(It.new); say $s.list; try $s.list; say $!.^name"#,
			"(1 2)\nX::Seq::Consumed\n"),
		PrintedCase(
			#"class It does Iterator { has $!i = 0; method pull-one { $!i++ < 1 ?? (1, 2).Slip !! IterationEnd } }; my $s = Seq.new(It.new); say $s.elems"#,
			"1\n"),
		PrintedCase(
			#"class It does Iterator { has $!i = 0; method pull-one { die "boom" if $!i++ > 0; 7 } }; my $s = Seq.new(It.new); try $s.eager; say $!.message"#,
			"boom\n"),
		PrintedCase(
			#"class It does Iterator { has $!i = 0; method pull-one { $!i < 2 ?? ++$!i !! IterationEnd }; method is-lazy { True } }; say Seq.new(It.new).is-lazy"#,
			"True\n"),
		PrintedCase(
			#"class It does Iterator { has $!i = 0; method pull-one { $!i < 2 ?? ++$!i !! IterationEnd } }; say Seq.new(It.new).is-lazy"#,
			"False\n"),
		PrintedCase(
			#"class It does Iterator { has $!i = 0; method pull-one { ++$!i } ; method is-lazy { True } }; say Seq.new(It.new)[^3]"#,
			"(1 2 3)\n"),
		PrintedCase(
			#"class It does Iterator { has $!i = 0; method pull-one { ++$!i } ; method is-lazy { True } }; for Seq.new(It.new) { .say; last if $_ == 3 }"#,
			"1\n2\n3\n"),
		// The iterator of a Seq that something has read is another one
		PrintedCase(countingClass + "my $s = Seq.new(It.new); say $s.iterator.pull-one", "1\n"),
		PrintedCase(
			countingClass + "my $s = Seq.new(It.new); $s.cache; my $i = $s.iterator; say $i.pull-one; say $i.pull-one; say $s.cache",
			"1\n2\n(1 2 3)\n"),
		PrintedCase(countingClass + "my $s = Seq.new(It.new); say $s.iterator.pull-one; try $s.iterator.pull-one; say $!.^name", "1\nX::Seq::Consumed\n"),
	]

	@Test("a class with pull-one is read by every reader of a Seq", arguments: ForeignIteratorReadProgramTests.cases)
	func foreignRead(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: the methods the role Iterator gives")
struct IteratorRoleMethodProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(countingClass + "my @t; my $it = It.new(n => 5); say $it.push-exactly(@t, 2); say @t", "2\n[1 2]\n"),
		PrintedCase(
			countingClass + "my @t; my $it = It.new(n => 5); say $it.push-exactly(@t, 9) =:= IterationEnd; say @t",
			"True\n[1 2 3 4 5]\n"),
		PrintedCase(
			countingClass + "my @t; my $it = It.new(n => 5); say $it.push-all(@t) =:= IterationEnd; say @t",
			"True\n[1 2 3 4 5]\n"),
		PrintedCase(countingClass + "my @t; my $it = It.new(n => 5); say $it.push-exactly(@t, 0); say @t.elems", "0\n0\n"),
		PrintedCase(countingClass + "my $it = It.new(n => 1); say $it.skip-one; say $it.skip-one", "1\n0\n"),
		PrintedCase(
			countingClass + "my $it = It.new(n => 5); say $it.skip-at-least(3); say $it.pull-one; say $it.skip-at-least(0); say $it.skip-at-least(-1)",
			"1\n4\n1\n1\n"),
		PrintedCase(
			countingClass + "my $it = It.new(n => 3); say $it.skip-at-least-pull-one(5) =:= IterationEnd; say It.new(n => 5).skip-at-least-pull-one(2)",
			"True\n3\n"),
		PrintedCase(callCountingClass + "my $it = It.new; say $it.sink-all =:= IterationEnd; say $calls", "True\n4\n"),
		PrintedCase(callCountingClass + "my @t; It.new(n => 5).push-exactly(@t, 9); say $calls", "6\n"),
		PrintedCase(countingClass + "say It.new.is-lazy; say It.new.is-deterministic; say It.new.is-monotonically-increasing", "False\nTrue\nFalse\n"),
		PrintedCase(
			#"class It does Iterator { has $.n = 3; has $!i = 0; method pull-one { $!i < $!n ?? ++$!i !! IterationEnd }; method is-lazy { True } }; my @t; say It.new.push-until-lazy(@t); say @t.elems"#,
			"True\n0\n"),
		// `push-at-least` answers the number pushed, or the end marker when
		// the iterator ran out before that number
		PrintedCase(countingClass + "my @t; my $it = It.new(n => 5); say $it.push-at-least(@t, 2); say @t; say $it.pull-one", "2\n[1 2]\n3\n"),
		PrintedCase(
			countingClass + "my @t; my $it = It.new(n => 5); my $r = $it.push-at-least(@t, 5); say $r =:= IterationEnd; say $r; say @t",
			"False\n5\n[1 2 3 4 5]\n"),
		PrintedCase(
			countingClass + "my @t; my $it = It.new(n => 5); say $it.push-at-least(@t, 9) =:= IterationEnd; say @t",
			"True\n[1 2 3 4 5]\n"),
		PrintedCase(
			countingClass + "my @t; my $it = It.new(n => 0); say $it.push-at-least(@t, 1) =:= IterationEnd; say @t.elems",
			"True\n0\n"),
		PrintedCase(countingClass + "my @t; my $it = It.new(n => 5); say $it.push-at-least(@t, 0); say @t.elems", "0\n0\n"),
	]

	@Test("the methods that stand on pull-one", arguments: IteratorRoleMethodProgramTests.cases)
	func roleMethods(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: PredictiveIterator")
struct UserPredictiveIteratorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(predictiveClass + "say Seq.new(P.new).Numeric; say Seq.new(P.new).Int; say Seq.new(P.new).Bool; say $pulls", "4\n4\nTrue\n0\n"),
		PrintedCase(predictiveClass + "say Seq.new(P.new).elems; say $pulls", "4\n0\n"),
		PrintedCase(predictiveClass + "say P.new.bool-only; say P.new ~~ Iterator; say P.new ~~ Iterable", "True\nTrue\nFalse\n"),
		PrintedCase(predictiveClass + "my @t; say P.new.push-until-lazy(@t) =:= IterationEnd; say @t", "True\n[1 2 3 4]\n"),
		PrintedCase(predictiveClass + "my $s = Seq.new(P.new); say $s.list; say $pulls", "(1 2 3 4)\n5\n"),
	]

	@Test("a predictive iterator tells its length without a pull", arguments: UserPredictiveIteratorProgramTests.cases)
	func predictive(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: a for loop over an object with a method iterator")
struct IteratorMethodLoopProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(countingClass + "class Foo { method iterator { It.new } }; for Foo.new { .say }", "1\n2\n3\n"),
	]

	@Test("the loop asks the object for its iterator", arguments: IteratorMethodLoopProgramTests.cases)
	func loopThroughMethod(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: Iterable as a role of a class of the program")
struct IterableRoleOfAClassProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(countingClass + "class Foo does Iterable { method iterator { It.new } }; for Foo.new { .say }", "1\n2\n3\n"),
		PrintedCase(countingClass + "class Foo does Iterable { method iterator { It.new } }; my $o = Foo.new; for $o { say .^name }", "Foo\n"),
		PrintedCase(
			countingClass + "class Foo does Iterable { method iterator { It.new } }; say Foo.new.list; say Foo.new.Seq",
			"(Foo.new)\n(1 2 3)\n"),
	]

	@Test("a class can do Iterable", arguments: IterableRoleOfAClassProgramTests.cases)
	func iterableRole(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: the iterators of built-in values")
struct BuiltInIteratorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1..3).iterator.pull-one; my $i = (1..3).iterator; $i.pull-one; say $i.pull-one"#, "1\n2\n"),
		PrintedCase(#"my $i = (1..3).iterator; $i.pull-one; say $i.pull-one; $i.pull-one; say $i.pull-one =:= IterationEnd"#, "2\nTrue\n"),
		PrintedCase(#"my $i = (1,2,3).iterator; say $i.skip-one; say $i.pull-one"#, "1\n2\n"),
		PrintedCase(#"my $i = (1..5).iterator; my @t; $i.push-exactly(@t, 2); say @t; $i.push-all(@t); say @t"#, "[1 2]\n[1 2 3 4 5]\n"),
		PrintedCase(#"say (1..5).iterator.is-lazy; say (1..*).iterator.is-lazy"#, "False\nTrue\n"),
		PrintedCase(#"my $i = (1,2,3).iterator; say $i =:= $i.iterator"#, "False\n"),
		PrintedCase(#"my $s = (1,2,3).Seq; my $i = $s.iterator; say $i.pull-one; try $s.iterator.pull-one; say $!.^name"#, "1\nX::Seq::Consumed\n"),
		PrintedCase(
			#"my @t; my $i = (1,2,3,4,5).iterator; my $r = $i.push-at-least(@t, 2); say $r =:= IterationEnd; say $r; say @t; say $i.pull-one"#,
			"False\n2\n[1 2]\n3\n"),
		PrintedCase(#"my @t; my $i = (1,2,3).iterator; say $i.push-at-least(@t, 9) =:= IterationEnd; say @t"#, "True\n[1 2 3]\n"),
		PrintedCase(#"my @t; my @a = 1,2,3; say @a.iterator.push-at-least(@t, 1); say @t"#, "1\n[1]\n"),
		PrintedCase(
			#"my @t; my $i = (1..5).iterator; my $r = $i.push-at-least(@t, 2); say $r =:= IterationEnd; say $r; say @t; say $i.pull-one"#,
			"False\n2\n[1 2]\n3\n"),
		PrintedCase(#"my @t; my $i = (1..3).iterator; say $i.push-at-least(@t, 9) =:= IterationEnd; say @t"#, "True\n[1 2 3]\n"),
		// An endless range may push more than was asked for
		PrintedCase(#"my @t; (1..*).iterator.push-at-least(@t, 3); say @t.elems >= 3; say @t[^3]"#, "True\n(1 2 3)\n"),
	]

	@Test("iterators of lists and ranges answer the protocol", arguments: BuiltInIteratorProgramTests.cases)
	func builtIn(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

/// Prints what an iterator says about its length: `can` for `count-only` and
/// `bool-only`, whether it is predictive, and the class of the error when
/// `count-only` is called.
private let describeIterator =
	#"sub d($i) { say $i.can('count-only').so, ' ', $i.can('bool-only').so, ' ', $i ~~ PredictiveIterator; try $i.count-only; say $! ?? $!.^name !! 'told' }; "#

@Suite("Programs: the iterators of sets, bags and mixes")
struct SetIteratorProgramTests {
	static let cases: [PrintedCase] = [
		// Only the values of a Set tell their length
		PrintedCase(
			#"my $i = set(1,2,3).values.iterator; say $i.can('count-only').so; say $i.can('bool-only').so; say $i ~~ PredictiveIterator; say $i.count-only; say $i.bool-only"#,
			"True\nTrue\nTrue\n3\nTrue\n"),
		PrintedCase(
			#"my $i = set(1,2,3).values.iterator; $i.pull-one; say $i.count-only; say $i.bool-only; $i.pull-one; $i.pull-one; say $i.count-only; say $i.bool-only"#,
			"2\nTrue\n0\nFalse\n"),
		PrintedCase(
			#"my $i = set().values.iterator; say $i.can('count-only').so; say $i.count-only; say $i.bool-only"#,
			"True\n0\nFalse\n"),
		PrintedCase(describeIterator + "d(set(1,2,3).keys.iterator)", "False False False\nX::Method::NotFound\n"),
		PrintedCase(
			describeIterator + "d(set(1,2,3).kv.iterator); d(set(1,2,3).pairs.iterator); d(set(1,2,3).iterator)",
			String(repeating: "False False False\nX::Method::NotFound\n", count: 3)),
		PrintedCase(
			describeIterator + "d(bag(1,1,2,3).values.iterator); d(bag(1,1,2,3).keys.iterator); d(bag(1,1,2,3).kv.iterator); d(bag(1,1,2,3).pairs.iterator); d(bag(1,1,2,3).iterator)",
			String(repeating: "False False False\nX::Method::NotFound\n", count: 5)),
		PrintedCase(
			describeIterator + "d(mix(1,1,2,3).values.iterator); d(mix(1,1,2,3).keys.iterator); d(mix(1,1,2,3).kv.iterator); d(mix(1,1,2,3).pairs.iterator); d(mix(1,1,2,3).iterator)",
			String(repeating: "False False False\nX::Method::NotFound\n", count: 5)),
		PrintedCase(
			#"my $i = bag(1,1,2,3).keys.iterator; $i.pull-one; try $i.bool-only; say $!.^name"#,
			"X::Method::NotFound\n"),
		PrintedCase(
			#"say set(1,2,3).values.elems; say bag(1,1,2,3).values.elems; say mix(1,1,2,3).keys.elems"#,
			"3\n3\n3\n"),
	]

	@Test("which iterators of sets tell their length", arguments: SetIteratorProgramTests.cases)
	func setIterators(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: IterationBuffer")
struct IterationBufferProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $b = IterationBuffer.new; $b.push(1); $b.push(2); say $b.elems; say $b.raku"#, "2\n(1, 2).IterationBuffer\n"),
		PrintedCase(#"my $b = IterationBuffer.new((1,2)); say $b.elems"#, "2\n"),
		PrintedCase(#"my $b = IterationBuffer.new; my $x = 1; $b.push($x); $x = 2; say $b.AT-POS(0)"#, "2\n"),
		PrintedCase(#"my $b = IterationBuffer.new; $b.push(1); say $b.AT-POS(5).WHAT.^name; say $b.AT-POS(5).defined"#, "Mu\nFalse\n"),
		PrintedCase(#"say IterationBuffer.gist; say IterationBuffer.elems"#, "(IterationBuffer)\n1\n"),
		PrintedCase(
			#"my $b = IterationBuffer.new; say $b.push(7); my $c = IterationBuffer.new; $c.push(1); $c.push(2); say $b.append($c).elems; say $b.elems"#,
			"7\n3\n3\n"),
		PrintedCase(#"my $b = IterationBuffer.new; $b.push(1); $b.push(2); say $b.clear.WHAT.^name; say $b.elems"#, "Nil\n0\n"),
		PrintedCase(#"my $b = IterationBuffer.new((1,2)); say $b.Seq; say $b.List; say $b.Slip"#, "(1 2)\n(1 2)\n(1 2)\n"),
		PrintedCase(#"my $b = IterationBuffer.new((1,2)); my $n = 0; $n++ for $b; say $n"#, "1\n"),
		PrintedCase(#"my $b = IterationBuffer.new((1,2)); my $n = 0; $n++ for $b.list; say $n"#, "1\n"),
	]

	@Test("the buffer behaves as the language's", arguments: IterationBufferProgramTests.cases)
	func buffer(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}
