// Tests of how modules are found, loaded and imported by compiled programs:
// the order directories and extensions are asked in, `use lib`, the tags of
// the export trait, `need` and `import`, modules that run once, modules that
// fail, the limit on nested loading, and the names without a sigil.
//
// The disk is a table of absolute paths and texts that the compiler reads
// through `ModuleSources(readFile:)`, so no test touches a file. Every test
// compiles on a thread with a large stack: loading a module parses it inside
// the parser of the program that uses it.
//
// Expected values come from running the language where it has an opinion;
// how the directories are searched and what a missing module says is the
// compiler's own, so those rows state it.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

// MARK: Helpers

/// The paths a test's disk was asked for, in order.
final class ReadLog: @unchecked Sendable {
	var paths: [String] = []
}

/// What a run of units over a table of files came to.
struct DiskRun {
	var ended: EndedProgram
	/// The files the compiler asked to read, in order.
	var reads: [String]

	var run: ProgramRun {
		ended.run
	}
}

/// Compiles and runs units one after another in one runtime whose modules
/// come from a table of files, running the `END` blocks after each unit.
///
/// - Parameters:
///   - files: The text of each file, by absolute path.
///   - bundled: The modules shipped with the library, by name; `nil` gives
///     no such provider at all.
///   - workingDirectory: What relative directories of `use lib` are
///     resolved against.
///   - modulePaths: The directories the host names.
///   - preloaded: The modules the host has every unit import.
///   - allowsSystemAccess: Whether the program may name directories the
///     host did not.
func runOnFakeDisk(
	_ programs: [String],
	files: [String: String],
	bundled: [String: String]? = nil,
	workingDirectory: String = "/work",
	modulePaths: [String] = [],
	preloaded: [String] = [],
	allowsSystemAccess: Bool = true,
	_ mode: HeapMode = .plain
) throws -> DiskRun {
	try onLargeStack {
		let recorder = CallRecorder()
		var runtime = try makeCompilerRuntime(mode, recorder: recorder)
		runtime.host.workingDirectory = workingDirectory
		runtime.host.modulePaths = modulePaths
		runtime.host.preloadedModules = preloaded
		runtime.host.allowsSystemAccess = allowsSystemAccess
		let sink = ErrorTextSink()
		runtime.outputHandler = { channel, text in
			if channel == .standardError {
				sink.text += text
			}
		}
		let log = ReadLog()
		let provider: ModuleProvider? = bundled.map { table in
			{ moduleName in table[moduleName].map { ModuleSource(text: $0, name: moduleName + ".rakumod") } }
		}
		let sources = ModuleSources(
			bundled: provider,
			readFile: { path in
				log.paths.append(path)
				return files[path]
			})
		var outcomes: [UnitOutcome] = []
		var exited: [Bool] = []
		var status: Int?
		for program in programs {
			runtime.exitStatus = nil
			let outcome: UnitOutcome
			var ended = false
			do {
				let unit = try Compiler.compile(program, in: &runtime, sources: sources)
				do throws(Raise) {
					let result = try runtime.call(.object(unit.code))
					outcome = .value(ShownValue(of: result, &runtime))
				} catch {
					if runtime.takeExit() {
						ended = true
						outcome = .value(.nilValue)
					} else {
						let fault = runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded")
						outcome = .fault(fault)
					}
				}
			} catch let failure as ParseFailure {
				outcome = .failure(failure)
			} catch {
				outcome = .unexpected(String(describing: error))
			}
			runtime.runEndPhasers()
			outcomes.append(outcome)
			exited.append(ended)
			status = runtime.exitStatus
		}
		let run = ProgramRun(outcomes: outcomes, says: recorder.says, probes: recorder.probes)
		return DiskRun(ended: EndedProgram(run: run, exited: exited, status: status, errorText: sink.text), reads: log.paths)
	}
}

/// The compile error of one unit of a run, `nil` when it compiled.
private func compileError(_ run: ProgramRun, _ index: Int) -> ParseFailure? {
	if case .failure(let failure) = run.outcomes[index] {
		return failure
	}
	return nil
}

// MARK: Modules used in several suites

private enum Library {
	/// A module that exports under several tags and keeps names to itself.
	static let tags = """
		unit module Tags;
		say 'Tags mainline';
		sub d1 is export { 'd1' }
		sub d2 is export(:DEFAULT, :other) { 'd2' }
		sub m1 is export(:MANDATORY) { 'm1' }
		sub o1 is export(:other) { 'o1' }
		sub priv { 'priv' }
		our sub ours { 'ours' }
		our $plain = 'plain';
		our $var is export = 'var';
		constant CONST is export = 7;
		"""

	/// A module whose variable outlives the programs that use it.
	static let counter = """
		unit module Counter;
		my $count = 0;
		sub bump is export { $count++; $count }
		"""

	static let files = [
		"/lib/Tags.rakumod": tags,
		"/lib/Counter.rakumod": counter,
	]
}

// MARK: Importing

@Suite("Modules: what a use statement brings in")
struct ModuleImportTests {
	@Test("a routine marked for export is visible after use, one that is not marked is not", arguments: HeapMode.allCases)
	func exportedAndPrivate(_ mode: HeapMode) throws {
		let shown = try runOnFakeDisk(["use Tags; d1()"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(shown.run.value == "d1", "\(shown.run.summary)")
		let hidden = try runOnFakeDisk(["use Tags; priv()"], files: Library.files, modulePaths: ["/lib"], mode)
		let failure = try #require(hidden.run.failure, "\(hidden.run.summary)")
		#expect(failure.primary.typeName == "X::Undeclared::Symbols")
	}

	@Test("an import stays in the block that holds the statement", arguments: HeapMode.allCases)
	func lexical(_ mode: HeapMode) throws {
		let inside = try runOnFakeDisk(["{ use Tags; d1() }"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(inside.run.value == "d1", "\(inside.run.summary)")
		let outside = try runOnFakeDisk(["{ use Tags; d1() };\nd1()"], files: Library.files, modulePaths: ["/lib"], mode)
		let failure = try #require(outside.run.failure, "\(outside.run.summary)")
		#expect(failure.primary.typeName == "X::Undeclared::Symbols")
	}

	@Test("without tags the default and the mandatory exports come in, and no others", arguments: HeapMode.allCases)
	func defaultTags(_ mode: HeapMode) throws {
		let both = try runOnFakeDisk(["use Tags; d1() ~ d2() ~ m1()"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(both.run.value == "d1d2m1", "\(both.run.summary)")
		let other = try runOnFakeDisk(["use Tags; o1()"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(other.run.failure?.primary.typeName == "X::Undeclared::Symbols", "\(other.run.summary)")
	}

	@Test("a tag brings what is marked with it, the mandatory exports, and not the default ones", arguments: HeapMode.allCases)
	func namedTag(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(["use Tags :other; o1() ~ d2() ~ m1()"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(result.run.value == "o1d2m1", "\(result.run.summary)")
		let notDefault = try runOnFakeDisk(["use Tags :other; d1()"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(notDefault.run.failure?.primary.typeName == "X::Undeclared::Symbols", "\(notDefault.run.summary)")
	}

	@Test("the tag ALL brings every export", arguments: HeapMode.allCases)
	func allTag(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(["use Tags :ALL; o1() ~ d1() ~ m1()"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(result.run.value == "o1d1m1", "\(result.run.summary)")
	}

	@Test("the tag DEFAULT named on its own is what no tag gives", arguments: HeapMode.allCases)
	func defaultNamed(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(["use Tags :DEFAULT; d1() ~ m1()"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(result.run.value == "d1m1", "\(result.run.summary)")
		let other = try runOnFakeDisk(["use Tags :DEFAULT; o1()"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(other.run.failure?.primary.typeName == "X::Undeclared::Symbols", "\(other.run.summary)")
	}

	@Test("the tag MANDATORY alone brings the mandatory exports", arguments: HeapMode.allCases)
	func mandatoryNamed(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(["use Tags :MANDATORY; m1()"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(result.run.value == "m1", "\(result.run.summary)")
		let other = try runOnFakeDisk(["use Tags :MANDATORY; d1()"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(other.run.failure?.primary.typeName == "X::Undeclared::Symbols", "\(other.run.summary)")
	}

	@Test("a tag the module does not export is an error with the module and the tag", arguments: HeapMode.allCases)
	func unknownTag(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(["use Tags :nonesuch"], files: Library.files, modulePaths: ["/lib"], mode)
		let failure = try #require(result.run.failure, "\(result.run.summary)")
		#expect(failure.primary.typeName == "X::Import::NoSuchTag")
		#expect(failure.primary.message == "Error while importing from 'Tags': no such tag 'nonesuch'")
		let fields = failure.primary.fields
		#expect(fields.first { $0.name == "source-package" }?.value == .string("Tags"))
		#expect(fields.first { $0.name == "tag" }?.value == .string("nonesuch"))
	}

	@Test("an exported variable and an exported constant are names of the importing scope", arguments: HeapMode.allCases)
	func variableAndConstant(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(["use Tags; $var ~ CONST"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(result.run.value == "var7", "\(result.run.summary)")
	}

	@Test("a closure of the program can capture an imported variable and an imported constant", arguments: HeapMode.allCases)
	func closureCapturesImports(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(["use Tags; my $f = { $var ~ CONST }; $f()"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(result.run.value == "var7", "\(result.run.summary)")
	}

	@Test("the candidates of an exported multi are all imported", arguments: HeapMode.allCases)
	func multiCandidates(_ mode: HeapMode) throws {
		let files = [
			"/lib/Pick.rakumod": """
				unit module Pick;
				multi sub pick(Int $a) is export { 'int' }
				multi sub pick(Str $a) is export { 'str' }
				"""
		]
		let result = try runOnFakeDisk(["use Pick; pick(1) ~ pick('a')"], files: files, modulePaths: ["/lib"], mode)
		#expect(result.run.value == "intstr", "\(result.run.summary)")
	}

	@Test("an exported class is known after use", arguments: HeapMode.allCases)
	func exportedClass(_ mode: HeapMode) throws {
		let files = [
			"/lib/Kind.rakumod": """
				unit module Kind;
				class K is export { method m { 'k' } }
				"""
		]
		let result = try runOnFakeDisk(["use Kind; K.m"], files: files, modulePaths: ["/lib"], mode)
		#expect(result.run.value == "k", "\(result.run.summary)")
	}

	@Test("an exported role is known after use and can be added to a class", arguments: HeapMode.allCases)
	func exportedRole(_ mode: HeapMode) throws {
		let files = [
			"/lib/Kind.rakumod": """
				unit module Kind;
				role Greeter is export { method hi { 'hi' } }
				role Hidden { method hi { 'hidden' } }
				"""
		]
		let result = try runOnFakeDisk(["use Kind; class C does Greeter { }; C.hi"], files: files, modulePaths: ["/lib"], mode)
		#expect(result.run.value == "hi", "\(result.run.summary)")
		let hidden = try runOnFakeDisk(["use Kind; class C does Hidden { }; C.hi"], files: files, modulePaths: ["/lib"], mode)
		#expect(hidden.run.failure != nil, "\(hidden.run.summary)")
	}

	@Test("a role of several variants is exported once, under the tags of all of them", arguments: HeapMode.allCases)
	func exportedRoleVariants(_ mode: HeapMode) throws {
		let files = [
			"/lib/Pair.rakumod": """
				unit module Pair;
				role R[::T] is export(:one) { method which { 'one' } }
				role R[::T, ::U] is export(:two) { method which { 'two' } }
				"""
		]
		let one = try runOnFakeDisk(["use Pair :one; class C does R[Int] { }; C.which"], files: files, modulePaths: ["/lib"], mode)
		#expect(one.run.value == "one", "\(one.run.summary)")
		let two = try runOnFakeDisk(["use Pair :two; class D does R[Int, Str] { }; D.which"], files: files, modulePaths: ["/lib"], mode)
		#expect(two.run.value == "two", "\(two.run.summary)")
		// The tags of both variants bring the same type, so either variant can be added
		let both = try runOnFakeDisk(["use Pair :two; class E does R[Int] { }; E.which"], files: files, modulePaths: ["/lib"], mode)
		#expect(both.run.value == "one", "\(both.run.summary)")
		let neither = try runOnFakeDisk(["use Pair; class F does R[Int] { }; F.which"], files: files, modulePaths: ["/lib"], mode)
		#expect(neither.run.failure != nil || neither.run.fault != nil, "\(neither.run.summary)")
	}

	@Test("an exported subset is known after use, with its condition", arguments: HeapMode.allCases)
	func exportedSubset(_ mode: HeapMode) throws {
		let files = [
			"/lib/Small.rakumod": """
				unit module Small;
				subset Tiny of Int is export where { $_ < 10 }
				subset Hidden of Int where { $_ > 0 }
				"""
		]
		let accepted = try runOnFakeDisk(["use Small; sub f(Tiny $x) { 'ok' }; f(3)"], files: files, modulePaths: ["/lib"], mode)
		#expect(accepted.run.value == "ok", "\(accepted.run.summary)")
		let variable = try runOnFakeDisk(["use Small; my Tiny $v = 5; $v"], files: files, modulePaths: ["/lib"], mode)
		#expect(variable.run.value == 5, "\(variable.run.summary)")
		let refused = try runOnFakeDisk(["use Small; sub f(Tiny $x) { 'ok' }; f(30)"], files: files, modulePaths: ["/lib"], mode)
		#expect(refused.run.fault != nil, "\(refused.run.summary)")
		let hidden = try runOnFakeDisk(["use Small; sub f(Hidden $x) { 'ok' }; 1"], files: files, modulePaths: ["/lib"], mode)
		#expect(hidden.run.failure != nil, "\(hidden.run.summary)")
	}

	@Test("a routine of the program with the name of an imported one is a redeclaration", arguments: HeapMode.allCases)
	func redeclaration(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(["use Tags; sub d1 { 2 }"], files: Library.files, modulePaths: ["/lib"], mode)
		let failure = try #require(result.run.failure, "\(result.run.summary)")
		#expect(failure.primary.typeName == "X::Redeclaration", "\(result.run.summary)")
	}

	@Test("a module that computes its exports with a routine is not yet implemented", arguments: HeapMode.allCases)
	func exportRoutine(_ mode: HeapMode) throws {
		let files = ["/lib/Computed.rakumod": "sub EXPORT { 1 }\nunit module Computed;"]
		let result = try runOnFakeDisk(["use Computed"], files: files, modulePaths: ["/lib"], mode)
		#expect(result.run.failure?.primary.typeName == "X::NYI", "\(result.run.summary)")
	}
}

@Suite("Modules: need and import")
struct ModuleNeedTests {
	@Test("need loads the module and imports nothing", arguments: HeapMode.allCases)
	func needImportsNothing(_ mode: HeapMode) throws {
		let loaded = try runOnFakeDisk(["need Tags; 1"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(loaded.run.value == 1, "\(loaded.run.summary)")
		#expect(loaded.run.says == [["Tags mainline"]])
		let used = try runOnFakeDisk(["need Tags; d1()"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(used.run.failure?.primary.typeName == "X::Undeclared::Symbols", "\(used.run.summary)")
	}

	@Test("after need, an our routine and an our variable are reached by their qualified names", arguments: HeapMode.allCases)
	func qualifiedAccess(_ mode: HeapMode) throws {
		let routine = try runOnFakeDisk(["need Tags; Tags::ours()"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(routine.run.value == "ours", "\(routine.run.summary)")
		let variable = try runOnFakeDisk(["need Tags; $Tags::plain"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(variable.run.value == "plain", "\(variable.run.summary)")
		let exported = try runOnFakeDisk(["need Tags; $Tags::var"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(exported.run.value == "var", "\(exported.run.summary)")
	}

	@Test("a routine that is not an our routine has no qualified name", arguments: HeapMode.allCases)
	func privateRoutine(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(["need Tags; Tags::priv()"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(result.run.value == nil, "\(result.run.summary)")
		#expect(result.run.failure != nil || result.run.fault != nil, "\(result.run.summary)")
	}

	@Test("import after need takes the names, with the same tags as use", arguments: HeapMode.allCases)
	func importAfterNeed(_ mode: HeapMode) throws {
		let plain = try runOnFakeDisk(["need Tags; import Tags; d1() ~ m1()"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(plain.run.value == "d1m1", "\(plain.run.summary)")
		let tagged = try runOnFakeDisk(["need Tags; import Tags :other; o1()"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(tagged.run.value == "o1", "\(tagged.run.summary)")
	}

	@Test("import of a module nothing loaded says so", arguments: HeapMode.allCases)
	func importWithoutLoading(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(["import Tags"], files: Library.files, modulePaths: ["/lib"], mode)
		let failure = try #require(result.run.failure, "\(result.run.summary)")
		#expect(failure.primary.message == "Could not find module Tags to import symbols from")
	}

	@Test("an unknown tag of import is an error as it is for use", arguments: HeapMode.allCases)
	func importUnknownTag(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(["need Tags; import Tags :nonesuch"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(result.run.failure?.primary.typeName == "X::Import::NoSuchTag", "\(result.run.summary)")
	}
}

// MARK: Running once, and failing

@Suite("Modules: the code of a module runs once")
struct ModuleRunsOnceTests {
	@Test("every use of a module after the first leaves it alone, in blocks and in other units", arguments: HeapMode.allCases)
	func runsOnce(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(
			["use Tags", "use Tags; { use Tags; 1 }", "need Tags; 2"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(result.run.says == [["Tags mainline"]], "\(result.run.summary)")
		#expect(result.run.value == 2, "\(result.run.summary)")
	}

	@Test("a module used by two modules runs once, and before both", arguments: HeapMode.allCases)
	func sharedDependency(_ mode: HeapMode) throws {
		var files = Library.files
		files["/lib/Left.rakumod"] = "unit module Left;\nuse Tags;\nsay 'Left';"
		files["/lib/Right.rakumod"] = "unit module Right;\nuse Tags;\nsay 'Right';"
		let result = try runOnFakeDisk(["use Left; use Right; 1"], files: files, modulePaths: ["/lib"], mode)
		#expect(result.run.says == [["Tags mainline"], ["Left"], ["Right"]], "\(result.run.summary)")
	}

	@Test("the variables of a module are shared by every unit that uses it", arguments: HeapMode.allCases)
	func sharedState(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(
			["use Counter; bump()", "use Counter; bump()", "use Counter; bump()"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(result.run.value == 3, "\(result.run.summary)")
	}

	@Test("two modules that use a third one see the same variables of it", arguments: HeapMode.allCases)
	func sharedStateThroughModules(_ mode: HeapMode) throws {
		var files = Library.files
		files["/lib/A.rakumod"] = "unit module A;\nuse Counter;\nsub a is export { bump() }"
		files["/lib/B.rakumod"] = "unit module B;\nuse Counter;\nsub b is export { bump() }"
		let result = try runOnFakeDisk(["use A; use B; a() ~ b()"], files: files, modulePaths: ["/lib"], mode)
		#expect(result.run.value == "12", "\(result.run.summary)")
	}

	@Test("a module that was loaded and a module that is only needed run their END blocks at the end of each program", arguments: HeapMode.allCases)
	func endInEveryProgram(_ mode: HeapMode) throws {
		let files = ["/lib/Ender.rakumod": "unit module Ender;\nEND { say 'module end' }"]
		let result = try runOnFakeDisk(["use Ender", "use Ender", "need Ender", "1"], files: files, modulePaths: ["/lib"], mode)
		#expect(result.run.says == [["module end"], ["module end"], ["module end"]], "\(result.run.summary)")
	}

	@Test("the END block of a module runs after those of the program, and the one of its dependency after it", arguments: HeapMode.allCases)
	func endOrder(_ mode: HeapMode) throws {
		let files = [
			"/lib/Ender.rakumod": "unit module Ender;\nEND { say 'inner end' }",
			"/lib/Outer.rakumod": "unit module Outer;\nuse Ender;\nEND { say 'outer end' }",
		]
		let result = try runOnFakeDisk(["use Outer; END { say 'program end' }"], files: files, modulePaths: ["/lib"], mode)
		#expect(result.run.says == [["program end"], ["outer end"], ["inner end"]], "\(result.run.summary)")
	}

	@Test("a program that does not use the module does not run its END block", arguments: HeapMode.allCases)
	func endNotArmed(_ mode: HeapMode) throws {
		let files = ["/lib/Ender.rakumod": "unit module Ender;\nEND { say 'module end' }"]
		let result = try runOnFakeDisk(["use Ender", "say 'other'"], files: files, modulePaths: ["/lib"], mode)
		#expect(result.run.says == [["module end"], ["other"]], "\(result.run.summary)")
	}
}

@Suite("Modules: failures")
struct ModuleFailureTests {
	@Test("a module that does not compile fails every program that uses it, with the report of the module", arguments: HeapMode.allCases)
	func brokenAgain(_ mode: HeapMode) throws {
		let files = ["/lib/Broken.rakumod": "unit module Broken;\nmy $x = ;"]
		let result = try runOnFakeDisk(["use Broken", "use Broken"], files: files, modulePaths: ["/lib"], mode)
		let first = try #require(compileError(result.run, 0))
		let second = try #require(compileError(result.run, 1))
		#expect(first.primary.typeName == "X::Comp::AdHoc")
		#expect(second.primary.typeName == "X::Comp::AdHoc")
		#expect(second.primary.message == first.primary.message)
		#expect(first.primary.message.contains("Error while compiling"), "\(first.primary.message)")
		#expect(first.primary.message.contains("/lib/Broken.rakumod"), "\(first.primary.message)")
	}

	@Test("a module that dies in its code fails the next program too, and does not give half of itself", arguments: HeapMode.allCases)
	func diesAgain(_ mode: HeapMode) throws {
		let files = ["/lib/Dies.rakumod": "unit module Dies;\nsub early is export { 'early' }\ndie 'in module';"]
		let result = try runOnFakeDisk(["use Dies", "use Dies; early()"], files: files, modulePaths: ["/lib"], mode)
		let first = try #require(compileError(result.run, 0))
		let second = try #require(compileError(result.run, 1))
		#expect(first.primary.message.contains("in module"), "\(first.primary.message)")
		#expect(second.primary.message == first.primary.message)
	}

	@Test("a module that is nowhere is an unsatisfied dependency that lists where it was looked for", arguments: HeapMode.allCases)
	func listsDirectories(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(["use Missing"], files: [:], modulePaths: ["/p", "/q"], mode)
		let failure = try #require(result.run.failure, "\(result.run.summary)")
		#expect(failure.primary.typeName == "X::CompUnit::UnsatisfiedDependency")
		#expect(failure.primary.message == "Could not find Missing in:\n    /p\n    /q")
	}

	@Test("the modules shipped with the library are the last place on the list", arguments: HeapMode.allCases)
	func listsBundledPlace(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(["use Missing"], files: [:], bundled: [:], modulePaths: ["/p"], mode)
		let failure = try #require(result.run.failure, "\(result.run.summary)")
		#expect(failure.primary.message == "Could not find Missing in:\n    /p\n    \(ModuleSources.bundledPlace)")
	}

	@Test("a module that uses itself, and two that use each other, are a circle", arguments: HeapMode.allCases)
	func circle(_ mode: HeapMode) throws {
		let files = [
			"/lib/Self.rakumod": "unit module Self;\nuse Self;",
			"/lib/CircleA.rakumod": "unit module CircleA;\nuse CircleB;",
			"/lib/CircleB.rakumod": "unit module CircleB;\nuse CircleA;",
		]
		let own = try runOnFakeDisk(["use Self"], files: files, modulePaths: ["/lib"], mode)
		let ownFailure = try #require(own.run.failure, "\(own.run.summary)")
		#expect(ownFailure.primary.message.contains("Circular module loading detected"), "\(ownFailure.primary.message)")
		let pair = try runOnFakeDisk(["use CircleA"], files: files, modulePaths: ["/lib"], mode)
		let pairFailure = try #require(pair.run.failure, "\(pair.run.summary)")
		#expect(pairFailure.primary.message.contains("Circular module loading detected"), "\(pairFailure.primary.message)")
	}

	@Test("a module that ends the program while it loads ends the program before its first statement")
	func exitInModule() throws {
		let files = ["/lib/Quits.rakumod": "unit module Quits;\nexit(3);"]
		let result = try runOnFakeDisk(["say 'never'; use Quits; say 'not reached'"], files: files, modulePaths: ["/lib"])
		#expect(result.run.says.isEmpty, "\(result.run.summary)")
		#expect(result.ended.status == 3)
	}
}

@Suite("Modules: the limit on nested loading")
struct ModuleDepthTests {
	/// Modules `Chain0` to `Chain<count - 1>`, each using the next; the last says its name.
	private static func chain(_ count: Int) -> [String: String] {
		var files: [String: String] = [:]
		for index in 0..<count {
			var text = "unit module Chain\(index);\n"
			if index + 1 < count {
				text += "use Chain\(index + 1);\n"
			}
			text += "say 'Chain\(index)';"
			files["/lib/Chain\(index).rakumod"] = text
		}
		return files
	}

	@Test("a chain of thirty modules loads, the innermost running first")
	func thirty() throws {
		let result = try runOnFakeDisk(["use Chain0; 1"], files: Self.chain(30), modulePaths: ["/lib"])
		#expect(result.run.value == 1, "\(result.run.summary)")
		let expected = (0..<30).reversed().map { [ShownValue.text("Chain\($0)")] }
		#expect(result.run.says == expected, "\(result.run.summary)")
	}

	@Test("a chain longer than the limit is an error, not a crash")
	func tooLong() throws {
		let result = try runOnFakeDisk(["use Chain0; 1"], files: Self.chain(Runtime.maximumModuleDepth + 8), modulePaths: ["/lib"])
		let failure = try #require(result.run.failure, "\(result.run.summary)")
		#expect(failure.primary.message.contains("More than \(Runtime.maximumModuleDepth) modules"), "\(failure.primary.message)")
	}

	@Test("the limit is sixty-four")
	func limitValue() {
		#expect(Runtime.maximumModuleDepth == 64)
	}
}

// MARK: Where modules are looked for

@Suite("Modules: directories, extensions and use lib")
struct ModuleSearchTests {
	/// The module `Foo::Bar` in several forms, each saying which file it came from.
	private static func module(_ extensionName: String) -> String {
		"unit module Foo::Bar;\nsub which is export { '\(extensionName)' }"
	}

	@Test("the extensions are tried in the order rakumod, pm6, pm")
	func extensionOrder() throws {
		let all = [
			"/d/Foo/Bar.pm": Self.module("pm"),
			"/d/Foo/Bar.pm6": Self.module("pm6"),
			"/d/Foo/Bar.rakumod": Self.module("rakumod"),
		]
		let first = try runOnFakeDisk(["use Foo::Bar; which()"], files: all, modulePaths: ["/d"])
		#expect(first.run.value == "rakumod", "\(first.run.summary)")
		var withoutFirst = all
		withoutFirst["/d/Foo/Bar.rakumod"] = nil
		let second = try runOnFakeDisk(["use Foo::Bar; which()"], files: withoutFirst, modulePaths: ["/d"])
		#expect(second.run.value == "pm6", "\(second.run.summary)")
		withoutFirst["/d/Foo/Bar.pm6"] = nil
		let third = try runOnFakeDisk(["use Foo::Bar; which()"], files: withoutFirst, modulePaths: ["/d"])
		#expect(third.run.value == "pm", "\(third.run.summary)")
	}

	@Test("the parts of a name are directories, and the files are asked for in a fixed order")
	func askedPaths() throws {
		let files = ["/d/Foo/Bar.pm6": Self.module("pm6")]
		let result = try runOnFakeDisk(["use Foo::Bar; which()"], files: files, modulePaths: ["/d"])
		#expect(result.run.value == "pm6", "\(result.run.summary)")
		#expect(result.reads == ["/d/META6.json", "/d/Foo/Bar.rakumod", "/d/Foo/Bar.pm6"], "\(result.reads)")
	}

	@Test("a module that is loaded is not read again")
	func readOnce() throws {
		let files = ["/d/Foo/Bar.rakumod": Self.module("rakumod")]
		let once = try runOnFakeDisk(["use Foo::Bar"], files: files, modulePaths: ["/d"])
		let twice = try runOnFakeDisk(["use Foo::Bar", "use Foo::Bar; { use Foo::Bar }"], files: files, modulePaths: ["/d"])
		#expect(once.reads == twice.reads)
	}

	@Test("the directories are asked in the order they are given")
	func hostDirectoryOrder() throws {
		let files = ["/one/M.rakumod": "unit module M;\nsub origin is export { 'one' }", "/two/M.rakumod": "unit module M;\nsub origin is export { 'two' }"]
		let result = try runOnFakeDisk(["use M; origin()"], files: files, modulePaths: ["/two", "/one"])
		#expect(result.run.value == "two", "\(result.run.summary)")
	}

	@Test("the modules shipped with the library come after every directory")
	func bundledLast() throws {
		let bundled = ["M": "unit module M;\nsub origin is export { 'bundled' }"]
		let found = try runOnFakeDisk(["use M; origin()"], files: [:], bundled: bundled)
		#expect(found.run.value == "bundled", "\(found.run.summary)")
		let shadowed = try runOnFakeDisk(
			["use M; origin()"], files: ["/d/M.rakumod": "unit module M;\nsub origin is export { 'file' }"], bundled: bundled,
			modulePaths: ["/d"])
		#expect(shadowed.run.value == "file", "\(shadowed.run.summary)")
	}

	@Test("a directory with a description of its modules gives the file the description names")
	func description() throws {
		let files = [
			"/pkg/META6.json": #"{ "provides": { "Helper": "lib/Helper.rakumod", "Other": "lib/Other.rakumod" } }"#,
			"/pkg/lib/Helper.rakumod": "unit module Helper;\nsub help is export { 'help' }",
		]
		let result = try runOnFakeDisk(["use Helper; help()"], files: files, modulePaths: ["/pkg"])
		#expect(result.run.value == "help", "\(result.run.summary)")
	}

	@Test("a description that names a file outside of its directory is not followed")
	func descriptionStaysInside() throws {
		let files = [
			"/pkg/META6.json": #"{ "provides": { "Helper": "../elsewhere/Helper.rakumod" } }"#,
			"/elsewhere/Helper.rakumod": "unit module Helper;\nsub help is export { 'help' }",
		]
		let result = try runOnFakeDisk(["use Helper; help()"], files: files, modulePaths: ["/pkg"])
		// The entry is an error of its own, like an entry for a file that is
		// not there; the file outside the directory is never read.
		#expect(result.run.failure?.primary.typeName == "X::Comp::AdHoc", "\(result.run.summary)")
		#expect(result.run.failure?.primary.message.contains("Could not open") == true, "\(result.run.summary)")
		#expect(result.reads.contains("/elsewhere/Helper.rakumod") == false, "\(result.reads)")
	}

	@Test("a description that names a file which is not there is an error of that name")
	func descriptionNamesMissingFile() throws {
		let files = [
			"/pkg/META6.json": #"{ "provides": { "Helper": "lib/Helper.rakumod" } }"#,
			"/pkg/Helper.rakumod": "unit module Helper;\nsub help is export { 'help' }",
		]
		let result = try runOnFakeDisk(["use Helper; help()"], files: files, modulePaths: ["/pkg"])
		#expect(result.run.failure?.primary.typeName == "X::Comp::AdHoc", "\(result.run.summary)")
		#expect(result.run.failure?.primary.message.contains("Could not open /pkg/lib/Helper.rakumod") == true, "\(result.run.summary)")
	}

	@Test("use lib puts a directory in front of the directories of the host")
	func useLibInFront() throws {
		let files = [
			"/host/M.rakumod": "unit module M;\nsub origin is export { 'host' }",
			"/a/M.rakumod": "unit module M;\nsub origin is export { 'a' }",
		]
		let before = try runOnFakeDisk(["use M; origin()"], files: files, modulePaths: ["/host"])
		#expect(before.run.value == "host", "\(before.run.summary)")
		let after = try runOnFakeDisk(["use lib '/a'; use M; origin()"], files: files, modulePaths: ["/host"])
		#expect(after.run.value == "a", "\(after.run.summary)")
	}

	@Test("the last use lib is asked first, and so is the last directory of a list")
	func useLibOrder() throws {
		let files = [
			"/a/M.rakumod": "unit module M;\nsub origin is export { 'a' }",
			"/b/M.rakumod": "unit module M;\nsub origin is export { 'b' }",
		]
		let twice = try runOnFakeDisk(["use lib '/a'; use lib '/b'; use M; origin()"], files: files)
		#expect(twice.run.value == "b", "\(twice.run.summary)")
		let list = try runOnFakeDisk(["use lib '/a', '/b'; use M; origin()"], files: files)
		#expect(list.run.value == "b", "\(list.run.summary)")
		let reversed = try runOnFakeDisk(["use lib '/b'; use lib '/a'; use M; origin()"], files: files)
		#expect(reversed.run.value == "a", "\(reversed.run.summary)")
	}

	@Test("a directory named again moves to the front and is listed once")
	func useLibRepeated() throws {
		let files = [
			"/a/M.rakumod": "unit module M;\nsub origin is export { 'a' }",
			"/b/M.rakumod": "unit module M;\nsub origin is export { 'b' }",
		]
		let result = try runOnFakeDisk(["use lib '/a'; use lib '/b'; use lib '/a'; use M; origin()"], files: files)
		#expect(result.run.value == "a", "\(result.run.summary)")
		#expect(result.reads == ["/a/META6.json", "/a/M.rakumod"], "\(result.reads)")
	}

	@Test("a relative directory is resolved against the working directory")
	func useLibRelative() throws {
		let files = ["/work/sub/M.rakumod": "unit module M;\nsub origin is export { 'sub' }"]
		let result = try runOnFakeDisk(["use lib 'sub'; use M; origin()"], files: files)
		#expect(result.run.value == "sub", "\(result.run.summary)")
		let elsewhere = try runOnFakeDisk(["use lib 'sub'; use M; origin()"], files: files, workingDirectory: "/other")
		#expect(elsewhere.run.failure?.primary.typeName == "X::CompUnit::UnsatisfiedDependency", "\(elsewhere.run.summary)")
	}

	@Test("the directory is an expression computed while the unit is read")
	func useLibExpression() throws {
		let files = ["/x/lib/M.rakumod": "unit module M;\nsub origin is export { 'computed' }"]
		let result = try runOnFakeDisk(["use lib '/x' ~ '/lib'; use M; origin()"], files: files)
		#expect(result.run.value == "computed", "\(result.run.summary)")
	}

	@Test("use lib inside a block is not lexical")
	func useLibNotLexical() throws {
		let files = ["/a/M.rakumod": "unit module M;\nsub origin is export { 'a' }"]
		let result = try runOnFakeDisk(["{ use lib '/a' }; use M; origin()"], files: files)
		#expect(result.run.value == "a", "\(result.run.summary)")
	}

	@Test("use lib in a module counts for the modules loaded after it")
	func useLibInModule() throws {
		let files = [
			"/lib/First.rakumod": "unit module First;\nuse lib '/more';",
			"/more/Second.rakumod": "unit module Second;\nsub second is export { 'second' }",
		]
		let result = try runOnFakeDisk(["use First; use Second; second()"], files: files, modulePaths: ["/lib"])
		#expect(result.run.value == "second", "\(result.run.summary)")
	}

	@Test("an empty directory is an error of its own")
	func useLibEmpty() throws {
		let result = try runOnFakeDisk(["use lib ''"], files: [:])
		let failure = try #require(result.run.failure, "\(result.run.summary)")
		#expect(failure.primary.typeName == "X::LibEmpty")
		#expect(failure.primary.message.hasPrefix("Repository specification can not be an empty string."))
	}

	@Test("no lib is not an option")
	func noLib() throws {
		let result = try runOnFakeDisk(["no lib '/a'"], files: [:])
		let failure = try #require(result.run.failure, "\(result.run.summary)")
		#expect(failure.primary.message == "'no lib' is not an option.")
	}

	@Test("use lib without anything after it is the error of the parser")
	func useLibNone() throws {
		let result = try runOnFakeDisk(["use lib;"], files: [:])
		#expect(result.run.failure?.primary.typeName == "X::LibNone", "\(result.run.summary)")
	}
}

@Suite("Modules: what a program that may not reach the system can name")
struct ModuleAccessTests {
	private static let files = [
		"/host/M.rakumod": "unit module M;\nsub origin is export { 'host' }",
		"/host/sub/N.rakumod": "unit module N;\nsub below is export { 'below' }",
		"/outside/O.rakumod": "unit module O;\nsub outside is export { 'outside' }",
	]

	@Test("the modules of the directories the host named are read", arguments: HeapMode.allCases)
	func hostPathsAreRead(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(
			["use M; origin()"], files: Self.files, modulePaths: ["/host"], allowsSystemAccess: false, mode)
		#expect(result.run.value == "host", "\(result.run.summary)")
	}

	@Test("use lib may name a directory of the host or one below it", arguments: HeapMode.allCases)
	func useLibInsideHostPaths(_ mode: HeapMode) throws {
		let below = try runOnFakeDisk(
			["use lib '/host/sub'; use N; below()"], files: Self.files, modulePaths: ["/host"], allowsSystemAccess: false, mode)
		#expect(below.run.value == "below", "\(below.run.summary)")
		let same = try runOnFakeDisk(
			["use lib '/host'; use M; origin()"], files: Self.files, modulePaths: ["/host"], allowsSystemAccess: false, mode)
		#expect(same.run.value == "host", "\(same.run.summary)")
	}

	@Test("use lib with a directory outside of them is denied", arguments: HeapMode.allCases)
	func useLibOutside(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(
			["use lib '/outside'; use O; outside()"], files: Self.files, modulePaths: ["/host"], allowsSystemAccess: false, mode)
		let failure = try #require(result.run.failure, "\(result.run.summary)")
		#expect(failure.primary.typeName == "X::RakuKit::Denied", "\(result.run.summary)")
		#expect(result.reads.contains { $0.hasPrefix("/outside") } == false, "\(result.reads)")
	}

	@Test("a directory that only starts like one of the host is outside of it", arguments: HeapMode.allCases)
	func useLibLookalike(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(
			["use lib '/host-other'; 1"], files: Self.files, modulePaths: ["/host"], allowsSystemAccess: false, mode)
		#expect(result.run.failure?.primary.typeName == "X::RakuKit::Denied", "\(result.run.summary)")
	}

	@Test("a program that may reach the system names any directory", arguments: HeapMode.allCases)
	func fullAccess(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(
			["use lib '/outside'; use O; outside()"], files: Self.files, modulePaths: ["/host"], allowsSystemAccess: true, mode)
		#expect(result.run.value == "outside", "\(result.run.summary)")
	}
}

@Suite("Modules: pragmas and modules the host loads first")
struct ModulePragmaTests {
	@Test("the pragmas that change nothing here are accepted", arguments: [
		"use strict; 5", "use MONKEY-GUTS; 5", "use MONKEY-TYPING; 5", "use worries; 5", "no strict; 5",
	])
	func accepted(code: String) throws {
		let result = try runOnFakeDisk([code], files: [:])
		#expect(result.run.value == 5, "\(code): \(result.run.summary)")
	}

	@Test("use nqp is not yet implemented")
	func nqp() throws {
		let result = try runOnFakeDisk(["use nqp"], files: [:])
		#expect(result.run.failure?.primary.typeName == "X::NYI", "\(result.run.summary)")
	}

	@Test("no with a module that is no pragma is not yet implemented", arguments: HeapMode.allCases)
	func noModule(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(["no Tags"], files: Library.files, modulePaths: ["/lib"], mode)
		#expect(result.run.failure?.primary.typeName == "X::NYI", "\(result.run.summary)")
	}

	@Test("a module the host loads first is imported into every unit without a use statement", arguments: HeapMode.allCases)
	func preloaded(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(
			["d1() ~ m1()", "d1()"], files: Library.files, modulePaths: ["/lib"], preloaded: ["Tags"], mode)
		#expect(result.run.says == [["Tags mainline"]], "\(result.run.summary)")
		#expect(result.run.value == "d1", "\(result.run.summary)")
		if case .value(let first) = result.run.outcomes[0] {
			#expect(first == "d1m1")
		} else {
			Issue.record("the first unit did not run: \(result.run.summary)")
		}
	}

	@Test("a module the host loads that is not there is reported against -M", arguments: HeapMode.allCases)
	func preloadedMissing(_ mode: HeapMode) throws {
		let result = try runOnFakeDisk(["1"], files: [:], modulePaths: ["/lib"], preloaded: ["Missing"], mode)
		let failure = try #require(result.run.failure, "\(result.run.summary)")
		#expect(failure.primary.typeName == "X::CompUnit::UnsatisfiedDependency")
		#expect(failure.primary.sourceName == "-M")
	}

	@Test("the modules the host loads first come before the ones the program uses", arguments: HeapMode.allCases)
	func preloadedOrder(_ mode: HeapMode) throws {
		var files = Library.files
		files["/lib/Late.rakumod"] = "unit module Late;\nsay 'Late';"
		let result = try runOnFakeDisk(["use Late"], files: files, modulePaths: ["/lib"], preloaded: ["Tags"], mode)
		#expect(result.run.says == [["Tags mainline"], ["Late"]], "\(result.run.summary)")
	}
}

// MARK: Names without a sigil and signatures in parameters

@Suite("Programs: names without a sigil")
struct TermSemanticsTests {
	@Test("a constant is a value in every place it is used", arguments: [
		ValueCase("constant X = 40 + 2; X", 42),
		ValueCase("constant \\X = 'x'; X ~ X", "xx"),
		ValueCase("my constant Y = 'y'; Y ~ Y", "yy"),
		ValueCase("our constant Z = 'z'; Z", "z"),
		ValueCase("constant K = 'k'; sub f { K }; f()", "k"),
		ValueCase("constant K = 'k'; my $c = { K ~ '!' }; $c()", "k!"),
	])
	func constants(_ testCase: ValueCase) throws {
		let result = try runProgram(testCase.source)
		#expect(result.value == testCase.expected, "\(testCase.source): \(result.summary)")
	}

	@Test("a constant is computed once, at the start of its scope, however often it is read")
	func computedOnce() throws {
		let result = try runProgram("constant C = probe('once'); C; C; C; 1")
		#expect(result.probes == ["once"], "\(result.summary)")
	}

	@Test("my \\x is the value as it is, assigned or bound", arguments: [
		ValueCase("my \\x = 'a'; x ~ 'b'", "ab"),
		ValueCase("my \\x := 'a'; x ~ 'b'", "ab"),
		ValueCase("my \\x = 'a'; my $g = { my \\x = 'b'; x }; $g() ~ x", "ba"),
		ValueCase("my \\x = 'a'; my $f = { x }; $f()", "a"),
	])
	func lexical(_ testCase: ValueCase) throws {
		let result = try runProgram(testCase.source)
		#expect(result.value == testCase.expected, "\(testCase.source): \(result.summary)")
	}

	@Test("a parameter written \\x stands for the argument as it came", arguments: [
		ValueCase("sub f(\\x) { x ~ '!' }; f('a')", "a!"),
		ValueCase("sub f(Str \\x) { x }; f('a')", "a"),
		ValueCase("sub f($a, \\b) { $a ~ b }; f('a', 'b')", "ab"),
		ValueCase("sub f(\\x) { my $g = { x }; $g() }; f('c')", "c"),
	])
	func parameter(_ testCase: ValueCase) throws {
		let result = try runProgram(testCase.source)
		#expect(result.value == testCase.expected, "\(testCase.source): \(result.summary)")
	}

	@Test("an argument that does not fit the type of a parameter written \\x is refused")
	func parameterType() throws {
		let result = try runProgram("sub f(Str \\x) { x }; my $a = 1; f($a)")
		#expect(result.fault?.typeName == "X::TypeCheck::Binding::Parameter", "\(result.summary)")
	}
}

@Suite("Programs: signatures in parameters")
struct SubSignatureSemanticsTests {
	@Test("a Pair is taken apart by name", arguments: [
		ValueCase("sub f(Pair (:$key, :$value)) { $key ~ $value }; my $p = 'k' => 'v'; f($p)", "kv"),
		ValueCase("sub f($p (:$key, :$value)) { $key }; my $p = 'k' => 'v'; f($p)", "k"),
		ValueCase("sub f(Pair (:key($k), :value($v))) { $v ~ $k }; my $p = 'k' => 'v'; f($p)", "vk"),
		ValueCase("sub f($p (:$key, :$value)) { $value }; my $p = 'k' => 'v'; f($p)", "v"),
	])
	func pairParts(_ testCase: ValueCase) throws {
		let result = try runProgram(testCase.source)
		#expect(result.value == testCase.expected, "\(testCase.source): \(result.summary)")
	}

	@Test("the parts are checked against the types written for them")
	func partTypes() throws {
		let program = "sub f(Pair (Str:D :$key, Int:D :$value)) { $key }; "
		let fitting = try runProgram(program + "my $p = 'k' => 1; f($p)")
		#expect(fitting.value == "k", "\(fitting.summary)")
		let wrong = try runProgram(program + "my $p = 'k' => 'v'; f($p)")
		#expect(wrong.fault != nil, "\(wrong.summary)")
	}

	@Test("a signature in a signature takes a part of a part apart")
	func nested() throws {
		let program = "sub f(Pair (Int:D :key($plan), Pair :value((Str:D :key($desc), :value($body))))) { "
		let inner = try runProgram(program + "$desc ~ $body }; my $i = 'd' => 'b'; my $o = 1 => $i; f($o)")
		#expect(inner.value == "db", "\(inner.summary)")
		let outer = try runProgram(program + "$plan }; my $i = 'd' => 'b'; my $o = 1 => $i; f($o)")
		#expect(outer.value == 1, "\(outer.summary)")
	}

	@Test("an argument that is no Pair is refused before it is taken apart")
	func notAPair() throws {
		let result = try runProgram("sub f(Pair (:$key)) { $key }; my $a = 5; f($a)")
		#expect(result.fault?.typeName == "X::TypeCheck::Binding::Parameter", "\(result.summary)")
	}

	@Test("the variables of the signature in a parameter are read-only, as parameters are")
	func readOnly() throws {
		let result = try runProgram("sub f($p (:$key, :$value)) { $key = 'changed'; $key }; my $p = 'k' => 'v'; f($p)")
		#expect(result.fault?.typeName == "X::AdHoc", "\(result.summary)")
		#expect(result.fault?.message.contains("Cannot assign to a readonly variable or a value") == true, "\(result.summary)")
	}

	@Test("a named part that the signature in a parameter does not list is an unexpected named argument")
	func unexpectedNamed() throws {
		let result = try runProgram("sub f($p (:$key)) { $key }; my $p = 'k' => 'v'; f($p)")
		#expect(result.fault?.typeName == "X::AdHoc", "\(result.summary)")
		#expect(
			result.fault?.message.contains("Unexpected named argument 'value' passed in sub-signature or parameter $p") == true,
			"\(result.summary)")
	}

	@Test("a signature in a parameter of a multi candidate takes the argument apart")
	func inMulti() throws {
		let result = try runProgram("multi sub f(Pair (:$key, :$value)) { $key ~ $value }; f('k' => 'v')")
		#expect(result.value == "kv", "\(result.summary)")
	}
}
