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

	// `resume` of an entry that records a capture without captures of its
	// own: `pos` and `count` are its start and end, `caps` its key.
	//
	// The key of a capture is twice the number of the constant that holds
	// its name (a string) or its number (an `Int`), plus one when the
	// capture is a list of matches.
	@inline(__always)
	static var captureMark: Int32 { -1 }
	// The start of a capture that holds the captures made up to its end:
	// `pos` is the start, `caps` the key, `count` the constant with the
	// keys of its list captures, or 0.
	@inline(__always)
	static var groupOpenMark: Int32 { -2 }
	// The end of the innermost open capture, at `pos`.
	@inline(__always)
	static var groupCloseMark: Int32 { -3 }
	// The start of a capture that holds no captures: what is captured
	// between here and its end belongs to the capture around it.
	@inline(__always)
	static var aliasOpenMark: Int32 { -4 }
	// The end of the innermost open capture of that kind, at `pos`.
	@inline(__always)
	static var aliasCloseMark: Int32 { -5 }
	// The result of a subrule: `pos` is its place in the list of results
	// the frame keeps, `caps` the key.
	@inline(__always)
	static var subMatchMark: Int32 { -6 }
	// `pos` is where the text of the match starts, whatever was matched before.
	@inline(__always)
	static var matchFromMark: Int32 { -7 }
	// `pos` is where the text of the match ends, whatever is matched after.
	@inline(__always)
	static var matchToMark: Int32 { -8 }
	// The lowest `resume` of an entry that describes captures.
	@inline(__always)
	static var lastCaptureKind: Int32 { -8 }
	// A place the code names by the number in `caps`, with the position
	// it was left at.
	@inline(__always)
	static var positionMark: Int32 { -9 }
	// A turn of the repetition numbered `caps`: `count` turns are done,
	// and the last one ended at `pos`.
	@inline(__always)
	static var loopMark: Int32 { -10 }
	// What is known about branch `caps` of an alternation: `pos` is the
	// length of the longest text its start matches, negative for none.
	@inline(__always)
	static var branchMark: Int32 { -11 }
	// The first entry of what a regex that was called left behind when it
	// matched with ways to match left: its choice points and records,
	// which are its own and mean nothing to the frame that called it.
	// `pos` is the number of the entry that ends them (`calleeCloseMark`).
	// The entry stands in the place of the first choice point of the
	// called frame, which it keeps: `count` is its `resume`, `caps` its
	// `pos`.
	@inline(__always)
	static var calleeOpenMark: Int32 { -12 }
	// The end of such a stretch: `pos` is the number of its first entry,
	// `count` the place of the saved registers of the called frame in
	// the list of results the frame keeps. A choice point that goes back
	// into the call lies right above it for as long as the stretch is
	// there.
	@inline(__always)
	static var calleeCloseMark: Int32 { -13 }
	// A candidate of a `proto` regex that is still to be tried: `pos` is
	// its number among the candidates, `caps` the number of the table
	// that lists them. The choice point that tries it lies right above.
	@inline(__always)
	static var candidateMark: Int32 { -14 }

	// True when a choice point lies between `base` and `top`, both left
	// out: the match can still go another way.
	@inline(__always)
	static func hasChoice(in entries: UnsafeMutablePointer<BacktrackEntry>, above base: Int, below top: Int) -> Bool {
		var index = top - 1
		while index > base {
			if entries[index].resume >= 0 {
				return true
			}
			index -= 1
		}
		return false
	}

	@inline(__always)
	static func record(_ kind: Int32, pos: Int, count: Int = 0, caps: Int = 0) -> BacktrackEntry {
		BacktrackEntry(
			resume: kind,
			pos: Int32(truncatingIfNeeded: pos),
			count: Int32(truncatingIfNeeded: count),
			caps: Int32(truncatingIfNeeded: caps)
		)
	}

	// Where the capture named by a constant matched last, among the
	// captures of the capture that is open at `top`: the nearest finished
	// capture of that name going down the stack that is not inside another
	// finished capture. Negative positions when there is none.
	static func lastCapture(
		_ constant: Int, in entries: UnsafeMutablePointer<BacktrackEntry>, from base: Int, below top: Int
	) -> (from: Int, to: Int) {
		var index = top - 1
		// How many finished captures the scan is inside of, and where the
		// outermost of them ended.
		var depth = 0
		var closedAt = 0
		while index > base {
			let entry = entries[index]
			switch entry.resume {
			case calleeCloseMark:
				// What a called regex left is passed over as a whole.
				index = Int(entry.pos)
			case captureMark:
				if depth == 0 && Int(entry.caps) >> 1 == constant {
					return (Int(entry.pos), Int(entry.count))
				}
			case groupCloseMark:
				if depth == 0 {
					closedAt = Int(entry.pos)
				}
				depth += 1
			case groupOpenMark:
				if depth == 0 {
					// The capture being matched starts here; what lies
					// below belongs to the one around it.
					return (-1, -1)
				}
				depth -= 1
				if depth == 0 && Int(entry.caps) >> 1 == constant {
					return (Int(entry.pos), closedAt)
				}
			case aliasOpenMark:
				if depth == 0 && Int(entry.caps) >> 1 == constant {
					// The end is the close of the same nesting further up;
					// a capture that is still open is none yet.
					var nesting = 1
					var scan = index + 1
					while scan < top {
						let kind = entries[scan].resume
						if kind == calleeOpenMark {
							scan = Int(entries[scan].pos)
						} else if kind == aliasOpenMark {
							nesting += 1
						} else if kind == aliasCloseMark {
							nesting -= 1
							if nesting == 0 {
								return (Int(entry.pos), Int(entries[scan].pos))
							}
						}
						scan += 1
					}
				}
			default:
				break
			}
			index -= 1
		}
		return (-1, -1)
	}

	// The number of the nearest entry of a kind with a number below `top`,
	// or 0 when there is none: entry 0 belongs to no frame.
	@inline(__always)
	static func find(_ kind: Int32, _ id: Int, in entries: UnsafeMutablePointer<BacktrackEntry>, below top: Int) -> Int {
		var index = top - 1
		let wanted = Int32(truncatingIfNeeded: id)
		while index > 0 {
			let found = entries[index].resume
			if found == kind && entries[index].caps == wanted {
				return index
			}
			if found == calleeCloseMark {
				// The entries of a called regex carry numbers of its own
				// code; they are passed over as a whole.
				index = Int(entries[index].pos)
			}
			index -= 1
		}
		return 0
	}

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
