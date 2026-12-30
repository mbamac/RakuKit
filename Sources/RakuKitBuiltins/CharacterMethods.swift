// `chr`, the searches `index`, `rindex` and `indices`, and the case changes
// `lc`, `uc`, `fc`, `tc` and `tclc`.

import RakuKitCore

enum CharacterMethods {
	// Registered behind everything else, so that the native functions
	// registered before keep their numbers.
	static func installCodes(into runtime: inout Runtime) {
		runtime.addMethod("codes", to: .cool, coolCodes)
	}

	// `.codes`: the number of code points of the text in its canonical
	// composition. A type object counts as the empty text, with a warning.
	static func coolCodes(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "codes", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			try Support.warnUndefinedString(&runtime, invocant)
			return .int(0)
		}
		let text = StringOperators.normalizedComposition(try runtime.stringify(invocant))
		return .int(Int64(text.unicodeScalars.count))
	}

	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("chr", chr)
		runtime.addMethod("chr", to: .any, chr)
		runtime.registerRoutine("chrs", chrs)
		runtime.addMethod("chrs", to: .cool, chrs)
		Support.registerTextRoutine("ord", into: &runtime, ord)
		runtime.addMethod("ord", to: .cool, ord)
		Support.registerTextRoutine("ords", into: &runtime, ords)
		runtime.addMethod("ords", to: .cool, ords)
		Support.registerTextRoutine("lc", into: &runtime, lc)
		runtime.addMethod("lc", to: .cool, lc)
		Support.registerTextRoutine("uc", into: &runtime, uc)
		runtime.addMethod("uc", to: .cool, uc)
		Support.registerTextRoutine("fc", into: &runtime, fc)
		runtime.addMethod("fc", to: .cool, fc)
		Support.registerTextRoutine("tc", into: &runtime, tc)
		runtime.addMethod("tc", to: .cool, tc)
		runtime.addMethod("index", to: .cool, coolIndex)
	}

	// `chr(N)` and `N.chr`: the one-character string of a code point.
	static func chr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "chr", &runtime)
		let number = runtime.heap.plainInt(try runtime.numify(runtime.heap.decont(arguments[0])))
		guard number.isInt, number.intValue >= 0, number.intValue <= 0x10FFFF,
			let scalar = Unicode.Scalar(UInt32(number.intValue))
		else {
			throw refusedCodePoint(&runtime, number)
		}
		return runtime.heap.makeStr(String(Character(scalar)))
	}

	// The error for a number that is no code point of a character. An
	// `Int` that does not fit the machine word is named as out of bounds
	// without its digits.
	static func refusedCodePoint(_ runtime: inout Runtime, _ number: Value) -> Raise {
		guard number.isInt else {
			return runtime.raise(.adHoc, "chr codepoint is out of bounds")
		}
		let code = number.intValue
		let hex = (code < 0 ? "-" : "") + String(code.magnitude, radix: 16, uppercase: true)
		if code < 0 {
			return runtime.raise(.adHoc, "Codepoint \(code) (0x\(hex)) is out of bounds in 'chr'")
		}
		if code >= 0xD800 && code <= 0xDFFF {
			return runtime.raise(
				.adHoc, "Error encoding UTF-8 string: could not encode Unicode Surrogate codepoint \(code) (0x\(hex))")
		}
		return runtime.raise(.adHoc, "chr codepoint \(code) (0x\(hex)) is out of bounds")
	}

	// `chrs(N, …)` and `LIST.chrs`: the string of the code points, the
	// lists among them flattened.
	static func chrs(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var numbers: [Value] = []
		var index = 0
		while index < arguments.count {
			let argument = runtime.heap.decont(arguments[index])
			if runtime.heap.isList(argument) || runtime.isSeq(argument) || runtime.isRange(argument) {
				try runtime.refuseLazy(argument, ".chrs", onto: "Array")
				let elements = try runtime.heap.keep(ListOrdering.elements(&runtime, argument))
				numbers.append(contentsOf: ListOrdering.values(runtime, of: elements))
			} else {
				numbers.append(argument)
			}
			index += 1
		}
		var text = ""
		for number in numbers {
			let code = runtime.heap.plainInt(try runtime.numify(number))
			guard code.isInt, code.intValue >= 0, code.intValue <= 0x10FFFF,
				let scalar = Unicode.Scalar(UInt32(code.intValue))
			else {
				throw refusedCodePoint(&runtime, code)
			}
			text.unicodeScalars.append(scalar)
		}
		return runtime.heap.makeStr(text)
	}

	// `ord(TEXT)` and `.ord`: the first code point of the text in its
	// composed form; `Nil` for the empty text.
	static func ord(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "ord", &runtime)
		let text = StringOperators.normalizedComposition(try runtime.stringify(arguments[0]))
		guard let first = text.unicodeScalars.first else {
			return runtime.nilValue
		}
		return .int(Int64(first.value))
	}

	// `ords(TEXT)` and `.ords`: the code points of the text in its
	// composed form, as a `Seq`.
	static func ords(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "ords", &runtime)
		let text = StringOperators.normalizedComposition(try runtime.stringify(arguments[0]))
		let codes = text.unicodeScalars.map { Value.int(Int64($0.value)) }
		return runtime.makeSeq(of: runtime.makeList(codes))
	}

	static func lc(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "lc", &runtime)
		return try Support.makeText(&runtime, try runtime.stringify(arguments[0]).lowercased(), like: arguments[0])
	}

	static func uc(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "uc", &runtime)
		return try Support.makeText(&runtime, try runtime.stringify(arguments[0]).uppercased(), like: arguments[0])
	}

	// Case folding as upper case followed by lower case: `ß` becomes `ss`
	// and a final sigma becomes the plain one.
	static func fc(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "fc", &runtime)
		return try Support.makeText(&runtime, try runtime.stringify(arguments[0]).uppercased().lowercased(), like: arguments[0])
	}

	// The first character in title case, the rest as it is.
	static func tc(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "tc", &runtime)
		let text = try runtime.stringify(arguments[0])
		guard let first = text.first else {
			return try Support.makeText(&runtime, text, like: arguments[0])
		}
		var result = ""
		for scalar in first.unicodeScalars {
			result += scalar.properties.titlecaseMapping
		}
		result += text.dropFirst()
		return try Support.makeText(&runtime, result, like: arguments[0])
	}

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func installTitleCase(into runtime: inout Runtime) {
		Support.registerTextRoutine("tclc", into: &runtime, tclc)
		runtime.addMethod("tclc", to: .cool, tclc)
	}

	// The first character in title case, the rest in lower case.
	static func tclc(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "tclc", &runtime)
		let text = try runtime.stringify(arguments[0])
		guard let first = text.first else {
			return try Support.makeText(&runtime, text, like: arguments[0])
		}
		var result = ""
		for scalar in first.unicodeScalars {
			result += scalar.properties.titlecaseMapping
		}
		result += String(text.dropFirst()).lowercased()
		return try Support.makeText(&runtime, result, like: arguments[0])
	}

	// MARK: Searching

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func installSearches(into runtime: inout Runtime) {
		runtime.addMethod("rindex", to: .cool, coolRindex)
		runtime.addMethod("indices", to: .cool, coolIndices)
		runtime.registerRoutine("index", indexRoutine)
		runtime.registerRoutine("rindex", rindexRoutine)
		runtime.registerRoutine("indices", indicesRoutine)
		let shape = RoutineSignature(.value, .value, .optional, .named)
		runtime.declareSignature(of: "index", shape)
		runtime.declareSignature(of: "rindex", shape)
		runtime.declareSignature(of: "indices", shape)
	}

	// Which occurrences of the needle a search gives.
	enum SearchKind {
		// The first one at or after the start.
		case first
		// The last one that starts at or before the start.
		case last
		// The positions of all of them from the start on.
		case all
	}

	// `.index(NEEDLE)` and `.index(NEEDLE, START)`: the position, in
	// characters, of the first occurrence of the needle at or after START;
	// `Nil` when there is none or START is past the end. A list of needles
	// gives the first position any of them is found at.
	static func coolIndex(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 || arguments.count == 3 else {
			throw runtime.fail(.wrongArgumentCount, "index takes 1 or 2 arguments, but got \(arguments.count - 1)")
		}
		return try search(&runtime, arguments, "index", .first)
	}

	// `.rindex(NEEDLE)` and `.rindex(NEEDLE, START)`: the position of the
	// last occurrence of the needle that starts at or before START (the
	// end of the text without one); `Nil` when there is none. A list of
	// needles gives the last position any of them is found at.
	static func coolRindex(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 || arguments.count == 3 else {
			throw runtime.fail(.wrongArgumentCount, "rindex takes 1 or 2 arguments, but got \(arguments.count - 1)")
		}
		return try search(&runtime, arguments, "rindex", .last)
	}

	// `.indices(NEEDLE)` and `.indices(NEEDLE, START)`: a list of the
	// positions of the occurrences of the needle from START on, each
	// search going on behind the last match, or one character further
	// with `:overlap`.
	static func coolIndices(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 || arguments.count == 3 else {
			throw runtime.fail(.wrongArgumentCount, "indices takes 1 or 2 arguments, but got \(arguments.count - 1)")
		}
		return try search(&runtime, arguments, "indices", .all)
	}

	// `index(TEXT, NEEDLE, START?)`, `rindex(…)` and `indices(…)`: the
	// methods of the text. A junction among the arguments makes one call
	// for each of its values.
	static func indexRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try searchRoutine(&runtime, arguments, "index", .first)
	}

	static func rindexRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try searchRoutine(&runtime, arguments, "rindex", .last)
	}

	static func indicesRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try searchRoutine(&runtime, arguments, "indices", .all)
	}

	static func searchRoutine(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String, _ kind: SearchKind) throws(Raise) -> Value {
		guard arguments.count == 2 || arguments.count == 3 else {
			throw runtime.fail(.wrongArgumentCount, "\(name) takes 2 or 3 arguments, but got \(arguments.count)")
		}
		var index = 0
		while index < arguments.count {
			if runtime.isJunction(arguments[index]) {
				throw runtime.junctionRefused(arguments[index])
			}
			index += 1
		}
		return try search(&runtime, arguments, name, kind)
	}

	// The search of the methods and routines above: the text is the first
	// argument, the needle the second, the start the third, if any.
	static func search(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String, _ kind: SearchKind) throws(Raise) -> Value {
		let wanted = runtime.heap.decont(arguments[1])
		if wanted.isObject && runtime.heap.typeID(of: wanted) == .regex {
			throw runtime.raise(.notYetImplemented, "\(name) with a regex is not yet implemented.")
		}
		var overlap = false
		if kind == .all {
			overlap = try runtime.namedFlag("overlap", of: arguments)
		}
		let hay = Array(try runtime.stringify(arguments[0]))
		var needles: [[Character]] = []
		let isNeedleList = runtime.heap.isList(wanted) && !Support.isTypeObject(runtime, wanted) && !runtime.isJunction(wanted)
		if kind != .all && isNeedleList {
			try runtime.refuseLazy(wanted, name)
			// The count is read again on every turn: `.Str` of an element
			// is a method call, and it may change the list.
			var element = 0
			while element < runtime.heap.listCount(wanted.ref) {
				needles.append(Array(try runtime.stringify(runtime.listValue(wanted.ref, element))))
				element += 1
			}
		} else {
			needles.append(Array(try runtime.stringify(wanted)))
		}
		var start: Int? = nil
		if arguments.count == 3 {
			guard let given = try searchStart(&runtime, arguments[2], name, hay.count) else {
				// There is nothing to find past the end of the text.
				return kind == .all ? runtime.makeEmptyList(type: .list) : runtime.nilValue
			}
			start = given
		}
		switch kind {
		case .first:
			var best: Int? = nil
			for needle in needles {
				if let found = occurrence(of: needle, in: hay, from: start ?? 0), found < (best ?? Int.max) {
					best = found
				}
			}
			return best.map { Value.int(Int64($0)) } ?? runtime.nilValue
		case .last:
			var best: Int? = nil
			for needle in needles {
				if let found = lastOccurrence(of: needle, in: hay, upTo: start ?? hay.count), found > (best ?? -1) {
					best = found
				}
			}
			return best.map { Value.int(Int64($0)) } ?? runtime.nilValue
		case .all:
			let needle = needles[0]
			var positions: [Value] = []
			var from = start ?? 0
			while let found = occurrence(of: needle, in: hay, from: from) {
				positions.append(.int(Int64(found)))
				from = found + (overlap ? 1 : max(needle.count, 1))
			}
			return runtime.makeList(positions)
		}
	}

	// The start of a search, truncated to an integer: nil when it is past
	// the end of the text. A negative start, or one too large for any
	// text, is a failure.
	static func searchStart(_ runtime: inout Runtime, _ given: Value, _ name: String, _ chars: Int) throws(Raise) -> Int? {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let number = runtime.heap.keep(try runtime.numify(runtime.heap.decont(given)))
		let whole = runtime.heap.plainInt(try NumberConversions.truncatedInteger(&runtime, number))
		if whole.isInt && whole.intValue >= 0 {
			return whole.intValue > Int64(chars) ? nil : Int(whole.intValue)
		}
		var shown = ""
		var got = FaultField.Content.string("")
		if whole.isInt {
			shown = String(whole.intValue)
			got = .integer(Int(whole.intValue))
		} else {
			shown = try runtime.stringify(number)
			got = .string(shown)
		}
		throw runtime.asFailure(
			runtime.raise(
				.outOfRange,
				"Position in calling '\(name)' out of range. Is: \(shown), should be in 0..\(chars)",
				fields: [
					FaultField("what", .string("Position in calling '\(name)'")), FaultField("got", got),
					FaultField("range", .string("0..\(chars)")),
				]
			))
	}

	// The first position at or after `from` where `needle` stands in
	// `hay`.
	static func occurrence(of needle: [Character], in hay: [Character], from: Int) -> Int? {
		var position = from
		while position + needle.count <= hay.count {
			if hay[position..<(position + needle.count)].elementsEqual(needle) {
				return position
			}
			position += 1
		}
		return nil
	}

	// The last position at or before `limit` where `needle` stands in
	// `hay`.
	static func lastOccurrence(of needle: [Character], in hay: [Character], upTo limit: Int) -> Int? {
		var position = min(limit, hay.count - needle.count)
		while position >= 0 {
			if hay[position..<(position + needle.count)].elementsEqual(needle) {
				return position
			}
			position -= 1
		}
		return nil
	}
}
