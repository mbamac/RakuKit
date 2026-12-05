// The class and the message of the errors the library raises: a program can
// catch them by class, and the host is told the class.
//
// Expected values come from running the language, not from the code under
// test: the programs are in `scripts/vectors/programs/exceptions.programs`,
// and each row below is one of their errors.

import RakuKitCore
import Testing

private let divideByZero = "X::Numeric::DivideByZero"
private let notFound = "X::Method::NotFound"
private let notANumber = "X::Str::Numeric"

let typedFailureRoutineCases: [RoutineCase] = [
	RoutineCase("infix:<%>", [.int(7), .int(0)], .failureMessage(divideByZero, "Attempt to divide 7 by zero using %")),
	RoutineCase("infix:<%>", [.int(0), .int(0)], .failureMessage(divideByZero, "Attempt to divide by zero using %")),
	RoutineCase("infix:<%>", [.integer("1180591620717411303424"), .int(0)], .failureMessage(divideByZero, "Attempt to divide 1180591620717411303424 by zero using %")),
	// `%`, `div` and `/` of a Num give a Failure, which throws when it is used; `mod` throws at once.
	RoutineCase("infix:<div>", [.int(7), .int(0)], .failureMessage(divideByZero, "Attempt to divide 7 by zero using div")),
	RoutineCase("infix:<div>", [.int(0), .int(0)], .failureMessage(divideByZero, "Attempt to divide by zero using div")),
	RoutineCase("infix:<div>", [.int(-7), .int(0)], .failureMessage(divideByZero, "Attempt to divide -7 by zero using div")),
	RoutineCase("infix:<mod>", [.int(7), .int(0)], .exceptionMessage(divideByZero, "Attempt to divide 7 by zero using div")),
	RoutineCase("infix:</>", [.num(7), .int(0)], .failureMessage(divideByZero, "Attempt to divide 7 by zero using /")),
	RoutineCase("infix:</>", [.num(0), .num(0)], .failureMessage(divideByZero, "Attempt to divide by zero using /")),
	RoutineCase("infix:<+>", [.text("abc"), .int(1)], .exceptionMessage(notANumber, "Cannot convert string to number: base-10 number must begin with valid digits or '.' in '<HERE>abc' (indicated by <HERE>)")),
	RoutineCase("infix:<+>", [.text("5x"), .int(1)], .exceptionMessage(notANumber, "Cannot convert string to number: trailing characters after number in '5<HERE>x' (indicated by <HERE>)")),
	RoutineCase("infix:<*>", [.text("a"), .int(2)], .exceptionMessage(notANumber, "Cannot convert string to number: base-10 number must begin with valid digits or '.' in '<HERE>a' (indicated by <HERE>)")),
	RoutineCase("prefix:<+>", [.text("abc")], .failureMessage(notANumber, "Cannot convert string to number: base-10 number must begin with valid digits or '.' in '<HERE>abc' (indicated by <HERE>)")),
	RoutineCase("infix:<**>", [.int(2), .int(10_000_000_000)], .exception("X::Numeric::Overflow")),
	RoutineCase("infix:«+<»", [.int(1), .integer("1180591620717411303424")], .exceptionMessage("X::AdHoc", "Cannot unbox 71 bit wide bigint into native integer. Did you mix int and Int or literals?")),
	RoutineCase("infix:«+>»", [.int(1), .integer("1180591620717411303424")], .exceptionMessage("X::AdHoc", "Cannot unbox 71 bit wide bigint into native integer. Did you mix int and Int or literals?")),
]

let typedFailureMethodCases: [MethodCase] = [
	MethodCase(.int(5), "nonesuch", [], .exceptionMessage(notFound, "No such method 'nonesuch' for invocant of type 'Int'")),
	MethodCase(.typeObject("Int"), "nonesuch", [], .exceptionMessage(notFound, "No such method 'nonesuch' for invocant of type 'Int'")),
	MethodCase(.text("abc"), "foo", [.int(1)], .exception(notFound)),
	MethodCase(.list([.int(1)]), "nonesuch", [], .exception(notFound)),
	MethodCase(.typeObject("Int"), "succ", [], .exceptionMessage("X::Numeric::Uninitialized", "Use of uninitialized value of type Int in numeric context")),
	MethodCase(.typeObject("Int"), "pred", [], .exceptionMessage("X::Numeric::Uninitialized", "Use of uninitialized value of type Int in numeric context")),
	MethodCase(.typeObject("Str"), "succ", [], .exceptionMessage("X::Parameter::InvalidConcreteness", "Invocant of method 'succ' must be an object instance of type 'Str', not\na type object of type 'Str'. Did you forget a '.new'?")),
]

struct TypedFailureTests {
	@Test("a routine that fails raises the exception class of the language, with its message", arguments: HeapMode.allCases, typedFailureRoutineCases)
	func routines(_ mode: HeapMode, _ routineCase: RoutineCase) throws {
		try expectRoutine(routineCase, mode)
	}

	@Test("a method that fails raises the exception class of the language, with its message", arguments: HeapMode.allCases, typedFailureMethodCases)
	func methods(_ mode: HeapMode, _ methodCase: MethodCase) throws {
		try expectMethod(methodCase, mode)
	}

	@Test("a method that does not exist on Nil gives Nil, not an error", arguments: HeapMode.allCases)
	func nilAbsorbsMethods(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let reply = callMethodNamed(&runtime, "nonesuch", on: runtime.nilValue)
		#expect(reply.fault == nil, "got \(reply)")
		#expect(reply.isNil, "got \(reply)")
	}

	@Test("the class of a failure is the class of an exception object a program can catch by type", arguments: HeapMode.allCases)
	func classesAreTypes(_ mode: HeapMode) throws {
		let sink = OutputSink()
		let runtime = try makeBuiltinsRuntime(mode, sink: sink)
		for name in [
			"Exception", "X::AdHoc", "X::Numeric::DivideByZero", "X::Numeric::Overflow", "X::Numeric::CannotConvert",
			"X::Numeric::Uninitialized", "X::Str::Numeric", "X::Method::NotFound", "X::Multi::NoMatch",
			"X::Multi::Ambiguous", "X::Assignment::RO", "X::OutOfRange", "X::Parameter::InvalidConcreteness",
			"X::TypeCheck::Binding::Parameter",
		] {
			let found = runtime.findType(named: name)
			#expect(found != nil, "no type named \(name)")
		}
	}
}
