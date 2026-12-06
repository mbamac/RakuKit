// Where the source of a module comes from.
//
// The compiler never touches a disk. Whoever compiles a program hands it
// two things: the modules shipped with the library, by name, and a way to
// read a file by its path. Which paths are asked for is decided here, from
// the directories the runtime keeps (`Runtime.librarySearchPath`) and the
// name in the `use` statement; a test answers both questions from tables.

import RakuKitCore

/// The two places modules come from: directories, through a function that
/// reads one file, and the modules shipped with the library.
public struct ModuleSources {
	/// The modules shipped with the library, by the name a `use` statement
	/// gives; asked after every directory.
	public var bundled: ModuleProvider?
	/// Reads the text of the file at an absolute path; `nil` when there is
	/// no such file. Asked only for paths below the directories modules
	/// are looked for in.
	public var readFile: ((_ path: String) -> String?)?

	/// Describes where modules come from; without arguments, nowhere.
	public init(bundled: ModuleProvider? = nil, readFile: ((_ path: String) -> String?)? = nil) {
		self.bundled = bundled
		self.readFile = readFile
	}

	/// The extensions of module files, in the order they are tried.
	public static let extensions = ["rakumod", "pm6", "pm"]

	/// What stands for the modules shipped with the library in the list of
	/// places a module was looked for in.
	public static let bundledPlace = "the modules shipped with RakuKit"

	/// The parts of a name between its `::`; a name that starts or ends
	/// with the separator, or has a single colon, has an empty part or a
	/// part with a colon in it.
	public static func parts(of name: String) -> [String] {
		var parts: [String] = []
		var current = ""
		let scalars = Array(name.unicodeScalars)
		var index = 0
		while index < scalars.count {
			if scalars[index] == ":" && index + 1 < scalars.count && scalars[index + 1] == ":" {
				parts.append(current)
				current = ""
				index += 2
				continue
			}
			current.unicodeScalars.append(scalars[index])
			index += 1
		}
		parts.append(current)
		return parts
	}

	/// Tells whether a name is one a module can have: identifiers joined
	/// by `::`. Nothing else is ever made part of a path.
	public static func isModuleName(_ name: String) -> Bool {
		for part in parts(of: name) {
			if part.isEmpty || part == "-" {
				return false
			}
			for scalar in part.unicodeScalars {
				let isPlain = scalar == "-" || scalar == "'" || scalar == "_" || scalar.properties.isAlphabetic
					|| scalar.properties.numericType != nil
				if !isPlain {
					return false
				}
			}
		}
		return true
	}

	/// A path without `.` and `..` parts and without doubled or trailing
	/// separators; a `..` that would climb above the root is dropped.
	public static func normalized(_ path: String) -> String {
		var parts: [Substring] = []
		for part in path.split(separator: "/", omittingEmptySubsequences: true) {
			if part == "." {
				continue
			}
			if part == ".." {
				if !parts.isEmpty {
					parts.removeLast()
				}
				continue
			}
			parts.append(part)
		}
		let joined = parts.joined(separator: "/")
		return path.hasPrefix("/") ? "/" + joined : (joined.isEmpty ? "." : joined)
	}

	// The modules a directory with a description (`META6.json`) says it
	// has: the members of the object under `provides` at the top of the
	// description whose values are strings, each a name with the path of
	// its file. No such object means no modules. `nil` for a description
	// that is not well-formed JSON.
	static func providedFiles(in description: String) -> [String: String]? {
		var reader = JSONReader(description)
		guard let document = reader.readDocument() else {
			return nil
		}
		var files: [String: String] = [:]
		guard case .object(let members) = document else {
			return files
		}
		for member in members where member.key == "provides" {
			guard case .object(let provided) = member.value else {
				continue
			}
			for entry in provided {
				if case .string(let path) = entry.value {
					files[entry.key] = path
				}
			}
		}
		return files
	}

	/// What a search for a module came to.
	public struct Search {
		/// The source, when the module was found.
		public var source: ModuleSource?
		/// The places looked in, in order, for the message of a module
		/// that is nowhere.
		public var searched: [String]
		/// What went wrong in a directory that claims the module, or
		/// whose description cannot be read; the search ended there. `nil`
		/// when nothing did.
		public var failure: String?
	}

	/// Looks for a module.
	///
	/// Every directory is one of two kinds. A directory with a
	/// description (`META6.json`) has exactly the modules the description
	/// lists under `provides`, each in the file named there, and nothing
	/// else: a file that happens to lie where the name points is not
	/// looked at. A directory without a description has `Foo/Bar.rakumod`
	/// for `Foo::Bar`, with each extension of ``extensions`` in turn. A
	/// directory that does not have the module passes the question on to
	/// the next one; after the directories come the modules shipped with
	/// the library.
	///
	/// A description that is not well-formed, and one that names a file
	/// for the module which is not there, end the search with a failure.
	///
	/// - Parameters:
	///   - name: The name in the `use` statement.
	///   - directories: Absolute paths, in the order they are asked.
	public func search(_ name: String, in directories: [String]) -> Search {
		var result = Search(source: nil, searched: [], failure: nil)
		guard ModuleSources.isModuleName(name) else {
			return result
		}
		let relative = ModuleSources.parts(of: name).joined(separator: "/")
		if let readFile {
			for directory in directories {
				result.searched.append(directory)
				let base = directory.hasSuffix("/") ? directory : directory + "/"
				if let description = readFile(base + "META6.json") {
					guard let files = ModuleSources.providedFiles(in: description) else {
						result.failure = "Invalid JSON in \(base)META6.json"
						return result
					}
					guard let file = files[name] else {
						continue
					}
					// Only a relative path that stays inside the directory
					// is ever read.
					let staysInside = !file.isEmpty && !file.hasPrefix("/") && !file.split(separator: "/").contains("..")
					guard staysInside, let text = readFile(base + file) else {
						result.failure = "Could not open \(base + file). Failed to stat file: no such file or directory"
						return result
					}
					result.source = ModuleSource(text: text, name: base + file)
					return result
				}
				for suffix in ModuleSources.extensions {
					let path = base + relative + "." + suffix
					if let text = readFile(path) {
						result.source = ModuleSource(text: text, name: path)
						return result
					}
				}
			}
		}
		if let bundled {
			result.searched.append(ModuleSources.bundledPlace)
			result.source = bundled(name)
		}
		return result
	}

	/// Looks for a module like ``search(_:in:)`` and tells only whether
	/// it was found and where it was looked for.
	///
	/// - Parameters:
	///   - name: The name in the `use` statement.
	///   - directories: Absolute paths, in the order they are asked.
	/// - Returns: The source, when found, and the places looked in, in
	///   order, for the message of a module that is nowhere.
	public func locate(_ name: String, in directories: [String]) -> (source: ModuleSource?, searched: [String]) {
		let result = search(name, in: directories)
		return (result.source, result.searched)
	}
}

// A value of a JSON text, as far as a description of modules is read: the
// members of objects with their names, strings, and everything else as
// something that is there.
indirect enum JSONValue {
	case object([(key: String, value: JSONValue)])
	case array([JSONValue])
	case string(String)
	case other
}

// Reads a JSON text. Every method that reads something returns nil when
// the text is not well-formed where it stands.
struct JSONReader {
	// How deep objects and arrays may be nested.
	static let maximumDepth = 64

	let scalars: [Unicode.Scalar]
	var index = 0

	init(_ text: String) {
		scalars = Array(text.unicodeScalars)
	}

	mutating func skipSpace() {
		while index < scalars.count {
			let scalar = scalars[index]
			guard scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r" else {
				return
			}
			index += 1
		}
	}

	// One value from the first character to the last, with nothing but
	// space around it.
	mutating func readDocument() -> JSONValue? {
		guard let value = readValue(depth: 0) else {
			return nil
		}
		skipSpace()
		return index == scalars.count ? value : nil
	}

	mutating func readValue(depth: Int) -> JSONValue? {
		skipSpace()
		guard index < scalars.count, depth <= JSONReader.maximumDepth else {
			return nil
		}
		switch scalars[index] {
		case "{":
			return readObject(depth: depth)
		case "[":
			return readArray(depth: depth)
		case "\"":
			guard let text = readString() else {
				return nil
			}
			return .string(text)
		default:
			return readWord() ? .other : nil
		}
	}

	mutating func readObject(depth: Int) -> JSONValue? {
		index += 1
		var members: [(key: String, value: JSONValue)] = []
		skipSpace()
		if index < scalars.count, scalars[index] == "}" {
			index += 1
			return .object(members)
		}
		while true {
			skipSpace()
			guard index < scalars.count, scalars[index] == "\"", let key = readString() else {
				return nil
			}
			skipSpace()
			guard index < scalars.count, scalars[index] == ":" else {
				return nil
			}
			index += 1
			guard let value = readValue(depth: depth + 1) else {
				return nil
			}
			members.append((key: key, value: value))
			skipSpace()
			guard index < scalars.count else {
				return nil
			}
			if scalars[index] == "," {
				index += 1
				continue
			}
			guard scalars[index] == "}" else {
				return nil
			}
			index += 1
			return .object(members)
		}
	}

	mutating func readArray(depth: Int) -> JSONValue? {
		index += 1
		var elements: [JSONValue] = []
		skipSpace()
		if index < scalars.count, scalars[index] == "]" {
			index += 1
			return .array(elements)
		}
		while true {
			guard let value = readValue(depth: depth + 1) else {
				return nil
			}
			elements.append(value)
			skipSpace()
			guard index < scalars.count else {
				return nil
			}
			if scalars[index] == "," {
				index += 1
				continue
			}
			guard scalars[index] == "]" else {
				return nil
			}
			index += 1
			return .array(elements)
		}
	}

	// A string, from its opening quote to its closing one.
	mutating func readString() -> String? {
		index += 1
		var text = String.UnicodeScalarView()
		while index < scalars.count {
			let scalar = scalars[index]
			index += 1
			if scalar == "\"" {
				return String(text)
			}
			guard scalar == "\\" else {
				// A control character has to be written as an escape.
				guard scalar.value >= 0x20 else {
					return nil
				}
				text.append(scalar)
				continue
			}
			guard index < scalars.count else {
				return nil
			}
			let escape = scalars[index]
			index += 1
			switch escape {
			case "\"", "\\", "/":
				text.append(escape)
			case "b":
				text.append("\u{08}")
			case "f":
				text.append("\u{0C}")
			case "n":
				text.append("\n")
			case "r":
				text.append("\r")
			case "t":
				text.append("\t")
			case "u":
				guard var code = readHexQuad() else {
					return nil
				}
				if code >= 0xD800 && code <= 0xDBFF, index + 1 < scalars.count, scalars[index] == "\\", scalars[index + 1] == "u" {
					// The two halves of a character beyond the first plane.
					let saved = index
					index += 2
					if let low = readHexQuad(), low >= 0xDC00 && low <= 0xDFFF {
						code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
					} else {
						index = saved
					}
				}
				text.append(Unicode.Scalar(code) ?? "\u{FFFD}")
			default:
				return nil
			}
		}
		return nil
	}

	mutating func readHexQuad() -> UInt32? {
		guard index + 4 <= scalars.count else {
			return nil
		}
		var code: UInt32 = 0
		for offset in 0..<4 {
			guard let digit = Character(scalars[index + offset]).hexDigitValue else {
				return nil
			}
			code = code * 16 + UInt32(digit)
		}
		index += 4
		return code
	}

	// A number or one of the words `true`, `false` and `null`: what is
	// read is only that it is one of them.
	mutating func readWord() -> Bool {
		let start = index
		while index < scalars.count {
			let scalar = scalars[index]
			let isPart = scalar == "-" || scalar == "+" || scalar == "." || (scalar.value < 0x80 && (scalar.properties.isAlphabetic || scalar.properties.numericType != nil))
			guard isPart else {
				break
			}
			index += 1
		}
		var word = String.UnicodeScalarView()
		word.append(contentsOf: scalars[start..<index])
		let text = String(word)
		if text == "true" || text == "false" || text == "null" {
			return true
		}
		// A number: an optional sign, digits, and what `Double` reads of
		// a fraction and an exponent. A leading zero or a bare point is
		// not one.
		guard let first = text.unicodeScalars.first(where: { $0 != "-" }), first.properties.numericType != nil else {
			return false
		}
		if text.hasPrefix("+") || text.hasSuffix(".") {
			return false
		}
		let digits = text.hasPrefix("-") ? String(text.dropFirst()) : text
		if digits.count > 1 && digits.hasPrefix("0") && !digits.hasPrefix("0.") && !digits.hasPrefix("0e") && !digits.hasPrefix("0E") {
			return false
		}
		return Double(text) != nil
	}
}
