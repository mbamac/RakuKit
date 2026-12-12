// `.gist`, `.raku` and `.Str` of a `Range`: the ends with the operator
// between them, and the values the range holds.

import RakuKitCore

enum RangeForms {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("gist", to: .range, rangeGist)
		runtime.addMethod("raku", to: .range, rangeRaku)
		runtime.addMethod("Str", to: .range, rangeStr)
	}

	/// The text that makes the range when it is read as a program: the ends
	/// around `..`, with `^` on the side of an end that is left out
	/// (`1^..^3`, `"a".."e"`, `0..^5.5`). A range of integers from 0 that
	/// leaves out its upper end shows as `^3`; a missing end shows as `Inf`
	/// or `-Inf`.
	static func text(_ runtime: inout Runtime, _ range: ObjRef) throws(Raise) -> String {
		let flags = runtime.rangeFlags(range)
		let min = runtime.rangeLowerEnd(range)
		let max = runtime.rangeUpperEnd(range)
		let isInt = runtime.heap.isInteger(min) && runtime.heap.isInteger(max)
		if isInt && min == .int(0) && !flags.contains(.excludesMin) && flags.contains(.excludesMax) {
			return "^" + (try endText(&runtime, max))
		}
		let lower = try endText(&runtime, min)
		let upper = try endText(&runtime, max)
		return joined(flags, lower, upper)
	}

	// The `.raku` of one end; an `Int` that fits 64 bits needs no call.
	static func endText(_ runtime: inout Runtime, _ end: Value) throws(Raise) -> String {
		if end.isInt {
			return String(end.intValue)
		}
		return try runtime.stringify(runtime.callMethod(runtime.symbols.intern("raku"), on: end))
	}

	// The two ends around the operator, with the ends it leaves out.
	static func joined(_ flags: RangeFlags, _ lower: String, _ upper: String) -> String {
		var text = lower
		if flags.contains(.excludesMin) {
			text += "^"
		}
		text += ".."
		if flags.contains(.excludesMax) {
			text += "^"
		}
		return text + upper
	}

	// The forms of anything that is not a range of the core, a type object
	// included, are those of `Mu`.

	// `.gist`: the text that makes the range, as `.raku` shows it.
	static func rangeGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isRange(invocant) else {
			return try TextForms.muGist(&runtime, arguments)
		}
		return runtime.heap.makeStr(try text(&runtime, invocant.ref))
	}

	// `.raku`: the text that makes the range.
	static func rangeRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isRange(invocant) else {
			return try StringMethods.muRaku(&runtime, arguments)
		}
		return runtime.heap.makeStr(try text(&runtime, invocant.ref))
	}

	// `.Str`: the texts of the values of the range, separated by a space. A
	// range without an end cannot list them; it shows its ends with a `*`
	// for each missing one (`1..*`, `*..^5`, `*..*`).
	static func rangeStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isRange(invocant) else {
			return try TextForms.muStr(&runtime, arguments)
		}
		let flags = runtime.rangeFlags(invocant.ref)
		let min = runtime.rangeLowerEnd(invocant.ref)
		let max = runtime.rangeUpperEnd(invocant.ref)
		let noLower = min.isNum && min.numValue == -.infinity
		let noUpper = max.isNum && max.numValue == .infinity
		if noLower || noUpper {
			var lower = "*"
			if !noLower {
				lower = try runtime.stringify(min)
			}
			var upper = "*"
			if !noUpper {
				upper = try runtime.stringify(max)
			}
			return runtime.heap.makeStr(joined(flags, lower, upper))
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = try runtime.heap.keep(runtime.reify(invocant))
		var parts: [String] = []
		var index = 0
		while index < runtime.heap.listCount(list.ref) {
			let element = runtime.listValue(list.ref, index)
			if element.isInt {
				parts.append(String(element.intValue))
			} else {
				parts.append(try runtime.stringify(element))
			}
			index += 1
		}
		return runtime.heap.makeStr(parts.joined(separator: " "))
	}
}
