// The routines that look at the variable an argument is, not at its value:
// `VAR`, which gives the variable itself, and `dd`, which writes the values
// of its arguments for whoever is looking for a mistake, each with the name
// of the variable it came from.

import RakuKitCore

enum VariableForms {
	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("VAR", variable)
		runtime.declareSignature(of: "VAR", RoutineSignature("(Mu \\x)", required: 1, most: 1))
		runtime.registerRoutine("dd", dump)
	}

	// `VAR($x)`: what `$x.VAR` gives.
	static func variable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "VAR", &runtime)
		guard let routine = runtime.findRoutine(Runtime.variableObjectRoutineName) else {
			return arguments[0]
		}
		return try runtime.callNative(routine, [arguments[0]])
	}

	// `dd(…)`: every positional argument on a line of its own on the
	// standard error, as `.raku` shows it, behind the name of the variable
	// it is: `$x = 5`. Without positional arguments the named ones, as
	// pairs in the order of their names. The result is `Nil`.
	static func dump(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var index = 0
		while index < arguments.count {
			let front = try variableText(&runtime, arguments[index])
			let shown = try runtime.stringify(runtime.itemForm(of: arguments[index]))
			runtime.write(front + shown + "\n", to: .standardError)
			index += 1
		}
		guard arguments.count == 0 else {
			return runtime.nilValue
		}
		var named: [(name: String, value: Value)] = []
		index = 0
		while index < runtime.namedArgumentCount(of: arguments) {
			let name = runtime.namedArgumentName(at: index, of: arguments)
			named.append((name: name, value: runtime.namedArgumentValue(at: index, of: arguments)))
			index += 1
		}
		named.sort { ListOrdering.compareText($0.name, $1.name) < 0 }
		for argument in named {
			let content = runtime.heap.decont(argument.value)
			let held = ObjectForms.isHeld(runtime, argument.value)
			let shown = try ObjectForms.entryText(&runtime, argument.name, content, itemized: held)
			runtime.write(shown + "\n", to: .standardError)
		}
		return runtime.nilValue
	}

	// What `dd` writes in front of a value: the type the variable was
	// declared with and its name (`Int $i = `), or whose element it is
	// (`element of @a = `). Nothing for a value that is no variable, a
	// parameter that cannot be assigned to among them, and for a variable
	// of a native type, which stands for its value.
	static func variableText(_ runtime: inout Runtime, _ argument: Value) throws(Raise) -> String {
		guard argument.isPlainContainer, runtime.heap.typeID(of: argument) == .scalar else {
			return ""
		}
		let descriptor = runtime.heap.field(argument.ref, ScalarLayout.descriptor).ref
		let flags = DescriptorFlags(rawValue: runtime.heap.aux(of: descriptor))
		guard flags.contains(.rw), !SignatureIntrospection.isNativeVariable(runtime, argument) else {
			return ""
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		// The variable as an object, which answers for itself.
		let variable = Value.object(argument.ref)
		var name = try runtime.stringify(runtime.callMethod(runtime.symbols.intern("name"), on: variable))
		guard !name.isEmpty else {
			return ""
		}
		// An element has the name of the array or the hash it lies in.
		if (name.hasPrefix("@") || name.hasPrefix("%")) && !runtime.heap.isIterable(runtime.heap.decont(argument)) {
			name = "element of " + name
		}
		let type = runtime.heap.keep(try runtime.callMethod(runtime.symbols.intern("of"), on: variable))
		if Support.isMuTypeObject(runtime, type) {
			return name + " = "
		}
		return try ObjectForms.rakuText(&runtime, type, itemized: false) + " " + name + " = "
	}
}
