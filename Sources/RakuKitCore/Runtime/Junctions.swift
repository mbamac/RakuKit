// Junctions: the values, and what a junction is by itself.
//
// A `Junction` is several values that stand where one is expected: `any`,
// `all`, `one` or `none` of them. What is here covers the making of one,
// a junction on the right side of a smartmatch (`$x ~~ Int|Str`,
// `where Any:U|Cool`, `$_ ~~ @types.any`), a junction asked for its truth,
// and its text. The type is derived from `Mu` alone, so whatever asks for
// `Any`, as every parameter without a type does, refuses a junction; what
// happens then, a call for each of its values, is in `Autothreading.swift`.

// The fields of a `Junction`.
enum JunctionLayout {
	// Which kind it is: the raw value of `JunctionKind`.
	static let kind = 0
	// The values, a `List`.
	static let values = 1
	static let fieldCount = 2
}

extension PayloadKind {
	/// Marks a junction: an object of fields without a payload, recognized
	/// by the kind alone, with one read of its header.
	@inlinable @inline(__always)
	public static var junction: PayloadKind { PayloadKind(raw: 12) }
}

/// What the `item` instruction is told beside its registers.
public enum ItemMode {
	/// A value that can be walked always gets a container.
	public static let always = 0
	/// Only a value that came in a container gets one: what a routine
	/// gives back.
	public static let onlyFromContainer = 1
	/// As ``always``, for the parameter of a routine that takes one value:
	/// a junction is refused, and the call is made for each of its values.
	/// Only the code at the start of a routine, which runs before anything
	/// else of the frame, uses it.
	public static let refusingJunctions = 2
}

extension Heap {
	/// Tells whether a value is a junction, outside of a container. The
	/// type object `Junction` is not.
	@inlinable @inline(__always)
	public func isJunction(_ value: Value) -> Bool {
		guard value.isObject else {
			return false
		}
		// The type object carries the kind too (`installCoreJunctions`).
		let cell = header(of: value.ref)
		return cell.payloadKind.raw == PayloadKind.junction.raw && !cell.isTypeObject
	}

	/// Tells whether the `item` instruction has to look at a value more
	/// closely: one that can be walked (``isIterable(_:)``), or a
	/// junction. One read of the header and compares of the kind, as the
	/// question about a value that can be walked alone was.
	@inlinable @inline(__always)
	public func needsItemCare(_ value: Value) -> Bool {
		guard value.isObject else {
			return false
		}
		let cell = header(of: value.ref)
		let kind = cell.payloadKind.raw
		if kind == PayloadKind.list.raw || kind == PayloadKind.hash.raw || kind == PayloadKind.junction.raw {
			return true
		}
		let type = cell.typeID.raw
		return (type == TypeID.seq.raw || type == TypeID.range.raw) && !cell.isTypeObject
	}
}

// What the runtime keeps for junctions.
struct JunctionSupport {
	// The type `Junction`.
	var type = TypeID.null
	// The method a junction has under the names of the conversions every
	// value has (`Str`, `Numeric`): it refuses, so that the conversion is
	// that of each value.
	var refusal = NativeID(raw: 0)
	// The numbers of all the native functions that are that method.
	var refusals: [UInt32] = []
	// The code that makes a call over for each value of a junction among
	// its arguments, and the one that calls a method on each value of a
	// junction; permanent roots of their closures. See
	// `Autothreading.swift`.
	var routineDriver: RootIndex? = nil
	var methodDriver: RootIndex? = nil
}

/// Which of the four junctions one is. The raw value is what the object
/// keeps.
public enum JunctionKind: Int64, Sendable {
	/// True when at least one value is.
	case any
	/// True when every value is.
	case all
	/// True when exactly one value is.
	case one
	/// True when no value is.
	case none

	/// The name of the routine that makes one: `any`.
	public var name: String {
		switch self {
		case .any: return "any"
		case .all: return "all"
		case .one: return "one"
		case .none: return "none"
		}
	}
}

enum CoreJunctions {
	static let typeName = "Junction"

	// Makes a junction of the arguments from `start` on. A single
	// argument that is a positional object outside of a container gives
	// its elements, as a single argument does everywhere.
	//
	// A routine takes its values as a flattened list (`keeping`): a `Seq`
	// given as the single argument is read and stays readable, where the
	// method of the same name takes it for good. A single positional
	// argument gives its elements to the routine even from a container.
	static func make(
		_ runtime: inout Runtime,
		_ kind: JunctionKind,
		_ arguments: Arguments,
		from start: Int = 0,
		keeping: Bool = false
	) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let values = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: max(arguments.count - start, 0)))
		if arguments.count - start == 1 {
			var only = arguments[start]
			if keeping && only.isContainer {
				// The routine binds a single positional argument as a
				// whole, container or not: `any($(1, 2))` has two values.
				// Any other value in a container stays one value.
				let content = runtime.heap.decont(only)
				if runtime.isSeq(content) || runtime.isRange(content) || runtime.isLazyList(content) || runtime.heap.isList(content) {
					only = content
				}
			}
			if keeping && !only.isContainer {
				// Refused here when another reader has the sequence.
				try runtime.keepSeq(only)
			}
			if !only.isContainer && (runtime.isSeq(only) || runtime.isRange(only) || runtime.isLazyList(only)) {
				only = runtime.heap.keep(try runtime.reify(only))
			}
			if !only.isContainer && runtime.heap.isList(only) {
				var index = 0
				while index < runtime.heap.listCount(only.ref) {
					let element = runtime.heap.listSlot(only.ref, Int64(index))
					runtime.listPush(values, element.isAbsent ? .object(runtime.core.anyObject) : runtime.heap.decont(element))
					index += 1
				}
			} else {
				runtime.listPush(values, runtime.heap.decont(only))
			}
		} else {
			var index = start
			while index < arguments.count {
				runtime.listPush(values, runtime.heap.decont(arguments[index]))
				index += 1
			}
		}
		return runtime.makeJunction(kind, of: values)
	}

	static func any(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try make(&runtime, .any, arguments, keeping: true)
	}

	static func all(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try make(&runtime, .all, arguments, keeping: true)
	}

	static func one(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try make(&runtime, .one, arguments, keeping: true)
	}

	static func none(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try make(&runtime, .none, arguments, keeping: true)
	}

	// The operators take their operands as they are: `1|(2, 3)` has two
	// values, the second of them a list.
	static func operatorJunction(_ runtime: inout Runtime, _ kind: JunctionKind, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 {
			// One operand is one value, whatever it holds.
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let values = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: 1))
			runtime.listPush(values, runtime.heap.decont(arguments[0]))
			return runtime.makeJunction(kind, of: values)
		}
		return try make(&runtime, kind, arguments)
	}

	static func infixAny(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try operatorJunction(&runtime, .any, arguments)
	}

	static func infixAll(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try operatorJunction(&runtime, .all, arguments)
	}

	static func infixOne(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try operatorJunction(&runtime, .one, arguments)
	}

	// The kind and the values of a junction; nil for a type object.
	static func parts(_ runtime: borrowing Runtime, _ junction: Value) -> (kind: JunctionKind, values: ObjRef)? {
		guard runtime.heap.isJunction(junction) else {
			return nil
		}
		let kind = runtime.heap.field(junction.ref, JunctionLayout.kind)
		let values = runtime.heap.field(junction.ref, JunctionLayout.values)
		guard kind.isInt, let known = JunctionKind(rawValue: kind.intValue), values.isObject else {
			return nil
		}
		return (kind: known, values: values.ref)
	}

	// What a junction of a kind says when `count` of its values hold out
	// of `total`.
	static func verdict(_ kind: JunctionKind, holding count: Int, of total: Int) -> Bool {
		switch kind {
		case .any:
			return count > 0
		case .all:
			return count == total
		case .one:
			return count == 1
		case .none:
			return count == 0
		}
	}

	// `junction.ACCEPTS(topic)`: every value is asked whether it accepts
	// the topic, and the kind of the junction makes one answer of theirs.
	static func accepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "ACCEPTS", &runtime)
		guard let junction = parts(runtime, arguments[0]) else {
			// The type object accepts junctions, like any type.
			let topic = runtime.heap.decont(arguments[1])
			guard topic.isObject else {
				return .bool(false)
			}
			return .bool(runtime.types.isSubtype(runtime.heap.typeID(of: topic), of: runtime.junctionSupport.type))
		}
		let accepts = runtime.symbols.intern("ACCEPTS")
		let total = runtime.heap.listCount(junction.values)
		var holding = 0
		var index = 0
		while index < total {
			let value = runtime.heap.listSlot(junction.values, Int64(index))
			let answer = try runtime.callMethod(accepts, on: value, [arguments[1]])
			if try runtime.truth(of: answer) {
				holding += 1
				// The values are asked in order, and no further than the
				// answer is open: one that accepts settles `any` and
				// `none`, one that does not settles `all`. `one` has to
				// hear them all.
				if junction.kind == .any {
					return .bool(true)
				}
				if junction.kind == .none {
					return .bool(false)
				}
			} else if junction.kind == .all {
				return .bool(false)
			}
			index += 1
		}
		return .bool(verdict(junction.kind, holding: holding, of: total))
	}

	// The truth of a junction: that of its values, by its kind.
	static func bool(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let junction = parts(runtime, arguments[0]) else {
			return .bool(false)
		}
		let total = runtime.heap.listCount(junction.values)
		var holding = 0
		var index = 0
		while index < total {
			if try runtime.truth(of: runtime.heap.listSlot(junction.values, Int64(index))) {
				holding += 1
			}
			index += 1
		}
		return .bool(verdict(junction.kind, holding: holding, of: total))
	}

	// `any(1, 2, 3)`.
	static func gist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let junction = parts(runtime, arguments[0]) else {
			return runtime.heap.makeStr("(" + typeName + ")")
		}
		var texts: [String] = []
		var index = 0
		while index < runtime.heap.listCount(junction.values) {
			texts.append(try CoreProgram.gistText(&runtime, runtime.heap.listSlot(junction.values, Int64(index))))
			index += 1
		}
		return runtime.heap.makeStr(junction.kind.name + "(" + texts.joined(separator: ", ") + ")")
	}

	// `.raku`: the type object gives its bare name (`Junction`, not the
	// parenthesised gist form); a junction reads as the routine that
	// makes it, called with its values as they are written.
	static func raku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let junction = parts(runtime, arguments[0]) else {
			return runtime.heap.makeStr(typeName)
		}
		let raku = runtime.symbols.intern("raku")
		var texts: [String] = []
		var index = 0
		while index < runtime.heap.listCount(junction.values) {
			let value = runtime.heap.listSlot(junction.values, Int64(index))
			if runtime.findMethod(raku, on: value).isPresent {
				// The text is copied out before anything else allocates.
				let written = try runtime.callMethod(raku, on: value)
				texts.append(try CoreOperators.string(&runtime, written))
			} else {
				texts.append(try CoreProgram.gistText(&runtime, value))
			}
			index += 1
		}
		return runtime.heap.makeStr(junction.kind.name + "(" + texts.joined(separator: ", ") + ")")
	}

	// `.any`, `.all`, `.one` and `.none` of a value: a junction of its
	// elements.
	static func methodAny(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try make(&runtime, .any, arguments)
	}

	static func methodAll(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try make(&runtime, .all, arguments)
	}

	static func methodOne(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try make(&runtime, .one, arguments)
	}

	static func methodNone(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try make(&runtime, .none, arguments)
	}

	// A conversion every value has (`Str`, `Numeric`), asked of a
	// junction: it has none of its own, the answer is that of each value.
	// The type object answers as its name.
	static func refuse(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard runtime.heap.isJunction(runtime.heap.decont(arguments[0])) else {
			return runtime.heap.makeStr("(" + typeName + ")")
		}
		throw runtime.junctionRefused(arguments[0])
	}
}

extension Runtime {
	/// Makes a junction of values that are already gathered.
	///
	/// - Parameters:
	///   - kind: Which of the four it is.
	///   - values: A `List` of the values, each outside of a container; in
	///     rooted memory. The junction keeps the list itself.
	/// - Returns: The junction; not rooted.
	public mutating func makeJunction(_ kind: JunctionKind, of values: Value) -> Value {
		let object = heap.allocate(type: junctionSupport.type, fieldCount: JunctionLayout.fieldCount, payloadKind: .junction)
		heap.setField(object, JunctionLayout.kind, .int(kind.rawValue))
		heap.setField(object, JunctionLayout.values, values)
		return .object(object)
	}

	/// The kind of a junction and the list of its values; `nil` for any
	/// other value. A container is asked about its content.
	public func junctionParts(_ value: Value) -> (kind: JunctionKind, values: Value)? {
		guard let parts = CoreJunctions.parts(self, heap.decont(value)) else {
			return nil
		}
		return (kind: parts.kind, values: .object(parts.values))
	}

	/// Installs the type `Junction` and the routines that make one.
	/// Called once, when the runtime is created.
	mutating func installCoreJunctions() {
		guard let type = try? defineType(name: CoreJunctions.typeName, parents: [.mu]) else {
			fatalError("RakuKit: the type Junction cannot be defined")
		}
		junctionSupport.type = type
		// The type object is no `Any` either, and a routine entered on the
		// short way finds that out where it finds a junction: its type
		// object carries the kind of one, which is all the `item`
		// instruction looks at. Nothing refers to the object made with
		// the type yet.
		let object = heap.allocate(type: type, flags: .typeObject, payloadKind: .junction)
		types.setTypeObject(object, of: type)
		addMethod("ACCEPTS", to: type, CoreJunctions.accepts)
		addMethod("Bool", to: type, CoreJunctions.bool)
		addMethod("gist", to: type, CoreJunctions.gist)
		addMethod("raku", to: type, CoreJunctions.raku)
		junctionSupport.refusal = addMethod("Str", to: type, CoreJunctions.refuse)
		addMethod("any", to: .any, CoreJunctions.methodAny)
		addMethod("all", to: .any, CoreJunctions.methodAll)
		addMethod("one", to: .any, CoreJunctions.methodOne)
		addMethod("none", to: .any, CoreJunctions.methodNone)
		registerRoutine("any", CoreJunctions.any)
		registerRoutine("all", CoreJunctions.all)
		registerRoutine("one", CoreJunctions.one)
		registerRoutine("none", CoreJunctions.none)
		registerRoutine("infix:<|>", CoreJunctions.infixAny)
		registerRoutine("infix:<&>", CoreJunctions.infixAll)
		registerRoutine("infix:<^>", CoreJunctions.infixOne)
	}
}
