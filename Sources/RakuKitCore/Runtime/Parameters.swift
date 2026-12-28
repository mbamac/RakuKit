// Parameters as values, and signatures made of descriptions alone.
//
// A parameter is described once, by the `ParameterInfo` of the code object
// that carries its signature. The value `Parameter` a program gets when it
// asks a signature for its parameters is a view of that description: an
// object of two fields, the code that carries the signature and the number
// of the parameter in it. Nothing is made when code is declared; the views
// are made when they are asked for, and the code lives as long as a view of
// it does, since the view holds it in a field.
//
// What a parameter answers about itself is read from the description
// (`Runtime.parameterDescription(of:)`), by methods the library registers on
// the type. Two things a description only points at, constants of the
// carrying code, are handed out as values here: the code that computes the
// default value and what the parameter takes beyond its type
// (`Runtime.parameterConstant(of:_:)`).
//
// A signature nobody wrote in a program, that of a built-in routine or one
// derived from another signature, is carried by a code object made of
// descriptions alone (`Runtime.makeSignatureDescriptor`).

extension ExceptionName {
	/// `X::StubCode`.
	public static let stubCode = ExceptionName("X::StubCode")
}

/// The native functions the code at the start of a routine calls for its
/// parameters, and the one behind the terms that stand for code still to
/// be written.
enum CoreParameterSupport {
	// See `Runtime.stubExceptionRoutineName`.
	static func stubException(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count > 0 else {
			return runtime.makeException(.stubCode, message: "Stub code executed")
		}
		// The term was told what to say: the text of whatever it was
		// given, an exception's being its message.
		let given = runtime.heap.decont(arguments[0])
		let text: String
		if runtime.heap.isDefined(given), runtime.types.isSubtype(runtime.heap.typeID(of: given), of: .exception) {
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let message = runtime.heap.keep(try runtime.callMethod(runtime.symbols.intern("message"), on: given))
			text = try runtime.stringify(message)
		} else {
			text = try runtime.stringify(given)
		}
		return runtime.makeException(.stubCode, message: text)
	}

	// How many values the enumeration a type object stands for has, as a
	// declaration of an array with that type for a size counts them: two
	// for `Bool`, and for an enumeration of a program the variables of
	// its package (`E::key`). Nil for any other type.
	static func enumerationSize(_ runtime: inout Runtime, _ type: Value) -> Int? {
		let enumeration = runtime.heap.typeID(of: type)
		if enumeration == .bool {
			return 2
		}
		guard runtime.types.isSubtype(enumeration, of: runtime.classSupport.enumerationType),
			enumeration != runtime.classSupport.enumerationType
		else {
			return nil
		}
		let prefix = runtime.types.name(of: enumeration) + "::"
		var keys = 0
		for symbol in runtime.globals.keys {
			let name = runtime.symbols.name(of: symbol)
			if name.hasPrefix(prefix), !name.dropFirst(prefix.count).contains(":") {
				keys += 1
			}
		}
		return keys > 0 ? keys : nil
	}

	// See `Runtime.shapeFitsRoutineName`.
	static func shapeFits(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 2 else {
			throw runtime.fail(.wrongArgumentCount, "\(Runtime.shapeFitsRoutineName) takes a value and at least one dimension")
		}
		let value = runtime.heap.decont(arguments[0])
		// Only an array has a shape to be asked about: a list, a range
		// or a type object has none. An array without a shape has one
		// dimension of any size.
		guard value.isObject, !runtime.heap.header(of: value.ref).isTypeObject, runtime.heap.isArray(value) else {
			return .bool(false)
		}
		let sizes: [Int]? = runtime.shape(of: value.ref)
		let wanted = arguments.count - 1
		guard (sizes?.count ?? 1) == wanted else {
			return .bool(false)
		}
		var dimension = 0
		while dimension < wanted {
			let asked = runtime.heap.decont(arguments[dimension + 1])
			let isAnySize = asked.isObject && asked.ref == runtime.core.whateverInstance
			if let sizes {
				if !isAnySize {
					if asked.isInt {
						if asked.intValue != Int64(sizes[dimension]) {
							return .bool(false)
						}
					} else if asked.isObject, runtime.heap.header(of: asked.ref).isTypeObject,
						let count = enumerationSize(&runtime, asked)
					{
						// The type of an enumeration stands for as many
						// elements as it has values.
						if count != sizes[dimension] {
							return .bool(false)
						}
					} else {
						// Whatever else stands for a dimension is asked
						// whether it takes the size.
						let answer = try runtime.callMethod(runtime.symbols.intern("ACCEPTS"), on: asked, [.int(Int64(sizes[dimension]))])
						if !(try runtime.truth(of: answer)) {
							return .bool(false)
						}
					}
				}
			} else if !isAnySize {
				// Any size is no size in particular.
				return .bool(false)
			}
			dimension += 1
		}
		return .bool(true)
	}
}

extension Runtime {
	/// The name of the routine that makes the exception of code that is
	/// still to be written (`...`, `!!!`, `???`): no arguments; returns
	/// an `X::StubCode`. No program can write the name.
	public static let stubExceptionRoutineName = "stub code"

	/// The name of the routine that tells whether an array has the shape
	/// a parameter is written with (`@a[3]`, `@a[4, *]`): the value, then
	/// one argument per dimension. The numbers of dimensions have to be
	/// the same, and every dimension of the value has to be taken by the
	/// argument that stands for it: a whole number takes that size, the
	/// star any size, anything else is asked by its `ACCEPTS`. An array
	/// without a shape has one dimension, which only the star takes.
	/// Returns a `Bool`. No program can write the name.
	public static let shapeFitsRoutineName = "parameter shape fits"

	// Called once, when the runtime is created, behind every other
	// installation.
	mutating func installCoreParameterSupport() {
		registerRoutine(Runtime.stubExceptionRoutineName, CoreParameterSupport.stubException)
		registerRoutine(Runtime.shapeFitsRoutineName, CoreParameterSupport.shapeFits)
		registerRoutine(Runtime.typedParameterRoutineName, CoreLateTypes.typedParameter)
		registerRoutine(Runtime.typedVariableRoutineName, CoreLateTypes.typedVariable)
		registerRoutine(Runtime.coercionRefusedRoutineName, CoreCoercionTypes.coercionRefused)
		registerRoutine(Runtime.conditionRefusedRoutineName, CoreRoles.conditionRefused)
		if let callable = findType(named: "Callable"), takesReturnType(callable) {
			// `Callable[Int].of`: every `Callable[T]` is below `Callable`
			// and finds the method there.
			addMethod("of", to: callable, CoreParameterizedContainers.callableOf)
		}
		// `.^lookup(name)`: the method of that name, found as
		// `.^find_method` finds it, a `FALLBACK` left out.
		addMethod("lookup", to: classSupport.metaType, CoreClasses.howLookup)
	}
}

/// The fields of a `Parameter`.
public enum ParameterLayout {
	/// The code that carries the signature the parameter belongs to: a
	/// closure or a code object.
	@inlinable @inline(__always)
	public static var code: Int { 0 }

	/// An `Int`: the number of the parameter among the parameters of the
	/// code, counted from 0, as ``Heap/parameters(of:)`` orders them.
	@inlinable @inline(__always)
	public static var index: Int { 1 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 2 }
}

/// The two constants of the carrying code a parameter's description points
/// at.
public enum ParameterConstant: Sendable {
	/// The code that computes the default value
	/// (``ParameterInfo/defaultCode``).
	case defaultCode
	/// What the parameter takes beyond its type
	/// (``ParameterInfo/constraint``).
	case constraint
}

extension Runtime {
	/// The name of the type of parameters as values.
	public static let parameterTypeName = "Parameter"

	/// The type `Parameter`: the one that exists under the name, or a new
	/// one made now. The core gives it no methods.
	public mutating func parameterType() -> TypeID {
		if let type = findType(named: Runtime.parameterTypeName) {
			return type
		}
		guard let type = try? defineType(name: Runtime.parameterTypeName, parents: [.any]) else {
			fatalError("RakuKit: the type Parameter cannot be defined")
		}
		return type
	}

	/// Tells whether a value is a `Parameter` that is not a type object. A
	/// container is not; read its content first.
	public func isParameter(_ value: Value) -> Bool {
		guard value.isObject, !heap.header(of: value.ref).isTypeObject,
			let type = findType(named: Runtime.parameterTypeName)
		else {
			return false
		}
		return types.isSubtype(heap.typeID(of: value), of: type)
			&& Int(heap.header(of: value.ref).fieldCount) >= ParameterLayout.fieldCount
	}

	/// Makes a `Parameter`.
	///
	/// - Parameters:
	///   - carrier: The code that carries the signature, a closure or a
	///     code object, in rooted memory.
	///   - index: The number of the parameter among the parameters of the
	///     code.
	/// - Returns: The parameter; not rooted.
	public mutating func makeParameter(of carrier: Value, index: Int) -> Value {
		let type = parameterType()
		let object = heap.allocate(type: type, fieldCount: ParameterLayout.fieldCount)
		heap.setField(object, ParameterLayout.code, carrier)
		heap.setField(object, ParameterLayout.index, .int(Int64(index)))
		return .object(object)
	}

	/// The code that carries the signature a value stands for: the code of
	/// a `Signature`, or the value itself when it is a closure or a code
	/// object. `nil` for any other value, a routine with several
	/// candidates among them. A container is read first.
	public func signatureCarrier(of value: Value) -> Value? {
		let content = heap.decont(value)
		if isSignature(content) {
			let carrier = heap.field(content.ref, SignatureLayout.code)
			return heap.isInvocable(carrier) ? carrier : nil
		}
		return heap.isInvocable(content) ? content : nil
	}

	/// The descriptions of the parameters a signature shows, in the order
	/// of the signature: those of the carrying code without the record of
	/// the call's arguments, which is written in no signature.
	///
	/// - Parameter value: A `Signature`, a closure or a code object.
	/// - Returns: The descriptions; empty for any other value.
	public func signatureParameters(of value: Value) -> [ParameterInfo] {
		guard let carrier = signatureCarrier(of: value) else {
			return []
		}
		return heap.parameters(of: heap.codeObject(of: carrier.ref)).filter { $0.kind != .arguments }
	}

	/// The parameters of a signature as values, in a new `List`.
	///
	/// - Parameter value: A `Signature`, a closure or a code object, in
	///   rooted memory.
	/// - Returns: The list, empty for any other value; not rooted.
	public mutating func parameterList(of value: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let list = heap.keep(makeEmptyList(type: .list))
		guard let carrier = signatureCarrier(of: value) else {
			return list
		}
		// Counted anew on every turn: making a parameter can collect, and
		// no description is held across it.
		var index = 0
		var collectsNamed = false
		while index < heap.parameters(of: heap.codeObject(of: carrier.ref)).count {
			let kind = heap.parameters(of: heap.codeObject(of: carrier.ref))[index].kind
			if kind != .arguments {
				let parameter = heap.keep(makeParameter(of: carrier, index: index))
				listPush(list, parameter)
			}
			if kind == .slurpyNamed {
				collectsNamed = true
			}
			index += 1
		}
		if !collectsNamed, takesAnyNamed(heap.codeObject(of: carrier.ref)) {
			// A method takes every named argument without saying so: the
			// parameter it has for them, `*%_`, is the one behind the
			// last, under the number no written parameter has.
			let parameter = heap.keep(makeParameter(of: carrier, index: index))
			listPush(list, parameter)
		}
		return list
	}

	// Tells whether code passes over the named arguments it has no
	// parameter for, as a method does.
	func takesAnyNamed(_ code: ObjRef) -> Bool {
		SignatureFlags(rawValue: heap.codePayload(code).pointee.signatureFlags).contains(.ignoresNamed)
	}

	// The description of the parameter a method has without writing it:
	// `*%_`, which collects the named arguments.
	static var implicitNamedParameter: ParameterInfo {
		var info = ParameterInfo(name: "%_", type: .mu)
		info.kind = .slurpyNamed
		info.sigil = .hash
		info.absentType = .mu
		info.shown = "*%_"
		return info
	}

	/// The description a `Parameter` is a view of.
	///
	/// - Parameter parameter: The value; a container is read first.
	/// - Returns: The description, or `nil` when the value is no
	///   `Parameter`.
	public func parameterDescription(of parameter: Value) -> ParameterInfo? {
		let content = heap.decont(parameter)
		guard isParameter(content) else {
			return nil
		}
		let carrier = heap.field(content.ref, ParameterLayout.code)
		let index = heap.field(content.ref, ParameterLayout.index)
		guard heap.isInvocable(carrier), index.isInt else {
			return nil
		}
		let parameters = heap.parameters(of: heap.codeObject(of: carrier.ref))
		if Int(index.intValue) == parameters.count, takesAnyNamed(heap.codeObject(of: carrier.ref)) {
			// The parameter a method has without writing it.
			return Runtime.implicitNamedParameter
		}
		guard index.intValue >= 0, Int(index.intValue) < parameters.count else {
			return nil
		}
		return parameters[Int(index.intValue)]
	}

	/// The type a `Parameter` asks its argument to have, as a type
	/// object.
	///
	/// - Returns: The type object, or `nil` when the value is no
	///   `Parameter`.
	public func parameterTypeObject(of parameter: Value) -> Value? {
		guard let description = parameterDescription(of: parameter) else {
			return nil
		}
		return .object(types.typeObject(of: description.type))
	}

	/// The signature written behind a `Parameter` as a `Signature`.
	///
	/// - Parameter parameter: The value, in rooted memory.
	/// - Returns: The signature, not rooted; `nil` when the value is no
	///   `Parameter` or has no signature behind it.
	public mutating func parameterSubSignature(of parameter: Value) -> Value? {
		guard let description = parameterDescription(of: parameter), description.subSignature >= 0 else {
			return nil
		}
		let content = heap.decont(parameter)
		let code = heap.codeObject(of: heap.field(content.ref, ParameterLayout.code).ref)
		let inner = heap.field(code, Int(description.subSignature))
		guard heap.isInvocable(inner) else {
			return nil
		}
		return makeSignature(of: inner, flags: 0)
	}

	/// One of the constants the description of a `Parameter` points at.
	///
	/// A constant that is code becomes a closure a program can call. It
	/// is made outside of any call of the routine: what the code captures
	/// from the place the routine was made at, it gets from the closure
	/// that carries the signature; what it would capture from a running
	/// call of the routine, the parameters in front of it among them, is
	/// a new empty container each.
	///
	/// - Parameters:
	///   - parameter: The value, in rooted memory.
	///   - which: The constant asked for.
	/// - Returns: The value of a parameter written as a literal as it is,
	///   code as a closure; not rooted. `nil` when the value is no
	///   `Parameter` or its description names no such constant.
	public mutating func parameterConstant(of parameter: Value, _ which: ParameterConstant) -> Value? {
		guard let description = parameterDescription(of: parameter) else {
			return nil
		}
		let constantIndex: Int32
		switch which {
		case .defaultCode:
			constantIndex = description.defaultCode
		case .constraint:
			constantIndex = description.constraint
		}
		let content = heap.decont(parameter)
		let carrier = heap.field(content.ref, ParameterLayout.code)
		let code = heap.codeObject(of: carrier.ref)
		guard constantIndex >= 0, Int(constantIndex) < heap.constantCount(of: code) else {
			return nil
		}
		let constant = heap.field(code, Int(constantIndex))
		guard heap.isCode(constant) else {
			return constant
		}
		return closure(ofConstant: constant.ref, carriedBy: carrier)
	}

	// A closure of `code`, a constant of the code `carrier` runs, made
	// without a frame of the carrier; see `parameterConstant(of:_:)`. Both
	// lie in rooted memory.
	mutating func closure(ofConstant code: ObjRef, carriedBy carrier: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let closure = allocateClosure(of: code)
		heap.protect(.object(closure))
		let count = Int(heap.codePayload(code).pointee.captureCount)
		var index = 0
		while index < count {
			// Read anew on every turn: making a container can collect.
			let source = heap.codePayload(code).pointee.captureSources[index]
			let slot = Int(source & 0xFFFF)
			var value = Value.absent
			if source & CaptureSource.fromCapture != 0, heap.isClosure(carrier),
				slot < heap.captureCount(ofClosure: carrier.ref)
			{
				value = heap.capture(slot, of: carrier.ref)
			}
			if value.isAbsent {
				value = makeScalar(descriptor: core.defaultDescriptor)
			}
			heap.setField(closure, ClosureLayout.firstCapture + index, value)
			index += 1
		}
		return .object(closure)
	}

	/// Makes the code object that carries a signature nobody wrote: the
	/// parameters as data and a body that returns at once, as the
	/// signature of a built-in routine and a signature derived from
	/// another one have it.
	///
	/// The descriptions are taken as they are, except for what points at
	/// constants of the code a description was made for (the signature
	/// behind the parameter, the code of its default value, its
	/// constraint): the new code has no such constants, so the three say
	/// "none".
	///
	/// - Parameters:
	///   - name: The name of the code, which the failure of a binding
	///     names.
	///   - parameters: The parameters, in the order of the signature.
	///   - returnType: The type the signature says is returned; `Mu` for
	///     none.
	/// - Returns: The code object, not rooted; `nil` when the
	///   descriptions do not make a signature the assembler accepts.
	public mutating func makeSignatureDescriptor(name: String, parameters: [ParameterInfo], returnType: TypeID = .mu) -> ObjRef? {
		var builder = CodeBuilder(name: name, parameterCount: parameters.count)
		builder.bindsSignature = true
		builder.returnType = returnType
		for (index, parameter) in parameters.enumerated() {
			var own = parameter
			own.subSignature = -1
			own.defaultCode = -1
			own.constraint = -1
			builder.declareParameter(index, own)
		}
		let result = builder.newRegister()
		builder.emit(.loadNil, result)
		builder.emit(.ret, result)
		return try? builder.finish(&self)
	}

	/// The signature of a built-in routine as a `Signature`, made of the
	/// description the routine was given
	/// (``declareSignature(of:_:)``). Made anew on every call; nothing
	/// keeps it.
	///
	/// - Parameters:
	///   - native: The routine.
	///   - name: The name the signature's code goes by.
	/// - Returns: The signature, not rooted; `nil` for a routine whose
	///   description names no parameters.
	public mutating func makeSignature(ofRoutine native: NativeID, name: String) -> Value? {
		guard let described = signature(ofRoutine: native), !described.parameters.isEmpty else {
			return nil
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		guard let code = makeSignatureDescriptor(name: name, parameters: described.parameters) else {
			return nil
		}
		let carrier = heap.keep(.object(code))
		return makeSignature(of: carrier, flags: 0)
	}
}
