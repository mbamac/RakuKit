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
		guard let element = containerElementTypes[facade.raw], value.isObject, heap.isDefined(value) else {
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

enum CoreParameterizedContainers {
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
			let typed = runtime.heap.keep(runtime.makeArray(descriptor: descriptor))
			try runtime.arrayStore(typed.ref, from: plain)
			return typed
		}
		let typed = runtime.heap.keep(runtime.makeHash(descriptor: descriptor))
		try runtime.hashAssign(typed.ref, from: plain)
		return typed
	}
}
