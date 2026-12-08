// `temp`, `let` and `will` on variables, run as whole programs through the
// public API: what is put back, on which way out of a scope, and when.
//
// Expected output comes from running the language (default front-end); the
// programs are in `t/agents/raku-oracle/e16/` (`b01-temp.raku`, `b02-let.raku`,
// `a03-let-success.cases`) and `t/agents/test-writer/e16/spec-local*.txt`,
// which `gen.pl` there runs. Three places differ from what the language does,
// and the tests pin what the rules of the project say instead: a key a hash
// did not have and an index beyond the end of an array are removed again when
// the scope is left, for `temp` and for `let`.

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

// MARK: temp

@Suite("Programs: temp")
struct TempProgramTests {
	static let scriptCases: [PrintedCase] = [
		PrintedCase(
			#"""
			# temp: when and what it restores
			my $a = 1;
			sub show($label) { say "$label: ", $a.raku }

			{ temp $a = 2; show 'T1 in' }
			show 'T1 after normal exit';

			try { temp $a = 3; die "x" }
			show 'T2 after exception';

			sub r1 { temp $a = 4; return 'r' }
			r1(); show 'T3 after return';

			for 1..3 { temp $a = $_ * 10; show "T4 iter $_"; last if $_ == 2 }
			show 'T4 after last';

			for 1..2 { show "T5 iter $_ before"; temp $a = $_ * 100; next }
			show 'T5 after next';

			{ temp $a; show 'T6 bare temp (value kept)'; $a = 9 }
			show 'T6 after';

			{ my $r = (temp $a = 7); say "T7 value of temp expr: ", $r.raku, " ", (temp $a).raku }
			show 'T7 after';

			say 'T8 temp returns container: ', ($(temp $a = 23; $a)).raku;
			show 'T8 after';

			# array element, hash key, whole array/hash
			my @arr = 0, 1, 2;
			{ temp @arr[1] = 42; say 'A1 in ', @arr.raku }
			say 'A1 after ', @arr.raku;
			my %h = a => 1, b => 2;
			{ temp %h<b> = 42; say 'H1 in ', %h.sort.map({ .key ~ '=' ~ .value }).join(',') }
			say 'H1 after ', %h.sort.map({ .key ~ '=' ~ .value }).join(',');
			{ temp @arr; @arr.push(99); say 'A3 in ', @arr.raku }
			say 'A3 after ', @arr.raku;
			{ temp @arr = 5, 6; say 'A4 in ', @arr.raku }
			say 'A4 after ', @arr.raku;
			{ temp %h; %h<q> = 1; say 'H3 in ', %h.sort.map({ .key ~ '=' ~ .value }).join(',') }
			say 'H3 after ', %h.sort.map({ .key ~ '=' ~ .value }).join(',');
			{ temp %h = x => 1; say 'H4 in ', %h.sort.map({ .key ~ '=' ~ .value }).join(',') }
			say 'H4 after ', %h.sort.map({ .key ~ '=' ~ .value }).join(',');
			{ say 'A5 temp @arr value: ', (temp @arr).raku }

			# dynamic variable
			my $*d = 'orig';
			sub showd { say 'D: ', $*d }
			{ temp $*d = 'tmp'; showd() }
			showd();
			try { temp $*nope = 1; CATCH { default { say 'D2 ', .^name, ' ', .message } } }

			# attribute
			class C { has $!x = 1; method tx { temp $!x = 50; self.x }; method x { $!x } }
			my $o = C.new;
			say 'O1 method temp ', $o.tx, ' after ', $o.x;

			# nested and recursive
			my $c = 1; my $depth = 0;
			sub rec { ++temp $c; say "R depth $depth c=$c"; rec() if ++$depth < 3 }
			rec(); say 'R after ', $c;
			{ temp $a = 2; temp $a = 3; show 'M in' }
			show 'M after';

			# temp on our and on undeclared/readonly
			our $pv = 42;
			{ temp $pv = 'x'; say 'P in ', $pv }
			say 'P after ', $pv;

			"""#,
			"T1 in: 2\nT1 after normal exit: 1\nT2 after exception: 1\nT3 after return: 1\nT4 iter 1: 10\nT4 iter 2: 20\nT4 after last: 1\nT5 iter 1 before: 1\nT5 iter 2 before: 1\nT5 after next: 1\nT6 bare temp (value kept): 1\nT6 after: 1\nT7 value of temp expr: 7 7\nT7 after: 1\nT8 temp returns container: 23\nT8 after: 23\nA1 in [0, 42, 2]\nA1 after [0, 1, 2]\nH1 in a=1,b=42\nH1 after a=1,b=2\nA3 in [0, 1, 2, 99]\nA3 after [0, 1, 2]\nA4 in [5, 6]\nA4 after [0, 1, 2]\nH3 in a=1,b=2,q=1\nH3 after a=1,b=2\nH4 in x=1\nH4 after a=1,b=2\nA5 temp @arr value: [0, 1, 2]\nD: tmp\nD: orig\nD2 X::Dynamic::NotFound Dynamic variable $*nope not found\nO1 method temp 50 after 1\nR depth 0 c=2\nR depth 1 c=3\nR depth 2 c=4\nR after 1\nM in: 3\nM after: 23\nP in x\nP after 42\n")
	]

	@Test("temp over every kind of target and every way out of the scope", arguments: TempProgramTests.scriptCases)
	func script(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let cases: [PrintedCase] = [
		PrintedCase(
			"my $a = 1; my $n = 0; for 1..2 { temp $a = 5; redo if $n++ == 0 }; say $a; say $n",
			"1\n3\n"),
		PrintedCase("my $a = 1; for 1..3 { temp $a = $a + 1; say $a }; say $a", "2\n2\n2\n1\n"),
		PrintedCase("my $a = 1; { temp $a = $_ for 1..3; say $a }; say $a", "3\n1\n"),
		PrintedCase(
			"my $d = 0; sub f($n) { temp $d = $d + 1; return $n <= 0 ?? $d !! f($n - 1) }; say f(3); say $d",
			"4\n0\n"),
		PrintedCase("my $a = 1; say do { temp $a = 5; $a }; say $a", "1\n1\n"),
		PrintedCase("my $a = 1; my $r = $(temp $a = 23; $a); say $r; say $a", "23\n23\n"),
		PrintedCase(
			"my $*d = 1; sub g { $*d }; sub f { temp $*d = 2; g() }; say f(); say g()",
			"2\n1\n"),
		PrintedCase("our $o = 1; { temp $o = 2; say $o }; say $o", "2\n1\n"),
		PrintedCase("my @a = 1, 2, 3; { temp @a; @a.push(4); say @a }; say @a", "[1 2 3 4]\n[1 2 3]\n"),
		PrintedCase(
			"my %h = a => 1; { temp %h; %h<b> = 2; say %h.keys.sort }; say %h.keys",
			"(a b)\n(a)\n"),
		// A container bound to an element before the whole array is localized is the element again afterwards.
		PrintedCase(
			"my @a = 1, 2, 3; my $c := @a[1]; { temp @a; $c = 20; say @a.raku }; say @a.raku",
			"[1, 2, 3]\n[1, 20, 3]\n"),
		PrintedCase("my @a is default(Nil) = 1; { temp @a; say @a.raku }; say @a.raku", "[1]\n[1]\n"),
		// A key a hash did not have is removed again, and an array is as long as it was.
		// An exception that comes out of a native function (map, sort) puts back what temp noted.
		PrintedCase(
			"my $x = 1; try { temp $x = 2; (1, 2).map({ die \"x\" }).eager }; say $x",
			"1\n"),
		PrintedCase(
			"my $x = 1; try { temp $x = 2; (3, 1, 2).sort({ die \"x\" }) }; say $x",
			"1\n"),
		// What is not a container cannot be localized, whatever is done to it first.
		PrintedCase(
			"my $x = 2; try { temp $x ** 2; CATCH { default { say .^name; say .message } } }; say $x",
			"X::Localizer::NoContainer\nCan only use 'temp' on a container\n2\n"),
		PrintedCase(
			"my @a = 0, 1, 2; { temp @a[5] = 42; say @a.elems }; say @a.elems",
			"6\n3\n"),
		PrintedCase(
			"my %h = a => 1; { temp %h<z> = 5; say %h.elems }; say %h<z>:exists; say %h.elems",
			"2\nFalse\n1\n"),
		PrintedCase(
			"my %h = a => 1; try { temp %h<z> = 5; die 'x' }; say %h<z>:exists; say %h.elems",
			"False\n1\n"),
	]

	@Test("temp on scalars, elements, whole collections and in every kind of scope", arguments: TempProgramTests.cases)
	func form(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let errorCases: [PrintedCase] = [
		PrintedCase(
			"try { temp 5; CATCH { default { say .^name; say .message } } }",
			"X::Localizer::NoContainer\nCan only use 'temp' on a container\n"),
		PrintedCase(
			"try { let 5; CATCH { default { say .^name; say .message } } }",
			"X::Localizer::NoContainer\nCan only use 'let' on a container\n"),
		PrintedCase(
			"try { temp $*nope = 1; CATCH { default { say .^name; say .message } } }",
			"X::Dynamic::NotFound\nDynamic variable $*nope not found\n"),
	]

	@Test("what cannot be localized is an error that names the reason", arguments: TempProgramTests.errorCases)
	func errors(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: let

@Suite("Programs: let")
struct LetProgramTests {
	static let scriptCases: [PrintedCase] = [
		PrintedCase(
			#"""
			# let: restore only when the block fails
			my $a = 42;
			sub show($label) { say "$label: ", $a.raku }
			sub reset { $a = 42 }

			{ let $a = 1; 1 }
			show 'K1 block value 1 (success)'; reset;
			{ let $a = 1; 0 }
			show 'K2 block value 0'; reset;
			{ let $a = 1; Mu }
			show 'K3 block value Mu'; reset;
			{ let $a = 1; Nil }
			show 'K4 block value Nil'; reset;
			{ let $a = 1; Empty }
			show 'K5 block value Empty'; reset;
			{ let $a = 1; '' }
			show 'K6 block value empty string'; reset;
			{ let $a = 1; Int }
			show 'K7 block value Int type'; reset;
			{ let $a = 1; False }
			show 'K8 block value False'; reset;
			{ let $a = 1 }
			show 'K9 block ends with let itself'; reset;
			{ let $a = 1; () }
			show 'K10 block value ()'; reset;
			{ let $a = 1; Failure.new('x').so; 'ok' }
			show 'K11 value ok after handled failure'; reset;
			try { let $a = 1; die 'boom' }
			show 'K12 exception'; reset;
			sub f1 { let $a = 1; fail 'foo' }
			my $s = f1(); $s.so;
			show 'K13 fail()'; reset;
			sub f2 { let $a = 1; return 5 }
			f2(); show 'K14 return 5'; reset;
			sub f3 { let $a = 1; return Nil }
			f3(); show 'K15 return Nil'; reset;
			sub f4 { let $a = 1; return }
			f4(); show 'K16 bare return'; reset;
			for 1..3 { let $a = $_; last if $_ == 2; 1 }
			show 'K17 last in loop'; reset;
			for 1..2 { let $a = $_; next }
			show 'K18 next in loop'; reset;
			for 1..2 { let $a = $_; 1 }
			show 'K19 loop body value 1'; reset;
			my @arr = 0, 1, 2;
			{ let @arr[1] = 42; Mu }
			say 'K20 array element after fail ', @arr.raku;
			{ let @arr[1] = 42; 1 }
			say 'K21 array element after success ', @arr.raku;
			my %h = a => 1;
			{ let %h<z> = 5; Nil }
			say 'K22 hash new key after fail ', %h.sort.map({ .key ~ '=' ~ .value }).join(','), ' exists ', %h<z>:exists;
			my $r = do { let $a = 9; Nil };
			say 'K23 do-block value ', $r.raku; show 'K23'; reset;
			{ let $a; $a = 3; Nil }
			show 'K24 bare let then assign, fail'; reset;
			say 'K25 let value ', (let $a = 77).raku, ' ', $a; reset;

			"""#,
			// K22: the language leaves the key behind with `Any`; the rule of the project removes it.
			"K1 block value 1 (success): 1\nK2 block value 0: 1\nK3 block value Mu: 42\nK4 block value Nil: 42\nK5 block value Empty: 42\nK6 block value empty string: 1\nK7 block value Int type: 42\nK8 block value False: 1\nK9 block ends with let itself: 1\nK10 block value (): 1\nK11 value ok after handled failure: 1\nK12 exception: 42\nK13 fail(): 42\nK14 return 5: 1\nK15 return Nil: 42\nK16 bare return: 42\nK17 last in loop: 1\nK18 next in loop: 42\nK19 loop body value 1: 2\nK20 array element after fail [0, 1, 2]\nK21 array element after success [0, 42, 2]\nK22 hash new key after fail a=1 exists False\nK23 do-block value Any\nK23: 42\nK24 bare let then assign, fail: 42\nK25 let value 77 77\n")
	]

	@Test("let puts back only when the scope fails, whatever it is left through", arguments: LetProgramTests.scriptCases)
	func script(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let cases: [PrintedCase] = [
		PrintedCase("my $a = 42; { let $a = 1; Empty }; say $a", "42\n"),
		PrintedCase("my $a = 42; my $r = do { let $a = 1; Empty }; say $a; say $r.raku", "42\nEmpty\n"),
		PrintedCase("my $a = 42; sub f { let $a = 1; Empty }; my $r = f(); say $a; say $r.raku", "42\nEmpty\n"),
		PrintedCase("my $a = 42; sub f { let $a = 1; (1,2) }; f(); say $a", "1\n"),
		PrintedCase("my $a = 42; sub f { let $a = 1; () }; f(); say $a", "1\n"),
		PrintedCase("my $a = 42; sub f { let $a = 1; my @x; @x }; f(); say $a", "1\n"),
		PrintedCase("my $a = 42; sub f { let $a = 1; Any }; f(); say $a", "42\n"),
		PrintedCase(
			"my $a = 42; sub f { let $a = 1; Failure.new }; my $x = f(); say $a; say $x.so",
			"42\nFalse\n"),
		PrintedCase("my $a = 42; sub f { let $a = 1; 0 }; f(); say $a", "1\n"),
		PrintedCase("my $a = 42; { let $a = 1; 1 if 0 }; say $a", "42\n"),
		PrintedCase("my $a = 42; sub f { let $a = 1; 1 if 0 }; f(); say $a", "42\n"),
		// A return from an inner block ends the procedure with a value: its own let stays, and the let of the block it left too.
		PrintedCase(
			"my $a = 1; sub f { if $a { let $a = 2; return 5 }; $a }; say f(); say $a",
			"5\n1\n"),
		PrintedCase(
			"my $a = 1; sub f { let $a = 2; if 1 { let $a = 3; return 5 }; 7 }; say f(); say $a",
			"5\n2\n"),
		PrintedCase("my $a = 1; { let $a = 2; try { die 'x' }; 1 }; say $a", "2\n"),
		// A key that was not there and an index beyond the end go away with a failed scope.
		PrintedCase(
			"my %h = a => 1; { let %h<z> = 5; Nil }; say %h<z>:exists; say %h.elems",
			"False\n1\n"),
		PrintedCase(
			"my @a = 0, 1; { let @a[4] = 5; Nil }; say @a.elems",
			"2\n"),
	]

	@Test("let after every kind of value and every way out of a scope", arguments: LetProgramTests.cases)
	func form(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: will

@Suite("Programs: will on a variable")
struct WillProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("{ my $e will leave { say \"left $_\" } = 5; say 'body' }", "body\nleft 5\n"),
		PrintedCase(
			"sub s1 { my $q will leave { say 'leave in sub ', $_.raku } = 3; 'ret' }; say s1()",
			"leave in sub 3\nret\n"),
		// The blocks run in the opposite order of the declarations.
		PrintedCase(
			"{ my $a will leave { say 'a' } = 1; my $b will leave { say 'b' } = 2; say 'body' }",
			"body\nb\na\n"),
		PrintedCase(
			"try { my $t will leave { say 'leave on die' } = 1; die 'boom'; CATCH { default { say 'caught' } } }",
			"caught\nleave on die\n"),
		PrintedCase("my $cnt = 0; for ^4000 { my $x will leave { ++$cnt } = 42 }; say $cnt", "4000\n"),
		PrintedCase(
			"my $did = 0; class A { my $boo will leave { $did = 1 }; say 'in class ', $did }; say 'after class ', $did",
			"in class 0\nafter class 1\n"),
		PrintedCase("{ my $v will leave { say 'sees ', $_.raku } = 7; $v = 8 }", "sees 8\n"),
		PrintedCase("say do { my $w will leave { } = 42; $w }", "42\n"),
		PrintedCase("my $x = 5; { my $y will leave { say 'arrow ', $_ } = $x; }", "arrow 5\n"),
		PrintedCase("{ my $y will leave -> $v { say 'arrow ', $v } = 3 }", "arrow 3\n"),
		PrintedCase(
			"for 1..3 { my $x will leave { print 'L' }; next if $_ == 2; print '.' }; say ''",
			".LL.L\n"),
		// What temp put back before is what the block sees.
		PrintedCase(
			"my $a = 1; { temp $a = 2; my $x will leave { say \"leave sees $a\" } }; say $a",
			"leave sees 1\n1\n"),
		// will begin runs while the program is read, in the order of the text with BEGIN.
		PrintedCase("my $b will begin { say 'begin' }; say 'main'", "begin\nmain\n"),
		PrintedCase(
			"BEGIN say 'b1'; my $b will begin { say 'b2' }; BEGIN say 'b3'; say 'run'",
			"b1\nb2\nb3\nrun\n"),
		PrintedCase("my @a will begin { say 'begin ', $_.WHAT.raku }; say 'main'", "begin Array\nmain\n"),
	]

	@Test("will leave and will begin", arguments: WillProgramTests.cases)
	func form(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	@Test("a phase that is not handled is refused while the program is read, and its block does not run", arguments: [
		"enter", "keep", "undo", "first", "next", "last", "pre", "post", "check", "init", "end",
	])
	func laterPhase(_ phase: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run("say 'a'; my $z will \(phase) { say 'ran' }; say 'b'")
		#expect(result.error?.typeName == "X::NYI", "will \(phase)")
		#expect(result.printed == "", "will \(phase)")
	}

	@Test("an unknown phase is an unknown trait")
	func unknownPhase() throws {
		let host = try CollectedInterpreter()
		let result = host.run("my $z will foo { say 'ran' }")
		#expect(result.error?.typeName == "X::Comp::Trait::Unknown")
		#expect(result.printed == "")
	}
}
