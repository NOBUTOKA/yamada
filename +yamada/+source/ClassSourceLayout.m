classdef ClassSourceLayout
    % ClassSourceLayout Compile the block structure of a class source without execution.
    %   The layout tracks explicit end-delimited scopes so that only blocks
    %   directly inside classdef are read as class blocks. It records instance
    %   methods, the statement owners used by initialization tracing, and the
    %   anchor for generated methods. It never evaluates source code.
    %
    %   Example:
    %       statements = omal.MatlabLexicalScanner.splitStatements(source);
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
            %   so that method ranges are known, and LAYOUT.PROPERTYBLOCKS holds
            %   PROPERTYBLOCKS; when LAYOUT.VALID is false,
            %   LAYOUT.UNRESOLVED is the index of the first statement that
            %   decided it: an end without a block, a function header whose name
            %   is not read, or the opening of a block left open.
            arguments (Input)
                statements omal.SourceStatement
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
            propertyBlocks = struct("Start", {}, "End", {}, "Assignable", {});
            structure = omal.SourceBlocks.analyze(statements);
            blocks = structure.Blocks;
            % Statements after an end without a block are not read as class members.
            limit = numel(statements);
            if structure.Unmatched > 0, limit = structure.Unmatched - 1; end

            % Read which blocks hold instance methods from the class-level blocks.
            kinds = string({blocks.Kind});
            parents = [blocks.Parent];
            names = string({blocks.Name});
            openedBy = zeros(1, numel(statements));
            openedBy([blocks([blocks.Open] > 0).Open]) = find([blocks.Open] > 0);
            instance = false(1, numel(blocks));
            for block = 1:numel(blocks)
                parent = parents(block);
                if blocks(block).Open == 0 || blocks(block).Open > limit
                    continue
                elseif kinds(block) == "classdef" && parent == 0 && layout.ClassName == ""
                    layout.ClassName = names(block);
                elseif kinds(block) == "methods"
                    % Static, abstract, and external methods have no body that runs on the app.
                    instance(block) = yamada.source.ClassSourceLayout.lacksAttributes(blocks(block), ...
                        ["Static", "Abstract", "External"]);
                elseif kinds(block) == "function"
                    instance(block) = parent > 0 && kinds(parent) == "methods" && instance(parent) && ...
                        parents(parent) > 0 && parents(parents(parent)) == 0;
                end
            end

            constructorTry = zeros(1, numel(statements));
            for index = 1:limit
                % Collect the blocks open around the statement, outermost first.
                stack = zeros(1, 0);
                block = structure.Innermost(index);
                while block > 0
                    stack = [block stack]; %#ok<AGROW>
                    block = parents(block);
                end
                kind = kinds(stack);

                % Associate branch statements with their method, excluding nested bodies.
                instanceBody = numel(stack) >= 3 && kind(1) == "classdef" && kind(2) == "methods" && ...
                    instance(stack(2)) && kind(3) == "function" && nnz(kind == "function") == 1;
                if instanceBody, layout.Owner(index) = names(stack(3)); end
                layout.StraightLine(index) = instanceBody && numel(stack) == 3;
                if instanceBody && numel(stack) == 4 && kind(4) == "try" && names(stack(3)) == layout.ClassName
                    constructorTry(index) = stack(4);
                end
                text = char(strtrim(statements(index).Text));
                if isempty(regexp(text, '^[A-Za-z]', 'once')), continue, end

                % An end statement completes the record of the block it closes.
                if strcmp(text, 'end')
                    block = stack(end);
                    open = blocks(block).Open;
                    if kinds(block) == "function" && instance(block)
                        layout.Methods(end + 1) = struct("Name", names(block), ...
                            "Span", omal.SourceSpan(statements(open).Span.StartOffset, statements(index).Span.EndOffset), ...
                            "Signature", yamada.source.CallbackMethodSignature(statements(open:index)), ...
                            "NameToken", blocks(block).NameToken);
                    elseif kinds(block) == "properties" && numel(stack) == 2
                        % Constant and Dependent properties cannot hold created components.
                        propertyBlocks(end + 1) = struct("Start", open, "End", index, ...
                            "Assignable", yamada.source.ClassSourceLayout.lacksAttributes(blocks(block), ["Constant", "Dependent"])); %#ok<AGROW>
                    elseif kinds(block) == "methods" && instance(block) && layout.MethodAnchor == 0
                        layout.MethodAnchor = statements(index).Span.StartOffset - 1;
                    elseif kinds(block) == "try"
                        % A cleanup-and-rethrow constructor catch cannot return a live app.
                        owned = find(constructorTry == block);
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
                layout.Direct(index) = numel(stack) == 3 && kind(1) == "classdef" && kind(2) == "methods" && ...
                    instance(stack(2)) && kind(3) == "function" && names(stack(3)) == "createComponents";

                % A function header that names nothing leaves method ranges unknown.
                opened = openedBy(index);
                if opened > 0 && kinds(opened) == "function"
                    if names(opened) == "" && layout.Valid
                        layout.Valid = false;
                        layout.Unresolved = index;
                    end
                    if instance(opened), layout.InstanceNames(end + 1) = names(opened); end
                end
            end
            if structure.Unmatched > 0
                layout.Valid = false;
                layout.Unresolved = structure.Unmatched;
            elseif layout.Valid && ~structure.Valid
                layout.Valid = false;
                layout.Unresolved = structure.Unresolved;
            end
            % The layout keeps the blocks, so readers of declarations need not analyze the source again.
            layout.PropertyBlocks = propertyBlocks;
        end
    end

    methods (Static, Access = private)
        function result = lacksAttributes(block, names)
            % lacksAttributes Tell whether the logical attributes NAMES are all certainly disabled in a block.
            %   An attribute is disabled when it is absent, written as ~Name, or
            %   given the value false. It is enabled when its value is omitted or
            %   true, and any other value would need evaluation, so it is not known
            %   to be disabled; neither is any attribute of a list that is not read.
            %   Names match without case, as MATLAB matches attribute names.
            arguments (Input)
                block (1, 1) struct
                names (1, :) string
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = false;
            if ~block.AttributesRead, return, end
            for attribute = block.Attributes
                if ~any(strcmpi(attribute.Name, names)), continue, end
                if ~attribute.Negated && attribute.Value ~= "false", return, end
            end
            result = true;
        end
    end
end

%{
Copyright (C) 2026-2027 Nobuto Kaitoh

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
