classdef DocumentModel < handle
    % DocumentModel Hold shared state for new and parsed handle-based documents.
    %   This handle class owns document identity, ordered component records,
    %   source snapshots, diagnostics, unknown regions, and pending edits. It does
    %   not parse source, render UI controls, or generate MATLAB code itself.
    %
    %   Example:
    %       document = yamada.model.DocumentModel("ExampleApp");

    % Each property below names the classes that write it. A parser or factory
    % writes a document before any editor receives it; an edit writes it only
    % while publishing; a planner writes only its own detached candidate.

    properties (SetAccess = ?matlab.unittest.TestCase)
        % ClassName - MATLAB class name represented by this document.
        %   Only construction and a confirmed save assign it.
        ClassName string = ""
        % HistoryLimit - Maximum number of retained undoable operations.
        HistoryLimit double = 100
    end

    properties (SetAccess = {?yamada.source.AppSourceParser, ?yamada.ui.PreviewRenderer, ?matlab.unittest.TestCase})
        % FilePath - Optional path of the source file represented by the document.
        %   The preview copies it into its detached configuration documents.
        FilePath string = ""
    end

    properties (SetAccess = {?yamada.source.AppSourceParser, ?matlab.unittest.TestCase})
        % OriginalText - Exact source snapshot supplied to the parser.
        OriginalText string = ""
    end

    properties (SetAccess = ?yamada.source.AppSourceParser)
        % Encoding - Encoding preserved for opened source or used for new output.
        Encoding string = "UTF-8"
    end

    properties (SetAccess = {?yamada.source.AppSourceParser, ?yamada.model.NewAppFactory, ?matlab.unittest.TestCase})
        % LineEnding - Convention preserved for opened source or used for new output.
        LineEnding string = "CRLF"
    end

    properties (SetAccess = {?yamada.source.RoundTripGenerator, ?yamada.source.NewAppGenerator, ...
            ?yamada.model.operation.SubtreeEdit, ?matlab.unittest.TestCase})
        % GeneratedText - Latest generated or rewritten source preview.
        %   It is presentation data that no edit or check reads; the editor
        %   shows its own output through presentOutput.
        GeneratedText string = ""
    end

    properties (Dependent, SetAccess = private)
        % Diagnostics - Every current finding of the document, read-only.
        %   It joins, in order, the Open-time release warning, the source
        %   findings, the model validation findings, the other load
        %   findings, the reports of the latest editor operation, and the
        %   preview reports. Each part has its own writer, so no caller can
        %   replace or erase the findings of another part.
        Diagnostics
        % SourceDiagnostics - Diagnostics of the source classification, in analysis order, read-only.
        %   They are the diagnostics that SourceFindings holds.
        SourceDiagnostics
        % UnknownRegions - Preserved source regions the editor does not interpret, read-only.
        %   They are the regions that SourceFindings holds, and model inputs.
        UnknownRegions
    end

    properties (SetAccess = private)
        % LoadDiagnostics - Findings about the file this document was loaded from.
        %   They describe the bytes as read, such as a UTF-8 BOM, so edits and
        %   validation keep them. A successful save, which writes no BOM,
        %   ends the BOM notice.
        LoadDiagnostics yamada.model.Diagnostic = yamada.model.Diagnostic.empty
        % SourceFindings - The source classification, in analysis order.
        %   Each record keys one rule's diagnostic, region, or both by the
        %   statement occurrence, stage, and execution site, so a diagnostic
        %   and the region of the same rule move and leave together. The
        %   parser and the source update of each edit publish the whole
        %   list before the edit's input revision is settled; validation,
        %   generation, and presentation never write it.
        SourceFindings yamada.model.SourceFinding = yamada.model.SourceFinding.empty
        % ValidationDiagnostics - Model validation findings, in component and check order.
        %   Each carries the check that produced it. A run replaces only the
        %   findings of the checks it completed, and the findings of a
        %   removed component leave with it.
        ValidationDiagnostics yamada.model.Diagnostic = yamada.model.Diagnostic.empty
    end

    properties (SetAccess = {?yamada.model.operation.SubtreeEdit, ?matlab.unittest.TestCase})
        % PendingEdits - Structured edits awaiting source application.
        %   A move adds its request to a detached candidate before planning it.
        PendingEdits cell = {}
    end

    properties (SetAccess = {?yamada.source.AppSourceParser, ?yamada.model.SourceEffectSummary, ...
            ?yamada.model.SourceLiteralTransaction, ?yamada.model.SourceLiteralBatchTransaction, ...
            ?yamada.source.PropertySourcePlan, ?yamada.source.PropertyInsertionPlanner, ?matlab.unittest.TestCase})
        % Metadata - Extensible document data not interpreted by the core model.
        %   Source planners mark only their detached candidates.
        Metadata struct = struct()
    end

    properties (SetAccess = private)
        % History - Reversible editor operations, ordered from oldest to newest.
        History cell = {}
        % HistoryIndex - Number of operations currently applied in History.
        HistoryIndex double = 0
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

    properties (GetAccess = ?yamada.model.EditOperation, SetAccess = private)
        % CurrentSource - Exact published source with its analysis and state identity.
        CurrentSource yamada.model.CurrentSourceState = yamada.model.CurrentSourceState.empty
    end

    properties (Access = private)
        % Source edits are tracked once the document has parsed or emitted its canonical source.
        SourceTracking logical = false
        SourcePublication logical = false
        SourceInputRevision uint64 = uint64(0)
        HasPublishedInputStamp logical = false
        % What the classification SourceFindings holds was checked against: StateId, the source state;
        % BeforeText, the source its decisions started from; Previous, the findings they decided;
        % Registry, the catalog; Model, the bindingDigest of the records; and Findings and Flags,
        % the findings and classification flags the check accepted. Empty until a check.
        ClassifiedSource struct = struct([])
        % Text and Owners: the owner (SourceLocationUpdate.statementOwners) of each statement of the
        % published source, read from the records when it was published or an edit began. StateId names
        % the source state a classification of this document read them for, "" otherwise.
        SourceOwners struct = struct([])
        % The record of the classification SourceFindings holds, which the next edit's classification may reuse.
        ClassificationRecord struct = struct([])
        SourceAnalysisData yamada.source.SourceAnalysis = yamada.source.SourceAnalysis.empty
        InputClock yamada.model.InputChangeClock = yamada.model.InputChangeClock.empty
        Evaluation yamada.model.EvaluationContext = yamada.model.EvaluationContext.empty
        CallbackPreparation struct = struct()
        PlanBaseline yamada.model.EvaluationBaseline = yamada.model.EvaluationBaseline.empty
        PlannedValidation logical = false
        Validation yamada.model.ValidationReuse = yamada.model.ValidationReuse.empty
        ShadowReplay logical = false
        SavedHistoryIndex double = NaN
        HasSavedHistoryCheckpoint logical = false
        ComponentLookup dictionary = dictionary(string([]), [])
        ComponentLookupRevision uint64 = intmax("uint64")
        StructureClock yamada.model.InputChangeClock = yamada.model.InputChangeClock.empty
        SettingStore yamada.model.SourceSettingStore = yamada.model.SourceSettingStore.empty
        % An edit transaction or a save confirmation claims the document while it runs.
        EditInProgress logical = false
        % Reports of the latest editor operation and of the preview are presentation
        % data: no edit, candidate, snapshot, or check copies or reads them.
        OperationReports yamada.model.Diagnostic = yamada.model.Diagnostic.empty
        PreviewReports yamada.model.Diagnostic = yamada.model.Diagnostic.empty
        % AppliedEdits counts recorded edits, Undo, and Redo; a failed edit restores it.
        % ReportedEdits is that count when the operation reports were presented.
        AppliedEdits double = 0
        ReportedEdits double = 0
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
        function recordSourceOwners(obj)
            % recordSourceOwners Record the owner of each published statement before an edit changes any record.
            %   An edit reads them to tell a moved statement from a deleted
            %   one after its own changes removed or moved records. Call it
            %   only while the document is published, so the records read
            %   as its source. Owners already recorded for the same text are
            %   kept.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            analysis = obj.SourceAnalysisData;
            text = obj.CurrentText;
            if isempty(analysis) || ~analysis.matches(text), return, end
            published = obj.SourceOwners;
            if ~isempty(published) && published.Text == text && ...
                    numel(published.Owners) == numel(analysis.Statements), return, end
            obj.SourceOwners = struct("Text", text, ...
                "Owners", yamada.model.SourceLocationUpdate.statementOwners(obj, analysis.Statements), "StateId", "");
        end

        function inputs = analysisInputs(obj)
            % analysisInputs Return the values that identify the inputs of the analysis results before an edit.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                inputs (1, 1) struct
            end
            [~, revision] = obj.inputStamp();
            inputs = struct("Context", obj.evaluationContext(), "Text", obj.CurrentText, "StateId", obj.CurrentSource.StateId, ...
                "Revision", revision, "HistoryIndex", obj.HistoryIndex);
        end

        function finishAnalysisUpdate(obj, kind, before)
            % finishAnalysisUpdate Complete the analysis results of the edited document before its edit ends.
            %   BEFORE is what analysisInputs returned before the edit, or
            %   empty for a document that was not published then. The
            %   publication steps of an edit update the results they know to
            %   change, but this step does not rely on their choice: it
            %   compares the inputs before and after the edit, repeats every
            %   affected check they only carried, and removes the affected
            %   cached results they only carried. An error leaves restoring
            %   the document to yamada.model.EditTransaction. The only model
            %   input it may write is a reference target that a publication
            %   step left outdated.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                kind (1, 1) yamada.model.EditKind
                before struct {mustBeScalarOrEmpty}
            end
            switch kind
                case yamada.model.EditKind.Copy
                    % A copy reads the document, so its results stay those of the same inputs.
                    assert(isempty(before) || isequal(before, obj.analysisInputs()), ...
                        "yamada:DocumentModel:IncompleteAnalysis", "A copy must not change the document it reads.");
                case {yamada.model.EditKind.SetProperties, yamada.model.EditKind.EditAxes, yamada.model.EditKind.EditGrid, ...
                        yamada.model.EditKind.InsertComponent, yamada.model.EditKind.DeleteComponent, ...
                        yamada.model.EditKind.Cut, yamada.model.EditKind.Paste, ...
                        yamada.model.EditKind.RenameComponent, yamada.model.EditKind.Reparent, ...
                        yamada.model.EditKind.EditCallback, yamada.model.EditKind.Undo, yamada.model.EditKind.Redo, ...
                        yamada.model.EditKind.ConfirmSave}
                    obj.settleAnalysis(before);
                otherwise
                    error("yamada:DocumentModel:IncompleteAnalysis", ...
                        "The %s operation has no analysis update.", string(kind));
            end
        end

        function claimEdit(obj, kind)
            % claimEdit Mark the document as owned by one running edit transaction.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                kind (1, 1) yamada.model.EditKind
            end
            if obj.EditInProgress
                error("yamada:EditTransaction:Busy", ...
                    "Cannot start %s while another edit or a save confirmation of this document is in progress.", string(kind));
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
        function settleAnalysis(obj, before)
            % settleAnalysis Complete the published analysis results of the current inputs and drop stale cached ones.
            %   The source results are published together with the source, so
            %   results of another text are an error here. Missing validation
            %   checks run now, which needs no parse. BEFORE is what
            %   analysisInputs returned before an edit, or empty when the
            %   results were computed for the current inputs from the start.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                before struct {mustBeScalarOrEmpty} = struct([])
            end
            % The analysis, the classification record, and the statement owners must describe the current text.
            analysis = obj.SourceAnalysisData; text = obj.CurrentText;
            assert(~isempty(analysis) && analysis.matches(text), "yamada:DocumentModel:IncompleteAnalysis", ...
                "The source analysis does not describe the current source.");
            record = obj.ClassificationRecord;
            assert(~isempty(record) && isequal(reshape(record.Texts, 1, []), string({analysis.Statements.Text})), ...
                "yamada:DocumentModel:IncompleteAnalysis", "The source classification does not describe the current source.");
            obj.recordSourceOwners();

            % Publication refreshes the targets before validation; one it missed makes the results below run again.
            obj.refreshReferenceTargets();

            % A current result that answers every check is kept; otherwise every check runs.
            obj.validatePropertyCommit();
            if ~isempty(before), obj.recheckImpact(before.Context); end

            % Stale caches would be ignored by their readers, but none is kept past an edit.
            if ~isempty(obj.Evaluation) && ~obj.Evaluation.matches(obj)
                obj.Evaluation = yamada.model.EvaluationContext.empty;
            end
            prepared = obj.CallbackPreparation;
            if ~isempty(fieldnames(prepared)) && ...
                    ~yamada.model.RevisionToken.isSame(prepared.Revision, obj.callbackRevision())
                obj.CallbackPreparation = struct();
            end
            obj.PlanBaseline = yamada.model.EvaluationBaseline.empty;
            if obj.ComponentLookupRevision ~= obj.StructureClock.Revision
                obj.ComponentLookup = dictionary(string([]), []);
                obj.ComponentLookupRevision = obj.StructureClock.Revision;
            end
        end

        function recheckImpact(obj, previous)
            % recheckImpact Repeat the checks and drop the states an edit affected but only carried from PREVIOUS.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                previous (1, 1) yamada.model.EvaluationContext
            end
            context = obj.evaluationContext();
            if context == previous, return, end
            impact = yamada.model.EditImpact(previous.inputs(), context.inputs());
            context.dropCarried(impact);
            performed = obj.Validation.Performed;
            if impact.ChangesDocument && ~all(ismember(["class|", "roots|"], performed))
                result = yamada.validation.ModelValidator.check(obj);
            else
                owners = impact.unanswered(yamada.validation.ModelValidator.requiredChecks(obj), performed);
                if isempty(owners), return, end
                [~, result] = yamada.validation.ModelValidator.validateOwners(obj, owners, true);
            end
            obj.Validation = obj.Validation.withChecked(result);
            obj.publishValidationFindings(obj.Validation.Diagnostics);
        end

        function rebindChangedOwners(obj, target, changed, state, batch, prior, recordedIds)
            % rebindChangedOwners Read again the settings of owners whose statements an edit changed.
            %   TARGET holds the records, which may be this document or a
            %   candidate of it; this document reserves the setting identities.
            %   A setting keeps the identity of the setting whose statement
            %   BATCH carries to its own. PRIOR instead gives recorded
            %   settings already in the edited source, as Undo restores them.
            %   Settings whose statements cannot be carried pair up in order.
            %   RECORDEDIDS lists, for a history replay, the identities each
            %   owner had in the source the replay returns to.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                target (1, 1) yamada.model.DocumentModel
                changed (1, :) string
                state (1, 1) yamada.model.CurrentSourceState
                batch (1, 1) yamada.source.SourcePatchBatch
                prior struct = struct("Id", {}, "Settings", {})
                recordedIds struct = struct("ComponentId", {}, "Identities", {})
            end
            identity = yamada.source.SourcePatchBatch(state.Text);
            if isempty(changed), return, end
            execution = yamada.model.SourceSettingRebinder.executionSequences(target, state, identity);
            for id = changed
                other = target.getComponent(id);
                % Choose the previous occurrences and the patch that carries them to the edited source.
                recorded = prior(string({prior.Id}) == id);
                previous = other.Settings; carrier = batch;
                if isscalar(recorded)
                    previous = yamada.model.PropertySetting.empty; carrier = identity;
                    for record = recorded.Settings
                        previous(end + 1) = yamada.model.PropertySetting(record.Path, record.Value, record.Location); %#ok<AGROW>
                    end
                end
                current = yamada.model.SourceSettingRebinder.read(target, other, state.Analysis, execution, state.StateId, ...
                    other.SourceSpans.Creation, yamada.model.SourceSettingRebinder.implicitCalls(previous, carrier));
                [settings, complete] = yamada.model.SourceSettingRebinder.identify(current.Settings, previous, carrier);
                % Restored settings are the recorded ones, so each pairs at its own statement.
                assert(~isscalar(recorded) || complete, "yamada:DocumentModel:UnsafeSubtreeEdit", ...
                    "A restored owner must return every setting it recorded, each at its own statement.");
                replayed = recordedIds(string({recordedIds.ComponentId}) == id);
                if isscalar(replayed)
                    assert(numel(replayed.Identities) == numel(settings), "yamada:DocumentModel:StalePropertySetting", ...
                        "A replayed owner must return every setting it recorded.");
                    settings = yamada.model.SourcePropertyHistory.restoreIdentities(settings, replayed.Identities);
                end
                settings = obj.canonicalizeSettings(settings);
                other.synchronizeSourceSettings(settings, current.FactoryArguments);
            end
        end

        function rebaseChangedOwner(~, target, component, batch, analysis, execution)
            % rebaseChangedOwner Move the creation of an owner whose settings are read again.
            %   Its settings are rebound afterwards, so only its declaration,
            %   creation, and creation sequence are carried here.
            arguments (Input)
                ~
                target (1, 1) yamada.model.ComponentRecord
                component (1, 1) yamada.model.ComponentRecord
                batch (1, 1) yamada.source.SourcePatchBatch
                analysis (1, 1) yamada.source.SourceAnalysis
                execution (1, 1) struct
            end
            [declaration, declared] = batch.mapSpan(component.SourceSpans.Declaration);
            [creation, created] = batch.mapSpan(component.SourceSpans.Creation);
            assert(declared && created, "yamada:DocumentModel:UnsafeSubtreeEdit", "A changed owner must keep its declaration and creation.");
            statement = analysis.statementIndices(creation);
            visits = find(execution.Trace.Order == statement);
            assert(isscalar(statement) && ~isempty(visits), "yamada:DocumentModel:UnsafeSubtreeEdit", "A changed owner must keep its creation event.");
            metadata = component.Metadata;
            metadata.InitializationCreationSequence = execution.Creation(visits(end));
            metadata.InitializationCreationCertain = isscalar(visits) && execution.Trace.Certain(visits(end));
            target.SourceSpans = struct("Declaration", declaration, "Creation", creation);
            if ~isequaln(target.Metadata, metadata), target.Metadata = metadata; end
        end
    end

    methods (Access = private)
        function adoptSavedSource(obj, checkpoint)
            % adoptSavedSource Rebase the source to the saved class name and advance the saved history position.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                checkpoint (1, 1) yamada.model.SavedSourceCheckpoint
            end

            % Validate before committing metadata or advancing the saved history position.
            checkpoint.assertCurrent(obj);
            if ~isempty(obj.CurrentSource) && checkpoint.ClassName ~= obj.ClassName
                % The checkpoint renamed the history before the file was written.
                [text, history] = checkpoint.renamedHistory(obj);
                batch = yamada.model.SourceHistoryRebaser.lineChanges(obj.CurrentText, text);
                % The renamed source keeps every statement, so each keeps its occurrence identity.
                parsed = obj.parseSource(text);
                parsed.keepOccurrences(obj, batch);
                obj.publishParsedSource(obj.CurrentSource.withBatch(batch, obj.CurrentSource.StateId), parsed);
                obj.History = history;
            end
            obj.SavedSource = checkpoint;
            obj.ClassName = checkpoint.ClassName;
            obj.FilePath = checkpoint.FilePath;
            obj.GeneratedText = checkpoint.SourceText;
            obj.markSaved();
            % The saved file has no BOM, so the notice about the loaded bytes ends.
            loaded = obj.LoadDiagnostics;
            if ~isempty(loaded), obj.LoadDiagnostics = loaded(string({loaded.Code}) ~= "utf8-bom"); end
            if ~isempty(obj.CurrentSource)
                obj.publishCurrentSource(obj.CurrentSource);
                obj.adoptValidationProof(checkpoint.validationProof());
            end
        end

        function keepOccurrences(obj, previous, batch)
            % keepOccurrences Give this parse's classification the statement identities of the document it edits.
            %   PREVIOUS holds the source before BATCH and this document the
            %   parse of the source after it. A statement that BATCH maps to
            %   an edited statement passes its identity on.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                previous (1, 1) yamada.model.DocumentModel
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            mapping = yamada.source.EditorSourceProjection.statementMap(previous.sourceAnalysis(), obj.sourceAnalysis(), batch);
            record = obj.ClassificationRecord; parsed = record.Occurrences;
            record.Occurrences(mapping(mapping > 0)) = previous.ClassificationRecord.Occurrences(mapping > 0);
            findings = obj.SourceFindings;
            for index = 1:numel(findings)
                at = find(parsed == findings(index).Occurrence, 1);
                if ~isempty(at), findings(index) = findings(index).withOccurrence(record.Occurrences(at)); end
            end
            obj.publishSourceFindings(findings, record);
        end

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
            fields = ["ClassName", "FilePath", "OriginalText", "GeneratedText", "LoadDiagnostics", ...
                "SourceFindings", "ValidationDiagnostics", ...
                "PendingEdits", "Encoding", "LineEnding", "Metadata", ...
                "History", "HistoryIndex", "HistoryLimit", "RootComponentId", "Components", ...
                "CallbackEdits", "IsDirty", "SavedSource", "ParseNotice", "CurrentSource", "AppliedEdits", ...
                "SourceTracking", "SourceInputRevision", "HasPublishedInputStamp", "ClassifiedSource", ...
                "ClassificationRecord", "SourceOwners", "SourceAnalysisData", "InputClock", "SavedHistoryIndex", ...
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

    methods (Access = {?yamada.model.IndexedSettingEdit, ?yamada.model.SourceSettingRebinder})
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

    methods (Access = ?yamada.source.AppSourceParser)
        function refreshReferenceTargets(obj)
            % refreshReferenceTargets Record the component that each static reference names now.
            %   A deletion, rename, move, or paste changes the target of a
            %   reference even when the statement of its owner stays, so every
            %   owner is read, whichever edit ran. A reference the rules do not
            %   admit keeps no target. A changed target advances the input
            %   revision, so call this before validation results are bound.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            published = obj.hasPublishedModel();
            for component = obj.Components
                for path = yamada.model.SubtreeReferencePolicy.Paths
                    entry = component.getProperty(path);
                    if isempty(entry), continue, end
                    target = yamada.model.SubtreeReferencePolicy.findTarget(obj, component, path, entry.SourceExpression);
                    metadata = entry.Metadata; recorded = isfield(metadata, "SubtreeReferenceId");
                    if isempty(target)
                        if ~recorded, continue, end
                        metadata = rmfield(metadata, "SubtreeReferenceId");
                    else
                        if recorded && metadata.SubtreeReferenceId == target.Id, continue, end
                        metadata.SubtreeReferenceId = target.Id;
                    end
                    entry.Metadata = metadata;
                end
            end
            % The targets are read from the published source, so the document stays published.
            if published, obj.SourceInputRevision = obj.InputClock.Revision; end
        end
    end

    methods (Access = {?yamada.model.NewAppFactory, ?yamada.source.AppSourceParser})
        function initializeSource(obj)
            % initializeSource Publish the canonical current source of a constructed document.
            %   The new-app factory and the file loader call it before an editor
            %   receives the document, so every edited document starts published
            %   with complete analysis results.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            obj.ensureCurrentSource();
            % The first edit reads complete analysis results, as every later edit does.
            obj.settleAnalysis();
        end
    end

    methods (Access = {?yamada.model.NewAppFactory, ?yamada.source.AppSourceParser, ?matlab.unittest.TestCase})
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
    end

    methods (Access = {?yamada, ?matlab.unittest.TestCase})
        function presentOutput(obj, source, reports)
            % presentOutput Show editor output and the reports of the operation that produced it.
            %   The source and reports are presentation data: no edit or
            %   check reads GeneratedText, and reports never accept or reject
            %   an edit. The reports replace those of the previous operation;
            %   findings that validation, the parser, or the load published
            %   are already in Diagnostics and are not reports. Pass an empty
            %   source to keep the shown output.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                source string {mustBeScalarOrEmpty}
                reports yamada.model.Diagnostic
            end
            assert(~any(reports.isValidation()), "yamada:DocumentModel:ValidationReport", ...
                "Validation findings are published by validation, not presented as reports.");
            if ~isempty(source), obj.GeneratedText = source; end
            obj.OperationReports = reshape(reports, 1, []);
            obj.ReportedEdits = obj.AppliedEdits;
        end

        function endReportsAfterEdit(obj)
            % endReportsAfterEdit End the operation reports once an edit has applied since they were presented.
            %   The reports describe the state the operation saw, such as a
            %   blocked save. A recorded edit, Undo, or Redo leaves that state;
            %   a gesture that changed nothing, such as renaming a component
            %   to its own name, keeps them.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            if obj.AppliedEdits ~= obj.ReportedEdits, obj.OperationReports = yamada.model.Diagnostic.empty; end
        end

        function presentPreview(obj, reports)
            % presentPreview Publish the reports of the current preview surface.
            %   The renderer returns every report of its surface after a complete
            %   or a partial update, so they replace all earlier preview reports.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                reports yamada.model.Diagnostic
            end
            assert(~any(reports.isValidation()), "yamada:DocumentModel:ValidationReport", ...
                "Validation findings are published by validation, not presented as reports.");
            obj.PreviewReports = reshape(reports, 1, []);
        end
    end

    methods (Access = ?yamada.validation.ModelValidator)
        function publishValidationResult(obj, result)
            % publishValidationResult Replace the published findings of the checks one validation run completed.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                result (1, 1) yamada.validation.ValidationResult
            end
            obj.publishValidationFindings(result.merge(obj.ValidationDiagnostics, obj));
        end
    end

    methods (Access = ?yamada.validation.ShadowVerification)
        function execution = shadowExecution(obj)
            % shadowExecution Return the execution index that the records of this parsed document give its source.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                execution (1, 1) struct
            end
            execution = yamada.model.SourceSettingRebinder.executionSequences(obj, obj.CurrentSource, ...
                yamada.source.SourcePatchBatch(obj.CurrentSource.Text));
        end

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

            % Validation findings: a full check of the copy, or only what the commit certified.
            diagnostics = yamada.model.Diagnostic.empty; certified = resolve;
            if resolve
                diagnostics = yamada.validation.ModelValidator.check(obj).Diagnostics;
            elseif ~isempty(obj.Validation) && obj.Validation.isCurrent(obj) && obj.Validation.isCovered()
                diagnostics = obj.Validation.Diagnostics; certified = true;
            end
            projected = struct("Code", {}, "Severity", {}, "Owner", {}, "Message", {}, "Check", {});
            for diagnostic = reshape(diagnostics, 1, [])
                owner = names(ids == diagnostic.ComponentId); if isempty(owner), owner = ""; end
                projected(end + 1) = struct("Code", diagnostic.Code, "Severity", diagnostic.Severity, ...
                    "Owner", owner, "Message", diagnostic.Message, "Check", diagnostic.Check); %#ok<AGROW>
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
                "Diagnostics", projected, "States", states);
        end
    end

    methods (Access = ?yamada.source.RoundTripGenerator)
        function diagnostics = generationDiagnostics(obj, names)
            % generationDiagnostics Check only unpublished input owners when an editor-owned baseline exists.
            %   The baseline must be completely validated, since its evidence
            %   answers every owner the bounded check skips; without one the
            %   document is validated as validate does.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                names (1, :) string = strings(1, 0)
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
            end
            if isempty(names) && obj.hasCurrentValidation()
                obj.publishValidationFindings(obj.Validation.Diagnostics);
                diagnostics = obj.reportValidation(obj.Validation.Diagnostics); return
            end
            % A bounded check needs a completely validated baseline to answer the owners it skips.
            previous = obj.planBaseline();
            if isempty(previous.validationEvidence())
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
            impact = previous.editImpact(obj.evaluationContext(), changed);
            [~, result] = yamada.validation.ModelValidator.validateOwners(obj, impact.Checked, true);
            % Earlier validation findings stay unless this check replaces them; other findings never enter.
            diagnostics = result.merge(obj.ValidationDiagnostics, obj);
            obj.publishValidationFindings(diagnostics);
            diagnostics = obj.reportValidation(diagnostics);
        end
    end

    methods (Access = private)
        function publishValidationFindings(obj, diagnostics)
            % publishValidationFindings Publish a complete set of validation findings.
            %   Source, load, operation, and preview findings are held apart,
            %   so they keep their places.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                diagnostics yamada.model.Diagnostic
            end
            assert(all(diagnostics.isValidation()), "yamada:DocumentModel:UnmarkedValidation", ...
                "Only model validation findings can replace validation findings.");
            obj.ValidationDiagnostics = reshape(diagnostics, 1, []);
        end

        function publishSourceClassification(obj, findings)
            % publishSourceClassification Publish a source classification, whose records carry diagnostics and regions together.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                findings yamada.model.SourceFinding
            end
            obj.SourceFindings = reshape(findings, 1, []);
        end

        function adoptClassification(obj, candidate, state)
            % adoptClassification Publish a candidate's classification for STATE, the state of the same text being published.
            %   The candidate's classification counts as checked when the
            %   candidate published it for its own current source: after
            %   reclassifySource, or by a parse of that source, whose state
            %   no edit prepared. A checked classification is adopted only
            %   by a document that holds what its decisions were made
            %   against: the source text the candidate started from, and the
            %   findings the decisions covered.
            %   publishCurrentSource then requires this document's records
            %   to read as the candidate's did.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                candidate (1, 1) yamada.model.DocumentModel
                state (1, 1) yamada.model.CurrentSourceState
            end
            id = "yamada:DocumentModel:UnclassifiedSource";
            source = candidate.CurrentSource;
            stamp = candidate.ClassifiedSource;
            assert(~isempty(source) && source.Text == state.Text, id, ...
                "A candidate's classification was not made for the source being published.");
            if ~isempty(source.Adoption)
                assert(~isempty(stamp) && stamp.StateId == source.StateId, id, ...
                    "A candidate's classification was not checked for the source being published.");
                assert(isequal(candidate.SourceFindings, stamp.Findings) && ...
                    isequal(yamada.model.DocumentModel.classificationFlags(candidate.Metadata), stamp.Flags), id, ...
                    "A candidate's findings or flags changed after its classification was checked.");
                assert(~isempty(obj.CurrentSource) && ~ismissing(stamp.BeforeText) && ...
                    stamp.BeforeText == obj.CurrentSource.Text && ...
                    isequal(stamp.Previous, obj.SourceFindings), id, ...
                    "A candidate's classification decided the findings of another source version.");
            end
            obj.publishSourceClassification(candidate.SourceFindings);
            if ~isempty(stamp), stamp.StateId = state.StateId; end
            obj.ClassifiedSource = stamp;
            obj.ClassificationRecord = candidate.ClassificationRecord;
        end

        function diagnostics = reportValidation(obj, diagnostics)
            % reportValidation Precede validation findings with the Open-time release warning, as validate reports them.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                diagnostics yamada.model.Diagnostic
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
            end
            diagnostics = reshape(diagnostics, 1, []);
            if isfield(obj.Metadata, "SourceReleaseDiagnostic")
                diagnostics = [obj.Metadata.SourceReleaseDiagnostic diagnostics];
            end
        end
    end

    methods (Access = {?yamada.model.SourceLiteralTransaction, ?yamada.model.SourceLiteralBatchTransaction})
        function publishAnnotations(obj, annotations)
            % publishAnnotations Publish the validation findings carried to an edited source.
            %   annotations is the struct that yamada.model.SourceLocationUpdate.annotations
            %   returns. Only the validation part is published here: the
            %   source findings are replaced by reclassifySource, which
            %   classifies every statement of the edited source.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                annotations (1, 1) struct
            end
            obj.publishValidationFindings(annotations.Validation);
        end

        function publishReclassifiedSource(obj, carried, state)
            % publishReclassifiedSource Classify the edited source of this document and publish it, as one step.
            %   CARRIED is the Source part of the annotations and STATE the
            %   source state the edit publishes. Call it once every record,
            %   setting, and span of the edited source is published.
            %   Nothing runs between the check of the classification and
            %   the publication, so neither the records the check read nor
            %   the findings and flags it accepted can change in between,
            %   and the publication does not compare them again.
            %   publishCurrentSource still compares them for a state whose
            %   classification another document, or an earlier step,
            %   checked.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                carried (1, 1) struct
                state (1, 1) yamada.model.CurrentSourceState
            end
            % Shadow verification records the edit path that publishes, named before any helper runs.
            caller = "";
            if yamada.validation.ShadowVerification.isEnabled()
                stack = dbstack(1);
                caller = "unknown";
                if ~isempty(stack), caller = string(stack(1).name); end
            end
            obj.reclassifySource(carried, state, obj.ClassificationRecord);
            obj.publishSourceState(state, caller);
        end

        function reclassifySource(obj, carried, published, previous)
            % reclassifySource Classify an edited source against the records the edit published.
            %   carried is the Source part of the annotations, and published
            %   the source state the edit publishes next. PREVIOUS is the
            %   classification record of the document that holds the
            %   published state before the edit, or an empty struct array
            %   when it has none. A structuralCandidate inherits that record
            %   from the document it was made from. The caller names it, so
            %   no record is read implicitly from the document being
            %   classified. Call it once
            %   every record, setting, and span of the edited source is
            %   published, and before the source effect summary is refreshed.
            %   The edited records decide what became of each statement the
            %   batch left unmapped (yamada.model.SourceLocationUpdate.resolveStatements).
            %   Every statement is classified again, and the document flags
            %   that statements contribute are replaced. Nothing is published unless
            %   verifySourceClassification accepts the grounds of the result.
            %   The check is stamped with what it was made against, so
            %   publishCurrentSource publishes the state only while the
            %   records and the catalog still read the same.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                carried (1, 1) struct
                published (1, 1) yamada.model.CurrentSourceState
                previous struct
            end
            carried = yamada.model.SourceLocationUpdate.resolveStatements(carried, obj);
            % The earlier record is reusable only for the statements it was made from.
            if ~isempty(previous) && ~isequal(previous.Texts, string({carried.Before.Statements.Text}))
                previous = struct([]);
            end
            carried.Occurrences = yamada.model.SourceLocationUpdate.keptOccurrences(carried, previous);
            record = yamada.source.SourceClassifier.reclassify(obj, carried, previous);
            yamada.model.DocumentModel.verifySourceClassification(obj, carried, published, record);
            % The published findings and flags are composed from the checked target log, and from nothing else.
            [findings, flags] = yamada.source.SourceClassifier.assemble(carried.Analysis.Statements, ...
                carried.Trace.Diagnostics, record);
            for field = string(fieldnames(flags))'
                obj.Metadata.(field) = flags.(field);
            end
            obj.publishSourceClassification(findings);
            obj.ClassifiedSource = struct("StateId", published.StateId, "BeforeText", carried.Batch.BeforeText, ...
                "Previous", carried.Previous, "Registry", {yamada.model.ComponentRegistry.current()}, ...
                "Model", yamada.source.SourceClassifier.bindingDigest(obj), "Findings", obj.SourceFindings, ...
                "Flags", yamada.model.DocumentModel.classificationFlags(obj.Metadata));
            record.Texts = string({carried.Analysis.Statements.Text});
            obj.ClassificationRecord = record;
            % The edited owners resolveStatements read are those publication records for the same state.
            obj.SourceOwners = struct("Text", published.Text, "Owners", carried.EditedOwners, ...
                "StateId", published.StateId);
        end
    end

    methods (Static, Access = private)
        function verifySourceClassification(document, carried, published, record)
            % verifySourceClassification Refuse a source classification whose grounds do not bind its result.
            %   DOCUMENT is the edited document, CARRIED the Source part of
            %   the annotations with resolved statements, PUBLISHED the
            %   source state the edit publishes next, and RECORD the target
            %   log that
            %   yamada.source.SourceClassifier.reclassify returned for
            %   CARRIED. The checks join, in turn, the decisions to the
            %   findings the document holds, each decision to the evidence
            %   of its statement's state, the record to every target of the
            %   edited source, and the result to the record. Each check
            %   raises yamada:DocumentModel:UnprovenClassification, so the
            %   edit transaction restores the published findings and flags.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                carried (1, 1) struct
                published (1, 1) yamada.model.CurrentSourceState
                record (1, 1) struct
            end
            id = "yamada:DocumentModel:UnprovenClassification";

            % The decisions join the source they were made against to the source being published.
            batch = carried.Batch;
            assert(carried.Before.matches(batch.BeforeText) && carried.Analysis.matches(batch.AfterText) && ...
                carried.Analysis.matches(published.Text), id, ...
                "The classification was prepared for another source version.");

            % The decisions cover exactly the findings the document publishes before the edit.
            assert(isequal(carried.Previous, document.SourceFindings), id, ...
                "The decisions cover other findings than the document holds.");

            % Every statement before the edit has one settled state; resolveStatements alone decides moved and deleted.
            statements = carried.Statements;
            assert(numel(statements) == numel(carried.Before.Statements), id, ...
                "A statement before the edit has no recorded state.");
            states = string({statements.State});
            mapped = reshape(carried.Mapping, 1, []) > 0;
            assert(all(ismember(states, ["unchanged" "changed" "moved" "deleted" "unmatched"])) && ...
                all(mapped == ismember(states, ["unchanged" "changed"])) && ...
                all([statements(states == "moved").MovedTo] > 0), id, ...
                "A statement before the edit has no settled state.");

            % Each finding before the edit starts one statement or none, recorded once in its order.
            assert(numel(carried.FindingStatements) == numel(carried.Previous), id, ...
                "A finding before the edit has no recorded statement.");

            % The target log holds exactly one completed target for each statement and visit, in classification
            % order and empty ones included: a target enters it only where its rules end or its replay succeeds.
            % The expected order comes from the edited analysis, not from the log.
            targets = yamada.source.SourceClassifier.targetsOf(numel(carried.Analysis.Statements), carried.Trace.Order);
            assert(isequal(reshape([record.Creations.Statement], 1, []), targets.Creations) && ...
                isequal(reshape([record.Visits.Statement], 1, []), reshape(carried.Trace.Order, 1, [])) && ...
                isequal(reshape([record.Visits.Pass], 1, []), targets.Passes), id, ...
                "The record does not hold one target for each statement and visit of the edited source.");

            % The record keys findings with the identities the edit carried, and positions elsewhere.
            spans = [carried.Analysis.Statements.Span];
            occurrences = record.Prefix + ":" + string([spans.StartOffset]);
            occurrences(carried.Occurrences ~= "") = carried.Occurrences(carried.Occurrences ~= "");
            assert(isequal(record.Occurrences, reshape(occurrences, 1, [])), id, ...
                "The record keys findings with other statement identities than the edit carried.");
        end

        function diagnostics = boundFindings(diagnostics, joined)
            % boundFindings Give a parse's diagnostics the identities of the live records JOINED pairs with its records.
            %   JOINED maps each record identity of the parse to the live
            %   record publishParsedSource proved it reads as. A diagnostic
            %   whose identity names no record of the parse, such as an
            %   unresolved name, is kept as written.
            arguments (Input)
                diagnostics yamada.model.Diagnostic
                joined dictionary
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
            end
            for index = 1:numel(diagnostics)
                id = diagnostics(index).ComponentId;
                if strlength(id) == 0 || ~isKey(joined, id), continue, end
                diagnostics(index) = diagnostics(index).relocated(joined(id), diagnostics(index).SourceSpan);
            end
        end

        function findings = boundSourceFindings(parsed, joined)
            % boundSourceFindings Return a parse's source classification with the live identities JOINED gives (boundFindings).
            arguments (Input)
                parsed (1, 1) yamada.model.DocumentModel
                joined dictionary
            end
            arguments (Output)
                findings yamada.model.SourceFinding
            end
            findings = parsed.SourceFindings;
            for index = 1:numel(findings)
                if isempty(findings(index).Diagnostic), continue, end
                findings(index) = findings(index).withOutputs( ...
                    yamada.model.DocumentModel.boundFindings(findings(index).Diagnostic, joined), findings(index).Region);
            end
        end

        function rejected = isEditRejection(exception)
            % isEditRejection Tell whether an exception means that yamada refuses a candidate edit by design.
            %   A trial may give up its candidate only for these. Any other
            %   exception is a defect, which the caller must not hide.
            arguments (Input)
                exception (1, 1) MException
            end
            arguments (Output)
                rejected (1, 1) logical
            end
            rejected = any(string(exception.identifier) == ["yamada:DocumentModel:UnsafePropertyEdit", ...
                "yamada:DocumentModel:UnsafeSubtreeEdit", "yamada:ComponentRecord:ReadOnlyProperty", ...
                "yamada:PropertyInsertionPlanner:UnsafePlacement", "yamada:PropertySourcePlan:UnsafeCombinedPlacement", ...
                "yamada:FactoryCallEditor:UnsafeSource", "yamada:SourceSettingRebinder:NeedsModelParse", ...
                "yamada:SourceLiteralTransaction:WiderProof", "yamada:SourceLiteralTransaction:InvalidValue"]);
        end

        function settings = preparedIdentity(settings, previous)
            % preparedIdentity Give the settings of a new component the identities its prepared record reserved.
            %   A path the record and the source each set once keeps its
            %   identity; any other setting is new.
            arguments (Input)
                settings yamada.model.PropertySetting
                previous yamada.model.PropertySetting
            end
            arguments (Output)
                settings yamada.model.PropertySetting
            end
            keys = string({settings.Method}) + "|" + string({settings.Path});
            recorded = string({previous.Method}) + "|" + string({previous.Path});
            for index = 1:numel(settings)
                at = find(recorded == keys(index));
                if ~isscalar(at) || nnz(keys == keys(index)) ~= 1, continue, end
                settings(index) = settings(index).withIdentity(previous(at).Id, previous(at).SourceSnapshotId);
            end
        end

        function flags = classificationFlags(metadata)
            % classificationFlags Return the document flags that source classification writes, false when absent.
            arguments (Input)
                metadata (1, 1) struct
            end
            arguments (Output)
                flags (1, 1) struct
            end
            flags = struct("HasUnresolvedInitialization", false, "HasAxesSettingCalls", false, "HasImplicitAxesCalls", false);
            for field = string(fieldnames(flags))'
                if isfield(metadata, field), flags.(field) = metadata.(field); end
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
            proof = yamada.model.DocumentValidationProof(obj, obj.Validation.Result);
        end
    end

    methods (Access = {?yamada.model.SourceLiteralTransaction, ?yamada.model.SourceLiteralBatchTransaction})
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
                states, previous.States, paths, obj.Validation.Result, batch);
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
                "LoadDiagnostics", "SourceFindings", "ValidationDiagnostics", ...
                "Encoding", "LineEnding", "Metadata", "CallbackEdits", "PendingEdits"];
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
        function publishLoadFindings(obj, diagnostics)
            % publishLoadFindings Publish the findings about the loaded file itself.
            %   They include a read failure, rejected decoding or syntax, a
            %   source the parser refuses, and a UTF-8 BOM. They are not model
            %   inputs, so publishing them changes no input revision.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                diagnostics yamada.model.Diagnostic
            end
            assert(~any(diagnostics.isValidation()), "yamada:DocumentModel:ValidationSourceFinding", ...
                "Validation findings are not load findings.");
            obj.LoadDiagnostics = reshape(diagnostics, 1, []);
        end

        function publishSourceFindings(obj, findings, record)
            % publishSourceFindings Publish the classification of every statement of the parsed source.
            %   RECORD is what yamada.source.SourceClassifier.record returned
            %   for that classification, with the Texts of its statements.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                findings yamada.model.SourceFinding
                record struct = struct([])
            end
            obj.publishSourceClassification(findings);
            obj.ClassificationRecord = record;
        end

        function finishParsedSource(obj, result, fullValidation)
            % finishParsedSource Bind completed full-load validation and resolved states to the final input revision.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                result (1, 1) yamada.validation.ValidationResult
                fullValidation (1, 1) logical
            end
            obj.publishValidationFindings(result.Diagnostics);
            [~, revision] = obj.inputStamp();
            obj.SourceInputRevision = revision;
            obj.HasPublishedInputStamp = true;
            if fullValidation && ~yamada.validation.ModelValidator.hasErrors(result.Diagnostics)
                if all(arrayfun(@yamada.model.SourceOwnership.hasSource, obj.Components))
                    yamada.model.SourceSettingRebinder.executionSequences(obj, obj.CurrentSource, ...
                        yamada.source.SourcePatchBatch(obj.CurrentText));
                end
                obj.Validation = yamada.model.ValidationReuse(obj, obj.evaluationContext(), result, result.Completed);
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

        function owners = publishedOwners(obj, analysis)
            % publishedOwners Return the owner of each statement of ANALYSIS as its publication recorded it.
            %   The owners were read from the records when the source of
            %   ANALYSIS was published or the edit began, so an edit that
            %   changed the records since then does not change them. Without
            %   such a record, every statement reads as owned by none.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                analysis (1, 1) yamada.source.SourceAnalysis
            end
            arguments (Output)
                owners (1, :) string
            end
            owners = strings(1, numel(analysis.Statements));
            published = obj.SourceOwners;
            if ~isempty(published) && analysis.matches(published.Text) && numel(published.Owners) == numel(owners)
                owners = published.Owners;
            end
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

        function set.SourceFindings(obj, value)
            % set.SourceFindings Track the regions of a classification, which are semantic evaluation inputs.
            %   A change of diagnostics only is not a model input change.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                value
            end
            changed = ~isequaln(obj.SourceFindings.regions(), value.regions());
            obj.SourceFindings = value;
            if changed, obj.noteInput(); end
        end

        function value = get.SourceDiagnostics(obj)
            % get.SourceDiagnostics Return the diagnostics of the source classification.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                value yamada.model.Diagnostic
            end
            value = obj.SourceFindings.diagnostics();
        end

        function value = get.UnknownRegions(obj)
            % get.UnknownRegions Return the regions of the source classification.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                value yamada.model.UnknownSourceRegion
            end
            value = obj.SourceFindings.regions();
        end

        function value = get.Diagnostics(obj)
            % get.Diagnostics Join the findings of every part in their fixed order.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                value yamada.model.Diagnostic
            end
            release = yamada.model.Diagnostic.empty;
            if isfield(obj.Metadata, "SourceReleaseDiagnostic")
                release = reshape(obj.Metadata.SourceReleaseDiagnostic, 1, []);
            end
            value = [release reshape(obj.SourceDiagnostics, 1, []) reshape(obj.ValidationDiagnostics, 1, []) ...
                reshape(obj.LoadDiagnostics, 1, []) obj.OperationReports obj.PreviewReports];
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
                yamada.model.EditKind.InsertComponent, @() yamada.model.operation.ComponentEdit.insert(obj, factory, parentId, creationArguments, axesAttachment));
        end

        function [applied, paths] = editAxesInspector(obj,id,path,value,action)
            % editAxesInspector Validate and publish one axes setting with reversible source ownership.
            %   applied is false when the source already has the value. paths
            %   lists every property the edit changed, because a shared argument
            %   changes the Title and the Subtitle. The history position cannot
            %   tell either: it stays when a full history drops its oldest edit.
            arguments (Input)
                obj (1,1) yamada.model.DocumentModel
                id (1,1) string
                path (1,1) string
                value
                action (1,1) string
            end
            arguments (Output)
                applied (1,1) logical
                paths (1,:) string
            end

            % The body runs as one exclusive EditAxes transaction.
            before = obj.AppliedEdits;
            yamada.model.EditTransaction.run(obj, yamada.model.ComponentClipboard.empty, ...
                yamada.model.EditKind.EditAxes, @() yamada.model.operation.PropertyEdit.editAxes(obj, id, path, value, action));
            applied = obj.AppliedEdits ~= before;
            paths = strings(1, 0);
            if applied, paths = obj.History{obj.HistoryIndex}.Paths; end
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
                yamada.model.EditKind.SetProperties, @() yamada.model.operation.PropertyEdit.setProperties(obj, componentId, changes));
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
                yamada.model.EditKind.SetProperties, @() yamada.model.operation.PropertyEdit.commitChanges(obj, componentId, changes));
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
            catch exception
                if ~yamada.model.DocumentModel.isEditRejection(exception), rethrow(exception); end
                % A later stored value outside new Limits is clamped as a running component would.
                parsed = yamada.model.DocumentModel.empty;
                clamped = yamada.model.DocumentModel.clampedChanges(changes, candidates, before);
                if numel(clamped) > numel(changes)
                    try
                        parsed = obj.preflightPropertyChanges(componentId, clamped);
                        changes = clamped;
                    catch exception
                        if ~yamada.model.DocumentModel.isEditRejection(exception), rethrow(exception); end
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
                catch exception
                    if ~yamada.model.DocumentModel.isEditRejection(exception), rethrow(exception); end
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

            % Only edits publish through this path. Saving reads the published findings instead, and
            % validates its exact output when it reparses that output.
            % A result that does not answer every check is no proof, even for the current inputs.
            if ~isempty(obj.Validation) && obj.Validation.isCurrent(obj) && obj.Validation.isCovered()
                obj.publishValidationFindings(obj.Validation.Diagnostics);
                diagnostics = obj.reportValidation(obj.Validation.Diagnostics);
                return
            end
            % Without a current proof, the complete check is a declared fast-command fallback.
            fallback = yamada.validation.FastPathScope.allowFallback("unproven-baseline"); %#ok<NASGU>
            [diagnostics, ~, result] = yamada.validation.ModelValidator.validate(obj);
            obj.Validation = yamada.model.ValidationReuse(obj, obj.evaluationContext(), result, result.Completed);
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
                yamada.model.EditKind.EditGrid, @() yamada.model.operation.PropertyEdit.editGrid(obj, gridId, changes));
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

            % A save runs as an edit runs: it never interleaves with an edit, never touches a
            % document a failed restore left inconsistent, keeps a listener woken by the reparse
            % below from starting an edit, and restores the document if it fails partway.
            yamada.model.EditTransaction.run(obj, yamada.model.ComponentClipboard.empty, ...
                yamada.model.EditKind.ConfirmSave, @() obj.adoptSavedSource(checkpoint));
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
                yamada.model.EditKind.RenameComponent, @() yamada.model.operation.ComponentEdit.rename(obj, componentId, newName));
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
                yamada.model.EditKind.EditCallback, @() yamada.model.operation.CallbackEdit.apply(obj, componentId, name, action, requestedHandler));
        end

        function candidate = structuralCandidate(obj, evaluating)
            % structuralCandidate Clone mutable data and optionally inherit unchanged value resolutions.
            %   Without EVALUATING, the candidate inherits no evaluation
            %   states or validation, so it may be rebound but never
            %   classified, validated, or published.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                evaluating (1, 1) logical = true
            end
            arguments (Output)
                candidate (1, 1) yamada.model.DocumentModel
            end

            snapshot = yamada.model.SubtreeSnapshot(obj, obj.RootComponentId);
            candidate = yamada.model.DocumentModel(obj.ClassName);
            candidate.Components = snapshot.materialize();
            % Presentation reports belong to the shown document and are not copied.
            fields = ["FilePath", "OriginalText", "GeneratedText", "RootComponentId", ...
                "LoadDiagnostics", "SourceFindings", "ValidationDiagnostics", ...
                "Encoding", "LineEnding", "Metadata"];
            for field = fields, candidate.(field) = obj.(field); end
            candidate.CallbackEdits = obj.CallbackEdits;
            % Pending deletion records are read-only inputs to generation.
            candidate.PendingEdits = obj.PendingEdits;
            candidate.SourceAnalysisData = obj.SourceAnalysisData;
            candidate.CurrentSource = obj.CurrentSource;
            candidate.SourceOwners = obj.SourceOwners;
            % The classification record is inherited as a value, so a classification of the candidate
            % compares its targets with it. ClassifiedSource, the ground of publication, is not.
            candidate.ClassificationRecord = obj.ClassificationRecord;
            candidate.SourceTracking = obj.SourceTracking;
            candidate.ParseNotice = obj.ParseNotice;
            candidate.PlanBaseline = obj.PlanBaseline;
            if ~evaluating, return, end
            if isempty(candidate.PlanBaseline) || obj.hasCurrentValidation()
                % The candidate reads the source document's state only through a read-only baseline.
                candidate.PlanBaseline = yamada.model.EvaluationBaseline.empty;
                if ~isempty(obj.Evaluation)
                    candidate.PlanBaseline = yamada.model.EvaluationBaseline(obj.Evaluation, obj.validationEvidence());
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
                    candidate.Validation = yamada.model.ValidationReuse(candidate, current, obj.Validation.Result, strings(1, 0));
                    candidate.PlannedValidation = true;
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
                yamada.model.EditKind.DeleteComponent, @() yamada.model.operation.SubtreeEdit.remove(obj, id));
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
                yamada.model.EditKind.Reparent, @() yamada.model.operation.SubtreeEdit.reparent(obj, id, parentId, measuredPosition, targetCell, targetPosition));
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
                yamada.model.EditKind.Copy, @() yamada.model.operation.SubtreeEdit.copy(obj, id));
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
                yamada.model.EditKind.Paste, @() yamada.model.operation.SubtreeEdit.paste(obj, snapshot, parentId, measuredPosition, offset, preserveNames));
        end

        function undo(obj)
            % undo Reverse the most recent document edit.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end

            % The body runs as one exclusive Undo transaction.
            yamada.model.EditTransaction.run(obj, yamada.model.ComponentClipboard.empty, ...
                yamada.model.EditKind.Undo, @() yamada.model.operation.HistoryEdit.undo(obj));
        end

        function redo(obj)
            % redo Reapply the next edit in the document history.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end

            % The body runs as one exclusive Redo transaction.
            yamada.model.EditTransaction.run(obj, yamada.model.ComponentClipboard.empty, ...
                yamada.model.EditKind.Redo, @() yamada.model.operation.HistoryEdit.redo(obj));
        end
    end

    methods (Access = {?yamada.model.NewAppFactory, ?yamada.source.AppSourceParser, ...
            ?yamada.model.operation.ComponentEdit, ?yamada.model.operation.SubtreeEdit, ?matlab.unittest.TestCase})
        % Only document builders and commands add records, so a published
        % document never gains a component its source does not create.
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
    end

    methods (Access = ?yamada.model.EditOperation)
        function ensureCurrentSource(obj)
            % ensureCurrentSource Emit the initial canonical source once before the first user mutation.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            obj.SourceTracking = true;
            if ~isempty(obj.CurrentSource), return, end
            if strlength(obj.OriginalText) > 0
                obj.CurrentSource = yamada.model.CurrentSourceState(obj.OriginalText, obj.sourceAnalysis());
            else
                previousText = obj.GeneratedText;
                % A new document generates its first source once, even inside a fast command.
                fallback = yamada.validation.FastPathScope.allowFallback("initial-source");
                [text, diagnostics] = yamada.source.NewAppGenerator().generate(obj);
                clear fallback
                obj.GeneratedText = previousText;
                if yamada.validation.ModelValidator.hasErrors(diagnostics)
                    error("yamada:DocumentModel:UnsafeInitialSource", "%s", strjoin(string({diagnostics.Message}), newline));
                end
                obj.publishInitialGeneratedSource(text, diagnostics);
            end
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
            % Internal reparses do not run the Open-time release inference; the warning is load evidence.
            if isfield(obj.Metadata, "SourceReleaseDiagnostic") && ~isfield(parsed.Metadata, "SourceReleaseDiagnostic")
                parsed.Metadata.SourceReleaseDiagnostic = obj.Metadata.SourceReleaseDiagnostic;
                % Binding the validation again follows the metadata write.
                parsed.finishParsedSource(parsed.Validation.Result, true);
            end
            assert(numel(parsed.Components) == numel(obj.Components), ...
                "yamada:DocumentModel:SourceComponentMismatch", "Current source must retain the committed component set.");
            % Validate the complete join before changing any live record; findings follow this join.
            joined = dictionary(string([]), string([]));
            for component = obj.Components
                other = parsed.getComponentByName(component.Name);
                assert(~isempty(other) && component.Factory == other.Factory);
                joined(other.Id) = component.Id;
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
            % The parse classified the whole source, so its findings replace the source and
            % validation findings. They name its own records; bind them to the live records
            % joined by name. The load findings describe the file and stay.
            assert(parsed.CurrentText == state.Text, "yamada:DocumentModel:UnclassifiedSource", ...
                "The parse classified another source than the one being published.");
            obj.publishSourceClassification(yamada.model.DocumentModel.boundSourceFindings(parsed, joined));
            % A parse classifies its own records, which the live records now read as; it decided no earlier findings.
            obj.ClassifiedSource = struct("StateId", state.StateId, "BeforeText", missing, ...
                "Previous", yamada.model.SourceFinding.empty(1, 0), "Registry", {yamada.model.ComponentRegistry.current()}, ...
                "Model", yamada.source.SourceClassifier.bindingDigest(obj), "Findings", obj.SourceFindings, ...
                "Flags", yamada.model.DocumentModel.classificationFlags(parsed.Metadata));
            obj.ClassificationRecord = yamada.source.SourceClassifier.withIdentities(parsed.ClassificationRecord, joined);
            obj.publishValidationFindings(yamada.model.DocumentModel.boundFindings(parsed.ValidationDiagnostics, joined));
            obj.Metadata = parsed.Metadata;
            obj.publishCurrentSource(state.withAnalysis(parsed.sourceAnalysis()));
            obj.refreshReferenceTargets();
            obj.adoptValidationProof(parsed.captureValidationProof());
        end

        function recordPublishedEdit(obj, edit)
            % recordPublishedEdit Record an edit whose source the operation has already published.
            %   The history step keeps the source patches in edit instead of
            %   generating and publishing the source again.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
            end
            obj.SourcePublication = true;
            cleanup = onCleanup(@() obj.endSourcePublication()); %#ok<NASGU>
            obj.recordHistory(edit);
        end
    end

    methods (Access = ?yamada.model.operation.ComponentEdit)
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
            previous = obj.evaluationContext(); evidence = obj.validationEvidence(); ready = ~isempty(evidence);
            validation = yamada.model.SourceLocationUpdate.relocateDiagnostics(obj.ValidationDiagnostics, batch);
            execution = analysis.executionIndex();
            % The grounds of the classification are read before any record changes.
            annotations = yamada.model.SourceLocationUpdate.annotations(obj, batch, analysis, execution.Trace);
            projection = obj.prepareSettingProjection(batch, execution, strings(1, 0));
            updates = yamada.model.SourceLocationUpdate.empty;
            for component = obj.Components
                updates(end + 1) = yamada.model.SourceLocationUpdate(component, batch, ...
                    struct("SettingId", {}, "Value", {}), execution, analysis, obj.ownerSettingProjection(component, projection)); %#ok<AGROW>
                updates(end).assertApplicable();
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
                        statement = analysis.Statements(analysis.statementIndices(setting.SourceSpan));
                        record.Location.SourceExpression = yamada.source.PropertySettingSyntax.valueText(statement, setting.ValueSpan);
                    end
                    settings(index) = yamada.model.PropertySetting(record.Path, record.Value, record.Location);
                end
                component.synchronizeSourceSettings(settings, component.CreationArguments);
            end
            obj.publishValidationFindings(validation);
            trace = execution.Trace;
            obj.Metadata.InitializationContext = struct("Order", trace.Order, "Certain", trace.Certain, ...
                "Returns", trace.Returns, "Layout", analysis.Layout);
            % A rename changes statement text, so every statement is classified again like any edit.
            obj.publishReclassifiedSource(annotations.Source, state);
            % The new name may give a reference its target or take it away.
            obj.refreshReferenceTargets();
            % An identifier change preserves settings, execution order and every literal value.
            if ready
                context = obj.evaluationContext();
                impact = yamada.model.EditImpact(previous.inputs(), context.inputs(), id);
                for component = obj.Components
                    [resolved, found] = previous.lookup("states:" + component.Id);
                    if ~found || any(impact.Invalidated == component.Id), continue, end
                    resolved.States = resolved.States.withSourceSettings(component.Settings);
                    resolved.Diagnostics = yamada.model.SourceLocationUpdate.relocateDiagnostics(resolved.Diagnostics, batch);
                    context.rememberValidatedStates(component.Id, resolved, true);
                end
                % The relocated validation findings still hold outside the rename's impact.
                [~, checked] = yamada.validation.ModelValidator.validateOwners(obj, impact.Checked, true);
                result = checked.combine(yamada.validation.ValidationResult(validation, evidence.Completed), obj);
                obj.publishValidationFindings(result.Diagnostics);
                obj.Validation = yamada.model.ValidationReuse(obj, context, result, checked.Completed);
                obj.PlannedValidation = true;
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
    end

    methods (Access = ?yamada.model.operation.CallbackEdit)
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
                previous = yamada.model.EvaluationBaseline(context, obj.validationEvidence());
            end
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
            obj.adoptClassification(candidate, state);
            obj.Metadata = candidate.Metadata; obj.publishCurrentSource(state);
            % The adopted results bind to the inputs that include the refreshed targets.
            obj.refreshReferenceTargets();
            obj.adoptPlannedResult(candidate.plannedResult());
        end

        function stageCallbackEdits(obj, edits)
            % stageCallbackEdits Replace the callback intentions that the next source build applies.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edits yamada.model.CallbackEdit
            end
            obj.CallbackEdits = edits;
        end
    end

    methods (Access = ?yamada.model.operation.PropertyEdit)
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
                    "LoadDiagnostics", "SourceFindings", "ValidationDiagnostics", ...
                    "Encoding", "LineEnding", "Metadata"]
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

        function placements = aliasPlacements(obj, component, changes)
            % aliasPlacements Plan every written position alias that shares its rectangle with another alias.
            %   Each result holds the Path, the requested Value, and the Plan of
            %   PositionAliasPlacement. A request that repeats its stored value
            %   writes nothing unless a later alias gives the rectangle another
            %   value. A write without a safe place is rejected.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                changes (1, :) struct
            end
            arguments (Output)
                placements (1, :) struct
            end
            placements = struct("Path", {}, "Value", {}, "Plan", {});
            rectangles = ismember(string({changes.Path}), yamada.model.PositionGeometry.RectanglePaths);
            if ~any(rectangles) || ~yamada.model.SourceOwnership.hasSource(component), return, end
            definitions = obj.componentDefinitions(component);
            for index = find(rectangles)
                path = string(changes(index).Path);
                plan = yamada.source.PositionAliasPlacement.plan(obj, component, definitions, path);
                if plan.Action == "none", continue, end
                entry = component.getProperty(path);
                if ~isempty(entry) && isequaln(entry.LiteralValue, changes(index).Value)
                    state = yamada.model.DocumentModel.pathState(obj.getEffectivePropertyStates(component.Id), path);
                    if yamada.model.PropertyStateResolver.matchesRequested(state, changes(index).Value), continue, end
                end
                if plan.Action == "unresolved"
                    error("yamada:DocumentModel:UnsafePropertyEdit", ...
                        "%s cannot be written where it decides the rectangle. %s", path, plan.Reason);
                end
                placements(end + 1) = struct("Path", path, "Value", {changes(index).Value}, "Plan", plan); %#ok<AGROW>
            end
        end

        function assertAliasesDecided(obj, componentId, placements)
            % assertAliasesDecided Require each written alias to decide its shared rectangle in the published document.
            %   The plan chose the place, so another place is not tried. The
            %   enclosing edit transaction restores the document.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                placements (1, :) struct
            end
            if isempty(placements), return, end
            resolved = obj.getEffectivePropertyStates(componentId);
            states = [resolved.Resolution];
            for placement = placements
                if ~yamada.model.PositionAliasPolicy.decides(states, placement.Path, placement.Value)
                    error("yamada:DocumentModel:UnsafePropertyEdit", ...
                        "The written %s does not decide the rectangle after initialization.", placement.Path);
                end
            end
        end

        function [parsed, patches] = preflightPropertyChanges(obj, componentId, changes)
            % preflightPropertyChanges Validate generated candidate source before mutating live records.
            %   A setting that aliasPlacements moves is patched here with its new
            %   value; the generator writes the other changes. PATCHES are the
            %   edits of the current source that produce the candidate.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                changes (1, :) struct
            end
            arguments (Output)
                parsed (1, 1) yamada.model.DocumentModel
                patches struct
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
            moves = obj.aliasPlacements(obj.getComponent(componentId), changes);
            moves = moves(arrayfun(@(move) move.Plan.Action == "move", moves));
            candidate = obj.structuralCandidate();
            component = candidate.getComponent(componentId);
            for change = changes(~ismember(string({changes.Path}), string({moves.Path})))
                % A call-implied value is superseded by a new setting, as in the committed edit.
                if yamada.source.AxesSettingPlacement.isImplied(component.getProperty(string(change.Path)))
                    component.removeProperty(string(change.Path));
                end
                component.setProperty(string(change.Path), change.Value);
            end
            generator = yamada.source.RoundTripGenerator();
            [source, diagnostics, patches] = generator.generate(candidate);
            if strlength(source) == 0 || yamada.validation.ModelValidator.hasErrors(diagnostics)
                error("yamada:DocumentModel:UnsafePropertyEdit", "%s", ...
                    strjoin(string({diagnostics.Message}), newline));
            end
            if ~isempty(moves)
                % At a shared anchor the moved setting comes first, right after its decider.
                for move = moves
                    patches = [yamada.source.PositionAliasPlacement.moveEdits(obj, move.Plan, move.Value) patches]; %#ok<AGROW>
                end
                patches = yamada.source.SourceFormatting.cleanDeletions(obj.CurrentText, ...
                    yamada.source.CallbackSourceEdits.combineInsertions(patches));
                source = yamada.source.SourcePatchBatch(obj.CurrentText, patches).AfterText;
            end

            % Reparse output without executing the app and check each requested literal.
            [parsed, ~] = candidate.editedSourceCandidate(source, patches);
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
            evidence = yamada.validation.ValidationResult.empty;
            if carryValidation, evidence = obj.Validation.Result; end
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
            validation = prepared.validationResult();
            deferred = isfield(validation, "Deferred");
            % Deferred checks compare against the accepted state before this edit.
            if deferred, baseline = obj.planBaseline(); end
            prepared.applyModel(obj);
            [updates, token] = prepared.inputProjection();
            currentContext = yamada.model.EvaluationContext.projectSource(obj, previousContext, ...
                updates, id, string({changes.Path}), token);
            obj.Evaluation = currentContext;
            if prepared.CanReuseStates
                currentContext.inheritLiteralStates(previousContext, id, prepared.Batch, prepared.CanPreserveDocumentStates);
            end
            if deferred
                obj.validateAppliedLiterals(baseline, struct("ComponentId", id, "Changes", changes), prepared.Batch, false);
            elseif isfield(validation, "Proof") && obj.adoptValidationProof(validation.Proof, currentContext)
                % The exact complete candidate already supplied every dependency-scoped state.
            elseif validation.Ready
                currentContext.remember("states:" + id, struct("Definitions", validation.Definitions, ...
                    "States", validation.States, "Diagnostics", validation.StateDiagnostics));
                obj.Validation = yamada.model.ValidationReuse(obj, currentContext, validation.Result, "properties|" + id);
                obj.publishValidationFindings(validation.Result.Diagnostics);
            elseif carryValidation && prepared.CanReuseStates
                % The transaction proved the literals, not the owner's checks, so those run on the applied values.
                [~, checked] = yamada.validation.ModelValidator.validateOwners(obj, id);
                obj.Validation = yamada.model.ValidationReuse(obj, currentContext, yamada.validation.ValidationResult( ...
                    yamada.model.SourceLocationUpdate.relocateDiagnostics(evidence.Diagnostics, prepared.Batch), evidence.Completed), ...
                    strings(1, 0)).withChecked(checked);
                obj.publishValidationFindings(obj.Validation.Diagnostics);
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
            % Check the combined final state on the applied document against the accepted one.
            baseline = obj.planBaseline();
            prepared.applyModel(obj);
            obj.validateAppliedLiterals(baseline, rmfield(prepared.Specs, ["Placements", "RemovedIds"]), prepared.Batch, true);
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
                update.assertApplicable();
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
            trace = execution.Trace;
            annotations = yamada.model.SourceLocationUpdate.annotations(obj,batch,state.Analysis,trace);
            candidate.publishAnnotations(annotations);
            candidate.Metadata.InitializationContext = struct("Order",trace.Order,"Certain",trace.Certain, ...
                "Returns",trace.Returns,"Layout",state.Analysis.Layout);
            % Axes calls change the axes flags, so every statement is classified again.
            candidate.reclassifySource(annotations.Source, state, obj.ClassificationRecord);
            candidate.publishCurrentSource(state);
            baseline = obj.planBaseline();
            diagnostics = candidate.finishPlannedValidation(baseline,owner.Id,batch);
            assert(~yamada.validation.ModelValidator.hasErrors(diagnostics), ...
                "yamada:DocumentModel:UnsafeAxesSource","%s",strjoin(string({diagnostics.Message}),newline));

            % Commit the accepted setting delta and numeric position updates together.
            obj.publishSettingProjection(projection);
            for update = updates, update.applyValidated(obj.getComponent(update.ComponentId)); end
            owner.SourceSpans = updated.SourceSpans;
            owner.Metadata = updated.Metadata;
            owner.synchronizeSourceSettings(settings,factoryArguments);
            obj.adoptClassification(candidate, state);
            obj.Metadata = candidate.Metadata;
            obj.publishCurrentSource(state);
            context = yamada.model.EvaluationContext.projectSource(obj,previous,updates,owner.Id,paths,token);
            obj.adoptPlannedResult(candidate.plannedResult(),context);
        end

        function bound = prepareTrackedSource(obj)
            % prepareTrackedSource Start source tracking once and report whether the published input is current.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                bound (1, 1) logical
            end
            if isempty(obj.CurrentSource) || ~obj.SourceTracking
                obj.ensureCurrentSource();
            end
            [~, revision, tracked] = obj.inputStamp();
            bound = tracked && obj.HasPublishedInputStamp && revision == obj.SourceInputRevision;
        end
    end

    methods (Access = ?yamada.model.operation.SubtreeEdit)
        function edits = childReferenceDeletionEdits(obj, parent, child)
            % childReferenceDeletionEdits Retarget owned parent selections or remove their final reference.
            %   CHILD is about to leave PARENT, by a deletion or a move, and
            %   is still among its children.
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

        function detachSubtree(obj, ids, parentId, rootId)
            % detachSubtree Remove subtree records and unlink their root from its parent.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                ids (1, :) string
                parentId (1, 1) string
                rootId (1, 1) string
            end
            parent = obj.getComponent(parentId);
            obj.Components = obj.Components(~ismember(string({obj.Components.Id}), ids)); parent.removeChild(rootId);
        end

        function relinkSubtreeRoot(obj, id, parentId)
            % relinkSubtreeRoot Move one subtree root under another parent of this document.
            %   Only candidates use it; the live document applies a validated
            %   move through applySubtreeReparentState.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                id (1, 1) string
                parentId (1, 1) string
            end
            root = obj.getComponent(id);
            if root.ParentId ~= parentId
                obj.getComponent(root.ParentId).removeChild(id);
                obj.getComponent(parentId).addChild(id);
            end
            root.ParentId = parentId;
        end

        function orderChildren(obj, parentId, children)
            % orderChildren Put one parent's children of this candidate in a planned order.
            %   Only candidates use it; the order must list the same children.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                parentId (1, 1) string
                children (1, :) string
            end
            parent = obj.getComponent(parentId);
            assert(isequal(sort(children), sort(parent.Children)), "yamada:DocumentModel:InvalidChildOrder", ...
                "A planned child order must list the same children.");
            parent.replaceChildren(children);
        end

        function ids = creationOrder(obj)
            % creationOrder Return the component IDs in the order a parse of the current source creates the records.
            %   Every component must own a creation statement of the
            %   published source, as every component of a published document does.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                ids (1, :) string
            end
            analysis = obj.sourceAnalysis();
            statements = zeros(1, numel(obj.Components));
            for index = 1:numel(obj.Components)
                creation = obj.Components(index).SourceSpans.Creation;
                statements(index) = analysis.statementIndices(creation);
            end
            targets = yamada.source.SourceClassifier.targetsOf( ...
                numel(analysis.Statements), analysis.initialization().Order);
            [~, ranks] = ismember(statements, targets.Creations);
            [~, order] = sort(ranks);
            ids = string({obj.Components(order).Id});
        end

        function reorderComponents(obj, indices)
            % reorderComponents Put the components of this document in a new order.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                indices (1, :) double
            end
            assert(isequal(sort(indices), 1:numel(obj.Components)));
            obj.Components = obj.Components(indices);
        end
    end

    methods (Access = {?yamada.model.operation.CallbackEdit, ?yamada.model.operation.PropertyEdit, ?yamada.model.operation.SubtreeEdit, ?yamada.source.PropertyInsertionPlanner, ?yamada.source.PropertySourcePlan, ?yamada.source.SubtreeReparentSourceEdits})
        function [candidate, state] = editedSourceCandidate(obj, text, edits, stateId, baseline, relocatedIds, recordedIds)
            % editedSourceCandidate Bind only changed owners against projected lexical and initialization indexes.
            %   The classification of the candidate compares its targets
            %   with the classification record of this document, which a
            %   structuralCandidate inherits from the document it was made
            %   from. BASELINE is given for a callback edit only: the accepted
            %   state from before the edit staged its callbacks. RECORDEDIDS restores setting identities on replay; see
            %   rebindChangedOwners.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                text (1, 1) string
                edits (1, :) struct
                stateId (1, 1) string = ""
                baseline yamada.model.EvaluationBaseline {mustBeScalarOrEmpty} = yamada.model.EvaluationBaseline.empty
                relocatedIds (1, :) string = strings(1, 0)
                recordedIds struct = struct("ComponentId", {}, "Identities", {})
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
            % Without edits the analysis is the current one, whose sequence map belongs to the edit before it.
            if isempty(batch.Edits), projectionExecution.SequenceMap = 1:sum(execution.Counts); end
            projection = obj.prepareSettingProjection(batch, projectionExecution, changed);
            bulkSettings = false;
            if ~isempty(projected) && isfield(projection, "Before")
                % Publish the candidate's position columns once for all unmoved settings.
                candidateProjection = candidate.prepareSettingProjection(batch, projectionExecution, changed);
                bulkSettings = isfield(candidateProjection, "Before");
                if bulkSettings, candidate.publishSettingProjection(candidateProjection); end
            end
            rangeExecution = rmfield(projectionExecution, ["Trace" "ScopeMethods"]);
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
                    update.assertApplicable();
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
            omitted = find(execution.Owners == 0);
            for index = fliplr(omitted)
                candidate.removeComponentAt(candidate.getComponent(obj.Components(index).Id));
            end
            execution.Owners = execution.Owners(execution.Owners > 0); analysis.rememberExecution(execution);
            trace = execution.Trace;
            annotations = yamada.model.SourceLocationUpdate.annotations(obj, batch, analysis, trace);
            candidate.publishAnnotations(annotations);
            candidate.Metadata.InitializationContext = struct("Order", trace.Order, "Certain", trace.Certain, ...
                "Returns", trace.Returns, "Layout", analysis.Layout);
            if isfield(candidate.Metadata, "ResolvingCombinedPropertySource")
                candidate.Metadata = rmfield(candidate.Metadata, "ResolvingCombinedPropertySource");
            end
            candidate.OriginalText = state.Text;
            obj.rebindChangedOwners(candidate, changed, state, batch, struct("Id", {}, "Settings", {}), recordedIds);
            if isfield(obj.Metadata, "HasImplicitAxesCalls") && obj.Metadata.HasImplicitAxesCalls
                % Property-token edits preserve creation spans; relocation may change the current axes.
                spans = arrayfun(@(component) {component.SourceSpans.Creation}, obj.Components);
                [~, retained] = batch.mapSpanCells(spans);
                if ~all(retained), candidate.verifyAxesCallOwnership(text); end
            end
            % Every statement is classified again against the records the edit left.
            candidate.reclassifySource(annotations.Source, state, obj.ClassificationRecord);
            yamada.model.SourceEffectSummary.refresh(candidate);
            candidate.publishCurrentSource(state);
            if isempty(baseline)
                diagnostics = candidate.finishPlannedValidation(obj.planBaseline(), changed, batch);
            else
                [diagnostics, impact] = candidate.finishPlannedValidation(baseline, changed, batch);
                % A callback changes no property, so an error it cannot affect predates it and does not reject it.
                diagnostics = diagnostics(ismember(string({diagnostics.ComponentId}), impact.Checked));
            end
            if yamada.validation.ModelValidator.hasErrors(diagnostics)
                error("yamada:DocumentModel:UnsafeSourceCommit", "%s", strjoin(string({diagnostics.Message}), newline));
            end
        end
    end

    methods (Access = {?yamada.model.operation.PropertyEdit, ?yamada.model.operation.SubtreeEdit})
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
                if strlength(preparedSource) > 0
                    text = preparedSource; diagnostics = yamada.model.Diagnostic.empty;
                elseif isfield(edit, "SourceCandidateText") && strlength(edit.SourceCandidateText) > 0
                    text = edit.SourceCandidateText;
                    diagnostics = yamada.model.Diagnostic.empty;
                else
                    % Generation reports to this edit; the edited source's publication replaces its findings.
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
                ids = string({obj.Components.Id});
                settings = {obj.Components.Settings};
                if edit.Kind == "subtree-reparent"
                    % The moved root already shows its new state, so its recorded state names the earlier occurrences.
                    earlier = yamada.model.PropertySetting.empty;
                    for record = edit.BeforeRoot.Settings
                        earlier(end + 1) = yamada.model.PropertySetting(record.Path, record.Value, record.Location); %#ok<AGROW>
                    end
                    settings{ids == edit.RootId} = earlier;
                end
                obj.publishParsedSource(state, parsedCandidate, true);
                edit.OwnerIdentities = yamada.model.SourcePropertyHistory.ownerIdentities(ids, settings, {obj.Components.Settings});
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
            obj.AppliedEdits = obj.AppliedEdits + 1;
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
    end

    methods (Access = {?yamada.model.operation.ComponentEdit, ?yamada.model.operation.SubtreeEdit})
        function [candidate, state, context] = rebindComponentPublication(obj, candidate, batch, names, stateId, allocator, changed, prior)
            % rebindComponentPublication Bind emitted statements and rebase existing records without whole-source parsing.
            %   CONTEXT carries what classifyComponentPublication needs to
            %   classify and validate the rebound candidate.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                candidate (1, 1) yamada.model.DocumentModel
                batch (1, 1) yamada.source.SourcePatchBatch
                names (1, :) string
                stateId (1, 1) string = ""
                allocator (1, 1) yamada.model.DocumentModel = obj
                changed (1, :) string = strings(1, 0)
                prior struct = struct("Id", {}, "Settings", {})
            end
            arguments (Output)
                candidate (1, 1) yamada.model.DocumentModel
                state (1, 1) yamada.model.CurrentSourceState
                context (1, 1) struct
            end
            changedNames = strings(1, 0);
            for id = changed, changedNames(end + 1) = obj.getComponent(id).Name; end %#ok<AGROW>
            [analysis, additions] = obj.sourceAnalysis().withComponentPatches(batch, names, candidate, false, changedNames);
            execution = analysis.executionIndex();
            state = obj.CurrentSource.withBatch(batch, stateId, analysis);
            removed = string({obj.Components.Id}); removed = removed(~ismember(removed, string({candidate.Components.Id})));
            projection = obj.prepareSettingProjection(batch, execution, [removed changed]);
            for component = obj.Components
                other = candidate.getComponent(component.Id); if isempty(other), continue, end
                if ismember(component.Id, changed)
                    obj.rebaseChangedOwner(other, component, batch, analysis, execution); continue
                end
                update = yamada.model.SourceLocationUpdate(component, batch, struct("SettingId", {}, "Value", {}), ...
                    execution, analysis, obj.ownerSettingProjection(component, projection));
                update.assertApplicable(); update.applyToCandidate(other);
            end
            candidate.bindInsertedComponents(additions, names, analysis, state, allocator, true);
            if isfield(obj.Metadata, "HasImplicitAxesCalls") && obj.Metadata.HasImplicitAxesCalls
                candidate.verifyAxesCallOwnership(batch.AfterText);
            end
            trace = execution.Trace;
            annotations = yamada.model.SourceLocationUpdate.annotations(obj, batch, analysis, trace);
            candidate.publishAnnotations(annotations);
            candidate.Metadata.InitializationContext = struct("Order", trace.Order, "Certain", trace.Certain, ...
                "Returns", trace.Returns, "Layout", analysis.Layout);
            % Changed owners read their settings from the edited source before it is published.
            allocator.rebindChangedOwners(candidate, changed, state, batch, prior);
            ids = unique([string({candidate.Components(ismember(string({candidate.Components.Name}), names)).Id}) removed changed], "stable");
            context = struct("Source", annotations.Source, "Ids", ids, "Batch", batch);
        end

        function classifyComponentPublication(obj, candidate, state, context)
            % classifyComponentPublication Classify, summarize, and validate a candidate rebindComponentPublication prepared.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                candidate (1, 1) yamada.model.DocumentModel
                state (1, 1) yamada.model.CurrentSourceState
                context (1, 1) struct
            end
            % Every statement is classified again, so findings of removed records leave with them.
            candidate.reclassifySource(context.Source, state, obj.ClassificationRecord);
            yamada.model.SourceEffectSummary.refresh(candidate);
            candidate.publishCurrentSource(state);
            diagnostics = candidate.finishPlannedValidation(obj.planBaseline(), context.Ids, context.Batch);
            if yamada.validation.ModelValidator.hasErrors(diagnostics)
                error("yamada:DocumentModel:UnsafeSubtreeEdit", "%s", strjoin(string({diagnostics.Message}), newline));
            end
            assert(candidate.hasCurrentValidation(), ...
                "yamada:DocumentModel:InvalidPreparedSource", "The emitted component block must retain its accepted input checks.");
        end

        function [state, batch] = publishAppliedComponentPatches(obj, names, removed, applyMembership, changed)
            % publishAppliedComponentPatches Apply a membership change to the live document, then rebase and validate it.
            %   applyMembership changes this document's components and
            %   hierarchy and returns the source batch of the change. The
            %   batch is then published, and the edit
            %   is checked against the evaluation baseline taken before the
            %   change, so no cloned candidate carries the result. A
            %   rejection leaves restoring the document to the enclosing
            %   yamada.model.EditTransaction.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                names (1, :) string
                removed (1, :) string
                applyMembership (1, 1) function_handle
                changed (1, :) string = strings(1, 0)
            end
            arguments (Output)
                state (1, 1) yamada.model.CurrentSourceState
                batch (1, 1) yamada.source.SourcePatchBatch
            end

            % Capture the accepted state before the membership change.
            previous = obj.planBaseline();
            batch = applyMembership();

            % Prepare every surviving owner's rebased location before writing any of them.
            changedNames = strings(1, 0);
            for id = changed, changedNames(end + 1) = obj.getComponent(id).Name; end %#ok<AGROW>
            [analysis, additions] = obj.sourceAnalysis().withComponentPatches(batch, names, obj, false, changedNames);
            execution = analysis.executionIndex();
            annotations = yamada.model.SourceLocationUpdate.annotations(obj, batch, analysis, execution.Trace);
            state = obj.CurrentSource.withBatch(batch, "", analysis);
            % Inserted owners have no source statements yet; binding gives them their settings.
            inserted = string({obj.Components(ismember(string({obj.Components.Name}), names)).Id});
            projection = obj.prepareSettingProjection(batch, execution, [removed inserted changed]);
            updates = yamada.model.SourceLocationUpdate.empty;
            for component = obj.Components
                if ismember(component.Name, names) || ismember(component.Id, changed), continue, end
                update = yamada.model.SourceLocationUpdate(component, batch, struct("SettingId", {}, "Value", {}), ...
                    execution, analysis, obj.ownerSettingProjection(component, projection));
                update.assertApplicable(); updates(end + 1) = update; %#ok<AGROW>
            end

            % Publish the rebased locations, the emitted statements and the source.
            obj.publishSettingProjection(projection);
            for update = updates, update.applyValidated(obj.getComponent(update.ComponentId)); end
            for id = changed
                component = obj.getComponent(id);
                obj.rebaseChangedOwner(component, component, batch, analysis, execution);
            end
            obj.bindInsertedComponents(additions, names, analysis, state, obj);
            if isfield(obj.Metadata, "HasImplicitAxesCalls") && obj.Metadata.HasImplicitAxesCalls
                obj.verifyAxesCallOwnership(batch.AfterText);
            end
            obj.publishAnnotations(annotations);
            trace = execution.Trace;
            obj.Metadata.InitializationContext = struct("Order", trace.Order, "Certain", trace.Certain, ...
                "Returns", trace.Returns, "Layout", analysis.Layout);
            % Changed owners read their settings from the edited source before it is published.
            obj.rebindChangedOwners(obj, changed, state, batch);
            % Every statement is classified again, so findings of removed records leave with them.
            % The effect summary reads the published records, not the classification, so it may come first.
            yamada.model.SourceEffectSummary.refresh(obj);
            obj.publishReclassifiedSource(annotations.Source, state);
            % The check below binds its results to the inputs that include the refreshed targets.
            obj.refreshReferenceTargets();

            % Check the changed owners against the state accepted before the edit.
            diagnostics = obj.finishPlannedValidation(previous, unique([inserted removed changed], "stable"), batch);
            if yamada.validation.ModelValidator.hasErrors(diagnostics)
                error("yamada:DocumentModel:UnsafeSubtreeEdit", "%s", strjoin(string({diagnostics.Message}), newline));
            end
            assert(obj.hasCurrentValidation(), ...
                "yamada:DocumentModel:InvalidPreparedSource", "The emitted component block must retain its accepted input checks.");
        end
    end

    methods (Access = ?yamada.model.operation.SubtreeEdit)
        function assertUndoable(obj, edit, restored)
            % assertUndoable Reject a subtree edit applied to this document whose Undo would not give back RESTORED.
            %   The edit is applied but not yet recorded, so its Undo is
            %   prepared, as applyComponentHistory prepares it, on the edited
            %   document. RESTORED records the document before the edit;
            %   the rebound candidate must hold its components and settings,
            %   and the classified one its findings. A rejection leaves
            %   restoring the document to the enclosing
            %   yamada.model.EditTransaction.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
                restored (1, 1) yamada.model.RestoreRecord
            end
            try
                % A candidate equal to the validated document needs no classification; Shadow still checks it.
                reusable = restored.provesPublication() && ~yamada.validation.ShadowVerification.isEnabled();
                transition = obj.componentHistoryTransition(edit, false, ~reusable);
                [candidate, state, context] = obj.rebindComponentPublication(transition.Candidate, transition.Batch, ...
                    transition.Names, transition.StateId, obj, transition.Changed, transition.Prior);
                restored.assertBinding(candidate, state);
                if reusable, return, end
                obj.classifyComponentPublication(candidate, state, context);
                restored.assertPublication(candidate);
            catch cause
                exception = MException("yamada:DocumentModel:UnsafeSubtreeEdit", ...
                    "The edit is rejected because its Undo would not restore the source: %s", cause.message);
                throw(exception.addCause(cause));
            end
        end

        function assertReparentUndoable(obj, restored)
            % assertReparentUndoable Reject the move just recorded when its Undo would not give back RESTORED.
            %   The Undo is prepared on a candidate as applyRecordedHistory
            %   replays it: the recorded hierarchy first, then the inverse
            %   source patch. RESTORED records the document before the move.
            %   A rejection leaves restoring the document and its history to
            %   the enclosing yamada.model.EditTransaction.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                restored (1, 1) yamada.model.RestoreRecord
            end
            edit = obj.History{obj.HistoryIndex};
            try
                candidate = obj.structuralCandidate();
                [~, order] = ismember(string({edit.BeforeComponents.Id}), string({candidate.Components.Id}));
                % The inverse patch derives the settings, as it does during replay.
                candidate.SourcePublication = true;
                candidate.applySubtreeReparentState(edit.RootId, edit.BeforeRoot, edit.BeforeParents, ...
                    candidate.Components(order), edit.BeforePending);
                batch = yamada.source.SourcePatchBatch(obj.CurrentText, edit.SourceInverse);
                [undone, state] = candidate.editedSourceCandidate(batch.AfterText, batch.Edits, edit.SourceBeforeId, ...
                    yamada.model.EvaluationBaseline.empty, strings(1, 0), ...
                    yamada.model.DocumentModel.recordedOccurrences(edit, false));
                % The candidate lists its components by hierarchy; replay uses the recorded order.
                restored.assertBinding(undone, state, true);
                restored.assertPublication(undone, true);
            catch cause
                exception = MException("yamada:DocumentModel:UnsafeSubtreeEdit", ...
                    "The move is rejected because its Undo would not restore the source: %s", cause.message);
                throw(exception.addCause(cause));
            end
        end
    end

    methods (Access = {?yamada.model.operation.CallbackEdit, ?yamada.model.operation.PropertyEdit, ?yamada.model.operation.SubtreeEdit})
        function result = currentModelIsBound(obj)
            % currentModelIsBound Keep model changes that the source does not yet record out of the published literal fast path.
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
    end

    methods (Access = ?yamada.model.operation.HistoryEdit)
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

        function applyComponentHistory(obj, edit, forward)
            % applyComponentHistory Replay one inserted subtree by splicing its primary source patch and deriving indexes.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
                forward (1, 1) logical
            end
            [candidate, state, changed, children, order, adding] = obj.prepareComponentHistory(edit, forward);
            ids = string({edit.Snapshot.Records.Id});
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
        end

        function [candidate, state, changed, children, order, adding] = prepareComponentHistory(obj, edit, forward)
            % prepareComponentHistory Prepare the candidate that replaying a subtree edit publishes, leaving this document unchanged.
            %   applyComponentHistory publishes the candidate. A deletion
            %   prepares its own Undo through the same phases before it is
            %   committed, so no deletion is recorded that its Undo would
            %   then reject.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
                forward (1, 1) logical
            end
            arguments (Output)
                candidate (1, 1) yamada.model.DocumentModel
                state (1, 1) yamada.model.CurrentSourceState
                changed (1, :) string
                children (1, :) string
                order (1, :) string
                adding (1, 1) logical
            end
            transition = obj.componentHistoryTransition(edit, forward);
            [candidate, state, context] = obj.rebindComponentPublication(transition.Candidate, transition.Batch, ...
                transition.Names, transition.StateId, obj, transition.Changed, transition.Prior);
            obj.classifyComponentPublication(candidate, state, context);
            changed = transition.Changed; children = transition.Children;
            order = transition.Order; adding = transition.Adding;
        end

        function transition = componentHistoryTransition(obj, edit, forward, evaluating)
            % componentHistoryTransition Build the unbound candidate and source patch of one subtree history step.
            %   Without EVALUATING, the candidate is only rebound, as
            %   structuralCandidate describes.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
                forward (1, 1) logical
                evaluating (1, 1) logical = true
            end
            arguments (Output)
                transition (1, 1) struct
            end
            % A deletion patch also edits the statements of these surviving owners.
            changed = strings(1, 0); prior = struct("Id", {}, "Settings", {}); order = strings(1, 0);
            if isfield(edit, "ChangedOwners"), changed = edit.ChangedOwners; end
            % Undo restores their recorded settings, so each returns with its own identity.
            if ~forward && isfield(edit, "ChangedSettings"), prior = edit.ChangedSettings; end
            candidate = obj.structuralCandidate(evaluating); names = string({edit.Snapshot.Records.Name});
            ids = string({edit.Snapshot.Records.Id}); parent = candidate.getComponent(edit.ParentId);
            adding = forward ~= (edit.Kind == "source-subtree-delete");
            if adding
                inserted = edit.Snapshot.materialize(); candidate.Components = [candidate.Components inserted];
            else
                candidate.Components = candidate.Components(~ismember(string({candidate.Components.Id}), ids));
            end
            if forward
                children = edit.AfterChildren; edits = edit.SourceForward; stateId = edit.SourceAfterId;
            else
                children = edit.BeforeChildren; edits = edit.SourceInverse; stateId = edit.SourceBeforeId;
            end
            if isfield(edit, "BeforeOrder")
                order = edit.BeforeOrder; if forward, order = edit.AfterOrder; end
                [~, indices] = ismember(order, string({candidate.Components.Id})); candidate.Components = candidate.Components(indices);
            end
            parent.replaceChildren(children);
            batch = yamada.source.SourcePatchBatch(obj.CurrentText, edits);
            transition = struct("Candidate", candidate, "Batch", batch, "Names", names, "StateId", stateId, ...
                "Changed", changed, "Prior", {prior}, "Children", children, "Order", order, "Adding", adding);
        end

        function applyIdentifierHistory(obj, edit, forward)
            % applyIdentifierHistory Replay primary token edits and derive locations without a whole-source parse.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
                forward (1, 1) logical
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
            [analysis, ~] = analysis.withLiteralPatches(batch, omal.SourceSpan.empty, ...
                [], [], zeros(size(execution.Counts)), execution, strings(1, 0), mappings);
            obj.publishIdentifierPatch(batch, analysis, mappings, edit.ComponentId, name, stateId);
        end

        function applySourcePropertyHistory(obj, edit, forward)
            % applySourcePropertyHistory Apply primary text edits and derive current settings, positions and indexes anew.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
                forward (1, 1) logical
            end
            previousContext = obj.evaluationContext();
            evidence = obj.validationEvidence(); carryValidation = ~isempty(evidence);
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
            annotations = yamada.model.SourceLocationUpdate.annotations(obj, batch, state.Analysis, execution.Trace);
            updates = yamada.model.SourceLocationUpdate.empty;
            for component = obj.Components
                if component.Id == owner.Id, continue, end
                update = yamada.model.SourceLocationUpdate(component, batch, ...
                    struct("SettingId", {}, "Value", {}), execution, state.Analysis, ...
                    obj.ownerSettingProjection(component, projection));
                update.assertApplicable();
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
            obj.publishAnnotations(annotations);
            visits = find(execution.Trace.Order == state.Analysis.statementIndices(creation));
            owner.Metadata.InitializationCreationSequence = execution.Creation(visits);
            trace = execution.Trace;
            obj.Metadata.InitializationContext = struct("Order", trace.Order, "Certain", trace.Certain, ...
                "Returns", trace.Returns, "Layout", state.Analysis.Layout);
            obj.publishReclassifiedSource(annotations.Source, state);
            obj.Evaluation = yamada.model.EvaluationContext.projectSource(obj, ...
                previousContext, updates, edit.ComponentId, string({edit.Changes.Path}), token);
            changed = struct("ComponentId", {}, "Path", {});
            for path = string({edit.Changes.Path}), changed(end + 1) = struct("ComponentId", edit.ComponentId, "Path", path); end %#ok<AGROW>
            obj.carryHistoryValidation(previousContext, carryValidation, evidence, batch, changed);
        end

        function applySourceBatchHistory(obj, edit, forward)
            % applySourceBatchHistory Replay primary multi-owner edits and derive all positions from one maintained index.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
                forward (1, 1) logical
            end
            previousContext = obj.evaluationContext();
            evidence = obj.validationEvidence(); carryValidation = ~isempty(evidence);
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
            annotations = yamada.model.SourceLocationUpdate.annotations(obj, batch, state.Analysis, execution.Trace);
            updates = yamada.model.SourceLocationUpdate.empty;
            for component = obj.Components
                if ismember(component.Id, ids), continue, end
                update = yamada.model.SourceLocationUpdate(component, batch, ...
                    struct("SettingId", {}, "Value", {}), execution, state.Analysis, obj.ownerSettingProjection(component, projection));
                update.assertApplicable(); updates(end + 1) = update; %#ok<AGROW>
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
            obj.publishAnnotations(annotations);
            trace = execution.Trace;
            obj.Metadata.InitializationContext = struct("Order", trace.Order, "Certain", trace.Certain, ...
                "Returns", trace.Returns, "Layout", state.Analysis.Layout);
            obj.publishReclassifiedSource(annotations.Source, state);
            obj.Evaluation = yamada.model.EvaluationContext.projectSource(obj, previousContext, ...
                updates, ids, unique(string({edit.Changes.Path})), token);
            obj.carryHistoryValidation(previousContext, carryValidation, evidence, batch, edit.Changes);
        end

        function applyRecordedHistory(obj, edit, forward)
            % applyRecordedHistory Replay a model history entry and restore the source it recorded.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
                forward (1, 1) logical
            end
            obj.SourcePublication = isfield(edit, "SourceForward");
            cleanup = onCleanup(@() obj.endSourcePublication()); %#ok<NASGU>
            % Replaying the model changes the inputs, so the accepted state is read first.
            baseline = obj.planBaseline();
            obj.applyHistory(edit, forward);
            if edit.Kind ~= "callback", baseline = yamada.model.EvaluationBaseline.empty; end
            obj.restoreHistorySource(edit, forward, baseline);
        end

        function stepHistory(obj, forward)
            % stepHistory Move the history position after a replay and update the dirty state.
            %   Redo stays conservatively dirty even when it revisits a save point.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                forward (1, 1) logical
            end
            obj.AppliedEdits = obj.AppliedEdits + 1;
            if forward
                obj.HistoryIndex = obj.HistoryIndex + 1;
                obj.IsDirty = true;
            else
                obj.HistoryIndex = obj.HistoryIndex - 1;
                obj.IsDirty = ~(obj.HasSavedHistoryCheckpoint && ...
                    obj.HistoryIndex == obj.SavedHistoryIndex);
            end
        end
    end

    methods (Access = {?yamada.model.DocumentModel, ?yamada.model.RestoreRecord})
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
    end

    methods (Access = private)
        function resetSourceInput(obj)
            % resetSourceInput Invalidate derived revisions after an explicit input replacement.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            obj.CurrentSource = yamada.model.CurrentSourceState.empty;
            obj.HasPublishedInputStamp = false;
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
            % Classify the emitted statements, so the first edit finds the record a parse would leave.
            annotations = yamada.model.SourceLocationUpdate.annotations(candidate, ...
                yamada.source.SourcePatchBatch(text), analysis, trace);
            candidate.reclassifySource(annotations.Source, state, struct([]));
            yamada.model.SourceEffectSummary.refresh(candidate);
            candidate.publishCurrentSource(state);
            diagnostics = candidate.validatePropertyCommit();
            if yamada.validation.ModelValidator.hasErrors(diagnostics)
                error("yamada:DocumentModel:UnsafeInitialSource", "%s", strjoin(string({diagnostics.Message}), newline));
            end
            obj.publishParsedSource(state, candidate, true);
        end

        function evidence = validationEvidence(obj)
            % validationEvidence Return the complete validation of the current inputs, or empty when none is current.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                evidence yamada.validation.ValidationResult
            end
            evidence = yamada.validation.ValidationResult.empty;
            if obj.hasCurrentValidation(), evidence = obj.Validation.Result; end
        end

        function carryHistoryValidation(obj, previous, ready, evidence, batch, changes)
            % carryHistoryValidation Check changed dependency scopes and preserve the proven unrelated document baseline.
            %   evidence is the complete validation of previous; ready reports that one exists.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                previous (1, 1) yamada.model.EvaluationContext
                ready (1, 1) logical
                evidence yamada.validation.ValidationResult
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
                paths = string({changes.Path});
                local = yamada.model.EditImpact(previous.inputs(), context.inputs(), ids).IsLocal;
                [baseline, found] = previous.lookup("states:" + ids);
                if local && found && isequaln(baseline.Definitions, definitions)
                    context.inheritLiteralStates(previous, ids, batch, true);
                    [states, stateDiagnostics] = yamada.model.PropertyStateResolver.resolve(component, definitions, obj);
                    if isempty(stateDiagnostics)
                        try
                            result = yamada.validation.ModelValidator.prepareIndependentProperties(component, definitions, ...
                                states, baseline.States, paths, evidence, batch);
                        catch exception
                            if string(exception.identifier) ~= "yamada:SourceLiteralTransaction:InvalidValue", rethrow(exception), end
                            result = struct("Ready", false);
                        end
                        if result.Ready
                            context.rememberValidatedStates(ids, struct("Definitions", definitions, "States", result.States, ...
                                "Diagnostics", result.StateDiagnostics), false);
                            obj.Validation = yamada.model.ValidationReuse(obj, context, result.Result, "properties|" + ids);
                            obj.publishValidationFindings(result.Result.Diagnostics);
                            return
                        end
                    end
                end
            end
            % Replayed primary changes use the same bounded accepted-input checks.
            obj.finishPlannedValidation(yamada.model.EvaluationBaseline(previous, evidence), ids, batch);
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
            [owners, result, ready] = proof.rebind(obj);
            if ~ready, return, end
            if isempty(context), context = yamada.model.EvaluationContext.fromValidated(obj); end
            if ~context.matches(obj), return, end
            [currentClock, currentRevision, currentTracked] = obj.inputStamp();
            if ~currentTracked || currentClock ~= clock || currentRevision ~= revision, return, end
            % The proof does not tell which of its results its own document only carried.
            for owner = owners, context.rememberValidatedStates(owner.ComponentId, owner.Resolved, true); end
            obj.Evaluation = context; obj.Validation = yamada.model.ValidationReuse(obj, context, result, strings(1, 0));
            obj.publishValidationFindings(obj.Validation.Diagnostics); adopted = true;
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
            % Shadow verification records the edit path that publishes, named before any helper runs.
            caller = "";
            if yamada.validation.ShadowVerification.isEnabled()
                stack = dbstack(1);
                caller = "unknown";
                if ~isempty(stack), caller = string(stack(1).name); end
            end
            % A state an edit prepared is published only with a classification checked for that
            % state, the current catalog, and records that read as they did when it was checked.
            if ~isempty(state.Adoption)
                stamp = obj.ClassifiedSource;
                assert(~isempty(stamp) && stamp.StateId == state.StateId, "yamada:DocumentModel:UnclassifiedSource", ...
                    "An edited source can be published only after its classification was checked.");
                assert(~isempty(stamp.Registry) && stamp.Registry == yamada.model.ComponentRegistry.current() && ...
                    ~ismissing(stamp.Model) && stamp.Model == yamada.source.SourceClassifier.bindingDigest(obj), ...
                    "yamada:DocumentModel:UnclassifiedSource", ...
                    "The catalog or the records changed after the classification was checked.");
                assert(isequal(obj.SourceFindings, stamp.Findings) && ...
                    isequal(yamada.model.DocumentModel.classificationFlags(obj.Metadata), stamp.Flags), ...
                    "yamada:DocumentModel:UnclassifiedSource", ...
                    "The findings or flags changed after the classification was checked.");
            end
            obj.publishSourceState(state, caller);
        end

        function publishSourceState(obj, state, caller)
            % publishSourceState Publish STATE as the current source, after its classification was accepted.
            %   publishCurrentSource compares the classification stamp
            %   first; publishReclassifiedSource publishes right after its
            %   own check. CALLER is the function that called that entry,
            %   which shadow verification records as the publishing path.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                state (1, 1) yamada.model.CurrentSourceState
                caller (1, 1) string
            end
            obj.PlannedValidation = false;
            obj.CurrentSource = state;
            obj.SourceAnalysisData = state.Analysis;
            % The owners of the published statements, which the next edit reads as they are now. A
            % classification of this document read them for this state; its records still read the same.
            owners = obj.SourceOwners;
            if isempty(state.Analysis)
                obj.SourceOwners = struct([]);
            elseif isempty(owners) || owners.StateId ~= state.StateId || owners.Text ~= state.Text
                obj.SourceOwners = struct("Text", state.Text, ...
                    "Owners", yamada.model.SourceLocationUpdate.statementOwners(obj, state.Analysis.Statements), ...
                    "StateId", state.StateId);
            end
            obj.GeneratedText = state.Text;
            obj.PendingEdits = {};
            obj.CallbackEdits = yamada.model.CallbackEdit.empty;
            % A changed source advanced the input token above, so reads reject validation of the old one.
            obj.Metadata.SourceSnapshotText = state.Text;
            [clock, revision] = obj.inputStamp();
            obj.SourceInputRevision = revision;
            obj.HasPublishedInputStamp = true;
            assert(~isempty(clock));
            % Tests compare every analysis an edit prepared with a parse of the same text.
            if yamada.validation.ShadowVerification.isEnabled() && ~isempty(state.Adoption)
                yamada.validation.ShadowVerification.verifyAnalysis(state, caller);
            end
        end

        function validateAppliedLiterals(obj, previous, specs, batch, validateSchemas)
            % validateAppliedLiterals Check an applied literal edit and reject it before the edit commits.
            %   The source of the applied edit is already published here.
            %   The applied document is validated against the accepted
            %   state before the edit, so no clone carries the result. A
            %   rejection leaves restoring the document to the enclosing
            %   yamada.model.EditTransaction, which does not retry the
            %   request another way.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                previous (1, 1) yamada.model.EvaluationBaseline
                specs (1, :) struct
                batch (1, 1) yamada.source.SourcePatchBatch
                validateSchemas (1, 1) logical
            end

            % Validate the changed owners and retain unrelated diagnostics and states.
            diagnostics = obj.finishPlannedValidation(previous, string({specs.ComponentId}), batch);
            if yamada.validation.ModelValidator.hasErrors(diagnostics)
                error("yamada:DocumentModel:UnsafePropertyEdit", "%s", strjoin(string({diagnostics.Message}), newline));
            end

            % Each requested value must hold as the effective final value.
            for spec = specs
                states = obj.getEffectivePropertyStates(spec.ComponentId);
                if validateSchemas
                    definitions = [states.Definition];
                    transaction = yamada.model.PropertyStateResolver.transaction([states.Resolution]);
                    for change = spec.Changes, transaction = transaction.stage(string(change.Path), change.Value); end
                    message = yamada.validation.PropertyBatchValidator.validate(definitions, transaction);
                    if strlength(message) > 0
                        error("yamada:DocumentModel:UnsafePropertyEdit", "%s", message);
                    end
                    obj.assertRequestedStates(states, spec.Changes);
                    continue
                end
                definitions = [states.Definition]; resolutions = [states.Resolution];
                for change = spec.Changes
                    target = resolutions(string({definitions.Path}) == string(change.Path));
                    if ~(isscalar(target) && target.IsKnown && yamada.model.PropertyStateResolver.matchesRequested(target, change.Value))
                        error("yamada:DocumentModel:UnsafePropertyEdit", ...
                            "Requested property %s does not hold as its final value.", change.Path);
                    end
                end
            end
        end

        function [diagnostics, impact] = finishPlannedValidation(obj, previous, changed, batch)
            % finishPlannedValidation Check an edit's accepted inputs and retain unrelated diagnostics and states.
            %   Checks the edit does not repeat are carried only from the
            %   evidence of a completely validated baseline. Without that
            %   evidence every check runs, so the issued reuse never certifies
            %   a check that did not run.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                previous (1, 1) yamada.model.EvaluationBaseline
                changed (1, :) string
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
                impact (1, 1) yamada.model.EditImpact
            end
            registry = yamada.model.ComponentRegistry.current();
            context = obj.evaluationContext();
            impact = previous.editImpact(context, changed); invalidated = impact.Invalidated;
            [token, ~] = previous.revisionToken();
            evidence = previous.validationEvidence();
            if token.Registry ~= registry
                % Checks completed under another catalog answer nothing about this one.
                invalidated = string({obj.Components.Id});
                evidence = yamada.validation.ValidationResult.empty;
            end
            context.inheritPlannedStates(previous, invalidated, batch);

            published = obj.ValidationDiagnostics;
            if isempty(evidence)
                % Nothing certifies the checks this edit does not repeat, so every check runs again.
                fallback = yamada.validation.FastPathScope.allowFallback("unproven-baseline"); %#ok<NASGU>
                result = yamada.validation.ModelValidator.check(obj); performed = result.Completed;
            else
                % Checked owners repeat their owner checks. An owner the evidence never covered,
                % such as an inserted one, and a moved or renamed one also get the structure checks.
                unseen = impact.Checked(~ismember("identity|" + impact.Checked, evidence.Completed) | ...
                    ismember(impact.Checked, impact.Restructured));
                [~, result] = yamada.validation.ModelValidator.validateOwners(obj, setdiff(impact.Checked, unseen, "stable"));
                if ~isempty(unseen)
                    [~, structure] = yamada.validation.ModelValidator.validateOwners(obj, unseen, true);
                    result = structure.combine(result, obj);
                end
                performed = result.Completed;
                % The checks replace only their own earlier findings; the evidence answers the rest.
                result = result.combine(yamada.validation.ValidationResult(published, evidence.Completed), obj);
            end
            diagnostics = result.Diagnostics;
            % Validation publishes only its own findings; source findings belong to the source update.
            obj.publishValidationFindings(diagnostics);
            obj.Evaluation = context; obj.Validation = yamada.model.ValidationReuse(obj, context, result, performed);
            obj.PlannedValidation = true;
        end

        function plan = plannedResult(obj)
            % plannedResult Export independent cached values and validation findings for an already accepted source plan.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                plan (1, 1) struct
            end
            plan = struct("States", obj.Evaluation.stateValues(), "Result", obj.Validation.Result, ...
                "Performed", obj.Validation.Performed);
        end

        function adoptPlannedResult(obj, plan, context)
            % adoptPlannedResult Bind independent plan values to this exact post-edit input revision.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                plan (1, 1) struct
                context yamada.model.EvaluationContext = yamada.model.EvaluationContext.empty
            end
            if isempty(context), context = yamada.model.EvaluationContext.fromValidated(obj); end
            for owner = plan.States, context.rememberValidatedStates(owner.ComponentId, owner.Resolved, owner.Carried); end
            obj.Evaluation = context; obj.Validation = yamada.model.ValidationReuse(obj, context, plan.Result, plan.Performed);
            obj.publishValidationFindings(obj.Validation.Diagnostics); obj.PlannedValidation = true;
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

        function bindInsertedComponents(obj, statements, names, analysis, state, allocator, restoring)
            % bindInsertedComponents Recover only editor-emitted factory and property tokens with stable numeric identities.
            %   RESTORING is true when history returns recorded components to
            %   the source they were recorded in. Each setting then takes the
            %   identity of the one recorded occurrence at its statement, every
            %   recorded occurrence returns, and anything else rejects the
            %   restore. A new component keeps no recorded identity.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                statements omal.SourceStatement
                names (1, :) string
                analysis (1, 1) yamada.source.SourceAnalysis
                state (1, 1) yamada.model.CurrentSourceState
                allocator (1, 1) yamada.model.DocumentModel
                restoring (1, 1) logical = false
            end
            if isempty(statements), return, end
            execution = analysis.executionIndex();
            unchanged = yamada.source.SourcePatchBatch(state.Text);
            for name = names
                component = obj.getComponentByName(name); if isempty(component), continue, end
                % Locate the emitted declaration and factory, and the implicit calls this record held.
                declaration = omal.SourceSpan.empty; creation = declaration; implicit = declaration;
                for statement = statements
                    declared = omal.PropertyDeclarationSyntax.read(statement.Text);
                    if declared.Valid && ~declared.HasDefault && declared.Name == name
                        declaration = statement.Span;
                    elseif yamada.source.ComponentReference.creationTargetText(statement.Text) == name
                        creation = statement.Span;
                    elseif yamada.source.AxesSettingPlacement.restoredImplicitOwner(obj, names, statement) == name
                        implicit(end + 1) = statement.Span; %#ok<AGROW>
                    end
                end
                restoringUndeclared = component.Origin == "parsed" && isempty(component.SourceSpans.Declaration);
                assert(~isempty(creation) && (~isempty(declaration) || restoringUndeclared), ...
                    "yamada:DocumentModel:UnsafeSubtreeEdit", "Every new component needs its declaration and factory.");

                % Read the settings as a parse of the edited source does, then carry the recorded identities.
                current = yamada.model.SourceSettingRebinder.read(obj, component, analysis, execution, state.StateId, creation, implicit);
                parent = obj.getComponent(component.ParentId);
                root = component.Id == obj.RootComponentId && component.Factory == "uifigure" && isempty(parent) && current.ParentName == "";
                assert(root || ~isempty(parent) && current.ParentName == parent.Name, ...
                    "yamada:DocumentModel:UnsafeSubtreeEdit", "Emitted factories must match the prepared parent and positional arguments.");
                settings = current.Settings; previous = component.Settings;
                if restoring
                    [settings, complete] = yamada.model.SourceSettingRebinder.identify(settings, previous, unchanged);
                    assert(complete, "yamada:DocumentModel:UnsafeSubtreeEdit", ...
                        "A restored component must return every setting it recorded.");
                else
                    settings = yamada.model.DocumentModel.preparedIdentity(settings, previous);
                end
                settings = allocator.canonicalizeSettings(settings);
                component.Metadata.InitializationCreationSequence = current.CreationSequence;
                component.Metadata.InitializationCreationCertain = current.CreationCertain;
                component.SourceSpans = struct("Declaration", declaration, "Creation", creation);
                component.synchronizeSourceSettings(settings, current.FactoryArguments);
            end
        end

        function restoreHistorySource(obj, edit, forward, baseline)
            % restoreHistorySource Restore an already validated structural source patch after semantic history replay.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
                forward (1, 1) logical
                baseline yamada.model.EvaluationBaseline {mustBeScalarOrEmpty}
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
            recordedIds = yamada.model.DocumentModel.recordedOccurrences(edit, forward);
            [candidate, state] = obj.editedSourceCandidate(batch.AfterText, batch.Edits, stateId, baseline, strings(1, 0), recordedIds);
            if isempty(baseline)
                obj.publishParsedSource(state, candidate, true);
            else
                % A callback edit may keep errors it did not cause, which publishParsedSource rejects.
                obj.publishPlannedSource(state, candidate);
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

        function removeComponentAt(obj, component)
            % removeComponentAt Remove one already-validated leaf without history.
            parent = obj.getComponent(component.ParentId);
            if ~isempty(parent)
                parent.removeChild(component.Id);
            end
            obj.Components(obj.Components == component) = [];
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
                component.restoreProperties(change.OldEntry, Merge=true);
            elseif change.HadOldValue
                component.setProperty(change.Path, change.OldValue);
            else
                component.removeProperty(change.Path);
            end
        end
    end

    methods (Static, Access = private)
        function recorded = recordedOccurrences(edit, forward)
            % recordedOccurrences Return the setting identities a history step restores, by component.
            %   Occurrences the edit added or removed return with the
            %   identities it recorded for them.
            arguments (Input)
                edit (1, 1) struct
                forward (1, 1) logical
            end
            arguments (Output)
                recorded struct
            end
            recorded = struct("ComponentId", {}, "Identities", {});
            if ~isfield(edit, "OwnerIdentities"), return, end
            for owned = edit.OwnerIdentities
                identities = owned.Before; if forward, identities = owned.After; end
                recorded(end + 1) = struct("ComponentId", owned.ComponentId, "Identities", identities); %#ok<AGROW>
            end
        end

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
