// The text forms of a list, an array, a map or a hash that holds itself:
// where the structure is its own element, at any depth, its name stands
// instead of its text, and the text of the structure gets the name in
// front. `.gist` and `.Str` write `(\Hash_4711 = {a => Hash_4711})`,
// `.raku` the code that makes the same structure,
// `((my %Hash_4711) = {:a(%Hash_4711)})`. The row of the structures being
// written is the runtime's (`Runtime.beginWriting`).

import RakuKitCore

enum SelfReferenceForms {
	/// The form being written.
	enum Form {
		case gist, str, raku
	}

	/// Writes a structure through `text`, which writes its elements.
	///
	/// - Parameters:
	///   - object: The structure, held by the caller for the call.
	///   - form: The form `text` writes.
	///   - text: Writes the structure as if it held nothing of itself.
	/// - Returns: The text, with the name of the structure in front when
	///   it is its own element; only the name when the structure is
	///   being written already, further out.
	/// - Throws: ``Raise`` when `text` fails, and when structures are
	///   nested deeper than the native stack has room for. This is where
	///   the `.raku` form asks: it goes from structure to structure
	///   without a method call.
	static func write(
		_ runtime: inout Runtime, _ object: Value, _ form: Form, _ text: (inout Runtime) throws(Raise) -> String
	) throws(Raise) -> String {
		// Before the row is changed: nothing has to be undone.
		try runtime.requireNativeStack()
		guard runtime.beginWriting(object) else {
			return inPlace(&runtime, object, form)
		}
		let body: String
		do throws(Raise) {
			body = try text(&runtime)
		} catch {
			_ = runtime.endWriting(object)
			throw error
		}
		guard runtime.endWriting(object) else {
			return body
		}
		let name = shownName(&runtime, object, form)
		switch form {
		case .gist, .str:
			return "(\\" + name + " = " + body + ")"
		case .raku:
			return "((my " + sigil(runtime, object) + name + ") = " + body + ")"
		}
	}

	// What stands where a structure is its own element.
	static func inPlace(_ runtime: inout Runtime, _ object: Value, _ form: Form) -> String {
		let name = shownName(&runtime, object, form)
		return form == .raku ? sigil(runtime, object) + name : name
	}

	// The name of a structure. That of a hash with types of its own for
	// keys or values has them in `.gist` and `.Str`
	// (`Hash[Any,Any]_4711`), and not in `.raku`, where it is the name of
	// a variable.
	static func shownName(_ runtime: inout Runtime, _ object: Value, _ form: Form) -> String {
		let plain = runtime.selfReferenceName(of: object)
		let content = runtime.heap.decont(object)
		guard runtime.heap.isHash(content) else {
			return plain
		}
		let number = String(plain.dropFirst(runtime.typeName(of: content).count))
		if form == .raku {
			return runtime.isObjectHash(content.ref) ? "Hash" + number : plain
		}
		guard let typed = runtime.typedContainerObject(of: content) else {
			return plain
		}
		return runtime.typeName(of: typed) + number
	}

	// The sigil of the variable the `.raku` form declares for the structure.
	static func sigil(_ runtime: borrowing Runtime, _ object: Value) -> String {
		runtime.heap.isHash(runtime.heap.decont(object)) ? "%" : "@"
	}
}
