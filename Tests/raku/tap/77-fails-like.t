use Test;
plan 3;
fails-like { "abc".Int }, X::Str::Numeric, 'int of text fails';
fails-like { "abc".Int }, X::Str::Numeric, source => 'abc', 'field ok';
fails-like '"abc".Int', X::Str::Numeric, 'string code';
