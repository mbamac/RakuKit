use Test;
plan 5;
is-deeply [1, [2, 3], {a => [4]}], [1, [2, 3], {a => [4]}], 'nested equal';
is-deeply [1, [2, 3]], [1, [2, 4]], 'nested differ';
is-deeply {a => {b => {c => 1}}}, {a => {b => {c => 1}}}, 'deep hash equal';
is-deeply {a => {b => {c => 1}}}, {a => {b => {c => 2}}}, 'deep hash differ';
is-deeply [[1, 2], [3]], [[1, 2], [3]];
