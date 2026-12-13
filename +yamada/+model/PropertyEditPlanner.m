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
        function [changes, unresolved, decisions] = plan(component, definitions, changes, candidates, states)
            % plan Append decided dependent changes and return the dependents that still need a trial.
            %   candidates are the transitive dependents that a restatement may change, and states
            %   are the current Inspector states of the component. Each candidate is judged from
            %   the catalog edges that reach it from the batch: it is excluded when no edge can
            %   change it, given a decided change, or left unresolved for the candidate trial.
            %   Decided changes are writers as well, so the judgment restarts with their edges
            %   until it reproduces the additions it assumed; otherwise nothing is decided.
            %   decisions names each candidate's outcome and the edges that justified it.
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
                decisions struct
            end

            % Judge every candidate again whenever the assumed additions change.
            requested = changes;
            assumed = changes([]);
            seen = {assumed};
            for attempt = 1:numel(candidates) + 1 %#ok<FXUP>
                batch = [requested assumed];
                edges = yamada.model.PropertyEditPlanner.influences(definitions, string({batch.Path}));
                [additions, unresolved, decisions] = yamada.model.PropertyEditPlanner.judge( ...
                    component, definitions, requested, assumed, candidates, states, edges);
                if yamada.model.PropertyEditPlanner.sameBatch(additions, assumed)
                    changes = [requested additions];
                    return
                end
                if any(cellfun(@(earlier) yamada.model.PropertyEditPlanner.sameBatch(additions, earlier), seen))
                    break
                end
                assumed = additions;
                seen{end + 1} = assumed; %#ok<AGROW>
            end

            % Additions that do not settle leave every candidate to the trial.
            changes = requested;
            unresolved = candidates;
            decisions = struct("Path", cellstr(candidates), "Outcome", "unresolved", ...
                "Reason", "The decided changes did not settle.", "Edges", "");
        end

        function edges = influences(definitions, writers)
            % influences Return the catalog edges that writes of the given paths reach transitively.
            %   Each edge names a writer, a target, and the effect of the writer on the target. A
            %   reached target is followed as a writer, because its change can reach further. An
            %   edge is visited once per writer, target, and effect, so two writers reaching one
            %   target by the same effect stay two edges. A writer that affects every state gives
            %   the effect "all".
            arguments (Input)
                definitions yamada.model.PropertyDefinition
                writers (1, :) string
            end
            arguments (Output)
                edges struct
            end

            paths = string({definitions.Path});
            edges = struct("Writer", {}, "Target", {}, "Effect", {});
            visited = strings(1, 0);
            queue = unique(writers, "stable");
            followed = strings(1, 0);
            while ~isempty(queue)
                writer = queue(1);
                queue(1) = [];
                if any(followed == writer) || ~any(paths == writer), continue, end
                followed(end + 1) = writer; %#ok<AGROW>
                policy = definitions(paths == writer).Application;
                targets = policy.AffectedPaths;
                effects = policy.Effects;
                if policy.AffectsAll
                    targets = paths;
                    effects = repmat("all", 1, numel(paths));
                end
                for index = 1:numel(targets)
                    target = targets(index);
                    key = writer + "|" + target + "|" + effects(index);
                    if target == writer || any(visited == key), continue, end
                    visited(end + 1) = key; %#ok<AGROW>
                    edges(end + 1) = struct("Writer", writer, "Target", target, "Effect", effects(index)); %#ok<AGROW>
                    queue(end + 1) = target; %#ok<AGROW>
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
        function [additions, unresolved, decisions] = judge(component, definitions, requested, assumed, candidates, states, edges)
            % judge Decide each candidate once from the edges of the request and the assumed additions.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                definitions yamada.model.PropertyDefinition
                requested (1, :) struct
                assumed (1, :) struct
                candidates (1, :) string
                states (1, :) struct
                edges struct
            end
            arguments (Output)
                additions (1, :) struct
                unresolved (1, :) string
                decisions struct
            end

            additions = requested([]);
            unresolved = strings(1, 0);
            decisions = struct("Path", {}, "Outcome", {}, "Reason", {}, "Edges", {});
            paths = string({definitions.Path});
            batch = [requested assumed];
            for path = candidates
                incoming = edges([edges.Target] == path);
                described = "";
                if ~isempty(incoming), described = strjoin([incoming.Writer] + ":" + [incoming.Effect], ", "); end

                % A constrained Value is decided only when Limits is the one edge that reaches it.
                [decided, change] = yamada.model.PropertyEditPlanner.constrained( ...
                    component, definitions, requested, path, states);
                if decided && all([incoming.Writer] == "Limits" & [incoming.Effect] == "constrain")
                    outcome = "excluded";
                    reason = "Limits keeps the current Value.";
                    if ~isempty(change)
                        additions = [additions change]; %#ok<AGROW>
                        outcome = "added";
                        reason = "Limits clamps the stored Value.";
                    end
                    decisions(end + 1) = struct("Path", path, "Outcome", outcome, "Reason", reason, "Edges", described); %#ok<AGROW>
                    continue
                end

                % No restatement rule can change an unset dependent without a bounded or numeric value.
                entry = component.getProperty(path);
                policy = definitions(paths == path).Application.ValuePolicy;
                if isempty(entry) && ~any(policy == ["boundedValue", "numericValue"])
                    decisions(end + 1) = struct("Path", path, "Outcome", "excluded", ...
                        "Reason", "No restatement rule applies to an unset dependent.", "Edges", described); %#ok<AGROW>
                    continue
                end

                % A stored literal that no reaching edge changes keeps its value.
                [kept, reason] = yamada.model.PropertyEditPlanner.unaffected( ...
                    component, definitions, batch, path, states, edges, incoming);
                if kept
                    decisions(end + 1) = struct("Path", path, "Outcome", "excluded", "Reason", reason, "Edges", described); %#ok<AGROW>
                else
                    unresolved(end + 1) = path; %#ok<AGROW>
                    decisions(end + 1) = struct("Path", path, "Outcome", "unresolved", "Reason", reason, "Edges", described); %#ok<AGROW>
                end
            end
        end

        function [kept, reason] = unaffected(component, definitions, batch, path, states, edges, incoming)
            % unaffected Prove that every edge reaching a stored literal leaves its effective value.
            %   The literal must already be the effective value, and every related property, the
            %   Mode included, must be written at most once by an owned dot assignment, so no
            %   automatic follow-up during initialization and no unknown write can intervene. A
            %   setManualMode edge leaves a stored "manual" in either order. A copyIfAutomatic or
            %   deriveIfAutomatic edge does nothing while the target's Mode stays manual: the Mode
            %   is then known to be manual, is not in the batch, and is reached only by edges that
            %   set it manual. An applyMode edge from that same manual Mode keeps the value as well.
            %   Any other edge is not proven.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                definitions yamada.model.PropertyDefinition
                batch (1, :) struct
                path (1, 1) string
                states (1, :) struct
                edges struct
                incoming struct
            end
            arguments (Output)
                kept (1, 1) logical
                reason (1, 1) string
            end

            kept = false;
            paths = string({definitions.Path});
            changed = string({batch.Path});

            % The stored literal must be the only owned occurrence and match the effective value.
            entry = component.getProperty(path);
            state = yamada.model.PropertyEditPlanner.stateOf(states, path);
            if isempty(entry) || ~entry.IsEditable || entry.ValueKind ~= "literal" || ...
                    ~yamada.model.PropertyEditPlanner.singleAssignment(component, path) || ...
                    isempty(state) || ~yamada.model.PropertyStateResolver.matchesRequested(state, entry.LiteralValue)
                reason = "The stored value is not one owned literal equal to its effective value.";
                return
            end
            if isempty(incoming)
                reason = "No catalog edge explains why this dependent is reached.";
                return
            end

            for edge = incoming
                % Each writer must have reviewed effects and at most one owned assignment.
                writer = definitions(paths == edge.Writer).Application;
                if ~any(writer.EffectStatus == ["modeled", "independent"]) || writer.AffectsAll || ...
                        ~yamada.model.PropertyEditPlanner.singleAssignment(component, edge.Writer)
                    reason = edge.Writer + " has an unreviewed effect or several occurrences.";
                    return
                end
                switch edge.Effect
                    case "setManualMode"
                        if ~yamada.model.PropertyEditPlanner.isText(entry.LiteralValue, "manual")
                            reason = edge.Writer + " sets this Mode to manual.";
                            return
                        end
                    case {'copyIfAutomatic', 'deriveIfAutomatic', 'applyMode'}
                        % applyMode is proven only from the value's own Mode, which then stays manual.
                        mode = path + "Mode";
                        modeState = yamada.model.PropertyEditPlanner.stateOf(states, mode);
                        modeEdges = edges([edges.Target] == mode);
                        if (edge.Effect == "applyMode" && edge.Writer ~= mode) || ...
                                ~any(paths == mode) || any(changed == mode) || isempty(modeState) || ~modeState.IsKnown || ...
                                ~yamada.model.PropertyEditPlanner.isText(modeState.EffectiveValue, "manual") || ...
                                ~yamada.model.PropertyEditPlanner.singleAssignment(component, mode) || ...
                                ~all([modeEdges.Effect] == "setManualMode")
                            reason = "The Mode of this value may become automatic.";
                            return
                        end
                    otherwise
                        reason = "The " + edge.Effect + " effect of " + edge.Writer + " is not proven.";
                        return
                end
            end
            kept = true;
            reason = "Every reaching edge leaves the stored value.";
        end

        function result = singleAssignment(component, path)
            % singleAssignment Return whether a path has no occurrence or one owned dot assignment.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                path (1, 1) string
            end
            arguments (Output)
                result (1, 1) logical
            end

            settings = component.getSettings(path);
            result = isempty(settings) || (isscalar(settings) && settings.Syntax == "dot");
        end

        function state = stateOf(states, path)
            % stateOf Return one property's resolution from Inspector states, or empty.
            arguments (Input)
                states (1, :) struct
                path (1, 1) string
            end
            arguments (Output)
                state yamada.model.PropertyState
            end

            state = yamada.model.PropertyState.empty;
            match = find(arrayfun(@(item) item.Definition.Path == path, states), 1);
            if ~isempty(match), state = states(match).Resolution; end
        end

        function result = isText(value, text)
            % isText Return whether a value is the given scalar text.
            arguments (Input)
                value
                text (1, 1) string
            end
            arguments (Output)
                result (1, 1) logical
            end

            result = ((ischar(value) && isrow(value)) || (isstring(value) && isscalar(value))) && string(value) == text;
        end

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
                if ~yamada.model.PropertyEditPlanner.singleAssignment(component, target), return, end
            end
            if isempty(component.getSettings(path))
                return
            end

            % Keep the current effective value inside the new domain, otherwise clamp it.
            state = yamada.model.PropertyEditPlanner.stateOf(states, path);
            if isempty(state), return, end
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
