// Layer over the system ICU library: property tables, grapheme segmentation,
// normalization, character names and case folding.

import ICU

/// The Unicode version of the system ICU library as a (major, minor) pair.
public func icuUnicodeVersion() -> (major: Int, minor: Int) {
	// UVersionInfo is imported as a tuple of four bytes; the C function
	// expects a pointer to the first one.
	var info: UVersionInfo = (0, 0, 0, 0)
	withUnsafeMutablePointer(to: &info) { pointer in
		pointer.withMemoryRebound(to: UInt8.self, capacity: 4) { bytes in
			u_getUnicodeVersion(bytes)
		}
	}
	return (Int(info.0), Int(info.1))
}
