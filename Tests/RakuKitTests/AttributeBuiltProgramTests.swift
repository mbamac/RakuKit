// The trait `is built`: which attributes `new` sets, binding of the argument
// with `:bind`, and how it goes together with `is required`, inheritance,
// roles, `clone` and `.raku`.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: is built decides what new assigns")
struct AttributeBuiltProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { has $!x is built; method g { $!x } }; say A.new(x => 3).g, " ", A.new.g.raku; say A.new(x => 3)"#, "3 Any\nA.new(x => 3)\n"),
		// The default applies without an argument, and Nil empties the attribute.
		PrintedCase(#"class A { has $!x is built = 42; method g { $!x } }; say A.new.g, " ", A.new(x => 1).g, " ", A.new(x => Nil).g.raku"#, "42 1 Any\n"),
		PrintedCase(#"class A { has $.x is built(False) = 42 }; say A.new(x => 1).x; say A.new(x => 1)"#, "42\nA.new\n"),
		PrintedCase(#"class A { has $.x is built(False) }; say A.new(x => 1).x.raku"#, "Any\n"),
		PrintedCase(#"class A { has $.x is built }; say A.new(x => 1)"#, "A.new(x => 1)\n"),
		PrintedCase(#"class A { has $!x is built(True); has $!y is built(False); method g { "{$!x.raku} {$!y.raku}" } }; say A.new(x => 1, y => 2).g"#, "1 Any\n"),
		PrintedCase(#"class A { has $!x is built(:bind(False)); method g { $!x } }; say A.new(x => 1).g"#, "1\n"),
		// The twigil-less form and no accessor for a private one.
		PrintedCase(#"class A { has $x is built; method g { $x } }; say A.new(x => 1).g; say A.new(x => 1)"#, "1\nA.new(x => 1)\n"),
		PrintedCase(#"class A { has $!x is built }; try A.new(x => 1).x; say $!.^name"#, "X::Method::NotFound\n"),
		PrintedCase(#"class A { has ($!x, $!y) is built; method g { ($!x, $!y) } }; say A.new(x => 1, y => 2).g"#, "(1 2)\n"),
		PrintedCase(#"class A { has @!x is built; has %!y is built; method g { (@!x, %!y) } }; say A.new(x => (1, 2), y => (a => 1)).g.raku; say A.new"#, "([1, 2], {:a(1)})\nA.new(x => [], y => {})\n"),
		// The last of several traits wins.
		PrintedCase(#"class A { has $!x is built is built(False) = 5; has $!y is built(False) is built = 5; method g { "$!x $!y" } }; say A.new(x => 1, y => 1).g"#, "5 1\n"),
		PrintedCase(#"class A { has $!x is built; has $!z; has $.y }; say A.new(x => 1, y => 2, z => 3).gist"#, "A.new(x => 1, y => 2)\n"),
		PrintedCase(#"class A { has $!x is built; has $.y; method g { $!x } }; say A.^attributes.map({ $_.is_built }).join(",")"#, "True,True\n"),
		PrintedCase(#"class A { has $.a is built(False); has $!b is built; method t { "{$!a.raku} {$!b.raku}" } }; say A.bless(a => 1, b => 2).t"#, "Any 2\n"),
	]

	@Test("public attributes are built by default, private ones are not", arguments: AttributeBuiltProgramTests.cases)
	func built(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let buildCases: [PrintedCase] = [
		// An own BUILD takes over the assignment.
		PrintedCase(#"class A { has $!x is built; has $.y; submethod BUILD(:$!y) { }; method g { $!x } }; say A.new(x => 3, y => 4).g.raku"#, "Any\n"),
		PrintedCase(#"class A { has $!x is built; has $.y; submethod TWEAK(:$x) { $!y = $x * 2; $!x++ }; method g { "$!x $!y" } }; say A.new(x => 3).g"#, "4 6\n"),
		PrintedCase(#"class A { has $.a is built(False); submethod TWEAK(:$!a) { } }; say A.new(a => 4).a"#, "4\n"),
		PrintedCase(#"class A { has $.a = 1; has $!x is built = $!a + 1; method g { $!x } }; say A.new(a => 5).g, " ", A.new(x => 9).g"#, "6 9\n"),
		PrintedCase(#"class A { has $!x is built; method g { $!x }; method new($v) { self.bless(x => $v) } }; say A.new(3).g"#, "3\n"),
		// clone asks for the accessor, not for the trait.
		PrintedCase(#"class A { has $!x is built; method g { $!x } }; my $o = A.new(x => 3); say $o.clone.g, $o.clone(x => 4).g"#, "33\n"),
		PrintedCase(#"class A { has $.x is built(False) = 1 }; say A.new.clone(x => 4).x"#, "4\n"),
		PrintedCase(#"class A { has $!x is built }; say A.new(x => 3).Capture.raku; class B { has $.x is built(False) }; say B.new.Capture.raku"#, "\\()\n\\(:x(Any))\n"),
		PrintedCase(#"class A { has $!x is built }; say A.new(x => 3) eqv A.new(x => 3), " ", A.new(x => 3) eqv A.new(x => 4)"#, "True False\n"),
	]

	@Test("BUILD, TWEAK, bless, clone and Capture", arguments: AttributeBuiltProgramTests.buildCases)
	func building(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let inheritanceCases: [PrintedCase] = [
		PrintedCase(#"class A { has $!x is built; method g { $!x } }; class B is A { has $!x is built; method h { $!x } }; my $o = B.new(x => 3); say $o.g, $o.h; say $o"#, "33\nB.new(x => 3, x => 3)\n"),
		PrintedCase(#"class A { has $.x is built(False) = 1 }; class B is A { }; say B.new(x => 3).x; say B.new"#, "1\nB.new\n"),
		PrintedCase(#"class A { has $!x is built; method g { $!x } }; class B is A { has $.x is built(False) }; my $o = B.new(x => 3); say $o.g, " ", $o.x.raku"#, "3 Any\n"),
		PrintedCase(#"role R { has $!x is built = 7; method g { $!x } }; class A does R { }; say A.new(x => 3).g, A.new.g, R.new(x => 2).g; say A.new(x => 3)"#, "372\nA.new(x => 3)\n"),
		// A value given to a mixed in role goes to the only built attribute.
		PrintedCase(#"role R { has $!x is built = 7; method g { $!x } }; say (5 but R).g, (5 but R(8)).g"#, "78\n"),
		PrintedCase(#"role R { has $!a; has $.x is built(False) = 7; has $.b }; say (5 but R(8)).b, (5 but R(8)).x"#, "87\n"),
	]

	@Test("the trait belongs to the attribute of its class or role", arguments: AttributeBuiltProgramTests.inheritanceCases)
	func inheritance(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let bindCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x is built(:bind); method s { $!x = 9 } }; my $v = 5; my $o = A.new(x => $v); $o.s; say $o.x, " ", $v"#, "9 9\n"),
		PrintedCase(#"class A { has $.x is built(:bind) is rw }; my $v = 5; my $o = A.new(x => $v); $o.x = 7; say $o.x, " ", $v"#, "7 7\n"),
		PrintedCase(#"class A { has $.x is built(:bind) = 4; method s { $!x = 9 } }; my $o = A.new; say $o.x; try $o.s; say $!.message"#, "4\nCannot assign to an immutable value\n"),
		PrintedCase(#"class A { has $.x is built(:bind) }; say A.new.x.raku, " ", A.new(x => Nil).x.raku"#, "Any Nil\n"),
		PrintedCase(#"class A { has $.x is built(:bind) is default(4) }; say A.new.x, " ", A.new(x => Nil).x.raku"#, "4 Nil\n"),
		// Positional and associative attributes are assigned as usual.
		PrintedCase(#"class A { has @.a is built(:bind) }; my @v = 1, 2; my $o = A.new(a => @v); @v.push: 3; say $o.a"#, "[1 2]\n"),
		PrintedCase(#"class A { has @.a is built(:bind) }; say A.new(a => (1, 2)).a.raku, A.new.a.raku, A.new(a => 5).a.raku"#, "[1, 2][][5]\n"),
		PrintedCase(#"class A { has %.a is built(:bind) }; my %v = :1a; my $o = A.new(a => %v); %v<b> = 2; say $o.a.elems"#, "1\n"),
		PrintedCase(#"class A { has &.a is built(:bind) }; say A.new(a => { 5 }).a.()"#, "5\n"),
		PrintedCase(#"class A { has $!x is built(:bind); method g { $!x } }; say A.new(x => 3).g"#, "3\n"),
		PrintedCase(#"class A { has int $.x is built(:bind) }; say A.new(x => 3).x"#, "3\n"),
		// There is no coercion when binding.
		PrintedCase(#"class A { has Int() $.x is built(:bind) }; say A.new(x => "3").x.raku; class B { has Int() $.x is built(:bind) = "4" }; say B.new.x.raku"#, "\"3\"\n\"4\"\n"),
		PrintedCase(#"class A { has $.x is built(:bind) is rw }; my $o = A.new(x => 3); my $c = $o.clone; try $c.x = 4; say $!.^name"#, "X::Assignment::RO\n"),
	]

	@Test("the argument and the default are bound, not copied", arguments: AttributeBuiltProgramTests.bindCases)
	func binding(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let requiredCases: [PrintedCase] = [
		PrintedCase(#"class A { has $!x is built is required; method g { $!x } }; say A.new(x => 3).g; try A.new; say $!.^name"#, "3\nX::Attribute::Required\n"),
		PrintedCase(#"class A { has $.x is built(False) is required }; try A.new(x => 3); say $!.^name"#, "X::Attribute::Required\n"),
		PrintedCase(#"class A { has $.x is built(False) is required; submethod TWEAK { $!x = 5 } }; try A.new(x => 3); say $!.^name"#, "X::Attribute::Required\n"),
		PrintedCase(#"class A { has $.x is built(False) is required; submethod BUILD { $!x = 5 } }; say A.new(x => 3).x"#, "5\n"),
		PrintedCase(#"class A { has Int:D $!x is built is required; method g { $!x } }; say A.new(x => 3).g"#, "3\n"),
		PrintedCase(#"class A { has $.x is built(:bind) is required }; say A.new(x => 3).x; try A.new; say $!.^name"#, "3\nX::Attribute::Required\n"),
	]

	@Test("is built together with is required", arguments: AttributeBuiltProgramTests.requiredCases)
	func required(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { has $!x is built(0) }"#, "X::AdHoc", "Don't know how to handle 'is built(0)' trait"),
		RaisedCase(#"say 'x'; class A { has $!x is built("yes") }"#, "X::AdHoc", "Don't know how to handle 'is built(\"yes\")' trait"),
		RaisedCase(#"say 'x'; class A { has $!x is built(:foo) }"#, "X::AdHoc", "Don't know how to handle 'is built(:foo)' trait"),
		RaisedCase(#"say 'x'; class A { has $!x is built(True, :bind) }"#, "X::AdHoc", "Don't know how to handle 'is built($(Bool::True, :bind))' trait"),
		RaisedCase(#"say 'x'; class A { has Int:D $!x is built }"#, "X::Syntax::Variable::MissingInitializer", "Attribute definition of type Int:D needs to be marked as required or given an initializer"),
		RaisedCase(#"say 'x'; class A { my $.x is built }"#, "X::Comp::Trait::Unknown", "Can't use unknown trait 'is' -> 'built' in  variable declaration."),
		RaisedCase(#"say 'x'; my $x is built = 5"#, "X::Comp::Trait::Unknown", "Can't use unknown trait 'is' -> 'built' in  variable declaration."),
		RaisedCase(#"say 'x'; class A { method m is built { 5 } }"#, "X::Comp::Trait::Unknown", "Can't use unknown trait 'is' -> 'built' in method declaration."),
		RaisedCase(#"class A { has Int $.x is built(:bind) }; A.new(x => "a")"#, "X::TypeCheck::Binding", "Type check failed in binding; expected Int but got Str (\"a\")"),
		RaisedCase(#"class A { has Int $.x is built(:bind) = "a".lc }; A.new"#, "X::TypeCheck::Binding", "Type check failed in binding; expected Int but got Str (\"a\")"),
		RaisedCase(#"class A { has Int $.x is built(:bind) }; A.new(x => Nil)"#, "X::TypeCheck::Binding", "Type check failed in binding; expected Int but got Nil (Nil)"),
		RaisedCase(#"class A { has &.a is built(:bind) }; A.new(a => 5)"#, "X::TypeCheck::Binding", "Type check failed in binding; expected Callable but got Int (5)"),
		RaisedCase(#"class A { has $.x is built(:bind) is rw }; A.new(x => 5).x = 7"#, "X::Assignment::RO", "Cannot modify an immutable Int (5)"),
		RaisedCase(#"class A { has $.x is built(:bind); method s { $!x = 9 } }; A.new(x => 5).s"#, "X::AdHoc", "Cannot assign to an immutable value"),
		RaisedCase(#"class A { has $.x is built(:bind) }; A.new(x => 3).clone(x => 4)"#, "X::Assignment::RO", "Cannot modify an immutable Int (3)"),
		RaisedCase(#"class A { has int $.x is built(:bind) }; A.new(x => "a")"#, "X::AdHoc", "This type cannot unbox to a native integer: P6opaque, Str"),
		RaisedCase(#"class A { has $!x is required("why") is built }; A.new"#, "X::Attribute::Required", "The attribute '$!x' is required because why,\nbut you did not provide a value for it."),
		RaisedCase(#"role R { has $.x is built(False) = 7 }; say (5 but R).x; (5 but R(8)).x"#, "X::Role::Initialization", "Can only supply an initialization value for a role if it has a single public attribute, but this is not the case for 'R'", printed: "7\n"),
	]

	@Test("forms of is built that are refused", arguments: AttributeBuiltProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
