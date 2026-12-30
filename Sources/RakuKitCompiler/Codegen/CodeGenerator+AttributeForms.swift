// The code generator: what the declaration of an attribute says beyond a
// name and a type, and the variables of a class declared with a dot.
//
// `is built` is a fact of the declaration the runtime is told with it. A
// hash with keys of a type and a role on the container are told to the
// class when its body runs, like the type an attribute is an object of:
// the plan an object is built by makes the hash or the array for every new
// object.
//
// `my $.x` in the body of a class or a role is the variable `$x` of that
// body and a method `x` that gives the variable itself. The method is a
// closure over the body, so in a role every class the role goes into has
// its own. `$!x` in a method of a class without such an attribute means
// that variable.
//
// A method written as a value inside another method (`method () { $!x }`)
// is called with whatever its caller likes as the invocant; where that is
// no instance of the class, its attributes are those of the object the
// method around it runs on. Only such a method asks.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// The name the invocant of the method around a method written as a
	// value is found under by the code of that value. No variable of a
	// program has a space in its name.
	static let outerSelfName = "self of the method around"

	// MARK: is built

	// What the runtime is told about the named argument of the constructor.
	// `addedLate`: the attribute is declared by a body that adds to a
	// class, where one that says nothing takes the argument.
	static func coreBuild(of attribute: RakuKitSyntax.AttributeDeclaration, addedLate: Bool) -> AttributeBuild {
		switch attribute.buildMode {
		case .built?:
			return .always
		case .notBuilt?:
			return .never
		case .bound?:
			return .bound
		case nil:
			return addedLate ? .always : .byAccessor
		}
	}

	// MARK: Defaults

	// `has int $.x is default(4)`: the default of a natively typed scalar,
	// which is compiled like the value after `=`. Nil for every other
	// attribute, and where a value after `=` or a condition says more.
	static func nativeTraitDefault(of attribute: RakuKitSyntax.AttributeDeclaration) -> AttributeDefault? {
		guard attribute.variable.sigil == .scalar, attribute.type?.native != nil, attribute.traits.constraint == nil else {
			return nil
		}
		return attribute.traitDefault
	}

	// The registers the function of a default value starts with: `self`,
	// and every variable the expression declares directly with `my`
	// (`has $.a = my $x = 5`). Such a variable is the one of that name in
	// the body of the class, which the parser declared there as well: the
	// declaration in the expression gets the storage of that one, so the
	// methods of the class read what the expression assigned.
	@inline(never)
	mutating func defaultScopeRegisters(of value: AttributeDefault, at position: Int) throws -> [String: Register] {
		var placed: [String: Register] = [CodeGenerator.selfName: Register(0)]
		guard !value.hoistedVariables.isEmpty else {
			return placed
		}
		// A variable declared with `state` or `our` keeps the storage its
		// own declaration gives it.
		var lexicals: Set<String> = []
		TreeSurvey.visit(value.expression, reach: .scope) { expression in
			if case .declaration(let declaration) = expression.kind, declaration.scope == .my {
				lexicals.insert(declaration.variable.text)
			}
		}
		for name in value.hoistedVariables where lexicals.contains(name) {
			// The scope of the expression is not entered yet: the name is
			// found in the body around it.
			guard let outer = locate(name) else {
				continue
			}
			let home = try allocate(at: position)
			emitLoad(outer, into: home)
			if isBoxed(name) {
				// Kept in a cell there: the storage in the cell.
				builder.emit(.decont, home, home)
			}
			placed[name] = home
		}
		return placed
	}

	// Refuses a default value written out that the type of a scalar
	// attribute can never hold: a number or a text of another class, an
	// instance where only a type object is taken, a type object where
	// only an instance is. No object of the class could be built without
	// a value for the attribute.
	//
	// Only what is certain is refused. A role, a subset and a type the
	// body of a role is given are asked when a value is stored.
	@inline(never)
	func refuseImpossibleDefault(of attribute: RakuKitSyntax.AttributeDeclaration, scope: ScopeID, _ runtime: borrowing Runtime) throws {
		guard attribute.variable.sigil != .code, let constraint = attribute.type, constraint.arguments == nil else {
			return
		}
		// For an array or a hash the type is that of the elements, which
		// `is default` gives the value of; what stands after `=` is a
		// list of them and is judged when it is stored.
		let holdsElements = attribute.variable.sigil != .scalar
		for (written, isTrait) in [(attribute.defaultValue?.expression, false), (attribute.traitDefault?.expression, true)] {
			guard var value = written, isTrait || !holdsElements else {
				continue
			}
			if case .parentheses(let statements) = value.kind, statements.count == 1, case .expression(let only) = statements[0].kind {
				value = only
			}
			var got = TypeID.null
			var gotName = ""
			var isInstance = true
			var gotText: String? = nil
			var shown = source.text(in: value.range)
			switch value.kind {
			case .integer:
				got = .int
			case .decimal:
				got = .rat
			case .floating:
				got = .num
			case .string(let text):
				guard !text.unicodeScalars.contains(where: { $0 == "\"" || $0 == "\\" || $0.value < 0x20 }) else {
					// How such a text is shown is not worked out here.
					continue
				}
				got = .str
				shown = "\"" + text + "\""
				// The error carries the text itself as what was given.
				gotText = text
			case .typeName(let name) where name.text == "Nil":
				// `= Nil` leaves the attribute what it reads as without a
				// value; only `is default(Nil)` on a typed attribute asks
				// for a value the type does not have.
				guard isTrait else {
					continue
				}
				gotName = "Nil"
				shown = "Nil"
			case .typeName(let name):
				guard !environment.isTypeCapture(named: name.text, from: scope), let found = typeID(named: name.text, from: scope, runtime),
					!runtime.types.isSubset(found), !runtime.types.isRole(found), !runtime.isBuiltinRole(found)
				else {
					continue
				}
				got = found
				isInstance = false
				shown = name.text
			case .termName(let name) where name.text == "Nil" && isTrait:
				// `is default(Nil)` on a typed attribute: `Nil` is no
				// value of the type.
				gotName = "Nil"
				shown = "Nil"
			default:
				continue
			}
			if holdsElements && got == .null {
				// What `Nil` means for the elements is left to the store.
				continue
			}
			if gotName.isEmpty {
				gotName = runtime.types.name(of: got)
			}
			// `:_` asks nothing about the value being defined, and the
			// type is named without it.
			var expected = constraint.definedness == .any && constraint.coercionSource == nil ? constraint.name.text : constraint.text
			var fits = true
			if let native = constraint.native {
				// A text is no number and a number no text; how numbers
				// of different kinds go into a native one is left to the
				// store.
				guard got != .null, isInstance else {
					continue
				}
				switch native {
				case .int:
					fits = got != .str
					expected = "Int"
				case .num:
					fits = got != .str
					expected = "Num"
				case .str:
					fits = got == .str
					expected = "Str"
				}
			} else {
				guard !environment.isTypeCapture(named: constraint.name.text, from: scope),
					let target = typeID(named: constraint.name.text, from: scope, runtime),
					!runtime.types.isSubset(target), !runtime.types.isRole(target), !runtime.isBuiltinRole(target)
				else {
					continue
				}
				if got == .null {
					// `Nil`: the attribute keeps the value it reads as
					// without one, which only an attribute that takes
					// anything can do with `Nil` itself.
					fits = target == .mu || target == .any
				} else {
					fits = runtime.types.isSubtype(got, of: target)
					if let from = constraint.coercionSource {
						// What the coercion takes is fine as well.
						guard from.arguments == nil, from.coercionSource == nil, from.native == nil,
							let source = typeID(named: from.name.text, from: scope, runtime),
							!runtime.types.isSubset(source), !runtime.types.isRole(source), !runtime.isBuiltinRole(source)
						else {
							continue
						}
						fits = fits || runtime.types.isSubtype(got, of: source)
					} else if fits {
						switch constraint.definedness {
						case .defined?:
							fits = isInstance
						case .undefined?:
							fits = !isInstance
						case .any?, nil:
							break
						}
					}
				}
			}
			guard !fits else {
				continue
			}
			throw SyntaxError(
				.custom(
					typeName: "X::TypeCheck::Attribute::Default",
					fields: [
						SyntaxError.Field("name", .string(attribute.storageName)),
						SyntaxError.Field("operation", .string("assign")),
						SyntaxError.Field("got", gotText.map { SyntaxError.FieldValue.string($0) } ?? .type(gotName)),
						SyntaxError.Field("expected", .type(constraint.native == nil ? constraint.name.text : expected)),
					],
					message: "Can never assign default value \(gotName) (\(shown)) to attribute '\(attribute.storageName)', "
						+ "it expects: \(expected)"),
				at: value.range.lowerBound,
				in: source
			)
		}
	}

	// MARK: Hashes with keys of a type

	// `has %.h{Int}`, `has Int %.h{Str}`: tells the class, when its body
	// runs, that the hash of every new object keeps its keys as objects of
	// that type. `key` holds the key of the attribute.
	@inline(never)
	mutating func emitAttributeKeyType(
		_ attribute: RakuKitSyntax.AttributeDeclaration, _ keyType: TypeConstraint, key: Register, at position: Int, _ runtime: inout Runtime
	) throws {
		guard attribute.variable.sigil == .hash, let native = runtime.findRoutine(Runtime.attributeKeyTypeRoutineName) else {
			throw notYetImplemented("An attribute that is a hash with keys of the type '\(keyType.text)'", at: keyType.range.lowerBound)
		}
		let types = try keyTypedHashTypes(keyType, values: attribute.type, &runtime)
		let mark = nextRegister
		let window = try allocate(3, at: position)
		builder.emit(.move, window, key)
		let keys = builder.constant(typeObject: types.key)
		builder.emit(.loadConst, window.advanced(by: 1), keys)
		let values = builder.constant(typeObject: types.value)
		builder.emit(.loadConst, window.advanced(by: 2), values)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 3)
		release(to: mark)
	}

	// MARK: Roles on the container

	// `has @.a does R`: the array or the hash of every new object is one
	// of the class `Array+{R}`, made here once and given to the attribute
	// as the type it is an object of. `has $.x does R`: the same with
	// `Scalar+{R}`, the class of the container of the attribute in every
	// new object; the container reads as itself until it is given a
	// value, so a method of the role answers on it. `has &.x does R`:
	// the attribute reads, until it is given a value, as the type object
	// with the role mixed in. A natively typed attribute has nothing a
	// role could be put on. `key` holds the key of the attribute.
	@inline(never)
	mutating func emitAttributeRoles(_ attribute: RakuKitSyntax.AttributeDeclaration, key: Register, at position: Int, _ runtime: inout Runtime) throws {
		let roles = attribute.roles
		guard !roles.isEmpty, attribute.type?.native == nil else {
			return
		}
		let traits = attribute.traits
		let holdsElements = attribute.variable.sigil == .array || attribute.variable.sigil == .hash
		// The type of the elements of an array or a hash, when it is one
		// known here and written by its name alone: the roles then go on
		// `Array[T]`, which holds its elements to the type by itself.
		var elementType: TypeID? = nil
		if holdsElements, let type = attribute.type, type.arguments == nil, type.coercionSource == nil,
			!environment.isTypeCapture(named: type.name.text, from: lexicalScope), lateType(type, runtime) == nil
		{
			elementType = typeID(named: type.name.text, runtime)
		}
		guard traits.containerType == nil, traits.shape == nil, traits.keyType == nil,
			!holdsElements || attribute.type == nil || elementType != nil
		else {
			// The array or the hash is made by other means there, or
			// holds its elements to a type the mixed class does not know.
			throw notYetImplemented(
				"'does \(roles[0].text)' on the attribute \(attribute.storageName), which says more about what it is made of",
				at: roles[0].range.lowerBound)
		}
		for role in roles where role.arguments == nil && !environment.isTypeCapture(named: role.name.text, from: lexicalScope) {
			if let found = typeID(named: role.name.text, runtime), !runtime.types.isRole(found), !runtime.isBuiltinRole(found) {
				throw notComposable(role.name.text, by: "an attribute", at: role.range.lowerBound)
			}
		}
		var base = TypeID.any
		switch attribute.variable.sigil {
		case .array:
			base = .array
		case .hash:
			base = .hash
		case .scalar:
			// The roles go on the container, whatever the type of the
			// values it holds.
			base = .scalar
		case .code:
			break
		}
		// Whether the class made here is the type of the container of
		// the attribute: of its array, its hash or its `Scalar`.
		let isOnContainer = holdsElements || attribute.variable.sigil == .scalar
		if let elementType, let type = attribute.type {
			base = try runtime.parameterizedContainerType(
				base, element: elementType, definedness: CodeGenerator.descriptorDefinedness(of: type))
		}
		if holdsElements, roles.count > 1 {
			// Each `does` makes a class of its own from what the one
			// before it made, as each puts its role on the container the
			// roles before it left: `Array+{F}+{G}`.
			try emitAttributeRoleChain(roles, on: base, key: key, at: position, &runtime)
			return
		}
		let tells = isOnContainer ? Runtime.attributeContainerRoutineName : Runtime.attributeTraitsRoutineName
		guard let native = runtime.findRoutine(tells) else {
			throw notYetImplemented("An attribute declared with 'does \(roles[0].text)'", at: roles[0].range.lowerBound)
		}
		let count = roles.count
		let mark = nextRegister
		let subject = try allocate(at: position)
		let mixin = try allocate(at: position)
		let held = try allocate(count, at: position)
		let window = try allocate(max(count + 1, 3), at: position)
		let pooled = builder.constant(typeObject: base)
		builder.emit(.loadConst, subject, pooled)
		for (index, role) in roles.enumerated() {
			try emitRoleValue(role, into: held.advanced(by: index), &runtime)
			builder.emit(.decont, held.advanced(by: index), held.advanced(by: index))
		}
		builder.emit(.move, window, subject)
		for index in 0..<count {
			builder.emit(.move, window.advanced(by: index + 1), held.advanced(by: index))
		}
		setLine(position)
		builder.emitCallNative(runtime.roleIntrinsics.mixinType, window, argumentCount: count + 1)
		builder.emit(.move, mixin, window)
		for index in 0..<count {
			try emitCompositionCall(class: mixin, role: held.advanced(by: index), isDirect: true, at: position, &runtime)
		}
		builder.emit(.move, window, mixin)
		builder.emitCallNative(runtime.roleIntrinsics.finishComposedClass, window, argumentCount: 1)
		builder.emit(.move, window, key)
		if isOnContainer {
			builder.emit(.move, window.advanced(by: 1), mixin)
			builder.emitCallNative(native, window, argumentCount: 2)
		} else {
			// The constraint stays; the mixed type object is the default.
			builder.emit(.loadNil, window.advanced(by: 1))
			builder.emit(.move, window.advanced(by: 2), mixin)
			builder.emitCallNative(native, window, argumentCount: 3)
		}
		release(to: mark)
	}

	// Whether the roles of an attribute are on its `Scalar`: `has $.x
	// does R` on an attribute that is not natively typed.
	static func hasContainerRoles(_ attribute: RakuKitSyntax.AttributeDeclaration) -> Bool {
		attribute.variable.sigil == .scalar && attribute.type?.native == nil && !attribute.roles.isEmpty
	}

	// The attribute as its accessor is compiled: one with roles on its
	// `Scalar` gives the container, roles and all, as one declared `is
	// rw` does; without the container nothing could ask it for what the
	// roles brought.
	static func givingContainerRoles(_ attribute: RakuKitSyntax.AttributeDeclaration) -> RakuKitSyntax.AttributeDeclaration {
		guard hasContainerRoles(attribute), !attribute.isRW else {
			return attribute
		}
		var giving = attribute
		giving.isRW = true
		return giving
	}

	// `has @.a does F does G`: the class of the array or the hash made
	// one role at a time, each class derived from the one before it, and
	// the last one given to the attribute as the type it is an object
	// of. `key` holds the key of the attribute.
	@inline(never)
	mutating func emitAttributeRoleChain(
		_ roles: [TypeConstraint], on base: TypeID, key: Register, at position: Int, _ runtime: inout Runtime
	) throws {
		guard let native = runtime.findRoutine(Runtime.attributeContainerRoutineName) else {
			throw notYetImplemented("An attribute declared with 'does \(roles[0].text)'", at: roles[0].range.lowerBound)
		}
		let mark = nextRegister
		let subject = try allocate(at: position)
		let held = try allocate(at: position)
		let window = try allocate(2, at: position)
		let pooled = builder.constant(typeObject: base)
		builder.emit(.loadConst, subject, pooled)
		for role in roles {
			try emitRoleValue(role, into: held, &runtime)
			builder.emit(.decont, held, held)
			builder.emit(.move, window, subject)
			builder.emit(.move, window.advanced(by: 1), held)
			setLine(position)
			builder.emitCallNative(runtime.roleIntrinsics.mixinType, window, argumentCount: 2)
			// The class so far is what the next role goes on.
			builder.emit(.move, subject, window)
			try emitCompositionCall(class: subject, role: held, isDirect: true, at: position, &runtime)
			builder.emit(.move, window, subject)
			builder.emitCallNative(runtime.roleIntrinsics.finishComposedClass, window, argumentCount: 1)
		}
		builder.emit(.move, window, key)
		builder.emit(.move, window.advanced(by: 1), subject)
		builder.emitCallNative(native, window, argumentCount: 2)
		release(to: mark)
	}

	// MARK: Variables of a class

	// The variables a body declares with a dot among its own statements.
	static func classVariables(in statements: [Statement]) -> [VariableDeclaration] {
		var found: [VariableDeclaration] = []
		TreeSurvey.visit(statements, reach: .scope) { expression in
			switch expression.kind {
			case .declaration(let declaration):
				if declaration.traits.hasClassAccessor {
					found.append(declaration)
				}
			case .declarationList(let list):
				// `my ($.x, $.y)`: each variable declared with a dot
				// carries the mark in its name, and counts as one
				// declared alone; the list gives it its value.
				for element in list.elements {
					guard let variable = element.variable, variable.twigil == nil, variable.name.hasPrefix("!") else {
						continue
					}
					var traits = VariableTraits()
					traits.hasClassAccessor = true
					found.append(VariableDeclaration(scope: list.scope, variable: variable, initializer: nil, traits: traits))
				}
			default:
				break
			}
		}
		return found
	}

	// Tells the environment the variables a body declares with a dot, and
	// refuses one declared in a block or a routine of the body: the method
	// that gives it is made with the body, where the variables of that
	// block do not exist.
	//
	// `inRole`: in a role every class it goes into has its own variable,
	// which only the closure over the body gives; in a class a variable
	// declared deeper is reached through a cell (`nestedClassVariables`).
	@inline(never)
	func noteClassVariables(_ names: [String], of body: Block, inRole: Bool, at position: Int) throws {
		guard !names.isEmpty else {
			return
		}
		// The names come as written after the sigil, without the mark the
		// declared variable carries.
		let direct = Set(CodeGenerator.classVariables(in: body.statements).map { $0.variable.sigil.rawValue + $0.variable.classAccessorName })
		if inRole {
			for name in names where !direct.contains(name) {
				throw notYetImplemented(
					"A class variable with an accessor ('\(name)' declared with a dot) inside a block or a routine of a role", at: position)
			}
		}
		// `$!x` stands for the variable only where the body itself
		// declares it: a method cannot name one of another block.
		environment.noteClassVariables(names.filter { direct.contains($0) }, in: body.scope)
	}

	// The variables declared with a dot inside the blocks and routines of
	// a body, those of the classes and roles declared in it left out.
	static func nestedClassVariables(in statements: [Statement]) -> [VariableDeclaration] {
		let direct = Set(classVariables(in: statements).map { $0.variable.range.lowerBound })
		var found: [VariableDeclaration] = []
		var innerBodies: [[Statement]] = []
		TreeSurvey.visit(statements, reach: .unit) { expression in
			switch expression.kind {
			case .declaration(let declaration):
				if declaration.traits.hasClassAccessor, !direct.contains(declaration.variable.range.lowerBound) {
					found.append(declaration)
				}
			case .classDeclaration(let declaration), .anonymousClass(let declaration):
				innerBodies.append(declaration.body.statements)
			case .roleDeclaration(let declaration):
				innerBodies.append(declaration.body.statements)
			case .typeAugmentation(let augmentation):
				innerBodies.append(augmentation.body.statements)
			default:
				break
			}
		}
		guard !found.isEmpty, !innerBodies.isEmpty else {
			return found
		}
		var foreign: Set<Int> = []
		for body in innerBodies {
			TreeSurvey.visit(body, reach: .unit) { expression in
				if case .declaration(let declaration) = expression.kind, declaration.traits.hasClassAccessor {
					foreign.insert(declaration.variable.range.lowerBound)
				}
			}
		}
		return found.filter { !foreign.contains($0.variable.range.lowerBound) }
	}

	// The methods that give the variables declared with a dot inside the
	// blocks and routines of the body of a class. Such a variable exists
	// only while its block runs, and anew in every run, so the method
	// reads a cell that outlives them all: the declaration, where it
	// stands, puts the variable of that run into it. Until one has run
	// the cell holds no variable and the method gives `Any`.
	@inline(never)
	mutating func compileNestedClassVariableAccessors(
		in body: Block, _ type: TypeID, taken: inout Set<String>, _ runtime: inout Runtime
	) throws -> [(name: String, function: CompiledFunction, position: Int)] {
		var made: [(name: String, function: CompiledFunction, position: Int)] = []
		for declaration in CodeGenerator.nestedClassVariables(in: body.statements) {
			let name = declaration.variable.classAccessorName
			let position = declaration.variable.range.lowerBound
			guard !taken.contains(name) else {
				continue
			}
			taken.insert(name)
			let cell = CodeGenerator.classVariableCell(of: declaration.variable, in: type, &runtime)
			beginFunction(kind: .routine, name: name, parameterCount: 1, closureType: .method, at: position)
			var info = ParameterInfo(name: "", type: type)
			info.isInvocant = true
			info.absentType = type
			builder.declareParameter(0, info)
			builder.ignoresUnexpectedNamed = true
			builder.marks.insert(.returnsContainer)
			let result = try allocate(at: position)
			let pooled = builder.constant(rooted: cell)
			builder.emit(.loadConst, result, pooled)
			builder.emit(.decont, result, result)
			builder.emit(.ret, result)
			let code: ObjRef
			do {
				code = try builder.finish(&runtime)
			} catch {
				endFunction()
				throw error
			}
			runtime.heap.protect(.object(code))
			let function = CompiledFunction(code: code, captureNames: captureNames)
			endFunction()
			made.append((name: name, function: function, position: position))
		}
		return made
	}

	// The cell of a variable declared with a dot inside a block or a
	// routine of a class: a variable of the outermost package under a name
	// no program can write, rooted for good, one for the class and the
	// name. The method and the declaration find the same one by it.
	static func classVariableCell(of variable: Variable, in type: TypeID, _ runtime: inout Runtime) -> Value {
		runtime.globalVariable("$class variable \(type.raw) \(variable.text)")
	}

	// `my $.x` where it stands inside a block or a routine of a class:
	// the variable of this run is what the method of the class gives from
	// now on. Emits nothing for every other declaration.
	@inline(never)
	mutating func emitClassVariableCell(_ declaration: VariableDeclaration, at position: Int, _ runtime: inout Runtime) throws {
		guard let type = currentClass, runtime.types.isClass(type), let scope = innermostProgramScope,
			let location = locate(declaration.variable.text)
		else {
			return
		}
		switch environment.kind(of: scope) {
		case .some(.classBody), .some(.roleBody), .none:
			// Among the statements of the body: the method is a closure
			// over the variable itself.
			return
		default:
			break
		}
		let cell = CodeGenerator.classVariableCell(of: declaration.variable, in: type, &runtime)
		let mark = nextRegister
		let window = try allocate(2, at: position)
		emitLoad(location, into: window.advanced(by: 1))
		if isBoxed(declaration.variable.text) {
			builder.emit(.decont, window.advanced(by: 1), window.advanced(by: 1))
		}
		let pooled = builder.constant(rooted: cell)
		builder.emit(.loadConst, window, pooled)
		builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
		release(to: mark)
	}

	// The methods that give the variables a body declares with a dot, one
	// for each name no method of the body has taken. `type` is nil in the
	// body of a role.
	@inline(never)
	mutating func compileClassVariableAccessors(
		in body: Block, _ type: TypeID?, taken: inout Set<String>, _ runtime: inout Runtime
	) throws -> [(name: String, function: CompiledFunction, position: Int)] {
		var made: [(name: String, function: CompiledFunction, position: Int)] = []
		for declaration in CodeGenerator.classVariables(in: body.statements) {
			let name = declaration.variable.classAccessorName
			guard !taken.contains(name) else {
				continue
			}
			taken.insert(name)
			let position = declaration.variable.range.lowerBound
			let function = try compileClassVariableAccessor(declaration.variable, type, at: position, &runtime)
			made.append((name: name, function: function, position: position))
		}
		return made
	}

	// The method of a class that gives a variable of its body as it is:
	// the container, the array or the hash, so that the caller can assign
	// to it. It asks nothing of its invocant, which may be the type.
	@inline(never)
	mutating func compileClassVariableAccessor(_ variable: Variable, _ type: TypeID?, at position: Int, _ runtime: inout Runtime) throws -> CompiledFunction {
		beginFunction(kind: .routine, name: variable.classAccessorName, parameterCount: 1, closureType: .method, at: position)
		defer { endFunction() }
		var info = ParameterInfo(name: "", type: type ?? .mu)
		info.isInvocant = true
		info.absentType = info.type
		builder.declareParameter(0, info)
		builder.ignoresUnexpectedNamed = true
		// What the method gives is the variable, for the caller to assign
		// to.
		builder.marks.insert(.returnsContainer)
		guard let home = locate(variable.text) else {
			throw internalError("The variable '\(variable.text)' of the class has no storage", at: position)
		}
		let result = try allocate(at: position)
		emitLoad(home, into: result)
		if isBoxed(variable.text) {
			// Kept in a cell, because something binds it: what the cell
			// holds now.
			builder.emit(.decont, result, result)
		}
		builder.emit(.ret, result)
		let code = try builder.finish(&runtime)
		runtime.heap.protect(.object(code))
		return CompiledFunction(code: code, captureNames: captureNames)
	}

	// The variable `$!x` stands for where the class has no such attribute
	// and its body declares `my $.x`; nil for an attribute.
	func classVariable(for variable: Variable, _ runtime: borrowing Runtime) -> Variable? {
		guard let scope = innermostProgramScope else {
			return nil
		}
		let plain = variable.classVariable
		guard environment.isClassVariable(variable.sigil.rawValue + variable.name, from: scope) else {
			return nil
		}
		if let type = currentClass, runtime.types.attributeIndex(named: variable.name, sigil: coreSigil(variable.sigil), in: type) != nil {
			return nil
		}
		if currentClass == nil, let role = pendingRole,
			TreeSurvey.attributes(in: role.body.statements, declaring: role.attributeCount).contains(where: {
				$0.variable.name == variable.name && $0.variable.sigil == variable.sigil
			})
		{
			return nil
		}
		return plain
	}

	// `$!x` that names a variable of the class: the variable, as it is or
	// for its value. Returns false, with nothing emitted, for an
	// attribute.
	@inline(never)
	mutating func emitClassVariable(_ variable: Variable, asValue: Bool, into target: Register, _ runtime: borrowing Runtime) throws -> Bool {
		guard let plain = classVariable(for: variable, runtime), let location = locate(plain.text) else {
			return false
		}
		emitLoad(location, into: target)
		if isBoxed(plain.text) {
			builder.emit(.decont, target, target)
		}
		if asValue {
			builder.emit(.decont, target, target)
		}
		return true
	}

	// MARK: Methods written as values

	// `method () { … }` where it stands. Inside a method of a class the
	// code of the value can reach the invocant of that method, under a
	// name of its own, for the attributes it names.
	@inline(never)
	mutating func emitMethodLiteral(_ declaration: MethodDeclaration, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard let type = currentClass, !isEvaluatedText else {
			let function = try compileMethod(declaration, &runtime)
			setLine(position)
			emitClosure(function, into: target)
			return
		}
		let mark = nextRegister
		let home: Register
		if let outer = locate(CodeGenerator.selfName) {
			home = try materialize(outer, at: position)
		} else {
			// In the body of the class, outside every method, there is
			// no object: the class itself stands where the invocant of
			// the method around would, so an attribute asked of anything
			// that is no instance of the class fails as one asked of the
			// class does, instead of being read from a foreign object.
			home = try allocate(at: position)
			let pooled = builder.constant(typeObject: type)
			builder.emit(.loadConst, home, pooled)
		}
		// A scope made up for the one name, like that of a topic.
		topicScopeCount += 1
		let scope = ScopeID(-topicScopeCount)
		scopeChain.append(scope)
		variableRegisters[scope] = [CodeGenerator.outerSelfName: home]
		let function: CompiledFunction
		// Whoever holds the value calls it with what it likes in front (a
		// `Proxy` hands itself to its `FETCH`), and the attributes are
		// read from the invocant of the method around then: the invocant
		// of the value is held to no type.
		invocantTakesAnything = true
		do {
			function = try compileMethod(declaration, &runtime)
		} catch {
			invocantTakesAnything = false
			leaveScope()
			throw error
		}
		invocantTakesAnything = false
		setLine(position)
		// The closure is made while the name still has its register.
		emitClosure(function, into: target)
		leaveScope()
		release(to: mark)
	}

	// In a method written as a value inside a method of a class: replaces
	// the invocant in `register` by that of the method around when it is
	// no instance of the class. Emits nothing anywhere else.
	@inline(never)
	mutating func emitAttributeOwner(_ register: Register, at position: Int, _ runtime: borrowing Runtime) throws {
		guard let type = currentClass, !enclosing.isEmpty, let outer = locate(CodeGenerator.outerSelfName),
			let native = runtime.findRoutine(Runtime.attributeInvocantRoutineName)
		else {
			return
		}
		let mark = nextRegister
		let window = try allocate(3, at: position)
		builder.emit(.move, window, register)
		emitLoad(outer, into: window.advanced(by: 1))
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, window.advanced(by: 2), pooled)
		builder.emitCallNative(native, window, argumentCount: 3)
		builder.emit(.move, register, window)
		release(to: mark)
	}
}
