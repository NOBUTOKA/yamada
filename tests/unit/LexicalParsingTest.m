classdef (TestTags = {'fast', 'parser'}) LexicalParsingTest < matlab.unittest.TestCase
    % LexicalParsingTest Verify non-evaluating source scanning and literals.
    %   This test class covers statement boundaries around quoted text, comments,
    %   continuations, and the conservative literal subset used by source parsing.

    methods (Test)
        % Guarantee: encoded literals parse back to equal values of the same class and shape.
        % Failure mode: an edit writes source that reparses differently, such as cell(0,2) as {}, strings as char, Inf as a name, or dates with time.
        function literalEncoderRoundTripsEmptyCells(testCase)
            % literalEncoderRoundTripsEmptyCells Preserve canonical empty cells and nested cell elements.
            original = {};
            source = yamada.source.LiteralEncoder.encode(original);
            [parsed, isLiteral] = yamada.source.MatlabLiteralParser.parse(source);
            testCase.verifyEqual(source, "{}");
            testCase.verifyTrue(isLiteral);
            testCase.verifyEqual(parsed, original);
            nested = {{}, "value"};
            [parsed, isLiteral] = yamada.source.MatlabLiteralParser.parse( ...
                yamada.source.LiteralEncoder.encode(nested));
            testCase.verifyTrue(isLiteral);
            testCase.verifyEqual(parsed, nested);
            testCase.verifyError(@() yamada.source.LiteralEncoder.encode(cell(0, 2)), ...
                "yamada:LiteralEncoder:UnsupportedValue");
        end

        % Guarantee: statement scanning respects quotes, comments, and continuations.
        % Failure mode: a semicolon in a string or a continued line splits a statement, so later spans and edits target the wrong text.
        function scannerIgnoresQuotedDelimitersAndComments(testCase)
            % scannerIgnoresQuotedDelimitersAndComments Check lexical boundaries.

            % Include semicolons and percent signs that must remain inside text.
            source = "app.Label.Text = 'a; % b'; % ignored" + newline + ...
                "app.Value = [1 2; 3 4];";
            statements = yamada.source.MatlabLexicalScanner.splitStatements(source);

            testCase.verifyEqual(numel(statements), 2);
            testCase.verifyEqual(statements(1).Text, ...
                "app.Label.Text = 'a; % b'");
            testCase.verifyEqual(statements(2).Text, ...
                "app.Value = [1 2; 3 4]");
            testCase.verifyGreaterThan(statements(2).Span.StartOffset, ...
                statements(1).Span.EndOffset);

            % A statement ended by a CRLF line break stops before the CR.
            source = "app.Value = 1" + sprintf('\r\n') + "app.Other = 2";
            statements = yamada.source.MatlabLexicalScanner.splitStatements(source);
            testCase.verifyEqual(numel(statements), 2);
            testCase.verifyEqual(statements(1).Span.EndOffset, strlength("app.Value = 1"));

            % A top-level comma separates statements, also in command syntax, and stays in the span;
            % commas inside brackets, parentheses, or text do not.
            source = "app.Value = [1, 2], app.Text = 'a, b', axis equal, max(1, 2)";
            statements = yamada.source.MatlabLexicalScanner.splitStatements(source);
            testCase.verifyEqual([statements.Text], ...
                ["app.Value = [1, 2]", "app.Text = 'a, b'", "axis equal", "max(1, 2)"]);
            testCase.verifyEqual(statements(1).Span.EndOffset, strlength("app.Value = [1, 2],"));

            % A quote after a transpose is another transpose, so it neither opens text nor swallows
            % the following statements.
            source = "x=a''; y=4;" + newline + "z=a.''; w=a''';" + newline + "v=5";
            statements = yamada.source.MatlabLexicalScanner.splitStatements(source);
            testCase.verifyEqual([statements.Text], ["x=a''", "y=4", "z=a.''", "w=a'''", "v=5"]);
        end

        function scannerKeepsBalancedContinuationAsOneStatement(testCase)
            % scannerKeepsBalancedContinuationAsOneStatement Check continuation.

            % Keep a callback expression intact without attempting to interpret it.
            source = "app.Button.ButtonPushedFcn = ..." + ...
                newline + "    @app.Callback;";
            statements = yamada.source.MatlabLexicalScanner.splitStatements(source);

            testCase.verifyEqual(numel(statements), 1);
            testCase.verifySubstring(statements.Text, "@app.Callback");
            testCase.verifySubstring(statements.Text, "@app.Callback");
            testCase.verifyFalse(contains(statements.Text, "..."));

            % Text after an ellipsis is ignored as MATLAB does, and the code before it continues.
            source = "app.Value = 1 + ... first term" + newline + "    2;";
            statements = yamada.source.MatlabLexicalScanner.splitStatements(source);
            testCase.verifyEqual(numel(statements), 1);
            testCase.verifyEqual(statements.Text, "app.Value = 1 +      2");
        end

        % Guarantee: only allowlisted literal forms are parsed as values; everything else stays opaque.
        % Failure mode: the parser evaluates or accepts a function call, breaking the no-arbitrary-code invariant, or rejects a documented literal.
        function literalParserAcceptsSafeValuesWithoutEvaluation(testCase)
            % literalParserAcceptsSafeValuesWithoutEvaluation Check safe literals.

            % Parse representative values that the source generator can round-trip.
            [matrix, isMatrix] = yamada.source.MatlabLiteralParser.parse("[1 2; 3 4]");
            [items, isItems] = yamada.source.MatlabLiteralParser.parse( ...
                "{'Add', 'Subtract'}");
            [stringItems, isStringItems] = yamada.source.MatlabLiteralParser.parse( ...
                '["Add", "Subtract"]');
            [stringLines, isStringLines] = yamada.source.MatlabLiteralParser.parse( ...
                '["First"; "Second"]');
            [logicalValues, isLogicalValues] = yamada.source.MatlabLiteralParser.parse( ...
                "[true false true]");
            [text, isText] = yamada.source.MatlabLiteralParser.parse("'It''s ready'");
            [emptyCharacters, isEmptyCharacters] = yamada.source.MatlabLiteralParser.parse("''");
            [emptyArray, isEmptyArray] = yamada.source.MatlabLiteralParser.parse("[]");
            [characters, isCharacters] = yamada.source.MatlabLiteralParser.parse("['ab'; 'cd']");
            [infiniteValues, isInfiniteValues] = yamada.source.MatlabLiteralParser.parse("[-Inf Inf]");
            [notANumber, isNotANumber] = yamada.source.MatlabLiteralParser.parse("NaN");
            [lowerInfinity, isLowerInfinity] = yamada.source.MatlabLiteralParser.parse("inf");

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

        function literalParserRejectsExpressions(testCase)
            % literalParserRejectsExpressions Keep executable expressions opaque.

            % Confirm parsing never evaluates an expression to discover its value.
            [value, isLiteral] = yamada.source.MatlabLiteralParser.parse( ...
                "loadItems(app)");

            testCase.verifyFalse(isLiteral);
            testCase.verifyEmpty(value);
        end

        function literalEncoderRoundTripsStringArrays(testCase)
            % literalEncoderRoundTripsStringArrays Preserve typed string vectors used by ItemsData.
            % Guarantee and failure mode: shared with literalEncoderRoundTripsEmptyCells.

            original = ["Low", "High"];
            source = yamada.source.LiteralEncoder.encode(original);
            [parsed, isLiteral] = yamada.source.MatlabLiteralParser.parse(source);
            testCase.verifyEqual(source, "[""Low"" ""High""]");
            testCase.verifyTrue(isLiteral);
            testCase.verifyEqual(parsed, original);
        end

        function literalParserRoundTripsInfiniteNumericValues(testCase)
            % literalParserRoundTripsInfiniteNumericValues Preserve documented unbounded UI limits.

            original = [-Inf Inf];
            source = yamada.source.LiteralEncoder.encode(original);
            [parsed, isLiteral] = yamada.source.MatlabLiteralParser.parse(source);
            testCase.verifyEqual(source, "[-Inf Inf]");
            testCase.verifyTrue(isLiteral);
            testCase.verifyEqual(parsed, original);
        end

        function literalParserRoundTripsAllowlistedDateOnlyValues(testCase)
            % literalParserRoundTripsAllowlistedDateOnlyValues Preserve generated calendar dates without eval.

            original = [datetime(2024, 2, 29) datetime(2024, 3, 1)];
            source = yamada.source.LiteralEncoder.encode(original);
            [parsed, isLiteral] = yamada.source.MatlabLiteralParser.parse(source);
            emptySource = yamada.source.LiteralEncoder.encode(datetime.empty(0, 1));
            [emptyDates, isEmptyLiteral] = yamada.source.MatlabLiteralParser.parse(emptySource);
            [missingDate, isMissingLiteral] = yamada.source.MatlabLiteralParser.parse("NaT");
            [invalidDate, isInvalidLiteral] = yamada.source.MatlabLiteralParser.parse( ...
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
