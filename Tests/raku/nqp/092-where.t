# Source: vendor/nqp/t/nqp/092-where.t
# License: Artistic 2.0
# Expected values come from running the language.
# Omitted: nothing; all 4 assertions are kept.
# Changed: `:=` became `=`. `nqp::where` became `.WHERE` (a number): the
#   address of an object may change when memory is reclaimed, so 'the same
#   value for the same object' became 'a number', and only the difference
#   of two live objects is asserted. `nqp::objectid` became `.WHICH`
#   compared with `eq`: the identity of an object has a text form in Raku
#   and it stays the same for the life of the object.

use Test;

plan(4);
class Foo {
}
my $a = Foo.new;
my $b = Foo.new;
ok($a.WHERE ~~ Int, '.WHERE returns a number');
ok($a.WHERE != $b.WHERE, '.WHERE returns different values for different objects');

ok($a.WHICH eq $a.WHICH, '.WHICH returns the same value for the same object');
ok($a.WHICH ne $b.WHICH, '.WHICH returns different values for different objects');
