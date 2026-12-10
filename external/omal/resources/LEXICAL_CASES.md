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
| `observed` | What running the case in MATLAB did: the calls to `func`, the command window output, the identifier of the error that stopped it, and for a token case the value of `y` |
| `lineEnding` | `CRLF` when every line break of the source is CR LF; the source is shown with plain line breaks |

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
"statements": ["func a", "func after"]
```

#### midLineBlockOpenIsLineComment

```matlab
disp(1); %{
func next
```

```json
"statements": ["disp(1)", "func next"]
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
"statements": ["func after"]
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
"statements": ["func after"]
```

#### indentedDelimiters

```matlab
  %{  
func x
	%}	
func after
```

```json
"statements": ["func after"]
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
"lineEnding": "CRLF"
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
"statements": ["x = [1\n3]"]
```

#### continuationAcrossBlockComment

```matlab
y = 1 + ...
%{
func x
%}
2
```

```json
"statements": ["y = 1 +  2"]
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
"commands": [true, true]
```

#### commandDoubleQuote

```matlab
disp a"b
func x
```

```json
"statements": ["disp a\"b", "func x"],
"commands": [true, true]
```

#### commandClosingBrackets

```matlab
disp ]
disp }
func .5
```

```json
"statements": ["disp ]", "disp }", "func .5"],
"commands": [true, true, true]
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
"commands": [true, true, true]
```

#### expressionAroundSpacedOperator

White space on both sides of a binary operator makes function syntax.

```matlab
func - 1
func == 1
```

```json
"statements": ["func - 1", "func == 1"],
"commands": [false, false]
```

#### commandBeforeLineEndOperator

An operator that ends the line, before a comment or not, makes command syntax.

```matlab
func +
func + % c
```

```json
"statements": ["func +", "func +"],
"commands": [true, true]
```

#### commandBeforeDoubledOperator

`++` is not an operator, so white space on both sides still makes command syntax.

```matlab
func ++ 1
```

```json
"statements": "func ++ 1",
"commands": true
```

#### commandBeforeSpacedNot

`~` is not a binary operator, so white space on both sides still makes command syntax.

```matlab
func ~ 1
```

```json
"statements": "func ~ 1",
"commands": true
```

#### functionBeforeParenthesis

An opening parenthesis after white space makes function syntax.

```matlab
func (1)
```

```json
"statements": "func (1)",
"commands": false
```

#### assignmentBeforeEquals

An equals sign after white space makes an assignment, even when it touches the value.

```matlab
func =1
```

```json
"statements": "func =1",
"commands": false
```

#### commandBeforeQuestionMark

A question mark is not an operator, so it starts a command argument.

```matlab
func ? double
```

```json
"statements": "func ? double",
"commands": true
```

#### continuedBinaryOperator

```matlab
func + ...
1
```

```json
"statements": ["func +  1"],
"commands": [false]
```

#### keywordIsNotCommand

```matlab
global a b
```

```json
"statements": ["global a b"],
"commands": [false]
```

### An equals sign after a member or brace

Before .name or {, an equals sign later on the line outside quotes and brackets selects function syntax.

#### assignmentAfterMember

A member reference followed by an equals sign later on the line is an assignment.

```matlab
func .foo = 6
func . ('foo') = 6
```

```json
"statements": ["func .foo = 6", "func . ('foo') = 6"],
"commands": [false, false]
```

#### assignmentAfterBrace

A brace index followed by an equals sign later on the line is an assignment.

```matlab
func {1} = 2
```

```json
"statements": "func {1} = 2",
"commands": false
```

#### comparisonAfterMemberOrBrace

A double equals sign counts as an equals sign, so a member reference or brace index before it makes function syntax.

```matlab
func .foo ==1
func {1}==1
x {1''} == 8
```

```json
"statements": ["func .foo ==1", "func {1}==1", "x {1''} == 8"],
"commands": [false, false, false]
```

#### commandWithoutEquals

Without an equals sign later on the line, a member reference after white space makes command syntax.

```matlab
func .foo < 1
```

```json
"statements": "func .foo < 1",
"commands": true
```

#### equalsInsideBrackets

An equals sign inside brackets does not count.

```matlab
func .foo(1 == 2)
```

```json
"statements": "func .foo(1 == 2)",
"commands": true
```

#### equalsInsideQuotes

An equals sign inside single or double quotes does not count.

```matlab
func .foo 'a = 6'
func .foo "a = 6"
```

```json
"statements": ["func .foo 'a = 6'", "func .foo \"a = 6\""],
"commands": [true, true]
```

#### commandBeforeName

The lookahead applies only before a dot or brace, so a name before an equals sign makes command syntax.

```matlab
func a = 6
```

```json
"statements": "func a = 6",
"commands": true
```

#### commandBeforeDynamicField

A dot that touches an opening parenthesis is not a member reference, so the line uses command syntax.

```matlab
func .('foo') = 6
```

```json
"statements": "func .('foo') = 6",
"commands": true
```

#### quoteInBraceHidesEquals

A single quote inside the brace opens text, which hides the equals sign.

```matlab
func {1'} == 8
```

```json
"statements": "func {1'} == 8",
"commands": true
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
"commands": [true, true]
```

#### quoteAfterDotOpensText

A quote after a dot opens text in a command argument rather than transposing.

```matlab
func a.';b'
func .'a;b'
```

```json
"statements": ["func a.';b'", "func .'a;b'"],
"commands": [true, true]
```

#### quoteInBracketsIsCharacter

Inside brackets, a quote in a command argument does not open text.

```matlab
func ['a' b] x
```

```json
"statements": "func ['a' b] x",
"commands": true
```

#### anonymousFunctionArguments

An anonymous function in a command argument is split at its white space.

```matlab
func @(x) x
```

```json
"statements": "func @(x) x",
"commands": true
```

#### quotedPercentInBrackets

```matlab
func ['a%b']
```

```json
"statements": ["func ['a"],
"commands": [true]
```

#### quoteAfterNegativeDepth

```matlab
func a)'b; func 'c'
```

```json
"statements": ["func a)'b", "func 'c'"],
"commands": [true, true]
```

#### quoteAfterClosedBracket

```matlab
func [a]'b;c', disp(456)
```

```json
"statements": ["func [a]'b;c'", "disp(456)"],
"commands": [true, false]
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
"commands": [true, false, true, false]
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
"commands": [true, false]
```

#### commaEndsCommandAtDepthZero

A comma ends a command when the brackets before it are closed.

```matlab
func a(1,2) b, disp(456)
```

```json
"statements": ["func a(1,2) b", "disp(456)"],
"commands": [true, false]
```

#### commaAfterMismatchedBracket

Any closing bracket lowers the depth, so a comma after `(x]` ends the command.

```matlab
func a(x], disp(456)
```

```json
"statements": ["func a(x]", "disp(456)"],
"commands": [true, false]
```

#### commaAtNegativeDepth

Below depth zero, a comma does not end the command.

```matlab
func a)func, disp(456)
```

```json
"statements": "func a)func, disp(456)",
"commands": true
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
"terminated": [true, true]
```

#### semicolonInComment

A semicolon in a comment does not terminate the statement.

```matlab
x = 1 % a;
```

```json
"statements": "x = 1",
"commands": false,
"terminated": false
```

#### continuationJoinsArguments

A continuation in a command joins the next line as another argument.

```matlab
func a...
b
```

```json
"statements": "func a b",
"commands": true
```

#### blockOpenInCommandIsComment

`%{` after a command argument is a line comment, not the start of a block comment.

```matlab
func a %{ x
func b
```

```json
"statements": ["func a", "func b"],
"commands": [true, true]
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
"commands": [false, true, false]
```

#### sameLineBody2

```matlab
if 1 -1 func a(b
end
```

```json
"statements": ["if 1 -1", "func a(b", "end"],
"commands": [false, true, false]
```

#### sameLineBody3

```matlab
for k = 1:2 func a(b
end
```

```json
"statements": ["for k = 1:2", "func a(b", "end"],
"commands": [false, true, false]
```

#### sameLineBody4

```matlab
for (k = 1) func a(b
end
```

```json
"statements": ["for (k = 1)", "func a(b", "end"],
"commands": [false, true, false]
```

#### sameLineBody5

```matlab
while k<1 func a(b
end
```

```json
"statements": ["while k<1", "func a(b", "end"],
"commands": [false, true, false]
```

#### sameLineBody6

```matlab
if s.t func a(b
end
```

```json
"statements": ["if s.t", "func a(b", "end"],
"commands": [false, true, false]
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
"statements": ["if false", "elseif true", "func a(b", "else", "func c", "end"]
```

#### tryAndCatchBodies

A body may follow `try` on the same line, and a body that is not a name may follow `catch`.

```matlab
try func a(b
catch func c(d
end
```

```json
"statements": ["try", "func a(b", "catch", "func c(d", "end"]
```

#### otherwiseBody

A body may follow `otherwise` on the same line.

```matlab
switch 1
otherwise func a(b
end
```

```json
"statements": ["switch 1", "otherwise", "func a(b", "end"]
```

#### catchIdentifier

A name alone after `catch` is the identifier of the exception.

```matlab
try
catch ME
end
```

```json
"statements": ["try", "catch ME", "end"]
```

#### catchIdentifierThenBody

A separator after the identifier starts the body.

```matlab
try
catch ME, func a(b
end
```

```json
"statements": ["try", "catch ME", "func a(b", "end"]
```

#### catchCommand

A name after `catch` followed by more words is a command, not an identifier.

```matlab
try
catch ME func a(b
end
```

```json
"probeFunctions": ["ME"],
"statements": ["try", "catch", "ME func a(b", "end"]
```

#### catchCallBody

A call that touches its parenthesis after `catch` is the body.

```matlab
try, error('x'), catch func(1), end
```

```json
"statements": ["try", "error('x')", "catch", "func(1)", "end"]
```

#### catchSpacedCallBody

A name with a parenthesis after white space after `catch` is the body.

```matlab
try, catch func (1), end
```

```json
"statements": ["try", "catch", "func (1)", "end"]
```

#### catchAssignmentBody

An assignment after `catch` is the body.

```matlab
try, catch func=1, end
```

```json
"statements": ["try", "catch", "func=1", "end"]
```

#### catchIdentifierAcrossContinuation

A continuation after the identifier keeps it the identifier when a separator follows.

```matlab
try, catch ME ...
, func(1), end
```

```json
"statements": ["try", "catch ME", "func(1)", "end"]
```

#### catchAssignmentAcrossContinuation

An equals sign after a continuation makes the name the start of an assignment body.

```matlab
try, catch ME ...
= 32, end
```

```json
"statements": ["try", "catch", "ME  = 32", "end"]
```

#### catchCallAcrossContinuation

A parenthesis after a continuation makes the name the start of a call body.

```matlab
try, catch func ...
(31), end
```

```json
"statements": ["try", "catch", "func  (31)", "end"]
```

### Where a condition ends

After an operand and white space, the next token continues a condition or starts the body.

#### spacedIndexContinuesCondition

A parenthesis or brace after a name and white space indexes the name, so the condition continues.

```matlab
if x (1) func a(b
end
if x {1} a=1
end
```

```json
"statements": ["if x (1)", "func a(b", "end", "if x {1}", "a=1", "end"]
```

#### binaryOperatorContinuesCondition

A binary operator after an operand continues the condition, with or without white space after it.

```matlab
if 1 -1 func a(b
end
if 1 :3 a=1
end
for k = 1 :1 a=1
end
if x ==1 a=1
end
if x ~= 1 a=1
end
```

```json
"statements": ["if 1 -1", "func a(b", "end", "if 1 :3", "a=1", "end", "for k = 1 :1", "a=1", "end", "if x ==1", "a=1", "end", "if x ~= 1", "a=1", "end"]
```

#### memberContinuesCondition

A member reference continues the condition, with or without white space around the dot.

```matlab
if x .ok, a=1
end
if x . ok a=1
end
```

```json
"statements": ["if x .ok", "a=1", "end", "if x . ok", "a=1", "end"]
```

#### transposeContinuesCondition

A transpose after an operand continues the condition.

```matlab
if x .' a=1
end
if x' a=1
end
```

```json
"statements": ["if x .'", "a=1", "end", "if x'", "a=1", "end"]
```

#### operandStartsBody

After an operand and white space, a bracket, number, or quoted text starts the body.

```matlab
if true [a,b] = deal(1,2)
end
if true .5
end
if true 'hello'
end
if x "hello"
end
```

```json
"statements": ["if true", "[a,b] = deal(1,2)", "end", "if true", ".5", "end", "if true", "'hello'", "end", "if x", "\"hello\"", "end"]
```

#### notStartsBody

After an operand and white space, a unary `~` starts the body.

```matlab
if true ~isempty([])
end
```

```json
"statements": ["if true", "~isempty([])", "end"]
```

#### handleStartsBody

After a group, number, or text, `@` starts the body.

```matlab
if (true) @sin
end
if 1 @sin
end
if 'a' @sin
end
```

```json
"statements": ["if (true)", "@sin", "end", "if 1", "@sin", "end", "if 'a'", "@sin", "end"]
```

#### shellEscapeStartsBody

After an operand and white space, `!` starts the body as a shell escape. Running the case runs `echo y` in the shell.

```matlab
if x !echo y
end
```

```json
"statements": ["if x", "!echo y", "end"]
```

#### superclassCallCondition

```matlab
if f@SuperProbe(obj), v=7; end
```

```json
"statements": ["if f@SuperProbe(obj)", "v=7", "end"]
```

### switch and case

A switch value ends before case or otherwise, and a case value ends at its separator.

#### switchValueEndsBeforeCase

A switch value ends before `case` or `otherwise` on its line.

```matlab
switch 1 case 1, a=1; end
switch 1 otherwise a=1; end
```

```json
"statements": ["switch 1", "case 1", "a=1", "end", "switch 1", "otherwise", "a=1", "end"]
```

#### caseValueEndsAtSeparator

A case value ends only at a separator, so a body after it without one belongs to the value.

```matlab
switch 1; case 1 a=1; end
```

```json
"statements": ["switch 1", "case 1 a=1", "end"]
```

#### headerBracketComment

```matlab
if all([a % note
b]) disp(11)
switch [a % note
] case 1, end
while [a % note
] disp(14), end
```

```json
"statements": ["if all([a \nb])", "disp(11)", "switch [a \n]", "case 1", "end", "while [a \n]", "disp(14)", "end"]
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
"commands": [false, true, false]
```

#### endInIndexIsOperand

`end` inside an index is an operand, so a quote after it transposes.

```matlab
marker = 456;
a = 1; if a(end'), marker = 7; end
```

```json
"statements": ["marker = 456", "a = 1", "if a(end')", "marker = 7", "end"],
"commands": [false, false, false, false, false]
```

### Bodies attached to their header

A body may start without white space; it is then attached and reads no command syntax, but keywords as usual.

#### bodyAttachedAfterBracket

A body may start right after the closing bracket of its condition.

```matlab
if(true)app.Button = 2;
end
if x(1)y=4; end
if c{1}y=4; end
```

```json
"statements": ["if(true)", "app.Button = 2", "end", "if x(1)", "y=4", "end", "if c{1}", "y=4", "end"],
"commands": [false, false, false, false, false, false, false, false, false],
"attached": [false, true, false, false, true, false, false, true, false]
```

#### bodyAttachedAfterNumber

A second decimal point ends a number, and the rest is the body.

```matlab
if 1.2.3, end
```

```json
"statements": ["if 1.2", ".3", "end"],
"commands": [false, false, false],
"attached": [false, true, false]
```

#### attachedBodyReadsNoCommand

A body attached to its header does not use command syntax.

```matlab
if(true)x -1; end
if(true)if(true)x -1; end; end
```

```json
"statements": ["if(true)", "x -1", "end", "if(true)", "if(true)", "x -1", "end", "end"],
"commands": [false, false, false, false, false, false, false, false],
"attached": [false, true, false, false, true, true, false, false]
```

#### attachedBodyReadsKeyword

A body attached to its header still starts with a keyword.

```matlab
if(true)global z; y=4; end
```

```json
"statements": ["if(true)", "global z", "y=4", "end"],
"commands": [false, false, false, false],
"attached": [false, true, false, false]
```

### Indexes and groups in conditions

An index into a name, a dynamic field, or an index continues the condition; after a group, only operators and transposes do.

#### indexContinuesCondition

An index into a name, a dynamic field, or an index continues the condition, with or without white space.

```matlab
if s.(f)(2), m = 7; end
if c{1}(2), m = 7; end
if c{1} (2), m = 7; end
```

```json
"statements": ["if s.(f)(2)", "m = 7", "end", "if c{1}(2)", "m = 7", "end", "if c{1} (2)", "m = 7", "end"],
"commands": [false, false, false, false, false, false, false, false, false]
```

#### transposeAfterGroup

After a group, a transpose continues the condition and a name starts the body.

```matlab
if (x) .' disp a(b
end
```

```json
"statements": ["if (x) .'", "disp a(b", "end"],
"commands": [false, true, false]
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
"commands": [false]
```

#### executableContext

```matlab
Value double = [1
2]
```

```json
"statements": ["Value double = [1", "2]"],
"commands": [true, false]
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
"blocks": ["", "classdef", "classdef/properties", "classdef/properties", "classdef", "classdef/methods", "classdef/methods/function", "classdef/methods/function/arguments", "classdef/methods/function/arguments", "classdef/methods/function", "classdef/methods/function/arguments", "classdef/methods/function", "classdef/methods/function-body", "classdef/methods/function-body", "classdef/methods/function-body", "classdef/methods", "classdef"]
```

## Tokens

Each case in this section is one statement. Its `json` block gives the kinds of its tokens, as `SourceStatement.tokens` returns them, or the text of each command argument.

| Field | Meaning |
| --- | --- |
| `tokens` | The `Kind` of each token, in order |
| `arguments` | The text of each command argument, as MATLAB passes it to the function |

### Quotes after an operand

A quote that touches the end of an operand is a transpose. A quote after white space or an operator opens text.

#### transposeAfterName

A quote right after a name transposes it rather than opening text.

```matlab
y = a';
```

```json
"given": "a = [1 2 3];",
"tokens": ["identifier", "=", "identifier", "transpose"]
```

#### repeatedTranspose

A quote after a transpose is another transpose.

```matlab
y = a'';
```

```json
"given": "a = [1 2 3];",
"tokens": ["identifier", "=", "identifier", "transpose", "transpose"]
```

#### dotTranspose

A dot before the quote makes the nonconjugate transpose.

```matlab
y = b.';
```

```json
"given": "b = [1 2 3];",
"tokens": ["identifier", "=", "identifier", ".", "transpose"]
```

#### transposeAfterNumber

A number is an operand, so a quote after it transposes it.

```matlab
y = [1.' 2];
```

```json
"tokens": ["identifier", "=", "[", "number", ".", "transpose", "number", "]"]
```

#### transposesAroundOperator

A quote after a name transposes it on each side of an operator.

```matlab
y = a'+b';
```

```json
"given": "a = [1 2]; b = [3 4];",
"tokens": ["identifier", "=", "identifier", "transpose", "+", "identifier", "transpose"]
```

#### textAfterSpaceInBrackets

Inside brackets, a quote after white space opens text, so the quotes do not transpose `'a'`.

```matlab
y = ['a' '('];
```

```json
"tokens": ["identifier", "=", "[", "characters", "characters", "]"]
```

#### transposeThenTextInBrackets

The first quote touches `a` and transposes it; the next one follows white space and opens text.

```matlab
y = [a' 'b'];
```

```json
"given": "a = 'x';",
"tokens": ["identifier", "=", "[", "identifier", "transpose", "characters", "]"]
```

#### textAfterNameInBrackets

A quote after white space opens text even when a name comes before it.

```matlab
y = [a 'b'];
```

```json
"given": "a = 'x';",
"tokens": ["identifier", "=", "[", "identifier", "characters", "]"]
```

#### transposesWithoutSpaceInBrackets

Each quote touches a name and transposes it, so no text opens between the quotes.

```matlab
y = [a',b'];
```

```json
"given": "a = [1 2]; b = [3 4];",
"tokens": ["identifier", "=", "[", "identifier", "transpose", ",", "identifier", "transpose", "]"]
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
"tokens": ["identifier", "=", "[", "number", "number", "]"]
```

#### lineCommentInBrackets

A line comment hides the text after it, and its line break separates rows.

```matlab
y = [1 % x(1)
 2];
```

```json
"tokens": ["identifier", "=", "[", "number", "newline", "number", "]"]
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
"tokens": ["identifier", "=", "[", "number", "newline", "number", "]"]
```

### Command arguments

MATLAB splits command arguments at white space outside brackets, opens quoted text only outside brackets, reads a double quote as an ordinary character, and ends an argument at a continuation.

#### bracketsKeepSpace

White space inside square brackets does not split an argument.

```matlab
func [1 2]
```

```json
"arguments": ["[1 2]"]
```

#### parenthesesKeepSpace

White space inside parentheses does not split an argument; after them it does.

```matlab
func x(a b) c
```

```json
"arguments": ["x(a b)", "c"]
```

#### quoteInsideWord

A quote inside a word opens text, which keeps the white space up to the next quote.

```matlab
func a'b c'd
```

```json
"arguments": ["a'b c'd"]
```

#### quotedTextJoinsWord

Quoted text and the characters touching it form one argument.

```matlab
func 'a b'c
```

```json
"arguments": ["'a b'c"]
```

#### doubleQuoteIsCharacter

A double quote is an ordinary character, so white space between double quotes splits.

```matlab
func "a b"
```

```json
"arguments": ["\"a", "b\""]
```

#### negativeDepthKeepsSpace

A closing bracket with no opener leaves the depth below zero, where white space does not split.

```matlab
func a) b
```

```json
"arguments": ["a) b"]
```

#### continuationEndsArgument

A continuation ends the argument before it.

```matlab
func a ...
 b
```

```json
"arguments": ["a", "b"]
```

#### continuationResetsArgumentDepth

A continuation ends the argument even inside brackets, and the depth starts again from zero.

```matlab
func [a ...
 b] c
```

```json
"arguments": ["[a ", "b] c"]
```

#### mixedBracketsReturnToZero

Any closing bracket lowers the depth, whatever kind opened it, so white space after `]` splits.

```matlab
func x(a b] c
```

```json
"arguments": ["x(a b]", "c"]
```

#### depthReturnsToZero

White space splits again once the brackets close, and an extra closing bracket keeps the rest together.

```matlab
func a( b) c) d
```

```json
"arguments": ["a( b)", "c) d"]
```

#### quoteInsideBrackets

A quote inside brackets is an ordinary character and does not open text.

```matlab
func a(' b) c
```

```json
"arguments": ["a(' b)", "c"]
```

#### continuationCommentInBrackets

Text after a continuation is ignored, and the next line starts at depth zero.

```matlab
func a(b ... x
 c) d
```

```json
"arguments": ["a(b ", "c) d"]
```

#### tabSplits

A tab splits arguments as a space does.

```matlab
func a	( b
```

```json
"arguments": ["a", "( b"]
```
