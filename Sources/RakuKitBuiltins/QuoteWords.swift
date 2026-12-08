// The routines word lists with interpolation are compiled to: `QUOTESPLIT`
// cuts an interpolated value into words, `QUOTEWORDS` gathers the words of
// a list (`qw`, `qqww`, `<< … >>`, `« … »`) into its value.

import RakuKitCore

enum QuoteWords {
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("QUOTESPLIT", quoteSplit)
		runtime.registerRoutine("QUOTEWORDS", quoteWords)
	}

	// `QUOTESPLIT(VALUE)`: the text of the value cut at white space, as a
	// `Slip` of strings; no words give an empty slip.
	static func quoteSplit(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "QUOTESPLIT", &runtime)
		let text = try runtime.stringify(arguments[0])
		let words = split(text)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .slip, capacity: words.count))
		for word in words {
			runtime.listPush(result, runtime.heap.makeStr(word))
		}
		return result
	}

	/// The words of a text: the runs of characters between white space.
	/// The no-break spaces (U+00A0, U+2007, U+202F) belong to a word.
	static func split(_ text: String) -> [String] {
		var words: [String] = []
		var word = ""
		var inWord = false
		for character in text {
			if isSeparator(character) {
				if inWord {
					words.append(word)
					word = ""
					inWord = false
				}
			} else {
				word.append(character)
				inWord = true
			}
		}
		if inWord {
			words.append(word)
		}
		return words
	}

	static func isSeparator(_ character: Character) -> Bool {
		guard let scalar = character.unicodeScalars.first else {
			return false
		}
		switch scalar.value {
		case 0xA0, 0x2007, 0x202F:
			return false
		default:
			return scalar.properties.isWhitespace
		}
	}

	// `QUOTEWORDS(VALUES, ATOM…)`: the value of a word list. The atoms are
	// strings (a word, or a quoted part that stays one word), slips of
	// words from `QUOTESPLIT`, whose words are taken one by one, and
	// pairs. Without VALUES the result is always a `List`. With VALUES
	// every string goes through `val`, and a single word is the word
	// itself, not a list of one.
	static func quoteWords(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 1 else {
			throw runtime.fail(.wrongArgumentCount, "QUOTEWORDS takes at least 1 argument, but got 0")
		}
		let values = try runtime.truth(of: runtime.heap.decont(arguments[0]))
		// The atoms are arguments and the elements of slips among them;
		// all are rooted while the call lasts.
		var atoms: [Value] = []
		var index = 1
		while index < arguments.count {
			let atom = runtime.heap.decont(arguments[index])
			if runtime.heap.isSlip(atom) {
				atoms.append(contentsOf: ListOrdering.values(runtime, of: atom))
			} else {
				atoms.append(atom)
			}
			index += 1
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		if values && atoms.count == 1 {
			return try Allomorphs.val(&runtime, atoms[0])
		}
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: atoms.count))
		for atom in atoms {
			// Each element is pushed before the next one is made.
			var element = atom
			if values {
				element = try Allomorphs.val(&runtime, atom)
			}
			runtime.listPush(result, element)
		}
		return result
	}
}
