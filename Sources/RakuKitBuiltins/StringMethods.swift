// `.split` with a string separator, `.words`, `.comb`, the searches
// `.contains`, `.starts-with` and `.ends-with`, and the `.raku` of a `Str`
// and of a type object.

import RakuKitCore

enum StringMethods {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("split", to: .cool, coolSplit)
		runtime.addMethod("words", to: .cool, coolWords)
		runtime.addMethod("raku", to: .str, strRaku)
		// The older name an object is asked under, looked up once: the
		// method runs for every object shown.
		let perl = runtime.symbols.intern("perl")
		runtime.addMethod("raku", to: .mu) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try objectRaku(&runtime, arguments, perl: perl)
		}
		runtime.addMethod("chars", to: .cool, coolChars)
		runtime.addMethod("substr", to: .cool, coolSubstr)
		runtime.addMethod("comb", to: .cool, coolComb)
		runtime.addMethod("contains", to: .cool, coolContains)
		runtime.addMethod("starts-with", to: .cool, coolStartsWith)
		runtime.addMethod("ends-with", to: .cool, coolEndsWith)
		runtime.addMethod("flip", to: .cool, coolFlip)
		Support.registerTextRoutine("flip", into: &runtime, coolFlip)
	}

	// `.flip` and `flip(TEXT)`: the characters of the text in reverse
	// order; a character with combining marks stays whole.
	static func coolFlip(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "flip", &runtime)
		let text = try runtime.stringify(arguments[0])
		return try Support.makeText(&runtime, String(text.reversed()), like: arguments[0])
	}

	// The adverbs of `.contains`, `.starts-with` and `.ends-with` that
	// change the result and are not done yet; refused rather than ignored.
	private static let pendingSearchAdverbs: Set<String> = ["i", "ignorecase", "m", "ignoremark"]

	private static func refusePendingAdverbs(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) {
		var passed = 0
		while passed < runtime.namedArgumentCount(of: arguments) {
			let adverb = runtime.namedArgumentName(at: passed, of: arguments)
			if pendingSearchAdverbs.contains(adverb) {
				throw runtime.raise(.notYetImplemented, "The adverb :\(adverb) of \(method) is not yet implemented.")
			}
			passed += 1
		}
	}

	// `.contains(NEEDLE)` and `.contains(NEEDLE, POSITION)`: whether the
	// text has the needle (its text, or a match of a regex) at or after
	// the position; a position outside the text has nothing.
	static func coolContains(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 || arguments.count == 3 else {
			throw runtime.fail(.wrongArgumentCount, "contains takes 1 or 2 arguments, but got \(arguments.count - 1)")
		}
		try refusePendingAdverbs(&runtime, arguments, "contains")
		var text = try runtime.stringify(arguments[0])
		if arguments.count == 3 {
			let start = try wholeNumber(&runtime, arguments[2])
			guard start >= 0 && start <= text.count else {
				return .bool(false)
			}
			text = String(text.dropFirst(start))
		}
		let needle = runtime.heap.decont(arguments[1])
		if MatchMethods.isRegex(runtime, needle) {
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			return .bool(!(try MatchMethods.regexMatches(&runtime, text, needle, global: false)).isEmpty)
		}
		let wanted = try runtime.stringify(needle)
		return .bool(wanted.isEmpty || !occurrences(of: wanted, in: text).isEmpty)
	}

	// `.starts-with(NEEDLE)`: whether the text begins with the text of the
	// needle.
	static func coolStartsWith(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "starts-with takes 1 argument, but got \(arguments.count - 1)")
		}
		try refusePendingAdverbs(&runtime, arguments, "starts-with")
		let text = Array(try runtime.stringify(arguments[0]))
		let wanted = Array(try runtime.stringify(arguments[1]))
		return .bool(text.starts(with: wanted))
	}

	// `.ends-with(NEEDLE)`: whether the text ends with the text of the
	// needle.
	static func coolEndsWith(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "ends-with takes 1 argument, but got \(arguments.count - 1)")
		}
		try refusePendingAdverbs(&runtime, arguments, "ends-with")
		let text = Array(try runtime.stringify(arguments[0]))
		let wanted = Array(try runtime.stringify(arguments[1]))
		return .bool(text.reversed().starts(with: wanted.reversed()))
	}

	// `.comb`, `.comb(NEEDLE, LIMIT)` and `.comb(SIZE, LIMIT)`: without
	// arguments a list of the characters (extended grapheme clusters) of
	// the text, one string each; with a string, its occurrences that do
	// not overlap, from the left (the empty string gives the characters);
	// with a number, pieces of that many characters, the last one shorter;
	// with a regex, the texts of its matches that do not overlap. At most
	// LIMIT pieces; `*` is no limit.
	static func coolComb(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count > 3 {
			throw runtime.fail(.wrongArgumentCount, "comb takes at most 2 arguments, but got \(arguments.count - 1)")
		}
		let text = try runtime.stringify(arguments[0])
		var limit = Int.max
		if arguments.count == 3 {
			let given = runtime.plainNum(runtime.heap.decont(arguments[2]))
			let unlimited = runtime.heap.typeID(of: given) == .whatever || (given.isNum && given.numValue == .infinity)
			if !unlimited {
				limit = max(0, try wholeNumber(&runtime, given))
			}
		}
		var pieces: [String] = []
		if arguments.count == 1 {
			pieces = text.map { String($0) }
		} else {
			let matcher = runtime.plainNum(runtime.heap.decont(arguments[1]))
			if runtime.heap.isStr(matcher) {
				pieces = occurrences(of: runtime.heap.string(of: matcher), in: text)
			} else if MatchMethods.isRegex(runtime, matcher) {
				let scope = runtime.heap.openScope()
				defer { runtime.heap.closeScope(scope) }
				for match in try MatchMethods.regexMatches(&runtime, text, matcher, global: true, limit: limit) {
					pieces.append(try runtime.stringify(match))
				}
			} else if matcher.isInt || matcher.isNum || runtime.heap.isBigInt(matcher) {
				let size = max(1, try wholeNumber(&runtime, matcher))
				let characters = Array(text)
				var start = 0
				while start < characters.count {
					pieces.append(String(characters[start ..< min(start + size, characters.count)]))
					start += size
				}
			} else {
				pieces = occurrences(of: try runtime.stringify(matcher), in: text)
			}
		}
		if pieces.count > limit {
			pieces.removeLast(pieces.count - limit)
		}
		// The answer is a `Seq`, as that of `.words` and its like.
		return runtime.makeSeq(of: try Support.makeTexts(&runtime, pieces, like: arguments[0]))
	}

	// The occurrences of a needle in a text that do not overlap, from the
	// left, character by character; the empty needle gives the characters.
	static func occurrences(of needle: String, in text: String) -> [String] {
		if needle.isEmpty {
			return text.map { String($0) }
		}
		let characters = Array(text)
		let wanted = Array(needle)
		var result: [String] = []
		var index = 0
		while index + wanted.count <= characters.count {
			if Array(characters[index ..< index + wanted.count]) == wanted {
				result.append(needle)
				index += wanted.count
			} else {
				index += 1
			}
		}
		return result
	}

	// MARK: Methods

	// `.chars`: the number of characters (extended grapheme clusters) of
	// the text.
	static func coolChars(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count != 1 {
			throw runtime.fail(.wrongArgumentCount, "chars takes no arguments, but got \(arguments.count - 1)")
		}
		return .int(Int64(try runtime.stringify(arguments[0]).count))
	}

	// `.substr`, `.substr(START)`, `.substr(START, LENGTH)` and
	// `.substr(RANGE)`: the characters from START, up to LENGTH of them;
	// without arguments the whole text. A start that is code is called
	// with the number of characters, a length that is code with the number
	// left after the start; `*` and `Inf` as the length take the rest. A
	// range gives the start and the last position. A start beyond the end,
	// a negative start and a negative length are out of range; a length
	// that runs past the end is cut.
	static func coolSubstr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count < 1 || arguments.count > 3 {
			throw runtime.fail(.wrongArgumentCount, "substr takes at most 2 arguments, but got \(arguments.count - 1)")
		}
		let text = Array(try runtime.stringify(arguments[0]))
		if arguments.count == 1 {
			return try Support.makeText(&runtime, String(text), like: arguments[0])
		}
		let from = runtime.heap.decont(arguments[1])
		var rangeLength: Int?
		let start: Int
		if arguments.count == 2 && runtime.isRange(from) {
			let flags = runtime.rangeFlags(from.ref)
			start = try wholeNumber(&runtime, runtime.rangeLowerEnd(from.ref)) + (flags.contains(.excludesMin) ? 1 : 0)
			let upper = runtime.rangeUpperEnd(from.ref)
			if !(upper.isNum && upper.numValue == .infinity) {
				let last = try wholeNumber(&runtime, upper) - (flags.contains(.excludesMax) ? 1 : 0)
				// A range that ends before it starts takes the rest.
				if last >= start {
					rangeLength = last - start + 1
				}
			}
		} else if Trees.isCallable(runtime, from) {
			start = try wholeNumber(&runtime, try runtime.call(from, [.int(Int64(text.count))], named: []))
		} else {
			start = try wholeNumber(&runtime, from)
		}
		if start < 0 || start > text.count {
			throw runtime.raise(.outOfRange, "Start argument to substr out of range. Is: \(start), should be in 0..\(text.count); \(start < -text.count ? "" : "use *-\(abs(start)) if you want to index relative to the end")")
		}
		var length = text.count - start
		if let rangeLength {
			length = min(rangeLength, length)
		}
		if arguments.count == 3 {
			let given = runtime.plainNum(runtime.heap.decont(arguments[2]))
			let unlimited = (given.isObject && runtime.heap.typeID(of: given) == .whatever) || (given.isNum && given.numValue == .infinity)
			if !unlimited {
				let wanted: Int
				if Trees.isCallable(runtime, given) {
					wanted = try wholeNumber(&runtime, try runtime.call(given, [.int(Int64(length))], named: []))
				} else {
					wanted = try wholeNumber(&runtime, given)
				}
				if wanted < 0 {
					throw runtime.raise(.outOfRange, "Number of characters argument to substr out of range. Is: \(wanted), should be in 0..^Inf; use *-\(abs(wanted)) if you want to index relative to the end")
				}
				length = min(wanted, length)
			}
		}
		return try Support.makeText(&runtime, String(text[start..<(start + length)]), like: arguments[0])
	}

	// An argument as a whole number, cut towards zero.
	static func wholeNumber(_ runtime: inout Runtime, _ argument: Value) throws(Raise) -> Int {
		// An `Int` object that fits 64 bits is one a role was mixed into.
		let number = runtime.heap.plainInt(try runtime.numify(runtime.heap.decont(argument)))
		if number.isInt {
			return Int(clamping: number.intValue)
		}
		if number.isNum, number.numValue.isFinite {
			let whole = number.numValue.rounded(.towardZero)
			return Int(clamping: Int64(exactly: whole) ?? (whole < 0 ? Int64.min : Int64.max))
		}
		throw runtime.raise(.numericCannotConvert, "Cannot convert \(try runtime.stringify(number)) to Int")
	}

	// `.split(SEPARATOR)`: the pieces of the text between the occurrences of
	// a non-empty string separator. Neighbouring separators and separators
	// at an end leave empty pieces, so joining the pieces with the
	// separator gives the text back.
	static func coolSplit(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count != 2 {
			throw runtime.fail(.wrongArgumentCount, "split takes 1 argument, but got \(arguments.count - 1)")
		}
		let separatorValue = runtime.heap.decont(arguments[1])
		guard runtime.heap.isStr(separatorValue) else {
			throw runtime.raise(.notYetImplemented, "Splitting on anything but a string is not yet implemented.")
		}
		let separator = Array(runtime.heap.string(of: separatorValue).unicodeScalars)
		if separator.isEmpty {
			throw runtime.raise(.notYetImplemented, "Splitting on an empty string is not yet implemented.")
		}
		let text = Array(try runtime.stringify(arguments[0]).unicodeScalars)
		var pieces: [String] = []
		var current = String.UnicodeScalarView()
		var index = 0
		while index < text.count {
			if matches(text, at: index, separator) {
				pieces.append(String(current))
				current = String.UnicodeScalarView()
				index += separator.count
			} else {
				current.append(text[index])
				index += 1
			}
		}
		pieces.append(String(current))
		return try Support.makeTexts(&runtime, pieces, like: arguments[0])
	}

	// `.words`: the pieces of the text between runs of white space; there
	// are none at the ends.
	static func coolWords(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count != 1 {
			throw runtime.fail(.wrongArgumentCount, "words takes no arguments, but got \(arguments.count - 1)")
		}
		let text = try runtime.stringify(arguments[0])
		var pieces: [String] = []
		var current = String.UnicodeScalarView()
		for scalar in text.unicodeScalars {
			if scalar.properties.isWhitespace {
				if !current.isEmpty {
					pieces.append(String(current))
					current = String.UnicodeScalarView()
				}
			} else {
				current.append(scalar)
			}
		}
		if !current.isEmpty {
			pieces.append(String(current))
		}
		return try Support.makeTexts(&runtime, pieces, like: arguments[0])
	}

	// `Str.raku`: the text between double quotes. A backslash, a quote and
	// the characters that start an interpolation are escaped, the common
	// control characters get their letter, and the other control characters
	// and a combining mark that would attach to the quote (or to another
	// escape) are written as `\x[HEX]`.
	static func strRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isStr(invocant) else {
			return runtime.heap.makeStr(runtime.typeName(of: invocant))
		}
		return runtime.heap.makeStr(quoted(runtime.heap.string(of: invocant)))
	}

	/// The `.raku` form of a text: the escaped text between double quotes.
	static func quoted(_ text: String) -> String {
		var result = "\""
		// True at the start of the text and after an escaped scalar: a
		// combining mark there has nothing to attach to.
		var bare = true
		for scalar in text.unicodeScalars {
			var escaped: String?
			switch scalar {
			case "\\", "\"", "$", "@", "%", "&", "{":
				escaped = "\\" + String(scalar)
			case "\n":
				escaped = "\\n"
			case "\t":
				escaped = "\\t"
			case "\r":
				escaped = "\\r"
			case "\0":
				escaped = "\\0"
			default:
				let category = scalar.properties.generalCategory
				let isMark = category == .nonspacingMark || category == .spacingMark || category == .enclosingMark
				if category == .control || (isMark && bare) {
					escaped = "\\x[" + String(scalar.value, radix: 16, uppercase: true) + "]"
				}
			}
			if let escaped {
				result += escaped
				bare = true
			} else {
				result.unicodeScalars.append(scalar)
				bare = false
			}
		}
		result += "\""
		return result
	}

	// `Mu.raku`: the full name of a type object, which is all a program can
	// use to name a type until the metamodel methods exist. Every defined
	// value without a `.raku` of its own has no such method yet.
	static func muRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let perl = runtime.symbols.intern("perl")
		return try objectRaku(&runtime, arguments, perl: perl)
	}

	// `muRaku` with the symbol of `perl` at hand.
	static func objectRaku(_ runtime: inout Runtime, _ arguments: Arguments, perl: Symbol) throws(Raise) -> Value {
		let invocant = arguments[0]
		if runtime.types.isClass(runtime.heap.typeID(of: runtime.heap.decont(invocant))) && !Support.isTypeObject(runtime, invocant) {
			if let answer = try Support.ownAnswer(&runtime, perl, of: invocant) {
				// A class that writes the method under its older name
				// means this one.
				return answer
			}
			return runtime.heap.makeStr(try ObjectForms.instanceForm(&runtime, invocant))
		}
		let type = runtime.heap.typeID(of: runtime.heap.decont(invocant))
		if (type == .mu || type == .any) && !Support.isTypeObject(runtime, invocant) {
			// `Mu.new` and `Any.new` have no attributes to show.
			return runtime.heap.makeStr("\(runtime.typeName(of: invocant)).new")
		}
		if type == .scalar && invocant.isObject && !Support.isTypeObject(runtime, invocant) {
			// What `.VAR` gave shows as what it holds, without the mark of
			// an item.
			let held = runtime.heap.field(invocant.ref, ScalarLayout.value)
			return runtime.heap.makeStr(try ObjectForms.rakuText(&runtime, held, itemized: false))
		}
		guard Support.isTypeObject(runtime, invocant) else {
			throw runtime.fail(.methodNotFound, "No such method 'raku' for invocant of type '\(runtime.typeName(of: invocant))'")
		}
		return runtime.heap.makeStr(runtime.typeName(of: invocant))
	}

	// MARK: Helpers

	// Whether `separator` occurs in `text` at `index`.
	private static func matches(_ text: [Unicode.Scalar], at index: Int, _ separator: [Unicode.Scalar]) -> Bool {
		if index + separator.count > text.count {
			return false
		}
		var offset = 0
		while offset < separator.count {
			if text[index + offset] != separator[offset] {
				return false
			}
			offset += 1
		}
		return true
	}
}
