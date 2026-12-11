// Argument lists as values, and a few routines compiled code calls for
// constructs that have no instruction of their own.
//
// A `Capture` is the arguments of a call kept as one value: an object of
// two fields, a `List` of the positional arguments and a `Map` of the named
// ones, both of values without containers, and neither changed by anybody
// afterwards. Three places make one: the literal `\(…)`, through the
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
			runtime.listPush(list, runtime.heap.decont(arguments[index]))
			index += 1
		}
		let named = runtime.heap.keep(runtime.makeHash(type: .map))
		let namedCount = runtime.namedArgumentCount(of: arguments)
		index = 0
		while index < namedCount {
			// A name passed twice keeps the value passed last.
			let value = runtime.heap.decont(runtime.namedArgumentValue(at: index, of: arguments))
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
		if runtime.isSeq(content) || runtime.isRange(content) {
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
			let element = runtime.heap.listSlot(content.ref, Int64(index))
			runtime.listPush(slip, element.isAbsent ? .object(runtime.core.anyObject) : element)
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
		let made = runtime.definiteTypeType()
		let object = runtime.heap.allocate(type: made, fieldCount: DefiniteTypeLayout.fieldCount)
		runtime.heap.setField(object, DefiniteTypeLayout.type, runtime.heap.decont(arguments[0]))
		runtime.heap.setField(object, DefiniteTypeLayout.wantsDefined, wantsDefined)
		return .object(object)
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
		if runtime.heap.isDefined(topic) != wantsDefined {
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

	static func definiteGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.makeStr("(" + definiteText(&runtime, arguments[0]) + ")")
	}

	// `is default(value)` on a variable. Two arguments: the variable as it
	// is, a container, an array or a hash, and the value; see
	// `Runtime.setDefault(of:to:)`.
	static func variableDefault(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "variable-default", &runtime)
		// Both lie in registers of the caller for the whole call.
		try runtime.setDefault(of: arguments[0], to: arguments[1])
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
	// after `-->`. Four arguments: the value, the type object, what the
	// type says about being defined (0 nothing, 1 an instance, 2 a type
	// object) and the type as written. `Nil` and a failure pass whatever
	// the type; the value is given back as it came.
	static func returnTypeCheck(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(4, arguments, "return-type-check", &runtime)
		let value = runtime.heap.decont(arguments[0])
		if value == runtime.nilValue || runtime.isFailure(value) {
			return arguments[0]
		}
		let wanted = runtime.heap.typeID(of: runtime.heap.decont(arguments[1]))
		let definedness = runtime.heap.decont(arguments[2])
		let type = runtime.heap.typeID(of: value)
		var fits = wanted == .mu || type == wanted || (type != .null && runtime.typeConforms(type, to: wanted))
		if fits && definedness.isInt && definedness.intValue != 0 {
			fits = runtime.heap.isDefined(value) == (definedness.intValue == 1)
		}
		if fits {
			return arguments[0]
		}
		let written = try runtime.stringify(arguments[3])
		let shown = runtime.describeAsWritten(value)
		throw runtime.raiseTypeCheck(
			ExceptionName("X::TypeCheck::Return"),
			"Type check failed for return value; expected \(written) but got \(shown)",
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
		} else if shape == .int(2), !(runtime.heap.isHash(value) || runtime.heap.isPair(value)) {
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
			let fits = wanted == .mu || type == wanted || (type != .null && runtime.typeConforms(type, to: wanted))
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

extension Runtime {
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
		return type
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
	/// of named ones. Both lie in rooted memory, hold values without
	/// containers, and are not changed afterwards.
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
	mutating func makeCapture(of arguments: CallArguments, from start: Int, declaredBy info: UnsafeMutablePointer<CodePayload>) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let list = heap.keep(makeEmptyList(type: .list, capacity: max(arguments.positionalCount - start, 0)))
		var index = start
		while index < arguments.positionalCount {
			listPush(list, heap.decont(arguments.positional[index]))
			index += 1
		}
		let hash = heap.keep(makeHash(type: .map))
		if let names = arguments.names, let named = arguments.named {
			index = 0
			while index < arguments.namedCount {
				if !isDeclaredName(arguments, index, info) {
					hashBind(hash.ref, key: symbols.name(of: Symbol(id: names[index])), heap.decont(named[index]))
				}
				index += 1
			}
		}
		return makeCapture(positional: list, named: hash)
	}

	// MARK: Ranges of strings

	/// How many strings a range of strings may give.
	public static let maximumStringRangeCount = 1 << 20

	// The strings from one string to another, as the range operators give
	// them: a `List`, made at once. Two strings of one length give every
	// string whose character at each place lies between the characters
	// of the two at that place, the last place running fastest. Otherwise
	// the first string is stepped with `succ` until it equals the second
	// or grows longer than it.
	mutating func stringRange(from first: String, to last: String, flags: RangeFlags) throws(Raise) -> Value {
		var strings: [String] = []
		let low = Array(first.unicodeScalars)
		let high = Array(last.unicodeScalars)
		if low.count == high.count && !low.isEmpty {
			var isEmpty = false
			for place in 0..<low.count where low[place].value > high[place].value {
				isEmpty = true
			}
			if !isEmpty {
				var current = low
				while true {
					var text = String.UnicodeScalarView()
					text.append(contentsOf: current)
					strings.append(String(text))
					if strings.count > Runtime.maximumStringRangeCount {
						throw raise(.adHoc, "A range of strings with more than \(Runtime.maximumStringRangeCount) elements")
					}
					// The next string: the last place that can still grow
					// grows, and every place behind it starts over.
					var place = current.count - 1
					while place >= 0 {
						if current[place].value < high[place].value {
							var next = current[place].value + 1
							// The surrogates are no characters.
							if next >= 0xD800 && next <= 0xDFFF {
								next = 0xE000
							}
							current[place] = Unicode.Scalar(next) ?? high[place]
							break
						}
						current[place] = low[place]
						place -= 1
					}
					if place < 0 {
						break
					}
				}
			}
		} else if !low.isEmpty && low.count < high.count {
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let succ = symbols.intern("succ")
			var current = first
			while true {
				strings.append(current)
				if current == last {
					break
				}
				if strings.count > Runtime.maximumStringRangeCount {
					throw raise(.adHoc, "A range of strings with more than \(Runtime.maximumStringRangeCount) elements")
				}
				let holder = heap.keep(heap.makeStr(current))
				let next = try stringify(try callMethod(succ, on: holder))
				if next == current || next.unicodeScalars.count > high.count {
					break
				}
				current = next
			}
		} else if first == last {
			strings.append(first)
		}
		if flags.contains(.excludesMin), strings.first == first {
			strings.removeFirst()
		}
		if flags.contains(.excludesMax), strings.last == last {
			strings.removeLast()
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let list = heap.keep(makeEmptyList(type: .list, capacity: strings.count))
		for string in strings {
			let element = heap.keep(heap.makeStr(string))
			listPush(list, element)
		}
		return list
	}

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
