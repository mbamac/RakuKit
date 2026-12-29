// The metaobject of a type and the object of an attribute as things a
// program holds on to: which class a metaobject is an instance of, the
// methods a class declares for its own metaobject, and what an attribute
// object answers beyond its name and type.
//
// A metaobject is made the first time it is asked for
// (`Runtime.metaObject(of:)`) and the type keeps it from then on, so a role
// mixed into it stays. Its class is one of the built-in kinds, chosen by
// what the type is, unless the type or a class it inherits from declares
// methods for the metaobject (`method ^name`): those lie in a class of
// their own, derived from the kind, whose record names the declaring type
// (`ClassRecord.metaOwner`). A call written `.^name` is a method call on
// the metaobject, so such a method is found before the built-in one of the
// same name, and `callsame` in it reaches the built-in one. Nothing here is
// asked on the way of an ordinary method call.
//
// What the runtime reads in a metaobject and in an attribute object by
// number lies in front of the attributes a role or a derived class adds
// (`describingFieldCount(of:)`): those go to a cell beside the object when
// a role is mixed in, and behind the fields in an object made anew.

extension Runtime {
	/// The name of the routine that gives a class a method of its
	/// metaobject. Three arguments: the type object of the class, the name
	/// and the code, whose first parameter is the metaobject. Returns the
	/// code. No program can write the name.
	public static let addMetaMethodRoutineName = "add meta method"

	/// The name of the routine behind `.DEFINITE` written as a word, and
	/// of `DEFINITE(value)` a program writes: one argument, any value;
	/// true for an instance, false for a type object. No method of the
	/// value is asked.
	public static let definiteRoutineName = "DEFINITE"

	// The names of the kinds of metaobject defined here, without the
	// package in front; the kinds `installCoreClasses` defines come first.
	static let laterMetaKinds = [
		"GrammarHOW", "CurriedRoleHOW", "ParametricRoleHOW", "ConcreteRoleHOW", "ModuleHOW", "PackageHOW", "DefiniteHOW", "NativeHOW",
	]

	static let metaPackagePrefix = "Perl6::Metamodel::"

	// Number of fields the runtime reads by their numbers in an object of
	// `type`, when that is a metaobject or the object of an attribute;
	// nil for any other type. The metaobject of an enumeration is the
	// longest one, and a type becomes an enumeration after its metaobject
	// may have been made.
	func describingFieldCount(of type: TypeID) -> Int? {
		if classSupport.metaType != .null, types.isSubtype(type, of: classSupport.metaType) {
			if classSupport.enumMetaType != .null, types.isSubtype(type, of: classSupport.enumMetaType) {
				return EnumerationLayout.fieldCount
			}
			return MetaObjectLayout.fieldCount
		}
		if classSupport.attributeType != .null, types.isSubtype(type, of: classSupport.attributeType) {
			return AttributeObjectLayout.fieldCount
		}
		return nil
	}

	// A type without the roles mixed into its values: the class a mixin
	// was made over, however many times.
	func unmixed(_ type: TypeID) -> TypeID {
		var current = type
		while let info = types.classInfo(current), info.pointee.mixinBase != .null, info.pointee.mixinBase != current {
			current = info.pointee.mixinBase
		}
		return current
	}

	// The class the metaobject of `type` is made an instance of: the kind
	// that goes with what the type is, or, for a class, the class that
	// holds the metaobject methods of the nearest class it inherits from
	// that declares some.
	@inline(never)
	mutating func metaClass(describing type: TypeID) -> TypeID {
		if types.isSubset(type) {
			return classSupport.subsetMetaType
		}
		if types.isRole(type) || builtinRoles[type.raw] != nil {
			if isRoleVariant(type), let single = findType(named: Runtime.metaPackagePrefix + "ParametricRoleHOW") {
				// One body of a role.
				return single
			}
			if types.isRole(type), types.roleGroup(of: type) != type,
				let curried = findType(named: Runtime.metaPackagePrefix + "CurriedRoleHOW")
			{
				// A role with its arguments given.
				return curried
			}
			return classSupport.roleMetaType
		}
		if type != classSupport.enumerationType && types.isSubtype(type, of: classSupport.enumerationType) {
			return classSupport.enumMetaType
		}
		// `Bool` is an enumeration of the language, made by the runtime.
		if type == .bool {
			return classSupport.enumMetaType
		}
		// A built-in role with its argument (`Positional[Int]`).
		if containerElementTypes[type.raw] != nil, let base = types.parents(of: type).first, builtinRoles[base.raw] != nil,
			let curried = findType(named: Runtime.metaPackagePrefix + "CurriedRoleHOW")
		{
			return curried
		}
		// A type narrowed by `:D` or `:U` is a value of one type.
		if type == classSupport.definiteType, type != .null,
			let definite = findType(named: Runtime.metaPackagePrefix + "DefiniteHOW")
		{
			return definite
		}
		var metaType = classSupport.metaType
		let grammar = regexSupport.grammarType
		if grammar != .null, type != grammar, types.isSubtype(type, of: grammar),
			let kind = findType(named: Runtime.metaPackagePrefix + "GrammarHOW")
		{
			metaType = kind
		}
		for ancestor in types.mro(of: type).dropFirst() {
			let held = types.metaObject(of: ancestor)
			if held.isNull {
				continue
			}
			let holder = unmixed(heap.header(of: held).typeID)
			if let info = types.classInfo(holder), info.pointee.metaOwner == ancestor {
				return holder
			}
		}
		return metaType
	}

	/// Gives a class a method of its metaobject: what `method ^name` in
	/// the body of the class declares. `C.^name(…)` and `C.HOW.name(C, …)`
	/// call it with the metaobject as the invocant and the type in front
	/// of the arguments, and so do the classes derived from the class
	/// whose metaobject has not been asked for yet or is a plain one.
	///
	/// - Parameters:
	///   - name: The name, without the `^`.
	///   - type: The class.
	///   - callable: A closure, a code object or a dispatcher; the
	///     metaobject keeps it alive through its class.
	/// - Throws: ``Raise`` when `callable` is not code.
	public mutating func addMetaMethod(_ name: String, to type: TypeID, _ callable: Value) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(callable)
		// The type roots its metaobject.
		let how = metaObject(of: type)
		let current = heap.header(of: how.ref).typeID
		var holder = unmixed(current)
		if types.classInfo(holder)?.pointee.metaOwner != type {
			// The first such method of the class: a class of its own
			// takes them, derived from what the metaobject is now, with
			// the roles mixed into it so far. It is called as the kind
			// is, and adds no attribute, so the metaobject keeps its
			// slots.
			let made = try defineUnnamedType(name: types.name(of: current), parents: [current])
			makeClass(of: made)
			types.classInfo(made)?.pointee.metaOwner = type
			heap.headerPointer(Int(how.ref.index)).pointee.typeID = made
			if current == holder {
				adoptMetaClass(made, inPlaceOf: holder, below: type)
			}
			holder = made
		}
		try addCodeMethod(name, to: holder, callable)
	}

	/// Whether the metaobject of a type answers a name with a method
	/// written in the language (`method ^name` of the class or of one it
	/// is derived from, or a method of a metaclass of the program), not
	/// with an operation of the runtime.
	public mutating func hasWrittenMetaMethod(_ name: String, of type: TypeID) -> Bool {
		guard let symbol = symbols.lookup(name) else {
			return false
		}
		// The type roots its metaobject.
		let how = metaObject(of: type)
		return types.findMethod(symbol, in: heap.header(of: how.ref).typeID).kind == .code
	}

	// The metaobjects that exist already of the classes derived from
	// `type`, when they are plain instances of `old`, become instances of
	// `made`: a class to which a method of the metaobject is added after
	// its declaration gives it to those classes too. A metaobject with a
	// role mixed in, or of a class that declares such methods itself,
	// stays what it is.
	@inline(never)
	mutating func adoptMetaClass(_ made: TypeID, inPlaceOf old: TypeID, below type: TypeID) {
		var raw = 1
		while raw <= types.count {
			let other = TypeID(raw: UInt32(raw))
			raw += 1
			guard other != type, types.isValid(other) else {
				continue
			}
			let held = types.metaObject(of: other)
			guard !held.isNull, heap.header(of: held).typeID == old, types.isSubtype(other, of: type) else {
				continue
			}
			heap.headerPointer(Int(held.index)).pointee.typeID = made
		}
	}

	/// Installs the kinds of metaobject this file defines, the routine
	/// that adds a method to a metaobject, and the methods of an attribute
	/// object that read and bind through it. Called once, when the runtime
	/// is created, behind everything else: the numbers of the types and
	/// native functions before it stay as they are.
	mutating func installCoreMetaObjects() {
		for kind in Runtime.laterMetaKinds {
			guard let type = try? defineType(name: Runtime.metaPackagePrefix + kind, parents: [classSupport.metaType]) else {
				fatalError("RakuKit: the type of metaobjects cannot be defined")
			}
			typeNames[symbols.intern("Metamodel::" + kind)] = type
		}
		registerRoutine(Runtime.addMetaMethodRoutineName, CoreMetaObjects.addMetaMethod)
		let attributeType = classSupport.attributeType
		addMethod("set_value", to: attributeType, CoreMetaObjects.attributeSetValue)
		addMethod("build", to: attributeType, CoreMetaObjects.attributeBuild)
		addMethod("container", to: attributeType, CoreMetaObjects.attributeContainer)
		addMethod("new", to: attributeType, CoreMetaObjects.attributeNew)
	}
}

enum CoreMetaObjects {
	// See `Runtime.addMetaMethodRoutineName`.
	static func addMetaMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, Runtime.addMetaMethodRoutineName, &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], Runtime.addMetaMethodRoutineName)
		let name = try CoreClasses.nameArgument(&runtime, arguments[1], Runtime.addMetaMethodRoutineName)
		try runtime.addMetaMethod(name, to: type, arguments[2])
		return arguments[2]
	}

	// See `Runtime.definiteRoutineName`.
	static func definite(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.definiteRoutineName, &runtime)
		return .bool(runtime.heap.isDefined(arguments[0]))
	}

	// The class and the index of the attribute an attribute object
	// describes. An object a program made with `Attribute.new` describes
	// none.
	static func describedAttribute(
		_ runtime: inout Runtime, _ arguments: Arguments, _ method: String
	) throws(Raise) -> (owner: TypeID, index: Int) {
		let key = try CoreRoles.attributeField(&runtime, arguments, AttributeObjectLayout.key)
		guard key.isInt else {
			throw runtime.raise(.adHoc, "Cannot call '\(method)' on an attribute that belongs to no class")
		}
		let place = try CoreClasses.keyArgument(&runtime, key, method)
		guard let info = runtime.types.classInfo(place.owner), place.index < info.pointee.attributes.count else {
			throw runtime.raise(.adHoc, "Cannot call '\(method)' on an attribute that belongs to no class")
		}
		return place
	}

	// `set_value(object, value)`: binds. The attribute is the value or
	// the container that was passed from then on, whatever its type says;
	// a natively typed attribute has no slot to bind and is assigned to.
	// Returns the value.
	static func attributeSetValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "set_value", &runtime)
		let place = try describedAttribute(&runtime, arguments, "set_value")
		let object = runtime.heap.decont(arguments[1])
		guard object.isObject, !runtime.heap.header(of: object.ref).isTypeObject else {
			throw runtime.raise(
				.adHoc, "Cannot bind attributes in a \(runtime.typeName(of: object)) type object. Did you forget a '.new'?")
		}
		let declaration = runtime.types.attributes(of: place.owner)[place.index]
		if declaration.native != .none {
			let target = try runtime.attribute(of: object, declaredBy: place.owner, index: place.index)
			try runtime.assign(runtime.heap.decont(arguments[2]), to: target)
			return arguments[2]
		}
		try runtime.bindAttribute(of: object, declaredBy: place.owner, index: place.index, to: arguments[2])
		return arguments[2]
	}

	// `build`: the code that computes the default value, called with the
	// object under construction; `Mu` for an attribute without one. A
	// default written out as one value is given as that value.
	static func attributeBuild(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "build", &runtime)
		let place = try describedAttribute(&runtime, arguments, "build")
		if let info = runtime.types.classInfo(place.owner) {
			let thunk = info.pointee.attributes[place.index].defaultThunk
			if !thunk.isNull {
				if runtime.signatureFlags(ofCandidate: thunk).contains(.givesLiteral) {
					// The code reads nothing of what it is called with.
					let subject = Value.object(runtime.types.typeObject(of: place.owner))
					let given = try runtime.call(.object(thunk), [subject], named: [])
					return runtime.heap.decont(given)
				}
				// The code of the default takes the object and nothing
				// else, which is all a constructor passes. What a program
				// gets is called with whatever the program likes: code
				// around it that passes the first argument on.
				let code = runtime.answeringCode(Runtime.buildArgumentRoutineName, CoreMetaObjects.assembleBuildCall)
				// The code of the default is kept alive by its class.
				return runtime.makeClosure(of: code, capturing: [.object(thunk)])
			}
		}
		return .object(runtime.types.typeObject(of: .mu))
	}

	// See `Runtime.buildArgumentRoutineName`.
	static func buildArgument(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.buildArgumentRoutineName, &runtime)
		guard runtime.isCallRecord(arguments[0]) else {
			throw runtime.fail(.invalidOperand, "The code of a default value is called without a record of its arguments")
		}
		let passed = runtime.heap.field(arguments[0].ref, CallRecordLayout.positional).ref
		guard runtime.heap.listCount(passed) > 0 else {
			return .object(runtime.types.typeObject(of: .mu))
		}
		return runtime.heap.listSlot(passed, 0)
	}

	// The code `Attribute.build` hands out: the closure holds the code of
	// the default value, which is called with the first argument alone.
	static func assembleBuildCall(_ runtime: inout Runtime) -> CodeBuilder {
		var builder = CodeBuilder(name: "!build", parameterCount: 2)
		CoreFallbacks.declareAnyArguments(&builder)
		let thunk = builder.captureFresh()
		let window = builder.newRegisters(2)
		builder.emit(.move, window.advanced(by: 1), builder.parameter(1))
		if let first = runtime.findRoutine(Runtime.buildArgumentRoutineName) {
			builder.emitCallNative(first, window.advanced(by: 1), argumentCount: 1)
		}
		builder.emitLoadCapture(window, thunk)
		let site = builder.constant(callSite: [.positional])
		builder.emitCallWith(window, argumentCount: 1, callSite: site)
		builder.emit(.ret, window)
		return builder
	}

	// `container`: what the attribute of a new object starts as, made
	// anew each time: the container of a `$` attribute with the value it
	// reads as before it is given one, the empty array or hash of an `@`
	// or `%` attribute. Changing it changes no object and no class,
	// except that a role mixed into the container of a `$` attribute
	// makes it the model of the containers new objects get.
	static func attributeContainer(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "container", &runtime)
		let place = try describedAttribute(&runtime, arguments, "container")
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		// An object no code of the class has run on: its attribute is
		// what the declaration alone makes of it.
		let scratch = runtime.heap.keep(try runtime.makeInstance(of: place.owner))
		let wanted = runtime.attributeContainerType(ofAttribute: place.index, of: place.owner)
		if runtime.isContainerCell(wanted) {
			// A container roles were mixed into is the model of those
			// the objects get: the same one every time.
			return .container(wanted.ref)
		}
		if runtime.isMixedContainerModel(wanted) {
			// So is an array or a hash roles were mixed into.
			return wanted
		}
		if !wanted.isAbsent {
			// An attribute with a type or a shape of its own is bound to
			// its object by a step of the construction, taken here alone.
			try runtime.makeAttributeContainer(of: scratch, declaredBy: place.owner, index: place.index, type: wanted, from: .absent)
		}
		let made = try runtime.attribute(of: scratch, declaredBy: place.owner, index: place.index)
		// The container itself, also of a `$` attribute: `.VAR` of it is
		// the cell a role can be mixed into, which then becomes the model
		// of the containers of the attribute.
		let plain = runtime.heap.decont(made)
		let described = runtime.heap.decont(arguments[0])
		if wanted.isAbsent, plain.isObject, runtime.heap.isList(plain) || runtime.heap.isHash(plain), described.isObject,
			runtime.heap.aux(of: described.ref) & AttributeMark.relocated == 0,
			Int(runtime.heap.header(of: described.ref).fieldCount) > AttributeObjectLayout.probe
		{
			// The array or hash of an `@` or `%` attribute is no cell
			// that could tell which attribute it was made for: the
			// attribute object remembers it until the traits have run
			// (`apply_handles`), and it becomes the model then if roles
			// were mixed into it.
			runtime.heap.setField(described.ref, AttributeObjectLayout.probe, plain)
		}
		return made
	}

	// `Attribute.new(:name, :type, :package, :has_accessor)`: an object
	// that describes an attribute of no class. The name is taken as it is
	// written and the package may be anything.
	static func attributeNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let named = CoreMethodForms.namedArguments(&runtime, arguments)
		// The three every attribute has, asked for in this order.
		for required in ["name", "type", "package"] where !named.contains(where: { $0.name == required }) {
			throw runtime.raise(.adHoc, "Required named parameter '\(required)' not passed")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let mu = Value.object(runtime.types.typeObject(of: .mu))
		let made = runtime.heap.allocate(type: runtime.classSupport.attributeType, fieldCount: AttributeObjectLayout.fieldCount)
		let object = runtime.heap.keep(.object(made))
		runtime.heap.setField(made, AttributeObjectLayout.type, mu)
		runtime.heap.setField(made, AttributeObjectLayout.package, mu)
		runtime.heap.setField(made, AttributeObjectLayout.hasAccessor, .bool(false))
		runtime.heap.setField(made, AttributeObjectLayout.key, .absent)
		runtime.heap.setField(made, AttributeObjectLayout.readWrite, .bool(false))
		runtime.heap.setField(made, AttributeObjectLayout.probe, .absent)
		var text = ""
		for argument in named {
			let value = runtime.heap.decont(argument.value)
			switch argument.name {
			case "name":
				text = try runtime.stringify(value)
			case "type":
				runtime.heap.setField(made, AttributeObjectLayout.type, value)
			case "package":
				runtime.heap.setField(made, AttributeObjectLayout.package, value)
			case "has_accessor":
				runtime.heap.setField(made, AttributeObjectLayout.hasAccessor, .bool(value == .bool(true)))
			case "rw":
				runtime.heap.setField(made, AttributeObjectLayout.readWrite, .bool(value == .bool(true)))
			case "build":
				// What `set_build` would be given; it waits in the object
				// for the class that takes the attribute.
				let thunk = runtime.buildThunk(giving: argument.value)
				runtime.heap.setField(made, AttributeObjectLayout.probe, thunk)
			default:
				break
			}
		}
		let name = runtime.heap.makeStr(text)
		runtime.heap.setField(made, AttributeObjectLayout.name, name)
		return object
	}
}
