classdef SourceSettingRebinder
    % SourceSettingRebinder Read one component's settings from current lexical statements.
    %   read builds the settings exactly as the parser does, through the
    %   shared rules of yamada.source.VisitSettings. identify then carries the
    %   identities of the occurrences recorded before, one for one, and adds
    %   and drops no setting.

    methods (Static)
        function [settings, creationSequence, factoryArguments, sequences] = rebind(document, component, state, batch, baseline)
            % rebind Recover actual current setting order and preserve surviving occurrence identities.
            %   BASELINE is the analysis BATCH edits; it defaults to the
            %   document's published analysis.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                state (1, 1) yamada.model.CurrentSourceState
                batch (1, 1) yamada.source.SourcePatchBatch
                baseline (1, 1) yamada.source.SourceAnalysis = document.sourceAnalysis()
            end
            arguments (Output)
                settings yamada.model.PropertySetting
                creationSequence (1, 1) double
                factoryArguments cell
                sequences (1, 1) struct
            end
            assert(state.Text == batch.AfterText);
            analysis = state.Analysis;
            offsets = zeros(1, 0);
            for record = document.Components
                span = record.SourceSpans.Creation;
                if isempty(span), continue, end
                [current, valid] = batch.mapSpan(span);
                assert(valid, "yamada:SourceSettingRebinder:NeedsModelParse", "Factory ownership changed.");
                offsets(end + 1) = current.StartOffset; %#ok<AGROW>
            end
            projectedTrace = analysis.inheritInitialization(baseline, batch, offsets, component.Name);
            sequences = yamada.model.SourceSettingRebinder.executionSequences(document, state, batch);
            sequences.ProjectedInitialization = projectedTrace;
            [creation, valid] = batch.mapSpan(component.SourceSpans.Creation);
            assert(valid, "yamada:SourceSettingRebinder:NeedsModelParse", "Factory ownership changed.");
            current = yamada.model.SourceSettingRebinder.read(document, component, analysis, sequences, state.StateId, creation, ...
                yamada.model.SourceSettingRebinder.implicitCalls(component.Settings, batch));
            creationSequence = current.CreationSequence;
            factoryArguments = current.FactoryArguments;
            settings = document.canonicalizeSettings( ...
                yamada.model.SourceSettingRebinder.identify(current.Settings, component.Settings, batch));
        end

        function result = read(document, component, analysis, sequences, snapshotId, creation, implicit)
            % read Build the settings of one component as a parse of the analyzed source builds them.
            %   Every visit that names the component is read in execution
            %   order: each visit of the statement at CREATION sets the
            %   factory arguments, an assignment writes only after the first
            %   of them, and a reviewed axes call writes under the parser's
            %   rule. IMPLICIT holds the spans of the calls without an
            %   explicit target that the current axes give to this component.
            %   SEQUENCES are the execution sequences of the analyzed source.
            %   The settings have no recorded identity yet.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                analysis (1, 1) yamada.source.SourceAnalysis
                sequences (1, 1) struct
                snapshotId (1, 1) string
                creation (1, 1) omal.SourceSpan
                implicit omal.SourceSpan
            end
            arguments (Output)
                result (1, 1) struct
            end
            % Read the creation statement once; every visit of it places the same arguments.
            registry = yamada.model.ComponentRegistry.current();
            trace = sequences.Trace;
            creationIndex = analysis.statementIndices(creation);
            assert(isscalar(creationIndex), "yamada:SourceSettingRebinder:NeedsModelParse", "Factory ownership is not unique.");
            creations = find(trace.Order == creationIndex);
            assert(~isempty(creations), "yamada:SourceSettingRebinder:NeedsModelParse", "The initialization does not run the factory.");
            definition = registry.sourceDefinition(component);
            [factory, parentName, factoryArguments, supported] = yamada.source.VisitSettings.factory( ...
                analysis.Statements(creationIndex), definition, snapshotId);
            assert(supported, "yamada:SourceSettingRebinder:NeedsModelParse", "Factory syntax requires a wider proof.");
            available = ~component.isReleaseUnavailable();
            certain = isscalar(creations) && trace.Certain(creations(end));

            % Only assignments on the direct-parent property surface are editable.
            surface = yamada.model.PropertyDefinition.empty;
            if available
                parentFactory = "";
                parent = document.getComponent(component.ParentId);
                if ~isempty(parent), parentFactory = parent.Factory; end
                surface = registry.getEffectiveProperties(component.Factory, parentFactory, component.CreationArguments);
            end

            % Resolve the statements that may configure this component; the first creation precedes every write.
            inferred = zeros(1, numel(implicit));
            for index = 1:numel(implicit)
                statement = analysis.statementIndices(implicit(index));
                assert(isscalar(statement), "yamada:SourceSettingRebinder:NeedsModelParse", "Axes call statement changed.");
                inferred(index) = statement;
            end
            blocked = string({analysis.Layout.Methods.Name});
            named = analysis.Facts.ComponentName(trace.Order) == component.Name;
            visits = find((named | ismember(trace.Order, [creationIndex inferred])) & 1:numel(trace.Order) >= creations(1));

            % Read each visit through the rules the parser uses.
            groups = cell(1, numel(visits));
            for position = 1:numel(visits)
                visit = visits(position); index = trace.Order(visit);
                statement = analysis.Statements(index);
                if index == creationIndex
                    groups{position} = yamada.source.VisitSettings.creation(factory, available, ...
                        yamada.source.VisitSettings.visit(index, analysis.Layout, snapshotId, sequences.Creation(visit), certain));
                    continue
                end
                place = yamada.source.VisitSettings.visit(index, analysis.Layout, snapshotId, ...
                    sequences.Assignment(visit), trace.Certain(visit));
                [target, path] = yamada.source.ComponentReference.propertyTargetText(statement.Text);
                if target == component.Name
                    written = yamada.source.VisitSettings.assignment(statement, definition, place);
                    if ~yamada.source.SourceClassifier.editableOnSurface(component, surface, path)
                        written = yamada.source.VisitSettings.readOnly(written);
                    end
                else
                    isImplicit = any(inferred == index);
                    call = yamada.source.AxesSettingPlacement.recognizeCall(statement, blocked);
                    single = trace.Certain(visit) && nnz(trace.Order == index) == 1;
                    if ~isImplicit && call.Target ~= component.Name || ...
                            ~yamada.source.VisitSettings.bindsCall(call, true, single), continue, end
                    effects = yamada.source.AxesSettingPlacement.callEffects(call, component.Factory, isImplicit);
                    written = yamada.source.VisitSettings.effects(statement, effects, isImplicit, place);
                end
                % The projected execution must have reserved exactly the events this visit writes.
                assert(isempty(written) || sequences.Assignment(visit) > 0 && sequences.Counts(visit) == numel(written), ...
                    "yamada:SourceSettingRebinder:NeedsModelParse", "The execution order does not count the settings of a statement.");
                groups{position} = written;
            end
            settings = [yamada.model.PropertySetting.empty groups{:}];
            result = struct("Settings", settings, "ParentName", parentName, "FactoryArguments", {factoryArguments}, ...
                "CreationSequence", sequences.Creation(creations(end)), "CreationCertain", certain);
        end

        function spans = implicitCalls(settings, batch)
            % implicitCalls Return where BATCH carries the calls that gave SETTINGS to their inferred target.
            arguments (Input)
                settings yamada.model.PropertySetting
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                spans omal.SourceSpan
            end
            spans = omal.SourceSpan.empty;
            for setting = settings(string({settings.Syntax}) == "implicitCall")
                [span, valid] = batch.mapSpan(setting.SourceSpan);
                assert(valid, "yamada:SourceSettingRebinder:NeedsModelParse", "Axes call ownership changed.");
                if ~any(arrayfun(@(known) isequal(known, span), spans)), spans(end + 1) = span; end %#ok<AGROW>
            end
        end

        function [settings, complete] = identify(settings, previous, carrier)
            % identify Give settings the identities of the recorded occurrences they read, one for one.
            %   CARRIER carries the spans of PREVIOUS to the current source.
            %   A setting takes the occurrence of its path and method at the
            %   same statement, told apart by the value range when the
            %   statement sets the path more than once. Occurrences with equal
            %   ranges, as every run of one statement has, pair in execution
            %   order. Settings whose statement cannot be carried pair in
            %   order as well. COMPLETE tells whether every setting took the
            %   occurrence at its own statement and no occurrence is left.
            arguments (Input)
                settings yamada.model.PropertySetting
                previous yamada.model.PropertySetting
                carrier (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                settings yamada.model.PropertySetting
                complete (1, 1) logical
            end
            % Carry the statement and value ranges of every recorded occurrence.
            count = numel(previous);
            statements = cell(1, count); values = cell(1, count);
            carried = false(1, count); valued = false(1, count);
            for index = 1:count
                if isempty(previous(index).SourceSpan), continue, end
                [statements{index}, carried(index)] = carrier.mapSpan(previous(index).SourceSpan);
                [values{index}, valued(index)] = carrier.mapSpan(previous(index).ValueSpan);
            end
            paths = string({previous.Path}); methods = string({previous.Method});

            % Exact value ranges are taken before any occurrence pairs by order alone.
            taken = false(1, count); pairs = zeros(1, numel(settings));
            for exact = [true false]
                for index = find(pairs == 0)
                    setting = settings(index);
                    for candidate = find(~taken & carried & paths == setting.Path & methods == setting.Method)
                        if ~isequal(statements{candidate}, setting.SourceSpan), continue, end
                        if exact && ~(valued(candidate) && yamada.model.SourceSettingRebinder.sameSpan( ...
                                values{candidate}, setting.ValueSpan)), continue, end
                        pairs(index) = candidate; taken(candidate) = true;
                        break
                    end
                end
            end
            complete = all(pairs > 0) && all(taken);
            for index = find(pairs == 0)
                match = find(~taken & ~carried & paths == settings(index).Path & methods == settings(index).Method, 1);
                if ~isempty(match), pairs(index) = match; taken(match) = true; end
            end

            % A new occurrence joins the factory call and the initializer scope its component already has.
            owners = string({previous.OwnerMethod}); scopes = string({previous.InitializationScopeId});
            constructor = find(methods == "nameValue", 1);
            for index = 1:numel(settings)
                setting = settings(index);
                identity = struct("Id", setting.Id, "SourceSnapshotId", setting.SourceSnapshotId, ...
                    "StatementId", setting.StatementId, "InitializationScopeId", setting.InitializationScopeId);
                if pairs(index) > 0
                    recorded = previous(pairs(index));
                    for field = ["Id", "SourceSnapshotId", "StatementId", "InitializationScopeId"]
                        identity.(field) = recorded.(field);
                    end
                else
                    if setting.Method == "nameValue" && ~isempty(constructor)
                        identity.StatementId = previous(constructor).StatementId;
                    end
                    scope = find(owners == setting.OwnerMethod & strlength(scopes) > 0, 1);
                    if ~isempty(scope), identity.InitializationScopeId = scopes(scope); end
                end
                settings(index) = setting.withHistoryIdentity(identity);
            end
        end

        function result = executionSequences(document, state, batch)
            % executionSequences Count recognized execution events exactly as the full parser does.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                state (1, 1) yamada.model.CurrentSourceState
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                result (1, 1) struct
            end
            registry = yamada.model.ComponentRegistry.current();
            analysis = state.Analysis;
            result = analysis.executionIndex();
            if ~isempty(fieldnames(result)), return, end
            offsets = zeros(1, numel(document.Components));
            owners = zeros(size(offsets));
            counts = zeros(size(offsets));
            for index = 1:numel(offsets)
                component = document.Components(index);
                [span, valid] = batch.mapSpan(component.SourceSpans.Creation);
                assert(valid && ~isempty(span));
                offsets(index) = span.StartOffset;
                owners(index) = analysis.statementIndices(span);
                changed = any(arrayfun(@(edit) edit.Start <= component.SourceSpans.Creation.EndOffset && ...
                    edit.End >= component.SourceSpans.Creation.StartOffset, batch.Edits));
                if changed
                    definition = registry.sourceDefinition(component);
                    [~, ~, settings, ~, supported] = yamada.source.PropertySettingSyntax.factory( ...
                        analysis.Statements(owners(index)), definition, state.StateId);
                    assert(supported);
                    counts(index) = numel(settings);
                else
                    counts(index) = yamada.source.VisitSettings.perCreation(component);
                end
            end
            trace = analysis.initialization(offsets);
            callCounts = zeros(1, numel(analysis.Statements));
            if isfield(document.Metadata, "HasAxesSettingCalls") && document.Metadata.HasAxesSettingCalls
                for component = document.Components
                    for setting = component.Settings(string({component.Settings.Method}) == "functionCall")
                        [span, valid] = batch.mapSpan(setting.SourceSpan);
                        if ~valid, continue, end
                        index = analysis.statementIndices(span);
                        if isscalar(index), callCounts(index) = callCounts(index) + 1; end
                    end
                end
            end
            result = struct("Trace", trace, "Creation", zeros(size(trace.Order)), ...
                "Assignment", zeros(size(trace.Order)), "Owners", owners, "Counts", zeros(size(trace.Order)));
            % Index unique execution visits once for every owner's position projection.
            [uniqueStatements, ~, groups] = unique(trace.Order);
            occurrences = accumarray(groups(:), 1);
            uniqueStatements = uniqueStatements(occurrences == 1);
            [~, visits] = ismember(uniqueStatements, trace.Order);
            spans = [analysis.Statements(uniqueStatements).Span];
            result.RangeStarts = [spans.StartOffset];
            result.RangeEnds = [spans.EndOffset];
            result.Visits = visits;
            sequence = 0;
            created = strings(1, 0);
            names = string({document.Components.Name});
            for visit = 1:numel(trace.Order)
                index = trace.Order(visit);
                owner = find(owners == index, 1);
                if ~isempty(owner)
                    sequence = sequence + 1;
                    result.Creation(visit) = sequence;
                    sequence = sequence + counts(owner);
                    result.Counts(visit) = 1 + counts(owner);
                    created(end + 1) = names(owner); %#ok<AGROW>
                    continue
                end
                if callCounts(index) > 0
                    result.Assignment(visit) = sequence + 1;
                    result.Counts(visit) = callCounts(index);
                    sequence = sequence + callCounts(index);
                    continue
                end
                assignment = yamada.source.ComponentReference.propertyTargetText(analysis.Statements(index).Text);
                if strlength(assignment) == 0 || ~any(created == assignment), continue, end
                sequence = sequence + 1;
                result.Assignment(visit) = sequence;
                result.Counts(visit) = 1;
            end
            analysis.rememberExecution(result);
        end
    end

    methods (Static, Access = private)
        function same = sameSpan(first, second)
            % sameSpan Return whether two optional source spans select the same range.
            arguments (Input)
                first omal.SourceSpan
                second omal.SourceSpan
            end
            arguments (Output)
                same (1, 1) logical
            end
            same = isempty(first) && isempty(second) || isequal(first, second);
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
