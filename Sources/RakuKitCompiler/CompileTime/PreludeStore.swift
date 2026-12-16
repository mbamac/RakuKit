// The snapshots of started runtimes a process keeps.
//
// Loading the core prelude from its source is most of what starting an
// interpreter costs, and every interpreter of a process ends up in the
// same state by it. So the first one loads the source and leaves a
// snapshot of its state here; every later one that starts out the same
// takes the snapshot over instead (`Compiler.startRuntime`).
//
// "Starts out the same" is the key of a snapshot: how the runtime was set
// up before the prelude (its baseline) and the texts that were loaded. A
// runtime with another key, for whatever reason, loads from the source and
// leaves a snapshot of its own. Nothing here can make a program behave
// differently; the worst a snapshot that cannot be made or used costs is
// the time of loading the source.
//
// A store is shared by threads: every interpreter has a thread of its own
// and starts its runtime there. While one thread loads the source for a
// key, the others that want the same key wait for its snapshot instead of
// loading too.

import Darwin
import RakuKitCore

/// How a runtime got the core prelude; see
/// ``Compiler/startRuntime(_:modules:store:cacheDirectory:)``.
public enum PreludeStart: Sendable, Equatable {
	/// Why a runtime that loaded the prelude from its source left no
	/// snapshot, or did not use the one there is.
	public enum Reason: Sendable, Equatable {
		/// The runtime refused to give its state, or to take the state of
		/// the snapshot.
		case refused(SnapshotRefusal)
		/// Loading the prelude loaded a module whose text is not part of
		/// the key; the name is that of the module.
		case moduleOutsideKey(String)
		/// The store holds as many keys as it keeps.
		case storeIsFull
		/// The store makes a snapshot only for a runtime that is not the
		/// first of its kind (``PreludeStore/init(startsLazily:)``), and
		/// this one was the first.
		case firstStart
	}

	/// From the source, without a store: nothing was looked for and
	/// nothing was left.
	case source
	/// From the source; the snapshot of the result is in the store now.
	case published
	/// From a snapshot of the store.
	case adopted
	/// From a snapshot an earlier process left in the cache directory;
	/// the snapshot is in the store now.
	case restored
	/// From the source, and the store has no snapshot of the result.
	case unpublished(Reason)
}

// What tells whether a snapshot fits a runtime that is about to load the
// prelude.
struct PreludeKey: Hashable, Sendable {
	// How the runtime was set up.
	var baseline: RuntimeBaseline
	// The texts of the units of the core prelude, in their order.
	var units: [TextDigest]
	// The texts of the modules run ahead of a `use`, in their order; nil
	// for one that has no source.
	var parked: [TextDigest?]
}

/// The snapshots of started runtimes, by what they were started from.
///
/// One store serves any number of threads. A process has one for all its
/// interpreters (``shared``); a test makes its own, which nothing else
/// fills.
public final class PreludeStore: @unchecked Sendable {
	/// The store of the process. It starts lazily: a process that makes
	/// one interpreter and has nowhere to leave a snapshot for the next
	/// process pays nothing for one.
	public static let shared = PreludeStore(startsLazily: true)

	/// How many keys a store keeps. A process has one key as a rule, and
	/// one more for every other way its runtimes are set up; a key beyond
	/// the limit is served from the source every time.
	public static let capacity = 4

	enum Entry {
		// A runtime was started for the key from the source, and nothing
		// was kept of it: the next one makes the snapshot.
		case seen
		// A thread is loading the source for the key.
		case building
		case ready(RuntimeSnapshot)
		// The state that comes of the key cannot be a snapshot.
		case unusable(PreludeStart.Reason)
	}

	// What a thread that asks for a key is to do.
	enum Claim {
		// Get the snapshot, from a file or by loading the source, then
		// settle the key. A caller that finds no file and has nowhere to
		// write one may put the key off instead, when the store says so:
		// it loads the source for itself and settles the key as seen.
		case build(mayPutOff: Bool)
		case adopt(RuntimeSnapshot)
		// Load the source and leave the store alone.
		case source(PreludeStart.Reason)
	}

	// The lock and the condition live at fixed addresses: the system
	// keeps them by address.
	private let mutex: UnsafeMutablePointer<pthread_mutex_t>
	private let settled: UnsafeMutablePointer<pthread_cond_t>
	private var entries: [PreludeKey: Entry] = [:]
	private let startsLazily: Bool

	/// Creates an empty store.
	///
	/// - Parameter startsLazily: Whether the first runtime of a key is
	///   started from the source without leaving a snapshot
	///   (``PreludeStart/Reason/firstStart``), so that the snapshot is
	///   made by the second, when it is known that somebody takes it.
	///   Making a snapshot costs running the modules of
	///   ``Compiler/snapshotModules`` ahead of their `use`, which a
	///   single runtime may never need. A start that is given a cache
	///   directory it can write to makes the snapshot at once either way:
	///   the next process takes it.
	public init(startsLazily: Bool = false) {
		self.startsLazily = startsLazily
		mutex = UnsafeMutablePointer<pthread_mutex_t>.allocate(capacity: 1)
		mutex.initialize(to: pthread_mutex_t())
		pthread_mutex_init(mutex, nil)
		settled = UnsafeMutablePointer<pthread_cond_t>.allocate(capacity: 1)
		settled.initialize(to: pthread_cond_t())
		pthread_cond_init(settled, nil)
	}

	deinit {
		pthread_cond_destroy(settled)
		pthread_mutex_destroy(mutex)
		settled.deallocate()
		mutex.deallocate()
	}

	/// Number of snapshots in the store.
	public var snapshotCount: Int {
		pthread_mutex_lock(mutex)
		defer { pthread_mutex_unlock(mutex) }
		var count = 0
		for entry in entries.values {
			if case .ready = entry {
				count += 1
			}
		}
		return count
	}

	/// The memory the snapshots of the store keep for heap content, in
	/// bytes; for measurements.
	public var heapByteCount: Int {
		pthread_mutex_lock(mutex)
		defer { pthread_mutex_unlock(mutex) }
		var count = 0
		for entry in entries.values {
			if case .ready(let snapshot) = entry {
				count += snapshot.heapByteCount
			}
		}
		return count
	}

	// Asks for a key. While another thread is loading the source for it,
	// the caller waits for what comes of that. A caller that is told to
	// build has to settle the key, whatever happens to it.
	//
	// `eagerly` is for a caller that may find the snapshot in a file: it
	// is told to build even as the first of a store that starts lazily.
	func claim(_ key: PreludeKey, eagerly: Bool) -> Claim {
		pthread_mutex_lock(mutex)
		defer { pthread_mutex_unlock(mutex) }
		while true {
			switch entries[key] {
			case nil:
				guard entries.count < PreludeStore.capacity else {
					return .source(.storeIsFull)
				}
				if startsLazily && !eagerly {
					entries[key] = .seen
					return .source(.firstStart)
				}
				entries[key] = .building
				return .build(mayPutOff: startsLazily)
			case .seen?:
				entries[key] = .building
				return .build(mayPutOff: false)
			case .building?:
				pthread_cond_wait(settled, mutex)
			case .ready(let snapshot)?:
				return .adopt(snapshot)
			case .unusable(let reason)?:
				return .source(reason)
			}
		}
	}

	// Ends the building of a key: with a snapshot, with the reason there
	// will never be one, as seen, when the builder put the key off, or
	// with nothing, when the source could not be loaded. In the last case
	// the key is free again, and the next thread that wants it tries by
	// itself.
	func settle(_ key: PreludeKey, _ entry: Entry?) {
		pthread_mutex_lock(mutex)
		entries[key] = entry
		pthread_cond_broadcast(settled)
		pthread_mutex_unlock(mutex)
	}
}
