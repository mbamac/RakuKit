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
	func parameterGist(_ parameter: Parameter) -> String {
		var text = ""
		if let type = parameter.type, type.text != "Any" {
			text = type.text + " "
		}
		var variable = parameter.variable?.text ?? ""
		if let sigilless = parameter.sigilless {
			variable = "\\" + sigilless.name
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
		guard let found = typeID(named: constraint.name.text, runtime) else {
			throw notYetImplemented("The type '\(constraint.name.text)'", at: constraint.range.lowerBound)
		}
		// A subset stands for the type it refines wherever types are
		// compared by name; its condition is checked by the code of the
		// callee.
		return runtime.types.subsetBase(of: found)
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
	func parameterInfo(_ parameter: Parameter, ofBlock: Bool, _ runtime: inout Runtime) throws -> ParameterInfo {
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
		if let native = parameter.type?.native {
			switch native {
			case .int:
				info.native = .int
			case .num:
				info.native = .num
			case .str:
				info.native = .str
			}
		}
		info.definedness = definedness(of: parameter.type)
		switch parameter.variable?.sigil ?? .scalar {
		case .scalar:
			info.sigil = .scalar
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
			guard slurpy == .flattening || parameter.variable?.sigil == .array else {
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
		info.shown = parameterGist(parameter)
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
		// An array, a hash or a routine has to be one.
		return (parameter.variable?.sigil ?? .scalar) == .scalar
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
		for (index, parameter) in signature.parameters.enumerated() {
			let info = try parameterInfo(parameter, ofBlock: ofBlock, &runtime)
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
			let index = position + offset
			let register = Register(index)
			let position = parameter.range.lowerBound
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
			switch parameter.kind {
			case .slurpy, .capture:
				// The call has made what the parameter holds.
				break
			case .positional, .named:
				if parameter.sigilless == nil {
					try emitParameterValue(parameter, from: register, into: register, scope: scope, &runtime)
				}
			}
			if let inner = parameter.subSignature {
				// Taken apart before anything wraps the value.
				guard !isCandidate else {
					throw notYetImplemented("A sub-signature in a multi candidate", at: position)
				}
				try emitSubSignature(inner, of: register, scope: scope, &runtime)
			}
			if let sigilless = parameter.sigilless {
				try emitSigillessParameter(sigilless, register, scope: scope, &runtime)
			}
			if let variable = parameter.variable {
				variableRegisters[scope]?[variable.text] = register
				try emitParameterCell(parameter, variable, register, scope: scope, &runtime)
				if parameter.type?.native == .int {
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
	}

	// Turns what was passed for a parameter into what the parameter holds.
	// `argument` and `register` may be one register.
	//
	// A scalar parameter holds the value as one item, without a container:
	// it cannot be assigned to. With `is copy` it holds a container of its
	// own with a copy; with `is rw` or `is raw`, whatever was passed. An
	// array or hash parameter is the caller's object itself, or, with
	// `is copy`, a new one with the same elements.
	mutating func emitParameterValue(_ parameter: Parameter, from argument: Register, into register: Register, scope: ScopeID, _ runtime: inout Runtime) throws {
		let position = parameter.range.lowerBound
		let isCopy = parameter.traits.contains(.copy)
		let keepsArgument = parameter.traits.contains(.rw) || parameter.traits.contains(.raw)
		let name = parameter.variable?.text ?? ""
		if (isCopy || keepsArgument), !name.isEmpty {
			writableParameters[scope, default: []].insert(name)
		}
		switch parameter.variable?.sigil ?? .scalar {
		case .scalar:
			if isCopy {
				let type = try parameterType(parameter, runtime)
				let descriptor = builder.constant(
					descriptorWithConstraint: type ?? .mu,
					defaultType: type ?? .any,
					name: name
				)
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
				builder.emit(.item, register, argument, immediate: 0)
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
			let sigil = parameter.variable?.sigil ?? .scalar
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
			guard let wanted = typeID(named: constraint.name.text, runtime) else {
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
		guard let scope = innermostProgramScope,
			let declaring = environment.declaringScope(of: "&" + name, from: scope),
			let declarations = routineDeclarations[declaring]?[name], let first = declarations.first
		else {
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
}
