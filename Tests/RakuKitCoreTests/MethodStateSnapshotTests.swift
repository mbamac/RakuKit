// Tests of a snapshot of classes that have what methods brought with them: a
// delegating attribute, a `FALLBACK` added after the declaration, a `multi`
// submethod, and the `BUILD` two roles brought with one signature.
//
// Every test runs with the plain heap and with the stress heap.

import RakuKitCore
import Testing

// Writes a snapshot of what `build` made, reads it into a fresh runtime,
// checks that both are in the same state and hands the copy to `check`.
private func written<Made>(
	_ mode: HeapMode,
	_ build: (inout Runtime) throws -> Made,
	_ check: (inout Runtime, Made) throws -> Void
) throws {
	var source = try makeVMRuntime(mode)
	let baseline = source.captureBaseline()
	let made = try build(&source)
	let snapshot = try source.captureSnapshot(baseline: baseline)
	let encoded = source.encodeSnapshot(snapshot)
	let bytes = try #require(encoded, "the snapshot has a written form")
	let digest = source.stateDigest()

	var copy = try makeVMRuntime(mode)
	let copyBaseline = copy.captureBaseline()
	let decoded = decodeBytes(bytes, by: copy, baseline: copyBaseline)
	let image = try #require(decoded, "the bytes are a snapshot")
	try copy.adopt(image, baseline: copyBaseline)
	let differing = copy.stateDigest().differingSections(from: digest)
	#expect(differing.isEmpty, "differing sections: \(differing)")
	copy.heap.collect()
	try check(&copy, made)
}

// A `FALLBACK` of `owner`, `(self, $name)`, that returns `tag`.
private func fallbackReturning(_ runtime: inout Runtime, _ owner: TypeID, _ tag: Int64) throws -> Value {
	var builder = CodeBuilder(name: "FALLBACK", parameterCount: 2)
	builder.closureType = .method
	builder.declareParameter(0, name: "self", type: owner)
	builder.declareParameter(1, name: "$name", type: .any)
	let result = builder.newRegister()
	builder.emitLoadInt(result, tag)
	builder.emit(.ret, result)
	let code = try assembleCode(&runtime, builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

private func writtenCall(_ runtime: inout Runtime, _ name: String, on invocant: Value) -> RunOutcome {
	let symbol = runtime.symbols.intern(name)
	do throws(Raise) {
		let value = try runtime.callWrittenMethod(symbol, on: invocant)
		return .value(keepValue(&runtime, value))
	} catch {
		return .fault(runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded"))
	}
}

@Suite("Snapshot of what methods brought")
struct MethodStateSnapshotTests {
	@Test(arguments: HeapMode.allCases)
	func aDelegatingAttributeStillDelegates(mode: HeapMode) throws {
		try written(mode, { source -> (inner: TypeID, outer: TypeID, index: Int) in
			let inner = try composedClass(&source, "Inner")
			try source.addCodeMethod("greet", to: inner, try tagMethod(&source, inner, 10))
			let outer = try source.declareClass(name: "Outer")
			let index = try newAttribute(&source, AttributeDeclaration(name: "inner"), in: outer)
			source.delegateAll(toAttribute: index, of: outer)
			source.composeClass(outer)
			return (inner, outer, index)
		}, { copy, made in
			let target = try madeInstance(&copy, made.inner)
			let object = try madeInstance(&copy, made.outer)
			try attributeWrite(&copy, object, made.outer, made.index, target)
			let outcome = writtenCall(&copy, "greet", on: object)
			#expect(outcome.returned == .int(10))
		})
	}

	@Test(arguments: HeapMode.allCases)
	func aFallbackOfTheDeclarationAnswersAndAnAddedOneDoesNot(mode: HeapMode) throws {
		try written(mode, { source -> (declared: TypeID, added: TypeID) in
			let declared = try source.declareClass(name: "A")
			try source.addCodeMethod("FALLBACK", to: declared, try fallbackReturning(&source, declared, 1))
			source.composeClass(declared)
			let added = try composedClass(&source, "B")
			let code = try fallbackReturning(&source, added, 2)
			let how = keepValue(&source, source.metaObject(of: added))
			let typeObject = typeValue(&source, added)
			let name = rootedString(&source, "FALLBACK")
			let outcome = methodOutcome(&source, "add_method", on: how, [typeObject, name, code])
			try #require(outcome.failure == nil, "\(outcome)")
			return (declared, added)
		}, { copy, made in
			let answering = try madeInstance(&copy, made.declared)
			let silent = try madeInstance(&copy, made.added)
			let answered = writtenCall(&copy, "x", on: answering)
			let refused = writtenCall(&copy, "x", on: silent)
			#expect(answered.returned == .int(1))
			#expect(refused.failure?.typeName == "X::Method::NotFound")
		})
	}

	@Test(arguments: HeapMode.allCases)
	func aMultiSubmethodKeepsItsCandidatesAndItsType(mode: HeapMode) throws {
		try written(mode, { source -> TypeID in
			let type = try source.declareClass(name: "A")
			try source.addMultiSubmethod("f", to: type, try tagCandidate(&source, type, .int, 1))
			try source.addMultiSubmethod("f", to: type, try tagCandidate(&source, type, .str, 2))
			source.composeClass(type)
			return type
		}, { copy, made in
			let object = try madeInstance(&copy, made)
			let text = rootedString(&copy, "a")
			let byInt = methodOutcome(&copy, "f", on: object, [.int(1)])
			let byStr = methodOutcome(&copy, "f", on: object, [text])
			let dispatcher = try copy.submethodDispatcher(named: "f", in: made)
			let type = copy.heap.typeID(of: dispatcher)
			#expect(byInt.returned == .int(1))
			#expect(byStr.returned == .int(2))
			#expect(type == .submethod)
		})
	}

	@Test(arguments: HeapMode.allCases)
	func theBuildOfTwoRolesStaysInThePlan(mode: HeapMode) throws {
		try written(mode, { source -> TypeID in
			let first = try bareRole(&source, "R1")
			let second = try bareRole(&source, "R2")
			let type = try source.declareClass(name: "C")
			for role in [first, second] {
				_ = try source.beginComposition(of: role, into: type)
				let candidate = try tagMethod(&source, type, 1)
				try asRole(&source, role, in: type) { runtime in
					_ = try runtime.addMultiSubmethod("BUILD", to: type, candidate)
				}
			}
			source.composeClass(type)
			return type
		}, { copy, type in
			let kinds = copy.constructionPlan(of: type).map { $0.kind }
			let made = try madeInstance(&copy, type)
			let madeType = copy.heap.typeID(of: made)
			#expect(kinds == [.build, .buildTied])
			#expect(madeType == type)
		})
	}

	@Test(arguments: HeapMode.allCases)
	func theNewFieldsAreInTheDigest(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let type = try runtime.declareClass(name: "A")
		let index = try newAttribute(&runtime, AttributeDeclaration(name: "x"), in: type)
		runtime.composeClass(type)
		let before = runtime.stateDigest()
		runtime.delegateAll(toAttribute: index, of: type)
		let after = runtime.stateDigest()
		let differing = after.differingSections(from: before)
		#expect(!differing.isEmpty)
	}
}
