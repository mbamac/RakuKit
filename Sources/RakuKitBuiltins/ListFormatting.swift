// `.fmt` of a list, a `Seq` and a `Range`: each element formatted by one
// printf-style format, the results joined by a separator; `.fmt` of one
// number or text; and the routine
// `sprintf`, one format with a directive for each value. The format knows
// the directives of integers (`%d %i %u %o %x %X %b %B %c`), of text (`%s`)
// and of floating point numbers (`%f %F %e %E %g %G`) with their flags,
// width and precision; `%%` is a percent sign.

import Foundation
import RakuKitCore

enum ListFormatting {
	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func install(into runtime: inout Runtime) {
		for type in [TypeID.list, .seq, .range] {
			runtime.addMethod("fmt", to: type, fmt)
		}
	}

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func installRoutine(into runtime: inout Runtime) {
		runtime.registerRoutine("sprintf", sprintfRoutine)
	}

	// `.fmt` of a `Pair` and of a map, which formats its pairs.
	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func installPairForms(into runtime: inout Runtime) {
		runtime.addMethod("fmt", to: .pair, fmtOfPair)
		runtime.addMethod("fmt", to: .map, fmtOfMap)
		runtime.addMethod("fmt", to: .hash, fmtOfMap)
	}

	// `.fmt` of one number or text. On those types and not on `Cool`: a
	// hash is `Cool` too, and formats its pairs.
	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func installSingleForm(into runtime: inout Runtime) {
		for type in [TypeID.int, .num, .rat, .fatRat, .complex, .str] {
			runtime.addMethod("fmt", to: type, fmtOfOne)
		}
	}

	// `.fmt(format = '%s')` of one value.
	static func fmtOfOne(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expectOne(upTo: 2, arguments, &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, "fmt", runtime.typeName(of: invocant), invocant)
		}
		var format = "%s"
		if arguments.count == 2 {
			format = try runtime.stringify(arguments[1])
		}
		let pieces = try parse(&runtime, format)
		return runtime.heap.makeStr(try apply(&runtime, pieces, to: invocant))
	}

	// `sprintf(FORMAT, …)`: the values, the lists among them flattened,
	// each in the place of its directive.
	static func sprintfRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count > 0 else {
			throw runtime.fail(.wrongArgumentCount, "sprintf takes at least 1 argument, but got 0")
		}
		if runtime.isJunction(arguments[0]) {
			throw runtime.junctionRefused(arguments[0])
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let format = try runtime.stringify(arguments[0])
		try Support.keepSequences(&runtime, arguments, from: 1)
		let source = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		var index = 1
		while index < arguments.count {
			let argument = arguments[index]
			if !argument.isContainer, try TypeAndEquivalence.isLazyValue(&runtime, argument) {
				throw runtime.raise(
					ExceptionName("X::Cannot::Lazy"),
					"Cannot sprintf a lazy list",
					fields: [FaultField("action", .string("sprintf"))]
				)
			}
			try ListMethods.flatten(&runtime, argument, into: source)
			index += 1
		}
		let count = runtime.heap.listCount(source.ref)
		let pieces = try parse(&runtime, format, supplied: count)
		return runtime.heap.makeStr(try formatValues(&runtime, pieces, source))
	}

	// The format with the values of a list, one in the place of each
	// directive. The list lies in rooted memory and has as many values as
	// the format has directives.
	static func formatValues(_ runtime: inout Runtime, _ pieces: [Piece], _ source: Value) throws(Raise) -> String {
		var result = ""
		var next = 0
		for piece in pieces {
			switch piece {
			case .text(let text):
				result += text
			case .directive(let directive):
				// The value stays in the list, which keeps it alive.
				let value = runtime.listValue(source.ref, next)
				result += try formatted(&runtime, value, directive)
				next += 1
			}
		}
		return result
	}

	// The key and the value of a pair in a format. A format with one
	// directive takes the key alone; any other takes both, a list among
	// them spread as `sprintf` spreads it. The pair lies in rooted memory.
	static func formatPair(_ runtime: inout Runtime, _ pieces: [Piece], _ pair: Value) throws(Raise) -> String {
		let directives = directiveCount(pieces)
		let key = runtime.heap.pairKey(pair.ref)
		if directives == 1 {
			return try apply(&runtime, pieces, to: key)
		}
		let value = runtime.heap.pairValue(pair.ref)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let source = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		try ListMethods.flatten(&runtime, key, into: source)
		try ListMethods.flatten(&runtime, value, into: source)
		let count = runtime.heap.listCount(source.ref)
		try requireDirectives(&runtime, directives, supplied: count)
		return try formatValues(&runtime, pieces, source)
	}

	// `.fmt(format = "%s\t%s")` of a `Pair`.
	static func fmtOfPair(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, "fmt", runtime.typeName(of: invocant), invocant)
		}
		if arguments.count > 2 {
			let name = runtime.typeName(of: invocant)
			throw runtime.raise(.multiNoMatch, "Cannot resolve caller fmt(\(name):D: ...); none of these signatures matches")
		}
		var format = "%s\t%s"
		if arguments.count == 2 {
			format = try runtime.stringify(arguments[1])
		}
		let pieces = try parse(&runtime, format, supplied: nil)
		return runtime.heap.makeStr(try formatPair(&runtime, pieces, invocant))
	}

	// `.fmt(format = "%s\t%s", separator = "\n")` of a `Map` or a `Hash`:
	// each pair formatted by itself.
	static func fmtOfMap(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			try Support.warnUndefinedString(&runtime, invocant)
			return runtime.heap.makeStr("")
		}
		if arguments.count > 3 {
			throw runtime.fail(.wrongArgumentCount, "fmt takes 0 to 2 arguments, but got \(arguments.count - 1)")
		}
		var format = "%s\t%s"
		if arguments.count > 1 {
			format = try runtime.stringify(arguments[1])
		}
		var separator = "\n"
		if arguments.count > 2 {
			separator = try runtime.stringify(arguments[2])
		}
		let pieces = try parse(&runtime, format, supplied: nil)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let pairs: Value
		if runtime.heap.isHash(invocant) {
			pairs = runtime.heap.keep(runtime.hashPairs(invocant.ref))
		} else {
			// An object of a class derived from a map gives its pairs.
			let answer = runtime.heap.keep(try runtime.callMethod(runtime.symbols.intern("pairs"), on: invocant))
			try runtime.keepSeq(answer)
			pairs = runtime.heap.keep(try runtime.reify(answer))
		}
		var texts: [String] = []
		var index = 0
		while index < runtime.heap.listCount(pairs.ref) {
			let pair = runtime.heap.decont(runtime.listValue(pairs.ref, index))
			texts.append(try formatPair(&runtime, pieces, pair))
			index += 1
		}
		return runtime.heap.makeStr(texts.joined(separator: separator))
	}

	// `.fmt(format = '%s', separator = ' ')`.
	static func fmt(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, "fmt", runtime.typeName(of: invocant), invocant)
		}
		if arguments.count > 3 {
			throw runtime.fail(.wrongArgumentCount, "fmt takes 0 to 2 arguments, but got \(arguments.count - 1)")
		}
		var format = "%s"
		if arguments.count > 1 {
			format = try runtime.stringify(arguments[1])
		}
		var separator = " "
		if arguments.count > 2 {
			separator = try runtime.stringify(arguments[2])
		}
		// The directives are counted against each element: a list without
		// elements takes any format.
		let pieces = try parse(&runtime, format, supplied: nil)
		let directives = directiveCount(pieces)
		if try TypeAndEquivalence.isLazyValue(&runtime, invocant) {
			throw runtime.raise(
				ExceptionName("X::Cannot::Lazy"),
				"Cannot fmt a lazy list",
				fields: [FaultField("action", .string("fmt"))]
			)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var list = invocant
		if runtime.isSeq(invocant) || runtime.isRange(invocant) {
			// A sequence is read where it is, as for its text: its values
			// are kept.
			try runtime.keepSeq(invocant)
			list = runtime.heap.keep(try runtime.reify(invocant))
		}
		var texts: [String] = []
		var index = 0
		while index < runtime.heap.listCount(list.ref) {
			let element = runtime.listValue(list.ref, index)
			let content = runtime.heap.decont(element)
			// A pair gives its key and its value to a format that asks
			// for more or less than one value.
			if directives != 1 && runtime.heap.isPair(content) && !Support.isTypeObject(runtime, content) {
				texts.append(try formatPair(&runtime, pieces, content))
			} else {
				try requireDirectives(&runtime, directives, supplied: 1)
				texts.append(try apply(&runtime, pieces, to: element))
			}
			index += 1
		}
		return runtime.heap.makeStr(texts.joined(separator: separator))
	}

	// MARK: The format

	// One directive: its flags, width, precision and conversion.
	struct Directive {
		var leftAligned = false
		var plusSign = false
		var spaceSign = false
		var zeroPadded = false
		var alternate = false
		var width = 0
		var precision: Int? = nil
		var conversion: Character = "s"
	}

	// A piece of a format: text as it is, or the place of the value.
	enum Piece {
		case text(String)
		case directive(Directive)
	}

	static func directiveCount(_ pieces: [Piece]) -> Int {
		var count = 0
		for piece in pieces {
			if case .directive = piece {
				count += 1
			}
		}
		return count
	}

	// A format has one directive for each value it is given.
	static func requireDirectives(_ runtime: inout Runtime, _ directives: Int, supplied: Int) throws(Raise) {
		if directives != supplied {
			throw runtime.raise(
				.adHoc,
				"Your printf-style directives specify \(directives) argument\(directives == 1 ? "" : "s"), but "
					+ "\(supplied) argument\(supplied == 1 ? " was" : "s were") supplied"
			)
		}
	}

	// The pieces of a format, which has one directive for each of the
	// `supplied` values; with nil the caller counts them itself.
	static func parse(_ runtime: inout Runtime, _ format: String, supplied: Int? = 1) throws(Raise) -> [Piece] {
		let characters = Array(format)
		var pieces: [Piece] = []
		var text = ""
		var directives = 0
		var position = 0
		while position < characters.count {
			let character = characters[position]
			position += 1
			guard character == "%" else {
				text.append(character)
				continue
			}
			let start = position - 1
			if position < characters.count && characters[position] == "%" {
				text.append("%")
				position += 1
				continue
			}
			var directive = Directive()
			flags: while position < characters.count {
				switch characters[position] {
				case "-":
					directive.leftAligned = true
				case "+":
					directive.plusSign = true
				case " ":
					directive.spaceSign = true
				case "0":
					directive.zeroPadded = true
				case "#":
					directive.alternate = true
				default:
					break flags
				}
				position += 1
			}
			while position < characters.count, let digit = characters[position].wholeNumberValue, characters[position].isASCII {
				directive.width = directive.width * 10 + digit
				position += 1
			}
			if position < characters.count && characters[position] == "." {
				position += 1
				var precision = 0
				while position < characters.count, let digit = characters[position].wholeNumberValue, characters[position].isASCII {
					precision = precision * 10 + digit
					position += 1
				}
				directive.precision = precision
			}
			guard position < characters.count else {
				throw runtime.raise(.adHoc, "'' is not valid in sprintf format sequence '\(String(characters[start...]))'")
			}
			let conversion = characters[position]
			position += 1
			let sequence = String(characters[start..<position])
			switch conversion {
			case "d", "i", "u", "o", "x", "X", "b", "B", "c", "s", "f", "F", "e", "E", "g", "G":
				directive.conversion = conversion
			case "*", "$", "v":
				throw runtime.raise(
					.notYetImplemented,
					"The sprintf format sequence '\(sequence)' not yet implemented. Sorry.",
					fields: [FaultField("feature", .string("The sprintf format sequence '\(sequence)'"))]
				)
			default:
				throw runtime.raise(.adHoc, "'\(conversion)' is not valid in sprintf format sequence '\(sequence)'")
			}
			if !text.isEmpty {
				pieces.append(.text(text))
				text = ""
			}
			pieces.append(.directive(directive))
			directives += 1
		}
		if !text.isEmpty {
			pieces.append(.text(text))
		}
		if let supplied {
			try requireDirectives(&runtime, directives, supplied: supplied)
		}
		return pieces
	}

	// The format with the value in the place of its directive. The value
	// lies in rooted memory.
	static func apply(_ runtime: inout Runtime, _ pieces: [Piece], to value: Value) throws(Raise) -> String {
		var result = ""
		for piece in pieces {
			switch piece {
			case .text(let text):
				result += text
			case .directive(let directive):
				result += try formatted(&runtime, value, directive)
			}
		}
		return result
	}

	// MARK: Directives

	static func formatted(_ runtime: inout Runtime, _ value: Value, _ directive: Directive) throws(Raise) -> String {
		switch directive.conversion {
		case "s":
			var text = try runtime.stringify(value)
			if let precision = directive.precision, text.count > precision {
				text = String(text.prefix(precision))
			}
			return padded(text, directive)
		case "c":
			let number = runtime.heap.plainInt(try NumberConversions.truncatedInteger(&runtime, try runtime.numify(value)))
			guard number.isInt, number.intValue >= 0, number.intValue <= 0x10FFFF,
				let scalar = Unicode.Scalar(UInt32(number.intValue))
			else {
				throw runtime.raise(.adHoc, "Codepoint out of range for sprintf directive '%c'")
			}
			return padded(String(Character(scalar)), directive)
		case "f", "F", "e", "E", "g", "G":
			let number = Ordering.double(&runtime, try runtime.numify(value))
			var spec = "%"
			if directive.leftAligned {
				spec += "-"
			}
			if directive.plusSign {
				spec += "+"
			}
			if directive.spaceSign {
				spec += " "
			}
			if directive.zeroPadded {
				spec += "0"
			}
			if directive.alternate {
				spec += "#"
			}
			if directive.width > 0 {
				spec += String(directive.width)
			}
			if let precision = directive.precision {
				spec += "." + String(precision)
			}
			spec.append(directive.conversion)
			return String(format: spec, number)
		default:
			return try integerText(&runtime, value, directive)
		}
	}

	// An integer directive: the value truncated to an integer, its digits
	// in the radix of the directive.
	static func integerText(_ runtime: inout Runtime, _ value: Value, _ directive: Directive) throws(Raise) -> String {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let number = runtime.heap.keep(runtime.heap.plainInt(try NumberConversions.truncatedInteger(&runtime, try runtime.numify(value))))
		let negative = runtime.intSign(number) < 0
		let radix: Int64
		switch directive.conversion {
		case "o":
			radix = 8
		case "x", "X":
			radix = 16
		case "b", "B":
			radix = 2
		default:
			radix = 10
		}
		var digits = digitsOf(&runtime, number, radix: radix)
		if directive.conversion == "X" {
			digits = digits.uppercased()
		}
		if let precision = directive.precision, digits.count < precision {
			digits = String(repeating: "0", count: precision - digits.count) + digits
		}
		var prefix = negative ? "-" : (directive.plusSign ? "+" : (directive.spaceSign ? " " : ""))
		if directive.alternate && digits != "0" {
			switch directive.conversion {
			case "x":
				prefix += "0x"
			case "X":
				prefix += "0X"
			case "b":
				prefix += "0b"
			case "B":
				prefix += "0B"
			case "o":
				if !digits.hasPrefix("0") {
					digits = "0" + digits
				}
			default:
				break
			}
		}
		let length = prefix.count + digits.count
		if directive.zeroPadded && !directive.leftAligned && directive.precision == nil && length < directive.width {
			return prefix + String(repeating: "0", count: directive.width - length) + digits
		}
		return padded(prefix + digits, directive)
	}

	// The digits of the magnitude of an integer in a radix, in lower case.
	static func digitsOf(_ runtime: inout Runtime, _ number: Value, radix: Int64) -> String {
		if number.isInt {
			return String(number.intValue.magnitude, radix: Int(radix))
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var rest = runtime.heap.keep(runtime.intAbsolute(number))
		var digits: [Character] = []
		let alphabet = Array("0123456789abcdef")
		while !runtime.intIsZero(rest) {
			let digit = runtime.heap.plainInt(runtime.intFloorRemainder(rest, .int(radix)))
			digits.append(alphabet[Int(digit.intValue)])
			rest = runtime.heap.keep(runtime.intFloorDivide(rest, .int(radix)))
		}
		return digits.isEmpty ? "0" : String(digits.reversed())
	}

	// Text widened to the width of the directive with spaces, on the left
	// unless the directive aligns it to the left.
	static func padded(_ text: String, _ directive: Directive) -> String {
		let missing = directive.width - text.count
		guard missing > 0 else {
			return text
		}
		let fill = String(repeating: " ", count: missing)
		return directive.leftAligned ? text + fill : fill + text
	}
}
