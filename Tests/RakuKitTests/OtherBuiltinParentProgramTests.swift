// Classes derived from the other built-in types as whole programs: exceptions,
// `Parameter`, `Range`, `Pair`, sets and bags, code objects that cannot be
// made with `new`, and the types that cannot be parents.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: subclasses of other built-in types")
struct OtherBuiltinParentProgramTests {
	static let exceptionCases: [PrintedCase] = [
		PrintedCase(#"class D is Duration { }; say D.new(5).^name, ' ', D.new(5) ~~ D, ' ', D.new(5).Int, ' ', D.new(5) + 1"#, "D True 5 6\n"),
		PrintedCase(#"class X is Exception { has $.v; method message { "m$!v" } }; my $x = X.new(:v(1)); say $x.message, ' ', $x.gist, ' ', $x.Str, ' ', $x.raku; say $x ~~ Exception, ' ', X.new === X.new, ' ', $x eqv X.new(:v(1)), ' ', $x.WHICH.^name"#, "m1 m1 m1 X.new(v => 1)\nTrue False True ObjAt\n"),
		PrintedCase(#"class X is Exception { has $.v; method message { "m$!v" } }; my $x = X.new(:v(1)); try $x.throw; say $!.^name, ' ', $!.v, ' ', $! === $x"#, "X 1 True\n"),
		PrintedCase(#"class X is Exception { has $.v; method message { "m$!v" } }; sub f { fail X.new(:v(3)) }; my $r = f(); say $r.defined, ' ', $r.exception.v"#, "False 3\n"),
		PrintedCase(#"class X is Exception { has $.v; method message { "m$!v" } }; my $n = 0; { X.new(:v(3)).throw; $n = 1; CATCH { when X { .resume } } }; say $n"#, "1\n"),
		PrintedCase(#"class X is Exception { }; my $x = X.new; say $x.gist; say $x.Str; try $x.throw; say ~$!; try $x.throw; say $!.gist.lines[0]"#, "Unthrown X with no message\nSomething went wrong in (X)\nSomething went wrong in (X)\nDied with X\n"),
		PrintedCase(#"class X is Exception { has $.v; submethod TWEAK { $!v = ($!v // 0) + 1 }; method message { "t$!v" } }; say X.new(:v(4)).message, ' ', X.new.message"#, "t5 t1\n"),
		PrintedCase(#"class X is Exception { has $.v = 5; submethod BUILD(:$v) { say 'BUILD' } }; say X.new(:v(1)).v"#, "BUILD\n5\n"),
		PrintedCase(#"class X is Exception { has $.v is required; method message { "m$!v" } }; try X.new; say $!.^name; say X.new(:v(1)).message"#, "X::Attribute::Required\nm1\n"),
		PrintedCase(#"class X is X::AdHoc { has $.v }; my $x = X.new(:payload<p>, :v(1)); say $x.message, ' ', $x.v"#, "p 1\n"),
		PrintedCase(#"class X is Exception { has $.x; method message { "e$!x" } }; say X.new(:x(1)).clone(:x(2)).message"#, "e2\n"),
		PrintedCase(#"class X is Exception { method message { "m" }; method Str { "own" }; method gist { "G" } }; my $x = X.new; say "$x", ' ', $x.gist"#, "own G\n"),
	]

	@Test("a subclass of Exception", arguments: OtherBuiltinParentProgramTests.exceptionCases)
	func exceptions(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let exceptionRoleCases: [PrintedCase] = [
		PrintedCase(#"class X does X::Comp { }; say X.^mro.map(*.^name).join(',')"#, "X,Exception,Any,Mu\n")
	]

	@Test("a role of the exceptions brings their class along", arguments: OtherBuiltinParentProgramTests.exceptionRoleCases)
	func exceptionRole(_ testCase: PrintedCase) {
		withKnownIssue("the roles of the exceptions have no parent") {
			try expectListProgram(testCase)
		}
	}

	static let thrownCases: [RaisedCase] = [
		RaisedCase(#"class X is Exception { has $.v; method message { "m$!v" } }; X.new(:v(1)).throw"#, "X", "m1"),
		RaisedCase(#"class X is Exception { has $.v; method message { "m$!v" } }; die X.new(:v(2))"#, "X", "m2"),
		RaisedCase(#"class X is Exception { }; X.new(1)"#, "X::Constructor::Positional", "Default constructor for 'X' only takes named arguments"),
	]

	@Test("a thrown subclass of Exception", arguments: OtherBuiltinParentProgramTests.thrownCases)
	func thrown(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let parameterCases: [PrintedCase] = [
		PrintedCase(#"class X is Parameter { has $.p }; say X.new(p => 'v').p, ' ', X.new(p => 'v').^name"#, "v X\n"),
	]

	@Test("a subclass of Parameter", arguments: OtherBuiltinParentProgramTests.parameterCases)
	func parameters(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let parameterFieldCases: [PrintedCase] = [
		PrintedCase(#"class X is Parameter { }; say X.new(:name<$x>, :type(Int)).type.raku, ' ', X.new(:name<$x>).name"#, "Int $x\n")
	]

	@Test("name and type given to a Parameter subclass", arguments: OtherBuiltinParentProgramTests.parameterFieldCases)
	func parameterFields(_ testCase: PrintedCase) {
		withKnownIssue("new of a class derived from Parameter does not take :name and :type") {
			try expectListProgram(testCase)
		}
	}

	static let rangeCases: [PrintedCase] = [
		PrintedCase(#"class X is Range { has $.a = 7 }; say X.new(1,3).raku, ' ', X.new(1,3).a.raku, ' ', X.new(1,3,:excludes-max).gist; say X.new(1,3).elems, ' ', X.new(1,3).^name, ' ', X.new(1,3) eqv 1..3, ' ', X.new(1,3) === X.new(1,3), ' ', X.new(1,3).WHICH.Str"#, "1..3 Any 1..^3\n3 X False True X|1..3\n"),
		PrintedCase(#"class X is Range { }; say (X.new(1,3) + 1).^name, ' ', (X.new(1,3) + 1), ' ', 2 ~~ X.new(1,3), ' ', X.new(1,3).sum"#, "X 2..4 True 6\n"),
		PrintedCase(#"class X is Range { has $.a is rw }; my $x = X.new(1,3); $x.a = 4; say $x.a, ' ', $x"#, "4 1..3\n"),
		PrintedCase(#"class X is Range { method min { 100 } }; my $x = X.new(1,3); say $x.min, ' ', $x.sum"#, "100 6\n"),
		PrintedCase(#"class X is Range { method elems { 42 }; method iterator { (7,8).iterator } }; my $x = X.new(1,3); say $x.elems, ' ', +$x, ' ', $x.List.join(',')"#, "42 42 7,8\n"),
	]

	@Test("a subclass of Range", arguments: OtherBuiltinParentProgramTests.rangeCases)
	func ranges(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let rangeIndexCases: [PrintedCase] = [
		PrintedCase(#"class X is Range { }; say <a b c d>[X.new(1,2)].join"#, "bc\n")
	]

	@Test("a Range subclass as an index", arguments: OtherBuiltinParentProgramTests.rangeIndexCases)
	func rangeIndex(_ testCase: PrintedCase) {
		withKnownIssue("a class derived from Range is not taken as a list of indices") {
			try expectListProgram(testCase)
		}
	}

	static let pairCases: [PrintedCase] = [
		PrintedCase(#"class X is Pair { has $.a = 7 }; say X.new("k", 1).key, ' ', X.new("k", 1).a.raku, ' ', X.new(:key<k>, :value(1)).value, ' ', X.new("k", 1).^name"#, "k Any 1 X\n"),
		PrintedCase(#"class X is Pair { }; say X.new("k", 1).raku, ' ', X.new("k", 1) eqv (k => 1), ' ', X.new("k", 1) === X.new("k", 1), ' ', X.new("k", 1).gist"#, ":k(1) False True k => 1\n"),
		PrintedCase(#"class X is Pair { has $.a is rw = 5 }; say X.bless(:key<k>, :value(1), :a(2)).a"#, "2\n"),
	]

	@Test("a subclass of Pair", arguments: OtherBuiltinParentProgramTests.pairCases)
	func pairs(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let quantCases: [PrintedCase] = [
		PrintedCase(#"class X is Set { has $.a = 7 }; say X.new(1,2).^name, ' ', X.new([1,2],3).elems, ' ', X.new(1){1}, ' ', X.new(1).raku, ' ', X.new(1).gist"#, "X 2 True X.new(1) X(1)\n"),
		PrintedCase(#"class X is Set { }; say X.new(1) eqv set(1), ' ', X.new(1) === X.new(1), ' ', X.new(1) === set(1), ' ', X.new(1) (<=) set(1), ' ', 1 (elem) X.new(1), ' ', X.new(1) ~~ set(1)"#, "False True False True True True\n"),
		PrintedCase(#"class X is Set { }; say (X.new(1) (|) X.new(2)).^name, ' ', (X.new(1) (|) set(2)).^name, ' ', (set(2) (|) X.new(1)).^name, ' ', (X.new(1) (-) set(2)).^name, ' ', X.new(1).Set.^name, ' ', X.new(1).SetHash.^name"#, "X X Set X X SetHash\n"),
		PrintedCase(#"class X is SetHash { method foo($f) { self{$f} = True; self } }; say X.new.foo("a")<a>, ' ', X.new.foo("a").^name"#, "True X\n"),
		PrintedCase(#"class X is Set { }; my %s is X = <a b>; say %s.^name, ' ', %s<a>, ' ', %s.elems"#, "X True 2\n"),
		PrintedCase(#"class X is Bag { has $.a = 7 }; say X.new("a", "a", "b")<a>, ' ', X.new("a").raku, ' ', X.new("a").gist, ' ', X.new("a").total; say (X.new("a") (+) bag("b")).^name, ' ', (bag("b") (+) X.new("a")).^name"#, "2 (\"a\"=>1).X X(a) 1\nX Bag\n"),
		PrintedCase(#"class X is Mix { }; say X.new("a").^name, ' ', (X.new("a") (+) X.new("b")).^name"#, "X X\n"),
		PrintedCase(#"class X is Set { method AT-KEY($k) { "k$k" }; method elems { 9 } }; my $x = X.new(1); say $x{1}, $x{2}, ' ', $x.elems, ' ', +$x"#, "k1k2 9 1\n"),
		PrintedCase(#"class X is Map { has $.a = 7 }; say X.new((:k(1),))<k>, ' ', X.new("k", 1).raku, ' ', X.new((:k(1),)).a.raku, ' ', X.new((:k(1),)).gist; say X.new((:k(1),)) eqv Map.new((:k(1),))"#, "1 X.new((:k(1))) Any X.new((k => 1))\nFalse\n"),
	]

	@Test("subclasses of sets, bags and Map", arguments: OtherBuiltinParentProgramTests.quantCases)
	func quantities(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let quantAttributeCases: [PrintedCase] = [
		PrintedCase(#"class X is Set { has $.a = 7 }; say X.new(1,2).a.raku"#, "Any\n"),
		PrintedCase(#"class X is Bag { has $.a = 7 }; say X.new("a").a.raku"#, "Any\n"),
	]

	@Test("own attributes of a subclass of a set or a bag", arguments: OtherBuiltinParentProgramTests.quantAttributeCases)
	func quantAttributes(_ testCase: PrintedCase) {
		withKnownIssue("new of a set or bag subclass runs the defaults of own attributes") {
			try expectListProgram(testCase)
		}
	}

	static let rangeIteratorCases: [PrintedCase] = [
		PrintedCase(#"class X is Range { method iterator { (7,8).iterator } }; say X.new(1,3).map(*.self).join(',')"#, "7,8\n")
	]

	@Test("map over a range subclass with its own iterator", arguments: OtherBuiltinParentProgramTests.rangeIteratorCases)
	func rangeIterator(_ testCase: PrintedCase) {
		withKnownIssue("built-in operations on a range do not call an own iterator") {
			try expectListProgram(testCase)
		}
	}

	static let quantFailureCases: [RaisedCase] = [
		RaisedCase(#"class X is Set { method foo($f) { self{$f} = True } }; X.new.foo("a")"#, "X::Assignment::RO", "Cannot modify an immutable X (X())"),
		RaisedCase(#"class X is Map { }; my %m is X = :a(1); %m<a> = 5"#, "X::AdHoc", "Cannot change key 'a' in an immutable X"),
	]

	@Test("immutable subclasses stay immutable", arguments: OtherBuiltinParentProgramTests.quantFailureCases)
	func quantFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let unmakeableCases: [RaisedCase] = [
		RaisedCase(#"class X is Block { }; X.new"#, "X::Cannot::New", "Cannot make a X object using .new"),
		RaisedCase(#"class X is Code { }; X.new"#, "X::Cannot::New", "Cannot make a X object using .new"),
		RaisedCase(#"class X is Routine { }; X.new"#, "X::Cannot::New", "Cannot make a X object using .new"),
		RaisedCase(#"class X is Sub { has $.a }; X.new(:a(1))"#, "X::Cannot::New", "Cannot make a X object using .new"),
		RaisedCase(#"class X is Method { }; X.new"#, "X::Cannot::New", "Cannot make a X object using .new"),
		RaisedCase(#"class X is Instant { }; X.new"#, "X::Cannot::New", "Cannot make a X object using .new"),
		RaisedCase(#"say 'x'; class X is Bool { }"#, "X::Inheritance::Unsupported", "Bool does not support inheritance, so X cannot inherit from it"),
		RaisedCase(#"subset Pos of Int where * > 0; class X is Pos { }"#, "X::Inheritance::Unsupported", "Pos does not support inheritance, so X cannot inherit from it"),
		RaisedCase(#"class X is num { }"#, "X::Inheritance::Unsupported", "num does not support inheritance, so X cannot inherit from it"),
	]

	@Test("types that cannot be made or inherited from", arguments: OtherBuiltinParentProgramTests.unmakeableCases)
	func unmakeable(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let codeCases: [PrintedCase] = [
		PrintedCase(#"class X is Routine { has $.a = 7 }; say X.bless.a, ' ', X.^mro.map(*.^name).join(',')"#, "7 X,Routine,Block,Code,Any,Mu\n"),
		PrintedCase(#"class X is Sub { has $.a }; say X.bless(:a(1)).a, ' ', X.CREATE.^name, ' ', X ~~ Callable"#, "1 X True\n"),
		PrintedCase(#"class X is Method { }; say X.raku"#, "X\n"),
		PrintedCase(#"class X is Any { has $.x }; say X.new(:x(1)).raku"#, "X.new(x => 1)\n"),
		PrintedCase(#"try { X::Cannot::New.new(class => Int).throw }; say $!.class.raku"#, "Int\n"),
		PrintedCase(#"class X is Sub { }; try X.new; say $!.^name, ' ', $!.class.^name"#, "X::Cannot::New X\n"),
	]

	@Test("code subclasses built without new", arguments: OtherBuiltinParentProgramTests.codeCases)
	func codes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
