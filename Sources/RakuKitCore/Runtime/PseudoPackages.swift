// Variables found by name in the frames of the callers, and the variables
// of the package of the process: what `CALLER::`, `CALLERS::`, `DYNAMIC::`
// and `PROCESS::` need when the program runs.
//
// Frames know no names. A code object lists the variables of its frames
// (`DynamicInfo`): the dynamic ones, which a lookup of `$*x` walks, and
// behind them every other variable, which only the lookups here read. A
// frame waits in a call, and the frame above it knows where: that position
// tells which of the listed variables are in scope. Nothing here costs a
// program that does not ask.

extension DescriptorFlags {
	/// The container belongs to a variable declared `is dynamic`, or to
	/// an element of an array or a hash declared so. The mark changes
	/// nothing about what the container takes: a store never looks at it.
	public static let dynamic = DescriptorFlags(rawValue: 1 << 13)
}

extension Runtime {
	/// The name of the routine that finds a variable in the frames of the
	/// callers. No program can write the name.
	///
	/// Two arguments, or three. The steps from the running frame, one
	/// letter each: `C` for the frame that called (`CALLER::`), `S` and
	/// `D` for a search through all the frames that called, nearest first
	/// (`CALLERS::`, `DYNAMIC::`). Then the name with its sigil. With a
	/// third argument the variable found is bound to it, as it is, and
	/// the argument is the result.
	///
	/// The last step decides what is found. After `C`: a variable of that
	/// one frame that is in scope where the frame waits; one that is not
	/// dynamic fails with `X::Caller::NotDynamic`. After `S` and `D`: the
	/// nearest dynamic variable of that name. `Nil` when there is none,
	/// and when a step leads past the outermost frame or through code
	/// that is not written in the language.
	public static let frameVariableRoutineName = "variable of a calling frame"

	/// The name of the routine that gives a variable of the package of
	/// the process (`$PROCESS::NAME`). One argument: the symbol of the
	/// name with sigil and the twigil `*`, as an `Int`. The variable is
	/// the one a dynamic lookup of that name ends at when no frame
	/// declares it, and is made when nothing has made it yet. No program
	/// can write the name.
	public static let processPackageVariableRoutineName = "variable of the process package"

	/// The name of the routine that refuses a variable asked for through
	/// `CALLER::` that is not dynamic, where the compiler has found the
	/// variable itself. One argument: the name with its sigil. Always
	/// fails with `X::Caller::NotDynamic`. No program can write the name.
	public static let notDynamicRoutineName = "variable that is not dynamic"

	// Registers the routines of this file. Called last among the routines
	// of the core, so that the others keep their numbers.
	mutating func installPseudoPackages() {
		registerRoutine(Runtime.frameVariableRoutineName, CorePseudoPackages.frameVariable)
		registerRoutine(Runtime.processPackageVariableRoutineName, CorePseudoPackages.processPackageVariable)
		registerRoutine(Runtime.notDynamicRoutineName, CorePseudoPackages.notDynamic)
		registerRoutine(Runtime.dynamicVariableRoutineName, CorePseudoPackages.dynamicVariable)
		addMethod("dynamic", to: .scalar, CorePseudoPackages.scalarDynamic)
		addMethod("dynamic", to: .array, CorePseudoPackages.elementsDynamic)
		addMethod("dynamic", to: .hash, CorePseudoPackages.elementsDynamic)
		registerRoutine(Runtime.scopeViewRoutineName, CorePseudoPackages.scopeView)
		registerRoutine(Runtime.frameScopeVariableRoutineName, CorePseudoPackages.frameScopeVariable)
		installWalkedNames()
	}

	/// The name of the routine behind `is dynamic` on a variable. One
	/// argument: the variable as it is, a container, an array or a hash;
	/// see ``markDynamic(_:)``. No program can write the name.
	public static let dynamicVariableRoutineName = "variable made dynamic"

	/// Marks a variable as declared dynamic: `.VAR.dynamic` answers true
	/// for it from now on.
	///
	/// A scalar variable gets a descriptor of its own that carries the
	/// mark. An array or a hash gets one for its elements, so that every
	/// element made from now on carries it as well, and so does the
	/// array or the hash itself. What the variable holds, its constraint
	/// and its default stay as they are. A variable that carries the mark
	/// already, and anything that is no variable, is left alone.
	///
	/// - Parameter target: The variable as it is: the container of a
	///   scalar variable, an array or a hash.
	public mutating func markDynamic(_ target: Value) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(target)
		if target.isContainer {
			let old = heap.field(target.ref, ScalarLayout.descriptor)
			guard old.isObject, heap.typeID(of: old) == .containerDescriptor else {
				return
			}
			let flags = DescriptorFlags(rawValue: heap.aux(of: old.ref))
			// The stand-in of an element and an attribute without a
			// value settle on another descriptor later, which is the
			// one that would have to carry the mark.
			guard !flags.contains(.dynamic), flags.isDisjoint(with: [.vivifying, .uninitialized]) else {
				return
			}
			// The old descriptor is alive through the container.
			let made = dynamicDescriptor(like: old.ref)
			heap.setField(target.ref, ScalarLayout.descriptor, .object(made))
			return
		}
		guard target.isObject, heap.isDefined(target), !heap.isPacked(target) else {
			return
		}
		if heap.isArray(target) {
			let old = elementDescriptor(target.ref)
			if !DescriptorFlags(rawValue: heap.aux(of: old)).contains(.dynamic) {
				// Alive through the array, or the one every array
				// without a descriptor of its own shares.
				let made = dynamicDescriptor(like: old)
				heap.setField(target.ref, ListLayout.descriptor, .object(made))
			}
		} else if heap.isHash(target) {
			let old = hashElementDescriptor(target.ref)
			if !DescriptorFlags(rawValue: heap.aux(of: old)).contains(.dynamic) {
				let made = dynamicDescriptor(like: old)
				heap.setField(target.ref, HashLayout.descriptor, .object(made))
			}
		}
	}

	/// Tells whether a variable carries the mark ``markDynamic(_:)``
	/// gives: the container of a scalar variable by its own descriptor,
	/// an array or a hash by the one of its elements.
	public func isMarkedDynamic(_ target: Value) -> Bool {
		var descriptor = Value.absent
		if target.isContainer {
			descriptor = .object(declaredDescriptor(of: target.ref))
		} else if target.isObject, heap.isDefined(target), !heap.isPacked(target) {
			if heap.isArray(target) {
				descriptor = .object(elementDescriptor(target.ref))
			} else if heap.isHash(target) {
				descriptor = .object(hashElementDescriptor(target.ref))
			}
		}
		guard descriptor.isObject, heap.typeID(of: descriptor) == .containerDescriptor else {
			return false
		}
		return DescriptorFlags(rawValue: heap.aux(of: descriptor.ref)).contains(.dynamic)
	}

	// MARK: The scopes around a frame

	/// The name a frame lists the view of each of its scopes under, in
	/// code that keeps such views. No variable of a program has a space
	/// in its name.
	public static let scopeViewVariableName = "scope view"

	/// The name of the routine that fills the view of a scope. No program
	/// can write the name.
	///
	/// A view says what one scope declares, by name, and which scope
	/// lies around it. It is made by code compiled to keep views, at the
	/// entry of each scope, and nothing else pays for it: a unit in
	/// which a name steps from a calling frame to a scope around it
	/// (`CALLER::OUTER::`), and the texts compiled from such a unit.
	///
	/// The arguments: the cell the scope keeps its view in; the
	/// description, lines with a line feed between them; the cell of the
	/// scope around, or `Nil`; then what each name of the description
	/// stands for, as it is. The first line of the description is the
	/// kind of the scope: `U` for the scope of a unit, `S` for what
	/// surrounds a unit that is compiled as a block of running code, `F`
	/// for the outermost scope of a function, `B` for a block that runs
	/// where it stands, in the frame of the scope around it. Every further line is a name with its sigil behind
	/// one character: `b` for a variable kept in a cell, `-` otherwise.
	public static let scopeViewRoutineName = "view of a scope"

	/// The name of the routine that finds a name in a scope around a
	/// calling frame. No program can write the name.
	///
	/// Four arguments, or five. The steps through the frames, one `C`
	/// for each frame up. The steps through the scopes from the block
	/// that frame waits in: `O` one scope out, `o` the same with a search
	/// through every scope further out, `U` the scope of the unit, `T`
	/// what surrounds the unit with a search further out, `M` no move and
	/// a search through every scope. The name with its sigil. What the
	/// library has under the name, or `Nil`: the answer when the steps
	/// or the search end outside of the program. With a fifth argument
	/// the variable found is bound to it.
	///
	/// `Nil` when the frame keeps no views, when a step leads nowhere and
	/// when no scope has the name.
	public static let frameScopeVariableRoutineName = "variable around a calling frame"

	/// Tells whether a name a frame lists was made up by the compiler:
	/// the view of a scope, and a variable declared without a name.
	public static func isUnwrittenName(_ name: String) -> Bool {
		name == scopeViewVariableName || name.dropFirst().hasPrefix("anon|")
	}

	// Tells whether a value is the view of a scope.
	func isScopeView(_ value: Value) -> Bool {
		value.isObject && heap.isList(value) && heap.isDefined(value) && heap.reifiedCount(value.ref) >= 2
	}

	// A slot of a view; absent behind its end.
	func scopeViewSlot(_ view: Value, _ index: Int) -> Value {
		let storage = heap.field(view.ref, ListLayout.storage)
		guard storage.isObject, index >= 0, index < heap.reifiedCount(view.ref) else {
			return .absent
		}
		return heap.field(storage.ref, index)
	}

	// The view of the scope around the scope of a view; absent when the
	// view is the outermost.
	func outerScopeView(_ view: Value) -> Value {
		let cell = scopeViewSlot(view, 1)
		guard cell.isContainer else {
			return .absent
		}
		let held = heap.decont(cell)
		return isScopeView(held) ? held : .absent
	}

	// The description of a view, line by line.
	func scopeViewLines(_ view: Value) -> [Substring] {
		let description = scopeViewSlot(view, 0)
		guard description.isObject, heap.isStr(description) else {
			return []
		}
		return heap.string(of: description).split(separator: "\n", omittingEmptySubsequences: false)
	}

	// The view of the scope of the unit a view belongs to: the view
	// itself or one around it. Absent when there is none.
	func unitScopeView(from view: Value) -> Value {
		var current = view
		while !current.isAbsent {
			if scopeViewLines(current).first == "U" {
				return current
			}
			current = outerScopeView(current)
		}
		return .absent
	}

	// Where a view has a name: the slot, and whether the slot holds a
	// cell around the variable.
	func scopeViewEntry(_ name: String, in view: Value) -> (slot: Int, isBoxed: Bool)? {
		var row = 0
		for line in scopeViewLines(view) {
			if row > 0, line.dropFirst() == name[...] {
				return (slot: row + 1, isBoxed: line.first == "b")
			}
			row += 1
		}
		return nil
	}

	// A descriptor with everything another has, and the mark of a dynamic
	// variable. The other is kept alive by the caller; the result is not
	// rooted.
	mutating func dynamicDescriptor(like old: ObjRef) -> ObjRef {
		let count = Int(heap.header(of: old).fieldCount)
		let flags = heap.aux(of: old) | DescriptorFlags.dynamic.rawValue
		let made = heap.allocate(type: .containerDescriptor, fieldCount: count, aux: flags)
		var index = 0
		while index < count {
			heap.setField(made, index, heap.field(old, index))
			index += 1
		}
		return made
	}

	// The failure of a lookup through `CALLER::` that met a variable not
	// declared as dynamic.
	mutating func callerNotDynamic(_ name: String) -> Raise {
		raise(
			ExceptionName("X::Caller::NotDynamic"),
			"Cannot access '\(name)' through CALLER, because it is not declared as dynamic",
			fields: [
				FaultField("symbol", .string(name)),
				FaultField("package", .string("CALLER")),
				FaultField("kind", .string("dynamic")),
			])
	}

	// Where a frame keeps a variable it lists under a name, and what the
	// list says about it.
	struct ListedVariable {
		// Index into the registers of the task.
		var slot: Int
		var isBoxed: Bool
		// False for a variable listed by name only.
		var isDynamic: Bool
	}

	// Whether a frame runs the unit of a text compiled while the program
	// ran. Such a unit is called from the place that had the text
	// compiled, like any code, but its caller is the routine of the
	// library that compiled it: a step to the caller ends there first.
	// The unit of a source is named after the source, and the source of
	// such a text has a name of its own kind.
	func isEvaluatedTextFrame(_ depth: Int) -> Bool {
		let code = heap.codeObject(of: task.pointee.frames[depth].callee)
		let file = heap.sourceName(ofCode: code)
		guard !file.isEmpty, heap.name(ofCode: code) == file else {
			return false
		}
		if let slash = file.lastIndex(of: "/") {
			return file[file.index(after: slash)...].hasPrefix("EVAL_")
		}
		return file.hasPrefix("EVAL_")
	}

	// The variable a frame lists under a name and has in scope where it
	// waits; nil when it has none. The dynamic variables come first in
	// the list, an inner scope before the scopes around it, so the first
	// match is the nearest. `depth` is below the running frame. Nothing
	// is allocated.
	func listedVariable(_ name: UInt32, inFrame depth: Int, dynamicOnly: Bool) -> ListedVariable? {
		let frames = task.pointee.frames
		let record = frames[depth]
		let info = heap.codePayload(heap.codeObject(of: record.callee))
		var count = Int(info.pointee.dynamicCount)
		if !dynamicOnly {
			count += info.pointee.owner.lexicalCount
		}
		// Where the frame waits: in the call in front of the address the
		// frame above it returns to. A frame that called code not written
		// in the language keeps no such address.
		var at = -1
		if let returnPC = frames[depth + 1].returnPC {
			at = (returnPC - UnsafePointer(info.pointee.entry.instructions)) - 1
		}
		var index = 0
		while index < count {
			let entry = info.pointee.dynamics[index]
			index += 1
			if entry.name != name {
				continue
			}
			let slot = Int(record.base) + Int(entry.register)
			var value = task.pointee.registers[slot]
			if entry.isBoxed != 0 {
				value = heap.decont(value)
			}
			if value.isAbsent {
				continue
			}
			let isDynamic = entry.isAlways & DynamicInfo.lexicalOnly == 0
			var inScope = entry.isAlways & DynamicInfo.always != 0
			if !inScope {
				if at >= 0 {
					inScope = at >= Int(entry.start) && at < Int(entry.end)
				} else if isDynamic {
					// The register tells: it holds a variable that
					// carries the name while the scope is entered.
					inScope = isVariable(value, named: symbols.name(of: Symbol(id: name)))
				}
			}
			if inScope {
				return ListedVariable(slot: slot, isBoxed: entry.isBoxed != 0, isDynamic: isDynamic)
			}
		}
		return nil
	}
}

enum CorePseudoPackages {
	// See `Runtime.dynamicVariableRoutineName`. The argument lies in a
	// register of the caller.
	static func dynamicVariable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1 else {
			throw runtime.fail(.invalidOperand, "The mark of a dynamic variable needs the variable")
		}
		runtime.markDynamic(arguments[0])
		return arguments[0]
	}

	// `.VAR.dynamic` of a scalar variable: true for one declared
	// `is dynamic` and for one written with the twigil `*`, which is
	// dynamic by its name.
	static func scalarDynamic(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let cell = CoreItemForms.scalar(runtime, arguments) else {
			return .bool(false)
		}
		let descriptor = runtime.declaredDescriptor(of: cell)
		if DescriptorFlags(rawValue: runtime.heap.aux(of: descriptor)).contains(.dynamic) {
			return .bool(true)
		}
		let name = runtime.heap.field(descriptor, DescriptorLayout.name)
		guard name.isObject, runtime.heap.isStr(name) else {
			return .bool(false)
		}
		return .bool(runtime.heap.string(of: name).dropFirst().first == "*")
	}

	// `.dynamic` of an array or a hash: what its elements are declared
	// as. A type object was declared as no variable.
	static func elementsDynamic(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 1 else {
			return .bool(false)
		}
		return .bool(runtime.isMarkedDynamic(runtime.heap.decont(arguments[0])))
	}

	// See `Runtime.scopeViewRoutineName`. The arguments lie in registers
	// of the caller.
	static func scopeView(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 3, arguments[0].isContainer else {
			throw runtime.fail(.invalidOperand, "The view of a scope needs a cell, a description and the scope around")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let view = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: arguments.count - 1))
		var index = 1
		while index < arguments.count {
			// A register nothing was put into yet reads as `Nil`.
			let value = arguments[index]
			runtime.listPush(view, value.isAbsent ? runtime.nilValue : value)
			index += 1
		}
		runtime.heap.setField(arguments[0].ref, ScalarLayout.value, view)
		return runtime.nilValue
	}

	// One step from a frame to its caller. Code a routine of the library
	// called (a text it compiled, a block it was handed) has that routine
	// as its caller: the step ends in the routine, which has no names,
	// with `depth` at the frame that called it, and the next step ends in
	// that frame. False when nothing called the frame.
	static func stepToCaller(_ depth: inout Int, _ isInLibraryRoutine: inout Bool, _ runtime: inout Runtime) -> Bool {
		if isInLibraryRoutine {
			isInLibraryRoutine = false
			return true
		}
		guard depth >= 1 else {
			return false
		}
		isInLibraryRoutine = runtime.task.pointee.frames[depth].returnPC == nil || runtime.isEvaluatedTextFrame(depth)
		depth -= 1
		return true
	}

	// See `Runtime.frameScopeVariableRoutineName`. Nothing is allocated.
	static func frameScopeVariable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 4 || arguments.count == 5 else {
			throw runtime.fail(.invalidOperand, "A lookup around a calling frame needs the steps, a name and a fallback")
		}
		let frameSteps = runtime.heap.decont(arguments[0])
		let scopeSteps = runtime.heap.decont(arguments[1])
		let named = runtime.heap.decont(arguments[2])
		guard runtime.heap.isStr(frameSteps), runtime.heap.isStr(scopeSteps), runtime.heap.isStr(named) else {
			throw runtime.fail(.invalidOperand, "A lookup around a calling frame needs the steps, a name and a fallback")
		}
		let name = runtime.heap.string(of: named)
		// The frame the lookup is written in.
		var depth = runtime.task.pointee.frameCount - 1
		var isInLibraryRoutine = false
		for _ in runtime.heap.string(of: frameSteps).unicodeScalars {
			guard stepToCaller(&depth, &isInLibraryRoutine, &runtime) else {
				return runtime.nilValue
			}
		}
		guard !isInLibraryRoutine, depth < runtime.task.pointee.frameCount - 1,
			let viewName = runtime.symbols.lookup(Runtime.scopeViewVariableName),
			let listed = runtime.listedVariable(viewName.id, inFrame: depth, dynamicOnly: false)
		else {
			// Code that keeps no views.
			return runtime.nilValue
		}
		// The innermost scope the frame waits in.
		var view = runtime.heap.decont(runtime.task.pointee.registers[listed.slot])
		guard runtime.isScopeView(view) else {
			return runtime.nilValue
		}
		var searchesOutwards = true
		// Set by a step out of the outermost scope: the library.
		var isOutside = false
		for step in runtime.heap.string(of: scopeSteps).unicodeScalars {
			if isOutside {
				// Nothing lies around the library.
				return runtime.nilValue
			}
			switch step {
			case "O", "o":
				let outer = runtime.outerScopeView(view)
				if outer.isAbsent {
					isOutside = true
				} else {
					view = outer
				}
				searchesOutwards = step == "o"
			case "U":
				let unit = runtime.unitScopeView(from: view)
				guard !unit.isAbsent else {
					return runtime.nilValue
				}
				view = unit
				searchesOutwards = false
			case "T":
				let unit = runtime.unitScopeView(from: view)
				guard !unit.isAbsent else {
					return runtime.nilValue
				}
				let outer = runtime.outerScopeView(unit)
				if outer.isAbsent {
					isOutside = true
				} else {
					view = outer
				}
				searchesOutwards = true
			default:
				searchesOutwards = true
			}
		}
		if isOutside {
			return arguments[3]
		}
		while true {
			if let entry = runtime.scopeViewEntry(name, in: view) {
				let held = runtime.scopeViewSlot(view, entry.slot)
				if arguments.count == 5 {
					// Only a variable kept in a cell changes what it
					// stands for, for everybody who shares the cell.
					guard entry.isBoxed, held.isContainer else {
						throw runtime.raise(.adHoc, "Cannot bind to '\(name)' in a scope around a calling frame")
					}
					runtime.heap.setField(held.ref, ScalarLayout.value, arguments[4])
					return arguments[4]
				}
				return entry.isBoxed ? runtime.heap.decont(held) : held
			}
			guard searchesOutwards else {
				return runtime.nilValue
			}
			let outer = runtime.outerScopeView(view)
			if outer.isAbsent {
				// A search through every scope ends in the library.
				return arguments[3]
			}
			view = outer
		}
	}

	// See `Runtime.frameVariableRoutineName`.
	static func frameVariable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 || arguments.count == 3 else {
			throw runtime.fail(.invalidOperand, "A lookup in a calling frame needs the steps and a name")
		}
		let written = runtime.heap.decont(arguments[0])
		let named = runtime.heap.decont(arguments[1])
		guard runtime.heap.isStr(written), runtime.heap.isStr(named) else {
			throw runtime.fail(.invalidOperand, "A lookup in a calling frame needs the steps and a name")
		}
		let steps = Array(runtime.heap.string(of: written).unicodeScalars)
		let name = runtime.heap.string(of: named)
		guard let last = steps.last, let symbol = runtime.symbols.lookup(name) else {
			// A name no code has ever declared is in no frame.
			return runtime.nilValue
		}
		// The frame the lookup is written in.
		var depth = runtime.task.pointee.frameCount - 1
		// Set by a step out of code a routine of the library called:
		// the place is that routine, and `depth` the frame below it.
		var isInLibraryRoutine = false
		for step in steps.dropLast() where step != "D" {
			guard stepToCaller(&depth, &isInLibraryRoutine, &runtime) else {
				return runtime.nilValue
			}
		}
		var found: Runtime.ListedVariable? = nil
		if last == "C" {
			guard stepToCaller(&depth, &isInLibraryRoutine, &runtime), !isInLibraryRoutine else {
				return runtime.nilValue
			}
			if name == "$_" {
				// Every frame has a topic, and it is not dynamic.
				throw runtime.callerNotDynamic(name)
			}
			found = runtime.listedVariable(symbol.id, inFrame: depth, dynamicOnly: false)
			if let found, !runtime.isOpenToCallees(found, named: name) {
				throw runtime.callerNotDynamic(name)
			}
		} else {
			var walked = isInLibraryRoutine ? depth : depth - 1
			while walked >= 0 && found == nil {
				found = runtime.listedVariable(symbol.id, inFrame: walked, dynamicOnly: true)
				walked -= 1
			}
		}
		guard let found else {
			return runtime.nilValue
		}
		let held = runtime.task.pointee.registers[found.slot]
		if arguments.count == 3 {
			// The variable stands for the value from now on. A variable
			// kept in a cell is bound for everybody who shares the cell;
			// any other is the register itself.
			let value = arguments[2]
			if found.isBoxed && held.isContainer {
				runtime.heap.setField(held.ref, ScalarLayout.value, value)
			} else {
				runtime.task.pointee.registers[found.slot] = value
			}
			return value
		}
		return found.isBoxed ? runtime.heap.decont(held) : held
	}

	// See `Runtime.notDynamicRoutineName`.
	static func notDynamic(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1 else {
			throw runtime.fail(.invalidOperand, "The refusal of a variable that is not dynamic needs its name")
		}
		let named = runtime.heap.decont(arguments[0])
		throw runtime.callerNotDynamic(runtime.heap.isStr(named) ? runtime.heap.string(of: named) : "")
	}

	// See `Runtime.processPackageVariableRoutineName`.
	static func processPackageVariable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1, arguments[0].isInt, let name = UInt32(exactly: arguments[0].intValue) else {
			throw runtime.fail(.invalidOperand, "A variable of the process package needs the symbol of a name")
		}
		// The name without the twigil: what the variable is kept under.
		var plain = runtime.symbols.name(of: Symbol(id: name))
		if plain.count >= 2 {
			plain.remove(at: plain.index(after: plain.startIndex))
		}
		if plain == "%ENV" {
			return runtime.environmentHash()
		}
		if plain == "@ARGS" {
			return runtime.argumentsArray()
		}
		// What the package of the process keeps under the name, which is
		// not what `GLOBAL` keeps under it: a variable of the process is
		// made the first time it is named, any other name gets a new
		// variable.
		return try runtime.processPackageVariable(plain, dynamic: name, makes: true)
	}
}
