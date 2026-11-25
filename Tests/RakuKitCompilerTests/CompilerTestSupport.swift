// Shared helpers of the compiler tests: runtimes with small reservations,
// stand-ins for the routines the built-in library would provide, compiling
// and running source text, and reading disassembled code.
//
// The target does not depend on the built-in library. A program that needs
// `say` or an operator without an instruction of its own gets a routine the
// test registers itself, before the compilation starts, because the
// compiler takes a snapshot of the routines when it begins.
//
// `Runtime` is non-copyable, so every helper takes it as `inout` and every
// value a test wants to examine is turned into a plain value before an
// expectation looks at it.

import Dispatch
import Foundation
import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

// MARK: Heap modes

/// The two heap configurations the tests run with: normal, and collecting
/// before every allocation, which finds every value the compiler or the
/// machine forgot to root.
enum HeapMode: CaseIterable, Sendable, CustomTestStringConvertible {
	case plain
	case stress

	var testDescription: String {
		switch self {
		case .plain: return "plain"
		case .stress: return "stress"
		}
	}

	/// The default parameters with a small address reservation, so that tests
	/// running in parallel do not reserve 64 GiB each, and an explicit stress
	/// setting, so that the environment variable cannot change a test.
	var configuration: HeapConfiguration {
		var configuration = HeapConfiguration()
		configuration.reservedBytes = 64 << 20
		configuration.scopedRootCapacity = 1 << 14
		if self == .stress {
			configuration.enableStress()
		}
		return configuration
	}
}

// MARK: Values as tests see them

/// A value reduced to what a test compares. Integer, string and boolean
/// literals make one, so expectations read as the program's own values:
/// `["ok ", 3]` is a call with a string and an integer.
enum ShownValue: Equatable, Sendable, CustomStringConvertible, ExpressibleByIntegerLiteral, ExpressibleByStringLiteral, ExpressibleByBooleanLiteral {
	case int(Int64)
	case num(Double)
	case text(String)
	case bool(Bool)
	/// An `Int` outside 64 bits, as decimal text.
	case bigInt(String)
	/// A `Rat` by its numerator and denominator as decimal text.
	case rat(String, String)
	/// `Nil`.
	case nilValue
	/// A type object, by the name of its type: `(Any)` is `.type("Any")`.
	case type(String)
	/// A `List` with its elements; an element an array never assigned is
	/// `.type("Any")`.
	case list([ShownValue])
	/// An `Array` with its elements.
	case array([ShownValue])
	/// A `Slip` with its elements.
	case slip([ShownValue])
	/// A `Hash` or `Map`: its keys in the order of its entries, and the
	/// value under each.
	case hash([String], [ShownValue])
	/// A `Pair` with its key and its value.
	indirect case pair(ShownValue, ShownValue)

	init(integerLiteral value: Int64) {
		self = .int(value)
	}

	init(stringLiteral value: String) {
		self = .text(value)
	}

	init(booleanLiteral value: Bool) {
		self = .bool(value)
	}

	/// Reads a value; a container is read through.
	init(of value: Value, _ runtime: inout Runtime) {
		let content = runtime.heap.decont(value)
		if content.isInt {
			self = .int(content.intValue)
		} else if content.isNum {
			self = .num(content.numValue)
		} else if content.isBool {
			self = .bool(content.boolValue)
		} else if runtime.heap.isBigInt(content) {
			self = .bigInt(runtime.heap.intDecimalString(content))
		} else if runtime.heap.isRational(content) && !runtime.heap.isFatRational(content) {
			let numerator = runtime.heap.intDecimalString(runtime.heap.numerator(of: content))
			let denominator = runtime.heap.intDecimalString(runtime.heap.denominator(of: content))
			self = .rat(numerator, denominator)
		} else if content == runtime.nilValue {
			self = .nilValue
		} else if runtime.heap.isStr(content) {
			self = .text(runtime.heap.string(of: content))
		} else if runtime.heap.isList(content) {
			var elements: [ShownValue] = []
			let count = runtime.heap.listCount(content.ref)
			var index = 0
			while index < count {
				let slot = runtime.heap.listSlot(content.ref, Int64(index))
				if slot == .absent {
					elements.append(.type("Any"))
				} else {
					elements.append(ShownValue(of: slot, &runtime))
				}
				index += 1
			}
			if runtime.heap.isSlip(content) {
				self = .slip(elements)
			} else if runtime.heap.isArray(content) {
				self = .array(elements)
			} else {
				self = .list(elements)
			}
		} else if runtime.heap.isHash(content) {
			var keys: [String] = []
			var values: [ShownValue] = []
			var entry = 0
			while entry < runtime.heap.hashEntryCount(content.ref) {
				let key = runtime.heap.hashEntryKey(content.ref, entry)
				if !key.isAbsent {
					keys.append(runtime.heap.string(of: key))
					values.append(ShownValue(of: runtime.heap.hashEntrySlot(content.ref, entry), &runtime))
				}
				entry += 1
			}
			self = .hash(keys, values)
		} else if runtime.heap.isPair(content) {
			let key = ShownValue(of: runtime.heap.pairKey(content.ref), &runtime)
			self = .pair(key, ShownValue(of: runtime.heap.pairValue(content.ref), &runtime))
		} else {
			self = .type(runtime.typeName(of: content))
		}
	}

	var description: String {
		switch self {
		case .int(let value): return "Int \(value)"
		case .num(let value): return "Num \(value)"
		case .text(let value): return "Str \(value.debugDescription)"
		case .bool(let value): return value ? "True" : "False"
		case .bigInt(let value): return "big Int \(value)"
		case .rat(let numerator, let denominator): return "Rat \(numerator)/\(denominator)"
		case .nilValue: return "Nil"
		case .type(let name): return "(\(name))"
		case .list(let elements): return "List \(elements)"
		case .array(let elements): return "Array \(elements)"
		case .slip(let elements): return "Slip \(elements)"
		case .hash(let keys, let values): return "Hash \(Array(zip(keys, values)))"
		case .pair(let key, let value): return "Pair \(key) => \(value)"
		}
	}
}

// MARK: Stand-in routines

/// What the stand-in routines observed: the arguments of every `say`, and
/// the argument of every `probe`, in the order of the calls. A class,
/// because the closures of the routines outlive the call that registers
/// them.
final class CallRecorder: @unchecked Sendable {
	var says: [[ShownValue]] = []
	var probes: [ShownValue] = []
}

/// Registers the routines the tests use in place of the built-in library:
///
/// - `say`: records its arguments and returns `True`;
/// - `probe`: records its argument and returns it, to show how often and in
///   which order operands are evaluated;
/// - `infix:«+<»` and `infix:<**>`: shift and power on small non-negative
///   operands, so that the precedence examples that use them can run.
func registerStandIns(_ runtime: inout Runtime, recorder: CallRecorder) {
	runtime.registerRoutine("say") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
		var shown: [ShownValue] = []
		var index = 0
		while index < arguments.count {
			shown.append(ShownValue(of: arguments[index], &inner))
			index += 1
		}
		recorder.says.append(shown)
		return .bool(true)
	}
	runtime.registerRoutine("probe") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
		recorder.probes.append(ShownValue(of: arguments[0], &inner))
		return inner.heap.decont(arguments[0])
	}
	runtime.registerRoutine("infix:«+<»") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
		let value = inner.heap.decont(arguments[0])
		let amount = inner.heap.decont(arguments[1])
		guard value.isInt, amount.isInt, amount.intValue >= 0, amount.intValue < 32 else {
			throw inner.fail(.invalidOperand, "The stand-in shift takes small non-negative integers")
		}
		return .int(value.intValue << amount.intValue)
	}
	runtime.registerRoutine("infix:<**>") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
		let base = inner.heap.decont(arguments[0])
		let exponent = inner.heap.decont(arguments[1])
		guard base.isInt, exponent.isInt, exponent.intValue >= 0, exponent.intValue < 32 else {
			throw inner.fail(.invalidOperand, "The stand-in power takes small non-negative exponents")
		}
		var result: Int64 = 1
		var count: Int64 = 0
		while count < exponent.intValue {
			result = result &* base.intValue
			count += 1
		}
		return .int(result)
	}
}

/// A runtime with small reservations and the stand-in routines registered.
func makeCompilerRuntime(_ mode: HeapMode, recorder: CallRecorder, safepointInterval: Int = 4096) throws -> Runtime {
	var task = TaskConfiguration()
	task.safepointInterval = safepointInterval
	// The default backtracking stack reserves 256 MiB of address space per
	// runtime. A text of ten thousand letters matched with backtracking
	// needs a few entries per letter, so the stack is larger than in tests
	// that match nothing long, and still small.
	task.backtrackCapacity = 1 << 17
	task.registerCapacity = 1 << 16
	task.frameCapacity = 1 << 12
	var runtime = try Runtime(configuration: mode.configuration, task: task)
	registerStandIns(&runtime, recorder: recorder)
	return runtime
}

// MARK: Compiling and running

/// What one compilation unit came to.
enum UnitOutcome {
	/// The unit ran and returned a value.
	case value(ShownValue)
	/// The unit did not compile.
	case failure(ParseFailure)
	/// The unit compiled and failed while running.
	case fault(InternalFault)
	/// The compiler threw something that is not a `ParseFailure`.
	case unexpected(String)
}

/// The result of compiling and running one or more units in one runtime.
struct ProgramRun {
	var outcomes: [UnitOutcome]
	/// The arguments of every `say`, over all units.
	var says: [[ShownValue]]
	/// The argument of every `probe`, over all units.
	var probes: [ShownValue]

	/// The outcome of the last unit.
	var last: UnitOutcome {
		outcomes[outcomes.count - 1]
	}

	/// The value of the last unit, `nil` when it did not return one.
	var value: ShownValue? {
		if case .value(let shown) = last {
			return shown
		}
		return nil
	}

	/// The compile error of the last unit.
	var failure: ParseFailure? {
		if case .failure(let failure) = last {
			return failure
		}
		return nil
	}

	/// The run-time failure of the last unit.
	var fault: InternalFault? {
		if case .fault(let fault) = last {
			return fault
		}
		return nil
	}

	/// What a test prints when it expected a value and got something else.
	var summary: String {
		switch last {
		case .value(let shown): return "value \(shown)"
		case .failure(let failure): return "compile error \(failure.primary.typeName): \(failure.primary.message)"
		case .fault(let fault): return "fault \(fault.typeName) (\(fault.code)): \(fault.message)"
		case .unexpected(let text): return "unexpected error \(text)"
		}
	}
}

/// Compiles and runs one unit in a runtime. The code object is not rooted
/// by the compiler, so it is called before anything else allocates.
func runUnit(_ source: String, _ runtime: inout Runtime) -> UnitOutcome {
	let unit: CompiledUnit
	do {
		unit = try Compiler.compile(source, in: &runtime)
	} catch let failure as ParseFailure {
		return .failure(failure)
	} catch {
		return .unexpected(String(describing: error))
	}
	do throws(Raise) {
		let result = try runtime.call(.object(unit.code))
		return .value(ShownValue(of: result, &runtime))
	} catch {
		let fault = runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded")
		return .fault(fault)
	}
}

/// The stack of the thread compilation runs on in these tests. The threads
/// of the test framework have a stack of 512 KiB, and a debug build of the
/// generator uses well over a hundred KiB for every level of nested closures
/// in a program, so a deep program overflows it. The size is address space
/// that is reserved, not memory that is used.
private let compilationStackSize = 64 << 20

/// The result of a body that ran on another thread.
private final class ThreadResult<Value>: @unchecked Sendable {
	var result: Result<Value, any Error>?
}

/// Runs a body on a thread of its own with a large stack and waits for it.
///
/// What the body does is what it would do on the calling thread; only the
/// stack differs. What it returns or throws is handed back.
func onLargeStack<Value>(_ body: @escaping @Sendable () throws -> Value) throws -> Value {
	let box = ThreadResult<Value>()
	let finished = DispatchSemaphore(value: 0)
	let work = Thread {
		box.result = Result { try body() }
		finished.signal()
	}
	work.stackSize = compilationStackSize
	work.start()
	finished.wait()
	guard let result = box.result else {
		fatalError("the thread of the test ended without a result")
	}
	return try result.get()
}

/// Compiles and runs units one after another in one runtime, as a host
/// calling `evaluate` repeatedly would.
func runUnits(_ sources: [String], _ mode: HeapMode = .plain) throws -> ProgramRun {
	try onLargeStack {
		let recorder = CallRecorder()
		var runtime = try makeCompilerRuntime(mode, recorder: recorder)
		var outcomes: [UnitOutcome] = []
		for source in sources {
			outcomes.append(runUnit(source, &runtime))
		}
		return ProgramRun(outcomes: outcomes, says: recorder.says, probes: recorder.probes)
	}
}

/// Compiles and runs one unit.
func runProgram(_ source: String, _ mode: HeapMode = .plain) throws -> ProgramRun {
	try runUnits([source], mode)
}

/// The disassembly of a unit; fails the test when the unit does not compile.
func disassembly(of source: String, _ mode: HeapMode = .plain) throws -> [String] {
	try onLargeStack {
		let recorder = CallRecorder()
		var runtime = try makeCompilerRuntime(mode, recorder: recorder)
		let unit = try Compiler.compile(source, in: &runtime)
		return runtime.disassemble(unit.code)
	}
}

// MARK: Reading disassembled code

extension Array where Element == String {
	/// The instruction names, one per line, in order.
	var mnemonics: [String] {
		map { line in String(line.prefix { $0 != " " }) }
	}

	/// How many instructions have this name.
	func count(of mnemonic: String) -> Int {
		mnemonics.filter { $0 == mnemonic }.count
	}

	/// The positions of the instructions with this name.
	func positions(of mnemonic: String) -> [Int] {
		var found: [Int] = []
		for (index, name) in mnemonics.enumerated() where name == mnemonic {
			found.append(index)
		}
		return found
	}

	/// The lines of the instructions with this name.
	func lines(of mnemonic: String) -> [String] {
		filter { $0 == mnemonic || $0.hasPrefix(mnemonic + " ") }
	}
}

/// The ten comparisons fused with a jump.
let fusedJumpMnemonics: Set<String> = [
	"jumpIfEq", "jumpIfNe", "jumpIfLt", "jumpIfNotLt", "jumpIfLe",
	"jumpIfNotLe", "jumpIfGt", "jumpIfNotGt", "jumpIfGe", "jumpIfNotGe",
]

/// How many fused comparison jumps the code has.
func fusedJumpCount(_ lines: [String]) -> Int {
	lines.mnemonics.filter { fusedJumpMnemonics.contains($0) }.count
}
