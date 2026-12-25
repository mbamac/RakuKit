// The order of object construction as whole programs: the plan walks the MRO
// from the least derived class, each class finishing before the next one
// starts; inside a class named arguments or `BUILD`, then the required
// attributes, the defaults and `TWEAK`. Also the way there (`new`, `bless`,
// `BUILDALL`, `CREATE`) and what counts as a value already given.
//
// Expected values come from running the language, except that here a native
// attribute given zero keeps the zero.

import RakuKit
import Testing

@Suite("Programs: the order of construction")
struct ConstructionOrderProgramTests {
	static let orderCases: [PrintedCase] = [
		PrintedCase(#"my @l; class A { has $.a = do { @l.push('A.a'); 1 }; submethod TWEAK { @l.push('A.TWEAK') } }; class B is A { has $.b = do { @l.push('B.b'); 3 }; submethod BUILD { @l.push('B.BUILD') }; submethod TWEAK { @l.push('B.TWEAK') } }; class C is B { has $.c = do { @l.push('C.c'); 4 }; submethod TWEAK { @l.push('C.TWEAK') } }; C.new; say @l.join(' ')"#, "A.a A.TWEAK B.BUILD B.b B.TWEAK C.c C.TWEAK\n"),
		// With several parents the order is the reverse of the MRO.
		PrintedCase(#"my @l; class A1 { submethod BUILD { @l.push('A1') } }; class A2 { submethod BUILD { @l.push('A2') } }; class C is A1 is A2 { submethod BUILD { @l.push('C') } }; class G is C { submethod BUILD { @l.push('G') } }; G.new; say @l.join(' ')"#, "A2 A1 C G\n"),
		PrintedCase(#"my @l; class R0 { submethod TWEAK { @l.push('R0') } }; class L1 is R0 { submethod TWEAK { @l.push('L1') } }; class L2 is R0 { submethod TWEAK { @l.push('L2') } }; class D is L1 is L2 { submethod TWEAK { @l.push('D') } }; D.new; say @l.join(' ')"#, "R0 L2 L1 D\n"),
		PrintedCase(#"my @l; class P { has $.p = do { @l.push('p'); 1 }; submethod TWEAK { @l.push('P') } }; class A is P { has $.a = do { @l.push('a'); 2 }; submethod TWEAK { @l.push('A') } }; A.bless; say @l.join(' ')"#, "p P a A\n"),
	]

	@Test("each class is built in full before the next one", arguments: ConstructionOrderProgramTests.orderCases)
	func order(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let entryCases: [PrintedCase] = [
		// `new` calls `bless`, which is a method a class may have its own of.
		PrintedCase(#"my @l; class A { has $.x; method new(|c) { @l.push('new'); callsame }; method bless(|c) { @l.push('bless'); callsame }; submethod TWEAK { @l.push('TWEAK') } }; A.new(:x(1)); say @l.join(' ')"#, "new bless TWEAK\n"),
		// An own `BUILDALL` or `CREATE` is not called by `new` and `bless`.
		PrintedCase(#"my @l; class A { has $.x; method BUILDALL(|c) { @l.push('B'); callsame } }; say A.new(:x(1)).x, A.bless(:x(2)).x, @l.elems"#, "120\n"),
		PrintedCase(#"class A { has $.x = 5; method bless(*%h) { self.CREATE.BUILDALL(Empty, %h) } }; say A.new(:x(1)).x, A.new.x"#, "15\n"),
		PrintedCase(#"class A { has $.x = 5; has @.y = 1, 2; method make(*%h) { self.CREATE.BUILDALL([], %h) } }; say A.make(:x(1)).raku; say A.make.raku"#, "A.new(x => 1, y => [1, 2])\nA.new(x => 5, y => [1, 2])\n"),
		// `CREATE` alone leaves every attribute empty.
		PrintedCase(#"class A { has $.x = 5; has @.y = 1, 2 }; say A.CREATE.raku; say A.CREATE.x.raku, ' ', A.CREATE.y.raku"#, "A.new(x => Any, y => [])\nAny []\n"),
		// On an object `new` and `bless` act as on its type and copy nothing.
		PrintedCase(#"class A { has $.x = 5; method m { self.bless(:x(9)) } }; say A.new.m.x, A.m.x, A.new(:x(1)).new.x, A.new(:x(1)).bless.x"#, "9955\n"),
		PrintedCase(#"class A { has $.x }; say A.bless(:x(3)).x; say Mu.bless.^name"#, "3\nMu\n"),
	]

	@Test("new, bless, BUILDALL and CREATE", arguments: ConstructionOrderProgramTests.entryCases)
	func entry(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let assignedCases: [PrintedCase] = [
		// Whatever was written, also `Nil` or `Any`, keeps the default away.
		PrintedCase(#"class A { has $.x = 7 }; say A.new(:x(Nil)).x.raku, ' ', A.new(:x(Any)).x.raku, ' ', A.new(:x(Mu)).x.raku, ' ', A.new(:!x).x"#, "Any Any Mu False\n"),
		PrintedCase(#"class A { has $.x = 7; submethod BUILD(:$!x) { } }; say A.new.x.raku, ' ', A.new(:x(2)).x"#, "Any 2\n"),
		PrintedCase(#"class A { has $.x = 7; submethod BUILD(:$x) { $!x = $x } }; say A.new.x.raku, ' ', A.new(:x(2)).x"#, "Any 2\n"),
		PrintedCase(#"class A { has $.x = 7; submethod BUILD(:$x) { $!x = $x if $x } }; say A.new.x, ' ', A.new(:x(2)).x"#, "7 2\n"),
		PrintedCase(#"class A { has $.x = 7; submethod BUILD { $!x = Nil } }; say A.new.x.raku"#, "Any\n"),
		// Reading is not writing, and an own BUILD ignores the named arguments.
		PrintedCase(#"class A { has $.x = 7; submethod BUILD { $!x } }; say A.new(:x(2)).x"#, "7\n"),
		PrintedCase(#"class A { has @.x = 1, 2; submethod BUILD(:@!x) { } }; say A.new.x.raku, ' ', A.new(:x(3, 4)).x.raku"#, "[] [3, 4]\n"),
		PrintedCase(#"class A { has @.x = 1, 2; submethod BUILD { @!x = () } }; say A.new.x.raku"#, "[]\n"),
		PrintedCase(#"class A { has @.x = 1, 2; submethod BUILD { @!x.push: 5 } }; say A.new.x.raku"#, "[5]\n"),
		PrintedCase(#"class A { has %.x = a => 1; submethod BUILD(:%!x) { } }; say A.new.x.raku, ' ', A.new(:x{:b(2)}).x.raku"#, "{} {:b(2)}\n"),
		PrintedCase(#"class A { has int $.x = 7; submethod BUILD { $!x = 0 } }; say A.new.x"#, "0\n"),
		PrintedCase(#"class A { has int $.x = 7 }; say A.new(:x(0)).x, ' ', A.new.x"#, "0 7\n"),
		PrintedCase(#"class A { has num $.n = 2e0; has str $.s = "d" }; my $a = A.new(:n(0e0), :s('')); say $a.n, ' [', $a.s, ']'"#, "0 []\n"),
	]

	@Test("an attribute that was written keeps what was written", arguments: ConstructionOrderProgramTests.assignedCases)
	func assigned(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
