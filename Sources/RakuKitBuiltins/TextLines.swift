// The lines of a text: `.lines` and `.chomp` of `Cool`, and the routine
// `chomp`.
//
// A line ends with any character that is a line end: `\n`, `\r`, the pair
// `\r\n` (one character), the vertical tab, the form feed, U+0085, U+2028
// and U+2029.

import RakuKitCore

enum TextLines {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("lines", to: .cool, coolLines)
		runtime.addMethod("chomp", to: .cool, coolChomp)
		runtime.registerRoutine("chomp", chompRoutine)
	}

	// The candidates the message of a call on a type object lists.
	static let coolLinesCandidates = [
		"(Cool:D $:: *%_)",
		"(Cool:D $:: :$count!, *%_)",
		"(Cool:D $:: $limit, *%_)",
	]
	static let strLinesCandidates = [
		"(Str:D $:: :$count!, *%_ --> Int:D)",
		"(Str:D $:: $limit, *%_ --> Seq:D)",
		"(Str:D $:: $limit, Bool :$chomp!, *%_ --> Seq:D)",
		"(Str:D $:: *%_ --> Seq:D)",
		"(Str:D $:: Bool :$chomp!, *%_ --> Seq:D)",
	]
	static let coolChompCandidates = [
		"(Cool:D $:: *%_)",
		"(Cool:D $:: Cool:D $needle, *%_)",
	]
	static let strChompCandidates = [
		"(Str:D $:: *%_ --> Str:D)",
		"(Str:D $:: Str:D $needle, *%_ --> Str:D)",
	]

	// The failure of a method of a defined text called on a type object:
	// no candidate takes it. A `Str` type object has the candidates of
	// `Str` as well.
	static func typeObjectCall(_ runtime: inout Runtime, _ method: String, _ invocant: Value, cool: [String], str: [String]) -> Raise {
		var candidates = cool
		if runtime.types.isSubtype(runtime.heap.typeID(of: invocant), of: .str) {
			candidates += str
		}
		let listed = candidates.map { "    " + $0 }.joined(separator: "\n")
		return runtime.raise(.multiNoMatch, "Cannot resolve caller \(method)(\(runtime.typeName(of: invocant)):U: ); none of these signatures matches:\n\(listed)")
	}

	/// The lines of a text, at most `limit` of them: the text between the
	/// line ends, with its line end when `chomps` is false. A line end at
	/// the very end does not start another line.
	static func split(_ text: String, chomps: Bool, limit: Int = Int.max) -> [String] {
		var result: [String] = []
		var current = ""
		var open = false
		for character in text {
			if result.count >= limit {
				return result
			}
			if character.isNewline {
				if !chomps {
					current.append(character)
				}
				result.append(current)
				current = ""
				open = false
			} else {
				current.append(character)
				open = true
			}
		}
		if open && result.count < limit {
			result.append(current)
		}
		return result
	}

	// `.lines`, `.lines(LIMIT)`, `.lines(:!chomp)`: a `Seq` of the lines
	// of the text, at most LIMIT of them (`*` and `Inf` are no limit);
	// `.lines(:count)` gives their number.
	static func coolLines(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw typeObjectCall(&runtime, "lines", invocant, cool: coolLinesCandidates, str: strLinesCandidates)
		}
		if arguments.count > 2 {
			throw runtime.fail(.wrongArgumentCount, "lines takes at most 1 argument, but got \(arguments.count - 1)")
		}
		var limit = Int.max
		if arguments.count == 2 {
			let given = runtime.plainNum(runtime.heap.decont(arguments[1]))
			let unlimited = runtime.heap.typeID(of: given) == .whatever || (given.isNum && given.numValue == .infinity)
			if !unlimited {
				limit = max(0, try StringMethods.wholeNumber(&runtime, given))
			}
		}
		let chomp = runtime.namedArgument("chomp", of: arguments)
		let chomps = try chomp.isAbsent ? true : runtime.truth(of: runtime.heap.decont(chomp))
		let text = try runtime.stringify(invocant)
		let lines = split(text, chomps: chomps, limit: limit)
		if try runtime.namedFlag("count", of: arguments) {
			return .int(Int64(lines.count))
		}
		return runtime.makeSeq(of: try Support.makeTexts(&runtime, lines, like: invocant))
	}

	// `.chomp`: the text without the line end it ends with, if it ends
	// with one. `.chomp(NEEDLE)`: without the text of the needle at its
	// end, if it ends with it.
	static func coolChomp(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw typeObjectCall(&runtime, "chomp", invocant, cool: coolChompCandidates, str: strChompCandidates)
		}
		if arguments.count > 2 {
			throw runtime.fail(.wrongArgumentCount, "chomp takes at most 1 argument, but got \(arguments.count - 1)")
		}
		var text = Array(try runtime.stringify(invocant))
		if arguments.count == 2 {
			let needle = Array(try runtime.stringify(arguments[1]))
			if !needle.isEmpty && text.count >= needle.count && Array(text.suffix(needle.count)) == needle {
				text.removeLast(needle.count)
			}
		} else if let last = text.last, last.isNewline {
			text.removeLast()
		}
		return try Support.makeText(&runtime, String(text), like: invocant)
	}

	// Registered behind everything else, so that the native functions
	// registered before keep their numbers.
	static func installChop(into runtime: inout Runtime) {
		runtime.addMethod("chop", to: .cool, coolChop)
		runtime.registerRoutine("chop", chopRoutine)
	}

	// `.chop`: the text without its last character. `.chop(N)`: without
	// its last N characters; nothing is left when it has no more than N,
	// and all of it when N is negative.
	static func coolChop(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, "chop", "Str", invocant)
		}
		if arguments.count > 2 {
			throw runtime.fail(.wrongArgumentCount, "chop takes at most 1 argument, but got \(arguments.count - 1)")
		}
		let text = Array(try runtime.stringify(invocant))
		var count = 1
		if arguments.count == 2 {
			let number = try NumberConversions.truncatedInteger(&runtime, try runtime.numify(arguments[1]))
			// A count beyond every machine integer takes everything.
			count = number.isInt ? Int(clamping: number.intValue) : (runtime.intSign(number) < 0 ? -1 : Int.max)
		}
		if count < 0 {
			return try Support.makeText(&runtime, String(text), like: invocant)
		}
		return try Support.makeText(&runtime, text.count > count ? String(text.dropLast(count)) : "", like: invocant)
	}

	// `chop TEXT`, `chop TEXT, N`: what `.chop` of the text gives.
	static func chopRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1 || arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "chop takes 1 or 2 arguments, but got \(arguments.count)")
		}
		let symbol = runtime.symbols.intern("chop")
		if arguments.count == 2 {
			return try runtime.callMethod(symbol, on: arguments[0], [arguments[1]])
		}
		return try runtime.callMethod(symbol, on: arguments[0])
	}

	// `chomp TEXT`: what `.chomp` of the text gives; the text itself is
	// left as it is.
	static func chompRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1 else {
			throw runtime.fail(.wrongArgumentCount, "chomp takes 1 argument, but got \(arguments.count)")
		}
		let symbol = runtime.symbols.intern("chomp")
		return try runtime.callMethod(symbol, on: arguments[0])
	}
}
