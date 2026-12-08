// Junctions, as far as a value can be matched against one.
//
// A `Junction` is several values that stand where one is expected: `any`,
// `all`, `one` or `none` of them. What is here covers a junction on the
// right side of a smartmatch (`$x ~~ Int|Str`, `where Any:U|Cool`,
// `$_ ~~ @types.any`), a junction asked for its truth, and its text. A
// junction handed to a routine as an argument is not taken apart into one
// call for each of its values: the type is derived from `Mu` alone, so a
// parameter that asks for `Any`, as every parameter without a type does,
// refuses it instead of treating the junction as a value.

// The fields of a `Junction`.
enum JunctionLayout {
	// Which kind it is: the raw value of `JunctionKind`.
	static let kind = 0
	// The values, a `List`.
	static let values = 1
	static let fieldCount = 2
}

enum JunctionKind: Int64 {
	case any
	case all
	case one
	case none

	var name: String {
		switch self {
		case .any: return "any"
		case .all: return "all"
		case .one: return "one"
		case .none: return "none"
		}
	}
}

enum CoreJunctions {
	static let typeName = "Junction"

	// Makes a junction of the arguments from `start` on. A single
	// argument that is a positional object outside of a container gives
	// its elements, as a single argument does everywhere.
	static func make(_ runtime: inout Runtime, _ kind: JunctionKind, _ arguments: Arguments, from start: Int = 0) throws(Raise) -> Value {
		guard let type = runtime.findType(named: typeName) else {
			throw runtime.fail(.invalidOperand, "The type Junction is missing")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let values = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: max(arguments.count - start, 0)))
		if arguments.count - start == 1 {
			var only = arguments[start]
			if !only.isContainer && (runtime.isSeq(only) || runtime.isRange(only)) {
				only = runtime.heap.keep(try runtime.reify(only))
			}
			if !only.isContainer && runtime.heap.isList(only) {
				var index = 0
				while index < runtime.heap.listCount(only.ref) {
					let element = runtime.heap.listSlot(only.ref, Int64(index))
					runtime.listPush(values, element.isAbsent ? .object(runtime.core.anyObject) : runtime.heap.decont(element))
					index += 1
				}
			} else {
				runtime.listPush(values, runtime.heap.decont(only))
			}
		} else {
			var index = start
			while index < arguments.count {
				runtime.listPush(values, runtime.heap.decont(arguments[index]))
				index += 1
			}
		}
		let object = runtime.heap.allocate(type: type, fieldCount: JunctionLayout.fieldCount)
		runtime.heap.setField(object, JunctionLayout.kind, .int(kind.rawValue))
		runtime.heap.setField(object, JunctionLayout.values, values)
		return .object(object)
	}

	static func any(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try make(&runtime, .any, arguments)
	}

	static func all(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try make(&runtime, .all, arguments)
	}

	static func one(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try make(&runtime, .one, arguments)
	}

	static func none(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try make(&runtime, .none, arguments)
	}

	// The operators take their operands as they are: `1|(2, 3)` has two
	// values, the second of them a list.
	static func operatorJunction(_ runtime: inout Runtime, _ kind: JunctionKind, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 {
			// One operand is one value, whatever it holds.
			guard let type = runtime.findType(named: typeName) else {
				throw runtime.fail(.invalidOperand, "The type Junction is missing")
			}
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let values = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: 1))
			runtime.listPush(values, runtime.heap.decont(arguments[0]))
			let object = runtime.heap.allocate(type: type, fieldCount: JunctionLayout.fieldCount)
			runtime.heap.setField(object, JunctionLayout.kind, .int(kind.rawValue))
			runtime.heap.setField(object, JunctionLayout.values, values)
			return .object(object)
		}
		return try make(&runtime, kind, arguments)
	}

	static func infixAny(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try operatorJunction(&runtime, .any, arguments)
	}

	static func infixAll(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try operatorJunction(&runtime, .all, arguments)
	}

	static func infixOne(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try operatorJunction(&runtime, .one, arguments)
	}

	// The kind and the values of a junction; nil for a type object.
	static func parts(_ runtime: borrowing Runtime, _ junction: Value) -> (kind: JunctionKind, values: ObjRef)? {
		guard junction.isObject, !runtime.heap.header(of: junction.ref).isTypeObject else {
			return nil
		}
		let kind = runtime.heap.field(junction.ref, JunctionLayout.kind)
		let values = runtime.heap.field(junction.ref, JunctionLayout.values)
		guard kind.isInt, let known = JunctionKind(rawValue: kind.intValue), values.isObject else {
			return nil
		}
		return (kind: known, values: values.ref)
	}

	// What a junction of a kind says when `count` of its values hold out
	// of `total`.
	static func verdict(_ kind: JunctionKind, holding count: Int, of total: Int) -> Bool {
		switch kind {
		case .any:
			return count > 0
		case .all:
			return count == total
		case .one:
			return count == 1
		case .none:
			return count == 0
		}
	}

	// `junction.ACCEPTS(topic)`: every value is asked whether it accepts
	// the topic, and the kind of the junction makes one answer of theirs.
	static func accepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "ACCEPTS", &runtime)
		guard let junction = parts(runtime, arguments[0]) else {
			// The type object accepts junctions, like any type.
			let topic = runtime.heap.decont(arguments[1])
			guard topic.isObject, let type = runtime.findType(named: typeName) else {
				return .bool(false)
			}
			return .bool(runtime.types.isSubtype(runtime.heap.typeID(of: topic), of: type))
		}
		let accepts = runtime.symbols.intern("ACCEPTS")
		let total = runtime.heap.listCount(junction.values)
		var holding = 0
		var index = 0
		while index < total {
			let value = runtime.heap.listSlot(junction.values, Int64(index))
			let answer = try runtime.callMethod(accepts, on: value, [arguments[1]])
			if try runtime.truth(of: answer) {
				holding += 1
			}
			index += 1
		}
		return .bool(verdict(junction.kind, holding: holding, of: total))
	}

	// The truth of a junction: that of its values, by its kind.
	static func bool(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let junction = parts(runtime, arguments[0]) else {
			return .bool(false)
		}
		let total = runtime.heap.listCount(junction.values)
		var holding = 0
		var index = 0
		while index < total {
			if try runtime.truth(of: runtime.heap.listSlot(junction.values, Int64(index))) {
				holding += 1
			}
			index += 1
		}
		return .bool(verdict(junction.kind, holding: holding, of: total))
	}

	// `any(1, 2, 3)`.
	static func gist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let junction = parts(runtime, arguments[0]) else {
			return runtime.heap.makeStr("(" + typeName + ")")
		}
		var texts: [String] = []
		var index = 0
		while index < runtime.heap.listCount(junction.values) {
			texts.append(try CoreProgram.gistText(&runtime, runtime.heap.listSlot(junction.values, Int64(index))))
			index += 1
		}
		return runtime.heap.makeStr(junction.kind.name + "(" + texts.joined(separator: ", ") + ")")
	}

	// `.raku`: the type object gives its bare name (`Junction`, not the
	// parenthesised gist form); a junction value reads as its gist.
	static func raku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard parts(runtime, arguments[0]) != nil else {
			return runtime.heap.makeStr(typeName)
		}
		return try gist(&runtime, arguments)
	}

	// `.any`, `.all`, `.one` and `.none` of a value: a junction of its
	// elements.
	static func methodAny(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try make(&runtime, .any, arguments)
	}

	static func methodAll(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try make(&runtime, .all, arguments)
	}

	static func methodOne(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try make(&runtime, .one, arguments)
	}

	static func methodNone(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try make(&runtime, .none, arguments)
	}
}

extension Runtime {
	/// Installs the type `Junction` and the routines that make one.
	/// Called once, when the runtime is created.
	mutating func installCoreJunctions() {
		guard let type = try? defineType(name: CoreJunctions.typeName, parents: [.mu]) else {
			fatalError("RakuKit: the type Junction cannot be defined")
		}
		addMethod("ACCEPTS", to: type, CoreJunctions.accepts)
		addMethod("Bool", to: type, CoreJunctions.bool)
		addMethod("gist", to: type, CoreJunctions.gist)
		addMethod("raku", to: type, CoreJunctions.raku)
		addMethod("Str", to: type, CoreJunctions.gist)
		addMethod("any", to: .any, CoreJunctions.methodAny)
		addMethod("all", to: .any, CoreJunctions.methodAll)
		addMethod("one", to: .any, CoreJunctions.methodOne)
		addMethod("none", to: .any, CoreJunctions.methodNone)
		registerRoutine("any", CoreJunctions.any)
		registerRoutine("all", CoreJunctions.all)
		registerRoutine("one", CoreJunctions.one)
		registerRoutine("none", CoreJunctions.none)
		registerRoutine("infix:<|>", CoreJunctions.infixAny)
		registerRoutine("infix:<&>", CoreJunctions.infixAll)
		registerRoutine("infix:<^>", CoreJunctions.infixOne)
	}
}
