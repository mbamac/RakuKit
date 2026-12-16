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
			dependencies: ["RakuKitSyntax", "RakuKitCore", "RakuKitUnicode"]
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
			dependencies: ["RakuKit"],
			// One directory per language; copied whole so that each
			// language keeps its own `help.txt`.
			resources: [
				.copy("Resources"),
			]
		),
		// Measurement program for the VM loop. It is not a product: clients of
		// the package never build it. It depends on the core alone so that the
		// numbers do not move with the parser or the compiler.
		.executableTarget(
			name: "RakuKitBench",
			dependencies: ["RakuKitCore"]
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
			// Compiled code is run on a bare runtime and its errors are the
			// typed errors of the syntax module.
			dependencies: ["RakuKitCompiler", "RakuKitCore", "RakuKitSyntax"]
		),
		.testTarget(
			name: "RakuKitBuiltinsTests",
			// Built-ins are exercised through a bare runtime from the core.
			dependencies: ["RakuKitBuiltins", "RakuKitCore"]
		),
		.testTarget(
			name: "RakuKitPreludeTests",
			dependencies: ["RakuKitPrelude"]
		),
		.testTarget(
			name: "RakuKitTests",
			// The startup state probes build a runtime from the modules the
			// interpreter is made of, next to the public interface.
			dependencies: ["RakuKit", "RakuKitCore", "RakuKitCompiler", "RakuKitBuiltins", "RakuKitPrelude"]
		),
	]
)
