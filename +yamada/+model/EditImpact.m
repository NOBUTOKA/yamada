classdef EditImpact
    % EditImpact Decide which analysis results an edit may have changed.
    %   The decision compares the model inputs before and after the edit, as
    %   yamada.model.EvaluationContext captured them. It holds every rule about
    %   what the checks of yamada.validation.ModelValidator and the states of
    %   yamada.model.PropertyStateResolver read, so no operation keeps rules of
    %   its own. An operation may name components it changed; the names only
    %   widen the result. Source positions are not compared, because an edit
    %   elsewhere moves them without changing any result.
    %
    %   Example:
    %       impact = yamada.model.EditImpact(before.inputs(), after.inputs());
    %       owners = impact.unanswered(required, result.Completed);

    properties (SetAccess = private)
        % Checked - Components with a check that may answer differently.
        Checked string = strings(1, 0)
        % Restructured - Checked components whose identity or placement changed, so their structure checks repeat too.
        Restructured string = strings(1, 0)
        % Invalidated - Components, removed ones included, whose evaluated states may differ.
        Invalidated string = strings(1, 0)
        % IsLocal - Whether every change stays within the states of the changed components.
        IsLocal logical = true
        % ChangesDocument - Whether an input of the document-wide checks changed.
        ChangesDocument logical = false
    end

    properties (Access = private)
        % Narrow lists the checked components whose only affected check is their property check.
        Narrow string = strings(1, 0)
    end

    methods
        function obj = EditImpact(before, after, named)
            % EditImpact Compare captured model inputs; NAMED components count as changed even when equal.
            arguments (Input)
                before (1, 1) struct
                after (1, 1) struct
                named (1, :) string = strings(1, 0)
            end
            arguments (Output)
                obj (1, 1) yamada.model.EditImpact
            end
            registry = yamada.model.ComponentRegistry.current();
            old = before.Components; new = after.Components;
            oldIds = yamada.model.EditImpact.column(old, "Id"); ids = yamada.model.EditImpact.column(new, "Id");
            removed = setdiff(oldIds, ids);
            obj.ChangesDocument = before.ClassName ~= after.ClassName || before.RootComponentId ~= after.RootComponentId;

            % An unresolved execution effect makes values of any component unknown.
            for field = ["HasUnresolvedLifecycleEffects", "HasUnresolvedExecutableEffects", "HasUnrecognizedSetter"]
                if yamada.model.EditImpact.flag(before, field) == yamada.model.EditImpact.flag(after, field), continue, end
                obj.Checked = ids; obj.Restructured = ids; obj.Invalidated = [ids removed]; obj.IsLocal = false;
                return
            end

            % Each component is compared with itself, so an equal one contributes no change of its own.
            [~, origin] = ismember(ids, oldIds);
            wide = origin == 0; local = ismember(ids, named); restructured = wide; renumbered = false(size(ids));
            for index = find(origin > 0)
                first = old(origin(index)); second = new(index);
                if isequaln(first, second), continue, end
                if ~isequaln(yamada.model.EditImpact.identity(first), yamada.model.EditImpact.identity(second))
                    wide(index) = true; restructured(index) = true; continue
                end
                if yamada.model.EditImpact.onlyMoved(first, second), continue, end
                [paths, same, renumbered(index)] = yamada.model.EditImpact.changedPaths(first, second);
                if same && isempty(paths), continue, end
                parentFactory = yamada.model.EditImpact.column(new(ids == second.ParentId), "Factory");
                if same && yamada.model.EditImpact.staysLocal(registry, first, second, paths, parentFactory)
                    local(index) = true;
                else
                    wide(index) = true;
                end
            end
            % A setting that now runs before or after another component's setting may give that component another value.
            moved = yamada.model.EditImpact.reordered(old, new, ids(wide));
            wide = wide | ismember(ids, moved);

            % Topology affects only the participating containers and their modeled child policies.
            checked = ids(wide | local); affected = ids(wide | local | renumbered);
            for index = 1:numel(new)
                member = new(index);
                if origin(index) == 0 || ~isequaln(old(origin(index)).Children, member.Children)
                    affected(end + 1) = member.Id; %#ok<AGROW>
                    if registry.couplesChildTopology(member.Factory)
                        checked(end + 1) = member.Id; %#ok<AGROW>
                        affected = [affected yamada.model.EditImpact.descendants(new, member.Id)]; %#ok<AGROW>
                    elseif ~isempty(registry.selectionMembers(member.Factory))
                        checked(end + 1) = member.Id; %#ok<AGROW>
                    end
                    obj.IsLocal = false;
                end
                % States of this and of coupled components refer to setting identities, which no check reads.
                if ~wide(index) && ~renumbered(index) && (local(index) || ~any(checked == member.Id)), continue, end
                affected = [affected ids(yamada.model.EvaluationContext.stateScope(new, member.Id)) ...
                    yamada.model.EditImpact.descendants(new, member.Id)]; %#ok<AGROW>
                if ~wide(index) && ~any(checked == member.Id), continue, end
                % A coupled ancestor resolves its own values from the members below it.
                parent = member.ParentId; visited = strings(1, 0);
                while parent ~= ""
                    assert(~any(visited == parent), "yamada:DocumentModel:InvalidParent", "An edited parent chain must be acyclic.");
                    visited(end + 1) = parent; %#ok<AGROW>
                    owner = new(ids == parent); if isempty(owner), break, end
                    if registry.couplesChildTopology(owner.Factory), checked(end + 1) = owner.Id; end %#ok<AGROW>
                    parent = owner.ParentId;
                end
            end
            obj.IsLocal = obj.IsLocal && ~any(wide | renumbered) && isempty(removed);

            % The Units warning of a child names its parent and reads the parent's AutoResizeChildren.
            for index = find(ismember(ids, checked) & origin > 0)
                member = new(index);
                if isempty(member.Children), continue, end
                if ~isequaln(yamada.model.EditImpact.childResizeInputs(old(origin(index))), ...
                        yamada.model.EditImpact.childResizeInputs(member))
                    checked = [checked reshape(member.Children, 1, [])]; %#ok<AGROW>
                end
            end
            % A reference check looks up the component or the method that an expression names.
            touched = setxor(yamada.model.EditImpact.column(old, "Name") + "|" + yamada.model.EditImpact.column(old, "Factory"), ...
                yamada.model.EditImpact.column(new, "Name") + "|" + yamada.model.EditImpact.column(new, "Factory"));
            methods = setxor(yamada.model.EditImpact.definedMethods(before), yamada.model.EditImpact.definedMethods(after));
            checked = [checked yamada.model.EditImpact.referringOwners(new, extractBefore(touched, "|"), methods)];

            obj.Checked = ids(ismember(ids, checked)); obj.Restructured = ids(restructured);
            obj.Invalidated = [ids(ismember(ids, affected)) removed];
            obj.Narrow = setdiff(ids(local & ~wide), checked(numel(ids(wide | local)) + 1:end));
        end

        function ids = unanswered(obj, required, performed)
            % unanswered Return the components with a check this impact covers that PERFORMED does not list.
            %   REQUIRED lists the check keys that apply to the document.
            arguments (Input)
                obj (1, 1) yamada.model.EditImpact
                required (1, :) string
                performed (1, :) string
            end
            arguments (Output)
                ids (1, :) string
            end
            checks = extractBefore(required, "|"); owners = extractAfter(required, "|");
            structural = ismember(checks, ["uniqueness", "identity", "hierarchy"]);
            needed = (ismember(owners, obj.Checked) & ~structural) | ismember(owners, obj.Restructured);
            needed = needed & (checks == "properties" | ~ismember(owners, obj.Narrow));
            ids = unique(owners(needed & ~ismember(required, performed)), "stable");
        end
    end

    methods (Static)
        function ids = invalidatedBy(before, after, changed)
            % invalidatedBy Return Invalidated for an edit whose caller proved every other component equal.
            %   CHANGED names the only components that may differ in more than
            %   source positions. When the rules keep each change within its own
            %   component, the other components need no comparison.
            arguments (Input)
                before (1, 1) struct
                after (1, 1) struct
                changed (1, :) string
            end
            arguments (Output)
                ids (1, :) string
            end
            registry = yamada.model.ComponentRegistry.current();
            local = true;
            for field = ["HasUnresolvedLifecycleEffects", "HasUnresolvedExecutableEffects", "HasUnrecognizedSetter"]
                local = local && yamada.model.EditImpact.flag(before, field) == yamada.model.EditImpact.flag(after, field);
            end
            known = yamada.model.EditImpact.column(after.Components, "Id");
            for id = changed
                index = find(known == id, 1);
                first = before.Components(index); second = after.Components(index);
                local = local && isequaln(yamada.model.EditImpact.identity(first), yamada.model.EditImpact.identity(second)) && ...
                    isequaln(first.Children, second.Children);
                if ~local, break, end
                [paths, same, renumbered] = yamada.model.EditImpact.changedPaths(first, second);
                parentFactory = yamada.model.EditImpact.column(after.Components(known == second.ParentId), "Factory");
                local = same && ~renumbered && yamada.model.EditImpact.staysLocal(registry, first, second, paths, parentFactory);
            end
            if local, ids = changed; return, end

            % Equal components are compared as the same record, so only the changed ones contribute.
            unchanged = ~ismember(known, changed);
            before.Components(unchanged) = after.Components(unchanged);
            ids = yamada.model.EditImpact(before, after).Invalidated;
        end
    end

    methods (Static, Access = private)
        function values = column(components, field)
            % column Return one text field of captured components as a row, also when there is none.
            arguments (Input)
                components struct
                field (1, 1) string
            end
            arguments (Output)
                values (1, :) string
            end
            values = strings(1, 0);
            if ~isempty(components), values = string({components.(field)}); end
        end

        function result = flag(inputs, field)
            % flag Return a document flag, false when absent.
            arguments (Input)
                inputs (1, 1) struct
                field (1, 1) string
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = isfield(inputs.Metadata, field) && inputs.Metadata.(field);
        end

        function value = identity(component)
            % identity Return what a component is and where it belongs, without settings, children, or positions.
            arguments (Input)
                component (1, 1) struct
            end
            arguments (Output)
                value (1, 1) struct
            end
            metadata = component.Metadata;
            % Creation order is compared together with the settings by reordered.
            if isfield(metadata, "InitializationCreationSequence"), metadata = rmfield(metadata, "InitializationCreationSequence"); end
            value = struct("Name", component.Name, "Factory", component.Factory, "DeclaredType", component.DeclaredType, ...
                "Origin", component.Origin, "ParentId", component.ParentId, "IsEditable", component.IsEditable, "Metadata", metadata);
        end

        function [paths, same, renumbered] = changedPaths(first, second)
            % changedPaths Return the property paths whose settings or requested values differ.
            %   SAME is false when the difference cannot be stated as paths.
            %   RENUMBERED reports an equal setting under another identity, as
            %   the first edit of a loaded document gives its settings.
            arguments (Input)
                first (1, 1) struct
                second (1, 1) struct
            end
            arguments (Output)
                paths (1, :) string
                same (1, 1) logical
                renumbered (1, 1) logical
            end
            [before, values, identities] = yamada.model.EditImpact.settingInputs(first);
            [after, others, replaced] = yamada.model.EditImpact.settingInputs(second);
            paths = strings(1, 0); renumbered = false;
            for path = unique([before after])
                if ~isequaln(values(before == path), others(after == path))
                    paths(end + 1) = path; %#ok<AGROW>
                elseif ~isequal(identities(before == path), replaced(after == path))
                    renumbered = true;
                end
            end
            % Constructor arguments that no setting represents have no path.
            same = ~isempty(paths) || isequaln(first.CreationArguments, second.CreationArguments);
        end

        function [paths, values, identities] = settingInputs(component)
            % settingInputs Return every setting and requested value of a component without its positions.
            arguments (Input)
                component (1, 1) struct
            end
            arguments (Output)
                paths (1, :) string
                values (1, :) cell
                identities (1, :) double
            end
            settings = component.Settings; entries = component.Properties;
            paths = strings(1, numel(settings) + numel(entries)); values = cell(size(paths)); identities = zeros(size(paths));
            for index = 1:numel(settings)
                location = settings(index).Location; expression = missing;
                if isfield(location, "SourceExpression"), expression = location.SourceExpression; end
                paths(index) = settings(index).Path; identities(index) = location.Id;
                values{index} = {settings(index).Value, expression, location.Method, location.Syntax, ...
                    location.IsCertain, location.IsEditable, location.IsReleaseUnavailable, location.OwnerMethod};
            end
            for index = 1:numel(entries)
                entry = entries(index); reference = "";
                % The identity of a selected tab decides which child the reference names.
                if isfield(entry.Metadata, "SubtreeReferenceId"), reference = entry.Metadata.SubtreeReferenceId; end
                paths(numel(settings) + index) = entry.Path;
                values{numel(settings) + index} = {entry.ValueKind, entry.LiteralValue, entry.SourceExpression, ...
                    entry.IsEditable, entry.Origin, reference};
            end
        end

        function result = staysLocal(registry, first, second, paths, parentFactory)
            % staysLocal Report whether changed paths reach no state outside their own component.
            arguments (Input)
                registry (1, 1) yamada.model.ComponentRegistry
                first (1, 1) struct
                second (1, 1) struct
                paths (1, :) string
                parentFactory string
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = false;
            if ~registry.contains(second.Factory), return, end
            if isempty(parentFactory), parentFactory = ""; end
            definitions = registry.getEffectiveProperties(second.Factory, parentFactory, second.CreationArguments);
            if ~isequaln(first.CreationArguments, second.CreationArguments) && ...
                    ~isequaln(definitions, registry.getEffectiveProperties(first.Factory, parentFactory, first.CreationArguments))
                return
            end
            if ~all(ismember(paths, yamada.model.PropertyStateResolver.ownerLocalPaths(definitions))), return, end
            % A setter may also write other paths, and layout policies read some paths of other components.
            affected = paths;
            for definition = reshape(definitions(ismember([definitions.Path], paths)), 1, [])
                affected = [affected reshape(definition.Application.AffectedPaths, 1, [])]; %#ok<AGROW>
                if ~isempty(second.Children) && (definition.AbsoluteGeometryImpact || definition.GridGeometryImpact == "required")
                    return
                end
            end
            result = ~any(ismember(affected, [yamada.model.GridLayoutStatePolicy.InputPropertyPaths, ...
                yamada.model.AncestorGeometryPolicy.InputPropertyPaths]));
        end

        function result = onlyMoved(first, second)
            % onlyMoved Report quickly that literal settings and requested values differ in their positions at most.
            %   False decides nothing; changedPaths then compares path by path.
            arguments (Input)
                first (1, 1) struct
                second (1, 1) struct
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = false;
            if numel(first.Settings) ~= numel(second.Settings) || numel(first.Properties) ~= numel(second.Properties) || ...
                    ~isequaln(first.CreationArguments, second.CreationArguments), return, end
            parts = cell(1, 2); records = {first, second};
            for side = 1:2
                settings = records{side}.Settings; entries = records{side}.Properties;
                for setting = settings
                    % Only expressions carry this field, and they need the path comparison.
                    if isfield(setting.Location, "SourceExpression"), return, end
                end
                if ~isempty(entries)
                    if any(string({entries.ValueKind}) ~= "literal"), return, end
                    entries = rmfield(entries, ["SourceSpan", "Metadata"]);
                end
                locations = [settings.Location];
                if ~isempty(locations)
                    locations = rmfield(locations, ["SourceSpan", "ValueSpan", "NameSpan", "PairSpan", "ScopeSpan", ...
                        "SourceSnapshotId", "StatementId", "Sequence", "InitializationScopeId", "FactoryArgumentIndex"]);
                end
                parts{side} = {{settings.Path}, {settings.Value}, locations, entries};
            end
            result = isequaln(parts{1}, parts{2});
        end

        function ids = reordered(old, new, excluded)
            % reordered Return the components whose creation or settings changed order among the surviving ones.
            %   EXCLUDED components already count as changed, so their own order needs no comparison.
            arguments (Input)
                old struct
                new struct
                excluded (1, :) string
            end
            arguments (Output)
                ids (1, :) string
            end
            ids = strings(1, 0);
            [found, origin] = ismember(yamada.model.EditImpact.column(new, "Id"), yamada.model.EditImpact.column(old, "Id"));
            members = find(found & ~ismember(yamada.model.EditImpact.column(new, "Id"), excluded));
            before = cell(1, numel(members)); after = before; owners = before;
            for index = 1:numel(members)
                [paths, first] = yamada.model.EditImpact.visits(old(origin(members(index))));
                [others, second] = yamada.model.EditImpact.visits(new(members(index)));
                if ~isequal(paths, others)
                    % Only the occurrences both sides have can change order.
                    [~, left, right] = intersect(yamada.model.EditImpact.occurrences(paths), ...
                        yamada.model.EditImpact.occurrences(others), "stable");
                    first = first(left); second = second(right);
                end
                before{index} = reshape(first, 1, []); after{index} = reshape(second, 1, []);
                owners{index} = repmat(members(index), 1, numel(first));
            end
            if isempty(members), return, end
            [~, ~, first] = unique([before{:}]); [~, ~, second] = unique([after{:}]);
            owners = [owners{:}];
            moved = unique(owners(reshape(first ~= second, 1, [])));
            if ~isempty(moved), ids = string({new(moved).Id}); end
        end

        function [paths, sequences] = visits(component)
            % visits Return when initialization writes each setting and, last and without a path, creates the component.
            arguments (Input)
                component (1, 1) struct
            end
            arguments (Output)
                paths (1, :) string
                sequences (1, :) double
            end
            settings = component.Settings; count = numel(settings);
            paths = [string({settings.Path}) ""]; sequences = zeros(1, count + 1);
            for index = 1:count, sequences(index) = settings(index).Location.Sequence; end
            if isfield(component.Metadata, "InitializationCreationSequence")
                sequences(end) = component.Metadata.InitializationCreationSequence;
            end
        end

        function labels = occurrences(paths)
            % occurrences Name each path by its count so far, which tells repeated settings of one path apart.
            arguments (Input)
                paths (1, :) string
            end
            arguments (Output)
                labels (1, :) string
            end
            labels = paths;
            for index = 1:numel(paths), labels(index) = paths(index) + "|" + nnz(paths(1:index) == paths(index)); end
        end

        function inputs = childResizeInputs(component)
            % childResizeInputs Return what yamada.validation.ModelValidator.autoResizeUnits reads of a child's parent.
            arguments (Input)
                component (1, 1) struct
            end
            arguments (Output)
                inputs (1, 1) struct
            end
            [paths, values] = yamada.model.EditImpact.settingInputs(component);
            inputs = struct("Name", component.Name, "ParentId", component.ParentId, "Factory", component.Factory, ...
                "CreationArguments", {component.CreationArguments}, "Resize", {values(paths == "AutoResizeChildren")});
        end

        function names = definedMethods(inputs)
            % definedMethods Return the methods the captured source defines.
            arguments (Input)
                inputs (1, 1) struct
            end
            arguments (Output)
                names (1, :) string
            end
            names = strings(1, 0);
            if ~isfield(inputs.Metadata, "InitializationContext"), return, end
            layout = inputs.Metadata.InitializationContext.Layout;
            if isfield(layout, "Methods") && ~isempty(layout.Methods), names = unique(string({layout.Methods.Name})); end
        end

        function ids = referringOwners(components, names, methods)
            % referringOwners Return the components with a component reference to one of NAMES or a binding to one of METHODS.
            %   yamada.validation.ModelValidator.referenceWarnings looks both
            %   up. Any expression that names such a method counts, which can
            %   only add owners to check.
            arguments (Input)
                components struct
                names (1, :) string
                methods (1, :) string
            end
            arguments (Output)
                ids (1, :) string
            end
            ids = strings(1, 0);
            if isempty(names) && isempty(methods), return, end
            for component = reshape(components, 1, [])
                for entry = reshape(component.Properties, 1, [])
                    if entry.ValueKind ~= "expression", continue, end
                    if (any(entry.Path == yamada.model.SubtreeReferencePolicy.Paths) && ...
                            any(names == yamada.source.ComponentReference.expressionName(entry.SourceExpression))) || ...
                            any(methods == yamada.source.CallbackSourceAnalyzer.bindingHandler(entry.SourceExpression))
                        ids(end + 1) = component.Id; %#ok<AGROW>
                        break
                    end
                end
            end
        end

        function ids = descendants(components, id)
            % descendants Return a component and everything below it.
            arguments (Input)
                components struct
                id (1, 1) string
            end
            arguments (Output)
                ids (1, :) string
            end
            ids = id; names = string({components.Id}); parents = string({components.ParentId});
            while true
                next = union(ids, names(ismember(parents, ids)), "stable");
                if numel(next) == numel(ids), break, end
                ids = next;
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
