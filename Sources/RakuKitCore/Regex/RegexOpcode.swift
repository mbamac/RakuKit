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
	/// the match succeeded: makes the result
	case rxPass
	/// jumps by `bc` without leaving the regex loop
	case rxJump
}

extension RegexOpcode {
	/// How the instruction uses its operands.
	public var shape: RegexOperandShape {
		switch self {
		case .rxAdvance, .rxClass, .rxAnchor, .rxFail, .rxLoopCheck, .rxPass:
			return .plain
		case .rxLiteral, .rxBuiltinRule:
			return .constant
		case .rxEnter, .rxScan, .rxSplit, .rxJump:
			return .jump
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
