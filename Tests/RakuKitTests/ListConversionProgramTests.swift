// The conversions and methods every value has for lists (`.Array`, `.List`,
// `.eager`, `.values`, `.AT-POS`, `.take`, `.sink`, `.lazy`, `.is-lazy`),
// `take-rw`, what a list
// accepts in a smartmatch, the definedness of an empty `Slip`, a `redo` in
// a loop whose block binds several parameters, and what a `return` outside
// the dynamic scope of its routine says. Expected values come from running
// the language.

import RakuKit
import Testing

@Suite("Programs: list conversions and list smartmatch")
struct ListConversionProgramTests {
	@Test("the conversions give what the language gives", arguments: [
		("say [[1], [2], [3]].map({ $_ }).Array.raku", "[[1], [2], [3]]\n"),
		("my $c = [[1], [2], [3]].map({ $_ }).Array; $c.unshift(7); say $c.elems", "4\n"),
		("say (1, 2).Array.raku", "[1, 2]\n"),
		("say 5.Array.raku", "[5]\n"),
		("say Int.Array.raku", "[Int]\n"),
		("say {a => 1}.Array.raku", "[:a(1)]\n"),
		("say (gather { take 1; take 2 }).Array.raku", "[1, 2]\n"),
		("my @a; @a[2] = 1; say @a.List.raku", "(Nil, Nil, 1)\n"),
		("say 5.List.raku", "(5,)\n"),
		("say (1..3).List.raku", "(1, 2, 3)\n"),
		("say Empty.List.raku", "()\n"),
		("say [1, 2].List.WHAT.raku", "List\n"),
		("say 5.eager.raku", "(5,)\n"),
		("say [1, 2].eager.raku", "[1, 2]\n"),
		("say {a => 1}.eager.raku", "(:a(1),)\n"),
		("say (eager 42).raku", "(42,)\n"),
		("say 5.sink.raku", "Nil\n"),
		("say List.sink.raku", "Nil\n"),
		("say (sink 42).raku", "Nil\n"),
		("say (a => 3).values.raku", "(3,).Seq\n"),
		("say (1, 2).values.raku", "(1, 2).Seq\n"),
		("say Int.values.raku", "()\n"),
		("say 5.values.raku", "(5,)\n"),
		("say (1, 2).AT-POS(0)", "1\n"),
		("my @a = 1, 2; @a.AT-POS(1) = 5; say @a", "[1 5]\n"),
		("say (1, 2).lazy.is-lazy", "True\n"),
		("say (lazy 1..3).is-lazy", "True\n"),
		("say 5.is-lazy", "False\n"),
	] as [(String, String)])
	func conversions(_ source: String, _ expected: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error == nil, "\(source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == expected, "\(source.debugDescription)")
	}

	@Test("a list accepts a list whose elements its elements accept", arguments: [
		("say () ~~ ()", "True\n"),
		("say (1, 2) ~~ (1, 2)", "True\n"),
		("say (1, 2) ~~ (1, 3)", "False\n"),
		("say (1, 2) ~~ [1, 2]", "True\n"),
		("say [1, 2] ~~ (1, 2)", "True\n"),
		("say (1, 2) ~~ (1, 2, 3)", "False\n"),
		("say (1, 5) ~~ (1, Int)", "True\n"),
		("say (1, 2) ~~ 5", "False\n"),
		("say () ~~ 5", "False\n"),
		("say (1, 2) ~~ List", "True\n"),
		("say Empty ~~ ()", "True\n"),
		("my $foo = (); say $foo ~~ ()", "True\n"),
	] as [(String, String)])
	func listSmartmatch(_ source: String, _ expected: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error == nil, "\(source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == expected, "\(source.debugDescription)")
	}

	@Test("an empty Slip is not defined", arguments: [
		("say Empty.defined", "False\n"),
		("say defined(Empty)", "False\n"),
		("say (1,).Slip.defined", "True\n"),
		("my $x = do if 0 { 1 } elsif 0 { 2 }; say $x.defined", "False\n"),
	] as [(String, String)])
	func emptySlip(_ source: String, _ expected: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error == nil, "\(source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == expected, "\(source.debugDescription)")
	}
}

@Suite("Programs: take as a method and take-rw")
struct TakeProgramTests {
	@Test("what is taken", arguments: [
		("my @o = gather { my @l = 1, 2; 5.take; @l.take; 5.take }; say ~@o; say @o.elems", "5 1 2 5\n3\n"),
		("my $l = gather { take-rw my $ = 1 }; $l.AT-POS(0) = 42; say $l.AT-POS(0)", "42\n"),
		("my $x = 5; my $s = gather { take-rw $x }; $s[0] = 7; say $x", "7\n"),
	] as [(String, String)])
	func taken(_ source: String, _ expected: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error == nil, "\(source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == expected, "\(source.debugDescription)")
	}

	@Test("a value taken with take cannot be assigned to")
	func takenValueIsReadOnly() throws {
		let host = try CollectedInterpreter()
		let result = host.run("my $x = 5; my $s = gather { take $x }; $s[0] = 8")
		#expect(result.error != nil)
	}
}

@Suite("Programs: redo in a loop that binds its parameters itself")
struct RedoBindingProgramTests {
	@Test("redo binds the parameters again from the same elements", arguments: [
		("my $n = 0; for 1..3 -> $i is copy { print \"[$i]\"; $i = 10; redo if $n++ < 1 }; say ''", "[1][1][2][3]\n"),
		("my $n = 0; for (1, 2, 3) -> $i is copy { print \"[$i]\"; $i = 9; redo if $n++ == 0 }; say ''", "[1][1][2][3]\n"),
		("my $m = 0; for 1..4 -> $a, $b { print \"[$a $b]\"; $m++; redo if $m == 1 }; say ''", "[1 2][1 2][3 4]\n"),
		("my $k = 0; my @x = 1, 2; for @x -> $v is rw { print \"($v)\"; $v = 5; redo if $k++ < 1 }; say ''", "(1)(5)(2)\n"),
		(
			"my $stopping = 100; my $sum = 0; for 1..10 -> $i is copy { $sum += $i; $i -= 1; last if !$stopping--; if $i > 0 { redo } }; say $sum",
			"201\n"
		),
	] as [(String, String)])
	func redoRebinds(_ source: String, _ expected: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error == nil, "\(source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == expected, "\(source.debugDescription)")
	}
}

@Suite("Programs: return outside the dynamic scope of its routine")
struct ReturnOutOfScopeProgramTests {
	@Test("the exception says whether the routine was still running", arguments: [
		(
			"sub a1 { my &x = { return }; &x }; my &y = a1; &y(); CATCH { default { say .^name; say .out-of-dynamic-scope.so } }",
			"X::ControlFlow::Return\nTrue\n"
		),
		(
			"sub { eager sub { ^1 .map: { return } }() }(); CATCH { default { say .^name; say .out-of-dynamic-scope.so } }",
			"X::ControlFlow::Return\nTrue\n"
		),
		("return; CATCH { default { say .^name; say .out-of-dynamic-scope.so } }", "X::ControlFlow::Return\nFalse\n"),
	] as [(String, String)])
	func outOfScope(_ source: String, _ expected: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error == nil, "\(source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == expected, "\(source.debugDescription)")
	}
}
