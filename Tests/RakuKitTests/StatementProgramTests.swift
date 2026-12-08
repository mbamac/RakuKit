// Statements that steer the flow, run as whole programs through the public
// API: `proceed` and `succeed` in `given`/`when`, the `when` modifier, `once`,
// `quietly`, `loop` in every form, `repeat`, `for` with several parameters
// and with `<->`, the value of a loop used as an expression, `with`/`without`,
// `redo` over a lazy source, an array that grows in a loop, the `sink` method
// of an object and the `.return` method. Expected output comes from running
// the language (both front-ends gave the same); the programs are in
// `t/agents/test-writer/e15/cases.txt`, `cases2.txt` and `cases3.txt`, which
// the driver `run-cases.pl` there runs.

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

// MARK: given, when, proceed and succeed

@Suite("Programs: proceed and succeed")
struct ProceedAndSucceedProgramTests {
	static let cases: [PrintedCase] = [
		// proceed goes on with the statements after the when block.
		PrintedCase("given 5 { when 5 { say 'a'; proceed; say 'no' }; when Int { say 'b' } }", "a\nb\n"),
		PrintedCase("given 1 { when 1 { proceed }; default { say 'default' } }", "default\n"),
		PrintedCase(
			"given 1 { when Int { say 'i'; proceed }; when 1 { say 'one'; proceed }; default { say 'd' } }", "i\none\nd\n"),
		PrintedCase("for 1, 2 { when 1 { say 'one'; proceed }; say \"t$_\" }", "one\nt1\nt2\n"),
		// succeed leaves the whole given block.
		PrintedCase("given 5 { when 5 { say 'a'; succeed; say 'no' }; when Int { say 'b' }; say 'after' }", "a\n"),
		PrintedCase("say 'end'; given 5 { when 5 { say 'a'; succeed }; say 'not' }; say 'end'", "end\na\nend\n"),
		PrintedCase("for 1, 2, 3 { when 2 { say 'two'; succeed }; say \"t$_\" }", "t1\ntwo\nt3\n"),
		// succeed gives the value of the block.
		PrintedCase("my $r = do given 5 { when 5 { succeed 'v' } }; say $r", "v\n"),
		PrintedCase("sub f { given 5 { when 5 { succeed 'z' } } }; say f()", "z\n"),
		// Both work from a routine called in the block.
		PrintedCase("sub p { proceed }; given 1 { when 1 { say 'a'; p(); say 'no' }; default { say 'd' } }", "a\nd\n"),
		PrintedCase("sub s { succeed 7 }; my $r = do given 1 { when 1 { s(); say 'no' } }; say $r", "7\n"),
	]

	@Test("proceed tries the next statements, succeed ends the block with a value", arguments: ProceedAndSucceedProgramTests.cases)
	func steering(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let outsideCases: [PrintedCase] = [
		PrintedCase(
			"try { succeed 1; CATCH { default { say .^name; say .message } } }",
			"X::ControlFlow\nsucceed without when clause\n"),
		PrintedCase(
			"try { proceed; CATCH { default { say .^name; say .message } } }",
			"X::ControlFlow\nproceed without when clause\n"),
	]

	@Test("proceed and succeed outside a when block are an error", arguments: ProceedAndSucceedProgramTests.outsideCases)
	func outside(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	@Test("an uncaught succeed ends the program with X::ControlFlow")
	func uncaughtSucceed() throws {
		let host = try CollectedInterpreter()
		let result = host.run("succeed 1")
		#expect(result.error?.typeName == "X::ControlFlow")
		#expect(result.error?.message == "succeed without when clause")
	}
}

@Suite("Programs: the when modifier")
struct WhenModifierProgramTests {
	static let cases: [PrintedCase] = [
		// The modifier does not leave the block.
		PrintedCase("my $t = 0; given 1 { $t++ when 1; $t++ }; say $t", "2\n"),
		PrintedCase("my $t = 0; given 1 { $t++ when 2; $t++ }; say $t", "1\n"),
		PrintedCase("for 1, 2, 3 { say \"two\" when 2; say \"x$_\" }", "x1\ntwo\nx2\nx3\n"),
		PrintedCase("for 1, 2, 3 { say \"int $_\" when Int; say \"no\" }", "int 1\nno\nint 2\nno\nint 3\nno\n"),
		PrintedCase("my $t = 0; given 3 { $t += 10 when 3; $t += 1 when Int; $t += 100 }; say $t", "111\n"),
	]

	@Test("a statement with a when modifier runs when the topic matches and the block goes on", arguments: WhenModifierProgramTests.cases)
	func modifier(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: once and quietly

@Suite("Programs: once")
struct OnceProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("sub f { once { say 'o' }; say 'x' }; f(); f()", "o\nx\nx\n"),
		PrintedCase("for ^3 { once { say 'first' }; say $_ }", "first\n0\n1\n2\n"),
		PrintedCase("for ^3 { once say 'first'; say $_ }", "first\n0\n1\n2\n"),
		// Once for every clone of the closure.
		PrintedCase(
			"my $n = 0; my $mk = -> { -> { once { $n++ }; 1 } }; my $a = $mk(); my $b = $mk(); $a(); $a(); $b(); say $n",
			"2\n"),
		PrintedCase(
			"my $n = 0; my $mk = -> { -> { once { $n++ }; 1 } }; my $a = $mk(); $a(); $a(); $a(); say $n", "1\n"),
		PrintedCase(
			#"my @subs = (1, 2).map: -> $k { -> { once { say "once $k" }; $k } }; say @subs[0](); say @subs[0](); say @subs[1]()"#,
			"once 1\n1\n1\nonce 2\n2\n"),
		// The value of the first run is the value every time.
		PrintedCase("my $i = 0; sub f { once $i++ }; say f(); say f(); say f(); say $i", "0\n0\n0\n1\n"),
		PrintedCase("sub f { my $x = once { 42 }; $x }; say f(); say f()", "42\n42\n"),
		PrintedCase("my $c = 0; sub f { once { $c++; 'v' } }; say f(); say f(); say $c", "v\nv\n1\n"),
		// What once gives is a value, not a container.
		PrintedCase(
			#"try { my \z := once 42; z = 100; CATCH { default { say .^name } } }; say 'done'"#,
			"X::Assignment::RO\ndone\n"),
	]

	@Test("once runs its body the first time and gives the same value afterwards", arguments: OnceProgramTests.cases)
	func once(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: quietly")
struct QuietlyProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("quietly { warn 'w'; say 'after' }", "after\n"),
		PrintedCase("quietly warn 'w'; say 'next'", "next\n"),
		PrintedCase("quietly { say 'a'; warn 'q'; say 'b' }", "a\nb\n"),
		PrintedCase("sub w { warn 'inner'; 5 }; say (quietly w())", "5\n"),
		PrintedCase("sub w { warn 'inner'; 5 }; my $v = quietly { w() }; say $v", "5\n"),
		// Only warnings are silenced; an exception goes on.
		PrintedCase("try { quietly { die 'x' }; CATCH { default { say .message } } }", "x\n"),
	]

	@Test("quietly lets the code go on after a warning that nobody sees", arguments: QuietlyProgramTests.cases)
	func quietly(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	@Test("a quiet warning writes nothing to the error output, and a warning after the block does")
	func errorOutput() throws {
		let silent = try CollectedInterpreter()
		_ = silent.run("quietly { warn 'a' }; say 'end'")
		#expect(silent.errors.text.isEmpty, "\(silent.errors.text.debugDescription)")
		let loud = try CollectedInterpreter()
		let result = loud.run("quietly { warn 'a' }; warn 'b'; say 'end'")
		#expect(result.printed == "end\n")
		#expect(loud.errors.text.hasPrefix("b\n"), "\(loud.errors.text.debugDescription)")
		#expect(!loud.errors.text.contains("a\n"), "\(loud.errors.text.debugDescription)")
	}
}

// MARK: loop

@Suite("Programs: loop")
struct LoopProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my $i = 0; loop { $i++; last if $i > 2 }; say $i", "3\n"),
		PrintedCase("my $s = ''; loop (my $i = 0; $i < 3; $i++) { $s ~= $i }; say $s; say $i", "012\n3\n"),
		PrintedCase("my $s = ''; loop (my $i = 0; $i < 5; $i++) { next if $i == 1; $s ~= $i }; say $s", "0234\n"),
		PrintedCase("my $s = ''; loop (my $i = 0; $i < 4; $i++) { next if $i % 2; $s ~= $i }; say $s", "02\n"),
		PrintedCase("my $i; loop ($i = 0; ; $i++) { last if $i == 3 }; say $i", "3\n"),
		// Every part may be left out.
		PrintedCase("my $i = 0; loop (; $i < 3;) { $i++ }; say $i", "3\n"),
		PrintedCase("my $i = 0; loop (; $i < 3; $i++) { }; say $i", "3\n"),
		PrintedCase("my $i; loop ($i = 0; $i < 2; ) { $i++ }; say $i", "2\n"),
		PrintedCase("my $i = 0; loop (;;) { $i++; last if $i == 4 }; say $i", "4\n"),
		// next runs the step before the test; redo runs the body again without it.
		PrintedCase(#"my $c = 0; my $i; loop ($i = 0; $i < 3; $c++, $i++) { next }; say "$i $c""#, "3 3\n"),
		PrintedCase(
			#"my $n = 0; my $r = 0; loop (my $i = 0; $i < 2; $i++) { $n++; redo if $n == 1; $r++ }; say "$n $r""#, "3 2\n"),
		// Labels.
		PrintedCase(
			#"my $s = ''; OUT: loop (my $i = 0; $i < 3; $i++) { loop (my $j = 0; $j < 3; $j++) { next OUT if $j == 1; $s ~= "$i$j," } }; say $s"#,
			"00,10,20,\n"),
		PrintedCase(
			#"my $s = ''; OUT: loop (my $i = 0; $i < 3; $i++) { loop (my $j = 0; $j < 3; $j++) { last OUT if $i == 1; $s ~= "$i$j," } }; say $s"#,
			"00,01,02,\n"),
		PrintedCase(
			"my $c = 0; OUT: loop (my $i = 0; $i < 2; $i++) { loop (my $j = 0; $j < 2; $j++) { next OUT }; $c++ }; say $c",
			"0\n"),
		PrintedCase("my $i = 0; { loop { $i++; last } }; say $i", "1\n"),
	]

	@Test("loop runs its body while the test holds, with next, last and redo", arguments: LoopProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let valueCases: [PrintedCase] = [
		PrintedCase("say (loop (my $i = 0; $i < 3; $i++) { $i * 2 }).raku", "(0, 2, 4).Seq\n"),
		PrintedCase("say (loop (my $i = 0; $i < 3; $i++) { next if $i == 1; $i }).raku", "(0, 2).Seq\n"),
		PrintedCase("say (loop (my $i = 0; $i < 3; $i++) { $i }).WHAT.raku", "Seq\n"),
		PrintedCase("my @a = (loop (my $i = 0; $i < 3; $i++) { $i }); say @a", "[0 1 2]\n"),
		PrintedCase("my @a = do loop (my $i = 0; $i < 3; $i++) { $i + 1 }; say @a", "[1 2 3]\n"),
		// As the last statement of a routine a loop gives Nil.
		PrintedCase("sub f { my $i = 0; loop { $i++; last if $i > 2 } }; say f().raku", "Nil\n"),
		PrintedCase("sub f { loop (my $i = 0; $i < 2; $i++) { } }; say f().raku", "Nil\n"),
	]

	@Test("a loop is a Seq of the values of its turns where its value is read, and Nil elsewhere", arguments: LoopProgramTests.valueCases)
	func values(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: repeat

@Suite("Programs: repeat")
struct RepeatProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my $i = 5; repeat { say 'body'; $i++ } while $i < 3", "body\n"),
		PrintedCase("my $i = 9; repeat { print \"b$i\" } until $i > 2; say ''", "b9\n"),
		PrintedCase("my $i = 0; repeat { $i++ } until $i >= 3; say $i", "3\n"),
		PrintedCase("my $i = 0; repeat until $i >= 3 { $i++ }; say $i", "3\n"),
		// next goes to the test, last leaves, redo runs the body again.
		PrintedCase("my $i = 0; repeat { $i++; next if $i == 2; print $i } while $i < 4; say ''", "134\n"),
		PrintedCase("my $i = 0; repeat { $i++; last if $i == 2; print $i } while $i < 4; say ''", "1\n"),
		PrintedCase("my $i = 0; repeat { $i++; redo if $i == 1; print $i } while $i < 3; say ''", "23\n"),
		// A routine ending with a loop gives Nil.
		PrintedCase("sub f { my $i = 0; repeat { $i++ } while $i < 2 }; say f().raku", "Nil\n"),
		PrintedCase("sub f { my $i = 0; until $i > 2 { $i++ } }; say f().raku", "Nil\n"),
		PrintedCase("sub f { my $i = 0; while $i < 2 { $i++ } }; say f().raku", "Nil\n"),
		PrintedCase("sub f { for 1, 2 { $_ } }; say f().raku", "Nil\n"),
	]

	@Test("a repeat loop runs its body before it tests", arguments: RepeatProgramTests.cases)
	func repeating(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: for

@Suite("Programs: for with several parameters")
struct ForParametersProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"for 1..6 -> $a, $b { print "$a$b," }; say ''"#, "12,34,56,\n"),
		PrintedCase(#"for 1..7 -> $a, $b? { print "$a/{$b // 'x'}," }; say ''"#, "1/2,3/4,5/6,7/x,\n"),
		PrintedCase(
			#"my @a = 1, 2, 3; for @a -> $x, $y? { print "$x" ~ ($y // '-') ~ ',' }; say ''"#, "12,3-,\n"),
		PrintedCase(#"my $s = ''; for 1, 2 -> $x { for 3, 4 -> $y { $s ~= "$x$y," } }; say $s"#, "13,14,23,24,\n"),
		PrintedCase(#"my $s = ''; OUT: for 1, 2 { for 3, 4 { next OUT if $_ == 4; $s ~= "$_," } }; say $s"#, "3,3,\n"),
		PrintedCase("sub f { for 1, 2 { return $_ } }; say f()", "1\n"),
		PrintedCase("my @a = 1, 2, 3; sub f { for @a { return $_ * 10 if $_ == 2 }; 0 }; say f()", "20\n"),
	]

	@Test("an arrow with several parameters takes that many elements for each turn", arguments: ForParametersProgramTests.cases)
	func parameters(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	@Test("too few elements for the required parameters of the last turn is an error after the turns before")
	func tooFewElements() throws {
		let host = try CollectedInterpreter()
		let result = host.run(#"try { for 1, 2, 3 -> $a, $b { say "$a $b" }; CATCH { default { say .^name } } }"#)
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed == "1 2\nX::AdHoc\n")
	}
}

@Suite("Programs: the arrow that writes")
struct ReadWriteArrowProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my @a = 1, 2, 3; for @a <-> $x { $x *= 2 }; say @a", "[2 4 6]\n"),
		PrintedCase("my @a = 1, 2, 3, 4; for @a <-> $x, $y { $x += $y }; say @a", "[3 2 7 4]\n"),
		PrintedCase("my @a = 1, 2, 3; for @a -> $x is rw { $x++ }; say @a", "[2 3 4]\n"),
		PrintedCase("my @a = 1, 2, 3; for @a -> $x is copy { $x++ }; say @a", "[1 2 3]\n"),
		PrintedCase(
			"try { my @a = 1, 2; for @a <-> $x { $x = 5 }; say @a; CATCH { default { say .^name } } }", "[5 5]\n"),
		// A plain arrow gives read-only parameters.
		PrintedCase(
			"try { my @a = 1, 2; for @a -> $x { $x = 5 }; CATCH { default { say .^name } } }", "X::AdHoc\n"),
	]

	@Test("<-> lets the block write to the elements it is given, -> does not", arguments: ReadWriteArrowProgramTests.cases)
	func writing(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: redo and growing arrays in for")
struct ForRedoAndGrowthProgramTests {
	static let cases: [PrintedCase] = [
		// redo takes the same element again, also from a source that gives each only once.
		PrintedCase("my $s = ''; for 1..3 { $s ~= $_; redo if $s eq '1' }; say $s", "1123\n"),
		PrintedCase("my $s = ''; for 1..3 -> $x { $s ~= $x; redo if $s eq '1' }; say $s", "1123\n"),
		PrintedCase(
			"my $s = ''; for (gather { take 1; take 2 }) { $s ~= $_; redo if $s eq '1' }; say $s", "112\n"),
		PrintedCase("my $n = 0; my $s = ''; for 1, 2 { $n++; $s ~= $_; redo if $n == 1 }; say $s", "112\n"),
		// The loop goes through the elements the body adds.
		PrintedCase("my @a = 1; my $c = 0; for @a { @a.push($_ + 1) if $_ < 20; $c++ }; say $c; say @a.elems", "20\n20\n"),
		PrintedCase("my @a = 1..4; my $c = 0; for @a -> $x { @a.push($x) if @a < 6; $c++ }; say $c", "6\n"),
		PrintedCase("my @a = 1, 2, 3; my $s = ''; for @a { next if $_ == 2; $s ~= $_ }; say $s", "13\n"),
		PrintedCase("my $c = 0; { $c++ for 1..3 }; say $c", "3\n"),
	]

	@Test("redo repeats the element and a growing array gives more turns", arguments: ForRedoAndGrowthProgramTests.cases)
	func turns(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: The value of a loop

@Suite("Programs: a loop as an expression")
struct LoopValueProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (for 1, 2, 3 { $_ * 2 }).raku", "(2, 4, 6)\n"),
		PrintedCase("say (for 1, 2, 3 { $_ * 2 }).WHAT.raku", "List\n"),
		PrintedCase("say (for 1, 2, 3 { next if $_ == 2; $_ }).raku", "(1, 3)\n"),
		PrintedCase("say (for 1, 2, 3 { last if $_ == 3; $_ }).raku", "(1, 2)\n"),
		PrintedCase("say (for () { 1 }).raku", "()\n"),
		PrintedCase("my @b = do for 1, 2 { $_ + 1 }; say @b", "[2 3]\n"),
		PrintedCase("say (do for 1, 2, 3 { $_ }).elems", "3\n"),
		PrintedCase("my @a = 1, 2; say (for @a -> $x { $x + 1 }).raku", "(2, 3)\n"),
		PrintedCase("say [for 1, 2 { $_ * 3 }].raku", "[3, 6]\n"),
		PrintedCase("my @r = [for 1, 2 { $_ * 3 }]; say @r.raku", "[3, 6]\n"),
		PrintedCase("say (try for 1, 2, 3 { $_ + 1 }).raku", "(2, 3, 4)\n"),
		PrintedCase("my $s = 0; sub f { my @r = (for 1..3 { $s += $_ }); @r }; say f()", "[6 6 6]\n"),
		// The turns of a for keep the container of the body's value.
		PrintedCase("my $s = 0; say (for 1..3 { $s += $_ }).raku", "(6, 6, 6)\n"),
		// The other loops are a Seq of plain values.
		PrintedCase("my $c = 0; say (while $c < 3 { $c++; $c }).raku", "(1, 2, 3).Seq\n"),
		PrintedCase("my $c = 0; say (while $c < 3 { $c++; $c }).WHAT.raku", "Seq\n"),
		PrintedCase("say (while 0 { 1 }).raku", "().Seq\n"),
		PrintedCase("my $c = 0; say (until $c >= 3 { $c++; $c }).raku", "(1, 2, 3).Seq\n"),
		PrintedCase("my $c = 0; say (repeat { $c++; $c } while $c < 3).raku", "(1, 2, 3).Seq\n"),
		PrintedCase("my $c = 0; my @r = do while $c < 3 { $c++; $c * 2 }; say @r", "[2 4 6]\n"),
		PrintedCase("my $c = 0; say (while $c < 5 { $c++; next if $c == 2; $c }).raku", "(1, 3, 4, 5).Seq\n"),
		PrintedCase("my $c = 0; say (while $c < 5 { $c++; last if $c == 3; $c }).raku", "(1, 2).Seq\n"),
		PrintedCase("my $c = 0; say (try while $c < 2 { $c++; $c }).raku", "(1, 2).Seq\n"),
		PrintedCase("for 1, 2 { say $_ } ; say 'e'", "1\n2\ne\n"),
	]

	@Test("a loop whose value is read gives the values of its turns", arguments: LoopValueProgramTests.cases)
	func values(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: with and without

@Suite("Programs: with, orwith and without as statements")
struct WithStatementProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("with 0 { say 'zero' }", "zero\n"),
		PrintedCase("with 5 { say $_ }", "5\n"),
		PrintedCase("with 5 -> $v { say $v + 1 }", "6\n"),
		PrintedCase(#"with 0 -> $x { say "x$x" }"#, "x0\n"),
		PrintedCase("without 5 { say 'no' }; say 'e'", "e\n"),
		PrintedCase("without Any { say $_.^name }", "Any\n"),
		PrintedCase("without Any -> $v { say $v.^name }", "Any\n"),
		PrintedCase("with Any { say 'no' } orwith 0 { say 'ow0' } else { say 'else' }", "ow0\n"),
		PrintedCase("with Any { say 'no' } orwith Any { say 'no' } else { say 'else' }", "else\n"),
		PrintedCase("say 'u' without Any; say 'v' without 3; say 'w' with 0", "u\nw\n"),
		PrintedCase("with 1 { say 'a' } elsif 1 { say 'b' }", "a\n"),
		PrintedCase("my $x = 3; with $x { $_++ }; say $x", "4\n"),
		PrintedCase("sub f($x) { with $x { return 'def' } else { return 'undef' } }; say f(1), f(Any)", "defundef\n"),
	]

	@Test("with and without ask whether the value is defined, not whether it is true", arguments: WithStatementProgramTests.cases)
	func definedness(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: sink and return

@Suite("Programs: the sink method and the return method")
struct SinkMethodProgramTests {
	static let cases: [PrintedCase] = [
		// An object nobody reads is asked to sink.
		PrintedCase("class S { method sink { say 'sunk' } }; S.new; say 'after'", "sunk\nafter\n"),
		PrintedCase("class S { method sink { say 'sunk' } }; sub f { S.new }; f(); say 'after'", "sunk\nafter\n"),
		// A value in a container, in a list assignment or a type object is not.
		PrintedCase("class S { method sink { say 'sunk' } }; my $x = S.new; say 'after'", "after\n"),
		PrintedCase("class S { method sink { say 'sunk' } }; my ($a) = S.new; say 'after'", "after\n"),
		PrintedCase("class S { method sink { say 'sunk' } }; sub f { S.new }; my @a = f(); say 'after'", "after\n"),
		// A take in the method belongs to the gather around the loop.
		PrintedCase("class S { method sink { take 'in' } }; my @r = gather for ^2 { S.new }; say @r", "[in in]\n"),
		// The value of the statement of a postfix loop is sunk as well.
		PrintedCase(
			"class S { has $.n; method sink { say 'sunk ' ~ $!n } }; S.new(n => $_) for 1..2; say 'e'",
			"sunk 1\nsunk 2\ne\n"),
		PrintedCase(
			"class S { has $.n; method sink { say 'sunk ' ~ $!n } }; for 1..2 { S.new(n => $_) }; say 'e'",
			"sunk 1\nsunk 2\ne\n"),
		PrintedCase("my $i = 0; sub f { $i++ }; f() for ^3; say $i", "3\n"),
		PrintedCase("sink 5; say 'ok'", "ok\n"),
		PrintedCase("say (sink 5).raku", "Nil\n"),
	]

	@Test("the method sink of an object is called for the value nobody reads", arguments: SinkMethodProgramTests.cases)
	func sinking(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let failureCases: [PrintedCase] = [
		PrintedCase("sub f { fail 'bad' }; try { f() for 1..2; CATCH { default { say .message } } }; say 'e'", "bad\ne\n"),
		PrintedCase("sub f { fail 'bad' }; try { for 1..2 { f() }; CATCH { default { say .message } } }; say 'e'", "bad\ne\n"),
	]

	@Test("a Failure from the statement of a postfix loop is thrown", arguments: SinkMethodProgramTests.failureCases)
	func failures(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let returnCases: [PrintedCase] = [
		PrintedCase("sub f { 5.return; 6 }; say f()", "5\n"),
		PrintedCase("sub f($x) { $x.return if $x > 1; 0 }; say f(3), f(1)", "30\n"),
	]

	@Test("return as a method leaves the routine with the invocant", arguments: SinkMethodProgramTests.returnCases)
	func returning(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}
