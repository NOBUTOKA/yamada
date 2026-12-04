classdef MatlabLiteralParser
    % MatlabLiteralParser Parse a conservative non-evaluating literal subset.
    %   This static utility accepts character and string text, logicals, real
    %   decimal numbers, allowlisted date-only datetime and on/off values,
    %   rectangular matrices of one of those element classes, and row cell arrays
    %   of supported literals. It reads the token list of MatlabLexicalScanner and
    %   decides that a bracket holds only constants before it splits elements, so
    %   no binary operation is ever read as a list of elements. All other
    %   expressions are rejected so callers can retain them as source-backed text.
    %
    %   Example:
    %       [value, isLiteral] = yamada.source.MatlabLiteralParser.parse("[1 -2]");

    methods (Static)
        function [value, isLiteral] = parse(text)
            % parse Convert a supported MATLAB literal without evaluating source.
            arguments (Input)
                text string
            end
            arguments (Output)
                value
                isLiteral logical
            end

            value = [];
            isLiteral = false;
            source = char(strtrim(text));
            if isempty(source)
                return
            end

            % Admit the allowlisted calls and members by their exact generated syntax first.
            [value, isLiteral] = yamada.source.MatlabLiteralParser.parseDateTimeScalar(source);
            if isLiteral
                return
            end
            value = [];
            member = regexp(source, '^matlab\.lang\.OnOffSwitchState\.(on|off)$', 'tokens', 'once');
            if ~isempty(member)
                value = matlab.lang.OnOffSwitchState(member{1});
                isLiteral = true;
                return
            end

            % Read constants and bracketed lists from tokens; unterminated text is never a literal.
            tokens = yamada.source.MatlabLexicalScanner.tokenize(string(source));
            count = numel(tokens.Kind);
            if count == 0 || any(tokens.Kind == "unterminated")
                return
            end
            if any(tokens.Kind(1) == ["[", "{"]) && tokens.Partner(1) == count
                [rows, isList] = yamada.source.MatlabLiteralParser.splitElements( ...
                    source, tokens, 2, count - 1, tokens.Kind(1) == "{");
                if ~isList
                    return
                end
                if tokens.Kind(1) == "["
                    [value, isLiteral] = yamada.source.MatlabLiteralParser.assembleMatrix(rows);
                else
                    [value, isLiteral] = yamada.source.MatlabLiteralParser.assembleCell(rows);
                end
            elseif count <= 2
                [value, isLiteral] = yamada.source.MatlabLiteralParser.parseConstant(source, tokens);
            end
        end
    end

    methods (Static, Access = private)
        function [value, isLiteral] = parseConstant(source, tokens)
            % parseConstant Parse quoted text, a logical, or a signed real decimal number.
            %   A sign must touch the number it belongs to, as in -2 or -Inf.
            arguments (Input)
                source char
                tokens (1, 1) struct
            end
            arguments (Output)
                value
                isLiteral logical
            end
            value = [];
            isLiteral = false;
            sign = "";
            index = 1;
            if numel(tokens.Kind) == 2
                if ~any(tokens.Kind(1) == ["+", "-"]) || tokens.Start(2) ~= tokens.Stop(1) + 1
                    return
                end
                sign = tokens.Kind(1);
                index = 2;
            end
            kind = tokens.Kind(index);
            word = source(tokens.Start(index):tokens.Stop(index));

            % Unsigned text and logical tokens.
            if sign == ""
                if kind == "characters"
                    contents = word(2:end - 1);
                    if isempty(contents)
                        value = char.empty(0, 0);
                    else
                        value = strrep(contents, '''''', '''');
                    end
                    isLiteral = true;
                    return
                elseif kind == "string"
                    value = string(strrep(word(2:end - 1), '""', '"'));
                    isLiteral = true;
                    return
                elseif kind == "identifier" && any(strcmp(word, {'true', 'false'}))
                    value = strcmp(word, 'true');
                    isLiteral = true;
                    return
                elseif kind == "identifier" && strcmp(word, 'NaT')
                    value = NaT;
                    isLiteral = true;
                    return
                end
            end

            % Keep the number grammar explicit so str2double never receives hexadecimal,
            % imaginary, or other forms the parser does not support.
            if (kind == "number" && ~isempty(regexp(word, '^(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?$', 'once'))) || ...
                    (kind == "identifier" && any(strcmpi(word, {'Inf', 'NaN'})))
                value = str2double(string(sign) + string(word));
                isLiteral = true;
            end
        end

        function [rows, isList] = splitElements(source, tokens, first, last, inCell)
            % splitElements Split the tokens inside one bracket into rows of constant elements.
            %   ROWS is a cell array with one string array of element source per
            %   nonempty row. An element is a constant, a sign touching the number
            %   after it, an allowlisted datetime or on/off value, or, inside a
            %   cell, a nested bracket. A sign starts an element only after the
            %   opening bracket, a separator, or white space after the previous
            %   element, so [1 -2] has two elements and [1-2], [1 - 2], and [- 2]
            %   are not lists. Elements are separated by a comma or by white space;
            %   any other token, such as an operator, identifier, or transpose,
            %   makes the bracket an expression.
            arguments (Input)
                source char
                tokens (1, 1) struct
                first (1, 1) double
                last (1, 1) double
                inCell (1, 1) logical
            end
            arguments (Output)
                rows cell
                isList (1, 1) logical
            end
            rows = {};
            isList = false;
            row = strings(1, 0);
            afterElement = false;
            index = first;
            while index <= last
                kind = tokens.Kind(index);

                % Separators close an element. A comma must follow an element; MATLAB also
                % accepts one at the end of a row, as in [1,2,].
                if kind == ","
                    if ~afterElement, return, end
                    afterElement = false;
                    index = index + 1;
                    continue
                end
                if any(kind == [";", "newline"])
                    if ~isempty(row), rows{end + 1} = row; end %#ok<AGROW>
                    row = strings(1, 0);
                    afterElement = false;
                    index = index + 1;
                    continue
                end

                % A new element must not touch the previous one.
                if afterElement && tokens.Start(index) == tokens.Stop(index - 1) + 1
                    return
                end
                stop = yamada.source.MatlabLiteralParser.elementEnd(source, tokens, index, last, inCell);
                if stop == 0, return, end
                row(end + 1) = string(source(tokens.Start(index):tokens.Stop(stop))); %#ok<AGROW>
                afterElement = true;
                index = stop + 1;
            end
            if ~isempty(row), rows{end + 1} = row; end
            isList = true;
        end

        function stop = elementEnd(source, tokens, index, last, inCell)
            % elementEnd Return the last token of the constant element starting at INDEX, or 0.
            arguments (Input)
                source char
                tokens (1, 1) struct
                index (1, 1) double
                last (1, 1) double
                inCell (1, 1) logical
            end
            arguments (Output)
                stop (1, 1) double
            end
            stop = 0;
            kind = tokens.Kind(index);
            word = string(source(tokens.Start(index):tokens.Stop(index)));
            touches = @(next) next <= last && tokens.Start(next) == tokens.Stop(next - 1) + 1;
            if any(kind == ["number", "characters", "string"])
                stop = index;
            elseif any(kind == ["+", "-"])
                % A sign belongs to the number or Inf/NaN that it touches.
                if touches(index + 1) && (tokens.Kind(index + 1) == "number" || ...
                        (tokens.Kind(index + 1) == "identifier" && any(strcmpi( ...
                        source(tokens.Start(index + 1):tokens.Stop(index + 1)), {'Inf', 'NaN'}))))
                    stop = index + 1;
                end
            elseif kind == "identifier"
                if any(word == ["true", "false", "NaT"]) || any(strcmpi(word, ["Inf", "NaN"]))
                    stop = index;
                elseif word == "datetime"
                    % Only the touching date call is an element; MATLAB reads "datetime (1)"
                    % in a bracket as two elements. An empty datetime would need MATLAB's
                    % rules for concatenating empty arrays, so it stays source text.
                    next = index + 1;
                    if touches(next) && tokens.Kind(next) == "(" && tokens.Partner(next) > next && ...
                            tokens.Partner(next) <= last
                        stop = tokens.Partner(next);
                    end
                elseif word == "matlab"
                    % An on/off member is a dotted name of touching tokens.
                    next = index;
                    while touches(next + 1) && touches(next + 2) && tokens.Kind(next + 1) == "." && ...
                            tokens.Kind(next + 2) == "identifier"
                        next = next + 2;
                    end
                    if next > index, stop = next; end
                end
            elseif inCell && any(kind == ["[", "{"]) && tokens.Partner(index) > index && ...
                    tokens.Partner(index) <= last
                stop = tokens.Partner(index);
            end
        end

        function [value, isLiteral] = assembleMatrix(rows)
            % assembleMatrix Concatenate parsed elements of one class into a rectangular matrix.
            %   Elements are real doubles, logicals, character vectors, strings, or
            %   datetimes. Mixed classes are rejected rather than converted. Character
            %   vectors in a row are joined, as ['a' 'b'] is 'ab'.
            arguments (Input)
                rows cell
            end
            arguments (Output)
                value
                isLiteral logical
            end
            value = [];
            isLiteral = false;
            if isempty(rows)
                isLiteral = true;
                return
            end
            className = "";
            rowValues = cell(1, numel(rows));
            for rowIndex = 1:numel(rows)
                elements = cell(1, numel(rows{rowIndex}));
                for column = 1:numel(rows{rowIndex})
                    [element, isElement] = yamada.source.MatlabLiteralParser.parse(rows{rowIndex}(column));
                    elementClass = string(class(element));
                    if ~isElement || ~any(elementClass == ["double", "logical", "char", "string", "datetime"]) || ...
                            (elementClass ~= "char" && ~isscalar(element)) || ...
                            (className ~= "" && elementClass ~= className)
                        return
                    end
                    className = elementClass;
                    elements{column} = element;
                end
                rowValues{rowIndex} = [elements{:}];
            end

            % Accept only rows of equal width so concatenation never pads or fails.
            widths = cellfun(@(row) size(row, 2), rowValues);
            if any(widths ~= widths(1))
                return
            end
            value = vertcat(rowValues{:});
            isLiteral = true;
        end

        function [value, isLiteral] = assembleCell(rows)
            % assembleCell Build a row cell array of parsed elements.
            arguments (Input)
                rows cell
            end
            arguments (Output)
                value cell
                isLiteral logical
            end
            value = {};
            isLiteral = false;
            if isempty(rows)
                isLiteral = true;
                return
            end
            if ~isscalar(rows)
                return
            end
            elements = rows{1};
            value = cell(1, numel(elements));
            for index = 1:numel(elements)
                [element, isElement] = yamada.source.MatlabLiteralParser.parse(elements(index));
                if ~isElement
                    value = {};
                    return
                end
                value{index} = element;
            end
            isLiteral = true;
        end

        function [value, isLiteral] = parseDateTimeScalar(text)
            % parseDateTimeScalar Parse one allowlisted date-only datetime expression.
            arguments (Input)
                text char
            end
            arguments (Output)
                value datetime
                isLiteral logical
            end

            value = datetime.empty(0, 0);
            isLiteral = false;
            emptyMatch = regexp(text, '^datetime\.empty\(\s*(\d+)\s*,\s*(\d+)\s*\)$', ...
                'tokens', 'once');
            % MATLAB rejects an empty size without a zero dimension, and a size it cannot
            % use, such as digits that overflow to Inf, also fails; either call stays source text.
            if ~isempty(emptyMatch)
                sizes = str2double(emptyMatch);
                if ~any(sizes == 0)
                    return
                end
                try
                    value = datetime.empty(sizes(1), sizes(2));
                catch
                    value = datetime.empty(0, 0);
                    return
                end
                isLiteral = true;
                return
            end
            match = regexp(text, ['^datetime\(\s*([+-]?\d+)\s*,\s*([+-]?\d+)\s*,\s*' ...
                '([+-]?\d+)\s*\)$'], 'tokens', 'once');
            if isempty(match)
                return
            end
            parts = str2double(match);
            try
                value = datetime(parts(1), parts(2), parts(3));
            catch
                value = datetime.empty(0, 0);
                return
            end
            if year(value) ~= parts(1) || month(value) ~= parts(2) || day(value) ~= parts(3)
                % Reject MATLAB's overflow normalization so source dates stay literal.
                value = datetime.empty(0, 0);
                return
            end
            isLiteral = true;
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
