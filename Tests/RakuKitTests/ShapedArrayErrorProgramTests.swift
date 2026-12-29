// The errors of arrays with a shape, run as whole programs through the public
// API: the classes with their fields and texts, indices out of range (an
// exception, never a `Failure`), too few and too many dimensions.
//
// Expected values come from running the language. Where the language dies
// inside (the message for a natively typed array of two dimensions, binding a
// value of another type), the texts and classes are those of the other arrays.

import RakuKit
import Testing

@Suite("Programs: an array with a shape keeps its size")
struct FixedDimensionErrorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a[2]; try { @a.push(1) }; say $!.^name; say $!.operation; say $!.message"#, "X::IllegalOnFixedDimensionArray\npush\nCannot push a fixed-dimension array\n"),
		PrintedCase(#"my @a[2]; try { @a.append(1) }; say $!.operation; try { @a.pop }; say $!.operation; try { @a.shift }; say $!.operation"#, "append\npop\nshift\n"),
		PrintedCase(#"my @a[2]; try { @a.unshift(1) }; say $!.operation; try { @a.prepend(1) }; say $!.operation; try { @a.splice(0, 1) }; say $!.operation"#, "unshift\nprepend\nsplice\n"),
		PrintedCase(#"my @a[2]; try { push @a, 1 }; say $!.operation; try { pop @a }; say $!.operation"#, "push\npop\n"),
		PrintedCase(#"my Int @a[2]; try { @a.push("x") }; say $!.^name; my int @n[2;2]; try { @n.push(1) }; say $!.^name"#, "X::IllegalOnFixedDimensionArray\nX::IllegalOnFixedDimensionArray\n"),
		PrintedCase(#"my @a[3]; my @s = 1, 2; try { @a <== @s }; say $!.^name; say $!.operation"#, "X::IllegalOnFixedDimensionArray\nappend\n"),
		PrintedCase(#"my @a[2;2]; try { @a.reverse }; say $!.^name; say $!.operation; try { @a.rotate }; say $!.operation"#, "X::IllegalOnFixedDimensionArray\nreverse\nrotate\n"),
	]

	@Test("an operation that changes the size is refused", arguments: FixedDimensionErrorProgramTests.cases)
	func refused(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: too few and too many dimensions")
struct DimensionCountErrorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a[2;2]; try { @a[0] = 1 }; say $!.^name; say $!.operation; say $!.got-dimensions; say $!.needed-dimensions; say $!.message"#, "X::NotEnoughDimensions\nassign to\n1\n2\nCannot assign to a 2 dimension array with only 1 dimensions\n"),
		PrintedCase(#"my @a[2;2]; try { @a[0] := 1 }; say $!.^name; say $!.operation; try { @a[0]:delete }; say $!.^name; say $!.operation"#, "X::NotEnoughDimensions\nbind to\nX::NotEnoughDimensions\ndelete from\n"),
		PrintedCase(#"try { my @a[] }; say $!.^name; say $!.operation; say $!.got-dimensions; say $!.message"#, "X::NotEnoughDimensions\ncreate\n0\nCannot create a  dimension array with only 0 dimensions\n"),
		PrintedCase(#"try { Array.new(:shape(())) }; say $!.^name"#, "X::NotEnoughDimensions\n"),
		PrintedCase(#"my int @a[2;2]; try { @a[0;0;0] }; say $!.^name; say $!.operation; say $!.got-dimensions; say $!.needed-dimensions; say $!.message"#, "X::TooManyDimensions\naccess\n3\n2\nCannot access a 2 dimension array with 3 dimensions\n"),
		PrintedCase(#"my int @a[2;2]; try { @a[0;0;0] = 1 }; say $!.^name; say $!.operation"#, "X::TooManyDimensions\nassign to\n"),
		PrintedCase(#"my @a[2;2]; @a[0;1;0] = 5; say @a[0;1].raku; say @a[0;1;0]"#, "$[5]\n5\n"),
		PrintedCase(#"my @a[2;2]; try { @a[0] }; say $!.^name; say $!.feature; try { @a.AT-POS(0) }; say $!.^name"#, "X::NYI\nPartially dimensioned views of shaped arrays\nX::NYI\n"),
		PrintedCase(#"my @a[2;2]; try { @a[0,1] }; say $!.^name; try { @a[*-1] }; say $!.^name; try { @a[0][1] }; say $!.^name"#, "X::NYI\nX::NYI\nX::NYI\n"),
		PrintedCase(#"my int @a[2;2]; try { @a[0] }; say $!.^name; try { @a[0] = 1 }; say $!.^name"#, "X::NYI\nX::NotEnoughDimensions\n"),
		PrintedCase(#"my @a[2;2]; say @a[0]:exists; say @a[2]:exists"#, "True\nFalse\n"),
	]

	@Test("a subscript needs as many indices as the shape has", arguments: DimensionCountErrorProgramTests.cases)
	func dimensions(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a shape that is not allowed")
struct IllegalShapeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"try { my @a[0] }; say $!.^name; say $!.dim; say $!.message"#, "X::IllegalDimensionInShape\n0\nIllegal dimension in shape: 0. All dimensions must be integers bigger than 0\n"),
		PrintedCase(#"try { my @a[-1] }; say $!.dim; try { my @b[0.5] }; say $!.dim; try { my @c[2;0] }; say $!.dim; try { my @d[2**70] }; say $!.dim"#, "-1\n0\n0\n1180591620717411303424\n"),
		PrintedCase(#"if False { my @a[0] }; say 5"#, "5\n"),
		PrintedCase(#"class C { has @.a[0] }; say 1; try { C.new }; say $!.^name"#, "1\nX::IllegalDimensionInShape\n"),
		PrintedCase(#"try { Array.new(:shape(0)) }; say $!.^name; try { array[int].new(:shape(2;0)) }; say $!.^name"#, "X::IllegalDimensionInShape\nX::IllegalDimensionInShape\n"),
		PrintedCase(#"try { my @a[2;*] }; say $!.^name; say $!.feature; try { my @b[*;2] }; say $!.feature"#, "X::NYI\nJagged array shapes\nJagged array shapes\n"),
		PrintedCase(#"try { my @a[1..3] }; say $!.^name; say $!.message"#, "X::AdHoc\nSetting a shape with a Range not allowed: 1..3\n"),
		PrintedCase(#"try { my @a[*-1] }; say $!.^name; try { my @b["x"] }; say $!.^name"#, "X::Multi::NoMatch\nX::Str::Numeric\n"),
	]

	@Test("a dimension has to be a positive integer", arguments: IllegalShapeProgramTests.cases)
	func illegal(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: data of another structure for an array with a shape")
struct ShapeAssignmentErrorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a[2;2]; try { @a = 1, 2, 3, 4 }; say $!.^name; say $!.shape; say $!.message"#, "X::Assignment::ToShaped\n(2 2)\nAssignment to array with shape 2 2 must provide structured data\n"),
		PrintedCase(#"my @a[2;2]; try { @a = <a b c d> }; say $!.^name; try { @a = Nil }; say $!.^name; try { @a = ((1, 2)) }; say $!.^name; try { @a = (1, 2), 3 }; say $!.^name"#, "X::Assignment::ToShaped\nX::Assignment::ToShaped\nX::Assignment::ToShaped\nX::Assignment::ToShaped\n"),
		PrintedCase(#"my int @a[2;2]; try { @a = 1, 2, 3, 4 }; say $!.^name; say $!.message"#, "X::Assignment::ToShaped\nAssignment to array with shape 2 2 must provide structured data\n"),
		PrintedCase(#"my @a[2;2]; my @b[4]; try { @a = @b }; say $!.^name; try { Array.new(:shape(2, 2), 1, 2, 3, 4) }; say $!.^name"#, "X::Assignment::ToShaped\nX::Assignment::ToShaped\n"),
		PrintedCase(#"my @a[2;2] = (1, 2), (3, 4); try { @a .= sort }; say $!.^name"#, "X::Assignment::ToShaped\n"),
		PrintedCase(#"my @a[2;2]; my @b[2;3]; try { @a = @b }; say $!.^name; say $!.action; say $!.source-shape; say $!.target-shape; say $!.message"#, "X::Assignment::ArrayShapeMismatch\nassign\n(2 3)\n(2 2)\nCannot assign an array of shape 2 3 to an array of shape 2 2\n"),
		PrintedCase(#"my @a[3]; my @b[2] = 1, 2; try { @a = @b }; say $!.^name; say $! ~~ X::ArrayShapeMismatch"#, "X::Assignment::ArrayShapeMismatch\nTrue\n"),
		PrintedCase(#"my @a[2;2]; try { @a .= new(:shape(2, 3), <a b c>, <d e f>) }; say $!.^name"#, "X::Assignment::ArrayShapeMismatch\n"),
		PrintedCase(#"my @a[2]; try { @a = Empty }; say $!.^name; say $!.message"#, "X::AdHoc\nCannot Empty a shaped array as its size is fixed\n"),
	]

	@Test("the data must have the structure of the shape", arguments: ShapeAssignmentErrorProgramTests.cases)
	func structure(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: an index out of the shape")
struct ShapeRangeErrorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a[2;2]; try { @a[2;0]; say "no" }; say $!.^name; say $!.message"#, "X::AdHoc\nIndex 2 for dimension 1 out of range (must be 0..1)\n"),
		PrintedCase(#"my @a[2;3]; try { @a[0;3] = 1 }; say $!.message; try { @a[0;3]++ }; say $!.message"#, "Index 3 for dimension 2 out of range (must be 0..2)\nIndex 3 for dimension 2 out of range (must be 0..2)\n"),
		PrintedCase(#"my @a[2;2]; try { @a[2;0] := 1 }; say $!.message; try { @a[2;0]:delete }; say $!.message"#, "Index 2 for dimension 1 out of range (must be 0..1)\nIndex 2 for dimension 1 out of range (must be 0..1)\n"),
		PrintedCase(#"my @a[2;2]; say @a[2;0]:exists; say @a[0;5]:exists"#, "False\nFalse\n"),
		PrintedCase(#"my @a[2;2]; my $i = -1; try { @a[$i;0] }; say $!.^name; try { @a[0;$i] = 1 }; say $!.^name"#, "X::AdHoc\nX::AdHoc\n"),
		PrintedCase(#"my @a[3]; try { @a[3] }; say $!.message; try { @a[3] = 1 }; say $!.message"#, "Index 3 for dimension 1 out of range (must be 0..2)\nIndex 3 for dimension 1 out of range (must be 0..2)\n"),
		PrintedCase(#"my @a[3]; try { @a[1,3].eager; say "no" }; say $!.^name; try { @a[0..5].eager; say "no" }; say $!.^name"#, "X::AdHoc\nX::AdHoc\n"),
		PrintedCase(#"my int @a[2;2]; try { @a[2;0]; say "no" }; say $!.message; try { @a[0;2] = 1 }; say $!.message"#, "Index 2 for dimension 1 out of range (must be 0..1)\nIndex 2 for dimension 2 out of range (must be 0..1)\n"),
		PrintedCase(#"my @a[3]; try { @a = 1, 2, 3, 4 }; say $!.message; say @a"#, "Index 3 for dimension 1 out of range (must be 0..2)\n[(Any) (Any) (Any)]\n"),
		PrintedCase(#"my @a[2;2]; try { @a = (1, 2), (3, 4), (5, 6) }; say $!.message; try { @a = (1, 2, 3), (4,) }; say $!.message"#, "Index 2 for dimension 1 out of range (must be 0..1)\nIndex 2 for dimension 2 out of range (must be 0..1)\n"),
	]

	@Test("an index out of the shape throws", arguments: ShapeRangeErrorProgramTests.cases)
	func range(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: what an element of an array with a shape refuses")
struct ShapedElementErrorProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my Int @a[2]; try { @a[0] = "x" }; say $!.^name; say $!.message"#, "X::TypeCheck::Assignment\nType check failed for an element of @a; expected Int but got Str (\"x\")\n"),
		PrintedCase(#"my Int @a[2]; try { @a[0] := "x" }; say $!.^name; say @a[0]:exists"#, "X::TypeCheck::Binding::Parameter\nFalse\n"),
		PrintedCase(#"try { Array[Int].new(:shape(2), "x") }; say $!.^name"#, "X::TypeCheck::Assignment\n"),
		PrintedCase(#"my num @n[2]; my int @i[2]; try { @i = @n }; say $!.^name"#, "X::AdHoc\n"),
		PrintedCase(#"my int @a[2;2]; try { @a[0;0]:delete }; say $!.^name; say $!.message; try { @a[0;0] := 1 }; say $!.^name; say $!.message"#, "X::Delete\nCannot delete from a natively typed shaped array\nX::Bind\nCannot bind to a natively typed shaped array\n"),
		PrintedCase(#"my int @a[2]; try { @a[0] := 1 }; say $!.^name; say $!.target; try { @a[0]:delete }; say $!.^name; say $!.target"#, "X::Bind\na native int array\nX::Delete\na native int array\n"),
		PrintedCase(#"my int @a[2;2]; try { @a[0;0] = "x" }; say $!.defined; say @a[0;0]"#, "True\n0\n"),
	]

	@Test("a value of another type, deleting and binding are refused", arguments: ShapedElementErrorProgramTests.cases)
	func refused(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
