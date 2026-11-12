// The `rakuswift` command-line tool.

import Foundation
import RakuKit

// Every message of the tool itself. Positional parameters let a translation
// reorder the words; none of them is assembled from pieces.
enum Message {
	case usage
	case unreadableFile(path: String, reason: String)

	var text: String {
		switch self {
		case .usage:
			return Message.format("usage: rakuswift (--version | -e CODE | FILE)")
		case .unreadableFile(let path, let reason):
			return Message.format("rakuswift: cannot read %1$@: %2$@", path, reason)
		}
	}

	private static func format(_ template: String, _ arguments: String...) -> String {
		String(format: template, arguments: arguments)
	}
}

func printError(_ text: String) {
	FileHandle.standardError.write(Data((text + "\n").utf8))
}

// A closed pipe on the output must end the process quietly. Restoring the
// default action makes the signal do that, whatever the host process set.
signal(SIGPIPE, SIG_DFL)

let arguments = Array(CommandLine.arguments.dropFirst())
let source: String
// What the program is told its source is called: the path exactly as it
// was given, or `-e`.
let sourceName: String

switch arguments.first {
case "--version" where arguments.count == 1:
	print(rakuKitVersion)
	exit(0)
case "-e" where arguments.count == 2:
	source = arguments[1]
	sourceName = "-e"
case .some(let path) where arguments.count == 1 && !path.hasPrefix("-"):
	sourceName = path
	do {
		source = try String(contentsOfFile: path, encoding: .utf8)
	} catch {
		printError(Message.unreadableFile(path: path, reason: error.localizedDescription).text)
		exit(1)
	}
default:
	printError(Message.usage.text)
	exit(2)
}

let result: Interpreter.ProgramResult
do {
	let interpreter = try Interpreter()
	result = interpreter.run(source, sourceName: sourceName)
} catch let error as RakuError {
	printError(error.message)
	exit(1)
} catch {
	printError(String(describing: error))
	exit(1)
}
// The message of a failure is on the standard error already: the program's
// run wrote it when the program failed.
// The status the program chose wins, also over a failure: a block that
// runs at the end of the program may set it after the program has died.
// The system keeps the low eight bits.
if let status = result.exitStatus {
	exit(Int32(truncatingIfNeeded: status & 0xFF))
}
exit(result.error == nil ? 0 : 1)
