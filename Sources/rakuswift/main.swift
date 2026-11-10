// The `rakuswift` command-line tool.

import Foundation
import RakuKit

let usageMessage = "usage: rakuswift --version\n"

if CommandLine.arguments.count == 2, CommandLine.arguments[1] == "--version" {
	print(rakuKitVersion)
	exit(0)
}
FileHandle.standardError.write(Data(usageMessage.utf8))
exit(2)
