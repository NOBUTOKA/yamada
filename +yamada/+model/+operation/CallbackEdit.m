classdef (Abstract) CallbackEdit < yamada.model.EditOperation
    % CallbackEdit Implement the edits that create, connect, or disconnect a callback.
    %   The static methods are the body of the EditCallback operation. Only
    %   yamada.model.DocumentModel calls them, inside the
    %   yamada.model.EditTransaction of its public entry point. The history
    %   records of a callback edit are yamada.model.CallbackEdit values, a
    %   different class that shares this class's short name.
    %
    %   Example (inside a DocumentModel method):
    %       yamada.model.EditTransaction.run(obj, ...
    %           yamada.model.ComponentClipboard.empty, ...
    %           yamada.model.EditKind.EditCallback, ...
    %           @() yamada.model.operation.CallbackEdit.apply(obj, id, name, "New", handler));

    methods (Static, Access = ?yamada.model.DocumentModel)
        function apply(document, componentId, name, action, requestedHandler)
            % apply Preflight and record a binding-plus-method edit as one history step.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                name (1, 1) string
                action (1, 1) string {mustBeMember(action, ["New", "Connect", "Disconnect"])}
                requestedHandler (1, 1) string = ""
            end

            registry = yamada.model.ComponentRegistry.current();
            try
                document.ensureCurrentSource();
            catch exception
                failure = MException("yamada:DocumentModel:UnsafeCallbackSource", "%s", exception.message);
                throw(addCause(failure, exception));
            end
            % Validate current availability before changing any document or history state.
            % Callback commands edit bindings only; handler method bodies are never removed.
            states = document.callbackStates(componentId);
            state = states(string({states.Name}) == name);
            if numel(state) ~= 1 || state.State == "unsupported"
                error("yamada:DocumentModel:UnsafeCallbackEdit", "The callback action is unavailable or unsafe.");
            end
            if action == "Disconnect" && state.State == "absent", return, end
            component = document.getComponent(componentId);
            before = document.CallbackEdits;
            after = before;
            existing = find(string({before.ComponentId}) == componentId & string({before.Name}) == name);
            original = state;
            if ~isempty(existing)
                prior = before(existing);
                original = yamada.model.CallbackState(name, state.State, "", "", ...
                    prior.BindingSpan, omal.SourceSpan.empty, prior.BindingAnchor, prior.MethodAnchor);
                after(existing) = [];
            end
            handler = "";
            method = "";
            expression = "";
            if action == "Connect"
                targets = document.callbackTargets(componentId, name);
                target = targets(string({targets.Name}) == requestedHandler);
                if ~isscalar(target)
                    error("yamada:DocumentModel:UnsafeCallbackTarget", "The selected method is no longer an eligible callback target.");
                end
                handler = target.Name;
                expression = target.Expression;
                if state.State == "editable" && state.HandlerName == handler, return, end
            end
            if action == "New"
                parentFactory = "";
                if component.ParentId ~= "", parentFactory = document.getComponent(component.ParentId).Factory; end
                definition = registry.getEffectiveCallbacks(component.Factory, parentFactory, component.CreationArguments);
                definition = definition(string({definition.Path}) == name);
                % Reject names that collide with source members, components, or pending handlers.
                names = document.sourceAnalysis().nameIndex();
                reserved = [string({document.Components.Name}), string({after.HandlerName}), ...
                    names.Members, document.ClassName, "createComponents", "delete", "figureDeleted", ...
                    string(properties("handle"))', string(methods("handle"))'];
                if ~isvarname(requestedHandler) || iskeyword(requestedHandler) || ...
                        strlength(requestedHandler) > namelengthmax || any(reserved == requestedHandler)
                    error("yamada:DocumentModel:CallbackNameCollision", "Enter a valid, unused callback method name.");
                end
                handler = requestedHandler;
                ending = string(newline);
                if document.LineEnding == "CRLF", ending = string(sprintf("\r\n")); end
                method = yamada.source.CallbackSourceEdits.handlerText(handler, name, document.ClassName, ending, ...
                    component.Factory == "uifigure" && name == "CloseRequestFcn", definition.CallbackSignature);
            end
            if any(action == ["New", "Connect"]) || ~isempty(original.BindingSpan)
                after(end + 1) = yamada.model.CallbackEdit(componentId, name, action, handler, method, original, document.CurrentText, expression);
            end

            % Apply only owned callback patches; value and hierarchy validation remains valid.
            previousContext = document.evaluationContext();
            callbackOnly = document.currentModelIsBound();
            % A bound callback edit patches only its own binding and method.
            if callbackOnly, scope = yamada.validation.FastPathScope.enter("callback"); end %#ok<NASGU>
            document.stageCallbackEdits(after);
            if callbackOnly
                [patches, diagnostics] = yamada.source.CallbackSourceEdits.build(document);
            else
                % Detached builders may still have primary values that need their own source edits.
                [~, diagnostics, patches] = yamada.source.RoundTripGenerator().generate(document);
            end
            if yamada.validation.ModelValidator.hasErrors(diagnostics)
                error("yamada:DocumentModel:UnsafeCallbackSource", "%s", strjoin(string({diagnostics.Message}), newline));
            end
            patches = yamada.source.CallbackSourceEdits.combineInsertions(patches);
            patches = yamada.source.SourceFormatting.cleanDeletions(document.CurrentText, patches);
            batch = yamada.source.SourcePatchBatch(document.CurrentText, patches);
            callback = struct();
            if callbackOnly, callback = struct("Context", previousContext, "ComponentId", componentId); end
            [candidate, ~] = document.editedSourceCandidate(batch.AfterText, batch.Edits, "", callback);
            beforeSource = document.CurrentSource;
            if callbackOnly
                document.publishCallbackSource(candidate.CurrentSource, candidate, componentId);
            else
                document.publishPlannedSource(candidate.CurrentSource, candidate);
            end
            edit = struct("Kind", "callback", "ComponentId", componentId, "Before", before, ...
                "After", after, "DeletedHandler", state.HandlerName, "CallbackOnly", callbackOnly, "SourceForward", batch.Edits, ...
                "SourceInverse", batch.InverseEdits, "SourceBeforeId", beforeSource.StateId, "SourceAfterId", document.CurrentSource.StateId);
            document.recordPublishedEdit(edit);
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
