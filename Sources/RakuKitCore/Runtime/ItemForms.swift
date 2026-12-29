// What a method call loses with the container of its invocant, for the two
// words that ask about that container.
//
// A method is handed its invocant without the container. `.VAR` and
// `.raku` are the calls whose answer depends on it: the first gives the
// container itself, the second writes a list, an array or a hash that sits
// in one with `$` in front. The generator compiles both into a call of a
// routine registered here, with the invocant as it is.
//
// The object `.VAR` gives is the `Scalar` itself, as an object and not as
// a container: nothing takes it apart on the way into a method, so its
// methods (`default`, `of`, `name`) are ordinary methods of `Scalar`, and
// `.WHAT` answers `Scalar`.

extension Runtime {
	/// The name of the routine `.VAR` compiles into: one argument, the
	/// invocant as it is. A container comes back as the `Scalar` object it
	/// is; any other value as itself.
	public static let variableObjectRoutineName = "variable object"

	/// The name of the routine `.raku` without arguments compiles into: one
	/// argument, the invocant as it is. It calls the method `raku` of the
	/// content and, for content that would give its elements where a list
	/// is expected, marks the text as one item.
	public static let itemFormRoutineName = "raku of item"

	// The descriptor that says what a container holds by default and
	// takes: its own, that of the element it stands for, or the one an
	// attribute settles on with its first value.
	func declaredDescriptor(of container: ObjRef) -> ObjRef {
		var descriptor = heap.field(container, ScalarLayout.descriptor).ref
		var flags = DescriptorFlags(rawValue: heap.aux(of: descriptor))
		if flags.contains(.vivifying) {
			descriptor = vivifierDescriptor(container)
			flags = DescriptorFlags(rawValue: heap.aux(of: descriptor))
		}
		if flags.contains(.uninitialized) {
			descriptor = heap.field(descriptor, DescriptorLayout.settled).ref
		}
		return descriptor
	}

	/// The text `.raku` gives for a value as it is: that of its content,
	/// with `$` in front when the value sits in a container and the text
	/// is that of a list, an array or a hash written in brackets.
	///
	/// - Parameter value: The value, container included; the caller roots
	///   it.
	/// - Returns: A string object; not rooted.
	/// - Throws: ``Raise`` for what the method `raku` throws, or when the
	///   content has none.
	public mutating func itemForm(of value: Value) throws(Raise) -> Value {
		let raku = symbols.intern("raku")
		guard value.isContainer else {
			try produceAhead(of: value, Int.max)
			return try callMethod(raku, on: value)
		}
		let content = heap.decont(value)
		try produceAhead(of: content, Int.max)
		let answer = try callMethod(raku, on: content)
		// Only what gives its elements away is marked; a number in a
		// variable is written like the number.
		guard heap.isIterable(content), heap.isDefined(content), heap.isStr(answer) else {
			return answer
		}
		let text = heap.string(of: answer)
		if isSeq(content) || (heap.isSlip(content) && content != emptyValue) {
			// Their text is a call, not brackets: the mark goes around
			// all of it.
			return heap.makeStr("$(" + text + ")")
		}
		if text == "()" {
			return heap.makeStr("$( )")
		}
		guard let first = text.unicodeScalars.first, first == "(" || first == "[" || first == "{" else {
			return answer
		}
		return heap.makeStr("$" + text)
	}

	/// Installs the native functions of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreItemForms() {
		registerRoutine(Runtime.variableObjectRoutineName, CoreItemForms.variableObject)
		registerRoutine(Runtime.itemFormRoutineName, CoreItemForms.itemForm)
		addMethod("default", to: .scalar, CoreItemForms.scalarDefault)
		addMethod("of", to: .scalar, CoreItemForms.scalarOf)
		addMethod("name", to: .scalar, CoreItemForms.scalarName)
		addMethod("VAR", to: .scalar, CoreItemForms.scalarSelf)
	}
}

extension Runtime {
	/// The name of the routine behind `.VAR` of a variable written with
	/// the sigil `$`: one argument, what the variable stands for. Such a
	/// variable is a `Scalar` to a program also where the code keeps its
	/// value without a container (a parameter): the answer is then a
	/// read-only `Scalar` that holds the value, made for the asking.
	/// Anything else answers as ``variableObjectRoutineName`` does. No
	/// program can write the name.
	public static let scalarVariableObjectRoutineName = "variable object of a scalar"
}

enum CoreItemForms {
	// See `Runtime.scalarVariableObjectRoutineName`.
	static func scalarVariableObject(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.scalarVariableObjectRoutineName, &runtime)
		let value = arguments[0]
		guard !value.isContainer else {
			return try variableObject(&runtime, arguments)
		}
		if value.isObject, runtime.isVariableObjectType(runtime.heap.typeID(of: value)),
			!runtime.heap.header(of: value.ref).isTypeObject
		{
			// The object that stands for a variable in a trait: asked
			// for its variable it answers itself, so that the name it
			// gives is the name of the variable it stands for.
			return value
		}
		// The argument lies in a register of the caller.
		let container = runtime.makeScalar(descriptor: runtime.core.itemDescriptor)
		runtime.heap.setField(container.ref, ScalarLayout.value, value)
		return .object(container.ref)
	}

	// See `Runtime.variableObjectRoutineName`.
	static func variableObject(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.variableObjectRoutineName, &runtime)
		let value = arguments[0]
		guard value.isContainer else {
			return value
		}
		if value.isPlainContainer {
			// The cell of a variable that is bound to a `Proxy`: the
			// variable is the proxy. No other container holds one as its
			// content.
			let held = runtime.heap.field(value.ref, ScalarLayout.value)
			if held.isProxy {
				return .object(held.ref)
			}
		}
		if let element = runtime.packedReferenceTarget(value.ref) {
			// The stand-in of an element of an array of a native type is
			// no `Scalar` to a program: it answers as the type of
			// references to such elements, when the library has one.
			let name: String
			switch runtime.packedElement(of: element.array) {
			case .num, .num32:
				name = "NumPosRef"
			case .str:
				name = "StrPosRef"
			case .uint8, .uint16, .uint32, .uint64:
				name = "UIntPosRef"
			default:
				name = "IntPosRef"
			}
			if let type = runtime.findType(named: name) {
				return .object(runtime.types.typeObject(of: type))
			}
		}
		// The same cell, seen as an object.
		return .object(value.ref)
	}

	// See `Runtime.itemFormRoutineName`. The argument lies in a register
	// of the caller, which roots it.
	static func itemForm(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.itemFormRoutineName, &runtime)
		return try runtime.itemForm(of: arguments[0])
	}

	// The `Scalar` a method of it was called on; nil for the type object.
	static func scalar(_ runtime: borrowing Runtime, _ arguments: Arguments) -> ObjRef? {
		let invocant = arguments[0]
		// With roles mixed into it, a `Scalar` is of a class derived
		// from that type.
		guard arguments.count >= 1, invocant.isObject, runtime.types.isSubtype(runtime.heap.typeID(of: invocant), of: .scalar),
			!runtime.heap.header(of: invocant.ref).isTypeObject
		else {
			return nil
		}
		return invocant.ref
	}

	// `.VAR.default`: what the variable holds before anything is assigned
	// and after `Nil` is.
	static func scalarDefault(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let cell = scalar(runtime, arguments) else {
			return .object(runtime.core.anyObject)
		}
		return runtime.heap.field(runtime.declaredDescriptor(of: cell), DescriptorLayout.defaultValue)
	}

	// `.VAR.of`: the type the variable was declared with.
	static func scalarOf(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let cell = scalar(runtime, arguments) else {
			return .object(runtime.types.typeObject(of: .mu))
		}
		return runtime.heap.field(runtime.declaredDescriptor(of: cell), DescriptorLayout.constraint)
	}

	// `.VAR.name`: the name of the variable, empty for a container that
	// belongs to no variable.
	static func scalarName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let cell = scalar(runtime, arguments) else {
			return runtime.heap.makeStr("")
		}
		return runtime.heap.field(runtime.declaredDescriptor(of: cell), DescriptorLayout.name)
	}

	// `.VAR` of what `.VAR` gave.
	static func scalarSelf(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		arguments[0]
	}
}
