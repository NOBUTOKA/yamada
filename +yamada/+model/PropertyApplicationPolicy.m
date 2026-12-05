classdef PropertyApplicationPolicy
    % PropertyApplicationPolicy Describe declarative property initialization rules.
    %   This value class validates catalog policy data and orders a complete
    %   property surface. It does not apply setters or evaluate user source.
    %
    %   Example:
    %       policy = yamada.model.PropertyApplicationPolicy( ...
    %           struct("affectedPaths", {{struct("path", "Value", "effect", "constrain")}}));

    properties (Constant)
        % EffectKinds - What a write does to an affected path; the default is invalidate.
        %   The vocabulary is code-owned data in resources/application-effects.json, which the
        %   catalog generation scripts read as well.
        EffectKinds string = yamada.model.PropertyApplicationPolicy.EffectDefinitions.EffectKinds
        % OrderingEffects - Effect kinds whose target new initialization applies after the writer.
        %   An unknown effect has no ordering basis, and deriveIfAutomatic was measured to give the
        %   same state in either order. A value/Mode pair orders through setManualMode
        %   rather than applyMode by choice; swapping them here reverses that order, while parsed
        %   source keeps its own order either way.
        OrderingEffects string = yamada.model.PropertyApplicationPolicy.EffectDefinitions.OrderingEffects
        % OrderRequirements - Sources that may require an order independently of the effect kind.
        %   A relation names one in orderRequiredBy, such as documentation that prescribes an
        %   order whose effect is not reproduced or is already described by another kind.
        OrderRequirements string = yamada.model.PropertyApplicationPolicy.EffectDefinitions.OrderRequirements
    end

    properties (Constant, Access = private)
        % EffectDefinitions - Effect vocabulary read once when the class is first used.
        EffectDefinitions struct = yamada.model.PropertyApplicationPolicy.readEffectDefinitions( ...
            fullfile(fileparts(fileparts(fileparts(mfilename("fullpath")))), "resources", "application-effects.json"))
    end

    properties (SetAccess = private)
        % ValuePolicy - Allowlisted rule for the property's own value, such as its validation family.
        ValuePolicy string = "none"
        % EffectStatus - Unknown, independent, modeled, or explicitly unsupported setter semantics.
        EffectStatus string = "unknown"
        % AffectedPaths - Targets whose state a write of this property can change.
        AffectedPaths string = strings(1, 0)
        % OrderedPaths - Affected targets that new initialization applies after this property,
        %   by their effect kind or by an orderRequiredBy source.
        OrderedPaths string = strings(1, 0)
        % Effects - Effect kind of each affected path, in AffectedPaths order.
        Effects string = strings(1, 0)
        % OrderRequiredBy - Source requiring each affected path's order, or "" when none, in AffectedPaths order.
        OrderRequiredBy string = strings(1, 0)
        % AffectsAll - Whether an unreviewed write invalidates every state of the owner.
        AffectsAll logical = false
        % EffectReason - Audited explanation of an unresolved setter boundary.
        EffectReason string = "Setter effects have not been reviewed."
        % DefaultLiteral - Audited inert MATLAB literal used to seed state resolution.
        DefaultLiteral string = ""
        % HasInitialValue - Whether the audited seed was parsed without evaluation.
        HasInitialValue logical = false
        % InitialValue - Parsed audited default, separate from explicit source settings.
        InitialValue = []
    end

    methods
        function obj = PropertyApplicationPolicy(data, context)
            % PropertyApplicationPolicy Validate application policy metadata.
            %   A policy built from data must declare effectStatus. Called without
            %   arguments, it is the conservative default for definitions outside a
            %   catalog: unknown status that affects every state.
            arguments (Input)
                data = struct("effectStatus", "unknown")
                context (1, 1) string = "application"
            end
            arguments (Output)
                obj (1, 1) yamada.model.PropertyApplicationPolicy
            end

            % Keep catalog failures contextual and reject executable extensions.
            if ~isstruct(data) || ~isscalar(data)
                obj.fail(context, "Expected one application policy object.");
            end
            unknown = setdiff(string(fieldnames(data)), ...
                ["valuePolicy", "defaultLiteral", "effectStatus", "affectedPaths", "effectReason"]);
            if ~isempty(unknown)
                obj.fail(context + "." + unknown(1), "Unknown application policy field.");
            end
            if isfield(data, "valuePolicy")
                obj.ValuePolicy = obj.identifier(data.valuePolicy, ...
                    ["none", "itemSelection", "boundedValue", "numericValue", ...
                    "axisWidth", "positionAlias", "squarePositionAlias", ...
                    "textValue", "componentReference", "layout", "gridTracks", "buttonSelection", "positionInput", "sliderPosition", "squarePosition", "switchPosition", "semicircularPosition", "linearPosition", ...
                    "autoParameter"], context + ".valuePolicy");
            end
            % Declared policies state their review status; only the no-argument default stays implicit.
            if ~isfield(data, "effectStatus")
                obj.fail(context + ".effectStatus", ...
                    "Declare unknown, independent, modeled, or unsupported.");
            end
            obj.EffectStatus = obj.identifier(data.effectStatus, ...
                ["unknown", "independent", "modeled", "unsupported"], context + ".effectStatus");
            % Relations name affected targets; "all" marks an unreviewed whole-surface boundary.
            if isfield(data, "affectedPaths")
                [obj.AffectedPaths, obj.OrderedPaths, obj.AffectsAll, obj.Effects, obj.OrderRequiredBy] = ...
                    obj.relations(data.affectedPaths, context + ".affectedPaths");
            elseif any(obj.EffectStatus == ["unknown", "unsupported"])
                % An unreviewed write without a declared range conservatively affects every state.
                obj.AffectsAll = true;
            end
            if isfield(data, "effectReason")
                if ~((ischar(data.effectReason) && isrow(data.effectReason)) || ...
                        (isstring(data.effectReason) && isscalar(data.effectReason))) || ...
                        ismissing(string(data.effectReason)) || strlength(strtrim(string(data.effectReason))) == 0
                    obj.fail(context + ".effectReason", "Expected a nonempty explanation.");
                end
                obj.EffectReason = string(data.effectReason);
            end
            if isfield(data, "defaultLiteral")
                raw = data.defaultLiteral;
                if ~((ischar(raw) && isrow(raw)) || (isstring(raw) && isscalar(raw)))
                    obj.fail(context + ".defaultLiteral", "Expected one inert MATLAB literal string.");
                end
                obj.DefaultLiteral = string(raw);
                if ismissing(obj.DefaultLiteral) || strlength(strtrim(obj.DefaultLiteral)) == 0
                    obj.fail(context + ".defaultLiteral", "Expected a nonempty MATLAB literal string.");
                end
                [obj.InitialValue, obj.HasInitialValue] = yamada.source.MatlabLiteralParser.parse(obj.DefaultLiteral);
                if ~obj.HasInitialValue
                    obj.fail(context + ".defaultLiteral", "Unsupported seed literal; expressions are never evaluated.");
                end
            end
        end
    end

    methods
        function data = relationData(obj, excluded)
            % relationData Encode the relations as catalog metadata, omitting excluded targets.
            arguments (Input)
                obj (1, 1) yamada.model.PropertyApplicationPolicy
                excluded string = strings(1, 0)
            end
            arguments (Output)
                data
            end

            if obj.AffectsAll && isempty(obj.AffectedPaths)
                data = 'all';
                return
            end
            kept = obj.AffectedPaths(~ismember(obj.AffectedPaths, excluded));
            data = cell(1, numel(kept));
            for index = 1:numel(kept)
                at = obj.AffectedPaths == kept(index);
                data{index} = struct("path", char(kept(index)), "effect", char(obj.Effects(at)));
                if strlength(obj.OrderRequiredBy(at)) > 0
                    data{index}.orderRequiredBy = char(obj.OrderRequiredBy(at));
                end
            end
        end

        function targets = effectTargets(obj, effect)
            % effectTargets Return the affected paths that a write changes by one effect kind.
            arguments (Input)
                obj (1, 1) yamada.model.PropertyApplicationPolicy
                effect (1, 1) string
            end
            arguments (Output)
                targets (1, :) string
            end

            targets = obj.AffectedPaths(obj.Effects == effect);
        end
    end

    methods (Static)
        function effect = modeEffect(definitions, path)
            % modeEffect Return what restoring auto on the Mode of one value does to that value.
            %   "applyMode" returns the value to automatic, "applyModeInConstructor" does so only
            %   in constructor arguments, "none" keeps the stored value, and "" means the value has
            %   no Mode that its writes set to manual. The width family resolves its own Modes.
            arguments (Input)
                definitions yamada.model.PropertyDefinition
                path (1, 1) string
            end
            arguments (Output)
                effect (1, 1) string
            end

            effect = "";
            paths = string({definitions.Path});
            value = find(paths == path, 1);
            mode = find(paths == path + "Mode", 1);
            if isempty(value) || isempty(mode) || definitions(value).Application.ValuePolicy == "axisWidth" || ...
                    ~any(definitions(value).Application.effectTargets("setManualMode") == path + "Mode")
                return
            end
            effect = "none";
            for candidate = ["applyMode", "applyModeInConstructor"]
                if any(definitions(mode).Application.effectTargets(candidate) == path), effect = candidate; end
            end
        end

        function [sources, receivers, modes] = copyRelations(definitions)
            % copyRelations Return copyIfAutomatic pairs on one surface, every source before its receivers.
            %   receivers(k) copies sources(k) while modes(k), the Mode whose applyMode relation
            %   names that receiver, is automatic; modes(k) is "" when no Mode governs it. The
            %   catalog loader already rejects cycles among ordering effects such as this one.
            arguments (Input)
                definitions yamada.model.PropertyDefinition
            end
            arguments (Output)
                sources (1, :) string
                receivers (1, :) string
                modes (1, :) string
            end

            % Collect the pairs whose receiver exists on this surface.
            paths = string({definitions.Path});
            pending = strings(0, 2);
            governing = dictionary(string([]), string([]));
            for index = 1:numel(definitions)
                for target = definitions(index).Application.effectTargets("copyIfAutomatic")
                    if target ~= paths(index) && any(paths == target)
                        pending(end + 1, :) = [paths(index) target]; %#ok<AGROW>
                    end
                end
                for target = definitions(index).Application.effectTargets("applyMode")
                    governing(target) = paths(index);
                end
            end

            % Emit a pair once no remaining pair still writes its source.
            sources = strings(1, 0);
            receivers = strings(1, 0);
            modes = strings(1, 0);
            while ~isempty(pending)
                ready = find(~ismember(pending(:, 1), pending(:, 2)), 1);
                if isempty(ready)
                    error("yamada:PropertyApplicationPolicy:CyclicCopy", "copyIfAutomatic relations form a cycle.");
                end
                sources(end + 1) = pending(ready, 1); %#ok<AGROW>
                receivers(end + 1) = pending(ready, 2); %#ok<AGROW>
                mode = "";
                if isKey(governing, receivers(end)), mode = governing(receivers(end)); end
                modes(end + 1) = mode; %#ok<AGROW>
                pending(ready, :) = [];
            end
        end

        function edges = prerequisites(definitions)
            % prerequisites Return direct ordering edges, where edges(S, T) applies T after S.
            %   Only relations whose effect kind is in OrderingEffects contribute. A relation to
            %   the writer itself only describes its own state, and targets outside the surface,
            %   such as parent-suppressed paths, add no edges.
            arguments (Input)
                definitions yamada.model.PropertyDefinition
            end
            arguments (Output)
                edges logical
            end

            paths = string({definitions.Path});
            count = numel(paths);
            edges = false(count);
            for index = 1:count
                policy = definitions(index).Application;
                edges(index, ismember(paths, policy.OrderedPaths)) = true;
            end
            edges(1:count + 1:end) = false;
        end

        function reaches = prerequisiteClosure(definitions)
            % prerequisiteClosure Return transitive ordering edges after validating the graph.
            arguments (Input)
                definitions yamada.model.PropertyDefinition
            end
            arguments (Output)
                reaches logical
            end

            yamada.model.PropertyApplicationPolicy.orderDefinitions(definitions);
            reaches = yamada.model.PropertyApplicationPolicy.prerequisites(definitions);
            for index = 1:size(reaches, 1)
                reaches = reaches | (reaches(:, index) & reaches(index, :));
            end
        end

        function order = orderDefinitions(definitions, context, suppressedPaths)
            % orderDefinitions Validate dependencies and return a stable topological order.
            arguments (Input)
                definitions yamada.model.PropertyDefinition
                context (1, 1) string = "properties"
                suppressedPaths string = strings(1, 0)
            end
            arguments (Output)
                order (1, :) double
            end

            % Validate the expanded concrete surface rather than reusable fragments.
            count = numel(definitions);
            paths = string({definitions.Path});
            if numel(unique(paths)) ~= count
                yamada.model.PropertyApplicationPolicy.fail(context, "Property paths must be unique.");
            end
            for index = 1:count
                policy = definitions(index).Application;
                if any(~ismember(policy.AffectedPaths, [paths reshape(suppressedPaths, 1, [])]))
                    yamada.model.PropertyApplicationPolicy.fail(context + "." + paths(index), ...
                        "Unknown affected property path outside the declared parent suppression.");
                end
            end
            edges = yamada.model.PropertyApplicationPolicy.prerequisites(definitions);

            % Prefer the earliest original property whenever multiple nodes are ready.
            order = zeros(1, count);
            remaining = true(1, count);
            for index = 1:count
                ready = find(remaining & ~any(edges, 1), 1);
                if isempty(ready)
                    yamada.model.PropertyApplicationPolicy.fail(context, ...
                        "Cyclic application dependencies: " + strjoin(paths(remaining), ", ") + ".");
                end
                order(index) = ready;
                remaining(ready) = false;
                edges(ready, :) = false;
            end
        end
    end

    methods (Static, Access = private)
        function [paths, ordered, all, effects, requiredBy] = relations(raw, context)
            % relations Parse affected-path relations, their effect kinds, and order requirements.
            %   A relation is ordered when its effect kind orders it or orderRequiredBy names a source.
            arguments (Input)
                raw
                context (1, 1) string
            end
            arguments (Output)
                paths (1, :) string
                ordered (1, :) string
                all (1, 1) logical
                effects (1, :) string
                requiredBy (1, :) string
            end

            paths = strings(1, 0);
            ordered = strings(1, 0);
            effects = strings(1, 0);
            requiredBy = strings(1, 0);
            all = false;
            if (ischar(raw) && isrow(raw)) || (isstring(raw) && isscalar(raw))
                if string(raw) ~= "all"
                    yamada.model.PropertyApplicationPolicy.fail(context, "Expected ""all"" or an array of relations.");
                end
                all = true;
                return
            end
            % JSON decoding yields a struct array for uniform objects and a cell array otherwise.
            if isstruct(raw)
                items = num2cell(raw);
            elseif iscell(raw)
                items = raw;
            elseif isnumeric(raw) && isempty(raw)
                items = {};
            elseif isstring(raw)
                items = cellstr(raw);
            else
                yamada.model.PropertyApplicationPolicy.fail(context, "Expected an array of relations.");
            end
            for index = 1:numel(items)
                item = items{index};
                effect = "invalidate";
                source = "";
                if isstruct(item) && isscalar(item)
                    unknown = setdiff(string(fieldnames(item)), ["path", "effect", "orderRequiredBy"]);
                    if ~isfield(item, "path") || ~isempty(unknown)
                        yamada.model.PropertyApplicationPolicy.fail(context, ...
                            "A relation needs a path and may only add an effect and orderRequiredBy.");
                    end
                    if isfield(item, "effect")
                        effect = yamada.model.PropertyApplicationPolicy.identifier(item.effect, ...
                            yamada.model.PropertyApplicationPolicy.EffectKinds, context + ".effect");
                    end
                    if isfield(item, "orderRequiredBy")
                        source = yamada.model.PropertyApplicationPolicy.identifier(item.orderRequiredBy, ...
                            yamada.model.PropertyApplicationPolicy.OrderRequirements, context + ".orderRequiredBy");
                    end
                    item = item.path;
                end
                if ~((ischar(item) && isrow(item)) || (isstring(item) && isscalar(item))) || ismissing(string(item)) || ...
                        isempty(regexp(char(item), '^[A-Za-z]\w*(\.[A-Za-z]\w*)*$', 'once'))
                    yamada.model.PropertyApplicationPolicy.fail(context, "Expected valid property paths.");
                end
                paths(end + 1) = string(item); %#ok<AGROW>
                if any(yamada.model.PropertyApplicationPolicy.OrderingEffects == effect) || strlength(source) > 0
                    ordered(end + 1) = string(item); %#ok<AGROW>
                end
                effects(end + 1) = effect; %#ok<AGROW>
                requiredBy(end + 1) = source; %#ok<AGROW>
            end
            if numel(unique(paths)) ~= numel(paths)
                yamada.model.PropertyApplicationPolicy.fail(context, "Expected unique property paths.");
            end
        end

        function value = identifier(raw, allowed, context)
            % identifier Check one symbolic token without coercing numeric values.
            arguments (Input)
                raw
                allowed (1, :) string
                context (1, 1) string
            end
            arguments (Output)
                value (1, 1) string
            end

            if ~(ischar(raw) && isrow(raw)) && ~(isstring(raw) && isscalar(raw))
                yamada.model.PropertyApplicationPolicy.fail(context, "Expected one string identifier.");
            end
            value = string(raw);
            if ismissing(value) || ~any(allowed == value)
                yamada.model.PropertyApplicationPolicy.fail(context, ...
                    "Expected one of: " + strjoin(allowed, ", ") + ".");
            end
        end

        function definitions = readEffectDefinitions(file)
            % readEffectDefinitions Read and validate the shared effect vocabulary.
            %   Each effect is an object with a unique name and an explicit ordersTarget flag,
            %   so an ordering effect cannot name an undeclared kind. invalidate is the
            %   default effect of a plain relation and therefore must exist without ordering.
            arguments (Input)
                file (1, 1) string
            end
            arguments (Output)
                definitions (1, 1) struct
            end

            % Decode the file as data; it never contains executable content.
            identifier = "yamada:PropertyApplicationPolicy:InvalidEffectDefinitions";
            try
                data = jsondecode(fileread(file));
            catch exception
                error(identifier, "Cannot read effect definitions %s: %s", file, exception.message);
            end
            if ~isstruct(data) || ~isscalar(data) || ~isempty(setdiff(string(fieldnames(data)), ["effects", "orderRequirements"])) || ...
                    ~isfield(data, "effects") || ~isfield(data, "orderRequirements")
                error(identifier, "Effect definitions need only effects and orderRequirements.");
            end

            % Validate each effect entry and its ordering flag.
            effects = data.effects;
            if ~isstruct(effects) || isempty(effects) || ...
                    ~isempty(setxor(string(fieldnames(effects)), ["name", "ordersTarget"]))
                error(identifier, "Each effect needs exactly a name and an ordersTarget flag.");
            end
            names = strings(1, 0);
            ordering = false(1, 0);
            for effect = reshape(effects, 1, [])
                if ~(ischar(effect.name) && isrow(effect.name)) || ...
                        isempty(regexp(effect.name, '^[A-Za-z]\w*$', 'once'))
                    error(identifier, "Effect names must be identifiers.");
                end
                if ~islogical(effect.ordersTarget) || ~isscalar(effect.ordersTarget)
                    error(identifier, "Effect %s needs a logical ordersTarget flag.", effect.name);
                end
                names(end + 1) = string(effect.name); %#ok<AGROW>
                ordering(end + 1) = effect.ordersTarget; %#ok<AGROW>
            end
            if numel(unique(names)) ~= numel(names)
                error(identifier, "Effect names must be unique.");
            end
            if ~any(names == "invalidate") || ordering(names == "invalidate")
                error(identifier, "The default effect invalidate must exist and must not order its target.");
            end

            % Validate the order requirement sources.
            requirements = data.orderRequirements;
            if ~iscellstr(requirements) && ~(ischar(requirements) && isrow(requirements))
                error(identifier, "orderRequirements must be an array of identifiers.");
            end
            requirements = reshape(string(requirements), 1, []);
            if any(cellfun(@isempty, regexp(cellstr(requirements), '^[A-Za-z]\w*$', 'once'))) || ...
                    numel(unique(requirements)) ~= numel(requirements)
                error(identifier, "orderRequirements must be unique identifiers.");
            end

            definitions = struct("EffectKinds", names, "OrderingEffects", names(ordering), ...
                "OrderRequirements", requirements);
        end

        function fail(context, message)
            % fail Report one contextual catalog contract violation.
            arguments (Input)
                context (1, 1) string
                message (1, 1) string
            end

            error("yamada:ComponentCatalogLoader:InvalidCatalog", "%s: %s", context, message);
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
