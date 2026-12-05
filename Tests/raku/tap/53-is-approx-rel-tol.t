use Test;
plan 4;
is-approx 100, 101, :rel-tol(0.02), 'rel ok';
is-approx 100, 110, :rel-tol(0.02), 'rel fail';
is-approx 100, 101, 'rel-tol positional desc', :rel-tol(0.5);
is-approx 1e10, 1.00001e10, :rel-tol(1e-9), 'tight rel fail';
