classdef PropertyDeclarationSyntax
    % PropertyDeclarationSyntax Read one property declaration statement without execution.
    %   A declaration is a name, then an optional size, class, validators, and
    %   default value, as in "Limits (1,2) double {mustBeFinite} = [0 1]".
    %
    %   Example:
    %       declaration = omal.PropertyDeclarationSyntax.read( ...
    %           "Button (1,1) matlab.ui.control.Button");
    %       declaration.Name   % "Button"

    methods (Static)
        function declaration = read(text)
            % read Split a property declaration into its parts.
            %   declaration = read(text) evaluates none of the parts.
            %
            %   Arguments:
            %     text  String scalar or character vector. One declaration from a
            %           properties block, such as the Text of its statement.
            %
            %   Returns:
            %     declaration  Scalar struct with the fields:
            %       Valid       Whether text is a property declaration. When false,
            %                   the other fields hold no information.
            %       Name        Property name
            %       NameStart   Position of the first code unit of Name in text
            %       NameEnd     Position of the last code unit of Name in text
            %       Size        Text inside the size parentheses, or ""
            %       Type        Class name, or ""
            %       Validators  Text inside the validator braces, or ""
            %       HasDefault  Whether a default value follows
            %
            %   Example:
            %       declaration = omal.PropertyDeclarationSyntax.read("Limits (1,2) double = [0 1]");
            %       declaration.Size         % "1,2"
            %       declaration.HasDefault   % true
            arguments (Input)
                text (1, 1) string
            end
            arguments (Output)
                declaration (1, 1) struct
            end

            declaration = struct("Valid", false, "Name", "", "NameStart", 0, "NameEnd", 0, ...
                "Size", "", "Type", "", "Validators", "", "HasDefault", false);
            code = char(text);
            tokens = omal.MatlabLexicalScanner.tokenizeText(text);
            count = numel(tokens.Kind);

            % Read the property name, which must be an identifier other than a keyword.
            if count == 0 || tokens.Kind(1) ~= "identifier", return, end
            name = string(code(tokens.Start(1):tokens.Stop(1)));
            if iskeyword(name), return, end
            index = 2;

            % Read the optional size, class, and validator parts in their fixed order.
            sizeText = "";
            if index <= count && tokens.Kind(index) == "("
                closing = tokens.Partner(index);
                if closing == 0, return, end
                sizeText = string(code(tokens.Stop(index) + 1:tokens.Start(closing) - 1));
                index = closing + 1;
            end
            typeText = "";
            if index <= count && tokens.Kind(index) == "identifier"
                last = index;
                while last + 2 <= count && tokens.Kind(last + 1) == "." && tokens.Kind(last + 2) == "identifier"
                    last = last + 2;
                end
                typeText = string(regexprep(code(tokens.Start(index):tokens.Stop(last)), '\s', ''));
                index = last + 1;
            end
            validators = "";
            if index <= count && tokens.Kind(index) == "{"
                closing = tokens.Partner(index);
                if closing == 0, return, end
                validators = string(code(tokens.Stop(index) + 1:tokens.Start(closing) - 1));
                index = closing + 1;
            end

            % Accept only a default value or the end of the statement after those parts.
            hasDefault = false;
            if index <= count
                if tokens.Kind(index) ~= "=" || index == count, return, end
                hasDefault = true;
            end
            declaration = struct("Valid", true, "Name", name, "NameStart", tokens.Start(1), "NameEnd", tokens.Stop(1), ...
                "Size", sizeText, "Type", typeText, "Validators", validators, "HasDefault", hasDefault);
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
