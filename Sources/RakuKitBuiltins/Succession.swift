// `.succ` and `.pred` of the types `++` and `--` ask for: `Str` and `Bool`.

import RakuKitCore

enum Succession {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("succ", to: .int, intSucc)
		runtime.addMethod("pred", to: .int, intPred)
		runtime.addMethod("succ", to: .str, strSucc)
		runtime.addMethod("pred", to: .str, strPred)
		runtime.addMethod("succ", to: .bool, boolSucc)
		runtime.addMethod("pred", to: .bool, boolPred)
		runtime.addMethod("succ", to: .num, numSucc)
		runtime.addMethod("pred", to: .num, numPred)
	}

	// `Num.succ` and `.pred`: one more and one less.
	static func numSucc(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.num(try numValue(&runtime, arguments[0], "succ") + 1)
	}

	static func numPred(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.num(try numValue(&runtime, arguments[0], "pred") - 1)
	}

	static func numValue(_ runtime: inout Runtime, _ invocant: Value, _ method: String) throws(Raise) -> Double {
		let value = runtime.heap.decont(invocant)
		if value.isNum || value.isNativeNum {
			return value.numValue
		}
		// The number of an instance of a class derived from `Num`.
		let number = runtime.plainNum(value)
		guard number.isNum else {
			throw Support.typeObjectInvocant(&runtime, method, "Num", value)
		}
		return number.numValue
	}

	// `Int.succ` and `.pred`. Only a type object needs the method: `++` on a
	// defined `Int` is done by the operator itself.
	static func intSucc(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try intStep(&runtime, arguments[0], by: 1)
	}

	static func intPred(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try intStep(&runtime, arguments[0], by: -1)
	}

	static func intStep(_ runtime: inout Runtime, _ invocant: Value, by delta: Int64) throws(Raise) -> Value {
		let value = runtime.heap.decont(invocant)
		guard runtime.heap.isDefined(value) else {
			throw runtime.raise(
				.numericUninitialized,
				"Use of uninitialized value of type \(runtime.typeName(of: value)) in numeric context"
			)
		}
		if value.isInt {
			let (sum, overflow) = value.intValue.addingReportingOverflow(delta)
			if !overflow {
				return .int(sum)
			}
		}
		return runtime.intAdd(value, .int(delta))
	}

	static func strSucc(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isStr(invocant) else {
			throw Support.typeObjectInvocant(&runtime, "succ", "Str", invocant)
		}
		let text = runtime.heap.string(of: invocant)
		guard let next = StringStep.successor(of: text) else {
			return invocant
		}
		return try Support.makeText(&runtime, next, like: invocant)
	}

	static func strPred(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isStr(invocant) else {
			throw Support.typeObjectInvocant(&runtime, "pred", "Str", invocant)
		}
		let text = runtime.heap.string(of: invocant)
		switch StringStep.predecessor(of: text) {
		case .unchanged:
			return invocant
		case .changed(let previous):
			return try Support.makeText(&runtime, previous, like: invocant)
		case .outOfRange:
			throw runtime.asFailure(runtime.fail(.invalidOperand, "Decrement out of range"))
		}
	}

	// The successor of either truth value is True, the predecessor False.
	static func boolSucc(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.bool(true)
	}

	static func boolPred(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		.bool(false)
	}
}

/// The step of a string to the next or previous one, as `++` and `--` do.
///
/// Only the part before the first `.` takes part, so that `foo.txt` becomes
/// `fop.txt`. Its last character has to be a stepping character, otherwise
/// the string stays as it is. Stepping characters form ranges (`0`–`9`,
/// `A`–`Z`, `a`–`z`); a character at the end of its range wraps around and
/// carries into the stepping character to its left. A carry out of the
/// leftmost one (or into a character that does not step) inserts a new
/// character of the same range: `az` → `ba`, `Zz` → `AAa`, `-9` → `-10`.
/// A borrow out of the leftmost one is an error: `a` and `0` have no
/// predecessor.
///
/// The ranges are the Latin, Greek, Cyrillic and Hebrew alphabets, the
/// decimal digits of the scripts that have a run of ten, and the
/// superscript and subscript digits.
enum StringStep {
	struct Range {
		/// The characters of the range, in order.
		let members: [Unicode.Scalar]
		// What a carry out of this range inserts on the left: the digit one
		// for digits (9 → 10), the first letter for letters (z → aa).
		let carry: Unicode.Scalar

		var first: Unicode.Scalar { members[0] }
		var last: Unicode.Scalar { members[members.count - 1] }
	}

	// A run of consecutive code points, without the ones listed as gaps.
	static func run(_ start: UInt32, _ end: UInt32, skipping gaps: [UInt32] = [], carryIndex: Int) -> Range {
		var members: [Unicode.Scalar] = []
		for code in start...end where !gaps.contains(code) {
			members.append(Unicode.Scalar(code)!)
		}
		return Range(members: members, carry: members[carryIndex])
	}

	// The first code point of each run of ten decimal digits that steps.
	static let digitRuns: [UInt32] = [
		0x30, 0x660, 0x6F0, 0x7C0, 0x966, 0x9E6, 0xA66, 0xAE6, 0xB66, 0xBE6, 0xC66, 0xCE6, 0xD66, 0xDE6,
		0xE50, 0xED0, 0xF20, 0x1040, 0x1090, 0x17E0, 0x1810, 0x1946, 0x19D0, 0x1A80, 0x1A90, 0x1B50,
		0x1BB0, 0x1C40, 0x1C50, 0xA620, 0xA8D0, 0xA900, 0xA9D0, 0xA9F0, 0xAA50, 0xABF0, 0xFF10,
	]

	static let ranges: [Range] = {
		var result = [
			run(0x41, 0x5A, carryIndex: 0),
			run(0x61, 0x7A, carryIndex: 0),
			// The Greek capitals have no final sigma.
			run(0x391, 0x3A9, skipping: [0x3A2], carryIndex: 0),
			run(0x3B1, 0x3C9, skipping: [0x3C2], carryIndex: 0),
			run(0x410, 0x42F, carryIndex: 0),
			run(0x430, 0x44F, carryIndex: 0),
			run(0x5D0, 0x5EA, carryIndex: 0),
			run(0x2080, 0x2089, carryIndex: 1),
		]
		for start in digitRuns {
			result.append(run(start, start + 9, carryIndex: 1))
		}
		// The superscript digits one to three live in Latin-1.
		let superscripts: [UInt32] = [0x2070, 0xB9, 0xB2, 0xB3, 0x2074, 0x2075, 0x2076, 0x2077, 0x2078, 0x2079]
		result.append(Range(members: superscripts.map { Unicode.Scalar($0)! }, carry: Unicode.Scalar(0xB9)!))
		return result
	}()

	enum Predecessor: Equatable {
		case unchanged
		case changed(String)
		case outOfRange
	}

	static func rangeContaining(_ character: Character) -> Range? {
		let scalars = character.unicodeScalars
		guard scalars.count == 1, let scalar = scalars.first else {
			return nil
		}
		return ranges.first { $0.members.contains(scalar) }
	}

	static func scalar(of character: Character) -> Unicode.Scalar {
		character.unicodeScalars[character.unicodeScalars.startIndex]
	}

	// The member of the range of a character next to it (`delta` 1) or
	// before it (-1); the character is a member and not at that end.
	static func shifted(_ scalar: Unicode.Scalar, by delta: Int, in range: Range) -> Character {
		let index = range.members.firstIndex(of: scalar) ?? 0
		return Character(range.members[index + delta])
	}

	// The characters taking part and the index of the last of them, or nil
	// when the string does not step.
	static func steppingPart(of text: String) -> ([Character], Int)? {
		let characters = Array(text)
		let end = characters.firstIndex(of: ".") ?? characters.count
		guard end > 0, rangeContaining(characters[end - 1]) != nil else {
			return nil
		}
		return (characters, end - 1)
	}

	/// The next string, or nil when the string does not change.
	static func successor(of text: String) -> String? {
		guard let part = steppingPart(of: text) else {
			return nil
		}
		var (characters, index) = part
		while true {
			guard let range = rangeContaining(characters[index]) else {
				return nil
			}
			let current = scalar(of: characters[index])
			if current != range.last {
				characters[index] = shifted(current, by: 1, in: range)
				return String(characters)
			}
			characters[index] = Character(range.first)
			if index > 0 && rangeContaining(characters[index - 1]) != nil {
				index -= 1
				continue
			}
			characters.insert(Character(range.carry), at: index)
			return String(characters)
		}
	}

	/// The previous string.
	static func predecessor(of text: String) -> Predecessor {
		guard let part = steppingPart(of: text) else {
			return .unchanged
		}
		var (characters, index) = part
		while true {
			guard let range = rangeContaining(characters[index]) else {
				return .outOfRange
			}
			let current = scalar(of: characters[index])
			if current != range.first {
				characters[index] = shifted(current, by: -1, in: range)
				return .changed(String(characters))
			}
			characters[index] = Character(range.last)
			if index == 0 {
				return .outOfRange
			}
			index -= 1
		}
	}
}
