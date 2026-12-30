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
		runtime.declareSignature(of: "defined", RoutineSignature(.anything, .named))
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
		// A sequence another reader has taken cannot be compared: the
		// comparison below would drop that failure and answer false.
		if left != right, runtime.isConsumedSeq(left) || runtime.isConsumedSeq(right) {
			throw runtime.seqConsumed()
		}
		if left != right, isLazyOperand(runtime, left), isLazyOperand(runtime, right),
			runtime.heap.typeID(of: left) == runtime.heap.typeID(of: right)
		{
			throw runtime.lazyListRefused("eqv")
		}
		return .bool(try equivalent(&runtime, arguments[0], arguments[1]))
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
	/// (`Versions.equivalent`), complex numbers by the numeric equality of
	/// their parts. A junction compares through its values
	/// (`junctionEquivalent`). Anything else compares as `===` does.
	///
	/// A value that cannot be computed makes the answer false; the only
	/// failures thrown on are a `take` of the code that computes it, on its
	/// way to its `gather`, and calls nested too deep
	/// (`Support.mustPassOn`).
	///
	/// Structures within structures nest here on the native stack, and two
	/// that hold themselves have no end. So this function only tells what
	/// is compared how, and asks nothing that would put a copy of the
	/// runtime into its frame; each kind of structure has a function of
	/// its own, which asks for room before it goes down.
	static func equivalent(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Bool {
		let a = runtime.heap.decont(lhs)
		let b = runtime.heap.decont(rhs)
		if a.isInt && b.isInt {
			return a.intValue == b.intValue
		}
		if a.isNum && b.isNum {
			return ValueIdentity.identicalNums(a.numValue, b.numValue)
		}
		let leftIsType = a.isObject && runtime.heap.header(of: a.ref).isTypeObject
		let rightIsType = b.isObject && runtime.heap.header(of: b.ref).isTypeObject
		if a.isAbsent || b.isAbsent || leftIsType || rightIsType {
			return undefinedEquivalent(&runtime, a, b)
		}
		if runtime.heap.isJunction(a) || runtime.heap.isJunction(b) {
			return try junctionEquivalent(&runtime, a, b)
		}
		if a.isObject && b.isObject {
			if runtime.heap.isStr(a) && runtime.heap.isStr(b)
				&& runtime.heap.typeID(of: a) == .str && runtime.heap.typeID(of: b) == .str
			{
				return runtime.heap.string(of: a) == runtime.heap.string(of: b)
			}
			if runtime.heap.isList(a) && runtime.heap.isList(b) {
				return try listsEquivalent(&runtime, a, b)
			}
			if runtime.heap.isPair(a) && runtime.heap.isPair(b) {
				return try pairsEquivalent(&runtime, a, b)
			}
			if runtime.heap.isHash(a) && runtime.heap.isHash(b) {
				return try hashesEquivalent(&runtime, a, b)
			}
			if runtime.heap.typeID(of: a) == .seq && runtime.heap.typeID(of: b) == .seq {
				return try sequencesEquivalent(&runtime, a, b)
			}
		}
		return try othersEquivalent(&runtime, a, b)
	}

	// Two values of which at least one is a type object, or no value at all.
	@inline(never)
	static func undefinedEquivalent(_ runtime: inout Runtime, _ a: Value, _ b: Value) -> Bool {
		if a.isAbsent || b.isAbsent {
			if a.isAbsent && b.isAbsent {
				return true
			}
			// An array element nobody assigned is an `Any` type object.
			let other = a.isAbsent ? b : a
			return Support.isTypeObject(runtime, other) && runtime.heap.typeID(of: other) == .any
		}
		return Support.isTypeObject(runtime, a) && Support.isTypeObject(runtime, b)
			&& runtime.heap.typeID(of: a) == runtime.heap.typeID(of: b)
	}

	// Two positional objects: the same type, equivalent elements.
	@inline(never)
	static func listsEquivalent(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Bool {
		if a == b {
			return true
		}
		guard elementsDecide(&runtime, a, b) else {
			return false
		}
		try runtime.requireNativeStack()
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
				// An element of an array that was never assigned counts
				// as the default of the array's elements.
				let left = runtime.listValue(a.ref, index)
				let right = runtime.listValue(b.ref, index)
				if !(try equivalent(&runtime, left, right)) {
					return false
				}
				index += 1
			}
		} catch {
			return try notEquivalent(&runtime, after: error)
		}
	}

	// Whether two different positional objects have to be compared element
	// by element; when not, they are not equivalent.
	@inline(never)
	static func elementsDecide(_ runtime: inout Runtime, _ a: Value, _ b: Value) -> Bool {
		guard runtime.heap.typeID(of: a) == runtime.heap.typeID(of: b) else {
			return false
		}
		// Arrays with a shape are equivalent only with the same one.
		if (runtime.heap.isShaped(a) || runtime.heap.isShaped(b)) && runtime.shape(of: a.ref) != runtime.shape(of: b.ref) {
			return false
		}
		// The elements computed so far say nothing about the rest: a
		// lazy object is equivalent to itself only.
		return runtime.reach(of: a) < .lazy && runtime.reach(of: b) < .lazy
	}

	// The answer for structures whose values could not be computed: they
	// are equivalent to nothing, and the failure is dropped, unless it is
	// one that has to be thrown on (`Support.mustPassOn`).
	@inline(never)
	static func notEquivalent(_ runtime: inout Runtime, after error: Raise) throws(Raise) -> Bool {
		if Support.mustPassOn(runtime) {
			throw error
		}
		if runtime.takeFailure() == nil {
			_ = runtime.takeFault()
		}
		return false
	}

	// Two objects of the type `Seq`: the values of both, side by side, up
	// to the first pair that differs. One that is lazy is not read, and is
	// equivalent to itself only.
	@inline(never)
	static func sequencesEquivalent(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Bool {
		// The caller has looked at the type alone: this question copies the
		// runtime, which its frame has to be kept free of.
		guard runtime.isSeq(a) && runtime.isSeq(b) else {
			return try othersEquivalent(&runtime, a, b)
		}
		if a == b {
			return true
		}
		if runtime.isLazySource(a) || runtime.isLazySource(b) {
			return false
		}
		// Asked before either is taken, so that both can still be read
		// when there is no room.
		try runtime.requireNativeStack()
		do {
			try runtime.claimSeq(a)
			try runtime.claimSeq(b)
			// The values a sequence has produced stay with it, so
			// each lives as long as its operand.
			var index = 0
			var same = true
			while true {
				let left = try runtime.seqValue(a, at: index)
				let right = try runtime.seqValue(b, at: index)
				if left.isAbsent || right.isAbsent {
					same = left.isAbsent && right.isAbsent
					break
				}
				if !(try equivalent(&runtime, left, right)) {
					same = false
					break
				}
				index += 1
			}
			Support.endReading(&runtime, a, b)
			return same
		} catch {
			if runtime.isTakePending {
				Support.readAgain(&runtime, a, b)
				throw error
			}
			return try notEquivalent(&runtime, after: error)
		}
	}

	// Two pairs: equivalent keys and equivalent values.
	@inline(never)
	static func pairsEquivalent(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Bool {
		if a == b {
			return true
		}
		guard runtime.heap.typeID(of: a) == runtime.heap.typeID(of: b) else {
			return false
		}
		try runtime.requireNativeStack()
		guard try equivalent(&runtime, runtime.heap.pairKey(a.ref), runtime.heap.pairKey(b.ref)) else {
			return false
		}
		return try equivalent(&runtime, runtime.heap.pairValue(a.ref), runtime.heap.pairValue(b.ref))
	}

	// Two hashes: the same type, the same keys, equivalent values under
	// each key; the order of the keys does not matter.
	@inline(never)
	static func hashesEquivalent(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Bool {
		if a == b {
			return true
		}
		guard runtime.heap.typeID(of: a) == runtime.heap.typeID(of: b),
			runtime.heap.hashCount(a.ref) == runtime.heap.hashCount(b.ref)
		else {
			return false
		}
		try runtime.requireNativeStack()
		var entry = 0
		while entry < runtime.heap.hashEntryCount(a.ref) {
			let key = runtime.heap.hashEntryKey(a.ref, entry)
			if !key.isAbsent {
				let other = runtime.hashFind(b.ref, runtime.heap.string(of: key))
				if other.isAbsent {
					return false
				}
				if !(try equivalent(&runtime, runtime.heap.hashEntrySlot(a.ref, entry), other)) {
					return false
				}
			}
			entry += 1
		}
		return true
	}

	// Two defined values that are no two structures of one of the kinds
	// above. What a capture holds and the ends of a range are compared
	// through `equivalent` again, which asks for room where they are
	// structures.
	@inline(never)
	static func othersEquivalent(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Bool {
		if Paths.isPath(runtime, a) && Paths.isPath(runtime, b) {
			return Paths.equivalent(runtime, a, b)
		}
		if Captures.isCapture(&runtime, a) && Captures.isCapture(&runtime, b) {
			return try Captures.equivalent(&runtime, a, b)
		}
		if Versions.isVersion(runtime, a) && Versions.isVersion(runtime, b) {
			return Versions.equivalent(&runtime, a, b)
		}
		if runtime.isRange(a) && runtime.isRange(b) {
			return try RangeMethods.equivalent(&runtime, a, b)
		}
		if runtime.heap.isComplex(a) && runtime.heap.isComplex(b) {
			// Equal as numbers: a zero of either sign is the same, and a
			// NaN is equivalent only within the same object.
			let sameParts = runtime.heap.complexParts(of: a) == runtime.heap.complexParts(of: b)
			return a == b || (runtime.heap.typeID(of: a) == runtime.heap.typeID(of: b) && sameParts)
		}
		if a.isObject && b.isObject && runtime.heap.typeID(of: a) == runtime.heap.typeID(of: b),
			let answer = try enumerationValuesEquivalent(&runtime, a, b)
		{
			return answer
		}
		if try ValueIdentity.identical(&runtime, a, b) {
			return true
		}
		// Signatures and parameters: what they ask of a call.
		if a.isObject && b.isObject && runtime.heap.typeID(of: a) == runtime.heap.typeID(of: b) {
			if runtime.isSignature(a) {
				return runtime.signature(a, isEquivalentTo: b)
			}
			if runtime.isParameter(a) {
				return runtime.parameter(a, isEquivalentTo: b)
			}
		}
		// Two instances of one class are equivalent when their `.raku`
		// forms are the same text.
		if a.isObject && b.isObject && runtime.heap.typeID(of: a) == runtime.heap.typeID(of: b)
			&& runtime.types.isClass(runtime.heap.typeID(of: a))
		{
			return try sameRakuForm(&runtime, a, b)
		}
		return false
	}

	// Two values of one type, when it is an enumeration: equivalent when
	// what they hold is, so that two keys with one number are, though they
	// are not the same value. Nil for values of any other type.
	@inline(never)
	static func enumerationValuesEquivalent(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Bool? {
		guard runtime.heap.typeID(of: a).raw > TypeID.complex.raw, let left = runtime.enumerationPosition(of: a),
			let right = runtime.enumerationPosition(of: b)
		else {
			return nil
		}
		if left.index == right.index {
			return true
		}
		let held = runtime.enumerationPayload(of: left.type, at: left.index)
		return try equivalent(&runtime, held, runtime.enumerationPayload(of: right.type, at: right.index))
	}

	// Elements of two structures where one of them is a junction: the
	// comparison is made for each value of the junction, as a call would
	// be, and the junction of the answers is taken for its truth. With
	// two junctions the one whose values are taken first is the left
	// `all` or `none`, then the right one, then the left one.
	@inline(never)
	static func junctionEquivalent(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Bool {
		try runtime.requireNativeStack()
		let leftParts = runtime.junctionParts(a)
		let rightParts = runtime.junctionParts(b)
		var threadsLeft = leftParts != nil
		if let left = leftParts, let right = rightParts {
			let leftFirst = left.kind == .all || left.kind == .none
			let rightFirst = right.kind == .all || right.kind == .none
			threadsLeft = leftFirst || !rightFirst
		}
		guard let parts = threadsLeft ? leftParts : rightParts else {
			return false
		}
		let total = runtime.heap.listCount(parts.values.ref)
		var holding = 0
		var index = 0
		while index < total {
			let value = runtime.listValue(parts.values.ref, index)
			if try threadsLeft ? equivalent(&runtime, value, b) : equivalent(&runtime, a, value) {
				holding += 1
			}
			index += 1
		}
		switch parts.kind {
		case .any:
			return holding > 0
		case .all:
			return holding == total
		case .one:
			return holding == 1
		case .none:
			return holding == 0
		}
	}

	// Whether two values have the same `.raku` text. A `.raku` that fails
	// makes them different; its failure is dropped, unless it is one that
	// has to be passed on (`Support.mustPassOn`).
	static func sameRakuForm(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Bool {
		let raku = runtime.symbols.intern("raku")
		do {
			let left = try runtime.stringify(runtime.callMethod(raku, on: a))
			let right = try runtime.stringify(runtime.callMethod(raku, on: b))
			return left == right
		} catch {
			if Support.mustPassOn(runtime) {
				throw error
			}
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
		if runtime.heap.isJunction(content) {
			return .bool(try JunctionMethods.isDefined(&runtime, content))
		}
		// A class can answer with a method `defined` of its own.
		if let answer = try Support.ownAnswer(&runtime, "defined", of: content) {
			return answer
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
		if runtime.types.isSubtype(own, of: target) {
			return .bool(true)
		}
		// A role with arguments is also what its body makes it inherit from.
		return .bool(try runtime.roleConforms(own, to: target))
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
		var topicType = runtime.heap.typeID(of: content)
		if topicType == .null {
			return false
		}
		// The type object of a subset is of that subset and of what it was
		// declared of; no condition is asked about it.
		if Support.isTypeObject(runtime, content) && runtime.types.isSubset(topicType) {
			while runtime.types.isSubset(topicType) {
				if topicType == selfType {
					return true
				}
				topicType = runtime.types.directSubsetBase(of: topicType)
			}
		}
		// The type object of a type that narrows or coerces (`Int(Str)`,
		// what a hash answers for the type of its keys) is of what the
		// type ends in.
		if Support.isTypeObject(runtime, content) && runtime.isCoercionType(topicType) {
			topicType = runtime.coercionTarget(of: topicType)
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
		if runtime.typeConforms(topicType, to: selfType) {
			return true
		}
		// What a role with arguments does and inherits from is known only
		// once its body has run.
		return try runtime.roleConforms(topicType, to: selfType, of: content)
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
		let identical = try ValueIdentity.identical(&runtime, invocant, arguments[1])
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
			// A sequence matched against a list is read where it is: its
			// values are kept.
			try runtime.keepSeq(topic)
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
		do {
			let list = runtime.heap.keep(try runtime.reify(invocant))
			guard runtime.heap.isList(list) else {
				return .bool(false)
			}
			let answer = try runtime.callMethod(runtime.symbols.intern("ACCEPTS"), on: list, [runtime.heap.decont(arguments[1])])
			Support.endReading(&runtime, invocant)
			return answer
		} catch {
			// A `take` passing on out of the topic stops the match after
			// the sequence has been read; it is carried out again.
			if runtime.isTakePending {
				Support.readAgain(&runtime, invocant)
			}
			throw error
		}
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
		// One level for every run of `**`.
		try runtime.requireNativeStack()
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

	// A number accepts what is numerically equal to it, and one that is
	// not a number (in either part of a complex one) another such. A topic that has no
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
			number = try runtime.numifyAny(topic)
		} catch {
			if Support.mustPassOn(runtime) {
				throw error
			}
			_ = runtime.takeFault()
			if runtime.heap.isJunction(topic) {
				// Matched with each value of the junction instead.
				throw runtime.junctionRefused(topic)
			}
			return .bool(false)
		}
		let operands: NumericOperands
		switch try runtime.anyNumericOperands(invocant, number) {
		case .real(let real):
			operands = real
		case .complex(let left, let right):
			return .bool(left == right || (left.isNaN && right.isNaN))
		}
		switch operands {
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
