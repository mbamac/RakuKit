// `method ^m`: a method of the metaobject of a class. How it is called, who
// inherits it, overriding it and the built-in operations, `augment`, and what
// is refused.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: a method of the metaobject")
struct MetaMethodProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class K { method ^m($t) { "m of " ~ $t.^name } }; say K.^m; say K.new.^m; say K.HOW.m(K)"#, "m of K\nm of K\nm of K\n"),
		PrintedCase(#"class K { method ^m($t, $x) { "$x" ~ $t.^name } }; say K.^m(1), K.HOW.m(K, 2)"#, "1K2K\n"),
		PrintedCase(#"class K { method ^m($t) { self.^name.defined } }; say K.^m"#, "True\n"),
		PrintedCase(#"class K { method ^m($t) { $t.^name } }; class L is K { }; say L.^m, " ", L.new.^m"#, "L L\n"),
		PrintedCase(#"class K { method ^m($t) { "K" } }; class L is K { method ^m($t) { "L" } }; say K.^m, L.^m"#, "KL\n"),
		PrintedCase(#"class K { method ^m($t) { "K" } }; class L is K { method ^m($t) { "L-" ~ callsame } }; say L.^m"#, "L-K\n"),
		// A built-in operation of the metaobject may be replaced.
		PrintedCase(#"class K { method ^name($t) { "other" } }; say K.^name, " ", K.new.^name"#, "other other\n"),
		PrintedCase(#"class K { method ^parameterize($t, $x) { "$x" } }; say K[5]"#, "5\n"),
		// The class itself and the lists of its methods do not see it.
		PrintedCase(#"class K { method ^m($t) { } }; try K.m; say $!.^name; say K.^can("m").elems, K.^methods.map(*.name).grep("m").elems"#, "X::Method::NotFound\n00\n"),
		PrintedCase(#"class K { method ^m($t) { "x" } }; say K.HOW.^name.split("::").tail"#, "ClassHOW\n"),
		PrintedCase(#"use MONKEY-TYPING; class K { }; augment class K { method ^n($t) { "n " ~ $t.^name } }; say K.^n"#, "n K\n"),
		PrintedCase(#"use MONKEY-TYPING; class K { }; class L is K { }; augment class K { method ^n($t) { $t.^name } }; say L.^n"#, "L\n"),
	]

	@Test("calls, inheritance and augment", arguments: MetaMethodProgramTests.cases)
	func metaMethods(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"class K { method ^m($t) { }; method ^m($t) { } }"#, "X::Comp::AdHoc", "Package 'K' already has a meta-method 'm'"),
		RaisedCase(#"use MONKEY-TYPING; class K { method ^m($t) { } }; augment class K { method ^m($t) { } }"#, "X::Comp::AdHoc", "Package 'K' already has a meta-method 'm'"),
		RaisedCase(#"role R { method ^m($t) { } }"#, "X::NYI", nil),
		RaisedCase(#"module M { method ^m($t) { } }"#, "X::NYI", nil),
		RaisedCase(#"class K { submethod ^m($t) { } }"#, "X::NYI", nil),
		RaisedCase(#"class K { multi method ^m($t) { } }"#, "X::NYI", nil),
	]

	@Test("duplicates and the forms that are refused", arguments: MetaMethodProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
