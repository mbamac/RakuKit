// `.fmt` of pairs, hashes and lists of pairs, `chr` out of range,
// `minpairs` and `maxpairs`, the first pieces of `Date` and `DateTime`, and
// the text of a metaobject.
//
// Expected values come from running the language. Nothing here depends on the
// time the test runs at.

import Testing

@Suite("Programs: fmt of pairs and hashes")
struct PairFormatProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (a => 1).fmt('%s: %s')"#, "a: 1\n"),
		PrintedCase(#"say (a => 1).fmt"#, "a\t1\n"),
		PrintedCase(#"my %h = a => 1; say %h.fmt('%s=%s')"#, "a=1\n"),
		PrintedCase(#"my %h = a => 1; say %h.fmt"#, "a\t1\n"),
		PrintedCase(#"my %h = a => 1, b => 2; say %h.fmt('%s%s', ' ').words.sort.join(',')"#, "a1,b2\n"),
		PrintedCase(#"say Map.new((a => 1)).fmt('%s/%s')"#, "a/1\n"),
		PrintedCase(#"say (a => 1, b => 2).fmt('%s=%s', ' ')"#, "a=1 b=2\n"),
		PrintedCase(#"say (a => 1, b => 2).fmt('<%s>', ',')"#, "<a\t1>,<b\t2>\n"),
		PrintedCase(#"say ().fmt('%s %s').raku"#, "\"\"\n"),
	]

	@Test("a pair gives the key and the value", arguments: PairFormatProgramTests.cases)
	func format(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: ord, chr, minpairs and maxpairs")
struct OrdChrAndExtremePairProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say ''.ord.raku, ' ', ord('a'), ' ', chr(97)"#, "Nil 97 a\n"),
		PrintedCase(#"say <a b c b>.Bag.maxpairs"#, "(b => 2)\n"),
		PrintedCase(#"say %(a => 1, b => 3, c => 3).maxpairs.map(*.key).sort"#, "(b c)\n"),
		PrintedCase(#"say (3, 1, 2, 1).minpairs"#, "(1 => 1 3 => 1)\n"),
		PrintedCase(#"say set(<a>).maxpairs, ' ', set(<a>).minpairs"#, "(a => True) (a => True)\n"),
		PrintedCase(#"say ().maxpairs"#, "()\n"),
	]

	@Test("values", arguments: OrdChrAndExtremePairProgramTests.cases)
	func values(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"chr(0x110000)"#, "X::AdHoc", nil),
		RaisedCase(#"chr(-1)"#, "X::AdHoc", nil),
		RaisedCase(#"(0x110000,).chrs"#, "X::AdHoc", nil),
		RaisedCase(#"0xD800.chr"#, "X::AdHoc", nil),
	]

	@Test("a code point that does not exist", arguments: OrdChrAndExtremePairProgramTests.errorCases)
	func outOfRange(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: Date, DateTime and the text of a metaobject")
struct DateAndMetaobjectTextProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $d = Date.new(2024, 3, 5); say $d; say $d.year, ' ', $d.month, ' ', $d.day; say $d.raku; say $d ~~ Dateish"#, "2024-03-05\n2024 3 5\nDate.new(2024,3,5)\nTrue\n"),
		PrintedCase(#"say Date.new(year => 2024, month => 1, day => 2), ' ', ~Date.new(2024, 12, 31)"#, "2024-01-02 2024-12-31\n"),
		PrintedCase(#"say Date.new(2024, 1, 1) === Date.new(2024, 1, 1), ' ', Date.new(2024, 1, 1) === Date.new(2024, 1, 2)"#, "True False\n"),
		PrintedCase(#"say Date, ' ', DateTime"#, "(Date) (DateTime)\n"),
		PrintedCase(#"my $t = DateTime.new(2024, 3, 5, 6, 7, 8); say $t; say $t.hour, ' ', $t.minute, ' ', $t.second; say $t.raku"#, "2024-03-05T06:07:08Z\n6 7 8\nDateTime.new(2024,3,5,6,7,8)\n"),
		PrintedCase(#"say DateTime.new(year => 2024)"#, "2024-01-01T00:00:00Z\n"),
		PrintedCase(#"say Date.today ~~ Date, ' ', DateTime.now ~~ DateTime"#, "True True\n"),
		PrintedCase(#"class RT67790 { }; say RT67790.HOW.raku"#, "RT67790.HOW\n"),
		PrintedCase(#"role R { }; say R.HOW.raku, ' ', Int.HOW.raku"#, "R.HOW Int.HOW\n"),
	]

	@Test("fields and texts", arguments: DateAndMetaobjectTextProgramTests.cases)
	func texts(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
