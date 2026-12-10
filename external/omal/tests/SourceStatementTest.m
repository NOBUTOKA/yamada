classdef SourceStatementTest < matlab.unittest.TestCase
    % SourceStatementTest Verify the positions a statement keeps and how it moves with its source.
    %   These tests cover SourceStatement and the SourceSpan ranges it holds:
    %   code offsets, relocation, replaced text, and the blocks after it.

    methods (Test)
        % Guarantee: each code unit of a statement maps to its source unit, and the map follows the statement when it moves.
        % Failure mode: an edit after a statement moved by an earlier edit writes at the old position.
        function codeOffsetsFollowTheSpan(testCase)
            % codeOffsetsFollowTheSpan Check CodeOffsets before and after withSpan and withSpans.
            source = "x = 1; % note" + newline + "y = [2 ..." + newline + "   3];";
            statements = omal.MatlabLexicalScanner.splitStatements(source);
            second = statements(2);
            code = char(source);
            testCase.verifyEqual(second.Text, "y = [2     3]");
            testCase.verifyTrue(all(code(second.CodeOffsets) == char(second.Text) | char(second.Text) == ' '));

            % Moving the statement by four units moves every offset by four.
            moved = second.withSpan(omal.SourceSpan(second.Span.StartOffset + 4, second.Span.EndOffset + 4));
            testCase.verifyEqual(moved.CodeOffsets, second.CodeOffsets + 4);
            testCase.verifyEqual(moved.Text, second.Text);
            spans = {omal.SourceSpan(101, 100 + statements(1).Span.EndOffset - statements(1).Span.StartOffset), moved.Span};
            relocated = statements.withSpans(spans);
            testCase.verifyEqual(relocated(1).CodeOffsets, statements(1).CodeOffsets + 100 - statements(1).Span.StartOffset + 1);
            testCase.verifyEqual(relocated(2).CodeOffsets, moved.CodeOffsets);

            % A span of another length means the text changed, which withSpan refuses.
            testCase.verifyError(@() second.withSpan(omal.SourceSpan(1, 2)), "omal:SourceStatement:ChangedSyntax");
        end

        % Guarantee: replacing a statement's text keeps how it was read, and offsets must cover the new text.
        % Failure mode: a literal edit turns a statement in command syntax into one in function syntax, or loses its terminator.
        function replacedTextKeepsTheReading(testCase)
            % replacedTextKeepsTheReading Check withText and the offsets the constructor accepts.
            statements = omal.MatlabLexicalScanner.splitStatements("function f" + newline + "disp a;" + newline + "end");
            command = statements(2);
            testCase.assertGreaterThan(command.CommandStart, 0);
            replaced = command.withText("disp b", omal.SourceSpan(20, 26), 20:25);
            testCase.verifyEqual(replaced.Text, "disp b");
            testCase.verifyEqual(replaced.CodeOffsets, 20:25);
            testCase.verifyEqual(replaced.Blocks, command.Blocks);
            testCase.verifyEqual(replaced.CommandStart, command.CommandStart);
            testCase.verifyEqual(replaced.Terminated, command.Terminated);
            testCase.verifyEqual(replaced.Attached, command.Attached);
            testCase.verifyError(@() command.withText("disp b", omal.SourceSpan(20, 26), 20:24), ...
                "omal:SourceStatement:InvalidOffsets");
        end

        % Guarantee: the blocks after a statement are those its keyword opens or closes, so reading can resume there.
        % Failure mode: a reader that resumes after a statement reads the next one in the wrong block, for example as a declaration.
        function blocksAfterFollowTheKeyword(testCase)
            % blocksAfterFollowTheKeyword Check blocksAfter for opening, closing, and other statements.
            statements = omal.MatlabLexicalScanner.splitStatements(join(["methods", "function f", "x = 1;", "end", "end"], newline), "classdef");
            testCase.verifyEqual(statements(1).blocksAfter(), ["classdef", "methods"]);
            % The first executable statement moves reading from the function's declarations to its body.
            testCase.verifyEqual(statements(3).blocksAfter(), ["classdef", "methods", "function-body"]);
            for index = 1:numel(statements) - 1
                testCase.verifyEqual(statements(index).blocksAfter(), statements(index + 1).Blocks);
            end
            testCase.verifyEqual(statements(end).blocksAfter(), "classdef");
        end

        % Guarantee: a range holds whole, nonnegative offsets that do not run backward.
        % Failure mode: a computed range with a fractional or reversed offset is stored and an edit cuts the wrong text.
        function spansRejectInvalidRanges(testCase)
            % spansRejectInvalidRanges Check the offsets SourceSpan accepts.
            span = omal.SourceSpan(3, 3);
            testCase.verifyEqual([span.StartOffset span.EndOffset], [3 3]);
            testCase.verifyClass(omal.SourceSpan(int32(1), int32(2)).EndOffset, "double");
            testCase.verifyError(@() omal.SourceSpan(-1, 2), ?MException);
            testCase.verifyError(@() omal.SourceSpan(3, 2), ?MException);
            testCase.verifyError(@() omal.SourceSpan(1.5, 2), ?MException);
            testCase.verifyError(@() omal.SourceSpan([1 2], 3), ?MException);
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
