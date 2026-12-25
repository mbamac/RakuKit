// The regex instructions.
//
// A regex instruction is an instruction word like any other, with the opcode
// `Opcode.regex` in bits 0 ... 7 and its own number, a `RegexOpcode`, in
// bits 8 ... 15. Operands a, b and c are where they always are. No operand
// names a register: the frame of a regex has a fixed layout
// (`RegexFrame`).
//
// Adding an instruction is a case here, its shape below and its case in the
// regex loop (`RegexExecute.swift`). Nothing outside this directory has to
// change: the assembler and the disassembler work from `shape`, and the main
// loop hands over every word with the opcode `regex` without looking further.

/// The operations of the regex engine.
///
/// The raw values are consecutive from 0 in declaration order; the regex
/// loop relies on that to turn the byte into a case without a lookup.
///
/// "Fails" below means: the match goes back to the last choice point and
/// continues there. The first choice point of a frame leads to the code
/// that returns the failure of the whole regex.
public enum RegexOpcode: UInt8, CaseIterable, Sendable {
	/// the prologue of a regex and the first word of its code: sets up the
	/// frame for a match at the position it was called with; when nothing
	/// matches, the code continues at `bc`. With `a` 1 the code is a method:
	/// its one argument is a match in progress, which gives the text and
	/// the position. Called with the saved registers of a match that
	/// stopped with ways to match left, it goes on with the next of them
	case rxEnter
	/// when the call asked for it, leaves a choice point at `bc`, where the
	/// match is tried again from the next start position
	case rxScan
	/// moves the start of the match one character on; fails at the end of
	/// the text
	case rxAdvance
	/// matches the text of `constant[bc]` at the current position
	case rxLiteral
	/// matches one character of the class `a` (``RegexClassCode``), or, when
	/// `b` is 1, one that is not of it
	case rxClass
	/// matches at the boundary `a` (``RegexAnchorCode``) without taking a
	/// character
	case rxAnchor
	/// leaves a choice point that resumes at `bc`, and goes on
	case rxSplit
	/// fails
	case rxFail
	/// fails when the position is the one the last choice point was left at:
	/// a turn of a repetition that matched nothing
	case rxLoopCheck
	/// matches the built-in rule in the low byte of `a` (``RegexRuleCode``)
	/// the way the bits above it say (``RegexBindingCode``); a capture is
	/// recorded under the name `constant[bc]`
	case rxBuiltinRule
	/// the match succeeded: makes the result; `constant[a]`, when `a` is
	/// not 0, lists the captures of the regex that are lists. When the
	/// caller asked for it and the match has ways to match left, the
	/// registers of the frame are saved with the result and the choice
	/// points stay, so that the caller can come back for the next way
	case rxPass
	/// jumps by `bc` without leaving the regex loop
	case rxJump
	/// matches the text of `constant[bc]` with case ignored when bit 0 of
	/// `a` is set and marks ignored when bit 1 is
	case rxLiteralFold
	/// matches one character of the class described by `constant[bc]`
	/// (``RegexClassProgram``); bit 0 of `a` ignores case
	case rxCharClass
	/// records a capture event of kind `a` (``RegexCaptureEvent``) at the
	/// position; `constant[bc]` is the name or number, bit 8 of `a` says
	/// the capture is a list
	case rxCapture
	/// gives the capture opened last the table `constant[bc]` of the keys
	/// of its list captures
	case rxCaptureTable
	/// leaves the mark numbered `bc` with the position
	case rxMark
	/// drops the choice points left since the mark `bc`; bit 0 of `a`
	/// drops the mark too
	case rxCommit
	/// drops everything left since the mark `bc`, the mark included; bit 0
	/// of `a` goes back to the position of the mark, bit 1 also drops the
	/// entry under the mark and fails
	case rxRelease
	/// goes back to the position of the mark `bc`
	case rxRestorePosition
	/// fails unless the position is the one of the mark `bc`
	case rxCheckPosition
	/// moves one character back; fails at the start of the text
	case rxStepBack
	/// starts the repetition numbered `bc`
	case rxLoopInit
	/// decides whether the repetition numbered by the low 15 bits of `a`
	/// takes another turn, from the bounds in the next word (`rxBounds`):
	/// at the upper bound it jumps to `bc`; from the lower bound on it
	/// leaves a choice point there and goes on, or, when bit 15 of `a` is
	/// set, leaves the choice point here and jumps
	case rxLoopTest
	/// counts a turn of the repetition `a`, bounds in the next word; jumps
	/// to `bc` when the upper bound is reached, or when the turn took no
	/// text and the lower bound is reached
	case rxLoopNext
	/// the bounds of a repetition: at least `a`, at most `b` turns, where
	/// 65535 stands for no limit; read by the instruction in front of it
	case rxBounds
	/// starts the choice among the `b` branches of the alternation `a`
	case rxAltBegin
	/// notes that the start of branch `b` of the alternation `a` matches
	/// up to the position, and fails, so that every way to match it is tried
	case rxAltRecord
	/// leaves a choice point for every branch of the alternation `a` whose
	/// start matched, the longest on top, and fails into it; the `b` words
	/// that follow (`rxAltBranch`) say where the branches are
	case rxAltDispatch
	/// where a branch of an alternation starts: `bc`; read by `rxAltDispatch`
	case rxAltBranch
	/// matches the text the capture named by `constant[bc]` matched last,
	/// among the captures of the capture being matched; nothing when there
	/// is none
	case rxBackref
	/// takes the result of a call of another regex from the register in
	/// the low 12 bits of `a`: `Nil` fails; a match moves the position to
	/// its end and, when bit 14 of `a` is set, is recorded as a capture
	/// under the name `constant[bc]`, as a list when bit 15 is set. With
	/// bit 13 set, a result that came with ways to match left keeps them:
	/// a choice point is left at the place the next word (`rxAltBranch`)
	/// names, where `rxResume` goes on with the call
	case rxSubResult
	/// stores the match as far as it has come in the container in register
	/// `a`, for code inside the regex that looks at `$/`; `constant[b]`,
	/// when `b` is not 0, lists the captures of the regex that are lists
	case rxSetMatch
	/// the bounds of a repetition, taken from the `Int` in register `a`:
	/// exactly that many turns; read by the instruction in front of it
	case rxBoundsFrom
	/// fails unless the position is `bc`; when `a` is 1, fails when it is
	case rxAt
	/// goes back into the call whose ways to match lie on top of the
	/// stack: puts the regex that was called into register `a` and its
	/// saved registers into the register after it, for a call with that
	/// one argument
	case rxResume
	/// finds, for the branches of the alternation begun last, how much
	/// text the start of each matches, in one pass over the text: the
	/// description of the starts is `constant[bc]`
	case rxLtm
	/// gets the match in progress ready for a call of a method on it: its
	/// position becomes the current one, and it lands in register `a`.
	/// `b` holds the bits of ``RegexCursorFlags``: whether the match can
	/// come back to the method, and whether a frame without a match in
	/// progress makes one for the call
	case rxCursor
	/// jumps to the place the next word (`rxAltBranch`) names unless the
	/// grammar of the match in progress has a method of the name
	/// `constant[bc]`, a symbol: the built-in rule of that name is meant
	case rxOverride
	/// gets the call of an action ready: the object with the actions
	/// lands in register `a` and the result in the register after it.
	/// Without actions, or when they have no method of the name
	/// `constant[bc]`, a symbol, jumps to the place the next word names
	case rxAction
	/// starts the choice among the candidates of the `proto` regex named
	/// `constant[bc]`, a symbol: a choice point at the place the next
	/// word names for every candidate whose start matches, the longest
	/// on top, and a failure into it
	case rxProto
	/// puts the candidate the choice point just taken stands for into
	/// register `a`, and the match in progress into the register after it
	case rxProtoNext
	/// the match succeeded with the match in register `a` as its result;
	/// what `rxPass` says about ways to match left holds here too. With
	/// `b` 1 the candidates of a `proto` regex that were not tried yet
	/// are given up first
	case rxPassResult
}

/// The parts of operand `a` of `rxSubResult`.
public enum RegexSubResult {
	/// The bits that hold the register.
	public static var registerMask: Int { 0x0FFF }
	/// Set when the result is recorded as a capture.
	public static var captureFlag: Int { 0x4000 }
	/// Set when the capture is a list of matches.
	public static var listFlag: Int { 0x8000 }
	/// Set when the match can come back to the call for its next way to
	/// match: the word after the instruction (`rxAltBranch`) then names
	/// the place where the call is gone back into.
	public static var resumeFlag: Int { 0x2000 }
}

extension RegexOpcode {
	/// How the instruction uses its operands.
	public var shape: RegexOperandShape {
		switch self {
		case .rxAdvance, .rxClass, .rxAnchor, .rxFail, .rxLoopCheck, .rxPass, .rxStepBack, .rxBounds, .rxAltBegin,
			.rxAltRecord, .rxAltDispatch, .rxSetMatch, .rxBoundsFrom, .rxResume, .rxCursor, .rxProtoNext, .rxPassResult:
			return .plain
		case .rxLiteral, .rxBuiltinRule, .rxLiteralFold, .rxCharClass, .rxCapture, .rxCaptureTable, .rxBackref,
			.rxSubResult, .rxLtm, .rxOverride, .rxAction, .rxProto:
			return .constant
		case .rxEnter, .rxScan, .rxSplit, .rxJump, .rxLoopTest, .rxLoopNext, .rxAltBranch:
			return .jump
		case .rxMark, .rxCommit, .rxRelease, .rxRestorePosition, .rxCheckPosition, .rxLoopInit, .rxAt:
			return .immediate
		}
	}

	/// The name of the instruction in disassembled code.
	public var mnemonic: String {
		String(describing: self)
	}

	// The regex instruction a word with the opcode `regex` stands for. The
	// assembler only writes numbers of existing cases, which is what makes
	// the bit cast sound.
	@inline(__always)
	static func decode(_ word: UInt64) -> RegexOpcode {
		unsafeBitCast(Instruction.regexOpcode(word), to: RegexOpcode.self)
	}

	// Stops the process when the in-memory form of a regex opcode is not
	// its raw value. Run once per runtime.
	static func verifyLayout() {
		precondition(MemoryLayout<RegexOpcode>.size == 1, "a regex opcode has to fit in one byte")
		for opcode in RegexOpcode.allCases {
			precondition(unsafeBitCast(opcode, to: UInt8.self) == opcode.rawValue, "regex opcode \(opcode) is not stored as its raw value")
		}
	}
}
