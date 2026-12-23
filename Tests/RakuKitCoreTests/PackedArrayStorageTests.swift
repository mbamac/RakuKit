// Tests of the storage of arrays whose elements have no containers: bytes per
// element, what a store keeps, growth and holes, the operations on both ends
// and in the middle, positional references, garbage collection and snapshots.
//
// Expected values follow from the definitions of the native types (two's
// complement words of the widths, IEEE single precision, zero and the empty
// string for a place nothing was stored into) and from a Swift array used as
// the model; the code under test does not make them.

import Darwin
import RakuKitCore
import Testing

// MARK: Types

/// A native type and the bytes one element of it takes: its width for a number
/// that lies in the cell of bytes, one value slot for the two others.
struct PackedWidthCase: Sendable, CustomTestStringConvertible {
	let native: ParameterInfo.Native
	let bytes: Int

	var testDescription: String { "\(native)" }
}

let packedWidthCases: [PackedWidthCase] = [
	PackedWidthCase(native: .int8, bytes: 1), PackedWidthCase(native: .uint8, bytes: 1),
	PackedWidthCase(native: .int16, bytes: 2), PackedWidthCase(native: .uint16, bytes: 2),
	PackedWidthCase(native: .int32, bytes: 4), PackedWidthCase(native: .uint32, bytes: 4),
	PackedWidthCase(native: .num32, bytes: 4), PackedWidthCase(native: .int, bytes: 8),
	PackedWidthCase(native: .num, bytes: 8), PackedWidthCase(native: .uint64, bytes: 16),
	PackedWidthCase(native: .str, bytes: 16),
]

// What a place nothing was stored into reads as, in the text of `packedText`.
private func zeroText(_ native: ParameterInfo.Native) -> String {
	switch native {
	case .num, .num32:
		return "0.0"
	case .str:
		return ""
	default:
		return "0"
	}
}

// MARK: Helpers

private func makePacked(
	_ runtime: inout Runtime, _ native: ParameterInfo.Native, capacity: Int = 0, elementType: TypeID? = nil
) -> ObjRef {
	let made = runtime.makePackedArray(element: native, elementType: elementType, name: "@a", capacity: capacity)
	return keepValue(&runtime, made).ref
}

private func packedText(_ runtime: inout Runtime, _ value: Value) -> String {
	if value.isAbsent {
		return "absent"
	}
	if value.isInt {
		return String(value.intValue)
	}
	if value.isNum {
		return String(value.numValue)
	}
	if runtime.heap.isStr(value) {
		return runtime.heap.string(of: value)
	}
	if runtime.heap.isBigInt(value) {
		return runtime.heap.intDecimalString(value)
	}
	return "unexpected value"
}

private func packedTexts(_ runtime: inout Runtime, _ array: ObjRef) -> [String] {
	var result: [String] = []
	let count = runtime.heap.listCount(array)
	var index = 0
	while index < count {
		let element = runtime.heap.elementValue(array, Int64(index))
		result.append(packedText(&runtime, element))
		index += 1
	}
	return result
}

// A value every array of the type takes: zero of the kind, or a short string.
private func plainValue(_ runtime: inout Runtime, _ native: ParameterInfo.Native) -> Value {
	switch native {
	case .num, .num32:
		return .num(0)
	case .str:
		return rootedString(&runtime, "")
	default:
		return .int(0)
	}
}

// Tells whether the body throws; the failure is taken.
private func isRefused(_ runtime: inout Runtime, _ body: (inout Runtime) throws(Raise) -> Void) -> Bool {
	do throws(Raise) {
		try body(&runtime)
		return false
	} catch {
		_ = runtime.takeException()
		return true
	}
}

// An integer given in decimal, of any length, kept in the current scope.
private func scopedNumber(_ runtime: inout Runtime, _ decimal: String) throws -> Value {
	let made = runtime.makeInt(decimal: decimal)
	let number = try #require(made, "\(decimal) is an integer")
	return runtime.heap.keep(number)
}

/// A value to store and the text of what the array keeps of it.
private struct Sample {
	let value: Value
	let expected: String
}

// A random value of the kind the type takes. An object made for it is kept in
// the current scope of the caller.
private func randomSample(
	_ runtime: inout Runtime, _ native: ParameterInfo.Native, _ generator: inout SplitMix64
) throws -> Sample {
	// Small numbers and whole words, so that wrapping is met and missed.
	let raw: Int64 = Bool.random(using: &generator)
		? Int64.random(in: -300...300, using: &generator) : Int64(bitPattern: generator.next())
	switch native {
	case .int:
		return Sample(value: .int(raw), expected: String(raw))
	case .int8:
		return Sample(value: .int(raw), expected: String(Int8(truncatingIfNeeded: raw)))
	case .uint8:
		return Sample(value: .int(raw), expected: String(UInt8(truncatingIfNeeded: raw)))
	case .int16:
		return Sample(value: .int(raw), expected: String(Int16(truncatingIfNeeded: raw)))
	case .uint16:
		return Sample(value: .int(raw), expected: String(UInt16(truncatingIfNeeded: raw)))
	case .int32:
		return Sample(value: .int(raw), expected: String(Int32(truncatingIfNeeded: raw)))
	case .uint32:
		return Sample(value: .int(raw), expected: String(UInt32(truncatingIfNeeded: raw)))
	case .uint64:
		let word = String(UInt64(bitPattern: raw))
		if Bool.random(using: &generator) {
			return Sample(value: .int(raw), expected: word)
		}
		return Sample(value: try scopedNumber(&runtime, word), expected: word)
	case .num:
		let number = Double(Int64.random(in: -1_000_000...1_000_000, using: &generator)) / 7
		return Sample(value: .num(number), expected: String(number))
	case .num32:
		let number = Double(Int64.random(in: -1_000_000...1_000_000, using: &generator)) / 7
		return Sample(value: .num(number), expected: String(Double(Float(number))))
	default:
		let text = raw % 5 == 0 ? "" : "s\(raw)"
		let made = runtime.heap.makeStr(text)
		return Sample(value: runtime.heap.keep(made), expected: text)
	}
}

// A list of random values, kept in the current scope of the caller.
private func randomList(
	_ runtime: inout Runtime, _ native: ParameterInfo.Native, count: Int, _ generator: inout SplitMix64
) throws -> (list: Value, expected: [String]) {
	var values: [Value] = []
	var expected: [String] = []
	for _ in 0..<count {
		let sample = try randomSample(&runtime, native, &generator)
		values.append(sample.value)
		expected.append(sample.expected)
	}
	let list = runtime.makeList(values)
	return (runtime.heap.keep(list), expected)
}

// MARK: Stores

/// A store of an integer given in decimal and what the element reads as
/// afterwards, or `nil` when the store is refused.
struct PackedIntegerCase: Sendable, CustomTestStringConvertible {
	let native: ParameterInfo.Native
	let stored: String
	let kept: String?

	init(_ native: ParameterInfo.Native, _ stored: String, _ kept: String?) {
		self.native = native
		self.stored = stored
		self.kept = kept
	}

	var testDescription: String { "\(native) <- \(stored)" }
}

let packedIntegerCases: [PackedIntegerCase] = [
	PackedIntegerCase(.int8, "127", "127"), PackedIntegerCase(.int8, "-128", "-128"),
	PackedIntegerCase(.int8, "128", "-128"), PackedIntegerCase(.int8, "-129", "127"), PackedIntegerCase(.int8, "300", "44"),
	PackedIntegerCase(.uint8, "255", "255"), PackedIntegerCase(.uint8, "256", "0"), PackedIntegerCase(.uint8, "-1", "255"),
	PackedIntegerCase(.int16, "32767", "32767"), PackedIntegerCase(.int16, "-32768", "-32768"),
	PackedIntegerCase(.int16, "32768", "-32768"), PackedIntegerCase(.int16, "40000", "-25536"),
	PackedIntegerCase(.uint16, "65535", "65535"), PackedIntegerCase(.uint16, "65537", "1"), PackedIntegerCase(.uint16, "-1", "65535"),
	PackedIntegerCase(.int32, "2147483647", "2147483647"), PackedIntegerCase(.int32, "-2147483648", "-2147483648"),
	PackedIntegerCase(.int32, "2147483648", "-2147483648"), PackedIntegerCase(.int32, "3000000000", "-1294967296"),
	PackedIntegerCase(.uint32, "4294967295", "4294967295"), PackedIntegerCase(.uint32, "4294967297", "1"),
	PackedIntegerCase(.uint32, "-1", "4294967295"),
	PackedIntegerCase(.int, "9223372036854775807", "9223372036854775807"),
	PackedIntegerCase(.int, "-9223372036854775808", "-9223372036854775808"),
	PackedIntegerCase(.uint64, "18446744073709551615", "18446744073709551615"),
	PackedIntegerCase(.uint64, "9223372036854775808", "9223372036854775808"),
	PackedIntegerCase(.uint64, "-1", "18446744073709551615"),
	PackedIntegerCase(.int, "9223372036854775808", nil), PackedIntegerCase(.int, "-9223372036854775809", nil),
	PackedIntegerCase(.int8, "18446744073709551616", nil), PackedIntegerCase(.uint64, "18446744073709551616", nil),
]

/// A value of a kind the type does not take.
struct PackedRefusalCase: Sendable, CustomTestStringConvertible {
	enum Kind: Sendable {
		case integer
		case number
		case text
	}

	let native: ParameterInfo.Native
	let kind: Kind

	var testDescription: String { "\(native) refuses \(kind)" }
}

let packedRefusalCases: [PackedRefusalCase] = [
	PackedRefusalCase(native: .int, kind: .text), PackedRefusalCase(native: .int, kind: .number),
	PackedRefusalCase(native: .int8, kind: .text), PackedRefusalCase(native: .uint32, kind: .number),
	PackedRefusalCase(native: .uint64, kind: .text), PackedRefusalCase(native: .num, kind: .text),
	PackedRefusalCase(native: .num, kind: .integer), PackedRefusalCase(native: .num32, kind: .integer),
	PackedRefusalCase(native: .str, kind: .integer), PackedRefusalCase(native: .str, kind: .number),
]

// MARK: Layout

@Suite("Packed array storage: layout and stores")
struct PackedArrayStorageLayoutTests {
	@Test("every native type has the bytes of its width, or one value slot")
	func bytesPerElement() {
		for testCase in packedWidthCases {
			let bytes = Runtime.packedBytesPerElement(testCase.native)
			#expect(bytes == testCase.bytes, "\(testCase.native)")
		}
		let listed = Runtime.packedElementTypes.map(\.rawValue).sorted()
		let expected = packedWidthCases.map(\.native.rawValue).sorted()
		#expect(listed == expected)
	}

	@Test("a new array is a guarded positional object without elements", arguments: HeapMode.allCases, packedWidthCases)
	func newArray(mode: HeapMode, testCase: PackedWidthCase) throws {
		var runtime = try makeVMRuntime(mode)
		let array = makePacked(&runtime, testCase.native)
		let value = Value.object(array)
		let isList = runtime.heap.isList(value)
		let isArray = runtime.heap.isArray(value)
		let isPacked = runtime.heap.isPacked(value)
		let isGuarded = runtime.heap.isGuardedList(array)
		let isShaped = runtime.heap.isShaped(value)
		#expect(isList && isArray && isPacked && isGuarded && !isShaped)
		let count = runtime.heap.listCount(array)
		let reified = runtime.heap.reifiedCount(array)
		#expect(count == 0)
		#expect(reified == 0)
		let element = runtime.packedElement(of: array)
		#expect(element == testCase.native)
		let capacity = runtime.packedCapacity(of: array)
		let bytes = runtime.packedStorageBytes(of: array)
		#expect(capacity == 0)
		#expect(bytes == 0)
		let popped = runtime.packedPop(array)
		let shifted = runtime.packedShift(array)
		#expect(popped.isAbsent && shifted.isAbsent)
		let ordinary = runtime.makeArray()
		let ordinaryIsPacked = runtime.heap.isPacked(ordinary)
		#expect(!ordinaryIsPacked)
	}

	@Test("the storage of 100000 elements takes their width and no object per element", arguments: HeapMode.allCases, packedWidthCases)
	func storageSize(mode: HeapMode, testCase: PackedWidthCase) throws {
		var runtime = try makeVMRuntime(mode)
		let count = 100_000
		let array = makePacked(&runtime, testCase.native, capacity: count)
		let header = 16
		let payload = count * testCase.bytes
		let bytes = runtime.packedStorageBytes(of: array)
		// A large cell is rounded up to whole pages.
		#expect(bytes >= header + payload)
		#expect(bytes <= header + payload + Int(getpagesize()))
		let capacity = runtime.packedCapacity(of: array)
		#expect(capacity >= count)
		#expect(capacity * testCase.bytes <= bytes - header)

		var generator = SplitMix64(seed: 1)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		// One value that is made once; storing it again allocates nothing.
		let value: Value
		switch testCase.native {
		case .num, .num32:
			value = .num(1.5)
		case .str:
			value = try randomSample(&runtime, .str, &generator).value
		default:
			value = .int(7)
		}
		let before = runtime.heap.statistics.allocatedObjects
		for _ in 0..<count {
			try runtime.packedPush(array, value)
		}
		let after = runtime.heap.statistics.allocatedObjects
		#expect(after == before, "\(after - before) objects made for \(count) elements")
		let length = runtime.heap.listCount(array)
		#expect(length == count)
	}

	@Test("an integer is cut down to the width, or refused", arguments: HeapMode.allCases, packedIntegerCases)
	func integerStores(mode: HeapMode, testCase: PackedIntegerCase) throws {
		var runtime = try makeVMRuntime(mode)
		let array = makePacked(&runtime, testCase.native)
		try runtime.packedStore(.int(1), into: array, at: 0)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let number = try scopedNumber(&runtime, testCase.stored)
		let refused = isRefused(&runtime) { inner throws(Raise) in
			try inner.packedStore(number, into: array, at: 0)
		}
		let texts = packedTexts(&runtime, array)
		if let kept = testCase.kept {
			#expect(!refused)
			#expect(texts == [kept])
		} else {
			#expect(refused)
			#expect(texts == ["1"])
		}
	}

	@Test("a value of another kind is refused and leaves the array as it was", arguments: HeapMode.allCases, packedRefusalCases)
	func refusedKinds(mode: HeapMode, testCase: PackedRefusalCase) throws {
		var runtime = try makeVMRuntime(mode)
		let array = makePacked(&runtime, testCase.native)
		let initial = plainValue(&runtime, testCase.native)
		try runtime.packedStore(initial, into: array, at: 0)
		let before = packedTexts(&runtime, array)
		let bad: Value
		switch testCase.kind {
		case .integer:
			bad = .int(3)
		case .number:
			bad = .num(3.5)
		case .text:
			bad = rootedString(&runtime, "text")
		}
		let store = isRefused(&runtime) { inner throws(Raise) in try inner.packedStore(bad, into: array, at: 0) }
		let beyond = isRefused(&runtime) { inner throws(Raise) in try inner.packedStore(bad, into: array, at: 5) }
		let push = isRefused(&runtime) { inner throws(Raise) in try inner.packedPush(array, bad) }
		let unshift = isRefused(&runtime) { inner throws(Raise) in try inner.packedUnshift(array, bad) }
		#expect(store && beyond && push && unshift)
		let after = packedTexts(&runtime, array)
		#expect(after == before)
	}

	@Test("a num32 element is rounded to single precision, a num element is not", arguments: HeapMode.allCases)
	func singlePrecision(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let single = makePacked(&runtime, .num32)
		let double = makePacked(&runtime, .num)
		for (index, number) in [0.1, 16_777_217.0, -2.5, 1e300].enumerated() {
			try runtime.packedStore(.num(number), into: single, at: index)
			try runtime.packedStore(.num(number), into: double, at: index)
		}
		let singles = packedTexts(&runtime, single)
		let doubles = packedTexts(&runtime, double)
		#expect(singles == ["0.10000000149011612", "16777216.0", "-2.5", "inf"])
		#expect(doubles == ["0.1", "16777217.0", "-2.5", "1e+300"])
	}

	@Test("the slot of an element is its value; the instruction loop's slot is always absent", arguments: packedWidthCases)
	func slots(testCase: PackedWidthCase) throws {
		// Without the trap for readers of a packed array, whatever the
		// environment says.
		var runtime = try makeVMRuntime(.exact)
		let array = makePacked(&runtime, testCase.native)
		let zero = plainValue(&runtime, testCase.native)
		try runtime.packedStore(zero, into: array, at: 2)
		for index: Int64 in [0, 2] {
			let slot = runtime.heap.listSlot(array, index)
			let value = runtime.heap.elementValue(array, index)
			let guardedValue = runtime.heap.guardedSlot(array, index)
			let texts = [slot, value, guardedValue].map { packedText(&runtime, $0) }
			#expect(texts == Array(repeating: zeroText(testCase.native), count: 3), "element \(index)")
		}
		for index: Int64 in [-1, 0, 2, 3] {
			let plain = runtime.heap.plainSlot(array, index)
			#expect(plain.isAbsent, "plain slot \(index)")
		}
		for index: Int64 in [-1, 3, Int64.max] {
			let slot = runtime.heap.listSlot(array, index)
			#expect(slot.isAbsent, "slot \(index)")
		}
	}

	@Test("a length beyond the limit is an ordinary failure and changes nothing", arguments: HeapMode.allCases, packedWidthCases)
	func lengthLimit(mode: HeapMode, testCase: PackedWidthCase) throws {
		var runtime = try makeVMRuntime(mode)
		let array = makePacked(&runtime, testCase.native)
		let value: Value = testCase.native == .str ? rootedString(&runtime, "x") : testCase.native == .num || testCase.native == .num32 ? .num(1) : .int(1)
		try runtime.packedPush(array, value)
		let before = packedTexts(&runtime, array)
		let bytes = runtime.packedStorageBytes(of: array)
		#expect(Runtime.maximumPackedElements == 1 << 31)
		let atLimit = isRefused(&runtime) { inner throws(Raise) in
			try inner.packedStore(value, into: array, at: Runtime.maximumPackedElements)
		}
		let negative = isRefused(&runtime) { inner throws(Raise) in try inner.packedStore(value, into: array, at: -1) }
		#expect(atLimit && negative)
		let after = packedTexts(&runtime, array)
		let bytesAfter = runtime.packedStorageBytes(of: array)
		#expect(after == before)
		#expect(bytesAfter == bytes)
	}

	// In a process of its own: an overflow of the arithmetic on the index
	// would end the process instead of throwing.
	@Test("the largest index is an ordinary failure")
	func largestIndex() async {
		await #expect(processExitsWith: .success) {
			var runtime = try makeVMRuntime(.exact)
			let array = runtime.makePackedArray(element: .int)
			_ = runtime.heap.addPermanentRoot(array)
			do {
				try runtime.packedStore(.int(1), into: array.ref, at: Int.max)
				preconditionFailure("stored")
			} catch {
				_ = runtime.takeException()
			}
		}
	}
}

// MARK: Growth and holes

@Suite("Packed array storage: growth and holes")
struct PackedArrayStorageGrowthTests {
	@Test("elements stored one after another are all there, in a logarithmic number of cells", arguments: HeapMode.allCases, packedWidthCases)
	func sequentialStores(mode: HeapMode, testCase: PackedWidthCase) throws {
		var runtime = try makeVMRuntime(mode)
		let array = makePacked(&runtime, testCase.native)
		var generator = SplitMix64(seed: 2)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var samples: [Sample] = []
		// A few values made once and stored in turn.
		for _ in 0..<7 {
			samples.append(try randomSample(&runtime, testCase.native, &generator))
		}
		let count = 100_000
		let before = runtime.heap.statistics.allocatedObjects
		for index in 0..<count {
			try runtime.packedStore(samples[index % samples.count].value, into: array, at: index)
		}
		let after = runtime.heap.statistics.allocatedObjects
		// Long integers may be copied by a store; nothing else makes an
		// object per element.
		if testCase.native != .uint64 {
			#expect(after - before <= 40, "\(after - before) objects made")
		}
		let length = runtime.heap.listCount(array)
		#expect(length == count)
		let capacity = runtime.packedCapacity(of: array)
		#expect(capacity >= count)
		var wrong: [Int] = []
		for index in 0..<count {
			let element = runtime.heap.elementValue(array, Int64(index))
			if packedText(&runtime, element) != samples[index % samples.count].expected {
				wrong.append(index)
			}
		}
		#expect(wrong.isEmpty, "seed 2, first wrong: \(wrong.prefix(5))")
	}

	@Test("a place nothing was stored into reads as zero or the empty string", arguments: HeapMode.allCases, packedWidthCases)
	func holes(mode: HeapMode, testCase: PackedWidthCase) throws {
		var runtime = try makeVMRuntime(mode)
		let array = makePacked(&runtime, testCase.native)
		var generator = SplitMix64(seed: 3)
		let zero = zeroText(testCase.native)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let sample = try randomSample(&runtime, testCase.native, &generator)
		try runtime.packedStore(sample.value, into: array, at: 1000)
		runtime.heap.collect()
		let gap = packedTexts(&runtime, array)
		#expect(gap == Array(repeating: zero, count: 1000) + [sample.expected])

		// What was taken off does not come back when the array grows again.
		for index in 0..<100 {
			try runtime.packedStore(sample.value, into: array, at: index)
		}
		runtime.packedClear(array)
		let cleared = runtime.heap.listCount(array)
		#expect(cleared == 0)
		try runtime.packedStore(sample.value, into: array, at: 50)
		let regrown = packedTexts(&runtime, array)
		#expect(regrown == Array(repeating: zero, count: 50) + [sample.expected])

		for index in 0..<50 {
			try runtime.packedStore(sample.value, into: array, at: index)
		}
		for _ in 0..<20 {
			_ = runtime.packedPop(array)
			_ = runtime.packedShift(array)
		}
		try runtime.packedStore(sample.value, into: array, at: 30)
		let extended = packedTexts(&runtime, array)
		#expect(extended == Array(repeating: sample.expected, count: 11) + Array(repeating: zero, count: 19) + [sample.expected])
	}

	@Test("taking from the front and adding at the end does not let the cell grow", arguments: HeapMode.allCases)
	func queue(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = makePacked(&runtime, .int16)
		for index in 0..<10 {
			try runtime.packedPush(array, .int(Int64(index)))
		}
		for index in 10..<10_010 {
			try runtime.packedPush(array, .int(Int64(index)))
			_ = runtime.packedShift(array)
		}
		let texts = packedTexts(&runtime, array)
		#expect(texts == (10_000..<10_010).map(String.init))
		let capacity = runtime.packedCapacity(of: array)
		#expect(capacity >= 10 && capacity < 100, "capacity \(capacity)")
	}

	@Test("unshift onto a long array makes a logarithmic number of cells", arguments: HeapMode.allCases)
	func manyUnshifts(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = makePacked(&runtime, .int32)
		let before = runtime.heap.statistics.allocatedObjects
		for index in 0..<10_000 {
			try runtime.packedUnshift(array, .int(Int64(index)))
		}
		let after = runtime.heap.statistics.allocatedObjects
		#expect(after - before <= 40, "\(after - before) objects made")
		let texts = packedTexts(&runtime, array)
		#expect(texts == (0..<10_000).reversed().map(String.init))
	}
}

// MARK: Against a model

@Suite("Packed array storage: operations against a model")
struct PackedArrayStorageModelTests {
	@Test("a long mixed run of operations matches a Swift array", arguments: HeapMode.allCases, packedWidthCases)
	func mixedOperations(mode: HeapMode, testCase: PackedWidthCase) throws {
		var runtime = try makeVMRuntime(mode)
		let native = testCase.native
		let array = makePacked(&runtime, native)
		let seed: UInt64 = 0x5241_4B55 &+ UInt64(native.rawValue)
		var generator = SplitMix64(seed: seed)
		var model: [String] = []
		let zero = zeroText(native)
		for step in 0..<600 {
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let operation = Int.random(in: 0..<10, using: &generator)
			var taken = ""
			var expectedTaken = ""
			switch operation {
			case 0:
				let sample = try randomSample(&runtime, native, &generator)
				try runtime.packedPush(array, sample.value)
				model.append(sample.expected)
			case 1:
				let sample = try randomSample(&runtime, native, &generator)
				try runtime.packedUnshift(array, sample.value)
				model.insert(sample.expected, at: 0)
			case 2:
				let popped = runtime.packedPop(array)
				taken = packedText(&runtime, popped)
				expectedTaken = model.popLast() ?? "absent"
			case 3:
				let shifted = runtime.packedShift(array)
				taken = packedText(&runtime, shifted)
				expectedTaken = model.isEmpty ? "absent" : model.removeFirst()
			case 4:
				let index = Int.random(in: 0...(model.count + 5), using: &generator)
				let sample = try randomSample(&runtime, native, &generator)
				try runtime.packedStore(sample.value, into: array, at: index)
				while model.count <= index {
					model.append(zero)
				}
				model[index] = sample.expected
			case 5, 6:
				// Out of range on either side as well: both numbers are cut
				// down to what there is.
				let start = Int.random(in: -2...(model.count + 2), using: &generator)
				let removing = Int.random(in: -1...6, using: &generator)
				let added = Int.random(in: 0...6, using: &generator)
				let incoming = try randomList(&runtime, native, count: added, &generator)
				let inserted: Value = added == 0 && operation == 5 ? .absent : incoming.list
				let removed = try runtime.packedSplice(array, at: start, removing: removing, inserting: inserted)
				let removedIsPacked = runtime.heap.isPacked(removed)
				#expect(removedIsPacked)
				taken = packedTexts(&runtime, removed.ref).joined(separator: ",")
				let first = min(max(start, 0), model.count)
				let length = min(max(removing, 0), model.count - first)
				expectedTaken = model[first..<first + length].joined(separator: ",")
				model.replaceSubrange(first..<first + length, with: incoming.expected)
			case 7:
				// Rarely, so that the array grows long between two of them.
				if Int.random(in: 0..<4, using: &generator) == 0 {
					let count = Int.random(in: 0...20, using: &generator)
					let incoming = try randomList(&runtime, native, count: count, &generator)
					try runtime.packedAssign(array, from: incoming.list)
					model = incoming.expected
				}
			case 8:
				if Int.random(in: 0..<8, using: &generator) == 0 {
					runtime.packedClear(array)
					model.removeAll()
				}
			default:
				let sample = try randomSample(&runtime, native, &generator)
				try runtime.arrayPush(.object(array), sample.value)
				model.append(sample.expected)
			}
			#expect(taken == expectedTaken, "seed \(seed), step \(step), operation \(operation)")
			let texts = packedTexts(&runtime, array)
			try #require(texts == model, "seed \(seed), step \(step), operation \(operation)")
		}
	}

	@Test("a splice in the middle and at both ends, longer and shorter", arguments: HeapMode.allCases)
	func spliceCases(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = makePacked(&runtime, .int8)
		for number: Int64 in [1, 2, 3, 4, 5] {
			try runtime.packedPush(array, .int(number))
		}
		func splice(_ start: Int, _ removing: Int, _ values: [Int64]) throws -> [String] {
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let made = runtime.makeList(values.map { Value.int($0) })
			let list = runtime.heap.keep(made)
			let removed = try runtime.packedSplice(array, at: start, removing: removing, inserting: list)
			return packedTexts(&runtime, removed.ref)
		}
		let middle = try splice(1, 2, [300, 21, 22])
		let afterMiddle = packedTexts(&runtime, array)
		#expect(middle == ["2", "3"])
		#expect(afterMiddle == ["1", "44", "21", "22", "4", "5"])
		let front = try splice(0, 3, [])
		let afterFront = packedTexts(&runtime, array)
		#expect(front == ["1", "44", "21"])
		#expect(afterFront == ["22", "4", "5"])
		let back = try splice(3, 0, [6, 7])
		let afterBack = packedTexts(&runtime, array)
		#expect(back == [])
		#expect(afterBack == ["22", "4", "5", "6", "7"])
		let everything = try splice(0, 100, [])
		let afterEverything = packedTexts(&runtime, array)
		#expect(everything == ["22", "4", "5", "6", "7"])
		#expect(afterEverything == [])
	}

	@Test("an assignment or a splice with a refused value changes nothing", arguments: HeapMode.allCases)
	func refusedWholeOperations(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = makePacked(&runtime, .int)
		for number: Int64 in [1, 2, 3] {
			try runtime.packedPush(array, .int(number))
		}
		let text = rootedString(&runtime, "no")
		let made = runtime.makeList([.int(7), text, .int(9)])
		let mixed = keepValue(&runtime, made)
		let assigned = isRefused(&runtime) { inner throws(Raise) in try inner.packedAssign(array, from: mixed) }
		let spliced = isRefused(&runtime) { inner throws(Raise) in
			_ = try inner.packedSplice(array, at: 1, removing: 1, inserting: mixed)
		}
		let endless = runtime.makeRange(min: 1, max: nil)
		let source = keepValue(&runtime, endless)
		let lazy = isRefused(&runtime) { inner throws(Raise) in try inner.packedAssign(array, from: source) }
		#expect(assigned && spliced && lazy)
		let texts = packedTexts(&runtime, array)
		#expect(texts == ["1", "2", "3"])
	}

	@Test("an assignment of one value gives an array of one element", arguments: HeapMode.allCases)
	func assignOneValue(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = makePacked(&runtime, .uint8)
		try runtime.packedStore(.int(1), into: array, at: 4)
		try runtime.packedAssign(array, from: .int(-1))
		let texts = packedTexts(&runtime, array)
		#expect(texts == ["255"])
		try runtime.assign(.int(258), to: .object(array))
		let assigned = packedTexts(&runtime, array)
		#expect(assigned == ["2"])
		let isPacked = runtime.heap.isPacked(.object(array))
		#expect(isPacked)
	}

	@Test("an array assigned from another one is independent of it", arguments: HeapMode.allCases, packedWidthCases)
	func copies(mode: HeapMode, testCase: PackedWidthCase) throws {
		var runtime = try makeVMRuntime(mode)
		let native = testCase.native
		let original = makePacked(&runtime, native)
		let copy = makePacked(&runtime, native)
		var generator = SplitMix64(seed: 4)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let first = try randomList(&runtime, native, count: 20, &generator)
		try runtime.packedAssign(original, from: first.list)
		_ = runtime.packedShift(original)
		try runtime.packedAssign(copy, from: .object(original))
		let expected = Array(first.expected.dropFirst())
		let copied = packedTexts(&runtime, copy)
		#expect(copied == expected)

		let other = try randomSample(&runtime, native, &generator)
		try runtime.packedStore(other.value, into: original, at: 0)
		let copyAfter = packedTexts(&runtime, copy)
		#expect(copyAfter == expected)
		try runtime.packedStore(other.value, into: copy, at: 1)
		_ = runtime.packedPop(copy)
		let originalAfter = packedTexts(&runtime, original)
		#expect(originalAfter == [other.expected] + expected.dropFirst())

		// An array assigned from itself keeps its elements.
		try runtime.packedAssign(original, from: .object(original))
		let itself = packedTexts(&runtime, original)
		#expect(itself == originalAfter)
	}
}

// MARK: References

@Suite("Packed array storage: positional references")
struct PackedArrayStorageReferenceTests {
	@Test("an assignment to the container of an element stores into the array", arguments: HeapMode.allCases)
	func storesThrough(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = makePacked(&runtime, .int8)
		for number: Int64 in [1, 2, 3] {
			try runtime.packedPush(array, .int(number))
		}
		let made = runtime.elementSlot(array, 1)
		let slot = keepValue(&runtime, made)
		#expect(slot.isContainer)
		let initial = runtime.heap.decont(slot)
		let initialText = packedText(&runtime, initial)
		#expect(initialText == "2")
		try runtime.assign(.int(300), to: slot)
		let once = packedTexts(&runtime, array)
		let held = runtime.heap.decont(slot)
		let heldText = packedText(&runtime, held)
		#expect(once == ["1", "44", "3"])
		#expect(heldText == "44")
		// The container stays a reference for the next assignment.
		try runtime.assign(.int(-129), to: slot)
		let twice = packedTexts(&runtime, array)
		#expect(twice == ["1", "127", "3"])
		let outside = runtime.elementSlot(array, 3)
		let below = runtime.elementSlot(array, -1)
		#expect(outside.isAbsent && below.isAbsent)
	}

	@Test("a container for an element past the end grows the array when it is assigned to", arguments: HeapMode.allCases, packedWidthCases)
	func pastTheEnd(mode: HeapMode, testCase: PackedWidthCase) throws {
		var runtime = try makeVMRuntime(mode)
		let native = testCase.native
		let array = makePacked(&runtime, native)
		var generator = SplitMix64(seed: 5)
		let made = runtime.packedReference(array, at: 3)
		let reference = keepValue(&runtime, made)
		let unwritten = runtime.heap.decont(reference)
		let unwrittenText = packedText(&runtime, unwritten)
		#expect(unwrittenText == zeroText(native))
		let before = runtime.heap.listCount(array)
		#expect(before == 0)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let sample = try randomSample(&runtime, native, &generator)
		try runtime.assign(sample.value, to: reference)
		let zero = zeroText(native)
		let texts = packedTexts(&runtime, array)
		#expect(texts == [zero, zero, zero, sample.expected])
		let held = runtime.heap.decont(reference)
		let heldText = packedText(&runtime, held)
		#expect(heldText == sample.expected)
	}

	@Test("a refused assignment through a reference names the element and changes nothing", arguments: HeapMode.allCases)
	func refusedAssignment(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = makePacked(&runtime, .int, elementType: .int)
		for number: Int64 in [1, 2, 3] {
			try runtime.packedPush(array, .int(number))
		}
		let made = runtime.packedReference(array, at: 2)
		let reference = keepValue(&runtime, made)
		let text = rootedString(&runtime, "no")
		var message = ""
		do throws(Raise) {
			try runtime.assign(text, to: reference)
		} catch {
			let taken = runtime.takeException()
			let exception = try #require(taken)
			message = runtime.exceptionMessage(of: exception)
		}
		// Through a reference no element number is named; only a write to an index does that.
		#expect(message.contains("This type cannot unbox to a native integer"), "\(message)")
		let texts = packedTexts(&runtime, array)
		#expect(texts == ["1", "2", "3"])
	}

	@Test("the slot of an element of an ordinary array is the container it holds", arguments: HeapMode.allCases)
	func ordinaryArray(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let made = runtime.makeArray()
		let array = keepValue(&runtime, made)
		try runtime.arrayPush(array, .int(1))
		let slot = runtime.elementSlot(array.ref, 0)
		let stored = runtime.heap.listSlot(array.ref, 0)
		#expect(slot == stored)
		#expect(slot.isContainer)
	}
}

// MARK: Garbage collection

@Suite("Packed array storage: garbage collection")
struct PackedArrayStorageCollectionTests {
	// The objects that survive a collection made now.
	private static func liveObjects(_ runtime: inout Runtime) -> Int {
		runtime.heap.collect()
		return runtime.heap.statistics.liveObjectsAfterLastCollection
	}

	@Test("an array of str or uint64 keeps its objects alive and lets go of removed ones", arguments: HeapMode.allCases, [ParameterInfo.Native.str, .uint64])
	func objectElements(mode: HeapMode, native: ParameterInfo.Native) throws {
		var runtime = try makeVMRuntime(mode)
		let array = makePacked(&runtime, native, capacity: 100)
		let base = Self.liveObjects(&runtime)
		// A long integer and a string are objects of their own.
		let expected = (0..<100).map { native == .str ? "text \($0)" : String(UInt64.max - UInt64($0)) }
		for text in expected {
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let value: Value
			if native == .str {
				let made = runtime.heap.makeStr(text)
				value = runtime.heap.keep(made)
			} else {
				value = try scopedNumber(&runtime, text)
			}
			try runtime.packedPush(array, value)
		}
		let full = Self.liveObjects(&runtime)
		#expect(full == base + 100)
		let texts = packedTexts(&runtime, array)
		#expect(texts == expected)

		for _ in 0..<20 {
			_ = runtime.packedPop(array)
		}
		let popped = Self.liveObjects(&runtime)
		#expect(popped == base + 80)
		for _ in 0..<20 {
			_ = runtime.packedShift(array)
		}
		let shifted = Self.liveObjects(&runtime)
		#expect(shifted == base + 60)
		_ = try runtime.packedSplice(array, at: 10, removing: 20, inserting: .absent)
		let spliced = Self.liveObjects(&runtime)
		#expect(spliced == base + 40)
		let left = packedTexts(&runtime, array)
		#expect(left == Array(expected[20..<30]) + Array(expected[50..<80]))
		runtime.packedClear(array)
		let cleared = Self.liveObjects(&runtime)
		#expect(cleared == base)
	}

	@Test("the elements survive growth, collections and the reuse of freed memory", arguments: HeapMode.allCases, packedWidthCases)
	func survival(mode: HeapMode, testCase: PackedWidthCase) throws {
		var runtime = try makeVMRuntime(mode)
		let native = testCase.native
		let array = makePacked(&runtime, native)
		var generator = SplitMix64(seed: 6)
		var model: [String] = []
		// Long enough to cross from small cells to a large one.
		let count = mode.isStress ? 1500 : 5000
		for _ in 0..<count {
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let sample = try randomSample(&runtime, native, &generator)
			try runtime.packedPush(array, sample.value)
			model.append(sample.expected)
		}
		for _ in 0..<40 {
			// Garbage that takes over freed cells.
			_ = runtime.heap.makeStr("garbage")
			_ = runtime.makePackedArray(element: native, capacity: 100)
			runtime.heap.collect()
		}
		let texts = packedTexts(&runtime, array)
		#expect(texts == model, "seed 6")
	}
}

// MARK: Snapshots

@Suite("Packed array storage: snapshots")
struct PackedArrayStorageSnapshotTests {
	// One array of every type, its first element not at the start of the
	// cell, with a hole at the end.
	private static func populate(_ runtime: inout Runtime) throws -> (arrays: [ObjRef], texts: [[String]]) {
		var arrays: [ObjRef] = []
		var texts: [[String]] = []
		var generator = SplitMix64(seed: 7)
		for testCase in packedWidthCases {
			let array = makePacked(&runtime, testCase.native)
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let incoming = try randomList(&runtime, testCase.native, count: 40, &generator)
			try runtime.packedAssign(array, from: incoming.list)
			for _ in 0..<3 {
				_ = runtime.packedShift(array)
			}
			let sample = try randomSample(&runtime, testCase.native, &generator)
			try runtime.packedStore(sample.value, into: array, at: 45)
			let zero = zeroText(testCase.native)
			arrays.append(array)
			texts.append(Array(incoming.expected.dropFirst(3)) + Array(repeating: zero, count: 8) + [sample.expected])
		}
		return (arrays, texts)
	}

	private static func check(_ runtime: inout Runtime, _ arrays: [ObjRef], _ texts: [[String]]) {
		for (position, array) in arrays.enumerated() {
			let testCase = packedWidthCases[position]
			let isPacked = runtime.heap.isPacked(.object(array))
			let native = runtime.packedElement(of: array)
			let found = packedTexts(&runtime, array)
			#expect(isPacked)
			#expect(native == testCase.native)
			#expect(found == texts[position], "\(testCase.native), seed 7")
		}
	}

	@Test("a snapshot taken over holds the same elements and works on its own", arguments: HeapMode.allCases)
	func adopted(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let baseline = source.captureBaseline()
		let made = try Self.populate(&source)
		Self.check(&source, made.arrays, made.texts)
		let snapshot = try source.captureSnapshot(baseline: baseline)
		let digest = source.stateDigest()

		var copy = try makeVMRuntime(mode)
		let copyBaseline = copy.captureBaseline()
		try copy.adopt(snapshot, baseline: copyBaseline)
		let differing = copy.stateDigest().differingSections(from: digest)
		#expect(differing.isEmpty, "differing sections: \(differing)")
		copy.heap.collect()
		Self.check(&copy, made.arrays, made.texts)

		// The first array is that of int8.
		let first = made.arrays[0]
		try copy.packedPush(first, .int(5))
		_ = copy.packedShift(first)
		let changed = packedTexts(&copy, first)
		#expect(changed == Array(made.texts[0].dropFirst()) + ["5"])
		Self.check(&source, made.arrays, made.texts)
	}

	@Test("a snapshot written as bytes and read back holds the same elements", arguments: HeapMode.allCases)
	func encoded(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let baseline = source.captureBaseline()
		let made = try Self.populate(&source)
		let snapshot = try source.captureSnapshot(baseline: baseline)
		let written = source.encodeSnapshot(snapshot)
		let bytes = try #require(written, "the snapshot has a written form")
		let digest = source.stateDigest()

		var copy = try makeVMRuntime(mode)
		let copyBaseline = copy.captureBaseline()
		let read = decodeBytes(bytes, by: copy, baseline: copyBaseline)
		let decoded = try #require(read, "the bytes are a snapshot")
		try copy.adopt(decoded, baseline: copyBaseline)
		let differing = copy.stateDigest().differingSections(from: digest)
		#expect(differing.isEmpty, "differing sections: \(differing)")
		copy.heap.collect()
		Self.check(&copy, made.arrays, made.texts)
		for array in made.arrays {
			_ = copy.packedPop(array)
		}
		let lengths = made.arrays.map { copy.heap.listCount($0) }
		#expect(lengths == made.texts.map { $0.count - 1 })
	}
}

// MARK: Traps

@Suite("Packed array storage: traps")
struct PackedArrayStorageTrapTests {
	@Test("the variable turns the trap for readers of a packed array on, and 0 or none leaves it off")
	func environmentVariable() async {
		await #expect(processExitsWith: .success) {
			unsetenv(HeapConfiguration.stressEnvironmentVariable)
			setenv(HeapConfiguration.packedTrapEnvironmentVariable, "1", 1)
			precondition(HeapConfiguration.fromEnvironment().trapsPackedReads)
			setenv(HeapConfiguration.packedTrapEnvironmentVariable, "0", 1)
			precondition(!HeapConfiguration.fromEnvironment().trapsPackedReads)
			unsetenv(HeapConfiguration.packedTrapEnvironmentVariable)
			precondition(!HeapConfiguration.fromEnvironment().trapsPackedReads)
			precondition(!HeapConfiguration().trapsPackedReads)
		}
	}

	#if DEBUG
	@Test("with the trap, listSlot of a packed array ends the process")
	func listSlotEndsTheProcess() async {
		await #expect(processExitsWith: .failure) {
			var configuration = HeapConfiguration()
			configuration.trapsPackedReads = true
			configuration.reservedBytes = 64 << 20
			var runtime = try Runtime(configuration: configuration, task: TaskConfiguration())
			let array = runtime.makePackedArray(element: .int)
			_ = runtime.heap.addPermanentRoot(array)
			try runtime.packedPush(array.ref, .int(1))
			_ = runtime.heap.listSlot(array.ref, 0)
		}
	}
	#endif

	@Test("with the trap, the readers meant for packed arrays do not end the process")
	func otherReadersPass() async {
		await #expect(processExitsWith: .success) {
			var configuration = HeapConfiguration()
			configuration.trapsPackedReads = true
			configuration.reservedBytes = 64 << 20
			var runtime = try Runtime(configuration: configuration, task: TaskConfiguration())
			let array = runtime.makePackedArray(element: .int)
			_ = runtime.heap.addPermanentRoot(array)
			try runtime.packedPush(array.ref, .int(1))
			let read = runtime.heap.elementValue(array.ref, 0)
			let plain = runtime.heap.plainSlot(array.ref, 0)
			let slot = runtime.elementSlot(array.ref, 0)
			let popped = runtime.packedPop(array.ref)
			precondition(read == .int(1) && popped == .int(1))
			precondition(plain.isAbsent && slot.isContainer)
		}
	}

	// Writing a value slot over plain bytes must never happen.
	@Test("listPush on a packed array ends the process")
	func listPushEndsTheProcess() async {
		await #expect(processExitsWith: .failure) {
			var configuration = HeapConfiguration()
			configuration.reservedBytes = 64 << 20
			var runtime = try Runtime(configuration: configuration, task: TaskConfiguration())
			let array = runtime.makePackedArray(element: .int)
			_ = runtime.heap.addPermanentRoot(array)
			runtime.listPush(array, .int(1))
		}
	}
}
