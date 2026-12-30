// The code generator: the traits a program gives its declarations.
//
// A trait the language does not know (`is foo`) is a call of the routine
// `trait_mod:<is>` in sight, with the object being declared and the word
// of the trait as a named argument. The call is made by the code of the
// scope the declaration stands in, when the declaration comes to life: a
// routine once every routine of its scope exists, an attribute when its
// class is built, right before it gets its accessor. A declaration without
// such a trait costs nothing here.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// The name the routines that judge a trait are found under.
	static let traitModifierName = "&trait_mod:<is>"

	// What a report of an unknown trait lists as the traits the language
	// has, by the kind of declaration.
	// The lists are those the parser reports with (`LanguageTraits`), so
	// that a report made while the program runs shows the same one.
	static var routineTraitWords: String { LanguageTraits.of(.routine).listed }
	static var attributeTraitWords: String { LanguageTraits.of(.attribute).listed }

	// The traits of the language that only add a method that tells of
	// them, with the name of that method.
	static let tellingTraits: [String: String] = [
		"hidden-from-USAGE": "is-hidden-from-USAGE",
		"implementation-detail": "is-implementation-detail",
		"nodal": "nodal",
	]

	// The calls of `trait_mod:<is>` for the traits of one declaration, in
	// the order they are written. `object` holds what is being declared,
	// without a container; `declaring` and `expecting` are what a report
	// says when no candidate takes a trait.
	@inline(never)
	mutating func emitProgramTraits(
		_ traits: [CustomTrait], on object: Register, declaring: String, expecting: String, _ runtime: inout Runtime
	) throws {
		for trait in traits {
			let position = trait.range.lowerBound
			if trait.namesType {
				try emitTypeTrait(trait, on: object, declaring: declaring, expecting: expecting, &runtime)
				continue
			}
			guard let routine = locate(CodeGenerator.traitModifierName) else {
				throw SyntaxError(
					.custom(
						typeName: "X::Comp::Trait::Unknown",
						fields: [
							SyntaxError.Field("type", .string("is")),
							SyntaxError.Field("subtype", .string(trait.name.text)),
							SyntaxError.Field("declaring", .string(declaring)),
							SyntaxError.Field("highexpect", .string(expecting)),
						],
						message: "Can't use unknown trait 'is' -> '\(trait.name.text)' in \(declaring) declaration."
					),
					at: position,
					in: source
				)
			}
			guard let check = runtime.findRoutine(Runtime.traitCheckRoutineName) else {
				throw notYetImplemented("The trait '\(trait.name.text)' of the program", at: position)
			}
			let mark = nextRegister
			// The call: the routine, the object, the value of the trait.
			// Behind it the arguments of the check that runs first.
			let window = try allocate(9, at: position)
			let value = window.advanced(by: 2)
			emitLoad(routine, into: window)
			builder.emit(.decont, window, window)
			builder.emit(.move, window.advanced(by: 1), object)
			if let argument = trait.argument {
				try emitExpression(argument, into: value, &runtime)
				builder.emit(.decont, value, value)
			} else {
				builder.emitLoadBool(value, true)
			}
			let checked = window.advanced(by: 3)
			builder.emit(.move, checked, window)
			builder.emit(.move, checked.advanced(by: 1), object)
			builder.emit(.loadConst, checked.advanced(by: 2), builder.constant(string: trait.name.text))
			builder.emit(.move, checked.advanced(by: 3), value)
			builder.emit(.loadConst, checked.advanced(by: 4), builder.constant(string: declaring))
			builder.emit(.loadConst, checked.advanced(by: 5), builder.constant(string: expecting))
			setLine(position)
			builder.emitCallNative(check, checked, argumentCount: 6)
			let site = builder.constant(callSite: [.positional, .named(runtime.symbols.intern(trait.name.text))], callee: .value)
			builder.emitCallWith(window, argumentCount: 2, callSite: site)
			release(to: mark)
		}
	}

	// A trait whose word names a type (`is description('x')`, with a role
	// `description` in sight): the routine `trait_mod:<is>` is called with
	// the object, the type and, when one is written, the value behind the
	// word, all by position. When no candidate takes them and the type is
	// a role, the role is mixed into the object, with the value for its
	// attribute. The runtime tells which of the two it is.
	@inline(never)
	mutating func emitTypeTrait(
		_ trait: CustomTrait, on object: Register, declaring: String, expecting: String, _ runtime: inout Runtime
	) throws {
		let position = trait.range.lowerBound
		guard let check = runtime.findRoutine(Runtime.typeTraitCheckRoutineName) else {
			throw notYetImplemented("The trait '\(trait.name.text)' of the program", at: position)
		}
		let named = Expr(kind: .typeName(trait.name), range: trait.nameRange)
		let mark = nextRegister
		// Below the windows of the calls, which a called routine reuses.
		let subject = try allocate(at: position)
		// The call: the routine, the object, the type, the value. Behind
		// it the arguments of the check that runs first.
		let window = try allocate(11, at: position)
		let type = window.advanced(by: 2)
		let value = window.advanced(by: 3)
		if let routine = locate(CodeGenerator.traitModifierName) {
			emitLoad(routine, into: window)
			builder.emit(.decont, window, window)
		} else {
			// No routine in sight: only the role can take the trait.
			builder.emitLoadBool(window, false)
		}
		builder.emit(.move, window.advanced(by: 1), object)
		try emitValue(named, into: type, &runtime)
		builder.emit(.decont, type, type)
		if let argument = trait.argument {
			try emitExpression(argument, into: value, &runtime)
			builder.emit(.decont, value, value)
		} else {
			builder.emitLoadBool(value, true)
		}
		let checked = window.advanced(by: 4)
		builder.emit(.move, checked, window)
		builder.emit(.move, checked.advanced(by: 1), object)
		builder.emit(.move, checked.advanced(by: 2), type)
		builder.emit(.move, checked.advanced(by: 3), value)
		builder.emitLoadBool(checked.advanced(by: 4), trait.argument != nil)
		builder.emit(.loadConst, checked.advanced(by: 5), builder.constant(string: declaring))
		builder.emit(.loadConst, checked.advanced(by: 6), builder.constant(string: expecting))
		setLine(position)
		builder.emitCallNative(check, checked, argumentCount: 7)
		let mixes = builder.newLabel()
		let done = builder.newLabel()
		builder.emitJump(.jumpIfFalse, checked, to: mixes)
		let shape: [CallSiteArgument] = trait.argument != nil ? [.positional, .positional, .positional] : [.positional, .positional]
		let site = builder.constant(callSite: shape, callee: .value)
		builder.emitCallWith(window, argumentCount: shape.count, callSite: site)
		builder.emitJump(to: done)
		builder.bind(mixes)
		builder.emit(.move, subject, object)
		try emitRoleMixin(into: subject, roles: [named], initial: trait.argument, inPlace: true, at: position, &runtime)
		builder.bind(done)
		release(to: mark)
	}

	// `enum E does R <a b>`: the type of the values composes each role
	// when the scope is entered, after the roles of the scope have their
	// bodies. The role is not asked for by a class declaration, so the
	// type passes for the role without listing it among its own. A type
	// that has composed the role is left alone by the runtime, which
	// makes entering the scope again cost one call.
	@inline(never)
	mutating func emitEnumRoles(_ enums: [EnumDeclaration], _ runtime: inout Runtime) throws {
		for declaration in enums where !declaration.roles.isEmpty {
			guard let type = enumTypes[declaration.nameRange.lowerBound] else {
				throw internalError("The enumeration '\(declaration.name.text)' is not declared", at: declaration.nameRange.lowerBound)
			}
			for role in declaration.roles {
				try emitComposition(of: role, into: type, isDirect: false, &runtime)
			}
		}
	}

	// `my E $x = 1` with an enumeration of the unit: a number written
	// out is never a value of the enumeration, which is known before the
	// program runs. Anything computed fails when it is assigned.
	@inline(never)
	func refuseNumberLiteral(forEnumerationOf declaration: VariableDeclaration, _ runtime: borrowing Runtime) throws {
		guard !unitEnumKeys.isEmpty, let type = declaration.type, declaration.variable.sigil == .scalar,
			type.native == nil, type.arguments == nil, type.coercionSource == nil, type.definedness == nil,
			case .assign(let value)? = declaration.initializer,
			let found = typeID(named: type.name.text, runtime), unitEnumKeys[found.raw] != nil
		else {
			return
		}
		let literalType: String
		switch value.kind {
		case .integer:
			literalType = "Int"
		case .decimal:
			literalType = "Rat"
		case .floating:
			literalType = "Num"
		default:
			return
		}
		let text = source.text(in: value.range)
		let shown = type.name.text
		let variable = declaration.variable.text
		var message = "Cannot assign a literal of type \(literalType) (\(text)) to a variable (\(variable)) of type \(shown). "
		message += "You can declare the variable to be of type \(literalType), or try to coerce the value with "
		message += "\(text).\(shown) or \(shown)(\(text))."
		throw SyntaxError(
			.custom(
				typeName: "X::Syntax::Number::LiteralType",
				fields: [
					SyntaxError.Field("varname", .string(variable)),
					SyntaxError.Field("vartype", .type(shown)),
					SyntaxError.Field("value", .number(text)),
					SyntaxError.Field("valuetype", .string(literalType)),
					SyntaxError.Field("suggestiontype", .string(literalType)),
				],
				message: message
			),
			at: value.range.lowerBound,
			in: source
		)
	}

	// The marks of the traits of the language that only have to be found
	// again on a routine (`is hidden-from-USAGE`).
	@inline(never)
	mutating func emitTellingTraits(_ traits: [CustomTrait], on object: Register, _ runtime: inout Runtime) throws {
		for trait in traits {
			guard let method = CodeGenerator.tellingTraits[trait.name.text] else {
				continue
			}
			let position = trait.range.lowerBound
			guard let native = runtime.findRoutine(Runtime.routineTraitRoutineName) else {
				continue
			}
			let mark = nextRegister
			let window = try allocate(3, at: position)
			builder.emit(.move, window, object)
			builder.emit(.loadConst, window.advanced(by: 1), builder.constant(string: trait.name.text))
			builder.emit(.loadConst, window.advanced(by: 2), builder.constant(string: method))
			builder.emitCallNative(native, window, argumentCount: 3)
			release(to: mark)
		}
	}

	// A regex written as a value: the `Regex` the program holds knows the
	// topic and the `$/` of the place it is written at, which is what it
	// matches against when it is asked for its truth. The units of the
	// core library hand their regexes to routines that match them and
	// never ask.
	@inline(never)
	mutating func emitRegexValue(_ literal: RegexLiteral, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		try emitRegexLiteral(literal, at: position, into: target, &runtime)
		guard !extendsCoreTypes, let native = runtime.findRoutine(Runtime.regexContextRoutineName),
			let topic = locate("$_"), let slash = locate("$/")
		else {
			return
		}
		let mark = nextRegister
		let window = try allocate(3, at: position)
		builder.emit(.move, window, target)
		emitLoad(topic, into: window.advanced(by: 1))
		emitLoad(slash, into: window.advanced(by: 2))
		builder.emitCallNative(native, window, argumentCount: 3)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// MARK: Variables

	static var variableTraitWords: String { LanguageTraits.of(.variable).listed }

	// The traits of the program on a variable, where its declaration
	// stands and in front of what the declaration assigns: an object that
	// stands for the variable is made, with its name, the word it is
	// declared with and the variable itself, and the traits are called
	// with it.
	@inline(never)
	mutating func emitVariableTraits(
		_ variable: Variable, scope: DeclarationScope, _ traits: [CustomTrait], at position: Int, _ runtime: inout Runtime
	) throws {
		guard !traits.isEmpty else {
			return
		}
		guard let make = runtime.findRoutine(Runtime.traitVariableRoutineName) else {
			throw notYetImplemented("Traits of the program on a variable", at: position)
		}
		let word = scope.rawValue
		let mark = nextRegister
		// Below the windows of the calls, which a called routine reuses.
		let object = try allocate(at: position)
		let window = try allocate(3, at: position)
		// A variable declared with a dot after its sigil (`my $.x`) goes
		// by the name it was written with, not by the one it is kept
		// under.
		var shown = variable.text
		if variable.twigil == nil, variable.name.hasPrefix("!") {
			shown = variable.sigil.rawValue + "." + variable.classAccessorName
		}
		builder.emit(.loadConst, window, builder.constant(string: shown))
		builder.emit(.loadConst, window.advanced(by: 1), builder.constant(string: word))
		try emitExpression(Expr(kind: .variable(variable), range: variable.range), into: window.advanced(by: 2), &runtime)
		setLine(position)
		builder.emitCallNative(make, window, argumentCount: 3)
		builder.emit(.move, object, window)
		try emitProgramTraits(traits, on: object, declaring: " variable", expecting: CodeGenerator.variableTraitWords, &runtime)
		release(to: mark)
	}

	// `is dynamic`, and a declaration `use dynamic-scope` covers: the
	// storage of the variable, made at the entry of its scope, is told
	// that it belongs to a dynamic variable, which is what `.VAR.dynamic`
	// asks; an array and a hash hand the word on to their elements.
	// `register` holds the variable, or its cell when `isBoxed`. A
	// variable of a native type has no container to tell.
	@inline(never)
	mutating func emitDynamicMark(
		of name: String, in register: Register, isBoxed: Bool, type: TypeConstraint?, at position: Int, _ runtime: inout Runtime
	) throws {
		if type?.native != nil {
			throw SyntaxError(
				.custom(
					typeName: "X::Comp::Trait::NotOnNative",
					fields: [SyntaxError.Field("type", .string("is")), SyntaxError.Field("subtype", .string("dynamic"))],
					message: "Can't use trait 'is dynamic' on a native."
				),
				at: position,
				in: source
			)
		}
		guard let native = runtime.findRoutine(Runtime.dynamicVariableRoutineName) else {
			return
		}
		let mark = nextRegister
		let window = try allocate(at: position)
		if isBoxed {
			builder.emit(.decont, window, register)
		} else {
			builder.emit(.move, window, register)
		}
		builder.emitCallNative(native, window, argumentCount: 1)
		release(to: mark)
	}

	// The same for the variables of a list: every variable gets the
	// traits written on it and then those written after the list.
	@inline(never)
	mutating func emitVariableTraits(of list: VariableListDeclaration, at position: Int, _ runtime: inout Runtime) throws {
		for element in list.elements {
			let traits = element.customTraits + list.traits.customTraits
			guard !traits.isEmpty else {
				continue
			}
			guard let variable = element.variable else {
				try refuseCustomTraits(traits, on: "a variable without a name")
				continue
			}
			try emitVariableTraits(variable, scope: list.scope, traits, at: position, &runtime)
		}
	}

	// MARK: Parameters

	static var parameterTraitWords: String { LanguageTraits.of(.parameter).listed }

	// A signature without the traits of the program on its parameters:
	// what is compiled when those traits are called from outside, once
	// the routine exists (`emitParameterTraits`).
	static func withoutParameterTraits(_ signature: Signature?) -> Signature? {
		guard var stripped = signature, stripped.parameters.contains(where: { !$0.customTraits.isEmpty }) else {
			return signature
		}
		var index = 0
		while index < stripped.parameters.count {
			stripped.parameters[index].customTraits = []
			index += 1
		}
		return stripped
	}

	// A signature in which every parameter has, of the traits that say
	// how it holds its argument, the one that counts: `rw` over `copy`,
	// `readonly` and `raw`; `raw` over `copy`; `copy` over `readonly`. The
	// order they are written in means nothing.
	static func settlingParameterTraits(_ signature: Signature?) -> Signature? {
		guard var settled = signature else {
			return nil
		}
		var changed = false
		var index = 0
		while index < settled.parameters.count {
			let traits = settled.parameters[index].traits
			var kept = traits
			if traits.count > 1 {
				if traits.contains(.rw) {
					kept.removeAll { $0 == .copy || $0 == .readonly || $0 == .raw }
				} else if traits.contains(.raw) {
					kept.removeAll { $0 == .copy }
				} else if traits.contains(.copy) {
					kept.removeAll { $0 == .readonly }
				}
			}
			if kept.count != traits.count {
				settled.parameters[index].traits = kept
				changed = true
			}
			index += 1
		}
		return changed ? settled : signature
	}

	// `is default(…)` on a variable where it can never work: on a
	// variable of a native type, and with a literal the type of the
	// variable does not take.
	@inline(never)
	func checkDefaultTrait(_ value: Expr, of declaration: VariableDeclaration, _ runtime: borrowing Runtime) throws {
		guard let type = declaration.type else {
			return
		}
		if type.native != nil {
			throw SyntaxError(
				.custom(
					typeName: "X::Comp::Trait::NotOnNative",
					fields: [SyntaxError.Field("type", .string("is")), SyntaxError.Field("subtype", .string("default"))],
					message: "Can't use trait 'is default' on a native."
				),
				at: value.range.lowerBound,
				in: source
			)
		}
		// The value is written between parentheses and arrives with them.
		var written = value
		while case .parentheses(let statements) = written.kind, statements.count == 1,
			case .expression(let inner) = statements[0].kind
		{
			written = inner
		}
		// Only what is certain is refused: a text and `Nil`, against a
		// class. A role, a subset and a type that coerces are asked when
		// a value is stored. For an array and a hash the type is that
		// of the elements, which the default is the value of.
		let sigil = declaration.variable.sigil
		guard sigil != .code, type.arguments == nil, type.coercionSource == nil,
			let wanted = typeID(named: type.name.text, runtime), !runtime.types.isSubset(wanted), !runtime.types.isRole(wanted),
			!runtime.isBuiltinRole(wanted)
		else {
			return
		}
		let got: TypeID
		let field: SyntaxError.FieldValue
		let shown: String
		switch written.kind {
		case .string(let text):
			got = .str
			field = .string(text)
			shown = text
		case .typeName(let name) where name.text == "Nil", .termName(let name) where name.text == "Nil":
			got = .nilType
			field = .type("Nil")
			shown = "Nil"
		default:
			return
		}
		guard !runtime.types.isSubtype(got, of: wanted) else {
			return
		}
		var expected = type.name.text
		if sigil == .array {
			expected = "Array[\(expected)]"
		} else if sigil == .hash {
			expected = "Hash[\(expected)]"
		}
		throw SyntaxError(
			.custom(
				typeName: "X::Parameter::Default::TypeCheck",
				fields: [
					SyntaxError.Field("what", .string("variable")), SyntaxError.Field("got", field),
					SyntaxError.Field("expected", .type(expected)),
				],
				message: "Default value '\(shown)' will never bind to a variable of type \(expected)"
			),
			at: value.range.lowerBound,
			in: source
		)
	}

	// `is default(…)` on a variable of a native type that is an array or
	// a hash: refused where the scope of the variable is entered, in
	// front of the storage, which for some of these cannot be made.
	@inline(never)
	func refuseNativeDefault(at position: Int) throws {
		throw SyntaxError(
			.custom(
				typeName: "X::Comp::Trait::NotOnNative",
				fields: [SyntaxError.Field("type", .string("is")), SyntaxError.Field("subtype", .string("default"))],
				message: "Can't use trait 'is default' on a native."
			),
			at: position,
			in: source
		)
	}

	static func hasParameterTraits(_ signature: Signature?) -> Bool {
		signature?.parameters.contains(where: { !$0.customTraits.isEmpty }) ?? false
	}

	// The traits of the program on the parameters of a routine, in the
	// order the parameters are written and in front of the traits of the
	// routine itself. The object of a parameter is the one the signature
	// of the routine gives (`.signature.params`); `skipped` is the number
	// of parameters the signature has in front of the written ones, which
	// is the invocant of a method.
	@inline(never)
	mutating func emitParameterTraits(_ signature: Signature?, of routine: Register, skipped: Int, _ runtime: inout Runtime) throws {
		guard let signature, CodeGenerator.hasParameterTraits(signature) else {
			return
		}
		for (index, parameter) in signature.parameters.enumerated() where !parameter.customTraits.isEmpty {
			let position = parameter.customTraits[0].range.lowerBound
			let mark = nextRegister
			let object = try allocate(at: position)
			let window = try allocate(2, at: position)
			builder.emit(.move, window, routine)
			setLine(position)
			builder.emitCallMethod(builder.constant(symbol: runtime.symbols.intern("signature")), window, argumentCount: 1)
			builder.emitCallMethod(builder.constant(symbol: runtime.symbols.intern("params")), window, argumentCount: 1)
			builder.emitLoadInt(window.advanced(by: 1), Int64(index + skipped))
			builder.emitCallMethod(builder.constant(symbol: runtime.symbols.intern("AT-POS")), window, argumentCount: 2)
			builder.emit(.move, object, window)
			builder.emit(.decont, object, object)
			try emitProgramTraits(
				parameter.customTraits, on: object, declaring: "a parameter", expecting: CodeGenerator.parameterTraitWords, &runtime)
			release(to: mark)
		}
	}

	// Tells whether a routine or a method has traits that are given to it
	// once it exists: traits of the program on it or on a parameter, and
	// traits of the language that add a method. The arguments are the
	// fields of its declaration.
	static func hasLateTraits(custom: [CustomTrait], builtin: [CustomTrait], signature: Signature?) -> Bool {
		!custom.isEmpty || builtin.contains { tellingTraits[$0.name.text] != nil } || hasParameterTraits(signature)
	}

	// The traits of the language a routine of a program tells of by a
	// method although the parser hands them over as marks, with the name
	// of that method: `is pure` and `is default`.
	func markedTellingTraits(_ declaration: RoutineDeclaration) -> [(word: String, method: String)] {
		guard !extendsCoreTypes else {
			return []
		}
		var telling: [(word: String, method: String)] = []
		if declaration.traits.contains(.pure) {
			telling.append((word: "pure", method: "is-pure"))
		}
		if declaration.isDefault {
			telling.append((word: "default", method: "default"))
		}
		return telling
	}

	// Tells whether a routine has anything `emitRoutineTraits` gives it.
	func routineHasLateTraits(_ declaration: RoutineDeclaration) -> Bool {
		CodeGenerator.hasLateTraits(custom: declaration.customTraits, builtin: declaration.builtinTraits, signature: declaration.signature)
			|| !markedTellingTraits(declaration).isEmpty || (declaration.deprecation != nil && !extendsCoreTypes)
	}

	// The traits of a routine, see `emitProgramTraits`. `object` holds
	// the routine itself: of a `multi`, the candidate.
	@inline(never)
	mutating func emitRoutineTraits(_ declaration: RoutineDeclaration, on object: Register, _ runtime: inout Runtime) throws {
		try emitParameterTraits(declaration.signature, of: object, skipped: 0, &runtime)
		if let native = runtime.findRoutine(Runtime.routineTraitRoutineName) {
			for telling in markedTellingTraits(declaration) {
				let position = declaration.body.range.lowerBound
				let mark = nextRegister
				let window = try allocate(3, at: position)
				builder.emit(.move, window, object)
				builder.emit(.loadConst, window.advanced(by: 1), builder.constant(string: telling.word))
				builder.emit(.loadConst, window.advanced(by: 2), builder.constant(string: telling.method))
				builder.emitCallNative(native, window, argumentCount: 3)
				release(to: mark)
			}
		}
		try emitTellingTraits(declaration.builtinTraits, on: object, &runtime)
		if let deprecation = declaration.deprecation, !extendsCoreTypes {
			try emitDeprecationMark(deprecation, on: object, &runtime)
		}
		try emitProgramTraits(
			declaration.customTraits, on: object, declaring: "sub", expecting: CodeGenerator.routineTraitWords, &runtime)
	}

	// `is DEPRECATED` on a routine of a program, apart from the note each
	// call leaves: the routine tells what to use instead through a method
	// `DEPRECATED`, and is of a type named after the trait. Behind the
	// marks of the other traits of the language, because the type made
	// here belongs to this one routine, with its text, and no other mark
	// may be built on it by name.
	@inline(never)
	mutating func emitDeprecationMark(_ deprecation: DeprecationTrait, on object: Register, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.routineTraitRoutineName) else {
			return
		}
		let position = deprecation.range.lowerBound
		let mark = nextRegister
		let window = try allocate(4, at: position)
		builder.emit(.move, window, object)
		builder.emit(.loadConst, window.advanced(by: 1), builder.constant(string: "DEPRECATED"))
		builder.emit(.loadConst, window.advanced(by: 2), builder.constant(string: "DEPRECATED"))
		if let replacement = deprecation.replacement {
			try emitExpression(replacement, into: window.advanced(by: 3), &runtime)
			builder.emit(.decont, window.advanced(by: 3), window.advanced(by: 3))
		} else {
			builder.emit(.loadConst, window.advanced(by: 3), builder.constant(string: Runtime.deprecationWithoutAdvice))
		}
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 4)
		release(to: mark)
	}

	// The same for a method.
	@inline(never)
	mutating func emitMethodTraits(_ declaration: MethodDeclaration, on object: Register, _ runtime: inout Runtime) throws {
		try emitParameterTraits(declaration.signature, of: object, skipped: 1, &runtime)
		try emitTellingTraits(declaration.builtinTraits, on: object, &runtime)
		try emitProgramTraits(
			declaration.customTraits,
			on: object,
			declaring: declaration.keyword.rawValue,
			expecting: CodeGenerator.routineTraitWords,
			&runtime
		)
	}

	// A method with traits of that kind: the closure is kept in a
	// register of its own, given to the class, and then to the traits.
	@inline(never)
	mutating func emitMethodWithTraits(
		_ declaration: MethodDeclaration,
		_ function: CompiledFunction,
		_ native: NativeID,
		_ type: TypeID?,
		name: String,
		at position: Int,
		_ runtime: inout Runtime
	) throws {
		let mark = nextRegister
		let kept = try allocate(at: position)
		emitClosure(function, into: kept)
		let window = try allocate(3, at: position)
		try emitClassObject(type, into: window, at: position)
		builder.emit(.loadConst, window.advanced(by: 1), builder.constant(string: name))
		builder.emit(.move, window.advanced(by: 2), kept)
		builder.emitCallNative(native, window, argumentCount: 3)
		try emitMethodTraits(declaration, on: kept, &runtime)
		release(to: mark)
	}

	// An attribute with traits of the program, in a class: the object
	// that stands for the attribute is made, the traits are called with
	// it, the accessor is picked by what the object says then (a trait
	// may have called `set_rw`), and the object is told that the accessor
	// is there (`apply_handles`), with the class.
	//
	// `accessors` are the accessor as declared and, for a scalar, the
	// one of the other kind; nil when the attribute has no accessor or
	// the class declares a method under the name.
	@inline(never)
	mutating func emitAttributeTraits(
		_ attribute: RakuKitSyntax.AttributeDeclaration,
		_ type: TypeID,
		_ index: Int,
		accessors: (value: CompiledFunction, container: CompiledFunction)?,
		_ runtime: inout Runtime
	) throws {
		let position = attribute.variable.range.lowerBound
		guard let make = runtime.findRoutine(Runtime.attributeObjectRoutineName),
			let choose = runtime.findRoutine(Runtime.accessorChoiceRoutineName)
		else {
			throw notYetImplemented("Traits of the program on an attribute", at: position)
		}
		let mark = nextRegister
		let object = try allocate(at: position)
		let window = try allocate(3, at: position)
		try emitClassObject(type, into: window, at: position)
		builder.emitLoadInt(window.advanced(by: 1), Int64(index))
		builder.emitLoadBool(window.advanced(by: 2), attribute.isRW)
		setLine(position)
		builder.emitCallNative(make, window, argumentCount: 3)
		builder.emit(.move, object, window)
		try emitProgramTraits(
			attribute.traits.customTraits, on: object, declaring: "an attribute", expecting: CodeGenerator.attributeTraitWords, &runtime)
		if let accessors {
			let chosen = try allocate(3, at: position)
			builder.emit(.move, chosen, object)
			emitClosure(accessors.value, into: chosen.advanced(by: 1))
			emitClosure(accessors.container, into: chosen.advanced(by: 2))
			builder.emitCallNative(choose, chosen, argumentCount: 3)
			try emitClassObject(type, into: window, at: position)
			builder.emit(.loadConst, window.advanced(by: 1), builder.constant(string: attribute.variable.name))
			builder.emit(.move, window.advanced(by: 2), chosen)
			setLine(position)
			builder.emitCallNative(runtime.classIntrinsics.addMethod, window, argumentCount: 3)
		}
		// The object hears of its class once the accessor is there.
		builder.emit(.move, window, object)
		try emitClassObject(type, into: window.advanced(by: 1), at: position)
		let name = builder.constant(symbol: runtime.symbols.intern("apply_handles"))
		setLine(position)
		builder.emitCallMethod(name, window, argumentCount: 2)
		release(to: mark)
	}
}
