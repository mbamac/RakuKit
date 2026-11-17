// The text form of a code object, for tests and for people.

extension Runtime {
	/// The instructions of a code object as text, one line per instruction
	/// word.
	///
	/// The format is stable, so tests can compare it:
	///
	/// - registers are `r0`, `r1`, …; immediates are plain numbers;
	/// - a constant is `k3` followed by its value in parentheses: an
	///   integer or a number as digits, a string in double quotes, a type
	///   object as `(Int)`, anything else as the name of its type in angle
	///   brackets;
	/// - a jump target is `@` and the index of the target instruction;
	/// - a native function is shown by its registered name, a method by a
	///   dot and its name.
	///
	/// Examples: `add r2, r0, r1`, `addImm r3, r0, -1`, `loadInt r1, 2`,
	/// `loadConst r0, k0 ("ok 1")`, `loadConst r2, k1 ((Int))` (the inner
	/// parentheses belong to the type object), `jumpIfNotLt r0, r1, @3`,
	/// `call r2, 1`, `callNative r4, 2, infix:<+>`, `callMethod r1, 1, .Str`.
	///
	/// A captured value is read as `loadCapture r1, 0`, the number being the
	/// capture index; a closure is made as `closure r2, k1 (<Code>)`.
	///
	/// - Parameter callable: A code object, or a closure, which shows the
	///   code it runs.
	/// - Returns: The lines, in instruction order.
	public func disassemble(_ callable: ObjRef) -> [String] {
		let code = heap.codeObject(of: callable)
		let info = heap.codePayload(code)
		let count = Int(info.pointee.instructionCount)
		let words = info.pointee.entry.instructions
		var lines: [String] = []
		lines.reserveCapacity(count)
		var index = 0
		while index < count {
			let word = words[index]
			let raw = UInt8(truncatingIfNeeded: word)
			guard let opcode = Opcode(rawValue: raw) else {
				lines.append("<invalid opcode \(raw)>")
				index += 1
				continue
			}
			let a = Instruction.a(word)
			let b = Instruction.b(word)
			let c = Instruction.c(word)
			let name = opcode.mnemonic
			let line: String
			switch opcode.shape {
			case .register:
				line = "\(name) r\(a)"
			case .registerPair:
				line = "\(name) r\(a), r\(b)"
			case .registerTriple:
				line = "\(name) r\(a), r\(b), r\(c)"
			case .registerPairImmediate:
				line = "\(name) r\(a), r\(b), \(Instruction.signedC(word))"
			case .registerImmediate:
				line = "\(name) r\(a), \(Instruction.signedWide(word))"
			case .registerFlag:
				line = "\(name) r\(a), \(b != 0 ? "true" : "false")"
			case .registerConstant:
				let constant = Instruction.wide(word)
				line = "\(name) r\(a), k\(constant) (\(describeConstant(constant, of: code)))"
			case .jump:
				line = "\(name) @\(index + 1 + Instruction.signedWide(word))"
			case .registerJump:
				line = "\(name) r\(a), @\(index + 1 + Instruction.signedWide(word))"
			case .registerPairJump:
				line = "\(name) r\(a), r\(b), @\(index + 1 + Instruction.signedC(word))"
			case .call:
				line = "\(name) r\(a), \(b)"
			case .nativeCall:
				let native = c < natives.count ? natives.name(of: NativeID(raw: UInt32(c))) : "<native \(c)>"
				line = "\(name) r\(a), \(b), \(native)"
			case .methodCall:
				var method = "<constant \(c)>"
				if c < heap.constantCount(of: code) {
					let constant = heap.constant(c, of: code)
					if constant.isInt, let id = UInt32(exactly: constant.intValue), Int(id) <= symbols.count {
						method = "." + symbols.name(of: Symbol(id: id))
					}
				}
				line = "\(name) r\(a), \(b), \(method)"
			case .regex:
				// Shown under the name of the regex instruction; its
				// operands are numbers, never registers.
				let sub = Instruction.regexOpcode(word)
				guard let regex = RegexOpcode(rawValue: sub) else {
					line = "<invalid regex instruction \(sub)>"
					break
				}
				switch regex.shape {
				case .plain:
					line = "\(regex.mnemonic) \(a), \(b), \(c)"
				case .constant:
					let constant = Instruction.wide(word)
					line = "\(regex.mnemonic) \(a), k\(constant) (\(describeConstant(constant, of: code)))"
				case .jump:
					line = "\(regex.mnemonic) \(a), @\(index + 1 + Instruction.signedWide(word))"
				case .immediate:
					line = "\(regex.mnemonic) \(a), \(Instruction.signedWide(word))"
				}
			case .control:
				// Shown under the name of the control instruction.
				let sub = Instruction.controlOpcode(word)
				guard let control = ControlOpcode(rawValue: sub) else {
					line = "<invalid control instruction \(sub)>"
					break
				}
				switch control.shape {
				case .registerConstant:
					let constant = Instruction.wide(word)
					line = "\(control.mnemonic) r\(a), k\(constant) (\(describeConstant(constant, of: code)))"
				case .registerPair:
					line = "\(control.mnemonic) r\(a), r\(b)"
				case .registerJump:
					line = "\(control.mnemonic) r\(a), @\(index + 1 + Instruction.signedWide(word))"
				}
			}
			lines.append(line)
			index += 1
		}
		return lines
	}

	// One constant of a code object, as it appears in disassembled code.
	func describeConstant(_ index: Int, of code: ObjRef) -> String {
		guard index >= 0 && index < heap.constantCount(of: code) else {
			return "out of range"
		}
		let value = heap.constant(index, of: code)
		if value.isInt {
			return String(value.intValue)
		}
		if value.isNum {
			return String(value.numValue)
		}
		if value.isBool {
			return value.boolValue ? "True" : "False"
		}
		if value.isAbsent {
			return "absent"
		}
		if heap.isStr(value) {
			return "\"" + heap.string(of: value) + "\""
		}
		if heap.isBytes(value) {
			return "\(heap.bytes(of: value.ref).count) bytes"
		}
		if heap.isBigInt(value) {
			return heap.intDecimalString(value)
		}
		if heap.isRational(value) {
			// The reduced fraction, which shows what the literal became.
			let numerator = heap.intDecimalString(heap.numerator(of: value))
			let denominator = heap.intDecimalString(heap.denominator(of: value))
			return "<" + numerator + "/" + denominator + ">"
		}
		if value.isObject && heap.header(of: value.ref).isTypeObject {
			return "(" + typeName(of: value) + ")"
		}
		if value.isContainer {
			return "<container>"
		}
		return "<" + typeName(of: value) + ">"
	}
}
