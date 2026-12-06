my $p = run '/bin/echo', 'hi', :out;
say $p.out.slurp(:close).raku;
say $p.exitcode, ' ', $p.signal, ' ', $p.so, ' ', +$p;
say $p ~~ Proc;
my $f = run '/usr/bin/false';
say $f.exitcode, ' ', $f.so, ' ', +$f, ' ', ?$f;
my $n = run '/bin/sh', '-c', 'echo one; echo two', :out;
say $n.out.lines.join('|');
