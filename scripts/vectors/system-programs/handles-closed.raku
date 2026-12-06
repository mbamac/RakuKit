spurt 'b.txt', "line\n";
for <say print put get lines> -> $m {
	my $h = open 'b.txt';
	$h.close;
	try {
		$m eq 'say' | 'print' | 'put' ?? $h."$m"('z') !! $h."$m"();
		say 'no error for ', $m;
		CATCH { default { say $m, ' ', .^name, ' ', .message } }
	}
}
