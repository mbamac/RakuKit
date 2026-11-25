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
	/// matches, the code continues at `bc`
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
	/// not 0, lists the captures of the regex that are lists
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
	/// under the name `constant[bc]`, as a list when bit 15 is set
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
	/// puts the number of times the call numbered `a` has been tried
	/// again, shifted into the place it has in the flags of a call, into
	/// register `b`
	case rxLoadRetry
}

/// The parts of operand `a` of `rxSubResult`.
public enum RegexSubResult {
	/// The bits that hold the register.
	public static var registerMask: Int { 0x0FFF }
	/// Set when the result is recorded as a capture.
	public static var captureFlag: Int { 0x4000 }
	/// Set when the capture is a list of matches.
	public static var listFlag: Int { 0x8000 }
	/// Set when the call can be tried again for its next way to match:
	/// the word after the instruction (`rxAltBranch`) then holds the number
	/// of the call in `a` and the place the call starts at.
	public static var retryFlag: Int { 0x2000 }
}

extension RegexOpcode {
	/// How the instruction uses its operands.
	public var shape: RegexOperandShape {
		switch self {
		case .rxAdvance, .rxClass, .rxAnchor, .rxFail, .rxLoopCheck, .rxPass, .rxStepBack, .rxBounds, .rxAltBegin,
			.rxAltRecord, .rxAltDispatch, .rxSetMatch, .rxBoundsFrom, .rxLoadRetry:
			return .plain
		case .rxLiteral, .rxBuiltinRule, .rxLiteralFold, .rxCharClass, .rxCapture, .rxCaptureTable, .rxBackref,
			.rxSubResult:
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
