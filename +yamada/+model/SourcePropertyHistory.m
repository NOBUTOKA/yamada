classdef SourcePropertyHistory
    % SourcePropertyHistory Retain primary source edits and occurrence identities, never derived positions.
    %   Exact forward/inverse text patches and typed primary values avoid reparsing. Occurrence IDs
    %   and edited-path guards restore ownership when applying the indexed edit in either direction.
    methods (Static)
        function history = capture(before, after, paths, settingIds)
            % capture Record only identity additions/removals and the edited paths' ownership guards.
            %   A positive settingIds element names the edited occurrence of its path, such as a
            %   restated dependent that a later call supersedes; otherwise the path's final occurrence is.
            arguments (Input)
                before yamada.model.PropertySetting
                after yamada.model.PropertySetting
                paths (1, :) string
                settingIds (1, :) double = zeros(1, numel(paths))
            end
            arguments (Output)
                history (1, 1) struct
            end
            targets = struct("Path", {}, "BeforeId", {}, "AfterId", {}, "BeforeValue", {}, "AfterValue", {}, "SettingId", {});
            for position = 1:numel(paths)
                path = paths(position); named = settingIds(position);
                if named > 0
                    old = before([before.Id] == named);
                    current = after([after.Id] == named);
                else
                    old = before(string({before.Path}) == path);
                    current = after(string({after.Path}) == path);
                end
                first = 0; last = 0;
                if ~isempty(old), first = old(end).Id; end
                if ~isempty(current), last = current(end).Id; end
                beforeValue = []; afterValue = [];
                if ~isempty(old), beforeValue = old(end).LiteralValue; end
                if ~isempty(current), afterValue = current(end).LiteralValue; end
                targets(end + 1) = struct("Path", path, "BeforeId", first, "AfterId", last, ...
                    "BeforeValue", {beforeValue}, "AfterValue", {afterValue}, "SettingId", named); %#ok<AGROW>
            end
            removed = yamada.model.SourcePropertyHistory.identities(before, ~ismember(string({before.Id}), string({after.Id})));
            added = yamada.model.SourcePropertyHistory.identities(after, ~ismember(string({after.Id}), string({before.Id})));
            history = struct("Targets", targets, "Removed", removed, "Added", added);
        end

        function owners = ownerIdentities(ids, before, after)
            % ownerIdentities Record the occurrence identities of each owner whose set of occurrences an edit changed.
            %   BEFORE and AFTER hold the settings of each component of IDS.
            %   An owner that keeps every occurrence needs no record, because
            %   replay carries its identities with the source patch.
            arguments (Input)
                ids (1, :) string
                before (1, :) cell
                after (1, :) cell
            end
            arguments (Output)
                owners (1, :) struct
            end
            owners = struct("ComponentId", {}, "Before", {}, "After", {});
            for index = 1:numel(ids)
                old = before{index}; current = after{index};
                % A value the edit has staged but not yet written is no occurrence of the source.
                old = old(~startsWith(string({old.SourceSnapshotId}), "pending:"));
                if isequal([old.Id], [current.Id]), continue, end
                owners(end + 1) = struct("ComponentId", ids(index), ...
                    "Before", yamada.model.SourcePropertyHistory.identities(old, true(1, numel(old))), ...
                    "After", yamada.model.SourcePropertyHistory.identities(current, true(1, numel(current)))); %#ok<AGROW>
            end
        end

        function settings = restoreIdentities(settings, identities)
            % restoreIdentities Restore only primary occurrence identities after current positions are derived from source.
            arguments (Input)
                settings yamada.model.PropertySetting
                identities struct
            end
            arguments (Output)
                settings yamada.model.PropertySetting
            end
            for identity = identities
                candidates = find(string({settings.Path}) == identity.Path & string({settings.Method}) == identity.Method);
                assert(numel(candidates) >= identity.Ordinal, "yamada:SourcePropertyHistory:MissingOccurrence", ...
                    "The inverse source patch must restore the same setting occurrence.");
                index = candidates(identity.Ordinal);
                settings(index) = settings(index).withHistoryIdentity(identity);
            end
        end

        function ids = namedSettings(changes)
            % namedSettings Return each change's named occurrence ID, or 0 for a path-addressed change.
            arguments (Input)
                changes struct
            end
            arguments (Output)
                ids (1, :) double
            end
            ids = zeros(1, numel(changes));
            if ~isfield(changes, "SettingId"), return, end
            for index = 1:numel(changes)
                if ~isempty(changes(index).SettingId), ids(index) = double(changes(index).SettingId); end
            end
        end

        function [changes, guarded] = replayChanges(targets, forward)
            % replayChanges Rebuild one direction's typed values, naming each restated occurrence by ID.
            %   guarded marks the targets whose path entry must still be bound to the recorded
            %   occurrence; a named occurrence is addressed directly and needs no entry guard.
            arguments (Input)
                targets struct
                forward (1, 1) logical
            end
            arguments (Output)
                changes struct
                guarded (1, :) logical
            end
            changes = struct("Path", {}, "Value", {}, "SettingId", {});
            guarded = true(1, numel(targets));
            for index = 1:numel(targets)
                target = targets(index);
                named = isfield(target, "SettingId") && target.SettingId > 0;
                guarded(index) = ~named;
                if forward, id = target.AfterId; value = target.AfterValue;
                else, id = target.BeforeId; value = target.BeforeValue; end
                if id <= 0, continue, end
                settingId = []; if named, settingId = target.SettingId; end
                changes(end + 1) = struct("Path", target.Path, "Value", {value}, "SettingId", settingId); %#ok<AGROW>
            end
        end
    end

    methods (Static, Access = private)
        function records = identities(settings, included)
            % identities Capture stable IDs and within-path ordinals without source ranges, values or execution sequences.
            arguments (Input)
                settings yamada.model.PropertySetting
                included logical
            end
            arguments (Output)
                records struct
            end
            records = struct("Path", {}, "Method", {}, "Ordinal", {}, "Id", {}, ...
                "SourceSnapshotId", {}, "StatementId", {}, "InitializationScopeId", {});
            for index = find(included)
                setting = settings(index);
                preceding = settings(1:index);
                ordinal = nnz(string({preceding.Path}) == setting.Path & string({preceding.Method}) == setting.Method);
                records(end + 1) = struct("Path", setting.Path, "Method", setting.Method, "Ordinal", ordinal, ...
                    "Id", setting.Id, "SourceSnapshotId", setting.SourceSnapshotId, "StatementId", setting.StatementId, ...
                    "InitializationScopeId", setting.InitializationScopeId); %#ok<AGROW>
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
