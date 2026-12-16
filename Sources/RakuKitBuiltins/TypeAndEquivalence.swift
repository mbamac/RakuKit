// `eqv`, `isa`, `defined` and the `ACCEPTS` methods smartmatch calls.

import RakuKitCore

/// Installs `eqv`, `defined`, `.isa` and the `ACCEPTS` methods into a
/// runtime. Called from `installBuiltins(into:)`.
func installTypeAndEquivalenceBuiltins(into runtime: inout Runtime) {
	TypeAndEquivalence.install(into: &runtime)
}

enum TypeAndEquivalence {
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("infix:<eqv>", infixEquivalent)
		runtime.registerRoutine("defined", routineDefined)
		runtime.declareSignature(of: "defined", RoutineSignature("(Mu, *%)", required: 1, most: 1))
		runtime.addMethod("isa", to: .mu, muIsa)
		// A defined invocant of `Mu` is accepted only by being the same
		// thing; the types with their own idea of a match override it.
		runtime.addMethod("ACCEPTS", to: .mu, muAccepts)
		runtime.addMethod("ACCEPTS", to: .bool, boolAccepts)
		runtime.addMethod("ACCEPTS", to: .str, strAccepts)
		runtime.addMethod("ACCEPTS", to: .int, numericAccepts)
		runtime.addMethod("ACCEPTS", to: .num, numericAccepts)
		runtime.addMethod("ACCEPTS", to: .rat, numericAccepts)
		runtime.addMethod("ACCEPTS", to: .fatRat, numericAccepts)
		runtime.addMethod("ACCEPTS", to: .pair, pairAccepts)
		runtime.addMethod("ACCEPTS", to: .list, listAccepts)
		runtime.addMethod("ACCEPTS", to: .seq, seqAccepts)
		runtime.addMethod("defined", to: .slip, slipDefined)
		runtime.registerRoutine("TYPE-ACCEPTS", routineTypeAccepts)
	}

	// `TYPE-ACCEPTS(type, topic)`: what a type object accepts, for the
	// `ACCEPTS` methods written in the language whose invocant is a type
	// object (a subset of a hash must still meet its condition).
	static func routineTypeAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "TYPE-ACCEPTS", &runtime)
		return try typeAccepts(&runtime, runtime.heap.decont(arguments[0]), arguments[1])
	}

	// MARK: eqv

	static func infixEquivalent(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count < 2 {
			// Nothing, or one thing, is equivalent to itself.
			return .bool(true)
		}
		try Support.expect(2, arguments, "infix:<eqv>", &runtime)
		// A junction is compared through each of its values.
		if runtime.isJunction(arguments[0]) {
			throw runtime.junctionRefused(arguments[0])
		}
		if runtime.isJunction(arguments[1]) {
			throw runtime.junctionRefused(arguments[1])
		}
		// Two different lazy objects of one type would have to be read to
		// an end neither may have. One lazy operand, or two of different
		// types, are told apart without reading (`equivalent`).
		let left = runtime.heap.decont(arguments[0])
		let right = runtime.heap.decont(arguments[1])
		if left != right, isLazyOperand(runtime, left), isLazyOperand(runtime, right),
			runtime.heap.typeID(of: left) == runtime.heap.typeID(of: right)
		{
			throw runtime.lazyListRefused("eqv")
		}
		return .bool(equivalent(&runtime, arguments[0], arguments[1]))
	}

	// Whether an operand of `eqv` is a `Seq` or a positional object that
	// gives its values on demand and says so.
	static func isLazyOperand(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		(runtime.isSeq(value) || runtime.heap.isList(value)) && runtime.isLazySource(value)
	}

	/// Two values are equivalent when they have exactly the same type and
	/// equal content. Positional objects compare element by element, a
	/// container counts as what it holds, and type objects are equal only
	/// to themselves. Paths and captures compare by what they hold
	/// (`Paths.equivalent`, `Captures.equivalent`), versions by their order
	/// (`Versions.equivalent`). Anything else
	/// compares as `===` does.
	static func equivalent(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) -> Bool {
		let a = runtime.heap.decont(lhs)
		let b = runtime.heap.decont(rhs)
		if a.isAbsent || b.isAbsent {
			if a.isAbsent && b.isAbsent {
				return true
			}
			// An array element nobody assigned is an `Any` type object.
			let other = a.isAbsent ? b : a
			return Support.isTypeObject(runtime, other) && runtime.heap.typeID(of: other) == .any
		}
		let leftIsType = Support.isTypeObject(runtime, a)
		let rightIsType = Support.isTypeObject(runtime, b)
		if leftIsType || rightIsType {
			return leftIsType && rightIsType && runtime.heap.typeID(of: a) == runtime.heap.typeID(of: b)
		}
		if runtime.heap.isList(a) && runtime.heap.isList(b) {
			if a == b {
				return true
			}
			guard runtime.heap.typeID(of: a) == runtime.heap.typeID(of: b) else {
				return false
			}
			// The elements computed so far say nothing about the rest: a
			// lazy object is equivalent to itself only.
			if runtime.reach(of: a) >= .lazy || runtime.reach(of: b) >= .lazy {
				return false
			}
			// Elements nobody called lazy are computed as far as the
			// comparison goes: one past the end of the shorter list.
			var index = 0
			do {
				while true {
					let inLeft = try runtime.firstElements(of: a, index + 1) > index
					let inRight = try runtime.firstElements(of: b, index + 1) > index
					if inLeft != inRight {
						return false
					}
					if !inLeft {
						return true
					}
					let left = runtime.heap.listSlot(a.ref, Int64(index))
					let right = runtime.heap.listSlot(b.ref, Int64(index))
					if !equivalent(&runtime, left, right) {
						return false
					}
					index += 1
				}
			} catch {
				// A list whose values cannot be computed is equivalent to
				// nothing; its failure is dropped.
				if runtime.takeFailure() == nil {
					_ = runtime.takeFault()
				}
				return false
			}
		}
		// Sequences: the values of both, in order. One that is lazy is
		// not read, and is equivalent to itself only.
		if runtime.isSeq(a) && runtime.isSeq(b) {
			if a == b {
				return true
			}
			if runtime.isLazySource(a) || runtime.isLazySource(b) {
				return false
			}
			do {
				// The values a sequence has produced stay with it, so
				// both lists live as long as the operands.
				let left = try runtime.reify(a)
				let right = try runtime.reify(b)
				return equivalent(&runtime, left, right)
			} catch {
				// A sequence that cannot be read is equivalent to
				// nothing; its failure is dropped.
				if runtime.takeFailure() == nil {
					_ = runtime.takeFault()
				}
				return false
			}
		}
		// Pairs: equivalent keys and equivalent values.
		if runtime.heap.isPair(a) && runtime.heap.isPair(b) {
			if a == b {
				return true
			}
			guard runtime.heap.typeID(of: a) == runtime.heap.typeID(of: b) else {
				return false
			}
			return equivalent(&runtime, runtime.heap.pairKey(a.ref), runtime.heap.pairKey(b.ref))
				&& equivalent(&runtime, runtime.heap.pairValue(a.ref), runtime.heap.pairValue(b.ref))
		}
		// Hashes: the same type, the same keys, equivalent values under
		// each key; the order of the keys does not matter.
		if runtime.heap.isHash(a) && runtime.heap.isHash(b) {
			if a == b {
				return true
			}
			guard runtime.heap.typeID(of: a) == runtime.heap.typeID(of: b),
				runtime.heap.hashCount(a.ref) == runtime.heap.hashCount(b.ref)
			else {
				return false
			}
			var entry = 0
			while entry < runtime.heap.hashEntryCount(a.ref) {
				let key = runtime.heap.hashEntryKey(a.ref, entry)
				if !key.isAbsent {
					let other = runtime.hashFind(b.ref, runtime.heap.string(of: key))
					if other.isAbsent
						|| !equivalent(&runtime, runtime.heap.hashEntrySlot(a.ref, entry), other)
					{
						return false
					}
				}
				entry += 1
			}
			return true
		}
		if Paths.isPath(runtime, a) && Paths.isPath(runtime, b) {
			return Paths.equivalent(runtime, a, b)
		}
		if Captures.isCapture(runtime, a) && Captures.isCapture(runtime, b) {
			return Captures.equivalent(&runtime, a, b)
		}
		if Versions.isVersion(runtime, a) && Versions.isVersion(runtime, b) {
			return Versions.equivalent(&runtime, a, b)
		}
		if runtime.isRange(a) && runtime.isRange(b) {
			return RangeMethods.equivalent(&runtime, a, b)
		}
		if ValueIdentity.identical(&runtime, a, b) {
			return true
		}
		// Two instances of one class are equivalent when their `.raku`
		// forms are the same text.
		if a.isObject && b.isObject && runtime.heap.typeID(of: a) == runtime.heap.typeID(of: b)
			&& runtime.types.isClass(runtime.heap.typeID(of: a))
		{
			return sameRakuForm(&runtime, a, b)
		}
		return false
	}

	// Whether two values have the same `.raku` text. A `.raku` that fails
	// makes them different; its failure is dropped.
	static func sameRakuForm(_ runtime: inout Runtime, _ a: Value, _ b: Value) -> Bool {
		let raku = runtime.symbols.intern("raku")
		do {
			let left = try runtime.stringify(runtime.callMethod(raku, on: a))
			let right = try runtime.stringify(runtime.callMethod(raku, on: b))
			return left == right
		} catch {
			if runtime.takeFailure() == nil {
				_ = runtime.takeFault()
			}
			return false
		}
	}

	// MARK: defined and isa

	static func routineDefined(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "defined", &runtime)
		let content = runtime.heap.decont(arguments[0])
		if runtime.heap.isSlip(content) && !Support.isTypeObject(runtime, content) {
			return .bool(try runtime.firstElements(of: content, 1) > 0)
		}
		if runtime.isFailure(content) {
			// Asking whether a `Failure` is defined handles it, as the
			// method `defined` does.
			runtime.markHandled(content)
			return .bool(false)
		}
		return .bool(runtime.heap.isDefined(content))
	}

	// `.defined` of a `Slip`: an empty one, `Empty` above all, counts as
	// undefined, so that a conditional that ran no branch gives a value
	// that is not defined.
	static func slipDefined(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.heap.isSlip(invocant), !Support.isTypeObject(runtime, invocant) else {
			return .bool(false)
		}
		return .bool(try runtime.firstElements(of: invocant, 1) > 0)
	}

	// `isa` takes a type object or the name of a type. A name nobody
	// defined is not an error, it is just not a type the invocant is. Roles
	// are not classes, so the check follows inheritance only.
	static func muIsa(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count != 2 {
			throw runtime.raise(.multiNoMatch, isaCallFailure(&runtime, arguments))
		}
		let own = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		if own == .null {
			return .bool(false)
		}
		let wanted = runtime.heap.decont(arguments[1])
		let target: TypeID?
		if Support.isTypeObject(runtime, wanted) {
			target = runtime.heap.typeID(of: wanted)
		} else if runtime.heap.isStr(wanted) {
			target = runtime.findType(named: runtime.heap.string(of: wanted))
		} else {
			target = nil
		}
		guard let target, target != .null else {
			return .bool(false)
		}
		// A role is composed into a class, it is not one of its parents.
		if runtime.types.isRole(target) && own != target {
			return .bool(false)
		}
		return .bool(runtime.types.isSubtype(own, of: target))
	}

	// The message of a call with the wrong number of arguments: the
	// arguments are shown by type and definedness.
	static func isaCallFailure(_ runtime: inout Runtime, _ arguments: Arguments) -> String {
		func shown(_ runtime: borrowing Runtime, _ value: Value) -> String {
			"\(runtime.typeName(of: value)):\(Support.isTypeObject(runtime, runtime.heap.decont(value)) ? "U" : "D")"
		}
		var rest: [String] = []
		var index = 1
		while index < arguments.count {
			rest.append(shown(runtime, arguments[index]))
			index += 1
		}
		let invocant = arguments.count > 0 ? shown(runtime, arguments[0]) : "Mu:U"
		return "Cannot resolve caller isa(\(invocant): \(rest.joined(separator: ", "))); none of these signatures matches:\n"
			+ "    (Mu \\SELF:: Mu $type, *%_ --> Bool)\n"
			+ "    (Mu \\SELF:: Str:D $name, *%_ --> Bool)"
	}

	// MARK: ACCEPTS

	// What a type object accepts: any value whose type is that type or
	// inherits from it. A subset also needs its condition to hold, after
	// the type it was declared of has accepted the value.
	static func typeAccepts(_ runtime: inout Runtime, _ type: Value, _ topic: Value) throws(Raise) -> Value {
		let selfType = runtime.heap.typeID(of: type)
		let accepted = try typeAccepts(&runtime, selfType, topic)
		if !accepted && runtime.isJunction(topic) {
			// A junction is not of the type, but its values may be: the
			// match is made with each of them.
			throw runtime.junctionRefused(topic)
		}
		return .bool(accepted)
	}

	static func typeAccepts(_ runtime: inout Runtime, _ selfType: TypeID, _ topic: Value) throws(Raise) -> Bool {
		let content = runtime.heap.decont(topic)
		let topicType = runtime.heap.typeID(of: content)
		if topicType == .null {
			return false
		}
		if runtime.types.isSubset(selfType) {
			let base = runtime.types.directSubsetBase(of: selfType)
			if !(try typeAccepts(&runtime, base, topic)) {
				return false
			}
			let condition = runtime.subsetRefinement(of: selfType)
			if condition.isAbsent {
				return true
			}
			return try runtime.truth(of: runtime.call(condition, [content]))
		}
		// An array or a hash declared with a type for its elements is of
		// `Array[T]` or `Hash[T]`, though the heap knows it as a plain one.
		if runtime.containerElementType(of: selfType) != nil,
			let typed = runtime.typedContainerObject(of: content)
		{
			return runtime.typeConforms(runtime.heap.typeID(of: typed), to: selfType)
		}
		// The built-in roles (`Positional`, `Associative`, `Numeric`...) are
		// types of their own; what does them is decided by `typeConforms`.
		return runtime.typeConforms(topicType, to: selfType)
	}

	static func muAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "ACCEPTS", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return try typeAccepts(&runtime, invocant, arguments[1])
		}
		// A bare `Mu` instance accepts the type object `Mu` itself.
		let topic = runtime.heap.decont(arguments[1])
		if runtime.heap.typeID(of: invocant) == .mu, runtime.heap.typeID(of: topic) == .mu, Support.isTypeObject(runtime, topic) {
			return .bool(true)
		}
		let identical = ValueIdentity.identical(&runtime, invocant, arguments[1])
		if !identical && runtime.isJunction(arguments[1]) {
			// Matched with each value of the junction instead.
			throw runtime.junctionRefused(arguments[1])
		}
		return .bool(identical)
	}

	// A `Bool` accepts everything or nothing, whatever it is matched with.
	static func boolAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "ACCEPTS", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return try typeAccepts(&runtime, invocant, arguments[1])
		}
		return invocant
	}

	// A string accepts what is equal to it as a string.
	static func strAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "ACCEPTS", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return try typeAccepts(&runtime, invocant, arguments[1])
		}
		// A type object is no text, not even the empty one.
		if !runtime.heap.isDefined(runtime.heap.decont(arguments[1])) {
			return .bool(false)
		}
		let topic = try runtime.stringify(arguments[1])
		return .bool(runtime.heap.string(of: invocant) == topic)
	}

	// A pair tests a property of the topic. A hash is accepted when the
	// value of the pair accepts the value under its key; another pair when
	// the keys accept each other and so do the values. Any other topic is
	// asked the method the key names, and is accepted when the answer is
	// as true or as false as the value of the pair: `$path ~~ :e`,
	// `$n ~~ :!is-prime`. A topic without such a method is an error.
	static func pairAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "ACCEPTS", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return try typeAccepts(&runtime, invocant, arguments[1])
		}
		if runtime.isJunction(arguments[1]) {
			// Each value of the junction is asked about the property.
			throw runtime.junctionRefused(arguments[1])
		}
		let accepts = runtime.symbols.intern("ACCEPTS")
		let key = runtime.heap.pairKey(invocant.ref)
		let value = runtime.heap.pairValue(invocant.ref)
		let topic = runtime.heap.decont(arguments[1])
		// The key, the value and what the topic holds stay reachable from
		// the arguments.
		if runtime.heap.isHash(topic) && !Support.isTypeObject(runtime, topic) {
			let name = try runtime.hashKey(key)
			let found = runtime.hashFind(topic.ref, name)
			let given = found.isAbsent ? Value.object(runtime.types.typeObject(of: .any)) : found
			return try runtime.callMethod(accepts, on: value, [given])
		}
		if runtime.heap.isPair(topic) && !Support.isTypeObject(runtime, topic) {
			let otherKey = runtime.heap.pairKey(topic.ref)
			let keyAnswer = try runtime.callMethod(accepts, on: key, [otherKey])
			if !(try runtime.truth(of: keyAnswer)) {
				return .bool(false)
			}
			let otherValue = runtime.heap.pairValue(topic.ref)
			let valueAnswer = try runtime.callMethod(accepts, on: value, [otherValue])
			return .bool(try runtime.truth(of: valueAnswer))
		}
		if !Support.isTypeObject(runtime, topic), topic.isObject, let associative = runtime.findType(named: "Associative"),
			runtime.typeConforms(runtime.heap.typeID(of: topic), to: associative)
		{
			// Any other associative object (a `Bag`, a `Set`): the value
			// it has under the key.
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let found = runtime.heap.keep(try runtime.callMethod(runtime.symbols.intern("AT-KEY"), on: topic, [key]))
			return try runtime.callMethod(accepts, on: value, [found])
		}
		let method = try runtime.stringify(key)
		let symbol = runtime.symbols.intern(method)
		guard runtime.findMethod(symbol, on: topic).isPresent else {
			throw pairMethodNotFound(&runtime, method, topic)
		}
		let answer = try runtime.callMethod(symbol, on: topic)
		let got = try runtime.truth(of: answer)
		let wanted = try runtime.truth(of: runtime.heap.decont(value))
		return .bool(got == wanted)
	}

	// The failure of a smartmatch against a pair whose key names no method
	// of the topic. `topic` lies in rooted memory.
	static func pairMethodNotFound(_ runtime: inout Runtime, _ method: String, _ topic: Value) -> Raise {
		let typeName = runtime.typeName(of: topic)
		let addendum = "Or did you try to smartmatch against a Pair specifically?  If so, then the key of the Pair should be a valid method name, not '\(method)'."
		var text: String
		if runtime.heap.isStr(topic) {
			text = "No such method '\(method)' for string '\(runtime.heap.string(of: topic))'"
		} else {
			text = "No such method '\(method)' for invocant of type '\(typeName)'"
		}
		text = Support.wrapWords(text + ". " + addendum)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let methodName = runtime.heap.keep(runtime.heap.makeStr(method))
		let shownType = runtime.heap.keep(runtime.heap.makeStr(typeName))
		let shownAddendum = runtime.heap.keep(runtime.heap.makeStr(addendum))
		let exception = runtime.heap.keep(
			runtime.makeException(
				.methodNotFound,
				message: text,
				fields: [
					(name: "invocant", value: topic),
					(name: "method", value: methodName),
					(name: "typename", value: shownType),
					(name: "addendum", value: shownAddendum),
					(name: "private", value: .bool(false)),
				]
			))
		return runtime.raise(exception: exception)
	}

	// A list accepts a topic that can be walked when it has as many
	// elements and each of its elements accepts the one at the same place:
	// `(1, Int) ~~ (1, 5)`, `() ~~ ()`. A `Seq` and a `Range` are walked
	// to their end, a hash gives its pairs; a range without an end is not
	// accepted, and neither is a type object of such a type. A topic that
	// cannot be walked gets the list itself as the answer when the list is
	// empty or starts with a match, and false otherwise.
	static func listAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "ACCEPTS", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return try typeAccepts(&runtime, invocant, arguments[1])
		}
		let topic = runtime.heap.decont(arguments[1])
		if topic == invocant {
			return .bool(true)
		}
		if runtime.heap.isJunction(topic) {
			// Matched with each value of the junction.
			throw runtime.junctionRefused(topic)
		}
		if Support.isTypeObject(runtime, topic) {
			let type = runtime.heap.typeID(of: topic)
			if isWalkableType(runtime, type) {
				return .bool(false)
			}
			return try listAnswerForItem(&runtime, invocant)
		}
		guard runtime.heap.isIterable(topic) else {
			return try listAnswerForItem(&runtime, invocant)
		}
		if try isLazyValue(&runtime, topic) {
			return .bool(false)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var elements = topic
		if runtime.isRange(topic) {
			if runtime.isInfiniteRange(topic.ref) {
				return .bool(false)
			}
			elements = runtime.heap.keep(try runtime.reify(topic))
		} else if runtime.isSeq(topic) {
			elements = try runtime.reify(topic)
		} else if runtime.heap.isHash(topic) {
			elements = runtime.heap.keep(runtime.hashPairs(topic.ref))
		}
		guard runtime.heap.isList(elements) else {
			return .bool(false)
		}
		// A lazy list of patterns accepts nothing; one nobody called lazy
		// is computed by the question.
		if try isLazyValue(&runtime, invocant) {
			return .bool(false)
		}
		let count = runtime.heap.listCount(invocant.ref)
		// A `**` among the patterns stands for any number of elements,
		// none included; the lists are then matched with backtracking.
		var hasHyper = false
		var scan = 0
		while scan < count {
			if isHyperWhatever(&runtime, runtime.listValue(invocant.ref, scan)) {
				hasHyper = true
				break
			}
			scan += 1
		}
		if hasHyper {
			return .bool(try matchWithHyper(&runtime, invocant, elements, 0, 0))
		}
		if count != runtime.heap.listCount(elements.ref) {
			return .bool(false)
		}
		let accepts = runtime.symbols.intern("ACCEPTS")
		var index = 0
		// The counts are read again on every turn: `ACCEPTS` is a method
		// call, and it may change either list.
		while index < runtime.heap.listCount(invocant.ref) && index < runtime.heap.listCount(elements.ref) {
			let pattern = runtime.listValue(invocant.ref, index)
			let value = runtime.listValue(elements.ref, index)
			let answer = try runtime.callMethod(accepts, on: pattern, [value])
			if !(try runtime.truth(of: answer)) {
				return .bool(false)
			}
			index += 1
		}
		return .bool(true)
	}

	// A `Seq` accepts as the list of its values does: element by element.
	static func seqAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "ACCEPTS", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return try typeAccepts(&runtime, invocant, arguments[1])
		}
		if runtime.isJunction(arguments[1]) {
			// Matched with each value of the junction.
			throw runtime.junctionRefused(arguments[1])
		}
		// A sequence without an end, or one marked lazy, matches nothing,
		// itself included; neither does a lazy topic.
		if try isLazyValue(&runtime, invocant) {
			return .bool(false)
		}
		if try isLazyValue(&runtime, arguments[1]) {
			return .bool(false)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(try runtime.reify(invocant))
		guard runtime.heap.isList(list) else {
			return .bool(false)
		}
		return try runtime.callMethod(runtime.symbols.intern("ACCEPTS"), on: list, [runtime.heap.decont(arguments[1])])
	}

	// Whether a value says it is lazy (`.is-lazy`); a type object or a
	// value without the method is not.
	static func isLazyValue(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> Bool {
		let content = runtime.heap.decont(value)
		if !runtime.heap.isDefined(content) || !runtime.heap.isIterable(content) {
			return false
		}
		let method = runtime.symbols.intern("is-lazy")
		guard runtime.findMethod(method, on: content).isPresent else {
			return false
		}
		return try runtime.truth(of: runtime.callMethod(method, on: content))
	}

	// Whether a value is the `**` object, not the type object.
	static func isHyperWhatever(_ runtime: inout Runtime, _ value: Value) -> Bool {
		let content = runtime.heap.decont(value)
		return runtime.heap.isDefined(content) && runtime.typeName(of: content) == "HyperWhatever"
	}

	// Matches the patterns from `patternAt` on against the elements from
	// `elementAt` on, where a run of `**` patterns takes any number of
	// elements: each place the rest of the patterns can start is tried.
	// Both lists are kept reachable by the caller.
	static func matchWithHyper(
		_ runtime: inout Runtime, _ patterns: Value, _ elements: Value, _ patternAt: Int, _ elementAt: Int
	) throws(Raise) -> Bool {
		let accepts = runtime.symbols.intern("ACCEPTS")
		var p = patternAt
		var e = elementAt
		while p < runtime.heap.listCount(patterns.ref) {
			let pattern = runtime.listValue(patterns.ref, p)
			if isHyperWhatever(&runtime, pattern) {
				while p < runtime.heap.listCount(patterns.ref)
					&& isHyperWhatever(&runtime, runtime.listValue(patterns.ref, p))
				{
					p += 1
				}
				if p == runtime.heap.listCount(patterns.ref) {
					return true
				}
				while e < runtime.heap.listCount(elements.ref) {
					if try matchWithHyper(&runtime, patterns, elements, p, e) {
						return true
					}
					e += 1
				}
				return false
			}
			if e >= runtime.heap.listCount(elements.ref) {
				return false
			}
			let answer = try runtime.callMethod(accepts, on: pattern, [runtime.listValue(elements.ref, e)])
			if !(try runtime.truth(of: answer)) {
				return false
			}
			p += 1
			e += 1
		}
		return e >= runtime.heap.listCount(elements.ref)
	}

	// Whether instances of a type can be walked as a list of values.
	static func isWalkableType(_ runtime: borrowing Runtime, _ type: TypeID) -> Bool {
		type == .seq || type == .range || runtime.types.isSubtype(type, of: .list)
			|| runtime.types.isSubtype(type, of: .map)
	}

	// What a list answers for a topic that is one item: itself when it is
	// empty or its first element is a match, false otherwise.
	static func listAnswerForItem(_ runtime: inout Runtime, _ list: Value) throws(Raise) -> Value {
		if try runtime.firstElements(of: list, 1) == 0 {
			return list
		}
		let first = runtime.listValue(list.ref, 0)
		if first.isObject && !Support.isTypeObject(runtime, first) && runtime.heap.typeID(of: first) == .match {
			return list
		}
		return .bool(false)
	}

	// A number accepts what is numerically equal to it. A topic that has no
	// numeric value is simply not accepted: smartmatching `'abc' ~~ 5` is
	// not an error.
	static func numericAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "ACCEPTS", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return try typeAccepts(&runtime, invocant, arguments[1])
		}
		let topic = runtime.heap.decont(arguments[1])
		if !runtime.heap.isDefined(topic) {
			return .bool(false)
		}
		let number: Value
		do {
			number = try runtime.numify(topic)
		} catch {
			_ = runtime.takeFault()
			if runtime.heap.isJunction(topic) {
				// Matched with each value of the junction instead.
				throw runtime.junctionRefused(topic)
			}
			return .bool(false)
		}
		switch try runtime.numericOperands(invocant, number) {
		case .ints(let left, let right):
			return .bool(left == right)
		case .integers(let left, let right):
			return .bool(runtime.intCompare(left, right) == 0)
		case .rationals(let left, let right):
			// Rationals are kept reduced, so equal values have equal parts.
			let x = runtime.rationalParts(of: left)
			let y = runtime.rationalParts(of: right)
			if runtime.intCompare(x.numerator, y.numerator) != 0 {
				return .bool(false)
			}
			return .bool(runtime.intCompare(x.denominator, y.denominator) == 0)
		case .nums(let left, let right):
			return .bool(left == right || (left.isNaN && right.isNaN))
		}
	}
}
