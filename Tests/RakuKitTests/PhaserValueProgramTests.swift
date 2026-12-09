// What the blocks that run at the exit of a scope depend on and see
// (`KEEP`/`UNDO` and the value of the scope, `$_`, the checks `PRE` and
// `POST`), the blocks of a whole program (`BEGIN`, `CHECK`, `INIT`, `END`),
// the phasers as values, and the `will` traits, run as whole programs.
//
// Expected values come from running the language. A line that ends with
// `// spec` states a rule fixed on purpose: `KEEP` and `POST` see the value of
// their scope in `$_`, a failing `POST` does not replace the exception that
// ended the scope, and several `CHECK` blocks run last to first. Lines that end with
// `// pending` need parts of the generator that are not there yet.

import RakuKit
import Testing

private func plain(_ body: String, _ printed: String) -> PrintedCase {
	PrintedCase(body, printed)
}

private func expectPrinted(_ testCase: PrintedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

@Suite("Programs: KEEP, UNDO and the value of the scope")
struct KeepUndoProgramTests {
	// The value a block ends with, and which of the two ran.
	static let valueCases: [PrintedCase] = [
		plain(#"my $s = ''; { KEEP $s ~= 'K'; UNDO $s ~= 'U'; 0 }; say $s"#, "K\n"),
		plain(#"my $s = ''; { KEEP $s ~= 'K'; UNDO $s ~= 'U'; '' }; say $s"#, "K\n"),
		plain(#"my $s = ''; { KEEP $s ~= 'K'; UNDO $s ~= 'U'; False }; say $s"#, "K\n"),
		plain(#"my $s = ''; { KEEP $s ~= 'K'; UNDO $s ~= 'U'; 1 }; say $s"#, "K\n"),
		plain(#"my $s = ''; { KEEP $s ~= 'K'; UNDO $s ~= 'U'; () }; say $s"#, "K\n"),
		plain(#"my $s = ''; { KEEP $s ~= 'K'; UNDO $s ~= 'U'; [] }; say $s"#, "K\n"),
		plain(#"my $s = ''; { KEEP $s ~= 'K'; UNDO $s ~= 'U'; (1, 2) }; say $s"#, "K\n"),
		plain(#"my $s = ''; { KEEP $s ~= 'K'; UNDO $s ~= 'U'; NaN }; say $s"#, "K\n"),
		plain(#"my $s = ''; { KEEP $s ~= 'K'; UNDO $s ~= 'U'; '0' }; say $s"#, "K\n"),
		plain(#"my $s = ''; { KEEP $s ~= 'K'; UNDO $s ~= 'U'; Nil }; say $s"#, "U\n"),
		plain(#"my $s = ''; { KEEP $s ~= 'K'; UNDO $s ~= 'U'; Mu }; say $s"#, "U\n"),
		plain(#"my $s = ''; { KEEP $s ~= 'K'; UNDO $s ~= 'U'; Int }; say $s"#, "U\n"),
		plain(#"my $s = ''; { KEEP $s ~= 'K'; UNDO $s ~= 'U'; Failure.new('f') }; say $s"#, "U\n"),
		plain(#"my $s = ''; sub { KEEP $s ~= 'K'; UNDO $s ~= 'U'; return 5 }(); say $s"#, "K\n"),
		plain(#"my $s = ''; sub { KEEP $s ~= 'K'; UNDO $s ~= 'U'; return }(); say $s"#, "U\n"),
		plain(#"my $s = ''; sub { KEEP $s ~= 'K'; UNDO $s ~= 'U'; return Nil }(); say $s"#, "U\n"),
		plain(#"my $s = ''; try sub { KEEP $s ~= 'K'; UNDO $s ~= 'U'; fail 'x' }(); say $s"#, "U\n"),
		plain(#"my $s = ''; try sub { KEEP $s ~= 'K'; UNDO $s ~= 'U'; die 'x' }(); say $s"#, "U\n"),
		plain(#"my $s = ''; sub { KEEP $s ~= 'K'; UNDO $s ~= 'U'; 0 }(); say $s"#, "K\n"),
		plain(#"my $s = ''; { KEEP $s ~= 'K'; UNDO $s ~= 'U'; CATCH { default { $s ~= 'C' } }; die 'x' }; say $s"#, "CU\n"),
		plain(#"my $s = ''; { KEEP $s ~= 'K'; UNDO $s ~= 'U'; CATCH { default { $s ~= 'C'; 42 } }; die 'x' }; say $s"#, "CU\n"),
		plain(#"my $s = ''; { UNDO $s ~= 'U'; $s ~= 'b' }; say $s"#, "b\n"),
	]

	@Test("a scope is successful when no exception ended it and its value is defined", arguments: KeepUndoProgramTests.valueCases)
	func values(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let loopCases: [PrintedCase] = [
		plain(#"my $s = ''; for 1..3 { KEEP $s ~= "K$_"; UNDO $s ~= "U$_"; $_ == 2 ?? Nil !! $_ }; say $s"#, "K1U2K3\n"),
		plain(#"my $s = ''; for 1..3 { KEEP $s ~= "K$_"; UNDO $s ~= "U$_"; next if $_ == 2; $_ }; say $s"#, "K1U2K3\n"),
		plain(#"my $s = ''; for 1..3 { KEEP $s ~= "K$_"; UNDO $s ~= "U$_"; last if $_ == 2; $_ }; say $s"#, "K1U2\n"),
		plain(#"my $s = ''; for 1..2 { UNDO $s ~= "U[{$_.raku}]"; Nil }; say $s"#, "U[1]U[2]\n"),
		plain(#"my $s = ''; for 1..2 { UNDO $s ~= "U" }; say $s"#, "UU\n"),
		plain(#"my $s = ''; for 1..2 { KEEP $s ~= "K" }; say $s"#, "\n"),
		plain(#"my @a; for ^3 { KEEP @a.push($_); 42 }; say @a"#, "[42 42 42]\n"), // spec
		plain(#"my @a; for ^3 { UNDO @a.push($_) }; say @a"#, "[0 1 2]\n"),
		plain(#"my @a; for ^3 { POST @a.push($_); 42 }; say @a"#, "[42 42 42]\n"),
		plain(#"my @a; for ^3 { PRE @a.push($_) }; say @a"#, "[0 1 2]\n"),
		plain(#"my @a; for ^3 { LEAVE @a.push($_) }; say @a"#, "[0 1 2]\n"),
		plain(#"my $s = ''; for 1..2 { KEEP $s ~= "K[$_]"; POST { $s ~= "P[$_]"; True }; LEAVE $s ~= "L[$_]"; 40 + $_ }; say $s"#, "L[1]K[41]P[41]L[2]K[42]P[42]\n"), // spec
	]

	@Test("a turn of a loop is successful by the value of its body", arguments: KeepUndoProgramTests.loopCases)
	func loops(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let topicCases: [PrintedCase] = [
		plain(#"my $s = ''; sub s9 { KEEP $s ~= "K[{$_.raku}]"; POST { $s ~= "P[{$_.raku}]"; True }; UNDO $s ~= "U[{$_.raku}]"; 7 }; $_ = 'outer'; s9(); say $s"#, "K[7]P[7]\n"), // spec
		plain(#"my $s = ''; sub s10 { UNDO $s ~= "U[{$_.raku}]"; POST { $s ~= "P[{$_.raku}]"; True }; Nil }; s10(); say $s"#, "U[Any]P[Nil]\n"),
		plain(#"my $s = ''; sub s11 { UNDO $s ~= "U[{$_.raku}]"; POST { $s ~= "P[{$_.raku}]"; True }; die 'x' }; try s11(); say $s"#, "U[Any]P[Mu]\n"),
		plain(#"my $s = ''; sub s13 { POST { $s ~= "P[{$_.raku}]"; True }; return 1, 2 }; s13(); say $s"#, "P[(1, 2)]\n"),
		plain(#"my $s = ''; sub s14 { POST { $s ~= "P[{$_.raku}]"; True }; return 3 }; s14(); say $s"#, "P[3]\n"),
		plain(#"my $s = ''; class A { method m($x) { POST { $s ~= "P[$_]"; True }; return 3 * $x } }; A.m(2); say $s"#, "P[6]\n"),
	]

	@Test("KEEP and POST see the value of their scope in $_, UNDO the $_ of the surroundings", arguments: KeepUndoProgramTests.topicCases)
	func topics(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: PRE and POST")
struct PrePostProgramTests {
	static let cases: [PrintedCase] = [
		plain(#"sub p1($x) { PRE { $x > 0 }; $x }; try p1(-1); say $!.^name, ' ', $!.phaser, ' ', $!.condition, ' ', $!.message"#, "X::Phaser::PrePost PRE { $x > 0 } Precondition '{ $x > 0 }' failed\n"),
		plain(#"sub p2($x) { PRE $x > 0; $x }; try p2(-1); say $!.phaser, ' ', $!.condition, ' ', $!.message"#, "PRE $x > 0 Precondition '$x > 0' failed\n"),
		plain(#"sub p3($x) { POST { $_ > 0 }; $x }; try p3(-1); say $!.phaser, ' ', $!.condition, ' ', $!.message"#, "POST { $_ > 0 } Postcondition '{ $_ > 0 }' failed\n"),
		plain(#"sub p4($x) { POST $_ > 0; $x }; try p4(-1); say $!.phaser, ' ', $!.message"#, "POST Postcondition '$_ > 0' failed\n"),
		plain(#"sub p5($x) { PRE { 0 }; PRE { 1 }; $x }; try p5(1); say $!.message"#, "Precondition '{ 0 }' failed\n"),
		plain(#"sub p6($x) { PRE { Nil }; $x }; try p6(1); say $!.^name"#, "X::Phaser::PrePost\n"),
		plain(#"sub p7($x) { PRE { 'abc' }; $x }; say p7(1)"#, "1\n"),
		plain(#"sub p8 { PRE { Failure.new('pf') }; 1 }; try p8(); say $!.^name"#, "X::Phaser::PrePost\n"),
		plain(#"my $c = ''; sub p9 { CATCH { default { $c ~= 'C' } }; PRE { False }; 1 }; try p9(); say $!.^name, " caught='$c'""#, "X::Phaser::PrePost caught=''\n"),
		plain(#"my $c = ''; sub p10 { CATCH { default { $c ~= 'C' } }; POST { False }; 1 }; try p10(); say $!.^name, " caught='$c'""#, "X::Phaser::PrePost caught=''\n"),
		plain(#"my $s = ''; sub p11 { PRE { $s ~= 'P'; False }; ENTER $s ~= 'E'; LEAVE $s ~= 'L'; UNDO $s ~= 'U'; POST { $s ~= 'Q'; True }; 1 }; try p11(); say $s"#, "P\n"),
		plain(#"my $s = ''; sub p12 { LEAVE $s ~= 'L'; KEEP $s ~= 'K'; POST { $s ~= 'Q1'; False }; POST { $s ~= 'Q2'; True }; 1 }; try p12(); say $s; say $!.message"#, "KLQ2Q1\nPostcondition '{ $s ~= 'Q1'; False }' failed\n"),
		plain(#"sub p13 { POST { $_ == 3 }; return 3 }; say p13()"#, "3\n"),
		plain(#"my $s = ''; try { for 1..3 { PRE { $_ < 3 }; $s ~= $_ } }; say $s; say $!.^name"#, "12\nX::Phaser::PrePost\n"),
		plain(#"try { POST { False }; die 'body' }; say $!.^name, ' ', $!.message"#, "X::AdHoc body\n"), // spec
		plain(#"try { POST { die 'inpost' }; 1 }; say $!.^name, ' ', $!.message"#, "X::AdHoc inpost\n"),
		plain(#"sub p17($x) { PRE { $x > 0 } ; $x }; try p17(-5); say $!.gist.lines[0]; say $!.Str"#, "Precondition '{ $x > 0 }' failed\nPrecondition '{ $x > 0 }' failed\n"),
		plain(#"sub p18($x) { PRE $x >= 0; POST $_ == 4; return $x }; say p18(4); try p18(-4); say $!.message; try p18(14); say $!.message"#, "4\nPrecondition '$x >= 0' failed\nPostcondition '$_ == 4' failed\n"),
		plain(#"class A { method m($x) { return 3 * $x; POST { $_ > 4 } } }; say A.m(2); try A.m(1); say $!.^name"#, "6\nX::Phaser::PrePost\n"),
		plain(#"sub p($x) { PRE { $x > 0 }; $x }; my $r = 0; try { CATCH { default { $r = 1; .resume } }; p(-1); $r += 10 }; say $r"#, "11\n"),
	]

	@Test("a failed check is an X::Phaser::PrePost that says which check and what it tested", arguments: PrePostProgramTests.cases)
	func checks(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: phasers of a program")
struct ProgramPhaserProgramTests {
	static let cases: [PrintedCase] = [
		plain(#"INIT { say 'init' }; BEGIN { say 'begin' }; CHECK { say 'check' }; say 'run'"#, "begin\ncheck\ninit\nrun\n"),
		plain(#"CHECK say 'c1'; CHECK say 'c2'; say 'run'"#, "c2\nc1\nrun\n"), // spec, pending
		plain(#"END { say 'e1' }; END { say 'e2' }; BEGIN { say 'b1' }; BEGIN { say 'b2' }; INIT { say 'i1' }; INIT { say 'i2' }; say 'run'"#, "b1\nb2\ni1\ni2\nrun\ne2\ne1\n"),
		plain(#"END { say 'end runs after exit' }; exit 0"#, "end runs after exit\n"),
		plain(#"my $x = 3; END { say $x * $x }; $x = 4"#, "16\n"),
		plain(#"{ BEGIN { my $a = 43; END { say "END from BEGIN sees $a" } } }"#, "END from BEGIN sees 43\n"),
		plain(#"my %h = END => 'bareword'; say %h"#, "{END => bareword}\n"),
		plain(#"BEGIN my $b = 5; say $b"#, "5\n"),
		plain(#"INIT my $b = 5; say $b"#, "5\n"),
		plain(#"my @a; BEGIN { @a = 1 }; say +@a"#, "1\n"),
		plain(#"my $s = 'o'; INIT { $s ~= 'i' }; say $s"#, "o\n"),
		plain(#"my $s; INIT { $s ~= 'i' }; say $s"#, "i\n"),
		plain(#"END { say 'e1' }; END { say 'e3' }"#, "e3\ne1\n"),
	]

	@Test("the phasers of a program run in the order of the phases of the program", arguments: ProgramPhaserProgramTests.cases)
	func order(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let valueCases: [PrintedCase] = [
		plain(#"my $x = FIRST 5; say $x.raku"#, "5\n"),
		plain(#"say (ENTER 5).raku"#, "5\n"),
		plain(#"my $x = INIT 5; say $x.raku"#, "5\n"),
		plain(#"my $x = CHECK 5; say $x.raku"#, "5\n"),
		plain(#"my $x = BEGIN 5; say $x.raku"#, "5\n"),
		plain(#"my $x = LEAVE 5; say $x.raku"#, "Any\n"),
		plain(#"my $x = KEEP 5; say $x.raku"#, "Any\n"),
		plain(#"my $x = NEXT 5; say $x.raku"#, "Any\n"),
		plain(#"my $x = PRE 5; say $x.raku"#, "Any\n"),
		plain(#"sub f { my $x = POST 5; $x }; say f().raku"#, "Any\n"),
		plain(#"my $n = 0; sub f { $n++; $n }; my $x = BEGIN f(); say $x; say $x"#, "1\n1\n"),
		plain(#"my @a = BEGIN (1, 2, 3); say +@a"#, "3\n"),
		plain(#"say BEGIN { try 42 }"#, "42\n"),
		plain(#"my $x = 0; sub f { once { $x++; 'first' } }; say f(); say f(); say $x"#, "first\nfirst\n1\n"),
		plain(#"my $c = { once { 5 } }; my $d = $c.clone; say $c(); say $d()"#, "5\n5\n"),
		plain(#"my $s = ''; for 1..3 { once { $s ~= 'o' }; $s ~= $_ }; say $s"#, "o123\n"),
		plain(#"say "{ BEGIN { 3 } }""#, "3\n"),
		plain(#"say "{ INIT { 4 } }""#, "4\n"),
		plain(#"say "x{ END { say 'end' } // '' }y""#, "xy\nend\n"),
	]

	@Test("phasers as values give the value of their phase or nothing", arguments: ProgramPhaserProgramTests.valueCases)
	func values(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: phasers where there is no block to own them")
struct UnownedPhaserProgramTests {
	// A `where` clause and the default value of an attribute are not scopes
	// with a block of their own, so a phaser written directly in them is not
	// implemented.
	static let sources: [String] = [
		"sub f($x where ENTER True) { 1 }",
		"sub f($x where LEAVE True) { 1 }",
		"class A { has $.x = ENTER 5 }",
		"class A { has $.x = LEAVE 5 }",
	]

	@Test("a phaser directly in a where clause or in the default of an attribute is an X::NYI error", arguments: UnownedPhaserProgramTests.sources)
	func notImplemented(_ source: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error?.typeName == "X::NYI", "\(source.debugDescription): \(String(describing: result.error))")
	}
}

@Suite("Programs: will traits")
struct WillTraitProgramTests {
	static let cases: [PrintedCase] = [
		plain(#"{ my $x will enter { say 'enter' } = 5; say 'body' }"#, "enter\nbody\n"), // pending
		plain(#"{ my $x will undo { say "undo" } = 5; die 'x'; CATCH { default { say 'c' } } }"#, "c\nundo\n"),
		plain(#"for 1..2 { my $x will first { say 'first' } = 1; say "b$_" }"#, "first\nb1\nb2\n"), // pending
		plain(#"for 1..2 { my $x will next { say "next $_" } = 1; say "b$_" }"#, "b1\nnext 1\nb2\nnext 2\n"), // pending
		plain(#"for 1..2 { my $x will last { say "last $_" } = 1; say "b$_" }"#, "b1\nb2\nlast 2\n"), // pending
		plain(#"sub f($x) { my $y will pre { say "pre" } = 1; $x }; say f(2)"#, "pre\n2\n"), // pending
		plain(#"for 1..2 { my $x will first { say 'first' } will next { say 'next' } will last { say 'last' } = 1 }"#, "first\nnext\nnext\nlast\n"), // pending
		plain(#"{ my $x will keep { say "keep" } = 5; say 'body' }"#, "body\nkeep\n"),
	]

	@Test("a will trait puts the phaser on the scope of the variable", arguments: WillTraitProgramTests.cases)
	func traits(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}
