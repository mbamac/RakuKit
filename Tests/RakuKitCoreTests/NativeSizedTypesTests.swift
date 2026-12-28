// Tests of the native types with a size: what a store into a variable of such
// a type keeps, the ends of what a store takes, the names the types are
// defined under and the names of native types that stand for one type.
//
// Expected values are the two's-complement words of the widths; the table of
// the cases does not call the code under test to make them.

import RakuKitCore
import Testing

private func makeRuntime(_ mode: HeapMode) throws -> Runtime {
	var task = TaskConfiguration()
	task.registerCapacity = 1 << 14
	task.frameCapacity = 1 << 10
	task.backtrackCapacity = 1 << 10
	return try Runtime(configuration: mode.configuration, task: task)
}

/// A store: the type of the variable, the number stored (as a decimal
/// string, so that numbers above 64 bits can be written), and what the
/// variable holds afterwards, or `nil` when the store is refused.
struct StoreCase: Sendable, CustomTestStringConvertible {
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

let storeCases: [StoreCase] = [
	// A value in range is kept as it is.
	StoreCase(.int8, "127", "127"), StoreCase(.int8, "-128", "-128"),
	StoreCase(.uint8, "255", "255"), StoreCase(.uint8, "0", "0"),
	StoreCase(.int16, "32767", "32767"), StoreCase(.int16, "-32768", "-32768"),
	StoreCase(.uint16, "65535", "65535"),
	StoreCase(.int32, "2147483647", "2147483647"), StoreCase(.int32, "-2147483648", "-2147483648"),
	StoreCase(.uint32, "4294967295", "4294967295"),
	StoreCase(.uint64, "18446744073709551615", "18446744073709551615"),
	StoreCase(.uint64, "9223372036854775808", "9223372036854775808"),
	StoreCase(.uint64, "9223372036854775807", "9223372036854775807"),
	StoreCase(.int, "-9223372036854775808", "-9223372036854775808"),
	// A value beyond the width wraps around.
	StoreCase(.int8, "128", "-128"), StoreCase(.int8, "131", "-125"), StoreCase(.int8, "-129", "127"),
	StoreCase(.int8, "300", "44"), StoreCase(.int8, "255", "-1"),
	StoreCase(.uint8, "256", "0"), StoreCase(.uint8, "-1", "255"), StoreCase(.uint8, "300", "44"),
	StoreCase(.int16, "32768", "-32768"), StoreCase(.int16, "40000", "-25536"),
	StoreCase(.uint16, "65536", "0"), StoreCase(.uint16, "65537", "1"), StoreCase(.uint16, "-1", "65535"),
	StoreCase(.int32, "2147483648", "-2147483648"), StoreCase(.int32, "3000000000", "-1294967296"),
	StoreCase(.uint32, "4294967296", "0"), StoreCase(.uint32, "4294967297", "1"), StoreCase(.uint32, "-1", "4294967295"),
	StoreCase(.uint64, "-1", "18446744073709551615"), StoreCase(.uint64, "-9223372036854775808", "9223372036854775808"),
	// A value that is not a 64-bit word is refused, with a sign or without.
	StoreCase(.int, "9223372036854775808", nil), StoreCase(.int, "-9223372036854775809", nil),
	StoreCase(.int8, "18446744073709551616", nil), StoreCase(.uint8, "-9223372036854775809", nil),
	StoreCase(.uint64, "18446744073709551616", nil), StoreCase(.uint64, "-9223372036854775809", nil),
	StoreCase(.int32, "340282366920938463463374607431768211456", nil),
]

@Suite("Native types with a size")
struct NativeSizedTypesTests {
	@Test("a store into a variable of the type keeps the value cut down to the width, or is refused", arguments: HeapMode.allCases, storeCases)
	func store(mode: HeapMode, testCase: StoreCase) throws {
		var runtime = try makeRuntime(mode)
		let descriptor = runtime.makeNativeDescriptor(testCase.native, name: "$n")
		keepAlive(&runtime.heap, descriptor)
		let scalar = runtime.makeScalar(descriptor: descriptor)
		_ = runtime.heap.addPermanentRoot(scalar)
		let made = runtime.makeInt(decimal: testCase.stored)
		let number = try #require(made)
		_ = runtime.heap.addPermanentRoot(number)
		var raised = false
		do {
			try runtime.assign(number, to: scalar)
		} catch {
			raised = true
		}
		guard let expected = testCase.kept else {
			#expect(raised, "\(testCase.testDescription) was taken")
			return
		}
		#expect(!raised, "\(testCase.testDescription) was refused")
		let held = runtime.heap.decont(scalar)
		let text = runtime.intDecimalString(held)
		#expect(text == expected, "\(testCase.testDescription)")
	}

	@Test("a refused store leaves the old value", arguments: HeapMode.allCases)
	func refusedStoreKeepsTheValue(mode: HeapMode) throws {
		var runtime = try makeRuntime(mode)
		let descriptor = runtime.makeNativeDescriptor(.uint8, name: "$n")
		keepAlive(&runtime.heap, descriptor)
		let scalar = runtime.makeScalar(descriptor: descriptor)
		_ = runtime.heap.addPermanentRoot(scalar)
		try runtime.assign(.int(7), to: scalar)
		let madeHuge = runtime.makeInt(decimal: "18446744073709551616")
		let huge = try #require(madeHuge)
		_ = runtime.heap.addPermanentRoot(huge)
		var raised = false
		do {
			try runtime.assign(huge, to: scalar)
		} catch {
			raised = true
		}
		#expect(raised)
		let held = runtime.heap.decont(scalar)
		#expect(held == .int(7))
	}

	@Test("a store into a variable of the single-precision type rounds to a float", arguments: HeapMode.allCases, [
		(0.1, 0.10000000149011612), (1e40, Double.infinity), (3.0 / 7.0, 0.4285714328289032), (0.5, 0.5), (-2.0, -2.0),
	])
	func singlePrecision(mode: HeapMode, pair: (Double, Double)) throws {
		var runtime = try makeRuntime(mode)
		let descriptor = runtime.makeNativeDescriptor(.num32, name: "$n")
		keepAlive(&runtime.heap, descriptor)
		let scalar = runtime.makeScalar(descriptor: descriptor)
		_ = runtime.heap.addPermanentRoot(scalar)
		try runtime.assign(.num(pair.0), to: scalar)
		let held = runtime.heap.decont(scalar)
		#expect(held.isNum)
		#expect(held.numValue == pair.1, "\(pair.0)")
	}

	@Test("a store of a number that is not an integer into an integer variable of a size is refused", arguments: HeapMode.allCases)
	func notAnInteger(mode: HeapMode) throws {
		var runtime = try makeRuntime(mode)
		let descriptor = runtime.makeNativeDescriptor(.int16, name: "$n")
		keepAlive(&runtime.heap, descriptor)
		let scalar = runtime.makeScalar(descriptor: descriptor)
		_ = runtime.heap.addPermanentRoot(scalar)
		var raised = false
		do {
			try runtime.assign(.num(1.5), to: scalar)
		} catch {
			raised = true
		}
		#expect(raised)
	}

	@Test("the variable of a size does not take a plain integer variable's shortcut: two widths side by side keep their own", arguments: HeapMode.allCases)
	func widthsAreIndependent(mode: HeapMode) throws {
		var runtime = try makeRuntime(mode)
		let narrow = runtime.makeNativeDescriptor(.int8, name: "$a")
		keepAlive(&runtime.heap, narrow)
		let wide = runtime.makeNativeDescriptor(.int, name: "$b")
		keepAlive(&runtime.heap, wide)
		let first = runtime.makeScalar(descriptor: narrow)
		_ = runtime.heap.addPermanentRoot(first)
		let second = runtime.makeScalar(descriptor: wide)
		_ = runtime.heap.addPermanentRoot(second)
		try runtime.assign(.int(200), to: first)
		try runtime.assign(.int(200), to: second)
		let narrowHeld = runtime.heap.decont(first)
		let wideHeld = runtime.heap.decont(second)
		#expect(narrowHeld == .int(-56))
		#expect(wideHeld == .int(200))
	}

	// MARK: Names

	@Test("the native types are defined as types of their own in a row, each under the type of its values", arguments: HeapMode.allCases)
	func typesAreDefined(mode: HeapMode) throws {
		let runtime = try makeRuntime(mode)
		let names = Runtime.nativeTypeNames.map(\.name)
		#expect(names == [
			"int", "int8", "int16", "int32", "int64", "uint", "uint8", "uint16", "uint32", "uint64",
			"byte", "num", "num32", "num64", "str",
		])
		// The first of them stands behind the types with fixed numbers; the
		// others follow it, wherever later types of the core are defined.
		let firstFound = runtime.findType(named: names[0])
		let first = try #require(firstFound)
		#expect(first.raw > TypeID.submethod.raw)
		for (index, entry) in Runtime.nativeTypeNames.enumerated() {
			let found = runtime.findType(named: entry.name)
			let id = try #require(found, "\(entry.name)")
			#expect(id.raw == first.raw + UInt32(index), "\(entry.name)")
			let parents = runtime.types.parents(of: id)
			let name = runtime.types.name(of: id)
			#expect(parents == [entry.parent], "\(entry.name)")
			#expect(name == entry.name)
		}
	}

	@Test("a native type is no type of any value, so a plain integer does not belong to it", arguments: HeapMode.allCases)
	func noValueHasTheType(mode: HeapMode) throws {
		let runtime = try makeRuntime(mode)
		let found = runtime.findType(named: "int8")
		let int8 = try #require(found)
		let typeOfFive = runtime.heap.typeID(of: .int(5))
		let below = runtime.typeConforms(int8, to: .int)
		let above = runtime.typeConforms(.int, to: int8)
		#expect(typeOfFive != int8)
		#expect(below)
		#expect(!above)
	}

	@Test("several names stand for one native type", arguments: [
		("int", ParameterInfo.Native.int), ("int64", .int), ("num", .num), ("num64", .num), ("str", .str),
		("int8", .int8), ("int16", .int16), ("int32", .int32),
		("uint8", .uint8), ("byte", .uint8), ("uint16", .uint16), ("uint32", .uint32),
		("uint64", .uint64), ("uint", .uint64), ("num32", .num32),
	])
	func aliases(name: String, native: ParameterInfo.Native) {
		#expect(ParameterInfo.Native(named: name) == native, "\(name)")
	}

	@Test("a name that is no native type is nothing", arguments: ["Int", "int128", "uint128", "bit", "num16", "", "INT"])
	func notNative(name: String) {
		#expect(ParameterInfo.Native(named: name) == nil, "\(name)")
	}

	@Test("the kind of a native type is the type of its values, and only the sized types are cut down", arguments: [
		(ParameterInfo.Native.int, ParameterInfo.Native.int, false), (.int8, .int, true), (.int16, .int, true),
		(.int32, .int, true), (.uint8, .int, true), (.uint16, .int, true), (.uint32, .int, true), (.uint64, .int, true),
		(.num, .num, false), (.num32, .num, true), (.str, .str, false), (.none, .none, false),
	])
	func kinds(native: ParameterInfo.Native, kind: ParameterInfo.Native, sized: Bool) {
		#expect(native.kind == kind, "\(native)")
		#expect(native.isSized == sized, "\(native)")
	}

	@Test("a native type with a size cannot be instantiated", arguments: HeapMode.allCases)
	func cannotInstantiate(mode: HeapMode) throws {
		var runtime = try makeRuntime(mode)
		let found = runtime.findType(named: "int8")
		let int8 = try #require(found)
		let object = Value.object(runtime.types.typeObject(of: int8))
		let name = runtime.symbols.intern("new")
		var raised = false
		do {
			_ = try runtime.callMethod(name, on: object)
		} catch {
			raised = true
		}
		#expect(raised)
	}
}
