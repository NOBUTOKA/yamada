classdef LiteralEncoder
    % LiteralEncoder Encode a conservative subset of MATLAB literal values.
    %   It is the counterpart of MatlabLiteralParser: it returns literal text
    %   for a value and does not write to a file.
    %
    %   Example:
    %       omal.LiteralEncoder.encode({"on", [1 2]})   % "{"on", [1 2]}"

    methods (Static)
        function text = encode(value)
            % encode Convert a value to MATLAB literal text.
            %   text = encode(value) returns code that MATLAB evaluates to a value of
            %   the same class, size, and contents. MatlabLiteralParser reads that
            %   code back, except for a sparse matrix.
            %
            %   Arguments:
            %     value  Value to convert, with at most two dimensions:
            %              - Text, as a character or string array
            %              - A real numeric or logical array
            %              - A datetime array without times of day or a time zone
            %              - A matlab.lang.OnOffSwitchState array
            %              - A cell array of supported values
            %            Any other value raises
            %            omal:LiteralEncoder:UnsupportedValue.
            %
            %   Returns:
            %     text  String scalar. MATLAB code of the literal, quotes included.
            %
            %   Example:
            %       omal.LiteralEncoder.encode([0 10; -5 5])   % "[0 10;-5 5]"
            %       omal.LiteralEncoder.encode('on')           % "'on'"
            %       omal.LiteralEncoder.encode(int8(5))        % "int8(5)"
            arguments (Input)
                value
            end
            arguments (Output)
                text (1, 1) string
            end

            % Match the exact class, because a subclass or an enumeration would lose its own.
            className = string(class(value));
            supported = ["char", "string", "double", "single", "logical", "datetime", "cell", ...
                "matlab.lang.OnOffSwitchState", omal.LiteralEncoder.IntegerClasses];
            if ~any(className == supported) || ~ismatrix(value)
                omal.LiteralEncoder.refuse();
            end

            % Refuse contents that the generated forms cannot hold.
            if isnumeric(value) && ~isreal(value)
                omal.LiteralEncoder.refuse();
            elseif className == "datetime" && (~isempty(value.TimeZone) || ...
                    any(~isnat(value) & seconds(timeofday(value)) ~= 0, "all"))
                omal.LiteralEncoder.refuse();
            end

            if issparse(value)
                text = string(mat2str(value, 17));
                return
            end

            % Only these three classes have a bracket or quote form for a 0-by-0 array.
            if isempty(value)
                if isequal(size(value), [0 0]) && any(className == ["double", "char", "cell"])
                    forms = dictionary(["double", "char", "cell"], ["[]", "''", "{}"]);
                    text = forms(className);
                else
                    text = className + ".empty(" + size(value, 1) + ", " + size(value, 2) + ")";
                end
                return
            end

            % Encode each supported class.
            switch className
                case "char"
                    text = omal.LiteralEncoder.encodeCharacters(value);
                case "string"
                    elements = strings(size(value));
                    for index = 1:numel(value)
                        elements(index) = omal.LiteralEncoder.encodeString(value(index));
                    end
                    text = omal.LiteralEncoder.bracket(elements, " ", "; ");
                case "double"
                    text = string(mat2str(value, 17));
                case "logical"
                    text = string(mat2str(value));
                case "datetime"
                    elements = "datetime(" + year(value) + ", " + month(value) + ", " + day(value) + ")";
                    elements(isnat(value)) = "NaT";
                    text = omal.LiteralEncoder.bracket(elements, " ", "; ");
                case "matlab.lang.OnOffSwitchState"
                    text = omal.LiteralEncoder.bracket(className + "." + string(value), " ", "; ");
                case "cell"
                    elements = strings(size(value));
                    for index = 1:numel(value)
                        elements(index) = omal.LiteralEncoder.encode(value{index});
                    end
                    text = "{" + join(join(elements, ", ", 2), "; ", 1) + "}";
                otherwise
                    text = omal.LiteralEncoder.encodeTypedNumbers(value);
            end
        end
    end

    properties (Constant, Access = private)
        % IntegerClasses - Integer classes, each encoded as a call of its own name.
        IntegerClasses = ["int8", "int16", "int32", "int64", "uint8", "uint16", "uint32", "uint64"]
    end

    methods (Static, Access = private)
        function text = encodeTypedNumbers(value)
            % encodeTypedNumbers Encode a nonempty single or integer array as calls of its class.
            arguments (Input)
                value
            end
            arguments (Output)
                text (1, 1) string
            end
            className = string(class(value));
            if className == "single"
                % Nine digits identify every single; use fewer when they suffice.
                for digits = 6:9
                    elements = reshape(compose("%." + digits + "g", double(value(:))), size(value));
                    if isequaln(single(str2double(elements)), value), break, end
                end
            else
                elements = string(value);
                if any(className == ["int64", "uint64"]) && any(abs(value) >= flintmax, "all")
                    % In a matrix MATLAB reads numbers as double, which loses digits here;
                    % a number that is the whole argument of the call is read exactly.
                    text = omal.LiteralEncoder.bracket(className + "(" + elements + ")", " ", ";");
                    return
                end
            end
            text = className + "(" + omal.LiteralEncoder.bracket(elements, " ", ";") + ")";
        end

        function text = encodeString(value)
            % encodeString Encode one string element.
            arguments (Input)
                value (1, 1) string
            end
            arguments (Output)
                text (1, 1) string
            end
            if ismissing(value)
                text = "string(missing)";
            elseif any(omal.LiteralEncoder.needsCode(char(value)))
                text = "string(" + omal.LiteralEncoder.encodeCharacters(char(value)) + ")";
            else
                text = """" + replace(value, """", """""") + """";
            end
        end

        function text = encodeCharacters(value)
            % encodeCharacters Encode a nonempty character matrix.
            %   Characters that quoted text cannot hold are written by their codes, as
            %   in ['a' char(10) 'b'].
            arguments (Input)
                value char
            end
            arguments (Output)
                text (1, 1) string
            end
            rows = strings(size(value, 1), 1);
            pieceCount = 0;
            for row = 1:size(value, 1)
                line = value(row, :);
                coded = omal.LiteralEncoder.needsCode(line);

                % Split the row where quoted text and codes meet.
                starts = [1, find(diff(coded) ~= 0) + 1];
                stops = [starts(2:end) - 1, numel(line)];
                pieces = strings(1, numel(starts));
                for index = 1:numel(starts)
                    part = line(starts(index):stops(index));
                    if coded(starts(index))
                        pieces(index) = "char(" + omal.LiteralEncoder.bracket(string(double(part)), " ", ";") + ")";
                    else
                        pieces(index) = "'" + string(strrep(part, '''', '''''')) + "'";
                    end
                end
                rows(row) = join(pieces, " ");
                pieceCount = pieceCount + numel(pieces);
            end
            text = join(rows, "; ");
            if pieceCount > 1, text = "[" + text + "]"; end
        end

        function coded = needsCode(line)
            % needsCode Mark the characters of LINE that MATLAB cannot read back from quoted text.
            %   These are NUL, the line breaks LF, VT, FF, and CR, the Unicode
            %   directional formatting characters, which MATLAB rejects, and unpaired
            %   surrogates, which a source file cannot store.
            arguments (Input)
                line (1, :) char
            end
            arguments (Output)
                coded (1, :) logical
            end
            codes = double(line);
            coded = codes == 0 | (codes >= 10 & codes <= 13) | (codes >= 8234 & codes <= 8238) | ...
                (codes >= 8294 & codes <= 8297);
            high = codes >= 55296 & codes <= 56319;
            low = codes >= 56320 & codes <= 57343;
            coded = coded | (high & ~[low(2:end), false]) | (low & ~[false, high(1:end - 1)]);
        end

        function text = bracket(elements, columnMark, rowMark)
            % bracket Join element texts into a matrix, or return the text of a single element.
            arguments (Input)
                elements string
                columnMark (1, 1) string
                rowMark (1, 1) string
            end
            arguments (Output)
                text (1, 1) string
            end
            text = join(join(elements, columnMark, 2), rowMark, 1);
            if ~isscalar(elements), text = "[" + text + "]"; end
        end

        function refuse()
            % refuse Report a value that no supported literal represents.
            error("omal:LiteralEncoder:UnsupportedValue", ...
                "Value cannot be represented as a safe MATLAB literal.");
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
