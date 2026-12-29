// `===`: whether two values are the same thing; `.WHICH`, what tells them
// apart, and the types `ObjAt` and `ValueObjAt` it gives.

import RakuKitCore

/// Field indices of an `ObjAt` or a `ValueObjAt`.
enum ObjAtLayout {
	/// The text of the identity, a `Str`.
	static let text = 0
	static let fieldCount = 1
}

enum ValueIdentity {
	static let objAtName = "ObjAt"
	static let valueObjAtName = "ValueObjAt"

	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("infix:<===>", infixIdentical)
	}

	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func installWhich(into runtime: inout Runtime) {
		guard let objAt = try? runtime.defineType(name: objAtName, parents: [.any]),
			let valueObjAt = try? runtime.defineType(name: valueObjAtName, parents: [objAt])
		else {
			fatalError("RakuKit: the types \(objAtName) and \(valueObjAtName) cannot be defined")
		}
		runtime.addMethod("WHICH", to: .mu, muWhich)
		for type in [objAt, valueObjAt] {
			runtime.addMethod("new", to: type, objAtNew)
			runtime.addMethod("Str", to: type, objAtStr)
			runtime.addMethod("gist", to: type, objAtGist)
			runtime.addMethod("raku", to: type, objAtRaku)
			runtime.addMethod("WHICH", to: type, objAtWhich)
		}
	}

	// MARK: ObjAt

	/// Makes the identity of a value: a `ValueObjAt` for a value told by
	/// what it holds, an `ObjAt` for an object told by where it lives.
	///
	/// - Returns: The object; not rooted.
	static func makeObjAt(_ runtime: inout Runtime, _ text: String, isValue: Bool) -> Value {
		let name = isValue ? valueObjAtName : objAtName
		guard let type = runtime.findType(named: name) else {
			return runtime.heap.makeStr(text)
		}
		return makeObjAt(&runtime, text, type: type)
	}

	// An identity of the given type; not rooted.
	static func makeObjAt(_ runtime: inout Runtime, _ text: String, type: TypeID) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let string = runtime.heap.keep(runtime.heap.makeStr(text))
		let object = runtime.heap.allocate(type: type, fieldCount: ObjAtLayout.fieldCount)
		runtime.heap.setField(object, ObjAtLayout.text, string)
		return .object(object)
	}

	/// Whether a value is an instance of `ObjAt`, `ValueObjAt` among them.
	static func isObjAt(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		guard value.isObject, !runtime.heap.header(of: value.ref).isTypeObject,
			let type = runtime.findType(named: objAtName)
		else {
			return false
		}
		return runtime.types.isSubtype(runtime.heap.typeID(of: value), of: type)
	}

	// The text of an identity.
	static func objAtText(_ runtime: borrowing Runtime, _ value: Value) -> String {
		runtime.heap.string(of: runtime.heap.field(value.ref, ObjAtLayout.text))
	}

	// `ObjAt.new(text)`: an identity of the invocant's type with the text.
	static func objAtNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count < 2 {
			throw runtime.fail(.wrongArgumentCount, "Too few positionals passed; expected 2 arguments but got \(arguments.count)")
		}
		try Support.expect(2, arguments, "new", &runtime)
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		let text = try runtime.stringify(arguments[1])
		return makeObjAt(&runtime, text, type: type)
	}

	// `.Str` of an identity: its text.
	static func objAtStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard isObjAt(runtime, invocant) else {
			return try TextForms.undefinedStr(&runtime, invocant)
		}
		return runtime.heap.field(invocant.ref, ObjAtLayout.text)
	}

	// `.gist` of an identity: its text.
	static func objAtGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard isObjAt(runtime, invocant) else {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
		}
		return runtime.heap.field(invocant.ref, ObjAtLayout.text)
	}

	// `.raku` of an identity: the call that makes it, `ValueObjAt.new("Int|42")`.
	static func objAtRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let name = runtime.typeName(of: invocant)
		guard isObjAt(runtime, invocant) else {
			return runtime.heap.makeStr(name)
		}
		return runtime.heap.makeStr(name + ".new(" + StringMethods.quoted(objAtText(runtime, invocant)) + ")")
	}

	// `.WHICH` of an identity: an identity of the same type, its text
	// behind the name of the type.
	static func objAtWhich(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard isObjAt(runtime, invocant) else {
			return try muWhich(&runtime, arguments)
		}
		let type = runtime.heap.typeID(of: invocant)
		return makeObjAt(&runtime, runtime.typeName(of: invocant) + "|" + objAtText(runtime, invocant), type: type)
	}

	// MARK: WHICH

	// `.WHICH`: the identity of the invocant. A value told by what it
	// holds (a number, a string, a range, a version, a capture or a pair
	// of such values, a type object) gives a `ValueObjAt` of its type and
	// content; any other object an `ObjAt` of its type and its place.
	static func muWhich(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let which = try whichText(&runtime, invocant)
		return makeObjAt(&runtime, which.text, isValue: which.isValue)
	}

	/// The text of the identity of a value, outside of a container, and
	/// whether it is told by what it holds.
	static func whichText(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> (text: String, isValue: Bool) {
		if value.isAbsent {
			return ("Any|U", true)
		}
		if value.isBool {
			return (value.boolValue ? "Bool|1" : "Bool|0", true)
		}
		if value.isInt || value.isNativeInt {
			return ("Int|\(value.intValue)", true)
		}
		if value.isNum || value.isNativeNum {
			// Its text tells `0e0` from `-0e0` too.
			return ("Num|" + (try runtime.stringify(value)), true)
		}
		guard value.isObject else {
			return ("Mu|", true)
		}
		let name = runtime.typeName(of: value)
		if runtime.heap.header(of: value.ref).isTypeObject {
			return (name + "|U\(value.ref.index)", true)
		}
		if let position = enumerationPosition(&runtime, value) {
			// A value of an enumeration is the key it is: two keys that
			// hold the same number are two values.
			return (name + "|\(position)", true)
		}
		if runtime.isNumBox(value) {
			// An instance of a class derived from `Num` is told by its
			// number, as a `Num` is.
			return (name + "|" + (try runtime.stringify(runtime.heap.field(value.ref, NumBoxLayout.value))), true)
		}
		if runtime.heap.isStr(value) {
			let text = runtime.heap.string(of: value)
			if Allomorphs.isAllomorph(runtime, value) {
				// An allomorph is its number and its text.
				let number = try whichText(&runtime, Allomorphs.numericPart(runtime, value))
				return (name + "|" + number.text + "|Str|" + text, true)
			}
			return (name + "|" + text, true)
		}
		if runtime.heap.isBigInt(value) {
			return (name + "|" + runtime.intDecimalString(value), true)
		}
		if runtime.heap.isRational(value) {
			let parts = runtime.rationalParts(of: value)
			return (name + "|" + (try runtime.stringify(parts.numerator)) + "/" + (try runtime.stringify(parts.denominator)), true)
		}
		if runtime.heap.isComplex(value) {
			let number = runtime.heap.complexParts(of: value)
			return (name + "|" + NumText.format(number.re) + "|" + NumText.format(number.im), true)
		}
		if runtime.isRange(value) {
			return (name + "|" + (try RangeForms.text(&runtime, value.ref)), true)
		}
		if Versions.isVersion(runtime, value) {
			return (name + "|" + Versions.text(runtime, value), true)
		}
		if runtime.isCapture(value) && runtime.heap.typeID(of: value) == runtime.captureType() {
			return (try captureWhich(&runtime, value), true)
		}
		if runtime.heap.isPair(value), let text = try pairWhich(&runtime, value) {
			return (text, true)
		}
		return (name + "|\(value.ref.index)", false)
	}

	/// Where a value stands in the enumeration it is of; nil for any other
	/// value. The values of the types of the core, which have the lowest
	/// numbers, are told by that number alone.
	@inline(__always)
	static func enumerationPosition(_ runtime: inout Runtime, _ value: Value) -> Int? {
		guard value.isObject, runtime.heap.typeID(of: value).raw > TypeID.complex.raw else {
			return nil
		}
		return runtime.enumerationPosition(of: value)?.index
	}

	// The identity of a capture: the identities of its positional
	// arguments, of the container of one that has it, then those of its
	// named arguments by name in order: `Capture|(Int|1)|a(Int|2)`.
	static func captureWhich(_ runtime: inout Runtime, _ capture: Value) throws(Raise) -> String {
		try runtime.requireNativeStack()
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(capture)
		var text = "Capture"
		let positional = Captures.positional(runtime, capture)
		if positional.isObject && runtime.heap.listCount(positional.ref) > 0 {
			text += "|"
			var index = 0
			while index < runtime.heap.listCount(positional.ref) {
				let slot = runtime.heap.listSlot(positional.ref, Int64(index))
				if slot.isContainer {
					text += "(Scalar|\(slot.ref.index))"
				} else {
					text += "(" + (try whichText(&runtime, slot.isAbsent ? runtime.nilValue : slot)).text + ")"
				}
				index += 1
			}
		}
		let named = Captures.named(runtime, capture)
		if named.isObject && runtime.heap.isHash(named) {
			var entries: [(key: String, slot: Value)] = []
			var entry = 0
			while entry < runtime.heap.hashEntryCount(named.ref) {
				let key = runtime.heap.hashEntryKey(named.ref, entry)
				if !key.isAbsent {
					entries.append((runtime.heap.string(of: key), runtime.heap.hashEntrySlot(named.ref, entry)))
				}
				entry += 1
			}
			for entry in entries.sorted(by: { $0.key < $1.key }) {
				text += "|" + entry.key + "(" + (try whichText(&runtime, runtime.heap.decont(entry.slot))).text + ")"
			}
		}
		return text
	}

	// The identity of a pair whose key and value are both told by what
	// they hold, `Pair|(Str|a)|(Int|1)`; nil for any other pair, which is
	// an object like any other.
	static func pairWhich(_ runtime: inout Runtime, _ pair: Value) throws(Raise) -> String? {
		let slot = runtime.heap.pairValue(pair.ref)
		if slot.isContainer {
			return nil
		}
		try runtime.requireNativeStack()
		let key = try whichText(&runtime, runtime.heap.decont(runtime.heap.pairKey(pair.ref)))
		let value = try whichText(&runtime, slot)
		guard key.isValue && value.isValue else {
			return nil
		}
		return runtime.typeName(of: pair) + "|(" + key.text + ")|(" + value.text + ")"
	}

	// The identity of a value told by what it holds, or nil for another
	// value, or one whose identity cannot be told (its failure is
	// dropped, unless it is one that has to be passed on:
	// `Support.mustPassOn`).
	static func valueWhich(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> String? {
		do {
			let which = try whichText(&runtime, value)
			return which.isValue ? which.text : nil
		} catch {
			if Support.mustPassOn(runtime) {
				throw error
			}
			if runtime.takeFailure() == nil {
				_ = runtime.takeFault()
			}
			return nil
		}
	}

	// With fewer than two operands nothing can differ.
	static func infixIdentical(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count < 2 {
			return .bool(true)
		}
		try Support.expect(2, arguments, "infix:<===>", &runtime)
		// A junction is compared through each of its values, even with
		// itself.
		if runtime.isJunction(arguments[0]) {
			throw runtime.junctionRefused(arguments[0])
		}
		if runtime.isJunction(arguments[1]) {
			throw runtime.junctionRefused(arguments[1])
		}
		// A class with a method `WHICH` of its own says what its objects
		// are the same as.
		if let answer = try runtime.identityThroughMethod(arguments[0], arguments[1]) {
			return .bool(answer)
		}
		return .bool(try identical(&runtime, arguments[0], arguments[1]))
	}

	// Two `Num`s with the same bits, or two NaNs.
	static func identicalNums(_ x: Double, _ y: Double) -> Bool {
		(x.isNaN && y.isNaN) || x.bitPattern == y.bitPattern
	}

	/// Two values are identical when they are the same object, or when both
	/// are values of the same type with the same content: numbers, strings,
	/// allomorphs, rationals, complex numbers and versions compare by what
	/// they hold, not by where they live.
	/// Types differ for `1 === 1.0` and `1 === True`; a `Num` compares its
	/// bits, so `0e0` and `-0e0` differ while every NaN is identical, and
	/// so does each part of a `Complex`. A value of an enumeration is the
	/// key it is, whatever it holds.
	///
	/// Pairs and captures whose identity cannot be told are not identical;
	/// the only failures thrown are those of `Support.mustPassOn`.
	static func identical(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Bool {
		let a = runtime.heap.decont(lhs)
		let b = runtime.heap.decont(rhs)
		if a.isNum && b.isNum {
			return identicalNums(a.numValue, b.numValue)
		}
		if a == b {
			return true
		}
		guard a.holdsReference && b.holdsReference else {
			return false
		}
		guard runtime.heap.typeID(of: a) == runtime.heap.typeID(of: b) else {
			return false
		}
		let leftIsType = Support.isTypeObject(runtime, a)
		let rightIsType = Support.isTypeObject(runtime, b)
		if leftIsType || rightIsType {
			return false
		}
		// Of one enumeration: the same key, not the same number. Two
		// copies of a value with a role mixed in are the same.
		if let left = enumerationPosition(&runtime, a), let right = enumerationPosition(&runtime, b) {
			return left == right
		}
		if runtime.heap.isStr(a) && runtime.heap.isStr(b) {
			guard runtime.heap.string(of: a) == runtime.heap.string(of: b) else {
				return false
			}
			// An allomorph is also its number: `IntStr.new(1, "x")` and
			// `IntStr.new(2, "x")` differ.
			if Allomorphs.isAllomorph(runtime, a) && Allomorphs.isAllomorph(runtime, b) {
				return try identical(&runtime, Allomorphs.numericPart(runtime, a), Allomorphs.numericPart(runtime, b))
			}
			return true
		}
		if Versions.isVersion(runtime, a) && Versions.isVersion(runtime, b) {
			return Versions.identical(runtime, a, b)
		}
		// A range is a value: two with the same ends are one.
		if runtime.isRange(a) && runtime.isRange(b) {
			return try RangeMethods.identical(&runtime, a, b)
		}
		if runtime.heap.isBigInt(a) && runtime.heap.isBigInt(b) {
			return runtime.intCompare(a, b) == 0
		}
		if runtime.heap.isRational(a) && runtime.heap.isRational(b) {
			let x = runtime.rationalParts(of: a)
			let y = runtime.rationalParts(of: b)
			if runtime.intCompare(x.numerator, y.numerator) != 0 {
				return false
			}
			return runtime.intCompare(x.denominator, y.denominator) == 0
		}
		if runtime.heap.isComplex(a) && runtime.heap.isComplex(b) {
			let x = runtime.heap.complexParts(of: a)
			let y = runtime.heap.complexParts(of: b)
			return identicalNums(x.re, y.re) && identicalNums(x.im, y.im)
		}
		if runtime.isNumBox(a) && runtime.isNumBox(b) {
			// Two instances of one class derived from `Num`.
			return identicalNums(runtime.plainNum(a).numValue, runtime.plainNum(b).numValue)
		}
		// Two identities of one type are the same when their texts are.
		if isObjAt(runtime, a) && isObjAt(runtime, b) {
			return objAtText(runtime, a) == objAtText(runtime, b)
		}
		// A capture, and a pair, of values told by what they hold is such a
		// value too.
		if (runtime.isCapture(a) && runtime.isCapture(b)) || (runtime.heap.isPair(a) && runtime.heap.isPair(b)) {
			guard let left = try valueWhich(&runtime, a), let right = try valueWhich(&runtime, b) else {
				return false
			}
			return left == right
		}
		return false
	}
}
