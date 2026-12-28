// Tests of the instruction set, the assembler, the disassembler and the code
// object. Code is mostly built and read back; where the encoding itself is
// the point (labels, far jumps) it is also run once.

import RakuKitCore
import Testing

// How an integer is loaded: as an immediate when it fits in 32 bits, from the
// constant pool otherwise.
struct LoadIntCase: Sendable {
	let value: Int64
	let line: String
	let pooled: Bool
}

private let loadIntCases: [LoadIntCase] = [
	LoadIntCase(value: 0, line: "loadInt r0, 0", pooled: false),
	LoadIntCase(value: -1, line: "loadInt r0, -1", pooled: false),
	LoadIntCase(value: 2_147_483_647, line: "loadInt r0, 2147483647", pooled: false),
	LoadIntCase(value: -2_147_483_648, line: "loadInt r0, -2147483648", pooled: false),
	LoadIntCase(value: 2_147_483_648, line: "loadConst r0, k0 (2147483648)", pooled: true),
	LoadIntCase(value: -2_147_483_649, line: "loadConst r0, k0 (-2147483649)", pooled: true),
	LoadIntCase(value: Int64.max, line: "loadConst r0, k0 (9223372036854775807)", pooled: true),
	LoadIntCase(value: Int64.min, line: "loadConst r0, k0 (-9223372036854775808)", pooled: true),
]

// The reach of a fused comparison is 16 bits of instructions; the assembler
// lengthens a farther one to two words. `filler` is the number of
// instructions the jump goes over.
struct FarJumpCase: Sendable {
	let filler: Int
	let isLong: Bool
}

// Layout: `loadInt`, the comparison, `filler` instructions, `ret`; the
// comparison jumps over all the filler. Its offset is the filler count.
private func assembleForwardCompare(_ runtime: inout Runtime, filler: Int) throws -> Value {
	var builder = CodeBuilder(name: "forward", parameterCount: 2)
	let counter = builder.newRegister()
	let end = builder.newLabel()
	builder.emitLoadInt(counter, 0)
	builder.currentLine = 8
	builder.emitJump(.jumpIfLt, builder.parameter(0), builder.parameter(1), to: end)
	builder.currentLine = 0
	var index = 0
	while index < filler {
		builder.emit(.addImm, counter, counter, immediate: 1)
		index += 1
	}
	builder.bind(end)
	builder.emit(.ret, counter)
	return try assembleCode(&runtime, builder)
}

// Layout: three `loadInt`, then the loop body of `filler` instructions plus
// one more, the backward comparison and `ret`. Its offset is -(filler + 2).
// The loop runs three times and adds `filler` to the sum each time.
private func assembleBackwardCompare(_ runtime: inout Runtime, filler: Int) throws -> Value {
	var builder = CodeBuilder(name: "backward", parameterCount: 0)
	let sum = builder.newRegister()
	let counter = builder.newRegister()
	let bound = builder.newRegister()
	let top = builder.newLabel()
	builder.emitLoadInt(sum, 0)
	builder.emitLoadInt(counter, 0)
	builder.emitLoadInt(bound, 3)
	builder.bind(top)
	var index = 0
	while index < filler {
		builder.emit(.addImm, sum, sum, immediate: 1)
		index += 1
	}
	builder.emit(.addImm, counter, counter, immediate: 1)
	builder.emitJump(.jumpIfLt, counter, bound, to: top)
	builder.emit(.ret, sum)
	return try assembleCode(&runtime, builder)
}

@Suite("Bytecode")
struct BytecodeTests {
	// MARK: Instruction set

	@Test func opcodeRawValuesAreConsecutiveFromZero() {
		for (position, opcode) in Opcode.allCases.enumerated() {
			#expect(Int(opcode.rawValue) == position, "\(opcode)")
		}
	}

	@Test func mnemonicsAreTheCaseNamesAndDistinct() {
		let names = Opcode.allCases.map(\.mnemonic)
		#expect(Set(names).count == names.count)
		#expect(Opcode.move.mnemonic == "move")
		#expect(Opcode.loadCurrentCode.mnemonic == "loadCurrentCode")
		#expect(Opcode.jumpIfNotLt.mnemonic == "jumpIfNotLt")
		#expect(Opcode.callNative.mnemonic == "callNative")
	}

	@Test func everyOpcodeHasExactlyOneOperandShape() {
		let groups: [(OperandShape, [Opcode])] = [
			(.register, [.loadNil, .loadCurrentCode, .ret, .handOut]),
			(.registerPair, [.move, .decont, .assign, .neg, .preInc, .preDec, .postInc, .postDec, .toBool, .not]),
			(.registerTriple, [.add, .sub, .mul, .mod, .concat, .numEq, .numNe, .numLt, .numLe, .numGt, .numGe, .atPos]),
			(.registerPairImmediate, [.addImm, .mulImm, .modImm, .item]),
			(.registerImmediate, [.loadInt, .loadCapture]),
			(.registerFlag, [.loadBool]),
			(.registerConstant, [.loadConst, .newScalar, .closure, .newArray]),
			(.jump, [.jump]),
			(.registerJump, [.jumpIfTrue, .jumpIfFalse, .jumpIfDefined]),
			(.registerPairJump, fusedJumpOpcodes),
			(.call, [.call]),
			(.nativeCall, [.callNative]),
			(.methodCall, [.callMethod]),
			(.regex, [.regex]),
			(.control, [.control]),
		]
		var covered: [Opcode] = []
		for (shape, opcodes) in groups {
			for opcode in opcodes {
				#expect(opcode.shape == shape, "\(opcode)")
				covered.append(opcode)
			}
		}
		#expect(covered.count == Opcode.allCases.count)
		#expect(Set(covered).count == Opcode.allCases.count)
	}

	@Test func fusedJumpsComeInNegatedPairs() {
		let pairs: [(Opcode, Opcode)] = [
			(.jumpIfEq, .jumpIfNe),
			(.jumpIfLt, .jumpIfNotLt),
			(.jumpIfLe, .jumpIfNotLe),
			(.jumpIfGt, .jumpIfNotGt),
			(.jumpIfGe, .jumpIfNotGe),
		]
		for (positive, negated) in pairs {
			#expect(positive.invertedJump == negated, "\(positive)")
			#expect(negated.invertedJump == positive, "\(negated)")
		}
		for opcode in Opcode.allCases where !fusedJumpOpcodes.contains(opcode) {
			#expect(opcode.invertedJump == nil, "\(opcode)")
		}
	}

	// MARK: Assembler: registers and counts

	@Test func registersAreNumberedAfterTheParameters() {
		var builder = CodeBuilder(name: "registers", parameterCount: 2)
		let first = builder.newRegister()
		let block = builder.newRegisters(3)
		let next = builder.newRegister()
		let firstParameter = builder.parameter(0)
		let secondParameter = builder.parameter(1)
		#expect(firstParameter.index == 0)
		#expect(secondParameter.index == 1)
		#expect(first.index == 2)
		#expect(block.index == 3)
		#expect(block.advanced(by: 2).index == 5)
		#expect(next.index == 6)
	}

	@Test func reservingRegistersOnlyGrowsTheFrame() {
		var builder = CodeBuilder(name: "reserve", parameterCount: 1)
		builder.reserveRegisters(10)
		let afterReserve = builder.newRegister()
		builder.reserveRegisters(3)
		let afterSmallerReserve = builder.newRegister()
		#expect(afterReserve.index == 10)
		#expect(afterSmallerReserve.index == 11)
	}

	@Test func builderCountsEmittedInstructionsAndStartsWithoutALine() {
		var builder = CodeBuilder(name: "count", parameterCount: 1)
		let result = builder.newRegister()
		let empty = builder.instructionCount
		let line = builder.currentLine
		builder.emit(.move, result, builder.parameter(0))
		builder.emitLoadInt(result, 4)
		builder.emit(.ret, result)
		#expect(empty == 0)
		#expect(line == 0)
		#expect(builder.instructionCount == 3)
	}

	// MARK: Assembler: constant pool

	@Test func constantPoolHoldsEveryKindOfConstant() throws {
		var runtime = try makeVMRuntime(.plain)
		let symbol = runtime.symbols.intern("someMethod")
		var builder = CodeBuilder(name: "pool", parameterCount: 0)
		let integer = builder.constant(int: 1000)
		let sameInteger = builder.constant(int: 1000)
		let otherInteger = builder.constant(int: 1001)
		let number = builder.constant(num: 1.25)
		let text = builder.constant(string: "pool")
		let sameText = builder.constant(string: "pool")
		let method = builder.constant(symbol: symbol)
		let type = builder.constant(typeObject: .str)
		let descriptor = builder.constant(descriptorWithConstraint: .int, defaultType: .int, name: "$n", isRW: false)
		let existing = Value.object(runtime.types.typeObject(of: .cool))
		let rooted = builder.constant(rooted: existing)
		let result = builder.newRegister()
		builder.emit(.loadNil, result)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let ref = code.ref

		let count = runtime.heap.constantCount(of: ref)
		let distinct = Set([
			integer.index, otherInteger.index, number.index, text.index,
			method.index, type.index, descriptor.index, rooted.index,
		])
		#expect(sameInteger.index == integer.index)
		#expect(otherInteger.index != integer.index)
		#expect(sameText.index == text.index)
		#expect(distinct.count == 8)
		#expect(count == 8)

		let integerValue = runtime.heap.constant(integer.index, of: ref)
		let numberValue = runtime.heap.constant(number.index, of: ref)
		let textValue = runtime.heap.constant(text.index, of: ref)
		let methodValue = runtime.heap.constant(method.index, of: ref)
		let typeValue = runtime.heap.constant(type.index, of: ref)
		let rootedValue = runtime.heap.constant(rooted.index, of: ref)
		let strType = Value.object(runtime.types.typeObject(of: .str))
		let isText = runtime.heap.isStr(textValue)
		let textContent = isText ? runtime.heap.string(of: textValue) : ""
		#expect(integerValue == .int(1000))
		#expect(numberValue == .num(1.25))
		#expect(isText)
		#expect(textContent == "pool")
		#expect(methodValue == .int(Int64(symbol.id)))
		#expect(typeValue == strType)
		#expect(rootedValue == existing)
	}

	@Test func descriptorConstantCarriesItsDeclaration() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "descriptors", parameterCount: 0)
		let writable = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$free")
		let readOnly = builder.constant(descriptorWithConstraint: .int, defaultType: .int, name: "$n", isRW: false)
		let result = builder.newRegister()
		builder.emit(.loadNil, result)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let ref = code.ref

		let writableValue = runtime.heap.constant(writable.index, of: ref)
		let readOnlyValue = runtime.heap.constant(readOnly.index, of: ref)
		let writableFlags = DescriptorFlags(rawValue: runtime.heap.aux(of: writableValue.ref))
		let readOnlyFlags = DescriptorFlags(rawValue: runtime.heap.aux(of: readOnlyValue.ref))
		let writableType = runtime.heap.typeID(of: writableValue)
		let writableName = runtime.heap.string(of: runtime.heap.field(writableValue.ref, DescriptorLayout.name))
		let readOnlyName = runtime.heap.string(of: runtime.heap.field(readOnlyValue.ref, DescriptorLayout.name))
		let writableConstraint = runtime.heap.field(writableValue.ref, DescriptorLayout.constraint)
		let readOnlyConstraint = runtime.heap.field(readOnlyValue.ref, DescriptorLayout.constraint)
		let readOnlyDefault = runtime.heap.field(readOnlyValue.ref, DescriptorLayout.defaultValue)
		let writableDefault = runtime.heap.field(writableValue.ref, DescriptorLayout.defaultValue)
		let muObject = Value.object(runtime.types.typeObject(of: .mu))
		let intObject = Value.object(runtime.types.typeObject(of: .int))
		let anyObject = Value.object(runtime.types.typeObject(of: .any))
		#expect(writableType == .containerDescriptor)
		#expect(writableName == "$free")
		#expect(readOnlyName == "$n")
		#expect(writableFlags.contains(.rw))
		#expect(writableFlags.contains(.unconstrained))
		#expect(!readOnlyFlags.contains(.rw))
		#expect(!readOnlyFlags.contains(.unconstrained))
		#expect(writableConstraint == muObject)
		#expect(readOnlyConstraint == intObject)
		#expect(writableDefault == anyObject)
		#expect(readOnlyDefault == intObject)
	}

	@Test(arguments: loadIntCases)
	func integersLoadAsImmediatesOrFromThePool(testCase: LoadIntCase) throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "load", parameterCount: 0)
		let result = builder.newRegister()
		builder.emitLoadInt(result, testCase.value)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let lines = runtime.disassemble(code.ref)
		let constants = runtime.heap.constantCount(of: code.ref)
		let outcome = runCode(&runtime, code)
		#expect(lines[0] == testCase.line)
		#expect(constants == (testCase.pooled ? 1 : 0))
		#expect(outcome == .value(.int(testCase.value)))
	}

	// MARK: Disassembler

	@Test func everyInstructionHasItsTextForm() throws {
		var runtime = try makeVMRuntime(.plain)
		let found = runtime.findRoutine("infix:<+>")
		let plus = try #require(found)
		let strName = runtime.symbols.intern("Str")

		var builder = CodeBuilder(name: "all", parameterCount: 2)
		let text = builder.constant(string: "ok 1")
		let number = builder.constant(num: 2.5)
		let type = builder.constant(typeObject: .int)
		let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$x")
		let method = builder.constant(symbol: strName)
		let p0 = builder.parameter(0)
		let p1 = builder.parameter(1)
		let block = builder.newRegisters(6)
		let t0 = block
		let t1 = block.advanced(by: 1)
		let t2 = block.advanced(by: 2)
		let t3 = block.advanced(by: 3)
		let t4 = block.advanced(by: 4)
		let end = builder.newLabel()

		builder.emit(.move, t0, p0)
		builder.emitLoadInt(t1, -5)
		builder.emitLoadInt(t1, 1 << 40)
		builder.emit(.loadConst, t2, text)
		builder.emit(.loadConst, t2, number)
		builder.emit(.loadConst, t2, type)
		builder.emit(.loadConst, t2, descriptor)
		builder.emitLoadBool(t3, true)
		builder.emitLoadBool(t3, false)
		builder.emit(.loadNil, t3)
		builder.emit(.loadCurrentCode, t3)
		builder.emit(.handOut, t3)
		builder.emit(.decont, t4, p0)
		builder.emit(.newScalar, t4, descriptor)
		builder.emit(.assign, t4, p1)
		builder.emit(.add, t0, p0, p1)
		builder.emit(.sub, t0, p0, p1)
		builder.emit(.mul, t0, p0, p1)
		builder.emit(.mod, t0, p0, p1)
		builder.emit(.concat, t0, p0, p1)
		builder.emit(.addImm, t1, p0, immediate: -1)
		builder.emit(.mulImm, t1, p0, immediate: 3)
		builder.emit(.modImm, t1, p0, immediate: -32768)
		builder.emit(.item, t1, p0, immediate: 1)
		builder.emit(.neg, t1, p0)
		builder.emit(.preInc, t1, t4)
		builder.emit(.preDec, t1, t4)
		builder.emit(.postInc, t1, t4)
		builder.emit(.postDec, t1, t4)
		builder.emit(.numEq, t0, p0, p1)
		builder.emit(.numNe, t0, p0, p1)
		builder.emit(.numLt, t0, p0, p1)
		builder.emit(.numLe, t0, p0, p1)
		builder.emit(.numGt, t0, p0, p1)
		builder.emit(.numGe, t0, p0, p1)
		builder.emit(.toBool, t0, p0)
		builder.emit(.not, t0, p0)
		builder.emitJump(to: end)
		builder.emitJump(.jumpIfTrue, p0, to: end)
		builder.emitJump(.jumpIfFalse, p0, to: end)
		builder.emitJump(.jumpIfDefined, p0, to: end)
		for opcode in fusedJumpOpcodes {
			builder.emitJump(opcode, p0, p1, to: end)
		}
		builder.emitJumpIfPresent(p0, to: end)
		builder.emitLeave(to: end)
		builder.emitJumpIfSunk(p0, to: end)
		builder.emitCall(t0, argumentCount: 1)
		builder.emitCallNative(plus, t0, argumentCount: 2)
		builder.emitCallMethod(method, t0, argumentCount: 1)
		let callSite = builder.constant(callSite: [.positional, .named(strName)])
		builder.emitCallWith(t0, argumentCount: 2, callSite: callSite)
		builder.emitReturnFrom(p0, token: p1)
		builder.emitDispatch(t2, arguments: p1)
		builder.emitLeaveReturn(p0)
		builder.emitEndHandler(p0)
		builder.emitEndLeave()
		builder.emitDefinedness(t2, of: p0)
		builder.emitDeferredEntry(t0)
		builder.emitSelfItem(t2, of: p0)
		// The nested code of a closure is a constant of the enclosing code, a
		// value that exists before the enclosing code is finished.
		var nested = CodeBuilder(name: "nested", parameterCount: 0)
		let nestedResult = nested.newRegister()
		nested.emit(.loadNil, nestedResult)
		nested.emit(.ret, nestedResult)
		let nestedCode = try assembleCode(&runtime, nested)
		let nestedConstant = builder.constant(rooted: nestedCode)
		let captureIndex = builder.capture(register: p0)
		builder.emit(.closure, t0, nestedConstant)
		builder.emitLoadCapture(t0, captureIndex)
		builder.emit(.newArray, t0, descriptor)
		builder.emit(.atPos, t0, p0, p1)
		builder.bind(end)
		builder.emit(.ret, t0)
		let code = try assembleCode(&runtime, builder)

		let head: [String] = [
			"move r2, r0",
			"loadInt r3, -5",
			"loadConst r3, k5 (1099511627776)",
			"loadConst r4, k0 (\"ok 1\")",
			"loadConst r4, k1 (2.5)",
			"loadConst r4, k2 ((Int))",
			"loadConst r4, k3 (<ContainerDescriptor>)",
			"loadBool r5, true",
			"loadBool r5, false",
			"loadNil r5",
			"loadCurrentCode r5",
			"handOut r5",
			"decont r6, r0",
			"newScalar r6, k3 (<ContainerDescriptor>)",
			"assign r6, r1",
			"add r2, r0, r1",
			"sub r2, r0, r1",
			"mul r2, r0, r1",
			"mod r2, r0, r1",
			"concat r2, r0, r1",
			"addImm r3, r0, -1",
			"mulImm r3, r0, 3",
			"modImm r3, r0, -32768",
			"item r3, r0, 1",
			"neg r3, r0",
			"preInc r3, r6",
			"preDec r3, r6",
			"postInc r3, r6",
			"postDec r3, r6",
			"numEq r2, r0, r1",
			"numNe r2, r0, r1",
			"numLt r2, r0, r1",
			"numLe r2, r0, r1",
			"numGt r2, r0, r1",
			"numGe r2, r0, r1",
			"toBool r2, r0",
			"not r2, r0",
		]
		let jumpPrefixes: [String] = [
			"jump",
			"jumpIfTrue r0,",
			"jumpIfFalse r0,",
			"jumpIfDefined r0,",
			"jumpIfEq r0, r1,",
			"jumpIfNe r0, r1,",
			"jumpIfLt r0, r1,",
			"jumpIfNotLt r0, r1,",
			"jumpIfLe r0, r1,",
			"jumpIfNotLe r0, r1,",
			"jumpIfGt r0, r1,",
			"jumpIfNotGt r0, r1,",
			"jumpIfGe r0, r1,",
			"jumpIfNotGe r0, r1,",
			"jumpIfPresent r0,",
			"leaveTo r0,",
			"jumpIfSunk r0,",
		]
		let tail: [String] = [
			"call r2, 1",
			"callNative r2, 2, infix:<+>",
			"callMethod r2, 1, .Str",
			"callWith r2, k6 (16 bytes)",
			"returnFrom r0, r1",
			"dispatch r4, r1",
			"leaveReturn r0, r0",
			"endHandler r0, r0",
			"endLeave r0, r0",
			"definedness r4, r0",
			"deferredEntry r2, r0",
			"selfItem r4, r0",
			"closure r2, k7 (<Code>)",
			"loadCapture r2, 0",
			"newArray r2, k3 (<ContainerDescriptor>)",
			"atPos r2, r0, r1",
			"ret r2",
		]
		let target = head.count + jumpPrefixes.count + tail.count - 1
		var expected = head
		for prefix in jumpPrefixes {
			expected.append("\(prefix) @\(target)")
		}
		expected.append(contentsOf: tail)

		let lines = runtime.disassemble(code.ref)
		let count = runtime.heap.instructionCount(of: code.ref)
		#expect(lines == expected)
		#expect(count == expected.count)
		#expect(builder.instructionCount == expected.count)

		// Whatever opcode is added later has to be given a line above.
		let shown = Set(lines.map { line in
			line.split(separator: " ").first.map(String.init) ?? ""
		})
		// A regex instruction is shown under the name of the regex
		// instruction, never as `regex`; `RegexInstructionTests` lists them.
		// A control instruction is shown under its own name, never as
		// `control`; every one of them has a line above.
		let all = Set(Opcode.allCases.map(\.mnemonic)).subtracting(["regex", "control"]).union(ControlOpcode.allCases.map(\.mnemonic))
		#expect(shown == all)
	}

	// MARK: Labels and jumps

	@Test func forwardJumpSkipsInstructions() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "forward", parameterCount: 0)
		let result = builder.newRegister()
		let skip = builder.newLabel()
		builder.emitLoadInt(result, 1)
		builder.emitJump(to: skip)
		builder.emitLoadInt(result, 2)
		builder.bind(skip)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let lines = runtime.disassemble(code.ref)
		let outcome = runCode(&runtime, code)
		#expect(lines == ["loadInt r0, 1", "jump @3", "loadInt r0, 2", "ret r0"])
		#expect(outcome == .value(.int(1)))
	}

	@Test func definednessInstructionAnswersTrueForPlainValues() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "definedness", parameterCount: 1)
		let value = builder.parameter(0)
		let answer = builder.newRegister()
		builder.emitDefinedness(answer, of: value)
		builder.emit(.ret, answer)
		let code = try assembleCode(&runtime, builder)
		let lines = runtime.disassemble(code.ref)
		#expect(lines == ["definedness r1, r0", "ret r1"])
		#expect(runCode(&runtime, code, [.int(5)]) == .value(.bool(true)))
		#expect(runCode(&runtime, code, [.num(1.5)]) == .value(.bool(true)))
	}

	@Test func backwardJumpRepeatsInstructions() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "backward", parameterCount: 0)
		let counter = builder.newRegister()
		let bound = builder.newRegister()
		let top = builder.newLabel()
		builder.emitLoadInt(counter, 0)
		builder.emitLoadInt(bound, 5)
		builder.bind(top)
		builder.emit(.addImm, counter, counter, immediate: 1)
		builder.emitJump(.jumpIfLt, counter, bound, to: top)
		builder.emit(.ret, counter)
		let code = try assembleCode(&runtime, builder)
		let lines = runtime.disassemble(code.ref)
		let outcome = runCode(&runtime, code)
		#expect(lines == ["loadInt r0, 0", "loadInt r1, 5", "addImm r0, r0, 1", "jumpIfLt r0, r1, @2", "ret r0"])
		#expect(outcome == .value(.int(5)))
	}

	@Test func jumpsOnTruthTargetLabelsInBothDirections() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "truth jumps", parameterCount: 1)
		let flag = builder.parameter(0)
		let result = builder.newRegister()
		let done = builder.newLabel()
		let again = builder.newLabel()
		builder.emitLoadInt(result, 0)
		builder.bind(again)
		builder.emit(.addImm, result, result, immediate: 1)
		builder.emitJump(.jumpIfFalse, flag, to: done)
		builder.emitLoadBool(flag, false)
		builder.emitJump(.jumpIfTrue, flag, to: again)
		builder.bind(done)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let lines = runtime.disassemble(code.ref)
		#expect(lines[2] == "jumpIfFalse r0, @5")
		#expect(lines[4] == "jumpIfTrue r0, @1")
	}

	@Test(arguments: [FarJumpCase(filler: 32767, isLong: false), FarJumpCase(filler: 32768, isLong: true)])
	func forwardFusedJumpIsLengthenedBeyondSixteenBits(testCase: FarJumpCase) throws {
		var runtime = try makeVMRuntime(.plain)
		let filler = testCase.filler
		let code = try assembleForwardCompare(&runtime, filler: filler)
		let ref = code.ref
		let lines = runtime.disassemble(ref)
		let count = runtime.heap.instructionCount(of: ref)
		let firstLine = runtime.heap.line(ofInstruction: 1, in: ref)
		let secondLine = runtime.heap.line(ofInstruction: 2, in: ref)
		let taken = runCode(&runtime, code, [.int(1), .int(2)])
		let notTaken = runCode(&runtime, code, [.int(2), .int(1)])
		#expect(count == filler + (testCase.isLong ? 4 : 3))
		if testCase.isLong {
			#expect(lines[1] == "jumpIfNotLt r0, r1, @3")
			#expect(lines[2] == "jump @\(3 + filler)")
			#expect(secondLine == 8)
		} else {
			#expect(lines[1] == "jumpIfLt r0, r1, @\(2 + filler)")
		}
		#expect(firstLine == 8)
		#expect(taken == .value(.int(0)))
		#expect(notTaken == .value(.int(Int64(filler))))
	}

	@Test(arguments: [FarJumpCase(filler: 32766, isLong: false), FarJumpCase(filler: 32767, isLong: true)])
	func backwardFusedJumpIsLengthenedBeyondSixteenBits(testCase: FarJumpCase) throws {
		var runtime = try makeVMRuntime(.plain)
		let filler = testCase.filler
		let code = try assembleBackwardCompare(&runtime, filler: filler)
		let ref = code.ref
		let lines = runtime.disassemble(ref)
		let count = runtime.heap.instructionCount(of: ref)
		let outcome = runCode(&runtime, code)
		let compare = filler + 4
		#expect(count == filler + (testCase.isLong ? 7 : 6))
		if testCase.isLong {
			#expect(lines[compare] == "jumpIfNotLt r1, r2, @\(compare + 2)")
			#expect(lines[compare + 1] == "jump @3")
		} else {
			#expect(lines[compare] == "jumpIfLt r1, r2, @3")
		}
		#expect(outcome == .value(.int(Int64(3 * filler))))
	}

	@Test func lengtheningOneJumpCanForceAnotherToLengthen() throws {
		// The first comparison reaches exactly 32767 instructions as long as
		// the second one is short. The second reaches 32771 and has to take
		// two words, which pushes the first one over the limit.
		var runtime = try makeVMRuntime(.plain)
		let filler = 32766
		var builder = CodeBuilder(name: "cascade", parameterCount: 2)
		let counter = builder.newRegister()
		let near = builder.newLabel()
		let far = builder.newLabel()
		builder.emitLoadInt(counter, 0)
		builder.emitJump(.jumpIfLt, builder.parameter(0), builder.parameter(1), to: near)
		builder.emitJump(.jumpIfLt, builder.parameter(0), builder.parameter(1), to: far)
		var index = 0
		while index < filler {
			builder.emit(.addImm, counter, counter, immediate: 1)
			index += 1
		}
		builder.bind(near)
		index = 0
		while index < 5 {
			builder.emit(.addImm, counter, counter, immediate: 1)
			index += 1
		}
		builder.bind(far)
		builder.emit(.ret, counter)
		let code = try assembleCode(&runtime, builder)
		let lines = runtime.disassemble(code.ref)
		let count = runtime.heap.instructionCount(of: code.ref)
		let nearAddress = 5 + filler
		let farAddress = nearAddress + 5
		let firstTaken = runCode(&runtime, code, [.int(1), .int(2)])
		let neverTaken = runCode(&runtime, code, [.int(2), .int(1)])
		#expect(count == farAddress + 1)
		#expect(lines[1] == "jumpIfNotLt r0, r1, @3")
		#expect(lines[2] == "jump @\(nearAddress)")
		#expect(lines[3] == "jumpIfNotLt r0, r1, @5")
		#expect(lines[4] == "jump @\(farAddress)")
		#expect(firstTaken == .value(.int(5)))
		#expect(neverTaken == .value(.int(Int64(filler + 5))))
	}

	@Test func nearFusedJumpsStayOneWord() throws {
		var runtime = try makeVMRuntime(.plain)
		let code = try assembleForwardCompare(&runtime, filler: 100)
		let lines = runtime.disassemble(code.ref)
		let count = runtime.heap.instructionCount(of: code.ref)
		#expect(count == 103)
		#expect(lines[1] == "jumpIfLt r0, r1, @102")
	}

	@Test func jumpsOnOneRegisterReachFartherThanSixteenBits() throws {
		var runtime = try makeVMRuntime(.plain)
		let filler = 40000
		var builder = CodeBuilder(name: "far truth", parameterCount: 1)
		let counter = builder.newRegister()
		let end = builder.newLabel()
		builder.emitLoadInt(counter, 0)
		builder.emitJump(.jumpIfTrue, builder.parameter(0), to: end)
		var index = 0
		while index < filler {
			builder.emit(.addImm, counter, counter, immediate: 1)
			index += 1
		}
		builder.bind(end)
		builder.emit(.ret, counter)
		let code = try assembleCode(&runtime, builder)
		let lines = runtime.disassemble(code.ref)
		let count = runtime.heap.instructionCount(of: code.ref)
		let taken = runCode(&runtime, code, [.bool(true)])
		let notTaken = runCode(&runtime, code, [.bool(false)])
		#expect(count == filler + 3)
		#expect(lines[1] == "jumpIfTrue r0, @\(filler + 2)")
		#expect(taken == .value(.int(0)))
		#expect(notTaken == .value(.int(Int64(filler))))
	}

	// MARK: Reading the code object

	@Test func codeObjectAnswersWhatItWasBuiltWith() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "answers", parameterCount: 2)
		_ = builder.newRegisters(3)
		_ = builder.constant(string: "a")
		_ = builder.constant(int: 77)
		let result = builder.parameter(0)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let ref = code.ref
		let registers = runtime.heap.registerCount(of: ref)
		let parameters = runtime.heap.parameterCount(of: ref)
		let constants = runtime.heap.constantCount(of: ref)
		let instructions = runtime.heap.instructionCount(of: ref)
		let name = runtime.heap.name(ofCode: ref)
		let type = runtime.heap.typeID(of: code)
		let isCode = runtime.heap.isCode(code)
		#expect(registers == 5)
		#expect(parameters == 2)
		#expect(constants == 2)
		#expect(instructions == 1)
		#expect(name == "answers")
		#expect(type == .code)
		#expect(isCode)
	}

	@Test func reservedRegistersCountTowardsTheFrame() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(parameterCount: 1)
		builder.reserveRegisters(12)
		builder.emit(.ret, builder.parameter(0))
		let code = try assembleCode(&runtime, builder)
		let registers = runtime.heap.registerCount(of: code.ref)
		let name = runtime.heap.name(ofCode: code.ref)
		#expect(registers == 12)
		#expect(name == "")
	}

	@Test func onlyCodeObjectsAreCode() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "probe", parameterCount: 0)
		let result = builder.newRegister()
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let text = rootedString(&runtime, "text")
		let container = try makeContainer(&runtime, holding: code)
		let nilValue = runtime.nilValue
		let codeType = Value.object(runtime.types.typeObject(of: .code))
		let content = runtime.heap.decont(container)
		let codeIsCode = runtime.heap.isCode(code)
		let intIsCode = runtime.heap.isCode(.int(1))
		let numIsCode = runtime.heap.isCode(.num(1))
		let boolIsCode = runtime.heap.isCode(.bool(true))
		let absentIsCode = runtime.heap.isCode(.absent)
		let textIsCode = runtime.heap.isCode(text)
		let nilIsCode = runtime.heap.isCode(nilValue)
		// A container reference is not code; its content is.
		let containerIsCode = runtime.heap.isCode(container)
		let contentIsCode = runtime.heap.isCode(content)
		// The type object of `Code` is not a code object either.
		let typeObjectIsCode = runtime.heap.isCode(codeType)
		#expect(codeIsCode)
		#expect(!intIsCode)
		#expect(!numIsCode)
		#expect(!boolIsCode)
		#expect(!absentIsCode)
		#expect(!textIsCode)
		#expect(!nilIsCode)
		#expect(!containerIsCode)
		#expect(contentIsCode)
		#expect(!typeObjectIsCode)
	}

	@Test func instructionLinesAreRecordedFromCurrentLine() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "lines", parameterCount: 1)
		let result = builder.newRegister()
		builder.currentLine = 3
		builder.emit(.move, result, builder.parameter(0))
		builder.emitLoadInt(result, 1)
		builder.currentLine = 0
		builder.emit(.neg, result, result)
		builder.currentLine = 12
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let ref = code.ref
		var lines: [Int?] = []
		for instruction in -1...4 {
			lines.append(runtime.heap.line(ofInstruction: instruction, in: ref))
		}
		#expect(lines == [nil, 3, 3, nil, 12, nil])
	}

	@Test func finishingTwiceMakesTwoIndependentObjects() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "twice", parameterCount: 0)
		let text = builder.constant(string: "twice")
		let result = builder.newRegister()
		builder.emit(.loadConst, result, text)
		builder.emit(.ret, result)
		let first = try assembleCode(&runtime, builder)
		let second = try assembleCode(&runtime, builder)
		let firstOutcome = runCode(&runtime, first)
		let secondOutcome = runCode(&runtime, second)
		let firstText = resultString(firstOutcome, &runtime)
		let secondText = resultString(secondOutcome, &runtime)
		#expect(first != second)
		#expect(firstText == "twice")
		#expect(secondText == "twice")
	}

	// MARK: Limits of the format

	@Test func tooManyRegistersAreReported() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "huge", parameterCount: 0)
		builder.reserveRegisters(65536)
		builder.emit(.ret, Register(0))
		var caught: CodeBuilderError?
		do throws(CodeBuilderError) {
			_ = try builder.finish(&runtime)
		} catch {
			caught = error
		}
		#expect(caught == .tooManyRegisters(65536))
	}

	@Test func theLargestFrameIsAccepted() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "largest", parameterCount: 0)
		builder.reserveRegisters(65535)
		builder.emit(.ret, Register(65534))
		let code = try assembleCode(&runtime, builder)
		let registers = runtime.heap.registerCount(of: code.ref)
		#expect(registers == 65535)
	}

	@Test func nativeFunctionBeyondSixteenBitsIsReported() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "far native", parameterCount: 0)
		let result = builder.newRegister()
		builder.emitCallNative(NativeID(raw: 70000), result, argumentCount: 0)
		builder.emit(.ret, result)
		var caught: CodeBuilderError?
		do throws(CodeBuilderError) {
			_ = try builder.finish(&runtime)
		} catch {
			caught = error
		}
		#expect(caught == .nativeOutOfReach(NativeID(raw: 70000)))
	}

	@Test func nativeFunctionAtTheSixteenBitLimitIsAccepted() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "last native", parameterCount: 0)
		let result = builder.newRegister()
		builder.emitCallNative(NativeID(raw: 65535), result, argumentCount: 0)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let lines = runtime.disassemble(code.ref)
		#expect(lines[0] == "callNative r0, 0, <native 65535>")
	}

	@Test func methodNameBeyondSixteenBitsIsReported() throws {
		var runtime = try makeVMRuntime(.plain)
		let symbol = runtime.symbols.intern("far")
		var builder = CodeBuilder(name: "far method", parameterCount: 1)
		// Distinct large integers fill the pool up to index 65535, so the
		// name lands at 65536.
		for index in 0..<65536 {
			_ = builder.constant(int: (1 << 40) + Int64(index))
		}
		let name = builder.constant(symbol: symbol)
		builder.emitCallMethod(name, builder.parameter(0), argumentCount: 1)
		builder.emit(.ret, builder.parameter(0))
		var caught: CodeBuilderError?
		do throws(CodeBuilderError) {
			_ = try builder.finish(&runtime)
		} catch {
			caught = error
		}
		#expect(name.index == 65536)
		#expect(caught == .methodNameOutOfReach(65536))
	}

	@Test func methodNameAtTheSixteenBitLimitIsAccepted() throws {
		var runtime = try makeVMRuntime(.plain)
		let symbol = runtime.symbols.intern("Str")
		var builder = CodeBuilder(name: "last method", parameterCount: 1)
		for index in 0..<65535 {
			_ = builder.constant(int: (1 << 40) + Int64(index))
		}
		let name = builder.constant(symbol: symbol)
		builder.emitCallMethod(name, builder.parameter(0), argumentCount: 1)
		builder.emit(.ret, builder.parameter(0))
		let code = try assembleCode(&runtime, builder)
		let lines = runtime.disassemble(code.ref)
		#expect(name.index == 65535)
		#expect(lines[0] == "callMethod r0, 1, .Str")
	}

	// MARK: Collection

	@Test(arguments: HeapMode.allCases)
	func codeObjectAndItsConstantsSurviveCollections(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "survivor", parameterCount: 0)
		let text = builder.constant(string: "constant text")
		let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$kept")
		let result = builder.newRegister()
		builder.emit(.loadConst, result, text)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		runtime.heap.collect()
		runtime.heap.collect()
		let textValue = runtime.heap.constant(text.index, of: code.ref)
		let descriptorValue = runtime.heap.constant(descriptor.index, of: code.ref)
		let codeAlive = runtime.heap.isLiveObject(code.ref)
		let textAlive = runtime.heap.isLiveObject(textValue.ref)
		let descriptorAlive = runtime.heap.isLiveObject(descriptorValue.ref)
		let keptName = runtime.heap.string(of: runtime.heap.field(descriptorValue.ref, DescriptorLayout.name))
		let outcome = runCode(&runtime, code)
		let returned = resultString(outcome, &runtime)
		#expect(codeAlive)
		#expect(textAlive)
		#expect(descriptorAlive)
		#expect(keptName == "$kept")
		#expect(returned == "constant text")
	}

	@Test func unreferencedCodeObjectIsCollectedWithItsConstants() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "garbage", parameterCount: 0)
		let text = builder.constant(string: "garbage text")
		let result = builder.newRegister()
		builder.emit(.loadConst, result, text)
		builder.emit(.ret, result)
		// Not rooted: nothing allocates between here and the collection.
		let ref = try builder.finish(&runtime)
		let textRef = runtime.heap.constant(text.index, of: ref).ref
		let before = runtime.heap.isLiveObject(ref)
		runtime.heap.collect()
		let codeAfter = runtime.heap.isLiveObject(ref)
		let textAfter = runtime.heap.isLiveObject(textRef)
		#expect(before)
		#expect(!codeAfter)
		#expect(!textAfter)
	}

	@Test(arguments: HeapMode.allCases)
	func codeObjectKeepsAnotherAliveThroughItsConstants(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var innerBuilder = CodeBuilder(name: "inner", parameterCount: 0)
		let innerResult = innerBuilder.newRegister()
		innerBuilder.emit(.ret, innerResult)
		let inner = try innerBuilder.finish(&runtime)
		let innerRoot = keepAlive(&runtime.heap, inner)

		var outerBuilder = CodeBuilder(name: "outer", parameterCount: 0)
		let held = outerBuilder.constant(rooted: .object(inner))
		let outerResult = outerBuilder.newRegister()
		outerBuilder.emit(.loadConst, outerResult, held)
		outerBuilder.emit(.ret, outerResult)
		let outer = try outerBuilder.finish(&runtime)
		let outerRoot = keepAlive(&runtime.heap, outer)

		runtime.heap.removePermanentRoot(innerRoot)
		runtime.heap.collect()
		let innerWhileHeld = runtime.heap.isLiveObject(inner)
		runtime.heap.removePermanentRoot(outerRoot)
		runtime.heap.collect()
		let innerAfter = runtime.heap.isLiveObject(inner)
		let outerAfter = runtime.heap.isLiveObject(outer)
		#expect(innerWhileHeld)
		#expect(!innerAfter)
		#expect(!outerAfter)
	}
	// MARK: Constants of any size

	/// The digit values of decimal text.
	private func decimalDigits(_ text: String) -> [UInt8] {
		text.utf8.map { $0 - 48 }
	}

	@Test("a constant given by digits becomes a big Int when the code is finished", arguments: HeapMode.allCases)
	func bigIntegerConstant(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "big", parameterCount: 0)
		let result = builder.newRegister()
		let constant = builder.constant(integerDigits: decimalDigits("123456789012345678901234567890"), radix: 10)
		builder.emit(.loadConst, result, constant)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let lines = runtime.disassemble(code.ref)
		let outcome = runCodeKeepingResult(&runtime, code)
		let value = try #require(outcome.returned)
		let isBig = runtime.heap.isBigInt(value)
		let text = runtime.heap.intDecimalString(value)
		#expect(lines.first == "loadConst r0, k0 (123456789012345678901234567890)")
		#expect(isBig)
		#expect(text == "123456789012345678901234567890")
	}

	@Test("the digits of a constant in another radix, and its sign", arguments: HeapMode.allCases)
	func integerConstantInAnotherRadix(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "radix", parameterCount: 0)
		let first = builder.newRegister()
		let second = builder.newRegister()
		let hex = builder.constant(integerDigits: [UInt8](repeating: 15, count: 18), radix: 16)
		let negative = builder.constant(integerDigits: decimalDigits("99999999999999999999"), radix: 10, negative: true)
		builder.emit(.loadConst, first, hex)
		builder.emit(.loadConst, second, negative)
		builder.emit(.add, first, first, second)
		builder.emit(.ret, first)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCodeKeepingResult(&runtime, code)
		let value = try #require(outcome.returned)
		// (2^72 - 1) - (10^20 - 1) = 2^72 - 10^20.
		let text = runtime.heap.intDecimalString(value)
		#expect(text == "4622366482869645213696")
	}

	@Test("a constant given by digits that fits in 64 bits is a plain value", arguments: HeapMode.allCases)
	func smallIntegerConstantIsImmediate(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "small", parameterCount: 0)
		let result = builder.newRegister()
		let constant = builder.constant(integerDigits: decimalDigits("9223372036854775807"), radix: 10)
		builder.emit(.loadConst, result, constant)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, code)
		#expect(outcome == .value(.int(Int64.max)))
		var minimum = CodeBuilder(name: "minimum", parameterCount: 0)
		let target = minimum.newRegister()
		let negative = minimum.constant(integerDigits: decimalDigits("9223372036854775808"), radix: 10, negative: true)
		minimum.emit(.loadConst, target, negative)
		minimum.emit(.ret, target)
		let minimumCode = try assembleCode(&runtime, minimum)
		let minimumOutcome = runCode(&runtime, minimumCode)
		#expect(minimumOutcome == .value(.int(Int64.min)))
	}

	/// The numerator and denominator of the `Rat` a one-constant block
	/// returns, and whether it is a `FatRat`; `nil` when it is no rational.
	private func rationalConstantParts(
		_ runtime: inout Runtime, numerator: String, denominator: String, negative: Bool = false
	) throws -> (numerator: String, denominator: String, isFat: Bool)? {
		var builder = CodeBuilder(name: "rational", parameterCount: 0)
		let result = builder.newRegister()
		let constant = builder.constant(rationalNumerator: decimalDigits(numerator), denominator: decimalDigits(denominator), negative: negative)
		builder.emit(.loadConst, result, constant)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		let outcome = runCodeKeepingResult(&runtime, code)
		guard let value = outcome.returned, runtime.heap.isRational(value) else {
			return nil
		}
		let top = runtime.heap.intDecimalString(runtime.heap.numerator(of: value))
		let bottom = runtime.heap.intDecimalString(runtime.heap.denominator(of: value))
		return (top, bottom, runtime.heap.isFatRational(value))
	}

	@Test("a constant given by the digits of a fraction is a Rat in lowest terms, however large the denominator", arguments: HeapMode.allCases)
	func rationalConstant(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let simple = try rationalConstantParts(&runtime, numerator: "15", denominator: "10")
		let negative = try rationalConstantParts(&runtime, numerator: "15", denominator: "10", negative: true)
		// 1234567890123456789012345 / 10^24 reduces by 5 and keeps a
		// denominator beyond 2^64: a literal does not fall back to a Num.
		let large = try rationalConstantParts(&runtime, numerator: "1234567890123456789012345", denominator: "1" + String(repeating: "0", count: 24))
		let whole = try rationalConstantParts(&runtime, numerator: "30", denominator: "10")
		#expect(simple?.numerator == "3")
		#expect(simple?.denominator == "2")
		#expect(simple?.isFat == false)
		#expect(negative?.numerator == "-3")
		#expect(negative?.denominator == "2")
		#expect(large?.numerator == "246913578024691357802469")
		#expect(large?.denominator == "200000000000000000000000")
		#expect(whole?.numerator == "3")
		#expect(whole?.denominator == "1")
	}

	@Test("jumpIfDefined jumps on every value but a type object, and a container is asked about its content", arguments: HeapMode.allCases)
	func jumpOnDefinedness(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleTruthBranch(&runtime, .jumpIfDefined)
		let text = rootedString(&runtime, "text")
		let integer = Value.object(runtime.types.typeObject(of: .int))
		let nilValue = runtime.nilValue
		let filled = try makeContainer(&runtime, holding: .int(0))
		let holdingType = try makeContainer(&runtime, holding: integer)
		let empty = try makeContainer(&runtime)
		let thing = try runtime.defineType(name: "Thing", parents: [.any])
		let instance = makeInstance(&runtime, of: thing)
		let cases: [(String, Value, Bool)] = [
			("Int", .int(0), true), ("Num", .num(0.0), true), ("True", .bool(true), true), ("False", .bool(false), true),
			("Str", text, true), ("instance", instance, true), ("type object", integer, false), ("Nil", nilValue, false),
			("container with 0", filled, true), ("container with a type object", holdingType, false), ("empty container", empty, false),
		]
		for (label, value, defined) in cases {
			let outcome = runCode(&runtime, code, [value])
			#expect(outcome == .value(.int(defined ? 1 : 0)), "\(label)")
		}
	}
}
