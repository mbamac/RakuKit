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
		return runtime.heap.makeStr(next)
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
			return runtime.heap.makeStr(previous)
		case .outOfRange:
			throw runtime.fail(.invalidOperand, "Decrement out of range")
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
/// Only the ASCII ranges are implemented so far; other scripts' letters and
/// digits do not step yet.
enum StringStep {
	struct Range {
		let first: Unicode.Scalar
		let last: Unicode.Scalar
		// What a carry out of this range inserts on the left: `1` for digits
		// (9 → 10), the first letter for letters (z → aa).
		let carry: Unicode.Scalar
	}

	static let ranges: [Range] = [
		Range(first: "0", last: "9", carry: "1"),
		Range(first: "A", last: "Z", carry: "A"),
		Range(first: "a", last: "z", carry: "a"),
	]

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
		return ranges.first { $0.first.value <= scalar.value && scalar.value <= $0.last.value }
	}

	static func scalar(of character: Character) -> Unicode.Scalar {
		character.unicodeScalars[character.unicodeScalars.startIndex]
	}

	static func shifted(_ scalar: Unicode.Scalar, by delta: Int32) -> Character {
		Character(Unicode.Scalar(UInt32(Int32(scalar.value) + delta))!)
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
				characters[index] = shifted(current, by: 1)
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
				characters[index] = shifted(current, by: -1)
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
