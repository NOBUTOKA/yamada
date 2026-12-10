classdef MatlabLiteralParser
    % MatlabLiteralParser Parse a conservative non-evaluating literal subset.
    %   This static utility accepts character and string text, logicals, real
    %   decimal numbers, allowlisted date-only datetime and on/off values,
    %   rectangular matrices of one of those element classes, and row cell arrays
    %   of supported literals. It reads the token list of MatlabLexicalScanner and
    %   decides that a bracket holds only constants before it splits elements, so
    %   no binary operation is ever read as a list of elements. The text is
    %   tokenized once; elements are converted from their token ranges, and the
    %   numbers of a matrix are converted together. All other expressions are
    %   rejected so callers can retain them as source-backed text.
    %
    %   Example:
    %       [value, isLiteral] = omal.MatlabLiteralParser.parse("[1 -2]");

    properties (Constant, Access = private)
        % NumberPattern Real decimal number text, optionally signed, that str2double may convert.
        NumberPattern = '^[+-]?(?:(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?|Inf|inf|NaN|nan)$'
    end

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

            % Unterminated text is never a literal.
            tokens = omal.MatlabLexicalScanner.tokenizeText(string(source));
            count = numel(tokens.Kind);
            if count == 0 || any(tokens.Kind == "unterminated")
                return
            end
            [value, isLiteral] = omal.MatlabLiteralParser.parseRange(source, tokens, 1, count);
        end
    end

    methods (Static, Access = private)
        function [value, isLiteral] = parseRange(source, tokens, first, last)
            % parseRange Parse the literal formed by tokens FIRST through LAST.
            arguments (Input)
                source char
                tokens (1, 1) struct
                first (1, 1) double
                last (1, 1) double
            end
            arguments (Output)
                value
                isLiteral logical
            end
            value = [];
            isLiteral = false;

            % Bracketed lists are split from tokens before any element is converted.
            if any(tokens.Kind(first) == ["[", "{"]) && tokens.Partner(first) == last
                inCell = tokens.Kind(first) == "{";
                [ranges, rowIds, classes, isList] = omal.MatlabLiteralParser.splitElements( ...
                    source, tokens, first + 1, last - 1, inCell);
                if ~isList
                    return
                end
                if inCell
                    [value, isLiteral] = omal.MatlabLiteralParser.assembleCell(source, tokens, ranges, rowIds);
                else
                    [value, isLiteral] = omal.MatlabLiteralParser.assembleMatrix(source, tokens, ranges, rowIds, classes);
                end
                return
            end
            if last - first <= 1
                [value, isLiteral] = omal.MatlabLiteralParser.parseConstant(source, tokens, first, last);
                if isLiteral
                    return
                end
            end

            % Admit the allowlisted calls and members by their exact generated syntax.
            if tokens.Kind(first) ~= "identifier"
                return
            end
            text = source(tokens.Start(first):tokens.Stop(last));
            [value, isLiteral] = omal.MatlabLiteralParser.parseDateTimeScalar(text);
            if isLiteral
                return
            end
            value = [];
            member = regexp(text, '^matlab\.lang\.OnOffSwitchState\.(on|off)$', 'tokens', 'once');
            if ~isempty(member)
                value = matlab.lang.OnOffSwitchState(member{1});
                isLiteral = true;
            end
        end

        function [value, isLiteral] = parseConstant(source, tokens, first, last)
            % parseConstant Parse quoted text, a logical, NaT, or a signed real decimal number.
            %   A sign must touch the number it belongs to, as in -2 or -Inf.
            arguments (Input)
                source char
                tokens (1, 1) struct
                first (1, 1) double
                last (1, 1) double
            end
            arguments (Output)
                value
                isLiteral logical
            end
            value = [];
            isLiteral = false;
            if last > first && (~any(tokens.Kind(first) == ["+", "-"]) || tokens.Start(last) ~= tokens.Stop(first) + 1)
                return
            end
            kind = tokens.Kind(last);
            word = source(tokens.Start(last):tokens.Stop(last));

            % Unsigned text, logical, and missing date tokens.
            if last == first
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
            if any(kind == ["number", "identifier"])
                text = source(tokens.Start(first):tokens.Stop(last));
                if ~isempty(regexp(text, omal.MatlabLiteralParser.NumberPattern, 'once'))
                    value = str2double(text);
                    isLiteral = true;
                end
            end
        end

        function [ranges, rowIds, classes, isList] = splitElements(source, tokens, first, last, inCell)
            % splitElements Split the tokens inside one bracket into constant elements.
            %   RANGES has one row per element with its first and last token, and
            %   ROWIDS numbers the nonempty row of each element. An element is a
            %   constant, a sign touching the number after it, an allowlisted
            %   datetime or on/off value, or, inside a cell, a nested bracket. A
            %   sign starts an element only after the opening bracket, a
            %   separator, or white space after the previous element, so [1 -2]
            %   has two elements and [1-2], [1 - 2], and [- 2] are not lists.
            %   CLASSES holds the matrix element class of each element, as
            %   elementEnd reports it.
            %   Elements are separated by a comma or by white space; any other
            %   token, such as an operator, identifier, or transpose, makes the
            %   bracket an expression.
            arguments (Input)
                source char
                tokens (1, 1) struct
                first (1, 1) double
                last (1, 1) double
                inCell (1, 1) logical
            end
            arguments (Output)
                ranges (:, 2) double
                rowIds (:, 1) double
                classes (:, 1) string
                isList (1, 1) logical
            end
            ranges = zeros(max(last - first + 1, 0), 2);
            rowIds = zeros(max(last - first + 1, 0), 1);
            classes = strings(max(last - first + 1, 0), 1);
            isList = false;
            count = 0;
            row = 1;
            rowHasElement = false;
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
                if kind == ";" || kind == "newline"
                    if rowHasElement, row = row + 1; end
                    rowHasElement = false;
                    afterElement = false;
                    index = index + 1;
                    continue
                end

                % A new element must not touch the previous one.
                if afterElement && tokens.Start(index) == tokens.Stop(index - 1) + 1
                    return
                end
                [stop, className] = omal.MatlabLiteralParser.elementEnd(source, tokens, index, last, inCell);
                if stop == 0, return, end
                count = count + 1;
                ranges(count, :) = [index, stop];
                classes(count) = className;
                rowIds(count) = row;
                rowHasElement = true;
                afterElement = true;
                index = stop + 1;
            end
            ranges = ranges(1:count, :);
            rowIds = rowIds(1:count);
            classes = classes(1:count);
            isList = true;
        end

        function [stop, className] = elementEnd(source, tokens, index, last, inCell)
            % elementEnd Return the last token of the constant element starting at INDEX, or 0.
            %   CLASSNAME is the class a matrix element of that form has: double,
            %   char, string, logical, or datetime. It is "" for an on/off member
            %   or a nested bracket, which only a cell accepts. Number text is
            %   checked later for the whole matrix at once.
            arguments (Input)
                source char
                tokens (1, 1) struct
                index (1, 1) double
                last (1, 1) double
                inCell (1, 1) logical
            end
            arguments (Output)
                stop (1, 1) double
                className (1, 1) string
            end
            stop = 0;
            className = "";
            kind = tokens.Kind(index);
            if kind == "number"
                stop = index;
                className = "double";
                return
            elseif kind == "characters"
                stop = index;
                className = "char";
                return
            elseif kind == "string"
                stop = index;
                className = "string";
                return
            end
            % A token touches the one before it when no white space separates them.
            starts = tokens.Start;
            stops = tokens.Stop;
            if kind == "+" || kind == "-"
                % A sign belongs to the number or Inf/NaN that it touches.
                if index < last && starts(index + 1) == stops(index) + 1 && (tokens.Kind(index + 1) == "number" || ...
                        (tokens.Kind(index + 1) == "identifier" && any(strcmp( ...
                        source(tokens.Start(index + 1):tokens.Stop(index + 1)), {'Inf', 'inf', 'NaN', 'nan'}))))
                    stop = index + 1;
                    className = "double";
                end
            elseif kind == "identifier"
                word = source(tokens.Start(index):tokens.Stop(index));
                if any(strcmp(word, {'true', 'false'}))
                    stop = index;
                    className = "logical";
                elseif strcmp(word, 'NaT')
                    stop = index;
                    className = "datetime";
                elseif any(strcmp(word, {'Inf', 'inf', 'NaN', 'nan'}))
                    % MATLAB names these constants in these spellings only; INF or Nan is another name.
                    stop = index;
                    className = "double";
                elseif strcmp(word, 'datetime')
                    % Only the touching date call is an element; MATLAB reads "datetime (1)"
                    % in a bracket as two elements. An empty datetime would need MATLAB's
                    % rules for concatenating empty arrays, so it stays source text.
                    next = index + 1;
                    if next <= last && starts(next) == stops(index) + 1 && tokens.Kind(next) == "(" && tokens.Partner(next) > next && ...
                            tokens.Partner(next) <= last
                        stop = tokens.Partner(next);
                        className = "datetime";
                    end
                elseif strcmp(word, 'matlab')
                    % An on/off member is a dotted name of touching tokens.
                    next = index;
                    while next + 2 <= last && starts(next + 1) == stops(next) + 1 && ...
                            starts(next + 2) == stops(next + 1) + 1 && tokens.Kind(next + 1) == "." && ...
                            tokens.Kind(next + 2) == "identifier"
                        next = next + 2;
                    end
                    if next > index, stop = next; end
                end
            elseif inCell && (kind == "[" || kind == "{") && tokens.Partner(index) > index && ...
                    tokens.Partner(index) <= last
                stop = tokens.Partner(index);
            end
        end

        function [value, isLiteral] = assembleMatrix(source, tokens, ranges, rowIds, classes)
            % assembleMatrix Concatenate elements of one class into a rectangular matrix.
            %   Elements are real doubles, logicals, character vectors, strings, or
            %   datetimes. Mixed classes are rejected rather than converted. Character
            %   vectors in a row are joined, as ['a' 'b'] is 'ab'.
            arguments (Input)
                source char
                tokens (1, 1) struct
                ranges (:, 2) double
                rowIds (:, 1) double
                classes (:, 1) string
            end
            arguments (Output)
                value
                isLiteral logical
            end
            value = [];
            isLiteral = false;
            total = size(ranges, 1);
            if total == 0
                isLiteral = true;
                return
            end

            % Require one element class for the whole matrix.
            className = classes(1);
            if className == "" || any(classes ~= className)
                return
            end
            rowCount = rowIds(end);
            starts = tokens.Start(ranges(:, 1));
            stops = tokens.Stop(ranges(:, 2));

            % Character vectors are joined within a row; rows must have equal widths.
            if className == "char"
                lines = cell(rowCount, 1);
                for rowIndex = 1:rowCount
                    members = find(rowIds == rowIndex);
                    parts = cell(1, numel(members));
                    for column = 1:numel(members)
                        parts{column} = strrep(source(starts(members(column)) + 1:stops(members(column)) - 1), '''''', '''');
                    end
                    lines{rowIndex} = [parts{:}];
                end
                widths = cellfun(@numel, lines);
                if any(widths ~= widths(1))
                    return
                end
                value = vertcat(lines{:});
                if isempty(value)
                    value = char.empty(0, 0);
                end
                isLiteral = true;
                return
            end

            % Scalar elements fill a rectangle in row order.
            widths = accumarray(rowIds, 1);
            if any(widths ~= widths(1))
                return
            end
            switch className
                case "double"
                    texts = strings(total, 1);
                    for index = 1:total
                        texts(index) = source(starts(index):stops(index));
                    end
                    if any(cellfun(@isempty, regexp(cellstr(texts), omal.MatlabLiteralParser.NumberPattern, 'once')))
                        return
                    end
                    values = str2double(texts);
                case "logical"
                    values = source(starts) == 't';
                    values = values(:);
                case "string"
                    values = strings(total, 1);
                    for index = 1:total
                        values(index) = strrep(source(starts(index) + 1:stops(index) - 1), '""', '"');
                    end
                case "datetime"
                    values = NaT(total, 1);
                    for index = 1:total
                        [item, isItem] = omal.MatlabLiteralParser.parseRange( ...
                            source, tokens, ranges(index, 1), ranges(index, 2));
                        if ~isItem || ~isa(item, "datetime") || ~isscalar(item)
                            return
                        end
                        values(index) = item;
                    end
            end
            value = reshape(values, widths(1), rowCount).';
            isLiteral = true;
        end

        function [value, isLiteral] = assembleCell(source, tokens, ranges, rowIds)
            % assembleCell Build a row cell array whose elements are parsed from their token ranges.
            arguments (Input)
                source char
                tokens (1, 1) struct
                ranges (:, 2) double
                rowIds (:, 1) double
            end
            arguments (Output)
                value cell
                isLiteral logical
            end
            value = {};
            isLiteral = false;
            if isempty(ranges)
                isLiteral = true;
                return
            end
            if rowIds(end) ~= 1
                return
            end
            value = cell(1, size(ranges, 1));
            for index = 1:size(ranges, 1)
                [element, isElement] = omal.MatlabLiteralParser.parseRange( ...
                    source, tokens, ranges(index, 1), ranges(index, 2));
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
