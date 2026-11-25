// The compiler of regexes on trees made by hand, some of them of a form the
// parser does not build: the compiler is public, so it has to refuse what it
// would compile wrongly instead of trusting its only caller.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

/// A regex node that covers the whole of a source text; the tests do not look
/// at positions.
private func node(_ kind: RegexNodeKind, in text: String) -> RegexNode {
	RegexNode(kind: kind, range: SourceRange(0, text.unicodeScalars.count))
}

/// What compiling a hand-made tree did: the error it threw, or `nil` when it
/// compiled.
private func compileError(_ build: (String) -> RegexNode, mode: HeapMode) throws -> SyntaxError? {
	let text = "/a?*/"
	var runtime = try makeCompilerRuntime(mode, recorder: CallRecorder())
	let literal = RegexLiteral(pattern: build(text), scope: ScopeID(0), range: SourceRange(0, text.unicodeScalars.count))
	do {
		_ = try RegexCompiler.compile(literal, source: Source(text), in: &runtime)
		return nil
	} catch let error as SyntaxError {
		return error
	}
}

@Suite("Regex compiler: trees the parser does not build")
struct RegexCompilerTreeTests {
	@Test("a repetition without an upper bound of an atom that can match nothing and leaves choice points counts its turns and compiles", arguments: HeapMode.allCases)
	func emptyAtomThatBacktracks(_ mode: HeapMode) throws {
		let error = try compileError({ text in
			let letter = node(.literal("a"), in: text)
			let optional = node(.quantified(RegexQuantifier(atom: letter, minimum: 0, maximum: 1)), in: text)
			return node(.quantified(RegexQuantifier(atom: optional, minimum: 0, maximum: nil)), in: text)
		}, mode: mode)
		#expect(error == nil, "\(String(describing: error?.message))")
	}

	@Test("the same with at least one repetition compiles too", arguments: HeapMode.allCases)
	func emptyAtomThatBacktracksOnePlus(_ mode: HeapMode) throws {
		let error = try compileError({ text in
			let letter = node(.literal("a"), in: text)
			let optional = node(.quantified(RegexQuantifier(atom: letter, minimum: 0, maximum: 1)), in: text)
			return node(.quantified(RegexQuantifier(atom: optional, minimum: 1, maximum: nil)), in: text)
		}, mode: mode)
		#expect(error == nil, "\(String(describing: error?.message))")
	}

	@Test("a count above what the instruction can hold is not done yet", arguments: HeapMode.allCases)
	func countBeyondTheOperand(_ mode: HeapMode) throws {
		let error = try compileError({ text in
			let letter = node(.literal("a"), in: text)
			return node(.quantified(RegexQuantifier(atom: letter, minimum: 70_000, maximum: 70_000)), in: text)
		}, mode: mode)
		let failure = try #require(error, "the tree compiled")
		#expect(failure.typeName == "X::NYI")
	}

	@Test("a quantifier on a marker of the match is not quantifiable either", arguments: HeapMode.allCases)
	func quantifiedMarker(_ mode: HeapMode) throws {
		let error = try compileError({ text in
			let marker = node(.captureMarker(isStart: true), in: text)
			return node(.quantified(RegexQuantifier(atom: marker, minimum: 1, maximum: nil)), in: text)
		}, mode: mode)
		let failure = try #require(error, "the tree compiled")
		#expect(failure.typeName == "X::Syntax::Regex::NonQuantifiable")
	}

	@Test("a repeated capture of a longest-token alternation compiles", arguments: HeapMode.allCases)
	func repeatedCaptureOfAlternation(_ mode: HeapMode) throws {
		let error = try compileError({ text in
			let first = node(.literal("a"), in: text)
			let second = node(.literal("ab"), in: text)
			let alternation = node(.alternation(.longestToken, [first, second]), in: text)
			let capture = node(.capture(RegexCapture(name: nil, pattern: alternation)), in: text)
			return node(.quantified(RegexQuantifier(atom: capture, minimum: 0, maximum: nil)), in: text)
		}, mode: mode)
		#expect(error == nil, "\(String(describing: error?.message))")
	}

	@Test("a reference to a capture compiles", arguments: HeapMode.allCases)
	func backreferenceCompiles(_ mode: HeapMode) throws {
		let error = try compileError({ text in
			node(.backreference(.positional(0)), in: text)
		}, mode: mode)
		#expect(error == nil, "\(String(describing: error?.message))")
	}

	@Test("an atom that cannot match nothing needs no such check: a repetition of a repetition of it compiles", arguments: HeapMode.allCases)
	func nonEmptyAtomCompiles(_ mode: HeapMode) throws {
		let error = try compileError({ text in
			let letter = node(.literal("a"), in: text)
			let plus = node(.quantified(RegexQuantifier(atom: letter, minimum: 1, maximum: nil)), in: text)
			return node(.quantified(RegexQuantifier(atom: plus, minimum: 0, maximum: nil)), in: text)
		}, mode: mode)
		#expect(error == nil, "\(String(describing: error?.message))")
	}

	@Test("an empty atom that leaves no choice point is fine, bounded or not", arguments: HeapMode.allCases)
	func emptyAtomWithoutChoices(_ mode: HeapMode) throws {
		let error = try compileError({ text in
			let empty = node(.literal(""), in: text)
			return node(.quantified(RegexQuantifier(atom: empty, minimum: 0, maximum: nil)), in: text)
		}, mode: mode)
		#expect(error == nil, "\(String(describing: error?.message))")
	}

	@Test("a bounded repetition of an empty atom that backtracks is not refused by that check", arguments: HeapMode.allCases)
	func boundedRepetitionIsNotChecked(_ mode: HeapMode) throws {
		let error = try compileError({ text in
			let letter = node(.literal("a"), in: text)
			let optional = node(.quantified(RegexQuantifier(atom: letter, minimum: 0, maximum: 1)), in: text)
			return node(.quantified(RegexQuantifier(atom: optional, minimum: 0, maximum: 1)), in: text)
		}, mode: mode)
		#expect(error == nil, "\(String(describing: error?.message))")
	}

	@Test("a quantifier on a boundary is not quantifiable", arguments: HeapMode.allCases)
	func quantifiedAnchor(_ mode: HeapMode) throws {
		let error = try compileError({ text in
			let start = node(.anchor(.startOfString), in: text)
			return node(.quantified(RegexQuantifier(atom: start, minimum: 0, maximum: nil)), in: text)
		}, mode: mode)
		let failure = try #require(error, "the tree compiled")
		#expect(failure.typeName == "X::Syntax::Regex::NonQuantifiable")
	}
}
