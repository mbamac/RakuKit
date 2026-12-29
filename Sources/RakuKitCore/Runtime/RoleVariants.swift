// The bodies of a role as types of their own, and the methods a body is
// given after its declaration.
//
// A role under a name is a group of bodies, and a class that does the role
// runs the body that takes the arguments it wrote. Nearly nothing ever asks
// for one body alone, so a body is a candidate of the dispatcher of the group
// and nothing else. The few things that do ask (`R.^candidates`, a trait of
// the program on one declaration of the role, `.^add_method` on what such a
// trait is handed) get a type made on the spot: a role named like its group,
// which remembers the group and the place of the body among the bodies. The
// same body gives the same type every time.
//
// A method added to a body after its declaration is kept with the group, by
// the place of the body. A class gets it when the body has run for the class:
// the classes that took the body in before do not have it.

extension Runtime {
	/// The name of the native function that gives the type standing for
	/// one body of a role. Two arguments: the role, and the code of the
	/// body or a closure of it. Returns the type object, or the role
	/// itself when it has no body made of that code. No program can
	/// write the name.
	public static let roleVariantRoutineName = "role variant"

	/// The name of the native function behind a role written with
	/// arguments given by name (`R[5, :a(1)]`). Its arguments: the role,
	/// the number of arguments given by name, each of those as its name, a
	/// `Str`, and its value, then the arguments given by position. Returns
	/// the type object of the parameterization. No program can write the
	/// name.
	public static let parameterizeByNameRoutineName = "parameterize by name"

	// The arguments a body of a role is called with behind the class: a
	// list of those given by position, or, for a role with arguments
	// given by name, the record of a call with both. Either flattens into
	// the call of the body. The result is not rooted.
	mutating func bodyArguments(of role: TypeID) -> Value {
		let named = namedRoleArguments(of: role)
		guard !named.isEmpty else {
			return makeList(roleArguments(of: role))
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let record = heap.keep(.object(heap.allocate(type: .storage, fieldCount: CallRecordLayout.fieldCount)))
		let positional = makeList(roleArguments(of: role))
		heap.setField(record.ref, CallRecordLayout.positional, positional)
		let values = makeEmptyList(type: .list, capacity: named.count)
		heap.setField(record.ref, CallRecordLayout.named, values)
		var bytes: [UInt8] = []
		for given in named {
			listPush(values, given.value)
			withUnsafeBytes(of: symbols.intern(given.name).id) { bytes.append(contentsOf: $0) }
		}
		let cell = heap.makeBytes(bytes)
		heap.setField(record.ref, CallRecordLayout.names, .object(cell))
		return record
	}

	// How many bodies a role has been given.
	func roleBodyCount(_ role: TypeID) -> Int {
		let group = types.roleGroup(of: role)
		guard group != .null, let info = types.roleInfo(group), !info.pointee.dispatcher.isNull else {
			return 0
		}
		let candidates = heap.field(info.pointee.dispatcher, DispatcherLayout.candidates)
		return heap.isList(candidates) ? heap.listCount(candidates.ref) : 0
	}

	/// Tells whether a type stands for one body of a role
	/// (``roleVariant(of:place:)``).
	public func isRoleVariant(_ type: TypeID) -> Bool {
		guard let info = types.roleInfo(type) else {
			return false
		}
		return info.pointee.variantPlace != 0
	}

	/// The type that stands for one body of a role: what `R.^candidates`
	/// lists. It is a role named like the role it belongs to and passes for
	/// that role; the same body gives the same type every time.
	///
	/// - Parameters:
	///   - role: A role, or a parameterization of one.
	///   - place: The place of the body among the bodies of the role in
	///     the order they were added, counted from 1.
	/// - Throws: ``Raise`` when the role has no such body.
	public mutating func roleVariant(of role: TypeID, place: Int) throws(Raise) -> TypeID {
		let group = types.roleGroup(of: role)
		guard group != .null, let info = types.roleInfo(group), place >= 1, place <= roleBodyCount(group) else {
			throw fail(.invalidOperand, "The role \(types.name(of: role)) has no body number \(place)")
		}
		if place <= info.pointee.variants.count, info.pointee.variants[place - 1] != .null {
			return info.pointee.variants[place - 1]
		}
		let made = try defineUnnamedType(name: types.name(of: group), parents: [.any])
		types.makeRole(made, group: group)
		types.roleInfo(made)?.pointee.variantPlace = UInt32(place)
		// Defining a type may have moved the records of the types.
		if let fresh = types.roleInfo(group) {
			while fresh.pointee.variants.count < place {
				fresh.pointee.variants.append(.null)
			}
			fresh.pointee.variants[place - 1] = made
		}
		// The body passes for its group and for the roles the group
		// does; of the classes the group inherits from, for those this
		// body was declared with.
		types.appendConformance(group, to: made)
		for done in types.conformances(of: group) where !isBroughtByParent(done, of: group) {
			types.appendConformance(done, to: made)
		}
		let parents = roleParents(of: group, argumentCount: fewestArguments(ofBody: place, of: group))
		if !parents.isEmpty {
			passFor(parents: parents, made)
		}
		return made
	}

	// The fewest arguments a body of a role can be used with: the
	// positional parameters that have to be given, without the class in
	// front of them.
	func fewestArguments(ofBody place: Int, of group: TypeID) -> Int {
		guard let info = types.roleInfo(group), !info.pointee.dispatcher.isNull else {
			return 0
		}
		let candidates = heap.field(info.pointee.dispatcher, DispatcherLayout.candidates)
		guard heap.isList(candidates), place >= 1, place <= heap.listCount(candidates.ref) else {
			return 0
		}
		let body = heap.listSlot(candidates.ref, Int64(place - 1))
		guard heap.isInvocable(body) else {
			return 0
		}
		var needed = 0
		for parameter in heap.parameters(of: heap.codeObject(of: body.ref)) where parameter.kind == .positional && !parameter.isOptional {
			needed += 1
		}
		return max(0, needed - 1)
	}

	// The type that stands for the body made of some code; nil when the
	// role has no body made of it. The body is given as a closure, any
	// closure of that code.
	mutating func roleVariant(of role: TypeID, body: Value) throws(Raise) -> TypeID? {
		let group = types.roleGroup(of: role)
		let wanted = heap.decont(body)
		guard group != .null, let info = types.roleInfo(group), !info.pointee.dispatcher.isNull, heap.isInvocable(wanted) else {
			return nil
		}
		let candidates = heap.field(info.pointee.dispatcher, DispatcherLayout.candidates)
		guard heap.isList(candidates) else {
			return nil
		}
		let code = heap.codeObject(of: wanted.ref)
		var index = 0
		while index < heap.listCount(candidates.ref) {
			let other = heap.listSlot(candidates.ref, Int64(index))
			if heap.isInvocable(other), heap.codeObject(of: other.ref) == code {
				return try roleVariant(of: group, place: index + 1)
			}
			index += 1
		}
		return nil
	}

	/// The types that stand for the bodies of a role, in the order the
	/// bodies were added: `R.^candidates`.
	///
	/// - Parameter role: A role, or a parameterization of one; any other
	///   type has none.
	public mutating func roleVariants(of role: TypeID) throws(Raise) -> [TypeID] {
		var result: [TypeID] = []
		var place = 1
		let count = roleBodyCount(role)
		while place <= count {
			result.append(try roleVariant(of: role, place: place))
			place += 1
		}
		return result
	}

	// The place of the body a role, as it is written, means: the body a
	// type made for one body stands for, the only body of a role that has
	// one, the body that takes the arguments of a parameterization. 0 for
	// a role with several bodies written without saying which.
	//
	// `type`, when given, is the class the body runs for: the first
	// argument of every body.
	mutating func bodyPlace(of role: TypeID, takenBy type: TypeID = .any) throws(Raise) -> Int {
		guard let info = types.roleInfo(role) else {
			return 0
		}
		if info.pointee.variantPlace != 0 {
			return Int(info.pointee.variantPlace)
		}
		let count = roleBodyCount(role)
		if count <= 1 {
			return count
		}
		if info.pointee.group == role && type == .any {
			return 0
		}
		let dispatcher = roleDispatcher(of: role)
		var arguments: [Value] = [.object(types.typeObject(of: type))]
		arguments.append(contentsOf: roleArguments(of: role))
		let plan = try dispatchPlan(dispatcher, arguments, named: namedRoleArguments(of: role))
		guard let chosen = plan.candidates.first else {
			return 0
		}
		return chosen + 1
	}

	/// Gives a body of a role a method after the body was declared. Every
	/// class that takes the body in from now on has the method; a class
	/// that did so before does not.
	///
	/// - Parameters:
	///   - name: The method name.
	///   - role: A type that stands for one body
	///     (``roleVariant(of:place:)``), a role with one body, or a
	///     parameterization, which means the body that takes its
	///     arguments.
	///   - callable: A closure, a code object or a dispatcher whose first
	///     parameter is the invocant. The role keeps it alive.
	///   - isMulti: True to add one candidate of a `multi` method.
	/// - Returns: False, with nothing done, for a role with several bodies
	///   written without saying which is meant.
	/// - Throws: ``Raise`` of class `X::Method::Duplicate` when the body
	///   declares a method of the name or was given one before, and when
	///   `callable` is not code.
	public mutating func addLateRoleMethod(_ name: String, to role: TypeID, _ callable: Value, isMulti: Bool) throws(Raise) -> Bool {
		let code = try methodCode(callable, name)
		let group = types.roleGroup(of: role)
		let place = try bodyPlace(of: role)
		guard group != .null, place > 0, let info = types.roleInfo(group) else {
			return false
		}
		let symbol = symbols.intern(name)
		var index = 0
		while index < info.pointee.lateMethods.count {
			let other = info.pointee.lateMethods[index]
			if other.name == symbol, Int(other.place) == place, isSameCode(other.code, code) {
				// The code that adds the method has run again: a trait
				// on a method of the role runs for every class that
				// does the role.
				info.pointee.lateMethods[index].code = code
				return true
			}
			if other.name == symbol, Int(other.place) == place, !isMulti || !other.isMulti {
				throw duplicateRoleMethod(name, in: group)
			}
			index += 1
		}
		if !isMulti, let facts = info.pointee.facts {
			// What the text of the role declares under the name.
			var position = 0
			while position < facts.given.count {
				if facts.given[position] == name, position >= facts.givenOrigins.count || facts.givenOrigins[position] == group {
					throw duplicateRoleMethod(name, in: group)
				}
				position += 1
			}
		}
		info.pointee.lateMethods.append(RoleLateMethod(name: symbol, code: code, place: UInt32(place), isMulti: isMulti))
		return true
	}

	mutating func duplicateRoleMethod(_ name: String, in role: TypeID) -> Raise {
		let typeName = types.name(of: role)
		return raise(
			ExceptionName("X::Method::Duplicate"),
			"Package '\(typeName)' already has a method '\(name)' (did you mean to declare a multi method?)",
			fields: [
				FaultField("method-type", .string("method")), FaultField("method", .string(name)),
				FaultField("typename", .string(typeName)),
			]
		)
	}

	// The body of a role has run for a class: the class gets the methods
	// the body was given after its declaration. What the class has under
	// a name already stays. Nothing is done, and nothing asked, for a
	// role without such methods.
	mutating func giveLateRoleMethods(of role: TypeID, to type: TypeID) throws(Raise) {
		let group = types.roleGroup(of: role)
		guard group != .null, let info = types.roleInfo(group), !info.pointee.lateMethods.isEmpty else {
			return
		}
		let place = try bodyPlace(of: role, takenBy: type)
		var index = 0
		// The list is read anew each time round: adding a method may run
		// code of the program.
		while index < info.pointee.lateMethods.count {
			let method = info.pointee.lateMethods[index]
			index += 1
			guard Int(method.place) == place else {
				continue
			}
			let name = symbols.name(of: method.name)
			if method.isMulti {
				let scope = heap.openScope()
				defer { heap.closeScope(scope) }
				let dispatcher = heap.keep(try methodDispatcher(named: name, in: type))
				try putCandidate(.object(method.code), into: dispatcher)
				noteRoleMethod(method.code, named: name, in: type)
				continue
			}
			let own = types.ownMethod(method.name, of: type)
			if own.isPresent, !(own.kind == .code && isSameCode(own.code, method.code)) {
				continue
			}
			try addCodeMethod(name, to: type, .object(method.code))
		}
	}

	// MARK: What is no code, as a method

	// The key the code of `methodCalling` is kept under among the values
	// made for native functions: no number of a native function reaches
	// that far.
	static let uncallableMethodKey: UInt32 = Runtime.answeringCodeKey | (1 << 29)

	// A method that calls a value with the arguments it is called with.
	// A value that is no code is taken as a method all the same, and it is
	// the call of the method that fails then, the way a call of that
	// value fails. `value` is rooted by the caller; the result is not.
	mutating func methodCalling(_ value: Value) -> Value {
		let code: ObjRef
		if let root = operatorValues[Runtime.uncallableMethodKey] {
			code = heap.permanentRoot(root).ref
		} else {
			var builder = CodeBuilder(name: "!uncallable", parameterCount: 2)
			CoreFallbacks.declareAnyArguments(&builder)
			let held = builder.captureFresh()
			let window = builder.newRegisters(2)
			builder.emitLoadCapture(window, held)
			builder.emit(.move, window.advanced(by: 1), builder.parameter(1))
			let site = builder.constant(callSite: [.flattened])
			builder.emitCallWith(window, argumentCount: 1, callSite: site)
			builder.emit(.ret, window)
			do {
				code = try builder.finish(&self)
			} catch {
				fatalError("RakuKit: the code that calls what is no code cannot be assembled: \(error)")
			}
			operatorValues[Runtime.uncallableMethodKey] = heap.addPermanentRoot(.object(code))
		}
		return makeClosure(of: code, capturing: [value])
	}
}

enum CoreRoleVariants {
	// See `Runtime.roleVariantRoutineName`.
	static func roleVariant(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "role-variant", &runtime)
		let role = try CoreClasses.typeArgument(&runtime, arguments[0], "role-variant")
		guard let variant = try runtime.roleVariant(of: role, body: arguments[1]) else {
			return arguments[0]
		}
		return .object(runtime.types.typeObject(of: variant))
	}

	// See `Runtime.parameterizeByNameRoutineName`.
	static func parameterizeByName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 2, arguments[1].isInt, arguments[1].intValue >= 0,
			arguments.count >= 2 + 2 * Int(arguments[1].intValue)
		else {
			throw runtime.fail(.invalidOperand, "parameterize-by-name needs a role and its arguments")
		}
		let role = try CoreClasses.typeArgument(&runtime, arguments[0], "parameterize-by-name")
		let namedCount = Int(arguments[1].intValue)
		var named: [(name: String, value: Value)] = []
		var index = 0
		while index < namedCount {
			let name = try CoreClasses.nameArgument(&runtime, arguments[2 + 2 * index], "parameterize-by-name")
			named.append((name: name, value: runtime.heap.decont(arguments[3 + 2 * index])))
			index += 1
		}
		var values: [Value] = []
		index = 2 + 2 * namedCount
		while index < arguments.count {
			values.append(runtime.heap.decont(arguments[index]))
			index += 1
		}
		// The arguments lie in the registers of the call for as long as
		// this runs.
		let made = try runtime.parameterizeRole(role, values, named: named)
		return .object(runtime.types.typeObject(of: made))
	}

	// `.^candidates` of a role: the types that stand for its bodies.
	static func howCandidates(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = CoreClasses.subject(&runtime, arguments)
		guard runtime.types.isRole(type), !runtime.isRoleVariant(type) else {
			throw runtime.methodNotFound(runtime.symbols.intern("candidates"), arguments[0])
		}
		let variants = try runtime.roleVariants(of: type)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: variants.count))
		for variant in variants {
			runtime.listPush(list, .object(runtime.types.typeObject(of: variant)))
		}
		return list
	}

	// `.^add_method(name, code)` and `.^add_multi_method(name, code)`:
	// give a type whose declaration is complete a method, or one more
	// candidate of a `multi` method. The value is what was added. A
	// `FALLBACK` added like this answers for missing names from then on:
	// the change of the method table starts a new epoch, and the answer
	// to "does this class answer for a missing method" is asked again.
	static func addLate(_ runtime: inout Runtime, _ arguments: Arguments, _ operation: String, isMulti: Bool) throws(Raise) -> Value {
		try CoreOperators.expect(4, arguments, operation, &runtime)
		let type = CoreClasses.subject(&runtime, arguments)
		let name = try runtime.stringify(arguments[2])
		let given = runtime.heap.decont(arguments[3])
		if runtime.types.isSubset(type) || runtime.isPackageMetaObject(arguments[0]) {
			// Neither a subset nor a module or a package holds methods.
			throw runtime.methodNotFound(runtime.symbols.intern(operation), arguments[0])
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let isCode = runtime.heap.isInvocable(given) || runtime.heap.isDispatcher(given)
		// What is no code is taken all the same: see `methodCalling`.
		let wrapped = isCode ? given : runtime.methodCalling(given)
		let callable = runtime.heap.keep(wrapped)
		if isCode, let info = runtime.types.classInfo(type), info.pointee.bodyIsOpen || info.pointee.memberRole != .null,
			!runtime.customMetaObject(of: type).isAbsent
		{
			// The step of a declaration, handed here by the metaclass of
			// the class: what the declaration of any class does with a
			// method, a submethod or a candidate, without the checks of
			// one added afterwards.
			if isMulti {
				try runtime.addMultiMethod(name, to: type, callable)
			} else if runtime.types.isSubtype(runtime.heap.typeID(of: given), of: .submethod) {
				try runtime.addSubmethod(name, to: type, callable)
			} else {
				try runtime.addCodeMethod(name, to: type, callable)
			}
			return given
		}
		if runtime.types.isRole(type) {
			guard try runtime.addLateRoleMethod(name, to: type, callable, isMulti: isMulti) else {
				// The role under its name is all of its bodies, and has
				// no methods to add to.
				throw runtime.methodNotFound(runtime.symbols.intern(operation), arguments[0])
			}
			return given
		}
		if isMulti {
			try runtime.augmentMultiMethod(name, to: type, callable)
			return given
		}
		let isSubmethod = isCode && runtime.types.isSubtype(runtime.heap.typeID(of: given), of: .submethod)
		if let symbol = runtime.symbols.lookup(name) {
			// A method the type itself has under the name stands: one
			// written in Swift, and a `multi`, as much as any other.
			let own = runtime.types.ownMethod(symbol, of: type)
			// `Int` has methods of its own that the runtime keeps once,
			// in a type behind it.
			let keptBehind = type == .int && CoreRoleVariants.namesIntDeclares.contains(name)
				&& runtime.types.findMethod(symbol, in: type).kind == .native
			if keptBehind || own.kind == .native || (own.kind == .code && runtime.heap.isDispatcher(.object(own.code))) {
				let typeName = runtime.types.name(of: type)
				throw runtime.raise(
					ExceptionName("X::Method::Duplicate"),
					"Package '\(typeName)' already has a method '\(name)' (did you mean to declare a multi method?)",
					fields: [
						FaultField("method-type", .string(isSubmethod ? "submethod" : "method")), FaultField("method", .string(name)),
						FaultField("typename", .string(typeName)),
					]
				)
			}
		}
		if isSubmethod, runtime.types.isClass(type) {
			try runtime.augmentSubmethod(name, to: type, callable)
			return given
		}
		// A method of another class keeps the type of its invocant, and
		// is held to it at every call.
		let fitting = runtime.heap.keep(isCode ? runtime.methodFitting(type, callable) : callable)
		try runtime.augmentMethod(name, to: type, fitting)
		return given
	}

	// The methods `Int` declares itself in the language, among those the
	// runtime has for every number or every `Cool`: one of these cannot
	// be added to `Int` a second time, while a type beside it takes it.
	static let namesIntDeclares: Set<String> = [
		"abs", "sign", "sqrt", "floor", "ceiling", "round", "is-prime", "Bool", "Int", "Num", "Rat", "FatRat", "WHICH",
	]

	static func howAddMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try addLate(&runtime, arguments, "add_method", isMulti: false)
	}

	static func howAddMultiMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try addLate(&runtime, arguments, "add_multi_method", isMulti: true)
	}
}
