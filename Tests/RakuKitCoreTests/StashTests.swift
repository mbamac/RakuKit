// Tests of `Stash`, what a package holds as a value: one object per package,
// its keys with the sigil of what they name, the very containers of the
// package variables as its slots, the types declared inside the package
// under their short names, and the method `WHO` that gives it.
//
// The `Stash` and what it holds are kept alive by the runtime, so every test
// runs in both heap modes.

import RakuKitCore
import Testing

// The value of a key of a `Stash`, or `nil` when it has none.
private func slot(_ runtime: inout Runtime, _ stash: Value, _ key: String) -> Value? {
	let found = runtime.hashFind(stash.ref, key)
	return found.isAbsent ? nil : found
}

@Suite("Stash: the table of a package")
struct StashTests {
	@Test(arguments: HeapMode.allCases)
	func thereIsOneStashForEveryPackage(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = runtime.stash(ofPackage: "A")
		let second = runtime.stash(ofPackage: "A")
		let other = runtime.stash(ofPackage: "B")
		let name = runtime.typeName(of: first)
		let isHash = runtime.heap.isHash(first)
		#expect(first == second)
		#expect(first != other)
		#expect(name == "Stash")
		#expect(isHash)
	}

	@Test(arguments: HeapMode.allCases)
	func stashIsAKindOfHash(mode: HeapMode) throws {
		let runtime = try makeVMRuntime(mode)
		let found = runtime.findType(named: "Stash")
		let type = try #require(found)
		let mro = runtime.types.mro(of: type)
		#expect(mro.first == type)
		#expect(mro.contains(.hash))
	}

	@Test(arguments: HeapMode.allCases)
	func aPackageWithNothingInItHasAnEmptyStash(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let stash = runtime.stash(ofPackage: "Nothing")
		let count = runtime.heap.hashCount(stash.ref)
		#expect(count == 0)
	}

	@Test(arguments: HeapMode.allCases)
	func theKeysAreTheNamesWithTheirSigilAndTheSlotsAreTheContainers(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let scalar = runtime.globalVariable("$A::x")
		let array = runtime.globalVariable("@A::list")
		let table = runtime.globalVariable("%A::table")
		let routine = runtime.globalVariable("&A::f")
		let stash = runtime.stash(ofPackage: "A")
		let ofScalar = slot(&runtime, stash, "$x")
		let ofArray = slot(&runtime, stash, "@list")
		let ofTable = slot(&runtime, stash, "%table")
		let ofRoutine = slot(&runtime, stash, "&f")
		let bare = slot(&runtime, stash, "x")
		#expect(ofScalar == scalar)
		#expect(ofArray == array)
		#expect(ofTable == table)
		#expect(ofRoutine == routine)
		// A variable is not found without its sigil.
		#expect(bare == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func aVariableOfAPackageInsideThePackageBelongsToTheInnerOne(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let inner = runtime.globalVariable("$A::B::y")
		let outerStash = runtime.stash(ofPackage: "A")
		let innerStash = runtime.stash(ofPackage: "A::B")
		let inOuterByLongName = slot(&runtime, outerStash, "$B::y")
		let inOuterByShortName = slot(&runtime, outerStash, "$y")
		let inInner = slot(&runtime, innerStash, "$y")
		#expect(inOuterByLongName == nil)
		#expect(inOuterByShortName == nil)
		#expect(inInner == inner)
	}

	@Test(arguments: HeapMode.allCases)
	func aPackageWhoseNameOnlyStartsWithTheNameIsAnotherPackage(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		_ = runtime.globalVariable("$Ab::x")
		let stash = runtime.stash(ofPackage: "A")
		let found = slot(&runtime, stash, "$x")
		#expect(found == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func aTypeDeclaredInsideThePackageIsThereUnderItsShortName(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A::Inner")
		runtime.composeClass(type)
		let stash = runtime.stash(ofPackage: "A")
		let found = try #require(slot(&runtime, stash, "Inner"))
		let typeObject = Value.object(runtime.types.typeObject(of: type))
		#expect(found == typeObject)
	}

	@Test(arguments: HeapMode.allCases)
	func askingAgainBringsTheSameStashUpToWhatThePackageHoldsNow(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = runtime.stash(ofPackage: "A")
		let late = runtime.globalVariable("$A::late")
		let second = runtime.stash(ofPackage: "A")
		let found = slot(&runtime, second, "$late")
		#expect(first == second)
		#expect(found == late)
	}

	@Test(arguments: HeapMode.allCases)
	func theMethodWhoGivesTheStashOfTheTypeOfTheInvocant(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		runtime.composeClass(type)
		_ = runtime.globalVariable("$A::x")
		let typeObject = Value.object(runtime.types.typeObject(of: type))
		let ofType = try invokeMethod(&runtime, "WHO", on: typeObject)
		let ofInt = try invokeMethod(&runtime, "WHO", on: .int(5))
		let expected = runtime.stash(ofPackage: "A")
		let expectedInt = runtime.stash(ofPackage: "Int")
		let found = slot(&runtime, ofType, "$x")
		#expect(ofType == expected)
		#expect(ofInt == expectedInt)
		#expect(found != nil)
	}
}

@Suite("Whatever: the star as a value")
struct WhateverInstanceTests {
	@Test(arguments: HeapMode.allCases)
	func theStarIsADefinedInstanceAndTheTypeObjectIsNot(mode: HeapMode) throws {
		let runtime = try makeVMRuntime(mode)
		let star = Value.object(runtime.core.whateverInstance)
		let typeObject = Value.object(runtime.types.typeObject(of: .whatever))
		let starDefined = runtime.heap.isDefined(star)
		let typeDefined = runtime.heap.isDefined(typeObject)
		let starName = runtime.typeName(of: star)
		let starType = runtime.heap.typeID(of: star)
		#expect(starDefined)
		#expect(!typeDefined)
		#expect(starName == "Whatever")
		#expect(starType == .whatever)
		#expect(star != typeObject)
	}

	@Test(arguments: HeapMode.allCases)
	func theStarShowsAsItIsWrittenAndTheTypeObjectAsATypeObject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let star = Value.object(runtime.core.whateverInstance)
		let typeObject = Value.object(runtime.types.typeObject(of: .whatever))
		let gist = try invokeMethod(&runtime, "gist", on: star)
		let raku = try invokeMethod(&runtime, "raku", on: star)
		let text = try invokeMethod(&runtime, "Str", on: star)
		let typeGist = try invokeMethod(&runtime, "gist", on: typeObject)
		let typeRaku = try invokeMethod(&runtime, "raku", on: typeObject)
		let typeText = try invokeMethod(&runtime, "Str", on: typeObject)
		var shown: [String] = []
		for value in [gist, raku, text, typeGist, typeRaku, typeText] {
			shown.append(textOf(&runtime, value))
		}
		#expect(shown == ["*", "*", "*", "(Whatever)", "Whatever", ""])
	}
}
