my $p = 'a/b'.IO;
say $p ~~ IO::Path;
say $p.Str, ' ', $p.gist;
say $p.add('c').Str;
say $p.add('c/d').Str;
say $p.add('c', 'd').Str;
say $p.child('c').Str;
say 'a/b/c'.IO.parent.Str;
say 'a/b/c'.IO.parent(2).Str;
say 'a/b/c'.IO.parent(3).Str;
say 'a'.IO.parent.Str;
say '/a'.IO.parent.Str;
say 'a/b/c.txt'.IO.basename;
say 'a/b/c.txt'.IO.extension;
say 'a/b/c.txt'.IO.dirname;
say 'a/b/'.IO.basename;
say 'a'.IO.absolute eq $*CWD.Str ~ '/a';
say 'a'.IO.absolute('/base');
say '/x/y'.IO.absolute;
say 'a'.IO.is-absolute, ' ', '/a'.IO.is-absolute, ' ', 'a'.IO.is-relative;
say '/a/b/c'.IO.relative('/a');
say 'plain'.IO.WHAT.^name;
say ~'x/y'.IO;
say 'x/y'.IO.Str.IO.Str;
say 'x'.IO eq 'x'.IO;
try { ''.IO; say 'no error'; CATCH { default { say .^name, ' ', .message } } }
try { 'a'.IO.parent(-1); say 'no error'; CATCH { default { say .^name } } }
