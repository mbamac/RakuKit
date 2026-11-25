// The declarative start of a pattern, as the compiler hands it to the
// runtime.
//
// An alternation written with `|`, and the choice among the candidates of a
// `proto` regex, try first the branch whose start matches the longest text.
// "The start" is the part of a branch that is plain text and classes of
// characters: it ends at the first thing that runs code or looks around.
//
// The compiler knows the starts of the branches, but not all of them to
// the end: a start can go through a regex called by name, and which regex
// a name means in a grammar is known only when the match runs, because a
// grammar derived from another one can declare the regex anew. So the
// compiler describes each start as a small tree in which such a call is a
// leaf that carries the name, and stores the description as a constant of
// bytes; the runtime puts the automaton together when the alternation
// first runs for a grammar (`RegexAutomaton.swift`).
//
// Three kinds of constants are made:
//
// - for an alternation: the starts of its branches, in the order written;
// - for a regex that is a method: the start of its whole pattern, for the
//   alternations and `proto` regexes that reach it by name. It is a
//   constant of the method's code that no instruction names;
// - for a `proto` regex: a mark that says so. Its candidates are found by
//   their names.
//
// The words of a constant are 32 bits each: the magic number, the kind,
// the number of the place in the program (alternations only; it tells the
// automata of different alternations apart), the number of trees, and the
// trees, each node in front of its children.

/// One node of the description of a declarative start.
public indirect enum RegexPrefixNode: Sendable, Equatable {
	/// Nodes matched one after the other.
	case sequence([RegexPrefixNode])
	/// Branches of which any may match; the longest counts.
	case alternation([RegexPrefixNode])
	/// Text matched as it is: its UTF-8 bytes in normal form C and the
	/// number of its graphemes.
	case literal(bytes: [UInt8], graphemes: Int)
	/// Text matched with case or marks ignored; `constant` is what
	/// ``RegexText/literalConstant(_:)`` made of it.
	case foldedLiteral(constant: [UInt8], ignoresCase: Bool, ignoresMarks: Bool)
	/// One character of a built-in class, or one that is not of it.
	case builtinClass(RegexClassCode, negated: Bool)
	/// One character of a class described by the bytes of a
	/// ``RegexClassProgram``.
	case classProgram([UInt8], ignoresCase: Bool, ignoresMarks: Bool)
	/// A boundary; takes no character.
	case anchor(RegexAnchorCode)
	/// A built-in rule that no grammar can declare anew at this place:
	/// matched, or only looked for (`mode` 1), or required not to match
	/// (`mode` 2).
	case rule(RegexRuleCode, mode: Int)
	/// A regex called by name on the match in progress. `symbol` is the
	/// number of the symbol of the name. When the grammar has no method
	/// of the name, the built-in rule `fallback` is meant, if there is one.
	case method(symbol: UInt32, fallback: RegexRuleCode?)
	/// A node repeated, with what stands between two turns.
	case repeated(RegexPrefixNode, minimum: Int, maximum: Int?, separator: RegexPrefixNode?, allowsTrailing: Bool)
	/// The start ends here: what follows does not count.
	case end
	/// Never matches.
	case fail
	/// Matches without taking a character.
	case empty
}

/// The constants that describe declarative starts.
public enum RegexPrefix {
	/// What a constant describes.
	public enum Kind: UInt32, Sendable {
		/// The start of the pattern of a regex that is a method.
		case rule = 1
		/// A `proto` regex.
		case proto = 2
		/// The starts of the branches of an alternation.
		case alternation = 3
	}

	static var magic: UInt32 { 0x5258_5046 }
	static var headerWords: Int { 4 }
	static var unlimited: UInt32 { 0xFFFF_FFFF }
	static var noFallback: UInt32 { 0xFFFF }

	/// The bytes of a constant.
	///
	/// - Parameters:
	///   - kind: What the constant describes.
	///   - site: For an alternation, a number no other alternation of the
	///     runtime has; 0 otherwise.
	///   - trees: The starts: one per branch, one for a rule, none for a
	///     `proto` regex.
	public static func constant(_ kind: Kind, site: UInt32 = 0, trees: [RegexPrefixNode]) -> [UInt8] {
		var words: [UInt32] = [magic, kind.rawValue, site, UInt32(trees.count)]
		for tree in trees {
			write(tree, to: &words)
		}
		var bytes: [UInt8] = []
		bytes.reserveCapacity(words.count * 4)
		for word in words {
			withUnsafeBytes(of: word) { bytes.append(contentsOf: $0) }
		}
		return bytes
	}

	static func write(_ bytes: [UInt8], to words: inout [UInt32]) {
		var index = 0
		while index < bytes.count {
			var word: UInt32 = 0
			var shift: UInt32 = 0
			while shift < 32 && index < bytes.count {
				word |= UInt32(bytes[index]) << shift
				shift += 8
				index += 1
			}
			words.append(word)
		}
	}

	static func write(_ node: RegexPrefixNode, to words: inout [UInt32]) {
		switch node {
		case .sequence(let members):
			words.append(1)
			words.append(UInt32(members.count))
			for member in members {
				write(member, to: &words)
			}
		case .alternation(let branches):
			words.append(2)
			words.append(UInt32(branches.count))
			for branch in branches {
				write(branch, to: &words)
			}
		case .literal(let bytes, let graphemes):
			words.append(3)
			words.append(UInt32(bytes.count))
			words.append(UInt32(graphemes))
			write(bytes, to: &words)
		case .foldedLiteral(let constant, let ignoresCase, let ignoresMarks):
			words.append(4)
			words.append((ignoresCase ? 1 : 0) | (ignoresMarks ? 2 : 0))
			words.append(UInt32(constant.count))
			write(constant, to: &words)
		case .builtinClass(let code, let negated):
			words.append(5)
			words.append(UInt32(code.rawValue))
			words.append(negated ? 1 : 0)
		case .classProgram(let program, let ignoresCase, let ignoresMarks):
			words.append(6)
			words.append((ignoresCase ? 1 : 0) | (ignoresMarks ? 2 : 0))
			words.append(UInt32(program.count))
			write(program, to: &words)
		case .anchor(let code):
			words.append(7)
			words.append(UInt32(code.rawValue))
		case .rule(let code, let mode):
			words.append(8)
			words.append(UInt32(code.rawValue))
			words.append(UInt32(mode))
		case .method(let symbol, let fallback):
			words.append(9)
			words.append(symbol)
			words.append(fallback.map { UInt32($0.rawValue) } ?? noFallback)
		case .repeated(let atom, let minimum, let maximum, let separator, let allowsTrailing):
			words.append(10)
			words.append(UInt32(minimum))
			words.append(maximum.map { UInt32($0) } ?? unlimited)
			words.append((separator == nil ? 0 : 1) | (allowsTrailing ? 2 : 0))
			write(atom, to: &words)
			if let separator {
				write(separator, to: &words)
			}
		case .end:
			words.append(11)
		case .fail:
			words.append(12)
		case .empty:
			words.append(13)
		}
	}

	/// What a constant holds, read back.
	struct Description {
		var kind: Kind
		var site: UInt32
		var trees: [RegexPrefixNode]
	}

	// Reads the words of a constant.
	struct Reader {
		let bytes: UnsafeRawBufferPointer
		var index = 0

		var wordCount: Int { bytes.count / 4 }

		mutating func word() -> UInt32? {
			guard index < wordCount else {
				return nil
			}
			let value = bytes.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self)
			index += 1
			return value
		}

		mutating func byteRun(_ count: Int) -> [UInt8]? {
			let words = (count + 3) / 4
			guard count >= 0, index + words <= wordCount else {
				return nil
			}
			var result: [UInt8] = []
			result.reserveCapacity(count)
			var offset = index * 4
			let end = offset + count
			while offset < end {
				result.append(bytes[offset])
				offset += 1
			}
			index += words
			return result
		}

		// One node with its children; nil for words that are no node.
		mutating func node(depth: Int = 0) -> RegexPrefixNode? {
			guard depth < 512, let kind = word() else {
				return nil
			}
			switch kind {
			case 1, 2:
				guard let count = word() else {
					return nil
				}
				var members: [RegexPrefixNode] = []
				var remaining = Int(count)
				while remaining > 0 {
					guard let member = node(depth: depth + 1) else {
						return nil
					}
					members.append(member)
					remaining -= 1
				}
				return kind == 1 ? .sequence(members) : .alternation(members)
			case 3:
				guard let count = word(), let graphemes = word(), let text = byteRun(Int(count)) else {
					return nil
				}
				return .literal(bytes: text, graphemes: Int(graphemes))
			case 4:
				guard let flags = word(), let count = word(), let constant = byteRun(Int(count)) else {
					return nil
				}
				return .foldedLiteral(constant: constant, ignoresCase: flags & 1 != 0, ignoresMarks: flags & 2 != 0)
			case 5:
				guard let code = word(), let negated = word(), let known = RegexClassCode(rawValue: UInt8(truncatingIfNeeded: code)) else {
					return nil
				}
				return .builtinClass(known, negated: negated != 0)
			case 6:
				guard let flags = word(), let count = word(), let program = byteRun(Int(count)) else {
					return nil
				}
				return .classProgram(program, ignoresCase: flags & 1 != 0, ignoresMarks: flags & 2 != 0)
			case 7:
				guard let code = word(), let known = RegexAnchorCode(rawValue: UInt8(truncatingIfNeeded: code)) else {
					return nil
				}
				return .anchor(known)
			case 8:
				guard let code = word(), let mode = word(), let known = RegexRuleCode(rawValue: UInt8(truncatingIfNeeded: code)) else {
					return nil
				}
				return .rule(known, mode: Int(mode))
			case 9:
				guard let symbol = word(), let fallback = word() else {
					return nil
				}
				let rule = fallback == RegexPrefix.noFallback ? nil : RegexRuleCode(rawValue: UInt8(truncatingIfNeeded: fallback))
				return .method(symbol: symbol, fallback: rule)
			case 10:
				guard let minimum = word(), let maximum = word(), let flags = word(), let atom = node(depth: depth + 1) else {
					return nil
				}
				var separator: RegexPrefixNode? = nil
				if flags & 1 != 0 {
					guard let between = node(depth: depth + 1) else {
						return nil
					}
					separator = between
				}
				return .repeated(
					atom, minimum: Int(minimum), maximum: maximum == RegexPrefix.unlimited ? nil : Int(maximum),
					separator: separator, allowsTrailing: flags & 2 != 0)
			case 11:
				return .end
			case 12:
				return .fail
			case 13:
				return .empty
			default:
				return nil
			}
		}
	}

	// Tells whether bytes are a constant made by `constant(_:site:trees:)`,
	// and of which kind, without reading the trees.
	static func kind(of bytes: UnsafeRawBufferPointer) -> Kind? {
		guard bytes.count >= headerWords * 4, bytes.loadUnaligned(as: UInt32.self) == magic else {
			return nil
		}
		return Kind(rawValue: bytes.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
	}

	// The number of the place in the program an alternation was written at.
	static func site(of bytes: UnsafeRawBufferPointer) -> UInt32 {
		guard bytes.count >= headerWords * 4 else {
			return 0
		}
		return bytes.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
	}

	// Reads a constant back; nil for bytes that are none.
	static func read(_ bytes: UnsafeRawBufferPointer) -> Description? {
		guard let kind = RegexPrefix.kind(of: bytes) else {
			return nil
		}
		var reader = Reader(bytes: bytes)
		reader.index = 2
		guard let site = reader.word(), let count = reader.word() else {
			return nil
		}
		var trees: [RegexPrefixNode] = []
		var remaining = Int(count)
		while remaining > 0 {
			guard let tree = reader.node() else {
				return nil
			}
			trees.append(tree)
			remaining -= 1
		}
		return Description(kind: kind, site: site, trees: trees)
	}
}
