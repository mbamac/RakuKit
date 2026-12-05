use Test;
plan 6;
can-ok 'a', 'uc', 'str can uc';
can-ok 1, 'nosuchmethod', 'int cannot nosuchmethod';
can-ok Int, 'abs';
can-ok Int, 'nosuchmethod';
can-ok 'a', 'chars';
can-ok [1], 'push', 'array can push';
