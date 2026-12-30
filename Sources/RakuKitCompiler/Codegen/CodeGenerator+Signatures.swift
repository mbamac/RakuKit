// The code generator: signatures.
//
// A signature is compiled into two things. The first is data: one
// `ParameterInfo` per parameter, which the call uses to bind the arguments
// (which argument goes where, whether the numbers and the types fit, what
// the collecting parameters hold). The second is code at the start of the
// function, which finishes what the call began, parameter by parameter, in
// the order of the signature:
//
//   - a default value is computed when the register of the parameter is
//     absent, with the parameters in front of it already in place;
//   - a scalar parameter takes its argument as one item, without the
//     container it came in; an `is copy` parameter gets a container of its
//     own; an `is rw` or `is raw` parameter keeps what was passed.
//
// Parameter `i` lives in register `i` for the whole call.
//
// A signature that is nothing but required positional parameters without
// types is not bound at all: the arguments are taken as they lie, a call
// with the right number of them takes the short way into the frame, and
// only the second half applies. The candidates of a `multi` keep that way
// with typed parameters too, because the dispatcher has checked the types
// before it chose them.
//
// This file also holds what the compiler itself concludes from signatures:
// the check of a call by name whose arguments can never fit. How a parameter
// is worded, in messages and as a value, is in `SignatureText.swift`.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// MARK: Parameters as data

	// The native type of the runtime a written type stands for: the one
	// with the size the name says. `.none` for a type of objects.
	func coreNative(_ constraint: TypeConstraint) -> ParameterInfo.Native {
		guard constraint.name.parts.count == 1 else {
			return .none
		}
		return ParameterInfo.Native(named: constraint.name.parts[0]) ?? .none
	}

	// What a parameter of a native type with a size holds: the argument
	// cut down to the type, made at the start of the routine by the
	// native function the runtime has for it. The binding has checked
	// only that the argument is of the kind the type takes.
	@inline(never)
	mutating func emitNarrowedParameter(_ native: ParameterInfo.Native, _ register: Register, at position: Int, _ runtime: inout Runtime) throws {
		guard let narrow = runtime.findRoutine(Runtime.narrowNativeRoutineName) else {
			throw internalError("The runtime has no routine that narrows a native argument", at: position)
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		builder.emit(.decont, window, register)
		builder.emitLoadInt(window.advanced(by: 1), Int64(native.rawValue))
		builder.emitCallNative(narrow, window, argumentCount: 2)
		builder.emit(.move, register, window)
		release(to: mark)
	}

	// The enumeration of the unit a parameter written as a value names a
	// key of, with that key: `sub f(a)`, `sub f(E::a)`. Nil for any other
	// parameter, and for a bare key that several enumerations declare,
	// which stands for none of their values.
	func enumerationOfLiteral(_ parameter: Parameter, _ runtime: borrowing Runtime) -> (type: TypeID, key: String)? {
		guard parameter.isLiteral, parameter.type == nil, !unitEnumKeys.isEmpty, let first = parameter.constraints.first,
			case .termName(let name) = first.expression.kind, let key = name.parts.last
		else {
			return nil
		}
		if name.parts.count > 1 {
			let owner = Name(parts: Array(name.parts.dropLast()))
			guard let type = typeID(named: owner.text, runtime), let keys = unitEnumKeys[type.raw], keys.contains(key) else {
				return nil
			}
			return (type, key)
		}
		var found: TypeID? = nil
		for (raw, keys) in unitEnumKeys where keys.contains(key) {
			if found != nil {
				return nil
			}
			found = TypeID(raw: raw)
		}
		guard let found else {
			return nil
		}
		return (found, key)
	}

	// The type a parameter asks for, when it names one. `isNotLate` says
	// that the caller has asked `lateType` about the type already, and
	// that it is none: the question walks the scopes and is not asked
	// twice for one parameter.
	func parameterType(_ parameter: Parameter, _ runtime: borrowing Runtime, isNotLate: Bool = false) throws -> TypeID? {
		guard let constraint = parameter.type else {
			// A parameter written as a value of an enumeration (`sub f(a)`)
			// takes values of that enumeration, as one written as a number
			// takes numbers: the type orders it among `multi` candidates
			// and words the failure of the binding.
			return enumerationOfLiteral(parameter, runtime)?.type
		}
		if let native = constraint.native {
			// The type the values of a native type have.
			switch native {
			case .int:
				return .int
			case .num:
				return .num
			case .str:
				return .str
			}
		}
		if constraint.name.text == CodeGenerator.composingClassTypeName, let type = currentClass {
			// In a class the type is the class itself.
			return type
		}
		if constraint.name.text == CodeGenerator.currentRoleTypeName, let role = currentRoleType(runtime) {
			// In a role: the role the signature stands in.
			return role
		}
		if !isNotLate, lateType(constraint, runtime) != nil {
			// Known only when the code runs: the binding takes what a
			// parameter without a type takes, and the code of the callee
			// asks the type it finds then.
			return nil
		}
		// A subset stands for the type it refines wherever types are
		// compared by name; its condition is checked by the code of the
		// callee. So is a coercion whose target and source no single type
		// covers: nil then, and the parameter takes what one without a
		// type takes.
		return try writtenBindingType(constraint, from: lexicalScope, runtime)
	}

	// MARK: Types known only when the code runs

	// A type the generator cannot name: what a type parameter of a
	// signature stands for (`::T $x`, then `T $y`), or the class a role is
	// being composed into (`::?CLASS` in a role).
	enum LateType {
		case capture(String)
		case composingClass
	}

	// The scope, known to no program, under which the registers of the
	// type parameters of the function being generated are kept for as long
	// as the function is generated: the check of what the function returns
	// is emitted when the scope of its body is left already.
	static let lateTypeScope = ScopeID(-(1 << 30))

	// Tells whether a written type is one known only when the code runs,
	// and which.
	//
	// A type parameter is told by the scope that declares it. While a
	// signature is only looked at, before its scope is entered, a name
	// the parser took for a type and nothing else knows is a type
	// parameter of that very signature.
	func lateType(_ constraint: TypeConstraint?, _ runtime: borrowing Runtime) -> LateType? {
		guard let constraint, constraint.native == nil, constraint.arguments == nil else {
			return nil
		}
		let name = constraint.name.text
		if name == CodeGenerator.composingClassTypeName {
			return currentClass == nil ? .composingClass : nil
		}
		if name == CodeGenerator.currentRoleTypeName, currentRoleType(runtime) != nil {
			// The role around is known while the code is generated.
			return nil
		}
		if environment.isTypeCapture(named: name, from: lexicalScope) || typeID(named: name, runtime) == nil {
			return .capture(name)
		}
		return nil
	}

	// Puts the type a late type stands for now into a register.
	@inline(never)
	mutating func emitLateType(_ late: LateType, written: TypeConstraint, into target: Register) throws {
		let key: String
		switch late {
		case .capture(let name):
			key = CodeGenerator.typeCaptureName(name)
		case .composingClass:
			key = CodeGenerator.composingClassName
		}
		if let location = locate(key) {
			emitLoad(location, into: target)
			return
		}
		if let register = variableRegisters[CodeGenerator.lateTypeScope]?[key] {
			builder.emit(.move, target, register)
			return
		}
		throw notYetImplemented("The type '\(written.name.text)'", at: written.range.lowerBound)
	}

	// Tells whether a parameter typed with a late type holds the type
	// itself when no argument is passed: an optional one of one value
	// without a default. The binding leaves its register empty, as it
	// does for a parameter with a default, and the code of the callee
	// fills it.
	static func holdsLateTypeWhenAbsent(_ parameter: Parameter) -> Bool {
		guard parameter.isOptional, parameter.defaultValue == nil, !collectsArguments(parameter), !parameter.subSignatureInBrackets,
			!typesItselfByItsCapture(parameter)
		else {
			return false
		}
		return (parameter.variable?.sigil ?? parameter.anonymousSigil ?? .scalar) == .scalar
	}

	// What a parameter of one value typed with a type that has arguments
	// (`Array[Int] $a?`) holds when it is left out: the type object of
	// that very type, which is made here when nobody has asked for it
	// yet. A type that cannot be made this way leaves the description as
	// it is.
	@inline(never)
	mutating func noteAbsentContainerType(of parameter: Parameter, _ info: inout ParameterInfo, _ runtime: inout Runtime) throws {
		guard info.sigil == .scalar, let written = parameter.type, written.arguments != nil, written.native == nil,
			written.coercionSource == nil, !CodeGenerator.collectsArguments(parameter)
		else {
			return
		}
		var bare = written
		bare.definedness = nil
		if let made = try? writtenContainerType(bare, &runtime) {
			info.absentType = made
		}
	}

	// The type of the runtime a coercion written in front of `@`, `%` or
	// `&` stands for, when its target and its source are plain names of
	// types, the source perhaps with `:D` or `:U`; nil for any other.
	func elementCoercionType(_ written: TypeConstraint, _ runtime: inout Runtime) -> TypeID? {
		guard let source = written.coercionSource, written.arguments == nil, source.arguments == nil, source.native == nil,
			source.coercionSource == nil, let target = typeID(named: written.name.text, runtime),
			var from = typeID(named: source.name.text, runtime)
		else {
			return nil
		}
		let narrowed = CodeGenerator.descriptorDefinedness(of: source)
		if narrowed != .any {
			from = runtime.coercionType(target: from, definedness: narrowed, source: .null)
		}
		return runtime.coercionType(target: target, definedness: CodeGenerator.descriptorDefinedness(of: written), source: from)
	}

	// The signature written behind a parameter with `&` (`&c:(Int)`) that
	// the binding of a call holds the code passed to. Nil when the
	// signature names a type known only when the code runs
	// (`&fn:(T)`): what the binding would compare is not that type, so
	// such code is taken as it comes, and a call of it fails where its
	// own parameters do not take the arguments.
	func checkedCodeSignature(of parameter: Parameter, _ runtime: borrowing Runtime) -> Signature? {
		guard let signature = parameter.codeSignature?.signature else {
			return nil
		}
		if lateType(signature.returnType, runtime) != nil {
			return nil
		}
		for inner in signature.parameters where lateType(inner.type, runtime) != nil {
			return nil
		}
		return signature
	}

	// Tells whether a parameter is typed with the very type parameter it
	// declares (`::T T $a`): the type is taken from the argument, so the
	// argument is of it and nothing is asked.
	static func typesItselfByItsCapture(_ parameter: Parameter) -> Bool {
		guard let capture = parameter.typeCapture, let type = parameter.type else {
			return false
		}
		return type.native == nil && type.arguments == nil && type.name.text == capture.name.text
	}

	// What a type parameter stands for from here on: the type of what the
	// parameter in `register` holds, or that value itself when it is a
	// type. The register it is kept in is one of the function for good.
	// `home` is a register the caller has set aside for it.
	@inline(never)
	mutating func emitCapturedType(_ capture: TypeCapture, of register: Register, scope: ScopeID, home: Register? = nil, _ runtime: inout Runtime) throws {
		let position = capture.range.lowerBound
		var type = Register(0)
		if let home {
			type = home
		} else {
			type = try allocate(at: position)
		}
		builder.emit(.decont, type, register)
		builder.emitCallNative(runtime.classIntrinsics.what, type, argumentCount: 1)
		let key = CodeGenerator.typeCaptureName(capture.name.text)
		variableRegisters[scope, default: [:]][key] = type
		variableRegisters[CodeGenerator.lateTypeScope, default: [:]][key] = type
	}

	// The check of a parameter typed with a late type, in the place of
	// the check the binding of a call makes for a type it knows: the
	// routine of the runtime is handed the argument and the type, and
	// gives back what the parameter holds, which a coercion may have made.
	// A `multi` candidate, which then has the record of its call in
	// `record`, hands a call it does not take on to the next candidate.
	@inline(never)
	mutating func emitLateTypedParameter(_ parameter: Parameter, _ late: LateType, _ register: Register, record: Register?, _ runtime: inout Runtime) throws {
		guard let written = parameter.type, !CodeGenerator.collectsArguments(parameter),
			!CodeGenerator.typesItselfByItsCapture(parameter)
		else {
			return
		}
		let position = parameter.range.lowerBound
		let sigil = parameter.variable?.sigil ?? parameter.anonymousSigil ?? .scalar
		if sigil == .code {
			// What code says it returns is not asked of a type known only
			// now.
			return
		}
		guard let native = runtime.findRoutine(Runtime.typedParameterRoutineName) else {
			throw notYetImplemented("The type '\(written.name.text)'", at: position)
		}
		let isScalar = sigil == .scalar && !parameter.subSignatureInBrackets
		let mark = nextRegister
		let window = try allocate(7, at: position)
		let done = builder.newLabel()
		if CodeGenerator.holdsLateTypeWhenAbsent(parameter) {
			let present = builder.newLabel()
			builder.emitJumpIfPresent(register, to: present)
			try emitLateType(late, written: written, into: register)
			builder.emitJump(to: done)
			builder.bind(present)
		}
		builder.emit(.move, window, register)
		try emitLateType(late, written: written, into: window.advanced(by: 1))
		var mode: Int64 = 0
		switch written.definedness {
		case .defined?:
			mode = 1
		case .undefined?:
			mode = 2
		case .any?, nil:
			break
		}
		if !isScalar {
			mode |= 8
		} else if written.coercionSource != nil {
			mode |= 4
		}
		builder.emitLoadInt(window.advanced(by: 2), mode)
		let name = builder.constant(string: parameter.variable?.text ?? parameter.sigilless?.name ?? "")
		builder.emit(.loadConst, window.advanced(by: 3), name)
		builder.emit(.loadNil, window.advanced(by: 4))
		if isScalar, let source = written.coercionSource {
			// The type the coercion takes values of, itself perhaps known
			// only now.
			if let lateSource = lateType(source, runtime) {
				try emitLateType(lateSource, written: source, into: window.advanced(by: 4))
			} else {
				let found = try ensureWrittenType(source, from: lexicalScope, &runtime, asSource: true)
				let pooled = builder.constant(typeObject: found)
				builder.emit(.loadConst, window.advanced(by: 4), pooled)
			}
		}
		if let record {
			builder.emit(.move, window.advanced(by: 5), record)
		} else {
			builder.emit(.loadNil, window.advanced(by: 5))
		}
		let routine = builder.constant(string: functionName)
		builder.emit(.loadConst, window.advanced(by: 6), routine)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 7)
		if let record {
			// Nothing came back: the native has found another candidate
			// to try, which runs in a frame above this one, and what it
			// returns is what this call returns.
			let passed = builder.newLabel()
			builder.emitJumpIfPresent(window, to: passed)
			builder.emitDispatch(window, arguments: record)
			builder.emit(.ret, window)
			builder.bind(passed)
		}
		builder.emit(.move, register, window)
		builder.bind(done)
		release(to: mark)
	}

	// What a type constraint says about the value being defined, as the
	// binding of a call checks it.
	func definedness(of constraint: TypeConstraint?) -> ParameterInfo.Definedness {
		switch constraint?.definedness {
		case .defined?:
			return .defined
		case .undefined?:
			return .undefined
		case .any?, nil:
			return .any
		}
	}

	// Refuses what a signature can say as a whole that no code is
	// generated for yet, so that none of it is passed over in silence.
	// Every place that compiles a signature asks this first.
	//
	// `runsInPlace` is the signature of a block that runs in the frame
	// around it, a loop's or a condition's: such a block returns nothing
	// of its own, so what it says about a return value has no code yet.
	func refuseUnsupportedForms(of signature: Signature, runsInPlace: Bool = false) throws {
		if runsInPlace, let value = signature.returnValue {
			throw notYetImplemented("A return value on a block that runs where it stands", at: value.range.lowerBound)
		}
	}

	// The name the parser gives the type written `::?CLASS`.
	static let composingClassTypeName = "::?CLASS"

	// The name the parser gives the type written `::?ROLE`.
	static let currentRoleTypeName = "::?ROLE"

	// The role whose body is the nearest block of a package, a class or a
	// role around the place being generated: what `::?ROLE` stands for
	// there. Nil outside of a role.
	func currentRoleType(_ runtime: borrowing Runtime) -> TypeID? {
		guard case .roleBody(let name)? = environment.nearestPackage(from: lexicalScope) else {
			return nil
		}
		return typeID(named: name.text, runtime)
	}

	// The same for one parameter. Every place that compiles a parameter
	// asks this first.
	//
	// `asInvocant` is the parameter in front of the colon of a method,
	// whose type may be the class the method stands in (`::?CLASS`).
	func refuseUnsupportedForms(of parameter: Parameter, asInvocant: Bool = false) throws {
		if let type = parameter.type, type.name.text == CodeGenerator.composingClassTypeName, !asInvocant,
			currentClass == nil, pendingRole == nil
		{
			// Neither a class nor a role stands around the signature.
			throw notYetImplemented("The type '\(type.name.text)' outside of a class and a role", at: type.range.lowerBound)
		}
		try refuseCustomTraits(parameter.customTraits, on: "a parameter")
	}

	// Tells whether a parameter written with `*` in front of a scalar
	// variable or of `$` alone is meant (`*$x`): it takes one argument by
	// position and has to be passed, like a parameter written without the
	// star.
	static func isScalarStar(_ parameter: Parameter) -> Bool {
		guard case .slurpy = parameter.kind, parameter.sigilless == nil else {
			return false
		}
		return (parameter.variable?.sigil ?? parameter.anonymousSigil) == .scalar
	}

	// Tells whether the binding of a call makes what the parameter holds:
	// a parameter that collects arguments, or takes them all as one value.
	static func collectsArguments(_ parameter: Parameter) -> Bool {
		switch parameter.kind {
		case .slurpy:
			return !isScalarStar(parameter)
		case .capture:
			return true
		case .positional, .named:
			return false
		}
	}

	// What a call has to know about a parameter. The parameters of a block
	// take `Mu` where those of a routine take `Any`.
	func parameterInfo(_ parameter: Parameter, ofBlock: Bool, _ runtime: inout Runtime) throws -> ParameterInfo {
		try refuseUnsupportedForms(of: parameter)
		let position = parameter.range.lowerBound
		var info = ParameterInfo(name: parameter.variable?.text ?? parameter.sigilless?.name ?? "", type: ofBlock ? .mu : .any)
		if let twigil = parameter.variable?.twigil {
			guard twigil == .dynamic || twigil == .attribute || twigil == .accessor else {
				throw notYetImplemented("Parameters with the twigil '\(twigil.rawValue)'", at: position)
			}
			info.isDynamic = twigil == .dynamic
			info.twigil = twigil.rawValue.utf8.first ?? 0
		}
		info.isCopy = parameter.traits.contains(.copy)
		// A backslash alone names nothing that could be kept as it came.
		info.isRaw = parameter.traits.contains(.raw) || !(parameter.sigilless?.name.isEmpty ?? true)
		if let capture = parameter.typeCapture {
			info.typeCaptureNames = [capture.name.text]
		}
		info.hasShape = !parameter.shape.isEmpty
		info.absentType = info.type
		// Asked once for the parameter: the answer is the same for
		// every question below.
		let isLate = parameter.type != nil && lateType(parameter.type, runtime) != nil
		// A coercion into a native type (`int() $x`) is described as a
		// parameter without a type: the binding would refuse what is no
		// native value, and the argument has to reach the code of the
		// callee, which says why nothing can be coerced into such a type.
		let intoNative = coercesIntoNative(parameter)
		if !isLate, !intoNative, let type = try parameterType(parameter, runtime, isNotLate: true) {
			info.type = type
			info.absentType = type
		}
		if !intoNative, let written = parameter.type, written.native != nil {
			info.native = coreNative(written)
		}
		if parameter.type == nil, let first = parameter.constraints.first,
			case .termName(let name) = first.expression.kind, name.text == "True" || name.text == "False",
			let bool = runtime.findType(named: "Bool")
		{
			// A truth value written in front of the variable, or in its
			// place: the parameter has the type of the value.
			info.type = bool
			info.absentType = bool
		}
		info.definedness = definedness(of: parameter.type)
		if let written = parameter.type, isCoerced(written, runtime) {
			// The binding takes an instance and a type object alike: what
			// the type asks about being defined is asked of the value the
			// coercion makes. A parameter left out holds the type object
			// of the target.
			info.definedness = .any
			if written.coercionSource != nil, let target = typeID(named: written.name.text, runtime),
				let nominal = runtime.bindingType(of: target)
			{
				info.absentType = nominal
			}
		}
		// A parameter written as a sigil alone asks what the sigil asks.
		switch parameter.variable?.sigil ?? parameter.anonymousSigil ?? .scalar {
		case .scalar:
			// A signature in square brackets takes apart something
			// positional.
			info.sigil = parameter.subSignatureInBrackets ? .array : .scalar
		case .array:
			info.sigil = .array
		case .hash:
			info.sigil = .hash
		case .code:
			info.sigil = .code
		}
		if info.sigil == .code, !CodeGenerator.collectsArguments(parameter), let callable = runtime.findType(named: "Callable") {
			// Left out, a parameter with `&` holds the type object of
			// what it takes: `Callable`, or `Callable` of the type
			// written in front of it.
			info.absentType = callable
			if let written = parameter.type, written.native == nil, written.arguments == nil, written.coercionSource == nil,
				lateType(written, runtime) == nil, let returned = typeID(named: written.name.text, runtime),
				let made = try? runtime.parameterizedPositionalType(callable, element: returned)
			{
				info.absentType = made
			}
		}
		if info.sigil != .scalar, !parameter.subSignatureInBrackets, let written = parameter.type, written.native == nil,
			!CodeGenerator.collectsArguments(parameter)
		{
			// A type in front of `@`, `%` or `&` is asked of what the
			// argument is held to, or of what the code says it returns.
			info.checksElements = true
			if written.coercionSource != nil, lateType(written, runtime) == nil, let held = elementCoercionType(written, &runtime) {
				// `Int() @x`: the elements are held to the coercion
				// itself, as those of `Array[Int()]` are.
				info.type = held
				info.absentType = held
			} else if info.sigil != .code, !isLate, written.arguments == nil, written.coercionSource == nil,
				let named = typeID(named: written.name.text, runtime), runtime.types.isSubset(named)
			{
				// `S @a`, `S %h`: the elements are held to the subset
				// itself or to one made from it, which the type table
				// tells without asking a condition. An array held to the
				// type the subset refines is not one of the subset.
				info.type = named
			}
		}
		switch parameter.kind {
		case .positional:
			info.kind = .positional
		case .named(let names):
			info.kind = .named
			for name in names {
				info.names.append(runtime.symbols.intern(name))
			}
			if names.isEmpty {
				// A sigil alone after the colon: the argument passed
				// under the empty name.
				info.names.append(runtime.symbols.intern(""))
			}
		case .slurpy where CodeGenerator.isScalarStar(parameter):
			info.kind = .positional
		case .slurpy(let slurpy):
			// Only an array, or a name without a sigil behind `+`,
			// collects arguments any other way than `*`.
			guard slurpy == .flattening || (parameter.variable?.sigil ?? parameter.anonymousSigil) == .array
				|| parameter.sigilless != nil
			else {
				throw notYetImplemented("Parameters that collect arguments with '\(slurpy.rawValue)' into a variable that is no array", at: position)
			}
			info.kind = parameter.collectsNamed ? .slurpyNamed : .slurpyPositional
			// A name without a sigil, and a parameter declared `is raw`,
			// keep what was passed.
			info.keepsArgument = info.kind == .slurpyPositional && (parameter.sigilless != nil || parameter.traits.contains(.raw))
			switch slurpy {
			case .flattening:
				info.slurp = .flattening
			case .unflattening:
				info.slurp = .unflattening
			case .singleArgument:
				info.slurp = .singleArgument
			}
		case .capture:
			info.kind = .capture
		}
		info.isOptional = parameter.isOptional
		info.hasDefault = parameter.defaultValue != nil
		// As the signature shows the parameter when it is a value.
		info.shown = parameterGist(parameter)
		// A type parameter takes anything and is only known when bound,
		// which orders it like a parameter with a condition.
		info.isConstrained = isConstrained(parameter, isLate: isLate, runtime) || parameter.typeCapture != nil
		info.isRW = parameter.traits.contains(.rw)
		info.isLiteral = parameter.isLiteral
		if isLate {
			// The code of the callee asks the type it finds when it runs,
			// also about the argument being defined: the binding knows
			// neither.
			info.definedness = .any
			info.isConstrained = true
			if CodeGenerator.holdsLateTypeWhenAbsent(parameter) {
				info.hasDefault = true
			}
		}
		return info
	}

	// Tells whether a parameter is one a call does not have to bind: a
	// required positional one whose type nobody has to check here.
	func isPlain(_ parameter: Parameter, typesAreChecked: Bool) -> Bool {
		guard parameter.kind == .positional, !parameter.isOptional, parameter.defaultValue == nil else {
			return false
		}
		if parameter.type != nil && !typesAreChecked {
			return false
		}
		if parameter.type == nil, let first = parameter.constraints.first,
			case .termName = first.expression.kind, !typesAreChecked
		{
			// A value in front of the variable may give the parameter
			// its type (`True $x`), which only the binding checks.
			return false
		}
		// Whether the argument is defined is checked by the binding, and
		// by the dispatcher for the positional parameters of a candidate.
		if definedness(of: parameter.type) != .any && !typesAreChecked {
			return false
		}
		// A native parameter takes less than its type does, which only
		// the binding checks.
		if parameter.type?.native != nil {
			return false
		}
		// An array, a hash or a routine has to be one, and so has what a
		// signature in square brackets takes apart.
		return (parameter.variable?.sigil ?? parameter.anonymousSigil ?? .scalar) == .scalar && !parameter.subSignatureInBrackets
	}

	// MARK: The start of a function

	// Declares the parameters of the function being generated and emits
	// the code that finishes their binding. The parameters become names of
	// `scope`, the scope of the function's body, each as soon as it is in
	// place: a default value sees the parameters in front of it.
	//
	// `isCandidate` says that the function is only ever entered through a
	// dispatcher, which has checked the types. `recordsArguments` adds the
	// hidden parameter a `proto` with a body dispatches on; `keepsRecord`
	// adds the same parameter to code that only keeps the record of its
	// call for a word that goes on to the next routine in line.
	mutating func emitSignature(
		_ signature: Signature,
		scope: ScopeID,
		ofBlock: Bool,
		isCandidate: Bool,
		recordsArguments: Bool,
		recordsDispatch: Bool = false,
		keepsRecord: Bool = false,
		offset: Int = 0,
		bindsInvocant: Bool = false,
		_ runtime: inout Runtime
	) throws {
		// `offset` is 1 in a method: the invocant, which the caller of this
		// function has declared, takes the first register, and the written
		// parameters follow it. `bindsInvocant` says that the invocant
		// asks for more than a call checks on its short way in.
		try refuseUnsupportedForms(of: signature)
		var binds = recordsArguments || keepsRecord || bindsInvocant
		// The signatures written behind parameters, each as a constant of
		// this code: the description of the parameter names it, and the
		// code below takes the argument apart by it.
		var descriptors: [Int: Constant] = [:]
		// The descriptions as declared, for what is added to them when
		// the parameters are in place.
		var infos: [ParameterInfo] = []
		// The names of the scope exist for the types of the parameters
		// and for the default values from here on: a type parameter is a
		// name of the scope like any other. The scope itself is entered,
		// with everything it declares, after the last parameter is in
		// place.
		scopeChain.append(scope)
		if variableRegisters[scope] == nil {
			variableRegisters[scope] = [:]
		}
		defer { scopeChain.removeLast() }
		if let written = signature.returnType {
			let noted = try writtenReturnType(written, &runtime)
			if let type = noted.type {
				builder.returnType = type
			}
			if !noted.shown.isEmpty {
				builder.signatureNotes.returnShown = noted.shown
			}
			if let narrowed = narrowedReturnValue(written, &runtime) {
				builder.signatureNotes.returnConstraint = Int32(builder.constant(rooted: narrowed).index)
			}
		}
		try noteCallableType(&runtime)
		if let front = signature.multiInvocantCount {
			// The invocant, in its register in front of the written
			// parameters, is always looked at.
			builder.signatureNotes.multiInvocantCount = Int32(front + offset)
		}
		for (index, parameter) in signature.parameters.enumerated() {
			var info = try parameterInfo(parameter, ofBlock: ofBlock, &runtime)
			info.isMultiInvocant = index < (signature.multiInvocantCount ?? Int.max)
			if index == 0, offset == 0, let invocant = signature.invocant, invocant == parameter {
				// A signature written as a value, with a parameter in
				// front of a colon: the first parameter is that one.
				info.isInvocant = true
			}
			// A parameter typed with a subset is one with a condition:
			// the others are not asked again what their type is.
			let subset = info.isConstrained ? subsetType(of: parameter, runtime) : nil
			try CodeGenerator.noteConstraint(of: parameter, subset: subset, whereType: conditionType(of: parameter, runtime), &info, &builder)
			// The units the runtime starts with are asked for no default
			// values, and are kept as small as they are.
			if !extendsCoreTypes, let value = parameter.defaultValue, let code = try compileDefaultCode(value, &runtime) {
				info.defaultCode = Int32(builder.constant(rooted: .object(code)).index)
			}
			if let inner = parameter.subSignature ?? checkedCodeSignature(of: parameter, runtime) {
				// The signature code has to have is described like that of
				// a block: a parameter without a type takes `Mu`.
				let code = try compileSignatureDescriptor(inner, ofBlock: parameter.subSignature == nil ? true : ofBlock, &runtime)
				let pooled = builder.constant(rooted: .object(code))
				info.subSignature = Int32(pooled.index)
				descriptors[index] = pooled
				if isCandidate && parameter.subSignature != nil {
					// Whether the candidate takes the argument is known
					// only when its code has tried to take it apart.
					info.isConstrained = true
				}
			}
			try noteAbsentContainerType(of: parameter, &info, &runtime)
			infos.append(info)
			builder.declareParameter(index + offset, info)
			if !isPlain(parameter, typesAreChecked: isCandidate) {
				binds = true
			}
		}
		if recordsArguments || keepsRecord {
			var record = ParameterInfo()
			record.kind = .arguments
			builder.declareParameter(signature.parameters.count + offset, record)
			// The record of a `proto` is what its `{*}` dispatches on;
			// that of a constrained candidate is used by the checks of
			// its conditions alone, and one that is only kept by nothing
			// the code itself emits.
			if recordsArguments && !recordsDispatch {
				argumentsRegister = Register(signature.parameters.count + offset)
			}
		}
		let dispatchRecord = recordsDispatch ? Register(signature.parameters.count + offset) : nil
		builder.bindsSignature = binds
		// A candidate that binds nothing leaves its types to the
		// dispatcher; called as a value, it has them checked.
		builder.isChosenByTypes = isCandidate

		for (position, parameter) in signature.parameters.enumerated() {
			try emitBoundParameter(
				parameter,
				Register(position + offset),
				scope: scope,
				ofBlock: ofBlock,
				isCandidate: isCandidate,
				dispatchRecord: dispatchRecord,
				descriptor: descriptors[position],
				startsRoutine: true,
				described: DescribedParameter(type: infos[position].type, isConstrained: infos[position].isConstrained),
				&runtime
			)
		}
		// The default values and the conditions as code of their own, for
		// a program that asks the parameters about them. Compiled with
		// every parameter in place, since either may name the parameters
		// in front of it; the code of the call above is not touched. The
		// units the runtime starts with are asked for neither.
		guard !extendsCoreTypes else {
			return
		}
		for (index, parameter) in signature.parameters.enumerated() where index < infos.count {
			var info = infos[index]
			var changed = false
			if info.defaultCode < 0, let value = parameter.defaultValue, CodeGenerator.canCompileTwice(value),
				let code = try compileValueCode(value, &runtime)
			{
				info.defaultCode = Int32(builder.constant(rooted: .object(code)).index)
				changed = true
			}
			if info.constraint < 0, let code = try compileConditionCode(parameter, &runtime) {
				info.constraint = Int32(builder.constant(rooted: .object(code)).index)
				changed = true
			}
			if changed {
				builder.declareParameter(index + offset, info)
			}
		}
	}

	// Finishes one parameter whose register holds what the binding gave
	// it: the default value, the value as the parameter holds it, what a
	// signature behind it takes apart, its name in `scope`, and the
	// conditions. The binding is that of a call, at the start of a
	// function, or that of a value taken apart (`emitUnpackedSignature`).
	//
	// `descriptor` is the constant that carries the signature written
	// behind the parameter, when the caller has made one; `dispatchRecord`
	// the record a `multi` candidate hands a call on with.
	@inline(never)
	mutating func emitBoundParameter(
		_ parameter: Parameter,
		_ register: Register,
		scope: ScopeID,
		ofBlock: Bool,
		isCandidate: Bool,
		dispatchRecord: Register?,
		descriptor: Constant?,
		startsRoutine: Bool = false,
		subSignatureDepth: Int = 0,
		described: DescribedParameter? = nil,
		_ runtime: inout Runtime
	) throws {
		// `subSignatureDepth` counts the signatures behind parameters
		// this parameter stands in: a failure to take its own apart says
		// so once for each.
		//
		// `described` is what the description of this very parameter,
		// made in the same scope, has found out. Each of its answers
		// would otherwise be looked up again through the scopes and the
		// table of types, several times for every parameter of a
		// program.
		let position = parameter.range.lowerBound
		setLine(position)
		// A parameter that asks for no more than the binding checks has
		// no type known only when the code runs, and no conditions.
		let isUnconstrained = described.map { !$0.isConstrained } ?? false
		// At the start of a routine the argument may have come in
		// unchecked: a parameter that takes one value looks for a
		// junction itself.
		var refusingJunctions = false
		if startsRoutine {
			refusingJunctions = try refusesJunction(parameter, ofBlock: ofBlock, knownType: parameter.type == nil ? nil : described?.type, runtime)
		}
		if let value = parameter.defaultValue {
			let present = builder.newLabel()
			builder.emitJumpIfPresent(register, to: present)
			let mark = nextRegister
			let computed = try allocate(at: position)
			try emitDefaultValue(value, of: parameter, scope: scope, ofBlock: ofBlock, into: computed, &runtime)
			try emitDefaultTypeCheck(parameter, computed, &runtime)
			builder.emit(.move, register, computed)
			release(to: mark)
			builder.bind(present)
		}
		if !isUnconstrained, let late = lateType(parameter.type, runtime) {
			try emitLateTypedParameter(parameter, late, register, record: dispatchRecord, &runtime)
		} else if parameter.type != nil, isCoerced(parameter.type, runtime) {
			try emitParameterCoercion(parameter, register, record: dispatchRecord, refusingJunctions: refusingJunctions, &runtime)
		} else if coercesIntoNative(parameter) {
			try emitNativeParameterCoercion(parameter, register, &runtime)
		}
		// The argument as it came, for the shape a parameter that holds
		// a copy is written with: the copy has none.
		var shaped: Register? = nil
		if !parameter.shape.isEmpty, parameter.traits.contains(.copy) {
			let kept = try allocate(at: position)
			builder.emit(.decont, kept, register)
			shaped = kept
		}
		if CodeGenerator.collectsArguments(parameter) {
			// The binding has made what the parameter holds.
		} else {
			if let written = parameter.type, written.native != nil, coreNative(written).isSized,
				!parameter.traits.contains(.rw), !parameter.traits.contains(.raw)
			{
				// Before anything copies or wraps the value.
				try emitNarrowedParameter(coreNative(written), register, at: position, &runtime)
			}
			if parameter.sigilless == nil {
				try emitParameterValue(parameter, from: register, into: register, scope: scope, refusingJunctions: refusingJunctions, &runtime)
				if startsRoutine, parameter.traits.contains(.rw), !parameter.isOptional, parameter.defaultValue == nil,
					// A parameter without a name takes a variable all
					// the same.
					(parameter.variable?.sigil ?? parameter.anonymousSigil) == .scalar,
					// What a coercion made is a value without a container,
					// which the parameter then holds: only an assignment
					// to it fails.
					!isCoerced(parameter.type, runtime), isUnconstrained || lateType(parameter.type, runtime) == nil
				{
					// Only the parameter of a call: a loop hands its block
					// whatever its source holds.
					try emitWritableCheck(register, name: parameter.variable?.text ?? "$", at: position, &runtime)
				}
			} else if refusingJunctions {
				try emitJunctionRefusal(register, at: position)
			}
		}
		// What a signature behind the parameter takes apart, kept before
		// anything wraps the value: the conditions of the parameter are
		// asked first, whichever of the two is written first.
		var unpacked: Register? = nil
		if parameter.subSignature != nil {
			let kept = try allocate(at: position)
			builder.emit(.move, kept, register)
			unpacked = kept
		}
		if let sigilless = parameter.sigilless {
			try emitSigillessParameter(sigilless, register, scope: scope, &runtime)
		}
		// `$!name` is no variable of the routine: the argument is assigned
		// to the attribute of the invocant, further down.
		let isAttributive = parameter.variable?.twigil == .attribute || parameter.variable?.twigil == .accessor
		if let variable = parameter.variable, !isAttributive {
			variableRegisters[scope]?[variable.text] = register
			if variable.sigil == .scalar, parameter.traits.contains(.rw) || parameter.traits.contains(.raw) {
				// The parameter is the container that was passed: where
				// it goes on as it is, one that runs code when it is
				// read is asked for what it holds now.
				keptArgumentParameters[scope, default: []].insert(variable.text)
				if parameter.traits.contains(.raw), variable.twigil == nil {
					rawParameters[scope, default: []].insert(variable.text)
				}
			}
			try emitParameterCell(parameter, variable, register, scope: scope, &runtime)
			if let written = parameter.type, coreNative(written) == .int {
				// Only the full word: what a smaller type or one without
				// a sign computes does not wrap around at 64 bits.
				nativeIntVariables[scope, default: []].insert(variable.text)
			}
			if variable.twigil == .dynamic {
				// In scope, for whatever the function calls, as long
				// as it runs.
				builder.addDynamicVariable(runtime.symbols.intern(variable.text), in: register)
			}
		}
		if let capture = parameter.typeCapture {
			// The type the name stands for from here on: that of the
			// argument.
			try emitCapturedType(capture, of: register, scope: scope, &runtime)
		}
		if !isUnconstrained {
			try emitConstraints(parameter, register, record: dispatchRecord, shapeOf: shaped, &runtime)
		}
		if isAttributive, let variable = parameter.variable {
			// Behind the conditions: an argument they refuse leaves the
			// attribute as it was.
			try emitAttributiveParameter(variable, register, at: position, &runtime)
		}
		if let inner = parameter.subSignature, let unpacked {
			var pooled = descriptor
			if pooled == nil {
				let code = try compileSignatureDescriptor(inner, ofBlock: ofBlock, &runtime)
				pooled = builder.constant(rooted: .object(code))
			}
			if let pooled {
				if isCandidate {
					try emitCandidateUnpackCheck(parameter, unpacked, descriptor: pooled, record: dispatchRecord, &runtime)
				}
				// A condition inside the signature that fails in a
				// candidate hands the call on, like one of the
				// candidate's own parameters.
				try emitUnpackedSignature(
					inner, descriptor: pooled, of: unpacked, scope: scope, ofBlock: ofBlock,
					owner: parameter.variable?.text ?? parameter.sigilless?.name ?? "", depth: subSignatureDepth + 1,
					record: dispatchRecord, &runtime)
			}
		}
	}

	// Tells whether a name is that of a parameter written with `$` that
	// keeps the container it was passed (`is raw`, `is rw`): the nearest
	// declaration of the name, in the function being generated or in one
	// around it, is such a parameter.
	func keepsArgument(_ name: String) -> Bool {
		isParameter(name, in: keptArgumentParameters)
	}

	// Tells whether the nearest declaration of a name is one of the
	// parameters of a table, which lists them by the scope that declares
	// them.
	func isParameter(_ name: String, in parameters: [ScopeID: Set<String>]) -> Bool {
		if let scope = CodeGenerator.declaringScope(name, scopeChain, variableRegisters) {
			return parameters[scope]?.contains(name) ?? false
		}
		var level = enclosing.count - 1
		while level >= 0 {
			if let scope = CodeGenerator.declaringScope(name, enclosing[level].scopeChain, enclosing[level].variableRegisters) {
				return parameters[scope]?.contains(name) ?? false
			}
			level -= 1
		}
		return false
	}

	// The default value of a parameter, computed when no argument came.
	// While it is computed the name of the parameter stands for the
	// parameter itself, which holds nothing yet: the type object of its
	// type, as a variable never assigned to does (`$a = $a`,
	// `&code = &code`). A variable of that name further out is not what
	// the default sees.
	@inline(never)
	mutating func emitDefaultValue(_ value: Expr, of parameter: Parameter, scope: ScopeID, ofBlock: Bool, into computed: Register, _ runtime: inout Runtime) throws {
		let position = parameter.range.lowerBound
		guard let variable = parameter.variable, variable.twigil == nil, variable.sigil == .scalar || variable.sigil == .code,
			!CodeGenerator.collectsArguments(parameter)
		else {
			try emitExpression(value, into: computed, &runtime)
			return
		}
		if !CodeGenerator.namesVariable(value), CodeGenerator.canCompileTwice(value) {
			// A default that names no variable, and runs no text that
			// could, never sees the parameter: nothing is put in its
			// place, and a call that leaves the argument out runs no
			// instruction for it.
			try emitExpression(value, into: computed, &runtime)
			return
		}
		var type = try parameterType(parameter, runtime) ?? (ofBlock ? .mu : .any)
		if variable.sigil == .code, parameter.type == nil {
			type = runtime.findType(named: "Callable") ?? type
		}
		let mark = nextRegister
		let own = try allocate(at: position)
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, own, pooled)
		let outer = variableRegisters[scope]?[variable.text]
		variableRegisters[scope, default: [:]][variable.text] = own
		defer {
			variableRegisters[scope]?[variable.text] = outer
		}
		try emitExpression(value, into: computed, &runtime)
		release(to: mark)
	}

	// A parameter written as an attribute (`method m($!x)`, `@!a`): what
	// was bound is assigned to the attribute of the invocant, an array or
	// a hash getting the elements. One written with a dot (`$.x`) is the
	// same attribute, which the reader of the program has found in the
	// class.
	@inline(never)
	mutating func emitAttributiveParameter(_ variable: Variable, _ register: Register, at position: Int, _ runtime: inout Runtime) throws {
		// An attribute with the sigil `&` is a container of one value, as
		// one with `$` is; its descriptor asks for something to call.
		let mark = nextRegister
		let holder = try allocate(at: position)
		try emitAttribute(variable, asValue: false, into: holder, &runtime)
		builder.emit(.assign, holder, register)
		release(to: mark)
	}

	// The check of a default value that was just computed against the
	// type of its parameter, for a parameter of one value with a type
	// the binding would have asked an argument for. A coercion type takes
	// the value on to its own check.
	@inline(never)
	mutating func emitDefaultTypeCheck(_ parameter: Parameter, _ value: Register, _ runtime: inout Runtime) throws {
		let position = parameter.range.lowerBound
		guard let written = parameter.type, written.native == nil, !isCoerced(written, runtime),
			(parameter.variable?.sigil ?? parameter.anonymousSigil ?? .scalar) == .scalar, !parameter.subSignatureInBrackets,
			let type = try parameterType(parameter, runtime), type != .mu, type != .any
		else {
			return
		}
		try refuseDefaultOfWrongType(parameter, expected: type, runtime)
		let mark = nextRegister
		let window = try allocate(3, at: position)
		builder.emit(.move, window, value)
		let wanted = builder.constant(typeObject: type)
		builder.emit(.loadConst, window.advanced(by: 1), wanted)
		let name = builder.constant(string: parameter.variable?.text ?? parameter.sigilless?.name ?? "")
		builder.emit(.loadConst, window.advanced(by: 2), name)
		builder.emitCallNative(runtime.intrinsics.checkParameterType, window, argumentCount: 3)
		release(to: mark)
	}

	// Refuses, while compiling, a default value that can be seen never to
	// have the type of its parameter: the name of a type, `Nil`, `True` or
	// `False`, and code written out (`sub { }`, a block). Literal numbers
	// and strings are judged where the signature is read; any other
	// expression is judged when it has been computed.
	func refuseDefaultOfWrongType(_ parameter: Parameter, expected: TypeID, _ runtime: borrowing Runtime) throws {
		guard let value = parameter.defaultValue else {
			return
		}
		var got: TypeID? = nil
		var shown = ""
		switch value.kind {
		case .typeName(let name), .termName(let name):
			if name.text == "Nil" {
				shown = "Nil"
				got = runtime.findType(named: "Nil")
				// Nothing takes it as a default but a parameter that
				// takes anything.
				if expected == .mu || got == nil {
					return
				}
			} else if name.text == "True" || name.text == "False" {
				shown = name.text
				got = runtime.findType(named: "Bool")
			} else if case .typeName = value.kind, let type = typeID(named: name.text, runtime) {
				shown = "(\(name.text))"
				got = type
			} else if case .termName = value.kind, let literal = knownConstant(named: name.text, runtime) {
				// A constant of the program whose value is written out.
				shown = literal.shown
				got = literal.type
			}
		case .integer, .string, .decimal, .floating:
			// A literal against a type only the generator knows, a class
			// of the program: the types of the language were judged where
			// the signature was read.
			switch value.kind {
			case .integer:
				got = .int
			case .string:
				got = .str
			case .decimal:
				got = .rat
			default:
				got = .num
			}
			shown = source.text(in: value.range)
			if case .string(let text) = value.kind {
				shown = text
			}
		case .routine:
			shown = "sub { }"
			got = runtime.findType(named: "Sub")
		case .block, .arrowBlock:
			shown = "-> { }"
			got = runtime.findType(named: "Block")
		default:
			break
		}
		guard let got else {
			return
		}
		if shown != "Nil" && (got == expected || runtime.typeConforms(got, to: expected)) {
			return
		}
		let wanted = runtime.types.name(of: expected)
		throw SyntaxError(
			.custom(
				typeName: "X::Parameter::Default::TypeCheck",
				fields: [
					SyntaxError.Field("what", .string("parameter")),
					SyntaxError.Field("got", .type(runtime.types.name(of: got))),
					SyntaxError.Field("expected", .type(wanted)),
				],
				message: "Default value '\(shown)' will never bind to a parameter of type \(wanted)"),
			at: value.range.upperBound,
			in: source
		)
	}

	// What a constant of the program is known to be while the unit is
	// compiled: the type and the text of an initializer that is one
	// literal, as the environment noted it where the constant was
	// declared. Nil for every other constant and every other name; the
	// value itself is computed only when the program runs.
	func knownConstant(named name: String, _ runtime: borrowing Runtime) -> (type: TypeID, shown: String)? {
		guard let literal = environment.constantLiteral(named: name, from: lexicalScope),
			let type = runtime.findType(named: literal.typeName)
		else {
			return nil
		}
		return (type, literal.shown)
	}

	// The type a parameter's only condition names (`where Int`); nil for
	// every other parameter.
	func conditionType(of parameter: Parameter, _ runtime: borrowing Runtime) -> TypeID? {
		guard parameter.constraints.count == 1, case .typeName(let name) = parameter.constraints[0].expression.kind else {
			return nil
		}
		return typeID(named: name.text, runtime)
	}

	// Code without parameters that returns what a default value written
	// as a whole number, a string, a floating-point number or the name of
	// a type gives: what a program gets that asks the parameter for its
	// default. It is a code object of its own with no tie to the routine,
	// so making it changes nothing in the code of the routine. Nil for
	// any other default value, which has no such code yet.
	@inline(never)
	mutating func compileDefaultCode(_ value: Expr, _ runtime: inout Runtime) throws -> ObjRef? {
		var thunk = CodeBuilder(name: "", parameterCount: 0)
		thunk.closureType = builder.closureType
		thunk.sourceName = source.name
		thunk.currentLine = builder.currentLine
		let result = thunk.newRegister()
		switch value.kind {
		case .integer(let literal):
			guard let number = literal.value else {
				return nil
			}
			thunk.emitLoadInt(result, Int64(number))
		case .string(let text):
			let pooled = thunk.constant(string: text)
			thunk.emit(.loadConst, result, pooled)
		case .floating(let literal):
			let pooled = thunk.constant(num: literal.value)
			thunk.emit(.loadConst, result, pooled)
		case .typeName(let name):
			guard let type = typeID(named: name.text, runtime) else {
				return nil
			}
			let pooled = thunk.constant(typeObject: type)
			thunk.emit(.loadConst, result, pooled)
		default:
			return nil
		}
		thunk.emit(.ret, result)
		let code = try thunk.finish(&runtime)
		runtime.heap.protect(.object(code))
		return code
	}

	// What a parameter's description says the parameter takes beyond its
	// type, as a constant of the code that carries the signature: the
	// value of a parameter written as a whole number or a string, or the
	// type object of the subset it is typed with. A condition written
	// after `where` has no constant yet.
	//
	// A parameter that has no subset and one condition that is the name
	// of a type (`where Int`) gets the type object of that type, which
	// answers for the condition as the condition itself does.
	// `whereType` is that type, found by `conditionType(of:_:)`.
	static func noteConstraint(
		of parameter: Parameter, subset: TypeID?, whereType: TypeID?, _ info: inout ParameterInfo, _ builder: inout CodeBuilder
	) throws {
		if !parameter.isLiteral, subset == nil, let whereType {
			info.constraint = Int32(builder.constant(typeObject: whereType).index)
			return
		}
		if parameter.isLiteral, let first = parameter.constraints.first {
			if let pooled = literalConstant(first.expression, negative: false, &builder) {
				info.constraint = Int32(pooled.index)
			}
			return
		}
		if let subset {
			info.constraint = Int32(builder.constant(typeObject: subset).index)
		}
	}

	// The value of a parameter written as a literal, as a constant of the
	// code that carries the signature: a whole number of any length, a
	// number with a fraction, a floating-point number, an imaginary one,
	// a string, `True` or `False`, each also behind a sign. Nil for a
	// literal of another form, which has no constant.
	static func literalConstant(_ expression: Expr, negative: Bool, _ builder: inout CodeBuilder) -> Constant? {
		// The digits of a literal as numbers; nil for a digit of another
		// script, which only the generator of expressions reads.
		func digits(_ text: String, radix: Int) -> [UInt8]? {
			var values: [UInt8] = []
			for scalar in text.unicodeScalars {
				let value: UInt32
				switch scalar.value {
				case 0x30...0x39:
					value = scalar.value - 0x30
				case 0x61...0x7A:
					value = scalar.value - 0x61 + 10
				case 0x41...0x5A:
					value = scalar.value - 0x41 + 10
				case 0x5F:
					continue
				default:
					return nil
				}
				guard Int(value) < radix else {
					return nil
				}
				values.append(UInt8(value))
			}
			return values.isEmpty ? nil : values
		}
		switch expression.kind {
		case .integer(let literal):
			if let number = literal.value, let small = Int64(exactly: number) {
				return builder.constant(int: negative ? -small : small)
			}
			guard let values = digits(literal.digits, radix: literal.radix) else {
				return nil
			}
			return builder.constant(integerDigits: values, radix: literal.radix, negative: negative)
		case .decimal(let literal):
			guard let whole = digits(literal.integerDigits.isEmpty ? "0" : literal.integerDigits, radix: 10) else {
				return nil
			}
			let fraction = literal.fractionDigits.isEmpty ? [] : (digits(literal.fractionDigits, radix: 10) ?? [])
			if !literal.fractionDigits.isEmpty && fraction.isEmpty {
				return nil
			}
			let denominator: [UInt8] = [1] + [UInt8](repeating: 0, count: fraction.count)
			return builder.constant(rationalNumerator: whole + fraction, denominator: denominator, negative: negative)
		case .floating(let literal):
			return builder.constant(num: negative ? -literal.value : literal.value)
		case .imaginary(let literal):
			var imaginary: Double
			switch literal {
			case .integer(let value):
				guard let number = value.value else {
					return nil
				}
				imaginary = Double(number)
			case .floating(let value):
				imaginary = value.value
			case .decimal:
				return nil
			}
			if negative {
				imaginary = -imaginary
			}
			return builder.constant(complex: ComplexNumber(re: 0, im: imaginary))
		case .string(let text):
			return negative ? nil : builder.constant(string: text)
		case .termName(let name), .typeName(let name):
			if negative || (name.text != "True" && name.text != "False") {
				return nil
			}
			return builder.constant(rooted: .bool(name.text == "True"))
		case .prefix(let reference, let operand):
			switch reference.canonicalSymbol {
			case "-", "\u{2212}":
				return literalConstant(operand, negative: !negative, &builder)
			case "+":
				return literalConstant(operand, negative: negative, &builder)
			default:
				return nil
			}
		default:
			return nil
		}
	}

	// MARK: The default and the condition of a parameter as code

	// Tells whether an expression can be compiled a second time, as code
	// of its own, next to where it is compiled for the call: it declares
	// nothing and keeps nothing between runs. Literals, names, operators,
	// calls, subscripts, composers and blocks made of such expressions
	// are; a declaration of any kind, a statement that is no expression,
	// a regex, a phaser and a statement prefix are not.
	static func canCompileTwice(_ expression: Expr) -> Bool {
		var fits = true
		TreeSurvey.visit(
			expression, reach: .unit,
			{ inner in
				switch inner.kind {
				case .integer, .decimal, .floating, .string, .interpolated, .variable, .typeName, .termName, .term, .parentheses,
					.prefix, .postfix, .infix, .listInfix, .chain, .ternary, .methodCall, .wordList, .arrayComposer, .block,
					.subscripted, .dimensionSubscript, .invocation, .pair, .hashComposer, .arrowBlock, .objectHashComposer,
					.indirectMethodCall, .selfReference, .attributeVariable, .metaMethodCall, .contextualizer, .parameterizedType,
					.qualifiedMethodCall, .capture, .definiteType, .coercionType, .whateverCode, .whateverParameter, .imaginary:
					break
				case .call(let call):
					// These two end, or compile, the code around them.
					if call.name.text == "return" || call.name.text == "EVAL" {
						fits = false
					}
				default:
					fits = false
				}
			},
			each: { statement in
				if case .expression = statement.kind {
					return
				}
				fits = false
			})
		return fits
	}

	// Tells whether an expression names a variable anywhere in it.
	static func namesVariable(_ expression: Expr) -> Bool {
		var found = false
		TreeSurvey.visit(expression, reach: .unit) { inner in
			switch inner.kind {
			case .variable, .attributeVariable, .selfReference, .whateverParameter:
				found = true
			default:
				break
			}
		}
		return found
	}

	// Code without parameters that gives what an expression gives, as a
	// code object of its own: what a program gets that asks a parameter
	// for its default. It has no scope and no topic of its own; a name
	// in it is one of the code around it, reached as a capture. Nobody
	// makes a closure of it in the frame of the code around: the runtime
	// makes one when the parameter is asked, with the variables of that
	// frame empty.
	//
	// Nil when the expression does not compile this way; the parameter
	// then has no such code, and the call is not touched. A text nested
	// too deep is no such case: that error is thrown on.
	@inline(never)
	mutating func compileValueCode(_ value: Expr, _ runtime: inout Runtime) throws -> ObjRef? {
		let position = value.range.lowerBound
		beginFunction(kind: .block, name: "", parameterCount: 0, closureType: .block, at: position)
		defer { endFunction() }
		do {
			let result = try allocate(at: position)
			let statement = Statement(kind: .expression(value), range: value.range)
			try emitDetachedEntry([statement], at: position, &runtime)
			try emitExpression(value, into: result, &runtime)
			builder.emit(.ret, result)
			let made = try builder.finish(&runtime)
			runtime.heap.protect(.object(made))
			return made
		} catch {
			if CodeGenerator.isNestedTooDeep(error) {
				throw error
			}
			return nil
		}
	}

	// The one condition of a parameter (`where { … }`, `where * > 0`) as
	// code of one argument that says whether the value meets it: what a
	// program gets that asks the parameter for its constraints. Nil for
	// a parameter with a literal, a subset, several conditions or none,
	// and for a condition that cannot be compiled a second time; a text
	// nested too deep is thrown on, as in `compileValueCode`.
	@inline(never)
	mutating func compileConditionCode(_ parameter: Parameter, _ runtime: inout Runtime) throws -> ObjRef? {
		guard !parameter.isLiteral, parameter.constraints.count == 1, subsetType(of: parameter, runtime) == nil,
			conditionType(of: parameter, runtime) == nil, CodeGenerator.canCompileTwice(parameter.constraints[0].expression)
		else {
			return nil
		}
		do {
			return try compileRefinement(parameter.constraints[0], name: "", &runtime).code
		} catch {
			if CodeGenerator.isNestedTooDeep(error) {
				throw error
			}
			return nil
		}
	}

	// MARK: Signatures that stand alone

	// What a `multi` candidate does before it takes an argument apart: it
	// asks whether the argument comes apart by the signature at all, and
	// hands the call on to the next candidate when it does not, the way a
	// failed condition does (`emitConstraints`). An argument that stands
	// for no arguments at all fails the call where it is asked.
	@inline(never)
	mutating func emitCandidateUnpackCheck(_ parameter: Parameter, _ register: Register, descriptor: Constant, record: Register?, _ runtime: inout Runtime) throws {
		let position = parameter.range.lowerBound
		let passed = builder.newLabel()
		let mark = nextRegister
		let window = try allocate(4, at: position)
		builder.emit(.move, window, register)
		builder.emit(.loadConst, window.advanced(by: 1), descriptor)
		setLine(position)
		builder.emitCallNative(runtime.bindingIntrinsics.candidateTakes, window, argumentCount: 2)
		builder.emitJump(.jumpIfTrue, window, to: passed)
		guard let record else {
			// Without a record there is nobody to hand the call to: the
			// binding below fails it with its own words.
			builder.bind(passed)
			release(to: mark)
			return
		}
		builder.emit(.move, window, record)
		let name = builder.constant(string: parameter.variable?.text ?? "<anon>")
		builder.emit(.loadConst, window.advanced(by: 1), name)
		builder.emit(.move, window.advanced(by: 2), register)
		builder.emit(.loadNil, window.advanced(by: 3))
		builder.emitCallNative(runtime.roleIntrinsics.constraintFailed, window, argumentCount: 4)
		// The native has found another candidate to try: it runs in a
		// frame above this one, and what it returns is what this call
		// returns.
		builder.emitDispatch(window, arguments: record)
		builder.emit(.ret, window)
		builder.bind(passed)
		release(to: mark)
	}

	// Makes the code object that carries a signature nobody calls: the
	// parameters as data, and a body that returns at once. It has the
	// name, the source and the kind of the code being generated, which is
	// what the failure of a binding names. A signature behind one of its
	// parameters is carried by a constant of the descriptor in its turn.
	//
	// The result is kept alive by the scope of roots the compilation runs
	// in, like every code object made on the way.
	@inline(never)
	mutating func compileSignatureDescriptor(_ signature: Signature, ofBlock: Bool, _ runtime: inout Runtime) throws -> ObjRef {
		// Code written in a block inside the function is named as a block
		// without a name is: the block has no frame of its own here, but
		// it is the code the signature stands in.
		try refuseUnsupportedForms(of: signature)
		var siteName = enclosing.isEmpty ? source.name : functionName
		if scopeChain.filter({ $0.rawValue >= 0 }).count > 1 {
			siteName = "<anon>"
		}
		var descriptor = CodeBuilder(name: siteName, parameterCount: signature.parameters.count)
		descriptor.closureType = builder.closureType
		descriptor.sourceName = source.name
		descriptor.currentLine = builder.currentLine
		descriptor.bindsSignature = true
		if let front = signature.multiInvocantCount {
			descriptor.signatureNotes.multiInvocantCount = Int32(front)
		}
		for (index, parameter) in signature.parameters.enumerated() {
			// Behind a parameter of a routine, a parameter written
			// without a type shows the type it takes.
			var info = try parameterInfo(parameter, ofBlock: ofBlock, &runtime)
			info.isMultiInvocant = index < (signature.multiInvocantCount ?? Int.max)
			try CodeGenerator.noteConstraint(
				of: parameter, subset: subsetType(of: parameter, runtime), whereType: conditionType(of: parameter, runtime), &info,
				&descriptor)
			if !extendsCoreTypes, let value = parameter.defaultValue, let code = try compileDefaultCode(value, &runtime) {
				info.defaultCode = Int32(descriptor.constant(rooted: .object(code)).index)
			}
			if !extendsCoreTypes, info.defaultCode < 0, let value = parameter.defaultValue, CodeGenerator.canCompileTwice(value),
				!CodeGenerator.namesVariable(value), let code = try compileValueCode(value, &runtime)
			{
				// Only a default that names no variable: the parameters
				// of a signature nobody calls have no registers to be
				// found in.
				info.defaultCode = Int32(descriptor.constant(rooted: .object(code)).index)
			}
			if let inner = parameter.subSignature ?? checkedCodeSignature(of: parameter, runtime) {
				let code = try compileSignatureDescriptor(inner, ofBlock: parameter.subSignature == nil ? true : ofBlock, &runtime)
				info.subSignature = Int32(descriptor.constant(rooted: .object(code)).index)
			}
			try noteAbsentContainerType(of: parameter, &info, &runtime)
			descriptor.declareParameter(index, info)
		}
		if let written = signature.returnType, written.arguments == nil, written.native == nil,
			let declared = typeID(named: written.name.text, runtime)
		{
			descriptor.returnType = declared
		}
		if let written = signature.returnType {
			let noted = try writtenReturnType(written, &runtime)
			if let type = noted.type {
				descriptor.returnType = type
			}
			if !noted.shown.isEmpty {
				descriptor.signatureNotes.returnShown = noted.shown
			}
			if let narrowed = narrowedReturnValue(written, &runtime) {
				descriptor.signatureNotes.returnConstraint = Int32(descriptor.constant(rooted: narrowed).index)
			}
		}
		if let value = signature.returnValue {
			CodeGenerator.noteReturnValue(value, in: source, &descriptor)
		}
		let result = descriptor.newRegister()
		descriptor.emit(.loadNil, result)
		descriptor.emit(.ret, result)
		let code = try descriptor.finish(&runtime)
		runtime.heap.protect(.object(code))
		return code
	}

	// A sub, a method or a block that says what it returns is code of a
	// type of its own, below its kind and below `Callable` of the type
	// returned (`Sub+{Callable[Int]}`): that is the type its closures
	// have. The units the runtime starts with keep the plain kinds.
	@inline(never)
	mutating func noteCallableType(_ runtime: inout Runtime) throws {
		let kind = builder.closureType
		guard !extendsCoreTypes, builder.returnType != .mu, kind == .sub || kind == .method || kind == .submethod || kind == .block else {
			return
		}
		// A type that cannot be made leaves the code what it was.
		if let mixed = try? runtime.callableMixinType(kind, returns: builder.returnType) {
			builder.closureType = mixed
		}
	}

	// The value a return type written `Type:D` or `Type:U` stands for:
	// the one object the runtime has for that, which is what a program
	// gets that asks the code what it returns. Nil for every other way
	// a return type is written.
	func narrowedReturnValue(_ written: TypeConstraint, _ runtime: inout Runtime) -> Value? {
		guard written.native == nil, written.arguments == nil, written.coercionSource == nil,
			written.definedness == .defined || written.definedness == .undefined,
			written.name.text != CodeGenerator.composingClassTypeName,
			!environment.isTypeCapture(named: written.name.text, from: lexicalScope),
			let type = typeID(named: written.name.text, runtime)
		else {
			return nil
		}
		return runtime.definiteTypeValue(of: type, wantsDefined: written.definedness == .defined)
	}

	// What code says about the type it returns when the name of a type
	// does not say it all: the type as it is written, for whoever asks
	// the code what it returns, and the text a signature shows. A type
	// with `:D` or `:U`, a coercion and a type with arguments are types
	// of their own; a native type and one known only when the code runs
	// have the text alone. Nothing for a plain name.
	@inline(never)
	mutating func writtenReturnType(_ written: TypeConstraint, _ runtime: inout Runtime) throws -> (type: TypeID?, shown: String) {
		let shown = CodeGenerator.typeText(written)
		if written.native != nil || lateType(written, runtime) != nil {
			return (nil, shown)
		}
		if written.name.text == CodeGenerator.composingClassTypeName {
			// In a class: the class, under its own name.
			return (currentClass, "")
		}
		if written.arguments != nil {
			var bare = written
			bare.definedness = nil
			return (try? writtenContainerType(bare, &runtime), shown)
		}
		let narrows = written.definedness == .defined || written.definedness == .undefined
		if narrows || written.coercionSource != nil {
			return (try ensureWrittenType(written, from: lexicalScope, &runtime), shown)
		}
		return (nil, "")
	}

	// Takes the value in `value` apart by a signature and binds its
	// parameters in the running frame: the native binds the arguments the
	// value stands for, as a call would, into a row of registers, and the
	// code behind it finishes each parameter as the start of a function
	// does. The registers of the row are kept: the parameters live there.
	@inline(never)
	mutating func emitUnpackedSignature(
		_ signature: Signature,
		descriptor: Constant,
		of value: Register,
		scope: ScopeID,
		ofBlock: Bool,
		owner: String = "",
		depth: Int = 1,
		record: Register? = nil,
		_ runtime: inout Runtime
	) throws {
		let position = signature.range.lowerBound
		// `record` is the record of the call of a `multi` candidate the
		// signature stands in: a condition of a parameter that fails
		// hands the call on through it.
		//
		// The native takes four arguments, the last the name of the
		// parameter the signature stands behind, and fills one register
		// per parameter. `depth` is how many signatures behind
		// parameters this one is nested in, itself included: the levels
		// above the first go into the bits above the flag.
		let row = try allocate(max(signature.parameters.count, 4), at: position)
		builder.emit(.move, row, value)
		builder.emit(.loadConst, row.advanced(by: 1), descriptor)
		builder.emitLoadInt(row.advanced(by: 2), Runtime.bindingIsSubSignature | Int64(max(depth - 1, 0)) << 8)
		let name = builder.constant(string: owner)
		builder.emit(.loadConst, row.advanced(by: 3), name)
		setLine(position)
		builder.emitCallNative(runtime.bindingIntrinsics.bindSignature, row, argumentCount: 4)
		for (index, parameter) in signature.parameters.enumerated() {
			let register = row.advanced(by: index)
			try emitBoundParameter(
				parameter,
				register,
				scope: scope,
				ofBlock: ofBlock,
				isCandidate: false,
				dispatchRecord: record,
				descriptor: nil,
				subSignatureDepth: depth,
				&runtime
			)
			if parameter.traits.contains(.rw), !parameter.isOptional, parameter.defaultValue == nil, parameter.sigilless == nil,
				let variable = parameter.variable, variable.sigil == .scalar, !CodeGenerator.collectsArguments(parameter),
				!isCoerced(parameter.type, runtime), lateType(parameter.type, runtime) == nil
			{
				// What is taken apart hands over its elements as they
				// are: one that is no variable is refused here, as an
				// argument of a call is.
				try emitWritableCheck(register, name: variable.text, at: parameter.range.lowerBound, &runtime)
			}
			if CodeGenerator.isReadonlyScalar(parameter) {
				// The variable is no parameter the compiler knows as
				// one: a read-only container makes an assignment to it
				// fail as an assignment to a parameter does.
				builder.emitCallNative(runtime.bindingIntrinsics.readonlyItem, register, argumentCount: 1)
			}
		}
	}

	// Tells whether a parameter is a scalar variable that cannot be
	// assigned to: one with `$`, without `is copy`, `is rw` and `is raw`.
	static func isReadonlyScalar(_ parameter: Parameter) -> Bool {
		guard let variable = parameter.variable, variable.sigil == .scalar, parameter.sigilless == nil else {
			return false
		}
		switch parameter.kind {
		case .slurpy, .capture:
			return false
		case .positional, .named:
			break
		}
		return !(parameter.traits.contains(.copy) || parameter.traits.contains(.rw) || parameter.traits.contains(.raw))
	}

	// MARK: Signatures where they stand

	// `my ($a, $b) := value`: the arguments the value stands for are bound
	// to the signature as a call binds them, and each variable, which the
	// scope has declared and keeps in a cell, is bound to what its
	// parameter holds. The value of the term is the signature.
	@inline(never)
	mutating func emitSignatureBinding(_ binding: SignatureBinding, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard binding.scope == .my else {
			throw notYetImplemented("Binding a signature of variables that are not declared with 'my'", at: position)
		}
		let signature = binding.signature
		// A parameter left out without a default holds `Mu`, as that of
		// a block does.
		let code = try compileSignatureDescriptor(signature, ofBlock: true, &runtime)
		let pooled = builder.constant(rooted: .object(code))
		let mark = nextRegister
		// What a type parameter of the signature stands for is kept in a
		// register of this statement, which is given back with the others:
		// the name is a type for the parameters behind it and no longer.
		var passing: [String] = []
		for name in CodeGenerator.typeCaptureNames(in: signature) {
			let key = CodeGenerator.typeCaptureName(name)
			if variableRegisters[lexicalScope]?[key] == nil {
				let home = try allocate(at: position)
				variableRegisters[lexicalScope, default: [:]][key] = home
				passing.append(key)
			}
		}
		let scopeOfNames = lexicalScope
		defer {
			for key in passing {
				variableRegisters[scopeOfNames]?[key] = nil
				variableRegisters[CodeGenerator.lateTypeScope]?[key] = nil
			}
		}
		let row = try allocate(max(signature.parameters.count, 3), at: position)
		try emitExpression(binding.value, into: row, &runtime)
		builder.emit(.loadConst, row.advanced(by: 1), pooled)
		// Assigned, the value on the right is a list of values even when
		// it is one value alone.
		builder.emitLoadInt(row.advanced(by: 2), binding.isAssignment ? Runtime.bindingIsAssignment : 0)
		setLine(binding.operatorRange.lowerBound)
		builder.emitCallNative(runtime.bindingIntrinsics.bindSignature, row, argumentCount: 3)
		let outerFailure = conditionsFailAsAssignment
		conditionsFailAsAssignment = binding.isAssignment
		defer { conditionsFailAsAssignment = outerFailure }
		for (index, parameter) in signature.parameters.enumerated() {
			try emitDeclaredParameter(parameter, row.advanced(by: index), &runtime)
		}
		builder.emit(.loadConst, row, pooled)
		builder.emitLoadInt(row.advanced(by: 1), 0)
		builder.emitCallNative(runtime.bindingIntrinsics.makeSignature, row, argumentCount: 2)
		builder.emit(.move, target, row)
		release(to: mark)
	}

	// The names of the type parameters a signature declares, those of the
	// signatures behind its parameters included.
	static func typeCaptureNames(in signature: Signature) -> [String] {
		var names: [String] = []
		for parameter in signature.parameters {
			if let capture = parameter.typeCapture {
				names.append(capture.name.text)
			}
			if let inner = parameter.subSignature {
				names += typeCaptureNames(in: inner)
			}
		}
		return names
	}

	// Finishes one parameter of a signature bound where it is declared
	// and binds its variable: what `emitBoundParameter` does for a
	// parameter that lives in its register, for a variable its scope has
	// made. The variable is kept in a cell (`TreeSurvey.boundVariables`),
	// so the registers used here are free again afterwards.
	@inline(never)
	mutating func emitDeclaredParameter(_ parameter: Parameter, _ register: Register, _ runtime: inout Runtime) throws {
		let position = parameter.range.lowerBound
		let scope = lexicalScope
		setLine(position)
		if let value = parameter.defaultValue {
			let present = builder.newLabel()
			builder.emitJumpIfPresent(register, to: present)
			let mark = nextRegister
			let computed = try allocate(at: position)
			try emitExpression(value, into: computed, &runtime)
			builder.emit(.move, register, computed)
			release(to: mark)
			builder.bind(present)
		}
		if let late = lateType(parameter.type, runtime) {
			try emitLateTypedParameter(parameter, late, register, record: nil, &runtime)
		} else if parameter.type != nil, isCoerced(parameter.type, runtime) {
			try emitParameterCoercion(parameter, register, record: nil, &runtime)
		} else if coercesIntoNative(parameter) {
			try emitNativeParameterCoercion(parameter, register, &runtime)
		}
		switch parameter.kind {
		case .slurpy, .capture:
			// The binding has made what the parameter holds.
			break
		case .positional, .named:
			if parameter.sigilless == nil {
				try emitParameterValue(parameter, from: register, into: register, scope: scope, &runtime)
			}
		}
		if let capture = parameter.typeCapture {
			// Into the register the binding set aside for it.
			let home = variableRegisters[scope]?[CodeGenerator.typeCaptureName(capture.name.text)]
			try emitCapturedType(capture, of: register, scope: scope, home: home, &runtime)
		}
		if let inner = parameter.subSignature {
			let code = try compileSignatureDescriptor(inner, ofBlock: true, &runtime)
			let pooled = builder.constant(rooted: .object(code))
			let row = try allocate(max(inner.parameters.count, 4), at: position)
			builder.emit(.move, row, register)
			builder.emit(.loadConst, row.advanced(by: 1), pooled)
			builder.emitLoadInt(row.advanced(by: 2), Runtime.bindingIsSubSignature)
			let owner = builder.constant(string: parameter.variable?.text ?? "")
			builder.emit(.loadConst, row.advanced(by: 3), owner)
			setLine(position)
			builder.emitCallNative(runtime.bindingIntrinsics.bindSignature, row, argumentCount: 4)
			for (index, nested) in inner.parameters.enumerated() {
				try emitDeclaredParameter(nested, row.advanced(by: index), &runtime)
			}
		}
		if let name = parameter.variable?.text ?? parameter.sigilless?.name {
			guard let location = locate(name) else {
				// A signature written as a value names variables that
				// have to be there already.
				throw SyntaxError(.adHoc(payload: "Lexical with name '\(name)' does not exist in this frame"), at: position, in: source)
			}
			guard parameter.variable == nil || isBoxed(name) else {
				throw internalError("The variable '\(name)' of a signature that is bound has no cell", at: position)
			}
			if CodeGenerator.isReadonlyScalar(parameter) {
				// Read-only, as a parameter is: an assignment fails with
				// the words of an assignment to a parameter.
				builder.emitCallNative(runtime.bindingIntrinsics.readonlyItem, register, argumentCount: 1)
			}
			let mark = nextRegister
			let window = try allocate(2, at: position)
			// The cell itself, from the register or from the captures.
			emitLoad(location, into: window)
			builder.emit(.move, window.advanced(by: 1), register)
			builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
			release(to: mark)
		}
		try emitConstraints(parameter, register, record: nil, &runtime)
	}

	// `:(Int $a, :$b)`: a signature as a value. The literal is compiled
	// like a block with that signature and nothing in it: its code binds
	// the arguments, computes the default values and asks the conditions,
	// so whether the signature takes a value is found out by calling it.
	@inline(never)
	mutating func emitSignatureLiteral(_ literal: SignatureLiteral, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let body = Block(statements: [], scope: literal.scope, range: literal.signature.range)
		var signature = literal.signature
		if let invocant = signature.invocant {
			// No method stands behind the signature, so the parameter in
			// front of the colon is the first positional one: that is the
			// argument it takes when a capture is matched against it. It
			// stays named as the invocant, which is how the description
			// of that first parameter comes to say so (`emitSignature`).
			signature.parameters.insert(invocant, at: 0)
		}
		let function = try compileFunction(kind: .block, name: "", body: body, signature: signature, closureType: .block, &runtime)
		let mark = nextRegister
		let window = try allocate(2, at: position)
		setLine(position)
		emitClosure(function, into: window)
		builder.emitLoadInt(window.advanced(by: 1), Runtime.signatureIsRunnable)
		builder.emitCallNative(runtime.bindingIntrinsics.makeSignature, window, argumentCount: 2)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// `2i`: the imaginary number of the literal in front of `i`, a
	// constant of the code. Both parts of a complex number are
	// floating-point numbers, so the literal is turned into the nearest
	// one here, on its digits: an integer or a fraction of any length is
	// rounded once.
	@inline(never)
	mutating func emitImaginary(_ literal: NumericLiteral, range: SourceRange, into target: Register, _ runtime: inout Runtime) throws {
		let position = range.lowerBound
		let imaginary: Double
		switch literal {
		case .integer(let value):
			let digits = try digitValues(value.digits, radix: value.radix, at: position)
			// Nothing is allocated between the making of the number and
			// its reading.
			let number = runtime.makeInt(digits: digits, radix: value.radix, negative: false)
			imaginary = runtime.double(ofNumber: number)
		case .decimal(let value):
			let whole = try digitValues(value.integerDigits, radix: 10, at: position)
			let fraction = try digitValues(value.fractionDigits, radix: 10, at: position)
			let power: [UInt8] = [1] + [UInt8](repeating: 0, count: fraction.count)
			// The numerator has to survive the making of the denominator.
			let scope = runtime.heap.openScope()
			let numerator = runtime.heap.keep(runtime.makeInt(digits: whole + fraction, radix: 10, negative: false))
			let denominator = runtime.makeInt(digits: power, radix: 10, negative: false)
			imaginary = runtime.intRatioToNum(numerator, denominator)
			runtime.heap.closeScope(scope)
		case .floating(let value):
			imaginary = value.value
		}
		let pooled = builder.constant(complex: ComplexNumber(re: 0, im: imaginary))
		builder.emit(.loadConst, target, pooled)
	}

	// `my %h is Map = …`: the variable stands for an object of the type
	// named, made of what the declaration assigns, and not for the hash or
	// the array its sigil would give it. The variable is kept in a cell
	// (`TreeSurvey.boundVariables`), which is bound to the object.
	@inline(never)
	mutating func emitContainerTypeDeclaration(
		_ declaration: VariableDeclaration,
		_ container: TypeConstraint,
		at position: Int,
		into target: Register,
		_ runtime: inout Runtime
	) throws {
		let name = declaration.variable.text
		guard isBoxed(name), let location = locate(name) else {
			throw notYetImplemented("The trait 'is \(container.name.text)' on the variable '\(name)'", at: position)
		}
		if let type = declaration.type, container.name.text == "Map", container.arguments == nil {
			// `my Int %h is Map`: a `Map` is held to no type of its values,
			// and leaving the type out would hide that.
			throw compileTimeError("X::NotParametric", "Map cannot be parameterized", at: type.range.lowerBound)
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		// A type with arguments, a role, or a plain type.
		try emitContainerTypeObject(container, into: window, &runtime)
		var count = 1
		switch declaration.initializer {
		case .assign(let initial)?:
			// As in a list assignment: the right side as it is.
			try emitExpression(initial, into: window.advanced(by: 1), &runtime)
			count = 2
		case .bind(_)?:
			throw notYetImplemented("Binding a variable declared with a type of its own", at: position)
		case nil:
			break
		}
		setLine(position)
		builder.emitCallNative(runtime.bindingIntrinsics.containerOfType, window, argumentCount: count)
		builder.emit(.move, window.advanced(by: 1), window)
		emitLoad(location, into: window)
		builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// The storage of a `state` variable declared with a type of its own
	// (`state %h is BagHash`): an object of the type, made where the
	// storage of the block's `state` variables is made, and kept as long
	// as that.
	@inline(never)
	mutating func emitStateContainerOfType(_ container: TypeConstraint, into home: Register, at position: Int, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let window = try allocate(at: position)
		try emitContainerTypeObject(container, into: window, &runtime)
		setLine(position)
		builder.emitCallNative(runtime.bindingIntrinsics.containerOfType, window, argumentCount: 1)
		builder.emit(.move, home, window)
		release(to: mark)
	}

	// Turns what was passed for a parameter into what the parameter holds.
	// `argument` and `register` may be one register.
	//
	// A scalar parameter holds the value as one item, without a container:
	// it cannot be assigned to. With `is copy` it holds a container of its
	// own with a copy; with `is rw` or `is raw`, whatever was passed. An
	// array or hash parameter is the caller's object itself, or, with
	// `is copy`, a new one with the same elements.
	//
	// `refusingJunctions` says that the parameter is one of a routine, at
	// its start, and takes one value: a junction passed for it is refused
	// there, see `ItemMode.refusingJunctions`.
	mutating func emitParameterValue(
		_ parameter: Parameter,
		from argument: Register,
		into register: Register,
		scope: ScopeID,
		refusingJunctions: Bool = false,
		_ runtime: inout Runtime
	) throws {
		let position = parameter.range.lowerBound
		let isCopy = parameter.traits.contains(.copy)
		let keepsArgument = parameter.traits.contains(.rw) || parameter.traits.contains(.raw)
		let name = parameter.variable?.text ?? ""
		if (isCopy || keepsArgument), !name.isEmpty {
			writableParameters[scope, default: []].insert(name)
		}
		if parameter.type?.native != nil, !isCopy, !parameter.traits.contains(.rw), !name.isEmpty,
			(parameter.variable?.sigil ?? .scalar) == .scalar
		{
			readonlyNativeParameters[scope, default: []].insert(name)
		}
		switch parameter.variable?.sigil ?? .scalar {
		case .scalar:
			if refusingJunctions && (isCopy || keepsArgument) {
				// Nothing below looks at the argument the way the item
				// of a plain parameter does.
				try emitJunctionRefusal(argument, at: position)
			}
			if isCopy {
				let type = try parameterType(parameter, runtime)
				var held = type ?? .mu
				var initial = type ?? .any
				if parameter.type?.coercionSource != nil, lateType(parameter.type, runtime) == nil,
					let coercion = try coercionType(of: parameter.type, &runtime)
				{
					// The copy is a variable of the coercion: what is
					// assigned to it later is converted too, and `Nil`
					// gives it the type object of the target back.
					held = coercion
					initial = coercion
				}
				var descriptor = builder.constant(
					descriptorWithConstraint: held,
					defaultType: initial,
					name: name
				)
				if let written = parameter.type, written.native != nil {
					// The copy is a variable of the native type: it
					// holds what the type makes of a value (`True` is 1),
					// and a step wraps around at the ends of its size.
					descriptor = builder.constant(nativeDescriptor: coreNative(written), name: name)
				}
				let mark = nextRegister
				let fresh = try allocate(at: position)
				builder.emit(.newScalar, fresh, descriptor)
				builder.emit(.assign, fresh, argument)
				builder.emit(.move, register, fresh)
				release(to: mark)
			} else if keepsArgument {
				if argument != register {
					builder.emit(.move, register, argument)
				}
			} else {
				builder.emit(.item, register, argument, immediate: refusingJunctions ? ItemMode.refusingJunctions : ItemMode.always)
			}
		case .array, .hash:
			builder.emit(.decont, register, argument)
			if isCopy {
				let mark = nextRegister
				let fresh = try allocate(at: position)
				// The copy is held to the type the parameter is written
				// with, as the array or the hash passed was.
				var held: TypeID? = nil
				if let written = parameter.type, written.native == nil {
					held = try parameterType(parameter, runtime)
				}
				let descriptor = builder.constant(descriptorWithConstraint: held ?? .mu, defaultType: held ?? .any, name: name)
				if parameter.variable?.sigil == .array {
					builder.emit(.newArray, fresh, descriptor)
				} else {
					builder.emit(.loadConst, fresh, descriptor)
					builder.emitCallNative(runtime.intrinsics.newHash, fresh, argumentCount: 1)
				}
				// The content, outside of a container, gives its elements.
				builder.emit(.assign, fresh, register)
				builder.emit(.move, register, fresh)
				release(to: mark)
			}
		case .code:
			builder.emit(.decont, register, argument)
		}
	}

	// The check a parameter that keeps its argument as it came makes in
	// place of the item of a plain one: the item is made into a register
	// nobody reads, which refuses a junction on the way.
	@inline(never)
	mutating func emitJunctionRefusal(_ argument: Register, at position: Int) throws {
		let mark = nextRegister
		let unread = try allocate(at: position)
		builder.emit(.item, unread, argument, immediate: ItemMode.refusingJunctions)
		release(to: mark)
	}

	// Tells whether a parameter at the start of a routine refuses a
	// junction: a positional scalar one whose type a junction does not
	// have. The parameters of a block take `Mu`, like the binding says.
	// Every other parameter is bound by the general binding, which checks
	// its type itself.
	//
	// `knownType` is the type the description of the parameter holds,
	// from a caller that has just made it for a parameter written with a
	// type: for the parameters asked about here it is the type looked up
	// below.
	func refusesJunction(_ parameter: Parameter, ofBlock: Bool, knownType: TypeID? = nil, _ runtime: borrowing Runtime) throws -> Bool {
		guard parameter.kind == .positional, parameter.type?.native == nil,
			(parameter.variable?.sigil ?? parameter.anonymousSigil ?? .scalar) == .scalar, !parameter.subSignatureInBrackets
		else {
			return false
		}
		let type = try knownType ?? parameterType(parameter, runtime) ?? (ofBlock ? .mu : .any)
		return !runtime.takesJunction(type)
	}

	// What the description of a parameter (`parameterInfo`) has found
	// out that the code which finishes the parameter asks again: the type
	// the binding checks, and whether the parameter asks for more than
	// the binding checks.
	struct DescribedParameter {
		var type: TypeID
		var isConstrained: Bool
	}

	// A parameter the program binds with `:=` is kept in a cell, like any
	// variable that is bound: the closures that captured it see the new
	// binding. Only a parameter that may be bound gets here; binding any
	// other is refused when the binding is compiled.
	mutating func emitParameterCell(_ parameter: Parameter, _ variable: Variable, _ register: Register, scope: ScopeID, _ runtime: inout Runtime) throws {
		guard boundNames.contains(variable.text), writableParameters[scope]?.contains(variable.text) ?? false else {
			return
		}
		let position = parameter.range.lowerBound
		let mark = nextRegister
		let window = try allocate(2, at: position)
		let cell = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: variable.text)
		builder.emit(.newScalar, window, cell)
		builder.emit(.move, window.advanced(by: 1), register)
		builder.emit(.move, register, window)
		builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
		release(to: mark)
		boxedVariables[scope, default: []].insert(variable.text)
	}

	// Tells whether a name means a parameter that cannot be assigned to or
	// bound: one declared without `is copy` and `is rw`.
	func isReadonlyParameter(_ name: String) -> Bool {
		guard let scope = innermostProgramScope, environment.role(of: name, from: scope) == .parameter,
			let declaring = environment.declaringScope(of: name, from: scope)
		else {
			return false
		}
		return !(writableParameters[declaring]?.contains(name) ?? false)
	}

	// MARK: Calls that can never work

	// What is known, while compiling, about an argument written as a
	// literal.
	struct KnownArgument {
		// The name of its type, as the failure shows it.
		let shown: String
		// Its type; nil for an array variable, of which only the role is
		// known.
		let type: TypeID?
		// True for a type written by its name: a type object, which no
		// native parameter is judged against while compiling.
		var isTypeObject = false
	}

	// The type of an argument that has one whatever the program does: a
	// number or string literal, `Nil`, an array variable. Anything else
	// can turn out to be anything.
	func knownArgument(_ expression: Expr, _ runtime: borrowing Runtime) -> KnownArgument? {
		switch expression.kind {
		case .integer:
			return KnownArgument(shown: "Int", type: .int)
		case .decimal:
			return KnownArgument(shown: "Rat", type: .rat)
		case .floating:
			return KnownArgument(shown: "Num", type: .num)
		case .string:
			return KnownArgument(shown: "Str", type: .str)
		case .typeName(let name):
			// A type object is of its type, and of nothing narrower.
			guard let type = typeID(named: name.text, runtime) else {
				return nil
			}
			return KnownArgument(shown: name.text, type: type, isTypeObject: true)
		case .variable(let variable):
			if variable.sigil == .array && variable.twigil == nil && !variable.isQualified {
				return KnownArgument(shown: "Positional", type: nil)
			}
			return nil
		default:
			return nil
		}
	}

	enum CallVerdict {
		// No run of the program can make the call work.
		case never
		// Nothing can be said.
		case unknown
		case fits
	}

	// Judges a call with known arguments against one signature.
	//
	// The parameters are walked from the left, each taking the next
	// argument. A named parameter is treated like a positional one here:
	// what is judged is only what can be told without running anything. A
	// parameter that takes the rest, has a default value or is `is rw`
	// ends the walk without a verdict.
	//
	// `judgingCoercions` is set for the candidates of a `multi`: a number
	// or a string written out that is neither of the type a coercion ends
	// in nor of the one it starts from is taken by no candidate. A routine
	// with one body leaves that to the binding, which names the parameter.
	func verdict(
		on arguments: [KnownArgument], against signature: Signature?, _ runtime: borrowing Runtime, judgingCoercions: Bool = false
	) -> CallVerdict {
		var next = 0
		// Set where an argument was taken without being judged: the call
		// can still be told to have too many or too few of them.
		var unjudged = false
		for parameter in signature?.parameters ?? [] {
			if parameter.collectsNamed {
				continue
			}
			switch parameter.kind {
			case .slurpy, .capture:
				return .unknown
			case .positional, .named:
				break
			}
			if parameter.defaultValue != nil || parameter.traits.contains(.rw) {
				return .unknown
			}
			guard next < arguments.count else {
				if parameter.isOptional {
					continue
				}
				return .never
			}
			let argument = arguments[next]
			next += 1
			let sigil = parameter.variable?.sigil ?? parameter.anonymousSigil ?? .scalar
			if parameter.subSignatureInBrackets, CodeGenerator.isPlainLiteral(argument) {
				// What square brackets take apart is positional, which a
				// number or a string written out never is.
				return .never
			}
			if parameter.subSignature != nil || parameter.codeSignature != nil {
				// What a signature behind the parameter takes is known
				// only when the call runs.
				return .unknown
			}
			guard sigil == .scalar else {
				if sigil == .array && argument.type == nil {
					continue
				}
				if sigil != .code {
					if CodeGenerator.isPlainLiteral(argument) {
						// A number or a string written out is neither an
						// array nor a hash.
						return .never
					}
					unjudged = true
					continue
				}
				// What a parameter with `&` takes is told only when the
				// call runs, the number of arguments included.
				return .unknown
			}
			guard let constraint = parameter.type else {
				continue
			}
			if subsetType(of: parameter, runtime) != nil || constraint.arguments != nil {
				// Whether a value belongs to a subset, or does a role with
				// these arguments, is known only when the call runs.
				return .unknown
			}
			if let source = constraint.coercionSource {
				// Whether the conversion works is known only when the
				// call runs; what the coercion takes at all is known now.
				guard judgingCoercions, CodeGenerator.isPlainLiteral(argument), let passed = argument.type,
					constraint.native == nil, source.arguments == nil, source.native == nil, source.coercionSource == nil,
					let target = typeID(named: constraint.name.text, runtime), let from = typeID(named: source.name.text, runtime)
				else {
					return .unknown
				}
				if from != .mu, !runtime.typeConforms(passed, to: target), !runtime.typeConforms(passed, to: from) {
					return .never
				}
				continue
			}
			if let native = constraint.native {
				// A native parameter takes a literal of its own kind. A
				// string never is a number, an `Int` never a `num` or a
				// `str`, and a `Num` never an `int` or a `str`; a `Rat`
				// is refused only when the call runs.
				guard let passed = argument.type, !argument.isTypeObject else {
					return .unknown
				}
				switch native {
				case .int:
					if passed == .str || passed == .num {
						return .never
					}
				case .num:
					if passed == .str || passed == .int {
						return .never
					}
				case .str:
					if passed == .int || passed == .num {
						return .never
					}
				}
				if (native == .int && passed == .int) || (native == .num && passed == .num) || (native == .str && passed == .str) {
					continue
				}
				return .unknown
			}
			// What a coercion takes is not judged here: its source may
			// take the argument.
			guard !isCoerced(constraint, runtime), let wanted = typeID(named: constraint.name.text, runtime) else {
				return .unknown
			}
			// An array variable holds a list of some kind.
			let passed = argument.type ?? .list
			if !runtime.typeConforms(passed, to: wanted) && !runtime.typeConforms(wanted, to: passed) {
				return .never
			}
		}
		if next < arguments.count {
			return .never
		}
		return unjudged ? .unknown : .fits
	}

	// A signature as the choice among `multi` candidates looks at it: the
	// parameters behind `;;` take an argument each and are asked nothing,
	// since a candidate is chosen by those in front alone. What such a
	// parameter refuses is found when the candidate is bound.
	static func chosenBy(_ signature: Signature?) -> Signature? {
		guard var judged = signature, let front = judged.multiInvocantCount else {
			return signature
		}
		var index = max(front, 0)
		while index < judged.parameters.count {
			judged.parameters[index].type = nil
			judged.parameters[index].constraints = []
			judged.parameters[index].isLiteral = false
			index += 1
		}
		return judged
	}

	// Tells whether a known argument is a number or a string written
	// out: a value that is no array, no hash and no code whatever the
	// program does.
	static func isPlainLiteral(_ argument: KnownArgument) -> Bool {
		guard let type = argument.type, !argument.isTypeObject else {
			return false
		}
		return type == .int || type == .str || type == .rat || type == .num
	}

	// The signature a routine without one has by the placeholder
	// variables of its body, when all of them are taken by position
	// (`$^a`), and the way a message shows it: `(Mu $a, Mu $b)`. Nil when
	// the body asks for anything else (`@_`, `%_`, `$:a`), which is not
	// written down to be checked.
	static func placeholderSignature(of body: Block) -> (signature: Signature, shown: String)? {
		guard let signature = body.implicitSignature else {
			return nil
		}
		var shown: [String] = []
		for parameter in signature.parameters {
			guard parameter.kind == .positional, let variable = parameter.variable, variable.sigil == .scalar else {
				return nil
			}
			shown.append("Mu " + variable.text)
		}
		return (signature, "(" + shown.joined(separator: ", ") + ")")
	}

	func callNeverWorks(_ name: String, _ message: String, at position: Int) -> SyntaxError {
		SyntaxError(
			.custom(
				typeName: "X::TypeCheck::Argument",
				fields: [SyntaxError.Field("objname", .string(name))],
				message: message
			),
			at: position,
			in: source
		)
	}

	// Checks a call of a routine of the program by name. When every
	// argument is one whose type is known while compiling, and the routine
	// can never take them, the program does not compile.
	func checkCall(of name: String, _ list: ArgumentList, at position: Int, _ runtime: borrowing Runtime) throws {
		guard let scope = innermostProgramScope, let declaring = environment.declaringScope(of: "&" + name, from: scope) else {
			return
		}
		guard let declarations = routineDeclarations[declaring]?[name], let first = declarations.first else {
			try checkAdoptedCall(of: name, list, from: scope, at: position, runtime)
			return
		}
		var known: [KnownArgument] = []
		for argument in list.arguments {
			guard case .positional(let expression) = argument, let one = knownArgument(expression, runtime) else {
				return
			}
			known.append(one)
		}
		var shown: [String] = []
		for argument in known {
			shown.append(argument.shown)
		}
		let call = "Calling \(name)(\(shown.joined(separator: ", ")))"

		if first.multiplicity == .single {
			if first.signature == nil && !first.body.placeholders.isEmpty {
				// The parameters of the routine are the placeholder
				// variables of its body. Those taken by position are
				// judged like written ones; with `@_` or `%_` among them,
				// what the routine takes is not written down here to be
				// checked.
				if let implicit = CodeGenerator.placeholderSignature(of: first.body),
					verdict(on: known, against: implicit.signature, runtime) == .never
				{
					throw callNeverWorks(name, "\(call) will never work with declared signature \(implicit.shown)", at: position)
				}
				return
			}
			if verdict(on: known, against: first.signature, runtime) == .never {
				throw callNeverWorks(name, "\(call) will never work with declared signature \(signatureGist(first.signature))", at: position)
			}
			return
		}
		var candidates: [RoutineDeclaration] = []
		for declaration in declarations {
			if declaration.signature == nil && !declaration.body.placeholders.isEmpty,
				CodeGenerator.placeholderSignature(of: declaration.body) == nil
			{
				// As above: this one takes what its body asks for.
				return
			}
			if declaration.multiplicity == .proto {
				if verdict(on: known, against: declaration.signature, runtime) == .never {
					throw callNeverWorks(name, "\(call) will never work with signature of the proto \(signatureGist(declaration.signature))", at: position)
				}
			} else {
				candidates.append(declaration)
			}
		}
		// Candidates declared further out take part in the dispatch too,
		// and they are not known here.
		if candidates.isEmpty || outerRoutineIsMulti(name, outside: declaring) {
			return
		}
		// So does the routine of the library the candidates add to.
		if joinsLibraryRoutine(name, declaredIn: declaring, declarations, runtime) {
			return
		}
		for candidate in candidates
		where verdict(
			on: known, against: CodeGenerator.chosenBy(candidate.signature ?? candidate.body.implicitSignature), runtime,
			judgingCoercions: true) != .never
		{
			return
		}
		var message = "\(call) will never work with any of these multi signatures:"
		for candidate in candidates {
			message += "\n    " + signatureGist(candidate.signature)
		}
		throw callNeverWorks(name, message, at: position)
	}

	// The same check for a text compiled while the program runs, of a
	// call of a routine of the code around it: the routine exists, so it
	// is judged by the parameters of its code. Only a routine with one
	// body is judged.
	@inline(never)
	func checkAdoptedCall(of name: String, _ list: ArgumentList, from scope: ScopeID, at position: Int, _ runtime: borrowing Runtime) throws {
		guard environment.hasContext, let held = environment.compileTimeStorage(of: "&" + name, from: scope) else {
			return
		}
		// The code around the text may hold the routine in a variable.
		let routine = runtime.heap.decont(held)
		guard runtime.heap.isInvocable(routine), let signature = runtime.signatureGist(ofCallable: routine) else {
			return
		}
		var known: [KnownArgument] = []
		var shown: [String] = []
		for argument in list.arguments {
			guard case .positional(let expression) = argument, let one = knownArgument(expression, runtime) else {
				return
			}
			known.append(one)
			shown.append(one.shown)
		}
		let parameters = runtime.heap.parameters(of: runtime.heap.code(of: routine.ref))
		if verdict(on: known, againstCompiled: parameters, runtime) == .never {
			throw callNeverWorks(
				name,
				"Calling \(name)(\(shown.joined(separator: ", "))) will never work with declared signature \(signature)",
				at: position
			)
		}
	}

	// Judges a call with known arguments against the parameters of code
	// that is compiled already. Less is known of them than of a signature
	// that is being read, so more of them end the walk without a verdict:
	// a parameter with a native type, a coercion, a default value, `:D`
	// or `:U`, a signature of its own, or one that takes the rest.
	func verdict(on arguments: [KnownArgument], againstCompiled parameters: [ParameterInfo], _ runtime: borrowing Runtime) -> CallVerdict {
		var next = 0
		// As in the verdict on a signature that is being read.
		var unjudged = false
		for parameter in parameters {
			switch parameter.kind {
			case .named, .slurpyNamed, .arguments:
				continue
			case .slurpyPositional, .capture:
				return .unknown
			case .positional:
				break
			}
			if parameter.hasDefault || parameter.isRW || parameter.isInvocant || parameter.subSignature >= 0 {
				return .unknown
			}
			guard next < arguments.count else {
				if parameter.isOptional {
					continue
				}
				return .never
			}
			let argument = arguments[next]
			next += 1
			guard parameter.sigil == .scalar else {
				if parameter.sigil == .array && argument.type == nil {
					continue
				}
				if parameter.sigil != .code {
					if CodeGenerator.isPlainLiteral(argument) {
						// A number or a string written out is neither an
						// array nor a hash.
						return .never
					}
					unjudged = true
					continue
				}
				// What a parameter with `&` takes is told only when the
				// call runs, the number of arguments included.
				return .unknown
			}
			if parameter.native != .none || parameter.definedness != .any || runtime.isCoercionType(parameter.type) {
				return .unknown
			}
			// A parameter with a condition is judged by its type like any
			// other: the type kept for it is the one the binding of a
			// call compares before the code of the routine asks about
			// the condition, so an argument of another type never gets
			// that far. Whether the condition holds is not asked here.
			// An array variable holds a list of some kind.
			let passed = argument.type ?? .list
			if !runtime.typeConforms(passed, to: parameter.type) && !runtime.typeConforms(parameter.type, to: passed) {
				return .never
			}
		}
		if next < arguments.count {
			return .never
		}
		return unjudged ? .unknown : .fits
	}
}

extension CodeGenerator {
	// `my $/ := …`, `my $! := …`: a declaration that binds one of the
	// variables the machine itself writes to. Such a variable is never
	// kept in a cell, because a match and a caught exception are stored
	// into the container its register holds; so the container stays, and
	// is given what the right side holds. A container on the right is
	// therefore not shared with the variable: a later store into either
	// is not seen through the other.
	//
	// `home` is the register of the variable.
	@inline(never)
	mutating func emitRoutineVariableBinding(_ bound: Expr, to home: Register, at position: Int, _ runtime: inout Runtime) throws {
		let value = try allocate(at: position)
		try emitValue(bound, into: value, &runtime)
		setLine(position)
		builder.emit(.assign, home, value)
	}
}
