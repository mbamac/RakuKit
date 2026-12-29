// Tests of the runtime: the core types, method lookup and its cache, calling
// native methods, containers and independence of runtimes.
//
// `Runtime` and its parts are non-copyable, so every value is computed into a
// local before an expectation looks at it.

import RakuKitCore
import Testing

// The core types in the order of their fixed numbers.
struct CoreTypeCase: Sendable {
	let name: String
	let id: TypeID
	let raw: UInt32
	let parents: [TypeID]
	let mro: [TypeID]
}

private let coreTypeCases: [CoreTypeCase] = [
	CoreTypeCase(name: "Mu", id: .mu, raw: 1, parents: [], mro: [.mu]),
	CoreTypeCase(name: "Any", id: .any, raw: 2, parents: [.mu], mro: [.any, .mu]),
	CoreTypeCase(name: "Cool", id: .cool, raw: 3, parents: [.any], mro: [.cool, .any, .mu]),
	CoreTypeCase(name: "Int", id: .int, raw: 4, parents: [.cool], mro: [.int, .cool, .any, .mu]),
	CoreTypeCase(name: "Num", id: .num, raw: 5, parents: [.cool], mro: [.num, .cool, .any, .mu]),
	CoreTypeCase(name: "Str", id: .str, raw: 6, parents: [.cool], mro: [.str, .cool, .any, .mu]),
	CoreTypeCase(name: "Bool", id: .bool, raw: 7, parents: [.int], mro: [.bool, .int, .cool, .any, .mu]),
	CoreTypeCase(name: "Nil", id: .nilType, raw: 8, parents: [.cool], mro: [.nilType, .cool, .any, .mu]),
	CoreTypeCase(name: "Scalar", id: .scalar, raw: 9, parents: [.any], mro: [.scalar, .any, .mu]),
	CoreTypeCase(name: "ContainerDescriptor", id: .containerDescriptor, raw: 10, parents: [.mu], mro: [.containerDescriptor, .mu]),
	CoreTypeCase(name: "Code", id: .code, raw: 11, parents: [.any], mro: [.code, .any, .mu]),
	CoreTypeCase(name: "Rat", id: .rat, raw: 12, parents: [.cool], mro: [.rat, .cool, .any, .mu]),
	CoreTypeCase(name: "FatRat", id: .fatRat, raw: 13, parents: [.cool], mro: [.fatRat, .cool, .any, .mu]),
	CoreTypeCase(name: "Block", id: .block, raw: 14, parents: [.code], mro: [.block, .code, .any, .mu]),
	CoreTypeCase(name: "Routine", id: .routine, raw: 15, parents: [.block], mro: [.routine, .block, .code, .any, .mu]),
	CoreTypeCase(name: "Sub", id: .sub, raw: 16, parents: [.routine], mro: [.sub, .routine, .block, .code, .any, .mu]),
	CoreTypeCase(name: "List", id: .list, raw: 17, parents: [.cool], mro: [.list, .cool, .any, .mu]),
	CoreTypeCase(name: "Array", id: .array, raw: 18, parents: [.list], mro: [.array, .list, .cool, .any, .mu]),
	CoreTypeCase(name: "Slip", id: .slip, raw: 19, parents: [.list], mro: [.slip, .list, .cool, .any, .mu]),
	CoreTypeCase(name: "RakuKit::Storage", id: .storage, raw: 20, parents: [.mu], mro: [.storage, .mu]),
	CoreTypeCase(name: "Exception", id: .exception, raw: 21, parents: [.any], mro: [.exception, .any, .mu]),
	CoreTypeCase(name: "X::AdHoc", id: .adHoc, raw: 22, parents: [.exception], mro: [.adHoc, .exception, .any, .mu]),
	CoreTypeCase(name: "Method", id: .method, raw: 23, parents: [.routine], mro: [.method, .routine, .block, .code, .any, .mu]),
	CoreTypeCase(name: "Regex", id: .regex, raw: 24, parents: [.method], mro: [.regex, .method, .routine, .block, .code, .any, .mu]),
	CoreTypeCase(name: "Match", id: .match, raw: 25, parents: [.cool], mro: [.match, .cool, .any, .mu]),
	CoreTypeCase(name: "Map", id: .map, raw: 26, parents: [.cool], mro: [.map, .cool, .any, .mu]),
	CoreTypeCase(name: "Hash", id: .hash, raw: 27, parents: [.map], mro: [.hash, .map, .cool, .any, .mu]),
	CoreTypeCase(name: "Pair", id: .pair, raw: 28, parents: [.any], mro: [.pair, .any, .mu]),
	CoreTypeCase(name: "CallFrame", id: .callFrame, raw: 29, parents: [.any], mro: [.callFrame, .any, .mu]),
	CoreTypeCase(name: "Label", id: .label, raw: 30, parents: [.any], mro: [.label, .any, .mu]),
	CoreTypeCase(name: "Seq", id: .seq, raw: 31, parents: [.cool], mro: [.seq, .cool, .any, .mu]),
	CoreTypeCase(name: "Range", id: .range, raw: 32, parents: [.cool], mro: [.range, .cool, .any, .mu]),
	CoreTypeCase(name: "Whatever", id: .whatever, raw: 33, parents: [.any], mro: [.whatever, .any, .mu]),
	CoreTypeCase(name: "RakuKit::ForIterator", id: .forIterator, raw: 34, parents: [.mu], mro: [.forIterator, .mu]),
	CoreTypeCase(name: "Failure", id: .failure, raw: 35, parents: [.nilType], mro: [.failure, .nilType, .cool, .any, .mu]),
	CoreTypeCase(name: "Complex", id: .complex, raw: 36, parents: [.cool], mro: [.complex, .cool, .any, .mu]),
	CoreTypeCase(name: "Submethod", id: .submethod, raw: 37, parents: [.routine], mro: [.submethod, .routine, .block, .code, .any, .mu]),
]

/// The exception classes the core defines after the fixed types, each with
/// the class it inherits from.
struct ExceptionClassCase: Sendable {
	let name: String
	let parent: String
}

let coreExceptionClassCases: [ExceptionClassCase] = [
	ExceptionClassCase(name: "X::Numeric::Overflow", parent: "Exception"),
	ExceptionClassCase(name: "X::Numeric::Underflow", parent: "Exception"),
	ExceptionClassCase(name: "X::Numeric::DivideByZero", parent: "Exception"),
	ExceptionClassCase(name: "X::Numeric::CannotConvert", parent: "Exception"),
	ExceptionClassCase(name: "X::Numeric::Uninitialized", parent: "Exception"),
	ExceptionClassCase(name: "X::Str::Numeric", parent: "Exception"),
	ExceptionClassCase(name: "X::TypeCheck", parent: "Exception"),
	ExceptionClassCase(name: "X::TypeCheck::Assignment", parent: "X::TypeCheck"),
	ExceptionClassCase(name: "X::TypeCheck::Binding", parent: "X::TypeCheck"),
	ExceptionClassCase(name: "X::TypeCheck::Binding::Parameter", parent: "X::TypeCheck::Binding"),
	ExceptionClassCase(name: "X::Assignment::RO", parent: "Exception"),
	ExceptionClassCase(name: "X::Method::NotFound", parent: "Exception"),
	ExceptionClassCase(name: "X::NYI", parent: "Exception"),
	ExceptionClassCase(name: "X::NoZeroArgMeaning", parent: "Exception"),
	ExceptionClassCase(name: "X::Multi::NoMatch", parent: "Exception"),
	ExceptionClassCase(name: "X::Multi::Ambiguous", parent: "Exception"),
	ExceptionClassCase(name: "X::OutOfRange", parent: "Exception"),
	ExceptionClassCase(name: "X::Parameter::InvalidConcreteness", parent: "Exception"),
	ExceptionClassCase(name: "RakuKit::InternalError", parent: "Exception"),
	ExceptionClassCase(name: "X::ControlFlow", parent: "Exception"),
	ExceptionClassCase(name: "X::ControlFlow::Return", parent: "X::ControlFlow"),
	ExceptionClassCase(name: "X::PhaserExceptions", parent: "Exception"),
	ExceptionClassCase(name: "CX::Next", parent: "Exception"),
	ExceptionClassCase(name: "CX::Last", parent: "Exception"),
	ExceptionClassCase(name: "CX::Redo", parent: "Exception"),
	ExceptionClassCase(name: "CX::Return", parent: "Exception"),
	ExceptionClassCase(name: "CX::Warn", parent: "Exception"),
	ExceptionClassCase(name: "CX::Succeed", parent: "Exception"),
	ExceptionClassCase(name: "CX::Proceed", parent: "Exception"),
	ExceptionClassCase(name: "CX::Take", parent: "Exception"),
	ExceptionClassCase(name: "CX::Emit", parent: "Exception"),
	ExceptionClassCase(name: "CX::Done", parent: "Exception"),
	ExceptionClassCase(name: "X::Phaser::PrePost", parent: "Exception"),
	ExceptionClassCase(name: "X::Hash::Store::OddNumber", parent: "Exception"),
	ExceptionClassCase(name: "X::Seq::Consumed", parent: "Exception"),
]

/// The names that stand for roles until roles exist: types of their own,
/// directly under `Any`, defined after the exception classes in this order.
let coreRoleNames: [String] = ["Numeric", "Real", "Stringy", "Positional", "Associative", "Callable", "Iterable", "Rational"]

/// The exception classes of roles and mixins, defined after the type of
/// metaobjects, each directly under `Exception`.
let coreRoleExceptionClassNames: [String] = [
	"X::Composition::NotComposable",
	"X::Mixin::NotComposable",
	"X::Does::TypeObject",
	"X::Role::Parametric::NoSuchCandidate",
	"X::NotParametric",
	"X::Role::Attribute::Exists",
	"X::Role::Attribute::Conflicts",
	"X::Method::InvalidQualifier",
	"X::Attribute::Undeclared",
	"X::Role::Initialization",
]

/// The types defined right after the type of metaobjects of classes: the
/// types of the metaobjects of roles, subsets and enumerations (each under
/// `Perl6::Metamodel::ClassHOW`) and the type the values of an enumeration
/// descend from (under `Any`).
let coreMetaobjectTypeNames: [String] = [
	"Perl6::Metamodel::ParametricRoleGroupHOW",
	"Perl6::Metamodel::SubsetHOW",
	"Perl6::Metamodel::EnumHOW",
	"Enumeration",
]

/// The exception classes of the host interface, each directly under
/// `Exception`.
let coreHostExceptionClassNames: [String] = [
	"X::RakuKit::Denied",
]

/// The types that follow the host exception classes, each with the type it
/// descends from: the type of the code a Whatever star stands for, the type
/// of junctions and the types of backtraces and their frames.
let coreLastTypeCases: [(name: String, parent: String)] = [
	(name: "WhateverCode", parent: "Block"),
	(name: "Junction", parent: "Mu"),
	(name: "Backtrace", parent: "Any"),
	(name: "Backtrace::Frame", parent: "Any"),
]

/// The number of types a new runtime starts with: the fixed ones, the
/// exception classes the core defines after them, the names of roles, the
/// type of metaobjects (`Perl6::Metamodel::ClassHOW`) with the types that
/// follow it, the exception classes of roles, the type of attribute objects
/// (`Attribute`), the type of grammars (`Grammar`), the exception classes of
/// the host interface, the types of `coreLastTypeCases`, `Stash`, the types
/// of `coreTraitTypeNames`, the types of `coreBindingTypeCases`, the types of
/// `coreIteratorTypeNames` and, last, the native types.
let startingTypeCount = coreTypeCases.count + coreExceptionClassCases.count + coreRoleNames.count + 1 + coreMetaobjectTypeNames.count + coreRoleExceptionClassNames.count + 1 + 1 + coreHostExceptionClassNames.count + coreLastTypeCases.count + 1 + coreTraitTypeNames.count + coreBindingTypeCases.count + coreIteratorTypeNames.count + coreNativeTypeCount

/// The types that traits of a program need, between `Stash` and the types of
/// `coreBindingTypeCases`: the type of the objects that stand for variables,
/// directly under `Any`.
let coreTraitTypeNames: [String] = [Runtime.variableTypeName]

/// The number of the native types (`int`, `int8` … `str`), defined behind
/// every other type.
let coreNativeTypeCount = Runtime.nativeTypeNames.count

/// The types defined behind every other of a new runtime: the type of
/// iterators and the type of the end marker, each directly under `Any`, and
/// the type of iterators that can tell their length, under `Iterator`. The
/// name of the last one comes from the core, so that a renamed type does not
/// need a second edit here.
let coreIteratorTypeNames: [String] = [Runtime.iteratorTypeName, "IterationEnd", Runtime.predictiveIteratorTypeName]

/// The two types that follow `Stash`: the type of signatures and the type of
/// the value `**` stands for.
let coreBindingTypeCases: [(name: String, parent: String)] = [
	(name: "Signature", parent: "Any"),
	(name: "HyperWhatever", parent: "Any"),
]

struct SubtypeCase: Sendable {
	let type: TypeID
	let ancestor: TypeID
	let expected: Bool
}

// The task of every runtime reserves address space for its registers and
// frames; a small one keeps tests running in parallel from reserving
// gigabytes each.
private func makeRuntime(_ mode: HeapMode) throws -> Runtime {
	var task = TaskConfiguration()
	task.registerCapacity = 1 << 14
	task.frameCapacity = 1 << 10
	task.backtrackCapacity = 1 << 10
	return try Runtime(configuration: mode.configuration, task: task)
}

// Roots a descriptor through a scalar made from it, so that the descriptor is
// reachable only through the scalar.
private func makeRootedScalar(_ runtime: inout Runtime, descriptor: ObjRef) -> Value {
	let scalar = runtime.makeScalar(descriptor: descriptor)
	_ = runtime.heap.addPermanentRoot(scalar)
	return scalar
}

/// Whether the fields of the record of a type read at their offsets agree
/// with the record; a local, because the table of types cannot be copied
/// into an expectation.
private func recordInPlace(_ runtime: borrowing Runtime, _ type: TypeID) -> Bool {
	runtime.types.recordFieldsAreInPlace(type)
}

@Suite("Core types")
struct CoreTypesTests {
	// MARK: Definition

	@Test(arguments: HeapMode.allCases)
	func coreTypesExistUnderTheirFixedNumbers(mode: HeapMode) throws {
		let runtime = try makeRuntime(mode)
		let count = runtime.types.count
		// Later types of the core may stand behind those listed here.
		#expect(count >= startingTypeCount)
		for testCase in coreTypeCases {
			let name = runtime.types.name(of: testCase.id)
			let valid = runtime.types.isValid(testCase.id)
			#expect(testCase.id.raw == testCase.raw, "\(testCase.name)")
			#expect(name == testCase.name)
			#expect(valid, "\(testCase.name)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func roleNamesAreTypesUnderAnyWithFixedNumbers(mode: HeapMode) throws {
		let runtime = try makeRuntime(mode)
		let first = coreTypeCases.count + coreExceptionClassCases.count + 1
		for (index, name) in coreRoleNames.enumerated() {
			let found = runtime.findType(named: name)
			let id = try #require(found, "\(name)")
			let parents = runtime.types.parents(of: id)
			let mro = runtime.types.mro(of: id)
			#expect(id.raw == UInt32(first + index), "\(name)")
			#expect(runtime.types.name(of: id) == name)
			#expect(parents == [.any], "\(name)")
			#expect(mro == [id, .any, .mu], "\(name)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func hostExceptionClassesStandUnderExceptionAtFixedPlaces(mode: HeapMode) throws {
		let runtime = try makeRuntime(mode)
		let first = startingTypeCount - coreNativeTypeCount - coreIteratorTypeNames.count - coreBindingTypeCases.count - coreTraitTypeNames.count - 1 - coreLastTypeCases.count - coreHostExceptionClassNames.count + 1
		for (index, name) in coreHostExceptionClassNames.enumerated() {
			let found = runtime.findType(named: name)
			let id = try #require(found, "\(name)")
			let parents = runtime.types.parents(of: id)
			#expect(id.raw == UInt32(first + index), "\(name)")
			#expect(parents == [.exception], "\(name)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func theLastTypesFollowTheHostExceptionClasses(mode: HeapMode) throws {
		let runtime = try makeRuntime(mode)
		let first = startingTypeCount - coreNativeTypeCount - coreIteratorTypeNames.count - coreBindingTypeCases.count - coreTraitTypeNames.count - 1 - coreLastTypeCases.count + 1
		for (index, testCase) in coreLastTypeCases.enumerated() {
			let found = runtime.findType(named: testCase.name)
			let id = try #require(found, "\(testCase.name)")
			let parentFound = runtime.findType(named: testCase.parent)
			let parent = try #require(parentFound, "\(testCase.parent)")
			let parents = runtime.types.parents(of: id)
			#expect(id.raw == UInt32(first + index), "\(testCase.name)")
			#expect(parents == [parent], "\(testCase.name)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func theTypeOfVariableObjectsStandsBeforeThatOfSignatures(mode: HeapMode) throws {
		let runtime = try makeRuntime(mode)
		let first = startingTypeCount - coreNativeTypeCount - coreIteratorTypeNames.count - coreBindingTypeCases.count - coreTraitTypeNames.count + 1
		for (index, name) in coreTraitTypeNames.enumerated() {
			let found = runtime.findType(named: name)
			let id = try #require(found, "\(name)")
			let parents = runtime.types.parents(of: id)
			#expect(id.raw == UInt32(first + index), "\(name)")
			#expect(parents == [.any], "\(name)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func theTypesOfSignaturesAndOfHyperWhateverFollowThatOfVariableObjects(mode: HeapMode) throws {
		let runtime = try makeRuntime(mode)
		let first = startingTypeCount - coreNativeTypeCount - coreIteratorTypeNames.count - coreBindingTypeCases.count + 1
		for (index, testCase) in coreBindingTypeCases.enumerated() {
			let found = runtime.findType(named: testCase.name)
			let id = try #require(found, "\(testCase.name)")
			let parents = runtime.types.parents(of: id)
			#expect(id.raw == UInt32(first + index), "\(testCase.name)")
			#expect(parents == [.any], "\(testCase.name)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func theTypesOfIteratorsComeAfterEveryOtherTypeUnderAny(mode: HeapMode) throws {
		let runtime = try makeRuntime(mode)
		let first = startingTypeCount - coreNativeTypeCount - coreIteratorTypeNames.count + 1
		for (index, name) in coreIteratorTypeNames.enumerated() {
			let found = runtime.findType(named: name)
			let id = try #require(found, "\(name)")
			let parents = runtime.types.parents(of: id)
			#expect(id.raw == UInt32(first + index), "\(name)")
			if name == Runtime.predictiveIteratorTypeName {
				#expect(parents == [TypeID(raw: UInt32(first))], "\(name)")
			} else {
				#expect(parents == [.any], "\(name)")
			}
		}
	}

	@Test(arguments: HeapMode.allCases)
	func theMetaobjectTypesFollowTheTypeOfClassMetaobjects(mode: HeapMode) throws {
		let runtime = try makeRuntime(mode)
		let classFound = runtime.findType(named: "Perl6::Metamodel::ClassHOW")
		let classType = try #require(classFound)
		for (index, name) in coreMetaobjectTypeNames.enumerated() {
			let found = runtime.findType(named: name)
			let id = try #require(found, "\(name)")
			let parents = runtime.types.parents(of: id)
			#expect(id.raw == classType.raw + UInt32(index + 1), "\(name)")
			#expect(parents == (name == "Enumeration" ? [.any] : [classType]), "\(name)")
		}
	}

	// A coercion has a metaobject of a kind of its own, beside that of
	// classes and defined behind the types counted above.
	@Test(arguments: HeapMode.allCases)
	func theTypeOfCoercionMetaobjectsStandsUnderAny(mode: HeapMode) throws {
		let runtime = try makeRuntime(mode)
		let found = runtime.findType(named: "Perl6::Metamodel::CoercionHOW")
		let id = try #require(found)
		let short = runtime.findType(named: "Metamodel::CoercionHOW")
		let parents = runtime.types.parents(of: id)
		#expect(short == id)
		#expect(parents == [.any])
		#expect(id.raw > UInt32(startingTypeCount))
	}

	@Test(arguments: coreTypeCases)
	func coreTypeHasItsParentsAndOrder(testCase: CoreTypeCase) throws {
		let runtime = try makeRuntime(.plain)
		let parents = runtime.types.parents(of: testCase.id)
		let mro = runtime.types.mro(of: testCase.id)
		#expect(parents == testCase.parents, "\(testCase.name)")
		#expect(mro == testCase.mro, "\(testCase.name)")
	}

	@Test func hierarchyMatchesTheLanguage() throws {
		let runtime = try makeRuntime(.plain)
		let boolMRO = runtime.types.mro(of: .bool)
		let nilMRO = runtime.types.mro(of: .nilType)
		let scalarMRO = runtime.types.mro(of: .scalar)
		#expect(boolMRO == [.bool, .int, .cool, .any, .mu])
		#expect(nilMRO == [.nilType, .cool, .any, .mu])
		#expect(scalarMRO == [.scalar, .any, .mu])
	}

	@Test(arguments: [
		SubtypeCase(type: .bool, ancestor: .int, expected: true),
		SubtypeCase(type: .bool, ancestor: .cool, expected: true),
		SubtypeCase(type: .bool, ancestor: .mu, expected: true),
		SubtypeCase(type: .bool, ancestor: .bool, expected: true),
		SubtypeCase(type: .int, ancestor: .bool, expected: false),
		SubtypeCase(type: .int, ancestor: .cool, expected: true),
		SubtypeCase(type: .num, ancestor: .int, expected: false),
		SubtypeCase(type: .str, ancestor: .cool, expected: true),
		SubtypeCase(type: .str, ancestor: .int, expected: false),
		SubtypeCase(type: .nilType, ancestor: .cool, expected: true),
		SubtypeCase(type: .nilType, ancestor: .int, expected: false),
		SubtypeCase(type: .scalar, ancestor: .any, expected: true),
		SubtypeCase(type: .scalar, ancestor: .cool, expected: false),
		SubtypeCase(type: .any, ancestor: .cool, expected: false),
		SubtypeCase(type: .mu, ancestor: .any, expected: false),
		SubtypeCase(type: .mu, ancestor: .mu, expected: true),
		SubtypeCase(type: .containerDescriptor, ancestor: .mu, expected: true),
		SubtypeCase(type: .containerDescriptor, ancestor: .any, expected: false),
	])
	func subtypeRelation(testCase: SubtypeCase) throws {
		let runtime = try makeRuntime(.plain)
		let result = runtime.types.isSubtype(testCase.type, of: testCase.ancestor)
		#expect(result == testCase.expected)
	}

	@Test(arguments: HeapMode.allCases)
	func typeObjectsAreUndefinedAndSurviveCollections(mode: HeapMode) throws {
		var runtime = try makeRuntime(mode)
		runtime.heap.collect()
		runtime.heap.collect()
		for testCase in coreTypeCases {
			let ref = runtime.types.typeObject(of: testCase.id)
			let header = runtime.heap.header(of: ref)
			let defined = runtime.heap.isDefined(.object(ref))
			let alive = runtime.heap.isLiveObject(ref)
			#expect(!ref.isNull, "\(testCase.name)")
			#expect(header.typeID == testCase.id, "\(testCase.name)")
			#expect(header.isTypeObject, "\(testCase.name)")
			#expect(!defined, "\(testCase.name)")
			#expect(alive, "\(testCase.name)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func nilAndAnyAreTheirTypeObjects(mode: HeapMode) throws {
		let runtime = try makeRuntime(mode)
		let nilObject = runtime.types.typeObject(of: .nilType)
		let anyObject = runtime.types.typeObject(of: .any)
		let coreNil = runtime.core.nilObject
		let coreAny = runtime.core.anyObject
		let nilValue = runtime.nilValue
		let nilDefined = runtime.heap.isDefined(nilValue)
		let nilName = runtime.typeName(of: nilValue)
		#expect(coreNil == nilObject)
		#expect(coreAny == anyObject)
		#expect(nilValue == .object(nilObject))
		#expect(!nilDefined)
		#expect(nilName == "Nil")
	}

	@Test func typeOfImmediateValues() throws {
		let runtime = try makeRuntime(.plain)
		let intName = runtime.typeName(of: .int(5))
		let numName = runtime.typeName(of: .num(1.5))
		let boolName = runtime.typeName(of: .bool(true))
		let absentName = runtime.typeName(of: .absent)
		let intObject = runtime.typeObject(of: .int(5))
		let boolObject = runtime.typeObject(of: .bool(false))
		let absentObject = runtime.typeObject(of: .absent)
		let expectedInt = Value.object(runtime.types.typeObject(of: .int))
		let expectedBool = Value.object(runtime.types.typeObject(of: .bool))
		#expect(intName == "Int")
		#expect(numName == "Num")
		#expect(boolName == "Bool")
		#expect(absentName == "<absent>")
		#expect(intObject == expectedInt)
		#expect(boolObject == expectedBool)
		#expect(absentObject == .absent)
	}

	@Test func containerIsAskedAboutItsContent() throws {
		var runtime = try makeRuntime(.plain)
		let descriptor = runtime.core.defaultDescriptor
		let scalar = makeRootedScalar(&runtime, descriptor: descriptor)
		try runtime.assign(.int(4), to: scalar)
		let name = runtime.typeName(of: scalar)
		let object = runtime.typeObject(of: scalar)
		let expected = Value.object(runtime.types.typeObject(of: .int))
		#expect(name == "Int")
		#expect(object == expected)
	}

	@Test func userTypeGetsTheNextNumberAndAnUndefinedTypeObject() throws {
		var runtime = try makeRuntime(.plain)
		let before = runtime.types.count
		let id = try runtime.defineType(name: "Point", parents: [.cool])
		let mro = runtime.types.mro(of: id)
		let name = runtime.types.name(of: id)
		let ref = runtime.types.typeObject(of: id)
		let defined = runtime.heap.isDefined(.object(ref))
		let count = runtime.types.count
		let subtype = runtime.types.isSubtype(id, of: .any)
		#expect(id.raw == UInt32(before + 1))
		#expect(name == "Point")
		#expect(mro == [id, .cool, .any, .mu])
		#expect(!ref.isNull)
		#expect(!defined)
		#expect(count == before + 1)
		#expect(subtype)
	}

	@Test func diamondInheritanceUsesC3() throws {
		var runtime = try makeRuntime(.plain)
		let a = try runtime.defineType(name: "A", parents: [.any])
		let b = try runtime.defineType(name: "B", parents: [a])
		let c = try runtime.defineType(name: "C", parents: [a])
		let d = try runtime.defineType(name: "D", parents: [b, c])
		let mro = runtime.types.mro(of: d)
		#expect(mro == [d, b, c, a, .any, .mu])
	}

	@Test func inconsistentHierarchyIsRejected() throws {
		var runtime = try makeRuntime(.plain)
		let a = try runtime.defineType(name: "A", parents: [.any])
		let b = try runtime.defineType(name: "B", parents: [.any])
		let x = try runtime.defineType(name: "X", parents: [a, b])
		let y = try runtime.defineType(name: "Y", parents: [b, a])
		let before = runtime.types.count
		var caught: TypeDefinitionError?
		do {
			_ = try runtime.defineType(name: "Z", parents: [x, y])
		} catch {
			caught = error as? TypeDefinitionError
		}
		let after = runtime.types.count
		#expect(caught == .inconsistentHierarchy(name: "Z"))
		#expect(after == before)
	}

	@Test func unknownParentIsRejected() throws {
		var runtime = try makeRuntime(.plain)
		let before = runtime.types.count
		var caught: TypeDefinitionError?
		do {
			_ = try runtime.defineType(name: "Orphan", parents: [TypeID(raw: 999)])
		} catch {
			caught = error as? TypeDefinitionError
		}
		let after = runtime.types.count
		#expect(caught == .unknownParent(TypeID(raw: 999)))
		#expect(after == before)
	}

	@Test(arguments: HeapMode.allCases)
	func manyTypesSurviveCollections(mode: HeapMode) throws {
		var runtime = try makeRuntime(mode)
		let before = runtime.types.count
		var ids: [TypeID] = []
		for index in 0..<100 {
			let id = try runtime.defineType(name: "T\(index)", parents: [.any])
			ids.append(id)
		}
		runtime.heap.collect()
		var allAlive = true
		for id in ids where !runtime.heap.isLiveObject(runtime.types.typeObject(of: id)) {
			allAlive = false
		}
		let count = runtime.types.count
		#expect(allAlive)
		#expect(count == before + 100)
	}

	// MARK: Methods

	@Test("the fields of a type record read at their offsets agree with the record, through every change of the type", arguments: HeapMode.allCases)
	func recordFieldsStayInPlace(mode: HeapMode) throws {
		var runtime = try makeRuntime(mode)
		let user = try runtime.defineType(name: "Placed", parents: [.cool])
		let types: [TypeID] = [.mu, .int, .str, .list, .hash, user]
		for type in types {
			let inPlace = recordInPlace(runtime, type)
			#expect(inPlace, "after the definition of \(type.raw)")
		}
		_ = runtime.addMethod("placedFirst", to: user) { _, _ in Value.int(1) }
		_ = runtime.addMethod("placedInt", to: .int) { _, _ in Value.int(2) }
		for type in types {
			let inPlace = recordInPlace(runtime, type)
			#expect(inPlace, "after a method was added to \(type.raw)")
		}
		// Calling a method fills the cache of the type it is looked up on.
		let first = runtime.symbols.intern("placedFirst")
		let onInt = runtime.symbols.intern("placedInt")
		let object = Value.object(runtime.types.typeObject(of: user))
		_ = runtime.findMethod(first, on: object)
		_ = runtime.findMethod(onInt, on: .int(1))
		let nothing = runtime.symbols.intern("noSuchPlaced")
		_ = runtime.findMethod(nothing, on: .int(1))
		for type in types {
			let inPlace = recordInPlace(runtime, type)
			#expect(inPlace, "after a lookup on \(type.raw)")
		}
		// A method added now makes the cache of the old epoch stale.
		_ = runtime.addMethod("placedSecond", to: user) { _, _ in Value.int(3) }
		_ = runtime.addMethod("placedMore", to: .mu) { _, _ in Value.int(4) }
		for type in types {
			let inPlace = recordInPlace(runtime, type)
			#expect(inPlace, "after a second method was added to \(type.raw)")
		}
		let second = runtime.symbols.intern("placedSecond")
		let found = runtime.findMethod(second, on: object)
		#expect(found.isPresent)
		for type in types {
			let inPlace = recordInPlace(runtime, type)
			#expect(inPlace, "after the cache was filled again for \(type.raw)")
		}
	}

	@Test("a type with many methods finds every one of them, and still misses the names it does not have", arguments: HeapMode.allCases)
	func cacheGrowsWithManyMethods(mode: HeapMode) throws {
		var runtime = try makeRuntime(mode)
		let count = 300
		var index = 0
		while index < count {
			let value = Int64(index)
			_ = runtime.addMethod("grown\(index)", to: .int) { _, _ in Value.int(value) }
			index += 1
		}
		// Look up every name twice, the second time from the cache, and a
		// name that is not there each time round.
		for round in 0..<2 {
			index = 0
			while index < count {
				let symbol = runtime.symbols.intern("grown\(index)")
				let found = runtime.findMethod(symbol, on: .int(1))
				#expect(found.isPresent, "round \(round): grown\(index)")
				let missing = runtime.symbols.intern("absent\(index)")
				let notFound = runtime.findMethod(missing, on: .int(1))
				#expect(!notFound.isPresent, "round \(round): absent\(index)")
				index += 1
			}
		}
		let intInPlace = recordInPlace(runtime, .int)
		#expect(intInPlace)
		// The methods give their own values back when called.
		for probe in [0, 1, 149, 299] {
			let symbol = runtime.symbols.intern("grown\(probe)")
			let result = try? runtime.callMethod(symbol, on: .int(1))
			#expect(result == .int(Int64(probe)), "grown\(probe)")
		}
	}

	@Test func builtInMethodsAreFoundThroughTheOrder() throws {
		var runtime = try makeRuntime(.plain)
		let defined = runtime.symbols.intern("defined")
		let str = runtime.symbols.intern("Str")
		let missing = runtime.symbols.intern("noSuchMethod")
		let onInt = runtime.findMethod(defined, on: .int(1))
		let onBool = runtime.findMethod(defined, on: .bool(true))
		let strOnInt = runtime.findMethod(str, on: .int(1))
		let strOnBool = runtime.findMethod(str, on: .bool(true))
		let strOnNum = runtime.findMethod(str, on: .num(1))
		let missingOnInt = runtime.findMethod(missing, on: .int(1))
		let onAbsent = runtime.findMethod(defined, on: .absent)
		#expect(onInt.isPresent)
		#expect(onInt.kind == .native)
		#expect(onInt.owner == .mu)
		#expect(onBool.owner == .mu)
		#expect(strOnInt.owner == .int)
		// Bool inherits from Int.
		#expect(strOnBool.owner == .int)
		#expect(!strOnNum.isPresent)
		#expect(strOnNum.kind == .absent)
		#expect(!missingOnInt.isPresent)
		#expect(!onAbsent.isPresent)
	}

	@Test func methodIsFoundOnTypeObjectsAndThroughContainers() throws {
		var runtime = try makeRuntime(.plain)
		let defined = runtime.symbols.intern("defined")
		let str = runtime.symbols.intern("Str")
		let defaultDescriptor = runtime.core.defaultDescriptor
		let scalar = makeRootedScalar(&runtime, descriptor: defaultDescriptor)
		try runtime.assign(.int(1), to: scalar)
		let typeObject = Value.object(runtime.types.typeObject(of: .int))
		let onTypeObject = runtime.findMethod(str, on: typeObject)
		let onContainer = runtime.findMethod(str, on: scalar)
		let definedOnContainer = runtime.findMethod(defined, on: scalar)
		#expect(onTypeObject.owner == .int)
		#expect(onContainer.owner == .int)
		#expect(definedOnContainer.owner == .mu)
	}

	@Test func addingAMethodInvalidatesTheCache() throws {
		var runtime = try makeRuntime(.plain)
		let name = runtime.symbols.intern("probe")
		// A miss is cached too.
		let first = runtime.findMethod(name, on: .int(1))
		let again = runtime.findMethod(name, on: .int(1))
		#expect(!first.isPresent)
		#expect(!again.isPresent)

		runtime.addMethod("probe", to: .mu) { _, _ in Value.int(1) }
		let onMu = runtime.findMethod(name, on: .int(1))
		#expect(onMu.isPresent)
		#expect(onMu.owner == .mu)

		// A method on a more specific type wins over the inherited one.
		runtime.addMethod("probe", to: .int) { _, _ in Value.int(2) }
		let onInt = runtime.findMethod(name, on: .int(1))
		let onBool = runtime.findMethod(name, on: .bool(true))
		let onNum = runtime.findMethod(name, on: .num(1))
		#expect(onInt.owner == .int)
		#expect(onBool.owner == .int)
		#expect(onNum.owner == .mu)
		let arguments = UnsafeMutablePointer<Value>.allocate(capacity: 1)
		arguments.initialize(to: .int(1))
		defer { arguments.deallocate() }
		let result = try runtime.invoke(onInt, Arguments(base: arguments, count: 1))
		#expect(result == .int(2))
	}

	@Test func redefiningAMethodOfTheSameTypeReplacesIt() throws {
		var runtime = try makeRuntime(.plain)
		let name = runtime.symbols.intern("swap")
		runtime.addMethod("swap", to: .num) { _, _ in Value.int(1) }
		let namesBefore = runtime.types.ownMethodNames(of: .num)
		let first = runtime.findMethod(name, on: .num(0))
		runtime.addMethod("swap", to: .num) { _, _ in Value.int(2) }
		let namesAfter = runtime.types.ownMethodNames(of: .num)
		let second = runtime.findMethod(name, on: .num(0))
		let arguments = UnsafeMutablePointer<Value>.allocate(capacity: 1)
		arguments.initialize(to: .num(0))
		defer { arguments.deallocate() }
		let firstResult = try runtime.invoke(first, Arguments(base: arguments, count: 1))
		let secondResult = try runtime.invoke(second, Arguments(base: arguments, count: 1))
		#expect(namesBefore == [name])
		#expect(namesAfter == [name])
		#expect(firstResult == .int(1))
		#expect(secondResult == .int(2))
	}

	@Test func ownMethodNamesListDeclarationOrder() throws {
		var runtime = try makeRuntime(.plain)
		// The methods every object has, in the order the runtime installs
		// them: first the two of the core methods, then those of classes.
		var builtIn: [Symbol] = []
		for name in ["defined", "WHAT", "CREATE", "new", "bless", "clone", "list", "hash", "HOW", "WHERE", "WHICH", "REPR", "!mixin-init", "does", "WHO", "iterator", "BUILDALL"] {
			builtIn.append(runtime.symbols.intern(name))
		}
		let one = runtime.symbols.intern("one")
		let two = runtime.symbols.intern("two")
		runtime.addMethod("one", to: .mu) { _, _ in Value.int(1) }
		runtime.addMethod("two", to: .mu) { _, _ in Value.int(2) }
		let names = runtime.types.ownMethodNames(of: .mu)
		let ofAny = runtime.types.ownMethodNames(of: .any)
		// `Any` has only the four methods that make a junction of the
		// invocant, in the order the runtime installs them.
		var junctionMethods: [Symbol] = []
		for name in ["any", "all", "one", "none"] {
			junctionMethods.append(runtime.symbols.intern(name))
		}
		#expect(names == builtIn + [one, two])
		#expect(ofAny == junctionMethods)
	}

	@Test func symbolsAreInternedOncePerName() throws {
		var runtime = try makeRuntime(.plain)
		let first = runtime.symbols.intern("name")
		let second = runtime.symbols.intern("name")
		let other = runtime.symbols.intern("other")
		let looked = runtime.symbols.lookup("name")
		let unknown = runtime.symbols.lookup("never interned")
		let text = runtime.symbols.name(of: other)
		#expect(first == second)
		#expect(first != other)
		#expect(first.id != 0)
		#expect(looked == first)
		#expect(unknown == nil)
		#expect(text == "other")
		let nullName = runtime.symbols.name(of: .null)
		#expect(nullName == "")
	}

	// MARK: Calling methods

	@Test(arguments: HeapMode.allCases)
	func definedAnswersForEveryKindOfValue(mode: HeapMode) throws {
		var runtime = try makeRuntime(mode)
		let defined = runtime.symbols.intern("defined")
		let typeObject = Value.object(runtime.types.typeObject(of: .int))
		let nilValue = runtime.nilValue
		let onInt = try runtime.callMethod(defined, on: .int(3))
		let onNum = try runtime.callMethod(defined, on: .num(0))
		let onTypeObject = try runtime.callMethod(defined, on: typeObject)
		let onNil = try runtime.callMethod(defined, on: nilValue)
		#expect(onInt == .bool(true))
		#expect(onNum == .bool(true))
		#expect(onTypeObject == .bool(false))
		#expect(onNil == .bool(false))
	}

	@Test(arguments: HeapMode.allCases)
	func intStrReturnsTheDecimalText(mode: HeapMode) throws {
		var runtime = try makeRuntime(mode)
		let str = runtime.symbols.intern("Str")
		let samples: [Int64] = [0, 1, -1, 42, -42, 1_000_000, Int64.max, Int64.min]
		for number in samples {
			let result = try runtime.callMethod(str, on: .int(number))
			let isString = runtime.heap.isStr(result)
			let text = runtime.heap.string(of: result)
			let typeText = runtime.typeName(of: result)
			#expect(isString)
			#expect(text == String(number))
			#expect(typeText == "Str")
		}
	}

	@Test func methodCallOnAContainerUsesItsContent() throws {
		var runtime = try makeRuntime(.plain)
		let str = runtime.symbols.intern("Str")
		let defaultDescriptor = runtime.core.defaultDescriptor
		let scalar = makeRootedScalar(&runtime, descriptor: defaultDescriptor)
		try runtime.assign(.int(7), to: scalar)
		let result = try runtime.callMethod(str, on: scalar)
		let text = runtime.heap.string(of: result)
		#expect(text == "7")
	}

	@Test func nativeMethodReceivesInvocantAndArguments() throws {
		var runtime = try makeRuntime(.plain)
		let plus = runtime.symbols.intern("plus")
		let count = runtime.symbols.intern("argumentCount")
		runtime.addMethod("plus", to: .int) { _, arguments in
			Value.int(arguments[0].intValue + arguments[1].intValue + arguments[2].intValue)
		}
		runtime.addMethod("argumentCount", to: .mu) { _, arguments in
			Value.int(Int64(arguments.count))
		}
		let sum = try runtime.callMethod(plus, on: .int(2), [.int(40), .int(100)])
		let none = try runtime.callMethod(count, on: .int(2))
		let two = try runtime.callMethod(count, on: .int(2), [.num(0)])
		#expect(sum == .int(142))
		#expect(none == .int(1))
		#expect(two == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func argumentsStayAliveDuringAnAllocatingCall(mode: HeapMode) throws {
		var runtime = try makeRuntime(mode)
		let probe = runtime.symbols.intern("probe")
		runtime.addMethod("probe", to: .mu) { inner, arguments in
			// Allocates while the argument is only held by the caller's block.
			let filler = inner.heap.makeStr("filler")
			_ = filler
			let text = inner.heap.string(of: arguments[1])
			return Value.int(Int64(text.count))
		}
		let argument = runtime.heap.makeStr("argument")
		let result = try runtime.callMethod(probe, on: .int(1), [argument])
		#expect(result == .int(8))
	}

	@Test func missingMethodReportsAFault() throws {
		var runtime = try makeRuntime(.plain)
		let name = runtime.symbols.intern("zzz")
		var raised = false
		do {
			_ = try runtime.callMethod(name, on: .int(1))
		} catch {
			raised = true
		}
		let fault = runtime.takeFault()
		let secondTake = runtime.takeFault()
		#expect(raised)
		#expect(fault?.code == .methodNotFound)
		#expect(fault?.message.contains("zzz") == true)
		#expect(secondTake == nil)
	}

	@Test func methodOnAbsentValueReportsAFault() throws {
		var runtime = try makeRuntime(.plain)
		let defined = runtime.symbols.intern("defined")
		var raised = false
		do {
			_ = try runtime.callMethod(defined, on: .absent)
		} catch {
			raised = true
		}
		let fault = runtime.takeFault()
		#expect(raised)
		#expect(fault?.code == .methodNotFound)
	}

	@Test func nativeMethodCanFail() throws {
		var runtime = try makeRuntime(.plain)
		let name = runtime.symbols.intern("explode")
		runtime.addMethod("explode", to: .mu) { (inner: inout Runtime, _: Arguments) throws(Raise) -> Value in
			throw inner.fail(.invalidOperand, "exploded")
		}
		var raised = false
		do {
			_ = try runtime.callMethod(name, on: .int(1))
		} catch {
			raised = true
		}
		let fault = runtime.takeFault()
		#expect(raised)
		#expect(fault == InternalFault(code: .invalidOperand, message: "exploded"))
	}

	@Test func nativeFunctionsAreRegisteredWithDiagnosticNames() throws {
		var runtime = try makeRuntime(.plain)
		let before = runtime.natives.count
		let id = runtime.addMethod("named", to: .num) { _, _ in Value.int(0) }
		let after = runtime.natives.count
		let name = runtime.natives.name(of: id)
		#expect(after == before + 1)
		#expect(name == "Num.named")
	}

	// MARK: Strings

	@Test(arguments: HeapMode.allCases)
	func stringsSurviveCollectionsInARuntime(mode: HeapMode) throws {
		var runtime = try makeRuntime(mode)
		let value = runtime.heap.makeStr("durable")
		_ = runtime.heap.addPermanentRoot(value)
		runtime.heap.collect()
		runtime.heap.collect()
		let text = runtime.heap.string(of: value)
		let name = runtime.typeName(of: value)
		let defined = runtime.heap.isDefined(value)
		#expect(text == "durable")
		#expect(name == "Str")
		#expect(defined)
	}

	// MARK: Scalar

	@Test func descriptorRecordsItsDeclaration() throws {
		var runtime = try makeRuntime(.plain)
		let anyObject = runtime.core.anyObject
		let descriptor = runtime.makeDescriptor(constraint: .mu, defaultValue: .object(anyObject), name: "$x")
		_ = runtime.heap.addPermanentRoot(.object(descriptor))
		let header = runtime.heap.header(of: descriptor)
		let flags = DescriptorFlags(rawValue: header.aux)
		let constraint = runtime.heap.field(descriptor, DescriptorLayout.constraint)
		let defaultValue = runtime.heap.field(descriptor, DescriptorLayout.defaultValue)
		let nameValue = runtime.heap.field(descriptor, DescriptorLayout.name)
		let name = runtime.heap.string(of: nameValue)
		let muObject = runtime.types.typeObject(of: .mu)
		#expect(header.typeID == .containerDescriptor)
		#expect(Int(header.fieldCount) == DescriptorLayout.fieldCount)
		#expect(flags.contains(.rw))
		#expect(flags.contains(.unconstrained))
		#expect(constraint == .object(muObject))
		#expect(defaultValue == .object(anyObject))
		#expect(name == "$x")
	}

	@Test func constrainedReadOnlyDescriptorHasNoSpecialFlags() throws {
		var runtime = try makeRuntime(.plain)
		let descriptor = runtime.makeDescriptor(constraint: .int, defaultValue: .int(0), name: "$n", isRW: false)
		let flags = DescriptorFlags(rawValue: runtime.heap.aux(of: descriptor))
		#expect(!flags.contains(.rw))
		#expect(!flags.contains(.unconstrained))
	}

	@Test func defaultDescriptorIsUntypedAndWritable() throws {
		let runtime = try makeRuntime(.plain)
		let descriptor = runtime.core.defaultDescriptor
		let flags = DescriptorFlags(rawValue: runtime.heap.aux(of: descriptor))
		let defaultValue = runtime.heap.field(descriptor, DescriptorLayout.defaultValue)
		let anyObject = runtime.core.anyObject
		#expect(flags.contains(.rw))
		#expect(flags.contains(.unconstrained))
		#expect(defaultValue == .object(anyObject))
	}

	@Test(arguments: HeapMode.allCases)
	func scalarStartsWithTheDefaultOfItsDescriptor(mode: HeapMode) throws {
		var runtime = try makeRuntime(mode)
		let descriptor = runtime.makeDescriptor(constraint: .int, defaultValue: .int(99), name: "$n")
		let scalar = makeRootedScalar(&runtime, descriptor: descriptor)
		let header = runtime.heap.header(of: scalar.ref)
		let content = runtime.heap.decont(scalar)
		let linked = runtime.heap.field(scalar.ref, ScalarLayout.descriptor)
		#expect(scalar.isContainer)
		#expect(header.typeID == .scalar)
		#expect(Int(header.fieldCount) == ScalarLayout.fieldCount)
		#expect(content == .int(99))
		#expect(linked == .object(descriptor))
	}

	@Test(arguments: HeapMode.allCases)
	func scalarKeepsItsDescriptorAlive(mode: HeapMode) throws {
		var runtime = try makeRuntime(mode)
		let anyObject = runtime.core.anyObject
		let descriptor = runtime.makeDescriptor(constraint: .mu, defaultValue: .object(anyObject), name: "$kept")
		let scalar = makeRootedScalar(&runtime, descriptor: descriptor)
		runtime.heap.collect()
		runtime.heap.collect()
		let descriptorAlive = runtime.heap.isLiveObject(descriptor)
		let nameValue = runtime.heap.field(descriptor, DescriptorLayout.name)
		let name = runtime.heap.string(of: nameValue)
		let scalarAlive = runtime.heap.isLiveObject(scalar.ref)
		#expect(descriptorAlive)
		#expect(scalarAlive)
		#expect(name == "$kept")
	}

	@Test(arguments: HeapMode.allCases)
	func assignmentStoresTheValueAndNilRestoresTheDefault(mode: HeapMode) throws {
		var runtime = try makeRuntime(mode)
		let anyObject = runtime.core.anyObject
		let defaultDescriptor = runtime.core.defaultDescriptor
		let scalar = makeRootedScalar(&runtime, descriptor: defaultDescriptor)
		try runtime.assign(.int(5), to: scalar)
		let stored = runtime.heap.decont(scalar)
		let nilValue = runtime.nilValue
		try runtime.assign(nilValue, to: scalar)
		let restored = runtime.heap.decont(scalar)
		#expect(stored == .int(5))
		#expect(restored == .object(anyObject))
	}

	@Test func nilRestoresTheDefaultOfThatDeclaration() throws {
		var runtime = try makeRuntime(.plain)
		let descriptor = runtime.makeDescriptor(constraint: .int, defaultValue: .int(99), name: "$n")
		let scalar = makeRootedScalar(&runtime, descriptor: descriptor)
		try runtime.assign(.int(1), to: scalar)
		let nilValue = runtime.nilValue
		try runtime.assign(nilValue, to: scalar)
		let restored = runtime.heap.decont(scalar)
		#expect(restored == .int(99))
	}

	@Test func assigningAContainerStoresItsContent() throws {
		var runtime = try makeRuntime(.plain)
		let defaultDescriptor = runtime.core.defaultDescriptor
		let source = makeRootedScalar(&runtime, descriptor: defaultDescriptor)
		let target = makeRootedScalar(&runtime, descriptor: defaultDescriptor)
		try runtime.assign(.num(2.5), to: source)
		try runtime.assign(source, to: target)
		let raw = runtime.heap.field(target.ref, ScalarLayout.value)
		#expect(!raw.isContainer)
		#expect(raw == .num(2.5))
	}

	@Test func typeConstraintIsChecked() throws {
		var runtime = try makeRuntime(.plain)
		let descriptor = runtime.makeDescriptor(constraint: .int, defaultValue: .int(0), name: "$n")
		let scalar = makeRootedScalar(&runtime, descriptor: descriptor)
		try runtime.assign(.int(1), to: scalar)
		// Bool is a subtype of Int.
		try runtime.assign(.bool(true), to: scalar)
		let accepted = runtime.heap.decont(scalar)

		var raised = false
		do {
			try runtime.assign(.num(1.5), to: scalar)
		} catch {
			raised = true
		}
		let fault = runtime.takeFault()
		let unchanged = runtime.heap.decont(scalar)
		#expect(accepted == .bool(true))
		#expect(raised)
		#expect(fault?.code == .typeCheckFailed)
		#expect(unchanged == .bool(true))
	}

	@Test func unconstrainedContainerAcceptsAnyValue() throws {
		var runtime = try makeRuntime(.plain)
		let defaultDescriptor = runtime.core.defaultDescriptor
		let scalar = makeRootedScalar(&runtime, descriptor: defaultDescriptor)
		let text = runtime.heap.makeStr("text")
		try runtime.assign(text, to: scalar)
		let afterStr = runtime.heap.decont(scalar)
		try runtime.assign(.num(2), to: scalar)
		let afterNum = runtime.heap.decont(scalar)
		#expect(afterStr == text)
		#expect(afterNum == .num(2))
	}

	@Test func assignmentToANonContainerOrReadOnlyContainerFails() throws {
		var runtime = try makeRuntime(.plain)
		var raisedOnValue = false
		do {
			try runtime.assign(.int(1), to: .int(2))
		} catch {
			raisedOnValue = true
		}
		let valueFault = runtime.takeFault()

		let descriptor = runtime.makeDescriptor(constraint: .mu, defaultValue: .int(3), name: "$ro", isRW: false)
		let scalar = makeRootedScalar(&runtime, descriptor: descriptor)
		var raisedOnReadOnly = false
		do {
			try runtime.assign(.int(1), to: scalar)
		} catch {
			raisedOnReadOnly = true
		}
		let readOnlyFault = runtime.takeFault()
		let unchanged = runtime.heap.decont(scalar)
		#expect(raisedOnValue)
		#expect(valueFault?.code == .readOnlyAssignment)
		#expect(raisedOnReadOnly)
		#expect(readOnlyFault?.code == .exception)
		#expect(readOnlyFault?.typeName == "X::AdHoc")
		#expect(readOnlyFault?.message == "Cannot assign to a readonly variable or a value")
		#expect(unchanged == .int(3))
	}

	@Test(arguments: HeapMode.allCases)
	func scalarAndItsContentSurviveCollections(mode: HeapMode) throws {
		var runtime = try makeRuntime(mode)
		let anyObject = runtime.core.anyObject
		let descriptor = runtime.makeDescriptor(constraint: .mu, defaultValue: .object(anyObject), name: "$s")
		let scalar = makeRootedScalar(&runtime, descriptor: descriptor)
		let text = runtime.heap.makeStr("hello")
		// The string is reachable only through the scalar from here on.
		try runtime.assign(text, to: scalar)
		runtime.heap.collect()
		runtime.heap.collect()
		let content = runtime.heap.decont(scalar)
		let alive = runtime.heap.isLiveObject(text.ref)
		let readBack = runtime.heap.string(of: content)
		#expect(alive)
		#expect(readBack == "hello")

		// Overwriting the content lets the string go and finalizes its payload.
		let finalizedBefore = runtime.heap.statistics.finalizedPayloads
		try runtime.assign(.int(1), to: scalar)
		runtime.heap.collect()
		let stillAlive = runtime.heap.isLiveObject(text.ref)
		let finalizedAfter = runtime.heap.statistics.finalizedPayloads
		#expect(!stillAlive)
		#expect(finalizedAfter == finalizedBefore + 1)
	}

	@Test func unrootedScalarIsCollected() throws {
		var runtime = try makeRuntime(.plain)
		let descriptor = runtime.makeDescriptor(constraint: .mu, defaultValue: .absent, name: "$gone")
		let scalar = runtime.makeScalar(descriptor: descriptor)
		runtime.heap.collect()
		let scalarAlive = runtime.heap.isLiveObject(scalar.ref)
		let descriptorAlive = runtime.heap.isLiveObject(descriptor)
		#expect(!scalarAlive)
		#expect(!descriptorAlive)
	}

	// MARK: Independence

	@Test func twoRuntimesShareNothing() throws {
		// Exact numbers of collections are stated below.
		var first = try makeRuntime(.exact)
		var second = try makeRuntime(.exact)

		let localType = try first.defineType(name: "OnlyInFirst", parents: [.cool])
		let name = first.symbols.intern("onlyInFirst")
		first.addMethod("onlyInFirst", to: .mu) { _, _ in Value.int(1) }
		let firstCount = first.types.count
		let secondCount = second.types.count
		let secondSymbol = second.symbols.lookup("onlyInFirst")
		let secondName = second.symbols.intern("onlyInFirst")
		let secondMethod = second.findMethod(secondName, on: .int(1))
		let firstMethod = first.findMethod(name, on: .int(1))
		// The second runtime has the types every runtime starts with.
		#expect(localType.raw == UInt32(secondCount + 1))
		#expect(firstCount == secondCount + 1)
		#expect(secondCount >= startingTypeCount)
		#expect(secondSymbol == nil)
		#expect(!secondMethod.isPresent)
		#expect(firstMethod.isPresent)

		// Each heap holds its own strings, whatever the reference values are.
		let one = first.heap.makeStr("in the first")
		let two = second.heap.makeStr("in the second")
		_ = first.heap.addPermanentRoot(one)
		_ = second.heap.addPermanentRoot(two)
		first.heap.collect()
		let firstCollections = first.heap.statistics.collections
		let secondCollections = second.heap.statistics.collections
		second.heap.collect()
		second.heap.collect()
		let secondCollectionsLater = second.heap.statistics.collections
		let firstCollectionsLater = first.heap.statistics.collections
		let oneText = first.heap.string(of: one)
		let twoText = second.heap.string(of: two)
		#expect(oneText == "in the first")
		#expect(twoText == "in the second")
		#expect(firstCollections == 1)
		#expect(secondCollections == 0)
		#expect(secondCollectionsLater == 2)
		#expect(firstCollectionsLater == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func collectionInOneRuntimeLeavesTheOtherIntact(mode: HeapMode) throws {
		var first = try makeRuntime(mode)
		var second = try makeRuntime(mode)
		let text = second.heap.makeStr("untouched")
		_ = second.heap.addPermanentRoot(text)
		let defaultDescriptor = second.core.defaultDescriptor
		let scalar = makeRootedScalar(&second, descriptor: defaultDescriptor)
		for _ in 0..<5 {
			first.heap.collect()
		}
		for index in 0..<50 {
			_ = first.heap.makeStr("churn \(index)")
		}
		let content = second.heap.string(of: text)
		let scalarAlive = second.heap.isLiveObject(scalar.ref)
		let secondCollections = second.heap.statistics.collections
		#expect(content == "untouched")
		#expect(scalarAlive)
		// Only the second runtime's own allocations collect there.
		if mode.isStress {
			#expect(secondCollections > 0)
		} else {
			#expect(secondCollections == 0)
		}
	}
}
