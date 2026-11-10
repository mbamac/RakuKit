// The part of the library written in Raku, shipped as package resources.

import Foundation

/// The directory with the prelude Raku modules inside the package resources.
public var preludeResourcesDirectory: URL {
	// The resources are copied as a directory to keep the layout of the modules.
	let base = Bundle.module.resourceURL ?? Bundle.module.bundleURL
	return base.appending(path: "Resources", directoryHint: .isDirectory)
}
