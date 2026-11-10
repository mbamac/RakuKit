// Tests of the prelude resources shipped with the package.

import Foundation
import Testing
import RakuKitPrelude

@Test func resourcesDirectoryExists() {
	var isDirectory: ObjCBool = false
	let exists = FileManager.default.fileExists(atPath: preludeResourcesDirectory.path, isDirectory: &isDirectory)
	#expect(exists && isDirectory.boolValue, "missing directory \(preludeResourcesDirectory.path)")
}
