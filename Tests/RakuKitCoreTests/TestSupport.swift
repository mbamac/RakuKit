// Shared helpers of the core tests: heap configurations, a random number
// generator with an explicit seed and builders of small object graphs.

import Darwin
import RakuKitCore
import Testing

/// An arbitrary type number for objects that only the heap looks at; the heap
/// does not validate type identifiers.
let testNodeType = TypeID(raw: 77)

/// The heap configurations the tests run with. Tests that do not depend on the
/// mode take `allCases`.
///
/// `plain` follows the environment variable `RAKUKIT_GC_STRESS`, so that a run
/// under the variable also puts the tests written for one mode under stress.
/// `exact` ignores the variable: it is for a test that states exact numbers of
/// collections or needs a runtime that is not in the stress mode, which the
/// variable would make wrong.
enum HeapMode: CaseIterable, Sendable, CustomTestStringConvertible {
	case plain
	case stress
	case exact

	/// `exact` is left out: it is chosen by name.
	static let allCases: [HeapMode] = [.plain, .stress]

	var testDescription: String {
		switch self {
		case .plain: return "plain"
		case .stress: return "stress"
		case .exact: return "exact"
		}
	}

	/// Whether the heap collects before every allocation; under the variable
	/// this is true of `plain` too, and tests choose their sizes by it.
	var isStress: Bool { configuration.collectOnEveryAllocation }

	var configuration: HeapConfiguration {
		switch self {
		case .plain: return ambientConfiguration()
		case .stress: return stressConfiguration()
		case .exact: return plainConfiguration()
		}
	}
}

/// The default parameters with a small address reservation, so that tests
/// running in parallel do not reserve 64 GiB each. The environment is not
/// asked, so that it cannot change a test.
func plainConfiguration(reservedBytes: Int = 64 << 20) -> HeapConfiguration {
	var configuration = HeapConfiguration()
	configuration.reservedBytes = reservedBytes
	configuration.scopedRootCapacity = 1 << 14
	return configuration
}

/// The same small parameters, with the stress mode when the environment asks
/// for it.
func ambientConfiguration(reservedBytes: Int = 64 << 20) -> HeapConfiguration {
	var configuration = HeapConfiguration.fromEnvironment()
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
