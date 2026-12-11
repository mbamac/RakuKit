// `chr`, `.index` and the case changes `lc`, `uc`, `fc` and `tc`.

import RakuKitCore

enum CharacterMethods {
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("chr", chr)
		runtime.addMethod("chr", to: .any, chr)
		runtime.registerRoutine("chrs", chrs)
		runtime.addMethod("chrs", to: .cool, chrs)
		runtime.registerRoutine("ord", ord)
		runtime.addMethod("ord", to: .cool, ord)
		runtime.registerRoutine("ords", ords)
		runtime.addMethod("ords", to: .cool, ords)
		runtime.registerRoutine("lc", lc)
		runtime.addMethod("lc", to: .cool, lc)
		runtime.registerRoutine("uc", uc)
		runtime.addMethod("uc", to: .cool, uc)
		runtime.registerRoutine("fc", fc)
		runtime.addMethod("fc", to: .cool, fc)
		runtime.registerRoutine("tc", tc)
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
			throw runtime.raise(.outOfRange, "Cannot chr a code point outside the Unicode range or in the surrogate range")
		}
		return runtime.heap.makeStr(String(Character(scalar)))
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
				throw runtime.raise(.outOfRange, "Cannot chr a code point outside the Unicode range or in the surrogate range")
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
		return runtime.heap.makeStr(try runtime.stringify(arguments[0]).lowercased())
	}

	static func uc(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "uc", &runtime)
		return runtime.heap.makeStr(try runtime.stringify(arguments[0]).uppercased())
	}

	// Case folding as upper case followed by lower case: `ß` becomes `ss`
	// and a final sigma becomes the plain one.
	static func fc(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "fc", &runtime)
		return runtime.heap.makeStr(try runtime.stringify(arguments[0]).uppercased().lowercased())
	}

	// The first character in title case, the rest as it is.
	static func tc(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "tc", &runtime)
		let text = try runtime.stringify(arguments[0])
		guard let first = text.first else {
			return runtime.heap.makeStr(text)
		}
		var result = ""
		for scalar in first.unicodeScalars {
			result += scalar.properties.titlecaseMapping
		}
		result += text.dropFirst()
		return runtime.heap.makeStr(result)
	}

	// `.index(NEEDLE)` and `.index(NEEDLE, START)`: the position, in
	// characters, of the first occurrence of the needle at or after START;
	// `Nil` when there is none or START is past the end.
	static func coolIndex(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 || arguments.count == 3 else {
			throw runtime.fail(.wrongArgumentCount, "index takes 1 or 2 arguments, but got \(arguments.count - 1)")
		}
		let wanted = runtime.heap.decont(arguments[1])
		if wanted.isObject && runtime.heap.typeID(of: wanted) == .regex {
			throw runtime.raise(.notYetImplemented, "index with a regex is not yet implemented.")
		}
		let hay = Array(try runtime.stringify(arguments[0]))
		let needle = Array(try runtime.stringify(wanted))
		var start = 0
		if arguments.count == 3 {
			let number = runtime.heap.plainInt(try runtime.numify(runtime.heap.decont(arguments[2])))
			guard number.isInt, number.intValue >= 0 else {
				throw runtime.raise(.outOfRange, "Start argument to index out of range")
			}
			start = Int(clamping: number.intValue)
		}
		var position = start
		while position + needle.count <= hay.count {
			if hay[position..<(position + needle.count)].elementsEqual(needle) {
				return .int(Int64(position))
			}
			position += 1
		}
		return runtime.nilValue
	}
}
