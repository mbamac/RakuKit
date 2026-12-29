// The code generator: types that narrow or coerce where a parameter, a
// variable or a subset is typed with one (`Int()`, `Int(Str)`,
// `Int:D(Str)`, a subset of such a type), and the condition written after
// a variable (`my $x where * > 0`).
//
// The runtime keeps each such type as a type of its own
// (`Runtime.coercionType`). What the generator asks about one while it only
// looks at a signature (`writtenBindingType`, `isCoerced`) is answered from
// the way the type is written, so that it does not matter whether the
// type has been made yet; the type is made where code that uses it is
// emitted.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// MARK: What a written type stands for

	// The one type of the hierarchy whose values a written constraint
	// takes, as the binding of a call compares types: see
	// `Runtime.bindingType(of:)`. Nil for a coercion whose target and
	// source are not related; the code of the callee then checks the
	// argument.
	func writtenBindingType(_ constraint: TypeConstraint, from scope: ScopeID, _ runtime: borrowing Runtime) throws -> TypeID? {
		guard let found = typeID(named: constraint.name.text, from: scope, runtime) else {
			throw notYetImplemented("The type '\(constraint.name.text)'", at: constraint.range.lowerBound)
		}
		guard let target = runtime.bindingType(of: found) else {
			return nil
		}
		guard let written = constraint.coercionSource else {
			return target
		}
		guard let source = try writtenBindingType(written, from: scope, runtime) else {
			return nil
		}
		if source == .mu || runtime.types.isSubtype(target, of: source) {
			return source
		}
		if runtime.types.isSubtype(source, of: target) {
			return target
		}
		return nil
	}

	// Tells whether a value typed with a constraint may have to be turned
	// into another, or is asked about by more than its type: the
	// constraint is written as a coercion, or names a subset of a type
	// that narrows or coerces.
	func isCoerced(_ constraint: TypeConstraint?, _ runtime: borrowing Runtime) -> Bool {
		guard let constraint, constraint.native == nil, constraint.arguments == nil else {
			return false
		}
		if constraint.coercionSource != nil {
			return true
		}
		guard let found = typeID(named: constraint.name.text, runtime) else {
			return false
		}
		return runtime.isCoercionType(runtime.types.subsetBase(of: found))
	}

	// The type of the runtime a constraint written with a source, or with
	// `:D` or `:U`, stands for; the type its name stands for otherwise.
	// Made on the way when nobody has asked for it yet.
	//
	// `asSource` reads the type between the parentheses of a coercion,
	// which may be a native one (`Str(int)`): no value is of such a type,
	// so the coercion takes its type object and nothing else from there.
	@inline(never)
	mutating func ensureWrittenType(
		_ constraint: TypeConstraint, from scope: ScopeID, _ runtime: inout Runtime, asSource: Bool = false
	) throws -> TypeID {
		guard constraint.arguments == nil, asSource || constraint.native == nil else {
			throw notYetImplemented("The type '\(constraint.text)' here", at: constraint.range.lowerBound)
		}
		guard let found = typeID(named: constraint.name.text, from: scope, runtime) else {
			throw notYetImplemented("The type '\(constraint.name.text)'", at: constraint.range.lowerBound)
		}
		let definedness = CodeGenerator.descriptorDefinedness(of: constraint)
		guard let written = constraint.coercionSource else {
			if definedness == .any {
				return found
			}
			return runtime.coercionType(target: found, definedness: definedness, source: .null)
		}
		let source = try ensureWrittenType(written, from: scope, &runtime, asSource: true)
		return runtime.coercionType(target: found, definedness: definedness, source: source)
	}

	// The type that narrows or coerces a constraint stands for, when it
	// does: the one it is written as, or the one a subset it names
	// refines. Nil for every other constraint.
	@inline(never)
	mutating func coercionType(of constraint: TypeConstraint?, _ runtime: inout Runtime) throws -> TypeID? {
		guard isCoerced(constraint, runtime), let constraint else {
			return nil
		}
		if constraint.coercionSource != nil {
			return try ensureWrittenType(constraint, from: lexicalScope, &runtime)
		}
		guard let found = typeID(named: constraint.name.text, runtime) else {
			return nil
		}
		return runtime.types.subsetBase(of: found)
	}

	// MARK: A coercion type as a value

	// `Str(Any)`, `Int()` where a value is expected: the type object of
	// the type the runtime keeps for that coercion. There is one such
	// type for each target and source, so the type written twice is the
	// same object, and the same a hash answers when asked for the type of
	// its keys. `source` is the expression between the parentheses, the
	// name of a type, alone or with `:D` or `:U`; nil for empty
	// parentheses, which take anything.
	@inline(never)
	mutating func emitCoercionTypeValue(_ wanted: TypeID, from source: Expr?, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		var sourceType = TypeID.any
		switch source?.kind {
		case nil:
			break
		case .typeName(let name):
			guard let found = typeID(named: name.text, runtime) else {
				throw notYetImplemented("The type '\(name.text)'", at: position)
			}
			sourceType = found
		case .definiteType(let constraint) where constraint.arguments == nil:
			sourceType = try ensureWrittenType(constraint, from: lexicalScope, &runtime)
		default:
			throw notYetImplemented("Coercion types from a type with arguments", at: position)
		}
		let made = runtime.coercionType(target: wanted, definedness: .any, source: sourceType)
		let pooled = builder.constant(typeObject: made)
		builder.emit(.loadConst, target, pooled)
	}

	// A coercion type the parser has read as one (`Int(Str)`, `Int()`,
	// `Int:D(Cool)`, `A(B(C))`): the same type object a constraint written
	// that way stands for, so the term and the type of a parameter are
	// one type.
	@inline(never)
	mutating func emitCoercionTypeTerm(_ constraint: TypeConstraint, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		if hasLateType(constraint, runtime) {
			try emitLateCoercionType(constraint, at: position, into: target, &runtime)
			return
		}
		let made = try ensureWrittenType(constraint, from: lexicalScope, &runtime)
		setLine(position)
		let pooled = builder.constant(typeObject: made)
		builder.emit(.loadConst, target, pooled)
	}

	// Tells whether a written type, or the source of its coercion at any
	// depth, is a type known only when the code runs.
	func hasLateType(_ constraint: TypeConstraint, _ runtime: borrowing Runtime) -> Bool {
		if lateType(constraint, runtime) != nil {
			return true
		}
		guard let source = constraint.coercionSource else {
			return false
		}
		return hasLateType(source, runtime)
	}

	// `T()`, `T(S)`, `Int(T)` where a name is a type known only when the
	// code runs (a type parameter of a role): the coercion is made, or
	// found, by the runtime from the types the names stand for then.
	@inline(never)
	mutating func emitLateCoercionType(_ constraint: TypeConstraint, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.coercionTypeOfRoutineName), let source = constraint.coercionSource else {
			throw notYetImplemented("The type '\(constraint.text)' here", at: position)
		}
		let mark = nextRegister
		let window = try allocate(3, at: position)
		var bare = constraint
		bare.coercionSource = nil
		bare.definedness = nil
		if let late = lateType(bare, runtime) {
			try emitLateType(late, written: bare, into: window)
		} else {
			let found = try ensureWrittenType(bare, from: lexicalScope, &runtime)
			let pooled = builder.constant(typeObject: found)
			builder.emit(.loadConst, window, pooled)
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
		builder.emitLoadInt(window.advanced(by: 1), definedness)
		if source.coercionSource != nil {
			// A coercion again: the same question one level in.
			try emitCoercionTypeTerm(source, at: position, into: window.advanced(by: 2), &runtime)
		} else if let late = lateType(source, runtime) {
			try emitLateType(late, written: source, into: window.advanced(by: 2))
		} else {
			let found = try ensureWrittenType(source, from: lexicalScope, &runtime, asSource: true)
			let pooled = builder.constant(typeObject: found)
			builder.emit(.loadConst, window.advanced(by: 2), pooled)
		}
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 3)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// `Int(Str)("8")`: a coercion type called like a routine turns its
	// argument the way a place typed with it does. The routine a call of a
	// type's name compiles into does that for a type object that is a
	// coercion; it gets the type in front of the arguments, which go as
	// they are written.
	@inline(never)
	mutating func emitCoercionTypeCall(_ invocation: Invocation, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard let native = runtime.findRoutine(Runtime.coercionRoutineName) else {
			return false
		}
		let arguments = ArgumentList(
			arguments: [.positional(invocation.callee)] + invocation.arguments.arguments,
			range: invocation.arguments.range
		)
		try emitCall(.native(native), arguments, at: position, into: target, &runtime)
		return true
	}

	// `E::key(1)`: the value of an enumeration called with arguments is
	// its enumeration called with them, `E(1)`. An enumeration has no
	// body that could hold a routine, so a name in its package that is
	// called can only be a key. Returns false, having emitted nothing,
	// for a name whose package is no enumeration.
	@inline(never)
	mutating func emitEnumMemberCall(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		var parts = call.name.parts
		guard parts.count >= 2 else {
			return false
		}
		parts.removeLast()
		let owner = Name(parts: parts)
		guard let type = typeID(named: owner.text, runtime), type != .bool, CodeGenerator.isEnumeration(type, runtime),
			let native = runtime.findRoutine(Runtime.coercionRoutineName)
		else {
			return false
		}
		let wanted = Expr(kind: .typeName(owner), range: call.nameRange)
		let arguments = ArgumentList(arguments: [.positional(wanted)] + call.arguments.arguments, range: call.arguments.range)
		try emitCall(.native(native), arguments, at: position, into: target, &runtime)
		return true
	}

	// MARK: Parameters

	// What a parameter typed with a coercion does with its argument before
	// anything else looks at it: the value in `register` is replaced by
	// what the type makes of it. An argument the type does not take fails
	// the call, or, in a `multi` candidate, which then has the record of
	// its call in `record`, hands the call on to the next candidate.
	@inline(never)
	//
	// `refusingJunctions` says that the parameter is one of a routine, at
	// its start, and takes one value: a junction passed for it is handed
	// back to be taken apart before anything is converted.
	mutating func emitParameterCoercion(
		_ parameter: Parameter, _ register: Register, record: Register?, refusingJunctions: Bool = false, _ runtime: inout Runtime
	) throws {
		if let written = parameter.type, written.coercionSource != nil, lateType(written, runtime) != nil {
			// A coercion into a type known only when the code runs
			// (`T() $v` in a role): the check of the late type converts.
			return
		}
		guard let coercion = try coercionType(of: parameter.type, &runtime) else {
			return
		}
		let position = parameter.range.lowerBound
		switch parameter.kind {
		case .slurpy, .capture:
			throw notYetImplemented("A coercion type on a parameter that collects arguments", at: position)
		case .positional, .named:
			break
		}
		guard (parameter.variable?.sigil ?? parameter.anonymousSigil ?? .scalar) == .scalar, !parameter.subSignatureInBrackets else {
			// In front of `@`, `%` or `&` the type is that of the
			// elements, which the binding asked the argument about:
			// nothing is converted.
			return
		}
		guard let native = runtime.findRoutine(Runtime.coerceArgumentRoutineName) else {
			throw notYetImplemented("Coercion types", at: position)
		}
		if refusingJunctions {
			try emitJunctionRefusal(register, at: position)
		}
		let passed = builder.newLabel()
		let mark = nextRegister
		let window = try allocate(4, at: position)
		// A role as the target is stood in for by its class, which the
		// conversion asks: the class is made, and the role composed into
		// it, before the first argument is converted.
		let target = runtime.types.subsetBase(of: runtime.coercionTarget(of: coercion))
		if runtime.types.isRole(target) {
			let role = builder.constant(typeObject: target)
			builder.emit(.loadConst, window, role)
			try emitPunIfRole(window, at: position, &runtime)
		}
		builder.emit(.move, window, register)
		let typeObject = builder.constant(typeObject: coercion)
		builder.emit(.loadConst, window.advanced(by: 1), typeObject)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 2)
		builder.emitJumpIfPresent(window, to: passed)
		// Not taken: the failure of a condition, with the type as what
		// was expected.
		if let record {
			builder.emit(.move, window, record)
		} else {
			builder.emit(.loadNil, window)
		}
		let name = builder.constant(string: parameter.variable?.text ?? parameter.sigilless?.name ?? "<anon>")
		builder.emit(.loadConst, window.advanced(by: 1), name)
		builder.emit(.move, window.advanced(by: 2), register)
		if parameter.type?.coercionSource != nil, let refused = runtime.findRoutine(Runtime.coercionRefusedRoutineName) {
			// The failure of an argument of the wrong type, which names
			// the coercion as the runtime does.
			builder.emit(.loadConst, window.advanced(by: 3), typeObject)
			builder.emitCallNative(refused, window, argumentCount: 4)
		} else {
			// A subset of a type that narrows or coerces: the failure of
			// a condition, under the name of the subset.
			let expected = builder.constant(string: parameter.type?.coercionSource != nil ? (parameter.type?.text ?? "") : (parameter.type?.name.text ?? ""))
			builder.emit(.loadConst, window.advanced(by: 3), expected)
			builder.emitCallNative(runtime.roleIntrinsics.constraintFailed, window, argumentCount: 4)
		}
		if let record {
			// The native has found another candidate to try: it runs in
			// a frame above this one, and what it returns is what this
			// call returns.
			builder.emitDispatch(window, arguments: record)
			builder.emit(.ret, window)
		}
		builder.bind(passed)
		builder.emit(.move, register, window)
		release(to: mark)
	}

	// Tells whether a parameter is written as a coercion into a native
	// type (`int() $x`). Such a parameter is described to the binding
	// without its native type, so that the argument reaches the code
	// below instead of being refused as no native value.
	func coercesIntoNative(_ parameter: Parameter) -> Bool {
		guard let written = parameter.type else {
			return false
		}
		return written.native != nil && written.coercionSource != nil && written.arguments == nil
	}

	// A parameter written as a coercion into a native type: the argument
	// in `register` goes to the coercion, which fails for every value its
	// source takes, since what a conversion gives is an object and never
	// a native value. An argument the source does not take is left to
	// what follows.
	@inline(never)
	mutating func emitNativeParameterCoercion(_ parameter: Parameter, _ register: Register, _ runtime: inout Runtime) throws {
		guard coercesIntoNative(parameter), let written = parameter.type, let from = written.coercionSource,
			let target = typeID(named: written.name.text, runtime)
		else {
			return
		}
		let position = parameter.range.lowerBound
		guard let native = runtime.findRoutine(Runtime.coerceArgumentRoutineName) else {
			throw notYetImplemented("Coercion types", at: position)
		}
		let source = try ensureWrittenType(from, from: lexicalScope, &runtime, asSource: true)
		let coercion = runtime.coercionType(target: target, definedness: .any, source: source)
		let mark = nextRegister
		let window = try allocate(2, at: position)
		builder.emit(.move, window, register)
		let typeObject = builder.constant(typeObject: coercion)
		builder.emit(.loadConst, window.advanced(by: 1), typeObject)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 2)
		release(to: mark)
	}

	// A scalar parameter declared `is rw` takes a variable: an argument
	// that is a value without a container fails the call where the
	// parameter is bound, not where the routine first assigns to it.
	@inline(never)
	mutating func emitWritableCheck(_ register: Register, name: String, at position: Int, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.writableArgumentRoutineName) else {
			return
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		builder.emit(.move, window, register)
		let pooled = builder.constant(string: name)
		builder.emit(.loadConst, window.advanced(by: 1), pooled)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 2)
		release(to: mark)
	}

	// MARK: Methods that ask about the container

	// `.VAR`, and `.raku` on something that may sit in a container: a
	// method is handed its invocant without the container, so these two go
	// to routines of the runtime, with the invocant as it is. Returns
	// false, with nothing emitted, for a call that is an ordinary method
	// call after all.
	@inline(never)
	mutating func emitContainerMethod(_ call: MethodCall, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		var routine = Runtime.variableObjectRoutineName
		// Parentheses around one expression change nothing about its
		// container, so `(${ … }).raku` asks about what stands inside. The
		// expression is emitted without them: a statement list gives its
		// value, not its container.
		var subject = call.invocant
		while case .parentheses(let statements) = subject.kind, statements.count == 1, statements[0].labels.isEmpty,
			case .expression(let inner) = statements[0].kind
		{
			subject = inner
		}
		if call.name != "VAR" {
			// What is written as a value where it stands is in no
			// container, whatever it is.
			switch subject.kind {
			case .variable(let variable):
				guard variable.sigil == .scalar else {
					return false
				}
			case .subscripted, .dimensionSubscript, .methodCall, .call, .contextualizer, .termName, .invocation, .indirectMethodCall:
				break
			case .assignment(let assignment):
				// An assignment of one item gives the container it
				// assigned to. So does one to an element, which takes the
				// whole list to its right; to a slice it gives a list,
				// which is in no container. One to a list of targets, an
				// array or a hash gives that.
				if case .list = assignment.kind {
					guard case .subscripted = assignment.target.kind else {
						return false
					}
				}
			case .declaration(let declaration):
				// `(my $x = …)`: the variable. Bound, it is whatever it
				// was bound to.
				guard declaration.variable.sigil == .scalar, case .assign(_)? = declaration.initializer else {
					return false
				}
			case .anonymousVariable(let declaration):
				guard declaration.sigil == .scalar, case .assign(_)? = declaration.initializer else {
					return false
				}
			default:
				return false
			}
			routine = Runtime.itemFormRoutineName
		} else if case .variable(let variable) = subject.kind, variable.sigil == .scalar, !isBoxed(variable.text),
			keptArgumentParameters.isEmpty || !keepsArgument(variable.text)
		{
			// A variable written with `$` is a `Scalar` also where the
			// code keeps its value without a container (a parameter). One
			// bound with `:=`, and a parameter declared `is raw` or
			// `is rw`, is whatever it was bound to.
			routine = Runtime.scalarVariableObjectRoutineName
		}
		guard let native = runtime.findRoutine(routine) else {
			return false
		}
		if call.name == "VAR" {
			// `$.name.VAR` is a `Scalar` whatever the method gives.
			try emitVariableSubject(subject, into: target, &runtime)
		} else {
			try emitExpression(subject, into: target, &runtime)
		}
		setLine(call.nameRange.lowerBound)
		builder.emitCallNative(native, target, argumentCount: 1)
		return true
	}

	// MARK: Variables

	// The late type a variable is declared with (`my T $y` under a type
	// parameter `T`, `my ::?CLASS $c` in a role), told by the scope alone:
	// a declaration stands in the scope that knows the name.
	func declaredLateType(_ type: TypeConstraint) -> LateType? {
		guard type.native == nil, type.arguments == nil else {
			return nil
		}
		let name = type.name.text
		if name == CodeGenerator.composingClassTypeName {
			return currentClass == nil ? .composingClass : nil
		}
		return environment.isTypeCapture(named: name, from: lexicalScope) ? .capture(name) : nil
	}

	// Tells a container in a register the type it was declared with,
	// when that type is known only now. For a type the generator knows
	// nothing is emitted.
	@inline(never)
	mutating func emitLateContainerType(_ type: TypeConstraint?, of container: Register, at position: Int, _ runtime: inout Runtime) throws {
		guard let type, let late = declaredLateType(type), let native = runtime.findRoutine(Runtime.typedVariableRoutineName) else {
			return
		}
		let mark = nextRegister
		let window = try allocate(3, at: position)
		builder.emit(.move, window, container)
		try emitLateType(late, written: type, into: window.advanced(by: 1))
		var definedness: Int64 = 0
		switch type.definedness {
		case .defined?:
			definedness = 1
		case .undefined?:
			definedness = 2
		case .any?, nil:
			break
		}
		builder.emitLoadInt(window.advanced(by: 2), definedness)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 3)
		release(to: mark)
	}

	// `my T $y`, `my T @a` where `T` is known only when the code runs: the
	// container, made when the scope was entered, is told its type where
	// the declaration stands, in front of the initializer. Returns whether
	// the declaration is such a one.
	@inline(never)
	mutating func emitLateVariableType(_ declaration: VariableDeclaration, at position: Int, _ runtime: inout Runtime) throws -> Bool {
		guard let type = declaration.type, declaredLateType(type) != nil, let location = locate(declaration.variable.text) else {
			return false
		}
		let mark = nextRegister
		let holder = try allocate(at: position)
		emitLoadVariable(declaration.variable.text, location, into: holder)
		try emitLateContainerType(type, of: holder, at: position, &runtime)
		release(to: mark)
		return true
	}

	// The constraint of the containers of a variable declared with a type,
	// and the type whose type object they start with: for a coercion the
	// target, since that is what the variable holds.
	@inline(never)
	mutating func declaredVariableTypes(_ type: TypeConstraint, _ runtime: inout Runtime) throws -> (constraint: TypeID, initial: TypeID) {
		if declaredLateType(type) != nil {
			// Known only when the code runs: the container starts out
			// taking anything, and is told its type where the declaration
			// stands (`emitLateVariableType`).
			return (constraint: .mu, initial: .any)
		}
		if type.arguments != nil {
			if type.native == nil, type.coercionSource == nil, let role = typeID(named: type.name.text, runtime),
				runtime.types.isRole(role), let made = writtenRoleParameterization(type, of: role, &runtime)
			{
				// `my R[Int] $x`, `my R of Int $x`: a role with arguments
				// that are written out. What the variable takes is asked
				// of the role with its arguments, as a smartmatch asks.
				return (constraint: made, initial: made)
			}
			let made = try writtenContainerType(type, &runtime)
			return (constraint: made, initial: made)
		}
		// `my ::?CLASS $x` in a class without a name of its own: the
		// class around, which the generator has at hand.
		let named = type.name.text == CodeGenerator.composingClassTypeName ? currentClass : typeID(named: type.name.text, runtime)
		guard type.arguments == nil, type.native == nil, let found = named else {
			throw notYetImplemented("The type '\(type.text)'", at: type.range.lowerBound)
		}
		guard type.coercionSource != nil else {
			return (constraint: found, initial: found)
		}
		let coercion = try ensureWrittenType(type, from: lexicalScope, &runtime)
		return (constraint: coercion, initial: found)
	}

	// `our Int $x`, `our Int() $y`: the scalar variable of the package,
	// held to the type from here on. The package keeps one container for
	// the name, which may exist already; it is given the descriptor the
	// declaration stands for while the code is generated, and the type
	// object it starts with unless it holds a value. A native type and a
	// type known only when the code runs are not ones such a variable
	// can be declared with yet.
	@inline(never)
	mutating func emitGlobalTypedScalar(
		_ key: String, _ type: TypeConstraint, name: String, into register: Register, at position: Int, _ runtime: inout Runtime
	) throws {
		guard type.native == nil, declaredLateType(type) == nil else {
			throw notYetImplemented("Variables of this kind declared with the type '\(type.name.text)'", at: type.range.lowerBound)
		}
		let types = try declaredVariableTypes(type, &runtime)
		let initial = Value.object(runtime.types.typeObject(of: types.initial))
		let descriptor = runtime.makeDescriptor(
			constraint: types.constraint, defaultValue: initial, name: name,
			// What a coercion asks about being defined is asked of the
			// value it makes, by the coercion itself.
			definedness: type.coercionSource != nil ? .any : CodeGenerator.descriptorDefinedness(of: type))
		// Held by the scope of roots of the whole generation until the
		// container refers to it.
		runtime.heap.protect(.object(descriptor))
		let container = runtime.globalVariable(key)
		runtime.retype(container, with: descriptor)
		let pooled = builder.constant(rooted: container)
		builder.emit(.loadConst, register, pooled)
	}

	// `Array[Int]`, `Hash[Str:D]`, `Array[Array[Int]]` written as the type
	// of a variable: the type of the arrays or hashes whose elements are
	// of the one type between the brackets. It is made here, while the
	// code is generated, since the descriptor of the variable is a
	// constant that names it. Every other type with arguments (a role,
	// `Hash[Value, Key]`, an argument that is no name of a type) is not
	// one a variable can be declared with yet.
	@inline(never)
	mutating func writtenContainerType(_ type: TypeConstraint, _ runtime: inout Runtime) throws -> TypeID {
		let position = type.range.lowerBound
		guard let arguments = type.arguments, type.native == nil, type.coercionSource == nil,
			let base = typeID(named: type.name.text, runtime),
			base == .array || base == .hash || runtime.takesKeyType(base) || runtime.isNativeArrayBase(base)
				|| runtime.takesElementType(base) || runtime.takesReturnType(base) || runtime.takesValueType(base),
			arguments.list.arguments.count == 1, case .positional(let written) = arguments.list.arguments[0]
		else {
			throw notYetImplemented("The type '\(type.text)'", at: position)
		}
		var element: TypeID? = nil
		var definedness = ParameterInfo.Definedness.any
		switch written.kind {
		case .typeName(let name):
			element = typeID(named: name.text, runtime)
		case .parameterizedType(let inner):
			element = try writtenContainerType(inner, &runtime)
		case .definiteType(let inner):
			definedness = CodeGenerator.descriptorDefinedness(of: inner)
			if inner.arguments != nil {
				var bare = inner
				bare.definedness = nil
				element = try writtenContainerType(bare, &runtime)
			} else if inner.native == nil, inner.coercionSource == nil {
				element = typeID(named: inner.name.text, runtime)
			}
		case .coercionType(let inner) where inner.arguments == nil && inner.native == nil && !hasLateType(inner, runtime):
			// `Array[Int()]`: the elements are converted on their way in,
			// as those of `my Int() @a` are. What the coercion asks about
			// being defined is part of its own type.
			element = try ensureWrittenType(inner, from: lexicalScope, &runtime)
		default:
			break
		}
		guard let found = element else {
			throw notYetImplemented("The type '\(type.text)'", at: position)
		}
		if runtime.isNativeArrayBase(base) {
			// An array of native elements: the library keeps the type.
			// An element type that is not native fails the way the other
			// types made here do.
			return try runtime.nativeArrayType(element: .object(runtime.types.typeObject(of: found)))
		}
		if runtime.takesElementType(base) {
			// `Positional[Int]`: what is positional with elements of the
			// type.
			return try runtime.parameterizedPositionalType(base, element: found)
		}
		if runtime.takesReturnType(base) || runtime.takesValueType(base) {
			// `Callable[Int]`: code that says it returns the type; kept
			// in the same table. So is `Associative[Int]`.
			return try runtime.parameterizedPositionalType(base, element: found, definedness: definedness)
		}
		if base != .array, base != .hash {
			// A set, a bag or a mix of keys of one type: a class of its
			// own under the one named.
			return try runtime.parameterizedKeyedType(base, key: found)
		}
		return try runtime.parameterizedContainerType(base, element: found, definedness: definedness)
	}

	// A scalar variable declared without an initializer and without a
	// default, with a subset of a type that takes only instances: there is
	// nothing it could hold. A type written with `:D` itself is refused
	// when the declaration is read.
	@inline(never)
	func requireInitializer(for declaration: VariableDeclaration, _ runtime: borrowing Runtime) throws {
		guard declaration.initializer == nil, declaration.variable.sigil == .scalar, let type = declaration.type,
			type.native == nil, type.arguments == nil, type.coercionSource == nil, type.definedness == nil,
			let found = typeID(named: type.name.text, runtime)
		else {
			return
		}
		let base = runtime.types.subsetBase(of: found)
		guard base != found, runtime.isCoercionType(base), runtime.coercionDefinedness(of: base) == .defined else {
			return
		}
		throw SyntaxError(
			.custom(
				typeName: "X::Syntax::Variable::MissingInitializer",
				fields: [
					SyntaxError.Field("type", .string(type.text)),
					SyntaxError.Field("what", .string("variable")),
					SyntaxError.Field("implicit", .string("")),
					SyntaxError.Field("maybe", .undefined),
				],
				message: "Variable definition of type \(type.text) needs to be given an initializer"),
			at: declaration.variable.range.lowerBound,
			in: source)
	}

	// `my $x where condition`: the variable takes only values of its type
	// that meet the condition, the way a variable typed with a subset of
	// that type does. The subset is made here, without a name; its
	// condition is a closure made where the declaration stands, and the
	// container is told its new constraint there too. What the variable
	// holds at that moment is not asked about.
	@inline(never)
	mutating func emitVariableCondition(_ variable: Variable, _ clause: WhereClause, type: TypeConstraint?, at position: Int, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.constrainVariableRoutineName) else {
			throw notYetImplemented("'where' on a variable", at: position)
		}
		guard let location = locate(variable.text) else {
			throw internalError("Variable '\(variable.text)' has no storage", at: position)
		}
		var base = TypeID.any
		if let type {
			base = try declaredVariableTypes(type, &runtime).constraint
		}
		let subset = runtime.declareSubset(name: "<anon>", base: base)
		let function = try compileRefinement(clause, name: "<anon>", &runtime)
		setLine(position)
		let mark = nextRegister
		let window = try allocate(2, at: position)
		let pooled = builder.constant(typeObject: subset)
		builder.emit(.loadConst, window, pooled)
		emitClosure(function, into: window.advanced(by: 1))
		builder.emitCallNative(runtime.roleIntrinsics.setSubsetRefinement, window, argumentCount: 2)
		emitLoadVariable(variable.text, location, into: window)
		builder.emit(.loadConst, window.advanced(by: 1), pooled)
		builder.emitCallNative(native, window, argumentCount: 2)
		release(to: mark)
	}

	// MARK: Number literals of the wrong kind

	// The types a number literal is told apart by: a variable declared
	// with exactly one of them never takes a literal of another.
	static let plainNumericTypes: Set<String> = ["Int", "Num", "Rat", "Complex"]

	// Tells whether a variable is declared with one of those types and
	// nothing else: no `:D`, no coercion, no arguments.
	static func isPlainNumericType(_ type: TypeConstraint) -> Bool {
		type.native == nil && type.arguments == nil && type.coercionSource == nil && type.definedness == nil
			&& plainNumericTypes.contains(type.name.text)
	}

	// `$variable = literal`: refused while compiling when the variable is
	// declared `Int`, `Num`, `Rat` or `Complex`, or with the native `int`
	// or `num`, and the literal is a number of another of these kinds.
	// Only a literal standing alone is judged; anything computed fails
	// when the program runs.
	@inline(never)
	func checkLiteralAssignment(to target: Expr, _ value: Expr) throws {
		guard case .variable(let variable) = target.kind, variable.sigil == .scalar, variable.twigil == nil, !variable.isQualified,
			let scope = innermostProgramScope, let declaring = environment.declaringScope(of: variable.text, from: scope),
			let declared = numericVariables[declaring]?[variable.text]
		else {
			return
		}
		if let native = NativeType(rawValue: declared) {
			// A native variable: the same refusal as where it is declared.
			try checkNativeInitializer(native, variable, .assign(value), at: target.range.lowerBound)
			return
		}
		if declared.contains(CodeGenerator.coercedEntryMark) {
			// A variable declared with a coercion (`coercedNumericEntry`):
			// the kind it holds, the kinds its source takes, its type as
			// written.
			let parts = declared.split(separator: CodeGenerator.coercedEntryMark, omittingEmptySubsequences: false).map(String.init)
			guard parts.count == 3 else {
				return
			}
			let taken = Set(parts[1].split(separator: ",").map(String.init))
			try checkNumberLiteral(value, for: variable.text, declared: parts[0], written: parts[2], taken: taken)
			return
		}
		try checkNumberLiteral(value, for: variable.text, declared: declared)
	}

	// What separates the parts of the entry a variable declared with a
	// coercion has among the numeric variables; no name of a type holds
	// it.
	static let coercedEntryMark: Character = "|"

	// The entry among the numeric variables for a scalar declared with a
	// coercion into `Int`, `Num`, `Rat` or `Complex` (`my Int(Str) $x`):
	// a number literal of another of these kinds that the source does not
	// take either can never be assigned, which is known while compiling.
	// Nil for every other type, and for a source the generator cannot
	// name.
	func coercedNumericEntry(_ type: TypeConstraint, _ runtime: borrowing Runtime) -> String? {
		guard let source = type.coercionSource, type.native == nil, type.arguments == nil,
			CodeGenerator.plainNumericTypes.contains(type.name.text),
			source.coercionSource == nil, source.arguments == nil, source.native == nil, source.definedness == nil,
			!hasLateType(type, runtime), let sourceType = typeID(named: source.name.text, runtime)
		else {
			return nil
		}
		var taken: [String] = []
		for name in CodeGenerator.plainNumericTypes.sorted() where name != type.name.text {
			if let literal = runtime.findType(named: name), sourceType == .mu || runtime.typeConforms(literal, to: sourceType) {
				taken.append(name)
			}
		}
		let mark = String(CodeGenerator.coercedEntryMark)
		return type.name.text + mark + taken.joined(separator: ",") + mark + type.text
	}

	// The same for `my Type $variable = literal`.
	@inline(never)
	func checkLiteralInitializer(_ declaration: VariableDeclaration) throws {
		guard let type = declaration.type, declaration.variable.sigil == .scalar, case .assign(let value)? = declaration.initializer else {
			return
		}
		if CodeGenerator.isPlainNumericType(type) {
			try checkNumberLiteral(value, for: declaration.variable.text, declared: type.name.text)
			return
		}
		// A subset of one of those types that adds no condition takes
		// exactly what its base takes, which is known here.
		if !unrefinedSubsets.isEmpty, type.native == nil, type.arguments == nil, type.coercionSource == nil, type.definedness == nil,
			let base = unrefinedSubsets[type.name.text]
		{
			try checkNumberLiteral(value, for: declaration.variable.text, declared: base, written: type.name.text)
		}
	}

	// `declared` is the kind of number the variable holds; `written` the
	// name of its type where that is a subset of the kind or a coercion
	// into it; `taken` the other kinds the variable takes all the same,
	// to convert them.
	func checkNumberLiteral(
		_ value: Expr, for variable: String, declared: String, written: String? = nil, taken: Set<String> = []
	) throws {
		let literalType: String
		// The literal written as a value of the declared type, when that
		// is short to tell.
		var rewritten = ""
		switch value.kind {
		case .integer(let literal):
			literalType = "Int"
			if let number = literal.value {
				switch declared {
				case "Num":
					rewritten = "\(number)e0"
				case "Rat":
					rewritten = "\(number).0"
				case "Complex":
					rewritten = "<\(number)+0i>"
				default:
					break
				}
			}
		case .decimal(let literal):
			literalType = "Rat"
			let whole = String(literal.integerDigits.drop(while: { $0 == "0" }))
			var fraction = literal.fractionDigits
			while fraction.hasSuffix("0") {
				fraction.removeLast()
			}
			let integral = whole.isEmpty ? "0" : whole
			switch declared {
			case "Int":
				rewritten = integral
			case "Num" where integral.count + fraction.count <= 15:
				rewritten = fraction.isEmpty ? "\(integral)e0" : "\(integral).\(fraction)e0"
			case "Complex" where fraction.isEmpty:
				rewritten = "<\(integral)+0i>"
			default:
				break
			}
		case .floating(let literal):
			literalType = "Num"
			let truncated = literal.value.rounded(.towardZero)
			if let number = Int64(exactly: truncated), abs(truncated) < 1e15 {
				let isIntegral = truncated == literal.value
				switch declared {
				case "Int":
					rewritten = String(number)
				case "Rat":
					if isIntegral {
						rewritten = "\(number).0"
					} else {
						// Up to three digits behind the point are exactly
						// what the nearest simple fraction is.
						let text = "\(literal.value)"
						if let point = text.firstIndex(of: "."), !text.contains("e"), text.distance(from: point, to: text.endIndex) <= 4 {
							rewritten = text
						}
					}
				case "Complex" where isIntegral:
					rewritten = "<\(number)+0i>"
				default:
					break
				}
			}
		case .wordList(let list):
			// One word in angle brackets that is a number alone.
			guard let number = list.number, let word = list.words.first else {
				return
			}
			literalType = number == .rational ? "Rat" : "Complex"
			if number == .complex {
				rewritten = CodeGenerator.realSpelling(ofComplexWord: word, as: declared)
			}
		default:
			return
		}
		guard literalType != declared, !taken.contains(literalType) else {
			return
		}
		let text = source.text(in: value.range)
		let suggestion = declared == "Complex" || literalType == "Complex" ? "Numeric" : "Real"
		let shown = written ?? declared
		var message = "Cannot assign a literal of type \(literalType) (\(text)) to a variable (\(variable)) of type \(shown). "
		message += "You can declare the variable to be of type \(suggestion), or try to coerce the value with "
		message += "\(text).\(shown) or \(shown)(\(text))"
		message += rewritten.isEmpty ? "." : ", or just write the value as \(rewritten)."
		throw SyntaxError(
			.custom(
				typeName: "X::Syntax::Number::LiteralType",
				fields: [
					SyntaxError.Field("varname", .string(variable)),
					SyntaxError.Field("vartype", .type(shown)),
					SyntaxError.Field("value", .number(text)),
					SyntaxError.Field("valuetype", .string(literalType)),
					SyntaxError.Field("suggestiontype", .string(suggestion)),
				],
				message: CodeGenerator.wordWrapped(message)
			),
			at: value.range.lowerBound,
			in: source
		)
	}

	// How to write the complex number of a word such as `42+0i` as a
	// value of a real type: only for a real part in plain decimal digits
	// and an imaginary part of zero; empty otherwise.
	static func realSpelling(ofComplexWord word: String, as declared: String) -> String {
		var real = Substring(word)
		for ending in ["+0i", "-0i", "−0i"] where real.hasSuffix(ending) {
			real = real.dropLast(ending.count)
			var sign = ""
			if let first = real.first, first == "-" || first == "−" || first == "+" {
				sign = first == "+" ? "" : "-"
				real = real.dropFirst()
			}
			guard !real.isEmpty, real.allSatisfy({ $0 >= "0" && $0 <= "9" }), let number = Int(real) else {
				return ""
			}
			switch declared {
			case "Int":
				return "\(sign)\(number)"
			case "Num":
				return "\(sign)\(number)e0"
			case "Rat":
				return "\(sign)\(number).0"
			default:
				return ""
			}
		}
		return ""
	}

	// A long message broken into lines at its spaces. A word goes onto a
	// new line when the line would reach `width` characters with it; the
	// first line counts one character more than it has.
	static func wordWrapped(_ text: String, width: Int = 72) -> String {
		var lines: [String] = []
		var line: [Substring] = []
		var used = 0
		for word in text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }) {
			if used + word.count >= width {
				if line.isEmpty {
					lines.append(String(word))
					used = 0
				} else {
					lines.append(line.joined(separator: " "))
					line = [word]
					used = word.count
				}
			} else {
				line.append(word)
				used += 1 + word.count
			}
		}
		if !line.isEmpty {
			lines.append(line.joined(separator: " "))
		}
		return lines.joined(separator: "\n")
	}
}
