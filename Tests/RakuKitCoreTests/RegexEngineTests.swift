// Tests of the regex engine in the core, on regexes put together by hand from
// its instructions (see `RegexTestSupport.swift`): backtracking, frugal
// repetition, boundaries, classes, the built-in rules and what they capture,
// graphemes, the backtracking stack and its limits, and repetition over
// something that matches nothing.

import RakuKitCore
import Testing

struct RegexCase: Sendable, CustomTestStringConvertible {
	let source: String
	let nodes: [RxNode]
	let text: String
	let expected: RegexRun

	init(_ source: String, _ nodes: [RxNode], on text: String, _ expected: RegexRun) {
		self.source = source
		self.nodes = nodes
		self.text = text
		self.expected = expected
	}

	var testDescription: String { "\(source) on \(text.debugDescription)" }
}

private func matched(_ from: Int, _ to: Int, _ text: String) -> RegexRun {
	.matched(from: from, to: to, text: text)
}

private let backtrackingCases: [RegexCase] = [
	RegexCase("a+ab", [plus(lit("a")), lit("ab")], on: "aaab", matched(0, 4, "aaab")),
	RegexCase("a+ab", [plus(lit("a")), lit("ab")], on: "aaa", .noMatch),
	RegexCase("a+", [plus(lit("a"))], on: "xaaay", matched(1, 4, "aaa")),
	RegexCase("a+", [plus(lit("a"))], on: "ba", matched(1, 2, "a")),
	RegexCase("a*", [star(lit("a"))], on: "ba", matched(0, 0, "")),
	RegexCase("a+b", [plus(lit("a")), lit("b")], on: "aaac", .noMatch),
	RegexCase("a+b", [plus(lit("a")), lit("b")], on: "caab", matched(1, 4, "aab")),
	RegexCase("ab?c", [lit("a"), optional(lit("b")), lit("c")], on: "ac", matched(0, 2, "ac")),
	RegexCase("ab?c", [lit("a"), optional(lit("b")), lit("c")], on: "abc", matched(0, 3, "abc")),
	RegexCase("ab?c", [lit("a"), optional(lit("b")), lit("c")], on: "abbc", .noMatch),
	RegexCase("a*a", [star(lit("a")), lit("a")], on: "aaa", matched(0, 3, "aaa")),

	// Frugal forms take as little as they can, and more only when the rest needs it.
	RegexCase("a+?", [plus(lit("a"), frugal: true)], on: "aaa", matched(0, 1, "a")),
	RegexCase("a*?", [star(lit("a"), frugal: true)], on: "aaa", matched(0, 0, "")),
	RegexCase("a??", [optional(lit("a"), frugal: true)], on: "aaa", matched(0, 0, "")),
	RegexCase("a+?b", [plus(lit("a"), frugal: true), lit("b")], on: "aaab", matched(0, 4, "aaab")),
	RegexCase("a*?b", [star(lit("a"), frugal: true), lit("b")], on: "aab", matched(0, 3, "aab")),
	RegexCase("a??a", [optional(lit("a"), frugal: true), lit("a")], on: "a", matched(0, 1, "a")),
]

private let boundaryCases: [RegexCase] = [
	RegexCase("^abc$", [.anchor(.startOfString), lit("abc"), .anchor(.endOfString)], on: "abc", matched(0, 3, "abc")),
	// The end of the text is not in front of a final line end.
	RegexCase("^abc$", [.anchor(.startOfString), lit("abc"), .anchor(.endOfString)], on: "abc\n", .noMatch),
	RegexCase("^ab", [.anchor(.startOfString), lit("ab")], on: "abc", matched(0, 2, "ab")),
	RegexCase("^b", [.anchor(.startOfString), lit("b")], on: "ab", .noMatch),
	RegexCase("c$", [lit("c"), .anchor(.endOfString)], on: "abc", matched(2, 3, "c")),
	RegexCase("^^b", [.anchor(.startOfLine), lit("b")], on: "a\nb", matched(2, 3, "b")),
	RegexCase("a\\n^^", [lit("a"), cls(.newline), .anchor(.startOfLine)], on: "a\n", .noMatch),
	// The end of a line is not at the very end of a text that stops after a line end.
	RegexCase("\\n$$", [cls(.newline), .anchor(.endOfLine)], on: "a\n", .noMatch),
	RegexCase("$$", [.anchor(.endOfLine)], on: "a\n", matched(1, 1, "")),
	RegexCase("$$", [.anchor(.endOfLine)], on: "a", matched(1, 1, "")),
	RegexCase("a$$", [lit("a"), .anchor(.endOfLine)], on: "a\n", matched(0, 1, "a")),
	RegexCase("a$$", [lit("a"), .anchor(.endOfLine)], on: "ab", .noMatch),
	RegexCase("^^$$", [.anchor(.startOfLine), .anchor(.endOfLine)], on: "", matched(0, 0, "")),
	RegexCase("$$", [.anchor(.endOfLine)], on: "a\r\nb", matched(1, 1, "")),
]

private let graphemeCases: [RegexCase] = [
	// A literal has to end where a grapheme ends.
	RegexCase("e", [lit("e")], on: "e\u{301}", .noMatch),
	RegexCase("e", [lit("e")], on: "xe", matched(1, 2, "e")),
	// Both sides are compared in normalization form C.
	RegexCase("\u{E9}", [lit("\u{E9}")], on: "\u{E9}", matched(0, 1, "\u{E9}")),
	RegexCase("e\u{301}", [lit("e\u{301}")], on: "\u{E9}", matched(0, 1, "\u{E9}")),
	RegexCase("\u{E9}", [lit("\u{E9}")], on: "e\u{301}", matched(0, 1, "\u{E9}")),
	// A carriage return and a line feed are one grapheme.
	RegexCase("^\\n$", [.anchor(.startOfString), cls(.newline), .anchor(.endOfString)], on: "\r\n", matched(0, 1, "\r\n")),
	RegexCase("^.$", [.anchor(.startOfString), cls(.any), .anchor(.endOfString)], on: "\r\n", matched(0, 1, "\r\n")),
	RegexCase("\\v\\v", [cls(.verticalSpace), cls(.verticalSpace)], on: "\r\n", .noMatch),
	RegexCase("\\v\\v", [cls(.verticalSpace), cls(.verticalSpace)], on: "\n\n", matched(0, 2, "\n\n")),
	// Positions count graphemes, not scalars.
	RegexCase("b", [lit("b")], on: "e\u{301}\u{301}b", matched(1, 2, "b")),
	RegexCase(".", [cls(.any)], on: "\u{1F468}\u{200D}\u{1F469}", matched(0, 1, "\u{1F468}\u{200D}\u{1F469}")),
]

private let classCases: [RegexCase] = [
	// `\d` takes the decimal digits of every script.
	RegexCase("\\d+", [plus(cls(.digit))], on: "x\u{663}\u{FF15}y", matched(1, 3, "\u{663}\u{FF15}")),
	RegexCase("\\d", [cls(.digit)], on: "\u{2167}", .noMatch),
	RegexCase("\\d", [cls(.digit)], on: "\u{B2}", .noMatch),
	RegexCase("\\D", [cls(.digit, negated: true)], on: "5a", matched(1, 2, "a")),
	RegexCase("\\w+", [plus(cls(.word))], on: "\u{E9}_1 x", matched(0, 3, "\u{E9}_1")),
	RegexCase("\\s+", [plus(cls(.space))], on: "a \t\nb", matched(1, 4, " \t\n")),
	RegexCase("\\h+", [plus(cls(.horizontalSpace))], on: "a \t\nb", matched(1, 3, " \t")),
	RegexCase("\\v+", [plus(cls(.verticalSpace))], on: "a \t\n\nb", matched(3, 5, "\n\n")),
	RegexCase(".+", [plus(cls(.any))], on: "ab", matched(0, 2, "ab")),
	RegexCase("\\W", [cls(.word, negated: true)], on: "a-", matched(1, 2, "-")),
]

private let ruleCases: [RegexCase] = [
	RegexCase("<ident>", [rule(.ident, .capture)], on: "a1_b c", matched(0, 4, "a1_b")),
	RegexCase("<ident>", [rule(.ident, .capture)], on: "1a", matched(1, 2, "a")),
	RegexCase("<ident>", [rule(.ident, .capture)], on: "___", matched(0, 3, "___")),
	RegexCase("a<ws>b", [lit("a"), rule(.ws), lit("b")], on: "ab", .noMatch),
	RegexCase("a<ws>b", [lit("a"), rule(.ws), lit("b")], on: "a b", matched(0, 3, "a b")),
	RegexCase("a<ws>b", [lit("a"), rule(.ws), lit("b")], on: "a \t b", matched(0, 5, "a \t b")),
	RegexCase("<ws>", [rule(.ws)], on: "ab", matched(0, 0, "")),
	RegexCase("<?alpha>", [rule(.alpha, .lookahead)], on: "1a", matched(1, 1, "")),
	RegexCase("<!alpha>", [rule(.alpha, .negatedLookahead)], on: "a", matched(1, 1, "")),
	RegexCase("<!alpha>", [rule(.alpha, .negatedLookahead)], on: "1", matched(0, 0, "")),
	RegexCase("<alpha>+", [plus(rule(.alpha))], on: "ab1", matched(0, 2, "ab")),
]

private let emptyRepetitionCases: [RegexCase] = [
	// A turn of a repetition that took nothing counts as a failure, so
	// these end; they match as if the repetition was not there.
	RegexCase("<?alpha>*b", [star(rule(.alpha, .lookahead)), lit("b")], on: "abc", matched(1, 2, "b")),
	RegexCase("<?alpha>+b", [plus(rule(.alpha, .lookahead)), lit("b")], on: "abc", matched(1, 2, "b")),
	RegexCase("<?alpha>*?b", [star(rule(.alpha, .lookahead), frugal: true), lit("b")], on: "abc", matched(1, 2, "b")),
	RegexCase("<?alpha>+?b", [plus(rule(.alpha, .lookahead), frugal: true), lit("b")], on: "abc", matched(1, 2, "b")),
	RegexCase("<!digit>*a", [star(rule(.digit, .negatedLookahead)), lit("a")], on: "abc", matched(0, 1, "a")),
	RegexCase("''*b", [star(lit("")), lit("b")], on: "abc", matched(1, 2, "b")),
	RegexCase("''+b", [plus(lit("")), lit("b")], on: "abc", matched(1, 2, "b")),
	// The first start that matches is the space: the whitespace is taken, then `b`.
	RegexCase("<ws>*b", [star(rule(.ws)), lit("b")], on: "a b", matched(1, 3, " b")),
	RegexCase("<ws>*", [star(rule(.ws))], on: "x", matched(0, 0, "")),
	RegexCase("<?alpha>*b", [star(rule(.alpha, .lookahead)), lit("b")], on: "xyz", .noMatch),
]

struct RuleCharacterCase: Sendable, CustomTestStringConvertible {
	let rule: RegexRuleCode
	let character: String
	let matches: Bool

	init(_ rule: RegexRuleCode, _ character: String, _ matches: Bool) {
		self.rule = rule
		self.character = character
		self.matches = matches
	}

	var testDescription: String { "<\(rule.name)> on \(character.debugDescription)" }
}

private let ruleCharacterCases: [RuleCharacterCase] = [
	// A letter is any letter of any script, and the underscore.
	RuleCharacterCase(.alpha, "a", true),
	RuleCharacterCase(.alpha, "\u{E9}", true),
	RuleCharacterCase(.alpha, "\u{DF}", true),
	RuleCharacterCase(.alpha, "\u{416}", true),
	RuleCharacterCase(.alpha, "\u{4E2D}", true),
	RuleCharacterCase(.alpha, "_", true),
	RuleCharacterCase(.alpha, "1", false),
	RuleCharacterCase(.alpha, "-", false),
	RuleCharacterCase(.alnum, "_", true),
	RuleCharacterCase(.alnum, "1", true),
	RuleCharacterCase(.alnum, "\u{E9}", true),
	RuleCharacterCase(.alnum, "-", false),
	RuleCharacterCase(.digit, "7", true),
	RuleCharacterCase(.digit, "\u{663}", true),
	RuleCharacterCase(.digit, "a", false),
	RuleCharacterCase(.punct, "!", true),
	RuleCharacterCase(.punct, "_", true),
	RuleCharacterCase(.punct, "\u{AB}", true),
	RuleCharacterCase(.punct, "$", false),
	RuleCharacterCase(.punct, "+", false),
	RuleCharacterCase(.punct, "\u{20AC}", false),
	RuleCharacterCase(.upper, "A", true),
	RuleCharacterCase(.upper, "\u{C9}", true),
	RuleCharacterCase(.upper, "\u{1C5}", false),
	RuleCharacterCase(.upper, "a", false),
	RuleCharacterCase(.lower, "a", true),
	RuleCharacterCase(.lower, "\u{E9}", true),
	RuleCharacterCase(.lower, "A", false),
	RuleCharacterCase(.xdigit, "a", true),
	RuleCharacterCase(.xdigit, "F", true),
	RuleCharacterCase(.xdigit, "0", true),
	RuleCharacterCase(.xdigit, "g", false),
	RuleCharacterCase(.xdigit, "\u{FF21}", false),
	RuleCharacterCase(.graph, "a", true),
	RuleCharacterCase(.graph, " ", false),
	// A graphic character is a letter, a decimal digit or punctuation; the
	// ASCII symbols are none of them.
	RuleCharacterCase(.graph, "$", false),
	RuleCharacterCase(.graph, "+", false),
	RuleCharacterCase(.graph, "<", false),
	RuleCharacterCase(.graph, "=", false),
	RuleCharacterCase(.graph, ">", false),
	RuleCharacterCase(.graph, "^", false),
	RuleCharacterCase(.graph, "`", false),
	RuleCharacterCase(.graph, "|", false),
	RuleCharacterCase(.graph, "~", false),
	RuleCharacterCase(.graph, "!", true),
	RuleCharacterCase(.graph, "\u{E9}", true),
	RuleCharacterCase(.graph, "\u{663}", true),
	RuleCharacterCase(.graph, "\u{B2}", false),
	RuleCharacterCase(.graph, "\u{1F600}", false),
	RuleCharacterCase(.graph, "\u{301}", false),
	// Everything but a control character takes room.
	RuleCharacterCase(.print, "a", true),
	RuleCharacterCase(.print, " ", true),
	RuleCharacterCase(.print, "$", true),
	RuleCharacterCase(.print, "\u{2028}", true),
	RuleCharacterCase(.print, "\u{200B}", true),
	RuleCharacterCase(.print, "\u{378}", true),
	RuleCharacterCase(.print, "\t", false),
	RuleCharacterCase(.print, "\u{85}", false),
	RuleCharacterCase(.cntrl, "\u{7}", true),
	RuleCharacterCase(.cntrl, "a", false),
	RuleCharacterCase(.space, "\n", true),
	RuleCharacterCase(.space, "a", false),
	RuleCharacterCase(.blank, " ", true),
	RuleCharacterCase(.blank, "\n", false),
]

@Suite("Regex engine")
struct RegexEngineTests {
	// MARK: The tables

	@Test(arguments: HeapMode.allCases, backtrackingCases)
	func backtrackingAndFrugalRepetition(mode: HeapMode, testCase: RegexCase) throws {
		try expect(testCase, mode)
	}

	@Test(arguments: HeapMode.allCases, boundaryCases)
	func boundaries(mode: HeapMode, testCase: RegexCase) throws {
		try expect(testCase, mode)
	}

	@Test(arguments: HeapMode.allCases, graphemeCases)
	func graphemes(mode: HeapMode, testCase: RegexCase) throws {
		try expect(testCase, mode)
	}

	@Test(arguments: HeapMode.allCases, classCases)
	func classes(mode: HeapMode, testCase: RegexCase) throws {
		try expect(testCase, mode)
	}

	@Test(arguments: HeapMode.allCases, ruleCases)
	func builtInRules(mode: HeapMode, testCase: RegexCase) throws {
		try expect(testCase, mode)
	}

	@Test(arguments: HeapMode.allCases, emptyRepetitionCases)
	func repetitionOverSomethingThatMatchesNothingEnds(mode: HeapMode, testCase: RegexCase) throws {
		try expect(testCase, mode)
	}

	@Test(arguments: HeapMode.allCases, ruleCharacterCases)
	func aRuleKnowsItsCharacters(mode: HeapMode, testCase: RuleCharacterCase) throws {
		var runtime = try makeVMRuntime(mode)
		let regex = try assembleRegex(&runtime, source: "<\(testCase.rule.name)>", [rule(testCase.rule)])
		let run = try runRegex(&runtime, regex, testCase.character)
		let expected: RegexRun = testCase.matches
			? .matched(from: 0, to: 1, text: testCase.character)
			: .noMatch
		#expect(run == expected)
	}

	// MARK: Where the match starts

	@Test(arguments: HeapMode.allCases)
	func withoutTheScanFlagTheMatchStartsAtTheGivenPosition(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let regex = try assembleRegex(&runtime, source: "b", [lit("b")])
		let anchored = try runRegex(&runtime, regex, "ab", position: 0, scan: false)
		let atTheB = try runRegex(&runtime, regex, "ab", position: 1, scan: false)
		let scanning = try runRegex(&runtime, regex, "ab", position: 0, scan: true)
		let scanningLater = try runRegex(&runtime, regex, "abab", position: 2, scan: true)
		#expect(anchored == .noMatch)
		#expect(atTheB == .matched(from: 1, to: 2, text: "b"))
		#expect(scanning == .matched(from: 1, to: 2, text: "b"))
		#expect(scanningLater == .matched(from: 3, to: 4, text: "b"))
	}

	@Test(arguments: HeapMode.allCases)
	func aRegexThatCanOnlyMatchAtTheStartNeedsNoScanning(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let regex = try assembleRegex(
			&runtime, source: "^ab", [.anchor(.startOfString), lit("ab")], scansFromStart: false)
		let first = try runRegex(&runtime, regex, "abc")
		let second = try runRegex(&runtime, regex, "cab")
		#expect(first == .matched(from: 0, to: 2, text: "ab"))
		#expect(second == .noMatch)
	}

	@Test(arguments: HeapMode.allCases)
	func theEmptyTextIsMatchedByTheEmptyRegex(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let empty = try assembleRegex(&runtime, source: "a*", [star(lit("a"))])
		let letter = try assembleRegex(&runtime, source: "a", [lit("a")])
		let ofEmpty = try runRegex(&runtime, empty, "")
		let letterOnEmpty = try runRegex(&runtime, letter, "")
		#expect(ofEmpty == .matched(from: 0, to: 0, text: ""))
		#expect(letterOnEmpty == .noMatch)
	}

	@Test(arguments: HeapMode.allCases, [-1, 3, 100])
	func aPositionOutsideTheTextIsRefused(mode: HeapMode, position: Int) throws {
		var runtime = try makeVMRuntime(mode)
		let regex = try assembleRegex(&runtime, source: "a", [lit("a")])
		let run = try runRegex(&runtime, regex, "ab", position: position)
		guard case .failed(let reason) = run else {
			Issue.record("expected a failure, got \(run)")
			return
		}
		#expect(reason.hasPrefix("X::AdHoc: A regex has to be called with a match target"))
	}

	@Test func theEndOfTheTextIsAValidPosition() throws {
		var runtime = try makeVMRuntime(.plain)
		let regex = try assembleRegex(&runtime, source: "a*", [star(lit("a"))])
		let run = try runRegex(&runtime, regex, "ab", position: 2)
		#expect(run == .matched(from: 2, to: 2, text: ""))
	}

	@Test func aRegexCalledWithoutAMatchTargetRefuses() throws {
		var runtime = try makeVMRuntime(.plain)
		let regex = try assembleRegex(&runtime, source: "a", [lit("a")])
		let text = rootedString(&runtime, "a")
		let withString = runCode(&runtime, regex, [text, .int(0), .int(1)])
		let withInt = runCode(&runtime, regex, [.int(1), .int(0), .int(1)])
		let made = try runtime.makeMatchTarget(for: text)
		let target = keepValue(&runtime, made)
		let withBadPosition = runCode(&runtime, regex, [target, .num(0.5), .int(1)])
		let withBadFlags = runCode(&runtime, regex, [target, .int(0), .num(1)])
		#expect(withString.failure?.code == .invalidOperand)
		#expect(withInt.failure?.code == .invalidOperand)
		#expect(withBadPosition.failure?.code == .invalidOperand)
		#expect(withBadFlags.failure?.code == .invalidOperand)
	}

	// MARK: The backtracking stack

	@Test(arguments: HeapMode.allCases)
	func theStackIsGivenBackWhenAMatchEnds(mode: HeapMode) throws {
		// The stack holds 32 entries. A match of `a+` on four letters needs
		// about ten; four hundred matches in a row fit only if each one
		// gives its entries back, one that fails and one that succeeds alike.
		var runtime = try makeVMRuntime(mode, backtrackEntries: 32)
		let regex = try assembleRegex(&runtime, source: "a+", [plus(lit("a"))])
		let failing = try assembleRegex(&runtime, source: "a+b", [plus(lit("a")), lit("b")])
		var outcomes: [RegexRun] = []
		for _ in 0..<200 {
			outcomes.append(try runRegex(&runtime, regex, "aaaa"))
			outcomes.append(try runRegex(&runtime, failing, "aaaa"))
		}
		let succeeded = outcomes.filter { $0 == .matched(from: 0, to: 4, text: "aaaa") }.count
		let failed = outcomes.filter { $0 == .noMatch }.count
		#expect(succeeded == 200)
		#expect(failed == 200)
	}

	@Test(arguments: HeapMode.allCases)
	func aMatchThatNeedsMoreEntriesThanTheTaskHasIsAnErrorNotACrash(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode, backtrackEntries: 64)
		let regex = try assembleRegex(&runtime, source: "a+", [plus(lit("a"))])
		let text = String(repeating: "a", count: 1000)
		let overflow = try runRegexValue(&runtime, regex, text)
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		// The next match runs as if nothing had happened.
		let after = try runRegex(&runtime, regex, "aaa")
		let fault = try #require(overflow.failure)
		#expect(fault.code == .stackExhausted)
		#expect(fault.typeName == "RakuKit::InternalError")
		#expect(fault.message.hasPrefix("The regex needs more than"))
		#expect(depth == 0)
		#expect(top == 0)
		#expect(after == .matched(from: 0, to: 3, text: "aaa"))
	}

	@Test(arguments: HeapMode.allCases)
	func errorsOverAndOverDoNotUseUpTheStack(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode, backtrackEntries: 64)
		let regex = try assembleRegex(&runtime, source: "a+", [plus(lit("a"))])
		let text = String(repeating: "a", count: 500)
		var faults = 0
		for _ in 0..<20 {
			let outcome = try runRegexValue(&runtime, regex, text)
			if outcome.failure?.code == .stackExhausted {
				faults += 1
			}
		}
		let after = try runRegex(&runtime, regex, "aaaa")
		#expect(faults == 20)
		#expect(after == .matched(from: 0, to: 4, text: "aaaa"))
	}

	@Test(arguments: HeapMode.allCases)
	func theErrorOfACallThroughAcceptsLeavesTheStackFree(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode, backtrackEntries: 64)
		let regex = try assembleRegex(&runtime, source: "a+", [plus(lit("a"))])
		let long = rootedString(&runtime, String(repeating: "a", count: 500))
		let short = rootedString(&runtime, "aaa")
		var faults = 0
		for _ in 0..<10 {
			do {
				_ = try invokeMethod(&runtime, "ACCEPTS", on: regex, [long])
			} catch {
				faults += 1
				_ = runtime.takeFault()
			}
		}
		let after = try invokeMethod(&runtime, "ACCEPTS", on: regex, [short])
		let isMatch = runtime.isMatch(after)
		let pending = runtime.takeFault()
		#expect(faults == 10)
		#expect(isMatch)
		#expect(pending == nil)
	}

	@Test(arguments: HeapMode.allCases)
	func aLongTextNeedsNoNativeStack(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode, backtrackEntries: 1 << 16)
		let regex = try assembleRegex(&runtime, source: "a+", [plus(lit("a"))])
		let count = 20_000
		let run = try runRegex(&runtime, regex, String(repeating: "a", count: count))
		#expect(run == .matched(from: 0, to: count, text: String(repeating: "a", count: count)))
	}

	@Test(arguments: HeapMode.allCases)
	func aLongTextThatFailsAfterAllTheBacktracking(mode: HeapMode) throws {
		// Quadratic: every start position takes all the letters left and gives
		// them back one by one. The size is chosen to stay well under a second.
		var runtime = try makeVMRuntime(mode, backtrackEntries: 1 << 12)
		let regex = try assembleRegex(&runtime, source: "a+b", [plus(lit("a")), lit("b")])
		let run = try runRegex(&runtime, regex, String(repeating: "a", count: 1200))
		#expect(run == .noMatch)
	}

	@Test func theLongRunsCountTowardsSafepoints() throws {
		var runtime = try makeVMRuntime(.plain, safepointInterval: 64, backtrackEntries: 1 << 12)
		let regex = try assembleRegex(&runtime, source: "a+b", [plus(lit("a")), lit("b")])
		let before = runtime.vmStatistics.safepoints
		let run = try runRegex(&runtime, regex, String(repeating: "a", count: 300))
		let after = runtime.vmStatistics.safepoints
		#expect(run == .noMatch)
		#expect(after > before)
	}

	@Test func matchesInARowShareOneSafepointCounter() throws {
		// Each match is short: three failed starts before the one that fits.
		// The counter is carried from one match to the next, so a hundred
		// of them pass safepoints although none alone would.
		var runtime = try makeVMRuntime(.plain, safepointInterval: 64)
		let regex = try assembleRegex(&runtime, source: "a", [lit("a")])
		let before = runtime.vmStatistics.safepoints
		var last = RegexRun.noMatch
		for _ in 0..<100 {
			last = try runRegex(&runtime, regex, "xxxa")
		}
		let after = runtime.vmStatistics.safepoints
		#expect(last == .matched(from: 3, to: 4, text: "a"))
		#expect(after > before)
	}

	// MARK: Captures

	@Test(arguments: HeapMode.allCases)
	func theCaptureOfARuleIsAMatchOfItsOwn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let regex = try assembleRegex(&runtime, source: "/ <alpha> /", [rule(.alpha, .capture)])
		let outcome = try runRegexValue(&runtime, regex, "1a")
		let match = try #require(outcome.returned)
		let gist = try invokeMethod(&runtime, "gist", on: match)
		let str = try invokeMethod(&runtime, "Str", on: match)
		#expect(textOf(&runtime, gist) == "｢a｣\n alpha => ｢a｣")
		#expect(textOf(&runtime, str) == "a")
	}

	@Test(arguments: HeapMode.allCases)
	func aRepeatedCaptureAppearsOncePerTurn(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let regex = try assembleRegex(&runtime, source: "/ <alpha>+ /", [plus(rule(.alpha, .capture))])
		let outcome = try runRegexValue(&runtime, regex, "xaby")
		let match = try #require(outcome.returned)
		let gist = try invokeMethod(&runtime, "gist", on: match)
		let expected = "｢xaby｣\n alpha => ｢x｣\n alpha => ｢a｣\n alpha => ｢b｣\n alpha => ｢y｣"
		#expect(textOf(&runtime, gist) == expected)
	}

	@Test(arguments: HeapMode.allCases)
	func aCaptureThatWasBackedOutOfIsNotInTheResult(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		// <alpha>+ takes all three letters and gives the last one back for `c`.
		let regex = try assembleRegex(
			&runtime, source: "/ <alpha>+c /", [plus(rule(.alpha, .capture)), lit("c")])
		let outcome = try runRegexValue(&runtime, regex, "abc")
		let match = try #require(outcome.returned)
		let gist = try invokeMethod(&runtime, "gist", on: match)
		#expect(textOf(&runtime, gist) == "｢abc｣\n alpha => ｢a｣\n alpha => ｢b｣")
	}

	@Test(arguments: HeapMode.allCases)
	func aRuleThatCapturesNothingLeavesNoLine(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let regex = try assembleRegex(&runtime, source: "/ <.alpha> /", [rule(.alpha, .nonCapturing)])
		let outcome = try runRegexValue(&runtime, regex, "a")
		let match = try #require(outcome.returned)
		let gist = try invokeMethod(&runtime, "gist", on: match)
		#expect(textOf(&runtime, gist) == "｢a｣")
	}

	@Test(arguments: HeapMode.allCases)
	func theIdentifierRuleCapturesTheWholeWord(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let regex = try assembleRegex(&runtime, source: "/ <ident> /", [rule(.ident, .capture)])
		let outcome = try runRegexValue(&runtime, regex, "a1_b c")
		let match = try #require(outcome.returned)
		let gist = try invokeMethod(&runtime, "gist", on: match)
		#expect(textOf(&runtime, gist) == "｢a1_b｣\n ident => ｢a1_b｣")
	}

	// MARK: Roots

	@Test(arguments: HeapMode.allCases)
	func theResultSurvivesCollectionsAfterTheMatch(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let regex = try assembleRegex(&runtime, source: "/ <alpha>+ /", [plus(rule(.alpha, .capture))])
		let outcome = try runRegexValue(&runtime, regex, "abc")
		let match = try #require(outcome.returned)
		runtime.heap.collect()
		runtime.heap.collect()
		let gist = try invokeMethod(&runtime, "gist", on: match)
		let orig = try invokeMethod(&runtime, "orig", on: match)
		#expect(textOf(&runtime, gist) == "｢abc｣\n alpha => ｢a｣\n alpha => ｢b｣\n alpha => ｢c｣")
		#expect(textOf(&runtime, orig) == "abc")
	}

	// MARK: Helpers

	private func expect(_ testCase: RegexCase, _ mode: HeapMode, sourceLocation: SourceLocation = #_sourceLocation) throws {
		var runtime = try makeVMRuntime(mode)
		let regex = try assembleRegex(&runtime, source: testCase.source, testCase.nodes)
		let run = try runRegex(&runtime, regex, testCase.text)
		#expect(run == testCase.expected, "\(testCase.testDescription)", sourceLocation: sourceLocation)
	}
}
