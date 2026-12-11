# omal Architecture

For contributors about to read or change omal's source, this reference explains how omal reads MATLAB text and the conditions to preserve during development. It assumes general MATLAB knowledge. The [README](../README.md) introduces the public classes with a tutorial.

Each section starts with **Conditions to preserve**, the rules a change must not break, followed by **Details** that explain how the current code meets them. Conditions do not depend on the current mechanism; that belongs in Details.

## Principles

- omal never evaluates the text it reads: no `eval`, no `feval` of names taken from the text, and no construction of classes the text declares.
- omal is lexical. It finds statements, tokens, blocks, and literals, and never builds a syntax tree or interprets arbitrary MATLAB grammar. Readers built on omal are small grammars over tokens.
- Where MATLAB's reading is uncertain or the text is invalid, omal reports what it found and leaves the decision to the caller, rather than guessing.
- Statement boundaries, command syntax, and control headers follow what MATLAB R2023a and R2026b were observed to do.

## Terms

| Term | Meaning |
| --- | --- |
| Code unit | One element of a MATLAB `char` or `string`. All offsets count code units, one-based. |
| Statement | What MATLAB executes as one unit: a simple statement, a control header such as `if x`, or `end`. A block with its body is several statements. |
| Command syntax | A call written as `disp big`, whose arguments MATLAB passes as character vectors. Its opposite is function syntax, `disp('big')`. See [Choose Command Syntax or Function Syntax](https://www.mathworks.com/help/matlab/matlab_prog/command-vs-function-syntax.html) in the MATLAB documentation. |
| Block | A region opened by a keyword such as `function`, `if`, or `classdef` and closed by its `end`. |
| Literal | A value omal reads without evaluation, such as `[0 10]` or `"on"`. |

## Classes

| Class | Responsibility |
| --- | --- |
| [`MatlabLexicalScanner`](../+omal/MatlabLexicalScanner.m) | Statement boundaries, block context, and token rules; the only class that decides quoted text, transposes, escaped quotes, and bracket pairs |
| [`SourceStatement`](../+omal/SourceStatement.m) | One statement and its tokens |
| [`SourceSpan`](../+omal/SourceSpan.m) | A validated range of code units |
| [`SourceBlocks`](../+omal/SourceBlocks.m) | Block nesting, names, and attribute lists over a statement list |
| [`MatlabLiteralParser`](../+omal/MatlabLiteralParser.m) | The conservative literal subset |
| [`LiteralEncoder`](../+omal/LiteralEncoder.m) | Literal text for supported values |
| [`PropertyDeclarationSyntax`](../+omal/PropertyDeclarationSyntax.m) | One property declaration |

Every list of statements, blocks, or tokens is a row.

## Statements

**Conditions to preserve**

- `splitStatements` returns one `SourceStatement` per statement MATLAB executes, in source order, with no statement crossing another.
- A statement's `Text` holds its code without comments; every code unit of `Text` maps to the source through `CodeOffsets`.
- Each statement records how it is read, so it can be read again on its own: the blocks open before it, where command arguments start, and whether it is an attached control body.

**Details**

`SourceStatement` holds:

| Property | Meaning |
| --- | --- |
| `Text` | The statement's code. Comments are removed, a continuation and the rest of its line read as one space, and trailing white space and the terminating semicolon or comma are dropped. |
| `Span` | The statement's range in the source, including a terminating semicolon or comma and any comment inside the statement. |
| `CodeOffsets` | The source offset of each code unit of `Text`. It is computed from offsets relative to `Span`, so moving a statement only changes `Span`. |
| `Blocks` | The kinds of the blocks open before the statement, outermost first. |
| `CommandStart` | Where command arguments start in `Text`, or 0 in function syntax. |
| `Terminated` | Whether the last code unit of `Span` is the terminating semicolon or comma. |
| `Attached` | Whether the statement is a control body that touches its header. |

`withText`, `withSpan`, and `withSpans` return relocated or rewritten copies that keep how the statement is read. `splitStatements(source, blocks)` reads a fragment that starts inside blocks, such as a rescanned region, the same way as in the whole file.

**Statement boundaries**

- A line break is LF, CR, VT, or FF; CR LF and LF CR, paired from the left, are one line break each.
- A semicolon, comma, or line break outside text and brackets ends a statement, also in command syntax. The span includes the semicolon or comma but not the line break, including the CR of CRLF.
- An ellipsis outside text continues the statement; the rest of its line is ignored and the ellipsis reads as one space.
- `%{` and `%}` open and close a block comment only alone on their line. Block comments nest, and `%{` after code is a line comment.

**Command syntax**

- Statements inside functions and control blocks, and at the top of a file, may use command syntax; statements directly inside `classdef`, `properties`, `methods`, and other class-level blocks may not.
- A statement is a command when it starts with a name that is not a keyword, then white space, then text MATLAB does not read as an operator, assignment, or index. `q -1` and `disp a(b` are commands; `q - 1`, `q = 1`, and `q(1)` are not, whether or not `q` is a variable.
- A line break or semicolon ends command arguments; a comma ends them only outside brackets; a single quote starts quoted text only outside brackets.

**Control headers**

- A control header is read on its own. A body on the same line without a separator is the next statement.
- After `else`, `otherwise`, or `try`, the header is the keyword alone. After `catch`, one identifier alone names the exception; other text, as in `catch q(1)`, is the body. `spmd` takes an optional parenthesized list.
- A `switch` value ends before `case` or `otherwise`; a `case` value runs to its separator.
- In `if`, `elseif`, `while`, `for`, and `parfor` conditions:
  - after an operand, a binary operator, member dot, transpose, `.'`, `:`, `==`, or `@` (as in `f@Super(obj)`) continues the condition;
  - an identifier, number, quoted text, `[`, unary `~`, or `!` starts the body;
  - after a name, a dynamic field `s.(f)`, or an index into one, a parenthesis or brace continues the condition (`if c{1}(2)`, `if x (1)`);
  - after any other operand, a parenthesis, brace, or `@` starts the body (`if(1)(2)`, `if (true) @sin`);
  - the parameter list of an anonymous function is not an operand, so its body continues the condition (`for f = @()42`).
- A body touching its header, as in `if(true)x -1`, is attached. It cannot use command syntax, so `x -1` is a subtraction.

## Tokens

**Conditions to preserve**

- One set of token rules serves both entry points: `SourceStatement.tokens` for a statement, and `MatlabLexicalScanner.tokenizeText` for other text read in function syntax.
- Token positions are offsets in the text that was read: the statement's `Text`, or the text given to `tokenizeText`.
- Text passed to `tokenizeText` must not contain a statement in command syntax, because its arguments would be split as code.
- An unmatched closing bracket leaves itself and every bracket still open before it unpaired. Valid MATLAB can contain one, such as `disp a(b`, so the scanner never rejects text for it.

**Details**

Tokens are a struct of four rows of equal length:

| Field | Meaning |
| --- | --- |
| `Kind` | `identifier`, `number`, `characters`, `string`, `transpose`, `newline`, `unterminated` for quoted text without its closing quote, `command-argument`, or the punctuation itself, such as `(`, `=`, or `==` |
| `Start`, `Stop` | The offsets of the token's first and last code units |
| `Partner` | For an opening or closing bracket, the index of the bracket it pairs with; otherwise 0 |

Tokens carry no white-space flag; a reader that needs adjacency compares offsets.

- A single quote is a transpose when it touches an identifier, number, closing bracket, quoted text, dot, or transpose (`a''` is two transposes). After white space it opens text, so `['a' '(']` holds two character vectors.
- A keyword that starts a statement is not an operand, so `if'('` opens text; `end` inside an index is an operand, as in `a(end')`.
- In text given to `tokenizeText`, a statement starts at the start of the text, after a semicolon, comma, or line break outside brackets, and where a control header's body starts on its line, as in `if true if'a;b'`.
- The parameter list of an anonymous function is not an operand, so `@()'a;b'` and `@ (x)'a;b'` hold text.
- Numbers are tokens in MATLAB's form, including exponent signs, lowercase imaginary suffixes, and hexadecimal and binary literals with a type suffix in either case, as in `0xFFU16`.
- After an integer's digits, the first dot is its decimal point even before a continuation; an exponent takes no decimal point, so in `1e+2...` the dots are a continuation.
- A continuation and comments are white space, and a row break inside brackets is a `newline` token.
- A line comment ends before its line break, which stays a `newline` token; a block comment includes the line break of its closing line.
- Inside quoted text, a doubled quote is part of the text.
- Tokens do not decide what brackets build or which white space separates elements; the reader of each statement form decides that.

**Command arguments**

In a statement with `CommandStart` greater than 0, the text from `CommandStart` on is one `command-argument` token per argument, split as MATLAB splits the arguments it passes:

- white space outside brackets and quoted text separates arguments, so `[1 2]` and `x(a b)` are one argument each;
- a single quote outside brackets opens quoted text, which may join other characters (`'a b'c`); inside brackets a quote is an ordinary character;
- a double quote is an ordinary character, so `"a b"` is two arguments;
- a continuation returns the bracket depth to zero and ends the argument. In `Text` the continuation is one space after which `CodeOffsets` jumps to the next line, which is how `tokens` finds it.

A token keeps the argument as written, quotes included. It does not compute the character vector MATLAB passes.

## Blocks

**Conditions to preserve**

- Blocks open and close by one rule, `MatlabLexicalScanner.nextBlocks`, which `splitStatements` and `SourceBlocks` share. For every statement, the kinds of its innermost block and that block's ancestors are its `Blocks`, with `function-body` read as `function`.
- Attribute lists are split without evaluation. Their meaning is left to the caller.

**Details**

`nextBlocks` opens a block for a keyword only where the innermost block allows it. Control blocks are `if`, `for`, `parfor`, `while`, `switch`, `try`, and `spmd`.

| Innermost block | Blocks that open in it |
| --- | --- |
| None, at the top of a file | `classdef`, `function`, and control blocks |
| `classdef` | `methods`, `properties`, `events`, and `enumeration` |
| `methods` | `function` |
| Function body | `function` and control blocks |
| Control block | Control blocks |

A function is `function` while `arguments` blocks may still open and becomes `function-body` at its first other statement. A statement that is exactly `end` closes the innermost block. Any other statement leaves the blocks as they are, so `properties(obj)` in a function body is a call.

**Function files without `end`**

- A function file either ends every function with `end` or omits every such `end`; MATLAB rejects a file that mixes them.
- The caller tells `splitStatements` which form a file uses with `FileOmitsFunctionEnds`, false by default, and each statement records it.
- In a file that omits them, a `function` statement directly inside a top-level function ends that function and opens its own. The last function ends with the statements.
- That `function` statement records the blocks open after the function it ends, so it stands at the top level, as after an `end`.
- Control blocks inside a function still end with `end`.
- The form changes only the blocks that statements record, not where statements split.

**Block structure**

`SourceBlocks.analyze(statements)` lists every block with its `Kind`, `Name`, `NameToken`, `Open` and `Close` statement indices, `Parent`, and attributes, and gives each statement its `Innermost` block.

- A statement that opens a block belongs to the enclosing block, and an `end` belongs to the block it closes.
- A block open before the first statement has `Open` 0, and a block left open has `Close` 0.
- A function in a file that omits function ends has no `end`, so its `Close` is 0, but it is not left open and keeps the structure valid.
- `Unmatched` is the first `end` with no block to close; `Valid` and `Unresolved` summarize both.

Names and attributes are read from the opening statement:

- A `classdef` or `function` block is named from its header. A function name skips outputs followed by `=`, and keeps a `get.` or `set.` accessor prefix across white space or a continuation around the dot.
- The attribute list of a `classdef`, `methods`, `properties`, or `events` block is split at top-level commas into entries of `Name`, `Negated` for a leading `~`, and `Value`, the text after `=`. An entry of another form makes `AttributesRead` false. Whether a value enables a logical attribute, and what `Access = private` grants, are for the caller to decide.

## Literals

**Conditions to preserve**

- `MatlabLiteralParser` accepts only text whose value is certain without evaluation, and rejects everything else. A caller keeps rejected text as source.
- Constant and class names, such as `Inf` and `int8`, are read as MATLAB's own, case-sensitively, even though source can redefine them; this is the one exception to the condition above, recorded in the [README limitations](../README.md#limitations).
- `LiteralEncoder` writes only text that MATLAB evaluates to an equal value of the same class and shape, and refuses every other value.
- The parser reads that text back to the same value or rejects it; it never returns a different one. It rejects only the text of a sparse matrix.

**Details**

- The parser first decides from tokens that a bracket holds only constants, then splits elements, so a binary operation is never read as a list.
- An element is a real decimal number, quoted text, `true`, `false`, `Inf`, `inf`, `NaN`, `nan`, `NaT`, an on/off value, an allowlisted call, or, inside a cell, a nested bracket or an empty array.
- Hexadecimal, binary, and imaginary numbers are tokens but not literals here, so `0x5s8` and `2i` are rejected.
- Elements are separated by commas or white space, and a comma may end a row (`[1,2,]`).
- A sign belongs to a number only when it touches it and follows the opening bracket, a separator, or white space: `[1 -2]` has two elements, while `[1-2]`, `[1 - 2]`, and `[- 2]` are rejected.
- Any other identifier, a transpose, `(`, `@`, `.`, `:`, `~`, or another operator makes the bracket an expression.
- Matrix elements share one class. Character vectors in a row are joined (`['a' 'b']` is `'ab'`); mixed classes such as `[65 'a']` are rejected.
- Cell arrays have rows of equal length, and their elements are parsed alone.

The allowlisted calls are:

| Call | Read when |
| --- | --- |
| `datetime(y, m, d)` | The date exists, so MATLAB would not normalize it |
| `single(x)`, and `int8(x)` through `uint64(x)` | `x` is a double literal |
| `char(x)` | `x` is a code or a row of codes from 0 to 65535 |
| `string(x)` | `x` is character text in one row, or `missing` |
| `T.empty(m, n)` | `T` is a class a literal can have, and a size is 0 |

- The parenthesis must touch the name, because `[int8 (5)]` has two elements.
- MATLAB reads an integer that is the whole argument of `int64` or `uint64` exactly, but numbers in a bracket as double. From `flintmax` on, the encoder therefore writes one call per element, and the parser accepts only that form.
- Quoted text cannot hold a line break (LF, VT, FF, or CR), NUL, a Unicode directional formatting character (U+202A to U+202E and U+2066 to U+2069), or an unpaired surrogate. The encoder writes their codes, as in `['a' char(10) 'b']`.

## Property declarations

**Conditions to preserve**

- `PropertyDeclarationSyntax.read` reads one declaration and evaluates none of its parts.

**Details**

A declaration is a name, then an optional size in parentheses, an optional class, optional validators in braces, and an optional default after `=`. The reader returns the name with its position, the size, class, and validators as text, and whether a default follows.

The declaration is not valid when the name is a keyword, a bracket is unpaired, or anything other than a default follows the parts.

## Release compatibility

omal's source runs on MATLAB R2023a and later and does not branch on the running release. It uses only functions, syntax, and argument validators available in R2023a.
