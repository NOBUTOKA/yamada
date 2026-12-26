classdef SourceLocationUpdate
    % SourceLocationUpdate Prepare current ranges and source-value bindings for one live component.
    %   The document publishes these private candidates together with source text.
    %   This helper preserves component/property handles and never interprets user code.

    properties (SetAccess = private)
        % ComponentId - Stable owner whose existing occurrences were prepared.
        ComponentId string = ""
        % CanApply - Whether all owned ranges survived or were exactly replaced.
        CanApply logical = true
    end

    properties (Access = private)
        BeforeSpans struct = struct()
        AfterSpans struct = struct()
        BeforeMetadata struct = struct()
        AfterMetadata struct = struct()
        BeforeSettingValues yamada.model.PropertySetting = yamada.model.PropertySetting.empty
        CentralSettings logical = false
        BeforeProperties struct = struct([])
        AfterSettingValues yamada.model.PropertySetting = yamada.model.PropertySetting.empty
        Properties struct = struct("Path", {}, "SourceSpan", {}, "Metadata", {}, "ValueChanged", {})
    end

    methods
        function obj = SourceLocationUpdate(component, batch, literalChanges, execution, analysis, settingProjection)
            % SourceLocationUpdate Stage source positions and already validated literal replacements.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                batch (1, 1) yamada.source.SourcePatchBatch
                literalChanges struct = struct("SettingId", {}, "Value", {})
                execution struct = struct()
                analysis yamada.source.SourceAnalysis = yamada.source.SourceAnalysis.empty
                settingProjection (1, 1) struct = struct()
            end
            arguments (Output)
                obj (1, 1) yamada.model.SourceLocationUpdate
            end
            obj.ComponentId = component.Id;
            obj.BeforeSpans = component.SourceSpans;
            obj.BeforeMetadata = component.Metadata;
            obj.AfterMetadata = component.Metadata;
            obj.BeforeSettingValues = component.Settings;
            obj.BeforeProperties = yamada.model.SourceLocationUpdate.captureProperties(component);

            obj.AfterSettingValues = obj.BeforeSettingValues;
            obj.CentralSettings = isfield(settingProjection, "Before");
            groups = {component.SourceSpans};
            records = struct("Path", {}, "Value", {}, "Location", {});
            if obj.CentralSettings
                assert(isequaln(obj.BeforeSettingValues, settingProjection.Before));
                obj.AfterSettingValues = settingProjection.After;
            else
                records = component.settingSnapshot();
                for record = records, groups{end + 1} = record.Location; end %#ok<AGROW>
            end
            settingCount = numel(groups);
            for entry = component.Properties
                ranges = struct("SourceSpan", entry.SourceSpan);
                if isfield(entry.Metadata, "ValueSpan"), ranges.ValueSpan = entry.Metadata.ValueSpan; end
                groups{end + 1} = ranges; %#ok<AGROW>
            end
            [mapped, valid] = yamada.model.SourceLocationUpdate.mapGroups(groups, batch);
            obj.AfterSpans = mapped{1};
            obj.CanApply = obj.CanApply && valid;
            preparedVisits = zeros(1, settingCount);
            if isfield(execution, "RangeStarts")
                starts = zeros(1, settingCount);
                ends = starts;
                for index = 1:settingCount
                    if index == 1, span = mapped{index}.Creation; else, span = mapped{index}.SourceSpan; end
                    if isempty(span), continue, end
                    starts(index) = span.StartOffset;
                    ends(index) = span.EndOffset;
                end
                [found, positions] = ismember([starts(:) ends(:)], ...
                    [execution.RangeStarts(:) execution.RangeEnds(:)], "rows");
                preparedVisits(found) = execution.Visits(positions(found));
            end
            for index = 1:numel(records)
                record = records(index);
                location = mapped{index + 1};
                valid = obj.CanApply;
                obj.CanApply = obj.CanApply && valid;
                record.Location = location;
                if isfield(execution, "Trace") && isempty(location.SourceSpan)
                    obj.CanApply = false;
                elseif isfield(execution, "Trace") && valid
                    if isfield(execution, "SequenceMap") && record.Location.Sequence > 0
                        record.Location.Sequence = execution.SequenceMap(record.Location.Sequence);
                        visits = [];
                    elseif isfield(execution, "RangeStarts")
                        visits = preparedVisits(index + 1);
                        if visits == 0, visits = []; end
                    else
                        indices = analysis.statementIndices(location.SourceSpan);
                        visits = find(ismember(execution.Trace.Order, indices));
                    end
                    if isscalar(visits)
                        if record.Location.Method == "nameValue"
                            peers = records(1:index);
                            ordinal = nnz(arrayfun(@(item) item.Location.Method == "nameValue" && ...
                                item.Location.StatementId == record.Location.StatementId, peers));
                            record.Location.Sequence = execution.Creation(visits) + ordinal;
                        else
                            record.Location.Sequence = execution.Assignment(visits);
                        end
                    elseif ~isfield(execution, "SequenceMap")
                        obj.CanApply = false;
                    end
                end
                change = find([literalChanges.SettingId] == record.Location.Id, 1);
                if ~isempty(change), record.Value = literalChanges(change).Value; end
                projected = obj.AfterSettingValues(index).withProjectedLocation(record.Location);
                if ~isempty(change), projected = projected.withLiteral(record.Value); end
                obj.AfterSettingValues(index) = projected;
            end
            if isfield(execution, "Trace") && obj.CanApply
                if isfield(execution, "RangeStarts")
                    visits = preparedVisits(1);
                    if visits == 0, visits = []; end
                else
                    indices = analysis.statementIndices(obj.AfterSpans.Creation);
                    visits = find(ismember(execution.Trace.Order, indices));
                end
                if isscalar(visits)
                    obj.AfterMetadata.InitializationCreationSequence = execution.Creation(visits);
                    obj.AfterMetadata.InitializationCreationCertain = execution.Trace.Certain(visits);
                else
                    obj.CanApply = false;
                end
            end
            if ~isempty(literalChanges)
                ids = string({obj.AfterSettingValues.Id});
                assert(all(ismember(string({literalChanges.SettingId}), ids)), ...
                    "yamada:SourceLocationUpdate:UnknownSetting", "Literal changes must target an existing owned occurrence.");
            end
            propertyIndex = settingCount;
            for entry = component.Properties
                propertyIndex = propertyIndex + 1;
                ranges = mapped{propertyIndex};
                span = ranges.SourceSpan;
                metadata = entry.Metadata;
                if isfield(ranges, "ValueSpan"), metadata.ValueSpan = ranges.ValueSpan; end
                valueChanged = isfield(metadata, "SourceSettingId") && ...
                    any(string({literalChanges.SettingId}) == string(metadata.SourceSettingId));
                obj.Properties(end + 1) = struct("Path", entry.Path, "SourceSpan", span, ...
                    "Metadata", metadata, "ValueChanged", valueChanged);
            end
        end

        function assertApplicable(obj)
            % assertApplicable Require that the prepared positions can be applied without rebinding syntax.
            %   A caller that applies the update right after preparing it
            %   from the same component, with nothing written in between,
            %   needs only this check: the component still reads as the
            %   update was prepared from.
            arguments (Input)
                obj (1, 1) yamada.model.SourceLocationUpdate
            end
            assert(obj.CanApply, "yamada:SourceLocationUpdate:NeedsRescan", "Changed token ownership requires syntax rebinding.");
        end

        function assertCurrent(obj, component)
            % assertCurrent Validate every component input before any transaction member is published.
            %   A caller that cannot show that nothing was written to the
            %   component since preparation compares every input the update
            %   was prepared from.
            arguments (Input)
                obj (1, 1) yamada.model.SourceLocationUpdate
                component (1, 1) yamada.model.ComponentRecord
            end
            assert(obj.CanApply, "yamada:SourceLocationUpdate:NeedsRescan", "Changed token ownership requires syntax rebinding.");
            assert(component.Id == obj.ComponentId && isequaln(component.SourceSpans, obj.BeforeSpans) && ...
                isequaln(component.Metadata, obj.BeforeMetadata) && ...
                isequaln(component.Settings, obj.BeforeSettingValues) && ...
                isequaln(yamada.model.SourceLocationUpdate.captureProperties(component), obj.BeforeProperties), ...
                "yamada:SourceLocationUpdate:StaleComponent", "The component changed after preparing its location update.");
        end
    end

    methods (Access = {?yamada.model.SourceLiteralTransaction, ?yamada.model.SourceLiteralBatchTransaction, ?yamada.model.DocumentModel, ?matlab.unittest.TestCase})
        function applyToCandidate(obj, component)
            % applyToCandidate Project prepared positions into an independent candidate without its live central-store publication.
            arguments (Input)
                obj (1, 1) yamada.model.SourceLocationUpdate
                component (1, 1) yamada.model.ComponentRecord
            end
            obj.applyValidated(component);
            if obj.CentralSettings, component.applyProjectedSettings(obj.AfterSettingValues); end
        end

        function applyValidated(obj, component)
            % applyValidated Publish a member after the transaction validated every owner without yielding.
            arguments (Input)
                obj (1, 1) yamada.model.SourceLocationUpdate
                component (1, 1) yamada.model.ComponentRecord
            end
            if ~isequaln(component.SourceSpans, obj.AfterSpans), component.SourceSpans = obj.AfterSpans; end
            if ~isequaln(component.Metadata, obj.AfterMetadata), component.Metadata = obj.AfterMetadata; end
            if ~obj.CentralSettings && ~isequaln(obj.BeforeSettingValues, obj.AfterSettingValues)
                component.applyProjectedSettings(obj.AfterSettingValues);
            end
            for projected = obj.Properties
                entry = component.getProperty(projected.Path);
                if ~projected.ValueChanged && isequaln(entry.SourceSpan, projected.SourceSpan) && ...
                        isequaln(entry.Metadata, projected.Metadata), continue, end
                if ~isequaln(entry.SourceSpan, projected.SourceSpan), entry.SourceSpan = projected.SourceSpan; end
                if ~isequaln(entry.Metadata, projected.Metadata), entry.Metadata = projected.Metadata; end
                if projected.ValueChanged && isfield(projected.Metadata, "SourceSettingId")
                    settings = component.getSettings(projected.Path);
                    match = find(string({settings.Id}) == string(projected.Metadata.SourceSettingId), 1);
                    if ~isempty(match), entry.applySourceSetting(settings(match)); end
                end
            end
        end
    end

    methods (Access = ?yamada.model.EvaluationContext)
        function record = projectInputs(obj, record)
            % projectInputs Carry prepared source locations into a previously independent component snapshot.
            arguments (Input)
                obj (1, 1) yamada.model.SourceLocationUpdate
                record (1, 1) struct
            end
            arguments (Output)
                record (1, 1) struct
            end
            assert(obj.CanApply && record.Id == obj.ComponentId && ~any([obj.Properties.ValueChanged]));
            record.SourceSpans = obj.AfterSpans;
            record.Metadata = obj.AfterMetadata;
            settings = struct("Path", {}, "Value", {}, "Location", {});
            for setting = obj.AfterSettingValues, settings(end + 1) = setting.toStruct(); end %#ok<AGROW>
            record.Settings = settings;
            for projected = obj.Properties
                index = find(string({record.Properties.Path}) == projected.Path, 1);
                assert(~isempty(index));
                record.Properties(index).SourceSpan = projected.SourceSpan;
                record.Properties(index).Metadata = projected.Metadata;
            end
        end
    end

    methods (Static)
        function annotations = annotations(document, batch, analysis, trace)
            % annotations Carry the source classification and validation findings to an edited source.
            %   The struct holds the source part (Source) and the validation
            %   findings (Validation). Validation findings move to their
            %   edited positions. Load and presentation findings are not
            %   source positions and stay where they are.
            %
            %   Source holds what yamada.source.SourceClassifier.reclassify
            %   needs once the document holds the edited records: Mapping,
            %   the edited statement each statement before the batch maps
            %   to, and the edited Analysis and initialization Trace. Every
            %   statement is classified again, so no finding before the batch
            %   survives on its own. Source also records the grounds that
            %   yamada.model.DocumentModel checks before it publishes the
            %   classification: Statements, the state
            %   of each statement before the batch; Previous, the findings
            %   before the batch; FindingStatements, the statement each of
            %   them starts; and Before and Batch, the analysis and the batch
            %   the states were decided from.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                batch (1, 1) yamada.source.SourcePatchBatch
                analysis (1, 1) yamada.source.SourceAnalysis
                trace (1, 1) struct
            end
            arguments (Output)
                annotations (1, 1) struct
            end
            source = yamada.model.SourceLocationUpdate.carrySource(document, batch, analysis, trace);
            validation = yamada.model.SourceLocationUpdate.relocateDiagnostics(document.ValidationDiagnostics, batch);
            annotations = struct("Source", source, "Validation", validation);
        end

        function source = carrySource(document, batch, analysis, trace)
            % carrySource Record what the batch tells of each statement and finding before it.
            %   The batch maps a statement before it to an edited statement
            %   by position and text:
            %
            %   unchanged - it maps to exactly one edited statement with the
            %               same text.
            %   changed   - it maps to one edited statement whose text
            %               differs.
            %   unmapped  - it maps to no edited statement. What became of
            %               it is decided only once the edit published its
            %               records (resolveStatements): an edit that moves
            %               a statement removes it and inserts it again, so
            %               the batch alone cannot tell a move from a
            %               deletion.
            %
            %   Every statement of the edited source is classified again, so
            %   classification decides every finding. A statement that maps
            %   or moved to an edited statement passes its occurrence
            %   identity on (keptOccurrences), so the findings
            %   classification derives for it keep their keys.
            %
            %   Statements has one element per statement before the batch,
            %   with its State, the Owner key (statementOwners) of the record
            %   or setting that owned it when its source was published, and
            %   Covered, whether an
            %   edit that inserts no text covers its whole range.
            %   FindingStatements has one element per finding before the
            %   batch, in its order: the statement it starts, 0 for none. A
            %   finding drops when that statement is deleted
            %   (resolveStatements); classification replaces every other one.
            %   Mapping holds,
            %   for each statement before the batch, the edited statement it
            %   maps to, 0 for none.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                batch (1, 1) yamada.source.SourcePatchBatch
                analysis (1, 1) yamada.source.SourceAnalysis
                trace (1, 1) struct
            end
            arguments (Output)
                source (1, 1) struct
            end

            % Classification reads the path reports a parse of the edited text makes.
            trace.Diagnostics = yamada.source.SourceClassifier.parsedPathDiagnostics(analysis.Statements, trace.Diagnostics);

            % Join the statements before and after the batch by position and text.
            before = document.sourceAnalysis();
            mapping = yamada.source.EditorSourceProjection.statementMap(before, analysis, batch);
            unchanged = false(size(mapping));
            for index = find(mapping > 0)
                unchanged(index) = before.Statements(index).Text == analysis.Statements(mapping(index)).Text;
            end
            covered = false(size(mapping));
            for index = find(mapping == 0)
                span = before.Statements(index).Span;
                covered(index) = any(arrayfun(@(edit) strlength(edit.Text) == 0 && ...
                    edit.Start <= span.StartOffset && edit.End >= span.EndOffset, batch.Edits));
            end
            states = repmat("unmapped", size(mapping));
            states(mapping > 0 & unchanged) = "unchanged";
            states(mapping > 0 & ~unchanged) = "changed";
            % An edit may change the records before this call, so the owners are those of the publication.
            owners = document.publishedOwners(before);
            statements = struct("State", num2cell(states), "Owner", num2cell(owners), "Covered", num2cell(covered), ...
                "MovedTo", num2cell(zeros(size(states))));

            % Each finding names the statement it starts, once and in its order; its statement's state decides it.
            spans = [before.Statements.Span];
            starts = [spans.StartOffset];
            old = document.SourceFindings;
            findingStatements = zeros(1, numel(old));
            for position = 1:numel(old)
                finding = old(position);
                start = yamada.model.SourceLocationUpdate.findingStart(finding);
                index = zeros(1, 0);
                if ~isempty(start), index = find(starts == start, 1); end
                if isempty(index), continue, end
                findingStatements(position) = index;
            end
            source = struct("Analysis", analysis, "Trace", trace, ...
                "Statements", statements, "FindingStatements", findingStatements, "Previous", old, ...
                "Before", before, "Batch", batch, "Mapping", reshape(mapping, 1, []));
        end

        function carried = resolveStatements(carried, document)
            % resolveStatements Decide what became of each unmapped statement from the records the edit published.
            %   DOCUMENT holds the edited records. An unmapped statement is
            %
            %   moved     - its owner (statementOwners) owns an edited
            %               statement, MovedTo.
            %   deleted   - it had an owner, an edit that inserts no text
            %               covers it, and the owner neither owns an edited
            %               statement nor exists any longer.
            %   unmatched - otherwise: nothing proves it moved or deleted.
            %
            %   A finding of a deleted statement drops; classification of
            %   the edited source replaces every other one, a moved
            %   statement's included. This is the only place that decides
            %   the states: the edited owners it reads are kept in
            %   EditedOwners, one per edited statement, for the publication
            %   of the edited source.
            arguments (Input)
                carried (1, 1) struct
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                carried (1, 1) struct
            end
            edited = yamada.model.SourceLocationUpdate.statementOwners(document, carried.Analysis.Statements);
            for index = find(string({carried.Statements.State}) == "unmapped")
                statement = carried.Statements(index);
                target = find(edited == statement.Owner & statement.Owner ~= "", 1);
                if ~isempty(target)
                    carried.Statements(index).State = "moved";
                    carried.Statements(index).MovedTo = target;
                elseif statement.Owner ~= "" && statement.Covered && ...
                        ~yamada.model.SourceLocationUpdate.ownerExists(document, statement.Owner)
                    carried.Statements(index).State = "deleted";
                else
                    carried.Statements(index).State = "unmatched";
                end
            end
            carried.EditedOwners = edited;
        end

        function kept = keptOccurrences(carried, previous)
            % keptOccurrences Return the occurrence identity each edited statement keeps, or "" for a new statement.
            %   CARRIED holds the states resolveStatements settled, and
            %   PREVIOUS the classification record of the source before the
            %   edit, or an empty struct array. Every statement that maps or
            %   moved to an edited statement passes its identity on, whether
            %   or not it had findings.
            arguments (Input)
                carried (1, 1) struct
                previous struct
            end
            arguments (Output)
                kept (1, :) string
            end
            kept = strings(1, numel(carried.Analysis.Statements));
            if isempty(previous), return, end
            targets = reshape(carried.Mapping, 1, []);
            moved = [carried.Statements.MovedTo];
            % A statement the batch mapped already gave its identity to that edited statement.
            moved(ismember(moved, targets)) = 0;
            targets(targets == 0) = moved(targets == 0);
            kept(targets(targets > 0)) = previous.Occurrences(targets > 0);
        end

        function owners = statementOwners(document, statements)
            % statementOwners Name the record or setting DOCUMENT binds to each of STATEMENTS.
            %   A statement that creates a record is owned by "component:"
            %   and the record's Id; one a setting spans exactly by
            %   "setting:" and the setting's Id; any other by "". Identities
            %   outlive the statements, so an owner names the same statement
            %   before and after an edit that moves it.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                statements omal.SourceStatement
            end
            arguments (Output)
                owners (1, :) string
            end
            owners = strings(1, numel(statements));
            if isempty(statements), return, end
            spans = [statements.Span];
            bounds = [reshape([spans.StartOffset], [], 1) reshape([spans.EndOffset], [], 1)];
            components = reshape(document.Components, 1, []);
            if isempty(components), return, end

            % Settings first, so a creation owns its statement over the settings written in it.
            groups = arrayfun(@(component) reshape(component.Settings, 1, []), components, "UniformOutput", false);
            settings = [groups{:}];
            if ~isempty(settings)
                settings = settings(~arrayfun(@(setting) isempty(setting.SourceSpan), settings));
            end
            if ~isempty(settings)
                settingSpans = [settings.SourceSpan];
                [found, index] = ismember([reshape([settingSpans.StartOffset], [], 1) ...
                    reshape([settingSpans.EndOffset], [], 1)], bounds, "rows");
                owners(index(found)) = "setting:" + string([settings(found).Id]);
            end
            creations = arrayfun(@(component) component.SourceSpans.Creation, components, "UniformOutput", false);
            created = ~cellfun(@isempty, creations);
            if any(created)
                creationStarts = cellfun(@(span) span.StartOffset, creations(created));
                [found, index] = ismember(creationStarts, bounds(:, 1));
                ids = string({components(created).Id});
                owners(index(found)) = "component:" + ids(found);
            end
        end

        function exists = ownerExists(document, owner)
            % ownerExists Test whether the record or setting an owner key names is still in DOCUMENT.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                owner (1, 1) string
            end
            arguments (Output)
                exists (1, 1) logical
            end
            id = extractAfter(owner, ":");
            if startsWith(owner, "component:")
                exists = ~isempty(document.getComponent(id));
                return
            end
            exists = false;
            for component = reshape(document.Components, 1, [])
                settings = component.Settings;
                if ~isempty(settings) && any(string([settings.Id]) == id), exists = true; return, end
            end
        end

        function start = findingStart(finding)
            % findingStart Return where the statement of a finding starts, from its region or else its diagnostic.
            arguments (Input)
                finding (1, 1) yamada.model.SourceFinding
            end
            arguments (Output)
                start double
            end
            start = zeros(1, 0);
            if ~isempty(finding.Region)
                start = finding.Region.Span.StartOffset;
            elseif ~isempty(finding.Diagnostic) && ~isempty(finding.Diagnostic.SourceSpan)
                start = finding.Diagnostic.SourceSpan.StartOffset;
            end
        end

        function diagnostics = relocateDiagnostics(previousDiagnostics, batch)
            % relocateDiagnostics Retain immutable diagnostic positions across a proven literal patch.
            arguments (Input)
                previousDiagnostics yamada.model.Diagnostic
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
            end
            diagnostics = yamada.model.Diagnostic.empty;
            for previous = previousDiagnostics
                [span, valid] = batch.mapSpan(previous.SourceSpan);
                % Component availability warnings are rebuilt by scoped model validation.
                if ~valid && previous.Code == "source-release-component", continue, end
                if ~valid && any(arrayfun(@(edit) strlength(edit.Text) == 0 && edit.Start <= previous.SourceSpan.StartOffset && ...
                        edit.End >= previous.SourceSpan.EndOffset, batch.Edits)), continue, end
                assert(valid, "yamada:SourceLiteralTransaction:WiderProof", "Diagnostic ownership changed.");
                diagnostics(end + 1) = previous.relocated(previous.ComponentId, span); %#ok<AGROW>
            end
        end

        function records = relocateSettings(records, batch)
            % relocateSettings Rebase history-owned setting locations without changing occurrence identities.
            arguments (Input)
                records struct
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                records struct
            end
            for index = 1:numel(records)
                [location, valid] = yamada.model.SourceLocationUpdate.mapRanges(records(index).Location, batch);
                assert(valid, "yamada:SourceLocationUpdate:NeedsRescan", "History source locations cannot be rebased.");
                records(index).Location = location;
            end
        end
    end

    methods (Static, Access = private)
        function records = captureProperties(component)
            % captureProperties Capture private value inputs for stale-candidate checks without cloning handles.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                records struct
            end
            records = struct([]);
            for entry = component.Properties
                record = entry.toStruct();
                if isempty(records), records = record; else, records(end + 1) = record; end %#ok<AGROW>
            end
        end

        function [groups, valid] = mapGroups(groups, batch)
            % mapGroups Transform only direct range fields together, excluding literal data and identities.
            arguments (Input)
                groups cell
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                groups cell
                valid (1, 1) logical
            end
            spans = {};
            owners = zeros(1, 0);
            names = strings(1, 0);
            for index = 1:numel(groups)
                fields = reshape(string(fieldnames(groups{index})), 1, []);
                for field = fields
                    if ~isa(groups{index}.(field), "omal.SourceSpan"), continue, end
                    spans{end + 1} = groups{index}.(field); %#ok<AGROW>
                    owners(end + 1) = index; %#ok<AGROW>
                    names(end + 1) = field; %#ok<AGROW>
                end
            end
            [spans, flags] = batch.mapSpanCells(spans);
            valid = all(flags);
            for index = 1:numel(spans)
                groups{owners(index)}.(names(index)) = spans{index};
            end
        end

        function [value, valid] = mapRanges(value, batch)
            % mapRanges Transform named range records without walking literal payloads.
            arguments (Input)
                value (1, 1) struct
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                value (1, 1) struct
                valid (1, 1) logical
            end
            [groups, valid] = yamada.model.SourceLocationUpdate.mapGroups({value}, batch);
            value = groups{1};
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
