# omal - An open-source lexer for the MATLAB language

omal splits MATLAB source into statements and tokens, tracks `end`-delimited blocks, and reads simple literal values. It is a lexer, not a parser: it does not build a syntax tree. It never evaluates the source, so reading untrusted source does not run any of its code.

## Requirements

- MATLAB R2023a through R2026b, with no additional toolboxes. omal reads source as these releases do.

## Limitations

omal does not support the following source, and its results for it are unspecified:

- Source with a syntax error. Its statements, tokens, and blocks may differ from anything MATLAB reports.
- Source that redefines the names of MATLAB's constants or classes, such as `Inf` or `int8`. `MatlabLiteralParser` still reads those names as MATLAB's own.

To reject source with a syntax error before reading it, run [`codeIssues`](https://www.mathworks.com/help/matlab/ref/codeissues.html) on its file and reject it when any issue has the severity `error`:

```matlab
issues = codeIssues("addAll.m");
hasSyntaxError = any(issues.Issues.Severity == "error");
```

## Installation

Add the folder that contains `+omal` to the MATLAB path:

```matlab
addpath("/path/to/omal");
```

All classes live in the `omal` namespace, such as `omal.MatlabLexicalScanner`.

### Bundling omal with another tool

To use omal as a library inside your own tool, include the whole folder of a [release](https://github.com/NOBUTOKA/omal/releases):

1. Extract the release's source archive into your tool and name the folder `omal`, for example `lib/omal`. A Git submodule at the release tag works as well.
2. Add that folder to the MATLAB path with `addpath`. Its subfolders are not needed, so do not use `genpath`.

Before you distribute the tool, note the following:

- Keep `LICENSE` in the folder. The tool that includes omal must be distributed under terms compatible with omal's [license](#license).
- If two tools on the MATLAB path each include omal, MATLAB uses the copy that comes first on the path for both.

When the folder is named `omal`, `ver("omal")` reports the version of the copy on the path. `help omal` shows it under any folder name.

## What omal provides

| Class | Purpose |
| --- | --- |
| `omal.MatlabLexicalScanner` | Splits source into statements (`splitStatements`) and text into tokens (`tokenizeText`) |
| `omal.SourceStatement` | One statement: its comment-free text, its range in the source, and how it is read; `tokens()` splits it |
| `omal.SourceSpan` | A range of code units in the source |
| `omal.SourceBlocks` | The `end`-delimited blocks of a list of statements, with their nesting, names, and attributes |
| `omal.MatlabLiteralParser` | Reads a literal such as `[0 10; -5 5]` or `{"on", 2}` into its value, and rejects anything else |
| `omal.LiteralEncoder` | Encodes a supported value as MATLAB literal text |
| `omal.PropertyDeclarationSyntax` | Splits one property declaration into its name, size, class, validators, and default |

Run `help` on a class or method, such as `help omal.SourceStatement.tokens`, for its full contract. [doc/ARCHITECTURE.md](doc/ARCHITECTURE.md) explains how the pieces fit together and the rules they follow.

## Tutorial

This tutorial reads one small function file step by step.

### 1. Split the source into statements

```matlab
source = strjoin([
    "function total = addAll(values)"
    "    % Sum the values, ignoring NaN."
    "    total = sum(values(~isnan(values)));  % one statement"
    "    if total > 10, disp big, end"
    "    limits = [0 10; ...  upper row"
    "              -5 5];"
    "end"], newline);
statements = omal.MatlabLexicalScanner.splitStatements(source);
[statements.Text]'
```

```text
    "function total = addAll(values)"
    "total = sum(values(~isnan(values)))"
    "if total > 10"
    "disp big"
    "end"
    "limits = [0 10;                -5 5]"
    "end"
```

Each element is one statement as MATLAB executes it. Comments are gone, the separating commas and semicolons are not part of `Text`, and the line `if total > 10, disp big, end` became three statements. The continuation `...` and the rest of its line became one space, so `limits = ...` is one statement across two lines.

### 2. Find a statement in the source

```matlab
statement = statements(2);
statement.Span
```

```text
    StartOffset: 73
      EndOffset: 108
```

`Span` is the statement's range in `source`, from its first code unit to its terminating semicolon. `CodeOffsets` gives the source position of every code unit of `Text`, which matters once comments or continuations have been removed.

### 3. Split a statement into tokens

```matlab
tokens = statement.tokens();
table(tokens.Kind', tokens.Start', tokens.Stop', tokens.Partner', ...
    VariableNames=["Kind" "Start" "Stop" "Partner"])
```

```text
        Kind        Start    Stop    Partner
    ____________    _____    ____    _______
    "identifier"      1        5        0
    "="               7        7        0
    "identifier"      9       11        0
    "("              12       12       13
    "identifier"     13       18        0
    "("              19       19       12
    "~"              20       20        0
    "identifier"     21       25        0
    "("              26       26       11
    "identifier"     27       32        0
    ")"              33       33        9
    ")"              34       34        6
    ")"              35       35        4
```

`Start` and `Stop` are positions in `statement.Text`, and each bracket names its partner. To read a token, take its text; to locate it in the source, map its position through `CodeOffsets`:

```matlab
extractBetween(statement.Text, tokens.Start(3), tokens.Stop(3))   % "sum"
statement.CodeOffsets(tokens.Start(3))                             % 81
```

### 4. Read command syntax

`disp big` uses [command syntax](https://www.mathworks.com/help/matlab/matlab_prog/command-vs-function-syntax.html), so MATLAB passes `big` to `disp` as text. omal reports that as one `command-argument` token, never as a variable name:

```matlab
command = statements(4);
command.CommandStart       % 6, where the arguments start in Text
t = command.tokens();
t.Kind                     % "identifier"    "command-argument"
```

Arguments are split where MATLAB splits them: `show x(a b) c` has the two arguments `x(a b)` and `c`.

### 5. Track blocks

```matlab
blocks = omal.SourceBlocks.analyze(statements);
blocks.Valid               % true: every block is closed
struct2table(rmfield(blocks.Blocks, "Attributes"))
blocks.Innermost
```

```text
       Kind         Name      NameToken    Open    Close    Parent    AttributesRead
    __________    ________    _________    ____    _____    ______    ______________
    "function"    "addAll"        4         1        7        0           true
    "if"          ""              0         3        5        1           true

     0     1     1     2     2     1     1
```

`Open` and `Close` are statement indices, and `Parent` links the `if` block to the function. `Innermost` gives the innermost block of each statement: the `function` line itself is at the top level, and `disp big` is inside the `if`.

### 6. Read a literal

```matlab
[value, isLiteral] = omal.MatlabLiteralParser.parse("[0 10; -5 5]")
```

```text
value =
     0    10
    -5     5
isLiteral =
  logical
   1
```

Anything that would need evaluation is rejected instead of guessed:

```matlab
[~, isLiteral] = omal.MatlabLiteralParser.parse("[0 10] + 1")   % isLiteral is false
omal.LiteralEncoder.encode({"on", [1 2]})                         % "{"on", [1 2]}"
```

### 7. Tokenize text that is not a statement

For an expression or an argument list taken from source, use `tokenizeText`. Comments and continuations in the text are skipped:

```matlab
expr = omal.MatlabLexicalScanner.tokenizeText("a(1) + ... first term" + newline + "  b'");
expr.Kind   % "identifier" "(" "number" ")" "+" "identifier" "transpose"
```

`tokenizeText` always reads function syntax, so the text must not contain a statement in command syntax. For a statement, use `splitStatements` and then `tokens()`.

## License

omal is free software under the GNU General Public License, version 3 or later. See [LICENSE](LICENSE).

## Trademarks

MATLAB is a registered trademark of The MathWorks, Inc. omal is an independent project and is not affiliated with or endorsed by The MathWorks, Inc.
