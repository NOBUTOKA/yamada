classdef SourceBlocksTest < matlab.unittest.TestCase
    % SourceBlocksTest Verify the block structure, names, and attribute lists that SourceBlocks reports.
    %   These tests read class and function sources whose blocks MATLAB
    %   accepts, and sources with an end too many or a block left open.

    methods (Test)
        % Guarantee: each block records its kind, the statements that open and close it, and its parent, and each statement its innermost block.
        % Failure mode: a reader places a method in the wrong block or misses where a block ends, so an edit lands outside the member it targets.
        function blocksNestAndCloseWhereStatementsSay(testCase)
            % blocksNestAndCloseWhereStatementsSay Check kinds, parents, open and close statements, and innermost blocks.
            source = join(["classdef C", "properties", "A", "end", "methods", "function f(obj)", ...
                "if true", "x = 1;", "end", "end", "end", "end"], newline);
            structure = SourceBlocksTest.analyze(source);
            testCase.verifyTrue(structure.Valid);
            testCase.verifyEqual([structure.Blocks.Kind], ["classdef", "properties", "methods", "function", "if"]);
            testCase.verifyEqual([structure.Blocks.Open], [1 2 5 6 7]);
            testCase.verifyEqual([structure.Blocks.Close], [12 4 11 10 9]);
            testCase.verifyEqual([structure.Blocks.Parent], [0 1 1 3 4]);
            % An opening statement belongs to the enclosing block, and an end to the block it closes.
            testCase.verifyEqual(structure.Innermost, [0 1 2 2 1 3 4 5 5 4 3 1]);
        end

        % Guarantee: blocks open where reading starts come first, with no opening statement.
        % Failure mode: a member read on its own loses its class and methods blocks, so its kind or attributes are misread.
        function blocksOpenBeforeTheFirstStatementHaveNoOpener(testCase)
            % blocksOpenBeforeTheFirstStatementHaveNoOpener Check blocks taken from the context of the first statement.
            statements = omal.MatlabLexicalScanner.splitStatements("function f(obj)" + newline + "end", ["classdef", "methods"]);
            structure = omal.SourceBlocks.analyze(statements);
            testCase.verifyEqual([structure.Blocks.Kind], ["classdef", "methods", "function"]);
            testCase.verifyEqual([structure.Blocks.Open], [0 0 1]);
            testCase.verifyEqual([structure.Blocks.Parent], [0 1 2]);
            testCase.verifyEqual(structure.Innermost, [2 3]);
            % The context blocks are never closed by these statements, which is not an error.
            testCase.verifyTrue(structure.Valid);
        end

        % Guarantee: in a file that omits function ends, each function ends at the next one or at the end of the file without making the structure invalid, also when reading starts inside a function.
        % Failure mode: the second function is read as nested in the first, so its parent is wrong and the file is reported invalid with its functions left open.
        function functionsWithoutEndEndAtTheNextFunction(testCase)
            % functionsWithoutEndEndAtTheNextFunction Check function blocks of a file that omits their ends.
            source = join(["function a", "x = 1;", "function b", "if true", "y = 2;", "end"], newline);
            statements = omal.MatlabLexicalScanner.splitStatements(source, FileOmitsFunctionEnds=true);
            structure = omal.SourceBlocks.analyze(statements);
            testCase.verifyTrue(structure.Valid);
            testCase.verifyEqual([structure.Blocks.Kind], ["function", "function", "if"]);
            testCase.verifyEqual([structure.Blocks.Close], [0 0 6]);
            testCase.verifyEqual([structure.Blocks.Parent], [0 0 2]);
            testCase.verifyEqual(structure.Innermost, [0 1 0 2 3 3]);
            % Read as a file whose functions end with end, the same source leaves both open.
            testCase.verifyFalse(omal.SourceBlocks.analyze(omal.MatlabLexicalScanner.splitStatements(source)).Valid);

            % Reading that starts inside a function ends it at the next function.
            statements = omal.MatlabLexicalScanner.splitStatements("x = 1;" + newline + "function b", "function-body", ...
                FileOmitsFunctionEnds=true);
            structure = omal.SourceBlocks.analyze(statements);
            testCase.verifyTrue(structure.Valid);
            testCase.verifyEqual([structure.Blocks.Parent], [0 0]);
            testCase.verifyEqual(structure.Innermost, [1 0]);
            testCase.verifyEmpty(statements(2).Blocks);
            testCase.verifyEqual(statements(2).blocksAfter(), "function");
        end

        % Guarantee: control blocks open at the top of a script as they do in a function body.
        % Failure mode: the end of an if in a script is taken for an end too many, so the whole script is reported invalid.
        function controlBlocksOpenAtTheTopOfAScript(testCase)
            % controlBlocksOpenAtTheTopOfAScript Check blocks of a script without functions.
            source = join(["if true", "switch x", "case 1", "y = 1;", "otherwise", "end", "end", "for k = 1:2", "end", "x = 2;"], newline);
            structure = SourceBlocksTest.analyze(source);
            testCase.verifyTrue(structure.Valid);
            testCase.verifyEqual([structure.Blocks.Kind], ["if", "switch", "for"]);
            testCase.verifyEqual([structure.Blocks.Close], [7 6 9]);
            testCase.verifyEqual(structure.Innermost, [0 1 2 2 2 2 1 0 3 0]);
        end

        % Guarantee: an end without a block and a block left open make the structure invalid and name the statement at fault.
        % Failure mode: a reader trusts the blocks of source whose ends do not match, so it edits the wrong member.
        function unmatchedEndsAndOpenBlocksAreReported(testCase)
            % unmatchedEndsAndOpenBlocksAreReported Check Unmatched, Unresolved, and Valid.
            structure = SourceBlocksTest.analyze(join(["function f", "x = 1;", "end", "end"], newline));
            testCase.verifyEqual(structure.Unmatched, 4);
            testCase.verifyEqual(structure.Unresolved, 4);
            testCase.verifyFalse(structure.Valid);

            % The last block opened and left open is the one reported.
            structure = SourceBlocksTest.analyze(join(["function f", "while x", "if y", "z = 1;", "end"], newline));
            testCase.verifyEqual(structure.Unmatched, 0);
            testCase.verifyEqual(structure.Unresolved, 2);
            testCase.verifyFalse(structure.Valid);
            testCase.verifyEqual([structure.Blocks.Close], [0 0 5]);
        end

        % Guarantee: an attribute list is split into names, negations, and value texts, with commas inside a value kept in it.
        % Failure mode: a reader takes a methods block with Static = false for a static one, or splits a cell of classes into attributes.
        function attributeListsAreSplitIntoEntries(testCase)
            % attributeListsAreSplitIntoEntries Check the entries of classdef, properties, and methods lists.
            source = join(["classdef (Sealed, ~Hidden) C < handle", ...
                "properties (SetAccess = {?A, ?B}, Dependent)", "end", ...
                "methods (Access = private, Static = false)", "end", "methods", "end", "end"], newline);
            structure = SourceBlocksTest.analyze(source);
            testCase.verifyTrue(all([structure.Blocks.AttributesRead]));

            classAttributes = structure.Blocks(1).Attributes;
            testCase.verifyEqual([classAttributes.Name], ["Sealed", "Hidden"]);
            testCase.verifyEqual([classAttributes.Negated], [false true]);
            testCase.verifyEqual([classAttributes.Value], ["", ""]);
            testCase.verifyEqual(structure.Blocks(1).Name, "C");

            propertyAttributes = structure.Blocks(2).Attributes;
            testCase.verifyEqual([propertyAttributes.Name], ["SetAccess", "Dependent"]);
            testCase.verifyEqual([propertyAttributes.Value], ["{?A, ?B}", ""]);

            methodAttributes = structure.Blocks(3).Attributes;
            testCase.verifyEqual([methodAttributes.Name], ["Access", "Static"]);
            testCase.verifyEqual([methodAttributes.Value], ["private", "false"]);
            testCase.verifyEmpty(structure.Blocks(4).Attributes);
        end

        % Guarantee: a list that is not a sequence of optionally negated names with optional values is reported as not read.
        % Failure mode: a reader acts on a partial list, such as one that drops an attribute it could not split.
        function unreadableAttributeListsAreReported(testCase)
            % unreadableAttributeListsAreReported Check AttributesRead for lists omal does not split.
            for header = ["methods (~Static = true)", "methods (Access = private) x", "properties (1)"]
                structure = SourceBlocksTest.analyze(join(["classdef C", header, "end", "end"], newline));
                testCase.verifyFalse(structure.Blocks(2).AttributesRead, header);
                testCase.verifyEmpty(structure.Blocks(2).Attributes, header);
            end
        end

        % Guarantee: a function block records its declared name after any outputs, with an accessor prefix written without white space.
        % Failure mode: a reader takes an output for the name, or misses get.Value written with spaces, so it edits or renames the wrong method.
        function functionNamesAreReadAfterOutputs(testCase)
            % functionNamesAreReadAfterOutputs Check Name and NameToken of function blocks.
            headers = ["function f", "function f(x)", "function out = f(x)", "function [a, b] = f(x)", ...
                "function[a] = f", "function v = get.Value(obj)", "function v = get . Value(obj)", "function set.Value(obj, v)"];
            names = ["f", "f", "f", "f", "f", "get.Value", "get.Value", "set.Value"];
            for index = 1:numel(headers)
                statements = omal.MatlabLexicalScanner.splitStatements(headers(index) + newline + "end");
                structure = omal.SourceBlocks.analyze(statements);
                block = structure.Blocks(1);
                testCase.verifyEqual(block.Name, names(index), headers(index));
                % NameToken points at the first token of the name in the opening statement.
                tokens = statements(1).tokens();
                first = extractBetween(statements(1).Text, tokens.Start(block.NameToken), tokens.Stop(block.NameToken));
                testCase.verifyEqual(first, extractBefore(names(index) + ".", "."), headers(index));
            end
        end
    end

    methods (Static, Access = private)
        function structure = analyze(source)
            % analyze Split SOURCE into statements and return their block structure.
            arguments (Input)
                source (1, 1) string
            end
            arguments (Output)
                structure (1, 1) omal.SourceBlocks
            end
            structure = omal.SourceBlocks.analyze(omal.MatlabLexicalScanner.splitStatements(source));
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
