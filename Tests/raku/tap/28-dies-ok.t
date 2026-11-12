use Test;
plan 4;
dies-ok { die 'x' }, 'dies';
dies-ok { 1 }, 'lives';
dies-ok { die 'x' };
dies-ok { 1 };
