// The code generator: roles, mixins, subsets and the conditions of
// parameters.
//
// A role is declared in the runtime before any code is generated, like a
// class, so that its name is a type everywhere in the unit. Its body is
// compiled as a function of its own: it takes the class the role is composed
// into, then the parameters of the role, and gives the class the methods and
// the attributes of the role. At the entry of the scope the role is declared
// in, the closure of that function is added to the role as a candidate; the
// body itself runs once for every class that does the role, called by the
// code that composes it.
//
// What a method of a role knows about its class it knows from the body
// around it: the class is the first parameter of the body, and the key of
// every attribute the role declares is a variable of the body, which the
// methods capture.
//
// A condition of a parameter (`where`, a literal, a subset as its type) is
// checked by the code of the callee, in its own frame, right after the
// parameter is in place: it sees the parameters in front of it. A `multi`
// candidate that fails a condition hands the call on to the next candidate
// through the record of the call it was given; any other code fails.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// The name the key of an attribute is found by in the body of a role.
	static func roleKeyName(_ name: String, _ sigil: ParameterInfo.Sigil) -> String {
		"attribute key \(sigil.rawValue) \(name)"
	}

	// The name the type a type parameter stands for is found by.
	static func typeCaptureName(_ name: String) -> String {
		"type capture \(name)"
	}

	func compileTimeError(_ typeName: String, _ message: String, at position: Int) -> SyntaxError {
		SyntaxError(.custom(typeName: typeName, fields: [], message: message), at: position, in: source)
	}

	// The error for a type after `does` that is no role: `composer` is the
	// type as written, `target` the class or role that names it.
	@inline(never)
	func notComposable(_ composer: String, by target: String, at position: Int) -> SyntaxError {
		SyntaxError(
			.custom(
				typeName: "X::Composition::NotComposable",
				fields: [
					SyntaxError.Field("target-name", .string(target)),
					SyntaxError.Field("composer", .type(composer)),
				],
				message: "\(composer) is not composable, so \(target) cannot compose it"
			),
			at: position,
			in: source
		)
	}

	// MARK: Declaring the roles and subsets of a unit

	// Declares every role of the unit in the runtime. Several declarations
	// under one name in one scope are the candidates of one role.
	mutating func declareRoles(_ roles: [RoleDeclaration], _ runtime: inout Runtime) throws {
		for declaration in roles {
			let position = declaration.nameRange.lowerBound
			if environment.isAnnouncedType(at: position) {
				// Only announces a role a later declaration defines: no
				// candidate of it.
				continue
			}
			guard let outer = environment.parent(of: declaration.body.scope) else {
				throw internalError("The role '\(declaration.name.text)' stands in no scope", at: position)
			}
			try refuseUnsupportedForms(of: declaration)
			let type: TypeID
			if let existing = environment.declaredClass(named: declaration.name.text, from: outer), runtime.types.isRole(existing) {
				type = existing
			} else if declaration.isAnonymous {
				// A role without a name belongs to no package: its made-up
				// name is all it is called. The scope still knows the type
				// under that name, which is how the body of the role finds
				// itself.
				type = runtime.declareRole(name: declaration.name.text)
				environment.setClass(type, named: declaration.name.text, in: outer)
			} else {
				type = runtime.declareRole(name: environment.packagePrefix(of: outer) + declaration.name.text)
				environment.setClass(type, named: declaration.name.text, in: outer)
			}
			roleTypes[position] = type
			roleDeclarations[type.raw, default: []].append(declaration)
			if !declaration.parents.isEmpty {
				pendingRoleParents.append((role: type, declaration: declaration, outer: outer))
			}
			try declareTypeVersion(declaration.adverbs, of: type, &runtime)
		}
		// The parents that are known already: types of the library and of
		// earlier units.
		try settleRoleParents(isFinal: false, &runtime)
	}

	// Declares every subset of the unit in the runtime, after the classes
	// and roles one of them may refine.
	mutating func declareSubsets(_ subsets: [SubsetDeclaration], _ runtime: inout Runtime) throws {
		for declaration in subsets {
			let position = declaration.nameRange.lowerBound
			var outer = environment.unitScope
			if let constraint = declaration.constraint, let parent = environment.parent(of: constraint.scope) {
				outer = parent
			}
			var base = TypeID.any
			if let written = declaration.baseType {
				guard written.arguments == nil, written.native == nil else {
					throw notYetImplemented("A subset of the type '\(written.text)'", at: written.range.lowerBound)
				}
				// A base written with `:D`, `:U` or a source is a type of
				// its own, which narrows or coerces.
				base = try ensureWrittenType(written, from: outer, &runtime)
			}
			let type = runtime.declareSubset(name: environment.packagePrefix(of: outer) + declaration.name.text, base: base)
			if declaration.constraint != nil {
				environment.setClass(type, named: declaration.name.text, in: outer)
			}
			subsetTypes[position] = type
		}
	}

	// The role a type constraint names, when the generator can tell: the
	// role itself, also for a constraint with arguments.
	func roleGroup(_ constraint: TypeConstraint, from scope: ScopeID, _ runtime: borrowing Runtime) -> TypeID? {
		guard let type = typeID(named: constraint.name.text, from: scope, runtime), runtime.types.isRole(type) else {
			return nil
		}
		return type
	}

	// What is composed for a role written after `does`: the role as
	// written, or, for one of the built-in roles that stand in as types,
	// the role of the prelude that brings its methods
	// (`Runtime.builtinRoleCompanion`), with the same arguments. A
	// built-in role without such a role is left as written and brings
	// nothing.
	func composedRole(_ written: TypeConstraint, from scope: ScopeID, _ runtime: borrowing Runtime) -> TypeConstraint {
		guard !environment.isTypeCapture(named: written.name.text, from: scope),
			let found = typeID(named: written.name.text, from: scope, runtime),
			let companion = runtime.builtinRoleCompanion(of: found)
		else {
			return written
		}
		var composed = written
		composed.name = Name(runtime.types.name(of: companion))
		return composed
	}

	// The methods a role gives a class, as far as the unit shows them:
	// each name with the role that declares it. A method of the role
	// itself hides one of a role it does. Nothing is known about a role
	// with several candidates, or one declared elsewhere.
	func methodsGiven(by role: TypeID, _ runtime: borrowing Runtime, depth: Int = 0) -> [String: TypeID] {
		guard let declarations = roleDeclarations[role.raw], declarations.count == 1, depth < 32 else {
			return [:]
		}
		let declaration = declarations[0]
		var given: [String: TypeID] = [:]
		for done in declaration.roles {
			if let inner = roleGroup(done, from: declaration.body.scope, runtime) {
				for (name, origin) in methodsGiven(by: inner, runtime, depth: depth + 1) where given[name] == nil {
					given[name] = origin
				}
			}
		}
		// A private method goes under its name with the `!`: the two
		// kinds of names never meet.
		for method in TreeSurvey.methods(in: declaration.body.statements)
		where method.scope == nil && (method.multiplicity == .single || method.isPrivate) {
			if let name = method.name, !CodeGenerator.isStub(method) {
				given[method.isPrivate ? "!" + name : name] = role
			}
		}
		for method in TreeSurvey.methods(in: declaration.body.statements) where !method.handles.isEmpty {
			// A term that is no name is refused where the body is compiled.
			for name in (try? delegatedNames(of: method)) ?? [] {
				given[name] = role
			}
		}
		for attribute in TreeSurvey.attributes(in: declaration.body.statements, declaring: declaration.attributeCount) where attribute.hasAccessor {
			given[attribute.variable.name] = role
		}
		return given
	}

	// Tells whether a method is one a role only asks for: its body is
	// `...`, `???` or `!!!` alone.
	static func isStub(_ method: MethodDeclaration) -> Bool {
		guard method.body.statements.count == 1, case .expression(let expression) = method.body.statements[0].kind,
			case .stub = expression.kind
		else {
			return false
		}
		return true
	}

	// The methods a role asks its class for, the roles it does included.
	func methodsRequired(by role: TypeID, _ runtime: borrowing Runtime, depth: Int = 0) -> Set<String> {
		guard let declarations = roleDeclarations[role.raw], declarations.count == 1, depth < 32 else {
			return []
		}
		let declaration = declarations[0]
		var required: Set<String> = []
		for done in declaration.roles {
			if let inner = roleGroup(done, from: declaration.body.scope, runtime) {
				required.formUnion(methodsRequired(by: inner, runtime, depth: depth + 1))
			}
		}
		// A private method a role only asks for is no demand on the class:
		// a call of it fails when it runs.
		for method in TreeSurvey.methods(in: declaration.body.statements) where CodeGenerator.isStub(method) && !method.isPrivate {
			if let name = method.name {
				required.insert(name)
			}
		}
		return required
	}

	// What the generator checks about the roles of a class before any code
	// runs: each is a role, and no two of them give the class a method of
	// one name that the class does not declare itself. The class passes
	// for its roles from here on, so that calls can be checked against it.
	func checkRoles(of declaration: ClassDeclaration, _ type: TypeID, from outer: ScopeID, _ runtime: inout Runtime) throws {
		var own: Set<String> = []
		for method in TreeSurvey.methods(in: declaration.body.statements) {
			if let name = method.name {
				own.insert(method.isPrivate ? "!" + name : name)
			}
			own.formUnion((try? delegatedNames(of: method)) ?? [])
		}
		for attribute in TreeSurvey.attributes(in: declaration.body.statements, declaring: declaration.attributeCount) where attribute.hasAccessor {
			own.insert(attribute.variable.name)
		}
		var seen: [String: (origin: TypeID, role: String)] = [:]
		var attributesSeen: [String: String] = [:]
		var multisSeen: [String: String] = [:]
		// A `multi` the class declares itself with the very signature
		// settles what two roles would tie over.
		var ownMultis: Set<String> = []
		for method in TreeSurvey.methods(in: declaration.body.statements)
		where method.scope == nil && method.multiplicity == .multi && !method.isPrivate {
			guard let name = method.name else {
				continue
			}
			let inner = signatureGist(method.signature)
			ownMultis.insert(name + " " + String(inner.dropFirst().dropLast()))
		}
		for declared in declaration.roles {
			if environment.isTypeCapture(named: declared.name.text, from: outer) {
				continue
			}
			// A built-in role with methods: the class passes for it, and
			// the role that brings the methods is checked in its place.
			let written = composedRole(declared, from: outer, runtime)
			if written.name != declared.name, let builtin = typeID(named: declared.name.text, from: outer, runtime) {
				runtime.declareBuiltinRole(builtin, doneBy: type)
			}
			guard let found = typeID(named: written.name.text, from: outer, runtime) else {
				throw notYetImplemented("The type '\(written.name.text)'", at: written.range.lowerBound)
			}
			// A built-in role that stands in as a type gives the class
			// no method: the class passes for it, and that is all.
			if written.arguments == nil, runtime.declareBuiltinRole(found, doneBy: type) {
				continue
			}
			guard runtime.types.isRole(found) else {
				throw notComposable(written.name.text, by: declaration.name.text, at: written.range.lowerBound)
			}
			runtime.types.addConformance([found], to: type)
			if let declarations = roleDeclarations[found.raw], declarations.count == 1 {
				// Two roles that declare an attribute of one name, or a
				// `multi` method with one signature, cannot both be done.
				for attribute in TreeSurvey.attributes(in: declarations[0].body.statements, declaring: declarations[0].attributeCount) {
					if let earlier = attributesSeen[attribute.storageName], earlier != written.text {
						throw compileTimeError(
							"X::Role::Attribute::Conflicts",
							"Attribute '\(attribute.storageName)' conflicts in role '<anon|1>' composition: declared in both '\(written.text)' and '\(earlier)'",
							at: declaration.nameRange.lowerBound
						)
					}
					attributesSeen[attribute.storageName] = written.text
				}
				for method in TreeSurvey.methods(in: declarations[0].body.statements)
				where method.scope == nil && method.multiplicity == .multi && !method.isPrivate {
					guard let name = method.name else {
						continue
					}
					if method.keyword == .submethod && (name == "BUILD" || name == "TWEAK") {
						// No conflict: the construction of an object
						// calls the one of every role.
						continue
					}
					var inner = signatureGist(method.signature)
					inner = String(inner.dropFirst().dropLast())
					let key = name + " " + inner
					if let earlier = multisSeen[key], earlier != written.text, !ownMultis.contains(key) {
						let shown = inner.isEmpty ? "\(declaration.name.text) $: *%_" : "\(declaration.name.text) $:: \(inner), *%_"
						throw compileTimeError(
							"X::Role::Unresolved::Multi",
							"Multi method '\(name)' with signature :(\(shown))' must be resolved by class \(declaration.name.text) because it exists in multiple roles (\(written.text), \(earlier))",
							at: declaration.nameRange.lowerBound
						)
					}
					multisSeen[key] = written.text
				}
			}
			let given = methodsGiven(by: found, runtime)
			for name in given.keys.sorted() where !own.contains(name) {
				guard let origin = given[name] else {
					continue
				}
				if let earlier = seen[name], earlier.origin != origin {
					let shown = name.hasPrefix("!") ? String(name.dropFirst()) : name
					throw compileTimeError(
						"X::Role::Unresolved::Method",
						"Method '\(shown)' must be resolved by class \(declaration.name.text) because it exists in multiple roles (\(written.text), \(earlier.role))",
						at: declaration.nameRange.lowerBound
					)
				}
				seen[name] = (origin: origin, role: written.text)
			}
		}
		// What a role only asks for has to come from the class, from
		// another of its roles, or from a class it inherits from. What the
		// parents will have is not known before the program runs, so a
		// class with a parent is taken to have it.
		guard declaration.parents.isEmpty else {
			return
		}
		for written in declaration.roles {
			guard let found = roleGroup(written, from: outer, runtime) else {
				continue
			}
			for name in methodsRequired(by: found, runtime).sorted() where !own.contains(name) && seen[name] == nil {
				throw compileTimeError(
					"X::Comp::AdHoc",
					"Method '\(name)' must be implemented by \(declaration.name.text) because it is required by roles: \(written.name.text).",
					at: declaration.nameRange.lowerBound
				)
			}
		}
	}

	// MARK: The entry of the scope around a role or a subset

	// Gives a role the body its declaration stands for: a candidate, made
	// with what the scope around the declaration holds at this moment.
	mutating func preEnterRole(_ declaration: RoleDeclaration, _ runtime: inout Runtime) throws {
		let scope = declaration.body.scope
		guard !preEntered.contains(scope) else {
			return
		}
		let position = declaration.nameRange.lowerBound
		if environment.isAnnouncedType(at: position) {
			return
		}
		guard let type = roleTypes[position] else {
			throw notYetImplemented("A role declared in code that runs while the program is read", at: position)
		}
		if CompletedType.roleDeclaration(declaration).isStub {
			// Announced and never defined: the role is a type with no
			// body, so nothing can take it in and no object can be made
			// of it.
			preEntered.insert(scope)
			return
		}
		let function = try compileRoleBody(declaration, &runtime)
		setLine(position)
		let mark = nextRegister
		let window = try allocate(2, at: position)
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, window, pooled)
		emitClosure(function, into: window.advanced(by: 1))
		builder.emitCallNative(runtime.roleIntrinsics.addRoleCandidate, window, argumentCount: 2)
		// A role passes for the roles it does by name before it is ever
		// composed; one it does with arguments, when it is.
		for done in declaration.roles where done.arguments == nil {
			guard let other = typeID(named: done.name.text, from: scope, runtime) else {
				continue
			}
			guard runtime.types.isRole(other) || runtime.isBuiltinRole(other) else {
				throw notComposable(done.name.text, by: declaration.name.text, at: done.range.lowerBound)
			}
			builder.emit(.loadConst, window, pooled)
			let otherObject = builder.constant(typeObject: other)
			builder.emit(.loadConst, window.advanced(by: 1), otherObject)
			builder.emitCallNative(runtime.roleIntrinsics.roleDoes, window, argumentCount: 2)
		}
		release(to: mark)
		preEntered.insert(scope)
	}

	// Gives a subset its condition: a closure over the scope around the
	// declaration.
	mutating func preEnterSubset(_ declaration: SubsetDeclaration, _ runtime: inout Runtime) throws {
		let position = declaration.nameRange.lowerBound
		guard let constraint = declaration.constraint, !preEntered.contains(constraint.scope) else {
			return
		}
		guard let type = subsetTypes[position] else {
			throw notYetImplemented("A subset declared in code that runs while the program is read", at: position)
		}
		let function = try compileRefinement(constraint, name: declaration.name.text, &runtime)
		setLine(position)
		let mark = nextRegister
		let window = try allocate(2, at: position)
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, window, pooled)
		emitClosure(function, into: window.advanced(by: 1))
		builder.emitCallNative(runtime.roleIntrinsics.setSubsetRefinement, window, argumentCount: 2)
		release(to: mark)
		preEntered.insert(constraint.scope)
	}

	// Whether a value meets a condition, as a truth value in `verdict`.
	// A condition written as a block is called with the value, and what
	// it returns is the answer; anything else is computed with the value
	// as the topic and then asked whether it accepts the value, as the
	// right side of a smartmatch is.
	mutating func emitConditionVerdict(_ condition: Expr, on value: Register, into verdict: Register, _ runtime: inout Runtime) throws {
		let position = condition.range.lowerBound
		let mark = nextRegister
		let window = try allocate(2, at: position)
		try emitValue(condition, into: window, &runtime)
		switch condition.kind {
		case .block, .arrowBlock, .routine, .whateverCode:
			builder.emit(.move, window.advanced(by: 1), value)
			setLine(position)
			builder.emitCall(window, argumentCount: 1)
			// A truth value whatever the block returned.
			builder.emit(.not, verdict, window)
			builder.emit(.not, verdict, verdict)
		default:
			try emitSmartmatch(negated: false, value, window, at: position, into: verdict, &runtime)
		}
		release(to: mark)
	}

	// A condition as a function of the value it is asked about, which is
	// its topic. It returns whether the value meets the condition.
	mutating func compileRefinement(_ clause: WhereClause, name: String, _ runtime: inout Runtime) throws -> CompiledFunction {
		let position = clause.expression.range.lowerBound
		beginFunction(kind: .routine, name: name, parameterCount: 1, closureType: .block, at: position)
		defer { endFunction() }
		builder.declareParameter(0, name: "$_", type: .mu)
		variableRegisters[clause.scope] = ["$_": Register(0)]
		let statement = Statement(kind: .expression(clause.expression), range: clause.expression.range)
		let result = try allocate(at: position)
		try emitFunctionEntry([statement], scope: clause.scope, at: position, &runtime)
		try emitConditionVerdict(clause.expression, on: Register(0), into: result, &runtime)
		leaveScope()
		builder.emit(.ret, result)
		let code = try builder.finish(&runtime)
		runtime.heap.protect(.object(code))
		return CompiledFunction(code: code, captureNames: captureNames)
	}

	// MARK: The body of a role

	mutating func compileRoleBody(_ declaration: RoleDeclaration, _ runtime: inout Runtime) throws -> CompiledFunction {
		let outerClass = currentClass
		let outerRole = pendingRole
		currentClass = nil
		pendingRole = declaration
		defer {
			currentClass = outerClass
			pendingRole = outerRole
		}
		return try compileFunction(
			kind: .routine,
			name: declaration.name.text,
			body: declaration.body,
			signature: declaration.signature,
			closureType: .sub,
			role: .candidate,
			takesClass: true,
			&runtime
		)
	}

	// What the body of a role does before its statements: it composes the
	// roles the role does, declares its attributes in the class, and adds
	// its methods to the class.
	mutating func emitRoleMembers(_ declaration: RoleDeclaration, _ runtime: inout Runtime) throws {
		let scope = declaration.body.scope
		let position = declaration.nameRange.lowerBound
		guard let type = roleTypes[position] else {
			throw internalError("The role '\(declaration.name.text)' was not declared", at: position)
		}
		setLine(position)
		for done in declaration.roles {
			try emitComposition(of: composedRole(done, from: scope, runtime), into: nil, isDirect: false, &runtime)
		}

		// A role declared `is rw` says so for every attribute of its own
		// that does not say otherwise.
		let attributes = TreeSurvey.attributes(in: declaration.body.statements, declaring: declaration.attributeCount).map {
			CodeGenerator.settledAccess(of: $0, typeIsRW: declaration.isRW)
		}
		for attribute in attributes {
			let declared = attribute.variable.range.lowerBound
			try refuseUnsupportedForms(of: attribute)
			// The object of an attribute exists once a class has it; a
			// role is not given the traits of the program.
			try refuseCustomTraits(attribute.traits.customTraits, on: "an attribute of a role")
			// The sigil takes two bits of the flags, `&` included.
			let sigil = coreSigil(attribute.variable.sigil)
			var flags = Int64(sigil.rawValue)
			if attribute.hasAccessor {
				flags |= 4
			}
			if attribute.isRW && attribute.hasAccessor {
				flags |= 8
			}
			// Kept for as long as the body runs: the methods capture it.
			let key = try allocate(at: declared)
			let mark = nextRegister
			let window = try allocate(5, at: declared)
			try emitClassObject(nil, into: window, at: declared)
			let roleObject = builder.constant(typeObject: type)
			builder.emit(.loadConst, window.advanced(by: 1), roleObject)
			let name = builder.constant(string: attribute.variable.name)
			builder.emit(.loadConst, window.advanced(by: 2), name)
			var typeObject = builder.constant(typeObject: .mu)
			var typeLocation: Location?
			if let constraint = attribute.type {
				if let definedness = constraint.definedness, definedness != .any {
					// The native that declares the attribute of a role is
					// told a type and nothing about instances and type
					// objects.
					throw notYetImplemented("An attribute of a role of the type '\(constraint.text)'", at: constraint.range.lowerBound)
				}
				if constraint.native != nil {
					guard attribute.variable.sigil == .scalar else {
						throw notYetImplemented("Attributes of this kind declared with the type '\(constraint.name.text)'", at: constraint.range.lowerBound)
					}
					// Four bits, see `RoleIntrinsics.declareRoleAttribute`.
					flags |= Int64(coreNative(constraint).rawValue) << 4
				} else if environment.isTypeCapture(named: constraint.name.text, from: scope) {
					typeLocation = locate(CodeGenerator.typeCaptureName(constraint.name.text))
				} else {
					guard let found = typeID(named: constraint.name.text, from: scope, runtime), !runtime.types.isSubset(found), constraint.arguments == nil else {
						throw notYetImplemented("An attribute of the type '\(constraint.text)'", at: constraint.range.lowerBound)
					}
					typeObject = builder.constant(typeObject: found)
				}
			}
			builder.emitLoadInt(window.advanced(by: 3), flags)
			if let typeLocation {
				emitLoad(typeLocation, into: window.advanced(by: 4))
			} else {
				builder.emit(.loadConst, window.advanced(by: 4), typeObject)
			}
			setLine(declared)
			builder.emitCallNative(runtime.roleIntrinsics.declareRoleAttribute, window, argumentCount: 5)
			builder.emit(.move, key, window)
			release(to: mark)
			if !attribute.handles.isEmpty {
				try emitAttributeDelegation(key: key, at: declared, runtime)
			}
			variableRegisters[scope, default: [:]][CodeGenerator.roleKeyName(attribute.variable.name, sigil)] = key
		}

		// From here to the end of the members, what is added to the class
		// is remembered as brought by this role: a call that names the
		// role finds it even where the class replaces it.
		try emitMemberRole(type, at: position, &runtime)
		var declaredNames = try emitMethods(of: scope, declaration.body.statements, nil, packageName: declaration.name.text, &runtime)

		for attribute in attributes {
			let declared = attribute.variable.range.lowerBound
			let keyName = CodeGenerator.roleKeyName(attribute.variable.name, coreSigil(attribute.variable.sigil))
			guard let key = variableRegisters[scope]?[keyName] else {
				throw internalError("The role has no attribute '\(attribute.storageName)'", at: declared)
			}
			if attribute.hasAccessor && !declaredNames.contains(attribute.variable.name) {
				declaredNames.insert(attribute.variable.name)
				let function = try compileRoleAccessor(attribute, keyName, &runtime)
				// An accessor is a method of the class, not one the role
				// brought: a call that names the role does not find it.
				try emitMemberRole(nil, at: declared, &runtime)
				setLine(declared)
				try emitClassCall(runtime.classIntrinsics.addMethod, nil, name: attribute.variable.name, function: function, at: declared)
				try emitMemberRole(type, at: declared, &runtime)
			}
			if attribute.requirement != nil {
				try emitAttributeRequirement(attribute, key: key, &runtime)
			}
			if let container = attribute.traits.containerType {
				try emitAttributeContainerType(container, key: key, at: declared, &runtime)
			} else if let shape = attribute.traits.shape {
				try emitAttributeShape(attribute, shape, key: key, at: declared, &runtime)
			}
			try emitAttributeTraits(attribute, key: key, at: declared, &runtime)
			if let value = attribute.defaultValue {
				let function = try compileAttributeDefault(value, name: attribute.storageName, &runtime)
				setLine(declared)
				let mark = nextRegister
				let window = try allocate(3, at: declared)
				try emitClassObject(nil, into: window, at: declared)
				builder.emit(.move, window.advanced(by: 1), key)
				emitClosure(function, into: window.advanced(by: 2))
				builder.emitCallNative(runtime.roleIntrinsics.setRoleAttributeDefault, window, argumentCount: 3)
				release(to: mark)
			}
		}
		try emitMemberRole(type, ends: true, at: position, &runtime)
	}

	// Tells the class being composed into whose methods are added to it
	// from now on: those of a role, or, without one, nobody's. `ends` says
	// that the body of the role is over: the runtime, which keeps account
	// of the bodies that run for the class, takes this one off.
	mutating func emitMemberRole(_ role: TypeID?, ends: Bool = false, at position: Int, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let window = try allocate(3, at: position)
		try emitClassObject(nil, into: window, at: position)
		if let role {
			let pooled = builder.constant(typeObject: role)
			builder.emit(.loadConst, window.advanced(by: 1), pooled)
		} else {
			builder.emit(.loadNil, window.advanced(by: 1))
		}
		if ends {
			builder.emitLoadBool(window.advanced(by: 2), true)
		}
		builder.emitCallNative(runtime.roleIntrinsics.setMemberRole, window, argumentCount: ends ? 3 : 2)
		release(to: mark)
	}

	// MARK: Kept out of the functions every expression passes through
	//
	// The functions that compile expressions call themselves for every
	// level of nesting, and everything one of them names lies in its
	// frame at each level. What follows is what roles add to them, each
	// in a function of its own.

	// A type parameter of a role as a value: what it stands for this time.
	// Returns whether the name is one.
	@inline(never)
	mutating func emitTypeCapture(_ name: Name, into target: Register) -> Bool {
		guard environment.isTypeCapture(named: name.text, from: lexicalScope),
			let location = locate(CodeGenerator.typeCaptureName(name.text))
		else {
			return false
		}
		emitLoad(location, into: target)
		return true
	}

	// `$o.HOW.mixin($o, Role)`, which is `$o does Role`. Returns whether
	// the method call was that.
	@inline(never)
	mutating func emitMixinMethod(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard case .methodCall(let call) = expression.kind, call.name == "mixin",
			case .methodCall(let how) = call.invocant.kind, how.name == "HOW"
		else {
			return false
		}
		let arguments = try positionalArguments(call.arguments)
		guard arguments.count == 2 else {
			return false
		}
		try emitMixin(arguments[0], arguments[1], inPlace: true, at: call.nameRange.lowerBound, into: target, &runtime)
		return true
	}

	// A method called on a role used as a class goes to the class that
	// stands in for the role. `invocant` is the register the invocant of
	// the call was computed into.
	@inline(never)
	mutating func emitPunForCall(_ expression: Expr, _ invocant: Register, _ runtime: inout Runtime) throws {
		guard case .methodCall(let call) = expression.kind,
			isWrittenAsRole(call.invocant, runtime), !CodeGenerator.methodsOfRoleItself.contains(call.name)
		else {
			return
		}
		try emitPunIfRole(invocant, at: expression.range.lowerBound, &runtime)
	}

	// The expressions only roles and subsets bring.
	@inline(never)
	mutating func emitRoleExpression(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		switch expression.kind {
		case .roleDeclaration(let declaration):
			try emitRoleDeclaration(declaration, into: target, &runtime)
		case .subsetDeclaration(let declaration):
			try emitSubsetDeclaration(declaration, into: target, &runtime)
		case .parameterizedType(let constraint):
			try emitParameterizedType(constraint, into: target, &runtime)
		case .currentRole(let name):
			guard let type = typeID(named: name.text, runtime) else {
				throw internalError("'\(name.text)' is used outside of a role", at: position)
			}
			let pooled = builder.constant(typeObject: type)
			builder.emit(.loadConst, target, pooled)
		case .composingClass(let name):
			guard let location = locate(CodeGenerator.composingClassName) else {
				throw internalError("The class the role '\(name.text)' is composed into is asked for outside of the role", at: position)
			}
			emitLoad(location, into: target)
		case .currentPackage:
			try emitCurrentPackage(at: position, into: target, &runtime)
		case .qualifiedMethodCall(let call):
			try emitQualifiedMethodCall(
				invocant: call.invocant,
				qualifier: call.qualifier,
				name: call.name,
				call.arguments,
				at: call.nameRange.lowerBound,
				into: target,
				&runtime
			)
		default:
			throw internalError("Not an expression of a role", at: position)
		}
	}

	// `value ~~ Subset` where the right side is written as the name of a
	// subset. Returns whether it is.
	@inline(never)
	mutating func emitSubsetSmartmatch(_ right: Expr, _ value: Register, negated: Bool, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard case .typeName(let name) = right.kind, let type = typeID(named: name.text, runtime), runtime.types.isSubset(type) else {
			return false
		}
		try emitSubsetMatch(value, type, negated: negated, at: position, into: target, &runtime)
		return true
	}

	// The calls of methods of the metaobject that are not the plain call:
	// `.^mixin(Role)`, which is `does`, and a call with arguments passed
	// by name, where the call itself looks the method up. Returns whether
	// the call was one of them.
	@inline(never)
	mutating func emitSpecialMetaMethodCall(_ call: MethodCall, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		let position = call.nameRange.lowerBound
		if call.name == "mixin" {
			let roles = try positionalArguments(call.arguments)
			guard roles.count == 1 else {
				throw notYetImplemented("The method 'mixin' of a metaobject with other than one role", at: position)
			}
			try emitMixin(call.invocant, roles[0], inPlace: true, at: position, into: target, &runtime)
			return true
		}
		for argument in call.arguments.arguments {
			if case .positional = argument {
				continue
			}
			try emitCall(.metaMethod(subject: call.invocant, name: call.name), call.arguments, at: position, into: target, &runtime)
			return true
		}
		return false
	}

	// An argument that is native arithmetic (`$a + $b` on `int` variables)
	// is passed as a native variable holds it, in a container of the
	// native type: a `multi` candidate with an `int` parameter takes a
	// native argument and nothing else, and what the arithmetic leaves in
	// its register does not say that it is one. An element of an array of
	// a native type needs nothing here: it is passed as the stand-in that
	// stores into the array, which the choice of a candidate knows as a
	// native argument of the kind of the array.
	@inline(never)
	mutating func emitNativeArgument(_ expression: Expr, _ register: Register) throws {
		if case .variable = expression.kind {
			return
		}
		guard isNativeInteger(expression) else {
			return
		}
		let mark = nextRegister
		let holder = try allocate(at: expression.range.lowerBound)
		let descriptor = builder.constant(nativeDescriptor: .int, name: "")
		builder.emit(.newScalar, holder, descriptor)
		builder.emit(.assign, holder, register)
		builder.emit(.move, register, holder)
		release(to: mark)
	}

	// `invocant.Type::name(arguments)`: the method the type has, or the
	// role brought, called on the invocant like any code.
	//
	// A qualifier that names no type is reported while the unit is
	// compiled; one that names a type the invocant has nothing to do with
	// fails when the call runs.
	mutating func emitQualifiedMethodCall(
		invocant: Expr,
		qualifier: TypeConstraint,
		name: String,
		_ list: ArgumentList,
		at position: Int,
		into target: Register,
		_ runtime: inout Runtime
	) throws {
		if list.arguments.contains(where: { argument in
			if case .positional = argument {
				return false
			}
			return true
		}) {
			// Arguments passed by name or flattened: the call goes with a
			// description of its arguments, like any call of a value.
			try emitCall(.qualifiedMethod(invocant: invocant, qualifier: qualifier, name: name), list, at: position, into: target, &runtime)
			return
		}
		let arguments = try positionalArguments(list)
		let mark = nextRegister
		// The callee, the invocant, the arguments; the lookup above them.
		let window = try allocate(arguments.count + 2, at: position)
		try emitQualifiedCallee(invocant: invocant, qualifier: qualifier, name: name, into: window, at: position, &runtime)
		for (index, argument) in arguments.enumerated() {
			try emitExpression(argument, into: window.advanced(by: index + 2), &runtime)
		}
		setLine(position)
		builder.emitCall(window, argumentCount: arguments.count + 1)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// The head of a call written `invocant.Type::name(…)`: the method in
	// the first register of the window, the invocant, without its
	// container, in the second. The registers the lookup takes lie above
	// the window and are free again afterwards.
	@inline(never)
	mutating func emitQualifiedCallee(
		invocant: Expr,
		qualifier: TypeConstraint,
		name: String,
		into window: Register,
		at position: Int,
		_ runtime: inout Runtime
	) throws {
		let isKnown = qualifier.arguments != nil
			|| environment.isTypeCapture(named: qualifier.name.text, from: lexicalScope)
			|| typeID(named: qualifier.name.text, runtime) != nil
		// A name without a sigil that holds a type (`my \T = A`) stands
		// for that type.
		let holder = isKnown ? nil : locate(qualifier.name.text)
		guard isKnown || holder != nil else {
			// A qualifier that names nothing is reported where it is
			// written, like any other name nobody declared.
			throw undeclaredName(qualifier.name.text, hasArguments: false, at: qualifier.range.lowerBound)
		}
		let mark = nextRegister
		let lookup = try allocate(5, at: position)
		try emitValue(invocant, into: window.advanced(by: 1), &runtime)
		builder.emit(.decont, window.advanced(by: 1), window.advanced(by: 1))
		builder.emit(.move, lookup, window.advanced(by: 1))
		if let holder {
			emitLoad(holder, into: lookup.advanced(by: 1))
		} else {
			try emitRoleValue(qualifier, into: lookup.advanced(by: 1), &runtime)
		}
		let text = builder.constant(string: name)
		builder.emit(.loadConst, lookup.advanced(by: 2), text)
		// The class the call is written in, or the one the role around
		// it is being composed into: a role named by the call is looked
		// for there first.
		var count = 3
		if let type = currentClass {
			try emitClassObject(type, into: lookup.advanced(by: 3), at: position)
			count = 4
		} else if locate(CodeGenerator.composingClassName) != nil {
			try emitClassObject(nil, into: lookup.advanced(by: 3), at: position)
			count = 4
			if let role = currentRoleType(runtime) {
				// The role the call is written in: what that role does
				// itself comes before what the class does.
				let pooled = builder.constant(typeObject: role)
				builder.emit(.loadConst, lookup.advanced(by: 4), pooled)
				count = 5
			}
		}
		setLine(position)
		builder.emitCallNative(runtime.roleIntrinsics.qualifiedMethod, lookup, argumentCount: count)
		builder.emit(.move, window, lookup)
		release(to: mark)
	}

	// The accessor of an attribute a role declares: as that of a class,
	// with the key of the attribute captured from the body of the role.
	mutating func compileRoleAccessor(
		_ attribute: RakuKitSyntax.AttributeDeclaration,
		_ keyName: String,
		_ runtime: inout Runtime
	) throws -> CompiledFunction {
		let position = attribute.variable.range.lowerBound
		beginFunction(kind: .routine, name: attribute.variable.name, parameterCount: 1, closureType: .method, at: position)
		defer { endFunction() }
		var info = ParameterInfo(name: "", type: .mu)
		info.isInvocant = true
		info.absentType = .mu
		builder.declareParameter(0, info)
		builder.ignoresUnexpectedNamed = true
		let window = try allocate(2, at: position)
		builder.emit(.decont, window, Register(0))
		guard let key = locate(keyName) else {
			throw internalError("The role has no attribute '\(attribute.storageName)'", at: position)
		}
		emitLoad(key, into: window.advanced(by: 1))
		// Declared `is rw`, the accessor of a scalar gives the container
		// of the attribute, as it is: see `compileAccessor`.
		let givesValue = attribute.variable.sigil == .scalar && !attribute.isRW
		if givesValue, !attribute.isReadonly, let asks = runtime.findRoutine(Runtime.accessorIsRWRoutineName) {
			// The class the role went into may be one declared `is rw`,
			// which the attributes its roles bring follow: known only
			// when the accessor runs.
			let answer = try allocate(2, at: position)
			let plain = builder.newLabel()
			builder.emit(.move, answer, window.advanced(by: 1))
			builder.emitCallNative(asks, answer, argumentCount: 1)
			builder.emitJump(.jumpIfFalse, answer, to: plain)
			builder.emit(.move, answer, window)
			builder.emit(.move, answer.advanced(by: 1), window.advanced(by: 1))
			builder.emitCallNative(runtime.classIntrinsics.attribute, answer, argumentCount: 2)
			builder.emit(.ret, answer)
			builder.bind(plain)
		}
		let native = givesValue ? runtime.classIntrinsics.attributeValue : runtime.classIntrinsics.attribute
		builder.emitCallNative(native, window, argumentCount: 2)
		builder.emit(.ret, window)
		let code = try builder.finish(&runtime)
		runtime.heap.protect(.object(code))
		return CompiledFunction(code: code, captureNames: captureNames)
	}

	// MARK: Roles as values

	// The role a type constraint stands for, as a value: the type object
	// of the role, of a parameterization, or what a type parameter holds.
	mutating func emitRoleValue(_ constraint: TypeConstraint, into target: Register, _ runtime: inout Runtime) throws {
		let position = constraint.range.lowerBound
		if constraint.arguments != nil {
			try emitParameterizedType(constraint, into: target, &runtime)
			return
		}
		if environment.isTypeCapture(named: constraint.name.text, from: lexicalScope),
			let location = locate(CodeGenerator.typeCaptureName(constraint.name.text))
		{
			emitLoad(location, into: target)
			return
		}
		guard let type = typeID(named: constraint.name.text, runtime) else {
			throw notYetImplemented("The type '\(constraint.name.text)'", at: position)
		}
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, target, pooled)
	}

	// `R[Int, 5]`: the role with its arguments, the same type every time
	// the arguments are the same.
	mutating func emitParameterizedType(_ constraint: TypeConstraint, into target: Register, _ runtime: inout Runtime) throws {
		let position = constraint.range.lowerBound
		guard let arguments = constraint.arguments else {
			throw internalError("The type '\(constraint.text)' has no arguments", at: position)
		}
		// `Array[T]` and `Hash[T]` are no roles, and take an argument all
		// the same: the type of their elements.
		// So does a class that takes the type of its keys (`Bag[Str]`),
		// and the array of native elements (`array[int]`).
		if let type = typeID(named: constraint.name.text, runtime), !runtime.types.isRole(type), type != .array, type != .hash,
			!runtime.takesKeyType(type), !runtime.isNativeArrayBase(type), !runtime.takesElementType(type),
			// `Callable[T]`: code that says it returns the type.
			!runtime.takesReturnType(type)
		{
			throw compileTimeError("X::NotParametric", "\(constraint.name.text) cannot be parameterized", at: position)
		}
		let expressions = try positionalArguments(arguments.list)
		let mark = nextRegister
		let window = try allocate(expressions.count + 1, at: position)
		// The role itself: a type, or what a type parameter holds.
		if environment.isTypeCapture(named: constraint.name.text, from: lexicalScope),
			let location = locate(CodeGenerator.typeCaptureName(constraint.name.text))
		{
			emitLoad(location, into: window)
		} else {
			guard let type = typeID(named: constraint.name.text, runtime) else {
				throw notYetImplemented("The type '\(constraint.name.text)'", at: position)
			}
			let pooled = builder.constant(typeObject: type)
			builder.emit(.loadConst, window, pooled)
		}
		for (index, expression) in expressions.enumerated() {
			try emitValue(expression, into: window.advanced(by: index + 1), &runtime)
		}
		setLine(position)
		builder.emitCallNative(runtime.roleIntrinsics.parameterize, window, argumentCount: expressions.count + 1)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// MARK: Composition

	// Composes the role in `role` into the class in `classRegister`: the
	// runtime says whether there is anything to do, and the body of the
	// role is called from here, with the class and the arguments of the
	// role, so that it runs in a frame of its own.
	mutating func emitCompositionCall(class classRegister: Register, role: Register, isDirect: Bool, at position: Int, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let window = try allocate(3, at: position)
		let second = window.advanced(by: 1)
		let third = window.advanced(by: 2)
		builder.emit(.move, window, classRegister)
		builder.emit(.move, second, role)
		builder.emitLoadBool(third, isDirect)
		setLine(position)
		builder.emitCallNative(runtime.roleIntrinsics.beginComposition, window, argumentCount: 3)
		let call = builder.newLabel()
		let done = builder.newLabel()
		builder.emitJumpIfPresent(window, to: call)
		builder.emitJump(to: done)
		builder.bind(call)
		builder.emit(.move, third, role)
		builder.emitCallNative(runtime.roleIntrinsics.roleArguments, third, argumentCount: 1)
		builder.emit(.move, second, classRegister)
		let site = builder.constant(callSite: [.positional, .flattened])
		builder.emitCallWith(window, argumentCount: 2, callSite: site)
		builder.bind(done)
		release(to: mark)
	}

	// Composes the role a constraint names into a class: the class with
	// the given type, or, without one, the class the role around this code
	// is being composed into.
	mutating func emitComposition(of constraint: TypeConstraint, into type: TypeID?, isDirect: Bool, _ runtime: inout Runtime) throws {
		let position = constraint.range.lowerBound
		let mark = nextRegister
		let classRegister = try allocate(at: position)
		let role = try allocate(at: position)
		try emitClassObject(type, into: classRegister, at: position)
		try emitRoleValue(constraint, into: role, &runtime)
		try emitCompositionCall(class: classRegister, role: role, isDirect: isDirect, at: position, &runtime)
		release(to: mark)
	}

	// Tells whether an expression is, by the way it is written, a role.
	func isWrittenAsRole(_ expression: Expr, _ runtime: borrowing Runtime) -> Bool {
		switch expression.kind {
		case .typeName(let name):
			guard !environment.isTypeCapture(named: name.text, from: lexicalScope), let type = typeID(named: name.text, runtime) else {
				return false
			}
			return runtime.types.isRole(type)
		case .parameterizedType:
			return true
		default:
			return false
		}
	}

	// The methods a role type object answers itself; every other method
	// called on it is called on the class that stands in for the role.
	static let methodsOfRoleItself: Set<String> = [
		"does", "isa", "ACCEPTS", "gist", "raku", "perl", "Str", "defined", "DEFINITE", "WHAT", "HOW", "WHO", "WHICH", "WHERE",
		"Bool", "so", "not", "say", "put", "print", "note", "REPR",
	]

	// The methods of the metaobject that tell about the class standing in
	// for a role when they are asked about the role.
	static let metaMethodsOfPun: Set<String> = ["methods", "attributes", "can", "find_method", "lookup", "mro", "parents"]

	// The type object of the type written after `is` on a variable or an
	// attribute with the sigil `@` or `%`: what `new` is called on to make
	// the object the name stands for. A role, with or without arguments,
	// gives the class that stands in for it.
	@inline(never)
	mutating func emitContainerTypeObject(_ container: TypeConstraint, into target: Register, _ runtime: inout Runtime) throws {
		let position = container.range.lowerBound
		try emitRoleValue(container, into: target, &runtime)
		// Only what can be a role is asked: the question is a call.
		var mayBeRole = container.arguments != nil || environment.isTypeCapture(named: container.name.text, from: lexicalScope)
		if !mayBeRole, let type = typeID(named: container.name.text, runtime) {
			mayBeRole = runtime.types.isRole(type)
		}
		if mayBeRole {
			try emitPunIfRole(target, at: position, &runtime)
		}
	}

	// `has @.a is Buf`: tells the class, when its body runs, the type the
	// attribute of every new object is an object of. `key` holds the key
	// of the attribute.
	@inline(never)
	mutating func emitAttributeContainerType(_ container: TypeConstraint, key: Register, at position: Int, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.attributeContainerRoutineName) else {
			throw notYetImplemented("An attribute with the trait 'is \(container.text)'", at: position)
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		try emitContainerTypeObject(container, into: window.advanced(by: 1), &runtime)
		builder.emit(.move, window, key)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 2)
		release(to: mark)
	}

	// `has $.x is default(42) where * > 0`: tells the class, when its body
	// runs, the condition and the default of the attribute. `key` holds
	// the key of the attribute.
	//
	// The condition makes the constraint of the attribute a subset of its
	// declared type, without a name, the way `where` on a variable does;
	// the closure of the condition is made here. The default is computed
	// here, once, in the scope the parser read it in.
	@inline(never)
	mutating func emitAttributeTraits(_ attribute: RakuKitSyntax.AttributeDeclaration, key: Register, at position: Int, _ runtime: inout Runtime) throws {
		let clause = attribute.traits.constraint
		let value = attribute.traitDefault
		// `has Mu $.m`: the attribute reads as `Mu` until it is given a
		// value, where one declared without a type reads as `Any`. The
		// runtime keeps `Mu` for "no type", so it is told the default.
		let startsAsMu = value == nil && CodeGenerator.isDeclaredMu(attribute)
		guard clause != nil || value != nil || startsAsMu else {
			return
		}
		// For an array and a hash both speak of the elements; one that is
		// an object of a type of its own, or has a shape, has no
		// container of elements to tell.
		let holdsElements = attribute.variable.sigil == .array || attribute.variable.sigil == .hash
		guard attribute.variable.sigil == .scalar || (holdsElements && attribute.traits.containerType == nil && attribute.traits.shape == nil),
			attribute.type?.native == nil,
			let native = runtime.findRoutine(Runtime.attributeTraitsRoutineName)
		else {
			throw notYetImplemented("'where' and 'is default' on the attribute \(attribute.storageName)", at: position)
		}
		let mark = nextRegister
		let window = try allocate(3, at: position)
		if let clause {
			var base = TypeID.any
			if let type = attribute.type {
				base = try declaredVariableTypes(type, &runtime).constraint
			}
			let subset = runtime.declareSubset(name: "<anon>", base: base)
			let function = try compileRefinement(clause, name: "<anon>", &runtime)
			setLine(position)
			let pooled = builder.constant(typeObject: subset)
			builder.emit(.loadConst, window, pooled)
			emitClosure(function, into: window.advanced(by: 1))
			builder.emitCallNative(runtime.roleIntrinsics.setSubsetRefinement, window, argumentCount: 2)
			builder.emit(.loadConst, window.advanced(by: 1), pooled)
		} else {
			builder.emit(.loadNil, window.advanced(by: 1))
		}
		var count = 2
		if let value {
			let statement = Statement(kind: .expression(value.expression), range: value.expression.range)
			try enterScope(value.scope, [statement], at: value.expression.range.lowerBound, &runtime)
			try emitValue(value.expression, into: window.advanced(by: 2), &runtime)
			leaveScope()
			count = 3
		} else if startsAsMu {
			let pooled = builder.constant(typeObject: .mu)
			builder.emit(.loadConst, window.advanced(by: 2), pooled)
			count = 3
		}
		builder.emit(.move, window, key)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: count)
		release(to: mark)
	}

	// Tells whether an attribute that holds one value was declared with
	// the type `Mu` written out, and nothing more said about the type.
	static func isDeclaredMu(_ attribute: RakuKitSyntax.AttributeDeclaration) -> Bool {
		guard attribute.variable.sigil == .scalar, let type = attribute.type, type.native == nil, type.arguments == nil,
			type.coercionSource == nil, type.name.text == "Mu"
		else {
			return false
		}
		return type.definedness == nil || type.definedness == .any
	}

	// When the register holds the type object of a role: replaces it with
	// the class that stands in for the role, composing the role into that
	// class the first time. Anything else is left as it is.
	mutating func emitPunIfRole(_ register: Register, at position: Int, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let pun = try allocate(at: position)
		let window = try allocate(at: position)
		let isRole = builder.newLabel()
		let done = builder.newLabel()
		builder.emit(.move, pun, register)
		setLine(position)
		builder.emitCallNative(runtime.roleIntrinsics.punType, pun, argumentCount: 1)
		builder.emitJumpIfPresent(pun, to: isRole)
		builder.emitJump(to: done)
		builder.bind(isRole)
		try emitCompositionCall(class: pun, role: register, isDirect: true, at: position, &runtime)
		builder.emit(.move, window, pun)
		builder.emitCallNative(runtime.roleIntrinsics.finishComposedClass, window, argumentCount: 1)
		builder.emit(.move, register, pun)
		builder.bind(done)
		release(to: mark)
	}

	// `class C is Real`: a parent that is one of the built-in roles with
	// methods is the class standing in for the role, which is the type of
	// the role itself (`Runtime.classStandingIn(forBuiltinRole:)`). The
	// role that brings the methods is composed into that class in front
	// of the body of `C`, the first time such a class is built; the
	// methods are then inherited, so a method `C` declares hides
	// the one of the role, and the order of the parents decides between
	// the role and other classes.
	@inline(never)
	mutating func emitBuiltinRoleParents(of type: TypeID, at position: Int, _ runtime: inout Runtime) throws {
		for parent in runtime.types.parents(of: type) {
			guard let companion = runtime.classStandingIn(forBuiltinRole: parent) else {
				continue
			}
			let mark = nextRegister
			let classRegister = try allocate(at: position)
			let role = try allocate(at: position)
			let window = try allocate(at: position)
			let standIn = builder.constant(typeObject: parent)
			builder.emit(.loadConst, classRegister, standIn)
			let composed = builder.constant(typeObject: companion)
			builder.emit(.loadConst, role, composed)
			try emitCompositionCall(class: classRegister, role: role, isDirect: true, at: position, &runtime)
			builder.emit(.move, window, classRegister)
			builder.emitCallNative(runtime.roleIntrinsics.finishComposedClass, window, argumentCount: 1)
			release(to: mark)
		}
	}

	// MARK: Mixins

	// The roles the right side of `does` or `but` names, and the value in
	// the parentheses behind a single role.
	func mixinOperands(_ right: Expr, _ runtime: borrowing Runtime) throws -> (roles: [Expr], initial: Expr?) {
		let position = right.range.lowerBound
		var roles = [right]
		var initial: Expr?
		switch right.kind {
		case .parentheses(let statements):
			guard statements.count == 1, case .expression(let inner) = statements[0].kind else {
				throw notYetImplemented("Mixing in what these parentheses give", at: position)
			}
			if case .listInfix(let reference, let operands) = inner.kind, reference.canonicalSymbol == "," {
				roles = operands
			} else {
				roles = [inner]
			}
		case .call(let call):
			if let type = typeID(named: call.name.text, runtime), runtime.types.isRole(type) {
				let arguments = try positionalArguments(call.arguments)
				guard arguments.count == 1 else {
					throw notYetImplemented("A role mixed in with other than one value for its attribute", at: position)
				}
				roles = [Expr(kind: .typeName(call.name), range: right.range)]
				initial = arguments[0]
			}
		default:
			break
		}
		for role in roles {
			switch role.kind {
			case .integer, .decimal, .floating, .string, .interpolated, .termName, .wordList:
				throw notYetImplemented("Mixing in a value that is not a role", at: role.range.lowerBound)
			default:
				break
			}
		}
		return (roles: roles, initial: initial)
	}

	// Tells whether the right side of `does` or `but` is to be tried as a
	// value that is no role: true for one written out (a number, a
	// string, a truth value), which never is a role; false for the result
	// of a method call or the content of a variable, which may be either;
	// nil for everything else, which is taken for a role as written.
	static func valueMixinOperand(_ right: Expr) -> Bool? {
		switch right.kind {
		case .integer, .decimal, .floating, .string, .interpolated:
			return true
		case .termName(let name):
			return name.text == "True" || name.text == "False" ? true : nil
		case .methodCall, .variable:
			return false
		default:
			return nil
		}
	}

	// The value on the right of `does` or `but` mixed in as a value: the
	// runtime makes the object a class of its own with one method, named
	// like the type of the value, that gives the value. It answers with
	// nothing when the value is a role; the jump to `done` is then not
	// taken.
	@inline(never)
	mutating func emitValueMixin(
		_ left: Expr, _ right: Expr, inPlace: Bool, _ native: NativeID, done: Label, at position: Int, into target: Register,
		_ runtime: inout Runtime
	) throws {
		let mark = nextRegister
		let window = try allocate(3, at: position)
		try emitExpression(left, into: window, &runtime)
		try emitValue(right, into: window.advanced(by: 1), &runtime)
		builder.emitLoadBool(window.advanced(by: 2), inPlace)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 3)
		builder.emit(.move, target, window)
		release(to: mark)
		builder.emitJumpIfPresent(target, to: done)
	}

	// `value does Role` and `value but Role`. The class of the mixin is
	// made, or found, when the code runs; the roles are composed into it
	// the first time; the value is given the class, in place for `does`
	// and as a copy for `but`; and what the roles brought is initialized.
	//
	// Never inlined: its caller is on the way of every nested operator,
	// whose depth costs the frame of that caller.
	@inline(never)
	mutating func emitMixin(_ left: Expr, _ right: Expr, inPlace: Bool, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		// A value on the right that is, or may be, no role is mixed in as
		// a value; when it turns out to be a role after all, the code
		// below takes over.
		var mixed: Label?
		if let certain = CodeGenerator.valueMixinOperand(right), let native = runtime.findRoutine(Runtime.valueMixinRoutineName) {
			let done = builder.newLabel()
			try emitValueMixin(left, right, inPlace: inPlace, native, done: done, at: position, into: target, &runtime)
			if certain {
				builder.bind(done)
				return
			}
			mixed = done
		}
		defer {
			if let mixed {
				builder.bind(mixed)
			}
		}
		let operands = try mixinOperands(right, runtime)
		let count = operands.roles.count
		let mark = nextRegister
		let subject = try allocate(at: position)
		let mixin = try allocate(at: position)
		let roles = try allocate(count, at: position)
		let window = try allocate(max(count + 1, 3), at: position)
		try emitExpression(left, into: subject, &runtime)
		for (index, role) in operands.roles.enumerated() {
			try emitValue(role, into: roles.advanced(by: index), &runtime)
			builder.emit(.decont, roles.advanced(by: index), roles.advanced(by: index))
		}
		builder.emit(.move, window, subject)
		for index in 0..<count {
			builder.emit(.move, window.advanced(by: index + 1), roles.advanced(by: index))
		}
		setLine(position)
		builder.emitCallNative(runtime.roleIntrinsics.mixinType, window, argumentCount: count + 1)
		builder.emit(.move, mixin, window)
		for index in 0..<count {
			try emitCompositionCall(class: mixin, role: roles.advanced(by: index), isDirect: true, at: position, &runtime)
		}
		builder.emit(.move, window, mixin)
		builder.emitCallNative(runtime.roleIntrinsics.finishComposedClass, window, argumentCount: 1)
		builder.emit(.move, window, subject)
		builder.emit(.move, window.advanced(by: 1), mixin)
		builder.emitLoadBool(window.advanced(by: 2), inPlace)
		builder.emitCallNative(runtime.roleIntrinsics.applyMixin, window, argumentCount: 3)
		// The object from here on, in the register the next calls leave
		// alone.
		builder.emit(.move, subject, window)
		let initializer = builder.constant(symbol: runtime.symbols.intern(RoleIntrinsics.mixinInitializerName))
		builder.emitCallMethod(initializer, window, argumentCount: 1)
		if let initial = operands.initial {
			try emitValue(initial, into: window.advanced(by: 2), &runtime)
			builder.emit(.move, window, subject)
			builder.emit(.move, window.advanced(by: 1), mixin)
			setLine(position)
			builder.emitCallNative(runtime.roleIntrinsics.setMixinValue, window, argumentCount: 3)
		}
		builder.emit(.move, target, subject)
		release(to: mark)
	}

	// MARK: Subsets and conditions

	// Jumps to `failed` unless the value in `value` belongs to a subset:
	// it is of the type the subset refines, and the condition of the
	// subset says so.
	//
	// The type object of the subset itself, or of a subset made from it,
	// belongs to it without being asked anything: the condition is
	// written for values. Only an undefined value is asked whether it is
	// one, with a call; a defined value goes straight on.
	mutating func emitSubsetCheck(_ value: Register, _ type: TypeID, ifNot failed: Label, at position: Int, _ runtime: inout Runtime) throws {
		let base = runtime.types.directSubsetBase(of: type)
		let mark = nextRegister
		let window = try allocate(2, at: position)
		let passed = builder.newLabel()
		let pooled = builder.constant(typeObject: type)
		let ordinary = builder.newLabel()
		builder.emitJump(.jumpIfDefined, value, to: ordinary)
		builder.emit(.move, window, value)
		builder.emit(.loadConst, window.advanced(by: 1), pooled)
		setLine(position)
		builder.emitCallNative(runtime.roleIntrinsics.typeAccepts, window, argumentCount: 2)
		builder.emitJump(.jumpIfTrue, window, to: passed)
		builder.bind(ordinary)
		if runtime.types.isSubset(base) {
			try emitSubsetCheck(value, base, ifNot: failed, at: position, &runtime)
		} else if base != .mu {
			// Asked of the type table, not of a method of the type: the
			// answer is the one a container typed with the subset gets.
			let baseObject = builder.constant(typeObject: base)
			builder.emit(.move, window, value)
			builder.emit(.loadConst, window.advanced(by: 1), baseObject)
			setLine(position)
			builder.emitCallNative(runtime.roleIntrinsics.typeAccepts, window, argumentCount: 2)
			builder.emitJump(.jumpIfFalse, window, to: failed)
		}
		let refine = builder.newLabel()
		builder.emit(.loadConst, window, pooled)
		setLine(position)
		builder.emitCallNative(runtime.roleIntrinsics.subsetRefinement, window, argumentCount: 1)
		builder.emitJumpIfPresent(window, to: refine)
		builder.emitJump(to: passed)
		builder.bind(refine)
		builder.emit(.move, window.advanced(by: 1), value)
		builder.emitCall(window, argumentCount: 1)
		builder.emitJump(.jumpIfFalse, window, to: failed)
		builder.bind(passed)
		release(to: mark)
	}

	// `value ~~ Subset`, with the truth of it in `target`.
	mutating func emitSubsetMatch(_ value: Register, _ type: TypeID, negated: Bool, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let failed = builder.newLabel()
		let done = builder.newLabel()
		try emitSubsetCheck(value, type, ifNot: failed, at: position, &runtime)
		builder.emitLoadBool(target, !negated)
		builder.emitJump(to: done)
		builder.bind(failed)
		builder.emitLoadBool(target, negated)
		builder.bind(done)
	}

	// The subset a parameter is typed with, if it is.
	func subsetType(of parameter: Parameter, _ runtime: borrowing Runtime) -> TypeID? {
		guard let constraint = parameter.type, constraint.native == nil, constraint.arguments == nil,
			let type = typeID(named: constraint.name.text, runtime), runtime.types.isSubset(type)
		else {
			return nil
		}
		// In front of `@`, `%` or `&` the subset is the type of the
		// elements, which the binding asks the argument about: its
		// condition is not one on the array, the hash or the code.
		let sigil = parameter.variable?.sigil ?? parameter.anonymousSigil ?? .scalar
		if sigil != .scalar, !parameter.subSignatureInBrackets, !CodeGenerator.collectsArguments(parameter) {
			return nil
		}
		return type
	}

	// Tells whether a parameter asks for more than the binding of a call
	// checks: the code of the callee then checks the rest.
	func isConstrained(_ parameter: Parameter, _ runtime: borrowing Runtime) -> Bool {
		isConstrained(parameter, isLate: lateType(parameter.type, runtime) != nil, runtime)
	}

	// The same for a caller that has asked already whether the type of
	// the parameter is known only when the code runs.
	func isConstrained(_ parameter: Parameter, isLate: Bool, _ runtime: borrowing Runtime) -> Bool {
		// A type that is known only when the code runs may refuse what
		// the binding let through.
		isLate
			// So may a coercion.
			|| parameter.type?.coercionSource != nil
			|| hasConditions(parameter, runtime)
	}

	// Tells whether a parameter asks more of its argument than a type and
	// a coercion do: a `where` clause, a literal, a parameterized type or
	// a subset. The binding a loop does for its block coerces an element
	// itself and so asks only about these.
	func hasConditions(_ parameter: Parameter, _ runtime: borrowing Runtime) -> Bool {
		!parameter.constraints.isEmpty || parameter.isLiteral || parameter.type?.arguments != nil
			|| subsetType(of: parameter, runtime) != nil
			// A shape is a condition on the array passed.
			|| !parameter.shape.isEmpty
	}

	// The check of the shape a parameter is written with (`@a[3]`,
	// `@a[4, *]`, `@a[$n]`): the dimensions are computed where the
	// parameter is bound, with the parameters in front of it in place,
	// and the array passed is asked whether it has them.
	@inline(never)
	mutating func emitShapeCheck(_ parameter: Parameter, _ register: Register, ifNot failed: Label, _ runtime: inout Runtime) throws {
		let position = parameter.range.lowerBound
		guard let native = runtime.findRoutine(Runtime.shapeFitsRoutineName) else {
			throw notYetImplemented("A shape on a parameter", at: position)
		}
		let mark = nextRegister
		let window = try allocate(parameter.shape.count + 1, at: position)
		for (index, dimension) in parameter.shape.enumerated() {
			try emitExpression(dimension, into: window.advanced(by: index + 1), &runtime)
		}
		builder.emit(.move, window, register)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: parameter.shape.count + 1)
		builder.emitJump(.jumpIfFalse, window, to: failed)
		release(to: mark)
	}

	// The checks of the conditions of a parameter whose value is in
	// `register`. `record` is the register of the call record of a `multi`
	// candidate, which then hands a call it does not take on to the next
	// candidate; without it a failed condition fails the call.
	//
	// `shapeOf` is the argument as it came, when what the parameter holds
	// is a copy of it: the shape is asked of the argument.
	mutating func emitConstraints(
		_ parameter: Parameter, _ register: Register, record: Register?, shapeOf original: Register? = nil, _ runtime: inout Runtime
	) throws {
		// A coercion, and a type known only when the code runs, were
		// asked where the argument was taken; what is left is here.
		guard hasConditions(parameter, runtime) else {
			return
		}
		let position = parameter.range.lowerBound
		let failed = builder.newLabel()
		// Where a type written with arguments does not take the value:
		// the failure of an argument of the wrong type. The label is made
		// only when something jumps to it.
		var typeFailed: Label? = nil
		let refusedType = runtime.findRoutine(Runtime.coercionRefusedRoutineName)
		let passed = builder.newLabel()
		let mark = nextRegister
		let verdict = try allocate(at: position)
		let operand = try allocate(at: position)
		var expected: String?
		if let constraint = parameter.type, constraint.arguments != nil {
			// An optional parameter that holds nothing defined was left
			// out, as far as can be told here, and holds a type object:
			// that is not asked.
			var unasked: Label? = nil
			if parameter.isOptional, parameter.defaultValue == nil, !CodeGenerator.collectsArguments(parameter) {
				let asked = builder.newLabel()
				let skip = builder.newLabel()
				builder.emitJump(.jumpIfDefined, register, to: asked)
				builder.emitJump(to: skip)
				builder.bind(asked)
				unasked = skip
			}
			try emitParameterizedType(constraint, into: operand, &runtime)
			try emitSmartmatch(negated: false, register, operand, at: position, into: verdict, &runtime)
			if refusedType != nil {
				typeFailed = builder.newLabel()
			}
			builder.emitJump(.jumpIfFalse, verdict, to: typeFailed ?? failed)
			if let unasked {
				builder.bind(unasked)
			}
			expected = constraint.text
		} else if let subset = subsetType(of: parameter, runtime) {
			try emitSubsetCheck(register, subset, ifNot: failed, at: position, &runtime)
			expected = parameter.type?.name.text
		}
		if !parameter.shape.isEmpty {
			try emitShapeCheck(parameter, original ?? register, ifNot: failed, &runtime)
			expected = nil
		}
		// The topic of a condition is the value it is asked about, not
		// the variable of a parameter that has one of its own: a
		// condition cannot assign to it.
		var topic = register
		if !parameter.constraints.isEmpty,
			parameter.traits.contains(.copy) || parameter.traits.contains(.rw) || parameter.traits.contains(.raw),
			(parameter.variable?.sigil ?? .scalar) == .scalar
		{
			topic = try allocate(at: position)
			builder.emit(.decont, topic, register)
		}
		// A parameter written as a value is told as that value.
		var literal: String? = nil
		if parameter.isLiteral, let first = parameter.constraints.first {
			if case .string(let text) = first.expression.kind {
				literal = "\"" + text + "\""
			} else {
				literal = source.text(in: first.expression.range)
			}
		}
		for clause in parameter.constraints {
			variableRegisters[clause.scope] = ["$_": topic]
			let statement = Statement(kind: .expression(clause.expression), range: clause.expression.range)
			try enterScope(clause.scope, [statement], at: clause.expression.range.lowerBound, &runtime)
			try emitConditionVerdict(clause.expression, on: topic, into: verdict, &runtime)
			leaveScope()
			builder.emitJump(.jumpIfFalse, verdict, to: failed)
		}
		builder.emitJump(to: passed)

		builder.bind(failed)
		let window = try allocate(5, at: position)
		if let record {
			builder.emit(.move, window, record)
		} else {
			builder.emit(.loadNil, window)
		}
		let name = builder.constant(string: parameter.variable?.text ?? parameter.sigilless?.name ?? "<anon>")
		builder.emit(.loadConst, window.advanced(by: 1), name)
		builder.emit(.move, window.advanced(by: 2), register)
		// What the failure says beyond the plain text: 1 for an optional
		// parameter that was left out, 2 for a parameter written as a
		// value.
		builder.emitLoadInt(window.advanced(by: 4), 0)
		if let literal, parameter.shape.isEmpty {
			let text = builder.constant(string: literal)
			builder.emit(.loadConst, window.advanced(by: 3), text)
			builder.emitLoadInt(window.advanced(by: 4), 2)
		} else if let expected {
			let text = builder.constant(string: expected)
			builder.emit(.loadConst, window.advanced(by: 3), text)
		} else {
			builder.emit(.loadNil, window.advanced(by: 3))
			if parameter.isOptional, parameter.defaultValue == nil, !CodeGenerator.collectsArguments(parameter) {
				// An optional parameter that holds nothing defined was
				// left out, as far as can be told here.
				let given = builder.newLabel()
				builder.emitJump(.jumpIfDefined, register, to: given)
				builder.emitLoadInt(window.advanced(by: 4), 1)
				builder.bind(given)
			}
		}
		setLine(position)
		if let refused = runtime.findRoutine(Runtime.conditionRefusedRoutineName) {
			builder.emitCallNative(refused, window, argumentCount: 5)
		} else {
			builder.emitCallNative(runtime.roleIntrinsics.constraintFailed, window, argumentCount: 4)
		}
		if let record {
			// The native has found another candidate to try: it runs in
			// a frame above this one, and what it returns is what this
			// call returns.
			builder.emitDispatch(window, arguments: record)
			builder.emit(.ret, window)
		}
		if let typeFailed, let refusedType {
			builder.bind(typeFailed)
			if let record {
				builder.emit(.move, window, record)
			} else {
				builder.emit(.loadNil, window)
			}
			builder.emit(.loadConst, window.advanced(by: 1), name)
			builder.emit(.move, window.advanced(by: 2), register)
			// The type as the code above made it.
			builder.emit(.move, window.advanced(by: 3), operand)
			setLine(position)
			builder.emitCallNative(refusedType, window, argumentCount: 4)
			if let record {
				builder.emitDispatch(window, arguments: record)
				builder.emit(.ret, window)
			}
		}
		builder.bind(passed)
		release(to: mark)
	}

	// MARK: Declarations and names where they stand

	// A role declaration where it stands: the role was given its body at
	// the entry of the scope around it; the value is its type object.
	mutating func emitRoleDeclaration(_ declaration: RoleDeclaration, into target: Register, _ runtime: inout Runtime) throws {
		let position = declaration.nameRange.lowerBound
		if environment.isAnnouncedType(at: position) {
			try emitAnnouncedType(declaration.name.text, around: declaration.body.scope, into: target, runtime)
			return
		}
		try preEnterRole(declaration, &runtime)
		guard let type = roleTypes[position] else {
			throw internalError("The role '\(declaration.name.text)' was not declared", at: position)
		}
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, target, pooled)
	}

	mutating func emitSubsetDeclaration(_ declaration: SubsetDeclaration, into target: Register, _ runtime: inout Runtime) throws {
		let position = declaration.nameRange.lowerBound
		try preEnterSubset(declaration, &runtime)
		guard let type = subsetTypes[position] else {
			throw internalError("The subset '\(declaration.name.text)' was not declared", at: position)
		}
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, target, pooled)
	}

	// `$?PACKAGE`: the class or the role whose block is the nearest one
	// around.
	mutating func emitCurrentPackage(at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		switch environment.nearestPackage(from: lexicalScope) {
		case .classBody(let name)?, .roleBody(let name)?:
			guard let type = typeID(named: name.text, runtime) else {
				throw notYetImplemented("The type '\(name.text)'", at: position)
			}
			let pooled = builder.constant(typeObject: type)
			builder.emit(.loadConst, target, pooled)
		case nil:
			// Outside of every package the code belongs to the outermost
			// one, when the runtime has a type that stands for it.
			guard let type = runtime.findType(named: "GLOBAL") else {
				throw notYetImplemented("$?PACKAGE outside of a class or a role", at: position)
			}
			let pooled = builder.constant(typeObject: type)
			builder.emit(.loadConst, target, pooled)
		default:
			throw notYetImplemented("$?PACKAGE outside of a class or a role", at: position)
		}
	}
}
