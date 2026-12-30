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
		// What each role of the unit gives and asks for, for the units
		// compiled later: a class written there that does the role is
		// checked against this. A role with several bodies is described
		// by none of them.
		for declaration in roles {
			guard let type = roleTypes[declaration.nameRange.lowerBound], let declarations = roleDeclarations[type.raw] else {
				continue
			}
			if declarations.count == 1, !runtime.roleHasBodies(type) {
				runtime.setRoleFacts(surveyedFacts(of: type, declarations[0], runtime), of: type)
			} else {
				runtime.setRoleFacts(nil, of: type)
			}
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
			var knowsScope = declaration.constraint != nil
			if let constraint = declaration.constraint, let parent = environment.parent(of: constraint.scope) {
				outer = parent
			} else if let declaring = environment.scope(ofTypeDeclaredAt: position) {
				// Without a condition the node carries no scope: the
				// environment knows where the name was declared, which
				// says the package the subset belongs to.
				outer = declaring
				knowsScope = true
			}
			var base = TypeID.any
			if let written = declaration.baseType {
				guard written.native == nil else {
					throw notYetImplemented("A subset of the type '\(written.text)'", at: written.range.lowerBound)
				}
				if written.arguments != nil {
					guard written.definedness == nil, written.coercionSource == nil else {
						throw notYetImplemented("A subset of the type '\(written.text)'", at: written.range.lowerBound)
					}
					if let group = roleGroup(written, from: outer, runtime) {
						// A role with arguments is made when the code runs:
						// until the declaration is reached the subset stands
						// for the role whatever its arguments, and there it
						// is given the rest as a condition
						// (`emitRoleArgumentsRefinement`). A subset has one
						// condition, so it cannot be written with another.
						guard declaration.constraint == nil else {
							throw notYetImplemented("A subset of the type '\(written.text)' with a condition", at: written.range.lowerBound)
						}
						base = group
					} else {
						// `Array[Int]`, `Positional[Str]`: a type the runtime
						// makes here and now.
						base = try writtenContainerType(written, &runtime)
					}
				} else {
					// A base written with `:D`, `:U` or a source is a type
					// of its own, which narrows or coerces.
					base = try ensureWrittenType(written, from: outer, &runtime)
				}
				if declaration.constraint == nil, !declaration.isAnonymous {
					// `subset S of Int;` takes what `Int` takes, and so does
					// a subset of it that adds nothing either.
					if CodeGenerator.isPlainNumericType(written) {
						unrefinedSubsets[declaration.name.text] = written.name.text
					} else if written.coercionSource == nil, written.definedness == nil, let kind = unrefinedSubsets[written.name.text] {
						unrefinedSubsets[declaration.name.text] = kind
					}
				}
			}
			if declaration.isAnonymous {
				// A subset without a name is a value only: no name finds
				// it, and it calls itself as every type without one.
				let anonymous = runtime.declareSubset(name: "<anon>", base: base, isFoundByName: false)
				runtime.refuseInstances(of: anonymous)
				subsetTypes[position] = anonymous
				continue
			}
			let type = runtime.declareSubset(name: environment.packagePrefix(of: outer) + declaration.name.text, base: base)
			// No value has the subset as its type, and none can be made.
			runtime.refuseInstances(of: type)
			// The runtime knows a subset of a package under the name with
			// the package in front; the scope that declares it, and one
			// that imports it from there, know it by the short name.
			if knowsScope {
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

	// Whether a type written after `does` names an enumeration: one the
	// runtime has, or one of the unit, which the runtime is told about
	// after the classes. `Bool` is none: its values are no objects of a
	// class.
	func namesEnumeration(_ constraint: TypeConstraint, from scope: ScopeID, _ runtime: borrowing Runtime) -> Bool {
		guard constraint.arguments == nil else {
			return false
		}
		if let type = typeID(named: constraint.name.text, from: scope, runtime) {
			return type != .bool && CodeGenerator.isEnumeration(type, runtime)
		}
		return unitEnumNames.contains(constraint.name.text)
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
			// A role of an earlier unit: what the compiler of that unit
			// recorded about it.
			guard roleDeclarations[role.raw] == nil, let facts = runtime.roleFacts(of: role) else {
				return [:]
			}
			var recorded: [String: TypeID] = [:]
			for (index, name) in facts.given.enumerated() where index < facts.givenOrigins.count {
				recorded[name] = facts.givenOrigins[index]
			}
			return recorded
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
		for attribute in TreeSurvey.attributes(in: declaration.body.statements, declaring: declaration.attributeCount) {
			if attribute.hasAccessor {
				given[attribute.variable.name] = role
			}
			// The methods the attribute hands on are methods of the role
			// as well; a term that gives no names is judged elsewhere.
			for name in (try? delegatedNames(of: attribute, from: declaration.body.scope)) ?? [] {
				given[name] = role
			}
		}
		// A variable declared with a dot after its sigil (`my $.x`) gives
		// the role a method of its name, which ties with a method of
		// that name from another role like any written out.
		for variable in declaration.classVariables {
			given[String(variable.dropFirst())] = role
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

	// The names a role gives only as the accessor of an attribute it
	// declares itself: no method of the role is written under them.
	// Empty for a role of an earlier unit, whose record does not tell
	// the two apart.
	func accessorsGiven(by role: TypeID) -> Set<String> {
		guard let declarations = roleDeclarations[role.raw], declarations.count == 1 else {
			return []
		}
		let declaration = declarations[0]
		var names: Set<String> = []
		for attribute in TreeSurvey.attributes(in: declaration.body.statements, declaring: declaration.attributeCount)
		where attribute.hasAccessor {
			names.insert(attribute.variable.name)
		}
		for method in TreeSurvey.methods(in: declaration.body.statements) where method.scope == nil && !CodeGenerator.isStub(method) {
			if let name = method.name, !method.isPrivate {
				names.remove(name)
			}
		}
		return names
	}

	// The methods a role asks its class for, the roles it does included.
	func methodsRequired(by role: TypeID, _ runtime: borrowing Runtime, depth: Int = 0) -> Set<String> {
		guard let declarations = roleDeclarations[role.raw], declarations.count == 1, depth < 32 else {
			guard roleDeclarations[role.raw] == nil, let facts = runtime.roleFacts(of: role) else {
				return []
			}
			return Set(facts.required)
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

	// A name without the blanks: two ways of writing one role with
	// arguments compare equal.
	static func spaceless(_ text: String) -> String {
		text.filter { !$0.isWhitespace }
	}

	// The text of a signature, without its parentheses, as two `multi`
	// methods are compared by it: candidates tie, and one stands in for
	// another that is only asked for, when they take the same things,
	// whatever they call them. The names of the parameters passed by
	// position are left out, and a parameter without a type is one of
	// `Any`. Everything else stays as written: a parameter passed by name
	// keeps its name, and a condition or a default value its text.
	static func equivalenceForm(_ inner: String) -> String {
		var parameters: [String] = []
		var current = ""
		var depth = 0
		var quote: Character? = nil
		let characters = Array(inner)
		var index = 0
		while index < characters.count {
			let character = characters[index]
			if let open = quote {
				current.append(character)
				if character == open {
					quote = nil
				}
				index += 1
				continue
			}
			switch character {
			case "\"", "'":
				quote = character
			case "(", "[", "{":
				depth += 1
			case ")", "]", "}":
				depth -= 1
			default:
				break
			}
			if depth == 0, character == ",", index + 1 < characters.count, characters[index + 1] == " " {
				parameters.append(current)
				current = ""
				index += 2
				continue
			}
			if depth == 0, character == ";", index + 2 < characters.count, characters[index + 1] == ";", characters[index + 2] == " " {
				// What stands behind `;;` chooses no candidate, and is
				// part of the signature all the same.
				parameters.append(current + ";;")
				current = ""
				index += 3
				continue
			}
			current.append(character)
			index += 1
		}
		if !current.isEmpty {
			parameters.append(current)
		}
		return parameters.map { equivalentParameter($0) }.joined(separator: ", ")
	}

	// One parameter of `equivalenceForm`.
	private static func equivalentParameter(_ written: String) -> String {
		let characters = Array(written)
		var depth = 0
		var index = 0
		var sigilAt = -1
		while index < characters.count && sigilAt < 0 {
			let character = characters[index]
			switch character {
			case "(", "[", "{":
				depth += 1
			case ")", "]", "}":
				depth -= 1
			case "$", "@", "%", "&":
				if depth == 0 {
					sigilAt = index
				}
			default:
				break
			}
			index += 1
		}
		guard sigilAt >= 0 else {
			// A type or a value alone.
			return written.hasPrefix(":") || written.isEmpty ? written : written + " $"
		}
		if sigilAt > 0, characters[sigilAt - 1] == ":" {
			// Passed by name.
			return written
		}
		var end = sigilAt + 1
		while end < characters.count {
			let character = characters[end]
			guard character.isLetter || character.isNumber || character == "_" || character == "-" || character == "'" else {
				break
			}
			end += 1
		}
		let text = String(characters[..<(sigilAt + 1)]) + String(characters[end...])
		return text.hasPrefix("$") ? "Any " + text : text
	}

	// The names of the types a declaration of a role takes as parameters
	// (`::T`).
	static func typeParameters(of declaration: RoleDeclaration) -> [String] {
		var captures: [String] = []
		for parameter in declaration.signature?.parameters ?? [] {
			if let capture = parameter.typeCapture {
				captures.append(capture.name.text)
			}
		}
		return captures
	}

	// Whether the text of a signature names one of the types a role takes
	// as parameters.
	static func mentionsParameter(_ signature: String, among captures: [String]) -> Bool {
		guard !captures.isEmpty else {
			return false
		}
		// Whole words only: `T` is no part of `Type`.
		var word = ""
		for character in signature {
			if character.isLetter || character.isNumber || character == "_" || character == "-" {
				word.append(character)
				continue
			}
			if captures.contains(word) {
				return true
			}
			word = ""
		}
		return captures.contains(word)
	}

	// The signature, without its parentheses, of the `multi` method a role
	// only asks for under a name; nil for a method asked for alone.
	func stubbedMulti(named name: String, in role: TypeID, _ runtime: borrowing Runtime) -> String? {
		for written in roleMultis(of: role, runtime).stubbed where written.hasPrefix(name + " ") {
			return String(written.dropFirst(name.count + 1))
		}
		return nil
	}

	// The `multi` methods of a role, each as its name, a blank and its
	// signature without the parentheses: those with a body and those the
	// role only asks for. `BUILD` and `TWEAK` are left out: the
	// construction of an object calls the one of every role.
	func roleMultis(of role: TypeID, _ runtime: borrowing Runtime) -> (given: [String], stubbed: [String]) {
		guard let declarations = roleDeclarations[role.raw] else {
			let facts = runtime.roleFacts(of: role)
			return (facts?.multis ?? [], facts?.stubbedMultis ?? [])
		}
		guard declarations.count == 1 else {
			return ([], [])
		}
		var given: [String] = []
		var stubbed: [String] = []
		for method in TreeSurvey.methods(in: declarations[0].body.statements)
		where method.scope == nil && method.multiplicity == .multi && !method.isPrivate {
			guard let name = method.name else {
				continue
			}
			if method.keyword == .submethod && (name == "BUILD" || name == "TWEAK") {
				continue
			}
			let inner = signatureGist(method.signature)
			let written = name + " " + String(inner.dropFirst().dropLast())
			if CodeGenerator.isStub(method) {
				stubbed.append(written)
			} else {
				given.append(written)
			}
		}
		return (given, stubbed)
	}

	// What the text of a role of this unit shows, for the compilers of
	// later units (`Runtime.setRoleFacts`).
	@inline(never)
	func surveyedFacts(of role: TypeID, _ declaration: RoleDeclaration, _ runtime: borrowing Runtime) -> RoleFacts {
		var facts = RoleFacts()
		let given = methodsGiven(by: role, runtime)
		for name in given.keys.sorted() {
			facts.given.append(name)
			facts.givenOrigins.append(given[name] ?? role)
		}
		facts.required = methodsRequired(by: role, runtime).sorted()
		for attribute in TreeSurvey.attributes(in: declaration.body.statements, declaring: declaration.attributeCount) {
			facts.attributes.append(attribute.storageName)
		}
		let multis = roleMultis(of: role, runtime)
		facts.multis = multis.given
		facts.stubbedMultis = multis.stubbed
		facts.typeParameters = CodeGenerator.typeParameters(of: declaration)
		return facts
	}

	// What the generator checks about the roles of a class before any code
	// runs: each is a role, and no two of them give the class a method of
	// one name that the class does not declare itself. The class passes
	// for its roles from here on, so that calls can be checked against it.
	func checkRoles(of declaration: ClassDeclaration, _ type: TypeID, from outer: ScopeID, _ runtime: inout Runtime) throws {
		var own: Set<String> = []
		// The methods the class writes out under a name, where they stand:
		// a method a role hands on to an attribute is made in the class as
		// one of its own, and meets them there.
		var methodsWritten: [String: Int] = [:]
		for method in TreeSurvey.methods(in: declaration.body.statements) {
			if let name = method.name {
				own.insert(method.isPrivate ? "!" + name : name)
				if !method.isPrivate, method.scope == nil, method.multiplicity == .single {
					methodsWritten[name] = method.nameRange?.lowerBound ?? method.body.range.lowerBound
				}
			}
			own.formUnion((try? delegatedNames(of: method)) ?? [])
		}
		for attribute in TreeSurvey.attributes(in: declaration.body.statements, declaring: declaration.attributeCount) {
			if attribute.hasAccessor {
				own.insert(attribute.variable.name)
			}
			// The methods an attribute of the class hands on are methods
			// of the class: they settle what two roles would tie over, and
			// give what a role asks for.
			own.formUnion((try? delegatedNames(of: attribute, from: declaration.body.scope)) ?? [])
		}
		// So is the method a variable of the class declared with a dot
		// after its sigil brings.
		for variable in declaration.classVariables {
			own.insert(String(variable.dropFirst()))
		}
		var seen: [String: (origin: TypeID, role: String)] = [:]
		// The names among `seen` that are the accessor of an attribute:
		// a method another role writes under the name takes its place.
		var accessorsSeen: Set<String> = []
		var attributesSeen: [String: String] = [:]
		var multisSeen: [String: String] = [:]
		// The role each `multi` candidate seen came from, and the names
		// of the candidates the roles give with a body: what a role only
		// asks for as a `multi` another role may give.
		var multiOrigins: [String: TypeID] = [:]
		var multiNamesGiven: Set<String> = []
		// A `multi` the class declares itself with the very signature
		// settles what two roles would tie over. Spelling out signatures
		// costs, and a class without roles has nothing to settle.
		var ownMultis: Set<String> = []
		let candidates = declaration.roles.isEmpty ? [] : TreeSurvey.methods(in: declaration.body.statements)
		for method in candidates
		where method.scope == nil && method.multiplicity == .multi && !method.isPrivate {
			guard let name = method.name else {
				continue
			}
			let inner = signatureGist(method.signature)
			ownMultis.insert(name + " " + CodeGenerator.equivalenceForm(String(inner.dropFirst().dropLast())))
		}
		// The candidates the roles give with a body, as they are compared.
		var multiFormsGiven: Set<String> = []
		for declared in declaration.roles {
			if declared.coercionSource != nil {
				// `does R()`: a type that turns values into the role is
				// no role, whatever it turns them into.
				throw notComposable(declared.text, by: declaration.name.text, at: declared.range.lowerBound)
			}
			if environment.isTypeCapture(named: declared.name.text, from: outer) {
				continue
			}
			if namesEnumeration(declared, from: outer, runtime) {
				// `class C does E`: the runtime gives the class an attribute
				// and the methods of the keys when the class is built; the
				// class passes for the enumeration to no type check.
				continue
			}
			// A built-in role with methods: the class passes for it, and
			// the role that brings the methods is checked in its place.
			let written = composedRole(declared, from: outer, runtime)
			if written.name != declared.name, let builtin = typeID(named: declared.name.text, from: outer, runtime) {
				runtime.declareBuiltinRole(builtin, doneBy: type)
			}
			guard let found = typeID(named: written.name.text, from: outer, runtime) else {
				// The roles and the classes of the unit are known by now:
				// a name the text knows as a type and the runtime does not
				// yet is a subset, which the runtime is told about after
				// the classes, and no subset is a role.
				throw notComposable(written.name.text, by: declaration.name.text, at: written.range.lowerBound)
			}
			// A built-in role that stands in as a type gives the class
			// no method: the class passes for it, and that is all.
			if written.arguments == nil, runtime.declareBuiltinRole(found, doneBy: type) {
				continue
			}
			// The same for one written with the type of its elements,
			// values or results (`does Positional[Int]`); the class
			// passes for the role with that argument once it is built.
			if written.arguments != nil, runtime.takesElementType(found) || runtime.takesReturnType(found) || runtime.takesValueType(found) {
				runtime.declareBuiltinRole(found, doneBy: type)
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
					guard !attribute.handles.isEmpty, !methodsWritten.isEmpty else {
						continue
					}
					for name in (try? delegatedNames(of: attribute, from: declarations[0].body.scope)) ?? [] {
						if let place = methodsWritten[name] {
							throw duplicateMethod(name, keyword: "method", packageName: declaration.name.text, at: place)
						}
					}
				}
			} else if roleDeclarations[found.raw] == nil, let facts = runtime.roleFacts(of: found) {
				// A role of an earlier unit: its attributes as the
				// compiler of that unit recorded them.
				for attribute in facts.attributes {
					if let earlier = attributesSeen[attribute], earlier != written.text {
						throw compileTimeError(
							"X::Role::Attribute::Conflicts",
							"Attribute '\(attribute)' conflicts in role '<anon|1>' composition: declared in both '\(written.text)' and '\(earlier)'",
							at: declaration.nameRange.lowerBound
						)
					}
					attributesSeen[attribute] = written.text
				}
			}
			do {
				// A candidate the role only asks for brings nothing that
				// could tie, and is not among these.
				let captures =
					roleDeclarations[found.raw]?.first.map { CodeGenerator.typeParameters(of: $0) }
					?? runtime.roleFacts(of: found)?.typeParameters ?? []
				for given in roleMultis(of: found, runtime).given {
					let parts = given.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
					let name = String(parts[0])
					let inner = parts.count > 1 ? String(parts[1]) : ""
					// Two candidates tie when they take the same things,
					// whatever they call their parameters.
					let key = name + " " + CodeGenerator.equivalenceForm(inner)
					multiNamesGiven.insert(name)
					multiFormsGiven.insert(key)
					if let earlier = multisSeen[key], CodeGenerator.spaceless(earlier) != CodeGenerator.spaceless(written.text),
						multiOrigins[key] == found, CodeGenerator.mentionsParameter(inner, among: captures)
					{
						// One role done twice with other arguments, and
						// the signature names a parameter of the role:
						// the two candidates take different things.
						continue
					}
					multiOrigins[key] = found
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
			let accessors = accessorsGiven(by: found)
			for name in given.keys.sorted() where !own.contains(name) {
				guard let origin = given[name] else {
					continue
				}
				// The same role done twice with other arguments gives the
				// method twice: two methods made from one text.
				let isGivenTwice = origin == found && seen[name]?.origin == origin
					&& CodeGenerator.spaceless(seen[name]?.role ?? "") != CodeGenerator.spaceless(written.text)
				let isAccessor = accessors.contains(name)
				if let earlier = seen[name], earlier.origin != origin || isGivenTwice {
					if isAccessor && accessorsSeen.contains(name) {
						throw compileTimeError(
							"X::Comp::AdHoc",
							"Two or more attributes declared that both want an accessor method '\(name)'",
							at: declaration.nameRange.lowerBound
						)
					}
					if isAccessor {
						// A method another role wrote is the method of
						// the class; the attribute goes without one.
						continue
					}
					if !accessorsSeen.contains(name) {
						let shown = name.hasPrefix("!") ? String(name.dropFirst()) : name
						throw compileTimeError(
							"X::Role::Unresolved::Method",
							"Method '\(shown)' must be resolved by class \(declaration.name.text) because it exists in multiple roles (\(written.text), \(earlier.role))",
							at: declaration.nameRange.lowerBound
						)
					}
					// The accessor seen before gives way to this method.
					accessorsSeen.remove(name)
				}
				if isAccessor {
					accessorsSeen.insert(name)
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
			if runtime.builtinRole(ofCompanion: found) == nil {
				// A `multi` a role only asks for is given by a `multi` of
				// the class or of another role that takes the same
				// things, and by nothing else: no method that is no
				// `multi`, and no candidate with another signature. A
				// signature that names a parameter of the role, or the
				// class, says what it takes only once the role is
				// composed, and is passed over here; so are the roles
				// behind the built-in ones, whose methods the core has.
				let captures =
					roleDeclarations[found.raw]?.first.map { CodeGenerator.typeParameters(of: $0) }
					?? runtime.roleFacts(of: found)?.typeParameters ?? []
				for asked in roleMultis(of: found, runtime).stubbed {
					let parts = asked.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
					let name = String(parts[0])
					let inner = parts.count > 1 ? String(parts[1]) : ""
					if CodeGenerator.mentionsParameter(inner, among: captures) || inner.contains("::?CLASS") {
						continue
					}
					let key = name + " " + CodeGenerator.equivalenceForm(inner)
					if ownMultis.contains(key) || multiFormsGiven.contains(key) {
						continue
					}
					// What the roles give under the name may come from a
					// role behind one of them, whose signatures are not
					// looked at here; and a name nothing gives is refused
					// below.
					guard own.contains(name), seen[name] == nil, !multiNamesGiven.contains(name) else {
						continue
					}
					let shown = inner.isEmpty ? "\(declaration.name.text) $: *%_" : "\(declaration.name.text) $:: \(inner), *%_"
					throw compileTimeError(
						"X::Role::Unimplemented::Multi",
						"Multi method '\(name)' with signature :(\(shown)) must be implemented by \(declaration.name.text) because it is required by a role",
						at: declaration.nameRange.lowerBound
					)
				}
			}
			for name in methodsRequired(by: found, runtime).sorted() where !own.contains(name) && seen[name] == nil {
				if multiNamesGiven.contains(name) {
					// Asked for as a `multi`, and another role gives
					// candidates of the name.
					continue
				}
				if let symbol = runtime.symbols.lookup(name), runtime.types.findMethod(symbol, in: .any).isPresent {
					// A method every object inherits meets the demand
					// (`method gist { ... }`).
					continue
				}
				if let inner = stubbedMulti(named: name, in: found, runtime) {
					let shown = inner.isEmpty ? "\(declaration.name.text) $: *%_" : "\(declaration.name.text) $:: \(inner), *%_"
					throw compileTimeError(
						"X::Role::Unimplemented::Multi",
						"Multi method '\(name)' with signature :(\(shown)) must be implemented by \(declaration.name.text) because it is required by a role",
						at: declaration.nameRange.lowerBound
					)
				}
				// Every role of the class that asks for the method is
				// named, the one written last first.
				var asking: [String] = []
				for other in declaration.roles.reversed() {
					if let group = roleGroup(other, from: outer, runtime), methodsRequired(by: group, runtime).contains(name),
						!asking.contains(other.name.text)
					{
						asking.append(other.name.text)
					}
				}
				throw compileTimeError(
					"X::Comp::AdHoc",
					"Method '\(name)' must be implemented by \(declaration.name.text) because it is required by roles: \(asking.joined(separator: ", ")).",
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
		roleBodyCode[position] = function.code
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
			if namesEnumeration(done, from: scope, runtime) {
				// Composed where the body of the role runs; the role passes
				// for the enumeration to nobody.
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
		try settleSubset(declaration, traitsNow: false, &runtime)
	}

	// The same, for the entry of a scope and for the place the declaration
	// stands at, whichever the code reaches first. The traits of the
	// program on the subset are called here only with `traitsNow`: at the
	// entry of a scope they wait for `emitPendingSubsetTraits`, which
	// calls them in the order of the source, between those of the
	// enumerations of the scope.
	mutating func settleSubset(_ declaration: SubsetDeclaration, traitsNow: Bool, _ runtime: inout Runtime) throws {
		let position = declaration.nameRange.lowerBound
		if !settledSubsets.contains(position), subsetTypes[position] != nil {
			settledSubsets.insert(position)
			if !declaration.customTraits.isEmpty {
				if traitsNow {
					try emitSubsetTraits(declaration, &runtime)
				} else {
					pendingSubsetTraits.append((declaration: declaration, depth: enclosing.count))
				}
			}
			try emitRoleArgumentsRefinement(declaration, &runtime)
		}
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

	// The traits of the program on a subset, called the first time the
	// code is reached and never again: the subset is one type however
	// often its scope is entered. They see the type and what it refines.
	// They run where the scope around the declaration is entered, ahead
	// of the statements of that scope: the nearest this code comes to
	// the moment the declaration is read.
	@inline(never)
	mutating func emitSubsetTraits(_ declaration: SubsetDeclaration, _ runtime: inout Runtime) throws {
		let position = declaration.nameRange.lowerBound
		guard let type = subsetTypes[position] else {
			return
		}
		setLine(position)
		let done = try emitOnceGuard(at: position, &runtime)
		let mark = nextRegister
		let object = try allocate(at: position)
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, object, pooled)
		try emitProgramTraits(declaration.customTraits, on: object, declaring: "subset", expecting: "", &runtime)
		release(to: mark)
		builder.bind(done)
	}

	// Calls the traits of the subsets that wait since the entry of the
	// scope being entered, those written in front of `position`, in the
	// order they were met. A subset met while another function was
	// generated waits for that function.
	@inline(never)
	mutating func emitPendingSubsetTraits(before position: Int, _ runtime: inout Runtime) throws {
		guard !pendingSubsetTraits.isEmpty else {
			return
		}
		let waiting = pendingSubsetTraits
		pendingSubsetTraits = []
		var kept: [(declaration: SubsetDeclaration, depth: Int)] = []
		for entry in waiting {
			if entry.depth == enclosing.count, entry.declaration.nameRange.lowerBound < position {
				try emitSubsetTraits(entry.declaration, &runtime)
			} else {
				kept.append(entry)
			}
		}
		pendingSubsetTraits = kept + pendingSubsetTraits
	}

	// A subset of a role written with arguments (`subset S of R[Int]`)
	// gets its condition: the value does that very role. The role with
	// its arguments exists only once the code runs, so the subset was
	// declared as one of the role whatever its arguments.
	@inline(never)
	mutating func emitRoleArgumentsRefinement(_ declaration: SubsetDeclaration, _ runtime: inout Runtime) throws {
		let position = declaration.nameRange.lowerBound
		guard declaration.constraint == nil, let written = declaration.baseType, written.arguments != nil,
			roleGroup(written, from: lexicalScope, runtime) != nil, let type = subsetTypes[position]
		else {
			return
		}
		let function = try compileRoleArgumentsRefinement(written, name: declaration.name.text, &runtime)
		setLine(position)
		let mark = nextRegister
		let window = try allocate(2, at: position)
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, window, pooled)
		emitClosure(function, into: window.advanced(by: 1))
		builder.emitCallNative(runtime.roleIntrinsics.setSubsetRefinement, window, argumentCount: 2)
		release(to: mark)
	}

	// The condition of a subset of a role written with arguments, as a
	// function of the value: whether the value does the role with those
	// arguments, asked the way a smartmatch against the role asks.
	@inline(never)
	mutating func compileRoleArgumentsRefinement(_ written: TypeConstraint, name: String, _ runtime: inout Runtime) throws -> CompiledFunction {
		let position = written.range.lowerBound
		beginFunction(kind: .routine, name: name, parameterCount: 1, closureType: .block, at: position)
		defer { endFunction() }
		builder.declareParameter(0, name: "$_", type: .mu)
		let result = try allocate(at: position)
		let wanted = try allocate(at: position)
		try emitParameterizedType(written, into: wanted, &runtime)
		try emitSmartmatch(negated: false, Register(0), wanted, at: position, into: result, &runtime)
		builder.emit(.toBool, result, result)
		builder.emit(.ret, result)
		let code = try builder.finish(&runtime)
		runtime.heap.protect(.object(code))
		return CompiledFunction(code: code, captureNames: captureNames)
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

	// The name the function of a condition keeps its mark under; no
	// program can write it.
	static let conditionMarkName = "condition mark"

	// Tells whether the code being generated belongs to a condition: it
	// stands in the function of one, or in a block nested in it with no
	// routine in between.
	func isInCondition() -> Bool {
		if CodeGenerator.localRegister(CodeGenerator.conditionMarkName, scopeChain, variableRegisters) != nil {
			return true
		}
		var kind = functionKind
		var level = enclosing.count - 1
		while level >= 0, kind != .routine, kind != .unit {
			if CodeGenerator.localRegister(CodeGenerator.conditionMarkName, enclosing[level].scopeChain, enclosing[level].variableRegisters) != nil {
				return true
			}
			kind = enclosing[level].kind
			level -= 1
		}
		return false
	}

	// What a `return` or a `fail` in a condition does with its value in
	// `target`: a failure is thrown, so that whoever asked the condition
	// is told why the value was refused, and anything else is a `return`
	// with no routine to return from. Returns false, having emitted
	// nothing, in a runtime without the routine.
	@inline(never)
	mutating func emitLeavingCondition(_ target: Register, at position: Int, _ runtime: inout Runtime) -> Bool {
		guard let native = runtime.findRoutine(Runtime.leaveConditionRoutineName) else {
			return false
		}
		setLine(position)
		builder.emitCallNative(native, target, argumentCount: 1)
		return true
	}

	// A condition as a function of the value it is asked about, which is
	// its topic. It returns whether the value meets the condition.
	mutating func compileRefinement(_ clause: WhereClause, name: String, _ runtime: inout Runtime) throws -> CompiledFunction {
		let position = clause.expression.range.lowerBound
		beginFunction(kind: .routine, name: name, parameterCount: 1, closureType: .block, at: position)
		defer { endFunction() }
		builder.declareParameter(0, name: "$_", type: .mu)
		// The mark tells a `return` and a `fail` written in the condition
		// where they stand (`isInCondition`): a condition is no routine to
		// return from, whatever the function it is compiled as.
		variableRegisters[clause.scope] = ["$_": Register(0), CodeGenerator.conditionMarkName: Register(0)]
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

	// `role R[::T] is T`: the parent is the type the parameter stands
	// for, known only here, where the body runs for one class. The class
	// is given the parent in front of everything else the role brings.
	@inline(never)
	mutating func emitParameterParents(of declaration: RoleDeclaration, _ runtime: inout Runtime) throws {
		let captures = CodeGenerator.typeParameters(of: declaration)
		for parent in declaration.parents where captures.contains(parent.name.text) {
			let position = parent.range.lowerBound
			guard let native = runtime.findRoutine(Runtime.adoptRoleParentRoutineName) else {
				throw internalError("The runtime cannot give a class the parent a role names by a parameter", at: position)
			}
			let mark = nextRegister
			let window = try allocate(2, at: position)
			try emitClassObject(nil, into: window, at: position)
			try emitRoleValue(parent, into: window.advanced(by: 1), &runtime)
			setLine(position)
			builder.emitCallNative(native, window, argumentCount: 2)
			release(to: mark)
		}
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
		try emitParameterParents(of: declaration, &runtime)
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
			try refuseImpossibleDefault(of: attribute, scope: scope, runtime)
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
			var lateCoercion: TypeConstraint?
			var typeWithArguments: TypeConstraint?
			var typeOfComposingClass = false
			// Two bits, see `RoleIntrinsics.declareRoleAttribute`.
			flags |= Int64(CodeGenerator.coreBuild(of: attribute, addedLate: false).rawValue) << 10
			if let constraint = attribute.type {
				if constraint.coercionSource == nil, constraint.native == nil {
					// `has Int:D $.x`: two bits tell the container what it
					// asks of a value about being defined.
					flags |= Int64(CodeGenerator.descriptorDefinedness(of: constraint).rawValue) << 8
				}
				if constraint.coercionSource != nil {
					// `has Int() $.x`: the type the runtime keeps for the
					// coercion, which says itself what is stored.
					guard attribute.variable.sigil != .code else {
						throw notYetImplemented("An attribute with the sigil '&' declared with the type '\(constraint.text)'", at: constraint.range.lowerBound)
					}
					if hasLateType(constraint, runtime) {
						// `has T() $.v` with a type parameter of the
						// role: the coercion exists only once the body
						// runs for a class and the name stands for a type.
						lateCoercion = constraint
					} else {
						let coercion = try ensureWrittenType(constraint, from: scope, &runtime)
						typeObject = builder.constant(typeObject: coercion)
					}
				} else if constraint.native != nil {
					guard attribute.variable.sigil == .scalar else {
						throw notYetImplemented("Attributes of this kind declared with the type '\(constraint.name.text)'", at: constraint.range.lowerBound)
					}
					// Four bits, see `RoleIntrinsics.declareRoleAttribute`.
					flags |= Int64(coreNative(constraint).rawValue) << 4
				} else if constraint.name.text == CodeGenerator.composingClassTypeName {
					// `has ::?CLASS $.a`: the class the body runs for.
					typeOfComposingClass = true
				} else if constraint.arguments != nil {
					// `has TreeNode[T] @!children`, `has Array[T] $.x`:
					// the type with its arguments is made where the body
					// runs, with the parameters of the role in place.
					typeWithArguments = constraint
				} else if environment.isTypeCapture(named: constraint.name.text, from: scope) {
					typeLocation = locate(CodeGenerator.typeCaptureName(constraint.name.text))
				} else {
					guard let found = typeID(named: constraint.name.text, from: scope, runtime), !runtime.types.isSubset(found) else {
						throw notYetImplemented("An attribute of the type '\(constraint.text)'", at: constraint.range.lowerBound)
					}
					typeObject = builder.constant(typeObject: found)
				}
			}
			builder.emitLoadInt(window.advanced(by: 3), flags)
			if let lateCoercion {
				try emitLateCoercionType(lateCoercion, at: declared, into: window.advanced(by: 4), &runtime)
			} else if let typeWithArguments {
				try emitParameterizedType(typeWithArguments, into: window.advanced(by: 4), &runtime)
			} else if typeOfComposingClass {
				try emitClassObject(nil, into: window.advanced(by: 4), at: declared)
			} else if let typeLocation {
				emitLoad(typeLocation, into: window.advanced(by: 4))
			} else {
				builder.emit(.loadConst, window.advanced(by: 4), typeObject)
			}
			setLine(declared)
			builder.emitCallNative(runtime.roleIntrinsics.declareRoleAttribute, window, argumentCount: 5)
			builder.emit(.move, key, window)
			release(to: mark)
			variableRegisters[scope, default: [:]][CodeGenerator.roleKeyName(attribute.variable.name, sigil)] = key
		}

		// From here to the end of the members, what is added to the class
		// is remembered as brought by this role: a call that names the
		// role finds it even where the class replaces it.
		try emitMemberRole(type, at: position, &runtime)
		var declaredNames = try emitMethods(of: scope, declaration.body.statements, nil, packageName: declaration.name.text, &runtime)

		// `my $.x` in the body: a method that gives the variable, which
		// is one for each class the role goes into, since the body runs
		// for each. It stands in front of the accessors, which give way
		// to it.
		// The node of the role says whether its body declares any: for
		// nearly every role the body is not walked in search of one.
		for accessor in try
			(declaration.classVariables.isEmpty
				? [] : compileClassVariableAccessors(in: declaration.body, nil, taken: &declaredNames, &runtime))
		{
			try emitMemberRole(nil, at: accessor.position, &runtime)
			setLine(accessor.position)
			try emitClassCall(runtime.classIntrinsics.addMethod, nil, name: accessor.name, function: accessor.function, at: accessor.position)
			try emitMemberRole(type, at: accessor.position, &runtime)
		}
		// The methods the attributes hand on (`handles`).
		try emitAttributeDelegates(
			of: attributes, in: declaration.body.statements, scope: scope, nil, packageName: declaration.name.text,
			taken: &declaredNames, &runtime)

		var computedDefaults: [Int: Register] = [:]
		for attribute in attributes {
			let declared = attribute.variable.range.lowerBound
			let keyName = CodeGenerator.roleKeyName(attribute.variable.name, coreSigil(attribute.variable.sigil))
			guard let key = variableRegisters[scope]?[keyName] else {
				throw internalError("The role has no attribute '\(attribute.storageName)'", at: declared)
			}
			if attribute.hasAccessor && !declaredNames.contains(attribute.variable.name) {
				declaredNames.insert(attribute.variable.name)
				let function = try compileRoleAccessor(CodeGenerator.givingContainerRoles(attribute), keyName, &runtime)
				// An accessor is a method of the class, not one the role
				// brought: a call that names the role does not find it.
				try emitMemberRole(nil, at: declared, &runtime)
				setLine(declared)
				do {
					// The fourth argument tells the runtime that this is
					// the accessor of a role: a method another role wrote
					// under the name stays the method of the class.
					let mark = nextRegister
					let window = try allocate(4, at: declared)
					try emitClassObject(nil, into: window, at: declared)
					builder.emit(.loadConst, window.advanced(by: 1), builder.constant(string: attribute.variable.name))
					emitClosure(function, into: window.advanced(by: 2))
					builder.emitLoadBool(window.advanced(by: 3), true)
					builder.emitCallNative(runtime.classIntrinsics.addMethod, window, argumentCount: 4)
					release(to: mark)
				}
				try emitMemberRole(type, at: declared, &runtime)
			}
			if !attribute.traits.customTraits.isEmpty {
				try emitRoleAttributeTraits(attribute, key: key, &runtime)
			}
			if attribute.requirement != nil {
				try emitAttributeRequirement(attribute, key: key, &runtime)
			}
			if let container = attribute.traits.containerType {
				try emitAttributeContainerType(container, key: key, at: declared, &runtime)
			} else if let shape = attribute.traits.shape {
				try emitAttributeShape(attribute, shape, key: key, at: declared, &runtime)
			} else if let keyType = attribute.traits.keyType {
				try emitAttributeKeyType(attribute, keyType, key: key, at: declared, &runtime)
			}
			let nativeDefault = CodeGenerator.nativeTraitDefault(of: attribute)
			if nativeDefault == nil {
				try emitAttributeTraits(attribute, key: key, computed: &computedDefaults, at: declared, &runtime)
			}
			try emitAttributeRoles(attribute, key: key, at: declared, &runtime)
			if let value = attribute.defaultValue ?? nativeDefault {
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

	// An attribute of a role with traits of the program: the object of
	// an attribute exists once a class has it, so the traits are called
	// where the body of the role runs for a class, each time with the
	// object that stands for the attribute in that class, and the object
	// is told its class afterwards (`apply_handles`). The accessor is
	// the one the declaration asks for, whatever a trait says of it.
	// `key` holds the key of the attribute in the class.
	@inline(never)
	mutating func emitRoleAttributeTraits(_ attribute: RakuKitSyntax.AttributeDeclaration, key: Register, _ runtime: inout Runtime) throws {
		let position = attribute.variable.range.lowerBound
		guard let make = runtime.findRoutine(Runtime.attributeObjectRoutineName) else {
			throw notYetImplemented("Traits of the program on an attribute", at: position)
		}
		let mark = nextRegister
		let object = try allocate(at: position)
		let window = try allocate(3, at: position)
		try emitClassObject(nil, into: window, at: position)
		// The key in the place of the index: it names the class too.
		builder.emit(.move, window.advanced(by: 1), key)
		builder.emitLoadBool(window.advanced(by: 2), attribute.isRW)
		setLine(position)
		builder.emitCallNative(make, window, argumentCount: 3)
		builder.emit(.move, object, window)
		try emitProgramTraits(
			attribute.traits.customTraits, on: object, declaring: "an attribute", expecting: CodeGenerator.attributeTraitWords, &runtime)
		builder.emit(.move, window, object)
		try emitClassObject(nil, into: window.advanced(by: 1), at: position)
		let name = builder.constant(symbol: runtime.symbols.intern("apply_handles"))
		setLine(position)
		builder.emitCallMethod(name, window, argumentCount: 2)
		release(to: mark)
	}

	// What the statements of the body of a role are protected with: where
	// they begin, the container an exception of theirs is stored into,
	// and the role.
	struct RoleStatements {
		var start: Label
		var container: Register
		var role: TypeID
	}

	// Stands between what the body of a role declares and its statements:
	// an exception the statements throw is caught in the body itself and
	// handed to the runtime, which throws one that names the role. Nil
	// when the runtime has no such routine; the exception then goes on as
	// it is.
	@inline(never)
	mutating func beginRoleStatements(of declaration: RoleDeclaration, _ runtime: inout Runtime) throws -> RoleStatements? {
		let position = declaration.nameRange.lowerBound
		guard let role = roleTypes[position], runtime.findRoutine(Runtime.roleBodyFailedRoutineName) != nil,
			!declaration.body.statements.isEmpty
		else {
			return nil
		}
		// A container of its own, taken for the whole body: the `$!` of
		// the body is left to its statements.
		let container = try allocate(at: position)
		let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .nilType, name: "")
		builder.emit(.newScalar, container, descriptor)
		let start = builder.newLabel()
		builder.bind(start)
		return RoleStatements(start: start, container: container, role: role)
	}

	// Ends what `beginRoleStatements` began, behind the last statement.
	@inline(never)
	mutating func endRoleStatements(_ statements: RoleStatements, at position: Int, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.roleBodyFailedRoutineName) else {
			return
		}
		let end = builder.newLabel()
		let caught = builder.newLabel()
		let done = builder.newLabel()
		builder.bind(end)
		builder.emitJump(to: done)
		// The handler has dropped every frame above this one and stored
		// the exception. The call never returns.
		builder.bind(caught)
		let mark = nextRegister
		let window = try allocate(2, at: position)
		builder.emit(.loadConst, window, builder.constant(typeObject: statements.role))
		builder.emit(.move, window.advanced(by: 1), statements.container)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 2)
		release(to: mark)
		builder.bind(done)
		// Added once the statements are complete, so that a `try` among
		// them has its handler in front of this one.
		builder.addHandler(from: statements.start, to: end, target: caught, storingInto: statements.container)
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
		try emitPunIfRole(invocant, at: expression.range.lowerBound, forCall: true, &runtime)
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
		case .currentModule:
			try emitCurrentModule(at: position, into: target, &runtime)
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
		if attribute.isRW {
			// What `.rw` of the method says: the accessor hands out the
			// container.
			builder.marks.insert(.returnsContainer)
		}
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

	// Whether a class, or one it is derived from, declares
	// `method ^parameterize`: in a body compiled in this unit, or in one
	// that has run already.
	@inline(never)
	func parameterizesItself(_ type: TypeID, _ runtime: inout Runtime) -> Bool {
		for member in runtime.types.mro(of: type) where environment.selfParameterizing.contains(member.raw) {
			return true
		}
		return runtime.hasWrittenMetaMethod("parameterize", of: type)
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
		// And so does a class of a program that is an array or a hash
		// (`class A is Array`, then `A[Int]`).
		if let type = typeID(named: constraint.name.text, runtime), !runtime.types.isRole(type),
			!runtime.types.isSubtype(type, of: .array), !runtime.types.isSubtype(type, of: .hash),
			!runtime.takesKeyType(type), !runtime.isNativeArrayBase(type), !runtime.takesElementType(type),
			// `Associative[T]`: what is associative with values of the
			// type.
			!runtime.takesValueType(type),
			// `Callable[T]`: code that says it returns the type.
			!runtime.takesReturnType(type),
			// A class that says itself what its arguments make of it.
			!parameterizesItself(type, &runtime)
		{
			throw compileTimeError("X::NotParametric", "\(constraint.name.text) cannot be parameterized", at: position)
		}
		// The arguments given by name go in front of the others, each as
		// its name and its value behind their number, to a native function
		// of their own.
		var expressions: [Expr] = []
		var named: [NamedArgument] = []
		for argument in arguments.list.arguments {
			switch argument {
			case .positional(let expression):
				expressions.append(expression)
			case .named(let given):
				named.append(given)
			case .flattened(let expression):
				throw notYetImplemented("Arguments flattened with |", at: expression.range.lowerBound)
			}
		}
		let byName = named.isEmpty ? nil : runtime.findRoutine(Runtime.parameterizeByNameRoutineName)
		if let first = named.first, byName == nil {
			throw notYetImplemented("Arguments passed by name", at: first.nameRange.lowerBound)
		}
		let lead = named.isEmpty ? 1 : 2 + 2 * named.count
		let mark = nextRegister
		let window = try allocate(lead + expressions.count, at: position)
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
		if !named.isEmpty {
			builder.emitLoadInt(window.advanced(by: 1), Int64(named.count))
			for (index, given) in named.enumerated() {
				builder.emit(.loadConst, window.advanced(by: 2 + 2 * index), builder.constant(string: given.name))
				try emitValue(given.value, into: window.advanced(by: 3 + 2 * index), &runtime)
			}
		}
		for (index, expression) in expressions.enumerated() {
			try emitValue(expression, into: window.advanced(by: lead + index), &runtime)
		}
		setLine(position)
		builder.emitCallNative(byName ?? runtime.roleIntrinsics.parameterize, window, argumentCount: lead + expressions.count)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// The role a constraint written with arguments stands for, made while
	// the program is read: possible when every argument is a type known
	// now, a whole number or a string written out (`is R[3]`,
	// `is R[Int, "a"]`). Nil for anything else, and when the runtime
	// refuses the arguments; whoever asks then falls back to what it did
	// without an answer.
	@inline(never)
	mutating func writtenRoleParameterization(_ constraint: TypeConstraint, of role: TypeID, _ runtime: inout Runtime) -> TypeID? {
		guard let arguments = constraint.arguments, runtime.types.isRole(role),
			!environment.isTypeCapture(named: constraint.name.text, from: lexicalScope),
			let expressions = try? positionalArguments(arguments.list)
		else {
			return nil
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var values: [Value] = []
		for expression in expressions {
			switch expression.kind {
			case .typeName(let name):
				guard !environment.isTypeCapture(named: name.text, from: lexicalScope), let type = typeID(named: name.text, runtime) else {
					return nil
				}
				values.append(.object(runtime.types.typeObject(of: type)))
			case .parameterizedType(let inner):
				// `R[R[Int]]`, which is also `R of R of Int`.
				guard let base = typeID(named: inner.name.text, runtime),
					let made = writtenRoleParameterization(inner, of: base, &runtime)
				else {
					return nil
				}
				values.append(.object(runtime.types.typeObject(of: made)))
			case .integer(let literal):
				guard let number = literal.value else {
					return nil
				}
				values.append(.int(Int64(number)))
			case .string(let text):
				values.append(runtime.heap.keep(runtime.heap.makeStr(text)))
			default:
				return nil
			}
		}
		return try? runtime.parameterizeRole(role, values)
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
		if constraint.arguments == nil, !unitEnumKeys.isEmpty {
			try emitComposedEnumKeys(of: constraint, class: classRegister, enumeration: role, &runtime)
		}
		release(to: mark)
	}

	// `class C does E` with an enumeration of the unit: the runtime gave
	// the class the attribute, and the keys, which the enumeration gets
	// only once the scope has built its classes, are named here one by one
	// so that each becomes a method.
	@inline(never)
	mutating func emitComposedEnumKeys(of constraint: TypeConstraint, class classRegister: Register, enumeration: Register, _ runtime: inout Runtime) throws {
		let position = constraint.range.lowerBound
		guard !environment.isTypeCapture(named: constraint.name.text, from: lexicalScope),
			let type = typeID(named: constraint.name.text, runtime), let keys = unitEnumKeys[type.raw], !keys.isEmpty
		else {
			return
		}
		guard let native = runtime.findRoutine(Runtime.enumerationKeyMethodRoutineName) else {
			throw notYetImplemented("A class that does the enumeration '\(constraint.name.text)'", at: position)
		}
		let mark = nextRegister
		let window = try allocate(3, at: position)
		for key in keys {
			builder.emit(.move, window, classRegister)
			builder.emit(.move, window.advanced(by: 1), enumeration)
			let name = builder.constant(string: key)
			builder.emit(.loadConst, window.advanced(by: 2), name)
			builder.emitCallNative(native, window, argumentCount: 3)
		}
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
		// These too are answered by what every type inherits, also when
		// the role declares a method of the name.
		"DUMP", "item", "Numeric", "Real", "Stringy", "sink", "set_why", "WHY",
	]

	// The methods of the metaobject that tell about the class standing in
	// for a role when they are asked about the role. The order of classes
	// and the parents are not among them: a role has no order, and its
	// parents are the ones written in it, which the role itself answers.
	static let metaMethodsOfPun: Set<String> = ["methods", "attributes", "can", "find_method", "lookup"]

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
	//
	// `computed` holds, by the scope of the default, the register of every
	// default this body has computed: the attributes of one list
	// (`has ($.a, $.b) is default(1)`) carry the same expression in the
	// same scope, which is entered and computed once.
	@inline(never)
	mutating func emitAttributeTraits(
		_ attribute: RakuKitSyntax.AttributeDeclaration, key: Register, computed: inout [Int: Register], at position: Int,
		_ runtime: inout Runtime
	) throws {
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
		// Taken in front of the mark below, so that it outlives this
		// attribute.
		var kept: Register?
		if let value, computed[value.scope.rawValue] == nil {
			kept = try allocate(at: position)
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
			if let done = computed[value.scope.rawValue] {
				builder.emit(.move, window.advanced(by: 2), done)
			} else {
				let statement = Statement(kind: .expression(value.expression), range: value.expression.range)
				try enterScope(value.scope, [statement], at: value.expression.range.lowerBound, &runtime)
				try emitValue(value.expression, into: window.advanced(by: 2), &runtime)
				leaveScope()
				if let kept {
					builder.emit(.move, kept, window.advanced(by: 2))
					computed[value.scope.rawValue] = kept
				}
			}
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
	// class the first time. Anything else is left as it is. `forCall`
	// says that the role is the invocant of a call: the runtime then
	// refuses a role that asks for a method nothing gives.
	mutating func emitPunIfRole(_ register: Register, at position: Int, forCall: Bool = false, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		// Two registers in a row: the role and what says how it is used.
		let pun = try allocate(2, at: position)
		let window = pun.advanced(by: 1)
		let isRole = builder.newLabel()
		let done = builder.newLabel()
		builder.emit(.move, pun, register)
		builder.emitLoadBool(window, forCall)
		setLine(position)
		builder.emitCallNative(runtime.roleIntrinsics.punType, pun, argumentCount: 2)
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
				roles = [Expr(kind: .typeName(call.name), range: right.range)]
				if call.arguments.arguments.count == 1, case .named(let named) = call.arguments.arguments[0] {
					// `R(x => 3)`, `R(:x(3))`: the value of the pair is
					// the value for the attribute.
					initial = named.value
				} else {
					let arguments = try positionalArguments(call.arguments)
					guard arguments.count == 1 else {
						throw notYetImplemented("A role mixed in with other than one value for its attribute", at: position)
					}
					initial = arguments[0]
				}
			}
		default:
			break
		}
		for role in roles {
			switch role.kind {
			case .integer, .decimal, .floating, .string, .interpolated, .wordList:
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
			// Any other name may be a value of an enumeration, which is
			// mixed in as a value, or a role.
			return name.text == "True" || name.text == "False" ? true : false
		case .methodCall, .variable, .call, .typeName:
			// An enumeration, or a call that gives a value of one
			// (`but Day(Tue)`), is told from a role when the code runs.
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
		// A role written by its name, with or without a value for its
		// attribute (`but R(8)`), is a role for certain: computing it as a
		// value would call it.
		var namesRole = false
		switch right.kind {
		case .call(let call):
			if let type = typeID(named: call.name.text, runtime) {
				namesRole = runtime.types.isRole(type)
			}
		case .typeName(let name):
			if let type = typeID(named: name.text, runtime) {
				namesRole = runtime.types.isRole(type)
			}
		default:
			break
		}
		if !namesRole, let certain = CodeGenerator.valueMixinOperand(right), let native = runtime.findRoutine(Runtime.valueMixinRoutineName) {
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
		let mark = nextRegister
		let subject = try allocate(at: position)
		try emitExpression(left, into: subject, &runtime)
		try emitRoleMixin(into: subject, roles: operands.roles, initial: operands.initial, inPlace: inPlace, at: position, &runtime)
		if inPlace, case .variable(let variable) = left.kind, isReadonlyParameter(variable.text),
			case .register(let home)? = locate(variable.text)
		{
			// A parameter that holds its argument without a container: a
			// number or a string with the roles is a new value, which the
			// parameter stands for from here on. The variable of the
			// caller keeps what it had. An object changed in place is the
			// same object, and the move changes nothing.
			builder.emit(.move, home, subject)
		}
		builder.emit(.move, target, subject)
		release(to: mark)
	}

	// The roles of a mixin given to what `subject` holds, a value or the
	// variable it is in: see `emitMixin`. `subject` holds the object with
	// the roles afterwards, and has to lie below every register allocated
	// here.
	@inline(never)
	mutating func emitRoleMixin(
		into subject: Register, roles written: [Expr], initial: Expr?, inPlace: Bool, at position: Int, _ runtime: inout Runtime
	) throws {
		let operands = (roles: written, initial: initial)
		let count = operands.roles.count
		let mark = nextRegister
		let mixin = try allocate(at: position)
		let roles = try allocate(count, at: position)
		let window = try allocate(max(count + 1, 3), at: position)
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
		// An attribute the roles require is asked about now, with the
		// value from the parentheses in place.
		if let required = runtime.findRoutine(Runtime.requireMixinAttributesRoutineName) {
			builder.emit(.move, window, subject)
			setLine(position)
			builder.emitCallNative(required, window, argumentCount: 1)
		}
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
			} else if let named = enumerationOfLiteral(parameter, runtime) {
				// A key of an enumeration is told with its enumeration,
				// however it is written.
				literal = runtime.types.name(of: named.type) + "::" + named.key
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
		// 4 on top of that where the parameter belongs to a list declared
		// with `=`: the failure is that of an assignment.
		let asAssignment: Int64 = conditionsFailAsAssignment && record == nil ? 4 : 0
		builder.emitLoadInt(window.advanced(by: 4), asAssignment)
		if let literal, parameter.shape.isEmpty {
			let text = builder.constant(string: literal)
			builder.emit(.loadConst, window.advanced(by: 3), text)
			builder.emitLoadInt(window.advanced(by: 4), 2 | asAssignment)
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
		try emitRoleTraits(declaration, type, &runtime)
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, target, pooled)
	}

	mutating func emitSubsetDeclaration(_ declaration: SubsetDeclaration, into target: Register, _ runtime: inout Runtime) throws {
		let position = declaration.nameRange.lowerBound
		// A subset the entry of no scope has met is given its traits and
		// its condition where it stands.
		try settleSubset(declaration, traitsNow: true, &runtime)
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
			// one.
			if let type = runtime.findType(named: "GLOBAL") {
				let pooled = builder.constant(typeObject: type)
				builder.emit(.loadConst, target, pooled)
			} else {
				try emitEnclosingPackage(named: nil, at: position, into: target, &runtime)
			}
		case .package(let name)?:
			// A package or a module: the type that stands for it.
			try emitEnclosingPackage(named: name, at: position, into: target, &runtime)
		default:
			throw notYetImplemented("$?PACKAGE outside of a class or a role", at: position)
		}
	}
}
