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
			heap.header(of: object.ref).isTypeObject || heap.isShaped(object) || isShapeModel(object) || isKeyedHashModel(object)
		else {
			throw fail(.invalidOperand, "A type for an attribute needs an attribute of the class and a type object")
		}
		let sigil = info.pointee.attributes[index].declaration.sigil
		if sigil == .scalar || sigil == .code {
			// `has $.x does R`: the type is `Scalar` with the roles on
			// it, and stands for the containers of the attribute.
			try setContainerRoles(heap.typeID(of: object), forAttribute: index, of: type)
			return
		}
		guard sigil == .array || sigil == .hash else {
			throw fail(.invalidOperand, "Only an attribute with the sigil '@' or '%' is an object of a type of its own")
		}
		info.pointee.attributes[index].containerType = object.ref
		types.classesChanged()
		noteLateMember(.attribute, number: UInt32(index), in: type)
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
		of object: Value, declaredBy owner: TypeID, index: Int, type wanted: Value, from initial: Value,
		isFirstAssignment: Bool = true
	) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if isContainerCell(wanted) {
			// No type but a container with roles on it, the model of the
			// containers of the attribute (`ContainerMixins.swift`): the
			// attribute is a container like it, which takes the value by
			// an assignment.
			let cell = heap.keep(makeScalar(like: wanted.ref, declaredBy: owner, index: index))
			if containerHoldsItself(wanted.ref) {
				// Declared with the roles: the attributes they brought
				// are those of this container alone, and start with
				// their default values.
				try applyRoleDefaults(to: .object(cell.ref))
			}
			if !initial.isAbsent {
				try assign(initial, to: cell)
			}
			try bindAttribute(of: object, declaredBy: owner, index: index, to: cell)
			return
		}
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
		if isKeyedHashModel(wanted) {
			// No type either but the model of a hash with keys of a type
			// (`has %.h{Int}`): the attribute is an empty hash like it,
			// which takes the value by an assignment. Without a value it
			// is marked as one nobody assigned to, so that the default
			// value of the attribute still applies.
			let hash = heap.keep(makeHash(like: wanted))
			if initial.isAbsent {
				heap.setAux(of: hash.ref, to: heap.aux(of: hash.ref) | AttributeMark.unassigned)
			} else {
				try assign(initial, to: hash)
			}
			try bindAttribute(of: object, declaredBy: owner, index: index, to: hash)
			return
		}
		// An array or a hash with roles on it, the model a trait left
		// (`ContainerMixins.swift`): the attribute is an object of its
		// type, and what the attributes of the roles hold is shared with
		// the model.
		var ownType = wanted
		var model = Value.absent
		if isMixedContainerModel(wanted) {
			model = wanted
			ownType = .object(types.typeObject(of: heap.typeID(of: model)))
		}
		let made = heap.keep(heap.decont(try makeObject(ofOwnType: ownType, from: initial, isFirstAssignment: isFirstAssignment)))
		if !model.isAbsent {
			if initial.isAbsent, heap.isList(made) || heap.isHash(made) {
				heap.setAux(of: made.ref, to: heap.aux(of: made.ref) | AttributeMark.unassigned)
			}
			try shareRoleSlots(of: model, with: made)
		} else if made.isObject, let info = types.classInfo(heap.typeID(of: made)), info.pointee.mixinBase != .null {
			// An array or a hash with roles on it (`has @.a does R`). The
			// constructor of the array knows nothing of the attributes
			// the roles brought: they are given their default values
			// here. Made without a value, it is marked as one nobody
			// assigned to, so that the default value of the attribute
			// itself still applies.
			if initial.isAbsent, heap.isList(made) || heap.isHash(made) {
				heap.setAux(of: made.ref, to: heap.aux(of: made.ref) | AttributeMark.unassigned)
			}
			try applyRoleDefaults(to: made)
		}
		try bindAttribute(of: object, declaredBy: owner, index: index, to: made)
	}

	// Gives the attributes that roles brought to a fresh object of a
	// mixin their default values: the steps of the plan that belong to
	// the classes made for the roles, one for each `does`, and to no
	// class the object was before. `made` lies in rooted memory.
	@inline(never)
	mutating func applyRoleDefaults(to made: Value) throws(Raise) {
		let count = constructionStepCount(of: heap.typeID(of: made))
		var number = 0
		while number < count {
			// The plan is read anew at every step: the code of a default
			// may have changed a class on the way.
			guard let step = constructionStep(of: made, .int(Int64(number))) else {
				return
			}
			number += 1
			guard step.kind == .applyDefault, !step.callee.isNull, let owner = types.classInfo(step.type),
				owner.pointee.mixinBase != .null
			else {
				continue
			}
			if try isAttributeSet(of: made, declaredBy: step.type, index: step.attribute) {
				continue
			}
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let value = heap.keep(try call(.object(step.callee), [made]))
			let target = try attribute(of: made, declaredBy: step.type, index: step.attribute)
			try assign(value, to: target)
		}
	}

	// The object a variable or an attribute declared with a type of its
	// own stands for. A type that says what an assignment to its objects
	// means (`STORE`) is made empty and then assigned `initial`, as it
	// is; a `List`, or a class derived from one that is not an array, is
	// made of the elements of `initial`, which is what an assignment to
	// it would store; any other is asked for an object of `initial`.
	// Without `initial` (absent) the object is what `new` alone makes.
	//
	// Both arguments lie in rooted memory; the result is not rooted.
	//
	// `isFirstAssignment` is false where the value takes the place of one
	// the attribute had (a clone given a new value): `STORE` is then
	// called as any later assignment calls it.
	@inline(never)
	mutating func makeObject(ofOwnType wanted: Value, from initial: Value, isFirstAssignment: Bool = true) throws(Raise) -> Value {
		let new = symbols.intern("new")
		if initial.isAbsent {
			return try callMethod(new, on: wanted)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let store = symbols.intern("STORE")
		if findMethod(store, on: wanted).kind == .code {
			let made = heap.keep(try callMethod(new, on: wanted))
			// The first assignment says that it is the first.
			if isFirstAssignment {
				_ = try callMethod(store, on: made, [initial], named: [(name: "INITIALIZE", value: .bool(true))])
			} else {
				_ = try callMethod(store, on: made, [initial])
			}
			return made
		}
		let type = heap.typeID(of: heap.decont(wanted))
		let isPlainList = type == .list
			|| (types.isClass(type) && containerElementTypes[type.raw] == nil && types.isSubtype(type, of: .list)
				&& !types.isSubtype(type, of: .array))
		guard isPlainList else {
			return try callMethod(new, on: wanted, [initial])
		}
		let given = heap.decont(initial)
		var elements = Value.absent
		if isSeq(given) || isRange(given) || (isLazyList(given) && !initial.isContainer) {
			elements = heap.keep(try reify(given))
		} else if heap.isList(given) && !initial.isContainer {
			elements = given
		}
		guard elements.isObject else {
			return try callMethod(new, on: wanted, [initial])
		}
		var spread: [Value] = []
		var index = 0
		while index < heap.listCount(elements.ref) {
			let slot = heap.listSlot(elements.ref, Int64(index))
			spread.append(slot.isAbsent ? .object(core.anyObject) : slot)
			index += 1
		}
		// The elements stay in the list, which is rooted, for the call.
		return try callMethod(new, on: wanted, spread)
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
