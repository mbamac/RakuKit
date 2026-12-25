// Processes: the routines `run`, `shell` and `QX` (what `qx` and `qqx`
// call), and the type `Proc` they give.
//
// A process runs to its end before the routine returns. Its streams are
// what the call says: `:out` and `:err` catch what it writes into pipes
// the `Proc` gives (`.out.slurp`), `:!out` throws it away, a handle sends
// it to that file, and without a word it goes where the program's own
// output goes: through the runtime, so a host that collects the output of
// the program gets that of the process too. `:merge` puts the standard
// error into the pipe of the standard output. `:in` takes a handle to read
// from; without it the process reads the standard input of the process
// the interpreter runs in, and `:!in` gives it none.
//
// The process starts in the working directory of the program (`$*CWD`,
// or `:cwd`) with the environment of the program (`%*ENV`, or `:env`),
// never in those of the process the interpreter runs in.

import Foundation
import RakuKitCore

extension ExceptionName {
	static let procUnsuccessful = ExceptionName("X::Proc::Unsuccessful")
}

// The fields of a `Proc`.
enum ProcLayout {
	// The pipes, or the type object `IO::Pipe` for a stream not caught.
	static let input = 0
	static let output = 1
	static let errorOutput = 2
	// The status: an `Int` each.
	static let exitCode = 3
	static let signal = 4
	static let pid = 5
	// The command, a `List` of `Str`.
	static let command = 6
	static let fieldCount = 7
}

enum Processes {
	static let typeName = "Proc"

	// Where a stream of the process goes, or what it reads.
	enum Stream {
		// The standard input of the process the interpreter runs in.
		case inherited
		// The stream of the program: what the process writes is written
		// through the runtime.
		case forwarded(OutputChannel)
		// A pipe whose content the `Proc` gives.
		case caught
		// Nothing: `/dev/null`.
		case discarded
		// A file descriptor of a handle.
		case descriptor(Int32)
		// A text the process reads.
		case text(String)
	}

	// What became of a process.
	struct Outcome {
		// The status of `waitpid`; nil when the process did not start.
		var status: Int32?
		var pid: pid_t = 0
		var output: [UInt8] = []
		var errorOutput: [UInt8] = []
	}

	static func install(into runtime: inout Runtime) {
		let type = Paths.define(&runtime, typeName, parents: [.any])
		runtime.defineExceptionType(.procUnsuccessful)
		runtime.registerRoutine("run", runRoutine)
		runtime.registerRoutine("shell", shellRoutine)
		runtime.registerRoutine("QX", quoteRoutine)
		runtime.addMethod("exitcode", to: type, procExitCode)
		runtime.addMethod("signal", to: type, procSignal)
		runtime.addMethod("pid", to: type, procPid)
		runtime.addMethod("command", to: type, procCommand)
		runtime.addMethod("in", to: type, procInput)
		runtime.addMethod("out", to: type, procOutput)
		runtime.addMethod("err", to: type, procErrorOutput)
		runtime.addMethod("Numeric", to: type, procExitCode)
		runtime.addMethod("Int", to: type, procExitCode)
		runtime.addMethod("Bool", to: type, procBool)
		runtime.addMethod("sink", to: type, procSink)
	}

	// MARK: Routines

	// `run COMMAND, ARGUMENTS…, :in, :out, :err, :merge, :chomp, :cwd,
	// :env`: runs a program without a shell.
	static func runRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try runtime.requireSystemAccess("run")
		var command: [String] = []
		var index = 0
		while index < arguments.count {
			try collectWords(&runtime, arguments[index], into: &command)
			index += 1
		}
		guard !command.isEmpty else {
			throw runtime.raise(.multiNoMatch, "Cannot resolve caller run(); none of these signatures matches:\n    (*@args where { ... }, :$in = \"-\", :$out = \"-\", :$err = \"-\", Bool :$bin, Bool :$chomp = Bool::True, Bool :$merge, Str :$enc, Str:D :$nl = \"\\n\", :$cwd = $*CWD, :$env, :$arg0, :$win-verbatim-args = Bool::False)")
		}
		return try execute(&runtime, command, shown: command, arguments)
	}

	// `shell COMMAND, :in, :out, :err, :merge, :chomp, :cwd, :env`: runs
	// the command with `/bin/sh`.
	static func shellRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try runtime.requireSystemAccess("shell")
		guard arguments.count == 1 else {
			throw runtime.fail(.wrongArgumentCount, "shell takes 1 argument, but got \(arguments.count)")
		}
		let line = try runtime.stringify(arguments[0])
		return try execute(&runtime, ["/bin/sh", "-c", line], shown: [line], arguments)
	}

	// `QX COMMAND`: what the command writes to its standard output, run
	// with `/bin/sh`. `qx{…}` and `qqx{…}` call it.
	static func quoteRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try runtime.requireSystemAccess("qx")
		guard arguments.count == 1 else {
			throw runtime.fail(.wrongArgumentCount, "QX takes 1 argument, but got \(arguments.count)")
		}
		let line = try runtime.stringify(arguments[0])
		let directory = try Paths.workingDirectory(&runtime)
		let environment = try programEnvironment(&runtime, runtime.nilValue)
		let outcome = spawn(
			&runtime,
			["/bin/sh", "-c", line],
			directory: directory,
			environment: environment,
			input: .inherited,
			output: .caught,
			errorOutput: .forwarded(.standardError),
			merge: false
		)
		return runtime.heap.makeStr(text(of: outcome.output))
	}

	// The words of a command among the arguments: a list gives its
	// elements, anything else its text.
	static func collectWords(_ runtime: inout Runtime, _ argument: Value, into words: inout [String]) throws(Raise) {
		let value = runtime.heap.decont(argument)
		if runtime.heap.isList(value) {
			// An array may hold itself.
			try runtime.requireNativeStack()
			try runtime.refuseLazy(value, "list", onto: "List")
			var index = 0
			while index < runtime.heap.listCount(value.ref) {
				try collectWords(&runtime, runtime.listValue(value.ref, index), into: &words)
				index += 1
			}
			return
		}
		words.append(try runtime.stringify(value))
	}

	// Runs a command with the adverbs of a call and makes its `Proc`.
	static func execute(_ runtime: inout Runtime, _ command: [String], shown: [String], _ arguments: Arguments) throws(Raise) -> Value {
		let inputArgument = runtime.namedArgument("in", of: arguments)
		let outputArgument = runtime.namedArgument("out", of: arguments)
		let errorArgument = runtime.namedArgument("err", of: arguments)
		let environmentArgument = runtime.namedArgument("env", of: arguments)
		let input = try inputStream(&runtime, inputArgument)
		let output = try outputStream(&runtime, outputArgument, .standardOutput)
		let errorOutput = try outputStream(&runtime, errorArgument, .standardError)
		let merge = try runtime.namedFlag("merge", of: arguments)
		if try runtime.namedFlag("bin", of: arguments) {
			throw runtime.raise(.notYetImplemented, "Binary pipes of a process not yet implemented. Sorry.")
		}
		let chompArgument = runtime.namedArgument("chomp", of: arguments)
		let chomps = try chompArgument.isAbsent ? true : runtime.truth(of: runtime.heap.decont(chompArgument))
		let place = runtime.namedArgument("cwd", of: arguments)
		let directory = try place.isAbsent ? Paths.workingDirectory(&runtime) : Paths.resolve(&runtime, place)
		let environment = try programEnvironment(&runtime, environmentArgument)
		let outcome = spawn(
			&runtime,
			command,
			directory: directory,
			environment: environment,
			input: input,
			output: merge && !isCaught(output) ? .caught : output,
			errorOutput: errorOutput,
			merge: merge
		)
		return makeProc(&runtime, outcome, command: shown, catchesOutput: merge || isCaught(output), catchesErrors: !merge && isCaught(errorOutput), chomps: chomps)
	}

	static func isCaught(_ stream: Stream) -> Bool {
		if case .caught = stream {
			return true
		}
		return false
	}

	// What `:in` asks for.
	static func inputStream(_ runtime: inout Runtime, _ given: Value) throws(Raise) -> Stream {
		if given.isAbsent {
			return .inherited
		}
		let value = runtime.heap.decont(given)
		if value.isBool && value.boolValue {
			throw runtime.raise(.notYetImplemented, "Writing to the standard input of a process with :in not yet implemented. Sorry.")
		}
		if FileHandles.isHandle(runtime, value) {
			switch FileHandles.kind(runtime, value) {
			case .file:
				return .descriptor(FileHandles.descriptor(runtime, value))
			case .text:
				return .text(try FileHandles.rest(&runtime, value))
			case .input, .output, .errorOutput:
				return .inherited
			}
		}
		if runtime.heap.isStr(value) && runtime.heap.string(of: value) == "-" {
			return .inherited
		}
		return .discarded
	}

	// What `:out` or `:err` asks for.
	static func outputStream(_ runtime: inout Runtime, _ given: Value, _ channel: OutputChannel) throws(Raise) -> Stream {
		if given.isAbsent {
			return .forwarded(channel)
		}
		let value = runtime.heap.decont(given)
		if value.isBool {
			return value.boolValue ? .caught : .discarded
		}
		if FileHandles.isHandle(runtime, value) {
			switch FileHandles.kind(runtime, value) {
			case .file:
				return .descriptor(FileHandles.descriptor(runtime, value))
			case .output:
				return .forwarded(.standardOutput)
			case .errorOutput:
				return .forwarded(.standardError)
			case .text, .input:
				return .discarded
			}
		}
		if runtime.heap.isStr(value) && runtime.heap.string(of: value) == "-" {
			return .forwarded(channel)
		}
		return .discarded
	}

	// The environment of the process as `NAME=VALUE` entries: that of the
	// program, `%*ENV`, or what `:env` gives in its place, read as a hash
	// is filled: a hash, a pair, or a list of pairs and of names each
	// followed by its value. An undefined value leaves its variable out.
	static func programEnvironment(_ runtime: inout Runtime, _ given: Value) throws(Raise) -> [String] {
		var source = runtime.heap.decont(given)
		if given.isAbsent || source == runtime.nilValue || !runtime.heap.isDefined(source) {
			source = runtime.heap.decont(try ProcessVariables.lookup(&runtime, "%*ENV"))
		}
		var entries: [String] = []
		if runtime.heap.isHash(source) {
			let hash = source.ref
			var entry = 0
			while entry < runtime.heap.hashEntryCount(hash) {
				let key = runtime.heap.hashEntryKey(hash, entry)
				let slot = runtime.heap.hashEntrySlot(hash, entry)
				entry += 1
				if key.isAbsent || slot.isAbsent {
					continue
				}
				let value = runtime.heap.decont(slot)
				if !runtime.heap.isDefined(value) {
					continue
				}
				let shown = try runtime.stringify(value)
				entries.append(runtime.heap.string(of: key) + "=" + shown)
			}
		} else if runtime.heap.isPair(source) {
			let key = runtime.heap.pairKey(source.ref)
			let value = runtime.heap.pairValue(source.ref)
			try addEntry(&runtime, key, value, to: &entries)
		} else if runtime.heap.isList(source) {
			try runtime.refuseLazy(source, "list", onto: "List")
			var index = 0
			while index < runtime.heap.listCount(source.ref) {
				let element = runtime.heap.decont(runtime.listValue(source.ref, index))
				index += 1
				if runtime.heap.isPair(element) {
					let key = runtime.heap.pairKey(element.ref)
					let value = runtime.heap.pairValue(element.ref)
					try addEntry(&runtime, key, value, to: &entries)
				} else if index < runtime.heap.listCount(source.ref) {
					let value = runtime.listValue(source.ref, index)
					index += 1
					try addEntry(&runtime, element, value, to: &entries)
				}
			}
		}
		return entries
	}

	// Adds `NAME=VALUE` for a name and a value reachable from rooted
	// memory, unless the value is undefined. A name given again replaces
	// the earlier one.
	static func addEntry(_ runtime: inout Runtime, _ key: Value, _ value: Value, to entries: inout [String]) throws(Raise) {
		let content = runtime.heap.decont(value)
		if !runtime.heap.isDefined(content) {
			return
		}
		let name = try runtime.stringify(key)
		let shown = try runtime.stringify(content)
		entries.removeAll { entry in entry.hasPrefix(name + "=") }
		entries.append(name + "=" + shown)
	}

	// The text a process wrote, as the program reads it.
	static func text(of bytes: [UInt8]) -> String {
		String(decoding: bytes, as: UTF8.self).precomposedStringWithCanonicalMapping
	}

	// Makes the `Proc` of a finished process.
	static func makeProc(_ runtime: inout Runtime, _ outcome: Outcome, command: [String], catchesOutput: Bool, catchesErrors: Bool, chomps: Bool) -> Value {
		guard let type = runtime.findType(named: typeName) else {
			return runtime.nilValue
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let noPipe = ProcessVariables.typeObject(runtime, FileHandles.pipeTypeName)
		let output = catchesOutput ? runtime.heap.keep(FileHandles.makePipe(&runtime, text: text(of: outcome.output), chomps: chomps)) : noPipe
		let errorOutput = catchesErrors ? runtime.heap.keep(FileHandles.makePipe(&runtime, text: text(of: outcome.errorOutput), chomps: chomps)) : noPipe
		let words = runtime.heap.keep(FileHandles.makeStrList(&runtime, command))
		var exitCode: Int64 = -1
		var signal: Int64 = 0
		if let status = outcome.status {
			if status & 0x7F == 0 {
				exitCode = Int64((status >> 8) & 0xFF)
			} else {
				exitCode = 0
				signal = Int64(status & 0x7F)
			}
		}
		let object = runtime.heap.allocate(type: type, fieldCount: ProcLayout.fieldCount)
		runtime.heap.setField(object, ProcLayout.input, noPipe)
		runtime.heap.setField(object, ProcLayout.output, output)
		runtime.heap.setField(object, ProcLayout.errorOutput, errorOutput)
		runtime.heap.setField(object, ProcLayout.exitCode, .int(exitCode))
		runtime.heap.setField(object, ProcLayout.signal, .int(signal))
		runtime.heap.setField(object, ProcLayout.pid, outcome.status == nil ? runtime.nilValue : .int(Int64(outcome.pid)))
		runtime.heap.setField(object, ProcLayout.command, words)
		return .object(object)
	}

	// MARK: Running a process

	// The length of the longest prefix of UTF-8 bytes that does not end in
	// the middle of a character.
	static func wholeCharacters(_ bytes: [UInt8]) -> Int {
		var index = bytes.count - 1
		var back = 0
		while index >= 0 && back < 4 {
			let byte = bytes[index]
			if byte & 0xC0 != 0x80 {
				let needed = byte >= 0xF0 ? 4 : (byte >= 0xE0 ? 3 : (byte >= 0xC0 ? 2 : 1))
				return needed > back + 1 ? index : bytes.count
			}
			index -= 1
			back += 1
		}
		return bytes.count
	}

	static func makePipe() -> (read: Int32, write: Int32)? {
		var ends: [Int32] = [-1, -1]
		guard pipe(&ends) == 0 else {
			return nil
		}
		_ = fcntl(ends[0], F_SETFD, FD_CLOEXEC)
		_ = fcntl(ends[1], F_SETFD, FD_CLOEXEC)
		return (ends[0], ends[1])
	}

	// Runs a process to its end: starts it with its streams set up,
	// feeds and drains the pipes as they become ready, and waits for it.
	static func spawn(
		_ runtime: inout Runtime,
		_ command: [String],
		directory: String,
		environment: [String],
		input: Stream,
		output: Stream,
		errorOutput: Stream,
		merge: Bool
	) -> Outcome {
		var outcome = Outcome()
		#if canImport(Darwin)
			var actions: posix_spawn_file_actions_t? = nil
		#else
			var actions = posix_spawn_file_actions_t()
		#endif
		posix_spawn_file_actions_init(&actions)
		defer { posix_spawn_file_actions_destroy(&actions) }
		// The ends the child uses, closed in the parent once it runs.
		var childEnds: [Int32] = []
		var feed: (descriptor: Int32, bytes: [UInt8])? = nil
		var drains: [(descriptor: Int32, stream: Stream, isError: Bool)] = []
		defer {
			for end in childEnds {
				close(end)
			}
		}

		switch input {
		case .inherited, .forwarded:
			break
		case .descriptor(let descriptor):
			posix_spawn_file_actions_adddup2(&actions, descriptor, 0)
		case .text(let text):
			if let ends = makePipe() {
				posix_spawn_file_actions_adddup2(&actions, ends.read, 0)
				childEnds.append(ends.read)
				#if canImport(Darwin)
					_ = fcntl(ends.write, F_SETNOSIGPIPE, 1)
				#endif
				feed = (ends.write, Array(text.utf8))
			}
		case .caught, .discarded:
			posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
		}

		for (target, stream) in [(Int32(1), output), (Int32(2), errorOutput)] {
			if target == 2 && merge {
				posix_spawn_file_actions_adddup2(&actions, 1, 2)
				continue
			}
			switch stream {
			case .inherited, .text:
				break
			case .forwarded, .caught:
				if let ends = makePipe() {
					posix_spawn_file_actions_adddup2(&actions, ends.write, target)
					childEnds.append(ends.write)
					drains.append((ends.read, stream, target == 2))
				}
			case .discarded:
				posix_spawn_file_actions_addopen(&actions, target, "/dev/null", O_WRONLY, 0)
			case .descriptor(let descriptor):
				posix_spawn_file_actions_adddup2(&actions, descriptor, target)
			}
		}
		posix_spawn_file_actions_addchdir(&actions, directory)

		let words: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) } + [nil]
		let variables: [UnsafeMutablePointer<CChar>?] = environment.map { strdup($0) } + [nil]
		defer {
			for word in words {
				free(word)
			}
			for variable in variables {
				free(variable)
			}
		}
		var pid: pid_t = 0
		let started = words.withUnsafeBufferPointer { argv in
			variables.withUnsafeBufferPointer { envp in
				posix_spawnp(&pid, argv[0], &actions, nil, argv.baseAddress, envp.baseAddress)
			}
		}
		for end in childEnds {
			close(end)
		}
		childEnds = []
		guard started == 0 else {
			if let feed {
				close(feed.descriptor)
			}
			for drain in drains {
				close(drain.descriptor)
			}
			return outcome
		}
		outcome.pid = pid

		// The bytes of a forwarded stream that do not make a whole
		// character yet, by the index of its drain.
		var pending: [[UInt8]] = Array(repeating: [], count: drains.count)
		var open = Array(repeating: true, count: drains.count)
		var written = 0
		var chunk = [UInt8](repeating: 0, count: 65536)
		while open.contains(true) || feed != nil {
			var watched: [pollfd] = []
			for (index, drain) in drains.enumerated() where open[index] {
				watched.append(pollfd(fd: drain.descriptor, events: Int16(POLLIN), revents: 0))
			}
			if let feed {
				watched.append(pollfd(fd: feed.descriptor, events: Int16(POLLOUT), revents: 0))
			}
			if poll(&watched, nfds_t(watched.count), -1) < 0 {
				if errno == EINTR {
					continue
				}
				break
			}
			if let current = feed, let last = watched.last, last.fd == current.descriptor, last.revents != 0 {
				let count = current.bytes.withUnsafeBytes { buffer in
					write(current.descriptor, buffer.baseAddress! + written, buffer.count - written)
				}
				if count > 0 {
					written += count
				}
				if count < 0 && errno != EINTR && errno != EAGAIN || written >= current.bytes.count {
					close(current.descriptor)
					feed = nil
				}
			}
			for (index, drain) in drains.enumerated() where open[index] {
				guard let ready = watched.first(where: { $0.fd == drain.descriptor }), ready.revents != 0 else {
					continue
				}
				let count = chunk.withUnsafeMutableBytes { buffer in
					read(drain.descriptor, buffer.baseAddress!, buffer.count)
				}
				if count < 0 && errno == EINTR {
					continue
				}
				if count <= 0 {
					open[index] = false
					close(drain.descriptor)
					if case .forwarded(let channel) = drain.stream, !pending[index].isEmpty {
						runtime.write(String(decoding: pending[index], as: UTF8.self), to: channel)
						pending[index] = []
					}
					continue
				}
				let bytes = chunk[0..<count]
				switch drain.stream {
				case .forwarded(let channel):
					pending[index].append(contentsOf: bytes)
					let whole = wholeCharacters(pending[index])
					if whole > 0 {
						runtime.write(String(decoding: pending[index][..<whole], as: UTF8.self), to: channel)
						pending[index].removeFirst(whole)
					}
				default:
					if drain.isError {
						outcome.errorOutput.append(contentsOf: bytes)
					} else {
						outcome.output.append(contentsOf: bytes)
					}
				}
			}
		}

		var status: Int32 = 0
		while waitpid(pid, &status, 0) < 0 {
			if errno != EINTR {
				return outcome
			}
		}
		outcome.status = status
		return outcome
	}

	// MARK: Methods

	static func procField(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String, _ field: Int) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard value.isObject, !runtime.heap.header(of: value.ref).isTypeObject else {
			throw Support.typeObjectInvocant(&runtime, method, typeName, value)
		}
		return runtime.heap.field(value.ref, field)
	}

	static func procExitCode(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try procField(&runtime, arguments, "exitcode", ProcLayout.exitCode)
	}

	static func procSignal(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try procField(&runtime, arguments, "signal", ProcLayout.signal)
	}

	static func procPid(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try procField(&runtime, arguments, "pid", ProcLayout.pid)
	}

	static func procCommand(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try procField(&runtime, arguments, "command", ProcLayout.command)
	}

	static func procInput(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try procField(&runtime, arguments, "in", ProcLayout.input)
	}

	static func procOutput(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try procField(&runtime, arguments, "out", ProcLayout.output)
	}

	static func procErrorOutput(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try procField(&runtime, arguments, "err", ProcLayout.errorOutput)
	}

	// Whether the process ended well: with the status 0 and not by a
	// signal.
	static func succeeded(_ runtime: borrowing Runtime, _ proc: Value) -> Bool {
		runtime.heap.field(proc.ref, ProcLayout.exitCode).intValue == 0
			&& runtime.heap.field(proc.ref, ProcLayout.signal).intValue == 0
	}

	static func procBool(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard value.isObject, !runtime.heap.header(of: value.ref).isTypeObject else {
			return .bool(false)
		}
		return .bool(succeeded(runtime, value))
	}

	// `.sink`: a process that did not end well is an error. The message
	// names the first word of the command only: the program of `run`, the
	// whole line of `shell`.
	static func procSink(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard value.isObject, !runtime.heap.header(of: value.ref).isTypeObject, !succeeded(runtime, value) else {
			return runtime.nilValue
		}
		let command = runtime.heap.field(value.ref, ProcLayout.command)
		var program = ""
		if runtime.heap.listCount(command.ref) > 0 {
			program = try runtime.stringify(runtime.listValue(command.ref, 0))
		}
		let exitCode = runtime.heap.field(value.ref, ProcLayout.exitCode).intValue
		let signal = runtime.heap.field(value.ref, ProcLayout.signal).intValue
		let message = "The spawned command '\(program)' exited unsuccessfully (exit code: \(exitCode), signal: \(signal))"
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let exception = runtime.heap.keep(runtime.makeException(.procUnsuccessful, message: message, fields: [(name: "proc", value: value)]))
		throw runtime.raise(exception: exception)
	}
}
