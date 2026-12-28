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

	/// Calls a callable value from Swift code.
	///
	/// The callee and the arguments are protected for the duration of the
	/// call; the result is not rooted. The call can be made from inside a
	/// native function: the new frames are stacked above the frames already
	/// running.
	///
	/// - Parameters:
	///   - callee: A closure, a code object or a dispatcher of `multi`
	///     candidates; a container is replaced by its content.
	///   - arguments: The arguments, as many as the callee takes.
	/// - Returns: What the code returned.
	/// - Throws: ``Raise`` when the callee is not callable, the argument
	///   count is wrong, or the code fails with an exception nothing in it
	///   handles; ``takeFault()`` tells which.
	public mutating func call(_ callee: Value, _ arguments: [Value] = []) throws(Raise) -> Value {
		let target = heap.decont(callee)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// Roots protected in a row are adjacent, which makes them usable as
		// the argument block.
		let first = heap.protect(target)
		for argument in arguments {
			heap.protect(argument)
		}
		return try callValue(target, UnsafePointer(heap.scopedRootPointer(first)) + 1, arguments.count)
	}

	/// Calls a callable value with arguments that already lie in rooted
	/// memory: the way a native function hands some of its own arguments on
	/// to code written in Raku.
	///
	/// - Parameters:
	///   - callee: A closure, a code object or a dispatcher, in rooted
	///     memory itself; a container is replaced by its content.
	///   - arguments: The arguments.
	/// - Returns: What the code returned; not rooted.
	/// - Throws: ``Raise``, in the same cases as the call with an array of
	///   arguments.
	public mutating func call(_ callee: Value, with arguments: Arguments) throws(Raise) -> Value {
		try callValue(heap.decont(callee), UnsafePointer(arguments.base), arguments.count)
	}

	// Calls anything callable. The callee is rooted by the caller.
	mutating func callValue(_ callee: Value, _ argumentBase: UnsafePointer<Value>, _ argumentCount: Int) throws(Raise) -> Value {
		// A value that is no object has no reference to hand on; whether an
		// object can be called is found out where its frame is made.
		guard callee.isObject else {
			throw notCallable(callee)
		}
		return try callCode(callee.ref, argumentBase, argumentCount)
	}

	// Runs a closure, a code object or a dispatcher to completion on top of
	// the current frames.
	mutating func callCode(_ callee: ObjRef, _ argumentBase: UnsafePointer<Value>, _ argumentCount: Int) throws(Raise) -> Value {
		// The loop entered below runs on the native stack, above whatever
		// native code made this call: a chain of such calls ends here,
		// as one of frames ends in `pushFrame`, while the error can still
		// be reported.
		try requireNativeStack()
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
		registers[resultSlot] = .object(callee)
		var index = 0
		while index < argumentCount {
			registers[base + index] = argumentBase[index]
			index += 1
		}
		do {
			_ = try enterFrame(task, .object(callee), base: base, argumentCount: argumentCount, resultSlot: resultSlot, returnPC: nil)
			// The result slot is part of the scanned range from here on.
			try execute(task)
		} catch {
			// No handler among the frames of this call took the exception.
			// It goes on to the native code that made the call, across
			// which nothing can be resumed, so the frames are given up
			// here, each after its leave actions; the description of the
			// failure stays pending, unless one of those actions failed
			// in its turn.
			abandonFrames(task, to: savedDepth)
			task.pointee.top = savedTop
			throw Raise()
		}
		let result = registers[resultSlot]
		task.pointee.top = savedTop
		return result
	}

	// MARK: Frames

	// Makes a frame for `callee`, a closure or a code object, whose
	// registers start at slot `base`, where the arguments already lie.
	// Returns the first instruction.
	//
	// The number of arguments has been found right by the caller. This
	// function is the whole of a call on its short way, and it is written
	// so that nothing in it returns from a function that is not inlined
	// except the zeroing: a call that comes back forces everything alive
	// around it out of the scratch registers, for every path through the
	// loop. Whatever a call needs beyond this goes through `enterFrame`,
	// which is not inlined as a whole.
	@inline(__always)
	mutating func pushFrame(
		_ task: UnsafeMutablePointer<VMTask>,
		callee: ObjRef,
		entry: UnsafeMutableRawPointer,
		base: Int,
		argumentCount: Int,
		resultSlot: Int,
		returnPC: UnsafePointer<UInt64>?
	) throws(Raise) -> UnsafePointer<UInt64> {
		let limit = base + CodeEntry.registerCount(entry)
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
			callee: callee,
			base: UInt32(base),
			limit: UInt32(limit),
			resultSlot: UInt32(resultSlot),
			returnPC: returnPC,
			constants: CodeEntry.constants(entry)
		)
		task.pointee.frameCount = depth + 1
		task.pointee.top = limit
		return CodeEntry.instructions(entry)
	}

	// A call on its long way: everything that is not "a closure or a code
	// object called with exactly as many arguments as it has parameters".
	// The positional arguments lie in the registers from `base` on. A
	// dispatcher chooses its candidate, a signature is bound, a call that
	// leaves out optional parameters is accepted, and every call that
	// cannot be made is described, in `enterFrameBinding`. Returns the
	// first instruction of the new frame; the loop reads the rest of what
	// it needs from the frame record.
	@inline(never)
	mutating func enterFrame(
		_ task: UnsafeMutablePointer<VMTask>,
		_ callee: Value,
		base: Int,
		argumentCount: Int,
		resultSlot: Int,
		returnPC: UnsafePointer<UInt64>?
	) throws(Raise) -> UnsafePointer<UInt64> {
		// The middle way: a signature of scalar positional parameters,
		// some of them typed or optional, called with positional arguments.
		// The arguments are checked where they lie, against a table of
		// plain numbers; the parameters left out are filled in; nothing is
		// allocated and nothing is copied. A call that does not fit goes on
		// to the general binding below, which describes what is wrong.
		if heap.isInvocable(callee) {
			let info = heap.codePayload(heap.codeObject(of: callee.ref))
			let most = Int(info.pointee.positionalCount)
			if info.pointee.signatureFlags & SignatureFlags.quick.rawValue != 0
				&& argumentCount >= Int(info.pointee.requiredParameterCount) && argumentCount <= most
				&& base + Int(info.pointee.entry.registerCount) <= task.pointee.registerCapacity
				// While some routine is wrapped, the general way below
				// asks whether this one is.
				&& deferralSupport.wrappedCount == 0
			{
				let registers = task.pointee.registers
				let table = info.pointee.quickParameters
				var index = 0
				var fits = true
				while index < argumentCount {
					let wanted = table[2 * index]
					if wanted != 0 {
						let type = heap.typeID(of: heap.decont(registers[base + index]))
						if type.raw != wanted && (type.raw == 0 || !types.isSubtype(type, of: TypeID(raw: wanted))) {
							fits = false
							break
						}
					}
					index += 1
				}
				if fits {
					while index < most {
						let absent = table[2 * index + 1]
						registers[base + index] = absent == 0 ? .absent : .object(types.typeObject(of: TypeID(raw: absent)))
						index += 1
					}
					return try pushFrame(
						task,
						callee: callee.ref,
						entry: heap.payloadPointer(callee.ref),
						base: base,
						argumentCount: most,
						resultSlot: resultSlot,
						returnPC: returnPC
					)
				}
			}
		}
		let arguments = CallArguments(
			positional: UnsafePointer(task.pointee.registers + base),
			positionalCount: argumentCount,
			names: nil,
			named: nil,
			namedCount: 0
		)
		return try enterFrameBinding(task, callee, arguments, base: base, resultSlot: resultSlot, returnPC: returnPC)
	}

	// The argument count test of code that takes a row of positional
	// arguments as they lie: accepts a call that leaves out optional
	// parameters and describes every mismatch.
	mutating func checkArgumentCount(_ callee: ObjRef, _ argumentCount: Int) throws(Raise) {
		// Read from the payload in place: the accessors of the heap that
		// are ordinary functions are handed a copy of the heap structure.
		let info = heap.codePayload(heap.codeObject(of: callee))
		let most = Int(info.pointee.positionalCount)
		let fewest = Int(info.pointee.requiredParameterCount)
		if argumentCount >= fewest && argumentCount <= most {
			return
		}
		throw wrongPositionalCount(argumentCount, fewest: fewest, most: most, takesRest: false)
	}

	// The failure of a call that passes a number of positional arguments
	// the signature does not take. `takesRest` says that the signature has
	// no upper limit, so the call passed too few.
	@inline(never)
	mutating func wrongPositionalCount(_ passed: Int, fewest: Int, most: Int, takesRest: Bool) -> Raise {
		if takesRest {
			return fail(.wrongArgumentCount, "Too few positionals passed; expected at least \(fewest) arguments but got only \(passed)")
		}
		let problem = passed < fewest ? "Too few" : "Too many"
		let expected: String
		if fewest == most {
			expected = most == 1 ? "1 argument" : "\(most) arguments"
		} else if fewest + 1 == most {
			expected = "\(fewest) or \(most) arguments"
		} else {
			expected = "\(fewest) to \(most) arguments"
		}
		return fail(.wrongArgumentCount, "\(problem) positionals passed; expected \(expected) but got \(passed)")
	}

	@inline(never)
	mutating func stackExhausted() -> Raise {
		fail(.stackExhausted, "Calls are nested too deep: \(task.pointee.frameCount) frames, \(task.pointee.top) registers")
	}

	@inline(never)
	mutating func notCallable(_ value: Value) -> Raise {
		// Calling a value is calling its `CALL-ME` method, which only code
		// has. A string is named by its text, as in `methodNotFound`.
		let callee = heap.decont(value)
		let type = typeName(of: callee)
		let error: Raise
		if heap.isStr(callee) {
			error = fail(.notCallable, "No such method 'CALL-ME' for string '\(heap.string(of: callee))'")
		} else {
			error = fail(.notCallable, "No such method 'CALL-ME' for invocant of type '\(type)'")
		}
		// The attributes of `X::Method::NotFound`, as `methodNotFound`
		// describes them.
		pendingFault?.fields = [
			FaultField("method", .string("CALL-ME")),
			FaultField("typename", .string(type)),
			FaultField("private", .boolean(false)),
		]
		return error
	}

	@inline(never)
	mutating func methodNotFound(_ name: Symbol, _ invocant: Value) -> Raise {
		// A string is named by its text, every other invocant by its type;
		// a string is anything with the representation of one, so a word
		// that is also a number counts.
		let value = heap.decont(invocant)
		let method = symbols.name(of: name)
		let type = typeName(of: value)
		let error: Raise
		if heap.isStr(value) {
			error = fail(.methodNotFound, "No such method '\(method)' for string '\(heap.string(of: value))'")
		} else {
			error = fail(.methodNotFound, "No such method '\(method)' for invocant of type '\(type)'")
		}
		// The attributes of `X::Method::NotFound`, described without an
		// allocation: a failure here is often taken back by the caller.
		pendingFault?.fields = [
			FaultField("method", .string(method)),
			FaultField("typename", .string(type)),
			FaultField("private", .boolean(false)),
		]
		// A junction has few methods of its own: a call of any other is
		// a call on each of its values, which whoever made the call may
		// still turn it into.
		if heap.isJunction(value) {
			junctionIsPending = true
		}
		return error
	}

	// Remembers the frame and the source line of the instruction that
	// failed, unless a loop further in has already done so.
	@inline(never)
	mutating func noteFaultLocation(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>) {
		guard task.pointee.frameCount > 0 else {
			return
		}
		if pendingThrowDepth < 0 {
			pendingThrowDepth = task.pointee.frameCount - 1
		}
		guard var fault = pendingFault, fault.line == nil else {
			return
		}
		let code = heap.codeObject(of: task.pointee.frames[task.pointee.frameCount - 1].callee)
		let start = UnsafePointer(heap.codePayload(code).pointee.entry.instructions)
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

	// The safepoint a backward jump of the loop below reaches. Here, and
	// not at every safepoint, the objects that wait for their destroyers
	// get them: the loop is between two instructions, its frame is the
	// topmost and the top of the registers is current, so code can be
	// called above it as a native function would call it. The common case
	// adds three reads and a comparison to a function the loop reaches
	// once in thousands of jumps.
	//
	// A destroyer that fails throws from here, with its failure pending:
	// the failure belongs to the code that was running, see `jump`.
	@inline(never)
	mutating func loopSafepoint() throws(Raise) -> Int {
		vmStatistics.safepoints += 1
		let finalization = types.storage.pointee.finalization
		if finalization.pointee.count != finalization.pointee.head {
			try runPendingDestroyers()
		}
		return safepointInterval
	}

	// MARK: Inline paths

	// Moves the program counter. A backward jump closes a loop, so it is
	// counted towards the next safepoint.
	//
	// The safepoint may throw what a destroyer failed with. The loop takes
	// the program counter for one past the instruction that failed, so it
	// is moved one further first: the failure is then that of the
	// instruction at the target of the jump, the next one the frame was
	// going to run, and the handlers and leave actions that hold for that
	// instruction are the ones that are looked at. All of it lies on the
	// branch that is taken once per budget.
	@inline(__always)
	mutating func jump(_ pc: inout UnsafePointer<UInt64>, _ budget: inout Int, by offset: Int) throws(Raise) {
		pc += offset
		if offset < 0 {
			budget -= 1
			if budget <= 0 {
				do {
					budget = try loopSafepoint()
				} catch {
					pc += 1
					throw Raise()
				}
			}
		}
	}

	// Counts a call towards the next safepoint: recursion loops too. No
	// destroyer is called here: the frame of the callee has just been
	// made and has run nothing, so a failure thrown now would be the
	// failure of an instruction that does not exist.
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

	// Runs the top frame of the task until it returns.
	//
	// An instruction that fails leaves a pending failure and lands in the
	// `catch` below, with every frame still in place. The handlers of the
	// frames this loop runs, from the topmost down to the one it was
	// entered for, are searched there; the loop goes on in the frame of the
	// handler that takes the exception. When none does, the frames are left
	// as they are and the caller drops them.
	//
	// A call without a handler pays nothing for this: handlers are data of
	// the code, looked at only once something has been thrown.
	@inline(never)
	mutating func execute(_ task: UnsafeMutablePointer<VMTask>) throws(Raise) {
		let registers = task.pointee.registers
		let frames = task.pointee.frames
		// The frame the loop was entered for; frames below it belong to
		// whoever is waiting for this loop to return.
		//
		// A task that was suspended is taken up where it stopped: its
		// frames are all there, the loop is the one of its first frame,
		// and the topmost frame goes on at the address the task kept.
		let resumed = task.pointee.resumePC
		task.pointee.resumePC = nil
		let entered = task.pointee.frameCount - 1
		let floor = resumed == nil ? entered : 0
		var regs = registers + Int(frames[entered].base)
		var consts = frames[entered].constants
		var pc = resumed ?? CodeEntry.instructions(heap.payloadPointer(frames[entered].callee))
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
					regs[a] = .object(frames[task.pointee.frameCount - 1].callee)

				case .decont:
					let held = regs[Instruction.b(word)]
					// The plain container first: nothing a proxy needs
					// lies on its way.
					if held.isPlainContainer {
						regs[a] = heap.field(held.ref, ScalarLayout.value)
					} else if held.isProxy {
						// The content is what the code of the proxy says
						// now.
						regs[a] = try fetchProxy(held.ref)
					} else {
						regs[a] = held
					}

				case .handOut:
					if regs[a].isProxy {
						_ = try fetchProxy(regs[a].ref)
					}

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
					try jump(&pc, &budget, by: Instruction.signedWide(word))

				case .jumpIfTrue:
					if try isTrue(regs[a]) {
						try jump(&pc, &budget, by: Instruction.signedWide(word))
					}

				case .jumpIfFalse:
					if !(try isTrue(regs[a])) {
						try jump(&pc, &budget, by: Instruction.signedWide(word))
					}

				case .jumpIfDefined:
					let value = regs[a]
					// Numbers held in the value itself are always defined;
					// only an object can be a type object.
					if value.isInt || value.isNum || heap.isDefined(value) {
						try jump(&pc, &budget, by: Instruction.signedWide(word))
					}

				// Each fused comparison has a case of its own: a shared case
				// would have to look at the opcode a second time.
				case .jumpIfEq:
					if try compare(.equal, regs[a], regs[Instruction.b(word)]) {
						try jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfNe:
					if !(try compare(.equal, regs[a], regs[Instruction.b(word)])) {
						try jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfLt:
					if try compare(.less, regs[a], regs[Instruction.b(word)]) {
						try jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfNotLt:
					if !(try compare(.less, regs[a], regs[Instruction.b(word)])) {
						try jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfLe:
					if try compare(.lessOrEqual, regs[a], regs[Instruction.b(word)]) {
						try jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfNotLe:
					if !(try compare(.lessOrEqual, regs[a], regs[Instruction.b(word)])) {
						try jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfGt:
					if try compare(.greater, regs[a], regs[Instruction.b(word)]) {
						try jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfNotGt:
					if !(try compare(.greater, regs[a], regs[Instruction.b(word)])) {
						try jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfGe:
					if try compare(.greaterOrEqual, regs[a], regs[Instruction.b(word)]) {
						try jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .jumpIfNotGe:
					if !(try compare(.greaterOrEqual, regs[a], regs[Instruction.b(word)])) {
						try jump(&pc, &budget, by: Instruction.signedC(word))
					}

				case .call:
					let callee = heap.decont(regs[a])
					let base = (regs - registers) + a + 1
					if heap.isInvocable(callee) {
						let entry = heap.payloadPointer(callee.ref)
						if Instruction.b(word) == CodeEntry.parameterCount(entry) {
							// The short way: no function is called that
							// returns here, see `pushFrame`.
							pc = try pushFrame(task, callee: callee.ref, entry: entry, base: base, argumentCount: Instruction.b(word), resultSlot: base - 1, returnPC: pc)
							regs = registers + base
							consts = CodeEntry.constants(entry)
							countCall(&budget)
							continue
						}
					}
					// A dispatcher, optional parameters, or a call that
					// cannot be made.
					pc = try enterFrame(task, callee, base: base, argumentCount: Instruction.b(word), resultSlot: base - 1, returnPC: pc)
					regs = registers + base
					consts = frames[task.pointee.frameCount - 1].constants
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
						let entry = heap.payloadPointer(method.code)
						// The count of a method call: the method was found
						// by the type of the invocant.
						if Instruction.b(word) == CodeEntry.methodParameterCount(entry) {
							pc = try pushFrame(task, callee: method.code, entry: entry, base: base, argumentCount: Instruction.b(word), resultSlot: base, returnPC: pc)
						} else {
							pc = try enterFrame(task, .object(method.code), base: base, argumentCount: Instruction.b(word), resultSlot: base, returnPC: pc)
						}
						regs = registers + base
						consts = frames[task.pointee.frameCount - 1].constants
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

				case .closure:
					regs[a] = makeClosure(task, consts[Instruction.wide(word)].ref)

				case .loadCapture:
					let running = frames[task.pointee.frameCount - 1].callee
					regs[a] = heap.field(running, ClosureLayout.firstCapture + Instruction.wide(word))

				case .newArray:
					regs[a] = makeArray(descriptor: consts[Instruction.wide(word)].ref)

				case .atPos:
					let target = regs[Instruction.b(word)]
					let index = regs[Instruction.c(word)]
					if target.isObject && index.isInt {
						// Absent stands for everything the inline path does
						// not decide: not a positional object, an index
						// outside it, an element never assigned.
						let element = heap.plainSlot(target.ref, index.intValue)
						// Neither absent nor a proxy, in one test: a proxy
						// is asked on its way out, below.
						if element.isPlainlyPresent {
							regs[a] = element
							continue
						}
					}
					// The word goes along: it says whether the element is
					// read to be assigned to, which only an object whose
					// class answers the subscript itself cares about.
					regs[a] = try handOut(CoreLists.atPos(&self, target, index, instruction: word))

				case .regex:
					// The regex loop runs this instruction and the regex
					// instructions that follow it, on this frame, and gives
					// back where to go on. It never enters or leaves a
					// frame, so the registers and the constants stay what
					// they are; a failure of the match is a jump inside it,
					// not an error.
					pc = try executeRegex(task, pc - 1, regs, consts)

				case .item:
					let source = regs[Instruction.b(word)]
					let value = heap.decont(source)
					// Nearly every value is its own item. One that can be
					// walked (a list, a hash, a sequence, a range) needs a
					// container to stay one; for a result only if it came
					// in one. A junction is looked at there too: a
					// parameter that takes one value refuses it.
					if !heap.needsItemCare(value) || (Instruction.c(word) == 1 && !source.isContainer) {
						regs[a] = value
						continue
					}
					regs[a] = try makeItem(source, holding: value, mode: Instruction.c(word))

				case .control:
					// Whatever the instruction did, it may have entered or
					// left frames: the loop goes on in the frame that is
					// the topmost now. The case has the shape of the long
					// way of `call` and nothing more: one call, one way
					// out. An instruction that ends the frame the loop was
					// entered for says so by throwing with
					// `returnEndedLoop` set, which keeps a second exit and
					// a second safepoint out of the loop's hot code.
					// It is handed nothing the loop would have to keep in
					// a register for it: what it needs beyond the position
					// it reads from the task.
					pc = try executeControl(task, pc)
					let record = frames[task.pointee.frameCount - 1]
					regs = registers + Int(record.base)
					consts = record.constants
				}
			} catch {
				if let handler = findHandler(task, pc, floor: floor) {
					if handler == Runtime.loopEnded {
						// A `return` has ended the frame this loop was
						// entered for.
						return
					}
					// Every frame above the handler's is gone; the loop goes
					// on in that frame, at the handler's target.
					let record = frames[task.pointee.frameCount - 1]
					regs = registers + Int(record.base)
					consts = record.constants
					pc = handler
					continue
				}
				throw Raise()
			}
		}
	}
}
