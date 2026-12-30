// The syntax tree handed to the compiler.
//
// Every node carries the range of source it was parsed from. Nodes are plain
// values; the tree is used at compile time only. Payloads of the larger nodes
// are structures, so that a field can be added without touching the
// code that matches on the node.

// MARK: - Program and statements

/// A parsed compilation unit.
public struct Program: Equatable, Sendable {
	/// The statements of the unit, in source order.
	public var statements: [Statement]
	/// The source covered by the unit.
	public var range: SourceRange
	/// The phasers that belong to the unit itself: those written directly
	/// among its statements, as ``Block/phases`` tells for a block.
	public var phases: BlockPhaseSet

	/// Creates a program node.
	public init(statements: [Statement], range: SourceRange, phases: BlockPhaseSet = []) {
		self.statements = statements
		self.range = range
		self.phases = phases
	}
}

/// One statement.
public struct Statement: Equatable, Sendable {
	/// What the statement is.
	public var kind: StatementKind
	/// The source covered by the statement, labels included, without its terminator.
	public var range: SourceRange
	/// The labels written in front of the statement, in source order. Each
	/// one is declared in the scope the statement stands in. Only the last
	/// one stands directly in front of the statement, and only in front of
	/// a loop statement (``StatementKind/whileLoop(_:)``,
	/// ``StatementKind/forLoop(_:)``) does it name a loop; any other label
	/// is a symbol that names nothing a jump could reach.
	public var labels: [StatementLabel]

	/// Creates a statement node.
	public init(kind: StatementKind, range: SourceRange, labels: [StatementLabel] = []) {
		self.kind = kind
		self.range = range
		self.labels = labels
	}
}

/// A label in front of a statement, as in `OUTER-LOOP: while … { … }`.
public struct StatementLabel: Equatable, Sendable {
	/// The name.
	public var name: String
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The source covered by the name and the colon after it.
	public var range: SourceRange

	/// Creates a label.
	public init(name: String, nameRange: SourceRange, range: SourceRange) {
		self.name = name
		self.nameRange = nameRange
		self.range = range
	}
}

/// The forms of a statement.
public indirect enum StatementKind: Equatable, Sendable {
	/// An expression evaluated for its value or effect.
	case expression(Expr)
	/// A bare block, run once where it stands.
	case block(Block)
	/// An `if` or `unless` statement with its branches.
	case conditional(Conditional)
	/// A `while`, `until` or `repeat` loop.
	case whileLoop(WhileLoop)
	/// A `for` loop.
	case forLoop(ForLoop)
	/// A `loop` statement, with or without its three expressions.
	case loop(CountedLoop)
	/// An expression or a bare block governed by statement modifiers.
	case modified(ModifiedStatement)
	/// A `use` statement.
	case use(UseStatement)
	/// A `CATCH` or `CONTROL` block. It handles what is thrown while the
	/// innermost enclosing scope runs, wherever in that scope it stands.
	case handler(HandlerBlock)
	/// A `when` or `default` statement.
	case when(WhenStatement)
	/// A `given` statement.
	case given(GivenStatement)
	/// `unit module Name;`: the rest of the file is the body of the package.
	case unit(UnitDeclaration)
}

/// A package declared for the rest of the file: `unit module Name;`.
///
/// The statement stands in the outermost scope of the file, and no package
/// with a block of its own is declared in front of it. The compilation
/// environment is told at once (``Declaration/unitPackage(_:)``): from the
/// statement on, the outermost scope is the scope of the package, exactly
/// as if the rest of the file stood in the block of `module Name { … }`.
/// What was declared in front of the statement does not belong to the
/// package. The statement itself does nothing when the program runs.
public struct UnitDeclaration: Equatable, Sendable {
	/// The keyword after `unit`.
	public var keyword: PackageKeyword
	/// The name.
	public var name: Name
	/// The source covered by the name, without its adverbs.
	public var nameRange: SourceRange
	/// The adverbs written directly after the name, in source order, as in
	/// `unit module M:ver<0.0.1>:auth<me>`. They say which module this is
	/// and change nothing about how its text is read.
	public var adverbs: [PairLiteral]
	/// `is export` written after the name, with its tags; nil when the
	/// trait is not written. See ``PackageDeclaration/export``.
	public var export: ExportTrait? {
		get {
			return exportStorage.first
		}
		set {
			exportStorage = newValue.map { [$0] } ?? []
		}
	}
	/// Holds ``export``: empty or one element.
	private var exportStorage: [ExportTrait] = []

	/// Creates a unit declaration node.
	public init(keyword: PackageKeyword, name: Name, nameRange: SourceRange, adverbs: [PairLiteral] = []) {
		self.keyword = keyword
		self.name = name
		self.nameRange = nameRange
		self.adverbs = adverbs
	}
}

/// A trait the language does not define, written with `is` on a
/// declaration, as in `sub f is cached(5) { … }` and `has $.x is noted`.
///
/// The parser reads such a trait only where the text has declared a
/// routine under the name `trait_mod:<is>` further up. What the trait
/// means is up to that routine: when the declaration takes effect, the
/// routine is called with what is being declared (the routine, the
/// attribute, the variable) as its first argument and the trait as a
/// named argument, whose name is ``name`` and whose value is
/// ``argument``, or `True` without one. When no candidate of the routine
/// takes that call, the trait is unknown and the declaration is an error.
///
/// The same trait written twice on one declaration is listed twice.
///
/// A trait whose word is the name of a type (``namesType``), as in
/// `sub f is described('short')` with a role `described`, is handed over
/// differently: the type itself is the second argument of the call and
/// the value of ``argument``, when written, the third; nothing is passed
/// by name.
public struct CustomTrait: Equatable, Sendable {
	/// True when the word after `is` stood for a type where the trait
	/// was read.
	public var namesType = false
	/// The word after `is`.
	public var name: Name
	/// The source covered by the word.
	public var nameRange: SourceRange
	/// What is written directly after the word: an expression in
	/// parentheses (``ExprKind/parentheses(_:)``) or words in angle
	/// brackets (``ExprKind/wordList(_:)``); nil when nothing is. It is
	/// read in the scope the declaration stands in.
	public var argument: Expr?
	/// The source covered by the whole trait, from `is` on.
	public var range: SourceRange

	/// Creates a trait node.
	public init(name: Name, nameRange: SourceRange, argument: Expr?, range: SourceRange) {
		self.name = name
		self.nameRange = nameRange
		self.argument = argument
		self.range = range
	}
}

/// `is export` on a declaration: a program that loads the module the
/// declaration stands in can get what is declared under its name.
public struct ExportTrait: Equatable, Sendable {
	/// The default tag: what a `use` without tags of its own asks for.
	public static let defaultTag = "DEFAULT"

	/// The tags in source order, without repetitions: ``defaultTag`` alone
	/// for `is export` without arguments or with empty parentheses, the
	/// names written for `is export(:a, :b)`. The tag `ALL`, which stands
	/// for every exported declaration, is never listed unless written.
	public var tags: [String]
	/// The source covered by the trait, from `is` to the end of its arguments.
	public var range: SourceRange

	/// Creates an export trait.
	public init(tags: [String] = [ExportTrait.defaultTag], range: SourceRange) {
		self.tags = tags
		self.range = range
	}
}

/// `is DEPRECATED` on a routine, a method, a class or an attribute: a use
/// of what is declared is noted, and the uses are reported when the
/// program ends.
public struct DeprecationTrait: Equatable, Sendable {
	/// What the report tells the reader to use instead: the argument
	/// written in parentheses after the trait. Nil when none is written or
	/// the parentheses are empty.
	///
	/// The node is one of two kinds, and either gives the same value in
	/// whatever scope its code is emitted: a ``ExprKind/string(_:)`` for a
	/// text written out, or a ``ExprKind/statementPrefix(_:)`` with the
	/// keyword ``StatementPrefixKeyword/begin`` around any other
	/// expression, which has been handed to the compilation environment
	/// like a `BEGIN` written in the program: the argument of a trait is
	/// computed once, while the program is read.
	public var replacement: Expr?
	/// The source covered by the trait, from `is` to the end of its argument.
	public var range: SourceRange

	/// Creates a deprecation trait.
	public init(replacement: Expr? = nil, range: SourceRange) {
		self.replacement = replacement
		self.range = range
	}
}

/// A `given` statement: a block run once with a value as its topic.
///
/// The value of the statement is the value of the block, which a `when` or
/// `default` statement in it may end early. The block gets the topic the
/// way the body of a `for` loop gets its element: ``signature`` is nil when
/// the block has no arrow and the value is `$_`; with an arrow the value is
/// bound to the parameter, which is declared in the scope of the block.
public struct GivenStatement: Equatable, Sendable {
	/// The value the block is given.
	public var topic: Expr
	/// The parameters written after an arrow, or nil when there is no arrow.
	public var signature: Signature?
	/// The block.
	public var body: Block
	/// The source covered by the keyword.
	public var keywordRange: SourceRange

	/// Creates a `given` node.
	public init(topic: Expr, signature: Signature?, body: Block, keywordRange: SourceRange) {
		self.topic = topic
		self.signature = signature
		self.body = body
		self.keywordRange = keywordRange
	}
}

/// The two kinds of blocks that handle what a scope throws.
public enum HandlerKind: String, Hashable, Sendable {
	/// Handles exceptions.
	case `catch` = "CATCH"
	/// Handles control exceptions: loop control, `return`, warnings.
	case control = "CONTROL"
}

/// A `CATCH` or `CONTROL` block.
///
/// The node stays where it was written in the statement list, but it belongs
/// to the whole innermost scope around it: the block, routine or unit whose
/// statements hold it, also when parentheses or brackets stand in between.
/// A scope has at most one handler of each kind; the parser rejects a second.
///
/// The scope of ``body`` is opened with ``ScopeKind/handler``: the handler
/// has a topic, an exception variable and a match variable of its own, and
/// the topic is what was thrown.
public struct HandlerBlock: Equatable, Sendable {
	/// Which handler this is.
	public var kind: HandlerKind
	/// The block that runs when something is thrown.
	public var body: Block
	/// The source covered by the keyword.
	public var keywordRange: SourceRange

	/// Creates a handler node.
	public init(kind: HandlerKind, body: Block, keywordRange: SourceRange) {
		self.kind = kind
		self.body = body
		self.keywordRange = keywordRange
	}
}

/// A `when` or `default` statement.
///
/// When the topic matches the condition, the block runs and its value
/// becomes the value of the enclosing block, which is left at once; a
/// `default` block always runs. The topic is the one in effect where the
/// statement stands; the block opens an ordinary scope.
public struct WhenStatement: Equatable, Sendable {
	/// What the topic is matched against; nil for `default`.
	public var condition: Expr?
	/// The block.
	public var body: Block
	/// The source covered by the keyword.
	public var keywordRange: SourceRange

	/// Creates a `when` or `default` node.
	public init(condition: Expr?, body: Block, keywordRange: SourceRange) {
		self.condition = condition
		self.body = body
		self.keywordRange = keywordRange
	}
}

/// A block: statements in a lexical scope of their own.
public struct Block: Equatable, Sendable {
	/// The statements of the block.
	public var statements: [Statement]
	/// The scope the compilation environment opened for the block.
	public var scope: ScopeID
	/// The source covered by the block, braces included.
	public var range: SourceRange
	/// The parameters the block takes because of the variables used
	/// directly in it: the placeholder variables (`$^a`, `$:a`) and the
	/// two that collect what is left (`@_`, `%_`). Each stands once, in
	/// the order of the signature they make up: the positional ones in the
	/// order of their names without sigil and twigil, then the named ones
	/// in the order of their names, then `@_`, then `%_`. With any of
	/// them the block takes exactly these arguments and no topic of its
	/// own. Empty for a block without them. A block, a routine or a method
	/// that has a signature never has any.
	public var placeholders: [Placeholder]
	/// The phasers that belong to the block: the phases of every
	/// ``ExprKind/phaser(_:)`` written directly in its scope, wherever in
	/// a statement it stands (in parentheses, in the statement after
	/// another phaser or a statement prefix, in the signature of the
	/// block), and of every `will` block of a variable declared there
	/// (``VariablePhase/blockPhase``). What is written in a block nested
	/// in this one belongs to that block. Empty for a block without any.
	public var phases: BlockPhaseSet

	/// Creates a block node.
	public init(
		statements: [Statement],
		scope: ScopeID,
		range: SourceRange,
		placeholders: [Placeholder] = [],
		phases: BlockPhaseSet = []
	) {
		self.statements = statements
		self.scope = scope
		self.range = range
		self.placeholders = placeholders
		self.phases = phases
	}

	/// The signature ``placeholders`` stand for, or nil for a block
	/// without any. Its range is the range of the block.
	public var implicitSignature: Signature? {
		if placeholders.isEmpty {
			return nil
		}
		return Signature(parameters: placeholders.map { $0.parameter }, range: range)
	}
}

/// A parameter a block has because a variable in it asks for one.
public struct Placeholder: Equatable, Sendable {
	/// The variable as first written in the block, twigil included:
	/// `$^a`, `$:a`, `@_`, `%_`. In the block the parameter is known under
	/// this name and under the name without the twigil.
	public var written: Variable
	/// The parameter, as a signature would spell it. Its variable has no
	/// twigil. `$^a` gives a required positional parameter, `$:a` a
	/// required named one, `@_` and `%_` the parameters that collect the
	/// remaining positional and named arguments.
	public var parameter: Parameter

	/// Creates a placeholder node.
	public init(written: Variable, parameter: Parameter) {
		self.written = written
		self.parameter = parameter
	}
}

/// An `if`, `unless`, `with` or `without` statement.
///
/// A branch written with `with`, `orwith` or `without` tests whether the
/// value of its condition is defined, not whether it is true, and its block
/// gets that value as its topic (or as its parameter after an arrow). The
/// two kinds of branches mix freely after the first one. The block after
/// `else` gets the value of the condition tested last as its topic when
/// that branch was written with `with` or `orwith`.
public struct Conditional: Equatable, Sendable {
	/// The branches with a condition, in source order; the first one is the `if` or `unless` itself.
	public var branches: [ConditionalBranch]
	/// The block of the `else` branch, if there is one.
	public var elseBlock: Block?
	/// The parameters written after `else ->`, or nil without an arrow. They
	/// are declared in the scope of ``elseBlock`` and receive the value of
	/// the condition tested last.
	public var elseSignature: Signature?

	/// Creates a conditional node.
	public init(branches: [ConditionalBranch], elseBlock: Block?, elseSignature: Signature? = nil) {
		self.branches = branches
		self.elseBlock = elseBlock
		self.elseSignature = elseSignature
	}
}

/// The keyword that introduces a conditional branch.
public enum ConditionalKeyword: String, Equatable, Sendable {
	/// The branch runs when its condition is true.
	case `if`
	/// The branch runs when its condition is false.
	case unless
	/// Like `if`, tried when no earlier branch ran.
	case elsif
	/// The branch runs when the value of its condition is defined; the
	/// block gets the value as its topic.
	case with
	/// Like `with`, tried when no earlier branch ran.
	case orwith
	/// The branch runs when the value of its condition is not defined; the
	/// block gets the value as its topic. Only the first branch of a
	/// statement is written this way, and no other branch follows it.
	case without

	/// True for the branches that test whether the value is defined and
	/// hand it to their block.
	public var testsDefinedness: Bool {
		switch self {
		case .if, .unless, .elsif: return false
		case .with, .orwith, .without: return true
		}
	}
}

/// One branch of a conditional statement.
public struct ConditionalBranch: Equatable, Sendable {
	/// The keyword of the branch.
	public var keyword: ConditionalKeyword
	/// The condition.
	public var condition: Expr
	/// The parameters written after `->` in front of the block, or nil
	/// without an arrow. They are declared in the scope of ``body`` and
	/// receive the value of the condition.
	public var signature: Signature?
	/// The block run when the branch is chosen.
	public var body: Block
	/// The source covered by the branch, keyword included.
	public var range: SourceRange

	/// Creates a branch node.
	public init(
		keyword: ConditionalKeyword,
		condition: Expr,
		signature: Signature? = nil,
		body: Block,
		range: SourceRange
	) {
		self.keyword = keyword
		self.condition = condition
		self.signature = signature
		self.body = body
		self.range = range
	}
}

/// The keyword of a loop that runs while a condition allows it.
public enum LoopKeyword: String, Equatable, Sendable {
	/// The loop goes on as long as the condition is true.
	case `while`
	/// The loop goes on as long as the condition is false.
	case until
}

/// A `while` or `until` loop, also in its `repeat` forms.
public struct WhileLoop: Equatable, Sendable {
	/// The keyword in front of the condition.
	public var keyword: LoopKeyword
	/// The condition.
	public var condition: Expr
	/// True for a loop written with `repeat`: the body runs once before the
	/// condition is tested for the first time. Where the condition stands,
	/// in front of the body or after it, makes no difference.
	public var testsAfterBody: Bool
	/// The parameters written after `->` in front of the body, or nil
	/// without an arrow. They are declared in the scope of ``body`` and
	/// receive the value the condition had when it was last tested, which in
	/// the first turn of a `repeat` loop is no value at all.
	public var signature: Signature?
	/// The body.
	public var body: Block

	/// Creates a loop node.
	public init(keyword: LoopKeyword, condition: Expr, testsAfterBody: Bool, signature: Signature?, body: Block) {
		self.keyword = keyword
		self.condition = condition
		self.testsAfterBody = testsAfterBody
		self.signature = signature
		self.body = body
	}
}

/// A `loop` statement: `loop { … }` or `loop (first; condition; step) { … }`.
///
/// ``initializer`` runs once, in front of the first turn. ``condition`` is
/// tested in front of every turn, the first included, and the loop ends
/// when it is false; without one the loop goes on until something leaves
/// it. ``step`` runs after every turn that is followed by another test of
/// the condition: after the body has run to its end and after `next`, but
/// not after `last`, and `redo` starts the body again without it.
///
/// The three expressions are no part of ``body``: they belong to the scope
/// the statement stands in, so a variable declared in one of them is
/// visible in the body and stays visible after the loop. The body takes no
/// parameters. Like the other loops, the statement gives `Nil` as the last
/// statement of a routine, and the values of its turns where a value is
/// asked of it (in parentheses, after `do`).
public struct CountedLoop: Equatable, Sendable {
	/// The first expression in the parentheses, if written.
	public var initializer: Expr?
	/// The second expression in the parentheses, if written.
	public var condition: Expr?
	/// The third expression in the parentheses, if written.
	public var step: Expr?
	/// The body.
	public var body: Block
	/// The source covered by the keyword.
	public var keywordRange: SourceRange

	/// Creates a `loop` node.
	public init(initializer: Expr?, condition: Expr?, step: Expr?, body: Block, keywordRange: SourceRange) {
		self.initializer = initializer
		self.condition = condition
		self.step = step
		self.body = body
		self.keywordRange = keywordRange
	}
}

/// A `for` loop.
public struct ForLoop: Equatable, Sendable {
	/// The expression whose values the loop goes through.
	public var source: Expr
	/// The parameters written after `->` in front of the body; each turn
	/// takes as many values as there are parameters. Nil without an arrow:
	/// the body then gets each value as its topic.
	public var signature: Signature?
	/// The body. Its scope holds the parameters.
	public var body: Block

	/// Creates a loop node.
	public init(source: Expr, signature: Signature?, body: Block) {
		self.source = source
		self.signature = signature
		self.body = body
	}
}

/// The keywords that can follow a statement as its modifier.
public enum StatementModifierKeyword: String, Equatable, Sendable {
	/// The statement runs when the expression is true.
	case `if`
	/// The statement runs when the expression is false.
	case unless
	/// The statement runs again and again while the expression is true.
	case `while`
	/// The statement runs again and again while the expression is false.
	case until
	/// The statement runs once for every value of the expression, with the value as the topic.
	case `for`
	/// The statement runs once, with the value of the expression as the topic.
	case given
	/// The statement runs when the value of the expression is defined, with
	/// that value as the topic.
	case with
	/// The statement runs when the value of the expression is not defined,
	/// with that value as the topic.
	case without
	/// The statement runs when the topic matches the value of the
	/// expression, tested the way the `when` statement tests it. Nothing
	/// else follows from the match: the block around the statement goes on
	/// with its next statement.
	case when

	/// True for the modifiers that stand where a loop does: those that run
	/// the statement repeatedly, and `given`, which may follow a condition
	/// the same way (`say $_ if $_ > 1 given $x`).
	public var isLoop: Bool {
		switch self {
		case .if, .unless, .with, .without, .when: return false
		case .while, .until, .for, .given: return true
		}
	}

	/// True for the modifiers under which a block written as the whole
	/// statement is run, not taken as a value: bare braces are a
	/// ``StatementKind/block(_:)`` even where braces are otherwise values,
	/// and an arrow block is called with what the modifier hands on (the
	/// value of the condition, the topic, the elements). This is the one
	/// place that says which modifiers do so.
	public var runsBlockBody: Bool {
		switch self {
		case .if, .unless, .with, .without, .given, .for, .while, .until: return true
		case .when: return false
		}
	}
}

/// One modifier after a statement.
public struct StatementModifier: Equatable, Sendable {
	/// The keyword.
	public var keyword: StatementModifierKeyword
	/// The expression after the keyword.
	public var expression: Expr
	/// The source covered by the keyword.
	public var keywordRange: SourceRange

	/// Creates a modifier node.
	public init(keyword: StatementModifierKeyword, expression: Expr, keywordRange: SourceRange) {
		self.keyword = keyword
		self.expression = expression
		self.keywordRange = keywordRange
	}
}

/// A statement with modifiers after it, as in `say $_ if $_ > 1 for @a`.
///
/// The only chain the language allows is a condition followed by a loop, so
/// the node has one place for each instead of a list. At least one of the
/// two is present. With both, the loop is the outer one: the condition is
/// tested anew in every turn. No modifier opens a scope.
public struct ModifiedStatement: Equatable, Sendable {
	/// What the modifiers govern: an expression statement, or a bare block,
	/// which is run (not taken as a value) each time. Under a modifier
	/// whose ``StatementModifierKeyword/runsBlockBody`` is true, braces
	/// alone are always the latter, wherever the statement stands; a block
	/// with ``Block/placeholders`` is then handed what the modifier has
	/// (the value of the condition, the topic, the elements).
	public var body: Statement
	/// The `if`, `unless`, `with` or `without` modifier, if there is one.
	/// After `with` and `without` the value of the expression is the topic
	/// of ``body``.
	public var condition: StatementModifier?
	/// The `while`, `until`, `for` or `given` modifier, if there is one.
	public var loop: StatementModifier?

	/// Creates a modified statement node.
	public init(body: Statement, condition: StatementModifier?, loop: StatementModifier?) {
		self.body = body
		self.condition = condition
		self.loop = loop
	}
}

/// What a `use` statement names.
public enum UseTarget: Equatable, Sendable {
	/// A module, by name.
	case module(Name)
	/// A language version, as written after the `v`: `6`, `6.d`.
	case version(String)
}

/// The keywords of the statements that load a module or take names from one.
public enum UseKeyword: String, Equatable, Sendable {
	/// `use`: load the module and take the names it exports.
	case use
	/// `need`: load the module and take nothing but its name.
	case need
	/// `import`: take the names a package that is already known exports.
	case `import`
	/// `no`: switch off what `use` of the same name switches on.
	case no
	/// `require`: load the module when the statement is reached, not
	/// when it is read. The value of the statement is the module. Only
	/// the names listed after the module are taken from it.
	case require
}

/// A tag written after the name of a module, as in `use M :extra`: a
/// group of exported names to take.
public struct ModuleTag: Equatable, Sendable {
	/// The name, without the colon.
	public var name: String
	/// The source covered by the name, without the colon.
	public var range: SourceRange

	/// Creates a tag node.
	public init(name: String, range: SourceRange) {
		self.name = name
		self.range = range
	}
}

/// A `use`, `need`, `import` or `no` statement. Whether the module exists
/// and what it brings into scope is for the compiler to say.
///
/// What follows the name is one list. Its members written as a colon and a
/// word alone (`:tag`) are in ``tags``; all the others, in source order,
/// are in ``arguments``. After `lib` nothing is a tag: the whole list is in
/// ``arguments``.
public struct UseStatement: Equatable, Sendable {
	/// The keyword.
	public var keyword: UseKeyword
	/// The module or the language version. A version only follows `use`.
	public var target: UseTarget
	/// The source covered by the name or the version, without adverbs.
	public var targetRange: SourceRange
	/// The adverbs written directly after the name of the module, in source
	/// order, as in `use M:ver<1.0>`. They narrow down which module is meant.
	public var adverbs: [PairLiteral]
	/// The tags in source order; a tag written twice is listed twice.
	public var tags: [ModuleTag]
	/// The values after the name that are not tags: one expression, or a
	/// list written with commas when there are several; nil when there is
	/// none. After `lib` these are the directories to look for modules in.
	/// The parser does not evaluate the expression, and names in it are
	/// looked up like anywhere else.
	public var arguments: Expr?
	/// The expression that gives the name of the module, as in
	/// `require ::($name)`: its text is known only when the statement
	/// runs. Only after `require`; ``target`` is then a module whose name
	/// has no parts. Nil when the name is written out.
	public var computedName: Expr? {
		get {
			return computedNameStorage.first
		}
		set {
			computedNameStorage = newValue.map { [$0] } ?? []
		}
	}
	/// Holds ``computedName``: empty or one element.
	private var computedNameStorage: [Expr] = []

	/// Creates a `use` node.
	public init(
		keyword: UseKeyword = .use,
		target: UseTarget,
		targetRange: SourceRange,
		adverbs: [PairLiteral] = [],
		tags: [ModuleTag] = [],
		arguments: Expr? = nil
	) {
		self.keyword = keyword
		self.target = target
		self.targetRange = targetRange
		self.adverbs = adverbs
		self.tags = tags
		self.arguments = arguments
	}
}

// MARK: - Expressions

/// One expression.
public struct Expr: Equatable, Sendable {
	/// What the expression is.
	public var kind: ExprKind
	/// The source covered by the expression.
	public var range: SourceRange

	/// Creates an expression node.
	public init(kind: ExprKind, range: SourceRange) {
		self.kind = kind
		self.range = range
	}
}

/// The forms of an expression.
public indirect enum ExprKind: Equatable, Sendable {
	/// An integer literal.
	case integer(IntegerLiteral)
	/// A literal with a decimal point and no exponent: an exact rational.
	case decimal(DecimalLiteral)
	/// A literal with an exponent: a floating-point number.
	case floating(FloatingLiteral)
	/// A string literal without interpolation.
	case string(String)
	/// A string literal with interpolated parts.
	case interpolated([StringSegment])
	/// A variable.
	case variable(Variable)
	/// The name of a type, standing for its type object.
	case typeName(Name)
	/// A name known to stand for a value, such as an enumeration value or a constant.
	case termName(Name)
	/// A term from the operator table, such as `now`; the payload is its symbol.
	case term(String)
	/// Parentheses around a list of statements.
	case parentheses([Statement])
	/// A prefix operator applied to an operand.
	case prefix(OperatorReference, Expr)
	/// A postfix operator applied to an operand.
	case postfix(OperatorReference, Expr)
	/// An infix operator applied to a left and a right operand.
	case infix(OperatorReference, Expr, Expr)
	/// A list-associative operator applied to all its operands at once.
	case listInfix(OperatorReference, [Expr])
	/// One or more chained comparisons.
	case chain(Chain)
	/// The conditional operator `?? !!`.
	case ternary(Ternary)
	/// An assignment with `=`.
	case assignment(Assignment)
	/// An assignment operator made from an infix operator, such as `+=`.
	case compoundAssignment(CompoundAssignment)
	/// A call of a routine by name.
	case call(Call)
	/// A method call.
	case methodCall(MethodCall)
	/// A variable declaration, optionally with an initializer.
	case declaration(VariableDeclaration)
	/// A list of words in angle brackets, such as `<a b c>`.
	case wordList(WordList)
	/// An array composer: square brackets around a list of statements.
	case arrayComposer([Statement])
	/// A block in braces used as a value.
	case block(Block)
	/// A subscript after an expression, such as `@a[0]`.
	case subscripted(Subscript)
	/// A subscript whose indices or keys are cut by semicolons, one
	/// dimension for every level, such as `@a[1; 2]` and `%h{'a'; 'b'}`.
	case dimensionSubscript(DimensionSubscript)
	/// A call of the value of an expression, such as `$code(1)`.
	case invocation(Invocation)
	/// A routine declaration; its value is the routine.
	case routine(RoutineDeclaration)
	/// A statement prefix such as `try` with the block or statement it governs.
	case statementPrefix(StatementPrefix)
	/// A phaser of the block around it, such as `LEAVE { … }`, written
	/// where the term stands.
	case phaser(Phaser)
	/// A regex literal.
	case regex(RegexLiteral)
	/// A binding with `:=`.
	case binding(Binding)
	/// A pair whose key is a bare word, as in `a => 1`.
	case pair(PairLiteral)
	/// A hash composer: braces that hold nothing, or a list that starts with a pair or a hash.
	case hashComposer(HashComposer)
	/// A block with its parameters written after an arrow, used as a value: `-> $a, $b { … }`.
	case arrowBlock(ArrowBlock)
	/// Braces with a colon in front of them, as in `:{ $key => 1 }`: a hash
	/// whose keys are kept as the objects they are instead of being turned
	/// into strings. The content is that of ``hashComposer(_:)``.
	case objectHashComposer(HashComposer)
	/// `{*}`: in the body of a `proto` routine, the call of the candidate
	/// chosen by the arguments the routine was called with. The term may
	/// stand anywhere; outside of a dispatch it fails when it runs.
	case protoDispatch
	/// A call of a method whose name is the value of a quoted string, as in `$x."$name"(1)`.
	case indirectMethodCall(IndirectMethodCall)
	/// A package declared with its block, such as `module M { … }`.
	case package(PackageDeclaration)
	/// The name of a label that is in scope, standing for the label: the
	/// argument of `next`, `last` and `redo`, which are ordinary calls, and
	/// a value like any other elsewhere.
	case label(Name)
	/// A class declared with its block, such as `class A is B { … }`.
	case classDeclaration(ClassDeclaration)
	/// An attribute declared with `has`.
	case attributeDeclaration(AttributeDeclaration)
	/// A method declared with `method` or `submethod`; its value is the method.
	case method(MethodDeclaration)
	/// A regex declared as a method in the body of a grammar, a class or a
	/// role: `token name { … }`, `proto token name {*}`.
	case regexMethod(RegexMethodDeclaration)
	/// `self`: the object the enclosing method was called on.
	case selfReference
	/// An attribute of the object the enclosing method was called on, read
	/// or written directly: `$!x`, `@!x`, `%!x`. The twigil of the variable
	/// is ``Twigil/attribute``. The attribute belongs to the innermost class
	/// around the use, also when a parent has one of the same name.
	case attributeVariable(Variable)
	/// `$?CLASS` or `::?CLASS`: the type object of the innermost class
	/// around the term; the payload is the name of that class as declared.
	case currentClass(Name)
	/// A call of a method of the metaobject, as in `$x.^name`: the method is
	/// looked up on what `.HOW` gives for the invocant, and the invocant is
	/// passed in front of the arguments written.
	case metaMethodCall(MethodCall)
	/// A sigil directly in front of parentheses, as in `@( … )`.
	case contextualizer(Contextualizer)
	/// A role declared with its block, such as `role R[::T] does Q { … }`.
	case roleDeclaration(RoleDeclaration)
	/// A type declared as another type narrowed by a condition, such as
	/// `subset Positive of Int where { $_ > 0 }`.
	case subsetDeclaration(SubsetDeclaration)
	/// The name of a type with arguments in square brackets directly after
	/// it, as in `R[Int, 'a']`: the type the arguments select. The payload
	/// always has ``TypeConstraint/arguments`` and never says anything
	/// about definedness. Whether the type takes arguments at all is not
	/// known to the parser.
	case parameterizedType(TypeConstraint)
	/// `$?ROLE` or `::?ROLE`: the type object of the innermost role around
	/// the term; the payload is the name of that role as declared. When the
	/// role takes arguments, this is the role as the arguments in effect
	/// selected it.
	case currentRole(Name)
	/// `$?CLASS` or `::?CLASS` written in a role: the type object of the
	/// class the role is being added to, which differs from one use of the
	/// role to the next. The payload is the name of the innermost role
	/// around the term, as declared. In a class the same text is
	/// ``currentClass(_:)``.
	case composingClass(Name)
	/// `$?PACKAGE` or `::?PACKAGE`: the innermost package, module, class or
	/// role around the term, or the package of the whole program when there
	/// is none. In a role this is the role, not the class it is added to.
	case currentPackage
	/// `$?MODULE` or `::?MODULE`: the innermost module around the term,
	/// also from a class or a package inside that module, and the module
	/// the rest of the file belongs to after `unit module`. Unlike
	/// ``currentPackage`` it skips every class, role and package on the
	/// way out. The term is refused where no module is around it.
	case currentModule
	/// A call of a method named together with the type to take it from, as
	/// in `$x.Foo::bar(1)`.
	case qualifiedMethodCall(QualifiedMethodCall)
	/// A name without a sigil declared for a value: `my \x = …`.
	case termDeclaration(TermDeclaration)
	/// A method call written with `.=`, as in `@a .= sort` and
	/// `$x.=trim`: the method is called on the invocant, and what it gives
	/// is assigned to the invocant, which is evaluated once. The value of
	/// the term is the invocant after the assignment.
	case methodCallAssignment(MethodCall)
	/// Several variables declared at once, as in `my ($a, $b) = 1, 2`.
	case declarationList(VariableListDeclaration)
	/// A variable declared without a name, as in `my $ = 5`.
	case anonymousVariable(AnonymousVariableDeclaration)
	/// An argument list as a value, written `\(1, :a)`: the positional and
	/// the named arguments, kept apart as a call would pass them.
	case capture(ArgumentList)
	/// The name of a type followed by `:D`, `:U` or `:_`, as in `Any:U`:
	/// the type narrowed to its instances or to its type objects. The
	/// payload always has ``TypeConstraint/definedness``; it has
	/// ``TypeConstraint/arguments`` when square brackets stand between the
	/// name and the colon.
	case definiteType(TypeConstraint)
	/// The name of a type with parentheses directly after it that hold
	/// the name of a type or nothing, as in `Int(Str)`, `Int()` and
	/// `Int:D(Cool)`: the type that takes a value of the type in the
	/// parentheses and turns it into one of the type in front. The payload
	/// always has ``TypeConstraint/coercionSource``, which is `Any` with
	/// an empty range for empty parentheses and may be such a type itself
	/// (`A(B(C))`); it has ``TypeConstraint/arguments`` and
	/// ``TypeConstraint/definedness`` when they are written between the
	/// name and the parentheses. Parentheses that hold anything else make
	/// a call of the type (`Int("8")`), which is not this node; applied
	/// to this node they call the type it stands for (`Int(Str)("8")`).
	case coercionType(TypeConstraint)
	/// A name walked through packages of the language itself or through
	/// computed parts, as in `$MY::x`, `CALLER::`, `::<$x>` and
	/// `$::($name)`; see ``PseudoPackageTerm``.
	case pseudoPackage(PseudoPackageTerm)
	/// An enumeration declared with its values, such as `enum A <a b c>`.
	case enumDeclaration(EnumDeclaration)
	/// A regex written with `m`, as in `m/\d+/`: unlike
	/// ``regex(_:)``, which is a value, it is matched against the topic
	/// where it stands, and the value of the term is the result of that
	/// match, which is also stored in `$/`.
	case match(RegexLiteral)
	/// An expression with the Whatever star among the operands of its
	/// operators, as in `* + 1` and `*.so`: a routine that takes one
	/// argument for every star.
	case whateverCode(WhateverCode)
	/// The place of a star in the body of a ``whateverCode(_:)`` node: the
	/// argument of that number, counted from zero. It stands nowhere else.
	case whateverParameter(Int)
	/// A class declared without a name, as in `class { method m { 42 } }`.
	/// The payload is what a class with a name has, except that its name
	/// is a made-up one that no program can write (``ClassDeclaration/anonymousName``),
	/// its scope is nil and nothing is declared for it: the value of the
	/// term is the only way to the class. Every evaluation of the
	/// program text gives the same class.
	///
	/// After `anon`, as in `anon class Foo { … }`, the class has the name
	/// that is written: it shows that name, and still nothing is declared
	/// for it, not even in its own body.
	case anonymousClass(ClassDeclaration)
	/// `augment class Name { … }`: the body adds to a class that exists.
	case typeAugmentation(TypeAugmentation)
	/// A trait after `also` in the body of a class or a role, as in
	/// `also is Parent`. The trait itself is in the node of the type, with
	/// the traits of its head and behind them; this node only stands where
	/// the statement stood. The payload is the trait as written, without
	/// `also`. The term does nothing when it runs and has no value.
	case alsoTrait(String)
	/// `has ($a, $.b)`: several attributes declared at once, in source
	/// order; each is what ``attributeDeclaration(_:)`` holds, without a
	/// default value. A type written in front of the parentheses and the
	/// traits written behind them are in every one of them.
	case attributeGroup([AttributeDeclaration])
	/// `temp` or `let` in front of a term, as in `temp $x = 5`: the term
	/// gets back the value it has now when the block around is left.
	case localized(Localized)
	/// A constant, as in `constant X = 5`, `my Int constant $x = 5` and
	/// `constant @ = 1, 2`.
	case constantDeclaration(ConstantDeclaration)
	/// Variables declared as the parameters of a signature and bound to the
	/// parts of a value, as in `my ($a, [$b, $c], :$n) := $value`.
	case signatureBinding(SignatureBinding)
	/// A signature written as a value, as in `:($a, Int $b)`.
	case signatureLiteral(SignatureLiteral)
	/// A number literal with `i` directly after it, as in `2i`, `1.5i` and
	/// `1e3i`: the complex number with no real part and the literal as its
	/// imaginary part.
	case imaginary(NumericLiteral)
	/// One of the three terms that stand for code still to be written:
	/// `...`, `!!!` and `???`. Running the term fails, dies or warns, each
	/// with the same exception that says the code is a stub.
	case stub(StubKind)
	/// One of the terms of ``stub(_:)`` told what to say, as in
	/// `!!! "not yet"` and `...("later")`: the term fails, dies or warns
	/// the same way, and the text of its exception is the value of the
	/// expression, the first argument written after the term.
	case stubWithMessage(StubKind, Expr)
	/// A method call with `?`, `*` or `+` after the dot, or through a list
	/// of candidates: `$o.?m`, `$o.*m(1)`, `$o.+"$n"()`, `$o.@c()`.
	case dispatchCall(DispatchCall)
	/// A call of a private method: `self!m`, `$o!Other::m(1)`.
	case privateMethodCall(PrivateMethodCall)
	/// `trusts Name` in a class, also one after `augment`: the type named
	/// may call the private methods of the class. The term does nothing
	/// when it runs and has no value.
	case trustDeclaration(TrustDeclaration)
}

/// `trusts Name`: the innermost class around the statement lets the type
/// named call its private methods.
///
/// The statement may stand anywhere in the class, also in a block or a
/// method of its body, and counts from the moment it is read, whether or
/// not the code around it ever runs. The parser has checked that it
/// stands in a class and that the name is known as a type, which one only
/// announced is, or is `GLOBAL`, the package of the code outside of all
/// packages.
public struct TrustDeclaration: Equatable, Sendable {
	/// The type that is trusted; its range covers the name.
	public var trusted: TypeConstraint
	/// The name of the class that trusts, as declared.
	public var truster: Name

	/// Creates a trust declaration node.
	public init(trusted: TypeConstraint, truster: Name) {
		self.trusted = trusted
		self.truster = truster
	}
}

/// The terms that stand for code still to be written, by what running
/// one of them does.
public enum StubKind: String, Equatable, Sendable {
	/// `...`: gives a failure back to the caller.
	case fail = "..."
	/// `!!!`: throws.
	case die = "!!!"
	/// `???`: warns and goes on.
	case warn = "???"
}

/// Variables declared with a signature in the place of their list and
/// bound with `:=`: `my ($a, $b) := 1, 2`.
///
/// The value on the right is turned into an argument list (a list gives
/// its elements as positional arguments and its pairs as named ones, a hash
/// its pairs as named ones, an argument list is taken as it is), and the
/// signature is bound to that list the way the signature of a routine is
/// bound to the arguments of a call: types, conditions, default values,
/// nested signatures and parameters that collect the rest all apply, and a
/// list that does not fit throws what a call that does not fit throws.
///
/// The variables are declared in the scope the term stands in
/// (``Declaration/variable(scope:variable:)``; a name without a sigil as
/// ``Declaration/term(_:)``), in source order, before the right side is
/// read. Like parameters they cannot be assigned to unless they are written
/// with `is copy` or `is rw`, and binding one of them again is refused when
/// the program is read. The value of the term is the signature as an object.
public struct SignatureBinding: Equatable, Sendable {
	/// The declarator.
	public var scope: DeclarationScope
	/// The signature between the parentheses. It has neither an invocant
	/// nor a return type.
	public var signature: Signature
	/// The right side; it takes the whole list that follows the `:=`.
	public var value: Expr
	/// The source covered by the `:=`.
	public var operatorRange: SourceRange
	/// True when `=` stands in the place of `:=`
	/// (`my ($a where 2, $b) = 2, 4`): the values are taken the same way,
	/// and one that is refused fails as an assignment does.
	public var isAssignment: Bool

	/// Creates a signature binding node.
	public init(scope: DeclarationScope, signature: Signature, value: Expr, operatorRange: SourceRange, isAssignment: Bool = false) {
		self.scope = scope
		self.signature = signature
		self.value = value
		self.operatorRange = operatorRange
		self.isAssignment = isAssignment
	}
}

/// A signature written as a value: `:($a, Int $b)`, and the signature that
/// says what a parameter with the sigil `&` has to accept (`&f:(Str --> Bool)`).
///
/// The parameters are declared in a scope of their own, opened with
/// ``ScopeKind/routine`` in front of the parenthesis and closed behind it:
/// the code around the literal does not see them, and two literals in one
/// block may use the same names. The default values and the conditions of
/// the parameters belong to that scope, exactly as they would belong to a
/// routine with this signature and an empty body; the value of the term is
/// the signature such a routine has.
public struct SignatureLiteral: Equatable, Sendable {
	/// The signature.
	public var signature: Signature
	/// The scope the environment opened for the parameters.
	public var scope: ScopeID

	/// Creates a signature literal node.
	public init(signature: Signature, scope: ScopeID) {
		self.signature = signature
		self.scope = scope
	}
}

/// The words that put a value back when a block is left.
public enum LocalizerKeyword: String, Equatable, Sendable {
	/// The value comes back however the block is left.
	case temp
	/// The value comes back only when the block is left without success:
	/// by an exception, a failure, a jump out of it, or with an undefined
	/// value.
	case `let`
}

/// `temp` or `let` applied to a term.
///
/// The target is evaluated as what it stands for, not as its value: a
/// variable, an element of an array or of a hash, an attribute, or
/// anything else that gives a container, an array or a hash. What it holds
/// at that moment is remembered and put back when the innermost block
/// around the term is left. The value of the term is the target itself, so
/// it can be assigned to, incremented and called methods on. Whether the
/// target can be restored is only known when the program runs.
///
/// The two words bind like a symbolic unary operator. Whether an `=` after
/// the term assigns one value or a list follows from the target the way it
/// would without the word.
public struct Localized: Equatable, Sendable {
	/// The word.
	public var keyword: LocalizerKeyword
	/// What is to be restored.
	public var target: Expr
	/// The source covered by the word.
	public var keywordRange: SourceRange

	/// Creates a localizer node.
	public init(keyword: LocalizerKeyword, target: Expr, keywordRange: SourceRange) {
		self.keyword = keyword
		self.target = target
		self.keywordRange = keywordRange
	}
}

/// What a constant is declared as.
public enum ConstantTarget: Equatable, Sendable {
	/// A name without a sigil, as in `constant X` and `constant \x`; a use
	/// of it is ``ExprKind/termName(_:)``. The range covers the name
	/// without the backslash.
	case term(name: String, nameRange: SourceRange)
	/// A name with a sigil and without a twigil, as in `constant $x`; a
	/// use of it is ``ExprKind/variable(_:)``. The sigil says what the
	/// value has to be: anything after `$`, a positional value after `@`,
	/// an associative one after `%`, a callable one after `&`.
	case variable(Variable)
	/// A sigil alone, as in `constant @ = 1, 2`: nothing is declared, and
	/// only the value of the term gives access to the constant. The sigil
	/// means what it means in ``variable(_:)``.
	case anonymous(Sigil)
}

/// A constant: `constant X = 5`, `my Int constant $x = 5`,
/// `our constant @list = 1, 2`, `my Foo constant F .= new`.
///
/// The name stands for the value itself, never for a container, and cannot
/// be assigned or bound to afterwards. It is declared once the initializer
/// has been read: the initializer cannot use the constant it defines. A
/// second constant of the same name in one scope is an error. The value of
/// the term is the value of the constant.
///
/// The initializer always takes the whole list that follows it. Written
/// with `.=`, it is the call of the method on ``type``, and the parser
/// hands it on as ``Initializer/assign(_:)`` of that call.
public struct ConstantDeclaration: Equatable, Sendable {
	/// The declarator. Nil when none is written: the constant then belongs
	/// to the current package as well, like one declared with `our`. Never
	/// ``DeclarationScope/state``.
	public var scope: DeclarationScope?
	/// The type written in front of the word `constant`, if any; the value
	/// has to fit it. Only a constant with the sigil `$` or without a
	/// sigil takes one.
	public var type: TypeConstraint?
	/// What is declared.
	public var target: ConstantTarget
	/// The initializer; a constant always has one. `=` and `:=` give the
	/// same constant.
	public var initializer: Initializer
	/// `is export`, when written.
	public var export: ExportTrait?

	/// Creates a constant declaration node.
	public init(
		scope: DeclarationScope?,
		type: TypeConstraint? = nil,
		target: ConstantTarget,
		initializer: Initializer,
		export: ExportTrait? = nil
	) {
		self.scope = scope
		self.type = type
		self.target = target
		self.initializer = initializer
		self.export = export
	}
}

extension ConstantDeclaration {
	/// What the initializer is when it is one literal and nothing else;
	/// nil for every other initializer.
	public var literal: ConstantLiteral? {
		switch initializer {
		case .assign(let value), .bind(let value):
			return ConstantLiteral(value)
		}
	}
}

/// What is known of a constant from its text alone, when its initializer
/// is a single literal: a whole number, a decimal number, a number with
/// an exponent, a quoted text without interpolation, or `True` or `False`.
///
/// The value itself is computed when the program runs; this says ahead of
/// that what type it will be of and how it is shown, which is enough to
/// refuse a use the value can never fit.
public struct ConstantLiteral: Equatable, Sendable {
	/// The kinds of literal.
	public enum Kind: String, Equatable, Sendable {
		/// A whole number, of type `Int`.
		case integer
		/// A number with a decimal point, of type `Rat`.
		case decimal
		/// A number with an exponent or one written as a word, of type `Num`.
		case floating
		/// A text, of type `Str`.
		case string
		/// `True` or `False`, of type `Bool`.
		case boolean
	}

	/// The kind of literal.
	public var kind: Kind
	/// The value as a diagnostic shows it: the digits of a whole number
	/// in decimal, a decimal number without the zeros that end its
	/// fraction, a number with an exponent as written, the characters of
	/// a text without its quotes, `True` or `False`.
	public var shown: String

	/// The name of the type of the value.
	public var typeName: String {
		switch kind {
		case .integer: return "Int"
		case .decimal: return "Rat"
		case .floating: return "Num"
		case .string: return "Str"
		case .boolean: return "Bool"
		}
	}

	/// Creates a description.
	public init(kind: Kind, shown: String) {
		self.kind = kind
		self.shown = shown
	}

	/// Describes an expression that is one literal; nil for any other
	/// expression, a literal with a sign in front of it included.
	public init?(_ expression: Expr) {
		switch expression.kind {
		case .integer(let literal):
			guard literal.radix == 10 else {
				return nil
			}
			self.init(kind: .integer, shown: literal.digits)
		case .decimal(let literal):
			var fraction = Substring(literal.fractionDigits)
			while fraction.last == "0" {
				fraction = fraction.dropLast()
			}
			let shown = fraction.isEmpty ? literal.integerDigits : literal.integerDigits + "." + String(fraction)
			self.init(kind: .decimal, shown: shown)
		case .floating(let literal):
			self.init(kind: .floating, shown: literal.text)
		case .string(let text):
			self.init(kind: .string, shown: text)
		case .termName(let name) where name.parts == ["True"] || name.parts == ["False"]:
			self.init(kind: .boolean, shown: name.parts[0])
		default:
			return nil
		}
	}
}

/// A routine written as an expression with stars in it.
///
/// The routine takes exactly ``parameterCount`` positional arguments and
/// gives the value of ``body``, in which ``ExprKind/whateverParameter(_:)``
/// stands for each of them, numbered from the left. It has no scope and no
/// topic of its own and declares nothing: every name in the body means
/// what it means around the expression. Its type is `WhateverCode`.
///
/// A routine without parameters is an operand that an operator computes
/// only when it needs it, written out as code: under a cross, a zip or a
/// negation of an operator that does not compute all its operands, as in
/// `0 Xand (f(),)`, the operand is this node with the operand as its body,
/// and the routine of the operator calls it for the value.
public struct WhateverCode: Equatable, Sendable {
	/// The expression the routine computes: an operator applied to
	/// operands of which at least one is a parameter, or holds one under
	/// operators of its own; any expression for a routine without parameters.
	public var body: Expr
	/// How many arguments the routine takes; zero only for an operand
	/// written out as code.
	public var parameterCount: Int

	/// Creates a routine node.
	public init(body: Expr, parameterCount: Int) {
		self.body = body
		self.parameterCount = parameterCount
	}
}

/// One part of a name that is walked package by package.
public enum NameStep: Equatable, Sendable {
	/// A part written out: a package of the language itself (`MY`,
	/// `OUTER`, `CALLER`) or of the program (`Foo`), with the source it
	/// covers.
	case name(String, SourceRange)
	/// A part given by an expression in parentheses after two colons,
	/// as in `::($n)`: the text the expression gives when the code runs,
	/// which may hold several parts with colons between them.
	case computed(Expr)
}

/// What is looked up in the package a walked name ends at.
public enum NameKey: Equatable, Sendable {
	/// A key known from the text, with its sigil and twigil: `$x`,
	/// `&say`, `$*x80`, `A1`. `isWritten` is true for a name without a
	/// sigil that was written as the last part of the name itself, as in
	/// `MY::A1`; false for a key in brackets and for a name behind a sigil.
	case name(String, isWritten: Bool)
	/// A key that is the value of an expression: `MY::{ $k }`.
	case computed(Expr)
	/// Several keys written as words: `MY::<$a $b>`.
	case words([String])
}

/// A name that is looked up through packages of the language itself or
/// through parts that are computed: `$MY::x`, `OUTER::OUTER::<$x>`,
/// `CALLER::`, `::<$x>`, `$::($name)`, `$::("a")::b::($c)`,
/// `Foo::($part)`, `$*DYNAMIC::x`.
///
/// The steps are one flat list however long the name is: no node of this
/// kind holds another as a step. Each step starts where the one before
/// it ended; the first starts at the place the term stands in. With a
/// key the value of the term is what the package reached holds under
/// it, container included; without one it is that package itself, or,
/// behind a sigil, the variable the last step names.
public struct PseudoPackageTerm: Equatable, Sendable {
	/// The sigil in front of the whole name; nil for a name without one.
	public var sigil: Sigil?
	/// The twigil written after the sigil, as in `$*DYNAMIC::x` and
	/// `$?MY::q`: it belongs to the name looked up, not to a package.
	public var twigil: Twigil?
	/// The steps in source order; empty when the name starts at the
	/// place it is written in and names no package (`::<$x>`, `::`).
	public var steps: [NameStep]
	/// What is looked up at the end of the steps; nil for the package
	/// itself (`MY::`, `CALLER::CALLER::`) and for a name whose last step
	/// is what the sigil applies to (`$::($n)`).
	public var key: NameKey?
	/// The pairs written with a colon after the key, in source order:
	/// they ask about the name the way the adverbs of a subscript on a
	/// hash ask about a key.
	public var adverbs: [PairLiteral] = []
	/// True when two colons stand after the last step, as in `Foo::`,
	/// `MY::.keys` and `Foo::<$x>`: the steps name a package, which is the
	/// value of the term or what the key is looked up in. False when the
	/// name ends with its last step, as in `::Foo` and `Foo::($part)`:
	/// that step names what the package before it holds.
	public var namesPackage: Bool
	/// The source covered by the term.
	public var range: SourceRange

	/// Creates a node.
	public init(
		sigil: Sigil?, twigil: Twigil?, steps: [NameStep], key: NameKey?, namesPackage: Bool = false, range: SourceRange
	) {
		self.sigil = sigil
		self.twigil = twigil
		self.steps = steps
		self.key = key
		self.namesPackage = namesPackage
		self.range = range
	}
}

/// An enumeration declared with its values: `enum A <a b c>`,
/// `my enum B (x => 3, 'y')`.
///
/// The name of the enumeration is declared as a type
/// (``Declaration/type(_:)``) and every key as a name that stands for a
/// value (``Declaration/term(_:)`` with ``TermRole/enumValue``), all in the
/// scope the declaration stands in and as soon as it has been read. A key
/// without a value of its own gets the value after that of the key in front
/// of it; the first one gets zero. The value of the term is the type object.
public struct EnumDeclaration: Equatable, Sendable {
	/// The declarator written in front of `enum`, or nil when there is
	/// none; the enumeration is then visible like an `our` declaration.
	public var scope: DeclarationScope?
	/// The name.
	public var name: Name
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The keys in source order. They are read from the text where it
	/// spells them out; otherwise the environment gave them
	/// (``compileTimeValue``).
	public var keys: [String]
	/// What is written after the name: a ``ExprKind/wordList(_:)``, whose
	/// words are the keys, ``ExprKind/parentheses(_:)`` around a list in
	/// which a string is a key and a pair is a key with its value, or
	/// words in doubled angle brackets or guillemets, as the term they
	/// are anywhere else. A list in parentheses may be any expression:
	/// what it gives is taken apart the same way, a pair as a key with
	/// its value and anything else as a key.
	public var values: Expr
	/// `is export`, when written; it stands between the name and the
	/// keys. The trait exports the name of the enumeration and every key.
	public var export: ExportTrait?
	/// The type every value of the enumeration has to be of: the one
	/// written between the declarator and `enum` (`my Str enum E …`);
	/// nil when none is written. Without it the type is that of the
	/// first value, and every value has to be of that very type.
	public var baseType: TypeConstraint? {
		get { return rareStorage.first?.baseType }
		set { setRareParts(baseType: newValue, customTraits: customTraits, compileTimeValue: compileTimeValue, roles: roles) }
	}
	/// The traits the language does not define, written between the name
	/// and the keys, in source order; see ``CustomTrait``.
	public var customTraits: [CustomTrait] {
		get { return rareStorage.first?.customTraits ?? [] }
		set { setRareParts(baseType: baseType, customTraits: newValue, compileTimeValue: compileTimeValue, roles: roles) }
	}
	/// The roles written with `does` between the name and the keys, as in
	/// `enum E does R <a b>`, in source order: the type of the values
	/// composes each, so every value has the methods of the role.
	public var roles: [TypeConstraint] {
		get { return rareStorage.first?.roles ?? [] }
		set { setRareParts(baseType: baseType, customTraits: customTraits, compileTimeValue: compileTimeValue, roles: newValue) }
	}
	/// Set when the keys could not be read from the text, as in
	/// `enum E (@names)` and `enum E ('a'..'c' X~ 1..2)`: the environment
	/// ran ``values`` while the program was read
	/// (``CompilationEnvironment/enumKeys(of:range:)``), and this names
	/// what the expression gave, so that it need not run a second time.
	/// Nil when the keys are written out, and from an environment that
	/// keeps no value.
	public var compileTimeValue: CompileTimeValueID? {
		get { return rareStorage.first?.compileTimeValue }
		set { setRareParts(baseType: baseType, customTraits: customTraits, compileTimeValue: newValue, roles: roles) }
	}

	/// What few enumerations have; the node is copied by value, so these
	/// are kept out of line together.
	private struct RareParts: Equatable, Sendable {
		var baseType: TypeConstraint?
		var customTraits: [CustomTrait]
		var compileTimeValue: CompileTimeValueID?
		var roles: [TypeConstraint]
	}

	/// Holds ``baseType``, ``customTraits``, ``compileTimeValue`` and
	/// ``roles``: empty or one element.
	private var rareStorage: [RareParts] = []

	/// Stores the rare parts; nothing is stored when there are none, so
	/// that two nodes without them compare equal.
	private mutating func setRareParts(
		baseType: TypeConstraint?,
		customTraits: [CustomTrait],
		compileTimeValue: CompileTimeValueID?,
		roles: [TypeConstraint]
	) {
		if baseType == nil && customTraits.isEmpty && compileTimeValue == nil && roles.isEmpty {
			rareStorage = []
		} else {
			rareStorage = [
				RareParts(baseType: baseType, customTraits: customTraits, compileTimeValue: compileTimeValue, roles: roles)
			]
		}
	}

	/// True for an enumeration with a name declared after `anon`, as in
	/// `anon enum E <a b>`: the keys are declared as usual and the values
	/// are of a type that goes by the name, but the name itself is
	/// declared nowhere, so the text that follows cannot say it and may
	/// declare it anew.
	public var isDetached = false

	/// The start of the made-up names of enumerations written without one.
	private static let anonymousPrefix = "<anon-enum|"

	/// The name of an enumeration written without one, as in
	/// `enum <a b>` and `enum :: <a b>`: a made-up name that no program
	/// can write, and that no other enumeration of the file has.
	/// - Parameter position: The offset where the name would stand.
	public static func anonymousName(at position: Int) -> Name {
		return Name("\(anonymousPrefix)\(position)>")
	}

	/// True when the enumeration was written without a name; ``name`` is
	/// then a made-up one, ``nameRange`` is empty, at the place the name
	/// would stand, and no type is declared. The keys are declared like
	/// those of any other enumeration. The value of the term is then not
	/// a type object but a `Map` from every key to its value.
	public var isAnonymous: Bool {
		return name.text.hasPrefix(EnumDeclaration.anonymousPrefix)
	}

	/// Creates an enumeration declaration node.
	public init(
		scope: DeclarationScope?,
		name: Name,
		nameRange: SourceRange,
		keys: [String],
		values: Expr,
		export: ExportTrait? = nil
	) {
		self.scope = scope
		self.name = name
		self.nameRange = nameRange
		self.keys = keys
		self.values = values
		self.export = export
	}
}

/// One variable in a list of declared variables.
public struct DeclaredVariable: Equatable, Sendable {
	/// The type written in front of the variable, if any.
	public var type: TypeConstraint?
	/// The sigil.
	public var sigil: Sigil
	/// The variable, or nil for a sigil without a name, which takes its
	/// part of the values and cannot be reached afterwards.
	public var variable: Variable?
	/// The source covered by the type, the variable and the default value.
	public var range: SourceRange
	/// The expression written after `=` inside the list, as in
	/// `my ($a = 5, $b)`: the value the variable starts with when the list
	/// has no initializer. With an initializer after the list it is not
	/// used at all, not even for a variable that no value is left for.
	public var defaultValue: Expr? {
		get {
			return defaultValueStorage.first
		}
		set {
			defaultValueStorage = newValue.map { [$0] } ?? []
		}
	}
	/// Holds ``defaultValue``: empty or one element.
	private var defaultValueStorage: [Expr]
	/// The traits the language does not define, written after this
	/// variable inside the list, in source order; see ``CustomTrait``.
	/// Those written after the whole list are in the traits of the list.
	public var customTraits: [CustomTrait] = []
	/// True when this variable of the list is dynamic although the list
	/// has no `is dynamic`: `use dynamic-scope` is in effect where the
	/// list stands and covers the variable. See ``VariableTraits/isDynamic``.
	public var isDynamic = false

	/// Creates an element of a declaration list.
	public init(
		type: TypeConstraint?,
		sigil: Sigil,
		variable: Variable?,
		defaultValue: Expr? = nil,
		range: SourceRange
	) {
		self.type = type
		self.sigil = sigil
		self.variable = variable
		self.defaultValueStorage = defaultValue.map { [$0] } ?? []
		self.range = range
	}
}

/// Several variables declared at once: `my ($a, $b) = 1, 2`.
///
/// Every variable with a name is declared in the scope the term stands in,
/// in source order, before the initializer is read. The initializer is
/// assigned the way a list is assigned to a list of variables: a scalar
/// takes one value, an array or a hash all that are left, and a variable
/// for which no value is left keeps what it started with. The value of the
/// term is the list of the variables.
public struct VariableListDeclaration: Equatable, Sendable {
	/// The declarator.
	public var scope: DeclarationScope
	/// The variables in source order; at least one.
	public var elements: [DeclaredVariable]
	/// The expression after `=`, or nil without one. With the declarator
	/// `state` it runs only the first time the declaration is reached.
	public var initializer: Expr?
	/// What `is default(…)` and `will …` written after the closing
	/// parenthesis say, as in `my ($a, $b) is default(7)`: they hold for
	/// every variable of the list, each as if it stood after that variable
	/// alone. Without either, ``VariableTraits/isEmpty`` is true.
	public var traits: VariableTraits {
		get {
			return traitsStorage.first ?? VariableTraits()
		}
		set {
			traitsStorage = newValue.isEmpty ? [] : [newValue]
		}
	}
	/// Holds ``traits``: empty or one element.
	private var traitsStorage: [VariableTraits]

	/// Creates a declaration list node.
	public init(
		scope: DeclarationScope,
		elements: [DeclaredVariable],
		initializer: Expr?,
		traits: VariableTraits = VariableTraits()
	) {
		self.scope = scope
		self.elements = elements
		self.initializer = initializer
		self.traitsStorage = traits.isEmpty ? [] : [traits]
	}
}

/// A variable declared without a name: `my $ = 5`, `my @`, `my %{Any}`.
///
/// Nothing is declared in any scope: the variable is a fresh container
/// that only the value of the term gives access to.
public struct AnonymousVariableDeclaration: Equatable, Sendable {
	/// The declarator.
	public var scope: DeclarationScope
	/// The type written in front of the sigil, if any.
	public var type: TypeConstraint?
	/// The sigil.
	public var sigil: Sigil
	/// The initializer, if any.
	public var initializer: Initializer?
	/// The type in braces directly after the sigil of a hash, as in
	/// `my %{Any}`: the keys of the hash are kept as the objects they
	/// are, and each has to be of this type. Without it the keys are
	/// strings. The type is whole as written: with its arguments, with
	/// `:D` or `:U`, and with the type it coerces from.
	public var keyType: TypeConstraint?
	/// The square brackets directly after the sigil of an array, as in
	/// `my int @[5]`: its shape, as ``VariableTraits/shape`` is for an
	/// array with a name. Nil when no brackets are written.
	public var shape: ShapeDeclaration? {
		get {
			return shapeStorage.first
		}
		set {
			shapeStorage = newValue.map { [$0] } ?? []
		}
	}
	/// Holds ``shape``: empty or one element; kept out of line because
	/// few declarations have one.
	private var shapeStorage: [ShapeDeclaration]

	/// Creates an anonymous declaration node.
	public init(
		scope: DeclarationScope,
		type: TypeConstraint?,
		sigil: Sigil,
		initializer: Initializer?,
		keyType: TypeConstraint? = nil,
		shape: ShapeDeclaration? = nil
	) {
		self.scope = scope
		self.type = type
		self.sigil = sigil
		self.initializer = initializer
		self.keyType = keyType
		self.shapeStorage = shape.map { [$0] } ?? []
	}
}

/// A name without a sigil declared for a value: `my \x = 3`, `my Int \x := $y`.
///
/// The name stands for the value itself, not for a container: it cannot be
/// assigned to afterwards, and when the value came with a container (the
/// initializer is a variable), the name stands for that container. A use of
/// the name is ``ExprKind/termName(_:)``. The value of the term is the
/// value the name was given.
///
/// The name is declared before the initializer is read. A constant is a
/// node of its own (``ConstantDeclaration``).
public struct TermDeclaration: Equatable, Sendable {
	/// The declarator.
	public var scope: DeclarationScope
	/// The type written in front of the name, if any; the value has to fit it.
	public var type: TypeConstraint?
	/// The name, without the backslash.
	public var name: String
	/// The source covered by the name, without the backslash.
	public var nameRange: SourceRange
	/// The initializer; a declaration of this kind always has one.
	public var initializer: Initializer

	/// Creates a term declaration node.
	public init(
		scope: DeclarationScope,
		type: TypeConstraint? = nil,
		name: String,
		nameRange: SourceRange,
		initializer: Initializer
	) {
		self.scope = scope
		self.type = type
		self.name = name
		self.nameRange = nameRange
		self.initializer = initializer
	}
}

/// A method call that names the type the method is taken from:
/// `$x.Foo::bar(1)`, `self.R::TWEAK()`.
///
/// The method is looked for in that type alone, not in the type of the
/// invocant, and is then called on the invocant. The parser checks neither
/// that the name stands for a type nor that the invocant inherits from it
/// or does it; both are found out when the call runs.
public struct QualifiedMethodCall: Equatable, Sendable {
	/// The object the method is called on.
	public var invocant: Expr
	/// The type written in front of the method name; it has no arguments
	/// and says nothing about definedness. Its range covers the name of
	/// the type alone.
	public var qualifier: TypeConstraint
	/// The name of the method, without the type.
	public var name: String
	/// The source covered by the name of the method.
	public var nameRange: SourceRange
	/// The arguments; the list is empty when none are written.
	public var arguments: ArgumentList

	/// Creates a qualified method call node.
	public init(invocant: Expr, qualifier: TypeConstraint, name: String, nameRange: SourceRange, arguments: ArgumentList) {
		self.invocant = invocant
		self.qualifier = qualifier
		self.name = name
		self.nameRange = nameRange
		self.arguments = arguments
	}
}

/// A sigil applied to an expression: what the expression gives is taken as
/// a single item (`$`), as something positional (`@`) or as something
/// associative (`%`).
public struct Contextualizer: Equatable, Sendable {
	/// The sigil; never ``Sigil/code``.
	public var sigil: Sigil
	/// What the sigil is applied to. For `@( … )` this is the
	/// ``ExprKind/parentheses(_:)`` node; for `@.x` and `%.x` it is the call
	/// of the method `x` on ``ExprKind/selfReference``.
	public var content: Expr

	/// Creates a contextualizer node.
	public init(sigil: Sigil, content: Expr) {
		self.sigil = sigil
		self.content = content
	}
}

/// An integer literal: digits in a radix, of any length.
public struct IntegerLiteral: Equatable, Sendable {
	/// The digits without separators and leading zeros, lowercase for digits above nine.
	public var digits: String
	/// The radix the digits are written in: 2, 8, 10 or 16.
	public var radix: Int

	/// Creates an integer literal.
	public init(digits: String, radix: Int) {
		self.digits = digits
		self.radix = radix
	}

	/// The value, or nil when it does not fit a machine integer.
	public var value: Int? {
		return Int(digits, radix: radix)
	}
}

/// A decimal literal such as `1.5`: the rational with numerator
/// `integerDigits` followed by `fractionDigits` and a power of ten as denominator.
public struct DecimalLiteral: Equatable, Sendable {
	/// The decimal digits before the point; `0` when the literal starts with the point.
	public var integerDigits: String
	/// The decimal digits after the point, exactly as written.
	public var fractionDigits: String

	/// Creates a decimal literal.
	public init(integerDigits: String, fractionDigits: String) {
		self.integerDigits = integerDigits
		self.fractionDigits = fractionDigits
	}
}

/// A floating-point literal such as `1e3`.
public struct FloatingLiteral: Equatable, Sendable {
	/// The literal in ASCII digits without separators.
	public var text: String
	/// The nearest double.
	public var value: Double

	/// Creates a floating-point literal.
	public init(text: String, value: Double) {
		self.text = text
		self.value = value
	}
}

/// A part of an interpolating string.
public enum StringSegment: Equatable, Sendable {
	/// Text taken as written, with escape sequences already replaced.
	case literal(String)
	/// An expression whose value is converted to a string.
	case expression(Expr)
	/// A block in braces: it is run where the string is built, and the value
	/// of its last statement is converted to a string. The block has a scope
	/// of its own like any other block.
	case block(Block)
}

/// The sigil of a variable.
public enum Sigil: String, Equatable, Sendable {
	/// `$`: a single item.
	case scalar = "$"
	/// `@`: positional.
	case array = "@"
	/// `%`: associative.
	case hash = "%"
	/// `&`: callable.
	case code = "&"

	/// The sigil a scalar spells, or nil when it is none.
	public init?(scalar: Unicode.Scalar) {
		self.init(rawValue: String(scalar))
	}
}

/// The twigil of a variable: the second character that tells how it is scoped.
public enum Twigil: String, Equatable, Sendable {
	/// `*`: dynamically scoped.
	case dynamic = "*"
	/// `?`: a compile-time value.
	case compileTime = "?"
	/// `!`: an attribute.
	case attribute = "!"
	/// `.`: an attribute read through its accessor.
	case accessor = "."
	/// `^`: a positional placeholder parameter.
	case positionalPlaceholder = "^"
	/// `:`: a named placeholder parameter.
	case namedPlaceholder = ":"
	/// `=`: documentation data.
	case pod = "="
	/// `~`: a sublanguage.
	case sublanguage = "~"

	/// The twigil a scalar spells, or nil when it is none.
	public init?(scalar: Unicode.Scalar) {
		self.init(rawValue: String(scalar))
	}
}

/// A variable as written.
public struct Variable: Equatable, Sendable {
	/// The sigil.
	public var sigil: Sigil
	/// The twigil, if any.
	public var twigil: Twigil?
	/// The name without sigil and twigil.
	public var name: String
	/// The source covered by the variable.
	public var range: SourceRange

	/// Creates a variable node.
	public init(sigil: Sigil, twigil: Twigil? = nil, name: String, range: SourceRange) {
		self.sigil = sigil
		self.twigil = twigil
		self.name = name
		self.range = range
	}

	/// The variable with sigil and twigil, as it is written and looked up.
	public var text: String {
		return sigil.rawValue + (twigil?.rawValue ?? "") + name
	}

	/// The variable a declaration with a dot after the sigil makes
	/// (`my $.count`), for a variable written with the dot or as an
	/// attribute: its name starts with a mark no plain variable can have,
	/// so `$count` does not name it, and it reads `$!count` in messages.
	public var classVariable: Variable {
		return Variable(sigil: sigil, name: "!" + name, range: range)
	}

	/// The name of the method that gives a variable made by
	/// ``classVariable``: the name as it was written after the dot.
	public var classAccessorName: String {
		return name.hasPrefix("!") ? String(name.dropFirst()) : name
	}

	/// True when the name says which package the variable belongs to, as in
	/// `$GLOBAL::x`. Such a variable is not looked up lexically and needs no
	/// declaration: it is the variable of that package, made when first used.
	public var isQualified: Bool {
		guard !isOperatorName else {
			return false
		}
		// Two colons in a row: one colon alone starts a pair that is part
		// of the name, as in `$x:key`.
		var previous: Unicode.Scalar = " "
		for scalar in name.unicodeScalars {
			if scalar == ":" && previous == ":" {
				return true
			}
			previous = scalar
		}
		return false
	}

	/// True when the name is that of the routine behind an operator, as in
	/// `&infix:<+>`: a category, a colon and the symbol in angle brackets,
	/// spelled the way ``OperatorEntry/routineName`` spells it. Such a
	/// variable is looked up like any routine named with its sigil; the
	/// colons in its name say nothing about packages.
	public var isOperatorName: Bool {
		return name.unicodeScalars.contains { $0 == "<" || $0 == "«" }
	}

	/// The parts of the name in front of the last `::`; empty for a name that is not qualified.
	public var packageParts: [String] {
		if isOperatorName {
			return []
		}
		var parts = Name.split(name)
		parts.removeLast()
		return parts
	}

	/// The name without the packages in front of it.
	public var baseName: String {
		if isOperatorName {
			return name
		}
		return Name.split(name).last ?? name
	}
}

/// The name of a routine, type or other symbol.
public struct Name: Hashable, Sendable {
	/// The parts of the name; more than one when the name is package-qualified.
	public var parts: [String]

	/// Creates a name of one part.
	public init(_ identifier: String) {
		parts = [identifier]
	}

	/// Creates a name from its parts.
	public init(parts: [String]) {
		self.parts = parts
	}

	/// The name as written, parts joined with `::`.
	public var text: String {
		return parts.joined(separator: "::")
	}

	/// Cuts a name at every `::`. A single colon, as in the name of a routine
	/// written `term:sym<x>`, does not separate parts.
	static func split(_ text: String) -> [String] {
		var parts: [String] = []
		var part = String.UnicodeScalarView()
		let scalars = Array(text.unicodeScalars)
		var index = 0
		while index < scalars.count {
			if scalars[index] == ":" && index + 1 < scalars.count && scalars[index + 1] == ":" {
				parts.append(String(part))
				part = String.UnicodeScalarView()
				index += 2
			} else {
				part.append(scalars[index])
				index += 1
			}
		}
		parts.append(String(part))
		return parts
	}
}

/// An operator as used in an expression.
public struct OperatorReference: Equatable, Sendable {
	/// The grammatical category.
	public var category: OperatorCategory
	/// The symbol as written.
	public var symbol: String
	/// The symbol with alternative spellings resolved; the one to select an implementation by.
	public var canonicalSymbol: String
	/// The source covered by the symbol.
	public var range: SourceRange
	/// True when the program declares a routine for the operator in a scope
	/// that encloses the use, as `sub infix:<-> (…) { … }` does: the use is
	/// a call of the routine named ``routineName`` as the scopes resolve
	/// it, and must not be compiled as the built-in operation.
	public var isDeclaredInProgram = false

	/// Creates an operator reference.
	public init(category: OperatorCategory, symbol: String, canonicalSymbol: String, range: SourceRange) {
		self.category = category
		self.symbol = symbol
		self.canonicalSymbol = canonicalSymbol
		self.range = range
	}

	/// Creates a reference to an operator of the table.
	public init(entry: OperatorEntry, range: SourceRange) {
		self.init(category: entry.category, symbol: entry.symbol, canonicalSymbol: entry.canonicalSymbol, range: range)
		isDeclaredInProgram = entry.isDeclaredInProgram
	}

	/// The name of the routine that implements the operator, for example `infix:<+>`.
	public var routineName: String {
		return OperatorEntry.routineName(category: category, symbol: canonicalSymbol, closing: nil)
	}
}

/// Chained comparisons: `operands[i] operators[i] operands[i + 1]` for every
/// operator, all of which must hold; each operand is evaluated at most once.
/// A single comparison is a chain of one operator.
public struct Chain: Equatable, Sendable {
	/// The operands; one more than there are operators.
	public var operands: [Expr]
	/// The operators between the operands.
	public var operators: [OperatorReference]

	/// Creates a chain node.
	public init(operands: [Expr], operators: [OperatorReference]) {
		self.operands = operands
		self.operators = operators
	}
}

/// The conditional operator.
public struct Ternary: Equatable, Sendable {
	/// The condition.
	public var condition: Expr
	/// The value when the condition is true.
	public var whenTrue: Expr
	/// The value when the condition is false.
	public var whenFalse: Expr

	/// Creates a conditional operator node.
	public init(condition: Expr, whenTrue: Expr, whenFalse: Expr) {
		self.condition = condition
		self.whenTrue = whenTrue
		self.whenFalse = whenFalse
	}
}

/// How the right side of an assignment is taken.
public enum AssignmentKind: String, Equatable, Sendable {
	/// One value is assigned; a comma after it ends the assignment.
	case item
	/// The whole list to the right is assigned.
	case list
}

/// An assignment with `=`.
public struct Assignment: Equatable, Sendable {
	/// Item or list assignment, decided by the form of the target.
	public var kind: AssignmentKind
	/// The left side.
	public var target: Expr
	/// The right side.
	public var value: Expr
	/// The source covered by the `=`.
	public var operatorRange: SourceRange

	/// Creates an assignment node.
	public init(kind: AssignmentKind, target: Expr, value: Expr, operatorRange: SourceRange) {
		self.kind = kind
		self.target = target
		self.value = value
		self.operatorRange = operatorRange
	}
}

/// An assignment operator made from an infix operator: `target op= value`
/// applies the operator to the target and the value and assigns the result
/// to the target.
///
/// The target stands in the tree once although it is both read and assigned
/// to; it is meant to be evaluated once. This is a node of its own and not
/// an ``Assignment`` with an operator attached, because it reads the target,
/// may leave it alone when the operator does not evaluate its right side,
/// and takes its right side by the precedence of the operator, not by the
/// form of the target.
public struct CompoundAssignment: Equatable, Sendable {
	/// The operator in front of the `=`, the one to select an implementation
	/// by; its range covers the symbol without the `=`.
	public var baseOperator: OperatorReference
	/// The left side: read as the left operand, then assigned to.
	public var target: Expr
	/// The right side: the right operand of the operator.
	public var value: Expr
	/// The source covered by the whole operator, the `=` included.
	public var operatorRange: SourceRange

	/// Creates a compound assignment node.
	public init(baseOperator: OperatorReference, target: Expr, value: Expr, operatorRange: SourceRange) {
		self.baseOperator = baseOperator
		self.target = target
		self.value = value
		self.operatorRange = operatorRange
	}
}

/// A binding with `:=`: the target becomes another name for what the right
/// side gives, container included, instead of receiving a copy of the value.
///
/// This is a node of its own and not an ``Assignment`` of another kind: a
/// compiler that knew nothing of it would store a value where the program
/// asked for an alias. The right side is always a single value, whatever the
/// sigil of the target.
///
/// A target that is a signature written as a value
/// (``ExprKind/signatureLiteral(_:)``, as in `:($a, $b) := @list`) binds
/// the right side to that signature the way ``SignatureBinding`` does, but
/// declares nothing: each variable the signature names is the variable of
/// that name visible where the binding stands, not the parameter the
/// literal declared in its own scope, and a name that stands for no
/// variable there is an error when the program runs.
public struct Binding: Equatable, Sendable {
	/// The left side.
	public var target: Expr
	/// The right side.
	public var value: Expr
	/// The source covered by the `:=`.
	public var operatorRange: SourceRange

	/// Creates a binding node.
	public init(target: Expr, value: Expr, operatorRange: SourceRange) {
		self.target = target
		self.value = value
		self.operatorRange = operatorRange
	}
}

/// A pair whose key is a word of the source: `a => 1`, or one of the forms
/// that start with a colon.
///
/// The colon forms all come down to a key and a value: `:a(1)`, `:a<x>`,
/// `:a[1]` and `:a{…}` take the value from the brackets, `:a` has the value
/// `True` and `:!a` the value `False` (both as the named values of those
/// names), and `:$a` has the variable as its value and the name of the
/// variable as its key.
///
/// A pair with any other key (`'a' => 1`, `$k => 1`) is an infix `=>`. The
/// two are kept apart because only this form is a named argument when it
/// stands in an argument list.
public struct PairLiteral: Equatable, Sendable {
	/// The key: the word in front of the `=>` or after the colon.
	public var key: String
	/// The source covered by the key.
	public var keyRange: SourceRange
	/// The value.
	public var value: Expr

	/// Creates a pair node.
	public init(key: String, keyRange: SourceRange, value: Expr) {
		self.key = key
		self.keyRange = keyRange
		self.value = value
	}
}

/// Braces that compose a hash.
///
/// Braces are read as a block before what they hold decides that they are a
/// hash, so the compilation environment has opened and closed a scope for
/// them. That scope declares nothing.
public struct HashComposer: Equatable, Sendable {
	/// The list of pairs, keys and values; nil for empty braces.
	public var content: Expr?
	/// The scope the environment opened for the braces.
	public var scope: ScopeID

	/// Creates a hash composer node.
	public init(content: Expr?, scope: ScopeID) {
		self.content = content
		self.scope = scope
	}
}

/// One argument of a call.
///
/// Which of the three an argument is, is decided by how it is written, never
/// by its value: a pair held in a variable is passed by position.
public enum Argument: Equatable, Sendable {
	/// An argument passed by position.
	case positional(Expr)
	/// An argument passed by name: a pair with a word as its key that stands
	/// directly in the argument list.
	case named(NamedArgument)
	/// An argument written with `|` in front: what the value holds is passed
	/// in its place, the elements of something positional by position and
	/// the pairs of something associative by name.
	case flattened(Expr)
}

/// An argument passed by name.
public struct NamedArgument: Equatable, Sendable {
	/// The name.
	public var name: String
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The value.
	public var value: Expr

	/// Creates a named argument.
	public init(name: String, nameRange: SourceRange, value: Expr) {
		self.name = name
		self.nameRange = nameRange
		self.value = value
	}
}

/// The arguments of a call.
public struct ArgumentList: Equatable, Sendable {
	/// The arguments in source order.
	public var arguments: [Argument]
	/// The source covered by the arguments, parentheses included when present.
	public var range: SourceRange

	/// Creates an argument list.
	public init(arguments: [Argument], range: SourceRange) {
		self.arguments = arguments
		self.range = range
	}
}

/// A call of a routine by name.
public struct Call: Equatable, Sendable {
	/// The name of the routine.
	public var name: Name
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The arguments.
	public var arguments: ArgumentList
	/// Whether the first argument was written in front of the name, as
	/// the invocant of `.&name`. The call is the same either way; a star
	/// written there makes a routine of the call, as it does in front of
	/// a method.
	public var hasInvocantArgument: Bool

	/// Creates a call node.
	public init(name: Name, nameRange: SourceRange, arguments: ArgumentList, hasInvocantArgument: Bool = false) {
		self.name = name
		self.nameRange = nameRange
		self.arguments = arguments
		self.hasInvocantArgument = hasInvocantArgument
	}
}

/// A method call.
public struct MethodCall: Equatable, Sendable {
	/// The object the method is called on.
	public var invocant: Expr
	/// The name of the method.
	public var name: String
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The arguments.
	public var arguments: ArgumentList

	/// Creates a method call node.
	public init(invocant: Expr, name: String, nameRange: SourceRange, arguments: ArgumentList) {
		self.invocant = invocant
		self.name = name
		self.nameRange = nameRange
		self.arguments = arguments
	}
}

/// A call of a method whose name is only known when the program runs: the
/// name is written as a quoted string, which may interpolate.
///
/// This is a node of its own and not a ``MethodCall`` with another kind of
/// name: a compiler that looked up the name while compiling has nothing to
/// look up here.
public struct IndirectMethodCall: Equatable, Sendable {
	/// The object the method is called on.
	public var invocant: Expr
	/// The quoted string that gives the name.
	public var name: Expr
	/// The arguments; this form always has parentheses.
	public var arguments: ArgumentList

	/// Creates an indirect method call node.
	public init(invocant: Expr, name: Expr, arguments: ArgumentList) {
		self.invocant = invocant
		self.name = name
		self.arguments = arguments
	}
}

/// How the method of a ``DispatchCall`` or a ``PrivateMethodCall`` is named.
public enum CalledMethod: Equatable, Sendable {
	/// A name written out, as in `.?foo`; a long name such as `a:b<c>` is
	/// one name, kept as written.
	case name(String)
	/// A quoted string that gives the name when the program runs, as in
	/// `.?"$n"()` and `self!"b"()`.
	case text(Expr)
	/// What is called is given itself: a variable that holds it, as in
	/// `.?$m`, `.?&f`, `.*@c` and `.@c` (code, or a list of code to choose
	/// from), a block (`.?&{ … }`), or an expression in parentheses
	/// (`.?$( … )`). Nothing is looked up in the type of the invocant then.
	case code(Expr)
}

/// Which of the methods that a name stands for a ``DispatchCall`` runs.
public enum DispatchMode: String, Equatable, Sendable {
	/// No mark: the first one that takes the arguments. Only a call
	/// through a list of candidates, as in `$o.@c(1)`, is written as this
	/// node without a mark; every other call without one has a node of
	/// its own.
	case first = ""
	/// `.?`: the first one, and nothing at all when there is none.
	case maybe = "?"
	/// `.*`: every one, from the type of the invocant up through its
	/// parents; an empty list when there is none.
	case all = "*"
	/// `.+`: every one like `.*`, and an error when there is none.
	case some = "+"
}

/// A method call with a mark between the dot and the name that says how
/// many methods of that name run: `$o.?m`, `$o.*m(1)`, `$o.+m: 1, 2`; and
/// a call through a list of candidates, with or without a mark: `$o.@c()`.
///
/// What the parser does not judge: whether the type exists, whether any
/// method is found, and what the marks give back. A call applied to every
/// element (`@a».?m`) is this node inside code of one argument handed to
/// the library, like every other postfix operation applied that way.
public struct DispatchCall: Equatable, Sendable {
	/// The object the methods are called on.
	public var invocant: Expr
	/// The mark.
	public var mode: DispatchMode
	/// What names the method.
	public var method: CalledMethod
	/// The source covered by the name, the quoted string or the variable.
	public var nameRange: SourceRange
	/// The type written in front of a name and `::`, as in `.?Foo::bar`;
	/// nil without one, and always nil unless ``method`` is a name.
	public var qualifier: TypeConstraint?
	/// The arguments; the list is empty when none are written.
	public var arguments: ArgumentList

	/// Creates a dispatch call node.
	public init(
		invocant: Expr,
		mode: DispatchMode,
		method: CalledMethod,
		nameRange: SourceRange,
		qualifier: TypeConstraint? = nil,
		arguments: ArgumentList
	) {
		self.invocant = invocant
		self.mode = mode
		self.method = method
		self.nameRange = nameRange
		self.qualifier = qualifier
		self.arguments = arguments
	}
}

/// The type whose body a ``PrivateMethodCall`` stands in.
public struct PrivateCallSite: Equatable, Sendable {
	/// The name of the type as declared.
	public var name: Name
	/// True when the type is a role: its private methods become those of
	/// the class the role is added to.
	public var isRole: Bool

	/// Creates a call site.
	public init(name: Name, isRole: Bool) {
		self.name = name
		self.isRole = isRole
	}
}

/// A call of a private method: `self!m`, `$o!m(1)`, `$o!m: 1, 2`,
/// `self!"m"()`, `$o!Other::m()`.
///
/// A private method is not looked for in the type of the invocant: without
/// a type in front of the name it is a method of the type whose body the
/// call stands in (``site``), with one it is a method of that type, which
/// must trust the type the call stands in. The parser refuses a call
/// without such a type outside of every class and role; whether the
/// method exists and whether the trust was given is for the compiler,
/// which knows the types of other units as well.
public struct PrivateMethodCall: Equatable, Sendable {
	/// The object the method is called on.
	public var invocant: Expr
	/// What names the method: a name or a quoted string, never a variable.
	public var method: CalledMethod
	/// The source covered by the name or the quoted string.
	public var nameRange: SourceRange
	/// The type written in front of the name and `::`, as in
	/// `$o!Other::m()`; nil without one.
	public var qualifier: TypeConstraint?
	/// The arguments; the list is empty when none are written.
	public var arguments: ArgumentList
	/// The innermost class or role the call stands in; nil outside of
	/// all of them, which only a call with ``qualifier`` can be.
	public var site: PrivateCallSite?

	/// Creates a private method call node.
	public init(
		invocant: Expr,
		method: CalledMethod,
		nameRange: SourceRange,
		qualifier: TypeConstraint? = nil,
		arguments: ArgumentList,
		site: PrivateCallSite?
	) {
		self.invocant = invocant
		self.method = method
		self.nameRange = nameRange
		self.qualifier = qualifier
		self.arguments = arguments
		self.site = site
	}
}

/// The scope a declarator gives a variable.
public enum DeclarationScope: String, Equatable, Sendable {
	/// `my`: visible in the enclosing block.
	case my
	/// `our`: an alias, visible in the enclosing block, of a variable of the current package.
	case our
	/// `state`: visible in the enclosing block like `my`, but one variable
	/// for all the times the block of one closure runs: it keeps its value
	/// from one run to the next, and its initializer runs only the first
	/// time the declaration is reached. Only variables are declared this way.
	case state
}

/// The initial value of a declared variable.
public enum Initializer: Equatable, Sendable {
	/// `= value`: the value is assigned.
	case assign(Expr)
	/// `:= value`: the variable is bound to what the expression gives.
	case bind(Expr)
}

/// A variable declaration.
public struct VariableDeclaration: Equatable, Sendable {
	/// The declarator.
	public var scope: DeclarationScope
	/// The type written between the declarator and the variable, if any, as in `my int $x`.
	public var type: TypeConstraint?
	/// The declared variable.
	public var variable: Variable
	/// The initializer, if any.
	public var initializer: Initializer?
	/// `is export`, when written; only a variable declared with `our` takes it.
	public var export: ExportTrait?
	/// What `is default(…)` and `will …` say about the variable. Without
	/// either, ``VariableTraits/isEmpty`` is true.
	public var traits: VariableTraits {
		get {
			return traitsStorage.first ?? VariableTraits()
		}
		set {
			traitsStorage = newValue.isEmpty ? [] : [newValue]
		}
	}
	/// Holds ``traits``: empty or one element; kept out of line because
	/// few declarations have any.
	private var traitsStorage: [VariableTraits]

	/// Creates a declaration node.
	public init(
		scope: DeclarationScope,
		type: TypeConstraint? = nil,
		variable: Variable,
		initializer: Initializer?,
		export: ExportTrait? = nil,
		traits: VariableTraits = VariableTraits()
	) {
		self.scope = scope
		self.type = type
		self.variable = variable
		self.initializer = initializer
		self.export = export
		self.traitsStorage = traits.isEmpty ? [] : [traits]
	}
}

/// The traits of a declared variable that change how it behaves.
public struct VariableTraits: Equatable, Sendable {
	/// The expression in the parentheses of `is default(…)`, when written:
	/// the value the variable has before anything is assigned to it and
	/// gets back whenever `Nil` is assigned to it; for an array or a hash,
	/// the value of every element that has none. Written twice, the last
	/// one counts.
	public var defaultValue: Expr?
	/// The blocks written after `will`, in source order, that run while
	/// the program runs; each is a phaser of the block around the
	/// declaration (``VariablePhase/blockPhase``, ``Block/phases``). A
	/// block that runs while the program is compiled (`will begin`,
	/// `will check`) was handed to the compilation environment when it
	/// was read and is not here.
	public var phasers: [VariablePhaser]
	/// The type in braces directly after the name of a hash, as in
	/// `my %h{Any}`: the keys of the hash are kept as the objects they
	/// are, and each has to be of this type. Without it the keys are
	/// strings.
	public var keyType: TypeConstraint?
	/// True when `is dynamic` is written: the routines called from the
	/// block can find the variable by its name (`CALLER::<$x>`,
	/// `$CALLER::x`), as they find one written with the twigil `*`.
	public var isDynamic: Bool
	/// The type written after `is`, as in `my %h is Map` and
	/// `my @a is List`: the variable is an object of this type instead of
	/// a `Hash` or an `Array`, built from the values of the initializer
	/// (`Type.new(values)`). Only a variable with the sigil `@` or `%` takes one.
	public var containerType: TypeConstraint? {
		get {
			return rareStorage.first?.containerType
		}
		set {
			setRareTraits(containerType: newValue, constraint: constraint, shape: shape)
		}
	}

	/// The square brackets directly after the name of an array, as in
	/// `my @a[2; 3]`: the array has that many elements in every dimension,
	/// for as long as it lives. Nil when no brackets are written. Only a
	/// variable with the sigil `@` takes a shape. It is no trait in the
	/// text, but it is kept here because a variable and an attribute both
	/// carry this structure.
	public var shape: ShapeDeclaration? {
		get {
			return rareStorage.first?.shape
		}
		set {
			setRareTraits(containerType: containerType, constraint: constraint, shape: newValue)
		}
	}

	/// The traits few variables have. The node is copied by value in the
	/// parser's deepest functions, so they are kept out of line together.
	private struct RareTraits: Equatable, Sendable {
		var containerType: TypeConstraint?
		var constraint: WhereClause?
		var shape: ShapeDeclaration?
	}

	/// Holds ``containerType``, ``constraint`` and ``shape``: empty or one element.
	private var rareStorage: [RareTraits]

	/// The traits the language does not define, in source order; see
	/// ``CustomTrait``. Empty for nearly every declaration.
	public var customTraits: [CustomTrait] = []

	/// True for a variable declared with `my` or `our` and a dot after
	/// its sigil in the body of a class or a role, as in `my $.count`:
	/// the variable is the one the same declaration without the dot
	/// declares (``VariableDeclaration/variable`` carries no twigil), one
	/// for all objects, and the class gets a method of the variable's
	/// name that gives the variable itself, so that the caller can
	/// assign to it. Outside of a class and a role the dot only earns a
	/// warning and this stays false. No trait in the text; it is kept
	/// here, out of line, because few declarations have it.
	public var hasClassAccessor: Bool {
		get { return !accessorStorage.isEmpty }
		set { accessorStorage = newValue ? [true] : [] }
	}

	/// Holds ``hasClassAccessor``: empty or one element.
	private var accessorStorage: [Bool] = []

	/// Stores the rare traits; nothing is stored when there are none, so
	/// that two nodes without them compare equal.
	private mutating func setRareTraits(containerType: TypeConstraint?, constraint: WhereClause?, shape: ShapeDeclaration?) {
		if containerType == nil && constraint == nil && shape == nil {
			rareStorage = []
		} else {
			rareStorage = [RareTraits(containerType: containerType, constraint: constraint, shape: shape)]
		}
	}

	/// The condition written after `where`, as in
	/// `my $x where * > 0 = 1`; nil when none is written. Every value
	/// assigned to the variable has to be of the declared type (`Any`
	/// without one) and match the condition, the way a value has to fit
	/// a subset without a name made of the two; the value the variable
	/// starts out with is not checked.
	public var constraint: WhereClause? {
		get {
			return rareStorage.first?.constraint
		}
		set {
			setRareTraits(containerType: containerType, constraint: newValue, shape: shape)
		}
	}

	/// Creates a set of traits.
	public init(
		defaultValue: Expr? = nil,
		phasers: [VariablePhaser] = [],
		keyType: TypeConstraint? = nil,
		isDynamic: Bool = false,
		containerType: TypeConstraint? = nil,
		constraint: WhereClause? = nil,
		shape: ShapeDeclaration? = nil
	) {
		self.defaultValue = defaultValue
		self.phasers = phasers
		self.keyType = keyType
		self.isDynamic = isDynamic
		self.rareStorage = []
		setRareTraits(containerType: containerType, constraint: constraint, shape: shape)
	}

	/// True when no trait and no shape is written.
	public var isEmpty: Bool {
		return defaultValue == nil && phasers.isEmpty && keyType == nil && !isDynamic && rareStorage.isEmpty
			&& customTraits.isEmpty && accessorStorage.isEmpty
	}
}

/// The moments a block written after `will` can run at.
public enum VariablePhase: String, Equatable, Sendable, CaseIterable {
	/// At once, while the program is read.
	case begin
	/// When the reading of the unit is over.
	case check
	/// When the program starts.
	case `init`
	/// When the program ends.
	case end
	/// Every time the block around the declaration is entered.
	case enter
	/// Every time the block around the declaration is left.
	case leave
	/// When the block around the declaration is left with success.
	case keep
	/// When the block around the declaration is left without success.
	case undo
	/// Before the first turn of the loop around the declaration.
	case first
	/// At the end of every turn of the loop around the declaration.
	case next
	/// After the last turn of the loop around the declaration.
	case last
	/// Before the block around the declaration runs; its value has to be true.
	case pre
	/// After the block around the declaration has run; its value has to be true.
	case post

	/// The phase of the block around the declaration that the moment is,
	/// or nil for a moment in the life of the whole program.
	public var blockPhase: BlockPhase? {
		switch self {
		case .begin, .check, .`init`, .end:
			return nil
		case .enter:
			return .enter
		case .leave:
			return .leave
		case .keep:
			return .keep
		case .undo:
			return .undo
		case .first:
			return .first
		case .next:
			return .next
		case .last:
			return .last
		case .pre:
			return .pre
		case .post:
			return .post
		}
	}
}

/// A block written after `will` in a variable declaration, as in
/// `my $x will leave { say $_ }`.
///
/// The block belongs to the block around the declaration and runs at the
/// moment ``phase`` names, with the declared variable itself as its only
/// argument: the container of a scalar, the array or the hash. Braces
/// alone get that argument as their topic: the parser gives them the
/// signature of one parameter `$_` that is bound without a copy. An arrow
/// block (`will leave -> $v { }`) keeps the signature it is written with.
/// The name of the variable is not visible in the block.
public struct VariablePhaser: Equatable, Sendable {
	/// When the block runs.
	public var phase: VariablePhase
	/// The block; its signature is never nil.
	public var block: ArrowBlock
	/// The source covered by `will` and the name of the phase.
	public var keywordRange: SourceRange

	/// Creates a variable phaser node.
	public init(phase: VariablePhase, block: ArrowBlock, keywordRange: SourceRange) {
		self.phase = phase
		self.block = block
		self.keywordRange = keywordRange
	}
}

/// The keywords that declare a package together with its block.
public enum PackageKeyword: String, Equatable, Sendable {
	/// A package that holds routines and variables.
	case module
	/// A package without anything of its own.
	case package
}

/// A package declared with the block that is its body.
///
/// The block runs once, where the declaration stands. Its scope is opened
/// with ``ScopeKind/package(_:)``, so the compilation environment knows which
/// package the `our` declarations inside belong to.
public struct PackageDeclaration: Equatable, Sendable {
	/// The keyword.
	public var keyword: PackageKeyword
	/// The declarator written in front of the keyword, or nil when there is
	/// none; the package is then visible like an `our` declaration.
	public var scope: DeclarationScope?
	/// The name.
	public var name: Name
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The body.
	public var body: Block
	/// The adverbs written directly after the name, in source order, as in
	/// `module M:ver<0.0.1> { … }`.
	public var adverbs: [PairLiteral]
	/// The traits the language does not define, written between the name
	/// and the body, in source order; see ``CustomTrait``. The routine
	/// the program declared for such traits is called with the package,
	/// in front of what the body does.
	public var customTraits: [CustomTrait] = []
	/// `is export` written between the name and the body, with its tags:
	/// a `use` of the unit the declaration stands in takes the name of
	/// the package. Nil when the trait is not written.
	public var export: ExportTrait? {
		get {
			return exportStorage.first
		}
		set {
			exportStorage = newValue.map { [$0] } ?? []
		}
	}
	/// Holds ``export``: empty or one element.
	private var exportStorage: [ExportTrait] = []

	/// Creates a package declaration node.
	public init(
		keyword: PackageKeyword,
		scope: DeclarationScope?,
		name: Name,
		nameRange: SourceRange,
		body: Block,
		adverbs: [PairLiteral] = []
	) {
		self.keyword = keyword
		self.scope = scope
		self.name = name
		self.nameRange = nameRange
		self.body = body
		self.adverbs = adverbs
	}
}

// MARK: - Classes

/// A class declared with the block that is its body.
///
/// The name is declared in the scope around the class as soon as it has
/// been read (``Declaration/type(_:)``), so the parents and the body can
/// name the class. The body is a block that runs once, where the
/// declaration stands; its scope is opened with ``ScopeKind/classBody(_:)``.
/// Among its statements, ``ExprKind/attributeDeclaration(_:)`` and
/// ``ExprKind/method(_:)`` without a declarator add to the class; every
/// other statement is ordinary code of the block (`my`, `my sub`, `our`).
/// The value of the term is the type object.
public struct ClassDeclaration: Equatable, Sendable {
	/// The name in the node of a class declared without one
	/// (``ExprKind/anonymousClass(_:)``).
	public static let anonymousName = Name("<anon>")

	/// The declarator written in front of `class`, or nil when there is
	/// none; the class is then visible like an `our` declaration.
	public var scope: DeclarationScope?
	/// The name.
	public var name: Name
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The parents written with `is`, in source order. Each names a type
	/// known where the class is declared, never the class itself, and none
	/// is listed twice. A parent written with arguments in square brackets
	/// (`is Array[Str]`) carries them in ``TypeConstraint/arguments``: the
	/// parent is then the type the arguments select, not the one the name
	/// alone stands for. Empty for a class without `is`.
	public var parents: [TypeConstraint]
	/// The roles written with `does`, in source order, each with the
	/// arguments written after it, if any (`does R[Int]`). Each names a
	/// type known where the class is declared; whether that type is a role
	/// is not checked by the parser, and a role may be listed twice. Empty
	/// for a class without `does`.
	public var roles: [TypeConstraint]
	/// The body.
	public var body: Block
	/// How many attributes the class declares, wherever in the body they
	/// stand (in a block or a method as well), each one of a group
	/// counted; those of a class or a role declared inside are not among
	/// them. A reader that finds this many among the statements of the
	/// body has found them all.
	public var attributeCount = 0
	/// The variables declared in the body with `my` or `our` and a dot
	/// after the sigil (``VariableTraits/hasClassAccessor``), each as
	/// sigil and name (`$x`), sorted. A use written like an attribute
	/// (``ExprKind/attributeVariable(_:)``, `$!x`, also as the target of
	/// a binding) whose sigil and name are here, in a class that has no
	/// attribute of that sigil and name, means that variable. Empty for
	/// nearly every class.
	public var classVariables: [String] = []
	/// The argument of `is repr(…)` among the traits, as written
	/// (``ExprKind/parentheses(_:)``), as in `class C is repr('CStruct')`:
	/// how the objects of the class are laid out in memory. Nil without
	/// the trait.
	public var representation: Expr? {
		get { return representationStorage.first }
		set { representationStorage = newValue.map { [$0] } ?? [] }
	}

	/// Holds ``representation``: empty or one element.
	private var representationStorage: [Expr] = []
	/// True for a class declared with `grammar`: without a parent written
	/// with `is` it inherits from `Grammar`, not from `Any`.
	public var isGrammar: Bool
	/// `is export`, when written among the parents and roles.
	public var export: ExportTrait?
	/// `is DEPRECATED`, when written among the parents and roles: a use
	/// of the class by its name is noted.
	public var deprecation: DeprecationTrait? {
		get { return deprecationStorage.first }
		set { deprecationStorage = newValue.map { [$0] } ?? [] }
	}

	/// Holds ``deprecation``: empty or one element. The node is copied by
	/// value and the trait is seldom written, so it is kept out of line.
	private var deprecationStorage: [DeprecationTrait] = []

	/// The traits the language does not define, written among the parents
	/// and roles, in source order; see ``CustomTrait``.
	public var customTraits: [CustomTrait] = []

	/// True when `is rw` is written among the traits: every attribute of
	/// the class that has an accessor is declared as if with `is rw`,
	/// those of the roles the class takes in as well, unless the
	/// attribute says `is readonly` (``AttributeDeclaration/isReadonly``).
	/// Parents and children keep what they say themselves.
	public var isRW: Bool {
		get { return rareStorage.first?.isRW ?? false }
		set { changeRareTraits { $0.isRW = newValue } }
	}

	/// True when `is hidden` is written among the traits: a method that
	/// hands the call on to the next one in line passes the methods of
	/// this class over, and the methods of the class do not take
	/// arguments by name that they do not declare.
	public var isHidden: Bool {
		get { return rareStorage.first?.isHidden ?? false }
		set { changeRareTraits { $0.isHidden = newValue } }
	}

	/// The parents written after `hides`, in source order. Each is among
	/// ``parents`` as well, at its place; in addition the methods of this
	/// class pass it over when they hand a call on.
	public var hiddenParents: [TypeConstraint] {
		get { return rareStorage.first?.hiddenParents ?? [] }
		set { changeRareTraits { $0.hiddenParents = newValue } }
	}

	/// The adverbs written directly after the name, in source order, as
	/// in `class C:ver<1.2>:auth<me>`. Only `ver`, `auth` and `api` get
	/// here.
	public var adverbs: [PairLiteral] {
		get { return rareStorage.first?.adverbs ?? [] }
		set { changeRareTraits { $0.adverbs = newValue } }
	}

	/// The way a module asked for the class to be made, when the word
	/// that declares it is one a module added or replaced in the scope
	/// the declaration stands in
	/// (``CompilationEnvironment/importedDeclarators(by:)``): the word as
	/// written (`controller`, or `class` or `grammar` when replaced) and
	/// what makes the type in place of what the language has for
	/// classes. A new word is read the way `class` is, and
	/// ``isGrammar`` is false for it. Nil for nearly every class.
	public var declarator: PackageDeclarator? {
		get { return rareStorage.first?.declarator }
		set { changeRareTraits { $0.declarator = newValue } }
	}

	/// What few classes say. The node is copied by value, so the parts
	/// are kept out of line.
	private struct RareTraits: Equatable, Sendable {
		var isRW = false
		var isHidden = false
		var hiddenParents: [TypeConstraint] = []
		var adverbs: [PairLiteral] = []
		var declarator: PackageDeclarator? = nil
	}

	/// Holds ``isRW``, ``isHidden``, ``hiddenParents``, ``adverbs`` and
	/// ``declarator``: empty or one element.
	private var rareStorage: [RareTraits] = []

	/// Changes the parts kept out of line; nothing is stored when there
	/// are none, so that two nodes without them compare equal.
	private mutating func changeRareTraits(_ change: (inout RareTraits) -> Void) {
		var traits = rareStorage.first ?? RareTraits()
		change(&traits)
		rareStorage = traits == RareTraits() ? [] : [traits]
	}

	/// Creates a class declaration node.
	public init(
		scope: DeclarationScope?,
		name: Name,
		nameRange: SourceRange,
		parents: [TypeConstraint],
		roles: [TypeConstraint] = [],
		body: Block,
		isGrammar: Bool = false,
		export: ExportTrait? = nil
	) {
		self.scope = scope
		self.name = name
		self.nameRange = nameRange
		self.parents = parents
		self.roles = roles
		self.body = body
		self.isGrammar = isGrammar
		self.export = export
	}
}

/// `augment class Name { … }`: a body whose attributes and methods are
/// added to a class that exists, a class of the language included.
///
/// Nothing is declared for the name. The body is a block like the body
/// of a class (``ClassDeclaration``), opened with
/// ``ScopeKind/classBody(_:)``: it runs once, where the statement stands,
/// while the methods belong to the class from the moment the text has
/// been read (``CompilationEnvironment/typeAugmented(_:)``). The value of
/// the term is the type object.
public struct TypeAugmentation: Equatable, Sendable {
	/// The name of the class, as written. It names a type known where
	/// the statement stands; whether that type is a class that can be
	/// added to is not checked by the parser.
	public var name: Name
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// True when the keyword is `grammar`; the two keywords mean the same here.
	public var isGrammar: Bool
	/// The roles written with `does` in the head or after `also` in the
	/// body, in source order: the class takes their methods in.
	public var roles: [TypeConstraint]
	/// The body.
	public var body: Block
	/// How many attributes the body declares, counted as for a class
	/// (``ClassDeclaration/attributeCount``).
	public var attributeCount = 0
	/// True when no program wrote the node: an attribute declared by a
	/// text that is compiled in the body of a class
	/// (``CompilationEnvironment/enclosingClassBody()``), which adds to
	/// that class only while the class is still being built.
	public var isImplicit = false

	/// Creates an augmentation node.
	public init(name: Name, nameRange: SourceRange, isGrammar: Bool = false, roles: [TypeConstraint] = [], body: Block) {
		self.name = name
		self.nameRange = nameRange
		self.isGrammar = isGrammar
		self.roles = roles
		self.body = body
	}
}

// MARK: - Roles and subsets

/// A role declared with the block that is its body.
///
/// The name is declared in the scope around the role as soon as it has been
/// read (``Declaration/role(_:)``). Several roles may share a name as long
/// as they differ in their parameters: the arguments written after the name
/// where the role is used (`R[Int]`) choose among them the way the
/// arguments of a call choose among `multi` routines.
///
/// The parameters, the roles after `does` and the body share one lexical
/// scope, the one stored in ``body``, opened with ``ScopeKind/roleBody(_:)``
/// in front of the parameters. A parameter written `::T` makes `T` the name
/// of a type in that scope (``Declaration/typeCapture(_:)``).
///
/// The statements of the body mean what they mean in a class
/// (``ClassDeclaration``), with the role in the place of the class:
/// attributes and methods are added to the role, and from there to every
/// class the role is added to. The body runs once for every such class and
/// every set of arguments, with the parameters bound to the arguments and
/// ``ExprKind/composingClass(_:)`` standing for the class. The value of the
/// term is the type object of the role.
public struct RoleDeclaration: Equatable, Sendable {
	/// The declarator written in front of `role`, or nil when there is
	/// none; the role is then visible like an `our` declaration.
	public var scope: DeclarationScope?
	/// The name.
	public var name: Name
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The parameters in square brackets after the name, or nil when none
	/// are written. `role R[] { … }` has a signature without parameters and
	/// means the same as no signature.
	public var signature: Signature?
	/// The roles written with `does`, in source order, each with the
	/// arguments written after it, if any. The arguments may name the
	/// parameters of this role (`role R[::T] does Q[T]`). Never the role
	/// itself.
	public var roles: [TypeConstraint]
	/// The body. Its scope was opened in front of the parameters and holds them as well.
	public var body: Block
	/// `is export`, when written among the roles.
	public var export: ExportTrait?
	/// True when `is rw` is written among the traits or after `also` in
	/// the body: every attribute of the role that has an accessor is
	/// declared as if with `is rw`, unless it says `is readonly`.
	public var isRW = false
	/// True when `is hidden` is written among the traits or after `also`
	/// in the body: the methods of the role take only the named arguments
	/// they ask for.
	public var isHidden = false
	/// The types written with `is` in the head or after `also` in the
	/// body, in source order: every class the role is added to gets
	/// them as parents, behind its own.
	public var parents: [TypeConstraint] = []
	/// The adverbs written directly after the name, in source order, as
	/// in `role R:ver<1.2>`. Only `ver`, `auth` and `api` get here.
	public var adverbs: [PairLiteral] = []
	/// How many attributes the role declares, counted as for a class
	/// (``ClassDeclaration/attributeCount``).
	public var attributeCount = 0
	/// The variables declared in the body with `my` and a dot after the
	/// sigil, as for a class (``ClassDeclaration/classVariables``).
	public var classVariables: [String] = []
	/// The traits the language does not define, written among the roles
	/// and parents in the head or after `also` in the body, in source
	/// order; see ``CustomTrait``. The routine the program declared for
	/// such traits is called with the role declared here, not with all
	/// the roles of its name together, in front of what the body adds.
	public var customTraits: [CustomTrait] = []
	/// The way a module asked for roles to be made, when a module
	/// replaced `role` in the scope the declaration stands in; see
	/// ``ClassDeclaration/declarator``. Nil for nearly every role.
	public var declarator: PackageDeclarator? = nil

	/// The start of the made-up names of roles written without one.
	private static let anonymousPrefix = "<anon|"

	/// The name of a role written without one, as in `1 but role { … }`:
	/// a made-up name that no program can write, and that no other role of
	/// the file has. Such a role is a value only and is declared nowhere;
	/// roles that share a name are candidates of one role, so each role
	/// without a name gets its own.
	/// - Parameter position: The offset where the name would stand.
	public static func anonymousName(at position: Int) -> Name {
		return Name("\(anonymousPrefix)\(position)>")
	}

	/// True when the role was written without a name; ``name`` is then a
	/// made-up one, and ``nameRange`` is empty, at the place the name would stand.
	public var isAnonymous: Bool {
		return name.text.hasPrefix(RoleDeclaration.anonymousPrefix)
	}

	/// Creates a role declaration node.
	public init(
		scope: DeclarationScope?,
		name: Name,
		nameRange: SourceRange,
		signature: Signature?,
		roles: [TypeConstraint],
		body: Block,
		export: ExportTrait? = nil
	) {
		self.scope = scope
		self.name = name
		self.nameRange = nameRange
		self.signature = signature
		self.roles = roles
		self.body = body
		self.export = export
	}
}

/// A condition a value has to meet, written after `where`.
///
/// The expression runs with the value as its topic, and what it gives is
/// then matched against the value the way the right side of `~~` is: a
/// block or another routine is called with the value and has to give
/// something true, a type has to be the type of the value, a plain value
/// has to equal it, and `True` or `False` are the answer themselves.
/// So `where { $_ > 0 }`, `where $_ > 0`, `where Int` and `where 5` all
/// mean what they look like.
///
/// The expression has a scope of its own, opened with
/// ``ScopeKind/constraint``, whose topic is the value being checked. It
/// sees what is declared around it: for a parameter, the parameters in
/// front of it and the parameter itself, which is already bound when the
/// condition runs.
public struct WhereClause: Equatable, Sendable {
	/// The expression after `where`.
	public var expression: Expr
	/// The scope the environment opened for the expression.
	public var scope: ScopeID

	/// Creates a condition node.
	public init(expression: Expr, scope: ScopeID) {
		self.expression = expression
		self.scope = scope
	}
}

/// A type declared with `subset`: the values of another type that meet a condition.
///
/// The name is declared (``Declaration/type(_:)``) in the scope around the
/// declaration once all of it has been read, so the condition cannot name
/// the type it defines. The value of the term is the type object.
public struct SubsetDeclaration: Equatable, Sendable {
	/// The declarator written in front of `subset`, or nil when there is
	/// none; the type is then visible like an `our` declaration.
	public var scope: DeclarationScope?
	/// The name.
	public var name: Name
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The type whose values the new type narrows: the one written after
	/// `of`, or between the declarator and `subset` (`my Str subset S`);
	/// nil when neither is written, which means every value qualifies.
	public var baseType: TypeConstraint?
	/// The condition written after `where`; nil when none is written, which
	/// means every value of the base type qualifies.
	public var constraint: WhereClause?
	/// `is export`, when written; it stands in front of `where`, on either
	/// side of `of`.
	public var export: ExportTrait?
	/// The traits the language does not define, written in front of
	/// `where`, in source order; see ``CustomTrait``. Empty for nearly
	/// every subset.
	public var customTraits: [CustomTrait] = []

	/// The start of the made-up names of subsets written without one.
	private static let anonymousPrefix = "<anon-subset|"

	/// The name of a subset written without one, as in
	/// `subset :: of Int where * > 0`: a made-up name that no program can
	/// write, and that no other subset of the file has.
	/// - Parameter position: The offset where the name would stand.
	public static func anonymousName(at position: Int) -> Name {
		return Name("\(anonymousPrefix)\(position)>")
	}

	/// True when the subset was written without a name; ``name`` is then
	/// a made-up one, ``nameRange`` is empty, at the place the name would
	/// stand, and nothing is declared: the type is a value only.
	public var isAnonymous: Bool {
		return name.text.hasPrefix(SubsetDeclaration.anonymousPrefix)
	}

	/// Creates a subset declaration node.
	public init(
		scope: DeclarationScope?,
		name: Name,
		nameRange: SourceRange,
		baseType: TypeConstraint?,
		constraint: WhereClause?,
		export: ExportTrait? = nil
	) {
		self.scope = scope
		self.name = name
		self.nameRange = nameRange
		self.baseType = baseType
		self.constraint = constraint
		self.export = export
	}
}

/// The value an attribute starts with, written after `=` in its declaration.
///
/// The expression runs once for every object that is built without a value
/// for the attribute, with that object as `self`; it sees the attributes
/// declared in front of it. It has a scope of its own, opened with
/// ``ScopeKind/attributeDefault``.
public struct AttributeDefault: Equatable, Sendable {
	/// The expression.
	public var expression: Expr
	/// The scope the environment opened for the expression.
	public var scope: ScopeID
	/// The variables the expression declares directly with `my`, as in
	/// `has $.a = my $x = 5`, each as written (`$x`), sorted. Such a
	/// variable belongs to the scope the attribute stands in, where the
	/// parser has declared it a second time: the declaration inside the
	/// expression stands for that outer variable, so that the methods of
	/// the class reach what the expression assigned. What a block or
	/// `do { … }` in the expression declares is not here. Empty for
	/// nearly every default value.
	public var hoistedVariables: [String] = []

	/// Creates a default value node.
	public init(expression: Expr, scope: ScopeID) {
		self.expression = expression
		self.scope = scope
	}
}

/// `is required` on an attribute, with the argument that may follow it.
public struct AttributeRequirement: Equatable, Sendable {
	/// The expression in parentheses after the trait, as in
	/// `is required("it names the file")`; nil without one. It is read
	/// where the class is declared and may not name `self`. A text is the
	/// reason the error for a missing value gives; any other value is
	/// taken for its truth, and a false one means the attribute is not
	/// required after all.
	public var reason: Expr?
	/// The source covered by the trait, from `is` on.
	public var range: SourceRange

	/// Creates a requirement node.
	public init(reason: Expr?, range: SourceRange) {
		self.reason = reason
		self.range = range
	}
}

/// What the trait `is built` of an attribute says about the named
/// argument of the default constructor that carries the attribute's name.
public enum AttributeBuildMode: String, Equatable, Sendable {
	/// `is built`, `is built(True)`, `is built(:!bind)`: the argument is
	/// assigned to the attribute, also when the attribute has no accessor.
	case built
	/// `is built(False)`: the argument is ignored, also when the
	/// attribute has an accessor; the attribute starts with its default.
	case notBuilt
	/// `is built(:bind)`: the argument is bound to the attribute, so the
	/// attribute is the very container or value that was passed.
	case bound
}

/// An attribute declared with `has` in the body of a class.
///
/// The attribute is reported to the environment (``Declaration/attribute(_:)``)
/// in the scope of the class body, before the default value is read.
public struct AttributeDeclaration: Equatable, Sendable {
	/// The type written between `has` and the variable, if any, as in `has int $!x`.
	public var type: TypeConstraint?
	/// The variable as written. Its twigil is ``Twigil/attribute`` for
	/// `$!x` and ``Twigil/accessor`` for `$.x`; either way the attribute
	/// itself is `$!x` (see ``storageName``).
	public var variable: Variable
	/// The default value, if one is written.
	public var defaultValue: AttributeDefault?
	/// True for an attribute declared without a twigil, as in `has $x`.
	/// ``variable`` then carries the twigil ``Twigil/attribute`` all the
	/// same, and the attribute is in every respect the one `has $!x`
	/// declares; in addition the name without the twigil stands for the
	/// attribute in the methods of the class. The parser resolves those
	/// uses itself (``ExprKind/attributeVariable(_:)``), so nothing else has
	/// to know the short name.
	public var hasLexicalAlias: Bool
	/// The traits written between the name and the default value. Of
	/// those a variable takes, an attribute has three:
	/// ``VariableTraits/defaultValue`` (`is default(…)`: the value of the
	/// attribute when the object is built without one, and after `Nil`
	/// is assigned to it), ``VariableTraits/containerType`` (`is Type` on
	/// `@` and `%`: the attribute of every new object is a new object of
	/// that type) and ``VariableTraits/constraint`` (`where`). `is rw` is
	/// not among them: see ``isRW``.
	public var traits: VariableTraits {
		get {
			return traitStorage.first?.traits ?? VariableTraits()
		}
		set {
			setTraitParts(traits: newValue, traitDefault: traitDefault, isRW: isRW)
		}
	}
	/// The expression of `is default(…)` with the scope it was read in,
	/// opened with ``ScopeKind/attributeDefault`` like the scope of
	/// ``defaultValue``; nil when the trait is not written. The
	/// expression is the one in ``VariableTraits/defaultValue`` of
	/// ``traits``. Unlike the value after `=` it may not name `self`.
	public var traitDefault: AttributeDefault? {
		get {
			return traitStorage.first?.traitDefault
		}
		set {
			setTraitParts(traits: traits, traitDefault: newValue, isRW: isRW)
		}
	}
	/// True when `is rw` is written. For an attribute with an accessor
	/// (``hasAccessor``) and the sigil `$`, the accessor then gives the
	/// container of the attribute instead of its value, so that the
	/// caller can assign to it; the assignment is checked against the
	/// type, the condition and the default of the attribute like one
	/// made inside the class. For `@` and `%`, and for an attribute
	/// without an accessor, the trait changes nothing.
	public var isRW: Bool {
		get {
			return traitStorage.first?.isRW ?? false
		}
		set {
			setTraitParts(traits: traits, traitDefault: traitDefault, isRW: newValue)
		}
	}

	/// What the traits of an attribute give. The node is copied by value,
	/// and few attributes have traits, so the parts are kept out of line.
	private struct TraitParts: Equatable, Sendable {
		var traits: VariableTraits
		var traitDefault: AttributeDefault?
		var isRW: Bool
	}

	/// Holds ``traits``, ``traitDefault`` and ``isRW``: empty or one element.
	private var traitStorage: [TraitParts]

	/// `is DEPRECATED`, when written among the traits: a call of the
	/// accessor of the attribute is noted. On an attribute without an
	/// accessor the trait has nothing to note.
	public var deprecation: DeprecationTrait? {
		get { return deprecationStorage.first }
		set { deprecationStorage = newValue.map { [$0] } ?? [] }
	}

	/// Holds ``deprecation``: empty or one element.
	private var deprecationStorage: [DeprecationTrait] = []

	/// `is required`, when written among the traits: an object cannot be
	/// built without a value for the attribute. Whether a value was given
	/// is judged before any default value of the class runs.
	public var requirement: AttributeRequirement? {
		get { return requirementStorage.first }
		set { requirementStorage = newValue.map { [$0] } ?? [] }
	}

	/// Holds ``requirement``: empty or one element.
	private var requirementStorage: [AttributeRequirement] = []

	/// True when `is readonly` is written among the traits: the accessor
	/// gives the value and never the container, also in a class declared
	/// with `is rw`.
	public var isReadonly = false

	/// What `is built` says, when written among the traits; nil without
	/// the trait. Without it an attribute with an accessor takes its value
	/// from the named arguments of the default constructor, and one
	/// without an accessor does not.
	public var buildMode: AttributeBuildMode? = nil

	/// What is written after `handles` among the traits, as in
	/// `has $.inner handles <a b>`: the methods named there are handed on
	/// to the value of the attribute. One term for every `handles`, in
	/// source order, each as written: words in angle brackets, a text, a
	/// pair, a list in parentheses, the name of a type, a regex, or `*`;
	/// what it means is not judged here. It is read in the scope of the
	/// body of the class. Empty for nearly every attribute.
	public var handles: [Expr] = []

	/// The roles written with `does` among the traits, as in
	/// `has $.x does Tagged`, in source order, each with the arguments
	/// written after it, if any: the container of the attribute in every
	/// new object (the scalar, the array, the hash) gets the roles added,
	/// the way `but` adds them to a value. Empty for nearly every attribute.
	public var roles: [TypeConstraint] = []

	/// Stores the parts; nothing is stored when there are none, so that
	/// two nodes without traits compare equal.
	private mutating func setTraitParts(traits: VariableTraits, traitDefault: AttributeDefault?, isRW: Bool) {
		if traits.isEmpty && traitDefault == nil && !isRW {
			traitStorage = []
		} else {
			traitStorage = [TraitParts(traits: traits, traitDefault: traitDefault, isRW: isRW)]
		}
	}

	/// Creates an attribute declaration node.
	public init(
		type: TypeConstraint?,
		variable: Variable,
		defaultValue: AttributeDefault?,
		hasLexicalAlias: Bool = false,
		traits: VariableTraits = VariableTraits(),
		traitDefault: AttributeDefault? = nil,
		isRW: Bool = false
	) {
		self.type = type
		self.variable = variable
		self.defaultValue = defaultValue
		self.hasLexicalAlias = hasLexicalAlias
		self.traitStorage = []
		setTraitParts(traits: traits, traitDefault: traitDefault, isRW: isRW)
	}

	/// True for an attribute declared with a dot: the class gets a method
	/// of the attribute's name that gives its value.
	public var hasAccessor: Bool {
		return variable.twigil == .accessor
	}

	/// The attribute as methods of the class name it: sigil, `!` and name,
	/// whichever twigil the declaration used.
	public var storageName: String {
		return variable.sigil.rawValue + Twigil.attribute.rawValue + variable.name
	}
}

/// The keywords that declare a method.
public enum MethodKeyword: String, Equatable, Sendable {
	/// A method that the children of the class inherit.
	case method
	/// A method of this class alone: children do not inherit it.
	case submethod
}

/// A method declared with `method` or `submethod`, also after `multi` or `proto`.
///
/// The invocant, the parameters and the statements of the body share one
/// lexical scope, the one stored in ``body``, opened with
/// ``ScopeKind/method``. Inside it ``ExprKind/selfReference`` is the object
/// the method was called on. The body of a `proto` method written as `{*}`
/// is a block whose only statement is ``ExprKind/protoDispatch``.
public struct MethodDeclaration: Equatable, Sendable {
	/// `method` or `submethod`.
	public var keyword: MethodKeyword
	/// The declarator written in front, or nil when there is none. Without
	/// one, a named method is added to the class whose body it stands in.
	/// With `my` or `our` it is not added to any class: its name is declared
	/// like that of a routine (``Declaration/routine(_:)``) and it is called
	/// like one, with the invocant as the first argument.
	public var scope: DeclarationScope?
	/// Whether the method was declared with `multi` or `proto`.
	public var multiplicity: RoutineMultiplicity
	/// The name, or nil for an anonymous method. A long name such as
	/// `foo:bar<baz>` is one name, kept as written.
	public var name: String?
	/// The source covered by the name.
	public var nameRange: SourceRange?
	/// The signature, or nil when none is written. An invocant written in
	/// it is in ``Signature/invocant``, not among the parameters.
	public var signature: Signature?
	/// The body. Its scope was opened in front of the signature and holds
	/// the invocant and the parameters as well.
	public var body: Block
	/// The traits written between the signature and the body.
	public var traits: RoutineTraits
	/// True when `CALLER::` stands in the method: see
	/// ``RoutineDeclaration/usesCallerContext``.
	public var usesCallerContext: Bool
	/// `is DEPRECATED`, when written among the traits: a call of the
	/// method is noted.
	public var deprecation: DeprecationTrait? {
		get { return deprecationStorage.first }
		set { deprecationStorage = newValue.map { [$0] } ?? [] }
	}

	/// Holds ``deprecation``: empty or one element. The node is copied by
	/// value and the trait is seldom written, so it is kept out of line.
	private var deprecationStorage: [DeprecationTrait] = []

	/// The name of a method declared after `anon`, as in
	/// `anon method m { … }`: the method answers with it when asked for
	/// its name, and neither a class nor the scope gets a method of that
	/// name. ``name`` is nil then, as for a method written without a name.
	public var detachedName: String? {
		get { return detachedNameStorage.first }
		set { detachedNameStorage = newValue.map { [$0] } ?? [] }
	}

	/// Holds ``detachedName``: empty or one element, out of line for the
	/// reason ``deprecation`` is.
	private var detachedNameStorage: [String] = []

	/// The traits the language does not define, in source order; see
	/// ``CustomTrait``. Empty for nearly every method.
	public var customTraits: [CustomTrait] = []

	/// The traits of the language that change nothing about how the
	/// method is parsed and are kept as written, in source order; see
	/// ``RoutineDeclaration/builtinTraits``.
	public var builtinTraits: [CustomTrait] = []

	/// True for a private method, declared with `!` in front of its name
	/// as in `method !m { … }`: only ``ExprKind/privateMethodCall(_:)``
	/// reaches it, and no call with a dot does. ``name`` is the name
	/// without the mark. A type has one private method of a name, so
	/// `multi` in front of one changes nothing but ``multiplicity``.
	/// Always false with a declarator and after `anon`: `my method !m`
	/// declares the routine `m` of the block, as it does without the mark.
	public var isPrivate = false

	/// True for a method of what describes the type, declared with `^`
	/// in front of its name as in `method ^m($type) { … }`: the type
	/// whose body it stands in answers it when asked with `.^m`, and no
	/// call with a dot alone reaches it. The invocant is what describes
	/// the type, and the type itself is the first argument, as in every
	/// call written with `.^`. ``name`` is the name without the mark.
	/// Only a method without a declarator and without `multi` in the
	/// body of a class is one, and a class has one of a name.
	public var isMeta = false

	/// What is written after `handles` among the traits, as in
	/// `method m() handles <a b> { … }`: the methods named there are
	/// handed on to what this method returns. One term for every
	/// `handles`, in source order, each as written: words in angle
	/// brackets, a text, a pair, a list in parentheses, the name of a
	/// type, a regex, or `*`; what it means is not judged here. It is
	/// read in the scope of the method, in front of the body. Only a
	/// `method` in a class or a role takes the trait; empty for nearly
	/// every method.
	public var handles: [Expr] = []

	/// True when `is default` is written after the signature: among `multi`
	/// candidates that fit a call equally well, this one is chosen.
	public var isDefault: Bool {
		get { return traits.contains(.default) }
		set {
			if newValue {
				traits.insert(.default)
			} else {
				traits.remove(.default)
			}
		}
	}

	/// Creates a method declaration node.
	public init(
		keyword: MethodKeyword,
		scope: DeclarationScope?,
		multiplicity: RoutineMultiplicity,
		name: String?,
		nameRange: SourceRange?,
		signature: Signature?,
		body: Block,
		traits: RoutineTraits = [],
		usesCallerContext: Bool = false
	) {
		self.keyword = keyword
		self.scope = scope
		self.multiplicity = multiplicity
		self.name = name
		self.nameRange = nameRange
		self.signature = signature
		self.body = body
		self.traits = traits
		self.usesCallerContext = usesCallerContext
	}
}

// MARK: - Lists, subscripts and invocations

/// A list of words in angle brackets.
///
/// The node carries the words as text. What a word stands for is decided by
/// the compiler: a word that reads as a number is both that number and its
/// text, any other word is a string, and a list of exactly one word is that
/// one value instead of a list.
public struct WordList: Equatable, Sendable {
	/// The words in source order, with `\\`, `\<` and `\>` already replaced.
	public var words: [String]
	/// Set when the list is one word that touches both brackets and is
	/// written as a fraction of two integers (`<1/2>`) or as a complex
	/// number with both parts (`<1+2i>`): the value is that number alone,
	/// without its text. Nil for every other list, `< 1/2 >` and `<2i>`
	/// among them.
	public var number: WordNumber?

	/// Creates a word list node.
	public init(words: [String], number: WordNumber? = nil) {
		self.words = words
		self.number = number
	}
}

/// The kind of number a lone word in angle brackets is written as.
public enum WordNumber: Equatable, Sendable {
	/// A numerator, a slash and a denominator, as in `<-1/2>`.
	case rational
	/// A real part, a sign and an imaginary part with `i`, as in `<1-2i>`.
	case complex
}

/// The brackets of a subscript.
public enum SubscriptKind: String, Equatable, Sendable {
	/// `[ ]`: elements by position.
	case positional
	/// `{ }` and `< >`: elements by key. With angle brackets the index is a
	/// ``WordList``, which stands for one key when it holds one word and for
	/// a list of keys otherwise.
	case associative
}

/// A subscript after an expression.
public struct Subscript: Equatable, Sendable {
	/// The expression that is subscripted.
	public var base: Expr
	/// The brackets used.
	public var kind: SubscriptKind
	/// What stands between the brackets; nil for empty brackets, which stand for all elements.
	public var index: Expr?
	/// The source covered by the brackets and what they hold.
	public var bracketRange: SourceRange
	/// The adverbs written directly after the brackets, in source order, as
	/// in `%h<a>:exists`. With an adverb the subscript does something other
	/// than give the element, so a compiler must not overlook them.
	public var adverbs: [PairLiteral]

	/// Creates a subscript node.
	public init(base: Expr, kind: SubscriptKind, index: Expr?, bracketRange: SourceRange, adverbs: [PairLiteral] = []) {
		self.base = base
		self.kind = kind
		self.index = index
		self.bracketRange = bracketRange
		self.adverbs = adverbs
	}
}

/// A subscript of several dimensions: indices or keys cut by semicolons,
/// as in `@a[1; 2]` and `%h{'a'; 'b'}`.
///
/// Every dimension stands as it was written: a number, a variable, the
/// star, a range, a list written with commas (a `listInfix` node, without
/// parentheses around it), code. Whether a dimension is one index or picks
/// several elements is known only when the program runs, so the node says
/// nothing about it. A star that is a whole dimension is the value it is
/// and makes no routine of the subscript; a star that is subscripted
/// (`*[1; 0]`) does, as for a plain subscript.
///
/// A semicolon with nothing after it adds no dimension: `@a[1;]` is a
/// plain ``Subscript``.
public struct DimensionSubscript: Equatable, Sendable {
	/// The expression that is subscripted.
	public var base: Expr
	/// The brackets used: square brackets or braces.
	public var kind: SubscriptKind
	/// What stands between the semicolons, in source order; at least two.
	public var dimensions: [Expr]
	/// The source covered by the brackets and what they hold, and by the
	/// adverbs after them.
	public var bracketRange: SourceRange
	/// The adverbs written after the brackets, in source order, as in
	/// `@a[1; 2]:exists`. With an adverb the subscript does something other
	/// than give the element, so a compiler must not overlook them.
	public var adverbs: [PairLiteral]

	/// Creates a subscript node of several dimensions.
	public init(
		base: Expr, kind: SubscriptKind, dimensions: [Expr], bracketRange: SourceRange, adverbs: [PairLiteral] = []
	) {
		self.base = base
		self.kind = kind
		self.dimensions = dimensions
		self.bracketRange = bracketRange
		self.adverbs = adverbs
	}
}

/// The shape of a declared array: the square brackets directly after its
/// name, as in `my @a[2; 3]` and `has @.a[3, 3]`.
///
/// The dimensions are the expressions between the semicolons, as written.
/// One of them may be a list written with commas (`my @a[3, 3]` has one
/// dimension expression, a `listInfix` node) or give a list when the
/// program runs (`my @a[$dims]`): the sizes are what all of them give, one
/// after the other. A star as the only dimension (`my @a[*]`) declares an
/// array without a fixed size. Empty brackets give no dimension at all,
/// which no array can be made with.
public struct ShapeDeclaration: Equatable, Sendable {
	/// The expressions between the semicolons, in source order.
	public var dimensions: [Expr]
	/// The source covered by the brackets and what they hold.
	public var range: SourceRange

	/// Creates a shape node.
	public init(dimensions: [Expr], range: SourceRange) {
		self.dimensions = dimensions
		self.range = range
	}
}

/// A block with parameters written after an arrow, used as a value.
///
/// The parameters are declared in the scope of the body, like those of the
/// block of a `for` loop. Unlike a block in bare braces, this one has no
/// topic of its own and takes exactly what its signature says.
public struct ArrowBlock: Equatable, Sendable {
	/// The parameters; empty for `-> { … }`, which takes no arguments.
	public var signature: Signature
	/// The body. Its scope holds the parameters.
	public var body: Block

	/// Creates an arrow block node.
	public init(signature: Signature, body: Block) {
		self.signature = signature
		self.body = body
	}
}

/// A call of the value of an expression: the callee is evaluated, then called.
public struct Invocation: Equatable, Sendable {
	/// The expression whose value is called.
	public var callee: Expr
	/// The arguments.
	public var arguments: ArgumentList
	/// Whether the first argument was written in front of the callee, as
	/// the invocant of `.&{ … }` or `.&( … )`. The call is the same
	/// either way; a star written there makes a routine of the call, as
	/// it does in front of a method.
	public var hasInvocantArgument: Bool

	/// Creates an invocation node.
	public init(callee: Expr, arguments: ArgumentList, hasInvocantArgument: Bool = false) {
		self.callee = callee
		self.arguments = arguments
		self.hasInvocantArgument = hasInvocantArgument
	}
}

// MARK: - Routines

/// Whether a routine stands alone under its name or is one of several candidates.
public enum RoutineMultiplicity: String, Equatable, Sendable {
	/// The only routine of its name in its scope.
	case single
	/// One candidate of a name; the arguments of a call choose among the candidates.
	case multi
	/// The routine every call of a name with candidates goes through; where
	/// its body says ``ExprKind/protoDispatch``, the candidate is chosen and called.
	case proto
}

/// A routine declared with `sub`, or with `multi` or `proto` alone.
///
/// The parameters and the statements of the body share one lexical scope,
/// the one stored in ``body``. The body of a `proto` routine written as
/// `{*}`, with or without space around the star, is a block whose only
/// statement is ``ExprKind/protoDispatch``.
public struct RoutineDeclaration: Equatable, Sendable {
	/// The declarator written in front of `sub` or `multi`, or nil when there is
	/// none; a named routine is then visible in the enclosing block like a `my` variable.
	public var scope: DeclarationScope?
	/// Whether the routine was declared with `multi`.
	public var multiplicity: RoutineMultiplicity
	/// The name, or nil for an anonymous routine.
	public var name: Name?
	/// The source covered by the name.
	public var nameRange: SourceRange?
	/// The signature, or nil when none is written.
	public var signature: Signature?
	/// The body. Its scope was opened in front of the signature and holds the parameters as well.
	public var body: Block
	/// The traits written between the signature and the body.
	public var traits: RoutineTraits
	/// True when a name that steps through `CALLER::` stands in the
	/// routine: in its signature or its body, blocks nested in them
	/// included, but not in a routine or a method declared inside. A call
	/// of such a routine has to let it know what the calling code can see.
	public var usesCallerContext: Bool
	/// `is export` with its tags; set exactly when ``traits`` contains
	/// ``RoutineTraits/export``. Written more than once, the tags add up.
	public var export: ExportTrait?
	/// `is DEPRECATED`, when written among the traits: a call of the
	/// routine is noted.
	public var deprecation: DeprecationTrait? {
		get { return deprecationStorage.first }
		set { deprecationStorage = newValue.map { [$0] } ?? [] }
	}

	/// Holds ``deprecation``: empty or one element. The node is copied by
	/// value and the trait is seldom written, so it is kept out of line.
	private var deprecationStorage: [DeprecationTrait] = []

	/// The name of a routine declared after `anon`, as in
	/// `anon sub f { … }`: the routine answers with it when asked for its
	/// name, and the scope it stands in gets no routine of that name.
	/// ``name`` is nil then, as for a routine written without a name, and
	/// the declaration is a value like such a routine.
	public var detachedName: Name? {
		get { return detachedNameParts.isEmpty ? nil : Name(parts: detachedNameParts) }
		set { detachedNameParts = newValue?.parts ?? [] }
	}

	/// Holds ``detachedName``: its parts, empty without one. Kept out of
	/// line for the reason ``deprecation`` is.
	private var detachedNameParts: [String] = []

	/// How the routine groups its operands when it is applied to a list of
	/// more than it takes at once, as a reduction does: what `is assoc<…>`
	/// says, and for a routine that is an infix operator what the operator
	/// table says. Nil for any other routine without the trait; such a
	/// routine groups to the left.
	///
	/// The fact belongs to the code and not to the name: the routine keeps
	/// it when it is passed around as a value.
	public var associativity: Associativity? = nil

	/// The traits the language does not define, in source order; see
	/// ``CustomTrait``. Empty for nearly every routine.
	public var customTraits: [CustomTrait] = []

	/// The traits of the language that change nothing about how the
	/// routine is parsed and are kept as written, in source order:
	/// `is hidden-from-USAGE`, `is nodal`, `is implementation-detail`,
	/// each with its name and what stands directly after it. They are no
	/// business of a `trait_mod:<is>` routine of the program.
	public var builtinTraits: [CustomTrait] = []

	/// True when `is default` is written after the signature: among `multi`
	/// candidates that fit a call equally well, this one is chosen.
	public var isDefault: Bool {
		get { return traits.contains(.default) }
		set {
			if newValue {
				traits.insert(.default)
			} else {
				traits.remove(.default)
			}
		}
	}

	/// Creates a routine declaration node.
	public init(
		scope: DeclarationScope?,
		multiplicity: RoutineMultiplicity,
		name: Name?,
		nameRange: SourceRange?,
		signature: Signature?,
		body: Block,
		traits: RoutineTraits = [],
		usesCallerContext: Bool = false,
		export: ExportTrait? = nil
	) {
		self.scope = scope
		self.multiplicity = multiplicity
		self.name = name
		self.nameRange = nameRange
		self.signature = signature
		self.body = body
		self.traits = traits
		self.usesCallerContext = usesCallerContext
		self.export = export
	}
}

/// The traits of a routine or a method that the parser knows: each is
/// written as `is` and a word between the signature and the body, in any
/// order.
public struct RoutineTraits: OptionSet, Hashable, Sendable {
	/// The bits of the set.
	public let rawValue: UInt8

	/// Creates a set from its bits.
	public init(rawValue: UInt8) {
		self.rawValue = rawValue
	}

	/// `is default`: among `multi` candidates that fit a call equally
	/// well, this one is chosen.
	public static let `default` = RoutineTraits(rawValue: 1 << 0)
	/// `is export`: a program that loads the module the routine stands in
	/// gets the routine under its name.
	public static let export = RoutineTraits(rawValue: 1 << 1)
	/// `is test-assertion`: a test that fails inside the routine is
	/// reported at the line the routine was called from.
	public static let testAssertion = RoutineTraits(rawValue: 1 << 2)
	/// `is hidden-from-backtrace`: the routine is left out of the list of
	/// calls shown with an error.
	public static let hiddenFromBacktrace = RoutineTraits(rawValue: 1 << 3)
	/// `is raw`: what the routine gives back is handed to the caller as it
	/// is, container included, so the caller can assign and bind to it.
	public static let raw = RoutineTraits(rawValue: 1 << 4)
	/// `is rw`: what the routine gives back keeps its container, so the
	/// caller can assign to the result of the call.
	public static let rw = RoutineTraits(rawValue: 1 << 5)
	/// `is pure`: the routine gives the same result for the same arguments
	/// and does nothing else, so a call with constant arguments may be
	/// computed ahead of time.
	public static let pure = RoutineTraits(rawValue: 1 << 6)

	/// The traits with the word each is written with, in the order they are described in.
	public static let words: [(trait: RoutineTraits, word: String)] = [
		(.default, "default"), (.export, "export"), (.testAssertion, "test-assertion"),
		(.hiddenFromBacktrace, "hidden-from-backtrace"), (.raw, "raw"), (.rw, "rw"), (.pure, "pure"),
	]

	/// True when the caller gets the container of what the routine gives
	/// back and not only the value in it: `is raw` or `is rw` is written.
	public var returnsContainer: Bool {
		return contains(.raw) || contains(.rw)
	}
}

/// The parameters of a routine.
public struct Signature: Equatable, Sendable {
	/// The parameters in source order, without the invocant.
	public var parameters: [Parameter]
	/// The parameter written in front of a colon at the start of the
	/// signature of a method, as in `(Foo:D $self: $x)`: it receives the
	/// object the method is called on, and its type has to accept that
	/// object. It may lack a variable (`(Foo:D: $x)`), or have a name
	/// without a sigil in place of one (`(\SELF: $x)`). Nil when no invocant
	/// is written, and always nil outside of a method.
	public var invocant: Parameter? {
		get {
			return invocantStorage.first
		}
		set {
			invocantStorage = newValue.map { [$0] } ?? []
		}
	}
	/// Holds ``invocant``: empty or one element. A parameter is a large
	/// value and a signature is part of many nodes that are copied by
	/// value, so the invocant is kept out of line.
	private var invocantStorage: [Parameter]
	/// The source covered by the signature, parentheses included; for the
	/// parameters after an arrow, which have none, the parameters alone.
	public var range: SourceRange
	/// The type written after `-->` at the end of the signature, as in
	/// `($x --> Int:D)`: what the routine gives back has to be of it. Nil
	/// when none is written.
	public var returnType: TypeConstraint? {
		get {
			return rareStorage.first?.returnType
		}
		set {
			setRareParts(returnType: newValue, returnValue: returnValue, multiInvocantCount: multiInvocantCount)
		}
	}
	/// The value written after `-->` in the place of a type, as in
	/// `(--> 2)`, `(--> Nil)`, `(--> "nine")` and `(--> $result)`: the
	/// routine gives this value back whatever its last statement gives,
	/// and `return` may not name a value of its own. Nil when the arrow is
	/// followed by a type or not written; never set together with
	/// ``returnType``.
	public var returnValue: ReturnValue? {
		get {
			return rareStorage.first?.returnValue
		}
		set {
			setRareParts(returnType: returnType, returnValue: newValue, multiInvocantCount: multiInvocantCount)
		}
	}
	/// How many of ``parameters`` stand in front of `;;`, as in
	/// `($a;; $b)`: only those take part in choosing among the candidates
	/// of a `multi`. Zero for `(;; $a)`; nil when `;;` is not written. The
	/// invocant is not counted. A single `;` between two parameters
	/// separates them like a comma and leaves no trace.
	public var multiInvocantCount: Int? {
		get {
			return rareStorage.first?.multiInvocantCount
		}
		set {
			setRareParts(returnType: returnType, returnValue: returnValue, multiInvocantCount: newValue)
		}
	}
	/// True when the invocant is written as nothing but a sigil and the
	/// colon, as in `:($:)` and `method m($: $x)`: it says that there is
	/// an invocant and nothing about it.
	public var hasInvocantMarkerOnly: Bool {
		guard let invocant = invocantStorage.first else {
			return false
		}
		return invocant.anonymousSigil == .scalar && invocant.type == nil && invocant.typeCapture == nil
			&& invocant.subSignature == nil && invocant.constraints.isEmpty && invocant.traits.isEmpty
	}

	/// The parts of a signature that few have, kept together and out of
	/// line so that the node stays as small as without them.
	private struct RareParts: Equatable, Sendable {
		var returnType: TypeConstraint?
		var returnValue: ReturnValue?
		var multiInvocantCount: Int?
	}

	/// Holds ``returnType``, ``returnValue`` and ``multiInvocantCount``:
	/// empty or one element.
	private var rareStorage: [RareParts]

	/// Stores the rare parts; nothing is stored when there are none, so
	/// that two nodes without them compare equal.
	private mutating func setRareParts(returnType: TypeConstraint?, returnValue: ReturnValue?, multiInvocantCount: Int?) {
		if returnType == nil && returnValue == nil && multiInvocantCount == nil {
			rareStorage = []
		} else {
			rareStorage = [RareParts(returnType: returnType, returnValue: returnValue, multiInvocantCount: multiInvocantCount)]
		}
	}

	/// Creates a signature node.
	public init(
		parameters: [Parameter],
		invocant: Parameter? = nil,
		returnType: TypeConstraint? = nil,
		range: SourceRange
	) {
		self.parameters = parameters
		self.invocantStorage = invocant.map { [$0] } ?? []
		self.rareStorage = []
		self.range = range
		if returnType != nil {
			setRareParts(returnType: returnType, returnValue: nil, multiInvocantCount: nil)
		}
	}
}

/// A value written after `-->` in a signature in the place of a type.
public struct ReturnValue: Equatable, Sendable {
	/// The value: one term. A literal (a number, a string without
	/// interpolation, a rational or complex number in angle brackets), the
	/// name of a constant or of a value of an enumeration, `Nil`, `Empty`,
	/// `True` or `False`, one of the numbers that are written as a word,
	/// or the variable of ``variable``.
	public var expression: Expr
	/// The variable written after the arrow, as in `(--> $result)`: it is
	/// declared in the scope of the routine like a variable of its body
	/// (``Declaration/variable(scope:variable:)`` with `my`), in front of
	/// that body, and hides a variable of the same name around the
	/// routine; what it holds when the routine ends is what the routine
	/// gives back. Nil for every other value.
	public var variable: Variable?
	/// The source covered by the value.
	public var range: SourceRange

	/// Creates a return value node.
	public init(expression: Expr, variable: Variable? = nil, range: SourceRange) {
		self.expression = expression
		self.variable = variable
		self.range = range
	}
}

/// How a parameter receives its argument.
public enum ParameterKind: Equatable, Sendable {
	/// By position.
	case positional
	/// By name; the payload lists the names the argument may be passed
	/// under, in source order: one for `:$y` and `:y($z)`, more for
	/// `:a(:b($z))`, and none for a sigil alone after the colon (`:$`),
	/// which no argument can be passed to.
	case named([String])
	/// All remaining positional arguments, or, with a hash variable, all
	/// remaining named arguments; ``Parameter/collectsNamed`` tells which.
	case slurpy(SlurpyKind)
	/// The whole remaining argument list as one value.
	case capture
}

/// The mark written directly after a parameter.
public enum ParameterMark: String, Equatable, Sendable {
	/// `?`: a call may leave the argument out.
	case optional = "?"
	/// `!`: a call has to pass the argument.
	case required = "!"
}

/// The types whose values are stored without an object around them.
public enum NativeType: String, Equatable, Sendable {
	/// A machine integer.
	case int
	/// A floating-point number.
	case num
	/// A string.
	case str
}

/// The native types named with a size, and the other names of such types.
public enum SizedNativeType: String, Equatable, Sendable, CaseIterable {
	/// An integer of 8 bits with a sign.
	case int8
	/// An integer of 16 bits with a sign.
	case int16
	/// An integer of 32 bits with a sign.
	case int32
	/// An integer of 64 bits with a sign.
	case int64
	/// An integer of 8 bits without a sign.
	case uint8
	/// An integer of 16 bits without a sign.
	case uint16
	/// An integer of 32 bits without a sign.
	case uint32
	/// An integer of 64 bits without a sign.
	case uint64
	/// An integer of the machine's word without a sign.
	case uint
	/// An integer of 8 bits without a sign.
	case byte
	/// A floating-point number of single precision.
	case num32
	/// A floating-point number of double precision.
	case num64

	/// What the values of the type are.
	public var kind: NativeType {
		switch self {
		case .num32, .num64:
			return .num
		case .int8, .int16, .int32, .int64, .uint8, .uint16, .uint32, .uint64, .uint, .byte:
			return .int
		}
	}

	/// The number of bits of an integer type; nil for a type of
	/// floating-point numbers.
	public var integerBits: Int? {
		switch self {
		case .int8, .uint8, .byte:
			return 8
		case .int16, .uint16:
			return 16
		case .int32, .uint32:
			return 32
		case .int64, .uint64, .uint:
			return 64
		case .num32, .num64:
			return nil
		}
	}

	/// True for an integer type without a sign.
	public var isUnsigned: Bool {
		switch self {
		case .uint8, .uint16, .uint32, .uint64, .uint, .byte:
			return true
		case .int8, .int16, .int32, .int64, .num32, .num64:
			return false
		}
	}
}

/// How a slurpy parameter treats the arguments it collects.
public enum SlurpyKind: String, Equatable, Sendable {
	/// `*`: lists among the arguments are flattened.
	case flattening = "*"
	/// `**`: the arguments are kept as they are.
	case unflattening = "**"
	/// `+`: a single argument is treated as the list of arguments.
	case singleArgument = "+"
}

/// A trait that changes how a parameter is bound.
public enum ParameterTrait: String, Equatable, Sendable {
	/// `is copy`: the routine gets a container of its own.
	case copy
	/// `is rw`: the routine gets the caller's container.
	case rw
	/// `is raw`: the argument is bound as it is.
	case raw
	/// `is readonly`: the default.
	case readonly
}

/// What a type constraint says about the value being defined, written
/// after the name of the type and a colon.
public enum TypeDefinedness: String, Equatable, Sendable {
	/// `:D`: only an instance, never a type object.
	case defined = "D"
	/// `:U`: only a type object.
	case undefined = "U"
	/// `:_`: either; the same as writing nothing.
	case any = "_"
}

/// The arguments written in square brackets directly after the name of a
/// type, as in `R[Int, 'a']`.
public struct TypeArguments: Equatable, Sendable {
	/// The arguments. They are ordinary expressions: the name of a type, a
	/// value, or a pair passed by name.
	public var list: ArgumentList
	/// The arguments as written, brackets included.
	public var text: String

	/// Creates a type arguments node.
	public init(list: ArgumentList, text: String) {
		self.list = list
		self.text = text
	}
}

/// A type a value has to be of.
public struct TypeConstraint: Equatable, Sendable {
	/// The name of the type.
	public var name: Name
	/// Holds ``arguments`` and ``coercionSource``: empty or one element.
	/// The node is copied by value all over the compiler, mostly without
	/// either, so they are kept out of line.
	private var rareStorage: [RareParts]
	/// The source covered by the name and what is written after it.
	public var range: SourceRange
	/// What is written after the name about the value being defined, as in
	/// `Foo:D`; nil when nothing is written.
	public var definedness: TypeDefinedness?

	/// The parts of a constraint that few have, kept together so that the
	/// node stays one word larger than without them, however many there
	/// are.
	private struct RareParts: Equatable, Sendable {
		var arguments: TypeArguments?
		/// Empty or one element: the node holds one of its own kind.
		var coercionSource: [TypeConstraint]
	}

	/// The arguments written in square brackets directly after the name, as
	/// in `R[Int]`; nil when none are written. With arguments the constraint
	/// stands for the type they select, not for the type the name alone
	/// stands for.
	public var arguments: TypeArguments? {
		get {
			return rareStorage.first?.arguments
		}
		set {
			setRareParts(arguments: newValue, coercionSource: coercionSource)
		}
	}

	/// Stores the rare parts; nothing is stored when there are none, so
	/// that two nodes without them compare equal.
	private mutating func setRareParts(arguments: TypeArguments?, coercionSource: TypeConstraint?) {
		if arguments == nil && coercionSource == nil {
			rareStorage = []
		} else {
			rareStorage = [RareParts(arguments: arguments, coercionSource: coercionSource.map { [$0] } ?? [])]
		}
	}

	/// The type written in parentheses directly after the rest, as in
	/// `Int(Str)`; nil when no parentheses are written. With it the node
	/// is a coercion type: a value of the source type is accepted and
	/// turned into one of the type the rest of the node names, the
	/// target. Empty parentheses, as in `Int()`, give the source `Any`
	/// with an empty range. The source may be a coercion type itself, as
	/// in `Str(Num(Rat))`.
	///
	/// ``name``, ``arguments`` and ``definedness`` describe the target:
	/// in `Int:D(Str)` it is the result of the coercion that has to be
	/// defined.
	public var coercionSource: TypeConstraint? {
		get {
			return rareStorage.first?.coercionSource.first
		}
		set {
			setRareParts(arguments: arguments, coercionSource: newValue)
		}
	}

	/// Creates a type constraint node.
	public init(
		name: Name,
		arguments: TypeArguments? = nil,
		definedness: TypeDefinedness? = nil,
		coercionSource: TypeConstraint? = nil,
		range: SourceRange
	) {
		self.name = name
		self.rareStorage = []
		self.definedness = definedness
		self.range = range
		setRareParts(arguments: arguments, coercionSource: coercionSource)
	}

	/// The constraint by the name its type goes by: the name, the
	/// arguments in their brackets when there are any, a colon and the
	/// letter when one is written, then the source of a coercion in
	/// parentheses.
	public var text: String {
		return targetText + (coercionSource.map { "(" + $0.text + ")" } ?? "")
	}

	/// ``text`` without the source of a coercion: the type a value has to
	/// be of once the constraint has accepted it.
	public var targetText: String {
		return name.text + (arguments?.text ?? "") + (definedness.map { ":" + $0.rawValue } ?? "")
	}

	/// The native type the name stands for, or nil for a type of objects.
	/// A type named with a size (`int8`, `num32`) answers with the kind of
	/// its values; ``sizedNative`` tells which one it is.
	public var native: NativeType? {
		guard name.parts.count == 1 else {
			return nil
		}
		return NativeType(rawValue: name.parts[0]) ?? SizedNativeType(rawValue: name.parts[0])?.kind
	}

	/// The native type with a size the name stands for, or nil for every
	/// other type, `int`, `num` and `str` included.
	public var sizedNative: SizedNativeType? {
		return name.parts.count == 1 ? SizedNativeType(rawValue: name.parts[0]) : nil
	}
}

/// The name a parameter gives to the type of its argument, written after `::`.
public struct TypeCapture: Equatable, Sendable {
	/// The name, without the colons.
	public var name: Name
	/// The source covered by the colons and the name.
	public var range: SourceRange

	/// Creates a type capture node.
	public init(name: Name, range: SourceRange) {
		self.name = name
		self.range = range
	}
}

/// A name written without a sigil where a variable could stand: `\x`.
public struct SigillessName: Equatable, Sendable {
	/// The name, without the backslash.
	public var name: String
	/// The source covered by the name, without the backslash.
	public var range: SourceRange

	/// Creates a name node.
	public init(name: String, range: SourceRange) {
		self.name = name
		self.range = range
	}
}

/// One parameter of a signature.
///
/// The node says everything about the parameter that a call has to know.
/// The variable carries the rest: its sigil tells what the argument has to
/// be, and the twigil `*` makes the parameter a dynamic variable of the
/// routine, which the routines it calls can see. With the twigil `!` or
/// `.` (`$!x`, `:$!x`, `$.x`), which only a method takes, the variable is
/// no variable of the routine at all: the argument goes to the attribute of
/// that name of the invocant, and nothing is declared.
public struct Parameter: Equatable, Sendable {
	/// How the parameter receives its argument.
	public var kind: ParameterKind
	/// The type written in front of the variable, if any.
	public var type: TypeConstraint?
	/// The variable the argument is bound to, or nil for a parameter without a name.
	public var variable: Variable?
	/// The mark written after the parameter, or nil when there is none.
	/// ``isOptional`` already takes it into account.
	public var mark: ParameterMark?
	/// True when a call may leave the argument out: a positional parameter
	/// with `?` or a default value, and a named parameter without `!`.
	/// False for a parameter that collects arguments, which is never missing.
	public var isOptional: Bool
	/// True for a parameter written as a literal value; see ``constraints``.
	public var isLiteral: Bool
	/// The value used when the argument is left out. The expression belongs
	/// to the scope of the routine; it sees the parameters in front of it and
	/// its own, which has no value yet, and it runs only when it is needed.
	public var defaultValue: Expr?
	/// The traits, in source order.
	public var traits: [ParameterTrait]
	/// The traits the language does not define, in source order; see
	/// ``CustomTrait``. Empty for nearly every parameter.
	public var customTraits: [CustomTrait] = []
	/// The conditions written after `where`, in source order; the argument
	/// has to meet all of them, after it has passed the type. Each sees the
	/// parameters in front of this one and this one itself.
	///
	/// A parameter written as a literal value, as in `multi f(0)`, is a
	/// parameter without a variable whose ``type`` is the type of the
	/// literal (`Int`, `Rat`, `Num` or `Str`) and whose first condition is
	/// the literal itself; ``isLiteral`` tells it apart.
	public var constraints: [WhereClause]
	/// The name written after `::` in front of the variable or in place of
	/// it, as in `::T` and `::T $x`: from here to the end of the scope the
	/// name stands for the type of the argument, or for the argument itself
	/// when that is a type object. Any signature takes one. A type may be
	/// written beside it, on either side (`::T Int $a`, `Int ::T $a`),
	/// and that type may be the captured name itself (`::T T $a`); it is
	/// in ``type``. A name is captured once in a signature.
	public var typeCapture: TypeCapture? {
		get {
			return typeCaptureStorage.first
		}
		set {
			typeCaptureStorage = newValue.map { [$0] } ?? []
		}
	}
	/// Holds ``typeCapture``: empty or one element; kept out of line
	/// because few parameters have one.
	private var typeCaptureStorage: [TypeCapture]
	/// The name of a parameter written without a sigil, as in `\x` and
	/// `Int \x`: in the routine the name stands for the argument itself,
	/// container included when the argument came with one
	/// (``ExprKind/termName(_:)``). Such a parameter has no ``variable``;
	/// it is declared as ``Declaration/term(_:)``. A parameter of the kind
	/// ``ParameterKind/capture`` is named the same way, without the
	/// backslash (`|c`): the name then stands for the whole remaining
	/// argument list as one value. A parameter that collects arguments
	/// takes such a name too, with or without the backslash (`+a`, `*\a`).
	/// A backslash with no name after it (`\`, `Int \`) gives a name that
	/// is empty, with an empty range: the argument is taken as it is and
	/// nothing is declared.
	public var sigilless: SigillessName? {
		get {
			return sigillessStorage.first
		}
		set {
			sigillessStorage = newValue.map { [$0] } ?? []
		}
	}
	/// Holds ``sigilless``: empty or one element.
	private var sigillessStorage: [SigillessName]
	/// The signature written in parentheses or square brackets in the place
	/// of the variable or after it, as in `Pair (:$key, :$value)`,
	/// `$p (:$key)`, `($a, $b)`, `[$head, *@tail]` and
	/// `:value((Str :key($k)))`: the argument is taken apart, and its parts
	/// are bound to the parameters of this signature the way arguments are
	/// bound to the signature of a routine. The argument is turned into an
	/// argument list for that: a list gives its elements as positional
	/// arguments and its pairs as named ones, a hash its pairs as named
	/// ones, any other object its public attributes by name. The argument
	/// has to pass ``type`` first. The variables of the nested signature
	/// are declared in the scope of the routine like those of the outer
	/// signature, after the variable of this parameter. Signatures nest to
	/// any depth.
	public var subSignature: Signature? {
		get {
			return subSignatureStorage.first
		}
		set {
			subSignatureStorage = newValue.map { [$0] } ?? []
		}
	}
	/// Holds ``subSignature``: empty or one element.
	private var subSignatureStorage: [Signature]
	/// True when ``subSignature`` is written in square brackets: the
	/// argument then has to be positional, as if the parameter had the
	/// sigil `@`.
	public var subSignatureInBrackets: Bool
	/// The sigil of a parameter written as a sigil alone, as in `@`, `$?`,
	/// `*%` and `@ ($a, $b)`: the parameter has no ``variable``, and the
	/// sigil still says what the argument has to be. Nil for every other
	/// parameter.
	public var anonymousSigil: Sigil?
	/// The signature written after a colon directly behind a parameter
	/// with the sigil `&`, as in `&f:(Str --> Bool)`: the routine passed
	/// has to have a signature that accepts what this one accepts.
	public var codeSignature: SignatureLiteral? {
		get {
			return rareStorage.first?.codeSignature
		}
		set {
			setRareParts(codeSignature: newValue, shape: shape)
		}
	}
	/// The sizes written in square brackets directly after the variable,
	/// the name without a sigil or the sigil alone, as in `@a[3]`,
	/// `@a[4, 4]`, `@a[*]`, `@[4, *]` and `@a[$n]`: the argument has to be
	/// an array declared with as many dimensions, and the size of each has
	/// to match what is given. One expression for every dimension, in
	/// source order, cut at commas and semicolons alike; a star
	/// (``ExprKind/term(_:)``) accepts any size, and an array without
	/// declared dimensions passes for one of a single dimension of any
	/// size. The expressions see the parameters in front of this one.
	/// Empty when no brackets are written. Brackets after space are no
	/// shape: they hold ``subSignature``, which may follow a shape.
	public var shape: [Expr] {
		get {
			return rareStorage.first?.shape ?? []
		}
		set {
			setRareParts(codeSignature: codeSignature, shape: newValue)
		}
	}

	/// The parts of a parameter that few have, kept together and out of
	/// line so that the node stays as small as without them.
	private struct RareParts: Equatable, Sendable {
		var codeSignature: SignatureLiteral?
		var shape: [Expr]
	}

	/// Holds ``codeSignature`` and ``shape``: empty or one element.
	private var rareStorage: [RareParts]

	/// Stores the rare parts; nothing is stored when there are none, so
	/// that two nodes without them compare equal.
	private mutating func setRareParts(codeSignature: SignatureLiteral?, shape: [Expr]) {
		if codeSignature == nil && shape.isEmpty {
			rareStorage = []
		} else {
			rareStorage = [RareParts(codeSignature: codeSignature, shape: shape)]
		}
	}
	/// The source covered by the parameter.
	public var range: SourceRange

	/// Creates a parameter node.
	public init(
		kind: ParameterKind,
		type: TypeConstraint?,
		variable: Variable?,
		mark: ParameterMark? = nil,
		isOptional: Bool = false,
		defaultValue: Expr? = nil,
		traits: [ParameterTrait] = [],
		constraints: [WhereClause] = [],
		isLiteral: Bool = false,
		typeCapture: TypeCapture? = nil,
		sigilless: SigillessName? = nil,
		subSignature: Signature? = nil,
		subSignatureInBrackets: Bool = false,
		anonymousSigil: Sigil? = nil,
		codeSignature: SignatureLiteral? = nil,
		range: SourceRange
	) {
		self.subSignatureInBrackets = subSignatureInBrackets
		self.anonymousSigil = anonymousSigil
		self.rareStorage = []
		self.kind = kind
		self.type = type
		self.variable = variable
		self.mark = mark
		self.isOptional = isOptional
		self.defaultValue = defaultValue
		self.traits = traits
		self.constraints = constraints
		self.isLiteral = isLiteral
		self.typeCaptureStorage = typeCapture.map { [$0] } ?? []
		self.sigillessStorage = sigilless.map { [$0] } ?? []
		self.subSignatureStorage = subSignature.map { [$0] } ?? []
		self.range = range
		if codeSignature != nil {
			setRareParts(codeSignature: codeSignature, shape: [])
		}
	}

	/// True for a parameter that takes all the named arguments no other
	/// parameter asked for: a slurpy one with a hash variable.
	public var collectsNamed: Bool {
		if case .slurpy = kind {
			return (variable?.sigil ?? anonymousSigil) == .hash
		}
		return false
	}

	/// True for a parameter that takes all the positional arguments that
	/// are left: a slurpy one with any other variable.
	public var collectsPositional: Bool {
		if case .slurpy = kind {
			return (variable?.sigil ?? anonymousSigil) != .hash
		}
		return false
	}
}

// MARK: - Statement prefixes

/// The keywords that govern the block or statement after them.
public enum StatementPrefixKeyword: String, Equatable, Sendable {
	/// Runs what follows and catches an exception it throws.
	case `try`
	/// Runs the block when the program ends.
	case end = "END"
	/// Runs what follows while the program is being compiled, as soon as
	/// it has been parsed; the value it gave then is the value of the term.
	case begin = "BEGIN"
	/// Runs what follows once, before the first statement of the program;
	/// the value it gave then is the value of the term.
	case initial = "INIT"
	/// Runs what follows once the whole unit has been read, before the
	/// program starts; of several, the one written last runs first. The
	/// value it gave then is the value of the term.
	case check = "CHECK"
	/// The value of the term is the sequence of the values that what
	/// follows hands over with `take`, each computed only when it is asked
	/// for. `take` is an ordinary routine call (``ExprKind/call(_:)``): it
	/// may stand in the block or statement itself or in any routine called
	/// from there.
	case gather
	/// Runs what follows once, where it stands; the value of the term is
	/// the value of the block or the statement.
	case `do`
	/// Runs what follows the first time the term is reached, and never
	/// again for the same closure: every later time the term is the value
	/// it got then, without a container. A closure made anew from the code
	/// around the term (another call of the routine the block stands in,
	/// another turn of the loop that makes the block) starts over, exactly
	/// like a variable declared with `state` there.
	case once
	/// Runs what follows once, where it stands, like `do`; warnings given
	/// while it runs, however deep in the calls made from it, are dropped
	/// and the code that gave them goes on.
	case quietly
}

/// What a statement prefix governs.
public enum StatementPrefixBody: Equatable, Sendable {
	/// A block.
	case block(Block)
	/// A statement without a block of its own; it runs to the end of the enclosing statement.
	case statement(Statement)
}

/// A statement prefix with what it governs. The construct is a term: it has a value.
public struct StatementPrefix: Equatable, Sendable {
	/// The keyword.
	public var keyword: StatementPrefixKeyword
	/// The block or statement after the keyword.
	public var body: StatementPrefixBody
	/// The source covered by the keyword.
	public var keywordRange: SourceRange
	/// For `BEGIN` and `CHECK`: what the compilation environment answered
	/// when the parser handed it the construct. It names the value the
	/// term stands for. Nil for every other keyword, and for these two
	/// when the environment runs no code.
	public var compileTimeValue: CompileTimeValueID?

	/// Creates a statement prefix node.
	public init(
		keyword: StatementPrefixKeyword,
		body: StatementPrefixBody,
		keywordRange: SourceRange,
		compileTimeValue: CompileTimeValueID? = nil
	) {
		self.keyword = keyword
		self.body = body
		self.keywordRange = keywordRange
		self.compileTimeValue = compileTimeValue
	}
}

// MARK: - Phasers of a block

/// The moments in the life of a block that a phaser can name.
public enum BlockPhase: String, Equatable, Sendable, CaseIterable {
	/// Every time the block is entered.
	case enter = "ENTER"
	/// Every time the block is left, however that happens.
	case leave = "LEAVE"
	/// When the block is left with success.
	case keep = "KEEP"
	/// When the block is left without success.
	case undo = "UNDO"
	/// Before the first turn of the loop whose body the block is.
	case first = "FIRST"
	/// At the end of every turn of that loop that goes on to the next one.
	case next = "NEXT"
	/// After the last turn of that loop.
	case last = "LAST"
	/// Before the block runs; the value of the phaser has to be true.
	case pre = "PRE"
	/// After the block has run; the value of the phaser has to be true.
	case post = "POST"

	/// True for the phases whose phaser has a topic of its own, the value
	/// the block is left with (``PhaserBody/topicBlock(_:)``).
	public var hasOutcomeTopic: Bool {
		return self == .post || self == .keep
	}
}

/// A set of phases.
public struct BlockPhaseSet: OptionSet, Equatable, Sendable {
	/// One bit for every phase.
	public let rawValue: UInt16

	/// Creates a set from its bits.
	public init(rawValue: UInt16) {
		self.rawValue = rawValue
	}

	/// The set of one phase.
	public init(_ phase: BlockPhase) {
		switch phase {
		case .enter:
			self = .enter
		case .leave:
			self = .leave
		case .keep:
			self = .keep
		case .undo:
			self = .undo
		case .first:
			self = .first
		case .next:
			self = .next
		case .last:
			self = .last
		case .pre:
			self = .pre
		case .post:
			self = .post
		}
	}

	/// The set of ``BlockPhase/enter``.
	public static let enter = BlockPhaseSet(rawValue: 1 << 0)
	/// The set of ``BlockPhase/leave``.
	public static let leave = BlockPhaseSet(rawValue: 1 << 1)
	/// The set of ``BlockPhase/keep``.
	public static let keep = BlockPhaseSet(rawValue: 1 << 2)
	/// The set of ``BlockPhase/undo``.
	public static let undo = BlockPhaseSet(rawValue: 1 << 3)
	/// The set of ``BlockPhase/first``.
	public static let first = BlockPhaseSet(rawValue: 1 << 4)
	/// The set of ``BlockPhase/next``.
	public static let next = BlockPhaseSet(rawValue: 1 << 5)
	/// The set of ``BlockPhase/last``.
	public static let last = BlockPhaseSet(rawValue: 1 << 6)
	/// The set of ``BlockPhase/pre``.
	public static let pre = BlockPhaseSet(rawValue: 1 << 7)
	/// The set of ``BlockPhase/post``.
	public static let post = BlockPhaseSet(rawValue: 1 << 8)

	/// The phases of the set, in the order of ``BlockPhase/allCases``.
	public var members: [BlockPhase] {
		return BlockPhase.allCases.filter { contains(BlockPhaseSet($0)) }
	}
}

/// What a phaser runs.
public enum PhaserBody: Equatable, Sendable {
	/// A block. It shares the topic with the code around the phaser.
	case block(Block)
	/// A statement without a block of its own; it runs to the end of the
	/// enclosing statement, and what it declares is declared in the scope
	/// the phaser stands in.
	case statement(Statement)
	/// For `POST` and `KEEP`, always: a block with one parameter, `$_`,
	/// bound without a copy to the value the block around the phaser is
	/// left with. A statement after the keyword is the only statement of
	/// such a block, whose range is that of the statement; unlike
	/// ``statement(_:)``, what it declares stays in that block.
	case topicBlock(ArrowBlock)
}

/// A phaser of a block: a keyword such as `ENTER` or `LEAVE` with the
/// block or statement that runs at that moment in the life of the block
/// the phaser belongs to.
///
/// The phaser belongs to the innermost block around it (``Block/phases``),
/// never to a statement or to parentheses. The construct is a term: for
/// `ENTER` and `FIRST` its value is the value its body gave the last time
/// it ran, for every other phase it has no value.
public struct Phaser: Equatable, Sendable {
	/// When the body runs.
	public var phase: BlockPhase
	/// The block or statement after the keyword.
	public var body: PhaserBody
	/// The source covered by the keyword.
	public var keywordRange: SourceRange
	/// For `PRE` and `POST`: the condition as the program spells it, which
	/// the error for a condition that does not hold quotes. A block with
	/// its braces, a statement without the whitespace around it. Nil for
	/// every other phase.
	public var conditionText: String?

	/// Creates a phaser node.
	public init(phase: BlockPhase, body: PhaserBody, keywordRange: SourceRange, conditionText: String? = nil) {
		self.phase = phase
		self.body = body
		self.keywordRange = keywordRange
		self.conditionText = conditionText
	}
}
