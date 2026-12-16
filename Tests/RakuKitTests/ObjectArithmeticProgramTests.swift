// Arithmetic on the objects of the library (`Instant`, `Duration`) and the
// hook a class can use to take the operators of its objects, and the type
// objects of sets that come to life on a subscript (`my SetHash $s;
// $s<a> = 1`) with what such an assignment is worth.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit. The hook of a class of the program is the exception: it
// is an extension of the language, so that case states what the hook is
// specified to do.

import RakuKit
import Testing

@Suite("Programs: arithmetic on instants and durations")
struct InstantArithmeticProgramTests {
	static let setUp = "my $i = Instant.from-posix(1000); my $j = Instant.from-posix(1500); my $d = Duration.new(5); "

	static let cases: [PrintedCase] = [
		PrintedCase(setUp + "say ($i + 5).raku", "Instant.from-posix(1005.0)\n"),
		PrintedCase(setUp + "say (5 + $i).raku", "Instant.from-posix(1005.0)\n"),
		// A fraction of a second is cut to nanoseconds.
		PrintedCase(setUp + "say ($i + 1/3).raku", "Instant.from-posix(1000.333333333)\n"),
		PrintedCase(setUp + "say ($i + \"3\").raku", "Instant.from-posix(1003.0)\n"),
		PrintedCase(setUp + "say ($j - $i).raku", "Duration.new(500.0)\n"),
		PrintedCase(setUp + "try $i + $j; say $!.message.lines[0]", "Adding two Instant values has no meaning.\n"),
		PrintedCase(setUp + "say ($i - $d).raku; say ($d + $i).raku; say ($i + $d).raku", "Instant.from-posix(995.0)\nInstant.from-posix(1005.0)\nInstant.from-posix(1005.0)\n"),
		PrintedCase(setUp + "say ($d - $i).raku", "Duration.new(-1005.0)\n"),
		PrintedCase(setUp + "say ($d + 2).raku; say (2 + $d).raku; say ($d - 2).raku; say ($d + 1.5e0).raku; say ($d + $d).raku; say ($d - $d).raku", "Duration.new(7.0)\nDuration.new(7.0)\nDuration.new(3.0)\nDuration.new(6.5)\nDuration.new(10.0)\nDuration.new(0.0)\n"),
		// What has no meaning as a time is a plain number of seconds.
		PrintedCase(setUp + "say (2 - $d).raku", "-3e0\n"),
		PrintedCase(setUp + "say (5 - $i).raku", "-1005e0\n"),
		PrintedCase(setUp + "say ($d % 3).raku; say (7 % $d).raku; say ($d * 2).raku; say (-$d).raku", "Duration.new(2.0)\n2e0\n10e0\nDuration.new(-5.0)\n"),
		PrintedCase(setUp + "say (-$i).raku", "-1010e0\n"),
		PrintedCase(setUp + "say ([+] $i, $d, $d).raku", "Instant.from-posix(1010.0)\n"),
		PrintedCase(setUp + "my $x = $i; $x += 2; say $x.raku", "Instant.from-posix(1002.0)\n"),
		PrintedCase(setUp + "say &infix:<+>($i, $d).raku", "Instant.from-posix(1005.0)\n"),
		PrintedCase("say (Instant.from-posix(1000) + 5).WHAT; say (Instant.from-posix(1000) - Instant.from-posix(5)).WHAT; say (Duration.new(1) + 1).WHAT", "(Instant)\n(Duration)\n(Duration)\n"),
		// The numbers and strings that are not objects of the library are untouched.
		PrintedCase("say \"5\" + 3; say 1/3 + 1/3; say 2**70 + 1; say (any(1,2) + Instant.from-posix(1)).WHAT", "8\n0.666667\n1180591620717411303425\n(Junction)\n"),
	]

	@Test("the operators that mean something for a time give an instant or a duration, the others a number", arguments: InstantArithmeticProgramTests.cases)
	func arithmetic(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let comparisonCases: [PrintedCase] = [
		PrintedCase("my $t = now; my $u = now; say ($t <= $u); say ($t == $t); say ($t < $t)", "True\nTrue\nFalse\n"),
		PrintedCase("my $t = now; say $t ~~ Instant; say (now - $t) ~~ Duration; say Duration ~~ Real; say Instant ~~ Cool", "True\nTrue\nTrue\nTrue\n"),
		PrintedCase("say (now.Rat - now.Rat) < 1; say (now - now).WHAT", "True\n(Duration)\n"),
	]

	@Test("instants compare as numbers, and the difference of two times is a duration", arguments: InstantArithmeticProgramTests.comparisonCases)
	func comparisons(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let valueCases: [PrintedCase] = [
		PrintedCase("say Instant.from-posix(915148800, True).raku; say Instant.from-posix(915148800).raku; say Instant.from-posix(1000).Str", "Instant.from-posix(915148800.0,True)\nInstant.from-posix(915148800.0)\nInstant:1010\n"),
		PrintedCase("try Instant.new(1); say $!.^name; say $!.message", "X::Cannot::New\nCannot make a Instant object using .new\n"),
		PrintedCase("say Duration.new(5).raku; say Duration.new(5).Str; say Duration.new(5).Int; say Duration.new(2.5).Rat", "Duration.new(5.0)\n5\n5\n2.5\n"),
		PrintedCase("say Instant.from-posix(1000).to-posix.raku; say Instant.from-posix(1000).to-posix[1]", "(1000.0, Bool::False)\nFalse\n"),
	]

	@Test("an instant is made from a posix time, spelled in two ways, and cannot be made by new", arguments: InstantArithmeticProgramTests.valueCases)
	func values(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("the clock of now has a fraction of a second")
	func nowHasFraction() throws {
		let host = try CollectedInterpreter()
		// Eight readings at the nanosecond clock all landing on a whole second
		// would be a clock that counts whole seconds.
		let value = try host.evaluate("""
			my $whole = 0;
			for 1..8 { my $t = now.to-posix[0]; $whole++ if $t == $t.Int }
			$whole < 8
			""")
		#expect(value.bool == true)
	}
}

@Suite("Programs: the hook that gives a class the operators of its objects")
struct ObjectArithmeticHookProgramTests {
	static let cases: [PrintedCase] = [
		// A method of the reserved name takes the operators of its objects:
		// the operator as a string, the other operand, whether the object was
		// the right operand; Nil means: compute with the numbers.
		PrintedCase(
			"class V { has $.n; method ARITHMETIC($op, Mu \\o, $rev) { $op eq '+' ?? V.new(n => $.n + o) !! Nil } }; say (V.new(n => 1) + 2).n; say (V.new(n => 1) + 2).WHAT",
			"3\n(V)\n"),
		PrintedCase(
			"class V { has $.n; method Numeric { $.n }; method ARITHMETIC($op, Mu \\o, $rev) { $op eq '+' ?? V.new(n => $.n + o) !! Nil } }; say V.new(n => 7) - 2",
			"5\n"),
		PrintedCase(
			"class V { has $.n; method ARITHMETIC($op, Mu \\o, $rev) { \"$op|$rev\" } }; say V.new(n => 1) * 3; say 3 * V.new(n => 1)",
			"*|False\n*|True\n"),
		PrintedCase(
			"class V { has $.n; method ARITHMETIC($op, Mu \\o, $rev) { $op eq 'neg' ?? 'negated' !! Nil } }; say -V.new(n => 1)",
			"negated\n"),
		PrintedCase(
			"class V { has $.n; method ARITHMETIC($op, Mu \\o, $rev) { 'left' } }; class W { has $.n; method ARITHMETIC($op, Mu \\o, $rev) { 'right' } }; say V.new + W.new",
			"left\n"),
	]

	@Test("a method named ARITHMETIC takes the operators + - * % and the negation", arguments: ObjectArithmeticHookProgramTests.cases)
	func hook(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("a program that never declares the method pays nothing: numbers, big integers and strings are computed as before")
	func untouched() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("""
			my $sum = 0;
			for 1..100 { $sum += $_ * 2 - 1 }
			"$sum " ~ (2**70 + 1) ~ " " ~ ('4' + '5')
			""")
		#expect(value.string == "10000 1180591620717411303425 9")
	}
}

@Suite("Programs: a type object of a set that comes to life on a subscript")
struct QuantHashAutovivificationProgramTests {
	static let mutableCases: [PrintedCase] = [
		PrintedCase("my SetHash $s; $s<a> = 1; say $s.raku", "SetHash.new(\"a\")\n"),
		PrintedCase("my SetHash $s; my $r = $s<a>; say $r; say $s.raku", "False\nSetHash.new()\n"),
		PrintedCase("my SetHash $s; my $r = $s<a>:exists; say $r; say $s.WHAT", "False\n(SetHash)\n"),
		PrintedCase("my SetHash $s; $s<a b> = True, True; say $s.keys.sort", "(a b)\n"),
		PrintedCase("my SetHash $s; $s{'k'}++; say $s.raku", "SetHash.new(\"k\")\n"),
		PrintedCase("my BagHash $b; $b<a>++; say $b.raku", "(\"a\"=>1).BagHash\n"),
		PrintedCase("my BagHash $b; $b<a> += 3; say $b.raku", "(\"a\"=>3).BagHash\n"),
		PrintedCase("my MixHash $m; $m<a> = 1.5; say $m.raku", "(\"a\"=>1.5).MixHash\n"),
		PrintedCase("my SetHash[Str] $s; $s<a> = 1; say $s.raku", "SetHash[Str].new(\"a\")\n"),
		PrintedCase("my class MySH is SetHash {}; my MySH $s; $s<a> = 1; say $s.WHAT; say $s.keys", "(MySH)\n(a)\n"),
		PrintedCase("my $s = SetHash; $s<a> = 1; say $s.raku", "SetHash.new(\"a\")\n"),
		PrintedCase("my class A { has SetHash $.s is rw }; my $a = A.new; $a.s<x> = 1; say $a.s.raku", "SetHash.new(\"x\")\n"),
		PrintedCase("my SetHash @a; @a[0]<x> = 1; say @a[0].raku", "SetHash.new(\"x\")\n"),
		PrintedCase("my $x = SetHash; say $x<a>:exists; say $x.WHAT", "False\n(SetHash)\n"),
		PrintedCase("my SetHash $s; try $s<a>:delete; say so $s", "False\n"),
	]

	@Test("a type object of a set that can be changed becomes an empty one when it is subscripted", arguments: QuantHashAutovivificationProgramTests.mutableCases)
	func mutable(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let immutableCases: [PrintedCase] = [
		PrintedCase("my Set $s; try $s<a> = 2; say $!.^name; say $!.message", "X::Assignment::RO\nCannot modify an immutable 'Set' type object\n"),
		PrintedCase("my Bag $s; try $s<a> = 2; say $!.^name", "X::Assignment::RO\n"),
		PrintedCase("my Mix $s; try $s<a> = 2; say $!.^name", "X::Assignment::RO\n"),
		// Reading is a use of the subscript too.
		PrintedCase("my Set $s; try my $x = $s<a>; say $!.^name; say $!.message", "X::Assignment::RO\nCannot modify an immutable 'Set' type object\n"),
	]

	@Test("a type object of a set that cannot be changed refuses the subscript", arguments: QuantHashAutovivificationProgramTests.immutableCases)
	func immutable(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let valueCases: [PrintedCase] = [
		// What an assignment through a subscript is worth is what the
		// element reads as afterwards.
		PrintedCase("my SetHash $s; say ($s<as> = 2)", "True\n"),
		PrintedCase("my BagHash $b; say ($b<as> = 2)", "2\n"),
		PrintedCase("my BagHash $b; say --$b<x>", "0\n"),
		PrintedCase("my BagHash $b; $b<y> = 2; say --$b<y>", "1\n"),
		PrintedCase("my MixHash $m; say --$m<x>", "-1\n"),
		PrintedCase("my SetHash $s; say ++$s<x>", "True\n"),
		PrintedCase("class C { method AT-KEY($k) { 1 }; method ASSIGN-KEY($k, $v) { $v * 2 } }; my $c = C.new; say ($c<a> = 5)", "10\n"),
	]

	@Test("an assignment through a subscript is worth what ASSIGN-KEY gave back", arguments: QuantHashAutovivificationProgramTests.valueCases)
	func values(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let unchangedCases: [PrintedCase] = [
		PrintedCase("my $h; $h<a> = 1; say $h.raku", "${:a(1)}\n"),
		PrintedCase("class F { method AT-KEY($k) { \"k$k\" } }; my F $f; say $f<a>", "ka\n"),
	]

	@Test("a plain variable and a class of the program are not touched by the change", arguments: QuantHashAutovivificationProgramTests.unchangedCases)
	func unchanged(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
