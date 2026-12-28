// The code generator: the trait `handles`.
//
// On a method (`method inner handles <a b> { … }`) it makes one more method
// of the class for every name: a method that calls `inner` by its name on
// `self` and then the method of the name on what that gives, with the
// arguments it was called with. Such a method is one like any other: it is
// inherited, it can be overridden, and it cannot share its name with another
// method of the class. In a role it goes to the class the role is composed
// into.
//
// On an attribute, `handles *` marks the attribute, and the runtime does the
// rest (`Runtime.delegateAll(toAttribute:of:)`).
//
// Every other form is refused by name.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// MARK: What the trait names

	// The names a method hands on to what it returns, in source order. A
	// private method and one declared with `my` or `our` hand on nothing:
	// the trait has no effect there.
	func delegatedNames(of method: MethodDeclaration) throws -> [String] {
		guard !method.handles.isEmpty, method.scope == nil, !method.isPrivate else {
			return []
		}
		var names: [String] = []
		for term in method.handles {
			names += try delegatedNames(by: term, from: method.body.scope)
		}
		return names
	}

	// The names one term behind `handles` stands for: a text, words, a
	// constant declared with a text, and lists of these. They are needed
	// while the class is compiled, where two methods of one name are an
	// error, so nothing is computed here.
	func delegatedNames(by term: Expr, from scope: ScopeID) throws -> [String] {
		let position = term.range.lowerBound
		switch term.kind {
		case .string(let text):
			return [text]
		case .wordList(let list) where list.number == nil:
			return list.words
		case .listInfix(let separator, let items) where separator.symbol == ",":
			var names: [String] = []
			for item in items {
				names += try delegatedNames(by: item, from: scope)
			}
			return names
		case .parentheses(let statements):
			guard let first = statements.first else {
				return []
			}
			if statements.count == 1, case .expression(let inner) = first.kind {
				return try delegatedNames(by: inner, from: scope)
			}
		case .variable(let variable):
			if let name = constantName(variable.text, from: scope) {
				return [name]
			}
		case .termName(let name):
			if let name = constantName(name.text, from: scope) {
				return [name]
			}
		case .term(let name):
			if let name = constantName(name, from: scope) {
				return [name]
			}
		case .pair:
			throw notYetImplemented("The trait 'handles' on a method with a pair", at: position)
		default:
			break
		}
		throw notYetImplemented("The trait 'handles' on a method with anything but names", at: position)
	}

	private func constantName(_ name: String, from scope: ScopeID) -> String? {
		guard let literal = environment.constantLiteral(named: name, from: scope), literal.kind == .string else {
			return nil
		}
		return literal.shown
	}

	// Refuses what follows `handles` on an attribute, `*` excepted, which
	// a scalar attribute takes.
	func refuseUnsupportedDelegation(of attribute: RakuKitSyntax.AttributeDeclaration) throws {
		for term in attribute.handles {
			let position = term.range.lowerBound
			guard CodeGenerator.isWhateverTerm(term) else {
				throw notYetImplemented("The trait 'handles' on an attribute with anything but '*'", at: position)
			}
			guard attribute.variable.sigil == .scalar else {
				throw notYetImplemented("The trait 'handles' on an attribute that is an array or a hash (\(attribute.variable.text))", at: position)
			}
		}
	}

	static func isWhateverTerm(_ term: Expr) -> Bool {
		if case .term("*") = term.kind {
			return true
		}
		return false
	}

	// MARK: Methods

	// Gives a class, or the class a role is being composed into (`type` is
	// nil then), the methods the trait on a method asks for. `singles` are
	// the names of the methods the class has got so far and `taken` the
	// ones no accessor may have; both get the new names. `statements` is
	// the body around the method.
	@inline(never)
	mutating func emitDelegates(
		of method: MethodDeclaration,
		in statements: [Statement],
		_ type: TypeID?,
		packageName: String,
		singles: inout Set<String>,
		taken: inout Set<String>,
		_ runtime: inout Runtime
	) throws {
		guard let inner = method.name else {
			return
		}
		let position = method.nameRange?.lowerBound ?? method.body.range.lowerBound
		for name in try delegatedNames(of: method) {
			let isShared = TreeSurvey.methods(in: statements).contains {
				$0.scope == nil && !$0.isPrivate && $0.multiplicity != .single && $0.name == name
			}
			if isShared {
				throw SyntaxError(
					.adHoc(
						payload: "Cannot have a multi candidate for '\(name)' when an only method is also in the package '\(packageName)'"),
					at: position, in: source)
			}
			// An accessor written in front of the method has taken the
			// name; one behind it gives way.
			let hasAccessor = TreeSurvey.attributes(in: statements).contains {
				$0.hasAccessor && $0.variable.name == name && $0.variable.range.lowerBound < position
			}
			if hasAccessor || !singles.insert(name).inserted {
				throw duplicateMethod(name, keyword: "method", packageName: packageName, at: position)
			}
			taken.insert(name)
			let native = try memberNative(.method, at: position, runtime)
			let function = try compileDelegate(name, through: inner, type, at: position, &runtime)
			setLine(position)
			try emitClassCall(native, type, name: name, function: function, at: position)
			noteEarlyMember(native, type, name: name, function, at: position, runtime)
		}
	}

	// The error for a second method of one name in a class or a role.
	func duplicateMethod(_ name: String, keyword: String, packageName: String, at position: Int) -> SyntaxError {
		SyntaxError(
			.custom(
				typeName: "X::Method::Duplicate",
				fields: [
					SyntaxError.Field("method-type", .string(keyword)),
					SyntaxError.Field("method", .string(name)),
					SyntaxError.Field("typename", .string(packageName)),
				],
				message: "Package '\(packageName)' already has a \(keyword) '\(name)' (did you mean to declare a multi method?)"
			),
			at: position,
			in: source
		)
	}

	// The code of such a method, `method name(|c) { self.inner.name(|c) }`.
	// What the last call gives is handed on as it is, with its container.
	private mutating func compileDelegate(
		_ name: String,
		through inner: String,
		_ type: TypeID?,
		at position: Int,
		_ runtime: inout Runtime
	) throws -> CompiledFunction {
		beginFunction(kind: .routine, name: name, parameterCount: 2, closureType: .method, at: position)
		defer { endFunction() }
		var invocant = ParameterInfo(name: "", type: type ?? .mu)
		invocant.isInvocant = true
		invocant.absentType = invocant.type
		builder.declareParameter(0, invocant)
		var rest = ParameterInfo(name: "c", type: .any)
		rest.kind = .capture
		rest.shown = "|c"
		builder.declareParameter(1, rest)
		builder.bindsSignature = true
		// The number of the name, the object that has the method, the
		// arguments.
		let window = try allocate(3, at: position)
		let target = window.advanced(by: 1)
		builder.emit(.decont, target, Register(0))
		setLine(position)
		builder.emitCallMethod(builder.constant(symbol: runtime.symbols.intern(inner)), target, argumentCount: 1)
		builder.emit(.decont, target, target)
		builder.emitLoadInt(window, Int64(runtime.symbols.intern(name).id))
		builder.emit(.move, target.advanced(by: 1), Register(1))
		let site = builder.constant(callSite: [.positional, .flattened], callee: .methodName)
		builder.emitCallWith(window, argumentCount: 2, callSite: site)
		builder.emit(.ret, window)
		let code = try builder.finish(&runtime)
		runtime.heap.protect(.object(code))
		return CompiledFunction(code: code, captureNames: captureNames)
	}

	// MARK: Attributes

	// `handles *` on an attribute of a role: the class is told when the
	// body of the role runs. `key` holds the key of the attribute.
	@inline(never)
	mutating func emitAttributeDelegation(key: Register, at position: Int, _ runtime: borrowing Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.delegateAllRoutineName) else {
			throw internalError("The runtime cannot make an attribute answer for other methods", at: position)
		}
		let mark = nextRegister
		let window = try allocate(at: position)
		builder.emit(.move, window, key)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 1)
		release(to: mark)
	}
}
