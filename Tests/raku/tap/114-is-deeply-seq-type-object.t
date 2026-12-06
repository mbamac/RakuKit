use Test;
plan 6;
is-deeply Seq, Seq, 'two Seq type objects';
is-deeply Seq, 42, 'a Seq type object against a number';
is-deeply 42, Seq, 'a number against a Seq type object';
is-deeply (1,2).Seq, Seq, 'a Seq with elements against the type object';
is-deeply Seq, List, 'a Seq type object against List';
is-deeply (1,2).Seq, (1,2).Seq, 'two Seq with the same elements';
