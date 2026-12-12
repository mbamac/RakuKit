// Tests of the prelude resources shipped with the package.

import Foundation
import Testing
import RakuKitPrelude

@Test func resourcesDirectoryExists() {
	var isDirectory: ObjCBool = false
	let exists = FileManager.default.fileExists(atPath: preludeResourcesDirectory.path, isDirectory: &isDirectory)
	#expect(exists && isDirectory.boolValue, "missing directory \(preludeResourcesDirectory.path)")
}

@Test func coreExceptionUnitIsAmongTheResources() throws {
	let url = preludeResourcesDirectory.appending(path: "core/Exception.rakumod", directoryHint: .notDirectory)
	let text = try String(contentsOf: url, encoding: .utf8)
	#expect(text.contains("class X::Str::Numeric is Exception"))
	#expect(text.contains("class X::Numeric::DivideByZero is Exception"))
}

@Test(
	"every unit of the core prelude has a file, and the metaoperator and set units hold what the compiler calls",
	arguments: [
		("core/Metaops.rakumod", ["sub METAOP_REDUCE_LEFT", "sub METAOP_REDUCE_RIGHT", "sub METAOP_REDUCE_CHAIN", "sub METAOP_REDUCE_LIST", "sub METAOP_REDUCE_LISTINFIX", "sub METAOP_NEGATE", "sub REPEAT-THUNK", "sub REPEAT-VALUE"]),
		("core/Sets.rakumod", ["class Set ", "class SetHash ", "class Bag ", "class BagHash ", "class Mix ", "class MixHash ", "infix:<(|)>", "infix:<(&)>", "infix:<(-)>", "infix:<(^)>", "infix:<(+)>", "infix:<(.)>", "infix:<(elem)>"]),
	])
func coreUnitsOfTheSecondOperatorStage(file: String, needles: [String]) throws {
	let url = preludeResourcesDirectory.appending(path: file, directoryHint: .notDirectory)
	let text = try String(contentsOf: url, encoding: .utf8)
	for needle in needles {
		#expect(text.contains(needle), "\(file) lacks \(needle)")
	}
}
