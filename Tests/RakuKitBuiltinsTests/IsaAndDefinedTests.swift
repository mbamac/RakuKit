// `.isa` with a type and with the name of a type in a string, `defined` as a
// routine and as a method, and what assigning `Nil` does to a container.
//
// Expected values come from running the language, not from the code under
// test: the programs are in `scripts/vectors/programs/values.programs`, and
// each row below is one of their calls.

import RakuKitCore
import Testing

/// A method call with the receiver and the arguments described by data and
/// the result it must give.
struct MethodCase: Sendable, CustomTestStringConvertible {
	let receiver: Operand
	let method: String
	let arguments: [Operand]
	let expected: Expected

	init(_ receiver: Operand, _ method: String, _ arguments: [Operand], _ expected: Expected) {
		self.receiver = receiver
		self.method = method
		self.arguments = arguments
		self.expected = expected
	}

	init(_ receiver: Operand, _ method: String, _ expected: Expected) {
		self.init(receiver, method, [], expected)
	}

	var testDescription: String {
		let shown = arguments.map(\.testDescription).joined(separator: ", ")
		return "\(receiver.testDescription).\(method)(\(shown)) -> \(expected.testDescription)"
	}
}

/// Runs a method case in a fresh runtime and expects its result.
func expectMethod(_ methodCase: MethodCase, _ mode: HeapMode, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let sink = OutputSink()
	var runtime = try makeBuiltinsRuntime(mode, sink: sink)
	let receiver = methodCase.receiver.realize(&runtime)
	var arguments: [Value] = []
	for operand in methodCase.arguments {
		arguments.append(operand.realize(&runtime))
	}
	let reply = callMethodNamed(&runtime, methodCase.method, on: receiver, arguments)
	#expect(reply.matches(methodCase.expected), "\(methodCase.testDescription); got \(reply)", sourceLocation: sourceLocation)
}

private func isa(_ receiver: Operand, _ argument: Operand, _ answer: Bool) -> MethodCase {
	MethodCase(receiver, "isa", [argument], .bool(answer))
}

let isaCases: [MethodCase] = [
	// A type given by its name in a string, and as a type object.
	isa(.text("Pugs"), .text("Str"), true),
	isa(.int(3), .text("Int"), true),
	isa(.int(3), .typeObject("Int"), true),
	isa(.int(3), .text("Cool"), true),
	isa(.int(3), .text("Str"), false),
	isa(.int(3), .typeObject("Str"), false),
	isa(.int(3), .typeObject("Cool"), true),
	isa(.int(3), .typeObject("Mu"), true),
	isa(.int(3), .typeObject("Any"), true),
	// An unknown name, a name that is not one of a class, an empty name: no.
	isa(.int(3), .text("Nonesuch"), false),
	isa(.int(3), .text("int"), false),
	isa(.int(3), .text("Cool::Foo"), false),
	isa(.int(3), .text(""), false),
	// A type object is asked in the same way.
	isa(.typeObject("Int"), .typeObject("Int"), true),
	isa(.typeObject("Int"), .text("Int"), true),
	isa(.typeObject("Int"), .typeObject("Cool"), true),
	isa(.typeObject("Int"), .typeObject("Any"), true),
	isa(.typeObject("Int"), .typeObject("Mu"), true),
	isa(.typeObject("Int"), .typeObject("Str"), false),
	// The types of the other core values.
	isa(.num(1), .text("Num"), true),
	isa(.num(1), .typeObject("Int"), false),
	isa(.bool(true), .text("Int"), true),
	isa(.bool(true), .typeObject("Int"), true),
	isa(.bool(true), .typeObject("Bool"), true),
	isa(.int(1), .typeObject("Bool"), false),
	isa(.nilValue, .typeObject("Nil"), true),
	isa(.nilValue, .typeObject("Any"), true),
	isa(.nilValue, .text("Cool"), true),
	isa(.text("x"), .typeObject("Cool"), true),
	isa(.text("x"), .typeObject("Any"), true),
	isa(.text("x"), .typeObject("Int"), false),
	isa(.integer("1180591620717411303424"), .typeObject("Int"), true),
	isa(.integer("1180591620717411303424"), .text("Cool"), true),
	// Lists and arrays: an Array is a List, a List is not an Array.
	isa(.list([.int(1), .int(2)]), .typeObject("List"), true),
	isa(.array([.int(1), .int(2)]), .typeObject("List"), true),
	isa(.array([.int(1), .int(2)]), .text("Array"), true),
	isa(.list([.int(1), .int(2)]), .typeObject("Array"), false),
	isa(.list([]), .typeObject("List"), true),
]

let definedCases: [MethodCase] = [
	MethodCase(.int(0), "defined", .bool(true)),
	MethodCase(.int(5), "defined", .bool(true)),
	MethodCase(.text(""), "defined", .bool(true)),
	MethodCase(.text("a"), "defined", .bool(true)),
	MethodCase(.num(0), "defined", .bool(true)),
	MethodCase(.bool(false), "defined", .bool(true)),
	MethodCase(.integer("1180591620717411303424"), "defined", .bool(true)),
	MethodCase(.nilValue, "defined", .bool(false)),
	MethodCase(.typeObject("Int"), "defined", .bool(false)),
	MethodCase(.typeObject("Any"), "defined", .bool(false)),
	MethodCase(.typeObject("Str"), "defined", .bool(false)),
	MethodCase(.array([]), "defined", .bool(true)),
	MethodCase(.array([.int(1)]), "defined", .bool(true)),
	MethodCase(.list([]), "defined", .bool(true)),
	MethodCase(.list([.int(1), .int(2)]), "defined", .bool(true)),
]

/// `defined` as a routine, called with one argument.
let definedRoutineCases: [RoutineCase] = [
	RoutineCase("defined", [.int(0)], .bool(true)),
	RoutineCase("defined", [.text("")], .bool(true)),
	RoutineCase("defined", [.nilValue], .bool(false)),
	RoutineCase("defined", [.typeObject("Int")], .bool(false)),
	RoutineCase("defined", [.typeObject("Any")], .bool(false)),
	RoutineCase("defined", [.array([])], .bool(true)),
	RoutineCase("defined", [.list([.int(1)])], .bool(true)),
]

struct IsaTests {
	@Test(".isa tells whether the type, or the type named in a string, is the type of the invocant or one it derives from", arguments: HeapMode.allCases, isaCases)
	func isaAnswers(_ mode: HeapMode, _ methodCase: MethodCase) throws {
		try expectMethod(methodCase, mode)
	}

	@Test(".isa without an argument, or with two, finds no candidate", arguments: HeapMode.allCases)
	func wrongNumberOfArguments(_ mode: HeapMode) throws {
		try expectMethod(MethodCase(.int(3), "isa", [], .exception("X::Multi::NoMatch")), mode)
		try expectMethod(MethodCase(.int(3), "isa", [.typeObject("Int"), .typeObject("Str")], .exception("X::Multi::NoMatch")), mode)
	}

	@Test(".isa sees the types a program defines, and their parents", arguments: HeapMode.allCases)
	func definedTypes(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let base = try runtime.defineType(name: "Animal", parents: [.any])
		let derived = try runtime.defineType(name: "Dog", parents: [base])
		let instance = makeInstance(&runtime, of: derived)
		let animalName = rootedText(&runtime, "Animal")
		let dogName = rootedText(&runtime, "Dog")
		let catName = rootedText(&runtime, "Cat")
		let animalType = typeObjectValue(&runtime, base)
		let dogType = typeObjectValue(&runtime, derived)
		let cases: [(Value, Bool)] = [(animalName, true), (dogName, true), (catName, false), (animalType, true), (dogType, true)]
		for (argument, answer) in cases {
			let reply = callMethodNamed(&runtime, "isa", on: instance, [argument])
			#expect(reply.matches(.bool(answer)), "got \(reply)")
		}
		let reverse = callMethodNamed(&runtime, "isa", on: animalType, [dogType])
		#expect(reverse.matches(.bool(false)), "got \(reverse)")
	}

	@Test(".isa reads through a container", arguments: HeapMode.allCases)
	func throughAContainer(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let box = try makeContainer(&runtime, holding: .int(5))
		let intType = typeObjectValue(&runtime, .int)
		let reply = callMethodNamed(&runtime, "isa", on: box, [intType])
		#expect(reply.matches(.bool(true)), "got \(reply)")
	}
}

struct DefinedTests {
	@Test(".defined is false for Nil and for a type object, true for every value", arguments: HeapMode.allCases, definedCases)
	func definedMethod(_ mode: HeapMode, _ methodCase: MethodCase) throws {
		try expectMethod(methodCase, mode)
	}

	@Test("defined as a routine gives the same answer", arguments: HeapMode.allCases, definedRoutineCases)
	func definedRoutine(_ mode: HeapMode, _ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, mode)
	}

	@Test("a variable is not defined until a value is assigned, and a value that is false is defined", arguments: HeapMode.allCases)
	func variableBecomesDefined(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let anyType = typeObjectValue(&runtime, .any)
		let box = try makeContainer(&runtime, holding: anyType)
		let before = try callRoutine(&runtime, "defined", values: [box])
		#expect(before.matches(.bool(false)), "got \(before)")
		try runtime.assign(.int(0), to: box)
		let zero = try callRoutine(&runtime, "defined", values: [box])
		#expect(zero.matches(.bool(true)), "got \(zero)")
		try runtime.assign(rootedText(&runtime, ""), to: box)
		let empty = try callRoutine(&runtime, "defined", values: [box])
		#expect(empty.matches(.bool(true)), "got \(empty)")
	}

	@Test("assigning Nil gives the variable its default again: a type object, not defined", arguments: HeapMode.allCases)
	func assigningNilRestoresTheDefault(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let box = try makeContainer(&runtime, holding: .int(5))
		try runtime.assign(runtime.nilValue, to: box)
		let defined = try callRoutine(&runtime, "defined", values: [box])
		let gist = callMethodNamed(&runtime, "gist", on: box)
		let name = callMethodNamed(&runtime, "WHAT", on: box)
		#expect(defined.matches(.bool(false)), "got \(defined)")
		#expect(gist.matches(.text("(Any)")), "got \(gist)")
		#expect(name.fault == nil, "got \(name)")
		let say = try callRoutine(&runtime, "say", values: [box])
		#expect(say.matches(.bool(true)), "got \(say)")
		let output = sink.standardOutput
		#expect(output == "(Any)\n")
	}

	@Test("a Nil that was assigned to a container is not Nil when read back")
	func nilIsNotKept() throws {
		var runtime = try makeBuiltinsRuntime(.plain, sink: OutputSink())
		let box = try makeContainer(&runtime, holding: .int(5))
		try runtime.assign(runtime.nilValue, to: box)
		let content = runtime.heap.decont(box)
		let nilValue = runtime.nilValue
		#expect(content != nilValue)
	}
}
