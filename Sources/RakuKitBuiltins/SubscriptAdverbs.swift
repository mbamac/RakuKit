// Subscripts with adverbs: `@a[1]:exists`, `%h<a b>:delete:p`,
// `@a[*]:kv`; and what an array or a hash says of its declaration
// (`.name`, `.default`), which the failures of such subscripts name.
//
// The compiler calls `postcircumfix:<[ ]>` or `postcircumfix:<{ }>` with
// what is subscripted, the index as it was written (left out for empty
// brackets) and the adverbs passed by name in the order they were written.
// The routine of `[ ]` belongs to the core, which hands such a call on to
// `Runtime.positionalAdverbsRoutineName`.
//
// The adverbs: `:exists` tells whether each element is there, `:delete`
// removes it and gives what it held, and at most one of `:k`, `:v`, `:kv`
// and `:p` says what each element gives (its key, its value, both, or a
// pair of them). With one of these four the elements that are not there
// give nothing, unless the adverb is negated (`:!k`). A negated `:exists`
// gives the opposite answer; a negated `:delete` removes nothing, and a
// negated `:v` asks for what the subscript gives anyway.

import RakuKitCore

enum SubscriptAdverbs {
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine(Runtime.positionalAdverbsRoutineName) {
			(runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try adverbSubscript(&runtime, arguments, positional: true)
		}
		runtime.registerRoutine(Runtime.associativeSubscriptRoutineName) {
			(runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try adverbSubscript(&runtime, arguments, positional: false)
		}
	}

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func installDeclaredForms(into runtime: inout Runtime) {
		for type in [TypeID.array, TypeID.hash] {
			runtime.addMethod("name", to: type, containerName)
			runtime.addMethod("default", to: type, containerDefault)
		}
	}

	// What each element gives.
	enum View: String {
		case k, v, kv, p
	}

	// The adverbs of one subscript.
	struct Adverbs {
		var exists: Bool?
		var delete = false
		var view: View?
		// Whether elements that are not there give something too.
		var includesMissing = false
		// Whether any adverb was written, one that changes nothing too.
		var isAsked = false
		// Whether the index is code that worked out the one position.
		var isComputed = false
		// Whether the class of what is subscripted removes elements by a
		// method of its own, which sees every question it is asked.
		var removesThroughClass = false
	}

	// MARK: Reading the adverbs

	static func adverbs(_ runtime: inout Runtime, _ arguments: Arguments, positional: Bool) throws(Raise) -> Adverbs {
		var result = Adverbs()
		// The names a failure lists. `[ ]` tells a negated adverb by a
		// `!`, and leaves out one that changes nothing; `{ }` lists the
		// names alone.
		var given: [String] = []
		var unexpected: [String] = []
		var seen: Set<String> = []
		var viewCount = 0
		var hasNegatedValue = false
		let count = runtime.namedArgumentCount(of: arguments)
		var index = 0
		while index < count {
			let name = runtime.namedArgumentName(at: index, of: arguments)
			let value = runtime.namedArgumentValue(at: index, of: arguments)
			index += 1
			guard name == "exists" || name == "delete" || View(rawValue: name) != nil else {
				unexpected.append(name)
				continue
			}
			guard seen.insert(name).inserted else {
				throw runtime.raise(.adHoc, "Unexpected named argument '\(name)' passed")
			}
			let isOn = try runtime.truth(of: value)
			result.isAsked = true
			if !positional || isOn {
				given.append(name)
			} else if name != "delete" && name != "v" {
				given.append("!" + name)
			}
			switch name {
			case "exists":
				result.exists = isOn
			case "delete":
				result.delete = isOn
			case "v" where !isOn:
				hasNegatedValue = true
			default:
				viewCount += 1
				result.view = View(rawValue: name)
				result.includesMissing = !isOn
			}
		}
		// `:exists` goes with `:kv` and `:p` only; in `{ }` a negated
		// `:v` counts as an answer of its own.
		var clash = viewCount > 1
		if result.exists != nil, result.view == .k || result.view == .v {
			clash = true
		}
		if !positional && hasNegatedValue && (result.exists != nil || result.view != nil) {
			clash = true
		}
		if !unexpected.isEmpty || clash {
			throw try refusal(&runtime, arguments, positional: positional, isAsked: result.isAsked, unexpected: unexpected, nogo: given)
		}
		return result
	}

	// The failure of adverbs a subscript does not take.
	static func refusal(
		_ runtime: inout Runtime, _ arguments: Arguments, positional: Bool, isAsked: Bool, unexpected: [String], nogo: [String]
	) throws(Raise) -> Raise {
		let index: Value = arguments.count == 2 ? arguments[1] : .absent
		let what: String
		if positional {
			let isCode = runtime.heap.isInvocable(index) || runtime.heap.isDispatcher(index)
			if !isAsked && !index.isAbsent && (isCode || !isListOfIndices(runtime, index)) {
				// Only names nobody knows, on one index: no form of the
				// routine takes the call.
				return try noCandidate(&runtime, arguments, unexpected)
			}
			// Code is asked: what it gives can be a list of indices.
			let isSlice = isCode
				? try runtime.subscriptKeys(of: index, in: arguments[0], positional: true).isSlice
				: isListOfIndices(runtime, index)
			switch runtime.subscriptForm(of: index, isSlice: isSlice) {
			case .element:
				what = "element access"
			case .whatever:
				what = "whatever slice"
			case .zen:
				what = "zen slice"
			case .slice, .hyper:
				what = "slice"
			}
		} else {
			what = index.isAbsent && !isAsked ? "{} slice" : "slice"
		}
		return adverbFailure(
			&runtime, what: what, source: sourceName(runtime, arguments[0]), unexpected: unexpected.sorted(), nogo: nogo.sorted())
	}

	// Whether an index that is no code stands for several: a list, a
	// sequence, a range or the star outside of a container.
	static func isListOfIndices(_ runtime: borrowing Runtime, _ index: Value) -> Bool {
		runtime.heap.isList(index) || runtime.isSeq(index) || runtime.isRange(index) || isStar(runtime, index)
	}

	// Whether a value is the star, outside of a container.
	static func isStar(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		!value.isContainer && value.isObject && runtime.heap.isDefined(value) && runtime.heap.typeID(of: value) == .whatever
	}

	// What a failure calls the thing that is subscripted: the name of the
	// scalar variable that holds it, or the name an array or a hash was
	// declared with, or else its type.
	static func sourceName(_ runtime: borrowing Runtime, _ target: Value) -> String {
		if target.isContainer, let name = runtime.declaredName(of: target), !name.isEmpty {
			return name
		}
		let object = runtime.heap.decont(target)
		if !target.isContainer, runtime.heap.isArray(object) || SubscriptMethods.isMutableHash(runtime, object) {
			return runtime.declaredName(of: object) ?? unnamedContainerName
		}
		return runtime.typeName(of: object)
	}

	/// The name of an array or a hash that was not made for a variable.
	static let unnamedContainerName = "element"

	// The failure of an adverb nobody knows on one index, which shows the
	// call: what is subscripted, the index and the names.
	static func noCandidate(_ runtime: inout Runtime, _ arguments: Arguments, _ unexpected: [String]) throws(Raise) -> Raise {
		var shown: [String] = []
		var position = 0
		while position < arguments.count {
			let text = try TextForms.gist(&runtime, arguments[position])
			shown.append(text.count > 23 ? String(text.prefix(20)) + "..." : text)
			position += 1
		}
		shown.append(contentsOf: unexpected.map { ":\($0)" })
		return runtime.raise(
			.multiNoMatch,
			"Cannot resolve caller \(Runtime.positionalSubscriptRoutineName)(\(shown.joined(separator: ", "))); "
				+ "none of these signatures matches:\n    (\\SELF, Any:U $type, |c)\n    (Failure:D \\SELF, Any:D \\pos, *%_)")
	}

	// The failure of adverbs a subscript does not take, of class
	// `X::Adverb`: the program gets it as a `Failure`, the result of the
	// subscript.
	static func adverbFailure(
		_ runtime: inout Runtime, what: String, source: String, unexpected: [String], nogo: [String]
	) -> Raise {
		// The prelude's class words its message from the attributes; this
		// text is what a runtime without the prelude shows. Each case is
		// one whole sentence.
		let quotedNames = unexpected.map { "'\($0)'" }.joined(separator: ", ")
		let combination = nogo.map { "'\($0)'" }.joined(separator: ", ")
		let text: String
		switch (unexpected.count, nogo.isEmpty) {
		case (0, _):
			text = "Unsupported combination of adverbs (\(combination)) passed to \(what) on '\(source)'."
		case (1, true):
			text = "Unexpected adverb \(quotedNames) passed to \(what) on '\(source)'."
		case (1, false):
			text = "Unexpected adverb \(quotedNames) and unsupported combination of adverbs (\(combination)) passed to \(what) on '\(source)'."
		case (_, true):
			text = "\(unexpected.count) unexpected adverbs (\(quotedNames)) passed to \(what) on '\(source)'."
		default:
			text = "\(unexpected.count) unexpected adverbs (\(quotedNames)) and unsupported combination of adverbs (\(combination)) passed to \(what) on '\(source)'."
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let form = runtime.heap.keep(runtime.heap.makeStr(what))
		let shown = runtime.heap.keep(runtime.heap.makeStr(source))
		let unexpectedList = runtime.heap.keep(names(&runtime, unexpected))
		let nogoList = runtime.heap.keep(names(&runtime, nogo))
		let exception = runtime.heap.keep(
			runtime.makeException(
				ExceptionName("X::Adverb"),
				message: Support.wrapWords(text),
				fields: [
					(name: "what", value: form), (name: "source", value: shown),
					(name: "unexpected", value: unexpectedList), (name: "nogo", value: nogoList),
				]
			)
		)
		return runtime.asFailure(runtime.raise(exception: exception))
	}

	// A list of strings; not rooted.
	static func names(_ runtime: inout Runtime, _ texts: [String]) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: texts.count))
		for text in texts {
			runtime.listPush(list, runtime.heap.keep(runtime.heap.makeStr(text)))
		}
		return list
	}

	// MARK: The subscript

	static func adverbSubscript(_ runtime: inout Runtime, _ arguments: Arguments, positional: Bool) throws(Raise) -> Value {
		guard arguments.count == 1 || arguments.count == 2 else {
			let name = positional ? Runtime.positionalSubscriptRoutineName : Runtime.associativeSubscriptRoutineName
			throw runtime.fail(.wrongArgumentCount, "\(name) takes 1 or 2 arguments, but got \(arguments.count)")
		}
		var given = try adverbs(&runtime, arguments, positional: positional)
		let target = arguments[0]
		let index: Value = arguments.count == 2 ? arguments[1] : .absent
		let isPlain = given.exists == nil && !given.delete && given.view == nil
		if isPlain {
			// No adverb that changes anything: the subscript itself. With
			// empty brackets that is the target, or, once there is an
			// adverb, the list of its elements.
			if index.isAbsent && !given.isAsked {
				return target
			}
			return try element(&runtime, target, index, positional: positional)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let (keys, isSlice) = try runtime.subscriptKeys(of: index, in: target, positional: positional)
		runtime.heap.protect(keys)
		given.isComputed = !isSlice && (runtime.heap.isInvocable(index) || runtime.heap.isDispatcher(index))
		given.removesThroughClass = given.delete && hasOwnMethod(&runtime, target, positional ? "DELETE-POS" : "DELETE-KEY")
		// The class is asked once how many elements it has, before the
		// first element of a slice is removed. Code among the indices has
		// been given that number already.
		var asksCount = given.removesThroughClass && positional && isSlice
			&& !holdsCode(runtime, index) && hasOwnMethod(&runtime, target, "elems")
		let results = try answers(&runtime, target, keys, given, positional: positional, flattened: isSlice, asksCount: &asksCount)
		if isSlice {
			return results
		}
		// One element: its answer alone; nothing at all is the empty list.
		let count = runtime.heap.listCount(results.ref)
		if count == 1 {
			let slot = runtime.heap.listSlot(results.ref, 0)
			if slot.isProxy {
				// Asking it runs code, which the slot has to live through.
				runtime.heap.protect(slot)
			}
			return try runtime.handOut(slot)
		}
		return results
	}

	// Whether the class of a value has a method written in the language.
	static func hasOwnMethod(_ runtime: inout Runtime, _ target: Value, _ name: String) -> Bool {
		let object = runtime.heap.decont(target)
		guard object.isObject else {
			return false
		}
		return runtime.findMethod(runtime.symbols.intern(name), on: object).kind == .code
	}

	// Whether an index is code, or a list with code at its top level.
	static func holdsCode(_ runtime: borrowing Runtime, _ index: Value) -> Bool {
		if runtime.heap.isInvocable(index) || runtime.heap.isDispatcher(index) {
			return true
		}
		guard index.isObject, !index.isContainer, runtime.heap.isList(index), !Support.isTypeObject(runtime, index) else {
			return false
		}
		var position = 0
		while position < runtime.heap.reifiedCount(index.ref) {
			let slot = runtime.heap.elementValue(index.ref, Int64(position))
			if runtime.heap.isInvocable(slot) || runtime.heap.isDispatcher(slot) {
				return true
			}
			position += 1
		}
		return false
	}

	// What the adverbs make of every key of a list of them, as a new list;
	// a key that is itself a list outside of a container is a slice nested
	// in this one, whose answers are a list of their own. A nested slice
	// without any answer leaves no trace. The list of keys lies in rooted
	// memory; the result is not rooted. `asksCount` says that the class is
	// still to be asked for its number of elements.
	static func answers(
		_ runtime: inout Runtime,
		_ target: Value,
		_ keys: Value,
		_ given: Adverbs,
		positional: Bool,
		flattened: Bool,
		asksCount: inout Bool
	) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let results = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		var position = 0
		while position < runtime.heap.listCount(keys.ref) {
			let slot = runtime.heap.elementValue(keys.ref, Int64(position))
			position += 1
			if !slot.isContainer && runtime.heap.isList(slot) {
				try runtime.requireNativeStack()
				let nested = runtime.heap.keep(
					try answers(&runtime, target, slot, given, positional: positional, flattened: true, asksCount: &asksCount))
				if runtime.heap.listCount(nested.ref) > 0 {
					runtime.listPush(results, nested)
				}
				continue
			}
			var key = runtime.heap.decont(slot)
			if positional && (flattened || runtime.heap.isList(key) || runtime.isRange(key)) {
				// An index of a slice is the whole number it stands for,
				// also in the answers. A single index is answered as it
				// was written, but a list in a container is its number of
				// elements.
				key = try wholeIndex(&runtime, key)
			}
			runtime.heap.protect(key)
			do {
				try answer(&runtime, target, key, given, positional: positional, into: results, flattened: flattened, asksCount: &asksCount)
			} catch {
				// The failure of an element is the answer only where the
				// answer is what the element held: not among the elements
				// of a slice, nor in place of a key or of a `Bool`.
				if positional && (flattened || given.exists != nil || given.view == .k) {
					throw runtime.asThrown(error)
				}
				throw error
			}
		}
		return results
	}

	// The whole number an index stands for. An index that is a type object
	// or stands for no small number is given back: the subscript itself
	// says what is wrong with it. The result is not rooted.
	static func wholeIndex(_ runtime: inout Runtime, _ index: Value) throws(Raise) -> Value {
		if index.isInt || Support.isTypeObject(runtime, index) {
			return index
		}
		let number = try runtime.numify(index)
		if number.isNum && !number.numValue.isFinite {
			return index
		}
		let whole = runtime.heap.plainInt(try NumberConversions.truncatedInteger(&runtime, number))
		return whole.isInt ? whole : index
	}

	// The element at an index or key, as a subscript without adverbs gives
	// it: the container of an element that can be assigned.
	static func element(_ runtime: inout Runtime, _ target: Value, _ key: Value, positional: Bool) throws(Raise) -> Value {
		// The container goes to the caller as it is; one that runs code
		// when it is read is asked first.
		let found = try runtime.elements(of: target, at: key, positional: positional)
		return try runtime.handOut(found)
	}

	// What one element gives under the adverbs, appended to `results`.
	// The parts of `:kv` are appended one by one in a slice and as a list
	// of their own for a single element.
	static func answer(
		_ runtime: inout Runtime,
		_ target: Value,
		_ key: Value,
		_ given: Adverbs,
		positional: Bool,
		into results: Value,
		flattened: Bool,
		asksCount: inout Bool
	) throws(Raise) {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		// An index in front of the first element: nothing is there, and a
		// slice asks for it only to tell so.
		var refused: Int64? = nil
		if positional {
			let object = runtime.heap.decont(target)
			if runtime.heap.isList(object) || runtime.isRange(object) {
				let place = try wholeIndex(&runtime, key)
				if place.isInt && place.intValue < 0 {
					refused = place.intValue
				}
			}
		}
		if let refused, flattened, given.exists == nil || given.delete {
			throw outOfRange(&runtime, refused, isComputed: false)
		}
		// A class that removes by itself is asked only when the answer is
		// used. For everything else asking also computes an element of a
		// lazy array, which has to be there to be removed.
		let needsExistence = given.exists != nil || given.view != nil || !given.removesThroughClass
		let isThere = needsExistence ? try runtime.elementExists(target, at: key, positional: positional) : false
		let isAnswered = given.view == nil || isThere || given.includesMissing
		let needsValue = given.exists == nil && given.view != .k && isAnswered
		var value = Value.absent
		if given.delete {
			if asksCount {
				asksCount = false
				_ = try runtime.callMethod(runtime.symbols.intern("elems"), on: target)
			}
			if refused == nil {
				// The container the element had, which nothing holds any
				// more.
				do throws(Raise) {
					value = try runtime.elementDelete(target, at: key, positional: positional)
				} catch {
					value = try refusedByMap(
						&runtime, error, target, given, positional: positional, flattened: flattened, isAnswered: isAnswered)
				}
			}
		} else if needsValue && isThere {
			value = try element(&runtime, target, key, positional: positional)
		}
		runtime.heap.protect(value)
		guard isAnswered else {
			return
		}
		if let exists = given.exists {
			let answer = Value.bool(exists ? isThere : !isThere)
			if let view = given.view {
				try push(&runtime, view, key, answer, into: results, flattened: flattened)
			} else {
				runtime.listPush(results, answer)
			}
			return
		}
		if needsValue && value.isAbsent {
			if let refused {
				let failure = outOfRange(&runtime, refused, isComputed: given.isComputed)
				if given.view == nil {
					throw runtime.asFailure(failure)
				}
				value = runtime.failure(failure)
			} else {
				value = try missingValue(&runtime, target, key, given, positional: positional)
			}
			runtime.heap.protect(value)
		}
		guard let view = given.view else {
			// `:delete` alone: what the element held. A hash gives the
			// value of a single key without its container.
			runtime.listPush(results, flattened || positional ? value : runtime.heap.decont(value))
			return
		}
		if view == .v && !flattened {
			value = runtime.heap.decont(value)
		}
		try push(&runtime, view, key, value, into: results, flattened: flattened)
	}

	// What stands for an element that could not be removed because its
	// owner is a `Map`: the failure, wherever the answer has a place for
	// the value of the element, so that every element of a slice gets one
	// of its own. For a single element without such a place the failure is
	// the answer itself, and it is thrown where the answer is a key or a
	// `Bool`. Nothing for an element that gives no answer. Any other error
	// goes on. `error` is what `elementDelete` threw; the result is not
	// rooted.
	static func refusedByMap(
		_ runtime: inout Runtime, _ error: Raise, _ target: Value, _ given: Adverbs, positional: Bool, flattened: Bool, isAnswered: Bool
	) throws(Raise) -> Value {
		let object = runtime.heap.decont(target)
		guard !positional, runtime.heap.isHash(object), runtime.isImmutableMap(object.ref) else {
			throw error
		}
		if given.exists != nil || (given.view == .k && !flattened && isAnswered) {
			throw runtime.asThrown(error)
		}
		if isAnswered && !flattened && (given.view == nil || given.view == .v) {
			throw error
		}
		guard let failure = runtime.takeFailure() else {
			// The key itself failed, not the removal.
			throw error
		}
		return isAnswered ? failure : .absent
	}

	// What an element that is not there reads as: the default of an array
	// or a hash; `Nil` when nothing was removed from something else; and
	// for any other value what its subscript gives. Not rooted.
	static func missingValue(
		_ runtime: inout Runtime, _ target: Value, _ key: Value, _ given: Adverbs, positional: Bool
	) throws(Raise) -> Value {
		let object = runtime.heap.decont(target)
		if runtime.heap.isArray(object) || SubscriptMethods.isMutableHash(runtime, object),
			let preset = runtime.elementDefault(of: object)
		{
			return preset
		}
		if given.delete {
			return runtime.nilValue
		}
		return runtime.heap.decont(try element(&runtime, target, key, positional: positional))
	}

	// The failure of an index in front of the first element. A position
	// that code worked out for a single element is reported as such.
	static func outOfRange(_ runtime: inout Runtime, _ position: Int64, isComputed: Bool) -> Raise {
		let what = isComputed ? "Effective index" : "Index"
		let range = "0..^Inf"
		return runtime.raise(
			.outOfRange,
			"\(what) out of range. Is: \(position), should be in \(range)",
			fields: [
				FaultField("what", .string(what)), FaultField("got", .integer(Int(position))),
				FaultField("range", .string(range)),
			])
	}

	// Appends what a view makes of a key and a value.
	static func push(_ runtime: inout Runtime, _ view: View, _ key: Value, _ value: Value, into results: Value, flattened: Bool) throws(Raise) {
		switch view {
		case .k:
			runtime.listPush(results, key)
		case .v:
			runtime.listPush(results, value)
		case .p:
			let pair = runtime.heap.keep(runtime.makePair(key: key, value: value))
			runtime.listPush(results, pair)
		case .kv:
			if flattened {
				runtime.listPush(results, key)
				runtime.listPush(results, value)
			} else {
				let both = runtime.heap.keep(runtime.makeList([key, value]))
				runtime.listPush(results, both)
			}
		}
	}

	// MARK: What the declaration said

	// `.name` of an array or a hash: the name of the variable it was
	// declared as, also through a parameter or another variable bound to
	// it.
	static func containerName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "name", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		try refuseTypeObject(&runtime, invocant, "name")
		return runtime.heap.makeStr(runtime.declaredName(of: invocant) ?? unnamedContainerName)
	}

	// `.default` of an array or a hash: what an element reads as that was
	// never assigned.
	static func containerDefault(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "default", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		try refuseTypeObject(&runtime, invocant, "default")
		return runtime.elementDefault(of: invocant) ?? .object(runtime.core.anyObject)
	}

	// A type object was declared as no variable and has neither a name nor
	// a default. That of an array and that of a hash refuse with failures
	// of different classes.
	static func refuseTypeObject(_ runtime: inout Runtime, _ invocant: Value, _ method: String) throws(Raise) {
		guard Support.isTypeObject(runtime, invocant) else {
			return
		}
		if runtime.types.isSubtype(runtime.heap.typeID(of: invocant), of: .hash) {
			throw Support.typeObjectInvocant(&runtime, method, "Hash", invocant)
		}
		throw runtime.raise(
			.adHoc,
			"Cannot look up attributes in a \(runtime.typeName(of: invocant)) type object. Did you forget a '.new'?")
	}
}
