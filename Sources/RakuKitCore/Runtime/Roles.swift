// Roles, mixins, subsets, the conditions of parameters, and what the
// metaobject tells about a type.
//
// The data of a role is in `Types/RoleRecord.swift`; this file is what the
// runtime does with it.
//
// Composition. The body of a role is code that takes the class it is
// composed into, then the parameters of the role. Compiled code composes a
// role in two steps: `beginComposition` records the role in the class and
// hands out the dispatcher that holds the bodies of the role, and a call of
// that dispatcher, made by the compiled code so that the body runs in a frame
// of its own, chooses the body by the arguments of the role and runs it. The
// body adds methods to the class with the natives every class body uses, and
// attributes with `declareRoleAttribute`, which is the one thing a class
// cannot do itself: the place of an attribute a role brings is known only
// when the role meets the class.
//
// Precedence needs no table. The roles of a class are composed before the
// class adds its own methods, so a method of the class replaces a method of
// a role; and a method a role added is a method of the class, in front of
// everything the class inherits. That two roles bring the same method is
// found by the compiler, which sees both declarations.
//
// A mixin is a class made while the program runs: it inherits from the type
// of the value and does the roles. An object changes its type in place; when
// the roles bring attributes the object has no room for, its slots move to a
// cell of their own (`AttributeMark.relocated`), or, for an object whose
// fields cannot move (a hash, an array, a range, a routine), the slots of
// the attributes go to a cell beside it (`AttributeMark.extended`).

extension ExceptionName {
	/// `X::Composition::NotComposable`.
	public static let notComposable = ExceptionName("X::Composition::NotComposable")
	/// `X::Mixin::NotComposable`.
	public static let mixinNotComposable = ExceptionName("X::Mixin::NotComposable")
	/// `X::Does::TypeObject`.
	public static let doesTypeObject = ExceptionName("X::Does::TypeObject")
	/// `X::Role::Parametric::NoSuchCandidate`.
	public static let roleNoSuchCandidate = ExceptionName("X::Role::Parametric::NoSuchCandidate")
	/// `X::NotParametric`.
	public static let notParametric = ExceptionName("X::NotParametric")
	/// `X::Role::Attribute::Exists`.
	public static let roleAttributeExists = ExceptionName("X::Role::Attribute::Exists")
	/// `X::Role::Attribute::Conflicts`.
	public static let roleAttributeConflicts = ExceptionName("X::Role::Attribute::Conflicts")
	/// `X::Method::InvalidQualifier`.
	public static let invalidQualifier = ExceptionName("X::Method::InvalidQualifier")
	/// `X::Attribute::Undeclared`.
	public static let attributeUndeclared = ExceptionName("X::Attribute::Undeclared")
	/// `X::Role::Initialization`.
	public static let roleInitialization = ExceptionName("X::Role::Initialization")
}

/// Field indices of the object that describes an attribute: an element of
/// what `.^attributes` gives.
public enum AttributeObjectLayout {
	/// The name with sigil and twigil, a string.
	@inlinable @inline(__always)
	public static var name: Int { 0 }
	/// The type object of the attribute's type.
	@inlinable @inline(__always)
	public static var type: Int { 1 }
	/// Whether the attribute has an accessor, a `Bool`.
	@inlinable @inline(__always)
	public static var hasAccessor: Int { 2 }
	/// The type object of the class the attribute belongs to.
	@inlinable @inline(__always)
	public static var package: Int { 3 }
	/// The key of the attribute, see ``Runtime/attributeKey(declaredBy:index:)``.
	@inlinable @inline(__always)
	public static var key: Int { 4 }
	/// Whether the accessor gives the container of the attribute, a
	/// `Bool`.
	@inlinable @inline(__always)
	public static var readWrite: Int { 5 }
	/// The array or hash `container` last handed out for an `@` or `%`
	/// attribute; absent when it handed out none. Once the traits of the
	/// attribute have run, one that got roles mixed in becomes the model
	/// of the containers of the attribute. In an object `Attribute.new`
	/// made that no class has taken yet, which has no container to hand
	/// out: the code of the default value `set_build` was given.
	@inlinable @inline(__always)
	public static var probe: Int { 6 }
	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 7 }
}

/// The native functions compiled code calls for roles, mixins, subsets and
/// the conditions of parameters. None of them is a routine.
///
/// A role is named by its type object: that of the role itself, or that of
/// a parameterization (``parameterize``).
public struct RoleIntrinsics: BitwiseCopyable, Sendable {
	/// Adds a body to a role. Two arguments: the role and a closure that
	/// takes the class and then the parameters of the role. Returns the
	/// role.
	public var addRoleCandidate: NativeID
	/// Makes a role pass for another: `role B does A`. Two arguments: the
	/// role and the role it does. Returns the first.
	public var roleDoes: NativeID
	/// `R[…]`. The role, then the arguments. Returns the type object of the
	/// parameterization, the same one for the same arguments.
	public var parameterize: NativeID
	/// Starts the composition of a role into a class. Three arguments: the
	/// class, the role, and whether the composition is asked for by the
	/// class itself (`True`) or by a role being composed into it. Returns
	/// the code to call with the class and the arguments of the role, or
	/// nothing (``Value/absent``) when the class does the role already.
	public var beginComposition: NativeID
	/// The arguments of a role, a list: what the body takes after the
	/// class. One argument: the role.
	public var roleArguments: NativeID
	/// Declares an attribute a role brings to a class. Five arguments: the
	/// class, the role, the name without sigil, an `Int` of flags (bits 0
	/// and 1 the sigil, bit 2 public, bit 3 `is rw`, bits 4 to 7 the
	/// native type), and the type object of the attribute's type or
	/// nothing. Returns the key of the attribute.
	public var declareRoleAttribute: NativeID
	/// Gives an attribute a role brought its default value. Three
	/// arguments: the class, the key, the closure. Returns the closure.
	public var setRoleAttributeDefault: NativeID
	/// The class a value becomes when roles are mixed into it. The value,
	/// then the roles. Returns the type object of the class.
	public var mixinType: NativeID
	/// Ends the body of a class made for a mixin or for a role used as a
	/// class, unless it has ended before. One argument: the class. Returns
	/// it.
	public var finishComposedClass: NativeID
	/// Gives a value the type of a mixin. Three arguments: the value as it
	/// is, the class, and `True` for `does` or `False` for `but`. Returns
	/// the object.
	public var applyMixin: NativeID
	/// `$x does R(value)`: assigns to the one attribute the roles of a
	/// mixin brought. Three arguments: the object, the class of the mixin,
	/// the value. Returns the object.
	public var setMixinValue: NativeID
	/// The class that stands in for a role used as a class. One argument.
	/// Returns the type object of the class, or nothing when the argument
	/// is not the type object of a role.
	public var punType: NativeID
	/// Gives a subset its condition. Two arguments: the subset and a
	/// closure of one parameter. Returns the subset.
	public var setSubsetRefinement: NativeID
	/// The condition of a subset. One argument: the subset. Returns the
	/// closure, or nothing for a subset without one.
	public var subsetRefinement: NativeID
	/// Whether a value is of a type, by the type table alone: the type the
	/// value has is the type, inherits from it or does it. Two arguments:
	/// the value and the type object. Returns a `Bool`.
	public var typeAccepts: NativeID
	/// What compiled code calls when an argument fails a condition of its
	/// parameter. Four arguments: the record of the call or nothing, the
	/// name of the parameter, the argument, and the name of what was
	/// expected or nothing. Fails with the type check of a binding unless
	/// the record belongs to a `multi` candidate; for one, fails the way
	/// the plan of the call ends when no candidate is left, and returns
	/// when the code is to dispatch on through the record.
	public var constraintFailed: NativeID
	/// Says whose methods the body of a role is about to add to a class.
	/// Two arguments: the class, and the role or, when the body is done
	/// adding, anything that is no role. Returns the class.
	public var setMemberRole: NativeID
	/// The key of an attribute of a class found by its name when the code
	/// runs: one a role brought, which the compiler of the class cannot
	/// place. Three arguments: the class, the name without sigil, and the
	/// sigil as an `Int`. Fails when the class has no such attribute.
	public var attributeKeyByName: NativeID
	/// The method a call that names a type finds (`$o.Type::name`), as
	/// something to call with the invocant as the first argument. Three
	/// arguments: the invocant, the type object (or, for a name that is no
	/// type, the name as a string, which fails), the name, a string. The
	/// type is a class the invocant inherits from, whose method (or
	/// submethod) of the name is the answer, or a role composed into one
	/// of those classes, whose method is the one the role brought, even
	/// where the class has replaced it. Fails when there is none.
	public var qualifiedMethod: NativeID

	/// Creates a set of zero identifiers; `Runtime.init` fills them in.
	public init() {
		let none = NativeID(raw: 0)
		setMemberRole = none
		attributeKeyByName = none
		qualifiedMethod = none
		addRoleCandidate = none
		roleDoes = none
		parameterize = none
		beginComposition = none
		roleArguments = none
		declareRoleAttribute = none
		setRoleAttributeDefault = none
		mixinType = none
		finishComposedClass = none
		applyMixin = none
		setMixinValue = none
		punType = none
		setSubsetRefinement = none
		subsetRefinement = none
		typeAccepts = none
		constraintFailed = none
	}

	/// The name of the method of every object that gives the attributes a
	/// mixin brought their default values and runs its `TWEAK`. No program
	/// can write a call of this name.
	public static let mixinInitializerName = "!mixin-init"
}

extension Runtime {
	/// The name of the routine behind `does` and `but` with a value on the
	/// right that may be no role: the object, the value, and whether the
	/// object itself changes. It answers with the object that has the
	/// value mixed in, and with nothing when the value is a role, which
	/// the caller then mixes in the way roles are. No program can write
	/// the name.
	public static let valueMixinRoutineName = "mix in a value"

	/// Mixes a value that is no role into an object: the object becomes
	/// one of a class of its own, derived from its type, whose one method
	/// is named like the type of the value and gives the value
	/// (`5 but "five"` answers `.Str` with `"five"`).
	///
	/// - Parameters:
	///   - object: The object; a container is replaced by its content.
	///   - value: The value; a container is replaced by its content.
	///   - inPlace: True for `does`, false for `but`; see
	///     ``applyMixin(_:type:inPlace:)``.
	/// - Returns: The object with the value mixed in; not rooted when it
	///   is a copy.
	/// - Throws: ``Raise`` in the cases of ``applyMixin(_:type:inPlace:)``.
	public mutating func mixInValue(_ object: Value, value: Value, inPlace: Bool) throws(Raise) -> Value {
		let subject = heap.decont(object)
		let mixed = heap.decont(value)
		let base = heap.typeID(of: subject)
		guard base != .null else {
			throw fail(.invalidOperand, "A value is mixed into nothing")
		}
		let name = typeName(of: mixed)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(object)
		heap.protect(mixed)
		let made = try defineUnnamedType(name: "\(types.name(of: base))+{<anon>}", parents: [base])
		makeClass(of: made)
		types.classInfo(made)?.pointee.mixinBase = base
		// The method: it takes its invocant and gives the value, which
		// its code keeps alive.
		var builder = CodeBuilder(name: name, parameterCount: 1)
		builder.closureType = .method
		let result = builder.newRegisters(1)
		let pooled = builder.constant(rooted: mixed)
		builder.emit(.loadConst, result, pooled)
		builder.emit(.ret, result)
		let code: ObjRef
		do {
			code = try builder.finish(&self)
		} catch {
			throw fail(.invalidOperand, "The method of a value that is mixed in cannot be assembled")
		}
		heap.protect(.object(code))
		let method = heap.keep(makeClosure(of: code))
		try addCodeMethod(name, to: made, method)
		composeClass(made)
		return try applyMixin(object, type: made, inPlace: inPlace)
	}
}

enum CoreRoles {
	// See `Runtime.valueMixinRoutineName`.
	static func mixInValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, Runtime.valueMixinRoutineName, &runtime)
		// An enumeration and a value of one are mixed in by a way of
		// their own; anything else is told apart below.
		if let mixed = try runtime.mixInEnumeration(arguments[0], arguments[1], inPlace: arguments[2] == .bool(true)) {
			return mixed
		}
		if roleArgument(&runtime, arguments[1]) != nil {
			return .absent
		}
		// A type that is no role is no value to mix in either: the way of
		// the roles refuses it by its name (`$o does SomeClass`), `Nil`
		// included.
		let operand = runtime.heap.decont(arguments[1])
		if operand.isObject, runtime.heap.header(of: operand.ref).isTypeObject, !runtime.isFailure(operand) {
			return .absent
		}
		let subject = runtime.heap.decont(arguments[0])
		if arguments[2] == .bool(true), subject.isInt || subject.isNum || runtime.heap.isBigInt(subject) || runtime.heap.isStr(subject) {
			// A number or a string cannot change in place, and a value
			// that is no role is mixed in with `but`.
			let shown = runtime.typeName(of: subject)
			let startsWithVowel = shown.first.map { "AEIOU".contains($0) } ?? false
			let article = startsWithVowel ? "an" : "a"
			throw runtime.raise(.adHoc, "Cannot use 'does' operator on \(article) \(shown), did you mean 'but'?")
		}
		return try runtime.mixInValue(arguments[0], value: arguments[1], inPlace: arguments[2] == .bool(true))
	}

	// The role an argument stands for: the type of a type object that is
	// a role.
	static func roleArgument(_ runtime: inout Runtime, _ argument: Value) -> TypeID? {
		let value = runtime.heap.decont(argument)
		guard value.isObject, runtime.heap.header(of: value.ref).isTypeObject else {
			return nil
		}
		let type = runtime.heap.typeID(of: value)
		return runtime.types.isRole(type) ? type : nil
	}

	// The built-in role an argument stands for: the type of a type object
	// that is one of the built-in roles standing in as types. Those are
	// no roles to the type tables, so `roleArgument` refuses them; a
	// class and a role can do one all the same.
	static func builtinRoleArgument(_ runtime: inout Runtime, _ argument: Value) -> TypeID? {
		let value = runtime.heap.decont(argument)
		guard value.isObject, runtime.heap.header(of: value.ref).isTypeObject else {
			return nil
		}
		let type = runtime.heap.typeID(of: value)
		return runtime.isBuiltinRole(type) ? type : nil
	}

	// MARK: Roles

	static func addRoleCandidate(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "add-role-candidate", &runtime)
		let role = try CoreClasses.typeArgument(&runtime, arguments[0], "add-role-candidate")
		try runtime.addRoleCandidate(arguments[1], to: role)
		return arguments[0]
	}

	static func roleDoes(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "role-does", &runtime)
		let role = try CoreClasses.typeArgument(&runtime, arguments[0], "role-does")
		guard let other = roleArgument(&runtime, arguments[1]) else {
			if let builtin = builtinRoleArgument(&runtime, arguments[1]) {
				// The role, and every class that composes it, passes for
				// the built-in role.
				runtime.declareBuiltinRole(builtin, doneBy: role)
				return arguments[0]
			}
			throw runtime.notComposable(arguments[1], into: role)
		}
		runtime.types.addConformance([other], to: role)
		return arguments[0]
	}

	static func parameterize(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 1 else {
			throw runtime.fail(.invalidOperand, "parameterize needs a role")
		}
		let role = try CoreClasses.typeArgument(&runtime, arguments[0], "parameterize")
		var values: [Value] = []
		var index = 1
		while index < arguments.count {
			values.append(runtime.heap.decont(arguments[index]))
			index += 1
		}
		// The arguments lie in the registers of the call for as long as
		// this runs.
		if !runtime.types.isRole(role), runtime.hasWrittenMetaMethod("parameterize", of: role) {
			// A class that says itself what `Class[…]` is
			// (`method ^parameterize`): whatever the method gives.
			let how = runtime.metaObject(of: role)
			return try runtime.callMethod(runtime.symbols.intern("parameterize"), on: how, [arguments[0]] + values)
		}
		let made = try runtime.parameterizeRole(role, values)
		return .object(runtime.types.typeObject(of: made))
	}

	static func beginComposition(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "begin-composition", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "begin-composition")
		guard let role = roleArgument(&runtime, arguments[1]) ?? builtinRoleArgument(&runtime, arguments[1]) else {
			let written = runtime.heap.decont(arguments[1])
			if written.isObject, runtime.heap.header(of: written.ref).isTypeObject,
				runtime.enumerationRecord(runtime.heap.typeID(of: written)) != nil
			{
				// `class C does E`: an enumeration brings an attribute
				// and its methods, and has no body to call.
				try runtime.composeEnumeration(runtime.heap.typeID(of: written), into: type)
				return .absent
			}
			throw runtime.notComposable(arguments[1], into: type)
		}
		return try runtime.beginComposition(of: role, into: type, isDirect: arguments[2] == .bool(true))
	}

	static func roleArguments(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "role-arguments", &runtime)
		let role = try CoreClasses.typeArgument(&runtime, arguments[0], "role-arguments")
		return runtime.bodyArguments(of: role)
	}

	static func declareRoleAttribute(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(5, arguments, "declare-role-attribute", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "declare-role-attribute")
		let role = try CoreClasses.typeArgument(&runtime, arguments[1], "declare-role-attribute")
		let name = try CoreClasses.nameArgument(&runtime, arguments[2], "declare-role-attribute")
		guard arguments[3].isInt else {
			throw runtime.fail(.invalidOperand, "declare-role-attribute needs the flags of the attribute")
		}
		let bits = arguments[3].intValue
		var declaration = AttributeDeclaration(name: name)
		declaration.sigil = ParameterInfo.Sigil(rawValue: UInt8(bits & 3)) ?? .scalar
		declaration.isPublic = bits & 4 != 0
		declaration.isRW = bits & 8 != 0
		declaration.native = ParameterInfo.Native(rawValue: UInt8((bits >> 4) & 15)) ?? .none
		// Bits 8 and 9: whether a value stored has to be an instance or a
		// type object (`has Int:D $.x`).
		declaration.definedness = ParameterInfo.Definedness(rawValue: UInt8((bits >> 8) & 3)) ?? .any
		// Bits 10 and 11: what `is built` says about the named argument
		// of the constructor.
		declaration.build = AttributeBuild(rawValue: UInt8((bits >> 10) & 3)) ?? .byAccessor
		switch declaration.native.kind {
		case .int:
			declaration.type = .int
		case .num:
			declaration.type = .num
		case .str:
			declaration.type = .str
		default:
			if !arguments[4].isAbsent {
				declaration.type = try CoreClasses.typeArgument(&runtime, arguments[4], "declare-role-attribute")
			}
		}
		return .int(try runtime.declareRoleAttribute(declaration, from: role, in: type))
	}

	static func setRoleAttributeDefault(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "set-role-attribute-default", &runtime)
		let key = try CoreClasses.keyArgument(&runtime, arguments[1], "set-role-attribute-default")
		try runtime.setAttributeDefault(arguments[2], forAttribute: key.index, of: key.owner)
		return arguments[2]
	}

	// MARK: Mixins and puns

	static func mixinType(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 2 else {
			throw runtime.fail(.invalidOperand, "mixin-type needs a value and a role")
		}
		let value = runtime.heap.decont(arguments[0])
		var base = runtime.heap.typeID(of: value)
		guard base != .null else {
			throw runtime.fail(.invalidOperand, "mixin-type needs a value")
		}
		if runtime.types.isRole(base) {
			// A role on the left (`R but Q`): the mixin is made of the
			// class that stands in for the role.
			base = try runtime.composedPun(of: base)
		}
		var roles: [TypeID] = []
		var index = 1
		if arguments.count > 2 {
			// Two values of one enumeration in the list: both would give
			// the object the same method. The arguments stay in their
			// registers, which root them.
			var mixed: [Value] = []
			for place in 1..<arguments.count {
				mixed.append(runtime.heap.decont(arguments[place]))
			}
			if let conflict = runtime.conflictOfMixedMembers(mixed, into: base) {
				throw conflict
			}
		}
		while index < arguments.count {
			var named = roleArgument(&runtime, arguments[index])
			if named == nil, let builtin = builtinRoleArgument(&runtime, arguments[index]), runtime.builtinRoleCompanion(of: builtin) != nil {
				// One of the built-in roles that bring methods.
				named = builtin
			}
			guard let role = named else {
				throw runtime.raise(
					.mixinNotComposable,
					"Cannot mix in non-composable type \(runtime.typeName(of: runtime.heap.decont(arguments[index]))) into object of type \(runtime.types.name(of: base))"
				)
			}
			roles.append(role)
			index += 1
		}
		let made = try runtime.mixinType(base: base, roles: roles)
		return .object(runtime.types.typeObject(of: made))
	}

	static func finishComposedClass(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "finish-composed-class", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "finish-composed-class")
		if let info = runtime.types.classInfo(type), !info.pointee.isComposed {
			if info.pointee.mixinBase != .null {
				try runtime.refuseTiedRoleMultis(in: type)
			}
			runtime.composeClass(type)
		}
		return arguments[0]
	}

	static func applyMixin(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "apply-mixin", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[1], "apply-mixin")
		return try runtime.applyMixin(arguments[0], type: type, inPlace: arguments[2] == .bool(true))
	}

	static func setMixinValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "set-mixin-value", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[1], "set-mixin-value")
		let declared = runtime.types.attributes(of: type)
		// The value goes to the one attribute the constructor would give
		// a named argument to; an attribute it passes by does not count.
		var chosen = declared.count == 1 ? 0 : -1
		if declared.contains(where: { $0.build != .byAccessor }) {
			chosen = -1
			for (index, attribute) in declared.enumerated() where attribute.isBuilt {
				chosen = chosen == -1 ? index : -2
			}
		}
		guard chosen >= 0 else {
			// The error names the role that was given the value, not the
			// class made for the value mixed with it.
			var named = type
			if let info = runtime.types.classInfo(type), info.pointee.mixinBase != .null, let role = info.pointee.roles.first {
				named = role
			}
			throw runtime.raise(
				.roleInitialization,
				"Can only supply an initialization value for a role if it has a single public attribute, but this is not the case for '\(runtime.types.name(of: named))'"
			)
		}
		let target = try runtime.attribute(of: runtime.heap.decont(arguments[0]), declaredBy: type, index: chosen)
		try runtime.assign(runtime.heap.decont(arguments[2]), to: target)
		return arguments[0]
	}

	static func punType(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		// A second argument, true, says that the role is the invocant of
		// a call: a role that asks for a method nothing gives is refused.
		if arguments.count != 2 {
			try CoreOperators.expect(1, arguments, "pun-type", &runtime)
		}
		guard let role = roleArgument(&runtime, arguments[0]) else {
			return .absent
		}
		if arguments.count == 2, arguments[1] == .bool(true) {
			try runtime.refuseUnmetRequirements(of: role)
		}
		let pun = try runtime.punType(of: role)
		return .object(runtime.types.typeObject(of: pun))
	}

	// One step of giving a fresh mixin what its roles brought. Arguments:
	// the object and the number of the step in the plan of its class.
	// Returns 0 when there is nothing to do, 1 when the code of the step is
	// to be called with the object, 2 when what that call returns is to be
	// stored as the default value of the step's attribute. Only the steps
	// of the mixin's own class count: the object has been constructed as
	// what it was before.
	static func mixinStep(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let object = arguments[0]
		let type = runtime.heap.typeID(of: object)
		// A type object has no attributes to give values to.
		guard object.isObject, !runtime.heap.header(of: object.ref).isTypeObject,
			let step = runtime.constructionStep(of: object, arguments[1])
		else {
			return .int(0)
		}
		if step.type != type {
			// A class a role brought as a parent (`role R is P`) is new
			// to the object as well, and is constructed with the roles;
			// a class the object was an instance of before is not.
			guard runtime.isBroughtToMixin(step.type, type) else {
				return .int(0)
			}
			switch step.kind {
			case .build, .tweak:
				return .int(step.callee.isNull ? 0 : 1)
			default:
				break
			}
		}
		switch step.kind {
		case .initialize, .require:
			// A mixin is given no values by name. Whether an attribute
			// its roles require has got one is asked when the value in
			// the parentheses behind the role is in place
			// (`requireMixinAttributes`).
			return .int(0)
		case .build:
			// The `BUILD` its roles brought runs, without arguments; one
			// the class inherits has run when the object was made.
			let own = runtime.types.findMethod(runtime.classSupport.build, in: type)
			return .int(own.owner == type ? 1 : 0)
		case .buildTied, .tweakTied:
			return .int(try runtime.tiedConstructorRuns(step, on: object, named: .absent) ? 1 : 0)
		case .tweak:
			// A `TWEAK` the class inherits has run when the object was
			// made.
			let own = runtime.types.findMethod(runtime.classSupport.tweak, in: type)
			return .int(own.owner == type ? 1 : 0)
		case .applyDefault:
			let isSet = try runtime.isAttributeSet(of: object, declaredBy: step.type, index: step.attribute)
			return .int(isSet ? 0 : 2)
		case .makeContainer:
			try runtime.makeAttributeContainer(
				of: object, declaredBy: step.type, index: step.attribute, type: .object(step.callee), from: .absent)
			return .int(0)
		}
	}

	// MARK: Subsets and conditions

	static func setSubsetRefinement(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "set-subset-refinement", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "set-subset-refinement")
		try runtime.setSubsetRefinement(arguments[1], of: type)
		return arguments[0]
	}

	static func subsetRefinement(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "subset-refinement", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "subset-refinement")
		return runtime.subsetRefinement(of: type)
	}

	static func typeAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "type-accepts", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[1], "type-accepts")
		let actual = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		if runtime.types.isSubset(type) {
			// Asked about a subset, the question is whether the value is
			// its type object, or that of a subset made from it; the
			// conditions of a subset are asked by compiled code.
			return .bool(runtime.isTypeObject(arguments[0], ofSubset: type))
		}
		if runtime.isCoercionType(type) {
			// The base of a subset of a type that narrows or coerces.
			return .bool(try runtime.coercionAccepts(arguments[0], type))
		}
		if actual != .null && (type == .mu || runtime.typeConforms(actual, to: type)) {
			return .bool(true)
		}
		// The base of a subset of `Array[Int]` or `Positional[Int]`: an
		// array is of plain type `Array` and passes by the type its
		// elements are held to.
		if runtime.isTypedContainer(runtime.heap.decont(arguments[0]), of: type) {
			return .bool(true)
		}
		// A role with arguments: what its body does and inherits.
		guard actual != .null else {
			return .bool(false)
		}
		return .bool(try runtime.roleConforms(actual, to: type))
	}

	static func constraintFailed(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(4, arguments, "constraint-failed", &runtime)
		let record = arguments[0]
		if record.isObject, runtime.heap.typeID(of: record) == .storage,
			Int(runtime.heap.header(of: record.ref).fieldCount) == CallRecordLayout.fieldCount,
			runtime.heap.isDispatcher(runtime.heap.field(record.ref, CallRecordLayout.dispatcher)),
			runtime.heap.field(record.ref, CallRecordLayout.remaining).isObject
		{
			// Fails when the plan has nothing left; otherwise the code
			// that called dispatches on.
			_ = try runtime.nextCandidate(ofRecord: record.ref)
			return .bool(true)
		}
		let name = runtime.heap.isStr(arguments[1]) ? runtime.heap.string(of: arguments[1]) : ""
		let value = runtime.heap.decont(arguments[2])
		let expected = runtime.heap.isStr(arguments[3]) ? runtime.heap.string(of: arguments[3]) : "anonymous constraint to be met"
		let shown = runtime.describeAsWritten(value)
		throw runtime.raiseTypeCheck(
			.typeCheckBindingParameter,
			"Constraint type check failed in binding to parameter '\(name)'; expected \(expected) but got \(shown)",
			expected: nil,
			got: value
		)
	}

	// See `Runtime.conditionRefusedRoutineName`. The arguments lie in the
	// registers of the caller, which roots them.
	static func conditionRefused(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(5, arguments, Runtime.conditionRefusedRoutineName, &runtime)
		if CoreLateTypes.isOpenRecord(&runtime, arguments[0]) {
			// Fails when the plan has nothing left; otherwise the code
			// that called dispatches on.
			_ = try runtime.nextCandidate(ofRecord: arguments[0].ref)
			return .bool(true)
		}
		let name = runtime.heap.isStr(arguments[1]) ? runtime.heap.string(of: arguments[1]) : ""
		let value = runtime.heap.decont(arguments[2])
		var kind = arguments[4].isInt ? arguments[4].intValue : 0
		// Bit 4: the parameter is a variable of a list declared with `=`,
		// and the value was assigned to it.
		let isAssignment = kind & 4 != 0
		kind &= 3
		if isAssignment {
			let expected = runtime.heap.isStr(arguments[3]) ? runtime.heap.string(of: arguments[3]) : "anonymous constraint to be met"
			throw runtime.raiseTypeCheck(
				.typeCheckAssignment,
				"Type check failed in assignment to \(name); expected \(expected) but got \(runtime.describeAsWritten(value))",
				expected: nil,
				got: value
			)
		}
		var told: String
		if kind == 2, runtime.heap.isStr(arguments[3]) {
			// A parameter written as a value: both sides as a program
			// writes them.
			told = "expected \(runtime.heap.string(of: arguments[3])) but got \(runtime.writtenForm(of: value))"
		} else {
			let expected = runtime.heap.isStr(arguments[3]) ? runtime.heap.string(of: arguments[3]) : "anonymous constraint to be met"
			told = "expected \(expected) but got \(runtime.describeAsWritten(value))"
		}
		if kind == 1 {
			// The parameter is optional and got no argument. One whole
			// pair of sentences, broken into lines afterwards.
			told += "\n" + Runtime.wrapWords(
				"The parameter is optional and was not passed an argument, so its implicit default value was checked against the constraint. Give the parameter a default value that satisfies the constraint, mark it as required, or make the constraint accept the implicit default.")
		}
		throw runtime.raiseTypeCheck(
			.typeCheckBindingParameter,
			"Constraint type check failed in binding to parameter '\(name)'; \(told)",
			expected: nil,
			got: value
		)
	}

	static func setMemberRole(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		// A third argument, true, says that the body of the role in the
		// second has come to its end.
		guard arguments.count == 2 || arguments.count == 3 else {
			throw runtime.fail(.invalidOperand, "set-member-role needs a class and a role")
		}
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "set-member-role")
		guard let info = runtime.types.classInfo(type) else {
			return arguments[0]
		}
		guard let written = roleArgument(&runtime, arguments[1]) else {
			info.pointee.memberRole = .null
			return arguments[0]
		}
		// The body of a role is compiled once for every parameterization
		// and knows the role only by its name. The one it runs for is the
		// innermost of that name among the roles being composed.
		var place = info.pointee.composing.count - 1
		while place >= 0 {
			let running = info.pointee.composing[place]
			if running == written || runtime.types.roleGroup(of: running) == written {
				break
			}
			place -= 1
		}
		if arguments.count == 3 && arguments[2] == .bool(true) {
			// What the body was given after its declaration comes with
			// it, as brought by the same role.
			let ended = place >= 0 ? info.pointee.composing[place] : written
			info.pointee.memberRole = ended
			do {
				try runtime.giveLateRoleMethods(of: ended, to: type)
			} catch {
				info.pointee.memberRole = .null
				throw error
			}
			info.pointee.memberRole = .null
			if place >= 0 {
				info.pointee.composing.removeSubrange(place...)
			}
			return arguments[0]
		}
		var role = written
		if place >= 0 {
			role = info.pointee.composing[place]
		} else if let last = info.pointee.composedRoles.last(where: { $0 == written || runtime.types.roleGroup(of: $0) == written }) {
			// Composed by a caller that keeps no account of the bodies
			// that run: the one composed last is the nearest guess.
			role = last
		}
		info.pointee.memberRole = role
		return arguments[0]
	}

	static func attributeKeyByName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "attribute-key-by-name", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "attribute-key-by-name")
		let name = try CoreClasses.nameArgument(&runtime, arguments[1], "attribute-key-by-name")
		let sigil = ParameterInfo.Sigil(rawValue: UInt8(truncatingIfNeeded: arguments[2].isInt ? arguments[2].intValue : 0)) ?? .scalar
		guard let index = runtime.types.attributeIndex(named: name, sigil: sigil, in: type) else {
			let shown = AttributeDeclaration(name: name, sigil: sigil).variableName
			throw runtime.raise(.attributeUndeclared, "Attribute \(shown) not declared in class \(runtime.types.name(of: type))")
		}
		return .int(Runtime.attributeKey(declaredBy: type, index: index))
	}

	static func qualifiedMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		// A fourth argument is the class the call is written in, a fifth
		// the role, when the call stands in the body of one.
		guard arguments.count >= 3 && arguments.count <= 5 else {
			throw runtime.fail(.invalidOperand, "qualified-method needs an invocant, a type and a name")
		}
		let name = try CoreClasses.nameArgument(&runtime, arguments[2], "qualified-method")
		let written = runtime.heap.decont(arguments[1])
		if runtime.heap.isStr(written) {
			// The compiler found no type of the name it was written with.
			throw runtime.raise(
				.invalidQualifier,
				"Cannot dispatch to method \(name) on \(runtime.heap.string(of: written)) because it is not inherited or done by \(runtime.typeName(of: runtime.heap.decont(arguments[0])))"
			)
		}
		let qualifier = try CoreClasses.typeArgument(&runtime, arguments[1], "qualified-method")
		var caller: TypeID?
		if arguments.count >= 4 {
			caller = runtime.heap.typeID(of: runtime.heap.decont(arguments[3]))
		}
		var callerRole: TypeID?
		if arguments.count == 5 {
			callerRole = roleArgument(&runtime, arguments[4])
		}
		return try runtime.qualifiedMethod(named: name, of: qualifier, on: arguments[0], from: caller, inRole: callerRole)
	}

	// MARK: Methods of every object

	// `Mu.does(type)`: whether the invocant passes for the type.
	static func muDoes(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "does", &runtime)
		let own = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		let wanted = runtime.heap.typeID(of: runtime.heap.decont(arguments[1]))
		guard own != .null, wanted != .null else {
			return .bool(false)
		}
		if runtime.typeConforms(own, to: wanted) {
			return .bool(true)
		}
		return .bool(try runtime.roleConforms(own, to: wanted))
	}

	// MARK: Methods of the metaobject

	// Whether a named argument of the given name was passed as true.
	// `named` is the hash of the named arguments of the call.
	static func flag(_ runtime: inout Runtime, _ named: Value, _ name: String) -> Bool {
		let hash = runtime.heap.decont(named)
		guard runtime.heap.isHash(hash) else {
			return false
		}
		let found = runtime.heap.decont(runtime.hashFind(hash.ref, name))
		if found.isAbsent {
			return false
		}
		if found.isBool {
			return found.boolValue
		}
		if found.isInt {
			return found.intValue != 0
		}
		return runtime.heap.isDefined(found)
	}

	// The three below take the metaobject, the object asked about, and the
	// hash of the named arguments.

	// `.^parents`, with `:local` and `:all`.
	static func howParents(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = CoreClasses.subject(&runtime, arguments)
		if flag(&runtime, arguments[2], "tree") {
			throw runtime.raise(.notYetImplemented, "The parents of a type as a tree not yet implemented. Sorry.")
		}
		let local = flag(&runtime, arguments[2], "local")
		let all = flag(&runtime, arguments[2], "all")
		let parents = runtime.introspectParents(of: type, local: local, all: all)
		return CoreClasses.typeObjects(&runtime, runtime.shownAncestors(parents, of: type))
	}

	// `.^roles`, with `:local`, `:!transitive` and `:mro`, which lists
	// every role once.
	static func howRoles(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = CoreClasses.subject(&runtime, arguments)
		if type != .null, runtime.types.isSubset(type) {
			// A subset composes nothing.
			throw runtime.methodNotFound(runtime.symbols.intern("roles"), arguments[0])
		}
		let local = flag(&runtime, arguments[2], "local")
		let once = flag(&runtime, arguments[2], "mro")
		var transitive = true
		let named = runtime.heap.decont(arguments[2])
		if runtime.heap.isHash(named), !runtime.hashFind(named.ref, "transitive").isAbsent {
			transitive = flag(&runtime, arguments[2], "transitive")
		}
		let shown = try runtime.rolesListed(of: type, local: local, transitive: transitive, repeats: !once)
		return CoreClasses.typeObjects(&runtime, shown)
	}

	// `.^attributes`, with `:local`.
	static func howAttributes(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = CoreClasses.subject(&runtime, arguments)
		let local = flag(&runtime, arguments[2], "local")
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		for entry in runtime.introspectAttributes(of: type, local: local) {
			let object = runtime.makeAttributeObject(declaredBy: entry.owner, index: entry.index)
			runtime.listPush(list, object)
		}
		return list
	}

	// `.^methods`, with `:local` and `:all`.
	static func howMethods(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = CoreClasses.subject(&runtime, arguments)
		if flag(&runtime, arguments[2], "private") {
			// Private methods are no methods this question knows of.
			throw runtime.raise(.adHoc, "Unexpected named argument 'private' passed")
		}
		let local = flag(&runtime, arguments[2], "local")
		let all = flag(&runtime, arguments[2], "all")
		var methods: [Value] = []
		for entry in runtime.introspectMethodNames(of: type, local: local, all: all) {
			let found = runtime.types.ownMethod(entry.name, of: entry.owner)
			if found.kind == .code {
				methods.append(.object(found.code))
			} else if let info = runtime.types.classInfo(entry.owner), let submethod = info.pointee.submethods[entry.name], submethod.kind == .code {
				methods.append(.object(submethod.code))
			}
		}
		// The methods are kept alive by their types.
		return runtime.makeList(methods)
	}

	// `.^can(name)`: the methods a call under the name could reach, the
	// one it would run first. A method written in Swift is no value a
	// program can hold: when such methods are all there is, the answer is
	// `True`.
	static func howCan(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "can", &runtime)
		let text = try runtime.stringify(arguments[2])
		guard let name = runtime.symbols.lookup(text) else {
			return runtime.makeList([])
		}
		let type = CoreClasses.subject(&runtime, arguments)
		var methods: [Value] = []
		var native = false
		for entry in runtime.methodsAnswering(name, in: type) {
			if entry.kind == .code {
				methods.append(.object(entry.code))
			} else {
				native = true
			}
		}
		if methods.isEmpty && native {
			return .bool(true)
		}
		return runtime.makeList(methods)
	}

	// `.^does(type)` and `.HOW.does(object, type)`.
	static func howDoes(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "does", &runtime)
		let type = CoreClasses.subject(&runtime, arguments)
		let wanted = runtime.heap.typeID(of: runtime.heap.decont(arguments[2]))
		guard wanted != .null else {
			return .bool(false)
		}
		if runtime.typeConforms(type, to: wanted) {
			return .bool(true)
		}
		return .bool(try runtime.roleConforms(type, to: wanted))
	}

	// MARK: Methods of an attribute object

	static func attributeField(_ runtime: inout Runtime, _ arguments: Arguments, _ field: Int) throws(Raise) -> Value {
		let invocant = arguments[0]
		// A copy with a role mixed in (`but`) has the attributes of the
		// role behind the fields.
		guard invocant.isObject, Int(runtime.heap.header(of: invocant.ref).fieldCount) >= AttributeObjectLayout.fieldCount else {
			throw runtime.raise(.adHoc, "Cannot look up attributes in an Attribute type object")
		}
		return runtime.heap.field(invocant.ref, field)
	}

	static func attributeName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try attributeField(&runtime, arguments, AttributeObjectLayout.name)
	}

	static func attributeType(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try attributeField(&runtime, arguments, AttributeObjectLayout.type)
	}

	static func attributeHasAccessor(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try attributeField(&runtime, arguments, AttributeObjectLayout.hasAccessor)
	}

	// `package`: the class the attribute lies in. An attribute of a role
	// lies in the class that stands in for the role, and belongs to the
	// body of the role that class took in: the type that stands for that
	// body is the answer then.
	static func attributePackage(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let package = try attributeField(&runtime, arguments, AttributeObjectLayout.package)
		let content = runtime.heap.decont(package)
		guard content.isObject, runtime.heap.header(of: content.ref).isTypeObject else {
			return package
		}
		let type = runtime.heap.typeID(of: content)
		guard let info = runtime.types.classInfo(type), info.pointee.punOf != .null else {
			return package
		}
		let role = info.pointee.punOf
		let place = try runtime.bodyPlace(of: role, takenBy: type)
		guard place > 0 else {
			return package
		}
		let variant = try runtime.roleVariant(of: role, place: place)
		return .object(runtime.types.typeObject(of: variant))
	}

	// Tells whether the invocant is the type object, which has no fields
	// to read.
	static func attributeIsTypeObject(_ runtime: inout Runtime, _ arguments: Arguments) -> Bool {
		let invocant = runtime.heap.decont(arguments[0])
		return invocant.isObject && runtime.heap.header(of: invocant.ref).isTypeObject
	}

	// `Str`: the name; the type object is no text and says so.
	static func attributeStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if attributeIsTypeObject(&runtime, arguments) {
			return try CoreMethods.uninitializedStr(&runtime, arguments[0])
		}
		return try attributeField(&runtime, arguments, AttributeObjectLayout.name)
	}

	// `gist`: the type and the name; the type object shows as any type
	// object does.
	static func attributeGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if attributeIsTypeObject(&runtime, arguments) {
			let full = runtime.typeName(of: runtime.heap.decont(arguments[0]))
			// Names contain no single colon, so splitting on `:` cuts at `::`.
			let short = full.split(separator: ":").last.map(String.init) ?? full
			return runtime.heap.makeStr("(\(short))")
		}
		let name = try attributeField(&runtime, arguments, AttributeObjectLayout.name)
		let type = try attributeField(&runtime, arguments, AttributeObjectLayout.type)
		return runtime.heap.makeStr("\(runtime.typeName(of: type)) \(runtime.heap.string(of: name))")
	}

	// `.raku` of an attribute object: how one is made, without what it
	// describes; the name of the type for the type object.
	static func attributeRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if attributeIsTypeObject(&runtime, arguments) {
			return runtime.heap.makeStr(runtime.typeName(of: runtime.heap.decont(arguments[0])))
		}
		return runtime.heap.makeStr("Attribute.new")
	}

	// `get_value(object)`: what the attribute holds in an object, past
	// any accessor: the container of a `$` attribute, which can be
	// assigned to, the array or the hash of another.
	static func attributeGetValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "get_value", &runtime)
		let place = try CoreMetaObjects.describedAttribute(&runtime, arguments, "get_value")
		return try runtime.attribute(of: runtime.heap.decont(arguments[1]), declaredBy: place.owner, index: place.index)
	}
}

extension Runtime {
	// MARK: Roles

	// Defines a type that no name finds: a parameterization, a mixin, the
	// class that stands in for a role.
	mutating func defineUnnamedType(name: String, parents: [TypeID]) throws(Raise) -> TypeID {
		let id: TypeID
		do {
			id = try types.define(name: name, parents: parents)
		} catch {
			throw fail(.invalidOperand, "The type \(name) cannot be defined")
		}
		// The record exists before its type object does; the root scan
		// copes with the null reference it sees if this allocation
		// collects.
		let object = heap.allocate(type: id, flags: .typeObject)
		types.setTypeObject(object, of: id)
		return id
	}

	/// Declares a role: a type that classes do. Bodies are added with
	/// ``addRoleCandidate(_:to:)`` when the program runs.
	///
	/// - Parameters:
	///   - name: The name of the role.
	///   - isFoundByName: False for a role no lookup by name may give; see
	///     ``declareClass(name:parents:isFoundByName:)``.
	/// - Returns: The type; its linearization is the role, `Any`, `Mu`.
	public mutating func declareRole(name: String, isFoundByName: Bool = true) -> TypeID {
		guard let type = try? defineType(name: name, parents: [.any], isFoundByName: isFoundByName) else {
			fatalError("RakuKit: the role \(name) cannot be defined")
		}
		types.makeRole(type, group: type)
		return type
	}

	/// The dispatcher that holds the bodies of a role, made if need be.
	///
	/// - Parameter role: A role or a parameterization of one.
	/// - Returns: The dispatcher of the role's group, which keeps it
	///   alive; ``Value/absent`` for a type that is not a role.
	public mutating func roleDispatcher(of role: TypeID) -> Value {
		let group = types.roleGroup(of: role)
		guard group != .null, let info = types.roleInfo(group) else {
			return .absent
		}
		if info.pointee.dispatcher.isNull {
			let dispatcher = makeDispatcher(name: types.name(of: group))
			info.pointee.dispatcher = dispatcher.ref
		}
		return .object(info.pointee.dispatcher)
	}

	/// Tells whether a role has been given a body yet
	/// (``addRoleCandidate(_:to:)``); false for a type that is not a role.
	public func roleHasBodies(_ role: TypeID) -> Bool {
		let group = types.roleGroup(of: role)
		guard group != .null, let info = types.roleInfo(group), !info.pointee.dispatcher.isNull else {
			return false
		}
		let candidates = heap.field(info.pointee.dispatcher, DispatcherLayout.candidates)
		return heap.isList(candidates) && heap.listCount(candidates.ref) > 0
	}

	/// Adds a body to a role.
	///
	/// - Parameters:
	///   - body: A closure or a code object that takes the class the role
	///     is composed into, then the parameters of the role.
	///   - role: A role declared with ``declareRole(name:)``.
	/// - Throws: ``Raise`` when `role` is not one or `body` is not code.
	public mutating func addRoleCandidate(_ body: Value, to role: TypeID) throws(Raise) {
		let dispatcher = roleDispatcher(of: role)
		guard dispatcher.isObject else {
			throw fail(.invalidOperand, "A body can only be added to a role")
		}
		// The scope around a declaration may be entered again, in a loop or
		// in a routine that is called twice, and then hands over the same
		// body closed over the new scope. It takes the place of the one
		// from the entry before: two bodies with one signature would leave
		// no way to choose between them.
		let fresh = heap.decont(body)
		let candidates = heap.field(dispatcher.ref, DispatcherLayout.candidates)
		if heap.isInvocable(fresh), heap.isList(candidates) {
			let code = heap.codeObject(of: fresh.ref)
			var index = 0
			while index < heap.listCount(candidates.ref) {
				let earlier = heap.listSlot(candidates.ref, Int64(index))
				if heap.isInvocable(earlier), heap.codeObject(of: earlier.ref) == code {
					setListSlot(candidates.ref, index, fresh)
					// Both tables describe the old set.
					heap.setField(dispatcher.ref, DispatcherLayout.order, .absent)
					heap.setField(dispatcher.ref, DispatcherLayout.cache, .absent)
					if heap.isClosure(fresh), heap.captureCount(ofClosure: fresh.ref) > 0, earlier != fresh {
						// The new body sees other variables than the old
						// one did: a class made of the role from here on
						// is another class.
						forgetClassesMade(of: role)
					}
					return
				}
				index += 1
			}
		}
		// The role keeps the dispatcher alive.
		try addCandidate(body, to: dispatcher)
		// The parents the role was declared with may have been classes
		// still without their own parents then; by the time a body is
		// handed over every class of the unit is declared.
		let group = types.roleGroup(of: role)
		let parents = roleParents(of: group)
		if !parents.isEmpty {
			passFor(parents: parents, group)
		}
	}

	// A body of a role was given again, closed over a scope entered anew.
	// The classes remembered for the role (what it is mixed into, and
	// what stands in for it when it is used as a class) were made with the
	// old body and stay what they are for the objects that have them;
	// whoever asks next gets a class made with the new one. A role whose
	// body closes over nothing never comes here, and keeps its classes.
	@inline(never)
	mutating func forgetClassesMade(of role: TypeID) {
		let group = types.roleGroup(of: role)
		guard group != .null, let info = types.roleInfo(group) else {
			return
		}
		// What a mixin of several roles is remembered under names every
		// role with its generation, so one remembered under another role
		// is not found again either.
		info.pointee.bodyGeneration &+= 1
		info.pointee.mixins.removeAll()
		info.pointee.pun = .null
		for parameterization in info.pointee.parameterizations.values {
			if let made = types.roleInfo(parameterization) {
				made.pointee.mixins.removeAll()
				made.pointee.pun = .null
			}
		}
	}

	// What tells two arguments of a role apart: a type by itself, a
	// number, a string or a truth value by what it is, any other object by
	// being that object.
	func parameterKey(_ argument: Value) -> String {
		if argument.isObject && heap.header(of: argument.ref).isTypeObject {
			return "T\(heap.typeID(of: argument).raw)"
		}
		if argument.isInt {
			return "I\(argument.intValue)"
		}
		if argument.isBool {
			return "B\(argument.boolValue)"
		}
		if argument.isNum {
			return "N\(argument.numValue.bitPattern)"
		}
		if heap.isStr(argument) {
			return "S\(heap.string(of: argument).count):\(heap.string(of: argument))"
		}
		if heap.isRational(argument) {
			// A rational is told by its value like any number, as long
			// as both of its parts are small; a larger one is told by
			// being that object.
			let numerator = heap.numerator(of: argument)
			let denominator = heap.denominator(of: argument)
			if numerator.isInt && denominator.isInt {
				return "R\(heap.isFatRational(argument) ? "F" : "")\(numerator.intValue)/\(denominator.intValue)"
			}
		}
		return "O\(argument.holdsReference ? Int(argument.ref.index) : 0)"
	}

	/// A role with arguments: `R[Int]`. The same role with the same
	/// arguments is the same type every time.
	///
	/// - Parameters:
	///   - role: A role declared with ``declareRole(name:)``.
	///   - arguments: The arguments, without containers, in rooted memory.
	///   - named: The arguments given by name (`R[:a(1)]`), the same way.
	///     They tell one parameterization from another as the others do,
	///     in whichever order they are written, and are not part of its
	///     name. Only a role takes any.
	/// - Returns: The parameterization. It passes for `role`, and is named
	///   after it with the types of the arguments in brackets.
	/// - Throws: ``Raise`` of class `X::NotParametric` when `role` is not a
	///   role.
	public mutating func parameterizeRole(
		_ role: TypeID, _ arguments: [Value], named: [(name: String, value: Value)] = []
	) throws(Raise) -> TypeID {
		guard let info = types.roleInfo(role), info.pointee.group == role else {
			// `Array[T]`, `Hash[T]`: no roles, but types with one
			// argument, the type of the elements.
			if role == .array || role == .hash, arguments.count == 1, arguments[0].isObject {
				if heap.header(of: arguments[0].ref).isTypeObject {
					return try parameterizedContainerType(role, element: heap.typeID(of: arguments[0]))
				}
				// `Array[Str:D]`: a type narrowed to instances or to type
				// objects is a value that holds the type.
				if let narrowed = findType(named: Runtime.definiteTypeName), heap.typeID(of: arguments[0]) == narrowed {
					let element = heap.field(arguments[0].ref, DefiniteTypeLayout.type)
					let wantsDefined = heap.field(arguments[0].ref, DefiniteTypeLayout.wantsDefined).intValue != 0
					if element.isObject, heap.header(of: element.ref).isTypeObject {
						return try parameterizedContainerType(
							role, element: heap.typeID(of: element), definedness: wantsDefined ? .defined : .undefined)
					}
				}
			}
			if role == .hash, arguments.count == 2, let values = containerArgument(arguments[0]),
				let keys = containerArgument(arguments[1])
			{
				// `Hash[Value, Key]`: the type of the hashes that keep
				// their keys as objects of the second type. Its method
				// `new` finds the type of the keys under the type.
				let made = objectHashType(named: "Hash[\(values.name),\(keys.name)]")
				if made != .hash {
					objectHashKeyTypes[made.raw] = keys.type
					// The type of the values, which a binding to `my T %h`
					// is checked against.
					containerElementTypes[made.raw] = values.type
				}
				return made
			}
			if arguments.count == 1, arguments[0].isObject, heap.header(of: arguments[0].ref).isTypeObject, takesKeyType(role) {
				// `Bag[Str]`: a class that takes the type of its keys.
				return try parameterizedKeyedType(role, key: heap.typeID(of: arguments[0]))
			}
			if arguments.count == 1, takesReturnType(role), arguments[0].isObject {
				// `Callable[Int]`, `Callable[Int:D]`: code that says it
				// returns the type.
				let returned = CoreLateTypes.parts(&self, arguments[0])
				if returned.type != .null, heap.header(of: arguments[0].ref).isTypeObject || returned.definedness != .any {
					return try parameterizedPositionalType(role, element: returned.type, definedness: returned.definedness)
				}
			}
			if arguments.count == 1, takesElementType(role), arguments[0].isObject, heap.header(of: arguments[0].ref).isTypeObject {
				// `Positional[Int]`: what is positional with elements of
				// the type.
				return try parameterizedPositionalType(role, element: heap.typeID(of: arguments[0]))
			}
			if arguments.count == 1, takesElementType(role), arguments[0].isObject,
				let narrowed = findType(named: Runtime.definiteTypeName), heap.typeID(of: arguments[0]) == narrowed
			{
				// `Positional[Str:D]`: a type narrowed to instances or to
				// type objects is a value that holds the type.
				let element = heap.field(arguments[0].ref, DefiniteTypeLayout.type)
				let wantsDefined = heap.field(arguments[0].ref, DefiniteTypeLayout.wantsDefined).intValue != 0
				if element.isObject, heap.header(of: element.ref).isTypeObject {
					return try parameterizedPositionalType(
						role, element: heap.typeID(of: element), definedness: wantsDefined ? .defined : .undefined)
				}
			}
			if arguments.count == 1, takesValueType(role), arguments[0].isObject, heap.header(of: arguments[0].ref).isTypeObject {
				// `Associative[Int]`: what is associative with values of
				// the type; kept in the table of `Positional[T]`.
				return try parameterizedPositionalType(role, element: heap.typeID(of: arguments[0]))
			}
			if arguments.count == 2, takesValueType(role), let companion = builtinRoleCompanion(of: role) {
				// `Associative[Value, Key]`: the role that brings the
				// methods, with both arguments.
				return try parameterizeRole(companion, arguments)
			}
			if arguments.count == 1, arguments[0].isObject, heap.header(of: arguments[0].ref).isTypeObject,
				types.classInfo(role) != nil, types.isSubtype(role, of: .array) || types.isSubtype(role, of: .hash)
			{
				// `A[Int]` for `class A is Array`, and the same for a
				// class that is a `Hash`: a class of its own under `A`
				// that holds its elements to the type, as `Array[Int]`
				// is one under `Array`.
				return try parameterizedContainerType(role, element: heap.typeID(of: arguments[0]))
			}
			if arguments.count == 2, types.classInfo(role) != nil, types.isSubtype(role, of: .hash),
				let values = containerArgument(arguments[0]), let keys = containerArgument(arguments[1])
			{
				// `H[Value, Key]` for `class H is Hash`: a class under `H`
				// whose hashes keep their keys as objects of the second
				// type. The constructor `H` inherits finds the type of
				// the keys under the class.
				return try parameterizedObjectHashType(role, values: values, keys: keys)
			}
			if arguments.count == 1, isNativeArrayBase(role) {
				// `array[int]`: the library keeps one type for each native
				// element type.
				return try nativeArrayType(element: arguments[0])
			}
			throw raise(.notParametric, "\(types.name(of: role)) cannot be parameterized")
		}
		if arguments.isEmpty && named.isEmpty {
			// `R[]` is the role as declared.
			return role
		}
		var key = ""
		for argument in arguments {
			key += parameterKey(argument) + ";"
		}
		// A name given twice keeps its last value, as in a call.
		var byName: [(name: String, value: Value)] = []
		for given in named {
			byName.removeAll { $0.name == given.name }
			byName.append(given)
		}
		byName.sort { $0.name < $1.name }
		for given in byName {
			key += ":\(given.name.count):\(given.name)=" + parameterKey(given.value) + ";"
		}
		if let existing = info.pointee.parameterizations[key] {
			return existing
		}
		// The name is worked out only for a role made now: asking for it
		// costs a copy of the runtime, which a role found again need not
		// pay.
		var shown: [String] = []
		for argument in arguments {
			shown.append(typeName(of: argument))
		}
		// Arguments given by name alone leave the name of the role as it
		// is.
		let name = shown.isEmpty && !byName.isEmpty ? types.name(of: role) : "\(types.name(of: role))[\(shown.joined(separator: ","))]"
		let made = try defineUnnamedType(name: name, parents: [.any])
		types.makeRole(made, group: role)
		// From here on the new role keeps the arguments alive.
		types.roleInfo(made)?.pointee.arguments = arguments
		for given in byName {
			let symbol = symbols.intern(given.name)
			types.roleInfo(made)?.pointee.namedArguments.append(given.value)
			types.roleInfo(made)?.pointee.argumentNames.append(symbol)
		}
		if info.pointee.parents.isEmpty {
			types.addConformance([role], to: made)
		} else {
			// The role as declared passes for the parents of its body
			// without parameters; this one passes for the parents of the
			// body that takes its arguments, which may be others.
			types.appendConformance(role, to: made)
			for done in types.conformances(of: role) where !isBroughtByParent(done, of: role) {
				types.appendConformance(done, to: made)
			}
			passFor(parents: roleParents(of: made), made)
		}
		info.pointee.parameterizations[key] = made
		return made
	}

	// Whether a role passes for a type only because a class one of its
	// bodies inherits from is, inherits from or does that type.
	func isBroughtByParent(_ type: TypeID, of role: TypeID) -> Bool {
		guard let info = types.roleInfo(types.roleGroup(of: role)) else {
			return false
		}
		for parent in info.pointee.parents where types.isSubtype(parent, of: type) {
			return true
		}
		return false
	}

	// MARK: Roles as subtypes of roles

	// Whether a type passes for a role with arguments because it does the
	// same role with arguments that are narrower: `R[B]` where `R[A]` is
	// asked for and `B` is an `A`. A type as an argument is compared as a
	// type, anything else has to be the same value. Asked only where the
	// type tables have said no.
	@inline(never)
	func conformsByArguments(_ type: TypeID, to wanted: TypeID) -> Bool {
		guard let asked = types.roleInfo(wanted), asked.pointee.group != wanted, !asked.pointee.arguments.isEmpty else {
			return false
		}
		let group = asked.pointee.group
		var candidates = [type]
		candidates.append(contentsOf: types.conformances(of: type))
		for candidate in candidates where candidate != wanted {
			guard let done = types.roleInfo(candidate), done.pointee.group == group, candidate != group,
				done.pointee.arguments.count == asked.pointee.arguments.count
			else {
				continue
			}
			var position = 0
			var fits = true
			while fits && position < done.pointee.arguments.count {
				fits = argumentConforms(done.pointee.arguments[position], to: asked.pointee.arguments[position])
				position += 1
			}
			if fits {
				return true
			}
		}
		return false
	}

	// One argument of a role against the argument asked for in its place.
	func argumentConforms(_ given: Value, to asked: Value) -> Bool {
		let givenIsType = given.isObject && heap.header(of: given.ref).isTypeObject
		let askedIsType = asked.isObject && heap.header(of: asked.ref).isTypeObject
		if askedIsType {
			// A value given where a type is asked for is asked as a
			// smartmatch would: whether it is of the type.
			let wanted = heap.typeID(of: asked)
			let own = heap.typeID(of: given)
			return wanted == .mu || own != .null && typeConforms(own, to: wanted)
		}
		guard !givenIsType else {
			return false
		}
		// Two numbers are asked the way a smartmatch asks them: by
		// their value, whatever kind of number each is.
		if let left = plainNumber(given), let right = plainNumber(asked) {
			return left == right
		}
		return parameterKey(given) == parameterKey(asked)
	}

	// The value of an argument of a role that is a small integer, a
	// floating-point number or a rational with small parts; nil for
	// everything else, which is compared by its key.
	func plainNumber(_ argument: Value) -> Double? {
		if argument.isInt {
			return Double(argument.intValue)
		}
		if argument.isNum {
			return argument.numValue
		}
		if heap.isRational(argument) {
			let numerator = heap.numerator(of: argument)
			let denominator = heap.denominator(of: argument)
			if numerator.isInt && denominator.isInt && denominator.intValue != 0 {
				return Double(numerator.intValue) / Double(denominator.intValue)
			}
		}
		return nil
	}

	/// Tells whether the type object of a role with arguments passes for
	/// a type because of what the body of the role gives a class: the
	/// roles the body does with the arguments in place (`role R[::T] does
	/// Q[T]`), the parents it names. The type tables know neither until
	/// the body has run; here it runs once, for the class that stands in
	/// for the role, and that class answers.
	///
	/// What asks whether a value is of a type, and finds a role with
	/// arguments on the left that the type tables refuse, asks this next.
	/// A role whose body cannot run for such a class (it asks for methods
	/// nobody gives) passes for nothing more than the tables say.
	///
	/// A body that cannot run for the class that stands in for the role
	/// means no; passed on are the failures that are no answer
	/// about the types: calls nested too deep, a `take` on its way to its
	/// `gather`, and arguments no body of the role takes, which is an
	/// error wherever the role with these arguments is first put to use.
	///
	/// - Parameters:
	///   - role: Any type; only a role with arguments can pass.
	///   - wanted: The type asked for.
	///   - value: The value the question is about, when there is one; it
	///     lies in rooted memory. Only a type made by
	///     `Metamodel::Primitives.create_type` is told it; without one
	///     such a type is asked about the type object of `role`.
	/// - Throws: ``Raise`` for the failures named above, and what the
	///   metaobject of a type made by `create_type` throws when asked.
	@inline(never)
	public mutating func roleConforms(_ role: TypeID, to wanted: TypeID, of value: Value = .absent) throws(Raise) -> Bool {
		if types.hasPrimitiveMark(role) || types.hasPrimitiveMark(wanted) {
			// A type with a metaobject of the program's own on either
			// side: the metaobject answers.
			return try primitiveConforms(role, to: wanted, of: value)
		}
		guard let info = types.roleInfo(role), info.pointee.group != role, role != wanted else {
			return false
		}
		if info.pointee.pun != .null, let made = types.classInfo(info.pointee.pun), made.pointee.isComposed {
			return typeConforms(info.pointee.pun, to: wanted)
		}
		do {
			let pun = try composedPun(of: role)
			return typeConforms(pun, to: wanted)
		} catch {
			if exhaustionIsPending || isTakePending || pendingFault?.typeName == ExceptionName.roleNoSuchCandidate.name {
				// The failure stays the pending one.
				throw Raise()
			}
			clearPendingFailure()
			return false
		}
	}

	// What an argument of `Hash[Value, Key]` names: a type object, or a
	// type narrowed to instances or to type objects (`Str:D`), which is a
	// value that holds the type. Nil for anything else.
	func containerArgument(_ argument: Value) -> (name: String, type: TypeID)? {
		guard argument.isObject else {
			return nil
		}
		if heap.header(of: argument.ref).isTypeObject {
			let type = heap.typeID(of: argument)
			return (types.name(of: type), type)
		}
		guard let narrowed = findType(named: Runtime.definiteTypeName), heap.typeID(of: argument) == narrowed else {
			return nil
		}
		let held = heap.field(argument.ref, DefiniteTypeLayout.type)
		guard held.isObject, heap.header(of: held.ref).isTypeObject else {
			return nil
		}
		let type = heap.typeID(of: held)
		let wantsDefined = heap.field(argument.ref, DefiniteTypeLayout.wantsDefined).intValue != 0
		return (types.name(of: type) + (wantsDefined ? ":D" : ":U"), type)
	}

	/// The arguments of a parameterization given by position; empty for a
	/// role without.
	public func roleArguments(of role: TypeID) -> [Value] {
		types.roleInfo(role)?.pointee.arguments ?? []
	}

	/// The arguments of a parameterization given by name (`R[:a(1)]`), in
	/// the order of the names; empty for a role without.
	public func namedRoleArguments(of role: TypeID) -> [(name: String, value: Value)] {
		guard let info = types.roleInfo(role), !info.pointee.namedArguments.isEmpty else {
			return []
		}
		var result: [(name: String, value: Value)] = []
		var index = 0
		while index < info.pointee.namedArguments.count && index < info.pointee.argumentNames.count {
			result.append((name: symbols.name(of: info.pointee.argumentNames[index]), value: info.pointee.namedArguments[index]))
			index += 1
		}
		return result
	}

	// The failure of composing something that is not a role.
	mutating func notComposable(_ value: Value, into type: TypeID) -> Raise {
		raise(
			.notComposable,
			"\(typeName(of: heap.decont(value))) is not composable, so \(types.name(of: type)) cannot compose it"
		)
	}

	/// Starts the composition of a role into a class: the class passes
	/// for the role from now on, and what is returned is the code that
	/// gives the class what the role brings.
	///
	/// - Parameters:
	///   - role: A role or a parameterization.
	///   - type: A class.
	///   - isDirect: Whether the class itself asks for the role; false
	///     when a role being composed into the class does.
	/// - Returns: The dispatcher to call with the type object of the
	///   class and then the arguments of the role; ``Value/absent`` when
	///   the class has composed this very role before, and for one of the
	///   built-in roles that stand in as types, which bring nothing.
	/// - Throws: ``Raise`` of class `X::Composition::NotComposable` when
	///   `role` is not a role, and of class
	///   `X::Role::Parametric::NoSuchCandidate` when no body of the role
	///   takes its arguments.
	public mutating func beginComposition(of role: TypeID, into type: TypeID, isDirect: Bool = true) throws(Raise) -> Value {
		if isBuiltinRole(role) {
			// One of the built-in roles that stand in as types: the class
			// passes for it. The role is not listed among the roles of
			// the class, which holds only what the type tables know as a
			// role; its methods, when it has any, come with the role of
			// the prelude that is its companion.
			guard types.classInfo(type) != nil else {
				throw fail(.invalidOperand, "A role can only be composed into a class")
			}
			declareBuiltinRole(role, doneBy: type)
			if let companion = builtinRoleCompanion(of: role) {
				return try beginComposition(of: companion, into: type, isDirect: isDirect)
			}
			return .absent
		}
		if containerElementTypes[role.raw] != nil, let base = types.parents(of: role).first, isBuiltinRole(base) {
			// Such a role written with its argument and without a role of
			// the prelude behind it (`does Positional[Int]`): the class
			// passes for the role, and for the role with that argument.
			guard types.classInfo(type) != nil else {
				throw fail(.invalidOperand, "A role can only be composed into a class")
			}
			declareBuiltinRole(base, doneBy: type)
			types.addConformance([role], to: type)
			return .absent
		}
		guard types.isRole(role) else {
			throw raise(.notComposable, "\(types.name(of: role)) is not composable, so \(types.name(of: type)) cannot compose it")
		}
		guard let info = types.classInfo(type) else {
			throw fail(.invalidOperand, "A role can only be composed into a class")
		}
		if isDirect {
			// The class asks itself: no body of a role is running for it.
			info.pointee.composing = []
		} else if let asker = info.pointee.composing.last, asker != role,
			!info.pointee.roleAskers.contains(where: { $0.role == role && $0.asker == asker })
		{
			// Remembered also for a role the class has composed before:
			// the role that asks does it all the same.
			info.pointee.roleAskers.append((role: role, asker: asker))
		}
		if info.pointee.composedRoles.contains(role) {
			return .absent
		}
		let dispatcher = roleDispatcher(of: role)
		var arguments: [Value] = [.object(types.typeObject(of: type))]
		arguments.append(contentsOf: roleArguments(of: role))
		let plan = try dispatchPlan(dispatcher, arguments, named: namedRoleArguments(of: role))
		if plan.candidates.isEmpty {
			let group = types.roleGroup(of: role)
			var shown: [String] = []
			for argument in arguments.dropFirst() {
				let isTypeObject = argument.isObject && heap.header(of: argument.ref).isTypeObject
				shown.append(typeName(of: argument) + (isTypeObject ? ":U" : ":D"))
			}
			var message = "No appropriate parametric role variant available for '\(types.name(of: group))':\n"
			message += "    Cannot resolve caller \(types.name(of: group))(\(shown.isEmpty ? "..." : shown.joined(separator: ", "))); none of these signatures matches:"
			for candidate in candidates(of: dispatcher) {
				message += "\n        " + describeSignature(candidate.ref)
			}
			throw raise(.roleNoSuchCandidate, message)
		}
		// The classes the role was declared to inherit from become parents
		// of the class, unless they are already.
		try adoptParents(of: role, into: type)
		info.pointee.composedRoles.append(role)
		// The body runs next, and says when it has ended
		// (`CoreRoles.setMemberRole`).
		info.pointee.composing.append(role)
		if isDirect {
			info.pointee.roles.append(role)
		}
		noteLateMember(.role, number: role.raw, in: type)
		// The arguments a body takes behind `;;` choose no body and are
		// no part of what the class passes for: it passes for the role
		// with the arguments in front of them.
		let ordering = orderingArgumentCount(ofBody: plan.candidates[0], of: dispatcher)
		let isCut = ordering < arguments.count - 1 && types.roleGroup(of: role) != role
		if !isCut {
			types.addConformance([role], to: type)
		}
		if info.pointee.isComposed {
			// The class was complete: its instances pass for the role
			// from now on, which a choice a dispatcher remembers by the
			// types of the arguments may depend on.
			forgetDispatcherChoices()
		}
		// Last: this may make a type, which may move the records
		// `info` points into. The dispatcher is kept alive by the role.
		try passForWrittenBuiltinRole(role, type)
		if isCut {
			let group = types.roleGroup(of: role)
			let shorter = try ordering == 0 ? group : parameterizeRole(group, Array(arguments[1...ordering]))
			types.addConformance([shorter], to: type)
		}
		return dispatcher
	}

	// How many of the arguments of a role one of its bodies is chosen
	// by: its positional parameters in front of `;;`, without the class
	// that leads them. `place` counts the bodies from 0.
	func orderingArgumentCount(ofBody place: Int, of dispatcher: Value) -> Int {
		let list = heap.field(dispatcher.ref, DispatcherLayout.candidates)
		guard heap.isList(list), place >= 0, place < heap.listCount(list.ref) else {
			return Int.max
		}
		let body = heap.listSlot(list.ref, Int64(place))
		guard heap.isInvocable(body) else {
			return Int.max
		}
		let info = heap.codePayload(heap.codeObject(of: body.ref))
		var count = 0
		var hasRest = false
		for parameter in info.pointee.owner.parameters {
			if parameter.kind == .positional, parameter.isMultiInvocant {
				count += 1
			}
			if parameter.kind == .slurpyPositional || parameter.kind == .capture {
				hasRest = true
			}
		}
		// A body that takes whatever is left is chosen by all of it.
		return hasRest ? Int.max : max(0, count - 1)
	}

	// A class that composes the role of the prelude that brings the
	// methods of a built-in role, written with one argument that is a
	// type (`does Positional[Int]`), passes for the built-in role with
	// that argument as well: the type a parameter, a variable and a
	// smartmatch name as `Positional[Int]`. Nothing is done for any other
	// role.
	@inline(never)
	mutating func passForWrittenBuiltinRole(_ role: TypeID, _ type: TypeID) throws(Raise) {
		let group = types.roleGroup(of: role)
		guard group != .null, group != role else {
			return
		}
		let arguments = roleArguments(of: role)
		guard arguments.count == 1, arguments[0].isObject, heap.header(of: arguments[0].ref).isTypeObject,
			let builtin = builtinRole(ofCompanion: group),
			takesElementType(builtin) || takesReturnType(builtin) || takesValueType(builtin)
		else {
			return
		}
		// The argument is kept alive by the role.
		let written = try parameterizeRole(builtin, arguments)
		types.addConformance([written], to: type)
	}

	/// Declares an attribute a role brings to a class.
	///
	/// - Parameters:
	///   - declaration: The attribute.
	///   - role: The role whose body declares it.
	///   - type: The class the role is being composed into.
	/// - Returns: The key of the attribute in the class. Declared again by
	///   the same role, the attribute keeps its key.
	/// - Throws: ``Raise`` of class `X::Role::Attribute::Exists` when the
	///   class declares an attribute of the name itself, and of class
	///   `X::Role::Attribute::Conflicts` when another role has brought one.
	public mutating func declareRoleAttribute(_ declaration: AttributeDeclaration, from role: TypeID, in type: TypeID) throws(Raise) -> Int64 {
		guard let info = types.classInfo(type) else {
			throw fail(.invalidOperand, "An attribute can only be declared in a class")
		}
		if let existing = types.attributeIndex(named: declaration.name, sigil: declaration.sigil, in: type) {
			let source = info.pointee.attributes[existing].sourceRole
			if source == role {
				return Runtime.attributeKey(declaredBy: type, index: existing)
			}
			if source == .null {
				throw raise(
					.roleAttributeExists,
					"Attribute '\(declaration.variableName)' already exists in the class '\(types.name(of: type))', but a role also wishes to compose it"
				)
			}
			throw raise(
				.roleAttributeConflicts,
				"Attribute '\(declaration.variableName)' conflicts in role '\(types.name(of: role))' composition: declared in both '\(types.name(of: role))' and '\(types.name(of: source))'"
			)
		}
		guard let index = declareAttribute(declaration, in: type) else {
			throw fail(.invalidOperand, "The attribute '\(declaration.variableName)' cannot be declared")
		}
		info.pointee.attributes[index].sourceRole = role
		return Runtime.attributeKey(declaredBy: type, index: index)
	}

	/// The method a call that names a type finds: `$o.Type::name`.
	///
	/// - Parameters:
	///   - name: The method name.
	///   - qualifier: A class the invocant inherits from, or a role
	///     composed into such a class (a role names every parameterization
	///     of itself as well).
	///   - invocant: The invocant.
	/// - Returns: The code of the method, kept alive by its class: for a
	///   class, what a method call on that class finds, its submethods
	///   included; for a role, the method the role brought, also where
	///   the class has replaced it since.
	/// - Throws: ``Raise`` when the invocant does not pass for the type,
	///   when there is no such method, and for a method written in Swift.
	///
	/// A role is looked for in the class the call is written in first
	/// (`caller`: that class, or the class the role around the call was
	/// composed into), when that class does the role, and in the type of
	/// the invocant otherwise. In a class the search goes: the role
	/// itself among the roles composed directly; a parameterization of
	/// it among them, which has to be the only one; the roles those
	/// roles do; then the parents of the class, in their order.
	///
	/// A call written in the body of a role (`callerRole`, the role by its
	/// name) looks before all that among the roles its own role does, as
	/// that role was composed into `caller`: the role itself, then a
	/// parameterization of it, which again has to be the only one.
	public mutating func qualifiedMethod(
		named name: String,
		of written: TypeID,
		on invocant: Value,
		from caller: TypeID? = nil,
		inRole callerRole: TypeID? = nil
	) throws(Raise) -> Value {
		let subject = heap.decont(invocant)
		let type = heap.typeID(of: subject)
		// One of the built-in roles that stand in as types names the role
		// that brought its methods, for an invocant that composed it. The
		// table is asked here first: nearly no qualifier is such a role,
		// and the question behind it is not a cheap one.
		var qualifier = written
		if types.isSubset(qualifier) {
			// A subset has no methods of its own: it names those of the
			// type it narrows.
			qualifier = types.subsetBase(of: qualifier)
		}
		if type != .null, builtinRoles[written.raw] != nil, let companion = builtinRoleCompanion(of: written),
			types.isSubtype(type, of: companion)
		{
			qualifier = companion
		}
		guard type != .null, types.isSubtype(type, of: qualifier) else {
			if type != .null, let method = methodOfBuiltinRole(qualifier, named: name, on: type) {
				return method
			}
			throw invalidQualifier(name, qualifier, subject)
		}
		// Also a name no method has: a `FALLBACK` answers for it.
		let symbol = symbols.intern(name)
		if types.isRole(qualifier) {
			var start = type
			if let caller, caller != .null, types.isSubtype(caller, of: qualifier), types.isSubtype(type, of: caller) {
				start = caller
			} else if types.isRole(type) {
				// The role itself as the invocant: its methods are those
				// of the class that stands in for it.
				start = try composedPun(of: type)
			}
			var found: (owner: TypeID, role: TypeID)? = nil
			if let callerRole, callerRole != .null, start == caller {
				found = try concretization(of: qualifier, askedBy: callerRole, in: start)
			}
			if found == nil {
				found = try concretization(of: qualifier, in: start, depth: 0)
			}
			// A type the invocant has, but without such a method, fails
			// the same way as a type it has not.
			guard let found, let method = try roleMethodOrInherited(symbol, named: name, broughtBy: found.role, to: found.owner) else {
				throw invalidQualifier(name, qualifier, subject)
			}
			return method
		}
		var entry = types.findMethod(symbol, in: qualifier)
		if !entry.isPresent, builtinRoles[qualifier.raw] != nil {
			// A built-in role that stands in as a type has no methods of
			// its own here: what it brings is what the type of the
			// invocant, which does it, has under the name.
			entry = types.findMethod(symbol, in: type)
			if entry.kind == .code {
				return .object(entry.code)
			}
		}
		guard entry.kind == .code else {
			if entry.kind == .native {
				// A method written in Swift: code that hands the invocant
				// and the arguments on to it.
				guard let callable = callableValue(of: entry.native, named: name, ofMethod: true) else {
					throw raise(.notYetImplemented, "The built-in method '\(name)' called by a qualified name not yet implemented. Sorry.")
				}
				return callable
			}
			if let answer = try answerForMissing(symbol, in: qualifier, on: subject) {
				return answer
			}
			throw invalidQualifier(name, qualifier, subject)
		}
		return qualifiedCallee(.object(entry.code), of: qualifier, on: type)
	}

	// The method one of the built-in roles that stand in as types brings to
	// a built-in type that does it (`@a.Positional::of`, `5.Real::Num`): what
	// the type has under the name, when the name is one of the role's own.
	// Nil for any other name, for a type that does not do the role, and for
	// a method a class of the program declares, which is not the role's.
	@inline(never)
	mutating func methodOfBuiltinRole(_ role: TypeID, named name: String, on type: TypeID) -> Value? {
		guard let builtin = builtinRoles[role.raw], Runtime.builtinRole(builtin, brings: name), typeConforms(type, to: role),
			let symbol = symbols.lookup(name)
		else {
			return nil
		}
		let entry = types.findMethod(symbol, in: type)
		guard entry.isPresent, !types.isClass(entry.owner) else {
			return nil
		}
		if entry.kind == .code {
			return .object(entry.code)
		}
		return callableValue(of: entry.native, named: name, ofMethod: true)
	}

	// Whether a method of a built-in type is one a built-in role brings: the
	// methods every object has, and those the type declares beside its
	// roles, are not reached through the name of the role.
	static func builtinRole(_ role: BuiltinRole, brings name: String) -> Bool {
		switch role {
		case .positional:
			return name == "of"
		case .associative:
			return name == "of" || name == "keyof"
		case .callable:
			return name == "of" || name == "returns"
		case .iterable:
			return name == "flat" || name == "lazy" || name == "hyper" || name == "race"
		case .stringy:
			return false
		case .numeric:
			return numericRoleMethods.contains(name)
		case .real:
			return numericRoleMethods.contains(name) || realRoleMethods.contains(name)
		case .rational:
			return numericRoleMethods.contains(name) || realRoleMethods.contains(name) || rationalRoleMethods.contains(name)
		}
	}

	static let numericRoleMethods: Set<String> = ["FatRat", "exp", "log", "log10", "log2", "pred", "succ", "roots"]
	static let realRoleMethods: Set<String> = [
		"Bridge", "Complex", "Int", "Num", "Rat", "abs", "base", "ceiling", "cis", "conj", "floor", "isNaN", "polymod",
		"rand", "round", "sign", "truncate", "unpolar", "sin", "cos", "tan", "sec", "cosec", "cotan", "asin", "acos",
		"atan", "atan2", "asec", "acosec", "acotan", "sinh", "cosh", "tanh", "sech", "cosech", "cotanh", "asinh",
		"acosh", "atanh", "asech", "acosech", "acotanh",
	]
	static let rationalRoleMethods: Set<String> = ["Range", "base-repeating", "is-prime", "narrow", "norm", "nude"]

	// The class that stands in for a role, with the role composed into
	// it: a call that names the role on the role itself can be the first
	// use of that class, before any code the compiler wrote has composed
	// it. The body of the role runs here then.
	@inline(never)
	mutating func composedPun(of role: TypeID) throws(Raise) -> TypeID {
		let pun = try punType(of: role)
		guard let info = types.classInfo(pun), !info.pointee.isComposed else {
			return pun
		}
		try requireNativeStack()
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let body = heap.keep(try beginComposition(of: role, into: pun))
		if !body.isAbsent {
			// The arguments of the role are kept alive by the role.
			var arguments: [Value] = [.object(types.typeObject(of: pun))]
			arguments.append(contentsOf: roleArguments(of: role))
			_ = try call(body, arguments, named: namedRoleArguments(of: role))
		}
		if let info = types.classInfo(pun), !info.pointee.isComposed {
			composeClass(pun)
		}
		return pun
	}

	// Refuses a role used as a class while it asks for a method nothing
	// gives: the class that stands in for it has no body that could have
	// the method. A method the role itself or a role it does gives, an
	// attribute of the name, and a method a parent of the class has
	// (those every object inherits included) meet the demand. Asked every
	// time the role is used so, also when the class exists already: what
	// only asks about the role (its metaobject, a type check) makes the
	// class without this question.
	@inline(never)
	mutating func refuseUnmetRequirements(of role: TypeID) throws(Raise) {
		guard let info = types.roleInfo(types.roleGroup(of: role)), let facts = info.pointee.facts, !facts.required.isEmpty else {
			return
		}
		let brought = parentsBrought(byRoles: [role])
		let parents = brought.isEmpty ? [TypeID.any] : brought
		for name in facts.required.sorted() where !facts.given.contains(name) {
			if facts.attributes.contains(where: { $0.dropFirst(2) == name }) {
				continue
			}
			let symbol = symbols.intern(name)
			var isInherited = false
			for parent in parents where types.findMethod(symbol, in: parent).isPresent {
				isInherited = true
			}
			if isInherited {
				continue
			}
			let shown = types.name(of: role)
			throw raise(.adHoc, "Method '\(name)' must be implemented by \(shown) because it is required by roles: \(shown).")
		}
	}

	// Refuses a class made for a mixin in which two roles that know
	// nothing of each other brought a `multi` candidate with one
	// signature: such a class has no body that could settle the tie, and
	// no compiler saw its roles together. `BUILD` and `TWEAK` do not tie:
	// the construction of an object calls the one of every role.
	@inline(never)
	mutating func refuseTiedRoleMultis(in type: TypeID) throws(Raise) {
		guard let info = types.classInfo(type), !info.pointee.roleMethods.isEmpty else {
			return
		}
		var dispatchers: [(name: Symbol, code: ObjRef)] = []
		for name in info.pointee.submethodOrder {
			if let entry = info.pointee.submethods[name], entry.kind == .code, heap.isDispatcher(.object(entry.code)) {
				dispatchers.append((name: name, code: entry.code))
			}
		}
		for name in types.ownMethodNames(of: type) {
			let entry = types.ownMethod(name, of: type)
			if entry.kind == .code, heap.isDispatcher(.object(entry.code)) {
				dispatchers.append((name: name, code: entry.code))
			}
		}
		for (name, dispatcher) in dispatchers where name != classSupport.build && name != classSupport.tweak {
			let list = heap.field(dispatcher, DispatcherLayout.candidates).ref
			let count = heap.listCount(list)
			var left = 0
			while left < count {
				let first = heap.listSlot(list, Int64(left))
				left += 1
				guard first.isObject, heap.isInvocable(first),
					let bringer = info.pointee.roleMethods.first(where: { $0.name == name && $0.code == first.ref })?.role
				else {
					continue
				}
				let parameters = heap.parameters(of: heap.codeObject(of: first.ref))
				var right = left
				while right < count {
					let second = heap.listSlot(list, Int64(right))
					right += 1
					guard second.isObject, heap.isInvocable(second),
						let other = info.pointee.roleMethods.first(where: { $0.name == name && $0.code == second.ref })?.role,
						other != bringer, !types.isSubtype(other, of: bringer), !types.isSubtype(bringer, of: other),
						Runtime.haveSameSignature(parameters, heap.parameters(of: heap.codeObject(of: second.ref)), ignoringInvocant: true)
					else {
						continue
					}
					let owner = types.name(of: type)
					throw raise(
						ExceptionName("X::Role::Unresolved::Multi"),
						"Multi method '\(symbols.name(of: name))' with signature :\(describeSignature(second.ref))' must be resolved by class \(owner) because it exists in multiple roles (\(types.name(of: other)), \(types.name(of: bringer)))"
					)
				}
			}
		}
	}

	// The failure of a call that names a type the invocant has nothing to
	// do with, or one without the method. The sentence is made here, on
	// the way of the failure alone.
	@inline(never)
	mutating func invalidQualifier(_ name: String, _ qualifier: TypeID, _ subject: Value) -> Raise {
		let message =
			"Cannot dispatch to method \(name) on \(types.name(of: qualifier)) because it is not inherited or done by \(typeName(of: subject))"
		guard !subject.isAbsent else {
			return raise(.invalidQualifier, message)
		}
		// The invocant lies in a register of the call, or in a container
		// one of them holds.
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let method = heap.keep(heap.makeStr(name))
		let made = heap.keep(
			makeException(
				.invalidQualifier, message: message,
				fields: [
					(name: "method", value: method),
					(name: "invocant", value: subject),
					(name: "qualifier-type", value: .object(types.typeObject(of: qualifier))),
				]))
		return raise(exception: made)
	}

	// The method a role brought to a class under a name, or, when it
	// brought none, the one a role it does brought, the nearest first.
	@inline(never)
	mutating func roleMethodOrInherited(_ symbol: Symbol, named name: String, broughtBy role: TypeID, to owner: TypeID) throws(Raise) -> Value? {
		var waiting = [role]
		var seen: [TypeID] = []
		while !waiting.isEmpty {
			let next = waiting.removeFirst()
			if seen.contains(next) {
				continue
			}
			seen.append(next)
			if let method = try roleMethod(symbol, named: name, broughtBy: next, to: owner) {
				return method
			}
			guard let info = types.classInfo(owner) else {
				return nil
			}
			for link in info.pointee.roleAskers where link.asker == next {
				waiting.append(link.role)
			}
		}
		return nil
	}

	// The role a qualifier stands for among the roles another role does:
	// `callerRole` is that other role by its name, and `type` the class
	// its body ran for. Nil when the class has not composed exactly one
	// role of that name, or that one asked for nothing the qualifier
	// names: the search of the class decides then.
	@inline(never)
	mutating func concretization(of qualifier: TypeID, askedBy callerRole: TypeID, in type: TypeID) throws(Raise) -> (owner: TypeID, role: TypeID)? {
		guard let info = types.classInfo(type), !info.pointee.roleAskers.isEmpty else {
			return nil
		}
		var asker = TypeID.null
		for role in info.pointee.composedRoles where role == callerRole || types.roleGroup(of: role) == callerRole {
			if asker != .null {
				// Two parameterizations of the role share the code of
				// the call, which cannot tell them apart.
				return nil
			}
			asker = role
		}
		guard asker != .null else {
			return nil
		}
		var only = TypeID.null
		for link in info.pointee.roleAskers where link.asker == asker {
			if link.role == qualifier {
				return (owner: type, role: qualifier)
			}
			if types.roleGroup(of: link.role) == qualifier {
				if only != .null && only != link.role {
					throw raise(.adHoc, "Ambiguous concretization lookup for \(types.name(of: qualifier))")
				}
				only = link.role
			}
		}
		return only == .null ? nil : (owner: type, role: only)
	}

	// The role a qualifier stands for in a class, and the class that
	// composed it: see `qualifiedMethod`. Nil when neither the class nor
	// anything it inherits from has composed the role.
	@inline(never)
	mutating func concretization(of qualifier: TypeID, in type: TypeID, depth: Int) throws(Raise) -> (owner: TypeID, role: TypeID)? {
		guard depth < 64 else {
			return nil
		}
		if let info = types.classInfo(type) {
			let direct = info.pointee.roles
			if direct.contains(qualifier) {
				return (owner: type, role: qualifier)
			}
			// The role named without arguments stands for the one
			// parameterization the class has composed.
			var only = TypeID.null
			for role in direct where types.roleGroup(of: role) == qualifier {
				if only != .null && only != role {
					throw raise(.adHoc, "Ambiguous concretization lookup for \(types.name(of: qualifier))")
				}
				only = role
			}
			if only != .null {
				return (owner: type, role: only)
			}
			// The roles the roles of the class asked for, in the order
			// they were composed.
			for role in info.pointee.composedRoles where role == qualifier || types.roleGroup(of: role) == qualifier {
				return (owner: type, role: role)
			}
		}
		for parent in types.parents(of: type) {
			if let found = try concretization(of: qualifier, in: parent, depth: depth + 1) {
				return found
			}
		}
		return nil
	}

	// The method a role brought to a class under a name, whether or not
	// the class still has it: the code, or, for `multi` candidates, a
	// dispatcher of the candidates of that role alone. Nil when the role
	// brought nothing under the name. The result is not rooted.
	@inline(never)
	mutating func roleMethod(_ symbol: Symbol, named name: String, broughtBy role: TypeID, to owner: TypeID) throws(Raise) -> Value? {
		guard let info = types.classInfo(owner) else {
			return nil
		}
		var codes: [ObjRef] = []
		for entry in info.pointee.roleMethods where entry.name == symbol && entry.role == role {
			if !codes.contains(entry.code) {
				codes.append(entry.code)
			}
		}
		if codes.isEmpty {
			// Methods remembered under the name of the role alone, or
			// under a parameterization the class composed in place of the
			// role as it was named.
			let group = types.roleGroup(of: role)
			for entry in info.pointee.roleMethods where entry.name == symbol {
				guard entry.role == group || (group == role && types.roleGroup(of: entry.role) == role) else {
					continue
				}
				if !codes.contains(entry.code) {
					codes.append(entry.code)
				}
			}
		}
		guard let last = codes.last else {
			return nil
		}
		// The last one a role added under the name is the one a call
		// would have found, unless the name is a `multi` of the class.
		let own = types.ownMethod(symbol, of: owner)
		guard codes.count > 1, own.kind == .code, heap.isDispatcher(.object(own.code)) else {
			return .object(last)
		}
		// Several under one name are the candidates of a `multi`; the
		// class keeps each of them alive.
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let dispatcher = heap.keep(makeDispatcher(name: name))
		for code in codes {
			try addCandidate(.object(code), to: dispatcher)
		}
		return dispatcher
	}

	// MARK: Mixins and puns

	/// The class a value of a type becomes when roles are mixed into it:
	/// a class without a name of its own that inherits from the type. The
	/// same type and the same roles give the same class every time.
	///
	/// The class is declared here and nothing more: the roles are composed
	/// into it by whoever asked, with ``beginComposition(of:into:isDirect:)``.
	///
	/// - Parameters:
	///   - base: The type of the value.
	///   - roles: The roles, at least one.
	/// - Returns: The class, named `Base+{Role}` or `Base+{R1,R2}`.
	/// - Throws: ``Raise`` of class `X::Mixin::NotComposable` when one of
	///   `roles` is not a role.
	public mutating func mixinType(base: TypeID, roles: [TypeID]) throws(Raise) -> TypeID {
		guard let first = roles.first else {
			throw fail(.invalidOperand, "A mixin needs a role")
		}
		var key = "\(base.raw)"
		var names: [String] = []
		// The role that remembers the class: the first one, or for one of
		// the built-in roles that stand in as types the role that brings
		// its methods.
		var keeper = first
		for role in roles {
			guard types.isRole(role) else {
				// A built-in role with methods is composed by its name
				// (`5 but Positional`); the class is named after it.
				guard let companion = builtinRoleCompanion(of: role) else {
					throw raise(
						.mixinNotComposable,
						"Cannot mix in non-composable type \(types.name(of: role)) into object of type \(types.name(of: base))"
					)
				}
				if role == first {
					keeper = companion
				}
				key += ",\(role.raw)"
				names.append(types.name(of: role))
				continue
			}
			key += ",\(role.raw)"
			// A role whose body was given again over a new scope makes
			// other classes from then on (`forgetClassesMade`).
			let generation = types.roleInfo(types.roleGroup(of: role))?.pointee.bodyGeneration ?? 0
			if generation != 0 {
				key += "#\(generation)"
			}
			names.append(types.name(of: role))
		}
		if let existing = types.roleInfo(keeper)?.pointee.mixins[key] {
			return existing
		}
		let name = "\(types.name(of: base))+{\(names.joined(separator: ","))}"
		let made = try defineUnnamedType(name: name, parents: [base])
		makeClass(of: made)
		types.classInfo(made)?.pointee.mixinBase = base
		types.roleInfo(keeper)?.pointee.mixins[key] = made
		return made
	}

	/// The class that stands in for a role where the role is used as a
	/// class: `R.new`. One class per role, named like the role. The role
	/// is composed into it by whoever asked.
	///
	/// - Throws: ``Raise`` when `role` is not a role.
	public mutating func punType(of role: TypeID) throws(Raise) -> TypeID {
		guard let info = types.roleInfo(role) else {
			throw fail(.invalidOperand, "Only a role has a class that stands in for it")
		}
		if info.pointee.pun != .null {
			return info.pointee.pun
		}
		// The classes the role was declared to inherit from are the
		// parents of the class that stands in for it.
		let brought = parentsBrought(byRoles: [role])
		let made = try defineUnnamedType(name: types.name(of: role), parents: brought.isEmpty ? [.any] : brought)
		makeClass(of: made)
		types.classInfo(made)?.pointee.punOf = role
		types.roleInfo(role)?.pointee.pun = made
		return made
	}

	/// Makes one of the built-in roles that stand in as types the class
	/// that stands in for its companion (``builtinRoleCompanion(of:)``):
	/// what a class inherits from when the role is written after `is`.
	/// The type keeps its name and its place among the types, so the
	/// class that inherits from it lists it among its parents, and finds
	/// the methods of the role behind its own and in front of those of
	/// the classes that follow.
	///
	/// The type is made a class here, the companion is recorded as the
	/// role it stands in for, and whatever inherits from it passes for the
	/// role. The companion is composed into it by whoever asked, with
	/// ``beginComposition(of:into:isDirect:)``, the way the role is
	/// composed into the class ``punType(of:)`` makes. Asked again, the
	/// function changes nothing.
	///
	/// - Parameter role: A type.
	/// - Returns: The companion to compose; `nil` when `role` is not one
	///   of the built-in roles or has no companion, and brings nothing.
	public mutating func classStandingIn(forBuiltinRole role: TypeID) -> TypeID? {
		guard let companion = builtinRoleCompanion(of: role) else {
			return nil
		}
		if types.classInfo(role) == nil {
			makeClass(of: role)
		}
		guard let info = types.classInfo(role) else {
			return nil
		}
		if info.pointee.punOf == .null {
			info.pointee.punOf = companion
			if let made = types.roleInfo(companion), made.pointee.pun == .null {
				made.pointee.pun = role
			}
			// Every class that inherits from the type passes for the
			// role, and for the roles the role implies.
			declareBuiltinRole(role, doneBy: role)
		}
		return companion
	}

	/// Gives a value the type of a mixin.
	///
	/// - Parameters:
	///   - value: The value as it is; a container is replaced by its
	///     content. In rooted memory.
	///   - type: A class made by ``mixinType(base:roles:)`` for the type of
	///     the value, with its roles composed.
	///   - inPlace: True for `does`: the object itself changes its type,
	///     and everything that refers to it sees the change. False for
	///     `but`: a copy is made, as `clone` makes it, and the original
	///     stays what it was.
	/// - Returns: The object; not rooted when it is a copy.
	/// - Throws: ``Raise`` of class `X::Does::TypeObject` for `does` on a
	///   type object, and of class `X::NYI` for a value whose
	///   representation is neither a row of slots, an `Int` nor a `Str`.
	///   An `Int` and a `Str` are never changed in place: the mixin is a
	///   new value, which `does` stores into the container it was given.
	public mutating func applyMixin(_ value: Value, type: TypeID, inPlace: Bool) throws(Raise) -> Value {
		let subject = heap.decont(value)
		if inPlace && isEnumerationKeyObject(subject) {
			// The value of a key of an enumeration is one object, which
			// every name of the key stands for: `does` changes that
			// object, whatever it is made of.
			return try mixIntoEnumerationValue(subject, type)
		}
		if subject.isInt || subject.isNum || heap.isBigInt(subject) || heap.isStr(subject) {
			// A number or a string is what it holds, and one `5` is every
			// `5`: the mixin is always a new value. `does` on a variable
			// puts that value into the variable, and nothing else that
			// holds the number changes.
			if subject.isObject, types.parents(of: type).count > 1,
				!types.slotsStayInPlace(from: heap.header(of: subject.ref).typeID, to: type)
			{
				// A role brought a class whose attributes stand in front
				// of those the value has from earlier mixins.
				throw raise(
					.notYetImplemented,
					"Mixing a role that inherits from a class with attributes into a value of type \(typeName(of: subject)) not yet implemented. Sorry."
				)
			}
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			heap.protect(value)
			let mixed = heap.keep(mixIntoValue(subject, type))
			if subject.isObject && heap.header(of: subject.ref).typeID.raw > CoreOperators.lastFixedTypeNumber {
				// A copy of a value of an enumeration still says which
				// key it is a copy of.
				noteEnumerationCopy(mixed, of: subject)
			}
			if inPlace && value.isContainer {
				try assign(mixed, to: value)
			}
			return mixed
		}
		guard subject.isObject else {
			throw raise(.notYetImplemented, "Mixing a role into a value of type \(typeName(of: subject)) not yet implemented. Sorry.")
		}
		let header = heap.header(of: subject.ref)
		if header.isTypeObject {
			if inPlace {
				throw raise(.doesTypeObject, "Cannot use 'does' operator on a type object \(types.name(of: header.typeID)).")
			}
			return .object(types.typeObject(of: type))
		}
		if header.payloadKind == .closure {
			// A closure is code by what it holds, not by its type: one
			// with a role mixed in is called as before, and its methods
			// are looked up on the mixin first. A closure has no slots
			// for the attributes of a role: they lie in a cell beside
			// it.
			let hasSlots = types.slotCount(of: type) != 0
			if inPlace {
				// The object is rooted by the caller.
				if hasSlots {
					_ = extendSlots(of: subject.ref, type)
				}
				heap.headerPointer(Int(subject.ref.index)).pointee.typeID = type
				try callThroughMixin(subject, was: header.typeID)
				return subject
			}
			// The original is rooted by the caller.
			let copy = heap.allocate(
				type: type,
				fieldCount: Int(header.fieldCount),
				payloadBytes: MemoryLayout<CodeEntry>.stride,
				payloadKind: .closure
			)
			heap.payloadPointer(copy).copyMemory(from: heap.payloadPointer(subject.ref), byteCount: MemoryLayout<CodeEntry>.stride)
			var field = 0
			while field < Int(header.fieldCount) {
				heap.setField(copy, field, heap.field(subject.ref, field))
				field += 1
			}
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let mixed = heap.keep(.object(copy))
			if hasSlots {
				// What the attributes of the original hold goes to the
				// copy, as `clone` would carry it.
				copySlotExtension(of: subject.ref, to: copy, type)
			}
			try callThroughMixin(mixed, was: header.typeID)
			return mixed
		}
		if header.payloadKind == .dispatcher, inPlace {
			// A `multi` routine as a whole: like a closure, it is what it
			// holds.
			if types.slotCount(of: type) != 0 {
				_ = extendSlots(of: subject.ref, type)
			}
			heap.headerPointer(Int(subject.ref.index)).pointee.typeID = type
			try callThroughMixin(subject, was: header.typeID)
			return subject
		}
		if header.payloadKind == .null, types.slotCount(of: type) == (types.classInfo(type)?.pointee.firstSlot ?? 0),
			types.isSubtype(header.typeID, of: classSupport.attributeType) || isVariableObjectType(header.typeID)
		{
			// The object of an attribute is a row of fields the runtime
			// reads by their numbers: a role without attributes changes
			// what the object answers to and nothing it holds.
			if inPlace {
				heap.headerPointer(Int(subject.ref.index)).pointee.typeID = type
				return subject
			}
			// The original is rooted by the caller.
			let copy = heap.allocate(type: type, fieldCount: Int(header.fieldCount))
			var field = 0
			while field < Int(header.fieldCount) {
				heap.setField(copy, field, heap.field(subject.ref, field))
				field += 1
			}
			return .object(copy)
		}
		if header.payloadKind == .list || header.payloadKind == .hash || header.payloadKind == .rational
			|| header.payloadKind == .complex
		{
			return try applyMixinKeepingForm(subject, to: type, inPlace: inPlace)
		}
		if header.payloadKind == .null, Int(header.fieldCount) >= ScalarLayout.fieldCount,
			types.isSubtype(header.typeID, of: .scalar)
		{
			// The cell of a variable, which `.VAR` gave as an object
			// (`isContainerCell`, asked here of the header at hand: the
			// call would copy the runtime for every object mixed into).
			return try applyMixinToContainer(subject, to: type, inPlace: inPlace)
		}
		guard header.payloadKind == .null, let info = types.classInfo(type), info.pointee.isInstantiable else {
			throw raise(.notYetImplemented, "Mixing a role into a value of type \(types.name(of: header.typeID)) not yet implemented. Sorry.")
		}
		let needed = max(types.slotCount(of: type), 1)
		let holder = slotHolder(of: subject.ref)
		let held = Int(heap.header(of: holder).fieldCount)
		if types.hasLateAttributes || types.parents(of: type).count > 1, !types.slotsStayInPlace(from: header.typeID, to: type) {
			// An attribute was added to a class of the object after its
			// declaration, or a role brought a class with attributes
			// that stands among those of the object: the slots of the
			// mixin are not those of the object with more behind them.
			return try applyMixinMovingSlots(subject, from: header.typeID, to: type, inPlace: inPlace)
		}
		if !inPlace {
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			heap.protect(subject)
			var copy = Value.absent
			let cloner = types.findMethod(symbols.intern("clone"), in: header.typeID)
			if cloner.kind == .code,
				!SignatureFlags(rawValue: heap.codePayload(heap.codeObject(of: cloner.code)).pointee.signatureFlags).contains(.defaultClone)
			{
				// A class with a `clone` of its own is asked for the
				// copy. What is no fresh object of the same class is not
				// taken for one.
				let made = heap.keep(heap.decont(try callMethod(symbols.intern("clone"), on: subject)))
				if made.isObject, made != subject, !heap.header(of: made.ref).isTypeObject,
					heap.header(of: made.ref).typeID == header.typeID,
					heap.header(of: made.ref).aux & (AttributeMark.extended | AttributeMark.relocated) == 0,
					Int(heap.header(of: made.ref).fieldCount) == held
				{
					copy = made
				}
			}
			if copy.isAbsent {
				copy = heap.keep(try clone(subject))
			}
			if needed <= held {
				heap.headerPointer(Int(copy.ref.index)).pointee.typeID = type
				return copy
			}
			// The clone has the slots of the original; the mixin has more.
			// What the header says about the value (which ends of a
			// range are left out) stays.
			let grown = heap.allocate(type: type, fieldCount: needed, aux: heap.aux(of: copy.ref))
			var slot = 0
			while slot < held {
				heap.setField(grown, slot, heap.field(copy.ref, slot))
				slot += 1
			}
			return .object(grown)
		}
		if needed > held {
			guard info.pointee.firstSlot == 0, Int(header.fieldCount) >= 1, header.aux & AttributeMark.extended == 0 else {
				// The fields in front of the attributes are read by
				// their numbers in the object itself (the ends of a
				// range): the slots go to a cell beside it. The object
				// is rooted by the caller.
				_ = extendSlots(of: subject.ref, type)
				heap.headerPointer(Int(subject.ref.index)).pointee.typeID = type
				return subject
			}
			// The object is rooted by the caller.
			let moved = heap.allocate(type: .storage, fieldCount: needed)
			var slot = 0
			while slot < held {
				heap.setField(moved, slot, heap.field(holder, slot))
				slot += 1
			}
			slot = 1
			while slot < Int(header.fieldCount) {
				heap.setField(subject.ref, slot, .absent)
				slot += 1
			}
			heap.setField(subject.ref, 0, .object(moved))
			heap.setAux(of: subject.ref, to: header.aux | AttributeMark.relocated)
		}
		heap.headerPointer(Int(subject.ref.index)).pointee.typeID = type
		return subject
	}

	// `applyMixin` for a list, a hash, a rational or a complex number: the
	// mixin has the fields of the value in front of the attributes of the
	// roles, and the value stays what it is by the kind of its payload.
	// `but` gives a copy as `clone` makes it. `does` changes the type of
	// the object itself, which works when the object has room for the
	// attributes the mixin adds: when there are none, or when the object
	// is an instance of a class already.
	@inline(never)
	mutating func applyMixinKeepingForm(_ subject: Value, to type: TypeID, inPlace: Bool) throws(Raise) -> Value {
		let header = heap.header(of: subject.ref)
		guard let info = types.classInfo(type), info.pointee.isInstantiable, instanceForm(of: type).kind != .slots else {
			throw raise(.notYetImplemented, "Mixing a role into a value of type \(types.name(of: header.typeID)) not yet implemented. Sorry.")
		}
		let needed = types.slotCount(of: type)
		if types.parents(of: type).count > 1, !types.slotsStayInPlace(from: header.typeID, to: type) {
			// A role brought a class whose attributes stand in front of
			// those the value has: its slots would have to move.
			throw raise(
				.notYetImplemented,
				"Mixing a role that inherits from a class with attributes into a value of type \(types.name(of: header.typeID)) not yet implemented. Sorry."
			)
		}
		if inPlace {
			if header.aux & AttributeMark.extended != 0 {
				// The slots lie beside the object already; a longer
				// cell takes them over when the mixin has more.
				if needed > Int(heap.header(of: slotHolder(of: subject.ref)).fieldCount) {
					_ = extendSlots(of: subject.ref, type)
				}
			} else if needed > Int(header.fieldCount) && needed != info.pointee.firstSlot {
				// No room in the object, whose fields cannot move: the
				// slots go to a cell beside it. The object is rooted by
				// the caller.
				_ = extendSlots(of: subject.ref, type)
			}
			heap.headerPointer(Int(subject.ref.index)).pointee.typeID = type
			return subject
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(subject)
		// The copy the method `clone` of the value makes: its own
		// elements, and the attributes the value has by its class.
		let copy = heap.keep(try callMethod(symbols.intern("clone"), on: subject))
		guard copy.isObject, heap.header(of: copy.ref).payloadKind == header.payloadKind else {
			throw raise(.notYetImplemented, "Mixing a role into a value of type \(types.name(of: header.typeID)) not yet implemented. Sorry.")
		}
		if copy.ref.index != subject.ref.index
			&& (needed <= Int(heap.header(of: copy.ref).fieldCount) || needed == info.pointee.firstSlot)
		{
			heap.headerPointer(Int(copy.ref.index)).pointee.typeID = type
			return copy
		}
		// A number is its own clone, and a plain value has no room for
		// attributes: a new object of the mixin takes over the fields.
		let made = heap.keep(try makeInstance(of: type, holding: copy))
		try cloneAttributes(of: copy, into: made)
		return made
	}

	// `applyMixin` for an object whose slots lie elsewhere in the mixin:
	// each attribute is carried to the slot the mixin has for it. The
	// slots end up in a cell of their own when the object is changed in
	// place, and in a new object otherwise.
	@inline(never)
	mutating func applyMixinMovingSlots(_ subject: Value, from old: TypeID, to type: TypeID, inPlace: Bool) throws(Raise) -> Value {
		let header = heap.header(of: subject.ref)
		guard let info = types.classInfo(type), info.pointee.firstSlot == 0, !inPlace || Int(header.fieldCount) >= 1 else {
			throw raise(
				.notYetImplemented,
				"Mixing a role into an object of type \(types.name(of: old)), whose class was given attributes after its declaration, not yet implemented. Sorry."
			)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(subject)
		// A copy first, as `clone` makes it: the containers of the
		// original stay its own.
		let source = inPlace ? subject : heap.keep(try clone(subject))
		let holder = slotHolder(of: source.ref)
		let held = Int(heap.header(of: holder).fieldCount)
		let needed = max(types.slotCount(of: type), 1)
		let moved = heap.keep(.object(heap.allocate(type: inPlace ? .storage : type, fieldCount: needed)))
		for place in types.attributeSlots(of: old) where place.slot < held {
			let target = types.slot(ofAttribute: place.index, declaredBy: place.owner, in: type)
			if target >= 0 && target < needed {
				heap.setField(moved.ref, target, heap.field(holder, place.slot))
			}
		}
		if !inPlace {
			return moved
		}
		var slot = 1
		while slot < Int(header.fieldCount) {
			heap.setField(subject.ref, slot, .absent)
			slot += 1
		}
		heap.setField(subject.ref, 0, moved)
		heap.setAux(of: subject.ref, to: heap.aux(of: subject.ref) | AttributeMark.relocated)
		heap.headerPointer(Int(subject.ref.index)).pointee.typeID = type
		return subject
	}

	/// An `Int` of a class derived from `Int`: the same number as an
	/// object of the class, which is what `new` of such a class gives.
	/// The object is an integer to everything that computes with
	/// integers, and arithmetic on it gives a plain `Int` again.
	///
	/// - Parameters:
	///   - number: An `Int` of either form, of any type.
	///   - type: `Int`, or a class that inherits from it.
	/// - Returns: The object, not rooted; for `Int` itself the plain
	///   `Int`, small when it fits.
	public mutating func makeInt(_ number: Value, ofType type: TypeID) -> Value {
		let plain = Runtime.plainInteger(number)
		if type == .int {
			// Through the one place that makes a plain `Int`.
			return intAdd(plain, .int(0))
		}
		return mixIntoValue(plain, type)
	}

	// An `Int` or a `Str` with the type of a mixin: an object of that type
	// that holds the same number or text, and after it the slots of the
	// attributes the roles brought.
	//
	// What makes an object a string or an integer is the kind of its
	// payload, not its type, so everything that works on strings and
	// integers works on these. The integer is kept in the big form
	// whatever its size: the short ways of the instructions, which look
	// for the small form, pass it by, and the general ways read it
	// through the same view as any big `Int`. What they compute is a
	// plain `Int` again. This is the one place besides `Heap.makeInt`
	// that makes an integer object, and the only one that makes one whose
	// value would fit the small form.
	mutating func mixIntoValue(_ subject: Value, _ type: TypeID) -> Value {
		if subject.isNum {
			// A `Num` has no object: the mixin is a box around it.
			let boxed = heap.allocate(type: type, fieldCount: max(types.slotCount(of: type), NumBoxLayout.fieldCount))
			heap.setField(boxed, NumBoxLayout.value, subject)
			return .object(boxed)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(subject)
		// A value that keeps fields of its own beside its payload (the
		// number of an allomorph) keeps them all.
		let own = subject.isObject ? Int(heap.header(of: subject.ref).fieldCount) : 0
		let slots = max(types.slotCount(of: type), own)
		let made: ObjRef
		if heap.isStr(subject) {
			made = heap.allocateWithPayload(
				type: type,
				payload: StrPayload(string: heap.string(of: subject)),
				kind: .str,
				fieldCount: slots
			)
		} else {
			let mark = intWorkspace.mark()
			// The view of a big `Int` points into its cell, which the
			// root above keeps where it is.
			let view = intView(subject)
			let count = BigIntKernel.significantCount(view.limbs, view.count)
			made = heap.allocate(type: type, fieldCount: slots, payloadBytes: 8 + count * 8, payloadKind: .bigInt)
			let payload = heap.payloadPointer(made)
			payload.storeBytes(of: view.isNegative ? -count : count, as: Int.self)
			(payload + 8).copyMemory(from: UnsafeRawPointer(view.limbs), byteCount: count * 8)
			intWorkspace.release(mark)
		}
		// A value that roles were mixed into before keeps what their
		// attributes hold.
		if subject.isObject {
			let held = min(Int(heap.header(of: subject.ref).fieldCount), slots)
			var slot = 0
			while slot < held {
				heap.setField(made, slot, heap.field(subject.ref, slot))
				slot += 1
			}
		}
		return .object(made)
	}

	// MARK: Subsets

	/// Declares a subset: a type that stands for the values of another
	/// type that meet a condition.
	///
	/// - Parameters:
	///   - name: The name of the subset.
	///   - base: The type it refines.
	///   - isFoundByName: False for a subset no lookup by name may give;
	///     see ``declareClass(name:parents:isFoundByName:)``.
	/// - Returns: The type. No value has it; a type check against it is
	///   made by compiled code, with the condition given by
	///   ``setSubsetRefinement(_:of:)``.
	public mutating func declareSubset(name: String, base: TypeID, isFoundByName: Bool = true) -> TypeID {
		guard let type = try? defineType(name: name, parents: [.any], isFoundByName: isFoundByName) else {
			fatalError("RakuKit: the subset \(name) cannot be defined")
		}
		types.makeSubset(type, base: base)
		// No value has the subset as its type but its type object, and
		// that one is taken wherever a type object of the refined type
		// is: by a parameter or a variable of that type, of a type it
		// inherits from, and of a subset this one is made from. So the
		// subset passes for all of them in the type tables, which every
		// check asks first; nothing is asked anew where a check fails.
		// Methods are still looked up among the parents of the subset
		// alone.
		if base != .null {
			types.addConformance(types.mro(of: base), to: type)
		}
		return type
	}

	/// Gives a subset its condition.
	///
	/// - Parameters:
	///   - code: A closure or a code object of one parameter, the value;
	///     it returns whether the value meets the condition.
	///   - type: A subset.
	public mutating func setSubsetRefinement(_ code: Value, of type: TypeID) throws(Raise) {
		let callable = heap.decont(code)
		guard let info = types.subsetInfo(type), heap.isInvocable(callable) else {
			throw fail(.invalidOperand, "A condition is code given to a subset")
		}
		info.pointee.refinement = callable.ref
	}

	/// The condition of a subset; ``Value/absent`` without one.
	public func subsetRefinement(of type: TypeID) -> Value {
		guard let info = types.subsetInfo(type), !info.pointee.refinement.isNull else {
			return .absent
		}
		return .object(info.pointee.refinement)
	}

	/// Tells whether a value is the type object of a subset, or of a
	/// subset made from it, however many steps away. Such a type object
	/// belongs to the subset without any condition being asked: the
	/// conditions are written for values.
	///
	/// - Parameters:
	///   - value: Any value; a container is replaced by its content.
	///   - subset: A subset.
	///
	/// Declared `mutating` although it only reads: a function of the
	/// runtime that is not, and is not inlined, is handed a copy of the
	/// whole runtime, and this one is asked on the way of an assignment.
	public mutating func isTypeObject(_ value: Value, ofSubset subset: TypeID) -> Bool {
		let content = heap.decont(value)
		guard content.isObject, heap.header(of: content.ref).isTypeObject else {
			return false
		}
		var type = heap.typeID(of: content)
		while type != .null, types.isSubset(type) {
			if type == subset {
				return true
			}
			type = types.directSubsetBase(of: type)
		}
		return false
	}

	/// Tells whether a value belongs to a type, where the type may be a
	/// subset: the value is then of the type the subset refines, itself
	/// perhaps a subset, and the condition of each subset on the way says
	/// so, the innermost one asked first. The type object of the subset,
	/// or of one made from it, belongs to it and is asked nothing.
	///
	/// A condition is code of the program, called here and now: this is
	/// the check of a place that has no compiled code of its own to make
	/// it, a container typed with a subset. A parameter and a smartmatch
	/// call the condition from their own code.
	///
	/// - Parameters:
	///   - value: The value; a container is replaced by its content. The
	///     caller roots it.
	///   - type: A type; for one that is not a subset the answer is that
	///     of ``typeConforms(_:to:)``.
	/// - Throws: ``Raise`` for what a condition throws.
	public mutating func belongs(_ value: Value, to type: TypeID) throws(Raise) -> Bool {
		let content = heap.decont(value)
		let valueType = heap.typeID(of: content)
		if valueType == .null {
			return false
		}
		guard types.isSubset(type) else {
			if isCoercionType(type) {
				// A type that narrows or coerces takes what its target or
				// its source takes.
				return try coercionAccepts(content, type)
			}
			return type == .mu || typeConforms(valueType, to: type) || isTypedContainer(content, of: type)
		}
		if isTypeObject(content, ofSubset: type) {
			return true
		}
		if !(try belongs(content, to: types.directSubsetBase(of: type))) {
			return false
		}
		let condition = subsetRefinement(of: type)
		if condition.isAbsent {
			return true
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let verdict = heap.keep(try call(condition, [content]))
		if isFailure(verdict), !isHandled(verdict) {
			// The condition ended in `fail`: what it says about the value
			// is the reason, which is thrown instead of a plain refusal.
			throw raise(failure: verdict)
		}
		return try truth(of: verdict)
	}

	// MARK: Introspection

	/// The parents of a type as `.^parents` lists them.
	///
	/// - Parameters:
	///   - type: The type.
	///   - local: Only the direct parents, in declaration order.
	///   - all: With `Any` and `Mu`, which are left out otherwise.
	public func introspectParents(of type: TypeID, local: Bool = false, all: Bool = false) -> [TypeID] {
		if local {
			return types.parents(of: type)
		}
		var result: [TypeID] = []
		for member in types.mro(of: type).dropFirst() where all || (member != .any && member != .mu) {
			result.append(member)
		}
		return result
	}

	// The roles a role does itself, without the group it was made from.
	// What a role passes for holds the classes its bodies inherit from as
	// well: those are no roles of it.
	func rolesDone(by role: TypeID) -> [TypeID] {
		let group = types.roleGroup(of: role)
		return types.conformances(of: role).filter { $0 != group && isListedAsRole($0) }
	}

	// Whether a type a class or a role passes for is shown among its
	// roles: a role, one of the built-in roles that stand in as types, or
	// such a role with its argument (`Positional[Int]`).
	func isListedAsRole(_ type: TypeID) -> Bool {
		if types.isRole(type) || builtinRoles[type.raw] != nil {
			return true
		}
		guard containerElementTypes[type.raw] != nil, let base = types.parents(of: type).first else {
			return false
		}
		return builtinRoles[base.raw] != nil
	}

	// A role as `.^roles` shows it. A role of the prelude that brings the
	// methods of a built-in role is shown as that role, and one made with
	// a single type as its argument as the built-in role with that
	// argument (`Positional[Int]`).
	mutating func roleShown(_ role: TypeID) throws(Raise) -> TypeID {
		guard let builtin = builtinRole(ofCompanion: role) else {
			return role
		}
		let arguments = roleArguments(of: role)
		if arguments.count == 1, arguments[0].isObject, heap.header(of: arguments[0].ref).isTypeObject,
			takesElementType(builtin) || takesValueType(builtin)
		{
			return try parameterizedPositionalType(builtin, element: heap.typeID(of: arguments[0]))
		}
		return builtin
	}

	// The built-in roles a type of the core says it does itself, the
	// narrowest first; its subclasses get them through it. A role that is
	// no type of this runtime is left out.
	func coreRoles(declaredBy type: TypeID) -> [TypeID] {
		var wanted: [String] = []
		switch type {
		case .int, .num:
			wanted = ["Real", "Numeric"]
		case .rat, .fatRat:
			wanted = ["Rational", "Real", "Numeric"]
		case .complex:
			wanted = ["Numeric"]
		case .str:
			wanted = ["Stringy"]
		case .list, .range:
			wanted = ["Positional", "Iterable"]
		case .map:
			wanted = ["Associative", "Iterable"]
		case .pair:
			wanted = ["Associative"]
		case .seq:
			wanted = ["Sequence", "PositionalBindFailover", "Iterable"]
		case .code:
			wanted = ["Callable"]
		default:
			return []
		}
		var found: [TypeID] = []
		for name in wanted {
			if let role = findType(named: name) {
				found.append(role)
			}
		}
		return found
	}

	/// The roles of a type as `.^roles` lists them, each once: for every
	/// class from the type up, the roles it composed, from the one
	/// composed last, each followed by the roles that role does; then the
	/// built-in roles the class was said to do, and those a type of the
	/// core does by itself. For a role, the roles it does.
	///
	/// - Parameters:
	///   - type: The type.
	///   - local: Without the roles of inherited classes.
	///   - transitive: With the roles that roles do.
	///   - repeats: With a role once for every place that composes it, as
	///     `.^roles` shows them without `:mro`.
	public mutating func rolesListed(
		of type: TypeID, local: Bool = false, transitive: Bool = true, repeats: Bool = false
	) throws(Raise) -> [TypeID] {
		var shown: [TypeID] = []
		// The built-in roles stand in as types, so what they do themselves
		// is in no table.
		if let builtin = builtinRoles[type.raw], builtin == .real || builtin == .rational {
			let done = builtin == .rational ? ["Real", "Numeric"] : ["Numeric"]
			for name in done {
				if let role = findType(named: name) {
					shown.append(role)
				}
			}
			return shown
		}
		if types.isRole(type) {
			for role in rolesDone(by: type) {
				let listed = try roleShown(role)
				if !shown.contains(listed) {
					shown.append(listed)
				}
			}
			return shown
		}
		// An enumeration tells of no role, though its values are numbers;
		// `Bool` is one.
		let enumeration = classSupport.enumerationType
		let isQuiet = types.isSubtype(type, of: .bool) || (enumeration != .null && types.isSubtype(type, of: enumeration))
		for member in local ? [type] : types.mro(of: type) {
			if let element = containerElementTypes[member.raw], types.isSubtype(member, of: .array),
				let positional = findType(named: "Positional"), builtinRoles[positional.raw] != nil
			{
				// `Array[Int]` is positional with elements of the type.
				let listed = try parameterizedPositionalType(positional, element: element)
				if !shown.contains(listed) {
					shown.append(listed)
				}
			}
			// One written role at a time, the one composed last first, with
			// what it does: that two of them bring the same role shows with
			// `repeats`, that one reaches a role twice does not.
			for written in types.roles(of: member).reversed() {
				var group: [TypeID] = []
				for role in [written] + (transitive ? rolesDone(by: written) : []) {
					let listed = try roleShown(role)
					if !group.contains(listed) && (repeats || !shown.contains(listed)) {
						group.append(listed)
					}
				}
				shown.append(contentsOf: group)
			}
			// A built-in role written with its argument and no role of
			// the prelude behind it is only something the class passes
			// for.
			for done in types.conformances(of: member)
			where !types.isRole(done) && builtinRoles[done.raw] == nil && isListedAsRole(done) && !shown.contains(done) {
				shown.append(done)
			}
			for doer in builtinRoleDoers where doer.type == member {
				for (raw, role) in builtinRoles where role == doer.role && !shown.contains(TypeID(raw: raw)) {
					// The role written with its argument (`Positional[Int]`)
					// is listed already: the role alone says nothing more.
					let bare = TypeID(raw: raw)
					var isWritten = false
					for listed in shown where containerElementTypes[listed.raw] != nil && types.parents(of: listed).first == bare {
						isWritten = true
					}
					if !isWritten {
						shown.append(bare)
					}
				}
			}
			if !isQuiet {
				for role in coreRoles(declaredBy: member) where !shown.contains(role) {
					shown.append(role)
				}
			}
		}
		return shown
	}

	/// The roles of a type as `.^roles` lists them: for a class, its own
	/// from the one composed last, each followed by the roles that role
	/// does, and then the roles of the classes it inherits from; for a
	/// role, the roles it does.
	///
	/// - Parameters:
	///   - type: The type.
	///   - local: Without the roles of inherited classes.
	///   - transitive: With the roles that roles do.
	public func introspectRoles(of type: TypeID, local: Bool = false, transitive: Bool = true) -> [TypeID] {
		if types.isRole(type) {
			return rolesDone(by: type)
		}
		var result: [TypeID] = []
		for member in local ? [type] : types.mro(of: type) {
			for role in types.roles(of: member).reversed() {
				result.append(role)
				if transitive {
					result.append(contentsOf: rolesDone(by: role))
				}
			}
		}
		return result
	}

	/// The attributes of a type as `.^attributes` lists them: those of the
	/// class, the ones it declares in front of the ones its roles brought,
	/// and then those of the classes it inherits from.
	///
	/// - Parameters:
	///   - type: The type.
	///   - local: Without the attributes of inherited classes.
	/// - Returns: Each attribute as the class that holds it and its index
	///   there.
	public func introspectAttributes(of type: TypeID, local: Bool = false) -> [(owner: TypeID, index: Int)] {
		var result: [(owner: TypeID, index: Int)] = []
		for member in local ? [type] : types.mro(of: type) {
			for index in 0..<types.attributes(of: member).count {
				result.append((owner: member, index: index))
			}
		}
		return result
	}

	/// The methods of a type as `.^methods` lists them: for every class,
	/// its methods in the order they were added, then its submethods.
	/// Private methods and methods written in Swift are left out.
	///
	/// - Parameters:
	///   - type: The type.
	///   - local: Without the methods of inherited classes.
	///   - all: With the methods of `Any` and `Mu`.
	public func introspectMethodNames(of type: TypeID, local: Bool = false, all: Bool = false) -> [(name: Symbol, owner: TypeID)] {
		var result: [(name: Symbol, owner: TypeID)] = []
		for member in local ? [type] : types.mro(of: type) {
			if !local && !all && (member == .any || member == .mu) {
				continue
			}
			for name in types.ownMethodNames(of: member) + types.submethodNames(of: member) {
				if symbols.name(of: name).hasPrefix("!") {
					continue
				}
				let entry = types.ownMethod(name, of: member)
				if entry.kind == .native {
					continue
				}
				result.append((name: name, owner: member))
			}
		}
		return result
	}

	/// The methods a call under a name could reach on a type, the one it
	/// would run first: what `.^can` lists.
	public func methodsAnswering(_ name: Symbol, in type: TypeID) -> [MethodEntry] {
		var result: [MethodEntry] = []
		if let info = types.classInfo(type), let submethod = info.pointee.submethods[name] {
			result.append(submethod)
		}
		for member in types.mro(of: type) {
			let entry = types.ownMethod(name, of: member)
			if entry.isPresent {
				result.append(entry)
			}
		}
		return result
	}

	// The object that describes one attribute: made the first time it is
	// asked for, and the same one from then on, so that what a trait or a
	// program does to it (a role mixed in, `set_rw`) is there for whoever
	// asks next. The class keeps it alive. An attribute a role brought
	// has one object in every class it was composed into.
	mutating func makeAttributeObject(declaredBy owner: TypeID, index: Int) -> Value {
		if let info = types.classInfo(owner), index < info.pointee.attributes.count {
			let existing = info.pointee.attributes[index].object
			if !existing.isNull {
				return .object(existing)
			}
		}
		let declaration = types.attributes(of: owner)[index]
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let name = heap.keep(heap.makeStr(declaration.variableName))
		let object = heap.allocate(type: classSupport.attributeType, fieldCount: AttributeObjectLayout.fieldCount)
		var type = declaration.type
		if declaration.sigil == .array {
			type = classSupport.positionalRole
		} else if declaration.sigil == .hash {
			type = classSupport.associativeRole
		}
		heap.setField(object, AttributeObjectLayout.name, name)
		heap.setField(object, AttributeObjectLayout.type, .object(types.typeObject(of: type)))
		heap.setField(object, AttributeObjectLayout.hasAccessor, .bool(declaration.isPublic))
		heap.setField(object, AttributeObjectLayout.package, .object(types.typeObject(of: owner)))
		heap.setField(object, AttributeObjectLayout.key, .int(Runtime.attributeKey(declaredBy: owner, index: index)))
		heap.setField(object, AttributeObjectLayout.readWrite, .bool(declaration.isRW))
		heap.setField(object, AttributeObjectLayout.probe, .absent)
		// Nothing was allocated since the object was made.
		types.classInfo(owner)?.pointee.attributes[index].object = object
		return .object(object)
	}

	// MARK: Installation

	// The code of a method of the metaobject that takes named arguments:
	// the native function with the metaobject, the object asked about and
	// the named arguments as a hash.
	static func assembleMetaMethod(_ name: String, _ native: NativeID) -> CodeBuilder {
		var builder = CodeBuilder(name: name, parameterCount: 3)
		builder.closureType = .method
		builder.bindsSignature = true
		builder.declareParameter(0, ParameterInfo(name: "self", type: .mu))
		builder.declareParameter(1, ParameterInfo(name: "$obj", type: .mu))
		var rest = ParameterInfo(name: "%_", type: .mu)
		rest.kind = .slurpyNamed
		rest.sigil = .hash
		builder.declareParameter(2, rest)
		let window = builder.newRegisters(3)
		builder.emit(.move, window, builder.parameter(0))
		builder.emit(.move, window.advanced(by: 1), builder.parameter(1))
		builder.emit(.move, window.advanced(by: 2), builder.parameter(2))
		builder.emitCallNative(native, window, argumentCount: 3)
		builder.emit(.ret, window)
		return builder
	}

	// The code that gives a fresh mixin what its roles brought: the
	// default values of their attributes and their `TWEAK`, each a call in
	// a frame of its own. One parameter, the object, which is returned.
	static func assembleMixinInitializer(planLength: NativeID, step: NativeID, callee: NativeID, store: NativeID) -> CodeBuilder {
		var builder = CodeBuilder(name: RoleIntrinsics.mixinInitializerName, parameterCount: 1)
		builder.closureType = .method
		let object = builder.parameter(0)
		let count = builder.newRegister()
		let number = builder.newRegister()
		let kind = builder.newRegister()
		let zero = builder.newRegister()
		let one = builder.newRegister()
		let window = builder.newRegisters(3)
		let second = window.advanced(by: 1)
		let third = window.advanced(by: 2)
		let body = builder.newLabel()
		let test = builder.newLabel()
		let next = builder.newLabel()

		builder.emit(.move, window, object)
		builder.emitCallNative(planLength, window, argumentCount: 1)
		builder.emit(.move, count, window)
		builder.emitLoadInt(number, 0)
		builder.emitLoadInt(zero, 0)
		builder.emitLoadInt(one, 1)
		builder.emitJump(to: test)

		builder.bind(body)
		builder.emit(.move, window, object)
		builder.emit(.move, second, number)
		builder.emitCallNative(step, window, argumentCount: 2)
		builder.emitJump(.jumpIfEq, window, zero, to: next)
		builder.emit(.move, kind, window)
		builder.emit(.move, window, object)
		builder.emit(.move, second, number)
		builder.emitCallNative(callee, window, argumentCount: 2)
		builder.emit(.move, second, object)
		builder.emitCall(window, argumentCount: 1)
		// What a `TWEAK` returns is dropped; a default value is stored.
		builder.emitJump(.jumpIfEq, kind, one, to: next)
		builder.emit(.move, third, window)
		builder.emit(.move, window, object)
		builder.emit(.move, second, number)
		builder.emitCallNative(store, window, argumentCount: 3)

		builder.bind(next)
		builder.emit(.addImm, number, number, immediate: 1)
		builder.bind(test)
		builder.emitJump(.jumpIfLt, number, count, to: body)
		builder.emit(.ret, object)
		return builder
	}

	// Installs what roles need. Called once, at the end of
	// `installCoreClasses`, with the natives of the constructor that the
	// initializer of a mixin shares.
	mutating func installCoreRoles(planLength: NativeID, callee: NativeID, store: NativeID) {
		for name in [
			ExceptionName.notComposable, .mixinNotComposable, .doesTypeObject, .roleNoSuchCandidate,
			.notParametric, .roleAttributeExists, .roleAttributeConflicts, .invalidQualifier, .attributeUndeclared,
			.roleInitialization,
		] {
			defineExceptionType(name)
		}
		classSupport.positionalRole = findType(named: "Positional") ?? .any
		classSupport.associativeRole = findType(named: "Associative") ?? .any
		classSupport.callableRole = findType(named: "Callable") ?? .any
		// `Real` does `Numeric`: of two candidates that ask for them, the
		// one that asks for `Real` is the narrower.
		if let real = findType(named: "Real"), let numeric = findType(named: "Numeric") {
			types.addConformance([numeric], to: real)
			// And `Rational` does `Real`, the same way.
			if let rational = findType(named: "Rational") {
				types.addConformance([real], to: rational)
			}
		}
		guard let attributeType = try? defineType(name: "Attribute", parents: [.any]) else {
			fatalError("RakuKit: the type of attribute objects cannot be defined")
		}
		classSupport.attributeType = attributeType

		roleIntrinsics.addRoleCandidate = natives.register(name: "add-role-candidate", CoreRoles.addRoleCandidate)
		roleIntrinsics.roleDoes = natives.register(name: "role-does", CoreRoles.roleDoes)
		roleIntrinsics.parameterize = natives.register(name: "parameterize", CoreRoles.parameterize)
		roleIntrinsics.beginComposition = natives.register(name: "begin-composition", CoreRoles.beginComposition)
		roleIntrinsics.roleArguments = natives.register(name: "role-arguments", CoreRoles.roleArguments)
		roleIntrinsics.declareRoleAttribute = natives.register(name: "declare-role-attribute", CoreRoles.declareRoleAttribute)
		roleIntrinsics.setRoleAttributeDefault = natives.register(name: "set-role-attribute-default", CoreRoles.setRoleAttributeDefault)
		roleIntrinsics.mixinType = natives.register(name: "mixin-type", CoreRoles.mixinType)
		roleIntrinsics.finishComposedClass = natives.register(name: "finish-composed-class", CoreRoles.finishComposedClass)
		roleIntrinsics.applyMixin = natives.register(name: "apply-mixin", CoreRoles.applyMixin)
		roleIntrinsics.setMixinValue = natives.register(name: "set-mixin-value", CoreRoles.setMixinValue)
		roleIntrinsics.punType = natives.register(name: "pun-type", CoreRoles.punType)
		roleIntrinsics.setSubsetRefinement = natives.register(name: "set-subset-refinement", CoreRoles.setSubsetRefinement)
		roleIntrinsics.subsetRefinement = natives.register(name: "subset-refinement", CoreRoles.subsetRefinement)
		roleIntrinsics.typeAccepts = natives.register(name: "type-accepts", CoreRoles.typeAccepts)
		roleIntrinsics.constraintFailed = natives.register(name: "constraint-failed", CoreRoles.constraintFailed)
		roleIntrinsics.setMemberRole = natives.register(name: "set-member-role", CoreRoles.setMemberRole)
		roleIntrinsics.attributeKeyByName = natives.register(name: "attribute-key-by-name", CoreRoles.attributeKeyByName)
		roleIntrinsics.qualifiedMethod = natives.register(name: "qualified-method", CoreRoles.qualifiedMethod)

		let step = natives.register(name: "mixin-step", CoreRoles.mixinStep)
		let initializer = Runtime.assembleMixinInitializer(planLength: planLength, step: step, callee: callee, store: store)
		installAssembledMethod(initializer, as: [RoleIntrinsics.mixinInitializerName])

		addMethod("does", to: .mu, CoreRoles.muDoes)

		let metaType = classSupport.metaType
		addMethod("can", to: metaType, CoreRoles.howCan)
		addMethod("does", to: metaType, CoreRoles.howDoes)
		let parents = natives.register(name: "how-parents", CoreRoles.howParents)
		installAssembledMethod(Runtime.assembleMetaMethod("parents", parents), as: ["parents"], to: metaType)
		let roles = natives.register(name: "how-roles", CoreRoles.howRoles)
		installAssembledMethod(Runtime.assembleMetaMethod("roles", roles), as: ["roles"], to: metaType)
		let attributes = natives.register(name: "how-attributes", CoreRoles.howAttributes)
		installAssembledMethod(Runtime.assembleMetaMethod("attributes", attributes), as: ["attributes"], to: metaType)
		let methods = natives.register(name: "how-methods", CoreRoles.howMethods)
		installAssembledMethod(Runtime.assembleMetaMethod("methods", methods), as: ["methods"], to: metaType)

		addMethod("name", to: attributeType, CoreRoles.attributeName)
		addMethod("Str", to: attributeType, CoreRoles.attributeStr)
		addMethod("type", to: attributeType, CoreRoles.attributeType)
		addMethod("has_accessor", to: attributeType, CoreRoles.attributeHasAccessor)
		addMethod("package", to: attributeType, CoreRoles.attributePackage)
		addMethod("gist", to: attributeType, CoreRoles.attributeGist)
		addMethod("raku", to: attributeType, CoreRoles.attributeRaku)
		addMethod("perl", to: attributeType, CoreRoles.attributeRaku)
		addMethod("get_value", to: attributeType, CoreRoles.attributeGetValue)
	}
}
