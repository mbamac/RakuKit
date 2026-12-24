// Tests of the interpreter value: memory layout, the round trip of every
// case, the difference between a value and a reference to a container.

import RakuKitCore
import Testing

// Compiles only for types that are bitwise copyable.
private func requireBitwiseCopyable<T: BitwiseCopyable>(_ type: T.Type) {}

// Builds a value from raw words, to produce bit patterns that no constructor
// makes (the tag word comes first in memory).
private func rawValue(tagWord: UInt64, payload: UInt64) -> Value {
	let memory = UnsafeMutableRawPointer.allocate(byteCount: 16, alignment: 8)
	defer { memory.deallocate() }
	memory.storeBytes(of: tagWord, toByteOffset: 0, as: UInt64.self)
	memory.storeBytes(of: payload, toByteOffset: 8, as: UInt64.self)
	return memory.load(as: Value.self)
}

enum ValueKind: CaseIterable {
	case absent, int, num, bool, object, container, nativeInt, nativeUInt, nativeNum, nativeStr
}

// Every kind test that answers true for the value.
private func kinds(of value: Value) -> [ValueKind] {
	var result: [ValueKind] = []
	if value.isAbsent { result.append(.absent) }
	if value.isInt { result.append(.int) }
	if value.isNum { result.append(.num) }
	if value.isBool { result.append(.bool) }
	if value.isObject { result.append(.object) }
	if value.isContainer { result.append(.container) }
	if value.isNativeInt { result.append(.nativeInt) }
	if value.isNativeUInt { result.append(.nativeUInt) }
	if value.isNativeNum { result.append(.nativeNum) }
	if value.isNativeStr { result.append(.nativeStr) }
	return result
}

struct ValueKindCase: Sendable {
	let name: String
	let value: Value
	let kind: ValueKind
	let tag: Value.Tag
	let holdsReference: Bool
}

private let kindCases: [ValueKindCase] = [
	ValueKindCase(name: "absent", value: .absent, kind: .absent, tag: .absent, holdsReference: false),
	ValueKindCase(name: "int", value: .int(7), kind: .int, tag: .int, holdsReference: false),
	ValueKindCase(name: "num", value: .num(2.5), kind: .num, tag: .num, holdsReference: false),
	ValueKindCase(name: "bool", value: .bool(true), kind: .bool, tag: .bool, holdsReference: false),
	ValueKindCase(name: "nativeInt", value: .nativeInt(-3), kind: .nativeInt, tag: .nativeInt, holdsReference: false),
	ValueKindCase(name: "nativeUInt", value: .nativeUInt(3), kind: .nativeUInt, tag: .nativeUInt, holdsReference: false),
	ValueKindCase(name: "nativeNum", value: .nativeNum(0.5), kind: .nativeNum, tag: .nativeNum, holdsReference: false),
	ValueKindCase(name: "object", value: .object(ObjRef(index: 5)), kind: .object, tag: .object, holdsReference: true),
	ValueKindCase(name: "container", value: .container(ObjRef(index: 5)), kind: .container, tag: .container, holdsReference: true),
	ValueKindCase(name: "nativeStr", value: .nativeStr(ObjRef(index: 5)), kind: .nativeStr, tag: .nativeStr, holdsReference: true),
	// A reference to a `Proxy` is a container.
	ValueKindCase(name: "proxy", value: .proxy(ObjRef(index: 5)), kind: .container, tag: .proxy, holdsReference: true),
]

@Suite("Value")
struct ValueTests {
	// MARK: Layout

	@Test func valueIsOneGranule() {
		#expect(MemoryLayout<Value>.size == 16)
		#expect(MemoryLayout<Value>.stride == 16)
		#expect(MemoryLayout<Value>.alignment == 8)
	}

	@Test func plainDataTypesAreBitwiseCopyable() {
		requireBitwiseCopyable(Value.self)
		requireBitwiseCopyable(Value.Tag.self)
		requireBitwiseCopyable(ObjRef.self)
		requireBitwiseCopyable(TypeID.self)
		requireBitwiseCopyable(PayloadKind.self)
		requireBitwiseCopyable(ObjectHeader.self)
		requireBitwiseCopyable(ObjectHeader.Flags.self)
		requireBitwiseCopyable(Symbol.self)
		requireBitwiseCopyable(NativeID.self)
		requireBitwiseCopyable(MethodEntry.self)
		requireBitwiseCopyable(Arguments.self)
		requireBitwiseCopyable(RootIndex.self)
		requireBitwiseCopyable(RootScope.self)
		requireBitwiseCopyable(ScopedRoot.self)
		requireBitwiseCopyable(DescriptorFlags.self)
		#expect(MemoryLayout<ObjectHeader>.size == 16)
	}

	@Test func zeroedMemoryIsAbsent() {
		let count = 4
		let memory = UnsafeMutableRawPointer.allocate(byteCount: 16 * count, alignment: 16)
		defer { memory.deallocate() }
		memory.initializeMemory(as: UInt8.self, repeating: 0, count: 16 * count)
		for index in 0..<count {
			let value = memory.load(fromByteOffset: 16 * index, as: Value.self)
			#expect(value == .absent)
			#expect(value.isAbsent)
			#expect(value.tag == .absent)
			#expect(value.rawPayload == 0)
		}
	}

	// MARK: Round trips

	@Test(arguments: [Int64.min, Int64.max, 0, -1, 1, 42, Int64(Int32.min), Int64(UInt32.max), Int64.max - 1, Int64.min + 1])
	func smallIntRoundTrips(number: Int64) {
		let value = Value.int(number)
		#expect(value.isInt)
		#expect(value.tag == .int)
		#expect(value.intValue == number)
		#expect(value.rawPayload == UInt64(bitPattern: number))
		#expect(!value.holdsReference)
		#expect(!value.isNativeInt)
		#expect(kinds(of: value) == [.int])
	}

	@Test(arguments: [Int64.min, Int64.max, 0, -1, 1])
	func nativeIntRoundTrips(number: Int64) {
		let value = Value.nativeInt(number)
		#expect(value.isNativeInt)
		#expect(value.tag == .nativeInt)
		#expect(value.intValue == number)
		#expect(!value.isInt)
		#expect(!value.holdsReference)
	}

	@Test(arguments: [UInt64.max, 0, 1, UInt64(Int64.max), UInt64(Int64.max) + 1])
	func nativeUIntRoundTrips(number: UInt64) {
		let value = Value.nativeUInt(number)
		#expect(value.isNativeUInt)
		#expect(value.tag == .nativeUInt)
		#expect(value.uintValue == number)
		#expect(value.rawPayload == number)
		#expect(!value.holdsReference)
	}

	@Test(arguments: [
		0.0, -0.0, 1.0, -1.5, Double.infinity, -Double.infinity, Double.nan,
		Double.leastNonzeroMagnitude, -Double.leastNonzeroMagnitude, Double.leastNormalMagnitude / 2,
		Double.leastNormalMagnitude, Double.greatestFiniteMagnitude, Double.pi,
		Double(bitPattern: 0x7FF8_0000_0000_1234), Double(bitPattern: 0xFFF8_0000_0000_0001),
	])
	func numKeepsEveryBit(number: Double) {
		let value = Value.num(number)
		#expect(value.isNum)
		#expect(value.tag == .num)
		#expect(value.numValue.bitPattern == number.bitPattern)
		#expect(value.rawPayload == number.bitPattern)
		#expect(!value.holdsReference)
		let native = Value.nativeNum(number)
		#expect(native.isNativeNum)
		#expect(!native.isNum)
		#expect(native.numValue.bitPattern == number.bitPattern)
	}

	@Test func subnormalNumStaysSubnormal() {
		let value = Value.num(Double.leastNormalMagnitude / 4)
		#expect(value.numValue.isSubnormal)
		#expect(value.numValue == Double.leastNormalMagnitude / 4)
	}

	@Test(arguments: [true, false])
	func boolRoundTrips(flag: Bool) {
		let value = Value.bool(flag)
		#expect(value.isBool)
		#expect(value.tag == .bool)
		#expect(value.boolValue == flag)
		#expect(value.rawPayload == (flag ? 1 : 0))
		#expect(!value.holdsReference)
		#expect(!value.isInt)
	}

	@Test(arguments: [UInt32(0), 1, 2, 1000, UInt32.max - 1, UInt32.max])
	func referencesRoundTrip(index: UInt32) {
		let ref = ObjRef(index: index)
		for value in [Value.object(ref), Value.container(ref), Value.proxy(ref), Value.nativeStr(ref)] {
			#expect(value.ref == ref)
			#expect(value.ref.index == index)
			#expect(value.rawPayload == UInt64(index))
			#expect(value.holdsReference)
		}
	}

	@Test func nullReference() {
		let null = ObjRef.null
		#expect(null.isNull)
		#expect(null.index == 0)
		#expect(null == ObjRef(index: 0))
		#expect(!ObjRef(index: 1).isNull)
		// The collector skips a null reference, but the value still counts as
		// one that carries a reference.
		let value = Value.object(null)
		#expect(value.isObject)
		#expect(value.ref.isNull)
		#expect(value.holdsReference)
		#expect(value != .absent)
	}

	@Test func objRefIsHashable() {
		let set: Set<ObjRef> = [ObjRef(index: 1), ObjRef(index: 2), ObjRef(index: 1), .null]
		#expect(set.count == 3)
	}

	// MARK: Kinds

	@Test(arguments: kindCases)
	func exactlyOneKindTestAnswersTrue(testCase: ValueKindCase) {
		#expect(kinds(of: testCase.value) == [testCase.kind], "\(testCase.name)")
		#expect(testCase.value.tag == testCase.tag, "\(testCase.name)")
		#expect(testCase.value.holdsReference == testCase.holdsReference, "\(testCase.name)")
	}

	@Test func tagRawValues() {
		let expected: [(Value.Tag, UInt8)] = [
			(.absent, 0), (.int, 1), (.num, 2), (.bool, 3), (.nativeInt, 4), (.nativeUInt, 5), (.nativeNum, 6),
			(.object, 8), (.nativeStr, 10), (.container, 12), (.proxy, 13), (.invalid, 0xFF),
		]
		for (tag, raw) in expected {
			#expect(tag.rawValue == raw)
		}
	}

	@Test func tagsWithTheReferenceBitAreExactlyTheReferenceTags() {
		let tags: [Value.Tag] = [.absent, .int, .num, .bool, .nativeInt, .nativeUInt, .nativeNum, .object, .container, .nativeStr, .proxy]
		var withBit: [Value.Tag] = []
		for tag in tags where tag.rawValue & 8 != 0 {
			withBit.append(tag)
		}
		#expect(withBit == [.object, .container, .nativeStr, .proxy])
	}

	@Test func bitPatternsNoConstructorMakesAreInvalid() {
		let patterns: [UInt64] = [7, 14, 0x100, UInt64(Value.Tag.container.rawValue) | 0x1_0000_0000, 0xA5A5_A5A5_A5A5_A5A5, UInt64.max]
		for pattern in patterns {
			let value = rawValue(tagWord: pattern, payload: 1)
			#expect(value.tag == .invalid, "tag word \(pattern)")
			// The test for a container is one comparison, so what it says
			// about such a word is not defined; no other kind answers true.
			#expect(kinds(of: value).filter { $0 != .container }.isEmpty, "tag word \(pattern)")
			// Garbage read from a freed cell must never be followed as a
			// reference, even when bit 3 happens to be set.
			#expect(!value.holdsReference, "tag word \(pattern)")
		}
	}

	// Two numbers between the reference tags stand for nothing. They are no
	// kind of value; the test of `holdsReference` is one range and does not
	// leave them out.
	@Test(arguments: [UInt64(9), 11])
	func theNumbersBetweenTheReferenceTagsAreInvalid(pattern: UInt64) {
		let value = rawValue(tagWord: pattern, payload: 1)
		#expect(value.tag == .invalid)
		#expect(kinds(of: value).isEmpty)
	}

	@Test func poisonedMemoryReadsAsInvalid() {
		let value = rawValue(tagWord: 0xA5A5_A5A5_A5A5_A5A5, payload: 0xA5A5_A5A5_A5A5_A5A5)
		#expect(value.tag == .invalid)
		#expect(!value.holdsReference)
		#expect(!value.isAbsent)
	}

	// MARK: Value or reference to a container

	@Test func containerReferenceIsNotTheObjectItPointsAt() {
		let ref = ObjRef(index: 9)
		let object = Value.object(ref)
		let container = Value.container(ref)
		#expect(object != container)
		#expect(object.isObject && !object.isContainer)
		#expect(container.isContainer && !container.isObject)
		#expect(object.ref == container.ref)
		#expect(object.holdsReference && container.holdsReference)
	}

	@Test func nativeStringIsNotAnObjectOfTheSameReference() {
		let ref = ObjRef(index: 9)
		#expect(Value.nativeStr(ref) != Value.object(ref))
		#expect(Value.nativeStr(ref) == Value.nativeStr(ref))
	}

	@Test func integerLookingLikeAReferenceIsNotOne() {
		let value = Value.int(9)
		#expect(!value.holdsReference)
		#expect(value != Value.object(ObjRef(index: 9)))
		#expect(Value.nativeUInt(9) != Value.nativeInt(9))
	}

	// MARK: Equality

	@Test func equalityIsBitwise() {
		#expect(Value.int(1) == Value.int(1))
		#expect(Value.int(1) != Value.int(2))
		#expect(Value.int(0) != Value.absent)
		#expect(Value.int(0) != Value.num(0))
		#expect(Value.int(0) != Value.nativeInt(0))
		#expect(Value.bool(false) != Value.int(0))
		#expect(Value.bool(false) != Value.absent)
		#expect(Value.num(0.0) != Value.num(-0.0))
		#expect(Value.num(.nan) == Value.num(.nan))
		let otherNaN = Double(bitPattern: 0x7FF8_0000_0000_1234)
		#expect(Value.num(.nan) != Value.num(otherNaN))
		#expect(Value.absent == Value.absent)
	}

	// MARK: Fast-path tests

	@Test func bothIntRequiresTwoSmallInts() {
		#expect(Value.bothInt(.int(1), .int(2)))
		#expect(!Value.bothInt(.int(1), .num(2)))
		#expect(!Value.bothInt(.num(1), .int(2)))
		#expect(!Value.bothInt(.nativeInt(1), .int(2)))
		#expect(!Value.bothInt(.absent, .absent))
	}

	@Test func bothNumRequiresTwoNums() {
		#expect(Value.bothNum(.num(1), .num(2)))
		#expect(!Value.bothNum(.num(1), .int(2)))
		#expect(!Value.bothNum(.int(1), .num(2)))
		#expect(!Value.bothNum(.nativeNum(1), .num(2)))
		#expect(!Value.bothNum(.absent, .absent))
	}
}
