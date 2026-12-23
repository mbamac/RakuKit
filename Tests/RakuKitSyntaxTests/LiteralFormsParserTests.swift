// Tests of literal forms: lists of words in doubled angle brackets
// and guillemets, interpolation of calls and contextualizers, numbers written
// with a radix, versions, numbers that are single characters, named numbers,
// hexadecimal floating-point numbers, a single term kept as a capture, and
// characters named by sequences. None of these has a node of its own: each is
// a constant or a call of a routine of the library, and the trees below are
// that lowering. Expected values come from running the language where the
// language decides.

import RakuKitSyntax
import Testing

// MARK: - Lists of words that interpolate

@Suite("Parser: lists of words in doubled angle brackets and guillemets")
struct InterpolatingWordListParserTests {
	static let writtenCases: [TreeCase] = [
		TreeCase("<<a b>>", #"(words "a" "b")"#),
		TreeCase("«a b»", #"(words "a" "b")"#),
		TreeCase("<<a>>", #"(words "a")"#),
		TreeCase("«a»", #"(words "a")"#),
		TreeCase("<<>>", "(words)"),
		TreeCase("«»", "(words)"),
		TreeCase("<< a   b >>", #"(words "a" "b")"#),
		TreeCase("« a\tb\nc »", #"(words "a" "b" "c")"#),
		TreeCase("<<1 2.5 abc>>", #"(words "1" "2.5" "abc")"#),
		TreeCase("<<a #comment\nb>>", #"(words "a" "b")"#),
		TreeCase("say <<a b>>", #"(call say (words "a" "b"))"#),
		TreeCase("say «a b».elems", #"(call say (method elems (words "a" "b")))"#),
		TreeCase("my @w = <<a b>>", #"(my @w (= (words "a" "b")))"#),
		TreeCase("qw<a b>.elems", #"(method elems (call QUOTEWORDS (name False) (str "a") (str "b")))"#),
	]

	static let quotedCases: [TreeCase] = [
		// A quote keeps what it holds together as one word, and the list is put together when the program runs.
		TreeCase("<<a 'b c'>>", #"(call QUOTEWORDS (name True) (str "a") (str "b c"))"#),
		TreeCase("<<a \"b c\">>", #"(call QUOTEWORDS (name True) (str "a") (str "b c"))"#),
		TreeCase("«'a b' c»", #"(call QUOTEWORDS (name True) (str "a b") (str "c"))"#),
		TreeCase("<<'a'>>", #"(call QUOTEWORDS (name True) (str "a"))"#),
		TreeCase("<< \"$x\" >>", #"(call QUOTEWORDS (name True) (interp (var $x)))"#),
		TreeCase("<<\u{201C}a b\u{201D}>>", #"(call QUOTEWORDS (name True) (str "a b"))"#),
	]

	static let interpolatingCases: [TreeCase] = [
		TreeCase("<< $x >>", #"(call QUOTEWORDS (name True) (call QUOTESPLIT (interp (var $x))))"#),
		TreeCase("<<$x>>", #"(call QUOTEWORDS (name True) (call QUOTESPLIT (interp (var $x))))"#),
		TreeCase("« $x »", #"(call QUOTEWORDS (name True) (call QUOTESPLIT (interp (var $x))))"#),
		// Text next to a value is a word of its own, and every value is cut on its own.
		TreeCase("<< z$x >>", #"(call QUOTEWORDS (name True) (str "z") (call QUOTESPLIT (interp (var $x))))"#),
		TreeCase("<< $x z >>", #"(call QUOTEWORDS (name True) (call QUOTESPLIT (interp (var $x))) (str "z"))"#),
		TreeCase("<< $x$b >>", #"(call QUOTEWORDS (name True) (call QUOTESPLIT (interp (var $x))) (call QUOTESPLIT (interp (var $b))))"#),
		TreeCase("<< a $x b >>", #"(call QUOTEWORDS (name True) (str "a") (call QUOTESPLIT (interp (var $x))) (str "b"))"#),
		TreeCase("<< {21*2} >>", #"(call QUOTEWORDS (name True) (call QUOTESPLIT (interp (block (infix * (int 21) (int 2))))))"#),
		TreeCase("<< y{1}$x@a[]z >>", #"(call QUOTEWORDS (name True) (str "y") (call QUOTESPLIT (interp (block (int 1)))) (call QUOTESPLIT (interp (var $x))) (call QUOTESPLIT (interp (index (var @a)))) (str "z"))"#),
		TreeCase("<< @a[0] >>", #"(call QUOTEWORDS (name True) (call QUOTESPLIT (interp (index (var @a) (int 0)))))"#),
	]

	static let pairCases: [TreeCase] = [
		// A pair stays a pair; it is put in parentheses so that it is no named argument.
		TreeCase("<<:p(1) junk>>", #"(call QUOTEWORDS (name True) (group (pair p (group (int 1)))) (str "junk"))"#),
		TreeCase("<<:def>>", "(call QUOTEWORDS (name True) (group (pair def (name True))))"),
		TreeCase("<<a :!b>>", #"(call QUOTEWORDS (name True) (str "a") (group (pair b (name False))))"#),
	]

	static let valueOfPairCases: [TreeCase] = [
		TreeCase(":a«b c»", #"(pair a (words "b" "c"))"#),
		TreeCase(":a<<b c>>", #"(pair a (words "b" "c"))"#),
		TreeCase(":a«$x»", #"(pair a (call QUOTEWORDS (name True) (call QUOTESPLIT (interp (var $x)))))"#),
	]

	@Test("words that are all written out are the node of words", arguments: InterpolatingWordListParserTests.writtenCases)
	func written(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a quote inside the list keeps its text as one word", arguments: InterpolatingWordListParserTests.quotedCases)
	func quoted(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a variable, a block or a subscript inside the list is cut into words on its own", arguments: InterpolatingWordListParserTests.interpolatingCases)
	func interpolating(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a colon pair inside the list is a pair", arguments: InterpolatingWordListParserTests.pairCases)
	func pairs(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the list can be the value of a pair written with a colon", arguments: InterpolatingWordListParserTests.valueOfPairCases)
	func valueOfPair(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a list that nothing closes names its brackets", arguments: [
		("<<a b", "'>>'"), ("«a b", "'»'"), ("<<a 'b>>", nil),
	] as [(String, String?)])
	func unclosed(code: String, goal: String?) {
		let rejected = failure(of: code)
		if let goal {
			#expect(rejected?.primary.kind == .failGoal(dba: "shell-quote words", goal: goal, lineReal: 1), "parsing \(code)")
			#expect(rejected?.typeName == "X::Comp::FailGoal", "parsing \(code)")
		} else {
			#expect(rejected != nil, "parsing \(code)")
		}
	}

	@Test("a list that starts on a later line reports that line", arguments: [
		("say 1;\n<<a b", "'>>'", 2), ("say 1;\n\n«a b", "'»'", 3),
	])
	func unclosedLine(code: String, goal: String, line: Int) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .failGoal(dba: "shell-quote words", goal: goal, lineReal: line), "parsing \(code.debugDescription)")
	}
}

// MARK: - Interpolation

@Suite("Parser: calls, contextualizers and quoted method names in strings")
struct InterpolatedFormsParserTests {
	static let contextualizerCases: [TreeCase] = [
		TreeCase(#""$(1)""#, "(interp (context $ (group (int 1))))"),
		// Only `$(…)` interpolates; `@(…)` and `%(…)` stay text, and what is inside still interpolates.
		TreeCase(#""@(1)""#, #"(str "@(1)")"#),
		TreeCase(#""%(1)""#, #"(str "%(1)")"#),
		TreeCase(#""$($x)""#, "(interp (context $ (group (var $x))))"),
		// With a subscript or a method call with parentheses after it, `@(…)` and `%(…)` interpolate.
		TreeCase(#""@(1, 2)[0]""#, "(interp (index (context @ (group (list , (int 1) (int 2)))) (int 0)))"),
		TreeCase(#""@(1, 2).elems()""#, "(interp (method elems (context @ (group (list , (int 1) (int 2))))))"),
		TreeCase(#""@(1,2).elems""#, #"(str "@(1,2).elems")"#),
		TreeCase(#""%(a => 1)<a>""#, #"(interp (key (context % (group (pair a (int 1)))) (words "a")))"#),
		TreeCase(#""@($x)""#, #"(interp "@(" (var $x) ")")"#),
		TreeCase(#""%($x)""#, #"(interp "%(" (var $x) ")")"#),
		TreeCase(#""a$(1 + 2)b""#, #"(interp "a" (context $ (group (infix + (int 1) (int 2)))) "b")"#),
		TreeCase(#""$(1).foo()""#, "(interp (method foo (context $ (group (int 1)))))"),
		TreeCase(#""$($x)[0]""#, "(interp (index (context $ (group (var $x))) (int 0)))"),
		TreeCase("qq{a$(1)b}", #"(interp "a" (context $ (group (int 1))) "b")"#),
		// Without interpolation of the sigil the text stays text.
		TreeCase("qa/$(1)/", #"(str "$(1)")"#),
		TreeCase("qs/@(1)/", #"(str "@(1)")"#),
	]

	static let functionCases: [TreeCase] = [
		TreeCase(#""&a()""#, "(interp (invoke (var &a)))"),
		TreeCase(#""&a(1)""#, "(interp (invoke (var &a) (int 1)))"),
		TreeCase(#""a&a()b""#, #"(interp "a" (invoke (var &a)) "b")"#),
		TreeCase(#""&a[0]""#, "(interp (index (var &a) (int 0)))"),
		TreeCase(#""&a.foo()""#, "(interp (method foo (var &a)))"),
		// A call needs its parentheses; the sigil alone and a sigil in the middle of a word are text.
		TreeCase(#""&a""#, #"(str "&a")"#),
		TreeCase(#""a&b""#, #"(str "a&b")"#),
		TreeCase(#""&""#, #"(str "&")"#),
	]

	static let quotedMethodCases: [TreeCase] = [
		TreeCase(#""$x.'m'()""#, #"(interp (method-named (str "m") (var $x)))"#),
		TreeCase(#""$x.'m'(1)""#, #"(interp (method-named (str "m") (var $x) (int 1)))"#),
		TreeCase(#"qq{$x."m"()}"#, #"(interp (method-named (str "m") (var $x)))"#),
		TreeCase(#"qq{$x."m"(1, 2)}"#, #"(interp (method-named (str "m") (var $x) (int 1) (int 2)))"#),
		TreeCase(#""$x.'m'().foo()""#, #"(interp (method foo (method-named (str "m") (var $x))))"#),
		// Without its parentheses the name is text, and so is a name with a space in it.
		TreeCase(#""$x.'m'""#, #"(interp (var $x) ".'m'")"#),
		TreeCase(#""$x.'m n'()""#, #"(interp (var $x) ".'m n'()")"#),
	]

	static let embeddedCases: [TreeCase] = [
		TreeCase(#"'a\q[x]b'"#, #"(interp "a" (str "x") "b")"#),
		TreeCase(#"'a\q{x}b'"#, #"(interp "a" (str "x") "b")"#),
		TreeCase(#"'cost: \qq[$x]'"#, #"(interp "cost: " (interp (var $x)))"#),
		TreeCase(#"'\qq[{1}]'"#, "(interp (interp (block (int 1))))"),
		TreeCase(#"q{a\q[x]b}"#, #"(interp "a" (str "x") "b")"#),
		// A backslash in front of a letter that starts no form stays a backslash.
		TreeCase(#"'a\b'"#, #"(str "a\\b")"#),
		TreeCase(#"'a\qb'"#, #"(str "a\\qb")"#),
	]

	@Test("a sigil with parentheses after it interpolates what the parentheses hold", arguments: InterpolatedFormsParserTests.contextualizerCases)
	func contextualizers(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a call with the sigil & interpolates, with a subscript or a method call after it", arguments: InterpolatedFormsParserTests.functionCases)
	func functions(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a method named by a quoted string interpolates when it ends in parentheses", arguments: InterpolatedFormsParserTests.quotedMethodCases)
	func quotedMethods(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a quoting form embedded with a backslash in a text that does not interpolate", arguments: InterpolatedFormsParserTests.embeddedCases)
	func embedded(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a contextualizer in a string that is never closed is an error", arguments: [#""$(1"#, #""$(1 + "#])
	func unclosedContextualizer(code: String) {
		#expect(failure(of: code) != nil, "parsing \(code)")
	}
}

// MARK: - Characters by number and by name

@Suite("Parser: lists of characters and named sequences in strings")
struct CharacterListParserTests {
	@Test("a list of numbers in brackets is a string of characters", arguments: [
		TreeCase(#""\x[41,42]""#, #"(str "AB")"#),
		TreeCase(#""\x[41, 42]""#, #"(str "AB")"#),
		TreeCase(#""\x[ 41 , 42 ]""#, #"(str "AB")"#),
		TreeCase(#""\x41""#, #"(str "A")"#),
		TreeCase(#""\o[101,102]""#, #"(str "AB")"#),
		TreeCase(#""\o[101, 102]""#, #"(str "AB")"#),
		TreeCase(#""\o101""#, #"(str "A")"#),
		TreeCase(#""\c[65,66]""#, #"(str "AB")"#),
		TreeCase(#""\c[65, LATIN SMALL LETTER B]""#, #"(str "Ab")"#),
		TreeCase(#""a\x[41,42]c""#, #"(str "aABc")"#),
		TreeCase(#"qq{\x[41,42]}"#, #"(str "AB")"#),
	])
	func lists(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a list that nothing closes names the kind of character", arguments: [
		(#""\x[41"#, "hex character"), (#""\o[101"#, "octal character"),
	])
	func unclosed(code: String, kind: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .failGoal(dba: kind, goal: "']'", lineReal: 1), "parsing \(code)")
	}

	@Test("the name of a sequence of characters gives all of them", arguments: [
		TreeCase(#""\c[LATIN SMALL LETTER A WITH MACRON AND GRAVE]""#, "(str \"\u{101}\u{300}\")"),
		TreeCase(#""\c[latin small letter a with macron and grave]""#, "(str \"\u{101}\u{300}\")"),
		TreeCase(#""\c[woman gesturing OK]""#, "(str \"\u{1F646}\u{200D}\u{2640}\u{FE0F}\")"),
		TreeCase(#""\c[WOMAN  GESTURING   OK]""#, "(str \"\u{1F646}\u{200D}\u{2640}\u{FE0F}\")"),
		TreeCase(#""\c[LATIN SMALL LETTER A, woman gesturing OK]""#, "(str \"a\u{1F646}\u{200D}\u{2640}\u{FE0F}\")"),
		TreeCase(#""x\c[woman gesturing OK]y""#, "(str \"x\u{1F646}\u{200D}\u{2640}\u{FE0F}y\")"),
	])
	func sequences(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a name that neither a character nor a sequence has is an error naming it")
	func unknownSequence() {
		let rejected = failure(of: #""\c[woman gesturing NOT OK]""#)
		#expect(rejected?.primary.kind == .adHoc(payload: "Unrecognized character name [woman gesturing NOT OK]"))
	}
}

// MARK: - Numbers written with a radix

@Suite("Parser: numbers written with a radix")
struct RadixNumberParserTests {
	static let integerCases: [TreeCase] = [
		// Digits that fit radix 2, 8, 10 or 16 are an integer literal.
		TreeCase(":16<ff>", "(int 16:ff)"),
		TreeCase(":16<FF>", "(int 16:ff)"),
		TreeCase(":2<1010>", "(int 2:1010)"),
		TreeCase(":8<17>", "(int 8:17)"),
		TreeCase(":10<42>", "(int 42)"),
		TreeCase(":16<dead_beef>", "(int 16:deadbeef)"),
		TreeCase(":2<1_0>", "(int 2:10)"),
		TreeCase(":2<0010>", "(int 2:10)"),
		TreeCase(":2<0>", "(int 2:0)"),
		TreeCase(":16<\u{FF23}\u{FF21}\u{FF26}\u{FF25}>", "(int 16:cafe)"),
		TreeCase(":10<\u{0664}\u{0662}>", "(int 42)"),
		TreeCase("say :16<ff>", "(call say (int 16:ff))"),
		TreeCase(":16<ff> + 1", "(infix + (int 16:ff) (int 1))"),
		TreeCase(":16<ff>.WHAT", "(method WHAT (int 16:ff))"),
	]

	static let textCases: [TreeCase] = [
		// Every other number in angle brackets is read from its text when the program runs.
		TreeCase(":16<ff.8>", #"(call UNBASE (int 16) (str "ff.8"))"#),
		TreeCase(":16<dead_beef.face>", #"(call UNBASE (int 16) (str "dead_beef.face"))"#),
		TreeCase(":3<12>", #"(call UNBASE (int 3) (str "12"))"#),
		TreeCase(":36<unicodez>", #"(call UNBASE (int 36) (str "unicodez"))"#),
		TreeCase(":36<UNICODEZ>", #"(call UNBASE (int 36) (str "unicodez"))"#),
		TreeCase(":2<1.1*2**10>", #"(call UNBASE (int 2) (str "1.1*2**10"))"#),
		TreeCase(":10<1.5>", #"(call UNBASE (int 10) (str "1.5"))"#),
		// A digit that does not fit the radix is an error of compilation, not of the parser:
		// the vectors of the programs check it (`literals`).
	]

	static let expressionCases: [TreeCase] = [
		TreeCase(":16('ff')", #"(call UNBASE (int 16) (str "ff"))"#),
		TreeCase(":16($x)", "(call UNBASE (int 16) (var $x))"),
		TreeCase(":16(\"ff$x\")", #"(call UNBASE (int 16) (interp "ff" (var $x)))"#),
		TreeCase(":2()", "(call UNBASE (int 2))"),
		TreeCase(":10(42)", "(call UNBASE (int 10) (int 42))"),
		TreeCase(":16«ff»", #"(call UNBASE (int 16) (words "ff"))"#),
		TreeCase(":16<<ff>>", #"(call UNBASE (int 16) (words "ff"))"#),
		TreeCase(":16«$x»", "(call UNBASE (int 16) (call QUOTEWORDS (name True) (call QUOTESPLIT (interp (var $x)))))"),
	]

	static let digitListCases: [TreeCase] = [
		TreeCase(":2[1,0,1]", "(call UNBASE_BRACKET (int 2) (array (list , (int 1) (int 0) (int 1))))"),
		TreeCase(":60[12,34,56]", "(call UNBASE_BRACKET (int 60) (array (list , (int 12) (int 34) (int 56))))"),
		TreeCase(":100[3,'.',14,16]", #"(call UNBASE_BRACKET (int 100) (array (list , (int 3) (str ".") (int 14) (int 16))))"#),
		TreeCase(":2[1]", "(call UNBASE_BRACKET (int 2) (array (int 1)))"),
		TreeCase(":2[]", "(call UNBASE_BRACKET (int 2) (array))"),
		TreeCase(":18446744073709551616[1,1]", "(call UNBASE_BRACKET (int 18446744073709551616) (array (list , (int 1) (int 1))))"),
		TreeCase(":10[$a, $b]", "(call UNBASE_BRACKET (int 10) (array (list , (var $a) (var $b))))"),
	]

	static let pairCases: [TreeCase] = [
		// Digits in front of a name are the value of a pair, in the digits of any script.
		TreeCase(":42nd", "(pair nd (int 42))"),
		TreeCase(":042nd", "(pair nd (int 42))"),
		TreeCase(":0nd", "(pair nd (int 0))"),
		TreeCase(":\u{0E54}\u{07C2}nd", "(pair nd (int 42))"),
		TreeCase(":\u{FF14}\u{FF12}nd", "(pair nd (int 42))"),
	]

	@Test("digits that fit the radix are an integer literal", arguments: RadixNumberParserTests.integerCases)
	func integers(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a fraction, a factor or a digit of another radix is a call that reads the text", arguments: RadixNumberParserTests.textCases)
	func texts(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a radix with parentheses or quotes converts what the program gives", arguments: RadixNumberParserTests.expressionCases)
	func expressions(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a radix with square brackets takes one number for every digit", arguments: RadixNumberParserTests.digitListCases)
	func digitLists(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("digits in front of a name make a pair", arguments: RadixNumberParserTests.pairCases)
	func pairs(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a radix beyond 2 to 36 is an error that names it", arguments: [
		(":0<1>", 0), (":1<1>", 1), (":37<1>", 37), (":100<1>", 100),
	])
	func radixOutOfRange(code: String, radix: Int) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Syntax::Number::RadixOutOfRange", "parsing \(code)")
		#expect(rejected?.primary.message == "Radix \(radix) out of range (allowed: 2..36)", "parsing \(code)")
	}

	@Test("a character that is no digit of the basic alphabet is a malformed radix number", arguments: [
		":36<\u{03B1}\u{03C9}>", ":36<utf\u{2167}>", ":2<>", ":2", ":16<f!>",
	])
	func malformed(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .malformed(what: "radix number"), "parsing \(code.debugDescription)")
		#expect(rejected?.typeName == "X::Syntax::Malformed", "parsing \(code.debugDescription)")
	}

	@Test("a number in angle brackets that nothing closes names the construct")
	func unclosed() {
		let rejected = failure(of: ":16<ff")
		#expect(rejected?.primary.kind == .failGoal(dba: "number in radix notation", goal: "'>'", lineReal: 1))
	}

	@Test("a pair that has its value in front of the name takes no other value", arguments: [
		(":42nd(1)", "42"), (":69th(1)", "69"), (":42nd<x>", "42"), (":42nd[1]", "42"),
	])
	func extraArgument(code: String, value: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .adHoc(payload: "Extra argument not allowed; pair already has argument of \(value)"), "parsing \(code)")
	}
}

// MARK: - Versions

@Suite("Parser: version literals")
struct VersionLiteralParserTests {
	@Test("a version is the constructor of its type applied to the text after the letter", arguments: [
		TreeCase("v1.2.3", #"(method new (type Version) (str "1.2.3"))"#),
		TreeCase("v1", #"(method new (type Version) (str "1"))"#),
		TreeCase("v1.2", #"(method new (type Version) (str "1.2"))"#),
		TreeCase("v1.2.3.4", #"(method new (type Version) (str "1.2.3.4"))"#),
		TreeCase("v6.d", #"(method new (type Version) (str "6.d"))"#),
		TreeCase("v1.*", #"(method new (type Version) (str "1.*"))"#),
		TreeCase("v1.*.3", #"(method new (type Version) (str "1.*.3"))"#),
		TreeCase("v1.2+", #"(method new (type Version) (str "1.2+"))"#),
		TreeCase("v1.0-", #"(method new (type Version) (str "1.0-"))"#),
		TreeCase("v1.2.3a", #"(method new (type Version) (str "1.2.3a"))"#),
		TreeCase("say v1.2.3", #"(call say (method new (type Version) (str "1.2.3")))"#),
		TreeCase("say v1.2.3, v1.*", #"(call say (method new (type Version) (str "1.2.3")) (method new (type Version) (str "1.*")))"#),
		TreeCase("my $v = v6.d", #"(my $v (= (method new (type Version) (str "6.d"))))"#),
		TreeCase("(v1.2.3).Str", #"(method Str (group (method new (type Version) (str "1.2.3"))))"#),
		// A name after the dots is part of the version, so a method call needs parentheses around the version.
		TreeCase("v1.2.say", #"(method new (type Version) (str "1.2.say"))"#),
	])
	func versions(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a word that starts like a version but is a call or a name is no version", arguments: [
		TreeCase("v1(2)", "(call v1 (int 2))"),
	])
	func notVersions(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a routine of the program takes the place of the word")
	func declaredWord() throws {
		let parsed = try parsedStatements("sub v1($a) { }\nv1 5")
		#expect(parsed.last?.treeDescription == "(call v1 (int 5))")
	}
}

// MARK: - Numbers that are single characters, named numbers, hexadecimal floats

@Suite("Parser: numbers that stand for themselves")
struct NumeralLiteralParserTests {
	static let wholeCases: [TreeCase] = [
		// A character of the Unicode categories Nl and No with a whole value is an integer.
		TreeCase("\u{2177}", "(int 8)"),
		TreeCase("\u{2188}", "(int 100000)"),
		TreeCase("\u{24FF}", "(int 0)"),
		TreeCase("\u{137C}", "(int 10000)"),
		TreeCase("1 + \u{2177}", "(infix + (int 1) (int 8))"),
		TreeCase("say \u{2177}", "(call say (int 8))"),
	]

	static let fractionCases: [TreeCase] = [
		// A fraction or a negative value is the rational the word `n/d` stands for.
		TreeCase("\u{2154}", #"(number-word "2/3")"#),
		TreeCase("\u{2150}", #"(number-word "1/7")"#),
		TreeCase("\u{00BD}", #"(number-word "1/2")"#),
		TreeCase("\u{0F33}", #"(number-word "-1/2")"#),
	]

	static let namedCases: [TreeCase] = [
		TreeCase("Inf", "(num Inf)"),
		TreeCase("NaN", "(num NaN)"),
		TreeCase("\u{221E}", "(num Inf)"),
		TreeCase("say Inf", "(call say (num Inf))"),
		TreeCase("Inf + 1", "(infix + (num Inf) (int 1))"),
		TreeCase("NaN + \u{221E}", "(infix + (num NaN) (num Inf))"),
		TreeCase("Inf.Str", "(method Str (num Inf))"),
	]

	static let hexadecimalFloatCases: [TreeCase] = [
		TreeCase("0x1.8p+1", "(num 0x1.8p+1)"),
		TreeCase("0x1.8p1", "(num 0x1.8p+1)"),
		TreeCase("0x.8p1", "(num 0x0.8p+1)"),
		TreeCase("0x1P-2", "(num 0x1.0p-2)"),
		TreeCase("0x1p3", "(num 0x1.0p+3)"),
		TreeCase("0xa.8p0", "(num 0xa.8p+0)"),
		// Without the exponent the number is an integer and the dot is a method call.
		TreeCase("0xff", "(int 16:ff)"),
		TreeCase("0xff.WHAT", "(method WHAT (int 16:ff))"),
	]

	@Test("a character that is a whole number is an integer literal", arguments: NumeralLiteralParserTests.wholeCases)
	func whole(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a character that is a fraction is the rational of its numerator and denominator", arguments: NumeralLiteralParserTests.fractionCases)
	func fractions(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("Inf, NaN and the sign for infinity are floating-point constants", arguments: NumeralLiteralParserTests.namedCases)
	func named(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("hexadecimal digits with a binary exponent are a floating-point constant", arguments: NumeralLiteralParserTests.hexadecimalFloatCases)
	func hexadecimalFloats(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the constants hold the values their names say")
	func values() throws {
		func literal(_ code: String) throws -> FloatingLiteral {
			let program = try Parser.parse(code, environment: TestEnvironment())
			guard case .expression(let expression) = try #require(program.statements.first).kind,
				case .floating(let literal) = expression.kind
			else {
				throw LiteralShapeError()
			}
			return literal
		}
		#expect(try literal("Inf").value == .infinity)
		#expect(try literal("\u{221E}").value == .infinity)
		#expect(try literal("NaN").value.isNaN)
		#expect(try literal("0x1.8p+1").value == 3.0)
		#expect(try literal("0x1P-2").value == 0.25)
		#expect(try literal("0x.8p1").value == 1.0)
		#expect(try literal("0x1p+9999").value == .infinity)
		#expect(try literal("0x1p-9999").value == 0.0)
	}

	@Test("a routine of the program named like a constant takes its place", arguments: [
		("sub Inf($a) { }\nInf 1", "(call Inf (int 1))"),
		("sub NaN($a) { }\nNaN 1", "(call NaN (int 1))"),
	])
	func declaredName(code: String, expected: String) throws {
		let parsed = try parsedStatements(code)
		#expect(parsed.last?.treeDescription == expected, "parsing \(code.debugDescription)")
	}
}

private struct LiteralShapeError: Error {}

// MARK: - A term as a capture

@Suite("Parser: a backslash in front of a term")
struct TermCaptureParserTests {
	@Test("a term after a backslash is an argument list of that one term", arguments: [
		TreeCase("\\$x", "(capture (var $x))"),
		TreeCase("\\@a", "(capture (var @a))"),
		TreeCase("\\%h", "(capture (var %h))"),
		TreeCase("\\1", "(capture (int 1))"),
		TreeCase("\\'a'", #"(capture (str "a"))"#),
		TreeCase("\\my $y", "(capture (my $y))"),
		TreeCase("\\$x.foo", "(capture (method foo (var $x)))"),
		TreeCase("\\@a[0]", "(capture (index (var @a) (int 0)))"),
		TreeCase("\\$x.foo.bar", "(capture (method bar (method foo (var $x))))"),
		TreeCase("my $c = \\$x", "(my $c (= (capture (var $x))))"),
		TreeCase("say \\$x", "(call say (capture (var $x)))"),
		TreeCase("frobnicate(\\$x, 1)", "(call frobnicate (capture (var $x)) (int 1))"),
		// The parenthesized form is the same list with more arguments.
		TreeCase("\\(1, 2)", "(capture (int 1) (int 2))"),
	])
	func captures(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}
