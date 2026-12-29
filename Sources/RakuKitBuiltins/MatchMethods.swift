// The methods of `Match` that read its captures (`.list`, `.hash`, `.chars`,
// `.elems`), `.subst` and `.match`.

import RakuKitCore

enum MatchMethods {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("list", to: .match, matchList)
		runtime.addMethod("hash", to: .match, matchHash)
		runtime.addMethod("chars", to: .match, matchChars)
		runtime.addMethod("elems", to: .match, matchElems)
		runtime.addMethod("subst", to: .cool, coolSubst)
		runtime.addMethod("match", to: .cool, coolMatch)
		runtime.addMethod("raku", to: .match, matchRaku)
	}

	// MARK: Text form

	// `.raku` of a match: the call that makes it, with its captures and
	// what `make` stored when there are any. The keys of the named
	// captures are sorted. The name is `Match` also for a match of a
	// grammar.
	static func matchRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let match = runtime.heap.decont(arguments[0])
		guard runtime.isMatch(match) else {
			return runtime.heap.makeStr(runtime.typeName(of: match))
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let original = runtime.heap.keep(try runtime.callMethod(runtime.symbols.intern("orig"), on: match))
		let range = runtime.matchRange(of: match)
		let originalText = try ObjectForms.rakuText(&runtime, original, itemized: false)
		var text = "Match.new(:orig(\(originalText))"
		text += ", :from(\(range.from)), :pos(\(range.to))"

		let positional = runtime.matchPositionalCaptures(of: match)
		if positional.isObject && runtime.heap.listCount(positional.ref) > 0 {
			var parts: [String] = []
			var index = 0
			while index < runtime.heap.listCount(positional.ref) {
				let capture = runtime.listValue(positional.ref, index)
				// A group that took no part shows as `Mu`.
				if Support.isNil(runtime, capture) {
					parts.append("Mu")
				} else {
					parts.append(try ObjectForms.rakuText(&runtime, capture, itemized: false))
				}
				index += 1
			}
			text += ", :list((" + parts.joined(separator: ", ") + (parts.count == 1 ? ",))" : "))")
		}

		let named = runtime.matchNamedCaptures(of: match)
		if named.isObject && runtime.heap.listCount(named.ref) > 0 {
			var pairs: [(name: String, text: String)] = []
			var index = 0
			while index + 1 < runtime.heap.listCount(named.ref) {
				let name = runtime.heap.string(of: runtime.listValue(named.ref, index))
				let capture = runtime.listValue(named.ref, index + 1)
				let value = try ObjectForms.rakuText(&runtime, capture, itemized: false)
				pairs.append((name, value))
				index += 2
			}
			pairs.sort { $0.name < $1.name }
			let entries = pairs.map { pair in
				isPlainKey(pair.name) ? ":\(pair.name)(\(pair.text))" : "\(StringMethods.quoted(pair.name)) => \(pair.text)"
			}
			text += ", :hash(Map.new((" + entries.joined(separator: ",") + ")))"
		}

		let made = runtime.heap.keep(runtime.heap.decont(try runtime.callMethod(runtime.symbols.intern("made"), on: match)))
		if !Support.isNil(runtime, made) {
			let madeText = try ObjectForms.rakuText(&runtime, made, itemized: false)
			text += ", :made(\(madeText))"
		}
		return runtime.heap.makeStr(text + ")")
	}

	// Whether a key can be written in the colon form of a pair.
	static func isPlainKey(_ name: String) -> Bool {
		guard let first = name.first, first.isLetter || first == "_" else {
			return false
		}
		return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
	}

	// MARK: Matching

	/// Tells whether a value is a regex.
	static func isRegex(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		value.isObject && !runtime.heap.header(of: value.ref).isTypeObject && runtime.heap.typeID(of: value) == .regex
	}

	/// The matches of a regex in a text, from the left: the first one, or
	/// with `global` every one that does not overlap the one before. An
	/// empty match is followed by the next character, so the search does
	/// not stay in place.
	///
	/// - Parameters:
	///   - regex: A regex, in rooted memory.
	///   - limit: The most matches to look for.
	/// - Returns: The matches, kept in the scope of the caller.
	static func regexMatches(_ runtime: inout Runtime, _ text: String, _ regex: Value, global: Bool, limit: Int = Int.max) throws(Raise) -> [Value] {
		let string = runtime.heap.keep(runtime.heap.makeStr(text))
		let target = runtime.heap.keep(try runtime.makeMatchTarget(for: string))
		let total = runtime.heap.graphemeCount(ofMatchTarget: target.ref)
		var matches: [Value] = []
		var position = 0
		while position <= total && matches.count < limit {
			let found = try runtime.matchRegex(regex, against: target, from: position, scanning: true)
			guard runtime.isMatch(found) else {
				break
			}
			let match = runtime.heap.keep(found)
			matches.append(match)
			if !global {
				break
			}
			let range = runtime.matchRange(of: match)
			position = range.to > range.from ? range.to : range.to + 1
		}
		return matches
	}

	// `.match(REGEX)` and `.match(REGEX, :g)`: the first match of the regex
	// in the text, or `Nil`; with `:g` (`:global`), the list of the matches
	// that do not overlap. The `$/` of the caller gets the result. A pattern
	// that is no regex is matched as the text it is. The other adverbs are
	// not yet implemented.
	static func coolMatch(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "match takes 1 argument, but got \(arguments.count - 1)")
		}
		let isGlobal = try runtime.namedFlag("g", "global", of: arguments)
		var passed = 0
		while passed < runtime.namedArgumentCount(of: arguments) {
			let adverb = runtime.namedArgumentName(at: passed, of: arguments)
			if pendingAdverbs.contains(adverb) {
				throw runtime.raise(.notYetImplemented, "The adverb :\(adverb) of match is not yet implemented.")
			}
			passed += 1
		}
		var pattern = runtime.heap.decont(arguments[1])
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		if !isRegex(runtime, pattern) {
			// Any other pattern is a text, matched as it is: a regex of the
			// text quoted.
			let text = try runtime.stringify(pattern)
			var quoted = "'"
			for scalar in text.unicodeScalars {
				if scalar == "\\" || scalar == "'" {
					quoted.unicodeScalars.append("\\")
				}
				quoted.unicodeScalars.append(scalar)
			}
			quoted += "'"
			pattern = runtime.heap.keep(try runtime.compileRegex(source: runtime.heap.makeStr(quoted)))
		}
		let text = try runtime.stringify(arguments[0])
		let matches = try regexMatches(&runtime, text, pattern, global: isGlobal)
		let result = isGlobal ? runtime.heap.keep(runtime.makeList(matches)) : (matches.first ?? runtime.nilValue)
		runtime.setCallerMatch(result)
		return result
	}

	// MARK: Captures

	// `.list`: the positional captures, one element per group; a group that
	// did not take part is `Nil`. A type object has none.
	static func matchList(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "list", &runtime)
		let invocant = arguments[0]
		guard runtime.isMatch(invocant) else {
			return runtime.makeEmptyList(type: .list)
		}
		let positional = runtime.matchPositionalCaptures(of: invocant)
		guard positional.isObject else {
			return runtime.makeEmptyList(type: .list)
		}
		return positional
	}

	// `.hash`: the named captures by name, a `Map` as for every capture.
	static func matchHash(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "hash", &runtime)
		let invocant = arguments[0]
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeHash(type: .map))
		guard runtime.isMatch(invocant) else {
			return result
		}
		let named = runtime.matchNamedCaptures(of: invocant)
		guard named.isObject else {
			return result
		}
		var index = 0
		while index + 1 < runtime.heap.listCount(named.ref) {
			let name = runtime.heap.string(of: runtime.heap.listSlot(named.ref, Int64(index)))
			runtime.hashBind(result.ref, key: name, runtime.heap.listSlot(named.ref, Int64(index + 1)))
			index += 2
		}
		return result
	}

	// `.chars`: the number of characters the match covers.
	static func matchChars(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "chars", &runtime)
		guard runtime.isMatch(arguments[0]) else {
			throw runtime.fail(.invalidOperand, "chars needs a match, not \(runtime.typeName(of: arguments[0]))")
		}
		let range = runtime.matchRange(of: arguments[0])
		return .int(Int64(max(range.to - range.from, 0)))
	}

	// `.elems`: the number of positional captures.
	static func matchElems(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "elems", &runtime)
		guard runtime.isMatch(arguments[0]) else {
			return .int(1)
		}
		let positional = runtime.matchPositionalCaptures(of: arguments[0])
		return .int(positional.isObject ? Int64(runtime.heap.listCount(positional.ref)) : 0)
	}

	// MARK: Substitution

	// `.subst(PATTERN, REPLACEMENT)` and `.subst(PATTERN, REPLACEMENT, :g)`.
	//
	// The pattern is a `Regex` or a string; the replacement is a string, or
	// code that gets the `Match` (when it takes a positional parameter) and
	// can read it as `$/` too. `:g` and `:global` replace every match. The
	// other adverbs of the method are refused rather than ignored, so that
	// a call does not quietly give a different result; a name that is no
	// adverb of the method is ignored, as by any method.
	static func coolSubst(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 3 else {
			throw runtime.fail(.wrongArgumentCount, "subst takes 2 arguments, but got \(arguments.count - 1)")
		}
		let isGlobal = try runtime.namedFlag("g", "global", of: arguments)
		var passed = 0
		while passed < runtime.namedArgumentCount(of: arguments) {
			let adverb = runtime.namedArgumentName(at: passed, of: arguments)
			if pendingAdverbs.contains(adverb) {
				throw runtime.raise(.notYetImplemented, "The adverb :\(adverb) of subst is not yet implemented.")
			}
			passed += 1
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let text = try runtime.stringify(arguments[0])
		let pattern = runtime.heap.decont(arguments[1])
		let replacement = runtime.heap.decont(arguments[2])
		let isCode = replacement.isObject && (runtime.heap.isInvocable(replacement) || runtime.heap.isDispatcher(replacement))

		if pattern.isObject && runtime.heap.typeID(of: pattern) == .regex {
			let result = try substRegex(&runtime, text, pattern, replacement, isCode: isCode, isGlobal: isGlobal)
			return try Support.makeText(&runtime, result, like: arguments[0])
		}
		if isCode {
			throw runtime.raise(.notYetImplemented, "subst with a string pattern and a closure as replacement is not yet implemented.")
		}
		let needle = try runtime.stringify(pattern)
		let with = try Support.operandText(&runtime, replacement)
		return try Support.makeText(&runtime, substString(text, needle, with, isGlobal: isGlobal), like: arguments[0])
	}

	// The adverbs of `.subst` that change its result and are not done yet.
	private static let pendingAdverbs: Set<String> = [
		"ii", "samecase", "ss", "samespace", "mm", "samemark",
		"c", "continue", "p", "pos", "nth", "x", "st", "nd", "rd", "th",
		"ov", "overlap", "ex", "exhaustive",
		"i", "ignorecase", "m", "ignoremark", "s", "sigspace", "r", "ratchet",
	]

	// A string pattern is searched for literally, character by character.
	private static func substString(_ text: String, _ needle: String, _ with: String, isGlobal: Bool) -> String {
		let hay = Array(text)
		let wanted = Array(needle)
		var result = ""
		var index = 0
		var replaced = false
		while index <= hay.count {
			let fits = (!replaced || isGlobal) && index + wanted.count <= hay.count
				&& hay[index..<(index + wanted.count)].elementsEqual(wanted)
			if fits {
				result += with
				replaced = true
				if wanted.isEmpty {
					if index < hay.count {
						result.append(hay[index])
					}
					index += 1
				} else {
					index += wanted.count
				}
			} else {
				if index < hay.count {
					result.append(hay[index])
				}
				index += 1
			}
		}
		return replaced ? result : text
	}

	// The text a match of a regex is replaced with: a string of a class
	// derived from `Str` gives what the class says its text is, any other
	// value what it is as an operand of a string operator.
	private static func replacementText(_ runtime: inout Runtime, _ replacement: Value) throws(Raise) -> String {
		let value = runtime.heap.decont(replacement)
		if runtime.heap.isStr(value) {
			return try Support.writtenText(&runtime, value)
		}
		return try Support.operandText(&runtime, value)
	}

	// Replaces the matches of a regex. The text is matched once as a match
	// target; every match is kept alive until the end, because the closure
	// of the replacement allocates.
	private static func substRegex(
		_ runtime: inout Runtime, _ text: String, _ regex: Value, _ replacement: Value, isCode: Bool, isGlobal: Bool
	) throws(Raise) -> String {
		let string = runtime.heap.keep(runtime.heap.makeStr(text))
		let target = runtime.heap.keep(try runtime.makeMatchTarget(for: string))
		let total = runtime.heap.graphemeCount(ofMatchTarget: target.ref)
		var fixedText = ""
		if !isCode {
			fixedText = try replacementText(&runtime, replacement)
		}
		var takesMatch = true
		if isCode && !runtime.heap.isDispatcher(replacement) {
			takesMatch = runtime.heap.parameterCount(of: runtime.heap.code(of: replacement.ref)) >= 1
		}

		var matches: [Value] = []
		var result = ""
		var copied = 0
		var position = 0
		while position <= total {
			let found = try runtime.matchRegex(regex, against: target, from: position, scanning: true)
			guard runtime.isMatch(found) else {
				break
			}
			let match = runtime.heap.keep(found)
			matches.append(match)
			let range = runtime.matchRange(of: match)
			result += runtime.heap.text(ofMatchTarget: target.ref, from: copied, to: range.from)
			runtime.setCallerMatch(match)
			if isCode {
				let value: Value
				if takesMatch {
					value = try runtime.call(replacement, [match])
				} else {
					value = try runtime.call(replacement)
				}
				result += try replacementText(&runtime, value)
			} else {
				result += fixedText
			}
			copied = range.to
			// An empty match is followed by the next character, so the
			// search does not stay in place.
			position = range.to > range.from ? range.to : range.to + 1
			if !isGlobal {
				break
			}
		}
		guard !matches.isEmpty else {
			runtime.setCallerMatch(runtime.nilValue)
			return text
		}
		result += runtime.heap.text(ofMatchTarget: target.ref, from: copied, to: total)
		if isGlobal {
			runtime.setCallerMatch(runtime.makeList(matches))
		}
		return result
	}
}
