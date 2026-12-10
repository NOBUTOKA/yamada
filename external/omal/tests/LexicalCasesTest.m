classdef LexicalCasesTest < matlab.unittest.TestCase
    % LexicalCasesTest Check omal's reading against every case of LEXICAL_CASES.md.
    %   Each case records how MATLAB reads a source; these tests read the same source with omal and compare.

    properties (TestParameter)
        % statementCase - Sources from LEXICAL_CASES.md, whose statement boundaries were observed in MATLAB R2023a and R2026b.
        statementCase = LexicalCasesTest.statementCases()
        % tokenCase - Statements from LEXICAL_CASES.md with the token kinds or command arguments expected from each.
        tokenCase = LexicalCasesTest.readCases("Tokens")
    end

    methods (Test)
        % Guarantee: statements split where MATLAB R2023a and R2026b end them, with code offsets into the source, and the block structure nests each statement in the blocks the scanner records.
        % Failure mode: a comment or command form hides or merges later statements, so components after it are not read or a rename misses or invents references, or a class member is read in the wrong block.
        function scannerSplitsStatementsAsMatlab(testCase, statementCase)
            % scannerSplitsStatementsAsMatlab Compare statement texts with the observed boundaries.
            statements = omal.MatlabLexicalScanner.splitStatements(statementCase.Source, statementCase.Context, ...
                FileOmitsFunctionEnds=statementCase.FileOmitsFunctionEnds);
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

        % Guarantee: a statement's tokens tell transposes from text and skip comments as MATLAB does, and each argument of a statement in command syntax is one token, split where MATLAB splits the arguments it passes.
        % Failure mode: a reader takes a word inside text or a command argument for code, or a transpose for text, so a rename or an effect check acts on the wrong text.
        function statementTokensMatchMatlab(testCase, tokenCase)
            % statementTokensMatchMatlab Compare token kinds and command arguments with LEXICAL_CASES.md.
            statement = omal.MatlabLexicalScanner.splitStatements(tokenCase.Source);
            testCase.assertNumElements(statement, 1);
            tokens = statement.tokens();
            expected = tokenCase.Expected;
            if isfield(expected, "tokens")
                testCase.verifyEqual(tokens.Kind, string(reshape(expected.tokens, 1, [])));
            end
            if isfield(expected, "arguments")
                expectedArguments = string(reshape(expected.arguments, 1, []));
                testCase.verifyEqual(tokens.Kind, ["identifier" repmat("command-argument", 1, numel(expectedArguments))]);
                passed = arrayfun(@(k) extractBetween(statement.Text, tokens.Start(k), tokens.Stop(k)), 2:numel(tokens.Kind));
                testCase.verifyEqual(passed, expectedArguments);
            end
        end
    end

    methods (Static, Access = private)
        function cases = statementCases()
            % statementCases Read the statement cases of LEXICAL_CASES.md with the reading expected from each.
            arguments (Output)
                cases (1, 1) struct
            end
            cases = LexicalCasesTest.readCases("Statements");
            for name = string(fieldnames(cases))'
                cases.(name) = LexicalCasesTest.expectedCase(cases.(name).Source, cases.(name).Expected);
            end
        end

        function cases = readCases(section)
            % readCases Read the cases of one section of LEXICAL_CASES.md as sources with their decoded json blocks.
            arguments (Input)
                section (1, 1) string
            end
            arguments (Output)
                cases (1, 1) struct
            end
            root = fileparts(fileparts(mfilename("fullpath")));
            lines = splitlines(string(fileread(fullfile(root, "resources", "LEXICAL_CASES.md"))));
            cases = struct();

            % A case is a level-four heading followed by a matlab block and a json block whose object braces are left out.
            current = "";
            name = "";
            index = 1;
            while index <= numel(lines)
                line = lines(index);
                if startsWith(line, "## ")
                    current = extractAfter(line, "## ");
                elseif startsWith(line, "#### ") && current == section
                    name = extractAfter(line, "#### ");
                elseif any(line == ["```matlab", "```json"]) && name ~= ""
                    closing = index + find(lines(index + 1:end) == "```", 1);
                    block = join(lines(index + 1:closing - 1), newline);
                    if isempty(block), block = ""; end
                    if line == "```matlab"
                        source = block;
                    else
                        cases.(name) = struct("Source", source, "Expected", jsondecode("{" + block + "}"));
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
            field = @(key, empty) LexicalCasesTest.fieldOr(expected, key, empty);
            if isfield(expected, "lineEnding")
                % Each name lists the code units of one line ending.
                endings = struct("CRLF", [13 10], "LFCR", [10 13], "CR", 13, "VT", 11, "FF", 12);
                source = replace(source, newline, string(char(endings.(expected.lineEnding))));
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
            value.FileOmitsFunctionEnds = isfield(expected, "fileOmitsFunctionEnds") && expected.fileOmitsFunctionEnds;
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
