// The objects `.^attributes` gives: their identity, their questions, reading
// and binding through `get_value` and `set_value`, the container and the
// initializer of an attribute, `Attribute.new`, `:tree`, and a role mixed into
// an attribute object by a trait.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: the objects of attributes")
struct AttributeObjectProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x; has $!y }; say A.^attributes.map(*.name).join(" "), " ", A.^attributes.^name"#, "$!x $!y List\n"),
		PrintedCase(#"class A { has $.x }; say A.^attributes[0] === A.^attributes[0], " ", A.new.^attributes[0] === A.^attributes[0]"#, "True True\n"),
		PrintedCase(#"class A { has $.x }; class B is A { }; say B.^attributes[0] === A.^attributes[0], " ", A.^attributes[0].WHICH eq B.^attributes[0].WHICH"#, "True True\n"),
		PrintedCase(#"class A { has $.x }; class B { has $.x }; say A.^attributes[0] === B.^attributes[0]"#, "False\n"),
		PrintedCase(#"class A { has @.l; has %.h; has &.c }; say A.^attributes.map(*.name).join(" ")"#, "@!l %!h &!c\n"),
		PrintedCase(#"class A { has $.a; has Int $.b }; say A.^attributes.map(*.type.^name).join(" ")"#, "Mu Int\n"),
		PrintedCase(#"class A { has Str @.l; has Int %.h }; say A.^attributes.map(*.type.^name).join(" ")"#, "Positional[Str] Associative[Int]\n"),
		PrintedCase(#"class A { has $.a; has $!b; has $.c is rw }; say A.^attributes.map(*.has_accessor).join(" "), "|", A.^attributes.map(*.rw).join(" "), "|", A.^attributes.map(*.readonly).join(" ")"#, "True False True|False False True|True True False\n"),
		PrintedCase(#"class A { has $.a is required; has $.b is required("why"); has $.c }; say A.^attributes.map(*.required.raku).join(" ")"#, "1 \"why\" Mu\n"),
		PrintedCase(#"class A { has Int $.a }; say A.^attributes[0].gist; say A.^attributes[0].Str; say A.^attributes[0].package.^name"#, "Int $!a\n$!a\nA\n"),
		PrintedCase(#"role R { has $.r }; class A does R { has $.a }; say A.^attributes.map(*.name).join(" "), " ", A.^attributes.map(*.package.^name).join(" ")"#, "$!a $!r A A\n"),
		PrintedCase(#"class A { has $.a }; class B is A { has $.b }; say B.^attributes.map(*.name).join(" "), "|", B.^attributes(:local).map(*.name).join(" ")"#, "$!b $!a|$!b\n"),
		PrintedCase(#"class A { my $.m = 1; our $.n = 2; has $.a }; say A.^attributes.map(*.name).join(" ")"#, "$!a\n"),
		PrintedCase(#"say Int.^attributes.elems, " ", Str.^attributes.elems"#, "0 0\n"),
		PrintedCase(#"say Attribute.^attributes[0].Str.starts-with('$!'), " ", so Attribute.^attributes[0].gist ~~ /^ <ident>+ \s '$!' <ident>+ $/"#, "True True\n"),
	]

	@Test("identity, names, types and flags", arguments: AttributeObjectProgramTests.cases)
	func objects(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: reading and binding an attribute through its object")
struct AttributeValueProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { has $!x = 3 }; say A.^attributes[0].get_value(A.new)"#, "3\n"),
		PrintedCase(#"class A { has $.x is built = 1 }; my $o = A.new; A.^attributes[0].get_value($o) = 5; say $o.x"#, "5\n"),
		PrintedCase(#"class A { has @.l = 1, 2 }; my $o = A.new; A.^attributes[0].get_value($o).push(3); say $o.l"#, "[1 2 3]\n"),
		PrintedCase(#"class P { has $.x = "p" }; class A is P { has $.x = "a" }; say P.^attributes[0].get_value(A.new), A.^attributes(:local)[0].get_value(A.new)"#, "pa\n"),
		PrintedCase(#"class A { has int $.n = 4 }; say A.^attributes[0].get_value(A.new)"#, "4\n"),
		// `set_value` binds: a variable stays shared with the attribute.
		PrintedCase(#"class A { has $.x }; my $o = A.new; my $v = 1; A.^attributes[0].set_value($o, $v); $v = 2; say $o.x"#, "2\n"),
		PrintedCase(#"class A { has $.x }; my $o = A.new; say A.^attributes[0].set_value($o, 7), $o.x"#, "77\n"),
		PrintedCase(#"class A { has Int $.x }; my $o = A.new; A.^attributes[0].set_value($o, "s"); say $o.x"#, "s\n"),
		PrintedCase(#"class A { has $.x is rw }; my $o = A.new; A.^attributes[0].set_value($o, 7); try $o.x = 8; say $!.^name, " ", $o.x"#, "X::Assignment::RO 7\n"),
		PrintedCase(#"class A { has $.x is rw }; my $o = A.new; my $n = 0; A.^attributes[0].set_value($o, Proxy.new(FETCH => method () { "fetched" }, STORE => method ($v) { $n = $v })); say $o.x; $o.x = 9; say $n"#, "fetched\n9\n"),
		PrintedCase(#"class A { has @.l }; my $o = A.new; A.^attributes[0].set_value($o, (8, 9)); say $o.l.join(" "), " ", $o.l.^name"#, "8 9 List\n"),
		// The accessor written by a program may give the attribute itself.
		PrintedCase(#"class A { has $!x = 3; method x() is rw { self.^attributes.head.get_value(self) } }; my $o = A.new; $o.x = 4; say $o.x"#, "4\n"),
	]

	@Test("get_value and set_value", arguments: AttributeValueProgramTests.cases)
	func values(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"class C { has $.a }; C.^attributes[0].get_value(C)"#, "X::AdHoc", nil),
		RaisedCase(#"class C { has $.a }; C.^attributes[0].set_value(C, 1)"#, "X::AdHoc", nil),
		RaisedCase(#"class C { has $.a }; C.^attributes[0].get_value(5)"#, "X::AdHoc", nil),
		RaisedCase(#"class C { has int $.a }; C.^attributes[0].set_value(C.new, "s")"#, "X::AdHoc", nil),
	]

	@Test("an attribute that is not there", arguments: AttributeValueProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: the container and the initializer of an attribute")
struct AttributeContainerAndBuildProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { has $.a; has Int $.b; has $.c is default(7) }; say A.^attributes.map(*.container.raku).join(" ")"#, "Any Int 7\n"),
		PrintedCase(#"class A { has @.a; has Str @.b; has %.h }; say A.^attributes.map(*.container.^name).join(" ")"#, "Array Array[Str] Hash\n"),
		PrintedCase(#"class A { has @.a[2] }; say A.^attributes[0].container.shape"#, "(2)\n"),
		// Every answer is a fresh value: changing it does not reach the objects.
		PrintedCase(#"class A { has @.a }; A.^attributes[0].container.push(1); say A.new.a.elems, " ", A.^attributes[0].container.elems"#, "0 0\n"),
		PrintedCase(#"class A { has $.a = 5; has $.b = "s"; has $.c = True; has $.d }; say A.^attributes.map(*.build.raku).join(" ")"#, "5 \"s\" Bool::True Mu\n"),
		PrintedCase(#"class A { has $.a = 2 + 3 }; my $b = A.^attributes[0].build; say $b ~~ Callable, " ", $b(A.new, Nil)"#, "True 5\n"),
		PrintedCase(#"class A { has $.a is built(False) = 1; has $!b is built = 2 }; say A.^attributes.map(*.is_built).join(" ")"#, "False True\n"),
	]

	@Test("container, build and is_built", arguments: AttributeContainerAndBuildProgramTests.cases)
	func containerAndBuild(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: an attribute object made by the program and the tree of attributes")
struct AttributeNewAndTreeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class Foo { }; my $a = Attribute.new(:name<test-name>, :type(Int), :package<Foo>); say $a.name, " ", so $a.gist ~~ /Int/, " ", so $a.gist ~~ /'test-name'/"#, "test-name True True\n"),
		PrintedCase(#"class Foo { }; my $a = Attribute.new(:name<$!q>, :type(Str), :package(Foo)); say $a.type.^name, " ", $a.^name, " ", $a ~~ Attribute"#, "Str Attribute True\n"),
		PrintedCase(#"class A { has $!a }; class B is A { has $!b }; class C is B { has $!c }; sub names($x) { $x ~~ Array ?? "[" ~ $x.map({ names($_) }).join(" ") ~ "]" !! $x.name }; say C.^attributes(:tree).map({ names($_) }).join(" ")"#, "$!c [$!b [$!a]]\n"),
		PrintedCase(#"class A { has $!a }; class B { has $!b }; class C is A is B { has $!c }; sub names($x) { $x ~~ Array ?? "[" ~ $x.map({ names($_) }).join(" ") ~ "]" !! $x.name }; say C.^attributes(:tree).map({ names($_) }).join(" ")"#, "$!c [$!a] [$!b]\n"),
		PrintedCase(#"class A { has $!a }; say A.^attributes(:tree).elems"#, "1\n"),
		// A named argument it does not know is left alone.
		PrintedCase(#"my $a = Attribute.new(:name<$!x>, :type(Int), :package(Mu), :nope<1>); say $a.name"#, "$!x\n"),
	]

	@Test("Attribute.new and :tree", arguments: AttributeNewAndTreeProgramTests.cases)
	func made(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"Attribute.new(:type(Int), :package(Int))"#, "X::AdHoc", "Required named parameter 'name' not passed"),
		RaisedCase(#"Attribute.new(:name<a>, :package(Int))"#, "X::AdHoc", "Required named parameter 'type' not passed"),
		RaisedCase(#"Attribute.new(:name<a>, :type(Int))"#, "X::AdHoc", "Required named parameter 'package' not passed"),
	]

	@Test("Attribute.new needs a name, a type and a package", arguments: AttributeNewAndTreeProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

private let noting = #"role M { method tag { "m" } }; multi trait_mod:<is>(Attribute $a, :$zz!) { $a does M }; "#

@Suite("Programs: a role mixed into an attribute object by a trait")
struct AttributeMixinProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(noting + #"class A { has $.x is zz }; say A.^attributes[0].tag, " ", A.^attributes[0] ~~ M, " ", A.^attributes[0].^name"#, "m True Attribute+{M}\n"),
		// The same object is given each time, also through a subclass and a role.
		PrintedCase(#"my $seen; multi trait_mod:<is>(Attribute $a, :$zz!) { $seen = $a }; class A { has $.x is zz }; class B is A { }; say $seen === A.^attributes[0], " ", $seen === B.^attributes[0]"#, "True True\n"),
		PrintedCase(noting + #"class A { has $.x is zz }; class B is A { }; say B.^attributes[0].tag"#, "m\n"),
		PrintedCase(#"role M[$d] { method doc { $d } }; multi trait_mod:<is>(Attribute $a, :$doc!) { $a does M[$doc] }; class A { has $.x is doc("the x") }; say A.^attributes[0].doc"#, "the x\n"),
		PrintedCase(noting + #"role R { has $.x is zz }; class A does R { }; say A.^attributes[0].tag"#, "m\n"),
		PrintedCase(#"class A { has $.x }; role M { has $.note is rw }; my $a = A.^attributes[0]; $a does M; $a.note = "n"; say A.^attributes[0].note, " ", A.^attributes[0].^name"#, "n Attribute+{M}\n"),
	]

	@Test("the mix stays on the attribute", arguments: AttributeMixinProgramTests.cases)
	func mixed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
