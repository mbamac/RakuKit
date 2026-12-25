// Defaults and types of attributes as whole programs: what a default sees, how
// collections are filled, `Nil`, `Mu` and `is default`, shapes and container
// types, `has` with a list, attributes without a twigil, the errors of a value
// of the wrong type and native attributes.
//
// Expected values come from running the language, except that here a native
// string without a value is empty, a set attribute keeps what it is given and
// `.= new` without a type works.

import RakuKit
import Testing

@Suite("Programs: defaults of attributes")
struct AttributeDefaultProgramTests {
	static let visibilityCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.a = 1; has $.b = $!a + 1; has $.c = self.b + 1 }; for A.new, A.new(:a(10)), A.new(:b(5)) { say .a, ' ', .b, ' ', .c }"#, "1 2 3\n10 11 12\n1 5 6\n"),
		// A later attribute is seen only when it was given to `new`.
		PrintedCase(#"class A { has $.b = $!a; has $.a = 1 }; say A.new.b.raku, ' ', A.new(:a(10)).b"#, "Any 10\n"),
		PrintedCase(#"class P { has $.p = 3 }; class A is P { has $.b = self.p * 2 }; say A.new.b, ' ', A.new(:p(5)).b"#, "6 10\n"),
		// A method overridden below, called from a default above, finds the
		// attributes of the subclass still empty.
		PrintedCase(#"class P { has $.p = self.v; method v { 'P' } }; class A is P { has $.x = 9; method v { 'A' ~ ($!x // 'undef') } }; my $a = A.new; say $a.p, ' ', $a.x"#, "Aundef 9\n"),
		// A given value skips the expression.
		PrintedCase(#"my $n = 0; class A { has $.id = ++$n }; say A.new.id, A.new.id, A.new(:id(9)).id, A.new.id"#, "1293\n"),
		PrintedCase(#"class A { has $.a = { 5 }; has &.c = { 6 } }; my $o = A.new; say $o.a.^name, $o.a.(), $o.c.()"#, "Block56\n"),
		PrintedCase(#"class A { has $.s = self.WHAT; has $.u = $?CLASS }; my $a = A.new; say $a.s.^name, $a.u.^name"#, "AA\n"),
		PrintedCase(#"class A { has $.a = 1; has $.c = { $.a + 1 } }; say A.new.c.()"#, "2\n"),
		PrintedCase(#"class A { has $a = 1; has $.c = $a + 1 }; say A.new.c"#, "2\n"),
		// Attributes of a role come after those of the class.
		PrintedCase(#"my @l; role R { has $.x = do { @l.push('x'); 1 } }; class A does R { has $.y = do { @l.push('y'); 2 } }; class B is A { has $.z = do { @l.push('z'); 3 } }; B.new; say @l.join(' ')"#, "y x z\n"),
	]

	@Test("what a default sees", arguments: AttributeDefaultProgramTests.visibilityCases)
	func visibility(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let virtualCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { has $.a = 1; has $.c = $.a + 1 }"#, "X::Syntax::VirtualCall", "Virtual method call $.a may not be used on partially constructed object (maybe you mean $!a for direct attribute access here?)"),
		RaisedCase(#"class P { has $.p = 3 }; class A is P { has $.c = $.p * 3 }"#, "X::Syntax::VirtualCall", "Virtual method call $.p may not be used on partially constructed object (maybe you mean $!p for direct attribute access here?)"),
		RaisedCase(#"class A { has $.a = 1; has $.c = "x$.a" }"#, "X::Syntax::VirtualCall", "Virtual method call $.a may not be used on partially constructed object (maybe you mean $!a for direct attribute access here?)"),
		RaisedCase(#"class A { has $.a = 1; method m { 5 }; has $.c = $.m }"#, "X::Syntax::VirtualCall", "Virtual method call $.m may not be used on partially constructed object (maybe you mean $!m for direct attribute access here?)"),
	]

	@Test("a virtual call in a default is refused", arguments: AttributeDefaultProgramTests.virtualCases)
	func virtualCall(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let collectionCases: [PrintedCase] = [
		PrintedCase(#"class A { has @.a = 1, 2; has @.b = [1, 2]; has @.c = (1, 2), 3; has @.d = 5; has @.e = 1..3; has @.f = Nil; has @.g = Empty; has @.h = [1,2], }; my $a = A.new; say $a.a.raku, $a.b.raku, $a.c.raku, $a.d.raku; say $a.e.raku, $a.f.raku, $a.g.raku, $a.h.raku"#, "[1, 2][1, 2][(1, 2), 3][5]\n[1, 2, 3][Any][][[1, 2],]\n"),
		PrintedCase(#"class A { has %.a = a => 1; has %.b = { :b(1) }; has %.c = :a(1), :b(2); has %.d = <a b c d>; has %.e = () }; my $a = A.new; say $a.a.raku, $a.b.raku; say $a.c.raku, $a.d.raku, $a.e.raku"#, "{:a(1)}{:b(1)}\n{:a(1), :b(2)}{:a(\"b\"), :c(\"d\")}{}\n"),
		// Every object has a collection of its own.
		PrintedCase(#"class A { has @.a = 1, 2 }; my $x = A.new; $x.a.push(3); say $x.a.raku, A.new.a.raku"#, "[1, 2, 3][1, 2]\n"),
		PrintedCase(#"class A { has @.a }; say A.new(:a(5)).a.raku, A.new(:a("a b")).a.raku, A.new(:a([1,2],)).a.raku"#, "[5][\"a b\"][[1, 2],]\n"),
		PrintedCase(#"class A { has @.a }; my @z = 1, 2; my $o = A.new(:a(@z)); @z.push(3); say $o.a.raku"#, "[1, 2]\n"),
		PrintedCase(#"class A { has $.a }; my $z = 1; my $o = A.new(:a($z)); $z = 3; say $o.a"#, "1\n"),
		PrintedCase(#"class A { has %.h }; say A.new(:h(:k(1))).h.raku, A.new(:h((:k(1), :l(2)))).h.raku, A.new(:h<a b>).h.raku, A.new(:h(())).h.raku"#, "{:k(1)}{:k(1), :l(2)}{:a(\"b\")}{}\n"),
		// A scalar attribute keeps a collection by reference.
		PrintedCase(#"class A { has $.x }; say A.new(:x(1,2)).x.raku, ' ', A.new(:x[1,2]).x.raku, ' ', A.new(:x(Empty)).x.raku"#, "(1, 2) [1, 2] Empty\n"),
		PrintedCase(#"class A { has $.x = (1,2); has $.y = 1, 2 }; my $a = A.new; say $a.x.raku, ' ', $a.y"#, "(1, 2) 1\n"),
	]

	@Test("collections are filled as by an assignment", arguments: AttributeDefaultProgramTests.collectionCases)
	func collections(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let itemizedListCases: [PrintedCase] = [
		PrintedCase(#"class A { has @.a }; say A.new(:a($(1,2))).a.raku"#, "[(1, 2),]\n")
	]

	@Test("a list in an item container fills an array attribute as one element", arguments: AttributeDefaultProgramTests.itemizedListCases)
	func itemizedList(_ testCase: PrintedCase) {
		withKnownIssue("an itemized list given to an array attribute is flattened") {
			try expectListProgram(testCase)
		}
	}

	static let oddCases: [RaisedCase] = [
		RaisedCase(#"class A { has %.h }; A.new(:h(1))"#, "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:\nOnly saw: 1"),
		RaisedCase(#"class A { has %.x is required }; A.new(:x(Nil))"#, "X::Hash::Store::OddNumber", nil),
	]

	@Test("an odd number of elements for a hash attribute", arguments: AttributeDefaultProgramTests.oddCases)
	func odd(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let emptyCases: [PrintedCase] = [
		PrintedCase(#"class A { has Int $.x; has Str @.s; has Int %.h }; my $a = A.new; say $a.x.^name, ' ', $a.s.^name, ' ', $a.h.^name"#, "Int Array[Str] Hash[Int]\n"),
		PrintedCase(#"class A { has Real $.x; has Positional $.p; has Callable $.c; has &.f }; my $a = A.new; say $a.x.^name, ' ', $a.p.^name, ' ', $a.c.^name, ' ', $a.f.^name"#, "Real Positional Callable Callable\n"),
		PrintedCase(#"class A { has Int:U $.u; has Int:_ $.y }; say A.new.u.raku, ' ', A.new.y.raku"#, "Int Int\n"),
		PrintedCase(#"subset Pos of Int where * > 0; class A { has Pos $.x }; say A.new.x.^name"#, "Pos\n"),
		PrintedCase(#"class A { has Mu $.m; has $.a; has Any $.b }; my $a = A.new; say $a.m.raku, ' ', $a.a.raku, ' ', $a.b.raku"#, "Mu Any Any\n"),
		PrintedCase(#"class A { has Mu $.m = 5 }; say A.new.m, ' ', A.new(:m(Nil)).m.raku, ' ', A.new(:m(any(1,2))).m.raku"#, "5 Mu any(1, 2)\n"),
		PrintedCase(#"class A { has $.x }; say A.new(:x(any(1,2))).x.raku"#, "any(1, 2)\n"),
		PrintedCase(#"class A { has $.x is rw = 5 }; my $o = A.new; $o.x = Nil; say $o.x.raku, ' ', A.new(:x(Nil)).x.raku"#, "Any Any\n"),
		PrintedCase(#"class A { has Int $.x = 7 }; say A.new(:x(Nil)).x.raku, ' ', A.new(:x(Int)).x.raku"#, "Int Int\n"),
		PrintedCase(#"class A { has Int $.x = Nil }; say A.new.x.raku"#, "Int\n"),
		PrintedCase(#"class A { has $.x is default(42) }; say A.new.x, ' ', A.new(:x(1)).x, ' ', A.new(:x(Nil)).x"#, "42 1 42\n"),
		PrintedCase(#"class A { has $.x is default(42) = 7 }; say A.new.x, ' ', A.new(:x(Nil)).x"#, "7 42\n"),
		PrintedCase(#"class A { has $.x is default(42) is rw }; my $o = A.new(:x(1)); $o.x = Nil; say $o.x"#, "42\n"),
		PrintedCase(#"class A { has Int:D $.x is default(0) }; say A.new.x, A.new(:x(Nil)).x"#, "00\n"),
		PrintedCase(#"class A { has @.x is default(7) }; my $o = A.new; say $o.x[3], ' ', $o.x.raku"#, "7 []\n"),
		PrintedCase(#"class A { has %.x is default(7) }; my $o = A.new; say $o.x<a>, ' ', $o.x.raku"#, "7 {}\n"),
	]

	@Test("the value of an attribute nothing was given to", arguments: AttributeDefaultProgramTests.emptyCases)
	func empty(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let typeFailureCases: [RaisedCase] = [
		RaisedCase(#"class A { has Int $.x }; A.new(:x("a"))"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $!x; expected Int but got Str (\"a\")"),
		RaisedCase(#"class A { has Int:D $.x = 5 }; A.new(:x(Int))"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $!x; expected Int:D but got Int (Int) (perhaps Nil was assigned to a :D which had no default?)"),
		RaisedCase(#"class A { has Int:D $.x = 5 }; A.new(:x(Nil))"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $!x; expected Int:D but got Int (Int) (perhaps Nil was assigned to a :D which had no default?)"),
		RaisedCase(#"class A { has Int @.x }; A.new(:x(1,"a"))"#, "X::TypeCheck::Assignment", "Type check failed for an element of @!x; expected Int but got Str (\"a\")"),
		RaisedCase(#"class A { has Int %.x }; A.new(:x{:a<b>})"#, "X::TypeCheck::Assignment", "Type check failed for an element of %!x; expected Int but got Str (\"b\")"),
		RaisedCase(#"class A { has Int @.x = "a", 1 }; A.new"#, "X::TypeCheck::Assignment", "Type check failed for an element of @!x; expected Int but got Str (\"a\")"),
		RaisedCase(#"class A { has Int $.x = "a".lc }; A.new"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $!x; expected Int but got Str (\"a\")"),
		RaisedCase(#"class A { has Any $.b }; A.new(:b(Mu))"#, "X::TypeCheck::Assignment", "Type check failed in assignment to $!b; expected Any but got Mu (Mu)"),
		RaisedCase(#"class A { has &.f }; A.new(:f(1))"#, "X::TypeCheck::Assignment", "Type check failed in assignment to &!f; expected Callable but got Int (1)"),
		RaisedCase(#"class A { has $.x where * > 0 = -5 }; A.new"#, "X::TypeCheck::Assignment", nil),
		RaisedCase(#"class A { has $.x where * > 0 }; A.new(:x(-1))"#, "X::TypeCheck::Assignment", nil),
		RaisedCase(#"say 'x'; class A { has Int $.x = "a" }"#, "X::TypeCheck::Attribute::Default", "Can never assign default value Str (\"a\") to attribute '$!x', it expects: Int"),
		RaisedCase(#"say 'x'; class A { has Int $.x is default("a") }"#, "X::TypeCheck::Attribute::Default", "Can never assign default value Str (\"a\") to attribute '$!x', it expects: Int"),
		RaisedCase(#"say 'x'; class A { has Int:D $.x }"#, "X::Syntax::Variable::MissingInitializer", "Attribute definition of type Int:D needs to be marked as required or given an initializer"),
		RaisedCase(#"class A { has Int:D $!x }"#, "X::Syntax::Variable::MissingInitializer", "Attribute definition of type Int:D needs to be marked as required or given an initializer"),
	]

	@Test("a value of the wrong type", arguments: AttributeDefaultProgramTests.typeFailureCases)
	func typeFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let containerCases: [PrintedCase] = [
		PrintedCase(#"class A { has @.a[3] }; say A.new.a.shape.raku, ' ', A.new(:a(1,2)).a.raku"#, "(3,) Array.new(:shape(3,), [1, 2, Any])\n"),
		PrintedCase(#"class A { has @.a[2;2] }; say A.new(:a((1,2),(3,4))).a.raku"#, "Array.new(:shape(2, 2), [1, 2], [3, 4])\n"),
		PrintedCase(#"my $n = 3; class A { has @.a[$n] }; say A.new.a.shape.raku"#, "(3,)\n"),
		PrintedCase(#"class A { has int @.a[3] }; say A.new.a.^name, ' ', A.new(:a(1,2,3)).a.join(',')"#, "array[int] 1,2,3\n"),
		PrintedCase(#"class A { has %.s is Set }; say A.new.s.^name, ' ', A.new.s.elems, ' ', A.new(:s<a b>).s<a>, ' ', A.new(:s<a b>).s.elems"#, "Set 0 True 2\n"),
		PrintedCase(#"class A { has %.s is SetHash; has @.l is List }; my $a = A.new(:s<a b>, :l(1,2)); say $a.s.^name, $a.s.elems, ' ', $a.l.raku"#, "SetHash2 (1, 2)\n"),
		PrintedCase(#"class A { has %.b is Bag }; my $o = A.new(:b<a a b>); say $o.b<a>"#, "2\n"),
	]

	@Test("shapes and container types of attributes", arguments: AttributeDefaultProgramTests.containerCases)
	func containers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let containerFailureCases: [RaisedCase] = [
		RaisedCase(#"class A { has @.a[3] }; A.new(:a(1,2,3,4))"#, "X::AdHoc", "Index 3 for dimension 1 out of range (must be 0..2)"),
		RaisedCase(#"class A { has @.a[3] }; A.new.a.push(1)"#, "X::IllegalOnFixedDimensionArray", "Cannot push a fixed-dimension array"),
		RaisedCase(#"say 'x'; class A { has @.a[3] = 1,2,3 }"#, "X::Comp::NYI", nil),
		RaisedCase(#"class A { has %.s is Set = <a b> }"#, "X::Comp::NYI", nil),
		RaisedCase(#"class A { has ($.a, $.b) = 1, 2 }"#, "X::Comp::AdHoc", "Cannot assign to a list of 'has' scoped declarations"),
	]

	@Test("forms of attributes that are refused", arguments: AttributeDefaultProgramTests.containerFailureCases)
	func containerFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let listCases: [PrintedCase] = [
		PrintedCase(#"class A { has ($a, $.b, $!c, @.d, %!e); submethod BUILD(:$!a, :$!b) { }; method t { ($a, $!b, $!c, @!d, %!e) } }; say A.new(:a(1), :b(2)).t.raku"#, "(1, 2, Any, [], {})\n"),
		PrintedCase(#"class A { has Int ($.a, $.b) }; say A.new.a.raku, A.new.b.raku"#, "IntInt\n"),
		PrintedCase(#"class A { has (Int $.a, Str $.b) }; say A.new.a.raku, A.new.b.raku"#, "IntStr\n"),
		PrintedCase(#"class A { has ($.a, $.b) is rw }; my $o = A.new(:a(1)); $o.a = 5; say $o.a, $o.b.raku"#, "5Any\n"),
		PrintedCase(#"class A { has $x; method set($a) { $x = $a }; method get { $!x } }; my $o = A.new(:x(1)); say $o.get.raku; $o.set(3); say $o.get"#, "Any\n3\n"),
		PrintedCase(#"class A { has $x = 5; has @y = 1,2; method get { "$x $!x @y[] @!y[]" } }; say A.new.get"#, "5 5 1 2 1 2\n"),
		PrintedCase(#"class A { has $x; submethod BUILD(:$!x) { }; method get { $x } }; say A.new(:x(4)).get"#, "4\n"),
		PrintedCase(#"class A { has $x; submethod BUILD(:$x) { }; method get { $x } }; say A.new(:x(4)).get.raku"#, "Any\n"),
		PrintedCase(#"class A { has $.x = 1; method x { 'own' } }; say A.new.x"#, "own\n"),
		PrintedCase(#"class P { has $.x = 1 }; class A is P { has $.x = 2; method up { self.P::x } }; my $a = A.new; say $a.x, $a.up; say A.new(:x(7)).up"#, "21\n7\n"),
		PrintedCase(#"class A { has $.foo-bar = 1; has $.ż = 3 }; my $a = A.new(:ż(4)); say $a.foo-bar, $a.ż"#, "14\n"),
		PrintedCase(#"class A { has $.x .= new }; say A.new.x.raku"#, "Any.new\n"),
		PrintedCase(#"class A { has Array $.x .= new; has Str $.s .= new }; say A.new.x.raku, A.new.s.raku"#, "[]\"\"\n"),
	]

	@Test("lists of attributes and other forms of has", arguments: AttributeDefaultProgramTests.listCases)
	func lists(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let builtCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x is built(False) = 3; has $!y is built = 4; method y { $!y } }; my $a = A.new(:x(1), :y(9)); say $a.x, ' ', $a.y"#, "3 9\n"),
		PrintedCase(#"class A { has $.x is built(:bind) }; my $v = 3; my $o = A.new(:x($v)); $v = 4; say $o.x"#, "4\n"),
	]

	@Test("is built decides what new sets", arguments: AttributeDefaultProgramTests.builtCases)
	func built(_ testCase: PrintedCase) {
		withKnownIssue("the trait is built with an argument is not supported") {
			try expectListProgram(testCase)
		}
	}

	static let keyedHashCases: [PrintedCase] = [
		PrintedCase(#"class A { has %.h{Int} }; my $o = A.new; $o.h{3} = 1; say $o.h.^name, ' ', $o.h.keys.head.^name"#, "Hash[Any,Int] Int\n")
	]

	@Test("a hash attribute with typed keys", arguments: AttributeDefaultProgramTests.keyedHashCases)
	func keyedHash(_ testCase: PrintedCase) {
		withKnownIssue("an attribute cannot be a hash with typed keys") {
			try expectListProgram(testCase)
		}
	}

	static let coercionCases: [PrintedCase] = [
		PrintedCase(#"class A { has Int() $.x; has Int(Str) $.y = "7" }; say A.new(:x("5")).x + A.new.y, ' ', A.new.x.raku"#, "12 Int\n")
	]

	@Test("an attribute of a coercion type", arguments: AttributeDefaultProgramTests.coercionCases)
	func coercion(_ testCase: PrintedCase) {
		withKnownIssue("an attribute cannot have a coercion type") {
			try expectListProgram(testCase)
		}
	}

	static let classAttributeCases: [PrintedCase] = [
		PrintedCase(#"class A { my $.count = 3; our $.total = 4; has $.x }; say A.count, A.new.count, A.total"#, "334\n")
	]

	@Test("attributes of the class itself", arguments: AttributeDefaultProgramTests.classAttributeCases)
	func classAttributes(_ testCase: PrintedCase) {
		withKnownIssue("class attributes declared with my or our are not supported") {
			try expectListProgram(testCase)
		}
	}

	static let nativeCases: [PrintedCase] = [
		PrintedCase(#"class A { has int $.i; has num $.n; has uint $.u }; my $a = A.new; say $a.i, ' ', $a.n.raku, ' ', $a.u"#, "0 0e0 0\n"),
		PrintedCase(#"class A { has str $.s }; say A.new.s.raku"#, "\"\"\n"),
		PrintedCase(#"class A { has int $.i = 3; has num $.n = 1e0; has str $.s = "q"; has uint8 $.u = 300 }; my $a = A.new; say $a.i, ' ', $a.n, ' ', $a.s, ' ', $a.u"#, "3 1 q 44\n"),
		PrintedCase(#"class A { has int $.i = "5".Int }; say A.new.i"#, "5\n"),
		// A sized type wraps the value around.
		PrintedCase(#"class A { has uint8 $.x; has int8 $.y }; my $a = A.new(:x(300), :y(200)); say $a.x, ' ', $a.y; my $b = A.new(:x(-1), :y(-200)); say $b.x, ' ', $b.y"#, "44 -56\n255 56\n"),
		PrintedCase(#"class A { has int @.a; has num @.n }; say A.new.a.^name, ' ', A.new(:a(5,6)).a.join(',')"#, "array[int] 5,6\n"),
		PrintedCase(#"class A { has int @.a = 1, 2 }; my $o = A.new; $o.a.push(5); say $o.a.join(',')"#, "1,2,5\n"),
		PrintedCase(#"class A { has int @.a; submethod TWEAK { @!a = 1, 2 } }; say A.new.a.join(',')"#, "1,2\n"),
	]

	@Test("native attributes", arguments: AttributeDefaultProgramTests.nativeCases)
	func natives(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let unboxCases: [RaisedCase] = [
		RaisedCase(#"class A { has int $.x }; A.new(:x("5"))"#, "X::AdHoc", "This type cannot unbox to a native integer: P6opaque, Str"),
		RaisedCase(#"class A { has int $.x }; A.new(:x(1.5))"#, "X::AdHoc", "This type cannot unbox to a native integer: P6opaque, Rat"),
		RaisedCase(#"class A { has num $.n }; A.new(:n(1))"#, "X::AdHoc", "This type cannot unbox to a native number: P6opaque, Int"),
		RaisedCase(#"class A { has str $.s }; A.new(:s(1))"#, "X::AdHoc", "This type cannot unbox to a native string: P6opaque, Int"),
		RaisedCase(#"class A { has int $.x }; A.new(:x(Int))"#, "X::AdHoc", "Cannot unbox a type object (Int) to int."),
		RaisedCase(#"class A { has int $.x }; A.new(:x(Nil))"#, "X::AdHoc", "Cannot unbox a type object (Nil) to int."),
		RaisedCase(#"class A { has str $.s }; A.new(:s(Str))"#, "X::AdHoc", "Cannot unbox a type object (Str) to a str."),
		RaisedCase(#"class A { has int $.x }; A.new(:x(2**70))"#, "X::AdHoc", "Cannot unbox 71 bit wide bigint into native integer. Did you mix int and Int or literals?"),
	]

	@Test("a value that does not fit a native attribute", arguments: AttributeDefaultProgramTests.unboxCases)
	func unbox(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
