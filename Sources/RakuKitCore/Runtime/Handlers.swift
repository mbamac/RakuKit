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
// **What a handler does** is one of four things (`HandlerAction`):
//
// - `try` and the handlers of loops and of `when` blocks cut the stack back
//   at once: the frames above the handler's frame are dropped and that
//   frame goes on at the handler's target;
// - the handler of `quietly` ends a warning where it is: nothing is
//   dropped, and the thrower goes on;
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
// control arrives anywhere else. What an action throws does not stop the
// others; it is thrown once all of them have run, in place of what was
// ending the scope, and when several threw, one exception names them all.
// An `exit` calls none of the closures on its way out.
//
// An action that is a list of localized variables (`LeaveInfo.Kind.restore`)
// is carried out where it is met, without a call (`settleLeaveAction`,
// `restoreLocalized`); so is the choice whether an action that depends on
// how its scope ended runs at all.
//
// An unwinding inside a loop does not run its actions from here. It is a
// record of the task (`Unwinding`) that says where it is going, and each
// action is a frame of the loop: `continueUnwinding` enters the next one
// and returns its first instruction, and the instruction `endLeave`, which
// ends the frame the action was called from, comes back for the one after.
// When none is left the record goes and the unwinding arrives
// (`finishUnwinding`). Nothing of it is on the native stack in between, so
// an action can do whatever code of a frame can.
//
// While an action runs, the frame it was called from bounds every search
// that starts above it: what nothing in the action takes ends the action
// and is noted in the record (`leaveActionFailed`), and a `return` or a
// `.resume` that aims below it ends the action and goes no further.
//
// Only the frames a loop leaves behind when it gives a failure up are
// dropped by `callCode` on its way out to native code
// (`abandonFrames`): their actions are called from here, to completion.
//
// **What nobody takes** depends on its category (`dispatchPending`): an
// exception goes on to the loop below and in the end to the host; a
// warning is written out and its thrower goes on; a `next`, `last` or
// `redo` becomes the exception `X::ControlFlow`, thrown where the control
// exception was.

// What the leave actions run in the course of one unwinding have thrown.
struct LeaveFailures {
	// The scoped root that keeps what was thrown: the exception of the one
	// action that threw, or the list of the exceptions of all that did.
	var first: ScopedRoot
	var count = 0
	// One of the actions called `exit`, or an `exit` is what gives the
	// frames up: no closure is called from then on.
	var exited = false
	// An exception is what gives the frames up.
	var byException = false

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
	// Whether a thrower can go on is for whoever threw to say
	// (`resumable`): `die`, `warn`, the method `throw`, the use of a
	// `Failure`. The call then simply returns. That holds only when the
	// throw came straight out of a call of a native function or of a
	// method, which has a register for its result and nothing left to do;
	// an operator that failed, or a call that could not be bound, has
	// nothing to return.
	mutating func noteThrowSite(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>) {
		let declared = throwerResumes
		throwerResumes = false
		pendingResumable = false
		guard task.pointee.frameCount > 0 else {
			return
		}
		let record = task.pointee.frames[task.pointee.frameCount - 1]
		heap.setPermanentRoot(core.pendingOrigin, to: .object(record.callee))
		switch Instruction.opcode((pc - 1).pointee) {
		case .callNative, .callMethod:
			pendingResumable = declared
		default:
			break
		}
	}

	// An assignment has just failed, in the topmost frame of `task`, at
	// the instruction in front of `pc`, because its target is no
	// container. When the target was read as an element out of a list or
	// a range, which the instruction names in its third operand
	// (`CodeBuilder.emitAssign`), that is what cannot be modified: the
	// pending failure becomes one that says so and carries the list or
	// the range as its `value`. An array, a hash, a `Seq` and a value that
	// is a list of itself leave the failure as it is: there the element
	// itself is what could not be assigned to.
	//
	// Looked at only once an assignment has failed, so an assignment
	// that works pays nothing for it.
	@inline(never)
	mutating func nameElementOwner(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>) {
		guard task.pointee.frameCount > 0, !exiting, !returning, pendingCategory == ExceptionCategories.catch.rawValue else {
			return
		}
		let word = (pc - 1).pointee
		guard Instruction.opcode(word) == .assign, Instruction.c(word) != 0 else {
			return
		}
		let frame = task.pointee.frames[task.pointee.frameCount - 1]
		let held = heap.decont(task.pointee.registers[Int(frame.base) + Instruction.c(word)])
		guard held.isObject, !heap.header(of: held.ref).isTypeObject,
			isRange(held) || (heap.isList(held) && !heap.isArray(held))
		else {
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let owner = heap.keep(held)
		// Showing the owner can run code, which must find nothing
		// pending; the failure is described anew below.
		clearPendingFailure()
		let message = "Cannot modify an immutable \(describeForMessage(owner))"
		clearPendingFailure()
		guard types.classInfo(defineExceptionType(.assignmentRO)) != nil else {
			// No class with attributes to fill in.
			_ = fail(.readOnlyAssignment, message)
			return
		}
		let made = heap.keep(makeException(.assignmentRO, message: message, fields: [(name: "value", value: owner)]))
		_ = raise(exception: made)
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
		if warningSupport.takenDepth >= 0 {
			// A handler block has taken a warning of native code, which
			// threw to end itself (`offerWarning`): the frame of the
			// handler goes on at the handler's target, as it does when
			// the block of a warning the routine gave ends.
			let depth = warningSupport.takenDepth
			let index = warningSupport.takenIndex
			warningSupport.takenDepth = -1
			if pendingCategory == ExceptionCategories.warn.rawValue && pendingThrowDepth < 0
				&& depth >= floor && depth < task.pointee.frameCount && depth > leaveBarrier(task, floor: floor)
			{
				abandonedPC = pc
				let exception = heap.permanentRoot(core.pendingException)
				return cutBack(task, to: depth, index, storing: exception, category: pendingCategory, pc, floor: floor)
			}
		}
		abandonedPC = pc
		if taking != .nothing {
			// A `take`: the task is suspended, when it can be; otherwise
			// what is pending is the failure that says why not.
			let kind = taking
			taking = .nothing
			if let suspended = suspendProducer(task, pc, floor: floor, kind) {
				return suspended
			}
			// No reader a passing `take` stopped is carried out again.
			forgetStoppedReaders()
			if !task.pointee.isProducer && !kind.isOwn {
				// No producer runs: the `take` is a control exception
				// for the handler blocks of the program, and an error
				// only when none of them takes it.
				let message = pendingFault?.message
				let value = heap.permanentRoot(core.pendingLabel)
				_ = raiseControl(.take, message: message, payload: value)
				// A handler block that resumes it lets the code go on
				// behind the `take`. One that came here through a
				// sequence of the library was thrown by the read of that
				// sequence, which has no value to go on with.
				throwerResumes = kind.isPlain
			}
		}
		if junctionIsPending {
			// The instruction was handed a junction where it takes one
			// value: it is carried out for each value of the junction,
			// and goes on with the junction of the results.
			junctionIsPending = false
			if let next = deliverAutothreaded(task, pc) {
				return next
			}
		}
		if pendingThrowDepth < 0 && pendingFault?.code == .methodNotFound {
			// A call of a method the invocant does not have: a class of
			// it may answer for the name, with an attribute or with
			// `FALLBACK`, and the loop goes on in the frame of that.
			if let next = answerMissingMethod(task, pc) {
				return next
			}
		}
		if failureIsPending {
			// What native code threw is to be a `Failure`: the result of
			// the instruction that made the call, which then goes on.
			failureIsPending = false
			if let next = deliverFailure(task, pc) {
				return next
			}
		}
		if resuming {
			return finishResume(task, pc, floor: floor)
		}
		if pendingThrowDepth < 0 && pendingFault?.code == .readOnlyAssignment {
			nameElementOwner(task, pc)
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
				if next == nil {
					// The routine is not among the frames this loop may
					// end: the return travels on, or ends the leave
					// action it was made in.
					return passOn(task, pc, floor: floor)
				}
				return next
			} catch {
				// A leave action of the frames the return ended has
				// failed, and nothing in the loop took that failure: it
				// is the pending one now.
				searchIsOver = false
				return nil
			}
		}
		// An `exit` on its way out is not an exception: nothing takes it.
		guard pendingFault != nil, !exiting else {
			return passOn(task, pc, floor: floor)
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
			nameBlockedSuspension(task, pc)
		}
		return dispatchPending(task, pc, floor: floor, from: task.pointee.frameCount - 1, 0)
	}

	// Starts the search for a failure that a slow path of the loop has
	// just made the pending one, thrown at `pc` in the topmost frame.
	mutating func throwAnew(_ task: UnsafeMutablePointer<VMTask>, at pc: UnsafePointer<UInt64>, floor: Int) -> UnsafePointer<UInt64>? {
		abandonedPC = pc
		guard pendingFault != nil, !exiting else {
			return passOn(task, pc, floor: floor)
		}
		pendingThrowDepth = -1
		pendingSearchedFloor = -1
		noteFaultLocation(task, pc)
		noteThrowSite(task, pc)
		pendingResumable = false
		return dispatchPending(task, pc, floor: floor, from: task.pointee.frameCount - 1, 0)
	}

	// The loop has nobody for the pending failure. When a leave action is
	// running in the loop, the action is as far as the failure gets.
	mutating func giveUp(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>, floor: Int) -> UnsafePointer<UInt64>? {
		let barrier = leaveBarrier(task, floor: floor)
		if barrier >= 0 {
			return leaveActionFailed(task, pc, barrier: barrier)
		}
		pendingSearchedFloor = floor
		abandonedPC = pc
		// The frames of this loop are about to go: what an error report
		// says of them is written down now, behind what the loops further
		// in wrote of theirs.
		if pendingFault != nil && pendingCategory == ExceptionCategories.catch.rawValue && task.pointee.frameCount > floor {
			let lines = traceLines(task, from: pc, floor: floor)
			pendingFault?.trace.append(contentsOf: lines)
		}
		return nil
	}

	// What is pending is not for this loop to deal with: an `exit`, a
	// `return` or a `.resume` on its way further down. It goes on to the
	// loop below, unless a leave action is running in this one, which it
	// ends instead.
	mutating func passOn(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>, floor: Int) -> UnsafePointer<UInt64>? {
		let barrier = leaveBarrier(task, floor: floor)
		if barrier >= 0 {
			return leaveActionFailed(task, pc, barrier: barrier)
		}
		abandonedPC = pc
		return nil
	}

	// The frame the innermost running leave action was called from, when
	// that action runs in the loop entered for the frame at `floor`; -1
	// when no action runs in this loop. Nothing thrown above that frame is
	// looked for a handler below it, and no frame at or below it ends
	// before the action has.
	func leaveBarrier(_ task: UnsafeMutablePointer<VMTask>, floor: Int) -> Int {
		let count = task.pointee.unwindingCount
		guard count > 0 else {
			return -1
		}
		let depth = Int(task.pointee.unwindings[count - 1].actionDepth)
		return depth >= floor ? depth : -1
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
		// What is thrown in a leave action is looked for a handler no
		// further down than the frame the action was called from.
		let barrier = leaveBarrier(task, floor: floor)
		let lowest = barrier >= 0 ? barrier : floor
		if let found = searchHandlers(task, pc, floor: lowest, from: depth, index, category: category, label: label, stoppingAt: token) {
			return enterHandler(task, found.depth, found.index, pc, floor: floor)
		}
		if category == ExceptionCategories.warn.rawValue {
			if let resumed = resumeRethrownWarning(task, pc, floor: floor) {
				return resumed
			}
			return resumeThrower(task, pc, reporting: true)
		}
		if category == ExceptionCategories.return.rawValue {
			return carryOnReturn(task, pc, floor: floor)
		}
		let needsHandler = CoreControlExceptions.whenCategories | CoreControlExceptions.blockCategories
		if isLoopControl || category & needsHandler != 0 {
			// A loop further out may still take it, below native code;
			// whether one does cannot be told from here, because the
			// frames down there do not say where they wait. When none of
			// them has a handler of the kind at all, the answer is known.
			// A `succeed` or a `proceed` looks for its `when` block the
			// same way, and a `take`, an `emit`, a `done` or a control
			// exception of the program for a handler block.
			if barrier < 0 && floor > 0 && loopHandlerBelow(task, floor: floor, category: category, label) {
				return giveUp(task, pc, floor: floor)
			}
			if isLoopControl && barrier >= 0 {
				// Thrown in a leave action: it ends the action, and is
				// thrown again where the scope that is being left ends,
				// for the loop around that scope
				// (`raiseCollectedFailures`).
				return giveUp(task, pc, floor: floor)
			}
			let destroyerDepth = types.storage.pointee.finalization.pointee.runningDepth
			if destroyerDepth >= 0 && floor >= destroyerDepth {
				// Thrown by a method that ends an object: the loop, the
				// producer or the handler block it is for can only be
				// that of the code the method interrupted, which it is no
				// part of. It ends in the method, as what it is.
				return giveUp(task, pc, floor: floor)
			}
			becomeControlFlowError(category, labelled: !label.isAbsent)
			return dispatchPending(task, pc, floor: floor, from: task.pointee.frameCount - 1, 0)
		}
		return giveUp(task, pc, floor: floor)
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
		switch handler.action {
		case .invoke:
			return invokeHandler(task, depth, index, handler, pc, floor: floor)
		case .unwindAndStore:
			// The object is made while every frame is still a root.
			let exception = pendingExceptionObject()
			return cutBack(task, to: depth, index, storing: exception, category: pendingCategory, pc, floor: floor)
		case .unwindAndJump:
			return cutBack(task, to: depth, index, storing: .absent, category: pendingCategory, pc, floor: floor)
		case .unwindAndDeliver:
			// The value travels where a label does. The unwinding keeps
			// it from here on.
			let payload = heap.permanentRoot(core.pendingLabel)
			return cutBack(
				task,
				to: depth,
				index,
				storing: payload.isAbsent ? nilValue : payload,
				category: pendingCategory,
				pc,
				floor: floor
			)
		case .resume:
			return resumeThrower(task, pc, reporting: false)
		}
	}

	// Drops every frame above the frame at `depth`, leaves the scopes of
	// that frame the target of its handler `index` lies outside of, and
	// goes on at the target. `exception` is stored into the handler's
	// container when both exist. The pending failure is over with that.
	// `category` is the category of what the handler takes.
	//
	// The container gets the exception before anything is left, so that
	// the leave actions of the scopes the exception ends find it there.
	//
	// The result is as that of `findHandler`: the target, or the first
	// instruction of a leave action that runs first, or what came of a
	// failure of such an action.
	mutating func cutBack(
		_ task: UnsafeMutablePointer<VMTask>,
		to depth: Int,
		_ index: Int,
		storing exception: Value,
		category: UInt32,
		_ pc: UnsafePointer<UInt64>,
		floor: Int
	) -> UnsafePointer<UInt64>? {
		let owner = task.pointee.frames[depth]
		let handler = heap.codePayload(heap.codeObject(of: owner.callee)).pointee.handlers[index]
		let record = beginUnwinding(task, .cutBack, to: depth + 1, from: pc, floor: floor)
		// The record keeps the exception from here on.
		record.pointee.carried = exception
		record.pointee.handlerIndex = Int32(index)
		record.pointee.leavesFinal = 1
		record.pointee.keeping = Int32(handler.target)
		record.pointee.byException = category == ExceptionCategories.catch.rawValue ? 1 : 0
		if !exception.isAbsent && handler.register != HandlerInfo.noRegister && handler.action != .unwindAndDeliver {
			let slot = task.pointee.registers[Int(owner.base) + Int(handler.register)]
			if slot.isContainer {
				heap.setField(slot.ref, ScalarLayout.value, exception)
			}
		}
		clearPendingFailure()
		return continueUnwinding(task)
	}

	// Where a `cutBack` arrives.
	mutating func finishCutBack(_ task: UnsafeMutablePointer<VMTask>, _ unwinding: Unwinding) -> UnsafePointer<UInt64>? {
		let depth = Int(unwinding.count) - 1
		let floor = Int(unwinding.floor)
		let record = task.pointee.frames[depth]
		let info = heap.codePayload(heap.codeObject(of: record.callee))
		let handler = info.pointee.handlers[Int(unwinding.handlerIndex)]
		task.pointee.top = Int(record.limit)
		if unwinding.failedDropping != 0, let position = unwinding.position {
			// A leave action of a frame that is gone has failed. Its
			// failure takes the place of what ended that frame, and it is
			// thrown where that frame was called from: in this frame, at
			// the place it has been waiting at, not at the handler's
			// target. The handlers that cover the call get to see it, this
			// one included; the scopes of this frame are left when one of
			// them takes it.
			raiseUnwindingFailures(unwinding)
			return throwAnew(task, at: position, floor: floor)
		}
		// The frame leaves ranges without running to their ends: what
		// native code reads to tell that a handler for warnings is in
		// force is put right.
		dropWarningMarks(task, ofFrame: depth, goingOnAt: handler.target)
		let exception = unwinding.carried
		if !exception.isAbsent && handler.register != HandlerInfo.noRegister {
			let slot = task.pointee.registers + Int(record.base) + Int(handler.register)
			// The exception goes into the variable as it is: what was
			// thrown is what the program finds there, whatever the
			// variable would accept in an assignment. A value that was
			// thrown along takes the place of what the register held.
			if slot.pointee.isContainer && handler.action != .unwindAndDeliver {
				heap.setField(slot.pointee.ref, ScalarLayout.value, exception)
			} else {
				slot.pointee = exception
			}
		}
		let instructions = UnsafePointer(info.pointee.entry.instructions)
		let target = instructions + Int(handler.target)
		if unwinding.failureCount > 0 || unwinding.exited != 0 {
			// What a leave action threw is thrown where the scope ends.
			raiseUnwindingFailures(unwinding)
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
		// Whoever threw it said whether it can go on where it was thrown:
		// `next`, `last`, `redo` and `return` as the routines throw them
		// cannot; a warning, a `take` and an object thrown by the method
		// `throw` can.
		let resumable = pendingResumable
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
			// 2: thrown again by `.rethrow`, which nothing resumes.
			resumable: resumable ? 1 : (pendingRethrown ? 2 : 0)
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
		return giveUp(task, pc, floor: floor)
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
		pendingResumable = record.resumable == 1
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
			return try continuing(cutBack(
				task,
				to: ownerDepth,
				Int(record.handlerIndex),
				storing: record.exception,
				category: record.category,
				pc,
				floor: floor
			))
		}
		// Not taken: the block's frame goes, and the search goes on with
		// the handler after this one. The record of the block goes with
		// the frame; the unwinding keeps a copy of it, and with it the
		// exception.
		let unwinding = beginUnwinding(task, .handlerDeclined, to: top, from: pc, floor: floor)
		unwinding.pointee.activation = record
		return try continuing(continueUnwinding(task))
	}

	// Where the unwinding of a handler block that did not take its
	// exception arrives: the thrower is the topmost frame again, where it
	// was, the exception is on its way once more, and the search goes on
	// with the handler after the one whose block has ended.
	mutating func finishDeclinedHandler(_ task: UnsafeMutablePointer<VMTask>, _ unwinding: Unwinding) -> UnsafePointer<UInt64>? {
		let record = unwinding.activation
		let floor = Int(unwinding.floor)
		task.pointee.top = Int(task.pointee.frames[task.pointee.frameCount - 1].limit)
		if unwinding.failureCount > 0 || unwinding.exited != 0 {
			raiseUnwindingFailures(unwinding)
			return throwAnew(task, at: record.resumePC, floor: floor)
		}
		// Nothing but these locals holds the exception any more.
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(record.exception)
		heap.protect(record.payload)
		rethrowActivation(record)
		return dispatchPending(task, record.resumePC, floor: floor, from: Int(record.ownerDepth), Int(record.handlerIndex) + 1)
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
		// A thrower below this loop is for the loop that runs it; one
		// below a leave action that is running cannot go on before the
		// action has ended, and the request ends the action.
		guard thrower >= floor, thrower > leaveBarrier(task, floor: floor) else {
			return passOn(task, pc, floor: floor)
		}
		clearPendingFailure()
		let unwinding = beginUnwinding(task, .resume, to: thrower + 1, from: pc, floor: floor)
		unwinding.pointee.activation = record
		return continueUnwinding(task)
	}

	// Where a resumption arrives: the thrower goes on after the
	// instruction that threw.
	mutating func finishResumption(_ task: UnsafeMutablePointer<VMTask>, _ unwinding: Unwinding) -> UnsafePointer<UInt64>? {
		let record = unwinding.activation
		let frame = task.pointee.frames[Int(unwinding.count) - 1]
		task.pointee.top = Int(frame.limit)
		// What the call that threw returns now: `Nil` for `die` and
		// `.throw`, 0 for `warn`.
		let word = (record.resumePC - 1).pointee
		let result = record.category == ExceptionCategories.warn.rawValue ? Value.int(0) : nilValue
		task.pointee.registers[Int(frame.base) + Instruction.a(word)] = result
		if unwinding.failureCount > 0 || unwinding.exited != 0 {
			raiseUnwindingFailures(unwinding)
			return throwAnew(task, at: record.resumePC, floor: Int(unwinding.floor))
		}
		return record.resumePC
	}

	// MARK: What nobody takes

	// A warning nobody took that is the exception of a handler block that
	// is running: the block threw it again. It is written out as every
	// warning nobody takes, and then the code that gave the warning goes
	// on, not the block, which ends like one that resumed its exception.
	// Nil when the pending warning is no such thing.
	mutating func resumeRethrownWarning(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>, floor: Int) -> UnsafePointer<UInt64>? {
		let exception = heap.permanentRoot(core.pendingException)
		guard isException(exception) else {
			return nil
		}
		var found = -1
		var index = task.pointee.activationCount - 1
		while index >= 0 {
			let record = task.pointee.activations[index]
			if record.exception == exception && Int(record.blockDepth) < task.pointee.frameCount {
				found = index
				break
			}
			index -= 1
		}
		guard found >= 0 else {
			return nil
		}
		let record = task.pointee.activations[found]
		guard record.resumable == 1, record.category == ExceptionCategories.warn.rawValue else {
			return nil
		}
		// The place the warning was given at, which the exception knows.
		var text = (pendingFault?.message ?? "") + "\n"
		let origin = heap.field(exception.ref, ExceptionLayout.frame)
		let line = heap.field(exception.ref, ExceptionLayout.line)
		if origin.isObject {
			text += traceLine(ofCode: heap.codeObject(of: origin.ref), line: line.isInt ? Int(line.intValue) : nil) + "\n"
		}
		write(text, to: .standardError)
		clearPendingFailure()
		pendingFault = InternalFault(code: .exception, message: "An exception is being resumed", typeName: CoreControlExceptions.resumeTypeName)
		resumeRecord = found
		return finishResume(task, pc, floor: floor)
	}

	// A warning no handler took, or one a handler silenced: the thrower
	// goes on. With `reporting` its message and the place it was given at
	// go to the standard error of the program first.
	mutating func resumeThrower(_ task: UnsafeMutablePointer<VMTask>, _ pc: UnsafePointer<UInt64>, reporting: Bool) -> UnsafePointer<UInt64>? {
		if reporting {
			var text = (pendingFault?.message ?? "") + "\n"
			if task.pointee.frameCount > 0 {
				text += traceLine(task, line: pendingFault?.line) + "\n"
			}
			write(text, to: .standardError)
		}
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
		traceLine(ofCode: heap.codeObject(of: task.pointee.frames[task.pointee.frameCount - 1].callee), line: line)
	}

	// The line an error report has for one frame: what kind of code ran,
	// its name, and where it was. A text compiled while the program ran
	// is named without the directory it was given for its errors.
	func traceLine(ofCode code: ObjRef, line: Int?) -> String {
		let parts = traceParts(ofCode: code)
		if let line {
			return "  in \(parts.kind) \(parts.name) at \(parts.file) line \(line)"
		}
		return "  in \(parts.kind) \(parts.name) at \(parts.file)"
	}

	// What an error report says of a code object: the kind of code it is
	// (`sub`, `method`, `block`), its name and the name of its source.
	func traceParts(ofCode code: ObjRef) -> (kind: String, name: String, file: String) {
		let type = heap.codePayload(code).pointee.closureType
		var file = heap.sourceName(ofCode: code)
		var name = heap.name(ofCode: code)
		let isUnit = name == file
		if let slash = file.lastIndex(of: "/"), file[file.index(after: slash)...].hasPrefix("EVAL_") {
			file = String(file[file.index(after: slash)...])
		}
		var kind = "block"
		if types.isSubtype(type, of: .submethod) {
			kind = "submethod"
		} else if types.isSubtype(type, of: .method) {
			kind = "method"
		} else if types.isSubtype(type, of: .routine) {
			kind = "sub"
		} else if isUnit {
			// The code of a whole source is named after it.
			name = "<unit>"
		}
		return (kind, name, file)
	}

	// Tells whether an error report leaves the frames of a code object
	// out: code the runtime made for itself, whose names start with `!`,
	// and routines declared `is hidden-from-backtrace`.
	func isHiddenFromTrace(_ code: ObjRef) -> Bool {
		heap.marks(ofCode: code).contains(.hiddenFromBacktrace) || heap.name(ofCode: code).hasPrefix("!")
	}

	// The lines of an error report for the frames of a task from the
	// topmost down to the one at `floor`. `pc` is the position of the
	// topmost frame; nil when it is not known, and then `topLine` is the
	// line that frame is at, if that is known. A frame entered from
	// native code ends what can be told of the frames below it.
	func traceLines(_ task: UnsafeMutablePointer<VMTask>, from pc: UnsafePointer<UInt64>?, topLine: Int? = nil, floor: Int) -> [String] {
		var lines: [String] = []
		var depth = task.pointee.frameCount - 1
		var position = pc
		var known = topLine
		while depth >= floor {
			let record = task.pointee.frames[depth]
			let code = heap.codeObject(of: record.callee)
			var line = known
			if let position {
				let start = UnsafePointer(heap.codePayload(code).pointee.entry.instructions)
				line = heap.line(ofInstruction: (position - start) - 1, in: code)
			}
			if !isHiddenFromTrace(code) && (line != nil || depth == task.pointee.frameCount - 1) {
				lines.append(traceLine(ofCode: code, line: line))
			}
			guard let returnPC = record.returnPC else {
				break
			}
			position = returnPC
			known = nil
			depth -= 1
		}
		return lines
	}

	// A `next`, `last` or `redo` that no loop takes, and a `succeed` or
	// `proceed` that no `when` block takes, is an error of the program,
	// thrown where the control exception was: the pending failure becomes
	// that exception, at the same place.
	//
	// So is a `take` outside of a `gather`, an `emit` or a `done` nothing
	// is there to receive, and a control exception of a class of the
	// program that no handler block takes.
	mutating func becomeControlFlowError(_ category: UInt32, labelled: Bool) {
		let word = controlClass(ExceptionCategories(rawValue: category)).word
		let line = pendingFault?.line
		var message: String
		// What was thrown, and what was missing around it.
		var illegal = word
		var enclosing = ""
		if category == ExceptionCategories.take.rawValue {
			// `take` and `take-rw` each name themselves.
			message = pendingFault?.message ?? ""
			if !message.hasSuffix("without gather") {
				message = "take without gather"
			}
			illegal = String(message.dropLast(" without gather".count))
			enclosing = "gather"
		} else if category == ExceptionCategories.emit.rawValue || category == ExceptionCategories.done.rawValue {
			enclosing = "supply or react"
			message = "\(word) without \(enclosing)"
		} else if category == ExceptionCategories.otherControl.rawValue
			|| (category & CoreControlExceptions.loopCategories != 0 && pendingResumable)
		{
			// An object of the program, or the object of a loop jump the
			// program made and threw itself, which is the only loop jump
			// that can be resumed: it names no word that was written
			// without its construct.
			illegal = "control exception"
			enclosing = "handler"
			message = "control exception without handler"
		} else {
			enclosing = category & CoreControlExceptions.whenCategories != 0 ? "when clause" : "loop construct"
			message = "\(labelled ? "labeled " : "")\(word) without \(enclosing)"
		}
		pendingFault = InternalFault(
			code: .exception,
			message: message,
			line: line,
			typeName: ExceptionName.controlFlow.name
		)
		if !illegal.isEmpty {
			pendingFault?.fields = [FaultField("illegal", .string(illegal)), FaultField("enclosing", .string(enclosing))]
		}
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
			return giveUp(task, pc, floor: floor)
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
				// The routine is below native code, and the return
				// travels; or below a leave action, which it ends.
				return passOn(task, pc, floor: floor)
			}
			// The routine has returned already.
			return throwAnew(task, at: pc, floor: floor)
		}
	}

	// MARK: Dropping the frames a loop gave up

	// Gives up the frames from the topmost down to the one at `count`,
	// which becomes the number of frames. The leave actions of each frame
	// run before the frame goes, and the records of handler blocks go with
	// the frames of their blocks. `pc` is the position of the topmost
	// frame; nil when it is not known, and then that frame's actions do
	// not run.
	//
	// This is how frames end without returning once their loop is over:
	// the actions are called from here, each to completion, by native code
	// on its way out. Inside a loop, frames go by `continueUnwinding`,
	// which follows the same rules.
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
		// An `exit` runs no closure of the scopes it ends; what they
		// localized is put back all the same.
		failures.exited = exiting
		failures.byException = pendingFault != nil && !exiting && !returning && !resuming
			&& pendingCategory == ExceptionCategories.catch.rawValue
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
			// A frame that goes this way has not returned.
			if settleLeaveAction(entry, task, record, returned: nil) {
				continue
			}
			let isPost = entry.flags & LeaveInfo.Flags.isPost.rawValue != 0
			if failures.exited || (isPost && failures.count > 0) {
				continue
			}
			// The scope may be left before its closure exists.
			let callable = heap.decont(task.pointee.registers[Int(record.base) + Int(entry.register)])
			guard heap.isInvocable(callable) else {
				continue
			}
			let scope = heap.openScope()
			var argument: UnsafePointer<Value>? = nil
			if entry.flags & LeaveInfo.Flags.passesOutcome.rawValue != 0 {
				// The value lies in a slot of its own while the action
				// runs: the register may be written to meanwhile.
				let outcome = leaveOutcome(entry, task, record, returned: nil)
				let held = heap.protect(outcome)
				argument = UnsafePointer(heap.scopedRootPointer(held))
			} else if entry.argument != LeaveInfo.noRegister {
				argument = UnsafePointer(task.pointee.registers) + (Int(record.base) + Int(entry.argument))
			}
			let before = failures.count
			runLeaveAction(task, callable.ref, passing: argument, above: Int(record.limit), &failures)
			heap.closeScope(scope)
			if isPost && failures.byException && failures.count > before {
				// A check that fails while an exception ends its scope
				// says nothing the exception has not said. It can only
				// have been the first to fail, see above.
				failures.count = before
				heap.setScopedRoot(failures.first, to: .absent)
			}
		}
	}

	// The value a scope ended with, for an action that is called with it
	// (`LeaveInfo.Flags.passesOutcome`): what the frame returns, when the
	// scope is the body of its code and the frame returns; otherwise what
	// the register of the outcome holds, and `Nil` without one.
	func leaveOutcome(
		_ entry: LeaveInfo,
		_ task: UnsafeMutablePointer<VMTask>,
		_ record: FrameRecord,
		returned: Value?
	) -> Value {
		var outcome = Value.absent
		if let returned, entry.flags & LeaveInfo.Flags.frameScope.rawValue != 0 {
			outcome = returned
		} else if entry.outcome != LeaveInfo.noRegister {
			outcome = task.pointee.registers[Int(record.base) + Int(entry.outcome)]
		}
		return outcome.isAbsent ? nilValue : outcome
	}

	// Does what a leave action asks for without a call, and tells whether
	// that is all of it: a list of localized variables is put back here,
	// and a closure that depends on how its scope ended is passed over
	// when the scope ended the other way. `record` is the frame that
	// leaves the range of the action; `returned` is the value that frame
	// returns, nil when it ends any other way or does not end.
	mutating func settleLeaveAction(
		_ entry: LeaveInfo,
		_ task: UnsafeMutablePointer<VMTask>,
		_ record: FrameRecord,
		returned: Value?
	) -> Bool {
		let conditions = LeaveInfo.Flags.onFailure.rawValue | LeaveInfo.Flags.onSuccess.rawValue
		let isRestore = entry.kind == LeaveInfo.Kind.restore.rawValue
		if !isRestore && entry.flags & conditions == 0 {
			return false
		}
		// How the scope ended. The body of a code object whose frame
		// returns has succeeded when the value returned is defined. Any
		// other scope, and such a body left any other way, has succeeded
		// when the code ran off its end and left a defined value in the
		// register of its outcome, which holds nothing defined before.
		var succeeded = false
		var outcome = Value.absent
		if let returned, entry.flags & LeaveInfo.Flags.frameScope.rawValue != 0 {
			outcome = returned
		} else if entry.outcome != LeaveInfo.noRegister {
			outcome = task.pointee.registers[Int(record.base) + Int(entry.outcome)]
		}
		if !outcome.isAbsent {
			succeeded = scopeSucceeded(with: outcome)
			if !isRestore && !succeeded {
				// A closure that asks how its scope ended has looked at
				// the value: a `Failure` among the answers counts as
				// looked at, and does not throw when nobody reads it.
				let content = heap.decont(outcome)
				if isFailure(content) {
					markHandled(content)
				}
			}
		}
		if isRestore {
			restoreLocalized(task.pointee.registers[Int(record.base) + Int(entry.register)], succeeded: succeeded)
			return true
		}
		let wanted = succeeded ? LeaveInfo.Flags.onSuccess.rawValue : LeaveInfo.Flags.onFailure.rawValue
		return entry.flags & wanted == 0
	}

	// Calls one leave action, above the frame that is being left. Whatever
	// is pending is set aside for the call; what the action throws is
	// noted and does not get out. `argument` is where the one argument of
	// the action lies, a register of the frame that is being left; nil
	// for an action that takes none.
	mutating func runLeaveAction(
		_ task: UnsafeMutablePointer<VMTask>,
		_ callable: ObjRef,
		passing argument: UnsafePointer<Value>?,
		above limit: Int,
		_ failures: inout LeaveFailures
	) {
		let scope = heap.openScope()
		let suspended = suspendFailure()
		let savedAbandoned = abandonedPC
		task.pointee.top = limit
		// The frames may be ending because the native stack ran short,
		// and this call stands about where that was found out. The action
		// gets part of what is kept back there, so that cleaning up runs;
		// it is limited in its turn, lower down.
		let lends = nativeStack.lend()
		do {
			if let argument {
				_ = try callCode(callable, argument, 1)
			} else {
				_ = try callCode(callable, UnsafePointer(task.pointee.registers), 0)
			}
		} catch {
			if takeExit() {
				failures.exited = true
			} else if returning || resuming {
				// Neither has anywhere to go from a scope that is ending.
				clearPendingFailure()
			} else if let exception = takeException() {
				let held = collectFailure(exception, into: heap.scopedRoot(failures.first), count: failures.count)
				heap.setScopedRoot(failures.first, to: held)
				failures.count += 1
			}
		}
		if lends {
			nativeStack.endLending()
		}
		task.pointee.top = limit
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
		raiseCollectedFailures(heap.scopedRoot(failures.first), count: failures.count)
	}

	// What leave actions have thrown so far, with one more exception:
	// `held` is what `count` actions threw before, the exception of one or
	// the list of those of several. Neither value has to be rooted; the
	// result is not, and whoever keeps the failures stores it at once.
	mutating func collectFailure(_ exception: Value, into held: Value, count: Int) -> Value {
		if count == 0 {
			return exception
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(held)
		heap.protect(exception)
		if count == 1 {
			return makeList([held, exception])
		}
		listPush(held, exception)
		return held
	}

	// Makes what leave actions threw the pending failure: the exception
	// of the one that failed, or one exception that names all of them, in
	// the order they were thrown. `failures` is as `collectFailure` left
	// it and does not have to be rooted.
	mutating func raiseCollectedFailures(_ failures: Value, count: Int) {
		if count == 1 {
			// A `next`, `last` or `redo` an action ended with is what it
			// was: the loop around the scope takes it.
			var asControl = false
			if let control = controlCategory(of: heap.decont(failures)) {
				asControl = control.rawValue & CoreControlExceptions.loopCategories != 0
			}
			_ = raiseObject(failures, keepingOrigin: true, asControl: asControl)
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(failures)
		let exception = heap.keep(makeException(
			.phaserExceptions,
			message: "Multiple exceptions were thrown by LEAVE/POST phasers",
			fields: [(name: "exceptions", value: failures)]
		))
		// A class that keeps them in an array attribute gets them there.
		let type = heap.typeID(of: exception)
		for member in types.mro(of: type) {
			guard let index = types.attributeIndex(named: "exceptions", sigil: .array, in: member) else {
				continue
			}
			do {
				let target = try attribute(of: exception, declaredBy: member, index: index)
				try assign(failures, to: target)
			} catch {
				clearPendingFailure()
			}
			break
		}
		_ = raiseObject(exception, keepingOrigin: false, asControl: false)
	}

	// The instruction `leaveTo`: leaves the scopes of the topmost frame
	// that cover `pc` and not `target`, and goes on at `target`, or first
	// in a leave action of those scopes.
	mutating func leaveScopes(
		_ task: UnsafeMutablePointer<VMTask>,
		_ pc: UnsafePointer<UInt64>,
		to target: UnsafePointer<UInt64>
	) throws(Raise) -> UnsafePointer<UInt64> {
		let top = task.pointee.frameCount - 1
		let record = task.pointee.frames[top]
		let code = heap.codeObject(of: record.callee)
		let instructions = UnsafePointer(heap.codePayload(code).pointee.entry.instructions)
		let unwinding = beginUnwinding(task, .leaveScopes, to: top + 1, from: pc, floor: loopFloor(task))
		unwinding.pointee.leavesFinal = 1
		unwinding.pointee.keeping = Int32(target - instructions)
		unwinding.pointee.target = target
		return try continuing(continueUnwinding(task))
	}

	// Where a jump out of scopes arrives.
	mutating func finishLeavingScopes(_ task: UnsafeMutablePointer<VMTask>, _ unwinding: Unwinding) -> UnsafePointer<UInt64>? {
		task.pointee.top = Int(task.pointee.frames[task.pointee.frameCount - 1].limit)
		guard let target = unwinding.target else {
			return nil
		}
		if unwinding.failureCount > 0 || unwinding.exited != 0 {
			// Thrown where the scope ends, outside of it.
			raiseUnwindingFailures(unwinding)
			return throwAnew(task, at: target + 1, floor: Int(unwinding.floor))
		}
		return target
	}

	// MARK: Unwinding in a loop

	// Starts an unwinding of the frames of the running loop: every frame
	// from the topmost down to the one at `count` is to go, each after its
	// leave actions. `pc` is the position of the topmost frame. Returns the
	// record, for the caller to say what the unwinding arrives at beyond
	// its kind; `continueUnwinding` then carries it out.
	//
	// There is always room for the record: a leave action is entered only
	// while one more record fits, and records exist only while actions
	// run.
	mutating func beginUnwinding(
		_ task: UnsafeMutablePointer<VMTask>,
		_ kind: UnwindingKind,
		to count: Int,
		from pc: UnsafePointer<UInt64>?,
		floor: Int
	) -> UnsafeMutablePointer<Unwinding> {
		precondition(task.pointee.unwindingCount < task.pointee.unwindingCapacity, "RakuKit: more unwindings in progress than leave actions can have started")
		let record = task.pointee.unwindings + task.pointee.unwindingCount
		record.pointee = Unwinding(
			kind: kind,
			dropping: 1,
			leavesFinal: 0,
			failedDropping: 0,
			exited: 0,
			carriedExit: 0,
			byException: 0,
			actionIsPost: 0,
			failureCount: 0,
			count: Int32(count),
			nextAction: 0,
			actionDepth: -1,
			floor: Int32(floor),
			keeping: -1,
			handlerIndex: -1,
			position: pc,
			target: nil,
			firstFailure: .absent,
			carried: .absent,
			activation: HandlerActivation(
				exception: .absent,
				payload: .absent,
				resumePC: Runtime.loopEnded,
				ownerDepth: -1,
				handlerIndex: -1,
				blockDepth: -1,
				category: 0,
				group: 0,
				resumable: 0
			)
		)
		task.pointee.unwindingCount += 1
		return record
	}

	// Carries on the topmost unwinding of the task: gives up the frames
	// it has to, the topmost first, and leaves the scopes of the frame
	// that stays. When a leave action is due, its frame is entered and the
	// result is its first instruction; `endLeaveAction` comes back here
	// when the action has returned, `leaveActionFailed` when it ended any
	// other way. When no action is left, the record goes and the result
	// is what the unwinding arrives at.
	//
	// The result is as that of `findHandler`: where the loop goes on in
	// what is then the topmost frame, nil when the loop has to give a
	// failure up, or `loopEnded`.
	mutating func continueUnwinding(_ task: UnsafeMutablePointer<VMTask>) -> UnsafePointer<UInt64>? {
		while true {
			let record = task.pointee.unwindings + (task.pointee.unwindingCount - 1)
			while record.pointee.dropping != 0 {
				let depth = task.pointee.frameCount - 1
				if depth < Int(record.pointee.count) {
					record.pointee.dropping = 0
					record.pointee.nextAction = 0
					if record.pointee.failureCount > 0 || record.pointee.exited != 0 {
						record.pointee.failedDropping = 1
						record.pointee.leavesFinal = 0
					}
					break
				}
				// Without a position nothing says which scopes the frame
				// is in, and none of its actions run.
				if let position = record.pointee.position,
					let entry = enterNextLeaveAction(task, record, at: position, keeping: -1)
				{
					return entry
				}
				// The frame goes, and the records of handler blocks with
				// the frames of their blocks. The frame below waits in the
				// call that made this one.
				record.pointee.position = task.pointee.frames[depth].returnPC
				task.pointee.frameCount = depth
				var live = task.pointee.activationCount
				while live > 0 && Int(task.pointee.activations[live - 1].blockDepth) >= depth {
					live -= 1
				}
				task.pointee.activationCount = live
				record.pointee.nextAction = 0
			}
			if record.pointee.leavesFinal != 0, let position = record.pointee.position,
				let entry = enterNextLeaveAction(task, record, at: position, keeping: Int(record.pointee.keeping))
			{
				return entry
			}
			let finished = record.pointee
			task.pointee.unwindingCount -= 1
			switch finished.kind {
			case .cutBack:
				return finishCutBack(task, finished)
			case .handlerDeclined:
				return finishDeclinedHandler(task, finished)
			case .resume:
				return finishResumption(task, finished)
			case .frameReturn:
				return finishFrameReturn(task, finished)
			case .leaveScopes:
				return finishLeavingScopes(task, finished)
			case .actionEnded:
				// The unwinding the action belongs to is the topmost
				// again, and goes on.
				finishEndedAction(task, finished)
			}
		}
	}

	// Enters the next leave action of the topmost frame that covers the
	// frame's `position` and does not cover the instruction `target` (-1
	// for a frame that is left altogether), starting with the one the
	// record says is next. Returns the first instruction of the frame the
	// action is called from, or nil when the frame has no action left.
	//
	// That frame lies above everything the frame being left uses and
	// returns to `position`, so the frame below it reads as waiting in a
	// call. An action that cannot be called counts as one that failed.
	mutating func enterNextLeaveAction(
		_ task: UnsafeMutablePointer<VMTask>,
		_ unwinding: UnsafeMutablePointer<Unwinding>,
		at position: UnsafePointer<UInt64>,
		keeping target: Int
	) -> UnsafePointer<UInt64>? {
		let depth = task.pointee.frameCount - 1
		let record = task.pointee.frames[depth]
		let info = heap.codePayload(heap.codeObject(of: record.callee))
		let count = Int(info.pointee.leaveCount)
		if count == 0 {
			return nil
		}
		let at = (position - UnsafePointer(info.pointee.entry.instructions)) - 1
		let registers = task.pointee.registers
		// The value the frame returns, when this is the frame a return
		// ends: its caller's slot holds it while the actions run.
		var returned: Value? = nil
		if unwinding.pointee.kind == .frameReturn && depth == Int(unwinding.pointee.count) {
			returned = registers[Int(record.resultSlot)]
		}
		let skipsClosures = unwinding.pointee.exited != 0
			|| (unwinding.pointee.kind == .actionEnded && unwinding.pointee.carriedExit != 0)
		var index = Int(unwinding.pointee.nextAction)
		while index < count {
			let entry = info.pointee.leaves[index]
			index += 1
			guard at >= Int(entry.start) && at < Int(entry.end) else {
				continue
			}
			if target >= Int(entry.start) && target < Int(entry.end) {
				continue
			}
			if settleLeaveAction(entry, task, record, returned: returned) {
				continue
			}
			// An `exit` runs no closure of the scopes it ends, and a
			// check made after a scope is not made once something else
			// has failed.
			let isPost = entry.flags & LeaveInfo.Flags.isPost.rawValue != 0
			if skipsClosures || (isPost && unwinding.pointee.failureCount > 0) {
				continue
			}
			// The scope may be left before its closure exists.
			let callable = heap.decont(registers[Int(record.base) + Int(entry.register)])
			guard heap.isInvocable(callable) else {
				continue
			}
			unwinding.pointee.nextAction = Int32(index)
			unwinding.pointee.actionIsPost = isPost ? 1 : 0
			// The frames given up so far are out of reach from here on.
			let slot = Int(record.limit)
			task.pointee.top = slot
			let passesOutcome = entry.flags & LeaveInfo.Flags.passesOutcome.rawValue != 0
			let takesArgument = passesOutcome || entry.argument != LeaveInfo.noRegister
			guard task.pointee.unwindingCount < task.pointee.unwindingCapacity,
				slot + (takesArgument ? 3 : 2) <= task.pointee.registerCapacity
			else {
				_ = stackExhausted()
				noteLeaveActionOutcome(unwinding)
				continue
			}
			// The action stays rooted in the register of the frame that
			// is being left, and so does its argument.
			registers[slot] = .absent
			registers[slot + 1] = callable
			var caller = controlSupport.leaveCaller
			if takesArgument {
				registers[slot + 2] = passesOutcome
					? leaveOutcome(entry, task, record, returned: returned)
					: registers[Int(record.base) + Int(entry.argument)]
				caller = controlSupport.leaveCallerWithArgument
			}
			do {
				let first = try enterFrame(
					task,
					heap.permanentRoot(caller),
					base: slot + 1,
					argumentCount: takesArgument ? 2 : 1,
					resultSlot: slot,
					returnPC: position
				)
				unwinding.pointee.actionDepth = Int32(depth + 1)
				return first
			} catch {
				task.pointee.top = slot
				noteLeaveActionOutcome(unwinding)
			}
		}
		unwinding.pointee.nextAction = Int32(count)
		return nil
	}

	// A leave action ended by a `return`, which is pending. When the
	// unwinding is the return of a frame and the `return` is one of the
	// routine that frame is a call of, the routine returns what the
	// action said in place of what it was returning: the value replaces
	// the one that waits in the slot of the result. A `return` of a
	// routine whose frame lies further out replaces the return under way
	// with its own. One of a frame that is being given up has nowhere to
	// go.
	//
	// When the unwinding only leaves scopes of a frame (the end of a
	// block, of a turn of a loop, of the body of the routine) and the
	// `return` is one of the routine that frame is a call of, the scopes
	// are being left for good: the unwinding becomes the return of the
	// frame, which leaves every scope that is still open and then ends.
	mutating func adoptLeaveReturn(_ unwinding: UnsafeMutablePointer<Unwinding>) {
		let cell = heap.permanentRoot(core.pendingException)
		guard cell.isObject, Int(heap.header(of: cell.ref).fieldCount) == 2 else {
			return
		}
		var depth = Int(unwinding.pointee.count)
		if unwinding.pointee.kind == .leaveScopes {
			// Every frame stays while scopes are left: the frame is the
			// last of them.
			depth -= 1
		} else if unwinding.pointee.kind != .frameReturn {
			return
		}
		guard depth >= 0, depth < task.pointee.frameCount else {
			return
		}
		let token = heap.field(cell.ref, 0)
		let nearest = depth
		if !frameHolds(token, task, at: depth) {
			// A `return` of a routine further out, whose frame the loop
			// can end: it goes further than what is under way, so it takes
			// that over. A frame a leave action of another unwinding was
			// called above stays until that action has ended, and so does
			// one below the frame the loop was entered for.
			var lowest = Int(unwinding.pointee.floor)
			let index = unwinding - task.pointee.unwindings
			if index > 0 {
				lowest = max(lowest, Int(task.pointee.unwindings[index - 1].actionDepth) + 1)
			}
			depth -= 1
			while depth >= lowest && !frameHolds(token, task, at: depth) {
				depth -= 1
			}
			guard depth >= lowest else {
				return
			}
		}
		let record = task.pointee.frames[depth]
		task.pointee.registers[Int(record.resultSlot)] = heap.field(cell.ref, 1)
		if depth != nearest {
			// The frames between go as any frame a return gives up.
			unwinding.pointee.kind = .frameReturn
			unwinding.pointee.count = Int32(depth)
			unwinding.pointee.dropping = 1
			unwinding.pointee.leavesFinal = 0
			unwinding.pointee.keeping = -1
		} else if unwinding.pointee.kind == .leaveScopes {
			unwinding.pointee.kind = .frameReturn
			unwinding.pointee.count = Int32(depth)
			unwinding.pointee.dropping = 1
			unwinding.pointee.leavesFinal = 0
			unwinding.pointee.keeping = -1
		}
	}

	// Notes in an unwinding how one of its leave actions ended, when it
	// ended by what is pending, and forgets that: an `exit` is remembered
	// as one, an exception is counted and the first one kept, a `return`
	// of the routine that is returning replaces its result
	// (`adoptLeaveReturn`), and any other `return` and a `.resume`,
	// neither of which has anywhere to go from a scope that is ending, is
	// dropped.
	mutating func noteLeaveActionOutcome(_ unwinding: UnsafeMutablePointer<Unwinding>) {
		if takeExit() {
			unwinding.pointee.exited = 1
		} else if returning || resuming {
			if returning {
				adoptLeaveReturn(unwinding)
			}
			clearPendingFailure()
		} else if unwinding.pointee.actionIsPost != 0 && unwinding.pointee.byException != 0 {
			// A check that fails while an exception ends its scope says
			// nothing the exception has not said.
			clearPendingFailure()
		} else if let exception = takeException() {
			// The record is the topmost one, and a root of what it holds.
			let held = collectFailure(exception, into: unwinding.pointee.firstFailure, count: Int(unwinding.pointee.failureCount))
			unwinding.pointee.firstFailure = held
			unwinding.pointee.failureCount += 1
		}
		unwinding.pointee.actionIsPost = 0
	}

	// The instruction `endLeave`: the leave action called from the topmost
	// frame has returned. The frame goes, and the unwinding that called
	// the action goes on.
	mutating func endLeaveAction(_ task: UnsafeMutablePointer<VMTask>) throws(Raise) -> UnsafePointer<UInt64> {
		let top = task.pointee.frameCount - 1
		let count = task.pointee.unwindingCount
		guard top > 0, count > 0, Int(task.pointee.unwindings[count - 1].actionDepth) == top else {
			throw fail(.invalidOperand, "A leave action ended where none is running")
		}
		task.pointee.frameCount = top
		task.pointee.top = Int(task.pointee.frames[top - 1].limit)
		task.pointee.unwindings[count - 1].actionDepth = -1
		task.pointee.unwindings[count - 1].actionIsPost = 0
		return try continuing(continueUnwinding(task))
	}

	// A leave action has ended by what is pending, which nothing in it
	// took: a failure, an `exit`, or a `return` or `.resume` that aims
	// below it. `barrier` is the frame the action was called from, `pc`
	// the position of the topmost frame.
	//
	// The frames of the action go, each after its own leave actions, and
	// the frame it was called from with them; then the unwinding the
	// action belongs to goes on with its next action. What ended the
	// action waits in the record of that small unwinding meanwhile.
	mutating func leaveActionFailed(
		_ task: UnsafeMutablePointer<VMTask>,
		_ pc: UnsafePointer<UInt64>,
		barrier: Int
	) -> UnsafePointer<UInt64>? {
		var carried = Value.absent
		var carriedExit: UInt8 = 0
		if takeExit() {
			carriedExit = 1
		} else if returning || resuming {
			if returning && task.pointee.unwindingCount > 0 {
				// The unwinding the action belongs to is the topmost
				// record until the one made below.
				adoptLeaveReturn(task.pointee.unwindings + (task.pointee.unwindingCount - 1))
			}
			clearPendingFailure()
		} else if let exception = takeException() {
			carried = exception
		}
		// Nothing allocates between the exception being taken and the
		// record holding it.
		let record = beginUnwinding(task, .actionEnded, to: barrier, from: pc, floor: loopFloor(task))
		record.pointee.carried = carried
		record.pointee.carriedExit = carriedExit
		record.pointee.byException = carried.isAbsent ? 0 : 1
		return continueUnwinding(task)
	}

	// Where the unwinding of a leave action that failed arrives: the
	// unwinding the action belongs to, which is the topmost record again,
	// learns how its action ended. What the leave actions of the action's
	// own frames threw takes the place of what ended the action.
	mutating func finishEndedAction(_ task: UnsafeMutablePointer<VMTask>, _ unwinding: Unwinding) {
		let parent = task.pointee.unwindings + (task.pointee.unwindingCount - 1)
		parent.pointee.actionDepth = -1
		task.pointee.top = Int(task.pointee.frames[task.pointee.frameCount - 1].limit)
		let wasPost = parent.pointee.actionIsPost != 0
		parent.pointee.actionIsPost = 0
		var exception = unwinding.carried
		var exited = unwinding.carriedExit != 0
		if unwinding.exited != 0 {
			exited = true
		} else if unwinding.failureCount == 1 {
			exception = unwinding.firstFailure
		} else if unwinding.failureCount > 1 {
			// The record that held the exceptions is gone, and nothing
			// has allocated since; making the one that names them all
			// protects them first.
			raiseCollectedFailures(unwinding.firstFailure, count: Int(unwinding.failureCount))
			exception = takeException() ?? .absent
		}
		// Whichever exception it is, nothing has allocated since it was
		// last rooted or made.
		if exited {
			parent.pointee.exited = 1
		} else if !exception.isAbsent && !(wasPost && parent.pointee.byException != 0) {
			let held = collectFailure(exception, into: parent.pointee.firstFailure, count: Int(parent.pointee.failureCount))
			parent.pointee.firstFailure = held
			parent.pointee.failureCount += 1
		}
	}

	// Makes what the leave actions of an unwinding threw the pending
	// failure: the exception of the one that failed, or one exception
	// that stands for several. An `exit` among them goes before both.
	mutating func raiseUnwindingFailures(_ unwinding: Unwinding) {
		if unwinding.exited != 0 {
			clearPendingFailure()
			pendingFault = InternalFault(code: .exception, message: "The program called exit", typeName: CoreProgram.exitTypeName)
			return
		}
		// The record is gone and nothing has allocated since: what it held
		// is protected before anything is made.
		raiseCollectedFailures(unwinding.firstFailure, count: Int(unwinding.failureCount))
	}
}
