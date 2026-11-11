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

	/// The default limits: 64 million registers (1 GiB of address space),
	/// 4 million frames, a safepoint every 4096 calls and backward jumps.
	public init() {
		registerCapacity = 1 << 26
		frameCapacity = 1 << 22
		safepointInterval = 4096
	}
}

// What the machine remembers about one frame. The registers of the frame
// are `registers[base ..< limit]` of its task.
struct FrameRecord: BitwiseCopyable {
	// The code the frame runs; a root.
	var code: ObjRef
	var base: UInt32
	var limit: UInt32
	// The slot of the task's segment that receives the result.
	var resultSlot: UInt32
	// Where the caller continues; nil for a frame entered from Swift, whose
	// return leaves the loop.
	var returnPC: UnsafePointer<UInt64>?
	// The constant pool of `code`, cached so that a return does not have to
	// find it again.
	var constants: UnsafePointer<Value>
}

/// The execution state of one task.
///
/// A task lives at a fixed address for its whole life: the collector reaches
/// it through the context pointer of its root source, and the loop keeps
/// pointers into its segments in local variables.
///
/// The invariant the collector relies on: every value in
/// `registers[0 ..< top]` has been written since that slot last came below
/// `top`. A call zeroes the registers of the new frame that are not
/// arguments before it raises `top`.
///
/// What a returned frame left in slots that belong to its caller's window
/// stays a root until the caller overwrites it or calls again. The collector
/// may therefore keep an object alive a little longer than the program can
/// reach it; it never frees one too early.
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

	deinit {
		munmap(UnsafeMutableRawPointer(registers), registerByteCount)
		munmap(UnsafeMutableRawPointer(frames), frameByteCount)
	}

	// Reserves the memory of a task, puts the task at a fixed address and
	// registers it with the collector. Returns nil when the system refuses
	// the address range.
	static func create(_ configuration: TaskConfiguration, heap: inout Heap) -> UnsafeMutablePointer<VMTask>? {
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
			rootSource: RootSourceID(raw: -1)
		))
		task.pointee.rootSource = heap.addRootSource(context: UnsafeMutableRawPointer(task), scan: VMTask.scanRoots)
		return task
	}

	// Destroys a task, which releases its memory, and frees its box. The
	// root source is not removed here: the only caller tears the whole
	// runtime down, heap included, so the scanner is never called again.
	static func destroy(_ task: UnsafeMutablePointer<VMTask>) {
		task.deinitialize(count: 1)
		task.deallocate()
	}

	// The root scanner of a task: the registers below `top`, and the code
	// of every frame.
	static func scanRoots(_ context: UnsafeMutableRawPointer?, _ heap: inout Heap) {
		guard let context else {
			return
		}
		let task = context.assumingMemoryBound(to: VMTask.self)
		heap.markRoots(UnsafePointer(task.pointee.registers), count: task.pointee.top)
		var index = 0
		while index < task.pointee.frameCount {
			heap.markRoot(.object(task.pointee.frames[index].code))
			index += 1
		}
	}
}
