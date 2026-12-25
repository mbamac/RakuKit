// The numbers the regex compiler and the regex loop agree on: the layout of
// a regex frame, the flags of a call, and the operands that name a class, a
// boundary or a built-in rule.

/// The registers of a regex frame.
///
/// Every frame of regex code has the same registers in the same places, so
/// no regex instruction has to name one. The first three are the arguments
/// of the call. Code compiled into a regex that needs registers of its own
/// takes them from ``count`` on.
public enum RegexFrame {
	/// The match target: the text, as ``Runtime/makeMatchTarget(for:)`` made it.
	public static var target: Int { 0 }
	/// The position in graphemes: the start of the match when the code is
	/// called, the current position while it runs.
	public static var position: Int { 1 }
	/// The flags of the call, an `Int`: see ``RegexCallFlags``.
	public static var flags: Int { 2 }
	/// Where the match being tried starts.
	public static var from: Int { 3 }
	/// The number of the first free entry of the backtracking stack.
	public static var top: Int { 4 }
	/// The number of the first backtracking entry of this frame.
	public static var base: Int { 5 }
	/// The address of the first instruction of the code, as a number;
	/// absent until the prologue has run.
	public static var codeBase: Int { 6 }
	/// The list of captures while the result is being made.
	public static var captures: Int { 7 }
	/// The result: the code returns this register.
	public static var result: Int { 8 }
	/// The results of the subrules called so far, a list; absent until the
	/// first one.
	public static var subMatches: Int { 9 }
	/// For a regex that is a method: the match in progress it was called
	/// on, which its own calls of methods are made on in turn. Absent in
	/// any other regex.
	public static var cursor: Int { 10 }
	/// The number of registers a regex frame has at least.
	public static var count: Int { 11 }
	/// The number of arguments a regex is called with. Only the first one
	/// has to be passed: a call that goes back into a match that stopped
	/// with ways to match left passes the saved registers alone.
	public static var parameterCount: Int { 3 }
	/// The number of arguments a regex that is a method is called with:
	/// the match in progress.
	public static var methodParameterCount: Int { 1 }
}

/// The flags a regex is called with, combined by addition.
public enum RegexCallFlags {
	/// When the regex does not match at the position it was called with, it
	/// is tried at every later position in turn.
	public static var scan: Int64 { 1 }
	/// The caller can come back for the next way to match: a match that
	/// has ways to match left keeps its choice points on the backtracking
	/// stack and hands the registers of its frame over with the result,
	/// instead of giving both up.
	public static var resumable: Int64 { 2 }
	/// Not a flag of the call: set by the frame itself once it has
	/// recorded a capture on the backtracking stack. A frame that never
	/// has makes its match without looking through its entries, however
	/// many choice points it has left there.
	public static var capturing: Int64 { 4 }
}

/// The bits of the second number of `rxCursor`, combined by addition.
public enum RegexCursorFlags {
	/// The method that is called can stop with ways to match left: the
	/// match can come back to the call.
	public static var resumable: Int { 1 }
	/// A frame that has no match in progress of its own, that of a regex
	/// which is no method, makes a new one for the call: a `Match` on the
	/// text of the frame at the current position. Without the bit such a
	/// frame cannot make the call.
	public static var makesOwn: Int { 2 }
}

/// The classes of characters the instructions know by number.
public enum RegexClassCode: UInt8, CaseIterable, Sendable {
	/// Any character.
	case any
	/// A decimal digit.
	case digit
	/// A letter, a decimal digit or an underscore.
	case word
	/// Whitespace.
	case space
	/// Whitespace that stays on the line.
	case horizontalSpace
	/// Whitespace that ends a line.
	case verticalSpace
	/// A line end, whichever way it is written.
	case newline
	/// A letter or an underscore.
	case alpha
	/// An uppercase letter.
	case upper
	/// A lowercase letter.
	case lower
	/// A punctuation character.
	case punctuation
	/// A control character.
	case control
	/// A hexadecimal digit.
	case hexDigit
	/// A letter, a decimal digit or a punctuation character. Symbols such
	/// as `$` and `+` are none of these.
	case graph
	/// Any character but a control character.
	case print
}

/// The boundaries the instructions know by number.
public enum RegexAnchorCode: UInt8, CaseIterable, Sendable {
	/// The start of the text.
	case startOfString
	/// The end of the text.
	case endOfString
	/// The start of the text, or the place after a line end that is not the end of the text.
	case startOfLine
	/// The end of the text, or the place in front of a line end.
	case endOfLine
	/// Between a character that is not of a word and one that is.
	case leftWordBoundary
	/// Between a character of a word and one that is not.
	case rightWordBoundary
	/// Either of the two.
	case wordBoundary
	/// Neither of the two.
	case notWordBoundary
}

/// What `rxCapture` records, in the low byte of its operand `a`.
public enum RegexCaptureEvent: Int, CaseIterable, Sendable {
	/// The start of a capture that holds the captures made inside it.
	case groupOpen
	/// The end of such a capture.
	case groupClose
	/// The start of a capture that holds none.
	case aliasOpen
	/// The end of such a capture.
	case aliasClose
	/// The text of the match starts here.
	case matchFrom
	/// The text of the match ends here.
	case matchTo

	/// Bit of operand `a` that says the capture is a list of matches.
	public static var listFlag: Int { 0x100 }
}

/// The built-in rules the instructions know by number.
public enum RegexRuleCode: UInt8, CaseIterable, Sendable {
	/// `alpha`: a letter or an underscore.
	case alpha
	/// `digit`: a decimal digit.
	case digit
	/// `alnum`: a letter, a decimal digit or an underscore.
	case alnum
	/// `upper`: an uppercase letter.
	case upper
	/// `lower`: a lowercase letter.
	case lower
	/// `space`: one whitespace character.
	case space
	/// `blank`: one whitespace character that stays on the line.
	case blank
	/// `xdigit`: a hexadecimal digit.
	case xdigit
	/// `punct`: a punctuation character.
	case punct
	/// `cntrl`: a control character.
	case cntrl
	/// `graph`: a letter, a decimal digit or a punctuation character.
	case graph
	/// `print`: any character but a control character.
	case print
	/// `ident`: a letter or an underscore and the word characters after it.
	case ident
	/// `ws`: the whitespace at the position, possibly none; never between two word characters.
	case ws
	/// `wb`: a word boundary; takes no character.
	case wb
	/// `ww`: between two word characters; takes no character.
	case ww
	/// `same`: between two equal characters; takes no character.
	case same

	/// The rule a name in angle brackets stands for, or nil when no built-in rule has that name.
	public init?(name: String) {
		for rule in RegexRuleCode.allCases where String(describing: rule) == name {
			self = rule
			return
		}
		return nil
	}

	/// The name of the rule as a regex spells it.
	public var name: String {
		String(describing: self)
	}

	// The class of the one character a rule matches. The rules that match
	// more or less than one character never ask.
	@inline(__always)
	var characterClass: RegexClassCode {
		switch self {
		case .alpha: return .alpha
		case .digit: return .digit
		case .alnum: return .word
		case .upper: return .upper
		case .lower: return .lower
		case .space: return .space
		case .blank: return .horizontalSpace
		case .xdigit: return .hexDigit
		case .punct: return .punctuation
		case .cntrl: return .control
		case .graph: return .graph
		case .print: return .print
		case .ident, .ws, .wb, .ww, .same: return .any
		}
	}

	/// True for a rule that can match without taking a character.
	public var canMatchEmpty: Bool {
		self == .ws || self == .wb || self == .ww || self == .same
	}

	/// The class of the one character the rule matches; nil for a rule
	/// that matches more or less than one character.
	public var singleCharacterClass: RegexClassCode? {
		switch self {
		case .ident, .ws, .wb, .ww, .same: return nil
		default: return characterClass
		}
	}
}

/// What a built-in rule leaves behind. The number is stored above the low
/// byte of operand `a`: ``operand(_:_:)`` builds the operand.
public enum RegexBindingCode: Int, CaseIterable, Sendable {
	/// The text is taken and recorded as a capture.
	case capture
	/// The text is taken.
	case nonCapturing
	/// Nothing is taken; the rule has to match.
	case lookahead
	/// Nothing is taken; the rule must not match.
	case negatedLookahead

	/// Operand `a` of `rxBuiltinRule` for a rule and a binding.
	///
	/// - Parameter isList: True when the capture is one of several under
	///   its name and the name holds a list.
	public static func operand(_ rule: RegexRuleCode, _ binding: RegexBindingCode, isList: Bool = false) -> Int {
		Int(rule.rawValue) | (binding.rawValue << 8) | (isList ? listFlag : 0)
	}

	/// Bit of the operand that says the capture is a list of matches.
	public static var listFlag: Int { 0x8000 }
}
