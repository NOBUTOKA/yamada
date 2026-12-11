classdef MatlabLexicalScannerTest < matlab.unittest.TestCase
    % MatlabLexicalScannerTest Verify the positions, brackets, and tokens the scanner reports.
    %   These tests cover omal's own representation: spans and code offsets, bracket pairs, and source with unterminated text or mismatched brackets.

    methods (Test)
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

        % Guarantee: tokens keep quoted text whole and pair brackets.
        % Failure mode: a declaration, attribute, or literal reader splits inside quoted text, opens text at a transpose, or reads past an unmatched bracket.
        function tokenizerSeparatesQuotedTextTransposesAndBrackets(testCase)
            % tokenizerSeparatesQuotedTextTransposesAndBrackets Check quoted text, bracket pairs, and unpaired brackets.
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

            % A newline inside brackets is a token, and a continuation is not one.
            tokens = scanner("[1" + newline + "4 ... it's" + newline + " -5]");
            testCase.verifyEqual(nnz(tokens.Kind == "newline"), 1);
            testCase.verifyEqual(tokens.Partner(1), numel(tokens.Kind));

            % Unterminated text and mismatched brackets leave brackets unpaired.
            tokens = scanner("(a, 'b)");
            testCase.verifyEqual(tokens.Kind, ["(", "identifier", ",", "unterminated"]);
            testCase.verifyEqual(tokens.Partner(1), 0);
            testCase.verifyEqual(scanner("(]").Partner, [0 0]);
            testCase.verifyEqual(scanner("{f(x])}").Partner, zeros(1, 7));
        end

        % Guarantee: tokenizeText reads text with leading white space, several statements, same-line control bodies, or any MATLAB line ending as splitStatements reads the same code.
        % Failure mode: a keyword that starts a statement after leading white space, a separator, or a control header is taken for an operand, so its quote becomes a transpose and the text runs on, or a line ending other than LF inside brackets is not read as exactly one row break.
        function tokenizerReadsTextAsStatements(testCase)
            % tokenizerReadsTextAsStatements Check keywords at each statement start and row breaks at each line ending.
            scanner = @omal.MatlabLexicalScanner.tokenizeText;
            testCase.verifyEqual(scanner("  if'('; v = 2; end").Kind, ...
                ["identifier", "characters", ";", "identifier", "=", "number", ";", "identifier"]);
            testCase.verifyEqual(scanner("x = 1;if'('; x=2; end").Kind, ...
                ["identifier", "=", "number", ";", "identifier", "characters", ";", "identifier", "=", "number", ";", "identifier"]);
            testCase.verifyEqual(scanner("if true if'a;b', y=1; end; end").Kind, ...
                ["identifier", "identifier", "identifier", "characters", ",", "identifier", "=", "number", ";", "identifier", ";", "identifier"]);
            % Inside brackets a separator starts no statement, so end there is an operand.
            testCase.verifyEqual(scanner("a([1;end'])").Kind, ["identifier", "(", "[", "number", ";", "identifier", "transpose", "]", ")"]);
            for ending = {char(13), [char(10) char(13)], [char(13) char(10)], char(11), char(12)}
                testCase.verifyEqual(scanner("[1" + ending{1} + "2]").Kind, ["[", "number", "newline", "number", "]"]);
            end
        end
    end
end

%{
Copyright (C) 2026 Nobuto Kaitoh

This file is part of omal.

omal is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

omal is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with omal. If not, see <https://www.gnu.org/licenses/>.
%}
