// Tests of loading the core prelude: the units are asked of the module
// provider, compiled and run before any program, the classes they declare
// take over the names of the classes the runtime defined, and a unit that
// cannot be loaded is reported with its name.
//
// The tests run on a runtime without the built-in library, so the source of
// a unit is limited to what the core alone can do: classes with attributes,
// routines and `die`.

import RakuKitCompiler
import RakuKitCore
import Testing

// MARK: Helpers

private let unitName = "core::Exception"
private let unitFile = "core/Exception.rakumod"

// A provider that answers for the first unit of the core prelude with the
// given text and for every later unit with an empty source (the later units
// are loaded whether or not the test is about them); for any other name it
// answers nothing.
private func provider(_ text: String) -> ModuleProvider {
	{ name in
		if name == unitName {
			return ModuleSource(text: text, name: unitFile)
		}
		if Compiler.corePreludeUnits.contains(name) {
			return ModuleSource(text: "", name: name + ".rakumod")
		}
		return nil
	}
}

// What a test wants to know of a runtime after the prelude was loaded.
private struct LoadReport: Sendable {
	var oldNumericType: TypeID?
	var numericType: TypeID?
	var numericIsClass = false
	var numericHasSource = false
	var numericHasPosition = false
	var numericIsException = false
	var otherIsClass = false
	var routineResult: ShownValue?
	var subclassParents: [TypeID] = []
	var subclassType: TypeID?
}

private let classesSource = """
class X::Str::Numeric is Exception {
	has $.source;
	has $.pos;
}

class X::Numeric::DivideByZero is Exception {
	has $.using;
}

sub prelude-answer { 42 }
"""

// What stands in the way of loading, as the failure reports it; nil when the
// load succeeded.
private func loadFailure(_ text: String?) throws -> CorePreludeFailure? {
	try onLargeStack {
		let recorder = CallRecorder()
		var runtime = try makeCompilerRuntime(.plain, recorder: recorder)
		var modules: ModuleProvider = { _ in nil }
		if let text {
			modules = provider(text)
		}
		do {
			try Compiler.loadCorePrelude(into: &runtime, modules: modules)
			return nil
		} catch let failure as CorePreludeFailure {
			return failure
		}
	}
}

@Suite("Core prelude")
struct CorePreludeTests {
	// MARK: Loading

	@Test(arguments: HeapMode.allCases)
	func theClassesOfTheUnitTakeOverTheNamesAndTheNextUnitSeesThem(mode: HeapMode) throws {
		let report: LoadReport = try onLargeStack {
			let recorder = CallRecorder()
			var runtime = try makeCompilerRuntime(mode, recorder: recorder)
			var report = LoadReport()
			report.oldNumericType = runtime.findType(named: "X::Str::Numeric")
			try Compiler.loadCorePrelude(into: &runtime, modules: provider(classesSource))
			report.numericType = runtime.findType(named: "X::Str::Numeric")
			if let type = report.numericType {
				report.numericIsClass = runtime.types.isClass(type)
				report.numericHasSource = runtime.types.attributeIndex(named: "source", sigil: .scalar, in: type) != nil
				report.numericHasPosition = runtime.types.attributeIndex(named: "pos", sigil: .scalar, in: type) != nil
				report.numericIsException = runtime.types.isSubtype(type, of: .exception)
			}
			if let other = runtime.findType(named: "X::Numeric::DivideByZero") {
				report.otherIsClass = runtime.types.isClass(other)
			}
			// A later unit of the same runtime: a class that names the
			// loaded one as its parent, and the routine the unit left.
			_ = runUnit("class X::Sub is X::Str::Numeric { }", &runtime)
			if let sub = runtime.findType(named: "X::Sub") {
				report.subclassType = sub
				report.subclassParents = runtime.types.parents(of: sub)
			}
			if case .value(let shown) = runUnit("prelude-answer()", &runtime) {
				report.routineResult = shown
			}
			return report
		}
		#expect(report.oldNumericType != nil)
		#expect(report.numericType != nil)
		#expect(report.numericType != report.oldNumericType)
		#expect(report.numericIsClass)
		#expect(report.numericHasSource)
		#expect(report.numericHasPosition)
		#expect(report.numericIsException)
		#expect(report.otherIsClass)
		#expect(report.subclassType != nil)
		#expect(report.subclassParents == [report.numericType].compactMap { $0 })
		#expect(report.routineResult == .some(.int(42)))
	}

	@Test func theParentsOfTheClassesTheRuntimeDefinedFollowTheClassesTheUnitDeclared() throws {
		let source = """
		class X::TypeCheck is Exception {
			has $.got;
			has $.expected;
		}
		"""
		let outcome: (children: [Bool], orphans: [String]) = try onLargeStack {
			let recorder = CallRecorder()
			var runtime = try makeCompilerRuntime(.plain, recorder: recorder)
			try Compiler.loadCorePrelude(into: &runtime, modules: provider(source))
			let root = runtime.findType(named: "X::TypeCheck")
			var children: [Bool] = []
			for name in ["X::TypeCheck::Assignment", "X::TypeCheck::Binding", "X::TypeCheck::Binding::Parameter"] {
				if let type = runtime.findType(named: name), let root {
					children.append(runtime.types.isSubtype(type, of: root) && runtime.types.isClass(type))
				} else {
					children.append(false)
				}
			}
			// No class that still holds its name has a parent that lost its.
			var orphans: [String] = []
			var raw: UInt32 = 1
			while Int(raw) <= runtime.types.count {
				let type = TypeID(raw: raw)
				raw += 1
				let name = runtime.types.name(of: type)
				guard type != .exception, runtime.types.isSubtype(type, of: .exception), runtime.findType(named: name) == type else {
					continue
				}
				for parent in runtime.types.parents(of: type) where runtime.findType(named: runtime.types.name(of: parent)) != parent {
					orphans.append("\(name) below \(runtime.types.name(of: parent))")
				}
			}
			return (children: children, orphans: orphans)
		}
		#expect(outcome.children == [true, true, true])
		#expect(outcome.orphans == [])
	}

	@Test func theUnitIsAskedOfTheProviderUnderItsName() throws {
		let asked: [String] = try onLargeStack {
			let recorder = CallRecorder()
			var runtime = try makeCompilerRuntime(.plain, recorder: recorder)
			var names: [String] = []
			let modules: ModuleProvider = { name in
				names.append(name)
				return ModuleSource(text: "", name: unitFile)
			}
			try Compiler.loadCorePrelude(into: &runtime, modules: modules)
			return names
		}
		#expect(asked == Compiler.corePreludeUnits)
		#expect(Compiler.corePreludeUnits.contains(unitName))
	}

	// MARK: Failures

	@Test func aMissingSourceIsReportedWithTheNameOfTheUnit() throws {
		let failure = try loadFailure(nil)
		let reported = try #require(failure)
		#expect(reported.unit == unitName)
		#expect(reported.problem == "no source")
		#expect(reported.description.contains(unitName))
	}

	@Test func aSyntaxErrorIsReportedWithTheFileAndTheLine() throws {
		let failure = try loadFailure("class X::Str::Numeric is Exception {\n\thas $.source;\n}\nclass {{{\n")
		let reported = try #require(failure)
		#expect(reported.unit == unitName)
		#expect(reported.problem.hasPrefix("\(unitFile) line "), "\(reported.problem)")
		#expect(reported.description.contains(unitName))
	}

	@Test func aFailureWhileTheUnitRunsIsReportedWithItsMessage() throws {
		let failure = try loadFailure("die 'the unit broke'")
		let reported = try #require(failure)
		#expect(reported.unit == unitName)
		#expect(reported.problem == "the unit broke")
		#expect(reported.description.contains(unitName))
	}

	@Test func aUnitThatLoadsGivesNoFailure() throws {
		let failure = try loadFailure(classesSource)
		#expect(failure == nil)
	}
}
