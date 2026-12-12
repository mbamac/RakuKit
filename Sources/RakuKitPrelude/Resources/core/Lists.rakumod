# Routines and methods of the core that walk lists, loaded when the
# interpreter starts.
#
# The named routines below are routines of the library: every unit calls
# them by name. The methods of a class named `RakuKit::Core::<Type>` are
# methods of that type.
#
# The code a list is walked with runs as code of the language, not under a
# routine written in Swift: a `next` or a `last` in it reaches the loop
# here. The sequences `map` and `grep` give are made by `gather`, so a
# `take` in that code hands its value to them.

# `map { … }, 1, 2, 3` and the other routine forms: the method of the list
# of the values.
#
# The values follow the single-argument rule: a list given alone gives its
# elements, a list among several values is one value.
sub map($code, +@values) {
	@values.map($code)
}

sub grep(Mu $matcher, +@values, :$k, :$v, :$kv, :$p) {
	if $matcher.defined && $matcher ~~ Bool {
		die X::Match::Bool.new(type => 'grep');
	}
	@values.grep($matcher, k => $k, v => $v, kv => $kv, p => $p)
}

sub first(Mu $matcher, +@values, :$end, :$k, :$v, :$kv, :$p) {
	if $matcher.defined && $matcher ~~ Bool {
		die X::Match::Bool.new(type => 'first');
	}
	@values.first($matcher, end => $end, k => $k, v => $v, kv => $kv, p => $p)
}

class RakuKit::Core::Any {
	# The values the code gives for the values of the list, as they are
	# asked for. Code that takes several arguments is given as many values
	# at a time, the last time what is left. What the code gives as a `Slip`
	# is so many values (a sequence takes a `Slip` as its elements); `next`
	# gives none, `last` ends the sequence.
	method map($code) {
		# Code that cannot say how many arguments it takes is given one.
		my $count = 1;
		if $code.can('count') {
			my $declared = $code.count;
			if $declared ~~ Int && $declared > 1 {
				$count = $declared;
			}
		}
		gather {
			if $count == 1 {
				for self -> $value {
					take $code($value);
				}
			}
			else {
				my $values = self.list;
				my $total = $values.elems;
				my $index = 0;
				while $index < $total {
					my @arguments = ();
					while @arguments.elems < $count && $index < $total {
						@arguments.push($values[$index]);
						$index++;
					}
					take $code(|@arguments);
				}
			}
		}
	}

	# The values of the list the matcher accepts, as they are asked for:
	# code is called with the value and its answer taken for true or false,
	# anything else is smartmatched against. With `:k` the indices are
	# given, with `:kv` index and value one after the other, with `:p`
	# pairs of them.
	method grep(Mu $matcher, :$k, :$v, :$kv, :$p) {
		if $matcher.defined && $matcher ~~ Bool {
			die X::Match::Bool.new(type => '.grep');
		}
		my $calls = $matcher.defined && $matcher ~~ Callable && !($matcher ~~ Regex);
		# Code that takes several arguments is given that many values at a
		# time, and what it accepts is the group of them.
		my $group = $calls ?? $matcher.count !! 1;
		if $group ~~ Int && $group > 1 {
			return gather {
				my $values = self.list;
				my $total = $values.elems;
				my $at = 0;
				while $at < $total {
					my @taken;
					my $next = $at;
					while @taken.elems < $group && $next < $total {
						@taken.push($values[$next]);
						$next++;
					}
					if $matcher(|@taken) {
						if $k {
							take $at;
						}
						else {
							take @taken.List;
						}
					}
					$at = $next;
				}
			};
		}
		gather {
			my $index = -1;
			for self -> $value {
				$index++;
				if ($calls ?? $matcher($value) !! ($value ~~ $matcher)) {
					if $k {
						take $index;
					}
					elsif $kv {
						take $index;
						take $value;
					}
					elsif $p {
						take ($index => $value);
					}
					else {
						take $value;
					}
				}
			}
		}
	}

	# The first value of the list the matcher accepts, as `grep` decides,
	# or `Nil`; with `:end` the last one. Without a matcher the first value
	# is the answer. `:k`, `:kv` and `:p` give what they give for `grep`.
	method first(Mu $matcher = Mu, :$end, :$k, :$v, :$kv, :$p) {
		if $matcher.defined && $matcher ~~ Bool {
			die X::Match::Bool.new(type => '.first');
		}
		my $calls = $matcher.defined && $matcher ~~ Callable && !($matcher ~~ Regex);
		# Code that takes several arguments is given that many values at a
		# time; the answer is the first group it accepts.
		my $group = $calls ?? $matcher.count !! 1;
		if $group ~~ Int && $group > 1 && !$end {
			my $values = self.list;
			my $total = $values.elems;
			my $at = 0;
			while $at < $total {
				my @taken;
				my $next = $at;
				while @taken.elems < $group && $next < $total {
					@taken.push($values[$next]);
					$next++;
				}
				if $matcher(|@taken) {
					return $k ?? $at !! @taken.List;
				}
				$at = $next;
			}
			return Nil;
		}
		my $found = False;
		my $index = 0;
		my $hit;
		if $end {
			my $values = self.list;
			$index = $values.elems;
			while $index > 0 {
				$index--;
				my $value = $values[$index];
				if ($calls ?? $matcher($value) !! ($value ~~ $matcher)) {
					$found = True;
					$hit = $value;
					last;
				}
			}
		}
		else {
			for self -> $value {
				if ($calls ?? $matcher($value) !! ($value ~~ $matcher)) {
					$found = True;
					$hit = $value;
					last;
				}
				$index++;
			}
		}
		return Nil unless $found;
		return $index if $k;
		return ($index => $hit) if $p;
		return ($index, $hit) if $kv;
		$hit
	}

	# The last value, or with a count the Seq of that many last values
	# (all of them when there are fewer).
	method tail($count?) {
		my $values = self.list;
		my $total = $values.elems;
		if !$count.defined {
			return $total > 0 ?? $values[$total - 1] !! Nil;
		}
		my $wanted = $count ~~ Whatever ?? $total !! ($count < 0 ?? 0 !! $count.Int);
		my $from = $wanted >= $total ?? 0 !! $total - $wanted;
		my @last;
		while $from < $total {
			@last.push($values[$from]);
			$from++;
		}
		@last.List.Seq
	}

	# The values folded from the left with the operator; no values give
	# what the operator gives without arguments, one value what it gives
	# for that value alone.
	method reduce(&op) {
		my $fold = METAOP_REDUCE_LEFT(&op);
		$fold(self.list)
	}

	# One value picked at random, or with a count that many different
	# values (all of them, in random order, for `*` or a count that is too
	# large).
	method pick($count?) {
		my @values = self.list;
		if !$count.defined {
			return @values.elems > 0 ?? @values[(rand * @values.elems).Int] !! Nil;
		}
		my $wanted = $count ~~ Whatever ?? @values.elems !! ($count < 0 ?? 0 !! $count.Int);
		my @chosen;
		my $left = @values.elems;
		while @chosen.elems < $wanted && $left > 0 {
			my $index = (rand * $left).Int;
			@chosen.push(@values[$index]);
			$left--;
			@values[$index] = @values[$left];
		}
		@chosen.List.Seq
	}

	# One value picked at random, or with a count that many values, each
	# picked from all of them again; `*` goes on without end.
	method roll($count?) {
		my @values = self.list;
		if !$count.defined {
			return @values.elems > 0 ?? @values[(rand * @values.elems).Int] !! Nil;
		}
		if $count ~~ Whatever || $count == Inf {
			return gather {
				loop {
					take @values[(rand * @values.elems).Int];
				}
			};
		}
		my @chosen;
		my $made = 0;
		while $made < $count && @values.elems > 0 {
			@chosen.push(@values[(rand * @values.elems).Int]);
			$made++;
		}
		@chosen.List.Seq
	}

	# The pairs of the list (or of the single pair) as a map or a hash.
	method Map() { Map.new(self.list) }
	method Hash() { Hash.new(self.list) }
}

# A `Seq` as one value: what its values are together. The values are
# produced as far as the answer needs them.
class RakuKit::Core::Seq {
	method Bool() {
		return False unless self.defined;
		for self {
			return True;
		}
		False
	}

	method Numeric() {
		return 0 unless self.defined;
		self.elems
	}

	method Int() {
		return 0 unless self.defined;
		self.elems
	}

	method Str() {
		return '' unless self.defined;
		self.list.Str
	}

	method gist() {
		return '(Seq)' unless self.defined;
		self.list.gist
	}

	method raku() {
		return 'Seq' unless self.defined;
		self.list.raku ~ '.Seq'
	}

	method join($separator = '') {
		return '' unless self.defined;
		self.list.join($separator)
	}
}
