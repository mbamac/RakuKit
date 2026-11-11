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
		case descriptor(constraint: TypeID, defaultType: TypeID, name: String, isRW: Bool)
		case integer(digits: [UInt8], radix: Int, negative: Bool)
		case rational(numerator: [UInt8], denominator: [UInt8], radix: Int, negative: Bool)
	}

	struct PendingInstruction {
		var opcode: Opcode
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

	let name: String
	let parameterCount: Int
	var registerCount: Int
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
	public mutating func constant(descriptorWithConstraint constraint: TypeID, defaultType: TypeID, name: String, isRW: Bool = true) -> Constant {
		addConstant(.descriptor(constraint: constraint, defaultType: defaultType, name: name, isRW: isRW))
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

	// MARK: Emission

	mutating func append(_ opcode: Opcode, a: UInt16 = 0, b: UInt16 = 0, c: UInt16 = 0, wide: Int32 = 0, label: Int = -1) {
		instructions.append(PendingInstruction(
			opcode: opcode,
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
	/// (`loadConst`, `newScalar`).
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

	/// Emits a call of a code object.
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

	// MARK: Encoding

	// Stops the process when an instruction names a register outside the
	// frame or a constant outside the pool. The loop trusts its operands, so
	// a mistake of the code generator has to be caught here, not as memory
	// corruption at run time.
	func validateOperands() {
		// Nothing follows the last instruction in memory, so control must
		// not get past it.
		let last = instructions.last?.opcode
		precondition(last == .ret || last == .jump, "a block has to end with ret or an unconditional jump")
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
			}
			if instruction.opcode.shape != .jump {
				precondition(reach <= registerCount, "instruction \(position) (\(instruction.opcode)) uses a register outside the frame of \(registerCount)")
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
			}
		}
		if let failure {
			words.deallocate()
			throw failure
		}

		// From here on the buffer belongs to the owner, and through the
		// payload to the code object.
		let owner = CodeOwner(instructions: words, instructionCount: wordCount, name: name, lines: lines)
		let payload = CodePayload(
			instructions: words,
			instructionCount: Int32(wordCount),
			registerCount: Int32(registerCount),
			parameterCount: Int32(parameterCount),
			owner: owner
		)
		let code = runtime.heap.allocateWithPayload(type: .code, payload: payload, kind: .code, fieldCount: constants.count)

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
			case .descriptor(let constraint, let defaultType, let name, let isRW):
				let defaultValue = Value.object(runtime.types.typeObject(of: defaultType))
				value = .object(runtime.makeDescriptor(constraint: constraint, defaultValue: defaultValue, name: name, isRW: isRW))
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
			}
			runtime.heap.setField(code, index, value)
		}
		runtime.heap.closeScope(scope)
		return code
	}
}
