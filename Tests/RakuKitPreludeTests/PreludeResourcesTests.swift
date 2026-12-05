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
