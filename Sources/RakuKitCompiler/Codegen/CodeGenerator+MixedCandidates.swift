// The code generator: names of a class that candidates cannot share.
//
// A name of a class stands for one method, or for a set of candidates, and
// the candidates are all methods or all submethods. The parser refuses a
// class that breaks the first rule in its own body; the methods the roles of
// the class bring are known here.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// The names of the methods a class gets from its body and its roles,
	// by what each declaration says. Methods declared with `my` or `our`
	// and private ones are not among them: they share no names with the
	// others.
	struct MethodNames {
		var single: Set<String> = []
		var multi: Set<String> = []
		var proto: Set<String> = []

		mutating func add(_ statements: [Statement]) {
			for method in TreeSurvey.methods(in: statements)
			where (method.scope == nil || CodeGenerator.isPackageMulti(method)) && !method.isPrivate && method.keyword == .method {
				guard let name = method.name else {
					continue
				}
				switch method.multiplicity {
				case .single:
					// A role that only asks for a method brings none.
					if !CodeGenerator.isStub(method) {
						single.insert(name)
					}
				case .multi:
					if !CodeGenerator.isStub(method) {
						multi.insert(name)
					}
				case .proto:
					proto.insert(name)
				}
			}
		}
	}

	// Adds the methods a role brings, those of the roles it does included.
	// Nothing is known about a role with several candidates, or one
	// declared elsewhere.
	@inline(never)
	func addMethodNames(of role: TypeID, to names: inout MethodNames, depth: Int = 0, _ runtime: borrowing Runtime) {
		guard let declarations = roleDeclarations[role.raw], declarations.count == 1, depth < 32 else {
			return
		}
		names.add(declarations[0].body.statements)
		for done in declarations[0].roles {
			if let inner = roleGroup(done, from: declarations[0].body.scope, runtime) {
				addMethodNames(of: inner, to: &names, depth: depth + 1, runtime)
			}
		}
	}

	// Refuses a class in which a name belongs to a method declared alone
	// and to a candidate, one of the two brought by a role, and one that
	// declares candidates of a name both as methods and as submethods. A
	// `proto` in the class takes the name over whatever a role brings.
	@inline(never)
	func refuseMixedCandidates(of declaration: ClassDeclaration, _ type: TypeID, from outer: ScopeID, _ runtime: borrowing Runtime) throws {
		// The units the runtime starts with are asked nothing.
		guard !extendsCoreTypes else {
			return
		}
		var kinds: [String: MethodKeyword] = [:]
		for method in TreeSurvey.methods(in: declaration.body.statements)
		where method.multiplicity == .multi && method.scope == nil && !method.isPrivate {
			guard let name = method.name else {
				continue
			}
			if let earlier = kinds[name], earlier != method.keyword {
				throw duplicateMethod(
					name, keyword: method.keyword.rawValue, packageName: runtime.types.name(of: type),
					at: method.nameRange?.lowerBound ?? method.body.range.lowerBound)
			}
			kinds[name] = method.keyword
		}
		guard !declaration.roles.isEmpty else {
			return
		}
		var names = MethodNames()
		names.add(declaration.body.statements)
		for written in declaration.roles {
			if let role = roleGroup(composedRole(written, from: outer, runtime), from: outer, runtime) {
				addMethodNames(of: role, to: &names, runtime)
			}
		}
		for name in names.multi.sorted() where names.single.contains(name) && !names.proto.contains(name) {
			throw SyntaxError(
				.adHoc(
					payload: "Cannot have a multi candidate for '\(name)' when an only method is also in the package '\(runtime.types.name(of: type))'"),
				at: declaration.nameRange.lowerBound, in: source)
		}
	}
}
