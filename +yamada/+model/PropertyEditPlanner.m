classdef PropertyEditPlanner
    % PropertyEditPlanner Decide dependent changes that the catalog alone determines.
    %   restateDependentChanges asks this class first. It reads the catalog
    %   effects of the requested paths and the current effective states, and
    %   appends the dependent changes that it can decide without evaluating a
    %   candidate source. Each dependent it cannot decide is returned as
    %   unresolved, and the caller keeps evaluating candidates for those paths.
    %   The class never mutates the document, and it never chooses where a
    %   setting is written.
    %
    %   Example:
    %       [changes, unresolved] = yamada.model.PropertyEditPlanner.plan( ...
    %           component, definitions, changes, candidates, states);

    methods (Static)
        function [changes, unresolved] = plan(component, definitions, changes, candidates, states)
            % plan Append decided dependent changes and return the dependents that still need a trial.
            %   candidates are the transitive dependents that a restatement may
            %   change, and states are the current Inspector states of the
            %   component. A dependent that no restatement rule can change needs no
            %   trial: only a stored literal can be restated to its final value, and
            %   only a bounded or numeric value can be kept at its current value.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                definitions yamada.model.PropertyDefinition
                changes (1, :) struct
                candidates (1, :) string
                states (1, :) struct
            end
            arguments (Output)
                changes (1, :) struct
                unresolved (1, :) string
            end

            unresolved = strings(1, 0);
            paths = string({definitions.Path});
            for path = candidates
                % Decide a constrained value directly when its ownership and domain are known.
                [decided, change] = yamada.model.PropertyEditPlanner.constrained( ...
                    component, definitions, changes, path, states);
                if decided
                    changes = [changes change]; %#ok<AGROW>
                    continue
                end

                % Leave only dependents that a restatement rule could change to the trial.
                entry = component.getProperty(path);
                policy = definitions(paths == path).Application.ValuePolicy;
                if ~isempty(entry) || any(policy == ["boundedValue", "numericValue"])
                    unresolved(end + 1) = path; %#ok<AGROW>
                end
            end
        end

        function modes = automaticModePaths(definitions, changes)
            % automaticModePaths Return the Modes that edited autoParameter paths return to automatic.
            %   An autoParameter path, such as XLimitMethod, only shapes the automatic value of its
            %   affected path, so editing it requests that value's Mode as "auto" unless the batch
            %   sets the Mode. Text sizes and weights have no public Mode and add nothing.
            arguments (Input)
                definitions yamada.model.PropertyDefinition
                changes (1, :) struct
            end
            arguments (Output)
                modes (1, :) string
            end

            definitionPaths = string({definitions.Path});
            paths = string({changes.Path});
            modes = strings(1, 0);
            for path = paths
                definition = definitions(definitionPaths == path);
                if ~isscalar(definition) || definition.Application.ValuePolicy ~= "autoParameter", continue, end
                affected = definition.Application.AffectedPaths;
                affected = affected(ismember(affected + "Mode", definitionPaths));
                for target = affected
                    if ~any(paths == target + "Mode"), modes(end + 1) = target + "Mode"; end %#ok<AGROW>
                end
            end
            modes = unique(modes, "stable");
        end

        function changes = withAutomaticModes(changes, modes, states)
            % withAutomaticModes Append "auto" for each Mode that is not already known to be automatic.
            arguments (Input)
                changes (1, :) struct
                modes (1, :) string
                states (1, :) struct
            end
            arguments (Output)
                changes (1, :) struct
            end

            statePaths = arrayfun(@(state) state.Definition.Path, states);
            for mode = modes
                state = states(statePaths == mode);
                if isscalar(state) && state.Resolution.IsKnown && ...
                        string(state.Resolution.EffectiveValue) == "auto", continue, end
                added = changes(1);
                for field = reshape(string(fieldnames(added)), 1, []), added.(field) = []; end
                added.Path = mode;
                added.Value = 'auto';
                changes(end + 1) = added; %#ok<AGROW>
            end
        end

        function result = sameBatch(first, second)
            % sameBatch Return whether two change lists request the same values in the same order.
            arguments (Input)
                first (1, :) struct
                second (1, :) struct
            end
            arguments (Output)
                result (1, 1) logical
            end

            result = numel(first) == numel(second) && ...
                isequal(string({first.Path}), string({second.Path})) && ...
                isequaln({first.Value}, {second.Value});
        end
    end

    methods (Static, Access = private)
        function [decided, change] = constrained(component, definitions, changes, path, states)
            % constrained Keep or clamp a stored bounded Value against requested Limits.
            %   A running component clamps Value into new Limits, so a stored Value
            %   keeps its current effective value when the new domain accepts it and
            %   is otherwise restated to the clamped value. The rule applies only when
            %   both properties are written by at most one dot assignment, so that no
            %   constructor argument or later setter changes the order of application.
            %   decided is true with an empty change when no restatement is needed.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                definitions yamada.model.PropertyDefinition
                changes (1, :) struct
                path (1, 1) string
                states (1, :) struct
            end
            arguments (Output)
                decided (1, 1) logical
                change struct
            end

            decided = false;
            change = struct("Path", {}, "Value", {});

            % Require Limits to constrain this bounded Value through the catalog.
            paths = string({definitions.Path});
            requested = string({changes.Path});
            writer = paths == "Limits";
            if path ~= "Value" || ~any(requested == "Limits") || ~any(writer) || ...
                    definitions(paths == path).Application.ValuePolicy ~= "boundedValue" || ...
                    ~any(definitions(writer).Application.effectTargets("constrain") == path)
                return
            end
            limits = changes(requested == "Limits").Value;
            if ~isnumeric(limits) || numel(limits) ~= 2 || any(~isfinite(limits)) || limits(1) >= limits(2)
                return
            end

            % Accept only one owned literal assignment of each property.
            entry = component.getProperty(path);
            if isempty(entry) || ~entry.IsEditable || entry.ValueKind ~= "literal"
                return
            end
            for target = ["Limits", path]
                settings = component.getSettings(target);
                if numel(settings) > 1 || (isscalar(settings) && settings.Syntax ~= "dot")
                    return
                end
            end
            if isempty(component.getSettings(path))
                return
            end

            % Keep the current effective value inside the new domain, otherwise clamp it.
            match = find(arrayfun(@(state) state.Definition.Path == path, states), 1);
            if isempty(match), return, end
            state = states(match).Resolution;
            value = state.EffectiveValue;
            if ~state.IsKnown || ~isnumeric(value) || isempty(value) || any(~isfinite(value))
                return
            end
            kept = min(max(double(value), double(limits(1))), double(limits(2)));
            decided = true;
            if ~yamada.model.PropertyStateResolver.matchesRequested(state, entry.LiteralValue) || ~isequal(kept, double(value))
                change = struct("Path", path, "Value", {kept});
            end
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
