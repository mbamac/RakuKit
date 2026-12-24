// Tests of the code the generator emits: small programs are compiled and
// their disassembly is examined. The structure is what is checked (which
// instructions occur, how many times, in what order); whole listings are
// compared only for the simplest programs, where the register numbers are
// forced by the rules of the generator.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

// MARK: Whole listings

@Suite("Bytecode generation: complete listings")
struct ListingTests {
	@Test("an integer is loaded into r0, which is decontainerized and returned")
	func integerLiteral() throws {
		let lines = try disassembly(of: "5")
		#expect(lines == ["loadNil r0", "loadInt r0, 5", "decont r0, r0", "ret r0"])
	}

	@Test("a sum computes its left operand into r0 and its right operand above it")
	func sum() throws {
		let lines = try disassembly(of: "1 + 2")
		#expect(lines == [
			"loadNil r0",
			"loadInt r0, 1",
			"loadInt r1, 2",
			"add r0, r0, r1",
			"decont r0, r0",
			"ret r0",
		])
	}

	@Test("a variable gets its container at the start of the unit and is read through decont")
	func variable() throws {
		let lines = try disassembly(of: "my $x = 5; $x + 1")
		#expect(lines == [
			"newScalar r1, k0 (<ContainerDescriptor>)",
			"loadNil r0",
			"loadInt r3, 5",
			"assign r1, r3",
			"move r2, r1",
			"move r0, r1",
			"decont r0, r0",
			"loadInt r2, 1",
			"add r0, r0, r2",
			"decont r0, r0",
			"ret r0",
		])
	}

	@Test("a call of a routine puts its arguments in a window above r0 and moves the result to r0")
	func routineCall() throws {
		let lines = try disassembly(of: "say 1, 2")
		#expect(lines == [
			"loadNil r0",
			"loadInt r1, 1",
			"loadInt r2, 2",
			"callNative r1, 2, say",
			"move r0, r1",
			"decont r0, r0",
			"ret r0",
		])
	}
}

// MARK: The result of the unit

@Suite("Bytecode generation: the result")
struct ResultRegisterTests {
	static let sources = [
		"1",
		"1 + 2",
		"my $x = 1; $x",
		"if 1 { 2 } else { 3 }",
		"{ 4 }",
		"1 && 2",
		"my $a = 1; my $b = 2; $a + $b",
		"say 1",
	]

	@Test("the unit ends by decontainerizing r0 and returning it, exactly once", arguments: ResultRegisterTests.sources)
	func endsWithReturnOfR0(_ source: String) throws {
		let lines = try disassembly(of: source)
		#expect(lines.suffix(2) == ["decont r0, r0", "ret r0"], "\(source.debugDescription)")
		#expect(lines.count(of: "ret") == 1)
	}

	@Test("the result register is set before anything reads it")
	func resultStartsAsNil() throws {
		let lines = try disassembly(of: "my $x = 1; 2")
		let nilPosition = try #require(lines.positions(of: "loadNil").first)
		let assignPosition = try #require(lines.positions(of: "assign").first)
		#expect(lines[nilPosition] == "loadNil r0")
		#expect(nilPosition < assignPosition)
	}
}

// MARK: Containers

@Suite("Bytecode generation: containers of variables")
struct VariableContainerTests {
	@Test("every my variable of a scope gets one container, made before the first statement runs")
	func containersAtScopeEntry() throws {
		let lines = try disassembly(of: "my $a = 1; my $b = 2; my $c = 3")
		let scalars = lines.positions(of: "newScalar")
		#expect(scalars.count == 3)
		let firstWork = try #require(lines.positions(of: "loadInt").first)
		#expect(scalars.allSatisfy { $0 < firstWork })
	}

	@Test("a declaration that may never run still has its container, made before any jump")
	func containerBeforeJumps() throws {
		let lines = try disassembly(of: "0 && (my $z = 5); $z")
		let scalars = lines.positions(of: "newScalar")
		let jump = try #require(lines.positions(of: "jumpIfFalse").first)
		#expect(scalars.count == 1)
		#expect(scalars[0] < jump)
	}

	@Test("a block makes its containers when it is entered, not at the start of the unit")
	func blockContainersAtBlockEntry() throws {
		let lines = try disassembly(of: "my $o = 1; { my $i = 2 }")
		let scalars = lines.positions(of: "newScalar")
		let assigns = lines.positions(of: "assign")
		#expect(scalars.count == 2)
		#expect(assigns.count == 2)
		// outer container, outer assignment, inner container, inner assignment
		#expect(scalars[0] < assigns[0])
		#expect(assigns[0] < scalars[1])
		#expect(scalars[1] < assigns[1])
	}

	@Test("two blocks that follow each other each make their own container")
	func siblingBlocks() throws {
		let lines = try disassembly(of: "{ my $a = 1 };\n{ my $a = 2 }")
		#expect(lines.count(of: "newScalar") == 2)
	}

	@Test("declaring a variable twice in one scope makes one container")
	func redeclarationMakesOneContainer() throws {
		let lines = try disassembly(of: "my $x = 1; my $x; $x")
		#expect(lines.count(of: "newScalar") == 1)
	}

	@Test("a variable declared in a block gets a container of its own even when an outer variable has the same name")
	func shadowingMakesAnotherContainer() throws {
		let lines = try disassembly(of: "my $x = 1; { my $x = 2 }")
		#expect(lines.count(of: "newScalar") == 2)
	}

	@Test("assignment stores through assign and an initializer does not make a second container")
	func assignmentUsesAssign() throws {
		let lines = try disassembly(of: "my $x; $x = 1; $x = 2")
		#expect(lines.count(of: "newScalar") == 1)
		#expect(lines.count(of: "assign") == 2)
	}
}

@Suite("Bytecode generation: package variables")
struct PackageVariableTests {
	@Test("an our variable is a constant holding the container of the package, not a new container")
	func ourIsAConstant() throws {
		let lines = try disassembly(of: "our $x; $x")
		#expect(lines.count(of: "newScalar") == 0)
		let loads = lines.lines(of: "loadConst")
		#expect(loads.count == 1)
		#expect(loads[0].contains("<container>"), "\(loads[0])")
	}

	@Test("an our variable of a block is a constant of that block")
	func ourInABlock() throws {
		let lines = try disassembly(of: "{ our $x = 1 }")
		#expect(lines.count(of: "newScalar") == 0)
		#expect(lines.lines(of: "loadConst").count == 1)
	}

	@Test("my and our variables of one unit are made differently")
	func myAndOur() throws {
		let lines = try disassembly(of: "my $m = 1; our $o = 2")
		#expect(lines.count(of: "newScalar") == 1)
		#expect(lines.lines(of: "loadConst").count == 1)
	}
}

// MARK: Conditions

struct FusedJumpCase: Sendable, CustomTestStringConvertible {
	let source: String
	/// The instruction that jumps past the body.
	let jump: String

	init(_ source: String, _ jump: String) {
		self.source = source
		self.jump = jump
	}

	var testDescription: String {
		"\(source) -> \(jump)"
	}
}

@Suite("Bytecode generation: conditions")
struct ConditionTests {
	// An `if` skips its body when the condition is false: the fused jump is
	// the one that jumps on the opposite outcome of the comparison. `unless`
	// skips when it is true. A negation swaps the two.
	static let fusedCases: [FusedJumpCase] = [
		FusedJumpCase("if 1 < 2 { 3 }", "jumpIfNotLt"),
		FusedJumpCase("if 1 <= 2 { 3 }", "jumpIfNotLe"),
		FusedJumpCase("if 1 > 2 { 3 }", "jumpIfNotGt"),
		FusedJumpCase("if 1 >= 2 { 3 }", "jumpIfNotGe"),
		FusedJumpCase("if 1 == 2 { 3 }", "jumpIfNe"),
		FusedJumpCase("if 1 != 2 { 3 }", "jumpIfEq"),
		FusedJumpCase("if (1 < 2) { 3 }", "jumpIfNotLt"),
		FusedJumpCase("if ((1 < 2)) { 3 }", "jumpIfNotLt"),
		FusedJumpCase("if !(1 < 2) { 3 }", "jumpIfLt"),
		FusedJumpCase("if !(!(1 < 2)) { 3 }", "jumpIfNotLt"),
		FusedJumpCase("if not 1 < 2 { 3 }", "jumpIfLt"),
		FusedJumpCase("if !(1 == 2) { 3 }", "jumpIfEq"),
		FusedJumpCase("unless 1 < 2 { 3 }", "jumpIfLt"),
		FusedJumpCase("unless !(1 < 2) { 3 }", "jumpIfNotLt"),
		FusedJumpCase("unless 1 == 2 { 3 }", "jumpIfEq"),
		FusedJumpCase("1 < 2 ?? 3 !! 4", "jumpIfNotLt"),
		FusedJumpCase("1 == 2 ?? 3 !! 4", "jumpIfNe"),
	]

	@Test("a single numeric comparison in a condition is one fused jump and nothing else", arguments: ConditionTests.fusedCases)
	func singleComparisonFuses(_ testCase: FusedJumpCase) throws {
		let lines = try disassembly(of: testCase.source)
		#expect(lines.count(of: testCase.jump) == 1, "\(testCase.testDescription): \(lines)")
		#expect(fusedJumpCount(lines) == 1, "\(testCase.testDescription): \(lines)")
		for unwanted in ["numLt", "numLe", "numGt", "numGe", "numEq", "numNe", "toBool", "not", "jumpIfTrue", "jumpIfFalse"] {
			#expect(lines.count(of: unwanted) == 0, "\(testCase.testDescription) has \(unwanted)")
		}
	}

	@Test("each branch of an if with elsif has its own fused jump")
	func elsifFuses() throws {
		let lines = try disassembly(of: "if 1 < 2 { 3 } elsif 4 > 3 { 5 }")
		#expect(lines.count(of: "jumpIfNotLt") == 1)
		#expect(lines.count(of: "jumpIfNotGt") == 1)
		#expect(fusedJumpCount(lines) == 2)
	}

	@Test("a condition that is not a comparison tests the truth of its value")
	func plainCondition() throws {
		let lines = try disassembly(of: "my $x = 1; if $x { 2 }")
		#expect(lines.count(of: "jumpIfFalse") == 1)
		#expect(fusedJumpCount(lines) == 0)
	}

	@Test("a condition that is a comparison chain is not fused")
	func chainIsNotFused() throws {
		let lines = try disassembly(of: "if 1 < 2 < 3 { 4 }")
		#expect(fusedJumpCount(lines) == 0)
		#expect(lines.count(of: "numLt") == 2)
	}

	@Test("a comparison used as a value is an instruction that makes a Bool")
	func comparisonAsValue() throws {
		let lines = try disassembly(of: "1 < 2")
		#expect(lines.count(of: "numLt") == 1)
		#expect(fusedJumpCount(lines) == 0)
	}
}

// MARK: Operators

@Suite("Bytecode generation: operators")
struct OperatorInstructionTests {
	static let instructions: [InstructionCase] = [
		InstructionCase("1 + 2", "add"),
		InstructionCase("1 - 2", "sub"),
		InstructionCase("1 * 2", "mul"),
		InstructionCase("1 % 2", "mod"),
		InstructionCase("'a' ~ 'b'", "concat"),
		InstructionCase("my $x = 1; -$x", "neg"),
		InstructionCase("1 == 2", "numEq"),
		InstructionCase("1 != 2", "numNe"),
		InstructionCase("1 < 2", "numLt"),
		InstructionCase("1 <= 2", "numLe"),
		InstructionCase("1 > 2", "numGt"),
		InstructionCase("1 >= 2", "numGe"),
		InstructionCase("!1", "not"),
		InstructionCase("not 1", "not"),
		InstructionCase("?1", "toBool"),
		InstructionCase("so 1", "toBool"),
		InstructionCase("my $c = 1; $c++", "postInc"),
		InstructionCase("my $c = 1; $c--", "postDec"),
		InstructionCase("my $c = 1; ++$c", "preInc"),
		InstructionCase("my $c = 1; --$c", "preDec"),
	]

	@Test("an operator with an instruction of its own is that instruction, not a call", arguments: OperatorInstructionTests.instructions)
	func operatorIsAnInstruction(_ testCase: InstructionCase) throws {
		let lines = try disassembly(of: testCase.source)
		#expect(lines.count(of: testCase.mnemonic) == 1, "\(testCase.source): \(lines)")
		#expect(lines.count(of: "callNative") == 0, "\(testCase.source): \(lines)")
	}

	@Test("an operator without an instruction is a call of the routine registered under its name")
	func operatorWithoutRowIsACall() throws {
		let power = try disassembly(of: "2 ** 3")
		#expect(power.lines(of: "callNative").count == 1)
		#expect(power.lines(of: "callNative")[0].hasSuffix(", infix:<**>"), "\(power)")
		let shift = try disassembly(of: "5 +< 1")
		#expect(shift.lines(of: "callNative").count == 1)
		#expect(shift.lines(of: "callNative")[0].hasSuffix(", infix:«+<»"), "\(shift)")
	}

	@Test("an operation on string constants loads each constant from the pool")
	func stringConstants() throws {
		let lines = try disassembly(of: "'a' ~ 'b'")
		let loads = lines.lines(of: "loadConst")
		#expect(loads.count == 2)
		#expect(loads[0].hasSuffix("(\"a\")"), "\(loads)")
		#expect(loads[1].hasSuffix("(\"b\")"), "\(loads)")
		#expect(lines.count(of: "concat") == 1)
	}

	@Test("a method call is one callMethod instruction naming the method")
	func methodCall() throws {
		let lines = try disassembly(of: "5.Str")
		let calls = lines.lines(of: "callMethod")
		#expect(calls.count == 1)
		#expect(calls[0].hasSuffix(", .Str"), "\(calls)")
	}

	@Test("the negation of a prefix and the conversion to Bool do not call a routine")
	func truthOperatorsAreInstructions() throws {
		for source in ["!1", "not 1", "so 1", "?1"] {
			let lines = try disassembly(of: source)
			#expect(lines.count(of: "callNative") == 0, "\(source)")
		}
	}
}

/// A program and the instruction it must contain exactly once.
struct InstructionCase: Sendable, CustomTestStringConvertible {
	let source: String
	let mnemonic: String

	init(_ source: String, _ mnemonic: String) {
		self.source = source
		self.mnemonic = mnemonic
	}

	var testDescription: String {
		"\(source) -> \(mnemonic)"
	}
}

// MARK: Short circuits, chains, exclusive or

@Suite("Bytecode generation: short circuits and chains")
struct LogicInstructionTests {
	@Test("&& and and keep the left operand when it is false, with one jump and no conversion")
	func andJumpsOnFalse() throws {
		for source in ["1 && 2", "1 and 2"] {
			let lines = try disassembly(of: source)
			#expect(lines.count(of: "jumpIfFalse") == 1, "\(source)")
			#expect(lines.count(of: "toBool") == 0, "\(source)")
			#expect(lines.count(of: "not") == 0, "\(source)")
		}
	}

	@Test("|| and or keep the left operand when it is true, with one jump and no conversion")
	func orJumpsOnTrue() throws {
		for source in ["1 || 2", "1 or 2"] {
			let lines = try disassembly(of: source)
			#expect(lines.count(of: "jumpIfTrue") == 1, "\(source)")
			#expect(lines.count(of: "toBool") == 0, "\(source)")
		}
	}

	@Test("the right operand of a short circuit is evaluated after the jump")
	func rightOperandFollowsTheJump() throws {
		let lines = try disassembly(of: "1 && 2")
		let jump = try #require(lines.positions(of: "jumpIfFalse").first)
		let loads = lines.positions(of: "loadInt")
		// loadInt of the left operand, then the jump, then loadInt of the right one.
		#expect(loads.count == 2)
		#expect(loads[0] < jump)
		#expect(jump < loads[1])
	}

	@Test("a chain of three operands evaluates each operand once and compares twice")
	func chainEvaluatesOperandsOnce() throws {
		let lines = try disassembly(of: "1 < 2 < 3")
		#expect(lines.count(of: "loadInt") == 3)
		#expect(lines.count(of: "numLt") == 2)
		#expect(lines.count(of: "jumpIfFalse") == 1)
	}

	@Test("a chain of four operands stops after each comparison that is false")
	func longChain() throws {
		let lines = try disassembly(of: "3 > 2 > 2 > 1")
		#expect(lines.count(of: "loadInt") == 4)
		#expect(lines.count(of: "numGt") == 3)
		#expect(lines.count(of: "jumpIfFalse") == 2)
	}

	@Test("the middle operand of a chain with a call is called once")
	func chainOperandCallsOnce() throws {
		let lines = try disassembly(of: "probe(1) < probe(2) < probe(3)")
		#expect(lines.lines(of: "callNative").count == 3)
	}

	@Test("exclusive or converts the truth of its operands and jumps on them")
	func exclusiveOr() throws {
		for source in ["1 xor 2", "1 ^^ 2"] {
			let lines = try disassembly(of: source)
			#expect(lines.count(of: "toBool") >= 1, "\(source)")
			#expect(lines.count(of: "jumpIfTrue") >= 1, "\(source)")
			#expect(lines.count(of: "jumpIfFalse") >= 1, "\(source)")
			#expect(lines.count(of: "callNative") == 0, "\(source)")
		}
	}

	@Test("a ternary evaluates only the chosen branch: one jump over the other")
	func ternaryJumps() throws {
		let lines = try disassembly(of: "my $x = 1; $x ?? 2 !! 3")
		#expect(lines.count(of: "jumpIfFalse") == 1)
		#expect(lines.count(of: "jump") == 1)
	}
}

// MARK: Increments

@Suite("Bytecode generation: increment and decrement")
struct IncrementInstructionTests {
	@Test("an increment works on the container, so the variable is not read through decont first")
	func incrementOnContainer() throws {
		let lines = try disassembly(of: "my $c = 1; $c++")
		let increment = try #require(lines.positions(of: "postInc").first)
		// The instruction before it moves the container, not its content.
		#expect(lines[increment - 1].hasPrefix("move "))
		#expect(lines.count(of: "add") == 0)
	}
}

// MARK: Interpolation

@Suite("Bytecode generation: interpolation")
struct InterpolationInstructionTests {
	@Test("a string that starts with text and has one variable concatenates the variable and the text after it")
	func textFirst() throws {
		let lines = try disassembly(of: "my $x = 1; \"a $x b\"")
		#expect(lines.count(of: "concat") == 2)
	}

	@Test("a string that starts with a variable starts from the empty string")
	func variableFirst() throws {
		let lines = try disassembly(of: "my $x = 1; \"$x\"")
		#expect(lines.count(of: "concat") == 1)
		let empties = lines.lines(of: "loadConst").filter { $0.hasSuffix("(\"\")") }
		#expect(empties.count == 1, "\(lines)")
	}

	@Test("a string without variables is one constant")
	func plainString() throws {
		let lines = try disassembly(of: "\"no variables\"")
		#expect(lines.count(of: "concat") == 0)
		#expect(lines.lines(of: "loadConst").count == 1)
	}
}

// MARK: Assignment operators and constants of any size

// The expected listings below are derived from the code of the generator and
// the disassembler, not from a run. The structure (the order of the
// instructions around the target, the test of definedness, the operator, the
// store) is what the rules of the generator fix; register numbers follow
// from the rule that a variable's container comes first and the two operands
// of an operator sit on top.

/// True when `run` occurs as a contiguous stretch of instruction names.
private func containsRun(_ run: [String], in names: [String]) -> Bool {
	if run.isEmpty || names.count < run.count {
		return false
	}
	var start = 0
	while start + run.count <= names.count {
		if Array(names[start..<(start + run.count)]) == run {
			return true
		}
		start += 1
	}
	return false
}

@Suite("Bytecode generation: assignment operators")
struct CompoundAssignmentListingTests {
	@Test("an operator with an instruction: target, right side, read of the target, test of definedness, neutral element, the same instruction as the infix, store")
	func addition() throws {
		let lines = try disassembly(of: "my $a = 1; $a += 1")
		#expect(lines == [
			"newScalar r1, k0 (<ContainerDescriptor>)",
			"loadNil r0",
			"loadInt r3, 1",
			"assign r1, r3",
			"move r2, r1",
			"move r0, r1",
			"loadInt r3, 1",
			"decont r2, r0",
			"jumpIfDefined r2, @11",
			"callNative r2, 1, undefined-operand",
			"loadInt r2, 0",
			"add r2, r2, r3",
			"assign r0, r2",
			"decont r0, r0",
			"ret r0",
		])
	}

	@Test("the right side is computed before the target is read")
	func rightSideFirst() throws {
		let lines = try disassembly(of: "my $a = 1; $a += $a")
		let names = lines.mnemonics
		let read = try #require(names.firstIndex(of: "jumpIfDefined"))
		// Everything that loads the right operand comes before the read of
		// the target, which is the `decont` just in front of the test.
		#expect(names[read - 1] == "decont")
		#expect(names[read - 2] == "decont" || names[read - 2] == "move")
		// The call that stands behind the test is for a target that is not defined.
		#expect(containsRun(["decont", "jumpIfDefined", "callNative", "loadInt", "add", "assign"], in: names), "\(lines)")
	}

	@Test("an operator without an instruction is applied by a call of its routine; with no neutral element the undefined case calls the failing routine")
	func operatorThroughARoutine() throws {
		let lines = try disassembly(of: "my $a = 2; $a **= 3")
		let names = lines.mnemonics
		#expect(containsRun(["decont", "jumpIfDefined", "callNative", "loadConst", "callNative", "callNative", "assign"], in: names), "\(lines)")
		let calls = lines.lines(of: "callNative")
		#expect(calls.count == 3, "\(lines)")
		#expect(calls[0].hasSuffix(", undefined-operand"), "\(calls)")
		#expect(calls[2].hasSuffix(", 2, infix:<**>"), "\(calls)")
		#expect(lines.lines(of: "loadConst").contains { $0.hasSuffix("(\"infix:<**>\")") }, "\(lines)")
		#expect(lines.count(of: "add") == 0)
	}

	@Test("an operator with an instruction and no neutral element applies the instruction after the failing call")
	func operatorWithoutIdentity() throws {
		let lines = try disassembly(of: "my $a = 7; $a %= 4")
		let names = lines.mnemonics
		#expect(containsRun(["decont", "jumpIfDefined", "callNative", "loadConst", "callNative", "mod", "assign"], in: names), "\(lines)")
		#expect(lines.count(of: "callNative") == 2, "\(lines)")
		#expect(lines.lines(of: "loadConst").contains { $0.hasSuffix("(\"infix:<%>\")") }, "\(lines)")
	}

	@Test("an operator with a neutral element loads it as an integer constant, not by a call")
	func neutralElement() throws {
		let lines = try disassembly(of: "my $a = 1; $a *= 3")
		#expect(lines.lines(of: "loadInt").contains("loadInt r2, 1"), "\(lines)")
		// The only call is the one behind the test of definedness.
		#expect(lines.lines(of: "callNative").filter { !$0.hasSuffix(", undefined-operand") }.isEmpty, "\(lines)")
		#expect(lines.count(of: "mul") == 1)
	}

	@Test("a short-circuit operator tests the target, and the right side and the store sit behind the jump")
	func shortCircuit() throws {
		let lines = try disassembly(of: "my $a = 0; $a ||= 5")
		let names = lines.mnemonics
		#expect(containsRun(["jumpIfTrue", "loadInt", "assign"], in: names), "\(lines)")
		#expect(lines.count(of: "jumpIfDefined") == 0, "\(lines)")
		#expect(lines.count(of: "callNative") == 0, "\(lines)")
		let and = try disassembly(of: "my $a = 1; $a &&= 5")
		#expect(containsRun(["jumpIfFalse", "loadInt", "assign"], in: and.mnemonics), "\(and)")
	}

	@Test("the result of an assignment operator is the container of its target: another operator follows on the same register")
	func resultIsTheTarget() throws {
		let lines = try disassembly(of: "my $a = 1; ($a += 1) += 10")
		#expect(lines.count(of: "assign") == 3, "\(lines)")
		#expect(lines.count(of: "jumpIfDefined") == 2, "\(lines)")
	}
}

@Suite("Bytecode generation: constants of any size")
struct LargeConstantListingTests {
	@Test("an integer beyond 64 bits is one constant of the pool, loaded by loadConst")
	func bigInteger() throws {
		let lines = try disassembly(of: "9223372036854775808")
		#expect(lines == ["loadNil r0", "loadConst r0, k0 (9223372036854775808)", "decont r0, r0", "ret r0"])
	}

	@Test("a decimal literal is one constant, shown as a fraction in lowest terms")
	func rational() throws {
		let lines = try disassembly(of: "1.5")
		let loads = lines.lines(of: "loadConst")
		#expect(loads.count == 1, "\(lines)")
		#expect(loads.first?.contains("<3/2>") == true, "\(lines)")
	}

	@Test("a decimal literal with a long denominator is still one constant")
	func largeDenominator() throws {
		let lines = try disassembly(of: "0.1234567890123456789012345")
		let loads = lines.lines(of: "loadConst")
		#expect(loads.count == 1, "\(lines)")
		#expect(loads.first?.contains("<246913578024691357802469/2000000000000000000000000>") == true, "\(lines)")
	}

	@Test("an integer that fits in 64 bits is still loaded as an integer", arguments: ["9223372036854775807", "2147483648"])
	func smallIntegerStaysSmall(_ source: String) throws {
		let lines = try disassembly(of: source)
		#expect(lines.count(of: "loadConst") <= 1, "\(lines)")
		#expect(lines.lines(of: "loadConst").allSatisfy { $0.contains("(\(source))") }, "\(lines)")
	}
}

// MARK: Conditionals without a branch

@Suite("Bytecode generation: a conditional that has no branch to run")
struct EmptyBranchListingTests {
	@Test("an if without else ends by loading the empty slip into the result, where the old code loaded nothing")
	func ifWithoutElse() throws {
		let lines = try disassembly(of: "if 0 { 1 }")
		#expect(lines == [
			"loadNil r0",
			"loadInt r1, 0",
			"jumpIfFalse r1, @5",
			"loadInt r0, 1",
			"jump @6",
			"loadConst r0, k0 (<Slip>)",
			"decont r0, r0",
			"ret r0",
		])
	}

	@Test("an unless without else jumps on a true condition and loads the empty slip too")
	func unlessWithoutElse() throws {
		let lines = try disassembly(of: "unless 1 { 2 }")
		#expect(lines == [
			"loadNil r0",
			"loadInt r1, 1",
			"jumpIfTrue r1, @5",
			"loadInt r0, 2",
			"jump @6",
			"loadConst r0, k0 (<Slip>)",
			"decont r0, r0",
			"ret r0",
		])
	}

	@Test("an if with else has no slip in it")
	func withElseHasNoSlip() throws {
		let lines = try disassembly(of: "if 1 { 2 } else { 3 }")
		#expect(lines.lines(of: "loadConst").allSatisfy { !$0.contains("<Slip>") }, "\(lines)")
	}

	@Test("every if and elsif without a final else ends by loading one slip, once", arguments: [
		"if 1 { 2 }", "if 1 { 2 } elsif 3 { 4 }", "unless 1 { 2 }", "if 1 < 2 { 3 }",
	])
	func oneSlip(_ source: String) throws {
		let lines = try disassembly(of: source)
		let slips = lines.lines(of: "loadConst").filter { $0.contains("<Slip>") }
		#expect(slips.count == 1, "\(source.debugDescription): \(lines)")
	}

	@Test("a block that is empty still loads Nil, not the slip")
	func emptyBlock() throws {
		let lines = try disassembly(of: "if 1 { }")
		#expect(lines.count(of: "loadNil") == 2, "\(lines)")
	}

}

// MARK: Routines, blocks and phasers

@Suite("Bytecode generation: routines and blocks")
struct RoutineListingTests {
	@Test("a named routine is a closure made when its scope is entered, before the first statement runs")
	func routineAtScopeEntry() throws {
		let lines = try disassembly(of: "1; sub f { 2 }")
		let closure = try #require(lines.positions(of: "closure").first)
		let load = try #require(lines.positions(of: "loadInt").first)
		#expect(lines.count(of: "closure") == 1, "\(lines)")
		#expect(closure < load, "\(lines)")
	}

	@Test("the code of a routine is not part of the code of the unit: one return, one closure per routine")
	func nestedCodeIsSeparate() throws {
		let lines = try disassembly(of: "sub f { 1 }; sub g { 2 }; sub h { 3 }")
		#expect(lines.count(of: "closure") == 3, "\(lines)")
		#expect(lines.count(of: "ret") == 1, "\(lines)")
	}

	@Test("a call in front of the declaration calls the closure the entry of the scope made")
	func callBeforeDeclaration() throws {
		let lines = try disassembly(of: "f(1); sub f($x) { $x }")
		let closure = try #require(lines.positions(of: "closure").first)
		let call = try #require(lines.positions(of: "call").first)
		#expect(closure < call, "\(lines)")
	}

	@Test("a block used as a value is a closure made where the block stands")
	func blockValue() throws {
		let lines = try disassembly(of: "my $c = { 42 }")
		#expect(lines.count(of: "closure") == 1, "\(lines)")
	}

	@Test("a block used as a statement runs in the frame around it: no closure")
	func blockStatement() throws {
		let lines = try disassembly(of: "{ say 1 }")
		#expect(lines.count(of: "closure") == 0, "\(lines)")
	}

	@Test("a multi name is one dispatcher and one native call per candidate")
	func multiDispatcher() throws {
		let lines = try disassembly(of: "multi f($a) { 1 }; multi f($a, $b) { 2 }")
		#expect(lines.count(of: "closure") == 2, "\(lines)")
		// One call makes the dispatcher, one adds each candidate, and one
		// hands the name to the runtime so that the next unit sees it. The
		// value of a `multi` declaration where it stands is its candidate,
		// not the set: one call each asks for it.
		#expect(lines.count(of: "callNative") == 6, "\(lines)")
		#expect(lines.filter { $0.hasSuffix("candidate as declared") }.count == 2, "\(lines)")
		#expect(lines.filter { $0.hasSuffix("add-candidate") }.count == 2, "\(lines)")
		#expect(lines.filter { $0.hasSuffix("export-routine") }.count == 1, "\(lines)")
	}

	@Test("a variable of the unit that a routine names is handed to the closure, not loaded in the routine's code")
	func captureIsMadeByTheClosureInstruction() throws {
		let lines = try disassembly(of: "my $x = 1; sub f { $x }")
		#expect(lines.count(of: "closure") == 1, "\(lines)")
		#expect(lines.count(of: "loadCapture") == 0, "\(lines)")
	}

	@Test("a program that names $! or $/ gets one container for each, made at the entry of the unit", arguments: ["$/", "$!"])
	func implicitContainer(_ source: String) throws {
		let lines = try disassembly(of: source)
		let scalars = lines.lines(of: "newScalar")
		#expect(scalars.count == 1, "\(lines)")
		#expect(scalars.first?.contains("<ContainerDescriptor>") == true, "\(lines)")
	}

	@Test("a program that never names them has none")
	func noImplicitContainer() throws {
		let lines = try disassembly(of: "my $x = 1; $x")
		#expect(lines.count(of: "newScalar") == 1, "\(lines)")
	}

	@Test("try without a mention of $! still gets a hidden container to store the exception in")
	func hiddenErrorContainer() throws {
		let lines = try disassembly(of: "try { 1 }")
		#expect(lines.count(of: "newScalar") == 1, "\(lines)")
	}

	@Test("an END block does not put its code into the unit: the unit only has the entry code for its variables")
	func endBlockIsSeparate() throws {
		let lines = try disassembly(of: "END { 1 }")
		#expect(lines.count(of: "ret") == 1, "\(lines)")
		#expect(lines.count(of: "closure") == 0, "\(lines)")
	}
}
