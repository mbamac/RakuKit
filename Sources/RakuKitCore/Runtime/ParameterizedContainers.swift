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

	// The class `H[Value, Key]` under a class of a program that is a
	// `Hash`, the same one every time: its hashes keep their keys as
	// objects of `keys` and their values to `values`.
	@inline(never)
	mutating func parameterizedObjectHashType(
		_ base: TypeID, values: (name: String, type: TypeID), keys: (name: String, type: TypeID)
	) throws(Raise) -> TypeID {
		// Kept in the table of `Array[T]` under the class with the type
		// of values alone (`H[Value]`), which takes no argument itself:
		// no other entry has such a base. The two bits above the argument
		// hold a value no definedness has.
		let inner = try parameterizedContainerType(base, element: values.type)
		let key = UInt64(inner.raw) << 34 | UInt64(3) << 32 | UInt64(keys.type.raw)
		if let made = containerParameterizations[key] {
			return made
		}
		let made = try defineUnnamedType(name: "\(types.name(of: base))[\(values.name),\(keys.name)]", parents: [base])
		objectHashKeyTypes[made.raw] = keys.type
		// The type of the values, which a binding to `my T %h` is
		// checked against.
		containerElementTypes[made.raw] = values.type
		containerParameterizations[key] = made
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

	// MARK: `Associative[T]`

	/// Tells whether a type takes the type of values as an argument
	/// without being a role of the type tables: the built-in role
	/// `Associative`. The type with its argument is kept the way
	/// `Positional[T]` is (``parameterizedPositionalType(_:element:definedness:)``).
	public func takesValueType(_ type: TypeID) -> Bool {
		builtinRoles[type.raw] == .associative
	}

	// The type of values `Associative[T]` was made with; nil for every
	// other type.
	func associativeArgument(of type: TypeID) -> TypeID? {
		guard let element = containerElementTypes[type.raw], let base = types.parents(of: type).first,
			builtinRoles[base.raw] == .associative
		else {
			return nil
		}
		return element
	}

	// Whether a type passes for `Associative[T]`: it is `Hash[V]`, or a
	// class that does `Associative[V]`, and `V` is `T` or passes for it.
	// A type that says nothing of its values does not pass.
	func conformsToAssociative(_ type: TypeID, _ asked: TypeID, _ wantsDefinedness: ParameterInfo.Definedness) -> Bool {
		var members = types.mro(of: type)
		members.append(contentsOf: types.conformances(of: type))
		for member in members {
			guard let held = containerElementTypes[member.raw], let base = types.parents(of: member).first,
				base == .hash || builtinRoles[base.raw] == .associative
			else {
				continue
			}
			let holds = containerElementDefinedness[member.raw] ?? .any
			if wantsDefinedness != .any && holds != wantsDefinedness {
				continue
			}
			if held == asked || types.isSubtype(held, of: asked) || (builtinRoles[asked.raw] != nil && typeConforms(held, to: asked)) {
				return true
			}
		}
		return false
	}

	// MARK: `Callable[T]`

	/// Tells whether a type takes the type code returns as an argument:
	/// the built-in role `Callable`.
	public func takesReturnType(_ type: TypeID) -> Bool {
		builtinRoles[type.raw] == .callable
	}

	// The type `Callable[T]` was made with; nil for every other type.
	func callableArgument(of type: TypeID) -> TypeID? {
		guard let returned = containerElementTypes[type.raw], let base = types.parents(of: type).first,
			builtinRoles[base.raw] == .callable
		else {
			return nil
		}
		return returned
	}

	// Whether a type passes for `Callable[T]`: it is the type of code
	// that says it returns a type that is `T` or passes for it, narrowed
	// to instances or to type objects when `T` is. Code that says nothing
	// of what it returns passes for no `Callable[T]`.
	func conformsToCallable(_ type: TypeID, _ asked: TypeID, _ wantsDefinedness: ParameterInfo.Definedness) -> Bool {
		// The classes the type inherits from, and the types it passes for
		// without inheriting: a class that does `Callable[T]`.
		var members = types.mro(of: type)
		members.append(contentsOf: types.conformances(of: type))
		for member in members {
			guard let held = callableArgument(of: member) else {
				continue
			}
			let holds = containerElementDefinedness[member.raw] ?? .any
			if wantsDefinedness != .any && holds != wantsDefinedness {
				continue
			}
			if held == asked || types.isSubtype(held, of: asked) || (builtinRoles[asked.raw] != nil && typeConforms(held, to: asked)) {
				return true
			}
		}
		return false
	}

	/// The type of the code of one kind that says it returns a type: a
	/// type below the kind (`Sub`, `Method`, `Block`) and below
	/// `Callable[T]`, named after both (`Sub+{Callable[Int]}`), the same
	/// one every time. Code that declares what it returns is of it, so
	/// that the type tables answer what the code passes for.
	///
	/// - Parameters:
	///   - base: The kind of the code.
	///   - returned: The type the code says it returns; a type narrowed
	///     to instances or to type objects gives `Callable[T:D]` or
	///     `Callable[T:U]`.
	/// - Returns: The type; `base` when the runtime has no `Callable`.
	/// - Throws: ``Raise`` when the type cannot be defined.
	public mutating func callableMixinType(_ base: TypeID, returns returned: TypeID) throws(Raise) -> TypeID {
		guard let callable = findType(named: "Callable"), takesReturnType(callable) else {
			return base
		}
		var element = returned
		var definedness = ParameterInfo.Definedness.any
		if isCoercionType(returned), coercionSource(of: returned) == .null {
			element = coercionTarget(of: returned)
			definedness = coercionDefinedness(of: returned)
		}
		let role = try parameterizedPositionalType(callable, element: element, definedness: definedness)
		// The table of `Array[T]` and `Positional[T]`: the two bits above
		// the argument hold a value no definedness has, which tells these
		// entries from theirs.
		let key = UInt64(base.raw) << 34 | UInt64(3) << 32 | UInt64(role.raw)
		if let made = containerParameterizations[key] {
			return made
		}
		let name = "\(types.name(of: base))+{\(types.name(of: role))}"
		let made = try defineUnnamedType(name: name, parents: [base, role])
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
		// A class that does `Positional[T]` passes for that type without
		// inheriting from it.
		for member in types.conformances(of: type) {
			if let element = positionalArgument(of: member) {
				return element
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
		if let returned = callableArgument(of: wanted) {
			// `Callable[T]`: asked of what the code says it returns.
			return conformsToCallable(type, returned, containerElementDefinedness[wanted.raw] ?? .any)
		}
		if let values = associativeArgument(of: wanted) {
			// `Associative[T]`: asked of what the type says its values
			// are.
			return conformsToAssociative(type, values, containerElementDefinedness[wanted.raw] ?? .any)
		}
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
		// One look into each table for every kind of type: `Array[T]` and
		// `Hash[T]`, the common ones, never reach the table of roles.
		guard let asked = containerElementTypes[facade.raw], let base = types.parents(of: facade).first else {
			return false
		}
		let direct = base == .array || base == .hash
		let role = direct ? nil : builtinRoles[base.raw]
		if role == .positional {
			// `Positional[T]`: an array declared with a type of elements
			// that passes for `T`, or an object of a type that says
			// itself what its elements are (an array of a native type).
			guard value.isObject, heap.isDefined(value) else {
				return false
			}
			guard heap.typeID(of: value) == .array else {
				// Also an object of a class that does the role with this
				// argument, which the type tables know.
				return typeConforms(heap.typeID(of: value), to: facade)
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
		if role == .associative {
			// `Associative[T]`: a hash declared with a type of values
			// that passes for `T`, or an object of a class that says
			// itself what its values are.
			guard value.isObject, heap.isDefined(value) else {
				return false
			}
			guard heap.typeID(of: value) == .hash else {
				return typeConforms(heap.typeID(of: value), to: facade)
			}
			let held = heap.field(value.ref, HashLayout.descriptor)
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
		guard direct, objectHashKeyTypes[facade.raw] == nil, value.isObject, heap.isDefined(value) else {
			return false
		}
		let type = heap.typeID(of: value)
		var held = Value.absent
		if type == .array {
			held = heap.field(value.ref, ListLayout.descriptor)
		} else if type == .hash {
			held = heap.field(value.ref, HashLayout.descriptor)
		}
		guard held.isObject, base == type,
			heap.typeID(of: heap.field(held.ref, DescriptorLayout.constraint)) == asked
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

	/// The name of the class of the prelude whose methods a class made
	/// with a type of keys runs in place of the ones it inherits: each
	/// checks a key against the type, or has the type make it, and then
	/// does what the inherited method does. See
	/// ``parameterizedKeyedType(_:key:)``.
	public static let keyTypedMethodsTypeName = "RakuKit::KeyTyped"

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
		// The methods that check a key before they use it belong to the
		// class with a type of keys alone: the prelude keeps them in a
		// class of their own, and the class made here gets each one its
		// base has a method of the same name for. The base runs none of
		// them. A runtime without the prelude has no such class.
		//
		// Only a method the base has from the class at the bottom, the
		// one below which no class holds elements under keys, is
		// replaced: a class of the program that inherits from such a
		// class and writes the method itself keeps its own.
		if let template = findType(named: Runtime.keyTypedMethodsTypeName), template != base,
			let role = findType(named: Runtime.keyedRoleName)
		{
			for method in types.ownMethodNames(of: template) {
				let own = types.findMethod(method, in: template)
				let inherited = types.findMethod(method, in: base)
				guard own.kind == .code, own.owner == template, inherited.isPresent else {
					continue
				}
				var isOverridden = false
				for parent in types.parents(of: inherited.owner) where types.isSubtype(parent, of: role) {
					isOverridden = true
				}
				if !isOverridden {
					types.addMethod(own, named: method, to: made)
				}
			}
		}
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
			// `Array[T]` and `Hash[T]` are in the same table, and so is
			// `A[T]` of a class that is one of them.
			if base != TypeID.array && base != TypeID.hash && !types.isSubtype(base, of: .array) && !types.isSubtype(base, of: .hash) {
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

	// `Callable[Int].of`: the type the code is said to return, narrowed
	// as it was written; `Mu` for `Callable` itself. Code asked the same
	// answers with what it says it returns.
	static func callableOf(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let type = runtime.heap.typeID(of: invocant)
		if type != .null, let returned = runtime.callableArgument(of: type) {
			switch runtime.containerElementDefinedness[type.raw] ?? .any {
			case .any:
				return .object(runtime.types.typeObject(of: returned))
			case .defined:
				return runtime.definiteTypeValue(of: returned, wantsDefined: true)
			case .undefined:
				return runtime.definiteTypeValue(of: returned, wantsDefined: false)
			}
		}
		return runtime.returnType(of: invocant)
	}

	// See `Runtime.checkKeyRoutineName`.
	static func checkKey(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, Runtime.checkKeyRoutineName, &runtime)
		// Every read of an element comes through here, and nearly every
		// container is of a class made with no type: that case leaves
		// before anything is copied or allocated.
		guard let wanted = keyTypeInPlace(&runtime, arguments[0]), wanted != .mu else {
			return arguments[1]
		}
		return try checkTypedKey(&runtime, arguments, wanted)
	}

	// What `Runtime.keyType(of:)` answers, asked of the runtime where it
	// is: a method that only reads the runtime is handed a copy of the
	// whole structure, and the linearization as an array is allocated
	// for every question.
	@inline(__always)
	static func keyTypeInPlace(_ runtime: inout Runtime, _ value: Value) -> TypeID? {
		if runtime.containerElementTypes.isEmpty {
			// No type was ever written with an argument.
			return nil
		}
		let type = runtime.heap.typeID(of: runtime.heap.decont(value))
		guard type != .null, type != .array, type != .hash else {
			return nil
		}
		let order = runtime.types.linearization(of: type)
		var index = 0
		while index < order.count {
			let member = order.members[index]
			index += 1
			guard let key = runtime.containerElementTypes[member.raw], let base = runtime.types.parents(of: member).first else {
				continue
			}
			// `Array[T]` and `Hash[T]` are in the same table, and so is
			// `A[T]` of a class that is one of them.
			if base != TypeID.array && base != TypeID.hash && !runtime.types.isSubtype(base, of: .array)
				&& !runtime.types.isSubtype(base, of: .hash)
			{
				return key
			}
		}
		return nil
	}

	// The check of a key against the type the class of its container
	// was made with.
	@inline(never)
	static func checkTypedKey(_ runtime: inout Runtime, _ arguments: Arguments, _ wanted: TypeID) throws(Raise) -> Value {
		if runtime.coercionSource(of: wanted) != .null {
			// A type that coerces: the key is what the type makes of the
			// argument, which is what comes back. A failed coercion is
			// thrown here, where the key would have been used.
			let made: Value
			do {
				made = try runtime.coerced(arguments[1], through: wanted)
			} catch {
				// A conversion that fails softly would come back from
				// this call as a `Failure`; a key has no place for one.
				throw runtime.asThrown(error)
			}
			if !made.isAbsent {
				if runtime.isFailure(made) {
					throw runtime.raise(failure: made)
				}
				return made
			}
			throw runtime.plainBindingTypeFailure(expected: wanted, runtime.heap.decont(arguments[1]))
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
		let asked = runtime.heap.typeID(of: invocant)
		// A class derived from such a type (`class X is Array[Int]`) is
		// made the same way, by the first of them on its way to `Mu`,
		// and its object takes over what was made.
		var type = asked
		if asked != .null, runtime.containerElementTypes[asked.raw] == nil {
			for member in runtime.types.mro(of: asked) where runtime.containerElementTypes[member.raw] != nil {
				type = member
				break
			}
		}
		guard type != .null, let element = runtime.containerElementTypes[type.raw], let base = runtime.types.parents(of: type).first else {
			throw runtime.fail(.invalidOperand, "The constructor of a container with typed elements was called on something else")
		}
		if type != asked {
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			arguments.base[0] = .object(runtime.types.typeObject(of: type))
			let typed = runtime.heap.keep(try CoreParameterizedContainers.new(&runtime, arguments))
			return try runtime.makeInstance(of: asked, holding: typed)
		}
		if base != .array && base != .hash {
			// `A[Int]` of a class that is an array or a hash: what
			// `Array[Int]` makes of the arguments, taken over by an
			// object of the class with its argument, which is its own
			// type and what `.WHAT` answers with.
			let root: TypeID = runtime.types.isSubtype(base, of: .array) ? .array : .hash
			guard root == .array || runtime.types.isSubtype(base, of: .hash) else {
				throw runtime.fail(.invalidOperand, "The constructor of a container with typed elements was called on something else")
			}
			let facade = try runtime.parameterizedContainerType(
				root, element: element, definedness: runtime.containerElementDefinedness[type.raw] ?? .any)
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			arguments.base[0] = .object(runtime.types.typeObject(of: facade))
			let typed = runtime.heap.keep(try CoreParameterizedContainers.new(&runtime, arguments))
			return try runtime.makeInstance(of: type, holding: typed)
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
