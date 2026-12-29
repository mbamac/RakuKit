// The type `Version`: a version written `v1.2.3`, `v6.d`, `v1.*` or
// `v1.2+`, made by `Version.new` from its text.

import RakuKitCore

/// Field indices of a `Version`.
enum VersionLayout {
	/// The parts, a `List`: an `Int` for each run of digits, a `Str` for
	/// each run of letters, and the `Str` `*` for a part that matches
	/// anything.
	static let parts = 0
	/// 1 for a version that ends in `+` (it and anything above it), -1 for
	/// one that ends in `-` (it and anything below it), otherwise 0.
	static let plus = 1
	/// The text of the version without the `v`, a `Str`: the parts joined
	/// by dots, then the `+` or `-`.
	static let text = 2
	static let fieldCount = 3
}

enum Versions {
	static let typeName = "Version"
	/// The part that matches any part.
	static let star = "*"

	static func install(into runtime: inout Runtime) {
		guard let type = try? runtime.defineType(name: typeName, parents: [.any]) else {
			fatalError("RakuKit: the type \(typeName) cannot be defined")
		}
		runtime.addMethod("new", to: type, versionNew)
		runtime.addMethod("Str", to: type, versionStr)
		runtime.addMethod("gist", to: type, versionGist)
		runtime.addMethod("raku", to: type, versionRaku)
		runtime.addMethod("parts", to: type, versionParts)
		runtime.addMethod("plus", to: type, versionPlus)
		runtime.addMethod("minus", to: type, versionMinus)
		runtime.addMethod("whatever", to: type, versionWhatever)
		runtime.addMethod("Version", to: type, versionVersion)
		runtime.addMethod("ACCEPTS", to: type, versionAccepts)
	}

	// `Str.Version`: the version the text reads as, as `Version.new`
	// makes it.
	static func strVersion(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "Version", &runtime)
		guard let type = runtime.findType(named: typeName) else {
			throw runtime.fail(.invalidOperand, "The type \(typeName) is missing")
		}
		let source = try runtime.stringify(runtime.heap.decont(arguments[0]))
		if source == star {
			return make(&runtime, type: type, Description(parts: [.word(star)], plus: -1, text: star))
		}
		return make(&runtime, type: type, describe(source))
	}

	// Registered behind everything else, so that the native functions
	// registered before keep their numbers.
	static func installOrder(into runtime: inout Runtime) {
		runtime.registerRoutine(Runtime.objectOrderRoutineName, versionOrder)
		// A text says itself which version it is: what a place typed
		// `Version()` asks a `Str` it is handed.
		runtime.addMethod("Version", to: .str, strVersion)
	}

	// The order the numeric comparisons (`==`, `<` …) use for two
	// versions: the one `cmp` gives. `Nil` for anything else.
	static func versionOrder(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2, isVersion(runtime, arguments[0]), isVersion(runtime, arguments[1]) else {
			return runtime.nilValue
		}
		return .int(Int64(compare(&runtime, arguments[0], arguments[1])))
	}

	// MARK: Reading the text

	/// One part as read from the text.
	enum Part {
		/// A run of decimal digits: their values, most significant first.
		case number([UInt8])
		/// A run of letters and underscores, or the star.
		case word(String)
	}

	/// What a version text says.
	struct Description {
		var parts: [Part] = []
		var plus = 0
		var text = ""
	}

	/// Reads a version from its text. A `*` is a part of its own, each run
	/// of decimal digits a number, each run of letters and underscores a
	/// word; every other character only separates parts. A text that ends
	/// in `+` or `-` says so in the sign. The text kept is the parts as
	/// written, joined by dots, with the sign after them.
	static func describe(_ source: String) -> Description {
		let characters = Array(source)
		var result = Description()
		var pieces: [String] = []
		var index = 0
		while index < characters.count {
			let character = characters[index]
			if character == "*" {
				result.parts.append(.word(star))
				pieces.append(star)
				index += 1
			} else if NumberReader.digitValue(character, radix: 10) != nil {
				var digits: [UInt8] = []
				var piece = ""
				while index < characters.count, let digit = NumberReader.digitValue(characters[index], radix: 10) {
					digits.append(UInt8(digit))
					piece.append(characters[index])
					index += 1
				}
				result.parts.append(.number(digits))
				pieces.append(piece)
			} else if isWordCharacter(character) {
				var piece = ""
				while index < characters.count && isWordCharacter(characters[index]) {
					piece.append(characters[index])
					index += 1
				}
				result.parts.append(.word(piece))
				pieces.append(piece)
			} else {
				index += 1
			}
		}
		if let last = characters.last {
			result.plus = last == "+" ? 1 : (last == "-" ? -1 : 0)
		}
		result.text = pieces.joined(separator: ".")
		if !pieces.isEmpty && result.plus != 0, let last = characters.last {
			result.text.append(last)
		}
		return result
	}

	static func isWordCharacter(_ character: Character) -> Bool {
		if character == "_" {
			return true
		}
		guard let scalar = character.unicodeScalars.first else {
			return false
		}
		return scalar.properties.isAlphabetic
	}

	// MARK: Making versions

	static func versionType(_ runtime: borrowing Runtime) -> TypeID? {
		runtime.findType(named: typeName)
	}

	/// Tells whether a value is a `Version` that is not a type object.
	static func isVersion(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		guard value.isObject, !runtime.heap.header(of: value.ref).isTypeObject, let type = versionType(runtime) else {
			return false
		}
		return runtime.types.isSubtype(runtime.heap.typeID(of: value), of: type)
	}

	/// Makes a `Version` of the given type from a description.
	///
	/// - Returns: The version; not rooted.
	static func make(_ runtime: inout Runtime, type: TypeID, _ description: Description) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let parts = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: description.parts.count))
		for part in description.parts {
			// Each part is pushed before the next one is made.
			switch part {
			case .number(let digits):
				runtime.listPush(parts, runtime.makeInt(digits: digits, radix: 10, negative: false))
			case .word(let word):
				runtime.listPush(parts, runtime.heap.makeStr(word))
			}
		}
		let text = runtime.heap.keep(runtime.heap.makeStr(description.text))
		let object = runtime.heap.allocate(type: type, fieldCount: VersionLayout.fieldCount)
		runtime.heap.setField(object, VersionLayout.parts, parts)
		runtime.heap.setField(object, VersionLayout.plus, .int(Int64(description.plus)))
		runtime.heap.setField(object, VersionLayout.text, text)
		return .object(object)
	}

	// `Version.new(TEXT)`: the version the text describes. Without an
	// argument, and for a text without parts, the empty version, which
	// keeps only a final `+` or `-`. The star alone, as text or as `*`, is
	// the version that matches every version and is below every other.
	static func versionNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count <= 2 else {
			throw runtime.fail(.wrongArgumentCount, "Version.new takes 0 or 1 arguments, but got \(arguments.count - 1)")
		}
		let invocant = arguments[0]
		let type = runtime.heap.typeID(of: invocant)
		guard arguments.count == 2 else {
			return make(&runtime, type: type, Description())
		}
		let argument = runtime.heap.decont(arguments[1])
		if argument.isObject && runtime.heap.typeID(of: argument) == .whatever {
			return make(&runtime, type: type, Description(parts: [.word(star)], plus: -1, text: star))
		}
		let source = try runtime.stringify(argument)
		if source == star {
			return make(&runtime, type: type, Description(parts: [.word(star)], plus: -1, text: star))
		}
		return make(&runtime, type: type, describe(source))
	}

	// MARK: Reading versions

	static func text(_ runtime: borrowing Runtime, _ version: Value) -> String {
		runtime.heap.string(of: runtime.heap.field(version.ref, VersionLayout.text))
	}

	static func plus(_ runtime: borrowing Runtime, _ version: Value) -> Int64 {
		runtime.heap.field(version.ref, VersionLayout.plus).intValue
	}

	static func parts(_ runtime: borrowing Runtime, _ version: Value) -> [Value] {
		ListOrdering.values(runtime, of: runtime.heap.field(version.ref, VersionLayout.parts))
	}

	static func isStar(_ runtime: borrowing Runtime, _ part: Value) -> Bool {
		runtime.heap.isStr(part) && runtime.heap.string(of: part) == star
	}

	/// Compares two parts: numbers by value, words by their characters, a
	/// number and a word by their text.
	static func comparePart(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) -> Int {
		let leftIsText = runtime.heap.isStr(lhs)
		let rightIsText = runtime.heap.isStr(rhs)
		if !leftIsText && !rightIsText {
			return runtime.intCompare(lhs, rhs)
		}
		let left = leftIsText ? runtime.heap.string(of: lhs) : runtime.intDecimalString(lhs)
		let right = rightIsText ? runtime.heap.string(of: rhs) : runtime.intDecimalString(rhs)
		return ListOrdering.compareText(left, right)
	}

	/// The order of two versions: part by part from the left, a missing
	/// part counting as 0 and a word as below any number; then the sign,
	/// `-` below none below `+`.
	///
	/// - Returns: -1, 0 or 1.
	static func compare(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) -> Int {
		if lhs == rhs {
			return 0
		}
		let left = parts(runtime, lhs)
		let right = parts(runtime, rhs)
		var index = 0
		while index < max(left.count, right.count) {
			let a = index < left.count ? left[index] : .int(0)
			let b = index < right.count ? right[index] : .int(0)
			let aIsText = runtime.heap.isStr(a)
			let bIsText = runtime.heap.isStr(b)
			let order: Int
			if aIsText && !bIsText {
				order = -1
			} else if !aIsText && bIsText {
				order = 1
			} else {
				order = comparePart(&runtime, a, b)
			}
			if order != 0 {
				return order
			}
			index += 1
		}
		let x = plus(runtime, lhs)
		let y = plus(runtime, rhs)
		return x < y ? -1 : (x == y ? 0 : 1)
	}

	/// Two versions are equivalent when they have the same type and the
	/// same text, or compare as equal (`v1.2` and `v1.2.0`).
	static func equivalent(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) -> Bool {
		if runtime.heap.typeID(of: lhs) != runtime.heap.typeID(of: rhs) {
			return false
		}
		return text(runtime, lhs) == text(runtime, rhs) || compare(&runtime, lhs, rhs) == 0
	}

	/// Two versions are the same value when they have the same type and
	/// the same text.
	static func identical(_ runtime: borrowing Runtime, _ lhs: Value, _ rhs: Value) -> Bool {
		runtime.heap.typeID(of: lhs) == runtime.heap.typeID(of: rhs) && text(runtime, lhs) == text(runtime, rhs)
	}

	// MARK: Methods

	static func versionStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard isVersion(runtime, invocant) else {
			throw Support.typeObjectInvocant(&runtime, "Str", typeName, invocant)
		}
		return runtime.heap.field(invocant.ref, VersionLayout.text)
	}

	static func versionGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard isVersion(runtime, invocant) else {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
		}
		return runtime.heap.makeStr("v" + text(runtime, invocant))
	}

	// `.raku`: the literal for a version that starts with a digit,
	// otherwise the constructor call.
	static func versionRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let name = runtime.typeName(of: invocant)
		guard isVersion(runtime, invocant) else {
			return runtime.heap.makeStr(name)
		}
		let shown = text(runtime, invocant)
		guard let first = shown.unicodeScalars.first else {
			return runtime.heap.makeStr("\(name).new")
		}
		if first.value >= 0x30 && first.value <= 0x39 {
			return runtime.heap.makeStr("v" + shown)
		}
		return runtime.heap.makeStr("\(name).new('\(shown)')")
	}

	static func versionParts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = try defined(&runtime, arguments, "parts")
		return runtime.heap.field(invocant.ref, VersionLayout.parts)
	}

	static func versionPlus(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = try defined(&runtime, arguments, "plus")
		return .bool(plus(runtime, invocant) == 1)
	}

	static func versionMinus(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = try defined(&runtime, arguments, "minus")
		return .bool(plus(runtime, invocant) == -1)
	}

	// `.whatever`: whether a part is the star.
	static func versionWhatever(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = try defined(&runtime, arguments, "whatever")
		for part in parts(runtime, invocant) where isStar(runtime, part) {
			return .bool(true)
		}
		return .bool(false)
	}

	static func versionVersion(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.decont(arguments[0])
	}

	// Smartmatch against a version. The topic matches when, part by part,
	// it equals the version; the parts the version does not have and its
	// star parts match anything, a part the topic does not have counts as
	// 0. A version with `+` also takes a topic above it, one with `-` a
	// topic below it, decided by the first part that differs.
	static func versionAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "ACCEPTS", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return try TypeAndEquivalence.typeAccepts(&runtime, invocant, arguments[1])
		}
		let topic = runtime.heap.decont(arguments[1])
		guard isVersion(runtime, topic) else {
			return .bool(try ValueIdentity.identical(&runtime, invocant, topic))
		}
		let own = parts(runtime, invocant)
		let other = parts(runtime, topic)
		let sign = plus(runtime, invocant)
		var index = 0
		while index < max(own.count, other.count) {
			defer { index += 1 }
			guard index < own.count, !isStar(runtime, own[index]) else {
				continue
			}
			let part = index < other.count ? other[index] : .int(0)
			if isStar(runtime, part) {
				continue
			}
			let order = comparePart(&runtime, part, own[index])
			if order > 0 {
				return .bool(sign > 0)
			}
			if order < 0 {
				return .bool(sign < 0)
			}
		}
		return .bool(true)
	}

	// The invocant of a method that needs a defined version.
	static func defined(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard isVersion(runtime, invocant) else {
			throw Support.typeObjectInvocant(&runtime, method, typeName, invocant)
		}
		return invocant
	}
}
