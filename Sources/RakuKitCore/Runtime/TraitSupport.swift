// What compiled code calls for the traits a program gives its
// declarations: the routine `trait_mod:<is>` of the program is called by
// the code of the declaration itself, as any routine is; what is here
// tells beforehand whether one of its candidates takes the call, makes the
// object that stands for an attribute, picks the accessor an attribute
// gets once its traits have run, and marks a routine with a trait of the
// language that only has to be found again.

extension Runtime {
	/// The name of the routine that tells whether a trait of the program
	/// has a candidate: six arguments, the routine `trait_mod:<is>` in
	/// sight, the object being declared, the word of the trait, the value
	/// of its argument, and two texts for the report: what is being
	/// declared and the traits the language has for it. It throws
	/// `X::Comp::Trait::Unknown` when no candidate takes the call, and
	/// returns the routine otherwise. No program can write the name.
	public static let traitCheckRoutineName = "trait check"

	/// The name of the routine that makes the object that stands for an
	/// attribute of a class being built: three arguments, the type object
	/// of the class, the index of the attribute among those the class
	/// declares, and whether the attribute is declared `is rw`. No
	/// program can write the name.
	public static let attributeObjectRoutineName = "attribute object"

	/// The name of the routine that picks the accessor of an attribute
	/// once its traits have run: three arguments, the object of the
	/// attribute, the accessor that gives the value and the one that
	/// gives the container. No program can write the name.
	public static let accessorChoiceRoutineName = "accessor choice"

	/// The name of the routine that marks a routine with a trait of the
	/// language: three arguments, the routine, the word of the trait and
	/// the name of the method that tells of it; a fourth is the value the
	/// method returns in place of `True`. No program can write the name.
	public static let routineTraitRoutineName = "routine trait"

	/// The name of the routine that makes the object a trait of the
	/// program on a variable is given: three arguments, the name of the
	/// variable with its sigil, the word it is declared with (`my`, `our`,
	/// `state`), and the variable itself as it is: its container, its
	/// array or its hash. No program can write the name.
	public static let traitVariableRoutineName = "trait variable"

	/// The name of the type of those objects.
	public static let variableTypeName = "Variable"

	/// Tells whether a type is that of the objects that stand for
	/// variables, or one made of it by mixing a role in.
	func isVariableObjectType(_ type: TypeID) -> Bool {
		guard let base = findType(named: Runtime.variableTypeName) else {
			return false
		}
		return types.isSubtype(type, of: base)
	}

	// The method a marked routine answers a question about its trait
	// with.
	static let routineTraitAnswerName = "routine trait answer"

	/// Marks a routine with a trait of the language that has no effect of
	/// its own: the routine becomes one of a class named after its own
	/// and the trait (`Sub+{is-hidden-from-USAGE}`), which has one more
	/// method that returns `True`. The routine is called as before.
	///
	/// - Parameters:
	///   - routine: A closure; a container is replaced by its content.
	///     Anything else is left as it is.
	///   - trait: The word of the trait.
	///   - method: The name of the method that tells of the trait.
	/// - Throws: ``Raise`` when the class cannot be made.
	public mutating func markRoutine(_ routine: Value, trait: String, method: String) throws(Raise) {
		let subject = heap.decont(routine)
		guard subject.isObject else {
			return
		}
		let header = heap.header(of: subject.ref)
		guard !header.isTypeObject, header.payloadKind == .closure else {
			return
		}
		let base = header.typeID
		let name = "\(types.name(of: base))+{is-\(trait)}"
		var marked = findType(named: name)
		if marked == nil {
			guard let answer = findRoutine(Runtime.routineTraitAnswerName), let made = try? defineType(name: name, parents: [base]) else {
				throw fail(.invalidOperand, "The trait '\(trait)' cannot be given to a routine of type \(types.name(of: base))")
			}
			makeClass(of: made)
			types.classInfo(made)?.pointee.mixinBase = base
			types.addMethod(.nativeFunction(answer), named: symbols.intern(method), to: made)
			marked = made
		}
		if let marked {
			// The routine is rooted by the caller; nothing is allocated
			// from here on.
			heap.headerPointer(Int(subject.ref.index)).pointee.typeID = marked
		}
	}

	// The method a routine marked with a value answers with.
	static let routineTraitValueAnswerName = "routine trait value answer"

	/// What a routine declared `is DEPRECATED` without an argument tells
	/// to use instead.
	public static let deprecationWithoutAdvice = "something else"

	// The name of the variable of the global package that keeps the value
	// a marked routine answers with, by the type made for that routine.
	// No program can write the name.
	static func routineTraitValueName(of type: TypeID) -> String {
		"$routine trait value \(type.raw)"
	}

	/// Marks a routine with a trait of the language that carries a value
	/// (`is DEPRECATED("that")`): the routine becomes one of a class named
	/// after its own and the trait, with one more method that returns the
	/// value. The class is made for this one routine, since the value is
	/// kept with the class; another routine marked with the same trait is
	/// of another class of the same name. The routine is called as
	/// before.
	///
	/// - Parameters:
	///   - routine: A closure; a container is replaced by its content.
	///     Anything else is left as it is. In rooted memory.
	///   - trait: The word of the trait.
	///   - method: The name of the method that returns the value.
	///   - value: The value, without a container; in rooted memory.
	/// - Throws: ``Raise`` when the class cannot be made.
	public mutating func markRoutine(_ routine: Value, trait: String, method: String, value: Value) throws(Raise) {
		let subject = heap.decont(routine)
		guard subject.isObject else {
			return
		}
		let header = heap.header(of: subject.ref)
		guard !header.isTypeObject, header.payloadKind == .closure else {
			return
		}
		let base = header.typeID
		let name = "\(types.name(of: base))+{is-\(trait)}"
		guard let answer = findRoutine(Runtime.routineTraitValueAnswerName), let made = try? defineType(name: name, parents: [base]) else {
			throw fail(.invalidOperand, "The trait '\(trait)' cannot be given to a routine of type \(types.name(of: base))")
		}
		makeClass(of: made)
		types.classInfo(made)?.pointee.mixinBase = base
		types.addMethod(.nativeFunction(answer), named: symbols.intern(method), to: made)
		// The variable is rooted from the moment it exists; the routine
		// and the value are rooted by the caller.
		let holder = globalVariable(Runtime.routineTraitValueName(of: made))
		try assign(heap.decont(value), to: holder)
		heap.headerPointer(Int(subject.ref.index)).pointee.typeID = made
	}

	// The value a routine marked that way answers with: kept under the
	// type made for the routine, which is the type of the routine or, when
	// more was mixed in afterwards, one of the types that one was made of.
	// `Nil` for anything that was not marked.
	mutating func routineTraitValue(of invocant: Value) -> Value {
		var type = heap.typeID(of: heap.decont(invocant))
		while type != .null {
			if let slot = globals[symbols.intern(Runtime.routineTraitValueName(of: type))] {
				return heap.decont(heap.permanentRoot(slot))
			}
			guard let info = types.classInfo(type), info.pointee.mixinBase != type else {
				break
			}
			type = info.pointee.mixinBase
		}
		return nilValue
	}

	// Installs the routines and the methods of this file. Called once,
	// at the very end of the installation of the core: what is registered
	// here gets the last numbers.
	mutating func installTraitSupport() {
		registerRoutine(Runtime.traitCheckRoutineName, CoreTraitSupport.traitCheck)
		registerRoutine(Runtime.attributeObjectRoutineName, CoreTraitSupport.attributeObject)
		registerRoutine(Runtime.accessorChoiceRoutineName, CoreTraitSupport.accessorChoice)
		registerRoutine(Runtime.routineTraitRoutineName, CoreTraitSupport.routineTrait)
		registerRoutine(Runtime.routineTraitAnswerName, CoreTraitSupport.routineTraitAnswer)
		let attributeType = classSupport.attributeType
		addMethod("rw", to: attributeType, CoreTraitSupport.attributeReadWrite)
		addMethod("readonly", to: attributeType, CoreTraitSupport.attributeReadonly)
		addMethod("set_rw", to: attributeType, CoreTraitSupport.attributeSetReadWrite)
		addMethod("set_readonly", to: attributeType, CoreTraitSupport.attributeSetReadonly)
		addMethod("apply_handles", to: attributeType, CoreTraitSupport.attributeApplyHandles)
		registerRoutine(Runtime.traitVariableRoutineName, CoreTraitSupport.variableObject)
		// Registered here for its number alone: behind everything that
		// was registered before it existed.
		registerRoutine(Runtime.callableCheckRoutineName, CoreCoercions.callableCheck)
		registerRoutine(Runtime.routineTraitValueAnswerName, CoreTraitSupport.routineTraitValueAnswer)
		if findType(named: Runtime.variableTypeName) == nil, let variableType = try? defineType(name: Runtime.variableTypeName, parents: [.any]) {
			addMethod("name", to: variableType, CoreTraitSupport.variableName)
			addMethod("scope", to: variableType, CoreTraitSupport.variableScope)
			addMethod("var", to: variableType, CoreTraitSupport.variableContainer)
			addMethod("block", to: variableType, CoreTraitSupport.variableBlock)
		}
	}
}

/// The fields of the object that stands for a variable.
enum VariableObjectLayout {
	/// The name with its sigil, a string.
	static let name = 0
	/// The word the variable is declared with, a string.
	static let scope = 1
	/// The variable itself: its container, its array or its hash.
	static let container = 2
	static let fieldCount = 3
}

enum CoreTraitSupport {
	static func traitCheck(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(6, arguments, Runtime.traitCheckRoutineName, &runtime)
		// The texts are copied out of the heap before anything is asked.
		let word = try runtime.stringify(arguments[2])
		let declaring = try runtime.stringify(arguments[4])
		let expecting = try runtime.stringify(arguments[5])
		let routine = runtime.heap.decont(arguments[0])
		var accepted = false
		if runtime.heap.isDispatcher(routine) || runtime.heap.isInvocable(routine) {
			let object = runtime.heap.decont(arguments[1])
			let value = runtime.heap.decont(arguments[3])
			let candidates = try runtime.acceptingCandidates(of: routine, [object], named: [(name: word, value: value)])
			accepted = !candidates.isEmpty
		}
		guard accepted else {
			throw runtime.raise(
				ExceptionName("X::Comp::Trait::Unknown"),
				"Can't use unknown trait 'is' -> '\(word)' in \(declaring) declaration.",
				fields: [
					FaultField("type", .string("is")),
					FaultField("subtype", .string(word)),
					FaultField("declaring", .string(declaring)),
					FaultField("highexpect", .string(expecting)),
				]
			)
		}
		return arguments[0]
	}

	static func attributeObject(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, Runtime.attributeObjectRoutineName, &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], Runtime.attributeObjectRoutineName)
		guard arguments[1].isInt, Int(arguments[1].intValue) >= 0, Int(arguments[1].intValue) < runtime.types.attributes(of: type).count else {
			throw runtime.fail(.invalidOperand, "\(Runtime.attributeObjectRoutineName) needs the index of an attribute")
		}
		let object = runtime.makeAttributeObject(declaredBy: type, index: Int(arguments[1].intValue))
		// Nothing is allocated between the making and the store.
		runtime.heap.setField(object.ref, AttributeObjectLayout.readWrite, .bool(arguments[2] == .bool(true)))
		return object
	}

	static func accessorChoice(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, Runtime.accessorChoiceRoutineName, &runtime)
		let flag = try CoreRoles.attributeField(&runtime, arguments, AttributeObjectLayout.readWrite)
		return flag == .bool(true) ? arguments[2] : arguments[1]
	}

	static func routineTrait(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		// A fourth argument is the value the trait carries, which the
		// method returns instead of `True`.
		if arguments.count != 4 {
			try CoreOperators.expect(3, arguments, Runtime.routineTraitRoutineName, &runtime)
		}
		let trait = try runtime.stringify(arguments[1])
		let method = try runtime.stringify(arguments[2])
		if arguments.count == 4 {
			try runtime.markRoutine(arguments[0], trait: trait, method: method, value: arguments[3])
		} else {
			try runtime.markRoutine(arguments[0], trait: trait, method: method)
		}
		return arguments[0]
	}

	static func routineTraitValueAnswer(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.routineTraitValueAnswerName, &runtime)
		return runtime.routineTraitValue(of: arguments[0])
	}

	static func routineTraitAnswer(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.bool(true)
	}

	// MARK: Methods of an attribute

	static func attributeReadWrite(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let flag = try CoreRoles.attributeField(&runtime, arguments, AttributeObjectLayout.readWrite)
		return .bool(flag == .bool(true))
	}

	static func attributeReadonly(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let flag = try CoreRoles.attributeField(&runtime, arguments, AttributeObjectLayout.readWrite)
		return .bool(flag != .bool(true))
	}

	// `set_rw` and `set_readonly` change what the object says. The
	// accessor follows when the object is the one the traits of the
	// declaration were given: it is picked after they have run.
	static func attributeSetReadWrite(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		_ = try CoreRoles.attributeField(&runtime, arguments, AttributeObjectLayout.readWrite)
		runtime.heap.setField(arguments[0].ref, AttributeObjectLayout.readWrite, .bool(true))
		return runtime.nilValue
	}

	static func attributeSetReadonly(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		_ = try CoreRoles.attributeField(&runtime, arguments, AttributeObjectLayout.readWrite)
		runtime.heap.setField(arguments[0].ref, AttributeObjectLayout.readWrite, .bool(false))
		return runtime.nilValue
	}

	// `apply_handles`: called with the class once the accessor of the
	// attribute is there. A role mixed into the attribute by a trait
	// replaces it; by itself it does nothing.
	static func attributeApplyHandles(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.nilValue
	}

	// MARK: The object of a variable

	static func variableObject(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, Runtime.traitVariableRoutineName, &runtime)
		guard let type = runtime.findType(named: Runtime.variableTypeName) else {
			throw runtime.fail(.invalidOperand, "\(Runtime.traitVariableRoutineName) has no type to make an object of")
		}
		// The arguments lie in registers of the caller, which keep them
		// alive over the allocation.
		let object = runtime.heap.allocate(type: type, fieldCount: VariableObjectLayout.fieldCount)
		runtime.heap.setField(object, VariableObjectLayout.name, runtime.heap.decont(arguments[0]))
		runtime.heap.setField(object, VariableObjectLayout.scope, runtime.heap.decont(arguments[1]))
		runtime.heap.setField(object, VariableObjectLayout.container, arguments[2])
		return .object(object)
	}

	static func variableField(_ runtime: inout Runtime, _ arguments: Arguments, _ field: Int) throws(Raise) -> Value {
		let invocant = arguments.count > 0 ? runtime.heap.decont(arguments[0]) : runtime.nilValue
		guard invocant.isObject else {
			throw runtime.raise(.adHoc, "Cannot look up attributes in a Variable type object")
		}
		let header = runtime.heap.header(of: invocant.ref)
		guard !header.isTypeObject, header.payloadKind == .null, Int(header.fieldCount) == VariableObjectLayout.fieldCount else {
			throw runtime.raise(.adHoc, "Cannot look up attributes in a Variable type object")
		}
		return runtime.heap.field(invocant.ref, field)
	}

	static func variableName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try variableField(&runtime, arguments, VariableObjectLayout.name)
	}

	static func variableScope(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try variableField(&runtime, arguments, VariableObjectLayout.scope)
	}

	// `var`: the variable itself, so that what is assigned to the result
	// is assigned to the variable.
	static func variableContainer(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try runtime.handOut(try variableField(&runtime, arguments, VariableObjectLayout.container))
	}

	// `block`: the block the variable is declared in is not an object a
	// program can hold here.
	static func variableBlock(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		_ = try variableField(&runtime, arguments, VariableObjectLayout.scope)
		return runtime.nilValue
	}
}
