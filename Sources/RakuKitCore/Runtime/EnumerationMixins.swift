// An enumeration on the right of `does` and `but`: `$x does E`,
// `$x but E::b`, `$x but E(1)`.
//
// The object becomes one of a class of its own, derived from its type and
// named after both (`Int+{E}`), the way a value that is no role is mixed in.
// The class has a method named like the enumeration, which gives what the
// object holds of it, and one method for each key, which tells whether that
// is the key.
//
// What the object holds of the enumeration is kept by the code of those
// methods: every mixin is a class of its own, so nothing has to be laid out
// in the object, and a number or a text takes the mixin like anything else.
// Mixed in with a value, the method gives that value and nothing can change
// it. Mixed in as a whole, the method gives a variable typed with the
// enumeration, which starts out as its type object and can be assigned to.
//
// The object is no value of the enumeration to the type tables: a parameter
// or a variable typed with the enumeration does not take it. The library
// asks ``Runtime/mixedEnumerationValue(of:in:)`` where a smartmatch against
// the enumeration or one of its values, and `.does`, have to see the mixin.

extension Runtime {
	/// The name of the native function a method of a key calls: what the
	/// object holds of the enumeration, as it is, then the value of the
	/// key. It tells whether the two hold the same. No program can write
	/// the name.
	public static let mixedEnumerationKeyRoutineName = "key of a mixed-in enumeration"

	/// Installs the native function of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreEnumerationMixins() {
		registerRoutine(Runtime.mixedEnumerationKeyRoutineName, CoreEnumerationMixins.isKey)
		registerRoutine(Runtime.composedEnumerationKeyRoutineName, CoreEnumerationMixins.isComposedKey)
		registerRoutine(Runtime.enumerationKeyMethodRoutineName, CoreEnumerationMixins.addKeyMethod)
	}

	/// The name of the native function a method of a key calls in a class
	/// that composed an enumeration (`class C does E`): what the attribute
	/// of the object holds, the enumeration, and the name of the key. It
	/// tells whether the attribute holds that key. No program can write
	/// the name.
	public static let composedEnumerationKeyRoutineName = "key of a composed enumeration"

	/// The name of the native function that adds the method of one key to
	/// a class that composed an enumeration: the class, the enumeration,
	/// and the name of the key. See
	/// ``addEnumerationKeyMethod(_:of:to:)``. No program can write the
	/// name.
	public static let enumerationKeyMethodRoutineName = "method for a key of a composed enumeration"

	/// Mixes an enumeration, or one of its values, into an object.
	///
	/// - Parameters:
	///   - object: The object as it is; a container is replaced by its
	///     content, and `does` on a number or a text stores the result
	///     into it. In rooted memory.
	///   - operand: What stands on the right of `does` or `but`; in rooted
	///     memory.
	///   - inPlace: True for `does`, false for `but`; see
	///     ``applyMixin(_:type:inPlace:)``.
	/// - Returns: The object with the enumeration mixed in, not rooted
	///   when it is a copy; nil, with nothing done, when the operand is
	///   neither an enumeration nor a value of one. `Bool` and its two
	///   values are none.
	/// - Throws: ``Raise`` of class `X::Mixin::NotComposable` for a value
	///   of an enumeration mixed into a type object with `but`, and in the
	///   cases of ``applyMixin(_:type:inPlace:)``.
	public mutating func mixInEnumeration(_ object: Value, _ operand: Value, inPlace: Bool) throws(Raise) -> Value? {
		let mixed = heap.decont(operand)
		if isFailure(mixed), let refusal = try refusedMember(mixed) {
			throw refusal
		}
		guard mixed.isObject, let owner = enumeration(of: heap.typeID(of: mixed)),
			let isKey = findRoutine(Runtime.mixedEnumerationKeyRoutineName)
		else {
			return nil
		}
		let subject = heap.decont(object)
		let base = heap.typeID(of: subject)
		guard base != .null else {
			throw fail(.invalidOperand, "An enumeration is mixed into nothing")
		}
		let isWhole = heap.header(of: mixed.ref).isTypeObject
		let name = types.name(of: owner)
		if !isWhole, !inPlace, subject.isObject, heap.header(of: subject.ref).isTypeObject, !isFailure(subject) {
			// A type object holds nothing a key could be told of.
			throw raise(.mixinNotComposable, "Cannot mix in non-composable type \(name) into object of type \(types.name(of: base))")
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(object)
		heap.protect(mixed)
		let made = try defineUnnamedType(name: "\(types.name(of: base))+{\(name)}", parents: [base])
		makeClass(of: made)
		types.classInfo(made)?.pointee.mixinBase = base
		// What the methods read: the value itself, or a variable of the
		// enumeration that starts out as its type object.
		var holder = mixed
		if isWhole {
			let descriptor = makeDescriptor(constraint: owner, defaultValue: mixed, name: "$!" + name)
			holder = heap.keep(makeScalar(descriptor: descriptor))
		}
		try addAssembledMethod(name, to: made, holder: holder, key: .absent, calling: isKey)
		let count = enumerationCount(of: owner) ?? 0
		var index = 0
		while index < count {
			// The lists of the enumeration keep both alive; they are read
			// anew on every turn, since a method was assembled in between.
			let key = heap.string(of: enumerationKey(of: owner, at: index))
			let value = enumerationValue(of: owner, at: index)
			index += 1
			if key == name {
				// The enumeration itself answers under that name.
				continue
			}
			try addAssembledMethod(key, to: made, holder: holder, key: value, calling: isKey)
		}
		composeClass(made)
		return try applyMixin(object, type: made, inPlace: inPlace)
	}

	// The error for `$x but E(7)` when no key of the enumeration holds 7:
	// what the call gave is a `Failure`, and what it was asked for cannot
	// be what the object holds of the enumeration. Nil for a `Failure` of
	// any other kind. The caller roots the `Failure`.
	mutating func refusedMember(_ failure: Value) throws(Raise) -> Raise? {
		let exception = heap.field(failure.ref, FailureLayout.exception)
		guard exception.isObject, typeName(of: exception) == "X::Enum::NoValue" else {
			return nil
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let wanted = heap.keep(try attributeValue(of: exception, named: "$!type"))
		let given = heap.keep(try attributeValue(of: exception, named: "$!value"))
		guard let owner = enumeration(of: heap.typeID(of: wanted)) else {
			return nil
		}
		// The failure is told by the error that takes its place.
		markHandled(failure)
		let descriptor = makeDescriptor(constraint: owner, defaultValue: wanted, name: "$!" + types.name(of: owner))
		heap.protect(.object(descriptor))
		return assignmentTypeFailure(given, descriptor, owner)
	}

	/// The error for a list of values to mix in at once (`$x but (a, b)`)
	/// that has two of one enumeration: each of them would give the object
	/// the method that says what it holds.
	///
	/// - Parameters:
	///   - values: What stands in the list, in rooted memory.
	///   - base: The type of the object.
	/// - Returns: The error to throw, of class
	///   `X::Role::Unresolved::Method`; nil when no two values are of one
	///   enumeration.
	mutating func conflictOfMixedMembers(_ values: [Value], into base: TypeID) -> Raise? {
		var seen: [TypeID] = []
		for value in values {
			guard let place = enumerationPosition(of: value) else {
				continue
			}
			if seen.contains(place.type) {
				let name = types.name(of: place.type)
				let target = "\(types.name(of: base))+{\(name),\(name)}"
				return raise(
					ExceptionName("X::Role::Unresolved::Method"),
					"Method '\(name)' must be resolved by class \(target) because it exists in multiple roles (\(name), \(name))",
					fields: [FaultField("method", .string(name)), FaultField("target", .string(target))])
			}
			seen.append(place.type)
		}
		return nil
	}

	// Adds one method of a mixed-in enumeration to the class of the mixin.
	// Without a key the method gives the holder as it is; with one it asks
	// the native function whether the holder holds that key. The code of
	// the method keeps both alive; the caller roots them until it is made.
	mutating func addAssembledMethod(_ name: String, to type: TypeID, holder: Value, key: Value, calling native: NativeID) throws(Raise) {
		var builder = CodeBuilder(name: name, parameterCount: 1)
		builder.closureType = .method
		let window = builder.newRegisters(2)
		let held = builder.constant(rooted: holder)
		builder.emit(.loadConst, window, held)
		if !key.isAbsent {
			let wanted = builder.constant(rooted: key)
			builder.emit(.loadConst, window.advanced(by: 1), wanted)
			builder.emitCallNative(native, window, argumentCount: 2)
		}
		builder.emit(.ret, window)
		let code: ObjRef
		do {
			code = try builder.finish(&self)
		} catch {
			throw fail(.invalidOperand, "The method of an enumeration that is mixed in cannot be assembled")
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(code))
		let method = heap.keep(makeClosure(of: code))
		try addCodeMethod(name, to: type, method)
	}

	/// What an object holds of an enumeration that was mixed into it.
	///
	/// - Parameters:
	///   - value: Any value; a container is read. In rooted memory.
	///   - enumeration: A type that belongs to an enumeration.
	/// - Returns: The value of the enumeration, or its type object when
	///   the enumeration was mixed in as a whole and nothing has been
	///   assigned yet; nil when the object has no such mixin. Kept alive
	///   by the class of the object.
	/// - Throws: Nothing of its own; the method it reads only loads.
	public mutating func mixedEnumerationValue(of value: Value, in enumeration: TypeID) throws(Raise) -> Value? {
		let subject = heap.decont(value)
		let type = heap.typeID(of: subject)
		// Nearly every value asked about holds nothing of any enumeration.
		// What is no object, or an object of a type of the core, is told
		// at once; an object of a class by its classes, which are few,
		// before the name of the enumeration is looked up as a symbol.
		guard subject.isObject, type != .null, type.raw > CoreOperators.lastFixedTypeNumber,
			let owner = self.enumeration(of: enumeration), mayHoldEnumeration(owner, type),
			self.enumeration(of: type) == nil, let name = symbols.lookup(types.name(of: owner))
		else {
			return nil
		}
		// The method is one of a class made by a mixin, or the accessor of
		// the attribute a class got when it composed the enumeration; a
		// method of that name the class of the object declares itself is
		// not asked.
		let entry = types.findMethod(name, in: type)
		guard entry.kind == .code, let info = types.classInfo(entry.owner) else {
			return nil
		}
		if info.pointee.mixinBase == .null {
			return try composedEnumerationValue(of: subject, in: owner)
		}
		let held = heap.decont(try callMethod(name, on: subject))
		guard held.isObject, self.enumeration(of: heap.typeID(of: held)) == owner else {
			return nil
		}
		return held
	}

	// Whether objects of a type can hold a value of an enumeration at
	// all: one of the classes of the type was made by a mixin, or has the
	// attribute a class gets when it composes that enumeration. Reads the
	// records of the classes and nothing else, which defines no type, so
	// the classes are walked where they lie.
	mutating func mayHoldEnumeration(_ owner: TypeID, _ type: TypeID) -> Bool {
		let (members, count) = types.linearization(of: type)
		var place = 0
		while place < count {
			let member = members[place]
			place += 1
			guard let info = types.classInfo(member) else {
				continue
			}
			if info.pointee.mixinBase != .null {
				return true
			}
			var index = 0
			while index < info.pointee.attributes.count {
				if info.pointee.attributes[index].sourceRole == owner {
					return true
				}
				index += 1
			}
		}
		return false
	}

	// MARK: An enumeration composed into a class

	/// Gives a class what `class C does E` asks for: an attribute named
	/// like the enumeration and typed with it, which the constructor takes
	/// a value for (`C.new(E => b)`), and a method of that name that reads
	/// it. The methods of the keys are added one by one
	/// (``addEnumerationKeyMethod(_:of:to:)``): the keys of an enumeration
	/// of the same unit are given only after the class is built.
	///
	/// The class passes for the enumeration to nobody: a variable typed
	/// with the enumeration does not take its objects.
	///
	/// - Parameters:
	///   - enumeration: An enumeration.
	///   - type: A class whose body is being built, or one that is
	///     complete.
	/// - Throws: ``Raise`` of class `X::Role::Attribute::Exists` when the
	///   class declares an attribute of the name itself, and when `type`
	///   is no class.
	public mutating func composeEnumeration(_ enumeration: TypeID, into type: TypeID) throws(Raise) {
		guard types.classInfo(type) != nil else {
			throw fail(.invalidOperand, "An enumeration can only be composed into a class")
		}
		let name = types.name(of: enumeration)
		var declaration = AttributeDeclaration(name: name, sigil: .scalar)
		declaration.isPublic = true
		declaration.type = enumeration
		let key = try declareRoleAttribute(declaration, from: enumeration, in: type)
		// The accessor: the value, never the container.
		var builder = CodeBuilder(name: name, parameterCount: 1)
		builder.closureType = .method
		let window = builder.newRegisters(2)
		builder.emit(.move, window, builder.parameter(0))
		let place = builder.constant(int: key)
		builder.emit(.loadConst, window.advanced(by: 1), place)
		builder.emitCallNative(classIntrinsics.attributeValue, window, argumentCount: 2)
		builder.emit(.ret, window)
		try addAssembledMethod(name, builder, to: type)
		// The keys the enumeration has by now; one that is still being
		// declared has none.
		let count = enumerationCount(of: enumeration) ?? 0
		var index = 0
		while index < count {
			let keyName = heap.string(of: enumerationKey(of: enumeration, at: index))
			index += 1
			try addEnumerationKeyMethod(keyName, of: enumeration, to: type)
		}
	}

	/// Adds the method of one key of an enumeration to a class that
	/// composed it: whether the attribute of the object holds that key.
	/// The key is looked up by its name when the method runs, so it need
	/// not exist yet.
	///
	/// - Parameters:
	///   - key: The name of the key. A key named like the enumeration is
	///     skipped: the accessor answers under that name.
	///   - enumeration: The enumeration.
	///   - type: A class ``composeEnumeration(_:into:)`` was called for.
	/// - Throws: ``Raise`` when the class has no attribute of the
	///   enumeration.
	public mutating func addEnumerationKeyMethod(_ key: String, of enumeration: TypeID, to type: TypeID) throws(Raise) {
		let name = types.name(of: enumeration)
		if key == name {
			return
		}
		guard let info = types.classInfo(type), let index = types.attributeIndex(named: name, sigil: .scalar, in: type),
			info.pointee.attributes[index].sourceRole == enumeration,
			let asks = findRoutine(Runtime.composedEnumerationKeyRoutineName)
		else {
			throw fail(.invalidOperand, "The class '\(types.name(of: type))' has not composed the enumeration '\(name)'")
		}
		var builder = CodeBuilder(name: key, parameterCount: 1)
		builder.closureType = .method
		let window = builder.newRegisters(3)
		builder.emit(.move, window, builder.parameter(0))
		let place = builder.constant(int: Runtime.attributeKey(declaredBy: type, index: index))
		builder.emit(.loadConst, window.advanced(by: 1), place)
		builder.emitCallNative(classIntrinsics.attributeValue, window, argumentCount: 2)
		let owner = builder.constant(typeObject: enumeration)
		builder.emit(.loadConst, window.advanced(by: 1), owner)
		let wanted = builder.constant(string: key)
		builder.emit(.loadConst, window.advanced(by: 2), wanted)
		builder.emitCallNative(asks, window, argumentCount: 3)
		builder.emit(.ret, window)
		try addAssembledMethod(key, builder, to: type)
	}

	// Finishes the code of an assembled method and adds it to a class.
	mutating func addAssembledMethod(_ name: String, _ assembled: CodeBuilder, to type: TypeID) throws(Raise) {
		let code: ObjRef
		do {
			code = try assembled.finish(&self)
		} catch {
			throw fail(.invalidOperand, "The method of an enumeration that is composed cannot be assembled")
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(code))
		let method = heap.keep(makeClosure(of: code))
		try addCodeMethod(name, to: type, method)
	}

	// What an object holds in the attribute its class, or a class that one
	// inherits from, got by composing an enumeration; nil for a type
	// object and for an object without such an attribute.
	mutating func composedEnumerationValue(of subject: Value, in enumeration: TypeID) throws(Raise) -> Value? {
		guard subject.isObject, !heap.header(of: subject.ref).isTypeObject else {
			return nil
		}
		let name = types.name(of: enumeration)
		for member in types.mro(of: heap.typeID(of: subject)) {
			guard let info = types.classInfo(member), let index = types.attributeIndex(named: name, sigil: .scalar, in: member),
				info.pointee.attributes[index].sourceRole == enumeration
			else {
				continue
			}
			let held = try attributeValue(of: subject, declaredBy: member, index: index)
			guard held.isObject, self.enumeration(of: heap.typeID(of: held)) == enumeration else {
				return nil
			}
			return held
		}
		return nil
	}
}

enum CoreEnumerationMixins {
	// See `Runtime.composedEnumerationKeyRoutineName`.
	static func isComposedKey(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, Runtime.composedEnumerationKeyRoutineName, &runtime)
		let owner = try CoreClasses.typeArgument(&runtime, arguments[1], Runtime.composedEnumerationKeyRoutineName)
		let key = try runtime.stringify(arguments[2])
		guard let wanted = runtime.enumerationValue(of: owner, named: key) else {
			throw runtime.fail(.invalidOperand, "The enumeration '\(runtime.types.name(of: owner))' has no key '\(key)'")
		}
		return try holdsKey(&runtime, arguments[0], wanted)
	}

	// See `Runtime.enumerationKeyMethodRoutineName`.
	static func addKeyMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, Runtime.enumerationKeyMethodRoutineName, &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], Runtime.enumerationKeyMethodRoutineName)
		let owner = try CoreClasses.typeArgument(&runtime, arguments[1], Runtime.enumerationKeyMethodRoutineName)
		guard runtime.enumerationRecord(owner) != nil else {
			// What the name stood for when the code was compiled is no
			// enumeration: the composition has refused it already.
			return arguments[0]
		}
		let key = try runtime.stringify(arguments[2])
		try runtime.addEnumerationKeyMethod(key, of: owner, to: type)
		return arguments[0]
	}

	// Whether what an object holds of an enumeration is a key. Keys that
	// hold the same are the same to this question, as they are to `==`.
	// An object that holds no value yet has nothing to compare: the type
	// object it holds instead is no number.
	static func holdsKey(_ runtime: inout Runtime, _ held: Value, _ key: Value) throws(Raise) -> Value {
		guard let wanted = runtime.enumerationPosition(of: key) else {
			return .bool(false)
		}
		guard let own = runtime.enumerationPosition(of: held) else {
			if held.isObject, runtime.heap.header(of: held.ref).isTypeObject, !runtime.isFailure(held),
				runtime.enumeration(of: runtime.heap.typeID(of: held)) == wanted.type
			{
				throw runtime.raise(
					.numericUninitialized,
					"Use of uninitialized value of type \(runtime.types.name(of: wanted.type)) in numeric context")
			}
			return .bool(false)
		}
		guard own.type == wanted.type else {
			return .bool(false)
		}
		let one = runtime.enumerationPayload(of: own.type, at: own.index)
		let other = runtime.enumerationPayload(of: wanted.type, at: wanted.index)
		return .bool(runtime.enumerationPayloadsMatch(one, other))
	}

	// See `Runtime.mixedEnumerationKeyRoutineName`.
	static func isKey(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, Runtime.mixedEnumerationKeyRoutineName, &runtime)
		let held = runtime.heap.decont(arguments[0])
		let key = runtime.heap.decont(arguments[1])
		return try holdsKey(&runtime, held, key)
	}
}
