// The assembler: collects instructions, labels and constants of one block
// and turns them into a code object.

/// A register of the frame being assembled.
public struct Register: Hashable, Sendable {
	/// Number of the register within the frame.
	public var index: UInt16

	/// Names a register by number. Code that manages registers itself (a
	/// compiler with its own allocator) tells the builder how many it uses
	/// with ``CodeBuilder/reserveRegisters(_:)``.
	public init(_ index: Int) {
		precondition(index >= 0 && index <= Int(UInt16.max), "register number out of range")
		self.index = UInt16(index)
	}

	/// The register `distance` places after this one. Calls take their
	/// arguments from consecutive registers.
	public func advanced(by distance: Int) -> Register {
		Register(Int(index) + distance)
	}
}

/// A position in the code that jumps refer to.
public struct Label: Hashable, Sendable {
	let id: Int
}

/// An entry of the constant pool being assembled.
public struct Constant: Hashable, Sendable {
	/// Index of the entry in the pool.
	public let index: Int
}

/// One argument register of a call site, see
/// ``CodeBuilder/constant(callSite:)``.
public enum CallSiteArgument: Equatable, Sendable {
	/// A positional argument.
	case positional
	/// An argument passed under a name.
	case named(Symbol)
	/// An argument written with `|`: a positional object gives its elements
	/// as positional arguments, a hash or a pair its entries as named ones,
	/// anything else is one positional argument.
	case flattened
}

/// What the register in front of the arguments of a described call holds,
/// see ``CodeBuilder/constant(callSite:callee:)``.
public enum CallSiteCallee: Equatable, Sendable {
	/// Something to call: a closure, a code object, a dispatcher.
	case value
	/// The symbol of a method name, as an `Int`. The method is looked up
	/// when the call runs on the first argument, the invocant, which is
	/// positional and holds no container. A method written in Swift is
	/// called with the named arguments beside the positional ones.
	case methodName
	/// The number of a native function, as an `Int`: a built-in routine
	/// called with arguments passed by name or flattened.
	case native
}

// The layout of a call site constant: 32-bit words.
//
//   word 0   flags: `flattens`, and what the callee register holds
//            (`calleeIsMethodName`, `calleeIsNative`; neither for a value
//            to call)
//
// without `flattens`:
//   word 1   number of positional argument registers; they come first
//   word 2   number of named argument registers, which follow them
//   word 3…  the symbol of the name of each named argument
//
// with `flattens`:
//   word 1   number of argument registers
//   word 2   0
//   word 3…  two words per register: its kind and, for a named argument,
//            the symbol of its name
enum CallSite {
	static let flattens: UInt32 = 1
	static let calleeIsMethodName: UInt32 = 2
	static let calleeIsNative: UInt32 = 4

	static let positional: UInt32 = 0
	static let named: UInt32 = 1
	static let flattened: UInt32 = 2
}

/// A block that cannot be encoded.
public enum CodeBuilderError: Error, Sendable, Equatable {
	/// The block uses more registers than an operand can number.
	case tooManyRegisters(Int)
	/// A method name landed in the constant pool beyond the reach of the
	/// 16-bit operand of a method call.
	case methodNameOutOfReach(Int)
	/// A native function has a number beyond the reach of the 16-bit
	/// operand of a native call.
	case nativeOutOfReach(NativeID)
}

/// Assembles one code object.
///
/// ```swift
/// var builder = CodeBuilder(name: "double", parameterCount: 1)
/// let result = builder.newRegister()
/// builder.emit(.add, result, builder.parameter(0), builder.parameter(0))
/// builder.emit(.ret, result)
/// let code = try builder.finish(&runtime)
/// ```
///
/// The builder keeps everything in Swift collections and creates heap
/// objects only in ``finish(_:)``, so nothing it holds needs rooting while
/// the block is being assembled. The exception is
/// ``constant(rooted:)``, whose argument the caller keeps alive.
///
/// Misuse that is a programming error (an operand of the wrong kind, a label
/// bound twice or never) stops the process. Limits a large program can run
/// into are reported by `finish` as ``CodeBuilderError``.
public struct CodeBuilder {
	enum PendingConstant {
		case value(Value)
		case string(String)
		case typeObject(TypeID)
		case descriptor(constraint: TypeID, defaultType: TypeID, name: String, isRW: Bool, definedness: ParameterInfo.Definedness)
		case integer(digits: [UInt8], radix: Int, negative: Bool)
		case rational(numerator: [UInt8], denominator: [UInt8], radix: Int, negative: Bool)
		case complex(re: Double, im: Double)
		case bytes([UInt8])
		case nativeDescriptor(native: ParameterInfo.Native, name: String)
		case label(name: String, line: Int)
	}

	struct PendingDynamic {
		var name: UInt32
		var register: UInt16
		// Labels; -1 for a variable that is in scope everywhere.
		var start: Int
		var end: Int
		var isBoxed: Bool
	}

	struct PendingInstruction {
		var opcode: Opcode
		// For the opcode `regex`, the raw value of the regex instruction.
		var sub: UInt8
		var a: UInt16
		var b: UInt16
		var c: UInt16
		var wide: Int32
		// The label a jump goes to, or -1.
		var label: Int
		var line: UInt32
		// Set by `finish` for a fused comparison whose target is out of the
		// reach of 16 bits; such an instruction takes two words.
		var isLong: Bool
	}

	struct PendingHandler {
		var start: Int
		var end: Int
		var target: Int
		var categories: ExceptionCategories
		var register: UInt16
		var action: HandlerAction
		var block: UInt16 = HandlerInfo.noRegister
		var group: UInt16 = 0
		// A constant index, or -1.
		var label: Int = -1
		var mark: UInt16 = HandlerInfo.noRegister
	}

	struct PendingLeave {
		// Labels.
		var start: Int
		var end: Int
		var register: UInt16
		var kind: LeaveInfo.Kind = .call
		var argument: UInt16 = LeaveInfo.noRegister
		var outcome: UInt16 = LeaveInfo.noRegister
		var flags: LeaveInfo.Flags = []
	}

	let name: String
	let parameterCount: Int
	var registerCount: Int
	var parameters: [ParameterInfo]
	var captureSources: [UInt32] = []
	var handlers: [PendingHandler] = []
	var leaves: [PendingLeave] = []
	var dynamics: [PendingDynamic] = []
	// The variables listed by name only; they follow the dynamic ones in
	// the table of the code object.
	var lexicals: [PendingDynamic] = []

	/// Number of parameters, counted from the last, that a call may leave
	/// out. The register of a parameter that was left out is absent when
	/// the code starts.
	public var optionalParameterCount = 0

	/// The type of the closures made from the code: `Block` unless set.
	/// A routine declared with `sub` sets `Sub`, a regex `Regex`.
	public var closureType: TypeID = .block

	/// The register that holds the container of `$/` for the whole run of
	/// the code, loaded there before the first call the code makes; `nil`
	/// when the code has no `$/`. A built-in that matches on behalf of its
	/// caller (`Regex.ACCEPTS`, later `match`, `subst`, `parse`) stores its
	/// result through it, see ``Runtime/setCallerMatch(_:)``.
	public var matchRegister: Register?

	/// The name of the source the code is compiled from, as the user of
	/// the compiler gave it: what a program is told when it asks where it
	/// was called from. Empty when there is none.
	public var sourceName = ""

	/// The type the code is declared to return; what `.of` and `.returns`
	/// of its closures answer. `Mu` for code that declares none. The
	/// check of a returned value is code the compiler emits; this is only
	/// what the code says of itself.
	public var returnType = TypeID.mu

	/// What the signature says as a whole beyond its parameters and
	/// ``returnType``: where `;;` stands, and what is written after `-->`
	/// when it is more than the name of a type. Nothing in a call reads
	/// it.
	public var signatureNotes = SignatureNotes()

	/// Whether a call binds its arguments to the parameters one by one, as
	/// ``declareParameter(_:_:)`` describes them: by position and by name,
	/// with optional parameters, parameters that collect the rest and a
	/// check of every type. Such code is never entered the short way.
	///
	/// Left false, the code takes a row of positional arguments as they
	/// lie, of which the last ``optionalParameterCount`` may be left out;
	/// the types of the parameters then only serve the choice among `multi`
	/// candidates.
	public var bindsSignature = false

	/// The register that holds the activation token of a routine: a
	/// container made anew at every entry, before the first call the code
	/// makes. A `return` in a block nested in the routine names the token,
	/// and ends the frame that holds it (``emitReturnFrom(_:token:)``).
	/// `nil` for code out of whose nested blocks nothing returns.
	public var returnRegister: Register?

	/// True for a `proto` whose body is `{*}` alone. The dispatcher it is
	/// given to checks the arguments of a call against its signature and
	/// goes on to the candidates without running it.
	public var isOnlyStar = false

	/// Whether a call may pass named arguments the signature has no
	/// parameter for: they are passed over, and nothing is made to hold
	/// them. A method that never reads its `%_` sets this instead of
	/// declaring a parameter that collects them, and so keeps the short
	/// way in for a call without named arguments.
	public var ignoresUnexpectedNamed = false

	/// True for a `multi` candidate declared `is default`: among several
	/// candidates that take a call equally well, it is the one called.
	public var isDefaultCandidate = false

	/// True for code that only gives a value written out as a literal: a
	/// number, a string, a truth value. Whoever asks for the default of an
	/// attribute gets that value in place of the code.
	public var givesLiteral = false

	/// True for a `multi` candidate: code a dispatcher enters after it
	/// has looked at the types of the arguments. When the signature is
	/// not bound, a call that names the candidate itself goes the long
	/// way, where its types are checked.
	public var isChosenByTypes = false

	/// True for a method whose first parameter, the invocant, has a type
	/// that only the way a method call finds the method vouches for. When
	/// the signature is not bound, a method call still enters the code the
	/// short way, and a call of the code as a value goes the long way,
	/// where the invocant is checked. A signature that is bound checks it
	/// in every call.
	public var invocantIsFoundByType = false

	/// What the declaration of the routine says about it beyond its
	/// signature: the traits that change nothing in a call. They are kept
	/// in the code object, where ``Heap/marks(ofCode:)`` reads them.
	public var marks: RoutineMarks = []

	var instructions: [PendingInstruction] = []
	// For each label, the index of the instruction it stands in front of,
	// or -1 while it is not bound.
	var labelPositions: [Int] = []
	var constants: [PendingConstant] = []
	var integerConstants: [Int64: Int] = [:]
	var stringConstants: [String: Int] = [:]

	/// The source line stamped on the instructions emitted from now on;
	/// 0 means "no line".
	public var currentLine = 0

	/// Starts a block.
	///
	/// - Parameters:
	///   - name: A name for messages and disassembly.
	///   - parameterCount: Number of arguments the block takes; they arrive
	///     in registers `0 ..< parameterCount`.
	public init(name: String = "", parameterCount: Int = 0) {
		precondition(parameterCount >= 0, "negative parameter count")
		self.name = name
		self.parameterCount = parameterCount
		registerCount = parameterCount
		parameters = [ParameterInfo](repeating: ParameterInfo(), count: parameterCount)
	}

	// MARK: Parameters and captures

	/// Describes a parameter: its name for messages and the type an
	/// argument has to have for the code to be chosen among `multi`
	/// candidates. A parameter that is not described has no name and takes
	/// `Any`.
	///
	/// - Parameters:
	///   - index: The position of the parameter.
	///   - name: The name with its sigil, for example `$a`.
	///   - type: The nominal type of the parameter.
	public mutating func declareParameter(_ index: Int, name: String, type: TypeID = .any) {
		precondition(index >= 0 && index < parameterCount, "no such parameter")
		parameters[index] = ParameterInfo(name: name, type: type)
	}

	/// Describes a parameter in full. What the description says beyond the
	/// name and the type takes effect only in code that binds its
	/// signature (``bindsSignature``).
	///
	/// - Parameters:
	///   - index: The position of the parameter in the signature, which is
	///     also the register a call puts its argument in. The positional
	///     parameters come first.
	///   - info: The description.
	public mutating func declareParameter(_ index: Int, _ info: ParameterInfo) {
		precondition(index >= 0 && index < parameterCount, "no such parameter")
		parameters[index] = info
	}

	/// Declares that a closure of this code captures a register of the
	/// frame that makes the closure.
	///
	/// The code being assembled here is nested in other code. When that
	/// outer code executes ``Opcode/closure`` on this code object, the
	/// value of `register` in the outer frame at that moment becomes the
	/// capture; this code reads it with
	/// ``emitLoadCapture(_:_:)``. A captured variable is its container, so
	/// both sides see every later assignment.
	///
	/// - Parameter register: A register of the outer frame.
	/// - Returns: The index of the capture in this code.
	public mutating func capture(register: Register) -> Int {
		captureSources.append(UInt32(register.index))
		return captureSources.count - 1
	}

	/// Declares that a closure of this code captures a value the closure
	/// that makes it has captured itself: a variable of a scope further
	/// out.
	///
	/// - Parameter index: The index of the capture in the outer code.
	/// - Returns: The index of the capture in this code.
	public mutating func capture(outerCapture index: Int) -> Int {
		precondition(index >= 0 && index <= Int(UInt16.max), "capture index out of range")
		captureSources.append(CaptureSource.fromCapture | UInt32(index))
		return captureSources.count - 1
	}

	/// Declares a capture that is taken from nowhere: every closure
	/// ``Opcode/closure`` makes of this code gets a new, untyped `Scalar`
	/// in its place, which nothing else holds. This is where code keeps
	/// what belongs to one closure and to no other, from one call of that
	/// closure to the next.
	///
	/// A closure made from Swift (``Runtime/makeClosure(of:capturing:)``)
	/// is handed a container for the capture like any other captured
	/// variable.
	///
	/// - Returns: The index of the capture in this code.
	public mutating func captureFresh() -> Int {
		captureSources.append(CaptureSource.fresh)
		return captureSources.count - 1
	}

	/// Declares that a capture taken from the surrounding code belongs to
	/// one closure all the same: a clone of a closure of this code
	/// (``Runtime/cloneClosure(_:)``) gets a new, empty container of the
	/// kind the original holds (a `Scalar` with the same descriptor, an
	/// `Array`, a `Hash`) in its place. Closures the surrounding code
	/// makes share what that code holds, as before.
	///
	/// This is what the home of a `state` variable is when it lies in the
	/// code around the block: each clone of the block has its own.
	///
	/// - Parameter index: The index of a capture declared with
	///   ``capture(register:)`` or ``capture(outerCapture:)``.
	public mutating func renewCaptureOnClone(_ index: Int) {
		precondition(index >= 0 && index < captureSources.count, "capture index out of range")
		captureSources[index] |= CaptureSource.renewedByClone
	}

	/// Number of captures declared so far.
	public var captureCount: Int { captureSources.count }

	// MARK: Handlers

	/// Protects a range of instructions the way `try` does: an exception
	/// thrown while the frame is inside the range, in this code or in
	/// anything it calls, is stored into a container of this frame, and the
	/// frame continues at `target` with every frame above it gone.
	///
	/// Add the handler of an inner range before the handler of a range
	/// around it: handlers are tried in the order they were added.
	///
	/// - Parameters:
	///   - start: The first protected instruction.
	///   - end: The first instruction after the range.
	///   - target: Where the frame continues.
	///   - categories: The exceptions the handler takes.
	///   - register: The register that holds the container the exception
	///     is stored into (the frame's `$!`).
	public mutating func addHandler(from start: Label, to end: Label, target: Label, categories: ExceptionCategories = .catch, storingInto register: Register) {
		handlers.append(PendingHandler(
			start: start.id,
			end: end.id,
			target: target.id,
			categories: categories,
			register: register.index,
			action: .unwindAndStore
		))
	}

	/// Gives a range of instructions the handler of a loop: a `next`,
	/// `last` or `redo` thrown from a frame further in while this frame is
	/// inside the range ends every frame above this one, and this frame
	/// continues at `target`. Code of the frame itself does not need the
	/// handler: it jumps.
	///
	/// A loop adds one handler for each place it continues at. Handlers
	/// are tried in the order they were added: the handlers of an inner
	/// loop come before those of a loop around it.
	///
	/// - Parameters:
	///   - start: The first instruction of the range, the body of the loop.
	///   - end: The first instruction after the range.
	///   - target: Where the frame continues.
	///   - categories: What the handler takes: `.next`, `.last`, `.redo`.
	///   - label: The label of the loop, a constant of this code
	///     (``constant(label:line:)`` or ``constant(rooted:)``); `nil` for
	///     a loop without one. An exception thrown with a label is taken
	///     only when it is this very object.
	public mutating func addLoopHandler(from start: Label, to end: Label, target: Label, categories: ExceptionCategories, label: Constant? = nil) {
		handlers.append(PendingHandler(
			start: start.id,
			end: end.id,
			target: target.id,
			categories: categories,
			register: HandlerInfo.noRegister,
			action: .unwindAndJump,
			label: label?.index ?? -1
		))
	}

	/// Gives a range of instructions a handler that takes a value along:
	/// a control exception of one of the categories, thrown from a frame
	/// further in while this frame is inside the range, ends every frame
	/// above this one, the value it was thrown with is put into
	/// `register`, as it is, and this frame continues at `target`. This
	/// is the handler of a `when` block for `succeed`.
	///
	/// - Parameters:
	///   - start: The first instruction of the range.
	///   - end: The first instruction after the range.
	///   - target: Where the frame continues.
	///   - categories: What the handler takes.
	///   - register: The register that gets the value.
	public mutating func addValueHandler(from start: Label, to end: Label, target: Label, categories: ExceptionCategories, deliveringInto register: Register) {
		handlers.append(PendingHandler(
			start: start.id,
			end: end.id,
			target: target.id,
			categories: categories,
			register: register.index,
			action: .unwindAndDeliver
		))
	}

	/// Whether a handler added so far keeps the mark of warning scopes in
	/// `register` (``HandlerInfo/mark``).
	///
	/// No two ranges of one code may keep their marks in the same
	/// register. Native code that warns tells the ranges a frame is in by
	/// the registers alone, so a register that also served a range that is
	/// over would make the handler of that range look in force as well,
	/// and native code would find it first when it stands in front.
	public func isWarningMark(_ register: Register) -> Bool {
		handlers.contains { $0.mark == register.index }
	}

	/// Gives a range of instructions a handler that silences: a control
	/// exception of one of the categories, thrown while the frame is
	/// inside the range, in this code or in anything it calls, is over at
	/// once, and the code that threw it goes on behind the instruction
	/// that threw. No frame is dropped and nothing is written. This is
	/// `quietly`, for `.warn`.
	///
	/// - Parameters:
	///   - start: The first instruction of the range.
	///   - end: The first instruction after the range.
	///   - categories: What the handler takes; only what can go on where
	///     it was thrown makes sense here.
	///   - mark: The register that holds the mark of warning scopes while
	///     the frame is inside the range (``HandlerInfo/mark``); `nil`
	///     for a handler native code does not have to find.
	public mutating func addResumeHandler(from start: Label, to end: Label, categories: ExceptionCategories, mark: Register? = nil) {
		handlers.append(PendingHandler(
			start: start.id,
			end: end.id,
			// Never gone to; a handler has to name some place.
			target: start.id,
			categories: categories,
			register: HandlerInfo.noRegister,
			action: .resume,
			mark: mark?.index ?? HandlerInfo.noRegister
		))
	}

	/// Gives a range of instructions a handler that is a block of the
	/// program: `CATCH` or `CONTROL`.
	///
	/// An exception of one of the categories, thrown while the frame is
	/// inside the range, in this code or in anything it calls, calls the
	/// closure in `block` with the exception as its one argument. The call
	/// is made on top of the frames that are alive: the frame that threw
	/// and everything between it and this frame stay as they are while the
	/// block runs.
	///
	/// The code of the block ends with ``emitEndHandler(_:)`` instead of
	/// `ret`. When it ends having taken the exception, the frames above
	/// this one are given up, the exception is stored into the container
	/// in `register`, and this frame continues at `target`. When it ends
	/// without, the exception goes on to the next handler. While the block
	/// runs, no handler of the same group takes what it throws.
	///
	/// - Parameters:
	///   - start: The first protected instruction.
	///   - end: The first instruction after the range.
	///   - target: Where the frame continues after the block has taken an
	///     exception.
	///   - categories: `.catch` for `CATCH`; `.control` for `CONTROL`.
	///   - block: The register that holds the closure for the whole range.
	///   - register: The register that holds the container the exception
	///     is stored into once it is taken (the `$!` of the code around
	///     the block); `nil` to store nothing.
	///   - group: A number other than 0 shared by the handlers of one
	///     block of the program and by no other handler of this code; 0
	///     for a handler that stands alone.
	///   - mark: For a handler that takes warnings, the register that
	///     holds the mark of warning scopes while the frame is inside the
	///     range (``HandlerInfo/mark``); `nil` for a handler native code
	///     does not have to find.
	public mutating func addBlockHandler(
		from start: Label,
		to end: Label,
		target: Label,
		categories: ExceptionCategories,
		block: Register,
		storingInto register: Register? = nil,
		group: Int = 0,
		mark: Register? = nil
	) {
		precondition(group >= 0 && group <= Int(UInt16.max), "handler group out of range")
		handlers.append(PendingHandler(
			start: start.id,
			end: end.id,
			target: target.id,
			categories: categories,
			register: register?.index ?? HandlerInfo.noRegister,
			action: .invoke,
			block: block.index,
			group: UInt16(group),
			mark: mark?.index ?? HandlerInfo.noRegister
		))
	}

	// MARK: Leave actions

	/// Declares a closure that runs whenever the frame leaves a range of
	/// instructions: at the end of the scope, by a jump out of it, by a
	/// return, and when an exception or a control exception ends the scope
	/// from further in.
	///
	/// The machine runs the action when it gives the frame up or cuts it
	/// back to a handler. Code that leaves the range itself asks for it:
	/// ``emitLeave(to:)`` in place of the jump out of the range (also
	/// where the code would simply run past the end of the range), and
	/// ``emitLeaveReturn(_:)`` in place of `ret`.
	///
	/// Actions run in the order they were added: add those of an inner
	/// range before those of a range around it, and within one range the
	/// one declared last first. A failure in one of them does not stop the
	/// others; it is thrown when all have run, in place of whatever was
	/// ending the scope.
	///
	/// - Parameters:
	///   - start: The first instruction of the range.
	///   - end: The first instruction after it.
	///   - register: The register that holds the closure, which takes no
	///     arguments. A register that holds nothing callable when the range
	///     is left is passed over.
	public mutating func addLeaveAction(from start: Label, to end: Label, running register: Register) {
		leaves.append(PendingLeave(start: start.id, end: end.id, register: register.index))
	}

	/// Declares a closure that runs whenever the frame leaves a range of
	/// instructions, like ``addLeaveAction(from:to:running:)``, and says
	/// what the closure is called with and when.
	///
	/// - Parameters:
	///   - start: The first instruction of the range.
	///   - end: The first instruction after it.
	///   - register: The register that holds the closure. A register that
	///     holds nothing callable when the range is left is passed over.
	///   - argument: The register whose content the closure is called
	///     with, as it is: a variable is passed as its container. Nil for
	///     a closure that takes no arguments.
	///   - outcome: For a closure that depends on how the scope ended and
	///     whose range is not the body of the code: the register the code
	///     stores the value of the scope in right before
	///     ``emitLeave(to:)`` at the end of the scope, and clears at its
	///     entry. The scope has succeeded when the register holds a
	///     defined value.
	///   - flags: When the closure runs; ``LeaveInfo/Flags/frameScope``
	///     for a range that is the body of the code, whose outcome is the
	///     value given to ``emitLeaveReturn(_:)`` or returned from further
	///     in.
	public mutating func addLeaveAction(
		from start: Label,
		to end: Label,
		running register: Register,
		passing argument: Register?,
		outcome: Register? = nil,
		flags: LeaveInfo.Flags = []
	) {
		leaves.append(PendingLeave(
			start: start.id,
			end: end.id,
			register: register.index,
			kind: .call,
			argument: argument?.index ?? LeaveInfo.noRegister,
			outcome: outcome?.index ?? LeaveInfo.noRegister,
			flags: flags
		))
	}

	/// Declares that what a scope has localized is put back whenever the
	/// frame leaves a range of instructions: the values of the variables
	/// and elements named to ``CoreIntrinsics/localize``,
	/// ``CoreIntrinsics/localizeAtPosition`` and
	/// ``CoreIntrinsics/localizeAtKey`` with the list of this scope. The
	/// machine does that itself; no code of the program runs.
	///
	/// The order among the actions of the code is that of
	/// ``addLeaveAction(from:to:running:)``: add this one before the
	/// closures of the same range to have everything put back before any
	/// of them runs.
	///
	/// - Parameters:
	///   - start: The first instruction of the range.
	///   - end: The first instruction after it.
	///   - list: The register of the list
	///     (``CoreIntrinsics/restoreList``). The code clears it at the
	///     entry of the scope; a register that holds no list when the
	///     range is left is passed over.
	///   - outcome: As for a closure; what was localized only until the
	///     scope succeeds is put back when the register holds no defined
	///     value. Nil when nothing in the scope depends on its outcome.
	///   - isFrameScope: Whether the range is the body of the code: a
	///     return from inside the range then decides by the value
	///     returned.
	public mutating func addRestoreAction(
		from start: Label,
		to end: Label,
		list: Register,
		outcome: Register? = nil,
		isFrameScope: Bool = false
	) {
		leaves.append(PendingLeave(
			start: start.id,
			end: end.id,
			register: list.index,
			kind: .restore,
			argument: LeaveInfo.noRegister,
			outcome: outcome?.index ?? LeaveInfo.noRegister,
			flags: isFrameScope ? [.frameScope] : []
		))
	}

	// MARK: Dynamic variables

	/// Declares that a register of this code holds a dynamic variable
	/// while the frame is inside a range of instructions: the code that
	/// runs from there, in whatever frame, finds the variable by its name.
	///
	/// - Parameters:
	///   - name: The symbol of the name with sigil and twigil (`$*x`).
	///   - register: The register that holds the variable for the whole
	///     range.
	///   - start: The first instruction of the variable's scope.
	///   - end: The first instruction after it.
	///   - isBoxed: Whether the register holds a cell around the variable,
	///     as it does for a variable the program binds.
	public mutating func addDynamicVariable(_ name: Symbol, in register: Register, from start: Label, to end: Label, isBoxed: Bool = false) {
		dynamics.append(PendingDynamic(name: name.id, register: register.index, start: start.id, end: end.id, isBoxed: isBoxed))
	}

	/// Declares that a register of this code holds a dynamic variable for
	/// the whole run of the code: a parameter with the twigil `*`.
	public mutating func addDynamicVariable(_ name: Symbol, in register: Register) {
		dynamics.append(PendingDynamic(name: name.id, register: register.index, start: -1, end: -1, isBoxed: false))
	}

	/// Lists a variable of this code that is no dynamic variable: a frame
	/// of the code can be asked by name whether it has the variable, and
	/// a lookup of a dynamic variable never meets it.
	///
	/// - Parameters:
	///   - name: The symbol of the name with its sigil (`$x`).
	///   - register: The register that holds the variable.
	///   - start: The first instruction of the variable's scope.
	///   - end: The first instruction after it.
	///   - isBoxed: Whether the register holds a cell around the variable.
	public mutating func addLexicalVariable(_ name: Symbol, in register: Register, from start: Label, to end: Label, isBoxed: Bool = false) {
		lexicals.append(PendingDynamic(name: name.id, register: register.index, start: start.id, end: end.id, isBoxed: isBoxed))
	}

	/// Lists a variable of this code that is no dynamic variable and is
	/// in scope for the whole run of the code: a parameter.
	public mutating func addLexicalVariable(_ name: Symbol, in register: Register) {
		lexicals.append(PendingDynamic(name: name.id, register: register.index, start: -1, end: -1, isBoxed: false))
	}

	// MARK: Registers

	/// The register an argument arrives in.
	public func parameter(_ index: Int) -> Register {
		precondition(index >= 0 && index < parameterCount, "no such parameter")
		return Register(index)
	}

	/// Takes the next unused register.
	public mutating func newRegister() -> Register {
		newRegisters(1)
	}

	/// Takes `count` consecutive unused registers and returns the first.
	public mutating func newRegisters(_ count: Int) -> Register {
		precondition(count > 0, "a register block needs at least one register")
		let first = registerCount
		registerCount += count
		// The limit is reported by `finish`; until then the number only has
		// to stay representable.
		return Register(min(first, Int(UInt16.max)))
	}

	/// Makes the frame at least `count` registers long, for code that
	/// numbers its registers itself.
	public mutating func reserveRegisters(_ count: Int) {
		if count > registerCount {
			registerCount = count
		}
	}

	// MARK: Labels

	/// Creates a label; ``bind(_:)`` places it.
	public mutating func newLabel() -> Label {
		labelPositions.append(-1)
		return Label(id: labelPositions.count - 1)
	}

	/// Places a label in front of the next emitted instruction.
	public mutating func bind(_ label: Label) {
		precondition(labelPositions[label.id] < 0, "label bound twice")
		labelPositions[label.id] = instructions.count
	}

	/// Number of instructions emitted so far. A fused comparison counts as
	/// one even if it is later encoded in two words.
	public var instructionCount: Int { instructions.count }

	// MARK: Constants

	mutating func addConstant(_ constant: PendingConstant) -> Constant {
		constants.append(constant)
		return Constant(index: constants.count - 1)
	}

	/// An `Int` constant. Equal integers share one entry.
	public mutating func constant(int value: Int64) -> Constant {
		if let index = integerConstants[value] {
			return Constant(index: index)
		}
		let constant = addConstant(.value(.int(value)))
		integerConstants[value] = constant.index
		return constant
	}

	/// An `Int` constant of any size, given by its digits: the value of a
	/// literal too long for 64 bits. The number is created by `finish`,
	/// through the same function that reads a number from a string, so it
	/// comes out in canonical form: small when it fits after all.
	///
	/// - Parameters:
	///   - digits: Digit values (not characters), each below the radix,
	///     most significant first.
	///   - radix: From 2 to 36.
	///   - negative: True for a number below zero.
	public mutating func constant(integerDigits digits: [UInt8], radix: Int, negative: Bool = false) -> Constant {
		precondition(radix >= 2 && radix <= 36, "radix out of range")
		return addConstant(.integer(digits: digits, radix: radix, negative: negative))
	}

	/// A `Rat` constant given by the digits of a numerator and a
	/// denominator: the value of a literal with a fraction. The rational is
	/// created by `finish` as a literal is: reduced to lowest terms, and
	/// kept a `Rat` however large the denominator.
	///
	/// - Parameters:
	///   - numerator: Digit values of the numerator, most significant first.
	///   - denominator: Digit values of the denominator, most significant
	///     first.
	///   - radix: The radix of both digit sequences, from 2 to 36.
	///   - negative: True for a number below zero.
	public mutating func constant(rationalNumerator numerator: [UInt8], denominator: [UInt8], radix: Int = 10, negative: Bool = false) -> Constant {
		precondition(radix >= 2 && radix <= 36, "radix out of range")
		return addConstant(.rational(numerator: numerator, denominator: denominator, radix: radix, negative: negative))
	}

	/// A `Num` constant.
	public mutating func constant(num value: Double) -> Constant {
		addConstant(.value(.num(value)))
	}

	/// A `Complex` constant: the value of an imaginary literal. The object
	/// is created by `finish`; nothing changes it afterwards, so every run
	/// of the code reads the same one.
	public mutating func constant(complex value: ComplexNumber) -> Constant {
		addConstant(.complex(re: value.re, im: value.im))
	}

	/// A `Str` constant; the string object is created by `finish`. Equal
	/// strings share one entry.
	public mutating func constant(string value: String) -> Constant {
		if let index = stringConstants[value] {
			return Constant(index: index)
		}
		let constant = addConstant(.string(value))
		stringConstants[value] = constant.index
		return constant
	}

	/// A constant of plain bytes: the text of a regex literal in the form
	/// the regex instructions compare against, a table. The object is
	/// created by `finish`; its bytes are read with
	/// ``Heap/bytes(of:)``.
	///
	/// - Parameter bytes: The bytes; what they mean is up to the
	///   instruction that names the constant.
	public mutating func constant(bytes: [UInt8]) -> Constant {
		addConstant(.bytes(bytes))
	}

	/// A method name, for ``emitCallMethod(_:_:argumentCount:)``.
	///
	/// A name is stored as the number of its symbol, so it shares its pool
	/// entry with an `Int` constant of the same value.
	public mutating func constant(symbol: Symbol) -> Constant {
		constant(int: Int64(symbol.id))
	}

	/// The type object of a type.
	public mutating func constant(typeObject type: TypeID) -> Constant {
		addConstant(.typeObject(type))
	}

	/// A container descriptor for ``Opcode/newScalar``; the descriptor
	/// object is created by `finish`.
	///
	/// - Parameters:
	///   - constraint: The type a value has to have to be assigned.
	///   - defaultType: The type whose type object is the initial content.
	///   - name: The name of the variable, for messages.
	///   - isRW: Whether the containers can be assigned to.
	///   - definedness: What the variable asks about a value being defined
	///     (`Int:D`, `Int:U`); see ``DescriptorFlags/definite``.
	public mutating func constant(
		descriptorWithConstraint constraint: TypeID,
		defaultType: TypeID,
		name: String,
		isRW: Bool = true,
		definedness: ParameterInfo.Definedness = .any
	) -> Constant {
		addConstant(.descriptor(constraint: constraint, defaultType: defaultType, name: name, isRW: isRW, definedness: definedness))
	}

	/// The descriptor of the containers of a natively typed variable
	/// (`my int $x`). Such a container starts with the zero of its type
	/// (`0`, `0e0`, the empty string) and takes only values of exactly
	/// that kind; see ``DescriptorFlags/nativeInt``.
	///
	/// - Parameters:
	///   - native: The native type; `.none` is not one.
	///   - name: The name of the variable, for messages.
	public mutating func constant(nativeDescriptor native: ParameterInfo.Native, name: String) -> Constant {
		precondition(native != .none, "a native descriptor needs a native type")
		return addConstant(.nativeDescriptor(native: native, name: name))
	}

	/// A value that already exists: another code object, a container of a
	/// global variable.
	///
	/// - Parameter value: The value. If it refers to a heap object, the
	///   caller keeps that object rooted until `finish` has returned; the
	///   builder holds it in Swift memory, where the collector does not look.
	public mutating func constant(rooted value: Value) -> Constant {
		addConstant(.value(value))
	}

	/// A new `Label`; the object is created by `finish`, with
	/// ``sourceName`` as its file. Every call makes another label: two
	/// labels of the same name are two objects, and it is the object a
	/// `next`, `last` or `redo` is matched by. Code that has to name the
	/// label of another code object takes it from there, as a captured
	/// value, or is given the object with ``constant(rooted:)``.
	///
	/// - Parameters:
	///   - name: The name of the label.
	///   - line: The source line of its declaration; 0 when unknown.
	public mutating func constant(label name: String, line: Int = 0) -> Constant {
		addConstant(.label(name: name, line: line))
	}

	// MARK: Emission

	mutating func append(_ opcode: Opcode, sub: UInt8 = 0, a: UInt16 = 0, b: UInt16 = 0, c: UInt16 = 0, wide: Int32 = 0, label: Int = -1) {
		instructions.append(PendingInstruction(
			opcode: opcode,
			sub: sub,
			a: a,
			b: b,
			c: c,
			wide: wide,
			label: label,
			line: UInt32(clamping: currentLine),
			isLong: false
		))
	}

	/// Emits an instruction that takes one register.
	public mutating func emit(_ opcode: Opcode, _ a: Register) {
		precondition(opcode.shape == .register, "\(opcode) does not take one register")
		append(opcode, a: a.index)
	}

	/// Emits an instruction that takes two registers.
	public mutating func emit(_ opcode: Opcode, _ a: Register, _ b: Register) {
		precondition(opcode.shape == .registerPair, "\(opcode) does not take two registers")
		append(opcode, a: a.index, b: b.index)
	}

	/// Emits the assignment of a value to an element that was read out of
	/// a positional object. The instruction is `assign`, and does what it
	/// always does; the third operand only matters once the assignment
	/// has failed because the element is no container: the failure then
	/// names what the element was read out of, when that is a list or a
	/// range, which is what cannot be modified.
	///
	/// - Parameters:
	///   - target: The register of the element.
	///   - value: The register of the value.
	///   - owner: The register of what the element was read out of, as it
	///     is; it has to hold that until the instruction has run. Never
	///     register 0, which stands for no owner.
	public mutating func emitAssign(_ target: Register, _ value: Register, elementOf owner: Register) {
		precondition(owner.index != 0, "register 0 cannot name what an element was read out of")
		append(.assign, a: target.index, b: value.index, c: owner.index)
	}

	/// Emits `atPos` for an element that is the target of an assignment
	/// written straight to the subscript: `target = owner[index]`, with a
	/// mark that nothing but an object whose class answers the subscript
	/// itself looks at. Such an object with a method `ASSIGN-POS` is not
	/// asked for the element; the register gets a container that hands the
	/// value assigned to it to that method. For everything else the
	/// instruction is the plain one, at the same cost.
	///
	/// - Parameters:
	///   - target: The register of the element.
	///   - owner: The register of what is subscripted, as it is.
	///   - index: The register of the index.
	///   - resultIsUnread: True when the assignment is a statement whose
	///     value nobody reads, so that the element is needed only until
	///     the store: an array whose elements have no containers then
	///     hands out one container for all such assignments to it
	///     instead of a new one each time.
	public mutating func emitElementForStore(_ target: Register, _ owner: Register, _ index: Register, resultIsUnread: Bool = false) {
		append(.atPos, sub: resultIsUnread ? 3 : 1, a: target.index, b: owner.index, c: index.index)
	}

	/// Says of the instruction emitted last that it reads an element only
	/// for its value: the caller takes the result out of its container
	/// with the next instruction and uses it for nothing else. An array
	/// whose elements have no containers then gives the value without
	/// making a container for it; for everything else the instruction is
	/// the plain one.
	///
	/// Nothing happens unless the last instruction is a plain `atPos` into
	/// the register given.
	///
	/// - Parameter target: The register the element was read into.
	public mutating func markElementReadAsValue(_ target: Register) {
		guard let last = instructions.last, last.opcode == .atPos, last.sub == 0, last.a == target.index else {
			return
		}
		instructions[instructions.count - 1].sub = 2
	}

	/// Says of the instruction emitted last that the element it reads is
	/// the topic of one turn of a loop whose body stores into it and
	/// keeps it nowhere: an array whose elements have no containers then
	/// hands out the one container it keeps for elements that are needed
	/// only for a moment, set to the element of the turn, instead of a
	/// new one each turn. For everything else the instruction is the
	/// plain one.
	///
	/// Nothing happens unless the last instruction is a plain `atPos` into
	/// the register given.
	///
	/// - Parameter target: The register the element was read into.
	public mutating func markElementOfTurn(_ target: Register) {
		guard let last = instructions.last, last.opcode == .atPos, last.sub == 0, last.a == target.index else {
			return
		}
		instructions[instructions.count - 1].sub = 7
	}

	/// Emits an instruction that takes three registers.
	public mutating func emit(_ opcode: Opcode, _ a: Register, _ b: Register, _ c: Register) {
		precondition(opcode.shape == .registerTriple, "\(opcode) does not take three registers")
		append(opcode, a: a.index, b: b.index, c: c.index)
	}

	/// Emits an instruction that takes two registers and a small integer
	/// (`addImm`, `mulImm`, `modImm`).
	///
	/// - Parameter immediate: A value that fits in 16 signed bits.
	public mutating func emit(_ opcode: Opcode, _ a: Register, _ b: Register, immediate: Int) {
		precondition(opcode.shape == .registerPairImmediate, "\(opcode) does not take two registers and an immediate")
		precondition(immediate >= Int(Int16.min) && immediate <= Int(Int16.max), "immediate out of range")
		append(opcode, a: a.index, b: b.index, c: UInt16(bitPattern: Int16(immediate)))
	}

	/// Emits an instruction that takes a register and a constant
	/// (`loadConst`, `newScalar`, `newArray`, `closure`).
	///
	/// For `closure` the constant is the code object of the nested code,
	/// given with ``constant(rooted:)``; the nested code is therefore
	/// finished first, and kept rooted until this builder is finished too.
	public mutating func emit(_ opcode: Opcode, _ a: Register, _ constant: Constant) {
		precondition(opcode.shape == .registerConstant, "\(opcode) does not take a register and a constant")
		append(opcode, a: a.index, wide: Int32(constant.index))
	}

	/// Loads an `Int` into a register: as an immediate when it fits in 32
	/// bits, from the constant pool otherwise.
	public mutating func emitLoadInt(_ a: Register, _ value: Int64) {
		if let small = Int32(exactly: value) {
			append(.loadInt, a: a.index, wide: small)
		} else {
			let pooled = constant(int: value)
			append(.loadConst, a: a.index, wide: Int32(pooled.index))
		}
	}

	/// Loads `True` or `False` into a register.
	public mutating func emitLoadBool(_ a: Register, _ value: Bool) {
		append(.loadBool, a: a.index, b: value ? 1 : 0)
	}

	/// Loads a captured value into a register.
	///
	/// - Parameters:
	///   - a: The register.
	///   - index: A capture index returned by ``capture(register:)`` or
	///     ``capture(outerCapture:)``.
	public mutating func emitLoadCapture(_ a: Register, _ index: Int) {
		precondition(index >= 0 && index < captureSources.count, "no such capture")
		append(.loadCapture, a: a.index, wide: Int32(index))
	}

	/// Emits an unconditional jump.
	public mutating func emitJump(to label: Label) {
		append(.jump, label: label.id)
	}

	/// Emits a jump on a property of one register: its truth (`jumpIfTrue`,
	/// `jumpIfFalse`) or its definedness (`jumpIfDefined`).
	public mutating func emitJump(_ opcode: Opcode, _ a: Register, to label: Label) {
		precondition(opcode.shape == .registerJump, "\(opcode) is not a jump on one register")
		append(opcode, a: a.index, label: label.id)
	}

	/// Emits a comparison fused with a jump (`jumpIfLt` and its kin). The
	/// target can be at any distance: a far one is encoded as the opposite
	/// comparison over an unconditional jump.
	public mutating func emitJump(_ opcode: Opcode, _ a: Register, _ b: Register, to label: Label) {
		precondition(opcode.shape == .registerPairJump, "\(opcode) is not a comparison fused with a jump")
		append(opcode, a: a.index, b: b.index, label: label.id)
	}

	/// Emits a call of a callable value: a closure, a code object or a
	/// dispatcher of `multi` candidates.
	///
	/// - Parameters:
	///   - base: The register that holds the callee and receives the result.
	///     The arguments are in the registers right after it; registers
	///     above the arguments are overwritten by the call.
	///   - argumentCount: Number of arguments.
	public mutating func emitCall(_ base: Register, argumentCount: Int) {
		precondition(argumentCount >= 0 && argumentCount <= Int(UInt16.max), "argument count out of range")
		append(.call, a: base.index, b: UInt16(argumentCount))
	}

	/// Emits a call of a native function.
	///
	/// - Parameters:
	///   - native: The function.
	///   - base: The register of the first argument; it receives the result.
	///   - argumentCount: Number of arguments in consecutive registers.
	public mutating func emitCallNative(_ native: NativeID, _ base: Register, argumentCount: Int) {
		precondition(argumentCount >= 0 && argumentCount <= Int(UInt16.max), "argument count out of range")
		// The number is stored whole and checked in `finish`, which can
		// report the limit as an error.
		append(.callNative, a: base.index, b: UInt16(argumentCount), wide: Int32(bitPattern: native.raw))
	}

	/// Emits a method call.
	///
	/// - Parameters:
	///   - name: The method name, from ``constant(symbol:)``.
	///   - base: The register of the invocant; it receives the result. The
	///     other arguments are in the registers right after it; registers
	///     above the arguments are overwritten by the call.
	///   - argumentCount: Number of arguments, the invocant included.
	public mutating func emitCallMethod(_ name: Constant, _ base: Register, argumentCount: Int) {
		precondition(argumentCount >= 1 && argumentCount <= Int(UInt16.max), "a method call has at least its invocant")
		append(.callMethod, a: base.index, b: UInt16(argumentCount), wide: Int32(name.index))
	}

	// MARK: Control instructions

	/// A call site, for ``emitCallWith(_:argumentCount:callSite:)``: how
	/// the argument registers of one call are to be read.
	///
	/// Without flattened arguments the positional ones come first, in
	/// order, and the named ones after them; the names are in the constant.
	/// With a flattened argument every register is described on its own,
	/// in the order the arguments are written, because where a flattened
	/// hash stands among the named arguments decides which of two equal
	/// names wins.
	///
	/// - Parameters:
	///   - arguments: One entry per argument register.
	///   - callee: What the register in front of the arguments holds; a
	///     value to call unless said otherwise.
	public mutating func constant(callSite arguments: [CallSiteArgument], callee: CallSiteCallee = .value) -> Constant {
		var words: [UInt32] = []
		let flattens = arguments.contains { $0 == .flattened }
		var flags: UInt32 = 0
		switch callee {
		case .value:
			break
		case .methodName:
			precondition(arguments.first == .positional, "a method call site starts with the invocant")
			flags = CallSite.calleeIsMethodName
		case .native:
			flags = CallSite.calleeIsNative
		}
		if flattens {
			words = [CallSite.flattens | flags, UInt32(arguments.count), 0]
			for argument in arguments {
				switch argument {
				case .positional:
					words += [CallSite.positional, 0]
				case .named(let name):
					words += [CallSite.named, name.id]
				case .flattened:
					words += [CallSite.flattened, 0]
				}
			}
		} else {
			var names: [UInt32] = []
			for argument in arguments {
				if case .named(let name) = argument {
					names.append(name.id)
				}
			}
			words = [flags, UInt32(arguments.count - names.count), UInt32(names.count)] + names
		}
		var bytes: [UInt8] = []
		bytes.reserveCapacity(words.count * 4)
		for word in words {
			// In the byte order of the machine: the call reads the words
			// back in place.
			withUnsafeBytes(of: word) { bytes.append(contentsOf: $0) }
		}
		return constant(bytes: bytes)
	}

	/// Emits a call whose arguments are more than a row of positional
	/// values: some are passed by name, some are flattened.
	///
	/// - Parameters:
	///   - base: The register that holds the callee and receives the result.
	///     The arguments are in the registers right after it, laid out as
	///     ``constant(callSite:)`` says; registers above them are
	///     overwritten by the call.
	///   - argumentCount: Number of argument registers.
	///   - callSite: The description of the arguments.
	public mutating func emitCallWith(_ base: Register, argumentCount: Int, callSite: Constant) {
		precondition(argumentCount >= 0 && argumentCount <= Int(UInt16.max), "argument count out of range")
		// The count is kept for the check of the operands only; the call
		// reads it from the call site.
		append(.control, sub: ControlOpcode.callWith.rawValue, a: base.index, b: UInt16(argumentCount), wide: Int32(callSite.index))
	}

	/// Emits a `return` out of a block nested in its routine.
	///
	/// - Parameters:
	///   - value: The register of the value to return.
	///   - token: A register that holds the activation token of the
	///     routine, see ``returnRegister``.
	public mutating func emitReturnFrom(_ value: Register, token: Register) {
		append(.control, sub: ControlOpcode.returnFrom.rawValue, a: value.index, b: token.index)
	}

	/// Emits the `{*}` of a `proto`.
	///
	/// - Parameters:
	///   - base: The register that receives the result; registers above it
	///     are overwritten by the call of the candidate.
	///   - arguments: The register of the parameter of kind
	///     ``ParameterInfo/Kind/arguments``.
	public mutating func emitDispatch(_ base: Register, arguments: Register) {
		append(.control, sub: ControlOpcode.dispatch.rawValue, a: base.index, b: arguments.index)
	}

	/// Emits the entry of the routine a call goes on to; see
	/// ``ControlOpcode/deferredEntry``.
	///
	/// - Parameter base: The register that receives the result; registers
	///   above it are overwritten by the call.
	public mutating func emitDeferredEntry(_ base: Register) {
		append(.control, sub: ControlOpcode.deferredEntry.rawValue, a: base.index)
	}

	/// Emits a jump taken when a register holds a value: when the argument
	/// of the parameter that lives in it was passed.
	public mutating func emitJumpIfPresent(_ a: Register, to label: Label) {
		append(.control, sub: ControlOpcode.jumpIfPresent.rawValue, a: a.index, label: label.id)
	}

	/// Emits a jump taken when nothing has to be done about the value of a
	/// register being read by nobody: when it is neither undefined nor a
	/// `Seq`.
	public mutating func emitJumpIfSunk(_ a: Register, to label: Label) {
		append(.control, sub: ControlOpcode.jumpIfSunk.rawValue, a: a.index, label: label.id)
	}

	/// Emits the question whether a value is defined, as the value says
	/// so itself; see ``ControlOpcode/definedness``.
	///
	/// - Parameters:
	///   - answer: The register that receives `True` or `False`, or is
	///     left without a value when the method `defined` of the value's
	///     class has to be asked.
	///   - value: The register of the value, which may be a container.
	public mutating func emitDefinedness(_ answer: Register, of value: Register) {
		append(.control, sub: ControlOpcode.definedness.rawValue, a: answer.index, b: value.index)
	}

	/// Emits the instruction that makes one item of what a method called
	/// as `$.name` gave; see ``ControlOpcode/selfItem``.
	///
	/// - Parameters:
	///   - target: The register that receives the item.
	///   - value: The register of what the method gave, which may be the
	///     same one.
	public mutating func emitSelfItem(_ target: Register, of value: Register) {
		append(.control, sub: ControlOpcode.selfItem.rawValue, a: target.index, b: value.index)
	}

	/// Emits the end of a handler block: the instruction the code of a
	/// `CATCH` or `CONTROL` block ends with on every way out that is not a
	/// throw, a `return` or a `.resume`.
	///
	/// - Parameter handled: A register that holds `True` when the block
	///   has taken the exception (a `when` or `default` of it ran), and
	///   anything else when it has not.
	public mutating func emitEndHandler(_ handled: Register) {
		append(.control, sub: ControlOpcode.endHandler.rawValue, a: handled.index)
	}

	/// Emits a jump that leaves scopes with leave actions: the actions
	/// whose range covers this instruction and does not cover `label` run,
	/// then the frame continues at `label`. The instruction has to stand
	/// inside the ranges it leaves; where a scope ends by running off its
	/// end, it is the last instruction of the range and `label` the first
	/// one after it.
	public mutating func emitLeave(to label: Label) {
		append(.control, sub: ControlOpcode.leaveTo.rawValue, label: label.id)
	}

	/// Emits a return out of scopes with leave actions: every action whose
	/// range covers this instruction runs, then the frame returns the
	/// value as `ret` does.
	public mutating func emitLeaveReturn(_ value: Register) {
		append(.control, sub: ControlOpcode.leaveReturn.rawValue, a: value.index)
	}

	/// Emits the end of the frame a leave action is called from: the last
	/// instruction of the code the runtime runs leave actions through.
	/// Code of a program never holds it; where no leave action is running
	/// it fails.
	public mutating func emitEndLeave() {
		append(.control, sub: ControlOpcode.endLeave.rawValue)
	}

	// MARK: Regex instructions

	// A regex instruction names no registers, so its operand `a` is any
	// number of 16 bits.
	func regexOperand(_ value: Int) -> UInt16 {
		precondition(value >= 0 && value <= Int(UInt16.max), "regex operand out of range")
		return UInt16(value)
	}

	/// Emits a regex instruction whose operands are three numbers
	/// (``RegexOperandShape/plain``).
	public mutating func emitRegex(_ opcode: RegexOpcode, _ a: Int = 0, _ b: Int = 0, _ c: Int = 0) {
		precondition(opcode.shape == .plain, "\(opcode) does not take three numbers")
		append(.regex, sub: opcode.rawValue, a: regexOperand(a), b: regexOperand(b), c: regexOperand(c))
	}

	/// Emits a regex instruction that takes a number and a constant
	/// (``RegexOperandShape/constant``).
	public mutating func emitRegex(_ opcode: RegexOpcode, _ a: Int = 0, constant: Constant) {
		precondition(opcode.shape == .constant, "\(opcode) does not take a constant")
		append(.regex, sub: opcode.rawValue, a: regexOperand(a), wide: Int32(constant.index))
	}

	/// Emits a regex instruction that takes a number and a position in the
	/// code (``RegexOperandShape/jump``): a choice point, a jump. The
	/// operand is the distance in instruction words from the instruction
	/// after this one, as in every jump.
	public mutating func emitRegex(_ opcode: RegexOpcode, _ a: Int = 0, to label: Label) {
		precondition(opcode.shape == .jump, "\(opcode) does not take a position in the code")
		append(.regex, sub: opcode.rawValue, a: regexOperand(a), label: label.id)
	}

	/// Emits a regex instruction that takes a number and a signed 32-bit
	/// integer (``RegexOperandShape/immediate``).
	public mutating func emitRegex(_ opcode: RegexOpcode, _ a: Int = 0, immediate: Int32) {
		precondition(opcode.shape == .immediate, "\(opcode) does not take an immediate")
		append(.regex, sub: opcode.rawValue, a: regexOperand(a), wide: immediate)
	}

	// MARK: Encoding

	// Stops the process when an instruction names a register outside the
	// frame or a constant outside the pool. The loop trusts its operands, so
	// a mistake of the code generator has to be caught here, not as memory
	// corruption at run time.
	func validateOperands() {
		// Nothing follows the last instruction in memory, so control must
		// not get past it.
		let last = instructions.last?.opcode
		var endsBlock = last == .ret || last == .jump
		if last == .control, let sub = instructions.last?.sub {
			// The control instructions that never go on to the next one.
			endsBlock = sub == ControlOpcode.endHandler.rawValue || sub == ControlOpcode.leaveReturn.rawValue
				|| sub == ControlOpcode.leaveTo.rawValue || sub == ControlOpcode.returnFrom.rawValue
				|| sub == ControlOpcode.endLeave.rawValue
		}
		precondition(endsBlock, "a block has to end with ret, an unconditional jump or the end of a handler block")
		for (position, instruction) in instructions.enumerated() {
			let a = Int(instruction.a)
			let b = Int(instruction.b)
			let c = Int(instruction.c)
			// The number of registers the instruction reaches, counted from
			// register 0.
			var reach = a + 1
			switch instruction.opcode.shape {
			case .register, .registerImmediate, .registerFlag, .registerJump, .jump:
				break
			case .registerPair, .registerPairImmediate, .registerPairJump:
				reach = max(reach, b + 1)
				if instruction.opcode == .assign {
					// The register of what the element was read out of,
					// or 0 (`emitAssign`).
					reach = max(reach, c + 1)
				}
			case .registerTriple:
				reach = max(reach, b + 1, c + 1)
			case .registerConstant:
				precondition(Int(instruction.wide) < constants.count, "instruction \(position) (\(instruction.opcode)) names a constant outside the pool")
			case .call:
				// The callee and its arguments have to lie inside the frame:
				// only there are they roots while the call is prepared.
				reach = a + 1 + b
			case .nativeCall:
				reach = a + max(b, 1)
			case .methodCall:
				reach = a + b
				precondition(Int(instruction.wide) < constants.count, "instruction \(position) (\(instruction.opcode)) names a constant outside the pool")
			case .regex:
				// No operand of a regex instruction is a register.
				reach = 0
				if RegexOpcode(rawValue: instruction.sub)?.shape == .constant {
					precondition(Int(instruction.wide) < constants.count, "instruction \(position) (regex) names a constant outside the pool")
				}
			case .control:
				switch ControlOpcode(rawValue: instruction.sub) {
				case .callWith?:
					reach = a + 1 + b
					precondition(Int(instruction.wide) < constants.count, "instruction \(position) (callWith) names a constant outside the pool")
				case .returnFrom?, .dispatch?, .definedness?, .selfItem?:
					reach = max(reach, b + 1)
				case .leaveTo?, .endLeave?:
					// Names no register.
					reach = 0
				case .jumpIfPresent?, .jumpIfSunk?, .endHandler?, .leaveReturn?, .deferredEntry?, nil:
					break
				}
			}
			if instruction.opcode.shape != .jump {
				precondition(reach <= registerCount, "instruction \(position) (\(instruction.opcode)) uses a register outside the frame of \(registerCount)")
			}
			if instruction.opcode == .loadCapture {
				precondition(Int(instruction.wide) < captureSources.count, "instruction \(position) reads a capture the code does not declare")
			}
		}
		for handler in handlers {
			precondition(
				handler.register == HandlerInfo.noRegister || Int(handler.register) < registerCount,
				"a handler uses a register outside the frame of \(registerCount)"
			)
			if handler.action == .invoke {
				precondition(Int(handler.block) < registerCount, "the block of a handler lies outside the frame of \(registerCount)")
			} else if handler.action == .unwindAndStore || handler.action == .unwindAndDeliver {
				precondition(handler.register != HandlerInfo.noRegister, "a handler that stores the exception needs a register")
			}
			precondition(handler.label < constants.count, "a handler names a label outside the pool")
		}
		for leave in leaves {
			precondition(Int(leave.register) < registerCount, "a leave action uses a register outside the frame of \(registerCount)")
			precondition(
				leave.argument == LeaveInfo.noRegister || Int(leave.argument) < registerCount,
				"the argument of a leave action lies outside the frame of \(registerCount)"
			)
			precondition(
				leave.outcome == LeaveInfo.noRegister || Int(leave.outcome) < registerCount,
				"the outcome of a leave action lies outside the frame of \(registerCount)"
			)
		}
		validateLeaving()
		if let matchRegister {
			precondition(Int(matchRegister.index) < registerCount, "the register of $/ lies outside the frame of \(registerCount)")
		}
		if let returnRegister {
			precondition(Int(returnRegister.index) < registerCount, "the register of the activation token lies outside the frame of \(registerCount)")
		}
		precondition(optionalParameterCount >= 0 && optionalParameterCount <= parameterCount, "more optional parameters than parameters")
	}

	// Stops the process when a plain jump goes out of a range that has a
	// leave action: the action would not run. Such a jump has to be
	// `leaveTo`. The machine does not look, so the mistake of a code
	// generator is caught here. A jump to the first instruction after the
	// range leaves it too.
	func validateLeaving() {
		if leaves.isEmpty {
			return
		}
		for (position, instruction) in instructions.enumerated() where instruction.label >= 0 {
			switch instruction.opcode.shape {
			case .jump, .registerJump, .registerPairJump:
				break
			case .control:
				// `leaveTo` is the jump that runs the actions.
				if instruction.sub == ControlOpcode.leaveTo.rawValue {
					continue
				}
			default:
				// A jump of a regex stays inside its regex.
				continue
			}
			let target = labelPositions[instruction.label]
			for leave in leaves {
				let start = labelPositions[leave.start]
				let end = labelPositions[leave.end]
				guard position >= start && position < end else {
					continue
				}
				precondition(
					target >= start && target < end,
					"instruction \(position) (\(instruction.opcode)) jumps out of a range with a leave action without leaving it"
				)
			}
		}
	}

	/// Creates the code object.
	///
	/// The builder is not changed and can be finished again, which gives a
	/// second, independent code object.
	///
	/// - Parameter runtime: The runtime the code will run in.
	/// - Returns: The code object. It is not rooted; like every fresh
	///   object it has to be stored somewhere rooted before the next
	///   allocation.
	/// - Throws: ``CodeBuilderError`` when the block exceeds a limit of the
	///   instruction format.
	public func finish(_ runtime: inout Runtime) throws(CodeBuilderError) -> ObjRef {
		guard registerCount <= Int(UInt16.max) else {
			throw CodeBuilderError.tooManyRegisters(registerCount)
		}
		for (label, position) in labelPositions.enumerated() {
			precondition(position >= 0, "label \(label) was never bound")
		}
		validateOperands()

		// A fused comparison reaches 16 bits of distance. Start with every
		// one short and lengthen those that do not reach, until all fit;
		// lengthening only ever moves targets further away, so this ends.
		var pending = instructions
		var addresses = [Int](repeating: 0, count: pending.count + 1)
		var changed = true
		while changed {
			changed = false
			var address = 0
			for index in 0..<pending.count {
				addresses[index] = address
				address += pending[index].isLong ? 2 : 1
			}
			addresses[pending.count] = address
			for index in 0..<pending.count where pending[index].opcode.shape == .registerPairJump && !pending[index].isLong {
				let target = addresses[labelPositions[pending[index].label]]
				let offset = target - (addresses[index] + 1)
				if offset < Int(Int16.min) || offset > Int(Int16.max) {
					pending[index].isLong = true
					changed = true
				}
			}
		}

		let wordCount = addresses[pending.count]
		let words = UnsafeMutablePointer<UInt64>.allocate(capacity: max(wordCount, 1))
		var lines = [UInt32](repeating: 0, count: wordCount)
		var failure: CodeBuilderError? = nil
		for index in 0..<pending.count {
			let instruction = pending[index]
			let address = addresses[index]
			lines[address] = instruction.line
			switch instruction.opcode.shape {
			case .register, .registerPair, .registerTriple, .registerPairImmediate, .registerFlag, .call:
				words[address] = Instruction.encode(instruction.opcode, a: instruction.a, b: instruction.b, c: instruction.c)
				if instruction.opcode == .atPos && instruction.sub != 0 {
					// An element read to be assigned to, or one read for
					// its value only.
					if instruction.sub & 1 != 0 {
						words[address] |= Instruction.storeMark
					}
					if instruction.sub & 2 != 0 {
						words[address] |= Instruction.valueMark
					}
					if instruction.sub & 4 != 0 {
						words[address] |= Instruction.turnMark
					}
				}
			case .registerImmediate, .registerConstant:
				words[address] = Instruction.encode(instruction.opcode, a: instruction.a, wide: instruction.wide)
			case .jump, .registerJump:
				let target = addresses[labelPositions[instruction.label]]
				words[address] = Instruction.encode(instruction.opcode, a: instruction.a, wide: Int32(target - (address + 1)))
			case .registerPairJump:
				let target = addresses[labelPositions[instruction.label]]
				if instruction.isLong, let inverted = instruction.opcode.invertedJump {
					// Skip the far jump on the opposite outcome.
					words[address] = Instruction.encode(inverted, a: instruction.a, b: instruction.b, c: 1)
					words[address + 1] = Instruction.encode(.jump, a: 0, wide: Int32(target - (address + 2)))
					lines[address + 1] = instruction.line
				} else {
					let offset = Int16(target - (address + 1))
					words[address] = Instruction.encode(instruction.opcode, a: instruction.a, b: instruction.b, c: UInt16(bitPattern: offset))
				}
			case .nativeCall:
				let native = UInt32(bitPattern: instruction.wide)
				if native > UInt32(UInt16.max) {
					failure = .nativeOutOfReach(NativeID(raw: native))
				}
				words[address] = Instruction.encode(instruction.opcode, a: instruction.a, b: instruction.b, c: UInt16(truncatingIfNeeded: native))
			case .methodCall:
				if instruction.wide > Int32(UInt16.max) {
					failure = .methodNameOutOfReach(Int(instruction.wide))
				}
				words[address] = Instruction.encode(instruction.opcode, a: instruction.a, b: instruction.b, c: UInt16(truncatingIfNeeded: instruction.wide))
			case .regex:
				switch RegexOpcode(rawValue: instruction.sub)?.shape ?? .plain {
				case .plain:
					words[address] = Instruction.encodeRegex(instruction.sub, a: instruction.a, b: instruction.b, c: instruction.c)
				case .constant, .immediate:
					words[address] = Instruction.encodeRegex(instruction.sub, a: instruction.a, wide: instruction.wide)
				case .jump:
					let target = addresses[labelPositions[instruction.label]]
					words[address] = Instruction.encodeRegex(instruction.sub, a: instruction.a, wide: Int32(target - (address + 1)))
				}
			case .control:
				switch ControlOpcode(rawValue: instruction.sub)?.shape ?? .registerPair {
				case .registerConstant:
					words[address] = Instruction.encodeControl(instruction.sub, a: instruction.a, wide: instruction.wide)
				case .registerPair:
					words[address] = Instruction.encodeControl(instruction.sub, a: instruction.a, b: instruction.b)
				case .registerJump:
					let target = addresses[labelPositions[instruction.label]]
					words[address] = Instruction.encodeControl(instruction.sub, a: instruction.a, wide: Int32(target - (address + 1)))
				}
			}
		}
		if let failure {
			words.deallocate()
			throw failure
		}

		// At least one element each, so that the pointers are always valid
		// to deallocate.
		let sources = UnsafeMutablePointer<UInt32>.allocate(capacity: max(captureSources.count, 1))
		for (index, source) in captureSources.enumerated() {
			sources[index] = source
		}
		// Labels become addresses of instruction words, which is what the
		// machine compares the position of a frame against.
		let handlerTable = UnsafeMutablePointer<HandlerInfo>.allocate(capacity: max(handlers.count, 1))
		for (index, handler) in handlers.enumerated() {
			handlerTable[index] = HandlerInfo(
				start: UInt32(addresses[labelPositions[handler.start]]),
				end: UInt32(addresses[labelPositions[handler.end]]),
				target: UInt32(addresses[labelPositions[handler.target]]),
				categories: handler.categories,
				register: handler.register,
				action: handler.action,
				block: handler.block,
				group: handler.group,
				label: handler.label < 0 ? HandlerInfo.noLabel : UInt32(handler.label)
			)
			handlerTable[index].mark = handler.mark
		}
		let leaveTable = UnsafeMutablePointer<LeaveInfo>.allocate(capacity: max(leaves.count, 1))
		for (index, leave) in leaves.enumerated() {
			leaveTable[index] = LeaveInfo(
				start: UInt32(addresses[labelPositions[leave.start]]),
				end: UInt32(addresses[labelPositions[leave.end]]),
				register: leave.register,
				kind: leave.kind,
				argument: leave.argument,
				outcome: leave.outcome,
				flags: leave.flags
			)
		}

		// What a call needs to know about the signature as a whole.
		var flags: SignatureFlags = []
		var positionalCount = parameterCount
		var requiredCount = parameterCount - optionalParameterCount
		if bindsSignature {
			flags.insert(.binds)
			positionalCount = 0
			requiredCount = 0
			for parameter in parameters {
				switch parameter.kind {
				case .positional:
					positionalCount += 1
					if !parameter.isOptional {
						requiredCount += 1
					}
				case .named:
					flags.insert(.named)
				case .slurpyPositional:
					flags.insert(.slurpyPositional)
				case .slurpyNamed:
					flags.insert(.slurpyNamed)
				case .capture:
					flags.insert(.capture)
				case .arguments:
					break
				}
			}
		}
		flags.insert(SignatureFlags(rawValue: (marks.rawValue << SignatureFlags.marksShift) & SignatureFlags.marks.rawValue))
		if isOnlyStar {
			flags.insert(.onlyStar)
		}
		if ignoresUnexpectedNamed {
			flags.insert(.ignoresNamed)
		}
		if isDefaultCandidate {
			flags.insert(.isDefault)
		}
		if givesLiteral {
			flags.insert(.givesLiteral)
		}
		if isChosenByTypes && !bindsSignature {
			flags.insert(.typesUnchecked)
		}
		// Whether the two kinds of call are to be told apart: a method
		// call takes the short way, a call as a value does not.
		let checksInvocantOfValue = invocantIsFoundByType && !bindsSignature && !isChosenByTypes && parameterCount > 0
		if checksInvocantOfValue {
			flags.insert(.invocantUnchecked)
		}
		if parameters.contains(where: { $0.isConstrained }) {
			flags.insert(.constrained)
		}
		// The table a call binds scalar positional parameters from, in
		// place. At least one element, so that the pointer is always valid
		// to deallocate.
		let quick = UnsafeMutablePointer<UInt32>.allocate(capacity: max(parameters.count * 2, 1))
		var isQuick = bindsSignature && !parameters.isEmpty
		for (index, parameter) in parameters.enumerated() {
			// The table says nothing about an argument being defined.
			if parameter.kind != .positional || parameter.sigil != .scalar || parameter.native != .none || parameter.definedness != .any {
				isQuick = false
			}
			// `Mu` and `Any` take whatever a program can pass.
			let unchecked = parameter.type == .mu || parameter.type == .any
			quick[2 * index] = unchecked ? 0 : parameter.type.raw
			quick[2 * index + 1] = parameter.hasDefault ? 0 : parameter.absentType.raw
		}
		if isQuick {
			flags.insert(.quick)
		}
		let dynamicTable = UnsafeMutablePointer<DynamicInfo>.allocate(capacity: max(dynamics.count + lexicals.count, 1))
		for (index, dynamic) in dynamics.enumerated() {
			dynamicTable[index] = DynamicInfo(
				start: dynamic.start < 0 ? 0 : UInt32(addresses[labelPositions[dynamic.start]]),
				end: dynamic.end < 0 ? 0 : UInt32(addresses[labelPositions[dynamic.end]]),
				name: dynamic.name,
				register: dynamic.register,
				isBoxed: dynamic.isBoxed ? 1 : 0,
				isAlways: dynamic.start < 0 ? DynamicInfo.always : 0
			)
		}
		for (index, lexical) in lexicals.enumerated() {
			dynamicTable[dynamics.count + index] = DynamicInfo(
				start: lexical.start < 0 ? 0 : UInt32(addresses[labelPositions[lexical.start]]),
				end: lexical.end < 0 ? 0 : UInt32(addresses[labelPositions[lexical.end]]),
				name: lexical.name,
				register: lexical.register,
				isBoxed: lexical.isBoxed ? 1 : 0,
				isAlways: DynamicInfo.lexicalOnly | (lexical.start < 0 ? DynamicInfo.always : 0)
			)
		}
		// From here on the buffers belong to the owner, and through the
		// payload to the code object.
		// The parameters as plain numbers, for the binding of calls.
		var nameCount = 0
		for parameter in parameters {
			nameCount += parameter.names.count
		}
		let bindingTable = UnsafeMutablePointer<ParameterBinding>.allocate(capacity: max(parameters.count, 1))
		let bindingNames = UnsafeMutablePointer<UInt32>.allocate(capacity: max(nameCount, 1))
		var nextName = 0
		for (index, parameter) in parameters.enumerated() {
			var bits: UInt8 = 0
			if parameter.isOptional {
				bits |= ParameterBinding.optional
			}
			if parameter.hasDefault {
				bits |= ParameterBinding.hasDefault
			}
			if parameter.definedness == .defined {
				bits |= ParameterBinding.wantsDefined
			} else if parameter.definedness == .undefined {
				bits |= ParameterBinding.wantsUndefined
			}
			if parameter.isInvocant {
				bits |= ParameterBinding.invocant
			}
			if parameter.isRW {
				bits |= ParameterBinding.wantsContainer
			}
			// A capture without a name is still made when a signature
			// behind it takes it apart, or a condition looks at it.
			if parameter.kind == .capture
				&& (!parameter.name.isEmpty || parameter.subSignature >= 0 || parameter.constraint >= 0 || parameter.isConstrained)
			{
				bits |= ParameterBinding.keepsCapture
			}
			if parameter.kind == .slurpyPositional {
				switch parameter.slurp {
				case .flattening:
					break
				case .unflattening:
					bits |= ParameterBinding.slurpsUnflattened
				case .singleArgument:
					bits |= ParameterBinding.slurpsOneArgument
				}
			}
			var more: UInt16 = 0
			if parameter.checksElements {
				more |= ParameterBinding.checksElements
			}
			if parameter.keepsArgument {
				more |= ParameterBinding.keepsArgument
			}
			if parameter.sigil == .code && parameter.subSignature >= 0 {
				more |= ParameterBinding.checksSignature
			}
			bindingTable[index] = ParameterBinding(
				kind: parameter.kind.rawValue,
				sigil: parameter.sigil.rawValue,
				native: parameter.native.rawValue,
				flags: bits,
				type: parameter.type.raw,
				absentType: parameter.absentType.raw,
				nameStart: UInt32(nextName),
				nameCount: UInt32(parameter.names.count),
				more: more,
				reserved: 0
			)
			for name in parameter.names {
				bindingNames[nextName] = name.id
				nextName += 1
			}
		}
		let owner = CodeOwner(
			bindings: bindingTable,
			bindingNames: bindingNames,
			dynamics: dynamicTable,
			lexicalCount: lexicals.count,
			quickParameters: quick,
			instructions: words,
			instructionCount: wordCount,
			name: name,
			sourceName: sourceName,
			lines: lines,
			parameters: parameters,
			captureSources: sources,
			handlers: handlerTable,
			leaves: leaveTable,
			returnType: returnType,
			signatureNotes: signatureNotes
		)
		let payload = CodePayload(
			entry: CodeEntry(
				instructions: words,
				// The constant pool is the field area of the object that
				// does not exist yet; the real address is filled in below.
				constants: UnsafeRawPointer(words).assumingMemoryBound(to: Value.self),
				registerCount: Int32(registerCount),
				// A signature that is bound stores a count no call passes,
				// which sends every call the long way.
				// So does a `multi` candidate, which checks nothing
				// itself. A method whose invocant is known by the way
				// it was found keeps the count for a method call alone.
				parameterCount: bindsSignature || isChosenByTypes
					? -1
					: CodeEntry.counts(value: checksInvocantOfValue ? -1 : parameterCount, method: parameterCount)
			),
			instructionCount: Int32(wordCount),
			requiredParameterCount: Int32(requiredCount),
			positionalCount: Int32(positionalCount),
			slotCount: Int32(parameterCount),
			signatureFlags: flags.rawValue,
			returnRegister: returnRegister.map { Int32($0.index) } ?? -1,
			dynamicCount: Int32(dynamics.count),
			dynamics: dynamicTable,
			quickParameters: quick,
			bindings: bindingTable,
			bindingNames: bindingNames,
			captureCount: Int32(captureSources.count),
			captureSources: sources,
			handlerCount: Int32(handlers.count),
			handlers: handlerTable,
			leaveCount: Int32(leaves.count),
			leaves: leaveTable,
			closureType: closureType,
			matchRegister: matchRegister.map { Int32($0.index) } ?? -1,
			owner: owner
		)
		let code = runtime.heap.allocateWithPayload(type: .code, payload: payload, kind: .code, fieldCount: constants.count)
		runtime.heap.codePayload(code).pointee.entry.constants = runtime.heap.fields(of: code)

		// The constants are created one by one, each allocation a possible
		// collection; the code object is protected, and every constant is
		// stored into it before the next one is made.
		let scope = runtime.heap.openScope()
		runtime.heap.protect(.object(code))
		for (index, constant) in constants.enumerated() {
			let value: Value
			switch constant {
			case .value(let existing):
				value = existing
			case .string(let string):
				value = runtime.heap.makeStr(string)
			case .typeObject(let type):
				value = .object(runtime.types.typeObject(of: type))
			case .descriptor(let constraint, let defaultType, let name, let isRW, let definedness):
				let defaultValue = Value.object(runtime.types.typeObject(of: defaultType))
				value = .object(
					runtime.makeDescriptor(constraint: constraint, defaultValue: defaultValue, name: name, isRW: isRW, definedness: definedness))
			case .integer(let digits, let radix, let negative):
				value = runtime.makeInt(digits: digits, radix: radix, negative: negative)
			case .rational(let numerator, let denominator, let radix, let negative):
				// Two numbers and the object that holds them: the first has
				// to survive the making of the second. The rational itself
				// goes straight into the code object below.
				let parts = runtime.heap.openScope()
				let top = runtime.makeInt(digits: numerator, radix: radix, negative: negative)
				runtime.heap.protect(top)
				let bottom = runtime.makeInt(digits: denominator, radix: radix, negative: false)
				value = runtime.makeRational(numerator: top, denominator: bottom, fat: false)
				runtime.heap.closeScope(parts)
			case .complex(let re, let im):
				value = runtime.makeComplex(ComplexNumber(re: re, im: im))
			case .bytes(let bytes):
				value = .object(runtime.heap.makeBytes(bytes))
			case .nativeDescriptor(let native, let name):
				value = .object(runtime.makeNativeDescriptor(native, name: name))
			case .label(let name, let line):
				value = runtime.makeLabel(name: name, file: sourceName, line: line)
			}
			runtime.heap.setField(code, index, value)
		}
		runtime.heap.closeScope(scope)
		return code
	}
}
