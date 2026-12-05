use Test;
plan 4;
is-approx 5, 5.4, :abs-tol(0.5), 'abs ok';
is-approx 5, 6, :abs-tol(0.5), 'abs fail';
is-approx 0, 0.1, :abs-tol(0.2);
is-approx 0, 0.3, :abs-tol(0.2);
