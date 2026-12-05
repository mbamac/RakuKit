use Test;
plan 6;
isnt 1, 2, 'differ with desc';
isnt 1, 1, 'same with desc';
isnt 'a', 'b';
isnt 'a', 'a';
isnt 1, '1', 'int vs str';
isnt Any, 'a', 'undefined vs str';
