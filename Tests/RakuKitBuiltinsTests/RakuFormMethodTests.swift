// `.raku` of numbers, `Bool`, lists and arrays as a method of the built-ins:
// the text that, read back as a program, gives an equal value.
//
// Expected values come from running the language, not from the code under
// test: a program kept outside the repository prints each of them. Pairs,
// hashes and buffers cannot be described by an `Operand`; their forms are
// checked as programs in `RakuFormProgramTests`.

import RakuKitCore
import Testing

let rakuFormCases: [MethodCase] = [
	// Numbers and Bool.
	MethodCase(.int(5), "raku", .text("5")),
	MethodCase(.int(-3), "raku", .text("-3")),
	MethodCase(.int(0), "raku", .text("0")),
	MethodCase(.integer("1180591620717411303424"), "raku", .text("1180591620717411303424")),
	MethodCase(.num(2.5), "raku", .text("2.5e0")),
	MethodCase(.num(0), "raku", .text("0e0")),
	MethodCase(.num(1), "raku", .text("1e0")),
	MethodCase(.bool(true), "raku", .text("Bool::True")),
	MethodCase(.bool(false), "raku", .text("Bool::False")),
	// Lists.
	MethodCase(.list([.int(1), .int(2)]), "raku", .text("(1, 2)")),
	MethodCase(.list([.int(1)]), "raku", .text("(1,)")),
	MethodCase(.list([]), "raku", .text("()")),
	MethodCase(.list([.int(1), .list([.int(2), .int(3)])]), "raku", .text("(1, (2, 3))")),
	MethodCase(.list([.text("a"), .num(1.5)]), "raku", .text("(\"a\", 1.5e0)")),
	// Arrays.
	MethodCase(.array([.int(1), .int(2)]), "raku", .text("[1, 2]")),
	MethodCase(.array([]), "raku", .text("[]")),
	MethodCase(.array([.int(1), .array([.int(2), .int(3)])]), "raku", .text("[1, [2, 3]]")),
	// An array of one element that can be walked is written with a comma, the way a list of one is;
	// one of anything else is not.
	MethodCase(.array([.int(1)]), "raku", .text("[1]")),
	MethodCase(.array([.list([.int(1), .int(2)])]), "raku", .text("[(1, 2),]")),
	MethodCase(.array([.array([.int(1), .int(2)])]), "raku", .text("[[1, 2],]")),
	MethodCase(.array([.list([])]), "raku", .text("[(),]")),
	MethodCase(.array([.array([])]), "raku", .text("[[],]")),
	MethodCase(.list([.list([.int(1), .int(2)])]), "raku", .text("((1, 2),)")),
]

struct RakuFormMethodTests {
	@Test("raku gives the program text of a number, a Bool, a list and an array", arguments: HeapMode.allCases, rakuFormCases)
	func forms(_ mode: HeapMode, _ methodCase: MethodCase) throws {
		try expectMethod(methodCase, mode)
	}
}
