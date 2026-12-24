// `return-rw` and routines `is rw`: when the result of a call is a container,
// also for native variables, and the errors of assigning to a value.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: routines that return containers")
struct ReturnRwProgramTests {
	static let containerCases: [PrintedCase] = [
		PrintedCase(#"my $v = 1; sub f is rw { $v }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; sub f is raw { $v }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; sub f { return-rw $v }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; sub f is rw { return-rw $v }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; my &f = { $v }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; my &f = -> { $v }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; my &f = sub () is rw { $v }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; my &f = -> --> Int { $v }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; class A { method m is rw { $v } }; A.m = 5; say $v"#, "5\n"),
		PrintedCase(#"class A { has $!x = 1; method m is rw { $!x }; method g { $!x } }; my $a = A.new; $a.m = 9; say $a.g"#, "9\n"),
		PrintedCase(#"class A { has @.a = 1, 2 }; my $a = A.new; $a.a = 5, 6; $a.a[0] = 9; say $a.a"#, "[9 6]\n"),
		PrintedCase(#"my $v = 1; sub f is rw { if True { $v } else { 2 } }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; sub f is rw { do { $v } }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; sub f is rw { True ?? $v !! 0 }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; sub f is rw { for 1 { return-rw $v } }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; sub f is rw { try $v }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; sub f is rw { given 1 { when 1 { $v } } }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; sub f($x is rw) is rw { $x }; f($v) = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; sub f(\x) is rw { x }; f($v) = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; sub f { (1, 2).map({ return-rw $v }).eager }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; sub f { my &c = { return-rw $v }; c() }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"sub f { return-rw 5 }; say f()"#, "5\n"),
		PrintedCase(#"sub f { return-rw }; say f().raku"#, "Nil\n"),
	]

	@Test("the container of the returned variable can be assigned to", arguments: ReturnRwProgramTests.containerCases)
	func container(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let elementCases: [PrintedCase] = [
		PrintedCase(#"my @a = 1, 2; sub f($i) is rw { @a[$i] }; f(1) = 5; f(4) = 9; say @a.raku"#, "[1, 5, Any, Any, 9]\n"),
		PrintedCase(#"my @a = 1, 2; sub f($i) is rw { return-rw @a[$i] }; f(1) = 9; say @a"#, "[1 9]\n"),
		PrintedCase(#"my %h; sub f($k) is rw { %h{$k} }; f("a") = 5; f("b")++; say %h.raku"#, "{:a(5), :b(1)}\n"),
		PrintedCase(#"my @a = 1, 2; sub f is rw { @a }; f() = 5, 6; say @a"#, "[5 6]\n"),
		PrintedCase(#"my @a = 1, 2; sub f { @a }; f() = 5, 6; say @a"#, "[5 6]\n"),
		PrintedCase(#"my @a = 1, 2; sub f { @a }; f()[0] = 7; say @a"#, "[7 2]\n"),
		PrintedCase(#"my ($a, $b) = 1, 2; sub f is rw { ($a, $b) }; f() = 7, 8; say "$a $b""#, "7 8\n"),
		PrintedCase(#"my ($a, $b) = 1, 2; sub f { return-rw $a, $b }; f()[0] = 7; say $a"#, "7\n"),
		PrintedCase(#"sub f is rw { state $x = 3 }; f() = 6; say f()"#, "6\n"),
		PrintedCase(#"sub f is rw { my $x = 3 }; f() = 6; say f()"#, "3\n"),
	]

	@Test("elements, lists and arrays as results", arguments: ReturnRwProgramTests.elementCases)
	func element(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let typeCases: [PrintedCase] = [
		PrintedCase(#"my $v = 1; sub f(--> Int) is rw { $v }; f() = 5; say $v"#, "5\n"),
		// The return type is checked when the routine returns, not on assignment.
		PrintedCase(#"my $v = 1; sub f() returns Int is rw { $v }; f() = "x"; say $v"#, "x\n"),
		PrintedCase(#"my $v = 1; sub f(--> Int()) is rw { $v }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; sub f(--> Int) { return-rw $v }; f() = 5; say $v"#, "5\n"),
	]

	@Test("a return type beside a returned container", arguments: ReturnRwProgramTests.typeCases)
	func types(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let nativeCases: [PrintedCase] = [
		PrintedCase(#"my int $v = 1; sub f is rw { $v }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my int $v = 1; sub f() returns int is rw { $v }; f() = 5; say $v, " ", f()"#, "5 5\n"),
		PrintedCase(#"my int $v = 1; sub f() returns int is rw { $v }; f()++; f() += 3; say $v"#, "5\n"),
		PrintedCase(#"my int $v = 1; sub f() returns Int is rw { $v }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my $v = 1; sub f() returns int is rw { $v }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my int $v = 1; sub f() returns int is rw { return-rw $v }; f() = 5; say $v"#, "5\n"),
		PrintedCase(#"my num $v = 1e0; sub f() returns num is rw { $v }; f() += 1e0; say $v"#, "2\n"),
		PrintedCase(#"my str $v = "a"; sub f() returns str is rw { $v }; f() ~= "b"; say $v"#, "ab\n"),
		PrintedCase(#"my int8 $v = 1; sub f() returns int8 is rw { $v }; f() = 300; say $v"#, "44\n"),
		PrintedCase(#"my int @a = 1, 2; sub f() returns int is rw { @a[1] }; f() = 9; say @a"#, "[1 9]\n"),
		PrintedCase(#"sub f(int $x is rw) is rw { $x }; my int $v = 1; f($v) = 5; say $v"#, "5\n"),
		PrintedCase(#"my int $v = 1; sub f is rw { $v }; my $r := f(); $v = 7; say $r"#, "7\n"),
		// Without `is rw` the value is copied out of the native variable.
		PrintedCase(#"my int $v = 1; sub f() returns int { $v }; my $r := f(); $v = 7; say $r, " ", f().^name"#, "1 Int\n"),
	]

	@Test("native variables as results", arguments: ReturnRwProgramTests.nativeCases)
	func natives(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"my $v = 1; sub f { $v }; f() = 5"#, "X::Assignment::RO", "Cannot modify an immutable Int (1)"),
		RaisedCase(#"my $v = 1; my &f = sub { $v }; f() = 5"#, "X::Assignment::RO", nil),
		RaisedCase(#"my $v = 1; class A { method m { $v } }; A.m = 5"#, "X::Assignment::RO", nil),
		RaisedCase(#"class A { has $.x = 1 }; A.new.x = 5"#, "X::Assignment::RO", nil),
		RaisedCase(#"my $v = 1; sub f(\x) { x }; f($v) = 5"#, "X::Assignment::RO", nil),
		RaisedCase(#"sub f is rw { 5 }; f() = 6"#, "X::Assignment::RO", "Cannot modify an immutable Int (5)"),
		RaisedCase(#"constant C = 5; sub f is rw { C }; f() = 6"#, "X::Assignment::RO", nil),
		RaisedCase(#"sub f { return-rw 5 }; f() = 1"#, "X::Assignment::RO", nil),
		RaisedCase(#"my Int $v = 1; sub f is rw { $v }; f() = "x""#, "X::TypeCheck::Assignment", nil),
		RaisedCase(#"my $v = "x"; sub f(--> Int) is rw { $v }; f() = 5"#, "X::TypeCheck::Return", nil),
		RaisedCase(#"my $v = "3"; sub f(--> Int()) is rw { $v }; f() = 5"#, "X::Assignment::RO", nil),
		RaisedCase(#"my int $v = 1; sub f() returns int { $v }; f() = 5"#, "X::Assignment::RO", nil),
		RaisedCase(#"my int $v = 1; sub f() is rw { $v }; f() = "x""#, "X::AdHoc", nil),
	]

	@Test("assigning to a result that is a value", arguments: ReturnRwProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	// The class of the failure is the program's own here: a returned value is
	// refused like any other value.
	static let returnedValueCases: [PrintedCase] = [
		PrintedCase(#"my $v = 1; sub f { return $v }; try { f() = 5 }; say $!.^name, " ", $v"#, "X::Assignment::RO 1\n"),
		PrintedCase(#"my $v = 1; sub f is rw { return $v }; try { f() = 5 }; say $!.^name, " ", $v"#, "X::Assignment::RO 1\n"),
		PrintedCase(#"my $v = 1; sub f($x) is rw { $x }; try { f($v) = 5 }; say $!.^name, " ", $v"#, "X::Assignment::RO 1\n"),
	]

	@Test("return and a read-only parameter give a value", arguments: ReturnRwProgramTests.returnedValueCases)
	func returnedValue(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let leaveCases: [PrintedCase] = [
		PrintedCase(#"sub f { LEAVE return 2 }; say f()"#, "2\n"),
		PrintedCase(#"sub f { for 1..3 { LEAVE return 7 }; 0 }; say f()"#, "7\n"),
	]

	static let catchCases: [PrintedCase] = [
		PrintedCase(#"sub g { fail "foo" }; sub f { g(); CATCH { default { say "caught" } } }; f()"#, "caught\n"),
		PrintedCase(#"class C { method m { fail "foo" }; method n { self.m; CATCH { default { say "caught" } } } }; C.n"#, "caught\n"),
		PrintedCase(#"my $r = do { sub g { fail "foo" }; g(); CATCH { default { say "caught" } } }"#, "caught\n"),
		PrintedCase(#"sub f { (1, 2).map({ say $_ }); CATCH { default { } } }; my $r = f()"#, "1\n2\n"),
		PrintedCase(#"class C { method m { (1, 2).map({ say $_ }); CATCH { default { } } } }; my $r = C.m"#, "1\n2\n"),
		PrintedCase(#"my $r = do { (1, 2).map({ say $_ }); CATCH { default { } } }"#, "1\n2\n"),
		PrintedCase(#"sub f { (1, 2).map({ die "x$_" }); CATCH { default { say "caught ", .message } } }; my $r = f()"#, "caught x1\n"),
		PrintedCase(#"class C { method m { (1, 2).map({ die "boom" }); CATCH { default { say "caught ", .message } } } }; my $r = C.m"#, "caught boom\n"),
		PrintedCase(#"my $r = do { (1, 2).map({ die "boom" }); CATCH { default { say "caught ", .message } } }"#, "caught boom\n"),
	]

	@Test("the last statement before a CATCH block is run and handled", arguments: ReturnRwProgramTests.catchCases)
	func beforeCatch(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	@Test("return in a LEAVE phaser gives the result of the routine", arguments: ReturnRwProgramTests.leaveCases)
	func leave(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let leaveAfterDieCases: [PrintedCase] = [
		PrintedCase(#"sub f { LEAVE return 2; die "x" }; say try f()"#, "2\n"),
		PrintedCase(#"sub f { try { LEAVE return 2; die "x" }; 3 }; say f()"#, "2\n"),
	]

	@Test("return in a LEAVE phaser after die", arguments: ReturnRwProgramTests.leaveAfterDieCases)
	func leaveAfterDie(_ testCase: PrintedCase) {
		withKnownIssue("LEAVE return does not replace an exception") {
			try expectListProgram(testCase)
		}
	}

	static let wordValueCases: [PrintedCase] = [
		PrintedCase(#"my $r = &return-rw; say $r.signature.raku, " ", $r.^name"#, ":(|) Sub\n")
	]

	@Test("return-rw as a value", arguments: ReturnRwProgramTests.wordValueCases)
	func wordValue(_ testCase: PrintedCase) {
		withKnownIssue("return-rw, nextsame and nextwith are no values yet") {
			try expectListProgram(testCase)
		}
	}
}
