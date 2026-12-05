use Test;
plan 6;
is-deeply (1, 2, 3), (1, 2, 3), 'lists equal';
is-deeply [1, 2, 3], [1, 2, 3], 'arrays equal';
is-deeply (1, 2), (1, 2, 3), 'lists differ in length';
is-deeply [1, 2, 3], (1, 2, 3), 'array vs list';
is-deeply (1, 2), (1, 3);
is-deeply (), (), 'empty lists';
