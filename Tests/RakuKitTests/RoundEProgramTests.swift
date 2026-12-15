// Programs of the round after the iterator and reduction rounds: an index
// from the end on a variable that is still empty, the reductions of operators
// that leave an operand uncomputed when the operand is a code of stars, the
// assignment to an element of a list that cannot be changed, a narrowed type
// as a value and as the parameter of a role, the iterator of a range turned
// into a list, an adverb after a subscript under a prefix operator, a star
// before `.&`, and the forms of the library that came with the same rounds
// (`Lock`, `Range.rand`, `.Range` of a type, `.Capture`, `Exception.fail`,
// `Range.min` and `.max` with an adverb, `Attribute` and `Regex` as type
// objects, `Pair.clone`, `.flat`, `Range.keys`).
//
// Expected values come from running the language, not from the code under
// test: each program was run in the reference with a time limit of 20
// seconds, in a directory under `t/`, and the printed text is copied here.
// The programs and the logs are kept in `t/agents/test-writer/runda-E/`
// (`cases.txt`, `cases2.txt`; `run-lines.sh` runs them). Where the two
// front-ends of the reference differ, the default one decides: the old
// front-end does not call the code of stars in `[or] 0, *+1` and
// `[||] (0, *+1)`, and writes `Array[Rat:D][Rat:D]` for an array of a
// narrowed type in a role. Random choices are never compared: only whether
// the value lies in the range.

import RakuKit
import Testing

// MARK: Stars and reductions

@Suite("Programs: an index from the end on a variable that is still empty")
struct EmptyVariableEndIndexRoundEProgramTests {
	static let cases: [PrintedCase] = [
		// The element is made when the code counts from the end of nothing
		PrintedCase("my %h; %h<a>[*+1] = 42; say %h.raku", "{:a($[Any, 42])}\n"),
		PrintedCase("my @a; @a[0][*-0] = 1; say @a.raku", "[[1],]\n"),
		PrintedCase("my %h; %h<a><b>[*-0] = 1; say %h.raku", "{:a(${:b($[1])})}\n"),
		PrintedCase("my $u; $u[*-0] = 1; say $u.raku", "$[1]\n"),
		// A read makes nothing: the hash stays empty
		PrintedCase("my %h; say %h<a>[*-1].raku; say %h.raku", "Any\n{}\n"),
	]

	@Test("an index counted from the end of an empty variable counts nothing", arguments: EmptyVariableEndIndexRoundEProgramTests.cases)
	func emptyVariable(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: a reduction with a code of stars as an operand")
struct ReductionStarCodeProgramTests {
	static let cases: [PrintedCase] = [
		// The code of stars after the first operand is a value, not called
		PrintedCase("say ([||] 0, *+1).WHAT", "(WhateverCode)\n"),
		PrintedCase("say ([&&] 1, *+1).WHAT", "(WhateverCode)\n"),
		PrintedCase("say ([//] Any, *+1).WHAT", "(WhateverCode)\n"),
		PrintedCase("say ([||] 0, 0, *+1).WHAT", "(WhateverCode)\n"),
		PrintedCase("say ([||] (0, *+1)).WHAT", "(WhateverCode)\n"),
		PrintedCase("say ([or] 0, *+1).WHAT", "(WhateverCode)\n"),
		// The operator that does not leave the operand out calls it as a procedure and fails
		PrintedCase("try { [^^] 0, *+1 }; say $!.^name; say $!.message", "X::AdHoc\nToo few positionals passed; expected 1 argument but got 0\n"),
	]

	@Test("a code of stars in a reduction of a short-circuit operator is the value of the reduction", arguments: ReductionStarCodeProgramTests.cases)
	func starCode(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: a star before .&")
struct StarInvocantAmpersandProgramTests {
	static let cases: [PrintedCase] = [
		// A block called with the star as the first argument is code of one parameter
		PrintedCase("my $f = *.&{ $_ ~ 'one' }; say $f('foo'); say $f.WHAT; say $f.arity", "fooone\n(WhateverCode)\n1\n"),
		PrintedCase("my $f = *.&{ $^a ~ $^b }(\"x\"); say $f.arity; say $f('foo')", "1\nfoox\n"),
		PrintedCase("sub f($x) { $x * 2 }; say (*.&(&f))(4); say (*.&(&f)).WHAT", "8\n(WhateverCode)\n"),
		// The code in the parentheses is a value, so it adds no parameter
		PrintedCase("my $f = *.&(*.tc); say $f.arity; say $f('foo')", "1\nFoo\n"),
		PrintedCase("say (*.&(* + *)(2))(1)", "3\n"),
		// Another star in the expression adds a parameter
		PrintedCase("my $f = *.&{ $_ + 1 } + *; say $f.arity; say $f(1, 2)", "2\n4\n"),
		// A star in the arguments is a value
		PrintedCase("say 5.&{ $^a ~ $^b.WHAT.gist }(*); say (*.&{ $^a ~ $^b.WHAT.gist }(*))(1)", "5(Whatever)\n1(Whatever)\n"),
		// A value before the ampersand is an invocant as in a method call
		PrintedCase("say 3.&(* + 1)", "4\n"),
		// One code serves the whole chain
		PrintedCase(
			#"say (*.uc.&{ $^a ~ $^b ~ $^c }("one", "two").flip.&(*.tc).&flip)("foo")"#,
			"FOOonetwO\n"),
		// A code of stars before the ampersand is merged into the one code
		PrintedCase("say ((* + 1).&{ $_.WHAT.gist }).WHAT", "(WhateverCode)\n"),
	]

	@Test("the term in front of .& is taken as the invocant, the called code and the arguments stay values", arguments: StarInvocantAmpersandProgramTests.cases)
	func invocant(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: iterators of lists made by a map and a grep")
struct MapIteratorForesightProgramTests {
	static let cases: [PrintedCase] = [
		// The result of a map and of a grep is a sequence with a producer behind it
		PrintedCase(
			"say (1,2,3).map(* + 1).iterator.can('count-only').so; say (1,2,3).grep(* > 1).iterator.can('count-only').so",
			"False\nFalse\n"),
	]

	@Test("the iterator of a map or a grep does not tell how much is left", arguments: MapIteratorForesightProgramTests.cases)
	func foresight(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

// MARK: Lists that cannot be changed

@Suite("Programs: an assignment to an element of a list")
struct ImmutableListElementProgramTests {
	static let cases: [PrintedCase] = [
		// The error names the list and carries it, whether the element is there or not
		PrintedCase(
			"my $a = (1,2,3); try { $a[42] = 21 }; say $!.^name; say $!.message; say $!.value.raku",
			"X::Assignment::RO\nCannot modify an immutable List ((1 2 3))\n(1, 2, 3)\n"),
		PrintedCase(
			"my $a = (1,2,3); try { $a[0] = 21 }; say $!.^name; say $!.message; say $!.value.raku",
			"X::Assignment::RO\nCannot modify an immutable List ((1 2 3))\n(1, 2, 3)\n"),
		PrintedCase(
			"my $a = ^10; try { $a[1] = 21 }; say $!.^name; say $!.message; say $!.value.raku",
			"X::Assignment::RO\nCannot modify an immutable Range (^10)\n^10\n"),
		PrintedCase(
			"my @l := (1,2,3); try { @l[5] = 1 }; say $!.^name; say $!.message; say $!.value.raku",
			"X::Assignment::RO\nCannot modify an immutable List ((1 2 3))\n(1, 2, 3)\n"),
		// An element that is a container takes the assignment
		PrintedCase("my $y = 5; my $a = (1, $y, 3); $a[1] = 9; say $a.raku; say $y", "$(1, 9, 3)\n9\n"),
		// An array grows as before
		PrintedCase("my @a; @a[3] = 1; say @a.raku", "[Any, Any, Any, 1]\n"),
	]

	@Test("an assignment to an element of a list or a range names the list in the error", arguments: ImmutableListElementProgramTests.cases)
	func elements(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

// MARK: Types

@Suite("Programs: a narrowed type as a value")
struct NarrowedTypeValueProgramTests {
	static let cases: [PrintedCase] = [
		// The type with a smiley is its own type object
		PrintedCase("say (Int:D).WHAT.raku; say (Int:D).WHAT.^name", "Int:D\nInt:D\n"),
		// A parameter of a role keeps the smiley; a value that is not a type does not
		PrintedCase("role R[::T] { method t { T.raku } }; say R[Int:D].t; say R[5].t", "Int:D\nInt\n"),
		// An array and a hash of the role are typed with the narrowed type
		PrintedCase(
			"role R[::TV] { has @.a is Array[TV]; has %.h is Hash[TV, Str:D] }; my $o = R[Rat:D].new; say $o.a.^name; say $o.h.^name; say $o.a.of.raku",
			"Array[Rat:D]\nHash[Rat:D,Str:D]\nRat:D\n"),
	]

	@Test("a type with a smiley is its own WHAT and the parameter of a role keeps it", arguments: NarrowedTypeValueProgramTests.cases)
	func narrowed(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

// MARK: Ranges

@Suite("Programs: the list of a range")
struct RangeListForesightProgramTests {
	static let cases: [PrintedCase] = [
		// The list of a range is not counted until it is asked for
		PrintedCase("say (1..5).values.iterator.can('count-only').so", "False\n"),
		PrintedCase("my \\l = (1..5).list; say l.iterator.can('count-only').so; l.elems; say l.iterator.can('count-only').so", "False\nTrue\n"),
		// Every use of the list still sees all its elements
		PrintedCase(
			#"say (1..5).list.elems; say (1..5).list.raku; say (1..5).list[2]; say (1..5).list.reverse.raku; say ("a".."c").values.raku; say (5..1).list.elems"#,
			"5\n(1, 2, 3, 4, 5)\n3\n(5, 4, 3, 2, 1).Seq\n(\"a\", \"b\", \"c\")\n0\n"),
	]

	@Test("the list of a range counts its elements only when asked", arguments: RangeListForesightProgramTests.cases)
	func foresight(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the numbers and the keys of a range")
struct RangeRoundEProgramTests {
	static let cases: [PrintedCase] = [
		// A random number lies in the range; the type is Num
		PrintedCase("my $r = (1..5).rand; say so $r >= 1 && $r <= 5; say $r.^name", "True\nNum\n"),
		PrintedCase("my $r = (0.1^..0.3).rand; say so 0.1 < $r < 0.3; say $r.^name", "True\nNum\n"),
		// A range that is not of numbers gives a failure
		PrintedCase(
			#"my $r = ("a".."z").rand; say $r.^name; say $r.exception.^name; say $r.exception.message"#,
			"Failure\nX::AdHoc\nCan only get a random value on Real values, did you mean .pick?\n"),
		// A range with no room for a number gives a failure of its own class
		PrintedCase(
			"say (5..5).rand.exception.^name; say (3..1).rand.exception.^name; say (1..Inf).rand.exception.^name; say (5..5).rand.exception.message",
			"X::Range::Rand::InvalidEndpoints\nX::Range::Rand::InvalidEndpoints\nX::Range::Rand::InvalidEndpoints\nImpossible to generate random numbers for a range where endpoints are equal\n"),
		// The range of a type
		PrintedCase("say Int.Range.raku; say Num.Range.raku; say UInt.Range.raku", "-Inf^..^Inf\n-Inf..Inf\n0..^Inf\n"),
		PrintedCase(
			"try { 5.Range }; say $!.^name; say $!.message.words.join(' ')",
			"X::Parameter::InvalidConcreteness\nInvocant of method 'Range' must be a type object of type 'Int', not an object instance of type 'Int'. Did you forget a 'multi'?\n"),
		// The keys are a sequence
		PrintedCase(
			"say (1..3).keys.raku; say (5..1).keys.raku; say (1..3).keys.iterator.can('count-only').so; say (1..3).keys.^name",
			"(0, 1, 2).Seq\n().Seq\nTrue\nSeq\n"),
	]

	@Test("rand, Range and keys of a range or of a type", arguments: RangeRoundEProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let extremes: [PrintedCase] = [
		// The adverb tells where the end is, or the index and the end together
		PrintedCase(
			"say (1..10).min(:k); say (1..10).max(:k); say (1..10).min(:kv); say (1..10).max(:kv); say (1..10).min(:p); say (1..10).max(:p)",
			"0\n9\n(0 1)\n(9 10)\n0 => 1\n9 => 10\n"),
		PrintedCase(
			#"say (2^..6).max(:k); say (2..^6).max(:kv); say (1.5..4).max(:k); say ("a".."e").max(:k); say (2..6).min(:k, :p); say (5..2).max(:k); say (2..6).max(:!k, :p)"#,
			"3\n(3 6)\n2\n4\n0\n-1\n6\n"),
		// Without an adverb nothing changes
		PrintedCase("say (1..10).min; say (1..10).max", "1\n10\n"),
	]

	@Test("min and max of a range with an adverb", arguments: RangeRoundEProgramTests.extremes)
	func extremeForms(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

// MARK: Library

@Suite("Programs: type objects and small forms of the library")
struct LibraryFormsRoundEProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say Lock.new.raku; say Lock.raku", "Lock.new\nLock\n"),
		PrintedCase("say Attribute.gist; say Attribute.raku; say Regex.raku; say Regex.gist", "(Attribute)\nAttribute\nRegex\n(Regex)\n"),
		// A flat list is a sequence
		PrintedCase(
			"say (1,(2,3),4).flat.raku; say flat(1,(2,3),4).^name; say (1..3).flat.^name; say (1..3).flat.raku",
			"(1, 2, 3, 4).Seq\nSeq\nSeq\n(1, 2, 3).Seq\n"),
		// A failure made from an exception, and the type object that cannot make one
		PrintedCase(
			"class X::M is Exception { }; sub f { X::M.new.fail }; my $r = f(); say $r.^name; say $r.exception.^name",
			"Failure\nX::M\n"),
		PrintedCase("try { Exception.fail }; say $!.^name", "X::Parameter::InvalidConcreteness\n"),
	]

	@Test("a type object gives its general form, and flat, fail and Lock work", arguments: LibraryFormsRoundEProgramTests.cases)
	func forms(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the capture of a pair, a list, a match")
struct CaptureFormsRoundEProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (OH => "HAI").Capture.raku"#, "\\(:key(\"OH\"), :value(\"HAI\"))\n"),
		PrintedCase("try { Pair.Capture }; say $!.message", "Cannot look up attributes in a Pair type object. Did you forget a '.new'?\n"),
		// A pair of the list with a key that is not a string is a named argument under the string of the key
		PrintedCase(
			"my $c = (<10> => <20>, 30 => 40).Capture; say $c.list.elems; say $c.hash.keys.sort.raku; say $c.hash<30>",
			"0\n(\"10\", \"30\").Seq\n40\n"),
		// A match is its own capture
		PrintedCase("my $m = \"abc\" ~~ /b/; say $m.Capture === $m", "True\n"),
		// The pairs the other way round: positional values first, then the named ones
		PrintedCase(
			"say \\(42, [1, 2], %(:42a), :72a).antipairs.raku",
			"(42 => 0, [1, 2] => 1, {:a(42)} => 2, 72 => \"a\").Seq\n"),
	]

	@Test("Capture of a pair, a list and a match, and the antipairs of a capture", arguments: CaptureFormsRoundEProgramTests.cases)
	func captures(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the clone of a pair")
struct PairCloneProgramTests {
	static let cases: [PrintedCase] = [
		// The clone is the same pair; named arguments are ignored
		PrintedCase(
			"my $p = a => 1; my $c = $p.clone; say $c.raku; say $p.clone(:value(2)).raku; say $p.clone(:key<b>).raku; say $p.clone(:nonsense(3)).raku; say $c eqv $p",
			":a(1)\n:a(1)\n:a(1)\n:a(1)\nTrue\n"),
		// The clone has a container of its own
		PrintedCase(
			"my $v = 1; my $p = a => $v; my $c = $p.clone; $c.value = 5; say $v; say $p.value; say $c.value; $v = 7; say $c.value",
			"1\n1\n5\n5\n"),
		// The container of the clone keeps the type of the variable
		PrintedCase(
			"my Int $v = 1; my $p = a => $v; my $c = $p.clone; try { $c.value = \"x\" }; say $!.^name; $c.value = 3; say $v; say $c.value",
			"X::TypeCheck::Assignment\n1\n3\n"),
		// A value without a container stays without
		PrintedCase("my $p = a => 1; my $c = $p.clone; try { $c.value = 5 }; say $!.^name", "X::Assignment::RO\n"),
		// A type object
		PrintedCase("say Pair.clone.raku; try { Pair.clone(:value(2)) }; say $!.message", "Pair\nCannot set attribute values when cloning a type object\n"),
	]

	@Test("clone of a pair copies the container and ignores the named arguments", arguments: PairCloneProgramTests.cases)
	func clones(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

// MARK: Adverbs under a prefix

@Suite("Programs: an adverb after a subscript under a prefix operator")
struct PrefixAdverbProgramTests {
	static let cases: [PrintedCase] = [
		// The adverb belongs to the negation, which refuses it with advice
		PrintedCase(
			"try { my %h; !%h<a>:exists }; say $!.^name; say $!.message",
			"X::AdHoc\nPrecedence issue with ! and :exists, perhaps you meant :!exists?\n"),
		// The other prefixes have no candidate for a named argument
		PrintedCase("try { my %h; -%h<a>:exists }; say $!.^name", "X::Multi::NoMatch\n"),
		PrintedCase("try { my %h; ?%h<a>:delete }; say $!.^name", "X::Multi::NoMatch\n"),
		// A loose prefix, or parentheses, leave the adverb to the subscript
		PrintedCase("my %h = a => 1; say so %h<a>:exists; say so %h<b>:exists; say (!(%h<a>:exists))", "True\nFalse\nFalse\n"),
	]

	@Test("the adverb goes to a tight prefix and is refused, a loose prefix leaves it to the subscript", arguments: PrefixAdverbProgramTests.cases)
	func prefixes(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
