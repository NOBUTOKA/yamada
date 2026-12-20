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

        function assertCurrent(obj, component)
            % assertCurrent Validate every component input before any transaction member is published.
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
        function annotations = annotations(document, batch, analysis, trace, scope)
            % annotations Carry the source classification and validation findings to an edited source.
            %   The struct holds the source part (Source) and the validation
            %   findings (Validation). Validation findings move to their
            %   edited positions. Load and presentation findings are not
            %   source positions and stay where they are.
            %
            %   Source holds what yamada.source.SourceClassifier.reclassify
            %   needs once the document holds the edited records: Findings,
            %   the findings of the statements the batch leaves unchanged,
            %   moved to the edited source; Changed, the edited statements
            %   the batch adds or whose text it changes; Identities, the
            %   occurrence identity each changed statement had; and the
            %   edited Analysis and initialization Trace, and the Scope.
            %   Findings of a statement the batch deletes or changes leave
            %   here, because only classification decides what the edited
            %   statement produces. Source also records the grounds that
            %   yamada.model.DocumentModel checks before it publishes the
            %   classification: Statements, the state of each statement
            %   before the batch; Decisions, what became of each finding
            %   before the batch; Previous, those findings; and Before and
            %   Batch, the analysis and the batch the decisions were made
            %   from.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                batch (1, 1) yamada.source.SourcePatchBatch
                analysis (1, 1) yamada.source.SourceAnalysis
                trace (1, 1) struct
                scope (1, 1) string {mustBeMember(scope, ["local", "full"])} = "full"
            end
            arguments (Output)
                annotations (1, 1) struct
            end
            source = yamada.model.SourceLocationUpdate.carrySource(document, batch, analysis, trace, scope);
            validation = yamada.model.SourceLocationUpdate.relocateDiagnostics(document.ValidationDiagnostics, batch);
            annotations = struct("Source", source, "Validation", validation);
        end

        function source = carrySource(document, batch, analysis, trace, scope)
            % carrySource Keep the findings of unchanged statements and name the statements to classify again.
            %   Each statement before the batch is in one of three states:
            %
            %   unchanged - the batch maps it to exactly one edited statement
            %               with the same text. Its findings move whole,
            %               diagnostic and region together, and keep their keys.
            %   changed   - the batch maps it to one edited statement whose
            %               text differs. Its findings leave, and the edited
            %               statement is classified again under the same
            %               occurrence identity.
            %   deleted   - an edit that inserts no text covers its whole
            %               range. Its findings leave.
            %
            %   A statement that the batch maps to no edited statement without
            %   such a deletion is unmatched: nothing proves what became of it.
            %   Neither is a finding proven that cannot move whole. Either
            %   widens a local scope to "full", which classifies every
            %   statement again, so no unproven finding is kept or dropped on
            %   its own. A deleted or changed statement also widens it unless
            %   its old text is a direct property assignment, since removing or
            %   changing any other statement can change how the statements
            %   after it are classified.
            %
            %   Statements has one element per statement before the batch,
            %   with its State ("unchanged", "changed", "deleted", or
            %   "unmatched") and Assignment, whether its old text is a
            %   direct assignment to a property other than CurrentAxes.
            %   Decisions has one element per finding before the batch, in
            %   its order, with the Statement it starts (0 for none), Result,
            %   the position in Findings of what it moved to (0 unless it
            %   moved), and its Decision:
            %
            %   move       - it moved whole to the edited source and is kept.
            %   replace    - classification derives what replaces it: it
            %                belongs to a changed statement, or lies outside
            %                any statement under a whole classification.
            %   drop       - its statement was deleted.
            %   unresolved - nothing proves what became of it; only a
            %                whole classification may decide it.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                batch (1, 1) yamada.source.SourcePatchBatch
                analysis (1, 1) yamada.source.SourceAnalysis
                trace (1, 1) struct
                scope (1, 1) string
            end
            arguments (Output)
                source (1, 1) struct
            end

            % Join the statements before and after the batch by position and text.
            before = document.sourceAnalysis();
            mapping = yamada.source.EditorSourceProjection.statementMap(before, analysis, batch);
            unchanged = false(size(mapping));
            for index = find(mapping > 0)
                unchanged(index) = before.Statements(index).Text == analysis.Statements(mapping(index)).Text;
            end
            changed = setdiff(1:numel(analysis.Statements), mapping(unchanged));
            deleted = false(size(mapping));
            for index = find(mapping == 0)
                span = before.Statements(index).Span;
                deleted(index) = any(arrayfun(@(edit) strlength(edit.Text) == 0 && ...
                    edit.Start <= span.StartOffset && edit.End >= span.EndOffset, batch.Edits));
            end

            % Record each old statement's state and whether its old meaning is a direct assignment alone.
            states = repmat("unmatched", size(mapping));
            states(mapping > 0 & unchanged) = "unchanged";
            states(mapping > 0 & ~unchanged) = "changed";
            states(deleted) = "deleted";
            assignments = false(size(mapping));
            for index = find(states ~= "unchanged")
                assignment = yamada.source.SourceClassifier.assignmentMatch(before.Statements(index).Text);
                assignments(index) = ~isempty(assignment) && assignment.Path ~= "CurrentAxes";
            end
            statements = struct("State", num2cell(states), "Assignment", num2cell(assignments));

            % An unmatched statement, or a deleted or changed one whose old meaning other statements may read,
            % needs a whole classification. The changed statements' new text is checked when they are classified.
            if scope == "local" && (any(states == "unmatched") || ~all(assignments(states ~= "unchanged")))
                scope = "full";
            end

            % Findings of unchanged statements move; a changed statement passes on only its identity.
            spans = [before.Statements.Span];
            starts = [spans.StartOffset];
            findings = yamada.model.SourceFinding.empty(1, 0);
            identities = struct("Index", {}, "Occurrence", {});
            old = document.SourceFindings;
            decisions = struct("Statement", num2cell(zeros(1, numel(old))), "Result", 0, "Decision", "");
            for position = 1:numel(old)
                finding = old(position);
                start = yamada.model.SourceLocationUpdate.findingStart(finding);
                index = zeros(1, 0);
                if ~isempty(start), index = find(starts == start, 1); end
                if ~isempty(index)
                    decisions(position).Statement = index;
                    switch states(index)
                        case "deleted"
                            decisions(position).Decision = "drop";
                            continue
                        case "unmatched"
                            % The scope already widened, so the whole classification decides it.
                            decisions(position).Decision = "unresolved";
                            continue
                        case "changed"
                            % The edited statement is classified again under the identity these findings had.
                            decisions(position).Decision = "replace";
                            if finding.Occurrence ~= "" && ~any([identities.Index] == mapping(index))
                                identities(end + 1) = struct("Index", mapping(index), "Occurrence", finding.Occurrence); %#ok<AGROW>
                            end
                            continue
                    end
                end
                % A whole classification derives findings outside any statement again.
                if isempty(index) && scope == "full"
                    decisions(position).Decision = "replace";
                    continue
                end
                [moved, valid] = yamada.model.SourceLocationUpdate.moveWhole(finding, batch);
                if ~valid
                    % The finding's statement is unproven, so only a whole classification may decide it.
                    decisions(position).Decision = "unresolved";
                    scope = "full";
                    continue
                end
                decisions(position).Decision = "move";
                findings(end + 1) = moved; %#ok<AGROW>
                decisions(position).Result = numel(findings);
            end
            source = struct("Findings", findings, "Changed", reshape(changed, 1, []), ...
                "Identities", identities, "Analysis", analysis, "Trace", trace, "Scope", scope, ...
                "Statements", statements, "Decisions", decisions, "Previous", old, ...
                "Before", before, "Batch", batch);
        end

        function [finding, valid] = moveWhole(finding, batch)
            % moveWhole Move both outputs of a finding whose statement the batch leaves unchanged.
            %   VALID is false when the batch maps either output to no
            %   range; the finding is then returned as it was.
            arguments (Input)
                finding (1, 1) yamada.model.SourceFinding
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                finding (1, 1) yamada.model.SourceFinding
                valid (1, 1) logical
            end
            diagnostic = finding.Diagnostic;
            region = finding.Region;
            valid = true;
            if ~isempty(diagnostic) && ~isempty(diagnostic.SourceSpan)
                [span, valid] = batch.mapSpan(diagnostic.SourceSpan);
                if ~valid, return, end
                diagnostic = diagnostic.relocated(diagnostic.ComponentId, span);
            end
            if ~isempty(region)
                [span, valid] = batch.mapSpan(region.Span);
                if ~valid, return, end
                region = yamada.model.UnknownSourceRegion(region.Text, span, region.Reason);
            end
            finding = finding.withOutputs(diagnostic, region);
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
