// Tests of `IO::Path` seen from a program: building and taking apart paths,
// asking the disk, the smart match against a file test, and the relation of
// a relative path to the working directory of the interpreter.
//
// The programs are in `scripts/vectors/system-programs/`; the expected
// output comes from running them in the language itself
// (`scripts/vectors/system-program-vectors.sh`).

import Foundation
import RakuKit
import Testing

@Suite("Programs: IO::Path")
struct SystemPathProgramTests {
	@Test("paths are added, split and made absolute or relative without touching the disk")
	func arithmetic() throws {
		let directory = try ScratchDirectory()
		let lines = try printedLines(program: "paths-arithmetic", in: directory)
		expectLines(lines, [
			"True",
			#"a/b "a/b".IO"#,
			"a/b/c",
			"a/b/c/d",
			"a/b/c/d",
			"a/b/c",
			"a/b",
			"a",
			".",
			".",
			"/",
			"c.txt",
			"txt",
			"a/b",
			"b",
			"True",
			"/base/a",
			"/x/y",
			"False True True",
			"b/c",
			"IO::Path",
			"x/y",
			"x/y",
			"True",
			"X::AdHoc Must specify a non-empty string as a path",
			"X::OutOfRange",
		])
	}

	@Test("a path asks the disk: e, f, d, s, the smart match against a file test, rmdir and unlink")
	func fileTests() throws {
		let directory = try ScratchDirectory()
		let lines = try printedLines(program: "paths-files", in: directory)
		expectLines(lines, [
			"False",
			"True True False",
			"True False True",
			"4",
			"True",
			"True",
			"True",
			"False",
			"False",
			"data",
			"True",
			"False",
			"True",
			"False",
		])
		#expect(!directory.exists("e.txt"))
		#expect(!directory.exists("dd"))
	}

	@Test("an absolute path starts at the working directory of the interpreter, and a file of the host is found by its relative path")
	func relativeToWorkingDirectory() throws {
		let directory = try ScratchDirectory()
		try directory.write("data/in.txt", "from the host")
		let lines = try printedLines(
			#"""
			say 'data/in.txt'.IO.e;
			say 'data/in.txt'.IO.slurp;
			say 'data/in.txt'.IO.absolute;
			say 'data'.IO.d;
			say 'data/in.txt'.IO.parent.basename;
			say $*CWD.Str;
			"""#, in: directory)
		expectLines(lines, [
			"True",
			"from the host",
			"\(directory.path)/data/in.txt",
			"True",
			"data",
			directory.path,
		])
	}

	@Test("two interpreters with two working directories read two files by one relative path")
	func twoWorkingDirectories() throws {
		let first = try ScratchDirectory()
		let second = try ScratchDirectory()
		try first.write("note.txt", "first")
		try second.write("note.txt", "second")
		let host = try CollectedInterpreter(configuration: systemConfiguration(in: first))
		let other = try CollectedInterpreter(configuration: systemConfiguration(in: second), sharingSlotWith: host)
		#expect(try host.evaluate("slurp('note.txt')").string == "first")
		#expect(try other.evaluate("slurp('note.txt')").string == "second")
		#expect(try host.evaluate("'note.txt'.IO.absolute").string == "\(first.path)/note.txt")
		#expect(try other.evaluate("'note.txt'.IO.absolute").string == "\(second.path)/note.txt")
	}
}
