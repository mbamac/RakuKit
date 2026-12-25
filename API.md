# API — the `RakuKit` module

RakuKit is a Swift library that embeds an interpreter of the Raku language in an application: the host passes source code and gets back the value of the result, the text the program printed, or an error; it can also expose its own procedures to the program and read the program's values.

Status: the first version of the API was approved on 2026-11-10; the additions `sourceName` and `run` were approved on 2026-11-12; the shape of the stage 12 API (configuration, input, `register`, operations on handles, `async` variants, error kind, decimal text) was approved on 2026-12-05; any further change requires the user's approval. Library version: `rakuKitVersion` (`0.1.0`); language version: `rakuLanguageVersion` (`6.d`).

## `Interpreter`

A Raku interpreter embedded in an application. A `final` class, `Sendable`.

Each interpreter has its own memory heap and its own thread with a large stack. Calls from any thread are moved to that thread and return when the work is done, one at a time (in call order, also when some of them are `async`), so an interpreter can be shared between threads and tasks. Several interpreters in one process are independent: they share no values, types or settings. The program sees only what the host gives it (`Configuration`); without handlers, what it prints goes to the process's standard output and standard error, and what it reads comes from the process's standard input.

### `init() throws` and `init(configuration:) throws`

Create an interpreter with an empty program state. `init()` is the same as `init(configuration: Configuration())`: the program is isolated from the system.

- `configuration` — the settings, read once, at creation; immutable afterwards.
- Errors: `RakuError` when the interpreter cannot be prepared, e.g. the system refuses memory for the heap.

### `struct Interpreter.Configuration`

Interpreter settings (`Sendable`). The initializer `Configuration()` gives a program with no access to the system, no arguments and an empty environment; the properties are changed before `init(configuration:)`.

| Property | Type, initial value | Meaning |
|---|---|---|
| `systemAccess` | `SystemAccess`, `.none` | Whether the program reaches the host's files, processes and environment |
| `modulePaths` | `[String]`, `[]` | Directories searched by `use`, in order, before the modules of the library; a directory given here is available to the program regardless of `systemAccess` |
| `preloadedModules` | `[String]`, `[]` | Modules loaded and imported into every unit, as if each began with `use` |
| `arguments` | `[String]`, `[]` | `@*ARGS` |
| `environment` | `[String: String]?`, `nil` | `%*ENV`; `nil` means the process environment with `.full` and an empty one with `.none`; writing to `%*ENV` in the program never changes the process environment |
| `workingDirectory` | `String?`, `nil` | `$*CWD`, an absolute path; `nil` means the process directory with `.full` and `/` with `.none`; the directory belongs to the interpreter, the process directory never changes |
| `executablePath` | `String?`, `nil` | `$*EXECUTABLE`; `nil` leaves it undefined |
| `startupCacheDirectory` | `String?`, `nil` | The absolute path of a directory where the interpreter keeps its state before it runs anything, as a file, so that the next start is fast. `nil` keeps no file: the library writes nothing unless a directory is named. With a directory, the first interpreter of a process takes its state from the file there and writes the file when none fits. A file fits one build of the host program and the modules shipped with it; the directory keeps the files of a few builds and removes those unused for two weeks. A missing directory is made, for the user of the process alone. Nothing about the directory is ever an error and nothing is reported: when a file cannot be read or written, the interpreter starts as it does without one and behaves the same. The content is trusted like the program itself, so name a directory that belongs to the user of the process and that nobody else can write to (for example below the application's caches directory); a directory or file that someone else owns or can write to is passed by. The setting applies whatever `systemAccess` says, and the program sees nothing of it |

### `enum Interpreter.SystemAccess`

- `.none` — the program does not reach the host's files, processes or environment. An operation that needs them (`open`, `slurp`, `spurt`, `run`, `shell`, `mkdir`, `chdir`, `IO::Path` tests and others) ends in the program with the exception `X::RakuKit::Denied`, which the program can catch. Standard streams, time, randomness and `exit` are not restricted.
- `.full` — everything the host process can reach. The `rakuswift` tool uses this mode.

### `typealias OutputHandler = @Sendable (_ text: String) -> Void`

Receiver of the text the program writes. The handler is called on the interpreter thread, in the order the program writes, while the call that runs the program is still in progress. It must not call the same interpreter (such an attempt ends the process with a message instead of deadlocking).

- `text` — the text exactly as it was written, line ends included.

### `var output: OutputHandler?`

Where the program's standard output goes (`say`, `print`). `nil` (the initial value) sends it to the process's standard output. Can be changed during the interpreter's lifetime.

### `var errorOutput: OutputHandler?`

Where the program's standard error goes (warnings). `nil` (the initial value) sends it to the process's standard error.

### `typealias InputHandler = @Sendable () -> String?`

Supplier of the program's standard input. It is called on the interpreter thread when the program reads and has used up what it got; it may block (the program waits). It must not call the same interpreter.

- Returns: the next piece of text of any length (it need not be a line); `nil` at the end of input — on the next read the handler is asked again.

### `var input: InputHandler?`

Where the program reads its standard input from (`$*IN`, `get`, `lines`, `prompt`). `nil` (the initial value) reads the process's standard input, regardless of `systemAccess`. Handlers carry text, not bytes; binary `$*IN` works only on the process stream.

### `func evaluate(_ source: String, sourceName: String? = nil) throws -> RakuValue`

Compiles and runs Raku code and returns the value of the last statement (`@discardableResult`). There is also an `async throws` variant with the same name and signature (see "`async` variants").

Each call is a separate compilation unit in the same interpreter: what earlier calls declared with `our`, and the types, routines and user-defined operators they defined, remain (except operators declared as `constant term:<…>` or `my &infix:<…>`); their `my` variables do not. The call returns when the program ends; the program's text is delivered to `output` and `errorOutput` before it returns.

Nothing is printed on behalf of an error: the error is thrown, after the blocks the program queued for its end (`END`) have run. A program that ends through `exit` has no value; the call returns `Nil`. The `exit` status is available through `run(_:sourceName:)`. The same interpreter must not be called from a host procedure or a handler (the process ends with a message).

- `source` — the source code.
- `sourceName` — how the program should name its source (`$*PROGRAM`, `callframe`, diagnostics of the test module): usually a file path; a relative one is resolved against `workingDirectory`. `nil` (the default) means `-e`.
- Returns a handle to the value; `Nil` for an empty source.
- Errors: `RakuError` — `kind == .compilation` when the code does not compile, `.execution` when the program ends with an uncaught exception.

### `func run(_ source: String, sourceName: String? = nil) -> Interpreter.ProgramResult`

Compiles and runs Raku code the way a command runs a script: to the end, for its effects and exit status. An `async` variant exists.

As with `evaluate`, each call is a separate compilation unit in the same interpreter, the call returns when the program ends, and it can be made from any thread. The difference is at the end: nothing is thrown. A compilation error or an uncaught exception is written to the program's standard error (`errorOutput`) when it happens, before the `END` blocks, and also returned. The value of the last statement is not kept.

- `source`, `sourceName` — as in `evaluate`.
- Returns a `ProgramResult`: the program's error, if there was one, and the status given to `exit`, if it was called.

### `struct Interpreter.ProgramResult`

How a program run as a script ended: `Sendable`, `Equatable`. The two properties are independent: a program can end with neither (it reached the end), with only a status (`exit`), with only an error (it did not compile or died), or with both — an `END` block can call `exit` after the program died, and then the status is the program's last word.

- `error: RakuError?` — a compilation error or an exception nothing in the program caught; `nil` when there was none. Its message has already been written to the program's standard error, at the moment of failure, before the `END` blocks.
- `exitStatus: Int?` — the status passed to `exit`, exactly as given (not truncated to the range of a process exit code). `nil` means the program did not call `exit`; it says nothing about success — `error` says that.

The process exit code is computed by the host: `exitStatus` when present; otherwise 1 with an error and 0 without one.

### `func register(_ name: String, _ procedure: @escaping HostProcedure) throws`

Makes a host procedure available to the program under a name. An `async throws` variant exists.

```swift
try raku.register("host-version") { _ in .string("1.0") }
try raku.evaluate("say host-version()")
```

The procedure is an ordinary routine, like the built-in ones: every unit compiled after the registration sees it (`evaluate`, `run`, text compiled by the program, modules). It accepts any arguments; it checks their number and types itself.

The procedure runs on the interpreter thread, inside the call that runs the program; the program waits. It may use the handles it received (`call`, `invoke`, elements, attributes) — these operations run at once, as part of the running program. It must not call `evaluate`, `run` or `register` of the same interpreter (the process ends with a message). A procedure that hands work to another thread and waits there for an operation of this interpreter never returns — nothing detects this. `return`, a control exception or a resumed program exception do not pass through a host procedure.

The interpreter keeps the procedure until it is destroyed; a procedure that strongly captures the `Interpreter` keeps it alive forever — capture it weakly.

- `name` — a Raku identifier (letters, digits, `_`, `-` or `'` between parts that begin with a letter), without a sigil and without `::`.
- Errors: `RakuError` with `typeName` `RakuKit::InvalidArgument` for a name of another form; `X::Redeclaration` when the name is taken (a built-in routine, a type, a routine of the program, an earlier registration).

### `typealias HostProcedure = @Sendable (_ arguments: HostArguments) throws -> RakuValue`

A host procedure.

- Result: a handle of the same interpreter or a value built by the host (`.string("1.0")`, `RakuValue.nilValue`). A handle of another interpreter is copied when it is a simple value (`Int`, `Num`, `Str`, `Bool`, `Nil`), and otherwise becomes an exception in the program.
- Throws: anything. The program gets an exception at the call site, which `try` and `CATCH` catch: a `RakuError` as an exception of the class with that name when the interpreter has it, and any other error as `X::AdHoc` with the error's description.

### `struct Interpreter.HostArguments`

The arguments of one call of a host procedure (`Sendable`).

- `positional: [RakuValue]` — positional arguments in order, without containers.
- `named: [String: RakuValue]` — named arguments (`:name(value)`, `:flag`), without containers; with several under one name — the last one. The handles stay valid after the procedure returns.

## `RakuValue`

A handle to a value living in an interpreter, or a value built by the host. A `final` class, `Sendable`.

A handle issued by an interpreter (the result of `evaluate`, of a call, of an element, an argument of a host procedure) keeps the value alive (it is a collector root, released when the handle is destroyed) and keeps its interpreter alive. It can be passed between threads and read on any of them. A value built by the host (the factories below) belongs to no interpreter: the Raku object is created when the value is passed on — as an argument of `call`, as the result of a host procedure. It is read like a handle; operations performed in an interpreter (calls, elements, attributes) throw `RakuError` with `typeName` `RakuKit::InvalidArgument` on it. A handle given to an interpreter other than its own is copied when it is an `Int`, `Num`, `Str`, `Bool` or `Nil`, and rejected otherwise: values are not shared between interpreters.

Reads of simple values are strict, without conversion: each returns `nil` unless the value has exactly the matching (defined) Raku type. Conversion is done by the program in Raku (`+$x`, `~$x`, `?$x`). Operations performed in the interpreter have two forms with the same name: a plain one, which waits for the interpreter thread, and an `async` one. Inside a host procedure the plain form runs at once, as part of the program that calls the procedure.

### Values built by the host

| Call | Raku value |
|---|---|
| `RakuValue.int(_: Int)` | `Int` |
| `RakuValue.int(decimal: String) -> RakuValue?` | an `Int` of any size from decimal digits (an optional `+` or `-`, then ASCII digits); `nil` for any other form. Leading zeros and a sign on zero are rejected |
| `RakuValue.double(_: Double)` | `Num` |
| `RakuValue.string(_: String)` | `Str` |
| `RakuValue.bool(_: Bool)` | `Bool` |
| `RakuValue.list(_: [RakuValue])` | an immutable `List`; a program that wants an array assigns it to an `@` variable |
| `RakuValue.hash(_: [String: RakuValue])` | `Hash` |
| `RakuValue.nilValue` | `Nil` |

### Reads without the interpreter

| Property | Type | Non-nil when the value is |
|---|---|---|
| `int` | `Int?` | a defined `Int` that fits in `Int` |
| `decimalString` | `String?` | a defined `Int` of any size: decimal digits with a `-` sign when negative |
| `double` | `Double?` | a defined `Num` |
| `string` | `String?` | a defined `Str` |
| `bool` | `Bool?` | a defined `Bool` |
| `isDefined` | `Bool` | always: `false` for `Nil`, a type object and a `Failure` |
| `typeName` | `String` | always: the name of the value's Raku type, e.g. `Int`, `Array`, `X::AdHoc` |

Reads do not throw errors.

The type of a read follows the Raku type: for example, `callframe(N).line` in a program is a `Str`, so the host reads it with `string`, not `int`.

### Calling

- `call(_ arguments: RakuValue..., named: [String: RakuValue] = [:]) throws -> RakuValue` and `call(with: [RakuValue], named:)` — calls the value as code, `$value(…)`. The result comes back without a container and is not checked: a `Failure` comes back as a handle (`isDefined == false`, `typeName == "Failure"`), it is not thrown. `@discardableResult`.
- `invoke(_ method: String, _ arguments: RakuValue..., named:) throws -> RakuValue` and `invoke(_:with:named:)` — calls a method, `$value.method(…)`. `method` is a plain name (`elems`, `Str`); names of other forms (`^name`, qualified ones) are rejected with `RakuKit::InvalidArgument`. A missing method is `X::Method::NotFound`.

Errors of both: `RakuError` — an exception nothing in the program caught (a value that is not code, arguments the code does not accept, `die`); `RakuKit::InvalidArgument` for a value built by the host and for an argument of a foreign interpreter that cannot be copied; `RakuKit::Exit` — only inside a host procedure, when the program called `exit` (the program ends when the procedure returns, whatever it returns or throws). Outside a host procedure the `END` blocks run after the operation completes, and a program that ends through `exit` gives `Nil`.

### Elements

- `count() throws -> Int` — the number of elements, like `.elems`. A program that calls `exit` gives `RakuKit::Exit` outside a host procedure (there is no number to return).
- `element(at index: Int) throws -> RakuValue` — an element like `$value[index]`, from 0; a position past the last element gives what Raku gives (an undefined value), not an error. A handle to an array or a hash is that same array or hash: later changes by the program are visible.
- `element(forKey key: String) throws -> RakuValue` — like `$value{key}`; a missing key gives an undefined value.
- `elements() throws -> [RakuValue]` — all elements in order: of a list or an array, the values a `Seq` or a `Range` produces (including ranges with non-numeric endpoints such as `'a'..'e'`, whose elements are returned instead of an error), the pairs of a hash; any other value is its own single element. Produces everything before returning — an endless sequence never returns, and an endless range throws; such values are read with an iterator.
- `pairs() throws -> [(key: RakuValue, value: RakuValue)]` — all pairs: a hash — its entries (`Str` keys), a list — its elements under their positions (`Int`), any other value — what its `pairs` method gives.
- `makeElementIterator() throws -> RakuValue.ElementIterator` — an iterator that reads one element at a time; the way to read sequences produced on demand (`gather`), which may have no end. The iterator of a hash walks the pairs the hash had when the iterator was created.

`ElementIterator` (`final`, `Sendable`; it can be shared between threads, each `next` gives a different element) has `next() throws -> RakuValue?`: the next element (produced now, when the value produces them on demand), `nil` after the last one. Errors: what producing the element throws in the program, and the cases of `count()`.

A `Seq` can be read only once in Raku, but not from the host: `elements`, `pairs` and `makeElementIterator` keep its values, so the same handle can be read again, without `X::Seq::Consumed`. A `Seq` that the program has already read gives the host only what that reading left in it.

Errors of elements: `RakuError` in the cases of `call`; `count`, `elements`, `pairs` and `makeElementIterator` also throw what `.elems` throws in the program (e.g. an endless list).

### Attributes

`attribute(_ name: String) throws -> RakuValue` — reads an attribute of an object directly, without calling an accessor; private attributes the same way as public ones. The answer comes from the first class, in the object's method resolution order, that declares an attribute with this name; an attribute that never got a value reads as Raku reads it — as its default value. `name` — as the class body writes the attribute, with the sigil and the `!` twigil: `$!x`, `@!items`, `%!index` (`has $.x` declares `$!x`). The result has no container. Errors: `RakuError` for a value that is not an instance of a class, for a name that no class of the object declares, and in the cases of `call`.

### `async` variants

Every method that waits for the interpreter thread has an `async` twin with the same name and signature: `Interpreter.evaluate`, `run`, `register`; `RakuValue.call`, `invoke`, `count`, `element(at:)`, `element(forKey:)`, `elements`, `pairs`, `makeElementIterator`, `attribute`; `ElementIterator.next`. The `async` variant gives up the caller's thread while it waits; calls of both forms run in the order they were issued, each one completely, and the program always runs on the interpreter thread. Cancelling a task that is waiting does not interrupt the program.

Note for existing code: in an `async` context the compiler picks the `async` variant, so `try raku.evaluate(…)` inside an `async` function now needs `await`.

## `RakuError`

An error of a Raku program or of the interpreter during its execution: `struct`, `Error`, `Sendable`, `Equatable`, `CustomStringConvertible`. Every error thrown by the API has this type. A Raku exception comes with the name of its type, so the host can tell errors apart without analysing messages.

- `typeName: String` — the name of the Raku exception type, e.g. `X::Syntax::Confused` or `X::AdHoc`; several compilation errors at once are `X::Comp::Group` with all the messages. An execution error of the program carries the name of its class, e.g. `X::Numeric::DivideByZero` or `X::Method::NotFound`. Three names do not denote Raku exceptions: `RakuKit::InternalError` — a failure of the interpreter itself, or a limit of it that the program ran into, for example calls nested too deep (a `CATCH` in the program catches it like any other error); `RakuKit::InvalidArgument` — a use of the API that cannot work (e.g. an operation on a value built by the host, a routine name of the wrong form); `RakuKit::Exit` — information for a host procedure that the program it entered ended through `exit`.
- `message: String` — the text of the exception in English, as Raku phrases it.
- `line: Int?` — the source line number, from 1, where the error was raised; `nil` when the error has no position.
- `kind: RakuError.Kind` — when the error happened: `.compilation` (the source passed to the call did not compile, no statement ran) or `.execution` (the program was already running; also every error that does not concern the source passed to the call: text compiled by the program itself through `EVAL`, a call or method invoked by the host, misuse of the API, an interpreter that could not be prepared). Program text that is nested too deep is a compilation error: `X::Comp::AdHoc` with the message `The program text is nested too deep`.
- `description` — the same as `message`.

Two errors are equal when they have equal `typeName`, `message`, `line` and `kind`.

### `X::RakuKit::Denied`

A Raku exception class (not a Swift type): raised in the program when the interpreter has `systemAccess == .none` and the program tries to reach the system. The `operation` field names the refused operation the way the program wrote it. It is raised the same way the operation raises its own errors: as a `Failure` where the operation gives a `Failure` (`open`), as a throw where it throws. The program can catch it; when it does not, the host gets a `RakuError` with `typeName` `X::RakuKit::Denied`.

## Versions

- `rakuKitVersion` — `public let rakuKitVersion = "0.1.0"`, the library version (SemVer); raised together with the tag.
- `rakuLanguageVersion` — `public let rakuLanguageVersion = "6.d"`, the version of the Raku language whose behaviour the interpreter reproduces.

## Example

```swift
import RakuKit

// An isolated interpreter: the program reaches no files, no processes, no environment.
var configuration = Interpreter.Configuration()
configuration.arguments = ["first"]
let raku = try Interpreter(configuration: configuration)

// Collect what the program prints instead of sending it to the process.
let captured = Captured()   // any @Sendable-safe box, e.g. an actor or a lock-guarded class
raku.output = { text in captured.append(text) }

// A procedure of the host, callable from Raku.
try raku.register("host-version") { _ in .string("1.0") }

do {
	let sum = try raku.evaluate("my $x = 40; $x + 2")
	print(sum.int ?? -1)      // 42
	print(sum.string ?? "-")  // "-": strict read, the value is an Int, not a Str

	try raku.evaluate("say host-version()")   // delivered to `output`: "1.0\n"

	let list = try raku.evaluate("(1, 2, 3)")
	print(try list.count(), try list.element(at: 2).int ?? -1)   // 3 3

	try raku.evaluate("1 +")   // does not compile: error.kind == .compilation
} catch let error as RakuError {
	print(error.typeName, error.kind, error.message, error.line ?? 0)
}
```

## Not yet available

Additions planned for later stages: `interrupt` (interrupting a running program); cancelling an `async` task is ignored until stage 53; byte-oriented input and output handlers.
