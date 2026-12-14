// Tests of what a variable asks about the values it takes beyond their type
// (`:D` and `:U`), of the default value of scalars, arrays and hashes, and of
// a list assignment whose source has no end.

import RakuKitCore
import Testing

// MARK: Support

// A scalar of a descriptor made with the given constraint and definedness. It
// starts with the type object of the constraint, which a `:D` variable would
// not take; that value is only the default.
private func makeVariable(
	_ runtime: inout Runtime,
	constraint: TypeID,
	definedness: ParameterInfo.Definedness
) -> (descriptor: ObjRef, scalar: Value) {
	let typeObject = Value.object(runtime.types.typeObject(of: constraint))
	let descriptor = runtime.makeDescriptor(constraint: constraint, defaultValue: typeObject, name: "$x", definedness: definedness)
	keepAlive(&runtime.heap, descriptor)
	let scalar = runtime.makeScalar(descriptor: descriptor)
	keepValue(&runtime, scalar)
	return (descriptor, scalar)
}

// Assigns and reports the failure, if any, with what the variable holds after
// it.
private func tryAssign(_ runtime: inout Runtime, _ value: Value, to target: Value) -> InternalFault? {
	do throws(Raise) {
		try runtime.assign(value, to: target)
		return nil
	} catch {
		return runtime.takeFault()
	}
}

private func descriptorFlags(_ runtime: inout Runtime, _ descriptor: ObjRef) -> DescriptorFlags {
	DescriptorFlags(rawValue: runtime.heap.aux(of: descriptor))
}

// MARK: Definedness

@Suite("Variables: the definedness a descriptor asks for")
struct VariableDefinednessTests {
	@Test(arguments: HeapMode.allCases)
	func aDefiniteVariableTakesAnInstanceAndRefusesATypeObject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let variable = makeVariable(&runtime, constraint: .int, definedness: .defined)
		let intObject = Value.object(runtime.types.typeObject(of: .int))
		let accepted = tryAssign(&runtime, .int(5), to: variable.scalar)
		let refused = tryAssign(&runtime, intObject, to: variable.scalar)
		let content = runtime.heap.decont(variable.scalar)
		#expect(accepted == nil)
		#expect(refused?.code == .typeCheckFailed)
		#expect(refused?.typeName == "X::TypeCheck::Assignment")
		#expect(refused?.message.contains("Int:D") == true)
		#expect(content == .int(5))
	}

	@Test(arguments: HeapMode.allCases)
	func aDefiniteVariableWhoseDefaultIsNotDefinedRefusesNil(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let variable = makeVariable(&runtime, constraint: .int, definedness: .defined)
		let nothing = runtime.nilValue
		_ = tryAssign(&runtime, .int(5), to: variable.scalar)
		let refused = tryAssign(&runtime, nothing, to: variable.scalar)
		let content = runtime.heap.decont(variable.scalar)
		#expect(refused?.code == .typeCheckFailed)
		#expect(refused?.typeName == "X::TypeCheck::Assignment")
		#expect(content == .int(5))
	}

	@Test(arguments: HeapMode.allCases)
	func aDefiniteVariableWithADefinedDefaultTakesNilAsTheDefault(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let variable = makeVariable(&runtime, constraint: .int, definedness: .defined)
		let nothing = runtime.nilValue
		try runtime.setDefault(of: variable.scalar, to: .int(0))
		let atStart = runtime.heap.decont(variable.scalar)
		_ = tryAssign(&runtime, .int(5), to: variable.scalar)
		let refused = tryAssign(&runtime, nothing, to: variable.scalar)
		let content = runtime.heap.decont(variable.scalar)
		#expect(atStart == .int(0))
		#expect(refused == nil)
		#expect(content == .int(0))
	}

	@Test(arguments: HeapMode.allCases)
	func anUndefiniteVariableTakesATypeObjectAndRefusesAnInstance(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let variable = makeVariable(&runtime, constraint: .int, definedness: .undefined)
		let intObject = Value.object(runtime.types.typeObject(of: .int))
		let refused = tryAssign(&runtime, .int(5), to: variable.scalar)
		let accepted = tryAssign(&runtime, intObject, to: variable.scalar)
		let content = runtime.heap.decont(variable.scalar)
		#expect(refused?.code == .typeCheckFailed)
		#expect(refused?.typeName == "X::TypeCheck::Assignment")
		#expect(refused?.message.contains("Int:U") == true)
		#expect(accepted == nil)
		#expect(content == intObject)
	}

	@Test(arguments: HeapMode.allCases)
	func aVariableOfMuThatAsksForAnInstanceIsNotUnconstrained(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let definite = makeVariable(&runtime, constraint: .mu, definedness: .defined)
		let undefinite = makeVariable(&runtime, constraint: .mu, definedness: .undefined)
		let plain = makeVariable(&runtime, constraint: .mu, definedness: .any)
		let definiteFlags = descriptorFlags(&runtime, definite.descriptor)
		let undefiniteFlags = descriptorFlags(&runtime, undefinite.descriptor)
		let plainFlags = descriptorFlags(&runtime, plain.descriptor)
		#expect(definiteFlags.contains(.definite))
		#expect(!definiteFlags.contains(.unconstrained))
		#expect(undefiniteFlags.contains(.undefinite))
		#expect(!undefiniteFlags.contains(.unconstrained))
		#expect(plainFlags.contains(.unconstrained))
		#expect(!plainFlags.contains(.definite))
		#expect(!plainFlags.contains(.undefinite))
	}

	@Test(arguments: HeapMode.allCases)
	func aVariableOfMuThatAsksForAnInstanceStillChecksTheAssignment(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let variable = makeVariable(&runtime, constraint: .mu, definedness: .defined)
		let intObject = Value.object(runtime.types.typeObject(of: .int))
		let refused = tryAssign(&runtime, intObject, to: variable.scalar)
		let accepted = tryAssign(&runtime, .int(3), to: variable.scalar)
		let content = runtime.heap.decont(variable.scalar)
		#expect(refused?.code == .typeCheckFailed)
		#expect(accepted == nil)
		#expect(content == .int(3))
	}
}

// MARK: Defaults

// `(target, default) -> variable-default(target, default)`.
private func assembleVariableDefault(_ runtime: inout Runtime) throws -> Value {
	try assembleRoutineCall(&runtime, Runtime.variableDefaultRoutineName, argumentCount: 2)
}

@Suite("Variables: the default of a variable")
struct VariableDefaultTests {
	@Test(arguments: HeapMode.allCases)
	func aScalarGoesBackToItsDefaultWhenNilIsAssigned(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let scalar = try makeContainer(&runtime, holding: .int(9))
		let nothing = runtime.nilValue
		try runtime.setDefault(of: scalar, to: .int(3))
		let atStart = runtime.heap.decont(scalar)
		_ = tryAssign(&runtime, .int(9), to: scalar)
		let changed = runtime.heap.decont(scalar)
		_ = tryAssign(&runtime, nothing, to: scalar)
		let content = runtime.heap.decont(scalar)
		#expect(atStart == .int(3))
		#expect(changed == .int(9))
		#expect(content == .int(3))
	}

	@Test(arguments: HeapMode.allCases)
	func anArrayElementThatDoesNotExistReadsAsTheDefault(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = runtime.makeArray()
		keepAlive(&runtime.heap, array.ref)
		try runtime.arrayPush(array, .int(1))
		try runtime.setDefault(of: array, to: .int(7))
		let read = try assembleRoutineCall(&runtime, "postcircumfix:<[ ]>", argumentCount: 2)
		let outcome = runCodeKeepingResult(&runtime, read, [array, .int(5)])
		let element = try #require(outcome.returned)
		let content = runtime.heap.decont(element)
		let count = runtime.heap.listCount(array.ref)
		#expect(content == .int(7))
		#expect(count == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func nilAssignedToAnArrayElementStoresTheDefault(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = runtime.makeArray()
		keepAlive(&runtime.heap, array.ref)
		let nothing = runtime.nilValue
		try runtime.setDefault(of: array, to: .int(7))
		try runtime.arrayPush(array, nothing)
		try runtime.arrayPush(array, .int(2))
		let first = runtime.heap.decont(runtime.heap.listSlot(array.ref, 0))
		let second = runtime.heap.decont(runtime.heap.listSlot(array.ref, 1))
		#expect(first == .int(7))
		#expect(second == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func theElementsAnArrayAlreadyHasKeepTheDefaultTheyWereMadeWith(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = runtime.makeArray()
		keepAlive(&runtime.heap, array.ref)
		let nothing = runtime.nilValue
		try runtime.arrayPush(array, .int(1))
		let old = runtime.heap.listSlot(array.ref, 0)
		try runtime.setDefault(of: array, to: .int(7))
		let before = runtime.heap.decont(old)
		_ = tryAssign(&runtime, nothing, to: old)
		let after = runtime.heap.decont(old)
		#expect(before == .int(1))
		#expect(after != .int(7))
	}

	@Test(arguments: HeapMode.allCases)
	func aHashKeyThatDoesNotExistReadsAsTheDefault(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = runtime.makeHash()
		keepAlive(&runtime.heap, hash.ref)
		try runtime.hashStore(hash.ref, key: "a", .int(1))
		try runtime.setDefault(of: hash, to: .int(7))
		// The runtime of these tests has no subscript routine for hashes, so the
		// default is read where a subscript would take it from: the descriptor
		// of the values, and a key that is not there stays absent.
		let descriptor = runtime.heap.field(hash.ref, HashLayout.descriptor)
		let content = runtime.heap.field(descriptor.ref, DescriptorLayout.defaultValue)
		let missing = runtime.hashFind(hash.ref, "missing")
		let count = runtime.heap.hashCount(hash.ref)
		#expect(content == .int(7))
		#expect(missing.isAbsent)
		#expect(count == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func nilAssignedToAHashValueStoresTheDefault(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let hash = runtime.makeHash()
		keepAlive(&runtime.heap, hash.ref)
		let nothing = runtime.nilValue
		try runtime.setDefault(of: hash, to: .int(7))
		try runtime.hashStore(hash.ref, key: "k", nothing)
		let found = runtime.hashFind(hash.ref, "k")
		let content = runtime.heap.decont(found)
		#expect(content == .int(7))
	}

	@Test(arguments: HeapMode.allCases)
	func theDefaultOfAContainerIsItsContentNotTheContainerItIsGivenIn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = runtime.makeArray()
		keepAlive(&runtime.heap, array.ref)
		let holder = try makeContainer(&runtime, holding: .int(7))
		try runtime.setDefault(of: array, to: holder)
		try runtime.assign(.int(8), to: holder)
		let read = try assembleRoutineCall(&runtime, "postcircumfix:<[ ]>", argumentCount: 2)
		let outcome = runCodeKeepingResult(&runtime, read, [array, .int(0)])
		let element = try #require(outcome.returned)
		let content = runtime.heap.decont(element)
		#expect(content == .int(7))
	}

	@Test(arguments: HeapMode.allCases)
	func theRoutineBehindIsDefaultGivesADefaultToArraysAndHashesToo(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = runtime.makeArray()
		keepAlive(&runtime.heap, array.ref)
		let hash = runtime.makeHash()
		keepAlive(&runtime.heap, hash.ref)
		let setter = try assembleVariableDefault(&runtime)
		let forArray = runCodeKeepingResult(&runtime, setter, [array, .int(4)])
		let forHash = runCodeKeepingResult(&runtime, setter, [hash, .int(5)])
		let nothing = runtime.nilValue
		try runtime.arrayPush(array, nothing)
		try runtime.hashStore(hash.ref, key: "k", nothing)
		let element = runtime.heap.decont(runtime.heap.listSlot(array.ref, 0))
		let value = runtime.heap.decont(runtime.hashFind(hash.ref, "k"))
		#expect(forArray.returned == array)
		#expect(forHash.returned == hash)
		#expect(element == .int(4))
		#expect(value == .int(5))
	}

	@Test(arguments: HeapMode.allCases)
	func somethingThatIsNotAVariableCannotGetADefault(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var fault: InternalFault?
		do throws(Raise) {
			try runtime.setDefault(of: .int(5), to: .int(1))
		} catch {
			fault = runtime.takeFault()
		}
		#expect(fault?.typeName == "X::AdHoc")
	}
}

// MARK: List assignment from a source without an end

@Suite("List assignment: sources without an upper end")
struct ListAssignLazyTests {
	@Test(arguments: HeapMode.allCases, [1, 3, 5])
	func everyContainerTakesOneValueOfARangeWithoutAnUpperEnd(mode: HeapMode, count: Int) throws {
		var runtime = try makeVMRuntime(mode)
		var targets: [Value] = []
		var index = 0
		while index < count {
			let target = try makeContainer(&runtime, holding: .int(0))
			targets.append(target)
			index += 1
		}
		let made = runtime.makeList(targets, type: .list)
		let list = keepValue(&runtime, made)
		let sequence = runtime.makeRange(min: 1, max: nil)
		let range = keepValue(&runtime, sequence)
		try runtime.assign(range, to: list)
		var position = 0
		while position < count {
			let content = runtime.heap.decont(targets[position])
			#expect(content == .int(Int64(position + 1)))
			position += 1
		}
	}

	@Test(arguments: HeapMode.allCases)
	func aRangeWithoutAnUpperEndMakesTheArrayInTheListLazy(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let first = try makeContainer(&runtime, holding: .int(0))
		let array = runtime.makeArray()
		keepAlive(&runtime.heap, array.ref)
		let made = runtime.makeList([first, array], type: .list)
		let list = keepValue(&runtime, made)
		let sequence = runtime.makeRange(min: 1, max: nil)
		let range = keepValue(&runtime, sequence)
		let fault = tryAssign(&runtime, range, to: list)
		#expect(fault == nil)
		let content = runtime.heap.decont(first)
		#expect(content == .int(1))
		let lazy = runtime.isLazyList(array)
		#expect(lazy)
		let filled = try runtime.reifyList(array, toCount: 2)
		#expect(filled)
		let second = runtime.heap.decont(runtime.heap.listSlot(array.ref, 0))
		let third = runtime.heap.decont(runtime.heap.listSlot(array.ref, 1))
		#expect(second == .int(2))
		#expect(third == .int(3))
	}
}
