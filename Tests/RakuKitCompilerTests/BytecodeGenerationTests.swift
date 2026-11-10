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
