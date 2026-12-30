// The parser: entry points, statements and blocks.

/// A hand-written parser for Raku source.
///
/// Statements and terms are parsed by recursive descent; expressions by an
/// operator-precedence parser driven by ``operators``, which is plain data
/// and can change while the program is being read.
///
/// A parser reads one source once. Errors are reported as ``ParseFailure``.
public struct Parser {
	/// The operators in effect at the cursor. A block restores the table it
	/// started with when it closes.
	public var operators: OperatorTable

	/// Warnings collected so far; they do not make the program invalid.
	public internal(set) var worries: [SyntaxError] = []

	/// True when nothing reads the value of the last statement of the
	/// source, as in a program that is run; false when the value is what
	/// the text gives, as in text that is evaluated. Set before parsing.
	/// A statement followed by another is never read, whatever this says.
	public var sinksFinalStatement = false

	/// True when a routine declared for an operator stands behind every
	/// spelling of that operator, as the routines of the library do: one
	/// `infix:<(elem)>` there serves `∈` as well. False when it stands
	/// behind the spelling it is named with alone, as in a program, where
	/// `sub infix:<*>` leaves `×` what it was. Set before parsing.
	public var sharesOperatorSpellings = false

	/// Errors that did not stop the parse; they make the program invalid and
	/// are reported when the parse ends.
	var sorrows: [SyntaxError] = []

	/// True between `use fatal` and the end of the block it stands in, or
	/// `no fatal`: a warning about how an expression reads is an error there.
	var worriesAreFatal = false

	/// True between `use MONKEY-TYPING` or `use MONKEY` and the end of the
	/// block it stands in, or `no MONKEY-TYPING`: only there may a type
	/// that exists be added to.
	var allowsMonkeyTyping = false

	/// True between `no strict` and the end of the block it stands in, or
	/// `use strict`: a variable with the sigil `$`, `@` or `%` that
	/// nothing declares is declared by its first use, as a variable of
	/// the package around it. Set before parsing for text that is
	/// evaluated where this holds.
	public var allowsUndeclaredVariables = false

	/// Which declared variables the routines called from their block can
	/// find by name without `is dynamic` being written, from
	/// `use dynamic-scope` to the end of the block it stands in.
	enum DynamicScope: Equatable {
		/// None: the pragma is not in effect.
		case none
		/// Every variable.
		case all
		/// The variables written after the pragma, with their sigils.
		case named(Set<String>)

		/// Whether the pragma makes a variable of this text dynamic.
		func covers(_ text: String) -> Bool {
			switch self {
			case .none: return false
			case .all: return true
			case .named(let names): return names.contains(text)
			}
		}
	}

	/// What `use dynamic-scope` says where the parser stands.
	var dynamicScope = DynamicScope.none

	/// The keyword of the `unit module` or `unit package` statement the
	/// text has read: the rest of the file belongs to that package. Nil
	/// before such a statement and in a file without one.
	var unitPackageKeyword: PackageKeyword? = nil

	/// The bare words the text has used that nothing declared by then,
	/// each with the line of its first use. They were read as calls of
	/// routines declared further down.
	var unknownWordLines: [String: Int] = [:]

	/// The words of ``unknownWordLines`` in the order of their first
	/// uses, so that those of a scope can be dropped when it closes.
	var unknownWordOrder: [String] = []

	/// True when the traits of the variable read last said `is dynamic`
	/// with a false value: the variable is not dynamic whatever
	/// `use dynamic-scope` says. Set by the function that reads the
	/// traits of a variable, for its caller.
	var refusedDynamicTrait = false

	/// The words that declare a package in a way a module asked for, from
	/// the `use` that brought them to the end of the block it stands in:
	/// new words read like `class`, and `class`, `grammar` and `role`
	/// when their types are to be made differently. Empty for nearly
	/// every program.
	var packageDeclarators: [String: PackageDeclarator] = [:]

	/// What the parser keeps about a class it has read, for the
	/// declarations that name the class later.
	struct ClassRecord {
		/// How many scopes were open around the declaration; the record
		/// belongs to the innermost of them.
		var depth: Int
		/// Declared with `my`: the name is gone when the scope closes.
		var isLexical: Bool
		/// The body only says that it is still to be written: nothing
		/// can inherit from the class until a later declaration defines it.
		var isStub: Bool
		/// The attributes of the class, each as sigil and name without
		/// twigil: those it declares and those of the roles it takes in.
		/// Nil when they are not all known. A body that adds to the class
		/// may use them directly.
		var attributes: Set<String>?
		/// The names of the methods, submethods and regexes the bodies of
		/// the class read so far declare alone: a body that adds to the
		/// class may put no `multi` beside them.
		var singleMembers: Set<String> = []
	}

	/// The classes read so far whose names can still be written, by the
	/// name as it is written where the record is visible: a class
	/// declared in the body of a package gets the name of the package in
	/// front when that body closes. Several classes may share a name when
	/// they belong to different scopes; the records of one name stand in
	/// the order of their declarations, which is also the order of their
	/// scopes from the outermost in, because a record always belongs to a
	/// scope that is open. See ``classRecord(named:)``.
	var classRecords: [String: [ClassRecord]] = [:]

	/// The record of the class a name stands for at the cursor: of those
	/// with that name, the one declared in the innermost scope, and among
	/// those of one scope the latest.
	func classRecord(named name: String) -> ClassRecord? {
		classRecords[name]?.last
	}

	/// Changes the record ``classRecord(named:)`` gives for a name, where
	/// it is kept; nothing happens when there is none.
	mutating func updateClassRecord(named name: String, _ change: (inout ClassRecord) -> Void) {
		guard let slot = classRecords.index(forKey: name) else {
			return
		}
		let last = classRecords.values[slot].count - 1
		if last >= 0 {
			change(&classRecords.values[slot][last])
		}
	}

	/// Keeps what is known about a class whose declaration has been read
	/// to its end; the scope of its body is closed already. A class
	/// declared again in the same scope (one that was only announced)
	/// takes the place of the earlier record.
	mutating func recordClass(
		named name: String, isLexical: Bool, isStub: Bool, attributes: Set<String>?, singleMembers: Set<String> = []
	) {
		let depth = scopeFacts.count - 1
		let record = ClassRecord(
			depth: depth, isLexical: isLexical, isStub: isStub, attributes: attributes, singleMembers: singleMembers)
		if let slot = classRecords.index(forKey: name) {
			if let index = classRecords.values[slot].firstIndex(where: { $0.depth == depth }) {
				classRecords.values[slot][index] = record
				return
			}
			classRecords.values[slot].append(record)
		} else {
			classRecords[name] = [record]
		}
		scopeFacts[depth].classRecordNames.append(name)
	}

	/// Hands the records of a scope that has closed to the scope around
	/// it. A class declared with `my` is forgotten. Any other class
	/// belongs to a package and stays known: under the same name after a
	/// block, and with the name of the package in front after the body
	/// of a package, a class or a role.
	///
	/// Only the names the closed scope held are looked at, so closing a
	/// scope costs what the scope declared, not what the program has.
	/// - Parameters:
	///   - names: The names the closed scope held records under.
	///   - depth: How many scopes were open around the closed one, itself included.
	///   - kind: What opened the closed scope.
	@inline(never)
	mutating func handClassRecordsOut(_ names: [String], ofScopeAt depth: Int, kind: ScopeKind?) {
		var prefix = ""
		switch kind {
		case .classBody(let owner)?, .roleBody(let owner)?, .package(let owner)?:
			prefix = owner.text + "::"
		default:
			break
		}
		// Every record of the scope is taken out before any is put back:
		// with a prefix, the new name of one class may be the name
		// another class of the same scope still has.
		var moved: [(name: String, record: ClassRecord)] = []
		for name in names {
			guard let slot = classRecords.index(forKey: name) else {
				continue
			}
			// The records of the closed scope are the last ones under
			// the name; a name listed twice has none left the second time.
			var first = classRecords.values[slot].count
			while first > 0, classRecords.values[slot][first - 1].depth == depth {
				first -= 1
			}
			guard first < classRecords.values[slot].count else {
				continue
			}
			for record in classRecords.values[slot][first...] where !record.isLexical {
				moved.append((name: name, record: record))
			}
			if first == 0 {
				classRecords.remove(at: slot)
			} else {
				classRecords.values[slot].removeSubrange(first...)
			}
		}
		for entry in moved {
			var record = entry.record
			record.depth = depth - 1
			let name = prefix.isEmpty ? entry.name : prefix + entry.name
			classRecords[name, default: []].append(record)
			scopeFacts[depth - 1].classRecordNames.append(name)
		}
	}

	var lexer: Lexer

	let environment: any CompilationEnvironment

	/// The offset just past a closing brace that ends its line. A statement
	/// that ends there needs no semicolon, and no infix operator is looked
	/// for after it.
	var statementEndMark = -1

	/// Variables whose initializer is being parsed, written with their sigil.
	var initializingVariables: [String] = []

	/// Where the symbol of an infix operator must end at the latest, while
	/// an operator named in brackets is read (`&infix:<!==>`); nil elsewhere.
	var infixScanLimit: Int? = nil

	/// Variables that text announced with `:to` may not use although they
	/// are declared where the announcing form stands: the text belongs to
	/// the place where its line ends, and the scopes that close before
	/// that have taken these variables with them.
	var hiddenVariables: Set<String> = []

	/// What the parser has seen directly in each open scope, innermost last.
	/// Braces are a hash or a block depending on it, and the answer is only
	/// known when the braces close.
	var scopeFacts: [ScopeFacts] = [ScopeFacts()]

	/// The classes and roles whose bodies are being parsed, innermost last.
	var classContexts: [ClassContext] = []

	/// The attributes a class gets from each role this parser has read, by
	/// the name of the role, each as sigil and name without twigil: those
	/// the role declares and those of the roles it takes in. Roles that
	/// share a name share an entry. A role whose attributes are not all
	/// known (one it takes in was not read by this parser) has the value nil.
	var roleAttributes: [String: Set<String>?] = [:]

	/// How many methods and attribute default values enclose the cursor.
	/// Above zero, `self` and the attributes of the object are available;
	/// blocks and routines nested in a method see them too.
	var selfDepth = 0

	/// For every body of a class or a role being parsed, innermost last:
	/// how many scopes were open while its statements were read. A regex
	/// declared there, in the scope of the body itself, is a method.
	var regexMethodHomes: [Int] = []

	/// The text of `:sym<…>` in the name of the regex whose pattern is
	/// being parsed, which `<sym>` in the pattern stands for; nil outside
	/// of such a regex.
	var regexSymbol: String? = nil

	/// The class or role of the method the whole text stands in, when the
	/// compilation environment says there is one. It is not one of
	/// ``classContexts``: the text is no class body, so nothing declared in
	/// it becomes part of that class.
	let enclosingObject: EnclosingObject?

	/// The class in whose body the whole text stands, outside of its
	/// methods, when the compilation environment says there is one. An
	/// attribute declared where no class of the text is open belongs to
	/// that class.
	let implicitClassBody: Name?

	/// The expression each constant of the text was declared with after
	/// `=`, by its name as written (with its sigil when it has one): what
	/// stands in for the name where a declaration needs the value while
	/// the text is still being read.
	var constantInitializers: [String: Expr] = [:]

	/// For every routine and method being parsed, innermost last: whether
	/// `CALLER::` has been met in it.
	var callerContextUses: [Bool] = []

	/// The invocant of the argument list in parentheses that was read
	/// last, as in `name($object: 1, 2)`; nil when that list had none.
	/// Whoever asked the list for an invocant takes it from here at once.
	var indirectInvocant: Expr? = nil

	/// Set when the term `**` was read and the expression it stands in
	/// is not complete yet: that expression reports two stars mixed with
	/// other stars under one operator.
	var sawHyperWhatever = false

	/// How far down the stack the reading may go, and whether it got there.
	let nesting: NestingWatch

	/// What the rewriting of stars is handed for an expression without
	/// two stars written together: only the watch on the stack. One
	/// object for all such expressions, since nothing is ever noted in it.
	let plainStars: WhateverIssues

	/// The height of the tallest tree among the expressions completed since
	/// this was last set to zero, with a level for what holds it. A row of operators
	/// builds a tree as tall as the row is long without the parser
	/// descending at all, so the stack does not bound that height; it is
	/// counted instead, through the terms an expression is made of
	/// (``Operand/height``), and bounded where the tree grows.
	var nestedHeight = 0

	/// How many types are being read, one inside the other.
	var typeDepth = 0

	/// Set once the program has declared a term by its symbol, as in
	/// `sub term:<x²>` and `my \term:<x²> = …`. Such a symbol may start like
	/// a word and go on with what no word holds, so from then on the table
	/// is asked before a word is read where a term is expected.
	var declaresSymbolTerms = false

	/// Set once the program has declared delimiters around an expression
	/// (`sub circumfix:<⌊ ⌋>`): the opening one may start like a word, a
	/// variable or a number, so from then on the table is asked before
	/// any other term is tried.
	var declaresCircumfixes = false

	/// Set once the program has declared delimiters that stand after an
	/// operand (`sub postcircumfix:<⌊ ⌋>`): only then is the table asked
	/// for them after every term.
	var declaresPostcircumfixes = false

	/// Set once the program has declared a routine under the name
	/// `trait_mod:<is>`: from then on a trait the language does not define
	/// is read and kept in the tree for that routine to judge.
	var declaresTraitModifiers = false

	/// The traits the language does not define that the traits of a
	/// routine read last held; whoever asked for those traits takes them
	/// from here at once.
	var collectedCustomTraits: [CustomTrait] = []

	/// The traits of the language kept as written
	/// (``RoutineDeclaration/builtinTraits``) that the traits of a routine
	/// read last held; taken from here the same way.
	var collectedBuiltinTraits: [CustomTrait] = []

	/// What stood after `handles` among the traits of the method read
	/// last: empty or one term; taken from here the same way.
	var collectedHandles: [Expr] = []

	/// Set while a colon behind the parentheses of a method call is no
	/// part of that call. In the first argument of a call written without
	/// parentheses the colon marks the invocant, as in `f $o.m(): 1`, and
	/// in a string it is text. Everywhere else it adds arguments, as in
	/// `$o.m(1): 2, 3`. Every expression sets this for itself
	/// (``parseExpression(tighterThan:afterInfix:leading:adverbsAreTooLoose:mayBeInvocant:)``).
	var callEndsAtParentheses = false

	/// A character that ends the expression being parsed where an infix
	/// operator could start with it: the `>` that closes `<name: args>` in
	/// a regex. Inside parentheses and braces it does not count.
	var expressionStopper: ExpressionStopper? = nil

	/// What ends an expression although an operator could go on with it.
	enum ExpressionStopper: Equatable {
		/// A character that closes what the expression stands in.
		case scalar(Unicode.Scalar)
		/// The arrow in front of what a signature gives back: after a
		/// default value or a condition, `-->` is neither a decrement and
		/// a comparison nor a subtraction.
		case returnArrow
	}

	/// True when the expression being parsed ends at `position` because
	/// of ``expressionStopper``.
	func expressionStops(at position: Int) -> Bool {
		switch expressionStopper {
		case nil:
			return false
		case .scalar(let stopper):
			return lexer.scalar(at: position) == stopper
		case .returnArrow:
			return lexer.scalar(at: position) == "-" && lexer.scalar(at: position + 1) == "-"
				&& lexer.scalar(at: position + 2) == ">"
		}
	}

	/// True once a package, a class or a role has been declared, with a
	/// block or for the rest of the file: after that, no package can take
	/// the rest of the file any more.
	var hasDeclaredPackage = false

	/// True while the statements directly between parentheses or square
	/// brackets are parsed. Braces that start a statement there are a
	/// value, a block or a hash, and never a block that runs where it
	/// stands: what the brackets hold are the elements of a list.
	var bracesAreValues = false

	/// How many signatures nested in a parameter enclose the cursor.
	var subSignatureDepth = 0

	/// Above zero while the value after `=` in the declaration of an
	/// attribute is read, outside of any method written in it: the object
	/// it is computed for is still being built.
	var partialObjectDepth = 0

	/// The modules and packages declared with a block so far, by name,
	/// with the keyword of each: a name among them is no type, and the
	/// error for it in the place of one says what it is instead.
	var declaredPackageKeywords: [String: PackageKeyword] = [:]

	/// The modules declared with a block that has a body, each by its
	/// name with the packages around it: such a name is taken for good.
	var definedModuleNames: Set<String> = []

	/// The values of the enumerations this parser has read, each by the
	/// name of its enumeration and its key (`Day::Mon`), and by the same
	/// with the packages around the declaration in front. Such a name
	/// stands for a value, so nothing after it is its argument:
	/// `Day::Mon + 1` adds. Names stay here when their block closes;
	/// one that is out of sight by then fails where it is looked up.
	var enumValueNames: Set<String> = []

	/// Set in front of a block that is run where it stands with nothing
	/// handed to it, so that it cannot get placeholder parameters: the
	/// block in a quoted text, and `when` and `default` in a `CATCH` or
	/// `CONTROL` block. The block that opens next takes the flag down.
	var nextBlockTakesNoPlaceholders = false

	/// True while the signature of a submethod is read. Submethods are
	/// what builds an object, which may not be complete when they run, so
	/// a parameter cannot stand for a call of one of its methods (`$.x`).
	var readsConstructorSignature = false

	/// How many open scopes have a signature that names the value given
	/// back (`--> 5`). Only above zero does a `return` have to be checked
	/// for arguments.
	var openReturnValues = 0

	/// The declarator of the list of variables being read as a signature
	/// (`my (…) := …`); nil anywhere else. The parameters read meanwhile
	/// are declared as variables of the block with this declarator.
	var signatureDeclarationScope: DeclarationScope? = nil

	/// How many attributes declared without a twigil (`has $x`) the open
	/// class bodies have between them. Only above zero does a variable
	/// have to be checked for being such an attribute.
	var openAttributeAliases = 0

	/// True while a quoted text is read that a closing angle bracket or a
	/// closing guillemet ends: after a variable in it, these characters
	/// close the text and call no method on the elements of the variable.
	var anglesCloseQuote = false

	/// What a body that takes attributes and methods belongs to.
	enum ClassContextKind: String {
		case `class`
		case role
	}

	/// What the parser knows of a class or a role while it reads the body.
	struct ClassContext {
		/// The name as declared.
		var name: Name
		/// Whether the body is that of a class or of a role.
		var kind = ClassContextKind.class
		/// The names of the roles written after `does` in the head.
		var composedRoles: [String] = []
		/// The attributes declared so far, each as sigil and name without twigil.
		var attributes: Set<String> = []
		/// The attributes used directly (`$!x`), in source order. A use may
		/// stand in front of the declaration, so they are checked when the
		/// body closes.
		var attributeUses: [Variable] = []
		/// The traits of the type: those of the head, and behind them
		/// the ones `also` adds while the body is read.
		var traits = ClassTraits()
		/// True for the body of `augment`: the type exists already, and
		/// what it has is not known here.
		var isAugmentation = false
		/// The methods, submethods and regexes declared directly in the
		/// body so far without a declarator, by name: how each name is used.
		var members: [String: MemberUse] = [:]
		/// In a body that adds to a class: the names the class declares
		/// alone already.
		var earlierSingles: Set<String> = []
		/// The first name a `multi` shares with a method declared alone,
		/// which is reported when the body of a class closes.
		var multiClash: String? = nil
		/// The names of the accessors the attributes declared so far ask for.
		var accessorNames: Set<String> = []
		/// The first accessor name two attributes with different sigils
		/// both ask for, which is reported when the body of a class closes.
		var accessorClash: String? = nil
		/// How many attributes the body has declared so far, one for
		/// every declaration read.
		var attributeCount = 0
		/// The variables declared with `my` or `our` and a dot after the
		/// sigil so far, each as sigil and name: a use written like an
		/// attribute (`$!x`) may mean one of them.
		var classVariables: Set<String> = []
	}

	/// How the declarations of a body use the name of a method.
	struct MemberUse {
		/// A method, a submethod or a regex is declared alone under the name.
		var hasSingle = false
		/// A `proto` is declared under the name.
		var hasProto = false
		/// A `multi` is declared under the name.
		var hasMulti = false
	}

	/// The traits of a class or a role, whether they stand in the head
	/// or after `also` in the body.
	struct ClassTraits {
		/// The parents, in source order; those after `hides` are among them.
		var parents: [TypeConstraint] = []
		/// The roles after `does`, in source order.
		var roles: [TypeConstraint] = []
		var export: ExportTrait? = nil
		var deprecation: DeprecationTrait? = nil
		/// The traits the language does not define.
		var customTraits: [CustomTrait] = []
		/// The argument of `is repr(…)`, when written.
		var representation: Expr? = nil
		/// `is rw` is written.
		var isRW = false
		/// `is hidden` is written.
		var isHidden = false
		/// The parents written after `hides`.
		var hiddenParents: [TypeConstraint] = []
	}

	/// What happened directly in a scope, not counting the scopes nested in it.
	struct ScopeFacts {
		/// Something was declared in the scope.
		var declares = false
		/// The topic variable was used in the scope.
		var usesTopic = false
		/// Where each kind of handler block of the scope starts.
		var handlers: [HandlerKind: Int] = [:]
		/// What opened the scope; nil for the outermost one.
		var kind: ScopeKind? = nil
		/// How many bare words nothing declared had been used in the text
		/// when the scope was opened; those used after it are forgotten
		/// when it closes.
		var unknownWordMark = 0
		/// The modules with a body declared directly in the scope, with
		/// or without `my`, by the names they were declared with.
		var definedModules: Set<String> = []
		/// Parameters were written for the scope: a signature or an arrow.
		var hasSignature = false
		/// The placeholder variables used in the scope, in the order of
		/// their first uses.
		var placeholders: [Variable] = []
		/// The variables and parameters declared directly in the scope,
		/// each as it is written.
		var variables: Set<String> = []
		/// The constants with a sigil declared directly in the scope, each
		/// as it is written.
		var constants: Set<String> = []
		/// The phasers written directly in the scope, by keyword or after
		/// `will` in the declaration of a variable.
		var phases: BlockPhaseSet = []
		/// The variables declared directly in the scope that a signature
		/// bound and that cannot be bound again: parameters without
		/// `is rw` or `is copy`, each as it is written.
		var signatureBound: Set<String> = []
		/// The attributes declared directly in the scope (the body of a
		/// class or a role) without a twigil, each as sigil and name.
		var attributeAliases: Set<String> = []
		/// The names the parameters of the scope give to the types of
		/// their arguments (`::T`), in source order.
		var typeCaptures: [String] = []
		/// The variables without a twigil used directly in the scope
		/// while it could still get placeholder parameters, each as it is
		/// written: a placeholder of such a name would change what the
		/// name meant further up.
		var usedVariables: Set<String> = []
		/// The value the signature of the scope names after `-->`, as
		/// written; nil without one. A `return` in the scope may then not
		/// name a value.
		var returnValueText: String? = nil
		/// The routines declared by name directly in the scope, each with
		/// what its first declaration was; a `proto` after candidates
		/// makes the name one that has its `proto`.
		var routines: [String: RoutineMultiplicity] = [:]
		/// The scope is a block that takes no arguments wherever it runs,
		/// so a placeholder variable in it has nothing to stand for.
		var refusesPlaceholders = false
		/// The scope is a method without a `%_` of its own: its signature
		/// takes every remaining named argument itself (`*%h`, `|c`), or
		/// it stands in a class that `is hidden`, whose methods refuse
		/// the named arguments they do not ask for.
		var takesNamedRest = false
		/// The names of the classes declared directly in the scope, and
		/// of those declared in a scope inside it that are still known,
		/// as ``Parser/classRecords`` has them. A name may stand here
		/// more than once.
		var classRecordNames: [String] = []
	}

	/// True when the name, written with its sigil, stands at this point
	/// for a variable that a signature bound for good: the innermost scope
	/// that declares the name got it from a parameter without `is rw` or
	/// `is copy`.
	func isSignatureBound(_ text: String) -> Bool {
		for facts in scopeFacts.reversed() {
			if facts.signatureBound.contains(text) {
				return true
			}
			if facts.variables.contains(text) || facts.constants.contains(text) {
				return false
			}
		}
		return false
	}

	/// True when the name, written with its sigil and without a twigil,
	/// stands at this point for an attribute declared without a twigil:
	/// no variable of the name is declared between the use and the body
	/// of the class that declares the attribute.
	func isAttributeAlias(_ text: String) -> Bool {
		for facts in scopeFacts.reversed() {
			if facts.variables.contains(text) || facts.constants.contains(text) {
				return false
			}
			if facts.attributeAliases.contains(text) {
				return true
			}
		}
		return false
	}

	/// True when the name, written with its sigil, stands for a constant
	/// at this point: the innermost scope that declares the name declares
	/// it as one.
	func isConstantVariable(_ text: String) -> Bool {
		for facts in scopeFacts.reversed() {
			if facts.constants.contains(text) {
				return true
			}
			if facts.variables.contains(text) {
				return false
			}
		}
		return false
	}

	/// Creates a parser.
	/// - Parameters:
	///   - source: The text to parse.
	///   - environment: The compiler's view of scopes, declarations and names.
	///   - operators: The operator table to start with.
	public init(source: Source, environment: any CompilationEnvironment, operators: OperatorTable = .standard) {
		self.lexer = Lexer(source: source)
		self.environment = environment
		self.operators = operators
		self.enclosingObject = environment.enclosingObject()
		self.implicitClassBody = environment.enclosingClassBody()
		let nesting = NestingWatch(environment.nestingLimit())
		self.nesting = nesting
		self.plainStars = WhateverIssues(takesHyper: false, watch: nesting)
		if enclosingObject != nil {
			// The whole text is part of the body of a method.
			selfDepth = 1
		}
		adoptOperators(environment.visibleOperators())
		declaresTraitModifiers = environment.traitModifiersAreVisible()
		adoptDeclarators(environment.visibleDeclarators())
	}

	/// Puts the words a module declares packages with into effect from
	/// here to the end of the block.
	mutating func adoptDeclarators(_ entries: [PackageDeclarator]) {
		for entry in entries {
			packageDeclarators[entry.word] = entry
		}
	}

	/// The word that declares a class the way a module asked for, when
	/// the word under the cursor is a new one a module added and a
	/// declaration can follow it: space stands after it, and the program
	/// has not given the word another meaning.
	func addedDeclarator(_ word: IdentifierToken) -> PackageDeclarator? {
		guard !packageDeclarators.isEmpty, let entry = packageDeclarators[word.text],
			!PackageDeclarator.languageWords.contains(word.text), CharacterClass.isWhitespace(lexer.scalar(at: word.end))
		else {
			return nil
		}
		return entry
	}

	/// Adds operators that code outside of this text declared: those of
	/// the place a text is compiled at while a program runs, and those a
	/// module exports. A use of such an operator has to find its routine
	/// by name, like one the text declares itself.
	mutating func adoptOperators(_ entries: [OperatorEntry]) {
		for var entry in entries {
			entry.isDeclaredInProgram = true
			operators.add(entry)
			if entry.category == .term {
				declaresSymbolTerms = true
			}
			if entry.category == .postcircumfix {
				declaresPostcircumfixes = true
			}
			if entry.category == .circumfix {
				declaresCircumfixes = true
			}
		}
	}

	/// The source being parsed.
	public var source: Source {
		return lexer.source
	}

	/// Parses program text in one call.
	/// - Parameters:
	///   - text: The program text.
	///   - name: The name shown in diagnostics.
	///   - environment: The compiler's view of scopes, declarations and names.
	///   - operators: The operator table to start with.
	/// - Returns: The syntax tree.
	/// - Throws: ``ParseFailure`` for a syntax error; errors thrown by the environment pass through.
	public static func parse(
		_ text: String,
		name: String = "-e",
		environment: any CompilationEnvironment,
		operators: OperatorTable = .standard
	) throws -> Program {
		var parser = Parser(source: Source(text, name: name), environment: environment, operators: operators)
		return try parser.parseProgram()
	}

	/// Parses the rest of the source as a list of statements.
	/// - Returns: The syntax tree.
	/// - Throws: ``ParseFailure`` for a syntax error; errors thrown by the environment pass through.
	public mutating func parseProgram() throws -> Program {
		let start = lexer.position
		var statements: [Statement] = []
		while let statement = try parseNextStatement() {
			statements.append(statement)
		}
		return Program(statements: statements, range: SourceRange(start, lexer.position), phases: scopeFacts[0].phases)
	}

	/// Parses the next statement of the source and its terminator.
	///
	/// Calling this in a loop gives the same statements as ``parseProgram()``
	/// and lets the caller act between statements, for example to change
	/// ``operators``.
	/// - Returns: The statement, or nil at the end of the source.
	/// - Throws: ``ParseFailure`` for a syntax error; errors thrown by the environment pass through.
	public mutating func parseNextStatement() throws -> Statement? {
		if lexer.position == 0 && lexer.peek() == "\u{FEFF}" {
			// A byte order mark at the very start of a program says how
			// the text was stored and is no part of it. It stays in the
			// source, so offsets count it. Anywhere else the character is
			// neither whitespace nor part of a name.
			lexer.advance()
		}
		do {
			if let statement = try parseListedStatement() {
				if try sinksFinalStatement || anotherStatementFollows() {
					noteSunk(statement)
				}
				return statement
			}
			if !lexer.isAtEnd {
				// A statement list stops at a closing bracket; at the top level nothing opened one.
				throw makeError(.confused(reason: "Unexpected closing bracket"), at: lexer.position)
			}
			if let failure = ParseFailure(sorrows: sorrows, worries: worries) {
				throw failure
			}
			return nil
		} catch let panic as SyntaxError {
			if sorrows.isEmpty, case .undeclared(what: "Variable", symbol: _) = panic.kind {
				// A variable nothing declares ends the reading at once
				// and is reported alone: the warnings gathered so far
				// make no group with it.
				throw ParseFailure(panic: panic)
			}
			throw ParseFailure(panic: panic, sorrows: sorrows, worries: worries)
		}
	}

	// MARK: Diagnostics

	/// - Parameter detectedAt: How far the parser had read, when the error
	///   points back at something in front of that place.
	func makeError(_ kind: SyntaxError.Kind, at position: Int, detectedAt: Int? = nil) -> SyntaxError {
		return SyntaxError(kind, at: position, in: lexer.source, detectedAt: detectedAt)
	}

	/// The error for a construct of the language that is not handled yet.
	func notYetImplemented(_ feature: String, at position: Int) -> SyntaxError {
		return makeError(.notYetImplemented(feature: feature), at: position)
	}

	// MARK: Nesting

	/// Refuses to descend any further when the stack is nearly used up,
	/// or when a pass that cannot throw found it so.
	///
	/// Every way the parser can call itself goes through one of seven
	/// functions. Five of them can throw and ask this first: a term, a
	/// statement, a signature, a type and an atom of a regex. Two cannot
	/// throw: the reader of an operator made from other operators, and
	/// the rewriting of stars. Those ask the watch themselves, stop where
	/// they are, and leave the report to the next call of this function.
	///
	/// It is a function of its own, never inlined, so that the functions
	/// that stay on the stack through every level keep nothing for it.
	@inline(never)
	mutating func refuseDeepNesting() throws {
		if nesting.refuses() {
			throw makeError(.nestedTooDeep, at: lexer.position)
		}
	}

	/// Refuses a tree of operators too tall to be walked, and to be
	/// released, from where the parser stands.
	/// - Parameter height: The height of the tree.
	@inline(never)
	mutating func refuseTallTree(_ height: Int) throws {
		if nesting.refuses(levels: height) {
			throw makeError(.nestedTooDeep, at: lexer.position)
		}
	}

	// MARK: Scopes

	/// Opens a scope in the compilation environment.
	mutating func openScope(_ kind: ScopeKind) -> ScopeID {
		var facts = ScopeFacts(kind: kind)
		facts.unknownWordMark = unknownWordOrder.count
		scopeFacts.append(facts)
		return environment.enterScope(kind)
	}

	/// Closes the innermost scope.
	/// - Returns: What was seen directly in it.
	@discardableResult
	mutating func closeScope() -> ScopeFacts {
		environment.leaveScope()
		// The entry of the outermost scope stays: nothing closes that scope.
		if scopeFacts.count > 1 {
			let closed = scopeFacts.removeLast()
			if unknownWordOrder.count > closed.unknownWordMark {
				// What the scope used without a declaration is no use of a
				// package that a scope beside it or around it declares later.
				for word in unknownWordOrder[closed.unknownWordMark...] {
					unknownWordLines[word] = nil
				}
				unknownWordOrder.removeSubrange(closed.unknownWordMark...)
			}
			openAttributeAliases -= closed.attributeAliases.count
			if closed.returnValueText != nil {
				openReturnValues -= 1
			}
			if !closed.classRecordNames.isEmpty {
				handClassRecordsOut(closed.classRecordNames, ofScopeAt: scopeFacts.count, kind: closed.kind)
			}
			return closed
		}
		return ScopeFacts()
	}

	/// Records a declaration in the innermost scope.
	mutating func declare(_ declaration: Declaration) throws {
		try environment.declare(declaration)
		scopeFacts[scopeFacts.count - 1].declares = true
		switch declaration {
		case .variable(_, let variable), .parameter(let variable):
			scopeFacts[scopeFacts.count - 1].variables.insert(variable.text)
			scopeFacts[scopeFacts.count - 1].constants.remove(variable.text)
			// A parameter is marked as bound for good once it is read to its end.
			scopeFacts[scopeFacts.count - 1].signatureBound.remove(variable.text)
		case .constantVariable(_, let variable):
			scopeFacts[scopeFacts.count - 1].constants.insert(variable.text)
			scopeFacts[scopeFacts.count - 1].variables.remove(variable.text)
		default:
			break
		}
	}

	// MARK: Statement lists

	/// Parses statements up to the end of the source or a closing bracket, which is left for the caller.
	mutating func parseStatementList() throws -> [Statement] {
		var statements: [Statement] = []
		while let statement = try parseListedStatement() {
			statements.append(statement)
		}
		return statements
	}

	/// Parses the statements of a block up to its closing brace, which is
	/// left for the caller. Unlike the statements between other brackets,
	/// each one that another follows is run only for what it does.
	mutating func parseBlockStatementList() throws -> [Statement] {
		var statements: [Statement] = []
		while let statement = try parseListedStatement() {
			statements.append(statement)
			try noteSunkIfFollowed(statements)
		}
		return statements
	}

	/// Looks at the last of the statements as one whose value nothing
	/// reads, when another statement follows it; the cursor is just past
	/// the statement and its terminator.
	///
	/// It takes the list and not the statement: the frame of the caller
	/// stays on the stack through every nested block, and a copy of the
	/// statement made for the call would be one more local in it.
	@inline(never)
	mutating func noteSunkIfFollowed(_ statements: [Statement]) throws {
		guard let statement = statements.last, try anotherStatementFollows() else {
			return
		}
		noteSunk(statement)
	}

	/// True when a statement starts after the cursor, which is just past
	/// a statement and its terminator, before the list it is in ends.
	@inline(never)
	func anotherStatementFollows() throws -> Bool {
		var probe = lexer
		while true {
			try probe.skipWhitespace()
			if probe.isAtEnd || Parser.isClosingBracket(probe.peek()) {
				return false
			}
			guard probe.peek() == ";" else {
				return true
			}
			probe.advance()
		}
	}

	// MARK: Values nothing reads

	/// The message for a quoted method name not followed by its arguments
	/// in parentheses (`$x."m"`, `$x .= "m"`).
	static let quotedMethodNameWithoutArguments =
		"Quoted method name requires parenthesized arguments. If you meant to concatenate two strings, use '~'."

	/// The operators that hand what becomes of their value on to their
	/// last operand: when nothing reads the value of the operator,
	/// nothing reads that operand either.
	static let sinkPassingOperators: Set<String> = [
		"xor", "or", "and", "orelse", "andthen", "notandthen", "||", "&&", "//",
	]

	/// Looks at a statement whose value nothing reads for operands that
	/// are written out although they can have no effect, and collects a
	/// warning for each.
	@inline(never)
	mutating func noteSunk(_ statement: Statement) {
		switch statement.kind {
		case .expression(let expression):
			noteSunk(expression, isOperand: false)
		case .modified(let modified):
			noteSunk(modified.body)
		default:
			break
		}
	}

	/// - Parameter isOperand: False for the statement itself, which is not
	///   reported: only an operand is.
	@inline(never)
	mutating func noteSunk(_ expression: Expr, isOperand: Bool) {
		var position = expression.range.lowerBound
		let message: String
		switch expression.kind {
		case .listInfix(let reference, let operands) where reference.canonicalSymbol == "xor":
			// The chain as a whole asks every operand for its truth, yet
			// only the first is sure to be looked at for it.
			for operand in operands.dropFirst() {
				noteSunk(operand, isOperand: true)
			}
			return
		case .listInfix(let reference, let operands) where Parser.sinkPassingOperators.contains(reference.canonicalSymbol):
			if let last = operands.last, operands.count > 1 {
				noteSunk(last, isOperand: true)
			}
			return
		case .infix(let reference, _, let right) where Parser.sinkPassingOperators.contains(reference.canonicalSymbol):
			noteSunk(right, isOperand: true)
			return
		case .string where isOperand:
			let written = lexer.source.text(in: expression.range)
			message = "Useless use of constant string \(written) in sink context"
			if let first = written.unicodeScalars.first, first == "'" || first == "\"" || first == "｢" {
				// The place shown is the text between the quotes.
				position += 1
			}
		case .integer where isOperand:
			message = "Useless use of constant integer \(lexer.source.text(in: expression.range)) in sink context"
		case .decimal where isOperand:
			message = "Useless use of constant value \(lexer.source.text(in: expression.range)) in sink context"
		case .floating where isOperand:
			message =
				"Useless use of constant floating-point number \(lexer.source.text(in: expression.range)) in sink context"
		default:
			return
		}
		let worry = makeError(.adHoc(payload: message), at: position)
		worries.append(worry)
	}

	/// Parses one statement of a list and its terminator.
	/// - Returns: The statement, or nil at the end of the source or in front of a closing bracket.
	mutating func parseListedStatement() throws -> Statement? {
		while true {
			try lexer.skipWhitespace()
			if lexer.isAtEnd || Parser.isClosingBracket(lexer.peek()) {
				return nil
			}
			if lexer.peek() == ";" {
				lexer.advance()
			} else {
				break
			}
		}
		let statement = try parseStatement()
		try finishStatement()
		return statement
	}

	static func isClosingBracket(_ scalar: Unicode.Scalar) -> Bool {
		return scalar == ")" || scalar == "]" || scalar == "}"
	}

	/// Consumes what ends a statement: a semicolon, or nothing in front of a
	/// closing bracket, at the end of the source, and after a block whose
	/// closing brace ends its line.
	mutating func finishStatement() throws {
		if lexer.position == statementEndMark {
			return
		}
		let end = lexer.position
		try lexer.skipWhitespace()
		if lexer.isAtEnd || Parser.isClosingBracket(lexer.peek()) {
			return
		}
		if lexer.peek() == ";" {
			lexer.advance()
			return
		}
		lexer.position = end
		throw try unterminatedStatementError()
	}

	/// Words that would continue a statement as its modifier.
	static let statementModifiers: Set<String> = [
		"if", "unless", "while", "until", "for", "given", "when", "with", "without",
	]

	/// Statement keywords that are not modifiers; meeting one after an
	/// expression means the previous statement lacks its semicolon.
	static let statementOpeners: Set<String> = ["loop", "repeat"]

	/// Chooses the error for text that follows a complete statement without a terminator.
	func unterminatedStatementError() throws -> SyntaxError {
		let end = lexer.position
		var probe = lexer
		let skipped = try probe.skipWhitespace()
		let next = probe.peek()
		// The error points at the end of the statement; what could not be
		// read stands past the space after it.
		let found = probe.position

		let followsBlock = end > 0 && lexer.scalar(at: end - 1) == "}"
		if let word = probe.peekIdentifier(), isKeywordEnd(at: word.end) {
			// A modifier that reaches this point follows a statement that takes none.
			let isModifier = Parser.statementModifiers.contains(word.text) && !followsBlock
			if isModifier || Parser.statementOpeners.contains(word.text) {
				return makeError(.confused(reason: "Missing semicolon"), at: end, detectedAt: found)
			}
		}
		if followsBlock {
			return makeError(
				.confused(reason: "Strange text after block (missing semicolon or comma?)"), at: end, detectedAt: found)
		}
		if lexer.scalar(at: end) == "\\" {
			// A backslash after a term announces something applied to it.
			return makeError(.confused(reason: "Bogus postfix"), at: end)
		}
		let startsTerm = CharacterClass.isOne(next, of: "$@'\"") || CharacterClass.isWord(next)
		let startsBracketedTerm = skipped && CharacterClass.isOne(next, of: "([{«.")
		if skipped && next == "{" {
			// A block where an operator has to stand: most often the
			// word of a statement is missing in front of the expression.
			return makeError(
				.adHoc(
					payload: "Unexpected block in infix position (missing statement control word before the "
						+ "expression? Or did you forget a semi-colon?)"),
				at: end, detectedAt: found)
		}
		if startsTerm || startsBracketedTerm {
			return makeError(.confused(reason: "Two terms in a row"), at: end, detectedAt: found)
		}
		if !skipped {
			return makeError(.confused(reason: "Bogus postfix"), at: end)
		}
		return makeError(.confused(reason: "Confused"), at: end, detectedAt: found)
	}

	/// True when a word that ends at `end` can be a keyword there.
	///
	/// A word directly followed by `(` is a routine call, a word followed by
	/// `=>` is the key of a pair, and a backslash, an apostrophe or a hyphen
	/// continues it into something that is not the keyword.
	func isKeywordEnd(at end: Int) -> Bool {
		let next = lexer.scalar(at: end)
		if CharacterClass.isOne(next, of: "(\\'-") {
			return false
		}
		return !isFollowedByFatArrow(at: end)
	}

	/// The keywords of conditions and loops, at the start of a statement or
	/// after one. Whitespace has to follow them.
	static let spacedKeywords: Set<String> = [
		"if", "unless", "while", "until", "repeat", "for", "given", "when", "with", "without",
	]

	/// True when whitespace or a comment follows the word.
	func isFollowedBySpace(_ word: IdentifierToken) -> Bool {
		let next = lexer.scalar(at: word.end)
		return word.end < lexer.source.count && (CharacterClass.isWhitespace(next) || next == "#")
	}

	/// True when a word of ``spacedKeywords`` is the keyword where it
	/// stands. Without whitespace after it, the word is the keyword only
	/// while the program has declared nothing of that name: once it has,
	/// the word means that declaration.
	func isConditionKeyword(_ word: IdentifierToken) -> Bool {
		guard isKeywordEnd(at: word.end) else {
			return false
		}
		return isFollowedBySpace(word) || environment.classify(Name(word.text)) == .unknown
	}

	/// Like ``isConditionKeyword(_:)``, for the place where the keyword is
	/// about to be acted on: there the keyword without whitespace after it
	/// is an error.
	func requireConditionKeyword(_ word: IdentifierToken) throws -> Bool {
		guard isConditionKeyword(word) else {
			return false
		}
		if !isFollowedBySpace(word) {
			throw makeError(.adHoc(payload: "Whitespace required after keyword '\(word.text)'"), at: word.end)
		}
		return true
	}

	/// True when only space on the same line separates `index` from a `=>`.
	func isFollowedByFatArrow(at index: Int) -> Bool {
		var position = index
		while CharacterClass.isHorizontalWhitespace(lexer.scalar(at: position)) {
			position += 1
		}
		return lexer.scalar(at: position) == "=" && lexer.scalar(at: position + 1) == ">"
	}

	// MARK: Statements

	/// Statement keywords that are read as a routine call when a parenthesis
	/// follows them directly.
	static let conditionKeywords: Set<String> = ["if", "unless", "while", "until", "for", "when", "given"]

	/// Parses a statement with the labels in front of it; the cursor is on its first character.
	mutating func parseStatement() throws -> Statement {
		try refuseDeepNesting()
		let start = lexer.position
		var labels: [StatementLabel] = []
		while let label = try parseLabel() {
			labels.append(label)
		}
		var statement = try parseUnlabeledStatement()
		if !labels.isEmpty {
			statement.labels = labels
			statement.range = SourceRange(start, statement.range.upperBound)
		}
		return statement
	}

	/// Parses a label and the space after it, if a label stands at the cursor.
	///
	/// A label is a word directly followed by a colon and whitespace; at
	/// the start of a statement nothing else looks like that. It is
	/// declared at once: the statement it stands in front of names it.
	mutating func parseLabel() throws -> StatementLabel? {
		let start = lexer.position
		guard let word = lexer.peekIdentifier(), lexer.scalar(at: word.end) == ":",
			CharacterClass.isWhitespace(lexer.scalar(at: word.end + 1))
		else {
			return nil
		}
		lexer.position = word.end + 1
		let label = StatementLabel(
			name: word.text, nameRange: SourceRange(start, word.end), range: SourceRange(start, word.end + 1))
		try declare(.label(label))
		try lexer.skipWhitespace()
		return label
	}

	/// Parses a statement without its labels; the cursor is where it starts.
	///
	/// The function is on the stack through every nested statement, so
	/// it only tells the forms apart: braces, a keyword, an expression.
	/// Each is read by a function of its own that is never inlined; they
	/// are `mutating` also where they change nothing, so that no copy of
	/// the parser is made for them.
	mutating func parseUnlabeledStatement() throws -> Statement {
		let start = lexer.position
		let next = lexer.peek()
		if next == "{", let braces = try parseBraceStatement() {
			return braces
		}
		if CharacterClass.isIdentifierStart(next), let keyword = try parseKeywordStatement(start: start) {
			return keyword
		}
		let expression = try parseExpression()
		return try parseExpressionModifiers(after: expression)
	}

	/// Reads the modifiers after an expression that is a statement.
	@inline(never)
	mutating func parseExpressionModifiers(after expression: Expr) throws -> Statement {
		return try parseStatementModifiers(after: Statement(kind: .expression(expression), range: expression.range))
	}

	/// Parses braces at the start of a statement: a block that runs
	/// where it stands, unless they compose a hash or the statement goes
	/// on; then they are the first term of an expression. The cursor is
	/// on the opening brace.
	/// - Returns: The statement, or nil (with the cursor unmoved) for
	///   `{*}`, which is a term of its own and no block that holds a star.
	@inline(never)
	mutating func parseBraceStatement() throws -> Statement? {
		if lexer.matches("{*}") {
			return nil
		}
		// The block may turn out to be the first term of an expression,
		// which then takes what was counted so far as the height of that
		// term: so only the block is counted here.
		let outerHeight = nestedHeight
		nestedHeight = 0
		defer {
			nestedHeight = max(outerHeight, nestedHeight)
		}
		let (block, facts) = try parseBlockWithFacts()
		let continues = try blockContinuesAsExpression()
		if !continues && !bracesAreValues && !composesHash(block, facts: facts) {
			return try parseStatementModifiers(after: Statement(kind: .block(block), range: block.range))
		}
		var expression = blockValue(block, facts: facts)
		if continues {
			expression = try parseExpression(leading: TermResult(expression: expression))
		}
		return try parseStatementModifiers(
			after: Statement(kind: .expression(expression), range: expression.range))
	}

	/// Parses a statement that starts with a keyword: a loop, a
	/// condition, `use`, a handler and the like. The cursor is on a word
	/// at `start`.
	/// - Returns: The statement, or nil (with the cursor unmoved) when
	///   the word is no such keyword here and starts an expression.
	@inline(never)
	mutating func parseKeywordStatement(start: Int) throws -> Statement? {
		// A word that only looks like the keyword of a condition or a loop
		// is left for the expression parser.
		var keyword: IdentifierToken? = nil
		if let word = lexer.peekIdentifier(), isKeywordEnd(at: word.end) {
			if try !Parser.spacedKeywords.contains(word.text) || requireConditionKeyword(word) {
				keyword = word
			}
		}
		if let word = keyword {
			switch word.text {
			case "while", "until":
				lexer.position = word.end
				return try parseWhileLoop(keyword: word.text == "while" ? .while : .until, start: start)
			case "repeat":
				lexer.position = word.end
				return try parseRepeatLoop(start: start)
			case "for":
				lexer.position = word.end
				return try parseForLoop(start: start)
			case "foreach":
				// The loop over a list has one keyword only.
				if environment.classify(Name(word.text)) == .unknown {
					throw makeError(.obsolete(old: "'foreach'", replacement: "'for'", when: "in Raku"), at: word.end)
				}
			case "loop":
				// A program that declares the word means its own symbol by it.
				if environment.classify(Name(word.text)) == .unknown {
					lexer.position = word.end
					return try parseLoop(start: start)
				}
			case "use", "need", "import", "no":
				if let keyword = UseKeyword(rawValue: word.text) {
					lexer.position = word.end
					return try parseUse(keyword: keyword, start: start)
				}
			case "require":
				// A program that declares the word means its own symbol by
				// it; a form that is not read is left for the expression
				// parser, which reports it.
				if environment.classify(Name(word.text)) == .unknown,
					let required = try parseRequire(start: start, keywordEnd: word.end)
				{
					return try parseStatementModifiers(after: required)
				}
			case "unit":
				lexer.position = word.end
				return try parseUnit(start: start)
			case "CATCH", "CONTROL":
				lexer.position = word.end
				return try parseHandler(kind: word.text == "CATCH" ? .catch : .control, start: start)
			case "when":
				lexer.position = word.end
				return try parseWhen(start: start)
			case "default":
				lexer.position = word.end
				return try parseDefault(start: start)
			case "given":
				lexer.position = word.end
				return try parseGiven(start: start)
			case "with", "without":
				lexer.position = word.end
				return try parseConditional(keyword: word.text, start: start)
			default:
				break
			}
		}
		if let word = lexer.peekIdentifier(), Parser.conditionKeywords.contains(word.text) {
			if lexer.scalar(at: word.end) == "(" {
				if environment.classify(Name(word.text)) == .routine {
					// The program has a routine of that name: the call is meant.
					return nil
				}
				return try parseKeywordCalledLikeRoutine(word)
			}
			if keyword != nil && (word.text == "if" || word.text == "unless") {
				lexer.position = word.end
				return try parseConditional(keyword: word.text, start: start)
			}
		}
		return nil
	}

	/// Parses the keyword of a condition with a parenthesis directly
	/// after it: read as a routine call, which is never what was meant.
	/// The cursor is on the word.
	@inline(never)
	mutating func parseKeywordCalledLikeRoutine(_ word: IdentifierToken) throws -> Statement {
		let sorrow = makeError(.keywordAsFunction(word: word.text, needParens: false), at: word.end)
		sorrows.append(sorrow)
		let expression = try parseExpression()
		var probe = lexer
		try probe.skipWhitespace()
		if probe.peek() == "{" {
			throw makeError(
				.adHoc(payload: "Unexpected block in infix position (two terms in a row)"), at: lexer.position)
		}
		return Statement(kind: .expression(expression), range: expression.range)
	}

	// MARK: Statement modifiers

	/// A modifier keyword found after a statement.
	struct ModifierKeyword {
		var word: IdentifierToken
		var start: Int
	}

	/// The modifier keyword that follows the cursor, if any; nothing is consumed.
	func peekStatementModifier() throws -> ModifierKeyword? {
		if lexer.position == statementEndMark {
			return nil
		}
		var probe = lexer
		try probe.skipWhitespace()
		guard let word = probe.peekIdentifier(), Parser.statementModifiers.contains(word.text),
			try requireConditionKeyword(word)
		else {
			return nil
		}
		return ModifierKeyword(word: word, start: probe.position)
	}

	/// Parses a modifier whose keyword has been found.
	mutating func parseStatementModifier(_ found: ModifierKeyword) throws -> StatementModifier {
		guard let keyword = StatementModifierKeyword(rawValue: found.word.text) else {
			throw notYetImplemented("The statement modifier '\(found.word.text)'", at: found.start)
		}
		lexer.position = found.word.end
		var expression = try parseExpression()
		if keyword == .if || keyword == .unless || keyword == .while || keyword == .until {
			expression = Parser.matchedForTruth(expression)
		}
		if keyword == .when {
			// The expression is matched against the topic, which the
			// modifier uses without naming it.
			scopeFacts[scopeFacts.count - 1].usesTopic = true
			_ = environment.isDeclared(
				Variable(sigil: .scalar, name: "_", range: SourceRange(found.start, found.word.end)))
		}
		return StatementModifier(
			keyword: keyword, expression: expression, keywordRange: SourceRange(found.start, found.word.end))
	}

	/// Parses the modifiers after a statement, if there are any.
	///
	/// A statement takes one modifier, or a condition followed by a loop.
	/// Any other chain reads like two statements without a semicolon between them.
	mutating func parseStatementModifiers(after statement: Statement) throws -> Statement {
		guard let first = try peekStatementModifier() else {
			return statement
		}
		var condition: StatementModifier? = nil
		var loop: StatementModifier? = nil
		let modifier = try parseStatementModifier(first)
		if modifier.keyword.isLoop {
			loop = modifier
		} else {
			condition = modifier
			if let next = try peekStatementModifier(),
				let keyword = StatementModifierKeyword(rawValue: next.word.text), keyword.isLoop
			{
				loop = try parseStatementModifier(next)
			}
		}
		if let extra = try peekStatementModifier() {
			if StatementModifierKeyword(rawValue: extra.word.text) == nil {
				throw notYetImplemented("The statement modifier '\(extra.word.text)'", at: extra.start)
			}
			throw makeError(.confused(reason: "Missing semicolon"), at: extra.start)
		}
		if let loop, case .expression(let expression) = statement.kind,
			case .statementPrefix(let prefix) = expression.kind, prefix.keyword == .do
		{
			// A `do` block runs once; the loop that tests after its body
			// has a keyword of its own.
			throw makeError(
				.obsolete(
					old: "do...\(loop.keyword.rawValue)", replacement: "repeat...while or repeat...until",
					when: "in Raku"),
				at: lexer.position)
		}
		var body = statement
		let runsBlock = (condition?.keyword.runsBlockBody ?? false) || (loop?.keyword.runsBlockBody ?? false)
		if runsBlock, case .expression(let expression) = statement.kind, case .block(let block) = expression.kind {
			// Braces alone in front of a modifier are run each time, also
			// between parentheses, where braces are otherwise a value.
			body = Statement(kind: .block(block), range: statement.range)
		}
		let modified = ModifiedStatement(body: body, condition: condition, loop: loop)
		return Statement(kind: .modified(modified), range: SourceRange(statement.range.lowerBound, lexer.position))
	}

	// MARK: Loops

	/// Parses a `while` or `until` loop; the cursor is just past the keyword.
	mutating func parseWhileLoop(keyword: LoopKeyword, start: Int) throws -> Statement {
		let condition = Parser.matchedForTruth(try parseExpression())
		let block = try parsePointyBlock()
		let loop = WhileLoop(
			keyword: keyword, condition: condition, testsAfterBody: false, signature: block.signature, body: block.body)
		return Statement(kind: .whileLoop(loop), range: SourceRange(start, lexer.position))
	}

	/// Parses a `repeat` loop; the cursor is just past the keyword.
	///
	/// The condition stands in front of the body or after it; either way the
	/// body runs once before the condition is tested.
	mutating func parseRepeatLoop(start: Int) throws -> Statement {
		try lexer.skipWhitespace()
		if let word = lexer.peekIdentifier(), let keyword = LoopKeyword(rawValue: word.text), isKeywordEnd(at: word.end) {
			lexer.position = word.end
			let condition = Parser.matchedForTruth(try parseExpression())
			let block = try parsePointyBlock()
			let loop = WhileLoop(
				keyword: keyword, condition: condition, testsAfterBody: true, signature: block.signature,
				body: block.body)
			return Statement(kind: .whileLoop(loop), range: SourceRange(start, lexer.position))
		}

		let block = try parsePointyBlock(afterExpression: false)
		let afterBody = lexer.position
		// The keyword may stand on the line after the closing brace.
		try lexer.skipWhitespace()
		guard let word = lexer.peekIdentifier(), let keyword = LoopKeyword(rawValue: word.text),
			isKeywordEnd(at: word.end)
		else {
			throw makeError(.missing(what: "\"while\" or \"until\""), at: afterBody)
		}
		lexer.position = word.end
		let condition = Parser.matchedForTruth(try parseExpression())
		var probe = lexer
		try probe.skipWhitespace()
		if probe.matches("->") || probe.matches("<->") {
			// The parameters of this form belong in front of the body.
			throw makeError(
				.adHoc(
					payload: "Unexpected block in infix position (missing statement control word before the "
						+ "expression? Or did you forget a semi-colon?)"),
				at: lexer.position)
		}
		let loop = WhileLoop(
			keyword: keyword, condition: condition, testsAfterBody: true, signature: block.signature, body: block.body)
		return Statement(kind: .whileLoop(loop), range: SourceRange(start, lexer.position))
	}

	/// Parses a `for` loop; the cursor is just past the keyword.
	mutating func parseForLoop(start: Int) throws -> Statement {
		var probe = lexer
		try probe.skipWhitespace()
		if probe.peek() == "(" && countedLoopFollows(at: probe.position) {
			throw makeError(
				.obsolete(old: "C-style \"for (;;)\" loop", replacement: "\"loop (;;)\"", when: "in Raku"),
				at: probe.position)
		}
		let source = try parseExpression()
		let block = try parsePointyBlock()
		let loop = ForLoop(source: source, signature: block.signature, body: block.body)
		return Statement(kind: .forLoop(loop), range: SourceRange(start, lexer.position))
	}

	/// True when the parentheses that open at `open` hold two semicolons of
	/// their own: the three expressions of a counted loop.
	///
	/// Only brackets and quotes are followed, which is enough to tell the
	/// head of such a loop from a list in parentheses; nothing is parsed,
	/// so nothing gets declared.
	func countedLoopFollows(at open: Int) -> Bool {
		var depth = 0
		var semicolons = 0
		var index = open
		while index < lexer.source.count {
			let scalar = lexer.scalar(at: index)
			switch scalar {
			case "(", "[", "{":
				depth += 1
			case ")", "]", "}":
				depth -= 1
				if depth == 0 {
					return semicolons == 2
				}
			case ";":
				if depth == 1 {
					semicolons += 1
				}
			case "'", "\"":
				// A quoted text may hold any of the characters counted here.
				index += 1
				while index < lexer.source.count && lexer.scalar(at: index) != scalar {
					if lexer.scalar(at: index) == "\\" {
						index += 1
					}
					index += 1
				}
			default:
				break
			}
			index += 1
		}
		return false
	}

	/// Parses a `loop` statement; the cursor is just past the keyword.
	///
	/// The expressions in the parentheses are parsed in the scope the
	/// statement stands in: what they declare outlives the loop.
	mutating func parseLoop(start: Int) throws -> Statement {
		let keywordRange = SourceRange(start, lexer.position)
		try lexer.skipWhitespace()
		var parts: [Expr?] = []
		if lexer.peek() == "(" {
			lexer.advance()
			let outerStopper = expressionStopper
			expressionStopper = nil
			var partEnd = lexer.position
			while true {
				try lexer.skipWhitespace()
				if lexer.isAtEnd || lexer.peek() == ";" || lexer.peek() == ")" {
					parts.append(nil)
				} else {
					parts.append(try parseExpression())
					partEnd = lexer.position
					try lexer.skipWhitespace()
				}
				guard lexer.peek() == ";" && parts.count < 3 else {
					break
				}
				lexer.advance()
				partEnd = lexer.position
			}
			expressionStopper = outerStopper
			let expected = "loop spec (expected 3 semicolon-separated expressions"
			if lexer.peek() == ";" {
				throw makeError(.malformed(what: expected + " but got more)"), at: partEnd)
			}
			guard lexer.peek() == ")" else {
				throw makeError(.malformed(what: "loop spec"), at: partEnd)
			}
			if parts.count != 3 {
				// Empty parentheses hold no expression to count.
				let isEmpty = parts.count == 1 && parts[0] == nil
				let found = isEmpty ? "" : " but got \(parts.count)"
				throw makeError(.malformed(what: expected + found + ")"), at: partEnd)
			}
			lexer.advance()
		}
		let headEnd = lexer.position
		try lexer.skipWhitespace()
		guard lexer.peek() == "{" else {
			// The body takes no parameters, so an arrow is no start of it.
			throw makeError(.missing(what: "block"), at: headEnd)
		}
		let body = try parseBlock()
		let loop = CountedLoop(
			initializer: parts.count == 3 ? parts[0] : nil, condition: parts.count == 3 ? parts[1] : nil,
			step: parts.count == 3 ? parts[2] : nil, body: body, keywordRange: keywordRange)
		return Statement(kind: .loop(loop), range: SourceRange(start, lexer.position))
	}

	/// The block of a statement keyword with the parameters written in front of it.
	struct PointyBlock {
		var signature: Signature?
		var body: Block
	}

	/// Parses the block a statement keyword requires, with the parameters an
	/// arrow may put in front of it: `{ … }` or `-> $a, $b { … }`.
	///
	/// The parameters are declared in the scope of the block.
	/// - Parameter afterExpression: An expression stands directly in front
	///   of the cursor (the condition of the statement, what a loop goes
	///   through), not a keyword.
	mutating func parsePointyBlock(afterExpression: Bool = true) throws -> PointyBlock {
		// On the stack while the body is parsed, so it keeps one
		// reference to the parameters; they are read by a function of
		// their own.
		guard let head = try parsePointyHead(afterExpression: afterExpression) else {
			return PointyBlock(signature: nil, body: try parseBlock())
		}
		let body = try parseBraces(scope: head.value.scope)
		closeScope()
		return PointyBlock(signature: head.value.signature, body: body)
	}

	/// What stands in front of the body of a block with an arrow.
	struct PointyHead {
		/// The scope of the parameters and the body, which is open.
		var scope: ScopeID
		var signature: Signature
	}

	/// Parses the arrow and the parameters in front of a block; the
	/// cursor is just past what the block follows and ends up on the
	/// opening brace.
	/// - Returns: The parameters, with the scope of the block open, or
	///   nil for a block without an arrow.
	@inline(never)
	mutating func parsePointyHead(afterExpression: Bool) throws -> Boxed<PointyHead>? {
		let end = lexer.position
		try lexer.skipWhitespace()
		// `<->` is the arrow of a block that may write to what it is given.
		let isReadWrite = lexer.matches("<->")
		guard isReadWrite || lexer.matches("->") else {
			guard lexer.peek() == "{" else {
				if afterExpression && end > 0 && lexer.scalar(at: end - 1) == "}" {
					// The expression ends in braces: it took the block
					// that was meant for the statement, as in `for 1.. { }`.
					let message = "Expression needs parens to avoid gobbling block"
					sorrows.append(
						makeError(.custom(typeName: "X::Syntax::BlockGobbled", fields: [], message: message), at: end))
					throw makeError(.missing(what: "block (apparently claimed by expression)"), at: end)
				}
				throw makeError(.missing(what: "block"), at: end)
			}
			return nil
		}
		if afterExpression && !isReadWrite && lexer.position == end {
			// An arrow glued to the expression is no start of a block.
			throw makeError(
				.obsolete(
					old: "-> as postfix",
					replacement: "either . to call a method, or whitespace to delimit a pointy block",
					when: "in Raku"),
				at: end + 2)
		}
		lexer.advance(isReadWrite ? 3 : 2)
		let scope = openScope(.block)
		scopeFacts[scopeFacts.count - 1].hasSignature = true
		try lexer.skipWhitespace()
		let signatureStart = lexer.position
		var signatureEnd = signatureStart
		var parameters: [Parameter] = []
		var zone = ParameterZone.required
		var returns: ReturnSpecification? = nil
		var multiInvocantCount: Int? = nil
		while lexer.peek() != "{" {
			if lexer.isAtEnd {
				throw makeError(.missing(what: "block"), at: signatureEnd)
			}
			if lexer.peek() == "-" && lexer.matches("-->") {
				// What the block gives back ends the parameters.
				let specification = try parseReturnSpecification(closing: "{")
				signatureEnd = specification.end
				returns = specification
				break
			}
			if lexer.peek() == ";" {
				try parseParameterSemicolons(after: parameters.count, into: &multiInvocantCount)
				signatureEnd = lexer.position
				try lexer.skipWhitespace()
				continue
			}
			let parsed = try parseParameter()
			var parameter = parsed.0
			let hasInvocantMarker = parsed.1
			if isReadWrite && parameter.traits.isEmpty && !parameter.isOptional,
				let variable = parameter.variable, variable.sigil == .scalar
			{
				// The arrow says for every parameter what `is rw` says for
				// one. An array or a hash is writable as it is, and a
				// parameter that may be left out has no container to get.
				parameter.traits = [.rw]
			}
			try checkOrder(of: parameter, zone: &zone, after: parameters)
			parameters.append(parameter)
			signatureEnd = lexer.position
			if hasInvocantMarker {
				// Only a method has an object to receive.
				throw makeError(invocantNotAllowed, at: signatureEnd)
			}
			try lexer.skipWhitespace()
			if lexer.peek() == "," {
				lexer.advance()
				try lexer.skipWhitespace()
			} else if lexer.peek() != "{" && lexer.peek() != ";" && !lexer.matches("-->") {
				throw makeError(.missing(what: "block"), at: signatureEnd)
			}
		}
		var signature = Signature(
			parameters: parameters, returnType: returns?.type, range: SourceRange(signatureStart, signatureEnd))
		if let value = returns?.value {
			signature.returnValue = value
			noteReturnValue(value)
		}
		if let multiInvocantCount {
			signature.multiInvocantCount = multiInvocantCount
		}
		return Boxed(PointyHead(scope: scope, signature: signature))
	}

	// MARK: Handlers, when and default

	/// Requires whitespace after a keyword that takes a block or an
	/// expression; the cursor is just past the keyword.
	func requireWhitespace(afterKeyword keyword: String) throws {
		if !CharacterClass.isWhitespace(lexer.peek()) {
			throw makeError(.adHoc(payload: "Whitespace required after keyword '\(keyword)'"), at: lexer.position)
		}
	}

	/// Parses a `CATCH` or `CONTROL` block; the cursor is just past the keyword.
	///
	/// The block belongs to the innermost open scope, which may have one
	/// handler of each kind.
	mutating func parseHandler(kind: HandlerKind, start: Int) throws -> Statement {
		let keywordEnd = lexer.position
		try requireWhitespace(afterKeyword: kind.rawValue)
		try lexer.skipWhitespace()
		guard lexer.peek() == "{" else {
			throw makeError(.missing(what: "block"), at: keywordEnd)
		}
		if let first = scopeFacts[scopeFacts.count - 1].handlers[kind] {
			throw makeError(
				.custom(
					typeName: "X::Phaser::Multiple",
					fields: [SyntaxError.Field("block", .string(kind.rawValue))],
					message: "Only one \(kind.rawValue) block is allowed"),
				at: first)
		}
		scopeFacts[scopeFacts.count - 1].handlers[kind] = start
		let scope = openScope(.handler)
		let body = try parseBraces(scope: scope)
		closeScope()
		let handler = HandlerBlock(kind: kind, body: body, keywordRange: SourceRange(start, keywordEnd))
		return Statement(kind: .handler(handler), range: SourceRange(start, lexer.position))
	}

	/// Parses a `when` statement; the cursor is just past the keyword.
	mutating func parseWhen(start: Int) throws -> Statement {
		let keywordRange = SourceRange(start, lexer.position)
		try requireWhitespace(afterKeyword: "when")
		let condition = try parseExpression()
		let block = try parsePointyBlock()
		if let signature = block.signature {
			throw notYetImplemented("Parameters of a when block", at: signature.range.lowerBound)
		}
		// The condition is matched against the topic, which the statement
		// uses without naming it.
		scopeFacts[scopeFacts.count - 1].usesTopic = true
		_ = environment.isDeclared(Variable(sigil: .scalar, name: "_", range: keywordRange))
		let statement = WhenStatement(condition: condition, body: block.body, keywordRange: keywordRange)
		return Statement(kind: .when(statement), range: SourceRange(start, lexer.position))
	}

	/// Parses a `default` statement; the cursor is just past the keyword.
	mutating func parseDefault(start: Int) throws -> Statement {
		let keywordEnd = lexer.position
		try requireWhitespace(afterKeyword: "default")
		try lexer.skipWhitespace()
		guard lexer.peek() == "{" else {
			throw makeError(.missing(what: "block"), at: keywordEnd)
		}
		if scopeFacts[scopeFacts.count - 1].kind == .handler {
			// What a handler falls back on is run by the handler itself.
			nextBlockTakesNoPlaceholders = true
		}
		let body = try parseBlock()
		let statement = WhenStatement(condition: nil, body: body, keywordRange: SourceRange(start, keywordEnd))
		return Statement(kind: .when(statement), range: SourceRange(start, lexer.position))
	}

	/// Parses a `given` statement; the cursor is just past the keyword.
	mutating func parseGiven(start: Int) throws -> Statement {
		let keywordRange = SourceRange(start, lexer.position)
		try requireWhitespace(afterKeyword: "given")
		let topic = try parseExpression()
		let block = try parsePointyBlock()
		let statement = GivenStatement(
			topic: topic, signature: block.signature, body: block.body, keywordRange: keywordRange)
		return Statement(kind: .given(statement), range: SourceRange(start, lexer.position))
	}

	// MARK: Use

	/// Parses a `use`, `need`, `import` or `no` statement; the cursor is
	/// just past the keyword.
	///
	/// The environment is told at once: what a module brings into scope
	/// changes how the text after the statement is read.
	mutating func parseUse(keyword: UseKeyword, start: Int) throws -> Statement {
		let keywordEnd = lexer.position
		try lexer.skipWhitespace()
		let targetStart = lexer.position
		let target: UseTarget
		var targetEnd = targetStart
		var adverbs: [PairLiteral] = []
		if keyword == .use && lexer.peek() == "v" && CharacterClass.isDigit(lexer.peek(1)) {
			lexer.advance()
			let versionStart = lexer.position
			while CharacterClass.isWord(lexer.peek()) || CharacterClass.isOne(lexer.peek(), of: ".*+") {
				lexer.advance()
			}
			target = .version(lexer.source.text(in: versionStart..<lexer.position))
			targetEnd = lexer.position
		} else if let (name, end) = peekQualifiedName() {
			lexer.position = end
			targetEnd = end
			target = .module(name)
			adverbs = try parseNameAdverbs()
		} else {
			throw makeError(.malformed(what: keyword.rawValue), at: keywordEnd)
		}
		var statement = UseStatement(
			keyword: keyword, target: target, targetRange: SourceRange(targetStart, targetEnd), adverbs: adverbs)

		var probe = lexer
		try probe.skipWhitespace()
		let endsThere = probe.isAtEnd || probe.peek() == ";" || Parser.isClosingBracket(probe.peek())
		switch target {
		case .version:
			if !endsThere {
				throw notYetImplemented("Arguments after a language version", at: probe.position)
			}
		case .module(let name):
			let isLibrary = name.text == "lib"
			if isLibrary && keyword == .use && endsThere {
				// The directories to look for modules in follow the name.
				throw makeError(
					.custom(
						typeName: "X::LibNone", fields: [],
						message: "Must specify at least one repository.  Did you mean 'use lib \"lib\"' ?"),
					at: lexer.position)
			}
			if endsThere {
				break
			}
			if keyword == .need {
				// Only names of modules follow `need`.
				if probe.peek() == "," {
					throw notYetImplemented("Several modules in one need statement", at: probe.position)
				}
				throw makeError(.confused(reason: "Confused"), at: probe.position)
			}
			let expression = try parseExpression()
			if isLibrary {
				statement.arguments = expression
			} else {
				let (tags, arguments) = splitModuleArguments(expression)
				statement.tags = tags
				statement.arguments = arguments
			}
		}
		try environment.use(statement)
		if keyword == .use || keyword == .import {
			// What the module exports as operators is part of the
			// grammar from here to the end of the block.
			adoptOperators(environment.importedOperators(by: statement))
			adoptDeclarators(environment.importedDeclarators(by: statement))
			if environment.traitModifiersAreVisible() {
				declaresTraitModifiers = true
			}
		}
		if case .module(let name) = target, name.parts == ["fatal"], keyword == .use || keyword == .no {
			worriesAreFatal = keyword == .use
		}
		if case .module(let name) = target, name.parts == ["MONKEY-TYPING"] || name.parts == ["MONKEY"],
			keyword == .use || keyword == .no
		{
			allowsMonkeyTyping = keyword == .use
		}
		if case .module(let name) = target, name.parts == ["strict"], keyword == .use || keyword == .no {
			allowsUndeclaredVariables = keyword == .no
		}
		if case .module(let name) = target, name.parts == ["dynamic-scope"], keyword == .use || keyword == .no {
			dynamicScope = try dynamicScopeSetting(of: statement, isUse: keyword == .use)
		}
		return Statement(kind: .use(statement), range: SourceRange(start, lexer.position))
	}

	/// What a `use dynamic-scope` or `no dynamic-scope` statement makes
	/// of the variables declared after it: all of them without a list,
	/// those of the list with one. The list is quoted words or texts,
	/// each a variable with its sigil.
	@inline(never)
	func dynamicScopeSetting(of statement: UseStatement, isUse: Bool) throws -> DynamicScope {
		guard isUse else {
			return .none
		}
		guard let arguments = statement.arguments else {
			return .all
		}
		if let text = Parser.writtenText(of: arguments) {
			return .named(Set(Parser.words(of: text)))
		}
		throw notYetImplemented("Lists of variables after 'use dynamic-scope' in this form", at: arguments.range.lowerBound)
	}

	/// Tells the tags in the list after the name of a module from the
	/// other values: a tag is a colon and a word with nothing after it.
	/// - Returns: The tags, and the list without them; nil when nothing is left.
	func splitModuleArguments(_ expression: Expr) -> (tags: [ModuleTag], arguments: Expr?) {
		var members = [expression]
		var comma: OperatorReference? = nil
		if case .listInfix(let reference, let listed) = expression.kind, reference.canonicalSymbol == "," {
			members = listed
			comma = reference
		}
		var tags: [ModuleTag] = []
		var others: [Expr] = []
		for member in members {
			// `:tag` has the value true, covering the very text of its key;
			// `:tag(1)` and `:!tag` are values like any other.
			if case .pair(let pair) = member.kind, case .termName(let value) = pair.value.kind, value.text == "True",
				pair.value.range == pair.keyRange
			{
				tags.append(ModuleTag(name: pair.key, range: pair.keyRange))
			} else {
				others.append(member)
			}
		}
		guard !tags.isEmpty else {
			return ([], expression)
		}
		guard let first = others.first, let last = others.last else {
			return (tags, nil)
		}
		guard others.count > 1, let comma else {
			return (tags, first)
		}
		let range = SourceRange(first.range.lowerBound, last.range.upperBound)
		return (tags, Expr(kind: .listInfix(comma, others), range: range))
	}

	/// Parses the adverbs written directly after the name of a module or a
	/// package, as in `M:ver<1.0>:auth<me>`; the cursor is just past the
	/// name. Each is a colon, a word and a value in brackets; anything else
	/// is left where it stands.
	mutating func parseNameAdverbs() throws -> [PairLiteral] {
		var adverbs: [PairLiteral] = []
		while lexer.peek() == ":", let wordEnd = lexer.identifierEnd(from: lexer.position + 1),
			CharacterClass.isOne(lexer.scalar(at: wordEnd), of: "<(")
		{
			adverbs.append(try parseColonPair())
		}
		return adverbs
	}

	// MARK: Unit declarations

	/// Parses `unit module Name;`; the cursor is just past `unit`.
	///
	/// The statement does not open a scope: the environment is told that
	/// the outermost scope belongs to the package from here on.
	mutating func parseUnit(start: Int) throws -> Statement {
		let unitEnd = lexer.position
		try lexer.skipWhitespace()
		guard let word = lexer.peekIdentifier(), isKeywordEnd(at: word.end) else {
			throw makeError(.malformed(what: "unit"), at: unitEnd)
		}
		guard let keyword = PackageKeyword(rawValue: word.text) else {
			if ["sub", "multi", "proto"].contains(word.text) {
				// `unit sub MAIN(…);`: the routine is declared the way it
				// is without `unit`; a semicolon in place of its body
				// gives it the rest of the file.
				let expression = try parseExpression()
				return Statement(kind: .expression(expression), range: SourceRange(start, lexer.position))
			}
			let added = addedDeclarator(word)
			if ["class", "role", "grammar"].contains(word.text) || added != nil {
				// `unit class Name;`: the type is declared the way it is
				// without `unit`; a semicolon in place of its body gives
				// it the rest of the file.
				lexer.position = word.end
				let declared: TermResult
				if word.text == "role" {
					declared = try parseRoleDeclaration(start: start, scope: nil, isUnit: true)
				} else {
					declared = try parseClassDeclaration(
						start: start, scope: nil, isGrammar: word.text == "grammar", isUnit: true, declarator: added)
				}
				return Statement(kind: .expression(declared.expression), range: SourceRange(start, lexer.position))
			}
			throw makeError(.malformed(what: "unit"), at: unitEnd)
		}
		if let blockForm = try parseUnitPackageBlock(keyword, keywordEnd: word.end, start: start) {
			return blockForm
		}
		lexer.position = word.end
		if !CharacterClass.isWhitespace(lexer.peek()) {
			throw makeError(.adHoc(payload: "Whitespace required after keyword '\(word.text)'"), at: lexer.position)
		}
		try lexer.skipWhitespace()
		let nameStart = lexer.position
		guard let (name, nameEnd) = peekQualifiedName() else {
			throw makeError(.malformed(what: word.text), at: word.end)
		}
		try refusePseudoPackage(in: name, as: .package, at: nameEnd)
		lexer.position = nameEnd
		let adverbs = try parseTypeNameAdverbs()
		var afterName = lexer.position
		try lexer.skipWhitespace()
		var export: ExportTrait? = nil
		while let trait = lexer.peekIdentifier(), Parser.traitKeywords.contains(trait.text), isKeywordEnd(at: trait.end) {
			// `is export` alone among the traits is read here.
			guard trait.text == "is", let exported = try parsePackageExport(adding: export) else {
				throw notYetImplemented("Traits on packages", at: lexer.position)
			}
			export = exported
			afterName = lexer.position
			try lexer.skipWhitespace()
		}
		guard lexer.isAtEnd || lexer.peek() == ";" else {
			throw makeError(.malformed(what: word.text), at: afterName)
		}
		lexer.position = afterName

		try checkUnitDeclaration(
			of: word.text, inSubscope: scopeFacts.count > 1, hadPackage: hasDeclaredPackage, at: afterName)
		hasDeclaredPackage = true
		let nameRange = SourceRange(nameStart, nameEnd)
		try declare(.unitPackage(PackageSymbol(keyword: keyword, name: name, nameRange: nameRange)))
		unitPackageKeyword = keyword
		var declaration = UnitDeclaration(keyword: keyword, name: name, nameRange: nameRange, adverbs: adverbs)
		if let export {
			declaration.export = export
		}
		return Statement(kind: .unit(declaration), range: SourceRange(start, lexer.position))
	}

	/// Parses a package written with `unit` in front and a block all the
	/// same, as in `unit module M { … }`: the word changes nothing then.
	/// The cursor is on the keyword of the package.
	/// - Parameters:
	///   - keywordEnd: The offset just past the keyword.
	///   - start: Where `unit` starts.
	/// - Returns: The statement, or nil (with the cursor unmoved) when no
	///   block follows the name and its adverbs.
	@inline(never)
	mutating func parseUnitPackageBlock(_ keyword: PackageKeyword, keywordEnd: Int, start: Int) throws -> Statement? {
		let keywordStart = lexer.position
		lexer.position = keywordEnd
		try lexer.skipWhitespace()
		let written = peekQualifiedName()
		lexer.position = keywordStart
		guard let (_, nameEnd) = written else {
			return nil
		}
		// Adverbs of the name seldom hold space: what follows the name
		// up to the next space is taken for them, and the block has to
		// open after that.
		var index = nameEnd
		while index < lexer.source.count, !CharacterClass.isWhitespace(lexer.scalar(at: index)),
			!CharacterClass.isOne(lexer.scalar(at: index), of: "{;")
		{
			index += 1
		}
		var probe = lexer
		probe.position = index
		try probe.skipWhitespace()
		guard probe.peek() == "{" else {
			return nil
		}
		lexer.position = keywordEnd
		let declared = try parsePackageDeclaration(keyword: keyword, start: start, scope: nil)
		return Statement(kind: .expression(declared.expression), range: SourceRange(start, lexer.position))
	}

	// MARK: Conditionals

	/// Parses an `if`, `unless`, `with` or `without` statement; the cursor
	/// is just past the keyword.
	///
	/// After `if` and `with`, branches written with `elsif` and `orwith`
	/// follow in any order, and `else` ends them. `unless` and `without`
	/// take no other branch.
	mutating func parseConditional(keyword: String, start: Int) throws -> Statement {
		let isUnless = keyword == "unless"
		let isWithout = keyword == "without"
		var branches: [ConditionalBranch] = []
		var elseBlock: Block? = nil
		var elseSignature: Signature? = nil
		var branchKeyword = ConditionalKeyword(rawValue: keyword) ?? .`if`
		var branchStart = start

		while true {
			var condition = try parseExpression()
			if branchKeyword == .if || branchKeyword == .unless || branchKeyword == .elsif {
				// `with` and its kin ask whether the value is defined.
				condition = Parser.matchedForTruth(condition)
			}
			let block = try parsePointyBlock()
			branches.append(
				ConditionalBranch(
					keyword: branchKeyword, condition: condition, signature: block.signature, body: block.body,
					range: SourceRange(branchStart, lexer.position)))

			// `elsif` and `else` may follow on a later line; when neither
			// does, the statement ends right after the block.
			let afterBlock = lexer.position
			try lexer.skipWhitespace()
			guard let word = lexer.peekIdentifier(), ["elsif", "else", "elif", "orwith"].contains(word.text) else {
				lexer.position = afterBlock
				break
			}
			if word.text == "elif" || word.text == "orwith" {
				// As a name of the program's own these words continue nothing.
				if !isKeywordEnd(at: word.end) {
					lexer.position = afterBlock
					break
				}
				if word.text == "elif" {
					throw makeError(.malformedElsif(what: "elif"), at: word.end)
				}
			}
			if isUnless {
				throw makeError(.unlessElse(keyword: word.text), at: word.end)
			}
			if isWithout {
				throw makeError(
					.custom(
						typeName: "X::Syntax::WithoutElse",
						fields: [SyntaxError.Field("keyword", .string(word.text))],
						message: "\"without\" does not take \"\(word.text)\", please rewrite using \"with\""),
					at: word.end)
			}
			if word.text == "elsif" || word.text == "orwith" {
				branchStart = lexer.position
				branchKeyword = word.text == "elsif" ? .elsif : .orwith
				lexer.position = word.end
				continue
			}
			lexer.position = word.end
			var probe = lexer
			try probe.skipWhitespace()
			if let following = probe.peekIdentifier(), following.text == "if" {
				throw makeError(.malformedElsif(what: "else if"), at: following.end)
			}
			let finalBlock = try parsePointyBlock(afterExpression: false)
			elseBlock = finalBlock.body
			elseSignature = finalBlock.signature
			break
		}
		let conditional = Conditional(branches: branches, elseBlock: elseBlock, elseSignature: elseSignature)
		return Statement(kind: .conditional(conditional), range: SourceRange(start, lexer.position))
	}

	/// Parses a block in a scope of its own; the cursor is on its opening brace.
	mutating func parseBlock() throws -> Block {
		return try parseBlockWithFacts().block
	}

	/// Parses a block in a scope of its own and tells what was seen directly
	/// in that scope; the cursor is on the opening brace.
	mutating func parseBlockWithFacts() throws -> (block: Block, facts: ScopeFacts) {
		let scope = openScope(.block)
		if nextBlockTakesNoPlaceholders {
			scopeFacts[scopeFacts.count - 1].refusesPlaceholders = true
			nextBlockTakesNoPlaceholders = false
		}
		let block = try parseBraces(scope: scope)
		let facts = closeScope()
		return (block, facts)
	}

	/// The block that no program may contain.
	static let settingMarker = "{YOU_ARE_HERE}"

	/// Parses the braces of a block and the statements between them; the
	/// cursor is on the opening brace. The scope the statements belong to is
	/// already open and stays open.
	mutating func parseBraces(scope: ScopeID) throws -> Block {
		let start = lexer.position
		if lexer.matches(Parser.settingMarker) {
			// The braces with this one word and no space mark the place
			// where a program is put into the text that defines the language.
			let message = "The use of {YOU_ARE_HERE} outside of a setting is reserved "
				+ "(use whitespace if not a setting, or rename file with .setting extension?)"
			throw makeError(
				.custom(
					typeName: "X::Syntax::Reserved",
					fields: [
						SyntaxError.Field("reserved", .string("use of {YOU_ARE_HERE} outside of a setting")),
						SyntaxError.Field(
							"instead",
							.string(" (use whitespace if not a setting, or rename file with .setting extension?)")),
					],
					message: message),
				at: start + Parser.settingMarker.unicodeScalars.count)
		}
		lexer.advance()
		let outerOperators = operators
		let outerFatal = worriesAreFatal
		let outerMonkeyTyping = allowsMonkeyTyping
		let outerUndeclared = allowsUndeclaredVariables
		let outerDynamicScope = dynamicScope
		let outerDeclarators = packageDeclarators
		let outerStopper = expressionStopper
		expressionStopper = nil
		let outerBraces = bracesAreValues
		bracesAreValues = false
		// A block in an initializer may name the variable being declared:
		// by the time the block runs, the variable is there.
		let outerInitializing = initializingVariables
		initializingVariables = []
		// Blocks that stand beside each other are no levels of one tree.
		let outerHeight = nestedHeight
		nestedHeight = 0
		// Code between braces in the value an attribute starts out with
		// runs later, on an object that is whole: only the value written
		// directly may not call methods on the invocant.
		let outerPartialObject = partialObjectDepth
		partialObjectDepth = 0
		let statements = try parseBlockStatementList()
		partialObjectDepth = outerPartialObject
		nestedHeight += NestingLimit.levelsOfBlock
		try refuseTallTree(nestedHeight)
		nestedHeight = max(outerHeight, nestedHeight)
		initializingVariables = outerInitializing
		bracesAreValues = outerBraces
		expressionStopper = outerStopper
		guard lexer.peek() == "}" else {
			throw makeError(.missing(what: "block"), at: lexer.position)
		}
		lexer.advance()
		operators = outerOperators
		worriesAreFatal = outerFatal
		allowsMonkeyTyping = outerMonkeyTyping
		allowsUndeclaredVariables = outerUndeclared
		dynamicScope = outerDynamicScope
		packageDeclarators = outerDeclarators
		markStatementEnd()
		// The scope of the braces is the innermost open one again: every
		// scope opened between them has been closed. Its placeholders are
		// the parameters of the block, and the phasers met in it are its own.
		let facts = scopeFacts[scopeFacts.count - 1]
		let placeholders = Parser.placeholderParameters(facts.placeholders)
		return Block(
			statements: statements, scope: scope, range: SourceRange(start, lexer.position), placeholders: placeholders,
			phases: facts.phases)
	}

	/// Parses the rest of the file as the body of a routine whose head
	/// ends in a semicolon, as in `sub MAIN($a, $b);`; the cursor is on
	/// the semicolon. The scope of the routine is open and stays open.
	@inline(never)
	mutating func parseUnitBody(scope: ScopeID) throws -> Block {
		let start = lexer.position
		lexer.advance()
		let statements = try parseBlockStatementList()
		guard lexer.isAtEnd else {
			// Nothing opened a bracket that could close here.
			throw makeError(.confused(reason: "Unexpected closing bracket"), at: lexer.position)
		}
		let facts = scopeFacts[scopeFacts.count - 1]
		return Block(
			statements: statements, scope: scope, range: SourceRange(start, lexer.position),
			placeholders: Parser.placeholderParameters(facts.placeholders), phases: facts.phases)
	}

	/// Where a placeholder stands in the signature it is part of:
	/// positional parameters, named ones, then `@_`, then `%_`.
	static func placeholderRank(_ variable: Variable) -> Int {
		switch variable.twigil {
		case .positionalPlaceholder:
			return 0
		case .namedPlaceholder:
			return 1
		default:
			return variable.sigil == .hash ? 3 : 2
		}
	}

	/// Turns the placeholder variables of a scope, given in the order of
	/// their first uses, into the parameters they are, in the order of the
	/// signature. Within one kind the names decide; of two with one name,
	/// the one used first comes first.
	static func placeholderParameters(_ used: [Variable]) -> [Placeholder] {
		let ordered = used.enumerated().sorted { first, second in
			let firstRank = placeholderRank(first.element)
			let secondRank = placeholderRank(second.element)
			if firstRank != secondRank {
				return firstRank < secondRank
			}
			let firstName = Array(first.element.name.unicodeScalars)
			let secondName = Array(second.element.name.unicodeScalars)
			if firstName != secondName {
				return firstName.lexicographicallyPrecedes(secondName)
			}
			return first.offset < second.offset
		}
		return ordered.map { entry in
			let written = entry.element
			let plain = Variable(sigil: written.sigil, name: written.name, range: written.range)
			let parameter: Parameter
			switch written.twigil {
			case .positionalPlaceholder:
				parameter = Parameter(kind: .positional, type: nil, variable: plain, range: written.range)
			case .namedPlaceholder:
				parameter = Parameter(
					kind: .named([written.name]), type: nil, variable: plain, mark: .required, range: written.range)
			default:
				parameter = Parameter(kind: .slurpy(.flattening), type: nil, variable: plain, range: written.range)
			}
			return Placeholder(written: written, parameter: parameter)
		}
	}

	/// Records the cursor as a statement end when nothing but space or a
	/// comment follows the closing brace on its line. An embedded comment
	/// counts as space, so one that stands between the brace and the end
	/// of the line changes nothing.
	mutating func markStatementEnd() {
		var probe = lexer
		probe.skipSpaceAndEmbeddedComments()
		let index = probe.position
		let next = lexer.scalar(at: index)
		let endsLine = index >= lexer.source.count || CharacterClass.isVerticalWhitespace(next)
		let startsLineComment = next == "#" && lexer.scalar(at: index + 1) != "`"
		if endsLine || startsLineComment {
			statementEndMark = lexer.position
		}
	}

	/// True when the text after a block at the start of a statement continues
	/// the block into an expression: a postfix directly after the closing
	/// brace, or an infix operator. The cursor is just past the brace.
	func blockContinuesAsExpression() throws -> Bool {
		if lexer.position == statementEndMark {
			return false
		}
		if CharacterClass.isOne(lexer.peek(), of: ".([{<") {
			return true
		}
		var probe = lexer
		try probe.skipWhitespace()
		return infixOperator(at: probe.position) != nil
	}
}
