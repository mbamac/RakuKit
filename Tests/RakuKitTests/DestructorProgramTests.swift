// `DESTROY` as whole programs. A requested collection runs the destructors
// before the next statement. An object may still be held by a register or by
// `$_`, so objects are made in a procedure of their own, several of them, and
// the programs ask for at least all but two. Every loop has a fixed number of
// turns.
//
// Expected values come from running the language, except that here an
// exception in one destructor does not lose the objects still waiting, and a
// destructor mixed into an object of a class without one is called.

import RakuKit
import Testing

@Suite("Programs: DESTROY")
struct DestructorProgramTests {
	static let runCases: [PrintedCase] = [
		PrintedCase(#"my $n = 0; class A { submethod DESTROY { $n++ } }; sub drop() { A.new; Nil }; drop() for ^10; $*VM.request-garbage-collection; say $n >= 8, ' ', $n <= 10"#, "True True\n"),
		PrintedCase(#"my $n = 0; class A { method DESTROY { $n++ } }; sub drop() { A.new; Nil }; drop() for ^10; $*VM.request-garbage-collection; say $n >= 8"#, "True\n"),
		PrintedCase(#"say $*VM.request-garbage-collection.raku"#, "Nil\n"),
		PrintedCase(#"my @a; class A { submethod DESTROY(|c) { @a.push(c.raku) } }; sub drop() { A.new; Nil }; drop() for ^10; $*VM.request-garbage-collection; say @a.unique.join(' ')"#, "\\()\n"),
		// The object is whole while its destructor runs.
		PrintedCase(#"my @s; class A { has $.x = 5; has @.l = 1, 2; submethod DESTROY { @s.push("$!x {@!l.join('+')} {self.^name} {self.defined}") } }; sub drop() { A.new; Nil }; drop() for ^10; $*VM.request-garbage-collection; say @s.unique.join(';')"#, "5 1+2 A True\n"),
		PrintedCase(#"my @s; class Node { has $.other is rw; submethod DESTROY { @s.push($!other.defined) } }; sub drop() { my $a = Node.new; my $b = Node.new(:other($a)); $a.other = $b; Nil }; drop() for ^10; $*VM.request-garbage-collection; say @s.elems >= 16, ' ', @s.unique.join"#, "True True\n"),
		// Nothing is run for objects that are still reachable.
		PrintedCase(#"my @g; class A { has $.n; submethod DESTROY { @g.push($!n) } }; my $keep = A.new(:n<keep>); my @list = A.new(:n<list>); my %h = a => A.new(:n<hash>); sub drop() { A.new(:n<gone>); Nil }; drop() for ^10; $*VM.request-garbage-collection; say @g.grep(* ne 'gone').elems; say $keep.n, @list[0].n, %h<a>.n"#, "0\nkeeplisthash\n"),
		// Nothing runs at the end of the program.
		PrintedCase(#"class A { submethod DESTROY { say 'DESTROY' } }; my $a = A.new; END { say 'END' }; say 'done'"#, "done\nEND\n"),
	]

	@Test("a requested collection runs the destructors", arguments: DestructorProgramTests.runCases)
	func run(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let orderCases: [PrintedCase] = [
		// From the most derived class to the least, all of one object together.
		PrintedCase(#"my @l; class A { submethod DESTROY { @l.push('A') } }; class B is A { submethod DESTROY { @l.push('B') } }; class C is B { submethod DESTROY { @l.push('C') } }; sub drop() { C.new; Nil }; drop() for ^10; $*VM.request-garbage-collection; say @l.join.subst('CBA', '', :g) eq '', ' ', @l.elems >= 24"#, "True True\n"),
		PrintedCase(#"my @l; class P1 { submethod DESTROY { @l.push('P1') } }; class P2 { submethod DESTROY { @l.push('P2') } }; class PC is P1 is P2 { submethod DESTROY { @l.push('PC') } }; sub drop() { PC.new; Nil }; drop() for ^10; $*VM.request-garbage-collection; say @l.join.subst('PCP1P2', '', :g) eq '', ' ', @l.elems >= 24"#, "True True\n"),
		// A class without its own adds nothing.
		PrintedCase(#"my @l; class A { submethod DESTROY { @l.push('A') } }; class B is A { submethod DESTROY { @l.push('B') } }; class N is B { }; sub drop() { N.new; Nil }; drop() for ^10; $*VM.request-garbage-collection; say @l.join.subst('BA', '', :g) eq '', ' ', @l.elems >= 16"#, "True True\n"),
		// An inherited method runs once for every class that has it, a
		// submethod for its own class alone.
		PrintedCase(#"my @l; class MA { has $.n; method DESTROY { @l.push(self.^name ~ $!n) } }; class MB is MA { }; my $i = 0; sub drop() { MB.new(n => $i++); Nil }; drop() for ^10; $*VM.request-garbage-collection; say @l.elems >= 16, ' ', @l.Bag.values.unique.join, ' ', @l[0].substr(0, 2)"#, "True 2 MB\n"),
		PrintedCase(#"my @l; class SA { has $.n; submethod DESTROY { @l.push($!n) } }; class SB is SA { }; my $i = 0; sub drop() { SB.new(n => $i++); Nil }; drop() for ^10; $*VM.request-garbage-collection; say @l.elems >= 8, ' ', @l.Bag.values.unique.join"#, "True 1\n"),
		PrintedCase(#"my @l; class MA { method DESTROY { @l.push('MA') } }; class MD is MA { method DESTROY { @l.push('MD'); callsame } }; sub drop() { MD.new; Nil }; drop() for ^10; $*VM.request-garbage-collection; say @l.join.subst('MDMAMA', '', :g) eq '', ' ', @l.elems >= 24"#, "True True\n"),
		PrintedCase(#"my @l; role R { submethod DESTROY { @l.push('R') } }; class A does R { }; sub drop() { A.new; Nil }; drop() for ^10; $*VM.request-garbage-collection; say @l.unique.join, ' ', @l.elems >= 8"#, "R True\n"),
		// The class's own hides the one of the role.
		PrintedCase(#"my @l; role R { submethod DESTROY { @l.push('R') } }; class A does R { submethod DESTROY { @l.push('A') } }; sub drop() { A.new; Nil }; drop() for ^10; $*VM.request-garbage-collection; say @l.unique.join, ' ', @l.elems >= 8"#, "A True\n"),
		PrintedCase(#"my @l; role R { method DESTROY { @l.push('R') } }; class A does R { }; sub drop() { A.new; Nil }; drop() for ^10; $*VM.request-garbage-collection; say @l.unique.join"#, "R\n"),
	]

	@Test("which destructors run, and in what order", arguments: DestructorProgramTests.orderCases)
	func order(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let objectCases: [PrintedCase] = [
		PrintedCase(#"my $n = 0; class A { submethod DESTROY { $n++ } }; sub drop() { A.new.clone; Nil }; drop() for ^10; $*VM.request-garbage-collection; say $n >= 16, ' ', $n <= 20"#, "True True\n"),
		PrintedCase(#"my $n = 0; class A { submethod DESTROY { $n++ } }; sub drop() { A.CREATE; Nil }; drop() for ^10; $*VM.request-garbage-collection; say $n >= 8"#, "True\n"),
		PrintedCase(#"my $n = 0; class A { submethod BUILD { die 'no' }; submethod DESTROY { $n++ } }; sub drop() { try A.new; Nil }; drop() for ^10; $*VM.request-garbage-collection; say $n >= 8"#, "True\n"),
		PrintedCase(#"my $n = 0; class A is Mu { submethod DESTROY { $n++ } }; sub drop() { A.new; Nil }; drop() for ^10; $*VM.request-garbage-collection; say $n >= 8"#, "True\n"),
		PrintedCase(#"my $n = 0; class A is Array { submethod DESTROY { $n++ } }; sub drop() { A.new(1, 2); Nil }; drop() for ^10; $*VM.request-garbage-collection; say $n >= 8"#, "True\n"),
		PrintedCase(#"my $n = 0; class A is Hash { submethod DESTROY { $n++ } }; sub drop() { A.new((:a(1),)); Nil }; drop() for ^10; $*VM.request-garbage-collection; say $n >= 8"#, "True\n"),
		PrintedCase(#"my $n = 0; class A is Int { submethod DESTROY { $n++ } }; sub drop() { A.new(5); Nil }; drop() for ^10; $*VM.request-garbage-collection; say $n >= 8"#, "True\n"),
		PrintedCase(#"my $n = 0; class A is Str { submethod DESTROY { $n++ } }; sub drop() { A.new(:value<a>); Nil }; drop() for ^10; $*VM.request-garbage-collection; say $n >= 8"#, "True\n"),
		// Mixins: the type of the object decides.
		PrintedCase(#"my $n = 0; class A { submethod DESTROY { $n++ } }; sub drop() { my $o = A.new but role { has $.q }; Nil }; drop() for ^10; $*VM.request-garbage-collection; say $n >= 8"#, "True\n"),
		PrintedCase(#"my $n = 0; class P { }; role R { submethod DESTROY { $n++ } }; sub drop() { my $o = P.new but R; Nil }; drop() for ^10; $*VM.request-garbage-collection; say $n >= 8"#, "True\n"),
		PrintedCase(#"my $n = 0; class P { }; role R { submethod DESTROY { $n++ } }; sub drop() { my $o = P.new; $o does R; Nil }; drop() for ^10; $*VM.request-garbage-collection; say $n >= 8"#, "True\n"),
	]

	@Test("objects that have a destructor", arguments: DestructorProgramTests.objectCases)
	func objects(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let resurrectionCases: [PrintedCase] = [
		PrintedCase(#"my @saved; my %times; class A { has $.id; submethod DESTROY { %times{$!id}++; @saved.push(self) if %times{$!id} == 1 } }; sub drop($i) { A.new(:id($i)); Nil }; drop($_) for ^10; $*VM.request-garbage-collection; say @saved.elems >= 8; say so all(@saved.map({ .id ~~ Int }));@saved = (); for ^10 { $*VM.request-garbage-collection; my $x = [1, 2, 3] }; say %times.values.max"#, "True\nTrue\n1\n"),
	]

	@Test("a resurrected object is not destroyed twice", arguments: DestructorProgramTests.resurrectionCases)
	func resurrection(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [PrintedCase] = [
		PrintedCase(#"class A { submethod DESTROY { die 'bang' } }; sub drop() { A.new; Nil }; drop() for ^5; try { $*VM.request-garbage-collection; my $x = 1 }; say $!.message"#, "bang\n"),
		PrintedCase(#"class A { submethod DESTROY { die 'bang' } }; sub drop() { A.new; Nil }; drop() for ^5; { CATCH { default { say "caught {.message}" } }; $*VM.request-garbage-collection; my $x = 1 }; say 'on'"#, "caught bang\non\n"),
		// The other objects stay in the queue.
		PrintedCase(#"my $tries = 0; class B { submethod DESTROY { $tries++; die 'bang' } }; sub drop() { B.new; Nil }; drop() for ^10; for ^40 { CATCH { default { } }; $*VM.request-garbage-collection; my $x = 1 }; say $tries >= 8, ' ', $tries <= 10"#, "True True\n"),
		// The parents of the object whose destructor died are not run.
		PrintedCase(#"my @l; class P { submethod DESTROY { @l.push('P') } }; class C is P { submethod DESTROY { @l.push('C'); die 'in C' } }; sub drop() { C.new; Nil }; drop() for ^5; for ^20 { CATCH { default { } }; $*VM.request-garbage-collection; my $x = 1 }; say @l.unique.join"#, "C\n"),
		PrintedCase(#"class A { submethod DESTROY { fail 'soft' } }; sub drop() { A.new; Nil }; drop() for ^5; $*VM.request-garbage-collection; say 'went on'"#, "went on\n"),
		PrintedCase(#"class A { submethod DESTROY { warn 'careful' } }; sub drop() { A.new; Nil }; drop() for ^5; $*VM.request-garbage-collection; say 'went on'"#, "went on\n"),
	]

	@Test("an exception comes out in the code that was running", arguments: DestructorProgramTests.errorCases)
	func errors(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let uncaughtCases: [RaisedCase] = [
		RaisedCase(#"END { say 'END' }; class A { submethod DESTROY { die 'bang' } }; sub drop() { A.new; Nil }; drop() for ^5; $*VM.request-garbage-collection; my $x = 1; say 'not reached'"#, "X::AdHoc", "bang", printed: "END\n"),
	]

	@Test("an uncaught exception ends the program", arguments: DestructorProgramTests.uncaughtCases)
	func uncaught(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
