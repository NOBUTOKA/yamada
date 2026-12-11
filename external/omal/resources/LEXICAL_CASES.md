# Lexical cases

These cases record how MATLAB reads source text: where statements end, when a statement uses command syntax, and which blocks are open around each statement. omal's rules in [ARCHITECTURE.md](../doc/ARCHITECTURE.md) are stated from them, and omal's tests check its reading against every case.

## Reading a case

Each case has a name, a `matlab` block with the source, and a `json` block with the reading expected from it. The `json` block lists the members of one JSON object without the enclosing braces.

- `func` stands for any function that is not a keyword. It is reserved for that role; a case that needs a variable uses another name.
- The source is the exact text between the fences, without the line break before the closing fence. White space at the start and end of its lines is part of it.

The `json` block has these fields. Only `statements` is always present; a field that is absent is not checked.

| Field | Meaning |
| --- | --- |
| `statements` | The text of each statement, as `SourceStatement.Text` holds it: without comments, with a continuation read as one space, and without the terminating semicolon or comma |
| `context` | The kinds of the blocks open where the source starts, outermost first; absent at the top of a file |
| `commands` | Whether each statement uses command syntax |
| `blocks` | The blocks open before each statement, joined with `/` |
| `terminated` | Whether each statement ends with a semicolon or comma |
| `attached` | Whether each statement is a control body that touches its header |
| `given` | Statements that set the variables the case reads before it runs; omal does not read them |
| `probeFunctions` | Names the case calls as functions; the probe defines each to record its calls, as it does `func` |
| `observed` | What running the case in MATLAB did: the calls to `func` and the names in `probeFunctions`, the command window output with each variable display on one line and without blank lines, the variables the case bound or changed with their values as MATLAB text, and the identifier of the error that stopped it |
| `fileOmitsFunctionEnds` | `true` when the source is a function file that omits the end of every function; the probe runs it as a file of its own, and omal reads it with `FileOmitsFunctionEnds=true` |
| `lineEnding` | The code units of every line break of the source: `CRLF`, `LFCR`, `CR`, `VT`, or `FF`; the source is shown with plain line breaks |

## Checking the cases in MATLAB

[probeLexicalCases](../tools/probeLexicalCases.m) runs every case in MATLAB, with `func` defined to record its arguments, and compares what happens with the `observed` field of the case. Run it when a new MATLAB release is supported. It executes the sources of this file, and one case runs `echo` in the shell.

## Writing a case

- A case shows one behavior, and its section says which behavior.
- A case must tell MATLAB's reading apart from the readings it could be mistaken for. For example, a transpose is shown on a value whose transpose has another size.

## Statements

### Block comments

Block comments open and close only on lines of their own, nest, and hide whole lines.

#### ownLineBlockComment

```matlab
func a
%{
func inside
%}
func after
```

```json
"statements": ["func a", "func after"],
"observed": {"calls": ["func('a')", "func('after')"]}
```

#### midLineBlockOpenIsLineComment

```matlab
disp(1); %{
func next
```

```json
"statements": ["disp(1)", "func next"],
"observed": {"calls": ["func('next')"], "output": "     1"}
```

#### nestedBlockComment

```matlab
%{
%{
func x
%}
func still
%}
func after
```

```json
"statements": ["func after"],
"observed": {"calls": ["func('after')"]}
```

#### closeWithTextStaysInComment

```matlab
%{
%} still
func x
%}
func after
```

```json
"statements": ["func after"],
"observed": {"calls": ["func('after')"]}
```

#### indentedDelimiters

```matlab
  %{  
func x
	%}	
func after
```

```json
"statements": ["func after"],
"observed": {"calls": ["func('after')"]}
```

#### crlfBlockComment

```matlab
%{
func x
%}
func after
```

```json
"statements": ["func after"],
"lineEnding": "CRLF",
"observed": {"calls": ["func('after')"]}
```

#### blockCommentInsideBrackets

```matlab
x = [1
%{
2
%}
3];
```

```json
"statements": ["x = [1\n3]"],
"observed": {"variables": {"x": "[1;3]"}}
```

#### continuationAcrossBlockComment

```matlab
y = 1 + ...
%{
func x
%}
2;
```

```json
"statements": ["y = 1 +  2"],
"observed": {"variables": {"y": "3"}}
```

### Line endings

MATLAB ends a line at LF, CR, VT, or FF, and reads CR LF and LF CR each as one line ending. Every ending closes comments, continuations, rows, and command arguments as LF does, and delimits the lines of block comments.

#### crBlockComment

```matlab
%{
func x
%}
func after
```

```json
"statements": ["func after"],
"lineEnding": "CR",
"observed": {"calls": ["func('after')"]}
```

#### crEndsCommentAndCommand

```matlab
func a % c
func b
```

```json
"statements": ["func a", "func b"],
"commands": [true, true],
"lineEnding": "CR",
"observed": {"calls": ["func('a')", "func('b')"]}
```

#### lfcrBlockComment

LF CR is one line ending, so the line after it starts with `%{`.

```matlab
%{
func x
%}
func after
```

```json
"statements": ["func after"],
"lineEnding": "LFCR",
"observed": {"calls": ["func('after')"]}
```

#### vtEndsCommentAndCommand

```matlab
func a % c
func b
```

```json
"statements": ["func a", "func b"],
"commands": [true, true],
"lineEnding": "VT",
"observed": {"calls": ["func('a')", "func('b')"]}
```

#### vtEndsContinuation

```matlab
func(1 + ... c
2)
```

```json
"statements": ["func(1 +  2)"],
"lineEnding": "VT",
"observed": {"calls": ["func(3)"]}
```

#### ffBlockComment

```matlab
%{
func x
%}
func after
```

```json
"statements": ["func after"],
"lineEnding": "FF",
"observed": {"calls": ["func('after')"]}
```

#### ffBreaksRow

```matlab
func([1
2])
```

```json
"statements": ["func([12])"],
"lineEnding": "FF",
"observed": {"calls": ["func([1;2])"]}
```

### Command arguments across lines

Command arguments do not open brackets or double-quoted text across lines.

#### commandOpenParenthesis

```matlab
disp a(b
func x
```

```json
"statements": ["disp a(b", "func x"],
"commands": [true, true],
"observed": {"calls": ["func('x')"], "output": "a(b"}
```

#### commandDoubleQuote

```matlab
disp a"b
func x
```

```json
"statements": ["disp a\"b", "func x"],
"commands": [true, true],
"observed": {"calls": ["func('x')"], "output": "a\"b"}
```

#### commandClosingBrackets

```matlab
disp ]
disp }
func .5
```

```json
"statements": ["disp ]", "disp }", "func .5"],
"commands": [true, true, true],
"observed": {"calls": ["func('.5')"], "output": "]\n}"}
```

### White space and the choice of syntax

White space after the first word and after an operator selects the syntax.

#### commandBeforeTouchingOperator

An operator after white space that touches the next token makes command syntax.

```matlab
func -1
func ./1
func ==1
```

```json
"statements": ["func -1", "func ./1", "func ==1"],
"commands": [true, true, true],
"observed": {"calls": ["func('-1')", "func('./1')", "func('==1')"]}
```

#### expressionAroundSpacedOperator

White space on both sides of a binary operator makes function syntax.

```matlab
func - 1
func == 1
```

```json
"statements": ["func - 1", "func == 1"],
"commands": [false, false],
"observed": {"error": "MATLAB:TooManyOutputs"}
```

#### commandBeforeLineEndOperator

An operator that ends the line, before a comment or not, makes command syntax.

```matlab
func +
func + % c
```

```json
"statements": ["func +", "func +"],
"commands": [true, true],
"observed": {"calls": ["func('+')", "func('+')"]}
```

#### commandBeforeDoubledOperator

`++` is not an operator, so white space on both sides still makes command syntax.

```matlab
func ++ 1
```

```json
"statements": "func ++ 1",
"commands": true,
"observed": {"calls": ["func('++', '1')"]}
```

#### commandBeforeSpacedNot

`~` is not a binary operator, so white space on both sides still makes command syntax.

```matlab
func ~ 1
```

```json
"statements": "func ~ 1",
"commands": true,
"observed": {"calls": ["func('~', '1')"]}
```

#### functionBeforeParenthesis

An opening parenthesis after white space makes function syntax.

```matlab
func (1)
```

```json
"statements": "func (1)",
"commands": false,
"observed": {"calls": ["func(1)"]}
```

#### assignmentBeforeEquals

An equals sign after white space makes an assignment, even when it touches the value.

```matlab
func =1;
```

```json
"statements": "func =1",
"commands": false,
"observed": {"variables": {"func": "1"}}
```

#### commandBeforeQuestionMark

A question mark is not an operator, so it starts a command argument.

```matlab
func ? double
```

```json
"statements": "func ? double",
"commands": true,
"observed": {"calls": ["func('?', 'double')"]}
```

#### continuedBinaryOperator

```matlab
func + ...
1
```

```json
"statements": ["func +  1"],
"commands": [false],
"observed": {"error": "MATLAB:TooManyOutputs"}
```

#### keywordIsNotCommand

A keyword before a word does not make command syntax. `global` makes `func` a variable even where it never runs, which no call could do, so `func("foo")` does not call the function.

```matlab
if false
global func
end
func("foo")
```

```json
"statements": ["if false", "global func", "end", "func(\"foo\")"],
"commands": [false, false, false, false],
"observed": {"error": "MATLAB:UndefinedFunction"}
```

### An equals sign after a member or brace

Before .name or {, an equals sign later on the line outside quotes and brackets selects function syntax.

#### assignmentAfterMember

A member reference followed by an equals sign later on the line is an assignment.

```matlab
v .a = 6;
v . ('b') = 7;
disp([v.a v.b])
```

```json
"statements": ["v .a = 6", "v . ('b') = 7", "disp([v.a v.b])"],
"commands": [false, false, false],
"observed": {"output": "     6     7", "variables": {"v": "struct"}}
```

#### assignmentAfterBrace

A brace index followed by an equals sign later on the line is an assignment.

```matlab
c {1} = 2;
disp(c{1})
```

```json
"statements": ["c {1} = 2", "disp(c{1})"],
"commands": [false, false],
"observed": {"output": "     2", "variables": {"c": "cell"}}
```

#### comparisonAfterMemberOrBrace

A double equals sign counts as an equals sign, so a member reference or brace index before it makes function syntax.

```matlab
v .foo ==1
c {1}==1
x {1''} == 8
```

```json
"given": "v.foo = 1; c = {1}; x = {8};",
"statements": ["v .foo ==1", "c {1}==1", "x {1''} == 8"],
"commands": [false, false, false],
"observed": {"output": "ans = logical 1\nans = logical 1\nans = logical 1", "variables": {"ans": "true"}}
```

#### commandWithoutEquals

Without an equals sign later on the line, a member reference after white space makes command syntax.

```matlab
func .foo < 1
```

```json
"statements": "func .foo < 1",
"commands": true,
"observed": {"calls": ["func('.foo', '<', '1')"]}
```

#### equalsInsideBrackets

An equals sign inside brackets does not count.

```matlab
func .foo(1 == 2)
```

```json
"statements": "func .foo(1 == 2)",
"commands": true,
"observed": {"calls": ["func('.foo(1 == 2)')"]}
```

#### equalsInsideQuotes

An equals sign inside single or double quotes does not count.

```matlab
func .foo 'a = 6'
func .foo "a = 6"
```

```json
"statements": ["func .foo 'a = 6'", "func .foo \"a = 6\""],
"commands": [true, true],
"observed": {"calls": ["func('.foo', 'a = 6')", "func('.foo', '\"a', '=', '6\"')"]}
```

#### commandBeforeName

The lookahead applies only before a dot or brace, so a name before an equals sign makes command syntax.

```matlab
func a = 6
```

```json
"statements": "func a = 6",
"commands": true,
"observed": {"calls": ["func('a', '=', '6')"]}
```

#### commandBeforeDynamicField

A dot that touches an opening parenthesis is not a member reference, so the line uses command syntax.

```matlab
func .('foo') = 6
```

```json
"statements": "func .('foo') = 6",
"commands": true,
"observed": {"calls": ["func('.(''foo'')', '=', '6')"]}
```

#### quoteInBraceHidesEquals

A single quote inside the brace opens text, which hides the equals sign.

```matlab
func {1'} == 8
```

```json
"statements": "func {1'} == 8",
"commands": true,
"observed": {"calls": ["func('{1''}', '==', '8')"]}
```

### Quotes in command arguments

Single quotes open text in command arguments only outside brackets.

#### textHidesSeparators

Quoted text in a command argument hides the semicolons in it, and a doubled quote stays inside it.

```matlab
func 'a;b'
func 'a''b'
```

```json
"statements": ["func 'a;b'", "func 'a''b'"],
"commands": [true, true],
"observed": {"calls": ["func('a;b')", "func('a''b')"]}
```

#### quoteAfterDotOpensText

A quote after a dot opens text in a command argument rather than transposing.

```matlab
func a.';b'
func .'a;b'
```

```json
"statements": ["func a.';b'", "func .'a;b'"],
"commands": [true, true],
"observed": {"calls": ["func('a.;b')", "func('.a;b')"]}
```

#### quoteInBracketsIsCharacter

Inside brackets, a quote in a command argument does not open text.

```matlab
func ['a' b] x
```

```json
"statements": "func ['a' b] x",
"commands": true,
"observed": {"calls": ["func('[''a'' b]', 'x')"]}
```

#### anonymousFunctionArguments

An anonymous function in a command argument is split at its white space.

```matlab
func @(x) x
```

```json
"statements": "func @(x) x",
"commands": true,
"observed": {"calls": ["func('@(x)', 'x')"]}
```

#### quotedPercentInBrackets

```matlab
func ['a%b']
```

```json
"statements": ["func ['a"],
"commands": [true],
"observed": {"calls": ["func('[''a')"]}
```

#### quoteAfterNegativeDepth

```matlab
func a)'b; func 'c'
```

```json
"statements": ["func a)'b", "func 'c'"],
"commands": [true, true],
"observed": {"calls": ["func('a)b')", "func('c')"]}
```

#### quoteAfterClosedBracket

```matlab
func [a]'b;c', disp(456)
```

```json
"statements": ["func [a]'b;c'", "disp(456)"],
"commands": [true, false],
"observed": {"calls": ["func('[a]b;c')"], "output": "   456"}
```

#### continuationResetsDepth

```matlab
func a[...
'b;c', disp(456)
func a)...
'b;c', disp(456)
```

```json
"statements": ["func a[ 'b;c'", "disp(456)", "func a) 'b;c'", "disp(456)"],
"commands": [true, false, true, false],
"observed": {"calls": ["func('a[', 'b;c')", "func('a)', 'b;c')"], "output": "   456\n   456"}
```

### Separators in command arguments

A semicolon ends a command at any depth and a comma only at depth zero.

#### semicolonEndsCommandInBrackets

A semicolon ends a command even inside brackets.

```matlab
func a(x; disp(456)
```

```json
"statements": ["func a(x", "disp(456)"],
"commands": [true, false],
"observed": {"calls": ["func('a(x')"], "output": "   456"}
```

#### commaEndsCommandAtDepthZero

A comma ends a command when the brackets before it are closed.

```matlab
func a(1,2) b, disp(456)
```

```json
"statements": ["func a(1,2) b", "disp(456)"],
"commands": [true, false],
"observed": {"calls": ["func('a(1,2)', 'b')"], "output": "   456"}
```

#### commaAfterMismatchedBracket

Any closing bracket lowers the depth, so a comma after `(x]` ends the command.

```matlab
func a(x], disp(456)
```

```json
"statements": ["func a(x]", "disp(456)"],
"commands": [true, false],
"observed": {"calls": ["func('a(x]')"], "output": "   456"}
```

#### commaAtNegativeDepth

Below depth zero, a comma does not end the command.

```matlab
func a)func, disp(456)
```

```json
"statements": "func a)func, disp(456)",
"commands": true,
"observed": {"calls": ["func('a)func, disp(456)')"]}
```

#### separatorAfterContinuation

A separator on the line after a continuation ends the command.

```matlab
func hello ...
; disp(456);
```

```json
"statements": ["func hello", "disp(456)"],
"commands": [true, false],
"terminated": [true, true],
"observed": {"calls": ["func('hello')"], "output": "   456"}
```

#### semicolonInComment

A semicolon in a comment does not terminate the statement.

```matlab
x = 1 % a;
```

```json
"statements": "x = 1",
"commands": false,
"terminated": false,
"observed": {"output": "x = 1", "variables": {"x": "1"}}
```

#### continuationJoinsArguments

A continuation in a command joins the next line as another argument.

```matlab
func a...
b
```

```json
"statements": "func a b",
"commands": true,
"observed": {"calls": ["func('a', 'b')"]}
```

#### blockOpenInCommandIsComment

`%{` after a command argument is a line comment, not the start of a block comment.

```matlab
func a %{ x
func b
```

```json
"statements": ["func a", "func b"],
"commands": [true, true],
"observed": {"calls": ["func('a')", "func('b')"]}
```

### Control bodies on the header's line

A control statement ends before a body that follows on its line without a separator.

#### sameLineBody1

```matlab
if true func a(b
end
```

```json
"statements": ["if true", "func a(b", "end"],
"commands": [false, true, false],
"observed": {"calls": ["func('a(b')"]}
```

#### sameLineBody2

```matlab
if 1 -1 func a(b
end
```

```json
"statements": ["if 1 -1", "func a(b", "end"],
"commands": [false, true, false],
"observed": {}
```

#### sameLineBody3

```matlab
for k = 1:2 func a(b
end
```

```json
"statements": ["for k = 1:2", "func a(b", "end"],
"commands": [false, true, false],
"observed": {"calls": ["func('a(b')", "func('a(b')"], "variables": {"k": "2"}}
```

#### sameLineBody4

```matlab
for (k = 1) func a(b
end
```

```json
"statements": ["for (k = 1)", "func a(b", "end"],
"commands": [false, true, false],
"observed": {"calls": ["func('a(b')"], "variables": {"k": "1"}}
```

#### sameLineBody5

```matlab
while k<1 func a(b
k = 1;
end
```

```json
"given": "k = 0;",
"statements": ["while k<1", "func a(b", "k = 1", "end"],
"commands": [false, true, false, false],
"observed": {"calls": ["func('a(b')"], "variables": {"k": "1"}}
```

#### sameLineBody6

```matlab
if s.t func a(b
end
```

```json
"given": "s.t = true;",
"statements": ["if s.t", "func a(b", "end"],
"commands": [false, true, false],
"observed": {"calls": ["func('a(b')"]}
```

#### elseifAndElseBodies

A body may follow `elseif` and its condition, or `else`, on the same line.

```matlab
if false
elseif true func a(b
else func c
end
```

```json
"statements": ["if false", "elseif true", "func a(b", "else", "func c", "end"],
"observed": {"calls": ["func('a(b')"]}
```

#### tryAndCatchBodies

A body may follow `try` on the same line, and a body that is not a name may follow `catch`.

```matlab
try func a(b
catch func c(d
end
```

```json
"statements": ["try", "func a(b", "catch", "func c(d", "end"],
"observed": {"calls": ["func('a(b')"]}
```

#### otherwiseBody

A body may follow `otherwise` on the same line.

```matlab
switch 1
otherwise func a(b
end
```

```json
"statements": ["switch 1", "otherwise", "func a(b", "end"],
"observed": {"calls": ["func('a(b')"]}
```

#### catchIdentifier

A name alone after `catch` is the identifier of the exception.

```matlab
try
error('x')
catch ME
end
```

```json
"probeFunctions": ["ME"],
"statements": ["try", "error('x')", "catch ME", "end"],
"observed": {"variables": {"ME": "MException"}}
```

#### catchIdentifierThenBody

A separator after the identifier starts the body.

```matlab
try
error('x')
catch ME, func a(b
end
```

```json
"probeFunctions": ["ME"],
"statements": ["try", "error('x')", "catch ME", "func a(b", "end"],
"observed": {"calls": ["func('a(b')"], "variables": {"ME": "MException"}}
```

#### catchCommand

A name after `catch` followed by more words is a command, not an identifier.

```matlab
try
error('x')
catch ME func a(b
end
```

```json
"probeFunctions": ["ME"],
"statements": ["try", "error('x')", "catch", "ME func a(b", "end"],
"observed": {"calls": ["ME('func', 'a(b')"]}
```

#### catchCallBody

A call that touches its parenthesis after `catch` is the body.

```matlab
try, error('x'), catch func(1), end
```

```json
"statements": ["try", "error('x')", "catch", "func(1)", "end"],
"observed": {"calls": ["func(1)"]}
```

#### catchSpacedCallBody

A name with a parenthesis after white space after `catch` is the body.

```matlab
try, error('x'), catch func (1), end
```

```json
"statements": ["try", "error('x')", "catch", "func (1)", "end"],
"observed": {"calls": ["func(1)"]}
```

#### catchAssignmentBody

An assignment after `catch` is the body.

```matlab
try, error('x'), catch func=1; end
```

```json
"statements": ["try", "error('x')", "catch", "func=1", "end"],
"observed": {"variables": {"func": "1"}}
```

#### catchIdentifierAcrossContinuation

A continuation after the identifier keeps it the identifier when a separator follows.

```matlab
try, error('x'), catch ME ...
, func(1), end
```

```json
"probeFunctions": ["ME"],
"statements": ["try", "error('x')", "catch ME", "func(1)", "end"],
"observed": {"calls": ["func(1)"], "variables": {"ME": "MException"}}
```

#### catchAssignmentAcrossContinuation

An equals sign after a continuation makes the name the start of an assignment body.

```matlab
try, error('x'), catch ME ...
= 32; end
```

```json
"statements": ["try", "error('x')", "catch", "ME  = 32", "end"],
"observed": {"variables": {"ME": "32"}}
```

#### catchCallAcrossContinuation

A parenthesis after a continuation makes the name the start of a call body.

```matlab
try, error('x'), catch func ...
(31), end
```

```json
"statements": ["try", "error('x')", "catch", "func  (31)", "end"],
"observed": {"calls": ["func(31)"]}
```

### Where a condition ends

After an operand and white space, the next token continues a condition or starts the body.

#### spacedIndexContinuesCondition

A parenthesis or brace after a name and white space indexes the name, so the condition continues.

```matlab
if x (1) func a(b
end
if c {1} a=1;
end
```

```json
"given": "x = 1; c = {1};",
"statements": ["if x (1)", "func a(b", "end", "if c {1}", "a=1", "end"],
"observed": {"calls": ["func('a(b')"], "variables": {"a": "1"}}
```

#### binaryOperatorContinuesCondition

A binary operator after an operand continues the condition, with or without white space after it.

```matlab
if 1 -1 func a(b
end
if 1 :3 a1=1;
end
for k = 1 :1 a2=1;
end
if x ==1 a3=1;
end
if x ~= 1 a4=1;
end
```

```json
"given": "x = 1;",
"statements": ["if 1 -1", "func a(b", "end", "if 1 :3", "a1=1", "end", "for k = 1 :1", "a2=1", "end", "if x ==1", "a3=1", "end", "if x ~= 1", "a4=1", "end"],
"observed": {"variables": {"a1": "1", "a2": "1", "a3": "1", "k": "1"}}
```

#### memberContinuesCondition

A member reference continues the condition, with or without white space around the dot.

```matlab
if x .ok, a1=1;
end
if x . ok a2=1;
end
```

```json
"given": "x.ok = true;",
"statements": ["if x .ok", "a1=1", "end", "if x . ok", "a2=1", "end"],
"observed": {"variables": {"a1": "1", "a2": "1"}}
```

#### transposeContinuesCondition

A transpose after an operand continues the condition.

```matlab
if x .' a1=1;
end
if x' a2=1;
end
```

```json
"given": "x = true;",
"statements": ["if x .'", "a1=1", "end", "if x'", "a2=1", "end"],
"observed": {"variables": {"a1": "1", "a2": "1"}}
```

#### operandStartsBody

After an operand and white space, a bracket, number, or quoted text starts the body.

```matlab
if true [a,b] = deal(1,2);
end
if true .5
end
if true 'hello'
end
if x "hello"
end
```

```json
"given": "x = true;",
"statements": ["if true", "[a,b] = deal(1,2)", "end", "if true", ".5", "end", "if true", "'hello'", "end", "if x", "\"hello\"", "end"],
"observed": {"output": "ans = 0.5000\nans = 'hello'\nans = \"hello\"", "variables": {"a": "1", "ans": "\"hello\"", "b": "2"}}
```

#### notStartsBody

After an operand and white space, a unary `~` starts the body.

```matlab
if true ~isempty([])
end
```

```json
"statements": ["if true", "~isempty([])", "end"],
"observed": {"output": "ans = logical 0", "variables": {"ans": "false"}}
```

#### handleStartsBody

After a group, number, or text, `@` starts the body.

```matlab
if (true) @sin;
end
disp(func2str(ans))
if 1 @cos;
end
disp(func2str(ans))
if 'a' @tan;
end
disp(func2str(ans))
```

```json
"statements": ["if (true)", "@sin", "end", "disp(func2str(ans))", "if 1", "@cos", "end", "disp(func2str(ans))", "if 'a'", "@tan", "end", "disp(func2str(ans))"],
"observed": {"output": "sin\ncos\ntan", "variables": {"ans": "tan"}}
```

#### shellEscapeStartsBody

After an operand and white space, `!` starts the body as a shell escape. Running the case runs `echo y` in the shell.

```matlab
if x !echo y
end
```

```json
"given": "x = true;",
"statements": ["if x", "!echo y", "end"],
"observed": {"output": "y "}
```

#### superclassCallCondition

```matlab
if f@SuperProbe(obj), v=7; end
```

```json
"statements": ["if f@SuperProbe(obj)", "v=7", "end"],
"observed": {"error": "(syntax error)"}
```

### switch and case

A switch value ends before case or otherwise, and a case value ends at its separator.

#### switchValueEndsBeforeCase

A switch value ends before `case` or `otherwise` on its line.

```matlab
switch 1 case 1, a1=1; end
switch 1 otherwise a2=1; end
```

```json
"statements": ["switch 1", "case 1", "a1=1", "end", "switch 1", "otherwise", "a2=1", "end"],
"observed": {"variables": {"a1": "1", "a2": "1"}}
```

#### caseValueEndsAtSeparator

A case value ends only at a separator, so a body after it without one belongs to the value.

```matlab
switch 1; case 1 a=1; end
```

```json
"statements": ["switch 1", "case 1 a=1", "end"],
"observed": {"error": "(syntax error)"}
```

#### headerBracketComment

```matlab
if all([a % note
b]) disp(11), end
switch [a % note
] case 1, end
while [w % note
] disp(14), w = 0; end
```

```json
"given": "a = 1; b = 1; w = 1;",
"statements": ["if all([a \nb])", "disp(11)", "end", "switch [a \n]", "case 1", "end", "while [w \n]", "disp(14)", "w = 0", "end"],
"observed": {"output": "    11\n    14", "variables": {"w": "0"}}
```

### Quotes after keywords

A keyword that starts a statement is not an operand, so a quote right after it opens text; end inside an index is one.

#### quoteAfterKeywordOpensText

A keyword is not an operand, so a quote right after it opens text.

```matlab
if'(' disp a(b
end
```

```json
"statements": ["if'('", "disp a(b", "end"],
"commands": [false, true, false],
"observed": {"output": "a(b"}
```

#### quoteAfterKeywordInSameLineBody

A control body on its header's line starts a statement, so a keyword there is not an operand either.

```matlab
if true if'a;b', func(1); end; end
```

```json
"statements": ["if true", "if'a;b'", "func(1)", "end", "end"],
"commands": [false, false, false, false, false],
"observed": {"calls": ["func(1)"]}
```

#### endInIndexIsOperand

`end` inside an index is an operand, so a quote after it transposes.

```matlab
marker = 456;
a = 1; if a(end'), marker = 7; end
```

```json
"statements": ["marker = 456", "a = 1", "if a(end')", "marker = 7", "end"],
"commands": [false, false, false, false, false],
"observed": {"variables": {"a": "1", "marker": "7"}}
```

### Anonymous functions

The parameter list of an anonymous function is not an operand: a quote right after it opens text, and in a control header the body of the function follows it.

#### quoteAfterParametersOpensText

```matlab
f = @()'a;b'; func(f())
```

```json
"statements": ["f = @()'a;b'", "func(f())"],
"commands": [false, false],
"observed": {"calls": ["func('a;b')"], "variables": {"f": "@()'a;b'"}}
```

#### quoteAfterSpacedParameters

White space between `@` and the parameter list keeps it a parameter list.

```matlab
f = @ (x)'a;b'; func(f(1))
```

```json
"statements": ["f = @ (x)'a;b'", "func(f(1))"],
"commands": [false, false],
"observed": {"calls": ["func('a;b')"], "variables": {"f": "@(x)'a;b'"}}
```

#### functionBodyInHeader

A number after the parameter list is the body of the function, not the body of the loop.

```matlab
for f = @()42, func(f()); end
```

```json
"statements": ["for f = @()42", "func(f())", "end"],
"commands": [false, false, false],
"observed": {"calls": ["func(42)"], "variables": {"f": "@()42"}}
```

### Bodies attached to their header

A body may start without white space; it is then attached and reads no command syntax, but keywords as usual.

#### bodyAttachedAfterBracket

A body may start right after the closing bracket of its condition.

```matlab
if(true)app.Button = 2;
end
if x(1)y1=4; end
if c{1}y2=4; end
```

```json
"given": "x = 1; c = {1};",
"statements": ["if(true)", "app.Button = 2", "end", "if x(1)", "y1=4", "end", "if c{1}", "y2=4", "end"],
"commands": [false, false, false, false, false, false, false, false, false],
"attached": [false, true, false, false, true, false, false, true, false],
"observed": {"variables": {"app": "struct", "y1": "4", "y2": "4"}}
```

#### bodyAttachedAfterNumber

A second decimal point ends a number, and the rest is the body.

```matlab
if 1.2.3, end
```

```json
"statements": ["if 1.2", ".3", "end"],
"commands": [false, false, false],
"attached": [false, true, false],
"observed": {"output": "ans = 0.3000", "variables": {"ans": "0.3"}}
```

#### attachedBodyReadsNoCommand

A body attached to its header does not use command syntax.

```matlab
if(true)x -1; end
if(true)if(true)x -1; end; end
```

```json
"given": "x = 1;",
"statements": ["if(true)", "x -1", "end", "if(true)", "if(true)", "x -1", "end", "end"],
"commands": [false, false, false, false, false, false, false, false],
"attached": [false, true, false, false, true, true, false, false],
"observed": {"variables": {"ans": "0"}}
```

#### attachedBodyReadsKeyword

A body attached to its header still starts with a keyword.

```matlab
if(true)global z; y=4; end
```

```json
"statements": ["if(true)", "global z", "y=4", "end"],
"commands": [false, false, false, false],
"attached": [false, true, false, false],
"observed": {"variables": {"y": "4", "z": "[]"}}
```

#### continuationAfterAttachedHeader

A continuation right after the header is white space, so the body on the next line is not attached and may use command syntax.

```matlab
if(true)...
func a(b
end
```

```json
"statements": ["if(true)", "func a(b", "end"],
"commands": [false, true, false],
"attached": [false, false, false],
"terminated": [false, false, false],
"observed": {"calls": ["func('a(b')"]}
```

### Indexes and groups in conditions

An index into a name, a dynamic field, or an index continues the condition; after a group, only operators and transposes do.

#### indexContinuesCondition

An index into a name, a dynamic field, or an index continues the condition, with or without white space.

```matlab
if s.(f)(2), m1 = 7; end
if c{1}(2), m2 = 7; end
if c{1} (2), m3 = 7; end
```

```json
"given": "f = \"g\"; s.g = [0 1]; c = {[0 1]};",
"statements": ["if s.(f)(2)", "m1 = 7", "end", "if c{1}(2)", "m2 = 7", "end", "if c{1} (2)", "m3 = 7", "end"],
"commands": [false, false, false, false, false, false, false, false, false],
"observed": {"variables": {"m1": "7", "m2": "7", "m3": "7"}}
```

#### transposeAfterGroup

After a group, a transpose continues the condition and a name starts the body.

```matlab
if (x) .' disp a(b
end
```

```json
"given": "x = true;",
"statements": ["if (x) .'", "disp a(b", "end"],
"commands": [false, true, false],
"observed": {"output": "a(b"}
```

### Declaration context

Declarations never use command syntax, so the blocks open where reading starts matter.

#### declarationContext

```matlab
Value double = [1
2]
```

```json
"statements": ["Value double = [1\n2]"],
"context": ["classdef", "properties"],
"commands": [false],
"observed": {"output": "Value = [1;2]"}
```

#### executableContext

```matlab
Value double = [1
2]
```

```json
"probeFunctions": ["Value"],
"statements": ["Value double = [1", "2]"],
"commands": [true, false],
"observed": {"error": "(syntax error)"}
```

### Functions without end

A function file may omit the end of every one of its functions. A function statement then ends the function before it, and the last function ends with the file; control blocks inside still end with end.

#### functionsWithoutEnd

```matlab
function main
func a
helper
function helper
if true
func b
end
```

```json
"statements": ["function main", "func a", "helper", "function helper", "if true", "func b", "end"],
"blocks": ["", "function", "function-body", "", "function", "function-body/if", "function-body/if"],
"fileOmitsFunctionEnds": true,
"observed": {"calls": ["func('a')", "func('b')"]}
```

### Class blocks

Blocks open by keyword and context; arguments blocks open only before other statements.

#### classBlocks

```matlab
classdef C
properties
A
end
methods
function f(app)
arguments
app
end
arguments (Output)
end
disp a(b
properties x
arguments
end
end
end
```

```json
"statements": ["classdef C", "properties", "A", "end", "methods", "function f(app)", "arguments", "app", "end", "arguments (Output)", "end", "disp a(b", "properties x", "arguments", "end", "end", "end"],
"commands": [false, false, false, false, false, false, false, false, false, false, false, true, true, false, false, false, false],
"blocks": ["", "classdef", "classdef/properties", "classdef/properties", "classdef", "classdef/methods", "classdef/methods/function", "classdef/methods/function/arguments", "classdef/methods/function/arguments", "classdef/methods/function", "classdef/methods/function/arguments", "classdef/methods/function", "classdef/methods/function-body", "classdef/methods/function-body", "classdef/methods/function-body", "classdef/methods", "classdef"],
"observed": {"output": "A"}
```

### Continuations after numbers

After the digits of a number, the first dot is its decimal point even when a continuation follows, so a continuation there takes four dots.

#### continuationAfterNumberDot

Wrapped in anonymous functions, the source MATLAB keeps after removing the continuation shows the difference: `1.` keeps one dot after four dots, and `1` keeps none after a space and three dots. With three dots right after the digits, the first is the decimal point and the two left are a syntax error.

```matlab
f = @()[1....
2];
g = @()[1 ...
2];
```

```json
"statements": ["f = @()[1. 2]", "g = @()[1  2]"],
"terminated": [true, true],
"observed": {"variables": {"f": "@()[1. ,2]", "g": "@()[1,2]"}}
```

#### continuationAfterExponent

An exponent takes no decimal point, so three dots after its digits are a continuation, also after an exponent sign.

```matlab
f = @()[1e+2...
2];
```

```json
"statements": ["f = @()[1e+2 2]"],
"terminated": [true],
"observed": {"variables": {"f": "@()[1e+2,2]"}}
```

## Tokens

Each case in this section is one statement. Its `json` block gives the kinds of its tokens, as `SourceStatement.tokens` returns them, or the text of each command argument.

| Field | Meaning |
| --- | --- |
| `tokens` | The `Kind` of each token, in order |
| `arguments` | The source text of each command argument, as its token spans it; the values MATLAB passes are in `observed` |

### Quotes after an operand

A quote that touches the end of an operand is a transpose. A quote after white space or an operator opens text.

#### transposeAfterName

A quote right after a name transposes it rather than opening text.

```matlab
y = a';
```

```json
"given": "a = [1 2 3];",
"tokens": ["identifier", "=", "identifier", "transpose"],
"observed": {"variables": {"y": "[1;2;3]"}}
```

#### repeatedTranspose

A quote after a transpose is another transpose.

```matlab
y = a'';
```

```json
"given": "a = [1 2 3];",
"tokens": ["identifier", "=", "identifier", "transpose", "transpose"],
"observed": {"variables": {"y": "[1 2 3]"}}
```

#### dotTranspose

A dot before the quote makes the nonconjugate transpose.

```matlab
y = b.';
```

```json
"given": "b = [1 2 3];",
"tokens": ["identifier", "=", "identifier", ".", "transpose"],
"observed": {"variables": {"y": "[1;2;3]"}}
```

#### transposeAfterNumber

A number is an operand, so a quote after it transposes it.

```matlab
y = [1.' 2];
```

```json
"tokens": ["identifier", "=", "[", "number", ".", "transpose", "number", "]"],
"observed": {"variables": {"y": "[1 2]"}}
```

#### transposesAroundOperator

A quote after a name transposes it on each side of an operator.

```matlab
y = a'+b';
```

```json
"given": "a = [1 2]; b = [3 4];",
"tokens": ["identifier", "=", "identifier", "transpose", "+", "identifier", "transpose"],
"observed": {"variables": {"y": "[4;6]"}}
```

#### textAfterSpaceInBrackets

Inside brackets, a quote after white space opens text, so the quotes do not transpose `'a'`.

```matlab
y = ['a' '('];
```

```json
"tokens": ["identifier", "=", "[", "characters", "characters", "]"],
"observed": {"variables": {"y": "'a('"}}
```

#### transposeThenTextInBrackets

The first quote touches `a` and transposes it; the next one follows white space and opens text.

```matlab
y = [a' 'b'];
```

```json
"given": "a = 'x';",
"tokens": ["identifier", "=", "[", "identifier", "transpose", "characters", "]"],
"observed": {"variables": {"y": "'xb'"}}
```

#### textAfterNameInBrackets

A quote after white space opens text even when a name comes before it.

```matlab
y = [a 'b'];
```

```json
"given": "a = 'x';",
"tokens": ["identifier", "=", "[", "identifier", "characters", "]"],
"observed": {"variables": {"y": "'xb'"}}
```

#### transposesWithoutSpaceInBrackets

Each quote touches a name and transposes it, so no text opens between the quotes.

```matlab
y = [a',b'];
```

```json
"given": "a = [1 2]; b = [3 4];",
"tokens": ["identifier", "=", "[", "identifier", "transpose", ",", "identifier", "transpose", "]"],
"observed": {"variables": {"y": "[1 3;2 4]"}}
```

### Dots in numbers

A dot after the digits of a number is its decimal point, even when another dot follows; a dot that starts an element-wise operator or a transpose is not part of the number.

#### dotBeforeExponent

The dot of `1.e2` and the sign and suffix of `.5e-1i` stay in their numbers.

```matlab
y = 1.e2 + .5e-1i;
```

```json
"tokens": ["identifier", "=", "number", "+", "number"],
"observed": {"variables": {"y": "100+0.05i"}}
```

#### decimalPointBeforeDot

The first dot after `2` is its decimal point, so the second starts `.^` and the power is element-wise. Reading the first dot as part of an operator would leave `..^`, which MATLAB does not accept.

```matlab
y = 2..^[1 2];
```

```json
"tokens": ["identifier", "=", "number", ".^", "[", "number", "number", "]"],
"observed": {"variables": {"y": "[2 4]"}}
```

#### dotBeforeElementwiseDivision

The dot after `2` starts `./`, so the division is element-wise.

```matlab
y = 2./[1 4];
```

```json
"tokens": ["identifier", "=", "number", "./", "[", "number", "number", "]"],
"observed": {"variables": {"y": "[2 0.5]"}}
```

### Integer literals

A hexadecimal or binary literal keeps its type suffix in either case. Without the suffix each literal would be `uint8`, which saturates at 255 and 0.

#### uppercaseIntegerSuffix

```matlab
y = 0xFFU16 * 0xFFU16;
```

```json
"tokens": ["identifier", "=", "number", "*", "number"],
"observed": {"variables": {"y": "65025"}}
```

#### signedUppercaseSuffix

```matlab
y = 0b1S8 - 2;
```

```json
"tokens": ["identifier", "=", "number", "-", "number"],
"observed": {"variables": {"y": "-1"}}
```

### Quotes after an anonymous function's parameters

#### textAfterParameters

```matlab
y = @()'it''s';
```

```json
"tokens": ["identifier", "=", "@", "(", ")", "characters"],
"observed": {"variables": {"y": "@()'it''s'"}}
```

### Comments and continuations inside brackets

Inside brackets, a comment is white space, and the line break that ends it still separates rows.

#### continuationInBrackets

Text after a continuation is ignored, quotes included, and the line break is not a row break.

```matlab
y = [1 ... it's
 2];
```

```json
"tokens": ["identifier", "=", "[", "number", "number", "]"],
"observed": {"variables": {"y": "[1 2]"}}
```

#### lineCommentInBrackets

A line comment hides the text after it, and its line break separates rows.

```matlab
y = [1 % x(1)
 2];
```

```json
"tokens": ["identifier", "=", "[", "number", "newline", "number", "]"],
"observed": {"variables": {"y": "[1;2]"}}
```

#### blockCommentInBrackets

A block comment inside brackets hides its lines, and the rows around it stay separate.

```matlab
y = [1 %{ x
%{
fake(2)
%}
2];
```

```json
"tokens": ["identifier", "=", "[", "number", "newline", "number", "]"],
"observed": {"variables": {"y": "[1;2]"}}
```

### Command arguments

MATLAB splits command arguments at white space outside brackets, opens quoted text only outside brackets, reads a double quote as an ordinary character, and ends an argument at a continuation.

#### bracketsKeepSpace

White space inside square brackets does not split an argument.

```matlab
func [1 2]
```

```json
"arguments": ["[1 2]"],
"observed": {"calls": ["func('[1 2]')"]}
```

#### parenthesesKeepSpace

White space inside parentheses does not split an argument; after them it does.

```matlab
func x(a b) c
```

```json
"arguments": ["x(a b)", "c"],
"observed": {"calls": ["func('x(a b)', 'c')"]}
```

#### quoteInsideWord

A quote inside a word opens text, which keeps the white space up to the next quote.

```matlab
func a'b c'd
```

```json
"arguments": ["a'b c'd"],
"observed": {"calls": ["func('ab cd')"]}
```

#### quotedTextJoinsWord

Quoted text and the characters touching it form one argument.

```matlab
func 'a b'c
```

```json
"arguments": ["'a b'c"],
"observed": {"calls": ["func('a bc')"]}
```

#### doubleQuoteIsCharacter

A double quote is an ordinary character, so white space between double quotes splits.

```matlab
func "a b"
```

```json
"arguments": ["\"a", "b\""],
"observed": {"calls": ["func('\"a', 'b\"')"]}
```

#### negativeDepthKeepsSpace

A closing bracket with no opener leaves the depth below zero, where white space does not split.

```matlab
func a) b
```

```json
"arguments": ["a) b"],
"observed": {"calls": ["func('a) b')"]}
```

#### continuationEndsArgument

A continuation ends the argument before it.

```matlab
func a ...
 b
```

```json
"arguments": ["a", "b"],
"observed": {"calls": ["func('a', 'b')"]}
```

#### continuationResetsArgumentDepth

A continuation ends the argument even inside brackets, and the depth starts again from zero.

```matlab
func [a ...
 b] c
```

```json
"arguments": ["[a ", "b] c"],
"observed": {"calls": ["func('[a ', 'b] c')"]}
```

#### mixedBracketsReturnToZero

Any closing bracket lowers the depth, whatever kind opened it, so white space after `]` splits.

```matlab
func x(a b] c
```

```json
"arguments": ["x(a b]", "c"],
"observed": {"calls": ["func('x(a b]', 'c')"]}
```

#### depthReturnsToZero

White space splits again once the brackets close, and an extra closing bracket keeps the rest together.

```matlab
func a( b) c) d
```

```json
"arguments": ["a( b)", "c) d"],
"observed": {"calls": ["func('a( b)', 'c) d')"]}
```

#### quoteInsideBrackets

A quote inside brackets is an ordinary character and does not open text.

```matlab
func a(' b) c
```

```json
"arguments": ["a(' b)", "c"],
"observed": {"calls": ["func('a('' b)', 'c')"]}
```

#### continuationCommentInBrackets

Text after a continuation is ignored, and the next line starts at depth zero.

```matlab
func a(b ... x
 c) d
```

```json
"arguments": ["a(b ", "c) d"],
"observed": {"calls": ["func('a(b ', 'c) d')"]}
```

#### tabSplits

A tab splits arguments as a space does.

```matlab
func a	( b
```

```json
"arguments": ["a", "( b"],
"observed": {"calls": ["func('a', '( b')"]}
```

#### emptyAndQuotedArguments

An empty quoted argument is still an argument, and an argument wholly in quotes is passed without them. The tokens span the source text; `observed` shows the values MATLAB passes.

```matlab
func '' 'a''b' z
```

```json
"arguments": ["''", "'a''b'", "z"],
"observed": {"calls": ["func('', 'a''b', 'z')"]}
```
