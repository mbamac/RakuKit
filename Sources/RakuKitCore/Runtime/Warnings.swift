// Warnings of native code: how a warning given in the middle of a native
// function reaches the handlers of the program, and the function goes on.
//
// The routine `warn` throws: the loop that made the call looks for a
// handler and lets the call return (`Handlers.swift`). Native code that
// warns in the middle of its work cannot do that, because a throw ends the
// native function. It asks instead, while it runs (`Runtime.warn`):
//
// - a `quietly` around the code that made the call ends the warning, and
//   nothing is written;
// - a `CONTROL` block is called with a `CX::Warn`, on top of the frames
//   alive. When the block resumes the exception, the native function goes
//   on. When it takes the exception, the native function is ended by a
//   throw and the frame of the block's scope goes on behind that scope,
//   as it does for a warning the routine gave. When it does neither, the
//   next handler further out is asked;
// - with no handler the text goes to the standard error of the program.
//
// **Which handlers are in force.** Handlers are ranges of instructions,
// and a frame is inside a range by the instruction it is at. That is known
// of every frame that waits in a call of code: the frame above it says
// where it returns to. It is not known of the frame that made the native
// call, nor of a frame that waits in native code which called code: the
// loop keeps the position to itself for as long as nothing fails. Of such
// a frame the registers tell: code with a handler for warnings puts a mark
// (`warningScopeMark`) into a register of its own at the entry of the
// range and takes it out wherever the range is left
// (`HandlerInfo.mark`). The machine takes it out when it cuts the frame
// back to a place outside of the range (`dropWarningMarks`). A program
// without such a handler has none of this, and a call of a native
// function costs what it did.
//
// **Calling the block.** The block of a handler ends with `endHandler`,
// which works on the frames of one loop. So the block is not called as it
// is: a small piece of code (`assembleWarningCaller`) calls the routine
// `warn` under two handlers of its own, the block and one that takes what
// the block declined. Everything the machine does for a warning of the
// routine then happens among the frames of that call, and what came of it
// is the value the call returns.
//
// **Limits.** A `quietly` is found through any number of native calls. A
// `CONTROL` block is asked only when its frame belongs to the loop that
// made the native call: a block that takes the warning ends frames, and
// frames below a native function are not ended from above it. Where the
// warning was given is not written, because nothing tells the line.

// What the runtime keeps for the warnings of native code.
struct WarningSupport {
	// The permanent root of the mark of warning scopes.
	var mark = RootIndex(raw: UInt32.max)
	// The permanent root of the code a handler block is called through
	// (`Runtime.assembleWarningCaller`).
	var caller = RootIndex(raw: UInt32.max)
	// The handler blocks that are being called for a warning of native
	// code, the innermost last: the frame of the handler's code and the
	// handler's place in the table of that code. None of them, and no
	// handler of the same group, is asked about a warning given meanwhile.
	var running: [(depth: Int32, index: Int32)] = []
	// The handler whose block has taken a warning of native code, from
	// the moment the native code throws until the loop that made the call
	// cuts the stack back; -1 when there is none. Cleared with the
	// pending failure.
	var takenDepth = -1
	var takenIndex = 0
}

extension Runtime {
	/// The value a register holds while its frame is inside a range of
	/// instructions with a handler for warnings; see
	/// ``HandlerInfo/mark``. No program can get hold of it, so nothing
	/// else a register holds is equal to it.
	public var warningScopeMark: Value {
		heap.permanentRoot(warningSupport.mark)
	}

	/// Gives a warning from native code: the handlers of the program are
	/// asked, and without one the text goes to the program's standard
	/// error. After that the caller goes on.
	///
	/// Every warning of built-in code goes through here.
	///
	/// ```swift
	/// try runtime.warn("Use of Nil in numeric context")
	/// return .int(0)
	/// ```
	///
	/// A handler block of the program may run before this returns: the
	/// call can allocate and collect, so whatever the caller holds across
	/// it has to be rooted.
	///
	/// - Parameter message: The text without a final line end.
	/// - Throws: ``Raise`` when a handler block of the program has taken
	///   the warning, which ends the code the block stands in, or has
	///   failed. The caller passes the throw on.
	@inline(never)
	public mutating func warn(_ message: String) throws(Raise) {
		let task = self.task
		var depth = task.pointee.frameCount - 1
		var index = 0
		while let found = warningHandler(task, from: depth, index) {
			if found.silences {
				return
			}
			if try offerWarning(message, task, toHandler: found.index, ofFrame: found.depth) {
				return
			}
			// Declined: the handlers behind this one are next.
			depth = found.depth
			index = found.index + 1
		}
		write(message + "\n", to: .standardError)
	}

	// The innermost handler in force that deals with a warning of native
	// code: among the frames from `startDepth` down, and in the frame at
	// `startDepth` not before handler `startIndex`. `silences` tells a
	// handler that ends the warning from one whose block is to be called.
	// Nothing is allocated.
	func warningHandler(
		_ task: UnsafeMutablePointer<VMTask>,
		from startDepth: Int,
		_ startIndex: Int
	) -> (depth: Int, index: Int, silences: Bool)? {
		let frameCount = task.pointee.frameCount
		guard startDepth >= 0, startDepth < frameCount else {
			return nil
		}
		let frames = task.pointee.frames
		let registers = task.pointee.registers
		let mark = warningScopeMark
		let warning = ExceptionCategories.warn.rawValue
		// A block is called only for a frame the running loop can cut
		// back to, and not from under a leave action that is running.
		let floor = loopFloor(task)
		let lowest = max(floor, leaveBarrier(task, floor: floor) + 1)
		var depth = startDepth
		while depth >= 0 {
			let record = frames[depth]
			let info = heap.codePayload(heap.codeObject(of: record.callee))
			let handlerCount = Int(info.pointee.handlerCount)
			if handlerCount > 0 {
				// The frame waits in the call in front of the address the
				// frame above it returns to, when that frame has one.
				var position = -1
				if depth + 1 < frameCount, let returnPC = frames[depth + 1].returnPC {
					position = (returnPC - UnsafePointer(info.pointee.entry.instructions)) - 1
				}
				var index = depth == startDepth ? startIndex : 0
				while index < handlerCount {
					let candidate = index
					let handler = info.pointee.handlers[candidate]
					index += 1
					guard handler.categories.rawValue & warning != 0, handler.action == .resume || handler.action == .invoke else {
						continue
					}
					if position >= 0 {
						guard position >= Int(handler.start), position < Int(handler.end) else {
							continue
						}
					} else {
						guard handler.mark != HandlerInfo.noRegister,
							registers[Int(record.base) + Int(handler.mark)] == mark
						else {
							continue
						}
					}
					if handler.action == .resume {
						return (depth, candidate, true)
					}
					guard depth >= lowest, takes(handler, candidate, at: depth, .absent, record.constants, task) else {
						continue
					}
					var isRunning = false
					for run in warningSupport.running where Int(run.depth) == depth {
						let other = info.pointee.handlers[Int(run.index)]
						if Int(run.index) == candidate || (handler.group != 0 && other.group == handler.group) {
							isRunning = true
						}
					}
					if !isRunning {
						return (depth, candidate, false)
					}
				}
			}
			depth -= 1
		}
		return nil
	}

	// Calls the block of handler `index` of the frame at `depth` with a
	// warning. True when the block resumed the warning, false when it
	// ended without taking it. When it took the warning this throws: the
	// loop that made the native call cuts the stack back to the handler's
	// frame (`findHandler`).
	mutating func offerWarning(
		_ message: String,
		_ task: UnsafeMutablePointer<VMTask>,
		toHandler index: Int,
		ofFrame depth: Int
	) throws(Raise) -> Bool {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let text = heap.makeStr(message)
		heap.protect(text)
		let owner = task.pointee.frames[depth]
		let handler = heap.codePayload(heap.codeObject(of: owner.callee)).pointee.handlers[index]
		// The register of the frame keeps the block.
		let block = task.pointee.registers[Int(owner.base) + Int(handler.block)]
		let caller = heap.permanentRoot(warningSupport.caller)
		warningSupport.running.append((depth: Int32(depth), index: Int32(index)))
		defer { warningSupport.running.removeLast() }
		let outcome = try call(caller, [block, text])
		if outcome.isInt {
			return outcome.intValue == 0
		}
		// Taken: what the call returned is the exception. The frames the
		// warning ends are those of the loop that made the native call,
		// which finds out by the throw.
		heap.protect(outcome)
		_ = raiseControl(.warn, message: message, payload: .absent)
		heap.setPermanentRoot(core.pendingException, to: outcome)
		warningSupport.takenDepth = depth
		warningSupport.takenIndex = index
		throw Raise()
	}

	// The frame at `depth` goes on at instruction `target` of its code
	// without having run there: it was cut back. The ranges with a mark
	// that the target lies outside of have been left, and their registers
	// say so from now on. A register that holds something else by now is
	// not a mark any more and stays as it is.
	func dropWarningMarks(_ task: UnsafeMutablePointer<VMTask>, ofFrame depth: Int, goingOnAt target: UInt32) {
		let record = task.pointee.frames[depth]
		let info = heap.codePayload(heap.codeObject(of: record.callee))
		let mark = warningScopeMark
		var index = 0
		while index < Int(info.pointee.handlerCount) {
			let handler = info.pointee.handlers[index]
			index += 1
			guard handler.mark != HandlerInfo.noRegister, target < handler.start || target >= handler.end else {
				continue
			}
			let slot = task.pointee.registers + Int(record.base) + Int(handler.mark)
			if slot.pointee == mark {
				slot.pointee = nilValue
			}
		}
	}

	// MARK: The code a handler block is called through

	// The code that hands a warning to the block of one handler. Two
	// parameters: the block and the message, a `Str`. It calls the
	// routine `warn` in a range with two handlers: the block, and behind
	// it one that takes the warning the block declined. What it returns
	// tells what the block did: 0 when it resumed the warning, which is
	// what the call of `warn` returns then; 1 when it declined; the
	// exception when it took the warning.
	static func assembleWarningCaller(_ warn: NativeID) -> CodeBuilder {
		var builder = CodeBuilder(name: "!warning", parameterCount: 2)
		let window = builder.newRegisters(2)
		// Where the machine leaves the exception a block has taken; no
		// container, so the register gets the exception itself.
		let kept = window.advanced(by: 1)
		let start = builder.newLabel()
		let end = builder.newLabel()
		let taken = builder.newLabel()
		let declined = builder.newLabel()
		builder.bind(start)
		builder.emit(.move, window, builder.parameter(1))
		builder.emitCallNative(warn, window, argumentCount: 1)
		builder.bind(end)
		builder.emit(.ret, window)
		builder.bind(taken)
		builder.emit(.ret, kept)
		builder.bind(declined)
		builder.emitLoadInt(window, 1)
		builder.emit(.ret, window)
		builder.addBlockHandler(from: start, to: end, target: taken, categories: .warn, block: builder.parameter(0), storingInto: kept)
		builder.addLoopHandler(from: start, to: end, target: declined, categories: .warn)
		return builder
	}

	// Called once, when the runtime is created, after the routine `warn`
	// is registered.
	mutating func installWarningSupport() {
		let mark = heap.makeStr("warning scope")
		warningSupport.mark = heap.addPermanentRoot(mark)
		guard let warn = findRoutine("warn") else {
			fatalError("RakuKit: the routine 'warn' is not registered")
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let code: ObjRef
		do {
			code = try Runtime.assembleWarningCaller(warn).finish(&self)
		} catch {
			fatalError("RakuKit: the caller of warning handlers cannot be assembled: \(error)")
		}
		heap.protect(.object(code))
		let closure = makeClosure(of: code)
		warningSupport.caller = heap.addPermanentRoot(closure)
	}
}
