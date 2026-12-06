# Driver for the data file vendor/nqp/t/qregex/rx_lookarounds (Artistic 2.0).
# The code is in lib/QRegexDriver.rakumod, shared by all rx_*.t files here;
# the format of the data and the way the cases are run are described there.

use lib $*PROGRAM.parent.add('lib');
use QRegexDriver;

run-qregex-file('rx_lookarounds');
