// The regex compiler: the syntax tree of a regex in, a code object out.
//
// The code of a regex has this shape:
//
//          rxEnter  → failed
//          rxJump   → try        ┐ left out for a regex that can only
//   next:  rxAdvance             │ match at the start of the text
//   try:   rxScan   → next       ┘
//          …the pattern…
//          rxPass
//          ret      result
//   failed: loadNil result
//          ret      result
//
// Everything between `rxEnter` and `rxPass` either goes on or takes the last
// choice point back; the first choice point, left by `rxEnter`, leads to
// `failed`.
//
// What a pattern leaves on the backtracking stack besides choice points:
//
// - captures are events in the order they happen (`rxCapture`, and the
//   captures of built-in rules); the match is put together from them when
//   the regex has matched. Whether a capture is a list of matches is decided
//   here, from the pattern, and travels with the event;
// - a part of the pattern the match must not go back into is bracketed by a
//   mark and `rxCommit`, which drops the choice points left since the mark;
// - a lookaround is bracketed by a mark and `rxRelease`, which drops
//   everything left since the mark and goes back to its position;
// - a repetition that counts its turns keeps the count in entries of its
//   own, so that going back over a turn also takes the count back;
// - an alternation of `|` first runs the start of every branch that is
//   plain text and classes (`RegexAnalysis.declarativePrefix`) in every way
//   it can match and notes the longest, then tries the branches from the
//   longest start down. The starts are ordinary regex code here; an
//   automaton that finds the same lengths in one pass replaces the code
//   between `rxAltBegin` and `rxAltDispatch` without touching the rest.

import RakuKitCore
import RakuKitSyntax

/// Compiles regexes to code objects.
///
/// The code of a regex is ordinary code in an ordinary frame. It takes three
/// arguments, in registers 0 to 2 (see `RegexFrame`):
///
/// 1. the match target made by `Runtime.makeMatchTarget(for:)`;
/// 2. the position, in graphemes, at which the match starts;
/// 3. the flags of the call as an `Int`, see `RegexCallFlags`.
///
/// It returns a `Match` when the regex matches and `Nil` when it does not.
/// The closures made from the code have the type `Regex`. Constant 0 of the
/// code is the text of the regex as it was written.
public enum RegexCompiler {
	/// Compiles a regex literal.
	///
	/// The code generator calls this for an expression that is a regex
	/// literal, stores the result as a constant of the code it is assembling
	/// (`CodeBuilder.constant(rooted:)`) and emits `closure` for it. A regex
	/// without code blocks or interpolated variables captures no variables,
	/// so the closure needs no captures declared.
	///
	/// - Parameters:
	///   - literal: The regex as the parser read it.
	///   - source: The text the regex was read from; it gives the positions
	///     of diagnostics and the text the regex shows for itself.
	///   - runtime: The runtime the code will run in.
	/// - Returns: The code object. It is not rooted: the caller stores it
	///   somewhere rooted before the next allocation.
	/// - Throws: ``SyntaxError`` of class `X::NYI` for a construct that is
	///   not compiled yet, and of class
	///   `X::Syntax::Regex::NonQuantifiable` for a quantifier on a boundary;
	///   ``CodeBuilderError`` for a regex beyond the limits of the
	///   instruction format.
	public static func compile(
		_ literal: RegexLiteral, source: Source, captures: [Register] = [], in runtime: inout Runtime
	) throws -> ObjRef {
		var emitter = RegexEmitter(source: source)
		emitter.builder.currentLine = source.line(at: literal.range.lowerBound)
		// Constant 0: what the regex shows when it is asked for its text.
		emitter.textConstant = emitter.builder.constant(string: source.text(in: literal.range))

		// What the regex needs of the program around it: a closure of the
		// code captures the registers the caller has put the values in.
		let needed = thunks(of: literal)
		guard captures.count == needed.count else {
			throw SyntaxError(
				.notYetImplemented(feature: "Code, variables and named regexes in a regex compiled without its surroundings"),
				at: literal.range.lowerBound, in: source)
		}
		var boundsCount = 0
		for (offset, thunk) in needed.enumerated() {
			emitter.captureIndexes[thunk.key] = emitter.builder.capture(register: captures[offset])
			if thunk.isBounds {
				boundsCount += 1
			}
		}
		// The registers that keep the counts of quantifiers lie under the
		// window of calls, which has to be on top: a call does not keep
		// what lies above its arguments.
		emitter.window = RegexFrame.count + boundsCount
		emitter.builder.reserveRegisters(emitter.window + 4)
		emitter.atomNative = runtime.findRoutine(Runtime.regexAtomRoutineName)

		let failed = emitter.builder.newLabel()
		emitter.builder.emitRegex(.rxEnter, to: failed)
		if !RegexAnalysis.startsAtStartOfString(literal.pattern) {
			let next = emitter.builder.newLabel()
			let attempt = emitter.builder.newLabel()
			emitter.builder.emitRegex(.rxJump, to: attempt)
			emitter.builder.bind(next)
			emitter.builder.emitRegex(.rxAdvance)
			emitter.builder.bind(attempt)
			emitter.builder.emitRegex(.rxScan, to: next)
		}
		let table = emitter.enterCaptureScope(of: literal.pattern)
		emitter.rootTable = table
		try emitter.emit(literal.pattern)
		emitter.builder.emitRegex(.rxPass, table?.index ?? 0)
		let result = Register(RegexFrame.result)
		emitter.builder.emit(.ret, result)
		emitter.builder.bind(failed)
		emitter.builder.emit(.loadNil, result)
		emitter.builder.emit(.ret, result)
		return try emitter.builder.finish(&runtime)
	}
}

/// A value of the program a regex needs when it runs: a block of code, a
/// variable, a regex called by name. The code generator evaluates the
/// expression where the regex is written, as it is (a variable gives its
/// container), and hands the register to ``RegexCompiler/compile(_:source:captures:in:)``.
public struct RegexThunk {
	/// What tells the thunk apart inside its regex.
	var key: Int
	/// True for the block of a quantifier, whose result is kept while the
	/// quantifier runs.
	var isBounds: Bool
	/// The expression to evaluate.
	public var expression: Expr
}

extension RegexCompiler {
	/// The key of the thunk that is the `$/` the code inside the regex sees.
	static var matchVariableKey: Int { -1 }

	/// The values of the program a regex needs, in the order
	/// ``compile(_:source:captures:in:)`` expects their registers.
	public static func thunks(of literal: RegexLiteral) -> [RegexThunk] {
		var found: [RegexThunk] = []
		var keys: Set<Int> = []
		var runsCode = false
		collectThunks(literal.pattern, &found, &keys, &runsCode)
		if runsCode {
			// Code inside the regex reads the match so far from the `$/`
			// of the routine the regex is written in.
			let start = literal.range.lowerBound
			let range = SourceRange(start, start)
			let variable = Variable(sigil: .scalar, name: "/", range: range)
			found.append(RegexThunk(key: matchVariableKey, isBounds: false, expression: Expr(kind: .variable(variable), range: range)))
		}
		return found
	}

	static func addBlockThunk(_ block: Block, isBounds: Bool, _ found: inout [RegexThunk], _ keys: inout Set<Int>) {
		let key = block.range.lowerBound
		if keys.insert(key).inserted {
			found.append(RegexThunk(key: key, isBounds: isBounds, expression: Expr(kind: .block(block), range: block.range)))
		}
	}

	static func collectThunks(_ node: RegexNode, _ found: inout [RegexThunk], _ keys: inout Set<Int>, _ runsCode: inout Bool) {
		switch node.kind {
		case .sequence(let nodes), .alternation(_, let nodes), .conjunction(_, let nodes):
			for member in nodes {
				collectThunks(member, &found, &keys, &runsCode)
			}
		case .group(let inner), .cut(let inner), .modified(_, let inner):
			collectThunks(inner, &found, &keys, &runsCode)
		case .capture(let capture):
			collectThunks(capture.pattern, &found, &keys, &runsCode)
		case .lookaround(let lookaround):
			collectThunks(lookaround.pattern, &found, &keys, &runsCode)
		case .goal(let goal):
			collectThunks(goal.goal, &found, &keys, &runsCode)
			collectThunks(goal.pattern, &found, &keys, &runsCode)
		case .quantified(let quantifier):
			if let bounds = quantifier.bounds {
				addBlockThunk(bounds, isBounds: true, &found, &keys)
				runsCode = true
			}
			collectThunks(quantifier.atom, &found, &keys, &runsCode)
			if let separator = quantifier.separator {
				collectThunks(separator.pattern, &found, &keys, &runsCode)
			}
		case .codeBlock(let block), .codeAssertion(let block, _):
			addBlockThunk(block, isBounds: false, &found, &keys)
			runsCode = true
		case .interpolation(let interpolation):
			switch interpolation.source {
			case .variable(let expression):
				let key = expression.range.lowerBound
				if keys.insert(key).inserted {
					found.append(RegexThunk(key: key, isBounds: false, expression: expression))
				}
			case .block(let block):
				addBlockThunk(block, isBounds: false, &found, &keys)
				runsCode = true
			}
		case .subrule(let subrule):
			if let callee = subrule.callee {
				let key = callee.range.lowerBound
				if keys.insert(key).inserted {
					found.append(RegexThunk(key: key, isBounds: false, expression: callee))
				}
			}
		case .literal, .builtinClass, .characterClass, .anchor, .captureMarker, .backreference, .fail:
			break
		}
	}
}

/// The name a capture has in its match.
enum RegexCaptureKey: Hashable {
	case positional(Int)
	case named(String)
}

/// Emits the instructions of one regex.
struct RegexEmitter {
	let source: Source
	var builder: CodeBuilder
	/// The constant that holds the text of the regex; also the constant of
	/// instructions that need none.
	var textConstant: Constant? = nil
	/// The number the next positional capture of the capture being compiled gets.
	var positionalIndex = 0
	/// The captures of the capture being compiled that are lists of matches.
	var listKeys: Set<RegexCaptureKey> = []
	/// The number the next mark gets.
	var nextMark = 1
	/// The number the next counted repetition gets.
	var nextLoop = 1
	/// The captures of the closure by the key of their thunk.
	var captureIndexes: [Int: Int] = [:]
	/// The registers that keep the counts quantifiers get from their
	/// blocks, by where the block is written.
	var boundsRegisters: [Int: Int] = [:]
	/// The first register of the window calls are made in: the callee,
	/// then up to three arguments.
	var window = RegexFrame.count
	/// The routine that turns a value of the program into a regex.
	var atomNative: NativeID? = nil
	/// The constant with the list captures of the regex itself.
	var rootTable: Constant? = nil
	/// True while the call about to be emitted must not be made again
	/// when the match comes back to it.
	var suppressesRetry = false

	init(source: Source) {
		self.source = source
		builder = CodeBuilder(name: "regex", parameterCount: RegexFrame.parameterCount)
		builder.closureType = .regex
		// The match target is an object no program sees; it is not an `Any`.
		builder.declareParameter(RegexFrame.target, name: "", type: .mu)
		builder.reserveRegisters(RegexFrame.count)
	}

	// MARK: Errors

	func notYetImplemented(_ feature: String, at node: RegexNode) -> SyntaxError {
		SyntaxError(.notYetImplemented(feature: feature), at: node.range.lowerBound, in: source)
	}

	// MARK: Numbers

	/// A mark number no other construct of the regex uses.
	mutating func newMark(at node: RegexNode) throws -> Int {
		guard nextMark < 0xFFFF else {
			throw notYetImplemented("Regexes with more than 65534 groups that are cut, looked around or alternated", at: node)
		}
		nextMark += 1
		return nextMark - 1
	}

	/// A repetition number no other repetition of the regex uses.
	mutating func newLoop(at node: RegexNode) throws -> Int {
		guard nextLoop < 0x7FFF else {
			throw notYetImplemented("Regexes with more than 32766 counted repetitions", at: node)
		}
		nextLoop += 1
		return nextLoop - 1
	}

	// MARK: Code and values of the program
	//
	// Code inside a regex is not regex code: a block is a closure the
	// regex captured where it was written, and running it is an ordinary
	// call from the frame of the regex. The regex loop gives control back
	// at the first instruction that is not its own and takes it again at
	// the next regex instruction, with the position and the stack of
	// choices in the registers of the frame.

	/// A register of the call window.
	func windowRegister(_ offset: Int) -> Register {
		Register(window + offset)
	}

	/// The capture that holds the value of a thunk.
	func captureIndex(_ key: Int, at node: RegexNode) throws -> Int {
		guard let index = captureIndexes[key] else {
			throw notYetImplemented("Code, variables and named regexes in a regex compiled without its surroundings", at: node)
		}
		return index
	}

	/// Emits a call of a block written in the regex; the result is in the
	/// first register of the window. The block finds the match so far in `$/`.
	mutating func emitBlockCall(_ block: Block, at node: RegexNode) throws {
		let match = try captureIndex(RegexCompiler.matchVariableKey, at: node)
		builder.emitLoadCapture(windowRegister(1), match)
		builder.emitRegex(.rxSetMatch, window + 1, rootTable?.index ?? 0)
		builder.emitLoadCapture(windowRegister(0), try captureIndex(block.range.lowerBound, at: node))
		builder.emitCall(windowRegister(0), argumentCount: 0)
	}

	/// Emits a block whose truth decides whether the match goes on.
	mutating func emitCodeAssertion(_ block: Block, negated: Bool, at node: RegexNode) throws {
		try emitBlockCall(block, at: node)
		let passed = builder.newLabel()
		builder.emitJump(negated ? .jumpIfFalse : .jumpIfTrue, windowRegister(0), to: passed)
		builder.emitRegex(.rxFail)
		builder.bind(passed)
	}

	/// Emits the call of the regex the value in the first register of the
	/// window stands for, at the position; the result, a match or `Nil`,
	/// is in that register afterwards.
	///
	/// - Parameter flags: How a string or a list is turned into a regex,
	///   see `Runtime.regexAtomRoutineName`.
	///   - retry: The number of the call when the match can come back to
	///     it for another way to match; the call then passes over as many
	///     ways as it has been made again.
	mutating func emitRegexCall(flags: Int64, retry: Int?, at node: RegexNode) throws {
		guard let native = atomNative else {
			throw notYetImplemented("Variables and named regexes in a regex, in an interpreter without them", at: node)
		}
		builder.emitLoadInt(windowRegister(1), flags)
		builder.emitCallNative(native, windowRegister(0), argumentCount: 2)
		builder.emit(.move, windowRegister(1), Register(RegexFrame.target))
		builder.emit(.move, windowRegister(2), Register(RegexFrame.position))
		if let retry {
			builder.emitRegex(.rxLoadRetry, retry, window + 3)
		} else {
			builder.emitLoadInt(windowRegister(3), 0)
		}
		builder.emitCall(windowRegister(0), argumentCount: 3)
	}

	// A call the match can come back to:
	//
	//           rxLoopInit  n          no tries yet
	//   again:  …the value, the call…  asks to pass over as many ways to
	//                                  match as there were tries
	//           rxSubResult            leaves a choice point at `again`
	//           rxAltBranch n → again  and one more try under it
	//
	// The regex that is called starts anew each time and gives its next
	// way to match; when it has none left, the call fails for good.

	/// Starts a call: the number of the call when it can be made again,
	/// and the label it is made again at.
	mutating func beginRegexCall(at node: RegexNode) throws -> (retry: Int?, again: Label) {
		var retry: Int? = nil
		if suppressesRetry {
			suppressesRetry = false
		} else {
			let number = try newLoop(at: node)
			builder.emitRegex(.rxLoopInit, immediate: Int32(number))
			retry = number
		}
		let again = builder.newLabel()
		builder.bind(again)
		return (retry, again)
	}

	/// Ends a call: takes its result.
	mutating func endRegexCall(operand: Int, name: Constant, retry: Int?, again: Label) {
		if let retry {
			builder.emitRegex(.rxSubResult, operand | RegexSubResult.retryFlag, constant: name)
			builder.emitRegex(.rxAltBranch, retry, to: again)
		} else {
			builder.emitRegex(.rxSubResult, operand, constant: name)
		}
	}

	/// Emits a variable or a block whose value is matched.
	mutating func emitInterpolation(_ interpolation: RegexInterpolation, at node: RegexNode) throws {
		let call = try beginRegexCall(at: node)
		switch interpolation.source {
		case .variable(let expression):
			builder.emitLoadCapture(windowRegister(0), try captureIndex(expression.range.lowerBound, at: node))
		case .block(let block):
			try emitBlockCall(block, at: node)
		}
		let flags: Int64 = (interpolation.isPattern ? 1 : 0) | (interpolation.isSequential ? 2 : 0)
		try emitRegexCall(flags: flags, retry: call.retry, at: node)
		endRegexCall(
			operand: window, name: textConstant ?? builder.constant(string: ""), retry: call.retry, again: call.again)
	}

	/// Emits the call of a regex declared in lexical scope.
	mutating func emitLexicalSubrule(_ subrule: RegexSubrule, callee: Expr, at node: RegexNode) throws {
		if subrule.arguments != nil {
			throw notYetImplemented("Arguments of subrules in regexes", at: node)
		}
		var captureName: String? = nil
		switch subrule.binding {
		case .lookahead(let negated):
			// Only whether it would match counts: the call runs as a
			// pattern looked for in front of the position.
			var plain = subrule
			plain.binding = .nonCapturing
			plain.aliases = []
			let pattern = RegexNode(kind: .subrule(plain), range: node.range)
			try emitLookaround(RegexLookaround(isBehind: false, isNegated: negated, pattern: pattern), at: node)
			return
		case .capture(let name):
			captureName = name
		case .nonCapturing:
			break
		}
		for alias in subrule.aliases {
			emitCaptureEvent(.aliasOpen, key: .named(alias))
		}
		let call = try beginRegexCall(at: node)
		builder.emitLoadCapture(windowRegister(0), try captureIndex(callee.range.lowerBound, at: node))
		try emitRegexCall(flags: 0, retry: call.retry, at: node)
		var operand = window
		var name = textConstant ?? builder.constant(string: "")
		if let captureName {
			operand |= RegexSubResult.captureFlag
			if listKeys.contains(.named(captureName)) {
				operand |= RegexSubResult.listFlag
			}
			name = builder.constant(string: captureName)
		}
		endRegexCall(operand: operand, name: name, retry: call.retry, again: call.again)
		for _ in subrule.aliases {
			emitCaptureEvent(.aliasClose)
		}
	}

	// MARK: Captures

	/// The constant that holds the name or number of a capture.
	mutating func constant(for key: RegexCaptureKey) -> Constant {
		switch key {
		case .positional(let index):
			return builder.constant(int: Int64(index))
		case .named(let name):
			return builder.constant(string: name)
		}
	}

	/// Starts the numbering of the captures of a pattern that holds its own
	/// captures: the regex, or what stands in parentheses.
	/// - Returns: The constant with the keys of the list captures, for the
	///   instruction that makes the match; nil when there are none.
	mutating func enterCaptureScope(of pattern: RegexNode) -> Constant? {
		var index = 0
		let counts = RegexCaptureSurvey.counts(of: pattern, index: &index, isRepeated: false)
		positionalIndex = 0
		listKeys = []
		// The order of the table is the order the empty lists are made in,
		// so it must not depend on how a dictionary happens to iterate.
		var ordered: [RegexCaptureKey] = []
		for (key, count) in counts where count > 1 {
			listKeys.insert(key)
			ordered.append(key)
		}
		if ordered.isEmpty {
			return nil
		}
		ordered.sort { RegexEmitter.precedes($0, $1) }
		var bytes: [UInt8] = []
		RegexEmitter.append(UInt32(ordered.count), to: &bytes)
		for key in ordered {
			RegexEmitter.append(UInt32(constant(for: key).index), to: &bytes)
		}
		return builder.constant(bytes: bytes)
	}

	static func precedes(_ first: RegexCaptureKey, _ second: RegexCaptureKey) -> Bool {
		switch (first, second) {
		case (.positional(let a), .positional(let b)): return a < b
		case (.positional, .named): return true
		case (.named, .positional): return false
		case (.named(let a), .named(let b)): return a < b
		}
	}

	static func append(_ word: UInt32, to bytes: inout [UInt8]) {
		withUnsafeBytes(of: word) { bytes.append(contentsOf: $0) }
	}

	/// Emits a capture event with the key of a capture.
	mutating func emitCaptureEvent(_ event: RegexCaptureEvent, key: RegexCaptureKey) {
		let flags = listKeys.contains(key) ? RegexCaptureEvent.listFlag : 0
		builder.emitRegex(.rxCapture, event.rawValue | flags, constant: constant(for: key))
	}

	/// Emits a capture event that carries no key.
	mutating func emitCaptureEvent(_ event: RegexCaptureEvent) {
		let constant = textConstant ?? builder.constant(string: "")
		builder.emitRegex(.rxCapture, event.rawValue, constant: constant)
	}

	mutating func emitCapture(_ capture: RegexCapture, at node: RegexNode) throws {
		let key: RegexCaptureKey
		if let name = capture.name {
			key = .named(name)
		} else {
			let index = capture.index ?? positionalIndex
			key = .positional(index)
			positionalIndex = index + 1
		}
		guard capture.holdsCaptures else {
			emitCaptureEvent(.aliasOpen, key: key)
			try emit(capture.pattern)
			emitCaptureEvent(.aliasClose)
			return
		}
		emitCaptureEvent(.groupOpen, key: key)
		let outerIndex = positionalIndex
		let outerKeys = listKeys
		if let table = enterCaptureScope(of: capture.pattern) {
			builder.emitRegex(.rxCaptureTable, constant: table)
		}
		try emit(capture.pattern)
		positionalIndex = outerIndex
		listKeys = outerKeys
		emitCaptureEvent(.groupClose)
	}

	// MARK: Nodes

	/// Emits code that matches a node and goes on, or fails.
	mutating func emit(_ node: RegexNode) throws {
		switch node.kind {
		case .sequence(let nodes):
			for member in nodes {
				try emit(member)
			}
		case .literal(let text):
			// An empty literal matches without code.
			if !text.isEmpty {
				let constant = builder.constant(bytes: RegexText.literalConstant(text))
				builder.emitRegex(.rxLiteral, constant: constant)
			}
		case .modified(let modifiers, let inner):
			try emitModified(modifiers, inner, at: node)
		case .builtinClass(let builtin, let negated):
			builder.emitRegex(.rxClass, Int(RegexEmitter.classCode(builtin).rawValue), negated ? 1 : 0)
		case .characterClass(let characterClass):
			try emitCharacterClass(characterClass, ignoresCase: false, at: node)
		case .anchor(let anchor):
			builder.emitRegex(.rxAnchor, Int(RegexEmitter.anchorCode(anchor).rawValue))
		case .quantified(let quantifier):
			try emitQuantified(quantifier, at: node)
		case .subrule(let subrule):
			try emitSubrule(subrule, at: node)
		case .alternation(let order, let branches):
			if order == .sequential {
				try emitSequentialAlternation(branches)
			} else {
				try emitLongestAlternation(branches, at: node)
			}
		case .conjunction(_, let branches):
			try emitConjunction(branches, at: node)
		case .group(let inner):
			try emit(inner)
		case .capture(let capture):
			try emitCapture(capture, at: node)
		case .cut(let inner):
			if RegexAnalysis.isCall(inner) {
				// A call that is cut is simply made without the choice
				// point that would make it again.
				suppressesRetry = true
				try emit(inner)
				suppressesRetry = false
			} else if RegexAnalysis.leavesChoicePoints(inner) {
				let mark = try newMark(at: node)
				builder.emitRegex(.rxMark, immediate: Int32(mark))
				try emit(inner)
				builder.emitRegex(.rxCommit, 1, immediate: Int32(mark))
			} else {
				try emit(inner)
			}
		case .lookaround(let lookaround):
			try emitLookaround(lookaround, at: node)
		case .captureMarker(let isStart):
			emitCaptureEvent(isStart ? .matchFrom : .matchTo)
		case .goal(let goal):
			// The closing pattern is written first and its captures are
			// numbered first; it is matched last.
			let goalIndex = positionalIndex
			var patternIndex = goalIndex
			_ = RegexCaptureSurvey.counts(of: goal.goal, index: &patternIndex, isRepeated: false)
			positionalIndex = patternIndex
			try emit(goal.pattern)
			let afterIndex = positionalIndex
			positionalIndex = goalIndex
			try emit(goal.goal)
			positionalIndex = afterIndex
		case .fail:
			builder.emitRegex(.rxFail)
		case .codeBlock(let block):
			try emitBlockCall(block, at: node)
		case .codeAssertion(let block, let negated):
			try emitCodeAssertion(block, negated: negated, at: node)
		case .backreference(let name):
			let key: RegexCaptureKey
			switch name {
			case .positional(let index): key = .positional(index)
			case .named(let word): key = .named(word)
			}
			builder.emitRegex(.rxBackref, constant: constant(for: key))
		case .interpolation(let interpolation):
			try emitInterpolation(interpolation, at: node)
		}
	}

	static func classCode(_ builtin: RegexBuiltinClass) -> RegexClassCode {
		switch builtin {
		case .any: return .any
		case .digit: return .digit
		case .word: return .word
		case .space: return .space
		case .horizontalSpace: return .horizontalSpace
		case .verticalSpace: return .verticalSpace
		case .newline: return .newline
		}
	}

	static func anchorCode(_ anchor: RegexAnchor) -> RegexAnchorCode {
		switch anchor {
		case .startOfString: return .startOfString
		case .endOfString: return .endOfString
		case .startOfLine: return .startOfLine
		case .endOfLine: return .endOfLine
		case .leftWordBoundary: return .leftWordBoundary
		case .rightWordBoundary: return .rightWordBoundary
		case .wordBoundary: return .wordBoundary
		case .notWordBoundary: return .notWordBoundary
		}
	}

	// MARK: Text and classes

	/// Emits a literal or a class compared with case or marks ignored.
	mutating func emitModified(_ modifiers: RegexMatchModifiers, _ inner: RegexNode, at node: RegexNode) throws {
		switch inner.kind {
		case .literal(let text):
			if text.isEmpty {
				return
			}
			let constant = builder.constant(bytes: RegexText.literalConstant(text))
			let flags = (modifiers.ignoresCase ? 1 : 0) | (modifiers.ignoresMarks ? 2 : 0)
			builder.emitRegex(.rxLiteralFold, flags, constant: constant)
		case .characterClass(let characterClass):
			try emitCharacterClass(
				characterClass, ignoresCase: modifiers.ignoresCase, ignoresMarks: modifiers.ignoresMarks, at: node)
		default:
			try emit(inner)
		}
	}

	/// Emits a class put together from sets.
	mutating func emitCharacterClass(
		_ characterClass: RegexCharacterClass, ignoresCase: Bool, ignoresMarks: Bool = false, at node: RegexNode
	) throws {
		var program = RegexClassProgram()
		for term in characterClass.terms {
			switch term.set {
			case .items(let items):
				var ranges: [(first: UInt32, last: UInt32)] = []
				var builtins: [(code: RegexClassCode, negated: Bool)] = []
				var sequences: [[UInt32]] = []
				// Characters written one after the other are put together
				// before they are told apart: a letter and a mark that
				// follows it are one entry.
				var pending = ""
				func flush() {
					for grapheme in RegexText.graphemes(of: pending) {
						if ignoresMarks {
							// Every letter counts without its marks; a
							// mark that stands alone stays.
							for (offset, value) in grapheme.enumerated() where offset == 0 || !RegexText.isMark(value) {
								let letter = RegexText.baseCodePoint(value)
								ranges.append((letter, letter))
							}
						} else if grapheme.count == 1 {
							ranges.append((grapheme[0], grapheme[0]))
						} else {
							sequences.append(grapheme)
						}
					}
					pending = ""
				}
				for item in items {
					switch item {
					case .character(let text):
						pending += text
					case .range(let lower, let upper):
						flush()
						guard let first = lower.unicodeScalars.first, let last = upper.unicodeScalars.first else {
							throw notYetImplemented("Characters of several code points in a character class", at: node)
						}
						ranges.append((first.value, last.value))
					case .builtin(let builtin, let negated):
						flush()
						builtins.append((RegexEmitter.classCode(builtin), negated))
					}
				}
				flush()
				program.addItems(subtracted: term.isSubtracted, ranges: ranges, builtins: builtins)
				if !sequences.isEmpty {
					program.addSequences(subtracted: term.isSubtracted, sequences)
				}
			case .property(let property):
				var name = property.name
				if let value = property.value {
					// Only the general category is known by a value.
					let folded = name.lowercased()
					guard folded == "gc" || folded == "general_category" || folded == "generalcategory" else {
						throw notYetImplemented("The Unicode property \(name) with a value in regexes", at: node)
					}
					name = value
				}
				if let mask = RegexClassProgram.categoryMask(named: name) {
					program.addCategories(subtracted: term.isSubtracted, negated: property.isNegated, mask: mask)
				} else if property.value == nil, let binary = RegexBinaryProperty(name: name) {
					program.addProperty(subtracted: term.isSubtracted, negated: property.isNegated, binary)
				} else {
					throw notYetImplemented("The Unicode property \(property.name) in regexes", at: node)
				}
			case .named(let name):
				guard let code = RegexRuleCode(name: name)?.singleCharacterClass else {
					throw notYetImplemented("The rule \(name) as part of a character class", at: node)
				}
				program.addItems(subtracted: term.isSubtracted, ranges: [], builtins: [(code, false)])
			}
		}
		let constant = builder.constant(bytes: program.bytes)
		builder.emitRegex(.rxCharClass, (ignoresCase ? 1 : 0) | (ignoresMarks ? 2 : 0), constant: constant)
	}

	// MARK: Subrules

	/// Emits `<at(N)>`: the position has to be the given one. The number
	/// has to be written as a literal.
	mutating func emitAt(_ subrule: RegexSubrule, at node: RegexNode) throws {
		guard let arguments = subrule.arguments, arguments.arguments.count == 1,
			case .positional(let argument) = arguments.arguments[0],
			case .integer(let literal) = argument.kind, let position = literal.value, position <= Int(Int32.max)
		else {
			throw notYetImplemented("The rule 'at' with anything but one number written as a literal", at: node)
		}
		var isNegated = false
		var captureName: String? = nil
		switch subrule.binding {
		case .lookahead(let negated): isNegated = negated
		case .capture(let name): captureName = name
		case .nonCapturing: break
		}
		builder.emitRegex(.rxAt, isNegated ? 1 : 0, immediate: Int32(position))
		// What it captures is a match of no text.
		var names = subrule.aliases
		if let captureName {
			names.append(captureName)
		}
		for name in names {
			emitCaptureEvent(.aliasOpen, key: .named(name))
			emitCaptureEvent(.aliasClose)
		}
	}

	mutating func emitSubrule(_ subrule: RegexSubrule, at node: RegexNode) throws {
		if let callee = subrule.callee {
			// A regex declared under the name is what the name means,
			// whatever the built-in rules are called.
			try emitLexicalSubrule(subrule, callee: callee, at: node)
			return
		}
		if subrule.name == "at" {
			try emitAt(subrule, at: node)
			return
		}
		if subrule.name == "before" || subrule.name == "after" {
			throw SyntaxError(
				.adHoc(payload: "The rule \(subrule.name) needs a pattern to look for"), at: node.range.lowerBound, in: source)
		}
		guard let rule = RegexRuleCode(name: subrule.name) else {
			throw notYetImplemented("Subrules other than the built-in rules", at: node)
		}
		if subrule.arguments != nil {
			throw notYetImplemented("Arguments of subrules in regexes", at: node)
		}
		let binding: RegexBindingCode
		// The instruction names a constant whatever the binding; only a
		// capture reads it.
		var captureName = subrule.name
		switch subrule.binding {
		case .capture(let name):
			binding = .capture
			captureName = name
		case .nonCapturing:
			binding = .nonCapturing
		case .lookahead(let negated):
			binding = negated ? .negatedLookahead : .lookahead
		}
		// Every further name captures the same text once more.
		for alias in subrule.aliases {
			emitCaptureEvent(.aliasOpen, key: .named(alias))
		}
		let isList = binding == .capture && listKeys.contains(.named(captureName))
		let name = builder.constant(string: captureName)
		builder.emitRegex(.rxBuiltinRule, RegexBindingCode.operand(rule, binding, isList: isList), constant: name)
		for _ in subrule.aliases {
			emitCaptureEvent(.aliasClose)
		}
	}

	// MARK: Branches

	/// Emits branches tried in the order written. Every branch numbers its
	/// captures from the same number on; what follows goes on after the
	/// highest.
	mutating func emitSequentialAlternation(_ branches: [RegexNode]) throws {
		let end = builder.newLabel()
		let startIndex = positionalIndex
		var highest = startIndex
		for (offset, branch) in branches.enumerated() {
			positionalIndex = startIndex
			if offset + 1 < branches.count {
				let next = builder.newLabel()
				builder.emitRegex(.rxSplit, to: next)
				try emit(branch)
				builder.emitRegex(.rxJump, to: end)
				builder.bind(next)
			} else {
				try emit(branch)
			}
			highest = max(highest, positionalIndex)
		}
		positionalIndex = highest
		builder.bind(end)
	}

	/// Emits branches tried from the one whose start matches the longest
	/// text down; branches whose start does not match are not tried.
	mutating func emitLongestAlternation(_ branches: [RegexNode], at node: RegexNode) throws {
		guard branches.count <= 0x7FFF else {
			throw notYetImplemented("Alternations of more than 32767 branches", at: node)
		}
		let mark = try newMark(at: node)
		builder.emitRegex(.rxAltBegin, mark, branches.count)
		for (offset, branch) in branches.enumerated() {
			let next = builder.newLabel()
			builder.emitRegex(.rxSplit, to: next)
			if let prefix = RegexAnalysis.declarativePrefix(branch).node {
				// The start holds no captures, so the numbering stays as it is.
				try emit(prefix)
			}
			builder.emitRegex(.rxAltRecord, mark, offset)
			builder.bind(next)
		}
		builder.emitRegex(.rxAltDispatch, mark, branches.count)
		var labels: [Label] = []
		for _ in branches {
			let label = builder.newLabel()
			labels.append(label)
			builder.emitRegex(.rxAltBranch, to: label)
		}
		let end = builder.newLabel()
		let startIndex = positionalIndex
		var highest = startIndex
		for (offset, branch) in branches.enumerated() {
			positionalIndex = startIndex
			builder.bind(labels[offset])
			try emit(branch)
			builder.emitRegex(.rxJump, to: end)
			highest = max(highest, positionalIndex)
		}
		positionalIndex = highest
		builder.bind(end)
	}

	/// Emits branches that all have to match the same text: each one after
	/// the first starts where the first started and has to end where it ended.
	mutating func emitConjunction(_ branches: [RegexNode], at node: RegexNode) throws {
		guard let first = branches.first else {
			return
		}
		let start = try newMark(at: node)
		let end = try newMark(at: node)
		builder.emitRegex(.rxMark, immediate: Int32(start))
		try emit(first)
		builder.emitRegex(.rxMark, immediate: Int32(end))
		for branch in branches.dropFirst() {
			builder.emitRegex(.rxRestorePosition, immediate: Int32(start))
			try emit(branch)
			builder.emitRegex(.rxCheckPosition, immediate: Int32(end))
		}
	}

	// MARK: Lookaround

	// A pattern looked for in front of the position runs between a mark
	// and `rxRelease`, which forgets what the pattern left and goes back.
	//
	// A pattern looked for behind the position is matched forwards. When
	// its width is known, the match starts that far back. Otherwise it is
	// tried from the position itself, then from one character back, and so
	// on to the start of the text; it has to end at the position, and when
	// it ends elsewhere the pattern is asked for its other ways to match
	// before the next start is tried.
	//
	// The negated forms leave a choice point first that leads past the
	// assertion: it is taken when the pattern fails, and dropped, with a
	// failure, when the pattern matches.
	mutating func emitLookaround(_ lookaround: RegexLookaround, at node: RegexNode) throws {
		let mark = try newMark(at: node)
		let done = builder.newLabel()
		// Captures inside are dropped with everything else the pattern
		// leaves; they take no numbers.
		let outerIndex = positionalIndex
		if lookaround.isNegated {
			builder.emitRegex(.rxSplit, to: done)
		}
		builder.emitRegex(.rxMark, immediate: Int32(mark))
		if lookaround.isBehind {
			if let width = RegexAnalysis.fixedWidth(lookaround.pattern), width <= 64 {
				for _ in 0..<width {
					builder.emitRegex(.rxStepBack)
				}
				try emit(lookaround.pattern)
			} else {
				let back = builder.newLabel()
				let attempt = builder.newLabel()
				builder.emitRegex(.rxJump, to: attempt)
				builder.bind(back)
				builder.emitRegex(.rxStepBack)
				builder.bind(attempt)
				builder.emitRegex(.rxSplit, to: back)
				try emit(lookaround.pattern)
			}
			builder.emitRegex(.rxCheckPosition, immediate: Int32(mark))
		} else {
			try emit(lookaround.pattern)
		}
		builder.emitRegex(.rxRelease, lookaround.isNegated ? 3 : 1, immediate: Int32(mark))
		builder.bind(done)
		positionalIndex = outerIndex
		if let name = lookaround.captureName, !lookaround.isNegated {
			// Written as a rule that captures: a match of no text at the position.
			emitCaptureEvent(.aliasOpen, key: .named(name))
			emitCaptureEvent(.aliasClose)
		}
	}

	// MARK: Quantifiers

	// A repetition is choice points and jumps. The greedy forms try the
	// atom first and leave "stop here" as the choice; the frugal forms go
	// on first and leave "one more" as the choice; the forms that do not
	// backtrack drop, after every turn, the choice points the turn left.
	//
	// `*`, `+` and `?` of an atom that always takes text need no count.
	// Every other repetition counts its turns (`rxLoopInit`, `rxLoopTest`,
	// `rxLoopNext`): one with bounds, one with a separator, and one whose
	// atom can match without taking text, which would otherwise repeat for
	// ever; the count ends such a repetition after the first turn that did
	// not move.
	mutating func emitQuantified(_ quantifier: RegexQuantifier, at node: RegexNode) throws {
		switch quantifier.atom.kind {
		case .anchor, .captureMarker:
			throw SyntaxError(
				.custom(
					typeName: "X::Syntax::Regex::NonQuantifiable", fields: [],
					message: "Can only quantify a construct that produces a match"),
				at: node.range.lowerBound, in: source)
		default:
			break
		}
		let atom = quantifier.atom
		let isOptional = quantifier.minimum == 0 && quantifier.maximum == 1
		let isPlain = quantifier.maximum == nil && quantifier.minimum <= 1 && !RegexAnalysis.canMatchEmpty(atom)
		guard quantifier.bounds == nil && quantifier.separator == nil && (isOptional || isPlain) else {
			try emitCountedRepetition(quantifier, at: node)
			return
		}

		let done = builder.newLabel()
		switch quantifier.mode {
		case .greedy:
			if isOptional {
				builder.emitRegex(.rxSplit, to: done)
				try emit(atom)
			} else if quantifier.minimum == 0 {
				let again = builder.newLabel()
				builder.bind(again)
				builder.emitRegex(.rxSplit, to: done)
				try emit(atom)
				builder.emitRegex(.rxJump, to: again)
			} else {
				let again = builder.newLabel()
				builder.bind(again)
				try emit(atom)
				builder.emitRegex(.rxSplit, to: done)
				builder.emitRegex(.rxJump, to: again)
			}
		case .frugal:
			if isOptional {
				let once = builder.newLabel()
				builder.emitRegex(.rxSplit, to: once)
				builder.emitRegex(.rxJump, to: done)
				builder.bind(once)
				try emit(atom)
			} else if quantifier.minimum == 0 {
				let again = builder.newLabel()
				let turn = builder.newLabel()
				builder.bind(again)
				builder.emitRegex(.rxSplit, to: turn)
				builder.emitRegex(.rxJump, to: done)
				builder.bind(turn)
				try emit(atom)
				builder.emitRegex(.rxJump, to: again)
			} else {
				// Go on after one turn; the choice is to take another.
				let again = builder.newLabel()
				builder.bind(again)
				try emit(atom)
				builder.emitRegex(.rxSplit, to: again)
			}
		case .ratchet:
			// The mark lies under the choice point of the turn, so the
			// commit takes both away and the stack does not grow.
			let mark = try newMark(at: node)
			if isOptional {
				builder.emitRegex(.rxMark, immediate: Int32(mark))
				builder.emitRegex(.rxSplit, to: done)
				try emit(atom)
				builder.emitRegex(.rxCommit, 1, immediate: Int32(mark))
			} else {
				let again = builder.newLabel()
				let body = builder.newLabel()
				if quantifier.minimum == 1 {
					// The first turn has no way out.
					builder.emitRegex(.rxMark, immediate: Int32(mark))
					builder.emitRegex(.rxJump, to: body)
				}
				builder.bind(again)
				builder.emitRegex(.rxMark, immediate: Int32(mark))
				builder.emitRegex(.rxSplit, to: done)
				builder.bind(body)
				try emit(atom)
				builder.emitRegex(.rxCommit, 1, immediate: Int32(mark))
				builder.emitRegex(.rxJump, to: again)
			}
		}
		builder.bind(done)
	}

	/// The register that keeps the count the block of a quantifier gave.
	mutating func boundsRegister(for block: Block) -> Int {
		let key = block.range.lowerBound
		if let register = boundsRegisters[key] {
			return register
		}
		let register = RegexFrame.count + boundsRegisters.count
		boundsRegisters[key] = register
		return register
	}

	/// The word that holds the bounds of a counted repetition.
	mutating func emitBounds(_ quantifier: RegexQuantifier, at node: RegexNode) throws {
		if let bounds = quantifier.bounds {
			builder.emitRegex(.rxBoundsFrom, boundsRegister(for: bounds))
			return
		}
		let unlimited = 0xFFFF
		guard quantifier.minimum < unlimited, (quantifier.maximum ?? 0) < unlimited else {
			throw notYetImplemented("Quantifiers with a count above 65534", at: node)
		}
		builder.emitRegex(.rxBounds, quantifier.minimum, quantifier.maximum ?? unlimited)
	}

	// A repetition that counts its turns:
	//
	//          rxLoopInit
	//          rxLoopTest → none      may the first turn start?
	//   turn:  …atom…
	//          rxLoopNext → done      one more turn done
	//          rxLoopTest → done      may another start?
	//          …separator…
	//          rxJump     → turn
	//   done:  …separator, optionally…   for `%%`
	//   none:
	mutating func emitCountedRepetition(_ quantifier: RegexQuantifier, at node: RegexNode) throws {
		let loop = try newLoop(at: node)
		let isRatchet = quantifier.mode == .ratchet
		let mark = try isRatchet ? newMark(at: node) : 0
		let test = loop | (quantifier.mode == .frugal ? 0x8000 : 0)
		let turn = builder.newLabel()
		let done = builder.newLabel()
		let none = builder.newLabel()

		if let bounds = quantifier.bounds {
			// The block runs once, when the match reaches the quantifier;
			// its result is kept under the window of calls while the
			// repetition runs.
			try emitBlockCall(bounds, at: node)
			builder.emit(.move, Register(boundsRegister(for: bounds)), windowRegister(0))
		}
		builder.emitRegex(.rxLoopInit, immediate: Int32(loop))
		if isRatchet {
			builder.emitRegex(.rxMark, immediate: Int32(mark))
		}
		builder.emitRegex(.rxLoopTest, test, to: none)
		try emitBounds(quantifier, at: node)
		builder.bind(turn)
		try emit(quantifier.atom)
		if isRatchet {
			// The choice points of the turn go; the mark stays for the next.
			builder.emitRegex(.rxCommit, 0, immediate: Int32(mark))
		}
		builder.emitRegex(.rxLoopNext, loop, to: done)
		try emitBounds(quantifier, at: node)
		builder.emitRegex(.rxLoopTest, test, to: done)
		try emitBounds(quantifier, at: node)
		// The separator is compiled twice for `%%`; both copies give its
		// captures the same numbers.
		let separatorIndex = positionalIndex
		if let separator = quantifier.separator {
			try emit(separator.pattern)
		}
		builder.emitRegex(.rxJump, to: turn)
		builder.bind(done)
		if let separator = quantifier.separator, separator.allowsTrailing {
			let afterIndex = positionalIndex
			positionalIndex = separatorIndex
			if isRatchet {
				let trailing = try newMark(at: node)
				builder.emitRegex(.rxMark, immediate: Int32(trailing))
				builder.emitRegex(.rxSplit, to: none)
				try emit(separator.pattern)
				builder.emitRegex(.rxCommit, 1, immediate: Int32(trailing))
			} else {
				builder.emitRegex(.rxSplit, to: none)
				try emit(separator.pattern)
			}
			positionalIndex = afterIndex
		}
		builder.bind(none)
	}
}

/// Counts the captures of a pattern the way the match will hold them.
enum RegexCaptureSurvey {
	/// How often each capture of a pattern can be made in one match: 1, or
	/// 2 for more than once. Captures inside parentheses belong to the
	/// capture the parentheses make and are not counted here.
	///
	/// - Parameters:
	///   - index: The number the next positional capture gets; moved on.
	///   - isRepeated: True under a quantifier that allows more than one turn.
	static func counts(of node: RegexNode, index: inout Int, isRepeated: Bool) -> [RegexCaptureKey: Int] {
		var result: [RegexCaptureKey: Int] = [:]
		func add(_ key: RegexCaptureKey) {
			result[key] = min((result[key] ?? 0) + (isRepeated ? 2 : 1), 2)
		}
		func merge(_ other: [RegexCaptureKey: Int]) {
			for (key, count) in other {
				result[key] = min((result[key] ?? 0) + count, 2)
			}
		}
		switch node.kind {
		case .sequence(let nodes), .conjunction(_, let nodes):
			for member in nodes {
				merge(counts(of: member, index: &index, isRepeated: isRepeated))
			}
		case .alternation(_, let branches):
			// Only one branch matches: the branches share numbers, and a
			// capture counts as often as in the branch that has it most.
			let start = index
			var highest = start
			var combined: [RegexCaptureKey: Int] = [:]
			for branch in branches {
				index = start
				for (key, count) in counts(of: branch, index: &index, isRepeated: isRepeated) {
					combined[key] = max(combined[key] ?? 0, count)
				}
				highest = max(highest, index)
			}
			index = highest
			merge(combined)
		case .group(let inner), .cut(let inner), .modified(_, let inner):
			merge(counts(of: inner, index: &index, isRepeated: isRepeated))
		case .quantified(let quantifier):
			let repeats = isRepeated || quantifier.bounds != nil || (quantifier.maximum ?? 2) > 1
			merge(counts(of: quantifier.atom, index: &index, isRepeated: repeats))
			if let separator = quantifier.separator {
				merge(counts(of: separator.pattern, index: &index, isRepeated: true))
			}
		case .capture(let capture):
			if let name = capture.name {
				add(.named(name))
			} else {
				let number = capture.index ?? index
				add(.positional(number))
				index = number + 1
			}
			if !capture.holdsCaptures {
				merge(counts(of: capture.pattern, index: &index, isRepeated: isRepeated))
			}
		case .subrule(let subrule):
			if case .capture(let name) = subrule.binding {
				add(.named(name))
			}
			for alias in subrule.aliases {
				add(.named(alias))
			}
		case .goal(let goal):
			merge(counts(of: goal.goal, index: &index, isRepeated: isRepeated))
			merge(counts(of: goal.pattern, index: &index, isRepeated: isRepeated))
		case .lookaround(let lookaround):
			// What the pattern captures is dropped; only the name of the
			// assertion itself can capture.
			if let name = lookaround.captureName, !lookaround.isNegated {
				add(.named(name))
			}
		case .literal, .builtinClass, .characterClass, .anchor, .codeBlock, .codeAssertion, .captureMarker,
			.backreference, .interpolation, .fail:
			break
		}
		return result
	}
}

/// What the compiler asks about a pattern before it emits code.
enum RegexAnalysis {
	/// True when the pattern can only match at the start of the text, so
	/// trying later start positions is pointless.
	static func startsAtStartOfString(_ node: RegexNode) -> Bool {
		switch node.kind {
		case .anchor(let anchor):
			return anchor == .startOfString
		case .sequence(let nodes):
			guard let first = nodes.first else {
				return false
			}
			return startsAtStartOfString(first)
		case .group(let inner), .cut(let inner):
			return startsAtStartOfString(inner)
		default:
			return false
		}
	}

	/// True for a node that is one call of a regex of the program: a regex
	/// called by name, a variable or a block whose value is matched.
	static func isCall(_ node: RegexNode) -> Bool {
		switch node.kind {
		case .interpolation:
			return true
		case .subrule(let subrule):
			if case .lookahead = subrule.binding {
				return false
			}
			return subrule.callee != nil
		case .modified(_, let inner):
			return isCall(inner)
		default:
			return false
		}
	}

	/// True when the code of a node can leave choice points behind when it
	/// has matched. Nodes the compiler does not handle yet are said to.
	static func leavesChoicePoints(_ node: RegexNode) -> Bool {
		switch node.kind {
		case .literal, .builtinClass, .characterClass, .anchor, .fail, .captureMarker, .lookaround, .cut, .backreference,
			.codeBlock, .codeAssertion:
			return false
		case .subrule(let subrule):
			// A call of a regex of the program can be made again for its
			// next way to match; a built-in rule has one.
			return subrule.callee != nil
		case .interpolation:
			return true
		case .modified(_, let inner), .group(let inner):
			return leavesChoicePoints(inner)
		case .capture(let capture):
			return leavesChoicePoints(capture.pattern)
		case .sequence(let nodes):
			return nodes.contains { leavesChoicePoints($0) }
		case .quantified(let quantifier):
			return quantifier.mode != .ratchet
		case .goal(let goal):
			return leavesChoicePoints(goal.pattern) || leavesChoicePoints(goal.goal)
		default:
			return true
		}
	}

	/// True when a node can match without taking a character. Nodes the
	/// compiler does not handle yet are said to, which is the careful answer.
	static func canMatchEmpty(_ node: RegexNode) -> Bool {
		switch node.kind {
		case .literal(let text):
			return text.isEmpty
		case .builtinClass, .characterClass, .fail:
			return false
		case .anchor:
			return true
		case .sequence(let nodes):
			return nodes.allSatisfy { canMatchEmpty($0) }
		case .conjunction(_, let nodes):
			return nodes.allSatisfy { canMatchEmpty($0) }
		case .alternation(_, let branches):
			return branches.contains { canMatchEmpty($0) }
		case .group(let inner), .cut(let inner), .modified(_, let inner):
			return canMatchEmpty(inner)
		case .capture(let capture):
			return canMatchEmpty(capture.pattern)
		case .goal(let goal):
			return canMatchEmpty(goal.pattern) && canMatchEmpty(goal.goal)
		case .quantified(let quantifier):
			return quantifier.bounds != nil || quantifier.minimum == 0 || canMatchEmpty(quantifier.atom)
		case .subrule(let subrule):
			if case .lookahead = subrule.binding {
				return true
			}
			if subrule.callee != nil {
				return true
			}
			return RegexRuleCode(name: subrule.name)?.canMatchEmpty ?? true
		default:
			return true
		}
	}

	/// The number of characters a node takes whenever it matches, or nil
	/// when that depends on the text.
	static func fixedWidth(_ node: RegexNode) -> Int? {
		switch node.kind {
		case .literal(let text):
			return text.count
		case .builtinClass, .characterClass:
			return 1
		case .anchor, .captureMarker, .lookaround:
			return 0
		case .modified(let modifiers, let inner):
			return modifiers.ignoresMarks ? nil : fixedWidth(inner)
		case .group(let inner), .cut(let inner):
			return fixedWidth(inner)
		case .capture(let capture):
			return fixedWidth(capture.pattern)
		case .sequence(let nodes):
			var total = 0
			for member in nodes {
				guard let width = fixedWidth(member) else {
					return nil
				}
				total += width
			}
			return total
		case .alternation(_, let branches):
			guard let first = branches.first, let width = fixedWidth(first) else {
				return nil
			}
			for branch in branches.dropFirst() where fixedWidth(branch) != width {
				return nil
			}
			return width
		case .quantified(let quantifier):
			guard quantifier.bounds == nil, quantifier.separator == nil, quantifier.maximum == quantifier.minimum,
				let width = fixedWidth(quantifier.atom)
			else {
				return nil
			}
			return width * quantifier.minimum
		case .subrule(let subrule):
			guard subrule.callee == nil, let rule = RegexRuleCode(name: subrule.name) else {
				return nil
			}
			if case .lookahead = subrule.binding {
				return 0
			}
			return rule.singleCharacterClass == nil ? nil : 1
		default:
			return nil
		}
	}

	/// A node that matches nothing, always.
	static func nothing(at node: RegexNode) -> RegexNode {
		RegexNode(kind: .literal(""), range: node.range)
	}

	/// The start of a pattern that decides which branch of an alternation
	/// is the longest: literals, classes, built-in rules of one character,
	/// boundaries, and repetitions, groups and alternations of these. Code,
	/// lookarounds, variables and calls of other regexes end it.
	///
	/// - Returns: The start as a pattern without captures, nil when the
	///   pattern has no such start; `isComplete` is true when the start is
	///   the whole pattern.
	static func declarativePrefix(_ node: RegexNode) -> (node: RegexNode?, isComplete: Bool) {
		switch node.kind {
		case .literal, .builtinClass, .characterClass, .anchor, .fail:
			return (node, true)
		case .modified(_, let inner):
			switch inner.kind {
			case .literal, .characterClass:
				return (node, true)
			default:
				return (nil, false)
			}
		case .captureMarker:
			return (nothing(at: node), true)
		case .group(let inner), .cut(let inner):
			return declarativePrefix(inner)
		case .capture(let capture):
			return declarativePrefix(capture.pattern)
		case .sequence(let nodes):
			var taken: [RegexNode] = []
			for member in nodes {
				let prefix = declarativePrefix(member)
				if let start = prefix.node {
					taken.append(start)
				}
				if !prefix.isComplete {
					return (taken.isEmpty ? nil : RegexNode(kind: .sequence(taken), range: node.range), false)
				}
			}
			return (RegexNode(kind: .sequence(taken), range: node.range), true)
		case .subrule(let subrule):
			guard subrule.callee == nil, let rule = RegexRuleCode(name: subrule.name), subrule.arguments == nil else {
				return (nil, false)
			}
			if case .lookahead = subrule.binding {
				return (node, true)
			}
			guard rule.singleCharacterClass != nil || rule == .ident else {
				return (nil, false)
			}
			let plain = RegexSubrule(name: subrule.name, binding: .nonCapturing)
			return (RegexNode(kind: .subrule(plain), range: node.range), true)
		case .quantified(var quantifier):
			guard quantifier.bounds == nil else {
				return (nil, false)
			}
			let prefix = declarativePrefix(quantifier.atom)
			guard let start = prefix.node else {
				return (nil, false)
			}
			var separator: RegexSeparator? = nil
			if let written = quantifier.separator {
				let between = declarativePrefix(written.pattern)
				if let pattern = between.node, between.isComplete {
					separator = RegexSeparator(pattern: pattern, allowsTrailing: written.allowsTrailing)
				} else {
					// One turn is all that is known for sure.
					return (quantifier.minimum == 0 ? nil : start, false)
				}
			}
			guard prefix.isComplete else {
				return (quantifier.minimum == 0 ? nil : start, false)
			}
			quantifier.atom = start
			quantifier.separator = separator
			if quantifier.mode == .frugal {
				quantifier.mode = .greedy
			}
			return (RegexNode(kind: .quantified(quantifier), range: node.range), true)
		case .alternation(let order, let branches):
			if order == .sequential {
				// Only the first branch counts.
				guard let first = branches.first else {
					return (nil, false)
				}
				return (declarativePrefix(first).node, false)
			}
			// Every way through every branch is tried when the lengths are
			// taken, so the order of the branches plays no part here.
			var starts: [RegexNode] = []
			var isComplete = true
			for branch in branches {
				let prefix = declarativePrefix(branch)
				starts.append(prefix.node ?? nothing(at: branch))
				isComplete = isComplete && prefix.isComplete
			}
			return (RegexNode(kind: .alternation(.sequential, starts), range: node.range), isComplete)
		default:
			return (nil, false)
		}
	}
}
