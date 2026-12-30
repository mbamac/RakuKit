// The code generator: syntax tree to bytecode. This file holds the
// generator's state, registers, scopes and statements; expressions are in
// `CodeGenerator+Expressions.swift`, routines, closures and what else gets a
// frame of its own in `CodeGenerator+Routines.swift`.
//
// Registers are handed out like a stack. A scope takes one register per
// variable when it is entered and gives them back when it is left; an
// expression takes temporaries above whatever is live and gives them back
// when it is done. The arguments of a call are therefore always the topmost
// registers in use, which is what the call instructions require.
//
// One code object is assembled at a time. A routine or a block used as a
// value is a code object of its own: the state of the function around it is
// put aside, the nested function is generated to its end, and the outer one
// is taken up again. A variable of an outer function is reached as a capture;
// see `locate`.

import RakuKitCore
import RakuKitSyntax

struct CodeGenerator {
	/// What a function being generated is.
	enum FunctionKind {
		/// The mainline of the unit.
		case unit
		/// A routine: `return` returns from it, and it has its own `$/`
		/// and `$!`.
		case routine
		/// A block used as a value.
		case block
		/// A block or statement that runs at a moment of the program's
		/// life instead of where it stands: `END`, `INIT`, `BEGIN`.
		case phaser
		/// A `CATCH` or `CONTROL` block: it takes what was thrown as its
		/// one argument and as its topic, has a `$!` and a `$/` of its
		/// own, and ends by telling whether it has dealt with it.
		case handler
	}

	/// Where the function being generated finds a variable.
	enum Location {
		/// In a register of its own frame.
		case register(Register)
		/// Among the values its closure captured.
		case capture(Int)
		/// An object that exists while the code is generated: the storage
		/// a variable of the program was given for code that runs while
		/// the program is read.
		case constant(Value)
	}

	/// A loop around the code being generated, in the same frame.
	struct LoopContext {
		/// The label that names the loop; nil for a loop without one.
		let label: Value?
		/// Where a turn starts again, ends early, and where the loop is
		/// left.
		let redo: Label
		let next: Label
		let last: Label
		/// Number of `CONTROL` blocks whose scope was open, in this frame,
		/// where the loop starts. A jump from under one more has to be
		/// thrown, so that the block sees it.
		let controlHandlers: Int
		/// Number of scopes with something to do when they are left that
		/// were open, in this frame, where the loop starts. A jump from
		/// under more of them leaves those; see `emitJumpLeaving`.
		let leavingDepth: Int
		/// While the body of the loop has `NEXT` phasers: where a `next`
		/// written in the body goes on, in front of them, and the number
		/// of scopes with something to do when they are left that are
		/// open there.
		var nextPhase: (label: Label, leavingDepth: Int)? = nil
		/// The register that tells whether a turn of the loop has started;
		/// nil in a unit without `FIRST` and `LAST`.
		var phaseFlag: Register? = nil
		/// The `LAST` phasers of the body, once they are emitted: where
		/// they start, and where they go on when they are done.
		var lastPhase: (section: Label, resume: Label)? = nil
	}

	/// Where a `when` or `default` statement goes once its block has run:
	/// the end of the block it is a statement of, whose value its own
	/// block gave.
	struct SucceedTarget {
		let label: Label
		let register: Register
		/// As in `LoopContext`: the count where the label belongs.
		let leavingDepth: Int
	}

	/// A scope, open in the function being generated, that has something
	/// to do when it is left: put back what `temp` and `let` localized in
	/// it, run the blocks its variables were declared with (`will leave`).
	/// The code object gets a range of instructions for it with leave
	/// actions, so every way out of the scope has to say that it leaves:
	/// a jump out of it is `leaveTo`, a return from under it
	/// `leaveReturn`.
	struct LeavingScope {
		/// The register of the list `temp` and `let` add to.
		let list: Register
		/// The first of the registers that hold the closures of the
		/// `will leave` blocks, and how many are taken so far.
		let phasers: Register
		let phaserCount: Int
		var usedPhasers = 0
		/// The closures made so far, each with the register of the
		/// variable it is called with, when it runs and where its keyword
		/// stands, in the order of the declarations.
		var actions: [(closure: Register, argument: Register, flags: LeaveInfo.Flags, position: Int)] = []
		/// Set for an entry that is no scope with leave actions but the
		/// range of a handler for warnings (`openWarningRange`): the
		/// register that holds the mark while the frame is inside the
		/// range. A jump out of the range takes the mark out; nothing
		/// else of this structure is used for such an entry.
		var warningMark: Register? = nil
	}

	/// A `when` or `default` block around the code being generated, in
	/// the same frame.
	struct WhenContext {
		/// Where `proceed` goes on: behind the statement.
		let proceed: Label
		/// Where `succeed` goes on, and the register its value goes to.
		let succeed: SucceedTarget
		/// Number of `CONTROL` blocks whose scope was open, in this frame,
		/// where the block starts; see `LoopContext.controlHandlers`.
		let controlHandlers: Int
		/// As in `LoopContext`: the count where the statement stands.
		let leavingDepth: Int
	}

	/// An `INIT` construct after its code has been generated.
	struct InitPhaser {
		/// Where its keyword stands.
		let position: Int
		/// The closure, made while compiling, with stand-ins for what the
		/// construct uses of the code around it.
		let closure: Value
		/// The cell its value is kept in for the code that reads it.
		let cell: Value
		/// The names of what it captured, in capture order.
		let captureNames: [String]
		/// The scope it stands in; nil when that is not known.
		let scope: ScopeID?
	}

	// Everything that belongs to one function being generated. The fields
	// of the function at hand are properties of the generator itself; this
	// is the form in which the functions around it wait.
	struct FunctionState {
		var builder: CodeBuilder
		var nextRegister: Int
		var scopeChain: [ScopeID]
		var variableRegisters: [ScopeID: [String: Register]]
		var kind: FunctionKind
		var captureIndices: [String: Int]
		var captureNames: [String]
		var hiddenError: Register?
		var argumentsRegister: Register?
		var functionName: String
		var loops: [LoopContext]
		var openControlHandlers: Int
		var succeedTargets: [SucceedTarget]
		var handlerGroupCount: Int
		var returnsThroughToken: Bool
		var valueIsUnread = false
		var blockValueIsUnread = false
		var whenContexts: [WhenContext] = []
		var leaveTargets: [SucceedTarget] = []
		var leavingScopes: [LeavingScope] = []
	}

	// The name under which the activation token of a routine is found by
	// the blocks nested in it. It is looked up and captured like a variable,
	// and no variable of a program can have this name.
	static let returnTokenName = "return token"

	let source: Source
	let environment: CompilerEnvironment
	var builder: CodeBuilder
	// The first register not in use.
	var nextRegister = 0
	// The scopes around the code being generated, innermost last, as far
	// out as the function being generated reaches.
	var scopeChain: [ScopeID] = []
	var variableRegisters: [ScopeID: [String: Register]] = [:]
	var functionKind = FunctionKind.unit
	// The variables of outer functions this function has captured so far:
	// the capture index of each, and their names in index order.
	var captureIndices: [String: Int] = [:]
	var captureNames: [String] = []
	// The container that stands in for `$!` in a function that catches or
	// rethrows exceptions while the program never names the variable.
	var hiddenError: Register?
	// In a `proto` with a body of its own, the register of the record of
	// the arguments it was called with, which `{*}` dispatches on. Nil in
	// every other function: a `{*}` there has no dispatcher.
	var argumentsRegister: Register?
	// The name of the function being generated, for messages.
	var functionName = ""
	// The functions around the one being generated, outermost first.
	var enclosing: [FunctionState] = []
	// The parameters that can be assigned to and bound (`is copy`,
	// `is rw`), by the scope that declares them. Every other parameter is
	// a value: an assignment to it is refused when it is compiled.
	var writableParameters: [ScopeID: Set<String>] = [:]
	// The scalar parameters of a native type that are not declared
	// `is copy` or `is rw`, by the scope that declares them: an assignment
	// to one is an error of the compilation.
	var readonlyNativeParameters: [ScopeID: Set<String>] = [:]
	// The named routines each scope entered so far declares, by name, as
	// they are written: what a call by name is checked against while it is
	// compiled.
	var routineDeclarations: [ScopeID: [String: [RoutineDeclaration]]] = [:]
	// Whether a routine in which a name steps to its caller needs the
	// context of the calling place (`readsCallerContext`), by where its
	// body starts: asked at every call of the routine by name, answered
	// by a walk of its body once.
	var callerContextReaders: [Int: Bool] = [:]
	// The variables declared with a native type, by the scope that
	// declares them: they cannot be bound.
	var nativeVariables: [ScopeID: Set<String>] = [:]
	// The variables declared as arrays of a native type (`my int @a`), by
	// the scope that declares them: an assignment to one of their elements
	// stores into the array at once (`emitNativeElementStore`).
	var nativeArrayVariables: [ScopeID: Set<String>] = [:]
	// Where the assignment starts that is a statement whose value nobody
	// reads, while that statement is compiled; -1 otherwise. The element
	// such an assignment stores into is needed only until the store
	// (`CodeBuilder.emitElementForStore`).
	var unreadAssignmentStart = -1
	// Set while the element of such an assignment is asked for.
	var storeResultIsUnread = false
	// Those of them, and the parameters, that are declared `int`: their
	// arithmetic wraps around at 64 bits.
	var nativeIntVariables: [ScopeID: Set<String>] = [:]
	// The scalar variables declared with exactly one of the types `Int`,
	// `Num`, `Rat` and `Complex`, or with the native `int` or `num`, by
	// the scope that declares them, with that type: a number literal of
	// another kind is never assigned to one (`checkLiteralAssignment`).
	var numericVariables: [ScopeID: [String: String]] = [:]
	// The dynamic variables of the scopes entered and not yet left: what
	// the code object will say about each once the end of its scope is
	// known.
	var dynamicScopes: [ScopeID: [(name: Symbol, register: Register, start: Label, isBoxed: Bool, isLexicalOnly: Bool)]] = [:]
	// The variables declared `is dynamic`, by the scope that declares
	// them, for every scope entered and not yet left: what a lookup
	// through `CALLER::` or `DYNAMIC::` may find in the frame it is
	// written in.
	var declaredDynamicNames: [ScopeID: Set<String>] = [:]
	// The names the unit binds through `CORE::`, each as it is kept in
	// the scope of the unit; see `coreBindingKey`. Empty in nearly every
	// unit, and nothing more is asked then.
	var coreBoundNames: Set<String> = []
	// True in a unit in which a binding names its target at run time
	// down to the last part, so that it may bind any name of the
	// library: a routine of the library named as a value is asked for
	// what the program has bound to it; see `emitLibraryNameAsBound`.
	// False in nearly every unit, and nothing more is asked then.
	var asksLibraryBindings = false
	// True in a unit in which a name steps from a calling frame to a
	// scope around it (`CALLER::OUTER::`), and in a text compiled from
	// such a unit: every scope keeps a view of what it declares; see
	// `emitScopeView`. False in nearly every unit, and nothing more is
	// asked then.
	var keepsScopeViews = false
	// The closures of the `END` blocks compiled so far, each with the
	// position of its keyword. They are compiled in the order the generator
	// reaches their scopes, which is not the order they are written in: a
	// routine is compiled when its scope is entered, before the blocks that
	// stand beside it. They are queued in the runtime, in source order,
	// once the whole unit has compiled.
	var endPhasers: [(position: Int, closure: Value)] = []
	// The positions of the `END` keywords already compiled.
	var compiledEndPhasers: Set<Int> = []
	// The names of the variables the unit binds with `:=` anywhere. Only a
	// variable with one of these names can be kept in a cell; a unit that
	// binds nothing never looks further.
	var boundNames: Set<String> = []
	// Where the unit stores into a variable named with a package
	// (`TreeSurvey.storedPackageVariablePlaces`): there the name declares
	// its variable when the code runs; where it is only read it does not.
	var storedPackagePlaces: Set<Int> = []
	// The parameters written with `$` and declared `is raw` or `is rw`,
	// by the scope that declares them: each stands for the container that
	// was passed, somebody else's, and is handed on like a variable bound
	// with `:=`. A unit without such a parameter never looks further.
	var keptArgumentParameters: [ScopeID: Set<String>] = [:]
	// Those of them declared `is raw`: they take an argument that is no
	// container too, so an assignment to one may meet a value. A unit
	// without such a parameter never looks further.
	var rawParameters: [ScopeID: Set<String>] = [:]
	// Whether a variable bound with `:=`, and a name without a sigil, is
	// handed on through the instruction that asks a container which runs
	// code when it is read (a `Proxy`) for what it holds now. False until
	// a unit is generated, and in the units of the core library.
	var handsContainersOut = false
	// True while a variable is loaded whose container is read by the very
	// next instruction (`emitValue`): that read asks such a container
	// itself, so the load does not.
	var containerIsReadNext = false
	// True while `emitValue` is entered for an operand whose user takes a
	// list and the same list as one item for the same thing: a `$.name`
	// there is the call alone (`emitSelfItemValue`). Meant for that very
	// operand and for nothing nested in it.
	var selfItemIsReadNext = false
	// Set while the parameters of a list declared with `=` are finished
	// (`my ($a where 2) = 3`): a condition that refuses a value fails as
	// an assignment to the variable does, not as the binding of a call.
	var conditionsFailAsAssignment = false
	// Set for the next method whose invocant is declared: it is written
	// as a value inside a method and takes any invocant.
	var invocantTakesAnything = false
	// Where the `$.name` stands that the body of the routine being
	// generated ends in, when the end of the routine makes it an item; -1
	// for every other body. See `endingSelfItem`.
	var routineResultStart = -1
	// The variables kept in a cell, by the scope that declares them, for
	// every scope entered and not yet left in any function being generated.
	// See `isBoxed`.
	var boxedVariables: [ScopeID: Set<String>] = [:]
	// Number of scopes made up so far to give `$_` another meaning for a
	// stretch of code. Their identifiers are negative, which no scope of
	// the environment has.
	var topicScopeCount = 0
	// The name of the module whose unit is being generated; nil for the
	// unit of a program. The unit of a module hands the routines it
	// exports to the runtime at its entry.
	var exportingModule: String?
	// Whether the unit of a program leaves its named routines with the
	// runtime for the units compiled after it. A text compiled while a
	// program runs does not: its routines end with it.
	var leavesRoutinesToSession = true
	// The loops around the code being generated that run in the frame of
	// the function being generated, innermost last.
	var loops: [LoopContext] = []
	// Number of scopes with a `CONTROL` block that are open in the
	// function being generated.
	var openControlHandlers = 0
	// The blocks a `when` or `default` can leave, innermost last, in the
	// function being generated.
	var succeedTargets: [SucceedTarget] = []
	// The `when` and `default` blocks around the code being generated
	// that run in the frame of the function being generated, innermost
	// last: what a `succeed` or `proceed` written there leaves by a jump.
	var whenContexts: [WhenContext] = []
	// The blocks around the code being generated that run where they
	// stand, in the frame of the function being generated, innermost
	// last: the end of each and the register of its value. This is what
	// `leave` leaves; with none, it leaves the function itself.
	var leaveTargets: [SucceedTarget] = []
	// Whether `leave` is written anywhere in the code being compiled.
	// Only then is a block asked whether it holds one; a unit without
	// the word never looks.
	var leaveIsUsed = false
	// The scopes with something to do when they are left that are open
	// in the function being generated, innermost last.
	var leavingScopes: [LeavingScope] = []
	// Whether any scope of the code being compiled has something to do
	// when it is left. Only then is a scope asked; a unit without `temp`,
	// `let` and `will` never looks.
	var scopesAreLeft = false
	// Whether a variable is declared with `state` anywhere in the code
	// being compiled. Only then are the blocks of a scope looked through
	// for one when the scope is entered.
	var stateIsDeclared = false
	// The hash variables the code declares with a key type, by the
	// position of the name in the declaration; see
	// `TreeSurvey.keyTypedHashes`.
	var keyTypedHashes: [Int: TypeConstraint] = [:]
	// Whether `FIRST` or `LAST` is written anywhere in the code being
	// compiled. Only then does a loop keep a register that tells whether
	// a turn of it has started.
	var loopPhasersAreUsed = false
	// That register of the loop whose head is being emitted, from the
	// start of the loop until its body is entered (`enterLoop`).
	var pendingLoopFlag: Register?
	// Set when a loop is entered and taken by the first block emitted
	// after that: the body of the loop.
	var loopBodyIsNext = false
	// Set right before the statements of a block are emitted that is the
	// body of the innermost loop; `emitScopeBody` takes the word and
	// clears it.
	var scopeIsLoopBody = false
	// Number of `try` constructs around the code being generated, in the
	// text: a call written under one throws the `Failure` it gives, as
	// under `use fatal`. It follows the text, not the frames.
	var tryDepth = 0
	// Where the expression starts whose value is about to be tested for
	// truth or definedness: a call there may give a `Failure` without
	// throwing it, whatever `use fatal` says.
	var fatalExemptPosition = -1
	// The cells that keep the values `FIRST` phasers gave, by where the
	// keyword of each stands.
	var firstValueCells: [Int: Value] = [:]
	// The loops whose bodies are complete and had `LAST` phasers, until
	// the code behind each loop is emitted: the register that tells
	// whether a turn ran, where the phasers start and where they go on,
	// and how many functions were around the one the loop stands in.
	var finishedLoopPhases: [(flag: Register, section: Label, resume: Label, depth: Int)] = []
	// The cells of the constants computed so far, by where each
	// declaration stands; see `constantCell`.
	var constantCells: [Int: Value] = [:]
	// The declarations among them whose computation has been emitted.
	var computedConstants: Set<Int> = []
	// Set right before a statement is emitted whose value, if it is a
	// loop, is read: the statements between parentheses or brackets, and
	// what `do` and `try` govern. A loop then gives the values of its
	// turns; any other loop gives `Nil`, the last statement of a routine
	// or a block included. `emitStatement` takes the word and clears it,
	// so it never reaches a statement nested in the one it was meant for.
	var loopValueIsRead = false
	// Said together with `loopValueIsRead` to the loop of `lazy for`: the
	// value of a turn is handed to whoever reads the sequence the loop
	// produces for (`take-rw`), not added to a list. The loop takes the
	// word when it starts (`beginLoopValues`).
	var loopTurnsAreTaken = false
	// The loop that took that word: the registers of its values and the
	// number of functions around the one it is in, which tells it from a
	// loop of a function nested in its body.
	var takenLoopWindow: (depth: Int, register: Register)?
	// Number of scopes with handler blocks the function being generated
	// has had so far: each is a group of handlers in its code.
	var handlerGroupCount = 0
	// True in a routine whose `return` has to go the long way, as a
	// control exception, because a `CONTROL` block of its frame may want
	// to see it.
	var returnsThroughToken = false
	// The label objects made so far, by the scope that declares the label
	// and its name. A label is one object for the whole program: a jump
	// names it, and the loop it stands in front of is found by it.
	var labelObjects: [ScopeID: [String: Value]] = [:]
	// The `INIT` constructs compiled so far, in the order the generator
	// reached them; the unit runs them, in source order, before its first
	// statement.
	var initPhasers: [InitPhaser] = []
	// The cell that holds the value of each, by the position of its
	// keyword.
	var initCells: [Int: Value] = [:]
	// The names of the variables the `INIT` constructs of the unit use.
	// A variable of such a name in a scope other than the unit's starts
	// out, each time its scope is entered, with what the construct left
	// in storage that exists before the program runs; see
	// `emitVariableStorage`. Empty in a unit without the construct.
	var initVariableNames: Set<String> = []
	// Set by whoever emits the statements of a handler block, right
	// before: where the code goes on when a `CATCH` or `CONTROL` written
	// directly in those statements has dealt with what they threw. The
	// handler block has then dealt with its own exception too. Read and
	// cleared by the scope it is meant for.
	var handlerCaughtTarget: Label?
	// In a generator that compiles a `BEGIN` construct: the scope the
	// construct stands in. The names of the program around it are found
	// from there; see `compileTimeLocation`. Nil in the generator of a
	// unit.
	var compileTimeScope: ScopeID?
	// True in the generator of a text compiled while a program runs, as a
	// block of the code that had it compiled (`EVAL`). The names of that
	// code are found like those around a `BEGIN` construct, as constants:
	// here they are the very containers the running code holds.
	var isEvaluatedText = false
	// Set right before the statements of a block are emitted whose value
	// nobody reads: the last of them is then a statement nobody reads
	// the value of, like the ones before it. `emitStatements` takes the
	// word and clears it, so it never reaches a list of statements it
	// was not meant for.
	var valueIsUnread = false
	// What the statement being emitted says about the blocks it runs
	// where it stands: whether nobody reads their value. `emitBlock`
	// asks it. A function starts out with false: the value of its last
	// statement is what it returns.
	var blockValueIsUnread = false
	// True for the unit of a script: the value of its last statement is
	// read by nobody. A unit evaluated for a host hands that value over.
	var unitValueIsUnread = false
	// True for the unit of a script that declares `MAIN` in its outermost
	// scope: the unit enters it behind its last statement; see
	// `emitMainEntry`.
	var entersMain = false
	// The class whose body, methods or default values are being generated;
	// nil outside of any class. It follows the text, not the frames: a
	// block or a routine nested in a method still belongs to the class.
	var currentClass: TypeID?
	// The types the runtime gave the classes of the unit, by the position
	// of each name in its declaration. They are declared before any code
	// is generated; see `declareClasses`.
	var classTypes: [Int: TypeID] = [:]
	// The traits of the program written on declarations that only
	// announce a class, by the position of the name in the declaration
	// that defines the class: that one applies them, in front of its own.
	// Filled where the classes are declared; see `declareClasses`.
	var announcedClassTraits: [Int: [CustomTrait]] = [:]
	// The roles named where such a class was only announced, kept for the
	// declaration that defines it the same way.
	var announcedClassRoles: [Int: [TypeConstraint]] = [:]
	// The scopes of packages and classes whose variables, routines and
	// methods were made at the entry of the scope around them, and whose
	// statements are still to come. See `preEnterPackages`.
	var preEntered: Set<ScopeID> = []
	// The routines declared with `our` below a scope that were made at
	// the entry of that scope, ahead of the entry of their own, by where
	// their bodies start. See `emitNestedPackageRoutines`.
	var earlyPackageRoutines: Set<Int> = []
	// The methods declared with `my` or `our` whose code was put in their
	// registers at the entry of the body of a class or a role, by the
	// position their bodies start at. One declared anywhere else is made
	// where it stands (`emitMethodValue`).
	var filledMethodHomes: Set<Int> = []
	// The named methods that are statements of the body of a class by
	// themselves, by the position their bodies start at: nobody reads the
	// value of such a declaration (`usesValue(ofMethodAt:)`).
	var methodStatements: Set<Int> = []
	// The methods declared directly in the body of a class or a role, by the
	// position their bodies start at, and what was found inside the methods
	// of the class being generated; see `CodeGenerator+NestedMethods.swift`.
	var directMethodPlaces: Set<Int> = []
	var nestedMethods: NestedMethods?
	// The roles a class names as parents (`class A is R`), by the position
	// of the name of the class: the class that stands in for each is given
	// what the role brings in front of the body of the class.
	var roleParents: [Int: [TypeID]] = [:]
	// The roles declared with parents (`role R is P`) whose parents the
	// runtime has not been told yet: a parent may be a class of the unit,
	// which is declared after the roles. See `settleRoleParents`.
	var pendingRoleParents: [(role: TypeID, declaration: RoleDeclaration, outer: ScopeID)] = []

	// The name `self` is found under, like a variable: a register of the
	// method, and a capture of the blocks nested in it. No variable of a
	// program can have this name.
	static let selfName = "self"

	// The name the class a role is being composed into is found by in the
	// body of the role: the first parameter of that code. No variable of a
	// program has a name with a space.
	static let composingClassName = "composing class"

	// The roles and subsets of the unit, by where their names stand, and
	// the declarations of every role by its type: several under one name
	// are the candidates of one role.
	var roleTypes: [Int: TypeID] = [:]
	// The code of the body of each role declaration, by the same place:
	// what tells the runtime which body of the role a declaration is. The
	// code is rooted for the rest of the generation.
	var roleBodyCode: [Int: ObjRef] = [:]
	var subsetTypes: [Int: TypeID] = [:]
	// The subsets, by the same place, that were given what stands in
	// front of their condition already: the traits of the program, and
	// the arguments of a role as a condition. Emitted once, at the entry
	// of the scope or where the declaration stands, whichever comes
	// first in the code.
	var settledSubsets: Set<Int> = []
	// The subsets met at the entry of a scope whose traits are still to
	// be called there, each with the number of functions around the one
	// that met it (`emitPendingSubsetTraits`).
	var pendingSubsetTraits: [(declaration: SubsetDeclaration, depth: Int)] = []
	var roleDeclarations: [UInt32: [RoleDeclaration]] = [:]
	// The role whose body is the function being generated, from the start
	// of that function until its members are emitted.
	var pendingRole: RoleDeclaration?
	// True while the method being generated is a private one: it is called
	// from the class it belongs to and those it trusts, which name it, and
	// no search hands it out as a value to call with a foreign invocant.
	var generatesPrivateMethod = false
	// The name the runtime keeps the named routines of the unit under for
	// the units compiled after it.
	var sessionModuleName = Compiler.sessionModule
	// True in the generator of a unit of the core prelude: a class named
	// with `Compiler.coreExtensionPrefix` gives its methods to the type
	// named behind the prefix.
	var extendsCoreTypes = false
	// The enumerations of the unit, by where their names stand.
	var enumTypes: [Int: TypeID] = [:]
	// Their names as written, known before the runtime is told about the
	// enumerations themselves, and the keys of each by its type: a class
	// that composes one is built before the keys are given.
	var unitEnumNames: Set<String> = []
	var unitEnumKeys: [UInt32: [String]] = [:]
	// Those of them whose keys are words without values of their own: the
	// value of such a key can be made before the enumeration is given its
	// keys in order (`emitEarlyEnumKey`).
	var plainUnitEnums: Set<UInt32> = []
	// The subsets of the unit declared without a condition whose base is
	// one of the types a number literal is told apart by, each with that
	// type: a literal of another kind can be refused while compiling.
	var unrefinedSubsets: [String: String] = [:]
	// The return type each routine around the code being generated wrote
	// in its signature, innermost last; nil for a routine that wrote none.
	var returnTypes: [TypeConstraint?] = []
	// Whether each routine around the code being generated gives back what
	// it returns as it is, a container included (`is raw`), innermost
	// last. Alongside `returnTypes`.
	var rawReturns: [Bool] = []
	// The value each routine around the code being generated always
	// returns (`--> 42`), innermost last; nil for a routine that wrote
	// none. Alongside `returnTypes`.
	var returnValues: [ReturnValue?] = []
	// The types the variables that are bound somewhere were declared
	// with, by the scope that declares them: a binding checks what it
	// binds against the type.
	var boundVariableTypes: [ScopeID: [String: TypeConstraint]] = [:]
	// The same for the type of the keys of a hash variable declared with
	// one (`my %h{Int}`).
	var boundVariableKeyTypes: [ScopeID: [String: TypeConstraint]] = [:]
	// Number of classes without a name declared so far, for their names.
	var anonymousClassCount = 0
	// The types the bodies written with `augment` add to, by where the
	// name stands in each; see `declareAugmentations`.
	var augmentedTypes: [Int: TypeID] = [:]
	// The bodies nobody wrote (`TypeAugmentation.isImplicit`) that add
	// nothing, by where they stand: their class was complete already.
	var skippedAugmentations: Set<Int> = []
	// The names of the private methods the unit gives each of its classes,
	// by the number of the type: the ones the class declares, the ones of
	// its roles and the ones bodies written with `augment` add. A class in
	// `openPrivateNames` does a role the unit does not show, so the list
	// is not all it may have. See `notePrivateParts`.
	var privateNames: [UInt32: Set<String>] = [:]
	var openPrivateNames: Set<UInt32> = []
	// The types the unit declares with the word `grammar`, by number.
	var grammarTypes: Set<UInt32> = []
	// The packages that are no types and that a class trusts, by the
	// number of the class: their full names. See `declareTrust`.
	var trustedPackages: [UInt32: Set<String>] = [:]
	// The attributes such bodies add that this generator has declared in
	// the runtime, by where each stands.
	var augmentedAttributes: Set<Int> = []
	// True while the members of such a body are given to their type: they
	// go through the natives that add to a type whose declaration is
	// complete.
	var isAugmenting = false
	// The classes and the bodies that add to a type which stand where the
	// entry of the unit does not reach (in a routine, in a block), by where
	// the name stands in each; see `CodeGenerator+Early.swift`.
	var remoteTypePlaces: Set<Int> = []
	// What such declarations give their types that needs nothing of the
	// code around them, in the order they were generated.
	var earlyBuilds: [EarlyBuild] = []
	// The one of them whose members are being generated, if any.
	var recordingEarly: Int?

	init(source: Source, environment: CompilerEnvironment) {
		self.source = source
		self.environment = environment
		builder = CodeBuilder(name: source.name, parameterCount: 0)
		builder.sourceName = source.name
	}

	// MARK: Errors

	func notYetImplemented(_ feature: String, at position: Int) -> SyntaxError {
		SyntaxError(.notYetImplemented(feature: feature), at: position, in: source)
	}

	func internalError(_ problem: String, at position: Int) -> SyntaxError {
		SyntaxError(.adHoc(payload: problem), at: position, in: source)
	}

	// MARK: Types

	// The type a name stands for. The generator asks the runtime it was
	// handed, not the environment: while code is generated the runtime is
	// the generator's to use, and nobody else's.
	//
	// A class of the unit is found by the scopes first, as a name is: the
	// runtime knows it under its name with the packages around it.
	func typeID(named name: String, _ runtime: borrowing Runtime) -> TypeID? {
		typeID(named: name, from: lexicalScope, runtime)
	}

	func typeID(named name: String, from scope: ScopeID, _ runtime: borrowing Runtime) -> TypeID? {
		if name.hasPrefix("OUR::") || name.hasPrefix("GLOBAL::") {
			// A type named through its package, whatever the scopes
			// around the place call by the rest of the name.
			return packageTypeID(named: name, from: scope, runtime)
		}
		if let declared = environment.declaredClass(named: name, from: scope) {
			return declared
		}
		// A type parameter of a role is no type the generator knows: a
		// type of the same name further out is not the one meant.
		if environment.isTypeCapture(named: name, from: scope) {
			return nil
		}
		let type = runtime.findType(named: name)
		// The type of the runtime's own data cells has a name, but not one
		// a program can use.
		return type == .storage ? nil : type
	}

	// MARK: Registers

	mutating func allocate(_ count: Int = 1, at position: Int) throws -> Register {
		// The limit of the instruction format, reported here so that a huge
		// program gets an error instead of stopping the process.
		guard nextRegister + count <= Int(UInt16.max) else {
			throw internalError("The program needs more registers than one block of code can have", at: position)
		}
		let first = Register(nextRegister)
		nextRegister += count
		builder.reserveRegisters(nextRegister)
		return first
	}

	mutating func release(to mark: Int) {
		nextRegister = mark
	}

	// MARK: Variables

	static func localRegister(_ name: String, _ chain: [ScopeID], _ registers: [ScopeID: [String: Register]]) -> Register? {
		var index = chain.count - 1
		while index >= 0 {
			if let register = registers[chain[index]]?[name] {
				return register
			}
			index -= 1
		}
		return nil
	}

	// Finds a variable by its name with sigil. The nearest scope that
	// declares the name decides, as in the language.
	//
	// A variable of the function being generated is in one of its
	// registers. A variable of a function around it becomes a capture: the
	// function around says where it has the variable (a register, or a
	// capture of its own, which it then gets on the same way), and that
	// goes into this function's code as the source of a new capture.
	mutating func locate(_ name: String) -> Location? {
		if let register = CodeGenerator.localRegister(name, scopeChain, variableRegisters) {
			return .register(register)
		}
		if let index = captureIndices[name] {
			return .capture(index)
		}
		guard !enclosing.isEmpty, let outer = locateEnclosing(name, level: enclosing.count - 1) else {
			return compileTimeLocation(name)
		}
		let index: Int
		switch outer {
		case .register(let register):
			index = builder.capture(register: register)
		case .capture(let outerIndex):
			index = builder.capture(outerCapture: outerIndex)
		case .constant:
			return outer
		}
		captureIndices[name] = index
		captureNames.append(name)
		return .capture(index)
	}

	// In code that runs while the program is read, a name the code does
	// not declare itself belongs to the program around it, whose frames do
	// not exist yet. The environment keeps storage for such a variable, an
	// object every function of that code can hold as a constant, so no
	// capture is needed to reach it.
	func compileTimeLocation(_ name: String) -> Location? {
		guard let scope = compileTimeScope, let storage = environment.compileTimeStorage(of: name, from: scope) else {
			return nil
		}
		return .constant(storage)
	}

	mutating func locateEnclosing(_ name: String, level: Int) -> Location? {
		if let register = CodeGenerator.localRegister(name, enclosing[level].scopeChain, enclosing[level].variableRegisters) {
			return .register(register)
		}
		if let index = enclosing[level].captureIndices[name] {
			return .capture(index)
		}
		guard level > 0, let outer = locateEnclosing(name, level: level - 1) else {
			return nil
		}
		let index: Int
		switch outer {
		case .register(let register):
			index = enclosing[level].builder.capture(register: register)
		case .capture(let outerIndex):
			index = enclosing[level].builder.capture(outerCapture: outerIndex)
		case .constant:
			return outer
		}
		enclosing[level].captureIndices[name] = index
		enclosing[level].captureNames.append(name)
		return .capture(index)
	}

	static func declaringScope(_ name: String, _ chain: [ScopeID], _ registers: [ScopeID: [String: Register]]) -> ScopeID? {
		var index = chain.count - 1
		while index >= 0 {
			if registers[chain[index]]?[name] != nil {
				return chain[index]
			}
			index -= 1
		}
		return nil
	}

	// Tells whether a variable is kept in a cell.
	//
	// A variable the program binds with `:=` can come to stand for another
	// container at any time, and every closure that captured it before has
	// to see that. Captures are copies, so such a variable is not the
	// container itself but a cell that holds it: the register and the
	// captures hold the cell, binding replaces what the cell holds, and
	// every use reads the cell first. The cell has the shape of a `Scalar`,
	// so reading it is the instruction that reads a container; it never
	// leaves the code that loads the variable.
	//
	// Variables nobody binds, which is nearly all of them, are not touched
	// by any of this.
	func isBoxed(_ name: String) -> Bool {
		guard boundNames.contains(name) else {
			return false
		}
		if let scope = CodeGenerator.declaringScope(name, scopeChain, variableRegisters) {
			return boxedVariables[scope]?.contains(name) ?? false
		}
		var level = enclosing.count - 1
		while level >= 0 {
			if let scope = CodeGenerator.declaringScope(name, enclosing[level].scopeChain, enclosing[level].variableRegisters) {
				return boxedVariables[scope]?.contains(name) ?? false
			}
			level -= 1
		}
		return false
	}

	// Puts what a located variable stands for into a register: its
	// container, its array, or, for a variable bound to a value, the value.
	mutating func emitLoadVariable(_ name: String, _ location: Location, into target: Register) {
		emitLoad(location, into: target)
		let handsOut = handsContainersOut && !containerIsReadNext
		containerIsReadNext = false
		guard handsOut || isBoxed(name) else {
			return
		}
		if isBoxed(name) {
			builder.emit(.decont, target, target)
			if handsOut {
				// What the variable is bound to goes on as it is, also to
				// code that reads containers by itself.
				builder.emit(.handOut, target)
			}
		} else if handsContainersOut, let first = name.unicodeScalars.first,
			first != "$" && first != "@" && first != "%" && first != "&", !name.contains(" "), name != CodeGenerator.selfName
		{
			// A name without a sigil stands for whatever it was bound
			// to, a container of somebody else included.
			builder.emit(.handOut, target)
		} else if name == "$_" {
			// The topic is whatever it was given: the element of a loop,
			// the value of a `given`, as they are.
			builder.emit(.handOut, target)
		} else if handsContainersOut, !keptArgumentParameters.isEmpty, keepsArgument(name) {
			// So does a parameter that keeps the container it was
			// passed.
			builder.emit(.handOut, target)
		}
	}

	// The innermost scope of the program around the code being generated;
	// the scopes made up for a topic are passed over.
	var innermostProgramScope: ScopeID? {
		scopeChain.last(where: { $0.rawValue >= 0 })
	}

	// MARK: The topic

	// Gives `$_` another meaning for the code generated until `popTopic`:
	// the value in a register. A loop does this for its turns and a
	// smartmatch for its right side. The variable `$_` of the routine is
	// not touched, so nothing has to be restored, whichever way the code
	// is left; a block made in between captures the new meaning.
	mutating func pushTopic(_ register: Register) {
		topicScopeCount += 1
		let scope = ScopeID(-topicScopeCount)
		scopeChain.append(scope)
		variableRegisters[scope] = ["$_": register]
	}

	mutating func popTopic() {
		leaveScope()
	}

	// The register of a variable the function being generated declares
	// itself.
	func register(of variable: Variable) throws -> Register {
		guard let register = CodeGenerator.localRegister(variable.text, scopeChain, variableRegisters) else {
			throw internalError("Variable '\(variable.text)' has no storage", at: variable.range.lowerBound)
		}
		return register
	}

	// Puts a located variable, as it is, into a register.
	mutating func emitLoad(_ location: Location, into target: Register) {
		switch location {
		case .register(let home):
			builder.emit(.move, target, home)
		case .capture(let index):
			builder.emitLoadCapture(target, index)
		case .constant(let value):
			let pooled = builder.constant(rooted: value)
			builder.emit(.loadConst, target, pooled)
		}
	}

	// A register that holds a located variable: its home, or a new
	// register the capture is loaded into, which lives until the caller
	// releases it.
	mutating func materialize(_ location: Location, at position: Int) throws -> Register {
		switch location {
		case .register(let home):
			return home
		case .capture, .constant:
			let register = try allocate(at: position)
			emitLoad(location, into: register)
			return register
		}
	}

	// `$_`, `$/` and `$!` belong to a routine: a routine that does not
	// name one has none, whatever the code around it declares. Blocks share
	// the variables of the routine or unit they stand in, so the search
	// goes outwards through blocks and ends at the first routine, or at
	// the unit. The block of a handler ends it too: it has its own.
	//
	// Code that runs while the program is read is a block of the program
	// around it: when the search leaves that code without having ended, it
	// goes on among the storage kept for the program's variables.
	mutating func locateRoutineVariable(_ name: String) -> Location? {
		if let register = CodeGenerator.localRegister(name, scopeChain, variableRegisters) {
			return .register(register)
		}
		if functionKind == .unit {
			// The unit of a text compiled while a program runs is a block
			// of the code that had it compiled.
			return isEvaluatedText ? compileTimeLocation(name) : nil
		}
		if functionKind == .routine || functionKind == .handler {
			return nil
		}
		var level = enclosing.count - 1
		while level >= 0 {
			if CodeGenerator.localRegister(name, enclosing[level].scopeChain, enclosing[level].variableRegisters) != nil {
				// Found before a routine ended the search: the ordinary
				// lookup reaches it, and makes the captures on the way.
				return locate(name)
			}
			let kind = enclosing[level].kind
			if kind == .unit {
				return isEvaluatedText ? compileTimeLocation(name) : nil
			}
			if kind == .routine || kind == .handler {
				return nil
			}
			level -= 1
		}
		return compileTimeLocation(name)
	}

	// The scope of the program the code being generated stands in: the
	// innermost one entered in the function being generated or, for code
	// that has entered none, in the functions around it.
	var lexicalScope: ScopeID {
		if let scope = innermostProgramScope {
			return scope
		}
		var level = enclosing.count - 1
		while level >= 0 {
			if let scope = enclosing[level].scopeChain.last(where: { $0.rawValue >= 0 }) {
				return scope
			}
			level -= 1
		}
		return compileTimeScope ?? environment.unitScope
	}

	// MARK: Labels

	// The object of the label a name means where it is used. A label is
	// made once, when the generator first needs it, whichever comes first:
	// the loop it names or a jump to it.
	mutating func labelObject(_ name: String, usedAt position: Int, _ runtime: inout Runtime) -> Value? {
		guard let scope = environment.labelScope(of: name, from: lexicalScope, before: position) else {
			return nil
		}
		if let made = labelObjects[scope]?[name] {
			return made
		}
		var line = 0
		if let declared = environment.label(named: name, in: scope) {
			line = source.line(at: declared.nameRange.lowerBound)
		}
		let label = runtime.makeLabel(name: name, file: source.name, line: line)
		// Held by the scope of roots of the whole generation.
		runtime.heap.protect(label)
		labelObjects[scope, default: [:]][name] = label
		return label
	}

	// The container exceptions are stored into in the function being
	// generated: its `$!`, or the stand-in made at its entry.
	mutating func errorContainer(at position: Int) throws -> Register {
		if let location = locateRoutineVariable("$!") {
			return try materialize(location, at: position)
		}
		guard let hiddenError else {
			throw internalError("The code catches an exception but has nowhere to keep it", at: position)
		}
		return hiddenError
	}

	// MARK: Scopes

	// Makes what a scope declares: every container exists from the moment
	// the scope is entered, whether or not its declaration is ever reached,
	// and so does every routine, so that a call can stand in front of the
	// declaration.
	mutating func enterScope(_ scope: ScopeID, _ statements: [Statement], at position: Int, _ runtime: inout Runtime) throws {
		scopeChain.append(scope)
		if preEntered.remove(scope) != nil {
			// The block of a package or a class: everything below was done
			// at the entry of the scope around it.
			return
		}
		// The function prologue may have placed names already: parameters,
		// the topic of a block.
		var registers = variableRegisters[scope] ?? [:]
		// A parameter that the program binds was put in a cell by the
		// function prologue.
		var boxed: Set<String> = boxedVariables[scope] ?? []
		// One walk over the statements of the scope answers everything
		// asked of them from here to the end of the entry.
		let surveyed = TreeSurvey.scopeSurvey(of: statements)
		let types = surveyed.declaredTypes
		// The variables declared `is dynamic`, which the code the scope
		// calls finds by name.
		let dynamicNames = surveyed.dynamicTraitNames
		if let place = surveyed.nativeDefaultPlaces.first {
			try refuseNativeDefault(at: place)
		}
		for variable in environment.declarations(in: scope) where registers[variable.name] == nil {
			switch variable.role {
			case .parameter:
				throw internalError("Parameter '\(variable.name)' has no register", at: position)
			case .routine:
				// Filled in below, once every name of the scope has its
				// register.
				registers[variable.name] = try allocate(at: position)
			case .term:
				// A name without a sigil is kept in a cell, which its
				// declaration fills: a closure made before that shares
				// the cell. One a `use` brought in is its value.
				let register = try allocate(at: position)
				registers[variable.name] = register
				if let imported = environment.importedValue(named: variable.name, in: scope) {
					let pooled = builder.constant(rooted: imported)
					builder.emit(.loadConst, register, pooled)
				} else {
					let cell = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: variable.name)
					builder.emit(.newScalar, register, cell)
				}
			case .variable:
				let register = try allocate(at: position)
				registers[variable.name] = register
				// What cannot be made is reported where the variable is
				// declared, not where its scope starts.
				let declared = variable.range.lowerBound
				// `$_`, `$/` and `$!` are never kept in a cell: the machine
				// and the topic of a loop reach them in their registers.
				let isRoutineVariable = variable.name == "$_" || variable.name == "$/" || variable.name == "$!"
				let type = types[variable.name]
				guard boundNames.contains(variable.name), !isRoutineVariable else {
					try emitVariableStorage(variable, type: type, scope: scope, into: register, at: declared, &runtime)
					if dynamicNames.contains(variable.name) {
						try emitDynamicMark(of: variable.name, in: register, isBoxed: false, type: type, at: declared, &runtime)
					}
					noteDynamicVariable(variable.name, register, isBoxed: false, declaredDynamic: dynamicNames.contains(variable.name), scope: scope, &runtime)
					continue
				}
				// A variable that is bound somewhere: the register gets a
				// cell, and the cell the storage the variable starts with.
				boxed.insert(variable.name)
				if let type {
					// What a binding of the variable is checked against.
					boundVariableTypes[scope, default: [:]][variable.name] = type
				}
				if let keyType = keyTypedHashes[declared] {
					boundVariableKeyTypes[scope, default: [:]][variable.name] = keyType
				}
				let cell = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: variable.name)
				builder.emit(.newScalar, register, cell)
				let mark = nextRegister
				let window = try allocate(2, at: declared)
				builder.emit(.move, window, register)
				try emitVariableStorage(variable, type: type, scope: scope, into: window.advanced(by: 1), at: declared, &runtime)
				builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
				release(to: mark)
				if dynamicNames.contains(variable.name) {
					try emitDynamicMark(of: variable.name, in: register, isBoxed: true, type: type, at: declared, &runtime)
				}
				noteDynamicVariable(variable.name, register, isBoxed: true, declaredDynamic: dynamicNames.contains(variable.name), scope: scope, &runtime)
			}
		}
		// A type parameter declared in the scope by a signature that is
		// bound among its statements (`my (::T $x, T $y) := …`) is a name
		// to the end of the scope: it has a register from the entry on,
		// which holds `Mu` until the binding says what the type is. One
		// the prologue of a function or the binding of a block placed is
		// there already.
		for name in environment.typeCaptures(in: scope) {
			let key = CodeGenerator.typeCaptureName(name)
			if registers[key] == nil {
				let home = try allocate(at: position)
				let unknown = builder.constant(typeObject: .mu)
				builder.emit(.loadConst, home, unknown)
				registers[key] = home
			}
		}
		if !coreBoundNames.isEmpty && scope == environment.unitScope {
			// What the unit binds through `CORE::` is a variable of its
			// outermost scope.
			try emitCoreBindingHomes(into: &registers, boxed: &boxed, at: position, &runtime)
		}
		// In a unit that keeps views of its scopes: the cell of this
		// one, in front of the routines of the scope, which capture it.
		var scopeView: (home: Register, outer: Register)?
		if keepsScopeViews && scope.rawValue >= 0 {
			scopeView = try emitScopeViewHome(of: scope, into: &registers, at: position, &runtime)
		}
		// What the blocks written in the scope keep from one run to the
		// next lives as long as this entry of the scope.
		try emitStateHomes(of: statements, in: scope, into: &registers, at: position, &runtime)
		emitConstantHomes(surveyed.constants, in: registers, &runtime)
		if !surveyed.beginConstants.isEmpty {
			try emitBeginConstantHomes(surveyed.beginConstants, in: registers, at: position, &runtime)
		}
		variableRegisters[scope] = registers
		if !boxed.isEmpty {
			boxedVariables[scope] = boxed
		}
		// The routines a `use` brought into the scope exist already: the
		// runtime keeps them, and the scope gets them as constants.
		for imported in environment.importedRoutines(in: scope) {
			if let register = registers["&" + imported.name] {
				let pooled = builder.constant(rooted: imported.routine)
				builder.emit(.loadConst, register, pooled)
			}
		}
		// A routine an `import` took over from the block of a package of
		// this unit is one routine under two names, and both names get one
		// register: the block finds its name placed when it is entered
		// below, and makes the routine there.
		for imported in environment.localImports(in: scope) {
			if let home = registers["&" + imported.name] {
				variableRegisters[imported.package, default: [:]]["&" + imported.name] = home
			}
		}
		let traited = try emitRoutines(of: scope, surveyed.routines, constants: surveyed.constants, at: position, &runtime)
		if exportingModule == nil && !extendsCoreTypes && !surveyed.routines.isEmpty {
			try emitPackageExportTable(of: scope, surveyed.routines, at: position, &runtime)
		}
		try emitNestedPackageRoutines(of: scope, statements, at: position, &runtime)
		try emitEndPhasers(surveyed.endPhasers, at: position, &runtime)
		try emitInitPhasers(surveyed.initPhasers, &runtime)
		try preEnterRoles(surveyed.packageBlocks, &runtime)
		try preEnterPackages(surveyed.packageBlocks, &runtime)
		try emitConstants(of: scope, surveyed.constants, &runtime)
		try emitEnumValues(of: scope, surveyed.enums, &runtime)
		try emitEnumRoles(surveyed.enums, &runtime)
		// The traits of the routines of the scope come last: an argument
		// of a trait may name a constant or a value of an enumeration.
		for entry in traited {
			try emitRoutineTraits(entry.declaration, on: entry.object, &runtime)
		}
		if let scopeView {
			// Once everything the scope declares exists.
			try emitScopeView(of: scope, home: scopeView.home, outer: scopeView.outer, at: position, &runtime)
		}
	}

	// A dynamic variable is in scope, for the code this one calls, from
	// here to the end of its scope; the code object is told when the scope
	// is left.
	//
	// `declaredDynamic` says that the variable was declared `is dynamic`:
	// it is found under its plain name (`$CALLER::x`, `$DYNAMIC::x`).
	//
	// Every other variable is listed as well, in the part of the table no
	// lookup of a dynamic variable walks: a frame can then say by name
	// which variables it has (`callframe`, `CALLER::`), and nothing else
	// finds them. The units of the core library list none: as a caller,
	// code of the library has no names to show. All of them share one
	// start per scope; a register reads as absent until its variable is
	// made.
	mutating func noteDynamicVariable(_ name: String, _ register: Register, isBoxed: Bool, declaredDynamic: Bool = false, scope: ScopeID, _ runtime: inout Runtime) {
		let isLexicalOnly = !(Runtime.isDynamicName(name) || declaredDynamic)
		if isLexicalOnly {
			guard !extendsCoreTypes else {
				return
			}
			if let first = dynamicScopes[scope]?.first(where: { $0.isLexicalOnly }) {
				dynamicScopes[scope, default: []].append(
					(name: runtime.symbols.intern(name), register: register, start: first.start, isBoxed: isBoxed, isLexicalOnly: true))
				return
			}
		} else if declaredDynamic {
			declaredDynamicNames[scope, default: []].insert(name)
		}
		let start = builder.newLabel()
		builder.bind(start)
		dynamicScopes[scope, default: []].append(
			(name: runtime.symbols.intern(name), register: register, start: start, isBoxed: isBoxed, isLexicalOnly: isLexicalOnly))
	}

	// The packages around a scope as the prefix of the names of their
	// variables: `A::B::`, or nothing outside of any package, where a
	// variable belongs to `GLOBAL`.
	func packagePrefix(of scope: ScopeID) -> String {
		environment.packagePrefix(of: scope)
	}

	// The name a package variable is kept under: the sigil and the name
	// with its packages, without `GLOBAL`, which is where a name without a
	// package belongs anyway.
	func packageVariableKey(_ variable: Variable) -> String {
		var parts: [String] = []
		for part in variable.name.split(separator: ":", omittingEmptySubsequences: true) {
			parts.append(String(part))
		}
		if parts.count > 1 && parts[0] == "GLOBAL" {
			parts.removeFirst()
		} else if parts.count > 1 && parts[0] == "OUR" {
			// The package the place stands in.
			parts.removeFirst()
			return variable.sigil.rawValue + packagePrefix(of: lexicalScope) + parts.joined(separator: "::")
		} else if parts.count > 1, let found = environment.packagePrefix(ofPackageLeading: parts, from: lexicalScope) {
			// A package declared inside another is named, in there, by
			// its own name alone, however many parts that name has.
			parts.removeFirst(found.count)
			return variable.sigil.rawValue + found.prefix + parts.joined(separator: "::")
		}
		return variable.sigil.rawValue + parts.joined(separator: "::")
	}

	// The storage a declared variable starts with.
	//
	// Code that ran while the program was read may have used the variable
	// already, in storage the environment made for it. The scope of the
	// unit is entered once, so there an untyped variable simply is that
	// storage. Any other scope makes its variables anew each time it is
	// entered, and a typed variable needs a container of its type: those
	// start out with what was left in the storage, if anything was.
	mutating func emitVariableStorage(_ variable: DeclaredVariable, type: TypeConstraint?, scope: ScopeID, into register: Register, at position: Int, _ runtime: inout Runtime) throws {
		// `$_`, `$/` and `$!` are not carried over: what such code left in
		// them is its own business.
		let isRoutineVariable = variable.name == "$_" || variable.name == "$/" || variable.name == "$!"
		if let imported = environment.importedValue(named: variable.name, in: scope) {
			// A variable a `use` brought in is the variable of its module.
			let pooled = builder.constant(rooted: imported)
			builder.emit(.loadConst, register, pooled)
			return
		}
		if variable.scope == .state {
			try emitStateVariableStorage(variable, type: type, into: register, at: position, &runtime)
			return
		}
		// A variable an `INIT` construct may use gets its storage here
		// when no code that ran while the unit was read asked for it:
		// the construct runs before this scope is entered, and what it
		// stores has to be somewhere by then. The unit's own variables
		// are handed to the construct directly (`emitInitSection`).
		let servesInit = !initVariableNames.isEmpty && variable.scope == .my && !isRoutineVariable
			&& scope != environment.unitScope && variable.role == .variable && initVariableNames.contains(variable.name)
		if servesInit {
			environment.prepareCompileTimeStorage(of: variable.name, from: scope, &runtime)
		}
		guard variable.scope == .my, !isRoutineVariable, let prepared = environment.preparedStorage(of: variable.name, in: scope) else {
			try emitNewVariableStorage(variable, type: type, scope: scope, into: register, at: position, &runtime)
			return
		}
		// A variable with `&` is a container too.
		let isScalar = variable.name.hasPrefix("$") || variable.name.hasPrefix("&")
		// A hash declared with a key type is a hash of another kind than
		// the storage made for such code: it starts with what was left
		// there, like a typed variable.
		if scope == environment.unitScope && type == nil && keyTypedHashes[variable.range.lowerBound] == nil {
			let pooled = builder.constant(rooted: prepared)
			builder.emit(.loadConst, register, pooled)
			return
		}
		try emitNewVariableStorage(variable, type: type, scope: scope, into: register, at: position, &runtime)
		if isScalar && !servesInit && !runtime.heap.isDefined(prepared) {
			return
		}
		let mark = nextRegister
		let left = try allocate(at: position)
		let pooled = builder.constant(rooted: prepared)
		builder.emit(.loadConst, left, pooled)
		if isScalar {
			builder.emit(.decont, left, left)
		}
		if isScalar && servesInit {
			// Whether anything was stored is known only when the
			// program runs; a variable nothing was stored in keeps what
			// its own container starts with.
			let copy = builder.newLabel()
			let done = builder.newLabel()
			builder.emitJump(.jumpIfDefined, left, to: copy)
			builder.emitJump(to: done)
			builder.bind(copy)
			builder.emit(.assign, register, left)
			builder.bind(done)
		} else {
			builder.emit(.assign, register, left)
		}
		release(to: mark)
	}

	// New storage for a declared variable: a container by its sigil and,
	// when it was declared with one, its type.
	mutating func emitNewVariableStorage(_ variable: DeclaredVariable, type: TypeConstraint?, scope: ScopeID, into register: Register, at position: Int, _ runtime: inout Runtime) throws {
		let isArray = variable.name.hasPrefix("@")
		let isHash = variable.name.hasPrefix("%")
		// A variable with `&` holds code the way one with `$` holds any
		// value: in a container.
		guard isArray || isHash || variable.name.hasPrefix("$") || variable.name.hasPrefix("&") else {
			throw notYetImplemented("Variables with the sigil of '\(variable.name)'", at: position)
		}
		if let type, isHash, type.native != nil {
			throw notYetImplemented("native value types for hashes", at: type.range.lowerBound)
		}
		if let type, variable.scope == .our, !isArray,
			type.native != nil || (isHash && keyTypedHashes[variable.range.lowerBound] != nil)
		{
			throw notYetImplemented("Variables of this kind declared with the type '\(type.name.text)'", at: type.range.lowerBound)
		}
		if let type, isArray, type.native != nil, variable.scope == .my {
			// An array of a native type: its elements have no containers.
			try emitNewNativeArray(type, name: variable.name, into: register, at: position, &runtime)
			nativeArrayVariables[scope, default: []].insert(variable.name)
			return
		}
		switch variable.scope {
		case .state:
			// Made by `emitStateVariableStorage`, which every such
			// variable goes to before it could get here.
			throw internalError("A state variable asked for storage of its own", at: position)
		case .my:
			if isHash, let keyType = keyTypedHashes[variable.range.lowerBound] {
				// Declared with a key type: a hash that keeps its keys
				// as the objects they are, and its values to their type,
				// however that is written (`my Int:D %h{Any}`).
				try emitKeyTypedHash(keyType, values: type, name: variable.name, into: register, at: position, &runtime)
				break
			}
			if let type {
				// A typed scalar: a native type has a descriptor of its
				// own kind, any other constrains the container.
				let descriptor: Constant
				if let native = type.native {
					let kind = coreNative(type)
					descriptor = builder.constant(nativeDescriptor: kind, name: variable.name)
					nativeVariables[scope, default: []].insert(variable.name)
					if kind == .int {
						// Only the full word: what a smaller type or one
						// without a sign computes does not wrap around at
						// 64 bits.
						nativeIntVariables[scope, default: []].insert(variable.name)
					}
					if native != .str {
						// Under the name of the native type: a literal of
						// another kind of number is refused like for the
						// types of objects.
						numericVariables[scope, default: [:]][variable.name] = native.rawValue
					}
				} else {
					// With `:D` or `:U` the containers take only instances,
					// or only type objects; what they start with is the
					// type object either way. A coercion constrains them
					// as a type of its own, and they start with the type
					// object of its target.
					let types = try declaredVariableTypes(type, &runtime)
					descriptor = builder.constant(
						descriptorWithConstraint: types.constraint,
						defaultType: types.initial,
						name: variable.name,
						// What a coercion asks about being defined is asked
						// of the value it makes, by the coercion itself.
						definedness: type.coercionSource != nil ? .any : CodeGenerator.descriptorDefinedness(of: type)
					)
					if !isArray, !isHash, CodeGenerator.isPlainNumericType(type) {
						numericVariables[scope, default: [:]][variable.name] = type.name.text
					} else if !isArray, !isHash, let entry = coercedNumericEntry(type, runtime) {
						numericVariables[scope, default: [:]][variable.name] = entry
					}
				}
				if isArray {
					// The type is that of the elements.
					builder.emit(.newArray, register, descriptor)
				} else if isHash {
					builder.emit(.loadConst, register, descriptor)
					builder.emitCallNative(runtime.intrinsics.newHash, register, argumentCount: 1)
				} else {
					builder.emit(.newScalar, register, descriptor)
				}
			} else if isArray {
				let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: variable.name)
				builder.emit(.newArray, register, descriptor)
			} else if isHash {
				// The descriptor of the values travels as the one argument
				// of the call that makes the hash.
				let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: variable.name)
				builder.emit(.loadConst, register, descriptor)
				builder.emitCallNative(runtime.intrinsics.newHash, register, argumentCount: 1)
			} else {
				// `$/` and `$!` hold `Nil` until something is stored, and
				// again after it is taken back.
				let isRoutineVariable = variable.name == "$/" || variable.name == "$!"
				let descriptor = builder.constant(
					descriptorWithConstraint: .mu,
					defaultType: isRoutineVariable ? .nilType : .any,
					name: variable.name
				)
				builder.emit(.newScalar, register, descriptor)
			}
		case .our:
			// The variable belongs to the package around the declaration
			// and outlives the unit; the scope only gets a name for it.
			// It is the same variable a qualified name reaches.
			let key = String(variable.name.prefix(1)) + packagePrefix(of: scope) + String(variable.name.dropFirst())
			// Code read before may have named the variable without
			// anything declaring it; from here on it is declared.
			runtime.confirmPackageVariable(key)
			if isHash, let keyType = keyTypedHashes[variable.range.lowerBound] {
				try emitGlobalKeyTypedHash(key, keyType, into: register, at: position, &runtime)
				break
			}
			if isArray, let type {
				// Declared with a type of elements: the array of the
				// package holds its elements to it.
				try emitGlobalTypedArray(key, type, name: variable.name, into: register, at: position, &runtime)
				if type.native != nil {
					nativeArrayVariables[scope, default: []].insert(variable.name)
				}
				break
			}
			if let type, !isArray, !isHash {
				// Declared with a type: the container of the package is
				// held to it.
				try emitGlobalTypedScalar(key, type, name: variable.name, into: register, at: position, &runtime)
				break
			}
			if let type, isHash {
				// Declared with a type of values: the hash of the
				// package holds its values to it.
				try emitGlobalTypedHash(key, type, name: variable.name, into: register, at: position, &runtime)
				break
			}
			let container = runtime.globalVariable(key)
			let pooled = builder.constant(rooted: container)
			builder.emit(.loadConst, register, pooled)
		}
	}

	mutating func leaveScope() {
		if let scope = scopeChain.popLast() {
			if let dynamics = dynamicScopes.removeValue(forKey: scope) {
				// The scope ends here for the code object too.
				let end = builder.newLabel()
				builder.bind(end)
				for dynamic in dynamics {
					if dynamic.isLexicalOnly {
						builder.addLexicalVariable(dynamic.name, in: dynamic.register, from: dynamic.start, to: end, isBoxed: dynamic.isBoxed)
					} else {
						builder.addDynamicVariable(dynamic.name, in: dynamic.register, from: dynamic.start, to: end, isBoxed: dynamic.isBoxed)
					}
				}
			}
			variableRegisters[scope] = nil
			boxedVariables[scope] = nil
			if !declaredDynamicNames.isEmpty {
				declaredDynamicNames[scope] = nil
			}
		}
	}

	// MARK: The unit

	// Compiles a whole unit to a code object that takes no arguments and
	// returns the value of its last statement.
	//
	// Heap objects made on the way (the code of nested functions, constants
	// computed here, the closures of `END` blocks) are held by builders,
	// which are Swift memory; one scope of roots, open for the whole
	// generation, keeps them alive.
	mutating func generateUnit(_ program: Program, _ runtime: inout Runtime) throws -> ObjRef {
		let roots = runtime.heap.openScope()
		defer { runtime.heap.closeScope(roots) }
		functionKind = .unit
		// The enumerations are declared with the classes, from the one
		// walk of the tree made for all the types of the unit.
		try declareClasses(program.statements, findsRemoteTypes: true, &runtime)
		try runClassBegins(program.statements, isFinal: true, &runtime)
		// One walk of the tree answers every question about the names of
		// the unit.
		let facts = TreeSurvey.nameFacts(in: program.statements)
		boundNames = facts.boundVariables
		storedPackagePlaces = facts.storedPackageVariablePlaces
		noteCoreBindings()
		if !extendsCoreTypes {
			noteLibraryNamesBoundAtRunTime(facts.libraryNames, &runtime)
		}
		keepsScopeViews = !extendsCoreTypes
			&& (environment.contextKeepsScopeViews || facts.stepsFromFrameToScope || facts.walksNamesAtRunTime)
		if !extendsCoreTypes, facts.bindsComputedName {
			// A binding whose target is named when the program runs may
			// mean any variable the unit declares.
			boundNames.formUnion(TreeSurvey.variablesBoundByComputedName(in: program.statements))
		}
		handsContainersOut = !extendsCoreTypes
		leaveIsUsed = TreeSurvey.calls("leave", in: program.statements)
		scopesAreLeft = TreeSurvey.leavesScopes(program.statements)
		loopPhasersAreUsed = scopesAreLeft && TreeSurvey.usesLoopPhasers(program.statements)
		stateIsDeclared = TreeSurvey.declaresState(program.statements)
		keyTypedHashes = TreeSurvey.keyTypedHashes(in: program.statements)
		initVariableNames = TreeSurvey.initVariableNames(in: program.statements)
		let start = program.range.lowerBound
		let result = try allocate(at: start)
		try emitFunctionEntry(program.statements, scope: environment.unitScope, at: start, &runtime)
		if let module = exportingModule {
			try emitModuleExports(of: module, scope: environment.unitScope, program.statements, at: start, &runtime)
			if environment.hasUnitPackage {
				// The scope of the unit is the block of a package: its
				// `our` routines are known under the name of the package.
				try emitPackageRoutines(of: environment.unitScope, program.statements, at: start, &runtime)
			}
		} else if leavesRoutinesToSession {
			// The named routines of a program's unit stay with the runtime
			// for the units compiled after this one.
			try emitExports(of: sessionModuleName, program.statements, onlyOur: false, at: start, &runtime)
		}
		// The classes declared where the entry above does not reach are
		// given, before the first statement, what they can be given
		// without their scopes. What that is shows while the unit is
		// generated, so the section stands behind the statements, like
		// the one of `INIT` below, and in front of it when the unit runs.
		var earlyLabels: (section: Label, mainline: Label)?
		if !remoteTypePlaces.isEmpty {
			let labels = (section: builder.newLabel(), mainline: builder.newLabel())
			builder.emitJump(to: labels.section)
			builder.bind(labels.mainline)
			earlyLabels = labels
		}
		// The `INIT` constructs of the unit, wherever they stand, run
		// before its first statement. Which there are is known only once
		// everything has been generated, so their calls are emitted behind
		// the statements, and the unit goes there and back. A unit without
		// any has neither jump.
		var initLabels: (section: Label, mainline: Label)?
		if TreeSurvey.hasInitPhaser(program.statements) {
			let labels = (section: builder.newLabel(), mainline: builder.newLabel())
			builder.emitJump(to: labels.section)
			builder.bind(labels.mainline)
			initLabels = labels
		}
		builder.emit(.loadNil, result)
		valueIsUnread = unitValueIsUnread
		if entersMain {
			// A script that declares `MAIN` enters it behind its last
			// statement, as one more statement of the unit.
			var statements = program.statements
			statements.append(mainEntryStatement(at: program.range.upperBound))
			try emitScopeBody(statements, into: result, &runtime)
		} else {
			try emitScopeBody(program.statements, into: result, &runtime)
		}
		valueIsUnread = false
		if let initLabels {
			let finish = builder.newLabel()
			builder.emitJump(to: finish)
			builder.bind(initLabels.section)
			try emitInitSection(at: start, &runtime)
			builder.emitJump(to: initLabels.mainline)
			builder.bind(finish)
		}
		if let earlyLabels {
			let finish = builder.newLabel()
			builder.emitJump(to: finish)
			builder.bind(earlyLabels.section)
			try emitEarlySection(&runtime)
			builder.emitJump(to: earlyLabels.mainline)
			builder.bind(finish)
		}
		leaveScope()
		if !isEvaluatedText {
			// The caller gets a value, never a variable of a scope that is
			// gone. A text compiled while a program runs is a block of
			// that program, and gives what its last statement gave, as it
			// is: a variable of the calling code can be assigned to.
			builder.emit(.decont, result, result)
		}
		builder.emit(.ret, result)
		let code = try builder.finish(&runtime)
		// The unit compiled, so its `END` blocks belong to the program now:
		// they run at its end whether or not control ever reaches them.
		// The runtime runs them last queued first, so queueing them in the
		// order they are written makes the last one written run first,
		// however deep in routines or blocks each of them stands.
		queueEndPhasers(&runtime)
		return code
	}

	// Hands the `END` blocks compiled so far over: those of a program to
	// the queue of what runs at its end, those of a module to the module,
	// which every program that uses it queues them from.
	//
	// The blocks written in code that ran while the unit was read are
	// queued with them, each where it stands among the others: the order
	// at the end of the program is that of the text, whenever the code
	// around a block ran.
	mutating func queueEndPhasers(_ runtime: inout Runtime) {
		var queued: [(position: Int, closure: Value, module: String?)] = environment.takeCompileTimeEndPhasers()
		for phaser in endPhasers {
			queued.append((position: phaser.position, closure: phaser.closure, module: exportingModule))
		}
		for phaser in queued.sorted(by: { $0.position < $1.position }) {
			if let module = phaser.module {
				runtime.addModuleEndPhaser(phaser.closure, module: module)
			} else {
				runtime.addEndPhaser(phaser.closure)
			}
		}
	}

	// Leaves the `END` blocks of code that runs while the unit is read
	// with the environment, until the unit queues its own.
	mutating func deferEndPhasers(_ runtime: inout Runtime) {
		for phaser in endPhasers {
			environment.addCompileTimeEndPhaser(phaser.closure, at: phaser.position, module: exportingModule, &runtime)
		}
	}

	// Compiles a `BEGIN` construct to a code object that takes no arguments
	// and returns the value of the construct. The environment calls it at
	// once, while the parser waits.
	//
	// The construct is a function of its own with nothing around it: the
	// program it stands in has no code yet. What it names of that program
	// it reaches as constants; see `compileTimeLocation`. A block is
	// entered as a scope; a statement has no scope of its own.
	mutating func generateCompileTime(_ prefix: StatementPrefix, _ runtime: inout Runtime) throws -> ObjRef {
		let roots = runtime.heap.openScope()
		defer { runtime.heap.closeScope(roots) }
		let position = prefix.keywordRange.lowerBound
		builder = CodeBuilder(name: prefix.keyword.rawValue, parameterCount: 0)
		builder.sourceName = source.name
		builder.currentLine = source.line(at: position)
		functionKind = .phaser
		functionName = prefix.keyword.rawValue
		let statements: [Statement]
		switch prefix.body {
		case .block(let block):
			statements = block.statements
		case .statement(let statement):
			statements = [statement]
		}
		// The types the construct declares itself are told to the runtime
		// like those of a unit; the unit, which does not look into the
		// construct, finds them there by name. They are built when the
		// construct runs, which is now.
		try declareClasses(statements, &runtime)
		try runClassBegins(statements, isFinal: false, &runtime)
		// The variables of the program the construct names get their
		// storage now, while the runtime is at hand: a name is looked up
		// in places that have no runtime to make anything with. A name
		// the construct declares itself is found before that storage is
		// ever asked for. `$_`, `$/` and `$!` can be used without being
		// written.
		if let scope = compileTimeScope {
			for name in TreeSurvey.variableNames(in: statements).union(["$_", "$/", "$!"]) {
				environment.prepareCompileTimeStorage(of: name, from: scope, &runtime)
			}
		}
		boundNames = TreeSurvey.boundVariables(in: statements)
		storedPackagePlaces = TreeSurvey.storedPackageVariablePlaces(in: statements)
		noteCoreBindings()
		handsContainersOut = !extendsCoreTypes
		leaveIsUsed = TreeSurvey.calls("leave", in: statements)
		scopesAreLeft = TreeSurvey.leavesScopes(statements)
		loopPhasersAreUsed = scopesAreLeft && TreeSurvey.usesLoopPhasers(statements)
		stateIsDeclared = TreeSurvey.declaresState(statements)
		keyTypedHashes = TreeSurvey.keyTypedHashes(in: statements)
		let result = try allocate(at: position)
		switch prefix.body {
		case .block(let block):
			try emitFunctionEntry(block.statements, scope: block.scope, at: position, &runtime)
			builder.emit(.loadNil, result)
			try emitScopeBody(block.statements, into: result, &runtime)
			leaveScope()
		case .statement(let statement):
			try emitDetachedEntry([statement], at: position, &runtime)
			builder.emit(.loadNil, result)
			try emitStatement(statement, into: result, &runtime)
		}
		builder.emit(.decont, result, result)
		builder.emit(.ret, result)
		let code = try builder.finish(&runtime)
		// An `END` block written in the construct belongs to the program
		// from now on; the unit queues it with its own. The code object
		// is not rooted yet, and keeping a closure allocates no object.
		deferEndPhasers(&runtime)
		return code
	}

	// Hands the routines a module exports to the runtime: the named
	// routines of the outermost scope of its unit that are declared with
	// `our`. They exist from the entry of the scope on, so this runs before
	// the first statement of the module.
	mutating func emitExports(of module: String, _ statements: [Statement], onlyOur: Bool, at position: Int, _ runtime: inout Runtime) throws {
		var exported: Set<String> = []
		for declaration in TreeSurvey.routines(in: statements) where !onlyOur || declaration.scope == .our {
			// The candidates of a `multi` share one name and one routine.
			guard let name = declaration.name?.text, !exported.contains(name), let routine = locate("&" + name) else {
				continue
			}
			exported.insert(name)
			let mark = nextRegister
			let window = try allocate(3, at: position)
			let moduleName = builder.constant(string: module)
			builder.emit(.loadConst, window, moduleName)
			let routineName = builder.constant(string: name)
			builder.emit(.loadConst, window.advanced(by: 1), routineName)
			emitLoad(routine, into: window.advanced(by: 2))
			builder.emitCallNative(runtime.intrinsics.exportRoutine, window, argumentCount: 3)
			release(to: mark)
			if module == Compiler.sessionModule, let entry = environment.declaredOperator(routineNamed: name, in: environment.unitScope) {
				try emitSessionOperator(entry, named: name, at: position, &runtime)
			}
		}
		guard module == Compiler.sessionModule, !onlyOur else {
			return
		}
		// An operator made of a constant (`constant &infix:<x> = …`) has no
		// declaration of a routine; what the constant holds is left
		// behind as the routine, with how the operator binds.
		for (name, entry) in environment.constantOperatorsOfUnit() where !exported.contains(name) {
			guard let routine = locate("&" + name) else {
				continue
			}
			exported.insert(name)
			let mark = nextRegister
			let window = try allocate(3, at: position)
			let moduleName = builder.constant(string: module)
			builder.emit(.loadConst, window, moduleName)
			let routineName = builder.constant(string: name)
			builder.emit(.loadConst, window.advanced(by: 1), routineName)
			emitLoad(routine, into: window.advanced(by: 2))
			builder.emitCallNative(runtime.intrinsics.exportRoutine, window, argumentCount: 3)
			release(to: mark)
			try emitSessionOperator(entry, named: name, at: position, &runtime)
		}
	}

	// Leaves how an operator binds with the runtime, behind the routine of
	// the operator, for the units of the program compiled after this one:
	// the number of the entry, under the name of the routine with a mark
	// in front that no name of a program has. The number means something
	// in this process only, so only a unit of a program leaves one; the
	// state a unit of the library leaves may be kept for another process.
	@inline(never)
	mutating func emitSessionOperator(_ entry: OperatorEntry, named name: String, at position: Int, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let window = try allocate(3, at: position)
		let moduleName = builder.constant(string: Compiler.sessionModule)
		builder.emit(.loadConst, window, moduleName)
		let exportName = builder.constant(string: CompilerEnvironment.operatorExportPrefix + "&" + name)
		builder.emit(.loadConst, window.advanced(by: 1), exportName)
		builder.emitLoadInt(window.advanced(by: 2), Int64(OperatorRegistry.shared.number(of: entry)))
		builder.emitCallNative(runtime.intrinsics.exportRoutine, window, argumentCount: 3)
		release(to: mark)
	}

	// MARK: Statements

	// Emits statements in order. Only the last one produces the value of
	// the list; the others are evaluated for their effect into a register
	// that is given back at once.
	mutating func emitStatements(_ statements: [Statement], into target: Register, _ runtime: inout Runtime) throws {
		// Whether the value of the whole list is read, which the last
		// statement inherits. Whoever emits the statements of a block
		// nobody reads says so right before; any other list, the
		// statements between parentheses for one, is read.
		let listIsUnread = valueIsUnread
		valueIsUnread = false
		// Whether the last statement, if it is a loop, gives the values
		// of its turns; said the same way, by whoever reads them.
		let loopIsRead = loopValueIsRead
		loopValueIsRead = false
		let outerBlockIsUnread = blockValueIsUnread
		defer { blockValueIsUnread = outerBlockIsUnread }
		for (index, statement) in statements.enumerated() {
			let isLast = index == statements.count - 1
			let unread = !isLast || listIsUnread
			blockValueIsUnread = blocksAreUnread(in: statement, unread: unread, listIsUnread: listIsUnread)
			if unread, case .expression(let expression) = statement.kind, case .assignment = expression.kind {
				unreadAssignmentStart = expression.range.lowerBound
			} else {
				unreadAssignmentStart = -1
			}
			if isLast {
				loopValueIsRead = loopIsRead
				try emitStatement(statement, into: target, &runtime)
				if unread && mayLeaveFailure(statement) {
					try emitSink(target, of: statement, &runtime)
				}
			} else {
				let mark = nextRegister
				let scratch = try allocate(at: statement.range.lowerBound)
				try emitStatement(statement, into: scratch, &runtime)
				if mayLeaveFailure(statement) {
					try emitSink(scratch, of: statement, &runtime)
				}
				release(to: mark)
			}
		}
	}

	// Tells whether the value of the blocks a statement runs where it
	// stands is read by nobody. The body of a loop gives its value to
	// nobody, unless the loop is one whose value is read, which says so
	// itself when it emits its body. The block of a conditional, of a
	// `given` and a bare block give theirs to whoever reads the
	// statement's. The block of a `when` gives its value to the block the
	// `when` stands in. What stands inside an expression is read by the
	// expression.
	func blocksAreUnread(in statement: Statement, unread: Bool, listIsUnread: Bool) -> Bool {
		switch statement.kind {
		case .forLoop, .whileLoop, .loop:
			return true
		case .block, .conditional, .given:
			return unread
		case .when:
			return listIsUnread
		case .modified(let modified):
			return modified.loop != nil || unread
		case .expression, .use, .handler, .unit:
			return false
		}
	}

	mutating func emitStatement(_ statement: Statement, into target: Register, _ runtime: inout Runtime) throws {
		try requireNestingRoom(at: statement.range.lowerBound, &runtime)
		builder.currentLine = source.line(at: statement.range.lowerBound)
		// Meant for this statement and for nothing nested in it.
		let collecting = loopValueIsRead
		loopValueIsRead = false
		switch statement.kind {
		case .expression(let expression):
			try emitExpression(expression, into: target, &runtime)
		case .block(let block):
			try emitBlock(block, into: target, &runtime)
		case .conditional(let conditional):
			try emitConditional(conditional, into: target, &runtime)
		case .whileLoop(let loop):
			let label = loopLabel(of: statement, &runtime)
			try emitWhileLoop(loop, label: label, collecting: collecting, at: statement.range.lowerBound, into: target, &runtime)
		case .forLoop(let loop):
			let label = loopLabel(of: statement, &runtime)
			try emitForLoop(loop, label: label, collecting: collecting, at: statement.range.lowerBound, into: target, &runtime)
		case .loop(let loop):
			let label = loopLabel(of: statement, &runtime)
			try emitCountedLoop(loop, label: label, collecting: collecting, at: statement.range.lowerBound, into: target, &runtime)
		case .modified(let modified):
			try emitModified(modified, collecting: collecting, at: statement.range.lowerBound, into: target, &runtime)
		case .use(let statement):
			// The environment acted on the statement while the program was
			// read; where it stands it has no value, and an effect only
			// when it made routines of the methods of a class.
			if statement.keyword == .require || statement.computedName != nil {
				// A module loaded when the statement is reached: its
				// value here is the module.
				try emitRequire(statement, into: target, &runtime)
				return
			}
			try emitImportedMethods(of: statement, &runtime)
			builder.emit(.loadNil, target)
		case .unit(let declaration):
			try emitUnitDeclaration(declaration, &runtime)
			builder.emit(.loadNil, target)
		case .handler:
			// The block was made a handler of the whole scope when the
			// scope was entered; where it stands it has no effect and no
			// value.
			builder.emit(.loadNil, target)
		case .when(let when):
			try emitWhen(when, into: target, &runtime)
		case .given(let given):
			try emitGiven(given, into: target, &runtime)
		}
	}

	// `given`: the block runs once, where it stands, with the value as
	// its topic or, after an arrow, as its parameter. The value goes as it
	// is, so a topic that is a variable can be assigned to. The value of
	// the statement is the value of the block, which a `when` in it ends.
	@inline(never)
	mutating func emitGiven(_ given: GivenStatement, into target: Register, _ runtime: inout Runtime) throws {
		let position = given.keywordRange.lowerBound
		let mark = nextRegister
		let topic = try allocate(at: position)
		try emitExpression(given.topic, into: topic, &runtime)
		if let signature = given.signature ?? given.body.implicitSignature {
			try emitArrowBlock(given.body, signature: signature, argument: topic, into: target, &runtime)
		} else {
			pushTopic(topic)
			try emitBlock(given.body, into: target, &runtime)
			popTopic()
		}
		release(to: mark)
	}

	// The label that names a loop statement: the last one written in
	// front of it. The labels before that one, and labels in front of any
	// other statement, are names no jump can reach.
	mutating func loopLabel(of statement: Statement, _ runtime: inout Runtime) -> Value? {
		guard let label = statement.labels.last else {
			return nil
		}
		return labelObject(label.name, usedAt: label.range.upperBound, &runtime)
	}

	// MARK: Scopes with handlers

	// The statements of a scope that has been entered, with what belongs
	// to the scope as a whole: its `CATCH` and `CONTROL` blocks, and the
	// place a `when` among its statements leaves it at.
	//
	// A handler block is a closure, made here, at the entry of the scope,
	// and kept in a register for as long as the scope runs; an entry in
	// the table of handlers of the code names the register and the range
	// of the statements. Entering the scope costs the closure and nothing
	// else. When the block has dealt with what was thrown, the frame is
	// back here with everything above it gone: the scope is over, and its
	// value is `Nil`.
	//
	// A `when` among the statements leaves the scope at its end, with the
	// value of its block as the value of the scope; `succeedAt` is another
	// place for that, which the caller binds: the block of a handler ends
	// differently when a `when` of it ran.
	//
	// A scope without handlers and without `when` is its statements.
	//
	// A scope that has something to do when it is left gets a range of
	// leave actions around all of this; see `emitLeavingScopeBody`.
	mutating func emitScopeBody(
		_ statements: [Statement],
		into target: Register,
		succeedAt: Label? = nil,
		_ runtime: inout Runtime
	) throws {
		if scopesAreLeft {
			let isLoopBody = scopeIsLoopBody
			scopeIsLoopBody = false
			let needs = TreeSurvey.leavingNeeds(of: statements)
			if !needs.isEmpty {
				try emitLeavingScopeBody(statements, needs, isLoopBody: isLoopBody, into: target, succeedAt: succeedAt, &runtime)
				return
			}
		}
		try emitPlainScopeBody(statements, into: target, succeedAt: succeedAt, &runtime)
	}

	mutating func emitPlainScopeBody(
		_ statements: [Statement],
		into target: Register,
		succeedAt: Label?,
		_ runtime: inout Runtime
	) throws {
		// Meant for this scope and for nothing nested in it.
		let caughtTarget = handlerCaughtTarget
		handlerCaughtTarget = nil
		let handlers = TreeSurvey.handlers(in: statements)
		let succeeds = TreeSurvey.hasWhen(statements)
		if handlers.isEmpty && !succeeds {
			try emitStatements(statements, into: target, &runtime)
			return
		}
		var installed: [(kind: HandlerKind, closure: Register)] = []
		var storage: Register?
		var hasControl = false
		for handler in handlers {
			let position = handler.keywordRange.lowerBound
			let function = try compileHandler(handler, &runtime)
			let closure = try allocate(at: position)
			setLine(position)
			emitClosure(function, into: closure)
			installed.append((kind: handler.kind, closure: closure))
			if handler.kind == .control {
				hasControl = true
			}
		}
		if let first = handlers.first {
			// What a handler has dealt with ends up in the `$!` of the
			// code around the block, when that code has one.
			if let location = locateRoutineVariable("$!") {
				storage = try materialize(location, at: first.keywordRange.lowerBound)
			} else {
				storage = hiddenError
			}
		}
		let start = builder.newLabel()
		builder.bind(start)
		if hasControl {
			openControlHandlers += 1
		}
		var succeed: Label?
		// With a `CONTROL` block the range holds a mark for native code
		// that warns. A `when` that ends the scope at a place the caller
		// named would jump out of the range past the instruction that
		// takes the mark out: it goes to a place of this scope first.
		var succeedOutside: Label?
		if succeeds {
			var label = succeedAt ?? builder.newLabel()
			if hasControl && succeedAt != nil {
				label = builder.newLabel()
				succeedOutside = label
			}
			succeedTargets.append(SucceedTarget(label: label, register: target, leavingDepth: leavingScopes.count))
			succeed = label
		}
		var warningMark: Register?
		if hasControl, let first = handlers.first {
			warningMark = try openWarningRange(at: first.keywordRange.lowerBound, &runtime)
		}
		try emitStatements(statements, into: target, &runtime)
		if let succeed {
			succeedTargets.removeLast()
			if succeedAt == nil {
				builder.bind(succeed)
			}
		}
		if hasControl {
			openControlHandlers -= 1
		}
		guard !installed.isEmpty else {
			return
		}
		let end = builder.newLabel()
		let caught = builder.newLabel()
		let done = builder.newLabel()
		builder.bind(end)
		if let warningMark {
			closeWarningRange(warningMark)
		}
		builder.emitJump(to: done)
		if let succeedOutside, let succeedAt {
			builder.bind(succeedOutside)
			if let warningMark {
				builder.emit(.loadNil, warningMark)
			}
			builder.emitJump(to: succeedAt)
		}
		builder.bind(caught)
		builder.emit(.loadNil, target)
		if let caughtTarget {
			builder.emitJump(to: caughtTarget)
		}
		builder.bind(done)
		// Added once the statements are complete, so that the handlers of
		// a scope nested in this one stand in front of these.
		handlerGroupCount += 1
		for handler in installed {
			builder.addBlockHandler(
				from: start,
				to: end,
				target: caught,
				categories: handler.kind == .catch ? .catch : .control,
				block: handler.closure,
				storingInto: storage,
				group: handlerGroupCount,
				mark: handler.kind == .control ? warningMark : nil
			)
		}
	}

	// `when` and `default`: when the topic matches, the block runs, its
	// value becomes the value of the block the statement stands in, and
	// that block is over. In the block of a handler this is what tells
	// that the handler has dealt with what was thrown.
	mutating func emitWhen(_ when: WhenStatement, into target: Register, _ runtime: inout Runtime) throws {
		let position = when.keywordRange.lowerBound
		guard let succeed = succeedTargets.last else {
			throw notYetImplemented("'when' and 'default' outside of the statements of a block", at: position)
		}
		let skip = builder.newLabel()
		if let condition = when.condition {
			try emitTopicTest(condition, at: position, skippingTo: skip, &runtime)
		}
		// A `proceed` in the block goes on behind the statement, a
		// `succeed` where the block itself ends. Written in this frame
		// they are jumps; thrown from a frame further in, they arrive
		// through the handlers of the block, which are data of the code.
		let start = builder.newLabel()
		let end = builder.newLabel()
		builder.bind(start)
		whenContexts.append(
			WhenContext(proceed: skip, succeed: succeed, controlHandlers: openControlHandlers, leavingDepth: leavingScopes.count))
		try emitBlock(when.body, into: succeed.register, &runtime)
		whenContexts.removeLast()
		builder.bind(end)
		builder.emitJump(to: succeed.label)
		builder.addLoopHandler(from: start, to: end, target: skip, categories: .proceed)
		builder.addValueHandler(from: start, to: end, target: succeed.label, categories: .succeed, deliveringInto: succeed.register)
		builder.bind(skip)
		if when.condition != nil {
			// The topic did not match, and that is the value.
			builder.emitLoadBool(target, false)
		} else {
			let empty = builder.constant(rooted: runtime.emptyValue)
			builder.emit(.loadConst, target, empty)
		}
	}

	// A block used as a statement runs once, where it stands, in the frame
	// of the code around it. `placed` are the names the block starts out
	// with in registers the caller has filled: the parameter after an
	// arrow.
	mutating func emitBlock(_ block: Block, placing placed: [String: Register] = [:], into target: Register, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		for placeholder in block.placeholders where placed[placeholder.written.text] == nil {
			// The block of a statement runs in the frame around it, and
			// its parameters are bound by the statement. This statement
			// hands the block nothing, so the block is called as the
			// function it is, and the binding fails as that of any call
			// without arguments does.
			loopBodyIsNext = false
			try emitBlockCalledBare(block, at: placeholder.written.range.lowerBound, into: target, &runtime)
			return
		}
		if !placed.isEmpty {
			variableRegisters[block.scope] = placed
		}
		let unread = blockValueIsUnread
		// The first block after the head of a loop is its body.
		let isLoopBody = loopBodyIsNext
		loopBodyIsNext = false
		try enterScope(block.scope, block.statements, at: block.range.lowerBound, &runtime)
		if block.statements.isEmpty {
			builder.emit(.loadNil, target)
		}
		valueIsUnread = unread
		scopeIsLoopBody = isLoopBody
		if leaveIsUsed && TreeSurvey.calls("leave", in: block.statements, reach: .frame) {
			// Where a `leave` written in the block, in this frame, goes
			// on. A block without one is not looked for by any.
			let end = builder.newLabel()
			leaveTargets.append(SucceedTarget(label: end, register: target, leavingDepth: leavingScopes.count))
			try emitScopeBody(block.statements, into: target, &runtime)
			leaveTargets.removeLast()
			builder.bind(end)
		} else {
			try emitScopeBody(block.statements, into: target, &runtime)
		}
		scopeIsLoopBody = false
		valueIsUnread = false
		leaveScope()
		release(to: mark)
	}

	// A block used as a statement that names parameters of its own (`$^x`)
	// where nothing is handed to it: a closure of the block, called at
	// once without arguments. The value of the call is that of the block.
	@inline(never)
	mutating func emitBlockCalledBare(_ block: Block, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let function = try compileFunction(kind: .block, name: "", body: block, signature: nil, closureType: .block, &runtime)
		let mark = nextRegister
		let window = try allocate(at: position)
		setLine(position)
		emitClosure(function, into: window)
		builder.emitCall(window, argumentCount: 0)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	mutating func emitConditional(_ conditional: Conditional, into target: Register, _ runtime: inout Runtime) throws {
		if conditional.branches.contains(where: { $0.keyword.testsDefinedness }) {
			// `with`, `orwith` and `without` hand the value they test to
			// their block.
			try emitConditionalTestingDefinedness(conditional, into: target, &runtime)
			return
		}
		let takesValue = conditional.branches.contains(where: { $0.signature != nil || !$0.body.placeholders.isEmpty })
			|| !(conditional.elseBlock?.placeholders.isEmpty ?? true)
		if conditional.elseSignature != nil || takesValue {
			// A block with an arrow takes the value of the condition, so
			// the conditions cannot become fused jumps.
			try emitConditionalPassingValue(conditional, into: target, &runtime)
			return
		}
		let end = builder.newLabel()
		for branch in conditional.branches {
			let next = builder.newLabel()
			// `if` and `elsif` skip their block when the condition is false,
			// `unless` when it is true.
			try emitBranch(on: branch.condition, to: next, when: branch.keyword == .unless, &runtime)
			try emitBlock(branch.body, into: target, &runtime)
			builder.emitJump(to: end)
			builder.bind(next)
		}
		if let elseBlock = conditional.elseBlock {
			try emitBlock(elseBlock, into: target, &runtime)
		} else {
			// No branch ran: the value is the empty slip, which vanishes
			// from a list it is put in.
			let empty = builder.constant(rooted: runtime.emptyValue)
			builder.emit(.loadConst, target, empty)
		}
		builder.bind(end)
	}

	// Emits a jump to `label` taken when the truth of `condition` equals
	// `outcome`, and falling through otherwise. A single comparison becomes
	// one fused instruction.
	mutating func emitBranch(on condition: Expr, to label: Label, when outcome: Bool, _ runtime: inout Runtime) throws {
		switch condition.kind {
		case .parentheses(let statements):
			if statements.count == 1, case .expression(let inner) = statements[0].kind {
				try emitBranch(on: inner, to: label, when: outcome, &runtime)
				return
			}
		case .prefix(let reference, let operand):
			if !reference.isDeclaredInProgram, OperatorLowering.prefix[reference.canonicalSymbol] == .instruction(.not) {
				try emitBranch(on: operand, to: label, when: !outcome, &runtime)
				return
			}
		case .chain(let chain):
			if chain.operators.count == 1, chain.operands.count == 2, !chain.operators[0].isDeclaredInProgram,
				let row = OperatorLowering.comparisons[chain.operators[0].canonicalSymbol]
			{
				builder.currentLine = source.line(at: condition.range.lowerBound)
				let mark = nextRegister
				let left = try allocate(at: condition.range.lowerBound)
				let right = try allocate(at: condition.range.lowerBound)
				noteChainOperand(chain, 0)
				try emitValue(chain.operands[0], into: left, &runtime)
				noteChainOperand(chain, 1)
				try emitValue(chain.operands[1], into: right, &runtime)
				builder.emitJump(outcome ? row.jumpIf : row.jumpUnless, left, right, to: label)
				release(to: mark)
				return
			}
		default:
			break
		}
		let mark = nextRegister
		let value = try allocate(at: condition.range.lowerBound)
		fatalExemptPosition = condition.range.lowerBound
		if isSelfItem(condition) {
			// An item is as true as what it holds.
			try emitBareSelfCall(condition, into: value, &runtime)
		} else {
			try emitExpression(condition, into: value, &runtime)
		}
		builder.emitJump(outcome ? .jumpIfTrue : .jumpIfFalse, value, to: label)
		release(to: mark)
	}
}
