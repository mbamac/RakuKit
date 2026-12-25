// The code generator: classes, and what packages share with them.
//
// A class comes into being in three steps.
//
// Before any code is generated, every class of the unit is declared in the
// runtime with its parents and its attributes (`declareClasses`): the code
// of the whole unit can then name the type and the place of every attribute,
// wherever the declaration stands.
//
// At the entry of the scope a class is declared in, the class is given what
// only exists while the program runs: the closures of its methods and of the
// default values of its attributes (`preEnterClass`). The variables and the
// routines its body declares are made at that moment too, so that the
// methods capture them. A method can therefore be called from anywhere in
// that scope, in front of the declaration as well, as a routine can.
//
// Where the declaration stands, the statements of its body run, once, in the
// frame of the code around it.
//
// The block of a package (`module M { … }`) is treated the same way, for the
// same reason: the routines it declares with `our` are known under the name
// of the package from the entry of the scope around it, and its statements
// run where it stands.
//
// A method is a routine whose first parameter, in register 0, is the
// invocant. `self` is that register, found by name like a variable, so a
// block nested in the method captures it. An attribute is reached through
// `self`, by the class that declares it and its index in that class.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// MARK: Declaring the classes of a unit

	// Declares every class of the unit in the runtime, in source order: a
	// class after its parents, which have to be declared in front of it,
	// and in front of the classes declared in its body. The attributes of
	// all of them follow once every type name of the unit is known.
	//
	// `findsRemoteTypes`: the statements are those of a unit, which builds
	// ahead the classes its entry does not reach (`findRemoteTypes`).
	mutating func declareClasses(_ statements: [Statement], findsRemoteTypes: Bool = false, _ runtime: inout Runtime) throws {
		// The roles first: a class names the ones it does. Then the names
		// and parents of the classes, then the subsets, one of which may
		// refine a class. The attributes last: one may be typed with a
		// subset, whose base may in turn be a class of the unit.
		let survey = TreeSurvey.typeDeclarations(in: statements)
		try declareRoles(survey.roles, &runtime)
		let written = survey.classes
		try keepAnnouncedTraits(written)
		let declarations = definingClasses(written)
		let undeclared = survey.undeclaredClassPlaces
		var unitSubsets: Set<String> = []
		for subset in survey.subsets {
			unitSubsets.insert(subset.name.text)
		}
		var declared: [(type: TypeID, fullName: String)] = []
		declared.reserveCapacity(declarations.count)
		for declaration in declarations {
			let position = declaration.nameRange.lowerBound
			try refuseUnsupportedForms(of: declaration, declaresNothing: undeclared.contains(position))
			guard let outer = environment.parent(of: declaration.body.scope) else {
				throw internalError("The class '\(declaration.name.text)' stands in no scope", at: position)
			}
			var parents: [TypeID] = []
			for (index, parent) in declaration.parents.enumerated()
			where declaration.parents[..<index].contains(where: { $0.name == parent.name }) {
				// Named where the class was announced and again where it
				// is defined.
				throw repeatedParent(parent.name.text, of: declaration, at: position)
			}
			for parent in declaration.parents {
				if parent.native != nil, parent.arguments == nil {
					// `is int`: the values of a native type are no objects
					// a class could add to.
					throw inheritanceUnsupported(parent, by: declaration)
				}
				guard let type = typeID(namedOrAliased: parent.name.text, from: outer, runtime) else {
					if unitSubsets.contains(parent.name.text)
						|| TreeSurvey.enums(in: statements, everywhere: true).contains(where: { $0.name == parent.name })
					{
						// A subset or an enumeration of the unit, which the
						// runtime is told about after the classes.
						throw inheritanceUnsupported(parent, by: declaration)
					}
					throw notYetImplemented("The type '\(parent.name.text)'", at: parent.range.lowerBound)
				}
				if runtime.types.isSubset(type) || CodeGenerator.isEnumeration(type, runtime) {
					// A subset has no objects of its own, and the values
					// of an enumeration are all the objects it will ever
					// have.
					throw inheritanceUnsupported(parent, by: declaration)
				}
				if parent.arguments != nil,
					type == .array || type == .hash || runtime.takesKeyType(type) || runtime.isNativeArrayBase(type)
				{
					// `is Array[Int]`, `is Hash[Int]`, `is Bag[Int]`,
					// `is array[int]`: the class of the containers with
					// elements or keys of that type, made now if nobody
					// has asked for it yet.
					parents.append(try writtenContainerType(parent, &runtime))
					continue
				}
				let isRationalOfIntegers = CodeGenerator.isRationalOfIntegers(parent)
				if runtime.types.isRole(type), parent.arguments == nil {
					// `is R` with a role: the parent is the class that
					// stands in for the role. The role is composed into
					// that class at the entry of the scope, in front of
					// the body of this one (`preEnterClass`).
					try settleRoleParents(isFinal: false, &runtime)
					let required = methodsRequired(by: type, runtime).sorted()
					if !required.isEmpty {
						// The class that stands in for the role would have
						// to have the methods the role only asks for; what
						// the class declared here has does not count.
						throw compileTimeError(
							"X::Comp::AdHoc",
							"Class \(declaration.name.text) can't pun role \(parent.name.text) because it has required methods: "
								+ "\(required.joined(separator: ", ")). Did you mean to use \"does\" instead?",
							at: parent.range.lowerBound)
					}
					guard let pun = try? runtime.punType(of: type) else {
						throw notYetImplemented("A class that inherits from the role '\(parent.text)'", at: parent.range.lowerBound)
					}
					roleParents[position, default: []].append(type)
					parents.append(pun)
					continue
				}
				guard !runtime.types.isRole(type), parent.arguments == nil || isRationalOfIntegers else {
					throw notYetImplemented("A class that inherits from the role '\(parent.text)'", at: parent.range.lowerBound)
				}
				// `is Real`: the parent is the type of the role, which is
				// made a class here. The role that brings its methods is
				// composed into it when the class declared here is built
				// (`emitBuiltinRoleParents`). `is Rational[Int,Int]` names
				// the one kind of rational the runtime has, so the
				// arguments select nothing.
				_ = runtime.classStandingIn(forBuiltinRole: type)
				parents.append(type)
			}
			if declaration.roles.contains(where: { $0.name.text == "X::Control" }),
				!parents.contains(where: { runtime.types.isSubtype($0, of: .exception) })
			{
				// A class that does the role of control exceptions is an
				// exception: it can be thrown, and its instances carry
				// what the machine keeps in one.
				parents.append(.exception)
			}
			if parents.isEmpty && declaration.isGrammar {
				// A grammar that names no parent is a `Grammar`.
				parents.append(runtime.grammarType)
			}
			if !declaration.roles.isEmpty {
				// The parents the roles of the class were declared with
				// (`role R is P`) are parents of the class, behind its
				// own.
				try settleRoleParents(isFinal: false, &runtime)
				var done: [TypeID] = []
				for written in declaration.roles {
					if let found = roleGroup(written, from: outer, runtime) {
						done.append(found)
					}
				}
				for parent in runtime.parentsBrought(byRoles: done) {
					if parents.contains(parent) {
						let parentName = runtime.types.name(of: parent)
						throw repeatedParent(parentName, of: declaration, at: position)
					}
					parents.append(parent)
				}
			}
			// The runtime knows a class under its name with the packages
			// around it; the scope knows it as written.
			var fullName = environment.packagePrefix(of: outer) + declaration.name.text
			let isAnonymous = declaration.name == ClassDeclaration.anonymousName
			let declaresNothing = undeclared.contains(position)
			// A class the scopes alone lead to gets no entry among the
			// names of the runtime, so that a type of its name further
			// out keeps the name: one declared with `my` inside a block, a
			// routine or a package, and one that declares no name.
			var isFoundByName = true
			var globalName: String?
			if isAnonymous {
				// A class without a name is known by its node alone; the
				// runtime gets a name for it that no program can write
				// and no other class of the runtime has.
				anonymousClassCount += 1
				fullName = "<anon|\(runtime.types.namedTypes.count + anonymousClassCount)>"
			} else if declaresNothing {
				// `anon class Foo`: the name is what the class calls
				// itself, and nothing more.
				fullName = declaration.name.text
				isFoundByName = false
			} else if declaration.name.parts.count > 1, declaration.name.parts[0] == "GLOBAL", declaration.scope != .my {
				// `class GLOBAL::E`: a class of the outermost package,
				// whatever package the declaration stands in.
				let rest = declaration.name.parts.dropFirst().joined(separator: "::")
				fullName = rest
				globalName = rest
			} else if declaration.scope == .my, outer != environment.unitScope {
				isFoundByName = false
			}
			if isEvaluatedText, isFoundByName, !isAnonymous, declaration.scope != .my, let existing = runtime.findType(named: fullName),
				runtime.types.isClass(existing), !extendsCoreTypes, !environment.contextIsModuleCode
			{
				// A text compiled while the program runs declares a class
				// of a package that has one of the name already: the
				// package is the same one, so the name is taken.
				throw environment.redeclaration("Redeclaration of symbol '\(declaration.name.text)'.", symbol: declaration.name.text, at: declaration.nameRange.upperBound)
			}
			let type: TypeID
			do {
				type = try runtime.declareClass(name: fullName, parents: parents, isFoundByName: isFoundByName)
			} catch {
				throw SyntaxError(
					.custom(
						typeName: "X::Comp::AdHoc",
						fields: [],
						message: "Could not build C3 linearization: ambiguous hierarchy"
					),
					at: position,
					in: source
				)
			}
			if !isAnonymous && !declaresNothing {
				environment.setClass(type, named: declaration.name.text, in: outer)
				if let globalName {
					environment.setClass(type, named: globalName, in: outer)
				}
			}
			classTypes[position] = type
			declared.append((type: type, fullName: fullName))
			try declareClassTraits(declaration, type, from: outer, &runtime)
			try declareTypeVersion(declaration.adverbs, of: type, &runtime)
			try checkRoles(of: declaration, type, from: outer, &runtime)
		}
		try settleRoleParents(isFinal: true, &runtime)
		try declareSubsets(survey.subsets, &runtime)
		for index in declarations.indices where declarations[index].attributeCount > 0 {
			let made = declared[index]
			let typeIsRW = declarations[index].isRW
			let scope = declarations[index].body.scope
			for written in TreeSurvey.attributes(in: declarations[index].body.statements, declaring: declarations[index].attributeCount) {
				let attribute = CodeGenerator.settledAccess(of: written, typeIsRW: typeIsRW)
				try declareAttribute(attribute, of: made.type, named: made.fullName, scope: scope, &runtime)
			}
		}
		// What `augment` adds comes last: the class it names may be one
		// of the unit, declared above.
		try declareAugmentations(survey.augmentations, &runtime)
		if findsRemoteTypes {
			findRemoteTypes(classes: written, augmentations: survey.augmentations)
		}
	}

	// The error for a parent a class has twice: named again, or brought by
	// a role as well.
	@inline(never)
	func repeatedParent(_ parentName: String, of declaration: ClassDeclaration, at position: Int) -> SyntaxError {
		compileTimeError("X::Comp::AdHoc", "Package '\(declaration.name.text)' already has parent '\(parentName)'", at: position)
	}

	// The error for a parent no class can be built on.
	@inline(never)
	func inheritanceUnsupported(_ parent: TypeConstraint, by declaration: ClassDeclaration) -> SyntaxError {
		SyntaxError(
			.custom(
				typeName: "X::Inheritance::Unsupported",
				fields: [
					SyntaxError.Field("child-typename", .string(declaration.name.text)),
					SyntaxError.Field("parent", .type(parent.name.text)),
				],
				message: "\(parent.name.text) does not support inheritance, so \(declaration.name.text) cannot inherit from it"
			),
			at: parent.range.lowerBound,
			in: source
		)
	}

	// The type a class names as its parent, or a body written with
	// `augment` as the type it adds to: the type of that name, or the one a
	// constant of that name was declared as (`constant C = Date`).
	func typeID(namedOrAliased name: String, from scope: ScopeID, _ runtime: borrowing Runtime) -> TypeID? {
		if let aliased = environment.typeNamed(byConstant: name, from: scope) {
			return typeID(named: aliased.text, from: scope, runtime)
		}
		return typeID(named: name, from: scope, runtime)
	}

	// Whether a type is an enumeration, `Bool` included: a type derived
	// from the one every enumeration is derived from.
	static func isEnumeration(_ type: TypeID, _ runtime: borrowing Runtime) -> Bool {
		if type == .bool {
			return true
		}
		guard let enumeration = runtime.findType(named: "Enumeration"), type != enumeration else {
			return false
		}
		return runtime.types.isSubtype(type, of: enumeration)
	}

	// Whether a parent is written `Rational[Int,Int]`.
	static func isRationalOfIntegers(_ parent: TypeConstraint) -> Bool {
		guard parent.name.text == "Rational", let arguments = parent.arguments, arguments.list.arguments.count == 2 else {
			return false
		}
		for argument in arguments.list.arguments {
			guard case .positional(let written) = argument, case .typeName(let name) = written.kind, name.text == "Int" else {
				return false
			}
		}
		return true
	}

	// The classes of a unit that are types of their own, in the order
	// they are declared in the runtime. A declaration that only announces
	// a class (`class C { ... }`) is none: the declaration of the same
	// name in the same scope that defines the class takes its place in
	// the order, so that what stands between the two can name the class
	// as a parent or as a type.
	//
	// What the announcement says about the class (`class C is P does R
	// is rw { ... }`) is said of the class: the declaration that defines
	// it is given here with the parents, the roles and the traits of the
	// announcement in front of its own. An adverb of the name counts from
	// the announcement, and from the definition where the announcement has
	// none of that key.
	@inline(never)
	mutating func definingClasses(_ written: [ClassDeclaration]) -> [ClassDeclaration] {
		// The nodes are large: they are read where they lie, and only the
		// ones that end up in another place are copied.
		var hasAnnouncement = false
		for index in written.indices where environment.isAnnouncedType(at: written[index].nameRange.lowerBound) {
			hasAnnouncement = true
			break
		}
		guard hasAnnouncement else {
			return written
		}
		// The declarations that define a class, by name, in source order:
		// an announcement looks for its definition among those of its own
		// name, not among all the classes behind it.
		var definitions: [String: [Int]] = [:]
		for index in written.indices where !environment.isAnnouncedType(at: written[index].nameRange.lowerBound) {
			definitions[written[index].name.text, default: []].append(index)
		}
		var result: [ClassDeclaration] = []
		var moved: Set<Int> = []
		for (index, declaration) in written.enumerated() {
			let position = declaration.nameRange.lowerBound
			if moved.contains(position) {
				continue
			}
			guard environment.isAnnouncedType(at: position) else {
				result.append(declaration)
				continue
			}
			let outer = environment.parent(of: declaration.body.scope)
			for laterIndex in definitions[declaration.name.text] ?? [] where laterIndex > index {
				let later = written[laterIndex]
				let place = later.nameRange.lowerBound
				if !moved.contains(place), environment.parent(of: later.body.scope) == outer {
					moved.insert(place)
					var defined = later
					defined.parents = declaration.parents + later.parents
					defined.roles = declaration.roles + later.roles
					defined.isRW = declaration.isRW || later.isRW
					defined.isHidden = declaration.isHidden || later.isHidden
					defined.hiddenParents = declaration.hiddenParents + later.hiddenParents
					defined.adverbs = declaration.adverbs
					for adverb in later.adverbs where !declaration.adverbs.contains(where: { $0.key == adverb.key }) {
						defined.adverbs.append(adverb)
					}
					if !declaration.roles.isEmpty {
						// The body of the class composes them where it is
						// built, in front of its own.
						announcedClassRoles[place] = declaration.roles
					}
					result.append(defined)
					break
				}
			}
		}
		return result
	}

	// The traits of the program on a declaration that only announces a
	// class (`class C is cached { ... }`) belong to the class, which the
	// declaration that defines it builds: they are kept for that one, the
	// declaration `definingClasses` puts in the place of the announcement.
	// Where the class is defined in no declaration of the same scope, there
	// is nobody to apply them, and the unit is refused instead of losing
	// them.
	@inline(never)
	mutating func keepAnnouncedTraits(_ written: [ClassDeclaration]) throws {
		// Collected apart and stored whole, so that declaring the same
		// classes again keeps each trait once.
		var kept: [Int: [CustomTrait]] = [:]
		defer {
			for (place, traits) in kept {
				announcedClassTraits[place] = traits
			}
		}
		// A node is large and a trait of the program on a class is rare:
		// the node is copied only once it is known to carry one.
		for index in written.indices where !written[index].customTraits.isEmpty {
			let declaration = written[index]
			let position = declaration.nameRange.lowerBound
			guard environment.isAnnouncedType(at: position) else {
				continue
			}
			let outer = environment.parent(of: declaration.body.scope)
			var defining: Int?
			for later in written[(index + 1)...] {
				let place = later.nameRange.lowerBound
				if later.name.text == declaration.name.text, !environment.isAnnouncedType(at: place),
					environment.parent(of: later.body.scope) == outer
				{
					defining = place
					break
				}
			}
			guard let defining else {
				throw notYetImplemented(
					"A trait on the class '\(declaration.name.text)', which is announced here and defined in another scope",
					at: declaration.customTraits[0].range.lowerBound)
			}
			kept[defining, default: []] += declaration.customTraits
		}
	}

	// A declaration that only announces a type, where it stands: nothing
	// runs, and the value is the type object of the type another
	// declaration of the name in the same scope defines, or `Nil` when
	// that scope has none.
	@inline(never)
	mutating func emitAnnouncedType(_ name: String, around body: ScopeID, into target: Register, _ runtime: borrowing Runtime) throws {
		if let outer = environment.parent(of: body), let type = environment.declaredClass(named: name, from: outer) {
			let pooled = builder.constant(typeObject: type)
			builder.emit(.loadConst, target, pooled)
			return
		}
		builder.emit(.loadNil, target)
	}

	func coreSigil(_ sigil: Sigil) -> ParameterInfo.Sigil {
		switch sigil {
		case .scalar:
			return .scalar
		case .array:
			return .array
		case .hash:
			return .hash
		case .code:
			return .code
		}
	}

	mutating func declareAttribute(
		_ attribute: RakuKitSyntax.AttributeDeclaration,
		of type: TypeID,
		named className: String,
		scope: ScopeID,
		_ runtime: inout Runtime
	) throws {
		try refuseUnsupportedForms(of: attribute)
		var declared = RakuKitCore.AttributeDeclaration(name: attribute.variable.name, sigil: coreSigil(attribute.variable.sigil))
		declared.isPublic = attribute.hasAccessor
		declared.isRW = attribute.isRW && attribute.hasAccessor
		declared.isReadonly = attribute.isReadonly
		if let constraint = attribute.type {
			if let native = constraint.native {
				guard attribute.variable.sigil == .scalar || attribute.variable.sigil == .array else {
					throw notYetImplemented("Attributes of this kind declared with the type '\(constraint.name.text)'", at: constraint.range.lowerBound)
				}
				declared.native = coreNative(constraint)
				if attribute.variable.sigil == .array {
					// An array of a native type: the runtime makes it
					// from the type the elements are named with.
					guard let named = typeID(named: constraint.name.text, from: scope, runtime) else {
						throw notYetImplemented("The type '\(constraint.name.text)'", at: constraint.range.lowerBound)
					}
					declared.type = named
				} else {
					switch native {
					case .int:
						declared.type = .int
					case .num:
						declared.type = .num
					case .str:
						declared.type = .str
					}
				}
			} else if constraint.arguments != nil, attribute.variable.sigil == .scalar {
				// `has Array[Numeric] $.a`, `has Positional[Int] $.a`: the
				// type of the arrays with elements of the type between
				// the brackets.
				var bare = constraint
				bare.definedness = nil
				declared.type = try writtenContainerType(bare, &runtime)
				declared.definedness = CodeGenerator.descriptorDefinedness(of: constraint)
			} else {
				guard let found = typeID(named: constraint.name.text, from: scope, runtime) else {
					throw notYetImplemented("The type '\(constraint.name.text)'", at: constraint.range.lowerBound)
				}
				declared.type = found
				// `has Int:D $.x`: the container holds every value stored
				// in it to that, as the one of a variable does.
				declared.definedness = CodeGenerator.descriptorDefinedness(of: constraint)
			}
		}
		if runtime.declareAttribute(declared, in: type) == nil {
			throw internalError(
				"Package '\(className)' already has an attribute named '\(attribute.storageName)'",
				at: attribute.variable.range.lowerBound
			)
		}
	}

	// The place of an attribute named in the body of the class being
	// generated: the key the runtime finds it by.
	func attributeKey(_ variable: Variable, _ runtime: borrowing Runtime) throws -> Int64 {
		let position = variable.range.lowerBound
		guard let type = currentClass else {
			throw internalError("The attribute '\(variable.text)' is used outside of a class", at: position)
		}
		guard let index = runtime.types.attributeIndex(named: variable.name, sigil: coreSigil(variable.sigil), in: type) else {
			throw internalError("The class has no attribute '\(variable.text)'", at: position)
		}
		return Runtime.attributeKey(declaredBy: type, index: index)
	}

	// The key of an attribute named in a method, in a register. In a class
	// it is a constant. In a role it is a variable of the role's body,
	// which the method captures: where the attribute lies is known only
	// when the role is composed into a class.
	mutating func emitAttributeKey(_ variable: Variable, into target: Register, _ runtime: borrowing Runtime) throws {
		if currentClass == nil, let location = locate(CodeGenerator.roleKeyName(variable.name, coreSigil(variable.sigil))) {
			emitLoad(location, into: target)
			return
		}
		if isEvaluatedText, !environment.contextNamesClass, let type = currentClass,
			runtime.types.attributeIndex(named: variable.name, sigil: coreSigil(variable.sigil), in: type) == nil
		{
			// A text compiled by a method of a role goes by the class of
			// the object the method runs on, which may be one that
			// inherits from the class the role went into: the attribute
			// is that of the nearest class of the linearization that has
			// one of the name. The classes exist, composed, by now.
			for member in runtime.types.mro(of: type) where member != type {
				if let index = runtime.types.attributeIndex(named: variable.name, sigil: coreSigil(variable.sigil), in: member) {
					builder.emitLoadInt(target, Runtime.attributeKey(declaredBy: member, index: index))
					return
				}
			}
		}
		if let type = currentClass,
			runtime.types.attributeIndex(named: variable.name, sigil: coreSigil(variable.sigil), in: type) == nil,
			!runtime.types.conformances(of: type).isEmpty
		{
			// Not an attribute the class declares: one a role of the
			// class brings, whose place is known when the role has been
			// composed.
			let mark = nextRegister
			let window = try allocate(3, at: variable.range.lowerBound)
			let pooled = builder.constant(typeObject: type)
			builder.emit(.loadConst, window, pooled)
			let name = builder.constant(string: variable.name)
			builder.emit(.loadConst, window.advanced(by: 1), name)
			builder.emitLoadInt(window.advanced(by: 2), Int64(coreSigil(variable.sigil).rawValue))
			builder.emitCallNative(runtime.roleIntrinsics.attributeKeyByName, window, argumentCount: 3)
			builder.emit(.move, target, window)
			release(to: mark)
			return
		}
		builder.emitLoadInt(target, try attributeKey(variable, runtime))
	}

	// MARK: The entry of the scope around a package or a class

	// Makes, at the entry of a scope, what the packages and classes
	// declared in it need to exist before their statements run.
	//
	// `blocks` are the package blocks of the scope
	// (`TreeSurvey.ScopeSurvey.packageBlocks`).
	mutating func preEnterPackages(_ blocks: [Expr], _ runtime: inout Runtime) throws {
		for expression in blocks {
			switch expression.kind {
			case .package(let package):
				try preEnterPackage(package.body, &runtime)
			case .classDeclaration(let declaration), .anonymousClass(let declaration):
				try preEnterClass(declaration, &runtime)
			case .typeAugmentation(let augmentation):
				try preEnterAugmentation(augmentation, &runtime)
			default:
				break
			}
		}
	}

	// Gives the roles and the subsets declared in a scope what only
	// exists while the program runs: the bodies of the roles and the
	// conditions of the subsets, closures over that scope. Done in front
	// of the classes of the scope, which compose the roles.
	mutating func preEnterRoles(_ blocks: [Expr], _ runtime: inout Runtime) throws {
		for expression in blocks {
			switch expression.kind {
			case .roleDeclaration(let declaration):
				try preEnterRole(declaration, &runtime)
			case .subsetDeclaration(let declaration):
				try preEnterSubset(declaration, &runtime)
			default:
				break
			}
		}
	}

	// The variables and routines of the block of a package. The registers
	// they take are those of the scope around the block, and stay taken
	// until that scope is left; the names are out of reach again until the
	// block itself is entered.
	mutating func preEnterPackage(_ block: Block, _ runtime: inout Runtime) throws {
		guard !preEntered.contains(block.scope) else {
			return
		}
		let position = block.range.lowerBound
		try enterScope(block.scope, block.statements, at: position, &runtime)
		try emitPackageRoutines(of: block.scope, block.statements, at: position, &runtime)
		scopeChain.removeLast()
		preEntered.insert(block.scope)
	}

	// The routines a package or a class declares with `our` are known under
	// its name: each goes into the variable of the package that a call
	// written with the package (`M::f(…)`) reads.
	mutating func emitPackageRoutines(of scope: ScopeID, _ statements: [Statement], at position: Int, _ runtime: inout Runtime) throws {
		let prefix = packagePrefix(of: scope)
		guard !prefix.isEmpty else {
			return
		}
		var stored: Set<String> = []
		for declaration in TreeSurvey.routines(in: statements) where declaration.scope == .our {
			guard let name = declaration.name?.text, !stored.contains(name), let home = variableRegisters[scope]?["&" + name] else {
				continue
			}
			stored.insert(name)
			let container = runtime.globalVariable("&" + prefix + name)
			let mark = nextRegister
			let holder = try allocate(at: position)
			let pooled = builder.constant(rooted: container)
			builder.emit(.loadConst, holder, pooled)
			builder.emit(.assign, holder, home)
			release(to: mark)
		}
	}

	// Gives a class its methods and the default values of its attributes,
	// and makes the variables and routines of its body.
	mutating func preEnterClass(_ declaration: ClassDeclaration, _ runtime: inout Runtime) throws {
		let block = declaration.body
		guard !preEntered.contains(block.scope) else {
			return
		}
		let position = declaration.nameRange.lowerBound
		if environment.isAnnouncedType(at: position) {
			// Only announced here: the declaration that defines the class
			// gives it everything.
			return
		}
		guard let type = classTypes[position] else {
			throw notYetImplemented("A class declared in code that runs while the program is read", at: position)
		}
		// In a unit of the core prelude a class may stand for a type of
		// the runtime: its methods are compiled as methods of that type,
		// and are given to it.
		let memberType = coreExtensionTarget(of: declaration, runtime) ?? type
		let outerClass = currentClass
		currentClass = memberType
		defer { currentClass = outerClass }
		// What is generated for the body belongs to no class around this
		// one that is being built ahead.
		let outerRecording = recordingEarly
		recordingEarly = nil
		defer { recordingEarly = outerRecording }

		setLine(position)
		try emitBuiltinRoleParents(of: type, at: position, &runtime)
		for role in roleParents[position] ?? [] {
			// A parent written as a role: the class that stands in for
			// the role gets what the role brings before this class is
			// built on it.
			let mark = nextRegister
			let holder = try allocate(at: position)
			let pooled = builder.constant(typeObject: role)
			builder.emit(.loadConst, holder, pooled)
			try emitPunIfRole(holder, at: position, &runtime)
			release(to: mark)
		}
		try emitClassCall(runtime.classIntrinsics.beginClass, type, at: position)
		let customTraits = (announcedClassTraits[position] ?? []) + declaration.customTraits
		if !customTraits.isEmpty {
			// The traits of the program on the class itself, in front of
			// everything its body gives it: first those written where the
			// class was only announced.
			let mark = nextRegister
			let object = try allocate(at: position)
			try emitClassObject(type, into: object, at: position)
			try emitProgramTraits(customTraits, on: object, declaring: "class", expecting: "", &runtime)
			release(to: mark)
		}
		try enterScope(block.scope, block.statements, at: block.range.lowerBound, &runtime)
		try emitPackageRoutines(of: block.scope, block.statements, at: position, &runtime)
		// The roles in front of the members of the class: a method the
		// class declares replaces one a role has given it.
		// Those named where the class was only announced come first.
		for role in (announcedClassRoles[position] ?? []) + declaration.roles {
			try emitComposition(of: composedRole(role, from: lexicalScope, runtime), into: type, isDirect: true, &runtime)
		}
		recordingEarly = openEarlyBuild(of: declaration, type, runtime)
		// `is rw` may have been said where the class was announced: the
		// runtime was told then.
		try emitClassMembers(
			declaration.body, attributeCount: declaration.attributeCount, memberType,
			typeIsRW: declaration.isRW || runtime.isClassRW(type), &runtime)
		recordingEarly = nil
		setLine(position)
		try emitClassCall(runtime.classIntrinsics.composeClass, type, at: position)
		scopeChain.removeLast()
		preEntered.insert(block.scope)
	}

	// A call of one of the natives that build a class: the class, then a
	// name or an index, then a closure, as far as they are given.
	//
	// Without a type the class is the one a role is being composed into,
	// which the body of the role knows only when it runs.
	mutating func emitClassCall(
		_ native: NativeID,
		_ type: TypeID?,
		name: String? = nil,
		index: Int? = nil,
		function: CompiledFunction? = nil,
		at position: Int
	) throws {
		let mark = nextRegister
		let window = try allocate(3, at: position)
		try emitClassObject(type, into: window, at: position)
		var count = 1
		if let name {
			let text = builder.constant(string: name)
			builder.emit(.loadConst, window.advanced(by: 1), text)
			count = 2
		} else if let index {
			builder.emitLoadInt(window.advanced(by: 1), Int64(index))
			count = 2
		}
		if let function {
			emitClosure(function, into: window.advanced(by: count))
			count += 1
		}
		builder.emitCallNative(native, window, argumentCount: count)
		release(to: mark)
	}

	// The members of a class, in an order that lets each find what it
	// needs: the methods declared with `my` or `our`, which are routines of
	// the body; the `proto` methods, whose dispatchers the candidates then
	// join; the other methods; the accessors and the default values of the
	// attributes.
	//
	// `body` is the body of the class, or one that adds to the class
	// (`augment`). `typeIsRW`: the class is declared `is rw`, which every
	// attribute follows that does not say otherwise. `attributeCount`: how
	// many attributes the body declares, as its node says.
	mutating func emitClassMembers(_ body: Block, attributeCount: Int, _ type: TypeID, typeIsRW: Bool, _ runtime: inout Runtime) throws {
		var declaredNames = try emitMethods(
			of: body.scope,
			body.statements,
			type,
			packageName: runtime.types.name(of: type),
			&runtime
		)

		for written in TreeSurvey.attributes(in: body.statements, declaring: attributeCount) {
			let attribute = CodeGenerator.settledAccess(of: written, typeIsRW: typeIsRW)
			let position = attribute.variable.range.lowerBound
			guard let index = runtime.types.attributeIndex(named: attribute.variable.name, sigil: coreSigil(attribute.variable.sigil), in: type) else {
				throw internalError("The class has no attribute '\(attribute.storageName)'", at: position)
			}
			// Read once: the node builds the value for every question.
			let traits = attribute.traits
			// A method the class declares under the name takes the place
			// of the accessor.
			if !traits.customTraits.isEmpty {
				// The traits of the program run first: they say which
				// accessor the attribute gets.
				var accessors: (value: CompiledFunction, container: CompiledFunction)?
				if attribute.hasAccessor && !declaredNames.contains(attribute.variable.name) {
					declaredNames.insert(attribute.variable.name)
					var plain = attribute
					plain.isRW = false
					var writable = attribute
					writable.isRW = true
					let value = try compileAccessor(plain, type, index, &runtime)
					let container = try compileAccessor(writable, type, index, &runtime)
					accessors = (value: value, container: container)
				}
				try emitAttributeTraits(attribute, type, index, accessors: accessors, &runtime)
			} else if attribute.hasAccessor && !declaredNames.contains(attribute.variable.name) {
				declaredNames.insert(attribute.variable.name)
				let function = try compileAccessor(attribute, type, index, &runtime)
				setLine(position)
				let native = try memberNative(.method, at: position, runtime)
				try emitClassCall(native, type, name: attribute.variable.name, function: function, at: position)
				noteEarlyMember(native, type, name: attribute.variable.name, function, at: position, runtime)
			}
			if attribute.requirement != nil {
				let mark = nextRegister
				let key = try allocate(at: position)
				builder.emitLoadInt(key, Runtime.attributeKey(declaredBy: type, index: index))
				try emitAttributeRequirement(attribute, key: key, &runtime)
				release(to: mark)
			}
			if let container = traits.containerType {
				let mark = nextRegister
				let key = try allocate(at: position)
				builder.emitLoadInt(key, Runtime.attributeKey(declaredBy: type, index: index))
				try emitAttributeContainerType(container, key: key, at: position, &runtime)
				release(to: mark)
			} else if let shape = traits.shape {
				// `has @.a[2;3]`: the class is told, when its body runs,
				// what the arrays are made from; the sizes are read when
				// an object is made.
				let mark = nextRegister
				let key = try allocate(at: position)
				builder.emitLoadInt(key, Runtime.attributeKey(declaredBy: type, index: index))
				try emitAttributeShape(attribute, shape, key: key, at: position, &runtime)
				release(to: mark)
			}
			let startsAsMu = CodeGenerator.isDeclaredMu(attribute)
			let hasConstraint = traits.constraint != nil || attribute.traitDefault != nil || startsAsMu
			if hasConstraint {
				let mark = nextRegister
				let key = try allocate(at: position)
				builder.emitLoadInt(key, Runtime.attributeKey(declaredBy: type, index: index))
				try emitAttributeTraits(attribute, key: key, at: position, &runtime)
				release(to: mark)
			}
			if !traits.customTraits.isEmpty || attribute.requirement != nil || traits.containerType != nil
				|| traits.shape != nil || hasConstraint
			{
				// What the class is told here is computed in the scope of
				// the body: nothing that can be done ahead of it.
				spoilEarlyBuild()
			}
			if let value = attribute.defaultValue {
				let function = try compileAttributeDefault(value, name: attribute.storageName, &runtime)
				setLine(position)
				try emitClassCall(runtime.classIntrinsics.setAttributeDefault, type, index: index, function: function, at: position)
				noteEarlyDefault(of: type, index: index, function, at: position, runtime)
			}
		}
	}

	// The type object of the class whose members are being emitted: a
	// constant, or, in the body of a role, the class the role is being
	// composed into.
	mutating func emitClassObject(_ type: TypeID?, into target: Register, at position: Int) throws {
		if let type {
			let pooled = builder.constant(typeObject: type)
			builder.emit(.loadConst, target, pooled)
			return
		}
		guard let location = locate(CodeGenerator.composingClassName) else {
			throw internalError("No class is being composed here", at: position)
		}
		emitLoad(location, into: target)
	}

	// The methods of a class or of a role, see `emitClassMembers`. Returns
	// the names that are taken, which no accessor may take again.
	mutating func emitMethods(
		of scope: ScopeID,
		_ statements: [Statement],
		_ type: TypeID?,
		packageName: String,
		_ runtime: inout Runtime
	) throws -> Set<String> {
		let methods = TreeSurvey.methods(in: statements)
		var declaredNames: Set<String> = []
		var singles: Set<String> = []

		for method in methods where method.scope != nil {
			guard let name = method.name else {
				continue
			}
			let position = method.nameRange?.lowerBound ?? method.body.range.lowerBound
			guard method.multiplicity == .single else {
				throw notYetImplemented("A multi method declared with 'my' or 'our'", at: position)
			}
			guard let home = variableRegisters[scope]?["&" + name] else {
				throw internalError("Method '\(name)' has no storage", at: position)
			}
			let function = try compileMethod(method, &runtime)
			setLine(position)
			emitClosure(function, into: home)
			filledMethodHomes.insert(method.body.range.lowerBound)
			let prefix = packagePrefix(of: scope)
			if method.scope == .our, !prefix.isEmpty {
				// Known under the name of its package too, like a
				// routine declared with `our` (`emitPackageRoutines`).
				let container = runtime.globalVariable("&" + prefix + name)
				let mark = nextRegister
				let holder = try allocate(at: position)
				let pooled = builder.constant(rooted: container)
				builder.emit(.loadConst, holder, pooled)
				builder.emit(.assign, holder, home)
				release(to: mark)
			}
		}

		for method in methods where method.scope == nil && method.multiplicity == .proto {
			guard let name = method.name else {
				continue
			}
			let position = method.nameRange?.lowerBound ?? method.body.range.lowerBound
			guard method.keyword == .method else {
				throw notYetImplemented("A proto submethod", at: position)
			}
			if type != nil {
				// The candidates join a dispatcher that is made here.
				spoilEarlyBuild()
			}
			declaredNames.insert(name)
			let function = try compileMethod(method, &runtime)
			setLine(position)
			let mark = nextRegister
			let window = try allocate(2, at: position)
			try emitClassObject(type, into: window, at: position)
			let text = builder.constant(string: name)
			builder.emit(.loadConst, window.advanced(by: 1), text)
			builder.emitCallNative(runtime.classIntrinsics.methodDispatcher, window, argumentCount: 2)
			emitClosure(function, into: window.advanced(by: 1))
			builder.emitCallNative(runtime.intrinsics.setProto, window, argumentCount: 2)
			release(to: mark)
		}

		for method in methods where method.scope == nil && method.multiplicity != .proto {
			guard let name = method.name else {
				continue
			}
			let position = method.nameRange?.lowerBound ?? method.body.range.lowerBound
			if type == nil && CodeGenerator.isStub(method) {
				// A method a role only asks for: the class gets it from
				// elsewhere, which was checked when the class was declared.
				continue
			}
			declaredNames.insert(name)
			let native: NativeID
			if method.multiplicity == .multi {
				guard method.keyword == .method else {
					throw notYetImplemented("A multi submethod", at: position)
				}
				native = try memberNative(.multi, at: position, runtime)
			} else {
				let key = method.keyword.rawValue + " " + name
				if singles.contains(key) {
					throw SyntaxError(
						.custom(
							typeName: "X::Method::Duplicate",
							fields: [
								SyntaxError.Field("method-type", .string(method.keyword.rawValue)),
								SyntaxError.Field("method", .string(name)),
								SyntaxError.Field("typename", .string(packageName)),
							],
							message: "Package '\(packageName)' already has a \(method.keyword.rawValue) '\(name)' (did you mean to declare a multi method?)"
						),
						at: position,
						in: source
					)
				}
				singles.insert(key)
				native = try memberNative(method.keyword == .submethod ? .submethod : .method, at: position, runtime)
			}
			let function = try compileMethod(method, handlesTraits: true, &runtime)
			setLine(position)
			if CodeGenerator.hasLateTraits(custom: method.customTraits, builtin: method.builtinTraits, signature: method.signature) {
				try emitMethodWithTraits(method, function, native, type, name: name, at: position, &runtime)
				if type != nil {
					// The traits run in the scope of the body.
					spoilEarlyBuild()
				}
				continue
			}
			try emitClassCall(native, type, name: name, function: function, at: position)
			noteEarlyMember(native, type, name: name, function, at: position, runtime)
		}
		// The regexes declared as methods: `token`, `rule`, `regex`.
		let regexNames = try emitRegexMethods(statements, type, &runtime)
		if type != nil, !regexNames.isEmpty {
			spoilEarlyBuild()
		}
		declaredNames.formUnion(regexNames)
		return declaredNames
	}

	// MARK: Methods

	// `handlesTraits`: see `compileRoutine`.
	mutating func compileMethod(_ declaration: MethodDeclaration, handlesTraits: Bool = false, _ runtime: inout Runtime) throws -> CompiledFunction {
		if !handlesTraits {
			try refuseCustomTraits(declaration.customTraits, on: "a method")
			try refuseBuiltinTraits(declaration.builtinTraits, on: "a method")
		}
		let role: RoutineRole
		switch declaration.multiplicity {
		case .single:
			role = .single
		case .multi:
			role = .candidate
		case .proto:
			role = .proto
		}
		return try compileFunction(
			kind: .routine,
			name: declaration.name ?? declaration.detachedName ?? "",
			body: declaration.body,
			signature: handlesTraits ? CodeGenerator.withoutParameterTraits(declaration.signature) : declaration.signature,
			closureType: .method,
			role: role,
			isMethod: true,
			isDefault: declaration.isDefault,
			marks: CodeGenerator.marks(of: declaration.traits, usesCallerContext: declaration.usesCallerContext),
			returnsRaw: declaration.traits.returnsContainer,
			returnKeepsContainer: declaration.traits.contains(.raw),
			deprecated: declaration.deprecation.map {
				DeprecatedRoutine(
					trait: $0, kind: declaration.keyword == .submethod ? "Submethod" : "Method",
					package: packageName(around: declaration.body.scope))
			},
			&runtime
		)
	}

	// Declares the invocant of the method being generated, in register 0,
	// and makes `self` and the invocant's own variable names for it.
	//
	// The invocant has the type of the class, which is what orders `multi`
	// candidates of a class and of its parents. A method call has found the
	// method by the type of the invocant, so nothing is checked on the way
	// in, and a method whose signature needs no binding keeps the short
	// way; only an invocant that has to be an instance, or a type object,
	// asks for the binding.
	//
	// Returns whether it does.
	mutating func emitInvocant(_ invocant: Parameter?, scope: ScopeID, isCandidate: Bool, at position: Int, _ runtime: inout Runtime) throws -> Bool {
		var info = ParameterInfo(name: invocant?.variable?.text ?? invocant?.sigilless?.name ?? "", type: currentClass ?? .mu)
		info.isInvocant = true
		var binds = false
		if let invocant {
			try refuseUnsupportedForms(of: invocant, asInvocant: true)
			if invocant.type?.name.text == CodeGenerator.composingClassTypeName
				|| invocant.type?.name.text == CodeGenerator.currentRoleTypeName
			{
				// The class the method stands in, or the role it is
				// written in, which that class does: the type the
				// invocant has anyway.
			} else if let type = try parameterType(invocant, runtime) {
				info.type = type
			}
			info.definedness = definedness(of: invocant.type)
			if info.definedness != .any && !isCandidate {
				binds = true
			}
		}
		info.absentType = info.type
		builder.declareParameter(0, info)
		// A method takes any named argument: the ones it has no parameter
		// for are passed over. Not so in a class declared `is hidden`,
		// whose methods take what they declare and nothing else.
		builder.ignoresUnexpectedNamed = !isHiddenClass(currentClass, runtime)
		var names = variableRegisters[scope] ?? [:]
		names[CodeGenerator.selfName] = Register(0)
		if let variable = invocant?.variable {
			names[variable.text] = Register(0)
		}
		variableRegisters[scope] = names
		setLine(position)
		if let sigilless = invocant?.sigilless {
			// An invocant written without a sigil is the argument as it
			// was passed: taken before `self` loses the container, so a
			// caller that hands the variable over gets the variable under
			// the name. It has a register of its own, because `self`
			// stays the value.
			let home = try allocate(at: position)
			builder.emit(.move, home, Register(0))
			try emitSigillessParameter(sigilless, home, scope: scope, &runtime)
		}
		// A method call passes the invocant without its container; a call
		// of the method as a routine may not.
		builder.emit(.decont, Register(0), Register(0))
		if let capture = invocant?.typeCapture {
			// `method m(::T: …)`: the type of the invocant, under a name.
			try emitCapturedType(capture, of: Register(0), scope: scope, &runtime)
		}
		return binds
	}

	// The accessor of an attribute declared with a dot: a method of the
	// attribute's name that gives its value, or, for an array or a hash,
	// the attribute itself.
	mutating func compileAccessor(
		_ attribute: RakuKitSyntax.AttributeDeclaration,
		_ type: TypeID,
		_ index: Int,
		_ runtime: inout Runtime
	) throws -> CompiledFunction {
		let position = attribute.variable.range.lowerBound
		beginFunction(kind: .routine, name: attribute.variable.name, parameterCount: 1, closureType: .method, at: position)
		defer { endFunction() }
		var info = ParameterInfo(name: "", type: type)
		info.isInvocant = true
		info.absentType = type
		builder.declareParameter(0, info)
		builder.ignoresUnexpectedNamed = true
		let window = try allocate(2, at: position)
		builder.emit(.decont, window, Register(0))
		builder.emitLoadInt(window.advanced(by: 1), Runtime.attributeKey(declaredBy: type, index: index))
		// Declared `is rw`, the accessor of a scalar gives the container
		// of the attribute, as it is: an assignment to what the accessor
		// gives is an assignment to the attribute, judged by the
		// descriptor the container carries (type, condition, default).
		let givesValue = attribute.variable.sigil == .scalar && !attribute.isRW
		let native = givesValue ? runtime.classIntrinsics.attributeValue : runtime.classIntrinsics.attribute
		builder.emitCallNative(native, window, argumentCount: 2)
		if let trait = attribute.deprecation {
			// Declared `is DEPRECATED`, the attribute is reported where its
			// accessor is called.
			let deprecated = DeprecatedRoutine(trait: trait, kind: "Method", package: runtime.types.name(of: type))
			try emitDeprecationNotice(deprecated, name: attribute.variable.name, at: position, &runtime)
		}
		builder.emit(.ret, window)
		let code = try builder.finish(&runtime)
		runtime.heap.protect(.object(code))
		return CompiledFunction(code: code, captureNames: captureNames)
	}

	// Refuses the default value of an attribute declared in a block or a
	// routine of the body when it names something that block or routine
	// declares. The value is computed when an object is made, by a function
	// of the body of the class, and what the block declared is not there
	// to be read.
	@inline(never)
	func refuseEnclosedDefault(_ value: AttributeDefault) throws {
		var enclosed: Set<String> = []
		var foundBody = false
		var scope = environment.parent(of: value.scope)
		while let current = scope, !foundBody {
			switch environment.kind(of: current) {
			case .some(.classBody), .some(.roleBody), .none:
				foundBody = true
			default:
				for declared in environment.declarations(in: current) {
					enclosed.insert(declared.name)
				}
				scope = environment.parent(of: current)
			}
		}
		enclosed.remove(CodeGenerator.selfName)
		guard !enclosed.isEmpty else {
			return
		}
		var named: String? = nil
		TreeSurvey.visit(value.expression, reach: .unit) { expression in
			var name: String? = nil
			switch expression.kind {
			case .variable(let variable):
				if !variable.isQualified && variable.twigil == nil {
					name = variable.text
				}
			case .call(let call):
				name = "&" + call.name.text
			case .termName(let term):
				name = term.text
			default:
				break
			}
			if named == nil, let name, enclosed.contains(name) {
				named = name
			}
		}
		if let named {
			throw notYetImplemented(
				"A default value of an attribute that uses '\(named)' of the block or routine the attribute is declared in",
				at: value.expression.range.lowerBound)
		}
	}

	// The default value of an attribute: a function of the object being
	// constructed, which is `self` in the expression, that returns what the
	// expression gives. The runtime assigns it to the attribute.
	mutating func compileAttributeDefault(_ value: AttributeDefault, name: String, _ runtime: inout Runtime) throws -> CompiledFunction {
		try refuseEnclosedDefault(value)
		let position = value.expression.range.lowerBound
		beginFunction(kind: .routine, name: name, parameterCount: 1, closureType: .block, at: position)
		defer { endFunction() }
		var info = ParameterInfo(name: "", type: currentClass ?? .mu)
		info.isInvocant = true
		info.absentType = info.type
		builder.declareParameter(0, info)
		variableRegisters[value.scope] = [CodeGenerator.selfName: Register(0)]
		let statement = Statement(kind: .expression(value.expression), range: value.expression.range)
		let result = try allocate(at: position)
		try emitFunctionEntry([statement], scope: value.scope, at: position, &runtime)
		try emitExpression(value.expression, into: result, &runtime)
		leaveScope()
		builder.emit(.ret, result)
		let code = try builder.finish(&runtime)
		runtime.heap.protect(.object(code))
		return CompiledFunction(code: code, captureNames: captureNames)
	}

	// MARK: Declarations where they stand

	// A class declaration where it stands: the statements of its body run,
	// and the value is the type object.
	mutating func emitClassDeclaration(_ declaration: ClassDeclaration, into target: Register, _ runtime: inout Runtime) throws {
		let position = declaration.nameRange.lowerBound
		if environment.isAnnouncedType(at: position) {
			try emitAnnouncedType(declaration.name.text, around: declaration.body.scope, into: target, runtime)
			return
		}
		// Nothing has entered the scope around the declaration in the usual
		// way when this is still to do.
		try preEnterClass(declaration, &runtime)
		guard let type = classTypes[position] else {
			throw internalError("The class '\(declaration.name.text)' was not declared", at: position)
		}
		let outerClass = currentClass
		currentClass = type
		defer { currentClass = outerClass }
		for statement in declaration.body.statements {
			if case .expression(let expression) = statement.kind, case .method(let method) = expression.kind {
				methodStatements.insert(method.body.range.lowerBound)
			}
		}
		let mark = nextRegister
		let scratch = try allocate(at: position)
		// A class that was only announced and then added to is a class
		// with nothing of its own: the term that announced it does not run.
		if !CodeGenerator.isQuietStubBody(declaration.body) {
			try emitBlock(declaration.body, into: scratch, &runtime)
		}
		release(to: mark)
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, target, pooled)
	}

	// A method declaration where it stands. A named method of a class was
	// added to the class at the entry of the scope around the class; one
	// declared with `my` or `our` is a routine of the body. An anonymous
	// method is made here.
	mutating func emitMethodValue(_ declaration: MethodDeclaration, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard let name = declaration.name else {
			guard declaration.multiplicity == .single else {
				throw notYetImplemented("A multi method without a name", at: position)
			}
			let function = try compileMethod(declaration, &runtime)
			setLine(position)
			emitClosure(function, into: target)
			return
		}
		if declaration.scope != nil, let location = locate("&" + name) {
			if case .register(let home) = location, !filledMethodHomes.contains(declaration.body.range.lowerBound) {
				try emitLexicalMethod(declaration, into: home, at: position, &runtime)
			}
			emitLoad(location, into: target)
			return
		}
		if declaration.scope == nil, try emitMethodOfContextClass(declaration, named: name, at: position, into: target, &runtime) {
			return
		}
		if declaration.scope == nil, usesValue(ofMethodAt: declaration.body.range.lowerBound),
			try emitDeclaredMethod(named: name, at: position, into: target, &runtime)
		{
			return
		}
		builder.emit(.loadNil, target)
	}

	// Tells whether the value of a method declaration is used: the
	// declaration is part of a larger expression (`our &m = method m { … }`).
	// One that is a statement by itself leaves a value nobody reads, and
	// nothing is looked up for it.
	func usesValue(ofMethodAt place: Int) -> Bool {
		!methodStatements.contains(place)
	}

	// A named method of a class where its declaration stands as a value:
	// the method itself, which the class was given at the entry of the
	// scope around it, asked for by name when the code runs. Returns false,
	// having emitted nothing, outside of a class.
	@inline(never)
	mutating func emitDeclaredMethod(named name: String, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard let type = currentClass, runtime.types.isClass(type) else {
			return false
		}
		let mark = nextRegister
		let lookup = try allocate(2, at: position)
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, lookup, pooled)
		let text = builder.constant(string: name)
		builder.emit(.loadConst, lookup.advanced(by: 1), text)
		setLine(position)
		builder.emitCallNative(runtime.classIntrinsics.methodCallable, lookup, argumentCount: 2)
		let found = builder.newLabel()
		let done = builder.newLabel()
		builder.emitJumpIfPresent(lookup, to: found)
		builder.emit(.loadNil, target)
		builder.emitJump(to: done)
		builder.bind(found)
		builder.emit(.move, target, lookup)
		builder.bind(done)
		release(to: mark)
		return true
	}

	// A named method declared by a text that is compiled while the body
	// or a method of a class runs, outside of any class the text itself
	// declares: the method is added to that class, which is complete or
	// being built, where the declaration stands. False when the
	// declaration is none of that kind.
	@inline(never)
	mutating func emitMethodOfContextClass(
		_ declaration: MethodDeclaration,
		named name: String,
		at position: Int,
		into target: Register,
		_ runtime: inout Runtime
	) throws -> Bool {
		guard isEvaluatedText, environment.contextNamesClass, let type = currentClass, type == environment.contextClass,
			runtime.types.isClass(type), let outer = environment.parent(of: declaration.body.scope)
		else {
			return false
		}
		switch environment.nearestPackage(from: outer) {
		case .classBody?, .roleBody?:
			// A member of a class or a role of the text itself, which
			// was given to it with the others.
			return false
		default:
			break
		}
		guard declaration.multiplicity != .proto else {
			throw notYetImplemented("A proto method added to a class by a text compiled while the program runs", at: position)
		}
		let wasAugmenting = isAugmenting
		isAugmenting = true
		defer { isAugmenting = wasAugmenting }
		let native: NativeID
		if declaration.multiplicity == .multi {
			guard declaration.keyword == .method else {
				throw notYetImplemented("A multi submethod", at: position)
			}
			native = try memberNative(.multi, at: position, runtime)
		} else {
			native = try memberNative(declaration.keyword == .submethod ? .submethod : .method, at: position, runtime)
		}
		let function = try compileMethod(declaration, &runtime)
		setLine(position)
		try emitClassCall(native, type, name: name, function: function, at: position)
		builder.emit(.loadNil, target)
		return true
	}

	// `my method name { … }` outside the body of a class or a role, in a
	// block or in a routine: nothing made the method when its scope was
	// entered, so it is made where it stands, into the register `&name`
	// reads. Its invocant is whatever it is called on.
	@inline(never)
	mutating func emitLexicalMethod(_ declaration: MethodDeclaration, into home: Register, at position: Int, _ runtime: inout Runtime) throws {
		guard declaration.multiplicity == .single else {
			throw notYetImplemented("A multi method declared with 'my' or 'our'", at: position)
		}
		let function = try compileMethod(declaration, &runtime)
		setLine(position)
		emitClosure(function, into: home)
	}

	// MARK: self and attributes

	mutating func emitSelf(at position: Int, into target: Register) throws {
		guard let location = locate(CodeGenerator.selfName) else {
			throw internalError("'self' is used where there is no invocant", at: position)
		}
		emitLoad(location, into: target)
	}

	// An attribute of `self`: as it is (the container, the array, the
	// hash), or its value.
	mutating func emitAttribute(_ variable: Variable, asValue: Bool, into target: Register, _ runtime: inout Runtime) throws {
		let position = variable.range.lowerBound
		let mark = nextRegister
		let window = try allocate(2, at: position)
		try emitSelf(at: position, into: window)
		try emitAttributeKey(variable, into: window.advanced(by: 1), runtime)
		setLine(position)
		let native = asValue ? runtime.classIntrinsics.attributeValue : runtime.classIntrinsics.attribute
		builder.emitCallNative(native, window, argumentCount: 2)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// `$!x := value`: the attribute stands for what the right side gives
	// from now on. The result is what was bound.
	mutating func emitAttributeBinding(_ variable: Variable, _ value: Expr, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let window = try allocate(3, at: position)
		try emitSelf(at: position, into: window)
		try emitAttributeKey(variable, into: window.advanced(by: 1), runtime)
		if variable.sigil == .scalar {
			try emitExpression(value, into: window.advanced(by: 2), &runtime)
		} else {
			// An array or a hash attribute is bound to the object itself.
			try emitValue(value, into: window.advanced(by: 2), &runtime)
			builder.emit(.decont, window.advanced(by: 2), window.advanced(by: 2))
		}
		setLine(position)
		builder.emitCallNative(runtime.classIntrinsics.bindAttribute, window, argumentCount: 3)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// MARK: Calls

	// `.^name(args)`: the method of the metaobject, called with the
	// invocant in front of the arguments.
	mutating func emitMetaMethodCall(_ call: MethodCall, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		if try emitSpecialMetaMethodCall(call, into: target, &runtime) {
			return
		}
		let arguments = try positionalArguments(call.arguments)
		let mark = nextRegister
		let window = try allocate(arguments.count + 2, at: position)
		try emitValue(call.invocant, into: window.advanced(by: 1), &runtime)
		builder.emit(.decont, window.advanced(by: 1), window.advanced(by: 1))
		if CodeGenerator.metaMethodsOfPun.contains(call.name) {
			// Asked about a role, these tell about the class that stands
			// in for it.
			try emitPunIfRole(window.advanced(by: 1), at: position, &runtime)
		}
		builder.emit(.move, window, window.advanced(by: 1))
		setLine(position)
		builder.emitCallNative(runtime.classIntrinsics.how, window, argumentCount: 1)
		for (index, argument) in arguments.enumerated() {
			try emitExpression(argument, into: window.advanced(by: index + 2), &runtime)
		}
		setLine(call.nameRange.lowerBound)
		let name = builder.constant(symbol: runtime.symbols.intern(call.name))
		builder.emitCallMethod(name, window, argumentCount: arguments.count + 2)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// `."$name"(args)`: the method is found when the call runs. A method
	// written in the language is called like any code, in a frame of its
	// own; a built-in one, and a name no method has, go to the native that
	// calls a method by name, which also words the failure.
	mutating func emitIndirectMethodCall(_ call: IndirectMethodCall, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let arguments = try positionalArguments(call.arguments)
		let mark = nextRegister
		// The name or the callee, the invocant, the arguments; and above
		// them the two registers of the lookup.
		let window = try allocate(arguments.count + 2, at: position)
		let lookup = try allocate(2, at: position)
		try emitValue(call.name, into: window, &runtime)
		try emitValue(call.invocant, into: window.advanced(by: 1), &runtime)
		builder.emit(.decont, window.advanced(by: 1), window.advanced(by: 1))
		builder.emit(.move, lookup, window.advanced(by: 1))
		builder.emit(.move, lookup.advanced(by: 1), window)
		setLine(position)
		builder.emitCallNative(runtime.classIntrinsics.methodCallable, lookup, argumentCount: 2)
		// The lookup is kept below the arguments while they are computed:
		// they may use every register above the window.
		let viaCall = builder.newLabel()
		let done = builder.newLabel()
		for (index, argument) in arguments.enumerated() {
			try emitExpression(argument, into: window.advanced(by: index + 2), &runtime)
		}
		setLine(position)
		builder.emitJumpIfPresent(lookup, to: viaCall)
		builder.emitCallNative(runtime.intrinsics.callMethodNamed, window, argumentCount: arguments.count + 2)
		builder.emitJump(to: done)
		builder.bind(viaCall)
		builder.emit(.move, window, lookup)
		builder.emitCall(window, argumentCount: arguments.count + 1)
		builder.bind(done)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// `@( … )`, `$( … )`, `%( … )`: what the parentheses give, taken as a
	// list, as one item, as a hash. The list and the hash are what the
	// methods `list` and `hash` of the value make of it.
	mutating func emitContextualizer(_ contextualizer: Contextualizer, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		switch contextualizer.sigil {
		case .scalar:
			// The library keeps a container as it is, so that the result
			// can be assigned to; without it the content becomes an item.
			guard let native = runtime.findRoutine(Runtime.itemContextualizerRoutineName) else {
				try emitExpression(contextualizer.content, into: target, &runtime)
				setLine(position)
				builder.emit(.item, target, target, immediate: 0)
				return
			}
			let mark = nextRegister
			let window = try allocate(at: position)
			try emitExpression(contextualizer.content, into: window, &runtime)
			setLine(position)
			builder.emitCallNative(native, window, argumentCount: 1)
			builder.emit(.move, target, window)
			release(to: mark)
		case .array, .hash:
			let mark = nextRegister
			let window = try allocate(at: position)
			try emitValue(contextualizer.content, into: window, &runtime)
			builder.emit(.decont, window, window)
			setLine(position)
			if contextualizer.sigil == .array, let keep = runtime.findRoutine(Runtime.keepSequenceRoutineName) {
				// `@( )` reads a sequence through the values it keeps, so
				// the same sequence can stand there again; `list` alone
				// would be its one reader. Any other value comes back as
				// it is.
				builder.emitCallNative(keep, window, argumentCount: 1)
			}
			let method = contextualizer.sigil == .array ? "list" : "hash"
			let name = builder.constant(symbol: runtime.symbols.intern(method))
			builder.emitCallMethod(name, window, argumentCount: 1)
			builder.emit(.move, target, window)
			release(to: mark)
		case .code:
			throw notYetImplemented("The contextualizer &( )", at: position)
		}
	}
}
