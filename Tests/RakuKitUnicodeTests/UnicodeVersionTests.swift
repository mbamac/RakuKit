// Checks that the Unicode data of the platform matches the supported version.

import Testing
import RakuKitUnicode

@Test func icuUnicodeVersionIs17_0() {
	let version = icuUnicodeVersion()
	#expect(version.major == 17 && version.minor == 0, "ICU reports Unicode \(version.major).\(version.minor), expected 17.0")
}

@Test func standardLibraryUnicodeVersionIs17_0() {
	var newest: (major: Int, minor: Int) = (0, 0)
	for value in UInt32(0)...0x10FFFF {
		// Surrogates are not scalars, so the initializer returns nil for them.
		guard let scalar = Unicode.Scalar(value), let age = scalar.properties.age else {
			continue
		}
		if (age.major, age.minor) > newest {
			newest = (age.major, age.minor)
		}
	}
	#expect(newest == (17, 0), "standard library reports Unicode \(newest.major).\(newest.minor), expected 17.0")
}
