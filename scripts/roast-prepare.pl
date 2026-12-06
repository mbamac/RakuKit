#!/usr/bin/perl
# roast-prepare.pl - copy the Roast test suite, apply the rakukit marker
# overlays and print the files to run.
#
# Usage: roast-prepare.pl [options] [file...]
#
# Run with --help for the options and the overlay format.
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Copy qw(copy);
use File::Find ();
use File::Path qw(make_path);
use Getopt::Long qw(GetOptionsFromArray);

# The script lives one level below the project root.
my $ROOT = abs_path(dirname($0) . '/..');
my $IMPLEMENTATION = 'rakukit';
my @ERRORS;

sub complain {
	push @ERRORS, join('', @_);
}

sub usage_text {
	return <<'END';
roast-prepare.pl copies the Roast test suite (without .git) and inserts the
rakukit fudge markers, so that the files can be run by the interpreter.

Usage: roast-prepare.pl [options] [file...]

Files are paths relative to the Roast root, with or without the .t suffix.
Without files (and without --files) the list is spectest.data of the source.
For every file the script prints the name to run (relative to the destination),
one per line: the fudged file when markers apply, the plain file otherwise.

Options:
  --source DIR     Roast source tree (default: vendor/roast in the project)
  --dest DIR       where the prepared copy goes (default: t/roast)
  --overlays DIR   marker overlays (default: roast-fudge in the project);
                   a missing directory means no overlays
  --files FILE     read more file names from FILE, one per line (# comments)
  --fudge PATH     fudge script to run (default: fudge of the prepared copy)
  --no-fudge       do not run fudge; print the plain file names
  --map            print "file<TAB>name to run" instead of the name alone
  --count          write nothing; print the number of rakukit markers instead
  --help           this text

The copy is incremental: a file is copied again only when its size or time
differs from the source, and a file with markers always is.

Overlay roast-fudge/<path>.t.fudge, one per test file. Lines:
  @@ text        the first line whose trimmed content is "text" is the anchor
  @@N text       the N-th such line
  ~~ text        like @@, and the Rakudo markers directly before the anchor
  ~~N text       are not copied as rakukit markers
  #?rakukit ...  marker lines (also #!rakukit); inserted before the anchor
                 with the anchor's indentation, under the last anchor above
  %% inherit none  no Rakudo marker of this file is copied
  # text        a comment
A missing anchor is an error (exit status 1), and so is an overlay without
a test file.

Every "#?rakudo ..." and "#?rakudo.moar ..." marker of a test file is copied
as "#?rakukit ..." directly after it (inherited markers).

--count prints "key: value" lines: files, then one line per "stage NN" (reason
starts with "stage NN"), permanent ("6.e behaviour", "excluded:"), debt
("debt:"), inherited, other (own markers with another reason), total.

Exit status: 0 - done, 1 - an overlay does not fit the tests or fudge failed,
2 - wrong usage.
END
}

sub read_file {
	my ($path) = @_;
	open(my $fh, '<:raw', $path) or return undef;
	local $/;
	my $text = <$fh>;
	close($fh);
	return $text;
}

sub write_file {
	my ($path, $text, $mode) = @_;
	make_path(dirname($path));
	open(my $fh, '>:raw', $path) or die "roast-prepare.pl: cannot write $path: $!\n";
	print {$fh} $text;
	close($fh) or die "roast-prepare.pl: cannot write $path: $!\n";
	chmod($mode, $path) if defined $mode;
}

sub trim {
	my ($text) = @_;
	$text =~ s/^\s+//;
	$text =~ s/\s+$//;
	return $text;
}

# Names of the test files in a list: comments and blank lines dropped.
sub read_list {
	my ($path) = @_;
	open(my $fh, '<:raw', $path) or return;
	my @names;
	while (my $line = <$fh>) {
		$line =~ s/#.*//;
		$line = trim($line);
		push @names, $line if length $line;
	}
	close($fh);
	return @names;
}

sub normalize {
	my ($name) = @_;
	$name =~ s{^\./}{};
	$name .= '.t' unless $name =~ /\.t$/;
	return $name;
}

# Copy SOURCE to DEST, skipping .git; unchanged files stay as they are.
sub copy_tree {
	my ($source, $dest) = @_;
	File::Find::find({
		no_chdir => 1,
		wanted => sub {
			my $name = $File::Find::name;
			if (-d $name && $name =~ m{(?:^|/)\.git$}) {
				$File::Find::prune = 1;
				return;
			}
			my $rel = substr($name, length($source));
			$rel =~ s{^/}{};
			if (-d $name) {
				make_path($rel eq '' ? $dest : "$dest/$rel");
				return;
			}
			return unless -f $name;
			my $target = "$dest/$rel";
			my @from = stat($name);
			my @to = stat($target);
			if (@to && $to[7] == $from[7] && $to[9] == $from[9]) {
				return;
			}
			copy($name, $target) or die "roast-prepare.pl: cannot copy $name: $!\n";
			chmod($from[2] & 07777, $target);
			utime($from[8], $from[9], $target);
		},
	}, $source);
}

# Overlay file -> { none => 0|1, directives => [...] }, or undef after errors.
sub parse_overlay {
	my ($path) = @_;
	open(my $fh, '<:raw', $path) or do {
		complain("$path: cannot read: $!");
		return undef;
	};
	my %parsed = (none => 0, directives => []);
	my $current;
	my $bad = 0;
	while (my $line = <$fh>) {
		$line =~ s/\r?\n\z//;
		next if $line =~ /^\s*$/;
		if ($line =~ /^%%\s+inherit\s+none\s*$/) {
			$parsed{none} = 1;
			$current = undef;
		} elsif ($line =~ /^%%/) {
			complain("$path:$.: unknown directive: $line");
			$bad = 1;
		} elsif ($line =~ /^(\@\@|~~)(\d*)[ \t]+(\S.*?)\s*$/) {
			my ($kind, $nth, $text) = ($1, $2, $3);
			$nth = $nth eq '' ? 1 : $nth + 0;
			if ($nth < 1) {
				complain("$path:$.: the occurrence number must be at least 1");
				$bad = 1;
			}
			$current = { kind => $kind, nth => $nth, text => $text, at => $., markers => [] };
			push @{ $parsed{directives} }, $current;
		} elsif ($line =~ /^(\@\@|~~)/) {
			complain("$path:$.: an anchor needs a text: $line");
			$bad = 1;
		} elsif ($line =~ /^\s*#[?!]$IMPLEMENTATION(?:\s|$)/) {
			if (!defined $current) {
				complain("$path:$.: a marker needs an anchor above it");
				$bad = 1;
			} else {
				push @{ $current->{markers} }, trim($line);
			}
		} elsif ($line =~ /^\s*#[?!]/) {
			complain("$path:$.: marker for another implementation: $line");
			$bad = 1;
		} elsif ($line =~ /^\s*#/) {
			next;
		} else {
			complain("$path:$.: unexpected line: $line");
			$bad = 1;
		}
	}
	close($fh);
	return $bad ? undef : \%parsed;
}

# Which counter an own marker belongs to, by the start of its quoted reason.
sub classify {
	my ($marker) = @_;
	my $reason = $marker =~ /(['"])(.*?)\1/ ? $2 : '';
	if ($reason =~ /^\s*stage\s+(\d+)/) {
		return 'stage ' . ($1 + 0);
	}
	return 'permanent' if $reason =~ /^\s*(?:6\.e behaviour|excluded:)/;
	return 'debt' if $reason =~ /^\s*debt:/;
	return 'other';
}

# Returns the new text of a test file, or undef when the overlay is wrong.
# Marker counts of the file are added to %$counts.
sub process {
	my ($rel, $text, $overlay_path, $counts) = @_;
	my $parsed = { none => 0, directives => [] };
	if (defined $overlay_path) {
		$parsed = parse_overlay($overlay_path);
		return undef unless defined $parsed;
	}
	my @lines = split(/(?<=\n)/, $text);
	my @trimmed = map { trim($_) } @lines;
	my (%before, %suppress);
	my $errors = @ERRORS;
	for my $directive (@{ $parsed->{directives} }) {
		my $seen = 0;
		my $index;
		for my $i (0 .. $#trimmed) {
			next unless $trimmed[$i] eq $directive->{text};
			if (++$seen == $directive->{nth}) {
				$index = $i;
				last;
			}
		}
		my $shown = $directive->{kind} . ($directive->{nth} == 1 ? '' : $directive->{nth}) . ' ' . $directive->{text};
		if (!defined $index) {
			complain("$overlay_path:$directive->{at}: anchor not found in $rel: $shown");
			next;
		}
		push @{ $before{$index} }, @{ $directive->{markers} };
		next unless $directive->{kind} eq '~~';
		my $found = 0;
		for (my $j = $index - 1; $j >= 0 && $lines[$j] =~ /^\s*#[?!]\w/; $j--) {
			if ($lines[$j] =~ /^\s*#\?rakudo(?:\.moar)?(?:\s|$)/) {
				$suppress{$j} = 1;
				$found = 1;
			}
		}
		if (!$found && !$parsed->{none}) {
			complain("$overlay_path:$directive->{at}: no Rakudo marker before the anchor in $rel: $shown");
		}
	}
	return undef if @ERRORS > $errors;

	my @out;
	my %found;
	for my $i (0 .. $#lines) {
		if ($before{$i}) {
			my ($indent) = $lines[$i] =~ /^([ \t]*)/;
			for my $marker (@{ $before{$i} }) {
				push @out, "$indent$marker\n";
				$found{ classify($marker) }++;
			}
		}
		my $line = $lines[$i];
		if (!$parsed->{none} && !$suppress{$i} && $line =~ /^([ \t]*)#\?rakudo(?:\.moar)?((?:\s.*)?)$/s) {
			my ($indent, $rest) = ($1, $2);
			$line .= "\n" unless $line =~ /\n\z/;
			$rest =~ s/\n\z//;
			push @out, $line, "$indent#?$IMPLEMENTATION$rest\n";
			$found{inherited}++;
			next;
		}
		push @out, $line;
	}
	$counts->{$_} += $found{$_} for keys %found;
	$counts->{files}++;
	return join('', @out);
}

# Overlays whose test file is gone (a renamed test would hide its markers).
sub check_orphans {
	my ($source, $overlays) = @_;
	return unless -d $overlays;
	File::Find::find({
		no_chdir => 1,
		wanted => sub {
			my $name = $File::Find::name;
			return unless -f $name && $name =~ /\.t\.fudge$/;
			my $rel = substr($name, length($overlays));
			$rel =~ s{^/}{};
			$rel =~ s/\.fudge$//;
			complain("$name: no test file $rel in the source") unless -f "$source/$rel";
		},
	}, $overlays);
}

sub run_fudge {
	my ($fudge, $rel) = @_;
	my $pipe;
	if (!open($pipe, '-|', $^X, $fudge, '--keep-exit-code', $IMPLEMENTATION, $rel)) {
		complain("cannot run $fudge: $!");
		return undef;
	}
	my @lines = grep { /\S/ } <$pipe>;
	if (!close($pipe)) {
		complain("fudge failed for $rel (status $?)");
		return undef;
	}
	if (!@lines) {
		complain("fudge printed nothing for $rel");
		return undef;
	}
	return trim($lines[-1]);
}

sub print_counts {
	my ($counts) = @_;
	my @stages = sort { ($a =~ /(\d+)/)[0] <=> ($b =~ /(\d+)/)[0] } grep { /^stage / } keys %$counts;
	my $total = 0;
	$total += $counts->{$_} for @stages;
	$total += $counts->{$_} || 0 for qw(permanent debt inherited other);
	print "files: ", ($counts->{files} || 0), "\n";
	print "$_: $counts->{$_}\n" for @stages;
	print "$_: ", ($counts->{$_} || 0), "\n" for qw(permanent debt inherited other);
	print "total: $total\n";
}

my %opt = (
	source => "$ROOT/vendor/roast",
	dest => "$ROOT/t/roast",
	overlays => "$ROOT/roast-fudge",
);
my @args = @ARGV;
if (!GetOptionsFromArray(\@args, \%opt, 'source=s', 'dest=s', 'overlays=s', 'files=s',
	'fudge=s', 'no-fudge', 'map', 'count', 'help')) {
	print STDERR "usage: roast-prepare.pl [options] [file...]  (see --help)\n";
	exit 2;
}
if ($opt{help}) {
	print usage_text();
	exit 0;
}

my $source = abs_path($opt{source});
if (!defined $source || !-d $source) {
	print STDERR "roast-prepare.pl: no source tree at $opt{source}\n";
	exit 2;
}
my $overlays = -d $opt{overlays} ? abs_path($opt{overlays}) : $opt{overlays};

my @scope = map { normalize($_) } @args;
if (defined $opt{files}) {
	my @listed = read_list($opt{files});
	if (!@listed && !-f $opt{files}) {
		print STDERR "roast-prepare.pl: cannot read $opt{files}\n";
		exit 2;
	}
	push @scope, map { normalize($_) } @listed;
}
if (!@scope && !defined $opt{files}) {
	my @all = read_list("$source/spectest.data");
	if (!@all) {
		print STDERR "roast-prepare.pl: no files given and no spectest.data in $source\n";
		exit 2;
	}
	@scope = map { normalize($_) } @all;
}
my %seen;
@scope = grep { !$seen{$_}++ } @scope;

my $dest;
if (!$opt{count}) {
	make_path($opt{dest});
	$dest = abs_path($opt{dest});
	if ($dest eq $source) {
		print STDERR "roast-prepare.pl: the destination is the source tree\n";
		exit 2;
	}
}

check_orphans($source, $overlays);
copy_tree($source, $dest) unless $opt{count};

my %counts;
my @prepared;
for my $rel (@scope) {
	my $original = read_file("$source/$rel");
	if (!defined $original) {
		complain("no such test file: $rel");
		next;
	}
	my $overlay = "$overlays/$rel.fudge";
	my $result = process($rel, $original, -f $overlay ? $overlay : undef, \%counts);
	next unless defined $result;
	push @prepared, $rel;
	next if $opt{count};
	if ($result ne $original) {
		my $mode = (stat("$source/$rel"))[2] & 07777;
		write_file("$dest/$rel", $result, $mode);
	}
}

if (@ERRORS) {
	print STDERR "roast-prepare.pl: $_\n" for @ERRORS;
	exit 1;
}

if ($opt{count}) {
	print_counts(\%counts);
	exit 0;
}

my $fudge = defined $opt{fudge} ? abs_path($opt{fudge}) : "$dest/fudge";
chdir($dest) or die "roast-prepare.pl: cannot enter $dest: $!\n";
my @lines;
for my $rel (@prepared) {
	my $run = $opt{'no-fudge'} ? $rel : run_fudge($fudge, $rel);
	next unless defined $run;
	push @lines, $opt{map} ? "$rel\t$run" : $run;
}
if (@ERRORS) {
	print STDERR "roast-prepare.pl: $_\n" for @ERRORS;
	exit 1;
}
print "$_\n" for @lines;
exit 0;
