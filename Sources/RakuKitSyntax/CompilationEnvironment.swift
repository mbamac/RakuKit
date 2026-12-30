// The interface between the parser and whoever compiles its output.

/// What the parser asks of the compiler while it reads a program.
///
/// Parsing is single-pass: a declaration changes the meaning of the text that
/// follows it, so the parser reports scopes and declarations as it meets them
/// and asks about names before it decides how to read them. The parser does
/// not depend on the runtime; this protocol is its only way out.
///
/// The environment owns the symbol tables. The syntax tree carries names and
/// the identifiers of the scopes the environment opened, nothing else.
///
/// A method that rejects what it is given throws; a ``SyntaxError`` is
/// reported like an error of the parser itself, any other error passes
/// through the parser unchanged.
public protocol CompilationEnvironment: AnyObject {
	/// Opens a lexical scope nested in the current one and makes it current.
	/// - Parameter kind: What opens the scope.
	/// - Returns: An identifier the parser stores in the node that owns the scope.
	func enterScope(_ kind: ScopeKind) -> ScopeID

	/// Closes the current scope and makes its parent current.
	func leaveScope()

	/// Records a declaration in the current scope.
	///
	/// The parser calls this as soon as the declared name has been read,
	/// before an initializer, so that the rest of the statement already sees
	/// the declaration.
	/// - Throws: An error when the declaration is not allowed here.
	func declare(_ declaration: Declaration) throws

	/// Tells whether a variable may be used at this point of the program.
	///
	/// The parser asks for every variable it meets that is looked up
	/// lexically, the special ones included: `$_`, `$/` and `$!` exist
	/// without a declaration, and it is the environment that knows which
	/// scope each of them belongs to.
	///
	/// For two kinds of variables the parser asks only to let the environment
	/// know of the use, and goes on whatever the answer: a dynamic variable
	/// (`$*x`) may be declared by any caller, and a routine named with its
	/// sigil (`&f`) may be declared further down or be a built-in one. A
	/// variable with a package in its name (`$A::b`) is never asked about.
	func isDeclared(_ variable: Variable) -> Bool

	/// Tells what a bare name stands for at this point of the program.
	///
	/// The answer decides how the name is parsed: a type or a value is a term
	/// on its own, anything else is a routine call that takes the expression
	/// after it as arguments.
	func classify(_ name: Name) -> NameKind

	/// Carries out a `use`, `need`, `import` or `no` statement; the keyword
	/// is in the statement.
	///
	/// The parser calls this as soon as the statement has been read, before
	/// it reads on: what a module declares is in effect for the text that
	/// follows. The statement is in the syntax tree as well, at its place.
	/// - Throws: An error when the module or the version is not available.
	func use(_ statement: UseStatement) throws

	/// Takes a `BEGIN` or a `CHECK` construct.
	///
	/// The parser calls this as soon as the block or the statement after
	/// the keyword has been read, before it reads on. The scope of a block
	/// body is closed by then; the scopes around the construct are still
	/// open, and the code sees what they have declared so far. A statement
	/// body has no scope of its own: what it declares belongs to the scope
	/// the construct stands in.
	///
	/// `BEGIN` runs here: what the code does is done before the rest of
	/// the text is looked at, even when that text turns out to be wrong.
	/// `CHECK` is only prepared here, while the scopes are open. It runs
	/// when the whole unit has been read without an error, of several the
	/// one handed over last first; whoever owns the environment starts
	/// that, since the parser cannot tell which of its statements is the
	/// last one. The block of `will begin` and `will check` in a variable
	/// declaration arrives the same way, as a statement that calls it.
	///
	/// The node is in the syntax tree as well, at its place, with the
	/// answer of this method in ``StatementPrefix/compileTimeValue``; the
	/// value of the term is the value the code gave, or will have given by
	/// the time the program starts.
	/// - Parameters:
	///   - phaser: The construct; its keyword is ``StatementPrefixKeyword/begin``
	///     or ``StatementPrefixKeyword/check``.
	///   - range: The source covered by the construct, keyword included.
	/// - Returns: A name for the value of the code, or nil from an
	///   environment that runs no code.
	/// - Throws: An error when the code does not compile or throws.
	func evaluateAtCompileTime(_ phaser: StatementPrefix, range: SourceRange) throws -> CompileTimeValueID?

	/// Tells the environment that a routine declared with a name has been
	/// read to its end.
	///
	/// The name was declared before the signature (``declare(_:)``); this
	/// call hands over the whole node, signature and body, once the scope
	/// of the routine is closed and the scope the declaration stands in is
	/// the current one again. Code that runs while the rest of the text is
	/// read may call the routine from then on. The node is in the syntax
	/// tree as well, at its place. Methods and routines without a name are
	/// not announced.
	/// - Parameter declaration: The routine; its name is never nil.
	func routineCompleted(_ declaration: RoutineDeclaration)

	/// Tells the environment that a class, a grammar or a role declared
	/// with a name has been read to its end.
	///
	/// The name was declared before the body (``declare(_:)``); this call
	/// hands over the whole node once the scope of the body is closed, the
	/// uses of attributes in it have been checked, and the scope the
	/// declaration stands in is the current one again. The parser calls
	/// it before it reads on, so code that runs while the rest of the text
	/// is read may use the type from then on. The node is in the syntax
	/// tree as well, at its place. A class or a role without a name is not
	/// announced.
	///
	/// A type whose body only says that it is still to be written
	/// (``CompletedType/isStub``) is announced like any other. A later
	/// declaration of the same name in the same scope then defines it and
	/// is no redeclaration, which ``declare(_:)`` for that later one has
	/// to allow; a stub that nothing defines by the end of the unit is
	/// for the environment to report.
	/// - Parameter declaration: The class, grammar or role.
	/// - Throws: An error when the type cannot be taken as it is.
	func typeCompleted(_ declaration: CompletedType) throws

	/// Tells the environment that the body of `augment class Name { … }`
	/// has been read to its end.
	///
	/// The parser has checked that the name is that of a type
	/// (``classify(_:)``) and nothing more; the environment knows what
	/// kind of type it is and refuses one that cannot be added to, such
	/// as a role, a subset, an enumeration or a package. The call comes
	/// once the scope of the body is closed and the scope the statement
	/// stands in is the current one again, before the parser reads on, so
	/// code that runs while the rest of the text is read may call the
	/// methods that were added. The node is in the syntax tree as well, at
	/// its place.
	/// - Parameter augmentation: The body and the name of the class.
	/// - Throws: An error when the type cannot be added to.
	func typeAugmented(_ augmentation: TypeAugmentation) throws

	/// Tells the environment that a package it is not told about through
	/// ``typeCompleted(_:)`` has been read to its end: the block of a
	/// module or a package, and a class that declares no name whose body
	/// only says that it is still to be written.
	///
	/// The call comes once the scope of the body is closed and the scope
	/// the declaration stands in is the current one again. A body that is
	/// one of the terms `...`, `!!!` and `???` alone only announces the
	/// package: the parser hands the node on without that statement, so
	/// nothing runs, and a package nothing defines by the end of the unit
	/// is for the environment to report, with the announced types. A
	/// module or a package with a body defines a module or a package of
	/// its name that was announced; a class does so through
	/// ``typeCompleted(_:)``.
	/// - Parameters:
	///   - name: The name as written; for a class without a name, the name it is reported under.
	///   - nameRange: The source covered by the name.
	///   - isStub: The body only announces the package.
	func packageRead(_ name: Name, nameRange: SourceRange, isStub: Bool)

	/// Tells the environment that a subset or an enumeration is declared
	/// with `is export`.
	///
	/// Classes, grammars and roles are not announced here: their node,
	/// which ``typeCompleted(_:)`` hands over, carries the trait. The
	/// parser calls this directly after ``declare(_:)`` for the name, and
	/// for an enumeration after the keys are declared too, with the scope
	/// the declaration stands in as the current one. The trait is in the
	/// syntax tree as well (``SubsetDeclaration/export``,
	/// ``EnumDeclaration/export``).
	/// - Parameters:
	///   - name: The name of the type, as declared.
	///   - enumKeys: The keys of an enumeration in source order, which
	///     are exported along with its name; empty for a subset.
	///   - export: The trait, with every tag written on the declaration.
	func typeExported(_ name: Name, enumKeys: [String], export: ExportTrait)

	/// Finds a character by its Unicode name, as written in `\c[…]`.
	/// - Parameter name: The name as written, without the surrounding space;
	///   letter case and the amount of space between its words do not matter.
	/// - Returns: The character, or nil when no character has that name.
	func unicodeScalar(named name: String) -> Unicode.Scalar?

	/// Finds the characters a name stands for that no single character
	/// carries, as written in `\c[…]`: a named sequence, such as a letter
	/// with a combining mark that has a name of its own, or a sequence of
	/// emoji. Asked only for a name ``unicodeScalar(named:)`` does not know.
	/// - Parameter name: The name as written, without the surrounding space;
	///   letter case and the amount of space between its words do not matter.
	/// - Returns: The characters in order, or nil when no sequence has that name.
	func unicodeSequence(named name: String) -> String?

	/// Tells whether the text being parsed stands inside a method although
	/// it does not show one: text compiled while a method runs, at the
	/// place of that call.
	///
	/// The parser asks once, before it reads anything. With an answer, the
	/// whole text may say `self`, use the attributes of the object and name
	/// the class around it, exactly as the body of that method may.
	/// - Returns: The class or role of the method, or nil for text that
	///   stands on its own.
	func enclosingObject() -> EnclosingObject?

	/// Tells whether the text being parsed stands in the body of a class,
	/// outside of its methods, although it does not show one: text
	/// compiled by a statement of that body.
	///
	/// The parser asks once, before it reads anything. With an answer, an
	/// attribute the text declares at any place where no class of its own
	/// is open is one of that class (``TypeAugmentation/isImplicit``).
	/// - Returns: The name of the class, or nil for every other text.
	func enclosingClassBody() -> Name?

	/// Tells whether the text being parsed stands in a module although
	/// it does not show one: text compiled while code of a module runs,
	/// at the place of that call.
	///
	/// The parser asks when the text names the module around it
	/// (`$?MODULE`) and shows none: without such a module the name is
	/// one that nothing declares.
	func standsInModule() -> Bool

	/// Tells what a pragma such as `use variables :D` says, at this point
	/// of the program, about the types of one kind of declaration that are
	/// written without `:D`, `:U` or `:_`.
	///
	/// The pragma holds from its statement to the end of the block it
	/// stands in; the environment, which is told of every `use` and of
	/// every scope, keeps track of it and checks its arguments. The parser
	/// asks for every declaration of the kind and writes the answer into
	/// the type of the declaration, so nothing else has to know the pragma.
	/// - Parameter kind: The kind of declaration.
	/// - Returns: What the pragma in effect says, or nil without one.
	func defaultDefinedness(of kind: DefinednessPragma) -> TypeDefinedness?

	/// Tells the environment that a block of a method uses `%_`, which
	/// stands for the named arguments of the method nobody asked for.
	///
	/// The variable becomes a parameter of the innermost method around
	/// the current scope, the way ``Declaration/placeholder(_:)`` makes it
	/// one of the current scope, and is known in every scope inside the
	/// method from here on. The parser calls this once for a method, and
	/// only with nothing but blocks between the two scopes.
	func methodPlaceholderUsed(_ variable: Variable)

	/// Tells the environment that the constant just declared in the
	/// current scope has one literal as its initializer.
	///
	/// The parser calls this directly after ``declare(_:)`` for the
	/// constant, with the scope the constant belongs to still current, and
	/// only for a constant with a name. The node of the declaration says
	/// the same (``ConstantDeclaration/literal``); this is for whoever
	/// meets the name later, in a place where the node is out of reach.
	/// - Parameters:
	///   - name: The constant as a use of it is written: the bare name, or
	///     the variable with its sigil.
	///   - literal: The kind of the literal and how its value is shown.
	func constantDeclared(_ name: String, as literal: ConstantLiteral)

	/// Tells the environment that a constant just declared is given a
	/// type, named alone, as its value (`constant C = Date`): the constant
	/// is another name of that type wherever a type has to be named while
	/// the program is still being read. Called like
	/// ``constantDeclared(_:as:)``, for a constant named without a sigil.
	/// - Parameters:
	///   - name: The bare name of the constant.
	///   - type: The name of the type as written.
	func constantDeclared(_ name: String, asType type: Name)

	/// The type a constant stands for, seen from the current scope: the
	/// one the nearest declaration of the name was given by
	/// ``constantDeclared(_:asType:)``.
	/// - Parameter name: A bare name.
	/// - Returns: The name of the type as the declaration wrote it; nil
	///   for every other name.
	func typeNamed(byConstant name: String) -> Name?

	/// Gives the text an expression stands for while the program is still
	/// being read: the symbol of an operator whose name is written with
	/// an expression, as in `infix:[$sym]` and `circumfix:«$both»`.
	///
	/// The parser asks only for an expression that is no quoted text
	/// written out. A constant declared with a literal gives that literal
	/// (the environment was told of it by ``constantDeclared(_:as:)``);
	/// anything else is computed here and now, the way the code of a
	/// `BEGIN` is, in the current scope, and made a text; a list gives
	/// the texts of its elements with one space between them.
	/// - Parameters:
	///   - expression: The expression as parsed.
	///   - range: The source covered by it.
	/// - Returns: The text, or nil from an environment that cannot tell
	///   ahead of the run; the parser then reports the name as too complex.
	/// - Throws: An error when the code does not compile or throws.
	func compileTimeText(of expression: Expr, range: SourceRange) throws -> String?

	/// Gives the keys of an enumeration whose values are not spelled out
	/// in the text, as in `enum E (@names)`, `enum E (<a b> Z=> 1, 2)`
	/// and `enum E «:a(1) b»`.
	///
	/// The keys become names of the program as soon as the declaration
	/// has been read, so they have to be known then. The expression is
	/// computed here and now, the way the code of a `BEGIN` is, in the
	/// current scope, and what it gives is taken apart the way the
	/// values of every enumeration are: a pair gives its key, a hash
	/// its keys, and anything else is a key itself, as a text.
	///
	/// The parser asks only when the text does not show the keys; for
	/// words in plain angle brackets and for a list in parentheses of
	/// texts and pairs with a written key it never asks.
	/// - Parameters:
	///   - values: What stands after the name of the enumeration, as parsed.
	///   - range: The source covered by it.
	/// - Returns: The keys in the order of the values, with a name for
	///   what the expression gave; nil from an environment that cannot
	///   tell ahead of the run, and the parser then refuses the
	///   declaration.
	/// - Throws: An error when the code does not compile or throws.
	func enumKeys(of values: Expr, range: SourceRange) throws -> EvaluatedEnumKeys?

	/// Tells the environment that an operator the program declares is
	/// known from here to the end of the current scope: a routine, a
	/// variable or a constant named like the routine of an operator
	/// (`sub infix:<x>`, `my &prefix:<y>`, `constant &infix:<z>`,
	/// `my \term:<w>`).
	///
	/// The parser calls this with the scope the operator is declared in
	/// as the current one. For a routine that adds an operator it calls
	/// once when the name has been read, with the operator as it binds by
	/// default, and once more when the routine has been read to its end,
	/// with the operator as the traits of the routine left it; so does a
	/// constant that takes over how another operator binds. A later entry
	/// replaces the earlier one of the same category and symbol in that
	/// scope. A declaration that only adds a routine to an operator the
	/// table had is announced too, with the entry of that operator and
	/// ``OperatorEntry/isDeclaredInProgram`` set.
	///
	/// The environment keeps the entries by scope. It needs them in two
	/// places: for a text compiled while the program runs
	/// (``visibleOperators()``), and for a module that hands its
	/// operators on (``importedOperators(by:)``); the name of the routine
	/// behind an entry is ``OperatorEntry/routineName``.
	/// - Parameter entry: The operator as the table of the parser has it.
	func operatorDeclared(_ entry: OperatorEntry)

	/// The operators a text starts with on top of the standard ones: those
	/// the program had declared or imported at the place where the text
	/// is compiled while the program runs, outermost scope first.
	///
	/// The parser asks once, before it reads anything, and adds the
	/// entries to its table in the order given, so a later entry of the
	/// same category and symbol replaces an earlier one.
	/// - Returns: The entries; none for a text that stands on its own.
	func visibleOperators() -> [OperatorEntry]

	/// The operators a `use` or `import` statement brings into the scope
	/// it stands in: what the module or package exports under the name of
	/// the routine of an operator, each as the exporting text declared it,
	/// with its precedence and associativity.
	///
	/// The parser asks directly after ``use(_:)`` has returned for the
	/// statement, and adds the entries to its table from there to the end
	/// of the block. It does not announce them again through
	/// ``operatorDeclared(_:)``: the environment knows what it gave, and
	/// counts them among the operators of the current scope.
	/// - Parameter statement: The statement just carried out.
	/// - Returns: The entries; none when the module exports no operator.
	func importedOperators(by statement: UseStatement) -> [OperatorEntry]

	/// Tells whether a routine named `trait_mod:<is>` that the text being
	/// parsed does not declare itself is visible at this point: one a
	/// module exported, or one of the place a text is compiled at while a
	/// program runs. With such a routine around, a trait the language
	/// does not define is kept in the tree (``CustomTrait``) instead of
	/// being refused.
	///
	/// The parser asks once before it reads anything, and again after
	/// every `use` and `import` statement.
	func traitModifiersAreVisible() -> Bool

	/// The words that declare a package in a way of the program's own at
	/// the start of a text: those in effect at the place where the text is
	/// compiled while the program runs, outermost scope first.
	///
	/// The parser asks once, before it reads anything; a later entry for
	/// the same word replaces an earlier one.
	/// - Returns: The entries; none for a text that stands on its own.
	func visibleDeclarators() -> [PackageDeclarator]

	/// The words a `use` or `import` statement makes declare a package in
	/// a way of the module's own: a new word that declares the way
	/// `class` does, or `class`, `grammar` or `role` itself, whose types
	/// the module wants made differently.
	///
	/// The parser asks directly after ``use(_:)`` has returned for the
	/// statement, and the entries hold from there to the end of the block
	/// the statement stands in. A module that asks for something that
	/// cannot be given (a new word that is taken, a word to replace that
	/// does not exist or that another module replaced in the same scope)
	/// is refused by ``use(_:)``; the words the language has are
	/// ``PackageDeclarator/languageWords``.
	/// - Parameter statement: The statement just carried out.
	/// - Returns: The entries; none for nearly every module.
	func importedDeclarators(by statement: UseStatement) -> [PackageDeclarator]

	/// How far down the stack of the current thread the reading of a text
	/// may go.
	///
	/// The parser asks once, when it is created, on the thread it then
	/// works on. Text nested deeper than the limit allows is refused with
	/// an error instead of running the stack out.
	func nestingLimit() -> NestingLimit
}

/// The pragmas that give a type written without `:D`, `:U` or `:_` one of
/// the three, each for one kind of declaration.
public enum DefinednessPragma: String, Equatable, Sendable {
	/// `use variables`: variables declared with `my`, `our` and `state`.
	case variables
	/// `use attributes`: attributes of classes and roles.
	case attributes
	/// `use parameters`: parameters of routines and blocks.
	case parameters
	/// `use invocant`: invocants of methods.
	case invocant
}

/// The class or role of the method that a text is compiled inside of; see
/// ``CompilationEnvironment/enclosingObject()``.
public struct EnclosingObject: Equatable, Sendable {
	/// The name of the class or role, as declared.
	public var name: Name
	/// True for a role: `$?CLASS` then stands for the class the role was
	/// added to (``ExprKind/composingClass(_:)``), and `$?ROLE` for the role.
	public var isRole: Bool
	/// The attributes the text may use directly (`$!x`), each as sigil and
	/// name without twigil (`$x`, `@items`); the use of any other is an
	/// error of the text. Nil when they are not known: then nothing is
	/// checked, and a wrong name is found when the code runs.
	public var attributes: Set<String>?

	/// Describes the surroundings of a text.
	public init(name: Name, isRole: Bool = false, attributes: Set<String>? = nil) {
		self.name = name
		self.isRole = isRole
		self.attributes = attributes
	}
}

/// A class, a grammar or a role that has been read to its end, as
/// ``CompilationEnvironment/typeCompleted(_:)`` hands it over.
public enum CompletedType: Equatable, Sendable {
	/// A class or, with ``ClassDeclaration/isGrammar``, a grammar.
	case classDeclaration(ClassDeclaration)
	/// A role.
	case roleDeclaration(RoleDeclaration)

	/// The name of the type, as declared.
	public var name: Name {
		switch self {
		case .classDeclaration(let declaration): return declaration.name
		case .roleDeclaration(let declaration): return declaration.name
		}
	}

	/// The source covered by the name.
	public var nameRange: SourceRange {
		switch self {
		case .classDeclaration(let declaration): return declaration.nameRange
		case .roleDeclaration(let declaration): return declaration.nameRange
		}
	}

	/// The body of the type.
	public var body: Block {
		switch self {
		case .classDeclaration(let declaration): return declaration.body
		case .roleDeclaration(let declaration): return declaration.body
		}
	}

	/// True when the body is one of the terms `...`, `!!!` and `???`
	/// alone, without a text and without anything else: the type is only
	/// announced, and a later declaration of its name defines it.
	public var isStub: Bool {
		let statements = body.statements
		guard statements.count == 1, case .expression(let expression) = statements[0].kind,
			case .stub = expression.kind
		else {
			return false
		}
		return true
	}
}

extension CompilationEnvironment {
	/// Does nothing: an environment that runs no code while it reads and
	/// keeps no list of types has no use for the declaration.
	public func typeCompleted(_ declaration: CompletedType) throws {
	}

	/// Does nothing: an environment that runs no code while it reads and
	/// keeps no list of types has no use for the body.
	public func typeAugmented(_ augmentation: TypeAugmentation) throws {
	}

	/// Does nothing: an environment that keeps no list of announced
	/// packages has no use for the call.
	public func packageRead(_ name: Name, nameRange: SourceRange, isStub: Bool) {
	}

	/// Does nothing: an environment that hands no declarations to other
	/// texts has no use for what is exported.
	public func typeExported(_ name: Name, enumKeys: [String], export: ExportTrait) {
	}

	/// Nothing: text is taken to stand on its own.
	public func enclosingObject() -> EnclosingObject? {
		return nil
	}

	/// Nothing: text is taken to stand on its own.
	public func enclosingClassBody() -> Name? {
		return nil
	}

	/// No: text is taken to stand on its own.
	public func standsInModule() -> Bool {
		return false
	}

	/// Nothing: an environment that keeps no pragmas leaves every type as written.
	public func defaultDefinedness(of kind: DefinednessPragma) -> TypeDefinedness? {
		return nil
	}

	/// Nothing: an environment that runs no code while it reads cannot
	/// tell the keys of an enumeration that the text does not spell out.
	public func enumKeys(of values: Expr, range: SourceRange) throws -> EvaluatedEnumKeys? {
		return nil
	}

	/// Does nothing: the parser keeps track of the parameters itself.
	public func methodPlaceholderUsed(_ variable: Variable) {
	}

	/// Does nothing: an environment that judges no values ahead of the run
	/// has no use for what a constant is.
	public func constantDeclared(_ name: String, as literal: ConstantLiteral) {
	}

	/// Does nothing: an environment that keeps no types has no use for
	/// another name of one.
	public func constantDeclared(_ name: String, asType type: Name) {
	}

	/// Nothing: no constant is known to stand for a type.
	public func typeNamed(byConstant name: String) -> Name? {
		return nil
	}

	/// Nothing: an environment that runs no code cannot tell what an expression gives.
	public func compileTimeText(of expression: Expr, range: SourceRange) throws -> String? {
		return nil
	}

	/// Does nothing: an environment that compiles no text while a program
	/// runs and loads no modules has no use for the operator.
	public func operatorDeclared(_ entry: OperatorEntry) {
	}

	/// None: text is taken to stand on its own.
	public func visibleOperators() -> [OperatorEntry] {
		return []
	}

	/// No: an environment that loads no modules sees only what the text declares.
	public func traitModifiersAreVisible() -> Bool {
		return false
	}

	/// No limit: an environment that knows nothing about the thread it
	/// runs on lets the text nest as deep as it is written.
	public func nestingLimit() -> NestingLimit {
		return .none
	}

	/// None: text is taken to stand on its own.
	public func visibleDeclarators() -> [PackageDeclarator] {
		return []
	}

	/// None: an environment that loads no modules gets no declarators.
	public func importedDeclarators(by statement: UseStatement) -> [PackageDeclarator] {
		return []
	}

	/// None: an environment that loads no modules imports no operators.
	public func importedOperators(by statement: UseStatement) -> [OperatorEntry] {
		return []
	}

	/// Does nothing: an environment that runs no code while it reads has no use for the routine.
	public func routineCompleted(_ declaration: RoutineDeclaration) {
	}

	/// Does nothing: an environment that loads no modules accepts every `use`.
	public func use(_ statement: UseStatement) throws {
	}

	/// Runs nothing: an environment that only records what is parsed has no value to give.
	public func evaluateAtCompileTime(_ phaser: StatementPrefix, range: SourceRange) throws -> CompileTimeValueID? {
		return nil
	}

	/// Looks the name up in the character names the standard library knows.
	public func unicodeScalar(named name: String) -> Unicode.Scalar? {
		return UnicodeNames.scalar(named: name)
	}

	/// Knows no sequences: the standard library names single characters only.
	public func unicodeSequence(named name: String) -> String? {
		return nil
	}
}

/// Identifies a lexical scope opened by a ``CompilationEnvironment``.
public struct ScopeID: Hashable, Sendable {
	/// The value chosen by the environment.
	public var rawValue: Int

	/// Creates an identifier.
	public init(_ rawValue: Int) {
		self.rawValue = rawValue
	}
}

/// Identifies a value a ``CompilationEnvironment`` computed while the program was being parsed.
public struct CompileTimeValueID: Hashable, Sendable {
	/// The value chosen by the environment.
	public var rawValue: Int

	/// Creates an identifier.
	public init(_ rawValue: Int) {
		self.rawValue = rawValue
	}
}

/// A word that declares a package in a way a module asked for; see
/// ``CompilationEnvironment/importedDeclarators(by:)``.
public struct PackageDeclarator: Equatable, Sendable {
	/// The words of the language that declare a package. A module can
	/// replace the way one of them works and cannot add one of them anew.
	public static let languageWords: Set<String> = ["package", "module", "class", "grammar", "role", "knowhow", "native"]

	/// The word: a new one, read the way `class` is, or one of `class`,
	/// `grammar` and `role`. An entry for any other word of the language
	/// changes nothing.
	public var word: String
	/// What makes the types declared with the word: the value the module
	/// keeps for it, known to the environment that gave the entry.
	public var metaclass: CompileTimeValueID

	/// Creates an entry.
	public init(word: String, metaclass: CompileTimeValueID) {
		self.word = word
		self.metaclass = metaclass
	}
}

/// The keys of an enumeration that the environment found by running the
/// expression of its values; see ``CompilationEnvironment/enumKeys(of:range:)``.
public struct EvaluatedEnumKeys: Equatable, Sendable {
	/// The keys in the order of the values.
	public var keys: [String]
	/// A name for what the expression gave, or nil from an environment
	/// that does not keep it; the expression then runs again where the
	/// declaration stands.
	public var value: CompileTimeValueID?

	/// Creates an answer.
	public init(keys: [String], value: CompileTimeValueID?) {
		self.keys = keys
		self.value = value
	}
}

/// The constructs that open a lexical scope.
public enum ScopeKind: Equatable, Sendable {
	/// A block in braces that is not the body of a routine. Whether the block
	/// runs where it stands or is a value is not known when it opens; the
	/// node that holds the block in the syntax tree tells.
	case block
	/// A routine. The scope opens in front of the signature, so it holds the
	/// parameters and the statements of the body alike.
	case routine
	/// A regex.
	case regex
	/// The block of a package declaration such as `module M { … }`; the
	/// payload is the name as written. The scope is a block like any other,
	/// and `our` declarations in it belong to the package. From here on the
	/// name stands for the package.
	case package(Name)
	/// The block of a `CATCH` or `CONTROL` handler. Unlike any other block
	/// it does not share the topic, the exception variable and the match
	/// variable with the code around it: it has its own, and its topic is
	/// what was thrown.
	case handler
	/// The block of a class declaration; the payload is the name as
	/// written. The scope is a block like any other, `our` declarations in
	/// it belong to the class as a package, and the attributes declared in
	/// it (``Declaration/attribute(_:)``) belong to the class.
	case classBody(Name)
	/// A method. Like ``routine``, the scope opens in front of the
	/// signature and holds the parameters and the statements of the body;
	/// in addition it holds the invocant, and `self` stands for it in this
	/// scope and in every scope nested in it.
	case method
	/// The default value of an attribute, as in `has $.x = 1 + 1`. The
	/// expression runs like the body of a method without parameters: once
	/// for every object built without a value for the attribute, with that
	/// object as `self`.
	case attributeDefault
	/// A role declaration; the payload is the name as written. The scope
	/// opens in front of the parameters of the role, so it holds them, the
	/// names they give to types (``Declaration/typeCapture(_:)``) and the
	/// statements of the body alike. Otherwise it is to the role what
	/// ``classBody(_:)`` is to a class: the attributes declared in it belong
	/// to the role. The code of the scope runs once for every class the
	/// role is added to.
	case roleBody(Name)
	/// The expression after `where`, in a signature or in a `subset`
	/// declaration. The expression runs like a block with one parameter:
	/// the scope has a topic of its own, which is the value being checked.
	case constraint
}

/// Something a program declares.
public enum Declaration: Equatable, Sendable {
	/// A variable introduced by a declarator.
	case variable(scope: DeclarationScope, variable: Variable)
	/// A parameter of the routine whose scope is current. Parameters are
	/// declared in the order of the signature, before the body is read.
	case parameter(Variable)
	/// A named routine. It is declared in the scope that encloses the
	/// routine, before the scope of the routine opens, so that the routine
	/// can call itself.
	case routine(RoutineSymbol)
	/// A label in front of a statement. It is declared in the scope the
	/// statement stands in, before the statement is read, so that the
	/// statement can name it. A label does not clash with a variable or a
	/// routine of its name; a second label of the name in the same scope is
	/// a redeclaration, reported just past the colon (the end of
	/// ``StatementLabel/range``), while a nested scope may hide the outer label.
	case label(StatementLabel)
	/// A class or a `subset` type. A class is declared in the scope that
	/// encloses it as soon as its name has been read, before its parents
	/// and its body, so that both can name it; a `subset` type once its
	/// whole declaration has been read. From here on
	/// ``CompilationEnvironment/classify(_:)`` answers ``NameKind/type`` for
	/// the name. A second type of the name in the same scope is a
	/// redeclaration, reported just past the name. The node in the syntax
	/// tree tells a class from a `subset` type.
	case type(TypeSymbol)
	/// An attribute of the class whose body is the current scope. It is
	/// declared before its default value is read. The variable is given as
	/// written: with the twigil `.` when the declaration asks for an
	/// accessor, although the attribute itself is always named with `!`.
	case attribute(Variable)
	/// The invocant of the method whose scope is current, when the
	/// signature names it: the variable in front of the colon. It is
	/// declared before every parameter. It is not counted among the
	/// arguments written in a call: it is the object the method is called on.
	case invocant(Variable)
	/// A role. Like a class it is declared in the scope that encloses it as
	/// soon as its name has been read, and from here on
	/// ``CompilationEnvironment/classify(_:)`` answers ``NameKind/type`` for
	/// the name. Unlike a class, a role may be declared again under the same
	/// name in the same scope: the declarations are candidates that differ
	/// in their parameters. Only a type of the name that is not a role
	/// makes the declaration a redeclaration, reported just past the name.
	case role(TypeSymbol)
	/// The name a parameter of the role whose scope is current gives to the
	/// type of its argument (`::T`). From here to the end of that scope
	/// ``CompilationEnvironment/classify(_:)`` answers ``NameKind/type`` for
	/// the name; which type it stands for differs from one use of the role
	/// to the next.
	case typeCapture(TypeCapture)
	/// A name without a sigil that stands for a value: `my \x = …`, a
	/// parameter written as `\x`, or a constant. From here to the end of
	/// the current scope ``CompilationEnvironment/classify(_:)`` answers
	/// ``NameKind/term`` for the name. A parameter is declared in the order
	/// of the signature, among the other parameters; the name of `my \x`
	/// before its initializer is read, a constant after it. A second
	/// declaration of the name in the same scope is a redeclaration,
	/// reported just past the name.
	case term(TermSymbol)
	/// `unit module Name;`: from here on the outermost scope, which is the
	/// current one, is the scope of the package, as if it had been opened
	/// with ``ScopeKind/package(_:)``; the name stands for the package.
	/// What was declared in the scope before belongs to no package.
	case unitPackage(PackageSymbol)
	/// A placeholder variable (`$^a`, `$:a`) or one of the two variables
	/// that collect the remaining arguments (`@_`, `%_`), declared where
	/// it is first used in the block or routine whose scope is current. It
	/// is a parameter of that scope; the parameters of a scope are ordered
	/// by their kinds and names, not by their first uses, and the order is
	/// only settled when the scope closes (``Block/placeholders``). The
	/// variable is given as written, with its twigil; from here to the end
	/// of the scope the same name without the twigil (`$a`) stands for the
	/// same variable.
	case placeholder(Variable)
	/// A constant with a sigil, as in `constant $x = 5`, declared once its
	/// initializer has been read. From here to the end of the current
	/// scope ``CompilationEnvironment/isDeclared(_:)`` answers true for the
	/// variable, which stands for a value without a container; a constant
	/// with the sigil `&` makes its name a routine as well. Unlike a
	/// variable, a second constant of the name in the same scope is a
	/// redeclaration, reported just past the declaration. `scope` is nil
	/// when no declarator is written: the constant then belongs to the
	/// current package too.
	case constantVariable(scope: DeclarationScope?, variable: Variable)
}

/// What a name without a sigil is declared as.
public enum TermRole: Equatable, Sendable {
	/// `my \x = …`.
	case lexical
	/// A parameter of the routine whose scope is current.
	case parameter
	/// `constant X = …`.
	case constant
	/// A key of an enumeration (``EnumDeclaration``). The range of the
	/// symbol is that of the whole list of values.
	case enumValue
}

/// The name a value is declared under without a sigil.
public struct TermSymbol: Equatable, Sendable {
	/// The name, without the backslash.
	public var name: String
	/// The source covered by the name, without the backslash.
	public var nameRange: SourceRange
	/// `my` for a name visible in the enclosing block only; `our`, which is
	/// also what a constant without a declarator means, for one that
	/// belongs to the current package as well.
	public var scope: DeclarationScope
	/// What the name is declared as.
	public var role: TermRole

	/// Creates a term symbol.
	public init(name: String, nameRange: SourceRange, scope: DeclarationScope, role: TermRole) {
		self.name = name
		self.nameRange = nameRange
		self.scope = scope
		self.role = role
	}
}

/// The name a package is declared under for the rest of the file.
public struct PackageSymbol: Equatable, Sendable {
	/// The keyword after `unit`.
	public var keyword: PackageKeyword
	/// The name.
	public var name: Name
	/// The source covered by the name.
	public var nameRange: SourceRange

	/// Creates a package symbol.
	public init(keyword: PackageKeyword, name: Name, nameRange: SourceRange) {
		self.keyword = keyword
		self.name = name
		self.nameRange = nameRange
	}
}

/// The name a type is declared under.
public struct TypeSymbol: Equatable, Sendable {
	/// The name.
	public var name: Name
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// `my` for a type visible in the enclosing block only; `our`, which is
	/// also what a declaration without a declarator means, for one that
	/// belongs to the current package as well.
	public var scope: DeclarationScope

	/// Creates a type symbol.
	public init(name: Name, nameRange: SourceRange, scope: DeclarationScope) {
		self.name = name
		self.nameRange = nameRange
		self.scope = scope
	}
}

/// The name a routine is declared under.
public struct RoutineSymbol: Equatable, Sendable {
	/// The name.
	public var name: Name
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// `my` for a routine visible in the enclosing block only, which is also
	/// what a declaration without a declarator means; `our` for one that
	/// belongs to the current package as well.
	public var scope: DeclarationScope
	/// Whether the declaration adds a candidate to the name or claims it
	/// alone. A `proto` routine is reported as `multi` here: it shares its
	/// name with the candidates. The node in the syntax tree tells the two apart.
	public var multiplicity: RoutineMultiplicity

	/// Creates a routine symbol.
	public init(name: Name, nameRange: SourceRange, scope: DeclarationScope, multiplicity: RoutineMultiplicity) {
		self.name = name
		self.nameRange = nameRange
		self.scope = scope
		self.multiplicity = multiplicity
	}
}

/// What a bare name stands for.
public enum NameKind: Equatable, Sendable {
	/// Nothing known; the name may be a routine declared later.
	case unknown
	/// A routine.
	case routine
	/// A type.
	case type
	/// A value: an enumeration value, a constant or a variable without sigil.
	case term
	/// A label declared in a scope that is still open. From its declaration
	/// to the end of that scope a label hides a routine or a type of its name.
	case label
}
