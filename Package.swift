// swift-tools-version: 6.0

import PackageDescription

let package = Package(
	name: "RakuKit",
	platforms: [
		.macOS("27.2"),
	],
	products: [
		.library(name: "RakuKit", targets: ["RakuKit"]),
		.executable(name: "rakuswift", targets: ["rakuswift"]),
	],
	targets: [
		// Layer over the system ICU library.
		.target(
			name: "RakuKitUnicode"
		),
		// The whole hot path lives in this one module: generics are only
		// specialized within a module.
		.target(
			name: "RakuKitCore",
			dependencies: ["RakuKitUnicode"]
		),
		.target(
			name: "RakuKitSyntax",
			dependencies: ["RakuKitUnicode"]
		),
		.target(
			name: "RakuKitCompiler",
			dependencies: ["RakuKitSyntax", "RakuKitCore"]
		),
		.target(
			name: "RakuKitBuiltins",
			dependencies: ["RakuKitCore", "RakuKitUnicode"]
		),
		// The part of the library written in Raku, shipped as resources. The
		// directory is copied as is to keep the layout of the Raku modules.
		.target(
			name: "RakuKitPrelude",
			resources: [
				.copy("Resources"),
			]
		),
		// Public embedding API.
		.target(
			name: "RakuKit",
			dependencies: [
				"RakuKitUnicode",
				"RakuKitCore",
				"RakuKitSyntax",
				"RakuKitCompiler",
				"RakuKitBuiltins",
				"RakuKitPrelude",
			]
		),
		// The command-line tool. Its name must differ from "RakuKit" by more
		// than letter case: on a case-insensitive volume the sources and build
		// products of the two modules would otherwise share their paths.
		.executableTarget(
			name: "rakuswift",
			dependencies: ["RakuKit"]
		),
		.testTarget(
			name: "RakuKitUnicodeTests",
			dependencies: ["RakuKitUnicode"]
		),
		.testTarget(
			name: "RakuKitCoreTests",
			dependencies: ["RakuKitCore"]
		),
		.testTarget(
			name: "RakuKitSyntaxTests",
			dependencies: ["RakuKitSyntax"]
		),
		.testTarget(
			name: "RakuKitCompilerTests",
			dependencies: ["RakuKitCompiler"]
		),
		.testTarget(
			name: "RakuKitBuiltinsTests",
			dependencies: ["RakuKitBuiltins"]
		),
		.testTarget(
			name: "RakuKitPreludeTests",
			dependencies: ["RakuKitPrelude"]
		),
		.testTarget(
			name: "RakuKitTests",
			dependencies: ["RakuKit"]
		),
	]
)
