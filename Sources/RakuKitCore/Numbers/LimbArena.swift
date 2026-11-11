// Working memory for big-integer arithmetic.

/// A stack of limbs outside the object heap: the scratch space and the
/// result buffers of big-integer arithmetic.
///
/// The arithmetic kernels never allocate. Whoever calls them takes memory
/// from an arena first, and gives all of it back at once when the result
/// has been copied to where it lives. Because the memory is not on the
/// object heap, taking it can never start a collection, so pointers into
/// heap cells stay valid for the whole computation.
///
/// Memory handed out stays where it is until it is released: when a chunk
/// is used up the arena adds another one instead of moving what it has
/// given out.
public struct LimbArena: ~Copyable {
	struct Chunk: BitwiseCopyable {
		var base: UnsafeMutablePointer<UInt64>
		var capacity: Int
	}

	/// A position in the arena, to return to with ``release(_:)``.
	public struct Mark: BitwiseCopyable, Sendable {
		let chunk: Int
		let used: Int
	}

	// Every new chunk is at least twice as long as the longest one so far,
	// so the table cannot fill up before the address space does.
	static var maximumChunks: Int { 64 }

	// A chunk longer than this (1 MiB) is given back to the system once
	// nothing in the arena is in use; shorter ones are kept for the next
	// computation.
	static var retainedLimbs: Int { 1 << 17 }

	let chunks: UnsafeMutablePointer<Chunk>
	var chunkCount: Int
	// The chunk being filled and the limbs of it in use. Chunks above it
	// hold nothing.
	var current: Int
	var used: Int

	/// Creates an arena.
	///
	/// - Parameter initialLimbs: Length of the first chunk.
	public init(initialLimbs: Int = 1024) {
		let capacity = initialLimbs < 16 ? 16 : initialLimbs
		let table = UnsafeMutablePointer<Chunk>.allocate(capacity: LimbArena.maximumChunks)
		table.initialize(to: Chunk(base: UnsafeMutablePointer<UInt64>.allocate(capacity: capacity), capacity: capacity))
		chunks = table
		chunkCount = 1
		current = 0
		used = 0
	}

	deinit {
		var index = 0
		while index < chunkCount {
			chunks[index].base.deallocate()
			index += 1
		}
		chunks.deallocate()
	}

	/// Hands out `count` limbs. Their content is whatever an earlier
	/// computation left there; the pointer stays valid until a mark taken
	/// before this call is released.
	public mutating func take(_ count: Int) -> UnsafeMutablePointer<UInt64> {
		precondition(count >= 0, "negative limb count")
		if used + count <= chunks[current].capacity {
			let pointer = chunks[current].base + used
			used += count
			return pointer
		}
		return takeFromLaterChunk(count)
	}

	@inline(never)
	mutating func takeFromLaterChunk(_ count: Int) -> UnsafeMutablePointer<UInt64> {
		// A later chunk is left over from an earlier, larger computation;
		// the first one that is long enough serves.
		var index = current + 1
		while index < chunkCount && chunks[index].capacity < count {
			index += 1
		}
		if index == chunkCount {
			precondition(chunkCount < LimbArena.maximumChunks, "the limb arena ran out of chunks")
			let doubled = 2 * chunks[chunkCount - 1].capacity
			let capacity = count > doubled ? count : doubled
			(chunks + chunkCount).initialize(to: Chunk(base: UnsafeMutablePointer<UInt64>.allocate(capacity: capacity), capacity: capacity))
			chunkCount += 1
		}
		current = index
		used = count
		return chunks[index].base
	}

	/// The current position.
	public func mark() -> Mark {
		Mark(chunk: current, used: used)
	}

	/// Gives back everything taken since `mark`. Marks are released in the
	/// reverse order of taking.
	public mutating func release(_ mark: Mark) {
		current = mark.chunk
		used = mark.used
	}

	/// Like ``release(_:)``, and when the arena is empty afterwards also
	/// returns its very long chunks to the system. The outermost user of an
	/// arena ends with this, so that one huge number does not pin its
	/// working memory for the rest of the program.
	public mutating func releaseAndTrim(_ mark: Mark) {
		release(mark)
		if current != 0 || used != 0 {
			return
		}
		while chunkCount > 1 && chunks[chunkCount - 1].capacity > LimbArena.retainedLimbs {
			chunkCount -= 1
			chunks[chunkCount].base.deallocate()
		}
	}

	/// Number of limbs the arena currently holds, in use or not; for tests.
	public var capacity: Int {
		var total = 0
		var index = 0
		while index < chunkCount {
			total += chunks[index].capacity
			index += 1
		}
		return total
	}
}
