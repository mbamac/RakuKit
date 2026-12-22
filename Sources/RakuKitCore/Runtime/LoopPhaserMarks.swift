// Which phasers of a loop a block writes: `FIRST`, `NEXT`, `LAST`.
//
// The phasers are code of the frame of the block, laid out by the compiler;
// nothing of them is left in the code object but these marks. Code of the
// library that calls a block for every value, and cannot run the phasers,
// asks for them to say so.

extension RoutineMarks {
	/// The body of the code writes a `FIRST` phaser.
	public static let writesFirst = RoutineMarks(rawValue: 1 << 7)
	/// The body of the code writes a `NEXT` phaser.
	public static let writesNext = RoutineMarks(rawValue: 1 << 8)
	/// The body of the code writes a `LAST` phaser.
	public static let writesLast = RoutineMarks(rawValue: 1 << 9)
}

extension Runtime {
	/// The name the native function that tells which phasers of a loop a
	/// block writes is registered under. One argument, anything; returns a
	/// `List` of the strings `FIRST`, `NEXT` and `LAST`, those the body of
	/// the code writes, in that order and each once; an empty list for
	/// code without one, for a `multi`, and for a value that is no code.
	public static let loopPhasersRoutineName = "CODE-LOOP-PHASERS"

	/// Installs the native function of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreLoopPhaserMarks() {
		registerRoutine(Runtime.loopPhasersRoutineName, CoreLoopPhaserMarks.loopPhasers)
	}
}

enum CoreLoopPhaserMarks {
	static func loopPhasers(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.loopPhasersRoutineName, &runtime)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: 3))
		let value = runtime.heap.decont(arguments[0])
		guard value.isObject, runtime.heap.isInvocable(value) else {
			return result
		}
		let marks = runtime.heap.marks(ofCode: runtime.heap.codeObject(of: value.ref))
		let names: [(mark: RoutineMarks, name: String)] = [(.writesFirst, "FIRST"), (.writesNext, "NEXT"), (.writesLast, "LAST")]
		for entry in names where marks.contains(entry.mark) {
			let text = runtime.heap.keep(runtime.heap.makeStr(entry.name))
			runtime.listPush(result, text)
		}
		return result
	}
}
