// `deepmap` and `duckmap`, run as whole programs through the public API: the
// type of the result, the containers of inner lists, `Slip`, `next` and
// `last`, hashes and writing through the parameter.
//
// Expected values come from running the language. Two differ on purpose:
// `deepmap` keeps a list of one value in a hash, and `duckmap` on a hash
// leaves out a key whose block gave `Empty`.

import RakuKit
import Testing

@Suite("Programs: deepmap")
struct DeepmapProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1, (2, 3)).deepmap(* + 1).raku; say [1, (2, 3), [4, [5]]].deepmap(* + 0).raku"#, "(2, $(3, 4))\n[1, (2, 3), [4, [5]]]\n"),
		PrintedCase(#"say (1, $(2, 3)).deepmap(* + 1).raku; say $(1, (2, 3)).deepmap(* + 1).raku"#, "(2, $(3, 4))\n(2, $(3, 4))\n"),
		PrintedCase(#"say (1..3).deepmap(* + 1).raku; say (1, 2).Seq.deepmap(* + 1).raku; say 42.deepmap(* + 1).raku"#, "(2, 3, 4)\n(2, 3)\n(43,)\n"),
		PrintedCase(#"say (1, slip(2, 3)).deepmap(* + 0).raku; say slip(1, 2).deepmap(* + 1).raku"#, "(1, 2, 3)\nslip(2, 3)\n"),
		PrintedCase(#"my Int @a = 1, 2; say @a.deepmap(* + 1).raku; say @a.deepmap(~*).raku"#, "Array[Int].new(2, 3)\n(\"1\", \"2\")\n"),
		PrintedCase(#"say (1, 2, 3).deepmap(-> $x { $x == 2 ?? Empty !! $x }).raku"#, "(1, 3)\n"),
		PrintedCase(#"say (1, (2, 3), 4).deepmap(-> $x { $x == 2 || $x == 3 ?? Empty !! $x }).raku"#, "(1, $( ), 4)\n"),
		PrintedCase(#"say [1, [2, 3]].deepmap({ slip($_, 0) }).raku"#, "[1, 0, [2, 0, 3, 0]]\n"),
		PrintedCase(#"say (1, 2).deepmap({ Nil }).raku; say [1, 2].deepmap({ Nil }).raku"#, "(Nil, Nil)\n[Any, Any]\n"),
		PrintedCase(#"say (1, 2, 3).deepmap({ next if $_ == 2; $_ }).raku"#, "(1, 3)\n"),
		PrintedCase(#"say (1, 2, 3).deepmap({ last if $_ == 2; $_ }).raku"#, "(1,)\n"),
		PrintedCase(#"say (1, (2, 3), 4).deepmap({ last if $_ == 2; $_ }).raku"#, "(1, $( ), 4)\n"),
		PrintedCase(#"my @a = 1, 2; my @r = @a.deepmap({ $_++ }); say @a.raku; say @r.raku"#, "[2, 3]\n[1, 2]\n"),
		PrintedCase(#"my @a = 1, [2, 3]; @a.deepmap({ $_++ }); say @a.raku"#, "[2, [3, 4]]\n"),
		PrintedCase(#"my @a = 1, 2; @a.deepmap(-> $x is rw { $x *= 10 }); say @a.raku"#, "[10, 20]\n"),
		PrintedCase(#"my %h = a => 1; %h.deepmap({ $_++ }); say %h.raku"#, "{:a(2)}\n"),
		PrintedCase(#"say {a => {b => 1}}.deepmap(* + 1).raku"#, "{:a(${:b(2)})}\n"),
		PrintedCase(#"say {a => [1]}.deepmap(* + 1).raku; say {a => [1, 2]}.deepmap(* + 1).raku; say {a => []}.deepmap(* + 1).raku"#, "{:a($[2])}\n{:a($[2, 3])}\n{:a($[])}\n"),
		PrintedCase(#"say {a => 1, b => 2}.deepmap({ $_ == 1 ?? Empty !! $_ }).raku"#, "{:b(2)}\n"),
		PrintedCase(#"say (1, {a => 2}).deepmap(* + 1).raku"#, "(2, ${:a(3)})\n"),
		PrintedCase(#"say Map.new((a => 1)).deepmap(* + 1).raku"#, "Map.new((:a(2)))\n"),
		PrintedCase(#"my Int %h = a => 1; say %h.deepmap(* + 1).raku"#, "(my Int % = :a(2))\n"),
		PrintedCase(#"say <a a>.Bag.deepmap(* + 1).raku"#, "(\"a\"=>3).Bag\n"),
		PrintedCase(#"say (Int, List).deepmap(*.^name).raku; say Int.deepmap(*.^name).raku"#, "(\"Int\", \"List\")\n(\"Int\",)\n"),
		PrintedCase(#"try { (1,).deepmap({ $^a + $^b }) }; say $!.^name; say $!.message"#, "X::AdHoc\n.deepmap only supports Callables with a single parameter, got 2\n"),
		PrintedCase(#"try { (1,).deepmap(-> { 1 }) }; say $!.^name"#, "X::AdHoc\n"),
		PrintedCase(#"say (1, 2).deepmap(-> *@a { @a.elems }).raku"#, "(1, 1)\n"),
		PrintedCase(#"say deepmap(* + 1, (1, (2,))).raku"#, "(2, $(3,))\n"),
	]

	@Test("deepmap applies the block to the leaves and keeps the shape", arguments: DeepmapProgramTests.cases)
	func deepmap(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: duckmap")
struct DuckmapProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1, "a", (2, "b")).duckmap(-> Int $x { $x + 1 }).raku"#, "(2, \"a\", $(3, \"b\"))\n"),
		PrintedCase(#"say (1, (2, 3)).duckmap(-> @x { @x.sum }).raku"#, "(1, 5)\n"),
		PrintedCase(#"say (1, (2, 3)).duckmap({ .raku }).raku"#, "(\"1\", \"(2, 3)\")\n"),
		PrintedCase(#"say (1, (2, 3)).duckmap({ die if $_ ~~ List; $_ + 1 }).raku"#, "(2, $(3, 4))\n"),
		PrintedCase(#"say (1, 2).duckmap({ die if $_ == 2; $_ + 1 }).raku"#, "(2, 2)\n"),
		PrintedCase(#"say (1, $(2, 3)).duckmap(-> Int $x { $x + 1 }).raku"#, "(2, $(3, 4))\n"),
		PrintedCase(#"say (1, 2).duckmap(-> Int $x { slip($x, $x) }).raku"#, "(1, 1, 2, 2)\n"),
		PrintedCase(#"say (1, 2).duckmap(-> Int $x { Empty }).raku"#, "()\n"),
		PrintedCase(#"my @a = 1, 2; @a.duckmap({ $_++ }); say @a.raku"#, "[2, 3]\n"),
		PrintedCase(#"say {a => 1, b => "x"}.duckmap(-> Int $x { $x + 1 }).raku"#, "{:a(2), :b(\"x\")}\n"),
		PrintedCase(#"say {a => 1}.duckmap({ Empty }).raku"#, "{}\n"),
		PrintedCase(#"say {a => [1, 2]}.duckmap(-> Int $x { $x + 1 }).raku"#, "{:a($[2, 3])}\n"),
		PrintedCase(#"say (:a(1), 2).duckmap(-> Int $x { $x + 1 }).raku"#, "(:a(1), 3)\n"),
		PrintedCase(#"say (Int, 1).duckmap(-> Int:D $x { $x + 1 }).raku"#, "(Int, 2)\n"),
		PrintedCase(#"my Int @a = 1, 2; say @a.duckmap(* + 1).raku"#, "Array[Int].new(2, 3)\n"),
		PrintedCase(#"subset Neg of Int where * < 0; say (1, 2, (3, 4)).duckmap(-> $x { $x }).elems; say (-1, -2).duckmap(-> Neg $x { $x }).raku"#, "3\n(-1, -2)\n"),
		PrintedCase(#"say (1, 2, 3).duckmap({ next if $_ == 2; $_ }).raku"#, "(1, 3)\n"),
		PrintedCase(#"say (1, 2, 3).duckmap({ last if $_ == 2; $_ }).raku"#, "(1,)\n"),
		PrintedCase(#"try { (1,).duckmap({ $^a + $^b }) }; say $!.^name"#, "X::AdHoc\n"),
		PrintedCase(#"say duckmap(-> Int $x { $x + 1 }, (1, "a")).raku"#, "(2, \"a\")\n"),
	]

	@Test("duckmap goes into a value only when the block refuses it", arguments: DuckmapProgramTests.cases)
	func duckmap(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: phasers in the block of deepmap and duckmap")
struct NestedMappingPhaserProgramTests {
	static let cases: [(String, String)] = [
		("(1,).deepmap({ FIRST { }; $_ })", ".deepmap ignores FIRST phaser(s)"),
		("(1,).duckmap({ NEXT { }; LAST { }; $_ })", ".duckmap ignores NEXT, LAST phaser(s)"),
	]

	@Test("the phasers are ignored with a warning", arguments: NestedMappingPhaserProgramTests.cases)
	func warning(source: String, message: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error == nil, "\(source): \(String(describing: result.error))")
		#expect(host.errors.text.contains(message), "\(source): \(host.errors.text)")
	}

	// A warning for every list the walk goes into; a hash has none of its
	// own under `deepmap`, only the lists inside it.
	static let countedCases: [(source: String, message: String, count: Int)] = [
		("().deepmap({ FIRST { }; $_ })", ".deepmap ignores FIRST phaser(s)", 1),
		("5.deepmap({ FIRST { }; $_ })", ".deepmap ignores FIRST phaser(s)", 1),
		("Int.deepmap({ FIRST { }; $_ })", ".deepmap ignores FIRST phaser(s)", 1),
		("5.duckmap({ FIRST { }; $_ })", ".duckmap ignores FIRST phaser(s)", 1),
		("{ a => 1 }.deepmap({ FIRST { }; $_ })", ".deepmap ignores FIRST phaser(s)", 0),
		("my %h; %h.deepmap({ FIRST { }; $_ })", ".deepmap ignores FIRST phaser(s)", 0),
		("{ a => 1 }.duckmap({ FIRST { }; $_ })", ".duckmap ignores FIRST phaser(s)", 1),
		("{ a => (1, 2) }.deepmap({ FIRST { }; $_ })", ".deepmap ignores FIRST phaser(s)", 1),
		("{ a => { b => 2 } }.deepmap({ FIRST { }; $_ })", ".deepmap ignores FIRST phaser(s)", 0),
		("(1, { b => 2 }).deepmap({ FIRST { }; $_ })", ".deepmap ignores FIRST phaser(s)", 1),
		("set(1).deepmap({ FIRST { }; $_ })", ".deepmap ignores FIRST phaser(s)", 0),
		("[1, [2]].deepmap({ FIRST { }; $_ })", ".deepmap ignores FIRST phaser(s)", 2),
		("(1, (2, 3), 4).deepmap({ FIRST { }; $_ })", ".deepmap ignores FIRST phaser(s)", 2),
		("(1, (2, 3), 4).duckmap(-> Int $x { LAST { }; NEXT { }; $x })", ".duckmap ignores NEXT, LAST phaser(s)", 2),
		("(1, (2, 3)).duckmap({ FIRST { }; 1 })", ".duckmap ignores FIRST phaser(s)", 1),
		("deepmap({ FIRST { }; $_ }, (1, 2))", ".deepmap ignores FIRST phaser(s)", 1),
	]

	@Test("there is one warning for every list walked", arguments: NestedMappingPhaserProgramTests.countedCases)
	func warnings(_ testCase: (source: String, message: String, count: Int)) throws {
		let host = try CollectedInterpreter()
		let result = host.run(testCase.source)
		#expect(result.error == nil, "\(testCase.source): \(String(describing: result.error))")
		let found = host.errors.text.ranges(of: testCase.message).count
		#expect(found == testCase.count, "\(testCase.source): \(host.errors.text)")
	}
}
