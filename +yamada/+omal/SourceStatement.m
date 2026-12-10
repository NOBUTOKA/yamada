classdef SourceStatement
    % SourceStatement Represent one lexically complete MATLAB source statement.
    %   This immutable value class retains comment-free statement text, its
    %   original source range, the blocks open before it, where its command
    %   arguments start when it uses command syntax, whether it ends with a
    %   separator, and whether it is a control body attached to its header.
    %   It does not interpret
    %   MATLAB syntax further or evaluate source code.
    %
    %   Example:
    %       statement = yamada.omal.SourceStatement( ...
    %           "app.Label.Text = 'Ready'", yamada.omal.SourceSpan(1, 25));

    properties (SetAccess = private)
        % Text - Comment-free source text for the complete statement.
        Text string = ""
        % Span - Inclusive offset range of the original statement.
        Span yamada.omal.SourceSpan = yamada.omal.SourceSpan.empty
        % Blocks - Kinds of the blocks open before the statement, outermost first, as MatlabLexicalScanner.nextBlocks names them.
        Blocks string = strings(1, 0)
        % CommandStart - Position in Text where command arguments start, or 0 for a statement in function syntax.
        CommandStart double = 0
        % Terminated - Whether the last code unit of Span is the semicolon or comma that the scanner ended the statement with.
        Terminated logical = false
        % Attached - Whether the statement is a control body that starts directly after its header, so it cannot use command syntax.
        Attached logical = false
    end

    properties (Dependent, SetAccess = private)
        % CodeOffsets - Current absolute offsets projected from the statement-local code positions.
        CodeOffsets double
    end

    properties (Access = private)
        RelativeCodeOffsets double = zeros(1, 0)
    end

    methods
        function obj = SourceStatement(text, span, codeOffsets, blocks, commandStart, terminated, attached)
            % SourceStatement Create an immutable statement and source range.
            arguments (Input)
                text string = ""
                span yamada.omal.SourceSpan = yamada.omal.SourceSpan.empty
                codeOffsets (1, :) double = zeros(1, 0)
                blocks (1, :) string = strings(1, 0)
                commandStart (1, 1) double = 0
                terminated (1, 1) logical = false
                attached (1, 1) logical = false
            end
            arguments (Output)
                obj (1, 1) yamada.omal.SourceStatement
            end

            % Store lexical output without making semantic assumptions.
            obj.Text = text;
            obj.Span = span;
            obj.Blocks = blocks;
            obj.CommandStart = commandStart;
            obj.Terminated = terminated;
            obj.Attached = attached;
            if ~isempty(codeOffsets) && numel(codeOffsets) ~= strlength(text)
                error("omal:SourceStatement:InvalidOffsets", ...
                    "Code offsets must identify every code unit of the statement text.");
            end
            base = 0;
            if ~isempty(span), base = span.StartOffset; end
            obj.RelativeCodeOffsets = codeOffsets - base;
        end

        function offsets = get.CodeOffsets(obj)
            % get.CodeOffsets Project current absolute positions without mutating stored local offsets.
            arguments (Input)
                obj (1, 1) yamada.omal.SourceStatement
            end
            arguments (Output)
                offsets (1, :) double
            end
            base = 0;
            if ~isempty(obj.Span), base = obj.Span.StartOffset; end
            offsets = obj.RelativeCodeOffsets + base;
        end

        function blocks = blocksAfter(obj)
            % blocksAfter Return the blocks open after the statement, where reading may resume.
            arguments (Input)
                obj (1, 1) yamada.omal.SourceStatement
            end
            arguments (Output)
                blocks (1, :) string
            end
            blocks = yamada.omal.MatlabLexicalScanner.nextBlocks(obj.Blocks, obj.Text);
        end

        function tokens = tokens(obj)
            % tokens Split the statement into lexical tokens without evaluating it.
            %   TOKENS has the form MatlabLexicalScanner.tokenizeText describes, with
            %   Start and Stop as positions in Text; obj.CodeOffsets(tokens.Start)
            %   gives a position in the source. When the statement uses command
            %   syntax, each of its arguments is one command-argument token, split
            %   as MATLAB passes the arguments. For text that is not held in a
            %   SourceStatement, use tokenizeText, which reads only function syntax.
            arguments (Input)
                obj (1, 1) yamada.omal.SourceStatement
            end
            arguments (Output)
                tokens (1, 1) struct
            end
            % A continuation is one space in Text, after which the source jumps to the next line.
            continuations = false(1, strlength(obj.Text));
            if obj.CommandStart > 0 && numel(obj.RelativeCodeOffsets) == numel(continuations)
                code = char(obj.Text);
                continuations(1:end - 1) = diff(obj.RelativeCodeOffsets) > 1 & code(1:end - 1) == ' ';
            end
            tokens = yamada.omal.MatlabLexicalScanner.scanTokens(obj.Text, obj.CommandStart, continuations);
        end

        function obj = withText(obj, text, span, codeOffsets)
            % withText Replace the text and its positions while keeping how the statement is read.
            %   The blocks, the command arguments, the terminator, and whether the
            %   statement is an attached body stay those of OBJ, so a
            %   literal edit that keeps the statement's syntax keeps its reading.
            arguments (Input)
                obj (1, 1) yamada.omal.SourceStatement
                text (1, 1) string
                span (1, 1) yamada.omal.SourceSpan
                codeOffsets (1, :) double
            end
            arguments (Output)
                obj (1, 1) yamada.omal.SourceStatement
            end
            obj = yamada.omal.SourceStatement(text, span, codeOffsets, obj.Blocks, obj.CommandStart, ...
                obj.Terminated, obj.Attached);
        end

        function obj = withSpans(obj, spans)
            % withSpans Adopt vector-prepared positions without per-statement reconstruction.
            arguments (Input)
                obj (1, :) yamada.omal.SourceStatement
                spans (1, :) cell
            end
            arguments (Output)
                obj (1, :) yamada.omal.SourceStatement
            end
            assert(numel(obj) == numel(spans));
            for index = 1:numel(obj)
                obj(index).Span = spans{index};
            end
        end

        function obj = withSpan(obj, span)
            % withSpan Relocate unchanged syntax while retaining shared statement-local positions.
            arguments (Input)
                obj (1, 1) yamada.omal.SourceStatement
                span (1, 1) yamada.omal.SourceSpan
            end
            arguments (Output)
                obj (1, 1) yamada.omal.SourceStatement
            end
            assert(~isempty(obj.Span) && ...
                span.EndOffset - span.StartOffset == obj.Span.EndOffset - obj.Span.StartOffset, ...
                "omal:SourceStatement:ChangedSyntax", "Changed statement syntax requires local rescanning.");
            obj.Span = span;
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
