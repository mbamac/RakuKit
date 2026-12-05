use Test;
plan 4;
lives-ok { 1 }, 'lives';
lives-ok { die 'x' }, 'dies';
lives-ok { 1 };
lives-ok { die 'y' };
