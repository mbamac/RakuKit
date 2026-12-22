// What a program does with the bytes of a buffer: `.allocate`, `.reverse`,
// and for a `Buf`, which can change, `.push`, `.append`, `.unshift`,
// `.prepend`, `.pop`, `.shift`, `.splice` and `.reallocate`. The methods of
// a `Buf` stand in front of those every list has, which work on arrays of
// containers.

import RakuKitCore

enum BufferMethods {
	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func install(into runtime: inout Runtime) {
		guard let blob = runtime.findType(named: "Blob"), let buf = runtime.findType(named: "Buf") else {
			fatalError("RakuKit: the types of the buffers are not defined")
		}
		for name in ["chars", "codes"] {
			runtime.addMethod(name, to: blob) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				try countedText(&runtime, arguments, name)
			}
		}
		runtime.addMethod("reverse", to: blob, reverse)
		runtime.addMethod("encoding", to: blob, encoding)
		runtime.addMethod("allocate", to: blob, allocate)
		runtime.addMethod("reallocate", to: buf, reallocate)
		runtime.addMethod("push", to: buf) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try add(&runtime, arguments, "push", spreads: false, inFront: false)
		}
		runtime.addMethod("append", to: buf) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try add(&runtime, arguments, "append", spreads: true, inFront: false)
		}
		runtime.addMethod("unshift", to: buf) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try add(&runtime, arguments, "unshift", spreads: false, inFront: true)
		}
		runtime.addMethod("prepend", to: buf) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try add(&runtime, arguments, "prepend", spreads: true, inFront: true)
		}
		runtime.addMethod("pop", to: buf, pop)
		runtime.addMethod("shift", to: buf, shift)
		runtime.addMethod("splice", to: buf, splice)
		// What a `Blob` refuses: it cannot change.
		for name in ["push", "append", "unshift", "prepend"] {
			runtime.addMethod(name, to: blob) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				throw noMatch(&runtime, arguments, name)
			}
		}
		for name in ["pop", "shift"] {
			runtime.addMethod(name, to: blob) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				throw noMethod(&runtime, arguments, name)
			}
		}
		for name in ["list", "List", "eager"] {
			runtime.addMethod(name, to: blob, list)
		}
	}

	// MARK: Any buffer

	// `.list`, `.List`, `.eager`: the bytes as a list, which is no buffer
	// any more. A type object is a list of itself.
	static func list(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.heap.isDefined(invocant) else {
			return runtime.makeList([invocant])
		}
		return makeBuffer(&runtime, .list, BufferForms.bytes(runtime, invocant))
	}

	// The refusal of a method that adds bytes, called on what cannot take
	// any: a `Blob`, or a type object.
	static func noMatch(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) -> Raise {
		Support.noMatch(&runtime, method, arguments, signatures: ["(Any:U \\SELF:: |values)"])
	}

	static func noMethod(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) -> Raise {
		let type = runtime.typeName(of: runtime.heap.decont(arguments[0]))
		return runtime.raise(
			.methodNotFound,
			"No such method '\(method)' for invocant of type '\(type)'",
			fields: [
				FaultField("method", .string(method)), FaultField("typename", .string(type)), FaultField("private", .boolean(false)),
			])
	}

	// `.chars` and `.codes`: a buffer has no characters until it is
	// decoded.
	static func countedText(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) -> Value {
		let buffer = try instance(&runtime, arguments, method)
		let name = runtime.typeName(of: buffer)
		let text = "A \(name) is not a Str, so using '\(method)' will not work. "
			+ "The 'decode' method should be used to convert a \(name) to a Str."
		throw BufferForms.notText(&runtime, buffer, method, Support.wrapWords(text))
	}

	// `.reverse`: a new buffer of the same type, not a sequence.
	static func reverse(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let buffer = try instance(&runtime, arguments, "reverse")
		let bytes = BufferForms.bytes(runtime, buffer)
		return makeBuffer(&runtime, runtime.heap.typeID(of: buffer), Array(bytes.reversed()))
	}

	// `.encoding`: `Any`, for bytes that do not say what text they are.
	static func encoding(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.object(runtime.core.anyObject)
	}

	// `Blob.allocate(count, fill = 0)`: a buffer of `count` bytes, each the
	// one given, or those of a list or another buffer over and over.
	static func allocate(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 || arguments.count == 3 else {
			throw runtime.fail(.wrongArgumentCount, "allocate takes 1 or 2 arguments, but got \(arguments.count - 1)")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		let count = try size(&runtime, arguments[1])
		var pattern: [Int64] = [0]
		if arguments.count == 3 {
			pattern = try given(&runtime, arguments[2], "allocate", elementAction: "initializing", type: type, spreads: true)
			if pattern.isEmpty {
				// Nothing to repeat leaves the bytes as they are made.
				pattern = [0]
			}
		}
		var bytes: [Int64] = []
		bytes.reserveCapacity(count)
		var index = 0
		while index < count {
			bytes.append(pattern[index % pattern.count])
			index += 1
		}
		return makeBuffer(&runtime, type, bytes)
	}

	// MARK: A buffer that changes

	// `.reallocate(count)`: cuts the buffer off or fills it up with zeros;
	// bytes cut off before do not come back.
	static func reallocate(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "reallocate", &runtime)
		let buffer = try instance(&runtime, arguments, "reallocate")
		let count = try size(&runtime, arguments[1])
		var bytes = BufferForms.bytes(runtime, buffer)
		if count < bytes.count {
			bytes.removeLast(bytes.count - count)
		} else {
			bytes.append(contentsOf: [Int64](repeating: 0, count: count - bytes.count))
		}
		replace(&runtime, buffer, with: bytes)
		return buffer
	}

	// `.push`, `.append`, `.unshift`, `.prepend`: one byte or one buffer,
	// or several values that are bytes. `append` and `prepend` take a list
	// for its elements, where the other two refuse it.
	static func add(
		_ runtime: inout Runtime, _ arguments: Arguments, _ action: String, spreads: Bool, inFront: Bool
	) throws(Raise) -> Value {
		let buffer = try instance(&runtime, arguments, action)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let type = runtime.heap.typeID(of: buffer)
		var added: [Int64] = []
		if arguments.count == 2 {
			added = try given(&runtime, arguments[1], action, elementAction: "\(action)ing", type: type, spreads: spreads)
		} else if arguments.count > 2 {
			let values = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: arguments.count - 1))
			var index = 1
			while index < arguments.count {
				if spreads && !arguments[index].isContainer && isWalked(runtime, arguments[index]) {
					let inner = try elements(&runtime, arguments[index], action)
					var position = 0
					while position < runtime.heap.listCount(inner.ref) {
						let element = runtime.listValue(inner.ref, position)
						runtime.listPush(values, element)
						position += 1
					}
				} else {
					runtime.listPush(values, runtime.heap.decont(arguments[index]))
				}
				index += 1
			}
			added = try bytes(&runtime, ofElementsOf: values, elementAction: "\(action)ing", type: type)
		}
		if inFront {
			let old = BufferForms.bytes(runtime, buffer)
			replace(&runtime, buffer, with: added + old)
		} else {
			for byte in added {
				runtime.listPush(buffer, .int(byte))
			}
		}
		return buffer
	}

	// `.pop` and `.shift`: the last and the first byte, taken out.
	static func pop(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try takeOut(&runtime, arguments, "pop", last: true)
	}

	static func shift(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try takeOut(&runtime, arguments, "shift", last: false)
	}

	static func takeOut(_ runtime: inout Runtime, _ arguments: Arguments, _ action: String, last: Bool) throws(Raise) -> Value {
		try ArrayMutation.onlyArray(&runtime, arguments)
		let buffer = try instance(&runtime, arguments, action)
		var bytes = BufferForms.bytes(runtime, buffer)
		guard !bytes.isEmpty else {
			throw runtime.asFailure(ArrayMutation.emptyFailure(&runtime, action, buffer))
		}
		let byte = last ? bytes.removeLast() : bytes.removeFirst()
		replace(&runtime, buffer, with: bytes)
		return .int(byte)
	}

	// `.splice(offset, size, new)`: the bytes taken out, as a buffer of the
	// same type. Without arguments all of them.
	static func splice(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count <= 4 else {
			throw runtime.fail(.wrongArgumentCount, "splice takes at most 3 arguments, but got \(arguments.count - 1)")
		}
		let buffer = try instance(&runtime, arguments, "splice")
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let type = runtime.heap.typeID(of: buffer)
		let count = runtime.heap.listCount(buffer.ref)
		let offset = try ArrayMutation.spliceNumber(&runtime, arguments, 1, defaultValue: 0, elements: count)
		guard offset >= 0, offset <= count else {
			throw ArrayMutation.spliceOutOfRange(&runtime, "Offset argument to splice", offset, "0..\(count)")
		}
		let size = try ArrayMutation.spliceNumber(&runtime, arguments, 2, defaultValue: count - offset, elements: count - offset)
		guard size >= 0 else {
			throw ArrayMutation.spliceOutOfRange(&runtime, "Size argument to splice", size, "0..^\(count - offset)")
		}
		var fresh: [Int64] = []
		if arguments.count == 4 {
			fresh = try given(&runtime, arguments[3], "splice", elementAction: "splicing", type: type, spreads: true)
		}
		// Code given as the offset or the size may have changed the buffer.
		var bytes = BufferForms.bytes(runtime, buffer)
		let start = min(offset, bytes.count)
		let end = start + min(size, bytes.count - start)
		let removed = Array(bytes[start..<end])
		bytes.replaceSubrange(start..<end, with: fresh)
		let result = runtime.heap.keep(makeBuffer(&runtime, type, removed))
		replace(&runtime, buffer, with: bytes)
		return result
	}

	// MARK: Helpers

	// The buffer a method was called on; a type object has no bytes.
	static func instance(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.heap.isList(invocant) else {
			throw Support.typeObjectInvocant(&runtime, method, runtime.typeName(of: invocant), invocant)
		}
		return invocant
	}

	// A number of bytes to make room for.
	static func size(_ runtime: inout Runtime, _ argument: Value) throws(Raise) -> Int {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let count = try SubscriptMethods.position(&runtime, argument)
		guard count >= 0, count < 1 << 40 else {
			throw runtime.raise(.adHoc, "Unable to allocate an array of \(UInt64(bitPattern: Int64(count))) elements")
		}
		return count
	}

	// The bytes one argument stands for: itself, those of a buffer, and
	// with `spreads` those of a list, a sequence or a range. Anything else
	// is a type failure of the action as a whole. The caller has a scope
	// open.
	static func given(
		_ runtime: inout Runtime, _ argument: Value, _ action: String, elementAction: String, type: TypeID, spreads: Bool
	) throws(Raise) -> [Int64] {
		if let byte = BufferForms.byte(&runtime, of: argument) {
			return [byte]
		}
		let value = runtime.heap.decont(argument)
		if BufferForms.isBuffer(runtime, value) {
			return BufferForms.bytes(runtime, value)
		}
		if spreads && isWalked(runtime, value) {
			let list = try elements(&runtime, value, action)
			return try bytes(&runtime, ofElementsOf: list, elementAction: elementAction, type: type)
		}
		let failure = try BufferForms.typeFailure(&runtime, "\(action) to \(runtime.types.name(of: type))", got: value)
		throw runtime.asFailure(failure)
	}

	static func isWalked(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		runtime.heap.isList(value) || runtime.isSeq(value) || runtime.isRange(value)
	}

	// The elements of what `isWalked` accepts, as a list the open scope of
	// the caller holds.
	static func elements(_ runtime: inout Runtime, _ value: Value, _ action: String) throws(Raise) -> Value {
		try runtime.refuseLazy(value, action)
		let list = try ListOrdering.elements(&runtime, value)
		return runtime.heap.keep(list)
	}

	// The bytes the elements of a rooted list are. The first that is none
	// is thrown, not handed out as a failure.
	static func bytes(
		_ runtime: inout Runtime, ofElementsOf list: Value, elementAction: String, type: TypeID
	) throws(Raise) -> [Int64] {
		var result: [Int64] = []
		var index = 0
		while index < runtime.heap.listCount(list.ref) {
			let element = runtime.listValue(list.ref, index)
			guard let byte = BufferForms.byte(&runtime, of: element) else {
				throw try BufferForms.typeFailure(
					&runtime, "\(elementAction) element #\(index) to \(runtime.types.name(of: type))", got: element)
			}
			result.append(byte)
			index += 1
		}
		return result
	}

	// A new buffer; not rooted.
	static func makeBuffer(_ runtime: inout Runtime, _ type: TypeID, _ bytes: [Int64]) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let buffer = runtime.heap.keep(runtime.makeEmptyList(type: type, capacity: bytes.count))
		for byte in bytes {
			runtime.listPush(buffer, .int(byte))
		}
		return buffer
	}

	// Gives a rooted buffer other bytes. The slots past the new end are
	// emptied: they would come back as bytes when the buffer grows.
	static func replace(_ runtime: inout Runtime, _ buffer: Value, with bytes: [Int64]) {
		let storage = runtime.heap.field(buffer.ref, ListLayout.storage)
		if storage.isObject {
			var index = 0
			let count = runtime.heap.listCount(buffer.ref)
			while index < count {
				runtime.heap.setField(storage.ref, index, .absent)
				index += 1
			}
		}
		runtime.heap.setField(buffer.ref, ListLayout.count, .int(0))
		for byte in bytes {
			runtime.listPush(buffer, .int(byte))
		}
	}
}
