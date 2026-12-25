// The methods behind a subscript, for the types that do not write them
// themselves: `AT-KEY`, `EXISTS-KEY`, `ASSIGN-KEY`, `BIND-KEY`, `DELETE-KEY`
// and the same five for `POS`.
//
// They are the subscript called by name, so they hand the work to what the
// subscript itself runs on. Being native, they are never asked by a
// subscript: only a method written in the language takes a subscript over,
// and `[ ]` and `{ }` of an array or a hash do not come here at all.
//
// A method gets its invocant without the container it lay in, so an unset
// variable cannot become an array or a hash through one. The routine
// `Runtime.unsetVariableSubscriptRoutineName` does the same work on the
// variable as it is, for code that knows it calls one of these methods on
// a variable.

import RakuKitCore

enum SubscriptMethods {
	enum Operation: Sendable {
		case at
		case exists
		case assign
		case bind
		case delete
	}

	static let table: [(name: String, operation: Operation, positional: Bool)] = [
		("AT-KEY", .at, false),
		("EXISTS-KEY", .exists, false),
		("ASSIGN-KEY", .assign, false),
		("BIND-KEY", .bind, false),
		("DELETE-KEY", .delete, false),
		("AT-POS", .at, true),
		("EXISTS-POS", .exists, true),
		("ASSIGN-POS", .assign, true),
		("BIND-POS", .bind, true),
		("DELETE-POS", .delete, true),
	]

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func install(into runtime: inout Runtime) {
		for entry in table where entry.name != "AT-POS" {
			// `AT-POS` is registered with the methods of lists.
			let name = entry.name
			let operation = entry.operation
			let positional = entry.positional
			runtime.addMethod(name, to: .any) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				try answer(&runtime, arguments, name, operation, positional: positional)
			}
		}
		runtime.registerRoutine(Runtime.unsetVariableSubscriptRoutineName, onUnsetVariable)
	}

	// `.AT-POS(index, …)`: the element at the index, as `[index]` gives it:
	// its container when it has one, so that it can be assigned to.
	static func anyAtPos(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try answer(&runtime, arguments, "AT-POS", .at, positional: true)
	}

	static func answer(
		_ runtime: inout Runtime, _ arguments: Arguments, _ name: String, _ operation: Operation, positional: Bool
	) throws(Raise) -> Value {
		if positional && arguments.count > 1 && runtime.heap.isShaped(runtime.heap.decont(arguments[0])),
			let value = try ShapedForms.subscriptMethod(&runtime, arguments, operation)
		{
			return value
		}
		var rest: [Value] = []
		var index = 1
		while index < arguments.count {
			rest.append(arguments[index])
			index += 1
		}
		return try perform(&runtime, name, operation, positional: positional, on: arguments[0], rest)
	}

	// See `Runtime.unsetVariableSubscriptRoutineName`. A variable that is
	// set after all, or that holds a type with a method of its own, gets an
	// ordinary call of the method.
	static func onUnsetVariable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 2 else {
			throw runtime.fail(.invalidOperand, "\(Runtime.unsetVariableSubscriptRoutineName) needs a name and a variable")
		}
		let name = try runtime.stringify(arguments[0])
		var rest: [Value] = []
		var index = 2
		while index < arguments.count {
			rest.append(arguments[index])
			index += 1
		}
		let method = runtime.symbols.intern(name)
		let content = runtime.heap.decont(arguments[1])
		let isOwn = content.isObject && runtime.types.findMethod(method, in: runtime.heap.typeID(of: content)).kind == .code
		guard !runtime.heap.isDefined(content), !isOwn, let entry = table.first(where: { $0.name == name }) else {
			return try runtime.callMethod(method, on: content, rest)
		}
		return try perform(&runtime, name, entry.operation, positional: entry.positional, on: arguments[1], rest)
	}

	// One of the methods, on a target as it is: a container that holds
	// nothing yet becomes an array or a hash when it is stored into. `rest`
	// are the arguments of the method, in rooted memory: the index or key
	// (several indices, one for each dimension), then the value to store.
	static func perform(
		_ runtime: inout Runtime, _ name: String, _ operation: Operation, positional: Bool, on target: Value, _ rest: [Value]
	) throws(Raise) -> Value {
		let takesValue = operation == .assign || operation == .bind
		let places = rest.count - (takesValue ? 1 : 0)
		guard places == 1 || (places > 1 && positional) else {
			let wanted = takesValue ? 2 : 1
			let few = places < 1
			throw runtime.fail(
				.wrongArgumentCount,
				"Too \(few ? "few" : "many") positionals passed to '\(name)'; expected \(wanted + 1) arguments but got \(rest.count + 1)")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(target)
		let key = runtime.heap.keep(singleKey(&runtime, rest[0]))
		if places > 1 {
			return try goDeeper(&runtime, name, operation, on: target, key, Array(rest.dropFirst()))
		}
		switch operation {
		case .at:
			// The container goes to the caller as it is; one that runs code
			// when it is read is asked first.
			let found = try runtime.elements(of: target, at: key, positional: positional)
			return try runtime.handOut(found)
		case .exists:
			return .bool(try runtime.elementExists(target, at: key, positional: positional))
		case .assign:
			return try assign(&runtime, target, key, rest[1], positional: positional)
		case .bind:
			return try bind(&runtime, target, key, rest[1], positional: positional)
		case .delete:
			return try delete(&runtime, target, key, positional: positional)
		}
	}

	// The first of several dimensions: what lies there answers for the
	// others. Asking and removing stop where there is nothing.
	static func goDeeper(
		_ runtime: inout Runtime, _ name: String, _ operation: Operation, on target: Value, _ key: Value, _ rest: [Value]
	) throws(Raise) -> Value {
		// One level for every dimension.
		try runtime.requireNativeStack()
		if operation == .exists || operation == .delete {
			guard try runtime.elementExists(target, at: key, positional: true) else {
				return operation == .exists ? .bool(false) : runtime.nilValue
			}
		}
		let inner = runtime.heap.keep(try runtime.elements(of: target, at: key, positional: true))
		let content = runtime.heap.decont(inner)
		if runtime.heap.isDefined(content) {
			// Its class may have the method itself.
			return try runtime.callMethod(runtime.symbols.intern(name), on: content, rest)
		}
		return try perform(&runtime, name, operation, positional: true, on: inner, rest)
	}

	// A method takes one index or key, where a subscript takes a list, a
	// range or the star for several: such a value goes into a container,
	// which makes it one. Not rooted when it is a new container.
	static func singleKey(_ runtime: inout Runtime, _ key: Value) -> Value {
		guard key.isObject, !key.isContainer else {
			return key
		}
		let isStar = runtime.heap.isDefined(key) && runtime.heap.typeID(of: key) == .whatever
		guard isStar || runtime.heap.isList(key) || runtime.isSeq(key) || runtime.isRange(key) else {
			return key
		}
		let container = runtime.makeScalar(descriptor: runtime.core.itemDescriptor)
		runtime.heap.setField(container.ref, ScalarLayout.value, key)
		return container
	}

	// MARK: Storing

	static func assign(
		_ runtime: inout Runtime, _ target: Value, _ key: Value, _ value: Value, positional: Bool
	) throws(Raise) -> Value {
		let object = runtime.heap.decont(target)
		if positional && runtime.heap.isDefined(object) && !runtime.heap.isArray(object) {
			// The elements of a list can be variables; the method refuses
			// all the same.
			throw runtime.fail(.readOnlyAssignment, "Cannot modify an immutable \(runtime.describeForMessage(object))")
		}
		if !positional && runtime.heap.isHash(object) && !isMutableHash(runtime, object) {
			let exists = try runtime.elementExists(target, at: key, positional: false)
			let shown = try runtime.stringify(key)
			let name = runtime.typeName(of: object)
			throw runtime.raise(
				.adHoc,
				exists ? "Cannot change key '\(shown)' in an immutable \(name)" : "Cannot add key '\(shown)' to an immutable \(name)")
		}
		let element = runtime.heap.keep(try runtime.elements(of: target, at: key, positional: positional))
		try runtime.assign(value, to: element)
		return element
	}

	static func bind(
		_ runtime: inout Runtime, _ target: Value, _ key: Value, _ value: Value, positional: Bool
	) throws(Raise) -> Value {
		if positional {
			return try runtime.callNative(runtime.intrinsics.bindPosition, [target, key, value])
		}
		let object = runtime.heap.decont(target)
		let isUnset = target.isContainer && !runtime.heap.isDefined(object) && object != runtime.nilValue
		guard isUnset || isMutableHash(runtime, object) else {
			let name = runtime.typeName(of: object)
			throw runtime.raise(.bind, "Cannot bind to \(name)", fields: [FaultField("target", .string(name))])
		}
		return try runtime.callNative(runtime.intrinsics.bindKey, [target, key, value])
	}

	// MARK: Removing

	// The value the element had; what a missing element reads as when
	// there is none. `Nil` for a type object, which has no elements.
	static func delete(_ runtime: inout Runtime, _ target: Value, _ key: Value, positional: Bool) throws(Raise) -> Value {
		let object = runtime.heap.decont(target)
		if runtime.isFailure(object) {
			throw runtime.raise(failure: object)
		}
		guard runtime.heap.isDefined(object) else {
			return runtime.nilValue
		}
		guard positional ? runtime.heap.isArray(object) : isMutableHash(runtime, object) else {
			let what = positional ? "elements" : "values"
			throw runtime.asFailure(runtime.raise(.adHoc, "Can not remove \(what) from a \(runtime.typeName(of: object))"))
		}
		// Reading first refuses an index that cannot be, and gives the
		// default of a missing element. The element is removed here and
		// not through the subscript, which would ask a class derived from
		// `Array` or `Hash` for its own method again.
		let element = runtime.heap.keep(try runtime.elements(of: target, at: key, positional: positional))
		let held = runtime.heap.keep(runtime.heap.decont(element))
		if positional {
			_ = runtime.arrayDelete(object.ref, at: try position(&runtime, key))
		} else {
			_ = runtime.hashDelete(object.ref, try runtime.hashKey(key, in: target))
		}
		return held
	}

	// The position an index stands for.
	static func position(_ runtime: inout Runtime, _ key: Value) throws(Raise) -> Int {
		var index = runtime.heap.decont(key)
		if !index.isInt {
			index = runtime.heap.keep(runtime.heap.decont(try runtime.callMethod(runtime.symbols.intern("Int"), on: index)))
			index = runtime.heap.plainInt(index)
		}
		// An index too large for a machine word is past every element.
		return index.isInt ? Int(index.intValue) : Int.max
	}

	// Whether a value is a hash whose keys can change: not a `Map`.
	static func isMutableHash(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		runtime.heap.isHash(value) && runtime.heap.isDefined(value)
			&& runtime.types.isSubtype(runtime.heap.typeID(of: value), of: .hash)
	}
}
