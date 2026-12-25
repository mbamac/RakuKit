// Tests of methods, submethods, `multi` candidates and roles given to a type
// whose declaration is complete: who sees them (objects made before, classes
// derived before, values without an object, mixed objects), what a repeated
// or a conflicting declaration does, and what the remembered choices of a
// dispatcher forget.
//
// The expected values are the rules of the language written out by hand.
// Every test runs with the plain heap and with the stress heap.

import RakuKitCore
import Testing

// MARK: Helpers

/// The methods the failure of a duplicate names.
private enum DuplicateKind: String, CaseIterable, Sendable {
	case method
	case submethod
}

private func duplicateMessage(_ type: String, _ method: String) -> String {
	"Package '\(type)' already has a method '\(method)' (did you mean to declare a multi method?)"
}

private func multiBesideOnlyMessage(_ type: String, _ method: String) -> String {
	"Cannot have a multi candidate for '\(method)' when an only method is also in the package '\(type)'"
}

// A method `(self)` that returns ten times its own tag plus what `callsame`
// gives (0 when there is nothing left), with the record of its call.
private func callingOnMethod(_ runtime: inout Runtime, _ owner: TypeID, _ tag: Int64) throws -> Value {
	var builder = CodeBuilder(name: "m", parameterCount: 2)
	builder.closureType = .method
	builder.bindsSignature = true
	builder.declareParameter(0, name: "self", type: owner)
	var record = ParameterInfo(name: "", type: .any)
	record.kind = .arguments
	record.isOptional = true
	builder.declareParameter(1, record)
	let found = runtime.findRoutine(Runtime.redispatchRoutineName)
	let native = try #require(found)
	let window = builder.newRegisters(2)
	let result = builder.newRegister()
	let next = builder.newRegister()
	let hasNext = builder.newLabel()
	let done = builder.newLabel()
	builder.emitLoadInt(window, RedispatchWord.callsame.rawValue)
	builder.emitCallNative(native, window, argumentCount: 1)
	builder.emitJump(.jumpIfDefined, window, to: hasNext)
	builder.emitLoadInt(next, 0)
	builder.emitJump(to: done)
	builder.bind(hasNext)
	builder.emitCall(window, argumentCount: 0)
	builder.emit(.move, next, window)
	builder.bind(done)
	builder.emitLoadInt(result, tag * 10)
	builder.emit(.add, result, result, next)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// A method that returns a string.
private func textMethod(_ runtime: inout Runtime, _ owner: TypeID, _ text: String) throws -> Value {
	var builder = CodeBuilder(name: "gist", parameterCount: 1)
	builder.closureType = .method
	builder.bindsSignature = true
	builder.ignoresUnexpectedNamed = true
	builder.declareParameter(0, name: "self", type: owner)
	let constant = builder.constant(string: text)
	let result = builder.newRegister()
	builder.emit(.loadConst, result, constant)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

@Suite("Types changed after their declaration: methods")
struct AugmentationTests {
	// MARK: Who sees a method

	@Test(arguments: HeapMode.allCases)
	func aMethodAddedLateIsSeenByEverythingMadeBefore(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let base = try composedClass(&runtime, "Base")
		let child = try composedClass(&runtime, "Child", [base])
		let object = try madeInstance(&runtime, base)
		let derived = try madeInstance(&runtime, child)
		let beforeOnBase = methodOutcome(&runtime, "m", on: object)
		let beforeOnChild = methodOutcome(&runtime, "m", on: derived)
		let method = try tagMethod(&runtime, base, 5)
		try runtime.augmentMethod("m", to: base, method)
		let afterOnBase = methodOutcome(&runtime, "m", on: object)
		let afterOnChild = methodOutcome(&runtime, "m", on: derived)
		let baseType = typeValue(&runtime, base)
		let onType = methodOutcome(&runtime, "m", on: baseType)
		let fresh = try madeInstance(&runtime, child)
		let onFresh = methodOutcome(&runtime, "m", on: fresh)
		let flag = runtime.builtinTypesAreAugmented
		#expect(beforeOnBase.failure?.code == .methodNotFound)
		#expect(beforeOnChild.failure?.code == .methodNotFound)
		#expect(afterOnBase.returned == .int(5))
		#expect(afterOnChild.returned == .int(5))
		#expect(onType.returned == .int(5))
		#expect(onFresh.returned == .int(5))
		// A class of a program is no built-in type.
		#expect(!flag)
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodAddedToAChildHidesTheInheritedOne(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let base = try composedClass(&runtime, "Base")
		let child = try composedClass(&runtime, "Child", [base])
		let inherited = try tagMethod(&runtime, base, 1)
		try runtime.augmentMethod("m", to: base, inherited)
		let object = try madeInstance(&runtime, child)
		let before = methodOutcome(&runtime, "m", on: object)
		let own = try tagMethod(&runtime, child, 2)
		try runtime.augmentMethod("m", to: child, own)
		let after = methodOutcome(&runtime, "m", on: object)
		let onBase = try madeInstance(&runtime, base)
		let ofBase = methodOutcome(&runtime, "m", on: onBase)
		#expect(before.returned == .int(1))
		#expect(after.returned == .int(2))
		#expect(ofBase.returned == .int(1))
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodAddedLateIsSeenByAMixedObject(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let base = try composedClass(&runtime, "Base")
		let role = runtime.declareRole(name: "R")
		let mixin = try runtime.mixinType(base: base, roles: [role])
		runtime.composeClass(mixin)
		let object = try madeInstance(&runtime, base)
		let mixed = keepValue(&runtime, try runtime.applyMixin(object, type: mixin, inPlace: false))
		let before = methodOutcome(&runtime, "m", on: mixed)
		let method = try tagMethod(&runtime, base, 3)
		try runtime.augmentMethod("m", to: base, method)
		let after = methodOutcome(&runtime, "m", on: mixed)
		#expect(before.failure?.code == .methodNotFound)
		#expect(after.returned == .int(3))
	}

	@Test(arguments: HeapMode.allCases)
	func callsameReachesAndLeavesAMethodAddedLate(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let base = try composedClass(&runtime, "Base")
		let child = try composedClass(&runtime, "Child", [base])
		let object = try madeInstance(&runtime, child)
		let lower = try callingOnMethod(&runtime, base, 1)
		try runtime.augmentMethod("m", to: base, lower)
		let upper = try callingOnMethod(&runtime, child, 2)
		try runtime.augmentMethod("m", to: child, upper)
		let outcome = methodOutcome(&runtime, "m", on: object)
		#expect(outcome.returned == .int(30))
	}

	@Test(arguments: HeapMode.allCases)
	func aSubmethodAddedLateAnswersForItsClassOnly(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let base = try composedClass(&runtime, "Base")
		let child = try composedClass(&runtime, "Child", [base])
		let own = try madeInstance(&runtime, base)
		let derived = try madeInstance(&runtime, child)
		let submethod = try tagMethod(&runtime, base, 4)
		try runtime.augmentSubmethod("s", to: base, submethod)
		let onOwn = methodOutcome(&runtime, "s", on: own)
		let onDerived = methodOutcome(&runtime, "s", on: derived)
		#expect(onOwn.returned == .int(4))
		#expect(onDerived.failure?.code == .methodNotFound)
	}

	// MARK: Built-in types

	@Test(arguments: HeapMode.allCases)
	func aMethodAddedToIntAnswersForEveryInteger(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let decimal = runtime.makeInt(decimal: "100000000000000000000")
		let big = keepValue(&runtime, try #require(decimal))
		let before = runtime.builtinTypesAreAugmented
		let method = try tagMethod(&runtime, .int, 8)
		try runtime.augmentMethod("augmented", to: .int, method)
		let small = methodOutcome(&runtime, "augmented", on: .int(5))
		let truth = methodOutcome(&runtime, "augmented", on: .bool(true))
		let large = methodOutcome(&runtime, "augmented", on: big)
		let number = methodOutcome(&runtime, "augmented", on: .num(1.5))
		let after = runtime.builtinTypesAreAugmented
		#expect(!before)
		#expect(after)
		#expect(small.returned == .int(8))
		#expect(truth.returned == .int(8))
		#expect(large.returned == .int(8))
		#expect(number.failure?.code == .methodNotFound)
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodAddedToAnyAnswersForAnObjectOfAClassOfAProgram(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try composedClass(&runtime, "Point")
		let object = try madeInstance(&runtime, point)
		let before = methodOutcome(&runtime, "augmented", on: object)
		let method = try tagMethod(&runtime, .any, 9)
		try runtime.augmentMethod("augmented", to: .any, method)
		let after = methodOutcome(&runtime, "augmented", on: object)
		let onNumber = methodOutcome(&runtime, "augmented", on: .int(1))
		#expect(before.failure?.code == .methodNotFound)
		#expect(after.returned == .int(9))
		#expect(onNumber.returned == .int(9))
	}

	@Test(arguments: HeapMode.allCases)
	func theGistOfAnAugmentedIntIsWhatItsMethodSays(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let note = try assembleRoutineCall(&runtime, "note", argumentCount: 1)
		var written = ""
		runtime.outputHandler = { channel, text in
			if channel == .standardError {
				written += text
			}
		}
		let plain = runCode(&runtime, note, [.int(5)])
		let method = try textMethod(&runtime, .int, "number")
		try runtime.augmentMethod("gist", to: .int, method)
		let augmented = runCode(&runtime, note, [.int(5)])
		#expect(plain.failure == nil)
		#expect(augmented.failure == nil)
		#expect(written == "5\nnumber\n")
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodWrittenInSwiftIsReplacedWithoutAFailure(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try composedClass(&runtime, "Point")
		runtime.addMethod("native", to: point) { _, _ in Value.int(1) }
		let object = try madeInstance(&runtime, point)
		let method = try tagMethod(&runtime, point, 2)
		try runtime.augmentMethod("native", to: point, method)
		let outcome = methodOutcome(&runtime, "native", on: object)
		#expect(outcome.returned == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func aMultiCandidateBesideAMethodWrittenInSwiftIsNotYetPossible(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try composedClass(&runtime, "Point")
		runtime.addMethod("native", to: point) { _, _ in Value.int(1) }
		let candidate = try tagCandidate(&runtime, point, .int, 2)
		let fault = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
			try inner.augmentMultiMethod("native", to: point, candidate)
		}
		#expect(fault?.typeName == "X::NYI")
	}

	@Test(arguments: HeapMode.allCases)
	func aSubmethodOfABuiltInTypeIsNotYetPossible(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let submethod = try tagMethod(&runtime, .int, 1)
		let fault = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
			try inner.augmentSubmethod("s", to: .int, submethod)
		}
		#expect(fault?.typeName == "X::NYI")
	}

	@Test(arguments: HeapMode.allCases)
	func aMultiCandidateAddedToIntIsChosenForAnInteger(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let candidate = try tagCandidate(&runtime, .int, .int, 6)
		try runtime.augmentMultiMethod("pick", to: .int, candidate)
		let outcome = methodOutcome(&runtime, "pick", on: .int(1), [.int(2)])
		let flag = runtime.builtinTypesAreAugmented
		#expect(outcome.returned == .int(6))
		#expect(flag)
	}

	// MARK: Duplicates

	@Test(arguments: HeapMode.allCases)
	func aMethodDeclaredAlreadyIsNotReplaced(mode: HeapMode) throws {
		for kind in DuplicateKind.allCases {
			var runtime = try makeVMRuntime(mode)
			let point = try runtime.declareClass(name: "Point")
			let first = try tagMethod(&runtime, point, 1)
			switch kind {
			case .method: try runtime.addCodeMethod("m", to: point, first)
			case .submethod: try runtime.addSubmethod("m", to: point, first)
			}
			runtime.composeClass(point)
			let second = try tagMethod(&runtime, point, 2)
			let fault = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
				switch kind {
				case .method: try inner.augmentMethod("m", to: point, second)
				case .submethod: try inner.augmentSubmethod("m", to: point, second)
				}
			}
			let object = try madeInstance(&runtime, point)
			let outcome = methodOutcome(&runtime, "m", on: object)
			#expect(fault?.typeName == "X::Method::Duplicate", "\(kind)")
			#expect(fault?.message == duplicateMessage("Point", "m"), "\(kind)")
			#expect(
				fault?.fields == [
					FaultField("method-type", .string(kind.rawValue)), FaultField("method", .string("m")),
					FaultField("typename", .string("Point")),
				], "\(kind)")
			#expect(outcome.returned == .int(1), "\(kind)")
		}
	}

	@Test(arguments: HeapMode.allCases)
	func anOnlyMethodAndAMultiOfTheSameNameDoNotMix(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let only = try runtime.declareClass(name: "Only")
		try runtime.addCodeMethod("m", to: only, try tagMethod(&runtime, only, 1))
		runtime.composeClass(only)
		let many = try runtime.declareClass(name: "Many")
		try runtime.addMultiMethod("m", to: many, try tagCandidate(&runtime, many, nil, 1))
		runtime.composeClass(many)
		let candidate = try tagCandidate(&runtime, only, .int, 2)
		let method = try tagMethod(&runtime, many, 2)
		let beside = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
			try inner.augmentMultiMethod("m", to: only, candidate)
		}
		let over = caughtFault(&runtime) { (inner: inout Runtime) throws(Raise) -> Void in
			try inner.augmentMethod("m", to: many, method)
		}
		#expect(beside?.typeName == "X::AdHoc")
		#expect(beside?.message == multiBesideOnlyMessage("Only", "m"))
		#expect(over?.typeName == "X::AdHoc")
		#expect(over?.message == multiBesideOnlyMessage("Many", "m"))
	}

	@Test(arguments: HeapMode.allCases)
	func theSameCodeAddedAgainIsLetThrough(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try composedClass(&runtime, "Point")
		let method = try tagMethod(&runtime, point, 1)
		try runtime.augmentMethod("m", to: point, method)
		try runtime.augmentMethod("m", to: point, method)
		let candidate = try tagCandidate(&runtime, point, .int, 2)
		let dispatcher = try runtime.augmentMultiMethod("multi", to: point, candidate)
		try runtime.augmentMultiMethod("multi", to: point, candidate)
		let count = runtime.candidates(of: dispatcher).count
		let object = try madeInstance(&runtime, point)
		let single = methodOutcome(&runtime, "m", on: object)
		let multi = methodOutcome(&runtime, "multi", on: object, [.int(1)])
		#expect(count == 1)
		#expect(single.returned == .int(1))
		#expect(multi.returned == .int(2))
	}

	@Test(arguments: HeapMode.allCases)
	func aMethodThatIsOnlyInheritedCanBeAdded(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let base = try runtime.declareClass(name: "Base")
		try runtime.addCodeMethod("m", to: base, try tagMethod(&runtime, base, 1))
		runtime.composeClass(base)
		let child = try composedClass(&runtime, "Child", [base])
		let method = try tagMethod(&runtime, child, 2)
		try runtime.augmentMethod("m", to: child, method)
		let object = try madeInstance(&runtime, child)
		let outcome = methodOutcome(&runtime, "m", on: object)
		#expect(outcome.returned == .int(2))
	}

	// MARK: The natives compiled code calls

	@Test(arguments: HeapMode.allCases)
	func theNativesAddWhatTheFunctionsAdd(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let point = try composedClass(&runtime, "Point")
		let addMethod = try assembleRoutineCall(&runtime, Runtime.augmentMethodRoutineName, argumentCount: 3)
		let addSubmethod = try assembleRoutineCall(&runtime, Runtime.augmentSubmethodRoutineName, argumentCount: 3)
		let addMulti = try assembleRoutineCall(&runtime, Runtime.augmentMultiMethodRoutineName, argumentCount: 3)
		let typeObject = typeValue(&runtime, point)
		let method = try tagMethod(&runtime, point, 1)
		let submethod = try tagMethod(&runtime, point, 2)
		let candidate = try tagCandidate(&runtime, point, .int, 3)
		let first = rootedString(&runtime, "m")
		let second = rootedString(&runtime, "s")
		let third = rootedString(&runtime, "p")
		let ofMethod = runCodeKeepingResult(&runtime, addMethod, [typeObject, first, method])
		let ofSubmethod = runCodeKeepingResult(&runtime, addSubmethod, [typeObject, second, submethod])
		let ofMulti = runCodeKeepingResult(&runtime, addMulti, [typeObject, third, candidate])
		let object = try madeInstance(&runtime, point)
		let m = methodOutcome(&runtime, "m", on: object)
		let s = methodOutcome(&runtime, "s", on: object)
		let p = methodOutcome(&runtime, "p", on: object, [.int(0)])
		let dispatcher = try #require(ofMulti.returned)
		let isDispatcher = runtime.heap.isDispatcher(dispatcher)
		#expect(ofMethod.returned == method)
		#expect(ofSubmethod.returned == submethod)
		#expect(isDispatcher)
		#expect(m.returned == .int(1))
		#expect(s.returned == .int(2))
		#expect(p.returned == .int(3))
	}

	// MARK: multi

	@Test(arguments: HeapMode.allCases)
	func aCandidateAddedToABaseReachesAChildWithCandidatesOfItsOwn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let base = try runtime.declareClass(name: "Base")
		try runtime.addMultiMethod("m", to: base, try tagCandidate(&runtime, base, .any, 1))
		runtime.composeClass(base)
		let child = try runtime.declareClass(name: "Child", parents: [base])
		try runtime.addMultiMethod("m", to: child, try tagCandidate(&runtime, child, .str, 2))
		runtime.composeClass(child)
		let ofBase = try madeInstance(&runtime, base)
		let ofChild = try madeInstance(&runtime, child)
		// Both choices are remembered before the candidate comes.
		let baseBefore = methodOutcome(&runtime, "m", on: ofBase, [.int(5)])
		let childBefore = methodOutcome(&runtime, "m", on: ofChild, [.int(5)])
		let start = runtime.vmStatistics
		let baseAgain = methodOutcome(&runtime, "m", on: ofBase, [.int(5)])
		let childAgain = methodOutcome(&runtime, "m", on: ofChild, [.int(5)])
		let remembered = runtime.vmStatistics
		let candidate = try tagCandidate(&runtime, base, .int, 3)
		try runtime.augmentMultiMethod("m", to: base, candidate)
		let forgotten = runtime.vmStatistics
		let baseAfter = methodOutcome(&runtime, "m", on: ofBase, [.int(5)])
		let childAfter = methodOutcome(&runtime, "m", on: ofChild, [.int(5)])
		let walked = runtime.vmStatistics
		#expect(baseBefore.returned == .int(1))
		#expect(childBefore.returned == .int(1))
		#expect(baseAgain.returned == .int(1))
		#expect(childAgain.returned == .int(1))
		#expect(remembered.multiCacheHits - start.multiCacheHits == 2)
		#expect(baseAfter.returned == .int(3))
		#expect(childAfter.returned == .int(3))
		#expect(walked.multiCacheMisses - forgotten.multiCacheMisses == 2)
	}

	@Test(arguments: HeapMode.allCases)
	func aChildWithAProtoOfItsOwnIsNotGivenTheCandidateOfItsBase(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let base = try runtime.declareClass(name: "Base")
		try runtime.addMultiMethod("m", to: base, try tagCandidate(&runtime, base, .int, 1))
		runtime.composeClass(base)
		let child = try runtime.declareClass(name: "Child", parents: [base])
		let own = keepValue(&runtime, try runtime.methodDispatcher(named: "m", in: child, inheriting: false))
		let proto = try tagMethod(&runtime, child, 0)
		let native = runtime.intrinsics.setProto
		let setProto = try assembleNativeForwarder(&runtime, native, argumentCount: 2)
		let protoSet = runCode(&runtime, setProto, [own, proto])
		try runtime.addMultiMethod("m", to: child, try tagCandidate(&runtime, child, .str, 2))
		runtime.composeClass(child)
		let candidate = try tagCandidate(&runtime, base, .any, 3)
		try runtime.augmentMultiMethod("m", to: base, candidate)
		let baseDispatcher = keepValue(&runtime, try runtime.methodDispatcher(named: "m", in: base))
		let baseCount = runtime.candidates(of: baseDispatcher).count
		let childCount = runtime.candidates(of: own).count
		#expect(protoSet.failure == nil)
		#expect(baseCount == 2)
		#expect(childCount == 1)
	}

	// MARK: A role given to a composed class

	@Test(arguments: HeapMode.allCases)
	func aRoleGivenToAComposedClassChangesTheChoiceOfADispatcher(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let role = runtime.declareRole(name: "R")
		var body = CodeBuilder(name: "role body", parameterCount: 1)
		body.declareParameter(0, name: "$class", type: .any)
		let unused = body.newRegister()
		body.emitLoadInt(unused, 0)
		body.emit(.ret, unused)
		let code = try assembleCode(&runtime, body)
		try runtime.addRoleCandidate(makeRootedClosure(&runtime, of: code.ref), to: role)
		let point = try composedClass(&runtime, "Point")
		let object = try madeInstance(&runtime, point)
		let dispatcher = runtime.makeDispatcher(name: "pick")
		keepAlive(&runtime.heap, dispatcher.ref)
		for (type, tag) in [(role, Int64(1)), (TypeID.any, Int64(2))] {
			var builder = CodeBuilder(name: "candidate \(tag)", parameterCount: 1)
			builder.declareParameter(0, name: "$x", type: type)
			let result = builder.newRegister()
			builder.emitLoadInt(result, tag)
			builder.emit(.ret, result)
			try runtime.addCandidate(try assembleCode(&runtime, builder), to: dispatcher)
		}
		let before = runCode(&runtime, dispatcher, [object])
		let again = runCode(&runtime, dispatcher, [object])
		let remembered = runtime.vmStatistics
		_ = try runtime.beginComposition(of: role, into: point)
		let after = runCode(&runtime, dispatcher, [object])
		let walked = runtime.vmStatistics
		#expect(before.returned == .int(2))
		#expect(again.returned == .int(2))
		#expect(after.returned == .int(1))
		#expect(walked.multiCacheMisses - remembered.multiCacheMisses == 1)
	}
}
