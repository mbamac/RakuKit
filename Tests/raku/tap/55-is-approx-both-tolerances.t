use Test;
plan 5;
is-approx 100, 100.5, :abs-tol(1), :rel-tol(0.01), 'both ok';
is-approx 100, 100.5, :abs-tol(0.1), :rel-tol(0.01), 'absolute not met fail';
is-approx 100, 100.5, :abs-tol(0.1), :rel-tol(0.001), 'both fail';
is-approx 100, 105, :abs-tol(10), :rel-tol(0.001), 'abs satisfied only fail';
is-approx 5, 5, :abs-tol(0), :rel-tol(0), 'zero tolerances equal';
