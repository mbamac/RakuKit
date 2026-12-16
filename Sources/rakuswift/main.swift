// The `rakuswift` command-line tool: runs a Raku program from a file, from
// the command line or from the standard input. It uses the public API of
// the library and nothing else of it.

import Foundation
import RakuKit

// MARK: Messages

// Every short text the tool itself writes, under a key. A translation is a
// table of its own with the same keys; the parameters are positional
// (`%1$@`), so a translation can put them in any order, and no text is
// assembled from pieces. The help is longer and lives in a file per
// language among the resources (`Resources/<language>/help.txt`).
enum MessageKey {
	case versionWelcome
	case versionLanguage
	case missingValue
	case unknownOption
	case noProgram
	case fileNotFound
	case fileUnreadable
	case startFailed
}

enum Messages {
	// The tables by language code. English is the one every key has; a
	// language without a table, or a key a table lacks, falls back to it.
	static let catalogs: [String: [MessageKey: String]] = [
		"en": [
			.versionWelcome: "Welcome to RakuKit v%1$@.",
			.versionLanguage: "Implementing the Raku® Programming Language v%1$@.",
			.missingValue: "rakuswift: the option %1$@ needs a value. Try 'rakuswift --help'.",
			.unknownOption: "rakuswift: unknown option %1$@. Try 'rakuswift --help'.",
			.noProgram: "rakuswift: no program given. Try 'rakuswift --help'.",
			.fileNotFound: "Could not open %1$@. Failed to stat file: %2$@",
			.fileUnreadable: "Could not open %1$@. %2$@",
			.startFailed: "rakuswift: %1$@",
		],
	]

	// The language of the messages: the first of the variables that name
	// one, as the C library would choose, cut to the language code.
	static let language: String = {
		let environment = ProcessInfo.processInfo.environment
		for name in ["LC_ALL", "LC_MESSAGES", "LANG"] {
			guard let value = environment[name], !value.isEmpty else {
				continue
			}
			let code = value.prefix { $0 != "_" && $0 != "." && $0 != "@" }
			return String(code).lowercased()
		}
		return "en"
	}()

	static func text(_ key: MessageKey, _ arguments: String...) -> String {
		let template = catalogs[language]?[key] ?? catalogs["en"]?[key] ?? ""
		return String(format: template, arguments: arguments)
	}

	// The help in the language of the messages, or in English when that
	// language has no file. Only a code of letters names a directory, so the
	// environment cannot point the lookup elsewhere. The file ends with a
	// line break, which the caller adds again.
	static func help() throws -> String {
		let resources = (Bundle.module.resourceURL ?? Bundle.module.bundleURL)
			.appending(path: "Resources", directoryHint: .isDirectory)
		var candidates = ["en"]
		if language != "en", !language.isEmpty, language.allSatisfy({ $0.isASCII && $0.isLetter }) {
			candidates.insert(language, at: 0)
		}
		var lastError: Error?
		for code in candidates {
			let file = resources.appending(path: code, directoryHint: .isDirectory)
				.appending(path: "help.txt", directoryHint: .notDirectory)
			do {
				var text = try String(contentsOf: file, encoding: .utf8)
				if text.hasSuffix("\n") {
					text.removeLast()
				}
				return text
			} catch {
				lastError = error
			}
		}
		throw lastError ?? CocoaError(.fileNoSuchFile)
	}
}

func printError(_ text: String) {
	FileHandle.standardError.write(Data((text + "\n").utf8))
}

func printOutput(_ text: String) {
	FileHandle.standardOutput.write(Data((text + "\n").utf8))
}

// MARK: The command line

// What the command line asks for.
struct Invocation {
	enum Program {
		case code(String)
		case file(String)
		case standardInput
	}

	var program: Program?
	var arguments: [String] = []
	var moduleDirectories: [String] = []
	var modules: [String] = []
	var showsVersion = false
	var showsHelp = false
}

enum UsageError: Error {
	case missingValue(String)
	case unknownOption(String)
}

// Reads the options, which all stand in front of the program. The program
// is the first argument that is not an option, or the code of `-e`, or the
// standard input after `-`; everything after it belongs to the program.
func parse(_ words: [String]) throws(UsageError) -> Invocation {
	var invocation = Invocation()
	var index = 0
	// The value of an option: what is glued to it (`-Ilib`), or the next
	// argument.
	func value(of option: String, _ word: String) throws(UsageError) -> String {
		if word.count > option.count {
			return String(word.dropFirst(option.count))
		}
		index += 1
		guard index < words.count else {
			throw .missingValue(option)
		}
		return words[index]
	}
	while index < words.count {
		let word = words[index]
		if word == "--" {
			index += 1
			if index < words.count {
				invocation.program = words[index] == "-" ? .standardInput : .file(words[index])
				index += 1
			}
			break
		}
		if word == "-" {
			invocation.program = .standardInput
			index += 1
			break
		}
		if !word.hasPrefix("-") {
			invocation.program = .file(word)
			index += 1
			break
		}
		if word == "-v" || word == "--version" {
			invocation.showsVersion = true
		} else if word == "-h" || word == "--help" {
			invocation.showsHelp = true
		} else if word.hasPrefix("-e") {
			invocation.program = .code(try value(of: "-e", word))
			index += 1
			break
		} else if word.hasPrefix("-I") {
			// Commas separate directories; an empty piece names none.
			let directories = try value(of: "-I", word).split(separator: ",").map(String.init)
			invocation.moduleDirectories.append(contentsOf: directories)
		} else if word.hasPrefix("-M") {
			invocation.modules.append(try value(of: "-M", word))
		} else {
			throw .unknownOption(word)
		}
		index += 1
	}
	if index < words.count {
		invocation.arguments = Array(words[index...])
	}
	return invocation
}

// The directory of the file of the starting state, from the value of
// `RAKUKIT_STARTUP_CACHE`. Without the variable it is one of the tool's own
// below the caches of the user; `off`, `0` or an empty value turn the file
// off; any other value names the directory, and a relative one is taken
// from the working directory, because the library passes a relative path
// by. The library makes, checks and tidies the directory and stays silent
// about it, so the tool only names it.
func startupCacheDirectory(_ setting: String?) -> String? {
	guard let setting else {
		return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
			.appending(path: "rakuswift", directoryHint: .notDirectory)
			.path(percentEncoded: false)
	}
	if setting.isEmpty || setting == "off" || setting == "0" {
		return nil
	}
	if setting.hasPrefix("/") {
		return setting
	}
	// Joined as text, not resolved: `..` after a symbolic link must mean
	// what the system makes of it.
	let workingDirectory = FileManager.default.currentDirectoryPath
	guard workingDirectory.hasPrefix("/") else {
		return nil
	}
	return workingDirectory.hasSuffix("/") ? workingDirectory + setting : workingDirectory + "/" + setting
}

// MARK: Running

// A closed pipe on the output must end the process quietly. Restoring the
// default action makes the signal do that, whatever the host process set.
signal(SIGPIPE, SIG_DFL)

let invocation: Invocation
do {
	invocation = try parse(Array(CommandLine.arguments.dropFirst()))
} catch {
	switch error {
	case .missingValue(let option):
		printError(Messages.text(.missingValue, option))
	case .unknownOption(let option):
		printError(Messages.text(.unknownOption, option))
	}
	exit(2)
}

if invocation.showsVersion {
	printOutput(Messages.text(.versionWelcome, rakuKitVersion))
	printOutput(Messages.text(.versionLanguage, rakuLanguageVersion))
	exit(0)
}
if invocation.showsHelp {
	do {
		printOutput(try Messages.help())
	} catch {
		printError(Messages.text(.startFailed, error.localizedDescription))
		exit(1)
	}
	exit(0)
}

let source: String
// What the program is told its source is called: the path exactly as it
// was given, `-e`, or `-` for the standard input.
let sourceName: String

switch invocation.program {
case .code(let code):
	source = code
	sourceName = "-e"
case .file(let path):
	sourceName = path
	var status = stat()
	if stat(path, &status) != 0 {
		let reason = String(cString: strerror(errno)).lowercased()
		printError(Messages.text(.fileNotFound, path, reason))
		exit(1)
	}
	do {
		source = try String(contentsOfFile: path, encoding: .utf8)
	} catch {
		printError(Messages.text(.fileUnreadable, path, error.localizedDescription))
		exit(1)
	}
case .standardInput:
	source = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
	sourceName = "-"
case nil:
	// Without a program the standard input is the program, unless it is
	// a terminal: an interactive session is not offered.
	if isatty(STDIN_FILENO) != 0 {
		printError(Messages.text(.noProgram))
		exit(2)
	}
	source = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
	sourceName = "-"
}

var configuration = Interpreter.Configuration()
configuration.systemAccess = .full
configuration.arguments = invocation.arguments
// The directories of `-I` first, in the order given, then those of
// `RAKULIB`, which commas separate as well.
configuration.modulePaths = invocation.moduleDirectories
if let list = ProcessInfo.processInfo.environment["RAKULIB"] {
	configuration.modulePaths.append(contentsOf: list.split(separator: ",").map(String.init))
}
configuration.preloadedModules = invocation.modules
// The program runs this tool again to run other programs: it needs the
// absolute path of the binary.
configuration.executablePath = Bundle.main.executableURL?.resolvingSymlinksInPath().path
	?? URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
configuration.startupCacheDirectory = startupCacheDirectory(ProcessInfo.processInfo.environment["RAKUKIT_STARTUP_CACHE"])

let result: Interpreter.ProgramResult
do {
	let interpreter = try Interpreter(configuration: configuration)
	result = interpreter.run(source, sourceName: sourceName)
} catch let error as RakuError {
	printError(Messages.text(.startFailed, error.message))
	exit(1)
} catch {
	printError(Messages.text(.startFailed, String(describing: error)))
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
