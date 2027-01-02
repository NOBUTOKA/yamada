classdef PreviewRenderer < handle
    % PreviewRenderer Render registry-approved component models on an editor surface.
    %   This class creates only known factories from a DocumentModel and applies
    %   editable literal properties. It does not instantiate an opened handle-based
    %   class, invoke callbacks, or evaluate source expressions.
    %
    %   Example:
    %       renderer = yamada.ui.PreviewRenderer();
    %       [handles, diagnostics] = renderer.render(document, previewPanel);

    properties (Access = private)
        Registry yamada.model.ComponentRegistry
        PreviewSurface
        PreviewMargin double = 12
        CombinedConfiguration yamada.model.DocumentModel = yamada.model.DocumentModel.empty
        UsesCombinedConfiguration logical = false
        RenderedInputs struct = struct()
        RenderedVisualInputs struct = struct()
        RenderedToken struct = struct()
        RenderCount double = 0
        SynchronizationCount double = 0
        SubtreeRebuildCount double = 0
        FallbackReason string = ""
        % Reports describe the current surface; Draft is the copy that a drawing operation
        % changes, and the operation adopts it only when its drawing is accepted.
        Reports yamada.ui.PreviewReportSet = yamada.ui.PreviewReportSet()
        Draft yamada.ui.PreviewReportSet = yamada.ui.PreviewReportSet()
    end

    methods
        function [applied, diagnostics, geometryChanged, handles] = synchronize(obj, document, handles, request)
            % synchronize Apply resolved property changes across every catalog component capability.
            %   Uncertain local transitions rebuild their owning subtree; unrelated
            %   source, structure, or registry changes retain full reconstruction.
            %   The returned handles replace the caller's handles because a
            %   subtree rebuild retires and recreates native components.
            %   diagnostics holds every report of the updated surface, including
            %   those of components this update did not touch.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                document (1, 1) yamada.model.DocumentModel
                handles dictionary
                request (1, 1) yamada.ui.RefreshRequest
            end
            arguments (Output)
                applied (1, 1) logical
                diagnostics yamada.model.Diagnostic
                geometryChanged (1, 1) logical
                handles dictionary
            end
            applied = false;
            diagnostics = yamada.model.Diagnostic.empty;
            geometryChanged = false;
            obj.FallbackReason = "unsupported-change";
            if request.Kind ~= "properties" || isempty(request.Paths) || isempty(request.ComponentIds), return, end
            context = document.evaluationContext();
            inputs = context.inputs();
            if isempty(fieldnames(obj.RenderedInputs))
                obj.FallbackReason = "untracked-inputs";
                return
            end
            certified = context.isLiteralTransition(obj.RenderedToken, request);
            if inputs.OriginalText == obj.RenderedInputs.OriginalText && isequaln(inputs, obj.RenderedInputs)
                obj.FallbackReason = "";
                diagnostics = obj.Reports.diagnostics(document);
                applied = true;
                return
            end
            beforeComparison = obj.RenderedInputs;
            afterComparison = inputs;
            visualAfter = struct();
            if certified
                if isempty(fieldnames(obj.RenderedVisualInputs))
                    obj.RenderedVisualInputs = obj.visualSourceInputs(beforeComparison);
                end
                visualAfter = obj.patchVisualInputs(obj.RenderedVisualInputs, inputs, request);
                beforeComparison = visualAfter;
                afterComparison = visualAfter;
            elseif document.isPropertySourceTransition(obj.RenderedInputs.OriginalText, request)
                if isempty(fieldnames(obj.RenderedVisualInputs))
                    obj.RenderedVisualInputs = obj.visualSourceInputs(beforeComparison);
                end
                beforeComparison = obj.RenderedVisualInputs;
                afterComparison = obj.visualSourceInputs(afterComparison);
                visualAfter = afterComparison;
            end
            if ~certified && ~isequaln(obj.maskRequestedInputs(beforeComparison, request), obj.maskRequestedInputs(afterComparison, request))
                obj.FallbackReason = "unrelated-inputs";
                return
            end
            % A surface drawn without its combined configuration cannot be corrected locally.
            if obj.Reports.hasConfigurationFailure()
                obj.FallbackReason = "unresolved-configuration";
                return
            end
            obj.Draft = obj.Reports;
            reconstructed = false;
            % Reuse existing model resolution and catalog policies, without rehearsing a document edit.
            for id = request.ComponentIds
                component = document.getComponent(id);
                localPaths = request.pathsFor(id);
                componentRequest = yamada.ui.RefreshRequest("properties", id, localPaths);
                if isempty(component), return, end
                if id == document.RootComponentId
                    if isempty(obj.PreviewSurface) || ~isvalid(obj.PreviewSurface), return, end
                    obj.updatePreviewSurface(component, obj.PreviewSurface.Parent.Parent.Parent);
                    geometryChanged = geometryChanged || componentRequest.affectsGeometry(document, handles);
                    continue
                end
                if component.Factory == "geoaxes" && any(ismember(localPaths, ...
                        ["RequestedLatitudeLimits","RequestedLongitudeLimits"]))
                    % Reapply ordered geographic effects within the affected axes scope.
                    [repaired, handles] = obj.rebuildScope(document,component,handles);
                    if ~repaired, return, end
                    geometryChanged = true;
                    reconstructed = true;
                    continue
                end
                states = document.getEffectivePropertyStates(id);
                paths = string(arrayfun(@(state) state.Definition.Path, states));
                [found, requested] = ismember(localPaths, paths);
                if ~all(found), return, end
                visible = arrayfun(@(state) ~any(state.Definition.PreviewPolicy == ["skip", "notRendered"]), states);
                if ~any(visible(requested)), continue, end
                if ~isKey(handles, id) || ~isvalid(handles(id))
                    obj.FallbackReason = "stale-handle";
                    return
                end
                preview = handles(id);
                reason = "";
                for index = requested(visible(requested))
                    state = states(index);
                    if ~state.Resolution.IsKnown || ~state.Resolution.IsEditable || ...
                            ~any(state.Definition.Application.EffectStatus == ["independent", "modeled"])
                        reason = "unresolved-local-effect";
                        break
                    end
                end
                try
                    if strlength(reason) > 0, error("yamada:PreviewRenderer:Reconstruct", "%s", reason); end
                    [indices, related] = yamada.ui.PreviewUpdatePlanner.plan(states, localPaths, preview);
                    if obj.prepareNativeTransition(preview, states, indices)
                        [indices, related] = yamada.ui.PreviewUpdatePlanner.plan(states, localPaths, preview);
                    end
                    for index = indices
                        state = states(index);
                        if state.Definition.Application.ValuePolicy == "buttonSelection", continue, end
                        value = state.Resolution.EffectiveValue;
                        if state.Definition.PreviewPolicy == "adapt" && state.Definition.Editor == "asset"
                            value = obj.resolveImageSource(value, document);
                        end
                        obj.writeProperty(preview, state.Definition.Path, value, component);
                    end
                    % An earlier failure that depends on this change and was not written again is unproven.
                    if obj.Draft.hasFailure(id, [paths(related), setdiff(obj.Draft.failedPaths(id), paths)])
                        error("yamada:PreviewRenderer:UnprovenFailure", "An earlier failure needs reconstruction.");
                    end
                    obj.synchronizeCoupledScope(document, component, handles, states(requested));
                    if ~isempty(component.Children) && componentRequest.affectsGeometry(document, handles)
                        obj.synchronizeDescendantGeometry(document, component, handles);
                    end
                    componentRequest = yamada.ui.RefreshRequest("properties", id, unique([localPaths paths(indices)], "stable"));
                    geometryChanged = geometryChanged || componentRequest.affectsGeometry(document, handles);
                catch exception
                    % A failed native transition is repaired from the accepted model, never left half-applied.
                    obj.FallbackReason = "local-reconstruction:" + string(exception.identifier);
                    [repaired, handles] = obj.rebuildScope(document, component, handles);
                    if ~repaired, return, end
                    geometryChanged = true;
                    reconstructed = true;
                end
            end
            if ~obj.adoptReports(document, inputs, request.ComponentIds), return, end
            diagnostics = obj.Reports.diagnostics(document);
            obj.RenderedInputs = inputs;
            obj.RenderedToken = document.evaluationContext().revisionToken();
            obj.RenderedVisualInputs = visualAfter;
            obj.SynchronizationCount = obj.SynchronizationCount + 1;
            if ~reconstructed, obj.FallbackReason = ""; end
            applied = true;
        end

        function [applied, diagnostics, handles] = synchronizeStructure(obj, document, handles, id)
            % synchronizeStructure Publish one accepted insertion or relocation on the current preview.
            %   diagnostics holds every report of the updated surface.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                document (1, 1) yamada.model.DocumentModel
                handles (1, 1) dictionary
                id (1, 1) string
            end
            arguments (Output)
                applied (1, 1) logical
                diagnostics yamada.model.Diagnostic
                handles (1, 1) dictionary
            end
            applied = false;
            diagnostics = yamada.model.Diagnostic.empty;
            before = obj.RenderedInputs;
            if isempty(fieldnames(before)) || obj.UsesCombinedConfiguration || obj.Reports.hasConfigurationFailure() || ...
                    isempty(obj.PreviewSurface) || ~isvalid(obj.PreviewSurface) || ...
                    before.RootComponentId ~= document.RootComponentId || ...
                    yamada.model.PropertyStateResolver.hasUnresolvedExecution(document)
                return
            end
            root = document.getComponent(id);
            if isempty(root) || root.Id == document.RootComponentId || ...
                    root.Factory == "colorbar" || obj.Registry.isFigureTool(root.Factory)
                return
            end
            parent = document.getComponent(root.ParentId);
            if isempty(parent) || ~any(parent.Children == id), return, end
            nativeParent = obj.PreviewSurface;
            if parent.Id ~= document.RootComponentId
                if ~isKey(handles, parent.Id), return, end
                nativeParent = handles(parent.Id);
                if ~isvalid(nativeParent), return, end
            end
            % Later siblings stack above the component; each must be a direct native child to restack against.
            later = parent.Children(find(parent.Children == id, 1) + 1:end);
            above = gobjects(0, 1);
            for siblingId = later
                if ~isKey(handles, siblingId), return, end
                sibling = handles(siblingId);
                if ~isvalid(sibling) || ~isequal(sibling.Parent, nativeParent), return, end
                above(end + 1, 1) = sibling; %#ok<AGROW>
            end

            % Only deterministic parent scopes can retain their existing children.
            old = before.Components(string({before.Components.Id}) == id);
            parentIds = parent.Id;
            if ~isempty(old), parentIds = unique([parentIds old.ParentId], "stable"); end
            for parentId = parentIds
                owner = document.getComponent(parentId);
                if isempty(owner) || owner.isReleaseUnavailable() || ...
                        any(ismember(string({document.Components.Factory}), "colorbar"))
                    return
                end
                % A grid with literal cells for every child is the only coupled parent proven deterministic.
                if owner.Factory ~= "uigridlayout"
                    if obj.Registry.couplesChildTopology(owner.Factory), return, end
                    continue
                end
                for childId = owner.Children
                    child = document.getComponent(childId);
                    row = child.getProperty("Layout.Row");
                    column = child.getProperty("Layout.Column");
                    if isempty(row) || isempty(column) || row.ValueKind ~= "literal" || column.ValueKind ~= "literal"
                        return
                    end
                end
            end

            context = document.evaluationContext();
            inputs = context.inputs();
            % The editor passes the accepted source configuration after publishing the structural edit.
            obj.Draft = obj.Reports;
            try
                if ~isempty(old)
                    if ~isKey(handles, id) || ~isvalid(handles(id)), return, end
                    moved = yamada.model.SubtreeSnapshot(document, id);
                    ids = string({moved.Records.Id});
                    delete(handles(id));
                    handles(ids(isKey(handles, ids))) = [];
                    obj.Draft = obj.Draft.retire(ids);
                end
                handles = obj.renderComponent(document, id, nativeParent, handles);
                if ~isKey(handles, id) || ~isvalid(handles(id)), return, end
                if ~isempty(above)
                    % A new native child starts on top; move it beneath the siblings created after it.
                    rendered = handles(id);
                    stack = nativeParent.Children;
                    stack(stack == rendered) = [];
                    slot = find(ismember(stack, above), 1, "last");
                    nativeParent.Children = [stack(1:slot); rendered; stack(slot + 1:end)];
                end
            catch
                % The editor reconstructs the full surface if a native transition cannot complete.
                return
            end
            if ~obj.adoptReports(document, inputs), return, end
            diagnostics = obj.Reports.diagnostics(document);
            obj.RenderedInputs = inputs;
            obj.RenderedToken = context.revisionToken();
            obj.RenderedVisualInputs = struct();
            obj.SynchronizationCount = obj.SynchronizationCount + 1;
            applied = true;
        end

        function [applied, diagnostics] = acknowledgeCallbackChanges(obj, document)
            % acknowledgeCallbackChanges Advance source-only callback intentions without touching native controls.
            %   diagnostics holds every report of the kept surface.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                applied (1, 1) logical
                diagnostics yamada.model.Diagnostic
            end
            applied = false;
            diagnostics = yamada.model.Diagnostic.empty;
            inputs = document.evaluationContext().inputs();
            if isempty(fieldnames(obj.RenderedInputs))
                return
            end
            % Source position changes are harmless only for an exact published callback transaction.
            if ~document.isSourceOnlyTransition(obj.RenderedInputs.OriginalText, "callback") || ...
                    ~obj.sameSourceOnlyInputs(obj.RenderedInputs, inputs, false)
                return
            end
            obj.Draft = obj.Reports;
            if ~obj.adoptReports(document, inputs, strings(1, 0)), return, end
            diagnostics = obj.Reports.diagnostics(document);
            obj.RenderedInputs = inputs;
            obj.RenderedToken = document.evaluationContext().revisionToken();
            obj.RenderedVisualInputs = struct();
            obj.FallbackReason = "";
            applied = true;
        end

        function [applied, diagnostics] = acknowledgeRenameChanges(obj, document)
            % acknowledgeRenameChanges Retain native controls when only source member names changed.
            %   diagnostics holds every report of the kept surface with the current names.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                applied (1, 1) logical
                diagnostics yamada.model.Diagnostic
            end
            applied = false;
            diagnostics = yamada.model.Diagnostic.empty;
            inputs = document.evaluationContext().inputs();
            if isempty(fieldnames(obj.RenderedInputs))
                return
            end
            if ~document.isSourceOnlyTransition(obj.RenderedInputs.OriginalText, "rename") || ...
                    ~obj.sameSourceOnlyInputs(obj.RenderedInputs, inputs, true)
                return
            end
            obj.Draft = obj.Reports;
            renamed = string({inputs.Components.Name}) ~= string({obj.RenderedInputs.Components.Name});
            ids = string({inputs.Components.Id});
            if ~obj.adoptReports(document, inputs, ids(renamed)), return, end
            diagnostics = obj.Reports.diagnostics(document);
            obj.RenderedInputs = inputs;
            obj.RenderedToken = document.evaluationContext().revisionToken();
            obj.RenderedVisualInputs = struct();
            obj.FallbackReason = "";
            applied = true;
        end

        function value = statistics(obj)
            % statistics Return bounded diagnostic counters for developer measurements.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
            end
            arguments (Output)
                value (1, 1) struct
            end
            value = struct("renders", obj.RenderCount, "synchronizations", obj.SynchronizationCount, ...
                "fallbackReason", obj.FallbackReason, "subtreeRebuilds", obj.SubtreeRebuildCount);
        end

        function obj = PreviewRenderer()
            % PreviewRenderer Create a renderer backed by the current catalog.
            arguments (Output)
                obj (1, 1) yamada.ui.PreviewRenderer
            end

            % Use the same capability definitions as parsing and validation.
            registry = yamada.model.ComponentRegistry.current();
            obj.Registry = registry;
        end

        function [handles, diagnostics, surface] = render(obj, document, parent)
            % render Rebuild a safe preview and return handles by component identity.
            %   diagnostics holds every report of the new surface.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                document (1, 1) yamada.model.DocumentModel
                parent
            end
            arguments (Output)
                handles dictionary
                diagnostics yamada.model.Diagnostic
                surface
            end

            % Dispose stale editor-owned controls before constructing the new tree.
            obj.RenderCount = obj.RenderCount + 1;
            obj.RenderedInputs = struct();
            obj.RenderedToken = struct();
            obj.RenderedVisualInputs = struct();
            delete(parent.Children);
            handles = yamada.ui.PreviewRenderer.emptyHandles();
            diagnostics = yamada.model.Diagnostic.empty;
            surface = [];
            obj.Reports = yamada.ui.PreviewReportSet();
            obj.Draft = yamada.ui.PreviewReportSet();
            obj.CombinedConfiguration = yamada.model.DocumentModel.empty;
            obj.UsesCombinedConfiguration = false;
            root = document.getComponent(document.RootComponentId);
            if isempty(root)
                return
            end

            % Cross-component pending grid writes share one complete parsed configuration.
            obj.UsesCombinedConfiguration = any(arrayfun(@(component) ...
                (yamada.model.GridLayoutStatePolicy.requiresCombinedPlan(component, document) || ...
                yamada.model.ButtonSelectionPolicy.requiresCombinedPlan(component, document)), document.Components));
            if obj.UsesCombinedConfiguration
                try
                    plan = yamada.source.PropertySourcePlan.combined(document, root);
                    obj.CombinedConfiguration = plan.Document;
                    obj.CombinedConfiguration.FilePath = document.FilePath;
                catch exception
                    obj.Draft = obj.Draft.addConfigurationFailure(string(exception.message));
                end
            end

            % Recreate the source figure at its actual client-area pixel size.
            obj.createPreviewSurface(root, parent);
            surface = obj.PreviewSurface;
            for index = 1:numel(root.Children)
                handles = obj.renderComponent(document, root.Children(index), obj.PreviewSurface, handles);
            end
            obj.Reports = obj.Draft;
            diagnostics = obj.Reports.diagnostics(document);
            inputs = document.evaluationContext().inputs();
            obj.RenderedInputs = inputs;
            obj.RenderedToken = document.evaluationContext().revisionToken();
        end
    end

    methods (Static, Access = private)
        function handles = emptyHandles()
            % emptyHandles Return an empty map from component identity to native preview handle.
            arguments (Output)
                handles (1, 1) dictionary
            end
            handles = dictionary(string([]), gobjects(0));
        end
    end

    methods (Access = private)
        function adopted = adoptReports(obj, document, inputs, changed)
            % adoptReports Take the drafted reports for an accepted partial update, unless the surface is stale.
            %   INPUTS are the model inputs the surface now shows. The rules that
            %   decide which states an edit affects also decide which placements to
            %   judge. CHANGED names the components that differ when the caller has
            %   proved the others equal; without it, every component is compared.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                document (1, 1) yamada.model.DocumentModel
                inputs (1, 1) struct
                changed string = string(missing)
            end
            arguments (Output)
                adopted (1, 1) logical
            end
            if any(ismissing(changed))
                affected = yamada.model.EditImpact(obj.RenderedInputs, inputs).Invalidated;
            else
                affected = yamada.model.EditImpact.invalidatedBy(obj.RenderedInputs, inputs, changed);
            end
            [settled, adopted] = obj.Draft.settle(document, affected);
            if adopted
                obj.Reports = settled;
            else
                obj.FallbackReason = "stale-placement";
            end
        end

        function writeProperty(obj, target, path, value, component)
            % writeProperty Apply one property to a drawn component and resolve the reports the write answers.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                target
                path (1, 1) string
                value
                component (1, 1) yamada.model.ComponentRecord
            end
            obj.setProperty(target, path, value, component);
            obj.Draft = obj.Draft.clearWritten(component.Id, path);
        end

        function result = sameSourceOnlyInputs(obj, before, after, allowRename)
            % sameSourceOnlyInputs Compare visual model values independently from published source coordinates.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                before (1, 1) struct
                after (1, 1) struct
                allowRename (1, 1) logical
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = false;
            if numel(before.Components) ~= numel(after.Components), return, end
            mappings = struct("ComponentId", {}, "Kind", {}, "OldName", {}, "NewName", {});
            if allowRename
                for index = 1:numel(before.Components)
                    old = before.Components(index);
                    current = after.Components(index);
                    if old.Id ~= current.Id, return, end
                    if old.Name ~= current.Name
                        mappings(end + 1) = struct("ComponentId", old.Id, "Kind", "property", ...
                            "OldName", old.Name, "NewName", current.Name); %#ok<AGROW>
                    end
                end
            end
            before = obj.visualSourceInputs(before, mappings);
            after = obj.visualSourceInputs(after);
            result = isequaln(before, after);
        end

        function inputs = visualSourceInputs(obj, inputs, mappings)
            % visualSourceInputs Strip only source ownership from a proven source-only command's visual comparison.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                inputs (1, 1) struct
                mappings struct = struct("ComponentId", {}, "Kind", {}, "OldName", {}, "NewName", {})
            end
            arguments (Output)
                inputs (1, 1) struct
            end
            inputs = rmfield(inputs, ["OriginalText", "Metadata", "UnknownRegions", "CallbackEdits"]);
            for index = 1:numel(inputs.Components)
                inputs.Components(index) = obj.visualComponentInputs(inputs.Components(index), inputs.Components, mappings);
            end
        end

        function inputs = patchVisualInputs(obj, inputs, after, request)
            % patchVisualInputs Rebuild only owners certified by the current source transition.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                inputs (1, 1) struct
                after (1, 1) struct
                request (1, 1) yamada.ui.RefreshRequest
            end
            arguments (Output)
                inputs (1, 1) struct
            end
            for id = request.ComponentIds
                index = find(string({after.Components.Id}) == id, 1);
                assert(~isempty(index));
                inputs.Components(index) = obj.visualComponentInputs(after.Components(index), after.Components);
            end
        end

        function component = visualComponentInputs(obj, component, components, mappings)
            % visualComponentInputs Normalize one immutable record without traversing unrelated component values.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                component (1, 1) struct
                components struct
                mappings struct = struct("ComponentId", {}, "Kind", {}, "OldName", {}, "NewName", {})
            end
            arguments (Output)
                component (1, 1) struct
            end
            parentFactory = "";
            parent = components(string({components.Id}) == component.ParentId);
            if ~isempty(parent), parentFactory = parent.Factory; end
            callbacks = yamada.model.PropertyDefinition.empty;
            if ~isfield(component.Metadata, "UnavailableRelease")
                callbacks = obj.Registry.getEffectiveCallbacks(component.Factory, parentFactory, component.CreationArguments);
            end
            callbackPaths = string({callbacks.Path});
            properties = component.Properties;
            if ~isempty(properties)
                properties = properties(~ismember(string({properties.Path}), callbackPaths));
            end
            if ~isempty(properties), properties = rmfield(properties, ["SourceSpan", "Metadata"]); end
            for propertyIndex = 1:numel(properties)
                properties(propertyIndex).SourceExpression = yamada.source.ComponentNameRewriter.rewriteExpression( ...
                    properties(propertyIndex).SourceExpression, mappings);
            end
            settings = component.Settings;
            if ~isempty(settings)
                settings = settings(~ismember(string({settings.Path}), callbackPaths));
            end
            for settingIndex = 1:numel(settings)
                location = settings(settingIndex).Location;
                expression = "";
                if isfield(location, "SourceExpression")
                    expression = yamada.source.ComponentNameRewriter.rewriteExpression(location.SourceExpression, mappings);
                end
                settings(settingIndex).Location = struct("IsCertain", location.IsCertain, ...
                    "IsEditable", location.IsEditable, "Method", location.Method, "SourceExpression", expression);
            end
            if isempty(properties), properties = struct([]); end
            if isempty(settings), settings = struct([]); end
            if ~isfield(component.Metadata, "UnavailableRelease")
                definition = obj.Registry.get(component.Factory, component.CreationArguments);
                first = yamada.model.PropertyApplicationPlanner.nameValueStart(definition, component.CreationArguments);
                component.CreationArguments = component.CreationArguments(1:first - 1);
            end
            component.Properties = properties;
            component.Settings = settings;
            component.Metadata = struct();
            component.SourceSpans = struct();
            match = find(string({mappings.ComponentId}) == component.Id, 1);
            if ~isempty(match), component.Name = mappings(match).NewName; end
        end

        function prepared = prepareNativeTransition(~, target, states, indices)
            % prepareNativeTransition Bridge disjoint valid ranges and item-data replacements.
            arguments (Input)
                ~
                target
                states (1, :) struct
                indices (1, :) double
            end
            arguments (Output)
                prepared (1, 1) logical
            end
            prepared = false;
            paths = string(arrayfun(@(state) state.Definition.Path, states));
            policies = string(arrayfun(@(state) state.Definition.Application.ValuePolicy, states(indices)));
            % ItemsData must not constrain an intermediate replacement of Items.
            if any(policies == "itemSelection") && any(ismember(paths(indices), ["Items", "ItemsData"])) && isprop(target, "ItemsData")
                target.ItemsData = [];
                prepared = true;
            end
            % Join valid old and final domains before restoring the final constraints.
            for family = ["numericValue", "boundedValue", "textValue"]
                if ~any(policies == family), continue, end
                range = "Limits";
                if family == "textValue", range = "CharacterLimits"; end
                rangeIndex = find(paths == range & ismember(1:numel(paths), indices), 1);
                valueIndex = find(paths == "Value", 1);
                if isempty(rangeIndex) || isempty(valueIndex) || ~states(valueIndex).Resolution.IsKnown, continue, end
                current = target.(range);
                desired = states(rangeIndex).Resolution.EffectiveValue;
                if ~isnumeric(current) || ~isnumeric(desired) || numel(current) ~= 2 || numel(desired) ~= 2, continue, end
                if isequaln(current, desired), continue, end
                target.(range) = [min(current(1), desired(1)), max(current(2), desired(2))];
                if family == "numericValue"
                    for path = ["LowerLimitInclusive", "UpperLimitInclusive"]
                        if isprop(target, path), target.(path) = "on"; end
                    end
                    if isempty(states(valueIndex).Resolution.EffectiveValue) && isprop(target, "AllowEmpty")
                        target.AllowEmpty = "on";
                    end
                end
                target.Value = states(valueIndex).Resolution.EffectiveValue;
                prepared = true;
            end
        end

        function synchronizeCoupledScope(obj, document, component, handles, changed)
            % synchronizeCoupledScope Publish resolved group selection and grid-child placement locally.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                handles dictionary
                changed (1, :) struct
            end
            policies = string(arrayfun(@(state) state.Definition.Application.ValuePolicy, changed));
            if any(policies == "buttonSelection")
                group = document.getComponent(component.ParentId);
                if isempty(group) || ~isKey(handles, group.Id), return, end
                nativeGroup = handles(group.Id);
                for id = group.Children
                    states = document.getEffectivePropertyStates(id);
                    for state = states
                        if state.Definition.Application.ValuePolicy == "buttonSelection" && state.Resolution.IsKnown && ...
                                logical(state.Resolution.EffectiveValue) && isKey(handles, id)
                            nativeGroup.SelectedObject = handles(id);
                            break
                        end
                    end
                end
            end
            if any(policies == "gridTracks")
                for id = component.Children
                    if ~isKey(handles, id), continue, end
                    states = document.getEffectivePropertyStates(id);
                    child = document.getComponent(id);
                    for state = states
                        if state.Definition.Application.ValuePolicy == "layout" && ...
                                state.Resolution.IsKnown && state.Resolution.IsEditable
                            obj.writeProperty(handles(id), state.Definition.Path, state.Resolution.EffectiveValue, child);
                        end
                    end
                end
            end
        end

        function synchronizeDescendantGeometry(obj, document, component, handles)
            % synchronizeDescendantGeometry Restore final child coordinates after native container reflow.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                handles dictionary
            end
            % Restore only the descendants owned by this layout change.
            pending = component.Children;
            while ~isempty(pending)
                id = pending(1); pending(1) = [];
                child = document.getComponent(id);
                pending = [pending child.Children]; %#ok<AGROW>
                if ~isKey(handles, id), continue, end
                states = document.getEffectivePropertyStates(id);
                paths = string(arrayfun(@(state) state.Definition.Path, states));
                index = find(paths == "Position", 1);
                if isempty(index), continue, end
                if ~states(index).Resolution.IsKnown
                    error("yamada:PreviewRenderer:UnknownChildGeometry", "Child geometry needs local reconstruction.");
                end
                obj.writeProperty(handles(id), "Position", states(index).Resolution.EffectiveValue, child);
            end
        end

        function [repaired, handles] = rebuildScope(obj, document, component, handles)
            % rebuildScope Reconstruct only the local ownership scope after an uncertain or failed transition.
            %   The returned handles omit retired descendants and add their
            %   replacements, including after a failed partial rebuild.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                handles dictionary
            end
            arguments (Output)
                repaired (1, 1) logical
                handles dictionary
            end
            repaired = false;
            scope = component;
            parent = document.getComponent(component.ParentId);
            if component.Factory == "colorbar" && ~isempty(parent)
                scope = parent;
                parent = document.getComponent(scope.ParentId);
            end
            if ~isempty(parent) && isKey(handles, parent.Id)
                nativeParent = handles(parent.Id);
                if isprop(nativeParent, "RowHeight") || isprop(nativeParent, "SelectedObject")
                    scope = parent;
                end
            end
            if scope.Id == document.RootComponentId || ~isKey(handles, scope.Id), return, end
            target = handles(scope.Id);
            if ~isvalid(target), return, end
            nativeParent = target.Parent;
            % Freeze stacking and transient tab selection before native disposal.
            siblingOrder = nativeParent.Children;
            slot = find(siblingOrder == target, 1);
            selectedTab = [];
            replacesSelectedTab = false;
            if isprop(nativeParent, "SelectedTab")
                selectedTab = nativeParent.SelectedTab;
                replacesSelectedTab = ~isempty(selectedTab) && selectedTab == target;
            end
            try
                obj.prepareConfiguration(document);
                % Native deletion owns descendants; retire every corresponding map entry.
                pending = scope.Id;
                ids = strings(1, 0);
                while ~isempty(pending)
                    id = pending(1); pending(1) = [];
                    record = document.getComponent(id);
                    ids(end + 1) = id; %#ok<AGROW>
                    pending = [pending record.Children]; %#ok<AGROW>
                end
                delete(target);
                handles(ids(isKey(handles, ids))) = [];
                obj.Draft = obj.Draft.retire(ids);
                handles = obj.renderComponent(document, scope.Id, nativeParent, handles);
                if isKey(handles, scope.Id) && ~isempty(slot)
                    % Preserve native tab order and stacking among unchanged siblings.
                    siblingOrder(slot) = handles(scope.Id);
                    try
                        nativeParent.Children = siblingOrder;
                    catch orderException
                        enclosing = document.getComponent(scope.ParentId);
                        if ~isempty(enclosing) && enclosing.Id ~= document.RootComponentId
                            [repaired, handles] = obj.rebuildScope(document, enclosing, handles);
                            return
                        end
                        rethrow(orderException);
                    end
                end
                if replacesSelectedTab
                    nativeParent.SelectedTab = handles(scope.Id);
                elseif ~isempty(selectedTab) && isvalid(selectedTab)
                    nativeParent.SelectedTab = selectedTab;
                end
                repaired = isKey(handles, scope.Id) && isvalid(handles(scope.Id));
                if repaired, obj.SubtreeRebuildCount = obj.SubtreeRebuildCount + 1; end
            catch
                % The caller retains complete reconstruction as the final repair boundary.
            end
        end

        function prepareConfiguration(obj, document)
            % prepareConfiguration Reuse the existing source-plan projection for full or subtree construction.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                document (1, 1) yamada.model.DocumentModel
            end
            obj.CombinedConfiguration = yamada.model.DocumentModel.empty;
            obj.UsesCombinedConfiguration = any(arrayfun(@(component) ...
                yamada.model.GridLayoutStatePolicy.requiresCombinedPlan(component, document) || ...
                yamada.model.ButtonSelectionPolicy.requiresCombinedPlan(component, document), document.Components));
            if obj.UsesCombinedConfiguration
                root = document.getComponent(document.RootComponentId);
                plan = yamada.source.PropertySourcePlan.combined(document, root);
                obj.CombinedConfiguration = plan.Document;
                obj.CombinedConfiguration.FilePath = document.FilePath;
            end
        end

        function inputs = maskRequestedInputs(~, inputs, request)
            % maskRequestedInputs Prove that every other source and model input stayed unchanged.
            arguments (Input)
                ~
                inputs (1, 1) struct
                request (1, 1) yamada.ui.RefreshRequest
            end
            arguments (Output)
                inputs (1, 1) struct
            end
            for index = 1:numel(inputs.Components)
                component = inputs.Components(index);
                if ~any(request.ComponentIds == component.Id), continue, end
                if ~isempty(component.Properties)
                    component.Properties(ismember(string({component.Properties.Path}), request.pathsFor(component.Id))) = [];
                end
                if ~isempty(component.Settings)
                    component.Settings(ismember(string({component.Settings.Path}), request.pathsFor(component.Id))) = [];
                end
                if isempty(component.Properties), component.Properties = struct([]); end
                if isempty(component.Settings), component.Settings = struct([]); end
                inputs.Components(index) = component;
            end
        end

        function handles = renderComponent(obj, document, componentId, parent, handles)
            % renderComponent Construct one safe component and all of its children.
            %   The returned handles add every native component created here.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                document (1, 1) yamada.model.DocumentModel
                componentId string
                parent
                handles dictionary
            end
            arguments (Output)
                handles dictionary
            end

            % Create only factories declared in the registry and model hierarchy.
            component = document.getComponent(componentId);
            if isempty(component)
                return
            end
            if ~component.isReleaseUnavailable() && ~obj.Registry.contains(component.Factory)
                return
            end
            if obj.Registry.isFigureTool(component.Factory)
                return
            end
            try
                if component.isReleaseUnavailable()
                    handles(component.Id) = obj.createUnavailableLabel(component, document, parent);
                    return
                end
                configured = component;
                configurationDocument = document;
                if obj.UsesCombinedConfiguration && ~isempty(obj.CombinedConfiguration)
                    configurationDocument = obj.CombinedConfiguration;
                    configured = configurationDocument.getComponentByName(component.Name);
                elseif ~obj.UsesCombinedConfiguration && yamada.source.PropertySourcePlan.needsPlan(document, component)
                    plan = yamada.source.PropertySourcePlan.plan(document, component);
                    configured = plan.Component;
                    configurationDocument = plan.Document;
                    configurationDocument.FilePath = document.FilePath;
                end
                preview = obj.createPreviewComponent(configured, parent);
                handles(component.Id) = preview;
                obj.applyProperties(preview, configured, configurationDocument, component.Id);
                for index = 1:numel(component.Children)
                    handles = obj.renderComponent(document, component.Children(index), preview, handles);
                end
                members = obj.Registry.selectionMembers(component.Factory);
                if ~isempty(members)
                    for childId = component.Children
                        child = configurationDocument.getComponentByName(document.getComponent(childId).Name);
                        if isempty(child) || ~any(members == child.Factory), continue, end
                        states = configurationDocument.getEffectivePropertyStates(child.Id);
                        value = states(arrayfun(@(item) item.Definition.Path == "Value", states)).Resolution;
                        if value.IsKnown && logical(value.EffectiveValue) && isKey(handles, childId)
                            selected = handles(childId);
                            preview.SelectedObject = selected;
                        end
                    end
                end
            catch exception
                obj.Draft = obj.Draft.addFailure(component.Id, "", string(exception.message));
            end
        end

        function label = createUnavailableLabel(obj, component, document, parent)
            % createUnavailableLabel Display an editor-owned stand-in at owned literal coordinates.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                component (1, 1) yamada.model.ComponentRecord
                document (1, 1) yamada.model.DocumentModel
                parent
            end
            arguments (Output)
                label (1, 1) matlab.ui.control.Label
            end

            % Preserve native creation order for the grid's implicit placement.
            text = component.Metadata.SourceDisplayName + " (MATLAB " + ...
                component.Metadata.UnavailableRelease + " or later)";
            label = uilabel(parent, "Text", text, "Tooltip", text, "WordWrap", "on");
            grid = isa(parent, "matlab.ui.container.GridLayout");
            if grid
                coordinates = yamada.model.GridLayoutStatePolicy.previewChildCoordinates( ...
                    component, document);
                if ~isempty(coordinates{1}), label.Layout.Row = coordinates{1}; end
                if ~isempty(coordinates{2}), label.Layout.Column = coordinates{2}; end
            else
                settings = component.getSettings("Position");
                if isempty(settings), return, end
                setting = settings(end);
                value = setting.LiteralValue;
                if setting.IsCertain && setting.ValueKind == "literal" && isnumeric(value) && ...
                        isreal(value) && all(isfinite(value), "all") && numel(value) == 4 && all(value(3:4) >= 0)
                    label.Position = reshape(value, 1, 4);
                end
            end
        end

        function applyProperties(obj, preview, component, document, ownerId)
            % applyProperties Assign editable literal properties without source evaluation.
            %   COMPONENT may come from a planned copy of the document, so reports
            %   name OWNERID, the drawn component of the displayed document.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                preview
                component (1, 1) yamada.model.ComponentRecord
                document (1, 1) yamada.model.DocumentModel
                ownerId (1, 1) string
            end

            % Isolate unsupported preview assignments as nonblocking diagnostics.
            definition = obj.Registry.get(component.Factory, component.CreationArguments);
            [entries, positionReason, gridReason] = yamada.model.PropertyApplicationPlanner.forPreview( ...
                component, document);
            obj.Draft = obj.Draft.addPlacement(ownerId, positionReason, gridReason);
            for index = 1:numel(entries)
                entry = entries(index);
                if entry.ValueKind ~= "literal" || ~entry.IsEditable || ...
                        obj.Registry.isUnavailableSourceProperty(definition.Id, entry.Path)
                    continue
                end
                property = definition.getProperty(entry.Path);
                if entry.Path == "TickLabelFormat" && component.Factory == "geoaxes", property = yamada.model.PropertyDefinition.empty; end
                imageSource = ~isempty(property) && property.PreviewPolicy == "adapt" && property.Editor == "asset";
                if ~imageSource && ~isempty(property) && ...
                        any(property.PreviewPolicy == ["skip", "notRendered"])
                    continue
                end
                if entry.Path == "Position" && ...
                        isa(preview.Parent, "matlab.ui.container.GridLayout")
                    % Grid layout owns child geometry through Layout.Row/Column.
                    continue
                end
                try
                    value = entry.LiteralValue;
                    if imageSource
                        value = obj.resolveImageSource(value, document);
                        if strlength(value) == 0
                            continue
                        end
                    end
                    obj.setProperty(preview, entry.Path, value, component);
                catch exception
                    obj.Draft = obj.Draft.addFailure(ownerId, entry.Path, string(exception.message));
                end
            end
        end

        function path = resolveImageSource(obj, value, document)
            % resolveImageSource Resolve a local image path relative to its app source.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer %#ok<INUSA>
                value
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                path (1, 1) string
            end

            path = "";
            if ~(ischar(value) || (isstring(value) && isscalar(value)))
                return
            end
            requested = string(value);
            if strlength(requested) == 0
                return
            end

            % Opened apps interpret relative assets beside their source file.
            if strlength(document.FilePath) > 0
                sourceRelative = fullfile(fileparts(document.FilePath), requested);
                if isfile(sourceRelative)
                    path = string(sourceRelative);
                    return
                end
            end
            if isfile(requested)
                path = requested;
            end
        end

        function createPreviewSurface(obj, root, parent)
            % createPreviewSurface Place an actual-size client area in the scroll host.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                root (1, 1) yamada.model.ComponentRecord
                parent
            end

            % Construct editor-owned wrappers once; subsequent root edits reuse them.
            content = uipanel(parent, BorderType="none", AutoResizeChildren="off", ...
                BackgroundColor=[0.35 0.36 0.38], Tag="yamada-preview-scroll-content");
            frame = uipanel(content, BorderType="none", AutoResizeChildren="off", ...
                BackgroundColor=[0.53 0.54 0.55], Tag="yamada-preview-frame");
            obj.PreviewSurface = uipanel(frame, BorderType="none", AutoResizeChildren="off", ...
                BackgroundColor=[0.94 0.94 0.94], Tag="yamada-preview-canvas");
            obj.updatePreviewSurface(root, parent);
        end

        function updatePreviewSurface(obj, root, parent)
            % updatePreviewSurface Adapt figure client size and color without replacing preview children.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                root (1, 1) yamada.model.ComponentRecord
                parent
            end
            sourceSize = [560 420];
            entry = root.getProperty("Position");
            if ~isempty(entry) && entry.ValueKind == "literal" && isnumeric(entry.LiteralValue) && ...
                    isreal(entry.LiteralValue) && numel(entry.LiteralValue) == 4 && ...
                    all(isfinite(entry.LiteralValue)) && all(entry.LiteralValue(3:4) > 0)
                sourceSize = reshape(entry.LiteralValue(3:4), 1, []);
            end
            available = obj.parentInnerPosition(parent);
            frameSize = double(sourceSize) + 2;
            contentSize = max(double(available(3:4)), frameSize + 2 * obj.PreviewMargin);
            frame = obj.PreviewSurface.Parent;
            frame.Parent.Position = [1 1 contentSize];
            frame.Position = [floor((contentSize - frameSize) ./ 2) + 1 frameSize];
            obj.PreviewSurface.Position = [2 2 double(sourceSize)];
            colorEntry = root.getProperty("Color");
            if ~isempty(colorEntry) && colorEntry.ValueKind == "literal"
                try
                    obj.PreviewSurface.BackgroundColor = colorEntry.LiteralValue;
                catch
                    % Keep the R2024a UIFigure default for unsupported colors.
                end
            end
        end

        function preview = createPreviewComponent(obj, component, parent)
            % createPreviewComponent Create one ordinary control on the preview surface.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                component (1, 1) yamada.model.ComponentRecord
                parent
            end
            % Figure-only controls are filtered before this safe factory call.
            factoryArguments = yamada.model.PropertyApplicationPlanner.forPreviewArguments(component);
            preview = feval(char(component.Factory), parent, ...
                factoryArguments{:});
        end

        function setProperty(obj, target, path, value, component)
            % setProperty Apply a reviewed direct or nested graphics property.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer
                target
                path string
                value
                component (1, 1) yamada.model.ComponentRecord
            end

            % Assign nested Layout properties directly, avoiding a detached value copy.
            if isempty(obj.Registry)
                error("yamada:PreviewRenderer:Uninitialized", ...
                    "Preview rendering requires a component registry.");
            end
            if path == "Items" && iscell(value) && ...
                    all(cellfun(@(item) isstring(item) && isscalar(item), value))
                value = string(value);
            end
            if path == "Position" && isnumeric(value) && numel(value) == 4 && ...
                obj.usesPixelPosition(target)
                definition = obj.Registry.get(component.Factory, component.CreationArguments);
                property = definition.getProperty("Position");
                if ~isempty(property) && yamada.model.PositionGeometry.applies(property.Application.ValuePolicy)
                    orientation = "";
                    if isprop(target, "Orientation"), orientation = string(target.Orientation); end
                    spec = yamada.model.PositionGeometry.constraint(property.Application.ValuePolicy, ...
                        orientation, strlength(orientation) > 0);
                    target.Position = yamada.model.PositionGeometry.normalize(reshape(double(value), 1, 4), spec);
                    return
                end
                constraint = definition.resizeConstraintFor(component.CreationArguments);
                if constraint == "fixedHeight"
                    % Slider-like controls reject height writes entirely.
                    target.Position(1:3) = value(1:3);
                    return
                elseif constraint == "aspectRatio"
                    % Preserve the control's runtime aspect ratio while moving/scaling it.
                    current = double(target.Position);
                    ratio = current(3) / max(current(4), eps);
                    value(4) = value(3) / max(ratio, eps);
                    target.Position = value;
                    return
                end
            end
            % Geographic limits are an allowlisted operation on an editor-owned axes.
            if path == "GeographicLimits" && isa(target,"matlab.graphics.axis.GeographicAxes")
                if iscell(value)
                    geolimits(target,value{1},value{2});
                else
                    geolimits(target,value);
                end
                return
            end
            parts = split(path, ".");
            if isscalar(parts)
                target.(parts(1)) = value;
            elseif numel(parts) == 2
                target.(parts(1)).(parts(2)) = value;
            elseif numel(parts) == 3 && any(parts(1) == ["XAxis","YAxis","ZAxis"]) && ...
                    parts(2) == "SecondaryLabel" && parts(3) == "String"
                target.(parts(1)).SecondaryLabel.String = value;
            else
                error("yamada:PreviewRenderer:UnsupportedPropertyPath", ...
                    "Preview property path ""%s"" is too deeply nested.", path);
            end
        end

        function position = parentInnerPosition(obj, parent)
            % parentInnerPosition Return the usable coordinate rectangle of a UI parent.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer %#ok<INUSA>
                parent
            end
            arguments (Output)
                position (1, 4) double
            end

            % Use the inner dimensions; child Position values are always parent-local.
            if isprop(parent, "InnerPosition")
                position = double(parent.InnerPosition);
            else
                position = double(parent.Position);
            end
        end

        function result = usesPixelPosition(obj, target)
            % usesPixelPosition Report whether a target interprets Position in pixels.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewRenderer %#ok<INUSA>
                target
            end
            arguments (Output)
                result (1, 1) logical
            end

            % UI controls without Units use pixel Position; normalized axes do not.
            result = isprop(target, "Position") && ...
                (~isprop(target, "Units") || string(target.Units) == "pixels");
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
