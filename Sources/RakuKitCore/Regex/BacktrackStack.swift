// The backtracking stack of regexes.
//
// The stack is one range of memory per task. A regex frame uses the entries
// from its base up to its top; both numbers live in registers of the frame
// (`RegexFrame.base`, `RegexFrame.top`), so dropping a frame, for an
// exception or otherwise, needs no action here.
//
// Entry 0 is not an entry of any frame. It holds, in `resume`, the number of
// the first entry that is free whenever no regex instruction is running: the
// regex loop writes it each time it gives control back. A regex that starts
// takes its base from there. In `count` it holds what the regex loop has
// left until its next safepoint.
//
// An exception does not write entry 0. That matters once a match can give
// control back before it is over, to a block of code inside the regex: an
// exception thrown there leaves the number where the match published it.
// A native function that starts a match on its own therefore puts the
// number back when the match is over, whichever way it ends
// (`Regex.ACCEPTS` does). A match that runs in one go, which is every match
// as long as a regex holds no code, ends with the number it started with,
// and putting it back changes nothing.
//
// The entries hold numbers only. Captures of built-in rules are numbers too
// (a name by its constant index, two positions) and are recorded on the same
// stack: a capture made after a choice point disappears when the match goes
// back to that choice point, with no extra work.

/// One entry of the backtracking stack.
struct BacktrackEntry: BitwiseCopyable {
	// For a choice point: the instruction to resume at, as a distance in
	// words from the first instruction of the code. Negative for an entry
	// that is no choice point.
	var resume: Int32
	// For a choice point: the position to resume at. For a capture: where
	// the captured text starts.
	var pos: Int32
	// For a capture: where the captured text ends.
	var count: Int32
	// For a capture: the constant of the code that holds its name.
	var caps: Int32

	// `resume` of an entry that records a capture.
	@inline(__always)
	static var captureMark: Int32 { -1 }

	@inline(__always)
	static func choice(resume: Int, pos: Int) -> BacktrackEntry {
		BacktrackEntry(resume: Int32(truncatingIfNeeded: resume), pos: Int32(truncatingIfNeeded: pos), count: 0, caps: 0)
	}

	@inline(__always)
	static func capture(name: Int, from: Int, to: Int) -> BacktrackEntry {
		BacktrackEntry(
			resume: captureMark,
			pos: Int32(truncatingIfNeeded: from),
			count: Int32(truncatingIfNeeded: to),
			caps: Int32(truncatingIfNeeded: name)
		)
	}
}

extension VMTask {
	// The backtracking stack as entries.
	@inline(__always)
	var backtrackEntries: UnsafeMutablePointer<BacktrackEntry> {
		backtrack.assumingMemoryBound(to: BacktrackEntry.self)
	}
}

extension Runtime {
	// The number of the first backtracking entry no regex frame is using.
	var freeBacktrackEntry: Int {
		get {
			// The memory starts out as zeros, and entry 0 is never free.
			max(Int(task.pointee.backtrackEntries[0].resume), 1)
		}
		set {
			task.pointee.backtrackEntries[0].resume = Int32(truncatingIfNeeded: newValue)
		}
	}

	// Stops the process when an entry does not have the size the task
	// reserved its memory for. Run once per runtime.
	static func verifyBacktrackLayout() {
		precondition(
			MemoryLayout<BacktrackEntry>.stride == VMTask.backtrackEntryBytes,
			"a backtracking entry has to take \(VMTask.backtrackEntryBytes) bytes")
	}
}
