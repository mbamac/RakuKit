// Built-in library written in Swift outside the hot path: IO, processes, time,
// sprintf, encodings and randomness.

import RakuKitCore

/// Installs the built-in routines and methods of this module into a runtime.
///
/// Call it once, right after `Runtime.init`, before compiling code for the
/// runtime: the compiler resolves routine names with `findRoutine`. The
/// function keeps no state of its own; everything it registers lives in the
/// runtime.
///
/// Calling it twice on one runtime stops the process, because a routine name
/// can be registered only once.
///
/// - Parameter runtime: The runtime to extend.
public func installBuiltins(into runtime: inout Runtime) {
	TextForms.install(into: &runtime)
	Numification.install(into: &runtime)
	NumericOperators.install(into: &runtime)
	Rationals.install(into: &runtime)
	NumberConversions.install(into: &runtime)
	ValueIdentity.install(into: &runtime)
	StringOperators.install(into: &runtime)
	Succession.install(into: &runtime)
	Truth.install(into: &runtime)
	Output.install(into: &runtime)
	installTypeAndEquivalenceBuiltins(into: &runtime)
	ListMethods.install(into: &runtime)
	ListOrdering.install(into: &runtime)
	Trees.install(into: &runtime)
	ObjectForms.install(into: &runtime)
	HashMethods.install(into: &runtime)
	Captures.install(into: &runtime)
	RationalParts.install(into: &runtime)
	Allomorphs.install(into: &runtime)
	QuoteWords.install(into: &runtime)
	RadixNumbers.install(into: &runtime)
	Versions.install(into: &runtime)
	StringMethods.install(into: &runtime)
	TextLines.install(into: &runtime)
	MatchMethods.install(into: &runtime)
	CharacterMethods.install(into: &runtime)
	ArrayMutation.install(into: &runtime)
	FileInput.install(into: &runtime)
	// Paths first: handles add methods to `IO::Path`, and everything
	// after them makes paths and handles.
	Paths.install(into: &runtime)
	FileHandles.install(into: &runtime)
	ProcessVariables.install(into: &runtime)
	Processes.install(into: &runtime)
	SleepAndRandom.install(into: &runtime)
	installCodeIntrospectionBuiltins(into: &runtime)
	// Last: a stand-in is declared only for a name no type has.
	StubTypes.install(into: &runtime)
	// After everything else, so that the native functions registered
	// before keep their numbers.
	ExceptionForms.install(into: &runtime)
	// Also last, so that the native functions registered above keep
	// their numbers.
	Ordering.install(into: &runtime)
	OperatorRoutines.install(into: &runtime)
	NumericFunctions.install(into: &runtime)
	// Last again, for the same reason.
	RangeMethods.install(into: &runtime)
	ListAggregates.install(into: &runtime)
	Repetition.install(into: &runtime)
	SubscriptAdverbs.install(into: &runtime)
	HashMethods.installKeyMethods(into: &runtime)
	ValueIdentity.installWhich(into: &runtime)
	LateRoutines.install(into: &runtime)
	// Last of all, for the same reason; the methods a junction answers
	// through its values follow the methods of `Mu` they stand in front of.
	Output.installLateMethods(into: &runtime)
	JunctionMethods.install(into: &runtime)
	NumberConversions.installNarrow(into: &runtime)
	ListMethods.installRotate(into: &runtime)
	ListFormatting.install(into: &runtime)
	ListRoutines.install(into: &runtime)
	CodeIntrospection.installGist(into: &runtime)
	CharacterMethods.installSearches(into: &runtime)
	ListMethods.installLazyForms(into: &runtime)
	LateForms.install(into: &runtime)
	ListMethods.installLazyFlat(into: &runtime)
	RangeMethods.installKeys(into: &runtime)
	Locks.install(into: &runtime)
	ListAggregates.installCombinations(into: &runtime)
	// After every routine it wraps is registered.
	PrefixAdverbs.install(into: &runtime)
	RangeMethods.installRandAndTypeRanges(into: &runtime)
	Captures.installLateForms(into: &runtime)
	ExceptionForms.installFail(into: &runtime)
	RangeMethods.installEndAdverbs(into: &runtime)
	TypeObjectForms.install(into: &runtime)
	Versions.installOrder(into: &runtime)
	SleepAndRandom.installClock(into: &runtime)
	Deprecations.install(into: &runtime)
	TextLines.installChop(into: &runtime)
	CharacterMethods.installCodes(into: &runtime)
	ListOrdering.installRoutineForms(into: &runtime)
	ListAggregates.installHeadIterator(into: &runtime)
	SubscriptMethods.install(into: &runtime)
	Undefining.install(into: &runtime)
	BufferMethods.install(into: &runtime)
	NativeArrays.install(into: &runtime)
	Ordering.installPairs(into: &runtime)
	ArrayMutation.installComposers(into: &runtime)
	CodeIntrospection.installRaku(into: &runtime)
	SubscriptAdverbs.installDeclaredForms(into: &runtime)
	HashMethods.installConversions(into: &runtime)
	ObjectForms.installItemForm(into: &runtime)
	NativeArrays.installForms(into: &runtime)
	ProcessVariables.installKernelBits(into: &runtime)
	ShapedForms.install(into: &runtime)
	Logarithms.install(into: &runtime)
	Trigonometry.install(into: &runtime)
	NumberTheory.install(into: &runtime)
	BaseConversions.install(into: &runtime)
	SleepAndRandom.installSeed(into: &runtime)
	ComplexNumbers.install(into: &runtime)
	ComplexForms.install(into: &runtime)
	SignatureIntrospection.install(into: &runtime)
	ListFormatting.installRoutine(into: &runtime)
	TextForms.installRoutine(into: &runtime)
	CodeIntrospection.installCandidates(into: &runtime)
	Captures.installViews(into: &runtime)
	VariableForms.install(into: &runtime)
	LateForms.installOperatorTypes(into: &runtime)
	// After every routine it describes is registered; it registers none.
	RoutineDescriptions.install(into: &runtime)
	// A type with methods only, after everything that numbers matter to.
	Ordering.installEndian(into: &runtime)
	// What classes derived from the built-in types ask of them.
	HashMethods.installDerivedForms(into: &runtime)
	LateForms.installRefusedConstructors(into: &runtime)
	AttributeForms.install(into: &runtime)
	ListMethods.installCount(into: &runtime)
	CodeIntrospection.installPackage(into: &runtime)
	Enumerations.install(into: &runtime)
	DelegationSelectors.install(into: &runtime)
	LateForms.installPun(into: &runtime)
	CharacterMethods.installTitleCase(into: &runtime)
	ListFormatting.installSingleForm(into: &runtime)
	MetaIntrospection.install(into: &runtime)
	ListFormatting.installPairForms(into: &runtime)
	MetaIntrospection.installRaku(into: &runtime)
	LateForms.installLineEnding(into: &runtime)
	JunctionMethods.installDefined(into: &runtime)
}
