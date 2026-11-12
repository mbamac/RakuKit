use Test;
plan 4;
ok 1, 'has # hash';
ok 1, "line1\nline2";
ok 0, 'fail # hash';
ok 1, 'back\\slash';
