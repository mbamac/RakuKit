// The code generator: `BEGIN` constructs that name the class they stand in.
//
// A `BEGIN` construct runs while the unit is read, and the classes of the
// unit are told to the runtime only once all of it has been read. A
// construct in the body of a class that names that class (`::?CLASS`) has
// therefore nothing to name at the moment it is read. The environment sets
// it aside (`CompilerEnvironment.classBegins`), and it is compiled and run
// here, right after the classes and their attributes have been declared and
// before any code of the unit is generated: still before the program runs,
// and with a class that has its attributes, though not its methods yet.
//
// What such a construct does to the class has to be of the kind that
// outlives the building of the class at the entry of its scope: what the
// runtime remembers as given from outside the body.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// Runs the constructs set aside whose class is among the classes the
	// statements declare. `isFinal`: the statements are a whole unit, and a
	// construct whose class is not among them has none.
	@inline(never)
	mutating func runClassBegins(_ statements: [Statement], isFinal: Bool, _ runtime: inout Runtime) throws {
		let environment = self.environment
		guard !environment.classBegins.isEmpty else {
			return
		}
		// Taken before any of them runs: one may read code with a
		// construct of its own.
		let pending = environment.classBegins
		environment.classBegins = []
		var bodies: [ScopeID: TypeID] = [:]
		for declaration in TreeSurvey.typeDeclarations(in: statements).classes {
			if let type = classTypes[declaration.nameRange.lowerBound] {
				bodies[declaration.body.scope] = type
			}
		}
		for begin in pending {
			var around: TypeID?
			var scope: ScopeID? = begin.scope
			while let next = scope {
				if let type = bodies[next] {
					around = type
					break
				}
				scope = environment.parent(of: next)
			}
			guard let around else {
				guard !isFinal else {
					throw internalError("A BEGIN construct names the class around it, and stands in none", at: begin.position)
				}
				environment.classBegins.append(begin)
				continue
			}
			var generator = CodeGenerator(source: source, environment: environment)
			generator.compileTimeScope = begin.scope
			generator.exportingModule = exportingModule
			generator.currentClass = around
			let code = try generator.generateCompileTime(begin.phaser, &runtime)
			// Nothing has allocated since the code was made.
			let value = try withUnsafeMutablePointer(to: &runtime) { pointer in
				try environment.runCompileTimeCode(code, keyword: "BEGIN", at: begin.position, pointer)
			}
			environment.keepClassBeginValue(value, at: begin.value, &runtime)
		}
	}
}
