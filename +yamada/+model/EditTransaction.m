classdef EditTransaction < handle
    % EditTransaction Run one user edit as an exclusive unit on a document.
    %   A public editing entry point of yamada.model.DocumentModel or
    %   yamada.model.ComponentClipboard passes its operation kind and its
    %   implementation body to run. The transaction claims the document and,
    %   when given, the clipboard for the duration of the body, and rejects any
    %   edit that arrives while either is claimed, so no caller can observe or
    %   change an unfinished edit. The object exists only while run executes;
    %   neither the document nor the clipboard keeps a reference to it.
    %
    %   A body that leaves a published document without its matching source
    %   fails with yamada:EditTransaction:UnpublishedResult and is restored, so
    %   every edit boundary of a published document is again published. Before
    %   that check, run has the document complete its published analysis
    %   results and drop stale cached ones, whatever the operation was.
    %
    %   Example (inside a DocumentModel method):
    %       entries = yamada.model.EditTransaction.run(obj, ...
    %           yamada.model.ComponentClipboard.empty, ...
    %           yamada.model.EditKind.SetProperties, ...
    %           @() yamada.model.operation.PropertyEdit.setProperties(obj, componentId, changes));
    %
    %   yamada.model.DocumentModel.confirmSavedSource runs a save confirmation
    %   the same way, so a confirmation that fails partway is restored too.
    %
    %   Tests may also call run with a body of their own, because no public
    %   command can make an edit body fail after it has changed state.

    properties (SetAccess = private)
        % Kind - Operation this transaction performs.
        Kind yamada.model.EditKind = yamada.model.EditKind.SetProperties
        % Document - Document this transaction claims.
        Document yamada.model.DocumentModel = yamada.model.DocumentModel.empty
        % Clipboard - Clipboard this transaction claims, or empty.
        Clipboard yamada.model.ComponentClipboard = yamada.model.ComponentClipboard.empty
    end

    methods (Static, Access = {?yamada.model.DocumentModel, ?yamada.model.ComponentClipboard, ?matlab.unittest.TestCase})
        function varargout = run(document, clipboard, kind, action)
            % run Execute an edit body once while its document and clipboard are claimed.
            %   The body is called with as many outputs as the caller requests,
            %   so an entry point without a result never asks its body for one.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                clipboard yamada.model.ComponentClipboard {mustBeScalarOrEmpty}
                kind (1, 1) yamada.model.EditKind
                action (1, 1) function_handle
            end

            % Claim every participant before the body runs, and register the
            % release immediately so a rejected or failed edit never leaves a claim.
            transaction = yamada.model.EditTransaction(document, clipboard, kind);
            release = onCleanup(@() transaction.release()); %#ok<NASGU>

            % Capture every participant before the body changes anything; a
            % failed capture leaves the edit unexecuted.
            before = yamada.model.DocumentSnapshot.capture(document, clipboard);

            % Run the body exactly once. Its own cleanups finish before the
            % restore, and the claim is held until the restore ends. A document
            % that starts published must end published, so no later reader or
            % edit receives a model the source does not record; the check reads
            % two revisions and never scans the document.
            published = document.hasPublishedModel();
            % A published document's records read as its source, so they name each statement's owner.
            inputs = struct([]);
            if published
                document.recordSourceOwners();
                inputs = document.analysisInputs();
            end
            try
                [varargout{1:nargout}] = action();
                % An unpublished result is left to the check below.
                if document.hasPublishedModel(), document.finishAnalysisUpdate(kind, inputs); end
                if published && ~document.hasPublishedModel()
                    error("yamada:EditTransaction:UnpublishedResult", "%s", ...
                        "The " + string(kind) + " edit changed the document without publishing the matching source.");
                end
                % Tests compare the classification every edit publishes with a parse of the same text.
                if published && yamada.validation.ShadowVerification.isEnabled()
                    yamada.validation.ShadowVerification.verifyClassification(document);
                end
            catch original
                yamada.model.EditTransaction.restoreAfter(before, original);
                rethrow(original)
            end
        end
    end

    methods (Static, Access = private)
        function restoreAfter(before, original)
            % restoreAfter Restore a failed edit's participants or stop using the document.
            %   A restore that fails keeps both errors, marks the document as
            %   unrecoverable, and reports the failure instead of the original error.
            arguments (Input)
                before (1, 1) yamada.model.DocumentSnapshot
                original (1, 1) MException
            end
            try
                before.restore();
            catch restoreError
                failure = MException("yamada:EditTransaction:RestoreFailed", "%s", ...
                    "An edit failed and the document could not be restored: " + string(original.message));
                failure = failure.addCause(original).addCause(restoreError);
                before.Document.markRestoreFailure(failure);
                throw(failure)
            end
        end
    end

    methods (Access = private)
        function obj = EditTransaction(document, clipboard, kind)
            % EditTransaction Claim a document and an optional clipboard for one edit.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                clipboard yamada.model.ComponentClipboard {mustBeScalarOrEmpty}
                kind (1, 1) yamada.model.EditKind
            end
            arguments (Output)
                obj (1, 1) yamada.model.EditTransaction
            end
            obj.Kind = kind;
            document.claimEdit(kind);
            obj.Document = document;
            if isempty(clipboard), return, end

            % A clipboard that cannot be claimed releases the document claimed above.
            try
                clipboard.claimEdit(kind);
            catch exception
                document.releaseEdit();
                obj.Document = yamada.model.DocumentModel.empty;
                rethrow(exception)
            end
            obj.Clipboard = clipboard;
        end

        function release(obj)
            % release Release every participant this transaction claimed.
            arguments (Input)
                obj (1, 1) yamada.model.EditTransaction
            end
            if ~isempty(obj.Clipboard), obj.Clipboard.releaseEdit(); end
            if ~isempty(obj.Document), obj.Document.releaseEdit(); end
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
