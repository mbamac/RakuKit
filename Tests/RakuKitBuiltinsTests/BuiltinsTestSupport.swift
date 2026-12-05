// Shared helpers of the built-ins tests: runtimes with a small reservation, a
// collector of the program output, declarative operands and expectations, and
// calls of routines and methods by name with the arguments rooted.
//
// `Runtime` is non-copyable, so every helper takes it as `inout` and every
// value a test wants to examine is computed into a local before an
// expectation looks at it.
//
// Rooting rule used throughout: a heap value created by a test is rooted in
// the permanent table at once, before the next allocation can start a
// collection. That keeps the tests valid in the mode that collects before
// every allocation.

import RakuKitBuiltins
import RakuKitCore
import Testing

// MARK: Heap modes

/// The two heap configurations tests that do not depend on the mode run with.
enum HeapMode: CaseIterable, Sendable, CustomTestStringConvertible {
	case plain
	case stress

	var testDescription: String {
		switch self {
		case .plain: return "plain"
		case .stress: return "stress"
		}
	}

	var configuration: HeapConfiguration {
		switch self {
		case .plain: return plainConfiguration()
		case .stress: return stressConfiguration()
		}
	}
}

/// The default parameters with a small address reservation, so that tests
/// running in parallel do not reserve 64 GiB each, and an explicit stress
/// setting, so that the environment variable cannot change a test.
func plainConfiguration(reservedBytes: Int = 64 << 20) -> HeapConfiguration {
	var configuration = HeapConfiguration()
	configuration.reservedBytes = reservedBytes
	configuration.scopedRootCapacity = 1 << 14
	return configuration
}

/// The stress mode with the same small reservation.
func stressConfiguration(reservedBytes: Int = 64 << 20) -> HeapConfiguration {
	var configuration = plainConfiguration(reservedBytes: reservedBytes)
	configuration.enableStress()
	return configuration
}

// MARK: Output

/// One piece of text the program wrote.
struct OutputEvent: Equatable, Sendable {
	var channel: OutputChannel
	var text: String
}

/// Collects what the runtime hands to its output handler. A class, because
/// the handler closure outlives the call that installs it.
final class OutputSink: @unchecked Sendable {
	private(set) var events: [OutputEvent] = []

	func record(_ channel: OutputChannel, _ text: String) {
		events.append(OutputEvent(channel: channel, text: text))
	}

	/// Everything written to the standard output, joined.
	var standardOutput: String {
		events.filter { $0.channel == .standardOutput }.map(\.text).joined()
	}

	/// Everything written to the standard error, joined.
	var standardError: String {
		events.filter { $0.channel == .standardError }.map(\.text).joined()
	}
}

/// A runtime with small reservations and the built-ins installed, whose
/// output goes to the sink.
///
/// - Parameters:
///   - mode: The heap mode.
///   - sink: Receives the output of both channels.
func makeBuiltinsRuntime(_ mode: HeapMode, sink: OutputSink) throws -> Runtime {
	var task = TaskConfiguration()
	// The default backtracking stack reserves 256 MiB of address space per
	// runtime; these tests match nothing long.
	task.backtrackCapacity = 1 << 14
	task.registerCapacity = 1 << 16
	task.frameCapacity = 1 << 12
	var runtime = try Runtime(configuration: mode.configuration, task: task)
	installBuiltins(into: &runtime)
	runtime.outputHandler = { channel, text in
		sink.record(channel, text)
	}
	return runtime
}

// MARK: Values

/// A string object that stays alive for the rest of the test.
func rootedText(_ runtime: inout Runtime, _ text: String) -> Value {
	let value = runtime.heap.makeStr(text)
	_ = runtime.heap.addPermanentRoot(value)
	return value
}

/// The type object of a core type; the type table keeps it alive.
func typeObjectValue(_ runtime: inout Runtime, _ type: TypeID) -> Value {
	.object(runtime.types.typeObject(of: type))
}

/// A `Scalar` of the default descriptor holding a value, rooted.
func makeContainer(_ runtime: inout Runtime, holding content: Value) throws -> Value {
	let descriptor = runtime.core.defaultDescriptor
	let scalar = runtime.makeScalar(descriptor: descriptor)
	_ = runtime.heap.addPermanentRoot(scalar)
	try runtime.assign(content, to: scalar)
	return scalar
}

/// An instance of a user-defined type, rooted.
func makeInstance(_ runtime: inout Runtime, of type: TypeID) -> Value {
	let ref = runtime.heap.allocate(type: type, fieldCount: 1)
	let value = Value.object(ref)
	_ = runtime.heap.addPermanentRoot(value)
	return value
}

/// A value described by data, so that parameterized cases can be `Sendable`
/// and print readably. The runtime is needed only to realize it.
enum Operand: Sendable, CustomTestStringConvertible {
	case int(Int64)
	/// An integer of any size, as decimal text; an `Int` outside 64 bits is
	/// a heap object.
	case integer(String)
	case num(Double)
	case text(String)
	case bool(Bool)
	case nilValue
	case typeObject(String)
	/// A `List` of operands.
	case list([Operand])
	/// An `Array` of operands, each in a container of its own.
	case array([Operand])

	var testDescription: String {
		switch self {
		case .int(let value): return "\(value)"
		case .integer(let text): return text.count > 24 ? "\(text.prefix(20))...(\(text.count) digits)" : text
		case .num(let value): return "\(value)e0"
		case .text(let value): return value.debugDescription
		case .bool(let value): return value ? "True" : "False"
		case .nilValue: return "Nil"
		case .typeObject(let name): return "(\(name))"
		case .list(let elements): return "(" + elements.map(\.testDescription).joined(separator: ", ") + (elements.count == 1 ? ",)" : ")")
		case .array(let elements): return "[" + elements.map(\.testDescription).joined(separator: ", ") + "]"
		}
	}

	/// The value this operand stands for; strings and lists are rooted.
	func realize(_ runtime: inout Runtime) -> Value {
		switch self {
		case .int(let value):
			return .int(value)
		case .integer(let text):
			guard let value = runtime.makeInt(decimal: text) else {
				preconditionFailure("not a decimal number: \(text)")
			}
			_ = runtime.heap.addPermanentRoot(value)
			return value
		case .num(let value):
			return .num(value)
		case .text(let value):
			return rootedText(&runtime, value)
		case .bool(let value):
			return .bool(value)
		case .nilValue:
			return runtime.nilValue
		case .typeObject(let name):
			let found = runtime.types.namedTypes.first { $0.name == name }
			guard let type = found else {
				preconditionFailure("no type named \(name)")
			}
			return typeObjectValue(&runtime, type.id)
		case .list(let elements):
			var values: [Value] = []
			for element in elements {
				values.append(element.realize(&runtime))
			}
			let list = runtime.makeList(values)
			_ = runtime.heap.addPermanentRoot(list)
			return list
		case .array(let elements):
			var values: [Value] = []
			for element in elements {
				values.append(element.realize(&runtime))
			}
			let array = runtime.makeArray()
			_ = runtime.heap.addPermanentRoot(array)
			for value in values {
				do throws(Raise) {
					try runtime.arrayPush(array, value)
				} catch {
					preconditionFailure("an element cannot be put in the array")
				}
			}
			return array
		}
	}
}

// MARK: Expectations

/// What a test expects of a call.
enum Expected: Sendable, CustomTestStringConvertible {
	case int(Int64)
	case num(Double)
	case nan
	case bool(Bool)
	case text(String)
	/// An `Int` outside 64 bits (a heap object), as decimal text.
	case bigInt(String)
	/// A `Rat` with this numerator and denominator, as decimal text.
	case rat(String, String)
	/// A `FatRat` with this numerator and denominator, as decimal text.
	case fatRat(String, String)
	/// A failure of the given kind, whatever its text.
	case fault(InternalFault.Code)
	/// A failure of the given kind with exactly this text.
	case faultMessage(InternalFault.Code, String)
	/// A failure thrown as an exception of this class (the full name, for
	/// example `X::Str::Numeric`), whatever its text.
	case exception(String)
	/// A failure thrown as an exception of this class with exactly this text.
	case exceptionMessage(String, String)
	/// A `Failure` value, not thrown, that carries an exception of this class
	/// with exactly this text.
	case failureMessage(String, String)
	/// A `Failure` value, not thrown, that carries an exception of this class.
	case failureOf(String)

	var testDescription: String {
		switch self {
		case .int(let value): return "Int \(value)"
		case .num(let value): return "Num \(value)"
		case .nan: return "Num NaN"
		case .bool(let value): return "Bool \(value)"
		case .text(let value): return "Str \(value.debugDescription)"
		case .bigInt(let value): return "big Int \(value)"
		case .rat(let numerator, let denominator): return "Rat \(numerator)/\(denominator)"
		case .fatRat(let numerator, let denominator): return "FatRat \(numerator)/\(denominator)"
		case .fault(let code): return "fault \(code)"
		case .faultMessage(let code, let message): return "fault \(code) \(message.debugDescription)"
		case .exception(let typeName): return "exception \(typeName)"
		case .exceptionMessage(let typeName, let message): return "exception \(typeName) \(message.debugDescription)"
		case .failureMessage(let typeName, let message): return "Failure of \(typeName) \(message.debugDescription)"
		case .failureOf(let typeName): return "Failure of \(typeName)"
		}
	}
}

/// A short name of an immediate value, for failure messages.
func describeValue(_ value: Value) -> String {
	if value.isInt {
		return "Int \(value.intValue)"
	}
	if value.isNum {
		return "Num \(value.numValue)"
	}
	if value.isBool {
		return "Bool \(value.boolValue)"
	}
	return "value with tag \(value.tag)"
}

/// What a call produced, read out at once: a result that lives on the heap
/// is not rooted, so the text of a string is copied before anything else
/// can allocate.
struct Reply: CustomStringConvertible {
	/// The result with its container removed; meaningful for immediate
	/// values, and for `Nil` (see ``isNil``). Do not read a heap value
	/// through it after the call.
	var value: Value
	/// The text, when the result is a string.
	var text: String?
	/// The failure, when the call failed.
	var fault: InternalFault?
	/// Whether the result is `Nil`.
	var isNil: Bool
	/// The decimal text, when the result is an `Int` outside 64 bits.
	var bigIntText: String? = nil
	/// The parts as decimal text and whether it is a `FatRat`, when the
	/// result is a `Rat` or a `FatRat`.
	var rational: (numerator: String, denominator: String, isFat: Bool)? = nil
	/// The class and the message of the exception a `Failure` result carries.
	var failure: (typeName: String, message: String)? = nil

	var description: String {
		if let fault {
			return "fault \(fault.code) \(fault.typeName) \(fault.message.debugDescription)"
		}
		if let failure {
			return "Failure of \(failure.typeName) \(failure.message.debugDescription)"
		}
		if let text {
			return "Str \(text.debugDescription)"
		}
		if let bigIntText {
			return "big Int \(bigIntText)"
		}
		if let rational {
			return "\(rational.isFat ? "FatRat" : "Rat") \(rational.numerator)/\(rational.denominator)"
		}
		if isNil {
			return "Nil"
		}
		return describeValue(value)
	}

	func matches(_ expected: Expected) -> Bool {
		switch expected {
		case .int(let number):
			return fault == nil && value == .int(number)
		case .num(let number):
			return fault == nil && value == .num(number)
		case .nan:
			return fault == nil && value.isNum && value.numValue.isNaN
		case .bool(let flag):
			return fault == nil && value == .bool(flag)
		case .text(let string):
			return fault == nil && text == string
		case .bigInt(let digits):
			return fault == nil && bigIntText == digits
		case .rat(let numerator, let denominator):
			guard fault == nil, let rational else {
				return false
			}
			return !rational.isFat && rational.numerator == numerator && rational.denominator == denominator
		case .fatRat(let numerator, let denominator):
			guard fault == nil, let rational else {
				return false
			}
			return rational.isFat && rational.numerator == numerator && rational.denominator == denominator
		case .fault(let code):
			return fault?.code == code
		case .faultMessage(let code, let message):
			return fault?.code == code && fault?.message == message
		case .exception(let typeName):
			return fault?.typeName == typeName
		case .exceptionMessage(let typeName, let message):
			return fault?.typeName == typeName && fault?.message == message
		case .failureMessage(let typeName, let message):
			return fault == nil && failure?.typeName == typeName && failure?.message == message
		case .failureOf(let typeName):
			return fault == nil && failure?.typeName == typeName
		}
	}
}

func makeReply(_ runtime: inout Runtime, _ result: Value) -> Reply {
	let content = runtime.heap.decont(result)
	var text: String? = nil
	if runtime.heap.isStr(content) {
		text = runtime.heap.string(of: content)
	}
	let nilValue = runtime.nilValue
	var reply = Reply(value: content, text: text, fault: nil, isNil: content == nilValue)
	if runtime.heap.isBigInt(content) {
		reply.bigIntText = runtime.heap.intDecimalString(content)
	} else if runtime.heap.isRational(content) {
		let numerator = runtime.heap.intDecimalString(runtime.heap.numerator(of: content))
		let denominator = runtime.heap.intDecimalString(runtime.heap.denominator(of: content))
		reply.rational = (numerator, denominator, runtime.heap.isFatRational(content))
	} else if runtime.isFailure(content) {
		let exception = runtime.heap.field(content.ref, FailureLayout.exception)
		reply.failure = (runtime.typeName(of: exception), runtime.exceptionMessage(of: exception))
	}
	return reply
}

func makeFaultReply(_ runtime: inout Runtime) -> Reply {
	// A function that threw to have a `Failure` made of its error (`asFailure`)
	// called without a loop of the machine to make it: the `Failure` is what
	// the function stands for, so it is taken here and answered as a result.
	if runtime.failureIsPending, let failure = runtime.takeFailure() {
		_ = runtime.heap.addPermanentRoot(failure)
		return makeReply(&runtime, failure)
	}
	let fault = runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded")
	return Reply(value: .absent, text: nil, fault: fault, isNil: false)
}

// MARK: Calls

/// Calls a built-in routine by name.
///
/// The arguments are placed in adjacent scoped roots, as the virtual
/// machine would pass them, and the roots are released after the call.
func callRoutine(_ runtime: inout Runtime, _ name: String, values: [Value]) throws -> Reply {
	let found = runtime.findRoutine(name)
	let id = try #require(found, "routine \(name) is registered")
	let function = runtime.natives.function(id)
	let scope = runtime.heap.openScope()
	defer { runtime.heap.closeScope(scope) }
	let first = runtime.heap.protect(values.first ?? .absent)
	var index = 1
	while index < values.count {
		runtime.heap.protect(values[index])
		index += 1
	}
	let block = Arguments(base: runtime.heap.scopedRootPointer(first), count: values.count)
	do throws(Raise) {
		let result = try function(&runtime, block)
		return makeReply(&runtime, result)
	} catch {
		return makeFaultReply(&runtime)
	}
}

/// Calls a built-in routine by name with arguments described by data.
func callRoutine(_ runtime: inout Runtime, _ name: String, _ operands: [Operand]) throws -> Reply {
	var values: [Value] = []
	for operand in operands {
		values.append(operand.realize(&runtime))
	}
	return try callRoutine(&runtime, name, values: values)
}

/// Calls a method by name on a value, the way native code does.
func callMethodNamed(_ runtime: inout Runtime, _ name: String, on receiver: Value, _ arguments: [Value] = []) -> Reply {
	let symbol = runtime.symbols.intern(name)
	do throws(Raise) {
		let result = try runtime.callMethod(symbol, on: receiver, arguments)
		return makeReply(&runtime, result)
	} catch {
		return makeFaultReply(&runtime)
	}
}

/// Calls a method by name on a value described by data.
func callMethodNamed(_ runtime: inout Runtime, _ name: String, on operand: Operand) -> Reply {
	let receiver = operand.realize(&runtime)
	return callMethodNamed(&runtime, name, on: receiver)
}

/// One call of a routine with its expected result, as parameterized data.
struct RoutineCase: Sendable, CustomTestStringConvertible {
	let routine: String
	let operands: [Operand]
	let expected: Expected

	init(_ routine: String, _ operands: [Operand], _ expected: Expected) {
		self.routine = routine
		self.operands = operands
		self.expected = expected
	}

	var testDescription: String {
		let arguments = operands.map(\.testDescription).joined(separator: ", ")
		return "\(routine)(\(arguments)) -> \(expected.testDescription)"
	}
}

/// Runs a routine case in a fresh runtime and expects its result.
func expectRoutine(_ routineCase: RoutineCase, _ mode: HeapMode, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let sink = OutputSink()
	var runtime = try makeBuiltinsRuntime(mode, sink: sink)
	let reply = try callRoutine(&runtime, routineCase.routine, routineCase.operands)
	let matches = reply.matches(routineCase.expected)
	#expect(matches, "\(routineCase.testDescription); got \(reply)", sourceLocation: sourceLocation)
}

/// The warning for a type object used as a string, as the language prints
/// it, without the location line that follows it there.
func undefinedStringWarning(_ typeName: String) -> String {
	"Use of uninitialized value of type \(typeName) in string context.\n"
		+ "Methods .^name, .raku, .gist, or .say can be used to stringify it to something meaningful.\n"
}

/// The warning for a type object used as a number, without the location line.
func undefinedNumericWarning(_ typeName: String) -> String {
	"Use of uninitialized value of type \(typeName) in numeric context\n"
}
