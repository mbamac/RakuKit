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

	/// An `Int` of flags; see ``Runtime/signatureIsRunnable``.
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
	/// the parameters are not asked unless the signature is runnable.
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
		let unpacked = try runtime.unpackCall(of: arguments[0])
		defer { unpacked.release() }
		let call = runtime.callArguments(of: unpacked)
		try runtime.checkUnpackedCount(code, call.positionalCount, suffix: suffix)
		guard slots > 0 else {
			do {
				try runtime.bindSignature(code, call, into: nil, dispatcher: .absent, chooser: .absent, previous: .absent)
			} catch {
				runtime.noteSubSignature(suffix)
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
			runtime.noteSubSignature(suffix)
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
			return .bool(runtime.signature(carrier, takes: arguments[0]))
		}
		guard runtime.heap.isInvocable(carrier) else {
			throw runtime.fail(.invalidOperand, "signature-takes needs the code that carries a signature")
		}
		return .bool(runtime.signatureCode(carrier, runnable: false, takes: arguments[0]))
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
		return .bool(runtime.binds(runtime.heap.codeObject(of: carrier.ref), runtime.callArguments(of: unpacked), depth: 0))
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
		let new = runtime.symbols.intern("new")
		guard arguments.count == 2 else {
			return try runtime.callMethod(new, on: wanted)
		}
		let store = runtime.symbols.intern("STORE")
		guard runtime.findMethod(store, on: wanted).kind == .code else {
			return try runtime.callMethod(new, on: wanted, [arguments[1]])
		}
		let made = runtime.heap.keep(try runtime.callMethod(new, on: wanted))
		_ = try runtime.callMethod(store, on: made, [arguments[1]])
		return made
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
		throw runtime.raiseTypeCheck(.typeCheckBinding, message, expected: runtime.findType(named: roleName), got: value)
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

	// `code.signature`: the signature of a block or a routine.
	static func codeSignature(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.heap.isInvocable(invocant) else {
			// A type object, or code that chooses among candidates, which
			// has no one signature.
			return .object(runtime.types.typeObject(of: runtime.signatureType()))
		}
		return runtime.makeSignature(of: invocant, flags: 0)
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
		return .bool(runtime.signature(invocant, takes: arguments[1]))
	}

	// `.raku`, and `.Str`: `:(Int $a, :$b)`.
	static func signatureRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isSignature(invocant) else {
			return runtime.heap.makeStr(runtime.typeName(of: invocant))
		}
		let code = runtime.heap.codeObject(of: runtime.heap.field(invocant.ref, SignatureLayout.code).ref)
		return runtime.heap.makeStr(":" + runtime.signatureText(ofCode: code, depth: 0))
	}

	// `.gist`: `(Int $a, :$b)`.
	static func signatureGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isSignature(invocant) else {
			return runtime.heap.makeStr("(" + runtime.typeName(of: invocant) + ")")
		}
		let code = runtime.heap.codeObject(of: runtime.heap.field(invocant.ref, SignatureLayout.code).ref)
		return runtime.heap.makeStr(runtime.signatureText(ofCode: code, depth: 0))
	}

	// `.returns`: the type written behind `-->`, `Mu` when none was.
	static func signatureReturns(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isSignature(invocant) else {
			return .object(runtime.types.typeObject(of: .mu))
		}
		let code = runtime.heap.codeObject(of: runtime.heap.field(invocant.ref, SignatureLayout.code).ref)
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

extension Runtime {
	/// The name of the type of signatures as values.
	public static let signatureTypeName = "Signature"

	/// The name of the type of the value `**` stands for.
	public static let hyperWhateverTypeName = "HyperWhatever"

	/// The flag of a `Signature` whose code is nothing but the signature:
	/// calling it binds the arguments, computes the default values, asks
	/// the conditions of the parameters and returns. Whether such a
	/// signature takes a value is found out by calling the code; the
	/// conditions of any other signature are not asked.
	public static let signatureIsRunnable: Int64 = 1

	/// The flag of ``BindingIntrinsics/bindSignature`` for a signature
	/// written behind a parameter: the failure of a wrong number of
	/// arguments says so.
	public static let bindingIsSubSignature: Int64 = 1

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
	///   - flags: ``signatureIsRunnable`` or 0.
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
		let value = heap.decont(argument)
		if isCapture(value) {
			let list = heap.field(value.ref, CaptureObjectLayout.positional)
			var index = 0
			while index < heap.listCount(list.ref) {
				let element = heap.listSlot(list.ref, Int64(index))
				listPush(positional, element.isAbsent ? .object(core.anyObject) : element)
				index += 1
			}
			unpackEntries(of: heap.field(value.ref, CaptureObjectLayout.named), named, &names)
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
			unpackEntries(of: value, named, &names)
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
	mutating func unpackEntries(of hash: Value, _ named: Value, _ names: inout [UInt32]) {
		guard heap.isHash(hash) else {
			return
		}
		var entry = 0
		while entry < heap.hashEntryCount(hash.ref) {
			let key = heap.hashEntryKey(hash.ref, entry)
			if !key.isAbsent {
				names.append(symbols.intern(heap.string(of: key)).id)
				listPush(named, heap.hashEntrySlot(hash.ref, entry))
			}
			entry += 1
		}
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
	mutating func noteSubSignature(_ suffix: String) {
		guard !suffix.isEmpty, let fault = pendingFault, fault.code == .exception,
			fault.message.hasPrefix("Unexpected named argument") || fault.message.hasPrefix("Required named parameter")
		else {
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
	// Both lie in rooted memory. Nothing is thrown: whatever fails on the
	// way, a value that cannot be taken apart included, is the answer
	// "no".
	mutating func signature(_ signature: Value, takes topic: Value) -> Bool {
		let carrier = heap.field(signature.ref, SignatureLayout.code)
		let flags = heap.field(signature.ref, SignatureLayout.flags)
		let runnable = flags.isInt && flags.intValue & Runtime.signatureIsRunnable != 0
		return signatureCode(carrier, runnable: runnable, takes: topic)
	}

	// The same for the code that carries a signature, which the caller
	// keeps alive. A runnable signature is called: the call binds, and the
	// code asks the conditions. Any other is bound without a frame, and
	// the signatures behind its parameters are tried on what the
	// parameters were bound to.
	mutating func signatureCode(_ carrier: Value, runnable: Bool, takes topic: Value) -> Bool {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// Whatever is pending now is set aside: a question asked while a
		// failure is on its way must not replace it.
		let suspended = suspendFailure()
		let position = abandonedPC
		defer {
			abandonedPC = position
			restoreFailure(suspended)
		}
		guard let unpacked = try? unpackCall(of: topic) else {
			clearPendingFailure()
			return false
		}
		defer { unpacked.release() }
		if !runnable {
			return binds(heap.codeObject(of: carrier.ref), callArguments(of: unpacked), depth: 0)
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
		guard (try? call(carrier, positional, named: named)) != nil else {
			clearPendingFailure()
			return false
		}
		return true
	}

	// Tells whether arguments can be bound to the signature of `code`,
	// and, parameter by parameter, to the signatures written behind them.
	// The arguments lie in rooted memory. Nothing is thrown.
	mutating func binds(_ code: ObjRef, _ call: CallArguments, depth: Int) -> Bool {
		if depth > Runtime.maximumSignatureDepth {
			return false
		}
		let slots = Int(heap.codePayload(code).pointee.slotCount)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(code))
		guard slots > 0 else {
			do {
				try bindSignature(code, call, into: nil, dispatcher: .absent, chooser: .absent, previous: .absent)
			} catch {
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
			clearPendingFailure()
			return false
		}
		slot = 0
		while slot < slots {
			let parameter = heap.codePayload(code).pointee.owner.parameters[slot]
			let argument = bound[slot]
			slot += 1
			// Behind a parameter with `&` the signature is asked of the
			// code passed, not bound; a parameter left out has nothing to
			// take apart.
			guard parameter.subSignature >= 0, parameter.sigil != .code, !argument.isAbsent else {
				continue
			}
			let inner = heap.field(code, Int(parameter.subSignature))
			guard heap.isInvocable(inner), let unpacked = try? unpackCall(of: argument) else {
				clearPendingFailure()
				return false
			}
			let fits = binds(heap.codeObject(of: inner.ref), callArguments(of: unpacked), depth: depth + 1)
			unpacked.release()
			if !fits {
				return false
			}
		}
		return true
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
		return heap.returnType(ofCode: own) == heap.returnType(ofCode: topic)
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
	// `other` may leave out, `own` may too; every name of `other` is one
	// of `own`; and a signature behind `own` takes what the one behind
	// `other` takes. A condition on `own` is known only when a call runs,
	// so such a parameter fits nothing.
	func parameterFits(_ other: ParameterInfo, of topic: ObjRef, into own: ParameterInfo, of code: ObjRef, depth: Int) -> Bool {
		if own.sigil == .scalar {
			if other.sigil == .scalar {
				if !(own.type == .mu || own.type == other.type || typeConforms(other.type, to: own.type)) {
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
		if own.isConstrained {
			return false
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
		return signatureText(ofCode: heap.codeObject(of: callable.ref), depth: 0)
	}

	// A signature as it is written between its parentheses, with them:
	// `(Int $a, :$b --> Str)`. A parameter that takes `Any` is written
	// without its type; a signature behind a parameter follows it.
	func signatureText(ofCode code: ObjRef, depth: Int) -> String {
		if depth > Runtime.maximumSignatureDepth {
			return "(...)"
		}
		var parts: [String] = []
		for parameter in heap.parameters(of: code) {
			if parameter.kind == .arguments {
				// Not written in the signature.
				continue
			}
			var text: String
			if !parameter.shown.isEmpty {
				text = parameter.shown
			} else if parameter.type == .any || parameter.type == .mu {
				text = parameter.name.isEmpty ? "$" : parameter.name
			} else if parameter.name.isEmpty {
				text = types.name(of: parameter.type) + " $"
			} else {
				text = "\(types.name(of: parameter.type)) \(parameter.name)"
			}
			if parameter.subSignature >= 0 {
				let inner = heap.field(code, Int(parameter.subSignature))
				if heap.isInvocable(inner) {
					let written = signatureText(ofCode: heap.codeObject(of: inner.ref), depth: depth + 1)
					text += parameter.sigil == .code ? ":" + written : " " + written
				}
			}
			parts.append(text)
		}
		var text = parts.joined(separator: ", ")
		let returned = heap.returnType(ofCode: code)
		if returned != .mu {
			text += (text.isEmpty ? "--> " : " --> ") + types.name(of: returned)
		}
		return "(" + text + ")"
	}

	/// Installs the native functions that bind a value to a signature and
	/// a slice, and the method `signature` of code. Called once, when the
	/// runtime is created, after every other installation: the numbers of
	/// the native functions before stay as they are. The types `Signature`
	/// and `HyperWhatever` are defined here, last of the types the runtime
	/// starts with, so that a program and the library find them by name.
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
