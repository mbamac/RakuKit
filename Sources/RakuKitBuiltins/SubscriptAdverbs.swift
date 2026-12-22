// Subscripts with adverbs: `@a[1]:exists`, `%h<a b>:delete:p`,
// `@a[*]:kv`.
//
// The compiler calls `postcircumfix:<[ ]>` or `postcircumfix:<{ }>` with
// what is subscripted, the index as it was written (left out for empty
// brackets) and the adverbs passed by name in the order they were written,
// together with the name of the subscripted variable under
// `Runtime.subscriptSourceArgumentName`. The routine of `[ ]` belongs to
// the core, which hands such a call on to
// `Runtime.positionalAdverbsRoutineName`.
//
// The adverbs: `:exists` tells whether each element is there, `:delete`
// removes it and gives what it held, and at most one of `:k`, `:v`, `:kv`
// and `:p` says what each element gives (its key, its value, both, or a
// pair of them). With one of these four the elements that are not there
// give nothing, unless the adverb is negated (`:!k`). A negated `:exists`
// gives the opposite answer; a negated `:delete` removes nothing.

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
		var source = ""
		// Whether the class of what is subscripted removes elements by a
		// method of its own, which sees every question it is asked.
		var removesThroughClass = false
	}

	// MARK: Reading the adverbs

	static func adverbs(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Adverbs {
		var result = Adverbs()
		var given: [String] = []
		var unexpected: [String] = []
		var clash = false
		let count = runtime.namedArgumentCount(of: arguments)
		var index = 0
		while index < count {
			let name = runtime.namedArgumentName(at: index, of: arguments)
			let value = runtime.namedArgumentValue(at: index, of: arguments)
			index += 1
			if name == Runtime.subscriptSourceArgumentName {
				result.source = try runtime.stringify(value)
				continue
			}
			switch name {
			case "exists":
				result.exists = try runtime.truth(of: value)
				given.append(name)
			case "delete":
				result.delete = try runtime.truth(of: value)
				given.append(name)
			case "k", "v", "kv", "p":
				if result.view != nil {
					clash = true
				}
				result.view = View(rawValue: name)
				result.includesMissing = !(try runtime.truth(of: value))
				given.append(name)
			default:
				unexpected.append(name)
			}
		}
		// `:exists` goes with `:kv` and `:p` only.
		if let view = result.view, result.exists != nil, view == .k || view == .v {
			clash = true
		}
		if !unexpected.isEmpty || clash {
			throw adverbFailure(&runtime, source: result.source, unexpected: unexpected, nogo: given)
		}
		return result
	}

	// The failure of adverbs a subscript does not take, of class
	// `X::Adverb`.
	static func adverbFailure(_ runtime: inout Runtime, source: String, unexpected: [String], nogo: [String]) -> Raise {
		// The prelude's class words its message from the attributes; this
		// text is what a runtime without the prelude shows. Each case is
		// one whole sentence.
		let quotedNames = unexpected.map { "'\($0)'" }.joined(separator: ", ")
		let combination = nogo.map { "'\($0)'" }.joined(separator: ", ")
		let text: String
		switch (unexpected.count, nogo.isEmpty) {
		case (0, _):
			text = "Unsupported combination of adverbs (\(combination)) passed to slice on '\(source)'."
		case (1, true):
			text = "Unexpected adverb \(quotedNames) passed to slice on '\(source)'."
		case (1, false):
			text = "Unexpected adverb \(quotedNames) and unsupported combination of adverbs (\(combination)) passed to slice on '\(source)'."
		case (_, true):
			text = "\(unexpected.count) unexpected adverbs (\(quotedNames)) passed to slice on '\(source)'."
		default:
			text = "\(unexpected.count) unexpected adverbs (\(quotedNames)) and unsupported combination of adverbs (\(combination)) passed to slice on '\(source)'."
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let what = runtime.heap.keep(runtime.heap.makeStr("slice"))
		let shown = runtime.heap.keep(runtime.heap.makeStr(source))
		let unexpectedList = runtime.heap.keep(names(&runtime, unexpected))
		let nogoList = runtime.heap.keep(names(&runtime, nogo))
		let exception = runtime.heap.keep(
			runtime.makeException(
				ExceptionName("X::Adverb"),
				message: Support.wrapWords(text),
				fields: [
					(name: "what", value: what), (name: "source", value: shown),
					(name: "unexpected", value: unexpectedList), (name: "nogo", value: nogoList),
				]
			)
		)
		return runtime.raise(exception: exception)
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
		var given = try adverbs(&runtime, arguments)
		let target = arguments[0]
		let index: Value = arguments.count == 2 ? arguments[1] : .absent
		let isPlain = given.exists == nil && !given.delete && given.view == nil
		if isPlain {
			// No adverb that changes anything: the subscript itself.
			if index.isAbsent {
				return target
			}
			return try element(&runtime, target, index, positional: positional)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let (keys, isSlice) = try runtime.subscriptKeys(of: index, in: target, positional: positional)
		runtime.heap.protect(keys)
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
			return runtime.heap.listSlot(results.ref, 0)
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
			let slot = runtime.heap.listSlot(index.ref, Int64(position))
			if runtime.heap.isInvocable(slot) || runtime.heap.isDispatcher(slot) {
				return true
			}
			position += 1
		}
		return false
	}

	// What the adverbs make of every key of a list of them, as a new list;
	// a key that is itself a list outside of a container is a slice nested
	// in this one, whose answers are a list of their own. The list of keys
	// lies in rooted memory; the result is not rooted. `asksCount` says
	// that the class is still to be asked for its number of elements.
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
			let slot = runtime.heap.listSlot(keys.ref, Int64(position))
			position += 1
			if !slot.isContainer && runtime.heap.isList(slot) {
				let nested = runtime.heap.keep(
					try answers(&runtime, target, slot, given, positional: positional, flattened: true, asksCount: &asksCount))
				runtime.listPush(results, nested)
				continue
			}
			let key = runtime.heap.keep(runtime.heap.decont(slot))
			try answer(&runtime, target, key, given, positional: positional, into: results, flattened: flattened, asksCount: &asksCount)
		}
		return results
	}

	// The element at an index or key, as a subscript without adverbs gives
	// it: the container of an element that can be assigned.
	static func element(_ runtime: inout Runtime, _ target: Value, _ key: Value, positional: Bool) throws(Raise) -> Value {
		try runtime.elements(of: target, at: key, positional: positional)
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
		// A class that removes by itself is asked only when the answer is
		// used. For everything else asking also computes an element of a
		// lazy array, which has to be there to be removed.
		let needsExistence = given.exists != nil || given.view != nil || !given.removesThroughClass
		let isThere = needsExistence ? try runtime.elementExists(target, at: key, positional: positional) : false
		var value = Value.absent
		if given.delete {
			if asksCount {
				asksCount = false
				_ = try runtime.callMethod(runtime.symbols.intern("elems"), on: target)
			}
			let slot = runtime.heap.keep(try runtime.elementDelete(target, at: key, positional: positional))
			value = slot.isAbsent ? .object(runtime.core.anyObject) : runtime.heap.decont(slot)
		} else if given.view != nil && given.exists == nil && given.view != .k {
			if isThere || given.includesMissing {
				let found = runtime.heap.keep(try element(&runtime, target, key, positional: positional))
				// A missing element gives the default of the elements.
				value = isThere ? found : (runtime.heap.decont(found) == runtime.nilValue ? .object(runtime.core.anyObject) : runtime.heap.decont(found))
				if given.view == .v {
					value = runtime.heap.decont(value)
				}
			}
		}
		runtime.heap.protect(value)
		if let exists = given.exists {
			let answer = Value.bool(exists ? isThere : !isThere)
			guard let view = given.view else {
				runtime.listPush(results, answer)
				return
			}
			guard isThere || given.includesMissing else {
				return
			}
			try push(&runtime, view, key, answer, into: results, flattened: flattened)
			return
		}
		guard let view = given.view else {
			// `:delete` alone: what the element held.
			runtime.listPush(results, value)
			return
		}
		guard isThere || given.includesMissing else {
			return
		}
		if value.isAbsent {
			value = .object(runtime.core.anyObject)
		}
		try push(&runtime, view, key, value, into: results, flattened: flattened)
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
}
