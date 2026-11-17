# Source: vendor/nqp/t/nqp/011-sub.t
# License: Artistic 2.0
# Omitted: two assertions about nqp::isinvokable (source assertions 13 and 14),
#   which is specific to NQP; the last four assertions are renumbered 13-16.
# Kept as in the source: TAP is written by hand with say/print (no Test module);
#   := on lexicals, a term:sym<> routine.
# Changed: the parameter $first of add_stomp is declared "is copy", because
#   Raku refuses to rebind a plain signature parameter with :=.

# check subs

say('1..16');

sub one ( ) {
	say("ok 1 # sub def and call");
}

one();

{
	sub two ( ) {
		say("ok 2 # sub def and call inside block");
	}
	two();
}

sub three ( ) { say("ok 3 # sub def; sub call on same line"); }; three();

sub four_five ($arg1) {
	say($arg1);
}
four_five('ok 4 # passed in 1 arg');

{
	four_five('ok 5 # calling sub in outer scope');
}

sub six () {
	"ok 6 # return string literal from sub";
}

say(six());

sub seven () {
	"ok 7 # bind sub return to variable";
}

my $retVal := seven();

unless $retVal {
	print("not ");
}
say($retVal);

sub add_stomp ($first is copy, $last) {
	my $sum := $first + $last;
	$first  := $last - $first;
	$sum;
}

print("ok "); print(add_stomp(3,5)); say(" # returning the result of operating on arguments");

my $five  := 5;
my $six   := 6;

add_stomp($five, $six);

if $five != 5 {
	print("not ");
}
say("ok 9 # subroutines that operate on args do not affect the original arg outside the sub");

sub ten ($arg) {
	say("ok 10 # parameter with a trailing comma");
}
ten( 'dummy', );

# test that a sub can start with Q

sub Qstuff() { 11 };
say('ok ', Qstuff());

sub term:sym<self>() { 12 }
say('ok ', term:sym<self>());

# a sub whose name starts with last, next or redo
sub last_() { 13 };
say('ok ', last_());
sub next_() { 14 };
say('ok ', next_());
sub redo_() { 15 };
say('ok ', redo_());
sub eighteen($a-a) {}
say('ok 16 # paramer with a dash')
