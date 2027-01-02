classdef VisitSettings
    % VisitSettings Read the settings one initialization visit gives a component.
    %   The parser and every edit that reads a component again build settings
    %   only here, so the same visit gives the same value, order, certainty,
    %   and editability after Open, an edit, Undo, and Redo. A visit is a
    %   struct with the statement index (Index), the initialization layout
    %   (Layout), the source version (SnapshotId), the execution sequence of
    %   its first event (Sequence), and whether it certainly runs (Certain).
    %   Identities are not decided here; callers assign them afterwards.
    %
    %   Example:
    %       visit = yamada.source.VisitSettings.visit(index, layout, snapshotId, sequence, certain);
    %       setting = yamada.source.VisitSettings.assignment(statement, definition, visit);

    methods (Static)
        function result = visit(index, layout, snapshotId, sequence, certain)
            % visit Describe one visit for the readers of this class.
            arguments (Input)
                index (1, 1) double
                layout (1, 1) struct
                snapshotId (1, 1) string
                sequence (1, 1) double
                certain (1, 1) logical
            end
            arguments (Output)
                result (1, 1) struct
            end
            result = struct("Index", index, "Layout", layout, "SnapshotId", snapshotId, ...
                "Sequence", sequence, "Certain", certain);
        end

        function [settings, parent, arguments, supported] = factory(statement, definition, snapshotId)
            % factory Read the arguments a creation statement sets, before any visit places them.
            %   PARENT, ARGUMENTS, and SUPPORTED are those PropertySettingSyntax.factory reads.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
                definition (1, 1) yamada.model.ComponentDefinition
                snapshotId (1, 1) string
            end
            arguments (Output)
                settings yamada.model.PropertySetting
                parent (1, 1) string
                arguments cell
                supported (1, 1) logical
            end
            registry = yamada.model.ComponentRegistry.current();
            [parent, arguments, settings, ~, supported] = yamada.source.PropertySettingSyntax.factory(statement, definition, snapshotId);
            for index = 1:numel(settings)
                settings(index) = registry.protectSourceSetting(definition.Id, settings(index));
            end
        end

        function settings = creation(factorySettings, available, visit)
            % creation Place the factory arguments of one creation visit.
            %   VISIT.Certain must tell whether this is the only visit of the
            %   creation and certainly runs. An argument that is uncertain by
            %   itself, as a repeated name is, stays uncertain.
            arguments (Input)
                factorySettings yamada.model.PropertySetting
                available (1, 1) logical
                visit (1, 1) struct
            end
            arguments (Output)
                settings yamada.model.PropertySetting
            end
            settings = factorySettings;
            for index = 1:numel(settings)
                record = settings(index).toStruct();
                record.Location.Sequence = visit.Sequence + index;
                record.Location.IsCertain = settings(index).IsCertain && visit.Certain;
                record.Location.IsEditable = record.Location.IsEditable && available;
                settings(index) = yamada.source.VisitSettings.scoped( ...
                    yamada.model.PropertySetting(record.Path, record.Value, record.Location), visit);
            end
        end

        function count = perCreation(component)
            % perCreation Count the settings one run of a component's creation statement writes.
            %   A creation that runs more than once writes the same settings in
            %   every run, so the record holds each of its arguments once per run.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                count (1, 1) double
            end
            settings = component.Settings(string({component.Settings.Method}) == "nameValue");
            count = numel(settings);
            single = isfield(component.Metadata, "InitializationCreationCertain") && component.Metadata.InitializationCreationCertain;
            if count < 2 || single, return, end
            count = numel(unique(arrayfun(@(setting) setting.ValueSpan.StartOffset, settings)));
        end

        function setting = assignment(statement, definition, visit)
            % assignment Read the setting one visit of a property assignment writes to a created component.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
                definition (1, 1) yamada.model.ComponentDefinition
                visit (1, 1) struct
            end
            arguments (Output)
                setting (1, 1) yamada.model.PropertySetting
            end
            setting = yamada.source.PropertySettingSyntax.assignment(statement, visit.SnapshotId, visit.Sequence, visit.Certain);
            setting = yamada.model.ComponentRegistry.current().protectSourceSetting(definition.Id, setting);
            setting = yamada.source.VisitSettings.scoped(setting, visit);
        end

        function setting = readOnly(setting)
            % readOnly Return a setting that the rules preserve as source and never rewrite.
            arguments (Input)
                setting (1, 1) yamada.model.PropertySetting
            end
            arguments (Output)
                setting (1, 1) yamada.model.PropertySetting
            end
            record = setting.toStruct();
            record.Location.IsEditable = false;
            setting = yamada.model.PropertySetting(record.Path, record.Value, record.Location);
        end

        function result = bindsCall(call, created, single)
            % bindsCall Tell whether a recognized axes call writes settings of its target.
            %   CREATED tells whether an earlier visit created the target, and
            %   SINGLE whether this is the only visit of the call and
            %   certainly runs.
            arguments (Input)
                call (1, 1) struct
                created (1, 1) logical
                single (1, 1) logical
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = ~isempty(call.Tokens) && created && ~call.IsBlocked && ~call.IsSelection && single;
        end

        function settings = effects(statement, effects, implicit, visit)
            % effects Read the settings of one visit of a reviewed axes call on its explicit or inferred target.
            %   An implicit target is only inferred, so a later explicit
            %   setting supersedes its values.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
                effects (1, 1) struct
                implicit (1, 1) logical
                visit (1, 1) struct
            end
            arguments (Output)
                settings yamada.model.PropertySetting
            end
            syntax = "call"; if implicit, syntax = "implicitCall"; end
            settings = yamada.model.PropertySetting.empty;
            for effect = 1:numel(effects.Paths)
                location = struct("Method", "functionCall", "Syntax", syntax, ...
                    "SourceSpan", statement.Span, "ValueSpan", effects.OwnedSpans{effect}, ...
                    "SourceSnapshotId", visit.SnapshotId, "Sequence", visit.Sequence + effect - 1, ...
                    "IsEditable", effects.Editable(effect));
                setting = yamada.model.PropertySetting(effects.Paths(effect), effects.Values{effect}, location);
                settings(end + 1) = yamada.source.VisitSettings.scoped(setting, visit); %#ok<AGROW>
            end
        end
    end

    methods (Static, Access = private)
        function setting = scoped(setting, visit)
            % scoped Attach the initializer method that holds the visited statement.
            arguments (Input)
                setting (1, 1) yamada.model.PropertySetting
                visit (1, 1) struct
            end
            arguments (Output)
                setting (1, 1) yamada.model.PropertySetting
            end
            owner = visit.Layout.Owner(visit.Index);
            span = omal.SourceSpan.empty;
            match = find(string({visit.Layout.Methods.Name}) == owner);
            if isscalar(match), span = visit.Layout.Methods(match).Span; end
            setting = setting.withScope(owner, span);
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
