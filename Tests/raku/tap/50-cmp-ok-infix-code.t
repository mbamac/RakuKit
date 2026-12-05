use Test;
plan 6;
cmp-ok 1, &infix:<==>, 1, 'code ok';
cmp-ok 1, &infix:<==>, 2, 'code fail';
cmp-ok 'a', &infix:<lt>, 'b';
cmp-ok 'b', &infix:<lt>, 'a';
cmp-ok 5, &infix:«>», 3, 'greater';
cmp-ok 3, &infix:«>», 5, 'greater fail';
