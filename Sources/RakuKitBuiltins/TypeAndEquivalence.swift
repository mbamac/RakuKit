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
	}

	// MARK: eqv

	static func infixEquivalent(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "infix:<eqv>", &runtime)
		return .bool(equivalent(&runtime, arguments[0], arguments[1]))
	}

	/// Two values are equivalent when they have exactly the same type and
	/// equal content. Positional objects compare element by element, a
	/// container counts as what it holds, and type objects are equal only
	/// to themselves. Anything else compares as `===` does.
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
			let count = runtime.heap.listCount(a.ref)
			guard count == runtime.heap.listCount(b.ref) else {
				return false
			}
			var index = 0
			while index < count {
				let left = runtime.heap.listSlot(a.ref, Int64(index))
				let right = runtime.heap.listSlot(b.ref, Int64(index))
				if !equivalent(&runtime, left, right) {
					return false
				}
				index += 1
			}
			return true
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
		return ValueIdentity.identical(&runtime, a, b)
	}

	// MARK: defined and isa

	static func routineDefined(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "defined", &runtime)
		return .bool(runtime.heap.isDefined(arguments[0]))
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
		return .bool(try typeAccepts(&runtime, selfType, topic))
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
		return .bool(ValueIdentity.identical(&runtime, invocant, arguments[1]))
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
		let topic = try runtime.stringify(arguments[1])
		return .bool(runtime.heap.string(of: invocant) == topic)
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
