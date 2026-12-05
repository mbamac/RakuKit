use Test;
plan 2;
diag 'a message';
ok 1;
diag "two\nlines";
ok 0, 'fails';
diag 'after failure';
