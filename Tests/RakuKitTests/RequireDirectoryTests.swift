// `require` of modules that are files in a directory the host named: the value,
// the listed names, a body that runs once and a module that requires another.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Modules through the API: require of a file")
struct RequireDirectoryTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (require Greeter).^name"#, "Greeter\n"),
		PrintedCase(#"require Greeter <&greet>; say greet()"#, "hello\n"),
		PrintedCase(#"require Greeter; say ::('Greeter').^name"#, "Greeter\n"),
		PrintedCase(#"my $n = 'Greeter'; require ::($n) <&greet>; say greet()"#, "hello\n"),
		// The body of the module runs once.
		PrintedCase(#"require Once; require Once; say 'done'"#, "loading\ndone\n"),
		PrintedCase(#"{ require Once }; { require Once }; say 'done'"#, "loading\ndone\n"),
		PrintedCase(#"require Outer; say ::('Outer')::('&inner-name')()"#, "hello\n"),
	]

	@Test("loading at run time from a directory", arguments: RequireDirectoryTests.cases)
	func requiring(_ testCase: PrintedCase) throws {
		let directory = try ModuleDirectory()
		try directory.write("Greeter.rakumod", "unit module Greeter;\nsub greet is export { 'hello' }\n")
		try directory.write("Once.rakumod", "unit module Once;\nsay 'loading';\n")
		try directory.write("Outer.rakumod", "unit module Outer;\nour sub inner-name {\n\trequire Greeter <&greet>;\n\tgreet()\n}\n")
		var configuration = Interpreter.Configuration()
		configuration.modulePaths = [directory.path]
		let host = try CollectedInterpreter(configuration: configuration)
		let result = host.run(testCase.source)
		#expect(result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)")
	}
}
