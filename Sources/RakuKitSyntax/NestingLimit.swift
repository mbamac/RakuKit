// How deep a program text may nest.
//
// The parser descends once for every construct that stands inside another,
// and so does everything that walks the tree afterwards. That depth is taken
// from the stack of the thread, and running off its end takes the whole
// process down. So whoever descends asks first how much of the stack is
// left, and reports text nested too deep while there is still room to
// report it. What is asked is the room, not a count of levels: one level
// takes many times more stack in an unoptimized build than in an optimized
// one, and threads differ in size.

/// The lowest address of the stack that reading and compiling a text may
/// go down to.
///
/// The address belongs to one thread: a limit is asked for on the thread
/// that does the work and is of no use on another. Whoever names it leaves
/// room below it for the code that runs between two questions and for
/// reporting the error.
public struct NestingLimit: Sendable {
	/// The address; zero when nothing limits the depth.
	@usableFromInline
	var lowestAddress: UInt

	/// The stack one level of a syntax tree is taken to cost whoever goes
	/// down the tree without asking on the way: the passes that cannot
	/// report an error, and the release of the tree itself. In an
	/// unoptimized build every value a `switch` takes out of a node has a
	/// place of its own in the frame, and a level of the largest passes
	/// takes up to 16 KiB; half as much again is kept for what they call.
	#if DEBUG
	@usableFromInline
	static let treeLevelCost: UInt = 24576
	#else
	@usableFromInline
	static let treeLevelCost: UInt = 4096
	#endif

	/// How many levels a pair of braces counts for. The generator goes
	/// down from block to block with frames of its own, and starts the
	/// passes that walk all that is left of the tree from down there: a
	/// level of blocks costs the sum of both.
	static let levelsOfBlock = 4

	/// How many levels a type inside a type counts for: a type such as
	/// `Array[Array[Int]]` is made from the inside out when its name is
	/// looked up, by calls that take far more of the stack than those
	/// that walk the tree.
	static let levelsOfType = 8

	/// What part of the stack that is left the parser itself may go down,
	/// as a divisor. For some constructs reading a level takes less of the
	/// stack than what is done with it afterwards; the rest is kept for
	/// that, whatever the construct is.
	#if DEBUG
	static let parserShareDivisor: UInt = 4
	#else
	static let parserShareDivisor: UInt = 2
	#endif

	/// How many signatures may stand one inside the other. What a routine
	/// is entered with keeps the values of every signature around the one
	/// it is at, so the memory for that grows with the square of the
	/// depth, on any stack.
	static let maximumSignatureDepth = 500

	/// No limit: the answer of an environment that knows nothing about
	/// the thread it runs on.
	public static let none = NestingLimit(lowestAddress: 0)

	/// Creates a limit.
	/// - Parameter lowestAddress: The lowest address to go down to; zero for no limit.
	public init(lowestAddress: UInt) {
		self.lowestAddress = lowestAddress
	}

	/// Whether the stack of the caller has gone down to the limit: nothing
	/// that takes more of it may be started.
	@inlinable @inline(__always)
	public func isReached() -> Bool {
		var marker: UInt8 = 0
		let address = withUnsafeMutablePointer(to: &marker) { UInt(bitPattern: $0) }
		return address < lowestAddress
	}

	/// Whether going down a number of levels from where the caller stands
	/// would pass the limit.
	///
	/// This is the question for a tree that was built without descending,
	/// as a long row of operators is: its height is known, and what one
	/// level costs those who walk it later is a fixed number.
	/// - Parameter levels: How many levels would be gone down.
	@inlinable @inline(__always)
	public func isReached(byLevels levels: Int) -> Bool {
		guard lowestAddress != 0, levels > 0 else {
			return false
		}
		var marker: UInt8 = 0
		let address = withUnsafeMutablePointer(to: &marker) { UInt(bitPattern: $0) }
		guard address > lowestAddress else {
			return true
		}
		return UInt(levels) > (address - lowestAddress) / NestingLimit.treeLevelCost
	}

	/// The limit of a parser that starts where the caller stands: higher
	/// up than this one, by what is kept for the work after it.
	func forParser() -> NestingLimit {
		var marker: UInt8 = 0
		let address = withUnsafeMutablePointer(to: &marker) { UInt(bitPattern: $0) }
		guard lowestAddress != 0, address > lowestAddress else {
			return self
		}
		return NestingLimit(lowestAddress: address - (address - lowestAddress) / NestingLimit.parserShareDivisor)
	}
}

/// The limit of a parser together with what its passes that cannot throw
/// found: one object, so that a function that only reads the parser, or
/// that has no parser at all, can still say that the stack ran out.
final class NestingWatch {
	/// The limit of everything that is done with the text.
	let limit: NestingLimit
	/// The limit of reading it.
	let readingLimit: NestingLimit

	/// Set once the limit was reached. It stays set: nothing goes on
	/// reading after that, and the next place that can report does.
	var isExhausted = false

	init(_ limit: NestingLimit) {
		self.limit = limit
		self.readingLimit = limit.forParser()
	}

	/// Whether the parser may not descend any further; notes it when so.
	@inline(__always)
	func refuses() -> Bool {
		if isExhausted {
			return true
		}
		if readingLimit.isReached() {
			isExhausted = true
			return true
		}
		return false
	}

	/// Whether a walk over a tree that has been read may not go on; notes
	/// it when so.
	@inline(__always)
	func refusesWalk() -> Bool {
		if isExhausted {
			return true
		}
		if limit.isReached() {
			isExhausted = true
			return true
		}
		return false
	}

	/// Whether a tree of the given height is more than may be walked from
	/// where the caller stands; notes it when so.
	@inline(__always)
	func refuses(levels: Int) -> Bool {
		if isExhausted {
			return true
		}
		if limit.isReached(byLevels: levels) {
			isExhausted = true
			return true
		}
		return false
	}
}
