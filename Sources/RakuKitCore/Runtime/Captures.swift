// Argument lists as values, and a few routines compiled code calls for
// constructs that have no instruction of their own.
//
// A `Capture` is the arguments of a call kept as one value: an object of
// two fields, a `List` of the positional arguments and a `Map` of the named
// ones, neither changed by anybody afterwards. The values are kept without
// containers, except the positional arguments of a literal, which stay the
// variables they were written as. Three places make one: the literal `\(…)`, through the
// routine `captureRoutineName`, which is called with the arguments exactly
// as a call would pass them; a parameter written `|c`, which the binding of
// a call fills with what the parameters in front of it left over; and the
// library, which has the methods of the type. An argument written with `|`
// that holds a capture gives the call both parts back.
//
// The type is found by its name. The library defines it with its methods;
// a runtime without the library gets a bare type the first time a capture
// is made.
//
// The routines here are registered under names no program can write: the
// generator finds them by those names, and a runtime that lacks one makes
// the construct fail when it is compiled.

/// The fields of a `Capture`.
public enum CaptureObjectLayout {
	/// The positional arguments: a `List` of values.
	@inlinable @inline(__always)
	public static var positional: Int { 0 }

	/// The named arguments: a `Map` of values.
	@inlinable @inline(__always)
	public static var named: Int { 1 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 2 }
}

// The fields of a type narrowed by `:D` or `:U`.
enum DefiniteTypeLayout {
	// The type object of the type that is narrowed.
	static let type = 0
	// 1 when only instances pass, 0 when only type objects do.
	static let wantsDefined = 1
	static let fieldCount = 2
}

enum CoreCaptures {
	// `\(…)`: the arguments of this very call as a `Capture`.
	static func captureLiteral(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: arguments.count))
		var index = 0
		while index < arguments.count {
			// A positional argument keeps the container it was written
			// with: a signature the capture is bound to can ask for the
			// variable itself (`is rw`).
			runtime.listPush(list, arguments[index])
			index += 1
		}
		let named = runtime.heap.keep(runtime.makeHash(type: .map))
		let namedCount = runtime.namedArgumentCount(of: arguments)
		index = 0
		while index < namedCount {
			// A name passed twice keeps the argument passed last; like a
			// positional one it keeps the container it was written with.
			let value = runtime.namedArgumentValue(at: index, of: arguments)
			runtime.hashBind(named.ref, key: runtime.namedArgumentName(at: index, of: arguments), value)
			index += 1
		}
		return runtime.makeCapture(positional: list, named: named)
	}

	// `|value` where it is no argument of a call: a `Slip` of what the
	// value holds. A positional object gives its elements, a hash its
	// pairs, a capture its positional arguments; anything else is the one
	// element.
	static func slipPrefix(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "prefix:<|>", &runtime)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var content = runtime.heap.decont(arguments[0])
		if runtime.heap.isSlip(content) {
			return content
		}
		if runtime.isCapture(content) {
			content = runtime.heap.field(content.ref, CaptureObjectLayout.positional)
		}
		if runtime.isLazySource(content) {
			// A lazy `Slip`: none of the values is asked for here, and
			// the list it is put into takes them when it is asked.
			return try runtime.makeLazyList(type: .slip, from: content)
		}
		if runtime.isSeq(content) || runtime.isRange(content) || runtime.isLazyList(content) {
			// Values still to come that are not lazy are computed now.
			content = runtime.heap.keep(try runtime.reify(content))
		} else if runtime.heap.isHash(content) {
			content = runtime.heap.keep(runtime.hashPairs(content.ref))
		}
		guard runtime.heap.isList(content) else {
			let slip = runtime.heap.keep(runtime.makeEmptyList(type: .slip, capacity: 1))
			runtime.listPush(slip, content)
			return slip
		}
		let count = runtime.heap.listCount(content.ref)
		let slip = runtime.heap.keep(runtime.makeEmptyList(type: .slip, capacity: count))
		var index = 0
		while index < count {
			let element = runtime.heap.elementValue(content.ref, Int64(index))
			runtime.listPush(slip, element.isAbsent ? runtime.holeValue(of: content.ref, otherwise: .object(runtime.core.anyObject)) : element)
			index += 1
		}
		return slip
	}

	// `Type:D` and `Type:U` as values. Two arguments: the type object and
	// whether instances are the ones that pass.
	static func definiteType(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "definite-type", &runtime)
		let type = runtime.heap.decont(arguments[0])
		let wantsDefined = runtime.heap.decont(arguments[1])
		guard type.isObject, wantsDefined.isInt else {
			throw runtime.fail(.invalidOperand, "definite-type needs a type and a number")
		}
		// The argument lies in a register of the caller for the whole call.
		return runtime.makeDefiniteType(type, wantsDefined: wantsDefined.intValue != 0)
	}

	// The narrowed type accepts what the type accepts, when it is defined
	// or not as asked.
	static func definiteAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "ACCEPTS", &runtime)
		let narrowed = arguments[0]
		guard narrowed.isObject, !runtime.heap.header(of: narrowed.ref).isTypeObject else {
			return .bool(false)
		}
		let topic = runtime.heap.decont(arguments[1])
		let wantsDefined = runtime.heap.field(narrowed.ref, DefiniteTypeLayout.wantsDefined).intValue != 0
		// A `Failure` is an instance, though it is made to look undefined
		// to the tests of the machine: `:D` takes it and `:U` does not.
		// Only its header is read here, so it is neither handled nor
		// thrown by the question.
		let isInstance = runtime.heap.isDefined(topic) || runtime.isFailure(topic)
		if isInstance != wantsDefined {
			return .bool(false)
		}
		let type = runtime.heap.field(narrowed.ref, DefiniteTypeLayout.type)
		let verdict = try runtime.callMethod(runtime.symbols.intern("ACCEPTS"), on: type, [topic])
		return .bool(try runtime.truth(of: verdict))
	}

	// The narrowed type as it is written: `Int:D`.
	static func definiteText(_ runtime: inout Runtime, _ narrowed: Value) -> String {
		guard narrowed.isObject, !runtime.heap.header(of: narrowed.ref).isTypeObject else {
			return runtime.typeName(of: narrowed)
		}
		let type = runtime.heap.field(narrowed.ref, DefiniteTypeLayout.type)
		let wantsDefined = runtime.heap.field(narrowed.ref, DefiniteTypeLayout.wantsDefined).intValue != 0
		return runtime.typeName(of: type) + (wantsDefined ? ":D" : ":U")
	}

	static func definiteRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.makeStr(definiteText(&runtime, arguments[0]))
	}

	// The short name of the type, behind the last `::`, in parentheses.
	static func definiteGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let text = definiteText(&runtime, arguments[0])
		// The smiley is behind a single colon; the packages in front of
		// the name end in two.
		let scalars = Array(text.unicodeScalars)
		var start = 0
		var index = 0
		while index + 1 < scalars.count {
			if scalars[index] == ":" && scalars[index + 1] == ":" {
				start = index + 2
				index += 2
			} else {
				index += 1
			}
		}
		var short = ""
		short.unicodeScalars.append(contentsOf: scalars[start...])
		return runtime.heap.makeStr("(" + short + ")")
	}

	// `is default(value)` on a variable. Two arguments: the variable as it
	// is, a container, an array or a hash, and the value; see
	// `Runtime.setDefault(of:to:)`.
	static func variableDefault(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "variable-default", &runtime)
		// Both lie in registers of the caller for the whole call.
		let isDynamic = runtime.isMarkedDynamic(arguments[0])
		try runtime.setDefault(of: arguments[0], to: arguments[1])
		if isDynamic {
			// The descriptor made for the default is a new one, and the
			// variable stays dynamic whatever the order of its traits.
			runtime.markDynamic(arguments[0])
		}
		return arguments[0]
	}

	// What `left ~~ right` gives once the right side has answered. Two
	// arguments: the answer and the right side. A regex answers with the
	// match, which is the value; any other answer counts as its truth.
	static func smartmatchValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "smartmatch-value", &runtime)
		let answer = runtime.heap.decont(arguments[0])
		if answer.isBool {
			return answer
		}
		let right = runtime.heap.decont(arguments[1])
		if right.isObject && runtime.types.isSubtype(runtime.heap.typeID(of: right), of: .regex) {
			return answer
		}
		return .bool(try runtime.truth(of: answer))
	}

	// The check of what a routine gives back against the type written
	// after `-->`. Four arguments: the value; the type, as a type object
	// or as what a type parameter holds; what the type says about being
	// defined (0 nothing, 1 an instance, 2 a type object, 3 for a native
	// type, whose values are the plain ones of the type) and the type as
	// written, or `Nil` for a type known only now. `Nil` and a failure
	// pass whatever the type. What comes back is what the routine gives:
	// the value as it came, or what a coercion made of it.
	static func returnTypeCheck(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(4, arguments, "return-type-check", &runtime)
		let value = runtime.heap.decont(arguments[0])
		if value == runtime.nilValue || runtime.isFailure(value) {
			return arguments[0]
		}
		let definedness = runtime.heap.decont(arguments[2])
		var asked = definedness.isInt ? definedness.intValue : 0
		// The common case first, before anything is asked of the tables
		// of types: an instance whose own type is the one written, with
		// nothing said about being defined. No instance has a subset or
		// a type that narrows or coerces as its own type, so such a type
		// never ends here.
		let plain = runtime.heap.decont(arguments[1])
		if asked == 0, plain.isObject, runtime.heap.header(of: plain.ref).isTypeObject,
			runtime.heap.typeID(of: value) == runtime.heap.typeID(of: plain),
			!value.isObject || !runtime.heap.header(of: value.ref).isTypeObject
		{
			return arguments[0]
		}
		let parts = CoreLateTypes.parts(&runtime, arguments[1])
		var wanted = parts.type
		if asked >= 4, wanted != .null {
			// A coercion into a type known only now (`--> T:D()`): the
			// type that coerces into it from anything, made here; what
			// it asks about being defined is part of it.
			asked -= 4
			var narrowed = parts.definedness
			if asked == 1 {
				narrowed = .defined
			} else if asked == 2 {
				narrowed = .undefined
			}
			wanted = runtime.coercionType(target: wanted, definedness: narrowed, source: .any)
			asked = 0
		}
		let type = runtime.heap.typeID(of: value)
		if asked == 3 {
			// A value of the type the native one keeps, and an instance.
			if type != .null && runtime.heap.isDefined(value) && (type == wanted || runtime.typeConforms(type, to: wanted)) {
				return arguments[0]
			}
			let kind = wanted == .int ? "integer" : wanted == .num ? "number" : "string"
			throw runtime.raise(.adHoc, "This type cannot unbox to a native \(kind): P6opaque, \(runtime.typeName(of: value))")
		}
		var wantsDefined = parts.definedness
		if asked == 1 {
			wantsDefined = .defined
		} else if asked == 2 {
			wantsDefined = .undefined
		}
		var fits = false
		if wanted != .null, wantsDefined != .any, runtime.coercionSource(of: wanted) == .null,
			!runtime.fitsDefinedness(value, wantsDefined)
		{
			// Not defined the way the type asks: no condition of a subset
			// is asked about such a value.
		} else if wanted != .null && (runtime.isCoercionType(wanted) || runtime.types.isSubset(wanted)) {
			// A type that narrows or coerces, or a subset: the functions
			// of those types answer, and run what the type runs. The
			// arguments lie in registers of the caller.
			let made = try runtime.coerced(arguments[0], through: wanted)
			if !made.isAbsent {
				if runtime.isFailure(made) {
					return made
				}
				let target = runtime.coercionTarget(of: wanted)
				if made != value, target != wanted, runtime.types.isSubset(target) {
					// What the coercion made is of the type the subset
					// refines; the conditions of the subset are still to
					// be met.
					let scope = runtime.heap.openScope()
					defer { runtime.heap.closeScope(scope) }
					let kept = runtime.heap.keep(made)
					if try !runtime.meetsConditions(kept, of: target) {
						let method = runtime.types.name(of: runtime.types.subsetBase(of: target))
						throw runtime.impossibleCoercion(
							from: type, to: target, "method \(method) returned an instance of \(runtime.typeName(of: kept))")
					}
				}
				if runtime.fitsDefinedness(made, wantsDefined) {
					return made == value ? arguments[0] : made
				}
			}
		} else {
			fits = wanted == .mu || type == wanted || (type != .null && runtime.typeConforms(type, to: wanted))
			if !fits && wanted != .null && runtime.containerElementType(of: wanted) != nil {
				// `Array[T]`, `Positional[T]`: no object has such a type as
				// its own; an array with elements of the type is one.
				fits = runtime.isTypedContainer(value, of: wanted)
			}
			if fits && wantsDefined != .any {
				fits = runtime.heap.isDefined(value) == (wantsDefined == .defined)
			}
		}
		if fits {
			return arguments[0]
		}
		let text = runtime.heap.decont(arguments[3])
		let written = runtime.heap.isStr(text) ? runtime.heap.string(of: text) : CoreLateTypes.text(&runtime, arguments[1])
		var shown = runtime.describeAsWritten(value)
		var told = "expected \(written) but got \(shown)"
		if wanted != .null, runtime.containerElementType(of: wanted) != nil, runtime.listElementType(value) == nil {
			// An array that only happens to hold the right values. The
			// longer sentence is broken into lines at its spaces.
			shown += ". You have to pass an explicitly typed array, not one that just might happen to contain elements of the correct type."
			told = Runtime.wrapWords("expected \(written) but got \(shown)")
		}
		throw runtime.raiseTypeCheck(
			ExceptionName("X::TypeCheck::Return"),
			"Type check failed for return value; \(told)",
			expected: wanted == .null ? nil : wanted,
			got: arguments[0]
		)
	}

	// The value of a constant, out of what its initializer gave. Four
	// arguments: that value; what the sigil of the constant asks for (0
	// nothing, 1 a positional value, 2 an associative one); the type
	// written in front of `constant`, or `Nil`; and the name of the
	// constant, for the message.
	//
	// A constant with `@` keeps a positional value as it is, takes the
	// values of a `Seq` as a list, and makes a list of anything else. One
	// with `%` keeps an associative value and a pair as they are, and makes
	// a `Map` of anything else, the way a hash is assigned to.
	static func constantValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(4, arguments, "constant-value", &runtime)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var value = runtime.heap.keep(runtime.heap.decont(arguments[0]))
		let shape = runtime.heap.decont(arguments[1])
		if shape == .int(1) {
			if runtime.isSeq(value) {
				value = runtime.heap.keep(try runtime.reify(value))
			} else if runtime.heap.isList(value) || runtime.isRange(value) {
				// Positional already.
			} else if runtime.heap.isHash(value) && runtime.heap.isDefined(value) {
				// What a hash caches: the list of its pairs.
				value = runtime.heap.keep(runtime.hashPairs(value.ref))
			} else if value.isObject, runtime.doesDeclaredRole(runtime.heap.typeID(of: value), .positional) {
				// An object of a class that does `Positional`: positional
				// already, and not asked what it caches.
			} else if runtime.findMethod(runtime.symbols.intern("cache"), on: value).kind == .code {
				// An object whose class says what it caches.
				var made = runtime.heap.keep(try runtime.callMethod(runtime.symbols.intern("cache"), on: value))
				made = runtime.heap.keep(runtime.heap.decont(made))
				if runtime.isSeq(made) {
					made = runtime.heap.keep(try runtime.reify(made))
				}
				guard runtime.heap.isList(made) || runtime.isRange(made) else {
					let name = try runtime.stringify(arguments[3])
					let shown = runtime.describeAsWritten(made)
					throw runtime.raise(
						ExceptionName("X::TypeCheck"),
						"Type check failed in constant declaration of \(name); expected Positional but got \(shown)"
					)
				}
				value = made
			} else {
				value = runtime.heap.keep(runtime.makeList([value]))
			}
		} else if shape == .int(2), !(runtime.heap.isHash(value) || runtime.heap.isPair(value) || runtime.isAssociativeObject(value)) {
			// Neither a hash, nor a pair, nor an associative object of its
			// own kind (a `Bag`), which stay what they are.
			if runtime.findMethod(runtime.symbols.intern("Map"), on: value).kind == .code {
				// An object whose class says what `Map` it is.
				var made = try runtime.callMethod(runtime.symbols.intern("Map"), on: value)
				made = runtime.heap.keep(runtime.heap.decont(made))
				guard (runtime.heap.isHash(made) && runtime.heap.isDefined(made)) || runtime.heap.isPair(made) else {
					let name = try runtime.stringify(arguments[3])
					let shown = runtime.describeAsWritten(made)
					throw runtime.raise(
						ExceptionName("X::TypeCheck"),
						"Type check failed in constant declaration of \(name); expected Associative but got \(shown)"
					)
				}
				value = made
			} else {
				// A `Map` filled by the rule of an assignment to a hash:
				// one value alone is a key without its value, and fails
				// as that.
				let map = runtime.heap.keep(runtime.makeHash(type: .map))
				try runtime.hashAssign(map.ref, from: value)
				value = map
			}
		}
		let wantedObject = runtime.heap.decont(arguments[2])
		if wantedObject != runtime.nilValue {
			let wanted = runtime.heap.typeID(of: wantedObject)
			let type = runtime.heap.typeID(of: value)
			// `Array[T]`, `Positional[T]`: no object has such a type as its
			// own; an array with elements of the type is one.
			let fits = wanted == .mu || type == wanted || (type != .null && runtime.typeConforms(type, to: wanted))
				|| (wanted != .null && runtime.containerElementType(of: wanted) != nil && runtime.isTypedContainer(value, of: wanted))
			if !fits {
				let name = try runtime.stringify(arguments[3])
				let shown = runtime.describeAsWritten(value)
				throw runtime.raise(
					ExceptionName("X::Comp::TypeCheck"),
					"Type check failed in constant declaration of \(name); expected \(runtime.types.name(of: wanted)) but got \(shown)"
				)
			}
		}
		return value
	}

	// Fails with `X::NYI`. One argument: what is not implemented. Compiled
	// code calls it where a construct compiles but cannot run yet.
	static func notYetImplemented(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "not-yet-implemented", &runtime)
		let feature = try runtime.stringify(arguments[0])
		throw runtime.raise(
			.notYetImplemented,
			"\(feature) not yet implemented. Sorry.",
			fields: [FaultField("feature", .string(feature))]
		)
	}
}

// Types that are known only when the code runs: what a type parameter of a
// signature stands for (`::T`), and the class a role is composed into
// (`::?CLASS`). Such a type is a value in a register, a type object or what
// `Type:D` gives, and the places typed with it ask the routines here.
//
// The helpers take the runtime `inout`: a method that only reads it would
// be handed a copy of the whole structure.
enum CoreLateTypes {
	// The bits of the third argument of `typedParameter`.
	static let wantsDefined: Int64 = 1
	static let wantsUndefined: Int64 = 2
	static let coerces: Int64 = 4
	static let asksElements: Int64 = 8

	// What a type kept as a value stands for: the type, and what it asks
	// about a value being defined.
	static func parts(_ runtime: inout Runtime, _ typeValue: Value) -> (type: TypeID, definedness: ParameterInfo.Definedness) {
		let content = runtime.heap.decont(typeValue)
		if content.isObject, runtime.classSupport.definiteType != .null,
			runtime.heap.typeID(of: content) == runtime.classSupport.definiteType,
			!runtime.heap.header(of: content.ref).isTypeObject
		{
			let type = runtime.heap.typeID(of: runtime.heap.field(content.ref, DefiniteTypeLayout.type))
			let wantsDefined = runtime.heap.field(content.ref, DefiniteTypeLayout.wantsDefined).intValue != 0
			return (type, wantsDefined ? .defined : .undefined)
		}
		return (runtime.heap.typeID(of: content), .any)
	}

	// The type as a message names it: `Int`, `Int:D`, `Int(Str)`.
	static func text(_ runtime: inout Runtime, _ typeValue: Value) -> String {
		let found = parts(&runtime, typeValue)
		var name = found.type == .null ? "<absent>" : runtime.types.name(of: found.type)
		switch found.definedness {
		case .any:
			break
		case .defined:
			name += ":D"
		case .undefined:
			name += ":U"
		}
		return name
	}

	// Tells whether a value is the record of the call a `multi` candidate
	// was given, with candidates left to try.
	static func isOpenRecord(_ runtime: inout Runtime, _ record: Value) -> Bool {
		record.isObject && runtime.heap.typeID(of: record) == .storage
			&& Int(runtime.heap.header(of: record.ref).fieldCount) == CallRecordLayout.fieldCount
			&& runtime.heap.isDispatcher(runtime.heap.field(record.ref, CallRecordLayout.dispatcher))
			&& runtime.heap.field(record.ref, CallRecordLayout.remaining).isObject
	}

	// See `Runtime.typedParameterRoutineName`. The arguments lie in the
	// registers of the caller, which roots them.
	static func typedParameter(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(7, arguments, Runtime.typedParameterRoutineName, &runtime)
		let written = parts(&runtime, arguments[1])
		guard written.type != .null else {
			throw runtime.fail(.invalidOperand, "\(Runtime.typedParameterRoutineName) needs a type")
		}
		let mode = runtime.heap.decont(arguments[2])
		let bits = mode.isInt ? mode.intValue : 0
		var definedness = written.definedness
		if bits & wantsDefined != 0 {
			definedness = .defined
		} else if bits & wantsUndefined != 0 {
			definedness = .undefined
		}
		let value = runtime.heap.decont(arguments[0])
		let name = runtime.heap.isStr(arguments[3]) ? runtime.heap.string(of: arguments[3]) : ""
		var wanted = written.type
		var taken = Value.absent
		if bits & asksElements != 0 {
			// An array is asked what its elements are held to; anything
			// else the sigil took is not asked here.
			if runtime.heap.isList(value), runtime.heap.isDefined(value) {
				if let held = runtime.listElementType(value) {
					let element = parts(&runtime, held).type
					if element == wanted || runtime.typeConforms(element, to: wanted) {
						taken = arguments[0]
					}
				}
			} else {
				taken = arguments[0]
			}
		} else if bits & coerces != 0 {
			var source = TypeID.any
			let from = runtime.heap.decont(arguments[4])
			if from != runtime.nilValue {
				let found = parts(&runtime, from)
				source = found.type
				if found.definedness != .any {
					source = runtime.coercionType(target: found.type, definedness: found.definedness, source: .null)
				}
			}
			wanted = runtime.coercionType(target: written.type, definedness: definedness, source: source)
			taken = try runtime.coerced(arguments[0], through: wanted)
		} else if runtime.isCoercionType(wanted), runtime.coercionSource(of: wanted) != .null {
			// What the name stands for is itself a type that coerces
			// (`R[Int(Str)]` with `method m(T $x)`): the parameter holds
			// what that type makes of the argument, as one written with
			// the type would.
			taken = try runtime.coerced(arguments[0], through: wanted)
		} else if try runtime.belongs(value, to: wanted) {
			if !runtime.fitsDefinedness(value, definedness) {
				let routine = runtime.heap.isStr(arguments[6]) ? runtime.heap.string(of: arguments[6]) : ""
				throw concretenessFailure(&runtime, parameter: name, routine: routine, wanted, definedness, value)
			}
			taken = arguments[0]
		}
		if !taken.isAbsent {
			return taken
		}
		if isOpenRecord(&runtime, arguments[5]) {
			// The candidate does not take the call: the code that called
			// dispatches on. Fails when no candidate is left.
			_ = try runtime.nextCandidate(ofRecord: arguments[5].ref)
			return .absent
		}
		var expected = runtime.types.name(of: wanted)
		if bits & coerces == 0, definedness != .any {
			expected += definedness == .defined ? ":D" : ":U"
		}
		if bits & asksElements != 0 {
			expected = (runtime.heap.isHash(value) ? "Associative[" : "Positional[") + expected + "]"
		}
		throw runtime.bindingTypeFailure(name, expected: expected, type: wanted, value)
	}

	// The failure of an argument of the right type that is a type object
	// where the parameter asks for an instance, or the other way round.
	// One whole sentence for each case, broken into lines afterwards.
	static func concretenessFailure(
		_ runtime: inout Runtime, parameter: String, routine: String, _ type: TypeID, _ definedness: ParameterInfo.Definedness, _ value: Value
	) -> Raise {
		let wanted = runtime.types.name(of: type)
		let got = runtime.typeName(of: value)
		let sentence: String
		if definedness == .defined {
			sentence = "Parameter '\(parameter)' of routine '\(routine)' must be an object instance of type '\(wanted)', not a type object of type '\(got)'. Did you forget a '.new'?"
		} else {
			sentence = "Parameter '\(parameter)' of routine '\(routine)' must be a type object of type '\(wanted)', not an object instance of type '\(got)'. Did you forget a 'multi'?"
		}
		let exception = runtime.defineExceptionType(.invalidConcreteness)
		if runtime.types.classInfo(exception) != nil {
			// A class declared in the language says both by the names of
			// the types, as strings.
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let expected = runtime.heap.keep(runtime.heap.makeStr(wanted))
			let passed = runtime.heap.keep(runtime.heap.makeStr(got))
			let routineName = runtime.heap.keep(runtime.heap.makeStr(routine))
			let parameterName = runtime.heap.keep(runtime.heap.makeStr(parameter))
			let made = runtime.heap.keep(
				runtime.makeException(
					.invalidConcreteness, message: Runtime.wrapWords(sentence),
					fields: [
						(name: "expected", value: expected),
						(name: "got", value: passed),
						(name: "routine", value: routineName),
						(name: "param", value: parameterName),
						(name: "should-be-concrete", value: .bool(definedness == .defined)),
						(name: "param-is-invocant", value: .bool(false)),
					]))
			return runtime.raise(exception: made)
		}
		return runtime.raiseTypeCheck(.invalidConcreteness, Runtime.wrapWords(sentence), expected: type, got: value)
	}

	// See `Runtime.typedVariableRoutineName`. The arguments lie in the
	// registers of the caller, which roots them.
	static func typedVariable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, Runtime.typedVariableRoutineName, &runtime)
		let written = parts(&runtime, arguments[1])
		guard written.type != .null else {
			throw runtime.fail(.invalidOperand, "\(Runtime.typedVariableRoutineName) needs a type")
		}
		let mode = runtime.heap.decont(arguments[2])
		let bits = mode.isInt ? mode.intValue : 0
		var definedness = written.definedness
		if bits & wantsDefined != 0 {
			definedness = .defined
		} else if bits & wantsUndefined != 0 {
			definedness = .undefined
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let target = arguments[0]
		// What the variable starts with, and goes back to: the type
		// object of the type a value has in the end.
		let initial = Value.object(runtime.types.typeObject(of: runtime.coercionTarget(of: runtime.types.subsetBase(of: written.type))))
		if target.isContainer {
			let old = runtime.heap.field(target.ref, ScalarLayout.descriptor).ref
			let name = runtime.heap.string(of: runtime.heap.field(old, DescriptorLayout.name))
			let descriptor = runtime.makeDescriptor(constraint: written.type, defaultValue: initial, name: name, definedness: definedness)
			runtime.heap.setField(target.ref, ScalarLayout.descriptor, .object(descriptor))
			runtime.heap.setField(target.ref, ScalarLayout.value, initial)
			return target
		}
		if runtime.heap.isArray(target) && runtime.heap.isDefined(target) {
			let old = runtime.elementDescriptor(target.ref)
			let name = runtime.heap.string(of: runtime.heap.field(old, DescriptorLayout.name))
			let descriptor = runtime.makeDescriptor(constraint: written.type, defaultValue: initial, name: name, definedness: definedness)
			runtime.heap.setField(target.ref, ListLayout.descriptor, .object(descriptor))
			return target
		}
		if runtime.heap.isHash(target) && runtime.heap.isDefined(target) {
			let old = runtime.hashElementDescriptor(target.ref)
			let name = runtime.heap.string(of: runtime.heap.field(old, DescriptorLayout.name))
			let descriptor = runtime.makeDescriptor(constraint: written.type, defaultValue: initial, name: name, definedness: definedness)
			runtime.heap.setField(target.ref, HashLayout.descriptor, .object(descriptor))
			return target
		}
		throw runtime.raise(.adHoc, "Cannot give a type to \(runtime.describeForMessage(target))")
	}
}

extension Runtime {
	/// The name of the routine that checks an argument against a type
	/// known only when the code runs. Seven arguments: the argument as it
	/// came; the type, as a type parameter holds it; a number (1 for
	/// `:D`, 2 for `:U`, 4 added for a coercion, 8 for a type written in
	/// front of `@` or `%`, which is asked of the elements); the name of
	/// the parameter; the type a coercion takes values of, or `Nil`; the
	/// record of the call of a `multi` candidate, or `Nil`; the name of
	/// the routine. It returns what the parameter holds, or nothing when
	/// the call was handed on to another candidate.
	public static let typedParameterRoutineName = "typed parameter"

	/// The name of the routine that gives a variable a type known only
	/// when the code runs (`my T $x`). Three arguments: the variable as it
	/// is (the container of a scalar, an array or a hash); the type; 1 for
	/// `:D`, 2 for `:U`, 0 otherwise. A scalar starts over with the type
	/// object of the type.
	public static let typedVariableRoutineName = "typed variable"

	/// The name of the type of argument lists kept as values.
	public static let captureTypeName = "Capture"

	/// The name of the routine that makes a `Capture` of the arguments it
	/// is called with, positional and named. No program can write it.
	public static let captureRoutineName = "capture literal"

	/// The name of the routine that makes the value of `Type:D` and
	/// `Type:U`. Two arguments: the type object, and 1 for `:D`, 0 for `:U`.
	public static let definiteTypeRoutineName = "definite type"

	/// The name of the routine behind `is default(…)` on a scalar
	/// variable. Two arguments: the container and the default value.
	public static let variableDefaultRoutineName = "variable default"

	/// The name of the routine that turns the answer of `ACCEPTS` into
	/// the value of a smartmatch. Two arguments: the answer and the right
	/// side of the match.
	public static let smartmatchValueRoutineName = "smartmatch value"

	/// The name of the routine that checks what a routine gives back
	/// against its return type. Four arguments: the value, the type
	/// object, 0, 1 (`:D`) or 2 (`:U`), and the type as written.
	public static let returnTypeCheckRoutineName = "return type check"

	/// The name of the routine that fails with `X::NYI`. One argument:
	/// the name of what is not implemented.
	public static let notYetImplementedRoutineName = "not yet implemented"

	/// The name of the routine that makes the value of a constant out of
	/// what its initializer gave. Four arguments: the value; 0, 1 for a
	/// constant with `@`, 2 for one with `%`; the type object of the type
	/// written in front of `constant`, or `Nil`; the name of the constant.
	public static let constantValueRoutineName = "constant value"

	/// The name of the routine of the library that makes `$( … )` of what
	/// the parentheses give: a container as it is, so that the result can
	/// be assigned to; anything else as one item. One argument. Without
	/// the library the compiler makes an item of the content.
	public static let itemContextualizerRoutineName = "item contextualizer"

	/// The name of the type of the code an expression with a Whatever
	/// star stands for.
	public static let whateverCodeTypeName = "WhateverCode"

	// The name of the type of the values `Type:D` and `Type:U` stand for.
	static let definiteTypeName = "RakuKit::DefiniteType"

	/// The type `Capture`: the one the library defined, or a bare one made
	/// now.
	public mutating func captureType() -> TypeID {
		if let type = findType(named: Runtime.captureTypeName) {
			return type
		}
		guard let type = try? defineType(name: Runtime.captureTypeName, parents: [.any]) else {
			fatalError("RakuKit: the type Capture cannot be defined")
		}
		return type
	}

	// The type of narrowed types, made the first time one is needed.
	mutating func definiteTypeType() -> TypeID {
		if let type = findType(named: Runtime.definiteTypeName) {
			return type
		}
		guard let type = try? defineType(name: Runtime.definiteTypeName, parents: [.any]) else {
			fatalError("RakuKit: the type of narrowed types cannot be defined")
		}
		addMethod("ACCEPTS", to: type, CoreCaptures.definiteAccepts)
		addMethod("raku", to: type, CoreCaptures.definiteRaku)
		addMethod("gist", to: type, CoreCaptures.definiteGist)
		addMethod("Str", to: type, CoreCaptures.definiteRaku)
		classSupport.definiteType = type
		return type
	}

	// A type narrowed to instances or to type objects, as a value.
	// `type` has to be reachable from a root: the allocation can collect.
	//
	// There is one such value for each type and each of the two ways of
	// narrowing it, so that `Int:D` written twice is the same object. It
	// is kept in a variable of the runtime under a name no program can
	// write, which is what keeps it alive and takes it into a saved
	// state.
	mutating func makeDefiniteType(_ type: Value, wantsDefined: Bool) -> Value {
		let made = definiteTypeType()
		var cell = Value.absent
		if type.isObject, heap.header(of: type.ref).isTypeObject {
			let key = "$\(Runtime.definiteTypeName) \(heap.typeID(of: type).raw)\(wantsDefined ? ":D" : ":U")"
			cell = globalVariable(key)
			let kept = heap.decont(cell)
			if kept.isObject, heap.typeID(of: kept) == made, !heap.header(of: kept.ref).isTypeObject {
				return kept
			}
		}
		// The variable is held by the runtime, the type by the caller.
		let object = heap.allocate(type: made, fieldCount: DefiniteTypeLayout.fieldCount)
		heap.setField(object, DefiniteTypeLayout.type, type)
		heap.setField(object, DefiniteTypeLayout.wantsDefined, .int(wantsDefined ? 1 : 0))
		if cell.isContainer {
			heap.setField(cell.ref, ScalarLayout.value, .object(object))
		}
		return .object(object)
	}

	/// The value `Type:D` or `Type:U` stands for where it is written as
	/// a value: the one object there is for the type and the way it is
	/// narrowed.
	///
	/// - Parameters:
	///   - type: The type that is narrowed.
	///   - wantsDefined: `true` for `:D`, `false` for `:U`.
	/// - Returns: The value; it is kept alive by the runtime.
	public mutating func definiteTypeValue(of type: TypeID, wantsDefined: Bool) -> Value {
		makeDefiniteType(.object(types.typeObject(of: type)), wantsDefined: wantsDefined)
	}

	/// Tells whether a value is a `Capture` that is not a type object.
	public func isCapture(_ value: Value) -> Bool {
		guard value.isObject, !heap.header(of: value.ref).isTypeObject, !heap.isList(value),
			let type = findType(named: Runtime.captureTypeName)
		else {
			return false
		}
		return types.isSubtype(heap.typeID(of: value), of: type)
	}

	/// Makes a `Capture` of a `List` of positional arguments and a `Map`
	/// of named ones. Both lie in rooted memory and are not changed
	/// afterwards; an element that is a container is the variable the
	/// argument was passed in.
	///
	/// - Returns: The capture; not rooted.
	public mutating func makeCapture(positional: Value, named: Value) -> Value {
		let type = captureType()
		let object = heap.allocate(type: type, fieldCount: CaptureObjectLayout.fieldCount)
		heap.setField(object, CaptureObjectLayout.positional, positional)
		heap.setField(object, CaptureObjectLayout.named, named)
		return .object(object)
	}

	// What a parameter written `|c` holds: the positional arguments from
	// `start` on and the named arguments no parameter asked for.
	//
	// `slot` is the number of the parameter itself: only the named
	// parameters in front of it have taken their arguments away, so one
	// written behind it leaves its argument in the capture as well.
	mutating func makeCapture(
		of arguments: CallArguments, from start: Int, declaredBy info: UnsafeMutablePointer<CodePayload>, before slot: Int = Int.max
	) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let list = heap.keep(makeEmptyList(type: .list, capacity: max(arguments.positionalCount - start, 0)))
		var index = start
		while index < arguments.positionalCount {
			// An argument keeps the container it was passed in: assigning
			// to an element of the capture assigns to the caller's
			// variable, and a signature the capture is passed on to can
			// ask for the variable itself (`is rw`).
			listPush(list, arguments.positional[index])
			index += 1
		}
		let hash = heap.keep(makeHash(type: .map))
		if let names = arguments.names, let named = arguments.named {
			index = 0
			while index < arguments.namedCount {
				if !isDeclaredName(arguments, index, info, before: slot) {
					// A name passed twice keeps the argument passed last.
					hashBind(hash.ref, key: symbols.name(of: Symbol(id: names[index])), named[index])
				}
				index += 1
			}
		}
		return makeCapture(positional: list, named: hash)
	}

	// MARK: Ranges of strings

	/// How many strings a range of strings may give as a list
	/// (`Ranges.swift`).
	public static let maximumStringRangeCount = 1 << 20

	/// Installs the routines of this file. Called once, when the runtime
	/// is created.
	mutating func installCoreCaptures() {
		registerRoutine(Runtime.captureRoutineName, CoreCaptures.captureLiteral)
		registerRoutine(Runtime.definiteTypeRoutineName, CoreCaptures.definiteType)
		registerRoutine(Runtime.variableDefaultRoutineName, CoreCaptures.variableDefault)
		registerRoutine(Runtime.smartmatchValueRoutineName, CoreCaptures.smartmatchValue)
		registerRoutine(Runtime.returnTypeCheckRoutineName, CoreCaptures.returnTypeCheck)
		registerRoutine(Runtime.notYetImplementedRoutineName, CoreCaptures.notYetImplemented)
		registerRoutine(Runtime.constantValueRoutineName, CoreCaptures.constantValue)
		registerRoutine("prefix:<|>", CoreCaptures.slipPrefix)
		if findType(named: Runtime.whateverCodeTypeName) == nil {
			// Code like any block, of a type of its own.
			guard (try? defineType(name: Runtime.whateverCodeTypeName, parents: [.block])) != nil else {
				fatalError("RakuKit: the type WhateverCode cannot be defined")
			}
		}
	}
}
