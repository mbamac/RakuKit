my $q = shell 'echo out; echo err >&2', :out, :err;
say $q.out.slurp(:close).raku;
say $q.err.slurp(:close).raku;
say $q.exitcode;
my $m = shell 'echo a; echo b >&2; echo c', :out, :merge;
say $m.out.slurp(:close).lines.sort.join('|');
my $s = shell 'exit 3';
say $s.exitcode, ' ', $s.so, ' ', +$s;
