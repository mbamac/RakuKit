// The methods and routines that change an array at its ends: `push`,
// `append`, `unshift`, `prepend`, `pop` and `shift`.

import RakuKitCore

extension ExceptionName {
	/// `X::Cannot::Empty`: `pop` or `shift` of an array without elements.
	static let cannotEmpty = ExceptionName("X::Cannot::Empty")
	/// `X::Immutable`: a mutating method called on a value that cannot change.
	static let immutable = ExceptionName("X::Immutable")
}

enum ArrayMutation {
	static func install(into runtime: inout Runtime) {
		runtime.defineExceptionType(.cannotEmpty)
		runtime.defineExceptionType(.immutable)
		runtime.addMethod("push", to: .any, push)
		runtime.addMethod("append", to: .any, append)
		runtime.addMethod("unshift", to: .any, unshift)
		runtime.addMethod("prepend", to: .any, prepend)
		runtime.addMethod("pop", to: .any, pop)
		runtime.addMethod("shift", to: .any, shift)
		runtime.registerRoutine("push", push)
		runtime.registerRoutine("append", append)
		runtime.registerRoutine("unshift", unshift)
		runtime.registerRoutine("prepend", prepend)
		runtime.registerRoutine("pop", pop)
		runtime.registerRoutine("shift", shift)
	}

	// MARK: Methods

	// `.push`: each argument becomes one element, a list or an array too;
	// a slip gives its elements. The result is the array itself.
	static func push(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let array = try target(&runtime, arguments[0], "push")
		try appendValues(&runtime, array, arguments, spread: false)
		return array
	}

	// `.append`: like `push`, but a positional argument gives its elements.
	static func append(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let array = try target(&runtime, arguments[0], "append")
		try appendValues(&runtime, array, arguments, spread: true)
		return array
	}

	// `.unshift`: the arguments in front of the elements, in the order
	// they were given.
	static func unshift(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let array = try target(&runtime, arguments[0], "unshift")
		try prependValues(&runtime, array, arguments, spread: false)
		return array
	}

	// `.prepend`: like `unshift`, but a positional argument gives its elements.
	static func prepend(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let array = try target(&runtime, arguments[0], "prepend")
		try prependValues(&runtime, array, arguments, spread: true)
		return array
	}

	// `.pop`: removes the last element and returns its value, without the
	// container.
	static func pop(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let array = try target(&runtime, arguments[0], "pop")
		let count = runtime.heap.listCount(array.ref)
		if count == 0 {
			throw runtime.raise(.cannotEmpty, "Cannot pop from an empty \(runtime.typeName(of: array))")
		}
		let value = runtime.listValue(array.ref, count - 1)
		let storage = runtime.heap.field(array.ref, ListLayout.storage).ref
		runtime.heap.setField(storage, count - 1, .absent)
		runtime.heap.setField(array.ref, ListLayout.count, .int(Int64(count - 1)))
		return value
	}

	// `.shift`: removes the first element and returns its value, without
	// the container.
	static func shift(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let array = try target(&runtime, arguments[0], "shift")
		let count = runtime.heap.listCount(array.ref)
		if count == 0 {
			throw runtime.raise(.cannotEmpty, "Cannot shift from an empty \(runtime.typeName(of: array))")
		}
		let value = runtime.listValue(array.ref, 0)
		let storage = runtime.heap.field(array.ref, ListLayout.storage).ref
		var index = 1
		while index < count {
			runtime.heap.setField(storage, index - 1, runtime.heap.field(storage, index))
			index += 1
		}
		runtime.heap.setField(storage, count - 1, .absent)
		runtime.heap.setField(array.ref, ListLayout.count, .int(Int64(count - 1)))
		return value
	}

	// MARK: Helpers

	// The array a mutating method works on. An undefined container
	// becomes an array first (`my $a; $a.push(1)`); a list, and any other
	// value, cannot change.
	static func target(_ runtime: inout Runtime, _ invocant: Value, _ method: String) throws(Raise) -> Value {
		let content = runtime.heap.decont(invocant)
		if runtime.heap.isArray(content) {
			return content
		}
		if invocant.isContainer && !runtime.heap.isDefined(content) {
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let fresh = runtime.heap.keep(runtime.makeArray())
			try runtime.assign(fresh, to: invocant)
			return runtime.heap.decont(invocant)
		}
		throw runtime.raise(.immutable, "Cannot call '\(method)' on an immutable '\(runtime.typeName(of: content))'")
	}

	// The values an argument stands for: a slip gives its elements, a
	// positional argument too when `spread` is set, anything else is one
	// value. A `Seq` or a `Range` spread gives all it holds. Everything
	// returned is held by the argument (a `Seq` keeps what it produced),
	// or is a number of a range, so it stays alive.
	static func values(_ runtime: inout Runtime, of argument: Value, spread: Bool) throws(Raise) -> [Value] {
		var content = runtime.heap.decont(argument)
		if spread && (runtime.isSeq(content) || runtime.isRange(content)) {
			content = try runtime.reify(content)
		}
		guard runtime.heap.isList(content), spread || runtime.heap.isSlip(content) else {
			return [argument]
		}
		var result: [Value] = []
		var index = 0
		while index < runtime.heap.listCount(content.ref) {
			result.append(runtime.listValue(content.ref, index))
			index += 1
		}
		return result
	}

	static func appendValues(_ runtime: inout Runtime, _ array: Value, _ arguments: Arguments, spread: Bool) throws(Raise) {
		var position = 1
		while position < arguments.count {
			for value in try values(&runtime, of: arguments[position], spread: spread) {
				try runtime.arrayPush(array, value)
			}
			position += 1
		}
	}

	// Pushes the new elements after the old ones, then rotates the storage
	// so that they stand in front. The rotation only moves slots that are
	// held by the storage, and allocates nothing.
	static func prependValues(_ runtime: inout Runtime, _ array: Value, _ arguments: Arguments, spread: Bool) throws(Raise) {
		let before = runtime.heap.listCount(array.ref)
		try appendValues(&runtime, array, arguments, spread: spread)
		let total = runtime.heap.listCount(array.ref)
		if before == 0 || total == before {
			return
		}
		let storage = runtime.heap.field(array.ref, ListLayout.storage).ref
		var slots: [Value] = []
		var index = 0
		while index < total {
			slots.append(runtime.heap.field(storage, index))
			index += 1
		}
		let added = total - before
		index = 0
		while index < total {
			let from = index < added ? before + index : index - added
			runtime.heap.setField(storage, index, slots[from])
			index += 1
		}
	}
}
