// Tests of what the core offers the regex engine and its compiler: the
// instruction set and its text form, the numbers the instructions share, byte
// constants, the match target, the `Match` and `Regex` objects, `Regex.ACCEPTS`
// and the register of `$/` of the caller.

import RakuKitCore
import Testing

struct ShapeCase: Sendable, CustomTestStringConvertible {
	let opcode: RegexOpcode
	let shape: RegexOperandShape

	init(_ opcode: RegexOpcode, _ shape: RegexOperandShape) {
		self.opcode = opcode
		self.shape = shape
	}

	var testDescription: String { opcode.mnemonic }
}

private let shapeCases: [ShapeCase] = [
	ShapeCase(.rxEnter, .jump),
	ShapeCase(.rxScan, .jump),
	ShapeCase(.rxAdvance, .plain),
	ShapeCase(.rxLiteral, .constant),
	ShapeCase(.rxClass, .plain),
	ShapeCase(.rxAnchor, .plain),
	ShapeCase(.rxSplit, .jump),
	ShapeCase(.rxFail, .plain),
	ShapeCase(.rxLoopCheck, .plain),
	ShapeCase(.rxBuiltinRule, .constant),
	ShapeCase(.rxPass, .plain),
	ShapeCase(.rxJump, .jump),
	ShapeCase(.rxLiteralFold, .constant),
	ShapeCase(.rxCharClass, .constant),
	ShapeCase(.rxCapture, .constant),
	ShapeCase(.rxCaptureTable, .constant),
	ShapeCase(.rxMark, .immediate),
	ShapeCase(.rxCommit, .immediate),
	ShapeCase(.rxRelease, .immediate),
	ShapeCase(.rxRestorePosition, .immediate),
	ShapeCase(.rxCheckPosition, .immediate),
	ShapeCase(.rxStepBack, .plain),
	ShapeCase(.rxLoopInit, .immediate),
	ShapeCase(.rxLoopTest, .jump),
	ShapeCase(.rxLoopNext, .jump),
	ShapeCase(.rxBounds, .plain),
	ShapeCase(.rxAltBegin, .plain),
	ShapeCase(.rxAltRecord, .plain),
	ShapeCase(.rxAltDispatch, .plain),
	ShapeCase(.rxAltBranch, .jump),
	ShapeCase(.rxBackref, .constant),
	ShapeCase(.rxSubResult, .constant),
	ShapeCase(.rxSetMatch, .plain),
	ShapeCase(.rxBoundsFrom, .plain),
	ShapeCase(.rxAt, .immediate),
	ShapeCase(.rxResume, .plain),
	ShapeCase(.rxLtm, .constant),
	ShapeCase(.rxCursor, .plain),
	ShapeCase(.rxOverride, .constant),
	ShapeCase(.rxAction, .constant),
	ShapeCase(.rxProto, .constant),
	ShapeCase(.rxProtoNext, .plain),
	ShapeCase(.rxPassResult, .plain),
]

struct LiteralBytesCase: Sendable, CustomTestStringConvertible {
	let text: String
	let bytes: [UInt8]

	init(_ text: String, _ bytes: [UInt8]) {
		self.text = text
		self.bytes = bytes
	}

	var testDescription: String { text.debugDescription }
}

private let literalBytesCases: [LiteralBytesCase] = [
	LiteralBytesCase("", [0, 0, 0, 0]),
	LiteralBytesCase("abc", [3, 0, 0, 0, 0x61, 0x62, 0x63]),
	// The text is in normalization form C: one grapheme of two bytes.
	LiteralBytesCase("e\u{301}", [1, 0, 0, 0, 0xC3, 0xA9]),
	LiteralBytesCase("\u{E9}x", [2, 0, 0, 0, 0xC3, 0xA9, 0x78]),
	// A carriage return with a line feed counts once.
	LiteralBytesCase("\r\n", [1, 0, 0, 0, 0x0D, 0x0A]),
	LiteralBytesCase("a b", [3, 0, 0, 0, 0x61, 0x20, 0x62]),
]

struct GraphemeCountCase: Sendable, CustomTestStringConvertible {
	let text: String
	let count: Int

	init(_ text: String, _ count: Int) {
		self.text = text
		self.count = count
	}

	var testDescription: String { text.debugDescription }
}

private let graphemeCountCases: [GraphemeCountCase] = [
	GraphemeCountCase("", 0),
	GraphemeCountCase("abc", 3),
	GraphemeCountCase("e\u{301}x", 2),
	GraphemeCountCase("\r\n", 1),
	GraphemeCountCase("a\r\nb", 3),
	GraphemeCountCase("\n\n", 2),
	GraphemeCountCase("\u{1F468}\u{200D}\u{1F469}!", 2),
	GraphemeCountCase("\u{4E2D}\u{6587}", 2),
]

// `(regex, topic) -> topic ~~ regex` with `$/` of the code in register 2:
// the code returns what `$/` holds afterwards.
private func assembleSmartMatch(_ runtime: inout Runtime, declaringMatch: Bool) throws -> Value {
	let accepts = runtime.symbols.intern("ACCEPTS")
	var builder = CodeBuilder(name: "smartmatch", parameterCount: 2)
	let method = builder.constant(symbol: accepts)
	let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$/")
	let dollar = builder.newRegister()
	let window = builder.newRegisters(2)
	let result = builder.newRegister()
	if declaringMatch {
		builder.matchRegister = dollar
	}
	builder.emit(.newScalar, dollar, descriptor)
	builder.emit(.move, window, builder.parameter(0))
	builder.emit(.move, window.advanced(by: 1), builder.parameter(1))
	builder.emitCallMethod(method, window, argumentCount: 2)
	builder.emit(.decont, result, dollar)
	builder.emit(.ret, result)
	return try assembleCode(&runtime, builder)
}

@Suite("Regex instructions and objects")
struct RegexInstructionTests {
	// MARK: The instruction set

	@Test func thereAreFortyThreeInstructionsNumberedFromZero() {
		#expect(RegexOpcode.allCases.count == 43)
		for (position, opcode) in RegexOpcode.allCases.enumerated() {
			#expect(Int(opcode.rawValue) == position, "\(opcode)")
		}
		let names = RegexOpcode.allCases.map(\.mnemonic)
		#expect(Set(names).count == names.count)
		#expect(RegexOpcode.rxEnter.mnemonic == "rxEnter")
		#expect(RegexOpcode.rxBuiltinRule.mnemonic == "rxBuiltinRule")
	}

	@Test(arguments: shapeCases)
	func everyInstructionHasItsShape(testCase: ShapeCase) {
		#expect(testCase.opcode.shape == testCase.shape)
	}

	@Test func theShapesCoverEveryInstructionOnce() {
		#expect(shapeCases.map(\.opcode) == RegexOpcode.allCases)
	}

	@Test func theFrameOfARegexHasAFixedLayout() {
		#expect(RegexFrame.target == 0)
		#expect(RegexFrame.position == 1)
		#expect(RegexFrame.flags == 2)
		#expect(RegexFrame.from == 3)
		#expect(RegexFrame.top == 4)
		#expect(RegexFrame.base == 5)
		#expect(RegexFrame.codeBase == 6)
		#expect(RegexFrame.captures == 7)
		#expect(RegexFrame.result == 8)
		#expect(RegexFrame.subMatches == 9)
		#expect(RegexFrame.cursor == 10)
		#expect(RegexFrame.count == 11)
		#expect(RegexFrame.parameterCount == 3)
		#expect(RegexFrame.methodParameterCount == 1)
		#expect(RegexCallFlags.scan == 1)
		#expect(RegexCallFlags.resumable == 2)
	}

	// MARK: Emission and the text form

	@Test(arguments: HeapMode.allCases)
	func everyKindOfRegexInstructionIsEmittedAndShown(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "all regex instructions", parameterCount: 3)
		builder.closureType = .regex
		builder.reserveRegisters(RegexFrame.count)
		_ = builder.constant(string: "x")
		let name = builder.constant(string: "name")
		_ = builder.constant(int: 7)
		let bytes = builder.constant(bytes: [1, 2, 3, 4, 5])
		let done = builder.newLabel()
		builder.emitRegex(.rxEnter, to: done)
		builder.emitRegex(.rxScan, to: done)
		builder.emitRegex(.rxAdvance)
		builder.emitRegex(.rxLiteral, 0, constant: bytes)
		builder.emitRegex(.rxClass, Int(RegexClassCode.word.rawValue), 0, 0)
		builder.emitRegex(.rxAnchor, Int(RegexAnchorCode.endOfString.rawValue))
		builder.emitRegex(.rxSplit, to: done)
		builder.emitRegex(.rxFail)
		builder.emitRegex(.rxLoopCheck)
		builder.emitRegex(.rxBuiltinRule, RegexBindingCode.operand(.ident, .capture), constant: name)
		builder.emitRegex(.rxPass)
		builder.emitRegex(.rxJump, to: done)
		builder.bind(done)
		builder.emit(.loadNil, Register(RegexFrame.result))
		builder.emit(.ret, Register(RegexFrame.result))
		let code = try assembleCode(&runtime, builder)
		let lines = runtime.disassemble(code.ref)
		let count = runtime.heap.instructionCount(of: code.ref)
		let type = runtime.heap.closureType(of: code.ref)
		#expect(lines == [
			"rxEnter 0, @12",
			"rxScan 0, @12",
			"rxAdvance 0, 0, 0",
			"rxLiteral 0, k3 (5 bytes)",
			"rxClass 2, 0, 0",
			"rxAnchor 1, 0, 0",
			"rxSplit 0, @12",
			"rxFail 0, 0, 0",
			"rxLoopCheck 0, 0, 0",
			"rxBuiltinRule 12, k1 (\"name\")",
			"rxPass 0, 0, 0",
			"rxJump 0, @12",
			"loadNil r8",
			"ret r8",
		])
		#expect(count == 14)
		#expect(type == .regex)
	}

	@Test func aJumpBackIsShownWithItsTarget() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "loop", parameterCount: 3)
		builder.reserveRegisters(RegexFrame.count)
		let top = builder.newLabel()
		builder.bind(top)
		builder.emitRegex(.rxAdvance)
		builder.emitRegex(.rxJump, to: top)
		builder.emit(.ret, Register(RegexFrame.result))
		let code = try assembleCode(&runtime, builder)
		let lines = runtime.disassemble(code.ref)
		#expect(lines == ["rxAdvance 0, 0, 0", "rxJump 0, @0", "ret r8"])
	}

	@Test func operandsOfThreeNumbersKeepAllThree() throws {
		var runtime = try makeVMRuntime(.plain)
		var builder = CodeBuilder(name: "numbers", parameterCount: 3)
		builder.reserveRegisters(RegexFrame.count)
		builder.emitRegex(.rxClass, 65535, 1, 300)
		builder.emit(.ret, Register(RegexFrame.result))
		let code = try assembleCode(&runtime, builder)
		let lines = runtime.disassemble(code.ref)
		#expect(lines == ["rxClass 65535, 1, 300", "ret r8"])
	}

	@Test func theNumbersTheInstructionsShareAreComplete() {
		#expect(RegexClassCode.allCases.count == 15)
		#expect(RegexAnchorCode.allCases.count == 8)
		#expect(RegexRuleCode.allCases.count == 17)
		#expect(RegexBindingCode.allCases.count == 4)
		#expect(RegexClassCode.word.rawValue == 2)
		#expect(RegexAnchorCode.endOfString.rawValue == 1)
		#expect(RegexRuleCode.ident.rawValue == 12)
		#expect(RegexBindingCode.operand(.ident, .capture) == 12)
		#expect(RegexBindingCode.operand(.ident, .lookahead) == 12 + 2 * 256)
		#expect(RegexBindingCode.operand(.alpha, .negatedLookahead) == 0 + 3 * 256)
	}

	@Test(arguments: RegexRuleCode.allCases)
	func aRuleIsFoundByItsName(rule: RegexRuleCode) {
		#expect(RegexRuleCode(name: rule.name) == rule)
		#expect(rule.canMatchEmpty == [.ws, .wb, .ww, .same].contains(rule))
	}

	@Test func theRulesThatTakeNoOrManyCharactersHaveNoSingleCharacterClass() {
		for rule in RegexRuleCode.allCases {
			let isSingle = ![.ident, .ws, .wb, .ww, .same].contains(rule)
			#expect((rule.singleCharacterClass != nil) == isSingle, "\(rule)")
		}
		#expect(RegexRuleCode(name: "wb") == .wb)
		#expect(RegexRuleCode(name: "ww") == .ww)
		#expect(RegexRuleCode(name: "same") == .same)
	}

	@Test func theWordBoundaryAnchorsFollowTheLineAnchors() {
		let codes = RegexAnchorCode.allCases
		#expect(codes.suffix(4) == [.leftWordBoundary, .rightWordBoundary, .wordBoundary, .notWordBoundary])
	}

	@Test func aCaptureEventIsTheLowByteOfItsOperandAndAListIsOneBitAbove() {
		#expect(RegexCaptureEvent.allCases.count == 6)
		#expect(RegexCaptureEvent.allCases.map(\.rawValue) == [0, 1, 2, 3, 4, 5])
		#expect(RegexCaptureEvent.listFlag == 0x100)
		for event in RegexCaptureEvent.allCases {
			#expect(event.rawValue & RegexCaptureEvent.listFlag == 0)
		}
	}

	@Test func theOperandOfARuleCarriesTheListFlagApartFromTheBinding() {
		let plain = RegexBindingCode.operand(.alpha, .capture)
		let list = RegexBindingCode.operand(.alpha, .capture, isList: true)
		#expect(RegexBindingCode.listFlag == 0x8000)
		#expect(list == plain | 0x8000)
		#expect(RegexBindingCode.operand(.ident, .nonCapturing, isList: true) == 12 | (1 << 8) | 0x8000)
	}

	@Test func aNameThatIsNoRuleIsNotFound() {
		#expect(RegexRuleCode(name: "nonesuch") == nil)
		#expect(RegexRuleCode(name: "") == nil)
		#expect(RegexRuleCode(name: "Alpha") == nil)
	}

	// MARK: Byte constants

	@Test(arguments: HeapMode.allCases)
	func aByteConstantIsACellOfPlainBytes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var builder = CodeBuilder(name: "bytes", parameterCount: 0)
		let small = builder.constant(bytes: [1, 2, 3, 4, 5])
		let empty = builder.constant(bytes: [])
		var long: [UInt8] = []
		for index in 0..<300 {
			long.append(UInt8(truncatingIfNeeded: index))
		}
		let large = builder.constant(bytes: long)
		let result = builder.newRegister()
		builder.emit(.loadConst, result, small)
		builder.emit(.loadConst, result, empty)
		builder.emit(.loadConst, result, large)
		builder.emit(.ret, result)
		let code = try assembleCode(&runtime, builder)
		runtime.heap.collect()
		let first = runtime.heap.constant(small.index, of: code.ref)
		let second = runtime.heap.constant(empty.index, of: code.ref)
		let third = runtime.heap.constant(large.index, of: code.ref)
		var areBytes: [Bool] = []
		for constant in [first, second, third] {
			areBytes.append(runtime.heap.isBytes(constant))
		}
		let firstBytes = Array(runtime.heap.bytes(of: first.ref))
		let secondBytes = Array(runtime.heap.bytes(of: second.ref))
		let thirdBytes = Array(runtime.heap.bytes(of: third.ref))
		#expect(areBytes == [true, true, true])
		#expect(firstBytes == [1, 2, 3, 4, 5])
		#expect(secondBytes.isEmpty)
		#expect(thirdBytes == long)
	}

	@Test(arguments: HeapMode.allCases)
	func aCellOfBytesCanBeMadeFromSwift(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let cell = runtime.heap.makeBytes([9, 8, 7])
		keepAlive(&runtime.heap, cell)
		runtime.heap.collect()
		let isBytes = runtime.heap.isBytes(.object(cell))
		let bytes = Array(runtime.heap.bytes(of: cell))
		let text = rootedString(&runtime, "abc")
		let textIsBytes = runtime.heap.isBytes(text)
		let intIsBytes = runtime.heap.isBytes(.int(1))
		#expect(isBytes)
		#expect(bytes == [9, 8, 7])
		#expect(!textIsBytes)
		#expect(!intIsBytes)
	}

	@Test(arguments: literalBytesCases)
	func theConstantOfALiteralHoldsTheCountAndTheNormalizedText(testCase: LiteralBytesCase) {
		#expect(RegexText.literalConstant(testCase.text) == testCase.bytes)
	}

	// MARK: The match target

	@Test(arguments: HeapMode.allCases, graphemeCountCases)
	func aMatchTargetCountsGraphemes(mode: HeapMode, testCase: GraphemeCountCase) throws {
		var runtime = try makeVMRuntime(mode)
		let text = rootedString(&runtime, testCase.text)
		let made = try runtime.makeMatchTarget(for: text)
		let target = keepValue(&runtime, made)
		let isTarget = runtime.heap.isMatchTarget(target)
		let count = runtime.heap.graphemeCount(ofMatchTarget: target.ref)
		let whole = runtime.heap.text(ofMatchTarget: target.ref, from: 0, to: count)
		let source = runtime.heap.source(ofMatchTarget: target.ref)
		#expect(isTarget)
		#expect(count == testCase.count)
		#expect(whole == testCase.text)
		#expect(source == text)
	}

	@Test(arguments: HeapMode.allCases)
	func aPartOfTheTextIsCutOutByGraphemePositions(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let text = rootedString(&runtime, "a\r\ne\u{301}z")
		let made = try runtime.makeMatchTarget(for: text)
		let target = keepValue(&runtime, made)
		let crlf = runtime.heap.text(ofMatchTarget: target.ref, from: 1, to: 2)
		let accent = runtime.heap.text(ofMatchTarget: target.ref, from: 2, to: 3)
		let tail = runtime.heap.text(ofMatchTarget: target.ref, from: 1, to: 4)
		let clamped = runtime.heap.text(ofMatchTarget: target.ref, from: -5, to: 100)
		let empty = runtime.heap.text(ofMatchTarget: target.ref, from: 2, to: 2)
		let backwards = runtime.heap.text(ofMatchTarget: target.ref, from: 3, to: 1)
		#expect(crlf == "\r\n")
		#expect(accent == "\u{E9}")
		#expect(tail == "\r\n\u{E9}z")
		#expect(clamped == "a\r\n\u{E9}z")
		#expect(empty.isEmpty)
		#expect(backwards.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func aMatchTargetCanBeMadeFromTheContentOfAContainer(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let text = rootedString(&runtime, "abc")
		let container = try makeContainer(&runtime, holding: text)
		let made = try runtime.makeMatchTarget(for: container)
		let target = keepValue(&runtime, made)
		let count = runtime.heap.graphemeCount(ofMatchTarget: target.ref)
		let source = runtime.heap.source(ofMatchTarget: target.ref)
		#expect(count == 3)
		#expect(source == text)
	}

	@Test func onlyAStringBecomesAMatchTarget() throws {
		var runtime = try makeVMRuntime(.plain)
		var fault: InternalFault?
		do throws(Raise) {
			_ = try runtime.makeMatchTarget(for: .int(5))
		} catch {
			fault = runtime.takeFault()
		}
		let text = rootedString(&runtime, "abc")
		let isTargetOfString = runtime.heap.isMatchTarget(text)
		let isTargetOfInt = runtime.heap.isMatchTarget(.int(1))
		#expect(fault?.code == .invalidOperand)
		#expect(!isTargetOfString)
		#expect(!isTargetOfInt)
	}

	@Test(arguments: HeapMode.allCases)
	func theTargetOfAMatchIsKeptAliveByTheMatch(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let regex = try assembleRegex(&runtime, source: "/b/", [lit("b")])
		let outcome = try runRegexValue(&runtime, regex, "abc")
		let match = try #require(outcome.returned)
		runtime.heap.collect()
		runtime.heap.collect()
		let orig = try invokeMethod(&runtime, "orig", on: match)
		#expect(textOf(&runtime, orig) == "abc")
	}

	// MARK: Match and Regex

	@Test(arguments: HeapMode.allCases)
	func aMatchKnowsItsPartAndItsText(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let regex = try assembleRegex(&runtime, source: "/b+/", [plus(lit("b"))])
		let outcome = try runRegexValue(&runtime, regex, "abbc")
		let match = try #require(outcome.returned)
		let from = try invokeMethod(&runtime, "from", on: match)
		let to = try invokeMethod(&runtime, "to", on: match)
		let pos = try invokeMethod(&runtime, "pos", on: match)
		let str = try invokeMethod(&runtime, "Str", on: match)
		let gist = try invokeMethod(&runtime, "gist", on: match)
		let orig = try invokeMethod(&runtime, "orig", on: match)
		let truth = try invokeMethod(&runtime, "Bool", on: match)
		let name = runtime.typeName(of: match)
		#expect(from == .int(1))
		#expect(to == .int(3))
		#expect(pos == .int(3))
		#expect(textOf(&runtime, str) == "bb")
		#expect(textOf(&runtime, gist) == "｢bb｣")
		#expect(textOf(&runtime, orig) == "abbc")
		#expect(truth == .bool(true))
		#expect(name == "Match")
	}

	@Test func theTypeObjectOfMatchIsNoMatch() throws {
		var runtime = try makeVMRuntime(.plain)
		let typeObject = Value.object(runtime.types.typeObject(of: .match))
		let nilValue = runtime.nilValue
		let isMatchOfType = runtime.isMatch(typeObject)
		let isMatchOfNil = runtime.isMatch(nilValue)
		let isMatchOfInt = runtime.isMatch(.int(1))
		let truth = try invokeMethod(&runtime, "Bool", on: typeObject)
		let gist = try invokeMethod(&runtime, "gist", on: typeObject)
		var fault: InternalFault?
		do throws(Raise) {
			_ = try invokeMethodRaising(&runtime, "Str", on: typeObject)
		} catch {
			fault = runtime.takeFault()
		}
		#expect(!isMatchOfType)
		#expect(!isMatchOfNil)
		#expect(!isMatchOfInt)
		#expect(truth == .bool(false))
		#expect(textOf(&runtime, gist) == "(Match)")
		#expect(fault?.code == .unsupported)
	}

	@Test func matchAndRegexAreCoreTypesWithTheirParents() throws {
		let runtime = try makeVMRuntime(.plain)
		let regexIsMethod = runtime.types.isSubtype(.regex, of: .method)
		let regexIsCode = runtime.types.isSubtype(.regex, of: .code)
		let methodIsRoutine = runtime.types.isSubtype(.method, of: .routine)
		let matchIsCool = runtime.types.isSubtype(.match, of: .cool)
		let matchIsCode = runtime.types.isSubtype(.match, of: .code)
		#expect(regexIsMethod)
		#expect(regexIsCode)
		#expect(methodIsRoutine)
		#expect(matchIsCool)
		#expect(!matchIsCode)
	}

	@Test(arguments: HeapMode.allCases)
	func aRegexShowsTheTextItWasWrittenAs(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let regex = try assembleRegex(&runtime, source: "/ <alpha> /", [rule(.alpha, .capture)])
		let typeObject = Value.object(runtime.types.typeObject(of: .regex))
		let gist = try invokeMethod(&runtime, "gist", on: regex)
		let raku = try invokeMethod(&runtime, "raku", on: regex)
		let typeGist = try invokeMethod(&runtime, "gist", on: typeObject)
		let name = runtime.typeName(of: regex)
		#expect(textOf(&runtime, gist) == "/ <alpha> /")
		#expect(textOf(&runtime, raku) == "/ <alpha> /")
		#expect(textOf(&runtime, typeGist) == "(Regex)")
		#expect(name == "Regex")
	}

	// MARK: ACCEPTS

	@Test(arguments: HeapMode.allCases)
	func acceptsMatchesAnywhereInTheTopic(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let regex = try assembleRegex(&runtime, source: "/b/", [lit("b")])
		let hit = rootedString(&runtime, "abc")
		let miss = rootedString(&runtime, "xyz")
		let matched = try invokeMethod(&runtime, "ACCEPTS", on: regex, [hit])
		let missed = try invokeMethod(&runtime, "ACCEPTS", on: regex, [miss])
		let nilValue = runtime.nilValue
		let isMatch = runtime.isMatch(matched)
		let from = try invokeMethod(&runtime, "from", on: matched)
		#expect(isMatch)
		#expect(from == .int(1))
		#expect(missed == nilValue)
	}

	@Test(arguments: HeapMode.allCases)
	func acceptsMatchesTheStringAnIntBecomes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let five = try assembleRegex(&runtime, source: "/5/", [lit("5")])
		let log = CallLog()
		runtime.outputHandler = { _, text in
			log.texts.append(text)
		}
		let hit = try invokeMethod(&runtime, "ACCEPTS", on: five, [.int(25)])
		let miss = try invokeMethod(&runtime, "ACCEPTS", on: five, [.int(7)])
		let typeObject = Value.object(runtime.types.typeObject(of: .int))
		let ofType = try invokeMethod(&runtime, "ACCEPTS", on: five, [typeObject])
		let nilValue = runtime.nilValue
		let isMatch = runtime.isMatch(hit)
		let to = try invokeMethod(&runtime, "to", on: hit)
		#expect(isMatch)
		#expect(to == .int(2))
		#expect(miss == nilValue)
		// A type object has no digits: no match, and a warning.
		#expect(ofType == nilValue)
		#expect(log.texts.count == 1)
		#expect(log.texts.first?.hasPrefix("Use of uninitialized value of type Int in string context") == true)
	}

	@Test(arguments: HeapMode.allCases)
	func acceptsTakesTheContentOfAContainer(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let regex = try assembleRegex(&runtime, source: "/b/", [lit("b")])
		let text = rootedString(&runtime, "abc")
		let container = try makeContainer(&runtime, holding: text)
		let matched = try invokeMethod(&runtime, "ACCEPTS", on: regex, [container])
		let isMatch = runtime.isMatch(matched)
		#expect(isMatch)
	}

	@Test func acceptsTakesExactlyOneArgument() throws {
		var runtime = try makeVMRuntime(.plain)
		let regex = try assembleRegex(&runtime, source: "/b/", [lit("b")])
		var fault: InternalFault?
		do throws(Raise) {
			_ = try invokeMethodRaising(&runtime, "ACCEPTS", on: regex, [])
		} catch {
			fault = runtime.takeFault()
		}
		#expect(fault?.code == .wrongArgumentCount)
	}

	@Test func theTypeObjectOfRegexAcceptsRegexes() throws {
		var runtime = try makeVMRuntime(.plain)
		let regex = try assembleRegex(&runtime, source: "/b/", [lit("b")])
		let typeObject = Value.object(runtime.types.typeObject(of: .regex))
		let ofRegex = try invokeMethod(&runtime, "ACCEPTS", on: typeObject, [regex])
		let ofInt = try invokeMethod(&runtime, "ACCEPTS", on: typeObject, [.int(1)])
		#expect(ofRegex == .bool(true))
		#expect(ofInt == .bool(false))
	}

	// MARK: The $/ of the caller

	@Test(arguments: HeapMode.allCases)
	func acceptsSetsTheMatchVariableOfTheCode(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let regex = try assembleRegex(&runtime, source: "/b/", [lit("b")])
		let program = try assembleSmartMatch(&runtime, declaringMatch: true)
		let hit = rootedString(&runtime, "abc")
		let miss = rootedString(&runtime, "xyz")
		let afterHit = runCodeKeepingResult(&runtime, program, [regex, hit])
		let afterMiss = runCodeKeepingResult(&runtime, program, [regex, miss])
		let matchValue = try #require(afterHit.returned)
		let isMatch = runtime.isMatch(matchValue)
		let text = runtime.matchedText(of: matchValue)
		let nilValue = runtime.nilValue
		#expect(isMatch)
		#expect(text == "b")
		// A match that fails sets it to Nil, so a stale match never stays.
		#expect(afterMiss == .value(nilValue))
	}

	@Test(arguments: HeapMode.allCases)
	func codeThatDeclaredNoMatchVariableIsLeftAlone(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let regex = try assembleRegex(&runtime, source: "/b/", [lit("b")])
		let program = try assembleSmartMatch(&runtime, declaringMatch: false)
		let hit = rootedString(&runtime, "abc")
		let outcome = runCode(&runtime, program, [regex, hit])
		let anyObject = Value.object(runtime.core.anyObject)
		#expect(outcome == .value(anyObject))
	}

	@Test func theRegisterOfTheMatchVariableIsPartOfTheCode() throws {
		var runtime = try makeVMRuntime(.plain)
		let declaring = try assembleSmartMatch(&runtime, declaringMatch: true)
		let silent = try assembleSmartMatch(&runtime, declaringMatch: false)
		let declared = runtime.heap.matchRegister(of: declaring.ref)
		let undeclared = runtime.heap.matchRegister(of: silent.ref)
		#expect(declared == 2)
		#expect(undeclared == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func setCallerMatchStoresWhatItIsGivenWithoutTheChecksOfAnAssignment(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let store = runtime.registerRoutine("test:store") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			inner.setCallerMatch(arguments[0])
			return .int(0)
		}
		// The variable only takes an Int in an assignment.
		var builder = CodeBuilder(name: "store", parameterCount: 1)
		let descriptor = builder.constant(descriptorWithConstraint: .int, defaultType: .int, name: "$/")
		let dollar = builder.newRegister()
		let window = builder.newRegister()
		let result = builder.newRegister()
		builder.matchRegister = dollar
		builder.emit(.newScalar, dollar, descriptor)
		builder.emit(.move, window, builder.parameter(0))
		builder.emitCallNative(store, window, argumentCount: 1)
		builder.emit(.decont, result, dollar)
		builder.emit(.ret, result)
		let program = try assembleCode(&runtime, builder)
		let text = rootedString(&runtime, "not an Int")
		let nilValue = runtime.nilValue
		let ofText = runCode(&runtime, program, [text])
		let ofNil = runCode(&runtime, program, [nilValue])
		let ofInt = runCode(&runtime, program, [.int(5)])
		#expect(ofText == .value(text))
		#expect(ofNil == .value(nilValue))
		#expect(ofInt == .value(.int(5)))
	}

	@Test(arguments: HeapMode.allCases)
	func setCallerMatchReachesOnlyTheTopmostFrame(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let store = runtime.registerRoutine("test:store") { (inner: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			inner.setCallerMatch(arguments[0])
			return .int(0)
		}
		// inner() stores; it declares no variable of its own.
		var innerBuilder = CodeBuilder(name: "inner", parameterCount: 0)
		let five = innerBuilder.newRegister()
		innerBuilder.emitLoadInt(five, 5)
		innerBuilder.emitCallNative(store, five, argumentCount: 1)
		innerBuilder.emit(.ret, five)
		let inner = try assembleCode(&runtime, innerBuilder)

		// outer() declares the variable and calls inner().
		var outerBuilder = CodeBuilder(name: "outer", parameterCount: 0)
		let function = outerBuilder.constant(rooted: inner)
		let descriptor = outerBuilder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "$/")
		let dollar = outerBuilder.newRegister()
		let window = outerBuilder.newRegister()
		let result = outerBuilder.newRegister()
		outerBuilder.matchRegister = dollar
		outerBuilder.emit(.newScalar, dollar, descriptor)
		outerBuilder.emit(.loadConst, window, function)
		outerBuilder.emitCall(window, argumentCount: 0)
		outerBuilder.emit(.decont, result, dollar)
		outerBuilder.emit(.ret, result)
		let outer = try assembleCode(&runtime, outerBuilder)
		let outcome = runCode(&runtime, outer)
		let anyObject = Value.object(runtime.core.anyObject)
		#expect(outcome == .value(anyObject))
	}

	@Test func setCallerMatchWithoutAnyFrameDoesNothing() throws {
		var runtime = try makeVMRuntime(.plain)
		runtime.setCallerMatch(.int(1))
		let nilValue = runtime.nilValue
		runtime.setCallerMatch(nilValue)
		let depth = runtime.frameDepth
		#expect(depth == 0)
	}
}

// Calls a method and lets a failure through.
private func invokeMethodRaising(_ runtime: inout Runtime, _ name: String, on value: Value, _ arguments: [Value] = []) throws(Raise) -> Value {
	let symbol = runtime.symbols.intern(name)
	return try runtime.callMethod(symbol, on: value, arguments)
}
