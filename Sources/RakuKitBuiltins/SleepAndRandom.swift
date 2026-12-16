// Waiting, the clock and chance: `sleep`, `time`, `rand` and the method
// `rand`.

import Foundation
import RakuKitCore

enum SleepAndRandom {
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("sleep", sleepRoutine)
		runtime.registerRoutine("time", timeRoutine)
		runtime.registerRoutine("rand", randRoutine)
		runtime.addMethod("rand", to: .cool, coolRand)
	}

	// `sleep SECONDS`: waits; without an argument, for ever. Gives `Nil`.
	static func sleepRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var seconds = Double.infinity
		if arguments.count > 0 {
			let number = try runtime.numify(arguments[0])
			if number.isNum {
				seconds = number.numValue
			} else if number.isInt {
				seconds = Double(number.intValue)
			} else {
				seconds = Double(try runtime.stringify(number)) ?? 0
			}
		}
		if seconds > 0 && !seconds.isNaN {
			if seconds.isInfinite {
				while true {
					Thread.sleep(forTimeInterval: 86_400)
				}
			}
			Thread.sleep(forTimeInterval: seconds)
		}
		return runtime.nilValue
	}

	// `time`: the whole seconds since the start of 1970, in universal time.
	static func timeRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(0, arguments, "time", &runtime)
		return .int(Int64(Date().timeIntervalSince1970.rounded(.down)))
	}

	/// The name of the routine the clock of `now` is read with.
	static let posixNanosName = "POSIX-NANOS"

	// Registered behind everything else, so that the native functions
	// registered before keep their numbers.
	static func installClock(into runtime: inout Runtime) {
		runtime.registerRoutine(posixNanosName, posixNanos)
	}

	// `POSIX-NANOS`: the nanoseconds since the start of 1970, in universal
	// time, as an `Int`. What the term `now` is made from.
	static func posixNanos(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(0, arguments, posixNanosName, &runtime)
		var clock = timespec()
		clock_gettime(CLOCK_REALTIME, &clock)
		return .int(Int64(clock.tv_sec) * 1_000_000_000 + Int64(clock.tv_nsec))
	}

	// `rand`: a `Num` from 0 up to, not including, 1.
	static func randRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(0, arguments, "rand", &runtime)
		return .num(Double.random(in: 0..<1))
	}

	// `N.rand`: a `Num` from 0 up to, not including, N.
	static func coolRand(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let number = try runtime.numify(arguments[0])
		let limit: Double
		if number.isNum {
			limit = number.numValue
		} else if number.isInt {
			limit = Double(number.intValue)
		} else {
			limit = Double(try runtime.stringify(number)) ?? 0
		}
		return .num(Double.random(in: 0..<1) * limit)
	}
}
