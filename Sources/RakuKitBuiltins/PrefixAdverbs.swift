// Arguments passed by name to the routines of the tight prefix operators.
// An adverb written after a subscript under such a prefix belongs to the
// prefix (`!%h<a>:exists` is `prefix:<!>(%h<a>, :exists)`), and no
// candidate of these routines takes a named argument: the call matches
// none, as in a routine written in the language. `!` with `:exists` alone
// has a candidate of its own that explains the mistake.
//
// The routines are those of the core and of this library; each is wrapped
// once, and a call without named arguments goes straight on to it.

import RakuKitCore

enum PrefixAdverbs {
	// Each routine with the candidates the failure lists.
	static let candidates: [(name: String, signatures: [String])] = [
		("prefix:<!>", ["(Bool:D $a)", "(Bool:U --> Bool::True)", "(Mu \\a)", "(Mu \\a, :$exists!)"]),
		("prefix:<?>", ["(Bool:D $a)", "(Bool:U --> Bool::False)", "(Mu \\a)"]),
		("prefix:<->", [
			"(\\a)", "(Real:D $a)", "(Int:D \\a --> Int:D)", "(int $a --> int)", "(uint $a --> int)",
			"(Num:D $a --> Num:D)", "(num $a --> num)", "(Rat:D $a --> Rat:D)", "(FatRat:D $a --> FatRat:D)",
			"(Complex:D $a --> Complex:D)", "(Duration:D $a --> Duration:D)",
		]),
		("prefix:<+>", ["(\\a)"]),
		("prefix:<~>", ["(\\a)", "(int $a)", "(num $a)", "(Str:D $a --> Str:D)", "(str $a --> str)"]),
		("prefix:<|>", ["(\\x --> Slip:D)"]),
		("prefix:<^>", ["(Int:D $max)", "($max)"]),
	]

	// Installed last, so that the native functions registered before keep
	// their numbers; this registers none.
	static func install(into runtime: inout Runtime) {
		for entry in candidates {
			guard let id = runtime.findRoutine(entry.name) else {
				continue
			}
			let original = runtime.natives.function(id)
			let name = entry.name
			let signatures = entry.signatures
			runtime.natives.replace(id) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				if runtime.namedArgumentCount(of: arguments) == 0 {
					return try original(&runtime, arguments)
				}
				throw refusal(&runtime, arguments, name, signatures)
			}
		}
	}

	// The failure of a call with arguments passed by name.
	static func refusal(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String, _ signatures: [String]) -> Raise {
		let namedCount = runtime.namedArgumentCount(of: arguments)
		if name == "prefix:<!>" && namedCount == 1 && runtime.namedArgumentName(at: 0, of: arguments) == "exists" {
			return runtime.raise(.adHoc, "Precedence issue with ! and :exists, perhaps you meant :!exists?")
		}
		var shown: [String] = []
		var index = 0
		while index < arguments.count {
			let content = runtime.heap.decont(arguments[index])
			shown.append("\(runtime.typeName(of: content)):\(runtime.heap.isDefined(content) ? "D" : "U")")
			index += 1
		}
		index = 0
		while index < namedCount {
			shown.append(":" + runtime.namedArgumentName(at: index, of: arguments))
			index += 1
		}
		let lines = signatures.map { "    " + $0 }.joined(separator: "\n")
		return runtime.raise(
			.multiNoMatch,
			"Cannot resolve caller \(name)(\(shown.joined(separator: ", "))); none of these signatures matches:\n" + lines)
	}
}
