// Types and routines the library does not have yet, declared so that code
// naming them compiles: a module may name a type in a signature, a `when`
// or a return type, or call a routine, in code a program never runs. A
// test against such a type is false for every value; making one, or
// calling a method on it, fails with `X::NYI` (`Runtime.declareStubType`),
// and so does a call of such a routine.
//
// A type or routine that gets a real implementation leaves these tables;
// a name that is already a type when the table is installed is skipped,
// and so is a name that is already a routine.

import RakuKitCore

enum StubTypes {
	// The name of each type and the feature its failure names.
	static let table: [(name: String, feature: String)] = [
		("Promise", "Promise"),
		("Kept", "Kept"),
		// `Locks` gives the stand-in the methods a lock of one task has.
		("Lock", "Lock"),
		("Distribution", "Distribution"),
		("Distribution::Path", "Distribution::Path"),
		("Proc::Async", "Proc::Async"),
		("Complex", "Complex"),
		("ComplexStr", "ComplexStr"),
		("array", "array"),
		("Supply", "Supply"),
		("Channel", "Channel"),
		("IterationBuffer", "IterationBuffer"),
		("PseudoStash", "PseudoStash"),
		("Uni", "Uni"),
		("Proxy", "Proxy"),
		// The class of `$*RAKU`.
		("Raku", "Raku"),
		// What a trait on a variable is given.
		("Variable", "Variable"),
	]

	// The name of each routine and the feature its failure names.
	static let routines: [(name: String, feature: String)] = [
		("await", "await"),
	]

	static func install(into runtime: inout Runtime) {
		for entry in table {
			runtime.declareStubType(name: entry.name, feature: entry.feature)
		}
		for entry in routines where runtime.findRoutine(entry.name) == nil {
			let feature = entry.feature
			runtime.registerRoutine(entry.name) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				throw runtime.raise(
					.notYetImplemented,
					"\(feature) not yet implemented. Sorry.",
					fields: [FaultField("feature", .string(feature))]
				)
			}
		}
	}
}
