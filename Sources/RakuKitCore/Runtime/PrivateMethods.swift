// Private methods and trust.
//
// A private method (`method !name`) lives in a row of its class
// (`ClassRecord.privateMethods`), apart from the methods a call by name
// finds: nothing is inherited, no cache is involved, and no introspection
// of methods shows it. A role gives its private methods to the class it is
// composed into, like its other methods; one the class declares itself
// stays.
//
// A call (`self!name`, `$o!Type::name`) names the class when it is compiled:
// the class its text stands in, or the one written. The generator loads
// that class, the invocant and the name and asks `privateMethodRoutineName`
// for the code, which it then calls like any value. In a role the class is
// the one the role is being composed into, known when the body of the role
// runs.
//
// Whether a call by a qualified name is allowed is settled while the
// program is compiled: a class lists the types it trusts
// (`ClassRecord.trusted`), and the generator asks `isTrusted`.

extension Runtime {
	/// The name of the native function that gives a class a private
	/// method while its body runs. Three arguments: the type object, the
	/// name, a string without the `!`, and the closure. Returns the
	/// closure. No program can write the name.
	public static let addPrivateMethodRoutineName = "add private method"

	/// The name of the native function that adds a private method to a
	/// class whose declaration is complete. The arguments and the result
	/// of ``addPrivateMethodRoutineName``; it fails when the class has a
	/// private method of the name made of other code.
	public static let augmentPrivateMethodRoutineName = "augment private method"

	/// The name of the native function that finds the private method a
	/// call names. Three arguments: the type object of the class, the
	/// invocant, and the name, as the number of its symbol or as a string.
	/// Returns the code. It fails when the invocant does not pass for the
	/// class and when the class has no such method.
	public static let privateMethodRoutineName = "private method"

	// What stands in front of the name of a private method of a built-in
	// type among the methods of that type (`addPrivateMethod`).
	static let builtinPrivatePrefix = "!"

	/// Installs the native functions of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCorePrivateMethods() {
		registerRoutine(Runtime.addPrivateMethodRoutineName, CorePrivateMethods.add)
		registerRoutine(Runtime.augmentPrivateMethodRoutineName, CorePrivateMethods.augment)
		registerRoutine(Runtime.privateMethodRoutineName, CorePrivateMethods.find)
		let metaType = classSupport.metaType
		addMethod("find_private_method", to: metaType, CorePrivateMethods.howFindPrivateMethod)
		addMethod("private_methods", to: metaType, CorePrivateMethods.howPrivateMethods)
		addMethod("add_private_method", to: metaType, CorePrivateMethods.howAddPrivateMethod)
	}

	/// Gives a class a private method. A method the class declares takes
	/// the place of one a role gave it under the name; while the body of
	/// a role adds its methods to the class, a name the class has
	/// declared itself is left alone.
	///
	/// - Parameters:
	///   - name: The method name, without the `!`.
	///   - type: A class.
	///   - callable: A closure or a code object; its first parameter is
	///     the invocant. The class keeps it alive.
	/// - Throws: ``Raise`` when `callable` is not code or `type` is not a
	///   class.
	public mutating func addPrivateMethod(_ name: String, to type: TypeID, _ callable: Value) throws(Raise) {
		let code = try methodCode(callable, name)
		guard let info = types.classInfo(type) else {
			// A built-in type has no row of private methods: the method
			// is kept among its own under a name no call by name can
			// write, the name with its `!`.
			types.addMethod(.codeObject(code), named: symbols.intern(Runtime.builtinPrivatePrefix + name), to: type)
			return
		}
		types.addPrivateMethod(
			code, named: symbols.intern(name), to: type, from: info.pointee.memberRole, isLate: !info.pointee.bodyIsOpen)
	}

	/// Adds a private method to a class whose declaration is complete.
	///
	/// - Throws: ``Raise`` as ``addPrivateMethod(_:to:_:)``, and of class
	///   `X::AdHoc` when the class has a private method of the name
	///   already. The same code added again is let through: the body that
	///   adds it runs each time it is reached.
	public mutating func augmentPrivateMethod(_ name: String, to type: TypeID, _ callable: Value) throws(Raise) {
		let code = try methodCode(callable, name)
		if let symbol = symbols.lookup(name) {
			let existing = types.privateMethod(symbol, of: type)
			if !existing.isNull && !isSameCode(existing, code) {
				throw raise(.adHoc, "Private method '\(name)' already declared in package \(types.name(of: type))")
			}
		}
		try addPrivateMethod(name, to: type, callable)
	}

	/// The private method a class has under a name: one it declares or one
	/// a role gave it, never one of a parent.
	///
	/// - Returns: The code, kept alive by the class, or nil.
	public func privateMethod(named name: String, in type: TypeID) -> Value? {
		if types.classInfo(type) == nil {
			// A built-in type keeps a private method it was given under
			// the name with its mark; the bare name need not exist.
			guard let hidden = symbols.lookup(Runtime.builtinPrivatePrefix + name) else {
				return nil
			}
			let entry = types.ownMethod(hidden, of: type)
			return entry.kind == .code ? .object(entry.code) : nil
		}
		guard let symbol = symbols.lookup(name) else {
			return nil
		}
		let code = types.privateMethod(symbol, of: type)
		return code.isNull ? nil : .object(code)
	}

	/// The names of the private methods of a class, without the `!`, in
	/// the order they were added.
	public func privateMethodNames(of type: TypeID) -> [String] {
		guard let info = types.classInfo(type) else {
			return []
		}
		return info.pointee.privateMethods.map { symbols.name(of: $0.name) }
	}

	/// Makes a class trust a type: code that stands in that type may call
	/// the private methods of the class by a qualified name
	/// (`$o!Class::name`).
	///
	/// - Parameters:
	///   - trusted: The type, or nil for the code that stands in no
	///     package at all.
	///   - owner: The class that trusts.
	/// - Returns: False when `owner` is no class.
	@discardableResult
	public mutating func declareTrust(of trusted: TypeID?, by owner: TypeID) -> Bool {
		guard let info = types.classInfo(owner) else {
			return false
		}
		if let trusted {
			if !info.pointee.trusted.contains(trusted) {
				info.pointee.trusted.append(trusted)
			}
		} else {
			info.pointee.trustsGlobal = true
		}
		return true
	}

	/// Tells whether code that stands in a type may call the private
	/// methods of a class by a qualified name: the class itself may, and
	/// exactly the types it trusts. A class derived from a trusted one, or
	/// one nested in it, may not.
	///
	/// - Parameters:
	///   - caller: The type whose body the call stands in, or nil for a
	///     call outside of every package.
	///   - owner: The class named by the call.
	public func isTrusted(_ caller: TypeID?, by owner: TypeID) -> Bool {
		if caller == owner {
			return true
		}
		guard let info = types.classInfo(owner) else {
			return false
		}
		guard let caller else {
			return info.pointee.trustsGlobal
		}
		return info.pointee.trusted.contains(caller)
	}

	// The failure of a call of a private method the class does not have.
	@inline(never)
	mutating func privateMethodNotFound(_ name: String, in type: TypeID) -> Raise {
		let typeName = types.name(of: type)
		return raise(
			.methodNotFound,
			"No such private method '!\(name)' for invocant of type '\(typeName)'",
			fields: [
				FaultField("method", .string(name)),
				FaultField("typename", .string(typeName)),
				FaultField("private", .boolean(true)),
			]
		)
	}
}

enum CorePrivateMethods {
	// See `Runtime.addPrivateMethodRoutineName`.
	static func add(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "add-private-method", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "add-private-method")
		let name = try CoreClasses.nameArgument(&runtime, arguments[1], "add-private-method")
		// A class built by a metaclass of the program has a metaobject
		// from its declaration on; that one is told, and does the step.
		if !runtime.types.metaObject(of: type).isNull,
			try runtime.handToMetaclass("add_private_method", of: type, [arguments[0], arguments[1], arguments[2]])
		{
			return arguments[2]
		}
		try runtime.addPrivateMethod(name, to: type, arguments[2])
		return arguments[2]
	}

	// `.^add_private_method(name, code)`: the step of a declaration while
	// the body of the class runs, and a private method added to a
	// complete class otherwise. Returns the code.
	static func howAddPrivateMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(4, arguments, "add_private_method", &runtime)
		let type = CoreClasses.subject(&runtime, arguments)
		let name = try runtime.stringify(arguments[2])
		guard type != .null, runtime.types.isClass(type) else {
			throw runtime.methodNotFound(runtime.symbols.intern("add_private_method"), arguments[0])
		}
		if let info = runtime.types.classInfo(type), info.pointee.bodyIsOpen || info.pointee.memberRole != .null {
			try runtime.addPrivateMethod(name, to: type, arguments[3])
		} else {
			try runtime.augmentPrivateMethod(name, to: type, arguments[3])
		}
		return arguments[3]
	}

	// See `Runtime.augmentPrivateMethodRoutineName`.
	static func augment(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "augment-private-method", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "augment-private-method")
		let name = try CoreClasses.nameArgument(&runtime, arguments[1], "augment-private-method")
		try runtime.augmentPrivateMethod(name, to: type, arguments[2])
		return arguments[2]
	}

	// See `Runtime.privateMethodRoutineName`. The way of a call whose name
	// was known when it was compiled touches the row of the class and
	// nothing else.
	static func find(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = runtime.heap.typeID(of: arguments[0])
		let name = arguments[2]
		if name.isInt, arguments.count == 3 {
			let invocantType = runtime.heap.typeID(of: arguments[1])
			if invocantType == type || (invocantType != .null && runtime.types.isSubtype(invocantType, of: type)) {
				let code = runtime.types.privateMethod(Symbol(id: UInt32(truncatingIfNeeded: name.intValue)), of: type)
				if !code.isNull {
					return .object(code)
				}
			}
		}
		return try findInFull(&runtime, arguments)
	}

	// The same with a name computed by the program, and every failure.
	@inline(never)
	static func findInFull(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "private-method", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "private-method")
		let invocant = runtime.heap.decont(arguments[1])
		let written = runtime.heap.decont(arguments[2])
		let name: String
		if written.isInt {
			name = runtime.symbols.name(of: Symbol(id: UInt32(truncatingIfNeeded: written.intValue)))
		} else {
			name = try runtime.stringify(written)
		}
		var code = ObjRef.null
		if let symbol = runtime.symbols.lookup(name) {
			code = runtime.types.privateMethod(symbol, of: type)
		}
		if code.isNull, runtime.types.classInfo(type) == nil, let hidden = runtime.symbols.lookup(Runtime.builtinPrivatePrefix + name) {
			// A built-in type that was given a private method.
			let entry = runtime.types.ownMethod(hidden, of: type)
			if entry.kind == .code {
				code = entry.code
			}
		}
		guard !code.isNull else {
			throw runtime.privateMethodNotFound(name, in: type)
		}
		// The method takes its invocant unchecked, as every method does:
		// a call by name has found it by the type of the invocant. Here
		// the class comes from the text of the call, so the invocant is
		// checked against it.
		let invocantType = runtime.heap.typeID(of: invocant)
		guard invocantType != .null, runtime.types.isSubtype(invocantType, of: type) else {
			throw runtime.raise(
				.typeCheckBindingParameter,
				"Type check failed in binding to parameter '<anon>'; expected \(runtime.types.name(of: type)) but got \(runtime.describeForMessage(invocant))"
			)
		}
		return .object(code)
	}

	// `.^find_private_method(name)`: the code, or `Mu` when the class has
	// no private method of the name.
	static func howFindPrivateMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "find_private_method", &runtime)
		let name = try runtime.stringify(arguments[2])
		let type = CoreClasses.subject(&runtime, arguments)
		return runtime.privateMethod(named: name, in: type) ?? .object(runtime.types.typeObject(of: .mu))
	}

	// `.^private_methods`: the private methods of the class itself, in
	// the order they were added.
	static func howPrivateMethods(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = CoreClasses.subject(&runtime, arguments)
		var methods: [Value] = []
		if let info = runtime.types.classInfo(type) {
			for method in info.pointee.privateMethods {
				methods.append(.object(method.code))
			}
		}
		// The methods are kept alive by their class.
		return runtime.makeList(methods)
	}
}
