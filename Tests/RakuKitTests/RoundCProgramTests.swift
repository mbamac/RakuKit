// Programs of the last rounds of the type stage: the parentheses around a
// container, an index on `Mu`, an open slice of a string, the iterators that
// know their length, `my method` outside a class, a star that is called, the
// traits `is default` and `where` of an attribute, `Nil` that cannot be
// assigned to, a coercion on the parameter of a `for` arrow, the name of an
// array, a call that can never work inside `EVAL`, `Pair.invert` of a hash
// and a set, and `X::Item`.
//
// Expected values come from running the language, not from the code under
// test: each program was run in the reference with a time limit of 30
// seconds, in the directory `t/`, and the printed text is copied here. The
// default front-end is followed.

import RakuKit
import Testing

@Suite("Programs: parentheses around a container")
struct ContainerParenthesesProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"my $x = 5; say ($x).raku; say (${a => 1}).raku; my @a = 1, 2; say ((@a)).raku; say ($x).VAR.^name",
			"5\n${:a(1)}\n[1, 2]\nScalar\n"),
	]

	@Test("parentheses do not hide a container from a method that asks for it", arguments: ContainerParenthesesProgramTests.cases)
	func parentheses(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: an index on the type Mu")
struct MuSubscriptProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"try Mu.{"a"}; say $!.^name; try Mu.[0]; say $!.^name; my Mu $m; try $m[0]; say $!.^name"#,
			"X::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\n"),
		PrintedCase(
			#"try Mu.{"a"}; say $!.message.lines[0]; try Mu.[0]; say $!.message.lines[0]"#,
			"Cannot resolve caller postcircumfix:<{ }>(Mu:U, Str:D); none of these signatures matches:\n"
				+ "Cannot resolve caller postcircumfix:<[ ]>((Mu), 0); none of these signatures matches:\n"),
		// A type under Any still answers an index with its undefined self
		PrintedCase(#"my $x; say $x{"a"}.raku; say Any.[0].raku"#, "Any\nAny\n"),
	]

	@Test("only Mu refuses an index, with the error of a call that fits nothing", arguments: MuSubscriptProgramTests.cases)
	func indexes(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: an open slice of a string and of a number")
struct OpenSliceProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"try "foo"[2..*]; say $!.^name; say "foo"[0..*].raku; say 42[0..*].raku; say (1,2)[5..*].raku; try "foo"[1..*]; say $!.^name"#,
			"X::OutOfRange\n(\"foo\",)\n(42,)\n()\nX::OutOfRange\n"),
		PrintedCase(#"try "foo"[2..*]; say $!.message"#, "Index out of range. Is: 2, should be in 0..0\n"),
	]

	@Test("an open slice of one thing keeps the index that has no element", arguments: OpenSliceProgramTests.cases)
	func slices(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: iterators that know their length")
struct PredictiveIteratorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"my $i = (1..5).iterator; say $i.count-only; $i.pull-one; $i.pull-one; say $i.count-only; say $i.bool-only; say ("a".."e").iterator.count-only; say (1..0).iterator.bool-only; say (1^..^5).iterator.count-only"#,
			"5\n3\nTrue\n5\nFalse\n3\n"),
		PrintedCase(
			#"say (1..*).iterator.can("count-only").so; say (1.5..4).iterator.can("count-only").so; say (1..5).iterator.can("count-only").so"#,
			"False\nTrue\nTrue\n"),
		// After the end there is nothing left
		PrintedCase("my $i = (1..2).iterator; $i.pull-one; $i.pull-one; $i.pull-one; say $i.count-only; say $i.bool-only", "0\nFalse\n"),
	]

	@Test("the iterator of a range with an end counts what is left without taking it", arguments: PredictiveIteratorProgramTests.cases)
	func counts(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: a lexical method and a star that is called")
struct LexicalMethodAndStarCallProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("{ my method m { 42 }; say &m.^name; say &m.name }", "Method\nm\n"),
		PrintedCase("sub f { my method m { self.^name }; say &m(5) }; f()", "Int\n"),
		PrintedCase(
			"try { *(42) }; say $!.^name; say $!.typename; say $!.method",
			"X::Method::NotFound\nWhatever\nCALL-ME\n"),
	]

	@Test("a method with my is a value in its block, and a star has no call", arguments: LexicalMethodAndStarCallProgramTests.cases)
	func methods(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: is default and where on an attribute")
struct AttributeConditionProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("class C { has $.a is default(5); }; say C.new.a", "5\n"),
		PrintedCase("class C { has $.a is default(5) is rw; }; my $c = C.new(a => 7); $c.a = Nil; say $c.a", "5\n"),
		PrintedCase(
			"class C { has Int $.a where * > 0 = 3; }; say C.new.a; try C.new(a => -1); say $!.^name; say C.new(a => 4).a",
			"3\nX::TypeCheck::Assignment\n4\n"),
		PrintedCase(
			"class C { has Int $.a is rw where * > 0 = 3; }; my $c = C.new; try $c.a = -5; say $!.^name; say $c.a",
			"X::TypeCheck::Assignment\n3\n"),
		PrintedCase("class C { has $.a is default(5) where * > 0; }; say C.new.a", "5\n"),
		PrintedCase("role R { has $.a is default(9); }; class D does R { }; say D.new.a", "9\n"),
	]

	@Test("the default of an attribute and its condition work alone and together", arguments: AttributeConditionProgramTests.cases)
	func attributes(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: Nil that cannot be assigned to")
struct NilAssignProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"try Nil.ASSIGN-KEY("a", 1); say $!.^name; try Nil.ASSIGN-POS(0, 1); say $!.^name"#, "X::Assignment::RO\nX::Assignment::RO\n"),
	]

	@Test("assigning to an element of Nil is an assignment to a read-only value", arguments: NilAssignProgramTests.cases)
	func assignments(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: a coercion on the parameter of a for arrow")
struct ArrowCoercionProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"for "3", "4" -> Int() $x { say $x.^name; say $x + 1 }; for 5 -> Int(Str) $y { say $y }"#,
			"Int\n4\nInt\n5\n5\n"),
	]

	@Test("the value is coerced before the loop sees it", arguments: ArrowCoercionProgramTests.cases)
	func coercions(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the name of an array or a hash")
struct ContainerNameProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my @a; my %h; say @a.VAR.name; say %h.VAR.name; say @a.VAR.^name", "@a\n%h\nArray\n"),
	]

	@Test("VAR.name of a variable with a sigil gives the name with the sigil", arguments: ContainerNameProgramTests.cases)
	func names(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: a call that can never work in the text of EVAL")
struct NeverWorkingEvalProgramTests {
	static let cases: [PrintedCase] = [
		// The type of the argument is wrong, so the error comes before the first statement runs
		PrintedCase(
			#"my $n = 0; try EVAL q|$n = 1; sub f(Int $x where * > 0) { 1 }; f("a")|; say $n; say $! ~~ X::TypeCheck::Argument"#,
			"0\nTrue\n"),
		PrintedCase(#"my $n = 0; try EVAL q|$n = 1; sub f(Int $x where * > 0) { 1 }; f(5)|; say $n"#, "1\n"),
		// A coercion may turn the argument into the type, so the call is not refused in advance
		PrintedCase(
			#"my $n = 0; try EVAL q|$n = 1; sub f(Int() $x where * > 0) { 1 }; f("a")|; say $n; say $!.^name"#,
			"1\nX::Str::Numeric\n"),
	]

	@Test("a condition on a parameter does not hide a wrong type", arguments: NeverWorkingEvalProgramTests.cases)
	func evals(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: invert of a pair with a hash or a set")
struct PairInvertValueProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"say (a => {b => 1}).invert.raku; say (a => set(1)).invert.raku; say (a => (1..2)).invert.raku; say (a => ()).invert.raku; say (a => [1, [2, 3]]).invert.raku"#,
			"((:b(1)) => \"a\",).Seq\n(Set.new(1) => \"a\",).Seq\n(1 => \"a\", 2 => \"a\").Seq\n().Seq\n(1 => \"a\", [2, 3] => \"a\").Seq\n"),
		PrintedCase("say (a => (1, 2)).invert.elems; say (a => (1, 2)).invert.^name", "2\nSeq\n"),
		PrintedCase(#"say (a => List).invert.raku"#, "((List) => \"a\",).Seq\n"),
	]

	@Test("a hash or a set as the value stays one key, a list gives a pair for each element", arguments: PairInvertValueProgramTests.cases)
	func inverts(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the error X::Item")
struct ItemErrorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"say X::Item.new(aggregate => [], index => Inf).message; say X::Item.new(aggregate => (1,), index => NaN).message; say X::Item.new(aggregate => [], index => Inf) ~~ Exception",
			"Cannot index Array with Inf\nCannot index List with NaN\nTrue\n"),
	]

	@Test("the message names the type of the aggregate and the index", arguments: ItemErrorProgramTests.cases)
	func messages(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
