classdef CallbackSourceEdits
    % CallbackSourceEdits Generate owned callback source replacements without executing code.
    %   This adapter emits original-offset edits and canonical method stubs.
    %   Generators combine its edits with property and component operations.

    methods (Static)
        function [edits, diagnostics] = build(document)
            % build Emit bindings and complete-method removals for pending callback intentions.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                edits struct
                diagnostics yamada.model.Diagnostic
            end
            edits = struct("Start", {}, "End", {}, "Text", {});
            diagnostics = yamada.model.Diagnostic.empty;
            ending = string(newline);
            if document.LineEnding == "CRLF", ending = string(sprintf("\r\n")); end

            % Validate snapshots; handler method bodies are never removed.
            for edit = document.CallbackEdits(:)'
                if edit.OriginalSource ~= document.CurrentText
                    diagnostics(end + 1) = yamada.model.Diagnostic("stale-callback-source", "error", ...
                        "Callback ownership belongs to a different source snapshot."); %#ok<AGROW>
                    return
                end
                component = document.getComponent(edit.ComponentId);
                if isempty(component), continue, end
                binding = "";
                if any(edit.Action == ["New", "Connect"])
                    binding = yamada.source.CallbackSourceEdits.bindingText(component.Name, edit.Name, edit.HandlerName, edit.BindingExpression);
                end
                if edit.Action == "New"
                    if edit.MethodAnchor <= 0
                        diagnostics(end + 1) = yamada.model.Diagnostic("unsafe-callback-anchor", "error", ...
                            "The callback method insertion anchor is unavailable."); %#ok<AGROW>
                        return
                    end
                    anchor = yamada.source.CallbackSourceEdits.lineStart(document.CurrentText, edit.MethodAnchor);
                    edits(end + 1) = struct("Start", anchor + 1, "End", anchor, ...
                        "Text", ending + yamada.source.CallbackSourceEdits.methodText(edit, document.ClassName) + ending); %#ok<AGROW>
                end
                if edit.Action == "Disconnect" && component.Factory == "uifigure" && edit.Name == "CloseRequestFcn"
                    binding = yamada.source.CallbackSourceEdits.defaultClose(component.Name);
                end
                if ~isempty(edit.BindingSpan)
                    edits(end + 1) = yamada.source.CallbackSourceEdits.rebinding(document, edit.BindingSpan, binding); %#ok<AGROW>
                elseif any(edit.Action == ["New", "Connect"]) && yamada.model.SourceOwnership.hasSource(component)
                    if edit.BindingAnchor <= 0
                        diagnostics(end + 1) = yamada.model.Diagnostic("unsafe-callback-anchor", "error", ...
                            "The callback binding insertion anchor is unavailable."); %#ok<AGROW>
                        return
                    end
                    edits(end + 1) = struct("Start", edit.BindingAnchor + 1, "End", edit.BindingAnchor, ...
                        "Text", ending + "            " + binding); %#ok<AGROW>
                end
            end
        end

        function edit = rebinding(document, span, binding)
            % rebinding Replace the value of an existing binding, or remove the binding when BINDING is "".
            %   The span of a statement without a semicolon reaches the end of its
            %   line, so the edit covers only code and keeps a trailing comment. A
            %   replacement also keeps the target and the terminator as written.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                span (1, 1) omal.SourceSpan
                binding (1, 1) string
            end
            arguments (Output)
                edit (1, 1) struct
            end
            analysis = document.sourceAnalysis();
            statement = analysis.Statements(analysis.statementIndices(span));
            assert(isscalar(statement), "yamada:CallbackSourceEdits:BindingMissing", "A binding owns one current statement.");
            code = char(statement.Text);
            offsets = statement.CodeOffsets;
            first = span.StartOffset;
            last = offsets(find(~isspace(code), 1, "last"));
            if binding == ""
                if statement.Terminated, last = span.EndOffset; end
            else
                first = offsets(regexp(code, '=\s*', "end", "once") + 1);
                binding = regexprep(binding, '^.*? = (.*);$', "$1");
            end
            edit = struct("Start", first, "End", last, "Text", binding);
        end

        function anchor = lineStart(source, anchor)
            % lineStart Move an insertion offset before a closing end back over its indentation.
            %   A method inserted at the start of the end's line leaves that line, with its
            %   indentation, after the method. Code before the end on its line keeps ANCHOR.
            arguments (Input)
                source (1, 1) string
                anchor (1, 1) double {mustBeInteger, mustBeNonnegative}
            end
            arguments (Output)
                anchor (1, 1) double
            end
            text = char(source);
            position = anchor;
            while position > 0 && any(text(position) == [' ' char(9)])
                position = position - 1;
            end
            if position > 0 && text(position) == newline, anchor = position; end
        end

        function text = bindingText(componentName, name, handler, expression)
            % bindingText Emit one documented bound-method callback assignment.
            arguments (Input)
                componentName (1, 1) string
                name (1, 1) string
                handler (1, 1) string
                expression (1, 1) string = ""
            end
            arguments (Output)
                text (1, 1) string
            end
            if expression == "", expression = "@app." + handler; end
            text = "app." + componentName + "." + name + " = " + expression + ";";
        end

        function text = defaultClose(componentName)
            % defaultClose Emit the infrastructure close binding without a user handler.
            arguments (Input)
                componentName (1, 1) string
            end
            arguments (Output)
                text (1, 1) string
            end
            text = "app." + componentName + ".CloseRequestFcn = @(~, ~) delete(app);";
        end

        function result = isDefaultClose(expression)
            % isDefaultClose Recognize only the exact deferred owner-deletion fallback.
            arguments (Input)
                expression (1, 1) string
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = ~isempty(regexp(expression, '^@\(\s*~\s*,\s*~\s*\)\s*delete\(\s*app\s*\)$', 'once'));
        end

        function text = handlerText(handler, name, className, ending, closesApp, signature)
            % handlerText Emit a source-and-event callback stub with optional default shutdown.
            arguments (Input)
                handler (1, 1) string
                name (1, 1) string
                className (1, 1) string
                ending (1, 1) string
                closesApp (1, 1) logical = false
                signature (1, 1) yamada.model.CallbackSignature = yamada.model.CallbackSignature()
            end
            arguments (Output)
                text (1, 1) string
            end
            lines = ["        function " + handler + "(app, source, event)"; ...
                "            % " + handler + " Handle the " + name + " callback."; ...
                "            arguments (Input)"; "                app (1, 1) " + className; ...
                "                source"; "                " + signature.argumentLine(); "            end"; ""; ...
                "            % Add callback behavior here."];
            if closesApp, lines(end + 1) = "            delete(app);"; end
            text = strjoin([lines; "        end"], ending);
        end

        function text = methodText(edit, className)
            % methodText Update generated app argument validation for the current class identity.
            arguments (Input)
                edit (1, 1) yamada.model.CallbackEdit
                className (1, 1) string
            end
            arguments (Output)
                text (1, 1) string
            end
            text = regexprep(edit.MethodText, 'app \(1, 1\) [A-Za-z]\w*', "app (1, 1) " + className);
        end

        function edits = combineInsertions(edits)
            % combineInsertions Combine shared insertion anchors before applying source edits.
            arguments (Input)
                edits struct
            end
            arguments (Output)
                edits struct
            end
            % Preserve production order and prevent duplicate identical deletion ranges.
            index = 1;
            while index <= numel(edits)
                other = index + 1;
                while other <= numel(edits)
                    same = edits(index).Start == edits(other).Start && edits(index).End == edits(other).End;
                    if same && edits(index).Start > edits(index).End
                        edits(index).Text = edits(index).Text + edits(other).Text;
                        edits(other) = [];
                    elseif same && edits(index).Text == "" && edits(other).Text == ""
                        edits(other) = [];
                    else
                        other = other + 1;
                    end
                end
                index = index + 1;
            end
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

Copies of code fragments from this file that yamada inserts into application
source are covered by the "Additional permission for generated application
source" in README.md. This file itself remains licensed under GPL-3.0-or-later.
%}
