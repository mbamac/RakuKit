// The code generator: private methods and trust.
//
// A private method is given to its class by a native of its own, into a
// row no call by name reads (`Runtime.addPrivateMethodRoutineName`). A call
// names the class when it is compiled: the class around the call, or the
// one written in front of the name. The class, the invocant and the name
// go to a native that answers with the code, and the code is called like
// any value, so the arguments take the ways every call has.
//
// What can be said while the unit is compiled is said then: a call of a
// method the class around it does not have, and a call by a qualified name
// from code the class does not trust. Both need what every class of the
// unit declares, wherever the call stands, so the classes are walked once,
// when they are declared (`notePrivateParts`).

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// MARK: What the unit says of each class

	// The private methods a role gives a class, the roles it does
	// included, as far as the unit shows them. Nil for a role with several
	// candidates and for one declared elsewhere: what such a role gives is
	// known only when it is composed.
	func privateMethodsGiven(by role: TypeID, _ runtime: borrowing Runtime, depth: Int = 0) -> Set<String>? {
		guard let declarations = roleDeclarations[role.raw], declarations.count == 1, depth < 32 else {
			return nil
		}
		let declaration = declarations[0]
		var given: Set<String> = []
		for done in declaration.roles {
			if environment.isTypeCapture(named: done.name.text, from: declaration.body.scope) {
				return nil
			}
			guard let inner = roleGroup(done, from: declaration.body.scope, runtime) else {
				continue
			}
			guard let more = privateMethodsGiven(by: inner, runtime, depth: depth + 1) else {
				return nil
			}
			given.formUnion(more)
		}
		for method in TreeSurvey.methods(in: declaration.body.statements)
		where method.isPrivate && method.scope == nil && !CodeGenerator.isStub(method) {
			if let name = method.name {
				given.insert(name)
			}
		}
		return given
	}

	// Remembers the private methods a body gives a class, the ones of the
	// roles named with it included, and tells the runtime whom the class
	// trusts. `body` is the body of the class or one that adds to it;
	// `outer` is the scope the declaration stands in.
	@inline(never)
	mutating func notePrivateParts(
		of body: Block,
		roles: [TypeConstraint],
		named name: Name,
		_ type: TypeID,
		from outer: ScopeID,
		_ runtime: inout Runtime
	) throws {
		var names = privateNames[type.raw] ?? []
		for method in TreeSurvey.methods(in: body.statements) where method.isPrivate && method.scope == nil {
			if let declared = method.name {
				names.insert(declared)
			}
		}
		var isOpen = false
		for written in roles {
			if environment.isTypeCapture(named: written.name.text, from: outer) {
				isOpen = true
				continue
			}
			// A built-in role that brings no methods has no private ones.
			guard let role = roleGroup(composedRole(written, from: outer, runtime), from: outer, runtime) else {
				continue
			}
			if let given = privateMethodsGiven(by: role, runtime) {
				names.formUnion(given)
			} else {
				isOpen = true
			}
		}
		var trusts: [TrustDeclaration] = []
		TreeSurvey.visit(body.statements, reach: .unit) { expression in
			switch expression.kind {
			case .trustDeclaration(let trust):
				// A class nested in this one has its own.
				if trust.truster == name || trust.truster.text == name.text {
					trusts.append(trust)
				}
			case .alsoTrait:
				// `also does Role`: a role the head of the declaration
				// does not name.
				isOpen = true
			default:
				break
			}
		}
		privateNames[type.raw] = names
		if isOpen {
			openPrivateNames.insert(type.raw)
		}
		for trust in trusts {
			declareTrust(trust, by: type, from: body.scope, &runtime)
		}
	}

	// `trusts Type` and `trusts GLOBAL`, told to the runtime. A package
	// that is no type is kept here: only code of the unit stands in its
	// block. Nothing stands in a subset or an enumeration, which the
	// runtime may not know yet at this point: trusting one changes nothing.
	@inline(never)
	mutating func declareTrust(_ trust: TrustDeclaration, by type: TypeID, from scope: ScopeID, _ runtime: inout Runtime) {
		let name = trust.trusted.name.text
		if name == "GLOBAL" {
			runtime.declareTrust(of: nil, by: type)
			return
		}
		guard let trusted = typeID(named: name, from: scope, runtime) else {
			if var package = environment.packagePrefix(ofPackageNamed: name, from: scope), package.hasSuffix("::") {
				package.removeLast(2)
				trustedPackages[type.raw, default: []].insert(package)
			}
			return
		}
		runtime.declareTrust(of: trusted, by: type)
	}

	// `trusts Type` where it stands: the class was told when it was
	// declared, wherever the statement stands in its body. A statement the
	// walk of the declaration did not give to this class is told here.
	@inline(never)
	mutating func emitTrustDeclaration(_ declaration: TrustDeclaration, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		if let type = currentClass {
			declareTrust(declaration, by: type, from: lexicalScope, &runtime)
		}
		builder.emit(.loadNil, target)
	}

	// MARK: Declarations

	// `method !name`, `submethod !name` and a lone `multi method !name`,
	// which are one thing: the class gets the code under the private name.
	// `type` is nil in the body of a role, where the class is the one the
	// role is being composed into.
	@inline(never)
	mutating func emitPrivateMethod(
		_ method: MethodDeclaration,
		named name: String,
		_ type: TypeID?,
		at position: Int,
		_ runtime: inout Runtime
	) throws {
		// Nothing dispatches among private methods: a candidate alone is
		// compiled as the method it is.
		var single = method
		single.multiplicity = .single
		let native = try memberNative(.privateMethod, at: position, runtime)
		let function = try compileMethod(single, handlesTraits: true, &runtime)
		setLine(position)
		if CodeGenerator.hasLateTraits(custom: method.customTraits, builtin: method.builtinTraits, signature: method.signature) {
			try emitMethodWithTraits(single, function, native, type, name: name, at: position, &runtime)
			if type != nil {
				// The traits run in the scope of the body.
				spoilEarlyBuild()
			}
			return
		}
		try emitClassCall(native, type, name: name, function: function, at: position)
		noteEarlyMember(native, type, name: name, function, at: position, runtime)
	}

	// MARK: Calls

	// `invocant!name(…)`, `invocant!Type::name(…)`, `invocant!"text"(…)`.
	@inline(never)
	mutating func emitPrivateMethodCall(_ call: PrivateMethodCall, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		try emitCall(.privateMethod(call), call.arguments, at: call.nameRange.lowerBound, into: target, &runtime)
	}

	// The class the text of a private call stands in, when it is a class.
	func privateCallSiteClass(_ site: PrivateCallSite, _ runtime: borrowing Runtime) -> TypeID? {
		guard !site.isRole else {
			return nil
		}
		return currentClass ?? typeID(named: site.name.text, runtime)
	}

	// The head of a call of a private method: the code in the first
	// register of the window, the invocant, without its container, in the
	// second. The registers the lookup takes lie above the window and are
	// free again afterwards.
	@inline(never)
	mutating func emitPrivateCallee(_ call: PrivateMethodCall, into window: Register, at position: Int, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.privateMethodRoutineName) else {
			throw internalError("The runtime cannot find a private method", at: position)
		}
		var writtenName: String?
		if case .name(let name) = call.method {
			writtenName = name
		}
		// The class whose private method is meant; nil for the class a
		// role is being composed into, which the body of the role knows
		// when it runs.
		var owner: TypeID?
		if let qualifier = call.qualifier {
			guard let named = typeID(named: qualifier.name.text, runtime) else {
				if isPackageWithoutType(qualifier.name.text, runtime) {
					throw untrustedByPackage(qualifier.name.text, method: writtenName ?? "", at: position)
				}
				throw SyntaxError(.undeclared(what: "Type", symbol: qualifier.name.text), at: qualifier.range.lowerBound, in: source)
			}
			// Asked before anything is said about the method itself.
			try requireTrust(for: call, named: writtenName ?? "", in: named, at: position, runtime)
			owner = named
		} else {
			guard let site = call.site else {
				throw internalError("A call of a private method without a package", at: position)
			}
			if !site.isRole {
				guard let found = privateCallSiteClass(site, runtime) else {
					throw internalError("The class '\(site.name.text)' around a call of a private method is unknown", at: position)
				}
				if let writtenName {
					try requirePrivateMethod(writtenName, in: found, at: position, runtime)
				}
				owner = found
			}
		}
		let invocant = window.advanced(by: 1)
		try emitValue(call.invocant, into: invocant, &runtime)
		builder.emit(.decont, invocant, invocant)
		let mark = nextRegister
		let lookup = try allocate(3, at: position)
		try emitClassObject(owner, into: lookup, at: position)
		builder.emit(.move, lookup.advanced(by: 1), invocant)
		switch call.method {
		case .name(let name):
			builder.emitLoadInt(lookup.advanced(by: 2), Int64(runtime.symbols.intern(name).id))
		case .text(let text):
			try emitValue(text, into: lookup.advanced(by: 2), &runtime)
			builder.emit(.decont, lookup.advanced(by: 2), lookup.advanced(by: 2))
		case .code(let code):
			throw internalError("A private method is called by its name", at: code.range.lowerBound)
		}
		setLine(position)
		builder.emitCallNative(native, lookup, argumentCount: 3)
		builder.emit(.move, window, lookup)
		release(to: mark)
	}

	// Refuses a call by a qualified name from code the class does not
	// trust: the class itself may call, and the types it names with
	// `trusts`; the code of a role never may, whoever is trusted.
	@inline(never)
	func requireTrust(for call: PrivateMethodCall, named name: String, in owner: TypeID, at position: Int, _ runtime: borrowing Runtime) throws {
		var callerName = packageName(around: lexicalScope)
		var allowed = false
		if let site = call.site {
			if site.isRole {
				callerName = site.name.text
			} else if let caller = privateCallSiteClass(site, runtime) {
				callerName = runtime.types.name(of: caller)
				allowed = runtime.isTrusted(caller, by: owner)
			}
		} else {
			// Outside of every class; the code of a module is not the
			// code `trusts GLOBAL` means.
			allowed = callerName == "GLOBAL" ? runtime.isTrusted(nil, by: owner)
				: trustedPackages[owner.raw]?.contains(callerName) ?? false
		}
		guard !allowed else {
			return
		}
		let ownerName = runtime.types.name(of: owner)
		throw SyntaxError(
			.custom(
				typeName: "X::Method::Private::Permission",
				fields: [
					SyntaxError.Field("method", .string(name)),
					SyntaxError.Field("source-package", .string(ownerName)),
					SyntaxError.Field("calling-package", .string(callerName)),
				],
				message: "Cannot call private method '\(name)' on package '\(ownerName)' because it does not trust the '\(callerName)' package."
			),
			at: position,
			in: source
		)
	}

	// Tells whether a name that is no type is that of a package: one the
	// unit declares, or the one the names of existing types stand in
	// (`X` of `X::AdHoc`). Asked only where a call is about to be refused.
	@inline(never)
	func isPackageWithoutType(_ name: String, _ runtime: borrowing Runtime) -> Bool {
		if environment.globalPackageHolds(name) || environment.packagePrefix(ofPackageNamed: name, from: lexicalScope) != nil {
			return true
		}
		let prefix = name + "::"
		var raw: UInt32 = 1
		let last = UInt32(runtime.types.count)
		while raw <= last {
			if runtime.types.name(of: TypeID(raw: raw)).hasPrefix(prefix) {
				return true
			}
			raw += 1
		}
		return false
	}

	// The failure of a private call that names a package which is no
	// class: such a package trusts nobody.
	@inline(never)
	func untrustedByPackage(_ owner: String, method name: String, at position: Int) -> SyntaxError {
		let callerName = packageName(around: lexicalScope)
		return SyntaxError(
			.custom(
				typeName: "X::Method::Private::Permission",
				fields: [
					SyntaxError.Field("method", .string(name)),
					SyntaxError.Field("source-package", .string(owner)),
					SyntaxError.Field("calling-package", .string(callerName)),
				],
				message: "Cannot call private method '\(name)' on package '\(owner)' because it does not trust the '\(callerName)' package."
			),
			at: position,
			in: source
		)
	}

	// Refuses a call of a private method the class around it does not
	// have: neither declared in the unit, by the class, one of its roles
	// or a body that adds to it, nor given to it before the unit.
	@inline(never)
	func requirePrivateMethod(_ name: String, in type: TypeID, at position: Int, _ runtime: borrowing Runtime) throws {
		if privateNames[type.raw]?.contains(name) == true || openPrivateNames.contains(type.raw) {
			return
		}
		if runtime.privateMethod(named: name, in: type) != nil {
			return
		}
		let typeName = runtime.types.name(of: type)
		throw SyntaxError(
			.custom(
				typeName: "X::Method::NotFound",
				fields: [
					SyntaxError.Field("method", .string(name)),
					SyntaxError.Field("typename", .string(typeName)),
					SyntaxError.Field("private", .boolean(true)),
				],
				message: "No such private method '!\(name)' for invocant of type '\(typeName)'"
			),
			at: position,
			in: source
		)
	}
}
