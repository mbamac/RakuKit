// Signatures as values, and binding a value to a signature where no call is
// made.
//
// A signature is always carried by a code object: the table of parameters a
// call binds from is the only description of one there is. A routine or a
// block carries its own. A signature that stands alone is carried by a code
// object nobody runs for its result, a *descriptor*: the generator builds it
// like any code, declares the parameters, and gives it a body that returns
// at once. Three constructs have one:
//
// - a sub-signature (`sub f($p ($a, $b))`, `-> [$a, $b]`), as a constant of
//   the code that owns the parameter (`ParameterInfo.subSignature`);
// - a declaration that binds (`my ($a, $b) := …`);
// - a signature literal (`:(Int $a, :$b)`), whose descriptor also holds, at
//   its start, the code a routine has there: default values and the
//   conditions of the parameters. Such a descriptor is *runnable*: calling
//   it binds the arguments, runs the conditions and returns.
//
// Taking a value apart is not part of a call. The call binds the outer
// parameter and checks its type; the code of the callee then hands the value
// and the descriptor to `BindingIntrinsics.bindSignature`, which makes the
// arguments the value stands for, binds them exactly as a call would
// (`Runtime.bindSignature`), and writes what each parameter holds into a row
// of registers of the running frame. What a call leaves to the code of the
// callee is left to the code here too: the generator emits, behind the
// native call, what it emits at the start of a routine.
//
// The arguments a value stands for (`unpack`): a `Capture` gives what it
// keeps; a positional value its elements, a pair with a string for a key
// being a named argument; a hash its entries as named arguments; a `Pair`
// the named arguments `key` and `value`; any other value is asked for its
// method `Capture`, and one without it cannot be taken apart
// (`X::Cannot::Capture`).
//
// The value `Signature` is an object of two fields: the code that carries
// the signature and a number of flags. The type is found by its name; it
// and `HyperWhatever` are defined, with the methods written here, at the
// end of the installation of the core.

/// The fields of a `Signature`.
public enum SignatureLayout {
	/// The code that carries the signature: a closure or a code object.
	@inlinable @inline(__always)
	public static var code: Int { 0 }

	/// An `Int` of flags; see ``Runtime/signatureIsRunnable`` and
	/// ``Runtime/signatureIsOfRoutine``.
	@inlinable @inline(__always)
	public static var flags: Int { 1 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 2 }
}

/// The native functions compiled code calls to bind a value to a signature,
/// to make a signature a value, and to bind a slice.
public struct BindingIntrinsics: Sendable {
	/// Takes a value apart and binds it to a signature in the running
	/// frame. Three arguments, in a window of consecutive registers: the
	/// value, as it is; the descriptor, a code object; an `Int` of flags
	/// (``Runtime/bindingIsSubSignature``). A fourth argument, a string,
	/// names the parameter the signature stands behind, for the failures.
	///
	/// The window has to be at least as long as the descriptor has
	/// parameters, and at least three registers: when the whole signature
	/// is bound, register `i` of the window holds what parameter `i` holds
	/// at the start of a frame (an argument as it was passed, the array of
	/// a collecting parameter, ``Value/absent`` for a parameter left out
	/// that has a default value). The code behind the call finishes each
	/// parameter the way the start of a routine does. A failed binding
	/// throws what a failed call throws, and has written nothing.
	public var bindSignature = NativeID(raw: 0)
	/// Tells whether a value can be taken apart and bound to a signature,
	/// without binding anything. Two arguments: the value and the
	/// descriptor or a `Signature`. Returns a `Bool`. The conditions of
	/// the parameters are asked of a `Signature` alone; what they throw
	/// is thrown on.
	public var signatureTakes = NativeID(raw: 0)
	/// Makes a `Signature`. Two arguments: the code that carries the
	/// signature, a closure or a code object, and an `Int` of flags
	/// (``Runtime/signatureIsRunnable``).
	public var makeSignature = NativeID(raw: 0)
	/// `target[index] := value` for any index. Three arguments, as they
	/// are. An index that is code or the star fails with `X::Bind::Slice`;
	/// one that can be walked binds element by element and returns the
	/// list of what was bound; any other is one element
	/// (``CoreIntrinsics/bindPosition``).
	public var bindPositionSlice = NativeID(raw: 0)
	/// `target{key} := value` for any key; see ``bindPositionSlice``.
	public var bindKeySlice = NativeID(raw: 0)
	/// `target[] := value` and `target{} := value`. Two arguments: what is
	/// subscripted and the value. Always fails, with `X::Bind::ZenSlice`.
	public var bindZenSlice = NativeID(raw: 0)
	/// What a `multi` candidate asks before it takes apart an argument by
	/// a signature written behind a parameter. Two arguments: the value
	/// and the descriptor. Returns whether the value comes apart that way;
	/// a value that stands for no arguments at all (`X::Cannot::Capture`)
	/// fails the call instead.
	public var candidateTakes = NativeID(raw: 0)
	/// Makes what a variable declared with a type of its own stands for
	/// (`my %h is Map = …`). One or two arguments: the type object and
	/// the value the declaration assigns. A `Map` or a `Hash` is filled
	/// the way a hash is assigned to, a `List` or an `Array` gets the
	/// elements; a type with a method `STORE` written in the language is
	/// asked for its `new` without arguments and the object for its
	/// `STORE` with the value; any other type is asked for its `new` with
	/// the value.
	public var containerOfType = NativeID(raw: 0)
	/// The check of what a variable with `@`, `%` or `&` is bound to with
	/// `:=`. Two arguments: the value, as it is, and the raw value of the
	/// ``ParameterInfo/Sigil`` as an `Int`. Returns the value, or fails
	/// with `X::TypeCheck::Binding`: `@` asks for something positional,
	/// `%` for something associative, `&` for something callable. A third
	/// argument, for `@` and `%`, is the type object of the elements the
	/// variable was declared with: then only an array or a hash held to
	/// that type or a narrower one does.
	public var checkSigilBinding = NativeID(raw: 0)
	/// Puts a value into a read-only container: what a variable bound by a
	/// signature that is no parameter of a call holds, so that assigning
	/// to it fails as assigning to a parameter does. One argument;
	/// returns the container, or the argument when it is one already.
	public var readonlyItem = NativeID(raw: 0)

	/// Creates the table with every entry unset.
	public init() {}
}

extension ExceptionName {
	/// `X::Cannot::Capture`.
	public static let cannotCapture = ExceptionName("X::Cannot::Capture")
}

// The arguments a value stands for, ready to be bound. The two lists are
// rooted by the scope that was open when they were made; the memory of the
// names belongs to whoever holds this and is freed by `release`.
struct UnpackedCall {
	var positional: Value
	var named: Value
	var names: UnsafeMutablePointer<UInt32>
	var nameCount: Int

	func release() {
		names.deallocate()
	}
}

enum CoreSignatures {
	// See `BindingIntrinsics.bindSignature`.
	static func bindSignature(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 3 || arguments.count == 4 else {
			throw runtime.fail(.wrongArgumentCount, "bind-signature takes 3 or 4 arguments, but got \(arguments.count)")
		}
		let descriptor = arguments[1]
		guard runtime.heap.isInvocable(descriptor) else {
			throw runtime.fail(.invalidOperand, "bind-signature needs the code that carries a signature")
		}
		let inSubSignature = arguments[2].isInt && arguments[2].intValue & Runtime.bindingIsSubSignature != 0
		// What a failure adds to its words: that the signature stands
		// behind a parameter, and which one when it has a name.
		var suffix = ""
		if inSubSignature {
			suffix = " in sub-signature"
			// A signature behind a parameter of a signature that itself
			// stands behind one says so once for each level; the levels
			// above the first are counted in the bits above the flag.
			var deeper = Int(arguments[2].intValue >> 8)
			while deeper > 0 {
				suffix += " in sub-signature"
				deeper -= 1
			}
			if arguments.count == 4, runtime.heap.isStr(arguments[3]) {
				let owner = runtime.heap.string(of: arguments[3])
				if !owner.isEmpty {
					suffix += " or parameter \(owner)"
				}
			}
		}
		let code = runtime.heap.codeObject(of: descriptor.ref)
		let slots = Int(runtime.heap.codePayload(code).pointee.slotCount)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var given = arguments[0]
		if arguments[2].isInt, arguments[2].intValue & Runtime.bindingIsAssignment != 0 {
			// The right side of an assignment to a list of declarations is
			// a list of values: one that is no list, or lies in a container,
			// is the one value of such a list, as it is for a list of
			// variables.
			let content = runtime.heap.decont(given)
			if given.isContainer || !(runtime.isCapture(content) || runtime.heap.isIterable(content)) {
				given = runtime.heap.keep(runtime.makeList([content]))
			}
		}
		let unpacked = try runtime.unpackCall(of: given)
		defer { unpacked.release() }
		let call = runtime.callArguments(of: unpacked)
		try runtime.checkUnpackedCount(code, call.positionalCount, suffix: suffix)
		guard slots > 0 else {
			do {
				try runtime.bindSignature(code, call, into: nil, dispatcher: .absent, chooser: .absent, previous: .absent)
			} catch {
				runtime.noteSubSignature(suffix, code, call)
				throw error
			}
			return runtime.nilValue
		}
		// One scoped root per parameter, in a row, as a call has them: the
		// registers are written only when the whole signature is bound.
		let first = runtime.heap.protect(.absent)
		var slot = 1
		while slot < slots {
			runtime.heap.protect(.absent)
			slot += 1
		}
		let bound = runtime.heap.scopedRootPointer(first)
		do {
			try runtime.bindSignature(code, call, into: bound, dispatcher: .absent, chooser: .absent, previous: .absent)
		} catch {
			runtime.noteSubSignature(suffix, code, call)
			throw error
		}
		slot = 1
		while slot < slots {
			arguments.base[slot] = bound[slot]
			slot += 1
		}
		// The first register of the window is where the result goes.
		return bound[0]
	}

	// See `BindingIntrinsics.signatureTakes`.
	static func signatureTakes(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "signature-takes", &runtime)
		let carrier = runtime.heap.decont(arguments[1])
		if runtime.isSignature(carrier) {
			return .bool(try runtime.signature(carrier, takes: arguments[0]))
		}
		guard runtime.heap.isInvocable(carrier) else {
			throw runtime.fail(.invalidOperand, "signature-takes needs the code that carries a signature")
		}
		return .bool(try runtime.signatureCode(carrier, runnable: false, asksConditions: false, takes: arguments[0]))
	}

	// See `BindingIntrinsics.candidateTakes`.
	static func candidateTakes(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "candidate-takes", &runtime)
		let carrier = arguments[1]
		guard runtime.heap.isInvocable(carrier) else {
			throw runtime.fail(.invalidOperand, "candidate-takes needs the code that carries a signature")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		// A value that stands for no arguments at all fails the call.
		let unpacked = try runtime.unpackCall(of: arguments[0])
		defer { unpacked.release() }
		return .bool(try runtime.binds(carrier, runtime.callArguments(of: unpacked), asksConditions: false, depth: 0))
	}

	// See `BindingIntrinsics.containerOfType`.
	static func containerOfType(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1 || arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "container-of-type takes 1 or 2 arguments, but got \(arguments.count)")
		}
		let wanted = runtime.heap.decont(arguments[0])
		let type = runtime.heap.typeID(of: wanted)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		if type == .map || type == .hash {
			let made = runtime.heap.keep(runtime.makeHash(type: type))
			if arguments.count == 2 {
				try runtime.hashAssign(made.ref, from: arguments[1])
			}
			return made
		}
		if type == .list || type == .array {
			guard arguments.count == 2 else {
				return type == .array ? runtime.makeArray() : runtime.makeEmptyList(type: .list)
			}
			let made = runtime.heap.keep(type == .array ? runtime.makeArray() : runtime.makeEmptyList(type: .list))
			let given = runtime.heap.decont(arguments[1])
			var elements = Value.absent
			if !arguments[1].isContainer && runtime.isLazySource(given) {
				// Lazy values stay so: none is asked for here.
				return try runtime.makeLazyList(type: type, from: given)
			}
			if runtime.isSeq(given) || runtime.isRange(given) || (runtime.isLazyList(given) && !arguments[1].isContainer) {
				elements = runtime.heap.keep(try runtime.reify(given))
			} else if runtime.heap.isList(given) && !arguments[1].isContainer {
				elements = given
			}
			guard elements.isObject else {
				runtime.listPush(made, given)
				return made
			}
			var index = 0
			while index < runtime.heap.listCount(elements.ref) {
				let slot = runtime.heap.listSlot(elements.ref, Int64(index))
				runtime.listPush(made, slot.isAbsent ? .object(runtime.core.anyObject) : runtime.heap.decont(slot))
				index += 1
			}
			return made
		}
		// Any other type makes its own object. One that says what an
		// assignment to its objects means (`STORE`) is made empty and
		// then assigned the value, as it is; any other is asked for an
		// object of the value.
		return try runtime.makeObject(ofOwnType: wanted, from: arguments.count == 2 ? arguments[1] : .absent)
	}

	// See `BindingIntrinsics.readonlyItem`.
	static func readonlyItem(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "readonly-item", &runtime)
		// The value lies in the register the result goes to.
		return runtime.makeItem(arguments[0], holding: runtime.heap.decont(arguments[0]))
	}

	// See `BindingIntrinsics.checkSigilBinding`.
	static func checkSigilBinding(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 4 {
			// A hash variable declared with a type of its keys: the type
			// of the values, `Mu` for none, and that of the keys.
			try checkKeyTypedBinding(&runtime, arguments)
			let values = runtime.heap.decont(arguments[2])
			if values.isObject, runtime.heap.typeID(of: values) != .mu {
				try checkTypedSigilBinding(&runtime, arguments)
			}
			return arguments[0]
		}
		if arguments.count == 3 {
			try checkTypedSigilBinding(&runtime, arguments)
			return arguments[0]
		}
		try CoreOperators.expect(2, arguments, "check-sigil-binding", &runtime)
		let value = runtime.heap.decont(arguments[0])
		let raw = arguments[1].isInt ? arguments[1].intValue : 0
		let sigil = ParameterInfo.Sigil(rawValue: UInt8(truncatingIfNeeded: raw)) ?? .scalar
		let roleName: String
		var fits: Bool
		switch sigil {
		case .scalar:
			return arguments[0]
		case .array:
			roleName = "Positional"
			fits = runtime.heap.isList(value) || runtime.isRange(value)
		case .hash:
			roleName = "Associative"
			fits = runtime.heap.isHash(value) || runtime.heap.isPair(value)
		case .code:
			roleName = "Callable"
			fits = runtime.heap.isInvocable(value) || runtime.heap.isDispatcher(value)
		}
		let role = runtime.findType(named: roleName)
		let type = runtime.heap.typeID(of: value)
		if !fits, let role, type != .null {
			// A type object of a fitting type, and an object of a class
			// that does the role.
			fits = runtime.typeConforms(type, to: role)
		}
		if fits {
			return arguments[0]
		}
		if runtime.isFailure(value) {
			// The failure is what was given, and is shown by its type
			// alone: asking it for its text would throw it.
			throw runtime.raiseTypeCheck(
				.typeCheckBinding,
				"Type check failed in binding; expected \(roleName) but got Failure",
				expected: role,
				got: value
			)
		}
		guard let role else {
			throw runtime.raise(.typeCheckBinding, "Type check failed in binding; expected \(roleName) but got \(runtime.typeName(of: value))")
		}
		throw runtime.plainBindingTypeFailure(expected: role, value)
	}

	// The check of a binding to a hash variable declared with a type of
	// its keys (`my %h{Int} := …`): what it is bound to has to be a hash
	// that keeps its keys as objects of exactly that type. A hash of
	// strings does not do, whatever it holds, nor one of another type of
	// keys; a hash that takes any key (`:{ }`) does for `Mu`.
	static func checkKeyTypedBinding(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) {
		let value = runtime.heap.decont(arguments[0])
		let wanted = runtime.heap.decont(arguments[3])
		guard wanted.isObject else {
			throw runtime.fail(.invalidOperand, "check-sigil-binding needs the type of the keys")
		}
		let wantedType = runtime.heap.typeID(of: wanted)
		if value.isObject, !runtime.heap.header(of: value.ref).isTypeObject, runtime.heap.isHash(value), runtime.isObjectHash(value.ref) {
			let held = runtime.hashKeyType(value.ref)
			if held.isAbsent ? wantedType == .mu : runtime.heap.typeID(of: held) == wantedType {
				return
			}
		}
		let values = runtime.heap.decont(arguments[2])
		let valueName = values.isObject && runtime.heap.typeID(of: values) != .mu ? runtime.typeName(of: values) : "Any"
		let wantedName = "Associative[\(valueName),\(runtime.types.name(of: wantedType))]"
		let role = runtime.findType(named: "Associative")
		let shown = runtime.describeAsWritten(value, expected: role)
		let message = "Type check failed in binding; " + Runtime.wrapWords("expected \(wantedName) but got \(shown)")
		throw runtime.raiseTypeCheck(.typeCheckBinding, message, expected: role, got: value)
	}

	// The check of a binding to a variable with `@` or `%` that was
	// declared with a type of its elements (`my Int %h := …`): what it is
	// bound to has to be an array or a hash held to that type or a
	// narrower one; one that takes anything does not do, whatever it
	// holds.
	static func checkTypedSigilBinding(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) {
		let value = runtime.heap.decont(arguments[0])
		let raw = arguments[1].isInt ? arguments[1].intValue : 0
		let sigil = ParameterInfo.Sigil(rawValue: UInt8(truncatingIfNeeded: raw)) ?? .scalar
		let wanted = runtime.heap.decont(arguments[2])
		guard sigil == .array || sigil == .hash, wanted.isObject else {
			throw runtime.fail(.invalidOperand, "check-sigil-binding needs an array or a hash sigil and a type")
		}
		let wantedType = runtime.heap.typeID(of: wanted)
		var descriptor = Value.absent
		if value.isObject, !runtime.heap.header(of: value.ref).isTypeObject {
			if sigil == .array, runtime.heap.isList(value) {
				descriptor = runtime.heap.field(value.ref, ListLayout.descriptor)
			} else if sigil == .hash, runtime.heap.isHash(value) {
				descriptor = runtime.heap.field(value.ref, HashLayout.descriptor)
			}
		}
		// The type the container holds its elements to is the wanted one
		// or a narrower one; a subset counts as narrower than its base.
		func narrows(_ held: TypeID) -> Bool {
			runtime.typeConforms(held, to: wantedType) || runtime.typeConforms(runtime.types.subsetBase(of: held), to: wantedType)
		}
		if descriptor.isObject {
			let constraint = runtime.heap.field(descriptor.ref, DescriptorLayout.constraint)
			if constraint.isObject && narrows(runtime.heap.typeID(of: constraint)) {
				return
			}
		}
		if sigil == .hash, value.isObject, runtime.heap.isHash(value) {
			// A hash of a type `Hash[V,K]`, which keeps its keys as
			// objects, is held to the type of its values by its type.
			let type = runtime.heap.typeID(of: value)
			if type != .hash, let values = runtime.containerElementType(of: type), narrows(values) {
				return
			}
		}
		let roleName = sigil == .array ? "Positional" : "Associative"
		let wantedName = "\(roleName)[\(runtime.types.name(of: wantedType))]"
		let message: String
		if let typed = runtime.typedContainerObject(of: value) {
			message = "Type check failed in binding; " + Runtime.wrapWords("expected \(wantedName) but got \(runtime.typeName(of: typed))")
		} else if [TypeID.list, .array, .map, .hash, .range, .pair].contains(runtime.heap.typeID(of: value))
			|| runtime.heap.typeID(of: value) == runtime.findType(named: Runtime.objectHashLiteralTypeName)
		{
			// What takes anything: what it holds does not matter.
			let shown = runtime.describeAsWritten(value, expected: runtime.findType(named: roleName))
			let explanation = sigil == .array
				? "expected \(wantedName) but got \(shown). You have to pass an explicitly typed array, not one that just might happen to contain elements of the correct type."
				: "expected \(wantedName) but got \(shown). You have to pass an explicitly typed hash, not one that just might happen to contain elements of the correct type."
			message = "Type check failed in binding; " + Runtime.wrapWords(explanation)
		} else {
			let shown = runtime.describeAsWritten(value, expected: runtime.findType(named: roleName))
			message = "Type check failed in binding; " + Runtime.wrapWords("expected \(wantedName) but got \(shown)")
		}
		// What was expected is the role with the type of the elements, as
		// the message names it; the bare role when that type cannot be
		// made. `value` lies in a register of the caller.
		var expected = runtime.findType(named: roleName)
		if sigil == .array, let role = expected, let typed = try? runtime.parameterizedPositionalType(role, element: wantedType) {
			expected = typed
		}
		throw runtime.raiseTypeCheck(.typeCheckBinding, message, expected: expected, got: value)
	}

	// See `BindingIntrinsics.makeSignature`.
	static func makeSignature(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "make-signature", &runtime)
		let carrier = runtime.heap.decont(arguments[0])
		guard runtime.heap.isInvocable(carrier), arguments[1].isInt else {
			throw runtime.fail(.invalidOperand, "make-signature needs code and a number")
		}
		return runtime.makeSignature(of: carrier, flags: arguments[1].intValue)
	}

	// `code.signature`: the signature of a block or a routine. A routine
	// with several candidates has that of its `proto`, and a built-in one
	// that of its description. Where there is neither, the routine takes
	// whatever it is called with, and its signature says so.
	static func codeSignature(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.heap.isDispatcher(invocant) {
			let proto = runtime.heap.field(invocant.ref, DispatcherLayout.proto)
			if runtime.heap.isInvocable(proto) {
				return runtime.makeSignature(of: proto, flags: Runtime.signatureIsOfRoutine)
			}
			let name = runtime.heap.field(invocant.ref, DispatcherLayout.name)
			return try openSignature(&runtime, name: runtime.heap.isStr(name) ? runtime.heap.string(of: name) : "")
		}
		guard runtime.heap.isInvocable(invocant) else {
			// A type object.
			return .object(runtime.types.typeObject(of: runtime.signatureType()))
		}
		if let native = builtinRoutine(runtime, invocant) {
			let code = runtime.heap.codeObject(of: invocant.ref)
			let name = runtime.heap.name(ofCode: code)
			let takesAnything = runtime.heap.parameters(of: code).contains { $0.kind == .capture }
			if let described = runtime.makeSignature(ofRoutine: native, name: name) {
				runtime.heap.setField(described.ref, SignatureLayout.flags, .int(Runtime.signatureIsOfRoutine))
				return described
			}
			if takesAnything {
				return try openSignature(&runtime, name: name)
			}
		}
		let type = runtime.heap.closureType(of: runtime.heap.codeObject(of: invocant.ref))
		let isRoutine = runtime.types.isSubtype(type, of: .routine)
		return runtime.makeSignature(of: invocant, flags: isRoutine ? Runtime.signatureIsOfRoutine : 0)
	}

	// The built-in routine a value stands for (`&say`, `&infix:<+>`): the
	// runtime made the value for the routine and keeps it, and the code of
	// the value has the name of the routine. Nil for any other code, a
	// routine of the program with the name of a built-in one included.
	static func builtinRoutine(_ runtime: borrowing Runtime, _ callable: Value) -> NativeID? {
		let name = runtime.heap.name(ofCode: runtime.heap.codeObject(of: callable.ref))
		guard !name.isEmpty, let native = runtime.findRoutine(name), let root = runtime.operatorValues[native.raw],
			runtime.heap.permanentRoot(root) == callable
		else {
			return nil
		}
		return native
	}

	// The signature `(|)`, of a routine that says nothing about what it
	// takes.
	static func openSignature(_ runtime: inout Runtime, name: String) throws(Raise) -> Value {
		var anything = ParameterInfo()
		anything.kind = .capture
		anything.isRaw = true
		anything.shown = "|"
		guard let code = runtime.makeSignatureDescriptor(name: name, parameters: [anything]) else {
			throw runtime.fail(.invalidOperand, "The signature of '\(name)' cannot be made")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let carrier = runtime.heap.keep(.object(code))
		return runtime.makeSignature(of: carrier, flags: 0)
	}

	// `signature.ACCEPTS(topic)`. Another signature is taken when every
	// call it takes is one this signature takes too; any other topic when
	// the arguments it stands for can be bound.
	static func signatureAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "ACCEPTS", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isSignature(invocant) else {
			// The type object takes what is of the type.
			let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[1]))
			return .bool(type != .null && runtime.typeConforms(type, to: runtime.signatureType()))
		}
		let topic = runtime.heap.decont(arguments[1])
		if runtime.isSignature(topic) {
			let own = runtime.heap.codeObject(of: runtime.heap.field(invocant.ref, SignatureLayout.code).ref)
			let other = runtime.heap.codeObject(of: runtime.heap.field(topic.ref, SignatureLayout.code).ref)
			return .bool(runtime.signature(other, fitsInto: own, depth: 0))
		}
		return .bool(try runtime.signature(invocant, takes: arguments[1]))
	}

	// `.raku`, and `.Str`: `:(Int $a, :$b)`.
	static func signatureRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isSignature(invocant) else {
			return runtime.heap.makeStr(runtime.typeName(of: invocant))
		}
		return runtime.heap.makeStr(":" + runtime.signatureText(of: invocant, asGist: false))
	}

	// `.gist`: `(Int $a, :$b)`.
	static func signatureGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isSignature(invocant) else {
			return runtime.heap.makeStr("(" + runtime.typeName(of: invocant) + ")")
		}
		return runtime.heap.makeStr(runtime.signatureText(of: invocant, asGist: true))
	}

	// `.returns`: the type or the value written behind `-->`, `Mu` when
	// none was.
	static func signatureReturns(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isSignature(invocant) else {
			return .object(runtime.types.typeObject(of: .mu))
		}
		let code = runtime.heap.codeObject(of: runtime.heap.field(invocant.ref, SignatureLayout.code).ref)
		let notes = runtime.heap.signatureNotes(ofCode: code)
		if notes.returnConstraint >= 0 {
			return runtime.heap.field(code, Int(notes.returnConstraint))
		}
		if notes.returnsValue && notes.returnShown == "Nil" {
			// A value like a number behind the arrow, which has no
			// constant: there is only one.
			return runtime.nilValue
		}
		return .object(runtime.types.typeObject(of: runtime.heap.returnType(ofCode: code)))
	}

	// The two stars show as they are written; the type object shows as a
	// type does.
	static func hyperWhateverGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.makeStr(runtime.heap.isDefined(arguments[0]) ? "**" : "(HyperWhatever)")
	}

	static func hyperWhateverRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.makeStr(runtime.heap.isDefined(arguments[0]) ? "**" : "HyperWhatever")
	}
}

/// What the text of a parameter and its description say together. The
/// compiler words a parameter as `Int $a is rw where { ... } = 3`
/// (``ParameterInfo/shown``); the functions here find the parts again.
public enum SignatureWords {
	// Any condition, whatever it is.
	static let condition = " where { ... }"
	// The topic of a block without a signature: the value of the block
	// around it when a call leaves it out.
	static let implicitTopic = "$_? is raw = OUTER::<$_>"

	// Where the condition or the default value starts in the text of a
	// parameter that is no literal; the end when it has neither. Nothing
	// in front of them has a space on both sides of these words.
	static func startOfTail(_ shown: String) -> String.Index {
		var index = shown.startIndex
		while index < shown.endIndex {
			if shown[index] == " " {
				let rest = shown[index...]
				if rest.hasPrefix(condition) || rest.hasPrefix(" = ") {
					return index
				}
			}
			index = shown.index(after: index)
		}
		return index
	}

	/// Tells whether a parameter has a condition that is code: one
	/// written after `where`, or a shape. A literal and a subset are none.
	public static func hasCondition(_ parameter: ParameterInfo) -> Bool {
		if parameter.hasShape {
			return true
		}
		guard parameter.isConstrained, !parameter.isLiteral else {
			return false
		}
		return parameter.shown[startOfTail(parameter.shown)...].hasPrefix(condition)
	}

	/// Tells whether a parameter turns its argument into another type: one
	/// of a single value whose type is written with the types it takes
	/// behind it (`Int()`, `Int:D(Str)`). The description then has the
	/// type a call checks as the type, and the one the parameter ends up
	/// with as what it holds when left out. In front of `@`, `%` or `&`
	/// such a type is that of the elements, and nothing is turned into it.
	public static func isCoerced(_ parameter: ParameterInfo) -> Bool {
		parameter.sigil == .scalar && !parameter.isLiteral && writtenType(parameter).hasSuffix(")")
	}

	/// The type with arguments a parameter of a single value is typed with
	/// (`Array[Int] $a`); nil for any other parameter. The description has
	/// the type without the arguments as the type, and the whole one as
	/// what the parameter holds when left out.
	public static func typeWithArguments(_ parameter: ParameterInfo) -> TypeID? {
		guard parameter.sigil == .scalar, !parameter.isLiteral, parameter.absentType != parameter.type else {
			return nil
		}
		// `Array[Int]:D` as well.
		let written = writtenType(parameter)
		guard written.hasSuffix("]") || written.hasSuffix("]:D") || written.hasSuffix("]:U") else {
			return nil
		}
		return parameter.absentType
	}

	/// Tells whether a parameter binds its argument as it is: one declared
	/// `is raw`, one written without a sigil, and a capture. A backslash
	/// without a name is only another way to write `$`.
	public static func isRaw(_ parameter: ParameterInfo) -> Bool {
		if parameter.kind == .capture {
			return true
		}
		guard parameter.isRaw, parameter.name.isEmpty, !parameter.shown.isEmpty else {
			return parameter.isRaw
		}
		return parameter.shown[..<startOfTail(parameter.shown)].hasSuffix(" is raw")
	}

	// Tells whether a parameter takes one value of the type `Any` or `Mu`
	// and asks nothing more of it by its type: whether the text of it
	// names no type, and a signature may have to.
	static func canNameItsType(_ parameter: ParameterInfo) -> Bool {
		(parameter.type == .any || parameter.type == .mu) && (parameter.kind == .positional || parameter.kind == .named)
			&& parameter.sigil == .scalar && parameter.definedness == .any && parameter.native == .none && !isCoerced(parameter)
	}

	// The type as it is written in front of a parameter that is no
	// literal; empty when none is.
	static func writtenType(_ parameter: ParameterInfo) -> String {
		var rest = Substring(parameter.shown)
		if let capture = parameter.typeCaptureNames.first, rest.hasPrefix("::" + capture + " ") {
			rest = rest.dropFirst(capture.count + 3)
		}
		// The variable, or what stands in front of it, starts with a sign
		// no name of a type starts with.
		guard let first = rest.first, !["$", "@", "%", "&", ":", "*", "+", "|", "\\", " "].contains(first) else {
			return ""
		}
		// Brackets hold the arguments of a type and may hold spaces.
		var depth = 0
		var index = rest.startIndex
		while index < rest.endIndex {
			switch rest[index] {
			case "[", "(":
				depth += 1
			case "]", ")":
				depth -= 1
			case " " where depth == 0:
				return String(rest[..<index])
			default:
				break
			}
			index = rest.index(after: index)
		}
		return ""
	}
}

extension Runtime {
	/// The name of the type of signatures as values.
	public static let signatureTypeName = "Signature"

	/// The name of the type of the value `**` stands for.
	public static let hyperWhateverTypeName = "HyperWhatever"

	/// The flag of a `Signature` whose code is nothing but the signature:
	/// calling it binds the arguments, computes the default values, asks
	/// the conditions of the parameters and returns. Whether such a
	/// signature takes a value is found out by calling the code; of any
	/// other signature only the conditions kept as constants are asked.
	public static let signatureIsRunnable: Int64 = 1

	/// The flag of a `Signature` a routine or a method was asked for. A
	/// parameter written without a type takes `Any` there and `Mu` in any
	/// other signature, and the text of a signature leaves out that type.
	public static let signatureIsOfRoutine: Int64 = 2

	/// The flag of ``BindingIntrinsics/bindSignature`` for a signature
	/// written behind a parameter: the failure of a wrong number of
	/// arguments says so.
	public static let bindingIsSubSignature: Int64 = 1

	/// The flag of ``BindingIntrinsics/bindSignature`` for a list of
	/// declarations that is assigned to (`my ($a where 2) = 2`): a value
	/// that is no list is the one value assigned, and is not taken apart.
	public static let bindingIsAssignment: Int64 = 4

	// How deep signatures written behind parameters may be nested where
	// two signatures are compared or one is shown; what lies deeper does
	// not fit, and shows as `...`.
	static let maximumSignatureDepth = 16

	// MARK: The types

	/// The type `Signature`: the one that exists under the name, or a new
	/// one made now, with the methods of the core.
	public mutating func signatureType() -> TypeID {
		if let type = findType(named: Runtime.signatureTypeName) {
			return type
		}
		guard let type = try? defineType(name: Runtime.signatureTypeName, parents: [.any]) else {
			fatalError("RakuKit: the type Signature cannot be defined")
		}
		addMethod("ACCEPTS", to: type, CoreSignatures.signatureAccepts)
		addMethod("raku", to: type, CoreSignatures.signatureRaku)
		addMethod("Str", to: type, CoreSignatures.signatureRaku)
		addMethod("gist", to: type, CoreSignatures.signatureGist)
		addMethod("returns", to: type, CoreSignatures.signatureReturns)
		return type
	}

	/// The type `HyperWhatever`: the one that exists under the name, or a
	/// new one made now.
	public mutating func hyperWhateverType() -> TypeID {
		if let type = findType(named: Runtime.hyperWhateverTypeName) {
			return type
		}
		guard let type = try? defineType(name: Runtime.hyperWhateverTypeName, parents: [.any]) else {
			fatalError("RakuKit: the type HyperWhatever cannot be defined")
		}
		addMethod("gist", to: type, CoreSignatures.hyperWhateverGist)
		addMethod("raku", to: type, CoreSignatures.hyperWhateverRaku)
		addMethod("Str", to: type, CoreSignatures.hyperWhateverRaku)
		return type
	}

	/// What `**` is as a value: the one instance of `HyperWhatever`, the
	/// same object wherever it is written. It is made the first time it is
	/// asked for and kept alive from then on, so the result needs no root.
	public mutating func hyperWhatever() -> Value {
		if core.hyperWhateverInstance != .null {
			return .object(core.hyperWhateverInstance)
		}
		let type = hyperWhateverType()
		let instance = heap.allocate(type: type)
		_ = heap.addPermanentRoot(.object(instance))
		core.hyperWhateverInstance = instance
		return .object(instance)
	}

	// `isHyperWhatever` for the places every subscript comes past: always
	// in line, two reads and two compares, so that asking costs no call. A
	// call of a method of the runtime that is not in line there has been
	// measured to copy state, once per call.
	@inline(__always)
	func isTwoStars(_ value: Value) -> Bool {
		value.isObject && value.ref == core.hyperWhateverInstance && core.hyperWhateverInstance != .null
	}

	/// Tells whether a value is the instance of `HyperWhatever`. A
	/// container is not; read its content first.
	public func isHyperWhatever(_ value: Value) -> Bool {
		value.isObject && core.hyperWhateverInstance != .null && value.ref == core.hyperWhateverInstance
	}

	/// Tells whether a value is a `Signature` that is not a type object.
	public func isSignature(_ value: Value) -> Bool {
		guard value.isObject, !heap.header(of: value.ref).isTypeObject,
			let type = findType(named: Runtime.signatureTypeName)
		else {
			return false
		}
		return types.isSubtype(heap.typeID(of: value), of: type)
			&& Int(heap.header(of: value.ref).fieldCount) >= SignatureLayout.fieldCount
	}

	/// Makes a `Signature`.
	///
	/// - Parameters:
	///   - carrier: The code that carries the signature, a closure or a
	///     code object, in rooted memory.
	///   - flags: ``signatureIsRunnable``, ``signatureIsOfRoutine`` or 0.
	/// - Returns: The signature; not rooted.
	public mutating func makeSignature(of carrier: Value, flags: Int64) -> Value {
		let type = signatureType()
		let object = heap.allocate(type: type, fieldCount: SignatureLayout.fieldCount)
		heap.setField(object, SignatureLayout.code, carrier)
		heap.setField(object, SignatureLayout.flags, .int(flags))
		return .object(object)
	}

	// MARK: The arguments a value stands for

	// Adds the arguments a value stands for to two lists, positional and
	// named, and the symbols of the names to `names`; see the head of the
	// file. `argument` and both lists lie in rooted memory. The elements
	// are added as the value holds them, containers included.
	mutating func unpack(_ argument: Value, _ positional: Value, _ named: Value, _ names: inout [UInt32]) throws(Raise) {
		// What a value stands for can stand for arguments in its turn
		// (a `Capture` among those of a `Capture`): one level of the
		// native stack for each.
		try requireNativeStack()
		let value = heap.decont(argument)
		if isCapture(value) {
			let list = heap.field(value.ref, CaptureObjectLayout.positional)
			var index = 0
			while index < heap.listCount(list.ref) {
				let element = heap.listSlot(list.ref, Int64(index))
				listPush(positional, element.isAbsent ? .object(core.anyObject) : element)
				index += 1
			}
			try unpackEntries(of: heap.field(value.ref, CaptureObjectLayout.named), named, &names)
			return
		}
		if isSeq(value) {
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let elements = heap.keep(try reify(value))
			try unpack(elements, positional, named, &names)
			return
		}
		if heap.isList(value) {
			if isLazyList(value) {
				// Every element: those still to come are computed here.
				_ = try reify(value)
			}
			var index = 0
			// Read again on every turn: adding to a list can collect, and
			// nothing of the value is held across it.
			while index < heap.listCount(value.ref) {
				let slot = heap.listSlot(value.ref, Int64(index))
				index += 1
				if slot.isAbsent {
					listPush(positional, .object(core.anyObject))
					continue
				}
				let element = heap.decont(slot)
				if heap.isPair(element) {
					let key = heap.decont(heap.pairKey(element.ref))
					if heap.isStr(key) {
						// A pair with a string for a key is an argument
						// passed by name.
						names.append(symbols.intern(heap.string(of: key)).id)
						listPush(named, heap.pairValue(element.ref))
						continue
					}
				}
				listPush(positional, slot)
			}
			return
		}
		if heap.isHash(value) && heap.isDefined(value) {
			try unpackEntries(of: value, named, &names)
			return
		}
		if heap.isPair(value) {
			names.append(symbols.intern("key").id)
			listPush(named, heap.pairKey(value.ref))
			names.append(symbols.intern("value").id)
			listPush(named, heap.pairValue(value.ref))
			return
		}
		if isMatch(value) {
			// A match stands for its captures: the numbered ones by
			// position, the named ones by name. Its `Capture` is the match
			// itself, so asking for it would not end.
			unpackCaptures(of: value, positional, named, &names)
			return
		}
		let method = symbols.intern("Capture")
		guard findMethod(method, on: value).isPresent else {
			throw cannotCapture(value)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let made = heap.keep(heap.decont(try callMethod(method, on: value)))
		guard isCapture(made) else {
			throw cannotCapture(value)
		}
		try unpack(made, positional, named, &names)
	}

	// The captures of a match as arguments. Everything lies in rooted
	// memory; the lists of the match are read again on every turn, since
	// adding to a list can collect.
	@inline(never)
	mutating func unpackCaptures(of match: Value, _ positional: Value, _ named: Value, _ names: inout [UInt32]) {
		var index = 0
		while true {
			let list = matchPositionalCaptures(of: match)
			guard list.isObject, index < heap.listCount(list.ref) else {
				break
			}
			let element = heap.listSlot(list.ref, Int64(index))
			listPush(positional, element.isAbsent ? nilValue : element)
			index += 1
		}
		// Names and values, one after the other.
		index = 0
		while true {
			let list = matchNamedCaptures(of: match)
			guard list.isObject, index + 1 < heap.listCount(list.ref) else {
				break
			}
			let key = heap.decont(heap.listSlot(list.ref, Int64(index)))
			names.append(symbols.intern(heap.string(of: key)).id)
			listPush(named, heap.listSlot(list.ref, Int64(index + 1)))
			index += 2
		}
	}

	// The entries of a hash as named arguments. Everything lies in rooted
	// memory.
	mutating func unpackEntries(of hash: Value, _ named: Value, _ names: inout [UInt32]) throws(Raise) {
		guard heap.isHash(hash) else {
			return
		}
		// A hash that keeps its keys as objects stores each under the
		// text of its identity, which is no name: the name is the text
		// the key itself gives.
		let keepsObjects = isObjectHash(hash.ref)
		var entry = 0
		while entry < heap.hashEntryCount(hash.ref) {
			let key = heap.hashEntryKey(hash.ref, entry)
			if !key.isAbsent {
				if keepsObjects {
					names.append(symbols.intern(try nameOfKeyObject(hash, entry)).id)
				} else {
					names.append(symbols.intern(heap.string(of: key)).id)
				}
				listPush(named, heap.hashEntrySlot(hash.ref, entry))
			}
			entry += 1
		}
	}

	// The name an entry of a hash that keeps its keys as objects stands
	// for as a named argument. The hash lies in rooted memory and keeps
	// the key alive; the text of a key that is no string may be made by
	// code of the program.
	@inline(never)
	mutating func nameOfKeyObject(_ hash: Value, _ entry: Int) throws(Raise) -> String {
		let key = hashKeyObject(hash.ref, entry)
		if heap.isStr(key) {
			return heap.string(of: key)
		}
		return try hashKey(key)
	}

	// The arguments a value stands for, ready to be bound. The caller has
	// a scope of roots open, which keeps the two lists alive, and frees
	// the result with `release`. `argument` lies in rooted memory.
	mutating func unpackCall(of argument: Value) throws(Raise) -> UnpackedCall {
		let positional = heap.keep(makeEmptyList(type: .list, capacity: 4))
		let named = heap.keep(makeEmptyList(type: .list, capacity: 4))
		var names: [UInt32] = []
		try unpack(argument, positional, named, &names)
		let memory = UnsafeMutablePointer<UInt32>.allocate(capacity: max(names.count, 1))
		for (index, name) in names.enumerated() {
			memory[index] = name
		}
		return UnpackedCall(positional: positional, named: named, names: memory, nameCount: names.count)
	}

	// The arguments of an unpacked value as a call describes them. Valid
	// as long as the lists are alive and nothing is added to them.
	func callArguments(of unpacked: UnpackedCall) -> CallArguments {
		CallArguments(
			positional: listElements(unpacked.positional.ref),
			positionalCount: heap.listCount(unpacked.positional.ref),
			names: UnsafePointer(unpacked.names),
			named: listElements(unpacked.named.ref),
			namedCount: unpacked.nameCount
		)
	}

	// The failure of a value that stands for no arguments. `value` lies in
	// rooted memory.
	@inline(never)
	mutating func cannotCapture(_ value: Value) -> Raise {
		var shown = typeName(of: value)
		if findMethod(names.gist, on: value).isPresent {
			if let answer = try? callMethod(names.gist, on: value) {
				let text = heap.decont(answer)
				if heap.isStr(text) {
					shown = heap.string(of: text)
				}
			} else {
				// A failed `gist` must not replace the failure being
				// reported.
				clearPendingFailure()
			}
		} else if value.isInt {
			shown = String(value.intValue)
		} else if heap.isStr(value) {
			shown = heap.string(of: value)
		}
		let lines = [
			"Cannot unpack or Capture `\(shown)`.",
			"To create a Capture, add parentheses: \\(...)",
			"If unpacking in a signature, perhaps you needlessly used parentheses? -> ($x) {} vs. -> $x {}",
			"or missed `:` in signature unpacking? -> &c:(Int) {}",
		]
		return raise(.cannotCapture, lines.joined(separator: "\n"))
	}

	// The name of the code a descriptor was written in, as the failure of
	// a binding shows it: the generator gives a descriptor the name, the
	// source and the kind of the code around it.
	func bindingSiteName(_ descriptor: ObjRef) -> String {
		let name = traceParts(ofCode: descriptor).name
		return name.isEmpty ? "<anon>" : name
	}

	// Adds, to the words of a call's failure that is pending, where the
	// signature stands; only the failures about arguments passed by name
	// say so.
	//
	// What is taken apart hands its named parts over as arguments, so a
	// missing one is told as an argument, and several nobody takes are
	// told together, with their number, in the order they came in.
	// `code` carries the signature and `call` is what was bound to it.
	mutating func noteSubSignature(_ suffix: String, _ code: ObjRef, _ call: CallArguments) {
		guard !suffix.isEmpty, let fault = pendingFault, fault.code == .exception else {
			return
		}
		let required = "Required named parameter"
		if fault.message.hasPrefix(required) {
			pendingFault?.message = "Required named argument" + String(fault.message.dropFirst(required.count)) + suffix
			return
		}
		guard fault.message.hasPrefix("Unexpected named argument") else {
			return
		}
		var unexpected: [String] = []
		if let names = call.names {
			let info = heap.codePayload(code)
			var index = 0
			while index < call.namedCount {
				if !isDeclaredName(call, index, info) {
					let name = symbols.name(of: Symbol(id: names[index]))
					if !unexpected.contains(name) {
						unexpected.append(name)
					}
				}
				index += 1
			}
		}
		if unexpected.count > 1 {
			// The two spaces behind the number are part of the text.
			pendingFault?.message = "\(unexpected.count)  unexpected named arguments passed (\(unexpected.joined(separator: ",")))" + suffix
			return
		}
		pendingFault?.message = fault.message + suffix
	}

	// The check of the number of positional arguments an unpacked value
	// gives, made here so that the failure names the code the signature
	// is written in. The binding that follows finds the number right.
	mutating func checkUnpackedCount(_ code: ObjRef, _ passed: Int, suffix: String) throws(Raise) {
		let info = heap.codePayload(code)
		let flags = SignatureFlags(rawValue: info.pointee.signatureFlags)
		let most = Int(info.pointee.positionalCount)
		let fewest = Int(info.pointee.requiredParameterCount)
		let takesRest = flags.contains(.slurpyPositional) || flags.contains(.capture)
		if passed >= fewest && (passed <= most || takesRest) {
			return
		}
		throw unpackedCountFailure(code, passed, fewest: fewest, most: most, takesRest: takesRest, suffix: suffix)
	}

	@inline(never)
	mutating func unpackedCountFailure(_ code: ObjRef, _ passed: Int, fewest: Int, most: Int, takesRest: Bool, suffix: String) -> Raise {
		let site = bindingSiteName(code)
		if takesRest {
			let expected = fewest == 1 ? "1 argument" : "\(fewest) arguments"
			return raise(.adHoc, "Too few positionals passed to '\(site)'; expected at least \(expected) but got only \(passed)\(suffix)")
		}
		let problem = passed < fewest ? "Too few" : "Too many"
		let expected: String
		if fewest == most {
			expected = most == 1 ? "1 argument" : "\(most) arguments"
		} else if fewest + 1 == most {
			expected = "\(fewest) or \(most) arguments"
		} else {
			expected = "\(fewest) to \(most) arguments"
		}
		return raise(.adHoc, "\(problem) positionals passed to '\(site)'; expected \(expected) but got \(passed)\(suffix)")
	}

	// MARK: Whether a signature takes a value

	// Tells whether a `Signature` takes the arguments a value stands for.
	// Both lie in rooted memory. Arguments that cannot be bound, a value
	// that cannot be taken apart included, are the answer "no"; what the
	// program throws while it is asked, in a condition or a coercion, is
	// thrown on.
	mutating func signature(_ signature: Value, takes topic: Value) throws(Raise) -> Bool {
		let carrier = heap.field(signature.ref, SignatureLayout.code)
		let flags = heap.field(signature.ref, SignatureLayout.flags)
		let runnable = flags.isInt && flags.intValue & Runtime.signatureIsRunnable != 0
		return try signatureCode(carrier, runnable: runnable, asksConditions: true, takes: topic)
	}

	// The same for the code that carries a signature, which the caller
	// keeps alive. The arguments are bound without a frame, and the
	// signatures behind the parameters are tried on what the parameters
	// were bound to. A runnable signature is then called: its code asks
	// the conditions. Those of any other are asked here, when
	// `asksConditions` says so and the code keeps them as constants.
	mutating func signatureCode(
		_ carrier: Value, runnable: Bool, asksConditions: Bool, takes topic: Value
	) throws(Raise) -> Bool {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// Whatever is pending now is set aside: a question asked while a
		// failure is on its way must not replace it, unless asking fails.
		let suspended = suspendFailure()
		let position = abandonedPC
		let verdict: Bool
		do {
			verdict = try asks(carrier, runnable: runnable, asksConditions: asksConditions, about: topic)
		} catch {
			guard answersNo else {
				throw error
			}
			clearPendingFailure()
			verdict = false
		}
		abandonedPC = position
		restoreFailure(suspended)
		return verdict
	}

	// Whether what is pending after a signature was asked about a value
	// means that the signature does not take it: a condition that is not
	// met and a value a type refuses, which fail as in any call, and what
	// was to be a `Failure`, which is false. Anything else was thrown by
	// the code of a condition or a coercion.
	//
	// A comparison with a string that is no number is false as well. The
	// machine throws there at once, so it is told by the class of the
	// exception alone, and a condition that throws one of that class
	// itself counts as not met.
	private var answersNo: Bool {
		if failureIsPending {
			return true
		}
		let thrown = pendingFault?.typeName ?? ""
		return thrown.hasPrefix(ExceptionName.typeCheckBinding.name) || thrown.hasPrefix("X::Parameter::")
			|| thrown == ExceptionName.strNumeric.name
	}

	// The question `signatureCode` asks, with nothing pending.
	private mutating func asks(
		_ carrier: Value, runnable: Bool, asksConditions: Bool, about topic: Value
	) throws(Raise) -> Bool {
		let unpacked: UnpackedCall
		do {
			unpacked = try unpackCall(of: topic)
		} catch {
			// Taking the topic apart runs code of the program; running
			// out of room for calls there says nothing about the topic.
			if exhaustionIsPending {
				throw Raise()
			}
			clearPendingFailure()
			return false
		}
		defer { unpacked.release() }
		let fits = try binds(carrier, callArguments(of: unpacked), asksConditions: asksConditions && !runnable, depth: 0)
		if !fits || !runnable {
			return fits
		}
		var positional: [Value] = []
		var index = 0
		while index < heap.listCount(unpacked.positional.ref) {
			positional.append(heap.listSlot(unpacked.positional.ref, Int64(index)))
			index += 1
		}
		var named: [(name: String, value: Value)] = []
		index = 0
		while index < unpacked.nameCount {
			let name = symbols.name(of: Symbol(id: unpacked.names[index]))
			named.append((name: name, value: heap.listSlot(unpacked.named.ref, Int64(index))))
			index += 1
		}
		// The lists keep the arguments alive until the call has rooted
		// them itself.
		_ = try call(carrier, positional, named: named)
		return true
	}

	// Tells whether arguments can be bound to the signature `carrier`, a
	// closure or a code object, carries, and, parameter by parameter, to
	// the signatures written behind them. Both lie in rooted memory. A
	// failed binding is an answer; only a condition asked on the way
	// throws.
	mutating func binds(_ carrier: Value, _ call: CallArguments, asksConditions: Bool, depth: Int) throws(Raise) -> Bool {
		if depth > Runtime.maximumSignatureDepth {
			return false
		}
		let code = heap.codeObject(of: carrier.ref)
		let slots = Int(heap.codePayload(code).pointee.slotCount)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(code))
		guard slots > 0 else {
			do {
				try bindSignature(code, call, into: nil, dispatcher: .absent, chooser: .absent, previous: .absent)
			} catch {
				// Running out of room for calls says nothing about the
				// arguments.
				if exhaustionIsPending {
					throw Raise()
				}
				clearPendingFailure()
				return false
			}
			return true
		}
		let first = heap.protect(.absent)
		var slot = 1
		while slot < slots {
			heap.protect(.absent)
			slot += 1
		}
		let bound = heap.scopedRootPointer(first)
		do {
			try bindSignature(code, call, into: bound, dispatcher: .absent, chooser: .absent, previous: .absent)
		} catch {
			if exhaustionIsPending {
				throw Raise()
			}
			clearPendingFailure()
			return false
		}
		slot = 0
		while slot < slots {
			let parameter = heap.codePayload(code).pointee.owner.parameters[slot]
			var argument = bound[slot]
			slot += 1
			if asksConditions, !argument.isAbsent {
				var asksCondition = parameter.constraint >= 0
				if let coercion = coercionType(ofParameter: parameter) {
					// The condition is asked of what the parameter ends up
					// with, as in a call.
					argument = heap.keep(try coercedOrFailure(argument, through: coercion))
					if argument.isAbsent {
						return false
					}
					if asksCondition {
						// The coercion has asked the conditions of its own
						// target.
						let constant = heap.field(code, Int(parameter.constraint))
						asksCondition = constant != .object(types.typeObject(of: coercionTarget(of: coercion)))
					}
				} else if let whole = SignatureWords.typeWithArguments(parameter), !(try belongs(argument, to: whole)) {
					// The binding knows the type without its arguments.
					return false
				}
				if asksCondition, !(try meetsCondition(argument, parameter, carriedBy: carrier)) {
					return false
				}
			}
			// Behind a parameter with `&` the signature is asked of the
			// code passed, not bound; a parameter left out has nothing to
			// take apart.
			guard parameter.subSignature >= 0, parameter.sigil != .code, !argument.isAbsent else {
				continue
			}
			let inner = heap.field(code, Int(parameter.subSignature))
			guard heap.isInvocable(inner) else {
				clearPendingFailure()
				return false
			}
			let unpacked: UnpackedCall
			do {
				unpacked = try unpackCall(of: argument)
			} catch {
				if exhaustionIsPending {
					throw Raise()
				}
				clearPendingFailure()
				return false
			}
			defer { unpacked.release() }
			if !(try binds(inner, callArguments(of: unpacked), asksConditions: asksConditions, depth: depth + 1)) {
				return false
			}
		}
		return true
	}

	// What a type that coerces makes of a value, as a parameter of a call
	// gets it: a conversion that fails without throwing leaves its
	// `Failure` in the parameter. The value lies in rooted memory; the
	// result does not.
	@inline(never)
	private mutating func coercedOrFailure(_ value: Value, through coercion: TypeID) throws(Raise) -> Value {
		do {
			return try coerced(value, through: coercion)
		} catch {
			guard let failure = takeFailure() else {
				throw error
			}
			return failure
		}
	}

	// Tells whether what a parameter was bound to meets the condition the
	// description of the parameter names as a constant: the literal it is
	// written as, the subset it is typed with, or the code after `where`.
	// The value and the carrier of the signature lie in rooted memory.
	//
	// Code that reads a variable of the running routine, another parameter
	// for one, cannot be asked without a call; it counts as met.
	@inline(never)
	mutating func meetsCondition(_ value: Value, _ parameter: ParameterInfo, carriedBy carrier: Value) throws(Raise) -> Bool {
		let constant = heap.field(heap.codeObject(of: carrier.ref), Int(parameter.constraint))
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		if heap.isCode(constant) {
			let count = Int(heap.codePayload(constant.ref).pointee.captureCount)
			var index = 0
			while index < count {
				if heap.codePayload(constant.ref).pointee.captureSources[index] & CaptureSource.notRegister == 0 {
					return true
				}
				index += 1
			}
			let condition = heap.keep(closure(ofConstant: constant.ref, carriedBy: carrier))
			let verdict = heap.keep(try call(condition, [value]))
			return try truth(of: verdict)
		}
		if constant.isObject, heap.header(of: constant.ref).isTypeObject {
			// In front of `@`, `%` or `&` the type is one of the elements,
			// which the binding has looked at.
			guard parameter.sigil == .scalar else {
				return true
			}
			return try belongs(value, to: heap.typeID(of: constant))
		}
		let content = heap.decont(value)
		if isSameLiteral(constant, content) {
			return true
		}
		let accepts = symbols.intern("ACCEPTS")
		guard findMethod(accepts, on: constant).isPresent else {
			return false
		}
		let verdict = heap.keep(try callMethod(accepts, on: constant, [content]))
		return try truth(of: verdict)
	}

	// MARK: Whether a signature takes what another takes

	// Tells whether every call the signature of `topic` takes is one the
	// signature of `own` takes too. Both are code objects.
	//
	// The positional parameters are paired from the left as long as both
	// sides have one; a parameter of `own` that meets none has to be
	// optional, a parameter of `topic` that meets none has to be taken by
	// what collects the rest in `own`. A named parameter of `topic` is
	// looked for in `own` under each of its names; a named parameter of
	// `own` nobody asked for has to be optional and take anything. The
	// types said to be returned have to be the same.
	func signature(_ topic: ObjRef, fitsInto own: ObjRef, depth: Int) -> Bool {
		if depth > Runtime.maximumSignatureDepth {
			return false
		}
		let ownParameters = heap.parameters(of: own).filter { $0.kind != .arguments }
		let topicParameters = heap.parameters(of: topic).filter { $0.kind != .arguments }
		var todo = topicParameters.count
		// The positional parameters of `own` that met none of `topic` in
		// the first walk, and its named ones, by the symbol of each name.
		var waiting: [ParameterInfo] = []
		var ownNamed: [ParameterInfo] = []
		var byName: [UInt32: Int] = [:]
		var takesPositionalRest = false
		var takesNamedRest = false
		for parameter in ownParameters {
			switch parameter.kind {
			case .capture:
				takesPositionalRest = true
				takesNamedRest = true
			case .slurpyPositional:
				takesPositionalRest = true
			case .slurpyNamed:
				takesNamedRest = true
			case .positional:
				if todo > 0 {
					let other = topicParameters[topicParameters.count - todo]
					if other.kind == .positional {
						if !parameterFits(other, of: topic, into: parameter, of: own, depth: depth) {
							return false
						}
						todo -= 1
						continue
					}
				}
				waiting.append(parameter)
			case .named:
				for name in Runtime.nameKeys(of: parameter) {
					byName[name] = ownNamed.count
				}
				ownNamed.append(parameter)
			case .arguments:
				break
			}
		}

		var nextWaiting = 0
		// Which parameter of `topic` took each named parameter of `own`:
		// two of them cannot share one.
		var takenBy: [Int: Int] = [:]
		for position in (topicParameters.count - todo)..<topicParameters.count {
			let other = topicParameters[position]
			switch other.kind {
			case .capture:
				if !(takesPositionalRest && takesNamedRest) {
					return false
				}
			case .slurpyPositional:
				if !takesPositionalRest {
					return false
				}
			case .slurpyNamed:
				if !takesNamedRest {
					return false
				}
			case .positional:
				if nextWaiting < waiting.count {
					if !parameterFits(other, of: topic, into: waiting[nextWaiting], of: own, depth: depth) {
						return false
					}
					nextWaiting += 1
				} else if !takesPositionalRest {
					return false
				}
			case .named:
				if byName.isEmpty {
					if !takesNamedRest {
						return false
					}
					break
				}
				var found = false
				for name in Runtime.nameKeys(of: other) {
					guard let index = byName[name] else {
						continue
					}
					byName[name] = nil
					if !parameterFits(other, of: topic, into: ownNamed[index], of: own, depth: depth) {
						return false
					}
					if let earlier = takenBy[index], earlier != position {
						return false
					}
					takenBy[index] = position
					found = true
				}
				if !found && !(other.isOptional && Runtime.takesAnything(other)) {
					return false
				}
			case .arguments:
				break
			}
		}

		while nextWaiting < waiting.count {
			if !waiting[nextWaiting].isOptional {
				return false
			}
			nextWaiting += 1
		}
		for index in byName.values {
			if !(ownNamed[index].isOptional && Runtime.takesAnything(ownNamed[index])) {
				return false
			}
		}
		return returnsSame(own, topic)
	}

	// Tells whether two signatures say the same after their arrow.
	func returnsSame(_ left: ObjRef, _ right: ObjRef) -> Bool {
		guard heap.returnType(ofCode: left) == heap.returnType(ofCode: right) else {
			return false
		}
		let leftNotes = heap.signatureNotes(ofCode: left)
		let rightNotes = heap.signatureNotes(ofCode: right)
		return leftNotes.returnsValue == rightNotes.returnsValue && leftNotes.returnShown == rightNotes.returnShown
	}

	// The names of a named parameter as keys: the numbers of their
	// symbols. A parameter without a name of its own (`:$`) has the one
	// key no symbol has.
	static func nameKeys(of parameter: ParameterInfo) -> [UInt32] {
		if parameter.names.isEmpty {
			return [UInt32.max]
		}
		return parameter.names.map { $0.id }
	}

	// Tells whether a parameter asks nothing of its argument: no type, no
	// condition and no signature behind it.
	static func takesAnything(_ parameter: ParameterInfo) -> Bool {
		(parameter.type == .mu || parameter.type == .any) && !parameter.isConstrained && parameter.subSignature < 0
	}

	// Tells whether every argument the parameter `other` takes is one
	// `own` takes: the type of `own` is as wide or wider; `own` asks no
	// more about the argument being defined or being a container; what
	// `other` may leave out, `own` may too; a parameter the choice among
	// candidates looks at does not stand for one it passes over; every
	// name of `other` is one of `own`; and a signature behind `own` takes
	// what the one behind `other` takes. A condition on `own` is known
	// only when a call runs, so such a parameter fits nothing.
	func parameterFits(_ other: ParameterInfo, of topic: ObjRef, into own: ParameterInfo, of code: ObjRef, depth: Int) -> Bool {
		if own.sigil == .scalar {
			if other.sigil == .scalar {
				// A coercion counts by the type it ends up with, on
				// either side.
				let wanted = SignatureWords.isCoerced(own) ? own.absentType : own.type
				let given = SignatureWords.isCoerced(other) ? other.absentType : other.type
				if !(wanted == .mu || wanted == given || typeConforms(given, to: wanted)) {
					return false
				}
			} else if !(own.type == .mu || own.type == .any) {
				// An array, a hash or code is taken by a parameter that
				// takes anything.
				return false
			}
		} else {
			if other.sigil != own.sigil {
				return false
			}
			if !(own.type == .mu || own.type == .any || own.type == other.type || typeConforms(other.type, to: own.type)) {
				return false
			}
		}
		if own.definedness != .any && own.definedness != other.definedness {
			return false
		}
		if own.isRW && !other.isRW {
			return false
		}
		if other.isOptional && !own.isOptional {
			return false
		}
		if own.isMultiInvocant && !other.isMultiInvocant {
			return false
		}
		if own.kind == .slurpyPositional && other.kind == .slurpyPositional && other.slurp == .singleArgument && own.slurp != .singleArgument {
			return false
		}
		if own.names.isEmpty {
			if !other.names.isEmpty {
				return false
			}
		} else if !other.names.isEmpty {
			if other.names.count > own.names.count {
				return false
			}
			for name in other.names where !own.names.contains(name) {
				return false
			}
		}
		if own.subSignature >= 0 {
			guard other.subSignature >= 0 else {
				return false
			}
			let ownInner = heap.field(code, Int(own.subSignature))
			let otherInner = heap.field(topic, Int(other.subSignature))
			guard heap.isInvocable(ownInner), heap.isInvocable(otherInner) else {
				return false
			}
			if !signature(heap.codeObject(of: otherInner.ref), fitsInto: heap.codeObject(of: ownInner.ref), depth: depth + 1) {
				return false
			}
		}
		if own.isConstrained || own.hasShape {
			return conditionTakes(other, of: topic, into: own, of: code)
		}
		return true
	}

	// The last question of `parameterFits`, about a parameter that is
	// marked as asking for more than its type. A condition takes nobody
	// knows what; a parameter written as a literal takes the one value,
	// and so does the other when it is written as the same; a subset
	// takes what is held to the same subset. What is left of the reasons
	// for the mark: a coercion and a captured type ask for nothing more,
	// and a type with arguments has to be the same type.
	@inline(never)
	func conditionTakes(_ other: ParameterInfo, of topic: ObjRef, into own: ParameterInfo, of code: ObjRef) -> Bool {
		if own.isLiteral {
			return other.isLiteral && isSameLiteral(own, of: code, other, of: topic)
		}
		if SignatureWords.hasCondition(own) {
			return false
		}
		if own.constraint >= 0 {
			return !other.isLiteral && other.constraint >= 0
				&& heap.field(code, Int(own.constraint)) == heap.field(topic, Int(other.constraint))
		}
		if SignatureWords.isCoerced(own) || !own.typeCaptureNames.isEmpty || own.subSignature >= 0 {
			return true
		}
		return SignatureWords.writtenType(own) == SignatureWords.writtenType(other)
	}

	// Tells whether two parameters written as literals are written as the
	// same value. Where a description has no constant with the value, its
	// text says which one it is: a value is always worded the same way.
	func isSameLiteral(_ left: ParameterInfo, of leftCode: ObjRef, _ right: ParameterInfo, of rightCode: ObjRef) -> Bool {
		if left.constraint >= 0 && right.constraint >= 0 {
			return isSameLiteral(heap.field(leftCode, Int(left.constraint)), heap.field(rightCode, Int(right.constraint)))
		}
		return left.type == right.type && !left.shown.isEmpty && left.shown == right.shown
	}

	// Tells whether two values of parameters written as literals are the
	// same value of the same type: a small number or a truth value by its
	// bits, a string by its text, a long integer, a fraction and a complex
	// number by their parts, any other object only when it is the same.
	func isSameLiteral(_ left: Value, _ right: Value) -> Bool {
		if left == right {
			return true
		}
		guard left.isObject, right.isObject, heap.typeID(of: left) == heap.typeID(of: right) else {
			return false
		}
		if heap.isStr(left) && heap.isStr(right) {
			return heap.string(of: left) == heap.string(of: right)
		}
		if heap.isBigInt(left) && heap.isBigInt(right) {
			let first = heap.bigIntView(left)
			let second = heap.bigIntView(right)
			guard first.isNegative == second.isNegative, first.count == second.count else {
				return false
			}
			var limb = 0
			while limb < first.count {
				if first.limbs[limb] != second.limbs[limb] {
					return false
				}
				limb += 1
			}
			return true
		}
		if heap.isRational(left) && heap.isRational(right) {
			return isSameLiteral(heap.numerator(of: left), heap.numerator(of: right))
				&& isSameLiteral(heap.denominator(of: left), heap.denominator(of: right))
		}
		if heap.isComplex(left) && heap.isComplex(right) {
			return heap.complexParts(of: left) == heap.complexParts(of: right)
		}
		return false
	}

	// MARK: Whether two signatures are the same

	/// Tells whether two values of type `Signature` are equivalent
	/// (`eqv`): their parameters are, the named ones in any order, and
	/// they return the same.
	///
	/// - Parameters:
	///   - left: A signature, outside of a container.
	///   - right: Another one.
	/// - Returns: Whether they are; false when one of the values is no
	///   signature.
	public func signature(_ left: Value, isEquivalentTo right: Value) -> Bool {
		guard isSignature(left), isSignature(right) else {
			return false
		}
		if left == right {
			return true
		}
		return heap.typeID(of: left) == heap.typeID(of: right)
			&& sameSignature(
				heap.codeObject(of: heap.field(left.ref, SignatureLayout.code).ref),
				heap.codeObject(of: heap.field(right.ref, SignatureLayout.code).ref), depth: 0)
	}

	/// Tells whether two values of type `Parameter` are equivalent
	/// (`eqv`): they ask the same of an argument and do the same with it.
	/// The name of the variable does not count, and neither does what a
	/// default value is; a condition is equivalent to nothing.
	///
	/// - Parameters:
	///   - left: A parameter, outside of a container.
	///   - right: Another one.
	/// - Returns: Whether they are; false when one of the values is no
	///   parameter.
	public func parameter(_ left: Value, isEquivalentTo right: Value) -> Bool {
		guard let first = parameterDescription(of: left), let second = parameterDescription(of: right) else {
			return false
		}
		return left == right
			|| sameParameter(
				first, of: heap.codeObject(of: heap.field(left.ref, ParameterLayout.code).ref),
				second, of: heap.codeObject(of: heap.field(right.ref, ParameterLayout.code).ref), depth: 0)
	}

	/// Tells whether a `Parameter` takes every argument another one takes
	/// (`topic ~~ own`).
	///
	/// - Parameters:
	///   - topic: The parameter whose arguments are asked about, outside
	///     of a container.
	///   - own: The parameter that has to take them.
	/// - Returns: Whether it does; false when one of the values is no
	///   parameter.
	public func parameter(_ topic: Value, fitsInto own: Value) -> Bool {
		guard let other = parameterDescription(of: topic), let description = parameterDescription(of: own) else {
			return false
		}
		return topic == own
			|| parameterFits(
				other, of: heap.codeObject(of: heap.field(topic.ref, ParameterLayout.code).ref),
				into: description, of: heap.codeObject(of: heap.field(own.ref, ParameterLayout.code).ref), depth: 0)
	}

	// See `signature(_:isEquivalentTo:)`. Both are code objects.
	func sameSignature(_ left: ObjRef, _ right: ObjRef, depth: Int) -> Bool {
		guard depth <= Runtime.maximumSignatureDepth, returnsSame(left, right) else {
			return false
		}
		let leftParameters = heap.parameters(of: left).filter { $0.kind != .arguments }
		let rightParameters = heap.parameters(of: right).filter { $0.kind != .arguments }
		guard leftParameters.count == rightParameters.count else {
			return false
		}
		// The named parameters of the right side by the name they are
		// known by, which is the innermost one.
		var byName: [UInt32: ParameterInfo] = [:]
		var others: [ParameterInfo] = []
		for parameter in rightParameters {
			if parameter.kind == .named {
				byName[parameter.names.last?.id ?? UInt32.max] = parameter
			} else {
				others.append(parameter)
			}
		}
		var next = 0
		for parameter in leftParameters {
			let other: ParameterInfo
			if parameter.kind == .named {
				guard let found = byName.removeValue(forKey: parameter.names.last?.id ?? UInt32.max) else {
					return false
				}
				other = found
			} else {
				guard next < others.count else {
					return false
				}
				other = others[next]
				next += 1
			}
			if !sameParameter(parameter, of: left, other, of: right, depth: depth) {
				return false
			}
		}
		return true
	}

	// See `parameter(_:isEquivalentTo:)`. `left` and `right` are the code
	// objects that carry the signatures.
	func sameParameter(_ first: ParameterInfo, of left: ObjRef, _ second: ParameterInfo, of right: ObjRef, depth: Int) -> Bool {
		guard first.kind == second.kind, first.sigil == second.sigil, first.type == second.type, first.native == second.native,
			first.definedness == second.definedness, first.checksElements == second.checksElements,
			first.isOptional == second.isOptional, first.hasDefault == second.hasDefault, first.isRW == second.isRW,
			first.isCopy == second.isCopy, first.isInvocant == second.isInvocant, first.isMultiInvocant == second.isMultiInvocant,
			first.isLiteral == second.isLiteral, first.typeCaptureNames.count == second.typeCaptureNames.count,
			SignatureWords.isRaw(first) == SignatureWords.isRaw(second)
		else {
			return false
		}
		if first.kind == .slurpyPositional && first.slurp != second.slurp {
			return false
		}
		if first.kind == .named && first.names.last != second.names.last {
			return false
		}
		if SignatureWords.isCoerced(first) || SignatureWords.isCoerced(second) || first.isConstrained || second.isConstrained {
			// The number of the type does not say all of a type that
			// coerces or has arguments; its text does.
			if !first.isLiteral && SignatureWords.writtenType(first) != SignatureWords.writtenType(second) {
				return false
			}
		}
		if first.isLiteral {
			return isSameLiteral(first, of: left, second, of: right)
		}
		if SignatureWords.hasCondition(first) || SignatureWords.hasCondition(second) {
			return false
		}
		if first.constraint >= 0 || second.constraint >= 0 {
			// Two subsets.
			guard first.constraint >= 0, second.constraint >= 0,
				heap.field(left, Int(first.constraint)) == heap.field(right, Int(second.constraint))
			else {
				return false
			}
		}
		if first.subSignature >= 0 || second.subSignature >= 0 {
			guard first.subSignature >= 0, second.subSignature >= 0 else {
				return false
			}
			let firstInner = heap.field(left, Int(first.subSignature))
			let secondInner = heap.field(right, Int(second.subSignature))
			guard heap.isInvocable(firstInner), heap.isInvocable(secondInner) else {
				return false
			}
			return sameSignature(heap.codeObject(of: firstInner.ref), heap.codeObject(of: secondInner.ref), depth: depth + 1)
		}
		return true
	}

	// MARK: The text of a signature

	/// The signature of a routine as a failure shows it, with its
	/// parentheses: `(Int $a, :$b --> Str)`.
	///
	/// - Parameter callable: A closure or a code object, outside of a
	///   container.
	/// - Returns: The text; `nil` for any other value, a routine with
	///   several candidates among them.
	public func signatureGist(ofCallable callable: Value) -> String? {
		guard heap.isInvocable(callable) else {
			return nil
		}
		return signatureText(ofCode: heap.codeObject(of: callable.ref), depth: 0, asGist: true)
	}

	// The text of a value of type `Signature`, with the parentheses.
	func signatureText(of signature: Value, asGist: Bool) -> String {
		let flags = heap.field(signature.ref, SignatureLayout.flags)
		let isOfRoutine = flags.isInt && flags.intValue & Runtime.signatureIsOfRoutine != 0
		let carrier = heap.field(signature.ref, SignatureLayout.code)
		return signatureText(
			ofCode: heap.codeObject(of: carrier.ref),
			depth: 0, leavesOut: isOfRoutine ? .any : .mu, asGist: asGist,
			invocant: heap.isClosure(carrier) ? classGiven(roleMethod: carrier.ref) : .null)
	}

	// A signature as it is written between its parentheses, with them:
	// `(Int $a, :$b --> Str)`. The invocant of a method comes first, with
	// a colon of its own in front of the one that ends it, and a method
	// that takes any named argument says so at the end.
	//
	// `leavesOut` is the type a parameter is shown without: the one it
	// takes when none is written, `Any` in a routine and `Mu` elsewhere;
	// nil takes it from what the code is. Behind a parameter it is always
	// `Mu`. `asGist` leaves out the sigil of a scalar without a name behind
	// a type whose name ends in a letter or a digit: `(Int)`. `invocant` is
	// the class a role gave the method to, which stands where the code of
	// the role says `Mu`; null for any other code.
	func signatureText(
		ofCode code: ObjRef, depth: Int, leavesOut: TypeID? = nil, asGist: Bool = false, invocant: TypeID = .null
	) -> String {
		if depth > Runtime.maximumSignatureDepth {
			return "(...)"
		}
		let common = leavesOut ?? (types.isSubtype(heap.closureType(of: code), of: .routine) ? .any : .mu)
		let notes = heap.signatureNotes(ofCode: code)
		var takesAnyNamed = SignatureFlags(rawValue: heap.codePayload(code).pointee.signatureFlags).contains(.ignoresNamed)
		// The number of the first parameter behind `;;`, until that has
		// been written; -1 for none. `;;` stands where the comma would,
		// and in front of the first parameter when all of them follow it.
		// Behind the last one it says nothing and is not shown.
		var firstBehind = Int(notes.multiInvocantCount)
		var separator = ""
		var text = ""
		for (slot, parameter) in heap.parameters(of: code).enumerated() {
			if parameter.kind == .arguments {
				// Not written in the signature.
				continue
			}
			if parameter.kind == .slurpyNamed || parameter.kind == .capture {
				takesAnyNamed = false
			}
			let isTopic = isImplicitTopic(parameter, of: code)
			if isTopic || (firstBehind >= 0 && slot >= firstBehind) {
				firstBehind = -1
				separator = ";; "
			}
			text += separator
			separator = ", "
			if isTopic {
				text += SignatureWords.implicitTopic
				continue
			}
			var one = parameterText(parameter, of: code, leavesOut: common, depth: depth)
			if asGist && one.hasSuffix(" $"), let last = one.dropLast(2).last, last.isLetter || last.isNumber || last == "_" {
				one.removeLast(2)
			}
			if parameter.isInvocant, invocant != .null, parameter.type == .mu, one.hasPrefix("Mu ") {
				one = types.name(of: invocant) + String(one.dropFirst(2))
			}
			text += one
			if parameter.isInvocant {
				text += ": "
				separator = ""
			}
		}
		if takesAnyNamed {
			text += separator + "*%_"
		}
		if !notes.returnShown.isEmpty {
			text += " --> " + notes.returnShown
		} else {
			let returned = heap.returnType(ofCode: code)
			if returned != .mu {
				text += " --> " + types.name(of: returned)
			}
		}
		return "(" + text + ")"
	}

	/// The type a parameter that turns its argument into another type is
	/// written with (`Int(Any)`, `Int:D(Str)`): what it ends up with, what
	/// it asks about that being defined, and what it takes. The
	/// description keeps these three apart, or in the text alone.
	///
	/// - Parameter parameter: The description of the parameter.
	/// - Returns: The type; `nil` for a parameter that takes its argument
	///   as it is, or one written with a name no type has here.
	public mutating func coercionType(ofParameter parameter: ParameterInfo) -> TypeID? {
		guard SignatureWords.isCoerced(parameter) else {
			return nil
		}
		let written = SignatureWords.writtenType(parameter)
		// A type parameter (`T()`) names no type here, and leaves the
		// description with the type of a parameter written without one.
		let isKnown = parameter.absentType != .any && parameter.absentType != .mu
		guard let found = typeWritten(as: Substring(written), target: isKnown ? parameter.absentType : nil), isCoercionType(found) else {
			return nil
		}
		return found
	}

	/// What `Callable[T]`, or a type below it, was made with, as a value:
	/// the type `T`, or `T:D` as it stands for itself in a program.
	///
	/// - Parameter type: Any type.
	/// - Returns: The value; `nil` for a type that is below no
	///   `Callable[T]`.
	public mutating func returnTypeValue(ofCallableType type: TypeID) -> Value? {
		for member in types.mro(of: type) {
			guard let returned = callableArgument(of: member) else {
				continue
			}
			let definedness = containerElementDefinedness[member.raw] ?? .any
			if definedness == .any {
				return .object(types.typeObject(of: returned))
			}
			return definiteTypeValue(of: returned, wantsDefined: definedness == .defined)
		}
		return nil
	}

	// The type a text names: a name, `:D` or `:U` behind it, and in
	// parentheses the type a coercion takes values of, written the same
	// way. `target` is the type the name stands for when no type is found
	// under it. Nil when a name on the way stands for no type.
	private mutating func typeWritten(as text: Substring, target: TypeID? = nil) -> TypeID? {
		var front = text
		var source = TypeID.null
		if front.last == ")", let open = front.firstIndex(of: "(") {
			let inner = front[front.index(after: open)...].dropLast()
			guard let found = typeWritten(as: inner) else {
				return nil
			}
			source = found
			front = front[..<open]
		}
		var definedness = ParameterInfo.Definedness.any
		if front.hasSuffix(":D") {
			definedness = .defined
		} else if front.hasSuffix(":U") {
			definedness = .undefined
		}
		if definedness != .any {
			front = front.dropLast(2)
		}
		guard let named = findType(named: String(front)) ?? target else {
			return nil
		}
		if source == .null && definedness == .any {
			return named
		}
		return coercionType(target: named, definedness: definedness, source: source)
	}

	/// The text of a `Parameter` on its own: as a routine's signature
	/// writes it, `Int $a = 3`.
	///
	/// - Parameter parameter: The value; a container is read first.
	/// - Returns: The text, or `nil` when the value is no `Parameter`.
	public func parameterText(of parameter: Value) -> String? {
		guard let description = parameterDescription(of: parameter) else {
			return nil
		}
		let code = heap.codeObject(of: heap.field(heap.decont(parameter).ref, ParameterLayout.code).ref)
		if isImplicitTopic(description, of: code) {
			return SignatureWords.implicitTopic
		}
		return parameterText(description, of: code, leavesOut: .any, depth: 0)
	}

	// The parameter of a block that says nothing of what it takes: its
	// topic, which a call may leave out.
	func isImplicitTopic(_ parameter: ParameterInfo, of code: ObjRef) -> Bool {
		parameter.name == "$_" && parameter.shown.isEmpty && !heap.bindsSignature(of: code) && heap.requiredParameterCount(of: code) == 0
	}

	// A parameter as a signature that leaves out the type `leavesOut`
	// writes it. The text the compiler has made lacks what only the
	// description says: which of `Any` and `Mu` an untyped scalar takes,
	// the type a subset narrows and that it has a condition, and the
	// signature behind the parameter, which stands in front of the
	// condition and the default value.
	func parameterText(_ parameter: ParameterInfo, of code: ObjRef, leavesOut: TypeID, depth: Int) -> String {
		if parameter.isLiteral && !parameter.shown.isEmpty {
			return parameter.shown
		}
		let whole = parameter.shown.isEmpty ? plainText(of: parameter) : parameter.shown
		let split = SignatureWords.startOfTail(whole)
		var front = String(whole[..<split])
		var tail = String(whole[split...])

		// Behind a captured name comes the type, or its empty place.
		let capture = parameter.typeCaptureNames.first.map { "::" + $0 + " " } ?? ""
		if front.hasPrefix(capture) {
			front.removeFirst(capture.count)
		}
		if parameter.sigil == .scalar, parameter.constraint >= 0 {
			let held = heap.field(code, Int(parameter.constraint))
			if held.isObject, heap.header(of: held.ref).isTypeObject, types.isSubset(heap.typeID(of: held)) {
				front = baseNamed(front, insteadOf: types.name(of: heap.typeID(of: held)), parameter)
				if tail.isEmpty || !tail.hasPrefix(SignatureWords.condition) {
					tail = SignatureWords.condition + tail
				}
			}
		}
		if SignatureWords.canNameItsType(parameter), parameter.type != leavesOut {
			let name = types.name(of: parameter.type)
			front = front.hasPrefix(" ") ? name + front : name + " " + front
		}
		front = capture + front
		if parameter.isInvocant, !parameter.shown.isEmpty {
			// The invocant of a signature written as a value has a colon
			// of its own, right behind the name.
			var marks = ""
			while let mark = [" is rw", " is copy", " is raw"].first(where: { front.hasSuffix($0) }) {
				front.removeLast(mark.count)
				marks = mark + marks
			}
			front += ":" + marks
		}
		if parameter.subSignature >= 0 {
			let inner = heap.field(code, Int(parameter.subSignature))
			if heap.isInvocable(inner) {
				front += parameter.sigil == .code ? ":" : " "
				front += signatureText(ofCode: heap.codeObject(of: inner.ref), depth: depth + 1, leavesOut: .mu)
			}
		}
		return front + tail
	}

	// A parameter whose description has no text: the invocant of a method,
	// and what compiled code declares without a signature. A type `Any` or
	// `Mu` that asks for nothing more is left out.
	private func plainText(of parameter: ParameterInfo) -> String {
		if parameter.kind == .capture {
			// The value a program gets for a built-in routine takes
			// whatever it is called with.
			return "|" + parameter.name
		}
		var text = ""
		if !SignatureWords.canNameItsType(parameter) && (parameter.type != .any && parameter.type != .mu || parameter.definedness != .any) {
			text = types.name(of: parameter.type)
			switch parameter.definedness {
			case .any:
				break
			case .defined:
				text += ":D"
			case .undefined:
				text += ":U"
			}
			text += " "
		}
		if let first = parameter.name.unicodeScalars.first {
			text += (["$", "@", "%", "&"].contains(first) ? "" : "\\") + parameter.name
		} else {
			text += "$"
		}
		return text + (parameter.isInvocant ? ":" : "")
	}

	// The front of a parameter's text with the type a subset narrows in
	// the place of the name of the subset; the text as it is when that
	// name does not stand there.
	private func baseNamed(_ front: String, insteadOf subset: String, _ parameter: ParameterInfo) -> String {
		guard front.hasPrefix(subset) else {
			return front
		}
		let rest = front.dropFirst(subset.count)
		if rest.first == " " {
			let isPlain = parameter.type == .any || parameter.type == .mu
			return isPlain ? String(rest.dropFirst()) : types.name(of: parameter.type) + rest
		}
		// `P:D $x`; anything else is another name that starts the same.
		return rest.hasPrefix(":D ") || rest.hasPrefix(":U ") ? types.name(of: parameter.type) + rest : front
	}

	/// Installs the native functions that bind a value to a signature and
	/// a slice, and the method `signature` of code. Called once, when the
	/// runtime is created, after every other installation: the numbers of
	/// the native functions before stay as they are. The types `Signature`
	/// and `HyperWhatever` are defined here, behind the types installed
	/// before and in front of those of the installations that follow, so
	/// that a program and the library find them by name.
	mutating func installCoreBinding() {
		_ = signatureType()
		_ = hyperWhatever()
		bindingIntrinsics.bindSignature = natives.register(name: "bind-signature", CoreSignatures.bindSignature)
		bindingIntrinsics.signatureTakes = natives.register(name: "signature-takes", CoreSignatures.signatureTakes)
		bindingIntrinsics.makeSignature = natives.register(name: "make-signature", CoreSignatures.makeSignature)
		bindingIntrinsics.bindPositionSlice = natives.register(name: "bind-position-slice", CoreSliceBinding.bindPositionSlice)
		bindingIntrinsics.bindKeySlice = natives.register(name: "bind-key-slice", CoreSliceBinding.bindKeySlice)
		bindingIntrinsics.bindZenSlice = natives.register(name: "bind-zen-slice", CoreSliceBinding.bindZenSlice)
		bindingIntrinsics.candidateTakes = natives.register(name: "candidate-takes", CoreSignatures.candidateTakes)
		bindingIntrinsics.containerOfType = natives.register(name: "container-of-type", CoreSignatures.containerOfType)
		bindingIntrinsics.checkSigilBinding = natives.register(name: "check-sigil-binding", CoreSignatures.checkSigilBinding)
		bindingIntrinsics.readonlyItem = natives.register(name: "readonly-item", CoreSignatures.readonlyItem)
		addMethod("signature", to: .code, CoreSignatures.codeSignature)
	}
}
