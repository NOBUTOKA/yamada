classdef LiteralEncoderTest < matlab.unittest.TestCase
    % LiteralEncoderTest Verify that encoded values read back unchanged.
    %   Each value LiteralEncoder writes is parsed by MatlabLiteralParser back to an equal value of the same class and shape.

    methods (Test)
        % Guarantee: encoded literals parse back to equal values of the same class and shape.
        % Failure mode: an edit writes source that reparses differently, such as strings as char, Inf as a name, or dates with time.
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
        end

        % Guarantee: each supported value is encoded in a form that MATLAB evaluates to the same class, size, and characters, and that parses back to it.
        % Failure mode: int8(5) is written as 5, a 1-by-0 char as '', a large integer through double, or a line break inside quotes, which is a syntax error.
        function encodedTextKeepsClassSizeAndCharacters(testCase)
            % encodedTextKeepsClassSizeAndCharacters Check the texts whose values were verified in MATLAB.
            %   The expected texts were evaluated in R2023a and R2026b and gave the values beside them.
            state = matlab.lang.OnOffSwitchState.on;
            large = int64(9007199254740992) + int64(1);
            cases = {int8(5), "int8(5)"; uint8([1 2; 3 4]), "uint8([1 2;3 4])"; ...
                [large int64(-1)], "[int64(9007199254740993) int64(-1)]"; ...
                intmax("uint64"), "uint64(18446744073709551615)"; ...
                single(0.1), "single(0.1)"; single(pi), "single(3.1415927)"; ...
                zeros(0, 3), "double.empty(0, 3)"; false(0, 0), "logical.empty(0, 0)"; ...
                strings(0, 2), "string.empty(0, 2)"; char(zeros(1, 0)), "char.empty(1, 0)"; ...
                cell(1, 0), "cell.empty(1, 0)"; {1; 'a'}, "{1; 'a'}"; ...
                {datetime.empty(0, 1)}, "{datetime.empty(0, 1)}"; ...
                [state; state], "[matlab.lang.OnOffSwitchState.on; matlab.lang.OnOffSwitchState.on]"; ...
                ['a' newline 'b'], "['a' char(10) 'b']"; char([13 10]), "char([13 10])"; ...
                ['a' char(0); 'cd'], "['a' char(0); 'cd']"; ...
                ["a" + newline, "c"], "[string(['a' char(10)]) ""c""]"; ...
                char([8238 55296]), "char([8238 55296])"; ...
                char([55357 56832]), "'" + char([55357 56832]) + "'"; ...
                string(missing), "string(missing)"};
            for row = 1:size(cases, 1)
                text = omal.LiteralEncoder.encode(cases{row, 1});
                testCase.verifyEqual(text, cases{row, 2});
                [value, isLiteral] = omal.MatlabLiteralParser.parse(text);
                testCase.verifyTrue(isLiteral, text);
                testCase.verifyEqual(value, cases{row, 1}, text);
            end
        end

        % Guarantee: a value that no supported form represents exactly raises omal:LiteralEncoder:UnsupportedValue.
        % Failure mode: the imaginary part, the time of day, or the time zone is dropped, or another error escapes.
        function unsupportedValuesAreRefused(testCase)
            % unsupportedValuesAreRefused Check values outside the supported classes and shapes.
            values = {1i, ones(2, 2, 2), datetime(2026, 1, 1, 12, 0, 0), ...
                datetime(2026, 1, 1, TimeZone="UTC"), struct(), {1i}};
            for index = 1:numel(values)
                testCase.verifyError(@() omal.LiteralEncoder.encode(values{index}), ...
                    "omal:LiteralEncoder:UnsupportedValue");
            end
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
