// The text forms of `Complex`. `.gist` is the one of `Cool`, which gives
// what `.Str` does.

import RakuKitCore

enum ComplexForms {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("Str", to: .complex, complexStr)
		runtime.addMethod("raku", to: .complex, complexRaku)
	}

	/// The text of a complex number: both parts as `Num`s, the imaginary
	/// one always with a sign and followed by `i`, or by `\i` where the
	/// letter would run into the word `Inf` or `NaN`: `1+2i`, `-0-0i`,
	/// `0+Inf\i`.
	static func text(_ number: ComplexNumber) -> String {
		let imaginary = NumText.format(number.im)
		let sign = imaginary.hasPrefix("-") ? "" : "+"
		return NumText.format(number.re) + sign + imaginary + (number.im.isFinite ? "i" : "\\i")
	}

	/// The number as a program writes it: `<1+2i>`.
	static func raku(_ number: ComplexNumber) -> String {
		"<" + text(number) + ">"
	}

	static func complexStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.heap.isComplex(invocant) else {
			return try TextForms.undefinedStr(&runtime, invocant)
		}
		return runtime.heap.makeStr(text(runtime.heap.complexParts(of: invocant)))
	}

	static func complexRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.heap.isComplex(invocant) else {
			return runtime.heap.makeStr(runtime.typeName(of: invocant))
		}
		return runtime.heap.makeStr(raku(runtime.heap.complexParts(of: invocant)))
	}
}
