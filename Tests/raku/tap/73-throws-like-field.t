use Test;
plan 3;
throws-like { die 'boom' }, X::AdHoc, payload => 'boom', 'payload ok';
throws-like { die 'boom' }, X::AdHoc, message => /oo/, 'message regex ok';
throws-like { die 'boom' }, X::AdHoc, payload => Str, 'payload type ok';
