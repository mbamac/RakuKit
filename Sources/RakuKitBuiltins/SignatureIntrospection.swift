// What a signature and its parameters answer about themselves: `.params`,
// `.arity` and `.count` of a `Signature`, and the methods of a `Parameter`.
//
// A `Parameter` is a view of a description the code keeps of its signature
// (`Runtime.parameterDescription(of:)`). Every method here reads that
// description when it is asked; nothing is kept between two questions.

import RakuKitCore

enum SignatureIntrospection {
	// Installed after the other built-ins, so that the native functions
	// registered before keep their numbers.
	static func install(into runtime: inout Runtime) {
		let signature = runtime.signatureType()
		runtime.addMethod("params", to: signature, signatureParams)
		runtime.addMethod("arity", to: signature, signatureArity)
		runtime.addMethod("count", to: signature, signatureCount)
		// A signature has no text of its own as a string; `.raku` and
		// `.gist` write it.
		runtime.addMethod("Str", to: signature, TextForms.muStr)

		let parameter = runtime.parameterType()
		let texts: [(name: String, text: (ParameterInfo) -> String)] = [
			("name", { $0.name }), ("usage-name", usageName), ("sigil", sigil), ("twigil", twigil),
			("prefix", slurpMark), ("modifier", modifier),
		]
		for entry in texts {
			let text = entry.text
			addMethod(entry.name, to: parameter, &runtime) { (runtime: inout Runtime, _: Value, description: ParameterInfo) throws(Raise) -> Value in
				runtime.heap.makeStr(text(description))
			}
		}
		let marks: [(name: String, holds: (ParameterInfo) -> Bool)] = [
			("named", { $0.kind == .named || $0.kind == .slurpyNamed }),
			("positional", { $0.kind == .positional }),
			("slurpy", { $0.kind == .slurpyPositional || $0.kind == .slurpyNamed }),
			("capture", { $0.kind == .capture }),
			("onearg", { $0.kind == .slurpyPositional && $0.slurp == .singleArgument }),
			("raw", SignatureWords.isRaw),
			("rw", { $0.isRW }),
			("copy", { $0.isCopy }),
			("readonly", { !SignatureWords.isRaw($0) && !$0.isRW && !$0.isCopy }),
			("invocant", { $0.isInvocant }),
			("multi-invocant", { $0.isMultiInvocant }),
			("untyped", isUntyped),
		]
		for entry in marks {
			let holds = entry.holds
			addMethod(entry.name, to: parameter, &runtime) { (_: inout Runtime, _: Value, description: ParameterInfo) throws(Raise) -> Value in
				.bool(holds(description))
			}
		}
		let answers: [(name: String, answer: Answer)] = [
			("optional", mayBeLeftOut), ("suffix", suffix), ("type", askedType), ("of", askedType), ("nominal_type", nominalType),
			("coerce_type", coerceType), ("named_names", namedNames), ("default", defaultCode),
			("constraint_list", constraintList), ("constraints", constraints), ("type_captures", typeCaptures),
			("sub_signature", subSignature), ("signature_constraint", signatureConstraint),
		]
		for entry in answers {
			addMethod(entry.name, to: parameter, &runtime, entry.answer)
		}
		runtime.addMethod("raku", to: parameter, parameterRaku)
		runtime.addMethod("gist", to: parameter, parameterGist)
		runtime.addMethod("ACCEPTS", to: parameter, parameterAccepts)

		runtime.addMethod("cando", to: .code, codeCanDo)
		if let callable = runtime.findType(named: "Callable") {
			runtime.addMethod("of", to: callable, callableOf)
			runtime.addMethod("returns", to: callable, callableOf)
		}
		// `Positional[Int].of`: every `Positional[T]` is below `Positional`
		// and finds the method there, and so does `Associative[T]`. A class
		// that does one of the roles gets its methods from the role of the
		// prelude instead.
		if let positional = runtime.findType(named: "Positional") {
			runtime.addMethod("of", to: positional, argumentOf)
		}
		if let associative = runtime.findType(named: "Associative") {
			runtime.addMethod("of", to: associative, argumentOf)
			runtime.addMethod("keyof", to: associative, associativeKeyof)
		}
	}

	// MARK: Roles of containers

	// The type a role was written with, `Mu` for the role without one.
	static func argumentOf(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		return .object(runtime.types.typeObject(of: runtime.containerElementType(of: type) ?? .mu))
	}

	// The keys of an `Associative[T]` that names no type for them.
	static func associativeKeyof(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let keys = runtime.coercionType(target: .str, definedness: .any, source: .any)
		return .object(runtime.types.typeObject(of: keys))
	}

	// MARK: Code

	// `.cando(CAPTURE)`: the code in a list when its signature takes the
	// arguments, and an empty list when it does not; of a routine with
	// several candidates those that take them, the narrowest first.
	// Arguments that are no capture are taken as the arguments themselves.
	static func codeCanDo(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, "cando", "Code", invocant)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var passed = Value.absent
		if arguments.count == 2 {
			let given = runtime.heap.decont(arguments[1])
			if Captures.isCapture(&runtime, given) {
				passed = runtime.heap.keep(given)
			}
		}
		if passed.isAbsent {
			var positional: [Value] = []
			var index = 1
			while index < arguments.count {
				positional.append(arguments[index])
				index += 1
			}
			passed = runtime.heap.keep(Captures.make(&runtime, positional: positional, named: []))
		}
		var candidates = runtime.candidateValues(of: invocant)
		if runtime.heap.isDispatcher(invocant) {
			// Those a call would try, in that order; their conditions are
			// asked below.
			let list = Captures.positional(runtime, passed)
			var positional: [Value] = []
			var index = 0
			while index < runtime.heap.listCount(list.ref) {
				let slot = runtime.heap.listSlot(list.ref, Int64(index))
				positional.append(slot.isAbsent ? runtime.listValue(list.ref, index) : slot)
				index += 1
			}
			let named = Captures.entries(runtime, of: Captures.named(runtime, passed))
			candidates = try runtime.acceptingCandidates(of: invocant, positional, named: named)
		}
		let signatureName = runtime.symbols.intern("signature")
		let acceptsName = runtime.symbols.intern("ACCEPTS")
		// The dispatcher keeps its candidates alive, and the call the
		// dispatcher.
		var taking: [Value] = []
		for candidate in candidates {
			guard hasNativeArguments(runtime, for: candidate, in: passed) else {
				continue
			}
			let signature = runtime.heap.keep(try runtime.callMethod(signatureName, on: candidate))
			let verdict = runtime.heap.keep(try runtime.callMethod(acceptsName, on: signature, [passed]))
			if try runtime.truth(of: verdict) {
				taking.append(candidate)
			}
		}
		return runtime.makeList(taking)
	}

	// Whether every positional parameter of a native type gets a variable
	// of a native type from the capture. A candidate does not unbox its
	// arguments, so the value 1 is none for `int $x`; whether the variable
	// is of the right type is asked of the signature.
	static func hasNativeArguments(_ runtime: borrowing Runtime, for candidate: Value, in passed: Value) -> Bool {
		guard runtime.heap.isInvocable(candidate) else {
			return true
		}
		let list = Captures.positional(runtime, passed)
		let count = runtime.heap.listCount(list.ref)
		var position = 0
		for parameter in runtime.heap.parameters(of: runtime.heap.code(of: candidate.ref)) where parameter.kind == .positional {
			guard position < count else {
				return true
			}
			if parameter.native != .none && parameter.sigil == .scalar
				&& !isNativeVariable(runtime, runtime.heap.listSlot(list.ref, Int64(position)))
			{
				return false
			}
			position += 1
		}
		return true
	}

	// Whether an argument is a variable declared with a native type.
	static func isNativeVariable(_ runtime: borrowing Runtime, _ argument: Value) -> Bool {
		guard argument.isPlainContainer, runtime.heap.typeID(of: argument) == .scalar else {
			return false
		}
		let descriptor = runtime.heap.field(argument.ref, ScalarLayout.descriptor).ref
		let flags = DescriptorFlags(rawValue: runtime.heap.aux(of: descriptor))
		return !flags.isDisjoint(with: [.nativeInt, .nativeNum, .nativeStr])
	}

	// `Callable[T].of`: the type `T`, `Mu` for the role without one. Code
	// answers for itself.
	static func callableOf(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		return runtime.returnTypeValue(ofCallableType: type) ?? .object(runtime.types.typeObject(of: .mu))
	}

	// The body of a method of `Parameter`: the parameter, outside of a
	// container and in rooted memory, and its description.
	typealias Answer = (_ runtime: inout Runtime, _ parameter: Value, _ description: ParameterInfo) throws(Raise) -> Value

	// Adds a method that only an instance answers.
	static func addMethod(_ name: String, to type: TypeID, _ runtime: inout Runtime, _ answer: @escaping Answer) {
		runtime.addMethod(name, to: type) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			let parameter = runtime.heap.decont(arguments[0])
			guard let description = runtime.parameterDescription(of: parameter) else {
				throw Support.typeObjectInvocant(&runtime, name, Runtime.parameterTypeName, parameter)
			}
			return try answer(&runtime, parameter, description)
		}
	}

	// MARK: Signatures

	// The signature a method was called on, which has to be an instance.
	static func invocant(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard runtime.isSignature(value) else {
			throw Support.typeObjectInvocant(&runtime, method, Runtime.signatureTypeName, value)
		}
		return value
	}

	// `.params`: the parameters in a `List`.
	static func signatureParams(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let signature = try invocant(&runtime, arguments, "params")
		return runtime.parameterList(of: signature)
	}

	// `.arity`: the fewest positional arguments a call has to pass, the
	// invocant among them.
	static func signatureArity(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let taken = try counts(&runtime, arguments, "arity")
		return .int(Int64(taken.arity))
	}

	// `.count`: the most positional arguments a call can pass, `Inf` when a
	// parameter takes the rest.
	static func signatureCount(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try counts(&runtime, arguments, "count").countValue
	}

	static func counts(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) -> CodeIntrospection.PositionalCounts {
		let signature = try invocant(&runtime, arguments, method)
		guard let carrier = runtime.signatureCarrier(of: signature),
			let counts = CodeIntrospection.positionalCounts(runtime, carrier)
		else {
			throw runtime.fail(.invalidOperand, "\(method) needs a signature that code carries")
		}
		return counts
	}

	// MARK: Names

	// A parameter written without a sigil (`\a`, `+a`): its name says so.
	static func isSigilless(_ description: ParameterInfo) -> Bool {
		guard description.kind != .capture, let first = description.name.unicodeScalars.first else {
			return false
		}
		return !["$", "@", "%", "&"].contains(first)
	}

	// `.usage-name`: the name without sigil and twigil, which leaves
	// nothing of `$!`.
	static func usageName(_ description: ParameterInfo) -> String {
		var name = Substring(description.name)
		if !isSigilless(description) && description.kind != .capture {
			name = name.dropFirst()
			if let first = name.first, ["*", "!", "."].contains(first) {
				name = name.dropFirst()
			}
		}
		return String(name)
	}

	static func sigil(_ description: ParameterInfo) -> String {
		if description.kind == .capture {
			return "|"
		}
		if isSigilless(description) {
			return "\\"
		}
		switch description.sigil {
		case .scalar:
			return "$"
		case .array:
			return "@"
		case .hash:
			return "%"
		case .code:
			return "&"
		}
	}

	static func twigil(_ description: ParameterInfo) -> String {
		if description.twigil != 0 {
			return String(UnicodeScalar(description.twigil))
		}
		return description.isDynamic ? "*" : ""
	}

	// `.prefix`: what is written in front of a parameter that collects
	// arguments.
	static func slurpMark(_ description: ParameterInfo) -> String {
		switch description.kind {
		case .slurpyNamed:
			return "*"
		case .slurpyPositional:
			switch description.slurp {
			case .flattening:
				return "*"
			case .unflattening:
				return "**"
			case .singleArgument:
				return "+"
			}
		case .positional, .named, .capture, .arguments:
			return ""
		}
	}

	// `.modifier`: `:D` or `:U` behind the type. Behind a type in front of
	// `@`, `%` or `&` it belongs to the elements, and so to the type.
	static func modifier(_ description: ParameterInfo) -> String {
		guard description.sigil == .scalar else {
			return ""
		}
		switch description.definedness {
		case .any:
			return ""
		case .defined:
			return ":D"
		case .undefined:
			return ":U"
		}
	}

	// `.suffix`: `?` for a positional parameter that may be left out and
	// has no default value, `!` for a named one that may not.
	static func suffix(_ runtime: inout Runtime, _ parameter: Value, _ description: ParameterInfo) throws(Raise) -> Value {
		let canBeAbsent = isOptional(runtime, parameter, description)
		var text = ""
		if description.kind == .positional && canBeAbsent && !description.hasDefault {
			text = "?"
		} else if description.kind == .named && !canBeAbsent {
			text = "!"
		}
		return runtime.heap.makeStr(text)
	}

	// `.named_names`: the names a named parameter is passed under, the
	// innermost first; one that has none (`:$`) is passed under the empty
	// name.
	static func namedNames(_ runtime: inout Runtime, _: Value, _ description: ParameterInfo) throws(Raise) -> Value {
		var names: [String] = []
		if description.kind == .named {
			for name in description.names.reversed() {
				names.append(runtime.symbols.name(of: name))
			}
			if names.isEmpty {
				names.append("")
			}
		}
		return textList(&runtime, names)
	}

	// `.type_captures`: the names the parameter gives to the type of its
	// argument.
	static func typeCaptures(_ runtime: inout Runtime, _: Value, _ description: ParameterInfo) throws(Raise) -> Value {
		textList(&runtime, description.typeCaptureNames)
	}

	// A `List` of strings; not rooted.
	static func textList(_ runtime: inout Runtime, _ texts: [String]) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: texts.count))
		for text in texts {
			runtime.listPush(list, runtime.heap.makeStr(text))
		}
		return list
	}

	// MARK: Marks

	// `.untyped`: whether the parameter asks nothing of its argument. A
	// parameter that names the type of its argument (`::T`) counts as one
	// with a condition where candidates are ordered, but asks nothing.
	static func isUntyped(_ description: ParameterInfo) -> Bool {
		description.type == .mu && description.sigil == .scalar && !SignatureWords.isCoerced(description)
			&& !SignatureWords.hasCondition(description) && !description.isLiteral
			&& description.subSignature < 0 && description.constraint < 0
	}

	// `.optional`.
	static func mayBeLeftOut(_ runtime: inout Runtime, _ parameter: Value, _ description: ParameterInfo) throws(Raise) -> Value {
		.bool(isOptional(runtime, parameter, description))
	}

	// Whether a call may leave the argument out. Code that takes its
	// arguments as they lie says only how many of them it needs: the
	// topic of a block, the operands of an operator.
	static func isOptional(_ runtime: borrowing Runtime, _ parameter: Value, _ description: ParameterInfo) -> Bool {
		if description.isOptional || description.hasDefault {
			return true
		}
		guard description.kind == .positional else {
			return false
		}
		let code = runtime.heap.code(of: runtime.heap.field(parameter.ref, ParameterLayout.code).ref)
		let index = runtime.heap.field(parameter.ref, ParameterLayout.index).intValue
		return !runtime.heap.bindsSignature(of: code) && index >= Int64(runtime.heap.requiredParameterCount(of: code))
	}

	// MARK: Types

	// `.type` and `.of`: the type an argument has to have. A sigil asks for
	// a role (`Positional`), and a type in front of one for the role with
	// elements of the type (`Positional[Int]`).
	static func askedType(_ runtime: inout Runtime, _: Value, _ description: ParameterInfo) throws(Raise) -> Value {
		if SignatureWords.isCoerced(description) {
			// The type that coerces: `Int(Any)`.
			guard let coercion = runtime.coercionType(ofParameter: description) else {
				throw notYetImplemented(&runtime, "The type of a parameter that coerces its argument")
			}
			return .object(runtime.types.typeObject(of: coercion))
		}
		if let whole = SignatureWords.typeWithArguments(description) {
			return .object(runtime.types.typeObject(of: whole))
		}
		let written = writtenType(runtime, description)
		let roleName: String
		switch description.sigil {
		case .scalar:
			return .object(runtime.types.typeObject(of: written))
		case .array:
			roleName = "Positional"
		case .hash:
			roleName = "Associative"
		case .code:
			roleName = "Callable"
		}
		guard let role = runtime.findType(named: roleName) else {
			throw runtime.raise(.internalError, "The role \(roleName) is missing")
		}
		guard description.checksElements || (written != .any && written != .mu) else {
			return .object(runtime.types.typeObject(of: role))
		}
		guard runtime.takesElementType(role) || runtime.takesReturnType(role) else {
			throw notYetImplemented(&runtime, "\(roleName)[\(runtime.types.name(of: written))] as the type of a parameter")
		}
		let typed = try runtime.parameterizedPositionalType(role, element: written, definedness: description.definedness)
		return .object(runtime.types.typeObject(of: typed))
	}

	// The type in front of the parameter. A description keeps the type the
	// values of a native type have, and beside it which native type it is.
	static func writtenType(_ runtime: borrowing Runtime, _ description: ParameterInfo) -> TypeID {
		guard let name = nativeName(description.native), let native = runtime.findType(named: name) else {
			return description.type
		}
		return native
	}

	static func nativeName(_ native: ParameterInfo.Native) -> String? {
		switch native {
		case .none:
			return nil
		case .int:
			return "int"
		case .num:
			return "num"
		case .str:
			return "str"
		case .int8:
			return "int8"
		case .int16:
			return "int16"
		case .int32:
			return "int32"
		case .uint8:
			return "uint8"
		case .uint16:
			return "uint16"
		case .uint32:
			return "uint32"
		case .uint64:
			return "uint"
		case .num32:
			return "num32"
		}
	}

	// `.nominal_type`: the type the parameter holds in the end, without
	// what a coercion says about the argument.
	static func nominalType(_ runtime: inout Runtime, _ parameter: Value, _ description: ParameterInfo) throws(Raise) -> Value {
		if SignatureWords.isCoerced(description) {
			return .object(runtime.types.typeObject(of: description.absentType))
		}
		return try askedType(&runtime, parameter, description)
	}

	// `.coerce_type`: the type the argument is turned into, with what it
	// asks about being defined; `Mu` when it is left as it is.
	static func coerceType(_ runtime: inout Runtime, _: Value, _ description: ParameterInfo) throws(Raise) -> Value {
		guard SignatureWords.isCoerced(description) else {
			return .object(runtime.types.typeObject(of: .mu))
		}
		guard let coercion = runtime.coercionType(ofParameter: description) else {
			throw notYetImplemented(&runtime, "The type a parameter coerces its argument to")
		}
		let target = runtime.coercionTarget(of: coercion)
		let definedness = runtime.coercionDefinedness(of: coercion)
		if definedness != .any {
			return runtime.definiteTypeValue(of: target, wantsDefined: definedness == .defined)
		}
		return .object(runtime.types.typeObject(of: target))
	}

	// MARK: Values and conditions

	// `.default`: code that gives the default value; the type `Code` for a
	// parameter without one.
	static func defaultCode(_ runtime: inout Runtime, _ parameter: Value, _ description: ParameterInfo) throws(Raise) -> Value {
		if let code = runtime.parameterConstant(of: parameter, .defaultCode) {
			return code
		}
		if description.hasDefault {
			throw notYetImplemented(&runtime, "The default value of this parameter as code")
		}
		return .object(runtime.types.typeObject(of: .code))
	}

	// `.constraint_list`: what the argument is matched against besides the
	// type, in a `List`: the value of a parameter written as a literal, or
	// the code of a condition.
	static func constraintList(_ runtime: inout Runtime, _ parameter: Value, _ description: ParameterInfo) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		let constraint = runtime.parameterConstant(of: parameter, .constraint)
		// Whether the constant is the subset the parameter is typed with,
		// and not the condition written beside it.
		var isSubset = false
		if let constraint {
			runtime.listPush(list, constraint)
			if Support.isTypeObject(runtime, constraint) {
				let held = runtime.heap.typeID(of: constraint)
				isSubset = runtime.types.isSubset(held) && runtime.types.subsetBase(of: held) == description.type
			}
		}
		// A list without a condition the parameter has would say that
		// there is none.
		if description.isLiteral && constraint == nil {
			throw notYetImplemented(&runtime, "The value of this parameter as a constraint")
		}
		if SignatureWords.hasCondition(description) && (constraint == nil || isSubset) {
			throw notYetImplemented(&runtime, "The condition of this parameter as a constraint")
		}
		return list
	}

	// `.constraints`: the same as a junction every value of which has to
	// match; one of no values matches anything.
	static func constraints(_ runtime: inout Runtime, _ parameter: Value, _ description: ParameterInfo) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(try constraintList(&runtime, parameter, description))
		return runtime.makeJunction(.all, of: list)
	}

	// `.sub_signature`: the signature the argument is taken apart by; the
	// type `Signature` when there is none.
	static func subSignature(_ runtime: inout Runtime, _ parameter: Value, _ description: ParameterInfo) throws(Raise) -> Value {
		innerSignature(&runtime, parameter, isAsked: description.sigil != .code)
	}

	// `.signature_constraint`: the signature the code passed has to have
	// (`&c:(Int)`).
	static func signatureConstraint(_ runtime: inout Runtime, _ parameter: Value, _ description: ParameterInfo) throws(Raise) -> Value {
		innerSignature(&runtime, parameter, isAsked: description.sigil == .code)
	}

	// The signature written behind the parameter when the parameter has it
	// in the sense that was asked for, and the type `Signature` if not.
	static func innerSignature(_ runtime: inout Runtime, _ parameter: Value, isAsked: Bool) -> Value {
		if isAsked, let inner = runtime.parameterSubSignature(of: parameter) {
			return inner
		}
		let signature = runtime.signatureType()
		return .object(runtime.types.typeObject(of: signature))
	}

	static func notYetImplemented(_ runtime: inout Runtime, _ feature: String) -> Raise {
		runtime.raise(
			.notYetImplemented,
			"\(feature) not yet implemented. Sorry.",
			fields: [FaultField("feature", .string(feature))]
		)
	}

	// MARK: Text

	// `.raku`: the parameter as the signature of a routine writes it.
	static func parameterRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let parameter = runtime.heap.decont(arguments[0])
		return runtime.heap.makeStr(runtime.parameterText(of: parameter) ?? runtime.typeName(of: parameter))
	}

	// `.gist`: the same.
	static func parameterGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let parameter = runtime.heap.decont(arguments[0])
		return runtime.heap.makeStr(runtime.parameterText(of: parameter) ?? Support.typeObjectGist(runtime, parameter))
	}

	// MARK: Matching

	// `.ACCEPTS(TOPIC)`: another parameter is taken when every argument it
	// takes is one this parameter takes too; the type object takes what is
	// of the type.
	static func parameterAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "ACCEPTS", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isParameter(invocant) else {
			return try TypeAndEquivalence.typeAccepts(&runtime, invocant, arguments[1])
		}
		let topic = runtime.heap.decont(arguments[1])
		guard runtime.isParameter(topic) else {
			return try TypeAndEquivalence.muAccepts(&runtime, arguments)
		}
		return .bool(runtime.parameter(topic, fitsInto: invocant))
	}
}
