classdef (TestTags = {'fast', 'parser'}) LexicalParsingTest < matlab.unittest.TestCase
    % LexicalParsingTest Verify non-evaluating source scanning and literals.
    %   This test class covers statement boundaries around quoted text, comments,
    %   continuations, and the conservative literal subset used by source parsing.

    properties (TestParameter)
        % statementCase - Sources from LEXICAL_CASES.md, whose statement boundaries were observed in MATLAB R2023a and R2026b.
        statementCase = LexicalParsingTest.statementCases()
    end

    methods (Test)
        % Guarantee: statements split where MATLAB R2023a and R2026b end them, with code offsets into the source, and the block structure nests each statement in the blocks the scanner records.
        % Failure mode: a comment or command form hides or merges later statements, so components after it are not read or a rename misses or invents references, or a class member is read in the wrong block.
        function scannerSplitsStatementsAsMatlab(testCase, statementCase)
            % scannerSplitsStatementsAsMatlab Compare statement texts with the observed boundaries.
            statements = omal.MatlabLexicalScanner.splitStatements(statementCase.Source, statementCase.Context);
            testCase.verifyEqual([statements.Text], statementCase.Texts);
            if ~isempty(statementCase.Commands)
                testCase.verifyEqual([statements.CommandStart] > 0, statementCase.Commands);
            end
            if ~isempty(statementCase.Blocks)
                testCase.verifyEqual(arrayfun(@(statement) strjoin(statement.Blocks, "/"), statements), statementCase.Blocks);
            end

            % The block structure places each statement inside the blocks it was read in.
            structure = omal.SourceBlocks.analyze(statements);
            for index = 1:numel(statements)
                chain = strings(1, 0);
                block = structure.Innermost(index);
                while block > 0
                    chain = [structure.Blocks(block).Kind chain]; %#ok<AGROW>
                    block = structure.Blocks(block).Parent;
                end
                testCase.verifyEqual(chain, replace(statements(index).Blocks, "function-body", "function"));
            end
            if ~isempty(statementCase.Terminated)
                testCase.verifyEqual([statements.Terminated], statementCase.Terminated);
            end
            if ~isempty(statementCase.Readings)
                readings = repmat("", size(statements));
                readings([statements.Attached]) = "attached";
                testCase.verifyEqual(readings, statementCase.Readings);
            end

            % Every code unit of a statement maps to the same source unit, except continuation spaces.
            source = char(statementCase.Source);
            for statement = statements
                text = char(statement.Text);
                testCase.verifyTrue(all(source(statement.CodeOffsets) == text | text == ' '));
                % A statement that the scanner ended with a separator ends its span with it.
                if statement.Terminated, testCase.verifyTrue(any(source(statement.Span.EndOffset) == ';,')); end
            end
        end

        % Guarantee: encoded literals parse back to equal values of the same class and shape.
        % Failure mode: an edit writes source that reparses differently, such as cell(0,2) as {}, strings as char, Inf as a name, or dates with time.
        function literalEncoderRoundTripsEmptyCells(testCase)
            % literalEncoderRoundTripsEmptyCells Preserve canonical empty cells and nested cell elements.
            original = {};
            source = omal.LiteralEncoder.encode(original);
            [parsed, isLiteral] = omal.MatlabLiteralParser.parse(source);
            testCase.verifyEqual(source, "{}");
            testCase.verifyTrue(isLiteral);
            testCase.verifyEqual(parsed, original);
            nested = {{}, "value"};
            [parsed, isLiteral] = omal.MatlabLiteralParser.parse( ...
                omal.LiteralEncoder.encode(nested));
            testCase.verifyTrue(isLiteral);
            testCase.verifyEqual(parsed, nested);
            testCase.verifyError(@() omal.LiteralEncoder.encode(cell(0, 2)), ...
                "omal:LiteralEncoder:UnsupportedValue");
        end

        % Guarantee: statement scanning respects quotes, comments, and continuations.
        % Failure mode: a semicolon in a string or a continued line splits a statement, so later spans and edits target the wrong text.
        function scannerIgnoresQuotedDelimitersAndComments(testCase)
            % scannerIgnoresQuotedDelimitersAndComments Check lexical boundaries.

            % Include semicolons and percent signs that must remain inside text.
            source = "app.Label.Text = 'a; % b'; % ignored" + newline + ...
                "app.Value = [1 2; 3 4];";
            statements = omal.MatlabLexicalScanner.splitStatements(source);

            testCase.verifyEqual(numel(statements), 2);
            testCase.verifyEqual(statements(1).Text, ...
                "app.Label.Text = 'a; % b'");
            testCase.verifyEqual(statements(2).Text, ...
                "app.Value = [1 2; 3 4]");
            testCase.verifyGreaterThan(statements(2).Span.StartOffset, ...
                statements(1).Span.EndOffset);

            % A statement ended by a CRLF line break stops before the CR.
            source = "app.Value = 1" + sprintf('\r\n') + "app.Other = 2";
            statements = omal.MatlabLexicalScanner.splitStatements(source);
            testCase.verifyEqual(numel(statements), 2);
            testCase.verifyEqual(statements(1).Span.EndOffset, strlength("app.Value = 1"));

            % A top-level comma separates statements, also in command syntax, and stays in the span;
            % commas inside brackets, parentheses, or text do not.
            source = "app.Value = [1, 2], app.Text = 'a, b', axis equal, max(1, 2)";
            statements = omal.MatlabLexicalScanner.splitStatements(source);
            testCase.verifyEqual([statements.Text], ...
                ["app.Value = [1, 2]", "app.Text = 'a, b'", "axis equal", "max(1, 2)"]);
            testCase.verifyEqual(statements(1).Span.EndOffset, strlength("app.Value = [1, 2],"));

            % A quote after a transpose is another transpose, so it neither opens text nor swallows
            % the following statements.
            source = "x=a''; y=4;" + newline + "z=a.''; w=a''';" + newline + "v=5";
            statements = omal.MatlabLexicalScanner.splitStatements(source);
            testCase.verifyEqual([statements.Text], ["x=a''", "y=4", "z=a.''", "w=a'''", "v=5"]);
        end

        function scannerKeepsBalancedContinuationAsOneStatement(testCase)
            % scannerKeepsBalancedContinuationAsOneStatement Check continuation.

            % Keep a callback expression intact without attempting to interpret it.
            source = "app.Button.ButtonPushedFcn = ..." + ...
                newline + "    @app.Callback;";
            statements = omal.MatlabLexicalScanner.splitStatements(source);

            testCase.verifyEqual(numel(statements), 1);
            testCase.verifySubstring(statements.Text, "@app.Callback");
            testCase.verifyFalse(contains(statements.Text, "..."));

            % Text after an ellipsis is ignored as MATLAB does, and the code before it continues.
            source = "app.Value = 1 + ... first term" + newline + "    2;";
            statements = omal.MatlabLexicalScanner.splitStatements(source);
            testCase.verifyEqual(numel(statements), 1);
            testCase.verifyEqual(statements.Text, "app.Value = 1 +      2");
        end

        % Guarantee: each argument of a statement in command syntax is one token, split where MATLAB splits the arguments it passes.
        % Failure mode: a reader takes a word inside a command argument for code, so a rename or an effect check acts on text that MATLAB passes as characters.
        function commandArgumentsAreSplitAsMatlab(testCase)
            % commandArgumentsAreSplitAsMatlab Compare argument tokens with the arguments MATLAB passes.
            n = newline;
            cases = {"show [1 2]", "[1 2]"; "show x(a b) c", ["x(a b)", "c"]; ...
                "show a'b c'd", "a'b c'd"; "show 'a b'c", "'a b'c"; "show ""a b""", ["""a", "b"""]; ...
                "show a) b", "a) b"; "show a ..." + n + " b", ["a", "b"]; ...
                "show [a ..." + n + " b] c", ["[a ", "b] c"]; ...
                "show a( b) c) d", ["a( b)", "c) d"]; "show a(' b) c", ["a(' b)", "c"]; ...
                "show a(b ... x" + n + " c) d", ["a(b ", "c) d"]; "show a" + char(9) + "( b", ["a", "( b"]};
            for index = 1:size(cases, 1)
                statement = omal.MatlabLexicalScanner.splitStatements(cases{index, 1});
                testCase.assertNumElements(statement, 1);
                tokens = statement.tokens();
                testCase.verifyEqual(tokens.Kind, ["identifier" repmat("command-argument", 1, numel(cases{index, 2}))]);
                passed = arrayfun(@(k) extractBetween(statement.Text, tokens.Start(k), tokens.Stop(k)), 2:numel(tokens.Kind));
                testCase.verifyEqual(passed, cases{index, 2}, cases{index, 1});
            end
        end

        % Guarantee: statement tokens keep quoted text whole, tell transposes from text, and pair brackets.
        % Failure mode: a declaration, attribute, or literal reader splits inside quoted text, opens text at a transpose, or reads past an unmatched bracket.
        function tokenizerSeparatesQuotedTextTransposesAndBrackets(testCase)
            % tokenizerSeparatesQuotedTextTransposesAndBrackets Check representative and edge tokens.
            scanner = @omal.MatlabLexicalScanner.tokenizeText;

            % Doubled quotes stay inside their text, and brackets inside text never pair.
            tokens = scanner("f('it''s', ""say """"hi"""""", {x(1), [2; 3]}, '(')");
            testCase.verifyEqual(nnz(tokens.Kind == "characters"), 2);
            testCase.verifyEqual(nnz(tokens.Kind == "string"), 1);
            testCase.verifyEqual(tokens.Stop(3) - tokens.Start(3) + 1, strlength("'it''s'"));
            testCase.verifyEqual(tokens.Partner(2), numel(tokens.Kind));
            % Every bracket outside text pairs with its own kind, symmetrically.
            openers = ["(", "[", "{"];
            closers = [")", "]", "}"];
            brackets = find(ismember(tokens.Kind, [openers closers]));
            testCase.verifyNumElements(brackets, 8);
            testCase.assertTrue(all(tokens.Partner(brackets) > 0));
            testCase.verifyEqual(tokens.Partner(tokens.Partner(brackets)), brackets);
            opened = brackets(ismember(tokens.Kind(brackets), openers));
            [~, kind] = ismember(tokens.Kind(opened), openers);
            testCase.verifyEqual(tokens.Kind(tokens.Partner(opened)), closers(kind));

            % A quote after white space opens text; one touching an expression end is a transpose.
            tokens = scanner("['a' '('] + a''' + b.'");
            testCase.verifyEqual(nnz(tokens.Kind == "characters"), 2);
            testCase.verifyEqual(nnz(tokens.Kind == "transpose"), 4);
            testCase.verifyEqual(tokens.Partner(1), find(tokens.Kind == "]"));

            % A transpose may follow a number; a continuation is white space and a newline is a token.
            tokens = scanner("[1.'" + newline + "4 ... it's" + newline + " -5]");
            testCase.verifyEqual(nnz(tokens.Kind == "transpose"), 1);
            testCase.verifyEqual(nnz(tokens.Kind == "newline"), 1);
            testCase.verifyEqual(tokens.Partner(1), numel(tokens.Kind));

            % Comments in an expression taken from source are white space, and a newline stays a row break.
            tokens = scanner("[x % fake(1)" + newline + "2 %{ line" + newline + "%{" + newline + "fake(2)" + newline + "%}" + newline + "3]");
            testCase.verifyEqual(tokens.Kind, ["[", "identifier", "newline", "number", "newline", "number", "]"]);

            % Unterminated text and mismatched brackets leave brackets unpaired.
            tokens = scanner("(a, 'b)");
            testCase.verifyEqual(tokens.Kind, ["(", "identifier", ",", "unterminated"]);
            testCase.verifyEqual(tokens.Partner(1), 0);
            testCase.verifyEqual(scanner("(]").Partner, [0 0]);
            testCase.verifyEqual(scanner("{f(x])}").Partner, zeros(1, 7));
            testCase.verifyFalse(omal.PropertyDeclarationSyntax.read("Button {mustBeNonempty(Button])}").Valid);
        end

        % Guarantee: only allowlisted literal forms are parsed as values; everything else stays opaque.
        % Failure mode: the parser evaluates or accepts a function call, breaking the no-arbitrary-code invariant, or rejects a documented literal.
        function literalParserAcceptsSafeValuesWithoutEvaluation(testCase)
            % literalParserAcceptsSafeValuesWithoutEvaluation Check safe literals.

            % Parse representative values that the source generator can round-trip.
            [matrix, isMatrix] = omal.MatlabLiteralParser.parse("[1 2; 3 4]");
            [items, isItems] = omal.MatlabLiteralParser.parse( ...
                "{'Add', 'Subtract'}");
            [stringItems, isStringItems] = omal.MatlabLiteralParser.parse( ...
                '["Add", "Subtract"]');
            [stringLines, isStringLines] = omal.MatlabLiteralParser.parse( ...
                '["First"; "Second"]');
            [logicalValues, isLogicalValues] = omal.MatlabLiteralParser.parse( ...
                "[true false true]");
            [text, isText] = omal.MatlabLiteralParser.parse("'It''s ready'");
            [emptyCharacters, isEmptyCharacters] = omal.MatlabLiteralParser.parse("''");
            [emptyArray, isEmptyArray] = omal.MatlabLiteralParser.parse("[]");
            [characters, isCharacters] = omal.MatlabLiteralParser.parse("['ab'; 'cd']");
            [infiniteValues, isInfiniteValues] = omal.MatlabLiteralParser.parse("[-Inf Inf]");
            [notANumber, isNotANumber] = omal.MatlabLiteralParser.parse("NaN");
            [lowerInfinity, isLowerInfinity] = omal.MatlabLiteralParser.parse("inf");

            testCase.verifyTrue(isMatrix);
            testCase.verifyEqual(matrix, [1 2; 3 4]);
            testCase.verifyTrue(isItems);
            testCase.verifyEqual(items, {'Add', 'Subtract'});
            testCase.verifyTrue(isStringItems);
            testCase.verifyEqual(stringItems, ["Add", "Subtract"]);
            testCase.verifyTrue(isStringLines);
            testCase.verifyEqual(stringLines, ["First"; "Second"]);
            testCase.verifyTrue(isLogicalValues);
            testCase.verifyEqual(logicalValues, [true false true]);
            testCase.verifyTrue(isText);
            testCase.verifyEqual(text, 'It''s ready');
            testCase.verifyTrue(isEmptyCharacters);
            testCase.verifyEqual(emptyCharacters, '');
            testCase.verifyTrue(isEmptyArray);
            testCase.verifyEmpty(emptyArray);
            testCase.verifyTrue(isCharacters);
            testCase.verifyEqual(characters, ['ab'; 'cd']);
            testCase.verifyTrue(isInfiniteValues);
            testCase.verifyEqual(infiniteValues, [-Inf Inf]);
            testCase.verifyTrue(isNotANumber);
            testCase.verifyClass(notANumber, "double");
            testCase.verifyTrue(isnan(notANumber));
            testCase.verifyTrue(isLowerInfinity);
            testCase.verifyEqual(lowerInfinity, Inf);
        end

        % Guarantee: a bracket of constants is split into the elements MATLAB builds, and a bracket holding any operation stays source text.
        % Failure mode: [1-2] is read as [1 -2], ['a' 'b'] as a quoted fragment, [1,2,] as an expression, [datetime.empty(1,1)] aborts loading, or double(3 -2) as a call with two literal arguments, so an edit rewrites a value the app never had.
        function literalParserSplitsOnlyConstantElements(testCase)
            % literalParserSplitsOnlyConstantElements Check element splitting against MATLAB's values.
            parse = @omal.MatlabLiteralParser.parse;

            % A sign starts an element only when it touches its number after a separator or white space.
            read = {"[1 -2]", [1 -2]; "[1 +2]", [1 2]; "[1e-2 -3]", [1e-2 -3]; ...
                "[1 ..." + newline + " -2]", [1 -2]; "['a' 'b']", 'ab'; "{'a' 'b'}", {'a', 'b'}; ...
                "{1 -2}", {1, -2}; "[datetime(2025,1,2), NaT]", [datetime(2025, 1, 2), NaT]; ...
                "{matlab.lang.OnOffSwitchState.off}", {matlab.lang.OnOffSwitchState.off}; ...
                "[1,2,]", [1 2]; "[1,2," + newline + "3,4,]", [1 2; 3 4]; "{1,}", {1}};
            for row = 1:size(read, 1)
                [value, isLiteral] = parse(read{row, 1});
                testCase.verifyTrue(isLiteral, read{row, 1});
                testCase.verifyTrue(isequaln(value, read{row, 2}), read{row, 1});
                testCase.verifyClass(value, class(read{row, 2}));
            end

            % Operations, transposes, unsupported numbers, and mixed classes stay source text.
            % An empty datetime without a zero dimension, or with a size MATLAB cannot use, stays source text.
            for source = ["[1 - 2]", "[1-2]", "[2 *3]", "[a'' b]", "[1' 2]", "[- 2]", "[65 'a']", "[1i 2]", ...
                    "[1,,2]", "[,1]", "datetime.empty(1,1)", "[datetime.empty(1,1)]", ...
                    "datetime.empty(0, " + string(repmat('9', 1, 400)) + ")"]
                [~, isLiteral] = parse(source);
                testCase.verifyFalse(isLiteral, source);
            end

            % A data call reads each argument alone, so a subtraction inside one is not two arguments.
            testCase.verifyFalse(yamada.source.InitializationSourceAnalyzer.isLiteralDataCall("double(3 -2)"));
            testCase.verifyTrue(yamada.source.InitializationSourceAnalyzer.isLiteralDataCall("zeros(2, [1 -2])"));
        end

        function literalParserRejectsExpressions(testCase)
            % literalParserRejectsExpressions Keep executable expressions opaque.

            % Confirm parsing never evaluates an expression to discover its value.
            [value, isLiteral] = omal.MatlabLiteralParser.parse( ...
                "loadItems(app)");

            testCase.verifyFalse(isLiteral);
            testCase.verifyEmpty(value);
        end

        function literalEncoderRoundTripsStringArrays(testCase)
            % literalEncoderRoundTripsStringArrays Preserve typed string vectors used by ItemsData.
            % Guarantee and failure mode: shared with literalEncoderRoundTripsEmptyCells.

            original = ["Low", "High"];
            source = omal.LiteralEncoder.encode(original);
            [parsed, isLiteral] = omal.MatlabLiteralParser.parse(source);
            testCase.verifyEqual(source, "[""Low"" ""High""]");
            testCase.verifyTrue(isLiteral);
            testCase.verifyEqual(parsed, original);
        end

        function literalParserRoundTripsInfiniteNumericValues(testCase)
            % literalParserRoundTripsInfiniteNumericValues Preserve documented unbounded UI limits.

            original = [-Inf Inf];
            source = omal.LiteralEncoder.encode(original);
            [parsed, isLiteral] = omal.MatlabLiteralParser.parse(source);
            testCase.verifyEqual(source, "[-Inf Inf]");
            testCase.verifyTrue(isLiteral);
            testCase.verifyEqual(parsed, original);
        end

        function literalParserRoundTripsAllowlistedDateOnlyValues(testCase)
            % literalParserRoundTripsAllowlistedDateOnlyValues Preserve generated calendar dates without eval.

            original = [datetime(2024, 2, 29) datetime(2024, 3, 1)];
            source = omal.LiteralEncoder.encode(original);
            [parsed, isLiteral] = omal.MatlabLiteralParser.parse(source);
            emptySource = omal.LiteralEncoder.encode(datetime.empty(0, 1));
            [emptyDates, isEmptyLiteral] = omal.MatlabLiteralParser.parse(emptySource);
            [missingDate, isMissingLiteral] = omal.MatlabLiteralParser.parse("NaT");
            [invalidDate, isInvalidLiteral] = omal.MatlabLiteralParser.parse( ...
                "datetime(2024, 2, 30)");

            testCase.verifyEqual(source, "[datetime(2024, 2, 29) datetime(2024, 3, 1)]");
            testCase.verifyTrue(isLiteral);
            testCase.verifyEqual(parsed, original);
            testCase.verifyEqual(emptySource, "datetime.empty(0, 1)");
            testCase.verifyTrue(isEmptyLiteral);
            testCase.verifySize(emptyDates, [0 1]);
            testCase.verifyTrue(isMissingLiteral);
            testCase.verifyTrue(isnat(missingDate));
            testCase.verifyFalse(isInvalidLiteral);
            testCase.verifyEmpty(invalidDate);
        end
    end

    methods (Static, Access = private)
        function cases = statementCases()
            % statementCases Read the statement cases of LEXICAL_CASES.md with the reading expected from each.
            arguments (Output)
                cases (1, 1) struct
            end
            root = fileparts(fileparts(fileparts(mfilename("fullpath"))));
            lines = splitlines(string(fileread(fullfile(root, "external", "omal", "resources", "LEXICAL_CASES.md"))));
            cases = struct();

            % A case is a level-four heading followed by a matlab block and a json block whose object braces are left out.
            name = "";
            index = 1;
            while index <= numel(lines)
                line = lines(index);
                if startsWith(line, "#### ")
                    name = extractAfter(line, "#### ");
                elseif any(line == ["```matlab", "```json"]) && name ~= ""
                    closing = index + find(lines(index + 1:end) == "```", 1);
                    block = join(lines(index + 1:closing - 1), newline);
                    if isempty(block), block = ""; end
                    if line == "```matlab"
                        source = block;
                    else
                        expected = jsondecode("{" + block + "}");
                        cases.(name) = LexicalParsingTest.expectedCase(source, expected);
                        name = "";
                    end
                    index = closing;
                end
                index = index + 1;
            end
        end

        function value = expectedCase(source, expected)
            % expectedCase Pair a source with the statements of its decoded json block.
            arguments (Input)
                source (1, 1) string
                expected (1, 1) struct
            end
            arguments (Output)
                value (1, 1) struct
            end
            % Absent fields stay empty, so the test does not check them.
            field = @(key, empty) LexicalParsingTest.fieldOr(expected, key, empty);
            if isfield(expected, "lineEnding") && expected.lineEnding == "CRLF"
                source = replace(source, newline, string(sprintf('\r\n')));
            end
            readings = strings(1, 0);
            attached = field("attached", false(1, 0));
            if ~isempty(attached)
                readings = repmat("", 1, numel(attached));
                readings(attached) = "attached";
            end
            value = statementCase(source, string(field("statements", strings(1, 0))), ...
                field("commands", false(1, 0)), string(field("context", strings(1, 0))), ...
                string(field("blocks", strings(1, 0))), field("terminated", false(1, 0)), readings);
        end

        function value = fieldOr(expected, key, empty)
            % fieldOr Return the json field KEY as a row, or EMPTY when it is absent.
            arguments (Input)
                expected (1, 1) struct
                key (1, 1) string
                empty
            end
            arguments (Output)
                value
            end
            value = empty;
            if isfield(expected, key), value = reshape(expected.(key), 1, []); end
        end
    end
end

function value = statementCase(source, texts, commands, context, blocks, terminated, readings)
% statementCase Pair a source with the statements expected from it.
%   COMMANDS tells which statements use command syntax, CONTEXT gives the
%   blocks open where reading starts, and BLOCKS joins the blocks each
%   statement records with "/". TERMINATED tells which statements end with
%   a separator. READINGS is "attached" for a control body that starts
%   directly after its header, and "" otherwise. An empty COMMANDS, BLOCKS, TERMINATED, or
%   READINGS is not checked.
arguments (Input)
    source (1, 1) string
    texts (1, :) string
    commands (1, :) logical = false(1, 0)
    context (1, :) string = strings(1, 0)
    blocks (1, :) string = strings(1, 0)
    terminated (1, :) logical = false(1, 0)
    readings (1, :) string = strings(1, 0)
end
arguments (Output)
    value (1, 1) struct
end
value = struct("Source", source, "Texts", texts, "Commands", commands, "Context", context, "Blocks", blocks, "Terminated", terminated, "Readings", readings);
end

%{
Copyright (C) 2026 Nobuto Kaitoh

This file is part of yamada.

yamada is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

yamada is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with yamada. If not, see <https://www.gnu.org/licenses/>.
%}
