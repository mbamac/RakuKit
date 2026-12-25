// The variables of the process a program names with the twigil `*`
// (`$*CWD`, `$*PROGRAM`, `$*EXECUTABLE`, `$*TMPDIR`, `$*IN`, `$*VM`,
// `$*KERNEL` …),
// and the routines that change the working directory of the program,
// `chdir` and `indir`.
//
// Each variable is made the first time a program names it, from what the
// host told the runtime (`Runtime.host`), as a variable of the package
// `GLOBAL`: from then on it is found like any other, can be assigned to,
// and `temp` and `my $*CWD` work on it as on any dynamic variable.
//
// The working directory of the program is `$*CWD` and nothing else: the
// one of the process is never read or changed.

import Foundation
import RakuKitCore

// The fields of the objects of `$*VM` and `$*DISTRO`.
enum DescriptionLayout {
	static let name = 0
	// `$*DISTRO` only: whether the system is Windows, a `Bool`.
	static let isWindows = 1
	static let fieldCount = 2
}

// The fields of the object of `$*KERNEL`.
enum KernelLayout {
	// The name of the kernel in lower case, a `Str`.
	static let name = 0
	// Its release, a `Str`.
	static let release = 1
	static let fieldCount = 2
}

enum ProcessVariables {
	static let vmTypeName = "VM"
	static let distroTypeName = "Distro"
	static let kernelTypeName = "Kernel"
	// What `$*VM.name` says: the machine that runs the code.
	static let vmName = "rakukit"

	static func install(into runtime: inout Runtime) {
		let vm = Paths.define(&runtime, vmTypeName, parents: [.any])
		let distro = Paths.define(&runtime, distroTypeName, parents: [.any])
		runtime.addMethod("name", to: vm, descriptionName)
		runtime.addMethod("Str", to: vm, descriptionName)
		runtime.addMethod("gist", to: vm, descriptionName)
		runtime.addMethod("request-garbage-collection", to: vm, CoreFinalization.requestCollection)
		runtime.addMethod("name", to: distro, descriptionName)
		runtime.addMethod("Str", to: distro, descriptionName)
		runtime.addMethod("gist", to: distro, descriptionName)
		runtime.addMethod("is-win", to: distro, distroIsWindows)
		let kernel = Paths.define(&runtime, kernelTypeName, parents: [.any])
		runtime.addMethod("name", to: kernel, kernelName)
		runtime.addMethod("Str", to: kernel, kernelName)
		runtime.addMethod("gist", to: kernel, kernelName)
		runtime.addMethod("release", to: kernel, kernelRelease)
		runtime.registerRoutine(Runtime.processVariableRoutineName, makeVariable)
		runtime.registerRoutine("chdir", chdirRoutine)
		runtime.registerRoutine("indir", indirRoutine)
	}

	// Installed at the very end, so that the native functions registered
	// before keep their numbers.
	static func installKernelBits(into runtime: inout Runtime) {
		if let kernel = runtime.findType(named: kernelTypeName) {
			runtime.addMethod("bits", to: kernel, kernelBits)
		}
	}

	// MARK: Finding and making the variables

	/// What a dynamic variable stands for, seen from the native code that
	/// runs: the nearest declaration in the frames of the program, the one
	/// that calls the native code included, or the variable of the process
	/// of that name.
	///
	/// - Parameter name: The name with sigil and twigil, `$*CWD`.
	/// - Throws: ``Raise`` when there is no such variable.
	static func lookup(_ runtime: inout Runtime, _ name: String) throws(Raise) -> Value {
		let symbol = runtime.symbols.intern(name)
		if let found = runtime.dynamicVariableSeenByNative(named: symbol) {
			return found
		}
		return try runtime.callNative(runtime.intrinsics.dynamicVariable, [.int(Int64(symbol.id))])
	}

	// Makes the variable of the process a program names for the first
	// time. One argument, the symbol of the name; nothing for a name that
	// is not one of these.
	static func makeVariable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1, arguments[0].isInt, let id = UInt32(exactly: arguments[0].intValue) else {
			return .absent
		}
		let name = runtime.symbols.name(of: Symbol(id: id))
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let host = runtime.host
		let value: Value
		switch name {
		case "$*CWD":
			// The starting directory is relative to itself.
			value = Paths.make(&runtime, path: host.workingDirectory, directory: host.workingDirectory)
		case "$*PROGRAM":
			value = Paths.make(&runtime, path: host.programName, directory: host.workingDirectory)
		case "$*PROGRAM-NAME":
			value = runtime.heap.makeStr(host.programName)
		case "$*EXECUTABLE":
			if let path = host.executablePath {
				value = Paths.make(&runtime, path: path, directory: host.workingDirectory)
			} else {
				value = typeObject(runtime, Paths.typeName)
			}
		case "$*EXECUTABLE-NAME":
			if let path = host.executablePath {
				value = runtime.heap.makeStr(Paths.Text.split(path).name)
			} else {
				value = .object(runtime.types.typeObject(of: .str))
			}
		case "$*TMPDIR":
			value = try temporaryDirectory(&runtime)
		case "$*HOME":
			if let home = try environmentValue(&runtime, "HOME") {
				value = Paths.make(&runtime, path: home, directory: host.workingDirectory)
			} else {
				value = runtime.nilValue
			}
		case "$*PID":
			value = .int(Int64(getpid()))
		case "$*IN":
			value = FileHandles.makeStream(&runtime, .input, name: "<STDIN>")
		case "$*OUT":
			value = FileHandles.makeStream(&runtime, .output, name: "<STDOUT>")
		case "$*ERR":
			value = FileHandles.makeStream(&runtime, .errorOutput, name: "<STDERR>")
		case "$*VM":
			value = makeDescription(&runtime, vmTypeName, name: vmName, isWindows: false)
		case "$*DISTRO":
			value = makeDescription(&runtime, distroTypeName, name: systemName, isWindows: false)
		case "$*KERNEL":
			value = makeKernel(&runtime)
		default:
			return .absent
		}
		runtime.heap.protect(value)
		var global = name
		global.remove(at: global.index(after: global.startIndex))
		let container = runtime.globalVariable(global)
		try runtime.assign(value, to: container)
		// The two directories hold a path whatever is assigned to them:
		// `$*CWD = 'x'` stores `'x'.IO`.
		if name == "$*CWD" || name == "$*TMPDIR", let pathType = Paths.pathType(runtime) {
			runtime.makeCoercing(container, to: pathType, by: "IO")
		}
		return container
	}

	// The name of the operating system, as `$*DISTRO.name` gives it.
	static var systemName: String {
		#if os(macOS)
			return "macos"
		#elseif os(Linux)
			return "linux"
		#else
			return "unknown"
		#endif
	}

	static func typeObject(_ runtime: borrowing Runtime, _ name: String) -> Value {
		guard let type = runtime.findType(named: name) else {
			return runtime.nilValue
		}
		return .object(runtime.types.typeObject(of: type))
	}

	static func makeDescription(_ runtime: inout Runtime, _ typeName: String, name: String, isWindows: Bool) -> Value {
		guard let type = runtime.findType(named: typeName) else {
			return runtime.nilValue
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let text = runtime.heap.keep(runtime.heap.makeStr(name))
		let object = runtime.heap.allocate(type: type, fieldCount: DescriptionLayout.fieldCount)
		runtime.heap.setField(object, DescriptionLayout.name, text)
		runtime.heap.setField(object, DescriptionLayout.isWindows, .bool(isWindows))
		return .object(object)
	}

	// The object of `$*KERNEL`: the name and the release of the kernel as
	// the system reports them, the name in lower case (`darwin`, `linux`).
	static func makeKernel(_ runtime: inout Runtime) -> Value {
		guard let type = runtime.findType(named: kernelTypeName) else {
			return runtime.nilValue
		}
		var info = utsname()
		var name = ""
		var release = ""
		if uname(&info) == 0 {
			name = withUnsafeBytes(of: &info.sysname) { bytes in
				String(decoding: bytes.prefix { byte in byte != 0 }, as: UTF8.self)
			}.lowercased()
			release = withUnsafeBytes(of: &info.release) { bytes in
				String(decoding: bytes.prefix { byte in byte != 0 }, as: UTF8.self)
			}
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let nameText = runtime.heap.keep(runtime.heap.makeStr(name))
		let releaseText = runtime.heap.keep(runtime.heap.makeStr(release))
		let object = runtime.heap.allocate(type: type, fieldCount: KernelLayout.fieldCount)
		runtime.heap.setField(object, KernelLayout.name, nameText)
		runtime.heap.setField(object, KernelLayout.release, releaseText)
		return .object(object)
	}

	/// The text of a variable of the program's environment, `%*ENV`, as
	/// the program sees it now; `nil` when it is not there.
	static func environmentValue(_ runtime: inout Runtime, _ name: String) throws(Raise) -> String? {
		let environment = runtime.heap.decont(try lookup(&runtime, "%*ENV"))
		guard runtime.heap.isHash(environment) else {
			return nil
		}
		let slot = runtime.hashFind(environment.ref, name)
		if slot.isAbsent {
			return nil
		}
		let value = runtime.heap.decont(slot)
		if !runtime.heap.isDefined(value) {
			return nil
		}
		return try runtime.stringify(value)
	}

	// `$*TMPDIR`: the directory `%*ENV<TMPDIR>` names, spelled as there,
	// when it is a directory the program may read, write and search;
	// otherwise `/tmp`, and as a last resort `.`. A program that may not
	// reach the system gets what its environment names, unchecked, or an
	// undefined path.
	static func temporaryDirectory(_ runtime: inout Runtime) throws(Raise) -> Value {
		let directory = runtime.host.workingDirectory
		let named = try environmentValue(&runtime, "TMPDIR")
		guard runtime.host.allowsSystemAccess else {
			guard let named else {
				return typeObject(runtime, Paths.typeName)
			}
			return Paths.make(&runtime, path: named, directory: directory)
		}
		for candidate in [named, "/tmp"] {
			guard let candidate, !candidate.isEmpty else {
				continue
			}
			let absolute = Paths.Text.absolute(candidate, from: directory)
			if Paths.isDirectory(absolute) && access(absolute, R_OK | W_OK | X_OK) == 0 {
				return Paths.make(&runtime, path: candidate, directory: directory)
			}
		}
		return Paths.make(&runtime, path: ".", directory: directory)
	}

	// MARK: Methods of `$*VM` and `$*DISTRO`

	static func descriptionName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard value.isObject, !runtime.heap.header(of: value.ref).isTypeObject else {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, value))
		}
		return runtime.heap.field(value.ref, DescriptionLayout.name)
	}

	static func distroIsWindows(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard value.isObject, !runtime.heap.header(of: value.ref).isTypeObject else {
			return .bool(false)
		}
		return runtime.heap.field(value.ref, DescriptionLayout.isWindows)
	}

	// MARK: Methods of `$*KERNEL`

	static func kernelField(_ runtime: inout Runtime, _ arguments: Arguments, _ field: Int) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard value.isObject, !runtime.heap.header(of: value.ref).isTypeObject else {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, value))
		}
		return runtime.heap.field(value.ref, field)
	}

	// `.name`, `.Str` and `.gist`: the name of the kernel.
	static func kernelName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		kernelField(&runtime, arguments, KernelLayout.name)
	}

	static func kernelRelease(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		kernelField(&runtime, arguments, KernelLayout.release)
	}

	// `.bits`: the width of a machine word.
	static func kernelBits(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.int(Int64(Int.bitWidth))
	}

	// MARK: The working directory

	// The failure of a change of directory, as a `Failure`.
	static func chdirFailure(_ runtime: inout Runtime, _ path: String, _ reason: String) -> Raise {
		runtime.asFailure(runtime.raise(
			.ioChdir,
			"Failed to change the working directory to '\(path)': \(reason)",
			fields: [FaultField("path", .string(path)), FaultField("os-error", .string(reason))]
		))
	}

	// What stops a directory from being the working directory: nothing
	// there, not a directory, or a test of `:r`, `:w`, `:x` (and `:d`,
	// which is on unless turned off) that it does not pass. `nil` when
	// nothing does.
	static func refusal(_ runtime: inout Runtime, _ absolute: String, _ arguments: Arguments) throws(Raise) -> String? {
		let directoryTest = runtime.namedArgument("d", of: arguments)
		let testsDirectory = try directoryTest.isAbsent ? true : runtime.truth(of: runtime.heap.decont(directoryTest))
		if testsDirectory && !Paths.isDirectory(absolute) {
			return Paths.status(absolute) == nil ? "does not exist" : "is not a directory"
		}
		for (name, flag) in [("r", R_OK), ("w", W_OK), ("x", X_OK)] {
			if try runtime.namedFlag(name, of: arguments) && access(absolute, flag) != 0 {
				return "did not pass :\(name) test"
			}
		}
		return nil
	}

	/// The directory a path leads to from another, which has to exist: what
	/// `chdir` makes the working directory. A relative path is followed
	/// component by component, `..` taking one off.
	///
	/// - Parameters:
	///   - start: The `IO::Path` of the directory to start from, or text.
	///   - target: Where to go.
	///   - arguments: The call, for its tests `:d`, `:r`, `:w`, `:x`.
	/// - Returns: The `IO::Path` of the directory, relative to the
	///   directory started from; not rooted.
	/// - Throws: ``Raise`` made a `Failure` when the directory cannot be
	///   the working directory.
	static func changedDirectory(_ runtime: inout Runtime, from start: Value, to target: Value, _ arguments: Arguments) throws(Raise) -> Value {
		let origin = runtime.heap.decont(start)
		let startText: String
		let startAbsolute: String
		if Paths.isPath(runtime, origin) {
			startText = Paths.parts(runtime, origin).path
			startAbsolute = Paths.absolute(runtime, origin)
		} else {
			startText = try runtime.stringify(origin)
			startAbsolute = Paths.Text.absolute(startText, from: runtime.host.workingDirectory)
		}
		let destination = runtime.heap.decont(target)
		let text = try Paths.isPath(runtime, destination) ? Paths.absolute(runtime, destination) : runtime.stringify(destination)
		var path = text
		if !Paths.Text.isAbsolute(text) {
			var directories = startAbsolute.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
			directories.removeFirst()
			if directories == [""] {
				directories = []
			}
			for component in text.split(separator: "/", omittingEmptySubsequences: false) {
				if component == ".." {
					if !directories.isEmpty {
						directories.removeLast()
					}
				} else if component != "." {
					directories.append(String(component))
				}
			}
			path = "/" + directories.joined(separator: "/")
		}
		if let reason = try refusal(&runtime, Paths.Text.absolute(path, from: startAbsolute), arguments) {
			throw chdirFailure(&runtime, path, reason)
		}
		return Paths.make(&runtime, path: path, directory: startText)
	}

	// `chdir PATH, :d, :r, :w, :x`: makes the directory PATH leads to from
	// `$*CWD` the working directory of the program and gives its path; a
	// `Failure`, and `$*CWD` as it was, when the directory cannot be.
	static func chdirRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1 else {
			throw runtime.raise(.multiNoMatch, "Cannot resolve caller chdir(IO::Path:D: ); none of these signatures matches:\n    (IO::Path:D $: IO $path, |c)\n    (IO::Path:D $: Str(Any) $path is copy, :$d = Bool::True, :$r, :$w, :$x, *%_)")
		}
		guard runtime.host.allowsSystemAccess else {
			throw runtime.asFailure(runtime.systemAccessDenied("chdir"))
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let variable = runtime.heap.keep(try lookup(&runtime, "$*CWD"))
		let current = runtime.heap.keep(runtime.heap.decont(variable))
		let changed = runtime.heap.keep(try changedDirectory(&runtime, from: current, to: arguments[0], arguments))
		try runtime.assign(changed, to: variable)
		return changed
	}

	// `indir PATH, BLOCK, :d, :r, :w, :x`: runs the block with the
	// directory the working directory of the program, and gives what the
	// block gives; afterwards `$*CWD` is what it was. A `Failure` when the
	// directory cannot be the working directory.
	static func indirRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "indir takes 2 arguments, but got \(arguments.count)")
		}
		guard runtime.host.allowsSystemAccess else {
			throw runtime.asFailure(runtime.systemAccessDenied("indir"))
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let path = runtime.heap.keep(try Paths.coerce(&runtime, arguments[0]))
		let absolute = Paths.absolute(runtime, path)
		if let reason = try refusal(&runtime, absolute, arguments) {
			throw chdirFailure(&runtime, Paths.parts(runtime, path).path, reason)
		}
		// The variable takes the directory for the time of the block, as
		// `temp` would make it.
		let variable = runtime.heap.keep(try lookup(&runtime, "$*CWD"))
		let saved = runtime.heap.keep(runtime.heap.decont(variable))
		let inside = runtime.heap.keep(Paths.make(&runtime, path: absolute, directory: "/"))
		try runtime.assign(inside, to: variable)
		let result: Value
		do {
			result = try runtime.call(arguments[1], [], named: [])
		} catch {
			try? runtime.assign(saved, to: variable)
			throw error
		}
		runtime.heap.protect(result)
		try runtime.assign(saved, to: variable)
		return result
	}
}
