// The `Regex` object and the start of a match.
//
// A regex a program holds is a closure of type `Regex` over regex code.
// The code is called with a match target, a start position and flags
// (`RegexFrame`, `RegexCallFlags`) and returns a `Match` or `Nil`. Its
// constant 0 is the text the regex was written as.

/// The built-in methods of `Regex`.
enum CoreRegexes {
	// `Regex.ACCEPTS`: matches the topic against the regex, anywhere in it.
	// The result, a `Match` or `Nil`, also becomes the `$/` of the caller.
	//
	// The regex runs in a loop nested in this function. That is one nested
	// loop per match started here, not per subrule: everything inside the
	// match is frames of the virtual machine.
	static func regexAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "ACCEPTS takes one argument, the value to match")
		}
		let regex = arguments[0]
		let topic = runtime.heap.decont(arguments[1])
		guard runtime.heap.isInvocable(regex) else {
			// The type object asks what every type object asks: is the
			// topic one of mine?
			let type = runtime.heap.typeID(of: topic)
			return .bool(type != .null && runtime.types.isSubtype(type, of: runtime.heap.typeID(of: regex)))
		}

		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var text = topic
		if !runtime.heap.isStr(text) {
			// Anything else is matched as the string it turns into.
			let converted = try runtime.callMethod(runtime.names.str, on: topic)
			text = runtime.heap.keep(converted)
		}
		let made = try runtime.makeMatchTarget(for: text)
		let target = runtime.heap.keep(made)

		let result = try runtime.matchRegex(regex, against: target, from: 0, scanning: true)
		runtime.setCallerMatch(result)
		return result
	}

	// Bits of the second argument of `regexAtom`.
	static var atomIsPattern: Int64 { 1 }
	static var atomIsSequential: Int64 { 2 }

	// A pattern that matches a text as it is: the text in single quotes.
	static func quoted(_ text: String) -> String {
		var result = "'"
		for scalar in text.unicodeScalars {
			if scalar == "'" || scalar == "\\" {
				result.unicodeScalars.append("\\")
			}
			result.unicodeScalars.append(scalar)
		}
		result.unicodeScalars.append("'")
		return result
	}

	// The pattern one value of a program stands for inside a regex: a
	// regex as it was written, a string as a pattern or as text to match.
	static func atomPattern(_ runtime: inout Runtime, _ value: Value, isPattern: Bool) throws(Raise) -> String {
		let element = runtime.heap.decont(value)
		if element.isObject, runtime.types.isSubtype(runtime.heap.typeID(of: element), of: .regex),
			runtime.heap.isInvocable(element)
		{
			let code = runtime.heap.code(of: element.ref)
			if runtime.heap.constantCount(of: code) > 0, runtime.heap.isStr(runtime.heap.constant(0, of: code)) {
				let written = runtime.heap.string(of: runtime.heap.constant(0, of: code))
				if written.count >= 2, written.hasPrefix("/"), written.hasSuffix("/") {
					return "[" + String(written.dropFirst().dropLast()) + "\n]"
				}
			}
			throw runtime.fail(.unsupported, "A regex in a list that is matched inside a regex has to be written between slashes")
		}
		let text = try runtime.stringify(element)
		return isPattern ? "[" + text + "\n]" : quoted(text)
	}

	// Makes the regex a value of the program stands for inside another
	// regex. Arguments: the value, and an `Int` of flags. A regex is taken
	// as it is. A string is matched as text or, with the pattern flag,
	// compiled as a pattern. A list is an alternation of its elements, the
	// longest match first or, with the sequential flag, in their order.
	//
	// The regexes made from text are remembered by their text, so a
	// variable that keeps its value costs one compilation.
	static func regexAtom(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2, arguments[1].isInt else {
			throw runtime.fail(.wrongArgumentCount, "The regex of a value is made from the value and flags")
		}
		let value = runtime.heap.decont(arguments[0])
		let flags = arguments[1].intValue
		let isPattern = flags & atomIsPattern != 0
		if value.isObject, runtime.types.isSubtype(runtime.heap.typeID(of: value), of: .regex), runtime.heap.isInvocable(value) {
			return value
		}
		var pattern: String
		if runtime.heap.isList(value) {
			// The elements are read one by one from the list, which the
			// caller's register keeps alive; reading one as a string can
			// run code of the program.
			var branches: [String] = []
			var index = 0
			while index < runtime.heap.listCount(value.ref) {
				let element = runtime.heap.listSlot(value.ref, Int64(index))
				branches.append(try atomPattern(&runtime, element, isPattern: isPattern))
				index += 1
			}
			if branches.isEmpty {
				pattern = "<!>"
			} else {
				pattern = "[ " + branches.joined(separator: flags & atomIsSequential != 0 ? " || " : " | ") + " ]"
			}
		} else {
			pattern = try atomPattern(&runtime, value, isPattern: isPattern)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let source = runtime.heap.keep(runtime.heap.makeStr(pattern))
		return try runtime.compileRegex(source: source)
	}

	// `Regex.gist` and `Regex.raku`: the regex as it was written.
	static func regexGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let regex = arguments[0]
		guard runtime.heap.isInvocable(regex) else {
			return runtime.heap.makeStr("(\(runtime.typeName(of: regex)))")
		}
		let code = runtime.heap.code(of: regex.ref)
		guard runtime.heap.constantCount(of: code) > 0, runtime.heap.isStr(runtime.heap.constant(0, of: code)) else {
			throw runtime.fail(.unsupported, "This regex does not carry its text")
		}
		return runtime.heap.constant(0, of: code)
	}
}

extension Runtime {
	/// The name of the routine compiled regex code calls to turn a value
	/// of the program into the regex it stands for: a variable or the
	/// result of a block inside a regex, or the variable of a regex that
	/// is called by name. No program can write this name. Arguments: the
	/// value and an `Int` of flags (1: a string is a pattern, not text;
	/// 2: a list is tried in its order).
	public static let regexAtomRoutineName = "RakuKit regex-atom"

	/// Matches a regex against a text from a position on.
	///
	/// This is the entry for native code that drives matches itself, such
	/// as a substitution of every occurrence: make the match target once
	/// (``makeMatchTarget(for:)``), then call this with the position after
	/// the previous match until it returns `Nil`.
	///
	/// - Parameters:
	///   - regex: A `Regex` object.
	///   - target: The match target of the text, in rooted memory.
	///   - position: Where the match starts, in graphemes, from 0 to the
	///     length of the text.
	///   - scanning: True to try every later position when the regex does
	///     not match at `position`; false to match there or not at all.
	/// - Returns: The `Match`, or `Nil` when the regex does not match;
	///   not rooted.
	/// - Throws: ``Raise`` for an error of the regex or of code inside it.
	public mutating func matchRegex(
		_ regex: Value, against target: Value, from position: Int, scanning: Bool
	) throws(Raise) -> Value {
		// A match that gave control to other code and is then left by an
		// exception does not get to give its part of the backtracking
		// stack back; this function does it. See `BacktrackStack.swift`.
		let free = freeBacktrackEntry
		let result: Value
		do {
			result = try call(regex, [target, .int(Int64(position)), .int(scanning ? RegexCallFlags.scan : 0)])
		} catch {
			freeBacktrackEntry = free
			throw error
		}
		freeBacktrackEntry = free
		return result
	}

	/// Installs the built-in methods of `Regex` and `Match`. Called once,
	/// when the runtime is created.
	mutating func installCoreRegexes() {
		Runtime.verifyBacktrackLayout()
		_ = registerRoutine(Runtime.regexAtomRoutineName, CoreRegexes.regexAtom)
		addMethod("ACCEPTS", to: .regex, CoreRegexes.regexAccepts)
		addMethod("gist", to: .regex, CoreRegexes.regexGist)
		addMethod("raku", to: .regex, CoreRegexes.regexGist)
		addMethod("Str", to: .match, CoreMatches.matchStr)
		addMethod("gist", to: .match, CoreMatches.matchGist)
		addMethod("Bool", to: .match, CoreMatches.matchBool)
		addMethod("from", to: .match, CoreMatches.matchFrom)
		addMethod("to", to: .match, CoreMatches.matchTo)
		addMethod("pos", to: .match, CoreMatches.matchTo)
		addMethod("orig", to: .match, CoreMatches.matchOrig)
		installCoreGrammars()
	}
}
