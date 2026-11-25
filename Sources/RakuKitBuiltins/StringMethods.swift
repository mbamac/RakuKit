// `.split` with a string separator, `.words`, and the `.raku` of a `Str` and
// of a type object.

import RakuKitCore

enum StringMethods {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("split", to: .cool, coolSplit)
		runtime.addMethod("words", to: .cool, coolWords)
		runtime.addMethod("raku", to: .str, strRaku)
		runtime.addMethod("raku", to: .mu, muRaku)
		runtime.addMethod("chars", to: .cool, coolChars)
		runtime.addMethod("substr", to: .cool, coolSubstr)
		runtime.addMethod("comb", to: .cool, coolComb)
	}

	// `.comb` without arguments: a list of the characters (extended
	// grapheme clusters) of the text, one string each. The forms with a
	// matcher, a string or a count are not yet implemented.
	static func coolComb(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count != 1 {
			throw runtime.raise(.notYetImplemented, "comb with arguments is not yet implemented.")
		}
		let text = try runtime.stringify(arguments[0])
		return makeStrList(&runtime, text.map { String($0) })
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

	// `.substr(START)` and `.substr(START, LENGTH)`: the characters from
	// START, up to LENGTH of them. A start beyond the end, a negative start
	// and a negative length are out of range; a length that runs past the
	// end is cut.
	static func coolSubstr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count < 2 || arguments.count > 3 {
			throw runtime.fail(.wrongArgumentCount, "substr takes 1 or 2 arguments, but got \(arguments.count - 1)")
		}
		let text = Array(try runtime.stringify(arguments[0]))
		let start = try wholeNumber(&runtime, arguments[1])
		if start < 0 || start > text.count {
			throw runtime.raise(.outOfRange, "Start argument to substr out of range. Is: \(start), should be in 0..\(text.count); \(start < -text.count ? "" : "use *-\(abs(start)) if you want to index relative to the end")")
		}
		var length = text.count - start
		if arguments.count == 3 {
			let wanted = try wholeNumber(&runtime, arguments[2])
			if wanted < 0 {
				throw runtime.raise(.outOfRange, "Number of characters argument to substr out of range. Is: \(wanted), should be in 0..^Inf; use *-\(abs(wanted)) if you want to index relative to the end")
			}
			length = min(wanted, length)
		}
		return runtime.heap.makeStr(String(text[start..<(start + length)]))
	}

	// An argument as a whole number, cut towards zero.
	private static func wholeNumber(_ runtime: inout Runtime, _ argument: Value) throws(Raise) -> Int {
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
		return makeStrList(&runtime, pieces)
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
		return makeStrList(&runtime, pieces)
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
		let invocant = arguments[0]
		if runtime.types.isClass(runtime.heap.typeID(of: runtime.heap.decont(invocant))) && !Support.isTypeObject(runtime, invocant) {
			return runtime.heap.makeStr(try ObjectForms.instanceForm(&runtime, invocant))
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

	// A list of new strings. The list is rooted while it grows; the result
	// is not rooted.
	private static func makeStrList(_ runtime: inout Runtime, _ pieces: [String]) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: pieces.count))
		for piece in pieces {
			let text = runtime.heap.makeStr(piece)
			runtime.listPush(result, text)
		}
		return result
	}
}
