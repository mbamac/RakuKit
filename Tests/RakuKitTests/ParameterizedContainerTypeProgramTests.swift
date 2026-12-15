// A variable declared with a container type that has an element type,
// `my Array of Int @box`, `my Hash of Str %h` and `my Array of Int $x`: the
// type of the variable, the type of its elements, and what it takes.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of `roundF.txt` in `t/agents/test-writer/e22/`,
// run one process per line with a time limit in both front-ends (`run.pl`).

import RakuKit
import Testing

@Suite("Programs: variables declared with a container of a type")
struct ParameterizedContainerTypeProgramTests {
	static let typeCases: [PrintedCase] = [
		PrintedCase(
			"my Array of Int @box; say @box.WHAT; say @box.of; say @box[0].WHAT",
			"(Array[Array[Int]])\n(Array[Int])\n(Array[Int])\n"),
		PrintedCase(
			"my Array of Array of Int @box; say @box.WHAT; say @box.of",
			"(Array[Array[Array[Int]]])\n(Array[Array[Int]])\n"),
		PrintedCase("my Hash of Str %h; say %h.WHAT; say %h.of", "(Hash[Hash[Str]])\n(Hash[Str])\n"),
		PrintedCase("my Array of Int $x; say $x.WHAT; say $x.VAR.of", "(Array[Int])\n(Array[Int])\n"),
	]

	@Test("the variable and its elements have the types the declaration names", arguments: ParameterizedContainerTypeProgramTests.typeCases)
	func types(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let acceptedCases: [PrintedCase] = [
		// A typed array of exactly the element type is taken, and it is one element, not flattened.
		PrintedCase("my Array of Int @box; my Int @a = 1, 2; @box.push(@a); say @box.elems", "1\n"),
		PrintedCase("my Int @a; my Array of Int @box; @box[0] = @a; say @box.elems", "1\n"),
		PrintedCase("my Array of Int $x; my Int @a = 1, 2; $x = @a; say $x", "[1 2]\n"),
		PrintedCase("my Hash of Str %h; my Str %i; %h<a> = %i; say %h.elems", "1\n"),
	]

	@Test("a container of the element type is taken as an element", arguments: ParameterizedContainerTypeProgramTests.acceptedCases)
	func accepted(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let refusedCases: [PrintedCase] = [
		// A plain array is not an Array[Int].
		PrintedCase("my Array of Int @box; try @box.push([1, 2]); say $!.^name", "X::TypeCheck::Assignment\n"),
		// The element type must be the same, not a subtype or a supertype.
		PrintedCase("my Array of Int @box; my Str @s; try @box.push(@s); say $!.^name", "X::TypeCheck::Assignment\n"),
		PrintedCase("my Array of Cool @c; my Int @a; try @c.push(@a); say $!.^name", "X::TypeCheck::Assignment\n"),
		PrintedCase("my Array of Int $x; try $x = [1]; say $!.^name", "X::TypeCheck::Assignment\n"),
		PrintedCase(#"my Hash of Str %h; try %h<a> = {b => "c"}; say $!.^name"#, "X::TypeCheck::Assignment\n"),
	]

	@Test("a value that is not a container of the element type is refused with a type check error", arguments: ParameterizedContainerTypeProgramTests.refusedCases)
	func refused(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
