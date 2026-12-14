// What every object answers: `DEFINITE`, `self`, the `.gist` and `.raku` of an
// instance of a class as the call that makes it, `.perl` as the older name
// of `.raku`, and `clone` of the positional and associative types.

import RakuKitCore

enum ObjectForms {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("DEFINITE", to: .mu, muDefinite)
		runtime.addMethod("self", to: .mu, muSelf)
		runtime.addMethod("clone", to: .list, listClone)
		runtime.addMethod("clone", to: .map, hashClone)
		runtime.addMethod("clone", to: .hash, hashClone)
		for type in [TypeID.int, .num, .bool, .pair, .list, .map] {
			runtime.addMethod("raku", to: type, coreRaku)
		}
		runtime.addMethod("perl", to: .mu, muPerl)
		BufferForms.install(into: &runtime)
		RangeForms.install(into: &runtime)
	}

	// MARK: Raku

	// `.raku` of the values the core types make themselves: the text that
	// makes the same value when it is read as a program. A value of a type
	// derived from one of them, which this form does not know, is shown
	// as `Mu` shows it.
	static func coreRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let text = try coreRakuText(&runtime, arguments[0], itemized: false) {
			return runtime.heap.makeStr(text)
		}
		return try StringMethods.muRaku(&runtime, arguments)
	}

	// `.perl`: the older name of `.raku`. It calls whatever `.raku` the
	// invocant has, a method of its class included, with the same
	// positional arguments.
	static func muPerl(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var rest: [Value] = []
		var index = 1
		while index < arguments.count {
			rest.append(arguments[index])
			index += 1
		}
		return try runtime.callMethod(runtime.symbols.intern("raku"), on: arguments[0], rest)
	}

	// MARK: DEFINITE

	// `Mu.DEFINITE`: whether the invocant is an instance and not a type
	// object. It does not ask the `defined` method, which a class may
	// override.
	static func muDefinite(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.bool(runtime.heap.isDefined(arguments[0]))
	}

	// `.self`: the invocant itself.
	static func muSelf(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.decont(arguments[0])
	}

	// MARK: Clone

	// `.clone` of a `List` or an `Array`: a new object of the same type
	// with the same elements. An array gets new containers, so assigning
	// to an element of the copy leaves the original alone; the elements
	// themselves are shared.
	static func listClone(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let source = runtime.heap.decont(arguments[0])
		guard runtime.heap.isList(source) else {
			return source
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(source)
		let count = runtime.heap.listCount(source.ref)
		let type = runtime.heap.typeID(of: source)
		let isArray = runtime.heap.isArray(source)
		// An array keeps the type constraint and the default of its
		// elements.
		let result = runtime.heap.keep(
			isArray ? runtime.makeArray(like: source) : runtime.makeEmptyList(type: type, capacity: count))
		var index = 0
		while index < count {
			if isArray {
				try runtime.arrayPush(result, runtime.listValue(source.ref, index))
			} else {
				runtime.listPush(result, runtime.heap.listSlot(source.ref, Int64(index)))
			}
			index += 1
		}
		return result
	}

	// `.clone` of a `Map` or a `Hash`: a new object of the same type with
	// the same keys and new containers for the same values.
	static func hashClone(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let source = runtime.heap.decont(arguments[0])
		guard runtime.heap.isHash(source) else {
			return source
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(source)
		let type = runtime.heap.typeID(of: source)
		let keepsObjects = runtime.isObjectHash(source.ref)
		// A hash that keeps its keys as objects is cloned into one too,
		// with the same type of keys.
		let result = runtime.heap.keep(
			keepsObjects
				? runtime.makeObjectHash(keyType: runtime.hashKeyType(source.ref), type: type)
				: runtime.makeHash(type: type)
		)
		var entry = 0
		while entry < runtime.heap.hashEntryCount(source.ref) {
			let key = runtime.heap.hashEntryKey(source.ref, entry)
			if !key.isAbsent {
				let value = runtime.heap.keep(runtime.heap.decont(runtime.heap.hashEntrySlot(source.ref, entry)))
				var text = runtime.heap.string(of: key)
				if keepsObjects {
					text = try runtime.hashKey(runtime.hashKeyObject(source.ref, entry), in: result)
				}
				try runtime.hashStore(result.ref, key: text, value)
			}
			entry += 1
		}
		return result
	}

	// MARK: Forms of an instance

	/// The text an instance of a class shows for `.gist` and `.raku`: the
	/// call that makes it, with its public attributes as named arguments.
	/// The attributes of the class come first, then those of its parents.
	static func instanceForm(_ runtime: inout Runtime, _ invocant: Value) throws(Raise) -> String {
		let name = runtime.typeName(of: invocant)
		let attributes = runtime.publicAttributes(of: invocant)
		if attributes.isEmpty {
			return "\(name).new"
		}
		// An array or hash attribute nobody touched has no value yet; its
		// sigil says which empty form it shows as.
		var sigils: [String: ParameterInfo.Sigil] = [:]
		for member in runtime.types.mro(of: runtime.heap.typeID(of: runtime.heap.decont(invocant))) {
			for declaration in runtime.types.attributes(of: member) where sigils[declaration.name] == nil {
				sigils[declaration.name] = declaration.sigil
			}
		}
		var parts: [String] = []
		for attribute in attributes {
			var text: String
			if attribute.value.isAbsent {
				switch sigils[attribute.name] {
				case .array:
					text = "[]"
				case .hash:
					text = "{}"
				default:
					text = "Any"
				}
			} else {
				text = try rakuText(&runtime, attribute.value, itemized: false)
			}
			parts.append("\(attribute.name) => \(text)")
		}
		return "\(name).new(" + parts.joined(separator: ", ") + ")"
	}

	/// The `.raku` form of a value that has no method of that name yet:
	/// the forms of the core types, and a call of `.raku` for anything
	/// else.
	///
	/// - Parameter itemized: Whether the value is the value of a hash
	///   entry, where an array shows with a `$` in front.
	static func rakuText(_ runtime: inout Runtime, _ operand: Value, itemized: Bool) throws(Raise) -> String {
		if let text = try coreRakuText(&runtime, operand, itemized: itemized) {
			return text
		}
		let value = runtime.heap.decont(operand)
		let answer = try runtime.callMethod(runtime.symbols.intern("raku"), on: value)
		let text = runtime.heap.decont(answer)
		guard runtime.heap.isStr(text) else {
			throw runtime.fail(.invalidOperand, "raku of \(runtime.typeName(of: value)) returned \(runtime.typeName(of: text)) instead of a Str")
		}
		return runtime.heap.string(of: text)
	}

	/// The `.raku` form of the values the core types make themselves, and
	/// `nil` for a value of any other type.
	///
	/// - Parameter itemized: Whether the value is the value of a hash
	///   entry. There a list, an array and a hash show with a `$` in
	///   front, and an empty list as `$( )`.
	static func coreRakuText(_ runtime: inout Runtime, _ operand: Value, itemized: Bool) throws(Raise) -> String? {
		let value = runtime.heap.decont(operand)
		if value.isAbsent {
			return "Any"
		}
		if Support.isTypeObject(runtime, value) {
			return runtime.typeName(of: value)
		}
		if value.isInt || value.isNativeInt {
			return String(value.intValue)
		}
		if value.isBool {
			return value.boolValue ? "Bool::True" : "Bool::False"
		}
		if value.isNum || value.isNativeNum {
			let text = NumText.format(value.numValue)
			let plain = value.numValue.isFinite && !text.contains("e")
			return plain ? text + "e0" : text
		}
		if runtime.heap.isStr(value) && runtime.heap.typeID(of: value) == .str {
			return StringMethods.quoted(runtime.heap.string(of: value))
		}
		if runtime.heap.isBigInt(value) && runtime.heap.typeID(of: value) == .int {
			return runtime.intDecimalString(value)
		}
		if runtime.heap.isPair(value) {
			return try pairText(&runtime, value)
		}
		if runtime.heap.isList(value) {
			let type = runtime.heap.typeID(of: value)
			if type != .list && type != .array && BufferForms.isBuffer(runtime, value) {
				return nil
			}
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			runtime.heap.protect(value)
			if runtime.isLazyList(value) {
				return try lazyListText(&runtime, value, itemized: itemized)
			}
			var parts: [String] = []
			var index = 0
			while index < runtime.heap.listCount(value.ref) {
				let element = runtime.listValue(value.ref, index)
				parts.append(try rakuText(&runtime, element, itemized: false))
				index += 1
			}
			let body = parts.joined(separator: ", ")
			if runtime.heap.isArray(value) {
				// One element that holds values of its own keeps a comma
				// after it: without it, the text makes an array of those
				// values.
				let single = parts.count == 1 && runtime.heap.listCount(value.ref) == 1
				let comma = single && isIterable(runtime, runtime.listValue(value.ref, 0)) ? "," : ""
				return (itemized ? "$[" : "[") + body + comma + "]"
			}
			if value == runtime.emptyValue {
				return "Empty"
			}
			var list: String
			if parts.isEmpty {
				list = itemized ? "$( )" : "()"
			} else {
				list = parts.count == 1 ? "(" + body + ",)" : "(" + body + ")"
				list = itemized ? "$" + list : list
			}
			// A slip shows as the call of `slip` that makes it.
			if runtime.heap.isSlip(value) {
				return itemized ? "$(slip" + String(list.dropFirst()) + ")" : "slip" + list
			}
			return list
		}
		if runtime.heap.isHash(value) && runtime.isObjectHash(value.ref) {
			return try objectHashText(&runtime, value)
		}
		if runtime.heap.isHash(value) && !runtime.types.isSubtype(runtime.heap.typeID(of: value), of: .hash) {
			return try mapText(&runtime, value, itemized: itemized)
		}
		if runtime.heap.isHash(value) {
			let result = try HashMethods.sortedTexts(&runtime, value, limit: nil) { (runtime: inout Runtime, key: String, slot: Value) throws(Raise) -> String in
				try entryText(&runtime, key, runtime.heap.decont(slot), itemized: true, shortBoolean: false)
			}
			return (itemized ? "${" : "{") + result.texts.joined(separator: ", ") + "}"
		}
		return nil
	}

	/// Number of elements the `.raku` form of a list with elements still to
	/// come shows before it ends with `...`.
	static let lazyRakuElementLimit = 100

	// A list with elements still to come shows its first elements, computed
	// for that, and says it is lazy: `(1, 2, 3).lazy`, or `(1, 2, …,
	// 100...).lazy` when there are more. An array shows none of them,
	// `[...]`. The list lies in rooted memory.
	static func lazyListText(_ runtime: inout Runtime, _ value: Value, itemized: Bool) throws(Raise) -> String {
		if runtime.heap.isArray(value) {
			return itemized ? "$[...]" : "[...]"
		}
		let more = try runtime.reifyList(value, toCount: lazyRakuElementLimit + 1)
		var parts: [String] = []
		var index = 0
		while index < lazyRakuElementLimit && index < runtime.heap.listCount(value.ref) {
			parts.append(try rakuText(&runtime, runtime.listValue(value.ref, index), itemized: false))
			index += 1
		}
		return (itemized ? "$(" : "(") + parts.joined(separator: ", ") + (more ? "...).lazy" : ").lazy")
	}

	// A `Map` shows as the call that makes it from its pairs, sorted by
	// key and written as pairs on their own are: `Map.new((:a(1),:b(2)))`.
	// Its values are no containers, so a list among them has no `$`.
	static func mapText(_ runtime: inout Runtime, _ map: Value, itemized: Bool) throws(Raise) -> String {
		let name = runtime.typeName(of: map)
		let result = try HashMethods.sortedTexts(&runtime, map, limit: nil) { (runtime: inout Runtime, key: String, slot: Value) throws(Raise) -> String in
			try entryText(&runtime, key, runtime.heap.decont(slot), itemized: false, shortBoolean: true)
		}
		let form = result.texts.isEmpty ? name + ".new" : name + ".new((" + result.texts.joined(separator: ",") + "))"
		return itemized ? "$(" + form + ")" : form
	}

	// A hash that keeps its keys as objects shows as the declaration that
	// makes it: `(my Any %{Any} = 1 => 2)`. The type in front is that of
	// the values, the one in braces that of the keys; `Mu` for a hash that
	// says nothing about them.
	static func objectHashText(_ runtime: inout Runtime, _ hash: Value) throws(Raise) -> String {
		let keyType = runtime.hashKeyType(hash.ref)
		let keyName = keyType.isAbsent ? "Mu" : runtime.typeName(of: keyType)
		let valueName = keyType.isAbsent ? "Mu" : "Any"
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(hash)
		var parts: [String] = []
		var entry = 0
		while entry < runtime.heap.hashEntryCount(hash.ref) {
			let key = runtime.hashKeyObject(hash.ref, entry)
			if !key.isAbsent {
				let slot = runtime.heap.decont(runtime.heap.hashEntrySlot(hash.ref, entry))
				parts.append(try rakuText(&runtime, key, itemized: false) + " => " + (try rakuText(&runtime, slot, itemized: false)))
			}
			entry += 1
		}
		let declaration = "my \(valueName) %{\(keyName)}"
		return parts.isEmpty ? "(\(declaration))" : "(\(declaration) = " + parts.joined(separator: ", ") + ")"
	}

	// Whether a value, or a type object, is of a type whose values hold
	// values of their own: a list, a hash, a `Seq` or a `Range`. A buffer
	// is not one.
	static func isIterable(_ runtime: borrowing Runtime, _ operand: Value) -> Bool {
		let value = runtime.heap.decont(operand)
		guard value.isObject else {
			return false
		}
		let type = runtime.heap.typeID(of: value)
		if let blob = runtime.findType(named: "Blob"), runtime.types.isSubtype(type, of: blob) {
			return false
		}
		for iterable in [TypeID.list, .map, .seq, .range] where runtime.types.isSubtype(type, of: iterable) {
			return true
		}
		return false
	}

	// A pair as `.raku` shows it: `:key(value)` for a key that is a name,
	// `"key" => value` otherwise, and `:key` or `:!key` for a name with a
	// `Bool` value.
	static func pairText(_ runtime: inout Runtime, _ pair: Value) throws(Raise) -> String {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(pair)
		let key = runtime.heap.decont(runtime.heap.pairKey(pair.ref))
		let content = runtime.heap.decont(runtime.heap.pairValue(pair.ref))
		if runtime.heap.isStr(key) {
			let keyName = runtime.heap.string(of: key)
			return try entryText(&runtime, keyName, content, itemized: false, shortBoolean: true)
		}
		// A `Bool` key reads as the name `True` or `False`.
		if key.isBool {
			return try entryText(&runtime, key.boolValue ? "True" : "False", content, itemized: false, shortBoolean: true)
		}
		let keyText = try rakuText(&runtime, key, itemized: false)
		return keyText + " => " + (try rakuText(&runtime, content, itemized: false))
	}

	// One key and value as a pair shows them. The value of a hash entry is
	// itemized; the value of a pair on its own is not.
	static func entryText(_ runtime: inout Runtime, _ key: String, _ value: Value, itemized: Bool, shortBoolean: Bool) throws(Raise) -> String {
		if shortBoolean && value.isBool && isName(key) {
			return value.boolValue ? ":\(key)" : ":!\(key)"
		}
		let valueText = try rakuText(&runtime, value, itemized: itemized)
		if isName(key) {
			return ":\(key)(\(valueText))"
		}
		return StringMethods.quoted(key) + " => " + valueText
	}

	// Whether a key can follow the colon of a pair literal.
	static func isName(_ key: String) -> Bool {
		guard let first = key.unicodeScalars.first, first == "_" || first.properties.isAlphabetic else {
			return false
		}
		for scalar in key.unicodeScalars where !(scalar == "_" || scalar == "-" || scalar.properties.isAlphabetic || scalar.properties.numericType != nil) {
			return false
		}
		return true
	}
}
