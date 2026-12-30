// The snapshot of a started runtime as a file: what lets a process start
// from the state an earlier process of the same program reached, without
// loading the core prelude from its source.
//
// A file is found by a key that tells everything its content depends on:
// the build (the identifiers the linker gave the images of the process
// that hold code of the program), how the runtime was set up before the
// prelude (its baseline), and the texts that were loaded, with the names
// they were loaded under. Another build, another text or another way of
// setting a runtime up is another key and another file, so the content
// never has to be understood by anything but the build that wrote it.
//
// The content is taken over as memory of the process, so a file is
// trusted as far as whoever can write it. The directory has to belong to
// the user of the process and be writable by nobody else, and so has the
// file; whatever is not like that is passed by as if it were not there. A
// file that is cut short or changed is told by its length and its sum and
// is passed by too. Nothing here can fail a start: a file that cannot be
// read costs loading from the source, and one that cannot be written
// costs the same again next time.
//
// Files are written under a name of their own and moved into place, so a
// reader sees a whole file or none, however many processes write at once.

import Darwin
import MachO
import RakuKitCore

// The bytes of a file that was read and found whole.
final class PreludeCacheBytes {
	private let memory: UnsafeMutableRawPointer
	// What `Runtime.encodeSnapshot` wrote.
	let body: UnsafeRawBufferPointer

	init(memory: UnsafeMutableRawPointer, bodyOffset: Int, bodyCount: Int) {
		self.memory = memory
		body = UnsafeRawBufferPointer(start: UnsafeRawPointer(memory) + bodyOffset, count: bodyCount)
	}

	deinit {
		memory.deallocate()
	}
}

enum PreludeCacheFile {
	// Counted up whenever the layout of a file, or what a key is made of,
	// changes. It is part of the key as well, so files of another version
	// are never opened.
	static let formatVersion: UInt64 = 27
	// The bytes `RAKUSNAP`.
	static let magic: UInt64 = 0x5041_4E53_554B_4152
	// The six words in front of the key: magic, version, length of the
	// file, the two sums, length of the key.
	static let headerBytes = 48
	// No snapshot is anywhere near this long; a longer file is not ours.
	static let maximumBytes = 1 << 28

	static let namePrefix = "prelude-"
	static let nameSuffix = ".snapshot"
	static let temporarySuffix = ".tmp"

	// How many files a directory keeps, and for how long one that nobody
	// reads: every build of the program leaves a file of its own.
	static let keptFiles = 8
	static let keptSeconds = 14 * 24 * 60 * 60
	// A file that is read is marked as used at most this often.
	static let touchSeconds = 24 * 60 * 60
	// A file under a temporary name older than this was left by a process
	// that died while writing.
	static let abandonedSeconds = 60 * 60

	// MARK: The build

	// What tells one build of the program from another: the identifiers
	// of all images of the process outside of the system's shared cache,
	// sorted. Nil when one of them has none; nothing is stored then,
	// because nothing would tell that the program has been built again.
	//
	// Read once: images loaded later do not hold the code that started
	// the first runtime.
	static let buildIdentity: [UInt8]? = {
		var identifiers: [[UInt8]] = []
		var index: UInt32 = 0
		let count = _dyld_image_count()
		while index < count {
			defer { index += 1 }
			guard let header = _dyld_get_image_header(index) else {
				continue
			}
			let image = UnsafeRawPointer(header)
			// The header of a 64-bit image: magic, two words of the
			// processor, the kind of file, the number of load commands,
			// their size, flags, one reserved word.
			guard image.load(as: UInt32.self) == 0xFEED_FACF else {
				return nil
			}
			// An image of the shared cache changes only with the system,
			// and none of them holds code of the program.
			if image.load(fromByteOffset: 24, as: UInt32.self) & 0x8000_0000 != 0 {
				continue
			}
			let commandCount = image.load(fromByteOffset: 16, as: UInt32.self)
			var command = image + 32
			var found = false
			var position: UInt32 = 0
			while position < commandCount {
				let kind = command.load(as: UInt32.self)
				let size = command.load(fromByteOffset: 4, as: UInt32.self)
				// The command that holds the identifier: two words, then
				// its sixteen bytes.
				if kind == 0x1B && size >= 24 {
					identifiers.append(Array(UnsafeRawBufferPointer(start: command + 8, count: 16)))
					found = true
					break
				}
				if size == 0 {
					break
				}
				command += Int(size)
				position += 1
			}
			guard found else {
				return nil
			}
		}
		guard !identifiers.isEmpty else {
			return nil
		}
		identifiers.sort { $0.lexicographicallyPrecedes($1) }
		var bytes: [UInt8] = []
		for identifier in identifiers {
			bytes.append(contentsOf: identifier)
		}
		return bytes
	}()

	// MARK: The key

	static func append(_ word: UInt64, to bytes: inout [UInt8]) {
		withUnsafeBytes(of: word) { bytes.append(contentsOf: $0) }
	}

	static func append(_ digest: TextDigest, to bytes: inout [UInt8]) {
		append(digest.low, to: &bytes)
		append(digest.high, to: &bytes)
	}

	// The key of the file for a start: the build, the baseline of the
	// runtime, and every text with the name it is loaded under. The name
	// of a source is part of the state (code remembers where it was
	// compiled from), and it is a path as a rule: a program that was
	// moved has another key. Nil for a build without an identity.
	static func key(baseline: RuntimeBaseline, texts: Compiler.PreludeTexts) -> [UInt8]? {
		guard let identity = buildIdentity else {
			return nil
		}
		var bytes: [UInt8] = []
		append(formatVersion, to: &bytes)
		append(UInt64(identity.count), to: &bytes)
		bytes.append(contentsOf: identity)
		append(UInt64(baseline.nativeCount), to: &bytes)
		append(UInt64(baseline.symbolCount), to: &bytes)
		append(UInt64(baseline.typeCount), to: &bytes)
		append(UInt64(baseline.payloadKindCount), to: &bytes)
		append(UInt64(baseline.rootSourceCount), to: &bytes)
		append(UInt64(baseline.allocatedObjects), to: &bytes)
		append(UInt64(baseline.digest.sections.count), to: &bytes)
		for section in baseline.digest.sections {
			append(section.low, to: &bytes)
			append(section.high, to: &bytes)
		}
		append(UInt64(texts.units.count), to: &bytes)
		for unit in texts.units {
			append(TextDigest(of: unit.name), to: &bytes)
			append(TextDigest(of: unit.source.name), to: &bytes)
			append(unit.digest, to: &bytes)
		}
		append(UInt64(Compiler.snapshotModules.count), to: &bytes)
		for name in Compiler.snapshotModules {
			append(TextDigest(of: name), to: &bytes)
			if let module = texts.parked.first(where: { $0.name == name }) {
				append(1, to: &bytes)
				append(TextDigest(of: module.source.name), to: &bytes)
				append(module.digest, to: &bytes)
			} else {
				append(0, to: &bytes)
			}
		}
		return bytes
	}

	static func hexadecimal(_ number: UInt64) -> String {
		let digits = String(number, radix: 16)
		return String(repeating: "0", count: 16 - digits.count) + digits
	}

	// The name of the file of a key.
	static func fileName(for key: [UInt8]) -> String {
		let digest = key.withUnsafeBytes { TextDigest(ofBytes: $0) }
		return namePrefix + hexadecimal(digest.low) + hexadecimal(digest.high) + nameSuffix
	}

	// MARK: The directory

	// Tells whether a directory may hold snapshots: it is named by an
	// absolute path, is there, belongs to the user of the process, and
	// nobody else can write into it. One that is not there is made first,
	// with the directories above it that are missing, for its user alone.
	static func prepare(_ directory: String) -> Bool {
		guard directory.hasPrefix("/") else {
			return false
		}
		var info = stat()
		if stat(directory, &info) != 0 {
			guard errno == ENOENT else {
				return false
			}
			var path = ""
			for part in directory.split(separator: "/") {
				path += "/" + part
				// Most of them are there; the last call of `stat` tells
				// whether the whole path is now.
				_ = mkdir(path, 0o700)
			}
			guard stat(directory, &info) == 0 else {
				return false
			}
		}
		return (info.st_mode & 0o170000) == 0o040000 && info.st_uid == geteuid() && (info.st_mode & 0o022) == 0
	}

	// Tells whether the process can put a file into a directory.
	static func isWritable(_ directory: String) -> Bool {
		access(directory, W_OK | X_OK) == 0
	}

	// MARK: Reading

	// Reads the file of a key from a directory `prepare` has accepted.
	// Nil when there is none, or when it is not a whole file of this key
	// that the user of the process wrote.
	static func read(from directory: String, key: [UInt8]) -> PreludeCacheBytes? {
		let path = directory + "/" + fileName(for: key)
		let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
		guard descriptor >= 0 else {
			return nil
		}
		defer { close(descriptor) }
		var info = stat()
		guard fstat(descriptor, &info) == 0, (info.st_mode & 0o170000) == 0o100000, info.st_uid == geteuid(),
			(info.st_mode & 0o022) == 0, info.st_nlink == 1
		else {
			return nil
		}
		let size = Int(info.st_size)
		let keyBytes = (key.count + 7) & ~7
		guard size >= headerBytes + keyBytes, size <= maximumBytes else {
			return nil
		}
		let memory = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
		var filled = 0
		while filled < size {
			let got = Darwin.read(descriptor, memory + filled, size - filled)
			if got > 0 {
				filled += got
			} else if got == 0 || errno != EINTR {
				break
			}
		}
		guard filled == size, isWhole(memory, size: size, key: key) else {
			memory.deallocate()
			return nil
		}
		// A file that is read stays: the directory is tidied by the time
		// its files were last used.
		if time(nil) - info.st_mtimespec.tv_sec > touchSeconds {
			_ = futimes(descriptor, nil)
		}
		return PreludeCacheBytes(memory: memory, bodyOffset: headerBytes + keyBytes, bodyCount: size - headerBytes - keyBytes)
	}

	// Tells whether the bytes of a file are what `write` wrote for a key:
	// the header, the key itself, and the sum of everything behind the
	// header.
	static func isWhole(_ memory: UnsafeMutableRawPointer, size: Int, key: [UInt8]) -> Bool {
		guard memory.load(as: UInt64.self) == magic, memory.load(fromByteOffset: 8, as: UInt64.self) == formatVersion,
			memory.load(fromByteOffset: 16, as: UInt64.self) == UInt64(size),
			memory.load(fromByteOffset: 40, as: UInt64.self) == UInt64(key.count)
		else {
			return false
		}
		let sameKey = key.withUnsafeBytes { stored in
			memcmp(stored.baseAddress, memory + headerBytes, key.count) == 0
		}
		guard sameKey else {
			return false
		}
		let sum = TextDigest(ofBytes: UnsafeRawBufferPointer(start: UnsafeRawPointer(memory) + headerBytes, count: size - headerBytes))
		return memory.load(fromByteOffset: 24, as: UInt64.self) == sum.low && memory.load(fromByteOffset: 32, as: UInt64.self) == sum.high
	}

	// MARK: Writing

	// Writes the file of a key into a directory `prepare` has accepted,
	// and tidies the directory. Whatever goes wrong, nothing is said and
	// nothing half-written is left under the name of the key.
	static func write(_ body: [UInt8], to directory: String, key: [UInt8]) {
		let keyBytes = (key.count + 7) & ~7
		// The body ends where the file ends, and is not filled up to a
		// whole word: a reader takes everything behind the key for the
		// body, and bytes that are not a snapshot to their very end are
		// no snapshot.
		let size = headerBytes + keyBytes + body.count
		guard size <= maximumBytes else {
			return
		}
		var bytes = [UInt8](repeating: 0, count: headerBytes)
		bytes.reserveCapacity(size)
		bytes.append(contentsOf: key)
		bytes.append(contentsOf: [UInt8](repeating: 0, count: keyBytes - key.count))
		bytes.append(contentsOf: body)
		bytes.withUnsafeMutableBytes { buffer in
			guard let base = buffer.baseAddress else {
				return
			}
			let sum = TextDigest(ofBytes: UnsafeRawBufferPointer(start: UnsafeRawPointer(base) + headerBytes, count: size - headerBytes))
			base.storeBytes(of: magic, as: UInt64.self)
			base.storeBytes(of: formatVersion, toByteOffset: 8, as: UInt64.self)
			base.storeBytes(of: UInt64(size), toByteOffset: 16, as: UInt64.self)
			base.storeBytes(of: sum.low, toByteOffset: 24, as: UInt64.self)
			base.storeBytes(of: sum.high, toByteOffset: 32, as: UInt64.self)
			base.storeBytes(of: UInt64(key.count), toByteOffset: 40, as: UInt64.self)
		}

		let name = fileName(for: key)
		// A name no other writer has: of this process, and of this call.
		let temporary = directory + "/." + name + "." + String(getpid()) + "." + String(arc4random(), radix: 16) + temporarySuffix
		let descriptor = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
		guard descriptor >= 0 else {
			return
		}
		var written = 0
		bytes.withUnsafeBytes { buffer in
			guard let base = buffer.baseAddress else {
				return
			}
			while written < size {
				let put = Darwin.write(descriptor, base + written, size - written)
				if put > 0 {
					written += put
				} else if put == 0 || errno != EINTR {
					break
				}
			}
		}
		let isClosed = close(descriptor) == 0
		guard written == size, isClosed, rename(temporary, directory + "/" + name) == 0 else {
			unlink(temporary)
			return
		}
		tidy(directory, keeping: name)
	}

	// MARK: Tidying

	// Removes from a directory the snapshots nobody has used for a long
	// time, then the oldest ones beyond the number a directory keeps, and
	// what writers that died left behind. Only regular files of the user
	// of the process under the names this file gives are touched.
	static func tidy(_ directory: String, keeping kept: String) {
		guard let stream = opendir(directory) else {
			return
		}
		var names: [String] = []
		while let entry = readdir(stream) {
			let length = Int(entry.pointee.d_namlen)
			let name = withUnsafePointer(to: entry.pointee.d_name) { field in
				field.withMemoryRebound(to: UInt8.self, capacity: length) { characters in
					String(decoding: UnsafeBufferPointer(start: characters, count: length), as: UTF8.self)
				}
			}
			names.append(name)
		}
		closedir(stream)

		let now = time(nil)
		var snapshots: [(name: String, used: Int)] = []
		for name in names {
			let isSnapshot = name.hasPrefix(namePrefix) && name.hasSuffix(nameSuffix)
			let isTemporary = name.hasPrefix("." + namePrefix) && name.hasSuffix(temporarySuffix)
			guard isSnapshot || isTemporary, name != kept else {
				continue
			}
			let path = directory + "/" + name
			var info = stat()
			guard lstat(path, &info) == 0, (info.st_mode & 0o170000) == 0o100000, info.st_uid == geteuid() else {
				continue
			}
			let used = info.st_mtimespec.tv_sec
			if isTemporary {
				if now - used > abandonedSeconds {
					unlink(path)
				}
			} else if now - used > keptSeconds {
				unlink(path)
			} else {
				snapshots.append((name: name, used: used))
			}
		}
		// The file that was just written is one of those that stay.
		guard snapshots.count > keptFiles - 1 else {
			return
		}
		snapshots.sort { $0.used > $1.used }
		var index = keptFiles - 1
		while index < snapshots.count {
			unlink(directory + "/" + snapshots[index].name)
			index += 1
		}
	}
}
