// Tests of the files a program reaches: `spurt`, `slurp` and `unlink`, the
// handles `open` gives (`:w`, `:a`, `:r`, `close`, `get`, `lines`, `say`),
// and the exceptions of a missing file and of a closed handle, run through
// the public API in a directory of their own.
//
// The programs are in `scripts/vectors/system-programs/`; the expected
// output comes from running them in the language itself
// (`scripts/vectors/system-program-vectors.sh`).

import Foundation
import RakuKit
import Testing

@Suite("Programs: spurt, slurp and unlink")
struct SystemSpurtProgramTests {
	@Test("spurt writes, replaces and appends; slurp reads it back; unlink removes it")
	func roundTrip() throws {
		let directory = try ScratchDirectory()
		let lines = try printedLines(program: "files-spurt", in: directory)
		expectLines(lines, [
			"True",
			#""hello\nworld\n""#,
			#""hello\nworld\n""#,
			"True",
			#""replaced\n""#,
			"True",
			#""replaced\nmore\n""#,
			"True",
			#"["a.txt"]"#,
			"False",
		])
		#expect(!directory.exists("a.txt"))
	}

	@Test("what the program spurts is on the disk, as UTF-8, and what the host writes the program slurps")
	func diskAndProgram() throws {
		let directory = try ScratchDirectory()
		let lines = try printedLines(program: "files-unicode", in: directory)
		expectLines(lines, ["True 6 10"])
		#expect(directory.read("u.txt") == "zażółć")
		try directory.write("from-host.txt", "line one\nzażółć\n")
		let slurped = try printedLines(#"say slurp('from-host.txt').raku; say 'from-host.txt'.IO.slurp.chars"#, in: directory)
		expectLines(slurped, [#""line one\nzażółć\n""#, "16"])
	}

	@Test("unlink gives the names it was asked for, counts a missing file as removed, and leaves a directory")
	func unlink() throws {
		let directory = try ScratchDirectory()
		let lines = try printedLines(program: "files-unlink", in: directory)
		expectLines(lines, [
			#"["x.txt", "missing.txt"]"#,
			"False",
			"True",
			"[]",
			"True",
		])
		#expect(!directory.exists("x.txt"))
		#expect(directory.isDirectory("dir"))
	}

	@Test("slurp of a missing file dies; spurt into a missing directory is a Failure; :createonly keeps the file")
	func failures() throws {
		let directory = try ScratchDirectory()
		let missing = try printedLines(program: "files-missing", in: directory)
		expectLines(missing, ["X::AdHoc", "True", "True", "True", "X::AdHoc", "True"])
		#expect(!directory.exists("nodir"))
		let exclusive = try printedLines(program: "files-createonly", in: directory)
		expectLines(exclusive, ["True", "True", "X::AdHoc", "x"])
		#expect(directory.read("c.txt") == "x")
	}

	@Test("without access to the system the same programs are denied, and nothing is written")
	func denied() throws {
		let directory = try ScratchDirectory()
		var configuration = Interpreter.Configuration()
		configuration.workingDirectory = directory.path
		// Whether the denial is thrown or comes back as a Failure, the program sees the same class.
		let lines = try printedLines(
			#"""
			for <spurt unlink open> -> $op {
				try {
					my $r = $op eq 'spurt' ?? spurt('d.txt', 'x') !! $op eq 'unlink' ?? unlink('d.txt') !! open('d.txt', :w);
					say $r ~~ Failure ?? $r.exception.^name !! 'allowed';
					CATCH { default { say .^name } }
				}
			}
			"""#, in: directory, configuration: configuration)
		expectLines(lines, ["X::RakuKit::Denied", "X::RakuKit::Denied", "X::RakuKit::Denied"])
		#expect(!directory.exists("d.txt"))
	}
}

@Suite("Programs: file handles")
struct SystemHandleProgramTests {
	@Test("open :w, :a and :r write, append and read; close is repeatable; get ends with Nil")
	func writeAppendRead() throws {
		let directory = try ScratchDirectory()
		let lines = try printedLines(program: "handles-write-read", in: directory)
		expectLines(lines, [
			"IO::Handle",
			"True", "True", "True", "True", "True", "True",
			#""one\ntwothree\n\n""#,
			#""one""#,
			#""twothree""#,
			"True",
			"|four",
			"Nil",
			"True",
			"False",
			"one|twothree||four",
			#""one\ntwothree\n\nfour\n""#,
			#""one\ntwothree\n\nfour\n""#,
			"False",
		])
		#expect(directory.read("b.txt") == "one\ntwothree\n\nfour\n")
	}

	@Test("an operation on a closed handle is X::IO::Closed with the name of the operation")
	func closedHandle() throws {
		let directory = try ScratchDirectory()
		let lines = try printedLines(program: "handles-closed", in: directory)
		expectLines(lines, [
			"say X::IO::Closed Cannot do 'say' on a closed handle",
			"print X::IO::Closed Cannot do 'print' on a closed handle",
			"put X::IO::Closed Cannot do 'put' on a closed handle",
			"get X::IO::Closed Cannot do 'get' on a closed handle",
			"lines X::IO::Closed Cannot do 'lines' on a closed handle",
		])
	}

	@Test("open of a missing file or of a directory for writing is a Failure")
	func openFailures() throws {
		let directory = try ScratchDirectory()
		let lines = try printedLines(program: "handles-open-failure", in: directory)
		expectLines(lines, ["True", "X::AdHoc", "True", "True", "X::IO::Directory"])
	}

	@Test("a handle opened on a file the host wrote reads its lines in order")
	func hostFile() throws {
		let directory = try ScratchDirectory()
		try directory.write("in.txt", "alpha\nbeta\n\ngamma")
		let lines = try printedLines(
			#"""
			my $h = open 'in.txt';
			say $h.get;
			say $h.lines.elems;
			say $h.get.raku;
			$h.close;
			say open('in.txt').lines.map(*.chars).join(',');
			"""#, in: directory)
		expectLines(lines, ["alpha", "3", "Nil", "5,4,0,5"])
	}
}
