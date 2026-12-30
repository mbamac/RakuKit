// Attributes declared with a condition or a default of their own:
// `has $.x where * > 0`, `has $.x is default(42)`.
//
// Both are said by the descriptor the containers of the attribute are made
// with: the condition is its constraint, a subset of the declared type the
// compiler makes, and the default is the value a container starts with and
// returns to when `Nil` is assigned. The class keeps two descriptors for an
// attribute that holds one value (`AttributeRecord.descriptor`,
// `freshDescriptor`); both are replaced here, by the body of the class or
// of the role that declares the attribute, when it runs. No object of the
// class exists then, so no container made with the old ones does either.

extension Runtime {
	/// The name the native function that gives an attribute its condition
	/// and its default is registered under. It is called by the body of a
	/// class or a role and is no routine a program calls. Two or three
	/// arguments: the key of the attribute; the type object of the new
	/// constraint, or `Nil` to keep the declared one; the default value,
	/// left out to keep the declared one. Returns the key.
	public static let attributeTraitsRoutineName = "attribute traits"

	/// Installs the native function of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreAttributeTraits() {
		registerRoutine(Runtime.attributeTraitsRoutineName, CoreAttributeTraits.setTraits)
	}

	/// Gives an attribute that holds one value a constraint, a default, or
	/// both, in the place of those it was declared with.
	///
	/// - Parameters:
	///   - constraint: The type a value has to have from now on; `nil`
	///     keeps the one the attribute has.
	///   - defaultValue: The value the attribute has in an object built
	///     without one, and after `Nil` is assigned to it; absent keeps
	///     the one the attribute has. It does not have to be rooted, and
	///     is not checked against the constraint.
	///   - index: The index of the attribute among those of the class.
	///   - type: The class.
	/// - Throws: ``Raise`` when there is no such attribute, or it is of a
	///   native type, or an array or a hash with a type of its own. For
	///   an array and a hash the two speak of the elements.
	public mutating func refineAttribute(
		constraint: TypeID?, defaultValue: Value, forAttribute index: Int, of type: TypeID
	) throws(Raise) {
		guard let info = types.classInfo(type), index >= 0, index < info.pointee.attributes.count else {
			throw fail(.invalidOperand, "A trait of an attribute needs an attribute of the class")
		}
		let declaration = info.pointee.attributes[index].declaration
		var old = info.pointee.attributes[index].descriptor
		let holdsOneValue = declaration.sigil == .scalar || declaration.sigil == .code
		// A hash with keys of a type (`has %.h{Str}`) is made like the
		// model the class keeps, and the descriptor of its values is the
		// one the model has: that one is refined, in the model.
		let model = info.pointee.attributes[index].containerType
		let keyedModel = declaration.sigil == .hash && !model.isNull && isKeyedHashModel(.object(model)) ? model : ObjRef.null
		if !keyedModel.isNull {
			old = hashElementDescriptor(keyedModel)
		}
		// An array or a hash has one descriptor, that of its elements; one
		// with a type of its own or a shape is made by other means and
		// has none to refine.
		guard declaration.native == .none, !old.isNull, holdsOneValue || model.isNull || !keyedModel.isNull else {
			throw fail(.unsupported, "'where' and 'is default' on the attribute \(declaration.variableName) not yet implemented")
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var given = defaultValue
		if !given.isAbsent {
			heap.protect(given)
			// A default of a type that coerces is what the coercion makes
			// of it (`has Int() $.x is default("4")`), as a value assigned
			// would be. One the type does not take stays as written.
			let wanted = constraint ?? heap.typeID(of: heap.field(old, DescriptorLayout.constraint))
			if coercionSource(of: wanted) != .null {
				let made = try coerced(heap.decont(given), through: wanted)
				if !made.isAbsent {
					given = heap.keep(made)
				}
			}
		}
		var settled = old
		if let constraint {
			settled = makeDescriptor(like: settled, constraint: constraint)
			heap.protect(.object(settled))
		}
		if !given.isAbsent {
			settled = makeDescriptor(like: settled, defaultValue: heap.decont(given))
			heap.protect(.object(settled))
		}
		let fresh = holdsOneValue ? makeUninitializedDescriptor(settlingTo: settled) : ObjRef.null
		// The record is looked up again: making the descriptors may have
		// run a collection, though not anything that declares attributes.
		guard let current = types.classInfo(type) else {
			return
		}
		if !keyedModel.isNull {
			// The class keeps the model alive, and every hash made like
			// it from now on has this descriptor for its values.
			heap.setField(keyedModel, HashLayout.descriptor, .object(settled))
			types.classesChanged()
			return
		}
		current.pointee.attributes[index].descriptor = settled
		current.pointee.attributes[index].freshDescriptor = fresh
		types.classesChanged()
	}

	// The descriptor a container of an attribute starts with, which tells
	// that nothing has been stored yet: the constraint, the default and
	// the name of `settled`, the descriptor the container changes to. The
	// argument is kept alive by the caller; the result is not rooted.
	mutating func makeUninitializedDescriptor(settlingTo settled: ObjRef) -> ObjRef {
		var flags = DescriptorFlags(rawValue: heap.aux(of: settled))
		flags.remove(.unconstrained)
		flags.insert(.uninitialized)
		let fresh = heap.allocate(
			type: .containerDescriptor,
			fieldCount: DescriptorLayout.uninitializedFieldCount,
			aux: flags.rawValue
		)
		heap.setField(fresh, DescriptorLayout.constraint, heap.field(settled, DescriptorLayout.constraint))
		heap.setField(fresh, DescriptorLayout.defaultValue, heap.field(settled, DescriptorLayout.defaultValue))
		heap.setField(fresh, DescriptorLayout.name, heap.field(settled, DescriptorLayout.name))
		heap.setField(fresh, DescriptorLayout.settled, .object(settled))
		return fresh
	}
}

enum CoreAttributeTraits {
	// See `Runtime.attributeTraitsRoutineName`.
	static func setTraits(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 || arguments.count == 3 else {
			throw runtime.fail(.wrongArgumentCount, "attribute-traits takes the key, the constraint and, when there is one, the default")
		}
		let key = try CoreClasses.keyArgument(&runtime, arguments[0], "attribute-traits")
		let wanted = runtime.heap.decont(arguments[1])
		var constraint: TypeID?
		if wanted != runtime.nilValue {
			guard wanted.isObject, runtime.heap.header(of: wanted.ref).isTypeObject else {
				throw runtime.fail(.invalidOperand, "attribute-traits needs a type object as the constraint")
			}
			constraint = runtime.heap.typeID(of: wanted)
		}
		let defaultValue = arguments.count == 3 ? arguments[2] : Value.absent
		try runtime.refineAttribute(constraint: constraint, defaultValue: defaultValue, forAttribute: key.index, of: key.owner)
		return arguments[0]
	}
}
