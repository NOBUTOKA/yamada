classdef PropertyDeclarationSyntaxTest < matlab.unittest.TestCase
    % PropertyDeclarationSyntaxTest Verify how one property declaration is split into its parts.
    %   These tests read declarations with and without each optional part,
    %   and statements that are not declarations.

    methods (Test)
        % Guarantee: each optional part of a declaration is reported as its source text, in MATLAB's fixed order, with the name's position.
        % Failure mode: a reader takes a class for a name or a size for validators, so a rename or a type check acts on the wrong text.
        function declarationPartsAreReadInOrder(testCase)
            % declarationPartsAreReadInOrder Check Name, Size, Type, Validators, and HasDefault.
            declaration = omal.PropertyDeclarationSyntax.read("  Button (1,1) matlab.ui.control.Button {mustBeNonempty} = []");
            testCase.verifyTrue(declaration.Valid);
            testCase.verifyEqual(declaration.Name, "Button");
            testCase.verifyEqual([declaration.NameStart declaration.NameEnd], [3 8]);
            testCase.verifyEqual(declaration.Size, "1,1");
            testCase.verifyEqual(declaration.Type, "matlab.ui.control.Button");
            testCase.verifyEqual(declaration.Validators, "mustBeNonempty");
            testCase.verifyTrue(declaration.HasDefault);

            % Each part may be left out.
            cases = {"Value", ["", "", ""], false; "Value = 3", ["", "", ""], true; "Value double", ["", "double", ""], false; ...
                "Value (1,:)", ["1,:", "", ""], false; "Value {mustBePositive}", ["", "", "mustBePositive"], false; ...
                "Value (1,1) double {mustBePositive, mustBeInteger} = 1", ["1,1", "double", "mustBePositive, mustBeInteger"], true};
            for row = 1:size(cases, 1)
                declaration = omal.PropertyDeclarationSyntax.read(cases{row, 1});
                testCase.verifyTrue(declaration.Valid, cases{row, 1});
                testCase.verifyEqual(declaration.Name, "Value", cases{row, 1});
                testCase.verifyEqual([declaration.Size, declaration.Type, declaration.Validators], cases{row, 2}, cases{row, 1});
                testCase.verifyEqual(declaration.HasDefault, cases{row, 3}, cases{row, 1});
            end
        end

        % Guarantee: a class written with white space around its dots is reported without it.
        % Failure mode: a type check compares "matlab . ui.control.Button" with the class name and misses it.
        function typeIsReportedWithoutWhiteSpace(testCase)
            % typeIsReportedWithoutWhiteSpace Check the class text of a spaced package name.
            declaration = omal.PropertyDeclarationSyntax.read("Button matlab . ui.control . Button");
            testCase.verifyTrue(declaration.Valid);
            testCase.verifyEqual(declaration.Type, "matlab.ui.control.Button");
        end

        % Guarantee: a statement that is not a single declaration is reported as not valid, and its parts are not read.
        % Failure mode: a reader collects a keyword, an expression, or a declaration with a missing default as a property.
        function nonDeclarationsAreNotValid(testCase)
            % nonDeclarationsAreNotValid Check statements outside the declaration form.
            for text = ["", "end", "(1,1) Value", "Value =", "Value double double", "Value (1,1", ...
                    "Button {mustBeNonempty(Button])}", "Value + 1", "Value double {f} x"]
                declaration = omal.PropertyDeclarationSyntax.read(text);
                testCase.verifyFalse(declaration.Valid, text);
                testCase.verifyEqual(declaration.Name, "", text);
            end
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
