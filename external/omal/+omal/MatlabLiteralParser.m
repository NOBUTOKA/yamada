classdef MatlabLiteralParser
    % MatlabLiteralParser Parse a conservative non-evaluating literal subset.
    %   Supported literals:
    %     - Quoted text, true, false, and real decimal numbers, including Inf
    %       and NaN
    %     - Single and integer calls such as int8(5) or single([1 2])
    %     - Text with character codes such as ['a' char(10) 'b'] or
    %       string(['a' char(10) 'b']), and string(missing)
    %     - Date-only datetime calls such as datetime(2026, 1, 31), and NaT
    %     - matlab.lang.OnOffSwitchState.on and .off
    %     - Matrices whose elements share one of those classes
    %     - Empty arrays of those classes such as double.empty(0, 3)
    %     - Cell arrays whose elements are supported literals
    %   Everything else, such as 1 + 2 or a variable, is rejected.
    %
    %   Example:
    %       [value, isLiteral] = omal.MatlabLiteralParser.parse("[1 -2]");

    properties (Constant, Access = private)
        % NumberPattern Real decimal number text, optionally signed, that str2double may convert.
        NumberPattern = '^[+-]?(?:(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?|Inf|inf|NaN|nan)$'
        % NumericCalls Classes whose call converts a double literal.
        NumericCalls = ["single", "int8", "int16", "int32", "int64", "uint8", "uint16", "uint32", "uint64"]
    end

    methods (Static)
        function [value, isLiteral] = parse(text)
            % parse Read a literal into its value without evaluating it.
            %   [value, isLiteral] = parse(text) rejects text that is not a supported
            %   literal by returning false, not by raising an error.
            %
            %   Arguments:
            %     text  String scalar or character vector. MATLAB code of one literal,
            %           such as "[1 2]" or "'on'". Quotes belong to the code: "on"
            %           without inner quotes is a name, which is rejected.
            %
            %   Returns:
            %     value      The value. Use it only when isLiteral is true.
            %     isLiteral  Logical scalar. Whether text is a supported literal.
            %
            %   Example:
            %       [value, isLiteral] = omal.MatlabLiteralParser.parse("[0 10; -5 5]");
            %       [~, isLiteral] = omal.MatlabLiteralParser.parse("[0 10] + 1")   % false
            arguments (Input)
                text (1, 1) string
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
            member = regexp(text, '^matlab\.lang\.OnOffSwitchState\.(on|off)$', 'tokens', 'once');
            if ~isempty(member)
                value = matlab.lang.OnOffSwitchState(member{1});
                isLiteral = true;
            elseif startsWith(text, "datetime(")
                [value, isLiteral] = omal.MatlabLiteralParser.parseDateTimeScalar(text);
            elseif ~isempty(regexp(text, '^[\w.]+\.empty\(', 'once'))
                [value, isLiteral] = omal.MatlabLiteralParser.parseEmpty(text);
            else
                [value, isLiteral] = omal.MatlabLiteralParser.parseConversion(source, tokens, first, last);
            end
        end

        function [value, isLiteral] = parseEmpty(text)
            % parseEmpty Parse an allowlisted empty array such as double.empty(0, 3).
            arguments (Input)
                text char
            end
            arguments (Output)
                value
                isLiteral logical
            end
            value = [];
            isLiteral = false;
            match = regexp(text, '^([\w.]+)\.empty\(\s*(\d+)\s*,\s*(\d+)\s*\)$', 'tokens', 'once');
            if isempty(match), return, end

            % MATLAB rejects an empty size without a zero dimension. Larger sizes than any
            % real array has also stay source text, since MATLAB may not accept them.
            sizes = str2double(match(2:3));
            if ~any(sizes == 0) || any(sizes > double(intmax("int32"))), return, end
            className = string(match{1});
            switch className
                case "char"
                    value = char.empty(sizes);
                case "string"
                    value = string.empty(sizes);
                case "logical"
                    value = logical.empty(sizes);
                case "cell"
                    value = cell(sizes);
                case "datetime"
                    value = datetime.empty(sizes);
                case "matlab.lang.OnOffSwitchState"
                    value = matlab.lang.OnOffSwitchState.empty(sizes);
                case cellstr(["double", omal.MatlabLiteralParser.NumericCalls])
                    value = zeros(sizes, className);
                otherwise
                    return
            end
            isLiteral = true;
        end

        function [value, isLiteral] = parseConversion(source, tokens, first, last)
            % parseConversion Parse a class call on a literal, such as int8(5), char(10), or string('a').
            %   The argument is parsed as a literal of the one class that each call
            %   accepts here, so no conversion of another class is imitated.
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
            if last < first + 3 || tokens.Kind(first + 1) ~= "(" || tokens.Partner(first + 1) ~= last || ...
                    tokens.Start(first + 1) ~= tokens.Stop(first) + 1
                return
            end
            className = string(source(tokens.Start(first):tokens.Stop(first)));
            if ~any(className == ["char", "string", omal.MatlabLiteralParser.NumericCalls]), return, end
            argumentText = source(tokens.Start(first + 2):tokens.Stop(last - 1));
            if className == "string" && strcmp(argumentText, 'missing')
                value = string(missing);
                isLiteral = true;
                return
            end
            [argument, isArgument] = omal.MatlabLiteralParser.parseRange(source, tokens, first + 2, last - 1);
            if ~isArgument, return, end

            if className == "string"
                if ~ischar(argument) || ~(isrow(argument) || isequal(size(argument), [0 0])), return, end
                value = string(argument);
            elseif ~isa(argument, "double")
                return
            elseif className == "char"
                % Accept only the codes of UTF-16 code units, which need no rounding.
                if ~isrow(argument) || isempty(argument) || ...
                        any(argument ~= fix(argument) | ~(argument >= 0 & argument <= 65535))
                    return
                end
                value = char(argument);
            elseif any(className == ["int64", "uint64"]) && any(isfinite(argument) & abs(argument) >= flintmax, "all")
                % MATLAB reads an integer that is the whole argument exactly, beyond the
                % precision of double. Accept it only when its digits survive unchanged.
                if isempty(regexp(argumentText, '^-?[1-9]\d*$', 'once')), return, end
                format = '%ld';
                if className == "uint64", format = '%lu'; end
                exact = sscanf(argumentText, format);
                if string(exact) ~= argumentText, return, end
                value = exact;
            else
                value = cast(argument, className);
            end
            isLiteral = true;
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
                    % Unlike strrep, replace takes each doubled quote once, so '''' holds one quote.
                    contents = word(2:end - 1);
                    if isempty(contents)
                        value = char.empty(0, 0);
                    else
                        value = replace(contents, '''''', '''');
                    end
                    isLiteral = true;
                    return
                elseif kind == "string"
                    value = string(replace(word(2:end - 1), '""', '"'));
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
            %   Elements are separated by a comma or white space. Each is one of:
            %     - A constant, or an allowlisted call or on/off value.
            %     - A sign touching the number after it. The sign must follow the
            %       opening bracket, a separator, or white space, so [1 -2] has two
            %       elements and [1-2], [1 - 2], and [- 2] are not lists.
            %     - Inside a cell, a nested bracket.
            %   Any other token makes the bracket an expression, and ISLIST is false.
            %
            %   RANGES has one row per element with its first and last token, ROWIDS
            %   numbers the nonempty row of each element, and CLASSES holds its matrix
            %   element class, as elementEnd reports it.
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
            %   CLASSNAME is the class a matrix element of that form has. It is ""
            %   for a nested bracket or an empty array, which only a cell accepts,
            %   because a matrix would need MATLAB's rules for concatenating arrays.
            %   Number text and calls are checked later, when they are converted.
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
                else
                    % Read a dotted name of touching tokens, and the parentheses that touch it;
                    % MATLAB reads "datetime (1)" in a bracket as two elements.
                    stop = index;
                    while stop + 2 <= last && starts(stop + 1) == stops(stop) + 1 && ...
                            starts(stop + 2) == stops(stop + 1) + 1 && tokens.Kind(stop + 1) == "." && ...
                            tokens.Kind(stop + 2) == "identifier"
                        stop = stop + 2;
                    end
                    name = string(source(starts(index):stops(stop)));
                    next = stop + 1;
                    isCall = next <= last && starts(next) == stops(stop) + 1 && tokens.Kind(next) == "(" && ...
                            tokens.Partner(next) > next && tokens.Partner(next) <= last;
                    if isCall, stop = tokens.Partner(next); end
                    if isCall && any(name == ["datetime", "char", "string", omal.MatlabLiteralParser.NumericCalls])
                        className = name;
                    elseif ~isCall && startsWith(name, "matlab.lang.OnOffSwitchState.")
                        className = "matlab.lang.OnOffSwitchState";
                    elseif ~(inCell && isCall && endsWith(name, ".empty"))
                        stop = 0;
                    end
                end
            elseif inCell && (kind == "[" || kind == "{") && tokens.Partner(index) > index && ...
                    tokens.Partner(index) <= last
                stop = tokens.Partner(index);
            end
        end

        function [value, isLiteral] = assembleMatrix(source, tokens, ranges, rowIds, classes)
            % assembleMatrix Concatenate elements of one class into a rectangular matrix.
            %   Mixed classes are rejected rather than converted. Character vectors in
            %   a row are joined, as ['a' 'b'] is 'ab'.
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
                        [parts{column}, isPart] = omal.MatlabLiteralParser.parseRange( ...
                            source, tokens, ranges(members(column), 1), ranges(members(column), 2));
                        if ~isPart, return, end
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
                otherwise
                    % Convert each text, call, or on/off member alone; each must give one element.
                    items = cell(total, 1);
                    for index = 1:total
                        [items{index}, isItem] = omal.MatlabLiteralParser.parseRange( ...
                            source, tokens, ranges(index, 1), ranges(index, 2));
                        if ~isItem || ~isa(items{index}, className) || ~isscalar(items{index})
                            return
                        end
                    end
                    values = vertcat(items{:});
            end
            value = reshape(values, widths(1), rowCount).';
            isLiteral = true;
        end

        function [value, isLiteral] = assembleCell(source, tokens, ranges, rowIds)
            % assembleCell Build a cell array whose elements are parsed from their token ranges.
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
            widths = accumarray(rowIds, 1);
            if any(widths ~= widths(1))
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
            value = reshape(value, widths(1), rowIds(end)).';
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
