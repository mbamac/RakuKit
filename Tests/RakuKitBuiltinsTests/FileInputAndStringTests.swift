// `slurp` on files in a directory made for the test, `Pair.kv`, and the
// methods `chars` and `substr` with the messages of their errors.
//
// Expected values come from running the language, not from the code under
// test: the programs are in `scripts/vectors/programs/elements.programs`
// (`chars`, `substr`, `kv`) and the behaviour of `slurp` (line ends, the
// byte order mark, the messages) from running it on files written for the
// purpose. The files are made in a directory of their own under the
// temporary directory and removed when the test ends.

import Foundation
import RakuKitCore
import Testing

/// A directory for the files of one test, removed when the value goes away.
private final class ScratchDirectory {
	let url: URL

	init() throws {
		url = FileManager.default.temporaryDirectory.appendingPathComponent("rakukit-slurp-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
	}

	deinit {
		try? FileManager.default.removeItem(at: url)
	}

	/// Writes a file and returns its absolute path.
	func write(_ name: String, _ bytes: [UInt8]) throws -> String {
		let file = url.appendingPathComponent(name)
		try Data(bytes).write(to: file)
		return file.path
	}

	func path(_ name: String) -> String {
		url.appendingPathComponent(name).path
	}
}

/// A runtime whose host lets the program reach the system; a bare runtime
/// refuses.
private func makeOpenRuntime(_ mode: HeapMode, sink: OutputSink) throws -> Runtime {
	var runtime = try makeBuiltinsRuntime(mode, sink: sink)
	runtime.host.allowsSystemAccess = true
	return runtime
}

private func slurp(_ mode: HeapMode, _ path: String) throws -> Reply {
	let sink = OutputSink()
	var runtime = try makeOpenRuntime(mode, sink: sink)
	let text = rootedText(&runtime, path)
	return try callRoutine(&runtime, "slurp", values: [text])
}

struct SlurpTests {
	@Test("a file is read whole, as text", arguments: HeapMode.allCases)
	func wholeFile(_ mode: HeapMode) throws {
		let directory = try ScratchDirectory()
		let path = try directory.write("a.txt", Array("hello\nworld\n".utf8))
		let reply = try slurp(mode, path)
		#expect(reply.matches(.text("hello\nworld\n")), "\(reply)")
	}

	@Test("an empty file is an empty string", arguments: HeapMode.allCases)
	func emptyFile(_ mode: HeapMode) throws {
		let directory = try ScratchDirectory()
		let path = try directory.write("empty.txt", [])
		let reply = try slurp(mode, path)
		#expect(reply.matches(.text("")), "\(reply)")
	}

	@Test("a line end of two bytes becomes one, and the count of characters follows", arguments: HeapMode.allCases)
	func lineEnds(_ mode: HeapMode) throws {
		let directory = try ScratchDirectory()
		let path = try directory.write("crlf.txt", Array("a\r\nb\r\n".utf8))
		let reply = try slurp(mode, path)
		#expect(reply.matches(.text("a\nb\n")), "\(reply)")
		let only = try directory.write("only.txt", Array("\r\n".utf8))
		#expect(try slurp(mode, only).matches(.text("\n")))
	}

	@Test("a byte order mark at the start is dropped", arguments: HeapMode.allCases)
	func byteOrderMark(_ mode: HeapMode) throws {
		let directory = try ScratchDirectory()
		let path = try directory.write("bom.txt", [0xEF, 0xBB, 0xBF] + Array("ab".utf8))
		#expect(try slurp(mode, path).matches(.text("ab")))
	}

	@Test("the text is normalized, so a letter and its accent are one character", arguments: HeapMode.allCases)
	func normalization(_ mode: HeapMode) throws {
		let directory = try ScratchDirectory()
		let path = try directory.write("nfc.txt", Array("e\u{301}".utf8))
		#expect(try slurp(mode, path).matches(.text("\u{E9}")))
	}

	@Test("a file that is not there is an error that names the file by its whole path", arguments: HeapMode.allCases)
	func missing(_ mode: HeapMode) throws {
		let directory = try ScratchDirectory()
		let path = directory.path("nope.txt")
		let reply = try slurp(mode, path)
		#expect(reply.matches(.exceptionMessage("X::AdHoc", "Failed to open file \(path): No such file or directory")), "\(reply)")
	}

	@Test("a directory is an error of its own", arguments: HeapMode.allCases)
	func directoryPath(_ mode: HeapMode) throws {
		let directory = try ScratchDirectory()
		let reply = try slurp(mode, directory.url.path)
		#expect(reply.matches(.exceptionMessage("X::AdHoc", "Tried to open directory \(directory.url.path)")), "\(reply)")
	}

	@Test("an empty path is an error", arguments: HeapMode.allCases)
	func emptyPath(_ mode: HeapMode) throws {
		let reply = try slurp(mode, "")
		#expect(reply.matches(.exceptionMessage("X::AdHoc", "Must specify a non-empty string as a path")), "\(reply)")
	}

	@Test("bytes that are not UTF-8 are an error that says where", arguments: HeapMode.allCases)
	func malformed(_ mode: HeapMode) throws {
		let directory = try ScratchDirectory()
		let bad = try directory.write("bad.txt", [0x61, 0xFF, 0x62])
		let reply = try slurp(mode, bad)
		#expect(reply.matches(.exceptionMessage("X::AdHoc", "Malformed UTF-8 near byte ff at line 1 col 2")), "\(reply)")
		let cut = try directory.write("cut.txt", [0x61, 0xC3])
		let truncated = try slurp(mode, cut)
		#expect(truncated.matches(.exceptionMessage("X::AdHoc", "Malformed termination of UTF-8 string")), "\(truncated)")
	}

	@Test("a type object is not a path", arguments: HeapMode.allCases)
	func typeObject(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeOpenRuntime(mode, sink: sink)
		let reply = try callRoutine(&runtime, "slurp", [.typeObject("Str")])
		#expect(reply.matches(.exception("X::Multi::NoMatch")), "\(reply)")
	}

	@Test("a runtime whose host gives no access refuses to read a file", arguments: HeapMode.allCases)
	func refusedWithoutAccess(_ mode: HeapMode) throws {
		let directory = try ScratchDirectory()
		let path = try directory.write("closed.txt", Array("secret\n".utf8))
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		#expect(!runtime.host.allowsSystemAccess)
		let text = rootedText(&runtime, path)
		let reply = try callRoutine(&runtime, "slurp", values: [text])
		#expect(reply.matches(.exception("X::RakuKit::Denied")), "\(reply)")
	}

	@Test("the same file read twice gives the same text", arguments: HeapMode.allCases)
	func twice(_ mode: HeapMode) throws {
		let directory = try ScratchDirectory()
		let path = try directory.write("again.txt", Array("one\ntwo\n".utf8))
		let sink = OutputSink()
		var runtime = try makeOpenRuntime(mode, sink: sink)
		let text = rootedText(&runtime, path)
		let first = try callRoutine(&runtime, "slurp", values: [text])
		let second = try callRoutine(&runtime, "slurp", values: [text])
		#expect(first.text == "one\ntwo\n")
		#expect(second.text == first.text)
	}
}

// MARK: Pair.kv, chars and substr

private let stringCases: [MethodCase] = [
	MethodCase(.text("abc"), "chars", .int(3)),
	MethodCase(.text(""), "chars", .int(0)),
	MethodCase(.text("abcd"), "chars", .int(4)),
	// A letter and its accent are one character.
	MethodCase(.text("e\u{301}"), "chars", .int(1)),
	MethodCase(.text("abc"), "substr", [.int(1)], .text("bc")),
	MethodCase(.text("abcdef"), "substr", [.int(1), .int(3)], .text("bcd")),
	MethodCase(.text("abc"), "substr", [.int(0), .int(10)], .text("abc")),
	MethodCase(.text("abc"), "substr", [.int(3)], .text("")),
	MethodCase(.text("abc"), "substr", [.int(0), .int(0)], .text("")),
	MethodCase(.text("abc"), "substr", [.int(5)], .exceptionMessage("X::OutOfRange", "Start argument to substr out of range. Is: 5, should be in 0..3; use *-5 if you want to index relative to the end")),
	MethodCase(.text("abc"), "substr", [.int(-1)], .exceptionMessage("X::OutOfRange", "Start argument to substr out of range. Is: -1, should be in 0..3; use *-1 if you want to index relative to the end")),
	MethodCase(.text("abc"), "substr", [.int(1), .int(-5)], .exceptionMessage("X::OutOfRange", "Number of characters argument to substr out of range. Is: -5, should be in 0..^Inf; use *-5 if you want to index relative to the end")),
]

struct StringMethodTests {
	@Test("chars counts characters, substr takes a part and refuses a part outside the text", arguments: HeapMode.allCases, stringCases)
	func methods(_ mode: HeapMode, _ methodCase: MethodCase) throws {
		try expectMethod(methodCase, mode)
	}

	// Expected values come from running the language.
	@Test("comb without arguments is a sequence of the characters of the text", arguments: HeapMode.allCases, [
		("12345678", "(1 2 3 4 5 6 7 8)", 8),
		("", "()", 0),
		("a\u{301}b", "(a\u{301} b)", 2),
		("abc", "(a b c)", 3),
	])
	func comb(_ mode: HeapMode, _ example: (String, String, Int)) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let text = rootedText(&runtime, example.0)
		let sequence = callMethodNamed(&runtime, "comb", on: text).value
		_ = runtime.heap.addPermanentRoot(sequence)
		let isSequence = runtime.heap.typeID(of: sequence) == .seq
		#expect(isSequence)
		let list = try runtime.cachedList(of: sequence)
		_ = runtime.heap.addPermanentRoot(list)
		#expect(callMethodNamed(&runtime, "elems", on: list).matches(.int(Int64(example.2))))
		#expect(callMethodNamed(&runtime, "gist", on: list).text == example.1)
	}

	@Test("kv of a pair is a sequence of its key and its value", arguments: HeapMode.allCases)
	func pairKV(_ mode: HeapMode) throws {
		let sink = OutputSink()
		var runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let key = rootedText(&runtime, "a")
		let pair = runtime.makePair(key: key, value: .int(1))
		_ = runtime.heap.addPermanentRoot(pair)
		let reply = callMethodNamed(&runtime, "kv", on: pair)
		let sequence = reply.value
		_ = runtime.heap.addPermanentRoot(sequence)
		let list = try runtime.cachedList(of: sequence)
		_ = runtime.heap.addPermanentRoot(list)
		#expect(callMethodNamed(&runtime, "elems", on: list).matches(.int(2)))
		#expect(callMethodNamed(&runtime, "gist", on: list).text == "(a 1)")
	}

	@Test("the signature of defined is known, so that a call that cannot work is found when compiling", arguments: HeapMode.allCases)
	func definedSignature(_ mode: HeapMode) throws {
		let sink = OutputSink()
		let runtime = try makeBuiltinsRuntime(mode, sink: sink)
		let found = runtime.findRoutine("defined")
		let native = try #require(found)
		let described = runtime.signature(ofRoutine: native)
		let signature = try #require(described)
		#expect(signature.shown == "(Mu, *%)")
		#expect(signature.required == 1)
		#expect(signature.most == 1)
	}
}
