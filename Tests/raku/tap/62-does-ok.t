use Test;
plan 5;
does-ok 1, Numeric, 'int does Numeric';
does-ok 'a', Numeric, 'str does not Numeric';
does-ok 1, Real;
does-ok 'a', Real;
does-ok 'a', Stringy, 'str does Stringy';
