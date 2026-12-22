// The rules of the runtime and of code generation for hashes, as whole programs
// through the public API: the key type of every kind of declaration, types
// with a coercion as values, the order of an assignment to an element, keys
// that are pairs, `Mu` or junctions, the binding of a whole hash, type objects
// and `Any`, the last element of an odd number, `(elem)`, the name of a hash
// with a key type and `Hashray`.
//
// Expected values come from running the language; each program is a line of a
// snippet list run one process per line with a time limit, in both
// front-ends. Where this implementation follows a rule instead of what a run
// shows, the comment on the cases states the rule.

import RakuKit
import Testing

@Suite("Programs: hashes, the key type of every declaration")
struct HashKeyTypeDeclarationProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("sub f { state %h{Any}; %h{%h.elems} = 1; %h{~%h.elems} = 2; %h.elems ~ ' ' ~ %h.keyof.raku }; say f(); say f()", "2 Any\n4 Any\n"),
		PrintedCase("sub f($k) { my $h := state %{Any}; $h{$k} = 1; say $h.keyof.raku, ' ', $h.elems }; f(1); f('1')", "Any 1\nAny 2\n"),
		PrintedCase("for 1, 2 { state %h{Int}; %h{$_} = 1; say %h.elems, ' ', %h.keys.map(*.^name).unique }", "1 (Int)\n2 (Int)\n"),
		PrintedCase("sub f { state %h{Int}; try { %h{'a'} = 1 }; say $! ~~ X::TypeCheck::Binding, ' ', %h.^name }; f(); f()", "True Hash[Any,Int]\nTrue Hash[Any,Int]\n"),
		PrintedCase("our %g{Any}; %g{1} = 'a'; %g{'1'} = 'b'; say %g.elems; say %g.keyof.raku; say %g.^name", "2\nAny\nHash[Any,Any]\n"),
		PrintedCase("module M { our %g{Int}; %g{5} = 'x' }; say %M::g.keys.map(*.^name); try { %M::g{'a'} = 1 }; say $! ~~ X::TypeCheck::Binding", "(Int)\nTrue\n"),
		PrintedCase(
			"my Int:D %h{Any}; %h{1} = 2; say %h.^name; say %h.of.raku; say %h.keyof.raku; try { %h{2} = Int }; say $!.^name; say %h.elems",
			"Hash[Int:D,Any]\nInt:D\nAny\nX::TypeCheck::Assignment\n1\n"),
		PrintedCase(
			"my %h := my %{Int}; %h{3} = 1; say %h.keyof.raku; say %h.keys.map(*.^name); try { %h{'a'} = 1 }; say $! ~~ X::TypeCheck::Binding", "Int\n(Int)\nTrue\n"),
		PrintedCase("say (my %{Any}).keyof.raku; say (my %{Any}).^name; say (my Int %{Str} = a => 1).raku", "Any\nHash[Any,Any]\n(my Int %{Str} = :a(1))\n"),
		// Each turn of the loop has a hash of its own
		PrintedCase("for 1, 2 { my %h{Any}; %h{$_} = 1; say %h.elems, ' ', %h.keyof.raku }", "1 Any\n1 Any\n"),
		PrintedCase("my Int(Str) %c{Any}; %c<a> = '5'; say %c<a>.^name; say %c.of.raku; say %c.keyof.raku", "Int\nInt(Str)\nAny\n"),
		PrintedCase("my Array[Int] %p{Str}; say %p.of.raku; say %p.keyof.raku; say %p.^name", "Array[Int]\nStr\nHash[Array[Int],Str]\n"),
	]

	@Test("state, our, a definite value type and a hash without a name keep the key type", arguments: HashKeyTypeDeclarationProgramTests.cases)
	func theKeyTypeStays(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: hashes, types with a coercion as values")
struct HashCoercionTypeValueProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say Str(Any).^name; say Str(Any).raku; say Str(Any).gist", "Str(Any)\nStr(Any)\n(Str(Any))\n"),
		PrintedCase(
			"say Str(Any) === Str(Any); say Str() === Str(Any); say {}.keyof === Str(Any); my %h; say %h.keyof === Str(Any)",
			"True\nTrue\nTrue\nTrue\n"),
		PrintedCase("say Int().^name; say Int().raku; say Int(Str).^name; say Int(Str).raku", "Int(Any)\nInt(Any)\nInt(Str)\nInt(Str)\n"),
		PrintedCase("say Int(Str) === Int(Str); say Int() === Int(Any); say Int(Str) === Int()", "True\nTrue\nFalse\n"),
		PrintedCase("say Map.new.keyof === Str(Any); say Hash.keyof === Str(Any)", "True\nTrue\n"),
	]

	@Test("the type has a name and one identity", arguments: HashCoercionTypeValueProgramTests.cases)
	func aCoercionTypeIsAValue(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let keyCases: [PrintedCase] = [
		PrintedCase("my %h{Int(Str)}; %h{'3'} = 1; %h{3} = 2; say %h.elems; %h<42> = 1; %h{42} = 2; say %h.elems", "1\n3\n"),
		PrintedCase("my %h{Int(Str)}; try { %h<a> = 42 }; say $!.^name; try { %h<a>:exists }; say $!.^name; say %h.elems", "X::Str::Numeric\nX::Str::Numeric\n0\n"),
		// A read fails as `:exists` does: a key that cannot be converted is
		// an error, not a missing key
		PrintedCase("my %h{Int(Str)}; try { my $v = %h<a>; say $v.raku }; say $!.^name", "X::Str::Numeric\n"),
	]

	@Test("a key is converted at every access", arguments: HashCoercionTypeValueProgramTests.keyCases)
	func aKeyIsConvertedAtEveryAccess(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the order of an assignment to an element")
struct ElementAssignmentOrderProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my @a = 1, 2; @a[0] = @a[0]:delete; say @a.raku", "[1, 2]\n"),
		PrintedCase("my %h = a => 1; %h<a> = %h<a>:delete; say %h.raku", "{:a(1)}\n"),
		PrintedCase("my %h; %h<a> = %h<a>:delete; say %h.raku", "{:a(Any)}\n"),
		PrintedCase("my %h = a => 1; %h<a> = do { %h<a>:delete; 5 }; say %h.raku", "{:a(5)}\n"),
		PrintedCase("my @e = 1, 2; @e[1] = @e.pop; say @e.raku", "[1, 2]\n"),
		PrintedCase("my %r; my $k = 'a'; %r{$k} = ($k = 'z'); say %r.raku", "{:z(\"z\")}\n"),
		// The right side gives the whole target new contents
		PrintedCase("my @a = 1, 2, 3; @a[0] = (@a = 7, 8).elems; say @a.raku", "[2, 8]\n"),
		PrintedCase("my %h = a => 1; %h<a> = (%h = b => 2).elems; say %h.sort", "(a => 1 b => 2)\n"),
		PrintedCase("my @a = 1, 2; @a[0, 1] = @a[1, 0]:delete; say @a.raku", "[2, 1]\n"),
		PrintedCase("my %h = a => 1, b => 2; %h<a b> = %h<b a>:delete; say %h.sort", "(a => 2 b => 1)\n"),
		PrintedCase("my @d; my @log; sub idx() { @log.push('idx'); 0 }; sub val() { @log.push('val'); 5 }; @d[idx()] = val(); say @log; say @d", "[idx val]\n[5]\n"),
		PrintedCase("my %n; %n<a><b> = %n.elems; say %n.raku", "{:a(${:b(0)})}\n"),
		// The element of the target is asked for after the right side
		PrintedCase("class C { method AT-POS($i) is rw { say 'at'; my $x } }; C.new[0] = do { say 'rhs'; 1 }", "rhs\nat\n"),
		PrintedCase("class C { method AT-KEY($i) is rw { say 'at'; my $x } }; C.new<a> = do { say 'rhs'; 1 }", "rhs\nat\n"),
	]

	@Test("the element is taken after the right side", arguments: ElementAssignmentOrderProgramTests.cases)
	func theElementIsTakenAfterTheRightSide(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: hashes, keys that are pairs, Mu or junctions")
struct HashSpecialKeyProgramTests {
	static let pairCases: [PrintedCase] = [
		PrintedCase("my %h{Any}; %h{(a => 1)} = 'x'; %h{(a => 1)} = 'y'; say %h.elems; say %h{(a => 1)}; say %h{(a => 1)}:exists", "1\ny\nTrue\n"),
		// A value in a container makes the pair a key by its identity
		PrintedCase("my $v = 1; my %h{Any}; %h{(a => $v)} = 'x'; say %h{(a => $v)}:exists", "False\n"),
		PrintedCase("my $v = 1; my %h{Any}; my $p = (a => $v); %h{$p} = 'x'; say %h{$p}:exists; say %h{$p}", "True\nx\n"),
		PrintedCase("my $v = 1; say (a => 1) === (a => 1); say (a => $v) === (a => $v); say (a => 1).WHICH eq (a => 1).WHICH", "True\nFalse\nTrue\n"),
		PrintedCase("my %h{Pair}; %h{(a => 1)} = 1; { temp %h{(a => 1)}; %h{(a => 1)} = 2; say %h{(a => 1)} }; say %h{(a => 1)}; say %h.elems", "2\n1\n1\n"),
	]

	@Test("a pair is a key by its value, or by identity with a container", arguments: HashSpecialKeyProgramTests.pairCases)
	func aPairAsAKey(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let muAndJunctionCases: [PrintedCase] = [
		PrintedCase("my %h{Mu}; %h{Mu} = 1; %h{Any} = 2; %h{1|2} = 3; say %h.elems; say %h{Mu}; say %h{Any}", "3\n1\n2\n"),
		PrintedCase(
			"my %h{Any}; try { %h{Mu} = 1 }; say $! ~~ X::TypeCheck::Binding; try { %h{Mu.new} = 1 }; say $! ~~ X::TypeCheck::Binding; say %h.elems", "True\nTrue\n0\n"),
		PrintedCase("my %h{Any}; %h{1|2} = 5; say %h.elems; say %h.keys.sort; say so %h{1|2} == 5", "2\n(1 2)\nTrue\n"),
		PrintedCase("my %h{Int}; %h{1|2} = 5; say %h.elems; say %h.keys.sort", "2\n(1 2)\n"),
	]

	@Test("a Mu key type takes anything, another one spreads a junction", arguments: HashSpecialKeyProgramTests.muAndJunctionCases)
	func muAndJunctionKeys(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: hashes, binding a whole hash")
struct HashBindingTypeProgramTests {
	static let refusedCases: [PrintedCase] = [
		PrintedCase("my %h{Int}; my %g; try { %h := %g }; say $! ~~ X::TypeCheck::Binding", "True\n"),
		PrintedCase("my %h{Int}; my %g{Str}; try { %h := %g }; say $! ~~ X::TypeCheck::Binding", "True\n"),
		PrintedCase("my Int %h; my Str %g; try { %h := %g }; say $! ~~ X::TypeCheck::Binding", "True\n"),
		PrintedCase("my Int %h; my %g; try { %h := %g }; say $! ~~ X::TypeCheck::Binding", "True\n"),
		PrintedCase("my Int %h{Str}; my Str %g{Str}; try { %h := %g }; say $! ~~ X::TypeCheck::Binding", "True\n"),
	]

	static let acceptedCases: [PrintedCase] = [
		PrintedCase("my Int %h; my Int %g{Str}; %h := %g; %g<a> = 1; say %h<a>", "1\n"),
		PrintedCase("my %h; my Int %g; %h := %g; %g<a> = 1; say %h<a>", "1\n"),
		// A hash of the same value type and key type is bound
		PrintedCase("my %h{Any}; my %g{Any}; %h := %g; %g{1} = 2; say %h{1}", "2\n"),
		PrintedCase("my Int %h{Str}; %h := Hash[Int,Str].new; %h<a> = 1; say %h<a>", "1\n"),
		PrintedCase("my %h{Int}; my %g{Int}; %h := %g; %g{1} = 2; say %h{1}", "2\n"),
		PrintedCase("my %h{Mu} := :{}; say %h.elems", "0\n"),
	]

	@Test("value type and key type decide", arguments: HashBindingTypeProgramTests.refusedCases + HashBindingTypeProgramTests.acceptedCases)
	func bindingAHashChecksItsTypes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let elementCases: [PrintedCase] = [
		// The key is checked, not only the value
		PrintedCase("my Int %h{Rat}; try { %h{3} := 3 }; say $! ~~ X::TypeCheck::Binding; %h{0.2} := 3; say %h{0.2}; say %h.elems", "True\n3\n1\n")
	]

	@Test("binding an element checks the key", arguments: HashBindingTypeProgramTests.elementCases)
	func bindingAnElementChecksTheKey(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: hashes, type objects and Any")
struct HashTypeObjectProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say Hash.Bool; say Hash.end; say Hash[Int,Str].elems", "False\n0\n1\n"),
		PrintedCase("say Hash<a>.raku; say Hash<a b>.raku; say Hash<a>:exists", "Any\n(Any, Any)\nFalse\n"),
		PrintedCase("say %(Any).raku; say Any.Hash.raku; say Any.hash.raku; my $u; say %($u).raku", "{}\n{}\n{}\n{}\n"),
		PrintedCase("say Int.Hash.raku; say Nil.Hash.raku", "{}\n{}\n"),
		// A Map of them is not an empty one
		PrintedCase(
			"try { Any.Map }; say $!.^name; try { Int.Map }; say $!.^name; try { hash(Any) }; say $!.^name; try { Map.new(Any) }; say $!.^name",
			"X::Hash::Store::OddNumber\nX::Hash::Store::OddNumber\nX::Hash::Store::OddNumber\nX::Hash::Store::OddNumber\n"),
	]

	@Test("a type object is one element and Any gives an empty hash", arguments: HashTypeObjectProgramTests.cases)
	func typeObjectsAndAny(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let numericCases: [PrintedCase] = [
		PrintedCase("say +Hash", "0\n"),
		PrintedCase("say Hash.Int", "0\n"),
		PrintedCase("say Map.Int", "0\n"),
	]

	@Test("as a number a type object is zero, with a warning", arguments: HashTypeObjectProgramTests.numericCases)
	func aTypeObjectAsANumberWarns(_ testCase: PrintedCase) throws {
		let host = try CollectedInterpreter()
		let result = host.run(testCase.source)
		#expect(result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)")
		#expect(
			host.errors.text.contains("Use of uninitialized value of type "),
			"\(testCase.source.debugDescription): \(host.errors.text.debugDescription)")
	}
}

@Suite("Programs: hashes, the last element of an odd number")
struct HashOddNumberLastProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("try { my %h = Any }; say $!.found; say $!.last.raku; say $!.last.defined", "1\nAny\nFalse\n"),
		PrintedCase("try { my %h = Int }; say $!.^name; say $!.last.^name; say $!.last === Int", "X::Hash::Store::OddNumber\nInt\nTrue\n"),
		// The value itself, not its text
		PrintedCase("try { my %h = a => 1, 'b', 2, 7 }; say $!.found; say $!.last.^name; say $!.last + 1", "5\nInt\n8\n"),
		PrintedCase("try { my %h = 1.5 }; say $!.last.^name", "Rat\n"),
		PrintedCase("try { my %h = (1, 2), }; say $!.found; say $!.last.^name", "1\nList\n"),
		PrintedCase("try { my %h = a => 1, $(3, 4) }; say $!.found; say $!.last.raku", "3\n(3, 4)\n"),
		// A key stored twice counts once
		PrintedCase("try { my %h = a => 1, a => 2, 'c' }; say $!.found; say $!.last", "3\nc\n"),
		PrintedCase("try { my %h = Any }; say $!.message.lines.tail", "Only saw: type object 'Any'\n"),
		// The hash keeps what it had
		PrintedCase("my %h = z => 1; try { %h = 'a', 'b', 'c' }; say $!.^name; say %h.raku", "X::Hash::Store::OddNumber\n{:z(1)}\n"),
		PrintedCase("my %h{Int} = 1 => 2; try { %h = 3, 4, 5 }; say $!.^name; say %h.raku", "X::Hash::Store::OddNumber\n(my Any %{Int} = 1 => 2)\n"),
	]

	@Test("last is the value that was left over", arguments: HashOddNumberLastProgramTests.cases)
	func theLastElementIsAValue(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: hashes, a key whose text changes what is pushed")
struct HashPushKeyProgramTests {
	// The method `Str` of the key takes the pair out of its variable and
	// makes garbage, so nothing but the call itself holds the pair.
	static let declarations = """
		my ($p, $q);
		class K { has $.n; method Str() { $p = Any; my @junk = (1..50).map(* ~ "x"); $!n } }
		$p = Pair.new(K.new(n => 'x'), [1, 2]);
		$q = 'y' => 3;
		my %h;

		"""
	static let cases: [PrintedCase] = [
		PrintedCase("%h.push($p, $q); say %h<x>.raku; say %h<y>; say $p.raku", "$[1, 2]\n3\nAny\n"),
		PrintedCase("%h.push($p); say %h<x>.raku; say $p.raku", "$[1, 2]\nAny\n"),
	]

	@Test("the pair is still there when it is stored", arguments: HashPushKeyProgramTests.cases)
	func aKeyMayChangeTheSource(_ testCase: PrintedCase) throws {
		try expectListProgram(PrintedCase(Self.declarations + testCase.source, testCase.printed))
	}
}

@Suite("Programs: hashes, a type of values on a Map")
struct HashTypedMapProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("try EVAL 'my Int %h is Map = a => 1'; say $!.^name; say $!.message.lines[0]", "X::NotParametric+{X::Comp}\nMap cannot be parameterized\n"),
		PrintedCase("my %h is Map = a => 1; say %h.raku", "Map.new((:a(1)))\n"),
	]

	@Test("the type is refused, not left out", arguments: HashTypedMapProgramTests.cases)
	func aTypeOnAMapIsRefused(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: hashes, forms that are not right yet")
struct HashKnownGapProgramTests {
	static let cases: [PrintedCase] = [
		// A type with a coercion is no subtype of the type it gives
		PrintedCase("my %h; say %h.keyof ~~ Str", "True\n"),
		// `Nil` given to an attribute becomes what the attribute starts with
		PrintedCase("try { my %h = 'a', 1, Nil }; say $!.found; say $!.last.raku", "3\nNil\n"),
		PrintedCase("try { my %h = 'a', 1, Nil }; say $!.message.lines.tail", "Last element seen: Nil\n"),
	]

	@Test("known gaps", arguments: HashKnownGapProgramTests.cases)
	func knownGap(_ testCase: PrintedCase) {
		withKnownIssue {
			try expectListProgram(testCase)
		}
	}
}

@Suite("Programs: hashes, membership with elem")
struct HashElemProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my %h = a => 1; say 'a' (elem) %h; say 'b' (elem) %h; say %h (cont) 'a'", "True\nFalse\nTrue\n"),
		PrintedCase("my %h = a => 0, b => 1; say 'a' (elem) %h; say 'b' (elem) %h", "False\nTrue\n"),
		PrintedCase("my %h{Any}; %h{1} = True; say 1 (elem) %h; say '1' (elem) %h; say 'a' (elem) %h", "True\nFalse\nFalse\n"),
		PrintedCase("my %h{Any}; %h<a> = True; say 'a' (elem) %h", "True\n"),
		PrintedCase("my $h = :{ a => 1 }; say 'a' (elem) $h; say 'a' ∈ $h; say 'b' ∈ $h", "True\nTrue\nFalse\n"),
		PrintedCase("say 'a' (elem) Map.new((a => 1)); my Int %h = a => 1; say 'a' (elem) %h", "True\nTrue\n"),
	]

	@Test("a plain hash and an object hash are sets of the keys with true values", arguments: HashElemProgramTests.cases)
	func elemOfAHash(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: hashes, the name of a hash with a key type")
struct HashKeyTypedNameProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my %c{Any}; say %c.name; say %c.VAR.name", "%c\n%c\n"),
		PrintedCase("my %h{Int}; say %h.name; my Int %d{Str}; say %d.name; say %d.clone.name", "%h\n%d\n%d\n"),
		PrintedCase("sub f { state %s{Int}; %s.name }; say f(); our %o{Any}; say %o.name", "%s\n%o\n"),
		PrintedCase("my %h; say %h.name; my Int %i; say %i.name", "%h\n%i\n"),
	]

	@Test("it is the name of the variable", arguments: HashKeyTypedNameProgramTests.cases)
	func aKeyTypedHashHasTheNameOfItsVariable(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: Hashray")
struct HashrayProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my $h = Hashray.new(Hash => %(a => 1), Array => [5, 6]); say $h<a>; say $h[1]; say $h.keys; say $h.values", "1\n6\n(a)\n(5 6)\n"),
		PrintedCase(
			"my $h = Hashray.new(Hash => %(a => 1), Array => [5, 6]); say $h<a>:exists; say $h<b>:exists; say $h[1]:exists; say $h[5]:exists",
			"True\nFalse\nTrue\nFalse\n"),
		PrintedCase(
			"my $h = Hashray.new(Hash => %(a => 1), Array => [5, 6]); $h<b> = 2; $h[0] = 9; say $h.kv.sort; say $h.pairs.sort(*.key); say $h.List",
			"(1 2 a b)\n(a => 1 b => 2)\n(9 6)\n"),
		PrintedCase("my $h = Hashray.new(Hash => %(a => 1), Array => [5, 6]); $h.push(7); $h.unshift(4); say $h.pop; say $h.shift; say $h.values", "7\n4\n(5 6)\n"),
		PrintedCase("my $h = Hashray.new(Hash => %(a => 1), Array => [5, 6]); say $h<a>:delete; say $h<a>:exists; say $h[1]", "1\nFalse\n6\n"),
		PrintedCase(
			"my $h = Hashray.new(Hash => %(a => 1), Array => [5, 6]); say $h.Map.raku; say $h ~~ Associative; say $h ~~ Positional; say $h ~~ Iterable",
			"Map.new((:a(1)))\nFalse\nFalse\nTrue\n"),
		PrintedCase("say Hashray.raku; say Hashray.gist; say Hashray.^name", "Hashray\n(Hashray)\nHashray\n"),
		PrintedCase("my $h = Hashray.new; $h<k> = 1; $h.push(2); say $h<k>; say $h[0]", "1\n2\n"),
	]

	@Test("keys go to its hash, positions to its array", arguments: HashrayProgramTests.cases)
	func hashrayDelegatesToAHashAndAnArray(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: hashes, clone and new")
struct HashCloneProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"my Int %h is default(7) = a => 1; my $c = %h.clone; say $c.^name; say $c<zz>; say $c<a>; $c<a> = 2; $c<b> = 3; say %h<a>; say %h.elems",
			"Hash[Int]\n7\n1\n1\n1\n"),
		PrintedCase("my %h is default(5) = a => 1; my $c = %h.clone; %h<a> = 9; say $c<a>; say $c<zz>", "1\n5\n"),
		PrintedCase(
			"my %h{Int} = 1 => 'x'; my $c = %h.clone; say $c.^name; $c{1} = 'y'; $c{2} = 'z'; say %h{1}; say %h.elems; try { $c{'a'} = 1 }; say $! ~~ X::TypeCheck::Binding",
			"Hash[Any,Int]\nx\n1\nTrue\n"),
		PrintedCase("my %h{Any} is default(3) = 1 => 2; my $c = %h.clone; say $c.^name; say $c{'none'}; say $c{1}", "Hash[Any,Any]\n3\n2\n"),
		PrintedCase("my Int %h = a => 1; my $n = %h.new; say $n.^name; say $n.elems; say %h.elems; try { $n<a> = 'x' }; say $!.^name", "Hash[Int]\n0\n1\nX::TypeCheck::Assignment\n"),
		PrintedCase("my %h{Int} = 1 => 2; my $n = %h.new; say $n.^name; say $n.elems; try { $n{'a'} = 1 }; say $! ~~ X::TypeCheck::Binding", "Hash[Any,Int]\n0\nTrue\n"),
		PrintedCase("my Str %h{Int}; my $n = %h.new; say $n.^name; say $n.keyof.raku", "Hash[Str,Int]\nInt\n"),
	]

	@Test("the copy and the new hash are of the same type, and apart from the source", arguments: HashCloneProgramTests.cases)
	func cloneAndNewKeepTheType(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the raku form of what an assignment gives")
struct AssignmentRakuFormProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my $x; say ($x = [1]).raku", "$[1]\n"),
		PrintedCase("say (my $y = [1]).raku", "$[1]\n"),
		PrintedCase("my %h; say (%h<a> = [1]).raku", "$[1]\n"),
		PrintedCase("my @b; say (@b[0] = [1]).raku; my %h; say (%h{'x'}{'y'} = [1]).raku", "$[1]\n$[1]\n"),
		PrintedCase("my %h; say (%h<c> = 1, 2).raku; say (%h<d> = 5).raku", "$(1, 2)\n5\n"),
		// A slice gives a list, an array or a hash gives itself
		PrintedCase("my %h; my @b; say (%h<a b> = 1, 2).raku; say (@b[0, 1] = 3, 4).raku", "(1, 2)\n(3, 4)\n"),
		PrintedCase("my %h; my @b; say (@b = 1, 2).raku; say (%h = a => 1).raku", "[1, 2]\n{:a(1)}\n"),
		PrintedCase("say (my @a = 1, 2).raku", "[1, 2]\n"),
		PrintedCase("say (my $w := [1]).raku", "[1]\n"),
	]

	@Test("a scalar that was assigned shows as an item", arguments: AssignmentRakuFormProgramTests.cases)
	func theResultOfAnAssignmentShowsItsContainer(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

// Here the value is stated by a rule: a named argument of `new` of a
// parameterized hash is a pair to store, as it is for `Hash.new`; the language
// as run drops it.
@Suite("Programs: hashes, new of a parameterized hash with named arguments")
struct ParameterizedHashNewProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my %h := Hash[Int].new(a => 1); say %h<a>; say %h.elems; say %h.^name", "1\n1\nHash[Int]\n"),
		PrintedCase("say Hash[Int].new(a => 1).raku", "(my Int % = :a(1))\n"),
		PrintedCase("my %h := Hash[Any,Any].new(k => 'v'); say %h<k>; say %h.raku", "v\n(my Any %{Any} = :k(\"v\"))\n"),
		PrintedCase("try { Hash[Int].new(a => 'x') }; say $!.^name", "X::TypeCheck::Assignment\n"),
	]

	@Test("they are stored and checked", arguments: ParameterizedHashNewProgramTests.cases)
	func namedArgumentsAreStored(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: hashes, the text of object hashes and of pair keys")
struct ObjectHashTextProgramTests {
	static let cases: [PrintedCase] = [
		// `.raku` and `.Str` order the keys as values, `.gist` as text
		PrintedCase(
			"my %h{Any}; %h{10} = 1; %h{9} = 2; %h{100} = 3; say %h.raku; say %h.gist; say %h.Str",
			"(my Any %{Any} = 9 => 2, 10 => 1, 100 => 3)\n{10 => 1, 100 => 3, 9 => 2}\n9\t2\n10\t1\n100\t3\n"),
		PrintedCase(
			"my %h{Any}; %h{1.5} = 'r'; %h{<2>} = 'a'; %h{1} = 'i'; say %h.raku; say %h.gist; say %h.Str",
			"(my Any %{Any} = 1 => \"i\", 1.5 => \"r\", IntStr.new(2, \"2\") => \"a\")\n{1 => i, 1.5 => r, 2 => a}\n1\ti\n1.5\tr\n2\ta\n"),
		PrintedCase(
			"my %h{Any}; %h<10> = 1; %h{9} = 2; say %h.raku; say %h.gist",
			"(my Any %{Any} = 9 => 2, IntStr.new(10, \"10\") => 1)\n{10 => 1, 9 => 2}\n"),
		PrintedCase(
			"say ('a b' => 1).raku; say ('1' => 2).raku; say (1 => 2).raku; say ((1, 2) => 3).raku; say (Int => 1).raku; say ((a => 1) => 2).raku",
			"\"a b\" => 1\n\"1\" => 2\n1 => 2\n(1, 2) => 3\n:Int(1)\n(:a(1)) => 2\n"),
		PrintedCase("say ('a b' => 1).gist; say ((1, 2) => 3).gist; say ((a => 1) => 2).gist", "a b => 1\n(1 2) => 3\n(a => 1) => 2\n"),
		PrintedCase("my %h = 'a b' => 1; say %h.raku", "{\"a b\" => 1}\n"),
		// The number in the name differs from run to run
		PrintedCase(
			"my %h{Any}; %h<a> = %h; say %h.raku.subst(/Hash_\\d+/, 'Hash_N', :g); say %h.gist.subst(/_\\d+/, '_N', :g); say %h.Str.subst(/_\\d+/, '_N', :g)",
			"((my %Hash_N) = (my Any %{Any} = :a(%Hash_N)))\n(\\Hash[Any,Any]_N = {a => Hash[Any,Any]_N})\n(\\Hash[Any,Any]_N = a\tHash[Any,Any]_N)\n"),
	]

	@Test("keys are ordered and written by their kind", arguments: ObjectHashTextProgramTests.cases)
	func theTextOfAnObjectHash(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: hashes, the edges of push and append")
struct HashPushEdgeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"my %h; %h.push('a' => 1); my $r = %h.push((1..*).map({ $_ })); say $r.^name; say $r.exception.^name; say $r.exception.message; say %h.elems",
			"Failure\nX::Cannot::Lazy\nCannot .push a lazy list onto a Hash\n1\n"),
		PrintedCase(
			"my %h; my $r = %h.append((1..*)); say $r.^name; say $r.exception.^name; say $r.exception.action; say $r.exception.message",
			"Failure\nX::Cannot::Lazy\n.append\nCannot .append a lazy list onto a Hash\n"),
		// The value goes to the default array, and the hash stays empty
		PrintedCase("my %h is default([]); %h.push('a' => 1); say %h.elems; say %h<zz>.raku", "0\n$[1]\n"),
		PrintedCase("my %h is default([]); %h.append('a' => (1, 2)); say %h.elems; say %h<zz>.raku", "0\n$[1, 2]\n"),
		PrintedCase("my Array %h; %h.push('a' => 1); say %h<a>.raku; %h.push('a' => 2); say %h<a>.raku", "$[1]\n$[1, 2]\n"),
		PrintedCase("my Array %h; %h.append('a' => 1); say %h<a>.raku; say %h.^name", "$[1]\nHash[Array]\n"),
		PrintedCase("my %h; %h.push('a' => Empty); say %h.elems; say %h.raku", "1\n{:a(Empty)}\n"),
		PrintedCase("my %h = a => 1; %h.push('a' => Empty); say %h<a>.raku", "$[1]\n"),
		PrintedCase("my %h = a => 1; %h.append('a' => Empty); say %h<a>.raku", "$[1]\n"),
		PrintedCase("my %h; %h.push(Empty); say %h.elems", "0\n"),
		// `Empty` as an argument gives no element, so `'b'` is the value of `'a'`
		PrintedCase("my %h; %h.push('a', Empty, 'b', 2); say %h.sort", "(a => b)\n"),
	]

	@Test("lazy sources, default arrays and Empty", arguments: HashPushEdgeProgramTests.cases)
	func theEdgesOfPushAndAppend(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
