classdef PropertyInsertionPlanner
    % PropertyInsertionPlanner Place new settings inside proven initialization intervals.
    %   The planner keeps existing settings fixed, preserves factory tokens, and
    %   validates owned candidate text without executing it. Opaque statements
    %   bound an interval rather than becoming an excuse to append at EOF.

    methods (Static)
        function result = needsPlan(document, component)
            % needsPlan Identify source additions owned by this planner.
            %   The planner's own selection decides, so a true result always leaves evaluate
            %   at least one setting to insert. The cheap source checks run first; only a
            %   component that still holds a pending literal consults the catalog.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = yamada.model.SourceOwnership.hasSource(component) && ...
                isscalar(document.CurrentText) && strlength(document.CurrentText) > 0;
            if ~result, return, end
            result = ~isempty(yamada.source.PropertyInsertionPlanner.pendingEntries(document, component));
        end

        function plan = plan(document, component)
            % plan Return insertions and an independently reparsed candidate component.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                plan (1, 1) struct
            end
            if ~yamada.source.PropertyInsertionPlanner.needsPlan(document, component)
                plan = yamada.source.PropertySourcePlan.combined(document, component);
                return
            end
            context = document.evaluationContext();
            scope = context.readScope(); %#ok<NASGU>
            [plan, found] = yamada.source.PropertyInsertionPlanner.sharedBatch(document, component, context);
            if found, return, end
            key = "insertion:" + component.Id;
            [data, found] = context.lookup(key);
            if found
                [plan, found] = context.configuration(key, document.getComponent(component.Id).Name);
                if found
                    plan.Edits = data.Edits;
                    plan.Placements = data.Placements;
                    return
                end
            end
            plan = yamada.source.PropertyInsertionPlanner.evaluate(document, component);
            if ~isempty(plan.Document)
                context.rememberConfiguration(key, plan.Document);
                context.remember(key, rmfield(plan, ["Document", "Component"]));
            end
        end

        function visits = settingVisits(document, component)
            % settingVisits Return when each once-run, certain property occurrence of a component executes.
            %   visits maps a path to the visit index of its only source occurrence in the
            %   constructor-reachable trace, the same trace that placement uses. A path is left out
            %   when it has several occurrences, or when its statement is conditional, repeated, not
            %   straight-line, or outside a proven initializer, so its execution order is unknown.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                visits dictionary
            end

            visits = dictionary(string([]), []);
            settings = component.Settings(string({component.Settings.Method}) ~= "generated");
            if isempty(settings) || ~yamada.model.SourceOwnership.hasSource(component), return, end

            % Read the initialization trace that the parser and placement share.
            analysis = document.sourceAnalysis();
            statements = analysis.Statements;
            initialization = analysis.initialization();
            order = initialization.Order;
            layout = analysis.Layout;
            if ~layout.Valid, return, end
            starts = arrayfun(@(statement) statement.Span.StartOffset, statements);

            % Keep only paths whose single occurrence runs once in certain straight-line code.
            paths = string({settings.Path});
            for path = unique(paths, "stable")
                owned = settings(paths == path);
                if ~isscalar(owned) || isempty(owned.SourceSpan) || ~owned.IsCertain, continue, end
                index = find(starts == owned.SourceSpan.StartOffset);
                if ~isscalar(index) || nnz(order == index) ~= 1 || ~layout.StraightLine(index), continue, end
                visit = find(order == index);
                if ~initialization.Certain(visit), continue, end
                visits(path) = visit;
            end
        end
    end

    methods (Static, Access = ?yamada.model.SourceLiteralTransaction)
        function [plan, restated] = tentative(document, component, validator)
            % tentative Place owned insertions by judging each candidate slot from its owner-local states.
            %   validator(edits, placements, restated) returns the owner's states for one candidate
            %   patch and a rejection reason, without reserving document setting identities.
            %   restated holds the dependents whose existing literals the chosen slots rewrite.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                validator (1, 1) function_handle
            end
            arguments (Output)
                plan (1, 1) struct
                restated (1, :) struct
            end
            [plan, restated] = yamada.source.PropertyInsertionPlanner.evaluate(document, component, validator);
        end
    end

    methods (Static, Access = ?yamada.source.RoundTripGenerator)
        function edits = generationEdits(document, component)
            % generationEdits Read validated insertion values without materializing public document copies.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                edits struct
            end
            context = document.evaluationContext();
            scope = context.readScope(); %#ok<NASGU>
            % Only successful placement proofs publish these value-only records.
            [plans, found] = context.lookup("insertion-batch");
            if found
                match = find(string({plans.ComponentId}) == component.Id, 1);
                if ~isempty(match)
                    edits = plans(match).Edits;
                    return
                end
            end
            [data, found] = context.lookup("insertion:" + component.Id);
            if found
                edits = data.Edits;
                return
            end
            % Unproven owners retain the public planner's search, validation and diagnostics.
            plan = yamada.source.PropertyInsertionPlanner.plan(document, component);
            edits = plan.Edits;
        end
    end

    methods (Static, Access = private)
        function [entries, definitions] = pendingEntries(document, component)
            % pendingEntries Select the pending literals that this planner inserts into source.
            %   needsPlan and evaluate share this selection. A selected entry is a generated
            %   literal without a source occurrence or subtree reference that the catalog lets
            %   this component edit under its direct parent and creation arguments.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                entries yamada.model.PropertyEntry
                definitions yamada.model.PropertyDefinition
            end
            registry = yamada.model.ComponentRegistry.current();
            definitions = yamada.model.PropertyDefinition.empty;
            % Screen by source state first; most components hold no pending literal.
            entries = component.Properties(arrayfun(@(entry) entry.Origin == "generated" && ...
                isempty(entry.SourceSpan) && entry.ValueKind == "literal" && ...
                ~isfield(entry.Metadata, "SubtreeReferenceId"), component.Properties));
            if isempty(entries), return, end
            % Keep only what the catalog lets this component edit in its parent context.
            parent = document.getComponent(component.ParentId);
            parentFactory = "";
            if ~isempty(parent), parentFactory = parent.Factory; end
            definitions = registry.getEffectiveProperties(component.Factory, parentFactory, component.CreationArguments);
            entries = entries(ismember(string({entries.Path}), string({definitions([definitions.IsEditable]).Path})));
        end

        function [plan, found] = sharedBatch(document, component, context)
            % sharedBatch Retain one private candidate while returning independently owned public plans.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                context (1, 1) yamada.model.EvaluationContext
            end
            arguments (Output)
                plan (1, 1) struct
                found (1, 1) logical
            end
            plan = struct();
            found = false;
            key = "insertion-batch";
            [plans, cached] = context.lookup(key);
            if cached
                match = find(string({plans.ComponentId}) == component.Id, 1);
                if ~isempty(match)
                    [plan, found] = context.configuration(key, document.getComponent(component.Id).Name);
                    if found
                        plan.Edits = plans(match).Edits;
                        plan.Placements = plans(match).Placements;
                        return
                    end
                end
            end
            [~, attempted] = context.lookup(key + ":attempted");
            if attempted, return, end
            context.remember(key + ":attempted", true);
            % Failed aggregation retains the established per-owner search and diagnostics.
            try
                [plans, parsed] = yamada.source.PropertyInsertionPlanner.batch(document);
            catch
                return
            end
            if isempty(parsed), return, end
            context.rememberConfiguration(key, parsed);
            context.remember(key, plans);
            match = find(string({plans.ComponentId}) == component.Id, 1);
            if isempty(match), return, end
            configured = parsed.getComponentByName(document.getComponent(component.Id).Name);
            plan = struct("Document", parsed, "Component", configured, ...
                "Edits", plans(match).Edits, "Placements", plans(match).Placements);
            found = ~isempty(configured);
        end

        function [plans, parsed] = batch(document)
            % batch Combine owned insertions and validate pending literals against one indexed candidate.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                plans struct
                parsed yamada.model.DocumentModel
            end
            plans = struct("ComponentId", {}, "Edits", {}, "Placements", {});
            parsed = yamada.model.DocumentModel.empty;
            % Callback edits retain their established proof path.
            origins = string({document.Components.Origin});
            if ~isempty(document.CallbackEdits) || ...
                    any(~ismember(origins, ["parsed", "generated"]))
                return
            end
            owners = document.Components(arrayfun(@(record) ...
                yamada.source.PropertyInsertionPlanner.needsPlan(document, record), document.Components));
            if numel(owners) < 2, return, end
            for owner = reshape(owners, 1, [])
                tentative = yamada.source.PropertyInsertionPlanner.evaluate(document, owner, function_handle.empty, true);
                plans(end + 1) = struct("ComponentId", owner.Id, ...
                    "Edits", tentative.Edits, "Placements", tentative.Placements); %#ok<AGROW>
            end
            % Emit the complete formatted output once, so the proof covers the exact text that
            % generation publishes and a later generation of the same inputs can reuse it.
            detached = document.structuralCandidate();
            detached.Metadata.ResolvingCombinedPropertySource = true;
            [source, diagnostics, edits] = yamada.source.RoundTripGenerator().generatePreparedInsertions(detached, plans);
            if strlength(source) == 0 || yamada.validation.ModelValidator.hasErrors(diagnostics), return, end
            source = document.CurrentText;
            [accepted, candidate] = yamada.source.PropertyInsertionPlanner.candidate( ...
                source, edits, document.getComponent(owners(1).Id).Name, ...
                yamada.model.PropertyEntry.empty, function_handle.empty, document);
            if ~accepted, return, end
            % Final values of other unsaved requests must survive the same intermediate-state checks.
            for original = reshape(document.Components, 1, [])
                requested = yamada.source.PropertyInsertionPlanner.batchRequests(original);
                if isempty(requested), continue, end
                configured = candidate.getComponentByName(document.getComponent(original.Id).Name);
                if isempty(configured), return, end
                states = candidate.getEffectivePropertyStates(configured.Id);
                for entry = reshape(requested, 1, [])
                    match = find(arrayfun(@(state) state.Definition.Path == entry.Path, states), 1);
                    if isempty(match) || ~yamada.model.PropertyStateResolver.matchesRequested( ...
                            states(match).Resolution, entry.LiteralValue)
                        return
                    end
                end
            end
            parsed = candidate;
            % This proof covers every emitted statement, rather than a partial owner view.
            context = document.evaluationContext();
            context.rememberConfiguration("combined", parsed);
            % Keep the edits with the text: callers bind the published source through them.
            context.remember("complete-insertion-source", struct("Text", candidate.CurrentText, "Edits", edits));
        end

        function entries = batchRequests(component)
            % batchRequests Include new literals and changed source-owned values in the shared proof.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                entries yamada.model.PropertyEntry
            end
            entries = yamada.model.PropertyEntry.empty;
            for entry = reshape(component.Properties, 1, [])
                if entry.ValueKind ~= "literal" || isfield(entry.Metadata, "SubtreeReferenceId"), continue, end
                if isempty(entry.SourceSpan)
                    entries(end + 1) = entry; %#ok<AGROW>
                elseif isfield(entry.Metadata, "SourceSettingId")
                    settings = component.getSettings(entry.Path);
                    original = settings(string({settings.Id}) == string(entry.Metadata.SourceSettingId));
                    if ~isempty(original) && ~isequaln(original(end).LiteralValue, entry.LiteralValue)
                        entries(end + 1) = entry; %#ok<AGROW>
                    end
                end
            end
        end

        function [plan, restatedAll] = evaluate(document, component, validator, deferValidation)
            % evaluate Prepare owned syntax and judge each candidate slot from a reparsed or an owner-local candidate.
            %   Without validator, every candidate is reparsed; with it, the validator supplies
            %   owner-local states. Both judge the states by the same rules. deferValidation
            %   accepts each first slot unjudged, for the shared batch that proves every owner's
            %   insertions in one complete candidate.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                validator function_handle = function_handle.empty
                deferValidation (1, 1) logical = false
            end
            arguments (Output)
                plan (1, 1) struct
                restatedAll (1, :) struct
            end
            restatedAll = struct("Path", {}, "Value", {}, "SettingId", {});
            plan = struct("Edits", struct("Start", {}, "End", {}, "Text", {}), ...
                "Placements", struct("Path", {}, "Method", {}, "Offset", {}, "OwnerMethod", {}, "Form", {}), ...
                "Document", yamada.model.DocumentModel.empty, "Component", yamada.model.ComponentRecord.empty);
            % needsPlan admits an owner by the same selection, so an empty selection is a caller error.
            [entries, definitions] = yamada.source.PropertyInsertionPlanner.pendingEntries(document, component);
            if isempty(entries)
                error("yamada:PropertyInsertionPlanner:NoPendingSettings", ...
                    "The component has no pending setting that this planner inserts.");
            end
            source = document.CurrentText;
            if isfield(document.Metadata, "SourceSnapshotText") && document.Metadata.SourceSnapshotText ~= source
                error("yamada:PropertyInsertionPlanner:UnsafePlacement", "The source baseline changed without reparsing.");
            end
            if ~component.IsEditable || isempty(component.SourceSpans.Creation)
                error("yamada:PropertyInsertionPlanner:UnsafePlacement", "New settings require a proven component creation.");
            end
            entries = yamada.model.PropertyApplicationPlanner.order(entries, definitions);
            sourceSettings = component.Settings(string({component.Settings.Method}) ~= "generated");
            % Only a call value that owns no token, or whose target is only inferred, is superseded by a later setting.
            for setting = sourceSettings(ismember(string({sourceSettings.Path}), string({entries.Path})))
                if setting.Method ~= "functionCall" || (~isempty(setting.ValueSpan) && setting.Syntax ~= "implicitCall")
                    error("yamada:PropertyInsertionPlanner:UnsafePlacement", "A new setting would duplicate an existing source occurrence.");
                end
            end

            % Acquire the same constructor-reachable trace used by the parser.
            analysis = document.sourceAnalysis();
            statements = analysis.Statements;
            creation = find(arrayfun(@(statement) statement.Span.StartOffset == ...
                component.SourceSpans.Creation.StartOffset, statements));
            if ~isscalar(creation)
                error("yamada:PropertyInsertionPlanner:UnsafePlacement", "The factory statement is not uniquely owned.");
            end
            initialization = analysis.initialization();
            order = initialization.Order;
            certain = initialization.Certain;
            layout = analysis.Layout;
            returns = initialization.Returns;
            created = find(order == creation);
            assert(layout.Valid, "yamada:ClassSourceLayout:Unresolved", "Loaded and edited source keeps a known block structure.");
            if ~isscalar(created) || ~certain(created)
                error("yamada:PropertyInsertionPlanner:UnsafePlacement", "The factory is conditional, repeated, or outside a proven initializer.");
            end
            [selectionSettings, selectionCreations] = yamada.model.ButtonSelectionPolicy.insertionSurface(component, document);
            [anchors, boundary] = yamada.source.PropertyInsertionPlanner.anchors(statements, order, certain, returns, layout, created, ...
                [sourceSettings selectionSettings], selectionCreations, analysis.Facts);
            paths = string({definitions.Path});
            if any(~ismember(string({entries.Path}), paths))
                error("yamada:PropertyInsertionPlanner:UnsafePlacement", "A new property is not supported in this parent context.");
            end
            reaches = yamada.source.PropertyInsertionPlanner.dependencies(definitions);
            base = yamada.source.PropertyInsertionPlanner.replacements(document);
            constructor = sourceSettings(string({sourceSettings.Method}) == "nameValue");
            nvOnly = ~isempty(constructor) && numel(constructor) == numel(sourceSettings) && ...
                all([constructor.IsCertain]) && isscalar(unique(string({constructor.Syntax}))) && ...
                ~any(string({constructor.Path}) == "CreateFcn");
            nv = false(1, numel(entries));
            % A reviewed axes call form precedes constructor arguments and assignments.
            forms = cell(1, numel(entries));
            methodNames = string({layout.Methods.Name});
            pending = struct("Path", {}, "Value", {});
            for index = 1:numel(entries)
                pending(end + 1) = struct("Path", entries(index).Path, "Value", {entries(index).LiteralValue}); %#ok<AGROW>
            end
            for index = 1:numel(entries)
                form = yamada.source.AxesSettingPlacement.callForm(component.Factory, entries(index).Path, ...
                    entries(index).LiteralValue, pending([1:index - 1, index + 1:end]));
                if ~isempty(form) && any(methodNames == string(form.name)), form = struct([]); end
                forms{index} = form;
            end
            % A call that also writes pending values, such as xlim(ax,"padded") for XLimMode,
            % takes the place of the first of them so that those values need no own statement.
            for index = 1:numel(entries)
                if isempty(forms{index}), continue, end
                [written, ~, owned] = yamada.catalog.AxesSettingFunctionCatalog.effects(forms{index}, entries(index).LiteralValue);
                first = find(ismember(string({entries.Path}), written(~owned)), 1);
                if isempty(first) || first > index, continue, end
                moved = [1:first - 1, index, first:index - 1, index + 1:numel(entries)];
                entries = entries(moved);
                forms = forms(moved);
            end
            for index = 1:numel(entries)
                definition = definitions(paths == entries(index).Path);
                superseded = any(string({sourceSettings.Path}) == entries(index).Path);
                nv(index) = nvOnly && ~isempty(definition) && definition.IsEditable && ...
                    definition.AuditDisposition == "editable" && ...
                    ~contains(entries(index).Path, ".") && isempty(forms{index}) && ~superseded;
            end
            for index = 1:numel(entries)
                dependencies = reaches(:, paths == entries(index).Path);
                for earlier = 1:index - 1
                    if dependencies(paths == entries(earlier).Path) && ~nv(earlier), nv(index) = false; end
                end
            end
            name = document.getComponent(component.Id).Name;
            requested = yamada.model.PropertyEntry.empty;
            implied = struct("Path", {}, "Value", {});
            for index = 1:numel(entries)
                entry = entries(index);
                requested(end + 1) = entry; %#ok<AGROW>
                % A value already implied by an earlier inserted call needs no statement of its own.
                if any(arrayfun(@(item) item.Path == entry.Path && ...
                        yamada.source.PropertyInsertionPlanner.sameValue(item.Value, entry.LiteralValue), implied))
                    continue
                end
                accepted = false;
                failure = "No safe interval is available before an initialization boundary.";
                prerequisites = paths(reaches(:, paths == entry.Path));
                protectors = yamada.source.PropertyInsertionPlanner.protectedWidths( ...
                    component, definitions, entry.Path);
                for placement = plan.Placements
                    if any(prerequisites == placement.Path) && placement.Method ~= "nameValue", nv(index) = false; end
                end
                % Try a reviewed call, then constructor arguments, then an assignment.
                attempts = strings(1, 0);
                if ~isempty(forms{index}), attempts = "functionCall"; end
                if nv(index), attempts(end + 1) = "nameValue"; end
                attempts(end + 1) = "assignment"; %#ok<AGROW>
                % A position alias has one place, right after the alias that decides the rectangle.
                alias = yamada.source.PositionAliasPlacement.plan(document, component, definitions, entry.Path);
                follows = alias.Action == "add";
                if follows, attempts = attempts(1); end
                for kind = attempts
                    % Prefer the existing constructor style only for verified arguments.
                    if kind == "nameValue"
                        lower = 0;
                        prerequisites = paths(reaches(:, paths == entry.Path));
                        for argument = 1:numel(constructor)
                            if any(prerequisites == constructor(argument).Path) || ...
                                    any([protectors.Id] == constructor(argument).Id), lower = argument; end
                        end
                        % Prefer slots before existing constructor dependents, then the later slots.
                        dependents = paths(reaches(paths == entry.Path, :));
                        upper = numel(constructor);
                        for argument = numel(constructor):-1:1
                            if any(dependents == constructor(argument).Path), upper = argument - 1; end
                        end
                        upper = max(upper, lower);
                        slots = [lower:upper, upper + 1:numel(constructor)];
                        if follows, slots = slots(slots == find([constructor.Id] == alias.Decider.Id, 1)); end
                        for slot = slots
                            before = yamada.model.PropertySetting.empty;
                            if slot < numel(constructor), before = constructor(slot + 1); end
                            edit = yamada.source.FactoryCallEditor.insert(source, statements(creation), entry, constructor(1), before);
                            earlier = plan.Placements(ismember(string({plan.Placements.Path}), prerequisites));
                            if any([earlier.Offset] > edit.End), continue, end
                            placement = struct("Path", entry.Path, "Method", "nameValue", ...
                                "Offset", edit.End, "OwnerMethod", layout.Owner(creation), "Form", "");
                            [accepted, candidate, found, failure] = yamada.source.PropertyInsertionPlanner.candidate( ...
                                source, [base plan.Edits edit], name, requested, validator, document, ...
                                [plan.Placements placement], restatedAll, deferValidation);
                            if accepted
                                plan.Edits(end + 1) = edit;
                                plan.Placements(end + 1) = placement;
                                plan.Document = candidate;
                                plan.Component = found;
                                break
                            end
                        end
                        if accepted, break, end
                        continue
                    end

                    % Dependencies set the earliest visit; native-valid later slots remain candidates.
                    prerequisites = paths(reaches(:, paths == entry.Path));
                    lower = created;
                    % A call also writes its implied values, so it follows every setting they supersede.
                    written = entry.Path;
                    if kind == "functionCall"
                        [written, ~] = yamada.catalog.AxesSettingFunctionCatalog.effects(forms{index}, entry.LiteralValue);
                        prerequisites = unique([prerequisites, paths(any(reaches(:, ismember(paths, written)), 2))]);
                    end
                    for setting = sourceSettings
                        % A superseded implied value is written after the call that implies it.
                        if any(prerequisites == setting.Path) || any(written == setting.Path) || any([protectors.Id] == setting.Id)
                            visits = find(arrayfun(@(statement) statement.Span.StartOffset, statements(order)) == ...
                                setting.SourceSpan.StartOffset);
                            if ~isempty(visits), lower = max(lower, max(visits)); end
                        end
                    end
                    for placement = plan.Placements
                        if any(prerequisites == placement.Path) && placement.Method ~= "nameValue"
                            match = find([anchors.Offset] == placement.Offset, 1);
                            if ~isempty(match), lower = max(lower, anchors(match).Visit); end
                        end
                    end
                    upper = boundary(find(boundary > lower, 1));
                    if isempty(upper), upper = inf; end
                    % Prefer slots before existing dependents; later valid slots remain fallbacks.
                    dependents = paths(reaches(paths == entry.Path, :));
                    preferred = inf;
                    for setting = sourceSettings
                        if any(dependents == setting.Path)
                            visits = find(arrayfun(@(statement) statement.Span.StartOffset, statements(order)) == ...
                                setting.SourceSpan.StartOffset);
                            if ~isempty(visits), preferred = min(preferred, min(visits)); end
                        end
                    end
                    early = [anchors.Visit] < preferred;
                    slots = [anchors(early) anchors(~early)];
                    if follows
                        slots = yamada.source.PositionAliasPlacement.anchorAfter(analysis, component, alias.Decider);
                        upper = inf;
                    end
                    for anchor = slots
                        if anchor.Visit < lower || anchor.Visit >= upper, continue, end
                        if kind == "functionCall"
                            text = yamada.source.PropertyInsertionPlanner.call(document, name, entry, anchor, forms{index});
                        else
                            text = yamada.source.PropertyInsertionPlanner.assignment(source, document, name, entry, anchor);
                        end
                        edit = struct("Start", anchor.Offset + 1, "End", anchor.Offset, "Text", text);
                        formId = "";
                        if kind == "functionCall", formId = string(forms{index}.id); end
                        placement = struct("Path", entry.Path, "Method", kind, ...
                            "Offset", anchor.Offset, "OwnerMethod", anchor.OwnerMethod, "Form", formId);
                        placements = [plan.Placements placement];
                        [accepted, candidate, found, failure, states] = yamada.source.PropertyInsertionPlanner.candidate( ...
                            source, [base plan.Edits edit], name, requested, validator, document, placements, restatedAll, deferValidation);
                        % A later slot must restate existing dependents whose final values it changes,
                        % and the restated candidate is judged again with those values requested.
                        if accepted && ~deferValidation && anchor.Visit >= preferred
                            [rewrites, restated, rewritable] = yamada.source.PropertyInsertionPlanner.dependentRewrites( ...
                                component, states, sourceSettings, dependents);
                            if ~rewritable
                                accepted = false;
                                failure = "An existing dependent setting would change without an owned literal to restate it.";
                                continue
                            end
                            if ~isempty(rewrites)
                                entries = arrayfun(@(item) yamada.model.PropertyEntry(item.Path, item.Value), restated);
                                [accepted, candidate, found, failure] = yamada.source.PropertyInsertionPlanner.candidate( ...
                                    source, [base plan.Edits edit rewrites], name, [requested entries], validator, ...
                                    document, placements, [restatedAll restated]);
                                if ~accepted, continue, end
                                edit = [edit rewrites]; %#ok<AGROW>
                                restatedAll = [restatedAll restated]; %#ok<AGROW>
                            end
                        end
                        if accepted
                            plan.Edits = [plan.Edits edit];
                            if kind == "functionCall"
                                [effectPaths, effectValues, owned] = yamada.catalog.AxesSettingFunctionCatalog.effects( ...
                                    forms{index}, entry.LiteralValue);
                                implied = [implied struct("Path", num2cell(effectPaths(~owned)), "Value", effectValues(~owned))]; %#ok<AGROW>
                            end
                            plan.Placements(end + 1) = placement;
                            plan.Document = candidate;
                            plan.Component = found;
                            break
                        end
                    end
                    if accepted, break, end
                end
                if ~accepted
                    error("yamada:PropertyInsertionPlanner:UnsafePlacement", ...
                        "Cannot add %s without moving existing settings or crossing an initialization boundary: %s", entry.Path, failure);
                end
            end
            plan.Edits = yamada.source.CallbackSourceEdits.combineInsertions(plan.Edits);
        end
    end

    methods (Static, Access = private)
        function reaches = dependencies(definitions)
            % dependencies Project transitive canonical prerequisites independently of Inspector order.
            arguments (Input)
                definitions yamada.model.PropertyDefinition
            end
            arguments (Output)
                reaches logical
            end
            reaches = yamada.model.PropertyApplicationPolicy.prerequisiteClosure(definitions);
        end

        function [edits, restated, rewritable] = dependentRewrites(component, states, sourceSettings, dependents)
            % dependentRewrites Replace diverged dependent literals with their candidate final values.
            %   states are the candidate owner's resolved states, from a reparsed candidate or an
            %   owner-local projection, so both paths restate dependents by this one rule.
            %   A dependent that component already replaces in this edit keeps that one replacement.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                states yamada.model.PropertyState
                sourceSettings yamada.model.PropertySetting
                dependents (1, :) string
            end
            arguments (Output)
                edits struct
                restated (1, :) struct
                rewritable (1, 1) logical
            end
            edits = struct("Start", {}, "End", {}, "Text", {});
            restated = struct("Path", {}, "Value", {}, "SettingId", {});
            rewritable = true;
            if isempty(dependents), return, end
            statePaths = string({states.Path});

            % Only the final source occurrence of each dependent determines its stored input.
            for path = dependents
                settings = sourceSettings(string({sourceSettings.Path}) == path);
                if isempty(settings), continue, end
                setting = settings(end);
                state = states(statePaths == path);
                if ~isscalar(state) || ~state.IsKnown, continue, end
                if setting.ValueKind == "literal"
                    [value, replaced] = yamada.source.PropertyInsertionPlanner.currentLiteral(component, setting);
                    if yamada.model.PropertyStateResolver.matchesRequested(state, value), continue, end
                    % The replacement is part of the request, so a different final value rejects this slot.
                    if replaced, rewritable = false; return, end
                end
                span = setting.ValueSpan;
                if setting.ValueKind ~= "literal" || ~setting.IsEditable || ~setting.IsCertain || ...
                        setting.Method == "functionCall" || isempty(span)
                    rewritable = false;
                    return
                end
                value = state.EffectiveValue;
                edits(end + 1) = struct("Start", span.StartOffset, "End", span.EndOffset, ...
                    "Text", omal.LiteralEncoder.encode(value)); %#ok<AGROW>
                restated(end + 1) = struct("Path", path, "Value", {value}, "SettingId", setting.Id); %#ok<AGROW>
            end
        end

        function [value, replaced] = currentLiteral(component, setting)
            % currentLiteral Read a source setting's literal, or the value that component replaces it with.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                setting (1, 1) yamada.model.PropertySetting
            end
            arguments (Output)
                value
                replaced (1, 1) logical
            end
            value = setting.LiteralValue;
            replaced = false;
            entry = component.getProperty(setting.Path);
            if ~isempty(entry) && entry.ValueKind == "literal" && isfield(entry.Metadata, "SourceSettingId") && ...
                    string(entry.Metadata.SourceSettingId) == string(setting.Id)
                value = entry.LiteralValue;
                replaced = ~isequaln(value, setting.LiteralValue);
            end
        end

        function settings = protectedWidths(component, definitions, path)
            % protectedWidths Retain existing manual hold points before newly inserted upstream width writes.
            %   The holds are the Modes that the setManualMode relations of every receiver reached
            %   from path through copyIfAutomatic relations name, because writing such a receiver
            %   to restate its value would select that manual Mode.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                definitions yamada.model.PropertyDefinition
                path (1, 1) string
            end
            arguments (Output)
                settings yamada.model.PropertySetting
            end
            settings = yamada.model.PropertySetting.empty;
            paths = string({definitions.Path});
            [sources, receivers] = yamada.model.PropertyApplicationPolicy.copyRelations(definitions);
            % Pairs are ordered sources first, so one pass reaches every downstream receiver.
            reached = path;
            modes = strings(1, 0);
            for index = 1:numel(sources)
                if ~any(reached == sources(index)), continue, end
                reached(end + 1) = receivers(index); %#ok<AGROW>
                modes = [modes definitions(paths == receivers(index)).Application.effectTargets("setManualMode")]; %#ok<AGROW>
            end
            for setting = component.Settings
                if ~any(modes == setting.Path) || setting.Method == "generated" || ...
                        ~setting.IsCertain || setting.ValueKind ~= "literal", continue, end
                value = yamada.source.PropertyInsertionPlanner.currentLiteral(component, setting);
                if ((ischar(value) && isrow(value)) || (isstring(value) && isscalar(value))) && string(value) == "manual"
                    settings(end + 1) = setting; %#ok<AGROW>
                end
            end
        end

        function [anchors, boundary] = anchors(statements, order, certain, returns, layout, created, settings, selectionCreations, facts)
            % anchors Retain opaque boundaries while collecting certain component-owned insertion slots.
            arguments (Input)
                statements omal.SourceStatement
                order double
                certain logical
                returns double
                layout (1, 1) struct
                created (1, 1) double
                settings yamada.model.PropertySetting
                selectionCreations double
                facts (1, 1) struct
            end
            arguments (Output)
                anchors (1, :) struct
                boundary (1, :) double
            end
            anchors = struct("Offset", {}, "Visit", {}, "OwnerMethod", {}, "Indent", {}, "Owned", {});
            boundary = zeros(1, 0);
            for visit = created:numel(order)
                index = order(visit);
                statement = statements(index);
                structural = facts.Structural(index);
                call = returns(visit) > visit;
                owned = settings(arrayfun(@(setting) ~isempty(setting.SourceSpan) && ...
                    setting.SourceSpan.StartOffset == statement.Span.StartOffset, settings));
                simpleReference = arrayfun(@(item) item.Path == "SelectedObject" && ...
                    strlength(yamada.source.ComponentReference.expressionName(item.SourceExpression)) > 0, owned);
                write = ~isempty(owned) && all([owned.IsCertain]) && ...
                    all(string({owned.ValueKind}) == "literal" | simpleReference);
                write = write || any(selectionCreations == statement.Span.StartOffset);
                if visit > created && ~structural && ~call && ~write
                    safe = facts.SafeLocal(index);
                    if ~safe
                        boundary(end + 1) = visit; %#ok<AGROW>
                        continue
                    end
                end
                if ~structural && certain(visit) && nnz(order == index) == 1 && layout.StraightLine(index)
                    offset = facts.AnchorOffset(index);
                    indent = facts.Indent(index);
                    anchors(end + 1) = struct("Offset", offset, "Visit", returns(visit), ...
                        "OwnerMethod", layout.Owner(index), "Indent", indent, ...
                        "Owned", visit == created || ~isempty(owned)); %#ok<AGROW>
                end
            end
            % Prefer the end of this component's settings before trying other proven slots.
            preferred = anchors([anchors.Owned]);
            [~, sorted] = sort([preferred.Visit], "descend");
            anchors = [preferred(sorted) anchors(~[anchors.Owned])];
        end

        function result = sameValue(left, right)
            % sameValue Compare literal values, treating character vectors and strings alike.
            arguments (Input)
                left
                right
            end
            arguments (Output)
                result (1, 1) logical
            end
            textual = @(value) ischar(value) || (isstring(value) && isscalar(value));
            if textual(left) && textual(right)
                result = string(left) == string(right);
            else
                result = isequaln(left, right);
            end
        end

        function text = call(document, name, entry, anchor, form)
            % call Emit one reviewed axes setting call after a source-preserving trailing-trivia anchor.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                name (1, 1) string
                entry (1, 1) yamada.model.PropertyEntry
                anchor (1, 1) struct
                form (1, 1) struct
            end
            arguments (Output)
                text (1, 1) string
            end
            ending = string(newline);
            if document.LineEnding == "CRLF", ending = string(sprintf("\r\n")); end
            [prefix, suffix] = yamada.source.AxesSettingPlacement.callText(form, "app." + name);
            text = ending + anchor.Indent + prefix + omal.LiteralEncoder.encode(entry.LiteralValue) + suffix + ";";
        end

        function text = assignment(~, document, name, entry, anchor)
            % assignment Emit one literal statement after a source-preserving trailing-trivia anchor.
            arguments (Input)
                ~
                document (1, 1) yamada.model.DocumentModel
                name (1, 1) string
                entry (1, 1) yamada.model.PropertyEntry
                anchor (1, 1) struct
            end
            arguments (Output)
                text (1, 1) string
            end
            ending = string(newline);
            if document.LineEnding == "CRLF", ending = string(sprintf("\r\n")); end
            text = ending + anchor.Indent + "app." + name + "." + entry.Path + " = " + ...
                omal.LiteralEncoder.encode(entry.LiteralValue) + ";";
        end

        function edits = replacements(document)
            % replacements Overlay existing value-token requests without touching unrelated source.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                edits struct
            end
            edits = struct("Start", {}, "End", {}, "Text", {});
            for component = document.Components
                for entry = component.Properties
                    if entry.ValueKind ~= "literal" || ~isfield(entry.Metadata, "SourceSettingId"), continue, end
                    settings = component.getSettings(entry.Path);
                    original = settings(string({settings.Id}) == string(entry.Metadata.SourceSettingId));
                    if isempty(original) || isequaln(original(end).LiteralValue, entry.LiteralValue), continue, end
                    span = original(end).ValueSpan;
                    if ~isempty(span)
                        edits(end + 1) = struct("Start", span.StartOffset, "End", span.EndOffset, ...
                            "Text", omal.LiteralEncoder.encode(entry.LiteralValue)); %#ok<AGROW>
                    end
                end
            end
            if ~isempty(edits)
                [~, uniqueEdits] = unique([[edits.Start]' [edits.End]'], 'rows', 'stable');
                edits = edits(uniqueEdits);
            end
        end

        function [accepted, document, component, reason, states] = candidate(source, edits, name, requested, validator, baseline, placements, restated, deferValidation)
            % candidate Project owned edits and judge the candidate owner's requested final states.
            %   Without validator the candidate is reparsed from its text; with it, the validator
            %   projects the owner's settings locally. Both are judged by unmetRequest.
            arguments (Input)
                source (1, 1) string
                edits struct
                name (1, 1) string
                requested yamada.model.PropertyEntry
                validator function_handle
                baseline yamada.model.DocumentModel = yamada.model.DocumentModel.empty
                placements struct = struct("Path", {}, "Method", {}, "Offset", {}, "OwnerMethod", {}, "Form", {})
                restated (1, :) struct = struct("Path", {}, "Value", {}, "SettingId", {})
                deferValidation (1, 1) logical = false
            end
            arguments (Output)
                accepted (1, 1) logical
                document yamada.model.DocumentModel
                component yamada.model.ComponentRecord
                reason (1, 1) string
                states yamada.model.PropertyState
            end
            accepted = false;
            document = yamada.model.DocumentModel.empty;
            component = yamada.model.ComponentRecord.empty;
            states = yamada.model.PropertyState.empty;
            reason = "";
            % A deferred first slot is accepted here and proven later with the whole batch.
            if deferValidation, accepted = true; return, end
            % An owner-local candidate is projected by the transaction that owns the patch.
            if ~isempty(validator)
                [states, reason] = validator(edits, placements, restated);
                if strlength(reason) > 0, return, end
                reason = yamada.source.PropertyInsertionPlanner.unmetRequest(states, requested);
                accepted = strlength(reason) == 0;
                return
            end
            reason = "";
            edits = yamada.source.CallbackSourceEdits.combineInsertions(edits);
            [~, order] = sort([edits.Start], 'descend');
            for index = order
                edit = edits(index);
                source = extractBefore(source, edit.Start) + edit.Text + extractAfter(source, edit.End);
            end
            assert(~isempty(baseline), "yamada:PropertyInsertionPlanner:MissingBaseline", "Editor candidates require loaded source ownership.");
            try
                [document, ~] = baseline.editedSourceCandidate(source, edits);
            catch exception
                reason = string(exception.message); return
            end
            diagnostics = document.Diagnostics;
            reason = strjoin(string({diagnostics(string({diagnostics.Severity}) == "error").Message}), newline);
            if yamada.validation.ModelValidator.hasErrors(diagnostics), return, end
            component = document.getComponentByName(name);
            if isempty(component), reason = "The original component was not retained."; return, end
            resolved = document.getEffectivePropertyStates(component.Id);
            states = yamada.model.PropertyState.empty;
            for item = resolved, states(end + 1) = item.Resolution; end %#ok<AGROW>
            reason = yamada.source.PropertyInsertionPlanner.unmetRequest(states, requested);
            accepted = strlength(reason) == 0;
        end

        function reason = unmetRequest(states, requested)
            % unmetRequest Name the first requested value that a candidate owner's states do not retain.
            arguments (Input)
                states yamada.model.PropertyState
                requested yamada.model.PropertyEntry
            end
            arguments (Output)
                reason (1, 1) string
            end
            reason = "";
            paths = string({states.Path});
            for entry = requested
                match = find(paths == entry.Path, 1);
                if isempty(match) || ~yamada.model.PropertyStateResolver.matchesRequested(states(match), entry.LiteralValue)
                    reason = "The requested " + entry.Path + " does not survive initialization.";
                    return
                end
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
