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

	// Installed last; it registers no native function, so that those
	// registered before keep their numbers.
	//
	// `.raku` of a value in a container marks the text as one item, and
	// what the core knows is the text alone: it puts `$` in front of a
	// bracket. A map shows as a call (`$(Map.new((:a(1))))`), and the mark
	// of a hash that holds itself stands inside of the declaration
	// (`((my %Hash_4711) = ${…})`), so a hash is written here, where the
	// form is made. A class with a method `raku` of its own is left to it.
	static func installItemForm(into runtime: inout Runtime) {
		guard let id = runtime.findRoutine(Runtime.itemFormRoutineName) else {
			return
		}
		let original = runtime.natives.function(id)
		let raku = runtime.symbols.intern("raku")
		runtime.natives.replace(id) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			if arguments.count == 1, arguments[0].isContainer {
				let content = runtime.heap.decont(arguments[0])
				if runtime.heap.isHash(content), runtime.findMethod(raku, on: content).kind == .native,
					let text = try coreRakuText(&runtime, content, itemized: true)
				{
					return runtime.heap.makeStr(text)
				}
			}
			return try original(&runtime, arguments)
		}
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
		// An object of a class derived from `Int` shows what its `.Str`
		// gives: its number, unless the class says otherwise.
		let value = runtime.heap.decont(arguments[0])
		if runtime.heap.isBigInt(value) && !Support.isTypeObject(runtime, value) {
			let type = runtime.heap.typeID(of: value)
			if runtime.types.isClass(type) && runtime.types.isSubtype(type, of: .int) {
				return try runtime.callMethod(runtime.symbols.intern("Str"), on: value)
			}
		}
		if runtime.isNumBox(value) {
			// One of a class derived from `Num` too, marked as a `Num`.
			let text = try runtime.stringify(value)
			let plain = runtime.plainNum(value).numValue.isFinite && !text.contains("e")
			return runtime.heap.makeStr(plain ? text + "e0" : text)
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
		let type = runtime.heap.typeID(of: source)
		if runtime.reach(of: source) >= .lazy {
			// A lazy copy takes the values of the original as it is asked
			// for them.
			let copy = runtime.heap.keep(try runtime.makeLazyList(type: type, from: source))
			if runtime.types.isClass(type) {
				try runtime.cloneAttributes(of: source, into: copy)
			}
			return copy
		}
		try runtime.refuseLazy(source, "clone")
		if runtime.heap.isPacked(source) {
			return try NativeArrays.copy(&runtime, of: source)
		}
		if runtime.heap.isShaped(source) {
			let copy = runtime.heap.keep(try ShapedForms.clone(&runtime, source))
			if runtime.types.isClass(type) {
				try runtime.cloneAttributes(of: source, into: copy)
			}
			return copy
		}
		let count = runtime.heap.listCount(source.ref)
		let isArray = runtime.heap.isArray(source)
		// An array keeps the type constraint and the default of its
		// elements.
		let result = runtime.heap.keep(
			isArray ? runtime.makeArray(like: source) : runtime.makeEmptyList(type: type, capacity: count))
		var index = 0
		while index < count {
			if isArray {
				// A hole stays a hole: the clone does not make the element
				// exist.
				if runtime.heap.listSlot(source.ref, Int64(index)).isAbsent {
					runtime.listPush(result, .absent)
				} else {
					try runtime.arrayPush(result, runtime.listValue(source.ref, index))
				}
			} else {
				runtime.listPush(result, runtime.heap.listSlot(source.ref, Int64(index)))
			}
			index += 1
		}
		if runtime.types.isClass(type) {
			// An instance of a class: the attributes go with the elements.
			try runtime.cloneAttributes(of: source, into: result)
		}
		return result
	}

	// `.clone` of a `Pair`: a new pair with the same key and value. Named
	// arguments are ignored: a pair takes no new attribute values when it
	// is cloned. A value in a `Scalar` gets a container of its own, made
	// with the same descriptor, so the clone keeps the type and the name
	// of the variable but no longer stands for it; a value outside of a
	// container stays outside, so the clone cannot be assigned to either.
	// The type object is its own clone, and refuses named arguments. An
	// instance of a class derived from `Pair` gives one of its class, with
	// its attributes. Installed by `LateForms`.
	static func pairClone(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let source = runtime.heap.decont(arguments[0])
		guard runtime.heap.isDefined(source) else {
			if runtime.namedArgumentCount(of: arguments) > 0 {
				throw runtime.raise(.adHoc, "Cannot set attribute values when cloning a type object")
			}
			return source
		}
		guard runtime.heap.isPair(source) else {
			return source
		}
		// The source stays in its argument register, so its key and its
		// value container are rooted; the new container is protected by
		// `makePair` before it allocates.
		let key = runtime.heap.pairKey(source.ref)
		let value = containerCopy(&runtime, runtime.heap.pairValue(source.ref))
		let made = runtime.makePair(key: key, value: value)
		guard runtime.types.isClass(runtime.heap.typeID(of: source)) else {
			return made
		}
		// An instance of a class: the attributes go with the key and the
		// value.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let copy = runtime.heap.keep(try Support.asInstance(&runtime, made, of: source))
		try runtime.cloneAttributes(of: source, into: copy)
		return copy
	}

	// A container of its own for the value of another one, with the same
	// descriptor; a value outside of a container as it is. The value lies
	// in rooted memory; the result is not rooted.
	static func containerCopy(_ runtime: inout Runtime, _ value: Value) -> Value {
		guard value.isContainer, runtime.heap.typeID(of: value) == .scalar else {
			return value
		}
		let descriptor = runtime.heap.field(value.ref, ScalarLayout.descriptor)
		guard descriptor.isObject else {
			return value
		}
		let copy = runtime.makeScalar(descriptor: descriptor.ref)
		runtime.heap.setField(copy.ref, ScalarLayout.value, runtime.heap.decont(value))
		return copy
	}

	// `.clone` of a `Hash`: a new object of the same type with the same
	// keys and new containers for the same values. What the declaration
	// said (the types of keys and values, the default, the name) goes with
	// it; a value that was bound to its key without a container stays
	// without one. A `Map` cannot change, and is its own clone.
	static func hashClone(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let source = runtime.heap.decont(arguments[0])
		guard runtime.heap.isHash(source), !runtime.isImmutableMap(source.ref) else {
			return source
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(source)
		let type = runtime.heap.typeID(of: source)
		let keepsObjects = runtime.isObjectHash(source.ref)
		// `makeHash(like:)` gives a plain `Hash` for a type of its own that
		// is no hash of objects (`Stash`, a class derived from `Hash`).
		let own = runtime.heap.field(source.ref, HashLayout.descriptor)
		let result = runtime.heap.keep(
			keepsObjects || type == .hash
				? runtime.makeHash(like: source) : runtime.makeHash(type: type, descriptor: own.isObject ? own.ref : .null))
		var entry = 0
		// The identity of a key can be the answer of a method that changes
		// the source: what a turn needs is held.
		while entry < runtime.heap.hashEntryCount(source.ref) {
			let turn = runtime.heap.openScope()
			defer { runtime.heap.closeScope(turn) }
			let key = runtime.heap.keep(runtime.hashKeyObject(source.ref, entry))
			if !key.isAbsent {
				let slot = runtime.heap.keep(runtime.heap.hashEntrySlot(source.ref, entry))
				let text = keepsObjects ? try runtime.hashKey(key, in: result) : runtime.heap.string(of: key)
				runtime.hashBind(result.ref, key: text, containerCopy(&runtime, slot))
			}
			entry += 1
		}
		if runtime.types.isClass(type) {
			// An instance of a class: the attributes go with the keys.
			try runtime.cloneAttributes(of: source, into: result)
		}
		return result
	}

	// MARK: Forms of an instance

	/// The text an instance of a class shows for `.gist` and `.raku`: the
	/// call that makes it, with its public attributes as named arguments.
	/// The attributes of the class come first, then those of its parents.
	///
	/// An object that is the value of one of its own attributes, at any
	/// depth, shows there as its name, and its text declares the name:
	/// `(my \A_4711 = A.new(x => A_4711))`.
	static func instanceForm(_ runtime: inout Runtime, _ invocant: Value) throws(Raise) -> String {
		// Before the row of objects being written is changed: nothing has
		// to be undone.
		try runtime.requireNativeStack()
		guard runtime.beginWriting(invocant) else {
			return runtime.selfReferenceName(of: invocant)
		}
		let body: String
		do throws(Raise) {
			body = try attributesForm(&runtime, invocant)
		} catch {
			_ = runtime.endWriting(invocant)
			throw error
		}
		guard runtime.endWriting(invocant) else {
			return body
		}
		return "(my \\" + runtime.selfReferenceName(of: invocant) + " = " + body + ")"
	}

	// The call that makes an instance, for `instanceForm`: apart from it,
	// so that an object held by an object does not carry the frame of
	// this function on the native stack at every level.
	@inline(never)
	static func attributesForm(_ runtime: inout Runtime, _ invocant: Value) throws(Raise) -> String {
		let name = runtime.typeName(of: invocant)
		let attributes = runtime.shownAttributes(of: invocant)
		if attributes.isEmpty {
			return "\(name).new"
		}
		var parts: [String] = []
		for attribute in attributes {
			var text: String
			if attribute.value.isAbsent {
				// An array or hash attribute nobody touched has no value
				// yet; its sigil says which empty form it shows as.
				switch attribute.sigil {
				case .array:
					text = "[]"
				case .hash:
					text = "{}"
				default:
					text = "Any"
				}
			} else {
				// What a `$` attribute holds lies in its container, and
				// shows as one item.
				text = try rakuText(&runtime, attribute.value, itemized: attribute.sigil == .scalar || attribute.sigil == .code)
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
	///   entry or an element held in a container, where an array and a
	///   `Seq` show with a `$` in front.
	static func rakuText(_ runtime: inout Runtime, _ operand: Value, itemized: Bool) throws(Raise) -> String {
		if let text = try coreRakuText(&runtime, operand, itemized: itemized) {
			return text
		}
		return try methodRakuText(&runtime, operand, itemized: itemized)
	}

	// What the method `.raku` of a value gives, for `rakuText`. Apart from
	// it, so that nested lists, which need no method, do not carry its
	// frame on the native stack at every level.
	@inline(never)
	static func methodRakuText(_ runtime: inout Runtime, _ operand: Value, itemized: Bool) throws(Raise) -> String {
		let value = runtime.heap.decont(operand)
		// A `Seq` held as one item keeps the mark; its text is a call, so
		// the mark goes around all of it: `(1, $((2, 3).Seq))`.
		let heldSeq = itemized && runtime.isSeq(value) && !Support.isTypeObject(runtime, value)
		try runtime.produceAhead(of: value, Int.max)
		let answer = try runtime.callMethod(runtime.symbols.intern("raku"), on: value)
		let text = runtime.heap.decont(answer)
		guard runtime.heap.isStr(text) else {
			throw runtime.fail(.invalidOperand, "raku of \(runtime.typeName(of: value)) returned \(runtime.typeName(of: text)) instead of a Str")
		}
		let form = runtime.heap.string(of: text)
		return heldSeq ? "$(" + form + ")" : form
	}

	/// The `.raku` form of the values the core types make themselves, and
	/// `nil` for a value of any other type.
	///
	/// - Parameter itemized: Whether the value is the value of a hash
	///   entry. There a list, an array and a hash show with a `$` in
	///   front, and an empty list as `$( )`.
	///
	/// Structures nest here on the native stack. This function and the two
	/// for a list and a hash keep only what they need between two levels;
	/// everything else is in functions that have returned before the next
	/// level begins, or are called when the last one has ended.
	static func coreRakuText(_ runtime: inout Runtime, _ operand: Value, itemized: Bool) throws(Raise) -> String? {
		let value = runtime.heap.decont(operand)
		if isStructure(runtime, value) {
			// A structure may hold itself.
			return try SelfReferenceForms.write(&runtime, value, .raku) { (runtime: inout Runtime) throws(Raise) -> String in
				if runtime.heap.isHash(value) {
					return try hashText(&runtime, value, itemized: itemized)
				}
				return try listText(&runtime, value, itemized: itemized)
			}
		}
		if runtime.heap.isPair(value) && !Support.isTypeObject(runtime, value) {
			return try pairText(&runtime, value)
		}
		return plainText(&runtime, value)
	}

	// The form of a value that holds no others, for `coreRakuText`; nil
	// for one it does not know.
	@inline(never)
	static func plainText(_ runtime: inout Runtime, _ value: Value) -> String? {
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
		return nil
	}

	// A list or an array `isStructure` accepts, for `coreRakuText`.
	@inline(never)
	static func listText(_ runtime: inout Runtime, _ value: Value, itemized: Bool) throws(Raise) -> String {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(value)
		if runtime.heap.isShaped(value) {
			let name = shapedName(&runtime, value)
			return try ShapedForms.raku(&runtime, value, name: name)
		}
		if runtime.reach(of: value) >= .lazy {
			return try lazyListText(&runtime, value, itemized: itemized)
		}
		// Elements nobody called lazy are computed to be shown.
		try runtime.refuseLazy(value, "raku")
		let isArray = runtime.heap.isArray(value)
		var source = value
		if let own = try Support.ownValues(&runtime, value) {
			// A class derived from a list says itself what it holds.
			source = runtime.heap.keep(own)
		}
		var parts: [String] = []
		var index = 0
		while index < runtime.heap.listCount(source.ref) {
			// An element of a list held in a container shows as one item;
			// every element of an array has a container of its own.
			let slot = runtime.heap.listSlot(source.ref, Int64(index))
			let held = !isArray && slot.isContainer
			let element = slot.isAbsent || isArray ? runtime.listValue(source.ref, index) : slot
			parts.append(try rakuText(&runtime, element, itemized: held))
			index += 1
		}
		return bracketed(&runtime, value, parts, itemized: itemized)
	}

	// The type of an array with a shape as its form writes it, with the
	// type its elements are held to.
	@inline(never)
	static func shapedName(_ runtime: inout Runtime, _ value: Value) -> String {
		var name = runtime.typeName(of: value)
		if let constraint = elementConstraintName(runtime, value) {
			name += "[\(constraint)]"
		}
		return name
	}

	// The texts of the elements of a list or an array, put together as the
	// form of the whole. The list lies in rooted memory.
	@inline(never)
	static func bracketed(_ runtime: inout Runtime, _ value: Value, _ parts: [String], itemized: Bool) -> String {
		let body = parts.joined(separator: ", ")
		if runtime.heap.isArray(value) {
			if let constraint = elementConstraintName(runtime, value) {
				// An array that holds its elements to a type shows as the
				// call that makes such an array, one of a class derived
				// from `Array` too.
				let name = runtime.types.isClass(runtime.heap.typeID(of: value)) ? "Array" : runtime.typeName(of: value)
				return "\(name)[\(constraint)].new(" + body + ")"
			}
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

	// A hash or a map, for `coreRakuText`.
	@inline(never)
	static func hashText(_ runtime: inout Runtime, _ value: Value, itemized: Bool) throws(Raise) -> String {
		if runtime.isObjectHash(value.ref) {
			return try objectHashText(&runtime, value, itemized: itemized)
		}
		if !runtime.types.isSubtype(runtime.heap.typeID(of: value), of: .hash) {
			return try mapText(&runtime, value, itemized: itemized)
		}
		// An assigned value lies in a container and shows as one item; a
		// list or a hash that was bound to its key has none.
		let result = try HashMethods.sortedTexts(&runtime, value, limit: nil) { (runtime: inout Runtime, key: Value, slot: Value) throws(Raise) -> String in
			try pairText(&runtime, key: key, runtime.heap.decont(slot), itemized: isHeld(runtime, slot))
		}
		if let valueName = try valueConstraintName(&runtime, value) {
			// A hash that holds its values to a type shows as the
			// declaration that makes such a hash.
			return declarationText("my \(valueName) %", result.texts, itemized: itemized)
		}
		return (itemized ? "${" : "{") + result.texts.joined(separator: ", ") + "}"
	}

	// Whether `.raku` writes a value as a structure of elements, which may
	// hold itself: a defined list or array (not a buffer) or a hash.
	static func isStructure(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		guard value.isObject, !Support.isTypeObject(runtime, value) else {
			return false
		}
		if runtime.heap.isHash(value) {
			return true
		}
		// A native array holds no structure and has a form of its own.
		guard runtime.heap.isList(value), !runtime.heap.isPacked(value) else {
			return false
		}
		let type = runtime.heap.typeID(of: value)
		return type == .list || type == .array || !BufferForms.isBuffer(runtime, value)
	}

	// The name of the type an array holds its elements to; nil for an
	// array that holds any value.
	static func elementConstraintName(_ runtime: borrowing Runtime, _ array: Value) -> String? {
		let descriptor = runtime.heap.field(array.ref, ListLayout.descriptor)
		guard descriptor.isObject else {
			return nil
		}
		let constraint = runtime.heap.field(descriptor.ref, DescriptorLayout.constraint)
		guard constraint.isObject else {
			return nil
		}
		let type = runtime.heap.typeID(of: constraint)
		if type == .mu || type == .any {
			return nil
		}
		return runtime.typeName(of: constraint)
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
		let present = try runtime.firstElements(of: value, lazyRakuElementLimit + 1)
		let more = present > lazyRakuElementLimit
		var parts: [String] = []
		var index = 0
		while index < lazyRakuElementLimit && index < present {
			// An element held in a container shows as one item, as in a
			// list with all its elements.
			let slot = runtime.heap.listSlot(value.ref, Int64(index))
			let element = slot.isAbsent ? runtime.listValue(value.ref, index) : slot
			parts.append(try rakuText(&runtime, element, itemized: slot.isContainer))
			index += 1
		}
		return (itemized ? "$(" : "(") + parts.joined(separator: ", ") + (more ? "...).lazy" : ").lazy")
	}

	// A `Map` shows as the call that makes it from its pairs, sorted by
	// key and written as pairs on their own are: `Map.new((:a(1),:b(2)))`.
	// A list among its values has a `$` only when the map holds it in a
	// container, which it does for a variable it was made with.
	static func mapText(_ runtime: inout Runtime, _ map: Value, itemized: Bool) throws(Raise) -> String {
		let name = runtime.typeName(of: map)
		let result = try HashMethods.sortedTexts(&runtime, map, limit: nil) { (runtime: inout Runtime, key: Value, slot: Value) throws(Raise) -> String in
			try pairText(&runtime, key: key, runtime.heap.decont(slot), itemized: isHeld(runtime, slot))
		}
		let form = result.texts.isEmpty ? name + ".new" : name + ".new((" + result.texts.joined(separator: ",") + "))"
		return itemized ? "$(" + form + ")" : form
	}

	// A hash that keeps its keys as objects shows as the declaration that
	// makes it: `(my Any %{Any} = 1 => 2)`. The type in front is that of
	// the values, the one in braces that of the keys; `Mu` for a hash that
	// says nothing about them. The entries are written as pairs are, in
	// the order `cmp` gives their keys. Only `Hash[Mu,Any]` shows as the
	// literal `:{…}`.
	static func objectHashText(_ runtime: inout Runtime, _ hash: Value, itemized: Bool) throws(Raise) -> String {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(hash)
		let keyType = runtime.hashKeyType(hash.ref)
		let keyName = keyType.isAbsent ? "Mu" : runtime.typeName(of: keyType)
		// Values of the type `Mu` are held to nothing: only the type of the
		// hash tells that they were declared so.
		let holdsAnything = keyType.isAbsent || runtime.containerElementType(of: runtime.heap.typeID(of: hash)) == .mu
		let valueName = try valueConstraintName(&runtime, hash) ?? (holdsAnything ? "Mu" : "Any")
		let parts = try HashMethods.sortedTexts(&runtime, hash, by: .value, limit: nil) { (runtime: inout Runtime, key: Value, slot: Value) throws(Raise) -> String in
			try pairText(&runtime, key: key, runtime.heap.decont(slot), itemized: isHeld(runtime, slot))
		}.texts
		if holdsAnything && !keyType.isAbsent && runtime.heap.typeID(of: keyType) == .any {
			let literal = ":{" + parts.joined(separator: ", ") + "}"
			return itemized ? "$(" + literal + ")" : literal
		}
		return declarationText("my \(valueName) %{\(keyName)}", parts, itemized: itemized)
	}

	// The declaration of a hash with its entries: `(my Int % = :a(1))`.
	static func declarationText(_ declaration: String, _ entries: [String], itemized: Bool) -> String {
		let content = entries.isEmpty ? declaration : declaration + " = " + entries.joined(separator: ", ")
		return (itemized ? "$(" : "(") + content + ")"
	}

	// The name of the type a hash was declared to hold values of, as the
	// declaration writes it (`Int`, `Any`, `Int:D`); nil for a hash declared
	// without one. The hash is reachable from a root.
	static func valueConstraintName(_ runtime: inout Runtime, _ hash: Value) throws(Raise) -> String? {
		guard let declared = runtime.hashValueType(hash) else {
			return nil
		}
		// A narrowed type is an object made for the question; its form is
		// its name.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let type = runtime.heap.keep(declared)
		return try rakuText(&runtime, type, itemized: false)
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
	// `Bool` value that is held in no container.
	static func pairText(_ runtime: inout Runtime, _ pair: Value) throws(Raise) -> String {
		// A pair is in no row of structures, and may hold itself.
		try runtime.requireNativeStack()
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(pair)
		let key = runtime.heap.decont(runtime.heap.pairKey(pair.ref))
		// A value held in a container shows as one item.
		let held = isHeld(runtime, runtime.heap.pairValue(pair.ref))
		let content = runtime.heap.decont(runtime.heap.pairValue(pair.ref))
		return try pairText(&runtime, key: key, content, itemized: held)
	}

	// Whether the value of a pair, a hash or a capture lies in a container.
	// The read-only cell an element bound to a plain value has is none to
	// a program: the element is the value.
	static func isHeld(_ runtime: borrowing Runtime, _ slot: Value) -> Bool {
		guard slot.isContainer else {
			return false
		}
		return !slot.isPlainContainer
			|| runtime.heap.field(slot.ref, ScalarLayout.descriptor) != .object(runtime.core.boundValueDescriptor)
	}

	// A key and a value as a pair: that of a pair, or an entry of a hash
	// or a capture. Both are outside of a container and reachable from a
	// root; `held` tells whether the value was in one.
	static func pairText(_ runtime: inout Runtime, key: Value, _ content: Value, itemized held: Bool) throws(Raise) -> String {
		if runtime.heap.isStr(key) && !Support.isTypeObject(runtime, key) {
			let keyName = runtime.heap.string(of: key)
			// A string that is a number too is no string in quotes, and
			// shows as itself below; so does a value of an enumeration,
			// which shows as its key.
			let isPlain = runtime.heap.typeID(of: key) == .str || !runtime.isEnumerationValue(key)
			if isPlain && (isName(keyName) || !Allomorphs.isAllomorph(runtime, key)) {
				return try entryText(&runtime, keyName, content, itemized: held)
			}
		}
		let valueText = try rakuText(&runtime, content, itemized: held)
		// A type object as the key shows as its name in parentheses, a pair
		// as the key in parentheses, so that the text reads back as the
		// same pair.
		if Support.isTypeObject(runtime, key) {
			return "(" + runtime.typeName(of: key) + ") => " + valueText
		}
		let keyText = try rakuText(&runtime, key, itemized: false)
		if runtime.heap.isPair(key) {
			return "(" + keyText + ") => " + valueText
		}
		return keyText + " => " + valueText
	}

	// One key and value as a pair shows them. A value held in a container,
	// as an element of a hash is, is itemized; a truth value is written in
	// the short form only when it is not.
	static func entryText(_ runtime: inout Runtime, _ key: String, _ value: Value, itemized: Bool) throws(Raise) -> String {
		if !itemized && value.isBool && isName(key) {
			return value.boolValue ? ":\(key)" : ":!\(key)"
		}
		let valueText = try rakuText(&runtime, value, itemized: itemized)
		if isName(key) {
			return ":\(key)(\(valueText))"
		}
		return StringMethods.quoted(key) + " => " + valueText
	}

	// Whether a key can follow the colon of a pair literal: words of
	// letters, digits and underscores, none of which begins with a digit,
	// joined by single hyphens or apostrophes (`a-b`, `isn't`).
	static func isName(_ key: String) -> Bool {
		var beginsWord = true
		// A letter with its combining marks is one character, told by the
		// letter.
		for character in key {
			guard let scalar = character.unicodeScalars.first else {
				return false
			}
			if scalar == "_" || isLetter(scalar) {
				beginsWord = false
			} else if beginsWord {
				return false
			} else if scalar == "-" || scalar == "'" {
				beginsWord = true
			} else if scalar.properties.generalCategory != .decimalNumber {
				return false
			}
		}
		// Nothing at all, or a joining character at the end.
		return !beginsWord
	}

	static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
		switch scalar.properties.generalCategory {
		case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
			return true
		default:
			return false
		}
	}
}
