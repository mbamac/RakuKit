// Classes derived from `Array`, `List` and `Hash` as whole programs: `new` and
// `bless`, own attributes, the types of results, which overridden methods the
// built-in code calls, element types, identity and text.
//
// Expected values come from running the language, except that here a class
// derived from Hash whose own `new` calls the inherited one builds the hash.

import RakuKit
import Testing

@Suite("Programs: subclasses of Array, List and Hash")
struct CollectionParentProgramTests {
	static let arrayCases: [PrintedCase] = [
		PrintedCase(#"class X is Array { method t { self.join('-') } }; say X.new.raku, X.new(1,2).raku, X.new((1,2)).raku; say X.new([1,2],3).raku, X.new(1..3).raku; say X.new(1,2).t"#, "[][1, 2][1, 2]\n[[1, 2], 3][1, 2, 3]\n1-2\n"),
		// `new` runs no construction plan; `bless` does.
		PrintedCase(#"class X is Array { has $.a = 7; submethod TWEAK { say 'TWEAK' } }; say X.new(1,2).a.raku, ' ', X.new(:a(5)).a.raku; say X.bless(:a(5)).a; say X.bless.a"#, "Any Any\nTWEAK\n5\nTWEAK\n7\n"),
		PrintedCase(#"class X is Array { has $.a is rw; has @.l; submethod BUILD { say 'BUILD' } }; my $x = X.new(1,2); $x.a = 3; say $x.a, ' ', $x.l.raku, ' ', $x.elems"#, "3 [] 2\n"),
		PrintedCase(#"class X is Array { has $.a is required }; say X.new(1).elems; try X.bless; say $!.^name"#, "1\nX::Attribute::Required\n"),
		PrintedCase(#"class X is Array { has $.a; method new(*@v, :$a) { my $o = self.bless(:$a); $o.append(@v); $o } }; my $x = X.new(1,2,:a(4)); say $x.raku, ' ', $x.a"#, "$[1, 2] 4\n"),
		PrintedCase(#"class X is Array { method new(*@v) { nextwith(|@v.map(* * 2)) } }; say X.new(1,2).raku"#, "[2, 4]\n"),
		PrintedCase(#"class X is Array { method new { self.bless } }; my $x = X.new; $x.push(3); say $x.raku"#, "$[3]\n"),
		PrintedCase(#"class A { has $.x = 3 }; class X is Array is A { }; say X.new(1,2).x.raku, ' ', X.new(1).elems, ' ', X.^mro.map(*.^name).join(',')"#, "Any 1 X,Array,List,Cool,A,Any,Mu\n"),
	]

	@Test("constructing an array subclass", arguments: CollectionParentProgramTests.arrayCases)
	func arrays(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let arrayKindCases: [PrintedCase] = [
		PrintedCase(#"class X is Array { }; my $x = X.new(1,2); say $x.^name, ' ', $x.List.^name, ' ', $x.Array.^name, ' ', $x.list.^name; say $x.map(* + 1).^name, ' ', $x.reverse.^name, ' ', $x.sort.^name, ' ', $x.Seq.^name"#, "X List Array X\nSeq Seq Seq Seq\n"),
		PrintedCase(#"class X is Array { }; my $x = X.new(1,2); say $x.gist, ' ', $x.Str, ' ', $x.raku; say $x.elems, ' ', +$x, ' ', $x.clone.^name, ' ', $x.push(3).^name"#, "[1 2] 1 2 $[1, 2]\n2 2 X X\n"),
		PrintedCase(#"class X is Array { }; my $x = X.new(1,2); say $x eqv [1,2], ' ', $x eqv X.new(1,2), ' ', $x === X.new(1,2), ' ', $x === $x; say $x ~~ [1,2], ' ', [1,2] ~~ $x, ' ', $x ~~ Array, ' ', [1] ~~ X"#, "False True False True\nTrue True True False\n"),
		PrintedCase(#"class X is Array { }; my $x = X.new(1,2); say $x.WHICH.^name, ' ', so $x.WHICH.Str ~~ /^ 'X|' \d+ $/; say $x.^mro.map(*.^name).join(',')"#, "ObjAt True\nX,Array,List,Cool,Any,Mu\n"),
		PrintedCase(#"class X is Array { }; my @a is X; @a.push(1); @a = 1, 2, 3; say @a.^name, @a.elems, @a[1]; my @b = @a; say @b.^name"#, "X32\nArray\n"),
		PrintedCase(#"class X is Array { }; my @a is X = 1, 2; say @a.^name, @a.join(',')"#, "X1,2\n"),
		PrintedCase(#"class X is Array { }; my @a := X.new(1,2); say @a.^name, ' ', (@a = 5, 6).^name, ' ', @a.join(','); my @b = X.new(1,2); say @b.^name"#, "X X 5,6\nArray\n"),
		PrintedCase(#"class X is Array { }; sub f(@a) { @a.^name }; sub g(Array $a) { $a.^name }; sub h(X $a) { $a.^name }; my $x = X.new(1,2); say f($x), g($x), h($x)"#, "XXX\n"),
		PrintedCase(#"class X is Array { }; my $x = X.new(1,2); my ($p, $q) = |$x; say $p, $q, ' ', $x.Slip.^name, ' ', (|$x, 3).elems"#, "12 Slip 3\n"),
		PrintedCase(#"class X is Array { }; my $x = X.new(1,2); my $c = $x.clone; $c.push(3); say $c.^name, ' ', $c.join, ' ', $x.join"#, "X 123 12\n"),
		PrintedCase(#"class X is Array { has $.x is rw }; my $o = X.new(1,2); $o.x = 3; say $o.clone.x, ' ', $o.clone(:x(5)).x"#, "3 3\n"),
		PrintedCase(#"class X is Array { }; say X.new(:shape(2)).raku; my $x = X.new; $x[3] = 1; say $x.raku"#, "X.new(:shape(2,), [Any, Any])\n$[Any, Any, Any, 1]\n"),
		PrintedCase(#"class X is Array { has $.a is rw = 7 }; my $x = X.new(1); $x.a = 3; say $x eqv X.new(1)"#, "True\n"),
	]

	@Test("types of results and identity of an array subclass", arguments: CollectionParentProgramTests.arrayKindCases)
	func arrayKinds(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let arrayOverrideCases: [PrintedCase] = [
		PrintedCase(#"class X is Array { method AT-POS($i) { "at$i" } }; my $x = X.new(1,2); say $x[0], ' ', $x[0,1].join(','), ' ', $x[*-1]; say $x.raku, ' ', $x.join('-'), ' ', $x.map({ $_ }).join('|'), ' ', $x.head, ' ', $x.first"#, "at0 at0,at1 at1\n$[1, 2] 1-2 1|2 1 1\n"),
		PrintedCase(#"class X is Array { method elems { 99 } }; my $x = X.new(1,2); say $x.elems, ' ', +$x, ' ', elems($x), ' ', $x.end, ' ', $x == 2; say $x.raku, ' ', $x.List.elems"#, "99 99 99 98 False\n$[1, 2] 2\n"),
		PrintedCase(#"class X is Array { method push(|c) { say 'push ', c.raku; nextsame } }; my $x = X.new(1); $x.push(2); push($x, 3); $x.append(4,5); $x[5] = 6; say $x.raku"#, "push \\(2)\npush \\(3)\n$[1, 2, 3, 4, 5, 6]\n"),
		PrintedCase(#"class X is Array { method ASSIGN-POS($i, \v) { say "assign $i"; nextwith($i, v * 10) } }; my $x = X.new(1); $x[0] = 5; $x[1] = 6; $x[2,3] = 7, 8; $x[4] := 9; $x[5]++; $x[6] += 2; say $x.raku"#, "assign 0\nassign 1\n$[50, 60, 7, 8, 9, 1, 2]\n"),
		PrintedCase(#"class X is Array { method STORE(|c) { say 'STORE ', c.raku; nextsame } }; my @a is X = 1,2; @a = 3,4; say @a.raku"#, "STORE \\((1, 2), :INITIALIZE)\nSTORE \\((3, 4))\n[3, 4]\n"),
		PrintedCase(#"class X is Array { method EXISTS-POS($i) { say "exists $i"; nextsame }; method DELETE-POS($i) { say "delete $i"; nextsame } }; my $x = X.new(1,2); say $x[1]:exists, ' ', $x[1]:delete, ' ', $x.raku"#, "exists 1\ndelete 1\nTrue 2 $[1]\n"),
		PrintedCase(#"class X is Array { method iterator { (10,20).iterator } }; my $x = X.new(1,2); my @y := X.new(1,2); say (gather { .take for @y }).join('|'), ' ', $x.map(*.self).join('|'); say $x.join('|'), ' ', $x.List.join('|'), ' ', @y.sort.join('|'), ' ', [+](@y), ' ', @y.sum"#, "10|20 10|20\n1|2 1|2 1|2 3 3\n"),
		PrintedCase(#"class X is Array { method Str { "S" }; method gist { "G" } }; my $x = X.new(1,2); say "$x", ~$x, ' ', $x.gist, ' ', [$x].gist"#, "SS G [G]\n"),
	]

	@Test("overridden methods of an array subclass", arguments: CollectionParentProgramTests.arrayOverrideCases)
	func arrayOverrides(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let unusedOverrideCases: [PrintedCase] = [
		PrintedCase(#"class X is Array { method AT-POS($i) { "at$i" } }; say X.new(1,2).tail"#, "2\n"),
		PrintedCase(#"class X is Array { method iterator { (10,20).iterator } }; my @y := X.new(1,2); my @c = @y; say @c.join('|')"#, "10|20\n"),
		PrintedCase(#"class X is Hash { method BIND-KEY($k, \v) { say "bind $k"; nextsame } }; my %h is X; %h<c> := 3; say %h<c>"#, "bind c\n3\n"),
	]

	@Test("overridden methods that built-in operations do not call as they should", arguments: CollectionParentProgramTests.unusedOverrideCases)
	func unusedOverrides(_ testCase: PrintedCase) {
		withKnownIssue("tail, list assignment and binding do not go through AT-POS, iterator and BIND-KEY of a subclass") {
			try expectListProgram(testCase)
		}
	}

	static let typedCases: [PrintedCase] = [
		PrintedCase(#"class X is Array[Int] { has $.a = 7 }; my $x = X.new(1,2); say $x.raku, ' ', $x.of.raku, ' ', $x.a.raku; say X.^mro.map(*.^name).join(',')"#, "Array[Int].new(1, 2) Int Any\nX,Array[Int],Array,List,Cool,Any,Mu\n"),
		PrintedCase(#"class X is Hash[Int] { }; my $x = X.new((:k(1),)); say $x.of.raku, ' ', $x<k>"#, "Int 1\n"),
	]

	@Test("a typed base", arguments: CollectionParentProgramTests.typedCases)
	func typed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let typeFailureCases: [RaisedCase] = [
		RaisedCase(#"class X is Array[Int] { }; X.new("a")"#, "X::TypeCheck::Assignment", nil),
		RaisedCase(#"class X is Array[Int] { }; my @a is X = 1,2; @a.push("x")"#, "X::TypeCheck::Assignment", nil),
		RaisedCase(#"class X is Hash[Int] { }; my %h is X; %h<a> = "x""#, "X::TypeCheck::Assignment", nil),
		RaisedCase(#"class X is Hash[Int] { }; X.new((:k("a"),))"#, "X::TypeCheck::Assignment", nil),
		RaisedCase(#"class X is array[int] { }; X.new(1)"#, "X::MustBeParametric", "X *must* be parameterized"),
	]

	@Test("element types of a typed base", arguments: CollectionParentProgramTests.typeFailureCases)
	func typeFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let listCases: [PrintedCase] = [
		PrintedCase(#"class X is List { has $.a = 7 }; say X.new.raku, X.new(1,2).elems, X.new((1,2)).elems, ' ', X.new(1,2,:a(3)).a.raku"#, "()21 Any\n"),
		PrintedCase(#"class X is List { has $.a = 5 }; say X.bless(:a(2)).a, ' ', X.bless.elems"#, "2 0\n"),
		PrintedCase(#"class X is List { }; say X.new(1,2).raku, ' ', X.new(1,2).gist, ' ', X.new(1,2)[1]; say X.new(1,2) eqv (1,2), ' ', X.new(1,2) === X.new(1,2), ' ', X.new(1,2).WHICH.^name"#, "(1, 2) (1 2) 2\nFalse False ObjAt\n"),
		PrintedCase(#"class X is List { }; say X.new(1,2).reverse.^name, ' ', X.new(1,2).List.^name"#, "Seq X\n"),
		PrintedCase(#"class X is List { }; my @a is X = 1,2; say @a.^name; try { @a[0] = 5 }; say $!.^name; try { @a.push(5) }; say $!.^name"#, "X\nX::Assignment::RO\nX::Immutable\n"),
		PrintedCase(#"class X is List { method elems { 9 }; method AT-POS($i) { "p$i" } }; my $x = X.new(1,2); say $x.elems, ' ', +$x, ' ', $x[0], ' ', $x.join('-')"#, "9 9 p0 1-2\n"),
		PrintedCase(#"class X is List { has $.x is rw }; my $o = X.new(1,2); $o.x = 3; my $c = $o.clone; say $c.^name, $c.x, $c.elems"#, "X32\n"),
	]

	@Test("a list subclass", arguments: CollectionParentProgramTests.listCases)
	func lists(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let hashCases: [PrintedCase] = [
		PrintedCase(#"class X is Hash { }; say X.new.raku, X.new(:a(1)).raku; say X.new("k", 1).raku, X.new((:k(1),)).raku, X.new("k" => 1).raku; say X.new({:k(1)}).raku"#, "{}{:a(1)}\n{:k(1)}{:k(1)}{:k(1)}\n{:k(1)}\n"),
		// `new` runs no plan, so named arguments are keys.
		PrintedCase(#"class X is Hash { has $.a = 7 }; say X.new((:k(1),)).a.raku, ' ', X.new(:z(1)).raku; say X.bless(:a(3)).a"#, "Any {:z(1)}\n3\n"),
		PrintedCase(#"class X is Hash { has $.a = 7; submethod TWEAK { say 'TWEAK' } }; my $x = X.bless(:a(1)); $x<k> = 5; say $x.a, ' ', $x<k>"#, "TWEAK\n1 5\n"),
		PrintedCase(#"class X is Hash { has $.a; method new(:$a, *%h) { my $o = self.bless(:$a); $o{.key} = .value for %h; $o } }; my $x = X.new(:a(4), :k(1)); say $x.a, ' ', $x<k>"#, "4 1\n"),
		PrintedCase(#"class X is Hash { }; my $x = X.new((:k(1),)); say $x.gist, ' ', $x<k>, ' ', $x.elems; say $x.Hash.^name, ' ', $x.Map.^name, ' ', $x.list.^name"#, "{k => 1} 1 1\nX Map List\n"),
		PrintedCase(#"class X is Hash { }; my $x = X.new((:k(1),)); say $x eqv {:k(1)}, ' ', $x eqv X.new((:k(1),)), ' ', $x === X.new((:k(1),)); say $x ~~ {:k(1)}, ' ', $x ~~ Hash, ' ', $x ~~ Associative"#, "False True False\nFalse True True\n"),
		PrintedCase(#"class X is Hash { has $.a = 7 }; my %h is X; %h<b> = 1; say %h.^name, ' ', %h<b>; %h = :c(3); say %h.raku; my %g = %h; say %g.^name"#, "X 1\n{:c(3)}\nHash\n"),
		PrintedCase(#"class X is Hash { }; my %h is X = :a(1), :b(2); say %h.^name, ' ', %h.raku"#, "X {:a(1), :b(2)}\n"),
		PrintedCase(#"class X is Hash { has $.x is rw }; my $o = X.new((:a(1),)); $o.x = 3; my $c = $o.clone; $c<b> = 3; say $c.^name, ' ', $c.elems, $o.elems, $c.x"#, "X 213\n"),
		PrintedCase(#"class X is Hash { }; sub f(%h) { %h.^name }; sub g(Hash $h) { $h.^name }; my $x = X.new((:k(1),)); say f($x), g($x)"#, "XX\n"),
	]

	@Test("a hash subclass", arguments: CollectionParentProgramTests.hashCases)
	func hashes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let hashOverrideCases: [PrintedCase] = [
		PrintedCase(#"class X is Hash { method AT-KEY($k) { "at$k" } }; my $x = X.new((:k(1),)); say $x<k>, ' ', $x<k z>.join(','); say $x.raku, ' ', $x.gist, ' ', $x.values.join, ' ', $x.pairs.raku"#, "atk atk,atz\n${:k(1)} {k => 1} 1 (:k(1),).Seq\n"),
		PrintedCase(#"class X is Hash { method AT-KEY($k) { "at$k" }; method EXISTS-KEY($k) { True }; method DELETE-KEY($k) { "del$k" } }; my %y := X.new; say %y<z>:exists, ' ', %y<z>:delete"#, "True delz\n"),
		PrintedCase(#"class X is Hash { method AT-KEY($k) is raw { nextwith($k.lc) }; method EXISTS-KEY($k) { nextwith($k.lc) }; method DELETE-KEY($k) { nextwith($k.lc) }; method ASSIGN-KEY($k, \v) { nextwith($k.lc, v) } }; my %h is X; %h<ABC> = 1; %h<Def>++; say %h<Abc>, %h<aBC>:exists, %h<DEF>:delete, %h.keys.join"#, "1True1abc\n"),
		PrintedCase(#"class X is Hash { method ASSIGN-KEY($k, \v) { say "assign $k"; nextsame }; method BIND-KEY($k, \v) { say "bind $k"; nextsame } }; my %h is X; %h<b> = 2; %h<b>++; say %h<b>"#, "assign b\n3\n"),
		PrintedCase(#"class X is Hash { method elems { 99 }; method keys { <x y> } }; my $x = X.new((:k(1),)); say $x.elems, ' ', +$x, ' ', elems($x), ' ', $x.keys.join, keys($x).join, ' ', $x.kv.join, ' ', $x.raku"#, "99 99 99 xyxy k1 ${:k(1)}\n"),
		PrintedCase(#"class X is Hash { method push(|c) { say 'push'; nextsame } }; my $x = X.new((:k(1),)); $x.push(:k(2)); push($x, (:z(1))); say $x.keys.sort.join"#, "push\npush\nkz\n"),
		PrintedCase(#"class X is Hash { method Str { "S" }; method gist { "G" } }; my $x = X.new((:k(1),)); say "$x", ' ', $x.gist, ' ', [$x].gist, ' ', $x.raku"#, "S G [G] ${:k(1)}\n"),
		PrintedCase(#"class X is Hash { method iterator { (:a(1), :b(2)).iterator } }; my %y := X.new((:k(1),)); say %y.map(*.key).join('|'), ' ', %y.keys.join, ' ', %y.raku"#, "a|b k {:k(1)}\n"),
		PrintedCase(#"class X is Hash { method STORE(\v) { nextwith(v) } }; my %h is X = :a(1); say %h.raku"#, "{:a(1)}\n"),
	]

	@Test("overridden methods of a hash subclass", arguments: CollectionParentProgramTests.hashOverrideCases)
	func hashOverrides(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// The expected values of these do not come from running the language: an
	// own `new` that hands on to the inherited one builds the hash.
	static let ownNewCases: [PrintedCase] = [
		PrintedCase(#"class X is Hash { method new(*@p) { self.Hash::new(|@p) } }; say X.new("k", 1)<k>"#, "1\n"),
	]

	@Test("an own new of a hash subclass calling the inherited one", arguments: CollectionParentProgramTests.ownNewCases)
	func ownNew(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let ownNewNextsameCases: [PrintedCase] = [
		PrintedCase(#"class X is Hash { method new(*%h) { say %h.raku; nextsame } }; my $x = X.new(:a(1)); say $x.raku"#, "{:a(1)}\n{:a(1)}\n")
	]

	@Test("an own new of a hash subclass handing on with nextsame", arguments: CollectionParentProgramTests.ownNewNextsameCases)
	func ownNewNextsame(_ testCase: PrintedCase) {
		withKnownIssue("a hash built by nextsame from an own new is shown in the wrong form") {
			try expectListProgram(testCase)
		}
	}
}
