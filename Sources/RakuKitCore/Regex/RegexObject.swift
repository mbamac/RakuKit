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

		// A match that gave control to other code and is then left by an
		// exception does not get to give its part of the backtracking
		// stack back; this function does it. See `BacktrackStack.swift`.
		let free = runtime.freeBacktrackEntry
		let result: Value
		do {
			result = try runtime.call(regex, [target, .int(0), .int(RegexCallFlags.scan)])
		} catch {
			runtime.freeBacktrackEntry = free
			throw error
		}
		runtime.freeBacktrackEntry = free
		runtime.setCallerMatch(result)
		return result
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
	/// Installs the built-in methods of `Regex` and `Match`. Called once,
	/// when the runtime is created.
	mutating func installCoreRegexes() {
		Runtime.verifyBacktrackLayout()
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
	}
}
