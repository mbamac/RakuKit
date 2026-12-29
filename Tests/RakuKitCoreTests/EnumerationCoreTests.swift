// Tests of enumerations as the runtime keeps them: the type and its keys,
// finding a value by identity and by what it holds, the type of the values,
// sealing, copies and mixins, and what survives a collection and a snapshot.
//
// The expected values are the rules of the language written out by hand.
// Every test runs with the plain heap and with the stress heap.

import RakuKitCore
import Testing

// MARK: Helpers

/// A sealed enumeration with the given keys and integer payloads.
private func integerEnumeration(_ runtime: inout Runtime, _ name: String, _ keys: [(String, Int64)]) throws -> TypeID {
	let type = try runtime.declareEnumeration(name: name)
	for (key, payload) in keys {
		_ = try runtime.addEnumerationKey(key, payload: .int(payload), to: type)
	}
	runtime.sealEnumeration(type)
	return type
}

/// The names of the keys in order.
private func keyNames(_ runtime: inout Runtime, _ type: TypeID) -> [String] {
	let count = runtime.enumerationCount(of: type) ?? 0
	var names: [String] = []
	for index in 0..<count {
		let key = runtime.enumerationKey(of: type, at: index)
		names.append(runtime.heap.string(of: key))
	}
	return names
}

/// The position of a value, nil for none.
private func position(_ runtime: inout Runtime, _ value: Value) -> Int? {
	runtime.enumerationPosition(of: value)?.index
}

@Suite("Enumerations: type and keys")
struct EnumerationCoreTests {
	@Test(arguments: HeapMode.allCases)
	func theKeysKeepTheirOrderAndPayloads(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try integerEnumeration(&runtime, "E", [("a", 0), ("b", 1), ("c", 2)])
		let count = runtime.enumerationCount(of: type)
		let names = keyNames(&runtime, type)
		var payloads: [Int64] = []
		var positions: [Int?] = []
		for index in 0..<3 {
			let payload = runtime.enumerationPayload(of: type, at: index)
			payloads.append(payload.intValue)
			let value = runtime.enumerationValue(of: type, at: index)
			positions.append(position(&runtime, value))
		}
		let typeName = runtime.types.name(of: type)
		let found = runtime.findType(named: "E")
		let parent = runtime.findType(named: "Enumeration")
		let enumerationType = try #require(parent)
		let isEnumeration = runtime.types.isSubtype(type, of: enumerationType)
		let isInt = runtime.types.isSubtype(type, of: .int)
		let sealed = runtime.isEnumerationSealed(type)
		#expect(count == 3)
		#expect(names == ["a", "b", "c"])
		#expect(payloads == [0, 1, 2])
		#expect(positions == [0, 1, 2])
		#expect(typeName == "E")
		#expect(found == type)
		#expect(isEnumeration)
		#expect(isInt)
		#expect(sealed)
	}

	@Test(arguments: HeapMode.allCases)
	func aPathIsWhereTheTypeIsFound(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareEnumeration(name: "E", path: "A::E")
		let name = runtime.types.name(of: type)
		let path = runtime.enumerationPath(of: type)
		let byPath = runtime.findType(named: "A::E")
		#expect(name == "E")
		#expect(path == "A::E")
		#expect(byPath == type)
	}

	@Test(arguments: HeapMode.allCases)
	func keysWithEqualPayloadsAreDifferentValues(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try integerEnumeration(&runtime, "E", [("A", 1), ("B", 2), ("C", 2)])
		let second = runtime.enumerationValue(of: type, at: 1)
		let third = runtime.enumerationValue(of: type, at: 2)
		let secondPosition = position(&runtime, second)
		let thirdPosition = position(&runtime, third)
		// Of several keys that hold the same, the last one answers.
		let held = try runtime.enumerationValue(of: type, holding: .int(2))
		#expect(second != third)
		#expect(secondPosition == 1)
		#expect(thirdPosition == 2)
		#expect(held == third)
	}

	@Test(arguments: HeapMode.allCases)
	func aValueIsFoundByItsText(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try integerEnumeration(&runtime, "E", [("a", 1), ("b", 2)])
		let first = runtime.enumerationValue(of: type, at: 0)
		let text = rootedString(&runtime, "1")
		let fromText = try runtime.enumerationValue(of: type, holding: text)
		let fromOwn = try runtime.enumerationValue(of: type, holding: first)
		let byName = runtime.enumerationValue(of: type, named: "a")
		let missing = runtime.enumerationValue(of: type, named: "z")
		#expect(fromText == first)
		#expect(fromOwn == first)
		#expect(byName == first)
		#expect(missing == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func aValueOfAnotherEnumerationStandsForNone(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let one = try integerEnumeration(&runtime, "E", [("a", 1)])
		let other = try integerEnumeration(&runtime, "F", [("b", 1)])
		let foreign = runtime.enumerationValue(of: other, at: 0)
		let held = try runtime.enumerationValue(of: one, holding: foreign)
		#expect(held == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func theFirstPayloadDecidesTheTypeOfTheValues(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareEnumeration(name: "E")
		let text = rootedString(&runtime, "x")
		_ = try runtime.addEnumerationKey("a", payload: text, to: type)
		let isString = runtime.types.isSubtype(type, of: .str)
		let isInt = runtime.types.isSubtype(type, of: .int)
		let fault = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
			_ = try inner.addEnumerationKey("b", payload: .int(1), to: type)
		}
		#expect(isString)
		#expect(!isInt)
		#expect(fault?.typeName == "X::Comp::TypeCheck")
	}

	@Test(arguments: HeapMode.allCases)
	func aDeclaredTypeIsAskedFromTheFirstKeyOn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareEnumeration(name: "E", base: .int, fixesBase: true)
		let text = rootedString(&runtime, "x")
		let fault = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
			_ = try inner.addEnumerationKey("a", payload: text, to: type)
		}
		let count = runtime.enumerationCount(of: type)
		#expect(fault?.typeName == "X::Comp::TypeCheck")
		#expect(count == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func aSealedEnumerationTakesNoKey(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try integerEnumeration(&runtime, "E", [("a", 1)])
		let fault = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
			_ = try inner.addEnumerationKey("b", payload: .int(2), to: type)
		}
		let count = runtime.enumerationCount(of: type)
		#expect(fault != nil)
		#expect(count == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func typeObjectsAndOtherValuesHaveNoPosition(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try integerEnumeration(&runtime, "E", [("a", 1)])
		let typeObject = typeValue(&runtime, type)
		let ofType = position(&runtime, typeObject)
		let ofNumber = position(&runtime, .int(1))
		let isValue = runtime.isEnumerationValue(typeObject)
		#expect(ofType == nil)
		#expect(ofNumber == nil)
		#expect(!isValue)
	}

	@Test(arguments: HeapMode.allCases)
	func theListOfADeclarationBecomesNamesAndValues(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let single = rootedString(&runtime, "only")
		let entries = keepValue(&runtime, try runtime.enumerationEntries(of: single))
		let count = runtime.heap.listCount(entries.ref)
		let name = runtime.heap.listSlot(entries.ref, 0)
		let text = runtime.heap.string(of: runtime.heap.decont(name))
		#expect(count == 2)
		#expect(text == "only")
	}

	// MARK: Mixins and copies

	@Test(arguments: HeapMode.allCases)
	func doesChangesTheOneObjectOfAKey(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try integerEnumeration(&runtime, "E", [("a", 1), ("b", 2)])
		let role = runtime.declareRole(name: "R")
		let mixin = try runtime.mixinType(base: type, roles: [role])
		runtime.composeClass(mixin)
		let value = runtime.enumerationValue(of: type, at: 1)
		let changed = keepValue(&runtime, try runtime.applyMixin(value, type: mixin, inPlace: true))
		let held = runtime.enumerationValue(of: type, at: 1)
		let heldType = runtime.heap.typeID(of: held)
		let place = position(&runtime, held)
		#expect(changed == held)
		#expect(heldType == mixin)
		#expect(place == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func aCopyWithARoleSaysWhichOfTwoEqualKeysItIs(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try integerEnumeration(&runtime, "E", [("A", 1), ("B", 2), ("C", 2)])
		let role = runtime.declareRole(name: "R")
		let mixin = try runtime.mixinType(base: type, roles: [role])
		runtime.composeClass(mixin)
		let third = runtime.enumerationValue(of: type, at: 2)
		let copy = keepValue(&runtime, try runtime.applyMixin(third, type: mixin, inPlace: false))
		let place = position(&runtime, copy)
		let original = runtime.enumerationValue(of: type, at: 2)
		let originalType = runtime.heap.typeID(of: original)
		#expect(copy != original)
		#expect(place == 2)
		#expect(originalType == type)
	}

	// MARK: Mixing an enumeration into an object

	@Test(arguments: HeapMode.allCases)
	func aMixedInKeyAnswersForItself(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try integerEnumeration(&runtime, "E", [("a", 0), ("b", 1)])
		let wanted = runtime.enumerationValue(of: type, at: 1)
		let result = try runtime.mixInEnumeration(.int(3), wanted, inPlace: false)
		let made = try #require(result)
		let mixed = keepValue(&runtime, made)
		let holds = methodOutcome(&runtime, "E", on: mixed)
		let isB = methodOutcome(&runtime, "b", on: mixed)
		let isA = methodOutcome(&runtime, "a", on: mixed)
		let asked = try runtime.mixedEnumerationValue(of: mixed, in: type)
		let place = position(&runtime, mixed)
		#expect(holds.returned == wanted)
		#expect(isB.returned == .bool(true))
		#expect(isA.returned == .bool(false))
		#expect(asked == wanted)
		// The object is no value of the enumeration.
		#expect(place == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func aMixedInEnumerationStartsOutAsItsTypeObject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try integerEnumeration(&runtime, "E", [("a", 0)])
		let whole = typeValue(&runtime, type)
		let result = try runtime.mixInEnumeration(.int(3), whole, inPlace: false)
		let made = try #require(result)
		let mixed = keepValue(&runtime, made)
		let asked = try runtime.mixedEnumerationValue(of: mixed, in: type)
		let plain = try runtime.mixedEnumerationValue(of: .int(3), in: type)
		#expect(asked == whole)
		#expect(plain == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func onlyEnumerationsAreMixedInThisWay(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let none = try runtime.mixInEnumeration(.int(3), .int(4), inPlace: false)
		#expect(none == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func aKeyIsNotMixedIntoATypeObject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try integerEnumeration(&runtime, "E", [("a", 0)])
		let base = try composedClass(&runtime, "A")
		let value = runtime.enumerationValue(of: type, at: 0)
		let target = typeValue(&runtime, base)
		let fault = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
			_ = try inner.mixInEnumeration(target, value, inPlace: false)
		}
		#expect(fault?.typeName == "X::Mixin::NotComposable")
	}

	// MARK: Collection and snapshot

	@Test(arguments: HeapMode.allCases)
	func theValuesNeedNoRootsOfTheirOwn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let keys: [(String, Int64)] = (0..<60).map { (index: Int) -> (String, Int64) in ("key\(index)", Int64(index)) }
		let type = try integerEnumeration(&runtime, "E", keys)
		_ = rootedString(&runtime, "after")
		let names = keyNames(&runtime, type)
		var positions: [Int?] = []
		for index in 0..<keys.count {
			let value = runtime.enumerationValue(of: type, at: index)
			positions.append(position(&runtime, value))
		}
		#expect(names == keys.map { $0.0 })
		#expect(positions == (0..<keys.count).map { Optional($0) })
	}

	@Test(arguments: HeapMode.allCases)
	func aSnapshotCarriesAnEnumeration(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let sourceBaseline = source.captureBaseline()
		let type = try integerEnumeration(&source, "E", [("a", 1), ("b", 2), ("c", 2)])
		let snapshot = try source.captureSnapshot(baseline: sourceBaseline)
		var copy = try makeVMRuntime(mode)
		let copyBaseline = copy.captureBaseline()
		try copy.adopt(snapshot, baseline: copyBaseline)
		let found = copy.findType(named: "E")
		let names = keyNames(&copy, type)
		let second = copy.enumerationValue(of: type, at: 2)
		let place = position(&copy, second)
		let sealed = copy.isEnumerationSealed(type)
		#expect(found == type)
		#expect(names == ["a", "b", "c"])
		#expect(place == 2)
		#expect(sealed)
	}
}
