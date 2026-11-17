// Reading a file whole: `slurp`.

import Foundation
import RakuKitCore

enum FileInput {
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("slurp", slurp)
	}

	// `slurp PATH`: the content of a file as one string. A line end of
	// `\r\n` becomes `\n`, a byte order mark in front is dropped, and the
	// text is composed. A path that is not absolute is taken from the
	// working directory of the process. Failures are thrown at once.
	static func slurp(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "slurp", &runtime)
		let argument = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, argument) {
			throw runtime.raise(.multiNoMatch, "Cannot resolve caller slurp(\(runtime.typeName(of: argument))); none of these signatures matches:\n    (IO::Handle:D $fh: :$close, *%_)\n    (IO::Path:D $path: :$bin, :$enc, *%_)\n    ($path = $*ARGFILES, :$bin, :$enc, *%_)")
		}
		let path = try runtime.stringify(argument)
		if path.isEmpty {
			throw runtime.raise(.adHoc, "Must specify a non-empty string as a path")
		}
		let absolute = path.hasPrefix("/") ? path : FileManager.default.currentDirectoryPath + "/" + path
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
		var bytes = [UInt8](data)
		// Drop the byte order mark, and the carriage return of every
		// `\r\n`.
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
		let text = String(decoding: kept, as: UTF8.self)
		return runtime.heap.makeStr(text.precomposedStringWithCanonicalMapping)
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
