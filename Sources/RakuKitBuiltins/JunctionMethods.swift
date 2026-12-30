// What the library gives a junction: the methods of `Mu` it answers through
// each of its values, its identity, a call of a junction of code, and
// `Junction.new`.

import RakuKitCore

enum JunctionMethods {
	static let typeName = "Junction"

	// Installed after everything else, so that the native functions
	// registered before keep their numbers, and after the methods of `Mu`
	// the refusals stand in front of.
	static func install(into runtime: inout Runtime) {
		guard let type = runtime.findType(named: typeName) else {
			return
		}
		// What these give for a junction is what they give for each of
		// its values.
		runtime.refuseJunctions(inMethodNamed: "list")
		runtime.refuseJunctions(inMethodNamed: "hash")
		runtime.addMethod("WHICH", to: type, junctionWhich)
		runtime.addMethod("CALL-ME", to: type, junctionCall)
		runtime.addMethod("new", to: type, junctionNew)
	}

	// `.defined`, apart from the others so that the native functions
	// registered before it keep their numbers.
	static func installDefined(into runtime: inout Runtime) {
		guard let type = runtime.findType(named: typeName) else {
			return
		}
		runtime.addMethod("defined", to: type) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Support.expect(1, arguments, "defined", &runtime)
			return .bool(try isDefined(&runtime, arguments[0]))
		}
	}

	// Whether a junction is defined: each of its values is asked, and the
	// kind says how many have to be. The type object is not. The junction
	// lies in rooted memory.
	static func isDefined(_ runtime: inout Runtime, _ junction: Value) throws(Raise) -> Bool {
		guard let parts = runtime.junctionParts(junction) else {
			return false
		}
		let defined = runtime.symbols.intern("defined")
		let count = runtime.heap.listCount(parts.values.ref)
		var found = 0
		var index = 0
		while index < count {
			let value = runtime.listValue(parts.values.ref, index)
			let answer: Bool
			if runtime.heap.isJunction(value) {
				try runtime.requireNativeStack()
				answer = try isDefined(&runtime, value)
			} else {
				answer = try runtime.truth(of: runtime.callMethod(defined, on: value))
			}
			if answer {
				found += 1
			}
			index += 1
		}
		switch parts.kind {
		case .any:
			return found > 0
		case .all:
			return found == count
		case .one:
			return found == 1
		case .none:
			return found == 0
		}
	}

	// The names of the kinds, as a junction shows them.
	static func kindName(_ kind: JunctionKind) -> String {
		switch kind {
		case .any:
			return "any"
		case .all:
			return "all"
		case .one:
			return "one"
		case .none:
			return "none"
		}
	}

	// `.WHICH`: a junction is a value, the same as another of the same
	// kind whose values are the same in the same order. The type object
	// is told as every type object is.
	static func junctionWhich(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let which = runtime.symbols.intern("WHICH")
		guard let parts = runtime.junctionParts(arguments[0]) else {
			return try runtime.invoke(runtime.types.findMethod(which, in: .mu), arguments)
		}
		// The values stay reachable through the invocant.
		var texts: [String] = []
		var index = 0
		while index < runtime.heap.listCount(parts.values.ref) {
			let value = runtime.listValue(parts.values.ref, index)
			texts.append(try runtime.stringify(runtime.callMethod(which, on: value)))
			index += 1
		}
		let text = typeName + "|" + kindName(parts.kind) + "(" + texts.joined(separator: ", ") + ")"
		return ValueIdentity.makeObjAt(&runtime, text, isValue: true)
	}

	// A junction called with arguments: each of its values is called with
	// them, and the junction of the results, of the same kind, is the
	// result.
	static func junctionCall(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var rest: [Value] = []
		var index = 1
		while index < arguments.count {
			rest.append(arguments[index])
			index += 1
		}
		// The arguments passed by name are read before the first call:
		// what tells them belongs to the call in progress.
		var named: [(name: String, value: Value)] = []
		index = 0
		while index < runtime.namedArgumentCount(of: arguments) {
			named.append((name: runtime.namedArgumentName(at: index, of: arguments), value: runtime.namedArgumentValue(at: index, of: arguments)))
			index += 1
		}
		return try callEach(&runtime, arguments[0], rest, named)
	}

	// One call with the arguments of the junction's call.
	static func callOne(
		_ runtime: inout Runtime, _ callee: Value, _ arguments: [Value], _ named: [(name: String, value: Value)]
	) throws(Raise) -> Value {
		if named.isEmpty {
			return try runtime.call(callee, arguments)
		}
		return try runtime.call(callee, arguments, named: named)
	}

	// Calls each value of a junction with the arguments; a value that is
	// a junction again gives the junction of its own calls. The junction
	// and the arguments lie in rooted memory.
	static func callEach(
		_ runtime: inout Runtime, _ junction: Value, _ arguments: [Value], _ named: [(name: String, value: Value)] = []
	) throws(Raise) -> Value {
		guard let parts = runtime.junctionParts(junction) else {
			return try callOne(&runtime, runtime.heap.decont(junction), arguments, named)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var results: [Value] = []
		var index = 0
		while index < runtime.heap.listCount(parts.values.ref) {
			let value = runtime.listValue(parts.values.ref, index)
			let result: Value
			if runtime.heap.isJunction(value) {
				try runtime.requireNativeStack()
				result = try callEach(&runtime, value, arguments, named)
			} else {
				result = try callOne(&runtime, value, arguments, named)
			}
			results.append(runtime.heap.keep(runtime.heap.decont(result)))
			index += 1
		}
		let values = runtime.heap.keep(runtime.makeList(results))
		return runtime.makeJunction(parts.kind, of: values)
	}

	// `Junction.new(values, :type)` and `Junction.new(type, values)`: a
	// junction of the kind the name gives (`any`, `all`, `one`, `none`) of
	// the elements of the values, each as it is.
	static func junctionNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.refuseDerived(&runtime, arguments[0])
		let given = runtime.namedArgument("type", of: arguments)
		let name: Value
		let source: Value
		if arguments.count == 3 {
			name = arguments[1]
			source = arguments[2]
		} else if arguments.count == 2 && !given.isAbsent {
			name = given
			source = arguments[1]
		} else {
			var names: [String] = []
			var index = 1
			while index < arguments.count {
				let defined = !Support.isTypeObject(runtime, runtime.heap.decont(arguments[index]))
				names.append(runtime.typeName(of: arguments[index]) + (defined ? ":D" : ":U"))
				index += 1
			}
			throw runtime.raise(
				.multiNoMatch,
				"Cannot resolve caller new(Junction:U: \(names.joined(separator: ", "))); none of these signatures matches:\n"
					+ "    (Junction $:: \\values, Str :$type!, *%_)\n"
					+ "    (Junction $:: Str:D \\type, \\values, *%_)"
			)
		}
		let kind: JunctionKind
		switch try runtime.stringify(name) {
		case "any":
			kind = .any
		case "all":
			kind = .all
		case "one":
			kind = .one
		case "none":
			kind = .none
		default:
			throw runtime.raise(.adHoc, "Junction can only have 'any', 'all', 'none', 'one' type")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var content = runtime.heap.decont(source)
		if runtime.isSeq(content) || runtime.isRange(content) {
			content = runtime.heap.keep(try runtime.reify(content))
		}
		var elements: [Value] = []
		if runtime.heap.isList(content) && !Support.isTypeObject(runtime, content) {
			try runtime.refuseLazy(content, "Junction.new")
			var index = 0
			while index < runtime.heap.listCount(content.ref) {
				elements.append(runtime.heap.decont(runtime.listValue(content.ref, index)))
				index += 1
			}
		} else {
			elements.append(content)
		}
		let values = runtime.heap.keep(runtime.makeList(elements))
		return runtime.makeJunction(kind, of: values)
	}
}
