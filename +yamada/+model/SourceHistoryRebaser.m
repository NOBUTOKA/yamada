classdef SourceHistoryRebaser
    % SourceHistoryRebaser Rebase current text and reversible history when Save As changes class identity.
    %   Saving changes no history node and introduces no extra Undo operation.
    methods (Static)
        function [text, history] = rename(current, history, index, previousName, className)
            % rename Prepare renamed source transitions and setting ranges across both history branches.
            %   The class is renamed from previousName to className, and its
            %   constructor with it, so records the constructor owns follow.
            arguments (Input)
                current (1, 1) string
                history cell
                index (1, 1) double
                previousName (1, 1) string
                className (1, 1) string
            end
            arguments (Output)
                text (1, 1) string
                history cell
            end
            sources = strings(1, numel(history) + 1);
            sources(index + 1) = current;
            steps = cell(size(sources));
            for cursor = index:-1:1
                assert(isfield(history{cursor}, "SourceInverse"), ...
                    "yamada:SourceHistoryRebaser:UnpublishedHistory", "History must own exact source patches before Save As.");
                batch = yamada.source.SourcePatchBatch(sources(cursor + 1), history{cursor}.SourceInverse);
                sources(cursor) = batch.AfterText; steps{cursor} = batch;
            end
            for cursor = index + 1:numel(history)
                batch = yamada.source.SourcePatchBatch(sources(cursor), history{cursor}.SourceForward);
                sources(cursor + 1) = batch.AfterText; steps{cursor + 1} = batch;
            end
            renamed = strings(size(sources));
            mappings = cell(size(sources));
            names = cell(size(sources));
            for cursor = [index + 1, index:-1:1, index + 2:numel(sources)]
                neighbor = cursor + 1;
                if cursor > index + 1, neighbor = cursor - 1; end
                known = false;
                if cursor ~= index + 1
                    [names{cursor}, known] = yamada.model.SourceHistoryRebaser.carriedNames( ...
                        names{neighbor}, steps{cursor}, [previousName className]);
                end
                if ~known
                    [names{cursor}, diagnostics] = yamada.source.AppClassIdentityRewriter.identityNames(sources(cursor), className);
                    if yamada.validation.ModelValidator.hasErrors(diagnostics)
                        error("yamada:SourceHistoryRebaser:ClassName", "Undo and Redo cannot follow the new class name. %s", ...
                            strjoin(string({diagnostics.Message}), newline));
                    end
                end
                renamed(cursor) = yamada.source.AppClassIdentityRewriter.replaceNames(sources(cursor), names{cursor}, className);
                mappings{cursor} = yamada.model.SourceHistoryRebaser.lineChanges(sources(cursor), renamed(cursor));
            end
            for cursor = 1:numel(history)
                edit = history{cursor};
                transition = yamada.model.SourceHistoryRebaser.transition(edit, sources(cursor), ...
                    renamed(cursor), renamed(cursor + 1), mappings{cursor}, mappings{cursor + 1});
                edit.SourceForward = transition.Edits;
                edit.SourceInverse = transition.InverseEdits;
                if edit.Kind == "source-property" && isfield(edit, "BeforeSettings")
                    edit.BeforeSettings = yamada.model.SourceLocationUpdate.relocateSettings(edit.BeforeSettings, mappings{cursor});
                    edit.AfterSettings = yamada.model.SourceLocationUpdate.relocateSettings(edit.AfterSettings, mappings{cursor + 1});
                end
                % Insertion anchors belong to the before-source coordinate system, including nested batch owners.
                if isfield(edit, "Insertions")
                    edit.Insertions = yamada.model.SourceHistoryRebaser.mapInsertions( ...
                        edit.Insertions, mappings{cursor}, previousName, className);
                end
                if isfield(edit, "Owners")
                    for ownerIndex = 1:numel(edit.Owners)
                        edit.Owners(ownerIndex).Insertions = yamada.model.SourceHistoryRebaser.mapInsertions( ...
                            edit.Owners(ownerIndex).Insertions, mappings{cursor}, previousName, className);
                    end
                end
                % An axes replay inserts its statement into the source on one side and reads it on the other.
                if edit.Kind == "axes-inspector"
                    edit.AxesForward.Placements = yamada.model.SourceHistoryRebaser.mapStatements( ...
                        edit.AxesForward.Placements, mappings{cursor}, mappings{cursor + 1}, previousName, className);
                    edit.AxesInverse.Placements = yamada.model.SourceHistoryRebaser.mapStatements( ...
                        edit.AxesInverse.Placements, mappings{cursor + 1}, mappings{cursor}, previousName, className);
                end
                % A deletion restores records of the source before it, an insertion those of the source after it.
                if any(edit.Kind == ["source-subtree-delete", "source-subtree-insert"])
                    side = cursor; if edit.Kind == "source-subtree-insert", side = cursor + 1; end
                    recorded = edit.Snapshot; edit.Snapshot = recorded.relocated(mappings{side});
                    yamada.model.SourceHistoryRebaser.assertOwned(recorded, edit.Snapshot, sources(side), renamed(side));
                end
                % Recorded settings of changed owners belong to the before-source coordinate system.
                if isfield(edit, "ChangedSettings")
                    for ownerIndex = 1:numel(edit.ChangedSettings)
                        edit.ChangedSettings(ownerIndex).Settings = yamada.model.SourceLocationUpdate.relocateSettings( ...
                            edit.ChangedSettings(ownerIndex).Settings, mappings{cursor});
                    end
                end
                history{cursor} = edit;
            end
            text = renamed(index + 1);
        end

        function batch = lineChanges(before, after)
            % lineChanges Keep unaffected line locations mappable while allowing line insertions in history transitions.
            arguments (Input)
                before (1, 1) string
                after (1, 1) string
            end
            arguments (Output)
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            old = regexp(char(before), '[^\n]*\n|[^\n]+$', 'match');
            current = regexp(char(after), '[^\n]*\n|[^\n]+$', 'match');
            edits = struct("Start", {}, "End", {}, "Text", {});
            if numel(old) == numel(current)
                offset = 0;
                for index = 1:numel(old)
                    edit = yamada.model.SourceHistoryRebaser.changedRange(old{index}, current{index}, offset);
                    edits = [edits edit]; %#ok<AGROW>
                    offset = offset + numel(old{index});
                end
            else
                edits = yamada.model.SourceHistoryRebaser.changedRange(char(before), char(after), 0);
            end
            batch = yamada.source.SourcePatchBatch(before, edits);
        end
    end
    methods (Static, Access = private)
        function [names, known] = carriedNames(names, step, classNames)
            % carriedNames Carry the class name positions across a history step that mentions neither class name.
            %   Such a step adds and removes no place to rename and no member that
            %   could collide, so the source need not be read again. KNOWN is false
            %   when the step mentions one or a position does not map.
            arguments (Input)
                names omal.SourceSpan
                step (1, 1) yamada.source.SourcePatchBatch
                classNames (1, :) string
            end
            arguments (Output)
                names omal.SourceSpan
                known (1, 1) logical
            end
            known = ~any(contains([string({step.Edits.Text}), string({step.InverseEdits.Text})], classNames));
            for index = 1:numel(names)
                if ~known, return, end
                [names(index), known] = step.mapSpan(names(index));
            end
        end

        function assertOwned(recorded, relocated, before, after)
            % assertOwned Require each relocated record location to select in AFTER the text it selected in BEFORE.
            %   RECORDED holds the locations in BEFORE and RELOCATED the same
            %   locations carried to the renamed source AFTER, which the rename
            %   may only shift.
            arguments (Input)
                recorded (1, 1) yamada.model.SubtreeSnapshot
                relocated (1, 1) yamada.model.SubtreeSnapshot
                before (1, 1) string
                after (1, 1) string
            end
            locations = @(record) [{record.SourceSpans.Declaration, record.SourceSpans.Creation}, ...
                arrayfun(@(setting) {setting.Location.SourceSpan}, reshape(record.Settings, 1, []))];
            for index = 1:numel(recorded.Records)
                old = locations(recorded.Records(index)); current = locations(relocated.Records(index));
                for entry = 1:numel(old)
                    if isempty(old{entry}), continue, end
                    assert(extractBetween(after, current{entry}.StartOffset, current{entry}.EndOffset) == ...
                        extractBetween(before, old{entry}.StartOffset, old{entry}.EndOffset), ...
                        "yamada:SourceHistoryRebaser:TransitionMismatch", ...
                        "Renamed history must keep each restored record on its own statements.");
                end
            end
        end

        function batch = transition(edit, before, renamedBefore, renamedAfter, beforeMap, afterMap)
            % transition Retain separate owned edit ranges when class identity changes across history.
            arguments (Input)
                edit (1, 1) struct
                before (1, 1) string
                renamedBefore (1, 1) string
                renamedAfter (1, 1) string
                beforeMap (1, 1) yamada.source.SourcePatchBatch
                afterMap (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            original = yamada.source.SourcePatchBatch(before, edit.SourceForward);
            edits = struct("Start", {}, "End", {}, "Text", {});
            shift = 0;
            for index = 1:numel(original.Edits)
                forward = original.Edits(index);
                inverse = struct("Start", forward.Start + shift, "End", forward.Start + shift + strlength(forward.Text) - 1);
                shift = shift + strlength(forward.Text) - (forward.End - forward.Start + 1);
                [first, valid] = beforeMap.mapBoundary(forward.Start - 1, "right");
                assert(valid);
                last = first;
                if forward.End >= forward.Start
                    [last, valid] = beforeMap.mapBoundary(forward.End, "left");
                    assert(valid);
                end
                replacement = "";
                if inverse.End >= inverse.Start
                    [span, valid] = afterMap.mapSpan(omal.SourceSpan(inverse.Start, inverse.End));
                    assert(valid);
                    replacement = extractBetween(renamedAfter, span.StartOffset, span.EndOffset);
                end
                edits(end + 1) = struct("Start", first + 1, "End", last, "Text", replacement); %#ok<AGROW>
            end
            batch = yamada.source.SourcePatchBatch(renamedBefore, edits);
            assert(batch.AfterText == renamedAfter, "yamada:SourceHistoryRebaser:TransitionMismatch", ...
                "Renamed history must reproduce the exact current source.");
        end

        function placements = mapInsertions(placements, mapping, previousName, className)
            % mapInsertions Retain primary insertion anchors when Save As shifts source positions and renames the constructor.
            arguments (Input)
                placements (1, :) struct
                mapping (1, 1) yamada.source.SourcePatchBatch
                previousName (1, 1) string
                className (1, 1) string
            end
            arguments (Output)
                placements (1, :) struct
            end
            for index = 1:numel(placements)
                placements(index).Offset = yamada.model.SourceHistoryRebaser.mapAnchor(placements(index).Offset, mapping);
                if placements(index).OwnerMethod == previousName, placements(index).OwnerMethod = className; end
            end
        end

        function offset = mapAnchor(offset, mapping)
            % mapAnchor Carry the source position behind which a replay inserts its text.
            arguments (Input)
                offset (1, 1) double
                mapping (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                offset (1, 1) double
            end
            [offset, valid] = mapping.mapBoundary(offset, "right");
            assert(valid, "yamada:SourceHistoryRebaser:InsertionMismatch", "Save As must preserve an owned insertion anchor.");
        end

        function placements = mapStatements(placements, before, after, previousName, className)
            % mapStatements Carry recorded axes statements and their settings across a class rename.
            %   BEFORE maps the source a replay starts from, which owns the
            %   insertion anchors. AFTER maps the source the replay produces,
            %   which owns the statements and the settings read from them.
            arguments (Input)
                placements (1, :) struct
                before (1, 1) yamada.source.SourcePatchBatch
                after (1, 1) yamada.source.SourcePatchBatch
                previousName (1, 1) string
                className (1, 1) string
            end
            arguments (Output)
                placements (1, :) struct
            end
            for index = 1:numel(placements)
                placements(index).Offset = yamada.model.SourceHistoryRebaser.mapAnchor(placements(index).Offset, before);
                % An option added to an existing call records no statement of its own.
                statement = placements(index).Statement;
                if ~isempty(statement)
                    [span, valid] = after.mapSpan(statement.Span);
                    shift = span.StartOffset - statement.Span.StartOffset;
                    assert(valid && span.EndOffset - statement.Span.EndOffset == shift, ...
                        "yamada:SourceHistoryRebaser:InsertionMismatch", "Save As must preserve an owned axes statement.");
                    placements(index).Statement = statement.withText(statement.Text, span, statement.CodeOffsets + shift);
                end
                settings = placements(index).Setting;
                for item = 1:numel(settings)
                    record = yamada.model.SourceLocationUpdate.relocateSettings(settings(item).toStruct(), after);
                    if record.Location.OwnerMethod == previousName, record.Location.OwnerMethod = className; end
                    settings(item) = yamada.model.PropertySetting(record.Path, record.Value, record.Location);
                end
                placements(index).Setting = settings;
            end
        end

        function edits = changedRange(old, current, offset)
            % changedRange Find one exact replacement within a line or a wider structural history transition.
            arguments (Input)
                old (1, :) char
                current (1, :) char
                offset (1, 1) double
            end
            arguments (Output)
                edits struct
            end
            first = 1;
            while first <= min(numel(old), numel(current)) && old(first) == current(first), first = first + 1; end
            lastOld = numel(old);
            lastNew = numel(current);
            while lastOld >= first && lastNew >= first && old(lastOld) == current(lastNew)
                lastOld = lastOld - 1;
                lastNew = lastNew - 1;
            end
            edits = struct("Start", {}, "End", {}, "Text", {});
            if first <= lastOld || first <= lastNew
                edits = struct("Start", offset + first, "End", offset + lastOld, "Text", string(current(first:lastNew)));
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
