classdef SourceStatement
    % SourceStatement Represent one lexically complete MATLAB source statement.
    %   Objects are immutable and usually come from
    %   MatlabLexicalScanner.splitStatements. Each holds the statement's text
    %   without comments, its position in the source, and how it is read.
    %
    %   Example:
    %       statement = omal.MatlabLexicalScanner.splitStatements("disp big");
    %       statement.CommandStart   % 6
    %       tokens = statement.tokens();
    %       tokens.Kind              % ["identifier" "command-argument"]

    properties (SetAccess = private)
        % Text - Comment-free source text for the complete statement.
        Text string = ""
        % Span - Inclusive offset range of the original statement.
        Span omal.SourceSpan = omal.SourceSpan.empty
        % Blocks - Kinds of the blocks open before the statement, outermost first, as MatlabLexicalScanner.nextBlocks names them.
        Blocks string = strings(1, 0)
        % CommandStart - Position in Text where command arguments start, or 0 for a statement in function syntax.
        CommandStart double = 0
        % Terminated - Whether the last code unit of Span is the semicolon or comma that the scanner ended the statement with.
        Terminated logical = false
        % Attached - Whether the statement is a control body that starts directly after its header, so it cannot use command syntax.
        Attached logical = false
        % FileOmitsFunctionEnds - Whether the statement was read in a function file that omits the end of every function.
        FileOmitsFunctionEnds logical = false
    end

    properties (Dependent, SetAccess = private)
        % CodeOffsets - Current absolute offsets projected from the statement-local code positions.
        CodeOffsets double
    end

    properties (Access = private)
        RelativeCodeOffsets double = zeros(1, 0)
    end

    methods
        function obj = SourceStatement(text, span, codeOffsets, blocks, commandStart, terminated, attached, fileOmitsFunctionEnds)
            % SourceStatement Create a statement from its text and position.
            %   Use MatlabLexicalScanner.splitStatements to read source; this
            %   constructor stores the parts as given. Every argument is optional.
            %
            %   Arguments:
            %     text         String scalar. Code without comments, not a file name.
            %                  Default: "".
            %     span         Scalar omal.SourceSpan, or empty when unknown. Range in
            %                  the source. Default: empty.
            %     codeOffsets  Numeric row vector. Source offset of each code unit of
            %                  text, or empty when unknown. Default: empty.
            %     blocks       String row vector. See Blocks. Default: empty.
            %     commandStart           Numeric scalar. See CommandStart. Default: 0.
            %     terminated             Logical scalar. See Terminated. Default: false.
            %     attached               Logical scalar. See Attached. Default: false.
            %     fileOmitsFunctionEnds  Logical scalar. See FileOmitsFunctionEnds.
            %                            Default: false.
            %
            %   Returns:
            %     obj  Scalar omal.SourceStatement.
            arguments (Input)
                text (1, 1) string = ""
                span omal.SourceSpan {mustBeScalarOrEmpty} = omal.SourceSpan.empty
                codeOffsets (1, :) double = zeros(1, 0)
                blocks (1, :) string = strings(1, 0)
                commandStart (1, 1) double = 0
                terminated (1, 1) logical = false
                attached (1, 1) logical = false
                fileOmitsFunctionEnds (1, 1) logical = false
            end
            arguments (Output)
                obj (1, 1) omal.SourceStatement
            end

            % Store lexical output without making semantic assumptions.
            obj.Text = text;
            obj.Span = span;
            obj.Blocks = blocks;
            obj.CommandStart = commandStart;
            obj.Terminated = terminated;
            obj.Attached = attached;
            obj.FileOmitsFunctionEnds = fileOmitsFunctionEnds;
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
                obj (1, 1) omal.SourceStatement
            end
            arguments (Output)
                offsets (1, :) double
            end
            base = 0;
            if ~isempty(obj.Span), base = obj.Span.StartOffset; end
            offsets = obj.RelativeCodeOffsets + base;
        end

        function blocks = blocksAfter(obj)
            % blocksAfter Return the blocks open after the statement.
            %   Pass them to MatlabLexicalScanner.splitStatements to read the source
            %   that follows the statement.
            %
            %   Returns:
            %     blocks  String row vector. Block kinds, outermost first.
            arguments (Input)
                obj (1, 1) omal.SourceStatement
            end
            arguments (Output)
                blocks (1, :) string
            end
            blocks = omal.MatlabLexicalScanner.nextBlocks( ...
                obj.Blocks, obj.Text, FileOmitsFunctionEnds=obj.FileOmitsFunctionEnds);
        end

        function tokens = tokens(obj)
            % tokens Split the statement into tokens.
            %   Unlike MatlabLexicalScanner.tokenizeText, this method reads command
            %   syntax: each command argument is one "command-argument" token, split
            %   as MATLAB splits the arguments.
            %
            %   Returns:
            %     tokens  Scalar struct with the fields Kind, Start, Stop, and Partner
            %             that tokenizeText describes. Start and Stop are positions in
            %             Text; CodeOffsets(tokens.Start) maps them to the source.
            %
            %   Example:
            %       statement = omal.MatlabLexicalScanner.splitStatements("show x(a b) c");
            %       tokens = statement.tokens();
            %       extractBetween(statement.Text, tokens.Start(2), tokens.Stop(2))   % "x(a b)"
            arguments (Input)
                obj (1, 1) omal.SourceStatement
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
            tokens = omal.MatlabLexicalScanner.scanTokens(obj.Text, obj.CommandStart, continuations);
        end

        function obj = withText(obj, text, span, codeOffsets)
            % withText Replace the text and position, keeping how the statement is read.
            %   Use it for an edit that keeps the statement's syntax, such as a changed
            %   literal. For any other edit, read the source again.
            %
            %   Arguments:
            %     text         String scalar. New code without comments.
            %     span         Scalar omal.SourceSpan. New range in the source.
            %     codeOffsets  Numeric row vector. Source offset of each code unit of
            %                  text, or empty when unknown.
            %
            %   Returns:
            %     obj  Scalar omal.SourceStatement. The changed copy.
            arguments (Input)
                obj (1, 1) omal.SourceStatement
                text (1, 1) string
                span (1, 1) omal.SourceSpan
                codeOffsets (1, :) double
            end
            arguments (Output)
                obj (1, 1) omal.SourceStatement
            end
            obj = omal.SourceStatement(text, span, codeOffsets, obj.Blocks, obj.CommandStart, ...
                obj.Terminated, obj.Attached, obj.FileOmitsFunctionEnds);
        end

        function obj = withSpans(obj, spans)
            % withSpans Move several unchanged statements to new positions.
            %   Unlike withSpan, this method does not check the span lengths.
            %
            %   Arguments:
            %     spans  Cell row vector with one omal.SourceSpan per statement of obj.
            %
            %   Returns:
            %     obj  Row vector of omal.SourceStatement. The moved copies.
            arguments (Input)
                obj (1, :) omal.SourceStatement
                spans (1, :) cell
            end
            arguments (Output)
                obj (1, :) omal.SourceStatement
            end
            assert(numel(obj) == numel(spans));
            for index = 1:numel(obj)
                obj(index).Span = spans{index};
            end
        end

        function obj = withSpan(obj, span)
            % withSpan Move the unchanged statement to a new position.
            %
            %   Arguments:
            %     span  Scalar omal.SourceSpan. New range, as long as the current one;
            %           a different length is an error.
            %
            %   Returns:
            %     obj  Scalar omal.SourceStatement. The moved copy.
            arguments (Input)
                obj (1, 1) omal.SourceStatement
                span (1, 1) omal.SourceSpan
            end
            arguments (Output)
                obj (1, 1) omal.SourceStatement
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
