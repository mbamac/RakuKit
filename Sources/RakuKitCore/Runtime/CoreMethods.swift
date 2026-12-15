// Built-in methods of the core types, written in Swift.

/// The built-in methods of the core types.
///
/// This file is the pattern every built-in method follows.
///
/// **1. Write the method as a static function** with the signature of
/// ``NativeFunction``: `(inout Runtime, Arguments) throws(Raise) -> Value`.
/// Name it after the type and the method (`intStr` for `Int.Str`).
///
/// **2. Read the arguments.** `arguments[0]` is the invocant and is never a
/// container reference. It can be a type object (`Int.Str` is a legal call),
/// and it can be an instance of a derived type (`True.Str` reaches `Int.Str`
/// until `Bool` declares its own). The other arguments arrive as the caller
/// passed them; read them with `runtime.heap.decont(_:)` unless the method
/// really wants the container.
///
/// **3. Keep the collector in mind.** Every function that allocates
/// (`makeStr`, `makeScalar`, `allocate…`) can collect before it returns. The
/// arguments are rooted by the caller for the whole call. A value the method
/// *creates* and still needs after a later allocation is not: protect it.
///
/// ```swift
/// let scope = runtime.heap.openScope()
/// defer { runtime.heap.closeScope(scope) }
/// let first = runtime.heap.makeStr("a")
/// runtime.heap.protect(first)
/// let second = runtime.heap.makeStr("b")   // may collect; `first` survives
/// ```
///
/// A value that is returned right after it was created needs no protection.
/// Functions that take values and allocate (`makeDescriptor`, `makeScalar`)
/// protect their own parameters, so a fresh value can be passed to them
/// directly. `Runtime.makeDescriptor` is the worked example of the rule.
///
/// **4. Fail by throwing**, never by trapping, and name the class of the
/// exception: `throw runtime.raise(.divideByZero, "…")`. The message is the
/// complete text the user sees. See ``CoreExceptions`` for the pattern.
///
/// **5. Call back into Raku code only where nothing has to be suspended.**
/// A native method can run a block or a method written in Raku
/// (``CoreCallables`` shows how), but the called code then runs in a nested
/// loop, across which nothing can be suspended or resumed. A method whose
/// block must be able to do that belongs in the prelude or has to be driven
/// by the virtual machine.
///
/// **6. Register the method** in ``Runtime/installCoreMethods()`` with one
/// line. A type inherits the methods of its parents, so register a method on
/// the most general type whose instances it handles.
///
/// Fields of objects are written only through `runtime.heap.setField`.
enum CoreMethods {
	// `Mu.defined`: no allocation, a `Bool` result. `isDefined` answers for
	// every kind of value, type objects included.
	static func muDefined(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.bool(runtime.heap.isDefined(arguments[0]))
	}

	// `Mu.WHAT`: the type object of the invocant's type, which for a type
	// object is the invocant itself. No allocation, except the first time
	// an array or a hash with typed elements is asked: its type is made
	// then.
	static func muWhat(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = arguments[0]
		if value.isObject, runtime.heap.isList(value) || runtime.heap.isHash(value),
			let typed = runtime.typedContainerObject(of: value)
		{
			// An array or a hash declared with a type for its elements.
			return typed
		}
		if value.isObject, runtime.classSupport.definiteType != .null,
			runtime.heap.typeID(of: value) == runtime.classSupport.definiteType,
			!runtime.heap.header(of: value.ref).isTypeObject
		{
			// `Int:D` is a type, though it is kept as a value that holds
			// one: asked what it is, it is itself. A type parameter of a
			// role given `Int:D` stands for just that.
			return value
		}
		return runtime.typeObject(of: value)
	}

	// What a type object gives as a string: nothing, with a warning. The
	// value lies in rooted memory; the warning can run code.
	static func uninitializedStr(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> Value {
		try runtime.warn(
			"Use of uninitialized value of type \(runtime.typeName(of: value)) in string context.\n"
				+ "Methods .^name, .raku, .gist, or .say can be used to stringify it to something meaningful."
		)
		return runtime.heap.makeStr("")
	}

	// `Int.Str`: an allocation whose result is returned at once, the type
	// object as invocant, both forms of an `Int`, and a failure for an
	// invocant this implementation does not handle yet.
	static func intStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if !runtime.heap.isDefined(invocant) {
			// A type object has no digits: it stringifies to nothing, and
			// says so.
			return try uninitializedStr(&runtime, invocant)
		}
		guard runtime.heap.isInteger(invocant) else {
			throw runtime.fail(.unsupported, "Int.Str is implemented only for a defined Int, not for \(runtime.typeName(of: invocant))")
		}
		// The digits are a Swift string before the allocation, so a big
		// invocant does not have to outlive it.
		var digits = runtime.intDecimalString(invocant)
		if runtime.namedArgumentCount(of: arguments) > 0 {
			// `:superscript` and `:subscript` write the number with the
			// raised or lowered digits and minus; the first one wins.
			if try runtime.namedFlag("superscript", of: arguments) {
				digits = shifted(digits, superscript: true)
			} else if try runtime.namedFlag("subscript", of: arguments) {
				digits = shifted(digits, superscript: false)
			}
		}
		return runtime.heap.makeStr(digits)
	}

	// Decimal digits and a minus sign in their raised or lowered forms.
	static func shifted(_ digits: String, superscript: Bool) -> String {
		let raised: [UInt32] = [0x2070, 0xB9, 0xB2, 0xB3, 0x2074, 0x2075, 0x2076, 0x2077, 0x2078, 0x2079]
		var result = ""
		for scalar in digits.unicodeScalars {
			var value = scalar.value
			if value == 0x2D {
				value = superscript ? 0x207B : 0x208B
			} else if value >= 0x30 && value <= 0x39 {
				let digit = Int(value - 0x30)
				value = superscript ? raised[digit] : 0x2080 + UInt32(digit)
			}
			if let shiftedScalar = Unicode.Scalar(value) {
				result.unicodeScalars.append(shiftedScalar)
			}
		}
		return result
	}

	// What `Nil` answers to a method it does not have: `Nil` again,
	// whatever the method and its arguments. Absence stays absence along a
	// chain of calls instead of becoming an error at its first link.
	static func nilFallback(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.nilValue
	}

	// The methods that would store into `Nil` are not answered with `Nil`
	// like every other: nothing can be bound or assigned there.
	static func nilBind(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.raise(ExceptionName("X::Bind"), "Cannot bind to Nil", fields: [FaultField("target", .string("Nil"))])
	}

	// Storing a whole value and storing into one element are refused the
	// same way: `Nil` is a value that cannot be modified.
	static func nilStore(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.fail(.readOnlyAssignment, "Cannot modify an immutable Nil value")
	}
}

extension Runtime {
	/// Installs the built-in methods of the core types. Called once, when
	/// the runtime is created. See ``CoreMethods`` for the pattern.
	mutating func installCoreMethods() {
		addMethod("defined", to: .mu, CoreMethods.muDefined)
		addMethod("WHAT", to: .mu, CoreMethods.muWhat)
		addMethod("Str", to: .int, CoreMethods.intStr)
		setFallbackMethod(of: .nilType, CoreMethods.nilFallback)
	}

	/// Installs the methods of `Nil` that refuse instead of giving `Nil`.
	/// Called once, when the runtime is created, behind every other
	/// native function, so that the numbers of those stay as they are.
	mutating func installCoreNilRefusals() {
		addMethod("BIND-POS", to: .nilType, CoreMethods.nilBind)
		addMethod("BIND-KEY", to: .nilType, CoreMethods.nilBind)
		addMethod("ASSIGN-POS", to: .nilType, CoreMethods.nilStore)
		addMethod("ASSIGN-KEY", to: .nilType, CoreMethods.nilStore)
		addMethod("STORE", to: .nilType, CoreMethods.nilStore)
	}

	/// Gives a type a native function to run when a method is called that
	/// the type and its ancestors do not have, instead of the failure "no
	/// such method". Types derived from the type inherit it.
	///
	/// - Parameters:
	///   - type: The type.
	///   - function: The implementation; argument 0 is the invocant, the
	///     rest are the arguments of the call. It is not told the name.
	/// - Returns: The identifier of the registered function.
	@discardableResult
	public mutating func setFallbackMethod(of type: TypeID, _ function: @escaping NativeFunction) -> NativeID {
		let id = natives.register(name: "\(types.name(of: type)).FALLBACK", function)
		types.setFallback(.nativeFunction(id), for: type)
		return id
	}
}
