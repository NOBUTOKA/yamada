classdef MatlabLiteralParserTest < matlab.unittest.TestCase
    % MatlabLiteralParserTest Verify which literals are read as values without evaluation.
    %   Allowlisted literal forms are read as values; everything else stays source text.

    methods (Test)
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

        % Guarantee: Inf and NaN are read only in the spellings MATLAB defines: Inf, inf, NaN, and nan.
        % Failure mode: INF, inF, or Nan is read as a constant, although MATLAB reads it as another name, so a value the source never had is reported.
        function constantNamesAreCaseSensitive(testCase)
            % constantNamesAreCaseSensitive Check that other spellings of Inf and NaN stay source text.
            for source = ["INF", "inF", "NAN", "Nan", "-INF", "[1 NAN]", "{Nan}"]
                [~, isLiteral] = omal.MatlabLiteralParser.parse(source);
                testCase.verifyFalse(isLiteral, source);
            end
            [value, isLiteral] = omal.MatlabLiteralParser.parse("[-inf nan]");
            testCase.verifyTrue(isLiteral);
            testCase.verifyTrue(isequaln(value, [-Inf NaN]));
        end

        % Guarantee: a bracket of constants is split into the elements MATLAB builds, and a bracket holding any operation stays source text.
        % Failure mode: [1-2] is read as [1 -2], ['a' 'b'] as a quoted fragment, [1,2,] as an expression, or [datetime.empty(1,1)] aborts loading, so an edit rewrites a value the app never had.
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
        end

        function literalParserRejectsExpressions(testCase)
            % literalParserRejectsExpressions Keep executable expressions opaque.

            % Confirm parsing never evaluates an expression to discover its value.
            [value, isLiteral] = omal.MatlabLiteralParser.parse( ...
                "loadItems(app)");

            testCase.verifyFalse(isLiteral);
            testCase.verifyEmpty(value);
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
