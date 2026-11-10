// Printing: the routines `say` and `print`, and the method `say`.

import RakuKitCore

enum Output {
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("say", sayRoutine)
		runtime.registerRoutine("print", printRoutine)
		runtime.addMethod("say", to: .mu, muSay)
	}

	// `say`: the `.gist` of every argument, joined without a separator,
	// and a line end. The text is assembled first and written once, so a
	// failing `.gist` prints nothing.
	static func sayRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var text = ""
		var index = 0
		while index < arguments.count {
			text += try TextForms.gist(&runtime, arguments[index])
			index += 1
		}
		runtime.write(text + "\n", to: .standardOutput)
		return .bool(true)
	}

	// `print`: the `.Str` of every argument, joined without a separator.
	static func printRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var text = ""
		var index = 0
		while index < arguments.count {
			text += try runtime.stringify(arguments[index])
			index += 1
		}
		runtime.write(text, to: .standardOutput)
		return .bool(true)
	}

	// `.say` prints the `.gist` of the invocant and a line end.
	static func muSay(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let text = try TextForms.gist(&runtime, arguments[0])
		runtime.write(text + "\n", to: .standardOutput)
		return .bool(true)
	}
}
