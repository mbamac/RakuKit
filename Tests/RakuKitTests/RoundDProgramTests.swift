// Programs of the round after the type stage rounds: the iterators that tell
// how much is left, a coercion on the parameter of a `for` arrow, the
// signature with an invocant written as `\SELF:`, a star that is changed in
// place, an index counted from the end on an empty variable, a type with
// parameters used as a value, `is rw` on an attribute of a class and of a
// role, the forms of the operators `^^`, `//` and `xor` that call a code, the
// error of `Bool.new`, `Lock`, a range too large to list, `combinations`,
// `Mu` as a topic, a clone with a hole, and the errors of `.Capture`.
//
// Expected values come from running the language, not from the code under
// test: each program was run in the reference with a time limit of 30
// seconds, in the directory `t/`, and the printed text is copied here. The
// two front-ends of the reference agree on all of them. Random choices are
// never compared: only how many came out and whether they lie in the range.

import RakuKit
import Testing

// MARK: Iterators

@Suite("Programs: skipping on an iterator")
struct IteratorSkipProgramTests {
	static let cases: [PrintedCase] = [
		// Both methods tell with 1 that the skip was done and with 0 that the end came first
		PrintedCase(
			"my $i = (1,2,3).iterator; say $i.skip-one; say $i.skip-at-least(1); say $i.skip-one; say $i.skip-one; say $i.skip-at-least(2)",
			"1\n1\n1\n0\n0\n"),
		PrintedCase(
			"my $i = (1,2,3,4).iterator; say $i.skip-at-least(3); say $i.pull-one; say $i.skip-at-least(3)",
			"1\n4\n0\n"),
		PrintedCase("my $j = (1..10).iterator; say $j.skip-one; say $j.skip-at-least(20); say $j.skip-one", "1\n0\n0\n"),
	]

	@Test("skip-one and skip-at-least give 1 when they skipped and 0 at the end", arguments: IteratorSkipProgramTests.cases)
	func skips(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: which iterators know how much is left")
struct IteratorForesightProgramTests {
	static let cases: [PrintedCase] = [
		// A list, a list made a list again and a reversed list know; an array variable and a gather do not
		PrintedCase(
			#"say (1,2,3).iterator.can("count-only").so; my @a = 1,2,3; say @a.iterator.can("count-only").so; say (1,2,3).list.iterator.can("count-only").so; say (1,2).reverse.iterator.can("count-only").so; say gather { take 1 }.iterator.can("count-only").so"#,
			"True\nFalse\nTrue\nTrue\nFalse\n"),
		PrintedCase("my $i = (1,2,3).iterator; $i.pull-one; say $i.count-only; say $i.bool-only", "2\nTrue\n"),
	]

	@Test("the iterator of a whole list counts what is left, that of an array does not", arguments: IteratorForesightProgramTests.cases)
	func foresight(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

// MARK: Parameters and signatures

@Suite("Programs: a failed coercion on the parameter of a for arrow")
struct ArrowCoercionFailureProgramTests {
	static let cases: [PrintedCase] = [
		// The loop does not throw: the parameter holds a Failure that throws when it is used
		PrintedCase(#"for "x" -> Int() $z { say $z.^name; say $z.defined }; say "alive""#, "Failure\nFalse\nalive\n"),
		PrintedCase(#"for "x" -> Int() $z { try $z + 1; say $!.^name }"#, "X::Str::Numeric\n"),
		PrintedCase(#"sub f(Int() $z) { $z.^name }; say f("x")"#, "Failure\n"),
	]

	@Test("a value that cannot be coerced reaches the body as a Failure", arguments: ArrowCoercionFailureProgramTests.cases)
	func failures(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the invocant of a signature literal")
struct SignatureInvocantProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $s = :(\SELF: $a, :$b); say $s.^name; try $s.Capture; say $!.^name"#, "Signature\nX::Cannot::Capture\n"),
		PrintedCase(#"try :(\SELF: $a).Capture; say $!.^name"#, "X::Cannot::Capture\n"),
	]

	@Test("a signature with \\SELF: compiles and is not a Capture", arguments: SignatureInvocantProgramTests.cases)
	func literals(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

// MARK: Stars and indexes

@Suite("Programs: a star that changes its argument")
struct StarChangesArgumentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my $x = 1; my $c = *++; say $c($x); say $x", "1\n2\n"),
		PrintedCase("my $y = 5; my $d = ++*; say $d($y); say $y", "6\n6\n"),
		// A star on the right of a smartmatch gets the variable, not its value
		PrintedCase("my $foo = 5; say $foo ~~ (* =:= $foo); say $foo ~~ (* =:= 6)", "True\nFalse\n"),
		// A star that only reads still works on values
		PrintedCase("say (1,2,3).map(* + 1).raku", "(2, 3, 4).Seq\n"),
	]

	@Test("the parameter of a code made of stars is the container of the argument", arguments: StarChangesArgumentProgramTests.cases)
	func stars(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: an index from the end on an empty variable")
struct EmptyVariableEndIndexProgramTests {
	static let cases: [PrintedCase] = [
		// A variable that holds nothing has no elements for a code that counts from the end
		PrintedCase("my %h; %h<a>[*-0] = 42; say %h.raku", "{:a($[42])}\n"),
		PrintedCase("my $s; $s[*+1] = 3; say $s.raku", "$[Any, 3]\n"),
		PrintedCase("my $u; $u[*-0] = 1; say $u.raku", "$[1]\n"),
		PrintedCase("my @e; @e[*-0] = 9; say @e.raku", "[9]\n"),
		// A variable that holds an array has its own elements
		PrintedCase("my $v = [5,6]; $v[*-0] = 7; say $v.raku", "$[5, 6, 7]\n"),
		// Reading from the end of nothing gives the type
		PrintedCase("my $t; say $t[*-1].raku", "Any\n"),
	]

	@Test("[*-0] counts the elements of what the variable holds", arguments: EmptyVariableEndIndexProgramTests.cases)
	func indexes(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

// MARK: Types as values

@Suite("Programs: a Hash with parameters as a value, and the names of typed containers")
struct ParameterizedContainerProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say Hash[Int, Str].^name; say Hash[Num:D,Str:D].^name", "Hash[Int,Str]\nHash[Num:D,Str:D]\n"),
		PrintedCase(
			#"my $h = Hash[Int, Str].new; $h{"a"} = 1; say $h.keys.map(*.^name).raku; my $t = Hash[Int,Str]; say $t.new.^name"#,
			"(\"Str\",).Seq\nHash[Int,Str]\n"),
		PrintedCase(
			"say Array[Str:D].^name; say Array[Str:D].new(\"a\").^name; my Int @a; say @a.^name; my Str:D @b; say @b.^name; my Str %h; say %h.^name",
			"Array[Str:D]\nArray[Str:D]\nArray[Int]\nArray[Str:D]\nHash[Str]\n"),
	]

	@Test("the key type and the element type are in the name", arguments: ParameterizedContainerProgramTests.cases)
	func names(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

// MARK: is rw on an attribute

@Suite("Programs: is rw on an attribute")
struct AttributeRwProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"class C { has $.a is rw; }; my $c = C.new(a => 1); $c.a++; say $c.a; $c.a = 10; say $c.a; $c.a += 5; say $c.a",
			"2\n10\n15\n"),
		// A role gives the accessor to the class that does it
		PrintedCase(
			"role R { has $.a is rw; }; class D does R { }; my $d = D.new(a => 1); $d.a++; $d.a = $d.a * 3; say $d.a",
			"6\n"),
		// An assignment through the accessor is checked like one inside the class
		PrintedCase(
			#"class C { has Int $.a is rw; }; my $c = C.new(a => 1); try $c.a = "x"; say $!.^name; say $c.a; $c.a = 7; say $c.a"#,
			"X::TypeCheck::Assignment\n1\n7\n"),
		PrintedCase(
			"class C { has Int $.a is rw where * > 0 = 3; }; my $c = C.new; try $c.a = -5; say $!.^name; say $c.a; $c.a = 8; say $c.a",
			"X::TypeCheck::Assignment\n3\n8\n"),
		PrintedCase(
			"role R { has Int $.a is rw where * > 0 = 3; }; class D does R { }; my $d = D.new; try $d.a = -1; say $d.a; say $!.^name; $d.a = 4; say $d.a",
			"3\nX::TypeCheck::Assignment\n4\n"),
		// Nil gives the default back, whatever the order of the traits
		PrintedCase(
			"class C { has Int $.a is rw is default(5); }; my $c = C.new(a => 7); $c.a = Nil; say $c.a",
			"5\n"),
		PrintedCase(
			"class C { has $.a is rw is default(5); has $.b is default(6) is rw; has Int $.c is rw is default(7); has Int $.d is default(8) is rw; }; my $c = C.new(a=>1,b=>2,c=>3,d=>4); $c.a = Nil; $c.b = Nil; $c.c = Nil; $c.d = Nil; say $c.a, $c.b, $c.c, $c.d",
			"5678\n"),
		// Without the trait the accessor gives the value only
		PrintedCase("class C { has $.a; }; my $c = C.new(a => 1); try $c.a = 5; say $!.^name; say $c.a", "X::Assignment::RO\n1\n"),
		// The sigils @ and % take the trait and behave as they do without it
		PrintedCase(
			"class C { has @.a is rw; has %.h is rw; }; my $c = C.new; $c.a = 1,2; $c.h = a => 1; say $c.a.raku; say $c.h.raku",
			"[1, 2]\n{:a(1)}\n"),
	]

	@Test("the accessor gives the container, so the caller can assign to it", arguments: AttributeRwProgramTests.cases)
	func accessors(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("the same trait twice and an attribute without an accessor are noted, and the program runs")
	func notes() throws {
		let twice = try CollectedInterpreter()
		let first = twice.run("class C { has $.a is rw is rw; }; say C.new(a => 2).a")
		#expect(first.error == nil, "\(String(describing: first.error))")
		#expect(first.printed == "2\n")
		#expect(twice.errors.text.contains("Duplicate 'is rw' trait"), "\(twice.errors.text.debugDescription)")

		let useless = try CollectedInterpreter()
		let second = useless.run("class C { has $!a is rw; method m { 5 } }; say C.new.m")
		#expect(second.error == nil, "\(String(describing: second.error))")
		#expect(second.printed == "5\n")
		#expect(useless.errors.text.contains("useless use of 'is rw' on $!a"), "\(useless.errors.text.debugDescription)")

		let quiet = try CollectedInterpreter()
		_ = quiet.run("class C { has $.a is rw is default(5); }; say C.new.a")
		#expect(quiet.errors.text.isEmpty, "\(quiet.errors.text.debugDescription)")
	}
}

// MARK: Operators that call a code

@Suite("Programs: the procedure forms of ^^, //, || and && with a code as an operand")
struct OperatorFormCodeOperandProgramTests {
	static let cases: [PrintedCase] = [
		// The code is called when the result depends on it, and not before
		PrintedCase(
			#"say infix:<^^>(Any, sub { 42 }); say infix:<||>(1, sub { say "called"; 2 }); say infix:<&&>(0, sub { say "called"; 2 }); say infix:<//>(Any, sub { 7 }); say infix:<xor>(0, sub { 9 })"#,
			"42\n1\n0\n7\n9\n"),
		PrintedCase(
			#"say infix:<||>(1, sub { say "called"; 2 }); say infix:<//>(5, sub { say "called"; 2 }); say infix:<&&>(1, sub { 8 }); say infix:<xor>(1, sub { 0 })"#,
			"1\n5\n8\n1\n"),
		// The code is called without arguments
		PrintedCase(
			"try infix:<^^>(0, -> $a { 5 }); say $!.^name; say $!.message.lines[0]",
			"X::AdHoc\nToo few positionals passed; expected 1 argument but got 0\n"),
	]

	@Test("a code operand is called without arguments when its turn comes", arguments: OperatorFormCodeOperandProgramTests.cases)
	func operands(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

// MARK: Library forms

@Suite("Programs: Bool.new, Lock and Proxy")
struct BoolLockProxyProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"try Bool.new; say $!.^name; say $!.type.^name; try True.new; say $!.^name",
			"X::Constructor::BadType\nBool\nX::Constructor::BadType\n"),
		PrintedCase(
			"say Lock.new.protect({ 42 }); my $l = Lock.new; say $l.lock.^name; say $l.unlock.^name; say $l.protect({ $l.protect({ 7 }) }); try Lock.lock; say $!.^name; try $l.protect(5); say $!.^name; say Lock.new.raku",
			"42\nLock\nLock\n7\nX::Parameter::InvalidConcreteness\nX::Multi::NoMatch\nLock.new\n"),
		PrintedCase(
			"my Proxy $x; say $x.^name; say $x ~~ Proxy; say Proxy.^name; say Proxy.defined",
			"Proxy\nTrue\nProxy\nFalse\n"),
	]

	@Test("a Bool cannot be made, a Lock runs a code, Proxy is a type", arguments: BoolLockProxyProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: choosing from a range too large to list")
struct LargeRangeChoiceProgramTests {
	/// Only how many values came out and whether each lies in the range is compared.
	static let cases: [PrintedCase] = [
		PrintedCase(
			"my $lo = 1 +< 125; my $hi = 1 +< 126 - 1; my $r = $lo..$hi; my @p = $r.pick(3); say @p.elems; say @p.map({ $lo <= $_ && $_ <= $hi }).join(\",\"); say @p.Set.elems; my @q = $r.roll(4); say @q.elems; say @q.map({ $lo <= $_ && $_ <= $hi }).join(\",\"); say $r.roll.^name; say $r.pick.^name",
			"3\nTrue,True,True\n3\n4\nTrue,True,True,True\nInt\nInt\n"),
		PrintedCase(
			"my $r = (1 +< 125)..(1 +< 126 - 1); say $r.pick(42).elems; say $r.roll(42).elems; say $r.roll(*).head(3).elems; say ($r.roll xx *).head(3).elems",
			"42\n42\n3\n3\n"),
		// An empty range gives nothing
		PrintedCase("my $e = (1+<70)..^(1+<70); say $e.roll.raku; say $e.pick(2).raku", "Nil\n().Seq\n"),
	]

	@Test("pick and roll do not list the range", arguments: LargeRangeChoiceProgramTests.cases)
	func choices(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: roll without end on a range")
struct EndlessRollProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (1..5).roll(*).head(3).elems; say (1..5).roll(*).is-lazy", "3\nTrue\n"),
		PrintedCase(
			"say (1..6).roll(*).head(5).map({ 1 <= $_ && $_ <= 6 }).join(\",\")",
			"True,True,True,True,True\n"),
	]

	@Test("roll(*) is a lazy list of values from the range", arguments: EndlessRollProgramTests.cases)
	func rolls(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: combinations")
struct CombinationsProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (1,2,3).combinations.raku", "((), (1,), (2,), (3,), (1, 2), (1, 3), (2, 3), (1, 2, 3)).Seq\n"),
		PrintedCase("say (1,2,3).combinations(2).raku", "((1, 2), (1, 3), (2, 3)).Seq\n"),
		PrintedCase("say (1,2,3).combinations(0).raku", "((),).Seq\n"),
		// A size out of 0..n gives nothing
		PrintedCase("say (1,2,3).combinations(5).raku; say (1,2,3).combinations(-1).raku", "().Seq\n().Seq\n"),
		PrintedCase("say (1,2,3).combinations(1..2).raku", "((1,), (2,), (3,), (1, 2), (1, 3), (2, 3)).Seq\n"),
		PrintedCase("say (1,2,3).combinations(2..*).raku", "((1, 2), (1, 3), (2, 3), (1, 2, 3)).Seq\n"),
		PrintedCase(#"say (1,2,3).combinations("2").raku"#, "((1, 2), (1, 3), (2, 3)).Seq\n"),
		PrintedCase("say ().combinations.raku", "((),).Seq\n"),
	]

	@Test("the size is a number, a string or a range", arguments: CombinationsProgramTests.cases)
	func combinations(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: Mu as a topic, and the clone of an array with a hole")
struct MuTopicAndCloneProgramTests {
	static let cases: [PrintedCase] = [
		// The type Mu accepts the instance of Mu, and nothing else does
		PrintedCase(
			"say (Mu ~~ Mu.new); say (Any ~~ Mu.new); my $m = Mu.new; say $m ~~ $m; say (Mu.new ~~ Mu.new)",
			"True\nFalse\nTrue\nFalse\n"),
		// A clone keeps the hole, a new array made of the clone does not
		PrintedCase(
			"my @a = 1,2,3; @a[1]:delete; my @b := @a.clone; say @b[1]:exists; say @b[0]:exists; my @c = @a.clone; say @c[1]:exists; say @b.elems; say @a[1]:exists",
			"False\nTrue\nTrue\n3\nFalse\n"),
	]

	@Test("Mu ~~ Mu.new is true, and a bound clone has the same holes", arguments: MuTopicAndCloneProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: .Capture of a Signature and of a Version")
struct CaptureRefusalProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("try :($a, :$b).Capture; say $!.^name", "X::Cannot::Capture\n"),
		PrintedCase("try (v42).Capture; say $!.^name; try (v1.2).Capture; say $!.^name", "X::Cannot::Capture\nX::Cannot::Capture\n"),
		PrintedCase("say v42.^name; say :($a).^name", "Version\nSignature\n"),
	]

	@Test("they cannot be unpacked", arguments: CaptureRefusalProgramTests.cases)
	func refusals(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
