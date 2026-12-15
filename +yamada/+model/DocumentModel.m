classdef DocumentModel < handle
    % DocumentModel Hold shared state for new and parsed handle-based documents.
    %   This handle class owns document identity, ordered component records,
    %   source snapshots, diagnostics, unknown regions, and pending edits. It does
    %   not parse source, render UI controls, or generate MATLAB code itself.
    %
    %   Example:
    %       document = yamada.model.DocumentModel("ExampleApp");

    properties
        % ClassName - MATLAB class name represented by this document.
        ClassName string = ""
        % FilePath - Optional path of the source file represented by the document.
        FilePath string = ""
        % OriginalText - Exact source snapshot supplied to the parser.
        OriginalText string = ""
        % GeneratedText - Latest generated or rewritten source preview.
        GeneratedText string = ""
        % Diagnostics - Current document-level diagnostics.
        Diagnostics yamada.model.Diagnostic = yamada.model.Diagnostic.empty
        % UnknownRegions - Preserved source regions the editor does not interpret.
        UnknownRegions yamada.model.UnknownSourceRegion = ...
            yamada.model.UnknownSourceRegion.empty
        % PendingEdits - Structured edits awaiting source application.
        PendingEdits cell = {}
        % Encoding - Encoding preserved for opened source or used for new output.
        Encoding string = "UTF-8"
        % LineEnding - Convention preserved for opened source or used for new output.
        LineEnding string = "CRLF"
        % Metadata - Extensible document data not interpreted by the core model.
        Metadata struct = struct()
        % History - Reversible editor operations, ordered from oldest to newest.
        History cell = {}
        % HistoryIndex - Number of operations currently applied in History.
        HistoryIndex double = 0
        % HistoryLimit - Maximum number of retained undoable operations.
        HistoryLimit double = 100
    end

    properties (Dependent, SetAccess = private)
        % CurrentText - Exact source for the currently published editor state.
        CurrentText string
    end

    properties (SetAccess = private)
        % RootComponentId - Stable identity of the root UI component.
        %   Only document methods assign it, together with the component
        %   hierarchy, so no caller can name another component as the root.
        RootComponentId string = ""
        % Components - Ordered yamada.model.ComponentRecord handle objects.
        %   Only document methods change membership and order, so every such
        %   write advances the structure revision.
        Components yamada.model.ComponentRecord = ...
            yamada.model.ComponentRecord.empty
        % CallbackEdits - Source-owned callback intentions grouped by component and property.
        CallbackEdits yamada.model.CallbackEdit = yamada.model.CallbackEdit.empty
        % IsDirty - Whether the document has changes that are not known to be saved.
        IsDirty logical = true
        % SavedSource - Independent parsed positions in the last successfully written source.
        SavedSource yamada.model.SavedSourceCheckpoint = yamada.model.SavedSourceCheckpoint.empty
        % ParseNotice - Announces the whole-source parses that this document and its candidates run.
        ParseNotice yamada.model.SourceParseNotice = yamada.model.SourceParseNotice.empty
    end

    properties (Access = private)
        CurrentSource yamada.model.CurrentSourceState = yamada.model.CurrentSourceState.empty
        % Source edits are tracked once the document has parsed or emitted its canonical source.
        SourceTracking logical = false
        SourcePublication logical = false
        SourceInputRevision uint64 = uint64(0)
        HasPublishedInputStamp logical = false
        SourceAnalysisData yamada.source.SourceAnalysis = yamada.source.SourceAnalysis.empty
        InputClock yamada.model.InputChangeClock = yamada.model.InputChangeClock.empty
        Evaluation yamada.model.EvaluationContext = yamada.model.EvaluationContext.empty
        CallbackPreparation struct = struct()
        PlanBaseline yamada.model.EvaluationBaseline = yamada.model.EvaluationBaseline.empty
        PlannedValidation logical = false
        PlannedScope struct = struct()
        Validation yamada.model.ValidationReuse = yamada.model.ValidationReuse.empty
        ShadowReplay logical = false
        SavedHistoryIndex double = NaN
        HasSavedHistoryCheckpoint logical = false
        ComponentLookup dictionary = dictionary(string([]), [])
        ComponentLookupRevision uint64 = intmax("uint64")
        StructureClock yamada.model.InputChangeClock = yamada.model.InputChangeClock.empty
        SettingStore yamada.model.SourceSettingStore = yamada.model.SourceSettingStore.empty
        % An edit transaction claims the document while its body runs.
        EditInProgress logical = false
    end

    properties (SetAccess = private)
        % RestoreFailure - Error of a failed edit whose restoration also failed, or empty.
        %   A document with a restore failure may be inconsistent, so it rejects
        %   further edits and saving.
        RestoreFailure MException = MException.empty
    end

    properties (Access = private)
        % A failed-edit restore writes captured collections without membership side effects.
        RestoringEdit logical = false
    end

    methods (Access = ?yamada.model.EditTransaction)
        function claimEdit(obj, kind)
            % claimEdit Mark the document as owned by one running edit transaction.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                kind (1, 1) yamada.model.EditKind
            end
            if obj.EditInProgress
                error("yamada:EditTransaction:Busy", ...
                    "Cannot start %s while another edit of this document is in progress.", string(kind));
            end
            obj.assertRecoverable();
            obj.EditInProgress = true;
        end

        function releaseEdit(obj)
            % releaseEdit Return the document to edits after its transaction ends.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            obj.EditInProgress = false;
        end

        function markRestoreFailure(obj, exception)
            % markRestoreFailure Stop further edits and saving after a failed restore.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                exception (1, 1) MException
            end
            obj.RestoreFailure = exception;
        end
    end

    methods (Access = ?yamada.model.DocumentSnapshot)
        function [state, records, entries] = captureEditState(obj)
            % captureEditState Return document fields as values and every reachable mutable record.
            %   records lists the live components and every record that history or
            %   pending edits retain, such as removed components that Redo inserts
            %   again. entries lists the property entries of those records. A
            %   handle may appear more than once; restoring it twice is harmless.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                state (1, 1) struct
                records yamada.model.ComponentRecord
                entries yamada.model.PropertyEntry
            end

            % Owned values, including source, history, and save point.
            state = struct();
            for field = yamada.model.DocumentModel.editStateFields()
                state.(field) = obj.(field);
            end
            state.InputClockRevision = uint64(0);
            state.InputClockTracked = false;
            if ~isempty(obj.InputClock)
                state.InputClockRevision = obj.InputClock.Revision;
                state.InputClockTracked = obj.InputClock.IsTracked;
            end

            % Mutable records that history and pending edits retain outside Components.
            [records, entries] = yamada.model.DocumentModel.retainedHandles({obj.History, obj.PendingEdits});
            records = [reshape(obj.Components, 1, []) records];
            for record = records
                entries = [entries reshape(record.Properties, 1, [])]; %#ok<AGROW>
            end
        end

        function restoreEditState(obj, state, clock)
            % restoreEditState Write captured document fields back and invalidate derived state.
            %   Records and the setting store are restored before this call. clock
            %   is the input clock the restored records use. The clocks only
            %   advance, so no evaluation or validation result issued during the
            %   failed edit becomes current again.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                state (1, 1) struct
                clock yamada.model.InputChangeClock {mustBeScalarOrEmpty}
            end

            % Write collections without detaching or rebinding records restored above.
            obj.RestoringEdit = true;
            restoring = onCleanup(@() obj.endEditRestore()); %#ok<NASGU>
            obj.InputClock = clock;
            obj.StructureClock = state.StructureClock;
            obj.SettingStore = state.SettingStore;
            % OriginalText resets the current source, so it precedes CurrentSource.
            obj.OriginalText = state.OriginalText;
            for field = setdiff(yamada.model.DocumentModel.editStateFields(), ...
                    ["OriginalText", "InputClock", "StructureClock", "SettingStore", ...
                    "SourceInputRevision", "HasPublishedInputStamp"], "stable")
                obj.(field) = state.(field);
            end

            % Derived caches are rebuilt from the restored state on demand.
            obj.Evaluation = yamada.model.EvaluationContext.empty;
            obj.CallbackPreparation = struct();
            obj.PlanBaseline = yamada.model.EvaluationBaseline.empty;
            obj.PlannedValidation = false;
            obj.PlannedScope = struct();
            obj.Validation = yamada.model.ValidationReuse.empty;
            obj.ComponentLookup = dictionary(string([]), []);
            obj.ComponentLookupRevision = intmax("uint64");
            obj.SourcePublication = false;

            % A source current at capture is current again; a stale one stays stale.
            fresh = state.HasPublishedInputStamp && ~isempty(clock) && state.InputClockTracked && ...
                state.SourceInputRevision == state.InputClockRevision;
            obj.HasPublishedInputStamp = fresh;
            obj.SourceInputRevision = state.SourceInputRevision;
            if fresh, obj.SourceInputRevision = clock.Revision; end
        end
    end

    methods (Access = private)
        function endEditRestore(obj)
            % endEditRestore Return collection writes to their ordinary membership handling.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            obj.RestoringEdit = false;
        end
    end

    methods (Static, Access = private)
        function fields = editStateFields()
            % editStateFields Name the document fields that a failed-edit restore writes back.
            %   Derived caches are absent: a restore invalidates them instead.
            arguments (Output)
                fields (1, :) string
            end
            fields = ["ClassName", "FilePath", "OriginalText", "GeneratedText", "Diagnostics", ...
                "UnknownRegions", "PendingEdits", "Encoding", "LineEnding", "Metadata", ...
                "History", "HistoryIndex", "HistoryLimit", "RootComponentId", "Components", ...
                "CallbackEdits", "IsDirty", "SavedSource", "ParseNotice", "CurrentSource", ...
                "SourceTracking", "SourceInputRevision", "HasPublishedInputStamp", ...
                "SourceAnalysisData", "InputClock", "SavedHistoryIndex", ...
                "HasSavedHistoryCheckpoint", "StructureClock", "SettingStore", "ShadowReplay"];
        end

        function [records, entries] = retainedHandles(value)
            % retainedHandles Find component records and property entries inside nested structs and cells.
            %   Value objects are not searched: their properties hold values only.
            arguments (Input)
                value
            end
            arguments (Output)
                records yamada.model.ComponentRecord
                entries yamada.model.PropertyEntry
            end
            records = yamada.model.ComponentRecord.empty(1, 0);
            entries = yamada.model.PropertyEntry.empty(1, 0);
            if isa(value, "yamada.model.ComponentRecord")
                records = reshape(value, 1, []);
            elseif isa(value, "yamada.model.PropertyEntry")
                entries = reshape(value, 1, []);
            elseif iscell(value)
                for index = 1:numel(value)
                    [found, owned] = yamada.model.DocumentModel.retainedHandles(value{index});
                    records = [records found]; entries = [entries owned]; %#ok<AGROW>
                end
            elseif isstruct(value)
                for index = 1:numel(value)
                    for field = reshape(string(fieldnames(value)), 1, [])
                        [found, owned] = yamada.model.DocumentModel.retainedHandles(value(index).(field));
                        records = [records found]; entries = [entries owned]; %#ok<AGROW>
                    end
                end
            end
        end
    end

    methods (Access = {?yamada.model.EvaluationContext, ?yamada.model.SourceLiteralTransaction, ?yamada.model.SourceLiteralBatchTransaction})
        function [clock, revision, tracked] = inputStamp(obj)
            % inputStamp Attach one acyclic write token and return its current state.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                clock (1, 1) yamada.model.InputChangeClock
                revision (1, 1) uint64
                tracked (1, 1) logical
            end
            if isempty(obj.InputClock)
                obj.InputClock = yamada.model.InputChangeClock();
                obj.SettingStore = yamada.model.SourceSettingStore();
                for component = reshape(obj.Components, 1, []), obj.SettingStore.reserveIds([component.Settings.Id]); end
                for component = reshape(obj.Components, 1, [])
                    component.bindSettingStore(obj.SettingStore);
                    component.bindInputClock(obj.InputClock);
                end
            end
            clock = obj.InputClock;
            revision = clock.Revision;
            tracked = clock.IsTracked;
        end
    end

    methods
        function settings = canonicalizeSettings(obj, settings)
            % canonicalizeSettings Reserve identities in the live document's canonical address space.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                settings yamada.model.PropertySetting
            end
            arguments (Output)
                settings yamada.model.PropertySetting
            end
            obj.inputStamp();
            for index = 1:numel(settings), settings(index) = obj.SettingStore.canonicalize(settings(index)); end
        end
    end

    methods (Access = ?yamada.validation.ShadowVerification)
        function view = shadowView(obj, resolve)
            % shadowView Project observable results; resolve computes them anew on a replay copy only.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                resolve (1, 1) logical
            end
            arguments (Output)
                view (1, 1) struct
            end
            ids = string({obj.Components.Id}); names = string({obj.Components.Name});

            % Model inputs that Preview renders, keyed by names rather than allocated identities.
            model = struct("Name", {}, "Factory", {}, "Parent", {}, "Children", {}, "Settings", {});
            for component = obj.Components
                parent = names(ids == component.ParentId); if isempty(parent), parent = ""; end
                [~, positions] = ismember(component.Children, ids);
                settings = component.Settings;
                model(end + 1) = struct("Name", component.Name, "Factory", component.Factory, ...
                    "Parent", parent, "Children", {names(positions(positions > 0))}, ...
                    "Settings", struct("Path", {settings.Path}, "LiteralValue", {settings.LiteralValue}, ...
                    "SourceExpression", {settings.SourceExpression}, "Method", {settings.Method})); %#ok<AGROW>
            end

            % Diagnostics: a full validation on the copy, or only what the commit certified.
            diagnostics = yamada.model.Diagnostic.empty; pending = strings(1, 0); certified = resolve;
            if resolve
                diagnostics = yamada.validation.ModelValidator.validate(obj);
            elseif ~isempty(obj.Validation) && obj.Validation.isCurrent(obj)
                diagnostics = obj.Validation.Diagnostics; pending = obj.Validation.Pending; certified = true;
            end
            projected = struct("Code", {}, "Severity", {}, "Owner", {}, "Message", {});
            for diagnostic = reshape(diagnostics, 1, [])
                owner = names(ids == diagnostic.ComponentId); if isempty(owner), owner = ""; end
                projected(end + 1) = struct("Code", diagnostic.Code, "Severity", diagnostic.Severity, ...
                    "Owner", owner, "Message", diagnostic.Message); %#ok<AGROW>
            end

            % States: resolved anew on the copy, or read from the commit's cache without computing.
            context = yamada.model.EvaluationContext.empty;
            if ~resolve && ~isempty(obj.Evaluation) && obj.Evaluation.matches(obj), context = obj.Evaluation; end
            states = struct("Name", {}, "Found", {}, "Values", {});
            for component = obj.Components
                found = false; values = yamada.validation.ShadowVerification.stateValues(yamada.model.PropertyState.empty);
                if resolve
                    resolved = obj.getEffectivePropertyStates(component.Id);
                    if ~isempty(resolved), values = yamada.validation.ShadowVerification.stateValues([resolved.Resolution]); end
                    found = true;
                elseif ~isempty(context)
                    [cached, found] = context.lookup("states:" + component.Id);
                    if found, values = yamada.validation.ShadowVerification.stateValues(cached.States); end
                end
                states(end + 1) = struct("Name", component.Name, "Found", found, "Values", values); %#ok<AGROW>
            end
            % Membership order depends on how records were materialized, not on the edit.
            [~, order] = sort(string({model.Name})); model = model(order);
            view = struct("Text", obj.CurrentText, "Model", model, "HasDiagnostics", certified, ...
                "Diagnostics", projected, "Pending", pending, "States", states);
        end
    end

    methods (Access = ?yamada.source.RoundTripGenerator)
        function diagnostics = generationDiagnostics(obj, names)
            % generationDiagnostics Check only unpublished input owners when an editor-owned baseline exists.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                names (1, :) string = strings(1, 0)
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
            end
            if isempty(names) && obj.hasCurrentValidation()
                diagnostics = obj.Validation.Diagnostics; return
            end
            if isempty(obj.PlanBaseline) && isempty(obj.Evaluation)
                diagnostics = yamada.validation.ModelValidator.validate(obj, names); return
            end
            changed = string({obj.Components(ismember(string({obj.Components.Name}), names)).Id});
            if isempty(names)
                for member = obj.Components
                    pending = ~yamada.model.SourceOwnership.hasSource(member);
                    for entry = member.Properties
                        settings = member.getSettings(entry.Path);
                        if isempty(entry.SourceSpan) || isempty(settings)
                            pending = true; break
                        end
                        last = settings(end);
                        if entry.ValueKind ~= last.ValueKind || ~isequaln(entry.LiteralValue, last.LiteralValue) || ...
                                entry.SourceExpression ~= last.SourceExpression
                            pending = true; break
                        end
                    end
                    if pending, changed(end + 1) = member.Id; end %#ok<AGROW>
                end
            end
            previous = obj.planBaseline(); scope = previous.editScope(obj, changed);
            checked = yamada.validation.ModelValidator.validateOwners(obj, scope.Checked, true);
            retained = obj.Diagnostics;
            if ~isempty(retained), retained = retained(~ismember(string({retained.ComponentId}), scope.Checked)); end
            diagnostics = [retained checked];
        end
    end

    methods (Access = {?yamada.source.SubtreeReparentSourceEdits, ?yamada.source.PropertyInsertionPlanner, ?yamada.source.PropertySourcePlan})
        function [candidate, state] = editedSourceCandidate(obj, text, edits, stateId, callback, relocatedIds)
            % editedSourceCandidate Bind only changed owners against projected lexical and initialization indexes.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                text (1, 1) string
                edits (1, :) struct
                stateId (1, 1) string = ""
                callback (1, 1) struct = struct()
                relocatedIds (1, :) string = strings(1, 0)
            end
            arguments (Output)
                candidate (1, 1) yamada.model.DocumentModel
                state (1, 1) yamada.model.CurrentSourceState
            end
            batch = yamada.source.SourcePatchBatch(obj.CurrentText, edits); assert(batch.AfterText == text);
            before = obj.sourceAnalysis();
            indexed = obj;
            if any(arrayfun(@(record) isempty(record.SourceSpans.Creation), obj.Components))
                indexed = obj.structuralCandidate();
                indexed.Components = indexed.Components(arrayfun(@(record) ~isempty(record.SourceSpans.Creation), indexed.Components));
            end
            yamada.model.SourceSettingRebinder.executionSequences(indexed, obj.CurrentSource, yamada.source.SourcePatchBatch(obj.CurrentText));
            projected = yamada.source.SourceAnalysis.empty;
            if ~isempty(relocatedIds) && indexed == obj
                owners = obj.Components(ismember(string({obj.Components.Id}), relocatedIds));
                [projected, ~] = before.withComponentPatches(batch, string({owners.Name}), obj, true);
            end
            if isempty(projected)
                analysis = before.withEditorPatches(batch, obj.Components);
                mapping = yamada.source.EditorSourceProjection.statementMap(before, analysis, batch);
                changed = strings(1, 0);
                for component = obj.Components
                    if isempty(component.SourceSpans.Creation) || any(arrayfun(@(setting) isempty(setting.SourceSpan), component.Settings))
                        changed(end + 1) = component.Id; %#ok<AGROW>
                        continue
                    end
                    ranges = [component.SourceSpans.Declaration component.SourceSpans.Creation component.Settings.SourceSpan];
                    [~, survives] = batch.mapSpanCells(arrayfun(@(span) {span}, ranges));
                    if ~all(survives), changed(end + 1) = component.Id; continue, end %#ok<AGROW>
                    for span = ranges
                        if any(arrayfun(@(edit) edit.Start <= span.EndOffset && edit.End >= span.StartOffset || ...
                                edit.Start > span.StartOffset && edit.Start <= span.EndOffset, batch.Edits))
                            changed(end + 1) = component.Id; break %#ok<AGROW>
                        end
                    end
                end
                additions = setdiff(1:numel(analysis.Statements), mapping(mapping > 0));
                % A new reviewed axes call changes its explicit target, as an assignment changes its owner.
                calls = yamada.source.EditorSourceProjection.addedCalls(analysis, mapping, obj.Components);
                for index = additions
                    name = yamada.source.ComponentReference.targetName(analysis.Statements(index).Text);
                    if strlength(name) == 0, name = calls.Owners(index); end
                    if strlength(name) == 0, continue, end
                    component = obj.getComponentByName(name);
                    if ~isempty(component), changed(end + 1) = component.Id; end %#ok<AGROW>
                end
                changed = unique(changed, "stable");
            else
                analysis = projected;
                changed = relocatedIds;
            end
            execution = analysis.executionIndex();
            state = obj.CurrentSource.withBatch(batch, stateId, analysis);
            candidate = obj.structuralCandidate();
            [~, candidateOrder] = ismember(string({obj.Components.Id}), string({candidate.Components.Id}));
            changedOwners = ismember(string({obj.Components.Id}), changed);
            % Resolve creation visits in bulk from the maintained owner index.
            [known, positions] = ismember(execution.Owners, execution.Trace.Order);
            [~, reverse] = ismember(execution.Owners, fliplr(execution.Trace.Order));
            lastVisits = numel(execution.Trace.Order) + 1 - reverse;
            projectionExecution = execution; projectionExecution.ScopeMethods = analysis.Layout.Methods;
            projection = obj.prepareSettingProjection(batch, projectionExecution, changed);
            bulkSettings = false;
            if ~isempty(projected) && isfield(projection, "Before")
                % Publish the candidate's position columns once for all unmoved settings.
                candidateProjection = candidate.prepareSettingProjection(batch, projectionExecution, changed);
                bulkSettings = isfield(candidateProjection, "Before");
                if bulkSettings, candidate.publishSettingProjection(candidateProjection); end
            end
            rangeExecution = rmfield(execution, "Trace");
            for owner = 1:numel(obj.Components)
                component = obj.Components(owner);
                other = candidate.Components(candidateOrder(owner));
                if execution.Owners(owner) == 0
                    changed(changed == component.Id) = []; continue
                end
                if changedOwners(owner)
                    [declaration, valid] = batch.mapSpan(component.SourceSpans.Declaration);
                    if ~valid && isempty(projected)
                        original = before.statementIndices(component.SourceSpans.Declaration);
                        if isscalar(original) && mapping(original) > 0
                            declaration = analysis.Statements(mapping(original)).Span; valid = true;
                        end
                    end
                    if isempty(declaration) && isempty(projected)
                        for position = additions
                            if ~isempty(regexp(analysis.Statements(position).Text, '^' + regexptranslate('escape', component.Name) + '\s+[A-Za-z]\w*(?:\.\w+)*$', 'once'))
                                declaration = analysis.Statements(position).Span; valid = true; break
                            end
                        end
                    end
                    assert(valid);
                    creation = analysis.Statements(execution.Owners(owner)).Span;
                    other.SourceSpans = struct("Declaration", declaration, "Creation", creation);
                else
                    update = yamada.model.SourceLocationUpdate(component, batch, struct("SettingId", {}, "Value", {}), ...
                        rangeExecution, analysis, obj.ownerSettingProjection(component, projection));
                    update.assertCurrent(component);
                    if bulkSettings
                        update.applyValidated(other);
                    else
                        update.applyToCandidate(other);
                    end
                end
                assert(known(owner));
                last = lastVisits(owner);
                metadata = other.Metadata;
                metadata.InitializationCreationSequence = execution.Creation(last);
                metadata.InitializationCreationCertain = positions(owner) == last && execution.Trace.Certain(last);
                if ~isequaln(other.Metadata, metadata), other.Metadata = metadata; end
            end
            % Partial builder plans exclude generated records that were not emitted.
            for index = fliplr(find(execution.Owners == 0))
                candidate.removeComponentAt(candidate.getComponent(obj.Components(index).Id));
            end
            execution.Owners = execution.Owners(execution.Owners > 0); analysis.rememberExecution(execution);
            [candidate.Diagnostics, candidate.UnknownRegions] = yamada.model.SourceLocationUpdate.annotations(obj, batch);
            trace = execution.Trace;
            candidate.Metadata.InitializationContext = struct("Order", trace.Order, "Certain", trace.Certain, ...
                "Returns", trace.Returns, "Layout", analysis.Layout);
            if isfield(candidate.Metadata, "ResolvingCombinedPropertySource")
                candidate.Metadata = rmfield(candidate.Metadata, "ResolvingCombinedPropertySource");
            end
            candidate.OriginalText = state.Text;
            candidate.publishCurrentSource(state);
            identity = yamada.source.SourcePatchBatch(state.Text);
            for id = changed
                other = candidate.getComponent(id); old = other.Settings;
                other.applyProjectedSettings(old(string({old.Method}) == "functionCall"));
                [settings, ~, factoryArguments] = yamada.model.SourceSettingRebinder.rebind(candidate, other, state, identity);
                for index = 1:numel(settings)
                    setting = settings(index); matches = old(string({old.Path}) == setting.Path & string({old.Method}) == setting.Method);
                    preceding = settings(1:index); ordinal = nnz(string({preceding.Path}) == setting.Path & string({preceding.Method}) == setting.Method);
                    if ordinal <= numel(matches)
                        record = setting.toStruct(); previous = matches(ordinal);
                        record.Location.Id = previous.Id; record.Location.SourceSnapshotId = previous.SourceSnapshotId;
                        record.Location.StatementId = previous.StatementId; record.Location.InitializationScopeId = previous.InitializationScopeId;
                        settings(index) = yamada.model.PropertySetting(record.Path, record.Value, record.Location);
                    end
                end
                settings = obj.canonicalizeSettings(settings);
                other.synchronizeSourceSettings(settings, factoryArguments);
            end
            if isfield(obj.Metadata, "HasImplicitAxesCalls") && obj.Metadata.HasImplicitAxesCalls
                % Property-token edits preserve creation spans; relocation may change the current axes.
                spans = arrayfun(@(component) {component.SourceSpans.Creation}, obj.Components);
                [~, retained] = batch.mapSpanCells(spans);
                if ~all(retained), candidate.verifyAxesCallOwnership(text); end
            end
            yamada.model.SourceEffectSummary.refresh(candidate);
            candidate.publishCurrentSource(state);
            if isempty(fieldnames(callback))
                diagnostics = candidate.finishPlannedValidation(obj.planBaseline(), changed, batch);
            else
                % Callback commands preserve non-callback semantics and existing diagnostics.
                context = candidate.evaluationContext();
                context.inheritLiteralStates(callback.Context, callback.ComponentId, batch, true);
                candidate.getEffectivePropertyStates(callback.ComponentId);
                candidate.Validation = yamada.model.ValidationReuse(candidate, context, candidate.Diagnostics);
                diagnostics = candidate.Diagnostics;
            end
            if yamada.validation.ModelValidator.hasErrors(diagnostics)
                error("yamada:DocumentModel:UnsafeSourceCommit", "%s", strjoin(string({diagnostics.Message}), newline));
            end
        end
    end

    methods (Access = ?yamada.model.SavedSourceCheckpoint)
        function proof = captureValidationProof(obj)
            % captureValidationProof Capture only a tracked, exact and fully validated immutable result set.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                proof yamada.model.DocumentValidationProof
            end
            proof = yamada.model.DocumentValidationProof.empty;
            if ~obj.hasCurrentValidation(), return, end
            context = obj.Validation.Context;
            for owner = obj.Components
                [~, found] = context.lookup("states:" + owner.Id);
                if ~found, return, end
            end
            proof = yamada.model.DocumentValidationProof(obj, obj.Validation.Diagnostics);
        end
    end

    methods (Access = {?yamada.model.SourceLiteralTransaction, ?yamada.model.SourceLiteralBatchTransaction})
        function result = validateIndexedCandidate(obj, settings, factoryArguments, updates, state, diagnostics, regions, metadata, id, changes, batch)
            % validateIndexedCandidate Validate document-dependent literal policies without reparsing their known source edits.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                settings yamada.model.PropertySetting
                factoryArguments cell
                updates yamada.model.SourceLocationUpdate
                state (1, 1) yamada.model.CurrentSourceState
                diagnostics yamada.model.Diagnostic
                regions yamada.model.UnknownSourceRegion
                metadata (1, 1) struct
                id (1, 1) string
                changes (1, :) struct
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                result (1, 1) struct
            end
            candidate = obj.structuralCandidate();
            for update = updates, update.applyToCandidate(candidate.getComponent(update.ComponentId)); end
            owner = candidate.getComponent(id);
            owner.synchronizeSourceSettings(settings, factoryArguments);
            candidate.Diagnostics = diagnostics; candidate.UnknownRegions = regions; candidate.Metadata = metadata;
            candidate.publishCurrentSource(state);
            diagnostics = candidate.finishPlannedValidation(obj.planBaseline(), id, batch);
            assert(~yamada.validation.ModelValidator.hasErrors(diagnostics), ...
                "yamada:SourceLiteralTransaction:InvalidValue", "%s", strjoin(string({diagnostics.Message}), newline));
            states = candidate.getEffectivePropertyStates(id);
            definitions = [states.Definition]; resolutions = [states.Resolution];
            for change = changes
                target = resolutions(string({definitions.Path}) == string(change.Path));
                assert(isscalar(target) && target.IsKnown && yamada.model.PropertyStateResolver.matchesRequested(target, change.Value), ...
                    "yamada:SourceLiteralTransaction:WiderProof", "A dependent setting needs a complete proven final value.");
            end
            result = struct("Ready", true, "States", resolutions, "Definitions", definitions, ...
                "StateDiagnostics", yamada.model.Diagnostic.empty, "Diagnostics", diagnostics, ...
                "Plan", candidate.plannedResult());
        end

        function result = validateIndexedBatchCandidate(obj, bindings, updates, state, diagnostics, regions, metadata, specs, batch)
            % validateIndexedBatchCandidate Validate the complete final multi-owner state without regenerating or parsing source.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                bindings (1, :) struct
                updates yamada.model.SourceLocationUpdate
                state (1, 1) yamada.model.CurrentSourceState
                diagnostics yamada.model.Diagnostic
                regions yamada.model.UnknownSourceRegion
                metadata (1, 1) struct
                specs (1, :) struct
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                result (1, 1) struct
            end
            candidate = obj.structuralCandidate();
            for update = updates, update.applyToCandidate(candidate.getComponent(update.ComponentId)); end
            for binding = bindings
                candidate.getComponent(binding.ComponentId).synchronizeSourceSettings(binding.Settings, binding.FactoryArguments);
            end
            candidate.Diagnostics = diagnostics; candidate.UnknownRegions = regions; candidate.Metadata = metadata;
            candidate.publishCurrentSource(state);
            diagnostics = candidate.finishPlannedValidation(obj.planBaseline(), string({specs.ComponentId}), batch);
            assert(~yamada.validation.ModelValidator.hasErrors(diagnostics), ...
                "yamada:SourceLiteralTransaction:InvalidValue", "%s", strjoin(string({diagnostics.Message}), newline));
            owners = struct("ComponentId", {}, "Definitions", {}, "States", {});
            for spec = specs
                states = candidate.getEffectivePropertyStates(spec.ComponentId);
                definitions = [states.Definition]; resolutions = [states.Resolution];
                transaction = yamada.model.PropertyStateResolver.transaction(resolutions);
                for change = spec.Changes, transaction = transaction.stage(string(change.Path), change.Value); end
                message = yamada.validation.PropertyBatchValidator.validate(definitions, transaction);
                assert(strlength(message) == 0, "yamada:SourceLiteralTransaction:InvalidValue", "%s", message);
                obj.assertRequestedStates(states, spec.Changes);
                owners(end + 1) = struct("ComponentId", spec.ComponentId, "Definitions", definitions, ...
                    "States", resolutions); %#ok<AGROW>
            end
            result = struct("Diagnostics", diagnostics, "Owners", owners, "Plan", candidate.plannedResult());
        end

        function result = preparePropertyValidation(obj, component, definitions, states, paths, batch)
            % preparePropertyValidation Complete a local candidate only from an exact fully validated baseline.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                definitions yamada.model.PropertyDefinition
                states yamada.model.PropertyState
                paths (1, :) string
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                result (1, 1) struct
            end
            result = struct("Ready", false);
            if ~obj.hasCurrentValidation(), return, end
            context = obj.Validation.Context;
            [previous, found] = context.lookup("states:" + component.Id);
            if ~found || ~isequaln(previous.Definitions, definitions), return, end
            result = yamada.validation.ModelValidator.prepareIndependentProperties(component, definitions, ...
                states, previous.States, paths, obj.Validation.Diagnostics, batch);
        end

        function projection = prepareSettingProjection(obj, batch, execution, excludedOwner)
            % prepareSettingProjection Use the persistent canonical range index for every live source setting.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                batch (1, 1) yamada.source.SourcePatchBatch
                execution (1, 1) struct
                excludedOwner (1, :) string
            end
            arguments (Output)
                projection (1, 1) struct
            end
            projection = struct();
            if isempty(obj.SettingStore), return, end
            for component = obj.Components
                if ~component.usesSettingStore(obj.SettingStore), return, end
            end
            projection = obj.SettingStore.prepare(batch, execution, excludedOwner);
        end

        function settings = ownerSettingProjection(~, component, projection)
            % ownerSettingProjection Slice prepared values using an owner's stable canonical slots.
            arguments (Input)
                ~
                component (1, 1) yamada.model.ComponentRecord
                projection (1, 1) struct
            end
            arguments (Output)
                settings (1, 1) struct
            end
            settings = struct();
            if isfield(projection, "Before"), settings = component.projectedSettings(projection); end
        end

        function publishSettingProjection(obj, projection)
            % publishSettingProjection Commit derived positions without storing them as independent history edits.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                projection (1, 1) struct
            end
            if ~isfield(projection, "Before"), return, end
            obj.SettingStore.publish(projection);
            obj.noteInput();
        end
    end

    methods (Access = ?matlab.unittest.TestCase)
        function [settings, owners] = settingsInSourceOrder(obj)
            % settingsInSourceOrder Return independent canonical values in maintained physical source order.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                settings yamada.model.PropertySetting
                owners (1, :) string
            end
            obj.inputStamp();
            for component = obj.Components
                assert(component.usesSettingStore(obj.SettingStore), ...
                    "yamada:DocumentModel:SharedSettingOwner", "A source-order view requires exclusive component ownership.");
            end
            [settings, owners] = obj.SettingStore.inSourceOrder();
        end

        function statements = maintainedStatements(obj)
            % maintainedStatements Return the statements of the lexical analysis maintained across source edits.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                statements omal.SourceStatement
            end
            statements = obj.CurrentSource.Analysis.Statements;
        end
    end

    methods (Access = ?yamada.model.EvaluationContext)
        function snapshot = configurationSnapshot(obj)
            % configurationSnapshot Capture value data from a detached parsed checkpoint for independent future copies.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                snapshot (1, 1) struct
            end
            % Borrow only private parsed checkpoints that cannot retain their owning editor document.
            if strlength(obj.CurrentText) == 0 || ~isempty(obj.History) || ...
                    any(~arrayfun(@yamada.model.SourceOwnership.hasSource, obj.Components))
                error("yamada:DocumentModel:UnsafeConfigurationSnapshot", "A detached parsed checkpoint is required.");
            end
            values = struct();
            fields = ["FilePath", "OriginalText", "GeneratedText", "RootComponentId", ...
                "Diagnostics", "UnknownRegions", "Encoding", "LineEnding", "Metadata", ...
                "CallbackEdits", "PendingEdits"];
            for field = fields, values.(field) = obj.(field); end
            snapshot = struct("ClassName", obj.ClassName, ...
                "Components", yamada.model.SubtreeSnapshot(obj, obj.RootComponentId), ...
                "Values", values, "Analysis", obj.SourceAnalysisData, "CurrentSource", obj.CurrentSource, "SourceTracking", obj.SourceTracking);
        end
    end

    methods (Static, Access = ?yamada.model.EvaluationContext)
        function document = fromConfigurationSnapshot(snapshot)
            % fromConfigurationSnapshot Materialize caller-owned records with the same fields as structuralCandidate.
            arguments (Input)
                snapshot (1, 1) struct
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
            end
            document = yamada.model.DocumentModel(snapshot.ClassName);
            document.Components = snapshot.Components.materialize();
            for field = reshape(string(fieldnames(snapshot.Values)), 1, [])
                document.(field) = snapshot.Values.(field);
            end
            % SourceAnalysis is a source-only index already shared by structuralCandidate.
            document.SourceAnalysisData = snapshot.Analysis;
            document.CurrentSource = snapshot.CurrentSource;
            document.SourceTracking = snapshot.SourceTracking;
        end
    end

    methods (Access = private)
        function copy = beginShadow(obj)
            % beginShadow Take an independent pre-commit copy when shadow verification is on.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                copy yamada.model.DocumentModel
            end
            copy = yamada.model.DocumentModel.empty;
            if obj.ShadowReplay || ~yamada.validation.ShadowVerification.isEnabled(), return, end
            if isempty(obj.CurrentSource), return, end

            % Copy records and inputs only; no evaluation or validation state is inherited.
            snapshot = yamada.model.SubtreeSnapshot(obj, obj.RootComponentId);
            copy = yamada.model.DocumentModel(obj.ClassName);
            copy.Components = snapshot.materialize();
            for field = ["FilePath", "OriginalText", "GeneratedText", "RootComponentId", ...
                    "Diagnostics", "UnknownRegions", "Encoding", "LineEnding", "Metadata"]
                copy.(field) = obj.(field);
            end
            copy.CallbackEdits = obj.CallbackEdits; copy.PendingEdits = obj.PendingEdits;
            copy.SourceAnalysisData = obj.SourceAnalysisData; copy.CurrentSource = obj.CurrentSource;
            copy.SourceTracking = obj.SourceTracking; copy.ShadowReplay = true;
            copy.ParseNotice = obj.ParseNotice;
        end

        function finishShadow(obj, copy, replay)
            % finishShadow Compare a completed fast commit with the full path replayed on its copy.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                copy yamada.model.DocumentModel
                replay (1, 1) function_handle
            end
            if isempty(copy), return, end
            % The full-path replay on the copy is the comparison itself.
            fallback = yamada.validation.FastPathScope.allowFallback("shadow-verification"); %#ok<NASGU>
            yamada.validation.ShadowVerification.verify(obj, copy, replay);
        end

        function noteInput(obj)
            % noteInput Notify the token only after evaluation has attached it to a complete object.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            % Construction and materialization run without an attached token.
            if ~isempty(obj.InputClock), obj.InputClock.touch(); end
        end

        function detachRemovedSettings(obj, components)
            % detachRemovedSettings Keep structural-history components independent when they leave the document.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                components yamada.model.ComponentRecord
            end
            if isempty(obj.SettingStore), return, end
            for component = obj.Components
                if ~any(components == component), component.detachSettingStore(obj.SettingStore); end
            end
        end

        function noteInputCollection(obj, value)
            % noteInputCollection Invalidate identity reuse and attach records before their collection write.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                value yamada.model.ComponentRecord
            end
            % Membership, order, and hierarchy writes advance one document-owned structure revision.
            if isempty(obj.StructureClock), obj.StructureClock = yamada.model.InputChangeClock(); end
            for item = reshape(value, 1, []), item.bindStructureClock(obj.StructureClock); end
            obj.StructureClock.touch();
            if isempty(obj.InputClock), return, end
            for item = reshape(value, 1, []), obj.SettingStore.reserveIds([item.Settings.Id]); end
            for item = reshape(value, 1, [])
                item.bindSettingStore(obj.SettingStore);
                item.bindInputClock(obj.InputClock);
            end
            obj.InputClock.touch();
        end
    end

    methods (Access = ?yamada.source.AppSourceParser)
        function finishParsedSource(obj, diagnostics, fullValidation)
            % finishParsedSource Bind completed full-load diagnostics and resolved states to the final input revision.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                diagnostics yamada.model.Diagnostic
                fullValidation (1, 1) logical
            end
            [~, revision] = obj.inputStamp();
            obj.SourceInputRevision = revision;
            obj.HasPublishedInputStamp = true;
            if fullValidation && ~yamada.validation.ModelValidator.hasErrors(diagnostics)
                if all(arrayfun(@yamada.model.SourceOwnership.hasSource, obj.Components))
                    yamada.model.SourceSettingRebinder.executionSequences(obj, obj.CurrentSource, ...
                        yamada.source.SourcePatchBatch(obj.CurrentText));
                end
                obj.Validation = yamada.model.ValidationReuse(obj, obj.evaluationContext(), diagnostics);
            end
        end

        function rememberSourceAnalysis(obj, analysis)
            % rememberSourceAnalysis Attach parser-owned derived data for the exact current source.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                analysis (1, 1) yamada.source.SourceAnalysis
            end
            obj.SourceTracking = true;
            assert(analysis.matches(obj.CurrentText), "yamada:DocumentModel:SourceAnalysisMismatch", ...
                "Derived analysis must match the current source text.");
            obj.SourceAnalysisData = analysis;
            obj.CurrentSource = yamada.model.CurrentSourceState(obj.OriginalText, analysis);
        end
    end

    methods
        function result = isSourceOnlyTransition(obj, previous, kind)
            % isSourceOnlyTransition Prove one published nonvisual history transition from an earlier exact source.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                previous (1, 1) string
                kind (1, 1) string {mustBeMember(kind, ["callback", "rename"])}
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = false;
            if ~obj.HasPublishedInputStamp || isempty(obj.CurrentSource) || isempty(obj.InputClock) || ~obj.InputClock.IsTracked || ...
                    obj.InputClock.Revision ~= obj.SourceInputRevision
                return
            end
            for index = [obj.HistoryIndex obj.HistoryIndex + 1]
                if index < 1 || index > numel(obj.History), continue, end
                edit = obj.History{index};
                if edit.Kind ~= kind || ~isfield(edit, "SourceForward"), continue, end
                edits = edit.SourceForward;
                if index > obj.HistoryIndex, edits = edit.SourceInverse; end
                try
                    batch = yamada.source.SourcePatchBatch(previous, edits);
                    if batch.AfterText == obj.CurrentText, result = true; return, end
                catch exception
                    if ~startsWith(string(exception.identifier), "yamada:SourcePatchBatch:"), rethrow(exception), end
                end
            end
        end

        function result = isPropertySourceTransition(obj, previous, request)
            % isPropertySourceTransition Prove that an exact source transition changes only requested setting targets.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                previous (1, 1) string
                request (1, 1) yamada.ui.RefreshRequest
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = false;
            if ~obj.HasPublishedInputStamp || isempty(obj.CurrentSource) || isempty(obj.InputClock) || ~obj.InputClock.IsTracked || ...
                    obj.InputClock.Revision ~= obj.SourceInputRevision
                return
            end
            requested = strings(1, 0);
            for id = request.ComponentIds
                requested = [requested id + ":" + request.pathsFor(id)]; %#ok<AGROW>
            end
            for index = [obj.HistoryIndex obj.HistoryIndex + 1]
                if index < 1 || index > numel(obj.History), continue, end
                edit = obj.History{index};
                if ~isfield(edit, "SourceForward"), continue, end
                switch edit.Kind
                    case {"source-property", "property-batch"}
                        changed = edit.ComponentId + ":" + string({edit.Changes.Path});
                    case "axes-inspector"
                        changed = edit.ComponentId + ":" + edit.Paths;
                    case {"grid-layout-edit", "source-property-batch"}
                        changed = string({edit.Changes.ComponentId}) + ":" + string({edit.Changes.Path});
                    otherwise
                        continue
                end
                if ~all(ismember(changed, requested)), continue, end
                edits = edit.SourceForward;
                if index > obj.HistoryIndex, edits = edit.SourceInverse; end
                try
                    batch = yamada.source.SourcePatchBatch(previous, edits);
                    if batch.AfterText == obj.CurrentText, result = true; return, end
                catch exception
                    if ~startsWith(string(exception.identifier), "yamada:SourcePatchBatch:"), rethrow(exception), end
                end
            end
        end

        function result = hasPublishedModel(obj)
            % hasPublishedModel Identify an exact managed source/model state without rebuilding source on a read.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = obj.HasPublishedInputStamp && ~isempty(obj.CurrentSource) && ~isempty(obj.InputClock) && obj.InputClock.IsTracked && ...
                obj.InputClock.Revision == obj.SourceInputRevision;
        end

        function initializeSource(obj)
            % initializeSource Establish the canonical current source before presenting a new document to the UI.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            obj.ensureCurrentSource();
        end

        function text = get.CurrentText(obj)
            % get.CurrentText Read the sole published source or the initial construction input.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                text (1, 1) string
            end
            text = obj.OriginalText;
            if ~isempty(obj.CurrentSource), text = obj.CurrentSource.Text; end
        end

        function analysis = sourceAnalysis(obj)
            % sourceAnalysis Return read-only derived data without changing semantic inputs.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                analysis (1, 1) yamada.source.SourceAnalysis
            end
            if isempty(obj.SourceAnalysisData) || ~obj.SourceAnalysisData.matches(obj.CurrentText)
                obj.SourceAnalysisData = yamada.source.SourceAnalysis(obj.CurrentText);
            end
            analysis = obj.SourceAnalysisData;
        end

        function set.ClassName(obj, value)
            % set.ClassName Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                value
            end
            obj.ClassName = value;
            obj.noteInput();
        end

        function set.FilePath(obj, value)
            % set.FilePath Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                value
            end
            obj.FilePath = value;
            obj.noteInput();
        end

        function set.OriginalText(obj, value)
            % set.OriginalText Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                value
            end
            obj.OriginalText = value;
            obj.resetSourceInput();
            obj.noteInput();
        end

        function set.Components(obj, value)
            % set.Components Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                value
            end
            % A failed-edit restore has already restored each record's binding.
            if obj.RestoringEdit
                obj.Components = value;
                if ~isempty(obj.StructureClock), obj.StructureClock.touch(); end
                obj.noteInput();
                return
            end
            obj.detachRemovedSettings(value);
            obj.Components = value;
            obj.noteInputCollection(obj.Components);
        end

        function set.RootComponentId(obj, value)
            % set.RootComponentId Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                value
            end
            obj.RootComponentId = value;
            obj.noteInput();
        end

        function set.UnknownRegions(obj, value)
            % set.UnknownRegions Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                value
            end
            obj.UnknownRegions = value;
            obj.noteInput();
        end

        function set.CurrentSource(obj, value)
            % set.CurrentSource Freeze the shared analysis of every published source state.
            %   A state whose text or history identity differs is a new semantic input and
            %   advances the input token. Establishing the first state from the construction
            %   text, or republishing the same state with another analysis, changes neither.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                value yamada.model.CurrentSourceState
            end

            if ~isempty(value) && ~isempty(value.Analysis), value.Analysis.markPublished(); end
            % Compare with the text readers saw, which is the construction input before a first state.
            previous = obj.CurrentSource;
            text = obj.CurrentText; %#ok<MCSUP>
            changed = isempty(value) && ~isempty(previous);
            if ~isempty(value)
                changed = changed || value.Text ~= text || ...
                    (~isempty(previous) && value.StateId ~= previous.StateId);
            end
            obj.CurrentSource = value;
            if changed, obj.noteInput(); end
        end

        function set.PendingEdits(obj, value)
            % set.PendingEdits Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                value
            end
            obj.PendingEdits = value;
            obj.noteInput();
        end

        function set.Encoding(obj, value)
            % set.Encoding Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                value
            end
            obj.Encoding = value;
            obj.noteInput();
        end

        function set.LineEnding(obj, value)
            % set.LineEnding Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                value
            end
            obj.LineEnding = value;
            obj.noteInput();
        end

        function set.Metadata(obj, value)
            % set.Metadata Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                value
            end
            obj.Metadata = value;
            obj.noteInput();
        end

        function set.CallbackEdits(obj, value)
            % set.CallbackEdits Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                value
            end
            obj.CallbackEdits = value;
            obj.noteInput();
        end

        function context = evaluationContext(obj)
            % evaluationContext Reuse evaluations only while all semantic inputs remain equal.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                context (1, 1) yamada.model.EvaluationContext
            end
            if isempty(obj.Evaluation) || (~obj.Evaluation.isReading() && ...
                    ~obj.Evaluation.matches(obj))
                previous = obj.Evaluation;
                obj.Evaluation = yamada.model.EvaluationContext(obj);
                if ~isempty(previous), obj.Evaluation.inheritStates(previous); end
            end
            context = obj.Evaluation;
        end

        function obj = DocumentModel(className)
            % DocumentModel Create a shared document for new or parsed apps.
            arguments (Input)
                className string = ""
            end
            arguments (Output)
                obj (1, 1) yamada.model.DocumentModel
            end

            % Keep the structure revision and identity map private to this document.
            if isempty(obj.StructureClock), obj.StructureClock = yamada.model.InputChangeClock(); end
            % Each document starts its own parse notice; candidates later share their origin's.
            obj.ParseNotice = yamada.model.SourceParseNotice();
            obj.ClassName = className;
        end

        function addComponent(obj, component, parentId)
            % addComponent Add a component and update its ordered parent link.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                parentId string = ""
            end

            % Reject duplicate identities before mutating either record.
            if ~isempty(obj.getComponent(component.Id))
                error("yamada:DocumentModel:DuplicateId", ...
                    "Component ID ""%s"" already exists.", component.Id);
            end
            % Resolve and update both sides of an optional parent relation.
            if strlength(parentId) > 0
                parent = obj.getComponent(parentId);
                if isempty(parent)
                    error("yamada:DocumentModel:UnknownParent", ...
                        "Parent component ID ""%s"" does not exist.", parentId);
                end
                component.ParentId = parentId;
                parent.addChild(component.Id);
            end

            % Append in generation order and identify the first root component.
            obj.Components(end + 1) = component;
            if strlength(component.ParentId) == 0 && ...
                    strlength(obj.RootComponentId) == 0
                obj.RootComponentId = component.Id;
            end
        end

        function component = insertComponent(obj, factory, parentId, creationArguments, axesAttachment)
            % insertComponent Create and insert one registry-approved component variant.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                factory string
                parentId string
                creationArguments cell = {}
                axesAttachment (1,1) logical = false
            end
            arguments (Output)
                component (1, 1) yamada.model.ComponentRecord
            end

            % The body runs as one exclusive InsertComponent transaction.
            component = yamada.model.EditTransaction.run(obj, yamada.model.ComponentClipboard.empty, ...
                yamada.model.EditKind.InsertComponent, @() obj.insertComponentCore(factory, parentId, creationArguments, axesAttachment));
        end

        function editAxesInspector(obj,id,path,value,action)
            % editAxesInspector Validate and publish one axes setting with reversible source ownership.
            arguments (Input)
                obj (1,1) yamada.model.DocumentModel
                id (1,1) string
                path (1,1) string
                value
                action (1,1) string
            end

            % The body runs as one exclusive EditAxes transaction.
            yamada.model.EditTransaction.run(obj, yamada.model.ComponentClipboard.empty, ...
                yamada.model.EditKind.EditAxes, @() obj.editAxesInspectorCore(id,path,value,action));
        end

        function entries = setProperty(obj, componentId, changes)
            % setProperty Apply one preflighted property batch as a single undoable edit.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                changes (1, :) struct
            end
            arguments (Output)
                entries yamada.model.PropertyEntry
            end

            % The body runs as one exclusive SetProperties transaction.
            entries = yamada.model.EditTransaction.run(obj, yamada.model.ComponentClipboard.empty, ...
                yamada.model.EditKind.SetProperties, @() obj.setPropertyCore(componentId, changes));
        end

        function changes = commitPropertyChanges(obj, componentId, changes)
            % commitPropertyChanges Restate dependents, apply, and validate one requested batch as one edit.
            %   Editor property requests use this entry, so the dependent
            %   restatement, the setting update, and the commit validation run in
            %   one SetProperties transaction. It returns the batch that was
            %   applied. Validation findings, warnings included, become document
            %   diagnostics and do not reject the edit.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                changes (1, :) struct
            end
            arguments (Output)
                changes (1, :) struct
            end

            changes = yamada.model.EditTransaction.run(obj, yamada.model.ComponentClipboard.empty, ...
                yamada.model.EditKind.SetProperties, @() obj.commitPropertyChangesCore(componentId, changes));
        end

        function changes = restateDependentChanges(obj, componentId, changes)
            % restateDependentChanges Add restatements for dependent literals that a batch would make diverge.
            %   A dependent is any property ordered transitively after a changed path.
            %   A bounded dependent keeps its current effective value when the new
            %   domain still accepts it, as a running component would. Any other
            %   stored literal that the candidate leaves at a different effective
            %   value is restated so later edits cannot revive a discarded value.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                changes (1, :) struct
            end
            arguments (Output)
                changes (1, :) struct
            end

            component = obj.getComponent(componentId);
            if isempty(component) || isempty(changes), return, end
            definitions = obj.componentDefinitions(component);
            if isempty(definitions), return, end

            % Plan against the final batch: automatic Modes and decided dependents can enable each other.
            %   Additions from the previous round only select the automatic Modes of the next one;
            %   they are judged again from the request rather than kept as requested values. The
            %   plan is used only when a round reproduces exactly the additions it assumed. Additions
            %   come from a finite set, so a repeated assumption means the rounds oscillate; the round
            %   limit only guards that argument, and either stop falls back to candidate trials.
            reaches = yamada.model.PropertyApplicationPolicy.prerequisiteClosure(definitions);
            requested = changes;
            before = [];
            visits = [];
            assumed = struct("Path", {}, "Value", {});
            settled = false;
            seen = {assumed};
            for attempt = 1:numel(definitions) + 1 %#ok<FXUP>
                [batch, before] = obj.plannedAutomaticModes(component, definitions, [requested assumed], before);
                judged = batch([1:numel(requested), numel(requested) + numel(assumed) + 1:numel(batch)]);
                candidates = obj.dependentCandidates(component, definitions, reaches, judged);
                planned = judged;
                unresolved = strings(1, 0);
                if ~isempty(candidates)
                    if isempty(before), before = obj.getEffectivePropertyStates(componentId); end
                    % The execution order is read at most once, and only when the Planner needs it.
                    [planned, unresolved, ~, visits] = yamada.model.PropertyEditPlanner.plan( ...
                        component, definitions, judged, candidates, before, visits, ...
                        @() yamada.source.PropertyInsertionPlanner.settingVisits(obj, component));
                end
                additions = planned(numel(judged) + 1:end);
                if yamada.model.PropertyEditPlanner.sameBatch(additions, assumed)
                    settled = true;
                    break
                end
                if any(cellfun(@(earlier) yamada.model.PropertyEditPlanner.sameBatch(additions, earlier), seen))
                    break
                end
                assumed = additions;
                seen{end + 1} = assumed; %#ok<AGROW>
            end
            if settled
                changes = planned;
                candidates = unresolved;
            else
                % An unsettled plan is discarded and every dependent of the request is tried instead.
                [changes, before] = obj.plannedAutomaticModes(component, definitions, requested, before);
                candidates = obj.dependentCandidates(component, definitions, reaches, changes);
            end
            if isempty(candidates), return, end
            if isempty(before), before = obj.getEffectivePropertyStates(componentId); end

            % Resolve the candidate initialization states.
            try
                parsed = obj.preflightPropertyChanges(componentId, changes);
            catch
                % A later stored value outside new Limits is clamped as a running component would.
                parsed = yamada.model.DocumentModel.empty;
                clamped = yamada.model.DocumentModel.clampedChanges(changes, candidates, before);
                if numel(clamped) > numel(changes)
                    try
                        parsed = obj.preflightPropertyChanges(componentId, clamped);
                        changes = clamped;
                    catch
                    end
                end
                if isempty(parsed), return, end
            end
            reparsed = parsed.getComponentByName(component.Name);
            after = parsed.getEffectivePropertyStates(reparsed.Id);

            % Bounded and numeric values keep their current value whenever the new domain still accepts it.
            for path = candidates
                old = yamada.model.DocumentModel.pathState(before, path);
                new = yamada.model.DocumentModel.pathState(after, path);
                if isempty(old) || isempty(new) || ~old.IsKnown || ~new.IsKnown || ...
                        ~any(old.ValuePolicy == ["boundedValue", "numericValue"]) || isequaln(old.EffectiveValue, new.EffectiveValue)
                    continue
                end
                kept = [changes struct("Path", path, "Value", {old.EffectiveValue})];
                try
                    parsed = obj.preflightPropertyChanges(componentId, kept);
                catch
                    continue
                end
                changes = kept;
                reparsed = parsed.getComponentByName(component.Name);
                after = parsed.getEffectivePropertyStates(reparsed.Id);
            end

            % Remaining stored literals are restated to their final effective values.
            staged = string({changes.Path});
            for path = candidates(~ismember(candidates, staged))
                entry = component.getProperty(path);
                new = yamada.model.DocumentModel.pathState(after, path);
                if isempty(entry) || isempty(new) || ~new.IsKnown || ...
                        yamada.model.PropertyStateResolver.matchesRequested(new, entry.LiteralValue)
                    continue
                end
                changes(end + 1) = struct("Path", path, "Value", {new.EffectiveValue}); %#ok<AGROW>
            end
        end

        function diagnostics = validatePropertyCommit(obj)
            % validatePropertyCommit Publish full diagnostics or reuse proof of a bounded independent edit.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
            end

            % Only this editor post-commit path consumes proof; generation and saving still validate fully.
            if ~isempty(obj.Validation) && obj.Validation.isCurrent(obj)
                if ~isempty(obj.Validation.Pending)
                    ids = string({obj.Components(ismember(string({obj.Components.Name}), obj.Validation.Pending)).Id});
                    checked = yamada.validation.ModelValidator.validateOwners(obj, ids);
                    retained = obj.Validation.Diagnostics;
                    if ~isempty(retained), retained = retained(~ismember(string({retained.ComponentId}), ids)); end
                    obj.Validation = obj.Validation.withChecked([retained checked]);
                end
                diagnostics = obj.Validation.Diagnostics;
                obj.Diagnostics = diagnostics;
                return
            end
            % Without a current proof, the complete check is a declared fast-command fallback.
            fallback = yamada.validation.FastPathScope.allowFallback("unproven-baseline"); %#ok<NASGU>
            diagnostics = yamada.validation.ModelValidator.validate(obj);
            obj.Validation = yamada.model.ValidationReuse(obj, obj.evaluationContext(), diagnostics);
        end

        function entries = applyGridLayoutEdit(obj, gridId, changes)
            % applyGridLayoutEdit Atomically apply one grid and direct-child layout change set.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                gridId (1, 1) string
                changes (1, :) struct
            end
            arguments (Output)
                entries yamada.model.PropertyEntry
            end

            % The body runs as one exclusive EditGrid transaction.
            entries = yamada.model.EditTransaction.run(obj, yamada.model.ComponentClipboard.empty, ...
                yamada.model.EditKind.EditGrid, @() obj.applyGridLayoutEditCore(gridId, changes));
        end

        function [states, diagnostics] = getEffectivePropertyStates(obj, componentId)
            % getEffectivePropertyStates Join definitions and source entries with independent effective states.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                componentId string
            end
            arguments (Output)
                states (1, :) struct
                diagnostics yamada.model.Diagnostic
            end

            % Resolve parent context without materializing any catalog defaults.
            registry = yamada.model.ComponentRegistry.current();
            component = obj.getComponent(componentId);
            if isempty(component)
                error("yamada:DocumentModel:UnknownComponent", ...
                    "Component ID ""%s"" does not exist.", componentId);
            end
            parentFactory = "";
            if strlength(component.ParentId) > 0
                parent = obj.getComponent(component.ParentId);
                parentFactory = parent.Factory;
            end
            if component.isReleaseUnavailable()
                definitions = yamada.model.PropertyDefinition.empty;
                resolved = yamada.model.PropertyState.empty;
                diagnostics = yamada.model.Diagnostic.empty;
            else
                definitions = registry.getEffectiveProperties(component.Factory, parentFactory, ...
                    component.CreationArguments);
                [resolved, diagnostics] = yamada.model.PropertyStateResolver.resolve(component, definitions, obj);
            end
            states = repmat(struct("Definition", yamada.model.PropertyDefinition(), ...
                "Entry", yamada.model.PropertyEntry.empty, "IsExplicit", false, ...
                "Resolution", yamada.model.PropertyState()), ...
                1, numel(definitions));
            for index = 1:numel(definitions)
                entry = component.getProperty(definitions(index).Path);
                states(index).Definition = definitions(index);
                states(index).Entry = entry;
                states(index).IsExplicit = ~isempty(entry);
                states(index).Resolution = resolved(index);
            end
        end

        function confirmSavedSource(obj, checkpoint)
            % confirmSavedSource Attach confirmed saved positions while retaining the immutable edit baseline.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                checkpoint (1, 1) yamada.model.SavedSourceCheckpoint
            end

            % Validate before committing metadata or advancing the saved history position.
            checkpoint.assertCurrent(obj);
            if ~isempty(obj.CurrentSource) && checkpoint.ClassName ~= obj.ClassName
                [text, history] = yamada.model.SourceHistoryRebaser.rename(obj.CurrentText, obj.History, ...
                    obj.HistoryIndex, checkpoint.ClassName);
                batch = yamada.model.SourceHistoryRebaser.lineChanges(obj.CurrentText, text);
                obj.publishParsedSource(obj.CurrentSource.withBatch(batch, obj.CurrentSource.StateId));
                obj.History = history;
            end
            obj.SavedSource = checkpoint;
            obj.ClassName = checkpoint.ClassName;
            obj.FilePath = checkpoint.FilePath;
            obj.GeneratedText = checkpoint.SourceText;
            obj.markSaved();
            if ~isempty(obj.CurrentSource)
                obj.publishCurrentSource(obj.CurrentSource);
                obj.adoptValidationProof(checkpoint.validationProof());
            end
        end

        function markSaved(obj)
            % markSaved Record the current history position as a confirmed save point.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end

            % Saving makes the exact current history position clean until a later edit.
            obj.SavedHistoryIndex = obj.HistoryIndex;
            obj.HasSavedHistoryCheckpoint = true;
            obj.IsDirty = false;
        end

        function assertRecoverable(obj)
            % assertRecoverable Reject use of a document whose failed edit could not be restored.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            if isempty(obj.RestoreFailure), return, end
            exception = MException("yamada:EditTransaction:Unrecoverable", "%s", ...
                "The document may be inconsistent after an edit failed and could not be undone. " + ...
                "Reload the source to continue.");
            throw(exception.addCause(obj.RestoreFailure));
        end

        function component = getComponent(obj, id)
            % getComponent Find a component by stable identifier, or return empty.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                id string
            end
            arguments (Output)
                component
            end

            % Reuse only successful identities recorded at the current structure revision.
            component = [];
            reusable = isscalar(id) && ~ismissing(id) && strlength(id) > 0 && ...
                all(isvalid(obj.Components), "all");
            if reusable
                revision = obj.StructureClock.Revision;
                if obj.ComponentLookupRevision ~= revision
                    if numEntries(obj.ComponentLookup) > 0
                        obj.ComponentLookup = dictionary(string([]), []);
                    end
                    obj.ComponentLookupRevision = revision;
                end
                key = id;
                if isKey(obj.ComponentLookup, key)
                    index = obj.ComponentLookup(key);
                    % Confirm the identity so a missed revision can only cost a scan.
                    if index <= numel(obj.Components) && obj.Components(index).Id == key
                        component = obj.Components(index);
                        return
                    end
                end
            end
            % Keep first-match order and legacy behavior for invalid handles or non-scalar IDs.
            for index = 1:numel(obj.Components)
                candidate = obj.Components(index);
                if candidate.Id == id
                    component = candidate;
                    if reusable, obj.ComponentLookup(key) = index; end
                    return
                end
            end
        end

        function component = getComponentByName(obj, name)
            % getComponentByName Find a component by MATLAB property name.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                name string
            end
            arguments (Output)
                component
            end

            % Names are validated separately, so this lookup stays read-only.
            component = [];
            for index = 1:numel(obj.Components)
                candidate = obj.Components(index);
                if candidate.Name == name
                    component = candidate;
                    return
                end
            end
        end

        function result = canUndo(obj)
            % canUndo Report whether one committed edit can be reversed.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = obj.HistoryIndex > 0;
        end

        function result = canRedo(obj)
            % canRedo Report whether one undone edit can be reapplied.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = obj.HistoryIndex < numel(obj.History);
        end

        function renameComponent(obj, componentId, newName)
            % renameComponent Atomically rename a property and its default callback methods.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                newName (1, 1) string
            end

            % The body runs as one exclusive RenameComponent transaction.
            yamada.model.EditTransaction.run(obj, yamada.model.ComponentClipboard.empty, ...
                yamada.model.EditKind.RenameComponent, @() obj.renameComponentCore(componentId, newName));
        end

        function revision = callbackRevision(obj)
            % callbackRevision Identify the exact model, source and catalog used to populate a callback list.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                revision (1, 1) struct
            end
            registry = yamada.model.ComponentRegistry.current();
            [clock, counter, tracked] = obj.inputStamp();
            revision = struct("Clock", clock, "Counter", counter, "Tracked", tracked, ...
                "SourceId", obj.CurrentSource.StateId, "Registry", registry);
        end

        function states = callbackStates(obj, componentId, bindingOnly)
            % callbackStates Prepare callback ownership once per source and catalog.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                bindingOnly (1, 1) logical = true
            end
            arguments (Output)
                states yamada.model.CallbackState
            end
            obj.ensureCurrentSource();
            revision = obj.callbackRevision(); cached = obj.CallbackPreparation;
            if revision.Tracked && ~isempty(fieldnames(cached)) && cached.ComponentId == componentId && ...
                    cached.BindingOnly == bindingOnly && yamada.model.RevisionToken.isSame(cached.Revision, revision)
                states = cached.States; return
            end
            states = yamada.source.CallbackSourceAnalyzer.analyze(obj, componentId, bindingOnly);
            obj.CallbackPreparation = struct("Revision", revision, "ComponentId", componentId, ...
                "BindingOnly", bindingOnly, "States", states, ...
                "Targets", struct("Name", {}, "Values", {}));
        end

        function targets = callbackTargets(obj, componentId, name)
            % callbackTargets Retain the eligible method values shown by the current callback dropdown.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                name (1, 1) string
            end
            arguments (Output)
                targets (1, :) struct
            end
            obj.callbackStates(componentId);
            cached = obj.CallbackPreparation; found = find(string({cached.Targets.Name}) == name, 1);
            if ~isempty(found), targets = cached.Targets(found).Values; return, end
            targets = yamada.source.CallbackMethodTargets.list(obj, componentId, name);
            cached.Targets(end + 1) = struct("Name", name, "Values", targets);
            obj.CallbackPreparation = cached;
        end

        function applyCallbackAction(obj, componentId, name, action, requestedHandler)
            % applyCallbackAction Preflight and record a binding-plus-method edit as one history step.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                name (1, 1) string
                action (1, 1) string {mustBeMember(action, ["New", "Connect", "Disconnect"])}
                requestedHandler (1, 1) string = ""
            end

            % The body runs as one exclusive EditCallback transaction.
            yamada.model.EditTransaction.run(obj, yamada.model.ComponentClipboard.empty, ...
                yamada.model.EditKind.EditCallback, @() obj.applyCallbackActionCore(componentId, name, action, requestedHandler));
        end

        function candidate = structuralCandidate(obj)
            % structuralCandidate Clone mutable data and optionally inherit unchanged value resolutions.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                candidate (1, 1) yamada.model.DocumentModel
            end

            snapshot = yamada.model.SubtreeSnapshot(obj, obj.RootComponentId);
            candidate = yamada.model.DocumentModel(obj.ClassName);
            candidate.Components = snapshot.materialize();
            fields = ["FilePath", "OriginalText", "GeneratedText", "RootComponentId", ...
                "Diagnostics", "UnknownRegions", "Encoding", "LineEnding", "Metadata"];
            for field = fields, candidate.(field) = obj.(field); end
            candidate.CallbackEdits = obj.CallbackEdits;
            % Pending deletion records are read-only inputs to generation.
            candidate.PendingEdits = obj.PendingEdits;
            candidate.SourceAnalysisData = obj.SourceAnalysisData;
            candidate.CurrentSource = obj.CurrentSource;
            candidate.SourceTracking = obj.SourceTracking;
            candidate.ParseNotice = obj.ParseNotice;
            candidate.PlanBaseline = obj.PlanBaseline;
            if isempty(candidate.PlanBaseline) || obj.hasCurrentValidation()
                % The candidate reads the source document's state only through a read-only baseline.
                candidate.PlanBaseline = yamada.model.EvaluationBaseline.empty;
                if ~isempty(obj.Evaluation)
                    candidate.PlanBaseline = yamada.model.EvaluationBaseline(obj.Evaluation);
                end
            end
            % Resolver entries are independent values; mutation invalidates their normal scopes.
            if ~isempty(obj.Evaluation)
                previous = obj.evaluationContext();
                current = candidate.evaluationContext();
                current.inheritStates(previous);
                if obj.hasCurrentValidation()
                    current.inheritPlannedStates(yamada.model.EvaluationBaseline(previous), strings(1, 0), ...
                        yamada.source.SourcePatchBatch(obj.CurrentText));
                    candidate.Validation = yamada.model.ValidationReuse(candidate, current, obj.Validation.Diagnostics);
                    candidate.PlannedValidation = true; candidate.PlannedScope = obj.PlannedScope;
                end
            end
        end

        function removeSubtree(obj, id)
            % removeSubtree Preflight and delete a complete subtree as one history step.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                id (1, 1) string
            end

            % The body runs as one exclusive DeleteComponent transaction.
            yamada.model.EditTransaction.run(obj, yamada.model.ComponentClipboard.empty, ...
                yamada.model.EditKind.DeleteComponent, @() obj.removeSubtreeCore(id));
        end

        function reparentSubtree(obj, id, parentId, measuredPosition, targetCell, targetPosition)
            % reparentSubtree Move a complete subtree with stable identities and one history step.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                id (1, 1) string
                parentId (1, 1) string
                measuredPosition double {mustBeFinite} = []
                targetCell double {mustBeFinite} = []
                targetPosition double {mustBeFinite} = []
            end

            % The body runs as one exclusive Reparent transaction.
            yamada.model.EditTransaction.run(obj, yamada.model.ComponentClipboard.empty, ...
                yamada.model.EditKind.Reparent, @() obj.reparentSubtreeCore(id, parentId, measuredPosition, targetCell, targetPosition));
        end

        function snapshot = copySubtree(obj, id)
            % copySubtree Capture the owned source fragments of a subtree for independent pastes.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                id (1, 1) string
            end
            arguments (Output)
                snapshot (1, 1) yamada.model.SubtreeSnapshot
            end

            % The body runs as one exclusive Copy transaction.
            snapshot = yamada.model.EditTransaction.run(obj, yamada.model.ComponentClipboard.empty, ...
                yamada.model.EditKind.Copy, @() obj.copySubtreeCore(id));
        end

        function component = pasteSubtree(obj, snapshot, parentId, measuredPosition, offset, preserveNames)
            % pasteSubtree Insert independently named component records as one undoable edit.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                snapshot (1, 1) yamada.model.SubtreeSnapshot
                parentId (1, 1) string
                measuredPosition double {mustBeFinite} = []
                offset (1, 2) double {mustBeFinite} = [10 10]
                preserveNames (1, 1) logical = false
            end
            arguments (Output)
                component (1, 1) yamada.model.ComponentRecord
            end

            % The body runs as one exclusive Paste transaction.
            component = yamada.model.EditTransaction.run(obj, yamada.model.ComponentClipboard.empty, ...
                yamada.model.EditKind.Paste, @() obj.pasteSubtreeCore(snapshot, parentId, measuredPosition, offset, preserveNames));
        end

        function undo(obj)
            % undo Reverse the most recent document edit.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end

            % The body runs as one exclusive Undo transaction.
            yamada.model.EditTransaction.run(obj, yamada.model.ComponentClipboard.empty, ...
                yamada.model.EditKind.Undo, @() obj.undoCore());
        end

        function redo(obj)
            % redo Reapply the next edit in the document history.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end

            % The body runs as one exclusive Redo transaction.
            yamada.model.EditTransaction.run(obj, yamada.model.ComponentClipboard.empty, ...
                yamada.model.EditKind.Redo, @() obj.redoCore());
        end
    end

    methods (Access = ?yamada.model.ComponentClipboard)
        function removeSubtreeCore(obj, id)
            % removeSubtreeCore Preflight and delete a complete subtree as one history step.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                id (1, 1) string
            end

            obj.ensureCurrentSource();
            if id == obj.RootComponentId
                error("yamada:DocumentModel:RootDeletion", "The root component cannot be deleted.");
            end
            snapshot = yamada.model.SubtreeSnapshot(obj, id, false);
            ids = string({snapshot.Records.Id});
            removed = obj.Components(ismember(string({obj.Components.Id}), ids));
            % Repair the surviving parent's owned child references in the same history entry.
            root = obj.getComponent(id); parent = obj.getComponent(root.ParentId);
            before = obj.CurrentSource;
            base = obj; parentEdit = struct([]);
            referenceEdits = obj.childReferenceDeletionEdits(parent, root);
            if ~isempty(referenceEdits)
                referenceBatch = yamada.source.SourcePatchBatch(obj.CurrentText, referenceEdits);
                [base, referenceState] = obj.editedSourceCandidate(referenceBatch.AfterText, referenceBatch.Edits);
                parentEdit = struct("Forward", referenceBatch.Edits, "Inverse", referenceBatch.InverseEdits, ...
                    "StateId", referenceState.StateId);
            end
            baseComponents = base.Components(ismember(string({base.Components.Id}), ids));
            edits = yamada.source.SubtreeSourceEdits.deletion(baseComponents);
            edits = yamada.source.SourceFormatting.completeLineDeletions(base.CurrentText, edits);
            batch = yamada.source.SourcePatchBatch(base.CurrentText, edits);
            candidate = base.structuralCandidate();
            beforeChildren = parent.Children; beforeOrder = string({obj.Components.Id});
            candidate.Components = candidate.Components(~ismember(string({candidate.Components.Id}), ids));
            candidateParent = candidate.getComponent(parent.Id); candidateParent.removeChild(id);
            [candidate, state] = base.prepareComponentPublication(candidate, batch, string({removed.Name}), "", obj);
            obj.Components = obj.Components(~ismember(string({obj.Components.Id}), ids)); parent.removeChild(id);
            obj.publishParsedSource(state, candidate, true);
            if ~isempty(parentEdit), obj.refreshChildReferenceIdentity(parent); end
            combined = batch;
            if ~isempty(parentEdit), combined = obj.sourceDifference(before.Text, state.Text); end
            edit = struct("Kind", "source-subtree-delete", "ParentId", parent.Id, ...
                "Snapshot", snapshot, "InsertedComponents", removed, "BeforeChildren", beforeChildren, "AfterChildren", parent.Children, ...
                "BeforeOrder", beforeOrder, "AfterOrder", string({obj.Components.Id}), ...
                "SourceForward", combined.Edits, "SourceInverse", combined.InverseEdits, ...
                "ComponentForward", batch.Edits, "ComponentInverse", batch.InverseEdits, "StagedEdit", struct([]), ...
                "ParentReferenceEdit", parentEdit, ...
                "SourceBeforeId", before.StateId, "SourceAfterId", obj.CurrentSource.StateId);
            obj.SourcePublication = true; cleanup = onCleanup(@() obj.endSourcePublication());
            obj.recordHistory(edit);
        end


        function snapshot = copySubtreeCore(obj, id)
            % copySubtreeCore Capture the owned source fragments of a subtree for independent pastes.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                id (1, 1) string
            end
            arguments (Output)
                snapshot (1, 1) yamada.model.SubtreeSnapshot
            end
            if id == obj.RootComponentId
                error("yamada:DocumentModel:UnsafeSubtreeCopy", "The document root cannot be copied.");
            end
            snapshot = yamada.model.SubtreeSnapshot(obj, id, false);
            % Copy reads the committed source; check every owned creation span before capturing.
            if isempty(obj.CurrentSource)
                error("yamada:DocumentModel:UnsafeSubtreeCopy", "Copy requires the current document source.");
            end
            for record = snapshot.Records
                if isempty(record.SourceSpans.Creation)
                    error("yamada:DocumentModel:UnsafeSubtreeCopy", "Every copied component needs its owned creation statement.");
                end
            end
            root = obj.getComponent(id);
            parent = obj.getComponent(root.ParentId);
            position = [];
            if parent.Factory ~= "uigridlayout" && ~root.isReleaseUnavailable()
                states = obj.getEffectivePropertyStates(id);
                state = states(arrayfun(@(item) item.Definition.Path == "Position", states));
                if isscalar(state) && state.Resolution.IsKnown, position = state.Resolution.EffectiveValue; end
            end
            snapshot = snapshot.withSourceFragments( ...
                yamada.source.SubtreeSourceEdits.capture(obj, snapshot), parent.Factory, position);
        end


        function component = pasteSubtreeCore(obj, snapshot, parentId, measuredPosition, offset, preserveNames)
            % pasteSubtreeCore Insert independently named component records as one undoable edit.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                snapshot (1, 1) yamada.model.SubtreeSnapshot
                parentId (1, 1) string
                measuredPosition double {mustBeFinite} = []
                offset (1, 2) double {mustBeFinite} = [10 10]
                preserveNames (1, 1) logical = false
            end
            arguments (Output)
                component (1, 1) yamada.model.ComponentRecord
            end
            % Paste inserts only fragments captured from committed source.
            if isempty(snapshot.SourceFragments)
                error("yamada:DocumentModel:UnsafeSubtreeCopy", "Paste requires a snapshot with copied source fragments.");
            end
            obj.ensureCurrentSource();
            [base, staged] = obj.prepareStagedLiterals();
            plan = yamada.model.SubtreePlacementPlanner.prepare(base, snapshot, parentId, ...
                strings(1, 0), measuredPosition, offset);
            candidate = base.structuralCandidate();
            oldIds = string({snapshot.Records.Id});
            newIds = strings(size(oldIds));
            newNames = strings(size(oldIds));
            usedNames = [string({obj.Components.Name}), string({obj.CallbackEdits.HandlerName}), ...
                string(methods("handle"))', string(properties("handle"))', ...
                obj.ClassName, "createComponents", "delete", "figureDeleted"];
            % Reserve identifiers in the effective source after pending deletions.
            naming = base.sourceAnalysis().nameIndex();
            usedNames = [usedNames, naming.Members(:)'];
            % A Cut name stays reusable when only method bodies still mention it:
            % those references are the author's code, not declared members.
            if ~preserveNames
                existingIdentifiers = string(regexp(naming.Code, '\w+', 'match'));
                usedNames = [usedNames, unique(existingIdentifiers(:)')];
            end
            usedIds = string({obj.Components.Id});
            for index = 1:numel(oldIds)
                newIds(index) = yamada.model.ComponentRecord.newId();
                while any(usedIds == newIds(index)), newIds(index) = yamada.model.ComponentRecord.newId(); end
                usedIds(end + 1) = newIds(index); %#ok<AGROW>
                stem = snapshot.Records(index).Name;
                if ~preserveNames, stem = stem + "Copy"; end
                name = extractBefore(stem, min(strlength(stem), namelengthmax) + 1);
                suffix = 1;
                while any(usedNames == name)
                    suffix = suffix + 1;
                    suffixText = string(suffix);
                    name = extractBefore(stem, min(strlength(stem), namelengthmax - strlength(suffixText)) + 1) + suffixText;
                end
                newNames(index) = name;
                usedNames(end + 1) = name; %#ok<AGROW>
            end

            % Create fresh generated records; original source offsets never become edit targets.
            inserted = yamada.model.ComponentRecord.empty;
            for index = 1:numel(oldIds)
                record = snapshot.Records(index);
                fresh = yamada.model.ComponentRecord(newIds(index), newNames(index), record.Factory, record.DeclaredType, "generated");
                % Components recover their settings from the inserted statements.
                fresh.CreationArguments = record.CreationArguments;
                fresh.Metadata = record.Metadata;
                fresh.IsEditable = record.IsEditable;
                destinationId = parentId;
                if index > 1, destinationId = newIds(oldIds == record.ParentId); end
                candidate.addComponent(fresh, destinationId);
                inserted(end + 1) = fresh; %#ok<AGROW>
            end
            component = inserted(1);
            for change = plan.Changes
                if change.Remove, component.removeProperty(change.Path); else, component.setProperty(change.Path, change.Value); end
            end
            % Emit and recognize only the newly inserted component block.
            obj.ensureCurrentSource();
            fragments = yamada.source.SubtreeSourceEdits.insertion(snapshot, candidate, newNames, parentId, plan.Changes);
            edits = yamada.source.RoundTripGenerator().componentInsertionEdits(candidate, inserted, fragments);
            batch = yamada.source.SourcePatchBatch(base.CurrentText, edits);
            [candidate, state] = base.prepareComponentPublication(candidate, batch, newNames, "", obj);
            frozen = yamada.model.SubtreeSnapshot(candidate, component.Id);
            inserted = frozen.materialize(); component = inserted(1);
            parent = obj.getComponent(parentId); beforeChildren = parent.Children;
            before = obj.CurrentSource;
            obj.Components = [obj.Components inserted]; parent.addChild(component.Id);
            obj.publishParsedSource(state, candidate, true);
            combined = batch;
            if ~isempty(staged), combined = obj.sourceDifference(before.Text, state.Text); end
            edit = struct("Kind", "source-subtree-insert", "ParentId", parentId, ...
                "Snapshot", frozen, "InsertedComponents", inserted, "BeforeChildren", beforeChildren, "AfterChildren", parent.Children, ...
                "SourceForward", combined.Edits, "SourceInverse", combined.InverseEdits, ...
                "ComponentForward", batch.Edits, "ComponentInverse", batch.InverseEdits, "StagedEdit", staged, ...
                "SourceBeforeId", before.StateId, "SourceAfterId", obj.CurrentSource.StateId);
            obj.SourcePublication = true; cleanup = onCleanup(@() obj.endSourcePublication());
            obj.recordHistory(edit);
        end

    end

    methods (Access = private)
        function editAxesInspectorCore(obj,id,path,value,action)
            % editAxesInspectorCore Validate and publish one axes setting with reversible source ownership.
            arguments (Input)
                obj (1,1) yamada.model.DocumentModel
                id (1,1) string
                path (1,1) string
                value
                action (1,1) string
            end
            if isempty(obj.CurrentSource) || ~obj.SourceTracking
                obj.ensureCurrentSource();
            end
            [~, revision, tracked] = obj.inputStamp();
            bound = tracked && obj.HasPublishedInputStamp && revision == obj.SourceInputRevision;
            assert(bound || obj.currentModelIsBound(), "yamada:DocumentModel:UnsafeAxesSource", ...
                "The axes source must match the current document.");
            component = obj.getComponent(id);
            assert(~isempty(component) && component.IsEditable, ...
                "yamada:DocumentModel:UnsafeAxesSource", "The selected axes cannot be edited.");
            % Effective Modes are resolved only when a companion call needs them.
            effective = @(modePath) obj.effectiveValue(id, modePath);
            [batch, requested, forward, inverse, paths] = yamada.source.AxesInspectorEdits.plan( ...
                obj,component,path,value,action,effective);
            if batch.AfterText == obj.CurrentText, return, end
            before = obj.CurrentSource;
            [state, forward] = obj.publishAxesSource(component,batch,forward,"",paths, ...
                struct("Path",path,"Value",{requested},"Action",action));
            if ~isempty(forward.Placements), inverse.RemovedIds = [forward.Placements.Setting.Id]; end
            obj.SourcePublication = true;
            cleanup = onCleanup(@() obj.endSourcePublication());
            obj.recordHistory(struct("Kind","axes-inspector","ComponentId",id,"Paths",paths, ...
                "AxesForward",forward,"AxesInverse",inverse, ...
                "SourceForward",batch.Edits,"SourceInverse",batch.InverseEdits, ...
                "SourceBeforeId",before.StateId,"SourceAfterId",state.StateId));
        end

        function entries = applyGridLayoutEditCore(obj, gridId, changes)
            % applyGridLayoutEditCore Atomically apply one grid and direct-child layout change set.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                gridId (1, 1) string
                changes (1, :) struct
            end
            arguments (Output)
                entries yamada.model.PropertyEntry
            end

            obj.ensureCurrentSource();
            % Preflight every grid-owned and direct-child target before mutation.
            grid = obj.getComponent(gridId);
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
                component = obj.getComponent(componentIds(index));
                if isempty(component) || ~component.IsEditable
                    error("yamada:DocumentModel:InvalidGridLayoutEdit", ...
                        "Every grid layout edit target must be an editable component.");
                end
                obj.validateGridLayoutTarget(grid, component, paths(index), changes(index).Value);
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

            shadow = obj.beginShadow();
            if obj.tryImmediatePropertyBatch(changes)
                obj.finishShadow(shadow, @(copy) copy.applyGridLayoutEdit(gridId, changes));
                entries = yamada.model.PropertyEntry.empty;
                for change = changes
                    entries(end + 1) = obj.getComponent(string(change.ComponentId)).getProperty(string(change.Path)); %#ok<AGROW>
                end
                return
            end

            % Check the combined emitted initialization before changing parsed records.
            if any(arrayfun(@(id) yamada.model.SourceOwnership.hasSource(obj.getComponent(id)), componentIds)) && ...
                    strlength(obj.CurrentText) > 0
                candidate = obj.structuralCandidate();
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
                    original = obj.getComponent(id);
                    configured = parsed.getComponentByName(original.Name);
                    if isempty(configured)
                        error("yamada:DocumentModel:UnsafePropertyEdit", "A grid-edit component was not retained.");
                    end
                    states = parsed.getEffectivePropertyStates(configured.Id);
                    obj.assertRequestedStates(states, changes(componentIds == id));
                end
            end

            % Record each change before applying it, so a failure reverses through the Undo path.
            entries = yamada.model.PropertyEntry.empty;
            partial = struct("Kind", "grid-layout-edit", "GridId", gridId, ...
                "Changes", historyChanges([]));
            try
                for index = 1:numel(historyChanges)
                    partial.Changes(end + 1) = historyChanges(index);
                    component = obj.getComponent(historyChanges(index).ComponentId);
                    entries(end + 1) = component.setProperty( ...
                        historyChanges(index).Path, historyChanges(index).NewValue); %#ok<AGROW>
                end
            catch exception
                obj.applyHistory(partial, false);
                rethrow(exception)
            end
            obj.recordHistory(struct("Kind", "grid-layout-edit", ...
                "GridId", gridId, "Changes", historyChanges));
        end

        function renameComponentCore(obj, componentId, newName)
            % renameComponentCore Atomically rename a property and its default callback methods.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                newName (1, 1) string
            end

            registry = yamada.model.ComponentRegistry.current();
            obj.ensureCurrentSource();
            [base, staged] = obj.prepareStagedLiterals();
            if ~isempty(staged)
                before = obj.CurrentSource; oldName = obj.getComponent(componentId).Name;
                base.renameComponent(componentId, newName);
                if oldName == newName, return, end
                edit = base.History{end};
                combined = obj.sourceDifference(before.Text, base.CurrentText);
                edit.StagedEdit = staged; edit.IdentifierForward = edit.SourceForward; edit.IdentifierInverse = edit.SourceInverse;
                edit.SourceForward = combined.Edits; edit.SourceInverse = combined.InverseEdits;
                edit.SourceBeforeId = before.StateId;
                component = obj.getComponent(componentId); component.Name = newName;
                obj.publishParsedSource(base.CurrentSource, base, true);
                obj.SourcePublication = true; cleanup = onCleanup(@() obj.endSourcePublication());
                obj.recordHistory(edit); return
            end
            % A rename rewrites identifiers locally; whole-document work needs a declared fallback.
            scope = yamada.validation.FastPathScope.enter("rename"); %#ok<NASGU>
            % Validate the complete current source before changing authoritative state.
            component = obj.getComponent(componentId);
            if isempty(component) || ~component.IsEditable
                error("yamada:DocumentModel:UnsafeComponentRename", "This component cannot be renamed safely.");
            end
            if yamada.model.SourceOwnership.hasSource(component) && ...
                    (isempty(component.SourceSpans.Declaration) || ...
                    isempty(component.SourceSpans.Creation))
                error("yamada:DocumentModel:UnsafeComponentRename", "Component declaration or creation ownership is unknown.");
            end
            oldName = component.Name;
            if oldName == newName, return, end
            previousText = obj.GeneratedText;
            previousDiagnostics = obj.Diagnostics;
            try
                source = obj.CurrentText; diagnostics = obj.validatePropertyCommit();
                analysis = obj.sourceAnalysis(); names = analysis.nameIndex();
                if yamada.validation.ModelValidator.hasErrors(diagnostics)
                    error("yamada:DocumentModel:UnsafeComponentRename", "Resolve source generation errors before renaming.");
                end
                yamada.source.ComponentNameRewriter.validate(source, oldName, newName, names);
                inherited = [string(properties("handle")); string(methods("handle"))];
                if any(inherited == newName) || newName == obj.ClassName || ...
                        any(string({obj.Components.Name}) == newName)
                    error("yamada:DocumentModel:ComponentNameCollision", "The name '%s' is already reserved.", newName);
                end
                after = obj.updatedRenameMappings(struct("ComponentId", {}, "Kind", {}, "OldName", {}, "NewName", {}), ...
                    componentId, "property", oldName, newName);

                % Only exclusively owned default handler names follow the component.
                states = yamada.source.CallbackSourceAnalyzer.analyze(obj, componentId);
                parentFactory = "";
                if component.ParentId ~= "", parentFactory = obj.getComponent(component.ParentId).Factory; end
                definitions = registry.getEffectiveCallbacks(component.Factory, parentFactory, component.CreationArguments);
                members = names.Members;
                code = names.Code;
                identifiers = string(regexp(code, '[A-Za-z]\w*', 'match'));
                used = [members, identifiers, newName, obj.ClassName, "createComponents", "delete", "figureDeleted"];
                for state = states(:)'
                    handler = state.HandlerName;
                    if strlength(handler) == 0, continue, end
                    if state.State ~= "editable"
                        % Extra static calls may prevent deletion without preventing a rename.
                        found = yamada.source.ComponentReference.statementOccurrences(analysis.Statements, ...
                            analysis.methodReferences(handler), handler);
                        handles = arrayfun(@(entry) entry.Handle && (~entry.Dotted || ...
                            (entry.Owner == "app" && ~entry.OwnerQualified)), found);
                        if ~any(members == handler) || nnz(handles) ~= 1 || ...
                                ~yamada.source.ComponentNameRewriter.canRenameHandler(found, code, analysis.Layout.Methods)
                            continue
                        end
                    end
                    definition = definitions(string({definitions.Path}) == state.Name);
                    stems = unique([yamada.source.ComponentNameRewriter.defaultHandler(oldName, state.Name, definition.HandlerSuffix), ...
                        yamada.source.ComponentNameRewriter.defaultHandler(oldName, state.Name)], "stable");
                    stem = "";
                    for candidate = stems
                        if handler == candidate || ~isempty(regexp(handler, "^" + candidate + "_(?:[2-9][0-9]*|1[0-9]+)$", 'once'))
                            stem = candidate; break
                        end
                    end
                    if stem == "", continue, end
                    suffix = extractAfter(handler, strlength(stem));
                    newStem = yamada.source.ComponentNameRewriter.defaultHandler(newName, state.Name, definition.HandlerSuffix);
                    newHandler = newStem + suffix;
                    number = 1;
                    while any(used(used ~= handler) == newHandler) || any(inherited == newHandler)
                        number = number + 1;
                        newHandler = newStem + "_" + number;
                    end
                    used(used == handler) = newHandler;
                    after = obj.updatedRenameMappings(after, componentId, "method", handler, newHandler);
                end
                declarations = struct("Name", {}, "Span", {});
                if ~isempty(component.SourceSpans.Declaration)
                    declarations = struct("Name", oldName, "Span", component.SourceSpans.Declaration);
                end
                [~, edits] = yamada.source.ComponentNameRewriter.rewrite(source, after, names, declarations, analysis);
                batch = yamada.source.SourcePatchBatch(source, edits);
                execution = analysis.executionIndex();
                [projected, ~] = analysis.withLiteralPatches(batch, omal.SourceStatement.empty, ...
                    [], [], zeros(size(execution.Counts)), execution, strings(1, 0), after);
            catch exception
                component.Name = oldName;
                obj.GeneratedText = previousText;
                obj.Diagnostics = previousDiagnostics;
                rethrow(exception)
            end
            sourceBefore = obj.CurrentSource;
            obj.publishIdentifierPatch(batch, projected, after, componentId, newName);
            edit = struct("Kind", "rename", "ComponentId", componentId, ...
                "OldName", oldName, "NewName", newName, "After", after, ...
                "IndexedRename", true, "StagedEdit", struct([]), ...
                "IdentifierForward", batch.Edits, "IdentifierInverse", batch.InverseEdits, ...
                "SourceForward", batch.Edits, "SourceInverse", batch.InverseEdits, ...
                "SourceBeforeId", sourceBefore.StateId, "SourceAfterId", obj.CurrentSource.StateId);
            obj.SourcePublication = true;
            cleanup = onCleanup(@() obj.endSourcePublication());
            obj.recordHistory(edit);
        end

        function applyCallbackActionCore(obj, componentId, name, action, requestedHandler)
            % applyCallbackActionCore Preflight and record a binding-plus-method edit as one history step.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                name (1, 1) string
                action (1, 1) string {mustBeMember(action, ["New", "Connect", "Disconnect"])}
                requestedHandler (1, 1) string = ""
            end

            registry = yamada.model.ComponentRegistry.current();
            try
                obj.ensureCurrentSource();
            catch exception
                failure = MException("yamada:DocumentModel:UnsafeCallbackSource", "%s", exception.message);
                throw(addCause(failure, exception));
            end
            % Validate current availability before changing any document or history state.
            % Callback commands edit bindings only; handler method bodies are never removed.
            states = obj.callbackStates(componentId);
            state = states(string({states.Name}) == name);
            if numel(state) ~= 1 || state.State == "unsupported"
                error("yamada:DocumentModel:UnsafeCallbackEdit", "The callback action is unavailable or unsafe.");
            end
            if action == "Disconnect" && state.State == "absent", return, end
            component = obj.getComponent(componentId);
            before = obj.CallbackEdits;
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
                targets = obj.callbackTargets(componentId, name);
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
                if component.ParentId ~= "", parentFactory = obj.getComponent(component.ParentId).Factory; end
                definition = registry.getEffectiveCallbacks(component.Factory, parentFactory, component.CreationArguments);
                definition = definition(string({definition.Path}) == name);
                % Reject names that collide with source members, components, or pending handlers.
                names = obj.sourceAnalysis().nameIndex();
                reserved = [string({obj.Components.Name}), string({after.HandlerName}), ...
                    names.Members, obj.ClassName, "createComponents", "delete", "figureDeleted", ...
                    string(properties("handle"))', string(methods("handle"))'];
                if ~isvarname(requestedHandler) || iskeyword(requestedHandler) || ...
                        strlength(requestedHandler) > namelengthmax || any(reserved == requestedHandler)
                    error("yamada:DocumentModel:CallbackNameCollision", "Enter a valid, unused callback method name.");
                end
                handler = requestedHandler;
                ending = string(newline);
                if obj.LineEnding == "CRLF", ending = string(sprintf("\r\n")); end
                method = yamada.source.CallbackSourceEdits.handlerText(handler, name, obj.ClassName, ending, ...
                    component.Factory == "uifigure" && name == "CloseRequestFcn", definition.CallbackSignature);
            end
            if any(action == ["New", "Connect"]) || ~isempty(original.BindingSpan)
                after(end + 1) = yamada.model.CallbackEdit(componentId, name, action, handler, method, original, obj.CurrentText, expression);
            end

            % Apply only owned callback patches; value and hierarchy validation remains valid.
            previousContext = obj.evaluationContext();
            callbackOnly = obj.currentModelIsBound();
            % A bound callback edit patches only its own binding and method.
            if callbackOnly, scope = yamada.validation.FastPathScope.enter("callback"); end %#ok<NASGU>
            obj.CallbackEdits = after;
            try
                if callbackOnly
                    [patches, diagnostics] = yamada.source.CallbackSourceEdits.build(obj);
                else
                    % Detached builders may still have primary values that need their own source edits.
                    [~, diagnostics, patches] = yamada.source.RoundTripGenerator().generate(obj);
                end
                if yamada.validation.ModelValidator.hasErrors(diagnostics)
                    error("yamada:DocumentModel:UnsafeCallbackSource", "%s", strjoin(string({diagnostics.Message}), newline));
                end
                patches = yamada.source.CallbackSourceEdits.combineInsertions(patches);
                patches = yamada.source.SourceFormatting.cleanDeletions(obj.CurrentText, patches);
                batch = yamada.source.SourcePatchBatch(obj.CurrentText, patches);
                callback = struct();
                if callbackOnly, callback = struct("Context", previousContext, "ComponentId", componentId); end
                [candidate, ~] = obj.editedSourceCandidate(batch.AfterText, batch.Edits, "", callback);
            catch exception
                obj.CallbackEdits = before;
                rethrow(exception)
            end
            beforeSource = obj.CurrentSource;
            if callbackOnly
                obj.publishCallbackSource(candidate.CurrentSource, candidate, componentId);
            else
                obj.publishPlannedSource(candidate.CurrentSource, candidate);
            end
            edit = struct("Kind", "callback", "ComponentId", componentId, "Before", before, ...
                "After", after, "DeletedHandler", state.HandlerName, "CallbackOnly", callbackOnly, "SourceForward", batch.Edits, ...
                "SourceInverse", batch.InverseEdits, "SourceBeforeId", beforeSource.StateId, "SourceAfterId", obj.CurrentSource.StateId);
            obj.SourcePublication = true; cleanup = onCleanup(@() obj.endSourcePublication());
            obj.recordHistory(edit);
        end

        function component = insertComponentCore(obj, factory, parentId, creationArguments, axesAttachment)
            % insertComponentCore Create and insert one registry-approved component variant.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                factory string
                parentId string
                creationArguments cell = {}
                axesAttachment (1,1) logical = false
            end
            arguments (Output)
                component (1, 1) yamada.model.ComponentRecord
            end

            registry = yamada.model.ComponentRegistry.current();
            obj.ensureCurrentSource();
            % Validate the factory and parent before changing document state.
            definition = registry.get(factory, creationArguments);
            isColorbar = factory == "colorbar" && axesAttachment;
            if ~isColorbar && (definition.IsRoot || definition.IsProgrammaticOnly || ...
                    definition.Category == "FigureTools" || definition.RequiresParentComponent)
                error("yamada:DocumentModel:UnsupportedInsertion", ...
                    "Factory ""%s"" is not eligible for palette insertion.", factory);
            end
            parent = obj.getComponent(parentId);
            if isempty(parent)
                error("yamada:DocumentModel:UnknownParent", ...
                    "Parent component ID ""%s"" does not exist.", parentId);
            end
            if ~yamada.model.SubtreePlacementPlanner.accepts(obj, parent, definition)
                error("yamada:DocumentModel:InvalidInsertionParent", ...
                    "Factory ""%s"" cannot be inserted under ""%s"".", ...
                    factory, parent.Factory);
            end

            % Choose a stable MATLAB property name and safe initial geometry.
            baseName = obj.displayName(factory);
            if isColorbar, baseName = definition.DisplayName; end
            name = obj.uniqueComponentName(baseName);
            component = yamada.model.ComponentRecord(yamada.model.ComponentRecord.newId(), name, ...
                definition.Factory, definition.DeclaredType, "generated");
            component.CreationArguments = definition.CreationArguments;
            effectiveProperties = registry.getEffectiveProperties(definition.Factory, parent.Factory, ...
                definition.CreationArguments);
            effectivePaths = string({effectiveProperties([effectiveProperties.IsEditable]).Path});
            if any(effectivePaths == "Layout.Row")
                component.setProperty("Layout.Row", 1);
            end
            if any(effectivePaths == "Layout.Column")
                component.setProperty("Layout.Column", 1);
            end
            if any(effectivePaths == "Position")
                component.setProperty("Position", obj.nextAbsolutePosition(parent, definition.DefaultSize));
            end
            [base, staged] = obj.prepareStagedLiterals();
            candidate = base.structuralCandidate(); candidate.addComponent(component, parentId);
            edits = yamada.source.RoundTripGenerator().componentInsertionEdits(candidate, component);
            batch = yamada.source.SourcePatchBatch(base.CurrentText, edits);
            [candidate, state] = base.prepareComponentPublication(candidate, batch, component.Name, "", obj);
            frozen = yamada.model.SubtreeSnapshot(candidate, component.Id, false);
            inserted = frozen.materialize(); component = inserted(1);
            before = obj.CurrentSource; beforeChildren = parent.Children;
            obj.addComponentAt(component, parentId, numel(obj.Components) + 1);
            obj.publishParsedSource(state, candidate, true);
            combined = batch;
            if ~isempty(staged), combined = obj.sourceDifference(before.Text, state.Text); end
            edit = struct("Kind", "source-subtree-insert", "ParentId", parentId, ...
                "Snapshot", frozen, "InsertedComponents", inserted, "BeforeChildren", beforeChildren, "AfterChildren", parent.Children, ...
                "SourceForward", combined.Edits, "SourceInverse", combined.InverseEdits, ...
                "ComponentForward", batch.Edits, "ComponentInverse", batch.InverseEdits, "StagedEdit", staged, ...
                "SourceBeforeId", before.StateId, "SourceAfterId", obj.CurrentSource.StateId);
            obj.SourcePublication = true; cleanup = onCleanup(@() obj.endSourcePublication());
            obj.recordHistory(edit);
        end

        function reparentSubtreeCore(obj, id, parentId, measuredPosition, targetCell, targetPosition)
            % reparentSubtreeCore Move a complete subtree with stable identities and one history step.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                id (1, 1) string
                parentId (1, 1) string
                measuredPosition double {mustBeFinite} = []
                targetCell double {mustBeFinite} = []
                targetPosition double {mustBeFinite} = []
            end

            % Unexpanded execution cannot establish safe hierarchy or placement changes.
            if yamada.model.PropertyStateResolver.hasUnresolvedExecution(obj)
                error("yamada:DocumentModel:UnsafeSubtreeEdit", ...
                    "Unresolved initialization effects prevent proving subtree relocation safety.");
            end
            % Resolve a side-effect-free placement plan before preparing candidate data.
            snapshot = yamada.model.SubtreeSnapshot(obj, id);
            ids = string({snapshot.Records.Id});
            try
                plan = yamada.model.SubtreePlacementPlanner.prepare(obj, snapshot, parentId, ids, ...
                    measuredPosition, [0 0], targetCell, targetPosition, true);
            catch exception
                error("yamada:DocumentModel:UnsafeSubtreeEdit", "%s", string(exception.message));
            end
            obj.ensureCurrentSource();
            root = obj.getComponent(id);
            sameParent = root.ParentId == parentId;
            if sameParent && (~root.isReleaseUnavailable() || (isempty(targetCell) && isempty(targetPosition))), return, end
            oldParent = obj.getComponent(root.ParentId);
            newParent = obj.getComponent(parentId);
            beforeParents = struct("Id", {oldParent.Id, newParent.Id}, ...
                "Children", {oldParent.Children, newParent.Children});
            beforeComponents = obj.Components;
            beforePending = obj.PendingEdits;
            candidate = obj.structuralCandidate();
            candidateRoot = candidate.getComponent(id);
            candidateOldParent = candidate.getComponent(root.ParentId);
            candidateNewParent = candidate.getComponent(parentId);
            if ~sameParent
                candidateOldParent.removeChild(id);
                candidateNewParent.addChild(id);
            end
            candidateRoot.ParentId = parentId;
            for change = plan.Changes
                if change.Remove
                    candidateRoot.removeProperty(change.Path);
                else
                    existing = candidateRoot.getProperty(change.Path);
                    if candidateRoot.isReleaseUnavailable() && ~isempty(existing)
                        settings = candidateRoot.getSettings(change.Path);
                        record = settings(end).toStruct();
                        record.Location.IsEditable = true;
                        existing.applySourceSetting(yamada.model.PropertySetting(record.Path, record.Value, record.Location));
                    end
                    candidateRoot.setProperty(change.Path, change.Value);
                end
            end

            % Derive generation order from the complete changed hierarchy.
            hierarchy = yamada.model.SubtreeSnapshot(candidate, candidate.RootComponentId);
            orderedIds = string({hierarchy.Records.Id});
            currentIds = string({candidate.Components.Id});
            [~, indices] = ismember(orderedIds, currentIds);
            candidate.Components = candidate.Components(indices);
            try
                if sameParent
                    % A move within one parent patches placement literals in place.
                    sourcePatches = struct("Start", {}, "End", {}, "Text", {});
                    for change = plan.Changes
                        settings = root.getSettings(change.Path);
                        if change.Remove || isempty(settings) || isempty(settings(end).ValueSpan)
                            error("yamada:DocumentModel:UnsafeSubtreeEdit", "This move requires explicit owned placement literals.");
                        end
                        span = settings(end).ValueSpan;
                        sourcePatches(end + 1) = struct("Start", span.StartOffset, "End", span.EndOffset, ...
                            "Text", omal.LiteralEncoder.encode(change.Value)); %#ok<AGROW>
                    end
                    batch = yamada.source.SourcePatchBatch(obj.CurrentText, sourcePatches);
                    if batch.AfterText == obj.CurrentText, return, end
                    [placedDocument, ~] = candidate.editedSourceCandidate(batch.AfterText, sourcePatches);
                elseif obj.currentModelIsBound() && all(arrayfun(@yamada.model.SourceOwnership.hasSource, snapshot.Records))
                    candidate.PendingEdits{end + 1} = struct("Kind", "reparent-subtree", "OriginalRecords", snapshot.Records);
                    [sourcePatches, ~, placedDocument] = yamada.source.SubtreeReparentSourceEdits.build(candidate);
                else
                    candidate.PendingEdits{end + 1} = struct("Kind", "reparent-subtree", "OriginalRecords", snapshot.Records);
                    [text, diagnostics, sourcePatches] = yamada.source.RoundTripGenerator().generate(candidate);
                    if yamada.validation.ModelValidator.hasErrors(diagnostics)
                        error("yamada:DocumentModel:UnsafeSubtreeEdit", "%s", strjoin(string({diagnostics.Message}), newline));
                    end
                    [placedDocument, ~] = candidate.editedSourceCandidate(text, sourcePatches);
                end
                if isempty(placedDocument)
                    error("yamada:DocumentModel:UnsafeSubtreeEdit", "The relocation plan did not produce a source candidate.");
                end
            catch exception
                error("yamada:DocumentModel:UnsafeSubtreeEdit", "%s", string(exception.message));
            end
            source = placedDocument.CurrentText; diagnostics = placedDocument.Diagnostics;
            afterSnapshot = yamada.model.SubtreeSnapshot(placedDocument, id);
            afterRoot = afterSnapshot.Records(1);
            afterParents = struct("Id", {oldParent.Id, newParent.Id}, ...
                "Children", {candidateOldParent.Children, candidateNewParent.Children});
            currentIds = string({obj.Components.Id});
            [~, indices] = ismember(orderedIds, currentIds);
            afterComponents = obj.Components(indices);

            % Apply only validated changes, retaining existing component handles.
            obj.applySubtreeReparentState(id, afterRoot, afterParents, afterComponents, candidate.PendingEdits);
            obj.GeneratedText = source;
            obj.Diagnostics = diagnostics;
            obj.recordHistory(struct("Kind", "subtree-reparent", "RootId", id, ...
                "BeforeRoot", snapshot.Records(1), "AfterRoot", afterRoot, ...
                "BeforeParents", beforeParents, "AfterParents", afterParents, ...
                "BeforeComponents", beforeComponents, "AfterComponents", afterComponents, ...
                "BeforePending", {beforePending}, "AfterPending", {candidate.PendingEdits}), source, placedDocument, sourcePatches);
        end

        function undoCore(obj)
            % undoCore Reverse the most recent document edit.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            if ~obj.canUndo()
                error("yamada:DocumentModel:NoUndo", "There is no edit to undo.");
            end
            edit = obj.History{obj.HistoryIndex};
            obj.assertHistorySource(edit, false);
            if any(edit.Kind == ["source-subtree-insert", "source-subtree-delete"])
                obj.applyComponentHistory(edit, false);
            elseif edit.Kind == "rename" && isfield(edit, "IndexedRename")
                obj.applyIdentifierHistory(edit, false);
            elseif edit.Kind == "source-property"
                obj.applySourcePropertyHistory(edit, false);
            elseif edit.Kind == "source-property-batch"
                obj.applySourceBatchHistory(edit, false);
            else
                obj.SourcePublication = isfield(edit, "SourceForward");
                cleanup = onCleanup(@() obj.endSourcePublication());
                obj.applyHistory(edit, false);
                obj.restoreHistorySource(edit, false);
            end
            obj.HistoryIndex = obj.HistoryIndex - 1;
            obj.IsDirty = ~(obj.HasSavedHistoryCheckpoint && ...
                obj.HistoryIndex == obj.SavedHistoryIndex);
        end

        function redoCore(obj)
            % redoCore Reapply the next edit in the document history.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            if ~obj.canRedo()
                error("yamada:DocumentModel:NoRedo", "There is no edit to redo.");
            end
            edit = obj.History{obj.HistoryIndex + 1};
            obj.assertHistorySource(edit, true);
            if any(edit.Kind == ["source-subtree-insert", "source-subtree-delete"])
                obj.applyComponentHistory(edit, true);
            elseif edit.Kind == "rename" && isfield(edit, "IndexedRename")
                obj.applyIdentifierHistory(edit, true);
            elseif edit.Kind == "source-property"
                obj.applySourcePropertyHistory(edit, true);
            elseif edit.Kind == "source-property-batch"
                obj.applySourceBatchHistory(edit, true);
            else
                obj.SourcePublication = isfield(edit, "SourceForward");
                cleanup = onCleanup(@() obj.endSourcePublication());
                obj.applyHistory(edit, true);
                obj.restoreHistorySource(edit, true);
            end
            obj.HistoryIndex = obj.HistoryIndex + 1;
            % Redo remains conservatively dirty even when it revisits a save point.
            obj.IsDirty = true;
        end

        function changes = commitPropertyChangesCore(obj, componentId, changes)
            % commitPropertyChangesCore Run the body of commitPropertyChanges inside its transaction.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                changes (1, :) struct
            end
            arguments (Output)
                changes (1, :) struct
            end

            changes = obj.restateDependentChanges(componentId, changes);
            obj.setPropertyCore(componentId, changes);
            obj.validatePropertyCommit();
        end

        function entries = setPropertyCore(obj, componentId, changes)
            % setPropertyCore Apply one preflighted property batch as a single undoable edit.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                changes (1, :) struct
            end
            arguments (Output)
                entries yamada.model.PropertyEntry
            end

            % Preflight every target before changing any component property.
            component = obj.getComponent(componentId);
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
            changes = obj.withAutomaticModes(component, changes);
            changes = obj.onOffInSourceStyle(component, changes);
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
                    historyChanges(index).TargetSettingId = obj.propertySettingId(entry);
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
            requested = changes;
            historyChanges(unchanged) = [];
            changes(unchanged) = [];
            implied(unchanged) = [];
            shadow = yamada.model.DocumentModel.empty;
            if ~isempty(changes), shadow = obj.beginShadow(); end
            if ~isempty(changes) && obj.tryImmediateProperties(componentId, requested)
                obj.finishShadow(shadow, @(copy) copy.setProperty(componentId, inputChanges));
                entries = yamada.model.PropertyEntry.empty;
                for path = string({changes.Path}), entries(end + 1) = component.getProperty(path); end %#ok<AGROW>
                return
            end
            % A call-implied value that needs the wider proof becomes an ordinary pending value;
            % its call stays in source, and Undo restores the implied entry itself.
            if ~isempty(changes)
                obj.preflightPropertyChanges(componentId, requested);
            else
                states = obj.getEffectivePropertyStates(componentId);
                obj.assertRequestedStates(states, requested);
            end

            % Record each change before applying it, so a failure part-way through any change
            % reverses through the same history path as Undo.
            entries = yamada.model.PropertyEntry.empty;
            partial = struct("Kind", "property-batch", "ComponentId", componentId, ...
                "Changes", historyChanges([]));
            try
                for index = 1:numel(changes)
                    % An unfinished change has no new setting to verify on reversal.
                    recorded = historyChanges(index);
                    recorded.TargetSettingId = 0;
                    partial.Changes(end + 1) = recorded;
                    if implied(index), component.removeProperty(historyChanges(index).Path); end
                    entries(end + 1) = component.setProperty( ...
                        historyChanges(index).Path, historyChanges(index).NewValue); %#ok<AGROW>
                    historyChanges(index).TargetSettingId = obj.propertySettingId(entries(end));
                    partial.Changes(end).TargetSettingId = historyChanges(index).TargetSettingId;
                end
            catch exception
                obj.applyHistory(partial, false);
                rethrow(exception)
            end
            if ~isempty(historyChanges)
                obj.recordHistory(struct("Kind", "property-batch", ...
                    "ComponentId", componentId, "Changes", historyChanges));
            end
        end

        function resetSourceInput(obj)
            % resetSourceInput Invalidate derived revisions after an explicit input replacement.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            obj.CurrentSource = yamada.model.CurrentSourceState.empty;
            obj.HasPublishedInputStamp = false;
        end

        function ensureCurrentSource(obj)
            % ensureCurrentSource Emit the initial canonical source once before the first user mutation.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            obj.SourceTracking = true;
            if ~isempty(obj.CurrentSource)
                obj.discardUnownedReadOnlyInputs();
                return
            end
            if strlength(obj.OriginalText) > 0
                obj.CurrentSource = yamada.model.CurrentSourceState(obj.OriginalText, obj.sourceAnalysis());
            else
                previousDiagnostics = obj.Diagnostics;
                previousText = obj.GeneratedText;
                % A new document generates its first source once, even inside a fast command.
                fallback = yamada.validation.FastPathScope.allowFallback("initial-source");
                [text, diagnostics] = yamada.source.NewAppGenerator().generate(obj);
                clear fallback
                obj.Diagnostics = previousDiagnostics;
                obj.GeneratedText = previousText;
                if yamada.validation.ModelValidator.hasErrors(diagnostics)
                    error("yamada:DocumentModel:UnsafeInitialSource", "%s", strjoin(string({diagnostics.Message}), newline));
                end
                obj.publishInitialGeneratedSource(text, diagnostics);
            end
        end

        function publishInitialGeneratedSource(obj, text, diagnostics)
            % publishInitialGeneratedSource Bind trusted initial output to the existing model without whole-source parsing.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                text (1, 1) string
                diagnostics yamada.model.Diagnostic
            end

            % Match generated declarations and factories against known component identities.
            registry = yamada.model.ComponentRegistry.current();
            state = yamada.model.CurrentSourceState(text);
            analysis = state.Analysis;
            candidate = obj.structuralCandidate();
            candidate.SourceTracking = true;
            candidate.publishCurrentSource(state);
            statements = analysis.Statements;
            texts = string({statements.Text});
            for component = candidate.Components
                declaration = find(startsWith(texts, component.Name + " "));
                creation = find(arrayfun(@(text) yamada.source.ComponentReference.creationTargetText(text) == component.Name, texts));
                assert(isscalar(declaration) && isscalar(creation), ...
                    "yamada:DocumentModel:UnsafeInitialSource", "Initial output needs unique declarations and factories.");
                component.SourceSpans = struct("Declaration", statements(declaration).Span, "Creation", statements(creation).Span);
                definition = registry.get(component.Factory, component.CreationArguments);
                [~, ~, settings, ~, supported] = yamada.source.PropertySettingSyntax.factory(statements(creation), definition, state.StateId);
                assert(supported, "yamada:DocumentModel:UnsafeInitialSource", "Initial factory syntax must match the known model.");
                % Seed constructor occurrence counts before compiling initialization sequences.
                for setting = settings, component.recordSetting(setting); end
            end

            % Reuse the same emitted-token binder and validation proof as component insertion.
            execution = yamada.model.SourceSettingRebinder.executionSequences(candidate, state, ...
                yamada.source.SourcePatchBatch(text));
            obj.inputStamp();
            obj.SettingStore.reserveAfter(candidate.SettingStore);
            candidate.bindInsertedComponents(statements, string({candidate.Components.Name}), analysis, state, obj);
            trace = execution.Trace;
            candidate.Metadata.SourceSnapshotId = state.StateId;
            candidate.Metadata.InitializationContext = struct("Order", trace.Order, "Certain", trace.Certain, ...
                "Returns", trace.Returns, "Layout", analysis.Layout);
            candidate.Metadata.HasUnresolvedInitialization = false;
            candidate.Diagnostics = diagnostics;
            yamada.model.SourceEffectSummary.refresh(candidate);
            candidate.publishCurrentSource(state);
            diagnostics = candidate.validatePropertyCommit();
            if yamada.validation.ModelValidator.hasErrors(diagnostics)
                error("yamada:DocumentModel:UnsafeInitialSource", "%s", strjoin(string({diagnostics.Message}), newline));
            end
            obj.publishParsedSource(state, candidate, true);
        end

        function discardUnownedReadOnlyInputs(obj)
            % discardUnownedReadOnlyInputs Omit legacy builder requests that never owned writable source.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            registry = yamada.model.ComponentRegistry.current();
            for component = obj.Components
                if component.isReleaseUnavailable() || ~registry.contains(component.Factory), continue, end
                for entry = component.Properties
                    if entry.Origin ~= "generated" || ~isempty(entry.SourceSpan), continue, end
                    settings = component.getSettings(entry.Path);
                    if any(string({settings.Method}) ~= "generated"), continue, end
                    if registry.isReadOnlyProperty(component.Factory, entry.Path, component.CreationArguments)
                        component.removeProperty(entry.Path);
                    end
                end
            end
        end

        function result = currentModelIsBound(obj)
            % currentModelIsBound Keep staged builder changes out of the already-published literal fast path.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = false;
            if ~isempty(obj.PendingEdits) || ~isempty(obj.CallbackEdits), return, end
            for component = obj.Components
                if isempty(component.SourceSpans.Creation) || any(string({component.Settings.Method}) == "generated"), return, end
                for entry = component.Properties
                    if ~isfield(entry.Metadata, "SourceSettingId"), return, end
                    settings = component.getSettings(entry.Path);
                    index = find(string({settings.Id}) == string(entry.Metadata.SourceSettingId), 1);
                    if isempty(index), return, end
                    setting = settings(index);
                    if setting.IsEditable && (setting.ValueKind ~= entry.ValueKind || ...
                            (entry.ValueKind == "literal" && ~isequaln(setting.LiteralValue, entry.LiteralValue)))
                        return
                    end
                end
            end
            result = true;
        end

        function result = tryImmediateProperties(obj, id, changes)
            % tryImmediateProperties Prove local literals and publish source, bindings and history as one edit.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                id (1, 1) string
                changes (1, :) struct
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = false;
            if obj.ShadowReplay, return, end
            % Whole-document work below needs a declared fallback.
            scope = yamada.validation.FastPathScope.enter("property"); %#ok<NASGU>
            obj.ensureCurrentSource();
            if ~obj.currentModelIsBound(), return, end
            component = obj.getComponent(id);
            previousContext = obj.evaluationContext();
            carryValidation = ~isempty(obj.Validation) && obj.Validation.isComplete(obj);
            previousDiagnostics = yamada.model.Diagnostic.empty;
            if carryValidation, previousDiagnostics = obj.Validation.Diagnostics; end
            beforeSettings = component.Settings;
            before = obj.CurrentSource;
            if isfield(obj.Metadata, "SourceSnapshotText") && obj.Metadata.SourceSnapshotText ~= before.Text
                error("yamada:DocumentModel:UnsafePropertyEdit", "The input source changed without parsing.");
            end
            try
                prepared = yamada.model.SourceLiteralTransaction(obj, before, id, changes);
            catch exception
                if startsWith(string(exception.identifier), "omal:LiteralEncoder:") || ...
                        (string(exception.identifier) == "yamada:SourceLiteralTransaction:InvalidValue" && ...
                        all(ismember(string({changes.Path}), string({beforeSettings.Path}))))
                    error("yamada:DocumentModel:UnsafePropertyEdit", "%s", exception.message);
                end
                if any(string(exception.identifier) == ["yamada:SourceLiteralTransaction:WiderProof", "yamada:SourceLiteralTransaction:InvalidValue", ...
                        "yamada:SourceSettingRebinder:NeedsModelParse", "yamada:PropertyInsertionPlanner:UnsafePlacement"])
                    return
                end
                rethrow(exception)
            end
            % Restated dependents belong to this edit's request, its invalidation and its history.
            changes = prepared.Changes;
            prepared.applyModel(obj, before);
            obj.publishCurrentSource(prepared.AfterSource);
            [updates, token] = prepared.inputProjection();
            currentContext = yamada.model.EvaluationContext.projectSource(obj, previousContext, ...
                updates, id, string({changes.Path}), token);
            obj.Evaluation = currentContext;
            if prepared.CanReuseStates
                currentContext.inheritLiteralStates(previousContext, id, prepared.Batch, prepared.CanPreserveDocumentStates);
            end
            if prepared.CanReuseEligibility
                currentContext.inheritEligibility(previousContext);
            end
            validation = prepared.validationResult();
            if isfield(validation, "Plan")
                obj.adoptPlannedResult(validation.Plan, currentContext);
            elseif isfield(validation, "Proof") && obj.adoptValidationProof(validation.Proof, currentContext)
                % The exact complete candidate already supplied every dependency-scoped state.
            elseif validation.Ready
                currentContext.remember("states:" + id, struct("Definitions", validation.Definitions, ...
                    "States", validation.States, "Diagnostics", validation.StateDiagnostics));
                obj.Validation = yamada.model.ValidationReuse(obj, currentContext, validation.Diagnostics);
                obj.Diagnostics = validation.Diagnostics;
            elseif carryValidation && prepared.CanReuseStates
                pending = component.Name;
                if all(ismember(string({changes.Path}), string({beforeSettings.Path})))
                    % Existing owned slots need no second check after their finite local proof.
                    pending = strings(1, 0);
                end
                obj.Validation = yamada.model.ValidationReuse(obj, currentContext, ...
                    yamada.model.SourceLocationUpdate.relocateDiagnostics(previousDiagnostics, prepared.Batch), pending);
            end
            edit = struct("Kind", "source-property", "ComponentId", id, "Changes", changes, ...
                "SettingIdentities", yamada.model.SourcePropertyHistory.capture(beforeSettings, component.Settings, string({changes.Path}), ...
                yamada.model.SourcePropertyHistory.namedSettings(changes)), ...
                "Insertions", prepared.Placements, ...
                "SourceForward", prepared.Batch.Edits, "SourceInverse", prepared.Batch.InverseEdits, ...
                "SourceBeforeId", before.StateId, "SourceAfterId", obj.CurrentSource.StateId);
            obj.SourcePublication = true;
            cleanup = onCleanup(@() obj.endSourcePublication());
            obj.recordHistory(edit);
            result = true;
        end

        function result = tryImmediatePropertyBatch(obj, changes)
            % tryImmediatePropertyBatch Publish multiple literal owners as one exact-source and history transaction.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                changes (1, :) struct
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = false;
            if obj.ShadowReplay, return, end
            % Whole-document work below needs a declared fallback.
            scope = yamada.validation.FastPathScope.enter("property-batch"); %#ok<NASGU>
            obj.ensureCurrentSource();
            if ~obj.currentModelIsBound(), return, end
            before = obj.CurrentSource;
            ids = unique(string({changes.ComponentId}), "stable");
            beforeSettings = cell(1, numel(ids));
            for index = 1:numel(ids), beforeSettings{index} = obj.getComponent(ids(index)).Settings; end
            try
                prepared = yamada.model.SourceLiteralBatchTransaction(obj, before, changes);
            catch exception
                if any(string(exception.identifier) == ["yamada:SourceLiteralTransaction:WiderProof", ...
                        "yamada:SourceLiteralTransaction:InvalidValue", "yamada:SourceSettingRebinder:NeedsModelParse", ...
                        "yamada:PropertyInsertionPlanner:UnsafePlacement"])
                    return
                end
                rethrow(exception)
            end
            prepared.applyModel(obj, before);
            obj.publishCurrentSource(prepared.AfterSource);
            validation = prepared.validationResult();
            if isfield(validation, "Plan")
                obj.adoptPlannedResult(validation.Plan);
            elseif ~obj.adoptValidationProof(validation.Proof)
                context = obj.evaluationContext();
                for owner = validation.Owners
                    context.remember("states:" + owner.ComponentId, struct("Definitions", owner.Definitions, ...
                        "States", owner.States, "Diagnostics", yamada.model.Diagnostic.empty));
                end
                obj.Validation = yamada.model.ValidationReuse(obj, context, validation.Diagnostics);
            end
            owners = struct("ComponentId", {}, "Changes", {}, "SettingIdentities", {}, "Insertions", {});
            for index = 1:numel(prepared.Specs)
                spec = prepared.Specs(index); component = obj.getComponent(spec.ComponentId);
                identities = yamada.model.SourcePropertyHistory.capture(beforeSettings{index}, component.Settings, string({spec.Changes.Path}), ...
                    yamada.model.SourcePropertyHistory.namedSettings(spec.Changes));
                owners(end + 1) = struct("ComponentId", spec.ComponentId, "Changes", spec.Changes, ...
                    "SettingIdentities", identities, "Insertions", spec.Placements); %#ok<AGROW>
            end
            edit = struct("Kind", "source-property-batch", "Changes", changes, "Owners", owners, ...
                "SourceForward", prepared.Batch.Edits, "SourceInverse", prepared.Batch.InverseEdits, ...
                "SourceBeforeId", before.StateId, "SourceAfterId", obj.CurrentSource.StateId);
            obj.SourcePublication = true; cleanup = onCleanup(@() obj.endSourcePublication());
            obj.recordHistory(edit); result = true;
        end

        function ready = hasCurrentValidation(obj)
            % hasCurrentValidation Require a fully checked baseline for carrying unrelated validation through a local patch.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                ready (1, 1) logical
            end
            ready = ~isempty(obj.Validation) && obj.Validation.isComplete(obj) && obj.Validation.isTracked();
        end

        function carryHistoryValidation(obj, previous, ready, diagnostics, batch, changes)
            % carryHistoryValidation Check changed dependency scopes and preserve the proven unrelated document baseline.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                previous (1, 1) yamada.model.EvaluationContext
                ready (1, 1) logical
                diagnostics yamada.model.Diagnostic
                batch (1, 1) yamada.source.SourcePatchBatch
                changes (1, :) struct
            end
            if ~ready, return, end
            registry = yamada.model.ComponentRegistry.current(); context = obj.evaluationContext();
            ids = unique(string({changes.ComponentId}), "stable");
            if isscalar(ids)
                component = obj.getComponent(ids); parent = obj.getComponent(component.ParentId); parentFactory = "";
                if ~isempty(parent), parentFactory = parent.Factory; end
                definitions = registry.getEffectiveProperties(component.Factory, parentFactory, component.CreationArguments);
                paths = string({changes.Path}); localPaths = yamada.model.PropertyStateResolver.ownerLocalPaths(definitions);
                local = all(ismember(paths, localPaths));
                for path = paths
                    definition = definitions([definitions.Path] == path);
                    local = local && (isempty(component.Children) || ...
                        (~definition.AbsoluteGeometryImpact && definition.GridGeometryImpact ~= "required"));
                end
                [baseline, found] = previous.lookup("states:" + ids);
                if local && found && isequaln(baseline.Definitions, definitions)
                    context.inheritLiteralStates(previous, ids, batch, true);
                    [states, stateDiagnostics] = yamada.model.PropertyStateResolver.resolve(component, definitions, obj);
                    if isempty(stateDiagnostics)
                        try
                            result = yamada.validation.ModelValidator.prepareIndependentProperties(component, definitions, ...
                                states, baseline.States, paths, diagnostics, batch);
                        catch exception
                            if string(exception.identifier) ~= "yamada:SourceLiteralTransaction:InvalidValue", rethrow(exception), end
                            result = struct("Ready", false);
                        end
                        if result.Ready
                            context.rememberValidatedStates(ids, struct("Definitions", definitions, "States", result.States, ...
                                "Diagnostics", result.StateDiagnostics));
                            obj.Validation = yamada.model.ValidationReuse(obj, context, result.Diagnostics);
                            obj.Diagnostics = result.Diagnostics;
                            return
                        end
                    end
                end
            end
            % Replayed primary changes use the same bounded accepted-input checks.
            obj.finishPlannedValidation(yamada.model.EvaluationBaseline(previous), ids, batch);
        end

        function adopted = adoptValidationProof(obj, proof, context)
            % adoptValidationProof Publish independent proven values only after exact source, input and catalog joins.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                proof yamada.model.DocumentValidationProof
                context yamada.model.EvaluationContext = yamada.model.EvaluationContext.empty
            end
            arguments (Output)
                adopted (1, 1) logical
            end
            adopted = false;
            if isempty(proof), return, end
            [clock, revision, tracked] = obj.inputStamp(); if ~tracked, return, end
            [owners, diagnostics, ready] = proof.rebind(obj);
            if ~ready, return, end
            if isempty(context), context = yamada.model.EvaluationContext.fromValidated(obj); end
            if ~context.matches(obj), return, end
            [currentClock, currentRevision, currentTracked] = obj.inputStamp();
            if ~currentTracked || currentClock ~= clock || currentRevision ~= revision, return, end
            for owner = owners, context.rememberValidatedStates(owner.ComponentId, owner.Resolved); end
            obj.Evaluation = context; obj.Validation = yamada.model.ValidationReuse(obj, context, diagnostics);
            obj.Diagnostics = diagnostics; adopted = true;
        end

        function endSourcePublication(obj)
            % endSourcePublication Release the internal commit barrier even if history publication fails.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            obj.SourcePublication = false;
        end

        function publishCurrentSource(obj, state)
            % publishCurrentSource Retain one exact current source and retire command-local generation intentions.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                state (1, 1) yamada.model.CurrentSourceState
            end
            obj.PlannedValidation = false;
            obj.CurrentSource = state;
            obj.SourceAnalysisData = state.Analysis;
            obj.GeneratedText = state.Text;
            obj.PendingEdits = {};
            obj.CallbackEdits = yamada.model.CallbackEdit.empty;
            % A changed source advanced the input token above, so reads reject validation of the old one.
            obj.Metadata.SourceSnapshotText = state.Text;
            [clock, revision] = obj.inputStamp();
            obj.SourceInputRevision = revision;
            obj.HasPublishedInputStamp = true;
            assert(~isempty(clock));
        end

        function publishParsedSource(obj, state, parsed, requirePrepared)
            % publishParsedSource Adopt a broader proof while preserving live component and occurrence identities.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                state (1, 1) yamada.model.CurrentSourceState
                parsed yamada.model.DocumentModel = yamada.model.DocumentModel.empty
                requirePrepared (1, 1) logical = false
            end
            if requirePrepared && ~isempty(parsed) && parsed.PlannedValidation && parsed.CurrentText == state.Text && ...
                    parsed.hasCurrentValidation()
                obj.publishPlannedSource(state, parsed); return
            end
            % A command-local candidate is reusable only while its exact complete source proof still holds.
            if isempty(parsed) || ~isscalar(parsed) || parsed.CurrentText ~= state.Text || ...
                    ~parsed.hasCurrentValidation() || ~parsed.currentModelIsBound()
                assert(~requirePrepared, "yamada:DocumentModel:InvalidPreparedSource", ...
                    "An indexed structural publication requires its existing complete model proof.");
                [parsed, diagnostics] = obj.parseSource(state.Text);
            else
                diagnostics = parsed.Validation.Diagnostics;
            end
            if yamada.validation.ModelValidator.hasErrors(diagnostics)
                error("yamada:DocumentModel:UnsafeSourceCommit", "%s", strjoin(string({diagnostics.Message}), newline));
            end
            % Internal reparses do not run the Open-time release inference.
            if isfield(obj.Metadata, "SourceReleaseDiagnostic") && ~isfield(parsed.Metadata, "SourceReleaseDiagnostic")
                releaseDiagnostic = obj.Metadata.SourceReleaseDiagnostic;
                parsed.Metadata.SourceReleaseDiagnostic = releaseDiagnostic;
                parsed.Diagnostics = [releaseDiagnostic parsed.Diagnostics];
                parsed.finishParsedSource([releaseDiagnostic diagnostics], true);
            end
            assert(numel(parsed.Components) == numel(obj.Components), ...
                "yamada:DocumentModel:SourceComponentMismatch", "Current source must retain the committed component set.");
            % Validate the complete join before changing any live record.
            for component = obj.Components
                other = parsed.getComponentByName(component.Name);
                assert(~isempty(other) && component.Factory == other.Factory);
            end
            for component = obj.Components
                other = parsed.getComponentByName(component.Name);
                settings = other.Settings;
                for index = 1:numel(settings)
                    setting = settings(index);
                    previous = component.Settings(string({component.Settings.Path}) == setting.Path & ...
                        string({component.Settings.Method}) == setting.Method);
                    ordinal = nnz(string({settings(1:index).Path}) == setting.Path & ...
                        string({settings(1:index).Method}) == setting.Method);
                    if ordinal <= numel(previous)
                        record = setting.toStruct();
                        record.Location.Id = previous(ordinal).Id;
                        record.Location.SourceSnapshotId = previous(ordinal).SourceSnapshotId;
                        record.Location.StatementId = previous(ordinal).StatementId;
                        record.Location.InitializationScopeId = previous(ordinal).InitializationScopeId;
                        settings(index) = yamada.model.PropertySetting(record.Path, record.Value, record.Location);
                    elseif ~requirePrepared || setting.Id <= 0
                        settings(index) = setting.withIdentity(yamada.model.SettingIdAllocator.temporary(), setting.SourceSnapshotId);
                    end
                end
                settings = obj.canonicalizeSettings(settings);
                component.SourceSpans = other.SourceSpans;
                component.Metadata = other.Metadata;
                component.synchronizeSourceSettings(settings, other.CreationArguments);
            end
            obj.Diagnostics = parsed.Diagnostics;
            obj.UnknownRegions = parsed.UnknownRegions;
            obj.Metadata = parsed.Metadata;
            obj.publishCurrentSource(state.withAnalysis(parsed.sourceAnalysis()));
            obj.adoptValidationProof(parsed.captureValidationProof());
        end

        function previous = planBaseline(obj)
            % planBaseline Read the last accepted source state while a command's semantic delta is being prepared.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                previous (1, 1) yamada.model.EvaluationBaseline
            end
            previous = obj.PlanBaseline;
            if obj.hasCurrentValidation() || isempty(previous)
                context = obj.Evaluation;
                if isempty(context), context = obj.evaluationContext(); end
                previous = yamada.model.EvaluationBaseline(context);
            end
        end

        function diagnostics = finishPlannedValidation(obj, previous, changed, batch)
            % finishPlannedValidation Check an edit's accepted inputs and retain unrelated diagnostics and states.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                previous (1, 1) yamada.model.EvaluationBaseline
                changed (1, :) string
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
            end
            registry = yamada.model.ComponentRegistry.current();
            scope = previous.editScope(obj, changed);
            [token, ~] = previous.revisionToken();
            if token.Registry ~= registry
                scope.Checked = string({obj.Components.Id}); scope.Invalidated = scope.Checked;
            end
            context = obj.evaluationContext();
            context.inheritPlannedStates(previous, scope.Invalidated, batch);
            checked = yamada.validation.ModelValidator.validateOwners(obj, scope.Checked);
            retained = obj.Diagnostics;
            if ~isempty(retained)
                retained = retained(~ismember(string({retained.ComponentId}), scope.Checked) & ...
                    ismember(string({retained.ComponentId}), ["" string({obj.Components.Id})]));
            end
            diagnostics = [retained checked]; obj.Diagnostics = diagnostics;
            obj.Evaluation = context; obj.Validation = yamada.model.ValidationReuse(obj, context, diagnostics);
            obj.PlannedValidation = true; obj.PlannedScope = scope;
        end

        function plan = plannedResult(obj)
            % plannedResult Export independent cached values and diagnostics for an already accepted source plan.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                plan (1, 1) struct
            end
            plan = struct("States", obj.Evaluation.stateValues(), "Diagnostics", obj.Diagnostics, ...
                "Scope", obj.PlannedScope);
        end

        function adoptPlannedResult(obj, plan, context)
            % adoptPlannedResult Bind independent plan values to this exact post-edit input revision.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                plan (1, 1) struct
                context yamada.model.EvaluationContext = yamada.model.EvaluationContext.empty
            end
            if isempty(context), context = yamada.model.EvaluationContext.fromValidated(obj); end
            for owner = plan.States, context.rememberValidatedStates(owner.ComponentId, owner.Resolved); end
            obj.Evaluation = context; obj.Validation = yamada.model.ValidationReuse(obj, context, plan.Diagnostics);
            obj.Diagnostics = plan.Diagnostics; obj.PlannedValidation = true; obj.PlannedScope = plan.Scope;
        end

        function publishPlannedSource(obj, state, candidate)
            % publishPlannedSource Publish the known source binding delta without comparing unchanged primary values again.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                state (1, 1) yamada.model.CurrentSourceState
                candidate (1, 1) yamada.model.DocumentModel
            end
            for component = obj.Components
                other = candidate.getComponent(component.Id);
                component.SourceSpans = other.SourceSpans; component.Metadata = other.Metadata;
                component.synchronizeSourceSettings(other.Settings, other.CreationArguments);
            end
            obj.Diagnostics = candidate.Diagnostics; obj.UnknownRegions = candidate.UnknownRegions;
            obj.Metadata = candidate.Metadata; obj.publishCurrentSource(state);
            obj.adoptPlannedResult(candidate.plannedResult());
        end

        function publishCallbackSource(obj, state, candidate, componentId)
            % publishCallbackSource Apply a known callback projection without rechecking unrelated primary values.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                state (1, 1) yamada.model.CurrentSourceState
                candidate (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
            end
            % Stable component and occurrence IDs come directly from the owned patch projection.
            for component = obj.Components
                other = candidate.getComponent(component.Id);
                component.SourceSpans = other.SourceSpans;
                component.Metadata = other.Metadata;
                component.synchronizeSourceSettings(other.Settings, other.CreationArguments);
            end
            obj.Diagnostics = candidate.Diagnostics; obj.UnknownRegions = candidate.UnknownRegions;
            obj.Metadata = candidate.Metadata; obj.publishCurrentSource(state);
            % Retain independent computed values, rather than adopting a candidate document or context.
            prepared = candidate.evaluationContext();
            context = yamada.model.EvaluationContext.fromValidated(obj);
            context.inheritLiteralStates(prepared, componentId, yamada.source.SourcePatchBatch(state.Text), true);
            [resolved, found] = prepared.lookup("states:" + componentId);
            assert(found, "yamada:DocumentModel:MissingCallbackState", "The callback projection must retain its edited owner's states.");
            context.rememberValidatedStates(componentId, resolved);
            obj.Evaluation = context; obj.Validation = yamada.model.ValidationReuse(obj, context, candidate.Diagnostics);
        end

        function [candidate, staged] = prepareStagedLiterals(obj)
            % prepareStagedLiterals Prepare direct builder writes locally without publishing a partial command.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            candidate = obj; staged = struct([]);
            if obj.currentModelIsBound(), return, end
            candidate = obj.structuralCandidate();
            candidate.inputStamp(); obj.inputStamp();
            candidate.SettingStore.reserveAfter(obj.SettingStore);
            changes = struct("ComponentId", {}, "Path", {}, "Value", {});
            for component = obj.Components
                other = candidate.getComponent(component.Id);
                settings = other.Settings(string({other.Settings.Method}) ~= "generated");
                other.synchronizeSourceSettings(settings, other.CreationArguments);
                for entry = component.Properties
                    if entry.ValueKind ~= "literal", continue, end
                    previous = other.getProperty(entry.Path);
                    if isempty(previous) || previous.ValueKind ~= "literal" || ~isequaln(previous.LiteralValue, entry.LiteralValue)
                        changes(end + 1) = struct("ComponentId", component.Id, "Path", entry.Path, "Value", {entry.LiteralValue}); %#ok<AGROW>
                    end
                end
            end
            if isempty(changes), return, end
            assert(candidate.tryImmediatePropertyBatch(changes), ...
                "yamada:DocumentModel:UnpublishedSourceChanges", "Direct builder values need a supported local literal binding before this command.");
            candidate.validatePropertyCommit();
            staged = candidate.History{end};
        end

        function edits = childReferenceDeletionEdits(obj, parent, child)
            % childReferenceDeletionEdits Retarget owned parent selections or remove their final reference.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                parent (1, 1) yamada.model.ComponentRecord
                child (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                edits (1, :) struct
            end
            registry = yamada.model.ComponentRegistry.current();
            edits = struct("Start", {}, "End", {}, "Text", {});
            definition = registry.sourceDefinition(parent);
            if ~definition.ReferencesDirectChild, return, end
            paths = definition.Properties(arrayfun(@(item) isfield(item.Metadata, "referencesDirectChild") && ...
                item.Metadata.referencesDirectChild, definition.Properties));

            % Prefer the preceding selectable child, otherwise select the nearest successor.
            siblings = parent.Children;
            slot = find(siblings == child.Id, 1);
            choices = [fliplr(siblings(1:slot-1)), siblings(slot+1:end)];
            target = yamada.model.ComponentRecord.empty;
            for id = choices
                candidate = obj.getComponent(id);
                if candidate.Factory == child.Factory || ...
                        any(registry.selectionMembers(parent.Factory) == candidate.Factory)
                    target = candidate;
                    break
                end
            end
            for property = paths(:).'
                for setting = parent.getSettings(property.Path)
                    if setting.ValueKind ~= "expression", continue, end
                    if yamada.source.ComponentReference.expressionName(setting.SourceExpression) ~= child.Name, continue, end
                    assert(setting.IsCertain && setting.Method == "assignment" && ~isempty(setting.SourceSpan), ...
                        "yamada:DocumentModel:UnsafeSubtreeEdit", "The parent selection is not an owned initialization assignment.");
                    if isempty(target) || ~isfield(target.Metadata, "InitializationCreationSequence") || ...
                            target.Metadata.InitializationCreationSequence >= setting.Sequence
                        % With no earlier target, native initialization selects the first remaining child.
                        span = setting.SourceSpan;
                        text = "";
                    else
                        span = setting.ValueSpan;
                        assert(~isempty(span), "yamada:DocumentModel:UnsafeSubtreeEdit", "The parent selection value has no source range.");
                        % Replace the name alone to keep continuations and their comments.
                        value = extractBetween(obj.CurrentText, span.StartOffset, span.EndOffset);
                        [~, first, last] = yamada.source.ComponentReference.expressionName(value);
                        assert(last >= first, "yamada:DocumentModel:UnsafeSubtreeEdit", "The parent selection value is not a static reference.");
                        span = omal.SourceSpan(span.StartOffset + first - 1, span.StartOffset + last - 1);
                        text = target.Name;
                    end
                    edits(end + 1) = struct("Start", span.StartOffset, "End", span.EndOffset, "Text", text); %#ok<AGROW>
                end
            end
        end

        function refreshChildReferenceIdentity(obj, parent)
            % refreshChildReferenceIdentity Rebind the editor's stable tab reference after a source edit.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                parent (1, 1) yamada.model.ComponentRecord
            end
            selection = parent.getProperty("SelectedTab");
            if isempty(selection), return, end
            metadata = selection.Metadata;
            if isfield(metadata, "SubtreeReferenceId"), metadata = rmfield(metadata, "SubtreeReferenceId"); end
            % This runs after the edit is applied, so an unrecognized target drops the identity.
            tab = yamada.model.SubtreeReferencePolicy.findTarget(obj, parent, "SelectedTab", selection.SourceExpression);
            if ~isempty(tab), metadata.SubtreeReferenceId = tab.Id; end
            selection.Metadata = metadata;
        end

        function [candidate, state] = prepareComponentPublication(obj, candidate, batch, names, stateId, allocator)
            % prepareComponentPublication Bind emitted statements and rebase existing records without whole-source parsing.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                candidate (1, 1) yamada.model.DocumentModel
                batch (1, 1) yamada.source.SourcePatchBatch
                names (1, :) string
                stateId (1, 1) string = ""
                allocator (1, 1) yamada.model.DocumentModel = obj
            end
            arguments (Output)
                candidate (1, 1) yamada.model.DocumentModel
                state (1, 1) yamada.model.CurrentSourceState
            end
            [analysis, additions] = obj.sourceAnalysis().withComponentPatches(batch, names, candidate);
            execution = analysis.executionIndex();
            state = obj.CurrentSource.withBatch(batch, stateId, analysis);
            removed = string({obj.Components.Id}); removed = removed(~ismember(removed, string({candidate.Components.Id})));
            projection = obj.prepareSettingProjection(batch, execution, removed);
            for component = obj.Components
                other = candidate.getComponent(component.Id); if isempty(other), continue, end
                update = yamada.model.SourceLocationUpdate(component, batch, struct("SettingId", {}, "Value", {}), ...
                    execution, analysis, obj.ownerSettingProjection(component, projection));
                update.assertCurrent(component); update.applyToCandidate(other);
            end
            candidate.bindInsertedComponents(additions, names, analysis, state, allocator);
            if isfield(obj.Metadata, "HasImplicitAxesCalls") && obj.Metadata.HasImplicitAxesCalls
                candidate.verifyAxesCallOwnership(batch.AfterText);
            end
            [candidate.Diagnostics, candidate.UnknownRegions] = yamada.model.SourceLocationUpdate.annotations(obj, batch);
            trace = execution.Trace;
            candidate.Metadata.InitializationContext = struct("Order", trace.Order, "Certain", trace.Certain, ...
                "Returns", trace.Returns, "Layout", analysis.Layout);
            yamada.model.SourceEffectSummary.refresh(candidate);
            candidate.publishCurrentSource(state);
            ids = unique([string({candidate.Components(ismember(string({candidate.Components.Name}), names)).Id}) removed], "stable");
            diagnostics = candidate.finishPlannedValidation(obj.planBaseline(), ids, batch);
            if yamada.validation.ModelValidator.hasErrors(diagnostics)
                error("yamada:DocumentModel:UnsafeSubtreeEdit", "%s", strjoin(string({diagnostics.Message}), newline));
            end
            assert(candidate.hasCurrentValidation(), ...
                "yamada:DocumentModel:InvalidPreparedSource", "The emitted component block must retain its accepted input checks.");
        end

        function [parsed, diagnostics] = parseSource(obj, text, filePath)
            % parseSource Parse whole source for this document's command and announce it on the shared notice.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                text (1, 1) string
                filePath (1, 1) string = ""
            end
            arguments (Output)
                parsed (1, 1) yamada.model.DocumentModel
                diagnostics yamada.model.Diagnostic
            end
            % Finished follows success and errors alike, because the cleanup owns it.
            notice = obj.ParseNotice.announce(); %#ok<NASGU>
            [parsed, diagnostics] = yamada.source.AppSourceParser.parseText(text, filePath);
        end

        function verifyAxesCallOwnership(obj, source)
            % verifyAxesCallOwnership Reject structural patches that would retarget implicit axes calls.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                source (1, 1) string
            end

            parsed = obj.parseSource(source);
            for component = obj.Components
                rebound = parsed.getComponentByName(component.Name);
                before = component.Settings(string({component.Settings.Method}) == "functionCall");
                after = yamada.model.PropertySetting.empty;
                if ~isempty(rebound)
                    after = rebound.Settings(string({rebound.Settings.Method}) == "functionCall");
                end
                beforeStarts = arrayfun(@(setting) setting.SourceSpan.StartOffset, before);
                afterStarts = arrayfun(@(setting) setting.SourceSpan.StartOffset, after);
                if ~isequal(string({before.Path}), string({after.Path})) || ~isequal(beforeStarts, afterStarts)
                    error("yamada:DocumentModel:UnsafeSubtreeEdit", ...
                        "The structural change would alter axes setting ownership.");
                end
            end
        end

        function bindInsertedComponents(obj, statements, names, analysis, state, allocator)
            % bindInsertedComponents Recover only editor-emitted factory and property tokens with stable numeric identities.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                statements omal.SourceStatement
                names (1, :) string
                analysis (1, 1) yamada.source.SourceAnalysis
                state (1, 1) yamada.model.CurrentSourceState
                allocator (1, 1) yamada.model.DocumentModel
            end
            registry = yamada.model.ComponentRegistry.current();
            if isempty(statements), return, end
            execution = analysis.executionIndex();
            for name = names
                component = obj.getComponentByName(name); if isempty(component), continue, end
                previous = component.Settings;
                settings = yamada.model.PropertySetting.empty;
                declaration = omal.SourceSpan.empty; creation = declaration;
                arguments = component.CreationArguments;
                definition = registry.sourceDefinition(component);
                for statement = statements
                    code = statement.Text;
                    declared = omal.PropertyDeclarationSyntax.read(code);
                    if declared.Valid && ~declared.HasDefault && declared.Name == name
                        declaration = statement.Span; continue
                    end
                    written = yamada.source.ComponentReference.targetName(code);
                    direct = written == name;
                    if ~direct
                        if strlength(written) > 0, continue, end
                        [~, target, tokens, spans, forms] = yamada.source.PropertySettingSyntax.axesCall(statement);
                        if target ~= name, continue, end
                        [paths, values, argumentIndices, owned, elements] = yamada.catalog.AxesSettingFunctionCatalog.match( ...
                            forms, component.Factory, tokens, false);
                        [ownedSpans, editable] = yamada.source.AxesSettingPlacement.ownership( ...
                            component.Factory, paths, owned, argumentIndices, tokens, spans, elements);
                    end
                    index = analysis.statementIndices(statement.Span); visit = find(execution.Trace.Order == index);
                    assert(isscalar(visit), "yamada:DocumentModel:UnsafeSubtreeEdit", "An emitted statement requires one initialization visit.");
                    if ~direct
                        owner = analysis.Layout.Owner(index); scopes = analysis.Layout.Methods;
                        scope = scopes(string({scopes.Name}) == owner); assert(isscalar(scope));
                        for effect = 1:numel(paths)
                            location = struct("Method", "functionCall", "Syntax", "call", ...
                                "SourceSpan", statement.Span, "ValueSpan", ownedSpans{effect}, ...
                                "SourceSnapshotId", state.StateId, "Sequence", execution.Assignment(visit) + effect - 1, ...
                                "IsEditable", editable(effect));
                            setting = yamada.model.PropertySetting(paths(effect), values{effect}, location).withScope(owner, scope.Span);
                            old = previous(string({previous.Path}) == setting.Path & string({previous.Method}) == setting.Method);
                            if isscalar(old), setting = setting.withIdentity(old.Id, old.SourceSnapshotId); end
                            settings(end + 1) = allocator.canonicalizeSettings(setting); %#ok<AGROW>
                        end
                        continue
                    end
                    if yamada.source.ComponentReference.creationTargetText(code) == name
                        creation = statement.Span;
                        [parentName, arguments, factorySettings, ~, supported] = yamada.source.PropertySettingSyntax.factory(statement, definition, state.StateId);
                        parent = obj.getComponent(component.ParentId);
                        root = component.Id == obj.RootComponentId && component.Factory == "uifigure" && isempty(parent) && parentName == "";
                        assert(supported && (root || ~isempty(parent) && parentName == parent.Name), ...
                            "yamada:DocumentModel:UnsafeSubtreeEdit", "Emitted factories must match the prepared parent and positional arguments.");
                        component.Metadata.InitializationCreationSequence = execution.Creation(visit);
                        component.Metadata.InitializationCreationCertain = execution.Trace.Certain(visit);
                        owner = analysis.Layout.Owner(index); scopes = analysis.Layout.Methods;
                        scope = scopes(string({scopes.Name}) == owner); assert(isscalar(scope));
                        for factoryIndex = 1:numel(factorySettings)
                            setting = registry.protectSourceSetting(definition.Id, factorySettings(factoryIndex));
                            record = setting.toStruct();
                            record.Location.IsEditable = record.Location.IsEditable && ~component.isReleaseUnavailable();
                            record.Location.Sequence = execution.Creation(visit) + factoryIndex;
                            captured = yamada.model.PropertySetting(record.Path, record.Value, record.Location).withScope(owner, scope.Span);
                            old = previous(string({previous.Path}) == captured.Path & string({previous.Method}) == "nameValue");
                            if isscalar(old), captured = captured.withIdentity(old.Id, old.SourceSnapshotId); end
                            settings(end + 1) = allocator.canonicalizeSettings(captured); %#ok<AGROW>
                        end
                        continue
                    end
                    setting = yamada.source.PropertySettingSyntax.assignment(statement, state.StateId, ...
                        execution.Assignment(visit), execution.Trace.Certain(visit));
                    setting = registry.protectSourceSetting(definition.Id, setting);
                    if component.isReleaseUnavailable()
                        record = setting.toStruct();
                        record.Location.IsEditable = false;
                        setting = yamada.model.PropertySetting(record.Path, record.Value, record.Location);
                    end
                    owner = analysis.Layout.Owner(index); methods = analysis.Layout.Methods;
                    scope = methods(string({methods.Name}) == owner);
                    assert(isscalar(scope)); setting = setting.withScope(owner, scope.Span);
                    old = previous(string({previous.Path}) == setting.Path & string({previous.Method}) == setting.Method);
                    if isscalar(old), setting = setting.withIdentity(old.Id, old.SourceSnapshotId); end
                    setting = allocator.canonicalizeSettings(setting);
                    settings(end + 1) = setting; %#ok<AGROW>
                end
                restoringUndeclared = component.Origin == "parsed" && isempty(component.SourceSpans.Declaration);
                assert(~isempty(creation) && (~isempty(declaration) || restoringUndeclared), ...
                    "yamada:DocumentModel:UnsafeSubtreeEdit", "Every new component needs its declaration and factory.");
                component.SourceSpans = struct("Declaration", declaration, "Creation", creation);
                component.synchronizeSourceSettings(settings, arguments);
                % Keep static reference identities on initialized entries for later structural edits.
                for path = ["SelectedTab", "SelectedObject", "ContextMenu"]
                    entry = component.getProperty(path);
                    if isempty(entry) || entry.ValueKind ~= "expression", continue, end
                    target = yamada.model.SubtreeReferencePolicy.findTarget(obj, component, path, entry.SourceExpression);
                    if ~isempty(target), entry.Metadata.SubtreeReferenceId = target.Id; end
                end
            end
        end

        function applyComponentHistory(obj, edit, forward)
            % applyComponentHistory Replay one inserted subtree by splicing its primary source patch and deriving indexes.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
                forward (1, 1) logical
            end
            base = obj;
            parentEdit = struct([]);
            if isfield(edit, "ParentReferenceEdit"), parentEdit = edit.ParentReferenceEdit; end
            if forward && ~isempty(parentEdit)
                staged = yamada.source.SourcePatchBatch(base.CurrentText, parentEdit.Forward);
                [base, ~] = base.editedSourceCandidate(staged.AfterText, staged.Edits, parentEdit.StateId);
            end
            if forward && ~isempty(edit.StagedEdit)
                base = obj.structuralCandidate(); base.applySourceBatchHistory(edit.StagedEdit, true);
            end
            candidate = base.structuralCandidate(); names = string({edit.Snapshot.Records.Name});
            ids = string({edit.Snapshot.Records.Id}); parent = candidate.getComponent(edit.ParentId);
            adding = forward ~= (edit.Kind == "source-subtree-delete");
            if adding
                inserted = edit.Snapshot.materialize(); candidate.Components = [candidate.Components inserted];
            else
                candidate.Components = candidate.Components(~ismember(string({candidate.Components.Id}), ids));
            end
            if forward
                children = edit.AfterChildren; edits = edit.ComponentForward; stateId = edit.SourceAfterId;
            else
                children = edit.BeforeChildren; edits = edit.ComponentInverse; stateId = edit.SourceBeforeId;
                if ~isempty(edit.StagedEdit), stateId = edit.StagedEdit.SourceAfterId; end
                if ~isempty(parentEdit), stateId = parentEdit.StateId; end
            end
            if isfield(edit, "BeforeOrder")
                order = edit.BeforeOrder; if forward, order = edit.AfterOrder; end
                [~, indices] = ismember(order, string({candidate.Components.Id})); candidate.Components = candidate.Components(indices);
            end
            parent.replaceChildren(children);
            batch = yamada.source.SourcePatchBatch(base.CurrentText, edits);
            [candidate, state] = base.prepareComponentPublication(candidate, batch, names, stateId, obj);
            if ~forward && ~isempty(edit.StagedEdit)
                candidate.applySourceBatchHistory(edit.StagedEdit, false); state = candidate.CurrentSource;
            end
            if ~forward && ~isempty(parentEdit)
                staged = yamada.source.SourcePatchBatch(candidate.CurrentText, parentEdit.Inverse);
                [candidate, state] = candidate.editedSourceCandidate(staged.AfterText, staged.Edits, edit.SourceBeforeId);
            end
            if adding
                obj.Components = [obj.Components edit.InsertedComponents];
            else
                obj.Components = obj.Components(~ismember(string({obj.Components.Id}), ids));
            end
            if isfield(edit, "BeforeOrder")
                [~, indices] = ismember(order, string({obj.Components.Id})); obj.Components = obj.Components(indices);
            end
            parent = obj.getComponent(edit.ParentId);
            parent.replaceChildren(children);
            obj.publishParsedSource(state, candidate, true);
            if ~isempty(parentEdit), obj.refreshChildReferenceIdentity(parent); end
        end

        function publishIdentifierPatch(obj, batch, analysis, mappings, id, name, stateId)
            % publishIdentifierPatch Rebase existing ownership and references without interpreting unchanged source.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                batch (1, 1) yamada.source.SourcePatchBatch
                analysis (1, 1) yamada.source.SourceAnalysis
                mappings (1, :) struct
                id (1, 1) string
                name (1, 1) string
                stateId (1, 1) string = ""
            end
            previous = obj.evaluationContext(); ready = obj.hasCurrentValidation();
            diagnostics = yamada.model.SourceLocationUpdate.relocateDiagnostics(obj.Diagnostics, batch);
            execution = analysis.executionIndex();
            projection = obj.prepareSettingProjection(batch, execution, strings(1, 0));
            updates = yamada.model.SourceLocationUpdate.empty;
            for component = obj.Components
                updates(end + 1) = yamada.model.SourceLocationUpdate(component, batch, ...
                    struct("SettingId", {}, "Value", {}), execution, analysis, obj.ownerSettingProjection(component, projection)); %#ok<AGROW>
                updates(end).assertCurrent(component);
            end
            state = obj.CurrentSource.withBatch(batch, stateId, analysis);
            % All range and source assertions precede the first live mutation.
            obj.publishSettingProjection(projection);
            for update = updates, update.applyValidated(obj.getComponent(update.ComponentId)); end
            renamed = obj.getComponent(id); renamed.Name = name;
            for component = obj.Components
                settings = component.Settings;
                for index = 1:numel(settings)
                    setting = settings(index); record = setting.toStruct();
                    for mapping = mappings
                        if isfield(mapping, "Kind") && mapping.Kind == "method" && record.Location.OwnerMethod == mapping.OldName
                            record.Location.OwnerMethod = mapping.NewName;
                        end
                    end
                    if setting.ValueKind == "expression" && ~isempty(setting.ValueSpan)
                        record.Location.SourceExpression = extractBetween(state.Text, setting.ValueSpan.StartOffset, setting.ValueSpan.EndOffset);
                    end
                    settings(index) = yamada.model.PropertySetting(record.Path, record.Value, record.Location);
                end
                component.synchronizeSourceSettings(settings, component.CreationArguments);
            end
            regions = yamada.model.UnknownSourceRegion.empty;
            for region = obj.UnknownRegions
                [span, valid] = batch.mapSpan(region.Span); assert(valid);
                regions(end + 1) = yamada.model.UnknownSourceRegion( ...
                    extractBetween(state.Text, span.StartOffset, span.EndOffset), span, region.Reason); %#ok<AGROW>
            end
            obj.UnknownRegions = regions; obj.Diagnostics = diagnostics;
            trace = execution.Trace;
            obj.Metadata.InitializationContext = struct("Order", trace.Order, "Certain", trace.Certain, ...
                "Returns", trace.Returns, "Layout", analysis.Layout);
            obj.publishCurrentSource(state);
            % An identifier change preserves settings, execution order and every literal value.
            if ready
                context = obj.evaluationContext();
                for component = obj.Components
                    [resolved, found] = previous.lookup("states:" + component.Id);
                    if ~found, continue, end
                    resolved.States = resolved.States.withSourceSettings(component.Settings);
                    resolved.Diagnostics = yamada.model.SourceLocationUpdate.relocateDiagnostics(resolved.Diagnostics, batch);
                    context.rememberValidatedStates(component.Id, resolved);
                end
                if ready
                    obj.Validation = yamada.model.ValidationReuse(obj, context, diagnostics);
                    obj.PlannedValidation = true; obj.PlannedScope = struct("Checked", strings(1, 0), "Invalidated", strings(1, 0));
                end
            end
        end

        function applyIdentifierHistory(obj, edit, forward)
            % applyIdentifierHistory Replay primary token edits and derive locations without a whole-source parse.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
                forward (1, 1) logical
            end
            if ~isempty(edit.StagedEdit)
                candidate = obj.structuralCandidate(); staged = edit.StagedEdit;
                token = edit; token.StagedEdit = struct([]);
                token.SourceForward = edit.IdentifierForward; token.SourceInverse = edit.IdentifierInverse;
                token.SourceBeforeId = staged.SourceAfterId;
                if forward, candidate.applySourceBatchHistory(staged, true); end
                candidate.applyIdentifierHistory(token, forward);
                if ~forward, candidate.applySourceBatchHistory(staged, false); end
                owner = obj.getComponent(edit.ComponentId); owner.Name = candidate.getComponent(edit.ComponentId).Name;
                candidate.validatePropertyCommit();
                obj.publishParsedSource(candidate.CurrentSource, candidate, true); return
            end
            mappings = edit.After;
            if forward
                edits = edit.SourceForward; name = edit.NewName; stateId = edit.SourceAfterId;
            else
                edits = edit.SourceInverse; name = edit.OldName; stateId = edit.SourceBeforeId;
                for index = 1:numel(mappings)
                    old = mappings(index).OldName; mappings(index).OldName = mappings(index).NewName; mappings(index).NewName = old;
                end
            end
            batch = yamada.source.SourcePatchBatch(obj.CurrentText, edits);
            analysis = obj.sourceAnalysis(); execution = analysis.executionIndex();
            [analysis, ~] = analysis.withLiteralPatches(batch, omal.SourceStatement.empty, ...
                [], [], zeros(size(execution.Counts)), execution, strings(1, 0), mappings);
            obj.publishIdentifierPatch(batch, analysis, mappings, edit.ComponentId, name, stateId);
        end

        function assertHistorySource(obj, edit, forward)
            % assertHistorySource Verify the current node before replaying any model history mutation.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
                forward (1, 1) logical
            end
            if ~isfield(edit, "SourceForward"), return, end
            stateId = edit.SourceAfterId;
            if forward, stateId = edit.SourceBeforeId; end
            obj.CurrentSource.assertRevision(obj.CurrentSource.Revision, stateId);
        end

        function restoreHistorySource(obj, edit, forward)
            % restoreHistorySource Restore an already validated structural source patch after semantic history replay.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
                forward (1, 1) logical
            end
            if ~isfield(edit, "SourceForward"), return, end
            if forward
                edits = edit.SourceForward;
                stateId = edit.SourceAfterId;
            else
                edits = edit.SourceInverse;
                stateId = edit.SourceBeforeId;
            end
            batch = yamada.source.SourcePatchBatch(obj.CurrentText, edits);
            if edit.Kind == "axes-inspector"
                delta = edit.AxesInverse;
                if forward, delta = edit.AxesForward; end
                obj.publishAxesSource(obj.getComponent(edit.ComponentId),batch,delta,stateId,edit.Paths);
                return
            end
            callback = struct();
            if edit.Kind == "callback" && isfield(edit, "ComponentId") && ...
                    (~isfield(edit, "CallbackOnly") || edit.CallbackOnly)
                callback = struct("Context", obj.Evaluation, "ComponentId", edit.ComponentId);
            end
            [candidate, state] = obj.editedSourceCandidate(batch.AfterText, batch.Edits, stateId, callback);
            if isempty(fieldnames(callback))
                obj.publishParsedSource(state, candidate, true);
            else
                obj.publishCallbackSource(state, candidate, callback.ComponentId);
            end
        end

        function [state, delta] = publishAxesSource(obj, owner, batch, delta, stateId, paths, expected)
            % publishAxesSource Validate the affected owners and publish an indexed axes transaction.
            arguments (Input)
                obj (1,1) yamada.model.DocumentModel
                owner (1,1) yamada.model.ComponentRecord
                batch (1,1) yamada.source.SourcePatchBatch
                delta (1,1) struct
                stateId (1,1) string
                paths (1,:) string
                expected (1,1) struct = struct()
            end
            arguments (Output)
                state (1,1) yamada.model.CurrentSourceState
                delta (1,1) struct
            end
            previous = obj.evaluationContext();
            [token, tracked] = previous.revisionToken();
            if ~tracked, token = struct(); end
            [state,settings,factoryArguments,execution] = yamada.model.IndexedSettingEdit.prepare( ...
                obj,obj.CurrentSource,owner,batch,delta.Changes,delta.Placements,delta.RemovedIds,stateId);
            if ~isempty(delta.Placements)
                % A merged option shares its call statement with the call's earlier occurrences;
                % several keywords of one call own separate tokens of the same path.
                placed = delta.Placements.Setting;
                inserted = settings(arrayfun(@(setting) isequal(setting.SourceSpan,placed(1).SourceSpan) && ...
                    any(arrayfun(@(item) item.Path == setting.Path && isequal(item.ValueSpan,setting.ValueSpan),placed)),settings));
                assert(numel(inserted) == numel(placed) && all([inserted.IsCertain]), ...
                    "yamada:DocumentModel:UnsafeAxesSource","The insertion must execute once in the owning initializer.");
                delta.Placements.Setting = inserted;
            end
            if isfield(expected,"Path") && expected.Path == "GeographicLimits"
                for index = 1:numel(paths)
                    records = settings(string({settings.Path}) == paths(index));
                    assert(~isempty(records) && records(end).IsCertain && ...
                        isequaln(records(end).LiteralValue,expected.Value(index,:)), ...
                        "yamada:DocumentModel:UnsafeAxesSource","The geographic limits could not be verified.");
                end
            elseif isfield(expected,"Path") && any(expected.Path == ["AxisStyle","AxisVis3d"])
                % An axis style and vis3d are resolved from all keyword tokens in order.
                [style, vis3d] = yamada.model.AxesInspectorProperties.axisKeywordState( ...
                    settings(string({settings.Path}) == "AxisStyle"));
                if expected.Path == "AxisStyle", verified = style == expected.Value;
                else, verified = vis3d == expected.Value; end
                assert(verified,"yamada:DocumentModel:UnsafeAxesSource","The edited setting could not be verified.");
            elseif isfield(expected,"Path")
                settingsForPath = settings(string({settings.Path}) == expected.Path);
                assert(~isempty(settingsForPath) && settingsForPath(end).IsCertain && ...
                    settingsForPath(end).ValueKind == "literal" && ...
                    isequaln(settingsForPath(end).LiteralValue,expected.Value), ...
                    "yamada:DocumentModel:UnsafeAxesSource","The edited setting could not be verified.");
            end

            % Prepare relocated ranges and carry forward the unaffected validation baseline.
            projection = obj.prepareSettingProjection(batch,execution,owner.Id);
            candidate = obj.structuralCandidate();
            updates = yamada.model.SourceLocationUpdate.empty;
            for component = obj.Components
                if component.Id == owner.Id, continue, end
                update = yamada.model.SourceLocationUpdate(component,batch, ...
                    struct("SettingId",{},"Value",{}),execution,state.Analysis, ...
                    obj.ownerSettingProjection(component,projection));
                update.assertCurrent(component);
                update.applyToCandidate(candidate.getComponent(component.Id));
                updates(end+1) = update; %#ok<AGROW>
            end
            [creation, valid] = batch.mapSpan(owner.SourceSpans.Creation); assert(valid);
            [declaration, valid] = batch.mapSpan(owner.SourceSpans.Declaration); assert(valid);
            updated = candidate.getComponent(owner.Id);
            updated.SourceSpans = struct("Declaration",declaration,"Creation",creation);
            visits = find(execution.Trace.Order == state.Analysis.statementIndices(creation));
            updated.Metadata.InitializationCreationSequence = execution.Creation(visits);
            updated.synchronizeSourceSettings(settings,factoryArguments);
            if isfield(expected,"Action") && expected.Action ~= "set"
                shared = yamada.model.AxesInspectorProperties.subtitleLink(updated,expected.Path);
                assert(shared == (expected.Action == "share"), ...
                    "yamada:DocumentModel:UnsafeAxesSource","The Subtitle link could not be verified.");
            end
            [candidate.Diagnostics,candidate.UnknownRegions] = yamada.model.SourceLocationUpdate.annotations(obj,batch);
            trace = execution.Trace;
            candidate.Metadata.InitializationContext = struct("Order",trace.Order,"Certain",trace.Certain, ...
                "Returns",trace.Returns,"Layout",state.Analysis.Layout);
            if any(string({settings.Method}) == "functionCall")
                candidate.Metadata.HasAxesSettingCalls = true;
            end
            candidate.publishCurrentSource(state);
            baseline = obj.planBaseline();
            sourceWarnings = candidate.Diagnostics(string({candidate.Diagnostics.Code}) == "implicit-axes-target");
            diagnostics = candidate.finishPlannedValidation(baseline,owner.Id,batch);
            checked = candidate.PlannedScope.Checked;
            sourceWarnings = sourceWarnings(ismember(string({sourceWarnings.ComponentId}),checked));
            candidate.Diagnostics = [diagnostics sourceWarnings];
            assert(~yamada.validation.ModelValidator.hasErrors(diagnostics), ...
                "yamada:DocumentModel:UnsafeAxesSource","%s",strjoin(string({diagnostics.Message}),newline));

            % Commit the accepted setting delta and numeric position updates together.
            obj.publishSettingProjection(projection);
            for update = updates, update.applyValidated(obj.getComponent(update.ComponentId)); end
            owner.SourceSpans = updated.SourceSpans;
            owner.Metadata = updated.Metadata;
            owner.synchronizeSourceSettings(settings,factoryArguments);
            obj.Diagnostics = candidate.Diagnostics;
            obj.UnknownRegions = candidate.UnknownRegions;
            obj.Metadata = candidate.Metadata;
            obj.publishCurrentSource(state);
            context = yamada.model.EvaluationContext.projectSource(obj,previous,updates,owner.Id,paths,token);
            obj.adoptPlannedResult(candidate.plannedResult(),context);
        end

        function applySourcePropertyHistory(obj, edit, forward)
            % applySourcePropertyHistory Apply primary text edits and derive current settings, positions and indexes anew.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
                forward (1, 1) logical
            end
            previousContext = obj.evaluationContext();
            carryValidation = obj.hasCurrentValidation(); previousDiagnostics = yamada.model.Diagnostic.empty;
            if carryValidation, previousDiagnostics = obj.Validation.Diagnostics; end
            [token, tracked] = previousContext.revisionToken();
            if ~tracked, token = struct(); end
            if forward
                edits = edit.SourceForward;
                identities = edit.SettingIdentities.Added;
                stateId = edit.SourceAfterId;
            else
                edits = edit.SourceInverse;
                identities = edit.SettingIdentities.Removed;
                stateId = edit.SourceBeforeId;
            end
            owner = obj.getComponent(edit.ComponentId);
            [changes, guarded] = yamada.model.SourcePropertyHistory.replayChanges(edit.SettingIdentities.Targets, forward);
            for target = edit.SettingIdentities.Targets(guarded)
                expected = target.AfterId;
                if forward, expected = target.BeforeId; end
                if expected == 0, continue, end
                entry = owner.getProperty(target.Path);
                assert(~isempty(entry) && isfield(entry.Metadata, "SourceSettingId") && ...
                    entry.Metadata.SourceSettingId == expected, ...
                    "yamada:DocumentModel:StalePropertySetting", "History no longer owns the same value projection.");
            end
            batch = yamada.source.SourcePatchBatch(obj.CurrentText, edits);
            placements = struct("Path", {}, "Method", {}, "Offset", {}, "OwnerMethod", {}, "Form", {});
            if forward, placements = edit.Insertions; end
            removed = edit.SettingIdentities.Added;
            if forward, removed = edit.SettingIdentities.Removed; end
            [state, settings, factoryArguments, execution] = yamada.model.IndexedSettingEdit.prepare( ...
                obj, obj.CurrentSource, owner, batch, changes, placements, [removed.Id], stateId);
            settings = yamada.model.SourcePropertyHistory.restoreIdentities(settings, identities);
            projection = obj.prepareSettingProjection(batch, execution, owner.Id);
            [diagnostics, regions] = yamada.model.SourceLocationUpdate.annotations(obj, batch);
            updates = yamada.model.SourceLocationUpdate.empty;
            for component = obj.Components
                if component.Id == owner.Id, continue, end
                update = yamada.model.SourceLocationUpdate(component, batch, ...
                    struct("SettingId", {}, "Value", {}), execution, state.Analysis, ...
                    obj.ownerSettingProjection(component, projection));
                update.assertCurrent(component);
                updates(end + 1) = update; %#ok<AGROW>
            end
            [creation, valid] = batch.mapSpan(owner.SourceSpans.Creation);
            assert(valid);
            [declaration, valid] = batch.mapSpan(owner.SourceSpans.Declaration);
            assert(valid);
            obj.publishSettingProjection(projection);
            for update = updates, update.applyValidated(obj.getComponent(update.ComponentId)); end
            owner.SourceSpans = struct("Declaration", declaration, "Creation", creation);
            owner.synchronizeSourceSettings(settings, factoryArguments);
            obj.Diagnostics = diagnostics;
            obj.UnknownRegions = regions;
            visits = find(execution.Trace.Order == state.Analysis.statementIndices(creation));
            owner.Metadata.InitializationCreationSequence = execution.Creation(visits);
            trace = execution.Trace;
            obj.Metadata.InitializationContext = struct("Order", trace.Order, "Certain", trace.Certain, ...
                "Returns", trace.Returns, "Layout", state.Analysis.Layout);
            obj.publishCurrentSource(state);
            obj.Evaluation = yamada.model.EvaluationContext.projectSource(obj, ...
                previousContext, updates, edit.ComponentId, string({edit.Changes.Path}), token);
            changed = struct("ComponentId", {}, "Path", {});
            for path = string({edit.Changes.Path}), changed(end + 1) = struct("ComponentId", edit.ComponentId, "Path", path); end %#ok<AGROW>
            obj.carryHistoryValidation(previousContext, carryValidation, previousDiagnostics, batch, changed);
        end

        function applySourceBatchHistory(obj, edit, forward)
            % applySourceBatchHistory Replay primary multi-owner edits and derive all positions from one maintained index.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
                forward (1, 1) logical
            end
            previousContext = obj.evaluationContext();
            carryValidation = obj.hasCurrentValidation(); previousDiagnostics = yamada.model.Diagnostic.empty;
            if carryValidation, previousDiagnostics = obj.Validation.Diagnostics; end
            [token, tracked] = previousContext.revisionToken(); if ~tracked, token = struct(); end
            if forward, edits = edit.SourceForward; stateId = edit.SourceAfterId;
            else, edits = edit.SourceInverse; stateId = edit.SourceBeforeId; end
            batch = yamada.source.SourcePatchBatch(obj.CurrentText, edits);
            specs = struct("ComponentId", {}, "Changes", {}, "Placements", {}, "RemovedIds", {});
            for owned = edit.Owners
                component = obj.getComponent(owned.ComponentId);
                placements = struct("Path", {}, "Method", {}, "Offset", {}, "OwnerMethod", {}, "Form", {});
                if forward, placements = owned.Insertions; removed = owned.SettingIdentities.Removed;
                else, removed = owned.SettingIdentities.Added; end
                [changes, guarded] = yamada.model.SourcePropertyHistory.replayChanges(owned.SettingIdentities.Targets, forward);
                for target = owned.SettingIdentities.Targets(guarded)
                    if forward, expected = target.BeforeId; else, expected = target.AfterId; end
                    if expected > 0
                        entry = component.getProperty(target.Path);
                        assert(~isempty(entry) && isfield(entry.Metadata, "SourceSettingId") && entry.Metadata.SourceSettingId == expected, ...
                            "yamada:DocumentModel:StalePropertySetting", "History no longer owns the same value projection.");
                    end
                end
                specs(end + 1) = struct("ComponentId", owned.ComponentId, "Changes", changes, ...
                    "Placements", placements, "RemovedIds", [removed.Id]); %#ok<AGROW>
            end
            [state, bindings, execution] = yamada.model.IndexedSettingEdit.prepareMany( ...
                obj, obj.CurrentSource, specs, batch, stateId);
            ids = string({specs.ComponentId});
            projection = obj.prepareSettingProjection(batch, execution, ids);
            [diagnostics, regions] = yamada.model.SourceLocationUpdate.annotations(obj, batch);
            updates = yamada.model.SourceLocationUpdate.empty;
            for component = obj.Components
                if ismember(component.Id, ids), continue, end
                update = yamada.model.SourceLocationUpdate(component, batch, ...
                    struct("SettingId", {}, "Value", {}), execution, state.Analysis, obj.ownerSettingProjection(component, projection));
                update.assertCurrent(component); updates(end + 1) = update; %#ok<AGROW>
            end
            % Prepare every changed owner's occurrence identities and spans before any publication.
            spans = cell(1, numel(bindings));
            for index = 1:numel(bindings)
                owner = obj.getComponent(bindings(index).ComponentId); owned = edit.Owners(index);
                if forward, identities = owned.SettingIdentities.Added; else, identities = owned.SettingIdentities.Removed; end
                bindings(index).Settings = yamada.model.SourcePropertyHistory.restoreIdentities(bindings(index).Settings, identities);
                [creation, valid] = batch.mapSpan(owner.SourceSpans.Creation); assert(valid);
                [declaration, valid] = batch.mapSpan(owner.SourceSpans.Declaration); assert(valid);
                spans{index} = struct("Declaration", declaration, "Creation", creation);
            end
            obj.publishSettingProjection(projection);
            for update = updates, update.applyValidated(obj.getComponent(update.ComponentId)); end
            for index = 1:numel(bindings)
                binding = bindings(index); owner = obj.getComponent(binding.ComponentId);
                owner.SourceSpans = spans{index};
                owner.synchronizeSourceSettings(binding.Settings, binding.FactoryArguments);
                visit = find(execution.Trace.Order == state.Analysis.statementIndices(spans{index}.Creation));
                owner.Metadata.InitializationCreationSequence = execution.Creation(visit);
            end
            obj.Diagnostics = diagnostics; obj.UnknownRegions = regions;
            trace = execution.Trace;
            obj.Metadata.InitializationContext = struct("Order", trace.Order, "Certain", trace.Certain, ...
                "Returns", trace.Returns, "Layout", state.Analysis.Layout);
            obj.publishCurrentSource(state);
            obj.Evaluation = yamada.model.EvaluationContext.projectSource(obj, previousContext, ...
                updates, ids, unique(string({edit.Changes.Path})), token);
            obj.carryHistoryValidation(previousContext, carryValidation, previousDiagnostics, batch, edit.Changes);
        end

        function batch = sourceDifference(~, before, after)
            % sourceDifference Bound a broader source rewrite with exact common prefix and suffix guards.
            arguments (Input)
                ~
                before (1, 1) string
                after (1, 1) string
            end
            arguments (Output)
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            old = char(before);
            current = char(after);
            limit = min(numel(old), numel(current));
            first = 1;
            while first <= limit && old(first) == current(first), first = first + 1; end
            lastOld = numel(old);
            lastNew = numel(current);
            while lastOld >= first && lastNew >= first && old(lastOld) == current(lastNew)
                lastOld = lastOld - 1;
                lastNew = lastNew - 1;
            end
            edits = struct("Start", {}, "End", {}, "Text", {});
            if first <= lastOld || first <= lastNew
                edits = struct("Start", first, "End", lastOld, "Text", string(current(first:lastNew)));
            end
            batch = yamada.source.SourcePatchBatch(before, edits);
        end

        function parsed = preflightPropertyChanges(obj, componentId, changes)
            % preflightPropertyChanges Validate generated candidate source before mutating live records.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                changes (1, :) struct
            end
            arguments (Output)
                parsed (1, 1) yamada.model.DocumentModel
            end
            % Fast commands declare any whole-document work they reach.
            yamada.validation.FastPathScope.check("preflight");

            % Use independent records and avoid recording candidate-only user history.
            for change = changes
                try
                    encoded = omal.LiteralEncoder.encode(change.Value);
                    if any(ismissing(encoded), "all")
                        error("yamada:DocumentModel:MissingLiteral", "Missing text cannot be emitted as a literal.");
                    end
                catch exception
                    error("yamada:DocumentModel:UnsafePropertyEdit", "%s", exception.message);
                end
            end
            candidate = obj.structuralCandidate();
            component = candidate.getComponent(componentId);
            for change = changes
                % A call-implied value is superseded by a new setting, as in the committed edit.
                if yamada.source.AxesSettingPlacement.isImplied(component.getProperty(string(change.Path)))
                    component.removeProperty(string(change.Path));
                end
                component.setProperty(string(change.Path), change.Value);
            end
            generator = yamada.source.RoundTripGenerator();
            [source, diagnostics, sourcePatches] = generator.generate(candidate);
            if strlength(source) == 0 || yamada.validation.ModelValidator.hasErrors(diagnostics)
                error("yamada:DocumentModel:UnsafePropertyEdit", "%s", ...
                    strjoin(string({diagnostics.Message}), newline));
            end

            % Reparse output without executing the app and check each requested literal.
            [parsed, ~] = candidate.editedSourceCandidate(source, sourcePatches);
            diagnostics = parsed.Diagnostics;
            if yamada.validation.ModelValidator.hasErrors(diagnostics)
                error("yamada:DocumentModel:UnsafePropertyEdit", "%s", ...
                    strjoin(string({diagnostics.Message}), newline));
            end
            reparsed = parsed.getComponentByName(component.Name);
            if isempty(reparsed)
                error("yamada:DocumentModel:UnsafePropertyEdit", "The edited component was not preserved by generation.");
            end
            states = parsed.getEffectivePropertyStates(reparsed.Id);
            for change = changes
                entry = reparsed.getProperty(string(change.Path));
                % A value implied by a call owns no token; its effective state is checked below.
                if yamada.source.AxesSettingPlacement.isImplied(entry), continue, end
                if isempty(entry) || entry.ValueKind ~= "literal" || ~isequaln(entry.LiteralValue, change.Value)
                    error("yamada:DocumentModel:UnsafePropertyEdit", ...
                        "Generated source does not retain requested property %s.", change.Path);
                end
            end
            obj.assertRequestedStates(states, changes);
            parsed.GeneratedText = source;
        end

        function assertRequestedStates(~, states, changes)
            % assertRequestedStates Reject requests lost to later setters or unresolved constraints.
            arguments (Input)
                ~
                states (1, :) struct
                changes (1, :) struct
            end
            prerequisites = false(numel(states));
            if ~isempty(states), prerequisites = yamada.model.PropertyApplicationPolicy.prerequisites([states.Definition]); end
            for change = changes
                stateIndex = find(arrayfun(@(state) state.Definition.Path == string(change.Path), states), 1);
                if isempty(stateIndex)
                    error("yamada:DocumentModel:UnsafePropertyEdit", "Property %s is not supported in this context.", change.Path);
                end
                state = states(stateIndex).Resolution;
                if ~state.IsKnown
                    error("yamada:DocumentModel:UnsafePropertyEdit", "Cannot confirm %s after initialization: %s", change.Path, state.Reason);
                end
                if ~yamada.model.PropertyStateResolver.matchesRequested(state, change.Value)
                    error("yamada:DocumentModel:UnsafePropertyEdit", ...
                        "Initialization changes requested %s to %s; update the constraining settings or choose a surviving value.", ...
                        change.Path, omal.LiteralEncoder.encode(state.EffectiveValue));
                end
                valueIndex = find(arrayfun(@(state) state.Definition.Path == "Value", states), 1);
                if ~isempty(valueIndex) && any(states(valueIndex).Resolution.ReasonCode == ["constraint", "adjustment"]) && ...
                        prerequisites(stateIndex, valueIndex)
                    error("yamada:DocumentModel:UnsafePropertyEdit", ...
                        "Cannot confirm Value after changing %s: %s", change.Path, states(valueIndex).Resolution.Reason);
                end
            end
        end

        function id = propertySettingId(~, entry)
            % propertySettingId Read the immutable occurrence targeted by a value edit.
            arguments (Input)
                ~
                entry (1, 1) yamada.model.PropertyEntry
            end
            arguments (Output)
                id (1, 1) double
            end

            id = 0;
            if isfield(entry.Metadata, "SourceSettingId")
                id = entry.Metadata.SourceSettingId;
            elseif isfield(entry.Metadata, "PendingSettingId")
                id = entry.Metadata.PendingSettingId;
            end
        end

        function assertPropertySettingTarget(obj, component, change, forward)
            % assertPropertySettingTarget Refuse history replay against a different occurrence.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                change (1, 1) struct
                forward (1, 1) logical
            end

            if obj.SourcePublication, return, end
            if ~isfield(change, "TargetSettingId") || change.TargetSettingId == 0, return, end
            entry = component.getProperty(string(change.Path));
            if forward && ~change.HadOldValue && isempty(entry), return, end
            if isempty(entry) || obj.propertySettingId(entry) ~= change.TargetSettingId
                error("yamada:DocumentModel:StalePropertySetting", ...
                    "Property history no longer targets the same source occurrence.");
            end
        end

        function mappings = updatedRenameMappings(~, mappings, componentId, kind, oldName, newName)
            % updatedRenameMappings Retarget all historical aliases without cascading source edits.
            arguments (Input)
                ~
                mappings struct
                componentId (1, 1) string
                kind (1, 1) string
                oldName (1, 1) string
                newName (1, 1) string
            end
            arguments (Output)
                mappings struct
            end

            for index = 1:numel(mappings)
                if mappings(index).ComponentId == componentId && mappings(index).Kind == kind && mappings(index).NewName == oldName
                    mappings(index).NewName = newName;
                end
            end
            existing = find(string({mappings.OldName}) == oldName & string({mappings.Kind}) == kind, 1);
            if isempty(existing)
                mappings(end + 1) = struct("ComponentId", componentId, "Kind", kind, "OldName", oldName, "NewName", newName);
            else
                mappings(existing).NewName = newName;
            end
        end

        function addComponentAt(obj, component, parentId, index)
            % addComponentAt Insert one record at a deterministic collection index.
            parent = obj.getComponent(parentId);
            component.ParentId = parentId;
            parent.addChild(component.Id);
            index = min(max(index, 1), numel(obj.Components) + 1);
            obj.Components = [obj.Components(1:index - 1), component, ...
                obj.Components(index:end)];
        end

        function removeComponentAt(obj, component)
            % removeComponentAt Remove one already-validated leaf without history.
            parent = obj.getComponent(component.ParentId);
            if ~isempty(parent)
                parent.removeChild(component.Id);
            end
            obj.Components(obj.Components == component) = [];
        end

        function recordHistory(obj, edit, preparedSource, parsedCandidate, preparedEdits)
            % recordHistory Publish an already prepared source candidate and retain only primary reversible edits.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
                preparedSource (1, 1) string = ""
                parsedCandidate yamada.model.DocumentModel = yamada.model.DocumentModel.empty
                preparedEdits struct = struct([])
            end
            if ~obj.SourcePublication && obj.SourceTracking
                obj.ensureCurrentSource();
                before = obj.CurrentSource;
                try
                    if strlength(preparedSource) > 0
                        text = preparedSource; diagnostics = yamada.model.Diagnostic.empty;
                    elseif isfield(edit, "SourceCandidateText") && strlength(edit.SourceCandidateText) > 0
                        text = edit.SourceCandidateText;
                        diagnostics = yamada.model.Diagnostic.empty;
                    else
                        [text, diagnostics, preparedEdits] = yamada.source.RoundTripGenerator().generate(obj);
                    end
                if yamada.validation.ModelValidator.hasErrors(diagnostics)
                    error("yamada:DocumentModel:UnsafeSourceCommit", "%s", strjoin(string({diagnostics.Message}), newline));
                end
                if isempty(preparedEdits), batch = obj.sourceDifference(before.Text, text);
                else, batch = yamada.source.SourcePatchBatch(before.Text, preparedEdits); end
                assert(batch.AfterText == text);
                if isempty(parsedCandidate)
                    [parsedCandidate, state] = obj.editedSourceCandidate(text, batch.Edits);
                else
                    state = before.withBatch(batch, "", parsedCandidate.sourceAnalysis());
                end
                obj.publishParsedSource(state, parsedCandidate, true);
                catch exception
                    obj.SourcePublication = true;
                    cleanup = onCleanup(@() obj.endSourcePublication());
                    obj.applyHistory(edit, false);
                    rethrow(exception)
                end
                edit.SourceForward = batch.Edits;
                edit.SourceInverse = batch.InverseEdits;
                edit.SourceBeforeId = before.StateId;
                edit.SourceAfterId = obj.CurrentSource.StateId;
            end
            if isfield(edit, "SourceCandidateText"), edit = rmfield(edit, "SourceCandidateText"); end
            if obj.HistoryIndex < numel(obj.History)
                % A replacement branch makes every previous checkpoint uncertain.
                obj.History = obj.History(1:obj.HistoryIndex);
                obj.HasSavedHistoryCheckpoint = false;
                obj.SavedHistoryIndex = NaN;
            end
            obj.History{end + 1} = edit;
            obj.HistoryIndex = numel(obj.History);
            if numel(obj.History) > obj.HistoryLimit
                obj.History(1) = [];
                obj.HistoryIndex = obj.HistoryIndex - 1;
                if obj.HasSavedHistoryCheckpoint
                    if obj.SavedHistoryIndex == 0
                        obj.HasSavedHistoryCheckpoint = false;
                        obj.SavedHistoryIndex = NaN;
                    else
                        obj.SavedHistoryIndex = obj.SavedHistoryIndex - 1;
                    end
                end
            end
            obj.IsDirty = true;
        end

        function applySubtreeReparentState(obj, id, rootState, parentStates, components, pending)
            % applySubtreeReparentState Restore one validated hierarchy and placement state.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                id (1, 1) string
                rootState (1, 1) struct
                parentStates struct
                components yamada.model.ComponentRecord
                pending cell
            end

            obj.Components = components;
            root = obj.getComponent(id);
            root.restoreProperties(rootState.Properties);
            % Source-backed replay derives current bindings from the primary patch.
            if ~obj.SourcePublication && isfield(rootState, "Settings"), root.restoreSettings(rootState.Settings); end
            root.ParentId = rootState.ParentId;
            for state = parentStates
                parent = obj.getComponent(state.Id);
                parent.replaceChildren(state.Children);
            end
            obj.PendingEdits = pending;
        end

        function applyHistory(obj, edit, forward)
            % applyHistory Apply or reverse one history record without recording it.
            switch edit.Kind
                case "subtree-reparent"
                    if forward
                        obj.applySubtreeReparentState(edit.RootId, edit.AfterRoot, edit.AfterParents, ...
                            edit.AfterComponents, edit.AfterPending);
                    else
                        obj.applySubtreeReparentState(edit.RootId, edit.BeforeRoot, edit.BeforeParents, ...
                            edit.BeforeComponents, edit.BeforePending);
                    end
                case "subtree-insert"
                    parent = obj.getComponent(edit.ParentId);
                    if forward
                        obj.Components = edit.AfterComponents;
                        children = edit.AfterChildren;
                    else
                        obj.Components = edit.BeforeComponents;
                        children = edit.BeforeChildren;
                    end
                    parent.replaceChildren(children);
                case "subtree-delete"
                    parent = obj.getComponent(edit.ParentId);
                    if forward
                        obj.Components = edit.AfterComponents;
                        obj.PendingEdits = edit.AfterPending;
                        children = edit.AfterChildren;
                    else
                        obj.Components = edit.BeforeComponents;
                        obj.PendingEdits = edit.BeforePending;
                        children = edit.BeforeChildren;
                    end
                    parent.replaceChildren(children);
                case "axes-inspector"
                    % Exact source is restored by the shared history publication.
                case "callback"
                    if forward, obj.CallbackEdits = edit.After; else, obj.CallbackEdits = edit.Before; end
                case "insert"
                    if forward
                        obj.addComponentAt(edit.Component, edit.ParentId, edit.Index);
                    else
                        obj.removeComponentAt(edit.Component);
                    end
                case "property-batch"
                    component = obj.getComponent(edit.ComponentId);
                    for index = 1:numel(edit.Changes)
                        obj.assertPropertySettingTarget(component, edit.Changes(index), forward);
                    end
                    for index = obj.historyOrder(numel(edit.Changes), forward)
                        change = edit.Changes(index);
                        if forward
                            if isfield(change, "OldEntry") && ~isempty(change.OldEntry)
                                component.removeProperty(change.Path);
                            end
                            component.setProperty(change.Path, change.NewValue);
                        else
                            obj.reversePropertyChange(component, change);
                        end
                    end
                case "grid-layout-edit"
                    for index = obj.historyOrder(numel(edit.Changes), forward)
                        change = edit.Changes(index);
                        component = obj.getComponent(change.ComponentId);
                        if forward
                            component.setProperty(change.Path, change.NewValue);
                        else
                            obj.reversePropertyChange(component, change);
                        end
                    end
            end
        end

        function [value, known, code] = effectiveValue(obj, id, path)
            % effectiveValue Resolve one effective property value of a component and its reason code.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                id (1, 1) string
                path (1, 1) string
            end
            arguments (Output)
                value
                known (1, 1) logical
                code (1, 1) string
            end

            value = []; known = false; code = "";
            states = obj.getEffectivePropertyStates(id);
            state = states(arrayfun(@(item) item.Definition.Path == path, states));
            if ~isscalar(state), return, end
            code = state.Resolution.ReasonCode;
            if state.Resolution.IsKnown
                value = state.Resolution.EffectiveValue; known = true;
            end
        end

        function changes = onOffInSourceStyle(obj, component, changes)
            % onOffInSourceStyle Write requested on/off states in the form of the value they replace.
            %   An owned value such as Enable = false or box(ax, 1) keeps its logical,
            %   numeric, or text form. A new setting, or one superseding a value that a
            %   call implies, is written as "on" or "off".
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                changes (1, :) struct
            end
            arguments (Output)
                changes (1, :) struct
            end

            registry = yamada.model.ComponentRegistry.current();
            parent = obj.getComponent(component.ParentId);
            parentFactory = "";
            if ~isempty(parent), parentFactory = parent.Factory; end
            definitions = registry.getEffectiveProperties(component.Factory, parentFactory, component.CreationArguments);
            onOffPaths = string({definitions([definitions.Editor] == "onOff").Path});
            for index = 1:numel(changes)
                [~, known] = yamada.model.OnOffState.read(changes(index).Value);
                if ~known || ~any(onOffPaths == string(changes(index).Path)), continue, end
                entry = component.getProperty(string(changes(index).Path));
                original = "";
                if ~isempty(entry) && ~yamada.source.AxesSettingPlacement.isImplied(entry)
                    original = entry.LiteralValue;
                end
                changes(index).Value = yamada.model.OnOffState.like(changes(index).Value, original);
            end
        end

        function changes = withAutomaticModes(obj, component, changes)
            % withAutomaticModes Select automatic values for edited parameters of their computation.
            %   An autoParameter path, such as XLimitMethod, only shapes the automatic value of
            %   its affected path, so editing it also requests that value's Mode as "auto"
            %   unless the batch sets the Mode or the Mode is already known to be automatic.
            %   restateDependentChanges applies the same rule first, so its plan sees these Modes.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                changes (1, :) struct
            end
            arguments (Output)
                changes (1, :) struct
            end

            definitions = obj.componentDefinitions(component);
            changes = obj.plannedAutomaticModes(component, definitions, changes, []);
        end

        function [changes, states] = plannedAutomaticModes(obj, component, definitions, changes, states)
            % plannedAutomaticModes Append automatic Modes, resolving states only when a Mode is in question.
            %   states is the component's current Inspector states, or empty until a caller needs them.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                definitions yamada.model.PropertyDefinition
                changes (1, :) struct
                states
            end
            arguments (Output)
                changes (1, :) struct
                states
            end

            modes = yamada.model.PropertyEditPlanner.automaticModePaths(definitions, changes);
            if isempty(modes), return, end
            if isempty(states), states = obj.getEffectivePropertyStates(component.Id); end
            changes = yamada.model.PropertyEditPlanner.withAutomaticModes(changes, modes, states);
        end

        function candidates = dependentCandidates(~, component, definitions, reaches, changes)
            % dependentCandidates Return transitive dependents of a batch that a restatement may change.
            %   A dependent is ordered transitively after a changed path and is either an editable
            %   unset property or an owned stored literal.
            arguments (Input)
                ~
                component (1, 1) yamada.model.ComponentRecord
                definitions yamada.model.PropertyDefinition
                reaches logical
                changes (1, :) struct
            end
            arguments (Output)
                candidates (1, :) string
            end

            paths = string({definitions.Path});
            changed = string({changes.Path});
            dependents = paths(any(reaches(ismember(paths, changed), :), 1));
            dependents = dependents(~ismember(dependents, changed));
            candidates = strings(1, 0);
            for path = dependents
                entry = component.getProperty(path);
                definition = definitions(paths == path);
                if (isempty(entry) && definition(1).IsEditable) || ...
                        (~isempty(entry) && entry.IsEditable && entry.ValueKind == "literal")
                    candidates(end + 1) = path; %#ok<AGROW>
                end
            end
        end

        function definitions = componentDefinitions(obj, component)
            % componentDefinitions Return the effective property surface of a component under its parent.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                definitions yamada.model.PropertyDefinition
            end

            parentFactory = "";
            if strlength(component.ParentId) > 0
                parent = obj.getComponent(component.ParentId);
                if ~isempty(parent), parentFactory = parent.Factory; end
            end
            definitions = yamada.model.ComponentRegistry.current().getEffectiveProperties( ...
                component.Factory, parentFactory, component.CreationArguments);
        end

        function order = historyOrder(~, count, forward)
            % historyOrder Order the changes of one history record for replay or reversal.
            %   Reversal runs last-to-first so a record captured part-way through a
            %   commit is undone in the reverse of the order it was applied.
            arguments (Input)
                ~
                count (1, 1) double
                forward (1, 1) logical
            end
            arguments (Output)
                order (1, :) double
            end

            if forward, order = 1:count; else, order = count:-1:1; end
        end

        function reversePropertyChange(~, component, change)
            % reversePropertyChange Restore one prior property value or its absent-property state.
            %   The restore holds whether or not the change was applied, so it also
            %   reverses a change interrupted between its removal and its setting.
            arguments (Input)
                ~
                component (1, 1) yamada.model.ComponentRecord
                change (1, 1) struct
            end

            if isfield(change, "OldEntry") && ~isempty(change.OldEntry)
                % A superseded call-implied value returns to its read-only call binding.
                component.removeProperty(change.Path);
                component.restoreProperty(change.OldEntry);
            elseif change.HadOldValue
                component.setProperty(change.Path, change.OldValue);
            else
                component.removeProperty(change.Path);
            end
        end

        function validateGridLayoutTarget(~, grid, component, path, value)
            % validateGridLayoutTarget Restrict a grid change set to its owned layout surface.
            arguments (Input)
                ~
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

        function name = uniqueComponentName(obj, base)
            % uniqueComponentName Make a valid unused MATLAB property name.
            name = string(matlab.lang.makeValidName(char(base)));
            suffix = 1;
            reserved = strings(1, 0);
            for item = obj.History
                edit = item{1};
                if edit.Kind == "rename", reserved = [reserved edit.OldName edit.NewName]; end %#ok<AGROW>
            end
            while ~isempty(obj.getComponentByName(name)) || any(reserved == name)
                suffix = suffix + 1;
                name = string(matlab.lang.makeValidName(char(base + suffix)));
            end
        end

        function name = displayName(~, factory)
            % displayName Convert a factory name into a readable property base.
            base = regexprep(char(factory), "^ui", "");
            name = string(upper(base(1)) + string(base(2:end)));
        end

        function position = nextAbsolutePosition(~, parent, defaultSize)
            % nextAbsolutePosition Choose a visible nonoverlapping default rectangle.
            arguments (Input)
                ~
                parent (1, 1) yamada.model.ComponentRecord
                defaultSize (1, 2) double = [100 30]
            end

            position = [20 20 defaultSize];
            count = numel(parent.Children);
            position(1:2) = position(1:2) + [20 20] * count;
        end
    end

    methods (Static, Access = private)
        function changes = clampedChanges(changes, candidates, states)
            % clampedChanges Append current bounded values clamped into newly requested Limits.
            arguments (Input)
                changes (1, :) struct
                candidates (1, :) string
                states (1, :) struct
            end
            arguments (Output)
                changes (1, :) struct
            end
            paths = string({changes.Path});
            if ~any(paths == "Limits"), return, end
            limits = changes(paths == "Limits").Value;
            if ~isnumeric(limits) || numel(limits) ~= 2, return, end
            for path = candidates(candidates == "Value")
                state = yamada.model.DocumentModel.pathState(states, path);
                if isempty(state) || ~state.IsKnown || ~isnumeric(state.EffectiveValue) || ...
                        ~any(state.ValuePolicy == ["boundedValue", "numericValue"])
                    continue
                end
                value = min(max(double(state.EffectiveValue), double(limits(1))), double(limits(2)));
                changes(end + 1) = struct("Path", path, "Value", {value}); %#ok<AGROW>
            end
        end

        function state = pathState(states, path)
            % pathState Return one property's resolution from Inspector states, or empty.
            arguments (Input)
                states (1, :) struct
                path (1, 1) string
            end
            arguments (Output)
                state yamada.model.PropertyState
            end
            state = yamada.model.PropertyState.empty;
            match = find(arrayfun(@(item) item.Definition.Path == path, states), 1);
            if ~isempty(match), state = states(match).Resolution; end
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
