classdef IndexedSettingEdit
    % IndexedSettingEdit Derive canonical setting updates from primary editor edits and maintained indexes.
    %   The editor supplies values and placement recipes. Source text is not parsed to
    %   rediscover occurrences, ownership, method membership or execution order.
    methods (Static)
        function [state, settings, factoryArguments, execution] = prepare(document, source, component, batch, changes, placements, registry, removedIds, restoredStateId, reserve)
            % prepare Apply one known literal edit to settings, statements, layout and execution indexes.
            %   With reserve false, new settings keep detached temporary identities, so a
            %   candidate that may be discarded leaves the document's identity counter unchanged.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                source (1, 1) yamada.model.CurrentSourceState
                component (1, 1) yamada.model.ComponentRecord
                batch (1, 1) yamada.source.SourcePatchBatch
                changes (1, :) struct
                placements (1, :) struct
                registry (1, 1) yamada.model.ComponentRegistry
                removedIds (1, :) double = zeros(1, 0)
                restoredStateId (1, 1) string = ""
                reserve (1, 1) logical = true
            end
            arguments (Output)
                state (1, 1) yamada.model.CurrentSourceState
                settings yamada.model.PropertySetting
                factoryArguments cell
                execution (1, 1) struct
            end
            spec = struct("ComponentId", component.Id, "Changes", changes, "Placements", placements, "RemovedIds", removedIds);
            [state, bindings, execution] = yamada.model.IndexedSettingEdit.prepareMany(document, source, spec, batch, registry, restoredStateId, reserve);
            settings = bindings.Settings;
            factoryArguments = bindings.FactoryArguments;
        end

        function [state, bindings, execution] = prepareMany(document, source, specs, batch, registry, restoredStateId, reserve)
            % prepareMany Project one atomic patch across independently owned setting lists using shared execution indexes.
            %   reserve false keeps new settings detached; see prepare.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                source (1, 1) yamada.model.CurrentSourceState
                specs (1, :) struct
                batch (1, 1) yamada.source.SourcePatchBatch
                registry (1, 1) yamada.model.ComponentRegistry
                restoredStateId (1, 1) string = ""
                reserve (1, 1) logical = true
            end
            arguments (Output)
                state (1, 1) yamada.model.CurrentSourceState
                bindings (1, :) struct
                execution (1, 1) struct
            end
            analysis = source.Analysis;
            execution = yamada.model.SourceSettingRebinder.executionSequences(document, source, ...
                yamada.source.SourcePatchBatch(source.Text), registry);
            additions = yamada.source.SourceStatement.empty;
            anchors = zeros(1, 0); removedStatements = zeros(1, 0);
            constructorDelta = zeros(size(execution.Trace.Order));
            addedOwners = strings(1, 0); addedCounts = zeros(1, 0);
            bindings = struct("ComponentId", {}, "Settings", {}, "FactoryArguments", {});
            for spec = specs
                component = document.getComponent(spec.ComponentId);
                changes = spec.Changes; placements = spec.Placements; removedIds = spec.RemovedIds;
                original = component.Settings;
                remove = ismember([original.Id], removedIds);
                settings = original(~remove);
                % A call statement stays while another of its options or effects survives.
                for setting = original(remove & ismember(string({original.Method}), ["assignment","functionCall"]))
                    statement = analysis.statementIndices(setting.SourceSpan);
                    if any(arrayfun(@(item) isequal(item.SourceSpan, setting.SourceSpan), settings))
                        visit = find(execution.Trace.Order == statement);
                        constructorDelta(visit) = constructorDelta(visit) - 1;
                        continue
                    end
                    removedStatements = union(removedStatements,statement,"stable"); %#ok<AGROW>
                end
                creationIndex = analysis.statementIndices(component.SourceSpans.Creation);
                creationVisit = find(execution.Trace.Order == creationIndex);
                assert(isscalar(creationVisit), "yamada:SourceLiteralTransaction:WiderProof", "Creation needs one owned execution visit.");
                [creationSpan, valid] = batch.mapSpan(component.SourceSpans.Creation); assert(valid);
                % Existing records retain identities; only their numeric positions and requested payloads change.
                fields = ["SourceSpan", "ValueSpan", "NameSpan", "PairSpan", "ScopeSpan"];
                for index = 1:numel(settings)
                    record = settings(index).toStruct();
                    for field = fields
                        [record.Location.(field), valid] = batch.mapSpan(record.Location.(field));
                        assert(valid, "yamada:SourceLiteralTransaction:WiderProof", "An edit crossed another owned token boundary.");
                    end
                    % A change names its occurrence by SettingId, as a shared call argument or a restated
                    % dependent does, or else by path through the property entry's bound occurrence.
                    change = [];
                    named = false(1, numel(changes));
                    if isfield(changes, "SettingId")
                        named = arrayfun(@(item) ~isempty(item.SettingId), changes);
                        change = find(named & arrayfun(@(item) isequal(item.SettingId, settings(index).Id), changes), 1);
                    end
                    % Specialized axes rows name every occurrence and carry no paths.
                    if isempty(change) && isfield(changes, "Path")
                        change = find(~named & string({changes.Path}) == settings(index).Path, 1);
                        entry = component.getProperty(settings(index).Path);
                        if isempty(entry) || ~isfield(entry.Metadata, "SourceSettingId") || ...
                                entry.Metadata.SourceSettingId ~= settings(index).Id
                            change = [];
                        end
                        % A path-addressed request treats a call whose target is only inferred as
                        % implying its value; specialized axes rows address such a token by SettingId.
                        if yamada.source.AxesSettingPlacement.isImpliedSetting(settings(index)), change = []; end
                    end
                    % A value implied by a call owns no token, so the call keeps implying it while a new
                    % setting supersedes it.
                    if settings(index).Method == "functionCall" && isempty(settings(index).ValueSpan), change = []; end
                    if ~isempty(change), record.Value = changes(change).Value; end
                    settings(index) = yamada.model.PropertySetting(record.Path, record.Value, record.Location);
                end
                constructorDelta(creationVisit) = constructorDelta(creationVisit) - nnz(remove & string({original.Method}) == "nameValue");
                sourceName = document.sourceComponentName(component.Id);
                for placement = placements
                    if isfield(placement, "Statement")
                        % Axes commands carry the exact inserted statement and its typed occurrence.
                        settings = [settings yamada.model.IndexedSettingEdit.identify(document, placement.Setting, reserve)]; %#ok<AGROW>
                        % An option added to an existing call extends that statement's events in place.
                        if isempty(placement.Statement)
                            [call, ~] = analysis.statementNeighbors(placement.Offset);
                            visit = find(execution.Trace.Order == call);
                            assert(isscalar(visit), "yamada:SourceLiteralTransaction:WiderProof", "The extended call needs one execution visit.");
                            constructorDelta(visit) = constructorDelta(visit) + numel(placement.Setting);
                            continue
                        end
                        additions(end + 1) = placement.Statement; %#ok<AGROW>
                        addedOwners(end + 1) = sourceName; %#ok<AGROW>
                        addedCounts(end + 1) = numel(placement.Setting); %#ok<AGROW>
                        [anchor, ~] = analysis.statementNeighbors(placement.Offset);
                        assert(isscalar(anchor) && anchor > 0 && ...
                            analysis.Layout.Owner(anchor) == placement.Setting(1).OwnerMethod, ...
                            "yamada:SourceLiteralTransaction:WiderProof", "Insertion has no retained initializer anchor.");
                        anchors(end + 1) = anchor; %#ok<AGROW>
                        continue
                    end
                    change = find(string({changes.Path}) == placement.Path, 1);
                    assert(isscalar(change)); value = changes(change).Value;
                    encoded = yamada.source.LiteralEncoder.encode(value);
                    location = struct("Method", placement.Method, "Syntax", "dot", ...
                        "SourceSnapshotId", source.StateId, "OwnerMethod", placement.OwnerMethod);
                    method = analysis.Layout.Methods(string({analysis.Layout.Methods.Name}) == placement.OwnerMethod);
                    assert(isscalar(method));
                    [location.ScopeSpan, valid] = batch.mapSpan(method.Span); assert(valid);
                    if placement.Method == "assignment"
                        prefix = "app." + sourceName + "." + placement.Path + " = ";
                        raw = prefix + encoded;
                        first = yamada.model.IndexedSettingEdit.insertedOffset(batch, raw + ";");
                        location.SourceSpan = yamada.model.SourceSpan(first, first + strlength(raw));
                        location.PairSpan = location.SourceSpan;
                        nameStart = first + strlength("app." + sourceName + ".");
                        location.NameSpan = yamada.model.SourceSpan(nameStart, nameStart + strlength(placement.Path) - 1);
                        location.ValueSpan = yamada.model.SourceSpan(first + strlength(prefix), first + strlength(raw) - 1);
                        addedOwners(end + 1) = sourceName; %#ok<AGROW>
                        addedCounts(end + 1) = 1; %#ok<AGROW>
                        additions(end + 1) = yamada.source.SourceStatement(raw, location.SourceSpan, first + (0:strlength(raw) - 1)); %#ok<AGROW>
                        [anchor, ~] = analysis.statementNeighbors(placement.Offset);
                        assert(isscalar(anchor), "yamada:SourceLiteralTransaction:WiderProof", "Insertion has no retained statement anchor.");
                        anchors(end + 1) = anchor; %#ok<AGROW>
                    elseif placement.Method == "functionCall"
                        % A reviewed call form owns its argument and records its implied effects.
                        form = yamada.catalog.AxesSettingFunctionCatalog.formById(placement.Form, registry);
                        assert(isscalar(form), "yamada:SourceLiteralTransaction:WiderProof", "The call form is unavailable.");
                        [prefix, suffix] = yamada.source.AxesSettingPlacement.callText(form, "app." + sourceName);
                        raw = prefix + encoded + suffix;
                        first = yamada.model.IndexedSettingEdit.insertedOffset(batch, raw + ";");
                        sourceSpan = yamada.model.SourceSpan(first, first + strlength(raw));
                        valueFirst = first + strlength(prefix);
                        valueSpan = yamada.model.SourceSpan(valueFirst, valueFirst + strlength(encoded) - 1);
                        created = yamada.source.AxesSettingPlacement.callSettings(component.Factory, form, value, ...
                            placement.Path, sourceSpan, valueSpan, source.StateId);
                        for setting = created
                            settings(end + 1) = yamada.model.IndexedSettingEdit.identify(document, ...
                                setting.withScope(placement.OwnerMethod, location.ScopeSpan), reserve); %#ok<AGROW>
                        end
                        addedOwners(end + 1) = sourceName; %#ok<AGROW>
                        addedCounts(end + 1) = numel(created); %#ok<AGROW>
                        additions(end + 1) = yamada.source.SourceStatement(raw, sourceSpan, first + (0:strlength(raw) - 1)); %#ok<AGROW>
                        [anchor, ~] = analysis.statementNeighbors(placement.Offset);
                        assert(isscalar(anchor), "yamada:SourceLiteralTransaction:WiderProof", "Insertion has no retained statement anchor.");
                        anchors(end + 1) = anchor; %#ok<AGROW>
                        continue
                    else
                        constructor = original(string({original.Method}) == "nameValue");
                        assert(~isempty(constructor)); style = constructor(1);
                        location.Syntax = style.Syntax;
                        if style.Syntax == "nameEquals"
                            name = placement.Path; separator = "=";
                        else
                            quote = extractBetween(source.Text, style.NameSpan.StartOffset, style.NameSpan.StartOffset);
                            if quote == "'", name = yamada.source.LiteralEncoder.encode(char(placement.Path));
                            else, name = yamada.source.LiteralEncoder.encode(placement.Path); end
                            separator = ", ";
                        end
                        raw = name + separator + encoded;
                        first = yamada.model.IndexedSettingEdit.insertedOffset(batch, raw);
                        location.SourceSpan = creationSpan;
                        location.PairSpan = yamada.model.SourceSpan(first, first + strlength(raw) - 1);
                        location.NameSpan = yamada.model.SourceSpan(first, first + strlength(name) - 1);
                        location.ValueSpan = yamada.model.SourceSpan(first + strlength(name + separator), first + strlength(raw) - 1);
                        location.StatementId = style.StatementId;
                        location.InitializationScopeId = style.InitializationScopeId;
                        constructorDelta(creationVisit) = constructorDelta(creationVisit) + 1;
                    end
                    setting = yamada.model.PropertySetting(placement.Path, value, location);
                    settings(end + 1) = yamada.model.IndexedSettingEdit.identify(document, setting, reserve); %#ok<AGROW>
                end
                bindings(end + 1) = struct("ComponentId", component.Id, "Settings", settings, ...
                    "FactoryArguments", {component.CreationArguments}); %#ok<AGROW>
            end
            [analysis, execution] = analysis.withLiteralPatches(batch, additions, anchors, removedStatements, constructorDelta, execution, addedOwners, ...
                struct("OldName", {}, "NewName", {}), repmat("assignment", 1, numel(additions)), addedCounts);
            state = source.withBatch(batch, restoredStateId, analysis);
            for ownerIndex = 1:numel(bindings)
                component = document.getComponent(bindings(ownerIndex).ComponentId);
                original = component.Settings; settings = bindings(ownerIndex).Settings;
                % Project execution order numerically, retaining constructor argument order separately.
                starts = arrayfun(@(item) item.SourceSpan.StartOffset, settings);
                % Implied call effects own no token and follow the call's owned values.
                values = arrayfun(@(item) yamada.model.IndexedSettingEdit.valueOrder(item), settings);
                [~, order] = sortrows([starts(:) values(:)], [1 2]); settings = settings(order);
                constructor = string({settings.Method}) == "nameValue";
                oldConstructor = original([original.FactoryArgumentIndex] > 0);
                factoryArguments = component.CreationArguments;
                if ~isempty(oldConstructor), factoryArguments = factoryArguments(1:min([oldConstructor.FactoryArgumentIndex]) - 2); end
                ordinal = 0;
                statements = zeros(1, numel(settings));
                for index = 1:numel(settings)
                    record = settings(index).toStruct();
                    statement = analysis.statementIndices(settings(index).SourceSpan);
                    if isscalar(statement), statements(index) = statement; end
                    visit = find(execution.Trace.Order == statement);
                    previous = find([original.Id] == settings(index).Id, 1);
                    if ~isempty(previous) && ~constructor(index) && isfield(execution, "SequenceMap")
                        record.Location.Sequence = execution.SequenceMap(original(previous).Sequence);
                        settings(index) = yamada.model.PropertySetting(record.Path, record.Value, record.Location);
                        continue
                    end
                    assert(isscalar(visit), "yamada:SourceLiteralTransaction:WiderProof", "A setting needs one owned execution visit.");
                    record.Location.IsCertain = execution.Trace.Certain(visit);
                    if constructor(index)
                        ordinal = ordinal + 1;
                        record.Location.Sequence = execution.Creation(visit) + ordinal;
                        isNew = ~any([original.Id] == settings(index).Id);
                        if settings(index).FactoryArgumentIndex > 0 || isNew
                            record.Location.FactoryArgumentIndex = numel(factoryArguments) + 2;
                            factoryArguments(end + 1:end + 2) = {record.Path, record.Value};
                        end
                    else
                        % Effects of one call follow the earlier events of that statement.
                        record.Location.Sequence = execution.Assignment(visit) + ...
                            nnz(statements(1:index - 1) == statement);
                    end
                    settings(index) = yamada.model.PropertySetting(record.Path, record.Value, record.Location);
                end
                [~, order] = sort([settings.Sequence]); settings = settings(order);
                bindings(ownerIndex).Settings = settings;
                bindings(ownerIndex).FactoryArguments = factoryArguments;
            end
        end
    end
    methods (Static, Access = private)
        function settings = identify(document, settings, reserve)
            % identify Reserve document identities for new settings only when the patch is being published.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                settings yamada.model.PropertySetting
                reserve (1, 1) logical
            end
            arguments (Output)
                settings yamada.model.PropertySetting
            end
            if reserve, settings = document.canonicalizeSettings(settings); end
        end

        function key = valueOrder(setting)
            % valueOrder Order a setting within its statement by its value token.
            %   An implied call effect has no token and follows the call's owned values.
            arguments (Input)
                setting (1, 1) yamada.model.PropertySetting
            end
            arguments (Output)
                key (1, 1) double
            end
            if isempty(setting.ValueSpan)
                key = setting.SourceSpan.EndOffset;
            else
                key = setting.ValueSpan.StartOffset;
            end
        end

        function offset = insertedOffset(batch, text)
            % insertedOffset Locate editor-emitted syntax within its own patch, never in the application body.
            arguments (Input)
                batch (1, 1) yamada.source.SourcePatchBatch
                text (1, 1) string
            end
            arguments (Output)
                offset (1, 1) double
            end
            matches = zeros(1, 0); shift = 0;
            for edit = batch.Edits
                local = strfind(edit.Text, text);
                matches = [matches edit.Start + shift + local - 1]; %#ok<AGROW>
                shift = shift + strlength(edit.Text) - (edit.End - edit.Start + 1);
            end
            assert(isscalar(matches), "yamada:SourceLiteralTransaction:WiderProof", "Generated syntax needs an unambiguous patch-local location.");
            offset = matches;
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
