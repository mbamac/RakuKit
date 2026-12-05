use Test;
plan 6;
isa-ok 1, Int, 'int is Int';
isa-ok 1, Str, 'int is not Str';
isa-ok 'a', Str;
isa-ok 'a', Int;
isa-ok 1, Numeric, 'int is Numeric';
isa-ok [1], Array, 'array is Array';
