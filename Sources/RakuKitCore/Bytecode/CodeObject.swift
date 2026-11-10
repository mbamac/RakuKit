// The code object: a heap object whose traced fields are the constant pool
// and whose payload points at the instructions.

// Owns the instruction buffer and the data nobody reads while running. A
// class, so that the buffer is freed exactly when the payload of the code
// object is deinitialized; the loop never touches it.
final class CodeOwner {
	let instructions: UnsafeMutablePointer<UInt64>
	let instructionCount: Int
	let name: String
	// One entry per instruction word; 0 means "no line known".
	let lines: [UInt32]

	init(instructions: UnsafeMutablePointer<UInt64>, instructionCount: Int, name: String, lines: [UInt32]) {
		self.instructions = instructions
		self.instructionCount = instructionCount
		self.name = name
		self.lines = lines
	}

	deinit {
		instructions.deallocate()
	}
}

// The payload of a code object. What a call needs lies here as plain
// fields, read through a pointer to the payload without copying the struct.
struct CodePayload {
	let instructions: UnsafeMutablePointer<UInt64>
	let instructionCount: Int32
	let registerCount: Int32
	let parameterCount: Int32
	let owner: CodeOwner
}

extension Heap {
	/// Tells whether a value is a code object. A container reference is
	/// not; read its content first.
	@inlinable @inline(__always)
	public func isCode(_ value: Value) -> Bool {
		value.isObject && header(of: value.ref).payloadKind.raw == PayloadKind.code.raw
	}

	@inline(__always)
	func codePayload(_ code: ObjRef) -> UnsafeMutablePointer<CodePayload> {
		payload(of: code, as: CodePayload.self)
	}

	/// Number of registers a frame of the code object has.
	public func registerCount(of code: ObjRef) -> Int {
		Int(codePayload(code).pointee.registerCount)
	}

	/// Number of arguments the code object takes. They arrive in registers
	/// `0 ..< parameterCount`.
	public func parameterCount(of code: ObjRef) -> Int {
		Int(codePayload(code).pointee.parameterCount)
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
