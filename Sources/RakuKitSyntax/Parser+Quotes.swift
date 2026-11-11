// String literals.
//
// Quoting belongs to the parser, not the lexer: an interpolated part is an
// expression, and where it ends is only known by parsing it.

extension Parser {
	/// Parses a string in single quotes; the cursor is on the opening quote.
	///
	/// Only `\\` and `\'` are escape sequences; any other backslash stands for itself.
	mutating func parseSingleQuoted() throws -> TermResult {
		let start = lexer.position
		let line = lexer.source.line(at: start)
		lexer.advance()
		var text = String.UnicodeScalarView()
		while true {
			if lexer.isAtEnd {
				throw makeError(.failGoal(dba: "single quotes", goal: "\"'\"", lineReal: line), at: lexer.position)
			}
			let scalar = lexer.peek()
			if scalar == "'" {
				lexer.advance()
				break
			}
			if scalar == "\\" && (lexer.peek(1) == "\\" || lexer.peek(1) == "'") {
				text.append(lexer.peek(1))
				lexer.advance(2)
			} else {
				text.append(scalar)
				lexer.advance()
			}
		}
		let range = SourceRange(start, lexer.position)
		return TermResult(expression: Expr(kind: .string(String(text)), range: range))
	}

	/// Parses a string in double quotes; the cursor is on the opening quote.
	///
	/// Backslash sequences are replaced. A `$` followed by a name
	/// interpolates that variable; the other sigils and a subscript or method
	/// call after a variable interpolate only in forms that are not handled yet.
	mutating func parseDoubleQuoted() throws -> TermResult {
		let start = lexer.position
		let line = lexer.source.line(at: start)
		lexer.advance()
		var segments: [StringSegment] = []
		var text = String.UnicodeScalarView()
		var interpolates = false

		while true {
			if lexer.isAtEnd {
				throw makeError(.failGoal(dba: "double quotes", goal: "'\"'", lineReal: line), at: lexer.position)
			}
			let position = lexer.position
			let scalar = lexer.peek()
			if scalar == "\"" {
				lexer.advance()
				break
			}
			switch scalar {
			case "\\":
				let replacement = try lexer.scanBackslashSequence()
				text.append(contentsOf: replacement.unicodeScalars)
			case "{":
				throw notYetImplemented("Code blocks in strings", at: position)
			case "$":
				guard let variable = lexer.scanVariable() else {
					throw dollarError(at: position)
				}
				if continuesInterpolation(at: lexer.position) {
					throw notYetImplemented("Subscripts and method calls in strings", at: lexer.position)
				}
				let expression = try variableReference(variable)
				if !text.isEmpty {
					segments.append(.literal(String(text)))
					text = String.UnicodeScalarView()
				}
				segments.append(.expression(expression))
				interpolates = true
			case "@", "%", "&":
				// These sigils interpolate only together with a subscript or a call.
				var probe = lexer
				let named = probe.scanVariable() != nil
				if named && continuesInterpolation(at: probe.position) {
					throw notYetImplemented("Subscripts and method calls in strings", at: position)
				}
				text.append(scalar)
				lexer.advance()
			default:
				text.append(scalar)
				lexer.advance()
			}
		}

		let range = SourceRange(start, lexer.position)
		if !interpolates {
			return TermResult(expression: Expr(kind: .string(String(text)), range: range))
		}
		if !text.isEmpty {
			segments.append(.literal(String(text)))
		}
		return TermResult(expression: Expr(kind: .interpolated(segments), range: range))
	}

	/// Parses a list of words in angle brackets; the cursor is on the opening bracket.
	///
	/// Whitespace separates the words and nothing interpolates. Angle
	/// brackets inside the list nest and stay part of their word; a backslash
	/// keeps a bracket or another backslash from counting.
	mutating func parseWordList() throws -> TermResult {
		let start = lexer.position
		let line = lexer.source.line(at: start)
		if lexer.peek(1) == "<" {
			throw notYetImplemented("Quoted word lists that interpolate", at: start)
		}
		if lexer.peek(1) == ">" {
			throw makeError(
				.obsolete(
					old: "<>",
					replacement: "lines() to read input, ('') to represent a null string or () to represent an empty list",
					when: "in Raku"),
				at: start + 2)
		}
		lexer.advance()

		var words: [String] = []
		var word = String.UnicodeScalarView()
		var depth = 1
		while true {
			if lexer.isAtEnd {
				throw makeError(.failGoal(dba: "quote words", goal: "'>'", lineReal: line), at: lexer.position)
			}
			let scalar = lexer.peek()
			if scalar == "\\" && CharacterClass.isOne(lexer.peek(1), of: "\\<>") {
				word.append(lexer.peek(1))
				lexer.advance(2)
				continue
			}
			if scalar == ">" {
				depth -= 1
				if depth == 0 {
					lexer.advance()
					break
				}
			} else if scalar == "<" {
				depth += 1
			}
			if CharacterClass.isWhitespace(scalar) {
				if !word.isEmpty {
					words.append(String(word))
					word = String.UnicodeScalarView()
				}
			} else {
				word.append(scalar)
			}
			lexer.advance()
		}
		if !word.isEmpty {
			words.append(String(word))
		}
		let range = SourceRange(start, lexer.position)
		return TermResult(expression: Expr(kind: .wordList(WordList(words: words)), range: range))
	}

	/// The error for a `$` in a string that is not followed by a variable name.
	func dollarError(at position: Int) -> SyntaxError {
		let next = lexer.scalar(at: position + 1)
		// Forms of variables and contextualizers that are not names.
		if CharacterClass.isDigit(next) || CharacterClass.isOne(next, of: "({/!<*?.^:=~$@%&") {
			return notYetImplemented("Special variables and contextualizers in strings", at: position)
		}
		return makeError(.nonVariableDollar, at: position)
	}

	/// True when the text at `index`, directly after a variable in a string,
	/// makes the interpolation longer: a subscript, a call, or a chain of
	/// method names that ends in a call.
	func continuesInterpolation(at index: Int) -> Bool {
		var position = index
		let next = lexer.scalar(at: position)
		if CharacterClass.isOne(next, of: "[{<(") {
			return true
		}
		var sawMethod = false
		while lexer.scalar(at: position) == ".", let end = lexer.identifierEnd(from: position + 1) {
			position = end
			sawMethod = true
		}
		return sawMethod && lexer.scalar(at: position) == "("
	}
}
