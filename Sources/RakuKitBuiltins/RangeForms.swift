// `.gist`, `.raku` and `.Str` of a `Range`: the ends with the operator
// between them, and the numbers the range holds.

import RakuKitCore

enum RangeForms {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("gist", to: .range, rangeGist)
		runtime.addMethod("raku", to: .range, rangeRaku)
		runtime.addMethod("Str", to: .range, rangeStr)
	}

	/// The text that makes the range when it is read as a program: the ends
	/// around `..`, with `^` on the side of an end that is left out
	/// (`1^..^3`). A range from 0 that leaves out its upper end shows as
	/// `^3`; a range without an upper end has `Inf` there.
	static func text(_ runtime: borrowing Runtime, _ range: ObjRef) -> String {
		let flags = runtime.rangeFlags(range)
		let min = runtime.heap.field(range, RangeLayout.min)
		let max = runtime.heap.field(range, RangeLayout.max)
		guard max.isInt else {
			return joined(runtime, range, upper: "Inf")
		}
		let isFromZero = min.isInt && min.intValue == 0 && !flags.contains(.excludesMin)
		if isFromZero && flags.contains(.excludesMax) {
			return "^" + String(max.intValue)
		}
		return joined(runtime, range, upper: String(max.intValue))
	}

	// The lower end of a range, the operator with the ends it leaves out,
	// and the given text of the upper end.
	static func joined(_ runtime: borrowing Runtime, _ range: ObjRef, upper: String) -> String {
		let flags = runtime.rangeFlags(range)
		let min = runtime.heap.field(range, RangeLayout.min)
		var text = min.isInt ? String(min.intValue) : "0"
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
		return runtime.heap.makeStr(text(runtime, invocant.ref))
	}

	// `.raku`: the text that makes the range.
	static func rangeRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isRange(invocant) else {
			return try StringMethods.muRaku(&runtime, arguments)
		}
		return runtime.heap.makeStr(text(runtime, invocant.ref))
	}

	// `.Str`: the numbers of the range, separated by a space. A range
	// without an upper end cannot list them; it shows its lower end and a
	// `*` in place of the upper one.
	static func rangeStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isRange(invocant) else {
			return try TextForms.muStr(&runtime, arguments)
		}
		if runtime.rangeLast(invocant.ref) == nil {
			return runtime.heap.makeStr(joined(runtime, invocant.ref, upper: "*"))
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = try runtime.heap.keep(runtime.reify(invocant))
		var parts: [String] = []
		var index = 0
		while index < runtime.heap.listCount(list.ref) {
			parts.append(String(runtime.listValue(list.ref, index).intValue))
			index += 1
		}
		return runtime.heap.makeStr(parts.joined(separator: " "))
	}
}
