# Source: vendor/nqp/t/nqp/085-type-tester.t
# License: Artistic 2.0
# Expected values come from running the language.
# Omitted: nothing; all 23 assertions are kept.
# Changed: `:=` became `=`; `nqp::isstr`, `nqp::isint` and `nqp::isnum` became
#   smartmatches against `Str`, `Int` and `Num`. `NQPMu` became `Mu`, the
#   object that stands for "no value" at the top of the hierarchy. The last
#   two assertions use the result of a comparison, which is a `Bool` in Raku
#   and `Bool ~~ Int` is true, so 'isint' holds and 'isnum' does not.

use Test;

plan(23);

my str $typed_str = 'a string';
my     $just_str  = 'a string';
my int $typed_int = 42;
my     $just_int  = 23;
my num $typed_num = 1e0;
my     $just_num  = 23e5;

ok('abc' ~~ Str, 'isstr on literal, +');
ok(!(42 ~~ Str),   'isstr on literal, -');
ok(!(Mu ~~ Str),'isstr on Mu');
ok($typed_str ~~ Str, 'isstr on typed variable +');
ok(!($typed_int ~~ Str),  'isstr on typed variable -');
ok($just_str ~~ Str, 'isstr on untyped variable +');
ok(!($just_int ~~ Str), 'isstr on untyped variable -');

ok(1 ~~ Int, 'isint on literal, +');
ok(!('1' ~~ Int), 'isint on literal, -');
ok(!(Mu ~~ Int),'isint on Mu');
ok($typed_int ~~ Int, 'isint on typed variable +');
ok(!($typed_str ~~ Int), 'isint on typed variable -');
ok($just_int ~~ Int, 'isint on untyped variable +');
ok(!($just_str ~~ Int), 'isint on untyped variable -');

ok(4e2 ~~ Num, 'isnum on literal, +');
ok(!(422 ~~ Num), 'isnum on literal, -');
ok(!(Mu ~~ Num), 'isnum on Mu');
ok($typed_num ~~ Num, 'isnum on typed variable +');
ok(!($typed_str ~~ Num), 'isnum on typed variable -');
ok($just_num ~~ Num, 'isnum on untyped variable +');
ok(!($just_str ~~ Num), 'isnum on untyped variable -');

ok((1 <= 10) ~~ Int, 'isint on result of a comparison (a Bool is an Int)');
ok(!((1 <= 10) ~~ Num), 'isnum on result of a comparison');
