classdef (Abstract) HistoryEdit < yamada.model.EditOperation
    % HistoryEdit Implement the edits that move through the document history.
    %   The static methods are the bodies of the Undo and Redo operations.
    %   Only yamada.model.DocumentModel calls them, inside the
    %   yamada.model.EditTransaction of its public entry point. HistoryEdit
    %   chooses the replay for each history format; the document updates the
    %   history position, save point, and dirty state in one step.
    %
    %   Example (inside a DocumentModel method):
    %       yamada.model.EditTransaction.run(obj, ...
    %           yamada.model.ComponentClipboard.empty, ...
    %           yamada.model.EditKind.Undo, ...
    %           @() yamada.model.operation.HistoryEdit.undo(obj));

    methods (Static, Access = ?yamada.model.DocumentModel)
        function undo(document)
            % undo Reverse the most recent document edit.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
            end
            if ~document.canUndo()
                error("yamada:DocumentModel:NoUndo", "There is no edit to undo.");
            end
            edit = document.History{document.HistoryIndex};
            yamada.model.operation.HistoryEdit.replay(document, edit, false);
            document.stepHistory(false);
        end

        function redo(document)
            % redo Reapply the next edit in the document history.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
            end
            if ~document.canRedo()
                error("yamada:DocumentModel:NoRedo", "There is no edit to redo.");
            end
            edit = document.History{document.HistoryIndex + 1};
            yamada.model.operation.HistoryEdit.replay(document, edit, true);
            document.stepHistory(true);
        end
    end

    methods (Static, Access = private)
        function replay(document, edit, forward)
            % replay Apply one history entry in either direction with the replay its format needs.
            %   The current source must be the one the entry left behind, or,
            %   when reversing, the one it produced.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                edit (1, 1) struct
                forward (1, 1) logical
            end
            document.assertHistorySource(edit, forward);
            if any(edit.Kind == ["source-subtree-insert", "source-subtree-delete"])
                document.applyComponentHistory(edit, forward);
            elseif edit.Kind == "rename" && isfield(edit, "IndexedRename")
                document.applyIdentifierHistory(edit, forward);
            elseif edit.Kind == "source-property"
                document.applySourcePropertyHistory(edit, forward);
            elseif edit.Kind == "source-property-batch"
                document.applySourceBatchHistory(edit, forward);
            else
                % Other formats replay the model change and then restore the recorded source.
                document.applyRecordedHistory(edit, forward);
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
