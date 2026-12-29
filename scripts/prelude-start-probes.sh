#!/bin/sh
# prelude-start-probes.sh - prints what Rakudo writes to the standard output
# for the programs that compare a runtime started from a snapshot with one
# started from the source (Tests/RakuKitTests/PreludeSnapshotProgramTests.swift).
# The expected output in the test is this output; the program that reads
# the name of the program and the working directory is not here, because
# the two values belong to the host of the test.
#
# Usage: scripts/prelude-start-probes.sh
#
# Every program runs with a limit of 60 seconds, with the language version
# 6.d, and from a directory below t/ (a precompilation directory is made in
# the directory a program starts in).

ROOT=$(cd "$(dirname "$0")/.." && pwd)
RAKU=$ROOT/tools/rakudo/bin/raku
WORK=$ROOT/t/prelude-start-probes

mkdir -p "$WORK/home"
cd "$WORK" || exit 1

# probe NAME - runs the program in NAME.raku and prints its output under a
# heading.
probe()
{
	echo "== $1"
	HOME=$WORK/home RAKU_LANGUAGE_VERSION=v6.d perl -e 'alarm 60; exec @ARGV' "$RAKU" "$1.raku" 2>/dev/null
}

cat > classes.raku <<'EOF'
class Animal {
	has $.name;
	method speak { "..." }
	method describe { "{$.name} says {self.speak}" }
}
class Dog is Animal {
	method speak { "Woof" }
}
say Dog.new(name => 'Rex').describe;
say Animal.new(name => 'Generic').describe;
EOF

cat > roles.raku <<'EOF'
role Greets { method greet { "Hello from {self.^name}" } }
class Person does Greets { }
say Person.new.greet;
say Person.new ~~ Greets;
EOF

cat > exceptions.raku <<'EOF'
try { my $r = 1 div 0; CATCH { default { say .^name } } }
sub f(Int() $x) { $x }; try f("abc"); say $!.^name;
say (5 %% 0).exception.^name;
class X::Mine is Exception { method message { "mine" } }
try { X::Mine.new.throw; CATCH { when X::Mine { say "caught " ~ .message } } }
EOF

cat > metaoperators.raku <<'EOF'
say (1,2) X+ (10,20); say <a b> X~ <x y>; say (1,2) Z+ (10,20);
say [+] 1,2,3,4; say [*] 1..5;
my @a = 1, 2, 3; @a Z+= 10, 20, 30; say @a;
EOF

cat > sets.raku <<'EOF'
say (set(1,2,3) (|) set(3,4)).keys.sort;
say (set(1,2,3) (&) set(2,3,4)).keys.sort;
say (<a b c> (-) <b>).keys.sort;
EOF

cat > lists.raku <<'EOF'
my @a = 1..5;
say @a.map(* * 2);
say @a.grep(* %% 2);
say @a.reverse;
say @a.sum;
EOF

cat > test-plan.raku <<'EOF'
use Test;
plan 3;
ok 1, 'first';
is 2 + 2, 4, 'sum';
is-deeply (1, 2), (1, 2), 'deep';
EOF

cat > test-failed.raku <<'EOF'
use Test;
plan 2;
ok 1, 'fine';
is 1, 2, 'bad';
EOF

cat > meta.raku <<'EOF'
role R[::T] { method t { T.^name } }
class C does R[Int] { has $.x = 1; method m { "m" } }
role M { method tag { "tag" } }
say C.new.t, " ", C.^roles.map(*.^name).join(" "), " ", C.^attributes[0].name;
say C.^attributes[0].get_value(C.new), " ", C.^can("m").elems, " ", C.^lookup("m")(C);
say (5 but M).tag, " ", C.new.WALK("m").invoke.join;
my $t = Metamodel::ClassHOW.new_type(:name<Built>);
$t.^add_method("greet", method () { "hi" });
$t.^compose;
say $t.greet, " ", $t.^name;
EOF

cat > test-subtest.raku <<'EOF'
use Test;
subtest 'inner', {
	plan 2;
	ok 1, 'x';
	ok 1, 'y';
}
done-testing;
EOF

for NAME in classes roles meta exceptions metaoperators sets lists test-plan test-failed test-subtest
do
	probe "$NAME"
done
