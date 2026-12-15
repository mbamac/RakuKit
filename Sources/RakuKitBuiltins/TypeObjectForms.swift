// The text forms of type objects whose types have forms of their own that
// read an instance: the `.raku` of `Regex` is its `.gist`, and the `.gist`
// of `Backtrace::Frame` is its `.Str`.
// A type object shows as every type object does: its name in parentheses
// as `.gist`, its name as `.raku`, and as `.Str` the empty string with a
// warning. An instance goes on to the form the type had.

import RakuKitCore

enum TypeObjectForms {
	// What each form gives a type object.
	enum Form {
		case gist, str, raku
	}

	// The types by name, with the forms to put in front of theirs.
	static let table: [(type: String, forms: [(method: String, form: Form)])] = [
		("Regex", [("raku", .raku)]),
		("Backtrace::Frame", [("gist", .gist)]),
	]

	// Installed last, after the forms it stands in front of.
	static func install(into runtime: inout Runtime) {
		for entry in table {
			guard let type = runtime.findType(named: entry.type) else {
				continue
			}
			for (method, form) in entry.forms {
				let original = runtime.types.findMethod(runtime.symbols.intern(method), in: type)
				guard original.isPresent else {
					continue
				}
				runtime.addMethod(method, to: type) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
					let invocant = runtime.heap.decont(arguments[0])
					guard Support.isTypeObject(runtime, invocant) else {
						return try runtime.invoke(original, arguments)
					}
					switch form {
					case .gist:
						return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
					case .str:
						return try TextForms.undefinedStr(&runtime, invocant)
					case .raku:
						return runtime.heap.makeStr(runtime.typeName(of: invocant))
					}
				}
			}
		}
	}
}
