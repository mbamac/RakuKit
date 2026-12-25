// The operators programs declare, kept for the moments one compilation has
// to tell another about them.
//
// How an operator binds is written in an entry of the parser's operator
// table, which is a value of this process and has no other form. Two things
// need such an entry after the compilation that made it is over: a text
// compiled while the program runs has to start with the operators of the
// place it is compiled at, and a unit that imports from a module has to get
// the operators the module exports. Both are told by numbers: an entry is
// given a number here, the number travels as a value of the program (a
// constant of its code, an export of the module), and whoever meets the
// number asks here for the entry.
//
// The numbers mean something in this process only. Code that carries one
// must not outlive the process: no unit that is kept in the snapshot of a
// started runtime may declare an operator that a text compiled from it sees,
// or export one.

import Darwin
import RakuKitSyntax

/// The operator entries of a process, by number.
///
/// One registry serves every thread: each interpreter compiles on a thread
/// of its own.
final class OperatorRegistry: @unchecked Sendable {
	/// The registry of the process.
	static let shared = OperatorRegistry()

	private let mutex: UnsafeMutablePointer<pthread_mutex_t>
	// The entries; the number of an entry is its index plus one.
	private var entries: [OperatorEntry] = []

	init() {
		mutex = UnsafeMutablePointer<pthread_mutex_t>.allocate(capacity: 1)
		mutex.initialize(to: pthread_mutex_t())
		pthread_mutex_init(mutex, nil)
	}

	deinit {
		pthread_mutex_destroy(mutex)
		mutex.deinitialize(count: 1)
		mutex.deallocate()
	}

	/// The number of an entry: the one it was given before, or a new one.
	/// Numbers start at 1.
	func number(of entry: OperatorEntry) -> Int {
		pthread_mutex_lock(mutex)
		defer { pthread_mutex_unlock(mutex) }
		// Programs declare few operators; the newest are asked about most.
		var index = entries.count - 1
		while index >= 0 {
			if entries[index] == entry {
				return index + 1
			}
			index -= 1
		}
		entries.append(entry)
		return entries.count
	}

	/// The entry of a number; nil for a number nothing was given.
	func entry(numbered number: Int) -> OperatorEntry? {
		pthread_mutex_lock(mutex)
		defer { pthread_mutex_unlock(mutex) }
		guard number >= 1, number <= entries.count else {
			return nil
		}
		return entries[number - 1]
	}

	/// The numbers of entries as one text, for a constant of code.
	func text(of listed: [OperatorEntry]) -> String {
		var parts: [String] = []
		for entry in listed {
			parts.append(String(number(of: entry)))
		}
		return parts.joined(separator: ",")
	}

	/// The entries a text made by ``text(of:)`` lists, in its order; a
	/// number nothing was given is passed over.
	func entries(listedIn text: String) -> [OperatorEntry] {
		var listed: [OperatorEntry] = []
		for part in text.split(separator: ",") {
			if let number = Int(part), let entry = entry(numbered: number) {
				listed.append(entry)
			}
		}
		return listed
	}
}
