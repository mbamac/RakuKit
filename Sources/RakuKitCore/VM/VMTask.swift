// A task: one thread of execution of the virtual machine, with its register
// segment and its stack of frame records.

import Darwin

/// Memory limits of a task.
public struct TaskConfiguration: Sendable, Equatable {
	/// Capacity of the register segment in values of 16 bytes. The range is
	/// reserved up front and its pages are committed when first touched, so
	/// the capacity costs address space only, and frames never move.
	public var registerCapacity: Int

	/// The largest number of frames alive at once. A call beyond it fails
	/// with `stackExhausted` instead of overrunning memory.
	public var frameCapacity: Int

	/// Number of calls and backward jumps between two safepoints. The count
	/// starts afresh every time the loop is entered from Swift.
	public var safepointInterval: Int

	/// Capacity of the backtracking stack of regexes, in entries of 16
	/// bytes. Reserved like the register segment: it costs address space
	/// only until it is used.
	public var backtrackCapacity: Int

	/// The largest number of handler blocks (`CATCH`, `CONTROL`) running
	/// at once, one inside the other. An exception thrown beyond it fails
	/// with `stackExhausted` instead of running its handler.
	public var handlerCapacity: Int

	/// The default limits: 64 million registers (1 GiB of address space),
	/// 4 million frames, a safepoint every 4096 calls and backward jumps,
	/// 16 million backtracking entries (256 MiB of address space), 4096
	/// nested handler blocks.
	public init() {
		registerCapacity = 1 << 26
		frameCapacity = 1 << 22
		safepointInterval = 4096
		backtrackCapacity = 1 << 24
		handlerCapacity = 4096
	}
}

// A handler block that is running: the `CATCH` or `CONTROL` of a block,
// called on top of the frames that were alive when the exception was
// thrown, none of which has been given up.
//
// The record is what the machine knows about the exception while the
// program decides what to do with it: where the search for a handler goes
// on when the block does not take the exception, where the frame of the
// handler's code continues when it does, and where the thrower continues
// when the exception is resumed.
struct HandlerActivation: BitwiseCopyable {
	// The exception the block was called with. A root.
	var exception: Value
	// What a control exception carries besides: the label of a `next`,
	// `last` or `redo`, the cell of a `return`. A root.
	var payload: Value
	// Where the frame that threw goes on when the exception is resumed:
	// the instruction after the one that threw. It is also the address the
	// frame of the block returns to, so that the position of the thrower
	// reads the same as that of any frame waiting in a call.
	var resumePC: UnsafePointer<UInt64>
	// The frame whose code has the handler, and the handler's place in the
	// table of that code.
	var ownerDepth: Int32
	var handlerIndex: Int32
	// The frame of the block. The frame right below it is the thrower.
	var blockDepth: Int32
	// `ExceptionCategories` of the exception.
	var category: UInt32
	// The group of the handler: the handlers of one block share it, and
	// none of them takes what is thrown while one of them runs.
	var group: UInt16
	// 1 when the thrower can go on after the instruction that threw.
	var resumable: UInt8
}

// What an unwinding in progress arrives at once the leave actions on its
// way have run.
enum UnwindingKind: UInt8, BitwiseCopyable {
	// A handler takes an exception: its frame goes on at its target.
	case cutBack
	// A handler block ended without taking its exception: the search for
	// a handler goes on below it.
	case handlerDeclined
	// An exception is resumed: its thrower goes on.
	case resume
	// A frame returns, from wherever the loop is.
	case frameReturn
	// A jump out of scopes of the running frame.
	case leaveScopes
	// A leave action ended by something nothing in it took: its frames
	// go, and the unwinding the action belongs to goes on.
	case actionEnded
}

// An unwinding in progress: frames are being given up, or scopes of the
// running frame are being left, and a leave action on the way may be
// running. The machine calls a leave action as a frame of the loop it is
// in and comes back to the record when that frame ends, so nothing of an
// unwinding lives on the native stack, and the action may suspend its
// task like any other code.
//
// The records of a task form a stack: a leave action can itself give up
// frames whose leave actions run. Every record below the topmost one is
// waiting for an action; the topmost one is waiting for an action too
// whenever code of the program runs.
struct Unwinding: BitwiseCopyable {
	var kind: UnwindingKind
	// 1 while frames are still being given up; 0 once only the scopes of
	// the frame that stays are left to leave.
	var dropping: UInt8
	// 1 when the frame that stays leaves the scopes that cover its
	// position and do not cover `keeping`.
	var leavesFinal: UInt8
	// 1 when a leave action of a frame that was given up failed: the
	// frame that stays then does not leave its scopes here.
	var failedDropping: UInt8
	// 1 when one of the actions called `exit`.
	var exited: UInt8
	// For `actionEnded`: 1 when the action ended by an `exit`.
	var carriedExit: UInt8
	// 1 when an exception is what gives the frames up or ends the scopes:
	// a check made after a scope then fails without consequence.
	var byException: UInt8
	// 1 while the action that runs is such a check (`LeaveInfo.Flags.isPost`).
	var actionIsPost: UInt8
	// How many actions threw.
	var failureCount: Int32
	// The number of frames that stay.
	var count: Int32
	// The next leave action of the topmost frame to look at.
	var nextAction: Int32
	// The frame an action of this unwinding runs above, which calls it;
	// -1 while none runs.
	var actionDepth: Int32
	// The frame the loop that unwinds was entered for.
	var floor: Int32
	// The instruction the frame that stays goes on at, as an index; -1
	// when it leaves every scope that covers its position.
	var keeping: Int32
	// For `cutBack`: the handler, as an index of the table of its code.
	var handlerIndex: Int32
	// The position of the topmost frame; nil when it is not known.
	var position: UnsafePointer<UInt64>?
	// For `leaveScopes`: where the frame goes on.
	var target: UnsafePointer<UInt64>?
	// What the actions threw: the exception of the one that did, or the
	// list of the exceptions of all that did, in the order they threw. A
	// root.
	var firstFailure: Value
	// For `cutBack`: the exception the handler stores. For `actionEnded`:
	// what the action threw. A root.
	var carried: Value
	// For `handlerDeclined` and `resume`: the record of the handler
	// block, which has gone with its frame. Its values are roots.
	var activation: HandlerActivation
}

// What the machine remembers about one frame. The registers of the frame
// are `registers[base ..< limit]` of its task.
//
// Nothing here says which handlers protect the frame: they are data of the
// code, found from the position the frame is at. That position is the
// `returnPC` of the frame above, or the program counter of the loop for the
// topmost frame.
struct FrameRecord: BitwiseCopyable {
	// What the frame was called as: a closure, or a bare code object. A
	// root; a closure keeps its code and its captured values alive.
	var callee: ObjRef
	var base: UInt32
	var limit: UInt32
	// The slot of the task's segment that receives the result.
	var resultSlot: UInt32
	// Where the caller continues; nil for a frame entered from Swift, whose
	// return leaves the loop.
	var returnPC: UnsafePointer<UInt64>?
	// The constant pool of the code, cached so that a return does not have
	// to find it again.
	var constants: UnsafePointer<Value>
}

/// The execution state of one task.
///
/// A task lives at a fixed address for its whole life: the collector reaches
/// it through the context pointer of its root source, and the loop keeps
/// pointers into its segments in local variables.
///
/// `top` is the end of the running frame. It is not the end of the
/// registers in use: the window of a called frame starts at the arguments
/// inside its caller's window, and a callee with a short frame ends below
/// the end of its caller's. The caller's registers above that point are
/// out of reach while the callee runs, and come back into reach, unchanged,
/// when it returns.
///
/// The invariant the collector relies on is therefore about every frame
/// alive, not about `top`: every value in `registers[0 ..< extent]`, where
/// `extent` is the largest `limit` of the frames alive (and at least
/// `top`), has been written since that slot last came into this range, and
/// the collector scans all of it. A call zeroes the registers of the new
/// frame that are not arguments before the frame counts as alive.
///
/// What a returned frame left in slots that belong to a frame still alive
/// stays a root until it is overwritten. The collector may therefore keep
/// an object alive a little longer than the program can reach it; it never
/// frees one too early.
///
/// The task owns its two reservations: it cannot be copied, and they are
/// released when it is destroyed. It still lives in a box of its own,
/// because its address has to stay fixed while the runtime, a value, moves.
struct VMTask: ~Copyable {
	var registers: UnsafeMutablePointer<Value>
	var registerCapacity: Int
	var registerByteCount: Int
	// The first slot above the running frame.
	var top: Int
	var frames: UnsafeMutablePointer<FrameRecord>
	var frameCapacity: Int
	var frameByteCount: Int
	var frameCount: Int
	var rootSource: RootSourceID
	// The backtracking stack of regexes: `backtrackCapacity` entries of 16
	// bytes each. The task only owns the memory. How much of it is in use
	// is known to the regex frames, each of which keeps its own top in a
	// register; that is why nothing has to be done here when frames are
	// dropped. The entries hold numbers only (positions, instruction
	// indices, counts), never a reference to a heap object, so the
	// collector does not look at them.
	var backtrack: UnsafeMutableRawPointer
	var backtrackCapacity: Int
	var backtrackByteCount: Int
	// The handler blocks that are running, the outermost first. A record
	// belongs to the frame of its block and goes when that frame does
	// (`dropFrames`).
	var activations: UnsafeMutablePointer<HandlerActivation>
	var activationCapacity: Int
	var activationCount: Int
	// The unwindings in progress, the outermost first. As many as handler
	// blocks may run at once.
	var unwindings: UnsafeMutablePointer<Unwinding>
	var unwindingCapacity: Int
	var unwindingCount: Int
	// Where the topmost frame goes on when the loop is entered again for
	// a task that was suspended; nil for a task that starts a frame.
	var resumePC: UnsafePointer<UInt64>? = nil
	// The value the task handed over when it was suspended, and whether
	// it was suspended at all the last time it ran: a task that ran to
	// its end was not.
	var yielded: Value = .absent
	var hasYielded = false
	// True for the task of a producer (`gather`): the only kind of task
	// a `take` can suspend.
	var isProducer = false
	// For the task of a producer, while it runs: the sequence is one the
	// library made around code of the program (`SeqFlags.passesTake`),
	// so a `take` of that code is not for it.
	var passesTake = false
	// Set together with `hasYielded` when the value the task stopped
	// with is not for the sequence of its producer: whoever asked that
	// sequence for a value throws the `take` again where it stands.
	var yieldPasses = false
	// For the task of a producer, while it runs: the task whose code
	// asked for the value and waits for it. What looks for something on
	// the stack of calls (the record a call goes on from) goes on there
	// when this task has it not. Nil while the task does not run.
	var consumer: UnsafeMutablePointer<VMTask>? = nil

	deinit {
		munmap(UnsafeMutableRawPointer(registers), registerByteCount)
		munmap(UnsafeMutableRawPointer(frames), frameByteCount)
		munmap(backtrack, backtrackByteCount)
		activations.deallocate()
		unwindings.deallocate()
	}

	// The size of one entry of the backtracking stack.
	static let backtrackEntryBytes = 16

	// Reserves the memory of a task, puts the task at a fixed address and
	// registers it with the collector. Returns nil when the system refuses
	// the address range.
	//
	// The task of the program is a root of the heap by itself. The task of
	// a producer is not (`isRootSource` false): what it holds is alive only
	// as long as the object that owns the producer is, and is reported by
	// whoever keeps the producers.
	static func create(_ configuration: TaskConfiguration, heap: inout Heap, isRootSource: Bool = true) -> UnsafeMutablePointer<VMTask>? {
		let pageBytes = Int(getpagesize())
		let registerSlots = max(configuration.registerCapacity, 256)
		let registerBytes = (registerSlots * MemoryLayout<Value>.stride + pageBytes - 1) / pageBytes * pageBytes
		let frameSlots = max(configuration.frameCapacity, 16)
		let frameBytes = (frameSlots * MemoryLayout<FrameRecord>.stride + pageBytes - 1) / pageBytes * pageBytes
		guard let registerRange = Heap.reserve(registerBytes) else {
			return nil
		}
		guard let frameRange = Heap.reserve(frameBytes) else {
			munmap(registerRange, registerBytes)
			return nil
		}
		let backtrackSlots = max(configuration.backtrackCapacity, 16)
		let backtrackBytes = (backtrackSlots * VMTask.backtrackEntryBytes + pageBytes - 1) / pageBytes * pageBytes
		guard let backtrackRange = Heap.reserve(backtrackBytes) else {
			munmap(registerRange, registerBytes)
			munmap(frameRange, frameBytes)
			return nil
		}
		let activationSlots = max(configuration.handlerCapacity, 4)
		let task = UnsafeMutablePointer<VMTask>.allocate(capacity: 1)
		task.initialize(to: VMTask(
			registers: registerRange.bindMemory(to: Value.self, capacity: registerSlots),
			registerCapacity: registerSlots,
			registerByteCount: registerBytes,
			top: 0,
			frames: frameRange.bindMemory(to: FrameRecord.self, capacity: frameSlots),
			frameCapacity: frameSlots,
			frameByteCount: frameBytes,
			frameCount: 0,
			rootSource: RootSourceID(raw: -1),
			backtrack: backtrackRange,
			backtrackCapacity: backtrackSlots,
			backtrackByteCount: backtrackBytes,
			activations: UnsafeMutablePointer<HandlerActivation>.allocate(capacity: activationSlots),
			activationCapacity: activationSlots,
			activationCount: 0,
			unwindings: UnsafeMutablePointer<Unwinding>.allocate(capacity: activationSlots),
			unwindingCapacity: activationSlots,
			unwindingCount: 0
		))
		if isRootSource {
			task.pointee.rootSource = heap.addRootSource(context: UnsafeMutableRawPointer(task), scan: VMTask.scanRoots)
		}
		return task
	}

	// Destroys a task, which releases its memory, and frees its box. The
	// root source is not removed here: the only caller tears the whole
	// runtime down, heap included, so the scanner is never called again.
	static func destroy(_ task: UnsafeMutablePointer<VMTask>) {
		task.deinitialize(count: 1)
		task.deallocate()
	}

	// The root scanner of a task: the registers of every frame alive, and
	// the callee of every frame.
	static func scanRoots(_ context: UnsafeMutableRawPointer?, _ heap: inout Heap) {
		guard let context else {
			return
		}
		let task = context.assumingMemoryBound(to: VMTask.self)
		// The registers in use end where the longest frame alive ends,
		// which can be beyond the frame that is running. Scanning only up
		// to `top` would let go of what a caller keeps above a shorter
		// callee: the object would be freed during the call, and the
		// register would name a freed cell once the caller is back.
		var extent = task.pointee.top
		var index = 0
		while index < task.pointee.frameCount {
			let record = task.pointee.frames[index]
			heap.markRoot(.object(record.callee))
			if Int(record.limit) > extent {
				extent = Int(record.limit)
			}
			index += 1
		}
		heap.markRoots(UnsafePointer(task.pointee.registers), count: extent)
		heap.markRoot(task.pointee.yielded)
		// The exception of a running handler block is also in the register
		// of the block's parameter; the record keeps it whatever the block
		// does with that register.
		index = 0
		while index < task.pointee.activationCount {
			heap.markRoot(task.pointee.activations[index].exception)
			heap.markRoot(task.pointee.activations[index].payload)
			index += 1
		}
		// What an unwinding carries to where it arrives, while its leave
		// actions run.
		index = 0
		while index < task.pointee.unwindingCount {
			let record = task.pointee.unwindings[index]
			heap.markRoot(record.firstFailure)
			heap.markRoot(record.carried)
			heap.markRoot(record.activation.exception)
			heap.markRoot(record.activation.payload)
			index += 1
		}
	}
}
