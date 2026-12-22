// `Blob` and `Buf`: a fixed sequence of bytes. A buffer is a list object
// of its own type whose elements are `Int`s from 0 to 255, so `.elems`,
// indexing and `eqv` are those of a list; what a buffer shows of itself and
// what it refuses (stringification) is defined here.

import RakuKitCore

enum BufferForms {
	// How many bytes `.gist` shows before it cuts the list off.
	static let gistLimit = 100

	static func install(into runtime: inout Runtime) {
		let blob = Allomorphs.define(&runtime, "Blob", parents: [.list])
		Allomorphs.define(&runtime, "Buf", parents: [blob])
		runtime.addMethod("new", to: blob, bufferNew)
		runtime.addMethod("raku", to: blob, bufferRaku)
		runtime.addMethod("gist", to: blob, bufferGist)
		runtime.addMethod("Str", to: blob, bufferStr)
	}

	/// Whether a value is an instance of `Blob` or `Buf`.
	static func isBuffer(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		guard value.isObject, runtime.heap.isList(value), let blob = runtime.findType(named: "Blob") else {
			return false
		}
		return runtime.types.isSubtype(runtime.heap.typeID(of: value), of: blob)
	}

	/// The bytes of a buffer, as Swift values.
	static func bytes(_ runtime: borrowing Runtime, _ buffer: Value) -> [Int64] {
		var result: [Int64] = []
		var index = 0
		while index < runtime.heap.listCount(buffer.ref) {
			result.append(runtime.heap.decont(runtime.heap.listSlot(buffer.ref, Int64(index))).intValue)
			index += 1
		}
		return result
	}

	/// Compares the bytes of two buffers for the string equality operators.
	///
	/// - Returns: Whether they hold the same bytes; `nil` when an operand
	///   is not a buffer, so the operator takes the text of both.
	static func sameBytes(_ runtime: borrowing Runtime, _ lhs: Value, _ rhs: Value) -> Bool? {
		let a = runtime.heap.decont(lhs)
		let b = runtime.heap.decont(rhs)
		guard isBuffer(runtime, a), isBuffer(runtime, b), !Support.isTypeObject(runtime, a), !Support.isTypeObject(runtime, b) else {
			return nil
		}
		return bytes(runtime, a) == bytes(runtime, b)
	}

	// MARK: Methods

	// `Buf.new(BYTE, …)`: a buffer of the bytes given. A list, a sequence
	// or a range among the arguments gives its elements. A whole number outside 0 to 255 wraps
	// around; anything that is not a whole number is a type error.
	static func bufferNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let buffer = runtime.heap.keep(runtime.makeEmptyList(type: type, capacity: arguments.count))
		var position = 0
		var index = 1
		while index < arguments.count {
			var argument = runtime.heap.decont(arguments[index])
			// A sequence or a range gives its values, as a list does.
			if runtime.isSeq(argument) || runtime.isRange(argument) {
				argument = runtime.heap.keep(try runtime.reify(argument))
			}
			if runtime.heap.isList(argument) && !Support.isTypeObject(runtime, argument) {
				runtime.heap.protect(argument)
				try runtime.refuseLazy(argument, "new")
				var inner = 0
				while inner < runtime.heap.listCount(argument.ref) {
					let element = runtime.listValue(argument.ref, inner)
					let byte = try byteValue(&runtime, element, position: position, type: type)
					runtime.listPush(buffer, .int(byte))
					position += 1
					inner += 1
				}
			} else {
				let byte = try byteValue(&runtime, argument, position: position, type: type)
				runtime.listPush(buffer, .int(byte))
				position += 1
			}
			index += 1
		}
		return buffer
	}

	// One element of a new buffer.
	private static func byteValue(_ runtime: inout Runtime, _ element: Value, position: Int, type: TypeID) throws(Raise) -> Int64 {
		if let byte = BufferForms.byte(&runtime, of: element) {
			return byte
		}
		throw try typeFailure(&runtime, "initializing element #\(position) to \(runtime.types.name(of: type))", got: element)
	}

	/// The byte a value is as an element of a buffer: a whole number
	/// outside 0 to 255 wraps around. `nil` for what is no whole number.
	static func byte(_ runtime: inout Runtime, of element: Value) -> Int64? {
		let value = runtime.heap.decont(element)
		if value.isInt || value.isNativeInt {
			return value.intValue & 255
		}
		if value.isBool {
			return value.boolValue ? 1 : 0
		}
		if Allomorphs.isAllomorph(runtime, value), runtime.heap.isInteger(Allomorphs.numericPart(runtime, value)) {
			// An `IntStr` is its number; other allomorphs are refused.
			let number = Allomorphs.numericPart(runtime, value)
			return byte(&runtime, of: number)
		}
		if runtime.heap.isBigInt(value) && runtime.heap.typeID(of: value) == .int {
			// Only the lowest eight bits matter, and the decimal text of
			// the number gives them without a limb accessor.
			let text = runtime.intDecimalString(value)
			var remainder = 0
			for digit in text.unicodeScalars where digit.value >= 48 && digit.value <= 57 {
				remainder = (remainder * 10 + Int(digit.value - 48)) % 256
			}
			return Int64(text.hasPrefix("-") && remainder != 0 ? 256 - remainder : remainder)
		}
		return nil
	}

	/// The failure of a value that is no byte.
	///
	/// - Parameters:
	///   - operation: What was done with it, as the message names it
	///     (`push to Buf`).
	///   - got: The value; in rooted memory.
	static func typeFailure(_ runtime: inout Runtime, _ operation: String, got: Value) throws(Raise) -> Raise {
		let value = runtime.heap.decont(got)
		let name = runtime.typeName(of: value)
		let shown = try ObjectForms.rakuText(&runtime, value, itemized: false)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var fields: [(name: String, value: Value)] = [(name: "got", value: value)]
		fields.append((name: "operation", value: runtime.heap.keep(runtime.heap.makeStr(operation))))
		if let byteType = runtime.findType(named: "uint8") {
			fields.append((name: "expected", value: .object(runtime.types.typeObject(of: byteType))))
		}
		let exception = runtime.heap.keep(
			runtime.makeException(
				.typeCheck, message: "Type check failed in \(operation); expected uint8 but got \(name) (\(shown))", fields: fields))
		return runtime.raise(exception: exception)
	}

	// `.raku`: the call that makes the same buffer.
	static func bufferRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return runtime.heap.makeStr(runtime.typeName(of: invocant))
		}
		let body = bytes(runtime, invocant).map { String($0) }.joined(separator: ",")
		return runtime.heap.makeStr("\(runtime.typeName(of: invocant)).new(\(body))")
	}

	// `.gist`: the bytes in hexadecimal, at most `gistLimit` of them.
	static func bufferGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
		}
		let all = bytes(runtime, invocant)
		var shown = all.prefix(gistLimit).map { byte -> String in
			let digits = String(byte, radix: 16, uppercase: true)
			return digits.count < 2 ? "0" + digits : digits
		}.joined(separator: " ")
		if all.count > gistLimit {
			shown += " ..."
		}
		return runtime.heap.makeStr("\(runtime.typeName(of: invocant)):0x<\(shown)>")
	}

	// `.Str` refuses: a buffer is bytes, not text, until it is decoded.
	static func bufferStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return try TextForms.undefinedStr(&runtime, invocant)
		}
		let name = runtime.typeName(of: invocant)
		throw notText(
			&runtime, invocant, "Str",
			"Stringification of a \(name) is not done with 'Str'. The 'decode' method\nshould be used to convert a Buf to a Str.")
	}

	/// The failure of a method that wants text and was called on a buffer.
	///
	/// - Parameters:
	///   - buffer: The buffer, outside of a container.
	///   - method: The name of the method.
	static func notText(_ runtime: inout Runtime, _ buffer: Value, _ method: String, _ message: String) -> Raise {
		// The exception carries the buffer itself, which a plain field
		// description cannot hold, so the object is made here.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(buffer)
		let name = runtime.heap.keep(runtime.heap.makeStr(method))
		let exception = runtime.heap.keep(
			runtime.makeException(
				ExceptionName("X::Buf::AsStr"),
				message: message,
				fields: [(name: "object", value: buffer), (name: "method", value: name)]
			))
		return runtime.raise(exception: exception)
	}
}
