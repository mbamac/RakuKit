// The generator of random numbers of one interpreter: what `rand`, `pick`
// and `roll` draw from, and what `srand` seeds.

/// A generator of random numbers that can be seeded: the same seed gives
/// the same sequence, in every run and on every machine.
///
/// The state belongs to one runtime and to no snapshot. Until it is
/// seeded, by a program or at its first use, it is the same in every
/// runtime, so that two runtimes that have run the same code without
/// drawing a number are in the same state.
///
/// The sequence is that of xoshiro256\*\*; the state is spread from the
/// seed with splitmix64, which never leaves it all zero.
public struct RandomSource: BitwiseCopyable, Sendable {
	@usableFromInline var state0: UInt64 = 0
	@usableFromInline var state1: UInt64 = 0
	@usableFromInline var state2: UInt64 = 0
	@usableFromInline var state3: UInt64 = 0
	/// Whether a seed has been given, by ``seed(_:)`` or at the first
	/// draw.
	public private(set) var isSeeded = false

	/// Creates a generator without a seed: it takes one from the system
	/// at its first draw.
	public init() {}

	/// Starts the sequence of a seed over.
	public mutating func seed(_ seed: UInt64) {
		var spread = seed
		state0 = RandomSource.splitMix(&spread)
		state1 = RandomSource.splitMix(&spread)
		state2 = RandomSource.splitMix(&spread)
		state3 = RandomSource.splitMix(&spread)
		isSeeded = true
	}

	// One step of splitmix64.
	static func splitMix(_ state: inout UInt64) -> UInt64 {
		state &+= 0x9E37_79B9_7F4A_7C15
		var mixed = state
		mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
		mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
		return mixed ^ (mixed >> 31)
	}

	@inline(__always)
	static func rotated(_ word: UInt64, by count: UInt64) -> UInt64 {
		(word << count) | (word >> (64 - count))
	}

	/// The next 64 bits of the sequence.
	public mutating func next() -> UInt64 {
		if !isSeeded {
			var system = SystemRandomNumberGenerator()
			seed(system.next())
		}
		let result = RandomSource.rotated(state1 &* 5, by: 7) &* 9
		let shifted = state1 << 17
		state2 ^= state0
		state3 ^= state1
		state1 ^= state2
		state0 ^= state3
		state2 ^= shifted
		state3 = RandomSource.rotated(state3, by: 45)
		return result
	}
}

extension Runtime {
	/// Starts the sequence of random numbers of a seed over: what `srand`
	/// does. Everything that draws through the functions below repeats
	/// after the same seed.
	public mutating func seedRandom(_ seed: UInt64) {
		random.seed(seed)
	}

	/// 64 random bits.
	public mutating func randomBits() -> UInt64 {
		random.next()
	}

	/// A random `Num` from 0 up to, but not including, 1: one of the 2^53
	/// evenly spaced numbers of that range.
	public mutating func randomUnit() -> Double {
		Double(random.next() >> 11) * 0x1p-53
	}

	/// A random integer from 0 up to, but not including, a bound, every
	/// one as likely as any other.
	///
	/// - Parameter bound: Above zero.
	public mutating func randomBelow(_ bound: UInt64) -> UInt64 {
		precondition(bound > 0, "a random integer needs a range that is not empty")
		// The high half of a 128-bit product is in range; the draws whose
		// low half falls into the part of the range that would be hit
		// once too often are thrown away.
		var product = random.next().multipliedFullWidth(by: bound)
		if product.low < bound {
			let surplus = (0 &- bound) % bound
			while product.low < surplus {
				product = random.next().multipliedFullWidth(by: bound)
			}
		}
		return product.high
	}
}
