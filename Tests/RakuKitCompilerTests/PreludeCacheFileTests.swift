// Tests of the snapshot file of a started runtime
// (`Compiler.startRuntime(_:modules:store:cacheDirectory:)`): the first start
// in a directory leaves one file and the next process, which is a store that
// holds nothing, takes the state from it; a file that is cut short, changed,
// writable by others, linked, of another text or of another name of a
// source is passed by and replaced, and never makes a start fail; a
// directory that others can write to, one that cannot be written, one that
// is not there and one that is named by a relative path are handled without
// a message; a directory keeps at most eight files and drops those nobody
// used for two weeks; a store that starts lazily makes a snapshot only for
// a second runtime unless a directory it can write to is given.
//
// The tests run on runtimes without the built-in library, so the units and
// the modules are small texts the core alone can run. Every start of a test
// has a store of its own, which is what a new process is; a directory lives
// in the temporary directory of the test and is removed with it. The tests
// never name the real directory of caches.
//
// The tests compare what a start came to and what programs do in the
// started runtime; the bytes of a file are compared with those of another
// file only where one start must not have written at all.

import Dispatch
import Foundation
import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

// MARK: Helpers

// A directory in the temporary directory of the test, with a name for the
// cache directory inside it. The cache directory is made on request, and
// both are removed when the object goes.
final class CacheTestDirectory {
	let root: URL
	let directory: URL

	init(created: Bool = true) throws {
		let manager = FileManager.default
		root = manager.temporaryDirectory.appendingPathComponent("rakukit-cache-test-\(UUID().uuidString)", isDirectory: true)
		directory = root.appendingPathComponent("cache", isDirectory: true)
		try manager.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
		if created {
			try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
		}
	}

	deinit {
		// A directory that cannot be written cannot be emptied either.
		try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
		try? FileManager.default.removeItem(at: root)
	}

	var path: String { directory.path }

	func url(of name: String) -> URL {
		directory.appendingPathComponent(name)
	}

	// Every name in the directory, hidden ones too, in order.
	func allNames() -> [String] {
		((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
	}

	// The names of the snapshot files in the directory, in order.
	func snapshotFiles() -> [String] {
		allNames().filter { $0.hasPrefix("prelude-") && $0.hasSuffix(".snapshot") }
	}

	func bytes(of name: String) throws -> [UInt8] {
		[UInt8](try Data(contentsOf: url(of: name)))
	}

	// Replaces the content of a file in place; its mode stays.
	func replace(_ name: String, with bytes: [UInt8]) throws {
		try Data(bytes).write(to: url(of: name))
	}

	func setMode(_ mode: Int, of name: String? = nil) throws {
		let target = name.map { url(of: $0) } ?? directory
		try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: target.path)
	}

	func mode(of name: String? = nil) throws -> Int {
		let target = name.map { url(of: $0) } ?? directory
		let attributes = try FileManager.default.attributesOfItem(atPath: target.path)
		return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
	}

	func modificationDate(of name: String) throws -> Date {
		let attributes = try FileManager.default.attributesOfItem(atPath: url(of: name).path)
		return (attributes[.modificationDate] as? Date) ?? .distantPast
	}

	// A file of a given age, for a test of tidying.
	func plant(_ name: String, daysOld days: Double = 0, hoursOld hours: Double = 0) throws {
		let manager = FileManager.default
		let target = url(of: name)
		manager.createFile(atPath: target.path, contents: Data("planted".utf8))
		let age = days * 24 * 3600 + hours * 3600
		try manager.setAttributes(
			[.posixPermissions: 0o600, .modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: target.path)
	}
}

// The name of a snapshot file with a number in it, as the library names
// them: a prefix, 32 digits, a suffix.
private func snapshotName(_ number: Int) -> String {
	let digits = String(number, radix: 16)
	return "prelude-" + String(repeating: "0", count: 32 - digits.count) + digits + ".snapshot"
}

private let cacheAnswerUnit = "sub prelude-answer { 42 }"

// A unit with state in a hash, so that the file holds a hash.
private let cacheTableUnit = """
my %table = a => 1, b => 2, c => 3;
sub lookup($key) { %table{$key} }
sub store($key, $value) { %table{$key} = $value; $value }
sub prelude-answer { 42 }
"""

// A module that is run ahead of its `use`.
private let cacheParkedModule = """
unit module Test;
my class Marker { }
sub test-answer is export { 'answer' }
"""

private let cacheTexts = TestTexts(units: ["core::Exception": cacheAnswerUnit], modules: ["Test": cacheParkedModule])

private let cachePrograms = ["prelude-answer()", "use Test; test-answer()"]

// One start of a runtime by a store that holds nothing: a new process.
private func cacheStart(
	_ texts: TestTexts = cacheTexts, directory: String?, store: PreludeStore? = PreludeStore(), mode: HeapMode = .plain,
	programs: [String] = cachePrograms
) throws -> StartReport {
	try startAndRun(texts, store: store, mode: mode, programs: programs, cacheDirectory: directory)
}

// The value of the first program: what the unit answers.
private let cacheAnswer: ShownValue = .int(42)

// MARK: Writing and reading

@Suite("Snapshot file: writing and reading")
struct PreludeCacheFileTests {
	@Test("the first start leaves one file and no other, the next store takes its state from the file and leaves it as it was")
	func writtenThenRestored() throws {
		let directory = try CacheTestDirectory()
		let first = try cacheStart(directory: directory.path)
		#expect(first.start == .published, "\(first.description)")
		#expect(first.value(of: 0) == .some(cacheAnswer))
		#expect(first.value(of: 1) == .some(.text("answer")))
		let names = directory.snapshotFiles()
		#expect(names.count == 1, "\(directory.allNames())")
		// Nothing else is left: no file under a temporary name.
		#expect(directory.allNames() == names, "\(directory.allNames())")
		let name = try #require(names.first)
		let before = try directory.bytes(of: name)
		#expect(before.count > 0)

		let store = PreludeStore()
		let second = try cacheStart(directory: directory.path, store: store)
		#expect(second.start == .restored, "\(second.description)")
		#expect(second.value(of: 0) == .some(cacheAnswer))
		#expect(second.value(of: 1) == .some(.text("answer")))
		#expect(store.snapshotCount == 1)
		#expect(try directory.bytes(of: name) == before)
		#expect(directory.allNames() == names)

		// The snapshot of the file is in the store now: the next runtime of
		// this process needs no file.
		let third = try startAndRun(cacheTexts, store: store, programs: cachePrograms, cacheDirectory: directory.path)
		#expect(third.start == .adopted, "\(third.description)")
		#expect(third.value(of: 1) == .some(.text("answer")))
	}

	@Test("a runtime started from the file behaves as one started from the source: classes, hashes, a module run ahead of its use")
	func restoredBehavesAsSource() throws {
		let texts = TestTexts(units: ["core::Exception": cacheTableUnit], modules: ["Test": cacheParkedModule])
		let programs = [
			"lookup('b')", "lookup('z')", "store('d', 4); lookup('d')", "lookup('c')", "use Test; test-answer()", "prelude-answer()",
		]
		let expected: [ShownValue] = [2, .type("Any"), 4, 3, .text("answer"), 42]
		let directory = try CacheTestDirectory()
		let written = try cacheStart(texts, directory: directory.path, programs: programs)
		#expect(written.start == .published, "\(written.description)")
		let restored = try cacheStart(texts, directory: directory.path, programs: programs)
		#expect(restored.start == .restored, "\(restored.description)")
		let source = try cacheStart(texts, directory: nil, store: nil, programs: programs)
		#expect(source.start == .source, "\(source.description)")
		for (label, report) in [("written", written), ("restored", restored), ("source", source)] {
			for (index, value) in expected.enumerated() {
				#expect(report.value(of: index) == .some(value), "\(label) program \(index): \(report.programs.map(\.summary))")
			}
		}
		// What a program in the restored runtime did stays in that runtime.
		let again = try cacheStart(texts, directory: directory.path, programs: ["lookup('d')"])
		#expect(again.start == .restored, "\(again.description)")
		#expect(again.value(of: 0) == .some(.type("Any")), "\(again.programs.map(\.summary))")
	}

	@Test("a directory that is not there is made, with its parents, for the user alone, and holds the file")
	func missingDirectoryIsMade() throws {
		let directory = try CacheTestDirectory(created: false)
		let nested = directory.path + "/one/two"
		let report = try cacheStart(directory: nested)
		#expect(report.start == .published, "\(report.description)")
		var isDirectory: ObjCBool = false
		#expect(FileManager.default.fileExists(atPath: nested, isDirectory: &isDirectory))
		#expect(isDirectory.boolValue)
		let attributes = try FileManager.default.attributesOfItem(atPath: nested)
		let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
		#expect(mode & 0o077 == 0, "mode \(String(mode, radix: 8))")
		let files = ((try? FileManager.default.contentsOfDirectory(atPath: nested)) ?? []).filter { $0.hasSuffix(".snapshot") }
		#expect(files.count == 1, "\(files)")
		let next = try cacheStart(directory: nested)
		#expect(next.start == .restored, "\(next.description)")
	}

	@Test("the file is written for the user alone")
	func fileIsPrivate() throws {
		let directory = try CacheTestDirectory()
		_ = try cacheStart(directory: directory.path)
		let name = try #require(directory.snapshotFiles().first)
		let mode = try directory.mode(of: name)
		#expect(mode & 0o077 == 0, "mode \(String(mode, radix: 8))")
	}

	@Test("a relative path is no directory: nothing is written, and the start is as without one")
	func relativePathIsIgnored() throws {
		let name = "rakukit-cache-relative-\(UUID().uuidString)"
		let report = try cacheStart(directory: name)
		#expect(report.start == .published, "\(report.description)")
		#expect(report.value(of: 0) == .some(cacheAnswer))
		let here = FileManager.default.currentDirectoryPath
		#expect(!FileManager.default.fileExists(atPath: here + "/" + name), "the directory was made under \(here)")
		let again = try cacheStart(directory: name)
		#expect(again.start == .published, "\(again.description)")
	}

	@Test("a heap that collects at every allocation neither reads nor writes a file")
	func stressHeapLeavesTheDirectoryAlone() throws {
		let directory = try CacheTestDirectory()
		let first = try cacheStart(directory: directory.path)
		#expect(first.start == .published)
		let names = directory.allNames()
		let name = try #require(directory.snapshotFiles().first)
		let before = try directory.bytes(of: name)
		let stress = try cacheStart(directory: directory.path, mode: .stress)
		#expect(stress.start == .published, "\(stress.description)")
		#expect(stress.value(of: 0) == .some(cacheAnswer))
		#expect(directory.allNames() == names)
		#expect(try directory.bytes(of: name) == before)
		let absent = try CacheTestDirectory(created: false)
		let fresh = try cacheStart(directory: absent.path, mode: .stress)
		#expect(fresh.start == .published, "\(fresh.description)")
		#expect(!FileManager.default.fileExists(atPath: absent.path), "a directory was made for a runtime that cannot use it")
	}
}

// MARK: What the key is made of

@Suite("Snapshot file: the key")
struct PreludeCacheFileKeyTests {
	@Test("another text of a unit is another file, and each file serves its own text")
	func anotherTextIsAnotherFile() throws {
		let directory = try CacheTestDirectory()
		let one = TestTexts(units: ["core::Exception": "sub prelude-answer { 42 }"])
		let other = TestTexts(units: ["core::Exception": "sub prelude-answer { 43 }"])
		let programs = ["prelude-answer()"]
		#expect(try cacheStart(one, directory: directory.path, programs: programs).start == .published)
		#expect(try cacheStart(other, directory: directory.path, programs: programs).start == .published)
		#expect(directory.snapshotFiles().count == 2, "\(directory.allNames())")
		let first = try cacheStart(one, directory: directory.path, programs: programs)
		let second = try cacheStart(other, directory: directory.path, programs: programs)
		#expect(first.start == .restored, "\(first.description)")
		#expect(second.start == .restored, "\(second.description)")
		#expect(first.value(of: 0) == .some(.int(42)))
		#expect(second.value(of: 0) == .some(.int(43)))
		#expect(directory.snapshotFiles().count == 2)
	}

	@Test("another name of a source is another file: code remembers where it was compiled from")
	func anotherSourceNameIsAnotherFile() throws {
		let directory = try CacheTestDirectory()
		var moved = cacheTexts
		moved.sourceExtension = ".moved"
		#expect(try cacheStart(directory: directory.path).start == .published)
		let other = try cacheStart(moved, directory: directory.path)
		#expect(other.start == .published, "\(other.description)")
		#expect(directory.snapshotFiles().count == 2, "\(directory.allNames())")
		#expect(try cacheStart(directory: directory.path).start == .restored)
		#expect(try cacheStart(moved, directory: directory.path).start == .restored)
	}

	@Test("the module run ahead of its use is part of the key: none, another text and the same text are three files")
	func parkedModuleIsPartOfTheKey() throws {
		let directory = try CacheTestDirectory()
		let without = TestTexts(units: ["core::Exception": cacheAnswerUnit])
		let changed = TestTexts(units: ["core::Exception": cacheAnswerUnit], modules: ["Test": cacheParkedModule + "\nsub more is export { 1 }"])
		#expect(try cacheStart(without, directory: directory.path).start == .published)
		#expect(try cacheStart(directory: directory.path).start == .published)
		#expect(try cacheStart(changed, directory: directory.path).start == .published)
		#expect(directory.snapshotFiles().count == 3, "\(directory.allNames())")
		#expect(try cacheStart(without, directory: directory.path).start == .restored)
		#expect(try cacheStart(directory: directory.path).start == .restored)
		#expect(try cacheStart(changed, directory: directory.path).start == .restored)
		#expect(directory.snapshotFiles().count == 3)
	}
}

// MARK: Damaged files

// What is done to the bytes of a file before the next start reads it. The
// offsets are those of the header: the six words in front of the key (magic,
// version, length of the file, the two sums, length of the key).
enum CacheFileDamage: CaseIterable, Sendable, CustomTestStringConvertible {
	case empty
	case cutInHalf
	case lastByteMissing
	case tailAppended
	case magic
	case version
	case length
	case sumLow
	case sumHigh
	case keyLength
	case keyByte
	case bodyByte
	case lastByte

	var testDescription: String {
		switch self {
		case .empty: return "an empty file"
		case .cutInHalf: return "cut in half"
		case .lastByteMissing: return "the last byte missing"
		case .tailAppended: return "a tail of eight bytes"
		case .magic: return "the magic changed"
		case .version: return "the version changed"
		case .length: return "the length changed"
		case .sumLow: return "the first sum changed"
		case .sumHigh: return "the second sum changed"
		case .keyLength: return "the length of the key changed"
		case .keyByte: return "a byte of the key changed"
		case .bodyByte: return "a byte of the body changed"
		case .lastByte: return "the last byte changed"
		}
	}

	func apply(to bytes: [UInt8]) -> [UInt8] {
		var changed = bytes
		func flip(_ index: Int) -> [UInt8] {
			changed[index] ^= 0xFF
			return changed
		}
		switch self {
		case .empty:
			return []
		case .cutInHalf:
			return Array(bytes[0..<(bytes.count / 2)])
		case .lastByteMissing:
			return Array(bytes[0..<(bytes.count - 1)])
		case .tailAppended:
			return bytes + [UInt8](repeating: 0, count: 8)
		case .magic:
			return flip(0)
		case .version:
			return flip(8)
		case .length:
			return flip(16)
		case .sumLow:
			return flip(24)
		case .sumHigh:
			return flip(32)
		case .keyLength:
			return flip(40)
		case .keyByte:
			return flip(48)
		case .bodyByte:
			// The key starts behind the header and is padded to eight bytes.
			var keyLength = 0
			for index in (0..<8).reversed() {
				keyLength = keyLength << 8 | Int(bytes[40 + index])
			}
			return flip(48 + ((keyLength + 7) & ~7) + 100)
		case .lastByte:
			return flip(bytes.count - 1)
		}
	}
}

@Suite("Snapshot file: files that are damaged")
struct PreludeCacheFileDamageTests {
	@Test("a file that is damaged is passed by, the state comes from the source, and the file is replaced by a whole one", arguments: CacheFileDamage.allCases)
	func damagedFileIsReplaced(_ damage: CacheFileDamage) throws {
		let directory = try CacheTestDirectory()
		let first = try cacheStart(directory: directory.path)
		#expect(first.start == .published)
		let name = try #require(directory.snapshotFiles().first)
		let original = try directory.bytes(of: name)
		let damaged = damage.apply(to: original)
		#expect(damaged != original)
		try directory.replace(name, with: damaged)

		let second = try cacheStart(directory: directory.path)
		#expect(second.start == .published, "\(second.description)")
		#expect(second.value(of: 0) == .some(cacheAnswer))
		#expect(second.value(of: 1) == .some(.text("answer")))
		#expect(directory.allNames() == [name], "\(directory.allNames())")
		let repaired = try directory.bytes(of: name)
		#expect(repaired != damaged)

		let third = try cacheStart(directory: directory.path)
		#expect(third.start == .restored, "\(third.description)")
		#expect(third.value(of: 1) == .some(.text("answer")))
	}

	@Test("a file of nothing but zeros of a plausible length is passed by")
	func zerosAreNoFile() throws {
		let directory = try CacheTestDirectory()
		_ = try cacheStart(directory: directory.path)
		let name = try #require(directory.snapshotFiles().first)
		let length = try directory.bytes(of: name).count
		try directory.replace(name, with: [UInt8](repeating: 0, count: length))
		let report = try cacheStart(directory: directory.path)
		#expect(report.start == .published, "\(report.description)")
		#expect(report.value(of: 0) == .some(cacheAnswer))
	}
}

// MARK: Who may write

@Suite("Snapshot file: trust")
struct PreludeCacheFileTrustTests {
	@Test("a file others can write is not read, and it is replaced by a private one", arguments: [0o666, 0o664, 0o606])
	func writableFileIsNotRead(_ mode: Int) throws {
		let directory = try CacheTestDirectory()
		_ = try cacheStart(directory: directory.path)
		let name = try #require(directory.snapshotFiles().first)
		try directory.setMode(mode, of: name)
		let second = try cacheStart(directory: directory.path)
		#expect(second.start == .published, "\(second.description)")
		#expect(second.value(of: 0) == .some(cacheAnswer))
		let after = try directory.mode(of: name)
		#expect(after & 0o077 == 0, "mode \(String(after, radix: 8))")
		let third = try cacheStart(directory: directory.path)
		#expect(third.start == .restored, "\(third.description)")
	}

	@Test("a directory others can write to is neither read nor written", arguments: [0o777, 0o770, 0o707])
	func writableDirectoryIsPassedBy(_ mode: Int) throws {
		let directory = try CacheTestDirectory()
		_ = try cacheStart(directory: directory.path)
		let name = try #require(directory.snapshotFiles().first)
		let before = try directory.bytes(of: name)
		try directory.setMode(mode)
		let second = try cacheStart(directory: directory.path)
		#expect(second.start == .published, "\(second.description)")
		#expect(second.value(of: 0) == .some(cacheAnswer))
		#expect(directory.allNames() == [name], "\(directory.allNames())")
		#expect(try directory.bytes(of: name) == before)
		// A directory without a file gets none.
		let empty = try CacheTestDirectory()
		try empty.setMode(mode)
		let third = try cacheStart(directory: empty.path)
		#expect(third.start == .published, "\(third.description)")
		#expect(empty.allNames().isEmpty, "\(empty.allNames())")
		// The mode that was refused is not changed to be accepted.
		let kept = try empty.mode()
		#expect(kept == mode, "mode \(String(kept, radix: 8))")
	}

	@Test("a file that is a link is not read, and the link is replaced by a file, not written through")
	func linkIsNotFollowed() throws {
		let directory = try CacheTestDirectory()
		_ = try cacheStart(directory: directory.path)
		let name = try #require(directory.snapshotFiles().first)
		let elsewhere = directory.root.appendingPathComponent("elsewhere.snapshot")
		let manager = FileManager.default
		try manager.moveItem(at: directory.url(of: name), to: elsewhere)
		try manager.createSymbolicLink(atPath: directory.url(of: name).path, withDestinationPath: elsewhere.path)
		let outside = [UInt8](try Data(contentsOf: elsewhere))

		let second = try cacheStart(directory: directory.path)
		#expect(second.start == .published, "\(second.description)")
		#expect(second.value(of: 0) == .some(cacheAnswer))
		let behind = [UInt8](try Data(contentsOf: elsewhere))
		#expect(behind == outside, "the file behind the link was written")
		let attributes = try manager.attributesOfItem(atPath: directory.url(of: name).path)
		let kind = attributes[.type] as? FileAttributeType
		#expect(kind == .typeRegular)
		let third = try cacheStart(directory: directory.path)
		#expect(third.start == .restored, "\(third.description)")
	}

	@Test("a file with a second name is not read")
	func hardLinkIsNotRead() throws {
		let directory = try CacheTestDirectory()
		_ = try cacheStart(directory: directory.path)
		let name = try #require(directory.snapshotFiles().first)
		let manager = FileManager.default
		let other = directory.root.appendingPathComponent("second-name")
		try manager.linkItem(at: directory.url(of: name), to: other)
		let second = try cacheStart(directory: directory.path)
		#expect(second.start == .published, "\(second.description)")
		#expect(second.value(of: 0) == .some(cacheAnswer))
		// The new file is one of its own.
		let third = try cacheStart(directory: directory.path)
		#expect(third.start == .restored, "\(third.description)")
	}

	@Test("a directory that cannot be written still serves the file in it, silently")
	func readOnlyDirectoryWithAFile() throws {
		let directory = try CacheTestDirectory()
		_ = try cacheStart(directory: directory.path)
		let names = directory.allNames()
		try directory.setMode(0o500)
		let second = try cacheStart(directory: directory.path)
		#expect(second.start == .restored, "\(second.description)")
		#expect(second.value(of: 0) == .some(cacheAnswer))
		#expect(second.startFailure == nil)
		#expect(directory.allNames() == names)
	}

	@Test("a directory that cannot be written and has no file: the start is as without one, silently, and no file appears")
	func readOnlyDirectoryWithoutAFile() throws {
		let directory = try CacheTestDirectory()
		try directory.setMode(0o500)
		let report = try cacheStart(directory: directory.path)
		#expect(report.start == .published, "\(report.description)")
		#expect(report.startFailure == nil && report.startError == nil)
		#expect(report.value(of: 0) == .some(cacheAnswer))
		#expect(report.value(of: 1) == .some(.text("answer")))
		#expect(directory.allNames().isEmpty, "\(directory.allNames())")
	}
}

// MARK: Tidying

@Suite("Snapshot file: tidying the directory")
struct PreludeCacheFileTidyTests {
	@Test("a write keeps the eight newest files, drops those unused for two weeks and abandoned temporary files, and leaves other files alone")
	func writeTidiesTheDirectory() throws {
		let directory = try CacheTestDirectory()
		// Three files nobody used for more than two weeks, then nine used in
		// the last nine days.
		let old = [snapshotName(1), snapshotName(2), snapshotName(3)]
		for (index, name) in old.enumerated() {
			try directory.plant(name, daysOld: Double(20 + 5 * index))
		}
		var recent: [String] = []
		for age in 1...9 {
			let name = snapshotName(0x10 + age)
			recent.append(name)
			try directory.plant(name, daysOld: Double(age))
		}
		// Files that are not snapshots, however old.
		let foreign = ["notes.txt", "prelude-notes.txt", "old." + snapshotName(0x99)]
		for name in foreign {
			try directory.plant(name, daysOld: 40)
		}
		let abandoned = ".prelude-aaaa.snapshot.1.2.tmp"
		let writing = ".prelude-bbbb.snapshot.1.3.tmp"
		try directory.plant(abandoned, hoursOld: 2)
		try directory.plant(writing)
		let planted = Set(directory.snapshotFiles())
		#expect(planted.count == 12)

		let report = try cacheStart(directory: directory.path)
		#expect(report.start == .published, "\(report.description)")
		let remaining = Set(directory.snapshotFiles())
		let written = remaining.subtracting(planted)
		#expect(written.count == 1, "\(remaining.sorted())")
		// The new file and the seven used most recently stay.
		#expect(remaining.count == 8, "\(remaining.sorted())")
		#expect(remaining.intersection(planted) == Set(recent.prefix(7)), "\(remaining.sorted())")
		let names = Set(directory.allNames())
		for name in foreign {
			#expect(names.contains(name), "\(name) was removed")
		}
		#expect(names.contains(writing), "a temporary file of a writer that may be alive was removed")
		#expect(!names.contains(abandoned), "a temporary file nobody writes any more was kept")
	}

	@Test("a directory that has fewer files than it keeps loses none that was used lately")
	func fewFilesAreKept() throws {
		let directory = try CacheTestDirectory()
		var planted: [String] = []
		for age in 1...3 {
			let name = snapshotName(0x20 + age)
			planted.append(name)
			try directory.plant(name, daysOld: Double(age))
		}
		let report = try cacheStart(directory: directory.path)
		#expect(report.start == .published)
		let remaining = Set(directory.snapshotFiles())
		#expect(remaining.count == 4, "\(remaining.sorted())")
		#expect(remaining.isSuperset(of: planted))
	}

	@Test("reading a file marks it as used, also one that is older than two weeks, which reading does not remove")
	func readingRefreshesTheAge() throws {
		let directory = try CacheTestDirectory()
		_ = try cacheStart(directory: directory.path)
		let name = try #require(directory.snapshotFiles().first)
		try FileManager.default.setAttributes(
			[.modificationDate: Date(timeIntervalSinceNow: -20 * 24 * 3600)], ofItemAtPath: directory.url(of: name).path)
		let report = try cacheStart(directory: directory.path)
		#expect(report.start == .restored, "\(report.description)")
		let used = try directory.modificationDate(of: name)
		#expect(used.timeIntervalSinceNow > -3600, "the file was last marked \(used)")
	}
}

// MARK: Stores that start lazily

// What a start of a thread came to.
struct CacheThreadStart: Sendable {
	var start: PreludeStart?
	var value: ShownValue?
	var failure: String?
}

private func startOnThread(_ store: PreludeStore, directory: String?) -> CacheThreadStart {
	do {
		let report = try startAndRun(cacheTexts, store: store, programs: cachePrograms, cacheDirectory: directory)
		return CacheThreadStart(start: report.start, value: report.value(of: 1), failure: report.startFailure.map { "\($0.unit)" })
	} catch {
		return CacheThreadStart(start: nil, value: nil, failure: "\(error)")
	}
}

@Suite("Snapshot file: stores that start lazily")
struct PreludeCacheFileLazyStoreTests {
	@Test("without a directory the first start leaves no snapshot and runs no module ahead, the second leaves one, the third takes it")
	func noDirectory() throws {
		let store = PreludeStore(startsLazily: true)
		let first = try startAndRun(cacheTexts, store: store, programs: cachePrograms)
		#expect(first.start == .unpublished(.firstStart), "\(first.description)")
		#expect(first.stateAfterStart == nil)
		#expect(first.value(of: 0) == .some(cacheAnswer))
		#expect(first.value(of: 1) == .some(.text("answer")))
		#expect(store.snapshotCount == 0)
		let second = try startAndRun(cacheTexts, store: store, programs: cachePrograms)
		#expect(second.start == .published, "\(second.description)")
		#expect(second.stateAfterStart != nil)
		#expect(second.value(of: 1) == .some(.text("answer")))
		let third = try startAndRun(cacheTexts, store: store, programs: cachePrograms)
		#expect(third.start == .adopted, "\(third.description)")
		#expect(third.value(of: 1) == .some(.text("answer")))
		#expect(store.snapshotCount == 1)
	}

	@Test("with a directory that can be written the first start leaves a snapshot and a file at once")
	func writableDirectory() throws {
		let directory = try CacheTestDirectory()
		let store = PreludeStore(startsLazily: true)
		let first = try startAndRun(cacheTexts, store: store, programs: cachePrograms, cacheDirectory: directory.path)
		#expect(first.start == .published, "\(first.description)")
		#expect(first.stateAfterStart != nil)
		#expect(store.snapshotCount == 1)
		#expect(directory.snapshotFiles().count == 1, "\(directory.allNames())")
		let other = PreludeStore(startsLazily: true)
		let second = try startAndRun(cacheTexts, store: other, programs: cachePrograms, cacheDirectory: directory.path)
		#expect(second.start == .restored, "\(second.description)")
	}

	@Test("with a directory that cannot be written and has no file the first start is like one without a directory")
	func readOnlyDirectory() throws {
		let directory = try CacheTestDirectory()
		try directory.setMode(0o500)
		let store = PreludeStore(startsLazily: true)
		let first = try startAndRun(cacheTexts, store: store, programs: cachePrograms, cacheDirectory: directory.path)
		#expect(first.start == .unpublished(.firstStart), "\(first.description)")
		#expect(first.stateAfterStart == nil)
		#expect(first.value(of: 1) == .some(.text("answer")))
		#expect(directory.allNames().isEmpty)
		#expect(store.snapshotCount == 0)
	}

	@Test("with a directory that cannot be written but has the file the first start takes the file")
	func readOnlyDirectoryWithFile() throws {
		let directory = try CacheTestDirectory()
		_ = try cacheStart(directory: directory.path)
		try directory.setMode(0o500)
		let store = PreludeStore(startsLazily: true)
		let first = try startAndRun(cacheTexts, store: store, programs: cachePrograms, cacheDirectory: directory.path)
		#expect(first.start == .restored, "\(first.description)")
	}

	@Test("eight threads on a lazy store with a directory: one leaves the file, the others take the snapshot, none waits for ever", .timeLimit(.minutes(2)))
	func threadsWithADirectory() throws {
		let directory = try CacheTestDirectory()
		let store = PreludeStore(startsLazily: true)
		let path = directory.path
		let results = runOnThreads(8) { _ in startOnThread(store, directory: path) }
		var published = 0
		var adopted = 0
		for result in results {
			#expect(result.failure == nil, "\(result.failure ?? "")")
			#expect(result.value == .some(.text("answer")), "\(String(describing: result.start))")
			switch result.start {
			case .published?: published += 1
			case .adopted?: adopted += 1
			default: Issue.record("another way of starting: \(String(describing: result.start))")
			}
		}
		#expect(published == 1)
		#expect(adopted == 7)
		#expect(directory.snapshotFiles().count == 1, "\(directory.allNames())")
		#expect(directory.allNames() == directory.snapshotFiles())
	}

	@Test("eight threads on a lazy store without a directory: one starts unpublished, one leaves the snapshot, the rest take it", .timeLimit(.minutes(2)))
	func threadsWithoutADirectory() throws {
		let store = PreludeStore(startsLazily: true)
		let results = runOnThreads(8) { _ in startOnThread(store, directory: nil) }
		var firstStarts = 0
		var published = 0
		var adopted = 0
		for result in results {
			#expect(result.failure == nil, "\(result.failure ?? "")")
			#expect(result.value == .some(.text("answer")), "\(String(describing: result.start))")
			switch result.start {
			case .unpublished(.firstStart)?: firstStarts += 1
			case .published?: published += 1
			case .adopted?: adopted += 1
			default: Issue.record("another way of starting: \(String(describing: result.start))")
			}
		}
		#expect(firstStarts == 1)
		#expect(published == 1)
		#expect(adopted == 6)
		#expect(store.snapshotCount == 1)
	}
}
