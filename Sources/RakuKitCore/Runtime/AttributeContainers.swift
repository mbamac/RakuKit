// Attributes declared with a type of their own: `has @.a is Buf`,
// `has %.h is BagHash`.
//
// Such an attribute is no `Array` and no `Hash` but an object of the named
// type, a new one in every object of the class. The class keeps the type
// object with the attribute; the plan of construction has a step for it
// (`ConstructionStep.Kind.makeContainer`) in front of every other step of
// the class, which makes the object and binds the attribute to it. A named
// argument of the default constructor is what the object is made of
// instead of being assigned to the attribute.
//
// The type object is put there by the body of the class, or of the role
// that declares the attribute, when it runs: in a role the type can be a
// parameter of the role, known only then.

extension Runtime {
	/// The name the native function that gives an attribute its type is
	/// registered under. It is called by the body of a class or a role and
	/// is no routine a program calls. Two arguments: the key of the
	/// attribute and the type object. Returns the type object.
	public static let attributeContainerRoutineName = "attribute container type"

	/// Installs the native function of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreAttributeContainers() {
		registerRoutine(Runtime.attributeContainerRoutineName, CoreAttributeContainers.setType)
	}

	/// Gives an attribute with the sigil `@` or `%` the type its objects
	/// are of.
	///
	/// - Parameters:
	///   - wanted: The type object of a type whose method `new` makes an
	///     object without arguments, and of one argument when the
	///     constructor of the class is given a value for the attribute.
	///   - index: The index of the attribute among those of the class.
	///   - type: The class.
	/// - Throws: ``Raise`` when there is no such attribute, it holds one
	///   value, or `wanted` is no type object.
	public mutating func setAttributeContainerType(_ wanted: Value, forAttribute index: Int, of type: TypeID) throws(Raise) {
		let object = heap.decont(wanted)
		// An array with a fixed shape in the place of the type is a model:
		// the attribute of every object is an empty array like it
		// (`has @.a[2;3]`).
		guard let info = types.classInfo(type), index >= 0, index < info.pointee.attributes.count, object.isObject,
			heap.header(of: object.ref).isTypeObject || heap.isShaped(object) || isShapeModel(object)
		else {
			throw fail(.invalidOperand, "A type for an attribute needs an attribute of the class and a type object")
		}
		let sigil = info.pointee.attributes[index].declaration.sigil
		guard sigil == .array || sigil == .hash else {
			throw fail(.invalidOperand, "Only an attribute with the sigil '@' or '%' is an object of a type of its own")
		}
		info.pointee.attributes[index].containerType = object.ref
		types.classesChanged()
	}

	/// The type object an attribute was given with
	/// ``setAttributeContainerType(_:forAttribute:of:)``; absent for an
	/// attribute that is an `Array`, a `Hash` or a container.
	public func attributeContainerType(ofAttribute index: Int, of type: TypeID) -> Value {
		guard let info = types.classInfo(type), index >= 0, index < info.pointee.attributes.count else {
			return .absent
		}
		let held = info.pointee.attributes[index].containerType
		return held.isNull ? .absent : .object(held)
	}

	// Makes the object an attribute with a type of its own stands for, and
	// binds the attribute to it. A type that says what an assignment to
	// its objects means (`STORE`) is made empty and then assigned
	// `initial`, as it is; any other is asked for an object of `initial`.
	// Without `initial` (absent) the object is what `new` alone makes.
	//
	// `object` and `initial` lie in rooted memory; the type object is kept
	// alive by the class.
	@inline(never)
	mutating func makeAttributeContainer(
		of object: Value, declaredBy owner: TypeID, index: Int, type wanted: Value, from initial: Value
	) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if wanted.isObject, heap.isShaped(wanted) || isShapeModel(wanted) {
			// No type but a model of arrays with a shape: the attribute
			// is an empty array made from it, with the sizes read now,
			// which takes the value by an assignment.
			var array = Value.absent
			if isShapeModel(wanted) {
				array = heap.keep(try makeArray(fromShapeModel: wanted.ref))
			} else {
				array = heap.keep(emptyShapedArray(like: wanted.ref))
			}
			if !initial.isAbsent {
				try assign(initial, to: array)
			}
			try bindAttribute(of: object, declaredBy: owner, index: index, to: array)
			return
		}
		let new = symbols.intern("new")
		var made = Value.absent
		if initial.isAbsent {
			made = heap.keep(try callMethod(new, on: wanted))
		} else {
			let store = symbols.intern("STORE")
			if findMethod(store, on: wanted).kind == .code {
				made = heap.keep(try callMethod(new, on: wanted))
				_ = try callMethod(store, on: made, [initial])
			} else {
				made = heap.keep(try callMethod(new, on: wanted, [initial]))
			}
		}
		try bindAttribute(of: object, declaredBy: owner, index: index, to: heap.decont(made))
	}
}

enum CoreAttributeContainers {
	// See `Runtime.attributeContainerRoutineName`.
	static func setType(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "attribute-container-type", &runtime)
		let key = try CoreClasses.keyArgument(&runtime, arguments[0], "attribute-container-type")
		try runtime.setAttributeContainerType(arguments[1], forAttribute: key.index, of: key.owner)
		return arguments[1]
	}
}
