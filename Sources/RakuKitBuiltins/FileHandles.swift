// Handles: the types `IO::Handle` and `IO::Pipe`, the routines `open` and
// `close`, and the handles of the program's standard streams (`$*IN`,
// `$*OUT`, `$*ERR`).
//
// A handle is a row of fields in the heap: what it reads from or writes
// to, and the text read and not given out yet. Four kinds of source and
// sink stand behind one set of methods:
//
// - a file, by its descriptor;
// - a text held whole, which is what a pipe of a finished process is;
// - the standard input of the program, asked of the runtime piece by
//   piece (`Runtime.readInput`);
// - the standard output and standard error of the program, written
//   through the runtime (`Runtime.write`).
//
// The streams of the program need no permission; opening a file does.
// A file read through a handle is read whole the first time something is
// asked of it.

import Foundation
import RakuKitCore

extension ExceptionName {
	static let ioClosed = ExceptionName("X::IO::Closed")
}

// The fields of an `IO::Handle`.
enum HandleLayout {
	// The `IO::Path` of a file, or the name of a stream as a `Str`.
	static let path = 0
	// The descriptor of a file, an `Int`; -1 for every other kind.
	static let descriptor = 1
	// What stands behind the handle, an `Int`: see `FileHandles.Kind`.
	static let kind = 2
	// The text read and not given out yet, a `Str`.
	static let buffer = 3
	// Whether the source has nothing more to give, a `Bool`.
	static let finished = 4
	// Whether the handle is open, a `Bool`.
	static let isOpen = 5
	// Whether lines are given without their line end, a `Bool`.
	static let chomps = 6
	static let fieldCount = 7
}

enum FileHandles {
	static let handleTypeName = "IO::Handle"
	static let pipeTypeName = "IO::Pipe"

	enum Kind: Int64 {
		case file = 0
		case text = 1
		case input = 2
		case output = 3
		case errorOutput = 4
	}

	// How a file is opened.
	enum Mode {
		case read
		case write
		case append
		case exclusive
		case readWrite

		var flags: Int32 {
			switch self {
			case .read:
				return O_RDONLY
			case .write:
				return O_WRONLY | O_CREAT | O_TRUNC
			case .append:
				return O_WRONLY | O_CREAT | O_APPEND
			case .exclusive:
				return O_WRONLY | O_CREAT | O_EXCL
			case .readWrite:
				return O_RDWR | O_CREAT
			}
		}
	}

	static func install(into runtime: inout Runtime) {
		let handle = Paths.define(&runtime, handleTypeName, parents: [.any])
		Paths.define(&runtime, pipeTypeName, parents: [handle])
		runtime.defineExceptionType(.ioClosed)
		runtime.registerRoutine("open", openRoutine)
		runtime.registerRoutine("close", closeRoutine)
		if let path = runtime.findType(named: Paths.typeName) {
			runtime.addMethod("open", to: path, pathOpen)
			runtime.addMethod("lines", to: path, pathLines)
		}
		runtime.addMethod("print", to: handle, handlePrint)
		runtime.addMethod("say", to: handle, handleSay)
		runtime.addMethod("put", to: handle, handlePut)
		runtime.addMethod("get", to: handle, handleGet)
		runtime.addMethod("lines", to: handle, handleLines)
		runtime.addMethod("slurp", to: handle, handleSlurp)
		runtime.addMethod("close", to: handle, handleClose)
		runtime.addMethod("eof", to: handle, handleEnd)
		runtime.addMethod("opened", to: handle, handleOpened)
		runtime.addMethod("flush", to: handle, handleFlush)
		runtime.addMethod("path", to: handle, handlePath)
		runtime.addMethod("IO", to: handle, handlePath)
		runtime.addMethod("native-descriptor", to: handle, handleDescriptor)
		runtime.addMethod("gist", to: handle, handleGist)
		runtime.addMethod("Str", to: handle, handleStr)
	}

	// MARK: Making handles

	static func isHandle(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		guard value.isObject, !runtime.heap.header(of: value.ref).isTypeObject,
			let type = runtime.findType(named: handleTypeName)
		else {
			return false
		}
		return runtime.types.isSubtype(runtime.heap.typeID(of: value), of: type)
	}

	// Makes a handle; `path` and `text` need not be rooted.
	static func make(
		_ runtime: inout Runtime,
		typeName: String = handleTypeName,
		kind: Kind,
		path: Value,
		descriptor: Int32 = -1,
		text: String = "",
		finished: Bool = false,
		chomps: Bool = true
	) -> Value {
		guard let type = runtime.findType(named: typeName) else {
			return runtime.nilValue
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(path)
		let buffer = runtime.heap.keep(runtime.heap.makeStr(text))
		let object = runtime.heap.allocate(type: type, fieldCount: HandleLayout.fieldCount)
		runtime.heap.setField(object, HandleLayout.path, path)
		runtime.heap.setField(object, HandleLayout.descriptor, .int(Int64(descriptor)))
		runtime.heap.setField(object, HandleLayout.kind, .int(kind.rawValue))
		runtime.heap.setField(object, HandleLayout.buffer, buffer)
		runtime.heap.setField(object, HandleLayout.finished, .bool(finished))
		runtime.heap.setField(object, HandleLayout.isOpen, .bool(true))
		runtime.heap.setField(object, HandleLayout.chomps, .bool(chomps))
		return .object(object)
	}

	/// A handle of one of the standard streams of the program.
	///
	/// - Parameters:
	///   - kind: ``Kind/input``, ``Kind/output`` or ``Kind/errorOutput``.
	///   - name: The name of the stream, `<STDIN>` and so on.
	/// - Returns: The handle; not rooted.
	static func makeStream(_ runtime: inout Runtime, _ kind: Kind, name: String) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let path = runtime.heap.keep(runtime.heap.makeStr(name))
		return make(&runtime, kind: kind, path: path)
	}

	/// A pipe that gives a text held whole: what a process wrote.
	static func makePipe(_ runtime: inout Runtime, text: String, chomps: Bool) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let path = runtime.heap.keep(runtime.heap.makeStr(""))
		return make(&runtime, typeName: pipeTypeName, kind: .text, path: path, text: text, finished: true, chomps: chomps)
	}

	/// Opens a file by its absolute path and gives its descriptor.
	///
	/// - Parameters:
	///   - path: The absolute path.
	///   - mode: How it is opened.
	///   - shown: The path as the program gave it, for the message about a
	///     directory.
	/// - Throws: ``Raise`` made a `Failure` (`asFailure`), so a routine
	///   that gives its failures that way just lets it through.
	static func openDescriptor(_ runtime: inout Runtime, _ path: String, _ mode: Mode, shown: String) throws(Raise) -> Int32 {
		if Paths.isDirectory(path) {
			throw runtime.asFailure(runtime.raise(
				.ioDirectory,
				"'\(shown)' is a directory, cannot do '.open' on a directory",
				fields: [FaultField("path", .string(shown)), FaultField("trying", .string("open"))]
			))
		}
		let descriptor = open(path, mode.flags | O_CLOEXEC, 0o666)
		if descriptor < 0 {
			throw runtime.asFailure(runtime.raise(.adHoc, "Failed to open file \(path): \(String(cString: strerror(errno)))"))
		}
		return descriptor
	}

	/// Writes the whole text to a descriptor; `false` when that fails.
	static func writeAll(_ descriptor: Int32, _ text: String) -> Bool {
		var bytes = Array(text.utf8)
		var offset = 0
		while offset < bytes.count {
			let written = bytes.withUnsafeMutableBytes { buffer in
				write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
			}
			if written < 0 {
				if errno == EINTR {
					continue
				}
				return false
			}
			offset += written
		}
		return true
	}

	// Reads everything left behind a descriptor.
	static func readAll(_ descriptor: Int32) -> [UInt8]? {
		var bytes: [UInt8] = []
		var chunk = [UInt8](repeating: 0, count: 65536)
		while true {
			let count = chunk.withUnsafeMutableBytes { buffer in
				read(descriptor, buffer.baseAddress!, buffer.count)
			}
			if count < 0 {
				if errno == EINTR {
					continue
				}
				return nil
			}
			if count == 0 {
				return bytes
			}
			bytes.append(contentsOf: chunk[0..<count])
		}
	}

	// MARK: The state of a handle

	// The invocant of a method of a handle, which has to be open.
	static func openHandle(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isHandle(runtime, value) else {
			throw Support.typeObjectInvocant(&runtime, method, handleTypeName, value)
		}
		guard runtime.heap.field(value.ref, HandleLayout.isOpen).boolValue else {
			throw runtime.raise(.ioClosed, "Cannot do '\(method)' on a closed handle", fields: [FaultField("trying", .string(method))])
		}
		return value
	}

	static func kind(_ runtime: borrowing Runtime, _ handle: Value) -> Kind {
		Kind(rawValue: runtime.heap.field(handle.ref, HandleLayout.kind).intValue) ?? .text
	}

	static func descriptor(_ runtime: borrowing Runtime, _ handle: Value) -> Int32 {
		Int32(truncatingIfNeeded: runtime.heap.field(handle.ref, HandleLayout.descriptor).intValue)
	}

	static func buffer(_ runtime: borrowing Runtime, _ handle: Value) -> String {
		runtime.heap.string(of: runtime.heap.field(handle.ref, HandleLayout.buffer))
	}

	// Replaces the text read and not given out; the handle is rooted.
	static func setBuffer(_ runtime: inout Runtime, _ handle: Value, _ text: String) {
		let buffer = runtime.heap.makeStr(text)
		runtime.heap.setField(handle.ref, HandleLayout.buffer, buffer)
	}

	static func isFinished(_ runtime: borrowing Runtime, _ handle: Value) -> Bool {
		runtime.heap.field(handle.ref, HandleLayout.finished).boolValue
	}

	// Reads more into the buffer. A file and a text give everything at
	// once; the standard input gives the next piece. Returns `false` when
	// nothing more came: the end of the input, for now.
	static func fill(_ runtime: inout Runtime, _ handle: Value) throws(Raise) -> Bool {
		if isFinished(runtime, handle) {
			return false
		}
		switch kind(runtime, handle) {
		case .file:
			guard let bytes = readAll(descriptor(runtime, handle)) else {
				throw runtime.raise(.adHoc, "Failed to read from filehandle: \(Paths.systemError(errno))")
			}
			let text = try FileInput.decode(&runtime, bytes)
			setBuffer(&runtime, handle, buffer(runtime, handle) + text)
			runtime.heap.setField(handle.ref, HandleLayout.finished, .bool(true))
			return !text.isEmpty
		case .input:
			guard let piece = runtime.readInput() else {
				return false
			}
			setBuffer(&runtime, handle, buffer(runtime, handle) + piece)
			return true
		case .text, .output, .errorOutput:
			runtime.heap.setField(handle.ref, HandleLayout.finished, .bool(true))
			return false
		}
	}

	// Everything the handle has left, read to its end.
	static func rest(_ runtime: inout Runtime, _ handle: Value) throws(Raise) -> String {
		while try fill(&runtime, handle) {
		}
		let text = buffer(runtime, handle)
		setBuffer(&runtime, handle, "")
		return text
	}

	// The next line, with or without its line end; nil at the end.
	static func nextLine(_ runtime: inout Runtime, _ handle: Value) throws(Raise) -> String? {
		while !buffer(runtime, handle).utf8.contains(0x0A) {
			if try !fill(&runtime, handle) {
				break
			}
		}
		let text = buffer(runtime, handle)
		if text.isEmpty {
			return nil
		}
		let chomps = runtime.heap.field(handle.ref, HandleLayout.chomps).boolValue
		let bytes = Array(text.utf8)
		guard let end = bytes.firstIndex(of: 0x0A) else {
			setBuffer(&runtime, handle, "")
			return text
		}
		setBuffer(&runtime, handle, String(decoding: bytes[(end + 1)...], as: UTF8.self))
		if !chomps {
			return String(decoding: bytes[...end], as: UTF8.self)
		}
		var stop = end
		if stop > 0 && bytes[stop - 1] == 0x0D {
			stop -= 1
		}
		return String(decoding: bytes[..<stop], as: UTF8.self)
	}

	// Writes text to what stands behind a handle.
	static func emit(_ runtime: inout Runtime, _ handle: Value, _ text: String) throws(Raise) {
		switch kind(runtime, handle) {
		case .output:
			runtime.write(text, to: .standardOutput)
		case .errorOutput:
			runtime.write(text, to: .standardError)
		case .file:
			if !writeAll(descriptor(runtime, handle), text) {
				throw runtime.raise(.adHoc, "Failed to write bytes to filehandle: \(Paths.systemError(errno))")
			}
		case .text, .input:
			throw runtime.raise(.adHoc, "Failed to write bytes to filehandle: bad file descriptor")
		}
	}

	// Closes a handle; closing a closed one does nothing.
	static func shut(_ runtime: inout Runtime, _ handle: Value) {
		guard runtime.heap.field(handle.ref, HandleLayout.isOpen).boolValue else {
			return
		}
		runtime.heap.setField(handle.ref, HandleLayout.isOpen, .bool(false))
		if kind(runtime, handle) == .file {
			close(descriptor(runtime, handle))
			runtime.heap.setField(handle.ref, HandleLayout.descriptor, .int(-1))
		}
	}

	// The lines of a text, without their line ends when `chomps`.
	static func lines(of text: String, chomps: Bool) -> [String] {
		var result: [String] = []
		let bytes = Array(text.utf8)
		var start = 0
		var index = 0
		while index < bytes.count {
			if bytes[index] == 0x0A {
				var stop = chomps ? index : index + 1
				if chomps && stop > start && bytes[stop - 1] == 0x0D {
					stop -= 1
				}
				result.append(String(decoding: bytes[start..<stop], as: UTF8.self))
				start = index + 1
			}
			index += 1
		}
		if start < bytes.count {
			result.append(String(decoding: bytes[start...], as: UTF8.self))
		}
		return result
	}

	static func makeStrList(_ runtime: inout Runtime, _ pieces: [String]) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: pieces.count))
		for piece in pieces {
			let text = runtime.heap.makeStr(piece)
			runtime.listPush(result, text)
		}
		return result
	}

	// The lines a handle or a path gives: a `Seq`, all of whose values are
	// there already (the file is read whole). The list is not rooted, and
	// `makeSeq(of:)` roots it before it allocates.
	static func makeStrSeq(_ runtime: inout Runtime, _ pieces: [String]) -> Value {
		let list = makeStrList(&runtime, pieces)
		return runtime.makeSeq(of: list)
	}

	/// What `slurp` gives for a handle: what it has left.
	static func slurpHandle(_ runtime: inout Runtime, _ handle: Value, closing: Bool) throws(Raise) -> Value {
		guard runtime.heap.field(handle.ref, HandleLayout.isOpen).boolValue else {
			throw runtime.raise(.ioClosed, "Cannot do 'slurp' on a closed handle", fields: [FaultField("trying", .string("slurp"))])
		}
		let text = try rest(&runtime, handle)
		if closing {
			shut(&runtime, handle)
		}
		return runtime.heap.makeStr(text)
	}

	// MARK: Routines

	// `open PATH, :r, :w, :a, :x, :rw, :chomp`: a handle of the file, or a
	// `Failure`.
	static func openRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard runtime.host.allowsSystemAccess else {
			throw runtime.asFailure(runtime.systemAccessDenied("open"))
		}
		guard arguments.count == 1 else {
			throw runtime.fail(.wrongArgumentCount, "open takes 1 argument, but got \(arguments.count)")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let path = runtime.heap.keep(try Paths.coerce(&runtime, arguments[0]))
		return try openFile(&runtime, path, arguments)
	}

	// `IO::Path.open(…)`: what `open` does with the path.
	static func pathOpen(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let path = try Paths.invocant(&runtime, arguments, "open")
		guard runtime.host.allowsSystemAccess else {
			throw runtime.asFailure(runtime.systemAccessDenied("open"))
		}
		return try openFile(&runtime, path, arguments)
	}

	// Opens the file of a rooted path with the adverbs of a call.
	static func openFile(_ runtime: inout Runtime, _ path: Value, _ arguments: Arguments) throws(Raise) -> Value {
		if try runtime.namedFlag("bin", of: arguments) {
			throw runtime.raise(.notYetImplemented, "Binary handles not yet implemented. Sorry.")
		}
		var mode = Mode.read
		if try runtime.namedFlag("x", "exclusive", of: arguments) {
			mode = .exclusive
		} else if try runtime.namedFlag("a", "append", of: arguments) {
			mode = .append
		} else if try runtime.namedFlag("w", of: arguments) {
			mode = .write
		} else if try runtime.namedFlag("rw", of: arguments) {
			mode = .readWrite
		}
		var chomps = true
		let chomp = runtime.namedArgument("chomp", of: arguments)
		if !chomp.isAbsent {
			chomps = try runtime.truth(of: runtime.heap.decont(chomp))
		}
		let shown = Paths.parts(runtime, path).path
		let descriptor = try openDescriptor(&runtime, Paths.absolute(runtime, path), mode, shown: shown)
		return make(&runtime, kind: .file, path: path, descriptor: descriptor, chomps: chomps)
	}

	// `close HANDLE`.
	static func closeRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1 else {
			throw runtime.fail(.wrongArgumentCount, "close takes 1 argument, but got \(arguments.count)")
		}
		let handle = runtime.heap.decont(arguments[0])
		guard isHandle(runtime, handle) else {
			throw runtime.raise(.multiNoMatch, "Cannot resolve caller close(\(runtime.typeName(of: handle))); none of these signatures matches:\n    (IO::Handle:D $fh)")
		}
		shut(&runtime, handle)
		return .bool(true)
	}

	// `IO::Path.lines`: the lines of the file.
	static func pathLines(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let path = try Paths.invocant(&runtime, arguments, "lines")
		try runtime.requireSystemAccess("lines")
		let absolute = Paths.absolute(runtime, path)
		let content = try FileInput.read(&runtime, absolute)
		let text = runtime.heap.string(of: content)
		return makeStrSeq(&runtime, lines(of: text, chomps: true))
	}

	// MARK: Methods

	static func handlePrint(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let handle = try openHandle(&runtime, arguments, "print")
		var text = ""
		var index = 1
		while index < arguments.count {
			text += try Support.writtenText(&runtime, arguments[index])
			index += 1
		}
		try emit(&runtime, handle, text)
		return .bool(true)
	}

	static func handlePut(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let handle = try openHandle(&runtime, arguments, "put")
		var text = ""
		var index = 1
		while index < arguments.count {
			text += try Support.writtenText(&runtime, arguments[index])
			index += 1
		}
		try emit(&runtime, handle, text + "\n")
		return .bool(true)
	}

	static func handleSay(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let handle = try openHandle(&runtime, arguments, "say")
		var text = ""
		var index = 1
		while index < arguments.count {
			text += try TextForms.gist(&runtime, arguments[index])
			index += 1
		}
		try emit(&runtime, handle, text + "\n")
		return .bool(true)
	}

	// `.get`: the next line; `Nil` at the end.
	static func handleGet(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let handle = try openHandle(&runtime, arguments, "get")
		guard let line = try nextLine(&runtime, handle) else {
			return runtime.nilValue
		}
		return runtime.heap.makeStr(line)
	}

	// `.lines`: the lines left.
	static func handleLines(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let handle = try openHandle(&runtime, arguments, "lines")
		let chomps = runtime.heap.field(handle.ref, HandleLayout.chomps).boolValue
		return makeStrSeq(&runtime, lines(of: try rest(&runtime, handle), chomps: chomps))
	}

	// `.slurp(:close)`: the text left.
	static func handleSlurp(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let handle = try openHandle(&runtime, arguments, "slurp")
		let closing = try runtime.namedFlag("close", of: arguments)
		return try slurpHandle(&runtime, handle, closing: closing)
	}

	static func handleClose(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isHandle(runtime, value) else {
			throw Support.typeObjectInvocant(&runtime, "close", handleTypeName, value)
		}
		shut(&runtime, value)
		return .bool(true)
	}

	// `.eof`: whether nothing is left to read.
	static func handleEnd(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let handle = try openHandle(&runtime, arguments, "eof")
		if !buffer(runtime, handle).isEmpty {
			return .bool(false)
		}
		if kind(runtime, handle) == .input {
			return .bool(try !fill(&runtime, handle))
		}
		_ = try fill(&runtime, handle)
		return .bool(buffer(runtime, handle).isEmpty)
	}

	static func handleOpened(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isHandle(runtime, value) else {
			return .bool(false)
		}
		return runtime.heap.field(value.ref, HandleLayout.isOpen)
	}

	static func handleFlush(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		_ = try openHandle(&runtime, arguments, "flush")
		return .bool(true)
	}

	static func handlePath(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isHandle(runtime, value) else {
			throw Support.typeObjectInvocant(&runtime, "path", handleTypeName, value)
		}
		return runtime.heap.field(value.ref, HandleLayout.path)
	}

	static func handleDescriptor(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let handle = try openHandle(&runtime, arguments, "native-descriptor")
		switch kind(runtime, handle) {
		case .file:
			return .int(Int64(descriptor(runtime, handle)))
		case .input:
			return .int(0)
		case .output:
			return .int(1)
		case .errorOutput:
			return .int(2)
		case .text:
			return .int(-1)
		}
	}

	// What stands behind a handle as its forms show it: the path of a
	// file, the name of a stream.
	static func describe(_ runtime: inout Runtime, _ handle: Value) throws(Raise) -> String {
		let path = runtime.heap.field(handle.ref, HandleLayout.path)
		if runtime.heap.isStr(path) {
			return "IO::Special.new(\(StringMethods.quoted(runtime.heap.string(of: path))))"
		}
		return try TextForms.gist(&runtime, path)
	}

	// `.gist`: `IO::Handle<"a.txt".IO>(opened)`.
	static func handleGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isHandle(runtime, value) else {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, value))
		}
		let state = runtime.heap.field(value.ref, HandleLayout.isOpen).boolValue ? "opened" : "closed"
		let shown = try describe(&runtime, value)
		return runtime.heap.makeStr("\(runtime.typeName(of: value))<\(shown)>(\(state))")
	}

	// `.Str`: the text of the path.
	static func handleStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isHandle(runtime, value) else {
			try Support.warnUndefinedString(&runtime, value)
			return runtime.heap.makeStr("")
		}
		let path = runtime.heap.field(value.ref, HandleLayout.path)
		return runtime.heap.makeStr(try runtime.stringify(path))
	}
}
