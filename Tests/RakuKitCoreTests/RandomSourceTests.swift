// Tests of the random source of a runtime: the same seed gives the same
// sequence, every runtime has its own, the numbers stay in their ranges and
// no snapshot replaces the source.
//
// The sequence itself is not pinned: which numbers a seed gives is not part
// of the behaviour, only that it gives them again.

import RakuKitCore
import Testing

private let drawCount = 64

private func draw(_ runtime: inout Runtime, _ count: Int = drawCount) -> [UInt64] {
	var result: [UInt64] = []
	var index = 0
	while index < count {
		result.append(runtime.randomBits())
		index += 1
	}
	return result
}

@Suite("Random source")
struct RandomSourceTests {
	@Test("the same seed gives the same sequence, another seed another one", arguments: [UInt64(0), 1, 42, UInt64.max])
	func seeded(_ seed: UInt64) throws {
		var runtime = try makeVMRuntime(.plain)
		runtime.seedRandom(seed)
		let first = draw(&runtime)
		runtime.seedRandom(seed)
		let again = draw(&runtime)
		runtime.seedRandom(seed &+ 1)
		let other = draw(&runtime)
		#expect(first == again, "seed \(seed)")
		#expect(first != other, "seed \(seed)")
		#expect(Set(first).count == first.count, "seed \(seed)")
	}

	@Test("two runtimes have sources of their own")
	func independent() throws {
		var one = try makeVMRuntime(.plain)
		var two = try makeVMRuntime(.plain)
		one.seedRandom(7)
		two.seedRandom(7)
		let expected = draw(&one, 8)
		one.seedRandom(7)
		var interleaved: [UInt64] = []
		var index = 0
		while index < 8 {
			interleaved.append(one.randomBits())
			_ = two.randomBits()
			_ = two.randomBits()
			index += 1
		}
		#expect(interleaved == expected)
	}

	@Test("without a seed every runtime starts somewhere else")
	func unseeded() throws {
		var one = try makeVMRuntime(.plain)
		var two = try makeVMRuntime(.plain)
		let first = draw(&one, 8)
		let second = draw(&two, 8)
		#expect(first != second)
	}

	@Test("a number below a bound is below it", arguments: [1, 2, 3, 7, 10, 1000, 1 << 32, (1 << 63) + 1, UInt64.max] as [UInt64])
	func below(_ bound: UInt64) throws {
		var runtime = try makeVMRuntime(.plain)
		let seed: UInt64 = 1
		runtime.seedRandom(seed)
		var outside: [UInt64] = []
		var index = 0
		while index < 2000 {
			let value = runtime.randomBelow(bound)
			if value >= bound {
				outside.append(value)
			}
			index += 1
		}
		#expect(outside.isEmpty, "seed \(seed), bound \(bound): \(outside.prefix(3))")
	}

	@Test("every number below a small bound comes up")
	func coversSmallRange() throws {
		var runtime = try makeVMRuntime(.plain)
		let seed: UInt64 = 3
		runtime.seedRandom(seed)
		var seen = Set<UInt64>()
		var index = 0
		while index < 1000 {
			seen.insert(runtime.randomBelow(10))
			index += 1
		}
		#expect(seen == Set(0..<10), "seed \(seed)")
		let one = runtime.randomBelow(1)
		#expect(one == 0)
	}

	@Test("a unit number is at least zero and below one, and spreads over the range")
	func unit() throws {
		var runtime = try makeVMRuntime(.plain)
		let seed: UInt64 = 5
		runtime.seedRandom(seed)
		var lowest = 1.0
		var highest = 0.0
		var outside = 0
		var index = 0
		while index < 10_000 {
			let value = runtime.randomUnit()
			if !(value >= 0 && value < 1) {
				outside += 1
			}
			// 53 bits: a multiple of 2^-53.
			if value * 0x1.0p53 != (value * 0x1.0p53).rounded(.down) {
				outside += 1
			}
			lowest = min(lowest, value)
			highest = max(highest, value)
			index += 1
		}
		#expect(outside == 0, "seed \(seed)")
		#expect(lowest < 0.01, "seed \(seed)")
		#expect(highest > 0.99, "seed \(seed)")
	}

	@Test("a snapshot leaves the source of the runtime that takes it over alone", arguments: HeapMode.allCases)
	func snapshot(_ mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let baseline = source.captureBaseline()
		source.seedRandom(1)
		_ = source.randomBits()
		let snapshot = try source.captureSnapshot(baseline: baseline)

		var copy = try makeVMRuntime(mode)
		let copyBaseline = copy.captureBaseline()
		copy.seedRandom(2)
		let expected = draw(&copy, 8)
		copy.seedRandom(2)
		try copy.adopt(snapshot, baseline: copyBaseline)
		let after = draw(&copy, 8)
		#expect(after == expected)
	}
}
