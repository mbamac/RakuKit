// The code generator: the text of a signature.
//
// A parameter is put into words once, when its signature is compiled: the
// text goes into the description of the parameter (`ParameterInfo.shown`),
// and the runtime joins the texts of a signature's parameters wherever a
// signature is shown, in a message or as a value. This file holds how a
// parameter is worded.
//
// Two things are left to the runtime (`Runtime.parameterText`), because the
// text of the parameter alone does not say them. A type written `Any` or
// `Mu` in front of a scalar is left out here, like the type of a parameter
// written without one: which of the two a signature names depends on what
// the signature belongs to, and the description has the type. And the
// signature behind a parameter, which has a description of its own, is put
// in front of the condition and the default value there.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// MARK: The text of a signature

	// The text of a parameter in the pieces it is put together from, in
	// their order.
	struct ParameterWording {
		// `::T `, with the space, or nothing.
		var capture = ""
		// The type, `Int:D`; empty for a parameter without one.
		var type = ""
		// The names with the sigil and the marks around them, and the
		// traits: `*@a`, `:x(:$y)!`, `$z? is raw`.
		var name = ""
		// ` where { ... }`, for any condition, and ` = 3`.
		var tail = ""

		// Everything in front of the place of a signature behind the
		// parameter. A type that is left out leaves its space behind a
		// captured name.
		var front: String {
			if type.isEmpty {
				return capture + (capture.isEmpty ? "" : " ") + name
			}
			return capture + type + " " + name
		}
	}

	// The text of a parameter as its description keeps it; see the head
	// of the file. Which type a signature leaves out is decided where it
	// is shown.
	func parameterGist(_ parameter: Parameter) -> String {
		if let literal = literalParameterText(parameter) {
			return literal
		}
		let wording = parameterWording(parameter)
		return wording.front + wording.tail
	}

	// A signature as messages about a call show it while a program is
	// compiled: `(Int $x, $y?)`. A routine declared without one takes
	// nothing.
	func signatureGist(_ signature: Signature?) -> String {
		"(" + signatureWording(signature, leavesOut: "Any", asGist: true) + ")"
	}

	// The parameters of a signature, separated. `leavesOut` is the type
	// that is not named, `Any` for a routine and `Mu` behind a parameter.
	// `asGist` shows a type alone without the sigil of the scalar that
	// has no name.
	private func signatureWording(_ signature: Signature?, leavesOut: String, asGist: Bool) -> String {
		var text = ""
		for (index, parameter) in (signature?.parameters ?? []).enumerated() {
			if index == signature?.multiInvocantCount {
				text += ";; "
			} else if index > 0 {
				text += ", "
			}
			if let literal = literalParameterText(parameter) {
				text += literal
				continue
			}
			var wording = parameterWording(parameter)
			if wording.type.isEmpty, CodeGenerator.canNameItsType(parameter) {
				// Without a type written, a parameter of a routine takes
				// `Any`, at any depth.
				let taken = parameter.type?.name.text ?? "Any"
				if taken != leavesOut {
					wording.type = taken
				}
			}
			var one = wording.front
			if let code = parameter.codeSignature?.signature {
				one += ":(" + signatureWording(code, leavesOut: "Mu", asGist: false) + ")"
			} else if let inner = parameter.subSignature {
				one += " (" + signatureWording(inner, leavesOut: "Mu", asGist: false) + ")"
			}
			one += wording.tail
			if asGist, wording.tail.isEmpty, wording.name == "$", let last = wording.type.last, last.isLetter || last.isNumber {
				one = String(one.dropLast(2))
			}
			text += one
		}
		return text
	}

	// Whether a signature may name the type `Any` or `Mu` of a parameter:
	// one that takes a single value and has no other type.
	private static func canNameItsType(_ parameter: Parameter) -> Bool {
		switch parameter.kind {
		case .positional, .named:
			break
		case .slurpy where isScalarStar(parameter):
			break
		case .slurpy, .capture:
			return false
		}
		return sigil(of: parameter) == .scalar
	}

	// What the variable of a parameter, or what is written in its place,
	// asks for. Square brackets ask for something positional.
	private static func sigil(of parameter: Parameter) -> Sigil {
		parameter.variable?.sigil ?? parameter.anonymousSigil ?? (parameter.subSignatureInBrackets ? .array : .scalar)
	}

	// The text of a parameter that is a value and nothing else (`f(0)`):
	// the value. Nil for any other, one that has more to say about the
	// argument than that value included.
	private func literalParameterText(_ parameter: Parameter) -> String? {
		guard parameter.isLiteral, parameter.constraints.count == 1, let value = parameter.constraints.first?.expression,
			parameter.variable == nil, parameter.traits.allSatisfy({ $0 == .readonly }), parameter.shape.isEmpty,
			parameter.subSignature == nil, parameter.defaultValue == nil
		else {
			return nil
		}
		return CodeGenerator.valueText(value) ?? source.text(in: value.range)
	}

	private func parameterWording(_ parameter: Parameter) -> ParameterWording {
		var wording = ParameterWording()
		if let capture = parameter.typeCapture {
			wording.capture = "::" + capture.name.text + " "
		}
		let sigil = CodeGenerator.sigil(of: parameter)
		if let type = parameter.type {
			let text = CodeGenerator.typeText(type)
			if sigil != .scalar || (text != "Any" && text != "Mu") {
				wording.type = text
			}
		} else if !parameter.isLiteral, let first = parameter.constraints.first, case .termName(let name) = first.expression.kind,
			name.text == "True" || name.text == "False"
		{
			// `True $x`: the parameter has the type of the value.
			wording.type = "Bool"
		}

		// The name with its sigil; the sigil alone without a name. `$!` is
		// a variable of its own, and a parameter of that name has none.
		var variable = parameter.variable?.text ?? sigil.rawValue
		var bareName = parameter.variable?.name ?? ""
		if bareName == "!" && parameter.variable?.twigil == nil {
			variable = sigil.rawValue
			bareName = ""
		}
		if let sigilless = parameter.sigilless, !sigilless.name.isEmpty {
			variable = "\\" + sigilless.name
			bareName = sigilless.name
		}
		switch parameter.kind {
		case .slurpy where !CodeGenerator.isScalarStar(parameter):
			if case .slurpy(let slurpy) = parameter.kind {
				wording.name = slurpy.rawValue + (parameter.sigilless?.name ?? variable)
			}
		case .positional, .slurpy:
			wording.name = variable
			if parameter.isOptional && parameter.defaultValue == nil {
				wording.name += "?"
			}
		case .named(let names):
			// `:$y` when the name is the variable's, `:y($z)` otherwise,
			// one layer per name.
			var inner = variable
			if names.isEmpty {
				// Passed by a name nobody can write: `:$`.
				inner = ":" + variable
			}
			for (index, name) in names.reversed().enumerated() {
				if index == 0 && !bareName.isEmpty && bareName == name {
					inner = ":" + inner
				} else {
					inner = ":\(name)(\(inner))"
				}
			}
			wording.name = inner
			if !parameter.isOptional {
				wording.name += "!"
			}
		case .capture:
			wording.name = "|" + (parameter.sigilless?.name ?? "")
		}
		if parameter.traits.contains(.rw) {
			wording.name += " is rw"
		} else if parameter.traits.contains(.copy) {
			wording.name += " is copy"
		}
		// A name without a sigil and a capture bind that way as they are.
		if parameter.traits.contains(.raw), parameter.kind != .capture, parameter.sigilless?.name.isEmpty ?? true {
			wording.name += " is raw"
		}

		if !parameter.constraints.isEmpty || !parameter.shape.isEmpty {
			wording.tail = " where { ... }"
		}
		if let value = parameter.defaultValue {
			wording.tail += " = " + CodeGenerator.defaultText(value)
		}
		return wording
	}

	// A type as signatures name it: as it is written, without the mark
	// `:_`, which asks for nothing.
	static func typeText(_ type: TypeConstraint) -> String {
		var text = type.name.text + (type.arguments?.text ?? "")
		if let definedness = type.definedness, definedness != .any {
			text += ":" + definedness.rawValue
		}
		if let source = type.coercionSource {
			text += "(" + typeText(source) + ")"
		}
		return text
	}

	// A default value: a value written out and the name of a type as they
	// are; for anything that has to be computed, the code that does it.
	private static func defaultText(_ value: Expr) -> String {
		switch value.kind {
		case .integer, .decimal, .floating, .string, .wordList:
			return valueText(value) ?? "Code.new"
		case .typeName(let name):
			return name.text
		case .termName(let name) where name.text == "Nil":
			return name.text
		case .termName(let name) where name.text == "True" || name.text == "False":
			return valueText(value) ?? name.text
		default:
			return "Code.new"
		}
	}

	// MARK: Values

	// A value written out in a signature, as `.raku` shows the value: a
	// number, a string, a truth value. Nil for an expression that is
	// none of these.
	static func valueText(_ value: Expr) -> String? {
		switch value.kind {
		case .integer(let literal):
			if let number = literal.value {
				return String(number)
			}
			// Too long for a machine word.
			return literal.radix == 10 ? literal.digits : nil
		case .decimal(let literal):
			var fraction = Substring(literal.fractionDigits)
			while fraction.count > 1, fraction.last == "0" {
				fraction = fraction.dropLast()
			}
			var whole = Substring(literal.integerDigits)
			while whole.count > 1, whole.first == "0" {
				whole = whole.dropFirst()
			}
			return (whole.isEmpty ? "0" : String(whole)) + "." + (fraction.isEmpty ? "0" : String(fraction))
		case .floating(let literal):
			return floatingText(literal.value)
		case .string(let text):
			return stringText(text)
		case .termName(let name) where name.text == "True" || name.text == "False":
			return "Bool::" + name.text
		case .prefix(let reference, let operand):
			guard reference.symbol == "-", let text = valueText(operand) else {
				return nil
			}
			return "-" + text
		case .wordList(let list):
			guard list.words.count == 1, let word = list.words.first, let number = list.number else {
				return nil
			}
			switch number {
			case .rational:
				return rationalText(word)
			case .complex:
				return "<" + word + ">"
			}
		default:
			return nil
		}
	}

	// The shortest digits that read back as the number, always with an
	// exponent, which tells it from a fraction: `1e0`, `1.5e0`, `1e-05`.
	private static func floatingText(_ number: Double) -> String {
		if number.isNaN {
			return "NaN"
		}
		if number.isInfinite {
			return number < 0 ? "-Inf" : "Inf"
		}
		var text = number.description
		if text.contains("e") {
			return text
		}
		if text.hasSuffix(".0") {
			text.removeLast(2)
		}
		return text + "e0"
	}

	// A fraction written `1/2`: as a decimal when it ends, `<1/3>` when it
	// does not.
	private static func rationalText(_ word: String) -> String {
		let parts = word.split(separator: "/")
		guard parts.count == 2, let written = Int(parts[0]), let divisor = Int(parts[1]), divisor > 0,
			written.magnitude < 1 << 31, divisor < 1 << 31
		else {
			return "<" + word + ">"
		}
		// In lowest terms.
		var (greater, smaller) = (Int(written.magnitude), divisor)
		while smaller != 0 {
			(greater, smaller) = (smaller, greater % smaller)
		}
		let numerator = Int(written.magnitude) / greater
		let denominator = divisor / greater
		var rest = numerator % denominator
		var digits = ""
		// A denominator of 31 bits is a product of at most 30 twos and
		// fives when the decimal ends, which bounds its digits.
		while rest != 0 && digits.count <= 30 {
			rest *= 10
			digits += String(rest / denominator)
			rest %= denominator
		}
		let sign = written < 0 ? "-" : ""
		if rest != 0 {
			return "<\(sign)\(numerator)/\(denominator)>"
		}
		return "\(sign)\(numerator / denominator)." + (digits.isEmpty ? "0" : digits)
	}

	// A string between double quotes, with what the quotes would read as
	// something else escaped.
	private static func stringText(_ text: String) -> String {
		var result = "\""
		for scalar in text.unicodeScalars {
			switch scalar {
			case "\\", "\"", "$", "@", "%", "&", "{":
				result += "\\"
				result.unicodeScalars.append(scalar)
			case "\n":
				result += "\\n"
			case "\t":
				result += "\\t"
			case "\r":
				result += "\\r"
			case "\0":
				result += "\\0"
			default:
				if scalar.properties.generalCategory == .control {
					result += "\\x[" + String(scalar.value, radix: 16, uppercase: true) + "]"
				} else {
					result.unicodeScalars.append(scalar)
				}
			}
		}
		return result + "\""
	}
}
