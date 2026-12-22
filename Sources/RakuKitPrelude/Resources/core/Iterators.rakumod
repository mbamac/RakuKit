# The parts of the iterator protocol that are not roles, loaded when the
# interpreter starts. The roles `Iterator` and `PredictiveIterator` come
# with the types of the core, so that the units before this one can make
# iterators too.
#
# The iterators the library makes (`.iterator` of a list, a `Seq`, a range)
# are objects of types of their own, with every method of the protocol
# built in. They are said to do the roles at the end of this unit, so that
# a test against a role is true for them; nothing is composed into them.

# A plain buffer of values, in the order they were pushed: what an iterator
# is given to push its values to. The values keep the containers they came
# in; a position past the end reads as `Mu`.
class IterationBuffer {
	has @!values;

	# A buffer with the values of a list (none without one).
	method new(\source = ()) {
		my $buffer = self.bless;
		for source.list -> Mu \value {
			$buffer.push(value);
		}
		$buffer
	}

	method clear() {
		@!values = ();
		Nil
	}

	# The type object is one value, as any other type object is.
	method elems() { self.defined ?? @!values.elems !! 1 }

	method push(Mu \value) {
		@!values[@!values.elems] := value;
		value
	}

	method unshift(Mu \value) {
		@!values.unshift(Mu);
		@!values[0] := value;
		value
	}

	method append(IterationBuffer:D $buffer) {
		my $index = 0;
		my $count = $buffer.elems;
		while $index < $count {
			self.push($buffer.AT-POS($index));
			$index++;
		}
		self
	}

	method prepend(IterationBuffer:D $buffer) {
		my $index = $buffer.elems;
		while $index > 0 {
			$index--;
			self.unshift($buffer.AT-POS($index));
		}
		self
	}

	method AT-POS(Int:D $index) is raw {
		$index < @!values.elems ?? @!values[$index] !! Mu
	}

	method BIND-POS(Int:D $index, Mu \value) {
		@!values[$index] := value;
		value
	}

	method List() { @!values.List }

	method Slip() { @!values.Slip }

	method Seq() { @!values.List.Seq }

	method iterator() { @!values.List.iterator }

	method raku() {
		self.defined ?? self.List.raku ~ '.IterationBuffer' !! self.^name
	}

	method gist() {
		self.defined ?? self.raku !! '(' ~ self.^name ~ ')'
	}
}

ROLE-DONE-BY(Iterator, 'RakuKit::Iterator');
ROLE-DONE-BY(PredictiveIterator, 'RakuKit::PredictiveIterator');
