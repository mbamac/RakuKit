// Tests of the table a character class is compiled to and of the names of
// the general categories and binary properties a class can use. The layout of
// the table is part of the contract between the regex compiler and the
// engine: 32-bit words in little-endian order, the number of terms first.

import RakuKitCore
import Testing

/// The bytes of a list of 32-bit words, least significant byte first.
private func littleEndian(_ words: [UInt32]) -> [UInt8] {
	var result: [UInt8] = []
	for word in words {
		for shift in stride(from: 0, to: 32, by: 8) {
			result.append(UInt8((word >> UInt32(shift)) & 0xFF))
		}
	}
	return result
}

struct CategoryCase: Sendable, CustomTestStringConvertible {
	let name: String
	let mask: UInt32?

	init(_ name: String, _ mask: UInt32?) {
		self.name = name
		self.mask = mask
	}

	var testDescription: String { name }
}

private let categoryCases: [CategoryCase] = [
	CategoryCase("Lu", 1 << 0),
	CategoryCase("Ll", 1 << 1),
	CategoryCase("Lt", 1 << 2),
	CategoryCase("Lm", 1 << 3),
	CategoryCase("Lo", 1 << 4),
	// A group of categories is the union of its members.
	CategoryCase("L", 0b11111),
	CategoryCase("LC", 0b111),
	CategoryCase("Mn", 1 << 5),
	CategoryCase("Nd", 1 << 8),
	// Long names, in any case, with underscores or hyphens that do not count.
	CategoryCase("Letter", 0b11111),
	CategoryCase("Uppercase_Letter", 1 << 0),
	CategoryCase("uppercase-letter", 1 << 0),
	CategoryCase("lu", 1 << 0),
	// Not a general category.
	CategoryCase("Alphabetic", nil),
	CategoryCase("Latin", nil),
	CategoryCase("", nil),
	CategoryCase("X", nil),
]

struct PropertyCase: Sendable, CustomTestStringConvertible {
	let name: String
	let property: RegexBinaryProperty?

	init(_ name: String, _ property: RegexBinaryProperty?) {
		self.name = name
		self.property = property
	}

	var testDescription: String { name }
}

private let propertyCases: [PropertyCase] = [
	PropertyCase("Alphabetic", .alphabetic),
	PropertyCase("alpha", .alphabetic),
	PropertyCase("Uppercase", .uppercase),
	PropertyCase("Lowercase", .lowercase),
	PropertyCase("White_Space", .whitespace),
	PropertyCase("Hex_Digit", .hexDigit),
	PropertyCase("ASCII_Hex_Digit", .asciiHexDigit),
	PropertyCase("Math", .math),
	PropertyCase("Dash", .dash),
	PropertyCase("Any", .any),
	PropertyCase("Quotation-Mark", .quotationMark),
	PropertyCase("Foo", nil),
	PropertyCase("L", nil),
	PropertyCase("", nil),
]

@Suite("Regex character classes: the table and the names")
struct RegexClassProgramTests {
	@Test func aClassWithoutTermsIsOneWordOfZero() {
		let program = RegexClassProgram()
		#expect(program.bytes == littleEndian([0]))
	}

	@Test func aTermOfRangesIsAHeaderACountAndPairsOfCodePoints() {
		var program = RegexClassProgram()
		program.addItems(subtracted: false, ranges: [(first: 0x61, last: 0x7A), (first: 0x30, last: 0x30)], builtins: [])
		#expect(program.bytes == littleEndian([1, 0, 4, 0x61, 0x7A, 0x30, 0x30]))
	}

	@Test func aTermTakenAwayHasBitZeroOfItsHeader() {
		var program = RegexClassProgram()
		program.addItems(subtracted: true, ranges: [(first: 0x61, last: 0x61)], builtins: [])
		#expect(program.bytes == littleEndian([1, 1, 2, 0x61, 0x61]))
	}

	@Test func aBuiltinClassInATermIsAWordWithBit31AndItsComplementFlag() {
		var program = RegexClassProgram()
		program.addItems(subtracted: false, ranges: [], builtins: [(code: .digit, negated: false), (code: .word, negated: true)])
		let digit = UInt32(RegexClassCode.digit.rawValue)
		let word = UInt32(RegexClassCode.word.rawValue)
		#expect(program.bytes == littleEndian([1, 0, 4, 0x8000_0000 | digit, 0, 0x8000_0000 | word, 1]))
	}

	@Test func aCategoryTermIsOfKindOneAndAPropertyTermOfKindTwo() {
		var program = RegexClassProgram()
		program.addCategories(subtracted: false, negated: false, mask: 0b11111)
		program.addCategories(subtracted: true, negated: true, mask: 1)
		program.addProperty(subtracted: false, negated: true, .alphabetic)
		let expected: [UInt32] = [
			3,
			(1 << 8), 1, 0b11111,
			(1 << 8) | 1 | 2, 1, 1,
			(2 << 8) | 2, 1, RegexBinaryProperty.alphabetic.rawValue,
		]
		#expect(program.bytes == littleEndian(expected))
	}

	@Test func termsKeepTheirOrder() {
		var program = RegexClassProgram()
		program.addItems(subtracted: false, ranges: [(first: 1, last: 2)], builtins: [])
		program.addItems(subtracted: true, ranges: [(first: 3, last: 4)], builtins: [])
		#expect(program.bytes == littleEndian([2, 0, 2, 1, 2, 1, 2, 3, 4]))
	}

	@Test(arguments: categoryCases)
	func aCategoryIsFoundByItsShortOrLongName(testCase: CategoryCase) {
		#expect(RegexClassProgram.categoryMask(named: testCase.name) == testCase.mask)
	}

	@Test(arguments: propertyCases)
	func aBinaryPropertyIsFoundByItsName(testCase: PropertyCase) {
		#expect(RegexBinaryProperty(name: testCase.name) == testCase.property)
	}
}
