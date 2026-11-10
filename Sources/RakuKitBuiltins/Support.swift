// Helpers shared by the built-ins: argument checks, type objects and the
// warnings the language prints for undefined values.

import RakuKitCore

enum Support {
	/// Checks the argument count of a routine with a fixed arity.
	static func expect(_ count: Int, _ arguments: Arguments, _ name: String, _ runtime: inout Runtime) throws(Raise) {
		if arguments.count != count {
			throw runtime.fail(.wrongArgumentCount, "\(name) takes \(count) arguments, but got \(arguments.count)")
		}
	}

	/// True for a type object (`Int`, `Any`, `Nil`); `false` for every
	/// defined value and for a container.
	static func isTypeObject(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		value.isObject && runtime.heap.header(of: value.ref).isTypeObject
	}

	/// True for `Nil`.
	static func isNil(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		value == runtime.nilValue
	}

	/// Writes one warning line to the standard error.
	///
	/// The location line that follows a warning in the language needs the
	/// position of the running instruction, which native code cannot read
	/// yet; only the text is written.
	static func warn(_ runtime: borrowing Runtime, _ text: String) {
		runtime.warn(text)
	}

	/// The warning for a type object used as a string.
	static func warnUndefinedString(_ runtime: borrowing Runtime, _ value: Value) {
		warn(
			runtime,
			"Use of uninitialized value of type \(runtime.typeName(of: value)) in string context.\n"
				+ "Methods .^name, .raku, .gist, or .say can be used to stringify it to something meaningful."
		)
	}

	/// The warning for a type object used as a number.
	static func warnUndefinedNumeric(_ runtime: borrowing Runtime, _ value: Value) {
		warn(runtime, "Use of uninitialized value of type \(runtime.typeName(of: value)) in numeric context")
	}

	/// The text a type object shows in `.gist`: its name in parentheses.
	static func typeObjectGist(_ runtime: borrowing Runtime, _ value: Value) -> String {
		"(\(runtime.typeName(of: value)))"
	}
}
