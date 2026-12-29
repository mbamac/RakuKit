// `Metamodel::Primitives`: a type whose metaobject is an object of an ordinary
// class, type checks answered by that object, `compose_type`, `CREATE`,
// `rebless` and `is_type`.
//
// Expected values come from running the language.

import RakuKit
import Testing

private let finder = #"my class H { has $.name; method find_method(|) { Mu.^find_method("CREATE") } }; "#

private let union = #"my class U { has @!types; has $.name; has $.checks = 0; submethod BUILD(:@!types) { }; method new_type(*@types) { my $type = Metamodel::Primitives.create_type(self.new(:@types), "Uninstantiable"); $type.^set_name(@types.map({ .^name }).join("|")); $type }; method set_name(Mu $, $!name) { }; method name(Mu $) { $!name }; method compose(Mu $type) { Metamodel::Primitives.configure_type_checking($type, [|@!types, Any, Mu], :authoritative, :call_accepts); $type }; method type_check(Mu $, Mu \check) { $!checks++; for |@!types, Any, Mu { return True if check<> =:= $_<> }; return False }; method accepts_type(Mu $, Mu \check) { for @!types { return True if Metamodel::Primitives.is_type(check, $_) }; return False }; method find_method(Mu $, $n) { Any.^find_method($n) } }; my $u = U.new_type(Int, Rat); "#

@Suite("Programs: a type made by create_type")
struct PrimitiveTypeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my class H { }; my $t = Metamodel::Primitives.create_type(H.new, "Uninstantiable"); say $t.DEFINITE, " ", $t.HOW ~~ H, " ", $t.REPR"#, "False True Uninstantiable\n"),
		PrintedCase(#"my class H { }; my $t = Metamodel::Primitives.create_type(H.new); say $t.REPR"#, "P6opaque\n"),
		// `.^op` asks the metaobject, with the type as the first argument.
		PrintedCase(#"my class H { method greet(Mu \t, $x) { "hi $x" } }; my $t = Metamodel::Primitives.create_type(H.new); say $t.^greet("you")"#, "hi you\n"),
		// A method call asks `find_method`, and calls what it gives with the type.
		PrintedCase(#"my class H { method find_method(Mu $, $n) { $n eq "hello" ?? method () { "hello from " ~ self.HOW.^name } !! Mu } }; my $t = Metamodel::Primitives.create_type(H.new); say $t.hello"#, "hello from H\n"),
		PrintedCase(#"my class H { has $.name; method find_method(Mu $, $n) { } }; my $t = Metamodel::Primitives.create_type(H.new(name => "n")); say $t.HOW.name"#, "n\n"),
		PrintedCase(finder + #"my $t = Metamodel::Primitives.create_type(H.new(name => "from")); Metamodel::Primitives.compose_type($t, { attribute => [] }); my $o = $t.CREATE; say $o.HOW.name, " ", $o.DEFINITE"#, "from True\n"),
		PrintedCase(finder + #"my $a = Metamodel::Primitives.create_type(H.new(name => "from")); Metamodel::Primitives.compose_type($a, { attribute => [] }); my $b = Metamodel::Primitives.create_type(H.new(name => "to"), :mixin); Metamodel::Primitives.compose_type($b, { attribute => [] }); my $o = $a.CREATE; my $p = $o; Metamodel::Primitives.rebless($o, $b); say $o.HOW.name, " ", $p.HOW.name"#, "to to\n"),
		PrintedCase(#"say Metamodel::Primitives.is_type(1, Int), " ", Metamodel::Primitives.is_type(1, Str), " ", Metamodel::Primitives.is_type(Int, Cool)"#, "True False True\n"),
		PrintedCase(#"subset Ev of Int where * %% 2; say Metamodel::Primitives.is_type(2, Ev), " ", Metamodel::Primitives.is_type(3, Ev)"#, "True False\n"),
	]

	@Test("creation, method calls, CREATE and rebless", arguments: PrimitiveTypeProgramTests.cases)
	func created(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"my class H { }; Metamodel::Primitives.create_type(H.new, "Nope")"#, "X::AdHoc", "Lookup by name of unknown REPR: Nope"),
		RaisedCase(#"my class H { }; my $t = Metamodel::Primitives.create_type(H.new); $t.zzz"#, "X::Method::NotFound", nil),
		RaisedCase(finder + #"my $t = Metamodel::Primitives.create_type(H.new); $t.CREATE"#, "X::AdHoc", nil),
		RaisedCase(finder + #"my $a = Metamodel::Primitives.create_type(H.new); Metamodel::Primitives.compose_type($a, { attribute => [] }); my $b = Metamodel::Primitives.create_type(H.new); Metamodel::Primitives.compose_type($b, { attribute => [] }); Metamodel::Primitives.rebless($a.CREATE, $b)"#, "X::AdHoc", nil),
	]

	@Test("what Primitives refuses", arguments: PrimitiveTypeProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: type checks answered by the metaobject")
struct PrimitiveTypeCheckProgramTests {
	static let cases: [PrintedCase] = [
		// Before the checking is configured nothing matches, and the type on
		// the left asks `type_check`.
		PrintedCase(union + #"say Int ~~ $u, " ", 420 ~~ $u; say $u ~~ Int, " ", $u.HOW.checks > 0"#, "False False\nTrue True\n"),
		PrintedCase(union + #"$u.^compose; say Int ~~ $u, Rat ~~ $u, 420 ~~ $u, 4.2 ~~ $u, " ", Str ~~ $u, " ", "w" ~~ $u"#, "TrueTrueTrueTrue False False\n"),
		PrintedCase(union + #"$u.^compose; my $before = $u.HOW.checks; say $u ~~ Int, " ", $u.HOW.checks - $before"#, "True 0\n"),
		PrintedCase(union + #"say $u.^name"#, "Int|Rat\n"),
	]

	@Test("type_check, the cache and accepts_type", arguments: PrimitiveTypeCheckProgramTests.cases)
	func checks(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
