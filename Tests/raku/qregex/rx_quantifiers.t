# Driver for the data file vendor/nqp/t/qregex/rx_quantifiers (Artistic 2.0).
# The code is the same in all rx_*.t files here, only $file differs; the
# format of the data and the way the cases are run are described in
# rx_basic.t.

use Test;

my $file = 'rx_quantifiers';

sub find-data($name) {
	for 'vendor/nqp/t/qregex/', '../vendor/nqp/t/qregex/', '../../vendor/nqp/t/qregex/', '../../../vendor/nqp/t/qregex/', '../../../../vendor/nqp/t/qregex/' -> $prefix {
		my $text = try slurp($prefix ~ $name);
		return $text if $text.defined;
	}
	die "data file $name not found";
}

sub blank-or-comment($line) {
	my $i = 0;
	my $n = $line.chars;
	while $i < $n {
		my $c = $line.substr($i, 1);
		if $c ne ' ' && $c ne "\t" {
			return $c eq '#';
		}
		$i++;
	}
	return True;
}

sub split-fields($line) {
	my @parts;
	if $line.index("\t").defined {
		for $line.split("\t") -> $p {
			@parts.push($p) if $p.chars > 0;
		}
		@parts.unshift('') if $line.substr(0, 1) eq "\t";
	}
	else {
		my $cur = '';
		my $i = 0;
		my $n = $line.chars;
		while $i < $n {
			my $c = $line.substr($i, 1);
			if $c eq ' ' && $i + 1 < $n && $line.substr($i + 1, 1) eq ' ' {
				@parts.push($cur) if $cur.chars > 0;
				$cur = '';
				while $i < $n && $line.substr($i, 1) eq ' ' {
					$i++;
				}
			}
			else {
				$cur ~= $c;
				$i++;
			}
		}
		@parts.push($cur) if $cur.chars > 0;
	}
	return @parts;
}

sub simple-escape($d) {
	return "\n" if $d eq 'n';
	return "\r" if $d eq 'r';
	return "\e" if $d eq 'e';
	return "\t" if $d eq 't';
	return "\f" if $d eq 'f';
	return '';
}

sub unescape($s) {
	my $out = '';
	my $i = 0;
	my $n = $s.chars;
	while $i < $n {
		my $c = $s.substr($i, 1);
		if $c eq "\\" && $i + 1 < $n {
			my $d = $s.substr($i + 1, 1);
			my $simple = simple-escape($d);
			if $simple.chars > 0 {
				$out ~= $simple;
				$i += 2;
				next;
			}
			if $d eq 'x' && $i + 5 < $n {
				my $code = 0;
				my $digits = 0;
				my $k = 2;
				while $k < 6 {
					my $v = '0123456789abcdef'.index($s.substr($i + $k, 1).lc);
					last unless $v.defined;
					$code = $code * 16 + $v;
					$digits++;
					$k++;
				}
				if $digits == 4 {
					$out ~= chr($code);
					$i += 6;
					next;
				}
			}
		}
		$out ~= $c;
		$i++;
	}
	return $out;
}

# The text of a match as the dump prints it.
sub escape-dump($s) {
	my $out = '';
	for $s.comb -> $c {
		if $c eq "\\" { $out ~= "\\\\" }
		elsif $c eq '"' { $out ~= "\\\"" }
		elsif $c eq "\n" { $out ~= "\\n" }
		elsif $c eq "\r" { $out ~= "\\r" }
		elsif $c eq "\t" { $out ~= "\\t" }
		else { $out ~= $c }
	}
	return $out;
}

sub dump-item($key, $item) {
	my $out = '';
	if $item ~~ Match {
		$out = dump-str($key, $item);
	}
	elsif $item ~~ Positional {
		$out = $key ~ ": list\n";
		my $n = 0;
		while $n < $item.elems {
			$out ~= dump-item($key ~ '[' ~ $n ~ ']', $item[$n]);
			$n++;
		}
	}
	return $out;
}

# The elements are read by index: a capture that did not take part in the
# match is a hole in the list, which cannot be bound to a variable.
sub dump-str($key, $m) {
	my $out = $key ~ ': ' ~ escape-dump(~$m) ~ ' @ ' ~ $m.from ~ "\n";
	my $n = 0;
	while $n < $m.list.elems {
		$out ~= dump-item($key ~ '[' ~ $n ~ ']', $m[$n]);
		$n++;
	}
	for $m.hash.keys.sort -> $k {
		$out ~= dump-item($key ~ '<' ~ $k ~ '>', $m.hash{$k});
	}
	return $out;
}

# 'mob: <text @ 3>' -> 'mob: text @ 3'; 'mob 1: <text @ 3>' -> 'mob[1]: text @ 3'.
sub old-dump($s) {
	my $at = $s.index(': <');
	return $s unless $at.defined;
	my $head = $s.substr(0, $at);
	my $rest = $s.substr($at + 3, $s.chars - $at - 4);
	my $space = $head.index(' ');
	if $space.defined {
		$head = $head.substr(0, $space) ~ '[' ~ $head.substr($space + 1) ~ ']';
	}
	return $head ~ ': ' ~ $rest;
}

sub run-case($line) {
	my @parts = split-fields($line);
	my $regex = @parts[0] // '';
	my $target = @parts[1] // '';
	my $expect = @parts[2] // '';
	my $desc = @parts[3] // '';
	$target = '' if $target eq "''";
	$target = unescape($target);

	my $kind = 'bool';
	my $wanted = '';
	my $first = $expect.substr(0, 1);
	if $first eq '[' {
		$kind = 'error';
	}
	elsif $first eq '<' {
		$kind = 'dump';
		$wanted = $expect.substr(1, $expect.chars - 2);
	}
	elsif $first eq '/' {
		my $inner = $expect.substr(1, $expect.chars - 2);
		if $inner.substr(0, 3) eq 'mob' {
			$kind = 'dump';
			$wanted = old-dump($inner);
		}
		else {
			$kind = 'error';
		}
	}

	# A comment in a regex runs to the end of the line here, and to the end
	# of the regex text in the data: a line end keeps the delimiter outside it.
	my $closing = $regex.index('#').defined ?? "\n/" !! '/';
	my $errored = False;
	my $matched = False;
	my $dump = '';
	my $why = '';
	try {
		my $rx = EVAL('rx/' ~ $regex ~ $closing);
		my $m = $target ~~ $rx;
		$matched = ?$m;
		$dump = dump-str('mob', $m) if $matched && $kind eq 'dump';
		CATCH { default { $errored = True; $why = .message; } }
	}

	if $kind eq 'error' {
		ok($errored, $desc);
	}
	elsif $errored {
		ok(False, $desc);
		note("#      failed: $why");
	}
	elsif $kind eq 'dump' {
		my $found = $matched && $dump.index($wanted).defined;
		ok($found, $desc);
		note("#      got: $dump# expected: $wanted") unless $found;
	}
	else {
		ok($expect eq 'y' ?? $matched !! !$matched, $desc);
	}
}

my @cases;
for find-data($file).split("\n") -> $line {
	next if blank-or-comment($line);
	@cases.push($line);
}

plan(@cases.elems);
for @cases -> $line {
	run-case($line);
}
