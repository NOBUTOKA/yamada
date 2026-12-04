classdef MatlabLexicalScanner
    % MatlabLexicalScanner Split MATLAB source without evaluating it.
    %   This static utility recognizes quoted text, line comments, block comments,
    %   balanced delimiters, and continuations while locating complete statements.
    %   It is lexical only and does not claim to parse arbitrary MATLAB grammar.
    %
    %   Example:
    %       statements = yamada.source.MatlabLexicalScanner.splitStatements(source);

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
            inBlockComment = false;
            index = 1;

            % Scan one code unit at a time while preserving statement boundaries.
            while index <= numel(text)
                character = text(index);
                nextCharacter = char(0);
                if index < numel(text)
                    nextCharacter = text(index + 1);
                end

                % Ignore block comments without treating their delimiters as code.
                if inBlockComment
                    if character == '%' && nextCharacter == '}'
                        inBlockComment = false;
                        index = index + 2;
                    else
                        index = index + 1;
                    end
                    continue
                end
                if ~inCharacterVector && ~inString && ...
                        character == '%' && nextCharacter == '{'
                    inBlockComment = true;
                    index = index + 2;
                    continue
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

                % Ignore line comments while allowing the newline to finish code.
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
    end

    methods (Static, Access = {?yamada.source.ClassSourceLayout, ?yamada.source.PropertyDeclarationSyntax})
        function opens = opensQuotedText(text, index)
            % opensQuotedText Tell whether the quote at INDEX of code outside quoted text opens text.
            %   A double quote always opens text. A single quote is a transpose only when it
            %   directly follows an expression-ending character; whitespace before it makes it
            %   open text, as in ['a' '(']. A preceding single quote outside text ends a
            %   transpose, because callers consume doubled quotes inside text first, so
            %   a'', a.'' and a''' are repeated transposes.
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
    end

    methods (Static, Access = private)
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
