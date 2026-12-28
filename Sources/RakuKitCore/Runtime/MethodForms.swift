// The forms of a method call that ask more than "call the method the
// invocant has": `.?name` (call it if there is one), `.*name` and `.+name`
// (call what every class of the invocant declares under the name).
//
// None of them is an instruction. `.?name` is the usual call behind a
// question the generator asks first (`methodAnswersRoutineName`); `.*name`
// and `.+name` are one native function that walks the classes and calls
// each method from here (`callEveryMethodRoutineName`). The usual call
// pays nothing for them.

extension Runtime {
	/// The name of the native function that tells whether a call of a
	/// method by name would find one. Two arguments: the invocant, and the
	/// name, as the number of its symbol or as a string. Returns a `Bool`;
	/// true for a junction, whose call is a call on each of its values. No
	/// program can write the name.
	public static let methodAnswersRoutineName = "method answers"

	/// The name of the native function behind `.*name` and `.+name`. The
	/// arguments: an `Int` that is not 0 when no method at all is a
	/// failure (`.+`); the name, as the number of its symbol or as a
	/// string; the invocant; then the positional arguments of the call.
	/// Each class of the invocant, the nearest first, that declares a
	/// method or a submethod of the name has it called once, with the
	/// invocant and the arguments; a class that inherits the method adds
	/// nothing. Returns a `List` of what the calls returned, each as it
	/// came, containers included.
	public static let callEveryMethodRoutineName = "call every method"

	/// The name of the native function that makes a `List` of its one
	/// argument, kept as it is: what `.*` and `.+` give for a callee that
	/// is one piece of code.
	public static let listOfOneRoutineName = "list of one result"

	/// Installs the native functions of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreMethodForms() {
		registerRoutine(Runtime.methodAnswersRoutineName, CoreMethodForms.answers)
		registerRoutine(Runtime.callEveryMethodRoutineName, CoreMethodForms.callEvery)
		registerRoutine(Runtime.listOfOneRoutineName, CoreMethodForms.listOfOne)
		registerRoutine(Runtime.callMethodIfAnyRoutineName, CoreMethodForms.callIfAny)
		registerRoutine(Runtime.callMethodListRoutineName, CoreMethodForms.callList)
		registerRoutine(Runtime.bareInvocantRoutineName, CoreMethodForms.bareInvocant)
		registerRoutine(Runtime.callMethodByNameRoutineName, CoreMethodForms.callByName)
	}

	/// The name of the native function behind `."name"(…)` with arguments
	/// passed by name or flattened. The arguments are those of
	/// ``callMethodIfAnyRoutineName``; without a method the call fails
	/// with `X::Method::NotFound`.
	public static let callMethodByNameRoutineName = "call method by name"

	/// The name of the native function that takes the invocant of a call
	/// out of its container, for a built-in method called as a value
	/// (`$x.$method`, `$method($x)`). One argument: the record of the
	/// arguments the value was called with, which is changed and given
	/// back.
	static let bareInvocantRoutineName = "invocant without its container"

	/// The name of the native function behind `.?"name"(…)` with
	/// arguments passed by name or flattened. The arguments: the name, as
	/// a string or the number of its symbol; the invocant; then the
	/// arguments of the call, those passed by name included. Returns what
	/// the method returned, or `Nil` without a method.
	public static let callMethodIfAnyRoutineName = "call method if any"

	/// The name of the native function behind a call through a list of
	/// methods: `.@list`, `.?@list`, `.*@list`, `.+@list`. The arguments:
	/// an `Int` for the mark (0 none, 1 `?`, 2 `*`, 3 `+`); the list, or
	/// one routine; the invocant; then the arguments of the call, those
	/// passed by name included.
	///
	/// A `multi` in the list stands for its candidates. What counts is
	/// every routine whose signature takes the invocant and the
	/// arguments. Without a mark and with `?` the first of them is
	/// called, and the others are what it goes on to (`callsame`), in the
	/// order of the list; `*` and `+` call each and give a `List` of the
	/// results. With nothing that takes the call, `?` gives `Nil`, `*` an
	/// empty list, and the other two fail with `X::Multi::NoMatch`.
	public static let callMethodListRoutineName = "call methods of a list"

	/// Tells whether a call of a method by name on a value would find a
	/// method: one of its type, inherited or its own.
	///
	/// This is the question `.?name` asks before it calls. What answers a
	/// call without being a method of the name has to be counted here.
	public mutating func methodAnswers(_ name: Symbol, on invocant: Value) -> Bool {
		findMethod(name, on: invocant).isPresent || somethingAnswers(for: name, on: invocant)
	}
}

enum CoreMethodForms {
	// The name of a method as the generator or the program gave it: the
	// number of a symbol, or a string. A string becomes a symbol even when
	// no method has the name: a `FALLBACK` answers for such a one too.
	static func nameArgument(_ runtime: inout Runtime, _ argument: Value) throws(Raise) -> (symbol: Symbol, text: String) {
		let written = runtime.heap.decont(argument)
		if written.isInt {
			let symbol = Symbol(id: UInt32(truncatingIfNeeded: written.intValue))
			return (symbol: symbol, text: runtime.symbols.name(of: symbol))
		}
		let text = try runtime.stringify(written)
		return (symbol: runtime.symbols.intern(text), text: text)
	}

	// See `Runtime.methodAnswersRoutineName`.
	static func answers(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "method-answers", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.heap.isJunction(invocant) {
			return .bool(true)
		}
		let name = try nameArgument(&runtime, arguments[1])
		guard name.symbol != .null else {
			return .bool(false)
		}
		return .bool(runtime.methodAnswers(name.symbol, on: invocant))
	}

	// See `Runtime.callEveryMethodRoutineName`.
	static func callEvery(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 3 else {
			throw runtime.fail(.invalidOperand, "call-every-method needs a mode, a name and an invocant")
		}
		let mustFind = arguments[0].isInt && arguments[0].intValue != 0
		let name = try nameArgument(&runtime, arguments[1])
		// A method gets its invocant without a container.
		let invocant = runtime.heap.decont(arguments[2])
		arguments.base[2] = invocant
		let type = runtime.heap.typeID(of: invocant)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var results: [Value] = []
		let named = namedArguments(&runtime, arguments)
		if !named.isEmpty {
			// The slow way: each method is called with a call that is
			// bound.
			var positional: [Value] = []
			var index = 2
			while index < arguments.count {
				positional.append(arguments[index])
				index += 1
			}
			if name.symbol != .null && type != .null {
				for member in runtime.types.mro(of: type) {
					var entry = runtime.types.ownMethod(name.symbol, of: member)
					if let info = runtime.types.classInfo(member), let submethod = info.pointee.submethods[name.symbol] {
						entry = submethod
					}
					switch entry.kind {
					case .absent:
						continue
					case .code:
						results.append(runtime.heap.keep(try runtime.call(.object(entry.code), positional, named: named)))
					case .native:
						// A built-in method is asked without the names.
						let forwarded = Arguments(base: arguments.base + 2, count: arguments.count - 2)
						results.append(runtime.heap.keep(try runtime.invoke(entry, forwarded)))
					}
				}
			}
		} else if name.symbol != .null && type != .null {
			let forwarded = Arguments(base: arguments.base + 2, count: arguments.count - 2)
			for member in runtime.types.mro(of: type) {
				var entry = runtime.types.ownMethod(name.symbol, of: member)
				if let info = runtime.types.classInfo(member), let submethod = info.pointee.submethods[name.symbol] {
					// A submethod answers here for every object that has
					// its class among its own, not for that class alone.
					entry = submethod
				}
				guard entry.isPresent else {
					continue
				}
				// A dispatcher of `multi` candidates is called as a
				// whole: one choice for each class that has one.
				results.append(runtime.heap.keep(try runtime.invoke(entry, forwarded)))
			}
		}
		if results.isEmpty && mustFind {
			let typeName = runtime.typeName(of: invocant)
			throw runtime.raise(
				.methodNotFound,
				"No such method '\(name.text)' for invocant of type '\(typeName)'",
				fields: [
					FaultField("method", .string(name.text)),
					FaultField("typename", .string(typeName)),
					FaultField("private", .boolean(false)),
				]
			)
		}
		return runtime.makeList(results)
	}

	// The arguments passed by name to the native call that is running,
	// which is the one `arguments` belongs to.
	static func namedArguments(_ runtime: inout Runtime, _ arguments: Arguments) -> [(name: String, value: Value)] {
		var named: [(name: String, value: Value)] = []
		if runtime.nativeNamed.count > 0, runtime.nativeNamed.owner == UnsafePointer(arguments.base),
			let names = runtime.nativeNamed.names, let values = runtime.nativeNamed.values
		{
			var index = 0
			while index < runtime.nativeNamed.count {
				named.append((name: runtime.symbols.name(of: Symbol(id: names[index])), value: values[index]))
				index += 1
			}
		}
		return named
	}

	// See `Runtime.callMethodIfAnyRoutineName`.
	static func callIfAny(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 2 else {
			throw runtime.fail(.invalidOperand, "call-method-if-any needs a name and an invocant")
		}
		let name = try nameArgument(&runtime, arguments[0])
		let invocant = runtime.heap.decont(arguments[1])
		guard name.symbol != .null, runtime.methodAnswers(name.symbol, on: invocant) else {
			return runtime.nilValue
		}
		let named = namedArguments(&runtime, arguments)
		var positional: [Value] = []
		var index = 2
		while index < arguments.count {
			positional.append(arguments[index])
			index += 1
		}
		return try runtime.callWrittenMethod(name.symbol, on: invocant, positional, named: named)
	}

	// See `Runtime.callMethodByNameRoutineName`.
	static func callByName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 2 else {
			throw runtime.fail(.invalidOperand, "call-method-by-name needs a name and an invocant")
		}
		let named = namedArguments(&runtime, arguments)
		let text = try runtime.stringify(arguments[0])
		let name = runtime.symbols.intern(text)
		var positional: [Value] = []
		var index = 2
		while index < arguments.count {
			positional.append(arguments[index])
			index += 1
		}
		return try runtime.callWrittenMethod(name, on: runtime.heap.decont(arguments[1]), positional, named: named)
	}

	// See `Runtime.callMethodListRoutineName`.
	static func callList(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 3, arguments[0].isInt else {
			throw runtime.fail(.invalidOperand, "call-methods-of-a-list needs a mark, a list and an invocant")
		}
		let mark = arguments[0].intValue
		let callsEach = mark >= 2
		let list = runtime.heap.decont(arguments[1])
		// A method gets its invocant without a container.
		arguments.base[2] = runtime.heap.decont(arguments[2])
		let named = namedArguments(&runtime, arguments)
		var positional: [Value] = []
		var index = 2
		while index < arguments.count {
			positional.append(arguments[index])
			index += 1
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		// Everything that takes the call, in the order of the list. The
		// routines are kept alive by the list, the candidates by their
		// routines.
		var routines: [Value] = []
		if runtime.heap.isList(list) {
			try runtime.forceWhole(list, "call")
			let count = runtime.heap.listCount(list.ref)
			var position: Int64 = 0
			while position < Int64(count) {
				routines.append(runtime.heap.decont(runtime.heap.elementValue(list.ref, position)))
				position += 1
			}
		} else {
			routines.append(list)
		}
		var taking: [Value] = []
		for routine in routines {
			taking.append(contentsOf: try runtime.acceptingCandidates(of: routine, positional, named: named))
		}
		var asksConditions = false
		for routine in taking where runtime.heap.isInvocable(routine) {
			if runtime.signatureFlags(ofCandidate: routine.ref).contains(.constrained) {
				asksConditions = true
			}
		}
		if asksConditions {
			// A routine with a condition on a parameter takes the call
			// only when the condition holds: asked here, so that one
			// that refuses is passed over like one of another type and
			// does not fail when it is entered.
			let positionalList = runtime.heap.keep(runtime.makeList(positional))
			let namedMap = runtime.heap.keep(runtime.makeHash(type: .map))
			for argument in named {
				runtime.hashBind(namedMap.ref, key: argument.name, argument.value)
			}
			let capture = runtime.heap.keep(runtime.makeCapture(positional: positionalList, named: namedMap))
			var kept: [Value] = []
			for routine in taking {
				if runtime.heap.isInvocable(routine), runtime.signatureFlags(ofCandidate: routine.ref).contains(.constrained),
					!(try runtime.signatureCode(routine, runnable: false, asksConditions: true, takes: capture))
				{
					continue
				}
				kept.append(routine)
			}
			taking = kept
		}
		guard let first = taking.first else {
			if mark == 1 {
				return runtime.nilValue
			}
			if mark == 2 {
				return runtime.makeList([])
			}
			throw runtime.raise(
				.multiNoMatch,
				"Cannot resolve caller through a list of methods; none of the \(routines.count) routines takes the arguments"
			)
		}
		if callsEach {
			var results: [Value] = []
			for routine in taking {
				results.append(runtime.heap.keep(try runtime.call(routine, positional, named: named)))
			}
			return runtime.makeList(results)
		}
		guard taking.count > 1 else {
			return try runtime.call(first, positional, named: named)
		}
		// The first is entered as a call that has the others left to go
		// on to: a dispatcher of exactly these, and a plan that names
		// them in the order of the list.
		let dispatcher = runtime.heap.keep(runtime.makeDispatcher(name: ""))
		var numbers: [Int32] = []
		for (number, routine) in taking.enumerated() {
			try runtime.addCandidate(routine, to: dispatcher)
			numbers.append(Int32(number))
		}
		let state = runtime.heap.keep(.object(runtime.heap.allocate(type: .storage, fieldCount: CallRecordLayout.fieldCount)))
		runtime.heap.setField(state.ref, CallRecordLayout.dispatcher, dispatcher)
		let plan = runtime.heap.makeBytes(runtime.planBytes(numbers[...]))
		runtime.heap.setField(state.ref, CallRecordLayout.remaining, .object(plan))
		let entered = runtime.heap.keep(runtime.makeDeferredCallee(first, state: state, record: .absent, invocant: .absent))
		return try runtime.call(entered, positional, named: named)
	}

	// See `Runtime.bareInvocantRoutineName`. The record was made for the
	// one call and lies in a register of its frame, so its list can be
	// changed and stays alive while a proxy is asked.
	static func bareInvocant(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "bare-invocant", &runtime)
		let positional = runtime.heap.field(arguments[0].ref, CallRecordLayout.positional).ref
		guard runtime.heap.listCount(positional) > 0 else {
			return arguments[0]
		}
		let invocant = runtime.heap.listSlot(positional, 0)
		if invocant.isContainer {
			_ = try runtime.handOut(invocant)
			runtime.setListSlot(positional, 0, runtime.heap.decont(invocant))
		}
		return arguments[0]
	}

	// See `Runtime.listOfOneRoutineName`.
	static func listOfOne(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "list-of-one", &runtime)
		return runtime.makeList([arguments[0]])
	}
}
