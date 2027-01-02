classdef (Abstract) PropertyEdit < yamada.model.EditOperation
    % PropertyEdit Implement the edits that change property values.
    %   The static methods are the bodies of the SetProperties, EditAxes, and
    %   EditGrid operations. Only yamada.model.DocumentModel calls them, inside
    %   the yamada.model.EditTransaction of its public entry point. Dependent
    %   values that a request implies are planned by
    %   DocumentModel.restateDependentChanges before a body applies them, so
    %   each request, with its dependent changes, becomes one history step.
    %
    %   Example (inside a DocumentModel method):
    %       entries = yamada.model.EditTransaction.run(obj, ...
    %           yamada.model.ComponentClipboard.empty, ...
    %           yamada.model.EditKind.SetProperties, ...
    %           @() yamada.model.operation.PropertyEdit.setProperties(obj, id, changes));

    methods (Static, Access = ?yamada.model.DocumentModel)
        function entries = setProperties(document, componentId, changes)
            % setProperties Apply one preflighted property batch as a single undoable edit.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                changes (1, :) struct
            end
            arguments (Output)
                entries yamada.model.PropertyEntry
            end

            % Preflight every target before changing any component property.
            component = document.getComponent(componentId);
            if isempty(component)
                error("yamada:DocumentModel:UnknownComponent", ...
                    "Component ID ""%s"" does not exist.", componentId);
            end
            if component.isReleaseUnavailable()
                error("yamada:DocumentModel:ReadOnlyProperty", "This component is unavailable in the loaded MATLAB release.");
            end
            if isempty(changes) || ~isfield(changes, "Path") || ~isfield(changes, "Value")
                error("yamada:DocumentModel:InvalidPropertyBatch", ...
                    "Every property batch change must provide Path and Value fields.");
            end
            paths = string({changes.Path});
            if any(strlength(paths) == 0) || numel(unique(paths)) ~= numel(paths)
                error("yamada:DocumentModel:InvalidPropertyBatch", ...
                    "Property batch paths must be nonempty and unique.");
            end
            inputChanges = changes;
            changes = document.withAutomaticModes(component, changes);
            changes = document.onOffInSourceStyle(component, changes);
            paths = string({changes.Path});
            historyChanges = repmat(struct("Path", "", "HadOldValue", false, ...
                "OldValue", [], "NewValue", [], "TargetSettingId", 0, "OldEntry", []), 1, numel(changes));
            implied = false(1, numel(changes));
            for index = 1:numel(changes)
                entry = component.getProperty(paths(index));
                % A call-implied value is superseded by an owned source insertion, never written in place.
                implied(index) = yamada.source.AxesSettingPlacement.isImplied(entry);
                if ~isempty(entry) && ~entry.IsEditable && ~implied(index)
                    error("yamada:DocumentModel:ReadOnlyProperty", ...
                        "Property ""%s"" is source-backed and read-only.", paths(index));
                end
                historyChanges(index).Path = paths(index);
                historyChanges(index).HadOldValue = ~isempty(entry);
                if ~isempty(entry)
                    historyChanges(index).OldValue = entry.LiteralValue;
                    historyChanges(index).TargetSettingId = document.propertySettingId(entry);
                end
                % An implied value compares by the call's literal, which the entry does not expose.
                if implied(index)
                    historyChanges(index).OldEntry = entry.toStruct();
                    settings = component.getSettings(paths(index));
                    historyChanges(index).OldValue = settings(end).LiteralValue;
                    if isstring(historyChanges(index).OldValue) && ischar(changes(index).Value)
                        historyChanges(index).OldValue = char(historyChanges(index).OldValue);
                    end
                end
                historyChanges(index).NewValue = changes(index).Value;
            end

            unchanged = arrayfun(@(change) change.HadOldValue && ...
                isequaln(change.OldValue, change.NewValue), historyChanges);
            % A stored value that a later alias overrides is written again, after that alias.
            document.ensureCurrentSource();
            aliases = document.aliasPlacements(component, changes);
            overridden = ismember(paths, string({aliases.Path}));
            unchanged(overridden) = false;
            requested = changes;
            historyChanges(unchanged) = [];
            changes(unchanged) = [];
            implied(unchanged) = [];
            if any(arrayfun(@(alias) alias.Plan.Action == "move", aliases))
                % Moving a statement binds its owner again, so the proven candidate is what gets published.
                [parsed, patches] = document.preflightPropertyChanges(componentId, requested);
                entries = yamada.model.operation.PropertyEdit.applyChanges(document, component, historyChanges, implied, ...
                    parsed.CurrentText, parsed, patches);
                document.assertAliasesDecided(componentId, aliases);
                return
            end
            shadow = yamada.model.DocumentModel.empty;
            if ~isempty(changes), shadow = document.beginShadow(); end
            if ~isempty(changes) && document.tryImmediateProperties(componentId, requested)
                document.finishShadow(shadow, @(copy) copy.setProperty(componentId, inputChanges));
                entries = yamada.model.PropertyEntry.empty;
                for path = string({changes.Path}), entries(end + 1) = component.getProperty(path); end %#ok<AGROW>
                document.assertAliasesDecided(componentId, aliases);
                return
            end
            % A call-implied value that needs the wider proof becomes an ordinary pending value;
            % its call stays in source, and Undo restores the implied entry itself.
            if ~isempty(changes)
                document.preflightPropertyChanges(componentId, requested);
            else
                states = document.getEffectivePropertyStates(componentId);
                document.assertRequestedStates(states, requested);
            end

            entries = yamada.model.operation.PropertyEdit.applyChanges(document, component, historyChanges, implied);
            document.assertAliasesDecided(componentId, aliases);
        end

        function changes = commitChanges(document, componentId, changes)
            % commitChanges Run the body of commitPropertyChanges inside its transaction.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                changes (1, :) struct
            end
            arguments (Output)
                changes (1, :) struct
            end

            changes = document.restateDependentChanges(componentId, changes);
            yamada.model.operation.PropertyEdit.setProperties(document, componentId, changes);
            document.validatePropertyCommit();
        end

        function editAxes(document,id,path,value,action)
            % editAxes Validate and publish one axes setting with reversible source ownership.
            arguments (Input)
                document (1,1) yamada.model.DocumentModel
                id (1,1) string
                path (1,1) string
                value
                action (1,1) string
            end
            bound = document.prepareTrackedSource();
            assert(bound || document.currentModelIsBound(), "yamada:DocumentModel:UnsafeAxesSource", ...
                "The axes source must match the current document.");
            component = document.getComponent(id);
            assert(~isempty(component) && component.IsEditable, ...
                "yamada:DocumentModel:UnsafeAxesSource", "The selected axes cannot be edited.");
            % Effective Modes are resolved only when a companion call needs them.
            effective = @(modePath) document.effectiveValue(id, modePath);
            [batch, requested, forward, inverse, paths] = yamada.source.AxesInspectorEdits.plan( ...
                document,component,path,value,action,effective);
            if batch.AfterText == document.CurrentText, return, end
            before = document.CurrentSource;
            [state, forward] = document.publishAxesSource(component,batch,forward,"",paths, ...
                struct("Path",path,"Value",{requested},"Action",action));
            if ~isempty(forward.Placements), inverse.RemovedIds = [forward.Placements.Setting.Id]; end
            document.recordPublishedEdit(struct("Kind","axes-inspector","ComponentId",id,"Paths",paths, ...
                "AxesForward",forward,"AxesInverse",inverse, ...
                "SourceForward",batch.Edits,"SourceInverse",batch.InverseEdits, ...
                "SourceBeforeId",before.StateId,"SourceAfterId",state.StateId));
        end

        function entries = editGrid(document, gridId, changes)
            % editGrid Atomically apply one grid and direct-child layout change set.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                gridId (1, 1) string
                changes (1, :) struct
            end
            arguments (Output)
                entries yamada.model.PropertyEntry
            end

            document.ensureCurrentSource();
            % Preflight every grid-owned and direct-child target before mutation.
            grid = document.getComponent(gridId);
            if isempty(grid) || grid.Factory ~= "uigridlayout"
                error("yamada:DocumentModel:InvalidGridLayoutEdit", ...
                    "Grid layout ID ""%s"" does not identify a Grid Layout.", gridId);
            end
            if ~grid.IsEditable || isempty(changes) || ...
                    ~isfield(changes, "ComponentId") || ~isfield(changes, "Path") || ...
                    ~isfield(changes, "Value")
                error("yamada:DocumentModel:InvalidGridLayoutEdit", ...
                    "A grid layout edit requires editable ComponentId, Path, and Value changes.");
            end
            componentIds = string({changes.ComponentId});
            paths = string({changes.Path});
            keys = componentIds + char(0) + paths;
            if any(strlength(componentIds) == 0) || any(strlength(paths) == 0) || ...
                    numel(unique(keys)) ~= numel(keys)
                error("yamada:DocumentModel:InvalidGridLayoutEdit", ...
                    "Grid layout edit targets must be nonempty and unique.");
            end

            historyChanges = repmat(struct("ComponentId", "", "Path", "", ...
                "HadOldValue", false, "OldValue", [], "NewValue", []), 1, numel(changes));
            for index = 1:numel(changes)
                component = document.getComponent(componentIds(index));
                if isempty(component) || ~component.IsEditable
                    error("yamada:DocumentModel:InvalidGridLayoutEdit", ...
                        "Every grid layout edit target must be an editable component.");
                end
                yamada.model.operation.PropertyEdit.validateGridLayoutTarget(grid, component, paths(index), changes(index).Value);
                entry = component.getProperty(paths(index));
                if ~isempty(entry) && ~entry.IsEditable
                    error("yamada:DocumentModel:ReadOnlyProperty", ...
                        "Property ""%s"" is source-backed and read-only.", paths(index));
                end
                historyChanges(index).ComponentId = componentIds(index);
                historyChanges(index).Path = paths(index);
                historyChanges(index).HadOldValue = ~isempty(entry);
                if ~isempty(entry)
                    historyChanges(index).OldValue = entry.LiteralValue;
                end
                historyChanges(index).NewValue = changes(index).Value;
            end

            % A request that writes only the values the source already holds changes nothing.
            if all(arrayfun(@(change) change.HadOldValue && isequaln(change.OldValue, change.NewValue), historyChanges))
                entries = yamada.model.PropertyEntry.empty;
                for change = historyChanges
                    entries(end + 1) = document.getComponent(change.ComponentId).getProperty(change.Path); %#ok<AGROW>
                end
                return
            end

            shadow = document.beginShadow();
            if document.tryImmediatePropertyBatch(changes)
                document.finishShadow(shadow, @(copy) copy.applyGridLayoutEdit(gridId, changes));
                entries = yamada.model.PropertyEntry.empty;
                for change = changes
                    entries(end + 1) = document.getComponent(string(change.ComponentId)).getProperty(string(change.Path)); %#ok<AGROW>
                end
                return
            end

            % Check the combined emitted initialization before changing parsed records.
            if any(arrayfun(@(id) yamada.model.SourceOwnership.hasSource(document.getComponent(id)), componentIds)) && ...
                    strlength(document.CurrentText) > 0
                candidate = document.structuralCandidate();
                for change = changes
                    target = candidate.getComponent(string(change.ComponentId));
                    target.setProperty(string(change.Path), change.Value);
                end
                [source, diagnostics, sourcePatches] = yamada.source.RoundTripGenerator().generate(candidate);
                if strlength(source) == 0 || yamada.validation.ModelValidator.hasErrors(diagnostics)
                    error("yamada:DocumentModel:UnsafePropertyEdit", "%s", strjoin(string({diagnostics.Message}), newline));
                end
                [parsed, ~] = candidate.editedSourceCandidate(source, sourcePatches);
                diagnostics = parsed.Diagnostics;
                if yamada.validation.ModelValidator.hasErrors(diagnostics)
                    error("yamada:DocumentModel:UnsafePropertyEdit", "%s", strjoin(string({diagnostics.Message}), newline));
                end
                for id = unique(componentIds, "stable")
                    original = document.getComponent(id);
                    configured = parsed.getComponentByName(original.Name);
                    if isempty(configured)
                        error("yamada:DocumentModel:UnsafePropertyEdit", "A grid-edit component was not retained.");
                    end
                    states = parsed.getEffectivePropertyStates(configured.Id);
                    document.assertRequestedStates(states, changes(componentIds == id));
                end
            end

            % Apply each change; the edit transaction restores a failure part-way.
            entries = yamada.model.PropertyEntry.empty;
            for index = 1:numel(historyChanges)
                component = document.getComponent(historyChanges(index).ComponentId);
                entries(end + 1) = component.setProperty( ...
                    historyChanges(index).Path, historyChanges(index).NewValue); %#ok<AGROW>
            end
            document.recordHistory(struct("Kind", "grid-layout-edit", ...
                "GridId", gridId, "Changes", historyChanges));
        end
    end

    methods (Static, Access = private)
        function entries = applyChanges(document, component, historyChanges, implied, source, parsed, patches)
            % applyChanges Write a checked batch into the live records and record it as one history step.
            %   SOURCE, PARSED, and PATCHES give the candidate to publish.
            %   Without them the source is generated from the changed records.
            %   The edit transaction restores a failure part-way.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                historyChanges (1, :) struct
                implied (1, :) logical
                source (1, 1) string = ""
                parsed yamada.model.DocumentModel = yamada.model.DocumentModel.empty
                patches struct = struct([])
            end
            arguments (Output)
                entries yamada.model.PropertyEntry
            end
            entries = yamada.model.PropertyEntry.empty;
            for index = 1:numel(historyChanges)
                if implied(index), component.removeProperty(historyChanges(index).Path); end
                entries(end + 1) = component.setProperty( ...
                    historyChanges(index).Path, historyChanges(index).NewValue); %#ok<AGROW>
                historyChanges(index).TargetSettingId = document.propertySettingId(entries(end));
            end
            if ~isempty(historyChanges)
                document.recordHistory(struct("Kind", "property-batch", ...
                    "ComponentId", component.Id, "Changes", historyChanges), source, parsed, patches);
            end
        end

        function validateGridLayoutTarget(grid, component, path, value)
            % validateGridLayoutTarget Restrict a grid change set to its owned layout surface.
            arguments (Input)
                grid (1, 1) yamada.model.ComponentRecord
                component (1, 1) yamada.model.ComponentRecord
                path (1, 1) string
                value
            end

            if component == grid
                if ~any(path == ["RowHeight", "ColumnWidth"])
                    error("yamada:DocumentModel:InvalidGridLayoutEdit", ...
                        "Grid layout edits may change only RowHeight or ColumnWidth on the grid.");
                end
                message = yamada.model.GridTrackList.validate(value);
                if strlength(message) > 0
                    error("yamada:DocumentModel:InvalidGridLayoutEdit", "%s", message);
                end
                return
            end
            if component.ParentId ~= grid.Id || ...
                    ~any(path == ["Layout.Row", "Layout.Column"])
                error("yamada:DocumentModel:InvalidGridLayoutEdit", ...
                    "Grid layout edits may change only direct-child Layout.Row or Layout.Column values.");
            end
            if ~isnumeric(value) || ~isvector(value) || isempty(value) || ...
                    numel(value) > 2 || any(~isfinite(value)) || any(value < 1) || ...
                    any(value ~= floor(value))
                error("yamada:DocumentModel:InvalidGridLayoutEdit", ...
                    "Grid row and column values must be positive integer scalars or spans.");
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
%}
