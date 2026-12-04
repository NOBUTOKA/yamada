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
        function layout = analyze(statements)
            % analyze Track explicit block scopes and complete instance method spans.
            arguments (Input)
                statements yamada.source.SourceStatement
            end
            arguments (Output)
                layout (1, 1) struct
            end

            % Explicit end-delimited scopes avoid interpreting arbitrary expressions as structure.
            layout = struct("Valid", true, "Direct", false(1, numel(statements)), ...
                "StraightLine", false(1, numel(statements)), ...
                "Owner", strings(1, numel(statements)), "ClassName", "", ...
                "InstanceNames", strings(1, 0), ...
                "Methods", struct("Name", {}, "Span", {}, "Signature", {}), "MethodAnchor", 0);
            stack = struct("Kind", {}, "Name", {}, "Start", {}, "Instance", {}, "Index", {});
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
                        declaration = regexp(text, '^function\s+(?:(?:\[[^\]]*\]|\w+)\s*=\s*)?((?:get\.|set\.)?\w+)\s*(?:\(|$)', 'tokens', 'once');
                        if isempty(declaration), layout.Valid = false; break, end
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
