// The code object: a heap object whose traced fields are the constant pool
// and whose payload points at the instructions.

/// One positional parameter of a code object, as dispatch and messages see
/// it.
public struct ParameterInfo: Sendable, Equatable {
	/// The name with its sigil, for example `$a`; empty when unknown.
	public var name: String
	/// The type an argument has to have. `Any` for a parameter declared
	/// without a type.
	public var type: TypeID

	/// Describes a parameter.
	public init(name: String = "", type: TypeID = .any) {
		self.name = name
		self.type = type
	}
}

/// The kinds of exceptions a handler can ask for, as a set.
///
/// An ordinary exception (`die`, a failed operation) is `catch`. The other
/// members are the control exceptions; a handler for a loop or a routine
/// names the ones it takes.
public struct ExceptionCategories: OptionSet, BitwiseCopyable, Sendable, Hashable {
	/// The raw bits.
	public var rawValue: UInt32

	/// Creates a set from raw bits.
	@inlinable @inline(__always)
	public init(rawValue: UInt32) {
		self.rawValue = rawValue
	}

	/// An ordinary exception.
	public static let `catch` = ExceptionCategories(rawValue: 1 << 0)
	/// `next`.
	public static let next = ExceptionCategories(rawValue: 1 << 1)
	/// `redo`.
	public static let redo = ExceptionCategories(rawValue: 1 << 2)
	/// `last`.
	public static let last = ExceptionCategories(rawValue: 1 << 3)
	/// `return`.
	public static let `return` = ExceptionCategories(rawValue: 1 << 4)
	/// `take`.
	public static let take = ExceptionCategories(rawValue: 1 << 5)
	/// `warn`.
	public static let warn = ExceptionCategories(rawValue: 1 << 6)
	/// `succeed`.
	public static let succeed = ExceptionCategories(rawValue: 1 << 7)
	/// `proceed`.
	public static let proceed = ExceptionCategories(rawValue: 1 << 8)
	/// `emit`.
	public static let emit = ExceptionCategories(rawValue: 1 << 9)
	/// `done`.
	public static let done = ExceptionCategories(rawValue: 1 << 10)
	/// Every control exception.
	public static let control = ExceptionCategories(rawValue: 0x7FE)
}

/// What the machine does when a handler takes an exception.
public enum HandlerAction: UInt8, Sendable, BitwiseCopyable {
	/// Drops every frame above the frame of the handler, stores the
	/// exception into the container in the handler's register and continues
	/// at the handler's target. This is `try`.
	case unwindAndStore = 0
}

/// One handler of a code object: a range of instructions and what happens to
/// an exception that passes a frame whose execution is inside that range.
///
/// Handlers are data of the code, not something a running program pushes and
/// pops: entering and leaving a protected range costs nothing. The handlers
/// in force at any moment are found from the frames and the instruction each
/// of them is at. A frame is "inside" a range when the instruction it is
/// executing, or the call it is waiting in, lies in it.
public struct HandlerInfo: BitwiseCopyable, Sendable, Equatable {
	/// Index of the first instruction word of the protected range.
	public var start: UInt32
	/// Index of the first instruction word after the range.
	public var end: UInt32
	/// Index of the instruction word where execution continues.
	public var target: UInt32
	/// The exceptions the handler takes.
	public var categories: ExceptionCategories
	/// The register the action works with.
	public var register: UInt16
	/// What happens when the handler takes an exception.
	public var action: HandlerAction

	/// Describes a handler.
	public init(start: UInt32, end: UInt32, target: UInt32, categories: ExceptionCategories, register: UInt16, action: HandlerAction) {
		self.start = start
		self.end = end
		self.target = target
		self.categories = categories
		self.register = register
		self.action = action
	}
}

// Owns the instruction buffer and the data nobody reads while running. A
// class, so that the buffers are freed exactly when the payload of the code
// object is deinitialized; the loop never touches it.
final class CodeOwner {
	let instructions: UnsafeMutablePointer<UInt64>
	let instructionCount: Int
	let name: String
	// The name of the source the code was compiled from, as its user gave
	// it; empty when unknown.
	let sourceName: String
	// One entry per instruction word; 0 means "no line known".
	let lines: [UInt32]
	let parameters: [ParameterInfo]
	let captureSources: UnsafeMutablePointer<UInt32>
	let handlers: UnsafeMutablePointer<HandlerInfo>

	init(
		instructions: UnsafeMutablePointer<UInt64>,
		instructionCount: Int,
		name: String,
		sourceName: String,
		lines: [UInt32],
		parameters: [ParameterInfo],
		captureSources: UnsafeMutablePointer<UInt32>,
		handlers: UnsafeMutablePointer<HandlerInfo>
	) {
		self.instructions = instructions
		self.instructionCount = instructionCount
		self.name = name
		self.sourceName = sourceName
		self.lines = lines
		self.parameters = parameters
		self.captureSources = captureSources
		self.handlers = handlers
	}

	deinit {
		instructions.deallocate()
		captureSources.deallocate()
		handlers.deallocate()
	}
}

// What a call needs to know about its callee, in one place.
//
// The payload of a code object starts with it, and the untraced bytes of a
// closure are a copy of it. A call therefore reads the same bytes at the same
// place whichever of the two it is given, and calling a closure takes no
// step through its code object.
//
// The pointers lead into the code object: its instruction buffer and its
// constant pool. A closure keeps its code object alive, and objects do not
// move, so its copy stays valid.
//
// A call reads the fields one by one, through the raw pointer to the entry
// and at the moment it needs each: the two kinds of cell keep the entry under
// different payload types, and a call that loaded the whole entry up front
// would have to carry all of it across the zeroing of the new frame.
struct CodeEntry: BitwiseCopyable {
	var instructions: UnsafeMutablePointer<UInt64>
	var constants: UnsafePointer<Value>
	var registerCount: Int32
	// The number of positional arguments a call has to pass to take the
	// short way in. A signature that is not "exactly this many positionals"
	// will store a count no call can pass, and bind in the slow path.
	var parameterCount: Int32

	// The first instruction of the code.
	@inline(__always)
	static func instructions(_ entry: UnsafeMutableRawPointer) -> UnsafePointer<UInt64> {
		UnsafePointer(entry.load(as: UnsafeMutablePointer<UInt64>.self))
	}

	// The constant pool of the code.
	@inline(__always)
	static func constants(_ entry: UnsafeMutableRawPointer) -> UnsafePointer<Value> {
		entry.load(fromByteOffset: 8, as: UnsafePointer<Value>.self)
	}

	@inline(__always)
	static func registerCount(_ entry: UnsafeMutableRawPointer) -> Int {
		Int(entry.load(fromByteOffset: 16, as: Int32.self))
	}

	@inline(__always)
	static func parameterCount(_ entry: UnsafeMutableRawPointer) -> Int {
		Int(entry.load(fromByteOffset: 20, as: Int32.self))
	}

	// Stops the process when the fields do not lie where the accessors
	// above read them. Run once per runtime.
	static func verifyLayout() {
		precondition(
			MemoryLayout<CodeEntry>.offset(of: \.instructions) == 0
				&& MemoryLayout<CodeEntry>.offset(of: \.constants) == 8
				&& MemoryLayout<CodeEntry>.offset(of: \.registerCount) == 16
				&& MemoryLayout<CodeEntry>.offset(of: \.parameterCount) == 20
				&& MemoryLayout<CodePayload>.offset(of: \.entry) == 0,
			"the entry of a code object is not laid out as calls read it"
		)
	}
}

// The payload of a code object. What a call needs lies first, as plain
// fields; the rest is read by the slow paths.
struct CodePayload {
	var entry: CodeEntry
	let instructionCount: Int32
	// The fewest arguments a call may pass; the most is the parameter count
	// of the entry. The parameters in between are optional: a call that
	// leaves them out finds their registers absent.
	let requiredParameterCount: Int32
	// Where the maker of a closure finds each captured value: bit 16 set
	// for a capture of the running closure, clear for a register of the
	// running frame; the low 16 bits are the index.
	let captureCount: Int32
	let captureSources: UnsafeMutablePointer<UInt32>
	// Innermost ranges first.
	let handlerCount: Int32
	let handlers: UnsafeMutablePointer<HandlerInfo>
	// The type of the closures made from the code.
	let closureType: TypeID
	// The register that holds the container of `$/` while the code runs, or
	// -1 when the code has no use for one. A routine that matches on behalf
	// of its caller finds the caller's `$/` here.
	let matchRegister: Int32
	let owner: CodeOwner
}

enum CaptureSource {
	static let fromCapture: UInt32 = 1 << 16
}

extension Heap {
	/// Tells whether a value is a bare code object. A container reference is
	/// not; read its content first. A closure is not either: see
	/// ``isClosure(_:)`` and ``isInvocable(_:)``.
	@inlinable @inline(__always)
	public func isCode(_ value: Value) -> Bool {
		value.isObject && header(of: value.ref).payloadKind.raw == PayloadKind.code.raw
	}

	/// Tells whether a value is a closure. A container reference is not;
	/// read its content first.
	@inlinable @inline(__always)
	public func isClosure(_ value: Value) -> Bool {
		value.isObject && header(of: value.ref).payloadKind.raw == PayloadKind.closure.raw
	}

	/// Tells whether a value can be given a frame as it is: a closure or a
	/// bare code object. A dispatcher is callable too, but has to choose a
	/// candidate first.
	@inlinable @inline(__always)
	public func isInvocable(_ value: Value) -> Bool {
		guard value.isObject else {
			return false
		}
		let kind = header(of: value.ref).payloadKind.raw
		return kind == PayloadKind.closure.raw || kind == PayloadKind.code.raw
	}

	// The code object behind a closure, or the code object itself.
	@inline(__always)
	func codeObject(of callee: ObjRef) -> ObjRef {
		if header(of: callee).payloadKind.raw == PayloadKind.closure.raw {
			return field(callee, ClosureLayout.code).ref
		}
		return callee
	}

	@inline(__always)
	func codePayload(_ code: ObjRef) -> UnsafeMutablePointer<CodePayload> {
		payload(of: code, as: CodePayload.self)
	}

	/// The bare code object a callable runs.
	///
	/// - Parameter callable: A closure or a code object.
	public func code(of callable: ObjRef) -> ObjRef {
		codeObject(of: callable)
	}

	/// Number of registers a frame of the code object has.
	public func registerCount(of code: ObjRef) -> Int {
		Int(codePayload(code).pointee.entry.registerCount)
	}

	/// The largest number of arguments the code object takes. They arrive
	/// in registers `0 ..< parameterCount`.
	public func parameterCount(of code: ObjRef) -> Int {
		Int(codePayload(code).pointee.entry.parameterCount)
	}

	/// The smallest number of arguments the code object takes.
	public func requiredParameterCount(of code: ObjRef) -> Int {
		Int(codePayload(code).pointee.requiredParameterCount)
	}

	/// The parameters of the code object, in order.
	public func parameters(of code: ObjRef) -> [ParameterInfo] {
		codePayload(code).pointee.owner.parameters
	}

	/// Number of values a closure of the code object captures.
	public func captureCount(of code: ObjRef) -> Int {
		Int(codePayload(code).pointee.captureCount)
	}

	/// The type of the closures made from the code object.
	public func closureType(of code: ObjRef) -> TypeID {
		codePayload(code).pointee.closureType
	}

	/// The register that holds the container of `$/` in a frame of the code
	/// object; `nil` when the code declared none.
	public func matchRegister(of code: ObjRef) -> Int? {
		let register = codePayload(code).pointee.matchRegister
		return register < 0 ? nil : Int(register)
	}

	/// The handlers of the code object, in the order they are tried.
	public func handlers(of code: ObjRef) -> [HandlerInfo] {
		let info = codePayload(code)
		var result: [HandlerInfo] = []
		var index = 0
		while index < Int(info.pointee.handlerCount) {
			result.append(info.pointee.handlers[index])
			index += 1
		}
		return result
	}

	/// Number of instruction words of the code object.
	public func instructionCount(of code: ObjRef) -> Int {
		Int(codePayload(code).pointee.instructionCount)
	}

	/// Number of constants of the code object.
	public func constantCount(of code: ObjRef) -> Int {
		Int(header(of: code).fieldCount)
	}

	/// A constant of the code object.
	public func constant(_ index: Int, of code: ObjRef) -> Value {
		field(code, index)
	}

	/// The name given to the code object when it was built, for messages.
	public func name(ofCode code: ObjRef) -> String {
		codePayload(code).pointee.owner.name
	}

	/// The name of the source the code object was compiled from, exactly
	/// as it was given to the compiler: a file path, or `-e`. Empty when
	/// the code was built without one.
	public func sourceName(ofCode code: ObjRef) -> String {
		codePayload(code).pointee.owner.sourceName
	}

	/// The source line recorded for an instruction of the code object.
	///
	/// - Parameters:
	///   - instruction: Index of the instruction word.
	///   - code: The code object.
	/// - Returns: The line, or `nil` when none was recorded.
	public func line(ofInstruction instruction: Int, in code: ObjRef) -> Int? {
		let owner = codePayload(code).pointee.owner
		guard instruction >= 0 && instruction < owner.lines.count else {
			return nil
		}
		let line = owner.lines[instruction]
		return line == 0 ? nil : Int(line)
	}
}
