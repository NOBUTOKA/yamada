classdef SubtreeSnapshot
    % SubtreeSnapshot Capture independent component data in stable hierarchy order.
    %   This value object validates hierarchy links and retains literal and source
    %   data without sharing component or property handles. Operation-specific
    %   source safety and destination validation belong to editing planners.

    properties (SetAccess = private)
        % RootId - Identity of the captured subtree root.
        RootId string = ""
        % Records - Parent-first immutable component and property data.
        Records struct = struct([])
        % SourceFragments - Frozen owned initialization statements and their editable tokens.
        SourceFragments struct = struct([])
        % SourceParentFactory - Original parent's factory, retained even after Cut.
        SourceParentFactory string = ""
        % SourcePosition - Position resolved once in the original placement context, when known.
        SourcePosition double = []
    end

    methods
        function obj = SubtreeSnapshot(document, rootId, checkHierarchy)
            % SubtreeSnapshot Validate and capture one complete component subtree.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                rootId (1, 1) string
                checkHierarchy (1, 1) logical = true
            end
            arguments (Output)
                obj (1, 1) yamada.model.SubtreeSnapshot
            end

            % Reject ambiguous document identities before resolving hierarchy links.
            if checkHierarchy
                ids = string({document.Components.Id});
                parentIds = string({document.Components.ParentId});
                if numel(unique(ids)) ~= numel(ids) || any(strlength(ids) == 0)
                    error("yamada:SubtreeSnapshot:InvalidHierarchy", "Component identities must be nonempty and unique.");
                end
            end
            obj.RootId = rootId;
            pending = rootId;
            visited = strings(1, 0);
            while ~isempty(pending)
                id = pending(1);
                pending(1) = [];
                component = document.getComponent(id);
                if isempty(component)
                    error("yamada:SubtreeSnapshot:MissingComponent", "A subtree component does not exist.");
                end
                if any(visited == id)
                    error("yamada:SubtreeSnapshot:InvalidHierarchy", "The subtree contains a cycle or repeated child.");
                end
                visited(end + 1) = id; %#ok<AGROW>

                if checkHierarchy
                    % Validate both directions, including children omitted from the parent list.
                    expected = ids(parentIds == id);
                    if numel(unique(component.Children)) ~= numel(component.Children) || ...
                            ~isequal(sort(expected(:)), sort(component.Children(:)))
                        error("yamada:SubtreeSnapshot:InvalidHierarchy", "Parent and child links disagree.");
                    end
                    if strlength(component.ParentId) > 0
                        parent = document.getComponent(component.ParentId);
                        if isempty(parent) || sum(parent.Children == id) ~= 1
                            error("yamada:SubtreeSnapshot:InvalidHierarchy", "The component parent link is invalid.");
                        end
                    elseif id ~= document.RootComponentId
                        error("yamada:SubtreeSnapshot:InvalidHierarchy", "Only the document root may have no parent.");
                    end
                end
                record = yamada.model.SubtreeSnapshot.capture(component);
                if isempty(obj.Records), obj.Records = record; else, obj.Records(end + 1) = record; end
                pending = [component.Children, pending]; %#ok<AGROW>
            end
        end
    end

    methods
        function obj = withSourceFragments(obj, fragments, parentFactory, position)
            % withSourceFragments Attach independent sources indexed by owner and appearance.
            arguments (Input)
                obj (1, 1) yamada.model.SubtreeSnapshot
                fragments (1, :) struct
                parentFactory (1, 1) string
                position double
            end
            arguments (Output)
                obj (1, 1) yamada.model.SubtreeSnapshot
            end
            % Fragments outlive their document in the clipboard, so they must hold values only.
            yamada.model.SubtreeSnapshot.validateValue(fragments);
            obj.SourceFragments = fragments;
            obj.SourceParentFactory = parentFactory;
            obj.SourcePosition = position;
        end

        function components = materialize(obj)
            % materialize Create independent records retaining original identity and source data.
            arguments (Input)
                obj (1, 1) yamada.model.SubtreeSnapshot
            end
            arguments (Output)
                components yamada.model.ComponentRecord
            end

            % Reconstruct each record without sharing mutable property handles.
            components = yamada.model.ComponentRecord.empty;
            for index = 1:numel(obj.Records)
                record = obj.Records(index);
                component = yamada.model.ComponentRecord(record.Id, record.Name, record.Factory, ...
                    record.DeclaredType, record.Origin);
                component.ParentId = record.ParentId;
                component.CreationArguments = record.CreationArguments;
                component.IsEditable = record.IsEditable;
                component.SourceSpans = record.SourceSpans;
                component.Metadata = record.Metadata;
                component.Diagnostics = record.Diagnostics;
                for child = record.Children, component.addChild(child); end
                component.restoreProperties(record.Properties);
                if isfield(record, "Settings"), component.restoreSettings(record.Settings); end
                components(end + 1) = component; %#ok<AGROW>
            end
        end
    end

    methods (Access = ?yamada.model.SourceHistoryRebaser)
        function obj = relocated(obj, batch)
            % relocated Return the snapshot with every source location its records hold carried by BATCH.
            %   History replays the records in the source BATCH produces, as
            %   Save As renames the class, so declarations, creations,
            %   settings, property entries, and diagnostics move with it. A
            %   location BATCH cannot carry rejects the rename.
            arguments (Input)
                obj (1, 1) yamada.model.SubtreeSnapshot
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                obj (1, 1) yamada.model.SubtreeSnapshot
            end
            records = obj.Records;
            for index = 1:numel(records)
                record = records(index);
                record.Settings = yamada.model.SourceLocationUpdate.relocateSettings(record.Settings, batch);
                for field = ["Declaration", "Creation"]
                    record.SourceSpans.(field) = yamada.model.SubtreeSnapshot.carried(record.SourceSpans.(field), batch);
                end
                for entry = 1:numel(record.Properties)
                    record.Properties(entry).SourceSpan = yamada.model.SubtreeSnapshot.carried(record.Properties(entry).SourceSpan, batch);
                end
                for entry = 1:numel(record.Diagnostics)
                    diagnostic = record.Diagnostics(entry);
                    if isempty(diagnostic.SourceSpan), continue, end
                    record.Diagnostics(entry) = diagnostic.relocated(diagnostic.ComponentId, ...
                        yamada.model.SubtreeSnapshot.carried(diagnostic.SourceSpan, batch));
                end
                records(index) = record;
            end
            obj.Records = records;
        end
    end

    methods (Static, Access = private)
        function span = carried(span, batch)
            % carried Return an optional span carried by BATCH, rejecting one it cannot carry.
            arguments (Input)
                span omal.SourceSpan
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                span omal.SourceSpan
            end
            if isempty(span), return, end
            [span, valid] = batch.mapSpan(span);
            assert(valid, "yamada:SourceLocationUpdate:NeedsRescan", "History source locations cannot be rebased.");
        end
    end

    methods (Static, Access = ?yamada.model.SubtreePlacementPlanner)
        function properties = gridCoordinates(document, id)
            % gridCoordinates Share validated root coordinates without recapturing destination subtrees.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                id (1, 1) string
            end
            arguments (Output)
                properties struct
            end
            component = document.getComponent(id);
            if ~isempty(component) && component.isReleaseUnavailable()
                properties = struct("Path", {}, "LiteralValue", {}, "ValueKind", {}, "IsEditable", {});
                coordinates = yamada.model.GridLayoutStatePolicy.previewChildCoordinates(component, document);
                paths = ["Layout.Row", "Layout.Column"];
                for index = 1:2
                    if isempty(coordinates{index}), continue, end
                    properties(end + 1) = struct("Path", paths(index), "LiteralValue", coordinates{index}, ...
                        "ValueKind", "literal", "IsEditable", true); %#ok<AGROW>
                end
                return
            end
            context = document.evaluationContext();
            scope = context.readScope(); %#ok<NASGU>
            key = "placement:grid-coordinates";
            [records, found] = context.lookup(key);
            if ~found
                [~, attempted] = context.lookup(key + ":attempted");
                if ~attempted
                    context.remember(key + ":attempted", true);
                    try
                        % Validate the same hierarchy and values once before projecting coordinates.
                        snapshot = yamada.model.SubtreeSnapshot(document, document.RootComponentId);
                        records = struct("Id", {}, "Properties", {});
                        for record = snapshot.Records
                            entries = record.Properties;
                            entries = entries(ismember(string({entries.Path}), ["Layout.Row", "Layout.Column"]));
                            records(end + 1) = struct("Id", record.Id, "Properties", entries); %#ok<AGROW>
                        end
                        context.remember(key, records);
                        [records, found] = context.lookup(key);
                    catch exception
                        if ~startsWith(string(exception.identifier), "yamada:SubtreeSnapshot:")
                            rethrow(exception)
                        end
                    end
                end
            end
            if found
                match = find(string({records.Id}) == id, 1);
                if ~isempty(match)
                    properties = records(match).Properties;
                    return
                end
            end
            % Unrelated invalid records must not add a new refusal to an otherwise legal destination.
            snapshot = yamada.model.SubtreeSnapshot(document, id);
            properties = snapshot.Records(1).Properties;
        end
    end

    methods (Static, Access = private)
        function record = capture(component)
            % capture Store all component fields and independent property values.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                record (1, 1) struct
            end

            % Reject payloads that would retain live objects or callable behavior.
            yamada.model.SubtreeSnapshot.validateValue(component.CreationArguments);
            yamada.model.SubtreeSnapshot.validateValue(component.Metadata);
            yamada.model.SubtreeSnapshot.validateValue(component.SourceSpans);
            properties = struct("Path", {}, "ValueKind", {}, "LiteralValue", {}, ...
                "SourceExpression", {}, "IsEditable", {}, "Origin", {}, "SourceSpan", {}, "Metadata", {}, "Diagnostics", {});
            for index = 1:numel(component.Properties)
                entry = component.Properties(index);
                yamada.model.SubtreeSnapshot.validateValue(entry.LiteralValue);
                yamada.model.SubtreeSnapshot.validateValue(entry.Metadata);
                properties(end + 1) = entry.toStruct(); %#ok<AGROW>
            end
            settings = component.settingSnapshot();
            yamada.model.SubtreeSnapshot.validateValue(settings);
            record = struct("Id", component.Id, "Name", component.Name, "Factory", component.Factory, ...
                "DeclaredType", component.DeclaredType, "Origin", component.Origin, ...
                "ParentId", component.ParentId, "Children", component.Children, ...
                "CreationArguments", {component.CreationArguments}, "IsEditable", component.IsEditable, ...
                "Properties", properties, "Settings", settings, "SourceSpans", component.SourceSpans, ...
                "Metadata", component.Metadata, "Diagnostics", component.Diagnostics);
        end

        function validateValue(value)
            % validateValue Allow only known value data, recursively checking containers.
            arguments (Input)
                value
            end

            % Keep unknown object classes out of clipboard snapshots without evaluating them.
            if iscell(value)
                for index = 1:numel(value)
                    yamada.model.SubtreeSnapshot.validateValue(value{index});
                end
            elseif isstruct(value)
                names = fieldnames(value);
                for index = 1:numel(value)
                    for field = 1:numel(names)
                        yamada.model.SubtreeSnapshot.validateValue(value(index).(names{field}));
                    end
                end
            elseif ~(isnumeric(value) || islogical(value) || ischar(value) || isstring(value) || ...
                    isa(value, "datetime") || isa(value, "duration") || isa(value, "calendarDuration") || ...
                    isa(value, "categorical") || isa(value, "omal.SourceSpan") || isa(value, "yamada.model.Diagnostic"))
                error("yamada:SubtreeSnapshot:UnsupportedValue", "Snapshot data contains an unsupported value class.");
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
