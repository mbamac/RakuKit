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
// goes on meaning what it meant wherever a type is looked up. What the
// package holds is reached through the object by its name: `WHO` gives
// the `Stash` kept under the full name of the type. A package declared
// with `my` is a type of its own for each declaration; its variables are
// still kept under its full name.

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
	///   - declaration: What tells one declaration of the name from
	///     another, for a package declared with `my`: such a package is
	///     one type per declaration, so two blocks that each declare
	///     `my module M` have two. Nil for a package known by its name
	///     everywhere, which is one type per name.
	/// - Returns: The type. Its metaobject is of the kind asked for.
	/// - Throws: ``Raise`` when the type cannot be defined.
	public mutating func packageObjectType(named name: String, isModule: Bool? = nil, declaration: String? = nil) throws(Raise) -> TypeID {
		var key = Runtime.packageObjectPrefix + name
		if let declaration {
			key += " " + declaration
		}
		var type = findType(named: key) ?? .null
		if type == .null {
			type = try defineUnnamedType(name: name, parents: [.any])
			typeNames[symbols.intern(key)] = type
			if let refusal = findRoutine(Runtime.packageInstanceRoutineName) {
				// A package has no instances, also where it is asked for
				// one as a value (`my $p = P; $p.new`).
				types.addMethod(.nativeFunction(refusal), named: symbols.intern("new"), to: type)
				types.addMethod(.nativeFunction(refusal), named: symbols.intern("bless"), to: type)
			}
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

	/// The name of the routine that answers `new` on a package: always
	/// fails, saying that the type has no instances. One argument or
	/// more, the first of them the package. No program can write the
	/// name.
	public static let packageInstanceRoutineName = "instance of a package"

	// Registers the routine of this file that the types of packages made
	// from now on take as their constructor. Called once, when the
	// runtime is created, behind everything else, so that the native
	// functions before it keep their numbers.
	mutating func installCorePackageInstances() {
		registerRoutine(Runtime.packageInstanceRoutineName, CorePackageObjects.refuseInstance)
		registerRoutine(Runtime.outermostNameRoutineName, CorePackageObjects.outermostName)
		installCoreVariableObjectType()
		if let kind = findType(named: Runtime.metaPackagePrefix + "ModuleHOW") {
			// A module declared without a version has none, as a class
			// has none: it is no type the runtime brings.
			addMethod("ver", to: kind, CorePackageObjects.moduleVer)
		}
	}

	/// The name of the routine that tells what a name without a sigil
	/// stands for in the outermost package (`GLOBAL::Name`, `OUR::Name`
	/// outside of every package) when nothing was known under it while
	/// the code was compiled: a text compiled since may have declared a
	/// class of the name, or a module of the name may have been loaded.
	///
	/// One argument, the name without the package. The result is the
	/// type, the loaded module or the package of that name; failing
	/// those, what the routine of that name returns when called without
	/// arguments. A name nothing has fails as a routine that is not
	/// there. No program can write the name.
	public static let outermostNameRoutineName = "name of the outermost package"

	// `ScalarVAR`: the name of what stands for the container of an item
	// variable when it is asked for as an object. A type below `Scalar`
	// with nothing of its own and no instances: the container of a
	// variable is a `Scalar` and says so. Defined behind every other
	// type of the core, so that their numbers stay what they are.
	mutating func installCoreVariableObjectType() {
		guard findType(named: "ScalarVAR") == nil, let scalar = findType(named: "Scalar") else {
			return
		}
		_ = try? defineType(name: "ScalarVAR", parents: [scalar])
	}

	/// The type that stands for a package a declaration made under a full
	/// name, in this unit or in one before it: a package or a module
	/// that every scope knows by that name. Nil for a name no such
	/// declaration has made a package, and for a package declared with
	/// `my`. Asking makes nothing.
	public func declaredPackageType(named name: String) -> TypeID? {
		guard let type = findType(named: Runtime.packageObjectPrefix + name), !types.metaObject(of: type).isNull else {
			return nil
		}
		return type
	}

	/// Whether a module is declared under a full name: a package known by
	/// its name everywhere that a declaration with `module` made what it
	/// is. False for a plain package, for a class, and for a module
	/// declared with `my`, which no other scope knows.
	public func isDeclaredModule(named name: String) -> Bool {
		guard let type = findType(named: Runtime.packageObjectPrefix + name),
			let kind = findType(named: Runtime.metaPackagePrefix + "ModuleHOW")
		else {
			return false
		}
		let held = types.metaObject(of: type)
		return !held.isNull && heap.header(of: held).typeID == kind
	}

	/// Whether a type stands for a package or a module used as a value.
	public mutating func isPackageObjectType(_ type: TypeID) -> Bool {
		let held = types.metaObject(of: type)
		return !held.isNull && isPackageMetaObject(.object(held))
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
	// See `Runtime.packageInstanceRoutineName`.
	static func refuseInstance(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var name = "?"
		if arguments.count > 0 {
			name = runtime.types.name(of: runtime.heap.typeID(of: runtime.heap.decont(arguments[0])))
		}
		throw runtime.raise(.adHoc, "You cannot create an instance of this type (\(name))")
	}

	// See `Runtime.outermostNameRoutineName`.
	static func outermostName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1, runtime.heap.isStr(runtime.heap.decont(arguments[0])) else {
			throw runtime.fail(.invalidOperand, "\(Runtime.outermostNameRoutineName) needs a name")
		}
		let name = runtime.heap.string(of: runtime.heap.decont(arguments[0]))
		if let type = runtime.findType(named: name), type != .storage {
			return .object(runtime.types.typeObject(of: type))
		}
		if let module = runtime.loadedModulePackage(named: name) {
			return module
		}
		if runtime.isKnownPackage(name), let type = try? runtime.packageObjectType(named: name) {
			return .object(runtime.types.typeObject(of: type))
		}
		if let held = runtime.existingGlobalVariable(name) {
			// A constant of the package, kept under its bare name. A name
			// that was only asked about holds nothing.
			let constant = runtime.heap.decont(held)
			if runtime.heap.isDefined(constant) {
				return constant
			}
		}
		if let held = runtime.existingGlobalVariable("&" + name) {
			let routine = runtime.heap.decont(held)
			if runtime.heap.isDefined(routine) {
				// Rooted by the package for as long as the call runs.
				return try runtime.call(routine)
			}
		}
		throw runtime.raise(.adHoc, "Could not find symbol '&\(name)' in '\(Runtime.globalPackageName)'")
	}

	// `.^ver` of a module: the version its declaration gave it, or the
	// type object `Mu`.
	static func moduleVer(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = CoreClasses.subject(&runtime, arguments)
		if let found = runtime.typeVersion(of: type), !found.ver.isAbsent {
			return found.ver
		}
		return .object(runtime.types.typeObject(of: .mu))
	}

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
