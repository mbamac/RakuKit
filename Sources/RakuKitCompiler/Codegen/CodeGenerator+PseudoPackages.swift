// The code generator: names looked up through the packages that stand for
// scopes and frames (`MY`, `LEXICAL`, `OUTER`, `OUTERS`, `UNIT`, `SETTING`,
// `CORE`, `CALLER`, `CALLERS`, `DYNAMIC`), written out in the program, as
// in `$OUTER::x`, `MY::<$x>` and `$CALLER::CALLER::x`.
//
// The packages named one after the other are steps: each starts where the
// one before it ended. Nearly all of them are taken here, while the code
// is generated: a step moves from a scope to another scope, and what the
// name stands for at the end is a variable the generator knows. The term
// is then that variable, read, assigned to and bound like one written
// with its plain name, and nothing is left to do when the code runs.
//
// The steps that lead to the code that called (`CALLER`, `CALLERS`,
// `DYNAMIC`) are taken here as far as they stay in the frame the term is
// written in: a block that runs where it stands is called by the block
// around it. The rest is a walk through the frames when the code runs
// (`Runtime.frameVariableRoutineName`), which reads the names every code
// object lists for its frames.

import RakuKitCore
import RakuKitSyntax

// One name looked up in one package that stands for a scope, a frame or a
// package with variables of its own, as the generator compiles it:
// `MY::<$x>`, `CORE::<&run>`, `GLOBAL::<A>:exists`.
struct PackageLookup {
	// The package: `MY`, `CORE`, `OUR` and the like.
	var package: Name
	// The name looked up, with its sigil: `&run`.
	var symbol: String
	// The source covered by the term.
	var symbolRange: SourceRange
	// The pairs written with a colon after the lookup, in source order:
	// they ask about the name the way the adverbs of a subscript on a
	// hash ask about a key.
	var adverbs: [PairLiteral] = []

	init(package: Name, symbol: String, symbolRange: SourceRange) {
		self.package = package
		self.symbol = symbol
		self.symbolRange = symbolRange
	}
}

extension CodeGenerator {
	static let corePackageName = "CORE"
	static let processPackageName = "PROCESS"
	static let compilingPackageName = "COMPILING"
	// What stands in front of a name the unit binds through `CORE::` in
	// the names `TreeSurvey.boundVariables` gives. No variable has a
	// space in its name.
	static let coreBindingMark = Runtime.libraryCellMark

	// The packages that stand for scopes.
	static let scopePseudoPackages: Set<String> = ["MY", "LEXICAL", "OUTER", "OUTERS", "UNIT", "SETTING", "CORE"]
	// The packages that stand for the code that called.
	static let framePseudoPackages: Set<String> = ["CALLER", "CALLERS", "DYNAMIC"]
	// The steps through scopes, each with the letter the lookup in the
	// scopes around a calling frame knows it by.
	static let scopeStepLetters: [String: String] = [
		"MY": "M", "LEXICAL": "M", "OUTER": "O", "OUTERS": "o", "UNIT": "U", "SETTING": "T",
	]
	// The packages that are packages, with variables of their own.
	static let stashPseudoPackages: Set<String> = ["OUR", "GLOBAL", "PROCESS"]

	// A name taken apart: the packages in front that are steps, and the
	// rest, whose last part is the name looked up.
	struct PseudoPath {
		var steps: [String]
		var rest: [String]
	}

	// What a name stands for at the end of its steps.
	enum PseudoResolution {
		// The variable a plain name means at this very place.
		case plain(Variable)
		// A dynamic variable declared in a scope around the function
		// being generated, as that scope has it.
		case lexical(Variable)
		// What a name stood for in the code that had the text compiled.
		// Kept alive by the environment.
		case held(Value)
		// A variable of a routine around this one that another of the
		// name hides: found through the views of the scopes when the
		// code runs.
		case walked(steps: [String], name: String)
		// A variable of the function being generated that another of the
		// same name hides at this place: its register.
		case home(name: String, register: Register, isBoxed: Bool)
		// A name of the library itself, with its sigil.
		case core(String)
		// A variable of a calling frame, found when the code runs.
		case frames(steps: String, name: String)
		// A name of a scope around a calling frame, found when the code
		// runs: the frames to go up, one letter each, and the steps
		// through the scopes from there
		// (`Runtime.frameScopeVariableRoutineName`).
		case frameScopes(frames: String, scopes: String, name: String)
		// A variable the calling block has that is not dynamic.
		case notDynamic(String)
		// No scope and no frame is left to look in.
		case nothing
	}

	// The steps of a name written with packages; nil when the first
	// package stands for no scope and no frame.
	static func pseudoPath(ofName name: String) -> PseudoPath? {
		var parts: [String] = []
		for part in name.split(separator: ":", omittingEmptySubsequences: true) {
			parts.append(String(part))
		}
		guard parts.count > 1, scopePseudoPackages.contains(parts[0]) || framePseudoPackages.contains(parts[0]) else {
			return nil
		}
		var count = 1
		while count < parts.count - 1,
			scopePseudoPackages.contains(parts[count]) || framePseudoPackages.contains(parts[count])
				|| stashPseudoPackages.contains(parts[count])
		{
			count += 1
		}
		return PseudoPath(steps: Array(parts[..<count]), rest: Array(parts[count...]))
	}

	// The plain name of the variable a binding through such packages
	// binds, as far as the name alone tells: the variable has to be kept
	// in a cell wherever it is declared. A name bound through `CORE::`
	// comes with `coreBindingMark` in front. Nil for any other variable.
	static func nameBoundThroughPseudoPackage(_ variable: Variable) -> String? {
		guard let path = pseudoPath(ofName: variable.name), path.rest.count == 1 else {
			return nil
		}
		let key = variable.sigil.rawValue + (variable.twigil?.rawValue ?? "") + path.rest[0]
		return path.steps.contains(corePackageName) ? coreBindingMark + key : key
	}

	// A name with its sigil as a variable; nil for a name without one.
	static func variable(named symbol: String, range: SourceRange) -> Variable? {
		guard let first = symbol.unicodeScalars.first, let sigil = Sigil(scalar: first) else {
			return nil
		}
		var name = String(symbol.dropFirst())
		var twigil: Twigil? = nil
		if name.count > 1, let mark = name.first, mark == "*" || mark == "?" {
			twigil = Twigil(rawValue: String(mark))
			name.removeFirst()
		}
		return Variable(sigil: sigil, twigil: twigil, name: name, range: range)
	}

	// MARK: Names bound through CORE

	// Sorts the names the survey of bindings found: those bound through
	// `CORE::` become variables of the unit, each under the key it is
	// kept under, and are bound like any variable from then on.
	mutating func noteCoreBindings() {
		coreBoundNames = []
		for name in boundNames where name.hasPrefix(CodeGenerator.coreBindingMark) {
			coreBoundNames.insert(String(name.dropFirst(CodeGenerator.coreBindingMark.count)))
		}
		for symbol in coreBoundNames {
			boundNames.remove(CodeGenerator.coreBindingMark + symbol)
			boundNames.insert(coreBindingKey(symbol))
		}
	}

	// The bindings whose target is named when the program runs
	// (`&::($core)::none := …`) may bind a name of the library too. A
	// name written out at the end of such a target, when the library has
	// it, becomes a variable of the unit like one bound through `CORE::`
	// written out: the lookup made when the program runs finds its cell
	// through the view of the unit (`emitScopeView`). A target computed
	// down to its last part may mean any name: see
	// `asksLibraryBindings`.
	// `found` is what the survey of the unit gave
	// (`TreeSurvey.NameFacts.libraryNames`).
	mutating func noteLibraryNamesBoundAtRunTime(_ found: (written: Set<String>, computed: Bool), _ runtime: inout Runtime) {
		asksLibraryBindings = found.computed
		for symbol in found.written.sorted() where !coreBoundNames.contains(symbol) {
			guard symbol == "$_" || libraryValue(named: symbol, &runtime) != nil else {
				continue
			}
			coreBoundNames.insert(symbol)
			boundNames.insert(coreBindingKey(symbol))
		}
	}

	// `&name` where no scope declares the name, in a unit that may bind
	// any name of the library when it runs: what the program has bound
	// to the name by then, and the routine of the library otherwise.
	// Returns false, having emitted nothing, for a name the library has
	// no value for.
	@inline(never)
	mutating func emitLibraryNameAsBound(_ variable: Variable, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard let native = runtime.findRoutine(Runtime.boundLibraryNameRoutineName), let value = libraryValue(named: variable.text, &runtime)
		else {
			return false
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		builder.emit(.loadConst, window, builder.constant(string: variable.text))
		let pooled = builder.constant(rooted: value)
		builder.emit(.loadConst, window.advanced(by: 1), pooled)
		builder.emitCallNative(native, window, argumentCount: 2)
		builder.emit(.move, target, window)
		release(to: mark)
		return true
	}

	// The name the unit keeps a name of the library under once it binds
	// it. A routine is kept under its own name, so that the program finds
	// what was bound wherever it names or calls the routine; when the
	// unit declares a routine of that name itself, and for every other
	// kind of name, the key is one no program can write.
	func coreBindingKey(_ symbol: String) -> String {
		if symbol.hasPrefix("&"), !environment.declarations(in: environment.unitScope).contains(where: { $0.name == symbol }) {
			return symbol
		}
		return String(symbol.prefix(1)) + CodeGenerator.coreBindingMark + String(symbol.dropFirst())
	}

	// At the entry of the unit: a cell for every name the unit binds
	// through `CORE::`, which starts out with what the library has under
	// the name.
	@inline(never)
	mutating func emitCoreBindingHomes(
		into registers: inout [String: Register],
		boxed: inout Set<String>,
		at position: Int,
		_ runtime: inout Runtime
	) throws {
		for symbol in coreBoundNames.sorted() {
			let key = coreBindingKey(symbol)
			guard registers[key] == nil else {
				continue
			}
			let home = try allocate(at: position)
			let cell = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: key)
			builder.emit(.newScalar, home, cell)
			let mark = nextRegister
			let window = try allocate(2, at: position)
			builder.emit(.move, window, home)
			if symbol.hasPrefix("&") {
				try emitCoreConstant(symbol, at: position, into: window.advanced(by: 1), &runtime)
			} else {
				let content = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: symbol)
				builder.emit(.newScalar, window.advanced(by: 1), content)
			}
			builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
			release(to: mark)
			registers[key] = home
			boxed.insert(key)
		}
	}

	// What the library has under a name with its sigil, as a constant: a
	// routine for a name with `&`, found the way a routine named without
	// any package is when no scope declares it. `Nil` for a name the
	// library does not have.
	@inline(never)
	mutating func emitCoreConstant(_ symbol: String, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard symbol.hasPrefix("&") else {
			builder.emit(.loadNil, target)
			return
		}
		let name = String(symbol.dropFirst())
		var found = runtime.operatorValue(named: name)
		if found == nil {
			found = coreRoutine(named: name, runtime)
		}
		if found == nil {
			found = controlWordValue(named: name, &runtime)
		}
		if found == nil {
			found = builtinRoutineValue(named: name, &runtime)
		}
		if found == nil {
			found = runtime.exportedRoutine(named: name, ofModule: Compiler.coreModule)
		}
		if let value = found {
			let pooled = builder.constant(rooted: value)
			builder.emit(.loadConst, target, pooled)
			return
		}
		if runtime.findRoutine(name) != nil {
			try emitNotYetImplemented("The built-in routine '\(name)' as a value", at: position, into: target, &runtime)
			return
		}
		builder.emit(.loadNil, target)
	}

	// The variable of the unit that stands for a name of the library the
	// unit binds, as it is reached from this place.
	func coreBindingResolution(_ symbol: String, range: SourceRange) throws -> PseudoResolution {
		let key = coreBindingKey(symbol)
		guard let sigil = Sigil(rawValue: String(key.prefix(1))) else {
			return .nothing
		}
		if key != symbol || environment.declaringScope(of: key, from: lexicalScope) == nil {
			// Nothing of the program hides the key.
			return .plain(Variable(sigil: sigil, name: String(key.dropFirst()), range: range))
		}
		let unit = environment.unitScope
		if scopeChain.contains(unit), let register = variableRegisters[unit]?[key] {
			return .home(name: key, register: register, isBoxed: boxedVariables[unit]?.contains(key) ?? false)
		}
		throw notYetImplemented("A routine of 'CORE' the program has bound, named where a routine of the program hides it", at: range.lowerBound)
	}

	// MARK: The steps

	// A variable of the function being generated, declared in one of its
	// scopes: the plain variable when no other of the name hides it here,
	// its register otherwise.
	func ownVariable(_ variable: Variable, in scope: ScopeID) -> PseudoResolution? {
		let key = variable.text
		guard let register = variableRegisters[scope]?[key] else {
			return nil
		}
		if CodeGenerator.declaringScope(key, scopeChain, variableRegisters) == scope {
			return .plain(variable)
		}
		return .home(name: key, register: register, isBoxed: boxedVariables[scope]?.contains(key) ?? false)
	}

	// The topic a loop or a `given` gave the block whose scope this is.
	// No scope declares it: it lies in a register under a scope made up
	// for it, entered just before the scope of the block. In the function
	// being generated that register is at hand. From a function written
	// in the block (`for 'a' { sub { $OUTER::_ } }`) it is what a plain
	// lookup of the topic captures, as long as the function has no topic
	// of its own and no other one lies in between. Nil otherwise.
	func blockTopic(of scope: ScopeID, _ variable: Variable) -> PseudoResolution? {
		if let index = scopeChain.lastIndex(of: scope) {
			guard index > 0, scopeChain[index - 1].rawValue < 0, let register = variableRegisters[scopeChain[index - 1]]?["$_"] else {
				return nil
			}
			if CodeGenerator.declaringScope("$_", scopeChain, variableRegisters) == scopeChain[index - 1] {
				return .plain(variable)
			}
			return .home(name: "$_", register: register, isBoxed: false)
		}
		guard CodeGenerator.localRegister("$_", scopeChain, variableRegisters) == nil, let around = enclosing.last,
			let index = around.scopeChain.lastIndex(of: scope), index > 0
		else {
			return nil
		}
		let made = around.scopeChain[index - 1]
		guard made.rawValue < 0, around.variableRegisters[made]?["$_"] != nil,
			CodeGenerator.declaringScope("$_", around.scopeChain, around.variableRegisters) == made
		else {
			return nil
		}
		return .lexical(variable)
	}

	// Takes the steps of a name and says what the name stands for.
	//
	// `MY`, `LEXICAL` and `DYNAMIC` do not move: they say how the name is
	// looked for. `OUTER` and `OUTERS` go one scope out, `UNIT` to the
	// scope of the unit, `SETTING` to what surrounds the unit, `CORE` to
	// the library. A step out of the library leads nowhere, and the name
	// then stands for nothing. `CALLER` leaves a block that runs where it
	// stands for the block around it, and the function for the frame that
	// called it.
	@inline(never)
	func resolvePseudoPath(_ path: PseudoPath, sigil: Sigil, twigil: Twigil?, range: SourceRange) throws -> PseudoResolution {
		let position = range.lowerBound
		// The scopes of the program this function has entered: the blocks
		// that run in its frame, outermost first.
		var ownScopes: [ScopeID] = []
		for entered in scopeChain where entered.rawValue >= 0 {
			ownScopes.append(entered)
		}
		var place = ownScopes.count - 1
		var scope = lexicalScope
		var isInCore = false
		var isBeyond = false
		var searchesOutwards = true
		var starIsDynamic = true
		var hasMoved = false
		var callerIsOwnBlock = false
		var frameSteps = ""
		// The steps through scopes taken from a calling frame, one letter
		// each, for the lookup made when the code runs.
		var scopeSteps = ""
		var ownSearchStart = -1
		for step in path.steps {
			if isBeyond {
				break
			}
			if let letter = CodeGenerator.scopeStepLetters[step] {
				if frameSteps.contains("C") || frameSteps.contains("S") {
					// From a frame up the calls to a scope around it:
					// only the frame knows its scopes.
					scopeSteps += letter
					hasMoved = true
					continue
				}
				if !frameSteps.isEmpty {
					// `DYNAMIC` alone has not left this place.
					frameSteps = ""
					ownSearchStart = -1
				}
				if callerIsOwnBlock && step != "MY" && step != "LEXICAL" {
					// The block around runs in this frame: the step
					// starts at its scope.
					scope = ownScopes[place]
					callerIsOwnBlock = false
				}
			}
			switch step {
			case "MY":
				searchesOutwards = true
				starIsDynamic = true
			case "LEXICAL":
				searchesOutwards = true
				starIsDynamic = false
			case "CALLER", "CALLERS", "DYNAMIC":
				if isInCore {
					isBeyond = true
					break
				}
				guard !hasMoved else {
					throw notYetImplemented("The pseudo-package '\(step)' after a step to another scope", at: position)
				}
				if step == "CALLER" {
					if frameSteps.isEmpty && place > 0 {
						place -= 1
						callerIsOwnBlock = true
					} else {
						frameSteps += "C"
					}
				} else if step == "CALLERS" {
					if frameSteps.isEmpty && place > 0 {
						ownSearchStart = place - 1
					}
					frameSteps += "S"
				} else {
					if frameSteps.isEmpty {
						ownSearchStart = place
					}
					frameSteps += "D"
				}
			case "OUTER", "OUTERS":
				guard frameSteps.isEmpty && !callerIsOwnBlock else {
					throw notYetImplemented("The pseudo-package '\(step)' of a calling frame", at: position)
				}
				if isInCore {
					isBeyond = true
				} else if let outer = environment.parent(of: scope) {
					scope = outer
				} else {
					isInCore = true
				}
				searchesOutwards = step == "OUTERS"
				starIsDynamic = false
				hasMoved = true
			case "UNIT":
				guard frameSteps.isEmpty && !callerIsOwnBlock else {
					throw notYetImplemented("The pseudo-package 'UNIT' of a calling frame", at: position)
				}
				if isInCore {
					isBeyond = true
				} else {
					scope = environment.unitScope
				}
				searchesOutwards = false
				starIsDynamic = false
				hasMoved = true
			case "SETTING":
				guard frameSteps.isEmpty && !callerIsOwnBlock else {
					throw notYetImplemented("The pseudo-package 'SETTING' of a calling frame", at: position)
				}
				if isInCore {
					isBeyond = true
				} else if let around = environment.parent(of: environment.unitScope) {
					// A text compiled while a program runs: the place
					// that had it compiled.
					scope = around
				} else {
					isInCore = true
				}
				searchesOutwards = true
				starIsDynamic = false
				hasMoved = true
			case "CORE":
				// The library, from wherever: a frame, a scope.
				isInCore = true
				frameSteps = ""
				scopeSteps = ""
				callerIsOwnBlock = false
				searchesOutwards = false
				starIsDynamic = false
				hasMoved = true
			default:
				if isInCore {
					isBeyond = true
					break
				}
				throw notYetImplemented("The package '\(step)' after another pseudo-package", at: position)
			}
		}
		if isBeyond {
			return .nothing
		}
		guard let last = path.rest.last else {
			return .nothing
		}
		if path.rest.count > 1 {
			// A package of the program after the steps: its variable, as
			// that package is named at this place.
			guard !hasMoved, !isInCore, frameSteps.isEmpty, !callerIsOwnBlock else {
				throw notYetImplemented("A package of the program named through a pseudo-package of another scope", at: position)
			}
			return .plain(Variable(sigil: sigil, twigil: twigil, name: path.rest.joined(separator: "::"), range: range))
		}
		let variable = Variable(sigil: sigil, twigil: twigil, name: last, range: range)
		let key = variable.text
		if isInCore {
			return .core(key)
		}
		if !scopeSteps.isEmpty {
			// Every frame step is one frame up for this lookup: a search
			// through all the callers starts at the nearest.
			var ups = ""
			for step in frameSteps where step != "D" {
				ups += "C"
			}
			return .frameScopes(frames: ups, scopes: scopeSteps, name: key)
		}
		if !frameSteps.isEmpty {
			// The blocks of this frame first: a dynamic variable one of
			// them declares is the nearest.
			var index = ownSearchStart
			while index >= 0 {
				let own = ownScopes[index]
				if twigil == .dynamic || (declaredDynamicNames[own]?.contains(key) ?? false), let found = ownVariable(variable, in: own) {
					return found
				}
				index -= 1
			}
			if twigil == .dynamic, !frameSteps.contains("C"), frameSteps.count == 1 {
				// A dynamic variable looked for among all the callers is
				// what its plain name looks for.
				return .plain(variable)
			}
			return .frames(steps: frameSteps, name: key)
		}
		if callerIsOwnBlock {
			// The block around, and the blocks around that one that run
			// in this frame.
			var index = place
			while index >= 0 {
				let own = ownScopes[index]
				if let found = ownVariable(variable, in: own) {
					if twigil == .dynamic || (declaredDynamicNames[own]?.contains(key) ?? false) {
						return found
					}
					return .notDynamic(key)
				}
				index -= 1
			}
			return .nothing
		}
		if twigil == .dynamic && starIsDynamic && !hasMoved {
			return .plain(variable)
		}
		var declaring: ScopeID? = nil
		if searchesOutwards {
			declaring = environment.declaringScope(of: key, from: scope)
		} else if environment.declarations(in: scope).contains(where: { $0.name == key }) {
			declaring = scope
		}
		guard let declaring else {
			if key == "$_", !searchesOutwards, let topic = blockTopic(of: scope, variable) {
				return topic
			}
			// A search through every scope ends in the library.
			return searchesOutwards ? .core(key) : .nothing
		}
		if environment.declaringScope(of: key, from: lexicalScope) == declaring {
			if twigil == .dynamic, CodeGenerator.localRegister(key, scopeChain, variableRegisters) == nil {
				// A dynamic variable of a routine around this one, asked
				// for through the scopes: the one declared there, not
				// the nearest one among the callers.
				return .lexical(variable)
			}
			return .plain(variable)
		}
		if scopeChain.contains(declaring), let register = variableRegisters[declaring]?[key] {
			return .home(name: key, register: register, isBoxed: boxedVariables[declaring]?.contains(key) ?? false)
		}
		// A name of the code that had this text compiled, which a
		// variable of the text hides: what it stood for then is known.
		var around = environment.parent(of: environment.unitScope)
		while let outer = around {
			if outer == declaring, let held = environment.compileTimeStorage(of: key, from: declaring) {
				return .held(held)
			}
			around = environment.parent(of: outer)
		}
		if keepsScopeViews {
			// The scopes of the unit keep views: the steps are taken
			// through them when the code runs.
			return .walked(steps: path.steps, name: key)
		}
		throw notYetImplemented("The variable '\(key)' of a routine around this one, named where another variable of the name hides it", at: position)
	}

	// The walked name a path taken apart was written as, for the lookup
	// made when the code runs.
	static func walkedTerm(steps: [String], name: String, range: SourceRange) -> PseudoPackageTerm {
		var parts: [NameStep] = []
		for step in steps {
			parts.append(.name(step, range))
		}
		return PseudoPackageTerm(sigil: nil, twigil: nil, steps: parts, key: .name(name, isWritten: false), namesPackage: true, range: range)
	}

	// What a variable written with packages stands for; nil when its
	// first package stands for no scope and no frame.
	func pseudoResolution(of variable: Variable) throws -> PseudoResolution? {
		guard let path = CodeGenerator.pseudoPath(ofName: variable.name) else {
			return nil
		}
		let resolved = try resolvePseudoPath(path, sigil: variable.sigil, twigil: variable.twigil, range: variable.range)
		if case .core(let key) = resolved, coreBoundNames.contains(key) {
			return try coreBindingResolution(key, range: variable.range)
		}
		return resolved
	}

	// MARK: Reading

	// `$MY::x`, `$OUTER::x`, `$CALLER::x`, `$PROCESS::NAME`, as they are.
	// Returns false, having emitted nothing, for a variable of a package
	// of the program.
	@inline(never)
	mutating func emitPseudoPackageVariable(_ variable: Variable, range: SourceRange, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		let position = range.lowerBound
		if variable.name.hasPrefix(CodeGenerator.processPackageName + "::") {
			return try emitProcessPackageVariable(variable, at: position, into: target, &runtime)
		}
		guard let resolution = try pseudoResolution(of: variable) else {
			return false
		}
		try emitPseudoRead(resolution, range: range, into: target, &runtime)
		return true
	}

	// `$PROCESS::NAME`: the variable a lookup of `$*NAME` ends at when no
	// frame declares one. A longer name is refused.
	@inline(never)
	mutating func emitProcessPackageVariable(_ variable: Variable, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		let name = String(variable.name.dropFirst(CodeGenerator.processPackageName.count + 2))
		guard !name.isEmpty, !name.unicodeScalars.contains(":"), variable.twigil == nil,
			let native = runtime.findRoutine(Runtime.processPackageVariableRoutineName)
		else {
			throw notYetImplemented("Packages inside the pseudo-package 'PROCESS'", at: position)
		}
		let mark = nextRegister
		let window = try allocate(at: position)
		setLine(position)
		builder.emitLoadInt(window, Int64(runtime.symbols.intern(variable.sigil.rawValue + "*" + name).id))
		builder.emitCallNative(native, window, argumentCount: 1)
		builder.emit(.move, target, window)
		release(to: mark)
		return true
	}

	// Puts what a resolved name stands for into a register, as it is.
	@inline(never)
	mutating func emitPseudoRead(_ resolution: PseudoResolution, range: SourceRange, into target: Register, _ runtime: inout Runtime) throws {
		let position = range.lowerBound
		switch resolution {
		case .plain(let variable):
			preparePlainVariable(variable, &runtime)
			try emitVariableExpression(Expr(kind: .variable(variable), range: range), into: target, &runtime)
		case .lexical(let variable):
			if let location = locate(variable.text) {
				emitLoadVariable(variable.text, location, into: target)
			} else {
				// The function does not hold the variable: the nearest
				// one of the name stands in.
				try emitVariableExpression(Expr(kind: .variable(variable), range: range), into: target, &runtime)
			}
		case .held(let value):
			let pooled = builder.constant(rooted: value)
			builder.emit(.loadConst, target, pooled)
			if handsContainersOut {
				builder.emit(.handOut, target)
			}
		case .walked(let steps, let name):
			try emitNameWalk(CodeGenerator.walkedTerm(steps: steps, name: name, range: range), binding: nil, into: target, &runtime)
		case .home(_, let register, let isBoxed):
			builder.emit(.move, target, register)
			if isBoxed {
				builder.emit(.decont, target, target)
				if handsContainersOut {
					builder.emit(.handOut, target)
				}
			}
		case .core(let key):
			try emitCoreConstant(key, at: position, into: target, &runtime)
		case .frames(let steps, let name):
			try emitFrameVariable(steps: steps, name: name, binding: nil, at: position, into: target, &runtime)
		case .frameScopes(let frames, let scopes, let name):
			try emitFrameScopeVariable(frames: frames, scopes: scopes, name: name, binding: nil, at: position, into: target, &runtime)
		case .notDynamic(let name):
			try emitNotDynamic(name, at: position, into: target, &runtime)
		case .nothing:
			builder.emit(.loadNil, target)
		}
	}

	// In code that runs while the program is read, a variable of the
	// program gets its storage here: the survey that makes the storage of
	// the names such code uses reads the names as written, packages
	// included.
	func preparePlainVariable(_ variable: Variable, _ runtime: inout Runtime) {
		if let compileTimeScope, !variable.isQualified {
			environment.prepareCompileTimeStorage(of: variable.text, from: compileTimeScope, &runtime)
		}
	}

	// A variable of a calling frame, looked for when the code runs; with
	// `binding`, the variable is bound to what that expression gives.
	@inline(never)
	mutating func emitFrameVariable(
		steps: String,
		name: String,
		binding: Expr?,
		at position: Int,
		into target: Register,
		_ runtime: inout Runtime
	) throws {
		guard let native = runtime.findRoutine(Runtime.frameVariableRoutineName) else {
			throw notYetImplemented("Lookups in the frames of the callers", at: position)
		}
		let mark = nextRegister
		let window = try allocate(binding == nil ? 2 : 3, at: position)
		if let binding {
			// The value as it is: a container makes both names one
			// variable.
			try emitExpression(binding, into: window.advanced(by: 2), &runtime)
		}
		let pooledSteps = builder.constant(string: steps)
		builder.emit(.loadConst, window, pooledSteps)
		let pooledName = builder.constant(string: name)
		builder.emit(.loadConst, window.advanced(by: 1), pooledName)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: binding == nil ? 2 : 3)
		builder.emit(.move, target, window)
		if handsContainersOut && binding == nil {
			builder.emit(.handOut, target)
		}
		release(to: mark)
	}

	// The failure of `CALLER::` on a variable of the block around that is
	// not dynamic, thrown when the term runs.
	@inline(never)
	mutating func emitNotDynamic(_ name: String, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.notDynamicRoutineName) else {
			throw notYetImplemented("Lookups in the frames of the callers", at: position)
		}
		let mark = nextRegister
		let window = try allocate(at: position)
		let pooled = builder.constant(string: name)
		builder.emit(.loadConst, window, pooled)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 1)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// MARK: The scopes around a calling frame

	// Tells whether the packages of a name, in the order they are
	// written, step from a calling frame to a scope: a package that
	// stands for a frame with, somewhere behind it, one that stands for a
	// scope or one that is computed (nil). Only code that keeps views of
	// its scopes can answer such a name when it is the frame.
	static func stepsLeaveFrame(_ packages: [String?]) -> Bool {
		var isAtFrame = false
		for package in packages {
			guard let package else {
				if isAtFrame {
					return true
				}
				continue
			}
			if framePseudoPackages.contains(package) {
				isAtFrame = true
			} else if isAtFrame, package != corePackageName, scopePseudoPackages.contains(package) {
				return true
			}
		}
		return false
	}

	// At the entry of a scope, in a unit that keeps views: the cell the
	// scope keeps its view in, made before anything of the scope captures
	// it, and the cell of the scope around, found before this scope has
	// one of its own. A function finds the cell of the scope it is
	// written in as a capture, like a variable of that scope. The scope
	// of a unit compiled as a block of running code has the names of that
	// code around it.
	@inline(never)
	mutating func emitScopeViewHome(
		of scope: ScopeID, into registers: inout [String: Register], at position: Int, _ runtime: inout Runtime
	) throws -> (home: Register, outer: Register) {
		let name = Runtime.scopeViewVariableName
		let outer = try allocate(at: position)
		if scope == environment.unitScope {
			if let around = environment.parent(of: scope) {
				try emitSurroundingView(of: around, into: outer, at: position, &runtime)
			} else {
				builder.emit(.loadNil, outer)
			}
		} else if let location = locate(name) {
			emitLoad(location, into: outer)
		} else {
			builder.emit(.loadNil, outer)
		}
		let home = try allocate(at: position)
		let cell = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: name)
		builder.emit(.newScalar, home, cell)
		registers[name] = home
		return (home: home, outer: outer)
	}

	// The view of what surrounds the unit of a text compiled while a
	// program runs: the names of the code that had it compiled, each
	// with what it stood for then, which the code of the text holds as
	// constants.
	@inline(never)
	mutating func emitSurroundingView(of around: ScopeID, into target: Register, at position: Int, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.scopeViewRoutineName) else {
			builder.emit(.loadNil, target)
			return
		}
		var lines = ["S"]
		var values: [Value] = []
		var seen: Set<String> = []
		for declared in environment.declarations(in: around) {
			// The words the context carries about the code have no sigil.
			guard let first = declared.name.unicodeScalars.first, Sigil(scalar: first) != nil, !declared.name.contains("\n"),
				seen.insert(declared.name).inserted, let value = environment.compileTimeStorage(of: declared.name, from: around)
			else {
				continue
			}
			lines.append("-" + declared.name)
			values.append(value)
		}
		let cell = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: Runtime.scopeViewVariableName)
		builder.emit(.newScalar, target, cell)
		let mark = nextRegister
		let window = try allocate(values.count + 3, at: position)
		builder.emit(.move, window, target)
		builder.emit(.loadConst, window.advanced(by: 1), builder.constant(string: lines.joined(separator: "\n")))
		builder.emit(.loadNil, window.advanced(by: 2))
		for (index, value) in values.enumerated() {
			let pooled = builder.constant(rooted: value)
			builder.emit(.loadConst, window.advanced(by: index + 3), pooled)
		}
		builder.emitCallNative(native, window, argumentCount: values.count + 3)
		release(to: mark)
	}

	// At the end of the entry of a scope, once everything it declares
	// exists: the view is filled with the names of the scope and what
	// each stands for, as it is, and the frame lists the cell from here
	// to the end of the scope, so that a lookup through the frame finds
	// the scope it waits in.
	@inline(never)
	mutating func emitScopeView(of scope: ScopeID, home: Register, outer: Register, at position: Int, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.scopeViewRoutineName) else {
			return
		}
		let registers = variableRegisters[scope] ?? [:]
		let boxed = boxedVariables[scope] ?? []
		// A block that runs where it stands shares the frame of the scope
		// around it; the outermost scope of a function does not.
		var kind = "B"
		if scope == environment.unitScope {
			kind = "U"
		} else if let outermost = scopeChain.first(where: { $0.rawValue >= 0 }) {
			if outermost == scope {
				kind = "F"
			}
		} else {
			kind = "F"
		}
		var lines = [kind]
		var held: [Register] = []
		var seen: Set<String> = []
		for declared in environment.declarations(in: scope) {
			guard let register = registers[declared.name], !declared.name.contains("\n"), seen.insert(declared.name).inserted else {
				continue
			}
			lines.append((boxed.contains(declared.name) ? "b" : "-") + declared.name)
			held.append(register)
		}
		if scope == environment.unitScope {
			// The cells of the names of the library the unit binds, each
			// under a name no variable has: a binding named when the
			// program runs finds them here.
			for symbol in coreBoundNames.sorted() {
				if let register = registers[coreBindingKey(symbol)] {
					lines.append("b" + CodeGenerator.coreBindingMark + symbol)
					held.append(register)
				}
			}
		}
		let mark = nextRegister
		let window = try allocate(held.count + 3, at: position)
		builder.emit(.move, window, home)
		builder.emit(.loadConst, window.advanced(by: 1), builder.constant(string: lines.joined(separator: "\n")))
		builder.emit(.move, window.advanced(by: 2), outer)
		for (index, register) in held.enumerated() {
			builder.emit(.move, window.advanced(by: index + 3), register)
		}
		builder.emitCallNative(native, window, argumentCount: held.count + 3)
		release(to: mark)
		noteDynamicVariable(Runtime.scopeViewVariableName, home, isBoxed: false, scope: scope, &runtime)
	}

	// What the library has under a name with its sigil: a routine for a
	// name with `&`, found the way a routine named without any package is
	// when no scope declares it. Nil for a name the library does not
	// have, and for one it has no value for.
	mutating func libraryValue(named symbol: String, _ runtime: inout Runtime) -> Value? {
		guard symbol.hasPrefix("&") else {
			return nil
		}
		let name = String(symbol.dropFirst())
		var found = runtime.operatorValue(named: name)
		if found == nil {
			found = coreRoutine(named: name, runtime)
		}
		if found == nil {
			found = controlWordValue(named: name, &runtime)
		}
		if found == nil {
			found = builtinRoutineValue(named: name, &runtime)
		}
		if found == nil {
			found = runtime.exportedRoutine(named: name, ofModule: Compiler.coreModule)
		}
		return found
	}

	// A name in a scope around a calling frame, looked for when the code
	// runs (`Runtime.frameScopeVariableRoutineName`); with `binding`, the
	// variable found is bound to what that expression gives. What the
	// library has under the name goes along: the answer when the steps or
	// the search leave the program.
	@inline(never)
	mutating func emitFrameScopeVariable(
		frames: String,
		scopes: String,
		name: String,
		binding: Expr?,
		at position: Int,
		into target: Register,
		_ runtime: inout Runtime
	) throws {
		guard let native = runtime.findRoutine(Runtime.frameScopeVariableRoutineName) else {
			throw notYetImplemented("Lookups in the scopes around a calling frame", at: position)
		}
		let count = binding == nil ? 4 : 5
		let mark = nextRegister
		let window = try allocate(count, at: position)
		if let binding {
			// The value as it is: a container makes both names one
			// variable.
			try emitExpression(binding, into: window.advanced(by: 4), &runtime)
		}
		builder.emit(.loadConst, window, builder.constant(string: frames))
		builder.emit(.loadConst, window.advanced(by: 1), builder.constant(string: scopes))
		builder.emit(.loadConst, window.advanced(by: 2), builder.constant(string: name))
		if let value = libraryValue(named: name, &runtime) {
			let pooled = builder.constant(rooted: value)
			builder.emit(.loadConst, window.advanced(by: 3), pooled)
		} else {
			builder.emit(.loadNil, window.advanced(by: 3))
		}
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: count)
		builder.emit(.move, target, window)
		if handsContainersOut && binding == nil {
			builder.emit(.handOut, target)
		}
		release(to: mark)
	}

	// MARK: Assigning and binding

	// An assignment whose target is a variable written with such packages
	// that stands for a variable of this place: the same assignment to
	// that variable. Nil for every other expression.
	@inline(never)
	mutating func assignmentThroughPseudoPackage(_ expression: Expr, _ runtime: inout Runtime) throws -> Expr? {
		switch expression.kind {
		case .assignment(var assignment):
			if case .pseudoPackage(var term) = assignment.target.kind {
				if let named = variableNamedByText(term, &runtime) {
					// A text written out that names a variable declared
					// around the place: the assignment to that variable,
					// which takes one value when it holds one thing.
					assignment.target = Expr(kind: .variable(named), range: assignment.target.range)
					if named.sigil == .scalar || named.sigil == .code {
						assignment.kind = .item
					}
					return Expr(kind: .assignment(assignment), range: expression.range)
				}
				if CodeGenerator.walksAtRunTime(term) || CodeGenerator.callerContextCount(of: term) > 0 {
					// Looked up when the code runs, and told that a
					// store follows: a variable of a package that is
					// missing is made. The marked term comes back and is
					// then the target as it is.
					guard term.adverbs.isEmpty, CodeGenerator.callerContextCount(of: term) == 0 else {
						return nil
					}
					let here = SourceRange(term.range.lowerBound, term.range.lowerBound)
					term.adverbs.append(
						PairLiteral(key: CodeGenerator.storeMark, keyRange: here, value: Expr(kind: .string(""), range: here)))
					assignment.target = Expr(kind: .pseudoPackage(term), range: assignment.target.range)
					return Expr(kind: .assignment(assignment), range: expression.range)
				}
				// The same assignment to the variable the name is
				// compiled as, which comes back for the rest. A lookup
				// in one package is the target as it stands.
				switch CodeGenerator.staticForm(of: term) {
				case .variable(let named)?:
					assignment.target = Expr(kind: .variable(named), range: term.range)
					return Expr(kind: .assignment(assignment), range: expression.range)
				case .lookup?:
					return nil
				case nil:
					throw unsupportedWalkedName(term)
				}
			}
			guard case .variable(let variable) = assignment.target.kind, variable.isQualified,
				case .plain(let plain)? = try pseudoResolution(of: variable)
			else {
				return nil
			}
			preparePlainVariable(plain, &runtime)
			assignment.target = Expr(kind: .variable(plain), range: assignment.target.range)
			return Expr(kind: .assignment(assignment), range: expression.range)
		case .compoundAssignment(var compound):
			if case .pseudoPackage(let term) = compound.target.kind {
				if let named = variableNamedByText(term, &runtime) {
					compound.target = Expr(kind: .variable(named), range: compound.target.range)
					return Expr(kind: .compoundAssignment(compound), range: expression.range)
				}
				if CodeGenerator.walksAtRunTime(term) || CodeGenerator.callerContextCount(of: term) > 0 {
					// The target is what the lookup gives when the code
					// runs.
					return nil
				}
				switch CodeGenerator.staticForm(of: term) {
				case .variable(let named)?:
					compound.target = Expr(kind: .variable(named), range: term.range)
					return Expr(kind: .compoundAssignment(compound), range: expression.range)
				case .lookup?:
					return nil
				case nil:
					throw unsupportedWalkedName(term)
				}
			}
			guard case .variable(let variable) = compound.target.kind, variable.isQualified,
				case .plain(let plain)? = try pseudoResolution(of: variable)
			else {
				return nil
			}
			preparePlainVariable(plain, &runtime)
			compound.target = Expr(kind: .variable(plain), range: compound.target.range)
			return Expr(kind: .compoundAssignment(compound), range: expression.range)
		default:
			return nil
		}
	}

	// `$MY::x := value`, `$OUTER::x := value`, `$CALLER::x := value`.
	// Returns false, having emitted nothing, for a variable of a package
	// of the program.
	@inline(never)
	mutating func emitPseudoPackageBinding(_ variable: Variable, _ binding: Binding, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard let resolution = try pseudoResolution(of: variable) else {
			return false
		}
		try emitPseudoBinding(resolution, named: variable.text, binding, into: target, &runtime)
		return true
	}

	// Binds what a resolved name stands for. The variable itself changes
	// what it stands for, for everybody who shares it; a name that stands
	// for no variable cannot be bound, and no variable is made for it.
	@inline(never)
	mutating func emitPseudoBinding(_ resolution: PseudoResolution, named written: String, _ binding: Binding, into target: Register, _ runtime: inout Runtime) throws {
		let position = binding.operatorRange.lowerBound
		switch resolution {
		case .plain(let variable):
			if variable.twigil == .dynamic, !variable.isQualified,
				CodeGenerator.localRegister(variable.text, scopeChain, variableRegisters) == nil
			{
				// A dynamic variable this frame does not declare: the
				// nearest one among the callers is bound, in the frame
				// that has it.
				try emitFrameVariable(steps: "D", name: variable.text, binding: binding.value, at: position, into: target, &runtime)
				break
			}
			preparePlainVariable(variable, &runtime)
			var plain = binding
			plain.target = Expr(kind: .variable(variable), range: binding.target.range)
			try emitBinding(plain, into: target, &runtime)
		case .home(let name, let register, let isBoxed):
			guard isBoxed else {
				throw notYetImplemented("Binding to the variable '\(name)'", at: position)
			}
			let mark = nextRegister
			let window = try allocate(2, at: position)
			try emitExpression(binding.value, into: window.advanced(by: 1), &runtime)
			setLine(position)
			// The cell itself: the variable is bound for everybody who
			// shares it.
			builder.emit(.move, window, register)
			builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
			builder.emit(.move, target, window)
			release(to: mark)
		case .frames(let steps, let name):
			try emitFrameVariable(steps: steps, name: name, binding: binding.value, at: position, into: target, &runtime)
		case .frameScopes(let frames, let scopes, let name):
			try emitFrameScopeVariable(
				frames: frames, scopes: scopes, name: name, binding: binding.value, at: position, into: target, &runtime)
		case .notDynamic(let name):
			try emitNotDynamic(name, at: position, into: target, &runtime)
		case .lexical(let variable):
			throw notYetImplemented("Binding to the dynamic variable '\(variable.text)' of a routine around this one", at: position)
		case .held:
			throw notYetImplemented("Binding to the name '\(written)' of the code that had this text compiled", at: position)
		case .walked(let steps, let name):
			try emitNameWalk(
				CodeGenerator.walkedTerm(steps: steps, name: name, range: binding.target.range), binding: binding.value, into: target,
				&runtime)
		case .core, .nothing:
			guard try emitPackageFailure("Lexical with name '\(written)' does not exist in this frame", at: position, into: target, &runtime) else {
				throw notYetImplemented("Binding to the name '\(written)'", at: position)
			}
		}
	}

	// MARK: A name walked package by package

	// A walked name that is settled while the code is generated, in one
	// of the two forms the generator compiles such a name in.
	enum StaticName {
		// A variable named with packages: `$OUTER::OUTER::x`.
		case variable(Variable)
		// One name looked up in one package: `MY::<$x>`, `MY::A1`.
		case lookup(PackageLookup)
	}

	// A walked name whose steps and key are all written out, as the
	// variable named with packages or the lookup in one package it is
	// compiled as. A name that starts at the place it is written in
	// (`::<$x>`, `$::<x>`) is looked for like one behind `MY`. Nil for
	// every other form: a computed step, a computed key, several keys, no
	// key at all.
	static func staticForm(of term: PseudoPackageTerm) -> StaticName? {
		var parts: [String] = []
		for step in term.steps {
			guard case .name(let part, _) = step else {
				return nil
			}
			parts.append(part)
		}
		guard case .name(let key, _)? = term.key else {
			return nil
		}
		if parts == [CodeGenerator.compilingPackageName] {
			// The scope being compiled is the one the name is written
			// in: its names, as they stand while the unit is read.
			parts = ["LEXICAL"]
		}
		if term.sigil == nil, parts.count <= 1 {
			var lookup = PackageLookup(package: Name(parts.first ?? "MY"), symbol: key, symbolRange: term.range)
			lookup.adverbs = term.adverbs
			return .lookup(lookup)
		}
		guard term.adverbs.isEmpty, var named = CodeGenerator.variable(named: key, range: term.range) else {
			return nil
		}
		if parts.isEmpty {
			parts.append("MY")
		}
		parts.append(named.name)
		named.name = parts.joined(separator: "::")
		return .variable(named)
	}

	// What is said of a walked name in a form that is not compiled yet.
	@inline(never)
	func unsupportedWalkedName(_ term: PseudoPackageTerm) -> SyntaxError {
		var feature = "A name looked up through packages in this form"
		if case .words? = term.key {
			feature = "Several names looked up at once in a package that stands for a scope or a frame"
		} else if !term.adverbs.isEmpty {
			feature = "These adverbs on a name looked up through packages"
		}
		return notYetImplemented(feature, at: term.range.lowerBound)
	}

	// The key of the adverb that marks a walked name as the target of an
	// assignment. No program can write it.
	static let storeMark = " store"

	// The adverbs that say how what a walked name finds comes back.
	static let shapingAdverbs: Set<String> = ["p", "k", "v", "kv"]

	// Whether the value of an adverb is `True` written out, as it is for
	// an adverb written without a value (`:k`).
	static func isWrittenTrue(_ value: Expr) -> Bool {
		if case .termName(let flag) = value.kind, flag.text == "True" {
			return true
		}
		return false
	}

	// Whether one of the parts of a walked name that are written out is
	// the package of that name.
	static func names(_ term: PseudoPackageTerm, package: String) -> Bool {
		for step in term.steps {
			if case .name(package, _) = step {
				return true
			}
		}
		return false
	}

	// How many times `CALLER` is written in a walked name that is nothing
	// else: `CALLER::`, `CALLER::CALLER::`. Such a term is what the calling
	// place can see, as a text compiled at run time takes it. Zero for
	// every other name.
	static func callerContextCount(of term: PseudoPackageTerm) -> Int {
		guard term.sigil == nil, term.key == nil, term.adverbs.isEmpty, !term.steps.isEmpty else {
			return 0
		}
		for step in term.steps {
			guard case .name("CALLER", _) = step else {
				return 0
			}
		}
		return term.steps.count
	}

	// Whether a walked name is looked up when the program runs, part by
	// part: a part or the key is computed, the name stands for a package
	// as a value, or its parts, though written out, lead where only the
	// running program knows the way (a package with variables after
	// another part, a frame after a step to another scope). Every other
	// name is settled while the code is generated.
	static func walksAtRunTime(_ term: PseudoPackageTerm) -> Bool {
		if callerContextCount(of: term) > 0 {
			return false
		}
		var written: [String] = []
		for step in term.steps {
			guard case .name(let part, _) = step else {
				return true
			}
			written.append(part)
		}
		guard case .name(let key, _)? = term.key else {
			return true
		}
		if term.sigil == nil {
			// A package of the language asked for by its name
			// (`::.<MY>`) is that package as a value.
			if Parser.pseudoPackages.contains(key) {
				return true
			}
			if written.count == 1, framePseudoPackages.contains(written[0]),
				!(key.unicodeScalars.first.map { Sigil(scalar: $0) != nil } ?? true)
			{
				// A name without a sigil in a calling frame (a constant,
				// a type): only the frame knows what it has.
				return true
			}
			if !term.adverbs.isEmpty {
				// An adverb that shapes the answer, and a question about
				// a variable of a scope or a frame, are answered when
				// the program runs. A question about a type, and one
				// about a variable of a package, are settled here.
				let onlyAsks = term.adverbs.allSatisfy { $0.key == "exists" || $0.key == "delete" }
				let hasSigil = key.unicodeScalars.first.map { Sigil(scalar: $0) != nil } ?? false
				let isOfPackage = written.first.map { stashPseudoPackages.contains($0) } ?? false
				if !onlyAsks || (hasSigil && !isOfPackage) {
					return true
				}
			}
			// A package nothing has declared where the name is written
			// (`Foo::<Bar>`) is found when the program runs.
			if written.count == 1, !Parser.pseudoPackages.contains(written[0]) {
				return true
			}
			// One package and one name is a lookup the rest of the
			// generator knows.
			if written.count > 1 {
				return true
			}
		} else if !term.adverbs.isEmpty {
			return true
		}
		var hasMoved = false
		var isAtFrame = false
		for (index, part) in written.enumerated() {
			if stashPseudoPackages.contains(part) {
				if index > 0 {
					return true
				}
			} else if part == compilingPackageName {
				// Alone it stands for the scope the name is written in,
				// which is settled here; with other parts it is refused
				// when the name runs.
				if written.count > 1 {
					return true
				}
			} else if part == "CLIENT" {
				return true
			} else if framePseudoPackages.contains(part) {
				if hasMoved {
					return true
				}
				isAtFrame = true
			} else if scopePseudoPackages.contains(part) {
				if part != "MY" && part != "LEXICAL" {
					hasMoved = true
				}
			} else if hasMoved || isAtFrame {
				return true
			}
		}
		return false
	}

	// Whether a walked name without a key stands for a package as a
	// value: every part is written out and names a package of the
	// language itself (`MY::`, `OUTER::OUTER::`, `::`). In any other name
	// without a key the last part is the name looked up (`::($name)`,
	// `Foo::($part)`).
	static func standsForPackage(_ term: PseudoPackageTerm) -> Bool {
		guard term.sigil == nil, term.key == nil else {
			return false
		}
		for step in term.steps {
			guard case .name(let part, _) = step, Parser.pseudoPackages.contains(part) else {
				return false
			}
		}
		return true
	}

	// Whether a walked name without a sigil and without a key is written
	// with two colons at its end and its last part written out (`Foo::`,
	// `Foo::.keys`): the package that part names, as a value. Without
	// the colons the same parts name what the package holds (`::Foo`).
	func endsInPackage(_ term: PseudoPackageTerm) -> Bool {
		guard term.sigil == nil, term.key == nil, case .name? = term.steps.last else {
			return false
		}
		return term.namesPackage
	}

	// `::Name`, one name written out behind two colons: a name nothing
	// knows is refused while the unit is compiled. A name with a package
	// in front, a computed part, a key or a sigil is found, or missed,
	// when the program runs, and so is every name of a unit that loads
	// modules at run time and of code that runs while the unit is read.
	// A text compiled while a program runs is a unit like any other.
	//
	// What the name may stand for: a type, a type parameter, a name
	// without a sigil or a routine of the scopes around, a package, and
	// whatever the runtime has under the name from code that ran before.
	@inline(never)
	mutating func refuseUnknownWrittenName(_ term: PseudoPackageTerm, _ runtime: inout Runtime) throws {
		guard term.sigil == nil, term.twigil == nil, term.key == nil, !term.namesPackage, term.adverbs.isEmpty, term.steps.count == 1,
			case .name(let name, _) = term.steps[0], !Parser.pseudoPackages.contains(name),
			compileTimeScope == nil || isEvaluatedText, !environment.loadsAtRunTime
		else {
			return
		}
		let scope = lexicalScope
		if typeID(named: name, runtime) != nil || runtime.findType(named: name) != nil || environment.isTypeCapture(named: name, from: scope)
			|| environment.role(of: name, from: scope) != nil || environment.role(of: "&" + name, from: scope) != nil
			|| environment.packagePrefix(ofPackageNamed: name, from: scope) != nil
			|| environment.typeNamed(byConstant: name, from: scope) != nil || environment.enumOfImportedKey(name, from: scope) != nil
		{
			return
		}
		var around: ScopeID? = scope
		while let current = around {
			if environment.typeCaptures(in: current).contains(name) {
				return
			}
			around = environment.parent(of: current)
		}
		if runtime.existingGlobalVariable(name) != nil || runtime.existingGlobalVariable("&" + name) != nil || runtime.isKnownPackage(name)
			|| runtime.declaredPackageType(named: name) != nil || runtime.loadedModulePackage(named: name) != nil
			|| runtime.findRoutine(name) != nil
		{
			return
		}
		throw SyntaxError(
			.custom(
				typeName: "X::NoSuchSymbol",
				fields: [SyntaxError.Field("symbol", .string(name))],
				message: "No such symbol '\(name)'"),
			at: term.range.lowerBound,
			in: source)
	}

	// A walked name as a term: what it stands for, as it is.
	@inline(never)
	mutating func emitWalkedName(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		guard case .pseudoPackage(let term) = expression.kind else {
			throw internalError("Not a name looked up through packages", at: expression.range.lowerBound)
		}
		let position = term.range.lowerBound
		let callers = CodeGenerator.callerContextCount(of: term)
		if callers >= 1 {
			if callers == 1 {
				try emitCallerContext(at: position, into: target, &runtime)
			} else {
				try emitCallerChain(at: position, into: target, &runtime)
			}
			// What the calling place handed over, as a package: its
			// variables under their names. A text compiled when the
			// program runs still takes it for the context it was made
			// from.
			if let native = runtime.findRoutine(Runtime.contextPackageRoutineName) {
				let mark = nextRegister
				let window = try allocate(at: position)
				builder.emit(.move, window, target)
				builder.emitCallNative(native, window, argumentCount: 1)
				builder.emit(.move, target, window)
				release(to: mark)
			}
			return
		}
		try refuseUnknownWrittenName(term, &runtime)
		if CodeGenerator.walksAtRunTime(term) {
			if compileTimeScope != nil, let named = variableNamedByText(term, &runtime) {
				// In code that runs while the program is read nothing
				// hands the names of the program over: a text written
				// out that names a variable is that variable.
				try emitExpression(Expr(kind: .variable(named), range: expression.range), into: target, &runtime)
				return
			}
			try emitNameWalk(term, binding: nil, into: target, &runtime)
			return
		}
		switch CodeGenerator.staticForm(of: term) {
		case .variable(let named)?:
			try emitExpression(Expr(kind: .variable(named), range: term.range), into: target, &runtime)
		case .lookup(let lookup)?:
			try emitPackageLookup(lookup, at: term.range.lowerBound, into: target, &runtime)
		case nil:
			throw unsupportedWalkedName(term)
		}
	}

	// `$OUTER::OUTER::x := value` and its kin, written as a walked name.
	@inline(never)
	mutating func emitWalkedNameBinding(_ term: PseudoPackageTerm, _ binding: Binding, into target: Register, _ runtime: inout Runtime) throws {
		if CodeGenerator.walksAtRunTime(term) {
			guard term.adverbs.isEmpty else {
				throw unsupportedWalkedName(term)
			}
			try emitNameWalk(term, binding: binding.value, into: target, &runtime)
			return
		}
		switch CodeGenerator.staticForm(of: term) {
		case .variable(let named)?:
			var plain = binding
			plain.target = Expr(kind: .variable(named), range: term.range)
			try emitBinding(plain, into: target, &runtime)
		case .lookup(let lookup)?:
			if try emitStashPackageLookupBinding(lookup, binding, into: target, &runtime) {
				// `OUR::<$x> := …`, `GLOBAL::<$x> := …`: a variable of a
				// package.
				return
			}
			try emitPseudoPackageLookupBinding(lookup, binding, into: target, &runtime)
		case nil:
			throw unsupportedWalkedName(term)
		}
	}

	// A walked name looked up when the program runs
	// (`Runtime.walkedNameRoutineName`). The place hands over the names it
	// can see with what each stands for now, and the view of its scope;
	// the parts written out go as texts, the computed ones as what their
	// expressions give. With `binding`, the variable the name stands for
	// is bound to what that expression gives.
	//
	// A unit of the library hands over no names: a name computed there
	// means a type or a routine everybody knows.
	@inline(never)
	mutating func emitNameWalk(_ term: PseudoPackageTerm, binding: Expr?, into target: Register, _ runtime: inout Runtime) throws {
		let position = term.range.lowerBound
		guard let native = runtime.findRoutine(Runtime.walkedNameRoutineName) else {
			throw notYetImplemented("Names looked up when the program runs", at: position)
		}
		var words: [String] = []
		if case .words(let written)? = term.key {
			words = written
		}
		// What is asked.
		var operation = "r"
		var question: PairLiteral? = nil
		// How what is found comes back: as the key, the value, both or a
		// pair, and only for a name that stands for something.
		var shape = ""
		for adverb in term.adverbs {
			if adverb.key == CodeGenerator.storeMark {
				operation = "w"
			} else if question == nil, shape.isEmpty, adverb.key == "exists" || adverb.key == "delete" {
				question = adverb
			} else if question == nil, shape.isEmpty, CodeGenerator.shapingAdverbs.contains(adverb.key),
				CodeGenerator.isWrittenTrue(adverb.value)
			{
				shape = adverb.key
			} else {
				throw unsupportedWalkedName(term)
			}
		}
		if !words.isEmpty || !shape.isEmpty {
			// Several names at once, and a shaped answer, are read:
			// nothing is stored, bound or removed through them.
			guard binding == nil, operation == "r", question?.key != "delete", term.key != nil else {
				throw unsupportedWalkedName(term)
			}
			if let question, !words.isEmpty, !CodeGenerator.isWrittenTrue(question.value) {
				throw unsupportedWalkedName(term)
			}
		}
		if binding != nil {
			operation = "b"
		} else if let question {
			operation = question.key == "exists" ? "e" : "d"
		} else if CodeGenerator.standsForPackage(term) || endsInPackage(term) {
			operation = "s"
		}
		if term.key != nil {
			operation += "k"
		}
		if !words.isEmpty || !shape.isEmpty {
			operation += "/" + shape + "/" + String(max(words.count, 1))
		}
		// The parts: those written out one after the other go as one
		// text, so a name of a hundred written parts is one argument.
		enum Part {
			case text(String)
			case computed(Expr)
		}
		var parts: [Part] = []
		var run: [String] = []
		for step in term.steps {
			switch step {
			case .name(let part, _):
				run.append(part)
			case .computed(let expression):
				if !run.isEmpty {
					parts.append(.text(run.joined(separator: "::")))
					run = []
				}
				parts.append(.computed(expression))
			}
		}
		if !run.isEmpty {
			parts.append(.text(run.joined(separator: "::")))
		}
		switch term.key {
		case .name(let key, _)?:
			parts.append(.text(key))
		case .computed(let expression)?:
			parts.append(.computed(expression))
		case .words(let written)?:
			for word in written {
				parts.append(.text(word))
			}
		case nil:
			break
		}
		var package = packagePrefix(of: lexicalScope)
		if package.hasSuffix("::") {
			package.removeLast(2)
		}
		if package.isEmpty {
			package = Runtime.globalPackageName
		}
		let mark = nextRegister
		let flag = try allocate(at: position)
		let window = try allocate(parts.count + 6, at: position)
		if let binding {
			// The value as it is: a container makes both names one
			// variable.
			try emitExpression(binding, into: window.advanced(by: 5), &runtime)
		} else {
			builder.emit(.loadNil, window.advanced(by: 5))
		}
		for (index, part) in parts.enumerated() {
			let register = window.advanced(by: index + 6)
			switch part {
			case .text(let text):
				builder.emit(.loadConst, register, builder.constant(string: text))
			case .computed(let expression):
				try emitValue(expression, into: register, &runtime)
			}
		}
		if extendsCoreTypes {
			builder.emit(.loadNil, window)
		} else {
			try emitContext(into: window, at: position, &runtime)
		}
		if keepsScopeViews, let location = locate(Runtime.scopeViewVariableName) {
			emitLoad(location, into: window.advanced(by: 1))
		} else {
			builder.emit(.loadNil, window.advanced(by: 1))
		}
		builder.emit(.loadConst, window.advanced(by: 2), builder.constant(string: operation))
		let prefix = (term.sigil?.rawValue ?? "") + (term.twigil?.rawValue ?? "")
		builder.emit(.loadConst, window.advanced(by: 3), builder.constant(string: prefix))
		builder.emit(.loadConst, window.advanced(by: 4), builder.constant(string: package))
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: parts.count + 6)
		builder.emit(.move, target, window)
		if let question {
			// The adverb is computed, and may turn the question round
			// (`:!exists`).
			guard question.key == "exists", words.isEmpty else {
				release(to: mark)
				return
			}
			let done = builder.newLabel()
			try emitValue(question.value, into: flag, &runtime)
			builder.emitJump(.jumpIfTrue, flag, to: done)
			builder.emit(.not, target, target)
			builder.bind(done)
		} else if handsContainersOut && binding == nil && words.isEmpty && shape.isEmpty && (operation.hasPrefix("r") || operation.hasPrefix("w")) {
			builder.emit(.handOut, target)
		}
		release(to: mark)
	}

	// `MY`, `OUTER`, `CALLER` and their kin written as a bare word: the
	// package as a value, as where two colons follow the word. Returns
	// false, having emitted nothing, for any other name and for a name
	// the program has given a type.
	@inline(never)
	mutating func emitPseudoPackageWord(_ name: Name, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard name.parts.count == 1, Parser.pseudoPackages.contains(name.text), typeID(named: name.text, runtime) == nil else {
			return false
		}
		if name.text == "OUR" || name.text == Runtime.globalPackageName {
			// A package with variables of its own is itself: the one the
			// place stands in, or the one everything without a package
			// belongs to.
			var package = name.text == "OUR" ? packagePrefix(of: lexicalScope) : ""
			if package.hasSuffix("::") {
				package.removeLast(2)
			}
			if package.isEmpty {
				package = Runtime.globalPackageName
			}
			var type = typeID(named: package, runtime)
			if type == nil {
				do {
					type = try runtime.packageObjectType(named: package)
				} catch {
					throw notYetImplemented("The package '\(package)' as a value", at: position)
				}
			}
			guard let type else {
				return false
			}
			builder.emit(.loadConst, target, builder.constant(typeObject: type))
			return true
		}
		let range = SourceRange(position, position)
		let term = PseudoPackageTerm(sigil: nil, twigil: nil, steps: [.name(name.text, range)], key: nil, range: range)
		try emitWalkedName(Expr(kind: .pseudoPackage(term), range: range), into: target, &runtime)
		// The word itself is a type of that name; the package of this
		// place is what the type answers `WHO` with.
		if let native = runtime.findRoutine(Runtime.packageWordRoutineName) {
			let mark = nextRegister
			let window = try allocate(2, at: position)
			builder.emit(.loadConst, window, builder.constant(string: name.text))
			builder.emit(.move, window.advanced(by: 1), target)
			builder.emitCallNative(native, window, argumentCount: 2)
			builder.emit(.move, target, window)
			release(to: mark)
		}
		return true
	}

	// MARK: A name in angle brackets

	// `MY::<$x>`, `OUTER::<$x>`, `CALLER::<$x>`, `MY::<Type>`. Returns
	// false, having emitted nothing, for a lookup that is left to the
	// code that knows the routines of the library.
	@inline(never)
	mutating func emitPseudoPackageLookup(_ lookup: PackageLookup, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		let package = lookup.package.text
		guard CodeGenerator.scopePseudoPackages.contains(package) || CodeGenerator.framePseudoPackages.contains(package) else {
			return false
		}
		if package == CodeGenerator.corePackageName, lookup.symbol.hasPrefix("&"), !coreBoundNames.contains(lookup.symbol) {
			return false
		}
		guard let resolution = try pseudoResolution(of: lookup) else {
			// A name without a sigil: a type the place knows.
			guard package == "MY" || package == "LEXICAL" else {
				throw notYetImplemented("Names without a sigil in the pseudo-package '\(package)'", at: position)
			}
			if let type = typeID(named: lookup.symbol, from: lexicalScope, runtime) {
				let pooled = builder.constant(typeObject: type)
				builder.emit(.loadConst, target, pooled)
				return true
			}
			if locate(lookup.symbol) != nil || environment.declaringScope(of: lookup.symbol, from: lexicalScope) != nil {
				// A name the program declared without a sigil: a
				// constant, a term, a value of an enumeration.
				try emitTermName(lookup.symbol, at: position, into: target, &runtime)
				return true
			}
			guard try emitNoSuchSymbol(lookup.symbol, at: position, into: target, &runtime) else {
				throw notYetImplemented("Names without a sigil in the pseudo-package '\(package)'", at: position)
			}
			return true
		}
		try emitPseudoRead(resolution, range: lookup.symbolRange, into: target, &runtime)
		return true
	}

	// A name without a sigil that nothing known while the code is
	// generated stands for: it is looked up once more when the code runs,
	// from the place it is written in, and what comes back for a name
	// that still stands for nothing is the failure that says so, which
	// is thrown only when it is used. Returns false, having emitted
	// nothing, in a runtime without the routine that looks names up.
	@inline(never)
	mutating func emitNoSuchSymbol(_ symbol: String, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard runtime.findRoutine(Runtime.walkedNameRoutineName) != nil else {
			return false
		}
		let range = SourceRange(position, position)
		let term = PseudoPackageTerm(
			sigil: nil, twigil: nil, steps: [], key: .name(symbol, isWritten: false), namesPackage: true, range: range)
		try emitNameWalk(term, binding: nil, into: target, &runtime)
		return true
	}

	// What the name of such a lookup stands for; nil for a name without
	// a sigil.
	func pseudoResolution(of lookup: PackageLookup) throws -> PseudoResolution? {
		guard let variable = CodeGenerator.variable(named: lookup.symbol, range: lookup.symbolRange) else {
			return nil
		}
		let path = PseudoPath(steps: [lookup.package.text], rest: [variable.name])
		let resolved = try resolvePseudoPath(path, sigil: variable.sigil, twigil: variable.twigil, range: lookup.symbolRange)
		if case .core(let key) = resolved, coreBoundNames.contains(key) {
			return try coreBindingResolution(key, range: lookup.symbolRange)
		}
		return resolved
	}

	// `MY::<$x> := value` and its kin.
	@inline(never)
	mutating func emitPseudoPackageLookupBinding(_ lookup: PackageLookup, _ binding: Binding, into target: Register, _ runtime: inout Runtime) throws {
		let position = binding.operatorRange.lowerBound
		let package = lookup.package.text
		guard lookup.adverbs.isEmpty,
			CodeGenerator.scopePseudoPackages.contains(package) || CodeGenerator.framePseudoPackages.contains(package),
			let resolution = try pseudoResolution(of: lookup)
		else {
			throw notYetImplemented("Binding to a name of the pseudo-package '\(package)'", at: position)
		}
		try emitPseudoBinding(resolution, named: lookup.symbol, binding, into: target, &runtime)
	}
}
