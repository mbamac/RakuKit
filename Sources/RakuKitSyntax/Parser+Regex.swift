// Regex literals.
//
// A regex has a grammar of its own: word characters stand for themselves,
// whitespace means nothing, and every other character is syntax or an error.
// The parser reads it with the same cursor as the rest of the program, so a
// regex can hold quoted strings now and code later.

extension Parser {
	/// The character classes written as a backslash and a lowercase letter;
	/// the uppercase letter is the complement of the class.
	static let regexBackslashClasses: [Unicode.Scalar: RegexBuiltinClass] = [
		"d": .digit, "w": .word, "s": .space, "h": .horizontalSpace, "v": .verticalSpace, "n": .newline,
	]

	/// The single characters written as a backslash and a letter or digit.
	static let regexBackslashCharacters: [Unicode.Scalar: String] = [
		"t": "\t", "r": "\r", "f": "\u{0C}", "e": "\u{1B}", "0": "\u{00}",
	]

	/// Backslash sequences of other regex dialects, with what to write instead.
	static let regexObsoleteBackslashes: [Unicode.Scalar: ObsoleteSequence] = [
		"b": ObsoleteSequence(
			old: "\\b",
			replacement: "<|w> for word boundary (or « and » for left/right boundaries). If you meant the backspace character, quote it (\"\\b\") or use it as inside a character class (<[\\b]>)"),
		"B": ObsoleteSequence(
			old: "\\B",
			replacement: "<!|w> for negated word boundary. If you meant a negated backspace character, use it in a negated character class (<-[\\b]>)"),
		"K": ObsoleteSequence(
			old: "\\K",
			replacement: "<( for discarding text before the capture marker or )> for discarding text after"),
		"A": ObsoleteSequence(old: "\\A as beginning-of-string matcher", replacement: "^"),
		"z": ObsoleteSequence(old: "\\z as end-of-string matcher", replacement: "$"),
		"Z": ObsoleteSequence(old: "\\Z as end-of-string matcher", replacement: "\\n?$"),
		"Q": ObsoleteSequence(old: "\\Q as quotemeta", replacement: "quotes or literal variable match"),
	]

	/// A construct of another regex dialect and what to write instead.
	struct ObsoleteSequence: Sendable {
		var old: String
		var replacement: String
	}

	/// Parses a regex between slashes; the cursor is on the opening slash.
	mutating func parseRegexLiteral() throws -> TermResult {
		let start = lexer.position
		lexer.advance()
		let scope = environment.enterScope(.regex)
		let pattern = try parseRegexPattern(terminator: "/")
		lexer.advance()
		environment.leaveScope()
		let range = SourceRange(start, lexer.position)
		let literal = RegexLiteral(pattern: pattern, scope: scope, range: range)
		return TermResult(expression: Expr(kind: .regex(literal), range: range))
	}

	/// Parses a pattern up to its terminator, which is left for the caller.
	mutating func parseRegexPattern(terminator: Unicode.Scalar) throws -> RegexNode {
		let start = lexer.position
		var atoms: [RegexNode] = []
		while true {
			skipRegexWhitespace()
			if lexer.isAtEnd {
				throw makeError(.regexUnterminated, at: lexer.position)
			}
			let next = lexer.peek()
			if next == terminator {
				break
			}
			if next == "|" || next == "&" {
				throw notYetImplemented("Alternation and conjunction in regexes", at: lexer.position)
			}
			try parseRegexAtom(into: &atoms)
			if let last = atoms.popLast() {
				atoms.append(try parseRegexQuantifier(on: last))
			}
		}
		if atoms.isEmpty {
			throw makeError(.regexNull, at: lexer.position)
		}
		let merged = Parser.mergingRegexLiterals(atoms)
		if merged.count == 1 {
			return merged[0]
		}
		return RegexNode(kind: .sequence(merged), range: SourceRange(start, lexer.position))
	}

	/// Skips what means nothing in a regex: whitespace and comments to the end of the line.
	mutating func skipRegexWhitespace() {
		while !lexer.isAtEnd {
			let scalar = lexer.peek()
			if CharacterClass.isWhitespace(scalar) {
				lexer.advance()
			} else if scalar == "#" {
				while !lexer.isAtEnd && !CharacterClass.isVerticalWhitespace(lexer.peek()) {
					lexer.advance()
				}
			} else {
				break
			}
		}
	}

	/// Joins literals that stand next to each other into one. A literal with
	/// a quantifier is a node of another kind and stays apart.
	static func mergingRegexLiterals(_ atoms: [RegexNode]) -> [RegexNode] {
		var result: [RegexNode] = []
		for atom in atoms {
			if case .literal(let text) = atom.kind, let last = result.last, case .literal(let earlier) = last.kind {
				result[result.count - 1] = RegexNode(kind: .literal(earlier + text), range: last.range.union(atom.range))
			} else {
				result.append(atom)
			}
		}
		return result
	}

	// MARK: Atoms

	/// Parses what stands at the cursor and appends it to `atoms`: one node,
	/// or one literal per character of a run of word characters, so that a
	/// quantifier after the run applies to its last character only.
	mutating func parseRegexAtom(into atoms: inout [RegexNode]) throws {
		let start = lexer.position
		let next = lexer.peek()
		if CharacterClass.isWord(next) {
			parseRegexWordRun(into: &atoms)
			return
		}

		switch next {
		case "^":
			let isLine = lexer.peek(1) == "^"
			lexer.advance(isLine ? 2 : 1)
			atoms.append(regexNode(.anchor(isLine ? .startOfLine : .startOfString), from: start))
		case "$":
			let after = lexer.peek(1)
			if after == "$" {
				lexer.advance(2)
				atoms.append(regexNode(.anchor(.endOfLine), from: start))
			} else if CharacterClass.isWord(after) || after == "<" {
				throw notYetImplemented("Variables and named captures in regexes", at: start)
			} else {
				lexer.advance()
				atoms.append(regexNode(.anchor(.endOfString), from: start))
			}
		case ".":
			lexer.advance()
			atoms.append(regexNode(.builtinClass(.any, negated: false), from: start))
		case "\\":
			atoms.append(try parseRegexBackslash())
		case "'":
			let term = try parseSingleQuoted()
			guard case .string(let text) = term.expression.kind else {
				throw notYetImplemented("Strings of this form in regexes", at: start)
			}
			atoms.append(regexNode(.literal(text), from: start))
		case "\"":
			let term = try parseDoubleQuoted()
			guard case .string(let text) = term.expression.kind else {
				throw notYetImplemented("Interpolating strings in regexes", at: start)
			}
			atoms.append(regexNode(.literal(text), from: start))
		case "<":
			atoms.append(try parseRegexAssertion())
		case "*", "+", "?":
			lexer.advance(lexer.peek(1) == "*" && next == "*" ? 2 : 1)
			throw makeError(.regexSolitaryQuantifier, at: lexer.position)
		case "%":
			lexer.advance(lexer.peek(1) == "%" ? 2 : 1)
			throw makeError(.adHoc(payload: "Missing quantifier on the left argument of %"), at: lexer.position)
		case "(":
			throw notYetImplemented("Captures in regexes", at: start)
		case "[":
			throw notYetImplemented("Groups in regexes", at: start)
		case "{":
			throw notYetImplemented("Code blocks in regexes", at: start)
		case ":":
			throw notYetImplemented("Modifiers and backtracking control in regexes", at: start)
		case "~":
			throw notYetImplemented("Goals in regexes", at: start)
		case "«", "»":
			throw notYetImplemented("Word boundaries in regexes", at: start)
		case "‘", "‚", "“", "„", "｢":
			throw notYetImplemented("Strings in typographic quotes", at: start)
		case ")", "]", "}", ">":
			if next == ">" && lexer.peek(1) == ">" {
				throw notYetImplemented("Word boundaries in regexes", at: start)
			}
			// A closing bracket that nothing opened ends the pattern early.
			throw makeError(.adHoc(payload: "Unable to parse regex; couldn't find final '/'"), at: start)
		case "@":
			if CharacterClass.isIdentifierStart(lexer.peek(1)) || lexer.peek(1) == "<" {
				throw notYetImplemented("Variables and named captures in regexes", at: start)
			}
			throw makeError(.regexUnrecognizedMetachar(metachar: String(next)), at: start)
		default:
			throw makeError(.regexUnrecognizedMetachar(metachar: String(next)), at: start)
		}
	}

	/// A node that ends at the cursor.
	func regexNode(_ kind: RegexNodeKind, from start: Int) -> RegexNode {
		return RegexNode(kind: kind, range: SourceRange(start, lexer.position))
	}

	/// Reads a run of word characters as literals, one per character as a
	/// reader sees it: a letter and the marks combined with it are one.
	mutating func parseRegexWordRun(into atoms: inout [RegexNode]) {
		let start = lexer.position
		var end = start
		while CharacterClass.isWord(lexer.scalar(at: end)) {
			end += 1
		}
		var offset = start
		for character in lexer.source.text(in: start..<end) {
			let length = character.unicodeScalars.count
			atoms.append(RegexNode(kind: .literal(String(character)), range: SourceRange(offset, offset + length)))
			offset += length
		}
		lexer.position = end

		// A single space between two word characters looks like part of the
		// text to match, and it is not.
		let isSpaced = lexer.scalar(at: end) == " " && CharacterClass.isWord(lexer.scalar(at: end + 1))
		if isSpaced && !CharacterClass.isOne(lexer.scalar(at: end + 2), of: "*+?%") {
			let worry = makeError(.regexInsignificantWhitespace, at: end)
			worries.append(worry)
		}
	}

	/// Parses a backslash sequence; the cursor is on the backslash.
	mutating func parseRegexBackslash() throws -> RegexNode {
		let start = lexer.position
		if start + 1 >= lexer.source.count {
			throw makeError(.regexUnterminated, at: start + 1)
		}
		let letter = lexer.peek(1)
		// Only the ASCII letters have a meaning here, so the case is folded by hand.
		let isUppercase = letter.value >= 0x41 && letter.value <= 0x5A
		let lowercase = isUppercase ? Unicode.Scalar(UInt8(letter.value + 0x20)) : letter

		if let builtin = Parser.regexBackslashClasses[lowercase] {
			lexer.advance(2)
			return regexNode(.builtinClass(builtin, negated: letter != lowercase), from: start)
		}
		if let text = Parser.regexBackslashCharacters[letter] {
			lexer.advance(2)
			return regexNode(.literal(text), from: start)
		}
		if let obsolete = Parser.regexObsoleteBackslashes[letter] {
			throw makeError(
				.obsolete(old: obsolete.old, replacement: obsolete.replacement, when: "in Raku"), at: start + 2)
		}
		if letter == "x" || letter == "o" || letter == "c" {
			// The same forms as in a string.
			let text = try lexer.scanBackslashSequence()
			return regexNode(.literal(text), from: start)
		}
		if CharacterClass.isOne(letter, of: "TRFEXOC") {
			throw notYetImplemented("Negated character escapes in regexes", at: start)
		}
		if CharacterClass.isWhitespace(letter) {
			throw makeError(.regexUnspace(char: String(letter)), at: start + 2)
		}
		if CharacterClass.isWord(letter) {
			throw makeError(.unrecognizedBackslash(sequence: String(letter), suggestion: nil), at: start + 1)
		}
		// Any other character stands for itself.
		lexer.advance(2)
		return regexNode(.literal(String(letter)), from: start)
	}

	// MARK: Quantifiers

	/// Reads the quantifier after an atom, if one follows.
	/// - Returns: The atom with its quantifier, or the atom as it is.
	mutating func parseRegexQuantifier(on atom: RegexNode) throws -> RegexNode {
		let afterAtom = lexer.position
		skipRegexWhitespace()
		var minimum = 0
		var maximum: Int? = nil
		switch lexer.peek() {
		case "*":
			if lexer.peek(1) == "*" {
				throw notYetImplemented("The quantifier ** in regexes", at: lexer.position)
			}
		case "+":
			minimum = 1
		case "?":
			maximum = 1
		case "%":
			lexer.advance(lexer.peek(1) == "%" ? 2 : 1)
			throw makeError(.adHoc(payload: "Missing quantifier on the left argument of %"), at: lexer.position)
		default:
			lexer.position = afterAtom
			return atom
		}
		lexer.advance()

		var mode = RegexQuantifierMode.greedy
		switch lexer.peek() {
		case "?":
			mode = .frugal
			lexer.advance()
		case "!":
			lexer.advance()
		case ":":
			throw notYetImplemented("Quantifiers that do not backtrack", at: lexer.position)
		default:
			break
		}
		let end = lexer.position

		skipRegexWhitespace()
		if lexer.peek() == "%" {
			throw notYetImplemented("Separators of quantifiers in regexes", at: lexer.position)
		}
		lexer.position = end

		let quantifier = RegexQuantifier(atom: atom, minimum: minimum, maximum: maximum, mode: mode)
		return RegexNode(kind: .quantified(quantifier), range: SourceRange(atom.range.lowerBound, end))
	}

	// MARK: Assertions

	/// Parses what stands in angle brackets; the cursor is on the opening bracket.
	///
	/// A name calls the regex of that name and captures what it matches; a
	/// dot in front of the name drops the capture, a question or exclamation
	/// mark only asks whether it would match.
	mutating func parseRegexAssertion() throws -> RegexNode {
		let start = lexer.position
		var index = start + 1
		var lead = lexer.scalar(at: index)
		var prefixBinding: RegexSubruleBinding? = nil

		if lead == "." {
			prefixBinding = .nonCapturing
		} else if lead == "?" || lead == "!" {
			prefixBinding = .lookahead(negated: lead == "!")
		}
		if prefixBinding != nil {
			index += 1
			lead = lexer.scalar(at: index)
		}

		guard let end = lexer.identifierEnd(from: index) else {
			if CharacterClass.isWhitespace(lead) {
				throw notYetImplemented("Quoted word lists in regexes", at: start)
			}
			let feature: String
			switch lead {
			case "[", "+", "-", ":":
				feature = "Character classes in regexes"
			case "{":
				feature = "Code in regexes"
			case "$", "@", "%", "&":
				feature = "Variables and named captures in regexes"
			case "<", "|":
				feature = "Word boundaries in regexes"
			case "(":
				feature = "Capture markers in regexes"
			case ">":
				feature = "Assertions without a name in regexes"
			case "~":
				feature = "Recursion into the enclosing regex"
			default:
				throw makeError(.regexUnrecognizedMetachar(metachar: "<"), at: start)
			}
			throw notYetImplemented(feature, at: start)
		}

		let name = lexer.source.text(in: index..<end)
		let after = lexer.scalar(at: end)
		if after != ">" {
			let line = lexer.source.line(at: start)
			let feature: String
			switch after {
			case "=":
				feature = "Aliases of captures in regexes"
			case ":", "(":
				feature = "Arguments of subrules in regexes"
			default:
				if CharacterClass.isWhitespace(after) {
					feature = "Subrules that take a regex in regexes"
				} else {
					throw makeError(
						.failGoal(dba: "metachar:sym<assert>", goal: "'>'", lineReal: line), at: end)
				}
			}
			throw notYetImplemented(feature, at: start)
		}
		lexer.position = end + 1

		let subrule = RegexSubrule(name: name, binding: prefixBinding ?? .capture(as: name))
		return regexNode(.subrule(subrule), from: start)
	}
}
