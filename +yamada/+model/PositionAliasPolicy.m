classdef PositionAliasPolicy
    % PositionAliasPolicy Resolve the reviewed position aliases of simple UI controls.
    %   Only catalog-selected families use these rules. Container and axes
    %   geometry is outside this policy. Explicit source records remain intact.

    methods (Static)
        function [entries, reason] = forPreview(entries, component, document)
            % forPreview Project known shared geometry once instead of replaying skipped aliases.
            arguments (Input)
                entries yamada.model.PropertyEntry
                component (1, 1) yamada.model.ComponentRecord
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                entries yamada.model.PropertyEntry
                reason (1, 1) string
            end
            registry = yamada.model.ComponentRegistry.current();
            reason = "";
            parent = document.getComponent(component.ParentId);
            parentFactory = "";
            if ~isempty(parent), parentFactory = parent.Factory; end
            definitions = registry.getEffectiveProperties(component.Factory, parentFactory, component.CreationArguments);
            aliases = definitions(arrayfun(@yamada.model.PositionAliasPolicy.applies, definitions));
            if isempty(aliases), return, end
            entries = entries(~ismember(string({entries.Path}), string({aliases.Path})));
            if ~any(string({aliases.Path}) == "Position"), return, end
            states = document.getEffectivePropertyStates(component.Id);
            position = states(arrayfun(@(state) state.Definition.Path == "Position", states)).Resolution;
            if strlength(position.EffectKey) == 0, return, end
            if position.IsKnown
                entries(end + 1) = yamada.model.PropertyEntry("Position", position.EffectiveValue, "generated");
            end
            reason = yamada.model.PositionAliasPolicy.previewReason(states);
        end

        function reason = previewReason(states)
            % previewReason Explain why Preview cannot place a component with these effective states, or return "".
            arguments (Input)
                states (1, :) struct
            end
            arguments (Output)
                reason (1, 1) string
            end
            reason = "";
            for state = states
                if state.Definition.Path ~= "Position", continue, end
                if yamada.model.PositionAliasPolicy.applies(state.Definition) && ...
                        strlength(state.Resolution.EffectKey) > 0 && ~state.Resolution.IsKnown
                    reason = state.Resolution.Reason;
                end
                return
            end
        end

        function result = applies(definition)
            % applies Identify a property in a reviewed position alias family.
            arguments (Input)
                definition (1, 1) yamada.model.PropertyDefinition
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = any(definition.Application.ValuePolicy == ["positionAlias", "squarePositionAlias"]);
        end

        function settings = writes(component, definitions, path)
            % writes Return the source settings that write PATH's shared rectangle, in execution order.
            %   The last one decides the rectangle. PATH itself need not have a
            %   setting. The result is empty when PATH is no alias, or when a
            %   parent layout owns the geometry and no setting decides it.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                definitions yamada.model.PropertyDefinition
                path (1, 1) string
            end
            arguments (Output)
                settings yamada.model.PropertySetting
            end
            settings = yamada.model.PropertySetting.empty;
            % A read-only getter in the source writes nothing, as the state resolver replays it.
            aliases = definitions(arrayfun(@(definition) definition.IsEditable && ...
                yamada.model.PositionAliasPolicy.applies(definition), definitions));
            if ~all(ismember(["Position", path], string({aliases.Path}))), return, end
            source = component.Settings;
            settings = source(string({source.Method}) ~= "generated" & ~[source.IsReleaseUnavailable] & ...
                ismember(string({source.Path}), string({aliases.Path})));
            [~, order] = sort([settings.Sequence]);
            settings = settings(order);
        end

        function result = decides(states, path, value)
            % decides Test whether the last write of an alias decides the shared rectangle with VALUE.
            %   Equal values are not enough: a later alias of the same value
            %   would still decide the rectangle, and override the next edit.
            arguments (Input)
                states yamada.model.PropertyState
                path (1, 1) string
                value
            end
            arguments (Output)
                result (1, 1) logical
            end
            state = states(string({states.Path}) == path);
            result = isscalar(state) && state.LastSettingId ~= 0 && state.EffectSettingId == state.LastSettingId && ...
                yamada.model.PropertyStateResolver.matchesRequested(state, value);
        end

        function [states, message] = apply(states, definitions, path, id)
            % apply Propagate one public alias setter to its shared getters without editing inputs.
            arguments (Input)
                states yamada.model.PropertyState
                definitions yamada.model.PropertyDefinition
                path (1, 1) string
                id (1, 1) string
            end
            arguments (Output)
                states yamada.model.PropertyState
                message (1, 1) string
            end
            paths = string({states.Path});
            index = find(paths == path, 1);
            targets = reshape(find(arrayfun(@yamada.model.PositionAliasPolicy.applies, definitions)), 1, []);
            message = "";
            value = [];
            known = states(index).IsKnown;
            reason = "An uncertain position alias may change every shared getter.";
            code = "position-alias";

            % A grid owns geometry even if a source alias contains literal numbers.
            if ~any(paths == "Position")
                known = false;
                reason = "The parent layout manages position; an explicit alias does not determine its geometry.";
                code = "layout-managed";
            elseif known
                value = states(index).EffectiveValue;
                if ~isnumeric(value) || ~isreal(value) || numel(value) ~= 4 || ...
                        any(~isfinite(value), "all") || any(value(3:4) < 0)
                    known = false;
                    message = "Position requires four finite real numbers and nonnegative width and height.";
                    reason = message;
                    code = "constraint";
                else
                    value = reshape(double(value), 1, 4);
                    if definitions(index).Application.ValuePolicy == "squarePositionAlias"
                        value = yamada.model.PositionGeometry.normalize(value, ...
                            yamada.model.PositionGeometry.constraint("squarePositionAlias"));
                    end
                    reason = "";
                end
            end
            for target = targets
                states(target) = states(target).withEffective(value, known, id, reason, code);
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
