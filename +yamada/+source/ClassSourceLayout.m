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
            %   is not valid; a block left open is omitted.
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
                "Methods", struct("Name", {}, "Span", {}, "Signature", {}), "MethodAnchor", 0);
            stack = struct("Kind", {}, "Name", {}, "Start", {}, "Instance", {}, "Index", {});
            propertyBlocks = struct("Start", {}, "End", {}, "Assignable", {});
            constructorTry = zeros(1, numel(statements));
            for index = 1:numel(statements)
                text = char(strtrim(statements(index).Text));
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
                    if isempty(stack), layout.Valid = false; break, end
                    block = stack(end);
                    stack(end) = [];
                    if block.Kind == "function" && block.Instance
                        layout.Methods(end + 1) = struct("Name", block.Name, ...
                            "Span", yamada.model.SourceSpan(block.Start, statements(index).Span.EndOffset), ...
                            "Signature", yamada.source.CallbackMethodSignature(statements(block.Index:index)));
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
                % Class block keywords are also ordinary introspection function names.
                if any(keyword == ["methods", "properties", "events", "enumeration"]) && ...
                        ~(isscalar(stack) && stack(1).Kind == "classdef")
                    continue
                end
                if any(keyword == ["classdef", "methods", "properties", "events", "enumeration", ...
                        "function", "arguments", "if", "for", "parfor", "while", "switch", "try", "spmd"])
                    name = "";
                    instance = false;
                    if keyword == "methods"
                        instance = isempty(regexp(text, '(?<!\w)(Static|Abstract|External)(?!\w)', 'once'));
                    elseif keyword == "function"
                        % MATLAB needs no space after function when outputs are bracketed.
                        declaration = regexp(text, '^function\s*(?:(?:\[[^\]]*\]|\w+)\s*=\s*)?((?:get\.|set\.)?\w+)\s*(?:\(|$)', 'tokens', 'once');
                        if isempty(declaration)
                            % Keep tracking scopes so later class members are still found.
                            layout.Valid = false;
                            declaration = {''};
                        end
                        name = string(declaration{1});
                        instance = numel(stack) == 2 && stack(2).Kind == "methods" && stack(2).Instance;
                        if instance, layout.InstanceNames(end + 1) = name; end
                    end
                    stack(end + 1) = struct("Kind", keyword, "Name", name, ...
                        "Start", statements(index).Span.StartOffset, "Instance", instance, "Index", index); %#ok<AGROW>
                end
            end
            layout.Valid = layout.Valid && isempty(stack);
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
            % MATLAB omits tokens of unmatched optional groups, so read each part explicitly.
            code = strtrim(char(text));
            list = '';
            if ~strcmp(code, 'properties')
                attributes = regexp(code, '^properties\s*\((.*)\)$', 'tokens', 'once');
                if isempty(attributes), return, end
                list = attributes{1};
            end
            separators = [0, yamada.source.ClassSourceLayout.topLevelCommas(list), numel(list) + 1];
            for index = 1:numel(separators) - 1
                item = strtrim(list(separators(index) + 1:separators(index + 1) - 1));
                if isempty(item), continue, end
                negated = item(1) == '~';
                if negated, item = strtrim(item(2:end)); end
                name = regexp(item, '^[A-Za-z]\w*', 'match', 'once');
                if isempty(name), return, end
                remainder = strtrim(item(numel(name) + 1:end));
                if ~isempty(remainder) && remainder(1) ~= '=', return, end
                value = "";
                if ~isempty(remainder), value = string(strtrim(remainder(2:end))); end
                if ~any(strcmpi(name, ["Constant", "Dependent"])), continue, end
                if negated
                    if value ~= "", return, end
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

        function commas = topLevelCommas(list)
            % topLevelCommas Find commas outside quoted text, parentheses, brackets, and braces.
            %   A quote starts text only where MATLAB cannot read it as a transpose.
            arguments (Input)
                list char
            end
            arguments (Output)
                commas (1, :) double
            end
            commas = zeros(1, 0);
            depth = 0;
            quote = '';
            previous = ' ';
            doubled = false;
            for position = 1:numel(list)
                character = list(position);
                if doubled
                    % The second quote of a doubled pair is part of the text.
                    doubled = false;
                elseif ~isempty(quote)
                    if character == quote
                        doubled = position < numel(list) && list(position + 1) == quote;
                        if ~doubled, quote = ''; end
                    end
                elseif character == '"' || (character == '''' && ~(isletter(previous) || ...
                        isstrprop(previous, 'digit') || any(previous == ')]}_.''')))
                    quote = character;
                elseif any(character == '([{')
                    depth = depth + 1;
                elseif any(character == ')]}')
                    depth = depth - 1;
                elseif character == ',' && depth == 0
                    commas(end + 1) = position; %#ok<AGROW>
                end
                if ~isspace(character), previous = character; end
            end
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
