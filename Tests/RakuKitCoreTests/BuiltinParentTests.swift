// Tests of classes derived from a built-in type whose values have a form of
// their own (positional, associative, rational, complex, `Str`, `Int` and
// `Num`): the shape of an instance, its value and attributes, construction
// from a value, cloning, mixins, numification, coercion and snapshots.
//
// Every test runs with the plain heap and with the stress heap, which
// collects before every allocation.

import RakuKitCore
import Testing

// MARK: Support

/// A built-in parent, the number of fields in front of the attributes of a
/// class derived from it, and the number of fields of an instance of a class
/// without attributes.
struct BuiltinParentCase: Sendable, CustomTestStringConvertible {
	var name: String
	var parent: TypeID
	var firstSlot: Int
	var bareFields: Int

	var testDescription: String { name }
}

private let builtinParents = [
	BuiltinParentCase(name: "List", parent: .list, firstSlot: 8, bareFields: 4),
	BuiltinParentCase(name: "Array", parent: .array, firstSlot: 8, bareFields: 4),
	BuiltinParentCase(name: "Slip", parent: .slip, firstSlot: 8, bareFields: 4),
	BuiltinParentCase(name: "Map", parent: .map, firstSlot: 7, bareFields: 5),
	BuiltinParentCase(name: "Hash", parent: .hash, firstSlot: 7, bareFields: 5),
	BuiltinParentCase(name: "Rat", parent: .rat, firstSlot: 2, bareFields: 2),
	BuiltinParentCase(name: "FatRat", parent: .fatRat, firstSlot: 2, bareFields: 2),
	BuiltinParentCase(name: "Complex", parent: .complex, firstSlot: 2, bareFields: 2),
	BuiltinParentCase(name: "Str", parent: .str, firstSlot: 0, bareFields: 0),
	BuiltinParentCase(name: "Int", parent: .int, firstSlot: 0, bareFields: 0),
	BuiltinParentCase(name: "Num", parent: .num, firstSlot: 1, bareFields: 1),
]

private func derivedClass(_ runtime: inout Runtime, _ name: String, _ parent: TypeID) throws -> TypeID {
	try composedClass(&runtime, name, [parent])
}

// A class derived from `parent` with one public attribute `x`.
private func derivedClassWithAttribute(_ runtime: inout Runtime, _ name: String, _ parent: TypeID) throws -> (type: TypeID, x: Int) {
	let type = try runtime.declareClass(name: name, parents: [parent])
	let x = try publicScalar(&runtime, "x", in: type)
	runtime.composeClass(type)
	return (type, x)
}

// Whether an object has the form of a value of the parent, and is empty: no
// elements, zero, or the empty string.
private func isEmptyValue(_ runtime: inout Runtime, _ object: Value, _ parent: TypeID) -> Bool {
	switch parent {
	case .list, .slip:
		return runtime.heap.isList(object) && !runtime.heap.isArray(object) && runtime.heap.listCount(object.ref) == 0
	case .array:
		return runtime.heap.isArray(object) && runtime.heap.listCount(object.ref) == 0
	case .map, .hash:
		return runtime.heap.isHash(object) && runtime.heap.hashCount(object.ref) == 0
	case .rat, .fatRat:
		guard runtime.heap.isRational(object), runtime.heap.isFatRational(object) == (parent == .fatRat) else {
			return false
		}
		let parts = runtime.rationalParts(of: object)
		return parts.numerator == .int(0) && parts.denominator == .int(1)
	case .complex:
		guard runtime.heap.isComplex(object) else {
			return false
		}
		let parts = runtime.heap.complexParts(of: object)
		return parts.re == 0 && parts.im == 0
	case .str:
		return runtime.heap.isStr(object) && runtime.heap.string(of: object).isEmpty
	case .int:
		return runtime.heap.isBigInt(object) && runtime.heap.plainInt(object) == .int(0)
	case .num:
		let isBox = runtime.isNumBox(object)
		let number = runtime.plainNum(object)
		return isBox && number == .num(0)
	default:
		return false
	}
}

private func fieldCount(_ runtime: inout Runtime, _ object: Value) -> Int {
	Int(runtime.heap.header(of: object.ref).fieldCount)
}

// An array of small integers, rooted.
private func rootedArray(_ runtime: inout Runtime, _ values: [Int64]) -> Value {
	keepValue(&runtime, runtime.makeList(values.map { Value.int($0) }, type: .array))
}

private func elementsOf(_ runtime: inout Runtime, _ list: Value) -> [Value] {
	listElements(&runtime, list)
}

// Gives the built-in `Array` a method `clone` that copies the elements, as
// the library does; a runtime of the core alone has none.
private func installArrayClone(_ runtime: inout Runtime) {
	runtime.addMethod("clone", to: .array) { runtime, arguments in
		var values: [Value] = []
		var index = 0
		let count = runtime.heap.listCount(arguments[0].ref)
		while index < count {
			values.append(runtime.listValue(arguments[0].ref, index))
			index += 1
		}
		return runtime.makeList(values, type: .array)
	}
}

// The class of a mixin of one new role into `base`; with `attribute` the role
// brings a public attribute of that name.
private func mixinClass(_ runtime: inout Runtime, _ base: TypeID, _ roleName: String, attribute: String? = nil) throws -> TypeID {
	let role = runtime.declareRole(name: roleName)
	var builder = CodeBuilder(name: "role body", parameterCount: 1)
	builder.declareParameter(0, name: "$class", type: .any)
	let result = builder.newRegister()
	builder.emitLoadInt(result, 0)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	try runtime.addRoleCandidate(makeRootedClosure(&runtime, of: code.ref), to: role)
	let mixin = try runtime.mixinType(base: base, roles: [role])
	_ = try runtime.beginComposition(of: role, into: mixin)
	if let attribute {
		_ = try runtime.declareRoleAttribute(AttributeDeclaration(name: attribute, isPublic: true), from: role, in: mixin)
	}
	runtime.composeClass(mixin)
	return mixin
}

private func mixed(_ runtime: inout Runtime, _ value: Value, _ type: TypeID, inPlace: Bool) throws -> Value {
	let made = try runtime.applyMixin(value, type: type, inPlace: inPlace)
	return keepValue(&runtime, made)
}

private func attributeIndex(_ runtime: inout Runtime, _ name: String, _ type: TypeID) throws -> Int {
	let found = runtime.types.attributeIndex(named: name, sigil: .scalar, in: type)
	return try #require(found, "attribute \(name)")
}

@Suite("Classes derived from built-in types")
struct BuiltinParentTests {
	// MARK: Instances

	@Test(arguments: HeapMode.allCases, builtinParents)
	func anInstanceHasTheFormOfTheParentAnEmptyValueAndItsAttribute(mode: HeapMode, form: BuiltinParentCase) throws {
		var runtime = try makeVMRuntime(mode)
		let (type, x) = try derivedClassWithAttribute(&runtime, "C", form.parent)
		let made = try runtime.makeInstance(of: type)
		let object = keepValue(&runtime, made)
		let typeOfObject = runtime.heap.typeID(of: object)
		let empty = isEmptyValue(&runtime, object, form.parent)
		let slot = runtime.types.slot(ofAttribute: x, declaredBy: type, in: type)
		#expect(typeOfObject == type)
		#expect(empty)
		#expect(slot == form.firstSlot)
		let text = keepValue(&runtime, runtime.heap.makeStr("kept"))
		try attributeWrite(&runtime, object, type, x, text)
		runtime.heap.collect()
		let read = try attributeRead(&runtime, object, type, x)
		let content = runtime.heap.string(of: read)
		let stillEmpty = isEmptyValue(&runtime, object, form.parent)
		#expect(content == "kept")
		#expect(stillEmpty)
	}

	@Test(arguments: HeapMode.allCases, builtinParents)
	func aClassWithoutAttributesHasNoMoreFieldsThanTheParent(mode: HeapMode, form: BuiltinParentCase) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try derivedClass(&runtime, "Bare", form.parent)
		let made = try runtime.makeInstance(of: type)
		let object = keepValue(&runtime, made)
		let count = fieldCount(&runtime, object)
		let empty = isEmptyValue(&runtime, object, form.parent)
		#expect(count == form.bareFields)
		#expect(empty)
	}

	// MARK: Construction from a value

	@Test(arguments: HeapMode.allCases)
	func anInstanceHoldsTheValueItWasMadeOf(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let (array, x) = try derivedClassWithAttribute(&runtime, "A", .array)
		let (str, _) = try derivedClassWithAttribute(&runtime, "S", .str)
		let (int, _) = try derivedClassWithAttribute(&runtime, "I", .int)
		let (num, _) = try derivedClassWithAttribute(&runtime, "N", .num)
		let (hash, _) = try derivedClassWithAttribute(&runtime, "H", .hash)

		let source = rootedArray(&runtime, [1, 2, 3])
		let madeArray = try runtime.makeInstance(of: array, holding: source)
		let arrayObject = keepValue(&runtime, madeArray)
		let elements = elementsOf(&runtime, arrayObject)
		let untouched = try attributeRead(&runtime, arrayObject, array, x)
		let anyType = runtime.types.typeObject(of: .any)
		#expect(elements == [.int(1), .int(2), .int(3)])
		#expect(untouched == .object(anyType))

		let text = keepValue(&runtime, runtime.heap.makeStr("abc"))
		let madeStr = try runtime.makeInstance(of: str, holding: text)
		let strObject = keepValue(&runtime, madeStr)
		let content = runtime.heap.string(of: strObject)
		#expect(content == "abc")

		let madeInt = try runtime.makeInstance(of: int, holding: .int(42))
		let intObject = keepValue(&runtime, madeInt)
		let number = runtime.heap.plainInt(intObject)
		let intType = runtime.heap.typeID(of: intObject)
		#expect(number == .int(42))
		#expect(intType == int)

		let madeNum = try runtime.makeInstance(of: num, holding: .num(2.5))
		let numObject = keepValue(&runtime, madeNum)
		let real = runtime.plainNum(numObject)
		#expect(real == .num(2.5))

		let entries = keepValue(&runtime, runtime.makeHash())
		try runtime.hashStore(entries.ref, key: "k", .int(7))
		let madeHash = try runtime.makeInstance(of: hash, holding: entries)
		let hashObject = keepValue(&runtime, madeHash)
		let found = runtime.hashFind(hashObject.ref, "k")
		let value = runtime.heap.decont(found)
		#expect(value == .int(7))
	}

	@Test(arguments: HeapMode.allCases)
	func aValueOfAnotherFormIsRefused(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = try derivedClass(&runtime, "A", .array)
		let str = try derivedClass(&runtime, "S", .str)
		let plain = try composedClass(&runtime, "P")
		let list = keepValue(&runtime, runtime.makeList([.int(1)]))
		let refused: [(TypeID, Value)] = [(array, .int(1)), (array, list), (str, .int(1)), (plain, .int(1))]
		for (type, value) in refused {
			let fault = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
				_ = try inner.makeInstance(of: type, holding: value)
			}
			#expect(fault != nil, "type \(type.raw)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func aLazyAndAShapedArrayKeepTheirKindAndTheAttributeItsSlot(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let (array, x) = try derivedClassWithAttribute(&runtime, "A", .array)

		let sequence = try makeSnapshotGather(&runtime, [1, 2, 3])
		let lazy = keepValue(&runtime, try runtime.makeLazyList(type: .array, from: sequence))
		let lazyBefore = runtime.isLazyList(lazy)
		let madeLazy = try runtime.makeInstance(of: array, holding: lazy)
		let lazyObject = keepValue(&runtime, madeLazy)
		let lazyAfter = runtime.isLazyList(lazyObject)
		#expect(lazyAfter == lazyBefore)

		let shaped = keepValue(&runtime, try runtime.makeShapedArray(shape: [2]))
		let madeShaped = try runtime.makeInstance(of: array, holding: shaped)
		let shapedObject = keepValue(&runtime, madeShaped)
		let isShaped = runtime.heap.isShaped(shapedObject)
		#expect(isShaped)

		try attributeWrite(&runtime, lazyObject, array, x, .int(1))
		try attributeWrite(&runtime, shapedObject, array, x, .int(2))
		runtime.heap.collect()
		let ofLazy = try attributeRead(&runtime, lazyObject, array, x)
		let ofShaped = try attributeRead(&runtime, shapedObject, array, x)
		let lazySlot = runtime.types.slot(ofAttribute: x, declaredBy: array, in: array)
		#expect(ofLazy == .int(1))
		#expect(ofShaped == .int(2))
		#expect(lazySlot == 8)
	}

	// MARK: Growing

	@Test(arguments: HeapMode.allCases, [true, false])
	func anArraySubclassGrowsAndKeepsItsAttribute(mode: HeapMode, hasAttribute: Bool) throws {
		var runtime = try makeVMRuntime(mode)
		let type: TypeID
		var x: Int?
		if hasAttribute {
			let made = try derivedClassWithAttribute(&runtime, "A", .array)
			type = made.type
			x = made.x
		} else {
			type = try derivedClass(&runtime, "A", .array)
		}
		let made = try runtime.makeInstance(of: type)
		let object = keepValue(&runtime, made)
		if let x {
			try attributeWrite(&runtime, object, type, x, .int(7))
		}
		var expected: [Value] = []
		for index in 0..<40 {
			try runtime.arrayPush(object, .int(Int64(index)))
			expected.append(.int(Int64(index)))
		}
		runtime.heap.collect()
		let elements = elementsOf(&runtime, object)
		#expect(elements == expected)
		if let x {
			let kept = try attributeRead(&runtime, object, type, x)
			#expect(kept == .int(7))
		}
	}

	@Test(arguments: HeapMode.allCases)
	func aHashSubclassWithAnAttributeIsNoHashOfObjectKeys(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let (type, x) = try derivedClassWithAttribute(&runtime, "H", .hash)
		let made = try runtime.makeInstance(of: type)
		let object = keepValue(&runtime, made)
		let keyed = keepValue(&runtime, runtime.makeObjectHash(type: type))
		let ofPlain = runtime.isObjectHash(object.ref)
		let ofKeyed = runtime.isObjectHash(keyed.ref)
		let slot = runtime.types.slot(ofAttribute: x, declaredBy: type, in: type)
		#expect(!ofPlain)
		#expect(ofKeyed)
		#expect(slot == 7)
		try attributeWrite(&runtime, object, type, x, .int(1))
		try attributeWrite(&runtime, keyed, type, x, .int(2))
		try runtime.hashStore(object.ref, key: "k", .int(3))
		runtime.heap.collect()
		let ofObject = try attributeRead(&runtime, object, type, x)
		let ofOther = try attributeRead(&runtime, keyed, type, x)
		#expect(ofObject == .int(1))
		#expect(ofOther == .int(2))
	}

	// MARK: Clones

	@Test(arguments: HeapMode.allCases, [TypeID.str, .int, .rat, .complex])
	func aCloneOfAValueWithAnAttributeHasItsOwnContainer(mode: HeapMode, parent: TypeID) throws {
		var runtime = try makeVMRuntime(mode)
		let (type, x) = try derivedClassWithAttribute(&runtime, "C", parent)
		let made = try runtime.makeInstance(of: type)
		let object = keepValue(&runtime, made)
		try attributeWrite(&runtime, object, type, x, .int(1))
		let cloned = try runtime.clone(object)
		let copy = keepValue(&runtime, cloned)
		let copyType = runtime.heap.typeID(of: copy)
		let empty = isEmptyValue(&runtime, copy, parent)
		#expect(copy != object)
		#expect(copyType == type)
		#expect(empty)
		try attributeWrite(&runtime, copy, type, x, .int(2))
		let original = try attributeRead(&runtime, object, type, x)
		let changed = try attributeRead(&runtime, copy, type, x)
		#expect(original == .int(1))
		#expect(changed == .int(2))

		let replacements = keepValue(&runtime, runtime.makeHash())
		try runtime.hashStore(replacements.ref, key: "x", .int(9))
		let replaced = try runtime.clone(object, replacing: replacements)
		let other = keepValue(&runtime, replaced)
		let replacedValue = try attributeRead(&runtime, other, type, x)
		let untouched = try attributeRead(&runtime, object, type, x)
		#expect(replacedValue == .int(9))
		#expect(untouched == .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func aCloneOfABoxedNumHasTheNumberAndItsOwnContainer(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let (type, x) = try derivedClassWithAttribute(&runtime, "N", .num)
		let made = try runtime.makeInstance(of: type, holding: .num(1.5))
		let object = keepValue(&runtime, made)
		try attributeWrite(&runtime, object, type, x, .int(1))
		let cloned = try runtime.clone(object)
		let copy = keepValue(&runtime, cloned)
		let number = runtime.plainNum(copy)
		#expect(copy != object)
		#expect(number == .num(1.5))
		try attributeWrite(&runtime, copy, type, x, .int(2))
		let original = try attributeRead(&runtime, object, type, x)
		#expect(original == .int(1))
	}

	@Test(arguments: HeapMode.allCases, [TypeID.str, .int, .rat, .complex])
	func aValueWithoutAttributesIsItsOwnClone(mode: HeapMode, parent: TypeID) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try derivedClass(&runtime, "C", parent)
		let made = try runtime.makeInstance(of: type)
		let object = keepValue(&runtime, made)
		let cloned = try runtime.clone(object)
		#expect(cloned == object)
	}

	// MARK: Mixins

	@Test(arguments: HeapMode.allCases, [TypeID.rat, .complex, .num])
	func aRoleMixedIntoANumberKeepsTheValue(mode: HeapMode, base: TypeID) throws {
		var runtime = try makeVMRuntime(mode)
		let subject: Value
		switch base {
		case .rat:
			subject = keepValue(&runtime, runtime.makeRational(numerator: .int(1), denominator: .int(2), fat: false))
		case .complex:
			subject = keepValue(&runtime, runtime.makeComplex(ComplexNumber(re: 1, im: 2)))
		default:
			subject = .num(1.5)
		}
		let plain = try mixinClass(&runtime, base, "Plain")
		let withAttribute = try mixinClass(&runtime, base, "Extra", attribute: "y")
		let y = try attributeIndex(&runtime, "y", withAttribute)
		for (type, hasAttribute) in [(plain, false), (withAttribute, true)] {
			let made = try mixed(&runtime, subject, type, inPlace: false)
			let typeOfMade = runtime.heap.typeID(of: made)
			#expect(typeOfMade == type)
			switch base {
			case .rat:
				let parts = runtime.rationalParts(of: made)
				#expect(parts.numerator == .int(1))
				#expect(parts.denominator == .int(2))
			case .complex:
				let parts = runtime.heap.complexParts(of: made)
				#expect(parts.re == 1)
				#expect(parts.im == 2)
			default:
				let number = runtime.plainNum(made)
				#expect(number == .num(1.5))
			}
			if hasAttribute {
				try attributeWrite(&runtime, made, type, y, .int(4))
				runtime.heap.collect()
				let read = try attributeRead(&runtime, made, type, y)
				#expect(read == .int(4))
			}
		}
	}

	@Test(arguments: HeapMode.allCases)
	func doesOnAnArrayOrAHashWithoutAttributesChangesTheObject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = rootedArray(&runtime, [1, 2])
		let hash = keepValue(&runtime, runtime.makeHash())
		try runtime.hashStore(hash.ref, key: "k", .int(1))
		let ofArray = try mixinClass(&runtime, .array, "R")
		let ofHash = try mixinClass(&runtime, .hash, "S")
		let mixedArray = try mixed(&runtime, array, ofArray, inPlace: true)
		let mixedHash = try mixed(&runtime, hash, ofHash, inPlace: true)
		let arrayType = runtime.heap.typeID(of: mixedArray)
		let hashType = runtime.heap.typeID(of: mixedHash)
		let elements = elementsOf(&runtime, mixedArray)
		let entries = runtime.heap.hashCount(mixedHash.ref)
		#expect(mixedArray == array)
		#expect(mixedHash == hash)
		#expect(arrayType == ofArray)
		#expect(hashType == ofHash)
		#expect(elements == [.int(1), .int(2)])
		#expect(entries == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func butOnAnArrayMakesACopyAndAttributesHaveRoom(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		installArrayClone(&runtime)
		let array = rootedArray(&runtime, [1, 2])
		let mixin = try mixinClass(&runtime, .array, "R", attribute: "y")
		let y = try attributeIndex(&runtime, "y", mixin)
		let made = try mixed(&runtime, array, mixin, inPlace: false)
		try attributeWrite(&runtime, made, mixin, y, .int(5))
		runtime.heap.collect()
		let originalType = runtime.heap.typeID(of: array)
		let madeType = runtime.heap.typeID(of: made)
		let elements = elementsOf(&runtime, made)
		let read = try attributeRead(&runtime, made, mixin, y)
		#expect(made != array)
		#expect(originalType == .array)
		#expect(madeType == mixin)
		#expect(elements == [.int(1), .int(2)])
		#expect(read == .int(5))
	}

	@Test(arguments: HeapMode.allCases)
	func doesWithAttributesOnAPlainArrayKeepsTheObject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let array = rootedArray(&runtime, [1])
		let mixin = try mixinClass(&runtime, .array, "R", attribute: "y")
		let y = try attributeIndex(&runtime, "y", mixin)
		let made = try mixed(&runtime, array, mixin, inPlace: true)
		try attributeWrite(&runtime, made, mixin, y, .int(5))
		runtime.heap.collect()
		let madeType = runtime.heap.typeID(of: made)
		let elements = elementsOf(&runtime, made)
		let read = try attributeRead(&runtime, made, mixin, y)
		#expect(made == array)
		#expect(madeType == mixin)
		#expect(elements == [.int(1)])
		#expect(read == .int(5))
	}

	@Test(arguments: HeapMode.allCases)
	func aSecondRoleGoesOnTopOfTheFirst(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let rational = keepValue(&runtime, runtime.makeRational(numerator: .int(3), denominator: .int(4), fat: false))
		let first = try mixinClass(&runtime, .rat, "A", attribute: "a")
		let once = try mixed(&runtime, rational, first, inPlace: false)
		let a = try attributeIndex(&runtime, "a", first)
		try attributeWrite(&runtime, once, first, a, .int(1))
		let second = try mixinClass(&runtime, first, "B")
		let twice = try mixed(&runtime, once, second, inPlace: false)
		let name = runtime.typeName(of: twice)
		let parts = runtime.rationalParts(of: twice)
		let kept = try attributeRead(&runtime, twice, first, a)
		#expect(name == "Rat+{A}+{B}")
		#expect(parts.numerator == .int(3))
		#expect(parts.denominator == .int(4))
		#expect(kept == .int(1))
	}

	// MARK: The text of a `Str`

	@Test(arguments: HeapMode.allCases)
	func theValueNamedByNewBecomesTheTextBeforeBuild(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let log = DestroyLog()
		let report = runtime.registerRoutine("test:text") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			let subject = inner.heap.decont(arguments[0])
			log.events.append(inner.heap.string(of: subject))
			return .int(0)
		}
		let type = try runtime.declareClass(name: "S", parents: [.str])
		try runtime.addSubmethod("BUILD", to: type, try nativeMethod(&runtime, type, report))
		runtime.composeClass(type)
		let number = try madeInstance(&runtime, type, [("value", .int(5))])
		let empty = try madeInstance(&runtime, type)
		let ofNumber = runtime.heap.string(of: number)
		let ofNothing = runtime.heap.string(of: empty)
		#expect(ofNumber == "5")
		#expect(ofNothing == "")
		#expect(log.events == ["5", ""])
	}

	@Test(arguments: HeapMode.allCases)
	func aValueWhoseStrThrowsEndsTheConstruction(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let die = try dieRoutine(&runtime)
		let bad = try runtime.declareClass(name: "Bad")
		var builder = CodeBuilder(name: "Str", parameterCount: 1)
		builder.closureType = .method
		builder.declareParameter(0, name: "self", type: bad)
		let text = builder.constant(string: "no text")
		let window = builder.newRegister()
		builder.emit(.loadConst, window, text)
		builder.emitCallNative(die, window, argumentCount: 1)
		builder.emit(.ret, window)
		let code = try assembleCode(&runtime, builder)
		try runtime.addCodeMethod("Str", to: bad, makeRootedClosure(&runtime, of: code.ref))
		runtime.composeClass(bad)
		let type = try derivedClass(&runtime, "S", .str)
		let value = try madeInstance(&runtime, bad)
		let fault = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
			_ = try inner.instantiate(type, [("value", value)])
		}
		#expect(fault?.message == "no text")
	}

	// MARK: Numbers in a box

	@Test(arguments: HeapMode.allCases)
	func aBoxedNumNumifiesToTheNumberAndOtherValuesAreNoBox(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try derivedClass(&runtime, "N", .num)
		let made = try runtime.makeInstance(of: type, holding: .num(1.5))
		let box = keepValue(&runtime, made)
		let number = try runtime.numify(box)
		let any = try runtime.numifyAny(box)
		let isBox = runtime.isNumBox(box)
		#expect(number == .num(1.5))
		#expect(any == .num(1.5))
		#expect(isBox)
		let text = keepValue(&runtime, runtime.heap.makeStr("5"))
		let plain = [Value.int(3), .num(2), text]
		for value in plain {
			let other = runtime.isNumBox(value)
			let same = runtime.plainNum(value)
			#expect(!other)
			#expect(same == value)
		}
	}

	// MARK: Coercion

	@Test(arguments: HeapMode.allCases)
	func aValueOfTheParentTypeIsCoercedToTheSubclass(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		installArrayClone(&runtime)
		let str = try derivedClass(&runtime, "S", .str)
		let int = try derivedClass(&runtime, "I", .int)
		let array = try derivedClass(&runtime, "A", .array)

		let text = keepValue(&runtime, runtime.heap.makeStr("abc"))
		let strObject = keepValue(&runtime, try runtime.coerce(text, to: typeValue(&runtime, str)))
		let strType = runtime.heap.typeID(of: strObject)
		let content = runtime.heap.string(of: strObject)
		#expect(strType == str)
		#expect(content == "abc")

		let intObject = keepValue(&runtime, try runtime.coerce(.int(5), to: typeValue(&runtime, int)))
		let intType = runtime.heap.typeID(of: intObject)
		let number = runtime.heap.plainInt(intObject)
		#expect(intType == int)
		#expect(number == .int(5))

		let source = rootedArray(&runtime, [1, 2])
		let arrayObject = keepValue(&runtime, try runtime.coerce(source, to: typeValue(&runtime, array)))
		try runtime.arrayPush(source, .int(3))
		let arrayType = runtime.heap.typeID(of: arrayObject)
		let elements = elementsOf(&runtime, arrayObject)
		#expect(arrayType == array)
		#expect(elements == [.int(1), .int(2)])
	}

	@Test(arguments: HeapMode.allCases)
	func aTypeObjectIsNotCoercedToTheSubclass(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let str = try derivedClass(&runtime, "S", .str)
		let given = typeValue(&runtime, .str)
		let wanted = typeValue(&runtime, str)
		let fault = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
			_ = try inner.coerce(given, to: wanted)
		}
		#expect(fault?.message.contains("Impossible coercion") == true)
	}

	// MARK: Snapshots

	@Test(arguments: HeapMode.allCases)
	func aSnapshotKeepsAnArraySubclassAndItsInstance(mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let baseline = source.captureBaseline()
		let (type, x) = try derivedClassWithAttribute(&source, "A", .array)
		let made = try source.makeInstance(of: type)
		let object = keepValue(&source, made)
		try source.arrayPush(object, .int(10))
		try attributeWrite(&source, object, type, x, .int(5))
		let snapshot = try source.captureSnapshot(baseline: baseline)
		let encoded = source.encodeSnapshot(snapshot)
		let bytes = try #require(encoded, "the snapshot has a written form")

		var copy = try makeVMRuntime(mode)
		let copyBaseline = copy.captureBaseline()
		let decoded = decodeBytes(bytes, by: copy, baseline: copyBaseline)
		let image = try #require(decoded, "the bytes are a snapshot")
		try copy.adopt(image, baseline: copyBaseline)
		copy.heap.collect()
		let elements = elementsOf(&copy, object)
		let attribute = try attributeRead(&copy, object, type, x)
		#expect(elements == [.int(10)])
		#expect(attribute == .int(5))
		let fresh = try copy.makeInstance(of: type)
		let other = keepValue(&copy, fresh)
		let isArray = copy.heap.isArray(other)
		let count = fieldCount(&copy, other)
		#expect(isArray)
		#expect(count == 9)
	}
}
