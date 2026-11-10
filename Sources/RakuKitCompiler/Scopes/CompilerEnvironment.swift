// The compiler's side of the parser: lexical scopes, declarations and the
// meaning of bare names.

import RakuKitCore
import RakuKitSyntax

/// A variable a program declares in a lexical scope.
public struct DeclaredVariable: Equatable, Sendable {
	/// The variable with its sigil, as it is looked up: `$x`.
	public let name: String
	/// The declarator: `my` or `our`.
	public let scope: DeclarationScope
	/// Where the variable is written in the declaration.
	public let range: SourceRange
}

/// The symbol tables of one compilation unit.
///
/// The parser reports scopes and declarations here while it reads the
/// program and asks here what a name means. The code generator reads the
/// finished tables: every scope is kept, under the identifier the parser
/// stored in the syntax tree, with its declarations in source order.
///
/// What the environment knows about types and routines is a snapshot taken
/// when the unit starts to compile.
public final class CompilerEnvironment: CompilationEnvironment {
	struct ScopeRecord {
		var parent: Int
		var variables: [DeclaredVariable]
		// Names this scope, or a scope nested in it, has taken from an
		// enclosing scope. Declaring one of them here afterwards would
		// change the meaning of code already read.
		var outerUses: Set<String>
	}

	let source: Source
	let types: [String: TypeID]
	let routines: Set<String>
	var scopes: [ScopeRecord]
	var current = 0

	/// Warnings about declarations, in source order.
	public private(set) var worries: [SyntaxError] = []

	/// Creates the environment of a unit and opens the scope of the unit.
	///
	/// - Parameters:
	///   - source: The text being compiled, for the positions of diagnostics.
	///   - types: The types a bare name can stand for.
	///   - routines: The names of the routines that exist.
	public init(source: Source, types: [(name: String, id: TypeID)], routines: [String]) {
		self.source = source
		var typeTable: [String: TypeID] = [:]
		for entry in types {
			typeTable[entry.name] = entry.id
		}
		self.types = typeTable
		self.routines = Set(routines)
		scopes = [ScopeRecord(parent: -1, variables: [], outerUses: [])]
	}

	/// Creates the environment of a unit from the types and routines a
	/// runtime has right now.
	public convenience init(source: Source, runtime: borrowing Runtime) {
		self.init(source: source, types: runtime.types.namedTypes, routines: runtime.routineNames)
	}

	// MARK: The parser's questions

	/// Opens a scope nested in the current one.
	public func enterScope(_ kind: ScopeKind) -> ScopeID {
		scopes.append(ScopeRecord(parent: current, variables: [], outerUses: []))
		current = scopes.count - 1
		return ScopeID(current)
	}

	/// Closes the current scope.
	public func leaveScope() {
		let parent = scopes[current].parent
		precondition(parent >= 0, "the scope of the unit cannot be left")
		current = parent
	}

	/// Records a declaration in the current scope.
	///
	/// Declaring a name twice in one scope is a warning, and both
	/// declarations mean the same variable.
	///
	/// - Throws: ``SyntaxError`` of class `X::Redeclaration::Outer` when the
	///   scope has already used the name with its outer meaning.
	public func declare(_ declaration: Declaration) throws {
		switch declaration {
		case .variable(let scope, let variable):
			let name = variable.text
			if indexOfVariable(name, in: current) != nil {
				worries.append(SyntaxError(
					.custom(
						typeName: "X::Redeclaration",
						fields: [SyntaxError.Field("symbol", .string(name))],
						message: "Redeclaration of symbol '\(name)'."
					),
					at: variable.range.upperBound,
					in: source
				))
				return
			}
			if scopes[current].outerUses.contains(name) {
				throw SyntaxError(
					.custom(
						typeName: "X::Redeclaration::Outer",
						fields: [SyntaxError.Field("symbol", .string(name))],
						message: "Lexical symbol '\(name)' is already bound to an outer symbol. The implicit\nouter binding must be rewritten as 'OUTER::<\(name)>' before you can\nunambiguously declare a new '\(name)' in this scope."
					),
					at: variable.range.lowerBound,
					in: source
				)
			}
			scopes[current].variables.append(DeclaredVariable(name: name, scope: scope, range: variable.range))
		}
	}

	/// Tells whether a variable may be used at this point of the program.
	///
	/// `$_` exists in every unit without a declaration; its first use
	/// declares it in the scope of the unit.
	public func isDeclared(_ variable: Variable) -> Bool {
		let name = variable.text
		var scope = current
		while scope >= 0 {
			if indexOfVariable(name, in: scope) != nil {
				noteOuterUse(of: name, foundIn: scope)
				return true
			}
			scope = scopes[scope].parent
		}
		if name == "$_" {
			scopes[0].variables.append(DeclaredVariable(name: name, scope: .my, range: variable.range))
			noteOuterUse(of: name, foundIn: 0)
			return true
		}
		return false
	}

	/// Tells what a bare name stands for.
	public func classify(_ name: Name) -> NameKind {
		let text = name.text
		if types[text] != nil {
			return .type
		}
		if text == "True" || text == "False" {
			return .term
		}
		if routines.contains(text) {
			return .routine
		}
		return .unknown
	}

	func indexOfVariable(_ name: String, in scope: Int) -> Int? {
		scopes[scope].variables.firstIndex { $0.name == name }
	}

	// Every scope from the current one up to, but not including, the scope
	// that declares the name has now committed to the outer meaning.
	func noteOuterUse(of name: String, foundIn declaring: Int) {
		var scope = current
		while scope >= 0 && scope != declaring {
			scopes[scope].outerUses.insert(name)
			scope = scopes[scope].parent
		}
	}

	// MARK: The finished tables

	/// The scope of the unit itself, which the parser never opens.
	public var unitScope: ScopeID { ScopeID(0) }

	/// Number of scopes opened so far, the scope of the unit included.
	public var scopeCount: Int { scopes.count }

	/// The scope the parser is in right now.
	public var currentScope: ScopeID { ScopeID(current) }

	/// The scope that encloses a scope; `nil` for the scope of the unit.
	public func parent(of scope: ScopeID) -> ScopeID? {
		let parent = scopes[scope.rawValue].parent
		return parent < 0 ? nil : ScopeID(parent)
	}

	/// The variables a scope declares itself, in source order.
	public func declarations(in scope: ScopeID) -> [DeclaredVariable] {
		scopes[scope.rawValue].variables
	}

	/// The type a bare name stands for, if it is a type.
	public func typeID(named name: String) -> TypeID? {
		types[name]
	}
}
