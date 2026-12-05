use Test;
plan 6;
nok 0, 'nok with desc';
nok 1, 'nok fail with desc';
nok 0;
nok 'a';
nok '', 'empty string';
nok Any, 'undefined';
