// The methods and routines that change an array: `push`, `append`,
// `unshift`, `prepend`, `pop`, `shift` and `splice`; and the routines of
// the brackets and the braces that make an array or a hash.

import RakuKitCore

extension ExceptionName {
	/// `X::Cannot::Empty`: `pop` or `shift` of an array without elements.
	static let cannotEmpty = ExceptionName("X::Cannot::Empty")
	/// `X::Immutable`: a mutating method called on a value that cannot change.
	static let immutable = ExceptionName("X::Immutable")
	/// `X::TypeCheck::Splice`: a value `splice` puts in is not of the type
	/// of the elements.
	static let typeCheckSplice = ExceptionName("X::TypeCheck::Splice")
}

enum ArrayMutation {
	static func install(into runtime: inout Runtime) {
		runtime.defineExceptionType(.cannotEmpty)
		runtime.defineExceptionType(.immutable)
		runtime.addMethod("push", to: .any, push)
		runtime.addMethod("append", to: .any, append)
		runtime.addMethod("unshift", to: .any, unshift)
		runtime.addMethod("prepend", to: .any, prepend)
		// Unlike the four above, which make an array of an undefined
		// value, these are methods of lists and ranges alone: a class that
		// hands on what it does not have hands on these too.
		for type in [TypeID.list, .range] {
			runtime.addMethod("pop", to: type, pop)
			runtime.addMethod("shift", to: type, shift)
		}
		// The routine forms take no argument by name, where the methods
		// pass over one.
		let routines: [(String, NativeFunction)] = [
			("push", push), ("append", append), ("unshift", unshift), ("prepend", prepend), ("pop", pop),
			("shift", shift),
		]
		for (name, method) in routines {
			runtime.registerRoutine(name) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				try refuseNamed(&runtime, arguments, name)
				if let answer = try throughOwnMethod(&runtime, arguments, name) {
					return answer
				}
				// `push` and `unshift` of one value refuse it by name, as
				// the methods of a native array do.
				if arguments.count == 2 && (name == "push" || name == "unshift")
					&& runtime.heap.isPacked(runtime.heap.decont(arguments[0]))
				{
					return try NativeArrays.add(&runtime, arguments, name, method)
				}
				return try method(&runtime, arguments)
			}
		}
		runtime.defineExceptionType(.typeCheckSplice, parent: .typeCheck)
		runtime.addMethod("splice", to: .any, splice)
		runtime.registerRoutine("splice") { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			if let answer = try throughOwnMethod(&runtime, arguments, "splice") {
				return answer
			}
			return try splice(&runtime, arguments)
		}
	}

	// The answer of the method a routine is named after, when the first
	// argument is an object of a class that has written the method
	// itself; nil for an array, a hash and everything else, which the
	// routine changes without a call.
	@inline(__always)
	static func throughOwnMethod(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String) throws(Raise) -> Value? {
		guard arguments.count > 0 else {
			return nil
		}
		let target = runtime.heap.decont(arguments[0])
		guard Support.isDerivedObject(runtime, target) else {
			return nil
		}
		return try callOwnMethod(&runtime, target, arguments, name)
	}

	@inline(never)
	static func callOwnMethod(_ runtime: inout Runtime, _ target: Value, _ arguments: Arguments, _ name: String) throws(Raise) -> Value? {
		let method = runtime.symbols.intern(name)
		guard runtime.findMethod(method, on: target).kind == .code else {
			return nil
		}
		var rest: [Value] = []
		var index = 1
		while index < arguments.count {
			rest.append(arguments[index])
			index += 1
		}
		return try runtime.callMethod(method, on: target, rest)
	}

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func installComposers(into runtime: inout Runtime) {
		runtime.registerRoutine("circumfix:<[ ]>", arrayComposer)
		runtime.declareSignature(of: "circumfix:<[ ]>", RoutineSignature(.optionalAnything, .named))
		runtime.registerRoutine("circumfix:<{ }>", hashComposer)
	}

	// MARK: Composers

	// `circumfix:<[ ]>(x)`: what `[x]` makes, an array assigned the one
	// value, or an empty one.
	static func arrayComposer(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count > 1 {
			throw runtime.fail(.wrongArgumentCount, "Too many positionals passed; expected 0 or 1 arguments but got \(arguments.count)")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let array = runtime.heap.keep(runtime.makeArray())
		if arguments.count == 1 {
			try runtime.assign(arguments[0], to: array)
		}
		return array
	}

	// `circumfix:<{ }>(…)`: a hash of the pairs, or keys and values, that
	// the arguments give. A pair passed by name matches no candidate.
	static func hashComposer(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try refuseNamed(&runtime, arguments, "circumfix:<{ }>")
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let hash = runtime.heap.keep(runtime.makeHash(type: .hash))
		if arguments.count == 1 {
			try runtime.assign(arguments[0], to: hash)
		} else if arguments.count > 1 {
			var elements: [Value] = []
			var index = 0
			while index < arguments.count {
				elements.append(arguments[index])
				index += 1
			}
			let list = runtime.heap.keep(runtime.makeList(elements))
			try runtime.assign(list, to: hash)
		}
		return hash
	}

	// A routine written in Swift that takes nothing by name: an argument
	// passed so matches no candidate.
	static func refuseNamed(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String) throws(Raise) {
		let count = runtime.namedArgumentCount(of: arguments)
		if count == 0 {
			return
		}
		var shown: [String] = []
		var index = 0
		while index < arguments.count {
			let content = runtime.heap.decont(arguments[index])
			shown.append("\(runtime.typeName(of: content)):\(runtime.heap.isDefined(content) ? "D" : "U")")
			index += 1
		}
		index = 0
		while index < count {
			shown.append(":\(runtime.namedArgumentName(at: index, of: arguments))")
			index += 1
		}
		throw runtime.raise(
			.multiNoMatch,
			"Cannot resolve caller \(name)(\(shown.joined(separator: ", "))); none of these signatures matches")
	}

	// MARK: Methods

	// `.push`: each argument becomes one element, a list or an array too;
	// a slip gives its elements. The result is the array itself.
	static func push(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let hash = try hashTarget(&runtime, arguments[0]) {
			try hashAdd(&runtime, hash, arguments, append: false)
			return hash
		}
		try ShapedForms.refuseSizeChange(&runtime, arguments[0], "push")
		try rejectNonList(&runtime, arguments, "push")
		let array = try target(&runtime, arguments[0], "push")
		try runtime.refuseLazy(array, "push to", onto: "Array")
		try appendValues(&runtime, array, arguments, spread: false, action: nil)
		return array
	}

	// `.append`: like `push`, but a positional argument gives its elements.
	static func append(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let hash = try hashTarget(&runtime, arguments[0]) {
			try hashAdd(&runtime, hash, arguments, append: true)
			return hash
		}
		try ShapedForms.refuseSizeChange(&runtime, arguments[0], "append")
		try rejectNonList(&runtime, arguments, "append")
		let array = try target(&runtime, arguments[0], "append")
		try runtime.refuseLazy(array, "append to", onto: "Array")
		if runtime.heap.isPacked(array) {
			try refuseLazySources(&runtime, array, arguments, ".append")
		}
		// A lazy source is refused as the push it amounts to.
		try appendValues(&runtime, array, arguments, spread: true, action: "push")
		return array
	}

	// `.unshift`: the arguments in front of the elements, in the order
	// they were given.
	static func unshift(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try ShapedForms.refuseSizeChange(&runtime, arguments[0], "unshift")
		try rejectNonList(&runtime, arguments, "unshift")
		let array = try target(&runtime, arguments[0], "unshift")
		try prependValues(&runtime, array, arguments, spread: false)
		return array
	}

	// `.prepend`: like `unshift`, but a positional argument gives its elements.
	static func prepend(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try ShapedForms.refuseSizeChange(&runtime, arguments[0], "prepend")
		try rejectNonList(&runtime, arguments, "prepend")
		let array = try target(&runtime, arguments[0], "prepend")
		try prependValues(&runtime, array, arguments, spread: true)
		return array
	}

	// `.pop`: removes the last element and returns its value, without the
	// container.
	static func pop(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try refuseImmutable(&runtime, arguments, "pop")
		try onlyArray(&runtime, arguments)
		try ShapedForms.refuseSizeChange(&runtime, arguments[0], "pop")
		let array = try target(&runtime, arguments[0], "pop")
		if runtime.heap.isPacked(array) {
			// An empty native array fails at once, with no `Failure`.
			let value = runtime.packedPop(array.ref)
			if value.isAbsent {
				throw emptyFailure(&runtime, "pop", array)
			}
			return value
		}
		// An array with elements still to come has no last one.
		try runtime.refuseLazy(array, "pop from", onto: "Array")
		let count = runtime.heap.listCount(array.ref)
		if count == 0 {
			throw runtime.asFailure(emptyFailure(&runtime, "pop", array))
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
		try refuseImmutable(&runtime, arguments, "shift")
		try onlyArray(&runtime, arguments)
		try ShapedForms.refuseSizeChange(&runtime, arguments[0], "shift")
		let array = try target(&runtime, arguments[0], "shift")
		if runtime.heap.isPacked(array) {
			let value = runtime.packedShift(array.ref)
			if value.isAbsent {
				throw emptyFailure(&runtime, "shift", array)
			}
			return value
		}
		// Only the first element is computed; the rest, still to come, stays
		// behind those the array has.
		let count = try runtime.firstElements(of: array, 1)
		if count == 0 {
			throw runtime.asFailure(emptyFailure(&runtime, "shift", array))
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

	// `pop` and `shift` take the array and nothing else.
	static func onlyArray(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) {
		if arguments.count == 0 {
			throw runtime.fail(.wrongArgumentCount, "Too few positionals passed; expected 1 argument but got 0")
		}
		if arguments.count > 1 {
			throw runtime.fail(.wrongArgumentCount, "Too many positionals passed; expected 1 argument but got \(arguments.count)")
		}
	}

	// The failure of taking an element out of an array that has none. The
	// attributes are those the message of the class is made of, so that a
	// class of the same name written in the language can make it too.
	static func emptyFailure(_ runtime: inout Runtime, _ action: String, _ array: Value) -> Raise {
		let what = runtime.typeName(of: array)
		return runtime.raise(
			.cannotEmpty,
			"Cannot \(action) from an empty \(what)",
			fields: [FaultField("action", .string(action)), FaultField("what", .string(what))]
		)
	}

	// `.splice(offset, size, *new)`: removes `size` elements from `offset`
	// on and puts the new ones in their place, giving the removed ones as
	// an array of the type of this one, with its default. Without a size
	// everything from the offset on goes, without an offset everything. `*`
	// stands for the number of elements, code is called with it (`size`
	// code with what is left after the offset). A single new argument that
	// is positional gives its elements, in a container too; with several,
	// each is one element. A value that is not of the type of the elements
	// is refused before the array changes. The slots of the elements that
	// stay are only moved, so an element bound to a variable stays bound.
	//
	// Of an array with elements still to come only as many are computed as
	// the splice reaches; an offset that counts from the end, or code that
	// is given the number of elements, needs them all. Without a size the
	// part still to come goes to the result as it is, uncomputed.
	static func splice(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try checkSpliceCall(&runtime, arguments)
		let array = runtime.heap.decont(arguments[0])
		try ShapedForms.refuseSizeChange(&runtime, array, "splice")
		if runtime.heap.isPacked(array) {
			return try splicePacked(&runtime, array, arguments)
		}
		if runtime.isLazyList(array) && spliceNeedsCount(&runtime, arguments) {
			try runtime.refuseLazy(array, ".elems")
		}
		// prefix: the elements computed so far; see the reach below.
		var elements = runtime.heap.reifiedCount(array.ref)
		let offset = try spliceNumber(&runtime, arguments, 1, defaultValue: 0, elements: elements)
		let sizeIsRest = arguments.count < 3 || isWhatever(&runtime, arguments[2])
		if runtime.isLazyList(array) {
			if offset < 0 {
				try runtime.refuseLazy(array, ".elems")
			} else {
				_ = try runtime.firstElements(of: array, offset)
			}
			elements = runtime.heap.reifiedCount(array.ref)
		}
		if offset < 0 || offset > elements {
			throw spliceOutOfRange(&runtime, "Offset argument to splice", offset, "0..\(elements)")
		}
		if sizeIsRest && runtime.isLazyList(array) {
			return try spliceRest(&runtime, array, arguments, from: offset)
		}
		let size = try spliceNumber(&runtime, arguments, 2, defaultValue: elements - offset, elements: elements - offset)
		if size < 0 {
			throw spliceOutOfRange(&runtime, "Size argument to splice", size, "0..^\(elements - offset)")
		}
		if runtime.isLazyList(array) {
			// As far as the splice reaches, or to the end of the values.
			let (reach, overflow) = offset.addingReportingOverflow(size)
			_ = try runtime.firstElements(of: array, overflow ? Int.max : reach)
			elements = runtime.heap.reifiedCount(array.ref)
		}
		let removed = min(size, elements - offset)
		// What goes in, in new containers, held until it is in place.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let fresh = try spliceFresh(&runtime, array, arguments)
		// The removed slots go to the result as they are.
		let result = runtime.heap.keep(runtime.makeArray(like: array))
		var index = 0
		while index < removed {
			let storage = runtime.heap.field(array.ref, ListLayout.storage).ref
			runtime.listPush(result, runtime.heap.field(storage, offset + index))
			index += 1
		}
		if removed == 0 && fresh.isEmpty {
			return result
		}
		// Room for the new count, then the slots shifted in place; elements
		// still to come stay behind them.
		let total = elements - removed + fresh.count
		while runtime.heap.reifiedCount(array.ref) < total {
			// A slot that is written over before anybody looks at it.
			runtime.listPush(array, .int(0))
		}
		let storage = runtime.heap.field(array.ref, ListLayout.storage).ref
		var tail: [Value] = []
		index = offset + removed
		while index < elements {
			tail.append(runtime.heap.field(storage, index))
			index += 1
		}
		index = 0
		while index < fresh.count {
			runtime.heap.setField(storage, offset + index, fresh[index])
			index += 1
		}
		index = 0
		while index < tail.count {
			runtime.heap.setField(storage, offset + fresh.count + index, tail[index])
			index += 1
		}
		index = total
		while index < elements {
			runtime.heap.setField(storage, index, .absent)
			index += 1
		}
		runtime.heap.setField(array.ref, ListLayout.count, .int(Int64(total)))
		return result
	}

	// `splice` of an array whose elements have no containers: the same
	// offsets and sizes; the new values are put in as they are, all of them
	// or, when one is of another kind, none.
	static func splicePacked(_ runtime: inout Runtime, _ array: Value, _ arguments: Arguments) throws(Raise) -> Value {
		let elements = runtime.heap.listCount(array.ref)
		let offset = try spliceNumber(&runtime, arguments, 1, defaultValue: 0, elements: elements)
		if offset < 0 || offset > elements {
			throw spliceOutOfRange(&runtime, "Offset argument to splice", offset, "0..\(elements)")
		}
		let size = try spliceNumber(&runtime, arguments, 2, defaultValue: elements - offset, elements: elements - offset)
		if size < 0 {
			throw spliceOutOfRange(&runtime, "Size argument to splice", size, "0..^\(elements - offset)")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var given: [Value] = []
		if arguments.count >= 4 {
			let onto = runtime.typeName(of: array)
			// As for any array: a single positional argument gives its
			// elements, several are one element each.
			let spread = arguments.count == 4 && !runtime.heap.isHash(runtime.heap.decont(arguments[3]))
			var position = 3
			while position < arguments.count {
				given.append(contentsOf: try values(
					&runtime, of: arguments[position], spread: spread, refusing: "splice in", onto: onto))
				position += 1
			}
		}
		let list = runtime.heap.keep(runtime.makeList(given))
		return try runtime.packedSplice(array.ref, at: offset, removing: size, inserting: list)
	}

	// Refuses the values of an argument of `append`, `unshift` or `prepend`
	// of a native array that has no end, as a `Failure`.
	static func refuseLazySources(
		_ runtime: inout Runtime, _ array: Value, _ arguments: Arguments, _ action: String
	) throws(Raise) {
		var position = 1
		while position < arguments.count {
			let content = runtime.heap.decont(arguments[position])
			position += 1
			if (runtime.heap.isList(content) || runtime.isSeq(content) || runtime.isRange(content))
				&& runtime.reach(of: content) >= .lazy
			{
				throw runtime.asFailure(runtime.lazyListRefused(action, onto: runtime.typeName(of: array)))
			}
		}
	}

	// Only an array that is there can be spliced, at an offset and by a
	// size that are integers, `*` or code. Any other call matches no
	// candidate; an undefined variable does not become an array.
	static func checkSpliceCall(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) {
		var fits = false
		if arguments.count > 0 {
			let content = runtime.heap.decont(arguments[0])
			fits = runtime.heap.isDefined(content) && runtime.heap.isArray(content)
		}
		var position = 1
		while fits && position < min(arguments.count, 3) {
			let given = runtime.heap.decont(arguments[position])
			position += 1
			// A plain integer is the usual case; the questions below copy
			// the runtime to be asked.
			if given.isInt || given.isNativeInt || given.isBool {
				continue
			}
			if !isWhatever(&runtime, given) && !runtime.heap.isInvocable(given) {
				fits = runtime.heap.isDefined(given) && runtime.typeConforms(runtime.heap.typeID(of: given), to: .int)
			}
		}
		if fits {
			return
		}
		var shown: [String] = []
		var index = 0
		while index < arguments.count {
			let content = runtime.heap.decont(arguments[index])
			shown.append("\(runtime.typeName(of: content)):\(runtime.heap.isDefined(content) ? "D" : "U")")
			index += 1
		}
		throw runtime.raise(
			.multiNoMatch,
			"Cannot resolve caller splice(\(shown.joined(separator: ", "))); none of these signatures matches")
	}

	// The offset or the size of a splice, the argument at `position`:
	// `defaultValue` when it is missing or `*`, what code answers when it
	// is given `elements`, cut to an integer, an integer as it is.
	static func spliceNumber(
		_ runtime: inout Runtime, _ arguments: Arguments, _ position: Int, defaultValue: Int, elements: Int
	) throws(Raise) -> Int {
		if position >= arguments.count {
			return defaultValue
		}
		var given = runtime.heap.decont(arguments[position])
		if given.isInt {
			// The usual argument, with nothing to ask the heap about.
			return Int(given.intValue)
		}
		if given.isObject && runtime.heap.typeID(of: given) == .whatever {
			// `*` as the offset is the end of the array, as the size the rest.
			return position == 1 ? elements : defaultValue
		}
		if runtime.heap.isInvocable(given) {
			given = runtime.heap.keep(try runtime.call(given, [.int(Int64(elements))]))
		}
		var number = runtime.heap.plainInt(try runtime.numify(runtime.heap.decont(given)))
		if !number.isInt && !runtime.heap.isBigInt(number) {
			// Code may answer a fraction.
			let whole = runtime.heap.keep(number)
			number = runtime.heap.plainInt(try runtime.callMethod(runtime.symbols.intern("Int"), on: whole))
		}
		return number.isInt ? Int(number.intValue) : Int.max
	}

	// Whether a splice needs the number of elements before it can tell
	// what it takes: `*` as the offset, or code as the offset or the size.
	static func spliceNeedsCount(_ runtime: inout Runtime, _ arguments: Arguments) -> Bool {
		if arguments.count > 1 {
			let offset = runtime.heap.decont(arguments[1])
			if isWhatever(&runtime, offset) || runtime.heap.isInvocable(offset) {
				return true
			}
		}
		return arguments.count > 2 && runtime.heap.isInvocable(runtime.heap.decont(arguments[2]))
	}

	// Whether an argument is `*`.
	static func isWhatever(_ runtime: inout Runtime, _ value: Value) -> Bool {
		let content = runtime.heap.decont(value)
		return content.isObject && runtime.heap.typeID(of: content) == .whatever
	}

	// The new elements of a splice, each in a new container: a single new
	// argument that is positional gives its elements, several are one
	// element each. A lazy source is refused. Kept alive by the caller's
	// scope.
	static func spliceFresh(_ runtime: inout Runtime, _ array: Value, _ arguments: Arguments) throws(Raise) -> [Value] {
		var fresh: [Value] = []
		if arguments.count == 4 {
			// A hash is one element, not its pairs.
			let spread = !runtime.heap.isHash(runtime.heap.decont(arguments[3]))
			// A refusal of a lazy source names the type of the array.
			var onto = "Array"
			if let typed = runtime.typedContainerObject(of: array) {
				onto = runtime.typeName(of: typed)
			}
			for value in try values(&runtime, of: arguments[3], spread: spread, refusing: "splice in", onto: onto) {
				fresh.append(try spliceContainer(&runtime, array, value))
			}
		} else if arguments.count > 4 {
			var position = 3
			while position < arguments.count {
				for value in try values(&runtime, of: arguments[position], spread: false, refusing: "splice in") {
					fresh.append(try spliceContainer(&runtime, array, value))
				}
				position += 1
			}
		}
		return fresh
	}

	// A splice without a size of an array with elements still to come:
	// the elements from `offset` on and the part still to come go to the
	// result as they are, nothing of that part computed; the new elements
	// take their place at the end of the array, which has no part to come
	// any more.
	static func spliceRest(
		_ runtime: inout Runtime, _ array: Value, _ arguments: Arguments, from offset: Int
	) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let fresh = try spliceFresh(&runtime, array, arguments)
		let result = runtime.heap.keep(runtime.makeArray(like: array))
		// prefix: the part still to come moves to the result below.
		let elements = runtime.heap.reifiedCount(array.ref)
		var index = offset
		while index < elements {
			let storage = runtime.heap.field(array.ref, ListLayout.storage).ref
			runtime.listPush(result, runtime.heap.field(storage, index))
			index += 1
		}
		runtime.heap.setField(result.ref, ListLayout.pending, runtime.heap.field(array.ref, ListLayout.pending))
		runtime.heap.setField(array.ref, ListLayout.pending, .absent)
		index = offset
		while index < elements {
			// An array that has no elements has no storage either.
			let storage = runtime.heap.field(array.ref, ListLayout.storage).ref
			runtime.heap.setField(storage, index, .absent)
			index += 1
		}
		runtime.heap.setField(array.ref, ListLayout.count, .int(Int64(offset)))
		for container in fresh {
			runtime.listPush(array, container)
		}
		return result
	}

	static func spliceOutOfRange(_ runtime: inout Runtime, _ what: String, _ got: Int, _ range: String) -> Raise {
		runtime.raise(
			.outOfRange,
			"\(what) out of range. Is: \(got), should be in \(range)",
			fields: [
				FaultField("what", .string(what)), FaultField("got", .integer(got)),
				FaultField("range", .string(range)),
			])
	}

	// A new container holding a value, as an element of the array.
	static func spliceContainer(_ runtime: inout Runtime, _ array: Value, _ value: Value) throws(Raise) -> Value {
		// `Nil` goes in as `Any`: it does not stand for the default here.
		var given = value
		if runtime.heap.decont(value) == runtime.nilValue {
			given = .object(runtime.types.typeObject(of: .any))
		}
		let own = runtime.heap.field(array.ref, ListLayout.descriptor)
		let descriptor = own.isObject ? own.ref : runtime.core.defaultDescriptor
		let container = runtime.heap.keep(runtime.makeScalar(descriptor: descriptor))
		do {
			try runtime.assign(given, to: container)
		} catch {
			// The condition of a subset runs code; what stops it may say
			// nothing about the value.
			if Support.mustPassOn(runtime) {
				throw error
			}
			throw spliceRefused(&runtime, array, given, error)
		}
		return container
	}

	// The refusal of a value by the type of the elements, as `splice` says
	// it. A new container refuses a value for its type only, so an array
	// without one passes the error on.
	static func spliceRefused(_ runtime: inout Runtime, _ array: Value, _ value: Value, _ error: Raise) -> Raise {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		guard let declared = runtime.listElementType(array) else {
			return error
		}
		let expected = runtime.heap.keep(declared)
		let got = runtime.heap.keep(runtime.typeObject(of: runtime.heap.decont(value)))
		let action = runtime.heap.keep(runtime.heap.makeStr("splice"))
		let gotName = runtime.typeName(of: got)
		let exception = runtime.heap.keep(
			runtime.makeException(
				.typeCheckSplice,
				message: "Type check failed in splice; expected \(runtime.typeName(of: expected)) but got \(gotName) (\(gotName))",
				fields: [(name: "action", value: action), (name: "got", value: got), (name: "expected", value: expected)]
			)
		)
		return runtime.raise(exception: exception)
	}

	// MARK: Hashes

	// The hash a `push` or `append` works on, or nil for anything else. A
	// variable declared to hold a hash, with nothing in it yet, gets one.
	static func hashTarget(_ runtime: inout Runtime, _ invocant: Value) throws(Raise) -> Value? {
		let content = runtime.heap.decont(invocant)
		if invocant.isContainer && content.isObject && !runtime.heap.isDefined(content)
			&& runtime.types.isSubtype(runtime.heap.typeID(of: content), of: .hash)
		{
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let fresh = runtime.heap.keep(runtime.vivifiedContent(for: invocant, positional: false))
			try runtime.assign(fresh, to: invocant)
			return runtime.heap.decont(invocant)
		}
		guard runtime.heap.isHash(content), runtime.heap.isDefined(content),
			runtime.types.isSubtype(runtime.heap.typeID(of: content), of: .hash)
		else {
			return nil
		}
		return content
	}

	// `Hash.push` and `Hash.append`: the arguments are pairs, or keys and
	// values one after the other (a single list argument gives them as its
	// elements, unless it sits in a container, which makes it one key). A
	// key that is there already turns its value into an array that the new
	// one joins; `append` spreads the values it adds. A key without a value
	// at the end is warned about and left out. A lazy list as
	// the only argument gives a `Failure`, and nothing is added.
	static func hashAdd(_ runtime: inout Runtime, _ hash: Value, _ arguments: Arguments, append: Bool) throws(Raise) {
		// What is taken out of an argument is held until it is in place.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let isSingle = arguments.count == 2
		if isSingle {
			// One pair is the usual call, and needs none of the rest.
			let content = runtime.heap.decont(arguments[1])
			if runtime.heap.isPair(content), !runtime.heap.header(of: content.ref).isTypeObject {
				try hashJoin(
					&runtime, hash, runtime.heap.pairKey(content.ref), runtime.heap.pairValue(content.ref), append: append)
				return
			}
		}
		let method = append ? "append" : "push"
		var given: [Value] = []
		// Whether every value is an argument itself, held by the call.
		var areArguments = true
		var position = 1
		while position < arguments.count {
			let argument = arguments[position]
			position += 1
			let content = runtime.heap.decont(argument)
			let spreads = isSingle && !argument.isContainer && runtime.heap.isIterable(content)
			guard spreads || runtime.heap.isSlip(content) else {
				given.append(argument)
				continue
			}
			if spreads && runtime.reach(of: content) >= .lazy {
				throw runtime.asFailure(runtime.lazyListRefused("." + method, onto: hashTypeName(&runtime, hash)))
			}
			given.append(contentsOf: try values(&runtime, of: argument, spread: spreads))
			areArguments = false
		}
		if !areArguments {
			// Storing can run code of the program (the `.Str` or `.WHICH`
			// of a key), which can change the argument the values came
			// from: a list of their own keeps them.
			let items = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: given.count))
			for value in given {
				runtime.listPush(items, value)
			}
		}
		var previous: Value? = nil
		for item in given {
			let content = runtime.heap.decont(item)
			if let key = previous {
				try hashJoin(&runtime, hash, key, item, append: append)
				previous = nil
			} else if runtime.heap.isPair(content) && !Support.isTypeObject(runtime, content) {
				try hashJoin(
					&runtime, hash, runtime.heap.pairKey(content.ref), runtime.heap.pairValue(content.ref), append: append)
			} else {
				previous = item
			}
		}
		if previous != nil {
			let text = "Trailing item in \(hashTypeName(&runtime, hash)).\(method)"
			try Support.warn(&runtime, text)
		}
	}

	// The name of the type of a hash, with the type its values are held to
	// (`Hash[Int]`).
	static func hashTypeName(_ runtime: inout Runtime, _ hash: Value) -> String {
		let typed = runtime.typedContainerObject(of: hash)
		return runtime.typeName(of: typed ?? hash)
	}

	// Puts a value under a key of a hash, as a second value of the key
	// when it has one. What the key reads as decides, so the value for a
	// missing key goes to the default of the hash when that is an array
	// (`is default([])`), and the hash stays without the key; in a hash of
	// arrays (`my Array %h`) it begins a new one. Both are held here: the
	// pair they came from can sit in a variable, which the code a key runs
	// may give another value.
	static func hashJoin(_ runtime: inout Runtime, _ hash: Value, _ key: Value, _ value: Value, append: Bool) throws(Raise) {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(key)
		runtime.heap.protect(value)
		// The key is checked and turned into one of the declared type
		// here, which can run code: the hash is read after it.
		let name = try runtime.hashKey(key, in: hash)
		let slot = runtime.hashFind(hash.ref, name)
		// The default is read here field by field: asking the runtime for
		// it costs every new key a call. A hash without a descriptor of its
		// own has `Any`, which is no array.
		var found = Value.absent
		if !slot.isAbsent {
			found = runtime.heap.decont(slot)
		} else {
			let descriptor = runtime.heap.field(hash.ref, HashLayout.descriptor)
			if descriptor.isObject {
				found = runtime.heap.field(descriptor.ref, DescriptorLayout.defaultValue)
			}
		}
		let current = runtime.heap.keep(found)
		if runtime.heap.isArray(current) {
			try arrayAdd(&runtime, current, value, spread: append)
			return
		}
		if current.isObject, runtime.heap.header(of: current.ref).isTypeObject, runtime.heap.typeID(of: current) != .any,
			runtime.types.isSubtype(runtime.heap.typeID(of: current), of: .array)
		{
			let array = runtime.heap.keep(try runtime.callMethod(runtime.symbols.intern("new"), on: current))
			try arrayAdd(&runtime, array, value, spread: append)
			try runtime.hashStore(hash.ref, key: name, array)
			return
		}
		if slot.isAbsent {
			try runtime.hashStore(hash.ref, key: name, value)
			return
		}
		let array = runtime.heap.keep(runtime.makeArray())
		try arrayAdd(&runtime, array, current, spread: append)
		try arrayAdd(&runtime, array, value, spread: append)
		// The array is a value like any other to the type the hash holds
		// its values to; refused, it leaves the one there was.
		try runtime.hashStore(hash.ref, key: name, array)
	}

	// Adds a value to an array as one element, or with `spread` the values
	// it holds; a slip gives its elements either way. Both values lie in
	// rooted memory.
	static func arrayAdd(_ runtime: inout Runtime, _ array: Value, _ value: Value, spread: Bool) throws(Raise) {
		let content = runtime.heap.decont(value)
		guard runtime.heap.isSlip(content) || (spread && runtime.heap.isIterable(content)) else {
			// One value: no list of them has to be made.
			try runtime.arrayPush(array, value)
			return
		}
		for each in try values(&runtime, of: value, spread: spread) {
			try runtime.arrayPush(array, each)
		}
	}

	// MARK: Helpers

	// A defined value that is no list (a number, a string, a hash that
	// cannot change) has no such method: the call matches no candidate.
	// The arguments are shown by type and definedness.
	static func rejectNonList(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) {
		let content = runtime.heap.decont(arguments[0])
		if !runtime.heap.isDefined(content) || runtime.heap.isList(content) || runtime.isRange(content) {
			return
		}
		func shown(_ runtime: borrowing Runtime, _ value: Value) -> String {
			let content = runtime.heap.decont(value)
			return "\(runtime.typeName(of: content)):\(runtime.heap.isDefined(content) ? "D" : "U")"
		}
		var rest: [String] = []
		var index = 1
		while index < arguments.count {
			rest.append(shown(runtime, arguments[index]))
			index += 1
		}
		throw runtime.raise(
			.multiNoMatch,
			"Cannot resolve caller \(method)(\(shown(runtime, content)): \(rest.joined(separator: ", "))); "
				+ "none of these signatures matches:\n    (Any:U \\SELF:: |values)")
	}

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
			// Of the type of elements the variable is declared with.
			let fresh = runtime.heap.keep(runtime.vivifiedContent(for: invocant, positional: true))
			try runtime.assign(fresh, to: invocant)
			return runtime.heap.decont(invocant)
		}
		if runtime.heap.isDefined(content) && !runtime.heap.isList(content) && !runtime.isRange(content) {
			// A value that is no list at all has no such method.
			throw runtime.fail(.methodNotFound, "No such method '\(method)' for invocant of type '\(runtime.typeName(of: content))'")
		}
		throw immutable(&runtime, content, method)
	}

	// `pop` and `shift` of a list or a range refuse the change whatever
	// they were passed, before the arguments are counted.
	static func refuseImmutable(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) {
		guard arguments.count > 0 else {
			return
		}
		let content = runtime.heap.decont(arguments[0])
		guard runtime.heap.isDefined(content), !runtime.heap.isArray(content),
			runtime.heap.isList(content) || runtime.isRange(content)
		else {
			return
		}
		throw immutable(&runtime, content, method)
	}

	// The refusal to change a list or a range. The type named is the one
	// whose methods refuse: `List` for every list (a slip and a class
	// derived from `List` too), `Range` for a range.
	static func immutable(_ runtime: inout Runtime, _ content: Value, _ method: String) -> Raise {
		let typename = runtime.isRange(content) ? "Range" : "List"
		return runtime.raise(
			.immutable,
			"Cannot call '\(method)' on an immutable '\(typename)'",
			fields: [FaultField("typename", .string(typename)), FaultField("method", .string(method))]
		)
	}

	// The values an argument stands for: a slip gives its elements, a
	// positional argument too when `spread` is set, anything else is one
	// value. A `Seq` or a `Range` spread gives all it holds. Values still
	// to come are computed; with `refusing`, the action a refusal names,
	// lazy ones are refused instead. Everything returned is held by the
	// argument, or by the scope of the caller, so it stays alive.
	static func values(
		_ runtime: inout Runtime, of argument: Value, spread: Bool, refusing action: String? = nil, onto: String = "Array"
	) throws(Raise) -> [Value] {
		var content = runtime.heap.decont(argument)
		let walked = spread || runtime.heap.isSlip(content)
		if walked, let action, runtime.heap.isList(content) || runtime.isSeq(content) || runtime.isRange(content) {
			try runtime.refuseLazy(content, action, onto: onto)
		}
		if spread && (runtime.isSeq(content) || runtime.isRange(content)) {
			// The list of a range (`'a'..'c'`) is held by nothing else.
			content = runtime.heap.keep(try runtime.reify(content))
		} else if spread && runtime.heap.isHash(content) && !Support.isTypeObject(runtime, content) {
			// A hash gives its pairs; the list of them is held by the
			// scope of the caller.
			content = runtime.heap.keep(runtime.hashPairs(content.ref))
		}
		guard runtime.heap.isList(content), walked else {
			return [argument]
		}
		try runtime.forceWhole(content, "list", onto: "List")
		var result: [Value] = []
		var index = 0
		while index < runtime.heap.listCount(content.ref) {
			result.append(runtime.listValue(content.ref, index))
			index += 1
		}
		return result
	}

	static func appendValues(
		_ runtime: inout Runtime, _ array: Value, _ arguments: Arguments, spread: Bool, action: String?
	) throws(Raise) {
		// Several values for an array that holds its elements to a type:
		// one of them may be refused, and then none is added. One value
		// that is refused has added nothing anyway, and an array without
		// a type refuses nothing, so neither pays for this: the push of
		// one value asks one question here and goes straight on.
		if arguments.count > 2 || spread {
			if try appendAllOrNone(&runtime, array, arguments, spread: spread, action: action) {
				return
			}
		}
		try appendEach(&runtime, array, arguments, spread: spread, action: action)
	}

	// `appendValues` for several values and an array that holds its
	// elements to a type: the containers are made in an array of their
	// own, and taken over once every value has been accepted. Returns
	// false, having done nothing, for every other array.
	@inline(never)
	static func appendAllOrNone(
		_ runtime: inout Runtime, _ array: Value, _ arguments: Arguments, spread: Bool, action: String?
	) throws(Raise) -> Bool {
		guard !runtime.heap.isPacked(array), holdsToType(runtime, array) else {
			return false
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let fresh = runtime.heap.keep(runtime.makeArray(like: array))
		try appendEach(&runtime, fresh, arguments, spread: spread, action: action)
		var position = 0
		while position < runtime.heap.reifiedCount(fresh.ref) {
			runtime.listPush(array, runtime.heap.listSlot(fresh.ref, Int64(position)))
			position += 1
		}
		return true
	}

	// Adds the values of the arguments one by one; a value that is refused
	// leaves the ones before it in the array. Inlined, so that the push
	// of one value runs this code where `appendValues` stands, without a
	// call between them.
	@inline(__always)
	static func appendEach(
		_ runtime: inout Runtime, _ array: Value, _ arguments: Arguments, spread: Bool, action: String?
	) throws(Raise) {
		// The pairs of a hash argument are held until they are in place.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		// Only a single argument outside of a container gives its elements;
		// of several, each is one element.
		let single = arguments.count == 2
		var position = 1
		while position < arguments.count {
			let spreads = spread && single && !arguments[position].isContainer
			for value in try values(&runtime, of: arguments[position], spread: spreads, refusing: action) {
				try runtime.arrayPush(array, value)
			}
			position += 1
		}
	}

	// Whether the elements of an array are held to a type, so that a value
	// can be refused. Read field by field, which copies nothing.
	static func holdsToType(_ runtime: borrowing Runtime, _ array: Value) -> Bool {
		let descriptor = runtime.heap.field(array.ref, ListLayout.descriptor)
		guard descriptor.isObject else {
			return false
		}
		let constraint = runtime.heap.field(descriptor.ref, DescriptorLayout.constraint)
		guard constraint.isObject else {
			return false
		}
		let type = runtime.heap.typeID(of: constraint)
		return type != .mu && type != .any
	}

	// Pushes the new elements after the old ones, then rotates the storage
	// so that they stand in front. The rotation only moves slots that are
	// held by the storage, and allocates nothing.
	// prefix: elements still to come stay behind the new ones, which go in
	// front of those the array has.
	static func prependValues(_ runtime: inout Runtime, _ array: Value, _ arguments: Arguments, spread: Bool) throws(Raise) {
		if runtime.heap.isPacked(array) {
			// The values go into an array of their own first, so that
			// nothing is added when one of them is refused.
			try refuseLazySources(&runtime, array, arguments, ".unshift")
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let fresh = runtime.heap.keep(NativeArrays.makeEmpty(&runtime, like: array, capacity: arguments.count - 1))
			try appendValues(&runtime, fresh, arguments, spread: spread, action: nil)
			_ = try runtime.packedSplice(array.ref, at: 0, removing: 0, inserting: fresh)
			return
		}
		let before = runtime.heap.reifiedCount(array.ref)
		if holdsToType(runtime, array) {
			// As for a native array: the containers are made in an array of
			// their own, and taken over once every value has been accepted.
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let fresh = runtime.heap.keep(runtime.makeArray(like: array))
			try appendEach(&runtime, fresh, arguments, spread: spread, action: nil)
			var position = 0
			while position < runtime.heap.reifiedCount(fresh.ref) {
				runtime.listPush(array, runtime.heap.listSlot(fresh.ref, Int64(position)))
				position += 1
			}
		} else {
			try appendEach(&runtime, array, arguments, spread: spread, action: nil)
		}
		let total = runtime.heap.reifiedCount(array.ref)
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
