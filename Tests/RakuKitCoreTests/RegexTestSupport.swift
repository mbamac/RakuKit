// Helpers of the regex tests: a regex put together by hand from the
// instructions of the engine, the way the regex compiler lays them out, and
// functions that run it and turn the result into something an expectation can
// compare.
//
// The shape of the code is the one the engine expects:
//
//          rxEnter  → failed
//          rxJump   → try        ┐ left out for a regex that can only
//   next:  rxAdvance             │ match at the start of the text
//   try:   rxScan   → next       ┘
//          …the pattern…
//          rxPass
//          ret      r8
//   failed: loadNil r8
//          ret      r8

import RakuKitCore
import Testing

// MARK: A pattern

/// One element of a hand-made pattern.
indirect enum RxNode: Sendable {
	case literal(String)
	case characterClass(RegexClassCode, negated: Bool)
	case anchor(RegexAnchorCode)
	case rule(RegexRuleCode, RegexBindingCode)
	case repeated(RxNode, minimum: Int, maximum: Int?, frugal: Bool)
}

func lit(_ text: String) -> RxNode {
	.literal(text)
}

func cls(_ code: RegexClassCode, negated: Bool = false) -> RxNode {
	.characterClass(code, negated: negated)
}

func rule(_ code: RegexRuleCode, _ binding: RegexBindingCode = .nonCapturing) -> RxNode {
	.rule(code, binding)
}

/// `atom+`
func plus(_ atom: RxNode, frugal: Bool = false) -> RxNode {
	.repeated(atom, minimum: 1, maximum: nil, frugal: frugal)
}

/// `atom*`
func star(_ atom: RxNode, frugal: Bool = false) -> RxNode {
	.repeated(atom, minimum: 0, maximum: nil, frugal: frugal)
}

/// `atom?`
func optional(_ atom: RxNode, frugal: Bool = false) -> RxNode {
	.repeated(atom, minimum: 0, maximum: 1, frugal: frugal)
}

// Tells whether a node can match without taking a character.
private func canMatchEmpty(_ node: RxNode) -> Bool {
	switch node {
	case .literal(let text):
		return text.isEmpty
	case .characterClass, .anchor:
		return false
	case .rule(let code, let binding):
		return code.canMatchEmpty || binding == .lookahead || binding == .negatedLookahead
	case .repeated(let atom, let minimum, _, _):
		return minimum == 0 || canMatchEmpty(atom)
	}
}

// MARK: Assembling

private struct RegexAssembler {
	var builder: CodeBuilder

	init(source: String) {
		builder = CodeBuilder(name: "regex", parameterCount: RegexFrame.parameterCount)
		builder.closureType = .regex
		builder.reserveRegisters(RegexFrame.count)
		// Constant 0: the text the regex shows when it is asked for it.
		_ = builder.constant(string: source)
	}

	mutating func emit(_ node: RxNode) {
		switch node {
		case .literal(let text):
			// An empty literal takes no code.
			if !text.isEmpty {
				let constant = builder.constant(bytes: RegexText.literalConstant(text))
				builder.emitRegex(.rxLiteral, 0, constant: constant)
			}
		case .characterClass(let code, let negated):
			builder.emitRegex(.rxClass, Int(code.rawValue), negated ? 1 : 0)
		case .anchor(let code):
			builder.emitRegex(.rxAnchor, Int(code.rawValue))
		case .rule(let code, let binding):
			let name = builder.constant(string: code.name)
			builder.emitRegex(.rxBuiltinRule, RegexBindingCode.operand(code, binding), constant: name)
		case .repeated(let atom, let minimum, let maximum, let frugal):
			emitRepeated(atom, minimum: minimum, maximum: maximum, frugal: frugal)
		}
	}

	mutating func emitRepeated(_ atom: RxNode, minimum: Int, maximum: Int?, frugal: Bool) {
		switch (minimum, maximum) {
		case (0, 1?):
			let done = builder.newLabel()
			if frugal {
				let once = builder.newLabel()
				builder.emitRegex(.rxSplit, to: once)
				builder.emitRegex(.rxJump, to: done)
				builder.bind(once)
				emit(atom)
			} else {
				builder.emitRegex(.rxSplit, to: done)
				emit(atom)
			}
			builder.bind(done)
		case (0, nil):
			emitRepetition(of: atom, frugal: frugal)
		case (1, nil):
			if canMatchEmpty(atom) {
				emit(atom)
				emitRepetition(of: atom, frugal: frugal)
			} else if frugal {
				let again = builder.newLabel()
				builder.bind(again)
				emit(atom)
				builder.emitRegex(.rxSplit, to: again)
			} else {
				let again = builder.newLabel()
				let done = builder.newLabel()
				builder.bind(again)
				emit(atom)
				builder.emitRegex(.rxSplit, to: done)
				builder.emitRegex(.rxJump, to: again)
				builder.bind(done)
			}
		default:
			preconditionFailure("the test assembler knows only ?, * and +")
		}
	}

	mutating func emitRepetition(of atom: RxNode, frugal: Bool) {
		let checksProgress = canMatchEmpty(atom)
		let again = builder.newLabel()
		let done = builder.newLabel()
		if frugal {
			let turn = builder.newLabel()
			let abandoned = builder.newLabel()
			builder.bind(again)
			builder.emitRegex(.rxSplit, to: turn)
			builder.emitRegex(.rxJump, to: done)
			builder.bind(turn)
			if checksProgress {
				builder.emitRegex(.rxSplit, to: abandoned)
			}
			emit(atom)
			if checksProgress {
				builder.emitRegex(.rxLoopCheck)
			}
			builder.emitRegex(.rxJump, to: again)
			builder.bind(abandoned)
			if checksProgress {
				builder.emitRegex(.rxFail)
			}
		} else {
			builder.bind(again)
			builder.emitRegex(.rxSplit, to: done)
			emit(atom)
			if checksProgress {
				builder.emitRegex(.rxLoopCheck)
			}
			builder.emitRegex(.rxJump, to: again)
		}
		builder.bind(done)
	}
}

/// Assembles a regex from a pattern.
///
/// - Parameters:
///   - source: The text the regex was written as, constant 0 of the code.
///   - nodes: The pattern.
///   - scansFromStart: False for a regex that can only match at the position
///     it is called with, as one that starts with `^`.
/// - Returns: A closure of type `Regex`, rooted.
func assembleRegex(_ runtime: inout Runtime, source: String, _ nodes: [RxNode], scansFromStart: Bool = true) throws -> Value {
	var assembler = RegexAssembler(source: source)
	let failed = assembler.builder.newLabel()
	assembler.builder.emitRegex(.rxEnter, to: failed)
	if scansFromStart {
		let next = assembler.builder.newLabel()
		let attempt = assembler.builder.newLabel()
		assembler.builder.emitRegex(.rxJump, to: attempt)
		assembler.builder.bind(next)
		assembler.builder.emitRegex(.rxAdvance)
		assembler.builder.bind(attempt)
		assembler.builder.emitRegex(.rxScan, to: next)
	}
	for node in nodes {
		assembler.emit(node)
	}
	let result = Register(RegexFrame.result)
	assembler.builder.emitRegex(.rxPass)
	assembler.builder.emit(.ret, result)
	assembler.builder.bind(failed)
	assembler.builder.emit(.loadNil, result)
	assembler.builder.emit(.ret, result)
	let code = try assembleCode(&runtime, assembler.builder)
	return makeRootedClosure(&runtime, of: code.ref)
}

// MARK: Running

/// What a run of a regex came to.
enum RegexRun: Equatable, CustomTestStringConvertible {
	case noMatch
	case matched(from: Int, to: Int, text: String)
	case failed(String)

	var testDescription: String {
		switch self {
		case .noMatch: return "no match"
		case .matched(let from, let to, let text): return "\(text.debugDescription) from \(from) to \(to)"
		case .failed(let reason): return "failed: \(reason)"
		}
	}
}

/// Calls a method by name on a value and roots the result.
func invokeMethod(_ runtime: inout Runtime, _ name: String, on value: Value, _ arguments: [Value] = []) throws -> Value {
	let symbol = runtime.symbols.intern(name)
	let result = try runtime.callMethod(symbol, on: value, arguments)
	return keepValue(&runtime, result)
}

/// The text of a string value.
func textOf(_ runtime: inout Runtime, _ value: Value) -> String {
	let content = runtime.heap.decont(value)
	return runtime.heap.isStr(content) ? runtime.heap.string(of: content) : "<not a string>"
}

/// Runs a regex on a text the way `ACCEPTS` does, without it: makes the
/// match target and calls the code.
///
/// - Returns: The `Match` or `Nil` the code returned (rooted), or the failure.
func runRegexValue(
	_ runtime: inout Runtime, _ regex: Value, _ text: String, position: Int = 0, scan: Bool = true
) throws -> RunOutcome {
	let string = rootedString(&runtime, text)
	let made = try runtime.makeMatchTarget(for: string)
	let target = keepValue(&runtime, made)
	let flags: Int64 = scan ? RegexCallFlags.scan : 0
	return runCodeKeepingResult(&runtime, regex, [target, .int(Int64(position)), .int(flags)])
}

/// Runs a regex and describes the result.
func runRegex(_ runtime: inout Runtime, _ regex: Value, _ text: String, position: Int = 0, scan: Bool = true) throws -> RegexRun {
	let outcome = try runRegexValue(&runtime, regex, text, position: position, scan: scan)
	if let fault = outcome.failure {
		return .failed(fault.typeName + ": " + fault.message)
	}
	let value = try #require(outcome.returned)
	if runtime.isMatch(value) {
		let from = try invokeMethod(&runtime, "from", on: value)
		let to = try invokeMethod(&runtime, "to", on: value)
		return .matched(from: Int(from.intValue), to: Int(to.intValue), text: runtime.matchedText(of: value))
	}
	let nilValue = runtime.nilValue
	if value == nilValue {
		return .noMatch
	}
	return .failed("the result is neither a Match nor Nil")
}
