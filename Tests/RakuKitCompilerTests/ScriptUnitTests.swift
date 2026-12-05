// A unit compiled as a script treats the value of its last statement like
// every other statement: a `Failure` left there is thrown by the code of the
// unit. A unit compiled the plain way gives that value to whoever runs it.

import RakuKitCompiler
import RakuKitCore
import Testing

private enum UnitResult {
	case value(isFailure: Bool)
	case fault(typeName: String)
}

/// Compiles a program the plain way or as a script, runs it, and tells what came out.
private func runScriptUnit(_ source: String, asScript: Bool, _ mode: HeapMode) throws -> UnitResult {
	try onLargeStack {
		let recorder = CallRecorder()
		var runtime = try makeCompilerRuntime(mode, recorder: recorder)
		let unit =
			asScript
			? try Compiler.compileScript(source, in: &runtime)
			: try Compiler.compile(source, in: &runtime)
		do throws(Raise) {
			let result = try runtime.call(.object(unit.code))
			return .value(isFailure: runtime.isFailure(runtime.heap.decont(result)))
		} catch {
			let fault = runtime.takeFault()
			return .fault(typeName: fault?.typeName ?? "none")
		}
	}
}

@Suite("Units: the value of the last statement")
struct ScriptUnitTests {
	@Test("a script that ends with a Failure throws it", arguments: HeapMode.allCases)
	func scriptThrows(_ mode: HeapMode) throws {
		let result = try runScriptUnit("7 % 0", asScript: true, mode)
		guard case .fault(let typeName) = result else {
			Issue.record("the script gave \(result)")
			return
		}
		#expect(typeName == "X::Numeric::DivideByZero")
	}

	@Test("the same program compiled the plain way gives the Failure", arguments: HeapMode.allCases)
	func plainUnitGivesTheValue(_ mode: HeapMode) throws {
		let result = try runScriptUnit("7 % 0", asScript: false, mode)
		guard case .value(let isFailure) = result else {
			Issue.record("the unit gave \(result)")
			return
		}
		#expect(isFailure)
	}

	@Test("a variable that holds a Failure is not the result of anything, at the end of a script", arguments: HeapMode.allCases)
	func variableAtTheEnd(_ mode: HeapMode) throws {
		let result = try runScriptUnit("my $r = 7 % 0; $r", asScript: true, mode)
		guard case .value = result else {
			Issue.record("the script gave \(result)")
			return
		}
	}
}
