// The code generator: classes that are built before their scope is entered.
//
// A class gets its methods at the entry of the scope it is declared in, and
// a body written with `augment` gives its methods to the type at the entry
// of the scope it stands in. The entry of the unit reaches the declarations
// that stand in the unit itself and in the blocks of packages and classes
// nested there. A declaration anywhere else (in a routine, in a method, in
// a block) waits for its scope, which may never be entered, although the
// type is known to the whole unit from its first statement on.
//
// Such a declaration is built ahead as far as that can be done without its
// scope: the methods, accessors and default values whose code captures
// nothing of the code around them are remembered while they are generated
// in their usual place, and the unit gives them to the type before its
// first statement, in a section of its own behind the statements (the unit
// goes there and back, as it does for `INIT`). A closure of code without
// captures is the same wherever it is made, so the very code objects are
// used again and nothing is compiled twice.
//
// When the scope of the declaration is entered later, everything happens
// as if nothing had been built ahead. A class is begun again and gets all
// its members, also those that capture variables of that scope. A body
// that adds to a type gives its methods again: the runtime takes a method
// made of the same code as the one the type has for that method.
//
// Until then a member that captures something is missing from the type.
// A declaration is left alone altogether when building it takes more than
// members without captures: roles to compose, traits of the program, a
// dispatcher declared with `proto`, regexes, or attributes the class is
// told more about than their accessor and default value.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// A member remembered for the section: the arguments of the call that
	// gives it to its type.
	struct EarlyMember {
		var native: NativeID
		var type: TypeID
		var name: String?
		var index: Int?
		var function: CompiledFunction
		var position: Int
	}

	// What one declaration gives its type ahead of its scope.
	struct EarlyBuild {
		// The class, or the type a body adds to.
		var type: TypeID
		// The declaration is a body written with `augment`: the type is
		// complete, and is neither begun nor composed.
		var isAugmenting: Bool
		// Where the name stands in the declaration.
		var position: Int
		// Something of the declaration can only be done in its scope.
		var isSpoiled = false
		var members: [EarlyMember] = []
	}

	// Tells whether the entry of the unit does not reach a declaration
	// whose body is the given scope: something other than the block of a
	// package or the body of a class stands between the two.
	func standsApart(_ body: ScopeID) -> Bool {
		var next = environment.parent(of: body)
		while let scope = next, scope != environment.unitScope {
			switch environment.kind(of: scope) {
			case .some(.package), .some(.classBody):
				break
			default:
				return true
			}
			next = environment.parent(of: scope)
		}
		return false
	}

	// Finds the declarations of the unit that are built ahead of their
	// scope. Done before any code is generated: the unit has to know
	// whether it needs the section. The classes and the bodies written
	// with `augment` are those of the whole unit, as they were found when
	// the classes were declared.
	@inline(never)
	mutating func findRemoteTypes(classes: [ClassDeclaration], augmentations: [TypeAugmentation]) {
		for index in classes.indices where standsApart(classes[index].body.scope) {
			remoteTypePlaces.insert(classes[index].nameRange.lowerBound)
		}
		for index in augmentations.indices where standsApart(augmentations[index].body.scope) {
			remoteTypePlaces.insert(augmentations[index].nameRange.lowerBound)
		}
	}

	// Starts remembering the members of a class that is built ahead.
	// Returns nil for a class that is not: one the entry of the unit
	// reaches, one nobody can name outside of its scope, and one that
	// needs more than its members.
	@inline(never)
	mutating func openEarlyBuild(of declaration: ClassDeclaration, _ type: TypeID, _ runtime: borrowing Runtime) -> Int? {
		let position = declaration.nameRange.lowerBound
		guard remoteTypePlaces.contains(position), !earlyBuilds.contains(where: { $0.position == position }),
			declaration.scope != .my, declaration.name != ClassDeclaration.anonymousName, !declaration.isGrammar,
			// A class a metaclass of the program builds is given its
			// members where the body runs, each through the metaclass.
			declaration.declarator == nil,
			declaration.roles.isEmpty, declaration.customTraits.isEmpty, announcedClassTraits[position] == nil,
			roleParents[position] == nil, announcedClassRoles[position] == nil
		else {
			return nil
		}
		for parent in runtime.types.parents(of: type) where runtime.builtinRoleCompanion(of: parent) != nil {
			// A parent that is a role of the runtime is given its methods
			// in the scope of the class.
			return nil
		}
		earlyBuilds.append(EarlyBuild(type: type, isAugmenting: false, position: position))
		return earlyBuilds.count - 1
	}

	// The same for a body written with `augment`.
	@inline(never)
	mutating func openEarlyBuild(of augmentation: TypeAugmentation, _ type: TypeID) -> Int? {
		let position = augmentation.nameRange.lowerBound
		guard remoteTypePlaces.contains(position), !earlyBuilds.contains(where: { $0.position == position }),
			augmentation.roles.isEmpty
		else {
			return nil
		}
		earlyBuilds.append(EarlyBuild(type: type, isAugmenting: true, position: position))
		return earlyBuilds.count - 1
	}

	// Remembers a method or an accessor that was just given to its type,
	// when the declaration it belongs to is built ahead and the code
	// captures nothing. `type` is nil in the body of a role, which is none.
	mutating func noteEarlyMember(
		_ native: NativeID,
		_ type: TypeID?,
		name: String,
		_ function: CompiledFunction,
		at position: Int,
		_ runtime: borrowing Runtime
	) {
		guard let record = recordingEarly, let type, runtime.heap.captureCount(of: function.code) == 0 else {
			return
		}
		earlyBuilds[record].members.append(
			EarlyMember(native: native, type: type, name: name, index: nil, function: function, position: position))
	}

	// Remembers the default value of an attribute the same way. One that
	// captures something keeps the whole declaration from being built
	// ahead: an object made without it would silently lack the value.
	mutating func noteEarlyDefault(of type: TypeID, index: Int, _ function: CompiledFunction, at position: Int, _ runtime: borrowing Runtime) {
		guard let record = recordingEarly else {
			return
		}
		guard runtime.heap.captureCount(of: function.code) == 0 else {
			earlyBuilds[record].isSpoiled = true
			return
		}
		earlyBuilds[record].members.append(
			EarlyMember(
				native: runtime.classIntrinsics.setAttributeDefault, type: type, name: nil, index: index, function: function,
				position: position))
	}

	// The declaration whose members are being generated needs its scope
	// for something: it is not built ahead.
	mutating func spoilEarlyBuild() {
		if let record = recordingEarly {
			earlyBuilds[record].isSpoiled = true
		}
	}

	// The section of the unit that builds ahead what was remembered, in the
	// order the declarations were generated, which puts a class behind its
	// parents. A class one of whose parents waits for its scope waits with
	// it, and so does a body that adds to such a class.
	@inline(never)
	mutating func emitEarlySection(_ runtime: inout Runtime) throws {
		var remote: Set<TypeID> = []
		for place in remoteTypePlaces {
			if let type = classTypes[place] {
				remote.insert(type)
			}
		}
		var built: Set<TypeID> = []
		for build in earlyBuilds where !build.isSpoiled {
			if build.isAugmenting {
				guard !remote.contains(build.type) || built.contains(build.type) else {
					continue
				}
			} else {
				var parentsExist = true
				for parent in runtime.types.parents(of: build.type) where remote.contains(parent) && !built.contains(parent) {
					parentsExist = false
				}
				guard parentsExist else {
					continue
				}
				setLine(build.position)
				try emitClassCall(runtime.classIntrinsics.beginClass, build.type, at: build.position)
			}
			for member in build.members {
				setLine(member.position)
				try emitClassCall(
					member.native, member.type, name: member.name, index: member.index, function: member.function,
					at: member.position)
			}
			if !build.isAugmenting {
				setLine(build.position)
				try emitClassCall(runtime.classIntrinsics.composeClass, build.type, at: build.position)
				built.insert(build.type)
			}
		}
	}
}
