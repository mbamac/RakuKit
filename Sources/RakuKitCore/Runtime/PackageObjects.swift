// A module or a package as a value.
//
// `module M { }` and `package P { }` declare no class, and the name of
// either may still stand where a value is expected (`M.^name`, `M.HOW`).
// What stands there is a type object of a type made for the package: it
// has the name of the package, inherits from `Any` and has no instances,
// and its metaobject is of the kind that goes with the declaration,
// `ModuleHOW` or `PackageHOW`. A package that only exists because
// something is declared under a longer name (`A` after `class A::B { }`)
// is a package of the second kind.
//
// The type is kept under a name no program can write, so that no lookup
// of a type by the name of the package finds it: the name of a package
// goes on meaning what it meant wherever a type is looked up. The
// symbols of a package are not reached through the object.

extension Runtime {
	// What goes in front of the name of a package in the name its type
	// is kept under.
	static let packageObjectPrefix = "package object "

	/// The type that stands for a package used as a value, the same one
	/// every time for one full name; made the first time it is asked for.
	///
	/// - Parameters:
	///   - name: The full name of the package (`A::B`).
	///   - isModule: True for a package declared with `module`; false for
	///     one declared with `package` and for one nothing declares. Nil
	///     leaves a type that exists as it is, and makes a new one that of
	///     a package.
	/// - Returns: The type. Its metaobject is of the kind asked for.
	/// - Throws: ``Raise`` when the type cannot be defined.
	public mutating func packageObjectType(named name: String, isModule: Bool? = nil) throws(Raise) -> TypeID {
		let key = Runtime.packageObjectPrefix + name
		var type = findType(named: key) ?? .null
		if type == .null {
			type = try defineUnnamedType(name: name, parents: [.any])
			typeNames[symbols.intern(key)] = type
		} else if isModule == nil {
			return type
		}
		let kindName = Runtime.metaPackagePrefix + (isModule == true ? "ModuleHOW" : "PackageHOW")
		guard let kind = findType(named: kindName) else {
			return type
		}
		let held = types.metaObject(of: type)
		if !held.isNull, heap.header(of: held).typeID == kind {
			return type
		}
		// The type roots its metaobject, and the table of types the type
		// object.
		let object = heap.allocate(type: kind, fieldCount: MetaObjectLayout.fieldCount)
		heap.setField(object, MetaObjectLayout.type, .object(types.typeObject(of: type)))
		types.setMetaObject(object, of: type)
		return type
	}

	// Whether a metaobject is that of a module or a package, which holds
	// no methods and has none added. Mutating only so that a caller
	// holding the runtime hands it over as it is.
	mutating func isPackageMetaObject(_ how: Value) -> Bool {
		let held = heap.decont(how)
		guard held.isObject else {
			return false
		}
		let kind = heap.typeID(of: held)
		return findType(named: Runtime.metaPackagePrefix + "ModuleHOW") == kind
			|| findType(named: Runtime.metaPackagePrefix + "PackageHOW") == kind
	}

	// Gives the metaobject of a package the answers that differ from
	// those of a class: a package has no version, no author and no
	// interface, and neither a package nor a module has an order of
	// classes, roles or methods; each says so the way a missing method
	// does. Called once, when the runtime is created, behind everything
	// else.
	mutating func installCorePackageObjects() {
		if let kind = findType(named: Runtime.metaPackagePrefix + "PackageHOW") {
			addMethod("ver", to: kind, CorePackageObjects.absentVer)
			addMethod("auth", to: kind, CorePackageObjects.absentAuth)
			addMethod("api", to: kind, CorePackageObjects.absentApi)
		}
		for name in ["ModuleHOW", "PackageHOW"] {
			guard let kind = findType(named: Runtime.metaPackagePrefix + name) else {
				continue
			}
			addMethod("mro", to: kind, CorePackageObjects.absentMro)
			addMethod("roles", to: kind, CorePackageObjects.absentRoles)
			addMethod("methods", to: kind, CorePackageObjects.absentMethods)
		}
	}

	// A role has no order of classes either: the classes that do it have
	// one, and the class that stands in for it, which this question does
	// not make. Called once, when the runtime is created, behind
	// everything else, so that the numbers of the native functions before
	// it stay as they are.
	mutating func installCoreRoleOrders() {
		for name in ["ParametricRoleGroupHOW", "ParametricRoleHOW", "CurriedRoleHOW"] {
			guard let kind = findType(named: Runtime.metaPackagePrefix + name) else {
				continue
			}
			addMethod("mro", to: kind, CorePackageObjects.absentMro)
		}
	}
}

enum CorePackageObjects {
	static func absentMro(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.methodNotFound(runtime.symbols.intern("mro"), arguments[0])
	}

	static func absentRoles(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.methodNotFound(runtime.symbols.intern("roles"), arguments[0])
	}

	static func absentMethods(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.methodNotFound(runtime.symbols.intern("methods"), arguments[0])
	}

	static func absentVer(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.methodNotFound(runtime.symbols.intern("ver"), arguments[0])
	}

	static func absentAuth(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.methodNotFound(runtime.symbols.intern("auth"), arguments[0])
	}

	static func absentApi(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.methodNotFound(runtime.symbols.intern("api"), arguments[0])
	}
}
