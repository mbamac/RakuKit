// The match target: a text in the form the regex instructions read.
//
// A regex matches graphemes, and it has to reach the grapheme at any
// position in constant time, between any two instructions. A Swift string
// offers neither: its storage can only be borrowed for the length of a
// closure. So a match works on a copy:
//
//   field 0        the string object the text was taken from
//   payload + 0    Int      number of bytes
//   payload + 8    Int      number of graphemes
//   payload + 16   Int      distance from the payload to the offset table,
//                           or 0 when there is none
//   payload + 24   UInt8…   the text as UTF-8, in normalization form C
//   then, aligned to 4 bytes and only when needed:
//                  UInt32…  for every grapheme the offset of its first byte,
//                           and one more entry with the number of bytes
//
// A text of ASCII without a carriage return in front of a line feed has one
// byte per grapheme and no table. The cell is plain data: it is freed
// without any action.
//
// The same normalization is applied to the literals of a regex when it is
// compiled, so text is compared byte by byte. The end of a literal also has
// to fall on the border of a grapheme: `e` does not match the first scalar
// of an `e` with a combining accent.

import Foundation

/// The text of a match target, as the regex loop holds it: plain pointers
/// into the cell, which does not move.
struct MatchTargetView: BitwiseCopyable {
	var bytes: UnsafePointer<UInt8>
	var byteCount: Int
	// Number of graphemes.
	var count: Int
	var offsets: UnsafePointer<UInt32>?

	// The offset of the first byte of a grapheme; for `count`, the number
	// of bytes.
	@inline(__always)
	func byteOffset(_ grapheme: Int) -> Int {
		if let offsets {
			return Int(offsets[grapheme])
		}
		return grapheme
	}

	// The first scalar of a grapheme. The text is valid UTF-8, so the
	// continuation bytes are there.
	@inline(__always)
	func scalar(at grapheme: Int) -> UInt32 {
		let start = bytes + byteOffset(grapheme)
		let lead = UInt32(start[0])
		if lead < 0x80 {
			return lead
		}
		if lead < 0xE0 {
			return ((lead & 0x1F) << 6) | (UInt32(start[1]) & 0x3F)
		}
		if lead < 0xF0 {
			return ((lead & 0x0F) << 12) | ((UInt32(start[1]) & 0x3F) << 6) | (UInt32(start[2]) & 0x3F)
		}
		return ((lead & 0x07) << 18) | ((UInt32(start[1]) & 0x3F) << 12) | ((UInt32(start[2]) & 0x3F) << 6)
			| (UInt32(start[3]) & 0x3F)
	}

	// Tells whether the grapheme at a position belongs to a class; false
	// outside the text.
	@inline(__always)
	func isMember(_ code: RegexClassCode, at grapheme: Int) -> Bool {
		grapheme >= 0 && grapheme < count && RegexClasses.contains(code, scalar(at: grapheme))
	}
}

enum MatchTargetLayout {
	// The field that holds the string object.
	static var source: Int { 0 }
	static var fieldCount: Int { 1 }
	static var byteCountOffset: Int { 0 }
	static var graphemeCountOffset: Int { 8 }
	static var tableOffset: Int { 16 }
	static var textOffset: Int { 24 }
}

extension Heap {
	/// Tells whether a value is a match target.
	@inlinable @inline(__always)
	public func isMatchTarget(_ value: Value) -> Bool {
		value.isObject && header(of: value.ref).payloadKind.raw == PayloadKind.matchTarget.raw
	}

	// The text of a match target.
	@inline(__always)
	func matchTargetView(_ target: ObjRef) -> MatchTargetView {
		let memory = UnsafeRawPointer(payloadPointer(target))
		let table = memory.load(fromByteOffset: MatchTargetLayout.tableOffset, as: Int.self)
		return MatchTargetView(
			bytes: (memory + MatchTargetLayout.textOffset).assumingMemoryBound(to: UInt8.self),
			byteCount: memory.load(fromByteOffset: MatchTargetLayout.byteCountOffset, as: Int.self),
			count: memory.load(fromByteOffset: MatchTargetLayout.graphemeCountOffset, as: Int.self),
			offsets: table == 0 ? nil : (memory + table).assumingMemoryBound(to: UInt32.self)
		)
	}

	/// The string object a match target was made from.
	public func source(ofMatchTarget target: ObjRef) -> Value {
		field(target, MatchTargetLayout.source)
	}

	/// Number of graphemes of the text of a match target.
	public func graphemeCount(ofMatchTarget target: ObjRef) -> Int {
		matchTargetView(target).count
	}

	/// The text between two grapheme positions of a match target.
	///
	/// - Parameters:
	///   - target: The match target.
	///   - from: The first grapheme.
	///   - to: The position after the last grapheme. Positions outside the
	///     text are clamped.
	@inline(__always)
	public func text(ofMatchTarget target: ObjRef, from: Int, to: Int) -> String {
		// Always inlined: as a plain call this method receives a copy of
		// the whole heap structure.
		let view = matchTargetView(target)
		let lower = max(0, min(from, view.count))
		let upper = max(lower, min(to, view.count))
		let start = view.byteOffset(lower)
		let buffer = UnsafeBufferPointer(start: view.bytes + start, count: view.byteOffset(upper) - start)
		return String(decoding: buffer, as: UTF8.self)
	}
}

/// The text of a regex in the form the regex instructions compare with.
public enum RegexText {
	/// The bytes of the constant `rxLiteral` names: the number of graphemes
	/// of the text as four bytes, lowest first, then the text as UTF-8 in
	/// normalization form C.
	///
	/// - Parameter text: The text of a literal as it is written.
	public static func literalConstant(_ text: String) -> [UInt8] {
		let normalized = normalize(text)
		let count = UInt32(truncatingIfNeeded: normalized.count)
		var bytes: [UInt8] = [
			UInt8(truncatingIfNeeded: count), UInt8(truncatingIfNeeded: count >> 8),
			UInt8(truncatingIfNeeded: count >> 16), UInt8(truncatingIfNeeded: count >> 24),
		]
		bytes.append(contentsOf: normalized.utf8)
		return bytes
	}

	// Normalization form C. ASCII is in that form already.
	static func normalize(_ text: String) -> String {
		for byte in text.utf8 where byte >= 0x80 {
			return text.precomposedStringWithCanonicalMapping
		}
		return text
	}
}

extension Runtime {
	/// Makes the match target of a string: the form of the text regexes are
	/// matched against.
	///
	/// - Parameter string: A string object; a container is replaced by its
	///   content.
	/// - Returns: The match target; not rooted.
	/// - Throws: ``Raise`` when the value is not a string, or the text is
	///   longer than positions can count.
	public mutating func makeMatchTarget(for string: Value) throws(Raise) -> Value {
		let source = heap.decont(string)
		guard heap.isStr(source) else {
			throw fail(.invalidOperand, "A regex can only be matched against a string, not against \(typeName(of: source))")
		}
		let text = RegexText.normalize(heap.string(of: source))

		// Everything is worked out in Swift memory first; the cell is
		// allocated when its size is known and filled without another
		// allocation.
		var bytes: [UInt8] = []
		var offsets: [UInt32] = []
		var isPlain = true
		var previous: UInt8 = 0
		for byte in text.utf8 {
			if byte >= 0x80 || (byte == 0x0A && previous == 0x0D) {
				isPlain = false
			}
			previous = byte
			bytes.append(byte)
		}
		guard bytes.count < Int(Int32.max) else {
			throw fail(.unsupported, "A regex cannot be matched against a text of \(bytes.count) bytes")
		}
		var graphemeCount = bytes.count
		if !isPlain {
			var offset = 0
			for character in text {
				offsets.append(UInt32(offset))
				offset += character.utf8.count
			}
			graphemeCount = offsets.count
			offsets.append(UInt32(offset))
		}

		let tableStart = (MatchTargetLayout.textOffset + bytes.count + 3) & ~3
		let payloadBytes = tableStart + offsets.count * MemoryLayout<UInt32>.stride
		let scope = heap.openScope()
		heap.protect(source)
		let cell = heap.allocate(
			type: .storage, fieldCount: MatchTargetLayout.fieldCount, payloadBytes: payloadBytes, payloadKind: .matchTarget)
		heap.closeScope(scope)
		heap.setField(cell, MatchTargetLayout.source, source)

		let memory = heap.payloadPointer(cell)
		memory.storeBytes(of: bytes.count, toByteOffset: MatchTargetLayout.byteCountOffset, as: Int.self)
		memory.storeBytes(of: graphemeCount, toByteOffset: MatchTargetLayout.graphemeCountOffset, as: Int.self)
		memory.storeBytes(of: isPlain ? 0 : tableStart, toByteOffset: MatchTargetLayout.tableOffset, as: Int.self)
		var index = 0
		while index < bytes.count {
			memory.storeBytes(of: bytes[index], toByteOffset: MatchTargetLayout.textOffset + index, as: UInt8.self)
			index += 1
		}
		index = 0
		while index < offsets.count {
			memory.storeBytes(of: offsets[index], toByteOffset: tableStart + index * MemoryLayout<UInt32>.stride, as: UInt32.self)
			index += 1
		}
		return .object(cell)
	}
}
