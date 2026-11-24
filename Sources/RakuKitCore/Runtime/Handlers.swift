// Handlers at work: how the machine finds who takes a failure, runs handler
// blocks, cuts frames back and runs the leave actions of what it gives up.
//
// **The search.** A loop that catches a `Raise` looks among its own frames,
// from the topmost down to the one it was entered for. A frame is protected
// by the handlers of its code whose range covers the position the frame is
// at and which name the category of what was thrown. Nothing is dropped
// while the search runs. When no frame of the loop has a handler, the loop
// gives up: its frames are dropped by whoever entered it, and the loop
// below looks among its own. A failure therefore crosses native code only
// by unwinding, and what has crossed it cannot be resumed.
//
// **What a handler does** is one of three things (`HandlerAction`):
//
// - `try` and the handlers of loops cut the stack back at once: the frames
//   above the handler's frame are dropped and that frame goes on at the
//   handler's target;
// - a handler block (`CATCH`, `CONTROL`) is called first, as a frame on
//   top of everything that is alive, with the exception as its argument. A
//   record of the task (`HandlerActivation`) says what the block is the
//   handler of. The block ends with the instruction `endHandler`: having
//   taken the exception, which cuts the stack back as above, or not, after
//   which the search goes on right below the handler. It can also end by
//   resuming the exception: its frame is dropped and the frame that threw
//   goes on, as if the instruction that threw had returned.
//
// While a handler block runs, the handlers of its block of the program are
// passed over: what the handler throws is not its own to catch. Handlers
// of other frames, further in or further out, take it as usual.
//
// **Leaving.** Whenever frames are dropped or cut back, the leave actions
// that cover the position of each frame run first, the innermost frame
// first (`dropFrames`, `runLeaveActions`). So a handler block runs before
// the leave actions of the scopes its exception ends, and those run before
// control arrives anywhere else. A leave action is called as a callback is:
// from here, to completion. What it throws does not stop the others; it is
// thrown once all of them have run, in place of what was ending the scope.
//
// **What nobody takes** depends on its category (`dispatchPending`): an
// exception goes on to the loop below and in the end to the host; a
// warning is written out and its thrower goes on; a `next`, `last` or
// `redo` becomes the exception `X::ControlFlow`, thrown where the control
// exception was.

// What the leave actions run in the course of one unwinding have thrown.
struct LeaveFailures {
	// The scoped root that keeps the first exception.
	var first: ScopedRoot
	var count = 0
	// One of the actions called `exit`.
	var exited = false

	var any: Bool { count > 0 || exited }
}

// A pending failure set aside while other code runs: a leave action, which
// may throw and catch on its own account.
struct SuspendedFailure {
	var fault: InternalFault?
	var throwDepth: Int
	var category: UInt32
	var resumable: Bool
	var searchedFloor: Int
	var resumeRecord: Int
	var exception: ScopedRoot
	var label: ScopedRoot
	var origin: ScopedRoot
}

extension Runtime {
	// MARK: The pending failure

	// What `findHandler` answers when the loop that asks has no frame left
	// to run: an address no instruction has.
	static var loopEnded: UnsafePointer<UInt64> {
		UnsafePointer<UInt64>(bitPattern: 8).unsafelyUnwrapped
	}

	// True while a `.resume` is on its way to the loop that runs the frame
	// to resume: the pending failure is then no exception, and no handler
	// takes it.
	var resuming: Bool {
		pendingFault?.typeName == CoreControlExceptions.resumeTypeName
	}

	// Sets the pending failure aside. The objects it holds are protected
	// in the scope the caller has open.
	mutating func suspendFailure() -> SuspendedFailure {
		let suspended = SuspendedFailure(
			fault: pendingFault,
			throwDepth: pendingThrowDepth,
			category: pendingCategory,
			resumable: pendingResumable,
			searchedFloor: pendingSearchedFloor,
			resumeRecord: resumeRecord,
			exception: heap.protect(heap.permanentRoot(core.pendingException)),
			label: heap.protect(heap.permanentRoot(core.pendingLabel)),
			origin: heap.protect(heap.permanentRoot(core.pendingOrigin))
		)
		clearPendingFailure()
		return suspended
	}

	// Makes a failure that was set aside the pending one again.
	mutating func restoreFailure(_ suspended: SuspendedFailure) {
		pendingFault = suspended.fault
		pendingThrowDepth = suspended.throwDepth
		pendingCategory = suspended.category
		pendingResumable = suspended.resumable
		pendingSearchedFloor = suspended.searchedFloor
		resumeRecord = suspended.resumeRecord
		heap.setPermanentRoot(core.pendingException, to: heap.scopedRoot(suspended.exception))
		heap.setPermanentRoot(core.pendingLabel, to: heap.scopedRoot(suspended.label))
		heap.setPermanentRoot(core.pendingOrigin, to: heap.scopedRoot(suspended.origin))
	}

	// What the first loop to see a failure writes down about the place it
	// was thrown at, while the frame that threw is still the topmost:
	// what that frame was running, and whether it can go on.
	//
	// A thrower can go on after a call of `die`, of `warn` or of the
	// method `throw`: the call then simply returns. Anything else that
	// fails, an operator or a call that could not be bound, has nothing to
	// return, and neither has a native function that failed somewhere
	// inside.
	mutating func noteThrowSite(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>) {
		pendingResumable = false
		guard task.pointee.frameCount > 0 else {
			return
		}
		let record = task.pointee.frames[task.pointee.frameCount - 1]
		heap.setPermanentRoot(core.pendingOrigin, to: .object(record.callee))
		let word = (pc - 1).pointee
		switch Instruction.opcode(word) {
		case .callNative:
			let native = UInt32(Instruction.c(word))
			pendingResumable = native == controlSupport.dieNative || native == controlSupport.dieAgainNative
				|| native == controlSupport.warnNative
		case .callMethod:
			let name = UInt32(truncatingIfNeeded: record.constants[Instruction.c(word)].rawPayload)
			pendingResumable = name == names.throwMethod.id
		default:
			break
		}
	}

	// MARK: The search

	// Looks for the handler of the pending failure among the frames of one
	// interpreter loop. `pc` is the loop's program counter, just past the
	// instruction that failed; `floor` is the frame the loop was entered
	// for.
	//
	// When a handler takes the failure, what it asks for is carried out
	// and the result is the instruction to continue at, in what is then
	// the topmost frame. That frame may be a new one, the frame of a
	// handler block. When nobody takes it, the result is nil; the frames
	// of the loop are as they were, and whoever entered the loop drops
	// them.
	//
	// A third outcome is ``loopEnded``: the frame the loop was entered for
	// has been ended by a `return` from further up, and the loop has
	// nothing to go on with. It is told by the result, so that the loop
	// reads no state of the runtime to find out.
	@inline(never)
	mutating func findHandler(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>, floor: Int) -> UnsafePointer<UInt64>? {
		if returnEndedLoop {
			// A control instruction ended the frame and threw to say so;
			// no failure is pending.
			returnEndedLoop = false
			return Runtime.loopEnded
		}
		if searchIsOver {
			// A control instruction has looked already.
			searchIsOver = false
			return nil
		}
		var pc = pc
		if let override = throwPCOverride {
			pc = override
			throwPCOverride = nil
		}
		abandonedPC = pc
		if resuming {
			return finishResume(task, pc, floor: floor)
		}
		let firstSight = pendingThrowDepth < 0
		noteFaultLocation(task, pc)
		// A `return` on its way to its routine is not an exception: it
		// ends at the frame of that routine, wherever that is, and no
		// handler in between takes it.
		if returning {
			do {
				let next = try finishPendingReturn(task, floor: floor, pc)
				if returnEndedLoop {
					returnEndedLoop = false
					return Runtime.loopEnded
				}
				return next
			} catch {
				// A leave action of the frames the return ended has
				// failed, and that failure is the pending one now.
				if searchIsOver {
					searchIsOver = false
					return nil
				}
				let position = throwPCOverride ?? pc
				throwPCOverride = nil
				return throwAnew(task, at: position, floor: floor)
			}
		}
		// An `exit` on its way out is not an exception: nothing takes it.
		guard pendingFault != nil, !exiting else {
			return nil
		}
		if firstSight {
			pendingSearchedFloor = -1
			noteThrowSite(task, pc)
		} else {
			if pendingSearchedFloor == floor {
				return nil
			}
			// The failure comes from a loop further in, whose frames are
			// gone: there is no thrower left to go on.
			pendingResumable = false
		}
		return dispatchPending(task, pc, floor: floor, from: task.pointee.frameCount - 1, 0)
	}

	// Starts the search for a failure that a slow path of the loop has
	// just made the pending one, thrown at `pc` in the topmost frame.
	mutating func throwAnew(_ task: UnsafeMutablePointer<VMTask>, at pc: UnsafePointer<UInt64>, floor: Int) -> UnsafePointer<UInt64>? {
		abandonedPC = pc
		guard pendingFault != nil, !exiting else {
			return nil
		}
		pendingThrowDepth = -1
		pendingSearchedFloor = -1
		noteFaultLocation(task, pc)
		noteThrowSite(task, pc)
		pendingResumable = false
		return dispatchPending(task, pc, floor: floor, from: task.pointee.frameCount - 1, 0)
	}

	// The loop has nobody for the pending failure.
	mutating func giveUp(_ pc: UnsafePointer<UInt64>, floor: Int) -> UnsafePointer<UInt64>? {
		pendingSearchedFloor = floor
		abandonedPC = pc
		return nil
	}

	// Finds who takes the pending failure among the frames of the loop,
	// starting with handler `index` of the frame at `depth`, and carries
	// out what that asks for. `pc` is the position of the topmost frame.
	// The result is as that of `findHandler`.
	mutating func dispatchPending(
		_ task: UnsafeMutablePointer<VMTask>,
		_ pc: UnsafePointer<UInt64>,
		floor: Int,
		from depth: Int,
		_ index: Int
	) -> UnsafePointer<UInt64>? {
		let category = pendingCategory
		let isLoopControl = category & CoreControlExceptions.loopCategories != 0
		var label = Value.absent
		var token = Value.absent
		if isLoopControl {
			label = heap.permanentRoot(core.pendingLabel)
		} else if category == ExceptionCategories.return.rawValue {
			// A `return` that handler blocks get to see ends at the frame
			// of its routine at the latest.
			let cell = heap.permanentRoot(core.pendingLabel)
			if cell.isObject {
				token = heap.field(cell.ref, 0)
			}
		}
		if let found = searchHandlers(task, pc, floor: floor, from: depth, index, category: category, label: label, stoppingAt: token) {
			return enterHandler(task, found.depth, found.index, pc, floor: floor)
		}
		if category == ExceptionCategories.warn.rawValue {
			return reportWarning(task, pc)
		}
		if category == ExceptionCategories.return.rawValue {
			return carryOnReturn(task, pc, floor: floor)
		}
		if isLoopControl {
			// A loop further out may still take it, below native code;
			// whether one does cannot be told from here, because the
			// frames down there do not say where they wait. When none of
			// them has a handler of the kind at all, the answer is known.
			if floor > 0 && loopHandlerBelow(task, floor: floor, category: category, label) {
				return giveUp(pc, floor: floor)
			}
			becomeControlFlowError(category, labelled: !label.isAbsent)
			return dispatchPending(task, pc, floor: floor, from: task.pointee.frameCount - 1, 0)
		}
		return giveUp(pc, floor: floor)
	}

	// The first handler that takes an exception of `category`, among the
	// frames from `startDepth` down to `floor`; in the frame at
	// `startDepth` the handlers before `startIndex` are passed over. `pc`
	// is the position of the topmost frame, from which the positions of
	// the frames below follow.
	//
	// `label` is the label a `next`, `last` or `redo` was thrown with,
	// absent otherwise. A `token` that is not absent ends the search at
	// the frame that holds it, after the handlers of that frame.
	func searchHandlers(
		_ task: UnsafeMutablePointer<VMTask>,
		_ pc: UnsafePointer<UInt64>,
		floor: Int,
		from startDepth: Int,
		_ startIndex: Int,
		category: UInt32,
		label: Value,
		stoppingAt token: Value
	) -> (depth: Int, index: Int)? {
		let frames = task.pointee.frames
		var depth = task.pointee.frameCount - 1
		// The position of a frame is the instruction before the one it
		// would continue with: the failing one, or the call it waits in.
		var position = pc
		while depth >= floor {
			if depth <= startDepth {
				let record = frames[depth]
				let info = heap.codePayload(heap.codeObject(of: record.callee))
				let count = Int(info.pointee.handlerCount)
				if count > 0 {
					let at = UInt32(truncatingIfNeeded: (position - UnsafePointer(info.pointee.entry.instructions)) - 1)
					var index = depth == startDepth ? startIndex : 0
					while index < count {
						let handler = info.pointee.handlers[index]
						if at >= handler.start && at < handler.end && handler.categories.rawValue & category != 0
							&& takes(handler, index, at: depth, label, record.constants, task)
						{
							return (depth, index)
						}
						index += 1
					}
				}
				if !token.isAbsent && frameHolds(token, task, at: depth) {
					return nil
				}
			}
			// The frame the loop was entered for has no return address;
			// the frames above it all have one.
			guard depth > floor, let returnPC = frames[depth].returnPC else {
				break
			}
			position = returnPC
			depth -= 1
		}
		return nil
	}

	// Whether a handler whose range and categories fit takes what was
	// thrown.
	func takes(
		_ handler: HandlerInfo,
		_ index: Int,
		at depth: Int,
		_ label: Value,
		_ constants: UnsafePointer<Value>,
		_ task: UnsafeMutablePointer<VMTask>
	) -> Bool {
		if handler.action == .invoke {
			// Not while its block, or another handler block of the same
			// block of the program, is running.
			var running = 0
			while running < task.pointee.activationCount {
				let record = task.pointee.activations[running]
				running += 1
				guard Int(record.ownerDepth) == depth, Int(record.blockDepth) < task.pointee.frameCount else {
					continue
				}
				if handler.group != 0 ? record.group == handler.group : Int(record.handlerIndex) == index {
					return false
				}
			}
			return true
		}
		// A loop takes what was thrown without a label, and what was
		// thrown with its own.
		if label.isAbsent {
			return true
		}
		return handler.label != HandlerInfo.noLabel && constants[Int(handler.label)] == label
	}

	// Whether a frame below the running loop has a handler that could take
	// a `next`, `last` or `redo`: any handler of the category, wherever
	// its range lies.
	func loopHandlerBelow(_ task: UnsafeMutablePointer<VMTask>, floor: Int, category: UInt32, _ label: Value) -> Bool {
		var depth = floor - 1
		while depth >= 0 {
			let record = task.pointee.frames[depth]
			let info = heap.codePayload(heap.codeObject(of: record.callee))
			var index = 0
			while index < Int(info.pointee.handlerCount) {
				let handler = info.pointee.handlers[index]
				index += 1
				guard handler.categories.rawValue & category != 0 else {
					continue
				}
				if handler.action == .invoke || label.isAbsent {
					return true
				}
				if handler.label != HandlerInfo.noLabel && record.constants[Int(handler.label)] == label {
					return true
				}
			}
			depth -= 1
		}
		return false
	}

	// MARK: What a handler does

	// Carries out handler `index` of the frame at `depth`, which takes the
	// pending failure.
	mutating func enterHandler(
		_ task: UnsafeMutablePointer<VMTask>,
		_ depth: Int,
		_ index: Int,
		_ pc: UnsafePointer<UInt64>,
		floor: Int
	) -> UnsafePointer<UInt64>? {
		let record = task.pointee.frames[depth]
		let info = heap.codePayload(heap.codeObject(of: record.callee))
		let handler = info.pointee.handlers[index]
		let instructions = UnsafePointer(info.pointee.entry.instructions)
		switch handler.action {
		case .invoke:
			return invokeHandler(task, depth, index, handler, pc, floor: floor)
		case .unwindAndStore:
			// The object is made while every frame is still a root.
			let exception = pendingExceptionObject()
			return cutBack(task, to: depth, handler, instructions, storing: exception, pc, floor: floor)
		case .unwindAndJump:
			return cutBack(task, to: depth, handler, instructions, storing: .absent, pc, floor: floor)
		}
	}

	// Drops every frame above the frame at `depth`, leaves the scopes of
	// that frame the handler's target lies outside of, and returns the
	// target. `exception` is stored into the handler's container when both
	// exist. The pending failure is over with that.
	mutating func cutBack(
		_ task: UnsafeMutablePointer<VMTask>,
		to depth: Int,
		_ handler: HandlerInfo,
		_ instructions: UnsafePointer<UInt64>,
		storing exception: Value,
		_ pc: UnsafePointer<UInt64>,
		floor: Int
	) -> UnsafePointer<UInt64>? {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(exception)
		var failures = LeaveFailures(first: heap.protect(.absent))
		// Where the frame is, read before the frame above it goes.
		var position: UnsafePointer<UInt64>? = pc
		if depth < task.pointee.frameCount - 1 {
			position = task.pointee.frames[depth + 1].returnPC
		}
		dropFrames(task, to: depth + 1, from: pc, &failures)
		if failures.any, let position {
			// A leave action of a frame that is gone has failed. Its
			// failure takes the place of what ended that frame, and it is
			// thrown where that frame was called from: in this frame, at
			// the place it has been waiting at, not at the handler's
			// target. The handlers that cover the call get to see it, this
			// one included; the scopes of this frame are left when one of
			// them takes it.
			task.pointee.top = Int(task.pointee.frames[depth].limit)
			clearPendingFailure()
			raiseLeaveFailures(failures)
			return throwAnew(task, at: position, floor: floor)
		}
		if let position {
			runLeaveActions(task, depth, at: position, keeping: Int(handler.target), &failures)
		}
		let record = task.pointee.frames[depth]
		task.pointee.top = Int(record.limit)
		if !exception.isAbsent && handler.register != HandlerInfo.noRegister {
			let slot = task.pointee.registers + Int(record.base) + Int(handler.register)
			// The exception goes into the variable as it is: what was
			// thrown is what the program finds there, whatever the
			// variable would accept in an assignment.
			if slot.pointee.isContainer {
				heap.setField(slot.pointee.ref, ScalarLayout.value, exception)
			} else {
				slot.pointee = exception
			}
		}
		clearPendingFailure()
		let target = instructions + Int(handler.target)
		if failures.any {
			// What a leave action threw is thrown where the scope ends.
			raiseLeaveFailures(failures)
			return throwAnew(task, at: target + 1, floor: floor)
		}
		return target
	}

	// Calls the block of a handler with the pending failure, on top of the
	// frames alive. Returns the first instruction of the block.
	mutating func invokeHandler(
		_ task: UnsafeMutablePointer<VMTask>,
		_ depth: Int,
		_ index: Int,
		_ handler: HandlerInfo,
		_ pc: UnsafePointer<UInt64>,
		floor: Int
	) -> UnsafePointer<UInt64>? {
		// The object is made while every frame is still a root; it stays
		// rooted as the pending failure until the record holds it.
		let exception = pendingExceptionObject()
		let frames = task.pointee.frames
		let registers = task.pointee.registers
		let top = task.pointee.frameCount - 1
		// The frame of the block lies above everything the running frame
		// uses, so that the thrower finds its registers as they were if it
		// goes on.
		let slot = Int(frames[top].limit)
		let owner = frames[depth]
		let block = heap.decont(registers[Int(owner.base) + Int(handler.block)])
		guard task.pointee.activationCount < task.pointee.activationCapacity, slot + 2 <= task.pointee.registerCapacity else {
			_ = stackExhausted()
			return failedHandler(task, pc, floor: floor)
		}
		let category = pendingCategory
		// Of the control exceptions only a warning goes on where it was
		// thrown.
		let resumable = pendingResumable
			&& (category == ExceptionCategories.catch.rawValue || category == ExceptionCategories.warn.rawValue)
		registers[slot] = block
		registers[slot + 1] = exception
		task.pointee.activations[task.pointee.activationCount] = HandlerActivation(
			exception: exception,
			payload: heap.permanentRoot(core.pendingLabel),
			resumePC: pc,
			ownerDepth: Int32(depth),
			handlerIndex: Int32(index),
			blockDepth: Int32(top + 1),
			category: category,
			group: handler.group,
			resumable: resumable ? 1 : 0
		)
		task.pointee.activationCount += 1
		// While its handler runs, the failure is on its way nowhere: the
		// record has it.
		clearPendingFailure()
		do {
			// The block returns to the instruction after the one that
			// threw. It never does return there by itself, but the
			// address gives the thrower the position of a frame that
			// waits in a call, which is what it is.
			return try enterFrame(task, block, base: slot + 1, argumentCount: 1, resultSlot: slot, returnPC: pc)
		} catch {
			task.pointee.activationCount -= 1
			return failedHandler(task, pc, floor: floor)
		}
	}

	// A handler block that could not be called. Why is the pending failure
	// now, and this loop does not look for a handler of it: it would find
	// the same one.
	mutating func failedHandler(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>, floor: Int) -> UnsafePointer<UInt64>? {
		noteFaultLocation(task, pc)
		pendingResumable = false
		return giveUp(pc, floor: floor)
	}

	// The frame the running loop was entered for: the nearest one, from
	// the top down, that has no address to return to.
	func loopFloor(_ task: UnsafeMutablePointer<VMTask>) -> Int {
		var floor = task.pointee.frameCount - 1
		while floor > 0 && task.pointee.frames[floor].returnPC != nil {
			floor -= 1
		}
		return floor
	}

	// Turns the answer of a search made by a control instruction into what
	// such an instruction gives the loop: the place to go on at, or a
	// throw that makes the loop give up, or end, without looking again.
	mutating func continuing(_ next: UnsafePointer<UInt64>?) throws(Raise) -> UnsafePointer<UInt64> {
		guard let next else {
			searchIsOver = true
			throw Raise()
		}
		if next == Runtime.loopEnded {
			returnEndedLoop = true
			throw Raise()
		}
		return next
	}

	// Makes the exception of a running handler block the pending failure
	// again, as it was when the block was called.
	mutating func rethrowActivation(_ record: HandlerActivation) {
		let exception = record.exception
		// Reading the message can run code of the program; the record
		// keeps the exception alive meanwhile.
		let message = exceptionMessage(of: exception)
		var fault = InternalFault(code: .exception, message: message, typeName: typeName(of: exception))
		let line = heap.field(exception.ref, ExceptionLayout.line)
		if line.isInt {
			fault.line = Int(line.intValue)
		}
		pendingFault = fault
		pendingThrowDepth = Int(record.blockDepth) - 1
		pendingCategory = record.category
		pendingResumable = record.resumable != 0
		pendingSearchedFloor = -1
		heap.setPermanentRoot(core.pendingException, to: exception)
		heap.setPermanentRoot(core.pendingLabel, to: record.payload)
		heap.setPermanentRoot(core.pendingOrigin, to: heap.field(exception.ref, ExceptionLayout.frame))
	}

	// The instruction `endHandler`: the handler block that is the topmost
	// frame is over. `pc` is the position of that frame.
	mutating func endHandler(
		_ task: UnsafeMutablePointer<VMTask>,
		handled: Bool,
		_ pc: UnsafePointer<UInt64>
	) throws(Raise) -> UnsafePointer<UInt64> {
		let top = task.pointee.frameCount - 1
		let count = task.pointee.activationCount
		guard count > 0, Int(task.pointee.activations[count - 1].blockDepth) == top else {
			throw fail(.invalidOperand, "A handler block ended where none is running")
		}
		let record = task.pointee.activations[count - 1]
		let floor = loopFloor(task)
		let ownerDepth = Int(record.ownerDepth)
		if handled {
			let owner = task.pointee.frames[ownerDepth]
			let info = heap.codePayload(heap.codeObject(of: owner.callee))
			let handler = info.pointee.handlers[Int(record.handlerIndex)]
			return try continuing(
				cutBack(task, to: ownerDepth, handler, UnsafePointer(info.pointee.entry.instructions), storing: record.exception, pc, floor: floor)
			)
		}
		// Not taken: the block's frame goes, and the search goes on with
		// the handler after this one. The thrower is the topmost frame
		// again, where it was. The exception is on its way once more
		// before the record that kept it goes with the frame.
		rethrowActivation(record)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var failures = LeaveFailures(first: heap.protect(.absent))
		dropFrames(task, to: top, from: pc, &failures)
		task.pointee.top = Int(task.pointee.frames[top - 1].limit)
		if failures.any {
			raiseLeaveFailures(failures)
			return try continuing(throwAnew(task, at: record.resumePC, floor: floor))
		}
		return try continuing(
			dispatchPending(task, record.resumePC, floor: floor, from: ownerDepth, Int(record.handlerIndex) + 1)
		)
	}

	// A `.resume` has reached a loop. When the frame to resume is one of
	// the loop's, every frame above it is dropped, the instruction that
	// threw gets its result, and the frame goes on after it. Otherwise the
	// request travels on.
	mutating func finishResume(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>, floor: Int) -> UnsafePointer<UInt64>? {
		let index = resumeRecord
		guard index >= 0, index < task.pointee.activationCount else {
			// The handler block has ended in the meantime.
			clearPendingFailure()
			_ = raise(.adHoc, "Too late to resume this exception")
			return throwAnew(task, at: pc, floor: floor)
		}
		let record = task.pointee.activations[index]
		let thrower = Int(record.blockDepth) - 1
		guard thrower >= floor else {
			return nil
		}
		clearPendingFailure()
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var failures = LeaveFailures(first: heap.protect(.absent))
		dropFrames(task, to: thrower + 1, from: pc, &failures)
		let frame = task.pointee.frames[thrower]
		task.pointee.top = Int(frame.limit)
		// What the call that threw returns now: `Nil` for `die` and
		// `.throw`, 0 for `warn`.
		let word = (record.resumePC - 1).pointee
		let result = record.category == ExceptionCategories.warn.rawValue ? Value.int(0) : nilValue
		task.pointee.registers[Int(frame.base) + Instruction.a(word)] = result
		if failures.any {
			raiseLeaveFailures(failures)
			return throwAnew(task, at: record.resumePC, floor: floor)
		}
		return record.resumePC
	}

	// MARK: What nobody takes

	// A warning no handler took: its message and the place it was given
	// at go to the standard error of the program, and the thrower goes on.
	mutating func reportWarning(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>) -> UnsafePointer<UInt64>? {
		var text = (pendingFault?.message ?? "") + "\n"
		if task.pointee.frameCount > 0 {
			text += traceLine(task, line: pendingFault?.line) + "\n"
		}
		write(text, to: .standardError)
		let resumable = pendingResumable
		clearPendingFailure()
		guard task.pointee.frameCount > 0 else {
			return pc
		}
		// The call of `warn` returns 0. A warning that came out of some
		// other native call ends that call, which then has no result.
		let word = (pc - 1).pointee
		let opcode = Instruction.opcode(word)
		if opcode == .callNative || opcode == .callMethod {
			let frame = task.pointee.frames[task.pointee.frameCount - 1]
			task.pointee.registers[Int(frame.base) + Instruction.a(word)] = resumable ? .int(0) : nilValue
		}
		return pc
	}

	// The line that says where the topmost frame is, as the last line of
	// a warning shows it.
	func traceLine(_ task: UnsafeMutablePointer<VMTask>, line: Int?) -> String {
		let code = heap.codeObject(of: task.pointee.frames[task.pointee.frameCount - 1].callee)
		let type = heap.codePayload(code).pointee.closureType
		let file = heap.sourceName(ofCode: code)
		var name = heap.name(ofCode: code)
		var kind = "block"
		if types.isSubtype(type, of: .method) {
			kind = "method"
		} else if types.isSubtype(type, of: .routine) {
			kind = "sub"
		} else if name == file {
			// The code of a whole source is named after it.
			name = "<unit>"
		}
		if let line {
			return "  in \(kind) \(name) at \(file) line \(line)"
		}
		return "  in \(kind) \(name) at \(file)"
	}

	// A `next`, `last` or `redo` that no loop takes is an error of the
	// program, thrown where the control exception was: the pending
	// failure becomes that exception, at the same place.
	mutating func becomeControlFlowError(_ category: UInt32, labelled: Bool) {
		let word = controlClass(ExceptionCategories(rawValue: category)).word
		let line = pendingFault?.line
		pendingFault = InternalFault(
			code: .exception,
			message: "\(labelled ? "labeled " : "")\(word) without loop construct",
			line: line,
			typeName: ExceptionName.controlFlow.name
		)
		pendingCategory = ExceptionCategories.catch.rawValue
		pendingResumable = false
		heap.setPermanentRoot(core.pendingException, to: .absent)
		heap.setPermanentRoot(core.pendingLabel, to: .absent)
	}

	// A `return` that handler blocks were shown and none took: it goes on
	// to its routine.
	mutating func carryOnReturn(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>, floor: Int) -> UnsafePointer<UInt64>? {
		let cell = heap.permanentRoot(core.pendingLabel)
		guard cell.isObject else {
			return giveUp(pc, floor: floor)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let token = heap.keep(heap.field(cell.ref, 0))
		let value = heap.keep(heap.field(cell.ref, 1))
		clearPendingFailure()
		do {
			guard let next = try performReturn(task, token: token, value: value, floor: floor, pc) else {
				return Runtime.loopEnded
			}
			return next
		} catch {
			if searchIsOver {
				searchIsOver = false
				return nil
			}
			if returning {
				// The routine is below native code: the return travels.
				abandonedPC = pc
				return nil
			}
			// The routine has returned already, or a leave action failed.
			let position = throwPCOverride ?? pc
			throwPCOverride = nil
			return throwAnew(task, at: position, floor: floor)
		}
	}

	// MARK: Dropping frames

	// Gives up the frames from the topmost down to the one at `count`,
	// which becomes the number of frames. The leave actions of each frame
	// run before the frame goes, and the records of handler blocks go with
	// the frames of their blocks. `pc` is the position of the topmost
	// frame; nil when it is not known, and then that frame's actions do
	// not run.
	//
	// This is the one way frames end without returning.
	mutating func dropFrames(
		_ task: UnsafeMutablePointer<VMTask>,
		to count: Int,
		from pc: UnsafePointer<UInt64>?,
		_ failures: inout LeaveFailures
	) {
		var position = pc
		var depth = task.pointee.frameCount - 1
		while depth >= count {
			if let position {
				runLeaveActions(task, depth, at: position, keeping: -1, &failures)
			}
			// The frame below waits in the call that made this one.
			position = task.pointee.frames[depth].returnPC
			task.pointee.frameCount = depth
			var live = task.pointee.activationCount
			while live > 0 && Int(task.pointee.activations[live - 1].blockDepth) >= depth {
				live -= 1
			}
			task.pointee.activationCount = live
			depth -= 1
		}
	}

	// Gives up the frames of a call that ended with a failure nothing in
	// them took: what `callCode` does on its way out. What a leave action
	// throws takes the place of that failure.
	@inline(never)
	mutating func abandonFrames(_ task: UnsafeMutablePointer<VMTask>, to count: Int) {
		guard task.pointee.frameCount > count else {
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var failures = LeaveFailures(first: heap.protect(.absent))
		dropFrames(task, to: count, from: abandonedPC, &failures)
		abandonedPC = nil
		if failures.any {
			raiseLeaveFailures(failures)
		}
	}

	// Runs the leave actions of the frame at `depth`, which is the topmost
	// one, that cover its position and do not cover the instruction
	// `target`; -1 for a frame that is left altogether.
	mutating func runLeaveActions(
		_ task: UnsafeMutablePointer<VMTask>,
		_ depth: Int,
		at position: UnsafePointer<UInt64>,
		keeping target: Int,
		_ failures: inout LeaveFailures
	) {
		let record = task.pointee.frames[depth]
		let info = heap.codePayload(heap.codeObject(of: record.callee))
		let count = Int(info.pointee.leaveCount)
		if count == 0 {
			return
		}
		let at = (position - UnsafePointer(info.pointee.entry.instructions)) - 1
		var index = 0
		while index < count {
			let entry = info.pointee.leaves[index]
			index += 1
			guard at >= Int(entry.start) && at < Int(entry.end) else {
				continue
			}
			if target >= Int(entry.start) && target < Int(entry.end) {
				continue
			}
			// The scope may be left before its closure exists.
			let callable = heap.decont(task.pointee.registers[Int(record.base) + Int(entry.register)])
			guard heap.isInvocable(callable) else {
				continue
			}
			runLeaveAction(task, callable.ref, above: Int(record.limit), &failures)
		}
	}

	// Calls one leave action, above the frame that is being left. Whatever
	// is pending is set aside for the call; what the action throws is
	// noted and does not get out.
	mutating func runLeaveAction(
		_ task: UnsafeMutablePointer<VMTask>,
		_ callable: ObjRef,
		above limit: Int,
		_ failures: inout LeaveFailures
	) {
		let scope = heap.openScope()
		let suspended = suspendFailure()
		let savedOverride = throwPCOverride
		let savedAbandoned = abandonedPC
		throwPCOverride = nil
		task.pointee.top = limit
		do {
			_ = try callCode(callable, UnsafePointer(task.pointee.registers), 0)
		} catch {
			if takeExit() {
				failures.exited = true
			} else if returning || resuming {
				// Neither has anywhere to go from a scope that is ending.
				clearPendingFailure()
			} else if let exception = takeException() {
				if failures.count == 0 {
					heap.setScopedRoot(failures.first, to: exception)
				}
				failures.count += 1
			}
		}
		task.pointee.top = limit
		throwPCOverride = savedOverride
		abandonedPC = savedAbandoned
		restoreFailure(suspended)
		heap.closeScope(scope)
	}

	// Makes what leave actions threw the pending failure: the exception of
	// the one that failed, or one exception that stands for several. An
	// `exit` among them goes before both.
	mutating func raiseLeaveFailures(_ failures: LeaveFailures) {
		if failures.exited {
			clearPendingFailure()
			pendingFault = InternalFault(code: .exception, message: "The program called exit", typeName: CoreProgram.exitTypeName)
			return
		}
		if failures.count == 1 {
			_ = raiseObject(heap.scopedRoot(failures.first), keepingOrigin: true, asControl: false)
		} else {
			_ = raise(.phaserExceptions, "Multiple exceptions were thrown by LEAVE/POST phasers")
		}
	}

	// The instruction `leaveTo`: leaves the scopes of the topmost frame
	// that cover `pc` and not `target`, and goes on at `target`.
	mutating func leaveScopes(
		_ task: UnsafeMutablePointer<VMTask>,
		_ pc: UnsafePointer<UInt64>,
		to target: UnsafePointer<UInt64>
	) throws(Raise) -> UnsafePointer<UInt64> {
		let top = task.pointee.frameCount - 1
		let record = task.pointee.frames[top]
		let code = heap.codeObject(of: record.callee)
		let instructions = UnsafePointer(heap.codePayload(code).pointee.entry.instructions)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var failures = LeaveFailures(first: heap.protect(.absent))
		runLeaveActions(task, top, at: pc, keeping: target - instructions, &failures)
		task.pointee.top = Int(record.limit)
		if failures.any {
			// Thrown where the scope ends, outside of it.
			raiseLeaveFailures(failures)
			throwPCOverride = target + 1
			throw Raise()
		}
		return target
	}
}
