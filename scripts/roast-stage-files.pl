#!/usr/bin/perl
# roast-stage-files.pl - list the Roast test files that the stage chapters of
# the specification assign to a stage.
#
# Usage: roast-stage-files.pl [--prompt FILE] [--stress] (--stage N | --all)
#
# In a chapter "### Etap N" the bullet "- **Pliki ...**" holds groups of the
# form `dir/` (count): `name name ...` (names without .t; a dagger after a
# name marks a file outside the ordinary run). Groups under vendor/ (sanity and
# NQP files) are not Roast and are skipped.
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use Getopt::Long;

my $ROOT = abs_path(dirname($0) . '/..');
my %opt = (prompt => "$ROOT/prompt.md");

sub usage_text {
	return <<'END';
roast-stage-files.pl lists the Roast test files that the specification assigns to a stage.

Usage: roast-stage-files.pl [--prompt FILE] [--stress] (--stage N | --all)

  --prompt FILE  specification to read (default: prompt.md in the project)
  --stage N      the files of stage N
  --all          the files of every stage; each line starts with the stage
                 number and a tab
  --stress       include the files marked with a dagger (left out otherwise)

One path relative to the Roast root per line, with the .t suffix.
Exit status: 0 - done, 1 - the specification cannot be read, 2 - wrong usage.
END
}

if (!GetOptions(\%opt, 'prompt=s', 'stage=i', 'all', 'stress', 'help')) {
	print STDERR "usage: roast-stage-files.pl [--prompt FILE] [--stress] (--stage N | --all)\n";
	exit 2;
}
if ($opt{help}) {
	print usage_text();
	exit 0;
}
if (!defined $opt{stage} && !$opt{all}) {
	print STDERR "usage: roast-stage-files.pl [--prompt FILE] [--stress] (--stage N | --all)\n";
	exit 2;
}

open(my $fh, '<:raw', $opt{prompt}) or do {
	print STDERR "roast-stage-files.pl: cannot read $opt{prompt}: $!\n";
	exit 1;
};

# stage => [ [path, stress], ... ]
my (%files, @order);
my ($stage, $inside);
while (my $line = <$fh>) {
	if ($line =~ /^### Etap (\d+)\b/) {
		$stage = $1 + 0;
		$inside = 0;
		next;
	}
	next unless defined $stage;
	if ($line =~ /^- \*\*Pliki/) {
		$inside = 1;
	} elsif ($line =~ /^(?:- |#|\s*$)/) {
		$inside = 0;
	}
	next unless $inside;
	while ($line =~ /`([^`\s]+\/)`(?:\s*\(\d+\))?:\s*`([^`]+)`/g) {
		my ($dir, $names) = ($1, $2);
		next if $dir =~ m{^vendor/};
		for my $name (split ' ', $names) {
			my $stress = $name =~ s/\x{2020}$|\xe2\x80\xa0$// ? 1 : 0;
			push @order, $stage unless exists $files{$stage};
			push @{ $files{$stage} }, ["$dir$name.t", $stress];
		}
	}
}
close($fh);

my %seen;
for my $number (@order) {
	next if defined $opt{stage} && $number != $opt{stage};
	for my $entry (@{ $files{$number} }) {
		my ($path, $stress) = @$entry;
		next if $stress && !$opt{stress};
		next if $seen{$path}++;
		print $opt{all} ? "$number\t$path\n" : "$path\n";
	}
}
exit 0;
