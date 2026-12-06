spurt 'x.txt', 'x';
mkdir 'dir';
say unlink('x.txt', 'missing.txt').raku;
say 'x.txt'.IO.e;
say 'missing.txt'.IO.unlink;
say unlink('dir').raku;
say 'dir'.IO.d;
