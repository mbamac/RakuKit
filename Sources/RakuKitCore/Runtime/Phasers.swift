// Phasers the runtime keeps a queue for: `END`.
//
// An `END` block belongs to the program, not to a moment of its execution:
// it runs at the end whether or not control ever reached the place where it
// is written. So it is the compiler that queues the block, once, when the
// unit has compiled; running the unit queues nothing.
//
// The queued value is a closure. The compiler makes it itself, with
// containers of its own in place of the variables the block uses, so that
// the block can run even if their scope was never entered; code at the
// entry of that scope then gives the closure the real variables
// (`CoreIntrinsics.setCapture`).

extension Runtime {
	/// Queues a callable to run when the program ends.
	///
	/// - Parameter callable: A closure or a code object that takes no
	///   arguments; a container is replaced by its content. The queue keeps
	///   it alive.
	public mutating func addEndPhaser(_ callable: Value) {
		endPhasers.append(heap.addPermanentRoot(heap.decont(callable)))
	}

	/// Number of callables waiting in the queue.
	public var endPhaserCount: Int { endPhasers.count }

	/// Runs the queued callables, the one queued last first, and empties
	/// the queue.
	///
	/// Whoever runs a program calls this when the program has ended, also
	/// when it ended with an exception nothing caught. A callable queued
	/// while the queue runs is run too.
	///
	/// A callable that fails does not stop the others and is not a failure
	/// of the program: the failures are reported together, on the standard
	/// error of the program, after the last callable has run. A callable
	/// that calls `exit` sets ``exitStatus`` and ends there.
	public mutating func runEndPhasers() {
		var failures: [InternalFault] = []
		while let root = endPhasers.popLast() {
			let callable = heap.permanentRoot(root)
			do {
				// The call protects its callee, so the slot of the queue
				// can be given back right after.
				_ = try call(callable)
			} catch {
				// An `exit` ends the block it stands in and leaves its
				// status; the blocks still queued run all the same.
				if !takeExit(), let fault = takeFault() {
					failures.append(fault)
				}
			}
			heap.removePermanentRoot(root)
		}
		if !failures.isEmpty {
			var report = "Some exceptions were thrown in END blocks:\n"
			for fault in failures {
				report += "  \(fault.typeName): \(fault.message)\n"
			}
			write(report, to: .standardError)
		}
	}
}
