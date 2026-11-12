use Test;
plan 5;
is Any, '', 'any vs empty';
my %h; is %h<missing>, '', 'missing key';
is Any, Any, 'any vs any';
is '', Any, 'empty vs any';
is 'a', Any;
