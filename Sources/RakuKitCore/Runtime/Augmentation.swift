// Types that change after their declaration is complete: methods, `multi`
// candidates and attributes added to a class that already has instances and
// derived classes, a class that is declared before its body is known, and
// the traits of a class the accessors and the constructor look at.
//
// What a type remembers is tied to two counters of the type table, and a
// change bumps them, so nothing has to be looked for and thrown away:
//
// - the method cache of every type (`TypeRecord.cache`) belongs to the
//   method epoch, which `TypeTable.addMethod` and `addSubmethod` move. A
//   call of a method reads its type's cache and nothing else, so an
//   existing object, an object of a class derived earlier and a value
//   without an object (a small `Int`) find the new method on their next
//   call;
// - the construction plan of a class belongs to both epochs, the layout
//   of its instances to the class epoch (`TypeTable.classesChanged`);
// - a dispatcher forgets its sorted candidates and its remembered choices
//   when it is given a candidate (`addCandidate`). The dispatchers of
//   derived classes that began with the candidates of the changed one are
//   given the candidate here. A role a class is given late changes what
//   its instances pass for, which a remembered choice of any dispatcher
//   may depend on: every dispatcher of the heap forgets then
//   (`forgetDispatcherChoices`);
// - the short ways that format or convert a value of an exact built-in
//   type without a method call hold only while no such type has been
//   given a method written in the language: `builtinTypesAreAugmented`.
//   The counted names (`sink`, `defined`, `WHICH`, `iterator`, the
//   subscript methods) are counted by `noteRoleMethod`, which every way
//   in comes through.
//
// An attribute added to a class that may have instances gets a slot behind
// every other slot of every class that inherits it
// (`AttributeRecord.lateOrder`), so the slots an existing object holds keep
// their meaning. Such an object is shorter than its class says; the first
// time the new attribute is asked for in it, its slots move to a longer
// cell (`growSlots`).

extension Runtime {
	/// The name of the native function that adds a method to a type whose
	/// declaration is complete. Three arguments, like
	/// ``ClassIntrinsics/addMethod``: the type object, the name, a string,
	/// and the closure. Returns the closure. It fails when the type
	/// declares a method or a submethod of the name itself; a method the
	/// type inherits is hidden by the new one. No program can write the
	/// name.
	public static let augmentMethodRoutineName = "augment method"

	/// The name of the native function that adds a submethod to a class
	/// whose declaration is complete. The arguments, the result and the
	/// failure of ``augmentMethodRoutineName``.
	public static let augmentSubmethodRoutineName = "augment submethod"

	/// The name of the native function that adds a `multi` candidate to a
	/// method of a type whose declaration is complete. Three arguments:
	/// the type object, the name and the closure. Returns the dispatcher.
	public static let augmentMultiMethodRoutineName = "augment multi method"

	/// The name of the native function that makes an attribute required.
	/// One or two arguments: the key of the attribute, and what the trait
	/// was given: a `Str` is the reason, any other value says by its truth
	/// whether the attribute is required. Returns the key.
	public static let requireAttributeRoutineName = "require attribute"

	/// The name of the native function that tells whether the accessor of
	/// an attribute gives the container. One argument, the key of the
	/// attribute. Returns a `Bool`. The accessor a role brings asks it
	/// when it runs: the answer depends on the class the role went into.
	public static let accessorIsRWRoutineName = "accessor is rw"

	/// Installs the native functions of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreAugmentation() {
		registerRoutine(Runtime.augmentMethodRoutineName, CoreAugmentation.addMethod)
		registerRoutine(Runtime.augmentSubmethodRoutineName, CoreAugmentation.addSubmethod)
		registerRoutine(Runtime.augmentMultiMethodRoutineName, CoreAugmentation.addMultiMethod)
		registerRoutine(Runtime.requireAttributeRoutineName, CoreAugmentation.requireAttribute)
		registerRoutine(Runtime.accessorIsRWRoutineName, CoreAugmentation.accessorIsRW)
		let metaType = classSupport.metaType
		addMethod("mro_unhidden", to: metaType, CoreAugmentation.howUnhiddenMro)
		addMethod("ver", to: metaType, CoreAugmentation.howVer)
		addMethod("auth", to: metaType, CoreAugmentation.howAuth)
		addMethod("api", to: metaType, CoreAugmentation.howApi)
	}

	// MARK: Methods added late

	/// Tells whether a built-in type has been given a method written in
	/// the language since the runtime was created. A short way that
	/// answers for a value of an exact built-in type without a method
	/// lookup has to ask this first and take the long way when it is
	/// true.
	public var builtinTypesAreAugmented: Bool {
		classSupport.builtinsAugmented
	}

	// Tells whether two values a method table can hold are made of the
	// same code: the body that added the first has run again.
	mutating func isSameCode(_ left: ObjRef, _ right: ObjRef) -> Bool {
		guard heap.isInvocable(.object(left)), heap.isInvocable(.object(right)) else {
			return left == right
		}
		return heap.codeObject(of: left) == heap.codeObject(of: right)
	}

	// Refuses a method a type declares already. What the type inherits
	// under the name does not count, nor does a method written in Swift:
	// which built-in type holds which of those is a matter of this
	// runtime, not of the language. The same code added again is let
	// through: the body that adds it runs each time it is reached.
	mutating func refuseDeclaredMethod(_ name: String, _ code: ObjRef, in type: TypeID, kind: String) throws(Raise) {
		guard let symbol = symbols.lookup(name) else {
			return
		}
		var existing = types.ownMethod(symbol, of: type)
		if let info = types.classInfo(type), let submethod = info.pointee.submethods[symbol] {
			existing = submethod
		}
		let typeName = types.name(of: type)
		if existing.kind != .code, isEnumerationMethod(name, of: type) {
			throw raise(
				ExceptionName("X::Method::Duplicate"),
				"Package '\(typeName)' already has a method '\(name)' (did you mean to declare a multi method?)",
				fields: [
					FaultField("method-type", .string(kind)), FaultField("method", .string(name)),
					FaultField("typename", .string(typeName)),
				]
			)
		}
		guard existing.kind == .code, !isSameCode(existing.code, code) else {
			return
		}
		if heap.isDispatcher(.object(existing.code)) {
			throw raise(.adHoc, "Cannot have a multi candidate for '\(name)' when an only method is also in the package '\(typeName)'")
		}
		throw raise(
			ExceptionName("X::Method::Duplicate"),
			"Package '\(typeName)' already has a method '\(name)' (did you mean to declare a multi method?)",
			fields: [
				FaultField("method-type", .string(kind)), FaultField("method", .string(name)),
				FaultField("typename", .string(typeName)),
			]
		)
	}

	// The methods every enumeration has of its own, whichever type of this
	// runtime keeps them.
	static let enumerationMethodNames: Set<String> = [
		"ACCEPTS", "CALL-ME", "COERCE", "Int", "Numeric", "Real", "Str", "WHICH", "clone", "enums", "gist", "key", "kv", "new", "pair",
		"pick", "pred", "raku", "roll", "succ", "value",
	]

	/// Tells whether a type is an enumeration and a name that of a method
	/// every enumeration declares: a body that adds to the enumeration
	/// cannot declare that one again (`X::Method::Duplicate`), where one
	/// the enumeration only inherits it can.
	///
	/// - Parameters:
	///   - name: The method name.
	///   - type: The type.
	public mutating func isEnumerationMethod(_ name: String, of type: TypeID) -> Bool {
		Runtime.enumerationMethodNames.contains(name) && enumeration(of: type) == type
	}

	// A built-in type was given a method written in the language: the
	// short ways for its values are closed from now on.
	mutating func noteAugmented(_ type: TypeID) {
		if !types.isClass(type) {
			classSupport.builtinsAugmented = true
		}
	}

	/// Adds a method written in the language to a type whose declaration
	/// is complete: a class of a program or a built-in type. Every
	/// existing object of the type and of the types derived from it has
	/// the method from now on.
	///
	/// - Parameters:
	///   - name: The method name.
	///   - type: The type.
	///   - callable: A closure or a code object whose first parameter is
	///     the invocant.
	/// - Throws: ``Raise`` of class `X::Method::Duplicate` when the type
	///   declares a method or a submethod of the name itself, of class
	///   `X::AdHoc` when it declares `multi` candidates under the name,
	///   and when `callable` is not code.
	public mutating func augmentMethod(_ name: String, to type: TypeID, _ callable: Value) throws(Raise) {
		let code = try methodCode(callable, name)
		try refuseDeclaredMethod(name, code, in: type, kind: "method")
		try addCodeMethod(name, to: type, callable)
		noteAugmented(type)
	}

	/// Adds a method to a type whose declaration is complete, as
	/// ``augmentMethod(_:to:_:)`` does, or puts it in the place of the
	/// method the type declares under the name: what the same declaration
	/// does when it runs again.
	///
	/// - Parameters:
	///   - name: The method name.
	///   - type: The type.
	///   - callable: A closure or a code object whose first parameter is
	///     the invocant.
	///   - replacing: True to take the place of a method written in the
	///     language that is no `multi`; a method there is none of, a
	///     `multi` and a method written in Swift are treated as without
	///     it.
	/// - Throws: ``Raise`` as ``augmentMethod(_:to:_:)``, except for the
	///   method that is replaced.
	public mutating func augmentMethod(_ name: String, to type: TypeID, _ callable: Value, replacing: Bool) throws(Raise) {
		let own = types.ownMethod(symbols.intern(name), of: type)
		guard replacing, own.kind == .code, !heap.isDispatcher(.object(own.code)) else {
			try augmentMethod(name, to: type, callable)
			return
		}
		_ = try methodCode(callable, name)
		try addCodeMethod(name, to: type, callable)
		noteAugmented(type)
	}

	/// Adds a submethod to a class whose declaration is complete. A
	/// `BUILD` or a `TWEAK` added this way is part of the construction of
	/// every object made afterwards, a `DESTROY` of the end of every
	/// object collected afterwards.
	///
	/// - Throws: ``Raise`` as ``augmentMethod(_:to:_:)``, and of class
	///   `X::NYI` for a built-in type, which keeps no submethods.
	public mutating func augmentSubmethod(_ name: String, to type: TypeID, _ callable: Value) throws(Raise) {
		let code = try methodCode(callable, name)
		guard types.isClass(type) else {
			throw raise(.notYetImplemented, "Adding a submethod to the built-in type \(types.name(of: type)) not yet implemented. Sorry.")
		}
		try refuseDeclaredMethod(name, code, in: type, kind: "submethod")
		try addSubmethod(name, to: type, callable)
	}

	/// Adds a `multi` candidate to a method of a type whose declaration
	/// is complete. The classes derived from the type whose own
	/// candidates under the name stand beside the inherited ones get the
	/// candidate too.
	///
	/// - Returns: The dispatcher that is the method of that name.
	/// - Throws: ``Raise`` of class `X::AdHoc` when the type declares a
	///   method of the name that is no `multi`, and of class `X::NYI` when
	///   that method is written in Swift.
	@discardableResult
	public mutating func augmentMultiMethod(_ name: String, to type: TypeID, _ candidate: Value) throws(Raise) -> Value {
		let code = try methodCode(candidate, name)
		let symbol = symbols.intern(name)
		let own = types.ownMethod(symbol, of: type)
		if own.kind == .native {
			throw raise(
				.notYetImplemented,
				"Adding a multi candidate to the built-in method '\(name)' of \(types.name(of: type)) not yet implemented. Sorry."
			)
		}
		var hasOnly = own.kind == .code && !heap.isDispatcher(.object(own.code))
		if let info = types.classInfo(type), info.pointee.submethods[symbol] != nil {
			hasOnly = true
		}
		if hasOnly {
			throw raise(
				.adHoc, "Cannot have a multi candidate for '\(name)' when an only method is also in the package '\(types.name(of: type))'")
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(code))
		let dispatcher = heap.keep(try methodDispatcher(named: name, in: type))
		try putCandidate(.object(code), into: dispatcher)
		noteRoleMethod(code, named: name, in: type)
		noteLateMember(.candidate, name: symbol, code: code, in: type)
		// The dispatchers of derived classes were filled when they were
		// made; they are not asked again what they inherit.
		var raw = 1
		let count = types.count
		while raw <= count {
			let other = TypeID(raw: UInt32(raw))
			raw += 1
			if other != type, takesCandidates(symbol, of: other, from: type) {
				try putCandidate(.object(code), into: .object(types.ownMethod(symbol, of: other).code))
			}
		}
		noteAugmented(type)
		return dispatcher
	}

	// Gives a dispatcher a candidate, in the place of the one made of the
	// same code when it has one: the body that adds the candidate has run
	// again. The dispatcher and the candidate are rooted by the caller.
	mutating func putCandidate(_ candidate: Value, into dispatcher: Value) throws(Raise) {
		let old = heap.field(dispatcher.ref, DispatcherLayout.candidates)
		var found = -1
		var index = 0
		if old.isObject {
			while index < heap.listCount(old.ref) && found < 0 {
				let other = heap.listSlot(old.ref, Int64(index))
				if other.isObject && isSameCode(other.ref, candidate.ref) {
					found = index
				}
				index += 1
			}
		}
		guard found >= 0 else {
			try addCandidate(candidate, to: dispatcher)
			return
		}
		if heap.listSlot(old.ref, Int64(found)) == candidate {
			// The very closure the dispatcher has: nothing it remembers
			// is out of date.
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let fresh = heap.keep(makeEmptyList(type: .list, capacity: heap.listCount(old.ref)))
		index = 0
		while index < heap.listCount(old.ref) {
			listPush(fresh, index == found ? candidate : heap.listSlot(old.ref, Int64(index)))
			index += 1
		}
		heap.setField(dispatcher.ref, DispatcherLayout.candidates, fresh)
		// Both tables describe the old set.
		heap.setField(dispatcher.ref, DispatcherLayout.order, .absent)
		heap.setField(dispatcher.ref, DispatcherLayout.cache, .absent)
	}

	// Tells whether the dispatcher a type has under a name began with the
	// candidates of the one `type` has: each class on the way from it up
	// to `type` that declares the name has a dispatcher that took the
	// `proto` of the next, which is what a dispatcher does that was made
	// to stand beside what its class inherits.
	mutating func takesCandidates(_ name: Symbol, of other: TypeID, from type: TypeID) -> Bool {
		var current = other
		var steps = 0
		// A linearization is far shorter; the bound ends a walk through
		// tables that are not what they should be.
		while steps < 4096 {
			steps += 1
			let own = types.ownMethod(name, of: current)
			guard own.kind == .code, heap.isDispatcher(.object(own.code)) else {
				return false
			}
			let members = types.mro(of: current)
			var next = TypeID.null
			var position = 1
			while position < members.count {
				if types.ownMethod(name, of: members[position]).isPresent {
					next = members[position]
					break
				}
				position += 1
			}
			guard next != .null else {
				return false
			}
			let inherited = types.ownMethod(name, of: next)
			guard inherited.kind == .code, heap.isDispatcher(.object(inherited.code)),
				isHandedOnProto(heap.field(own.code, DispatcherLayout.proto), heap.field(inherited.code, DispatcherLayout.proto))
			else {
				return false
			}
			if next == type {
				return true
			}
			current = next
		}
		return false
	}

	// Tells whether the `proto` of a dispatcher is the one the dispatcher
	// it inherits from handed on, or would hand on now: the same closure;
	// one made of the same code, when the body that declares the `proto`
	// has run again since; or none, when the dispatcher was made before
	// the class it inherits from had its candidates. A dispatcher whose
	// class declares a `proto` of its own has another.
	mutating func isHandedOnProto(_ own: Value, _ inherited: Value) -> Bool {
		if own == inherited || own.isAbsent {
			return true
		}
		guard own.isObject, inherited.isObject else {
			return false
		}
		return isSameCode(own.ref, inherited.ref)
	}

	/// Makes every dispatcher forget the choices it remembers and the
	/// order it sorted its candidates in. Called when what a value passes
	/// for has changed for a type that may have values already: a class
	/// was given a role after its declaration was complete.
	public mutating func forgetDispatcherChoices() {
		heap.forgetDispatcherChoices()
	}

	// MARK: Required attributes and accessors

	/// Makes an attribute required: the construction of an object fails
	/// unless the attribute has been given a value by the time the `BUILD`
	/// of its class, or the named arguments of the constructor, are done.
	///
	/// - Parameters:
	///   - index: The index of the attribute among those of the class.
	///   - type: The class.
	///   - reason: The reason the declaration gives, shown in the
	///     failure; empty for none.
	///   - isRequired: False takes the requirement back.
	/// - Throws: ``Raise`` when the class has no such attribute.
	public mutating func requireAttribute(_ index: Int, of type: TypeID, reason: String = "", isRequired: Bool = true) throws(Raise) {
		guard let info = types.classInfo(type), index >= 0, index < info.pointee.attributes.count else {
			throw fail(.invalidOperand, "A required attribute has to be an attribute of the class")
		}
		info.pointee.attributes[index].isRequired = isRequired
		info.pointee.attributes[index].requiredReason = isRequired ? reason : ""
		types.classesChanged()
	}

	/// Tells whether an attribute is required, and the reason its
	/// declaration gives.
	///
	/// - Returns: `nil` for an attribute that is not required or does not
	///   exist; otherwise the reason, empty for none.
	public func requirement(ofAttribute index: Int, of type: TypeID) -> String? {
		guard let info = types.classInfo(type), index >= 0, index < info.pointee.attributes.count,
			info.pointee.attributes[index].isRequired
		else {
			return nil
		}
		return info.pointee.attributes[index].requiredReason
	}

	// The failure of a construction that left a required attribute
	// without a value.
	mutating func attributeRequired(_ index: Int, of type: TypeID) -> Raise {
		guard let info = types.classInfo(type), index >= 0, index < info.pointee.attributes.count else {
			return fail(.invalidOperand, "A required attribute has to be an attribute of the class")
		}
		let name = info.pointee.attributes[index].declaration.variableName
		let reason = info.pointee.attributes[index].requiredReason
		if reason.isEmpty {
			return raise(
				ExceptionName("X::Attribute::Required"),
				"The attribute '\(name)' is required, but you did not provide a value for it.",
				fields: [FaultField("name", .string(name)), FaultField("why", .integer(1))]
			)
		}
		return raise(
			ExceptionName("X::Attribute::Required"),
			"The attribute '\(name)' is required because \(reason),\nbut you did not provide a value for it.",
			fields: [FaultField("name", .string(name)), FaultField("why", .string(reason))]
		)
	}

	/// Tells whether the accessor of an attribute gives the container:
	/// the attribute was declared `is rw`, or its class was and the
	/// attribute was not declared `is readonly`. The class counts as it
	/// is now, so a trait given to it behind the attribute counts too.
	///
	/// - Parameters:
	///   - index: The index of the attribute among those of the class.
	///   - type: The class that declares the attribute.
	public func accessorIsRW(ofAttribute index: Int, of type: TypeID) -> Bool {
		guard let info = types.classInfo(type), index >= 0, index < info.pointee.attributes.count else {
			return false
		}
		let declaration = info.pointee.attributes[index].declaration
		if declaration.isReadonly {
			return false
		}
		return declaration.isRW || info.pointee.isRW
	}

	// MARK: Traits of a class

	/// Marks a class `is rw`: see ``accessorIsRW(ofAttribute:of:)``.
	public mutating func setClassRW(_ type: TypeID) {
		types.classInfo(type)?.pointee.isRW = true
	}

	/// Tells whether the body of a class has run to its end: the class is
	/// complete, and objects of it may exist. False for a class that is
	/// only declared so far, and for a type that is no class.
	public func isClassComplete(_ type: TypeID) -> Bool {
		types.classInfo(type)?.pointee.isComposed ?? false
	}

	/// Tells whether a class was declared `is rw`.
	public func isClassRW(_ type: TypeID) -> Bool {
		types.classInfo(type)?.pointee.isRW ?? false
	}

	/// Marks a class `is hidden`: a method that hands its call on to the
	/// next one in line passes the methods of the class by. A plain call
	/// finds them as before.
	public mutating func setClassHidden(_ type: TypeID) {
		types.classInfo(type)?.pointee.isHidden = true
	}

	/// Tells whether a class was declared `is hidden`.
	public func isClassHidden(_ type: TypeID) -> Bool {
		types.classInfo(type)?.pointee.isHidden ?? false
	}

	/// Records that a class hides one of the classes it inherits from
	/// (`hides Parent`): in an object of the class, or of a class derived
	/// from it, a call handed on passes the methods of the parent by.
	/// The parent has to be given as a parent as well; this adds none.
	public mutating func hide(_ parent: TypeID, in type: TypeID) {
		guard let info = types.classInfo(type), !info.pointee.hides.contains(parent) else {
			return
		}
		info.pointee.hides.append(parent)
	}

	// MARK: The version of a type

	/// Records what the declaration of a type says about its version
	/// (`class A:ver<1.2>:auth<me>:api<2>`). The metaobject answers with
	/// it: `.^ver`, `.^auth`, `.^api`. Nothing else reads it: the name of
	/// the type and its place among the types stay what they are, and a
	/// type that inherits from this one, or does it, has no version by
	/// that.
	///
	/// - Parameters:
	///   - type: The type.
	///   - ver: The version, an object the type keeps alive from now on;
	///     ``Value/absent`` when the declaration names none.
	///   - auth: Who the type is by; empty when the declaration names
	///     none.
	///   - api: The interface the type promises, as text; empty when the
	///     declaration names none.
	public mutating func setTypeVersion(_ type: TypeID, ver: Value, auth: String, api: String) {
		guard types.isValid(type) else {
			return
		}
		// Stored without a container: the record is not a variable.
		types.storage.pointee.versions.pointee[type.raw] = TypeVersion(version: heap.decont(ver), authority: auth, api: api)
	}

	/// What ``setTypeVersion(_:ver:auth:api:)`` recorded for a type.
	///
	/// - Returns: `nil` for a type whose declaration named none of the
	///   three.
	public func typeVersion(of type: TypeID) -> (ver: Value, auth: String, api: String)? {
		guard let found = types.storage.pointee.versions.pointee[type.raw] else {
			return nil
		}
		return (ver: found.version, auth: found.authority, api: found.api)
	}

	// MARK: Parents a role brings

	/// Records the classes a role was declared to inherit from (`role R
	/// is P`). A role inherits nothing itself: every class that does the
	/// role gets them as parents, and so does the class that stands in for
	/// the role where it is used as one.
	///
	/// - Parameters:
	///   - parents: The classes, in declaration order.
	///   - role: A role; for a parameterization, the role it was made
	///     from is given the parents. Any other type is left alone.
	public mutating func setRoleParents(_ parents: [TypeID], of role: TypeID) {
		let group = types.roleGroup(of: role)
		guard group != .null, let info = types.roleInfo(group) else {
			return
		}
		info.pointee.parents = parents
		info.pointee.parentVariants = []
	}

	/// Records the classes one body of a role was declared to inherit
	/// from. Several bodies under one name (`role R is A`, `role R[::T]
	/// is B`) each have parents of their own; a use of the role brings
	/// those of the first body recorded here that takes as many
	/// arguments as the use gives. Two bodies that take the same number
	/// of arguments and differ in the types they ask for are not told
	/// apart.
	///
	/// The role without arguments passes for the parents of the body that
	/// takes none, for what they inherit from and for the roles they do:
	/// `R ~~ A`. Recorded twice, the same parents for the same numbers
	/// change nothing.
	///
	/// - Parameters:
	///   - parents: The classes, in declaration order.
	///   - role: A role; for a parameterization, the role it was made
	///     from is given the parents. Any other type is left alone.
	///   - minimum: The fewest arguments the body takes.
	///   - maximum: The most arguments the body takes; `nil` for a body
	///     that takes any number.
	public mutating func addRoleParents(_ parents: [TypeID], of role: TypeID, minimum: Int, maximum: Int?) {
		let group = types.roleGroup(of: role)
		guard group != .null, let info = types.roleInfo(group), !parents.isEmpty else {
			return
		}
		let lowest = UInt32(clamping: minimum)
		let highest = maximum.map { UInt32(clamping: $0) } ?? UInt32.max
		if info.pointee.parentVariants.isEmpty, !info.pointee.parents.isEmpty {
			// Parents given before without a body: they stay those of
			// every use no body recorded later answers for.
			let all = RoleParentVariant(minimum: 0, maximum: UInt32.max, first: 0, count: UInt32(info.pointee.parents.count))
			info.pointee.parentVariants.append(all)
		}
		for variant in info.pointee.parentVariants where variant.minimum == lowest && variant.maximum == highest {
			let known = info.pointee.parents[Int(variant.first) ..< Int(variant.first + variant.count)]
			if Array(known) == parents {
				return
			}
		}
		let variant = RoleParentVariant(
			minimum: lowest, maximum: highest, first: UInt32(info.pointee.parents.count), count: UInt32(parents.count))
		info.pointee.parents.append(contentsOf: parents)
		info.pointee.parentVariants.append(variant)
		if lowest == 0, roleParents(of: group) == parents {
			passFor(parents: parents, group)
			// A choice among `multi` candidates remembered for the type
			// object of the role may have been another before.
			forgetDispatcherChoices()
		}
	}

	/// Records what the text of a role shows it gives and asks for; `nil`
	/// takes the record away, for a role given another body since.
	///
	/// - Parameters:
	///   - facts: What the compiler that declares the role has found.
	///   - role: A role; for a parameterization, the role it was made
	///     from. Any other type is left alone.
	public mutating func setRoleFacts(_ facts: RoleFacts?, of role: TypeID) {
		let group = types.roleGroup(of: role)
		guard group != .null, let info = types.roleInfo(group) else {
			return
		}
		info.pointee.facts = facts
	}

	/// What ``setRoleFacts(_:of:)`` recorded for a role; `nil` for a role
	/// nobody described and for a type that is not a role.
	public func roleFacts(of role: TypeID) -> RoleFacts? {
		let group = types.roleGroup(of: role)
		guard group != .null, let info = types.roleInfo(group) else {
			return nil
		}
		return info.pointee.facts
	}

	// Makes a role pass for the classes it was declared to inherit from:
	// each of them, what it inherits from, and the roles it does. Only the
	// role itself is changed; a class that does it has the parents as its
	// own.
	func passFor(parents: [TypeID], _ role: TypeID) {
		for parent in parents {
			for member in types.mro(of: parent) where member != .any && member != .mu && member != role {
				types.appendConformance(member, to: role)
			}
			for done in types.conformances(of: parent) where done != role {
				types.appendConformance(done, to: role)
			}
		}
	}

	/// The classes a role was declared to inherit from; empty for a role
	/// declared with none and for a type that is not a role. For a role
	/// with several bodies, the parents of the body that takes as many
	/// arguments as the role has: none for the role as declared, those it
	/// was made with for a parameterization.
	public func roleParents(of role: TypeID) -> [TypeID] {
		let given = role == types.roleGroup(of: role) ? 0 : (types.roleInfo(role)?.pointee.arguments.count ?? 0)
		return roleParents(of: role, argumentCount: given)
	}

	/// The classes a role brings as parents when it is used with a number
	/// of arguments: see ``addRoleParents(_:of:minimum:maximum:)``.
	///
	/// - Parameters:
	///   - role: A role or a parameterization of one; any other type has
	///     no parents to bring.
	///   - argumentCount: How many arguments the use gives.
	public func roleParents(of role: TypeID, argumentCount: Int) -> [TypeID] {
		let group = types.roleGroup(of: role)
		guard group != .null, let info = types.roleInfo(group) else {
			return []
		}
		if info.pointee.parentVariants.isEmpty {
			return info.pointee.parents
		}
		let given = UInt32(clamping: argumentCount)
		for variant in info.pointee.parentVariants where variant.minimum <= given && given <= variant.maximum {
			return Array(info.pointee.parents[Int(variant.first) ..< Int(variant.first + variant.count)])
		}
		return []
	}

	/// The parents one role brings to a class that does it with a number
	/// of arguments: those of the role, then those of the roles it does.
	/// What a compiler asks while the role with its arguments is not made
	/// yet; for roles that exist, ``parentsBrought(byRoles:)``.
	public func parentsBrought(byRole role: TypeID, argumentCount: Int) -> [TypeID] {
		var result = roleParents(of: role, argumentCount: argumentCount)
		for source in types.conformances(of: role) {
			for parent in roleParents(of: source) where !result.contains(parent) {
				result.append(parent)
			}
		}
		return result
	}

	/// The parents some roles bring to a class that does them: those of
	/// each role and of the roles that role does, every class once, in the
	/// order of the roles. Whoever declares the class adds them to the
	/// parents the class names itself.
	public func parentsBrought(byRoles roles: [TypeID]) -> [TypeID] {
		var result: [TypeID] = []
		for role in roles {
			var sources = [role]
			sources.append(contentsOf: types.conformances(of: role))
			for source in sources {
				for parent in roleParents(of: source) where !result.contains(parent) {
					result.append(parent)
				}
			}
		}
		return result
	}

	// Gives a class the parents a role it is about to compose brings and
	// the class does not inherit from yet. Whoever declared the class has
	// usually added them already, and there is nothing to do. Otherwise
	// the linearization of the class is worked out anew, which is only
	// sound while nothing depends on the old one: no class inherits from
	// this one, and no object of it can exist.
	mutating func adoptParents(of role: TypeID, into type: TypeID) throws(Raise) {
		try adoptParents(parentsBrought(byRoles: [role]), into: type)
	}

	// The same for parents named one by one: those of a role, or the type
	// a role takes as a parameter and inherits from (`role R[::T] is T`),
	// which is known only where the body of the role runs.
	mutating func adoptParents(_ brought: [TypeID], into type: TypeID) throws(Raise) {
		let members = types.mro(of: type)
		if let mixed = types.classInfo(type)?.pointee.mixinBase, mixed != .null, brought.contains(mixed) {
			// A role that inherits from the very type it is mixed into:
			// the mixin would name that type as a parent twice.
			throw raise(.adHoc, "Package '\(types.name(of: type))' already has parent '\(types.name(of: mixed))'")
		}
		var missing: [TypeID] = []
		for parent in brought where !members.contains(parent) && !missing.contains(parent) {
			missing.append(parent)
		}
		guard !missing.isEmpty, let info = types.classInfo(type) else {
			return
		}
		guard !types.mayHaveInstances(type), !types.isInherited(type) else {
			throw raise(
				.notYetImplemented,
				"A parent brought by a role to a class that is already in use (\(types.name(of: type))) not yet implemented. Sorry."
			)
		}
		// A class declared without a parent has `Any` for one, which
		// every class brought here inherits from anyway.
		var parents = types.parents(of: type)
		if parents == [.any] {
			parents = []
		}
		parents.append(contentsOf: missing)
		do {
			try types.setParents(parents, of: type)
		} catch {
			throw raise(.adHoc, "Could not build C3 linearization: ambiguous hierarchy")
		}
		refreshRepresentation(of: type, info)
		types.classesChanged()
	}

	// MARK: Declaration in steps

	/// How far the declaration of a class has come; `nil` for a type that
	/// is not a class of a program.
	public func declarationState(of type: TypeID) -> ClassDeclarationState? {
		guard types.isValid(type), let info = types.classInfo(type) else {
			return nil
		}
		return info.pointee.declarationState
	}

	/// Records how far the declaration of a class has come. A class made
	/// by ``declareClass(name:parents:)`` starts as
	/// ``ClassDeclarationState/closed``; a compiler that reads the body
	/// afterwards sets ``ClassDeclarationState/open`` in between.
	public mutating func setDeclarationState(_ state: ClassDeclarationState, of type: TypeID) {
		types.classInfo(type)?.pointee.declarationState = state
	}

	/// Tells whether a class can be declared to inherit from a type: any
	/// type but a class whose own declaration is not complete, a stub
	/// included.
	public func canBeInherited(_ type: TypeID) -> Bool {
		guard types.isValid(type) else {
			return false
		}
		guard let info = types.classInfo(type) else {
			return true
		}
		return info.pointee.declarationState == .closed
	}

	/// Declares a class whose body is not known yet (`class A { ... }`).
	/// The type and its type object are the ones the class has for good:
	/// ``completeClass(_:parents:)`` fills in this very type.
	///
	/// - Parameters:
	///   - name: The name of the class.
	///   - parents: The parents the stub names; `Any` when empty.
	///   - isFoundByName: False for a class no lookup by name may give;
	///     see ``declareClass(name:parents:isFoundByName:)``.
	/// - Returns: The type, in the state ``ClassDeclarationState/stub``.
	/// - Throws: ``TypeDefinitionError`` as
	///   ``declareClass(name:parents:isFoundByName:)``.
	public mutating func declareClassStub(name: String, parents: [TypeID] = [], isFoundByName: Bool = true) throws -> TypeID {
		let type = try declareClass(name: name, parents: parents, isFoundByName: isFoundByName)
		types.classInfo(type)?.pointee.declarationState = .stub
		return type
	}

	/// Gives a class whose declaration is not complete its parents: the
	/// full list, those a stub named first. The method resolution order
	/// and the representation of the instances are worked out anew. The
	/// state of the declaration stays what it is; the caller sets it.
	///
	/// - Parameters:
	///   - type: A class in the state ``ClassDeclarationState/stub`` or
	///     ``ClassDeclarationState/open``.
	///   - parents: The direct parents in declaration order; `Any` when
	///     empty.
	/// - Throws: ``TypeDefinitionError`` when a parent is unknown, when
	///   the class would inherit from itself, and when the parents have no
	///   consistent linearization. The class is then as it was.
	public mutating func completeClass(_ type: TypeID, parents: [TypeID]) throws {
		guard let info = types.classInfo(type) else {
			throw TypeDefinitionError.unknownParent(type)
		}
		precondition(info.pointee.declarationState != .closed, "the parents of a complete class cannot change")
		try types.setParents(parents.isEmpty ? [.any] : parents, of: type)
		refreshRepresentation(of: type, info)
		types.classesChanged()
	}
}

extension TypeTable {
	// Replaces the parents of a type nothing inherits from yet, and
	// works its linearization out anew. The roles the type does itself
	// stay.
	mutating func setParents(_ parents: [TypeID], of type: TypeID) throws {
		for parent in parents {
			guard isValid(parent) else {
				throw TypeDefinitionError.unknownParent(parent)
			}
			if parent == type || mro(of: parent).contains(type) {
				throw TypeDefinitionError.inconsistentHierarchy(name: name(of: type))
			}
		}
		guard let linearization = linearize(type, parents: parents) else {
			throw TypeDefinitionError.inconsistentHierarchy(name: name(of: type))
		}
		let own = conformances(of: type)
		let entry = record(type)
		let capacity = max(linearization.count, 1)
		let mro = UnsafeMutablePointer<TypeID>.allocate(capacity: capacity)
		var index = 0
		while index < linearization.count {
			mro[index] = linearization[index]
			index += 1
		}
		entry.pointee.mro.deallocate()
		entry.pointee.mro = mro
		entry.pointee.mroCount = linearization.count
		entry.pointee.conformCount = linearization.count
		entry.pointee.conformCapacity = capacity
		entry.pointee.parents = parents
		for parent in parents {
			for role in conformances(of: parent) {
				appendConformance(role, to: type)
			}
		}
		for role in own {
			appendConformance(role, to: type)
		}
		markDescendant(type)
		// What any cache holds for the type was found by the old order.
		storage.pointee.epoch &+= 1
		classesChanged()
		if let info = classInfo(type), info.pointee.isLaidOut {
			// The classes that came into the linearization have a class
			// in use below them now.
			markHeir(type)
		}
		inheritFinalization(type)
	}

	// Tells whether any other type has `type` in its linearization.
	func isInherited(_ type: TypeID) -> Bool {
		let table = storage.pointee
		var index = 1
		while index < table.count {
			let entry = table.records + index
			if index != Int(type.raw) {
				var position = 1
				while position < entry.pointee.mroCount {
					if entry.pointee.mro[position] == type {
						return true
					}
					position += 1
				}
			}
			index += 1
		}
		return false
	}

	/// The method resolution order of a type without the classes a call
	/// handed on passes by: those declared `is hidden`, and those a class
	/// in front of them in the order was declared to hide.
	public func unhiddenLinearization(of type: TypeID) -> [TypeID] {
		var result: [TypeID] = []
		var hidden: [TypeID] = []
		for member in mro(of: type) {
			let info = classInfo(member)
			if !(info?.pointee.isHidden ?? false) && !hidden.contains(member) {
				result.append(member)
			}
			if let info {
				hidden.append(contentsOf: info.pointee.hides)
			}
		}
		return result
	}

	// Tells whether a call handed on in an object of `type` passes the
	// member at `position` of its linearization by.
	func isPassedBy(_ members: [TypeID], at position: Int) -> Bool {
		let member = members[position]
		if classInfo(member)?.pointee.isHidden ?? false {
			return true
		}
		var index = 0
		while index < position {
			if let info = classInfo(members[index]), info.pointee.hides.contains(member) {
				return true
			}
			index += 1
		}
		return false
	}
}

extension Heap {
	// Takes from every dispatcher its sorted candidates and its
	// remembered choices; each works them out again on its next call.
	// The cells are walked as the sweep walks them. A dispatcher nothing
	// refers to any more is changed too, which harms nothing.
	mutating func forgetDispatcherChoices() {
		let end = smallTop
		var granule = Heap.firstGranule
		while granule < end {
			let header = headerPointer(granule)
			let size = Int(header.pointee.sizeGranules)
			precondition(size > 0, "RakuKit heap: a cell of length zero; the heap is corrupted")
			forgetChoices(ofCellAt: granule)
			granule += size
		}
		var index = 0
		while index < largeCount {
			if largeRecords[index].state == LargeRecord.live {
				forgetChoices(ofCellAt: Int(largeRecords[index].start))
			}
			index += 1
		}
	}

	mutating func forgetChoices(ofCellAt granule: Int) {
		let header = headerPointer(granule)
		let type = header.pointee.typeID.raw
		guard type != 0, type != Heap.poisonedTypeID, header.pointee.payloadKind.raw == PayloadKind.dispatcher.raw,
			Int(header.pointee.fieldCount) > DispatcherLayout.cache
		else {
			return
		}
		let dispatcher = ObjRef(index: UInt32(granule))
		setField(dispatcher, DispatcherLayout.order, .absent)
		setField(dispatcher, DispatcherLayout.cache, .absent)
	}
}

enum CoreAugmentation {
	// See `Runtime.augmentMethodRoutineName`.
	static func addMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "augment-method", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "augment-method")
		let name = try CoreClasses.nameArgument(&runtime, arguments[1], "augment-method")
		try runtime.augmentMethod(name, to: type, arguments[2])
		return arguments[2]
	}

	// See `Runtime.augmentSubmethodRoutineName`.
	static func addSubmethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "augment-submethod", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "augment-submethod")
		let name = try CoreClasses.nameArgument(&runtime, arguments[1], "augment-submethod")
		try runtime.augmentSubmethod(name, to: type, arguments[2])
		return arguments[2]
	}

	// See `Runtime.augmentMultiMethodRoutineName`.
	static func addMultiMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "augment-multi-method", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "augment-multi-method")
		let name = try CoreClasses.nameArgument(&runtime, arguments[1], "augment-multi-method")
		return try runtime.augmentMultiMethod(name, to: type, arguments[2])
	}

	// See `Runtime.requireAttributeRoutineName`.
	static func requireAttribute(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1 || arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "require-attribute takes the key of an attribute and, when the trait has one, its argument")
		}
		let key = try CoreClasses.keyArgument(&runtime, arguments[0], "require-attribute")
		var reason = ""
		var isRequired = true
		if arguments.count == 2 {
			let given = runtime.heap.decont(arguments[1])
			if runtime.heap.isStr(given) {
				reason = runtime.heap.string(of: given)
				isRequired = !reason.isEmpty
			} else {
				isRequired = try runtime.truth(of: given)
			}
		}
		try runtime.requireAttribute(key.index, of: key.owner, reason: reason, isRequired: isRequired)
		return arguments[0]
	}

	// `.^mro_unhidden`: the type objects of the method resolution order
	// without the classes a call handed on passes by.
	static func howUnhiddenMro(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = CoreClasses.subject(&runtime, arguments)
		let members = runtime.types.unhiddenLinearization(of: type)
		return CoreClasses.typeObjects(&runtime, members)
	}

	// `.^ver`: the version the declaration of the type named. A type of
	// a program declared without one answers with the type object `Mu`; a
	// type the runtime brings with the version of the language it belongs
	// to, as text.
	static func howVer(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = CoreClasses.subject(&runtime, arguments)
		if let found = runtime.typeVersion(of: type), !found.ver.isAbsent {
			return found.ver
		}
		if type != .null, !runtime.types.isClass(type), !runtime.types.isRole(type), !runtime.types.isSubset(type) {
			return runtime.heap.makeStr("6.c")
		}
		return .object(runtime.types.typeObject(of: .mu))
	}

	// `.^auth`: who the type is by; an empty string when its declaration
	// did not say.
	static func howAuth(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = CoreClasses.subject(&runtime, arguments)
		return runtime.heap.makeStr(runtime.typeVersion(of: type)?.auth ?? "")
	}

	// `.^api`: the interface the type promises; an empty string when its
	// declaration did not say.
	static func howApi(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = CoreClasses.subject(&runtime, arguments)
		return runtime.heap.makeStr(runtime.typeVersion(of: type)?.api ?? "")
	}

	// See `Runtime.accessorIsRWRoutineName`.
	static func accessorIsRW(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "accessor-is-rw", &runtime)
		let key = try CoreClasses.keyArgument(&runtime, arguments[0], "accessor-is-rw")
		return .bool(runtime.accessorIsRW(ofAttribute: key.index, of: key.owner))
	}
}
