classdef (TestTags = {'fast', 'inspector'}) InspectorValueFormatterTest < matlab.unittest.TestCase
    % InspectorValueFormatterTest Verify safe display text for property inspector values.
    %   These tests ensure unsupported literals remain visible without being
    %   evaluated or passed through the source generator's literal subset.

    methods (Test)
        % Guarantee: inspector text shows literals as MATLAB source and expressions verbatim.
        % Failure mode: formatting evaluates a source expression or drops literal quoting, executing or misrepresenting user code.
        function encodesSupportedLiteral(testCase)
            % encodesSupportedLiteral Render a supported scalar through LiteralEncoder.

            % Keep source-safe scalar display unchanged.
            entry = yamada.model.PropertyEntry("Text", "Button");
            text = yamada.ui.InspectorValueFormatter.format(entry);
            testCase.verifyEqual(text, """Button""");
        end

        function preservesSourceExpression(testCase)
            % preservesSourceExpression Display source-backed values without evaluation.

            % Preserve the parser's source text as the existing inspector contract.
            source = strjoin(["classdef ExpressionFixture < handle", "properties", "UIFigure", "Label", "end", ...
                "methods", "function app = ExpressionFixture", "createComponents(app);", "end", ...
                "function createComponents(app)", "app.UIFigure = uifigure(Visible='off');", ...
                "app.Label = uilabel(app.UIFigure);", "app.Label.Text = app.updateTheme;", ...
                "end", "end", "end"], sprintf("\r\n"));
            document = yamada.source.AppSourceParser.parseText(source);
            entry = document.getComponentByName("Label").getProperty("Text");
            testCase.assertEqual(entry.ValueKind, "expression");
            text = yamada.ui.InspectorValueFormatter.format(entry);
            testCase.verifyEqual(text, "app.updateTheme");
        end

    end
end

%{
Copyright (C) 2026-2027 Nobuto Kaitoh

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
