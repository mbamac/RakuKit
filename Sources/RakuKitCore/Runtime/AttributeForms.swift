// Attributes whose declaration says more than a name and a type: one the
// constructor binds instead of assigning (`is built(:bind)`), a hash that
// keeps its keys as objects (`has %.h{Int}`), and an attribute named in a
// method written as a value, which may run on an object of another class.
//
// None of it is on the way of an attribute that says nothing of the kind:
// the constructor asks one byte of the declaration it already reads, the
// hash is made by the step of the plan an attribute with a type of its own
// has, and the method written as a value asks only where the compiler saw
// one.

extension Runtime {
	/// The name the native function that makes an attribute a hash with
	/// keys of a type is registered under. It is called by the body of a
	/// class or a role and is no routine a program calls. Three arguments:
	/// the key of the attribute, the type object of the keys, the type
	/// object of the values. Returns the key of the attribute.
	public static let attributeKeyTypeRoutineName = "attribute key type"

	/// The name the native function that chooses the object an attribute
	/// is read from in a method written as a value is registered under.
	/// Three arguments: the invocant of that method, the invocant of the
	/// method it is written in, and the type object of the class. Returns
	/// the first when it is an instance of the class, the second
	/// otherwise. No program can write the name.
	public static let attributeInvocantRoutineName = "invocant of an attribute"

	/// The name the native function that judges the target of an
	/// assignment to an attribute the constructor binds is registered
	/// under. One argument: what the attribute is. Returns it when it is a
	/// container; a value that was bound takes no assignment. No program
	/// can write the name.
	public static let boundAttributeTargetRoutineName = "target of a bound attribute"

	/// Installs the native functions of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreAttributeForms() {
		registerRoutine(Runtime.attributeKeyTypeRoutineName, CoreAttributeForms.setKeyType)
		registerRoutine(Runtime.attributeInvocantRoutineName, CoreAttributeForms.attributeInvocant)
		registerRoutine(Runtime.boundAttributeTargetRoutineName, CoreAttributeForms.boundTarget)
		if classSupport.attributeType != .null {
			addMethod("set_build", to: classSupport.attributeType, CoreAttributeForms.setBuild)
			addMethod("is_built", to: classSupport.attributeType, CoreAttributeForms.isBuilt)
		}
	}

	/// Tells whether the default value of an attribute is bound to it
	/// instead of being assigned (`is built(:bind)`).
	func bindsBuiltAttribute(_ index: Int, of owner: TypeID) -> Bool {
		guard let info = types.classInfo(owner), index >= 0, index < info.pointee.attributes.count else {
			return false
		}
		return info.pointee.attributes[index].declaration.build == .bound
			&& info.pointee.attributes[index].declaration.bindsArgument
	}

	/// Tells whether a class declares an attribute of a name that the
	/// constructor binds (`is built(:bind)`). Asked by the compiler where
	/// a method assigns to the attribute.
	public func bindsAttribute(named name: String, sigil: ParameterInfo.Sigil, in type: TypeID) -> Bool {
		guard let index = types.attributeIndex(named: name, sigil: sigil, in: type) else {
			return false
		}
		return bindsBuiltAttribute(index, of: type)
	}

	/// Makes an attribute that holds one value what the constructor was
	/// given for it, as it came: the container of the caller's variable,
	/// or a value that cannot be assigned to.
	///
	/// The value has to be of the type the attribute was declared with,
	/// and defined the way that type asks; a type that coerces takes only
	/// what is of its target already, since binding stores nothing new.
	///
	/// - Parameters:
	///   - object: The object being constructed, in rooted memory.
	///   - owner: The class that declares the attribute.
	///   - index: The index of the attribute among those of `owner`.
	///   - value: What is bound, in rooted memory.
	/// - Throws: ``Raise`` of class `X::TypeCheck::Binding` for a value
	///   the attribute cannot hold, and what a condition of the type
	///   throws.
	mutating func bindBuiltAttribute(of object: Value, declaredBy owner: TypeID, index: Int, to value: Value) throws(Raise) {
		guard let info = types.classInfo(owner), index >= 0, index < info.pointee.attributes.count else {
			throw fail(.invalidOperand, "A binding of an attribute needs an attribute of the class")
		}
		let descriptor = info.pointee.attributes[index].descriptor
		let content = heap.decont(value)
		if !descriptor.isNull {
			let flags = DescriptorFlags(rawValue: heap.aux(of: descriptor))
			let held = heap.field(descriptor, DescriptorLayout.constraint)
			if held.isObject, !flags.contains(.unconstrained) {
				// The class keeps the descriptor alive; the condition of a
				// subset is code of the program, and the object and the
				// value lie where the caller rooted them.
				let written = heap.typeID(of: held)
				let constraint = coercionTarget(of: written)
				var expected = types.name(of: constraint)
				// A type that coerces takes what its source takes and
				// keeps it as it came: nothing is stored, so nothing is
				// converted, and what the target asks is not asked.
				let coerces = written != constraint
				var fits = try belongs(content, to: coerces ? written : constraint)
				if coerces {
					if fits {
						try bindAttribute(of: object, declaredBy: owner, index: index, to: value)
						return
					}
				}
				if flags.contains(.definite) {
					fits = fits && heap.isDefined(content)
					expected += ":D"
				} else if flags.contains(.undefinite) {
					fits = fits && !heap.isDefined(content)
					expected += ":U"
				}
				guard fits else {
					let shown = describeAsWritten(content, expected: constraint)
					throw raiseTypeCheck(
						.typeCheckBinding, "Type check failed in binding; expected \(expected) but got \(shown)",
						expected: constraint, got: content)
				}
			}
		}
		try bindAttribute(of: object, declaredBy: owner, index: index, to: value)
	}

	/// Gives an attribute with the sigil `%` keys of a type: the hash of
	/// every new object keeps its keys as the objects they are, each of
	/// which has to be of that type.
	///
	/// The class keeps an empty hash of that kind as the model; the step
	/// of the plan that makes the object of an attribute declared with a
	/// type of its own makes a hash like it.
	///
	/// - Parameters:
	///   - keys: The type object of the keys.
	///   - values: The type object of the values; anything that is no
	///     object leaves them untyped.
	///   - index: The index of the attribute among those of the class.
	///   - type: The class.
	/// - Throws: ``Raise`` when there is no such attribute or it is no
	///   hash.
	public mutating func setAttributeKeyType(_ keys: Value, values: Value, forAttribute index: Int, of type: TypeID) throws(Raise) {
		guard let info = types.classInfo(type), index >= 0, index < info.pointee.attributes.count,
			info.pointee.attributes[index].declaration.sigil == .hash
		else {
			throw fail(.invalidOperand, "A type of keys needs an attribute of the class with the sigil '%'")
		}
		let name = info.pointee.attributes[index].declaration.variableName
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let model = heap.keep(makeObjectHash(keyType: heap.decont(keys), valueType: heap.decont(values), name: name))
		try setAttributeContainerType(model, forAttribute: index, of: type)
	}

	/// Tells whether what an attribute keeps as the type of its objects is
	/// the model of a hash with keys of a type instead.
	func isKeyedHashModel(_ model: Value) -> Bool {
		model.isObject && !heap.header(of: model.ref).isTypeObject && heap.isHash(model) && isObjectHash(model.ref)
	}
}

extension Runtime {
	// The code behind a default value `set_build` was given: the value
	// itself when it is code, which is called with the object being
	// constructed, and otherwise code that takes whatever it is called
	// with and returns the value. `value` lies in rooted memory; the
	// result is not rooted.
	@inline(never)
	mutating func buildThunk(giving value: Value) -> Value {
		let given = heap.decont(value)
		if heap.isInvocable(given) {
			return given
		}
		var builder = CodeBuilder(name: "", parameterCount: 2)
		CoreFallbacks.declareAnyArguments(&builder)
		let held = builder.captureFresh()
		let result = builder.newRegisters(1)
		builder.emitLoadCapture(result, held)
		builder.emit(.ret, result)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let code: ObjRef
		do {
			code = try builder.finish(&self)
		} catch {
			fatalError("RakuKit: the code that returns a default value cannot be assembled: \(error)")
		}
		heap.protect(.object(code))
		return makeClosure(of: code, capturing: [given])
	}
}

enum CoreAttributeForms {
	// `set_build(code)` on an attribute object: the code computes the
	// value an object gets for the attribute when the constructor is given
	// none, as the default written in the declaration would. It is called
	// with the object being constructed. Returns the attribute.
	//
	// A value that is no code is the default itself. On an object
	// `Attribute.new` made that no class has taken yet, what was given
	// waits in the object until `add_attribute` (`takeWaitingBuild`).
	static func setBuild(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "set_build", &runtime)
		let key = try CoreRoles.attributeField(&runtime, arguments, AttributeObjectLayout.key)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let thunk = runtime.heap.keep(runtime.buildThunk(giving: arguments[1]))
		guard key.isInt else {
			// It describes no attribute, so it has handed out no
			// container: the field for that one is free.
			runtime.heap.setField(arguments[0].ref, AttributeObjectLayout.probe, thunk)
			return arguments[0]
		}
		let place = try CoreClasses.keyArgument(&runtime, key, "set_build")
		try runtime.setAttributeDefault(thunk, forAttribute: place.index, of: place.owner)
		return arguments[0]
	}

	// Gives the attribute an object describes from now on the default
	// `set_build` or `Attribute.new(:build)` left in the object while it
	// described none. `attribute` lies in rooted memory.
	static func takeWaitingBuild(_ runtime: inout Runtime, _ attribute: ObjRef, forAttribute index: Int, of type: TypeID) throws(Raise) {
		let waiting = runtime.heap.field(attribute, AttributeObjectLayout.probe)
		guard !waiting.isAbsent, runtime.heap.isInvocable(waiting) else {
			return
		}
		try runtime.setAttributeDefault(waiting, forAttribute: index, of: type)
		runtime.heap.setField(attribute, AttributeObjectLayout.probe, .absent)
	}

	// `is_built` on an attribute object: whether the default constructor
	// gives the attribute the named argument of its name.
	static func isBuilt(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "is_built", &runtime)
		let key = try CoreRoles.attributeField(&runtime, arguments, AttributeObjectLayout.key)
		let place = try CoreClasses.keyArgument(&runtime, key, "is_built")
		guard let info = runtime.types.classInfo(place.owner), place.index >= 0, place.index < info.pointee.attributes.count else {
			return .bool(false)
		}
		return .bool(info.pointee.attributes[place.index].declaration.isBuilt)
	}

	// See `Runtime.attributeKeyTypeRoutineName`.
	static func setKeyType(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "attribute-key-type", &runtime)
		let key = try CoreClasses.keyArgument(&runtime, arguments[0], "attribute-key-type")
		try runtime.setAttributeKeyType(arguments[1], values: arguments[2], forAttribute: key.index, of: key.owner)
		return arguments[0]
	}

	// See `Runtime.boundAttributeTargetRoutineName`. An attribute that was
	// bound to a value is that value and nothing that could take another.
	static func boundTarget(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "bound-attribute-target", &runtime)
		guard arguments[0].isContainer else {
			throw runtime.raise(.adHoc, "Cannot assign to an immutable value")
		}
		return arguments[0]
	}

	// See `Runtime.attributeInvocantRoutineName`. Whoever calls a method
	// written as a value passes what it likes as the invocant: an object
	// that is no instance of the class has no such attribute, and the
	// attribute meant is that of the object the method was written for.
	static func attributeInvocant(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "attribute-invocant", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[2], "attribute-invocant")
		let own = runtime.heap.decont(arguments[0])
		if own.isObject, !runtime.heap.header(of: own.ref).isTypeObject,
			runtime.types.isSubtype(runtime.heap.typeID(of: own), of: type)
		{
			return own
		}
		return runtime.heap.decont(arguments[1])
	}
}
