// Native types with a size: `int8` … `int64`, `uint8` … `uint64`, `uint`,
// `byte`, `num32`, `num64`.
//
// A variable of such a type is what every natively typed variable is
// (`Variables.swift`): a container whose descriptor names the type, holding
// an ordinary `Int` or `Num`. The size is in the flags of the descriptor
// (`DescriptorFlags.nativeSized`), and it is applied where a value is
// stored: an integer is cut down to the bits of the type and read back with
// or without a sign, a number is rounded to single precision. What is read
// from the variable is therefore always a value of the type, and arithmetic
// on it is that of `Int` and `Num`; only a store, and a step with `++` or
// `--`, wraps around.
//
// `int64` and `num64` are `int` and `num`. An unsigned integer of 64 bits
// from 2⁶³ up does not fit the small form of `Int`; the container holds the
// long form then, which is the one place where a store allocates.
//
// What a store takes is what fits a machine word: a signed type takes an
// `Int` of the 64-bit signed range, an unsigned one also the values up to
// 2⁶⁴ − 1; anything else fails as it does for `int`.
//
// The names are types as well: `int8.^name`, `uint8.Range`,
// `byte ~~ Int`. Each is a type below `Int`, `Num` or `Str` that no value
// has as its own.

extension Runtime {
	// MARK: Sizes in a descriptor

	// The bits of a descriptor that say which size its native type has;
	// none for the three types without one.
	func sizeFlags(of native: ParameterInfo.Native) -> DescriptorFlags {
		switch native {
		case .none, .int, .num, .str:
			return []
		case .int8:
			return .nativeWidth8
		case .int16:
			return .nativeWidth16
		case .int32, .num32:
			return .nativeWidth32
		case .uint8:
			return [.nativeWidth8, .nativeUnsigned]
		case .uint16:
			return [.nativeWidth16, .nativeUnsigned]
		case .uint32:
			return [.nativeWidth32, .nativeUnsigned]
		case .uint64:
			return .nativeUnsigned
		}
	}

	// The native type of a descriptor whose flags name a size.
	@inline(__always)
	func sizedNativeType(of flags: DescriptorFlags) -> ParameterInfo.Native {
		if flags.contains(.nativeNum) {
			return .num32
		}
		let unsigned = flags.contains(.nativeUnsigned)
		if flags.contains(.nativeWidth32) {
			return unsigned ? .uint32 : .int32
		}
		if flags.contains(.nativeWidth16) {
			return unsigned ? .uint16 : .int16
		}
		if flags.contains(.nativeWidth8) {
			return unsigned ? .uint8 : .int8
		}
		return unsigned ? .uint64 : .int
	}

	// MARK: Cutting a value down

	// The machine word an integer is, in two's complement: the pattern of
	// a small `Int`, of a `Bool`, and of a long `Int` that is one of the
	// 64-bit range of a signed or (`unsigned`) an unsigned type. Every
	// other value is refused, with the reason. Nothing is allocated.
	func machineWord(of value: Value, unsigned: Bool) -> MachineWord {
		if value.isInt {
			return .word(UInt64(bitPattern: value.intValue))
		}
		if value.isBool {
			return .word(value.boolValue ? 1 : 0)
		}
		guard heap.isBigInt(value) else {
			return .notAnInteger
		}
		let plain = heap.plainInt(value)
		if plain.isInt {
			return .word(UInt64(bitPattern: plain.intValue))
		}
		let view = heap.bigIntView(value)
		guard unsigned, view.count == 1, !view.isNegative else {
			return .outOfRange
		}
		return .word(view.limbs[0])
	}

	// The failure of a value `machineWord` refuses, worded like that of a
	// store into `int`.
	@inline(never)
	mutating func integerRefused(_ value: Value, outOfRange: Bool) -> Raise {
		if outOfRange {
			return cannotUnbox(value)
		}
		return cannotUnbox(value, kind: "integer", short: "int")
	}

	// What a native type with a size holds once it is given a value: the
	// value cut down to the type. `value` is without a container; it is
	// not kept alive here, and the result is not rooted when it is a long
	// `Int` made now (an unsigned 64-bit type given a number below zero).
	mutating func narrow(_ given: Value, to native: ParameterInfo.Native) throws(Raise) -> Value {
		// Only an object can be a number with its text.
		var value = given.isObject ? numberBesideText(given) ?? given : given
		if native == .num32 {
			// The box of a class derived from `Num` is its number.
			value = plainNum(value)
			guard value.isNum else {
				throw cannotUnbox(value, kind: "number", short: "a num")
			}
			return .num(Double(Float(value.numValue)))
		}
		let word: UInt64
		switch machineWord(of: value, unsigned: native.isUnsigned) {
		case .word(let found):
			word = found
		case .notAnInteger:
			throw integerRefused(value, outOfRange: false)
		case .outOfRange:
			throw integerRefused(value, outOfRange: true)
		}
		if native == .uint64, word >> 63 != 0, heap.isBigInt(value) {
			// Already the long form of the number.
			return value
		}
		return makeNativeInt(word, native)
	}

	// The number of a value that is a number and its text at once: a
	// string object of a type derived from `Int` or `Num` as well, which
	// keeps the number in its first field. A native integer or number
	// type takes such a value as its number. Nil for every other value.
	//
	// Mutating although nothing is changed: a borrowed runtime reads the
	// heap through a copy of the whole heap record.
	mutating func numberBesideText(_ value: Value) -> Value? {
		guard value.isObject, heap.isStr(value) else {
			return nil
		}
		let header = heap.header(of: value.ref)
		let type = heap.typeID(of: value)
		guard !header.isTypeObject, header.fieldCount >= 1, type != .str,
			types.isSubtype(type, of: .int) || types.isSubtype(type, of: .num)
		else {
			return nil
		}
		return heap.field(value.ref, 0)
	}

	// Tells a value a native type does not take, as `unbox` does, without
	// making what the type would hold: nothing is allocated. The binding
	// of a call asks this; the value is cut down at the start of the
	// routine (`narrowNativeRoutineName`).
	mutating func checkUnboxes(_ given: Value, as native: ParameterInfo.Native) throws(Raise) {
		guard native.isSized else {
			_ = try unbox(given, as: native)
			return
		}
		var value = given.isObject ? numberBesideText(given) ?? given : given
		if native == .num32 {
			value = plainNum(value)
			guard value.isNum else {
				throw cannotUnbox(value, kind: "number", short: "a num")
			}
			return
		}
		switch machineWord(of: value, unsigned: native.isUnsigned) {
		case .word:
			return
		case .notAnInteger:
			throw integerRefused(value, outOfRange: false)
		case .outOfRange:
			throw integerRefused(value, outOfRange: true)
		}
	}

	// The `Int` a machine word is to a native integer type: the low bits
	// of the type, with its sign or without. Allocates only for an
	// unsigned 64-bit number from 2⁶³ up.
	mutating func makeNativeInt(_ word: UInt64, _ native: ParameterInfo.Native) -> Value {
		switch native {
		case .int8:
			return .int(Int64(Int8(truncatingIfNeeded: word)))
		case .int16:
			return .int(Int64(Int16(truncatingIfNeeded: word)))
		case .int32:
			return .int(Int64(Int32(truncatingIfNeeded: word)))
		case .uint8:
			return .int(Int64(UInt8(truncatingIfNeeded: word)))
		case .uint16:
			return .int(Int64(UInt16(truncatingIfNeeded: word)))
		case .uint32:
			return .int(Int64(UInt32(truncatingIfNeeded: word)))
		case .uint64:
			if word >> 63 == 0 {
				return .int(Int64(bitPattern: word))
			}
			return makeInt(magnitude: UInt128(word), negative: false)
		default:
			return .int(Int64(bitPattern: word))
		}
	}

	// MARK: Storing and stepping

	// A store into a variable of a native type with a size. The container
	// is kept alive here: cutting the value down can allocate.
	@inline(never)
	mutating func assignSized(_ value: Value, to container: ObjRef, _ native: ParameterInfo.Native) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(container))
		let narrowed = try narrow(heap.decont(value), to: native)
		heap.setField(container, ScalarLayout.value, narrowed)
	}

	// `++` and `--` on a variable of a native type with a size: the step
	// wraps around at the ends of the type. Returns the value before the
	// step or after it.
	@inline(never)
	mutating func stepSized(_ container: ObjRef, by delta: Int64, returningOld: Bool, _ native: ParameterInfo.Native) throws(Raise) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(container))
		let old = heap.keep(heap.field(container, ScalarLayout.value))
		let updated: Value
		if native == .num32 {
			guard old.isNum else {
				throw cannotUnbox(old, kind: "number", short: "a num")
			}
			updated = .num(Double(Float(old.numValue + Double(delta))))
		} else {
			// What the variable holds is always a word of its type.
			guard case .word(let word) = machineWord(of: old, unsigned: true) else {
				throw integerRefused(old, outOfRange: false)
			}
			updated = heap.keep(makeNativeInt(word &+ UInt64(bitPattern: delta), native))
		}
		heap.setField(container, ScalarLayout.value, updated)
		return returningOld ? old : updated
	}

	// MARK: The types by name

	/// The name the native function that cuts an argument down to a native
	/// type with a size is registered under. Compiled code calls it at the
	/// start of a routine for a parameter of such a type, with two
	/// arguments: the value, and the raw value of the
	/// ``ParameterInfo/Native``. It returns what the parameter holds.
	public static let narrowNativeRoutineName = "narrow native"

	/// The native types as types of their own, in the order they are
	/// defined, the last types of a new runtime: the name, and the type
	/// the values have, which is the parent.
	public static let nativeTypeNames: [(name: String, parent: TypeID)] = [
		("int", .int), ("int8", .int), ("int16", .int), ("int32", .int), ("int64", .int),
		("uint", .int), ("uint8", .int), ("uint16", .int), ("uint32", .int), ("uint64", .int),
		("byte", .int), ("num", .num), ("num32", .num), ("num64", .num), ("str", .str),
	]

	/// Defines the native types and installs the native functions of this
	/// file. Called once, when the runtime is created, behind everything
	/// else: the numbers of the types and native functions before it stay
	/// as they are.
	mutating func installCoreNativeTypes() {
		registerRoutine(Runtime.narrowNativeRoutineName, CoreNativeTypes.narrowArgument)
		let refusal = natives.register(name: "native type constructor", CoreNativeTypes.new)
		let range = natives.register(name: "native type range", CoreNativeTypes.range)
		let new = symbols.intern("new")
		let rangeName = symbols.intern("Range")
		for (name, parent) in Runtime.nativeTypeNames {
			guard let type = try? defineType(name: name, parents: [parent]) else {
				fatalError("RakuKit: the native type \(name) cannot be defined")
			}
			types.addMethod(.nativeFunction(refusal), named: new, to: type)
			if parent != .str {
				types.addMethod(.nativeFunction(range), named: rangeName, to: type)
			}
		}
		// The methods that cut a number down to a native integer type,
		// under the names of the types.
		addMethod("int", to: .cool, CoreNativeTypes.toInt)
		addMethod("int8", to: .cool, CoreNativeTypes.toInt8)
		addMethod("int16", to: .cool, CoreNativeTypes.toInt16)
		addMethod("int32", to: .cool, CoreNativeTypes.toInt32)
		addMethod("int64", to: .cool, CoreNativeTypes.toInt)
		addMethod("uint", to: .cool, CoreNativeTypes.toUInt64)
		addMethod("uint8", to: .cool, CoreNativeTypes.toUInt8)
		addMethod("uint16", to: .cool, CoreNativeTypes.toUInt16)
		addMethod("uint32", to: .cool, CoreNativeTypes.toUInt32)
		addMethod("uint64", to: .cool, CoreNativeTypes.toUInt64)
		addMethod("byte", to: .cool, CoreNativeTypes.toUInt8)
	}
}

extension ParameterInfo.Native {
	// An integer type without a sign.
	var isUnsigned: Bool {
		self == .uint8 || self == .uint16 || self == .uint32 || self == .uint64
	}
}

// What `Runtime.machineWord` makes of a value: the word, or why there is
// none.
enum MachineWord {
	case word(UInt64)
	case notAnInteger
	case outOfRange
}

enum CoreNativeTypes {
	// `narrow native`: see `Runtime.narrowNativeRoutineName`.
	static func narrowArgument(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, Runtime.narrowNativeRoutineName, &runtime)
		guard arguments[1].isInt, let raw = UInt8(exactly: arguments[1].intValue), let native = ParameterInfo.Native(rawValue: raw) else {
			throw runtime.fail(.invalidOperand, "\(Runtime.narrowNativeRoutineName) needs a native type")
		}
		let value = runtime.heap.decont(arguments[0])
		if value.isAbsent {
			// An argument that was left out; its default follows.
			return value
		}
		return try runtime.unbox(value, as: native)
	}

	// `int8.new`: a native type has no instances of its own.
	static func new(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		throw runtime.raise(.adHoc, "Cannot instantiate a native type")
	}

	// `uint8.Range`: the values the type takes. Asked of an instance, an
	// `Int` or a `Num`, the answer is that of its type.
	static func range(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let name = runtime.typeName(of: invocant)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		switch name {
		case "int8":
			return runtime.makeRange(min: Int64(Int8.min), max: Int64(Int8.max))
		case "int16":
			return runtime.makeRange(min: Int64(Int16.min), max: Int64(Int16.max))
		case "int32":
			return runtime.makeRange(min: Int64(Int32.min), max: Int64(Int32.max))
		case "int", "int64":
			return runtime.makeRange(min: Int64.min, max: Int64.max)
		case "uint8", "byte":
			return runtime.makeRange(min: 0, max: Int64(UInt8.max))
		case "uint16":
			return runtime.makeRange(min: 0, max: Int64(UInt16.max))
		case "uint32":
			return runtime.makeRange(min: 0, max: Int64(UInt32.max))
		case "uint", "uint64":
			let most = runtime.heap.keep(runtime.makeInt(magnitude: UInt128(UInt64.max), negative: false))
			return try runtime.makeRange(from: .int(0), to: most, flags: [])
		default:
			return try runtime.makeRange(from: .num(-Double.infinity), to: .num(Double.infinity), flags: [])
		}
	}

	// `300.int8`, `"300".uint8`: the integer the invocant is, cut down to
	// the type. Unlike a store, this takes an integer of any length and
	// keeps its low bits.
	static func coerce(_ runtime: inout Runtime, _ arguments: Arguments, _ native: ParameterInfo.Native) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var value = runtime.heap.decont(arguments[0])
		if !runtime.heap.isInteger(value) {
			value = runtime.heap.keep(try runtime.callMethod(runtime.symbols.intern("Int"), on: value))
			value = runtime.heap.decont(value)
			guard runtime.heap.isInteger(value) else {
				// A failure, or whatever else stood in for the integer.
				return value
			}
		}
		let word: UInt64
		if value.isInt {
			word = UInt64(bitPattern: value.intValue)
		} else {
			// The limbs are the magnitude; a number below zero is the
			// two's complement of it.
			let view = runtime.heap.bigIntView(value)
			let low = view.count > 0 ? view.limbs[0] : 0
			word = view.isNegative ? 0 &- low : low
		}
		return runtime.makeNativeInt(word, native)
	}

	static func toInt(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try coerce(&runtime, arguments, .int)
	}

	static func toInt8(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try coerce(&runtime, arguments, .int8)
	}

	static func toInt16(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try coerce(&runtime, arguments, .int16)
	}

	static func toInt32(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try coerce(&runtime, arguments, .int32)
	}

	static func toUInt8(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try coerce(&runtime, arguments, .uint8)
	}

	static func toUInt16(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try coerce(&runtime, arguments, .uint16)
	}

	static func toUInt32(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try coerce(&runtime, arguments, .uint32)
	}

	static func toUInt64(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try coerce(&runtime, arguments, .uint64)
	}
}
