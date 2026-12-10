classdef SourceBlocks
    % SourceBlocks Describe the end-delimited blocks of MATLAB statements and their nesting.
    %   This immutable value class lists every block that the statements open,
    %   or that is open where they start, with its kind, the statements that
    %   open and close it, its parent block, its declared name, and its
    %   attribute list split into entries. It records the innermost block of
    %   each statement. Blocks open and close by the rule of
    %   MatlabLexicalScanner.nextBlocks, so for every statement the kinds of
    %   its innermost block and that block's ancestors, outermost first, are
    %   the statement's Blocks, except that "function-body" is recorded as
    %   "function". Attribute values are kept as source text and never
    %   evaluated.
    %
    %   Example:
    %       statements = omal.MatlabLexicalScanner.splitStatements(source);
    %       blocks = omal.SourceBlocks.analyze(statements);

    properties (SetAccess = private)
        % Blocks - One entry per block in opening order, with fields Kind, Name, NameToken, Open, Close, Parent, Attributes, and AttributesRead.
        %   Kind is the block keyword. Name is the declared name of a classdef
        %   or function block, with a get. or set. accessor prefix kept, and ""
        %   otherwise or when it is not read; NameToken is the index of the
        %   name's first token in the tokens of the opening statement, or 0.
        %   Open and Close are the indices of the opening statement and of the
        %   end statement, 0 for a block open before the first statement or
        %   left open after the last. A function read with FileOmitsFunctionEnds has
        %   no end statement, so its Close is 0; the next function or the end of
        %   the statements ends it. Parent is the index of the enclosing
        %   block, or 0. Attributes lists the entries of the parenthesized
        %   attribute list of a classdef, methods, properties, or events
        %   block, with fields Name, Negated, and Value, where Value is the
        %   source text after "=", or "" when there is none. AttributesRead is
        %   false when that list could not be split into such entries.
        Blocks struct = struct("Kind", {}, "Name", {}, "NameToken", {}, "Open", {}, "Close", {}, ...
            "Parent", {}, "Attributes", {}, "AttributesRead", {})
        % Innermost - Index of the innermost block of each statement, or 0 at the top level.
        %   A statement that opens a block belongs to the enclosing block, and an
        %   end statement belongs to the block it closes. A function statement
        %   that ends the function before it, in a file that omits function
        %   ends, belongs to the level that function was opened at.
        Innermost double = zeros(1, 0)
        % Unmatched - Index of the first end statement that has no open block to close, or 0.
        Unmatched double = 0
    end

    properties (Dependent, SetAccess = private)
        % Valid - Whether every end closes a block and every block opened by the statements is closed, apart from functions that omit their end.
        Valid logical
        % Unresolved - Index of the statement that makes the structure invalid, or 0 when it is valid.
        %   It is the first unmatched end, or else the opening statement of the
        %   last block opened and left open. A function that omits its end is
        %   not left open.
        Unresolved double
    end

    properties (Access = private)
        % OmittedEnds marks the function blocks that end without an end statement.
        OmittedEnds logical = false(1, 0)
    end

    methods (Static)
        function obj = analyze(statements)
            % analyze Track the blocks that STATEMENTS open and close.
            %   The blocks open where the first statement starts are those of its
            %   Blocks; later blocks follow from the statement texts.
            arguments (Input)
                statements (1, :) omal.SourceStatement
            end
            arguments (Output)
                obj (1, 1) omal.SourceBlocks
            end
            obj = omal.SourceBlocks();
            obj.Innermost = zeros(1, numel(statements));
            if isempty(statements), return, end

            % Blocks open before the first statement have no opening statement.
            kinds = statements(1).Blocks;
            open = zeros(1, 0);
            for kind = kinds
                obj = obj.addBlock(kind, open, 0, omal.SourceStatement.empty);
                open(end + 1) = numel(obj.Blocks); %#ok<AGROW>
            end

            % Each statement opens, closes, or leaves the blocks by the scanner's rule.
            for index = 1:numel(statements)
                text = statements(index).Text;
                omitted = statements(index).FileOmitsFunctionEnds;
                if ~isempty(open), obj.Innermost(index) = open(end); end
                before = numel(kinds);
                [kinds, ended] = omal.MatlabLexicalScanner.nextBlocks(kinds, text, omitted);
                if ended
                    % A function without end ends at the next one, which stands at the enclosing level.
                    open(end) = [];
                    obj.Innermost(index) = 0;
                    if ~isempty(open), obj.Innermost(index) = open(end); end
                    obj = obj.addBlock(kinds(end), open, index, statements(index));
                    obj.OmittedEnds(end) = true;
                    open(end + 1) = numel(obj.Blocks); %#ok<AGROW>
                elseif numel(kinds) > before
                    obj = obj.addBlock(kinds(end), open, index, statements(index));
                    obj.OmittedEnds(end) = omitted && kinds(end) == "function" && numel(kinds) == 1;
                    open(end + 1) = numel(obj.Blocks); %#ok<AGROW>
                elseif numel(kinds) < before
                    obj.Blocks(open(end)).Close = index;
                    open(end) = [];
                elseif before == 0 && strtrim(text) == "end" && obj.Unmatched == 0
                    obj.Unmatched = index;
                end
            end
        end
    end

    methods
        function result = get.Valid(obj)
            % get.Valid Tell whether the block structure is complete.
            arguments (Input)
                obj (1, 1) omal.SourceBlocks
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = obj.Unresolved == 0;
        end

        function result = get.Unresolved(obj)
            % get.Unresolved Locate the statement that makes the structure invalid.
            arguments (Input)
                obj (1, 1) omal.SourceBlocks
            end
            arguments (Output)
                result (1, 1) double
            end
            result = obj.Unmatched;
            if result > 0 || isempty(obj.Blocks), return, end
            left = [obj.Blocks.Open] > 0 & [obj.Blocks.Close] == 0 & ~obj.OmittedEnds;
            if any(left), result = max([obj.Blocks(left).Open]); end
        end
    end

    methods (Access = private)
        function obj = addBlock(obj, kind, open, index, statement)
            % addBlock Append a block of KIND opened by STATEMENT, at INDEX, inside the OPEN blocks.
            arguments (Input)
                obj (1, 1) omal.SourceBlocks
                kind (1, 1) string
                open (1, :) double
                index (1, 1) double
                statement omal.SourceStatement
            end
            arguments (Output)
                obj (1, 1) omal.SourceBlocks
            end
            % A function stays one block while the scanner tracks which part of it is read.
            if kind == "function-body", kind = "function"; end
            parent = 0;
            if ~isempty(open), parent = open(end); end
            name = "";
            nameToken = 0;
            attributes = struct("Name", {}, "Negated", {}, "Value", {});
            read = true;
            if index > 0
                text = statement.Text;
                tokens = statement.tokens();
                if kind == "function"
                    [name, nameToken] = omal.SourceBlocks.functionName(text, tokens);
                elseif any(kind == ["classdef", "methods", "properties", "events"])
                    [attributes, read, last] = omal.SourceBlocks.attributeList(text, tokens, kind == "classdef");
                    if kind == "classdef" && read && last < numel(tokens.Kind) && tokens.Kind(last + 1) == "identifier"
                        nameToken = last + 1;
                        name = extractBetween(text, tokens.Start(nameToken), tokens.Stop(nameToken));
                    end
                end
            end
            obj.Blocks(end + 1) = struct("Kind", kind, "Name", name, "NameToken", nameToken, ...
                "Open", index, "Close", 0, "Parent", parent, "Attributes", attributes, "AttributesRead", read);
            obj.OmittedEnds(numel(obj.Blocks)) = false;
        end
    end

    methods (Static, Access = private)
        function [attributes, read, last] = attributeList(text, tokens, prefix)
            % attributeList Split the attribute list after the keyword of a block statement into entries.
            %   The list is the parenthesized group after the keyword. Unless
            %   PREFIX is true, as for classdef, whose name follows the list, the
            %   group must end the statement. Each entry is an optional ~, a name,
            %   and an optional "=" with a value; an entry of another form makes
            %   READ false. LAST is the index of the last token of the keyword and
            %   its list.
            arguments (Input)
                text (1, 1) string
                tokens (1, 1) struct
                prefix (1, 1) logical
            end
            arguments (Output)
                attributes (1, :) struct
                read (1, 1) logical
                last (1, 1) double
            end
            attributes = struct("Name", {}, "Negated", {}, "Value", {});
            read = true;
            last = 1;
            count = numel(tokens.Kind);
            if count < 2 || tokens.Kind(2) ~= "("
                % Only classdef may follow its keyword with something other than a list.
                read = prefix || count < 2;
                return
            end
            last = tokens.Partner(2);
            if last == 0 || (~prefix && last ~= count)
                read = false;
                return
            end
            separators = [2, omal.MatlabLexicalScanner.topLevelTokens(tokens, 3, last - 1, ","), last];

            % Read each entry without evaluating its value.
            for index = 1:numel(separators) - 1
                first = separators(index) + 1;
                final = separators(index + 1) - 1;
                if first > final, continue, end
                negated = tokens.Kind(first) == "~";
                if negated, first = first + 1; end
                if first > final || tokens.Kind(first) ~= "identifier" || ...
                        (first < final && (tokens.Kind(first + 1) ~= "=" || negated))
                    attributes = attributes([]);
                    read = false;
                    return
                end
                value = "";
                if first + 1 < final
                    value = extractBetween(text, tokens.Start(first + 2), tokens.Stop(final));
                end
                attributes(end + 1) = struct("Name", extractBetween(text, tokens.Start(first), tokens.Stop(first)), ...
                    "Negated", negated, "Value", value); %#ok<AGROW>
            end
        end

        function [name, token] = functionName(text, tokens)
            % functionName Return the name declared by a function header, or "" when it is not read.
            %   Bracketed or single outputs followed by "=" are skipped, so in
            %   function out = name(app) the name is name, and a get. or set.
            %   accessor prefix is kept, written without the white space or
            %   continuation MATLAB allows around its dot. The name must end the
            %   statement or be followed by its argument list. TOKEN is the index
            %   of the name's first token among TOKENS, or 0.
            arguments (Input)
                text (1, 1) string
                tokens (1, 1) struct
            end
            arguments (Output)
                name (1, 1) string
                token (1, 1) double
            end
            name = "";
            token = 0;
            code = char(text);
            count = numel(tokens.Kind);
            if count < 2 || tokens.Kind(1) ~= "identifier" || ~strcmp(code(tokens.Start(1):tokens.Stop(1)), 'function')
                return
            end

            % MATLAB needs no space after function when outputs are bracketed.
            index = 2;
            if tokens.Kind(index) == "[" && tokens.Partner(index) > 0 && tokens.Partner(index) < count && ...
                    tokens.Kind(tokens.Partner(index) + 1) == "="
                index = tokens.Partner(index) + 2;
            elseif index < count && tokens.Kind(index) == "identifier" && tokens.Kind(index + 1) == "="
                index = index + 2;
            end
            if index > count || tokens.Kind(index) ~= "identifier", return, end
            last = index;
            declared = string(code(tokens.Start(index):tokens.Stop(index)));
            % An accessor name may hold white space or a continuation around its dot, as MATLAB allows.
            if any(declared == ["get", "set"]) && last + 2 <= count && ...
                    tokens.Kind(last + 1) == "." && tokens.Kind(last + 2) == "identifier"
                last = last + 2;
                declared = declared + "." + string(code(tokens.Start(last):tokens.Stop(last)));
            end
            if last < count && tokens.Kind(last + 1) ~= "(", return, end
            name = declared;
            token = index;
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
