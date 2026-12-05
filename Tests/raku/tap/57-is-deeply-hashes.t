use Test;
plan 5;
is-deeply {a => 1, b => 2}, {b => 2, a => 1}, 'hashes equal';
is-deeply {a => 1}, {a => 2}, 'hashes differ in value';
is-deeply {a => 1}, {b => 1}, 'hashes differ in key';
is-deeply {a => 1}, {a => 1, b => 2}, 'hashes differ in size';
is-deeply (a => 1), (a => 1), 'pairs equal';
