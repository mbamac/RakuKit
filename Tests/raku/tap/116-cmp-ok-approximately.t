use Test;
plan 6;
cmp-ok 1+2i, '≅', 1+2i, 'approximately';
cmp-ok 42, '≅', 42+0i, 'real and complex';
cmp-ok 1+2i, '≅', 1+3i, 'not';
cmp-ok 1, '≠', 2, 'not equal';
my $a = 5;
cmp-ok $a, '=:=', 5, 'identity';
cmp-ok Nil, '===', Nil, 'nil';
