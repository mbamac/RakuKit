say qqx{/bin/echo hi}.raku;
my $v = 'there';
say qqx{/bin/echo hi $v}.raku;
say qx{/bin/echo '$v'}.raku;
