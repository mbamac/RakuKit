// Paths: the type `IO::Path`, the method `IO` that makes one, and the
// routines that act on a file by its path (`spurt`, `unlink`, `mkdir`,
// `rmdir`).
//
// A path is text and the working directory it is relative to, taken when
// the path is made: a path made before `chdir` still names the file it
// named. The working directory is that of the program, `$*CWD`; the one of
// the process is never read or changed. The arithmetic of paths follows
// the rules of Unix paths: separators are `/`, nothing is resolved against
// the file system unless a method says so.
//
// Every routine and method that touches the file system asks the runtime
// first (`requireSystemAccess`); one that gives its failures as a
// `Failure` gives the refusal that way too.

import Foundation
import RakuKitCore

extension ExceptionName {
	static let ioChdir = ExceptionName("X::IO::Chdir")
	static let ioDoesNotExist = ExceptionName("X::IO::DoesNotExist")
	static let ioDirectory = ExceptionName("X::IO::Directory")
	static let ioUnlink = ExceptionName("X::IO::Unlink")
	static let ioMkdir = ExceptionName("X::IO::Mkdir")
	static let ioRmdir = ExceptionName("X::IO::Rmdir")
	static let ioChmod = ExceptionName("X::IO::Chmod")
}

// The fields of an `IO::Path`.
enum PathLayout {
	// The path as it was given, a `Str`.
	static let path = 0
	// The working directory the path is relative to, an absolute path as
	// a `Str`.
	static let directory = 1
	static let fieldCount = 2
}

enum Paths {
	static let typeName = "IO::Path"

	static func install(into runtime: inout Runtime) {
		let type = define(&runtime, typeName, parents: [.cool])
		for name in [ExceptionName.ioChdir, .ioDoesNotExist, .ioDirectory, .ioUnlink, .ioMkdir, .ioRmdir, .ioChmod] {
			runtime.defineExceptionType(name)
		}
		runtime.addMethod("IO", to: .cool, coolIO)
		runtime.addMethod("new", to: type, pathNew)
		runtime.addMethod("IO", to: type, pathIO)
		runtime.addMethod("Str", to: type, pathStr)
		runtime.addMethod("path", to: type, pathStr)
		runtime.addMethod("gist", to: type, pathGist)
		runtime.addMethod("raku", to: type, pathRaku)
		runtime.addMethod("CWD", to: type, pathDirectory)
		runtime.addMethod("Numeric", to: type, pathNumeric)
		runtime.addMethod("absolute", to: type, pathAbsolute)
		runtime.addMethod("relative", to: type, pathRelative)
		runtime.addMethod("is-absolute", to: type, pathIsAbsolute)
		runtime.addMethod("is-relative", to: type, pathIsRelative)
		runtime.addMethod("basename", to: type, pathBasename)
		runtime.addMethod("dirname", to: type, pathDirname)
		runtime.addMethod("extension", to: type, pathExtension)
		runtime.addMethod("parent", to: type, pathParent)
		runtime.addMethod("child", to: type, pathChild)
		runtime.addMethod("add", to: type, pathAdd)
		runtime.addMethod("sibling", to: type, pathSibling)
		runtime.addMethod("cleanup", to: type, pathCleanup)
		runtime.addMethod("resolve", to: type, pathResolve)
		runtime.addMethod("e", to: type, pathExists)
		runtime.addMethod("f", to: type, pathIsFile)
		runtime.addMethod("d", to: type, pathIsDirectory)
		runtime.addMethod("l", to: type, pathIsLink)
		runtime.addMethod("r", to: type, pathIsReadable)
		runtime.addMethod("w", to: type, pathIsWritable)
		runtime.addMethod("x", to: type, pathIsExecutable)
		runtime.addMethod("rw", to: type, pathIsReadableWritable)
		runtime.addMethod("rwx", to: type, pathIsReadableWritableExecutable)
		runtime.addMethod("s", to: type, pathSize)
		runtime.addMethod("z", to: type, pathIsEmpty)
		runtime.addMethod("slurp", to: type, pathSlurp)
		runtime.addMethod("spurt", to: type, pathSpurt)
		runtime.addMethod("unlink", to: type, pathUnlink)
		runtime.addMethod("mkdir", to: type, pathMkdir)
		runtime.addMethod("rmdir", to: type, pathRmdir)
		runtime.addMethod("chdir", to: type, pathChdir)
		runtime.addMethod("ACCEPTS", to: type, pathAccepts)
		runtime.addMethod("chmod", to: type, pathChmod)
		runtime.registerRoutine("spurt", spurtRoutine)
		runtime.registerRoutine("unlink", unlinkRoutine)
		runtime.registerRoutine("mkdir", mkdirRoutine)
		runtime.registerRoutine("rmdir", rmdirRoutine)
	}

	@discardableResult
	static func define(_ runtime: inout Runtime, _ name: String, parents: [TypeID]) -> TypeID {
		guard let type = try? runtime.defineType(name: name, parents: parents) else {
			fatalError("RakuKit: the type \(name) cannot be defined")
		}
		return type
	}

	// MARK: Path text

	// The rules of Unix paths, on text alone.
	enum Text {
		// A path in its shortest spelling that names the same place
		// without looking at the file system: no doubled separators, no
		// `.` components, no separator at the end, no `..` right below
		// the root. Other `..` components stay: they may cross links.
		static func canonical(_ path: String) -> String {
			if path.isEmpty {
				return ""
			}
			var text = path
			while text.contains("//") {
				text = text.replacingOccurrences(of: "//", with: "/")
			}
			while text.contains("/./") {
				text = text.replacingOccurrences(of: "/./", with: "/")
			}
			if text.hasSuffix("/.") {
				text.removeLast()
			}
			if text.hasPrefix("./") && text.count > 2 {
				text.removeFirst(2)
			}
			if text.hasPrefix("/") {
				while text.hasPrefix("/../") {
					text.removeFirst(3)
				}
				if text == "/.." {
					text = "/"
				}
			}
			if text.count > 1 && text.hasSuffix("/") {
				text.removeLast()
			}
			return text
		}

		static func isAbsolute(_ path: String) -> Bool {
			path.hasPrefix("/")
		}

		// A path relative to a directory made absolute, in its canonical
		// spelling.
		static func absolute(_ path: String, from directory: String) -> String {
			canonical(isAbsolute(path) ? path : directory + "/" + path)
		}

		// A file name put after a directory, with one separator between
		// them; `.` in front of a name disappears.
		static func join(_ directory: String, _ file: String) -> String {
			if (directory == "/" && file == "/") || (directory == "." && !file.isEmpty) {
				return file
			}
			let separated = !directory.isEmpty && !file.isEmpty && !directory.hasSuffix("/") && !file.hasPrefix("/")
			return separated ? directory + "/" + file : directory + file
		}

		// Components joined, with the result canonical.
		static func joinDirectories(_ parts: [String]) -> String {
			canonical(parts.joined(separator: "/") + (parts.isEmpty ? "" : "/"))
		}

		// The directory part and the last component. A path without a
		// separator is in `.`; the root is its own last component.
		static func split(_ path: String) -> (directory: String, name: String) {
			var text = path
			while text.count > 1 && text.hasSuffix("/") {
				text.removeLast()
			}
			var directory: String
			var name: String
			if let slash = text.lastIndex(of: "/") {
				if slash == text.startIndex {
					directory = "/"
				} else {
					directory = String(text[..<slash])
				}
				name = String(text[text.index(after: slash)...])
			} else {
				directory = ""
				name = text
			}
			while directory.count > 1 && directory.hasSuffix("/") {
				directory.removeLast()
			}
			if !name.isEmpty {
				if directory.isEmpty {
					directory = "."
				}
			} else if directory == "/" {
				name = "/"
			}
			return (directory, name)
		}

		// The directory a path is in, one level up, still relative when
		// the path is.
		static func parent(_ path: String) -> String {
			let parts = split(path)
			if isAbsolute(path) {
				return join(parts.directory, "")
			}
			if parts.directory == "." && parts.name == "." {
				return join(".", "..")
			}
			let onlyUp = parts.directory.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { $0 == ".." }
			if parts.name == ".." && (parts.directory == "." || onlyUp) {
				return join(joinDirectories([parts.directory, ".."]), "..")
			}
			return join(parts.directory, "")
		}

		// A path from one absolute directory to an absolute path.
		static func relative(_ path: String, to base: String) -> String {
			let target = canonical(path).split(separator: "/").map(String.init)
			let from = canonical(base).split(separator: "/").map(String.init)
			var common = 0
			while common < target.count && common < from.count && target[common] == from[common] {
				common += 1
			}
			let up = Array(repeating: "..", count: from.count - common)
			let parts = up + target[common...]
			return parts.isEmpty ? "." : parts.joined(separator: "/")
		}
	}

	// MARK: Making and reading paths

	static func pathType(_ runtime: borrowing Runtime) -> TypeID? {
		runtime.findType(named: typeName)
	}

	/// Tells whether a value is an `IO::Path` that is not a type object.
	static func isPath(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		guard value.isObject, !runtime.heap.header(of: value.ref).isTypeObject, let type = pathType(runtime) else {
			return false
		}
		return runtime.types.isSubtype(runtime.heap.typeID(of: value), of: type)
	}

	/// Makes an `IO::Path`.
	///
	/// - Parameters:
	///   - path: The path as given.
	///   - directory: The absolute working directory it is relative to.
	/// - Returns: The path; not rooted.
	static func make(_ runtime: inout Runtime, path: String, directory: String) -> Value {
		guard let type = pathType(runtime) else {
			return runtime.nilValue
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let text = runtime.heap.keep(runtime.heap.makeStr(path))
		let base = runtime.heap.keep(runtime.heap.makeStr(directory))
		let object = runtime.heap.allocate(type: type, fieldCount: PathLayout.fieldCount)
		runtime.heap.setField(object, PathLayout.path, text)
		runtime.heap.setField(object, PathLayout.directory, base)
		return .object(object)
	}

	/// The text and the working directory of a path; a container is read.
	static func parts(_ runtime: borrowing Runtime, _ value: Value) -> (path: String, directory: String) {
		let object = runtime.heap.decont(value)
		let path = runtime.heap.field(object.ref, PathLayout.path)
		let directory = runtime.heap.field(object.ref, PathLayout.directory)
		return (runtime.heap.string(of: path), runtime.heap.string(of: directory))
	}

	/// The absolute path of a path, in its canonical spelling.
	static func absolute(_ runtime: borrowing Runtime, _ value: Value) -> String {
		let given = parts(runtime, value)
		return Text.absolute(given.path, from: given.directory)
	}

	/// The working directory of the program, `$*CWD`, as an absolute path.
	/// A program that stored text into the variable is taken at its word.
	static func workingDirectory(_ runtime: inout Runtime) throws(Raise) -> String {
		let variable = runtime.heap.decont(try ProcessVariables.lookup(&runtime, "$*CWD"))
		if isPath(runtime, variable) {
			return absolute(runtime, variable)
		}
		if runtime.heap.isDefined(variable) {
			let text = try runtime.stringify(variable)
			return Text.absolute(text, from: runtime.host.workingDirectory)
		}
		return runtime.host.workingDirectory
	}

	/// What a routine that takes a path gets: an `IO::Path` as it is,
	/// anything else as the text of a path relative to `$*CWD`.
	///
	/// - Throws: ``Raise`` for an empty path.
	/// - Returns: The path; not rooted.
	static func coerce(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> Value {
		let content = runtime.heap.decont(value)
		if isPath(runtime, content) {
			return content
		}
		let text = try runtime.stringify(content)
		if text.isEmpty {
			throw runtime.raise(.adHoc, "Must specify a non-empty string as a path")
		}
		let directory = try workingDirectory(&runtime)
		return make(&runtime, path: text, directory: directory)
	}

	/// The absolute path a routine that takes a path acts on.
	static func resolve(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> String {
		let content = runtime.heap.decont(value)
		if isPath(runtime, content) {
			return absolute(runtime, content)
		}
		let text = try runtime.stringify(content)
		if text.isEmpty {
			throw runtime.raise(.adHoc, "Must specify a non-empty string as a path")
		}
		return Text.absolute(text, from: try workingDirectory(&runtime))
	}

	// The invocant of a method of `IO::Path`, which has to be an instance.
	static func invocant(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isPath(runtime, value) else {
			throw Support.typeObjectInvocant(&runtime, method, typeName, value)
		}
		return value
	}

	// A new path with the working directory of another.
	static func sibling(_ runtime: inout Runtime, of value: Value, path: String) -> Value {
		let directory = parts(runtime, value).directory
		return make(&runtime, path: path, directory: directory)
	}

	// MARK: The file system

	// What `stat` says of a file, following links; nil when it does not
	// exist.
	static func status(_ path: String, followingLinks: Bool = true) -> stat? {
		var info = stat()
		let result = followingLinks ? stat(path, &info) : lstat(path, &info)
		return result == 0 ? info : nil
	}

	static func isDirectory(_ path: String) -> Bool {
		guard let info = status(path) else {
			return false
		}
		return info.st_mode & S_IFMT == S_IFDIR
	}

	// The description of an error of the system as the operations on
	// files and directories give it: the words of the system in lower
	// case, except for the errors the language words differently.
	static func systemError(_ number: Int32) -> String {
		switch number {
		case EEXIST:
			return "file already exists"
		case ENAMETOOLONG:
			return "name too long"
		default:
			return String(cString: strerror(number)).lowercased()
		}
	}

	// The failure of a test of a file that does not exist.
	static func doesNotExist(_ runtime: inout Runtime, _ path: String, _ test: String) -> Raise {
		runtime.raise(
			.ioDoesNotExist,
			"Failed to find '\(path)' while trying to do '.\(test)'",
			fields: [FaultField("path", .string(path)), FaultField("trying", .string(test))]
		)
	}

	// The common part of the file tests: the invocant, the gate and the
	// status of an existing file. A file that does not exist is a
	// `Failure`.
	static func existingStatus(_ runtime: inout Runtime, _ arguments: Arguments, _ test: String) throws(Raise) -> (path: String, status: stat) {
		let value = try invocant(&runtime, arguments, test)
		guard runtime.host.allowsSystemAccess else {
			throw runtime.asFailure(runtime.systemAccessDenied(test))
		}
		let path = absolute(runtime, value)
		guard let info = status(path, followingLinks: test != "l") else {
			throw runtime.asFailure(doesNotExist(&runtime, path, test))
		}
		return (path, info)
	}

	// MARK: Methods

	// `.IO` of anything else: the path of its text, relative to `$*CWD`.
	static func coolIO(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try coerce(&runtime, arguments[0])
	}

	// `IO::Path.new(PATH, :CWD(DIRECTORY))`.
	static func pathNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.refuseDerived(&runtime, arguments[0])
		guard arguments.count == 2 else {
			throw runtime.raise(.adHoc, "Must specify a non-empty string as a path")
		}
		let text = try runtime.stringify(arguments[1])
		if text.isEmpty {
			throw runtime.raise(.adHoc, "Must specify a non-empty string as a path")
		}
		let given = runtime.namedArgument("CWD", of: arguments)
		let directory: String
		if given.isAbsent {
			directory = try workingDirectory(&runtime)
		} else {
			let content = runtime.heap.decont(given)
			directory = try isPath(runtime, content) ? parts(runtime, content).path : runtime.stringify(content)
		}
		return make(&runtime, path: text, directory: directory)
	}

	static func pathIO(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try invocant(&runtime, arguments, "IO")
	}

	// `.Str` and `.path`: the path as it was given.
	static func pathStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isPath(runtime, value) else {
			try Support.warnUndefinedString(&runtime, value)
			return runtime.heap.makeStr("")
		}
		return runtime.heap.field(value.ref, PathLayout.path)
	}

	static func pathGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isPath(runtime, value) else {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, value))
		}
		let path = parts(runtime, value).path
		return runtime.heap.makeStr("\(StringMethods.quoted(path)).IO")
	}

	static func pathRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isPath(runtime, value) else {
			return runtime.heap.makeStr(runtime.typeName(of: value))
		}
		let given = parts(runtime, value)
		let name = runtime.typeName(of: value)
		return runtime.heap.makeStr("\(name).new(\(StringMethods.quoted(given.path)), :SPEC(IO::Spec::Unix), :CWD(\(StringMethods.quoted(given.directory))))")
	}

	static func pathDirectory(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "CWD")
		return runtime.heap.field(value.ref, PathLayout.directory)
	}

	// `.Numeric`: the number the last component reads as.
	static func pathNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "Numeric")
		let name = Text.split(parts(runtime, value).path).name
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let text = runtime.heap.keep(runtime.heap.makeStr(name))
		return try runtime.numify(text)
	}

	// `.absolute` and `.absolute(DIRECTORY)`.
	static func pathAbsolute(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "absolute")
		var given = parts(runtime, value)
		if arguments.count > 1 {
			given.directory = try runtime.stringify(arguments[1])
			if !Text.isAbsolute(given.directory) {
				given.directory = Text.absolute(given.directory, from: try workingDirectory(&runtime))
			}
		}
		return runtime.heap.makeStr(Text.absolute(given.path, from: given.directory))
	}

	// `.relative` and `.relative(DIRECTORY)`: the path seen from `$*CWD`,
	// or from the directory given.
	static func pathRelative(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "relative")
		let current = try workingDirectory(&runtime)
		var base = current
		if arguments.count > 1 {
			base = Text.absolute(try runtime.stringify(arguments[1]), from: current)
		}
		return runtime.heap.makeStr(Text.relative(absolute(runtime, value), to: base))
	}

	static func pathIsAbsolute(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "is-absolute")
		return .bool(Text.isAbsolute(parts(runtime, value).path))
	}

	static func pathIsRelative(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "is-relative")
		return .bool(!Text.isAbsolute(parts(runtime, value).path))
	}

	static func pathBasename(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "basename")
		return runtime.heap.makeStr(Text.split(parts(runtime, value).path).name)
	}

	static func pathDirname(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "dirname")
		return runtime.heap.makeStr(Text.split(parts(runtime, value).path).directory)
	}

	// `.extension`: what follows the last dot of the last component.
	static func pathExtension(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "extension")
		let name = Text.split(parts(runtime, value).path).name
		guard let dot = name.lastIndex(of: ".") else {
			return runtime.heap.makeStr("")
		}
		return runtime.heap.makeStr(String(name[name.index(after: dot)...]))
	}

	// `.parent` and `.parent(DEPTH)`.
	static func pathParent(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "parent")
		var depth: Int64 = 1
		if arguments.count > 1 {
			let given = runtime.heap.decont(arguments[1])
			guard given.isInt else {
				throw runtime.raise(.typeCheck, "Type check failed in binding to parameter '$depth'; expected Int but got \(runtime.typeName(of: given))")
			}
			depth = given.intValue
		}
		if depth < 0 {
			throw runtime.raise(
				.outOfRange,
				"Depth of .parent out of range. Is: \(depth), should be in 0..*",
				fields: [
					FaultField("what", .string("Depth of .parent")),
					FaultField("got", .integer(Int(depth))),
					FaultField("range", .string("0..*")),
				]
			)
		}
		if depth == 0 {
			return value
		}
		var path = parts(runtime, value).path
		var step: Int64 = 0
		while step < depth {
			path = Text.parent(path)
			step += 1
		}
		return sibling(&runtime, of: value, path: path)
	}

	// `.child(NAME)`: the name below the path.
	static func pathChild(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "child")
		guard arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "child takes 1 argument, but got \(arguments.count - 1)")
		}
		let name = try runtime.stringify(arguments[1])
		return sibling(&runtime, of: value, path: Text.join(parts(runtime, value).path, name))
	}

	// `.add(NAMES…)`: the names below the path, one inside the other.
	static func pathAdd(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "add")
		var names: [String] = []
		var index = 1
		while index < arguments.count {
			names.append(try runtime.stringify(arguments[index]))
			index += 1
		}
		return sibling(&runtime, of: value, path: Text.join(parts(runtime, value).path, names.joined(separator: "/")))
	}

	// `.sibling(NAME)`: the name beside the path, in the same directory.
	static func pathSibling(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "sibling")
		guard arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "sibling takes 1 argument, but got \(arguments.count - 1)")
		}
		let name = try runtime.stringify(arguments[1])
		let directory = Text.split(parts(runtime, value).path).directory
		return sibling(&runtime, of: value, path: Text.join(directory, name))
	}

	static func pathCleanup(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "cleanup")
		return sibling(&runtime, of: value, path: Text.canonical(parts(runtime, value).path))
	}

	// `.resolve`: the absolute path with every link followed and every
	// `..` taken out; what does not exist is left as it is spelled.
	static func pathResolve(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "resolve")
		try runtime.requireSystemAccess("resolve")
		let path = absolute(runtime, value)
		var resolved = path
		if let real = realpath(path, nil) {
			resolved = String(cString: real)
			free(real)
		}
		return sibling(&runtime, of: value, path: resolved)
	}

	// `.e`: whether the file exists.
	static func pathExists(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "e")
		try runtime.requireSystemAccess("e")
		return .bool(status(absolute(runtime, value)) != nil)
	}

	static func pathIsFile(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let found = try existingStatus(&runtime, arguments, "f")
		return .bool(found.status.st_mode & S_IFMT == S_IFREG)
	}

	static func pathIsDirectory(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let found = try existingStatus(&runtime, arguments, "d")
		return .bool(found.status.st_mode & S_IFMT == S_IFDIR)
	}

	static func pathIsLink(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let found = try existingStatus(&runtime, arguments, "l")
		return .bool(found.status.st_mode & S_IFMT == S_IFLNK)
	}

	static func pathIsReadable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let found = try existingStatus(&runtime, arguments, "r")
		return .bool(access(found.path, R_OK) == 0)
	}

	static func pathIsWritable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let found = try existingStatus(&runtime, arguments, "w")
		return .bool(access(found.path, W_OK) == 0)
	}

	static func pathIsExecutable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let found = try existingStatus(&runtime, arguments, "x")
		return .bool(access(found.path, X_OK) == 0)
	}

	static func pathIsReadableWritable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let found = try existingStatus(&runtime, arguments, "rw")
		return .bool(access(found.path, R_OK | W_OK) == 0)
	}

	static func pathIsReadableWritableExecutable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let found = try existingStatus(&runtime, arguments, "rwx")
		return .bool(access(found.path, R_OK | W_OK | X_OK) == 0)
	}

	// `.s`: the size of the file in bytes.
	static func pathSize(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let found = try existingStatus(&runtime, arguments, "s")
		return .int(Int64(found.status.st_size))
	}

	static func pathIsEmpty(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let found = try existingStatus(&runtime, arguments, "z")
		return .bool(found.status.st_size == 0)
	}

	// `.slurp`: what the routine `slurp` reads from the path.
	static func pathSlurp(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "slurp")
		try runtime.requireSystemAccess("slurp")
		return try FileInput.read(&runtime, absolute(runtime, value))
	}

	// `.spurt(TEXT, :append, :createonly)`.
	static func pathSpurt(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "spurt")
		let text = try arguments.count > 1 ? runtime.stringify(arguments[1]) : ""
		return try spurt(&runtime, absolute(runtime, value), text, arguments)
	}

	// `.unlink`: removes the file; a file that is not there counts as
	// removed.
	static func pathUnlink(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "unlink")
		guard runtime.host.allowsSystemAccess else {
			throw runtime.asFailure(runtime.systemAccessDenied("unlink"))
		}
		let path = absolute(runtime, value)
		if unlink(path) != 0 && errno != ENOENT {
			let reason = "Failed to delete file: " + systemError(errno)
			throw runtime.asFailure(runtime.raise(
				.ioUnlink,
				"Failed to remove the file '\(path)': \(reason)",
				fields: [FaultField("path", .string(path)), FaultField("os-error", .string(reason))]
			))
		}
		return .bool(true)
	}

	// `.mkdir(MODE = 0o777)`: makes the directory and the ones above it
	// that are missing; gives the path.
	static func pathMkdir(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "mkdir")
		let mode = try arguments.count > 1 ? directoryMode(&runtime, arguments[1]) : defaultDirectoryMode
		return try createDirectory(&runtime, value, mode: mode)
	}

	// The mode a new directory gets unless a call says otherwise.
	static let defaultDirectoryMode: Int64 = 0o777

	// A mode as messages show it: in octal, at least three digits.
	static func octal(_ mode: Int64) -> String {
		let digits = String(mode, radix: 8)
		return String(repeating: "0", count: max(0, 3 - digits.count)) + digits
	}

	// `.chmod(MODE)`: gives the file the mode; `True`, or a `Failure`.
	static func pathChmod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "chmod")
		guard arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "chmod takes 1 argument, but got \(arguments.count - 1)")
		}
		let mode = try directoryMode(&runtime, arguments[1])
		guard runtime.host.allowsSystemAccess else {
			throw runtime.asFailure(runtime.systemAccessDenied("chmod"))
		}
		let path = absolute(runtime, value)
		if chmod(path, mode_t(truncatingIfNeeded: mode)) != 0 {
			let osError = "Failed to set permissions on path: " + systemError(errno)
			throw runtime.asFailure(runtime.raise(
				.ioChmod,
				"Failed to set the mode of '\(path)' to '0o\(octal(mode))': \(osError)",
				fields: [
					FaultField("path", .string(path)),
					FaultField("mode", .integer(Int(mode))),
					FaultField("os-error", .string(osError)),
				]
			))
		}
		return .bool(true)
	}

	// The mode given to `mkdir` or `chmod`, as a number.
	static func directoryMode(_ runtime: inout Runtime, _ given: Value) throws(Raise) -> Int64 {
		let content = runtime.heap.decont(given)
		if content.isInt {
			return content.intValue
		}
		let number = try runtime.numify(content)
		let whole = try number.isInt ? number : runtime.heap.decont(runtime.callMethod(runtime.symbols.intern("Int"), on: number))
		guard whole.isInt else {
			throw runtime.raise(.typeCheck, "Type check failed in binding to parameter '$mode'; expected Int but got \(runtime.typeName(of: given))")
		}
		return whole.intValue
	}

	// Makes the directory of a path with a mode: the path, or a `Failure`
	// that names the path as it is absolute and the reason the system
	// gave for the directory itself.
	static func createDirectory(_ runtime: inout Runtime, _ value: Value, mode: Int64) throws(Raise) -> Value {
		guard runtime.host.allowsSystemAccess else {
			throw runtime.asFailure(runtime.systemAccessDenied("mkdir"))
		}
		let path = absolute(runtime, value)
		if let reason = makeDirectory(path, mode: mode_t(truncatingIfNeeded: mode)) {
			let osError = "Failed to mkdir: " + reason
			throw runtime.asFailure(runtime.raise(
				.ioMkdir,
				"Failed to create directory '\(path)' with mode '0o\(octal(mode))': \(osError)",
				fields: [
					FaultField("path", .string(path)),
					FaultField("mode", .integer(Int(mode))),
					FaultField("os-error", .string(osError)),
				]
			))
		}
		return value
	}

	// `.rmdir`: removes the empty directory.
	static func pathRmdir(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "rmdir")
		guard runtime.host.allowsSystemAccess else {
			throw runtime.asFailure(runtime.systemAccessDenied("rmdir"))
		}
		let path = absolute(runtime, value)
		if rmdir(path) != 0 {
			let reason = "Failed to rmdir: " + systemError(errno)
			throw runtime.asFailure(runtime.raise(
				.ioRmdir,
				"Failed to remove the directory '\(path)': \(reason)",
				fields: [FaultField("path", .string(path)), FaultField("os-error", .string(reason))]
			))
		}
		return .bool(true)
	}

	// `.chdir(PATH)`: the directory PATH leads to from this one, which has
	// to exist; nothing changes.
	static func pathChdir(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "chdir")
		guard arguments.count == 2 else {
			throw runtime.raise(.multiNoMatch, "Cannot resolve caller chdir(IO::Path:D: ); none of these signatures matches:\n    (IO::Path:D $: IO $path, |c)\n    (IO::Path:D $: Str(Any) $path is copy, :$d = Bool::True, :$r, :$w, :$x, *%_)")
		}
		return try ProcessVariables.changedDirectory(&runtime, from: value, to: arguments[1], arguments)
	}

	// `.ACCEPTS(TOPIC)`, smartmatch: a path accepts a defined `Cool` topic
	// whose path is absolutely the same, spelled canonically; anything
	// else only by being the same object. The type object accepts as
	// every type does.
	static func pathAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "ACCEPTS", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return try TypeAndEquivalence.typeAccepts(&runtime, invocant, arguments[1])
		}
		let topic = runtime.heap.decont(arguments[1])
		if isPath(runtime, topic) {
			return .bool(absolute(runtime, invocant) == absolute(runtime, topic))
		}
		let topicType = runtime.heap.typeID(of: topic)
		guard topicType != .null, runtime.heap.isDefined(topic), runtime.types.isSubtype(topicType, of: .cool) else {
			return .bool(try ValueIdentity.identical(&runtime, invocant, topic))
		}
		return .bool(absolute(runtime, invocant) == (try resolve(&runtime, topic)))
	}

	/// Tells whether two paths are equivalent (`eqv`): of the same type,
	/// spelled the same and relative to the same directory.
	static func equivalent(_ runtime: borrowing Runtime, _ lhs: Value, _ rhs: Value) -> Bool {
		runtime.heap.typeID(of: lhs) == runtime.heap.typeID(of: rhs) && parts(runtime, lhs) == parts(runtime, rhs)
	}

	// MARK: Routines

	// `spurt PATH, TEXT, :append, :createonly`: writes the text into the
	// file, which is made when it is not there.
	static func spurtRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "spurt takes 2 arguments, but got \(arguments.count)")
		}
		let path = try resolve(&runtime, arguments[0])
		let text = try runtime.stringify(arguments[1])
		return try spurt(&runtime, path, text, arguments)
	}

	static func spurt(_ runtime: inout Runtime, _ path: String, _ text: String, _ arguments: Arguments) throws(Raise) -> Value {
		guard runtime.host.allowsSystemAccess else {
			throw runtime.asFailure(runtime.systemAccessDenied("spurt"))
		}
		var mode: FileHandles.Mode = .write
		if try runtime.namedFlag("append", of: arguments) {
			mode = .append
		}
		if try runtime.namedFlag("createonly", of: arguments) {
			mode = .exclusive
		}
		let descriptor = try FileHandles.openDescriptor(&runtime, path, mode, shown: path)
		defer { close(descriptor) }
		if !FileHandles.writeAll(descriptor, text) {
			throw runtime.asFailure(runtime.raise(.adHoc, "Failed to write bytes to filehandle: \(systemError(errno))"))
		}
		return .bool(true)
	}

	// `unlink PATHS…`: removes the files; gives the paths removed, as
	// text. A file that is not there counts as removed, a directory is
	// not.
	static func unlinkRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try runtime.requireSystemAccess("unlink")
		var paths: [(given: String, absolute: String)] = []
		var index = 0
		while index < arguments.count {
			try collectPaths(&runtime, arguments[index], into: &paths)
			index += 1
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeArray())
		for path in paths {
			if unlink(path.absolute) == 0 || errno == ENOENT {
				let text = runtime.heap.keep(runtime.heap.makeStr(path.given))
				try runtime.arrayPush(result, text)
			}
		}
		return result
	}

	// The paths among the arguments of a routine that takes several: a
	// list gives its elements.
	static func collectPaths(_ runtime: inout Runtime, _ argument: Value, into paths: inout [(given: String, absolute: String)]) throws(Raise) {
		let value = runtime.heap.decont(argument)
		if runtime.heap.isList(value) {
			// An array may hold itself.
			try runtime.requireNativeStack()
			try runtime.refuseLazy(value, "list", onto: "List")
			var index = 0
			while index < runtime.heap.listCount(value.ref) {
				try collectPaths(&runtime, runtime.listValue(value.ref, index), into: &paths)
				index += 1
			}
			return
		}
		let given = try isPath(runtime, value) ? parts(runtime, value).path : runtime.stringify(value)
		let absolute = try resolve(&runtime, value)
		paths.append((given: given, absolute: absolute))
	}

	// `mkdir PATH, MODE = 0o777`: what `.mkdir` of the path gives, the
	// path or a `Failure`.
	static func mkdirRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1 || arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "mkdir takes 1 or 2 arguments, but got \(arguments.count)")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let path = runtime.heap.keep(try coerce(&runtime, arguments[0]))
		let mode = try arguments.count == 2 ? directoryMode(&runtime, arguments[1]) : defaultDirectoryMode
		return try createDirectory(&runtime, path, mode: mode)
	}

	// `rmdir PATHS…`: removes the empty directories; gives those removed,
	// as text.
	static func rmdirRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try runtime.requireSystemAccess("rmdir")
		var paths: [(given: String, absolute: String)] = []
		var index = 0
		while index < arguments.count {
			try collectPaths(&runtime, arguments[index], into: &paths)
			index += 1
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeArray())
		for path in paths where rmdir(path.absolute) == 0 {
			let text = runtime.heap.keep(runtime.heap.makeStr(path.given))
			try runtime.arrayPush(result, text)
		}
		return result
	}

	// Makes a directory and the missing ones above it; the reason when
	// that fails, nil when the directory is there afterwards. A directory
	// above that cannot be made is not reported: the reason is the one the
	// system gives for the directory itself (`not a directory` below a
	// file, `no such file or directory` below what could not be made). A
	// path longer than the system takes is left to the system to refuse,
	// which also bounds how deep this calls itself.
	static func makeDirectory(_ path: String, mode: mode_t = 0o777) -> String? {
		if isDirectory(path) {
			return nil
		}
		let parent = Text.split(path).directory
		if path.utf8.count <= Int(PATH_MAX) && parent != path && !parent.isEmpty && !isDirectory(parent) {
			_ = makeDirectory(parent, mode: mode)
		}
		if mkdir(path, mode) != 0 {
			let number = errno
			if !isDirectory(path) {
				return systemError(number)
			}
		}
		return nil
	}
}
