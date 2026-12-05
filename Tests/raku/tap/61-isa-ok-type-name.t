use Test;
plan 3;
isa-ok 1, 'Int', 'name ok';
isa-ok 1, 'Str', 'name fail';
isa-ok 1, 'Int';
