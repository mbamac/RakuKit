use Test;
plan 3;
todo 'r';
ok 0, 'todo fail';
diag 'right after todo';
ok 1, 'plain';
diag 'after the scope';
