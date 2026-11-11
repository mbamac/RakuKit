// The interpreter loop, and the entry into it from Swift.
//
// The loop is one function with one `switch`. Its state lives in local
// variables: the program counter, the base of the running frame's registers
// and its constant pool. Everything that is not the common case of an
// instruction is a call of a function that is not inlined, so the loop stays
// small where it is hot.
//
// What the loop does not keep in step with memory is the program counter of
// the running frame; it is written down only when an instruction fails. The
// top of the register segment and the frame count are always current,
// because the collector reads them.

extension Heap {
	// A `Scalar` whose descriptor allows any value and assignment: the case
	// in which a store needs no further checks. The two low bits of the
	// descriptor's header are `DescriptorFlags.rw` and `.unconstrained`.
	@inline(__always)
	func isPlainScalar(_ container: ObjRef) -> Bool {
		if headerPointer(Int(container.index)).pointee.typeID.raw != TypeID.scalar.raw {
			return false
		}
		let descriptor = field(container, ScalarLayout.descriptor)
		return headerPointer(Int(descriptor.referenceIndex)).pointee.aux & 0b11 == 0b11
	}
}

extension Runtime {
	// MARK: Diagnostics

	/// Number of frames currently alive: the depth of calls in progress.
	public var frameDepth: Int { task.pointee.frameCount }

	/// Number of register slots currently in use by all frames.
	public var registerTop: Int { task.pointee.top }

	// MARK: Entry from Swift

	/// Calls a code object from Swift code.
	///
	/// The callee and the arguments are protected for the duration of the
	/// call; the result is not rooted. The call can be made from inside a
	/// native function: the new frames are stacked above the frames already
	/// running.
	///
	/// - Parameters:
	///   - callee: A code object; a container is replaced by its content.
	///   - arguments: The arguments, as many as the code object takes.
	/// - Returns: What the code returned.
	/// - Throws: ``Raise`` when the callee is not code, the argument count
	///   is wrong, or the code fails; ``takeFault()`` tells which.
	public mutating func call(_ callee: Value, _ arguments: [Value] = []) throws(Raise) -> Value {
		let target = heap.decont(callee)
		guard heap.isCode(target) else {
			throw fail(.notCallable, "Cannot call a value of type \(typeName(of: target)): it is not code")
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// Roots protected in a row are adjacent, which makes them usable as
		// the argument block.
		let first = heap.protect(target)
		for argument in arguments {
			heap.protect(argument)
		}
		return try callCode(target.ref, UnsafePointer(heap.scopedRootPointer(first)) + 1, arguments.count)
	}

	// Runs a code object to completion on top of the current frames.
	mutating func callCode(_ code: ObjRef, _ argumentBase: UnsafePointer<Value>, _ argumentCount: Int) throws(Raise) -> Value {
		let task = self.task
		let savedTop = task.pointee.top
		let savedDepth = task.pointee.frameCount
		let registers = task.pointee.registers
		// One slot for the result, then the frame. The slot is written
		// before anything can collect, so it is a valid root from the start.
		let resultSlot = savedTop
		let base = savedTop + 1
		if base + argumentCount > task.pointee.registerCapacity {
			throw stackExhausted()
		}
		registers[resultSlot] = .object(code)
		var index = 0
		while index < argumentCount {
			registers[base + index] = argumentBase[index]
			index += 1
		}
		do {
			_ = try pushFrame(task, code: code, base: base, argumentCount: argumentCount, resultSlot: resultSlot, returnPC: nil)
			// The result slot is part of the scanned range from here on.
			try execute(task)
		} catch {
			// Unwinding is dropping the frames: nothing in them needs to
			// run on the way out yet.
			task.pointee.frameCount = savedDepth
			task.pointee.top = savedTop
			throw Raise()
		}
		let result = registers[resultSlot]
		task.pointee.top = savedTop
		return result
	}

	// MARK: Frames

	// Makes a frame for `code` whose registers start at slot `base`, where
	// the arguments already lie. Returns the first instruction.
	@inline(__always)
	mutating func pushFrame(
		_ task: UnsafeMutablePointer<VMTask>,
		code: ObjRef,
		base: Int,
		argumentCount: Int,
		resultSlot: Int,
		returnPC: UnsafePointer<UInt64>?
	) throws(Raise) -> UnsafePointer<UInt64> {
		let info = heap.codePayload(code)
		if argumentCount != Int(info.pointee.parameterCount) {
			throw wrongArgumentCount(code, argumentCount)
		}
		let limit = base + Int(info.pointee.registerCount)
		let depth = task.pointee.frameCount
		if limit > task.pointee.registerCapacity || depth >= task.pointee.frameCapacity {
			throw stackExhausted()
		}
		// Registers that are not arguments start out absent. Whatever an
		// earlier frame left in these slots must not be seen by the
		// collector, and the slots become roots as soon as `top` rises.
		let registers = task.pointee.registers
		var slot = base + argumentCount
		while slot < limit {
			registers[slot] = .absent
			slot += 1
		}
		task.pointee.frames[depth] = FrameRecord(
			code: code,
			base: UInt32(base),
			limit: UInt32(limit),
			resultSlot: UInt32(resultSlot),
			returnPC: returnPC,
			constants: heap.fields(of: code)
		)
		task.pointee.frameCount = depth + 1
		task.pointee.top = limit
		return UnsafePointer(info.pointee.instructions)
	}

	@inline(never)
	mutating func wrongArgumentCount(_ code: ObjRef, _ argumentCount: Int) -> Raise {
		let expected = heap.parameterCount(of: code)
		let name = heap.name(ofCode: code)
		let callee = name.isEmpty ? "the code" : "'\(name)'"
		let problem = argumentCount < expected ? "Too few" : "Too many"
		return fail(.wrongArgumentCount, "\(problem) positionals passed to \(callee); expected \(expected) arguments but got \(argumentCount)")
	}

	@inline(never)
	mutating func stackExhausted() -> Raise {
		fail(.stackExhausted, "Calls are nested too deep: \(task.pointee.frameCount) frames, \(task.pointee.top) registers")
	}

	@inline(never)
	mutating func notCallable(_ value: Value) -> Raise {
		fail(.notCallable, "Cannot call a value of type \(typeName(of: value)): it is not code")
	}

	@inline(never)
	mutating func methodNotFound(_ name: Symbol, _ invocant: Value) -> Raise {
		fail(.methodNotFound, "No such method '\(symbols.name(of: name))' for invocant of type '\(typeName(of: invocant))'")
	}

	// Remembers the source line of the instruction that failed, unless a
	// frame further in has already done so.
	@inline(never)
	mutating func noteFaultLocation(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>) {
		guard var fault = pendingFault, fault.line == nil, task.pointee.frameCount > 0 else {
			return
		}
		let code = task.pointee.frames[task.pointee.frameCount - 1].code
		let start = UnsafePointer(heap.codePayload(code).pointee.instructions)
		// `pc` has already moved past the instruction.
		fault.line = heap.line(ofInstruction: (pc - start) - 1, in: code)
		pendingFault = fault
	}

	// The place where the machine can be interrupted between instructions:
	// reached after a number of calls and backward jumps, so every loop and
	// every recursion passes through it. Returns the budget until the next
	// one.
	@inline(never)
	mutating func safepoint() -> Int {
		vmStatistics.safepoints += 1
		return safepointInterval
	}

	// MARK: Inline paths

	// Moves the program counter. A backward jump closes a loop, so it is
	// counted towards the next safepoint.
	@inline(__always)
	mutating func jump(_ pc: inout UnsafePointer<UInt64>, _ budget: inout Int, by offset: Int) {
		pc += offset
		if offset < 0 {
			budget -= 1
			if budget <= 0 {
				budget = safepoint()
			}
		}
	}

	// Counts a call towards the next safepoint: recursion loops too.
	@inline(__always)
	mutating func countCall(_ budget: inout Int) {
		budget -= 1
		if budget <= 0 {
			budget = safepoint()
		}
	}

	@inline(__always)
	mutating func compare(_ relation: CoreOperators.Relation, _ lhs: Value, _ rhs: Value) throws(Raise) -> Bool {
		if Value.bothInt(lhs, rhs) {
			let left = lhs.intValue
			let right = rhs.intValue
			switch relation {
			case .equal: return left == right
			case .less: return left < right
			case .lessOrEqual: return left <= right
			case .greater: return left > right
			case .greaterOrEqual: return left >= right
			}
		}
		if Value.bothNum(lhs, rhs) {
			let left = lhs.numValue
			let right = rhs.numValue
			switch relation {
			case .equal: return left == right
			case .less: return left < right
			case .lessOrEqual: return left <= right
			case .greater: return left > right
			case .greaterOrEqual: return left >= right
			}
		}
		return try CoreOperators.compare(relation, &self, lhs, rhs)
	}

	@inline(__always)
	mutating func isTrue(_ value: Value) throws(Raise) -> Bool {
		if value.isBool {
			return value.boolValue
		}
		if value.isInt {
			return value.intValue != 0
		}
		return try CoreOperators.truth(&self, value)
	}

	@inline(__always)
	mutating func step(_ target: Value, by delta: Int64, returningOld: Bool) throws(Raise) -> Value {
		if target.isContainer && heap.isPlainScalar(target.ref) {
			let old = heap.field(target.ref, ScalarLayout.value)
			if old.isInt {
				let outcome = old.intValue.addingReportingOverflow(delta)
				if !outcome.overflow {
					let updated = Value.int(outcome.partialValue)
					heap.setField(target.ref, ScalarLayout.value, updated)
					return returningOld ? old : updated
				}
			}
		}
		return try CoreOperators.step(&self, target, by: delta, returningOld: returningOld)
	}

	// MARK: The loop

	// Runs the top frame of the task until it returns. On a failure the
	// frames are left as they are; the caller drops them.
	@inline(never)
	mutating func execute(_ task: UnsafeMutablePointer<VMTask>) throws(Raise) {
		let registers = task.pointee.registers
		let frames = task.pointee.frames
		let entry = frames[task.pointee.frameCount - 1]
		var regs = registers + Int(entry.base)
		var consts = entry.constants
		var pc = UnsafePointer(heap.codePayload(entry.code).pointee.instructions)
		var budget = safepointInterval

		while true {
			let word = pc.pointee
			pc += 1
			let a = Instruction.a(word)
			do {
				switch Instruction.opcode(word) {
				case .move:
					regs[a] = regs[Instruction.b(word)]

				case .loadInt:
					regs[a] = .int(Int64(Instruction.signedWide(word)))

				case .loadConst:
					regs[a] = consts[Instruction.wide(word)]

				case .loadBool:
					regs[a] = .bool(Instruction.b(word) != 0)

				case .loadNil:
					regs[a] = nilValue

				case .loadCurrentCode:
					regs[a] = .object(frames[task.pointee.frameCount - 1].code)

				case .decont:
					regs[a] = heap.decont(regs[Instruction.b(word)])

				case .newScalar:
					let descriptor = consts[Instruction.wide(word)]
					regs[a] = makeScalar(descriptor: descriptor.ref)

				case .assign:
					let target = regs[a]
					let value = regs[Instruction.b(word)]
					// `Nil` and a container on the right need the full
					// assignment; so does every container that is not a
					// plain `Scalar`.
					if target.isContainer && !value.isContainer && value != nilValue && heap.isPlainScalar(target.ref) {
						heap.setField(target.ref, ScalarLayout.value, value)
					} else {
						try assign(value, to: target)
					}

				case .add:
					let lhs = regs[Instruction.b(word)]
					let rhs = regs[Instruction.c(word)]
					if Value.bothInt(lhs, rhs) {
						let outcome = lhs.intValue.addingReportingOverflow(rhs.intValue)
						if !outcome.overflow {
							regs[a] = .int(outcome.partialValue)
							continue
						}
					} else if Value.bothNum(lhs, rhs) {
						regs[a] = .num(lhs.numValue + rhs.numValue)
						continue
					}
					regs[a] = try CoreOperators.arithmetic(.add, &self, lhs, rhs)

				case .sub:
					let lhs = regs[Instruction.b(word)]
					let rhs = regs[Instruction.c(word)]
					if Value.bothInt(lhs, rhs) {
						let outcome = lhs.intValue.subtractingReportingOverflow(rhs.intValue)
						if !outcome.overflow {
							regs[a] = .int(outcome.partialValue)
							continue
						}
					} else if Value.bothNum(lhs, rhs) {
						regs[a] = .num(lhs.numValue - rhs.numValue)
						continue
					}
					regs[a] = try CoreOperators.arithmetic(.sub, &self, lhs, rhs)

				case .mul:
					let lhs = regs[Instruction.b(word)]
					let rhs = regs[Instruction.c(word)]
					if Value.bothInt(lhs, rhs) {
						let outcome = lhs.intValue.multipliedReportingOverflow(by: rhs.intValue)
						if !outcome.overflow {
							regs[a] = .int(outcome.partialValue)
							continue
						}
					} else if Value.bothNum(lhs, rhs) {
						regs[a] = .num(lhs.numValue * rhs.numValue)
						continue
					}
					regs[a] = try CoreOperators.arithmetic(.mul, &self, lhs, rhs)

				case .mod:
					let lhs = regs[Instruction.b(word)]
					let rhs = regs[Instruction.c(word)]
					if Value.bothInt(lhs, rhs) {
						let divisor = rhs.intValue
						if divisor != 0 && divisor != -1 {
							regs[a] = .int(CoreOperators.flooredRemainder(lhs.intValue, divisor))
							continue
						}
					}
					regs[a] = try CoreOperators.arithmetic(.mod, &self, lhs, rhs)

				case .addImm:
					let lhs = regs[Instruction.b(word)]
					let immediate = Int64(Instruction.signedC(word))
					if lhs.isInt {
						let outcome = lhs.intValue.addingReportingOverflow(immediate)
						if !outcome.overflow {
							regs[a] = .int(outcome.partialValue)
							continue
						}
					}
					regs[a] = try CoreOperators.arithmetic(.add, &self, lhs, .int(immediate))

				case .mulImm:
					let lhs = regs[Instruction.b(word)]
					let immediate = Int64(Instruction.signedC(word))
					if lhs.isInt {
						let outcome = lhs.intValue.multipliedReportingOverflow(by: immediate)
						if !outcome.overflow {
							regs[a] = .int(outcome.partialValue)
							continue
						}
					}
					regs[a] = try CoreOperators.arithmetic(.mul, &self, lhs, .int(immediate))

				case .modImm:
					let lhs = regs[Instruction.b(word)]
					let immediate = Int64(Instruction.signedC(word))
					if lhs.isInt && immediate != 0 && immediate != -1 {
						regs[a] = .int(CoreOperators.flooredRemainder(lhs.intValue, immediate))
						continue
					}
					regs[a] = try CoreOperators.arithmetic(.mod, &self, lhs, .int(immediate))

				case .neg:
					let operand = regs[Instruction.b(word)]
					if operand.isInt {
						let outcome = (0 as Int64).subtractingReportingOverflow(operand.intValue)
						if !outcome.overflow {
							regs[a] = .int(outcome.partialValue)
							continue
						}
					} else if operand.isNum {
						regs[a] = .num(-operand.numValue)
						continue
					}
					regs[a] = try CoreOperators.negate(&self, operand)

				case .concat:
					regs[a] = try CoreOperators.concat(&self, regs[Instruction.b(word)], regs[Instruction.c(word)])

				case .preInc:
					regs[a] = try step(regs[Instruction.b(word)], by: 1, returningOld: false)

				case .preDec:
					regs[a] = try step(regs[Instruction.b(word)], by: -1, returningOld: false)

				case .postInc:
					regs[a] = try step(regs[Instruction.b(word)], by: 1, returningOld: true)

				case .postDec:
					regs[a] = try step(regs[Instruction.b(word)], by: -1, returningOld: true)

				case .numEq:
					regs[a] = .bool(try compare(.equal, regs[Instruction.b(word)], regs[Instruction.c(word)]))

				case .numNe:
					regs[a] = .bool(!(try compare(.equal, regs[Instruction.b(word)], regs[Instruction.c(word)])))

				case .numLt:
					regs[a] = .bool(try compare(.less, regs[Instruction.b(word)], regs[Instruction.c(word)]))

				case .numLe:
					regs[a] = .bool(try compare(.lessOrEqual, regs[Instruction.b(word)], regs[Instruction.c(word)]))

				case .numGt:
					regs[a] = .bool(try compare(.greater, regs[Instruction.b(word)], regs[Instruction.c(word)]))

				case .numGe:
					regs[a] = .bool(try compare(.greaterOrEqual, regs[Instruction.b(word)], regs[Instruction.c(word)]))

				case .toBool:
					regs[a] = .bool(try isTrue(regs[Instruction.b(word)]))

				case .not:
					regs[a] = .bool(!(try isTrue(regs[Instruction.b(word)])))

				case .jump:
					jump(&pc, &budget, by: Instruction.signedWide(word))

				case .jumpIfTrue:
					if try isTrue(regs[a]) {
						jump(&pc, &budget, by: Instruction.signedWide(word))
					}

				case .jumpIfFalse:
					if !(try isTrue(regs[a])) {
						jump(&pc, &budget, by: Instruction.signedWide(word))
					}

				case .jumpIfDefined:
					let value = regs[a]
					// Numbers held in the value itself are always defined;
					// only an object can be a type object.
					if value.isInt || value.isNum || heap.isDefined(value) {
						jump(&pc, &budget, by: Instruction.signedWide(word))
					}

				// Each fused comparison has a case of its own: a shared case
				// would have to look at the opcode a second time.
				case .jumpIfEq:
					if try compare(.equal, regs[a], regs[Instruction.b(word)]) {
						jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfNe:
					if !(try compare(.equal, regs[a], regs[Instruction.b(word)])) {
						jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfLt:
					if try compare(.less, regs[a], regs[Instruction.b(word)]) {
						jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfNotLt:
					if !(try compare(.less, regs[a], regs[Instruction.b(word)])) {
						jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfLe:
					if try compare(.lessOrEqual, regs[a], regs[Instruction.b(word)]) {
						jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfNotLe:
					if !(try compare(.lessOrEqual, regs[a], regs[Instruction.b(word)])) {
						jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfGt:
					if try compare(.greater, regs[a], regs[Instruction.b(word)]) {
						jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfNotGt:
					if !(try compare(.greater, regs[a], regs[Instruction.b(word)])) {
						jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfGe:
					if try compare(.greaterOrEqual, regs[a], regs[Instruction.b(word)]) {
						jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfNotGe:
					if !(try compare(.greaterOrEqual, regs[a], regs[Instruction.b(word)])) {
						jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .call:
					let callee = heap.decont(regs[a])
					if !heap.isCode(callee) {
						throw notCallable(callee)
					}
					let base = (regs - registers) + a + 1
					pc = try pushFrame(task, code: callee.ref, base: base, argumentCount: Instruction.b(word), resultSlot: base - 1, returnPC: pc)
					regs = registers + base
					consts = heap.fields(of: callee.ref)
					countCall(&budget)

				case .callNative:
					let function = natives.functions[Instruction.c(word)]
					regs[a] = try function(&self, Arguments(base: regs + a, count: Instruction.b(word)))

				case .callMethod:
					// The invocant is passed without its container.
					let invocant = heap.decont(regs[a])
					regs[a] = invocant
					let name = Symbol(id: UInt32(truncatingIfNeeded: consts[Instruction.c(word)].rawPayload))
					let type = heap.typeID(of: invocant)
					if type.raw == 0 {
						throw methodNotFound(name, invocant)
					}
					let method = types.findMethod(name, in: type)
					switch method.kind {
					case .native:
						let function = natives.functions[Int(method.native.raw)]
						regs[a] = try function(&self, Arguments(base: regs + a, count: Instruction.b(word)))
					case .code:
						let base = (regs - registers) + a
						pc = try pushFrame(task, code: method.code, base: base, argumentCount: Instruction.b(word), resultSlot: base, returnPC: pc)
						regs = registers + base
						consts = heap.fields(of: method.code)
						countCall(&budget)
					case .absent:
						throw methodNotFound(name, invocant)
					}

				case .ret:
					let depth = task.pointee.frameCount - 1
					let record = frames[depth]
					registers[Int(record.resultSlot)] = regs[a]
					task.pointee.frameCount = depth
					guard let returnPC = record.returnPC else {
						// A frame entered from Swift: its caller is waiting
						// outside the loop and restores the top itself.
						return
					}
					let caller = frames[depth - 1]
					regs = registers + Int(caller.base)
					consts = caller.constants
					pc = returnPC
					task.pointee.top = Int(caller.limit)
				}
			} catch {
				noteFaultLocation(task, pc)
				throw Raise()
			}
		}
	}
}
