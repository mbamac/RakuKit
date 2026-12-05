use Test;
plan 6;
is-approx 1, 1.0000001, 'close ok';
is-approx 1, 1.1, 'far fail';
is-approx 0, 0.000001, 'near zero, relative only';
is-approx 0, 1, 'near zero fail';
is-approx 3.14159, 3.14159;
is-approx 1, 2;
