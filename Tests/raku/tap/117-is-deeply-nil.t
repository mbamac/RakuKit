use Test;
plan 4;
is-deeply Nil, Nil, 'both Nil';
is-deeply Nil, Any, 'Nil is not Any';
is-deeply Any, Nil, 'Any is not Nil';
is-deeply (Nil,), (Nil,), 'in lists';
