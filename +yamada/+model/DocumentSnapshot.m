classdef DocumentSnapshot
    % DocumentSnapshot Hold the complete state of one edit's participants for restoration.
    %   yamada.model.EditTransaction captures a snapshot before an edit body
    %   changes anything and restores it if the body fails. The snapshot keeps
    %   the original record and entry handles together with their field values,
    %   so views and history that refer to those handles read the restored
    %   values. Restoration writes values directly and records no history.
    %   Derived evaluation and validation caches are invalidated rather than
    %   captured, and clocks only advance.
    %
    %   Example (inside EditTransaction):
    %       before = yamada.model.DocumentSnapshot.capture(document, clipboard);
    %       before.restore();
    %
    %   Tests may also capture and restore directly, because no public
    %   command can make an edit body fail after it has changed state.

    properties (SetAccess = private)
        % Document - Document whose state this snapshot holds.
        Document yamada.model.DocumentModel = yamada.model.DocumentModel.empty
        % Clipboard - Clipboard whose state this snapshot holds, or empty.
        Clipboard yamada.model.ComponentClipboard = yamada.model.ComponentClipboard.empty
    end

    properties (Access = private)
        DocumentState struct = struct()
        Records yamada.model.ComponentRecord = yamada.model.ComponentRecord.empty
        RecordStates cell = {}
        Entries yamada.model.PropertyEntry = yamada.model.PropertyEntry.empty
        EntryStates cell = {}
        StoreState struct = struct([])
        ClipboardState struct = struct([])
    end

    methods (Static, Access = {?yamada.model.EditTransaction, ?matlab.unittest.TestCase})
        function obj = capture(document, clipboard)
            % capture Record the document, its records and entries, its setting store, and the clipboard.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                clipboard yamada.model.ComponentClipboard {mustBeScalarOrEmpty}
            end
            arguments (Output)
                obj (1, 1) yamada.model.DocumentSnapshot
            end
            obj = yamada.model.DocumentSnapshot();
            obj.Document = document;
            obj.Clipboard = clipboard;

            % Document values and the handles they reach.
            [obj.DocumentState, records, entries] = document.captureEditState();
            obj.Records = records;
            obj.RecordStates = arrayfun(@(record) record.captureEditState(), records, "UniformOutput", false);
            obj.Entries = entries;
            obj.EntryStates = arrayfun(@(entry) entry.captureEditState(), entries, "UniformOutput", false);
            if ~isempty(obj.DocumentState.SettingStore)
                obj.StoreState = obj.DocumentState.SettingStore.captureEditState();
            end
            if ~isempty(clipboard), obj.ClipboardState = clipboard.captureEditState(); end
        end
    end

    methods (Access = {?yamada.model.EditTransaction, ?matlab.unittest.TestCase})
        function restore(obj)
            % restore Return every participant to its captured state.
            %   Records are restored before the document so that its collection
            %   writes find each record already bound as captured.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentSnapshot
            end
            state = obj.DocumentState;

            % A clock that the failed edit disabled is replaced; one still tracked is kept.
            captured = state.InputClock;
            clock = captured;
            if ~isempty(captured) && state.InputClockTracked && ~captured.IsTracked
                clock = yamada.model.InputChangeClock();
            end

            % Canonical settings, then entries, then their owning records.
            if ~isempty(obj.StoreState), state.SettingStore.restoreEditState(obj.StoreState); end
            for index = 1:numel(obj.Entries)
                entryState = obj.EntryStates{index};
                obj.Entries(index).restoreEditState(entryState, ...
                    yamada.model.DocumentSnapshot.replaceClock(entryState.InputClock, captured, clock));
            end
            for index = 1:numel(obj.Records)
                recordState = obj.RecordStates{index};
                obj.Records(index).restoreEditState(recordState, ...
                    yamada.model.DocumentSnapshot.replaceClock(recordState.InputClock, captured, clock));
            end

            % Document fields, then the clipboard.
            obj.Document.restoreEditState(state, clock);
            if ~isempty(obj.Clipboard), obj.Clipboard.restoreEditState(obj.ClipboardState); end
        end
    end

    methods (Static, Access = private)
        function clock = replaceClock(clock, captured, replacement)
            % replaceClock Use the replacement for a handle bound to the replaced document clock.
            arguments (Input)
                clock yamada.model.InputChangeClock {mustBeScalarOrEmpty}
                captured yamada.model.InputChangeClock {mustBeScalarOrEmpty}
                replacement yamada.model.InputChangeClock {mustBeScalarOrEmpty}
            end
            arguments (Output)
                clock yamada.model.InputChangeClock {mustBeScalarOrEmpty}
            end
            if ~isempty(clock) && ~isempty(captured) && clock == captured, clock = replacement; end
        end
    end

    methods (Access = private)
        function obj = DocumentSnapshot()
            % DocumentSnapshot Create an empty snapshot that capture fills.
            arguments (Output)
                obj (1, 1) yamada.model.DocumentSnapshot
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
