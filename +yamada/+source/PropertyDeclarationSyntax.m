classdef PropertyDeclarationSyntax
    % PropertyDeclarationSyntax Read one property declaration statement without execution.
    %   A declaration is a name followed by an optional size, an optional class,
    %   optional validation functions, and an optional default value. The
    %   reader reports these parts and the name position so that declaration
    %   collection, member name checks, and renames read a statement the same
    %   way. It never evaluates the size, validators, or default value.
    %
    %   Example:
    %       declaration = yamada.source.PropertyDeclarationSyntax.read( ...
    %           "Button (1,1) matlab.ui.control.Button");
    %       declaration.Name   % "Button"

    methods (Static)
        function declaration = read(text)
            % read Split a comment-free property statement into its declaration parts.
            arguments (Input)
                text (1, 1) string
            end
            arguments (Output)
                declaration (1, 1) struct
            end

            declaration = struct("Valid", false, "Name", "", "NameStart", 0, "NameEnd", 0, ...
                "Size", "", "Type", "", "Validators", "", "HasDefault", false);
            code = char(text);
            count = numel(code);

            % Read the property name, which must be an identifier other than a keyword.
            [first, last] = regexp(code, '^\s*[A-Za-z]\w*', 'once');
            if isempty(first), return, end
            nameStart = find(~isspace(code(1:last)), 1);
            name = string(code(nameStart:last));
            if iskeyword(name), return, end
            position = last + 1;

            % Read the optional size, class, and validator parts in their fixed order.
            position = yamada.source.PropertyDeclarationSyntax.skipSpace(code, position);
            sizeText = "";
            if position <= count && code(position) == '('
                closing = yamada.source.PropertyDeclarationSyntax.closingBracket(code, position);
                if closing == 0, return, end
                sizeText = string(code(position + 1:closing - 1));
                position = yamada.source.PropertyDeclarationSyntax.skipSpace(code, closing + 1);
            end
            typeText = "";
            if position <= count
                [typeFirst, typeLast] = regexp(code(position:end), '^[A-Za-z]\w*(?:\s*\.\s*[A-Za-z]\w*)*', 'once');
                if ~isempty(typeFirst)
                    typeText = string(regexprep(code(position:position + typeLast - 1), '\s', ''));
                    position = yamada.source.PropertyDeclarationSyntax.skipSpace(code, position + typeLast);
                end
            end
            validators = "";
            if position <= count && code(position) == '{'
                closing = yamada.source.PropertyDeclarationSyntax.closingBracket(code, position);
                if closing == 0, return, end
                validators = string(code(position + 1:closing - 1));
                position = yamada.source.PropertyDeclarationSyntax.skipSpace(code, closing + 1);
            end

            % Accept only a default value or the end of the statement after those parts.
            hasDefault = false;
            if position <= count
                if code(position) ~= '=' || (position < count && code(position + 1) == '='), return, end
                if all(isspace(code(position + 1:end))), return, end
                hasDefault = true;
            end
            declaration = struct("Valid", true, "Name", name, "NameStart", nameStart, "NameEnd", last, ...
                "Size", sizeText, "Type", typeText, "Validators", validators, "HasDefault", hasDefault);
        end
    end

    methods (Static, Access = private)
        function position = skipSpace(code, position)
            % skipSpace Return the first position at or after POSITION that is not white space.
            arguments (Input)
                code char
                position (1, 1) double
            end
            arguments (Output)
                position (1, 1) double
            end
            while position <= numel(code) && isspace(code(position))
                position = position + 1;
            end
        end

        function closing = closingBracket(code, opening)
            % closingBracket Find the bracket that closes the one at OPENING, skipping quoted text.
            %   A quote starts text only where MATLAB cannot read it as a transpose.
            arguments (Input)
                code char
                opening (1, 1) double
            end
            arguments (Output)
                closing (1, 1) double
            end
            closing = 0;
            depth = 0;
            position = opening;
            previous = ' ';
            while position <= numel(code)
                character = code(position);
                if character == '"' || (character == '''' && ~(isletter(previous) || isstrprop(previous, 'digit') || ...
                        any(previous == ')]}_.''')))
                    % Skip quoted text, including doubled quotes inside it.
                    position = position + 1;
                    while position <= numel(code)
                        if code(position) == character
                            if position < numel(code) && code(position + 1) == character
                                position = position + 1;
                            else
                                break
                            end
                        end
                        position = position + 1;
                    end
                    if position > numel(code), return, end
                elseif any(character == '([{')
                    depth = depth + 1;
                elseif any(character == ')]}')
                    depth = depth - 1;
                    if depth == 0, closing = position; return, end
                end
                if ~isspace(character), previous = character; end
                position = position + 1;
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
