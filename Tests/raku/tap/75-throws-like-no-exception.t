use Test;
plan 2;
throws-like { 1 }, X::AdHoc, 'nothing thrown';
throws-like '1', X::AdHoc;
