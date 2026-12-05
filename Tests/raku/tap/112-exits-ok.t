use Test;
plan 6;
exits-ok { exit 0 }, 0, 'exits with zero';
exits-ok { exit 3 }, 3, 'exits with three';
exits-ok { exit }, 0, 'exit without argument';
exits-ok { 1 }, 0, 'does not exit';
exits-ok { exit 3 }, 0, 'wrong code';
exits-ok { exit 2 }, 2;
