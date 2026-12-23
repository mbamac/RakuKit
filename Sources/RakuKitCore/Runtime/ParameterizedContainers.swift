// `Array[T]` and `Hash[T]`: an array or a hash whose elements are of one
// type, as a type that can be named.
//
// The object itself stays what `my T @a` makes: an `Array` or a `Hash`
// with a descriptor for its elements. The type written with brackets is a
// type of its own below `Array` or `Hash`, made the first time it is asked
// for; it knows the type of the elements, its method `new` makes a
// container with that descriptor, and `.WHAT` of such a container answers
// with it. Everything that tells an array by what it is made of goes on
// working, since no object has the new type as its own.

extension Runtime {
	/// The type of the elements of `Array[T]` or `Hash[T]`; nil for every
	/// other type.
	public func containerElementType(of type: TypeID) -> TypeID? {
		containerElementTypes[type.raw]
	}

	/// The type `Array[T]` or `Hash[T]`, the same one every time.
	///
	/// - Parameters:
	///   - base: `TypeID.array` or `TypeID.hash`.
	///   - element: The type of the elements.
	///   - definedness: Whether the elements have to be instances
	///     (`Array[Str:D]`) or type objects.
	/// - Returns: The type, named after the base with the name of the
	///   element type in brackets. It inherits from the base.
	/// - Throws: ``Raise`` when the type cannot be defined.
	public mutating func parameterizedContainerType(
		_ base: TypeID, element: TypeID, definedness: ParameterInfo.Definedness = .any
	) throws(Raise) -> TypeID {
		// The base is one of two low numbers: two bits above the element
		// are free for the definedness.
		let key = UInt64(base.raw) << 34 | UInt64(definedness.rawValue) << 32 | UInt64(element.raw)
		if let made = containerParameterizations[key] {
			return made
		}
		var suffix = ""
		switch definedness {
		case .any:
			break
		case .defined:
			suffix = ":D"
		case .undefined:
			suffix = ":U"
		}
		let name = "\(types.name(of: base))[\(types.name(of: element))\(suffix)]"
		let made = try defineUnnamedType(name: name, parents: [base])
		containerElementTypes[made.raw] = element
		if definedness != .any {
			containerElementDefinedness[made.raw] = definedness
		}
		containerParameterizations[key] = made
		// The one native function all these types share, registered when
		// the runtime was made: no native function is registered while a
		// program runs.
		if let constructor = findRoutine(Runtime.typedContainerConstructorName) {
			types.addMethod(.nativeFunction(constructor), named: symbols.intern("new"), to: made)
		}
		return made
	}

	/// The name the constructor of `Array[T]` and `Hash[T]` is registered
	/// under; it is their method `new`, and no routine a program calls.
	public static let typedContainerConstructorName = "typed container constructor"

	/// The name of the routine of the library that gives the type
	/// `array[T]`: one argument, the type object of a native type (`int8`);
	/// the result is the type object of the array type, the same one every
	/// time. It throws for a type that is not native. No program can write
	/// the name.
	public static let nativeArrayTypeRoutineName = "native array type"

	/// The name of the type whose argument in brackets is a native type:
	/// `array[int]`.
	public static let nativeArrayTypeName = "array"

	/// Tells whether a type is the one `array[T]` is written with, in a
	/// runtime whose library makes such types.
	public func isNativeArrayBase(_ type: TypeID) -> Bool {
		findRoutine(Runtime.nativeArrayTypeRoutineName) != nil && findType(named: Runtime.nativeArrayTypeName) == type
	}

	/// The type `array[T]` for an element type, from the routine of the
	/// library that makes it (``nativeArrayTypeRoutineName``).
	///
	/// - Parameter element: The type object between the brackets, in
	///   rooted memory.
	/// - Throws: ``Raise`` for an element type that is not native, and in
	///   a runtime without the routine.
	public mutating func nativeArrayType(element: Value) throws(Raise) -> TypeID {
		guard let maker = findRoutine(Runtime.nativeArrayTypeRoutineName) else {
			throw raise(.notParametric, "\(Runtime.nativeArrayTypeName) cannot be parameterized")
		}
		let made = try callNative(maker, [element])
		guard made.isObject, heap.header(of: made.ref).isTypeObject else {
			throw fail(.invalidOperand, "\(Runtime.nativeArrayTypeRoutineName) gave no type")
		}
		return heap.typeID(of: made)
	}

	// MARK: `Positional[T]`

	/// Tells whether a type takes the type of elements as an argument
	/// without being a role of the type tables: the built-in role
	/// `Positional`.
	public func takesElementType(_ type: TypeID) -> Bool {
		builtinRoles[type.raw] == .positional
	}

	/// The type `Positional[T]`, the same one every time: what is
	/// positional and holds its elements to a type that is `T` or passes
	/// for it. No object has it as its own; ``typeConforms(_:to:)`` and
	/// ``isTypedContainer(_:of:)`` answer for it.
	///
	/// - Parameters:
	///   - base: The built-in role `Positional`.
	///   - element: The type of the elements.
	/// - Throws: ``Raise`` when the type cannot be defined.
	public mutating func parameterizedPositionalType(
		_ base: TypeID, element: TypeID, definedness: ParameterInfo.Definedness = .any
	) throws(Raise) -> TypeID {
		// The same table as `Array[T]`: the base tells the entries apart,
		// and the two bits above the element say what it has to be.
		let key = UInt64(base.raw) << 34 | UInt64(definedness.rawValue) << 32 | UInt64(element.raw)
		if let made = containerParameterizations[key] {
			return made
		}
		var suffix = ""
		if definedness == .defined {
			suffix = ":D"
		} else if definedness == .undefined {
			suffix = ":U"
		}
		let name = "\(types.name(of: base))[\(types.name(of: element))\(suffix)]"
		let made = try defineUnnamedType(name: name, parents: [base])
		containerElementTypes[made.raw] = element
		if definedness != .any {
			containerElementDefinedness[made.raw] = definedness
		}
		containerParameterizations[key] = made
		return made
	}

	// The type of elements `Positional[T]` was made with; nil for every
	// other type.
	func positionalArgument(of type: TypeID) -> TypeID? {
		guard let element = containerElementTypes[type.raw], let base = types.parents(of: type).first,
			builtinRoles[base.raw] == .positional
		else {
			return nil
		}
		return element
	}

	// The type of elements a type of positional objects says its objects
	// hold: that of `Array[T]`, and for an array of a native type the
	// native type its name is written with (`array[int8]`), also for a
	// class derived from one. Nil for every other type.
	func declaredElementType(ofType type: TypeID) -> TypeID? {
		if let element = containerElementTypes[type.raw], types.parents(of: type).first == .array {
			return element
		}
		let prefix = Runtime.nativeArrayTypeName + "["
		for member in types.mro(of: type) {
			let name = types.name(of: member)
			if name.hasPrefix(prefix), name.hasSuffix("]") {
				return findType(named: String(name.dropFirst(prefix.count).dropLast()))
			}
		}
		return nil
	}

	// Whether a type passes for `Positional[T]`, `wanted`: it says of its
	// objects that they hold elements of a type that is `T`, is derived
	// from it or does it. A native type counts as the type its values
	// have: `array[int]` passes for `Positional[Int]`, and not for
	// `Positional[int8]`. A type that says nothing of its elements does
	// not pass, whatever `T` is. Asked only where the type tables have
	// answered no.
	@inline(never)
	func conformsToPositional(_ type: TypeID, _ wanted: TypeID) -> Bool {
		guard var asked = positionalArgument(of: wanted), var held = declaredElementType(ofType: type) else {
			return false
		}
		let wantsDefinedness = containerElementDefinedness[wanted.raw] ?? .any
		if wantsDefinedness != .any {
			// `Positional[Str:D]`: the elements have to be held to the
			// same. Those of an array of a native type always have a
			// value.
			let isNative = types.parents(of: type).first != .array
			let holds = isNative ? ParameterInfo.Definedness.defined : (containerElementDefinedness[type.raw] ?? .any)
			guard holds == wantsDefinedness else {
				return false
			}
		}
		if held == asked {
			return true
		}
		// A subset stands for the type it narrows, on either side: the
		// elements are not asked one by one.
		if types.isSubset(asked) {
			asked = types.subsetBase(of: asked)
		}
		if types.isSubset(held) {
			held = types.subsetBase(of: held)
		}
		return held == asked || types.isSubtype(held, of: asked) || (builtinRoles[asked.raw] != nil && typeConforms(held, to: asked))
	}

	/// What a container that holds nothing gets to hold when an element
	/// of it is stored into or it is pushed to: an `Array` or a `Hash`,
	/// and for a container typed `Array[T]` or `Hash[T]` one whose
	/// elements are held to `T`.
	///
	/// - Parameters:
	///   - container: The container, a variable or an element that does
	///     not exist yet; in rooted memory.
	///   - positional: True for an array, false for a hash.
	/// - Returns: The empty array or hash; not rooted. The caller assigns
	///   it to the container.
	public mutating func vivifiedContent(for container: Value, positional: Bool) -> Value {
		guard container.isContainer else {
			return positional ? makeArray() : makeHash()
		}
		var descriptor = heap.field(container.ref, ScalarLayout.descriptor).ref
		if DescriptorFlags(rawValue: heap.aux(of: descriptor)).contains(.vivifying) {
			descriptor = vivifierDescriptor(container.ref)
		}
		let constraint = heap.field(descriptor, DescriptorLayout.constraint)
		let facade = heap.typeID(of: constraint)
		guard constraint.isObject, facade != .null, let element = containerElementTypes[facade.raw],
			objectHashKeyTypes[facade.raw] == nil, types.parents(of: facade).first == (positional ? TypeID.array : TypeID.hash)
		else {
			return positional ? makeArray() : makeHash()
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let initial = Value.object(types.typeObject(of: element))
		let elements = makeDescriptor(
			constraint: element, defaultValue: initial, name: "", definedness: containerElementDefinedness[facade.raw] ?? .any)
		heap.protect(.object(elements))
		return positional ? makeArray(descriptor: elements) : makeHash(descriptor: elements)
	}

	/// Installs the native function of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreParameterizedContainers() {
		registerRoutine(Runtime.typedContainerConstructorName, CoreParameterizedContainers.new)
	}

	/// Tells whether a value is what a container typed `Array[T]` or
	/// `Hash[T]` takes: an array or a hash whose elements are held to
	/// exactly that type, `:D` and `:U` included. An array of a narrower
	/// type of elements is not one. Nothing is allocated.
	///
	/// - Parameters:
	///   - value: A value without a container.
	///   - facade: Any type; the answer is false when it is no `Array[T]`
	///     or `Hash[T]`.
	public func isTypedContainer(_ value: Value, of facade: TypeID) -> Bool {
		if let asked = positionalArgument(of: facade) {
			// `Positional[T]`: an array declared with a type of elements
			// that passes for `T`, or an object of a type that says
			// itself what its elements are (an array of a native type).
			guard value.isObject, heap.isDefined(value) else {
				return false
			}
			guard heap.typeID(of: value) == .array else {
				return conformsToPositional(heap.typeID(of: value), facade)
			}
			let held = heap.field(value.ref, ListLayout.descriptor)
			guard held.isObject else {
				return false
			}
			var element = heap.typeID(of: heap.field(held.ref, DescriptorLayout.constraint))
			guard element != .null, element != .mu else {
				return false
			}
			let wantsDefinedness = containerElementDefinedness[facade.raw] ?? .any
			if wantsDefinedness != .any {
				let flags = DescriptorFlags(rawValue: heap.aux(of: held.ref))
				let holds: ParameterInfo.Definedness = flags.contains(.definite) ? .defined : flags.contains(.undefinite) ? .undefined : .any
				guard holds == wantsDefinedness else {
					return false
				}
			}
			var wanted = asked
			if types.isSubset(wanted) {
				wanted = types.subsetBase(of: wanted)
			}
			if types.isSubset(element) {
				element = types.subsetBase(of: element)
			}
			return element == wanted || types.isSubtype(element, of: wanted)
				|| (builtinRoles[wanted.raw] != nil && typeConforms(element, to: wanted))
		}
		// `Hash[V,K]` keeps the type of its values in the same table, but
		// its hashes are objects of its own type.
		guard let element = containerElementTypes[facade.raw], objectHashKeyTypes[facade.raw] == nil, value.isObject,
			heap.isDefined(value)
		else {
			return false
		}
		let type = heap.typeID(of: value)
		var held = Value.absent
		if type == .array {
			held = heap.field(value.ref, ListLayout.descriptor)
		} else if type == .hash {
			held = heap.field(value.ref, HashLayout.descriptor)
		}
		guard held.isObject, types.parents(of: facade).first == type,
			heap.typeID(of: heap.field(held.ref, DescriptorLayout.constraint)) == element
		else {
			return false
		}
		let flags = DescriptorFlags(rawValue: heap.aux(of: held.ref))
		let definedness: ParameterInfo.Definedness = flags.contains(.definite) ? .defined : flags.contains(.undefinite) ? .undefined : .any
		return definedness == containerElementDefinedness[facade.raw] ?? .any
	}

	/// The type a descriptor holds its container to, as a value a program
	/// can ask about: the type object, or for a descriptor that takes
	/// only instances or only type objects (`my Int:D @a`, `Array[Rat:D]`)
	/// the type narrowed the same way, made now.
	///
	/// - Parameter descriptor: A descriptor reachable from a root; it is
	///   not kept alive here.
	/// - Returns: The value, not rooted when it was made now.
	public mutating func declaredType(ofDescriptor descriptor: ObjRef) -> Value {
		let constraint = heap.field(descriptor, DescriptorLayout.constraint)
		let flags = DescriptorFlags(rawValue: heap.aux(of: descriptor))
		guard constraint.isObject, flags.contains(.definite) || flags.contains(.undefinite) else {
			return constraint
		}
		// The type object is kept alive by the table of types.
		return makeDefiniteType(constraint, wantsDefined: flags.contains(.definite))
	}

	/// The type an array was declared to hold elements of (`my Int @a`),
	/// narrowed as it was declared (`my Int:D @a` gives `Int:D`).
	///
	/// - Parameter value: Any value, outside of a container, reachable
	///   from a root.
	/// - Returns: The type; nil for a positional object declared without
	///   a type of elements, for a type object and for what is none.
	public mutating func listElementType(_ value: Value) -> Value? {
		guard value.isObject, heap.isList(value), !heap.header(of: value.ref).isTypeObject else {
			return nil
		}
		let descriptor = heap.field(value.ref, ListLayout.descriptor)
		guard descriptor.isObject, heap.field(descriptor.ref, DescriptorLayout.constraint).isObject else {
			return nil
		}
		return declaredType(ofDescriptor: descriptor.ref)
	}

	/// What `.WHAT` answers for an array or a hash declared with a type
	/// for its elements: the type object of `Array[T]` or `Hash[T]`.
	///
	/// - Parameter value: A value without a container.
	/// - Returns: The type object, or `nil` for everything else, an array
	///   or a hash of a type of its own included.
	public mutating func typedContainerObject(of value: Value) -> Value? {
		guard value.isObject, heap.isDefined(value) else {
			return nil
		}
		let type = heap.typeID(of: value)
		var held = Value.absent
		if type == .array {
			held = heap.field(value.ref, ListLayout.descriptor)
		} else if type == .hash {
			held = heap.field(value.ref, HashLayout.descriptor)
		}
		guard held.isObject else {
			return nil
		}
		let element = heap.typeID(of: heap.field(held.ref, DescriptorLayout.constraint))
		guard element != .null, element != .mu else {
			return nil
		}
		let flags = DescriptorFlags(rawValue: heap.aux(of: held.ref))
		let definedness: ParameterInfo.Definedness = flags.contains(.definite) ? .defined : flags.contains(.undefinite) ? .undefined : .any
		do {
			let made = try parameterizedContainerType(type, element: element, definedness: definedness)
			return .object(types.typeObject(of: made))
		} catch {
			// The type table is full: the plain type answers.
			clearPendingFailure()
			return nil
		}
	}
}

// `Set[T]`, `Bag[T]`, `Mix[T]` and their mutable forms: a class of the
// prelude that holds its elements under keys, with the type of the keys as
// its argument.
//
// Unlike `Array[T]`, the type written with brackets is a class of its own
// below the one it was made from, and its objects are of that class: the
// constructor it inherits makes them. The class only knows the type of the
// keys (`keyTypeRoutineName` tells it to the code of the prelude, which
// checks every key it stores); everything else is inherited.

extension Runtime {
	/// The name of the role whose classes take the type of their keys as
	/// an argument. The role is declared by the prelude and found by its
	/// name; a runtime without it has no such classes.
	public static let keyedRoleName = "QuantHash"

	/// Tells whether a type is a class that takes the type of its keys as
	/// an argument (`Bag[Str]`): a class that does the role named
	/// ``keyedRoleName``.
	public func takesKeyType(_ type: TypeID) -> Bool {
		guard let role = findType(named: Runtime.keyedRoleName), type != role, types.isClass(type) else {
			return false
		}
		return typeConforms(type, to: role)
	}

	/// The class `Bag[T]`, the same one every time.
	///
	/// - Parameters:
	///   - base: A class ``takesKeyType(_:)`` accepts.
	///   - key: The type of the keys.
	/// - Returns: The class, named after the base with the name of the
	///   type of the keys in brackets. It inherits from the base and is
	///   instantiated like it.
	/// - Throws: ``Raise`` when the type cannot be defined.
	public mutating func parameterizedKeyedType(_ base: TypeID, key: TypeID) throws(Raise) -> TypeID {
		// The same table as `Array[T]` and `Hash[T]`: the base tells
		// the entries apart.
		let entry = UInt64(base.raw) << 34 | UInt64(key.raw)
		if let made = containerParameterizations[entry] {
			return made
		}
		let name = "\(types.name(of: base))[\(types.name(of: key))]"
		let made = try defineUnnamedType(name: name, parents: [base])
		makeClass(of: made)
		types.classesChanged()
		containerElementTypes[made.raw] = key
		containerParameterizations[entry] = made
		return made
	}

	/// The type of the keys the class of a value was made with
	/// (`Bag[Str]`, and every class below it); nil for a value of any
	/// other type.
	///
	/// - Parameter value: Any value, an instance or a type object.
	public func keyType(of value: Value) -> TypeID? {
		let type = heap.typeID(of: heap.decont(value))
		guard type != .null, type != .array, type != .hash else {
			return nil
		}
		for member in types.mro(of: type) {
			guard let key = containerElementTypes[member.raw], let base = types.parents(of: member).first else {
				continue
			}
			// `Array[T]` and `Hash[T]` are in the same table.
			if base != TypeID.array && base != TypeID.hash {
				return key
			}
		}
		return nil
	}

	/// The name of the routine that tells the code of the prelude the
	/// type of the keys of a container: one argument, an object or a type
	/// object; the type object of the type its class was made with
	/// (`Bag[Str]`), `Mu` for a class made with none.
	public static let keyTypeRoutineName = "KEY-TYPE-OF"

	/// The name of the routine the code of the prelude checks a key
	/// with before it stores it: two arguments, the container (an object
	/// or a type object) and the key. It returns the key, and fails with
	/// `X::TypeCheck::Binding` for a key that is not of the type the
	/// class of the container was made with. A container of a class made
	/// with no type takes every key.
	public static let checkKeyRoutineName = "CHECK-KEY-TYPE"

	/// Installs the routine of the keyed types and the method
	/// `parameterize` of the metaobject. Called once, when the runtime is
	/// created, behind everything else: the numbers of the native
	/// functions before it stay as they are.
	mutating func installCoreKeyedTypes() {
		registerRoutine(Runtime.keyTypeRoutineName, CoreParameterizedContainers.keyTypeOf)
		registerRoutine(Runtime.checkKeyRoutineName, CoreParameterizedContainers.checkKey)
		addMethod("parameterize", to: classSupport.metaType, CoreParameterizedContainers.howParameterize)
	}
}

enum CoreParameterizedContainers {
	// See `Runtime.keyTypeRoutineName`.
	static func keyTypeOf(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.keyTypeRoutineName, &runtime)
		let key = runtime.keyType(of: arguments[0]) ?? .mu
		return .object(runtime.types.typeObject(of: key))
	}

	// See `Runtime.checkKeyRoutineName`.
	static func checkKey(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, Runtime.checkKeyRoutineName, &runtime)
		guard let wanted = runtime.keyType(of: arguments[0]), wanted != .mu else {
			return arguments[1]
		}
		// The key lies in the register of the call while a condition of
		// the type runs.
		if try runtime.belongs(arguments[1], to: wanted) {
			return arguments[1]
		}
		throw runtime.plainBindingTypeFailure(expected: wanted, runtime.heap.decont(arguments[1]))
	}

	// `T.^parameterize(Str)`: the type `T[Str]`, as the brackets make it.
	// The metaobject, the type, then the arguments.
	static func howParameterize(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 2 else {
			throw runtime.fail(.wrongArgumentCount, "parameterize takes a type and its arguments")
		}
		let type = CoreClasses.subject(&runtime, arguments)
		var values: [Value] = []
		var index = 2
		while index < arguments.count {
			values.append(runtime.heap.decont(arguments[index]))
			index += 1
		}
		// The arguments lie in the registers of the call for as long as
		// this runs.
		let made = try runtime.parameterizeRole(type, values)
		return .object(runtime.types.typeObject(of: made))
	}

	// `Array[T].new(…)`, `Hash[T].new(…)`: what the constructor of the
	// base type makes of the arguments, stored into a container whose
	// elements have to be of the type; a value that is not fails the way
	// an assignment to `my T @a` does.
	static func new(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let type = runtime.heap.typeID(of: invocant)
		guard type != .null, let element = runtime.containerElementTypes[type.raw], let base = runtime.types.parents(of: type).first else {
			throw runtime.fail(.invalidOperand, "The constructor of a container with typed elements was called on something else")
		}
		let name = runtime.symbols.intern("new")
		let entry = runtime.types.findMethod(name, in: base)
		guard entry.isPresent else {
			throw runtime.methodNotFound(name, invocant)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		// The constructor of the base type sees its own type object; the
		// register is the caller's, and takes the result afterwards.
		arguments.base[0] = .object(runtime.types.typeObject(of: base))
		let plain = runtime.heap.keep(try runtime.invoke(entry, arguments))
		let initial = Value.object(runtime.types.typeObject(of: element))
		let descriptor = runtime.makeDescriptor(
			constraint: element, defaultValue: initial, name: "", definedness: runtime.containerElementDefinedness[type.raw] ?? .any)
		runtime.heap.protect(.object(descriptor))
		if base == .array {
			if runtime.heap.isShaped(plain), let sizes = runtime.shape(of: plain.ref) {
				// Made with `:shape`: an array with that shape and
				// elements of the type. The leaves that were given a
				// value take it; one that was not stays without, and is
				// not held to the type.
				let shaped = runtime.heap.keep(try runtime.makeShapedArray(descriptor: descriptor, shape: sizes))
				try runtime.arrayStore(shaped.ref, from: plain)
				return shaped
			}
			let typed = runtime.heap.keep(runtime.makeArray(descriptor: descriptor))
			try runtime.arrayStore(typed.ref, from: plain)
			return typed
		}
		let typed = runtime.heap.keep(runtime.makeHash(descriptor: descriptor))
		try runtime.hashAssign(typed.ref, from: plain)
		return typed
	}
}
