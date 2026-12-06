// Reading a file whole: `slurp`; and the routines that read the standard
// input of the program when they are given nothing to read: `slurp()`,
// `lines()` and `get()`.

import Foundation
import RakuKitCore

enum FileInput {
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("slurp", slurp)
		runtime.registerRoutine("lines", linesRoutine)
		runtime.registerRoutine("get", getRoutine)
	}

	// Calls a method of `$*IN`, the handle of the standard input as the
	// program sees it (a dynamic declaration of its own included), with
	// the named arguments of the call. The standard input needs no
	// permission: the host feeds it.
	static func standardInput(_ runtime: inout Runtime, _ method: String, _ arguments: Arguments) throws(Raise) -> Value {
		let named = namedArguments(runtime, arguments)
		let symbol = runtime.symbols.intern(method)
		// The variable is a container of a package variable: rooted.
		let handle = try ProcessVariables.lookup(&runtime, "$*IN")
		return try runtime.callMethod(symbol, on: handle, [], named: named)
	}

	// The arguments a call passed by name, to be handed on; their values
	// are rooted by the call.
	static func namedArguments(_ runtime: borrowing Runtime, _ arguments: Arguments) -> [(name: String, value: Value)] {
		var named: [(name: String, value: Value)] = []
		var index = 0
		while index < runtime.namedArgumentCount(of: arguments) {
			let name = runtime.namedArgumentName(at: index, of: arguments)
			let value = runtime.namedArgumentValue(at: index, of: arguments)
			named.append((name: name, value: value))
			index += 1
		}
		return named
	}

	// `lines(SOURCE, LIMIT, :chomp, :count)`: the `.lines` of the source,
	// with the other arguments. Without a source, the lines of the
	// standard input.
	static func linesRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 0 {
			return try standardInput(&runtime, "lines", arguments)
		}
		var rest: [Value] = []
		var index = 1
		while index < arguments.count {
			rest.append(arguments[index])
			index += 1
		}
		let named = namedArguments(runtime, arguments)
		let symbol = runtime.symbols.intern("lines")
		return try runtime.callMethod(symbol, on: arguments[0], rest, named: named)
	}

	// `get(HANDLE)`: the next line of the handle; without one, of the
	// standard input. `Nil` at the end.
	static func getRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 0 {
			return try standardInput(&runtime, "get", arguments)
		}
		let handle = runtime.heap.decont(arguments[0])
		guard arguments.count == 1, FileHandles.isHandle(runtime, handle) else {
			var shown: [String] = []
			var index = 0
			while index < arguments.count {
				shown.append(runtime.typeName(of: arguments[index]))
				index += 1
			}
			throw runtime.raise(.multiNoMatch, "Cannot resolve caller get(\(shown.joined(separator: ", "))); none of these signatures matches:\n    (IO::Handle:D $fh = Code.new)")
		}
		let symbol = runtime.symbols.intern("get")
		return try runtime.callMethod(symbol, on: handle)
	}

	// `slurp PATH`: the content of a file as one string. A line end of
	// `\r\n` becomes `\n`, a byte order mark in front is dropped, and the
	// text is composed. A path that is not absolute is taken from the
	// working directory of the program, `$*CWD`. Failures are thrown at
	// once. `slurp HANDLE` reads what is left of an open handle, and
	// `slurp()` what is left of the standard input.
	static func slurp(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 0 {
			return try standardInput(&runtime, "slurp", arguments)
		}
		try runtime.requireSystemAccess("slurp")
		try Support.expect(1, arguments, "slurp", &runtime)
		let argument = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, argument) {
			throw runtime.raise(.multiNoMatch, "Cannot resolve caller slurp(\(runtime.typeName(of: argument))); none of these signatures matches:\n    (IO::Handle:D $fh: :$close, *%_)\n    (IO::Path:D $path: :$bin, :$enc, *%_)\n    ($path = $*ARGFILES, :$bin, :$enc, *%_)")
		}
		if FileHandles.isHandle(runtime, argument) {
			let closing = try runtime.namedFlag("close", of: arguments)
			return try FileHandles.slurpHandle(&runtime, argument, closing: closing)
		}
		let path = try Paths.resolve(&runtime, argument)
		return try read(&runtime, path)
	}

	// The content of a file by its absolute path, as `slurp` gives it.
	static func read(_ runtime: inout Runtime, _ absolute: String) throws(Raise) -> Value {
		var info = stat()
		if stat(absolute, &info) != 0 {
			throw runtime.raise(.adHoc, "Failed to open file \(absolute): \(String(cString: strerror(errno)))")
		}
		if info.st_mode & S_IFMT == S_IFDIR {
			throw runtime.raise(.adHoc, "Tried to open directory \(absolute)")
		}
		guard let data = FileManager.default.contents(atPath: absolute) else {
			throw runtime.raise(.adHoc, "Failed to open file \(absolute): \(String(cString: strerror(errno)))")
		}
		return runtime.heap.makeStr(try decode(&runtime, [UInt8](data)))
	}

	// The text of the bytes of a file: the byte order mark in front is
	// dropped, so is the carriage return of every `\r\n`, and the text is
	// composed. Bytes that are not UTF-8 are an error.
	static func decode(_ runtime: inout Runtime, _ data: [UInt8]) throws(Raise) -> String {
		var bytes = data
		if bytes.count >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF {
			bytes.removeFirst(3)
		}
		var kept: [UInt8] = []
		kept.reserveCapacity(bytes.count)
		for (index, byte) in bytes.enumerated() {
			if byte == 0x0D && index + 1 < bytes.count && bytes[index + 1] == 0x0A {
				continue
			}
			kept.append(byte)
		}
		if let message = malformation(kept) {
			throw runtime.raise(.adHoc, message)
		}
		return String(decoding: kept, as: UTF8.self).precomposedStringWithCanonicalMapping
	}

	// The message for the first byte that is not valid UTF-8, with the
	// line and column of the text before it; nil when there is none.
	static func malformation(_ bytes: [UInt8]) -> String? {
		var decoder = UTF8()
		var iterator = bytes.makeIterator()
		var consumed = 0
		var line = 1
		var column = 1
		while true {
			switch decoder.decode(&iterator) {
			case .scalarValue(let scalar):
				consumed += UTF8.width(scalar)
				if scalar == "\n" {
					line += 1
					column = 1
				} else {
					column += 1
				}
			case .emptyInput:
				return nil
			case .error:
				let lead = bytes[consumed]
				let needed = lead >= 0xF0 ? 4 : (lead >= 0xE0 ? 3 : (lead >= 0xC2 ? 2 : 1))
				if needed > 1 && lead < 0xF5 && consumed + needed > bytes.count {
					return "Malformed termination of UTF-8 string"
				}
				let hex = String(lead, radix: 16)
				return "Malformed UTF-8 near byte \(hex.count == 1 ? "0" + hex : hex) at line \(line) col \(column)"
			}
		}
	}
}
