classdef CallbackSourceAnalyzer
    % CallbackSourceAnalyzer Prove callback assignment and method ownership without execution.
    %   The analyzer recognizes direct initialization assignments and whole instance
    %   methods. Binding-only discovery proves assignment ownership independently
    %   of shared method bodies. Handler renames require exclusive method ownership;
    %   unsupported scopes, expressions and dynamic references remain protected.

    methods (Static, Access = ?yamada.source.SourceAnalysis)
        function indices = sourceCallbackCandidates(statements, name)
            % sourceCallbackCandidates Retain every possible binding, indirect reference, and dynamic dispatch in source order.
            arguments (Input)
                statements omal.SourceStatement
                name (1, 1) string
            end
            arguments (Output)
                indices (1, :) double
            end
            relevant = false(1, numel(statements));
            for index = 1:numel(statements)
                relevant(index) = contains(statements(index).Text, name) || ...
                    yamada.source.CallbackSourceAnalyzer.dispatchesDynamically(statements(index));
            end
            indices = find(relevant);
        end
    end

    methods (Static, Access = private)
        function dynamic = dispatchesDynamically(statement)
            % dispatchesDynamically Tell whether the code of a statement can reach a member that its text does not name.
            %   Quoted text is not code, so a label that shows eval(x) does not count.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
            end
            arguments (Output)
                dynamic (1, 1) logical
            end
            pattern = '(?<!\w)(eval|evalc|evalin|feval|str2func|subsref|subsasgn)\s*\(|app\s*\.\s*\(';
            % Few statements match at all, so only those are divided into tokens.
            dynamic = ~isempty(regexp(statement.Text, pattern, 'once')) && ...
                ~isempty(regexp(yamada.source.ComponentNameRewriter.statementMask(statement), pattern, 'once'));
        end
    end

    methods (Static)
        function [order, diagnostics, certain, layout, returns, continues, frameCertain] = initializationStatements(statements, creationOffsets)
            % initializationStatements Trace constructor-reachable initializers without executing source.
            %   CONTINUES and FRAMECERTAIN are the frame states that
            %   yamada.source.InitializationSourceAnalyzer.analyze returns.
            arguments (Input)
                statements omal.SourceStatement
                creationOffsets double = []
            end
            arguments (Output)
                order double
                diagnostics yamada.model.Diagnostic
                certain logical
                layout (1, 1) struct
                returns double
                continues logical
                frameCertain logical
            end

            layout = yamada.source.ClassSourceLayout.analyze(statements);
            [order, diagnostics, certain, returns, continues, frameCertain] = ...
                yamada.source.InitializationSourceAnalyzer.analyze(statements, layout, creationOffsets);
        end

        function states = analyze(document, componentId, bindingOnly, includeUnavailable)
            % analyze Discover current callbacks, optionally proving assignment-only editability.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                bindingOnly (1, 1) logical = false
                includeUnavailable (1, 1) logical = false
            end
            arguments (Output)
                states yamada.model.CallbackState
            end

            % Resolve the effective catalog surface independently of active UI selection.
            registry = yamada.model.ComponentRegistry.current();
            states = yamada.model.CallbackState.empty;
            component = document.getComponent(componentId);
            if isempty(component), return, end
            parentFactory = "";
            if strlength(component.ParentId) > 0
                parent = document.getComponent(component.ParentId);
                if ~isempty(parent), parentFactory = parent.Factory; end
            end
            if component.isReleaseUnavailable()
                if ~includeUnavailable, return, end
                names = component.Metadata.SourceCallbackPaths;
            else
                definitions = registry.getEffectiveCallbacks(component.Factory, parentFactory, component.CreationArguments);
                names = string({definitions.Path});
            end
            source = document.CurrentText;
            analysis = document.sourceAnalysis();
            statements = analysis.Statements;
            layout = analysis.Layout;

            % Generated binding anchors are identical for every catalog callback on this component.
            generatedInsertion = ~isempty(names) && strlength(source) > 0 && ...
                ~yamada.model.SourceOwnership.hasSource(component) && ...
                yamada.source.CallbackSourceAnalyzer.canInsertGenerated(document, analysis);

            % Classify each binding using source occurrences rather than the last parsed value.
            for name = names
                state = "absent";
                reason = "";
                handler = "";
                bindingSpan = omal.SourceSpan.empty;
                methodSpan = omal.SourceSpan.empty;
                bindingAnchor = 0;
                methodAnchor = 0;
                if strlength(source) > 0
                    if generatedInsertion
                        methodAnchor = layout.MethodAnchor;
                    else
                        sourceName = document.getComponent(componentId).Name;
                        candidates = 1:numel(statements);
                        if ~isempty(regexp(sourceName, '^[A-Za-z]\w*$', 'once')) && ...
                                ~isempty(regexp(name, '^[A-Za-z]\w*$', 'once'))
                            candidates = analysis.callbackCandidates(name);
                        end
                        [state, reason, handler, bindingSpan, methodSpan, bindingAnchor, methodAnchor] = ...
                        yamada.source.CallbackSourceAnalyzer.classify(component, sourceName, name, statements, layout, candidates, analysis, bindingOnly);
                    end
                else
                    entry = component.getProperty(name);
                    if ~isempty(entry) && (entry.ValueKind ~= "literal" || ~isempty(entry.LiteralValue))
                        state = "unsupported";
                        reason = "The generated callback has no proven method ownership.";
                    end
                end
                % Pending atomic intentions override availability without changing original source spans.
                pending = document.CallbackEdits(string({document.CallbackEdits.ComponentId}) == componentId & ...
                    string({document.CallbackEdits.Name}) == name);
                if ~isempty(pending)
                    edit = pending(end);
                    state = "absent";
                    if any(edit.Action == ["New", "Connect"]), state = "editable"; end
                    reason = "";
                    handler = edit.HandlerName;
                    bindingSpan = edit.BindingSpan;
                    % A pending intention owns no original method body.
                    methodSpan = omal.SourceSpan.empty;
                    bindingAnchor = edit.BindingAnchor;
                    methodAnchor = edit.MethodAnchor;
                    if edit.OriginalSource ~= source
                        state = "unsupported";
                        reason = "The callback source snapshot changed; reload or undo before editing.";
                    end
                end
                states(end + 1) = yamada.model.CallbackState(name, state, reason, handler, ...
                    bindingSpan, methodSpan, bindingAnchor, methodAnchor); %#ok<AGROW>
            end
        end
    end

    methods (Static, Access = private)
        function result = canInsertGenerated(document, analysis)
            % canInsertGenerated Require direct initialization anchors for generated component bindings.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                analysis (1, 1) yamada.source.SourceAnalysis
            end
            arguments (Output)
                result (1, 1) logical
            end
            assert(analysis.Layout.Valid, "yamada:ClassSourceLayout:Unresolved", "Loaded and edited source keeps a known block structure.");
            result = analysis.Layout.MethodAnchor > 0;
            if ~result, return, end
            % Source spans are mutable, so capture the current parsed set before sharing its answer.
            parsed = document.Components(arrayfun(@yamada.model.SourceOwnership.hasSource, document.Components));
            offsets = zeros(1, numel(parsed));
            for index = 1:numel(parsed)
                span = parsed(index).SourceSpans.Creation;
                if isempty(span), result = false; return, end
                offsets(index) = span.StartOffset;
            end
            result = analysis.canInsertGenerated(offsets);
        end

        function [state, reason, handler, bindingSpan, methodSpan, bindingAnchor, methodAnchor] = classify(component, sourceName, name, statements, layout, candidates, analysis, bindingOnly)
            % classify Validate a direct binding, unique method, and exclusive source references.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                sourceName (1, 1) string
                name (1, 1) string
                statements omal.SourceStatement
                layout (1, 1) struct
                candidates (1, :) double
                analysis (1, 1) yamada.source.SourceAnalysis
                bindingOnly (1, 1) logical = false
            end
            arguments (Output)
                state (1, 1) string
                reason (1, 1) string
                handler (1, 1) string
                bindingSpan omal.SourceSpan
                methodSpan omal.SourceSpan
                bindingAnchor (1, 1) double
                methodAnchor (1, 1) double
            end

            % Start disabled and establish every required ownership fact before enabling mutation.
            state = "unsupported";
            reason = "Source structure or insertion anchors cannot be proven safe.";
            handler = "";
            bindingSpan = omal.SourceSpan.empty;
            methodSpan = omal.SourceSpan.empty;
            bindingAnchor = 0;
            methodAnchor = layout.MethodAnchor;
            assert(layout.Valid, "yamada:ClassSourceLayout:Unresolved", "Loaded and edited source keeps a known block structure.");
            if methodAnchor == 0 || isempty(component.SourceSpans.Creation), return, end
            creation = component.SourceSpans.Creation;
            creationIndex = analysis.statementIndices(creation, false);
            if numel(creationIndex) ~= 1 || ~layout.Direct(creationIndex), return, end
            bindingAnchor = creation.EndOffset;
            target = "app\s*\.\s*" + sourceName + "\s*\.\s*" + name;
            callbackToken = "(?<!\w)" + regexptranslate("escape", name) + "(?!\w)";
            occurrences = [];
            % The shared index omits only statements that cannot affect this exact predicate.
            for index = candidates
                text = statements(index).Text;
                % Dynamic dispatch prevents proving exclusive ownership of any handler.
                if yamada.source.CallbackSourceAnalyzer.dispatchesDynamically(statements(index))
                    reason = "Dynamic source references prevent safe callback editing.";
                    return
                end
                if ~isempty(regexp(text, target + '(?!\w)', 'once')) || ...
                        (index == creationIndex && ~isempty(regexp(text, callbackToken, 'once')))
                    occurrences(end + 1) = index; %#ok<AGROW>
                elseif ~isempty(regexp(text, callbackToken, 'once')) && isempty(regexp(text, ...
                        'app\s*\.\s*\w+\s*\.\s*' + name + '(?!\w)\s*=', 'once'))
                    reason = "Indirect callback access prevents proving assignment ownership.";
                    return
                end
            end
            if isempty(occurrences)
                state = "absent";
                reason = "";
                return
            end
            reason = "Repeated, conditional, constructor, or indirect callback source is preserved.";
            if numel(occurrences) ~= 1, return, end
            index = occurrences(1);
            if ~layout.Direct(index) || index <= creationIndex, return, end
            assignment = regexp(statements(index).Text, '^' + target + '\s*=\s*(.+)$', 'tokens', 'once');
            if isempty(assignment), return, end
            expression = strtrim(string(assignment{1}));
            bindingSpan = statements(index).Span;
            [value, literal] = omal.MatlabLiteralParser.parse(expression);
            if literal && isempty(value)
                state = "absent";
                reason = "";
                return
            end

            % Allow only bindings whose referenced method can be identified without execution.
            if component.Factory == "uifigure" && name == "CloseRequestFcn" && ...
                    yamada.source.CallbackSourceEdits.isDefaultClose(expression)
                state = "absent";
                reason = "";
                return
            end
            handler = yamada.source.CallbackSourceAnalyzer.bindingHandler(expression);
            reason = "The callback expression does not have supported method ownership.";
            if strlength(handler) == 0, return, end
            if bindingOnly
                state = "editable";
                reason = "";
                return
            end
            if any(handler == ["createComponents", "delete"]), return, end
            methods = layout.Methods(string({layout.Methods.Name}) == handler);
            reason = "The callback method is missing, shared, or referenced elsewhere.";
            if numel(methods) ~= 1, return, end
            count = numel(yamada.source.ComponentReference.statementOccurrences(statements, ...
                analysis.methodReferences(handler), handler));
            if count ~= 2, return, end
            methodSpan = methods.Span;
            state = "editable";
            reason = "";
        end
    end

    methods (Static, Access = {?yamada.source.SourceClassifier, ?yamada.validation.ModelValidator, ?yamada.model.EditImpact})
        function handler = bindingHandler(expression)
            % bindingHandler Recognize bound methods or inert two-input forwarding wrappers.
            arguments (Input)
                expression (1, 1) string
            end
            arguments (Output)
                handler (1, 1) string
            end

            % Keep direct handles and forwarding calls confined to the captured app.
            handler = "";
            direct = regexp(expression, "^@\s*app\s*\.\s*([A-Za-z]\w*)$", "tokens", "once");
            if ~isempty(direct)
                handler = string(direct{1});
                return
            end
            parameter = "(?:~|[A-Za-z]\w*)";
            pattern = "^@\s*\(\s*(?<source>" + parameter + ")\s*,\s*(?<event>" + parameter + ...
                ")\s*\)\s*app\s*\.\s*(?<handler>[A-Za-z]\w*)\s*\((?<forwarded>[^()]*)\)$";
            wrapper = regexp(expression, pattern, "names", "once");
            if isempty(wrapper), return, end
            parameters = [string(wrapper.source), string(wrapper.event)];
            named = parameters(parameters ~= "~");
            if any(named == "app") || numel(unique(named)) ~= numel(named) || ...
                    any(arrayfun(@(name) ~isvarname(name) || iskeyword(name), named))
                return
            end

            % Only forward an ordered subset of the wrapper inputs, without evaluating expressions.
            forwarded = strtrim(string(wrapper.forwarded));
            if strlength(forwarded) > 0
                forwarded = strtrim(split(forwarded, ","))';
                [found, indices] = ismember(forwarded, parameters);
                if ~all(found) || any(forwarded == "~") || any(diff(indices) <= 0), return, end
            end
            handler = string(wrapper.handler);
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
