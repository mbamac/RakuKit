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
	public static func compile(_ literal: RegexLiteral, source: Source, in runtime: inout Runtime) throws -> ObjRef {
		var emitter = RegexEmitter(source: source)
		emitter.builder.currentLine = source.line(at: literal.range.lowerBound)
		// Constant 0: what the regex shows when it is asked for its text.
		_ = emitter.builder.constant(string: source.text(in: literal.range))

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
		try emitter.emit(literal.pattern)
		emitter.builder.emitRegex(.rxPass)
		let result = Register(RegexFrame.result)
		emitter.builder.emit(.ret, result)
		emitter.builder.bind(failed)
		emitter.builder.emit(.loadNil, result)
		emitter.builder.emit(.ret, result)
		return try emitter.builder.finish(&runtime)
	}
}

/// Emits the instructions of one regex.
struct RegexEmitter {
	let source: Source
	var builder: CodeBuilder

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
		case .builtinClass(let builtin, let negated):
			builder.emitRegex(.rxClass, Int(RegexEmitter.classCode(builtin).rawValue), negated ? 1 : 0)
		case .anchor(let anchor):
			guard let code = RegexEmitter.anchorCode(anchor) else {
				throw notYetImplemented("Word boundaries in regexes", at: node)
			}
			builder.emitRegex(.rxAnchor, Int(code.rawValue))
		case .quantified(let quantifier):
			try emitQuantified(quantifier, at: node)
		case .subrule(let subrule):
			try emitSubrule(subrule, at: node)
		case .alternation, .conjunction:
			throw notYetImplemented("Alternation and conjunction in regexes", at: node)
		case .characterClass:
			throw notYetImplemented("Character classes in regexes", at: node)
		case .group:
			throw notYetImplemented("Groups in regexes", at: node)
		case .capture:
			throw notYetImplemented("Captures in regexes", at: node)
		case .codeBlock, .codeAssertion:
			throw notYetImplemented("Code in regexes", at: node)
		case .goal:
			throw notYetImplemented("Goals in regexes", at: node)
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

	static func anchorCode(_ anchor: RegexAnchor) -> RegexAnchorCode? {
		switch anchor {
		case .startOfString: return .startOfString
		case .endOfString: return .endOfString
		case .startOfLine: return .startOfLine
		case .endOfLine: return .endOfLine
		case .leftWordBoundary, .rightWordBoundary, .wordBoundary, .notWordBoundary: return nil
		}
	}

	// MARK: Subrules

	mutating func emitSubrule(_ subrule: RegexSubrule, at node: RegexNode) throws {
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
		let name = builder.constant(string: captureName)
		builder.emitRegex(.rxBuiltinRule, RegexBindingCode.operand(rule, binding), constant: name)
	}

	// MARK: Quantifiers

	// A repetition is choice points and jumps. The greedy forms try the
	// atom first and leave "stop here" as the choice; the frugal forms go
	// on first and leave "one more" as the choice.
	//
	// An atom that can match without taking a character would repeat for
	// ever, so each turn of such an atom is checked: a turn that did not
	// move fails, which ends the repetition where it stood. The check
	// compares with the last choice point, and that is the one this turn
	// left only because no atom compiled here leaves choice points of its
	// own.
	mutating func emitQuantified(_ quantifier: RegexQuantifier, at node: RegexNode) throws {
		if case .anchor = quantifier.atom.kind {
			throw SyntaxError(
				.custom(
					typeName: "X::Syntax::Regex::NonQuantifiable", fields: [],
					message: "Can only quantify a construct that produces a match"),
				at: node.range.lowerBound, in: source)
		}
		if quantifier.separator != nil {
			throw notYetImplemented("Separators of quantifiers in regexes", at: node)
		}
		if quantifier.bounds != nil {
			throw notYetImplemented("Quantifiers with computed bounds in regexes", at: node)
		}
		if quantifier.mode == .ratchet {
			throw notYetImplemented("Quantifiers that do not backtrack", at: node)
		}
		let isFrugal = quantifier.mode == .frugal
		let atom = quantifier.atom
		// The check of a turn that matched nothing looks at the last choice
		// point, see above. The parser never builds such an atom today; a
		// tree that has one is refused instead of compiled wrongly.
		if quantifier.maximum == nil && RegexAnalysis.canMatchEmpty(atom) && RegexAnalysis.leavesChoicePoints(atom) {
			throw notYetImplemented("Repetition of a pattern that can match nothing and backtracks", at: node)
		}

		switch (quantifier.minimum, quantifier.maximum) {
		case (0, 1?):
			let done = builder.newLabel()
			if isFrugal {
				let once = builder.newLabel()
				builder.emitRegex(.rxSplit, to: once)
				builder.emitRegex(.rxJump, to: done)
				builder.bind(once)
				try emit(atom)
			} else {
				builder.emitRegex(.rxSplit, to: done)
				try emit(atom)
			}
			builder.bind(done)
		case (0, nil):
			try emitRepetition(of: atom, frugal: isFrugal)
		case (1, nil):
			if RegexAnalysis.canMatchEmpty(atom) {
				// The first turn may match nothing; only the turns after
				// it are checked.
				try emit(atom)
				try emitRepetition(of: atom, frugal: isFrugal)
			} else if isFrugal {
				// Go on after one turn; the choice is to take another.
				let again = builder.newLabel()
				builder.bind(again)
				try emit(atom)
				builder.emitRegex(.rxSplit, to: again)
			} else {
				let again = builder.newLabel()
				let done = builder.newLabel()
				builder.bind(again)
				try emit(atom)
				builder.emitRegex(.rxSplit, to: done)
				builder.emitRegex(.rxJump, to: again)
				builder.bind(done)
			}
		default:
			throw notYetImplemented("Quantifiers with counts in regexes", at: node)
		}
	}

	// Zero or more turns of an atom.
	mutating func emitRepetition(of atom: RegexNode, frugal: Bool) throws {
		let checksProgress = RegexAnalysis.canMatchEmpty(atom)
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
				// The choice that brought the match here is used up; this
				// one only records where the turn starts.
				builder.emitRegex(.rxSplit, to: abandoned)
			}
			try emit(atom)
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
			try emit(atom)
			if checksProgress {
				builder.emitRegex(.rxLoopCheck)
			}
			builder.emitRegex(.rxJump, to: again)
		}
		builder.bind(done)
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
		default:
			return false
		}
	}

	/// True when the code of a node can leave choice points behind when it
	/// has matched. Nodes the compiler does not handle yet are said to.
	static func leavesChoicePoints(_ node: RegexNode) -> Bool {
		switch node.kind {
		case .literal, .builtinClass, .anchor, .subrule:
			return false
		case .sequence(let nodes):
			return nodes.contains { leavesChoicePoints($0) }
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
		case .builtinClass:
			return false
		case .anchor:
			return true
		case .sequence(let nodes):
			return nodes.allSatisfy { canMatchEmpty($0) }
		case .quantified(let quantifier):
			return quantifier.minimum == 0 || canMatchEmpty(quantifier.atom)
		case .subrule(let subrule):
			if case .lookahead = subrule.binding {
				return true
			}
			return RegexRuleCode(name: subrule.name)?.canMatchEmpty ?? true
		default:
			return true
		}
	}
}
