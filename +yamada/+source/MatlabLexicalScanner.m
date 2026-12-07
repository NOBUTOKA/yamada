classdef MatlabLexicalScanner
    % MatlabLexicalScanner Split MATLAB source without evaluating it.
    %   This static utility recognizes quoted text, line comments, block comments,
    %   balanced delimiters, and continuations while locating complete statements,
    %   and splits the text of one statement into tokens with paired brackets. It
    %   is lexical only and does not claim to parse arbitrary MATLAB grammar.
    %
    %   Example:
    %       statements = yamada.source.MatlabLexicalScanner.splitStatements(source);
    %       tokens = yamada.source.MatlabLexicalScanner.tokenize(statements(1).Text);

    methods (Static)
        function statements = splitStatements(source)
            % splitStatements Return complete statements with original offsets.
            arguments (Input)
                source string
            end
            arguments (Output)
                statements yamada.source.SourceStatement
            end

            % Work with code units so every reported offset maps to the source.
            text = char(source);
            statements = yamada.source.SourceStatement.empty;
            buffer = '';
            codeOffsets = zeros(1, 0);
            startOffset = 0;
            parenDepth = 0;
            bracketDepth = 0;
            braceDepth = 0;
            inCharacterVector = false;
            inString = false;
            [opens, closes] = yamada.source.MatlabLexicalScanner.blockCommentLines(text);
            index = 1;

            % Scan one code unit at a time while preserving statement boundaries.
            while index <= numel(text)
                % Skip a block comment, which only a line holding nothing but its opening starts.
                if opens(index) && ~inCharacterVector && ~inString
                    index = yamada.source.MatlabLexicalScanner.blockCommentEnd(text, index, opens, closes);
                    continue
                end
                character = text(index);
                nextCharacter = char(0);
                if index < numel(text)
                    nextCharacter = text(index + 1);
                end

                % An ellipsis continues the statement: MATLAB ignores the rest of its line,
                % including any text after it, and reads the ellipsis as one space.
                if ~inCharacterVector && ~inString && character == '.' && ...
                        index + 2 <= numel(text) && all(text(index + 1:index + 2) == '.')
                    if startOffset == 0, startOffset = index; end
                    buffer = [buffer ' ']; %#ok<AGROW>
                    codeOffsets(end + 1) = index; %#ok<AGROW>
                    while index <= numel(text) && text(index) ~= newline
                        index = index + 1;
                    end
                    index = index + 1;
                    continue
                end

                % Ignore line comments while allowing the newline to finish code. A %{ or %}
                % that shares its line with other text also starts a line comment.
                if ~inCharacterVector && ~inString && character == '%'
                    while index <= numel(text) && text(index) ~= newline
                        index = index + 1;
                    end
                    continue
                end

                % Establish the span at the first non-whitespace code unit.
                if startOffset == 0 && ~isspace(character)
                    startOffset = index;
                end

                % Respect MATLAB's doubled quote escaping in both text forms.
                if character == '''' && ~inString
                    if inCharacterVector && nextCharacter == ''''
                        buffer = [buffer '''''']; %#ok<AGROW>
                        codeOffsets = [codeOffsets index index + 1]; %#ok<AGROW>
                        index = index + 2;
                        continue
                    end
                    % Adjacent expression-ending characters distinguish transpose from text.
                    isTranspose = ~inCharacterVector && ...
                        ~yamada.source.MatlabLexicalScanner.opensQuotedText(text, index);
                    if ~isTranspose, inCharacterVector = ~inCharacterVector; end
                elseif character == '"' && ~inCharacterVector
                    if inString && nextCharacter == '"'
                        buffer = [buffer '""']; %#ok<AGROW>
                        codeOffsets = [codeOffsets index index + 1]; %#ok<AGROW>
                        index = index + 2;
                        continue
                    end
                    inString = ~inString;
                end

                % Count delimiters only outside quoted text.
                if ~inCharacterVector && ~inString
                    switch character
                        case '('
                            parenDepth = parenDepth + 1;
                        case ')'
                            parenDepth = max(parenDepth - 1, 0);
                        case '['
                            bracketDepth = bracketDepth + 1;
                        case ']'
                            bracketDepth = max(bracketDepth - 1, 0);
                        case '{'
                            braceDepth = braceDepth + 1;
                        case '}'
                            braceDepth = max(braceDepth - 1, 0);
                    end
                end

                % A top-level semicolon or comma always completes the current statement, also in
                % command syntax such as "axis equal, grid on". Like the semicolon, the comma
                % stays in the span, so a setting inserted after the statement follows it.
                if (character == ';' || character == ',') && ~inCharacterVector && ~inString && ...
                        parenDepth == 0 && bracketDepth == 0 && braceDepth == 0
                    statements = yamada.source.MatlabLexicalScanner.appendStatement( ...
                        statements, buffer, startOffset, index, codeOffsets);
                    buffer = '';
                    codeOffsets = zeros(1, 0);
                    startOffset = 0;
                    index = index + 1;
                    continue
                end

                % A top-level newline completes a statement.
                if character == newline && ~inCharacterVector && ~inString && ...
                        parenDepth == 0 && bracketDepth == 0 && braceDepth == 0
                    % The CR of a CRLF line ending belongs to the line break, not the statement,
                    % so a setting inserted at the end of the line stays outside this span.
                    endOffset = index - 1;
                    if endOffset >= 1 && text(endOffset) == char(13), endOffset = endOffset - 1; end
                    statements = yamada.source.MatlabLexicalScanner.appendStatement( ...
                        statements, buffer, startOffset, endOffset, codeOffsets);
                    buffer = '';
                    codeOffsets = zeros(1, 0);
                    startOffset = 0;
                    index = index + 1;
                    continue
                end

                buffer = [buffer character]; %#ok<AGROW>
                codeOffsets(end + 1) = index; %#ok<AGROW>
                index = index + 1;
            end

            % Retain a final unterminated statement for conservative diagnostics.
            statements = yamada.source.MatlabLexicalScanner.appendStatement( ...
                statements, buffer, startOffset, numel(text), codeOffsets);
        end

        function tokens = tokenize(text)
            % tokenize Split statement or expression text into lexical tokens without evaluating it.
            %   TOKENS holds one entry per token in four row vectors of equal length:
            %   Kind, Start, Stop, and Partner. Start and Stop are code-unit offsets in
            %   TEXT; use SourceStatement.CodeOffsets to map them to the source.
            %   Kind is "identifier", "number", "characters", "string", "transpose",
            %   "newline", or "unterminated" for quoted text without its closing quote.
            %   Every other token is punctuation whose Kind is its own text, such as
            %   "(", ",", "=", "==", "~", or "-". An opening bracket and its closing
            %   bracket name each other in Partner; Partner is 0 for every other token
            %   and for an unmatched or mismatched bracket. A closing bracket without a
            %   match also leaves every bracket open before it unpaired.
            %
            %   Quotes follow the rule of splitStatements: a single quote directly after
            %   an identifier, number, closing bracket, quoted text, transpose, or dot
            %   is a transpose, and quoted text consumes its doubled quotes. A newline is
            %   a token because it separates rows inside brackets. An ellipsis and the
            %   rest of its line, including the newline, are white space, as MATLAB
            %   reads a continuation. Comments are white space under the rules of
            %   splitStatements: a line comment ends before its newline, and a block
            %   comment, including the newline of its closing line, is skipped. So text
            %   taken from source, such as an expression spanning lines, can be read
            %   as well as the comment-free text of a statement. White space only
            %   separates tokens; a reader that
            %   needs to know whether two tokens touch compares their offsets. The
            %   tokens do not decide what brackets build or which white space separates
            %   elements; readers of the few statement forms yamada owns decide that.
            %
            %   Example:
            %       tokens = yamada.source.MatlabLexicalScanner.tokenize("x = a(1)'");
            %       tokens.Kind   % ["identifier" "=" "identifier" "(" "number" ")" "transpose"]
            arguments (Input)
                text (1, 1) string
            end
            arguments (Output)
                tokens (1, 1) struct
            end

            code = char(text);
            count = numel(code);
            kinds = strings(1, count);
            starts = zeros(1, count);
            stops = zeros(1, count);
            total = 0;
            position = 1;
            % Classify code units once instead of calling a helper per code unit.
            digits = code >= '0' & code <= '9';
            letters = (code >= 'a' & code <= 'z') | (code >= 'A' & code <= 'Z');
            wordUnits = letters | digits | code == '_';

            [opens, closes] = yamada.source.MatlabLexicalScanner.blockCommentLines(code);

            % Read one token per pass; white space, comments, and continuations produce none.
            while position <= count
                character = code(position);
                last = position;
                if opens(position)
                    position = yamada.source.MatlabLexicalScanner.blockCommentEnd(code, position, opens, closes);
                    continue
                elseif character == newline
                    kind = "newline";
                elseif isspace(character)
                    position = position + 1;
                    continue
                elseif character == '%'
                    % A line comment ends before its line break, which stays a token.
                    while position <= count && code(position) ~= newline
                        position = position + 1;
                    end
                    continue
                elseif character == '.' && position + 2 <= count && all(code(position + 1:position + 2) == '.')
                    while position <= count && code(position) ~= newline
                        position = position + 1;
                    end
                    position = position + 1;
                    continue
                elseif character == '"' || (character == '''' && ~(total > 0 && ...
                        stops(total) == position - 1 && any(kinds(total) == ...
                        ["identifier", "number", ")", "]", "}", "characters", "string", "transpose", "."])))
                    % Quoted text ends at the first quote that is not doubled.
                    kind = "unterminated";
                    last = count;
                    scan = position + 1;
                    while scan <= count
                        if code(scan) == character
                            if scan < count && code(scan + 1) == character
                                scan = scan + 2;
                                continue
                            end
                            kind = "characters";
                            if character == '"', kind = "string"; end
                            last = scan;
                            break
                        end
                        scan = scan + 1;
                    end
                elseif character == ''''
                    kind = "transpose";
                elseif digits(position) || (character == '.' && position < count && digits(position + 1))
                    kind = "number";
                    last = yamada.source.MatlabLexicalScanner.numberEnd(code, digits, position);
                elseif letters(position)
                    kind = "identifier";
                    while last < count && wordUnits(last + 1)
                        last = last + 1;
                    end
                elseif position < count && any(string(code(position:position + 1)) == ...
                        ["==", "~=", "<=", ">=", "&&", "||", ".*", "./", ".\", ".^"])
                    last = position + 1;
                    kind = string(code(position:last));
                else
                    kind = string(character);
                end
                total = total + 1;
                kinds(total) = kind;
                starts(total) = position;
                stops(total) = last;
                position = last + 1;
            end
            kinds = kinds(1:total);
            starts = starts(1:total);
            stops = stops(1:total);

            % Pair brackets. A closing bracket that does not match the innermost opening one
            % stays unpaired and leaves every bracket still open unpaired, so no later closing
            % bracket can pair across it.
            partners = zeros(1, total);
            open = zeros(1, 0);
            for index = 1:total
                switch kinds(index)
                    case {"(", "[", "{"}
                        open(end + 1) = index; %#ok<AGROW>
                    case {")", "]", "}"}
                        if ~isempty(open) && kinds(open(end)) == ...
                                replace(kinds(index), [")", "]", "}"], ["(", "[", "{"])
                            partners(open(end)) = index;
                            partners(index) = open(end);
                            open(end) = [];
                        else
                            open = zeros(1, 0);
                        end
                end
            end
            tokens = struct("Kind", kinds, "Start", starts, "Stop", stops, "Partner", partners);
        end

        function indices = topLevelTokens(tokens, first, last, kind)
            % topLevelTokens Find tokens of KIND between FIRST and LAST outside nested brackets.
            %   A bracket pair is skipped as a whole. An unmatched opening bracket ends
            %   the search, because everything after it is nested.
            arguments (Input)
                tokens (1, 1) struct
                first (1, 1) double
                last (1, 1) double
                kind (1, 1) string
            end
            arguments (Output)
                indices (1, :) double
            end
            indices = zeros(1, 0);
            index = first;
            while index <= last
                if any(tokens.Kind(index) == ["(", "[", "{"])
                    if tokens.Partner(index) == 0, return, end
                    index = tokens.Partner(index);
                elseif tokens.Kind(index) == kind
                    indices(end + 1) = index; %#ok<AGROW>
                end
                index = index + 1;
            end
        end
    end

    methods (Static, Access = {?yamada.source.ComponentNameRewriter})
        function [opens, closes] = blockCommentLines(text)
            % blockCommentLines Mark the first code unit of each line that opens or closes a block comment.
            %   A line is a block comment delimiter only when it holds %{ or %} and
            %   nothing else except horizontal white space, as MATLAB reads it; a
            %   delimiter that shares its line with other text is a line comment.
            %   OPENS and CLOSES are logical rows as long as TEXT.
            arguments (Input)
                text char
            end
            arguments (Output)
                opens (1, :) logical
                closes (1, :) logical
            end
            opens = false(1, numel(text));
            closes = opens;
            opens(regexp(text, '(?m)^[ \t]*%\{[ \t]*\r?$', 'start')) = true;
            closes(regexp(text, '(?m)^[ \t]*%\}[ \t]*\r?$', 'start')) = true;
        end

        function next = blockCommentEnd(text, index, opens, closes)
            % blockCommentEnd Return the code unit after the line that closes the block comment opened at INDEX.
            %   Block comments nest: each opening line inside the comment needs its
            %   own closing line. The closing line's line break belongs to the
            %   comment, so a continued statement resumes on the next code line. An
            %   unclosed comment runs to the end of TEXT.
            arguments (Input)
                text char
                index (1, 1) double
                opens (1, :) logical
                closes (1, :) logical
            end
            arguments (Output)
                next (1, 1) double
            end
            % Walk whole lines from the opening line, counting nested delimiters.
            breaks = find(text == newline);
            line = find(breaks >= index, 1);
            depth = 0;
            next = index;
            while next <= numel(text)
                depth = depth + opens(next) - closes(next);
                if isempty(line) || line > numel(breaks)
                    next = numel(text) + 1;
                    return
                end
                next = breaks(line) + 1;
                line = line + 1;
                if depth == 0, return, end
            end
        end
    end

    methods (Static, Access = private)
        function opens = opensQuotedText(text, index)
            % opensQuotedText Tell whether the quote at INDEX of code outside quoted text opens text.
            %   A double quote always opens text. A single quote is a transpose only when it
            %   directly follows an expression-ending character; whitespace before it makes it
            %   open text, as in ['a' '(']. A preceding single quote outside text ends a
            %   transpose, because splitStatements consumes doubled quotes inside text
            %   first, so a'', a.'' and a''' are repeated transposes. tokenize applies
            %   the same rule to its tokens.
            arguments (Input)
                text char
                index (1, 1) double
            end
            arguments (Output)
                opens (1, 1) logical
            end
            opens = text(index) == '"' || (text(index) == '''' && (index == 1 || ...
                isempty(regexp(text(index - 1), '[\w\]\)}."'''']', 'once'))));
        end

        function last = numberEnd(code, digits, position)
            % numberEnd Return the last code unit of the number that starts at POSITION.
            %   The number is read in MATLAB's units: an exponent keeps its sign, and
            %   an imaginary suffix or a hexadecimal or binary literal with its type
            %   suffix stays one token. A dot before an element-wise operator, a
            %   transpose, or another dot is not part of the number.
            %   DIGITS marks the decimal digits of CODE.
            arguments (Input)
                code char
                digits logical
                position (1, 1) double
            end
            arguments (Output)
                last (1, 1) double
            end
            count = numel(code);
            last = position;

            % Read hexadecimal and binary literals with an optional integer type suffix.
            if code(position) == '0' && position + 2 <= count && any(code(position + 1) == 'xXbB')
                digits = '0123456789abcdefABCDEF';
                if any(code(position + 1) == 'bB'), digits = '01'; end
                if any(code(position + 2) == digits)
                    last = position + 2;
                    while last < count && any(code(last + 1) == digits)
                        last = last + 1;
                    end
                    suffix = regexp(code(last + 1:min(count, last + 3)), '^[su](?:8|16|32|64)', 'match', 'once');
                    last = last + strlength(string(suffix));
                    return
                end
            end

            % Read the integer and fraction digits.
            if code(position) ~= '.'
                while last < count && digits(last + 1)
                    last = last + 1;
                end
                if last < count && code(last + 1) == '.' && ...
                        ~(last + 2 <= count && any(code(last + 2) == '*/\^''.'))
                    last = last + 1;
                end
            end
            while last < count && digits(last + 1)
                last = last + 1;
            end

            % Read the exponent with its sign, then an imaginary suffix.
            if last < count && any(code(last + 1) == 'eEdD')
                digit = last + 2;
                if digit <= count && any(code(digit) == '+-'), digit = digit + 1; end
                if digit <= count && digits(digit)
                    last = digit;
                    while last < count && digits(last + 1)
                        last = last + 1;
                    end
                end
            end
            if last < count && any(code(last + 1) == 'ijIJ')
                last = last + 1;
            end
        end

        function statements = appendStatement(statements, buffer, startOffset, endOffset, codeOffsets)
            % appendStatement Append nonempty trimmed text with a valid span.
            arguments (Input)
                statements yamada.source.SourceStatement
                buffer char
                startOffset double
                endOffset double
                codeOffsets (1, :) double
            end
            arguments (Output)
                statements yamada.source.SourceStatement
            end

            % Ignore whitespace-only regions created by comments and separators.
            text = string(strtrim(buffer));
            if strlength(text) == 0 || startOffset == 0 || endOffset < startOffset
                return
            end
            statements(end + 1) = yamada.source.SourceStatement( ...
                text, yamada.model.SourceSpan(startOffset, endOffset), ...
                codeOffsets(find(~isspace(buffer), 1):find(~isspace(buffer), 1, "last")));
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
