// Tests of the file of the starting state as a user of the tool and of the
// library sees it: the first run of `rakuswift` leaves one file in the
// directory its variable names and the next runs read it, with the same
// output, error output and exit code as a run that has no file; eight runs
// that start together leave one whole file; a copy of the tool in another
// place has a file of its own; the switches that turn the file off leave no
// file; a directory that cannot be written or that others can write to costs
// nothing but the time of loading the library; a host that gives the library
// a directory gets a working interpreter.
//
// Every run of the tool has its own home and its own directory of caches in
// the temporary directory of the test, never the directory of the user. The
// runs that read a file are compared with a run that has none (the switch
// `off`), run first, so that what is compared is what programs do.
//
// A file is found by the build of the tool and the texts it loads, so the
// tests do not know what is in it; they know only that there is one, and how
// many.

import Foundation
import RakuKit
import Testing

// MARK: Helpers

// What a run with a given setting of the switches came to.
private func runWithCache(
	_ tool: URL, _ arguments: [String], in sandbox: ToolSandbox, cache: String, extra: [String: String] = [:]
) throws -> ToolRunReport? {
	var environment = extra
	environment["RAKUKIT_STARTUP_CACHE"] = cache
	guard let result = try runTool(tool, arguments, in: sandbox, environment: environment) else {
		return nil
	}
	return ToolRunReport(output: result.standardOutput, errors: result.standardError, status: result.status)
}

// The snapshot files of a directory, in order; none for a directory that is
// not there.
private func snapshotFiles(in directory: URL) -> [String] {
	let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
	return names.filter { $0.hasPrefix("prelude-") && $0.hasSuffix(".snapshot") }.sorted()
}

private func allNames(in directory: URL) -> [String] {
	((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
}

private func fileBytes(_ directory: URL, _ name: String) throws -> [UInt8] {
	[UInt8](try Data(contentsOf: directory.appendingPathComponent(name)))
}

// A program of the tool, with what it must print where the answer is known.
struct CacheToolProgram: Sendable, CustomTestStringConvertible {
	var label: String
	var code: String
	// The exact standard output; nil where the runs are only compared.
	var output: String?
	// Parts the standard error holds; none means it is empty.
	var errorParts: [String]
	var status: Int32

	var testDescription: String {
		label
	}
}

// The programs read the state the file holds: the library's hashes and
// sets, the module Test with its table of operators, errors, metaoperators.
private let cacheToolPrograms = [
	CacheToolProgram(label: "a plain program", code: "say 'plain'", output: "plain\n", errorParts: [], status: 0),
	CacheToolProgram(
		label: "the module Test with a table of operators",
		code: "use Test; plan 4; cmp-ok 1, '==', 1, 'a'; cmp-ok 2, '<', 3, 'b'; cmp-ok 'x', 'eq', 'x', 'c'; cmp-ok 5, '>=', 4, 'd'",
		output: "1..4\nok 1 - a\nok 2 - b\nok 3 - c\nok 4 - d\n", errorParts: [], status: 0),
	CacheToolProgram(
		label: "a hash filled after the module Test was used",
		code: "use Test; plan 1; ok 1, 'x'; my %h; %h{$_} = $_ for 1..50; say %h.elems; say %h{17}",
		output: "1..1\nok 1 - x\n50\n17\n", errorParts: [], status: 0),
	CacheToolProgram(
		label: "a hash of the program", code: "my %h = a => 1, b => 2; %h<c> = 3; say %h.keys.sort.join(',')", output: "a,b,c\n",
		errorParts: [], status: 0),
	CacheToolProgram(
		label: "sets", code: "my $s = set(1, 2, 3); say $s.elems; say (set(1, 2) (|) set(2, 3)).elems", output: nil, errorParts: [],
		status: 0),
	CacheToolProgram(label: "metaoperators", code: "say [+] 1..4; say (1, 2) Z+ (10, 20)", output: nil, errorParts: [], status: 0),
	CacheToolProgram(
		label: "a caught exception", code: "try { die 'boom' }; say $!.message", output: "boom\n", errorParts: [], status: 0),
	CacheToolProgram(
		label: "a failed test", code: "use Test; plan 1; ok 0, 'a'", output: "1..1\nnot ok 1 - a\n",
		errorParts: ["# Failed test 'a'"], status: 1),
	// The first class of a program that inherits from a built-in role makes
	// a class of the role's type and composes a role of the library into it.
	CacheToolProgram(
		label: "a class that inherits from a built-in role",
		code: "class D is Real { method Bridge { 4e0 } }; say D.new.sqrt; say D.new + 1; say D.new.cos == cos(4); say D.^mro.map(*.^name).join(' ')",
		output: "2\n5\nTrue\nD Real Any Mu\n", errorParts: [], status: 0),
	CacheToolProgram(label: "an error", code: "sub g { die 'boom' }; g()", output: "", errorParts: ["boom"], status: 1),
]

private func check(_ report: ToolRunReport, _ program: CacheToolProgram, _ what: String) {
	if let output = program.output {
		#expect(report.output == output, "\(what): \(report.output.debugDescription)")
	}
	#expect(report.status == program.status, "\(what): \(report.status)")
	if program.errorParts.isEmpty {
		#expect(report.errors.isEmpty, "\(what): \(report.errors.debugDescription)")
	}
	for part in program.errorParts {
		#expect(report.errors.contains(part), "\(what): \(report.errors.debugDescription)")
	}
}

// MARK: First run and later runs

@Suite("The starting state as a file: the tool")
struct PreludeStartupCacheToolTests {
	@Test(
		"the first run leaves one file, the next run reads it and leaves it as it was, and every run prints what a run without a file prints",
		.timeLimit(.minutes(5)), arguments: cacheToolPrograms)
	func sameWithAndWithoutAFile(_ program: CacheToolProgram) throws {
		guard let tool = locateTool() else {
			return
		}
		let sandbox = try ToolSandbox()
		let cache = sandbox.cache.path
		let arguments = ["-e", program.code]
		guard let without = try runWithCache(tool, arguments, in: sandbox, cache: "off") else {
			return
		}
		check(without, program, "without a file")
		#expect(allNames(in: sandbox.cache).isEmpty, "the switch off left something in the directory")

		guard let first = try runWithCache(tool, arguments, in: sandbox, cache: cache) else {
			return
		}
		let names = snapshotFiles(in: sandbox.cache)
		#expect(names.count == 1, "\(allNames(in: sandbox.cache))")
		#expect(allNames(in: sandbox.cache) == names, "\(allNames(in: sandbox.cache))")
		let name = try #require(names.first)
		let written = try fileBytes(sandbox.cache, name)
		#expect(written.count > 0)

		guard let second = try runWithCache(tool, arguments, in: sandbox, cache: cache) else {
			return
		}
		guard let third = try runWithCache(tool, ["-e", "say 'plain'"], in: sandbox, cache: cache) else {
			return
		}
		#expect(try fileBytes(sandbox.cache, name) == written, "a run that found its file wrote it again")
		#expect(allNames(in: sandbox.cache) == names)
		check(first, program, "the first run")
		check(second, program, "a run that reads the file")
		#expect(first == without, "the first run against a run without a file")
		#expect(second == without, "a run that reads the file against a run without one")
		#expect(third.output == "plain\n" && third.errors.isEmpty && third.status == 0, "\(third)")
	}

	@Test("a run that finds no file in a directory that is not there makes the directory, for its user alone")
	func directoryIsMade() throws {
		guard let tool = locateTool() else {
			return
		}
		let sandbox = try ToolSandbox()
		let nested = sandbox.cache.appendingPathComponent("one").appendingPathComponent("two")
		guard let report = try runWithCache(tool, ["-e", "say 'plain'"], in: sandbox, cache: nested.path) else {
			return
		}
		#expect(report.output == "plain\n" && report.errors.isEmpty && report.status == 0, "\(report)")
		#expect(snapshotFiles(in: nested).count == 1, "\(allNames(in: nested))")
		let attributes = try FileManager.default.attributesOfItem(atPath: nested.path)
		let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
		#expect(mode & 0o077 == 0, "mode \(String(mode, radix: 8))")
	}

	@Test("a relative path in the variable is taken from the working directory of the run")
	func relativeDirectory() throws {
		guard let tool = locateTool() else {
			return
		}
		let sandbox = try ToolSandbox()
		guard let report = try runWithCache(tool, ["-e", "say 'plain'"], in: sandbox, cache: "relative-cache") else {
			return
		}
		#expect(report.output == "plain\n" && report.errors.isEmpty && report.status == 0, "\(report)")
		let there = sandbox.work.appendingPathComponent("relative-cache")
		#expect(snapshotFiles(in: there).count == 1, "\(allNames(in: sandbox.work))")
	}

	@Test("the tool leaves the variable that names the directory as it was in the environment of the program")
	func variableIsLeftAlone() throws {
		guard let tool = locateTool() else {
			return
		}
		let sandbox = try ToolSandbox()
		guard let report = try runWithCache(tool, ["-e", "say %*ENV<RAKUKIT_STARTUP_CACHE>"], in: sandbox, cache: sandbox.cache.path) else {
			return
		}
		// The program reads the environment of the process, so the variable
		// is there; what matters is that the tool did not change it.
		#expect(report.output == sandbox.cache.path + "\n", "\(report)")
		#expect(report.errors.isEmpty)
		#expect(report.status == 0)
	}
}

// MARK: Several runs at once

// What a thread of a test gathers: the sandboxes of the runs, and their
// reports.
private final class ParallelRuns: @unchecked Sendable {
	let sandboxes: [ToolSandbox]
	private let lock = NSLock()
	private var reports: [ToolRunReport?]

	init(sandboxes: [ToolSandbox]) {
		self.sandboxes = sandboxes
		reports = Array(repeating: nil, count: sandboxes.count)
	}

	func store(_ report: ToolRunReport?, at index: Int) {
		lock.lock()
		reports[index] = report
		lock.unlock()
	}

	func all() -> [ToolRunReport?] {
		lock.lock()
		defer { lock.unlock() }
		return reports
	}
}

@Suite("The starting state as a file: runs that start together")
struct PreludeStartupCacheParallelTests {
	@Test("eight runs that start together on an empty directory all print what they should and leave one whole file and no other", .timeLimit(.minutes(10)))
	func parallelWritesLeaveOneFile() throws {
		guard let tool = locateTool() else {
			return
		}
		let count = 8
		var sandboxes: [ToolSandbox] = []
		for _ in 0..<count {
			sandboxes.append(try ToolSandbox())
		}
		let shared = sandboxes[0].cache
		let cache = shared.path
		let runs = ParallelRuns(sandboxes: sandboxes)
		let arguments = ["-e", "use Test; plan 1; ok 1, 'a'"]
		let ready = DispatchSemaphore(value: 0)
		let go = DispatchSemaphore(value: 0)
		let finished = DispatchSemaphore(value: 0)
		for index in 0..<count {
			let thread = Thread {
				ready.signal()
				go.wait()
				var report: ToolRunReport?
				do {
					report = try runWithCache(tool, arguments, in: runs.sandboxes[index], cache: cache)
				} catch {
					Issue.record("run \(index) failed to start: \(error)")
				}
				runs.store(report, at: index)
				finished.signal()
			}
			thread.start()
		}
		for _ in 0..<count {
			ready.wait()
		}
		for _ in 0..<count {
			go.signal()
		}
		for _ in 0..<count {
			finished.wait()
		}
		// The runs share the slots of the limit on working interpreters, so
		// not all eight work at the same moment; the first ones to find no
		// file write theirs, the others may find one.
		for (index, report) in runs.all().enumerated() {
			guard let report else {
				Issue.record("run \(index) gave no report")
				continue
			}
			#expect(report.output == "1..1\nok 1 - a\n", "run \(index): \(report.output.debugDescription)")
			#expect(report.errors.isEmpty, "run \(index): \(report.errors.debugDescription)")
			#expect(report.status == 0, "run \(index): \(report.status)")
		}
		let names = snapshotFiles(in: shared)
		#expect(names.count == 1, "\(allNames(in: shared))")
		#expect(allNames(in: shared) == names, "files that are no snapshot were left: \(allNames(in: shared))")
		let name = try #require(names.first)
		let written = try fileBytes(shared, name)
		// A run that starts afterwards reads the file whole.
		guard let later = try runWithCache(tool, arguments, in: sandboxes[0], cache: cache) else {
			return
		}
		#expect(later.output == "1..1\nok 1 - a\n" && later.errors.isEmpty && later.status == 0, "\(later)")
		#expect(try fileBytes(shared, name) == written)
	}
}

// MARK: Another binary

@Suite("The starting state as a file: another binary")
struct PreludeStartupCacheBinaryTests {
	@Test("a copy of the tool in another place keeps a file of its own, and neither reads nor replaces the file of the other")
	func copyHasItsOwnFile() throws {
		guard let tool = locateTool() else {
			return
		}
		let sandbox = try ToolSandbox()
		let manager = FileManager.default
		let bin = sandbox.root.appendingPathComponent("bin", isDirectory: true)
		try manager.createDirectory(at: bin, withIntermediateDirectories: true)
		let products = tool.deletingLastPathComponent()
		let copy = bin.appendingPathComponent("rakuswift")
		try manager.copyItem(at: tool, to: copy)
		// The resources of the library lie in bundles next to the tool.
		for name in try manager.contentsOfDirectory(atPath: products.path) where name.hasSuffix(".bundle") {
			try manager.copyItem(at: products.appendingPathComponent(name), to: bin.appendingPathComponent(name))
		}
		let arguments = ["-e", "use Test; plan 1; ok 1, 'a'"]
		let expected = "1..1\nok 1 - a\n"
		let cache = sandbox.cache.path

		guard let original = try runWithCache(tool, arguments, in: sandbox, cache: cache) else {
			return
		}
		#expect(original.output == expected && original.errors.isEmpty && original.status == 0, "\(original)")
		let one = snapshotFiles(in: sandbox.cache)
		#expect(one.count == 1, "\(allNames(in: sandbox.cache))")
		let first = try #require(one.first)
		let firstBytes = try fileBytes(sandbox.cache, first)

		guard let fromCopy = try runWithCache(copy, arguments, in: sandbox, cache: cache) else {
			return
		}
		#expect(fromCopy.output == expected && fromCopy.errors.isEmpty && fromCopy.status == 0, "\(fromCopy)")
		let two = snapshotFiles(in: sandbox.cache)
		#expect(two.count == 2, "the copy used the file of the original: \(allNames(in: sandbox.cache))")
		#expect(try fileBytes(sandbox.cache, first) == firstBytes, "the copy replaced the file of the original")

		// Both read their own file now, and write nothing.
		let again = try runWithCache(tool, arguments, in: sandbox, cache: cache)
		let againFromCopy = try runWithCache(copy, arguments, in: sandbox, cache: cache)
		#expect(again == original)
		#expect(againFromCopy == fromCopy)
		#expect(snapshotFiles(in: sandbox.cache) == two)
		#expect(try fileBytes(sandbox.cache, first) == firstBytes)
	}
}

// MARK: Switches and directories that cannot be used

// A way of making the tool leave no file.
enum CacheOffSwitch: CaseIterable, Sendable, CustomTestStringConvertible {
	case cacheOff
	case cacheZero
	case cacheEmpty
	case snapshotOff
	case snapshotZero

	var testDescription: String {
		switch self {
		case .cacheOff: return "RAKUKIT_STARTUP_CACHE=off"
		case .cacheZero: return "RAKUKIT_STARTUP_CACHE=0"
		case .cacheEmpty: return "RAKUKIT_STARTUP_CACHE empty"
		case .snapshotOff: return "RAKUKIT_PRELUDE_SNAPSHOT=off with a directory"
		case .snapshotZero: return "RAKUKIT_PRELUDE_SNAPSHOT=0 with a directory"
		}
	}

	// The value of the variable that names the directory, and the other
	// variables to set.
	func settings(directory: String) -> (cache: String, extra: [String: String]) {
		switch self {
		case .cacheOff: return ("off", [:])
		case .cacheZero: return ("0", [:])
		case .cacheEmpty: return ("", [:])
		case .snapshotOff: return (directory, ["RAKUKIT_PRELUDE_SNAPSHOT": "off"])
		case .snapshotZero: return (directory, ["RAKUKIT_PRELUDE_SNAPSHOT": "0"])
		}
	}
}

@Suite("The starting state as a file: turned off and unusable directories")
struct PreludeStartupCacheOffTests {
	@Test("with the file turned off the run prints what it should and leaves nothing: not in the directory, not in the home", arguments: CacheOffSwitch.allCases)
	func turnedOff(_ switchCase: CacheOffSwitch) throws {
		guard let tool = locateTool() else {
			return
		}
		let sandbox = try ToolSandbox()
		let settings = switchCase.settings(directory: sandbox.cache.path)
		let arguments = ["-e", "use Test; plan 1; ok 1, 'a'"]
		guard let report = try runWithCache(tool, arguments, in: sandbox, cache: settings.cache, extra: settings.extra) else {
			return
		}
		#expect(report.output == "1..1\nok 1 - a\n", "\(report.output.debugDescription)")
		#expect(report.errors.isEmpty, "\(report.errors.debugDescription)")
		#expect(report.status == 0)
		#expect(allNames(in: sandbox.cache).isEmpty, "\(allNames(in: sandbox.cache))")
		#expect(allNames(in: sandbox.home).isEmpty, "something was written to the home: \(allNames(in: sandbox.home))")
		// Nor does the directory of the run get a file.
		#expect(allNames(in: sandbox.work).isEmpty, "\(allNames(in: sandbox.work))")
	}

	@Test("a directory that cannot be written leaves the run as it is, with an empty error output and no file", arguments: [0o500, 0o555])
	func directoryThatCannotBeWritten(_ mode: Int) throws {
		guard let tool = locateTool() else {
			return
		}
		let sandbox = try ToolSandbox()
		let manager = FileManager.default
		try manager.createDirectory(at: sandbox.cache, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
		try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: sandbox.cache.path)
		defer {
			try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sandbox.cache.path)
		}
		let arguments = ["-e", "use Test; plan 1; ok 1, 'a'"]
		for _ in 0..<2 {
			guard let report = try runWithCache(tool, arguments, in: sandbox, cache: sandbox.cache.path) else {
				return
			}
			#expect(report.output == "1..1\nok 1 - a\n", "\(report.output.debugDescription)")
			#expect(report.errors.isEmpty, "\(report.errors.debugDescription)")
			#expect(report.status == 0)
		}
		#expect(allNames(in: sandbox.cache).isEmpty, "\(allNames(in: sandbox.cache))")
	}

	@Test("a directory that others can write to is passed by, as if it were not there", arguments: [0o777, 0o770])
	func directoryThatOthersCanWrite(_ mode: Int) throws {
		guard let tool = locateTool() else {
			return
		}
		let sandbox = try ToolSandbox()
		let manager = FileManager.default
		try manager.createDirectory(at: sandbox.cache, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
		try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: sandbox.cache.path)
		let arguments = ["-e", "use Test; plan 1; ok 1, 'a'"]
		for _ in 0..<2 {
			guard let report = try runWithCache(tool, arguments, in: sandbox, cache: sandbox.cache.path) else {
				return
			}
			#expect(report.output == "1..1\nok 1 - a\n", "\(report.output.debugDescription)")
			#expect(report.errors.isEmpty, "\(report.errors.debugDescription)")
			#expect(report.status == 0)
		}
		#expect(allNames(in: sandbox.cache).isEmpty, "\(allNames(in: sandbox.cache))")
	}

	@Test("a damaged file does not change what a run prints, and the next run has a whole one")
	func damagedFile() throws {
		guard let tool = locateTool() else {
			return
		}
		let sandbox = try ToolSandbox()
		let arguments = ["-e", "use Test; plan 1; ok 1, 'a'"]
		guard let first = try runWithCache(tool, arguments, in: sandbox, cache: sandbox.cache.path) else {
			return
		}
		let name = try #require(snapshotFiles(in: sandbox.cache).first)
		let path = sandbox.cache.appendingPathComponent(name)
		var bytes = try fileBytes(sandbox.cache, name)
		bytes[bytes.count / 2] ^= 0xFF
		try Data(bytes).write(to: path)
		guard let second = try runWithCache(tool, arguments, in: sandbox, cache: sandbox.cache.path) else {
			return
		}
		#expect(second == first)
		let repaired = try fileBytes(sandbox.cache, name)
		#expect(repaired != bytes, "the damaged file was not replaced")
		guard let third = try runWithCache(tool, arguments, in: sandbox, cache: sandbox.cache.path) else {
			return
		}
		#expect(third == first)
		#expect(try fileBytes(sandbox.cache, name) == repaired)
		#expect(allNames(in: sandbox.cache) == [name])
	}
}

// MARK: The library

@Suite("The starting state as a file: the library")
struct PreludeStartupCacheInterpreterTests {
	@Test("the setting is off by default")
	func offByDefault() {
		let configuration = Interpreter.Configuration()
		#expect(configuration.startupCacheDirectory == nil)
	}

	@Test("an interpreter that is given a directory works the same, leaves at most one whole file and no other, and so does the next one")
	func interpreterWithADirectory() throws {
		let sandbox = try ToolSandbox()
		var configuration = Interpreter.Configuration()
		configuration.startupCacheDirectory = sandbox.cache.path
		for _ in 0..<2 {
			let host = try CollectedInterpreter(configuration: configuration)
			#expect(try host.evaluate("1 + 2").int == 3)
			#expect(try host.evaluate("my %h = a => 1; %h<b> = 2; %h.elems").int == 2)
			#expect(host.errors.text.isEmpty)
			// The store of the process may have served the state from memory,
			// so that nothing was written; a file there is whole and alone.
			let names = allNames(in: sandbox.cache)
			#expect(names.count <= 1, "\(names)")
			#expect(names == snapshotFiles(in: sandbox.cache), "\(names)")
		}
	}

	@Test("a relative path or a directory that others can write to does not stop an interpreter")
	func unusableDirectories() throws {
		let sandbox = try ToolSandbox()
		let manager = FileManager.default
		try manager.createDirectory(at: sandbox.cache, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
		try manager.setAttributes([.posixPermissions: 0o777], ofItemAtPath: sandbox.cache.path)
		for directory in ["relative/path/of/caches", sandbox.cache.path] {
			var configuration = Interpreter.Configuration()
			configuration.startupCacheDirectory = directory
			let host = try CollectedInterpreter(configuration: configuration)
			#expect(try host.evaluate("1 + 2").int == 3)
			#expect(host.errors.text.isEmpty)
		}
		#expect(allNames(in: sandbox.cache).isEmpty, "\(allNames(in: sandbox.cache))")
		#expect(!manager.fileExists(atPath: manager.currentDirectoryPath + "/relative"))
	}
}
