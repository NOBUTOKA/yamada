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
| `lineEnding` | `CRLF` when every line break of the source is CR LF; the source is shown with plain line breaks |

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

#### operatorSpacing

```matlab
func -1
func - 1
func +
func + % c
func ++ 1
func ./1
func ~ 1
func (1)
func =1
func == 1
func ==1
func ? double
```

```json
"statements": ["func -1", "func - 1", "func +", "func +", "func ++ 1", "func ./1", "func ~ 1", "func (1)", "func =1", "func == 1", "func ==1", "func ? double"],
"commands": [true, false, true, true, true, true, true, false, false, false, true, true]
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

#### dotAndBraceLookahead

```matlab
func .foo = 6
func {1} = 2
func .foo ==1
func {1}==1
func . ('foo') = 6
x {1''} == 8
func .foo < 1
func .foo(1 == 2)
func .foo 'a = 6'
func .foo "a = 6"
func a = 6
func .('foo') = 6
func {1'} == 8
```

```json
"statements": ["func .foo = 6", "func {1} = 2", "func .foo ==1", "func {1}==1", "func . ('foo') = 6", "x {1''} == 8", "func .foo < 1", "func .foo(1 == 2)", "func .foo 'a = 6'", "func .foo \"a = 6\"", "func a = 6", "func .('foo') = 6", "func {1'} == 8"],
"commands": [false, false, false, false, false, false, true, true, true, true, true, true, true]
```

### Quotes in command arguments

Single quotes open text in command arguments only outside brackets.

#### quotedSeparators

```matlab
func a.';b'
func 'a;b'
func 'a''b'
func ['a' b] x
func .'a;b'
func @(x) x
```

```json
"statements": ["func a.';b'", "func 'a;b'", "func 'a''b'", "func ['a' b] x", "func .'a;b'", "func @(x) x"],
"commands": [true, true, true, true, true, true]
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

#### commandSeparators

```matlab
func a(x; disp(456)
func a(1,2) b, disp(456)
func a(x], disp(456)
func a)func, disp(456)
```

```json
"statements": ["func a(x", "disp(456)", "func a(1,2) b", "disp(456)", "func a(x]", "disp(456)", "func a)func, disp(456)"],
"commands": [true, false, true, false, true, false, true]
```

#### continuedSeparator

```matlab
func hello ...
; disp(456);
x = 1 % a;
```

```json
"statements": ["func hello", "disp(456)", "x = 1"],
"commands": [true, false, false],
"terminated": [true, true, false]
```

#### commandContinuationAndComment

```matlab
func a...
b
func a %{ x
func b
```

```json
"statements": ["func a b", "func a", "func b"],
"commands": [true, true, true]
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

#### elseAndTryBodies

```matlab
if false
elseif true func a(b
else func c
end
try func a(b
catch func c(d
end
switch 1
otherwise func a(b
end
```

```json
"statements": ["if false", "elseif true", "func a(b", "else", "func c", "end", "try", "func a(b", "catch", "func c(d", "end", "switch 1", "otherwise", "func a(b", "end"]
```

#### catchNames

```matlab
try
catch ME
end
try
catch ME, func a(b
end
try
catch ME func a(b
end
```

```json
"statements": ["try", "catch ME", "end", "try", "catch ME", "func a(b", "end", "try", "catch", "ME func a(b", "end"]
```

#### catchBodies

```matlab
try, error('x'), catch func(1), end
try, catch func (1), end
try, catch func=1, end
```

```json
"statements": ["try", "error('x')", "catch", "func(1)", "end", "try", "catch", "func (1)", "end", "try", "catch", "func=1", "end"]
```

#### catchContinuations

```matlab
try, catch ME ...
, func(1), end
try, catch ME ...
= 32, end
try, catch func ...
(31), end
```

```json
"statements": ["try", "catch ME", "func(1)", "end", "try", "catch", "ME  = 32", "end", "try", "catch", "func  (31)", "end"]
```

### Where a condition ends

After an operand and white space, the next token continues a condition or starts the body.

#### conditionBoundaries

```matlab
if x (1) func a(b
end
if 1 -1 func a(b
end
if x {1} a=1
end
if x .ok, a=1
end
if x . ok a=1
end
if x .' a=1
end
if 1 :3 a=1
end
for k = 1 :1 a=1
end
if x ==1 a=1
end
if x ~= 1 a=1
end
if true [a,b] = deal(1,2)
end
if true ~isempty([])
end
if (true) @sin
end
if 1 @sin
end
if 'a' @sin
end
if true .5
end
if true 'hello'
end
if x "hello"
end
if x !echo y
end
if x' a=1
end
```

```json
"statements": ["if x (1)", "func a(b", "end", "if 1 -1", "func a(b", "end", "if x {1}", "a=1", "end", "if x .ok", "a=1", "end", "if x . ok", "a=1", "end", "if x .'", "a=1", "end", "if 1 :3", "a=1", "end", "for k = 1 :1", "a=1", "end", "if x ==1", "a=1", "end", "if x ~= 1", "a=1", "end", "if true", "[a,b] = deal(1,2)", "end", "if true", "~isempty([])", "end", "if (true)", "@sin", "end", "if 1", "@sin", "end", "if 'a'", "@sin", "end", "if true", ".5", "end", "if true", "'hello'", "end", "if x", "\"hello\"", "end", "if x", "!echo y", "end", "if x'", "a=1", "end"]
```

#### superclassCallCondition

```matlab
if f@SuperProbe(obj), v=7; end
```

```json
"statements": ["if f@SuperProbe(obj)", "v=7", "end"]
```

### switch, case, and spmd

A switch value ends before case or otherwise; a case value ends at its separator; spmd takes one argument list.

#### switchCaseAndSpmd

```matlab
switch 1 case 1, a=1; end
switch 1 otherwise a=1; end
switch 1; case 1 a=1; end
spmd (1) a=1; end
spmd(1) a=1; end
spmd a=1; end
```

```json
"statements": ["switch 1", "case 1", "a=1", "end", "switch 1", "otherwise", "a=1", "end", "switch 1", "case 1 a=1", "end", "spmd (1)", "a=1", "end", "spmd(1)", "a=1", "end", "spmd", "a=1", "end"]
```

### Comments inside header brackets

A comment inside the square brackets of a header is white space, so the body after them still starts a statement.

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

#### quoteAfterKeyword

```matlab
if'(' disp a(b
end
marker = 456;
a = 1; if a(end'), marker = 7; end
```

```json
"statements": ["if'('", "disp a(b", "end", "marker = 456", "a = 1", "if a(end')", "marker = 7", "end"],
"commands": [false, true, false, false, false, false, false, false]
```

### Bodies attached to their header

A body may start without white space; it is then attached and reads no command syntax, but keywords as usual.

#### attachedBodies

```matlab
if(true)app.Button = 2;
end
if x(1)y=4; end
if c{1}y=4; end
if 1.2.3, end
if(true)x -1; end
if(true)global z; y=4; end
if(true)if(true)x -1; end; end
```

```json
"statements": ["if(true)", "app.Button = 2", "end", "if x(1)", "y=4", "end", "if c{1}", "y=4", "end", "if 1.2", ".3", "end", "if(true)", "x -1", "end", "if(true)", "global z", "y=4", "end", "if(true)", "if(true)", "x -1", "end", "end"],
"commands": [false, false, false, false, false, false, false, false, false, false, false, false, false, false, false, false, false, false, false, false, false, false, false, false],
"attached": [false, true, false, false, true, false, false, true, false, false, true, false, false, true, false, false, true, false, false, false, true, true, false, false]
```

### Indexes and groups in conditions

An index into a name, a dynamic field, or an index continues the condition; after a group, only operators and transposes do.

#### indexAndGroupOperands

```matlab
if s.(f)(2), m = 7; end
if c{1}(2), m = 7; end
if c{1} (2), m = 7; end
if (x) .' disp a(b
end
```

```json
"statements": ["if s.(f)(2)", "m = 7", "end", "if c{1}(2)", "m = 7", "end", "if c{1} (2)", "m = 7", "end", "if (x) .'", "disp a(b", "end"],
"commands": [false, false, false, false, false, false, false, false, false, false, true, false]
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
"tokens": ["identifier", "=", "identifier", "transpose"]
```

#### repeatedTranspose

A quote after a transpose is another transpose.

```matlab
y = a'';
```

```json
"tokens": ["identifier", "=", "identifier", "transpose", "transpose"]
```

#### dotTranspose

A dot before the quote makes the nonconjugate transpose.

```matlab
y = b.';
```

```json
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
"tokens": ["identifier", "=", "[", "identifier", "transpose", "characters", "]"]
```

#### textAfterNameInBrackets

A quote after white space opens text even when a name comes before it.

```matlab
y = [a 'b'];
```

```json
"tokens": ["identifier", "=", "[", "identifier", "characters", "]"]
```

#### transposesWithoutSpaceInBrackets

Without white space, each quote touches an operand and transposes it, so no text opens.

```matlab
y = [a'b'];
```

```json
"tokens": ["identifier", "=", "[", "identifier", "transpose", "identifier", "transpose", "]"]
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

#### continuationResetsDepth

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
