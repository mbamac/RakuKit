// Shared helpers of the core tests: heap configurations, a random number
// generator with an explicit seed and builders of small object graphs.

import Darwin
import RakuKitCore
import Testing

/// An arbitrary type number for objects that only the heap looks at; the heap
/// does not validate type identifiers.
let testNodeType = TypeID(raw: 77)

/// The two heap configurations tests that do not depend on the mode run with.
enum HeapMode: CaseIterable, Sendable, CustomTestStringConvertible {
	case plain
	case stress

	var testDescription: String {
		switch self {
		case .plain: return "plain"
		case .stress: return "stress"
		}
	}

	var isStress: Bool { self == .stress }

	var configuration: HeapConfiguration {
		switch self {
		case .plain: return plainConfiguration()
		case .stress: return stressConfiguration()
		}
	}
}

/// The default parameters with a small address reservation, so that tests
/// running in parallel do not reserve 64 GiB each, and an explicit stress
/// setting, so that the environment variable cannot change a test.
func plainConfiguration(reservedBytes: Int = 64 << 20) -> HeapConfiguration {
	var configuration = HeapConfiguration()
	configuration.reservedBytes = reservedBytes
	configuration.scopedRootCapacity = 1 << 14
	return configuration
}

/// The stress mode with the same small reservation.
func stressConfiguration(reservedBytes: Int = 64 << 20) -> HeapConfiguration {
	var configuration = plainConfiguration(reservedBytes: reservedBytes)
	configuration.enableStress()
	return configuration
}

/// The number of granules in one page of this machine.
var pageGranules: Int { Int(getpagesize()) / Heap.granuleBytes }

/// A small deterministic generator (SplitMix64), so that a failing random
/// test can be repeated from its seed.
struct SplitMix64: RandomNumberGenerator {
	var state: UInt64

	init(seed: UInt64) {
		state = seed
	}

	mutating func next() -> UInt64 {
		state &+= 0x9E37_79B9_7F4A_7C15
		var mixed = state
		mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
		mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
		return mixed ^ (mixed >> 31)
	}
}

/// Builds a singly linked list of objects with one field each; field 0 of a
/// node points at the next node, the last node has an absent field.
///
/// The partial list is kept in a scoped root while it grows, so that the
/// function is safe in the stress mode. The result is not rooted: the caller
/// roots the head before the next allocation.
///
/// - Returns: The nodes, head first.
func makeList(_ heap: inout Heap, length: Int) -> [ObjRef] {
	var nodes: [ObjRef] = []
	nodes.reserveCapacity(length)
	let scope = heap.openScope()
	let slot = heap.protect(.absent)
	var index = 0
	while index < length {
		let node = heap.allocate(type: testNodeType, fieldCount: 1)
		let previous = heap.scopedRoot(slot)
		heap.setField(node, 0, previous)
		heap.setScopedRoot(slot, to: .object(node))
		nodes.append(node)
		index += 1
	}
	heap.closeScope(scope)
	nodes.reverse()
	return nodes
}

/// Roots a value in the permanent table.
@discardableResult
func keepAlive(_ heap: inout Heap, _ ref: ObjRef) -> RootIndex {
	heap.addPermanentRoot(.object(ref))
}
