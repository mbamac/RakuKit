// The code generator: `multi` candidates a program declares under the name
// of a routine of the library, and a `multi` declaration as a value.
//
// Candidates declared under the name of a routine of the library add to the
// routine: the dispatcher of the name starts from the routine, as the
// dispatcher of an inner scope starts from the candidates of an outer one.
// A `sub` or a `proto` of the name, and any declaration of the name further
// out, hides the routine instead; so does a `multi` under one of the names
// that stand for a single routine in the language.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// Tells whether the `multi` candidates a scope declares under a name
	// add to a routine of the library. `declarations` are the routines the
	// scope declares under the name.
	func joinsLibraryRoutine(
		_ name: String, declaredIn scope: ScopeID, _ declarations: [RoutineDeclaration], _ runtime: borrowing Runtime
	) -> Bool {
		// The units of the library itself are compiled as they always
		// were, and an operator has its own way in.
		guard !extendsCoreTypes, !name.contains(":"), !Runtime.soleRoutineNames.contains(name) else {
			return false
		}
		for declaration in declarations where declaration.multiplicity != .multi {
			return false
		}
		if let parent = environment.parent(of: scope), environment.declaringScope(of: "&" + name, from: parent) != nil {
			// The name belongs to the program further out.
			return false
		}
		return runtime.findRoutine(name) != nil || coreRoutine(named: name, runtime) != nil
	}

	// The routine of the library the candidates of a scope add to, as a
	// value the dispatcher of the name starts from; nil when they stand
	// alone. A native function wins over a routine written in the
	// language, as it does for a call.
	@inline(never)
	mutating func libraryRoutine(
		joinedBy name: String, declaredIn scope: ScopeID, _ declarations: [RoutineDeclaration], _ runtime: inout Runtime
	) -> Value? {
		guard joinsLibraryRoutine(name, declaredIn: scope, declarations, runtime) else {
			return nil
		}
		if runtime.findRoutine(name) != nil {
			return runtime.routineValue(named: name)
		}
		return coreRoutine(named: name, runtime)
	}

	// Tells whether a `proto` whose body is `{*}` alone is run all the
	// same. Its dispatcher checks a call against the signature without
	// running anything, which covers numbers, types and names; a
	// condition, a coercion, a signature behind a parameter and the type
	// of what is returned are checked by code, in a frame of the `proto`.
	// The units of the library keep the short way.
	func protoHasToRun(_ signature: Signature?, _ runtime: borrowing Runtime) -> Bool {
		guard let signature, !extendsCoreTypes else {
			return false
		}
		if signature.returnType != nil || signature.returnValue != nil {
			return true
		}
		for parameter in signature.parameters where isConstrained(parameter, runtime) || parameter.subSignature != nil {
			return true
		}
		return false
	}

	// A `multi` declaration where it stands in an expression: the
	// candidate it declares, not the whole set. The candidate was added to
	// the dispatcher at the entry of the scope; it is found there by its
	// place among the candidates the scope declares, counted from the end.
	@inline(never)
	mutating func emitDeclaredCandidate(
		_ declaration: RoutineDeclaration, named name: String, at position: Int, into target: Register, _ runtime: inout Runtime
	) throws {
		guard let location = locate("&" + name) else {
			throw internalError("Routine '\(name)' has no storage", at: position)
		}
		var fromEnd = 0
		if let scope = innermostProgramScope, let declaring = environment.declaringScope(of: "&" + name, from: scope),
			let written = routineDeclarations[declaring]?[name]
		{
			var candidates: [RoutineDeclaration] = []
			for other in written where other.multiplicity == .multi {
				candidates.append(other)
			}
			if let place = candidates.firstIndex(where: { $0.body.range.lowerBound == declaration.body.range.lowerBound }) {
				fromEnd = candidates.count - place
			}
		}
		guard fromEnd > 0, let native = runtime.findRoutine(Runtime.declaredCandidateRoutineName) else {
			emitLoad(location, into: target)
			return
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		emitLoad(location, into: window)
		builder.emitLoadInt(window.advanced(by: 1), Int64(fromEnd))
		builder.emitCallNative(native, window, argumentCount: 2)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// Checks a call of a built-in routine whose candidates are said to be
	// everything it takes. When every argument is one whose type is known
	// while compiling, and no candidate can ever take them, the program
	// does not compile. A routine whose description is not complete takes
	// what its native function takes, which is not known here.
	func checkBuiltinCandidates(
		of name: String, _ native: NativeID, _ arguments: [Expr], at position: Int, _ runtime: borrowing Runtime
	) throws {
		guard let described = runtime.candidates(ofRoutine: native), described.isComplete else {
			return
		}
		var known: [KnownArgument] = []
		var shown: [String] = []
		for argument in arguments {
			guard let one = knownArgument(argument, runtime) else {
				return
			}
			if one.type == .cool || one.type == .any || one.type == .mu {
				// A type above those the candidates take rules none of
				// them out: what the parameters ask for are kinds of it
				// (`Cool` over the numbers a `Numeric` parameter takes).
				// The call fails when it runs.
				return
			}
			known.append(one)
			shown.append(one.shown)
		}
		for candidate in described.signatures where verdict(on: known, againstCompiled: candidate.parameters, runtime) != .never {
			return
		}
		var message = "Calling \(name)(\(shown.joined(separator: ", "))) will never work with any of these multi signatures:"
		for candidate in described.signatures {
			message += "\n    " + candidate.shown
		}
		throw callNeverWorks(name, message, at: position)
	}
}
