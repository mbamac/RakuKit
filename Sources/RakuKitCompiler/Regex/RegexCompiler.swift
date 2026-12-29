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
// - an alternation of `|` first finds, for every branch, how much text its
//   start matches, the start being the part that is plain text and classes
//   (`RegexEmitter.prefix(of:)`), then tries the branches from the longest
//   start down. The lengths come from an automaton the runtime puts
//   together from a description of the starts, a constant made here
//   (`rxLtm`);
// - a call of another regex of the program that the match can come back
//   to is followed by code that goes back into the call (`rxResume`): the
//   regex that was called goes on where it stopped.
//
// A regex declared as a method of a grammar, a class or a role has the same
// code with another prologue and another end:
//
//          rxEnter 1 → failed     the argument is the match in progress
//          …the pattern…
//          rxPass
//          rxAction  → done       the action of the same name, if any
//          callMethod
//   done:  ret      result
//   failed: …
//
// In such a regex a name in angle brackets that is no regex in lexical
// scope is a method called on the match in progress; a name of a built-in
// rule means the built-in rule unless the grammar declares a method of that
// name, which is found out when the match runs (`rxOverride`).
//
// A `proto` regex is code that chooses among its candidates, the methods
// whose names start with its name and a colon:
//
//          rxEnter 1 → failed
//          rxProto   → next       a choice point per candidate, the best
//                                 on top, and a failure into it
//   again: rxResume, call         back into a candidate that has more ways
//          rxJump    → result
//   next:  rxProtoNext, call      the candidate of the choice point taken
//   result: rxSubResult → again
//          rxPassResult           the match of the candidate is the result
//          ret      result
//   failed: …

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
		try emitter.prepare(literal, captures: captures, &runtime)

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

	/// Compiles a regex declared as a method of a grammar, a class or a
	/// role.
	///
	/// The code takes one argument, the match in progress the method is
	/// called on, and returns a match or `Nil`. The code generator makes a
	/// closure of it, with the captures ``thunks(of:)`` asks for when the
	/// method has a pattern, and adds the closure to the type as a method
	/// of the declared name.
	///
	/// - Parameters:
	///   - declaration: The method as the parser read it.
	///   - source: The text the method was read from.
	///   - captures: The registers that hold what the pattern needs of the
	///     program around it, in the order of ``thunks(of:)``; empty for a
	///     `proto`.
	///   - runtime: The runtime the code will run in.
	/// - Returns: The code object, not rooted.
	/// - Throws: As ``compile(_:source:captures:in:)``.
	public static func compileMethod(
		_ declaration: RegexMethodDeclaration, source: Source, captures: [Register] = [], in runtime: inout Runtime
	) throws -> ObjRef {
		var emitter = RegexEmitter(source: source, isMethod: true)
		emitter.methodName = declaration.name
		emitter.symbolIDs[declaration.name] = runtime.symbols.intern(declaration.name).id
		let result = Register(RegexFrame.result)
		let failed = emitter.builder.newLabel()

		guard let literal = declaration.regex else {
			// A `proto`: the choice among the candidates.
			emitter.builder.currentLine = source.line(at: declaration.nameRange.lowerBound)
			let text = emitter.builder.constant(string: declaration.name)
			emitter.textConstant = text
			_ = emitter.builder.constant(bytes: RegexPrefix.constant(.proto, trees: []))
			emitter.builder.reserveRegisters(emitter.window + 4)
			let window = emitter.window
			let next = emitter.builder.newLabel()
			let again = emitter.builder.newLabel()
			let taken = emitter.builder.newLabel()
			let name = try emitter.symbolConstant(declaration.name, at: declaration.nameRange.lowerBound)
			emitter.builder.emitRegex(.rxEnter, 1, to: failed)
			emitter.builder.emitRegex(.rxProto, constant: name)
			emitter.builder.emitRegex(.rxAltBranch, to: next)
			emitter.builder.bind(again)
			emitter.builder.emitRegex(.rxResume, window)
			emitter.builder.emitCall(emitter.windowRegister(0), argumentCount: 1)
			emitter.builder.emitRegex(.rxJump, to: taken)
			emitter.builder.bind(next)
			emitter.builder.emitRegex(.rxProtoNext, window)
			emitter.builder.emitCall(emitter.windowRegister(0), argumentCount: 1)
			emitter.builder.bind(taken)
			emitter.builder.emitRegex(.rxSubResult, window | RegexSubResult.resumeFlag, constant: text)
			emitter.builder.emitRegex(.rxAltBranch, to: again)
			// The first candidate that matches is the one: the match can
			// go back into it, but not on to the candidates after it.
			emitter.builder.emitRegex(.rxPassResult, window, 1)
			emitter.builder.emit(.ret, result)
			emitter.builder.bind(failed)
			emitter.builder.emit(.loadNil, result)
			emitter.builder.emit(.ret, result)
			return try emitter.builder.finish(&runtime)
		}

		try emitter.prepare(literal, captures: captures, &runtime)
		// What alternations and `proto` regexes that reach this method by
		// its name need to know of its start.
		let start = emitter.prefix(of: literal.pattern).node
		_ = emitter.builder.constant(bytes: RegexPrefix.constant(.rule, trees: [start]))

		emitter.builder.emitRegex(.rxEnter, 1, to: failed)
		let table = emitter.enterCaptureScope(of: literal.pattern)
		emitter.rootTable = table
		try emitter.emit(literal.pattern)
		emitter.builder.emitRegex(.rxPass, table?.index ?? 0)
		// The action of the same name, when the parse has actions.
		let done = emitter.builder.newLabel()
		let name = try emitter.symbolConstant(declaration.name, at: declaration.nameRange.lowerBound)
		emitter.builder.emitRegex(.rxAction, emitter.window, constant: name)
		emitter.builder.emitRegex(.rxAltBranch, to: done)
		emitter.builder.emitCallMethod(name, emitter.windowRegister(0), argumentCount: 2)
		emitter.builder.bind(done)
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

	// How many levels of a pattern are walked by calls before the walk
	// starts over from a list.
	static let thunkWalkDepth = 64

	// Whoever asks for the thunks has no error to report a pattern nested
	// too deep with, so the calls go down a fixed number of levels only;
	// what lies deeper waits in a list. No pattern anybody writes gets
	// there, and the list costs nothing as long as it is empty: the thunks
	// of a regex are asked for several times. They are found in the order
	// they are written, those of the deeper parts after the others.
	static func collectThunks(_ root: RegexNode, _ found: inout [RegexThunk], _ keys: inout Set<Int>, _ runsCode: inout Bool) {
		var deeper: [RegexNode] = []
		collectThunks(root, level: 0, &deeper, &found, &keys, &runsCode)
		while let node = deeper.popLast() {
			collectThunks(node, level: 0, &deeper, &found, &keys, &runsCode)
		}
	}

	static func collectThunks(
		_ node: RegexNode,
		level: Int,
		_ deeper: inout [RegexNode],
		_ found: inout [RegexThunk],
		_ keys: inout Set<Int>,
		_ runsCode: inout Bool
	) {
		if level == thunkWalkDepth {
			deeper.append(node)
			return
		}
		let next = level + 1
		switch node.kind {
		case .sequence(let nodes), .alternation(_, let nodes), .conjunction(_, let nodes):
			for member in nodes {
				collectThunks(member, level: next, &deeper, &found, &keys, &runsCode)
			}
		case .group(let inner), .cut(let inner), .modified(_, let inner):
			collectThunks(inner, level: next, &deeper, &found, &keys, &runsCode)
		case .capture(let capture):
			collectThunks(capture.pattern, level: next, &deeper, &found, &keys, &runsCode)
		case .lookaround(let lookaround):
			collectThunks(lookaround.pattern, level: next, &deeper, &found, &keys, &runsCode)
		case .goal(let goal):
			collectThunks(goal.goal, level: next, &deeper, &found, &keys, &runsCode)
			collectThunks(goal.pattern, level: next, &deeper, &found, &keys, &runsCode)
		case .quantified(let quantifier):
			if let bounds = quantifier.bounds {
				addBlockThunk(bounds, isBounds: true, &found, &keys)
				runsCode = true
			}
			collectThunks(quantifier.atom, level: next, &deeper, &found, &keys, &runsCode)
			if let separator = quantifier.separator {
				collectThunks(separator.pattern, level: next, &deeper, &found, &keys, &runsCode)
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
			} else if let call = subrule.call {
				// A method called with arguments: the block that makes
				// the call. The arguments may ask for the match so far.
				addBlockThunk(call, isBounds: false, &found, &keys)
				runsCode = true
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
	/// True while the call about to be emitted must not be gone back into
	/// when the match comes back to it.
	var suppressesRetry = false
	/// For a regex that is a method: its name. A name in angle brackets
	/// that is no regex in lexical scope is then a method of the grammar.
	var methodName: String? = nil
	/// The numbers of the symbols of the names the pattern calls.
	var symbolIDs: [String: UInt32] = [:]
	/// The number of every alternation of the pattern that takes the
	/// branch with the longest start, by where it is written.
	var sites: [Int: UInt32] = [:]
	/// How far down the stack the emitter may go; set when the pattern
	/// is prepared, on the thread that compiles it.
	var nesting = NestingLimit.none

	/// True for a regex that is a method.
	var isRule: Bool {
		methodName != nil
	}

	init(source: Source, isMethod: Bool = false) {
		self.source = source
		if isMethod {
			builder = CodeBuilder(name: "regex", parameterCount: RegexFrame.methodParameterCount)
			var invocant = ParameterInfo(name: "", type: .mu)
			invocant.isInvocant = true
			invocant.absentType = .mu
			builder.declareParameter(0, invocant)
			// A method takes any named argument.
			builder.ignoresUnexpectedNamed = true
		} else {
			builder = CodeBuilder(name: "regex", parameterCount: RegexFrame.parameterCount)
			// The match target is an object no program sees; it is not an `Any`.
			builder.declareParameter(RegexFrame.target, name: "", type: .mu)
			// A call that goes back into a match passes its saved
			// registers alone.
			builder.optionalParameterCount = 2
		}
		builder.closureType = .regex
		builder.reserveRegisters(RegexFrame.count)
	}

	/// What every regex with a pattern needs before its code is emitted:
	/// the constant with its text, the captures of its closure, the
	/// registers under the window of calls, and the numbers the runtime
	/// gives out.
	mutating func prepare(_ literal: RegexLiteral, captures: [Register], _ runtime: inout Runtime) throws {
		builder.currentLine = source.line(at: literal.range.lowerBound)
		// Everything from here on walks the pattern with one call per
		// node. The emitter checks the stack at every node. The other
		// passes cannot throw, so the height of the pattern is checked
		// for them here, once.
		nesting = NestingLimit(lowestAddress: runtime.nativeStackFloor() ?? 0)
		if nesting.isReached(byLevels: RegexAnalysis.height(of: literal.pattern)) {
			throw SyntaxError(.nestedTooDeep, at: literal.range.lowerBound, in: source)
		}
		// Constant 0: what the regex shows when it is asked for its text.
		textConstant = builder.constant(string: source.text(in: literal.range))

		// What the regex needs of the program around it: a closure of the
		// code captures the registers the caller has put the values in.
		let needed = RegexCompiler.thunks(of: literal)
		guard captures.count == needed.count else {
			throw SyntaxError(
				.notYetImplemented(feature: "Code, variables and named regexes in a regex compiled without its surroundings"),
				at: literal.range.lowerBound, in: source)
		}
		var boundsCount = 0
		for (offset, thunk) in needed.enumerated() {
			captureIndexes[thunk.key] = builder.capture(register: captures[offset])
			if thunk.isBounds {
				boundsCount += 1
			}
		}
		// The registers that keep the counts of quantifiers lie under the
		// window of calls, which has to be on top: a call does not keep
		// what lies above its arguments.
		window = RegexFrame.count + boundsCount
		builder.reserveRegisters(window + 4)
		atomNative = runtime.findRoutine(Runtime.regexAtomRoutineName)

		var names: Set<String> = []
		var alternations: [Int] = []
		RegexAnalysis.survey(literal.pattern, names: &names, alternations: &alternations)
		for name in names where symbolIDs[name] == nil {
			symbolIDs[name] = runtime.symbols.intern(name).id
		}
		for position in alternations where sites[position] == nil {
			sites[position] = runtime.newRegexSite()
		}
	}

	/// The constant that holds the symbol of a name the pattern calls.
	mutating func symbolConstant(_ name: String, at position: Int) throws -> Constant {
		guard let id = symbolIDs[name] else {
			throw SyntaxError(.notYetImplemented(feature: "The subrule \(name) in this place"), at: position, in: source)
		}
		return builder.constant(symbol: Symbol(id: id))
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
		try emitMatchSoFar(for: block, at: node)
		builder.emitLoadCapture(windowRegister(0), try captureIndex(block.range.lowerBound, at: node))
		builder.emitCall(windowRegister(0), argumentCount: 0)
	}

	/// Emits what puts the match so far into `$/` in front of a call of a
	/// block, when the block can tell: making that match costs as much as
	/// the regex has captured, so a block that never asks goes without.
	mutating func emitMatchSoFar(for block: Block, at node: RegexNode) throws {
		guard RegexEmitter.readsMatch(block) else {
			return
		}
		let match = try captureIndex(RegexCompiler.matchVariableKey, at: node)
		builder.emitLoadCapture(windowRegister(1), match)
		builder.emitRegex(.rxSetMatch, window + 1, rootTable?.index ?? 0)
	}

	/// True when code can read the `$/` it runs with: it names the
	/// variable, anywhere inside it, or calls `make`, which stores its
	/// value in the match `$/` holds. `$0`, `$<name>` and `$¢` are `$/` to
	/// the parser already. Code that does neither cannot reach the
	/// variable: it is lexical, and what the code calls has a `$/` of its
	/// own.
	static func readsMatch(_ block: Block) -> Bool {
		var reads = false
		TreeSurvey.visit(block.statements, reach: .unit) { expression in
			switch expression.kind {
			case .variable(let variable):
				if variable.text == "$/" {
					reads = true
				}
			case .call(let call):
				// Text compiled while the program runs sees every variable
				// of the place it is compiled at, this one included.
				if call.name.text == "make" || call.name.text == "EVAL" {
					reads = true
				}
			default:
				break
			}
		}
		return reads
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
	/// - Parameters:
	///   - flags: How a string or a list is turned into a regex, see
	///     `Runtime.regexAtomRoutineName`.
	///   - isResumable: True when the match can come back to the call for
	///     another way to match.
	mutating func emitRegexCall(flags: Int64, isResumable: Bool, at node: RegexNode) throws {
		guard let native = atomNative else {
			throw notYetImplemented("Variables and named regexes in a regex, in an interpreter without them", at: node)
		}
		builder.emitLoadInt(windowRegister(1), flags)
		builder.emitCallNative(native, windowRegister(0), argumentCount: 2)
		builder.emit(.move, windowRegister(1), Register(RegexFrame.target))
		builder.emit(.move, windowRegister(2), Register(RegexFrame.position))
		builder.emitLoadInt(windowRegister(3), isResumable ? RegexCallFlags.resumable : 0)
		builder.emitCall(windowRegister(0), argumentCount: 3)
	}

	// A call the match can come back to:
	//
	//           rxJump      → first
	//   again:  rxResume               the regex that was called and its
	//           call                   saved registers; it goes on where
	//           rxJump      → result   it stopped
	//   first:  …the value, the call…
	//   result: rxSubResult            takes the result; when the regex
	//           rxAltBranch → again    stopped with ways to match left,
	//                                  leaves a choice point at `again`
	//
	// A call the match does not come back to is the last two lines without
	// the word that names `again`.

	/// The labels of a call that is being emitted; both nil for a call the
	/// match does not come back to.
	struct CallLabels {
		var again: Label?
		var result: Label?

		var isResumable: Bool {
			again != nil
		}
	}

	/// Starts a call: emits the code that goes back into it, unless the
	/// call is one the match must not come back to.
	mutating func beginRegexCall() -> CallLabels {
		if suppressesRetry {
			suppressesRetry = false
			return CallLabels(again: nil, result: nil)
		}
		let first = builder.newLabel()
		let again = builder.newLabel()
		let result = builder.newLabel()
		builder.emitRegex(.rxJump, to: first)
		builder.bind(again)
		builder.emitRegex(.rxResume, window)
		builder.emitCall(windowRegister(0), argumentCount: 1)
		builder.emitRegex(.rxJump, to: result)
		builder.bind(first)
		return CallLabels(again: again, result: result)
	}

	/// Ends a call: takes its result from the first register of the window.
	mutating func endRegexCall(_ labels: CallLabels, operand: Int, name: Constant) {
		if let again = labels.again, let result = labels.result {
			builder.bind(result)
			builder.emitRegex(.rxSubResult, operand | RegexSubResult.resumeFlag, constant: name)
			builder.emitRegex(.rxAltBranch, to: again)
		} else {
			builder.emitRegex(.rxSubResult, operand, constant: name)
		}
	}

	/// Emits a variable or a block whose value is matched.
	mutating func emitInterpolation(_ interpolation: RegexInterpolation, at node: RegexNode) throws {
		let call = beginRegexCall()
		switch interpolation.source {
		case .variable(let expression):
			builder.emitLoadCapture(windowRegister(0), try captureIndex(expression.range.lowerBound, at: node))
		case .block(let block):
			try emitBlockCall(block, at: node)
		}
		let flags: Int64 = (interpolation.isPattern ? 1 : 0) | (interpolation.isSequential ? 2 : 0)
		try emitRegexCall(flags: flags, isResumable: call.isResumable, at: node)
		endRegexCall(call, operand: window, name: textConstant ?? builder.constant(string: ""))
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
		let call = beginRegexCall()
		builder.emitLoadCapture(windowRegister(0), try captureIndex(callee.range.lowerBound, at: node))
		if subrule.calleeIsMethod {
			// A method of a grammar takes the match in progress, with the
			// position, where its invocant belongs. A regex that is no
			// method has none and makes one for the call.
			let flags = RegexCursorFlags.makesOwn | (call.isResumable ? RegexCursorFlags.resumable : 0)
			builder.emitRegex(.rxCursor, window + 1, flags)
			builder.emitCall(windowRegister(0), argumentCount: 1)
		} else {
			try emitRegexCall(flags: 0, isResumable: call.isResumable, at: node)
		}
		let taken = resultOperand(capturedAs: captureName)
		endRegexCall(call, operand: taken.operand, name: taken.name)
		for _ in subrule.aliases {
			emitCaptureEvent(.aliasClose)
		}
	}

	/// The operands of `rxSubResult` for a call whose result is in the
	/// first register of the window and is captured under a name, or not
	/// captured.
	mutating func resultOperand(capturedAs captureName: String?) -> (operand: Int, name: Constant) {
		var operand = window
		var name = textConstant ?? builder.constant(string: "")
		if let captureName {
			operand |= RegexSubResult.captureFlag
			if listKeys.contains(.named(captureName)) {
				operand |= RegexSubResult.listFlag
			}
			name = builder.constant(string: captureName)
		}
		return (operand, name)
	}

	// A call of a method of the grammar:
	//
	//           rxOverride             only for a name that is also a
	//           rxAltBranch → builtin  built-in rule
	//           …a call as above: rxCursor puts the match in progress,
	//            with the position, where the invocant belongs…
	//           rxJump      → done
	//   builtin: rxBuiltinRule
	//   done:
	//
	// With arguments the call is made by a block, which the regex captured
	// where it was written and which gets the match in progress as its
	// topic.

	/// Emits the call of a method of the grammar.
	///
	/// - Parameter builtin: The built-in rule of the same name, which is
	///   meant when the grammar declares no such method.
	mutating func emitMethodSubrule(_ subrule: RegexSubrule, builtin: RegexRuleCode?, at node: RegexNode) throws {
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
		var builtinLabel: Label? = nil
		if builtin != nil {
			let label = builder.newLabel()
			builtinLabel = label
			builder.emitRegex(.rxOverride, constant: try symbolConstant(subrule.name, at: node.range.lowerBound))
			builder.emitRegex(.rxAltBranch, to: label)
		}
		for alias in subrule.aliases {
			emitCaptureEvent(.aliasOpen, key: .named(alias))
		}
		let call = beginRegexCall()
		// A regex that is no method has a match in progress only when it
		// was called on one; matched on its own it makes one for the call.
		let cursorFlags = (call.isResumable ? RegexCursorFlags.resumable : 0) | (isRule ? 0 : RegexCursorFlags.makesOwn)
		if let block = subrule.call {
			// The arguments find the match so far in `$/`.
			try emitMatchSoFar(for: block, at: node)
			builder.emitLoadCapture(windowRegister(0), try captureIndex(block.range.lowerBound, at: node))
			builder.emitRegex(.rxCursor, window + 1, cursorFlags)
			builder.emitCall(windowRegister(0), argumentCount: 1)
		} else {
			builder.emitRegex(.rxCursor, window, cursorFlags)
			builder.emitCallMethod(
				try symbolConstant(subrule.name, at: node.range.lowerBound), windowRegister(0), argumentCount: 1)
		}
		let taken = resultOperand(capturedAs: captureName)
		endRegexCall(call, operand: taken.operand, name: taken.name)
		for _ in subrule.aliases {
			emitCaptureEvent(.aliasClose)
		}
		if let builtin, let builtinLabel {
			let done = builder.newLabel()
			builder.emitRegex(.rxJump, to: done)
			builder.bind(builtinLabel)
			emitBuiltinSubrule(subrule, builtin)
			builder.bind(done)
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
		if nesting.isReached() {
			throw SyntaxError(.nestedTooDeep, at: node.range.lowerBound, in: source)
		}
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
			if let method = methodClassTerm(characterClass) {
				// `<+name>` and `<-name>` with a method of the grammar:
				// what the method matches, or one character where it
				// does not match.
				let call = RegexSubrule(name: method.name, binding: method.isSubtracted ? .lookahead(negated: true) : .nonCapturing)
				// A class matches in one way: the match does not go back
				// into the method.
				suppressesRetry = !method.isSubtracted
				try emitSubrule(call, at: node)
				suppressesRetry = false
				if method.isSubtracted {
					builder.emitRegex(.rxClass, Int(RegexClassCode.any.rawValue), 0)
				}
			} else {
				try emitCharacterClass(characterClass, ignoresCase: false, at: node)
			}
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
			if RegexAnalysis.isCall(inner, inRule: isRule) {
				// A call that is cut is simply made without the choice
				// point that would go back into it.
				suppressesRetry = true
				try emit(inner)
				suppressesRetry = false
			} else if RegexAnalysis.leavesChoicePoints(inner, inRule: isRule) {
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

	/// For a class that is one name which no built-in class has, in a
	/// regex that is a method: the name, a method of the grammar, and
	/// whether the class is what the method does not match.
	func methodClassTerm(_ characterClass: RegexCharacterClass) -> (name: String, isSubtracted: Bool)? {
		guard isRule, characterClass.terms.count == 1, case .named(let name) = characterClass.terms[0].set,
			RegexRuleCode(name: name)?.singleCharacterClass == nil
		else {
			return nil
		}
		return (name, characterClass.terms[0].isSubtracted)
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
		let bytes = try classProgram(characterClass, ignoresMarks: ignoresMarks, at: node)
		let constant = builder.constant(bytes: bytes)
		builder.emitRegex(.rxCharClass, (ignoresCase ? 1 : 0) | (ignoresMarks ? 2 : 0), constant: constant)
	}

	/// The bytes that describe a class put together from sets.
	func classProgram(_ characterClass: RegexCharacterClass, ignoresMarks: Bool, at node: RegexNode) throws -> [UInt8] {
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
		return program.bytes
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
		let known = RegexRuleCode(name: subrule.name)
		if isRule {
			// A method of the grammar; with arguments it is never the
			// built-in rule.
			try emitMethodSubrule(subrule, builtin: subrule.call == nil ? known : nil, at: node)
			return
		}
		guard let rule = known else {
			// A name that is neither a regex in lexical scope nor a
			// built-in rule is a method of whatever the regex is matched
			// for: of the grammar when the regex was added to one as a
			// method, of a plain match otherwise, which has none.
			if subrule.arguments != nil && subrule.call == nil {
				throw notYetImplemented("Arguments of subrules in regexes", at: node)
			}
			try emitMethodSubrule(subrule, builtin: nil, at: node)
			return
		}
		if subrule.arguments != nil {
			throw notYetImplemented("Arguments of subrules in regexes", at: node)
		}
		emitBuiltinSubrule(subrule, rule)
	}

	/// Emits a built-in rule.
	mutating func emitBuiltinSubrule(_ subrule: RegexSubrule, _ rule: RegexRuleCode) {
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
		guard let site = sites[node.range.lowerBound] else {
			throw notYetImplemented("An alternation in this place", at: node)
		}
		builder.emitRegex(.rxAltBegin, mark, branches.count)
		// The starts of the branches, for the automaton that finds how
		// much text each of them matches.
		var starts: [RegexPrefixNode] = []
		for branch in branches {
			starts.append(prefix(of: branch).node)
		}
		let description = builder.constant(bytes: RegexPrefix.constant(.alternation, site: site, trees: starts))
		builder.emitRegex(.rxLtm, constant: description)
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
			if let width = RegexAnalysis.fixedWidth(lookaround.pattern, inRule: isRule), width <= 64 {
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
		let isPlain = quantifier.maximum == nil && quantifier.minimum <= 1
			&& !RegexAnalysis.canMatchEmpty(atom, inRule: isRule)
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
	/// How many nodes stand inside one another at the deepest place of a
	/// pattern.
	///
	/// The questions below, the survey of captures and the description
	/// of the start go down a pattern one call per node and cannot
	/// throw, so the emitter asks this first and refuses a pattern they
	/// could not get to the bottom of. It is counted with a list of the
	/// nodes still to visit, so that the count itself needs no stack.
	static func height(of root: RegexNode) -> Int {
		var waiting: [(node: RegexNode, depth: Int)] = [(root, 1)]
		var tallest = 0
		while let (node, depth) = waiting.popLast() {
			if depth > tallest {
				tallest = depth
			}
			switch node.kind {
			case .sequence(let nodes), .alternation(_, let nodes), .conjunction(_, let nodes):
				for member in nodes {
					waiting.append((member, depth + 1))
				}
			case .group(let inner), .cut(let inner), .modified(_, let inner):
				waiting.append((inner, depth + 1))
			case .capture(let capture):
				waiting.append((capture.pattern, depth + 1))
			case .lookaround(let lookaround):
				waiting.append((lookaround.pattern, depth + 1))
			case .goal(let goal):
				waiting.append((goal.goal, depth + 1))
				waiting.append((goal.pattern, depth + 1))
			case .quantified(let quantifier):
				waiting.append((quantifier.atom, depth + 1))
				if let separator = quantifier.separator {
					waiting.append((separator.pattern, depth + 1))
				}
			case .literal, .builtinClass, .characterClass, .anchor, .subrule, .codeBlock, .codeAssertion,
				.captureMarker, .backreference, .interpolation, .fail:
				break
			}
		}
		return tallest
	}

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

	/// True for a name in angle brackets that calls code of the program:
	/// a regex in lexical scope, in a regex that is a method any name but
	/// `at`, and elsewhere a name no built-in rule has, which is a method
	/// of what the regex is matched for.
	static func callsProgram(_ subrule: RegexSubrule, inRule: Bool) -> Bool {
		if subrule.callee != nil {
			return true
		}
		return subrule.name != "at" && (inRule || RegexRuleCode(name: subrule.name) == nil)
	}

	/// True for a node that is one call of a regex of the program: a regex
	/// called by name, a variable or a block whose value is matched.
	///
	/// - Parameter inRule: True in a regex that is a method: a name in
	///   angle brackets is then a method of the grammar, whatever the
	///   built-in rules are called.
	static func isCall(_ node: RegexNode, inRule: Bool = false) -> Bool {
		switch node.kind {
		case .interpolation:
			return true
		case .subrule(let subrule):
			if case .lookahead = subrule.binding {
				return false
			}
			return callsProgram(subrule, inRule: inRule)
		case .modified(_, let inner):
			return isCall(inner, inRule: inRule)
		default:
			return false
		}
	}

	/// True when the code of a node can leave choice points behind when it
	/// has matched. Nodes the compiler does not handle yet are said to.
	static func leavesChoicePoints(_ node: RegexNode, inRule: Bool = false) -> Bool {
		switch node.kind {
		case .literal, .builtinClass, .characterClass, .anchor, .fail, .captureMarker, .lookaround, .cut, .backreference,
			.codeBlock, .codeAssertion:
			return false
		case .subrule(let subrule):
			// The match can go back into a call of a regex of the
			// program for its next way to match; a built-in rule has one.
			return callsProgram(subrule, inRule: inRule)
		case .interpolation:
			return true
		case .modified(_, let inner), .group(let inner):
			return leavesChoicePoints(inner, inRule: inRule)
		case .capture(let capture):
			return leavesChoicePoints(capture.pattern, inRule: inRule)
		case .sequence(let nodes):
			return nodes.contains { leavesChoicePoints($0, inRule: inRule) }
		case .quantified(let quantifier):
			return quantifier.mode != .ratchet
		case .goal(let goal):
			return leavesChoicePoints(goal.pattern, inRule: inRule) || leavesChoicePoints(goal.goal, inRule: inRule)
		default:
			return true
		}
	}

	/// True when a node can match without taking a character. Nodes the
	/// compiler does not handle yet are said to, which is the careful answer.
	static func canMatchEmpty(_ node: RegexNode, inRule: Bool = false) -> Bool {
		switch node.kind {
		case .literal(let text):
			return text.isEmpty
		case .builtinClass, .characterClass, .fail:
			return false
		case .anchor:
			return true
		case .sequence(let nodes):
			return nodes.allSatisfy { canMatchEmpty($0, inRule: inRule) }
		case .conjunction(_, let nodes):
			return nodes.allSatisfy { canMatchEmpty($0, inRule: inRule) }
		case .alternation(_, let branches):
			return branches.contains { canMatchEmpty($0, inRule: inRule) }
		case .group(let inner), .cut(let inner), .modified(_, let inner):
			return canMatchEmpty(inner, inRule: inRule)
		case .capture(let capture):
			return canMatchEmpty(capture.pattern, inRule: inRule)
		case .goal(let goal):
			return canMatchEmpty(goal.pattern, inRule: inRule) && canMatchEmpty(goal.goal, inRule: inRule)
		case .quantified(let quantifier):
			return quantifier.bounds != nil || quantifier.minimum == 0 || canMatchEmpty(quantifier.atom, inRule: inRule)
		case .subrule(let subrule):
			if case .lookahead = subrule.binding {
				return true
			}
			if callsProgram(subrule, inRule: inRule) {
				// What a regex of the program matches is not known here.
				return true
			}
			return RegexRuleCode(name: subrule.name)?.canMatchEmpty ?? true
		default:
			return true
		}
	}

	/// The number of characters a node takes whenever it matches, or nil
	/// when that depends on the text.
	static func fixedWidth(_ node: RegexNode, inRule: Bool = false) -> Int? {
		switch node.kind {
		case .literal(let text):
			return text.count
		case .builtinClass, .characterClass:
			return 1
		case .anchor, .captureMarker, .lookaround:
			return 0
		case .modified(let modifiers, let inner):
			return modifiers.ignoresMarks ? nil : fixedWidth(inner, inRule: inRule)
		case .group(let inner), .cut(let inner):
			return fixedWidth(inner, inRule: inRule)
		case .capture(let capture):
			return fixedWidth(capture.pattern, inRule: inRule)
		case .sequence(let nodes):
			var total = 0
			for member in nodes {
				guard let width = fixedWidth(member, inRule: inRule) else {
					return nil
				}
				total += width
			}
			return total
		case .alternation(_, let branches):
			guard let first = branches.first, let width = fixedWidth(first, inRule: inRule) else {
				return nil
			}
			for branch in branches.dropFirst() where fixedWidth(branch, inRule: inRule) != width {
				return nil
			}
			return width
		case .quantified(let quantifier):
			guard quantifier.bounds == nil, quantifier.separator == nil, quantifier.maximum == quantifier.minimum,
				let width = fixedWidth(quantifier.atom, inRule: inRule)
			else {
				return nil
			}
			return width * quantifier.minimum
		case .subrule(let subrule):
			guard subrule.callee == nil, !inRule, let rule = RegexRuleCode(name: subrule.name) else {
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

	/// Collects what the runtime gives numbers to before the code of a
	/// pattern is emitted: the names the pattern calls, and where its
	/// alternations of the longest start are written.
	static func survey(_ node: RegexNode, names: inout Set<String>, alternations: inout [Int]) {
		switch node.kind {
		case .sequence(let nodes), .conjunction(_, let nodes):
			for member in nodes {
				survey(member, names: &names, alternations: &alternations)
			}
		case .alternation(let order, let branches):
			if order == .longestToken {
				alternations.append(node.range.lowerBound)
			}
			for branch in branches {
				survey(branch, names: &names, alternations: &alternations)
			}
		case .group(let inner), .cut(let inner), .modified(_, let inner):
			survey(inner, names: &names, alternations: &alternations)
		case .capture(let capture):
			survey(capture.pattern, names: &names, alternations: &alternations)
		case .lookaround(let lookaround):
			survey(lookaround.pattern, names: &names, alternations: &alternations)
		case .goal(let goal):
			survey(goal.goal, names: &names, alternations: &alternations)
			survey(goal.pattern, names: &names, alternations: &alternations)
		case .quantified(let quantifier):
			survey(quantifier.atom, names: &names, alternations: &alternations)
			if let separator = quantifier.separator {
				survey(separator.pattern, names: &names, alternations: &alternations)
			}
		case .subrule(let subrule):
			if subrule.callee == nil {
				names.insert(subrule.name)
			}
		case .characterClass(let characterClass):
			for term in characterClass.terms {
				if case .named(let name) = term.set {
					names.insert(name)
				}
			}
		case .literal, .builtinClass, .anchor, .codeBlock, .codeAssertion, .captureMarker, .backreference, .interpolation,
			.fail:
			break
		}
	}

}

extension RegexEmitter {
	// MARK: The declarative start

	/// The start of a pattern that decides which branch of an alternation
	/// goes first: text, classes, boundaries, built-in rules, regexes
	/// called by name in a grammar, and repetitions, groups and
	/// alternations of these. Code, lookarounds, variables and regexes in
	/// lexical scope end it.
	///
	/// - Returns: The description of the start for the automaton, and
	///   whether any way through it reaches its end: when none does, what
	///   follows the node in a sequence is not part of the start.
	func prefix(of node: RegexNode) -> (node: RegexPrefixNode, flows: Bool) {
		switch node.kind {
		case .literal(let text):
			if text.isEmpty {
				return (.empty, true)
			}
			return (RegexEmitter.literalPrefix(text), true)
		case .builtinClass(let builtin, let negated):
			return (.builtinClass(RegexEmitter.classCode(builtin), negated: negated), true)
		case .characterClass(let characterClass):
			if let method = methodClassTerm(characterClass) {
				guard !method.isSubtracted, let id = symbolIDs[method.name] else {
					return (.end, false)
				}
				return (.method(symbol: id, fallback: nil), true)
			}
			guard let program = try? classProgram(characterClass, ignoresMarks: false, at: node) else {
				return (.end, false)
			}
			return (.classProgram(program, ignoresCase: false, ignoresMarks: false), true)
		case .anchor(let anchor):
			return (.anchor(RegexEmitter.anchorCode(anchor)), true)
		case .fail:
			return (.fail, false)
		case .captureMarker:
			return (.empty, true)
		case .modified(let modifiers, let inner):
			switch inner.kind {
			case .literal(let text):
				if text.isEmpty {
					return (.empty, true)
				}
				let constant = RegexText.literalConstant(text)
				return (
					.foldedLiteral(constant: constant, ignoresCase: modifiers.ignoresCase, ignoresMarks: modifiers.ignoresMarks),
					true
				)
			case .characterClass(let characterClass):
				guard methodClassTerm(characterClass) == nil,
					let program = try? classProgram(characterClass, ignoresMarks: modifiers.ignoresMarks, at: node)
				else {
					return (.end, false)
				}
				return (
					.classProgram(program, ignoresCase: modifiers.ignoresCase, ignoresMarks: modifiers.ignoresMarks), true
				)
			default:
				return (.end, false)
			}
		case .group(let inner), .cut(let inner):
			return prefix(of: inner)
		case .capture(let capture):
			return prefix(of: capture.pattern)
		case .sequence(let nodes):
			var taken: [RegexPrefixNode] = []
			for member in nodes {
				let start = prefix(of: member)
				taken.append(start.node)
				if !start.flows {
					return (.sequence(taken), false)
				}
			}
			return (.sequence(taken), true)
		case .subrule(let subrule):
			return prefix(of: subrule)
		case .quantified(let quantifier):
			guard quantifier.bounds == nil else {
				return (.end, false)
			}
			let atom = prefix(of: quantifier.atom)
			var separator: RegexPrefixNode? = nil
			var separatorFlows = true
			if let written = quantifier.separator {
				let between = prefix(of: written.pattern)
				separator = between.node
				separatorFlows = between.flows
			}
			guard atom.flows && separatorFlows else {
				// Of the turns only the first is known, and of that one
				// only its start; no turn at all is a way through.
				if quantifier.minimum == 0 {
					return (.alternation([.sequence([atom.node, .end]), .empty]), true)
				}
				return (.sequence([atom.node, .end]), false)
			}
			return (
				.repeated(
					atom.node, minimum: quantifier.minimum, maximum: quantifier.maximum, separator: separator,
					allowsTrailing: quantifier.separator?.allowsTrailing ?? false),
				true
			)
		case .alternation(let order, let branches):
			if order == .sequential {
				// Only the first branch counts, and nothing after it:
				// whether the others are reached is not known before the
				// first one has been tried. The branch around is still
				// one to try when the first branch does not match.
				guard let first = branches.first else {
					return (.end, false)
				}
				return (.alternation([.sequence([prefix(of: first).node, .end]), .end]), false)
			}
			var starts: [RegexPrefixNode] = []
			var flows = false
			for branch in branches {
				let start = prefix(of: branch)
				starts.append(start.node)
				flows = flows || start.flows
			}
			return (.alternation(starts), flows)
		case .conjunction, .lookaround, .goal, .codeBlock, .codeAssertion, .backreference, .interpolation:
			return (.end, false)
		}
	}

	/// The start a call of a regex by name stands for.
	func prefix(of subrule: RegexSubrule) -> (node: RegexPrefixNode, flows: Bool) {
		guard subrule.callee == nil, subrule.arguments == nil, subrule.name != "at", subrule.name != "before",
			subrule.name != "after"
		else {
			return (.end, false)
		}
		let rule = RegexRuleCode(name: subrule.name)
		if case .lookahead(let negated) = subrule.binding {
			// A built-in rule looked for takes no text and is part of the
			// start; of a method looked for nothing is known.
			guard let rule, !isRule else {
				return (.end, false)
			}
			return (.rule(rule, mode: negated ? 2 : 1), true)
		}
		if isRule {
			guard let id = symbolIDs[subrule.name] else {
				return (.end, false)
			}
			// A rule of one character or `ident` is itself when the
			// grammar does not declare a method of its name.
			var fallback: RegexRuleCode? = nil
			if let rule, rule.singleCharacterClass != nil || rule == .ident {
				fallback = rule
			}
			return (.method(symbol: id, fallback: fallback), true)
		}
		guard let rule, rule.singleCharacterClass != nil || rule == .ident else {
			return (.end, false)
		}
		return (.rule(rule, mode: 0), true)
	}

	/// The description of text matched as it is.
	static func literalPrefix(_ text: String) -> RegexPrefixNode {
		// The constant of a literal is the number of its graphemes in four
		// bytes, then its text in normal form.
		let constant = RegexText.literalConstant(text)
		var graphemes = 0
		for (offset, byte) in constant.prefix(4).enumerated() {
			graphemes |= Int(byte) << (8 * offset)
		}
		return .literal(bytes: Array(constant.dropFirst(4)), graphemes: graphemes)
	}
}
