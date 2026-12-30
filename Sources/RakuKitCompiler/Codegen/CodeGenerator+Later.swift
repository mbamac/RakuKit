// The code generator: constructs that came after the first ones and are
// kept out of `emitExpression`, each in a function of its own, so that the
// frame of that function, which every nested expression passes through,
// does not grow with them.
//
// Method calls that assign (`.=`), declarations of several variables and of
// variables without a name, `state` variables and `is default`, argument
// lists as values, types narrowed by `:D` and `:U`, lookups in `CORE::`,
// enumerations, `m//`, `CALLER::` written several times, code written with
// a Whatever star, classes without a name, `do`, `andthen` and its
// relatives, the method `EVAL`, and the check of a return type.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// The name the invocant of `.=` is found under while its method call
	// is generated. No variable of a program has a space in its name.
	static let assignmentInvocantName = " invocant"

	// The name a routine keeps the context of its caller under for the
	// blocks nested in it; see `emitCallerChain`.
	static let callerChainName = "caller chain context"

	// The operators that go on to their next operand by whether the value
	// so far is defined.
	static let definednessOperators: Set<String> = ["andthen", "notandthen", "orelse"]

	// MARK: Dispatch

	@inline(never)
	mutating func emitLaterExpression(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		switch expression.kind {
		case .methodCallAssignment(let call):
			try emitMethodCallAssignment(call, at: position, into: target, &runtime)
		case .declarationList(let list):
			try emitVariableTraits(of: list, at: position, &runtime)
			try emitDeclarationList(list, at: position, into: target, &runtime)
		case .anonymousVariable(let declaration):
			try emitAnonymousVariable(declaration, at: position, into: target, &runtime)
		case .capture(let arguments):
			guard let native = runtime.findRoutine(Runtime.captureRoutineName) else {
				throw notYetImplemented("Captures", at: position)
			}
			// The routine gets the arguments as a call would pass them,
			// flattened ones included, and keeps them.
			try emitCall(.native(native), arguments, at: position, into: target, &runtime)
		case .definiteType(let constraint):
			try emitDefiniteType(constraint, at: position, into: target, &runtime)
		case .coercionType(let constraint):
			try emitCoercionTypeTerm(constraint, at: position, into: target, &runtime)
		case .enumDeclaration(let declaration):
			// The values of the keys were given at the entry of the scope;
			// where the declaration stands, with a name or without, it
			// is a map from each key to what its value holds. The type
			// is what the name stands for.
			guard let type = enumTypes[declaration.nameRange.lowerBound] else {
				throw notYetImplemented("An enumeration declared in code that runs while the program is read", at: position)
			}
			guard let native = runtime.findRoutine(Runtime.enumerationMapRoutineName) else {
				throw internalError("The runtime cannot list an enumeration", at: position)
			}
			let pooled = builder.constant(typeObject: type)
			builder.emit(.loadConst, target, pooled)
			builder.emitCallNative(native, target, argumentCount: 1)
		case .match(let literal):
			try emitMatch(literal, at: position, into: target, &runtime)
		case .whateverCode(let code):
			let function = try compileWhateverCode(code, at: position, &runtime)
			setLine(position)
			emitClosure(function, into: target)
		case .whateverParameter(let index):
			// The arguments of the function made for the expression lie
			// in its first registers, as they were passed.
			builder.emit(.move, target, Register(index))
		case .anonymousClass(let declaration):
			try emitClassDeclaration(declaration, into: target, &runtime)
		case .typeAugmentation(let augmentation):
			try emitTypeAugmentation(augmentation, into: target, &runtime)
		case .alsoTrait, .attributeGroup:
			emitDeclarationPlace(into: target)
		case .localized(let localized):
			try emitLocalized(localized, at: position, into: target, &runtime)
		case .constantDeclaration(let declaration):
			try emitConstantDeclaration(declaration, at: position, into: target, &runtime)
		case .phaser(let phaser):
			emitPhaserTerm(phaser, into: target)
		case .signatureBinding(let binding):
			try emitSignatureBinding(binding, at: position, into: target, &runtime)
		case .signatureLiteral(let literal):
			try emitSignatureLiteral(literal, at: position, into: target, &runtime)
		case .imaginary(let literal):
			try emitImaginary(literal, range: expression.range, into: target, &runtime)
		case .dimensionSubscript:
			try emitDimensionSubscript(expression, .element, into: target, &runtime)
		case .stub(let kind):
			try emitStub(kind, at: position, into: target, &runtime)
		case .stubWithMessage(let kind, let message):
			try emitStubWithMessage(kind, message, at: position, into: target, &runtime)
		default:
			throw internalError("Not an expression of this kind", at: position)
		}
	}

	// The three terms that stand for code still to be written. Each makes
	// the exception that says so; `!!!` throws it, `...` fails with it
	// (returned as a failure from the routine around, thrown where there
	// is none), and `???` warns with its text and goes on.
	@inline(never)
	mutating func emitStub(_ kind: StubKind, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard let maker = runtime.findRoutine(Runtime.stubExceptionRoutineName) else {
			throw notYetImplemented("The term '\(kind.rawValue)'", at: position)
		}
		setLine(position)
		let mark = nextRegister
		let window = try allocate(2, at: position)
		switch kind {
		case .warn:
			guard let warn = runtime.findRoutine("warn") else {
				throw notYetImplemented("The term '\(kind.rawValue)'", at: position)
			}
			let text = builder.constant(string: "Stub code executed")
			builder.emit(.loadConst, window, text)
			builder.emitCallNative(warn, window, argumentCount: 1)
			// What a warning that was let go on answers with.
			builder.emitLoadInt(target, 0)
			release(to: mark)
		case .die:
			guard let die = runtime.findRoutine("die") else {
				throw notYetImplemented("The term '\(kind.rawValue)'", at: position)
			}
			builder.emitCallNative(maker, window, argumentCount: 0)
			builder.emitCallNative(die, window, argumentCount: 1)
			builder.emit(.move, target, window)
			release(to: mark)
		case .fail:
			guard let die = runtime.findRoutine("die") else {
				throw notYetImplemented("The term '\(kind.rawValue)'", at: position)
			}
			builder.emitCallNative(maker, window, argumentCount: 0)
			let inRoutine = functionKind == .routine || (functionKind != .unit && isNestedInRoutine())
				|| (isEvaluatedText && locateRoutineVariable(CodeGenerator.returnTokenName) != nil)
			guard inRoutine, let failure = runtime.findRoutine(Runtime.failRoutineName) else {
				builder.emitCallNative(die, window, argumentCount: 1)
				builder.emit(.move, target, window)
				release(to: mark)
				return
			}
			builder.emitLoadInt(window.advanced(by: 1), Int64(source.line(at: position)))
			builder.emitCallNative(failure, window, argumentCount: 2)
			builder.emit(.move, target, window)
			release(to: mark)
			try emitReturnOfValue(at: position, into: target, &runtime)
		}
	}

	// One of those terms told what to say (`!!! "not yet"`): the same,
	// with the value of the expression as the text of the exception, or
	// of the warning. The warning leaves 0 behind, which is what a warning
	// that was let go on answers with.
	@inline(never)
	mutating func emitStubWithMessage(
		_ kind: StubKind, _ message: Expr, at position: Int, into target: Register, _ runtime: inout Runtime
	) throws {
		guard let maker = runtime.findRoutine(Runtime.stubExceptionRoutineName) else {
			throw notYetImplemented("The term '\(kind.rawValue)'", at: position)
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		try emitValue(message, into: window, &runtime)
		setLine(position)
		switch kind {
		case .warn:
			guard let warn = runtime.findRoutine("warn") else {
				throw notYetImplemented("The term '\(kind.rawValue)'", at: position)
			}
			builder.emitCallNative(warn, window, argumentCount: 1)
			builder.emitLoadInt(target, 0)
			release(to: mark)
		case .die:
			guard let die = runtime.findRoutine("die") else {
				throw notYetImplemented("The term '\(kind.rawValue)'", at: position)
			}
			builder.emitCallNative(maker, window, argumentCount: 1)
			builder.emitCallNative(die, window, argumentCount: 1)
			builder.emit(.move, target, window)
			release(to: mark)
		case .fail:
			guard let die = runtime.findRoutine("die") else {
				throw notYetImplemented("The term '\(kind.rawValue)'", at: position)
			}
			builder.emitCallNative(maker, window, argumentCount: 1)
			let inRoutine = functionKind == .routine || (functionKind != .unit && isNestedInRoutine())
				|| (isEvaluatedText && locateRoutineVariable(CodeGenerator.returnTokenName) != nil)
			guard inRoutine, let failure = runtime.findRoutine(Runtime.failRoutineName) else {
				builder.emitCallNative(die, window, argumentCount: 1)
				builder.emit(.move, target, window)
				release(to: mark)
				return
			}
			builder.emitLoadInt(window.advanced(by: 1), Int64(source.line(at: position)))
			builder.emitCallNative(failure, window, argumentCount: 2)
			builder.emit(.move, target, window)
			release(to: mark)
			try emitReturnOfValue(at: position, into: target, &runtime)
		}
	}

	// Gives a name a meaning for the code generated until `popTopic`: the
	// value in a register. What `pushTopic` does for `$_`.
	mutating func pushName(_ name: String, _ register: Register) {
		topicScopeCount += 1
		let scope = ScopeID(-topicScopeCount)
		scopeChain.append(scope)
		variableRegisters[scope] = [name: register]
	}

	// MARK: Method calls that assign

	// `invocant .= method(arguments)`: the invocant is evaluated once, to
	// its container; the method is called on what it holds; the result is
	// assigned to it. The value of the term is the invocant.
	@inline(never)
	mutating func emitMethodCallAssignment(_ call: MethodCall, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		try emitAssignmentTarget(call.invocant, into: target, &runtime)
		let mark = nextRegister
		let value = try allocate(at: position)
		// The method call is generated like any other, with a name in the
		// place of its invocant that stands for the register above.
		let alias = Variable(sigil: .scalar, name: CodeGenerator.assignmentInvocantName, range: call.invocant.range)
		let rewritten = MethodCall(
			invocant: Expr(kind: .variable(alias), range: call.invocant.range),
			name: call.name,
			nameRange: call.nameRange,
			arguments: call.arguments
		)
		pushName(alias.text, target)
		try emitExpression(Expr(kind: .methodCall(rewritten), range: call.nameRange), into: value, &runtime)
		popTopic()
		setLine(call.nameRange.lowerBound)
		if isReadonlyTarget(call.invocant) {
			builder.emitCallNative(runtime.intrinsics.readonlyAssignment, value, argumentCount: 0)
		} else {
			try emitStore(value, into: target, of: call.invocant, at: position, &runtime)
		}
		release(to: mark)
	}

	// The name that stands for the target of an assignment while the call
	// on that very target is generated.
	static func assignedInvocant(_ target: Expr) -> Expr {
		let alias = Variable(sigil: .scalar, name: CodeGenerator.assignmentInvocantName, range: target.range)
		return Expr(kind: .variable(alias), range: target.range)
	}

	// The call `target .= …` assigns the result of, when an assignment is
	// one of those: a call, by a computed or a qualified name or of a
	// piece of code, on the target itself. The target is the same
	// expression at the same place of the source in both; in the call
	// returned `assignedInvocant` stands for it. Nil for any other
	// assignment.
	@inline(never)
	static func callOnTarget(of assignment: Assignment) -> Expr? {
		let target = assignment.target
		let kind: ExprKind
		switch assignment.value.kind {
		case .indirectMethodCall(var call) where call.invocant == target:
			call.invocant = assignedInvocant(target)
			kind = .indirectMethodCall(call)
		case .qualifiedMethodCall(var call) where call.invocant == target:
			call.invocant = assignedInvocant(target)
			kind = .qualifiedMethodCall(call)
		case .invocation(var call) where call.hasInvocantArgument && call.arguments.arguments.first == Argument.positional(target):
			call.arguments.arguments[0] = .positional(assignedInvocant(target))
			kind = .invocation(call)
		case .call(var call) where call.hasInvocantArgument && call.arguments.arguments.first == Argument.positional(target):
			call.arguments.arguments[0] = .positional(assignedInvocant(target))
			kind = .call(call)
		default:
			return nil
		}
		return Expr(kind: kind, range: assignment.value.range)
	}

	// `target .= "name"(arguments)`, `target .= Type::name`, `target .= $code`
	// and `target .= &routine`, which arrive as an assignment to the
	// target of a call on that very target (`callOnTarget`): one
	// expression in two places of the tree. It is evaluated once, to its
	// container, like the invocant of `.=` with a written name; what it is
	// (a declaration, a block) may not be run twice.
	@inline(never)
	mutating func emitAssignedCall(
		_ assignment: Assignment,
		_ call: Expr,
		at position: Int,
		into target: Register,
		_ runtime: inout Runtime
	) throws {
		try emitAssignmentTarget(assignment.target, into: target, &runtime)
		let mark = nextRegister
		let value = try allocate(at: position)
		let alias = Variable(sigil: .scalar, name: CodeGenerator.assignmentInvocantName, range: assignment.target.range)
		pushName(alias.text, target)
		try emitExpression(call, into: value, &runtime)
		popTopic()
		if assignment.kind == .item {
			builder.emit(.decont, value, value)
		}
		setLine(assignment.operatorRange.lowerBound)
		if isReadonlyTarget(assignment.target) {
			builder.emitCallNative(runtime.intrinsics.readonlyAssignment, value, argumentCount: 0)
		} else {
			try emitStore(value, into: target, of: assignment.target, at: position, &runtime)
		}
		release(to: mark)
	}

	// MARK: Declarations

	// A new container by a sigil, as a declaration without a name makes
	// one. `name` is what a failed assignment calls the variable.
	mutating func emitFreshContainer(
		sigil: Sigil,
		type: TypeConstraint?,
		name: String = "",
		into target: Register,
		at position: Int,
		_ runtime: inout Runtime
	) throws {
		switch sigil {
		case .scalar, .code:
			var descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: name)
			if let type {
				if type.native != nil {
					descriptor = builder.constant(nativeDescriptor: coreNative(type), name: name)
				} else {
					let types = try declaredVariableTypes(type, &runtime)
					descriptor = builder.constant(
						descriptorWithConstraint: types.constraint, defaultType: types.initial, name: name,
						// A coercion asks itself about the value it makes.
						definedness: type.coercionSource != nil ? .any : CodeGenerator.descriptorDefinedness(of: type))
				}
			}
			builder.emit(.newScalar, target, descriptor)
			try emitLateContainerType(type, of: target, at: position, &runtime)
		case .array, .hash:
			var descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: name)
			if let type, type.native != nil {
				guard sigil == .array else {
					throw notYetImplemented("Variables of this kind declared with the type '\(type.text)'", at: type.range.lowerBound)
				}
				// An array of a native type: its elements have no
				// containers.
				try emitNewNativeArray(type, name: name, into: target, at: position, &runtime)
				return
			}
			if let type {
				// The type is that of the elements.
				let types = try declaredVariableTypes(type, &runtime)
				descriptor = builder.constant(
					descriptorWithConstraint: types.constraint, defaultType: types.initial, name: name,
					definedness: CodeGenerator.descriptorDefinedness(of: type))
			}
			if sigil == .array {
				builder.emit(.newArray, target, descriptor)
			} else {
				builder.emit(.loadConst, target, descriptor)
				builder.emitCallNative(runtime.intrinsics.newHash, target, argumentCount: 1)
			}
			try emitLateContainerType(type, of: target, at: position, &runtime)
		}
	}

	// The storage of a `state` variable whose block has no scope around
	// it in the code being generated (the unit itself, a text compiled
	// while a program runs, code that runs while the program is read):
	// one container for all the times the block is entered, made now and
	// held by the code as a constant. See `emitStateHomes` for every
	// other `state` variable.
	mutating func makeStateStorage(
		name: String, type: TypeConstraint?, keyType: TypeConstraint? = nil, at position: Int, _ runtime: inout Runtime
	) throws -> Value {
		let storage: Value
		if let keyType {
			// `state %h{Any}`: a hash that keeps its keys as objects.
			storage = try makeKeyTypedHash(keyType, values: type, name: name, &runtime)
		} else if name.hasPrefix("@") || name.hasPrefix("%") {
			if let type {
				guard name.hasPrefix("@") else {
					throw notYetImplemented("Variables of this kind declared with the type '\(type.name.text)'", at: type.range.lowerBound)
				}
				// Held by the scope of roots of the whole generation.
				return try makeTypedArray(type, name: name, &runtime)
			}
			storage = name.hasPrefix("@") ? runtime.makeArray() : runtime.makeHash()
		} else if let type {
			guard type.native == nil else {
				throw notYetImplemented("A state variable of a native type", at: type.range.lowerBound)
			}
			let types = try declaredVariableTypes(type, &runtime)
			let initial = Value.object(runtime.types.typeObject(of: types.initial))
			let descriptor = runtime.makeDescriptor(
				constraint: types.constraint, defaultValue: initial, name: name,
				// What a coercion asks about being defined is asked of the
				// value it makes, by the coercion itself.
				definedness: type.coercionSource != nil ? .any : CodeGenerator.descriptorDefinedness(of: type))
			runtime.heap.protect(.object(descriptor))
			storage = runtime.makeScalar(descriptor: descriptor)
		} else {
			storage = runtime.makeScalar(descriptor: runtime.core.defaultDescriptor)
		}
		// Held by the scope of roots of the whole generation.
		runtime.heap.protect(storage)
		return storage
	}

	// The register of a `state` variable at the entry of its scope.
	@inline(never)
	mutating func emitStateVariableStorage(_ variable: DeclaredVariable, type: TypeConstraint?, into register: Register, at position: Int, _ runtime: inout Runtime) throws {
		if let home = locate(CodeGenerator.stateHomeName(variable.name, in: lexicalScope)) {
			// Made when the scope around this block was entered.
			renewOnClone(home)
			emitLoad(home, into: register)
			return
		}
		let storage = try makeStateStorage(
			name: variable.name, type: type, keyType: keyTypedHashes[variable.range.lowerBound], at: position, &runtime)
		let pooled = builder.constant(rooted: storage)
		builder.emit(.loadConst, register, pooled)
	}

	// Emits the test that lets the code up to the label it returns run
	// once for the code object: the first time it is reached. What a
	// constant asks of its initializer, and a `state` variable whose
	// storage is a constant of the code.
	mutating func emitOnceGuard(at position: Int, _ runtime: inout Runtime) throws -> Label {
		let flag = runtime.makeScalar(descriptor: runtime.core.defaultDescriptor)
		runtime.heap.protect(flag)
		let pooled = builder.constant(rooted: flag)
		let mark = nextRegister
		let holder = try allocate(at: position)
		let seen = try allocate(at: position)
		let skip = builder.newLabel()
		builder.emit(.loadConst, holder, pooled)
		builder.emit(.decont, seen, holder)
		builder.emitJump(.jumpIfTrue, seen, to: skip)
		builder.emitLoadBool(seen, true)
		builder.emit(.assign, holder, seen)
		release(to: mark)
		return skip
	}

	// `is default(value)`: the container of the variable is told what it
	// holds before anything is assigned and after `Nil` is; an array or a
	// hash is told that about its elements.
	mutating func emitVariableDefault(_ variable: Variable, _ value: Expr, at position: Int, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.variableDefaultRoutineName) else {
			throw notYetImplemented("'is default' on a variable", at: position)
		}
		guard let location = locate(variable.text) else {
			throw internalError("Variable '\(variable.text)' has no storage", at: position)
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		emitLoadVariable(variable.text, location, into: window)
		try emitValue(value, into: window.advanced(by: 1), &runtime)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 2)
		release(to: mark)
	}

	// A declaration with `state`, with `is default` or with `will`. What
	// is special about it happens here; the rest is the plain declaration.
	@inline(never)
	mutating func emitSpecialDeclaration(_ declaration: VariableDeclaration, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let isState = declaration.scope == .state
		let traits = declaration.traits
		var plain = declaration
		plain.traits = VariableTraits()
		if isState {
			plain.scope = .my
		}
		let range = declaration.variable.range
		if let value = traits.defaultValue, declaration.type?.coercionSource == nil {
			// A type that coerces takes a default of another type: the
			// variable reads as what the coercion makes of it.
			try checkDefaultTrait(value, of: declaration, runtime)
		}
		for phaser in traits.phasers {
			try emitVariablePhaser(phaser, of: declaration.variable, &runtime)
		}
		if let shape = traits.shape {
			// `my @a[2;3]`: the variable stands for an array with that
			// shape, made when the declaration runs.
			try emitShapedDeclaration(declaration, shape, at: position, into: target, &runtime)
			return
		}
		if let container = traits.containerType {
			// `is Map`: the variable stands for an object of that type.
			guard traits.defaultValue == nil, !isState || declaration.initializer == nil else {
				throw notYetImplemented("A variable with a type of its own that has a default, or is 'state' with a value", at: position)
			}
			if isState {
				// The object was made with the storage of the block's
				// `state` variables (`emitStateHomes`).
				try emitExpression(Expr(kind: .declaration(plain), range: range), into: target, &runtime)
				return
			}
			try emitContainerTypeDeclaration(declaration, container, at: position, into: target, &runtime)
			return
		}
		var skip: Label?
		if isState && (declaration.initializer != nil || traits.defaultValue != nil) {
			// The initializer and the default run the first time the
			// declaration is reached, and never again.
			skip = try emitStateOnceGuard(at: position, &runtime)
		}
		if let clause = traits.constraint {
			// In front of the default, which keeps the constraint it
			// finds and is not asked about itself.
			guard !isState else {
				throw notYetImplemented("'where' on a state variable", at: position)
			}
			try emitVariableCondition(declaration.variable, clause, type: declaration.type, at: position, &runtime)
		}
		if let value = traits.defaultValue {
			try emitVariableDefault(declaration.variable, value, at: position, &runtime)
		}
		try emitExpression(Expr(kind: .declaration(plain), range: range), into: target, &runtime)
		if let skip {
			let end = builder.newLabel()
			builder.emitJump(to: end)
			builder.bind(skip)
			plain.initializer = nil
			try emitExpression(Expr(kind: .declaration(plain), range: range), into: target, &runtime)
			builder.bind(end)
		}
	}

	// `my ($a, @b) = …`: the list of the variables, to which the
	// initializer is assigned the way a list is assigned to a list of
	// variables. The value of the term is that list.
	@inline(never)
	mutating func emitDeclarationList(_ list: VariableListDeclaration, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		// Not the comma: that takes apart a `Slip` a variable holds, and
		// a variable of a `state` declaration may hold one from an
		// earlier call.
		let maker = runtime.intrinsics.variableList
		let mark = nextRegister
		let window = try allocate(max(list.elements.count, 1), at: position)
		for (index, element) in list.elements.enumerated() {
			let slot = window.advanced(by: index)
			guard let variable = element.variable else {
				// A sigil alone takes its part of the values and keeps it
				// to itself.
				try emitFreshContainer(sigil: element.sigil, type: element.type, into: slot, at: element.range.lowerBound, &runtime)
				continue
			}
			if let twigil = variable.twigil, twigil != .dynamic {
				throw notYetImplemented("Variables with the twigil '\(twigil.rawValue)'", at: variable.range.lowerBound)
			}
			// The container was made when the scope was entered.
			guard let location = locate(variable.text) else {
				throw internalError("Variable '\(variable.text)' has no storage", at: variable.range.lowerBound)
			}
			emitLoadVariable(variable.text, location, into: slot)
		}
		let traits = list.traits
		if !traits.isEmpty {
			// A trait written after the list holds for every variable of
			// it.
			for phaser in traits.phasers {
				for element in list.elements {
					if let variable = element.variable {
						try emitVariablePhaser(phaser, of: variable, &runtime)
					}
				}
			}
			if let value = traits.defaultValue {
				guard let native = runtime.findRoutine(Runtime.variableDefaultRoutineName) else {
					throw notYetImplemented("'is default' on a variable", at: position)
				}
				// Computed once, and given to each variable in turn.
				let inner = nextRegister
				let computed = try allocate(at: position)
				let pair = try allocate(2, at: position)
				try emitValue(value, into: computed, &runtime)
				for index in list.elements.indices {
					builder.emit(.move, pair, window.advanced(by: index))
					builder.emit(.move, pair.advanced(by: 1), computed)
					setLine(position)
					builder.emitCallNative(native, pair, argumentCount: 2)
				}
				release(to: inner)
			}
		}
		if list.initializer == nil {
			// Without an initializer, a variable written with a value of
			// its own in the list starts with that value.
			for (index, element) in list.elements.enumerated() {
				guard let initial = element.defaultValue else {
					continue
				}
				let inner = nextRegister
				let value = try allocate(at: element.range.lowerBound)
				if element.sigil == .array || element.sigil == .hash {
					try emitExpression(initial, into: value, &runtime)
				} else {
					try emitValue(initial, into: value, &runtime)
				}
				setLine(element.range.lowerBound)
				builder.emit(.assign, window.advanced(by: index), value)
				release(to: inner)
			}
		}
		setLine(position)
		builder.emitCallNative(maker, window, argumentCount: list.elements.count)
		if let initializer = list.initializer {
			var skip: Label?
			if list.scope == .state {
				skip = try emitStateOnceGuard(at: position, &runtime)
			}
			let value = try allocate(at: position)
			// As in a list assignment: the right side as it is.
			try emitExpression(initializer, into: value, &runtime)
			setLine(position)
			builder.emit(.assign, window, value)
			if let skip {
				builder.bind(skip)
			}
		}
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// `my $ = …`: a container nobody can name; the value of the term is
	// the only way to it.
	@inline(never)
	mutating func emitAnonymousVariable(_ declaration: AnonymousVariableDeclaration, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		var skip: Label?
		if declaration.scope == .state {
			if let home = locate(CodeGenerator.stateHomeName(anonymousAt: position)) {
				// Made when the scope around this block was entered.
				renewOnClone(home)
				emitLoad(home, into: target)
			} else {
				let storage = try makeStateStorage(
					name: declaration.sigil.rawValue, type: declaration.type, keyType: declaration.keyType, at: position, &runtime)
				let pooled = builder.constant(rooted: storage)
				builder.emit(.loadConst, target, pooled)
			}
			if declaration.initializer != nil {
				skip = try emitStateOnceGuard(at: position, &runtime)
			}
		} else if let keyType = declaration.keyType {
			// `my %{Any}`: a hash that keeps its keys as objects.
			try emitKeyTypedHash(keyType, values: declaration.type, into: target, at: position, &runtime)
		} else if let shape = declaration.shape, declaration.sigil == .array {
			// `my int @[5]`: an array with the shape.
			try emitShapedArray(type: declaration.type, name: "", shape, into: target, at: position, &runtime)
		} else {
			try emitFreshContainer(sigil: declaration.sigil, type: declaration.type, into: target, at: position, &runtime)
		}
		if let initializer = declaration.initializer {
			switch initializer {
			case .assign(let initial):
				let mark = nextRegister
				let value = try allocate(at: position)
				if declaration.sigil == .array || declaration.sigil == .hash {
					try emitExpression(initial, into: value, &runtime)
				} else {
					try emitValue(initial, into: value, &runtime)
				}
				setLine(position)
				builder.emit(.assign, target, value)
				release(to: mark)
			case .bind(let bound):
				guard declaration.scope != .state else {
					throw notYetImplemented("Binding a state variable without a name", at: position)
				}
				// Bound to nothing that has a name: the term is what the
				// right side gives.
				try emitExpression(bound, into: target, &runtime)
			}
		}
		if let skip {
			builder.bind(skip)
		}
	}

	// MARK: Types narrowed by :D and :U

	// `Type:D`, `Type:U`, `Type:_` as a value: with `:_` the type itself,
	// otherwise an object that accepts what the type accepts when it is
	// defined, or not defined.
	@inline(never)
	mutating func emitDefiniteType(_ constraint: TypeConstraint, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		if constraint.arguments != nil {
			var bare = constraint
			bare.definedness = nil
			try emitParameterizedType(bare, into: target, &runtime)
		} else if !emitTypeCapture(constraint.name, into: target) {
			guard let type = typeID(named: constraint.name.text, runtime) else {
				throw notYetImplemented("The type '\(constraint.name.text)'", at: position)
			}
			let pooled = builder.constant(typeObject: type)
			builder.emit(.loadConst, target, pooled)
		}
		guard let definedness = constraint.definedness, definedness != .any else {
			return
		}
		guard let native = runtime.findRoutine(Runtime.definiteTypeRoutineName) else {
			throw notYetImplemented("A type with ':\(definedness.rawValue)' as a value", at: position)
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		builder.emit(.move, window, target)
		builder.emitLoadInt(window.advanced(by: 1), definedness == .defined ? 1 : 0)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 2)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// MARK: Lookups in a pseudo-package

	// Emits code that fails with `X::NYI` when it runs: for a construct
	// that compiles in code no program has to run.
	mutating func emitNotYetImplemented(_ feature: String, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.notYetImplementedRoutineName) else {
			throw notYetImplemented(feature, at: position)
		}
		let mark = nextRegister
		let window = try allocate(at: position)
		let text = builder.constant(string: feature)
		builder.emit(.loadConst, window, text)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 1)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// `CORE::<&name>`: the routine of the library itself, whatever the
	// program declared under the name: an operator, a routine of the
	// core prelude, or a routine written in Swift. A word that has no
	// routine to stand for it fails when the lookup runs.
	@inline(never)
	mutating func emitPackageLookup(_ lookup: PackageLookup, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let package = lookup.package.text
		if !lookup.adverbs.isEmpty {
			try emitPackageLookupAdverbs(lookup, at: position, into: target, &runtime)
			return
		}
		if try emitPseudoPackageLookup(lookup, at: position, into: target, &runtime) {
			// A package that stands for scopes or frames.
			return
		}
		if try emitStashPackageLookup(lookup, at: position, into: target, &runtime) {
			// `OUR::<$x>`, `GLOBAL::<$x>`, `PROCESS::<$X>`: a package
			// with variables of its own.
			return
		}
		guard package == "CORE", lookup.symbol.hasPrefix("&") else {
			throw notYetImplemented("Lookups in the pseudo-package '\(package)'", at: position)
		}
		let name = String(lookup.symbol.dropFirst())
		var found = runtime.operatorValue(named: name)
		if found == nil {
			found = runtime.exportedRoutine(named: name, ofModule: Compiler.coreModule)
		}
		if found == nil {
			found = builtinRoutineValue(named: name, &runtime)
		}
		if let value = found {
			let pooled = builder.constant(rooted: value)
			builder.emit(.loadConst, target, pooled)
			return
		}
		if runtime.findRoutine(name) != nil {
			try emitNotYetImplemented("The built-in routine '\(name)' as a value", at: lookup.symbolRange.lowerBound, into: target, &runtime)
			return
		}
		// A name the package does not have gives no value.
		builder.emit(.loadNil, target)
	}

	// MARK: Enumerations

	// Declares every enumeration of the unit in the runtime. The scope a
	// declaration stands in knows the type under the name as written.
	// Declaring them again does nothing: an attribute or a subset of the
	// unit may need the types before the unit itself comes to them.
	//
	// The enumerations come already found: whoever walks the tree of the
	// unit for its types has them at hand, and the tree is not walked a
	// second time for them.
	mutating func declareEnums(found: [EnumDeclaration], _ runtime: inout Runtime) throws {
		for declaration in found {
			let position = declaration.nameRange.lowerBound
			if enumTypes[position] != nil {
				continue
			}
			let outer = environment.scope(ofTypeDeclaredAt: position) ?? environment.unitScope
			// The type calls itself by the name as written, one without
			// a name by none. With the packages around it the name is
			// what a lookup finds the type under and where its keys are
			// kept; an enumeration declared with `my` belongs to no
			// package.
			let name = declaration.isAnonymous ? "" : declaration.name.text
			var path = declaration.name.text
			if !declaration.isAnonymous && declaration.scope != .my {
				path = environment.packagePrefix(of: outer) + path
			}
			let base = try enumBase(declaration, from: outer, &runtime)
			guard
				let type = try? runtime.declareEnumeration(name: name, path: path, base: base.type, fixesBase: base.isWritten)
			else {
				throw internalError("The enumeration '\(declaration.name.text)' cannot be declared", at: position)
			}
			if !declaration.isAnonymous && !declaration.isDetached {
				environment.setClass(type, named: declaration.name.text, in: outer)
			}
			enumTypes[position] = type
			unitEnumKeys[type.raw] = declaration.keys
			if declaration.compileTimeValue == nil, case .wordList = declaration.values.kind {
				plainUnitEnums.insert(type.raw)
			}
		}
	}

	// The type the values of an enumeration have: the one written in
	// front of `enum`, which every value then has to be of; else as far
	// as the source tells, that of the value of the first key, `Int` for
	// a key without one. Without a written type a guess is enough: the
	// first value the enumeration is given corrects it.
	func enumBase(
		_ declaration: EnumDeclaration, from scope: ScopeID, _ runtime: inout Runtime
	) throws -> (type: TypeID, isWritten: Bool) {
		if let written = declaration.baseType {
			guard written.arguments == nil, written.native == nil, written.coercionSource == nil,
				let found = typeID(named: written.name.text, from: scope, runtime), !runtime.types.isRole(found),
				!runtime.types.isSubset(found)
			else {
				throw notYetImplemented("An enumeration of the type '\(written.text)'", at: written.range.lowerBound)
			}
			return (type: found, isWritten: true)
		}
		guard let items = try? enumItems(declaration, &runtime), let first = items.first else {
			return (type: .int, isWritten: false)
		}
		switch first.value {
		case .written(let value):
			if case .string = value.kind {
				return (type: .str, isWritten: false)
			}
		case .computed(let value):
			return (type: runtime.heap.typeID(of: value), isWritten: false)
		case .none:
			break
		}
		return (type: .int, isWritten: false)
	}

	// How one key of an enumeration gets its value.
	enum EnumItemValue {
		// What follows the value of the key in front of it; zero for
		// the first key.
		case none
		// An expression of the declaration.
		case written(Expr)
		// A value computed while the program was read, which the
		// environment keeps alive.
		case computed(Value)
	}

	// The keys of an enumeration with the value each is given, in source
	// order: read from the text where it spells the keys out, and from
	// what the environment computed where it does not.
	func enumItems(_ declaration: EnumDeclaration, _ runtime: inout Runtime) throws -> [(key: String, value: EnumItemValue)] {
		let position = declaration.values.range.lowerBound
		var items: [(key: String, value: EnumItemValue)] = []
		if let computed = declaration.compileTimeValue {
			// Two slots for each key: its name, and its value or `Nil`.
			guard let entries = environment.compileTimeValue(computed), entries.isObject, runtime.heap.isList(entries) else {
				throw notYetImplemented("Enumeration keys that are not written out", at: position)
			}
			var slot = 0
			while slot + 1 < runtime.heap.listCount(entries.ref) {
				let key = runtime.heap.string(of: runtime.heap.elementValue(entries.ref, Int64(slot)))
				let value = runtime.heap.elementValue(entries.ref, Int64(slot + 1))
				items.append((key: key, value: value == runtime.nilValue ? .none : .computed(value)))
				slot += 2
			}
			return items
		}
		switch declaration.values.kind {
		case .wordList(let list):
			for word in list.words {
				items.append((key: word, value: .none))
			}
		case .parentheses(let statements):
			if statements.isEmpty {
				break
			}
			guard statements.count == 1, case .expression(let content) = statements[0].kind else {
				throw notYetImplemented("An enumeration whose values are more than one list", at: position)
			}
			var elements = [content]
			if case .listInfix(let reference, let operands) = content.kind, reference.canonicalSymbol == "," {
				elements = operands
			}
			for element in elements {
				switch element.kind {
				case .string(let key):
					items.append((key: key, value: .none))
				case .pair(let pair):
					items.append((key: pair.key, value: .written(pair.value)))
				case .infix(let reference, let left, let right):
					guard reference.canonicalSymbol == "=>", case .string(let key) = left.kind else {
						throw notYetImplemented("An enumeration with a key that is not written out", at: element.range.lowerBound)
					}
					items.append((key: key, value: .written(right)))
				case .wordList(let list):
					for word in list.words {
						items.append((key: word, value: .none))
					}
				default:
					throw notYetImplemented("An enumeration with a key that is not written out", at: element.range.lowerBound)
				}
			}
		default:
			throw notYetImplemented("An enumeration with values of this form", at: position)
		}
		guard items.count == declaration.keys.count else {
			throw notYetImplemented("An enumeration with values of this form", at: position)
		}
		return items
	}

	// Gives the keys of the enumerations a scope declares their values,
	// at the entry of the scope: a key is a name without a sigil, kept in
	// a cell like a constant. The value of a key is an object of the
	// enumeration, which the runtime makes the first time the scope is
	// entered and hands out again every other time; a key without a value
	// of its own gets what follows that of the key in front of it, the
	// first one zero.
	@inline(never)
	mutating func emitEnumValues(of scope: ScopeID, _ enums: [EnumDeclaration], _ runtime: inout Runtime) throws {
		var poisoned = CodeGenerator.poisonedEnumKeys(enums)
		if !enums.isEmpty {
			// A key that is the name of a class of the scope already is
			// left to the class, and stands for a value only when it is
			// written with its enumeration.
			var classNames: Set<String> = []
			for known in environment.typesKnown(in: scope) where !CodeGenerator.isEnumeration(known.type, runtime) {
				classNames.insert(known.name)
			}
			for declaration in enums {
				for key in declaration.keys where classNames.contains(key) {
					poisoned[key] = declaration.isAnonymous ? "" : declaration.name.text
				}
			}
			if exportingModule != nil {
				try refuseSharedExports(enums)
			}
		}
		for declaration in enums {
			let position = declaration.nameRange.lowerBound
			let items = try enumItems(declaration, &runtime)
			let mark = nextRegister
			let window = try allocate(4, at: position)
			let last = try allocate(at: position)
			var hasLast = false
			// The package around the declaration, which keeps the keys of
			// an enumeration that is not lexical under their bare names
			// too (`A::key` beside `A::E::key`).
			let package = declaration.scope == .my ? "" : packagePrefix(of: scope)
			// The traits of the program run in the order of the source:
			// those of the subsets written in front of this enumeration
			// first.
			try emitPendingSubsetTraits(before: position, &runtime)
			setLine(position)
			if let type = enumTypes[position] {
				try emitEnumCompletion(declaration, items, of: type, window, last, &runtime)
			}
			for (index, item) in items.enumerated() {
				guard let location = locate(item.key) else {
					throw internalError("The name '\(item.key)' has no storage", at: position)
				}
				setLine(position)
				if let type = enumTypes[position] {
					// The value the enumeration has for the key by now.
					try emitEnumKey(item.key, at: index, of: type, written: false, window, last, position, &runtime)
				} else {
					// No type stands behind the keys: plain values.
					switch item.value {
					case .written(let value):
						try emitValue(value, into: last, &runtime)
					case .computed(let value):
						let held = builder.constant(rooted: value)
						builder.emit(.loadConst, last, held)
					case .none:
						if hasLast {
							builder.emit(.addImm, last, last, immediate: 1)
						} else {
							builder.emitLoadInt(last, 0)
						}
					}
				}
				hasLast = true
				// The cell itself, from the register or from the captures.
				// A name several enumerations of the scope declare stands
				// for none of their values: for a failure that says so
				// when the name is used.
				if let owner = poisoned[item.key] {
					try emitPoisonedAlias(item.key, of: owner, into: window, at: position, &runtime)
					let failure = try allocate(at: position)
					builder.emit(.move, failure, window)
					emitLoad(location, into: window)
					builder.emit(.move, window.advanced(by: 1), failure)
				} else {
					emitLoad(location, into: window)
					builder.emit(.move, window.advanced(by: 1), last)
				}
				builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
				if let type = enumTypes[position] {
					// The key belongs to the package of the enumeration as
					// well, under its bare name: that is where a name
					// written with the package (`E::key`) and whoever asks
					// the package for its values find it.
					var homes = [runtime.enumerationPath(of: type) + "::" + item.key]
					if !package.isEmpty {
						homes.append(package + item.key)
					}
					for name in homes {
						let container = runtime.globalVariable(name)
						let home = builder.constant(rooted: container)
						builder.emit(.loadConst, window, home)
						builder.emit(.move, window.advanced(by: 1), last)
						builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
					}
				}
				if let export = declaration.export, let module = exportingModule {
					// Declared `is export` in the unit of a module: each
					// key is exported like a constant, under the tags of
					// the enumeration.
					try emitExport(
						of: module, package: exportPackage(of: scope), name: item.key, kind: .constant, tags: export.tags,
						from: last, at: position, &runtime)
				}
			}
			if let export = declaration.export, let module = exportingModule, let type = enumTypes[position] {
				// And the enumeration itself, like any exported type.
				try emitTypeExport(
					of: module, package: exportPackage(of: scope), name: declaration.name.text, tags: export.tags, type: type,
					at: position, &runtime)
			}
			release(to: mark)
		}
		// The subsets written behind the last enumeration of the scope.
		try emitPendingSubsetTraits(before: Int.max, &runtime)
	}

	// Refuses a key two exported enumerations of a scope share: whoever
	// uses the module could be given only one of the two values.
	@inline(never)
	func refuseSharedExports(_ enums: [EnumDeclaration]) throws {
		var exported: Set<String> = []
		for declaration in enums where declaration.export != nil {
			for key in Set(declaration.keys).sorted() where !exported.insert(key).inserted {
				throw SyntaxError(
					.custom(
						typeName: "X::Export::NameClash",
						fields: [SyntaxError.Field("symbol", .string(key))],
						message: "A symbol '\(key)' has already been exported"
					),
					at: declaration.nameRange.lowerBound,
					in: source
				)
			}
		}
	}

	// The keys that more than one enumeration of a scope declares, or one
	// enumeration twice, each with the name of the last enumeration that
	// declares it.
	static func poisonedEnumKeys(_ enums: [EnumDeclaration]) -> [String: String] {
		var owners: [String: String] = [:]
		var repeated: Set<String> = []
		for declaration in enums {
			for key in declaration.keys {
				if owners[key] != nil {
					repeated.insert(key)
				}
				owners[key] = declaration.isAnonymous ? "" : declaration.name.text
			}
		}
		var poisoned: [String: String] = [:]
		for key in repeated {
			poisoned[key] = owners[key] ?? ""
		}
		return poisoned
	}

	// What a key declared by several enumerations stands for, into the
	// register `window`, which is the first of two free ones.
	@inline(never)
	mutating func emitPoisonedAlias(_ key: String, of owner: String, into window: Register, at position: Int, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.poisonedAliasRoutineName) else {
			throw internalError("The runtime cannot tell of a key of several enumerations", at: position)
		}
		let alias = builder.constant(string: key)
		builder.emit(.loadConst, window, alias)
		let package = builder.constant(string: owner)
		builder.emit(.loadConst, window.advanced(by: 1), package)
		builder.emitCallNative(native, window, argumentCount: 2)
	}

	// Gives an enumeration its keys, the first time the code runs: the
	// traits of the program on the type, which has no value yet, then the
	// value of each key in order, each computed once. Every later time
	// the enumeration is complete and all of this is jumped over.
	@inline(never)
	mutating func emitEnumCompletion(
		_ declaration: EnumDeclaration, _ items: [(key: String, value: EnumItemValue)], of type: TypeID, _ window: Register,
		_ last: Register, _ runtime: inout Runtime
	) throws {
		let position = declaration.nameRange.lowerBound
		guard let sealed = runtime.findRoutine(Runtime.enumerationSealedRoutineName),
			let seal = runtime.findRoutine(Runtime.enumerationSealRoutineName)
		else {
			throw internalError("The runtime cannot complete an enumeration", at: position)
		}
		let done = builder.newLabel()
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, window, pooled)
		builder.emitCallNative(sealed, window, argumentCount: 1)
		builder.emitJump(.jumpIfTrue, window, to: done)
		if !declaration.customTraits.isEmpty {
			builder.emit(.loadConst, last, pooled)
			try emitProgramTraits(declaration.customTraits, on: last, declaring: "enum", expecting: "", &runtime)
		}
		for (index, item) in items.enumerated() {
			var isWritten = true
			switch item.value {
			case .none:
				isWritten = false
			case .written(let value):
				try emitValue(value, into: last, &runtime)
			case .computed(let value):
				let held = builder.constant(rooted: value)
				builder.emit(.loadConst, last, held)
			}
			try emitEnumKey(item.key, at: index, of: type, written: isWritten, window, last, position, &runtime)
		}
		builder.emit(.loadConst, window, pooled)
		builder.emitCallNative(seal, window, argumentCount: 1)
		builder.bind(done)
	}

	// Asks the runtime for the value of one key of an enumeration, which
	// makes it the first time: the type, the position of the key and its
	// name go into the window, with the value written for the key (in
	// `last`) when there is one. The value comes back into `last`.
	@inline(never)
	mutating func emitEnumKey(
		_ key: String, at index: Int, of type: TypeID, written: Bool, _ window: Register, _ last: Register, _ position: Int,
		_ runtime: inout Runtime
	) throws {
		guard let native = runtime.findRoutine(Runtime.enumerationKeyRoutineName) else {
			throw internalError("The runtime cannot give an enumeration its keys", at: position)
		}
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, window, pooled)
		builder.emitLoadInt(window.advanced(by: 1), Int64(index))
		let name = builder.constant(string: key)
		builder.emit(.loadConst, window.advanced(by: 2), name)
		if written {
			builder.emit(.move, window.advanced(by: 3), last)
		}
		builder.emitCallNative(native, window, argumentCount: written ? 4 : 3)
		builder.emit(.move, last, window)
	}

	// MARK: m// and the value of a smartmatch

	// A regex written with `m` on the right side of a smartmatch is the
	// regex: the smartmatch matches it against the left side.
	static func patternOperand(_ expression: Expr) -> Expr {
		if case .match(let literal) = expression.kind {
			return Expr(kind: .regex(literal), range: expression.range)
		}
		return expression
	}

	// Whether the right side of a smartmatch is code written where it
	// stands: a block, or an expression with a Whatever star, in
	// parentheses or not. Such code is called with the left side as the
	// variable it is, so it can change the variable and ask which one it
	// is.
	static func isCodeWrittenInPlace(_ pattern: Expr) -> Bool {
		var written = pattern
		while case .parentheses(let statements) = written.kind, statements.count == 1, statements[0].labels.isEmpty,
			case .expression(let inner) = statements[0].kind
		{
			written = inner
		}
		switch written.kind {
		case .block, .arrowBlock, .whateverCode:
			return true
		default:
			return false
		}
	}

	// `m/…/`: the regex matched against the topic where it stands. The
	// value is the result of the match, which is also stored in `$/`.
	@inline(never)
	mutating func emitMatch(_ literal: RegexLiteral, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard let topic = locate("$_") else {
			throw internalError("A match has no topic", at: position)
		}
		let mark = nextRegister
		let left = try allocate(at: position)
		let right = try allocate(at: position)
		emitLoadVariable("$_", topic, into: left)
		builder.emit(.decont, left, left)
		try emitRegexLiteral(literal, at: position, into: right, &runtime)
		try emitSmartmatch(negated: false, left, right, at: position, into: target, &runtime)
		release(to: mark)
	}

	// What `left ~~ right` gives, once `ACCEPTS` has answered into
	// `target`: the truth of the answer, except that a regex answers with
	// its match, which is the value. Whether the right side is a regex is
	// known for most of the ways it is written; for the others a routine
	// looks at it when the match runs.
	@inline(never)
	mutating func emitSmartmatchValue(of pattern: Expr, _ right: Register, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		switch pattern.kind {
		case .regex:
			// The match, or the junction of the matches of a junction.
			return
		case .integer, .decimal, .floating, .string, .interpolated, .typeName, .wordList, .definiteType, .coercionType,
			.parameterizedType:
			// The answer is a truth value, except for a left side that is
			// a junction: each of its values was asked, and the match is
			// the truth of the junction of the answers.
			builder.emit(.toBool, target, target)
		case .block, .arrowBlock, .routine, .whateverCode:
			builder.emit(.toBool, target, target)
		default:
			guard let native = runtime.findRoutine(Runtime.smartmatchValueRoutineName) else {
				return
			}
			let mark = nextRegister
			let window = try allocate(2, at: position)
			builder.emit(.move, window, target)
			builder.emit(.move, window.advanced(by: 1), right)
			setLine(position)
			builder.emitCallNative(native, window, argumentCount: 2)
			builder.emit(.move, target, window)
			release(to: mark)
		}
	}

	// MARK: CALLER:: written several times

	// At the entry of a routine in which `CALLER::CALLER::` stands: the
	// context its caller handed over, kept in a register the blocks
	// nested in the routine capture like a variable.
	mutating func emitCallerChainRegister(scope: ScopeID, at position: Int, _ runtime: inout Runtime) throws {
		// Never given back: it holds the context for as long as the frame
		// runs.
		let register = try allocate(at: position)
		try emitCallerContext(at: position, into: register, &runtime)
		variableRegisters[scope, default: [:]][CodeGenerator.callerChainName] = register
	}

	// `CALLER::CALLER::…`: the context of the code that called the
	// routine the term is written in.
	//
	// Each `CALLER::` steps from a frame to the one that called it, and
	// such a chain is written to get from a block, through the routines
	// that run the block, back to the caller of the routine around it.
	// How many frames lie in between depends on how those routines are
	// written, and a block that is a statement has no frame here at all,
	// so the steps are not counted: the routine keeps the context its
	// caller handed over, and the term, wherever in the routine it
	// stands, gives that.
	@inline(never)
	mutating func emitCallerChain(at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		if let location = locate(CodeGenerator.callerChainName) {
			emitLoad(location, into: target)
			return
		}
		try emitCallerContext(at: position, into: target, &runtime)
	}

	// MARK: Code written with a Whatever star

	// `* + 1`, `*.so`: a function of as many arguments as there are stars,
	// which gives the value of the expression. It has no scope and no
	// topic of its own: every name in it is one of the code around it,
	// reached as a capture.
	@inline(never)
	mutating func compileWhateverCode(_ code: WhateverCode, at position: Int, _ runtime: inout Runtime) throws -> CompiledFunction {
		let type = runtime.findType(named: Runtime.whateverCodeTypeName) ?? .block
		beginFunction(kind: .block, name: "", parameterCount: code.parameterCount, closureType: type, at: position)
		defer { endFunction() }
		var index = 0
		while index < code.parameterCount {
			// The arguments stay as they were passed: `*++` changes the
			// variable it is called with, and `* =:= $x` asks about it.
			// What reads a star for its value takes it out of the
			// container, as it does with a variable (`mayYieldContainer`).
			// Each has the name a signature shows it under, and is raw.
			var info = ParameterInfo(name: "_whatever_arg_\(index + 1)", type: .mu)
			info.isRaw = true
			builder.declareParameter(index, info)
			index += 1
		}
		let result = try allocate(at: position)
		let statement = Statement(kind: .expression(code.body), range: code.body.range)
		try emitDetachedEntry([statement], at: position, &runtime)
		try emitExpression(code.body, into: result, &runtime)
		builder.emit(.ret, result)
		let made = try builder.finish(&runtime)
		runtime.heap.protect(.object(made))
		return CompiledFunction(code: made, captureNames: captureNames)
	}

	// MARK: do

	// `do`: what it governs runs once, where it stands, and its value is
	// the value of the term.
	@inline(never)
	mutating func emitDo(_ prefix: StatementPrefix, into target: Register, _ runtime: inout Runtime) throws {
		// The value of what a `do` governs is read: by the `do`.
		let outerBlockIsUnread = blockValueIsUnread
		blockValueIsUnread = false
		defer { blockValueIsUnread = outerBlockIsUnread }
		switch prefix.body {
		case .block(let block):
			try emitBlock(block, into: target, &runtime)
		case .statement(let statement):
			// A loop after `do` gives the values of its turns.
			loopValueIsRead = true
			try emitStatement(statement, into: target, &runtime)
		}
	}

	// MARK: Whether a value is defined, as it says so itself

	// Emits a jump to `label` taken when the value in a register is
	// defined (`whenDefined`) or is not, and falling through otherwise.
	// This is the question `with`, `andthen` and their kin ask: a `Slip`
	// without elements is not defined, and a class with a method `defined`
	// answers through it. The method is called here, by the code of the
	// program, only for a value of such a class; for every other value
	// the machine answers at once. `//` asks the shorter question, whether
	// the value is a type object, with an instruction of its own.
	@inline(never)
	mutating func emitDefinedJump(_ value: Register, to label: Label, whenDefined: Bool, at position: Int, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let answer = try allocate(at: position)
		let answered = builder.newLabel()
		setLine(position)
		builder.emitDefinedness(answer, of: value)
		builder.emitJumpIfPresent(answer, to: answered)
		// The invocant goes without its container.
		builder.emit(.decont, answer, value)
		let name = builder.constant(symbol: runtime.symbols.intern("defined"))
		builder.emitCallMethod(name, answer, argumentCount: 1)
		builder.bind(answered)
		builder.emitJump(whenDefined ? .jumpIfTrue : .jumpIfFalse, answer, to: label)
		release(to: mark)
	}

	// MARK: andthen, notandthen, orelse

	// `a andthen b`: `b` when `a` is defined, the empty slip otherwise.
	// `a notandthen b`: `b` when `a` is not defined, the empty slip
	// otherwise. `a orelse b`: `a` when it is defined, `b` otherwise. In
	// each of them `b` runs with `a` as its topic, and a block or other
	// code written in the place of `b` is called with `a`. Several
	// operands go from left to right, each deciding about the value so far.
	@inline(never)
	mutating func emitDefinednessChain(_ reference: OperatorReference, _ operands: [Expr], into target: Register, _ runtime: inout Runtime) throws {
		let position = reference.range.lowerBound
		guard let first = operands.first else {
			throw internalError("An operator without operands", at: position)
		}
		let symbol = reference.canonicalSymbol
		try emitExpression(first, into: target, &runtime)
		let end = builder.newLabel()
		let mark = nextRegister
		// The operand, or the code to call, and above it the value so far:
		// the topic of the operand and the argument of the call.
		let window = try allocate(2, at: position)
		let topic = window.advanced(by: 1)
		let empty = builder.constant(rooted: runtime.emptyValue)
		for operand in operands.dropFirst() {
			setLine(position)
			let run = builder.newLabel()
			switch symbol {
			case "andthen":
				try emitDefinedJump(target, to: run, whenDefined: true, at: position, &runtime)
				// Asked and found undefined: a `Failure` is handled by
				// that, which the test of its truth sees to.
				builder.emit(.toBool, window, target)
				builder.emit(.loadConst, target, empty)
				builder.emitJump(to: end)
			case "notandthen":
				let stop = builder.newLabel()
				try emitDefinedJump(target, to: stop, whenDefined: true, at: position, &runtime)
				builder.emitJump(to: run)
				builder.bind(stop)
				builder.emit(.loadConst, target, empty)
				builder.emitJump(to: end)
			default:
				try emitDefinedJump(target, to: end, whenDefined: true, at: position, &runtime)
			}
			builder.bind(run)
			if symbol != "andthen" {
				// The value so far is not defined; see above.
				builder.emit(.toBool, window, target)
			}
			builder.emit(.move, topic, target)
			pushTopic(topic)
			try emitExpression(operand, into: window, &runtime)
			popTopic()
			switch operand.kind {
			case .block, .arrowBlock, .routine, .whateverCode:
				setLine(operand.range.lowerBound)
				builder.emitCall(window, argumentCount: 1)
			default:
				break
			}
			builder.emit(.move, target, window)
		}
		builder.bind(end)
		release(to: mark)
	}

	// MARK: Hashes that keep their keys as objects

	// `:{ … }`: a new hash whose keys stay the objects they are, from what
	// the braces hold. As for plain braces, the content is one value the
	// routine flattens, and the scope of the braces declares nothing.
	@inline(never)
	mutating func emitObjectHash(_ composer: HashComposer, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.objectHashRoutineName) else {
			throw notYetImplemented("Hashes with object keys", at: position)
		}
		let mark = nextRegister
		let window = try allocate(at: position)
		if let content = composer.content {
			try emitExpression(content, into: window, &runtime)
		}
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: composer.content == nil ? 0 : 1)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// The types a hash variable declared with a key type names, as types
	// of the runtime: that of the keys and that of the values, `Any`
	// without one. Each is the type as it is written: with `:D` or `:U`
	// (`%h{Int:D}`) and for a coercion (`%h{Int(Str)}`, `%h{Int()}`) the
	// type of its own the runtime keeps for that, which is what the hash
	// answers when asked for the type of its keys, and what it turns a
	// key into (`Runtime.hashKey(_:in:)`).
	@inline(never)
	mutating func keyTypedHashTypes(
		_ keyType: TypeConstraint, values: TypeConstraint?, _ runtime: inout Runtime
	) throws -> (key: TypeID, value: TypeID) {
		guard keyType.native == nil, keyType.arguments == nil else {
			throw notYetImplemented("The key type '\(keyType.text)'", at: keyType.range.lowerBound)
		}
		let key = try ensureWrittenType(keyType, from: lexicalScope, &runtime)
		// The type of the values, `my Int %h{Str}`; without one a value
		// is anything.
		guard let values else {
			return (key: key, value: .any)
		}
		guard values.native == nil else {
			throw notYetImplemented("Variables of this kind declared with the type '\(values.text)'", at: values.range.lowerBound)
		}
		if values.arguments != nil {
			// `my Array[Int] %h{Str}`.
			return (key: key, value: try writtenContainerType(values, &runtime))
		}
		return (key: key, value: try ensureWrittenType(values, from: lexicalScope, &runtime))
	}

	// The storage of a hash variable declared with a key type,
	// `my %h{Any}`: a hash that keeps its keys as objects, each of which
	// has to be of that type.
	//
	// `name` is the name of the variable, with its sigil: what the hash
	// answers when asked for its name and what a failed assignment to
	// one of its values calls it. A variable without a name gives none,
	// and only the sigil counts as none.
	@inline(never)
	mutating func emitKeyTypedHash(
		_ keyType: TypeConstraint, values: TypeConstraint? = nil, name: String = "", into register: Register, at position: Int,
		_ runtime: inout Runtime
	) throws {
		guard let native = runtime.findRoutine(Runtime.objectHashVariableRoutineName) else {
			throw notYetImplemented("Hash variables with a key type", at: position)
		}
		let types = try keyTypedHashTypes(keyType, values: values, &runtime)
		// The types of the keys and of the values.
		let mark = nextRegister
		let window = try allocate(3, at: position)
		let pooled = builder.constant(typeObject: types.key)
		builder.emit(.loadConst, window, pooled)
		let valueObject = builder.constant(typeObject: types.value)
		builder.emit(.loadConst, window.advanced(by: 1), valueObject)
		setLine(position)
		if name.count > 1, let named = runtime.findRoutine(Runtime.namedObjectHashRoutineName) {
			let written = builder.constant(string: name)
			builder.emit(.loadConst, window.advanced(by: 2), written)
			builder.emitCallNative(named, window, argumentCount: 3)
		} else {
			builder.emitCallNative(native, window, argumentCount: 2)
		}
		builder.emit(.move, register, window)
		release(to: mark)
	}

	// `our %h{Any}`: the variable of the package as a hash that keeps its
	// keys as objects. The package variable is made while the code is
	// generated, like every other; one that exists already as another
	// kind of hash (a qualified name used it before the declaration was
	// read, or an earlier unit declared it without the key type) cannot
	// be given keys of another kind under those who hold it.
	@inline(never)
	mutating func emitGlobalKeyTypedHash(
		_ name: String, _ keyType: TypeConstraint, into register: Register, at position: Int, _ runtime: inout Runtime
	) throws {
		let types = try keyTypedHashTypes(keyType, values: nil, &runtime)
		guard
			let hash = runtime.globalObjectHash(
				name,
				keyType: .object(runtime.types.typeObject(of: types.key)),
				valueType: .object(runtime.types.typeObject(of: types.value)))
		else {
			throw notYetImplemented("A key type on a package variable that is in use already", at: keyType.range.lowerBound)
		}
		let pooled = builder.constant(rooted: hash)
		builder.emit(.loadConst, register, pooled)
	}

	// The same hash made now, for a variable whose storage exists before
	// the program runs: a `state` variable held by the code as a
	// constant. The result is not rooted.
	@inline(never)
	mutating func makeKeyTypedHash(
		_ keyType: TypeConstraint, values: TypeConstraint?, name: String, _ runtime: inout Runtime
	) throws -> Value {
		let types = try keyTypedHashTypes(keyType, values: values, &runtime)
		return runtime.makeObjectHash(
			keyType: .object(runtime.types.typeObject(of: types.key)),
			valueType: .object(runtime.types.typeObject(of: types.value)),
			// The sigil alone is a variable without a name.
			name: name.count > 1 ? name : "")
	}

	// `Hash[Value, Key].new(…)`: a new hash that keeps its keys as objects
	// of the second type, holding what the arguments give. This is all a
	// hash type with two arguments can be used for: the type itself is no
	// value yet, and the type of the values is not checked. Returns
	// false, having emitted nothing, for every other call, one with an
	// argument passed by name or flattened included.
	@inline(never)
	mutating func emitKeyTypedHashConstruction(_ call: MethodCall, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard case .parameterizedType(let constraint) = call.invocant.kind, constraint.name.text == "Hash",
			let arguments = constraint.arguments, arguments.list.arguments.count == 2,
			case .positional(let valueExpression) = arguments.list.arguments[0],
			case .positional(let keyExpression) = arguments.list.arguments[1],
			let native = runtime.findRoutine(Runtime.objectHashVariableRoutineName)
		else {
			return false
		}
		var contents: [Expr] = []
		for argument in call.arguments.arguments {
			guard case .positional(let expression) = argument else {
				return false
			}
			contents.append(expression)
		}
		let mark = nextRegister
		let window = try allocate(2 + contents.count, at: position)
		try emitValue(keyExpression, into: window, &runtime)
		try emitValue(valueExpression, into: window.advanced(by: 1), &runtime)
		for (index, expression) in contents.enumerated() {
			try emitExpression(expression, into: window.advanced(by: index + 2), &runtime)
		}
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 2 + contents.count)
		builder.emit(.move, target, window)
		release(to: mark)
		return true
	}

	// MARK: Flip-flop

	// `a ff b` and its seven relatives. The operator is off until its left
	// side accepts the topic, and then on until its right side does; while
	// it is on it gives the number of the turn, counted from 1, and `Nil`
	// while it is off. A `^` on a side leaves out the turn that side
	// accepted. `ff` asks its right side in the turn that switched it on
	// as well, `fff` only from the next one; a star on the right never
	// switches off.
	//
	// Whether the operator is on is kept like a `state` variable without a
	// name declared where the operator stands (`TreeSurvey.stateSites`):
	// in a cell of one clone of the block around it. The cell holds the
	// number of the turn, and nothing true while the operator is off.
	@inline(never)
	mutating func emitFlipFlop(_ reference: OperatorReference, _ left: Expr, _ right: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = reference.range.lowerBound
		let symbol = reference.canonicalSymbol
		let excludesStart = symbol.hasPrefix("^")
		let excludesEnd = symbol.hasSuffix("^")
		let asksEndLater = symbol.contains("fff")
		var neverEnds = false
		if case .term(let star) = right.kind, star == "*" {
			neverEnds = true
		}
		guard let topicHome = locate("$_") else {
			throw internalError("A flip-flop has no topic", at: position)
		}
		let mark = nextRegister
		let cell = try allocate(at: position)
		let topic = try allocate(at: position)
		let answer = try allocate(at: position)
		let pattern = try allocate(at: position)
		if let home = locate(CodeGenerator.stateHomeName(anonymousAt: position)) {
			// Made when the scope around this block was entered.
			emitLoad(home, into: cell)
		} else {
			let storage = try makeStateStorage(name: Sigil.scalar.rawValue, type: nil, at: position, &runtime)
			let pooled = builder.constant(rooted: storage)
			builder.emit(.loadConst, cell, pooled)
		}
		emitLoadVariable("$_", topicHome, into: topic)
		builder.emit(.decont, topic, topic)

		let running = builder.newLabel()
		let off = builder.newLabel()
		let first = builder.newLabel()
		let end = builder.newLabel()
		setLine(position)
		builder.emit(.decont, answer, cell)
		builder.emitJump(.jumpIfTrue, answer, to: running)

		// Off: the left side decides whether this turn switches on.
		try emitFlipFlopTest(left, topic, pattern, at: position, into: answer, &runtime)
		builder.emitJump(.jumpIfFalse, answer, to: off)
		builder.emitLoadInt(answer, 1)
		builder.emit(.assign, cell, answer)
		if !asksEndLater && !neverEnds {
			try emitFlipFlopTest(right, topic, pattern, at: position, into: answer, &runtime)
			builder.emitJump(.jumpIfFalse, answer, to: first)
			// On and off in the same turn.
			builder.emitLoadInt(answer, 0)
			builder.emit(.assign, cell, answer)
			if excludesEnd {
				builder.emitJump(to: off)
			}
		}
		builder.bind(first)
		if excludesStart {
			builder.emitJump(to: off)
		} else {
			builder.emitLoadInt(target, 1)
			builder.emitJump(to: end)
		}

		// On: the right side decides whether this turn is the last.
		builder.bind(running)
		if neverEnds {
			builder.emit(.preInc, target, cell)
			builder.emitJump(to: end)
		} else {
			try emitFlipFlopTest(right, topic, pattern, at: position, into: answer, &runtime)
			setLine(position)
			builder.emit(.preInc, target, cell)
			builder.emitJump(.jumpIfFalse, answer, to: end)
			builder.emitLoadInt(answer, 0)
			builder.emit(.assign, cell, answer)
			if !excludesEnd {
				builder.emitJump(to: end)
			}
		}
		builder.bind(off)
		builder.emit(.loadNil, target)
		builder.bind(end)
		release(to: mark)
	}

	// Asks one side of a flip-flop about the topic: a smartmatch of the
	// topic against it, with the topic as `$_` while the side is computed.
	@inline(never)
	mutating func emitFlipFlopTest(_ side: Expr, _ topic: Register, _ pattern: Register, at position: Int, into answer: Register, _ runtime: inout Runtime) throws {
		let operand = CodeGenerator.patternOperand(side)
		try emitSmartmatchOperand(operand, topic: topic, into: pattern, &runtime)
		try emitSmartmatch(negated: false, topic, pattern, at: position, into: answer, &runtime)
	}

	// MARK: Repetition

	// The name of the routine of the core prelude that repeats what a
	// piece of code gives: two arguments, the code and the number of times.
	static let repeatThunkRoutineName = "REPEAT-THUNK"

	// Tells whether the left side of `xx` gives the same value however
	// often it is computed, and computing it does nothing else: a literal
	// or a variable.
	static func repeatsOneValue(_ expression: Expr) -> Bool {
		switch expression.kind {
		case .integer, .decimal, .floating, .string, .typeName, .wordList, .variable:
			return true
		default:
			return false
		}
	}

	// `a xx n`: the left side is computed anew for every repetition. A
	// left side that is one value is handed to the library with the
	// number, which makes a sequence that holds nothing but the two. Any
	// other left side becomes code of its own, a closure over where it
	// stands, which a routine of the core prelude calls as often as
	// needed; that routine is code of the language, so whatever the left
	// side throws or takes passes through it like through any call.
	//
	// Returns false, having emitted nothing, when the library lacks the
	// routine this takes; the operator is then compiled like any other.
	@inline(never)
	mutating func emitRepetition(_ reference: OperatorReference, _ left: Expr, _ right: Expr, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		let position = reference.range.lowerBound
		if CodeGenerator.repeatsOneValue(left) {
			guard let native = runtime.findRoutine(Runtime.repeatValueRoutineName) else {
				return false
			}
			let mark = nextRegister
			let window = try allocate(2, at: position)
			try emitValue(left, into: window, &runtime)
			builder.emit(.decont, window, window)
			try emitValue(right, into: window.advanced(by: 1), &runtime)
			setLine(position)
			builder.emitCallNative(native, window, argumentCount: 2)
			builder.emit(.move, target, window)
			release(to: mark)
			return true
		}
		guard let routine = coreRoutine(named: CodeGenerator.repeatThunkRoutineName, runtime) else {
			return false
		}
		let statement = Statement(kind: .expression(left), range: left.range)
		let function = try compileDetachedStatement(statement, name: "", at: left.range.lowerBound, &runtime)
		let mark = nextRegister
		let window = try allocate(3, at: position)
		emitLoad(.constant(routine), into: window)
		setLine(position)
		emitClosure(function, into: window.advanced(by: 1))
		try emitValue(right, into: window.advanced(by: 2), &runtime)
		setLine(position)
		builder.emitCall(window, argumentCount: 2)
		builder.emit(.move, target, window)
		release(to: mark)
		return true
	}

	// MARK: Assignment forms of operators that are no plain "apply, store"

	// `^^=`, `xor=`, `andthen=`, `notandthen=`, `orelse=` and `,=`. Returns
	// false, having emitted nothing, for every other operator.
	@inline(never)
	mutating func emitSpecialAssignmentForm(_ compound: CompoundAssignment, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		let symbol = compound.baseOperator.canonicalSymbol
		if symbol == "^^" || symbol == "xor" {
			try emitExclusiveOrAssignment(compound, into: target, &runtime)
			return true
		}
		if CodeGenerator.definednessOperators.contains(symbol) {
			try emitDefinednessAssignment(compound, into: target, &runtime)
			return true
		}
		if symbol == "," {
			try emitCommaAssignment(compound, into: target, &runtime)
			return true
		}
		return false
	}

	// `target ^^= value`: both sides are evaluated. The target is given
	// the one of the two that is true; `Nil` when both are; the value
	// when neither is.
	@inline(never)
	mutating func emitExclusiveOrAssignment(_ compound: CompoundAssignment, into target: Register, _ runtime: inout Runtime) throws {
		let position = compound.operatorRange.lowerBound
		if isReadonlyTarget(compound.target) {
			try emitValue(compound.value, into: target, &runtime)
			setLine(position)
			builder.emitCallNative(runtime.intrinsics.readonlyAssignment, target, argumentCount: 0)
			return
		}
		try emitExpression(compound.target, into: target, &runtime)
		let mark = nextRegister
		let left = try allocate(2, at: position)
		let right = left.advanced(by: 1)
		try emitValue(compound.value, into: right, &runtime)
		setLine(position)
		builder.emit(.decont, left, target)
		let takeRight = builder.newLabel()
		let store = builder.newLabel()
		builder.emitJump(.jumpIfFalse, left, to: takeRight)
		builder.emitJump(.jumpIfFalse, right, to: store)
		builder.emit(.loadNil, left)
		builder.emitJump(to: store)
		builder.bind(takeRight)
		builder.emit(.move, left, right)
		builder.bind(store)
		try emitStore(left, into: target, of: compound.target, at: position, &runtime)
		release(to: mark)
	}

	// `target andthen= value` assigns when the target is defined,
	// `notandthen=` and `orelse=` when it is not; otherwise the right side
	// is not evaluated and nothing is stored, so a target that cannot be
	// assigned to is no error then. Unlike the operators themselves, the
	// assignment forms give the right side no topic and call no block
	// written there: the value is assigned as it is. Where nothing is
	// assigned, `orelse=` gives the target and the other two the empty
	// slip.
	@inline(never)
	mutating func emitDefinednessAssignment(_ compound: CompoundAssignment, into target: Register, _ runtime: inout Runtime) throws {
		let position = compound.operatorRange.lowerBound
		let symbol = compound.baseOperator.canonicalSymbol
		try emitExpression(compound.target, into: target, &runtime)
		setLine(position)
		let mark = nextRegister
		let value = try allocate(at: position)
		let run = builder.newLabel()
		let end = builder.newLabel()
		let empty = builder.constant(rooted: runtime.emptyValue)
		switch symbol {
		case "andthen":
			try emitDefinedJump(target, to: run, whenDefined: true, at: position, &runtime)
			// Asked and found undefined: a `Failure` is handled by that,
			// which the test of its truth sees to.
			builder.emit(.toBool, value, target)
			builder.emit(.loadConst, target, empty)
			builder.emitJump(to: end)
		case "notandthen":
			let skip = builder.newLabel()
			try emitDefinedJump(target, to: skip, whenDefined: true, at: position, &runtime)
			builder.emit(.toBool, value, target)
			builder.emitJump(to: run)
			builder.bind(skip)
			builder.emit(.loadConst, target, empty)
			builder.emitJump(to: end)
		default:
			try emitDefinedJump(target, to: end, whenDefined: true, at: position, &runtime)
			builder.emit(.toBool, value, target)
		}
		builder.bind(run)
		try emitValue(compound.value, into: value, &runtime)
		setLine(position)
		try emitStore(value, into: target, of: compound.target, at: position, &runtime)
		builder.bind(end)
		release(to: mark)
	}

	// `target ,= value`: the target is assigned the list of itself and the
	// value. The target is written out twice, which only a variable can
	// be unnoticed.
	@inline(never)
	mutating func emitCommaAssignment(_ compound: CompoundAssignment, into target: Register, _ runtime: inout Runtime) throws {
		let position = compound.operatorRange.lowerBound
		guard case .variable(let variable) = compound.target.kind else {
			throw notYetImplemented("The assignment operator ,= on anything but a variable", at: position)
		}
		let whole = compound.target.range.union(compound.value.range)
		let list = Expr(kind: .listInfix(compound.baseOperator, [compound.target, compound.value]), range: whole)
		let assignment = Assignment(
			kind: variable.sigil == .scalar ? .item : .list,
			target: compound.target,
			value: list,
			operatorRange: compound.operatorRange
		)
		try emitExpression(Expr(kind: .assignment(assignment), range: whole), into: target, &runtime)
	}

	// MARK: The method EVAL

	// `$text.EVAL`: the text compiled where the call stands, like
	// `EVAL $text`. Returns false, having emitted nothing, for a call
	// with arguments and in a runtime that has no compiler: such a call
	// is a method call like any other.
	@inline(never)
	mutating func emitEvalMethod(_ call: MethodCall, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard call.arguments.arguments.isEmpty else {
			return false
		}
		let arguments = ArgumentList(arguments: [.positional(call.invocant)], range: call.arguments.range)
		let routine = Call(name: Name("EVAL"), nameRange: call.nameRange, arguments: arguments)
		return try emitEval(routine, at: position, into: target, &runtime)
	}

	// MARK: Return types

	// Checks the value in a register against the type a routine wrote
	// after `-->`. `Nil` and a failure pass; anything else that does not
	// fit ends the routine with the failure of a return value of the
	// wrong type.
	@inline(never)
	mutating func emitReturnTypeCheck(_ value: Register, _ constraint: TypeConstraint, at position: Int, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.returnTypeCheckRoutineName) else {
			return
		}
		var definedness: Int64 = 0
		switch constraint.definedness {
		case .defined?:
			definedness = 1
		case .undefined?:
			definedness = 2
		case .any?, nil:
			break
		}
		// The type the runtime is handed: a type object the generator
		// can name, or nil for one that lies in a register when the code
		// runs.
		var type: TypeID? = nil
		let late = lateType(constraint, runtime)
		if let kept = constraint.native {
			// The values of a native type are those of the type it keeps,
			// and nothing else passes.
			switch kept {
			case .int:
				type = .int
			case .num:
				type = .num
			case .str:
				type = .str
			}
			definedness = 3
		} else if constraint.arguments != nil {
			// `Positional[Int]`, `Array[Str]`: what is positional, or an
			// array, with elements of the type; the runtime asks the
			// value what its elements are.
			var bare = constraint
			bare.definedness = nil
			type = try writtenContainerType(bare, &runtime)
		} else if constraint.name.text == CodeGenerator.composingClassTypeName, let found = currentClass {
			// In a class the type is the class itself.
			type = found
		} else if late != nil {
			type = nil
		} else if constraint.coercionSource != nil {
			// The type that coerces, which the runtime carries out. What
			// the type asks about being defined is part of it.
			type = try ensureWrittenType(constraint, from: lexicalScope, &runtime)
			definedness = 0
		} else {
			guard let found = typeID(named: constraint.name.text, runtime) else {
				throw notYetImplemented("The type '\(constraint.name.text)'", at: constraint.range.lowerBound)
			}
			// A subset is asked with its condition; so is one of a type
			// that narrows or coerces.
			type = found
		}
		let mark = nextRegister
		let window = try allocate(4, at: position)
		builder.emit(.move, window, value)
		if let type {
			let wanted = builder.constant(typeObject: type)
			builder.emit(.loadConst, window.advanced(by: 1), wanted)
			let written = builder.constant(string: constraint.text)
			builder.emit(.loadConst, window.advanced(by: 3), written)
		} else if let late {
			try emitLateType(late, written: constraint, into: window.advanced(by: 1))
			// The message names the type found then.
			builder.emit(.loadNil, window.advanced(by: 3))
			if constraint.coercionSource != nil {
				// `--> T()`, `--> T:D()`: the runtime makes the coercion
				// into the type it finds, from anything.
				definedness += 4
			}
		}
		builder.emitLoadInt(window.advanced(by: 2), definedness)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 4)
		// What the routine gives: the value, or what a coercion made.
		builder.emit(.move, value, window)
		release(to: mark)
	}

	// MARK: Routines and methods of the core prelude

	// A routine of the core prelude by its name: what a call by name
	// means when neither the program nor a module it uses declared a
	// routine of the name.
	func coreRoutine(named name: String, _ runtime: borrowing Runtime) -> Value? {
		runtime.exportedRoutine(named: name, ofModule: Compiler.coreModule)
	}

	// A routine of the library written in Swift as a value: code the
	// runtime makes once and keeps, which passes its arguments on. Nil
	// for the words a call by name gives a meaning of its own, which
	// have no routine to stand for them, and for a name the library does
	// not have.
	@inline(never)
	func builtinRoutineValue(named name: String, _ runtime: inout Runtime) -> Value? {
		if CodeGenerator.wordsWithoutRoutineValue.contains(name) {
			return nil
		}
		return runtime.routineValue(named: name)
	}

	// The type a class of a unit of the core prelude stands for, when
	// its name says so: `RakuKit::Core::Any` stands for `Any`. Nil for
	// every other class and every other unit.
	func coreExtensionTarget(of declaration: ClassDeclaration, _ runtime: borrowing Runtime) -> TypeID? {
		guard extendsCoreTypes else {
			return nil
		}
		let name = declaration.name.text
		guard name.hasPrefix(Compiler.coreExtensionPrefix) else {
			return nil
		}
		return runtime.findType(named: String(name.dropFirst(Compiler.coreExtensionPrefix.count)))
	}
}
