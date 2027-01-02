classdef ComponentClipboard < handle
    % ComponentClipboard Hold one independent subtree snapshot for an editor window.
    %   Copy does not edit history. Cut replaces clipboard contents only after
    %   successful deletion, and Paste retains contents for repeated use. The
    %   snapshot holds values only, so it stays usable after the editor opens
    %   another document, and Paste can insert it into any document.

    properties (Access = private)
        Snapshot yamada.model.SubtreeSnapshot = yamada.model.SubtreeSnapshot.empty
        IsCut logical = false
        PasteCount double = 0
        MeasuredPosition double = []
        % An edit transaction claims the clipboard while its body runs.
        EditInProgress logical = false
    end

    methods (Access = ?yamada.model.DocumentSnapshot)
        function state = captureEditState(obj)
            % captureEditState Return the contents, cut state, paste count, and position as one value.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentClipboard
            end
            arguments (Output)
                state (1, 1) struct
            end
            state = struct("Snapshot", obj.Snapshot, "IsCut", obj.IsCut, ...
                "PasteCount", obj.PasteCount, "MeasuredPosition", obj.MeasuredPosition);
        end

        function restoreEditState(obj, state)
            % restoreEditState Return to captured contents as one unit.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentClipboard
                state (1, 1) struct
            end
            obj.Snapshot = state.Snapshot;
            obj.IsCut = state.IsCut;
            obj.PasteCount = state.PasteCount;
            obj.MeasuredPosition = state.MeasuredPosition;
        end
    end

    methods (Access = ?yamada.model.EditTransaction)
        function claimEdit(obj, kind)
            % claimEdit Mark the clipboard as owned by one running edit transaction.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentClipboard
                kind (1, 1) yamada.model.EditKind
            end
            if obj.EditInProgress
                error("yamada:EditTransaction:Busy", ...
                    "Cannot start %s while another edit of this clipboard is in progress.", string(kind));
            end
            obj.EditInProgress = true;
        end

        function releaseEdit(obj)
            % releaseEdit Return the clipboard to edits after its transaction ends.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentClipboard
            end
            obj.EditInProgress = false;
        end
    end

    methods
        function copy(obj, document, id, measuredPosition)
            % copy Replace clipboard contents only after validating a complete snapshot.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentClipboard
                document (1, 1) yamada.model.DocumentModel
                id (1, 1) string
                measuredPosition double {mustBeFinite} = []
            end

            % Copy claims the document and this clipboard as one transaction.
            yamada.model.EditTransaction.run(document, obj, yamada.model.EditKind.Copy, ...
                @() obj.copyCore(document, id, measuredPosition));
        end

        function cut(obj, document, id, measuredPosition)
            % cut Atomically delete the subtree before replacing clipboard contents.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentClipboard
                document (1, 1) yamada.model.DocumentModel
                id (1, 1) string
                measuredPosition double {mustBeFinite} = []
            end

            % The copy and the deletion inside Cut are parts of one Cut transaction.
            yamada.model.EditTransaction.run(document, obj, yamada.model.EditKind.Cut, ...
                @() obj.cutCore(document, id, measuredPosition));
        end

        function component = paste(obj, document, targetId, measuredPosition)
            % paste Insert under the nearest compatible target ancestor with deterministic offsets.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentClipboard
                document (1, 1) yamada.model.DocumentModel
                targetId (1, 1) string
                measuredPosition double {mustBeFinite} = []
            end
            arguments (Output)
                component (1, 1) yamada.model.ComponentRecord
            end

            % The destination, the insertion, and the paste count form one Paste transaction.
            component = yamada.model.EditTransaction.run(document, obj, yamada.model.EditKind.Paste, ...
                @() obj.pasteCore(document, targetId, measuredPosition));
        end

        function state = availability(obj, action, document, id)
            % availability Check selection and clipboard contents without resolving a destination.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentClipboard
                action (1, 1) string {mustBeMember(action, ["Copy", "Cut", "Paste"])}
                document (1, 1) yamada.model.DocumentModel
                id (1, 1) string
            end
            arguments (Output)
                state (1, 1) struct
            end
            state = struct("Enabled", false, "Reason", "");
            if any(action == ["Copy", "Cut"])
                result = yamada.model.DocumentEditAvailability.copying(document, id);
                state.Enabled = result.Enabled;
                state.Reason = result.Reason;
                return
            end
            if ~obj.hasContents()
                state.Reason = "No subtree is on the clipboard.";
                return
            end
            state.Enabled = ~isempty(document.getComponent(id));
            if ~state.Enabled, state.Reason = "No component is selected."; end
        end

        function parentId = destination(obj, document, targetId)
            % destination Resolve the nearest catalog-compatible ancestor without changing state.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentClipboard
                document (1, 1) yamada.model.DocumentModel
                targetId (1, 1) string
            end
            arguments (Output)
                parentId (1, 1) string
            end
            registry = yamada.model.ComponentRegistry.current();
            parentId = "";
            if ~obj.hasContents(), return, end
            root = obj.Snapshot.Records(1);
            definition = registry.sourceDefinition(root);
            candidate = document.getComponent(targetId);
            visited = strings(1, 0);
            while ~isempty(candidate)
                if any(visited == candidate.Id)
                    error("yamada:ComponentClipboard:InvalidDestination", "Destination ancestry contains a cycle.");
                end
                visited(end + 1) = candidate.Id; %#ok<AGROW>
                if ~candidate.isReleaseUnavailable() && any(definition.AllowedParentFactories == candidate.Factory)
                    parentId = candidate.Id;
                    return
                end
                candidate = document.getComponent(candidate.ParentId);
            end
            error("yamada:ComponentClipboard:InvalidDestination", "No compatible paste destination exists.");
        end

        function result = hasContents(obj)
            % hasContents Report whether the clipboard holds a subtree snapshot.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentClipboard
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = ~isempty(obj.Snapshot);
        end
    end

    methods (Access = private)
        function copyCore(obj, document, id, measuredPosition)
            % copyCore Replace clipboard contents with a validated snapshot of one subtree.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentClipboard
                document (1, 1) yamada.model.DocumentModel
                id (1, 1) string
                measuredPosition double {mustBeFinite}
            end
            snapshot = yamada.model.operation.SubtreeEdit.copy(document, id);
            obj.Snapshot = snapshot;
            obj.IsCut = false;
            obj.PasteCount = 0;
            obj.MeasuredPosition = measuredPosition;
        end

        function cutCore(obj, document, id, measuredPosition)
            % cutCore Delete one subtree, then replace clipboard contents with its snapshot.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentClipboard
                document (1, 1) yamada.model.DocumentModel
                id (1, 1) string
                measuredPosition double {mustBeFinite}
            end
            snapshot = yamada.model.operation.SubtreeEdit.copy(document, id);
            yamada.model.operation.SubtreeEdit.remove(document, id);
            obj.Snapshot = snapshot;
            obj.IsCut = true;
            obj.PasteCount = 0;
            obj.MeasuredPosition = measuredPosition;
        end

        function component = pasteCore(obj, document, targetId, measuredPosition)
            % pasteCore Insert the snapshot under the resolved destination and advance the paste count.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentClipboard
                document (1, 1) yamada.model.DocumentModel
                targetId (1, 1) string
                measuredPosition double {mustBeFinite}
            end
            arguments (Output)
                component (1, 1) yamada.model.ComponentRecord
            end
            if ~obj.hasContents()
                error("yamada:ComponentClipboard:Empty", "No subtree is on the clipboard.");
            end
            parentId = obj.destination(document, targetId);
            if isempty(measuredPosition), measuredPosition = obj.MeasuredPosition; end
            component = yamada.model.operation.SubtreeEdit.paste(document, obj.Snapshot, parentId, measuredPosition, ...
                [10 10] * (obj.PasteCount + 1), obj.IsCut);
            obj.PasteCount = obj.PasteCount + 1;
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
