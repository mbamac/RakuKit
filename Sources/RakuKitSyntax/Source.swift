// Source text and positions in it.

/// The text of one compilation unit, addressed by Unicode scalar offsets.
///
/// The parser needs constant-time random access and cheap lookahead, which
/// `String` indices do not give; scalars are also the unit in which escape
/// sequences and operator symbols are defined.
public struct Source: Sendable {
	/// The name shown in diagnostics: a file path, or `-e` for code given on the command line.
	public let name: String

	/// The text as Unicode scalars.
	public let scalars: [Unicode.Scalar]

	/// Offsets at which lines start; the first entry is always 0.
	private let lineStarts: [Int]

	/// The longest text, in scalars, that ``text(in:)`` checks for being pure ASCII.
	private static let shortTextLimit = 64

	/// Creates a source from program text.
	/// - Parameters:
	///   - text: The program text.
	///   - name: The name shown in diagnostics.
	public init(_ text: String, name: String = "-e") {
		self.name = name
		let scalars = Array(text.unicodeScalars)
		self.scalars = scalars
		var starts = [0]
		var index = 0
		while index < scalars.count {
			let scalar = scalars[index]
			index += 1
			if scalar == "\r" {
				// A carriage return and a line feed together end one line.
				if index < scalars.count && scalars[index] == "\n" {
					index += 1
				}
				starts.append(index)
			} else if CharacterClass.isVerticalWhitespace(scalar) {
				starts.append(index)
			}
		}
		lineStarts = starts
	}

	/// The number of scalars in the text.
	public var count: Int {
		return scalars.count
	}

	/// The text between two scalar offsets. Offsets outside the text are clamped.
	public func text(in range: Range<Int>) -> String {
		let lower = max(0, min(range.lowerBound, scalars.count))
		let upper = max(lower, min(range.upperBound, scalars.count))
		let length = upper - lower
		// Identifiers and variable names dominate the calls and are short
		// ASCII: their scalars are their UTF-8 bytes, so the string can be
		// filled in place instead of grown one scalar at a time.
		if length <= Source.shortTextLimit {
			var isASCII = true
			for index in lower..<upper where scalars[index].value >= 0x80 {
				isASCII = false
				break
			}
			if isASCII {
				return String(unsafeUninitializedCapacity: length) { buffer in
					for offset in 0..<length {
						buffer[offset] = UInt8(truncatingIfNeeded: scalars[lower + offset].value)
					}
					return length
				}
			}
		}
		var view = String.UnicodeScalarView()
		view.append(contentsOf: scalars[lower..<upper])
		return String(view)
	}

	/// The text covered by a source range.
	public func text(in range: SourceRange) -> String {
		return text(in: range.lowerBound..<range.upperBound)
	}

	/// The one-based number of the line that contains a scalar offset.
	public func line(at offset: Int) -> Int {
		return lineIndex(at: offset) + 1
	}

	/// The one-based column of a scalar offset within its line.
	public func column(at offset: Int) -> Int {
		return offset - lineStarts[lineIndex(at: offset)] + 1
	}

	/// The offset at which the line containing `offset` starts.
	public func lineStart(at offset: Int) -> Int {
		return lineStarts[lineIndex(at: offset)]
	}

	private func lineIndex(at offset: Int) -> Int {
		var low = 0
		var high = lineStarts.count - 1
		while low < high {
			let middle = (low + high + 1) / 2
			if lineStarts[middle] <= offset {
				low = middle
			} else {
				high = middle - 1
			}
		}
		return low
	}
}

/// A half-open range of scalar offsets in a ``Source``.
public struct SourceRange: Hashable, Sendable {
	/// The offset of the first scalar.
	public var lowerBound: Int

	/// The offset just past the last scalar.
	public var upperBound: Int

	/// Creates a range from two scalar offsets.
	public init(_ lowerBound: Int, _ upperBound: Int) {
		self.lowerBound = lowerBound
		self.upperBound = upperBound
	}

	/// The number of scalars covered.
	public var count: Int {
		return upperBound - lowerBound
	}

	/// The smallest range that covers both this range and another one.
	public func union(_ other: SourceRange) -> SourceRange {
		return SourceRange(min(lowerBound, other.lowerBound), max(upperBound, other.upperBound))
	}
}
