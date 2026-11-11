// `eqv`: the same type and an equal value; lists and arrays element by
// element with the same kind of list; the container of a variable does not
// matter.
//
// Expected values come from running the language, not from the code under
// test: the programs are in `scripts/vectors/programs/values.programs`, and
// each row below is one of their comparisons.

import RakuKitCore
import Testing

private let eqv = "infix:<eqv>"

let eqvCases: [RoutineCase] = [
	// Numbers: the type has to be the same.
	RoutineCase(eqv, [.int(1), .int(1)], .bool(true)),
	RoutineCase(eqv, [.int(1), .int(3)], .bool(false)),
	RoutineCase(eqv, [.int(1), .text("1")], .bool(false)),
	RoutineCase(eqv, [.int(1), .num(1)], .bool(false)),
	RoutineCase(eqv, [.num(1), .num(1)], .bool(true)),
	RoutineCase(eqv, [.num(0), .num(0)], .bool(true)),
	RoutineCase(eqv, [.num(.nan), .num(.nan)], .bool(true)),
	RoutineCase(eqv, [.num(0), .num(-0.0)], .bool(false)),
	RoutineCase(eqv, [.bool(true), .bool(true)], .bool(true)),
	RoutineCase(eqv, [.bool(true), .int(1)], .bool(false)),
	RoutineCase(eqv, [.bool(true), .bool(false)], .bool(false)),
	RoutineCase(eqv, [.integer("1180591620717411303424"), .integer("1180591620717411303424")], .bool(true)),
	RoutineCase(eqv, [.integer("1180591620717411303424"), .integer("2361183241434822606848")], .bool(false)),
	RoutineCase(eqv, [.int(1), .integer("1180591620717411303424")], .bool(false)),
	// Strings.
	RoutineCase(eqv, [.text("a"), .text("a")], .bool(true)),
	RoutineCase(eqv, [.text("a"), .text("b")], .bool(false)),
	RoutineCase(eqv, [.text(""), .text("")], .bool(true)),
	// Type objects and Nil.
	RoutineCase(eqv, [.typeObject("Int"), .typeObject("Int")], .bool(true)),
	RoutineCase(eqv, [.typeObject("Int"), .typeObject("Str")], .bool(false)),
	RoutineCase(eqv, [.typeObject("Int"), .int(1)], .bool(false)),
	RoutineCase(eqv, [.typeObject("Any"), .typeObject("Any")], .bool(true)),
	RoutineCase(eqv, [.typeObject("Mu"), .typeObject("Mu")], .bool(true)),
	RoutineCase(eqv, [.nilValue, .nilValue], .bool(true)),
	RoutineCase(eqv, [.nilValue, .typeObject("Any")], .bool(false)),
	RoutineCase(eqv, [.typeObject("Any"), .nilValue], .bool(false)),
	// Lists and arrays.
	RoutineCase(eqv, [.list([.int(1), .int(2)]), .list([.int(1), .int(2)])], .bool(true)),
	RoutineCase(eqv, [.array([.int(1), .int(2)]), .array([.int(1), .int(2)])], .bool(true)),
	RoutineCase(eqv, [.list([.int(1), .int(2)]), .array([.int(1), .int(2)])], .bool(false)),
	RoutineCase(eqv, [.array([.int(1), .int(2)]), .list([.int(1), .int(2)])], .bool(false)),
	RoutineCase(eqv, [.list([]), .list([])], .bool(true)),
	RoutineCase(eqv, [.array([]), .array([])], .bool(true)),
	RoutineCase(eqv, [.list([]), .array([])], .bool(false)),
	RoutineCase(eqv, [.list([.int(1), .int(2)]), .list([.int(1), .int(2), .int(3)])], .bool(false)),
	RoutineCase(eqv, [.list([.int(1), .int(2), .int(3)]), .list([.int(1), .int(2)])], .bool(false)),
	RoutineCase(eqv, [.list([.int(1), .text("2")]), .list([.int(1), .int(2)])], .bool(false)),
	RoutineCase(eqv, [
		.list([.int(1), .list([.int(2), .int(3)])]),
		.list([.int(1), .list([.int(2), .int(3)])]),
	], .bool(true)),
	RoutineCase(eqv, [
		.array([.int(1), .array([.int(2)])]),
		.array([.int(1), .array([.int(2)])]),
	], .bool(true)),
	RoutineCase(eqv, [
		.array([.int(1), .list([.int(2)])]),
		.array([.int(1), .array([.int(2)])]),
	], .bool(false)),
	RoutineCase(eqv, [.list([.nilValue]), .list([.nilValue])], .bool(true)),
]

struct EqvTests {
	@Test("eqv compares type and value, and lists element by element", arguments: HeapMode.allCases, eqvCases)
	func comparisons(_ mode: HeapMode, _ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, mode)
	}

	@Test("eqv gives a Bool, and reads through the containers of variables", arguments: HeapMode.allCases)
	func containersDoNotMatter(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let five = try makeContainer(&runtime, holding: .int(5))
		let otherFive = try makeContainer(&runtime, holding: .int(5))
		let six = try makeContainer(&runtime, holding: .int(6))
		let same = try callRoutine(&runtime, eqv, values: [five, .int(5)])
		let twoVariables = try callRoutine(&runtime, eqv, values: [five, otherFive])
		let different = try callRoutine(&runtime, eqv, values: [five, six])
		#expect(same.matches(.bool(true)), "got \(same)")
		#expect(twoVariables.matches(.bool(true)), "got \(twoVariables)")
		#expect(different.matches(.bool(false)), "got \(different)")
	}

	@Test("a code object is eqv to itself only", arguments: HeapMode.allCases)
	func codeIsCompared(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let widget = try runtime.defineType(name: "Widget", parents: [.any])
		let gadget = try runtime.defineType(name: "Gadget", parents: [.any])
		let first = makeInstance(&runtime, of: widget)
		let second = makeInstance(&runtime, of: gadget)
		let itself = try callRoutine(&runtime, eqv, values: [first, first])
		let other = try callRoutine(&runtime, eqv, values: [first, second])
		#expect(itself.matches(.bool(true)), "got \(itself)")
		#expect(other.matches(.bool(false)), "got \(other)")
	}

	@Test("a Rat is eqv to a Rat of the same value, and to nothing of another type", arguments: HeapMode.allCases)
	func rationals(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let half = runtime.makeRational(numerator: .int(1), denominator: .int(2), fat: false)
		_ = runtime.heap.addPermanentRoot(half)
		let alsoHalf = runtime.makeRational(numerator: .int(2), denominator: .int(4), fat: false)
		_ = runtime.heap.addPermanentRoot(alsoHalf)
		let fatHalf = runtime.makeRational(numerator: .int(1), denominator: .int(2), fat: true)
		_ = runtime.heap.addPermanentRoot(fatHalf)
		let same = try callRoutine(&runtime, eqv, values: [half, alsoHalf])
		let num = try callRoutine(&runtime, eqv, values: [half, .num(0.5)])
		let fat = try callRoutine(&runtime, eqv, values: [half, fatHalf])
		#expect(same.matches(.bool(true)), "got \(same)")
		#expect(num.matches(.bool(false)), "got \(num)")
		#expect(fat.matches(.bool(false)), "got \(fat)")
	}
}
