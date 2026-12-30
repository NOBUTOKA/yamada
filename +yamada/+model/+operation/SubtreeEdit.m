classdef (Abstract) SubtreeEdit < yamada.model.EditOperation
    % SubtreeEdit Implement the edits that copy, delete, insert, or move a subtree.
    %   The static methods are the subtree bodies of the DeleteComponent,
    %   Copy, Cut, Paste, and Reparent operations. yamada.model.DocumentModel
    %   calls them for its own entry points, and yamada.model.ComponentClipboard
    %   calls copy, remove, and paste inside the transaction of a clipboard
    %   command, so Cut deletes and copies within one transaction.
    %
    %   Example (inside a ComponentClipboard method):
    %       snapshot = yamada.model.operation.SubtreeEdit.copy(document, id);
    %       yamada.model.operation.SubtreeEdit.remove(document, id);

    methods (Static, Access = {?yamada.model.DocumentModel, ?yamada.model.ComponentClipboard})
        function remove(document, id)
            % remove Preflight and delete a complete subtree as one history step.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                id (1, 1) string
            end

            document.ensureCurrentSource();
            if id == document.RootComponentId
                error("yamada:DocumentModel:RootDeletion", "The root component cannot be deleted.");
            end
            % Undo must give back the document as it is now, recorded before it changes.
            restored = yamada.model.RestoreRecord(document);
            snapshot = yamada.model.SubtreeSnapshot(document, id, false);
            ids = string({snapshot.Records.Id});
            removed = document.Components(ismember(string({document.Components.Id}), ids));
            % Repair the surviving parent's owned child references in the same history entry.
            root = document.getComponent(id); parent = document.getComponent(root.ParentId);
            before = document.CurrentSource;
            beforeChildren = parent.Children; beforeOrder = string({document.Components.Id});
            % One patch on the source before the edit repairs the parent and removes the subtree.
            referenceEdits = document.childReferenceDeletionEdits(parent, root);
            batch = yamada.model.operation.SubtreeEdit.deletionWithReferences(document.CurrentText, removed, referenceEdits);
            changed = strings(1, 0); recorded = struct("Id", {}, "Settings", {});
            if ~isempty(referenceEdits)
                % Undo returns the parent's settings with these identities.
                changed = parent.Id; recorded = struct("Id", parent.Id, "Settings", parent.settingSnapshot());
            end
            % The deletion is applied to the live document and then checked in place.
            document.publishAppliedComponentPatches(string({removed.Name}), ids, ...
                @() yamada.model.operation.SubtreeEdit.detached(document, ids, parent.Id, id, batch), changed);
            edit = struct("Kind", "source-subtree-delete", "ParentId", parent.Id, ...
                "Snapshot", snapshot, "InsertedComponents", removed, "BeforeChildren", beforeChildren, "AfterChildren", parent.Children, ...
                "BeforeOrder", beforeOrder, "AfterOrder", string({document.Components.Id}), ...
                "SourceForward", batch.Edits, "SourceInverse", batch.InverseEdits, ...
                "ChangedOwners", changed, "ChangedSettings", recorded, ...
                "SourceBeforeId", before.StateId, "SourceAfterId", document.CurrentSource.StateId);
            % Only a deletion whose Undo restores the subtree on the edited source is committed.
            document.assertUndoable(edit, restored);
            document.recordPublishedEdit(edit);
        end

        function snapshot = copy(document, id)
            % copy Capture the owned source fragments of a subtree for independent pastes.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                id (1, 1) string
            end
            arguments (Output)
                snapshot (1, 1) yamada.model.SubtreeSnapshot
            end
            if id == document.RootComponentId
                error("yamada:DocumentModel:UnsafeSubtreeCopy", "The document root cannot be copied.");
            end
            snapshot = yamada.model.SubtreeSnapshot(document, id, false);
            % Copy reads the committed source; check every owned creation span before capturing.
            if isempty(document.CurrentSource)
                error("yamada:DocumentModel:UnsafeSubtreeCopy", "Copy requires the current document source.");
            end
            for record = snapshot.Records
                if isempty(record.SourceSpans.Creation)
                    error("yamada:DocumentModel:UnsafeSubtreeCopy", "Every copied component needs its owned creation statement.");
                end
            end
            root = document.getComponent(id);
            parent = document.getComponent(root.ParentId);
            position = [];
            if parent.Factory ~= "uigridlayout" && ~root.isReleaseUnavailable()
                states = document.getEffectivePropertyStates(id);
                state = states(arrayfun(@(item) item.Definition.Path == "Position", states));
                if isscalar(state) && state.Resolution.IsKnown, position = state.Resolution.EffectiveValue; end
            end
            snapshot = snapshot.withSourceFragments( ...
                yamada.source.SubtreeSourceEdits.capture(document, snapshot), parent.Factory, position);
        end

        function component = paste(document, snapshot, parentId, measuredPosition, offset, preserveNames)
            % paste Insert independently named component records as one undoable edit.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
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
            document.ensureCurrentSource();
            plan = yamada.model.SubtreePlacementPlanner.prepare(document, snapshot, parentId, ...
                strings(1, 0), measuredPosition, offset);
            oldIds = string({snapshot.Records.Id});
            newIds = strings(size(oldIds));
            newNames = strings(size(oldIds));
            usedNames = [string({document.Components.Name}), string({document.CallbackEdits.HandlerName}), ...
                string(methods("handle"))', string(properties("handle"))', ...
                document.ClassName, "createComponents", "delete", "figureDeleted"];
            % Reserve identifiers in the effective source after pending deletions.
            naming = document.sourceAnalysis().nameIndex();
            usedNames = [usedNames, naming.Members(:)'];
            % A Cut name stays reusable when only method bodies still mention it:
            % those references are the author's code, not declared members.
            if ~preserveNames
                existingIdentifiers = string(regexp(naming.Code, '\w+', 'match'));
                usedNames = [usedNames, unique(existingIdentifiers(:)')];
            end
            usedIds = string({document.Components.Id});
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

            % Create fresh generated records in the live document and check them there;
            % original source offsets never become edit targets.
            parent = document.getComponent(parentId); beforeChildren = parent.Children;
            before = document.CurrentSource; beforeOrder = string({document.Components.Id});
            [~, batch] = document.publishAppliedComponentPatches(newNames, strings(1, 0), ...
                @() yamada.model.operation.SubtreeEdit.attachedCopies(document, snapshot, plan, parentId, newIds, newNames));
            frozen = yamada.model.SubtreeSnapshot(document, newIds(1));
            inserted = document.Components(ismember(string({document.Components.Id}), newIds));
            [~, order] = ismember(newIds, string({inserted.Id})); inserted = inserted(order); component = inserted(1);
            edit = struct("Kind", "source-subtree-insert", "ParentId", parentId, ...
                "Snapshot", frozen, "InsertedComponents", inserted, "BeforeChildren", beforeChildren, "AfterChildren", parent.Children, ...
                "BeforeOrder", beforeOrder, "AfterOrder", string({document.Components.Id}), ...
                "SourceForward", batch.Edits, "SourceInverse", batch.InverseEdits, ...
                "SourceBeforeId", before.StateId, "SourceAfterId", document.CurrentSource.StateId);
            document.recordPublishedEdit(edit);
        end
    end

    methods (Static, Access = private)
        function batch = detached(document, ids, parentId, rootId, batch)
            % detached Detach a subtree from the live document and return its prepared deletion batch.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                ids (1, :) string
                parentId (1, 1) string
                rootId (1, 1) string
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            document.detachSubtree(ids, parentId, rootId);
        end

        function batch = deletionWithReferences(text, removed, referenceEdits)
            % deletionWithReferences Plan a subtree deletion and its parent reference repairs on one source.
            %   A repair that removes a reference statement vacates its line
            %   with the subtree statements. A repair that retargets a name
            %   edits only inside the parent's statement, which lexical
            %   statement splitting keeps apart from every removed statement.
            arguments (Input)
                text (1, 1) string
                removed (1, :) yamada.model.ComponentRecord
                referenceEdits struct
            end
            arguments (Output)
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            removals = yamada.source.SubtreeSourceEdits.deletion(removed);
            retargets = struct("Start", {}, "End", {}, "Text", {});
            if ~isempty(referenceEdits)
                drops = string({referenceEdits.Text}) == "";
                removals = [removals referenceEdits(drops)];
                retargets = referenceEdits(~drops);
            end
            [~, order] = sort([removals.Start]);
            removals = yamada.source.SourceFormatting.completeLineDeletions(text, removals(order));
            batch = yamada.source.SourcePatchBatch(text, [removals retargets]);
        end

        function batch = attachedCopies(document, snapshot, plan, parentId, newIds, newNames)
            % attachedCopies Add fresh pasted records to a document and emit their source block.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                snapshot (1, 1) yamada.model.SubtreeSnapshot
                plan (1, 1) struct
                parentId (1, 1) string
                newIds (1, :) string
                newNames (1, :) string
            end
            arguments (Output)
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            % Create fresh generated records; original source offsets never become edit targets.
            oldIds = string({snapshot.Records.Id});
            inserted = yamada.model.ComponentRecord.empty;
            for index = 1:numel(oldIds)
                record = snapshot.Records(index);
                fresh = yamada.model.ComponentRecord(newIds(index), newNames(index), record.Factory, record.DeclaredType, "generated");
                % Components recover their settings from the inserted statements.
                fresh.CreationArguments = record.CreationArguments;
                fresh.Metadata = record.Metadata;
                fresh.IsEditable = record.IsEditable;
                inserted(end + 1) = fresh; %#ok<AGROW>
            end
            % The copied statements keep the order of the originals, so the document lists the copies as those create them.
            sequences = arrayfun(@(record) record.Metadata.InitializationCreationSequence, snapshot.Records);
            [~, creationOrder] = sort(sequences);
            for index = reshape(creationOrder, 1, [])
                destinationId = parentId;
                if index > 1, destinationId = newIds(oldIds == snapshot.Records(index).ParentId); end
                document.addComponent(inserted(index), destinationId);
            end
            for change = plan.Changes
                if change.Remove, inserted(1).removeProperty(change.Path); else, inserted(1).setProperty(change.Path, change.Value); end
            end
            % Emit and recognize only the newly inserted component block.
            fragments = yamada.source.SubtreeSourceEdits.insertion(snapshot, document, newNames, parentId, plan.Changes);
            edits = yamada.source.RoundTripGenerator().componentInsertionEdits(document, inserted, fragments);
            batch = yamada.source.SourcePatchBatch(document.CurrentText, edits);
        end
    end

    methods (Static, Access = ?yamada.model.DocumentModel)
        function reparent(document, id, parentId, measuredPosition, targetCell, targetPosition)
            % reparent Move a complete subtree with stable identities and one history step.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                id (1, 1) string
                parentId (1, 1) string
                measuredPosition double {mustBeFinite} = []
                targetCell double {mustBeFinite} = []
                targetPosition double {mustBeFinite} = []
            end

            % Unexpanded execution cannot establish safe hierarchy or placement changes.
            if yamada.model.PropertyStateResolver.hasUnresolvedExecution(document)
                error("yamada:DocumentModel:UnsafeSubtreeEdit", ...
                    "Unresolved initialization effects prevent proving subtree relocation safety.");
            end
            % Resolve a side-effect-free placement plan before preparing candidate data.
            snapshot = yamada.model.SubtreeSnapshot(document, id);
            ids = string({snapshot.Records.Id});
            try
                plan = yamada.model.SubtreePlacementPlanner.prepare(document, snapshot, parentId, ids, ...
                    measuredPosition, [0 0], targetCell, targetPosition, true);
            catch exception
                error("yamada:DocumentModel:UnsafeSubtreeEdit", "%s", string(exception.message));
            end
            document.ensureCurrentSource();
            root = document.getComponent(id);
            sameParent = root.ParentId == parentId;
            if sameParent && (~root.isReleaseUnavailable() || (isempty(targetCell) && isempty(targetPosition))), return, end
            oldParent = document.getComponent(root.ParentId);
            newParent = document.getComponent(parentId);
            beforeParents = struct("Id", {oldParent.Id, newParent.Id}, ...
                "Children", {oldParent.Children, newParent.Children});
            beforeComponents = document.Components;
            beforePending = document.PendingEdits;
            referenceEdits = struct("Start", {}, "End", {}, "Text", {});
            candidate = document.structuralCandidate();
            candidateRoot = candidate.getComponent(id);
            candidateOldParent = candidate.getComponent(root.ParentId);
            candidateNewParent = candidate.getComponent(parentId);
            candidate.relinkSubtreeRoot(id, parentId);
            % Only the root's placement values change in the model. Source relocation emits exactly
            % these (SubtreeReparentSourceEdits.parsedInitialization or inPlaceEdits); a value on
            % any other path would need its own emission there. The repair of the old parent's
            % selection below is a source edit, whose settings are read back from the edited source.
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
            candidate.reorderComponents(indices);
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
                    batch = yamada.source.SourcePatchBatch(document.CurrentText, sourcePatches);
                    if batch.AfterText == document.CurrentText, return, end
                    [placedDocument, ~] = candidate.editedSourceCandidate(batch.AfterText, sourcePatches);
                else
                    % A published document binds every record to its source and holds no pending
                    % request, so the move relocates owned statements instead of regenerating.
                    if ~document.currentModelIsBound()
                        error("yamada:DocumentModel:UnsafeSubtreeEdit", ...
                            "Subtree relocation requires a source that records every model value.");
                    end
                    % The old parent's selections of the root are repaired as a deletion repairs them.
                    % A selection that is not an owned assignment rejects the move.
                    referenceEdits = document.childReferenceDeletionEdits(oldParent, root);
                    candidate.PendingEdits{end + 1} = struct("Kind", "reparent-subtree", ...
                        "OriginalRecords", snapshot.Records, "ReferenceEdits", referenceEdits);
                    [sourcePatches, ~, placedDocument, children] = yamada.source.SubtreeReparentSourceEdits.build(candidate);
                    % The model lists the destination's children in the order the edited source creates them.
                    if ~isempty(placedDocument) && ~isequal(children, candidateNewParent.Children)
                        candidate.orderChildren(parentId, children);
                    end
                end
                if isempty(placedDocument)
                    error("yamada:DocumentModel:UnsafeSubtreeEdit", "The relocation plan did not produce a source candidate.");
                end
            catch exception
                error("yamada:DocumentModel:UnsafeSubtreeEdit", "%s", string(exception.message));
            end
            source = placedDocument.CurrentText;
            afterSnapshot = yamada.model.SubtreeSnapshot(placedDocument, id);
            afterRoot = afterSnapshot.Records(1);
            afterParents = struct("Id", {oldParent.Id, newParent.Id}, ...
                "Children", {candidateOldParent.Children, candidateNewParent.Children});
            % The document lists its components as a parse of the edited source creates them.
            [~, indices] = ismember(placedDocument.creationOrder(), string({document.Components.Id}));
            afterComponents = document.Components(indices);

            % Undo of a repaired selection must give back the document as it is now, recorded before it changes.
            restored = yamada.model.RestoreRecord.empty;
            if ~isempty(referenceEdits), restored = yamada.model.RestoreRecord(document); end

            % Apply only validated changes, retaining existing component handles.
            document.applySubtreeReparentState(id, afterRoot, afterParents, afterComponents, candidate.PendingEdits);
            % Recording publishes the placed source and its findings.
            document.GeneratedText = source;
            document.recordHistory(struct("Kind", "subtree-reparent", "RootId", id, ...
                "BeforeRoot", snapshot.Records(1), "AfterRoot", afterRoot, ...
                "BeforeParents", beforeParents, "AfterParents", afterParents, ...
                "BeforeComponents", beforeComponents, "AfterComponents", afterComponents, ...
                "BeforePending", {beforePending}, "AfterPending", {candidate.PendingEdits}), source, placedDocument, sourcePatches);
            % A failure here also takes the recorded step back with the enclosing transaction.
            if ~isempty(restored), document.assertReparentUndoable(restored); end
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
