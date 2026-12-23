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
// the text of a signature in messages, and the check of a call by name whose
// arguments can never fit.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// MARK: The text of a signature

	// A parameter as messages show it.
	//
	// `asValue` gives the parameter as a signature that is a value writes
	// it (`.raku`, `.gist`): a type that was written is shown unless it is
	// `Mu`, and a parameter without a name shows its sigil (`Int $`).
	// `impliedType` is the type such a text names for a parameter written
	// without one: that of a signature behind a parameter of a routine.
	func parameterGist(_ parameter: Parameter, asValue: Bool = false, impliedType: String? = nil) -> String {
		var text = ""
		if asValue {
			if let type = parameter.type {
				if type.text != "Mu" {
					text = type.text + " "
				}
			} else if let impliedType {
				switch parameter.kind {
				case .positional, .named:
					text = impliedType + " "
				case .slurpy, .capture:
					break
				}
			}
		} else if let type = parameter.type, type.text != "Any" {
			text = type.text + " "
		}
		// A parameter written as a sigil alone shows as that sigil.
		var variable = parameter.variable?.text ?? parameter.anonymousSigil?.rawValue ?? ""
		if let sigilless = parameter.sigilless {
			variable = "\\" + sigilless.name
		}
		if asValue && variable.isEmpty && !parameter.isLiteral {
			// Without a name: the sigil alone, that of an array for a
			// signature in square brackets.
			switch parameter.kind {
			case .positional, .named:
				variable = parameter.subSignatureInBrackets ? "@" : "$"
			case .slurpy, .capture:
				break
			}
		}
		switch parameter.kind {
		case .positional:
			text += variable
			if variable.isEmpty && parameter.type != nil {
				// A parameter that is a type alone.
				text = String(text.dropLast())
			}
			if parameter.isOptional && parameter.defaultValue == nil {
				text += "?"
			}
		case .named(let names):
			// `:$y` when the name is the variable's, `:y($z)` otherwise,
			// one layer per name.
			var inner = variable
			if names.isEmpty {
				// Passed by a name nobody can write: `:$`.
				inner = ":" + (variable.isEmpty ? "$" : variable)
			}
			for (index, name) in names.reversed().enumerated() {
				if index == 0 && String(variable.dropFirst()) == name {
					inner = ":" + inner
				} else {
					inner = ":\(name)(\(inner))"
				}
			}
			text += inner
			if !parameter.isOptional {
				text += "!"
			}
		case .slurpy(let slurpy):
			text += slurpy.rawValue + variable
		case .capture:
			text += "|" + (parameter.sigilless?.name ?? "")
		}
		for trait in parameter.traits {
			text += " is \(trait.rawValue)"
		}
		if let value = parameter.defaultValue {
			switch value.kind {
			case .integer, .decimal, .floating:
				text += " = " + source.text(in: value.range)
			case .string(let string):
				text += " = \"\(string)\""
			case .typeName(let name) where asValue:
				text += " = " + name.text
			default:
				text += " = Code.new"
			}
		}
		return text
	}

	// A signature as messages show it: `(Int $x, $y?)`. A routine declared
	// without one takes nothing.
	func signatureGist(_ signature: Signature?) -> String {
		var parts: [String] = []
		for parameter in signature?.parameters ?? [] {
			parts.append(parameterGist(parameter))
		}
		return "(" + parts.joined(separator: ", ") + ")"
	}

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

	// The type a parameter asks for, when it names one.
	func parameterType(_ parameter: Parameter, _ runtime: borrowing Runtime) throws -> TypeID? {
		guard let constraint = parameter.type else {
			return nil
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
		// A subset stands for the type it refines wherever types are
		// compared by name; its condition is checked by the code of the
		// callee. So is a coercion whose target and source no single type
		// covers: nil then, and the parameter takes what one without a
		// type takes.
		return try writtenBindingType(constraint, from: lexicalScope, runtime)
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

	// What a call has to know about a parameter. The parameters of a block
	// take `Mu` where those of a routine take `Any`.
	func parameterInfo(_ parameter: Parameter, ofBlock: Bool, impliedType: String? = nil, _ runtime: inout Runtime) throws -> ParameterInfo {
		let position = parameter.range.lowerBound
		var info = ParameterInfo(name: parameter.variable?.text ?? parameter.sigilless?.name ?? "", type: ofBlock ? .mu : .any)
		if let twigil = parameter.variable?.twigil {
			guard twigil == .dynamic else {
				throw notYetImplemented("Parameters with the twigil '\(twigil.rawValue)'", at: position)
			}
			info.isDynamic = true
		}
		info.absentType = info.type
		if let type = try parameterType(parameter, runtime) {
			info.type = type
			info.absentType = type
		}
		if let written = parameter.type, written.native != nil {
			info.native = coreNative(written)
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
		switch parameter.kind {
		case .positional:
			info.kind = .positional
		case .named(let names):
			info.kind = .named
			for name in names {
				info.names.append(runtime.symbols.intern(name))
			}
		case .slurpy(let slurpy):
			// Only an array collects arguments any other way than `*`.
			guard slurpy == .flattening || (parameter.variable?.sigil ?? parameter.anonymousSigil) == .array else {
				throw notYetImplemented("Parameters that collect arguments with '\(slurpy.rawValue)' into a variable that is no array", at: position)
			}
			info.kind = parameter.collectsNamed ? .slurpyNamed : .slurpyPositional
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
		info.shown = parameterGist(parameter, asValue: true, impliedType: impliedType)
		// A type parameter takes anything and is only known when bound,
		// which orders it like a parameter with a condition.
		info.isConstrained = isConstrained(parameter, runtime) || parameter.typeCapture != nil
		info.isRW = parameter.traits.contains(.rw)
		info.isLiteral = parameter.isLiteral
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
	// hidden parameter a `proto` with a body dispatches on.
	mutating func emitSignature(
		_ signature: Signature,
		scope: ScopeID,
		ofBlock: Bool,
		isCandidate: Bool,
		recordsArguments: Bool,
		recordsDispatch: Bool = false,
		offset: Int = 0,
		bindsInvocant: Bool = false,
		_ runtime: inout Runtime
	) throws {
		// `offset` is 1 in a method: the invocant, which the caller of this
		// function has declared, takes the first register, and the written
		// parameters follow it. `bindsInvocant` says that the invocant
		// asks for more than a call checks on its short way in.
		var binds = recordsArguments || bindsInvocant
		// The signatures written behind parameters, each as a constant of
		// this code: the description of the parameter names it, and the
		// code below takes the argument apart by it.
		var descriptors: [Int: Constant] = [:]
		for (index, parameter) in signature.parameters.enumerated() {
			var info = try parameterInfo(parameter, ofBlock: ofBlock, &runtime)
			if let inner = parameter.subSignature ?? parameter.codeSignature?.signature {
				let code = try compileSignatureDescriptor(inner, ofBlock: ofBlock, &runtime)
				let pooled = builder.constant(rooted: .object(code))
				info.subSignature = Int32(pooled.index)
				descriptors[index] = pooled
				if isCandidate && parameter.subSignature != nil {
					// Whether the candidate takes the argument is known
					// only when its code has tried to take it apart.
					info.isConstrained = true
				}
			}
			builder.declareParameter(index + offset, info)
			if !isPlain(parameter, typesAreChecked: isCandidate) {
				binds = true
			}
		}
		if recordsArguments {
			var record = ParameterInfo()
			record.kind = .arguments
			builder.declareParameter(signature.parameters.count + offset, record)
			// The record of a `proto` is what its `{*}` dispatches on;
			// that of a constrained candidate is used by the checks of
			// its conditions alone.
			if !recordsDispatch {
				argumentsRegister = Register(signature.parameters.count + offset)
			}
		}
		let dispatchRecord = recordsDispatch ? Register(signature.parameters.count + offset) : nil
		builder.bindsSignature = binds

		// The names of the scope exist for the default values from here
		// on; the scope itself is entered, with everything it declares,
		// after the last parameter is in place.
		scopeChain.append(scope)
		if variableRegisters[scope] == nil {
			variableRegisters[scope] = [:]
		}
		defer { scopeChain.removeLast() }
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
				&runtime
			)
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
		_ runtime: inout Runtime
	) throws {
		let position = parameter.range.lowerBound
		setLine(position)
		// At the start of a routine the argument may have come in
		// unchecked: a parameter that takes one value looks for a
		// junction itself.
		var refusingJunctions = false
		if startsRoutine {
			refusingJunctions = try refusesJunction(parameter, ofBlock: ofBlock, runtime)
		}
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
		if parameter.type != nil, isCoerced(parameter.type, runtime) {
			try emitParameterCoercion(parameter, register, record: dispatchRecord, &runtime)
		}
		switch parameter.kind {
		case .slurpy, .capture:
			// The binding has made what the parameter holds.
			break
		case .positional, .named:
			if let written = parameter.type, written.native != nil, coreNative(written).isSized,
				!parameter.traits.contains(.rw), !parameter.traits.contains(.raw)
			{
				// Before anything copies or wraps the value.
				try emitNarrowedParameter(coreNative(written), register, at: position, &runtime)
			}
			if parameter.sigilless == nil {
				try emitParameterValue(parameter, from: register, into: register, scope: scope, refusingJunctions: refusingJunctions, &runtime)
				if startsRoutine, parameter.traits.contains(.rw), !parameter.isOptional, parameter.defaultValue == nil,
					let variable = parameter.variable, variable.sigil == .scalar
				{
					// Only the parameter of a call: a loop hands its block
					// whatever its source holds.
					try emitWritableCheck(register, name: variable.text, at: position, &runtime)
				}
			} else if refusingJunctions {
				try emitJunctionRefusal(register, at: position)
			}
		}
		if let inner = parameter.subSignature {
			// Taken apart before anything wraps the value.
			var pooled = descriptor
			if pooled == nil {
				let code = try compileSignatureDescriptor(inner, ofBlock: ofBlock, &runtime)
				pooled = builder.constant(rooted: .object(code))
			}
			if let pooled {
				if isCandidate {
					try emitCandidateUnpackCheck(parameter, register, descriptor: pooled, record: dispatchRecord, &runtime)
				}
				try emitUnpackedSignature(
					inner, descriptor: pooled, of: register, scope: scope, ofBlock: ofBlock, owner: parameter.variable?.text ?? "", &runtime)
			}
		}
		if let sigilless = parameter.sigilless {
			try emitSigillessParameter(sigilless, register, scope: scope, &runtime)
		}
		if let variable = parameter.variable {
			variableRegisters[scope]?[variable.text] = register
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
			// argument. Only the body of a role has such names.
			guard pendingRole?.body.scope == scope else {
				throw notYetImplemented("A type parameter outside of the signature of a role", at: capture.range.lowerBound)
			}
			let type = try allocate(at: position)
			builder.emit(.decont, type, register)
			builder.emitCallNative(runtime.classIntrinsics.what, type, argumentCount: 1)
			variableRegisters[scope]?[CodeGenerator.typeCaptureName(capture.name.text)] = type
		}
		try emitConstraints(parameter, register, record: dispatchRecord, &runtime)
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
		var siteName = enclosing.isEmpty ? source.name : functionName
		if scopeChain.filter({ $0.rawValue >= 0 }).count > 1 {
			siteName = "<anon>"
		}
		var descriptor = CodeBuilder(name: siteName, parameterCount: signature.parameters.count)
		descriptor.closureType = builder.closureType
		descriptor.sourceName = source.name
		descriptor.currentLine = builder.currentLine
		descriptor.bindsSignature = true
		for (index, parameter) in signature.parameters.enumerated() {
			// Behind a parameter of a routine, a parameter written
			// without a type shows the type it takes.
			var info = try parameterInfo(parameter, ofBlock: ofBlock, impliedType: ofBlock ? nil : "Any", &runtime)
			if let inner = parameter.subSignature ?? parameter.codeSignature?.signature {
				let code = try compileSignatureDescriptor(inner, ofBlock: ofBlock, &runtime)
				info.subSignature = Int32(descriptor.constant(rooted: .object(code)).index)
			}
			descriptor.declareParameter(index, info)
		}
		if let written = signature.returnType, written.arguments == nil, written.native == nil,
			let declared = typeID(named: written.name.text, runtime)
		{
			descriptor.returnType = declared
		}
		let result = descriptor.newRegister()
		descriptor.emit(.loadNil, result)
		descriptor.emit(.ret, result)
		let code = try descriptor.finish(&runtime)
		runtime.heap.protect(.object(code))
		return code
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
		_ runtime: inout Runtime
	) throws {
		let position = signature.range.lowerBound
		// The native takes four arguments, the last the name of the
		// parameter the signature stands behind, and fills one register
		// per parameter.
		let row = try allocate(max(signature.parameters.count, 4), at: position)
		builder.emit(.move, row, value)
		builder.emit(.loadConst, row.advanced(by: 1), descriptor)
		builder.emitLoadInt(row.advanced(by: 2), Runtime.bindingIsSubSignature)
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
				dispatchRecord: nil,
				descriptor: nil,
				&runtime
			)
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
		let row = try allocate(max(signature.parameters.count, 3), at: position)
		try emitExpression(binding.value, into: row, &runtime)
		builder.emit(.loadConst, row.advanced(by: 1), pooled)
		builder.emitLoadInt(row.advanced(by: 2), 0)
		setLine(binding.operatorRange.lowerBound)
		builder.emitCallNative(runtime.bindingIntrinsics.bindSignature, row, argumentCount: 3)
		for (index, parameter) in signature.parameters.enumerated() {
			try emitDeclaredParameter(parameter, row.advanced(by: index), &runtime)
		}
		builder.emit(.loadConst, row, pooled)
		builder.emitLoadInt(row.advanced(by: 1), 0)
		builder.emitCallNative(runtime.bindingIntrinsics.makeSignature, row, argumentCount: 2)
		builder.emit(.move, target, row)
		release(to: mark)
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
		if parameter.type != nil, isCoerced(parameter.type, runtime) {
			try emitParameterCoercion(parameter, register, record: nil, &runtime)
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
			guard let location = locate(name), parameter.variable == nil || isBoxed(name) else {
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
			// argument it takes when a capture is matched against it.
			signature.invocant = nil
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
		switch parameter.variable?.sigil ?? .scalar {
		case .scalar:
			if refusingJunctions && (isCopy || keepsArgument) {
				// Nothing below looks at the argument the way the item
				// of a plain parameter does.
				try emitJunctionRefusal(argument, at: position)
			}
			if isCopy {
				let type = try parameterType(parameter, runtime)
				var descriptor = builder.constant(
					descriptorWithConstraint: type ?? .mu,
					defaultType: type ?? .any,
					name: name
				)
				if let written = parameter.type, written.native != nil, coreNative(written).isSized {
					// The copy is a variable of the native type: a step
					// wraps around at the ends of its size.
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
				let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: name)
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
	func refusesJunction(_ parameter: Parameter, ofBlock: Bool, _ runtime: borrowing Runtime) throws -> Bool {
		guard parameter.kind == .positional, parameter.type?.native == nil,
			(parameter.variable?.sigil ?? parameter.anonymousSigil ?? .scalar) == .scalar, !parameter.subSignatureInBrackets
		else {
			return false
		}
		let type = try parameterType(parameter, runtime) ?? (ofBlock ? .mu : .any)
		return !runtime.takesJunction(type)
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
	func verdict(on arguments: [KnownArgument], against signature: Signature?, _ runtime: borrowing Runtime) -> CallVerdict {
		var next = 0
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
			if parameter.subSignature != nil || parameter.codeSignature != nil {
				// What a signature behind the parameter takes is known
				// only when the call runs.
				return .unknown
			}
			guard sigil == .scalar else {
				if sigil == .array && argument.type == nil {
					continue
				}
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
			if let native = constraint.native {
				// A native parameter takes a literal of its own kind. A
				// string never is a number and an `Int` never a `num` or a
				// `str`; a `Rat` or a `Num` is refused only when the call
				// runs.
				guard let passed = argument.type, !argument.isTypeObject else {
					return .unknown
				}
				switch native {
				case .int:
					if passed == .str {
						return .never
					}
				case .num:
					if passed == .str || passed == .int {
						return .never
					}
				case .str:
					if passed == .int {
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
		return next < arguments.count ? .never : .fits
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
				// variables of its body, `@_` and `%_` among them: what
				// it takes is not written down here to be checked.
				return
			}
			if verdict(on: known, against: first.signature, runtime) == .never {
				throw callNeverWorks(name, "\(call) will never work with declared signature \(signatureGist(first.signature))", at: position)
			}
			return
		}
		var candidates: [RoutineDeclaration] = []
		for declaration in declarations {
			if declaration.signature == nil && !declaration.body.placeholders.isEmpty {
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
		for candidate in candidates where verdict(on: known, against: candidate.signature, runtime) != .never {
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
		return next < arguments.count ? .never : .fits
	}
}
