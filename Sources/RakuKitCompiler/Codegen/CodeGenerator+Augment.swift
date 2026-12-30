// The code generator: what a class can say beyond its parents, roles and
// members, and bodies that add to a class that exists.
//
// The traits of a class as a whole (`is rw`, `is hidden`, `hides`) are told
// to the runtime when the class is declared, before any code is generated:
// they are facts about the type, like its parents, and the accessors and
// the calls that are handed on read them there.
//
// `augment class Name { … }` is treated like the body of a class in every
// respect but one: the type exists, complete, and is not begun or composed
// again. Its attributes are declared with the classes of the unit; its
// methods are given to the type at the entry of the scope the statement
// stands in, through the natives that add to a complete type; its
// statements run where it stands.
//
// What is not compiled yet is refused here, by name, so that no trait a
// program writes goes unnoticed.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// MARK: What is not compiled yet

	// Refuses the forms of a class declaration the generator has no code
	// for. `declaresNothing`: the class is written as a term that declares
	// no name (`class { … }`, `anon class Foo { … }`).
	@inline(never)
	func refuseUnsupportedForms(of declaration: ClassDeclaration, declaresNothing: Bool) throws {
		let position = declaration.nameRange.lowerBound
		// The variables of the class with a method that gives them, which
		// `$!name` in the methods stands for.
		try noteClassVariables(declaration.classVariables, of: declaration.body, inRole: false, at: position)
		if let representation = declaration.representation {
			// `is repr('CStruct')`: how the objects are laid out in memory
			// shows in nothing a program can ask here, as long as the
			// attributes keep the widths of their native types, which they
			// do in every class. Any other layout stands for behaviour of
			// its own and is refused.
			var written = representation
			if case .parentheses(let statements) = written.kind, statements.count == 1, case .expression(let only) = statements[0].kind {
				written = only
			}
			let name = environment.writtenText(of: written)
			guard name == "CStruct" || name == "P6opaque" else {
				throw notYetImplemented("The trait 'is repr' with a representation other than 'CStruct' and 'P6opaque'", at: representation.range.lowerBound)
			}
		}
		if declaresNothing && CompletedType.classDeclaration(declaration).isStub {
			// Nothing can define a class that has no name to be defined
			// under.
			throw SyntaxError(
				.custom(
					typeName: "X::Package::Stubbed",
					fields: [SyntaxError.Field("packages", .string(declaration.name.text))],
					message: "The following packages were stubbed but not defined:\n    \(declaration.name.text)"
				),
				at: position,
				in: source
			)
		}
	}

	// `class C:ver<1.2>:auth<me>:api<3>`: what the name of a type says
	// about its version, told to the runtime when the type is declared.
	// The values are read off the program: a word in angle brackets, a
	// text, a number, a constant declared with a text. One that has to be
	// computed stands here as the text the parser got for it; one that gave
	// no text is refused. The version is an object of the library, made
	// here.
	@inline(never)
	mutating func declareTypeVersion(_ adverbs: [PairLiteral], of type: TypeID, _ runtime: inout Runtime) throws {
		guard !adverbs.isEmpty else {
			return
		}
		var version = Value.absent
		var authority = ""
		var api = ""
		for adverb in adverbs {
			let position = adverb.keyRange.lowerBound
			var text: String?
			var written = adverb.value
			if case .parentheses(let statements) = written.kind, statements.count == 1, case .expression(let only) = statements[0].kind {
				written = only
			}
			switch written.kind {
			case .wordList(let list) where list.words.count == 1:
				text = list.words[0]
			case .integer(let literal) where literal.radix == 10:
				// `:api(2)`: the number as a text.
				text = literal.digits
			case .decimal(let literal):
				text = literal.integerDigits + "." + literal.fractionDigits
			default:
				// A text written out, and one the reader of the program
				// has computed and put in its place.
				text = environment.writtenText(of: adverb.value)
			}
			guard let text else {
				throw notYetImplemented("The adverb ':\(adverb.key)' on the name of a type with a value that is computed", at: position)
			}
			switch adverb.key {
			case "auth":
				authority = text
			case "api":
				api = text
			case "ver":
				guard let versionType = runtime.findType(named: "Version") else {
					throw notYetImplemented("The adverb ':ver' on the name of a type", at: position)
				}
				// Held by the scope of roots of the whole generation.
				let written = runtime.heap.makeStr(text)
				runtime.heap.protect(written)
				do {
					version = try runtime.callMethod(runtime.symbols.intern("new"), on: .object(runtime.types.typeObject(of: versionType)), [written])
				} catch {
					throw notYetImplemented("The version '\(text)' on the name of a type", at: position)
				}
			default:
				throw notYetImplemented("The adverb ':\(adverb.key)' on the name of a type", at: position)
			}
		}
		runtime.setTypeVersion(type, ver: version, auth: authority, api: api)
	}

	// Refuses the forms of a role declaration the generator has no code
	// for.
	@inline(never)
	func refuseUnsupportedForms(of declaration: RoleDeclaration) throws {
		if let declarator = declaration.declarator {
			throw notYetImplemented("A role declared with '\(declarator.word)' as a module defines it", at: declaration.nameRange.lowerBound)
		}
		if let trait = declaration.customTraits.first, environment.isAnnouncedType(at: declaration.nameRange.lowerBound) {
			// The traits are called where the declaration stands
			// (`emitRoleTraits`), and a role that is only announced gets
			// its body elsewhere.
			throw notYetImplemented("The trait '\(trait.name.text)' on a role that is only announced", at: trait.range.lowerBound)
		}
		try noteClassVariables(declaration.classVariables, of: declaration.body, inRole: true, at: declaration.nameRange.lowerBound)
		for parent in declaration.parents where parent.arguments != nil {
			throw notYetImplemented("A role declared with the parent '\(parent.text)'", at: parent.range.lowerBound)
		}
	}

	// Refuses the forms of a package declaration the generator has no
	// code for. A trait of the program is called with the package as an
	// object, and a package or a module is none yet.
	@inline(never)
	func refuseUnsupportedForms(of declaration: PackageDeclaration) throws {
		if let trait = declaration.customTraits.first {
			throw notYetImplemented("Traits on packages ('is \(trait.name.text)')", at: trait.range.lowerBound)
		}
		if declaration.export != nil, exportingModule != nil {
			// What a module exports is collected from its outermost
			// scope and from the blocks of the packages that stand there,
			// one in the other. A package declared anywhere else (in a
			// block, a routine, a class) would be left out without a
			// word.
			var scope = environment.parent(of: declaration.body.scope)
			while let current = scope, current != environment.unitScope {
				guard case .package? = environment.kind(of: current) else {
					throw notYetImplemented(
						"'is export' on a package declared in a block, a routine or a class of a module",
						at: declaration.nameRange.lowerBound)
				}
				scope = environment.parent(of: current)
			}
		}
	}

	// The traits of the program on a role, called where the declaration
	// stands, the first time the code gets there and never again: the
	// role is one type however often its scope is entered. They get the
	// type that stands for the body of the declaration that carries them,
	// not the role under its name, which is all of its declarations; a
	// declaration without a body has only the name to give.
	@inline(never)
	mutating func emitRoleTraits(_ declaration: RoleDeclaration, _ type: TypeID, _ runtime: inout Runtime) throws {
		guard !declaration.customTraits.isEmpty else {
			return
		}
		let position = declaration.nameRange.lowerBound
		setLine(position)
		let done = try emitOnceGuard(at: position, &runtime)
		let mark = nextRegister
		let object = try allocate(2, at: position)
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, object, pooled)
		if let body = roleBodyCode[position], let variant = runtime.findRoutine(Runtime.roleVariantRoutineName) {
			builder.emit(.loadConst, object.advanced(by: 1), builder.constant(rooted: .object(body)))
			builder.emitCallNative(variant, object, argumentCount: 2)
		}
		try emitProgramTraits(declaration.customTraits, on: object, declaring: "role", expecting: "", &runtime)
		release(to: mark)
		builder.bind(done)
	}

	// Tells the runtime the parents of the roles declared with some, as
	// far as the types they name are known by now; the classes that do
	// such a role are declared with those parents. With `isFinal` every
	// class of the unit has been declared, and a parent still unknown is
	// an error.
	@inline(never)
	mutating func settleRoleParents(isFinal: Bool, _ runtime: inout Runtime) throws {
		guard !pendingRoleParents.isEmpty else {
			return
		}
		var left: [(role: TypeID, declaration: RoleDeclaration, outer: ScopeID)] = []
		for pending in pendingRoleParents {
			var parents: [TypeID] = []
			var unknown: TypeConstraint?
			let captures = CodeGenerator.typeParameters(of: pending.declaration)
			for parent in pending.declaration.parents {
				if captures.contains(parent.name.text) {
					// `role R[::T] is T`: known where the body of the role
					// runs, which hands it to the class there
					// (`emitParameterParents`).
					continue
				}
				guard let type = typeID(named: parent.name.text, from: pending.outer, runtime) else {
					unknown = parent
					break
				}
				if type == pending.role {
					throw SyntaxError(
						.custom(
							typeName: "X::Inheritance::SelfInherit",
							fields: [SyntaxError.Field("name", .string(parent.name.text))],
							message: "'\(parent.name.text)' cannot inherit from itself."),
						at: parent.range.lowerBound,
						in: source
					)
				}
				guard !runtime.types.isRole(type), !runtime.types.isSubset(type) else {
					throw notYetImplemented("A role declared with the parent '\(parent.text)', which is no class", at: parent.range.lowerBound)
				}
				parents.append(type)
			}
			if let unknown {
				guard !isFinal else {
					throw SyntaxError(
						.custom(
							typeName: "X::Inheritance::UnknownParent",
							fields: [
								SyntaxError.Field("child", .string(pending.declaration.name.text)),
								SyntaxError.Field("parent", .string(unknown.name.text)),
							],
							message: "'\(pending.declaration.name.text)' cannot inherit from '\(unknown.name.text)' because it is unknown."
						),
						at: unknown.range.lowerBound,
						in: source
					)
				}
				left.append(pending)
				continue
			}
			// Several declarations under one name each have their own
			// parents; the runtime tells them apart by how many
			// arguments each takes.
			let taken = CodeGenerator.argumentCounts(of: pending.declaration)
			runtime.addRoleParents(parents, of: pending.role, minimum: taken.minimum, maximum: taken.maximum)
		}
		pendingRoleParents = left
	}

	// How many arguments a declaration of a role takes in brackets: the
	// fewest, and the most; no most for one that takes the rest.
	static func argumentCounts(of declaration: RoleDeclaration) -> (minimum: Int, maximum: Int?) {
		var minimum = 0
		var maximum: Int? = 0
		for parameter in declaration.signature?.parameters ?? [] {
			switch parameter.kind {
			case .positional:
				if !parameter.isOptional && parameter.defaultValue == nil {
					minimum += 1
				}
				maximum = maximum.map { $0 + 1 }
			case .slurpy, .capture:
				maximum = nil
			case .named:
				break
			}
		}
		return (minimum, maximum)
	}

	// How many arguments a role is written with where it is named after
	// `does`: those given by position.
	static func argumentCount(of written: TypeConstraint) -> Int {
		var count = 0
		for argument in written.arguments?.list.arguments ?? [] {
			if case .positional = argument {
				count += 1
			}
		}
		return count
	}

	// Refuses the forms of an attribute declaration the generator has no
	// code for.
	@inline(never)
	func refuseUnsupportedForms(of attribute: RakuKitSyntax.AttributeDeclaration) throws {
		if let constraint = attribute.type, constraint.native != nil, let definedness = constraint.definedness, definedness != .any {
			// A native value is always defined, and its container has no
			// descriptor to say more.
			throw notYetImplemented("An attribute of the type '\(constraint.text)'", at: constraint.range.lowerBound)
		}
		let position = attribute.variable.range.lowerBound
		if let variable = attribute.traitDefault?.hoistedVariables.first {
			// `is default(my $x = 5)`: the value is computed once, where
			// the class is built, in a scope of its own; the variable of
			// the body the parser declared for it would stay empty.
			throw notYetImplemented("The variable '\(variable)' declared in the default of an attribute given by 'is default'", at: position)
		}
		if let keyType = attribute.traits.keyType, attribute.variable.sigil != .hash || attribute.traits.containerType != nil {
			throw notYetImplemented("An attribute with keys of the type '\(keyType.text)' that is no plain hash", at: keyType.range.lowerBound)
		}
		if attribute.variable.sigil == .code, let constraint = attribute.type {
			// `has Int &.f`: code that returns the type.
			throw notYetImplemented("An attribute with the sigil '&' declared with the type '\(constraint.text)'", at: constraint.range.lowerBound)
		}
	}

	// Method calls with a mark, calls of private methods and `trusts`:
	// each kind has a function of its own, so that the frame of
	// `emitExpression` does not grow with what they will need.
	@inline(never)
	mutating func emitMethodFormExpression(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		switch expression.kind {
		case .dispatchCall(let call):
			try emitDispatchCall(call, at: position, into: target, &runtime)
		case .privateMethodCall(let call):
			try emitPrivateMethodCall(call, at: position, into: target, &runtime)
		case .trustDeclaration(let declaration):
			try emitTrustDeclaration(declaration, at: position, into: target, &runtime)
		default:
			throw misplacedExpression(at: position)
		}
	}

	// Refuses the forms of a method declaration the generator has no code
	// for.
	@inline(never)
	func refuseUnsupportedForms(of method: MethodDeclaration) throws {
		if method.isMeta {
			// `method ^name`: a method of what describes the type. The
			// members of a class give it to the metaobject
			// (`emitMetaMethod`); anywhere else it has no class to
			// describe, and compiled like any method it would answer to
			// `.name` instead.
			throw notYetImplemented(
				"A method of the metaobject ('method ^\(method.name ?? "")')", at: method.nameRange?.lowerBound ?? method.body.range.lowerBound)
		}
		if method.name == nil, let handled = method.handles.first {
			throw notYetImplemented("The trait 'handles' on a method without a name", at: handled.range.lowerBound)
		}
		_ = try delegatedNames(of: method)
	}

	// `method ^name` among the members of a class, or of a body that adds
	// to one: the code becomes a method of the metaobject of the class,
	// called as `.^name` with the metaobject as its invocant and the type
	// in front of the arguments. `type` is nil in the body of a role.
	@inline(never)
	mutating func emitMetaMethod(
		_ method: MethodDeclaration,
		named name: String,
		_ type: TypeID?,
		at position: Int,
		_ runtime: inout Runtime
	) throws {
		guard type != nil else {
			throw notYetImplemented("A method of the metaobject ('method ^\(name)') in a role", at: position)
		}
		guard method.multiplicity == .single, method.keyword != .submethod, method.handles.isEmpty else {
			throw notYetImplemented("A method of the metaobject ('method ^\(name)') that is a multi or a submethod", at: position)
		}
		guard let native = runtime.findRoutine(Runtime.addMetaMethodRoutineName) else {
			throw internalError("The runtime cannot give a metaobject a method", at: position)
		}
		if name == "parameterize", let type {
			environment.selfParameterizing.insert(type.raw)
		}
		// Compiled as the method it is: only where it goes differs.
		var plain = method
		plain.isMeta = false
		// Its invocant is the metaobject, and the type it is asked about
		// is the first argument: an invocant the method does not write
		// says nothing of a type, least of all the class around it.
		invocantTakesAnything = true
		let function: CompiledFunction
		do {
			function = try compileMethod(plain, handlesTraits: true, &runtime)
		} catch {
			invocantTakesAnything = false
			throw error
		}
		invocantTakesAnything = false
		setLine(position)
		// The metaobject is made when the declaration runs, in the scope
		// of the body.
		spoilEarlyBuild()
		if CodeGenerator.hasLateTraits(custom: method.customTraits, builtin: method.builtinTraits, signature: method.signature) {
			try emitMethodWithTraits(plain, function, native, type, name: name, at: position, &runtime)
			return
		}
		try emitClassCall(native, type, name: name, function: function, at: position)
	}

	// MARK: The traits of a class as a whole

	// An attribute as its accessor is compiled: `is readonly` wins over
	// everything, and a type declared `is rw` makes every attribute with
	// an accessor one declared `is rw`.
	static func settledAccess(of attribute: RakuKitSyntax.AttributeDeclaration, typeIsRW: Bool) -> RakuKitSyntax.AttributeDeclaration {
		guard attribute.isReadonly || (typeIsRW && attribute.hasAccessor && !attribute.isRW) else {
			return attribute
		}
		var settled = attribute
		settled.isRW = !attribute.isReadonly
		return settled
	}

	// Tells the runtime what a class says about itself as a whole, right
	// after the class is declared.
	@inline(never)
	mutating func declareClassTraits(_ declaration: ClassDeclaration, _ type: TypeID, from outer: ScopeID, _ runtime: inout Runtime) throws {
		if declaration.isRW {
			runtime.setClassRW(type)
		}
		if declaration.isHidden {
			runtime.setClassHidden(type)
		}
		for hidden in declaration.hiddenParents {
			guard let parent = typeID(named: hidden.name.text, from: outer, runtime) else {
				throw notYetImplemented("The type '\(hidden.name.text)'", at: hidden.range.lowerBound)
			}
			runtime.hide(parent, in: type)
		}
	}

	// Tells whether the methods of a class take only the named arguments
	// they declare.
	func isHiddenClass(_ type: TypeID?, _ runtime: borrowing Runtime) -> Bool {
		guard let type else {
			return false
		}
		return runtime.isClassHidden(type)
	}

	// `is required` on an attribute: the class is told when its members
	// are given to it. The argument of the trait is computed there, in the
	// scope of the body: a text is the reason, any other value says by its
	// truth whether the attribute is required. `key` holds the key of the
	// attribute.
	@inline(never)
	mutating func emitAttributeRequirement(_ attribute: RakuKitSyntax.AttributeDeclaration, key: Register, _ runtime: inout Runtime) throws {
		guard let requirement = attribute.requirement else {
			return
		}
		let position = requirement.range.lowerBound
		guard let native = runtime.findRoutine(Runtime.requireAttributeRoutineName) else {
			throw notYetImplemented("The trait 'is required' on an attribute", at: position)
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		builder.emit(.move, window, key)
		var count = 1
		if let reason = requirement.reason {
			try emitValue(reason, into: window.advanced(by: 1), &runtime)
			count = 2
		}
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: count)
		release(to: mark)
	}

	// MARK: Members of a type that is complete

	enum MemberKind {
		case method
		case submethod
		case multi
		// `method !name`: a name of its own kind, see
		// `Runtime.addPrivateMethodRoutineName`.
		case privateMethod
	}

	// The native that gives a type a member: one of those that build a
	// class, or, in a body written with `augment`, of those that add to a
	// type whose declaration is complete.
	func memberNative(_ kind: MemberKind, at position: Int, _ runtime: borrowing Runtime) throws -> NativeID {
		if kind == .privateMethod {
			let name = isAugmenting ? Runtime.augmentPrivateMethodRoutineName : Runtime.addPrivateMethodRoutineName
			guard let native = runtime.findRoutine(name) else {
				throw internalError("The runtime cannot give a type a private method", at: position)
			}
			return native
		}
		guard isAugmenting else {
			switch kind {
			case .method:
				return runtime.classIntrinsics.addMethod
			case .submethod:
				return runtime.classIntrinsics.addSubmethod
			case .multi:
				return runtime.classIntrinsics.addMultiMethod
			case .privateMethod:
				throw internalError("The runtime cannot give a type a private method", at: position)
			}
		}
		let name: String
		switch kind {
		case .method:
			name = Runtime.augmentMethodRoutineName
		case .submethod:
			name = Runtime.augmentSubmethodRoutineName
		case .multi:
			name = Runtime.augmentMultiMethodRoutineName
		case .privateMethod:
			name = Runtime.augmentPrivateMethodRoutineName
		}
		guard let native = runtime.findRoutine(name) else {
			throw internalError("The runtime cannot add to a type that is complete", at: position)
		}
		return native
	}

	// MARK: augment

	// Finds the type every body written with `augment` adds to, and
	// declares the attributes it adds. Done once every class of the unit
	// is declared: the type may be one of them.
	@inline(never)
	mutating func declareAugmentations(_ augmentations: [TypeAugmentation], _ runtime: inout Runtime) throws {
		for augmentation in augmentations {
			let position = augmentation.nameRange.lowerBound
			guard let outer = environment.parent(of: augmentation.body.scope) else {
				throw internalError("The body that adds to '\(augmentation.name.text)' stands in no scope", at: position)
			}
			if augmentation.isImplicit {
				// An attribute declared by a text compiled in the body of
				// a class. While the class is being built the attribute is
				// one of it; once the body has run to its end the class is
				// what it is, and the declaration adds nothing.
				guard let around = environment.contextClass, !runtime.isClassComplete(around) else {
					skippedAugmentations.insert(position)
					continue
				}
				augmentedTypes[position] = around
			}
			guard let type = augmentedTypes[position] ?? typeID(namedOrAliased: augmentation.name.text, from: outer, runtime) else {
				throw SyntaxError(
					.custom(
						typeName: "X::Augment::NoSuchType",
						fields: [
							SyntaxError.Field("package-kind", .string(augmentation.isGrammar ? "grammar" : "class")),
							SyntaxError.Field("package", .string(augmentation.name.text)),
						],
						message: "You tried to augment \(augmentation.isGrammar ? "grammar" : "class") \(augmentation.name.text), but it does not exist"
					),
					at: position,
					in: source
				)
			}
			guard !runtime.types.isRole(type), !runtime.types.isSubset(type) else {
				throw SyntaxError(
					.custom(
						typeName: "X::Syntax::Augment::Illegal",
						fields: [SyntaxError.Field("package", .string(augmentation.name.text))],
						message: "Cannot augment \(augmentation.name.text) because it is closed"
					),
					at: position,
					in: source
				)
			}
			augmentedTypes[position] = type
			for method in TreeSurvey.methods(in: augmentation.body.statements) where method.multiplicity == .single && !method.isPrivate {
				// A method every enumeration declares cannot be declared
				// again by a body that adds to one.
				if let name = method.name, runtime.isEnumerationMethod(name, of: type) {
					throw SyntaxError(
						.custom(
							typeName: "X::Method::Duplicate",
							fields: [
								SyntaxError.Field("method-type", .string("method")),
								SyntaxError.Field("method", .string(name)),
								SyntaxError.Field("typename", .string(augmentation.name.text)),
							],
							message: "Package '\(augmentation.name.text)' already has a method '\(name)' (did you mean to declare a multi method?)"
						),
						at: method.nameRange?.lowerBound ?? position,
						in: source
					)
				}
			}
			try notePrivateParts(of: augmentation.body, roles: augmentation.roles, named: augmentation.name, type, from: outer, &runtime)
			let attributes = TreeSurvey.attributes(in: augmentation.body.statements, declaring: augmentation.attributeCount)
			guard !attributes.isEmpty else {
				continue
			}
			guard runtime.types.isClass(type) else {
				// The values of a built-in type are no rows of slots.
				throw notYetImplemented(
					"An attribute added to the built-in type '\(augmentation.name.text)'",
					at: attributes[0].variable.range.lowerBound)
			}
			let typeIsRW = runtime.isClassRW(type)
			let fullName = runtime.types.name(of: type)
			for written in attributes {
				let attribute = CodeGenerator.settledAccess(of: written, typeIsRW: typeIsRW)
				let sigil = coreSigil(attribute.variable.sigil)
				if runtime.types.attributeIndex(named: attribute.variable.name, sigil: sigil, in: type) != nil, augmentedAttributes.contains(attribute.variable.range.lowerBound) {
					// Declared when this very text was compiled before.
					continue
				}
				try declareAttribute(attribute, of: type, named: fullName, scope: augmentation.body.scope, addedLate: true, &runtime)
				augmentedAttributes.insert(attribute.variable.range.lowerBound)
			}
		}
	}

	// Gives the type what a body written with `augment` adds to it, at the
	// entry of the scope the statement stands in, and makes the variables
	// and routines of the body. The methods exist from then on, in front
	// of the statement as well.
	@inline(never)
	mutating func preEnterAugmentation(_ augmentation: TypeAugmentation, _ runtime: inout Runtime) throws {
		let block = augmentation.body
		guard !preEntered.contains(block.scope) else {
			return
		}
		let position = augmentation.nameRange.lowerBound
		if skippedAugmentations.contains(position) {
			preEntered.insert(block.scope)
			return
		}
		guard let type = augmentedTypes[position] else {
			throw notYetImplemented("A body that adds to a class in code that runs while the program is read", at: position)
		}
		let outerClass = currentClass
		let wasAugmenting = isAugmenting
		currentClass = type
		isAugmenting = true
		let outerRecording = recordingEarly
		recordingEarly = nil
		defer {
			currentClass = outerClass
			isAugmenting = wasAugmenting
			recordingEarly = outerRecording
		}
		setLine(position)
		try enterScope(block.scope, block.statements, at: block.range.lowerBound, &runtime)
		try emitPackageRoutines(of: block.scope, block.statements, at: position, &runtime)
		// The roles in front of the members, as in a class.
		for role in augmentation.roles {
			try emitComposition(of: composedRole(role, from: lexicalScope, runtime), into: type, isDirect: true, &runtime)
		}
		recordingEarly = openEarlyBuild(of: augmentation, type)
		try emitClassMembers(block, attributeCount: augmentation.attributeCount, type, typeIsRW: runtime.isClassRW(type), &runtime)
		recordingEarly = nil
		scopeChain.removeLast()
		preEntered.insert(block.scope)
	}

	// `augment class Name { … }` where it stands: the statements of the
	// body run, and the value is the type object.
	@inline(never)
	mutating func emitTypeAugmentation(_ augmentation: TypeAugmentation, into target: Register, _ runtime: inout Runtime) throws {
		let position = augmentation.nameRange.lowerBound
		// The type is given what the body adds at the entry of the scope
		// the statement stands in (`preEnterPackages`), so that the
		// methods exist in front of the statement too; the call below
		// then returns at once. It does the work only for a statement
		// the entry of its scope did not list among the package blocks,
		// and the type then has its additions from here on.
		if skippedAugmentations.contains(position) {
			// Nothing is added and nothing runs.
			builder.emit(.loadNil, target)
			return
		}
		try preEnterAugmentation(augmentation, &runtime)
		guard let type = augmentedTypes[position] else {
			throw internalError("The body that adds to '\(augmentation.name.text)' has no type", at: position)
		}
		let outerClass = currentClass
		currentClass = type
		defer { currentClass = outerClass }
		if !CodeGenerator.isQuietStubBody(augmentation.body) {
			let mark = nextRegister
			let scratch = try allocate(at: position)
			try emitBlock(augmentation.body, into: scratch, &runtime)
			release(to: mark)
		}
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, target, pooled)
	}

	// Tells whether a body is `...` alone. In a body that adds to a type
	// the term announces nothing: it gives a failure nobody looks at, so
	// no code is needed for it.
	static func isQuietStubBody(_ body: Block) -> Bool {
		guard body.statements.count == 1, case .expression(let expression) = body.statements[0].kind else {
			return false
		}
		if case .stub(let kind) = expression.kind {
			return kind == .fail
		}
		return false
	}

	// MARK: Terms that only stand where a declaration stood

	// `also is Parent` and `has ($a, $.b)` where they stand: the trait is
	// in the node of its type and the attributes were declared with their
	// class, so nothing runs and there is no value.
	@inline(never)
	mutating func emitDeclarationPlace(into target: Register) {
		builder.emit(.loadNil, target)
	}
}
