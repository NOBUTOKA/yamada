classdef ClassSourceLayout
    % ClassSourceLayout Compile the block structure of a class source without execution.
    %   The layout tracks explicit end-delimited scopes so that only blocks
    %   directly inside classdef are read as class blocks. It records instance
    %   methods, the statement owners used by initialization tracing, and the
    %   anchor for generated methods. It never evaluates source code.
    %
    %   Example:
    %       statements = yamada.source.MatlabLexicalScanner.splitStatements(source);
    %       layout = yamada.source.ClassSourceLayout.analyze(statements);

    methods (Static)
        function [layout, propertyBlocks] = analyze(statements)
            % analyze Track explicit block scopes and complete instance method spans.
            %   PROPERTYBLOCKS lists each properties block directly inside classdef
            %   whose matching end was found, with the statement indices of its
            %   opening and end and whether its attributes allow assignment. Blocks
            %   closed before a structural error remain listed even when the layout
            %   is not valid; a block left open is omitted. LAYOUT.VALID tells
            %   whether every block was closed and every function header named,
            %   so that method ranges are known; when it is false,
            %   LAYOUT.UNRESOLVED is the index of the first statement that
            %   decided it: an end without a block, a function header whose name
            %   is not read, or the opening of a block left open.
            arguments (Input)
                statements yamada.source.SourceStatement
            end
            arguments (Output)
                layout (1, 1) struct
                propertyBlocks struct
            end

            % Explicit end-delimited scopes avoid interpreting arbitrary expressions as structure.
            layout = struct("Valid", true, "Direct", false(1, numel(statements)), ...
                "StraightLine", false(1, numel(statements)), ...
                "Owner", strings(1, numel(statements)), "ClassName", "", ...
                "InstanceNames", strings(1, 0), ...
                "Methods", struct("Name", {}, "Span", {}, "Signature", {}, "NameToken", {}), "MethodAnchor", 0, "Unresolved", 0);
            stack = struct("Kind", {}, "Name", {}, "Start", {}, "Instance", {}, "Index", {}, "NameToken", {});
            propertyBlocks = struct("Start", {}, "End", {}, "Assignable", {});
            constructorTry = zeros(1, numel(statements));
            % Blocks open and close by the scanner's rule; the stack adds what the layout records.
            kinds = strings(1, 0);
            for index = 1:numel(statements)
                text = char(strtrim(statements(index).Text));
                opened = numel(kinds);
                kinds = yamada.source.MatlabLexicalScanner.nextBlocks(kinds, statements(index).Text);
                opened = numel(kinds) > opened;
                % Associate branch statements with their method, excluding nested bodies.
                instanceBody = numel(stack) >= 3 && ...
                    stack(1).Kind == "classdef" && stack(2).Kind == "methods" && ...
                    stack(2).Instance && stack(3).Kind == "function" && ...
                    nnz(string({stack.Kind}) == "function") == 1;
                if instanceBody, layout.Owner(index) = stack(3).Name; end
                layout.StraightLine(index) = instanceBody && numel(stack) == 3;
                if instanceBody && numel(stack) == 4 && stack(4).Kind == "try" && ...
                        stack(3).Name == layout.ClassName
                    constructorTry(index) = stack(4).Start;
                end
                token = regexp(text, '^([A-Za-z]\w*)(?!\w)', 'tokens', 'once');
                if isempty(token), continue, end
                keyword = string(token{1});
                if keyword == "classdef"
                    declaration = regexp(text, '^classdef(?:\s*\([^)]*\))?\s+(\w+)', 'tokens', 'once');
                    if ~isempty(declaration), layout.ClassName = string(declaration{1}); end
                end
                if keyword == "end" && ~isempty(regexp(text, '^end\s*$', 'once'))
                    if isempty(stack)
                        layout.Valid = false;
                        layout.Unresolved = index;
                        break
                    end
                    block = stack(end);
                    stack(end) = [];
                    if block.Kind == "function" && block.Instance
                        layout.Methods(end + 1) = struct("Name", block.Name, ...
                            "Span", yamada.model.SourceSpan(block.Start, statements(index).Span.EndOffset), ...
                            "Signature", yamada.source.CallbackMethodSignature(statements(block.Index:index)), ...
                            "NameToken", block.NameToken);
                    elseif block.Kind == "properties" && isscalar(stack)
                        propertyBlocks(end + 1) = struct("Start", block.Index, "End", index, ...
                            "Assignable", yamada.source.ClassSourceLayout.assignableBlock(statements(block.Index).Text)); %#ok<AGROW>
                    elseif block.Kind == "methods" && block.Instance && layout.MethodAnchor == 0
                        layout.MethodAnchor = statements(index).Span.StartOffset - 1;
                    elseif block.Kind == "try"
                        % A cleanup-and-rethrow constructor catch cannot return a live app.
                        owned = find(constructorTry == block.Start);
                        catches = owned(startsWith(strtrim(string({statements(owned).Text})), "catch "));
                        if isscalar(catches)
                            tail = string({statements(catches:index - 1).Text});
                            caught = regexp(tail(1), '^catch\s+(\w+)$', 'tokens', 'once');
                            if numel(tail) == 3 && ~isempty(caught) && ...
                                    ~isempty(regexp(tail(2), '^delete\s*\(\s*app\s*\)$', 'once')) && ...
                                    ~isempty(regexp(tail(3), '^rethrow\s*\(\s*' + string(caught{1}) + '\s*\)$', 'once'))
                                layout.StraightLine(owned(owned < catches)) = true;
                                layout.Owner(catches:index - 1) = "";
                            end
                        end
                    end
                    continue
                end
                layout.Direct(index) = numel(stack) == 3 && ...
                    stack(1).Kind == "classdef" && stack(2).Kind == "methods" && ...
                    stack(2).Instance && stack(3).Kind == "function" && ...
                    stack(3).Name == "createComponents";
                if opened
                    name = "";
                    nameToken = 0;
                    instance = false;
                    if keyword == "methods"
                        instance = isempty(regexp(text, '(?<!\w)(Static|Abstract|External)(?!\w)', 'once'));
                    elseif keyword == "function"
                        [name, nameToken] = yamada.source.ClassSourceLayout.functionName(statements(index).Text);
                        % Keep tracking scopes so later class members are still found.
                        if name == "" && layout.Valid
                            layout.Valid = false;
                            layout.Unresolved = index;
                        end
                        instance = numel(stack) == 2 && stack(2).Kind == "methods" && stack(2).Instance;
                        if instance, layout.InstanceNames(end + 1) = name; end
                    end
                    stack(end + 1) = struct("Kind", keyword, "Name", name, ...
                        "Start", statements(index).Span.StartOffset, "Instance", instance, "Index", index, ...
                        "NameToken", nameToken); %#ok<AGROW>
                end
            end
            if layout.Valid && ~isempty(stack)
                layout.Valid = false;
                layout.Unresolved = stack(end).Index;
            end
        end
    end

    methods (Static, Access = private)
        function result = assignableBlock(text)
            % assignableBlock Decide from literal attributes whether a properties block accepts assignment.
            %   Constant and Dependent properties cannot hold created components. Only
            %   an omitted value, a leading ~, true, and false are read; any other
            %   value would need evaluation, so the block is not treated as assignable.
            arguments (Input)
                text (1, 1) string
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = false;
            code = char(text);
            tokens = yamada.source.MatlabLexicalScanner.tokenize(text);
            count = numel(tokens.Kind);

            % Read the attribute list as the parenthesized remainder of the statement.
            if count == 0 || tokens.Kind(1) ~= "identifier" || ...
                    ~strcmp(code(tokens.Start(1):tokens.Stop(1)), 'properties')
                return
            end
            if count > 1 && (tokens.Kind(2) ~= "(" || tokens.Partner(2) ~= count)
                return
            end
            separators = [2, yamada.source.MatlabLexicalScanner.topLevelTokens(tokens, 3, count - 1, ","), count];
            if count == 1, separators = [1, 2]; end

            % Each attribute is an optional ~, a name, and an optional = value.
            for index = 1:numel(separators) - 1
                first = separators(index) + 1;
                last = separators(index + 1) - 1;
                if first > last, continue, end
                negated = tokens.Kind(first) == "~";
                if negated, first = first + 1; end
                if first > last || tokens.Kind(first) ~= "identifier", return, end
                name = code(tokens.Start(first):tokens.Stop(first));
                if first < last && tokens.Kind(first + 1) ~= "=", return, end
                value = "";
                if first + 1 < last, value = string(code(tokens.Start(first + 2):tokens.Stop(last))); end
                if ~any(strcmpi(name, ["Constant", "Dependent"])), continue, end
                if negated
                    if first < last, return, end
                    enabled = false;
                elseif value == "" || value == "true"
                    enabled = true;
                elseif value == "false"
                    enabled = false;
                else
                    return
                end
                if enabled, return, end
            end
            result = true;
        end

        function [name, token] = functionName(text)
            % functionName Return the name declared by a function header, or "" for another statement.
            %   Bracketed or single outputs followed by "=" are skipped, so in
            %   function out = name(app) the name is name, and a get. or set.
            %   accessor prefix is kept, written without the white space or
            %   continuation MATLAB allows around its dot. The name must end the
            %   statement or be followed by its argument list. TOKEN is the index
            %   of the name's first token among the tokens of TEXT, or 0.
            arguments (Input)
                text (1, 1) string
            end
            arguments (Output)
                name (1, 1) string
                token (1, 1) double
            end
            name = "";
            token = 0;
            code = char(text);
            tokens = yamada.source.MatlabLexicalScanner.tokenize(text);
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
