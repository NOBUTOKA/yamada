classdef SubtreeReparentSourceEdits
    % SubtreeReparentSourceEdits Relocate proven initialization statements for moved subtrees.
    %   Existing callback methods remain untouched. Only direct createComponents
    %   statements with known ownership can be relocated.

    methods (Static)
        function [edits, movedIds, candidate, children] = build(document)
            % build Generate subtree relocation edits against the original source snapshot.
            %   The first method that safely meets the request is used. A root
            %   whose new parent is already initialized, or can be initialized
            %   just before it, keeps its statements in place. Otherwise only the
            %   components created before the new parent is ready move after it,
            %   or else the whole subtree moves after the owned initialization.
            %   Every method also carries the request's repairs of the old
            %   parent's selection of the root, planned on the same source.
            %   MOVEDIDS lists the components whose statements the edits own,
            %   and CHILDREN gives the destination parent's children in the
            %   order the edited source creates them.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                edits struct
                movedIds string
                candidate yamada.model.DocumentModel
                children string
            end

            context = document.evaluationContext();
            key = "relocation";
            [data, found] = context.lookup(key);
            if found
                [configuration, found] = context.configuration(key, ...
                    document.getComponent(document.RootComponentId).Name);
                if found
                    edits = data.Edits;
                    movedIds = data.MovedIds;
                    children = data.Children;
                    candidate = configuration.Document;
                    return
                end
            end
            edits = struct("Start", {}, "End", {}, "Text", {});
            movedIds = strings(1, 0);
            children = strings(1, 0);
            candidate = yamada.model.DocumentModel.empty;
            originals = struct([]);
            requests = 0;
            repairs = struct("Start", {}, "End", {}, "Text", {});
            repaired = strings(1, 0);
            for index = 1:numel(document.PendingEdits)
                pending = document.PendingEdits{index};
                if ~isstruct(pending) || ~isfield(pending, "Kind") || pending.Kind ~= "reparent-subtree", continue, end
                requests = requests + 1;
                if ~isempty(pending.ReferenceEdits)
                    repairs = [repairs pending.ReferenceEdits]; %#ok<AGROW>
                    repaired(end + 1) = pending.OriginalRecords(1).ParentId; %#ok<AGROW>
                end
                for record = pending.OriginalRecords
                    if ~yamada.model.SourceOwnership.hasSource(record) || isempty(document.getComponent(record.Id)), continue, end
                    if ~any(movedIds == record.Id)
                        movedIds(end + 1) = record.Id; %#ok<AGROW>
                        if isempty(originals), originals = record; else, originals(end + 1) = record; end %#ok<AGROW>
                    end
                end
            end
            if isempty(movedIds), return, end
            source = document.CurrentText;
            analysis = document.sourceAnalysis();
            statements = analysis.Statements;
            [direct, methodSpan] = analysis.directInitializationScope();
            % Relocation starts from a published document, whose records all own their creation
            % statements and which holds no pending callback edit, so only owned text moves.
            if ~all(arrayfun(@yamada.model.SourceOwnership.hasSource, document.Components))
                error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "Relocation requires every component to own its creation statement.");
            end
            initialization = analysis.initialization();
            order = initialization.Order;
            certain = initialization.Certain;
            spans = omal.SourceSpan.empty;
            spanOwners = strings(1, 0);
            names = strings(1, 0);
            for record = originals
                own = record.SourceSpans.Creation;
                for property = record.Properties
                    if ~isempty(property.SourceSpan), own = [own property.SourceSpan]; end %#ok<AGROW>
                end
                for setting = record.Settings
                    if ~isempty(setting.Location.SourceSpan), own = [own setting.Location.SourceSpan]; end %#ok<AGROW>
                end
                [~, uniqueSpans] = unique([[own.StartOffset]' [own.EndOffset]'], 'rows', 'stable');
                own = own(uniqueSpans);
                for span = own
                    matches = analysis.statementIndices(span);
                    visits = find(ismember(order, matches));
                    if numel(matches) ~= 1 || ~direct(matches) || ...
                            ~isscalar(visits) || ~certain(visits)
                        error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "Initialization ownership is not a unique direct createComponents statement.");
                    end
                end
                for span = own
                    spans(end + 1) = yamada.source.SubtreeReparentSourceEdits.withTrailingComment(source, span); %#ok<AGROW>
                    spanOwners(end + 1) = record.Id; %#ok<AGROW>
                end
                creationIndex = analysis.statementIndices(record.SourceSpans.Creation);
                name = "";
                if isscalar(creationIndex)
                    name = yamada.source.ComponentReference.creationTargetText(statements(creationIndex).Text);
                end
                if strlength(name) == 0, error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "Creation identity is unknown."); end
                names(end + 1) = name; %#ok<AGROW>
            end
            [~, uniqueSpans] = unique([[spans.StartOffset]' [spans.EndOffset]'], 'rows', 'stable');
            spans = spans(uniqueSpans);
            spanOwners = spanOwners(uniqueSpans);
            destination = document.getComponent(document.getComponent(originals(1).Id).ParentId);
            if isempty(destination)
                error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "Destination parent no longer exists.");
            end

            % A repair either removes a selection of the old parent or names another child in it, so
            % its statement no longer names the root and does not constrain where the root goes.
            removals = repairs(string({repairs.Text}) == "");
            retargets = repairs(string({repairs.Text}) ~= "");
            firsts = arrayfun(@(statement) statement.Span.StartOffset, statements);
            repairedStatements = arrayfun(@(edit) find(firsts <= edit.Start, 1, "last"), repairs);

            % Keep every statement in place when the new parent is already initialized.
            if requests == 1
                [inPlace, order, owners] = yamada.source.SubtreeReparentSourceEdits.inPlaceEdits( ...
                    document, analysis, originals(1), removals);
                if ~isempty(order)
                    inPlace = [inPlace retargets];
                    owners = [owners repaired];
                    placed = yamada.source.SubtreeReparentSourceEdits.relocatedCandidate(document, inPlace, owners);
                    % A later setting outside the alias rule could override a value written in place.
                    if yamada.source.SubtreeReparentSourceEdits.keepsPlacement(placed, document.getComponent(originals(1).Id))
                        edits = inPlace;
                        movedIds = owners;
                        children = order;
                        candidate = placed;
                        context.rememberConfiguration(key, candidate);
                        context.remember(key, struct("Edits", edits, "MovedIds", movedIds, "Children", children));
                        return
                    end
                end
            end

            % Move only the components created before the new parent is ready, right after it.
            anchor = 0;
            if requests == 1
                [anchor, keep, children] = yamada.source.SubtreeReparentSourceEdits.partialScope( ...
                    document, analysis, originals, repairedStatements);
                if anchor > 0
                    kept = ismember(string({originals.Id}), keep);
                    originals = originals(kept);
                    names = names(kept);
                    movedIds = movedIds(ismember(movedIds, keep));
                    spans = spans(ismember(spanOwners, keep));
                end
            end

            % Otherwise insert after owned initialization, with all destination parents already created.
            if anchor == 0
                rootName = document.getComponent(document.RootComponentId).Name;
                ownedIndices = zeros(1, 0);
                for statementIndex = find(direct)
                    statement = statements(statementIndex);
                    [created, ~, ~, separator] = yamada.source.ComponentReference.creationTargetText(statement.Text);
                    factoryCall = strlength(created) > 0 && ...
                        ~isempty(regexp(extractAfter(statement.Text, separator), '^\s*\w+\s*\(', 'once'));
                    if factoryCall || strlength(yamada.source.ComponentReference.propertyTargetText(statement.Text)) > 0
                        ownedIndices(end + 1) = statementIndex; %#ok<AGROW>
                    end
                end
                if ~isempty(ownedIndices)
                    [component, path] = yamada.source.ComponentReference.propertyTargetText(statements(ownedIndices(end)).Text);
                    if component == rootName && path == "Visible", ownedIndices(end) = []; end
                end
                if ~isempty(ownedIndices), anchor = max(arrayfun(@(item) item.Span.EndOffset, statements(ownedIndices))); end
                if anchor == 0, error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "Initialization insertion anchor is unavailable."); end
                anchor = yamada.source.SubtreeReparentSourceEdits.withTrailingComment(source, omal.SourceSpan(anchor, anchor)).EndOffset;
                % The moved block follows every existing child, so the root stays last.
                children = destination.Children;
            end
            % Only known static references constrain the order; dynamic spellings stay as written.
            code = yamada.source.ComponentNameRewriter.codeMask(source, statements);
            found = yamada.source.ComponentReference.sourceOccurrences(source, statements, code, names);
            found = found(yamada.source.ComponentNameRewriter.componentTargets(found));
            if ~isempty(found)
                for position = [found.Start]
                    if any(repairedStatements == find(firsts <= position, 1, "last")), continue, end
                    owned = any([spans.StartOffset] <= position & [spans.EndOffset] >= position);
                    if ~owned && position >= methodSpan.StartOffset && position <= anchor
                        error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "Initialization outside the moved subtree depends on its original order.");
                    end
                end
            end
            ending = string(newline);
            if document.LineEnding == "CRLF", ending = string(sprintf("\r\n")); end
            block = "";
            events = struct("Id", {}, "ParentId", {}, "Creates", {}, "SourceOrder", {}, "Placement", {}, ...
                "Path", {}, "Reference", {}, "TargetId", {}, "Text", {});

            % Preserve original interleaving subject to the destination creation dependencies.
            for component = document.Components
                if ~any(movedIds == component.Id), continue, end
                record = originals(string({originals.Id}) == component.Id);
                parent = document.getComponent(component.ParentId);
                if isempty(parent)
                    error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "Destination parent no longer exists.");
                end
                [creation, occurrences] = yamada.source.SubtreeReparentSourceEdits.parsedInitialization( ...
                    source, statements, record, component, names, document);
                % Replace only the parent name, keeping continuations and their comments.
                parentRange = yamada.source.SubtreeReparentSourceEdits.parentNameRange(analysis, record);
                % Every component owns its creation, so the parent is named as its source creates it.
                parentIndex = analysis.statementIndices(parent.SourceSpans.Creation);
                assert(isscalar(parentIndex), "yamada:SubtreeReparentSourceEdits:UnsafeSource", "The destination parent creation is not indexed.");
                parentName = yamada.source.ComponentReference.creationTargetText(statements(parentIndex).Text);
                creation = extractBefore(creation, parentRange(1)) + parentName + extractAfter(creation, parentRange(2));
                events(end + 1) = struct("Id", component.Id, "ParentId", component.ParentId, ...
                    "Creates", true, "SourceOrder", record.SourceSpans.Creation.StartOffset, "Placement", false, ...
                    "Path", "", "Reference", false, "TargetId", "", "Text", ending + "            " + creation); %#ok<AGROW>
                for occurrence = occurrences
                    events(end + 1) = struct("Id", component.Id, "ParentId", component.ParentId, ...
                        "Creates", false, "SourceOrder", occurrence.Position, "Placement", occurrence.Placement, ...
                        "Path", occurrence.Path, "Reference", occurrence.Reference, "TargetId", occurrence.TargetId, ...
                        "Text", ending + "            " + occurrence.Text); %#ok<AGROW>
                end
            end
            for event = yamada.source.SubtreeReparentSourceEdits.orderEvents(events), block = block + event.Text; end
            for span = spans
                edits(end + 1) = struct("Start", span.StartOffset, "End", span.EndOffset, "Text", ""); %#ok<AGROW>
            end
            % The last initialization statement may itself move or be removed, so anchor on text that stays.
            anchor = yamada.source.SubtreeReparentSourceEdits.remainingAnchor(source, [edits removals], anchor);
            edits = yamada.source.SourceFormatting.cleanDeletions(source, [edits removals]);
            [anchor, separate] = yamada.source.SubtreeReparentSourceEdits.insertionPoint(source, edits, anchor);
            if ~separate
                error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "The moved initialization has no separate insertion line.");
            end
            edits(end + 1) = struct("Start", anchor + 1, "End", anchor, "Text", block);
            edits = [edits retargets];
            movedIds = [movedIds repaired];
            candidate = yamada.source.SubtreeReparentSourceEdits.relocatedCandidate(document, edits, movedIds);
            context.rememberConfiguration(key, candidate);
            context.remember(key, struct("Edits", edits, "MovedIds", movedIds, "Children", children));
        end

        function result = contains(document, componentId)
            % contains Test whether parsed initialization belongs to a pending relocation.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = false;
            for pending = document.PendingEdits
                edit = pending{1};
                if isstruct(edit) && isfield(edit, "Kind") && edit.Kind == "reparent-subtree" && ...
                        any(string({edit.OriginalRecords.Id}) == componentId)
                    result = true;
                    return
                end
            end
        end
    end

    methods (Static, Access = private)
        function [creation, occurrences] = parsedInitialization(source, statements, record, component, names, document)
            % parsedInitialization Preserve every owned occurrence and update only its bound value token.
            %   Each occurrence carries its source position, property path, and,
            %   for an allowlisted reference property, the proven static target,
            %   so orderEvents can place it after that target's creation.
            arguments (Input)
                source (1, 1) string
                statements omal.SourceStatement
                record (1, 1) struct
                component (1, 1) yamada.model.ComponentRecord
                names string
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                creation (1, 1) string
                occurrences (1, :) struct
            end
            patches = struct("Start", {}, "End", {}, "Text", {});
            removed = yamada.model.PropertySetting.empty;
            occurrences = struct("Text", {}, "Position", {}, "Placement", {}, "Path", {}, "Reference", {}, "TargetId", {});
            referencePaths = ["SelectedTab", "SelectedObject", "ContextMenu"];
            % A move writes no value but the root's placement, and these paths, like
            % inPlaceEdits, emit such a value; SubtreeEdit.reparent and
            % relocatedCandidate rely on it.
            placementPaths = strings(1, 0);
            if record.ParentId ~= component.ParentId, placementPaths = ["Position", "Layout.Row", "Layout.Column"]; end
            terminal = struct("Path", {}, "Text", {});
            settings = component.Settings(string({component.Settings.Method}) ~= "generated");
            [~, order] = sort([settings.Sequence]);
            settings = settings(order);
            % Source settings remain immutable; current entries carry replacement requests.
            for setting = settings
                entry = component.getProperty(setting.Path);
                if isempty(entry)
                    if setting.Method == "nameValue", removed(end + 1) = setting; end %#ok<AGROW>
                    continue
                end
                if setting.Method == "functionCall"
                    error("yamada:SubtreeReparentSourceEdits:UnsafeSource", ...
                        "A function-based axes setting prevents safe source relocation.");
                end
                if ~setting.IsCertain
                    error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "An uncertain occurrence cannot be relocated.");
                end
                if entry.ValueKind == "literal" && isfield(entry.Metadata, "SourceSettingId") && ...
                        string(entry.Metadata.SourceSettingId) == string(setting.Id) && ~isequaln(entry.LiteralValue, setting.LiteralValue)
                    span = setting.ValueSpan;
                    if isempty(span)
                        error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "A replacement has no proven value token.");
                    end
                    patches(end + 1) = struct("Start", span.StartOffset, "End", span.EndOffset, ...
                        "Text", omal.LiteralEncoder.encode(entry.LiteralValue)); %#ok<AGROW>
                end
                if any(placementPaths == setting.Path) && setting.Method == "assignment" && ...
                        isfield(entry.Metadata, "SourceSettingId") && entry.Metadata.SourceSettingId == setting.Id
                    span = yamada.source.SubtreeReparentSourceEdits.withTrailingComment(source, setting.SourceSpan);
                    terminal(end + 1) = struct("Path", setting.Path, ...
                        "Text", yamada.source.SubtreeReparentSourceEdits.applyRange(source, span, patches)); %#ok<AGROW>
                    continue
                end
                if setting.Method ~= "assignment", continue, end
                span = yamada.source.SubtreeReparentSourceEdits.withTrailingComment(source, setting.SourceSpan);
                assignment = yamada.source.SubtreeReparentSourceEdits.applyRange(source, span, patches);
                isReference = false;
                targetId = "";
                if setting.ValueKind == "expression"
                    if any(setting.Path == referencePaths)
                        % A static target is proven and ordered; a dynamic one keeps its text and same-property order.
                        isReference = true;
                        if strlength(yamada.source.ComponentReference.expressionName(setting.SourceExpression)) > 0
                            targetId = yamada.model.SubtreeReferencePolicy.resolve(document, component, setting.Path, setting.SourceExpression);
                        end
                        occurrences(end + 1) = struct("Text", assignment, "Position", setting.SourceSpan.StartOffset, ...
                            "Placement", false, "Path", setting.Path, "Reference", isReference, "TargetId", targetId); %#ok<AGROW>
                        continue
                    end
                    found = yamada.source.ComponentReference.occurrences( ...
                        yamada.source.ComponentReference.expressionReading(setting.SourceExpression), names);
                    if any(yamada.source.ComponentNameRewriter.componentTargets(found))
                        error("yamada:SubtreeReparentSourceEdits:UnsafeSource", ...
                            "An unsupported internal component reference prevents safe relocation.");
                    end
                end
                occurrences(end + 1) = struct("Text", assignment, "Position", setting.SourceSpan.StartOffset, ...
                    "Placement", false, "Path", setting.Path, "Reference", isReference, "TargetId", targetId); %#ok<AGROW>
            end
            % Final placement writes follow this owner's retained settings and precede child creation.
            last = record.SourceSpans.Creation.EndOffset;
            if ~isempty(occurrences)
                plain = occurrences(~[occurrences.Reference]);
                if ~isempty(plain), last = max([last plain.Position]); end
            end
            for path = placementPaths
                entry = component.getProperty(path); if isempty(entry), continue, end
                existing = find(string({terminal.Path}) == path, 1);
                text = "app." + component.Name + "." + path + " = " + omal.LiteralEncoder.encode(entry.LiteralValue) + ";";
                if ~isempty(existing), text = terminal(existing).Text; end
                occurrences(end + 1) = struct("Text", text, "Position", last + 1, ...
                    "Placement", true, "Path", path, "Reference", false, "TargetId", ""); %#ok<AGROW>
                last = last + 1;
            end
            statement = statements(arrayfun(@(item) item.Span.StartOffset == record.SourceSpans.Creation.StartOffset, statements));
            patches = [patches yamada.source.FactoryCallEditor.remove(statement, removed)];
            span = yamada.source.SubtreeReparentSourceEdits.withTrailingComment(source, record.SourceSpans.Creation);
            creation = yamada.source.SubtreeReparentSourceEdits.applyRange(source, span, patches);
        end

        function anchor = remainingAnchor(source, removals, anchor)
            % remainingAnchor Return the end of the last text up to ANCHOR that REMOVALS leave in the source.
            %   Only removed text and blanks lie between the result and
            %   ANCHOR, so inserted statements still run after every statement
            %   that stays, and a comment above a removed statement keeps its
            %   place above them.
            arguments (Input)
                source (1, 1) string
                removals struct
                anchor (1, 1) double
            end
            arguments (Output)
                anchor (1, 1) double
            end
            if ~any([removals.Start] <= anchor & [removals.End] >= anchor), return, end
            remaining = char(extractBefore(source, anchor + 1));
            for removal = reshape(removals, 1, [])
                remaining(removal.Start:min(removal.End, anchor)) = ' ';
            end
            anchor = find(~isspace(remaining), 1, "last");
        end

        function [point, separate] = insertionPoint(source, deletions, point)
            % insertionPoint Return where to insert after POINT when a removal may start right there.
            %   Text that stays ends at POINT. A removal of the following line
            %   starts at the line break, so the insertion goes after it
            %   instead and the two only touch. SEPARATE is false when other
            %   text follows the removal on its line.
            arguments (Input)
                source (1, 1) string
                deletions struct
                point (1, 1) double
            end
            arguments (Output)
                point (1, 1) double
                separate (1, 1) logical
            end
            separate = true;
            removal = find([deletions.Start] == point + 1, 1);
            if isempty(removal), return, end
            point = deletions(removal).End;
            separate = ~isempty(regexp(extractAfter(source, point), '^[ \t]*(\r?\n|$)', 'once'));
        end

        function [edits, children, owners] = inPlaceEdits(document, analysis, record, removals)
            % inPlaceEdits Retarget a moved root where it stands when its new parent can be initialized first.
            %   The root and its descendants keep their statements. Only the
            %   parent argument and the root's placement values change, so the
            %   result equals the whole-subtree move only if every statement of
            %   the new parent has already run, no later ancestor rectangle can
            %   reflow the root, and no child-order-coupled parent (selection
            %   groups and grids) gets the root before an existing child. A new
            %   parent created after the root first moves its own initialization
            %   to just before the root (forwardEdits). OWNERS lists the
            %   components whose statements the edits change. REMOVALS are
            %   further statements the move removes, merged with the edits' own
            %   removals. A Position that a later alias overrides moves right
            %   after that alias, and a new one is added there
            %   (PositionAliasPlacement); the caller checks that the root's
            %   settings decide its placement.
            %   It returns empty CHILDREN when any condition does not hold.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                analysis (1, 1) yamada.source.SourceAnalysis
                record (1, 1) struct
                removals struct
            end
            arguments (Output)
                edits struct
                children string
                owners string
            end
            edits = struct("Start", {}, "End", {}, "Text", {});
            children = strings(1, 0);
            owners = string(record.Id);
            source = document.CurrentText;
            statements = analysis.Statements;
            root = document.getComponent(record.Id);
            parent = document.getComponent(root.ParentId);
            sequence = @yamada.source.SubtreeReparentSourceEdits.creationSequence;
            rootSequence = sequence(root);
            if isnan(rootSequence) || isnan(sequence(parent)) || ...
                    root.isReleaseUnavailable() || parent.isReleaseUnavailable()
                return
            end
            forward = sequence(parent) > rootSequence;

            % The new parent's own statements must all have run before the root exists.
            referencePaths = ["SelectedTab", "SelectedObject", "ContextMenu"];
            deletions = struct("Start", {}, "End", {}, "Text", {});
            if forward
                [deletions, insertion] = yamada.source.SubtreeReparentSourceEdits.forwardEdits(document, analysis, root, parent);
                if isempty(insertion), return, end
            else
                for setting = parent.Settings
                    if setting.Method == "generated" || any(setting.Path == referencePaths), continue, end
                    if ~setting.IsCertain || setting.Sequence >= rootSequence, return, end
                end
            end
            % A later ancestor rectangle could reflow the root, which a moved block never meets.
            geometry = [yamada.model.PositionGeometry.RectanglePaths "AutoResizeChildren"];
            ancestor = document.getComponent(parent.ParentId);
            while ~isempty(ancestor)
                for setting = ancestor.Settings
                    if setting.Method == "generated" || ~any(setting.Path == geometry), continue, end
                    if ~setting.IsCertain || setting.Sequence >= rootSequence, return, end
                end
                ancestor = document.getComponent(ancestor.ParentId);
            end
            % Selection defaults and implicit grid cells follow creation order, so the root stays last there.
            siblings = parent.Children(parent.Children ~= root.Id);
            siblingSequences = arrayfun(@(id) sequence(document.getComponent(id)), siblings);
            if any(isnan(siblingSequences)), return, end
            registry = yamada.model.ComponentRegistry.current();
            if (registry.couplesChildTopology(parent.Factory) || parent.Factory == "uigridlayout") && ...
                    any(siblingSequences > rootSequence)
                return
            end

            % Position must decide the rectangle, so the shared plan chooses its place among the aliases.
            alias = struct("Action", "none");
            if ~isempty(root.getProperty("Position"))
                definitions = registry.getEffectiveProperties(root.Factory, parent.Factory, root.CreationArguments);
                alias = yamada.source.PositionAliasPlacement.plan(document, root, definitions, "Position");
                if alias.Action == "unresolved", return, end
            end

            % Name the new parent as its own creation statement assigns it.
            creationIndex = analysis.statementIndices(record.SourceSpans.Creation);
            parentIndex = analysis.statementIndices(parent.SourceSpans.Creation);
            if ~isscalar(creationIndex) || ~isscalar(parentIndex), return, end
            range = yamada.source.SubtreeReparentSourceEdits.parentNameRange(analysis, record);
            start = record.SourceSpans.Creation.StartOffset;
            edits(end + 1) = struct("Start", start + range(1) - 1, "End", start + range(2) - 1, ...
                "Text", yamada.source.ComponentReference.creationTargetText(statements(parentIndex).Text));
            if forward, edits(end + 1) = insertion; owners(end + 1) = parent.Id; end

            % Update bound values and drop settings that the moved root no longer has.
            placementPaths = ["Position", "Layout.Row", "Layout.Column"];
            settings = root.Settings(string({root.Settings.Method}) ~= "generated");
            removed = yamada.model.PropertySetting.empty;
            bound = strings(1, 0);
            kept = yamada.model.PropertySetting.empty;
            for setting = settings
                if setting.Method == "functionCall" || ~setting.IsCertain, edits = edits([]); return, end
                entry = root.getProperty(setting.Path);
                if isempty(entry)
                    if setting.Method == "nameValue"
                        removed(end + 1) = setting; %#ok<AGROW>
                    elseif setting.Method == "assignment"
                        span = yamada.source.SubtreeReparentSourceEdits.withTrailingComment(source, setting.SourceSpan);
                        deletions(end + 1) = struct("Start", span.StartOffset, "End", span.EndOffset, "Text", ""); %#ok<AGROW>
                    end
                    continue
                end
                if setting.Method == "assignment" && ~any(setting.Path == referencePaths), kept(end + 1) = setting; end %#ok<AGROW>
                if ~isfield(entry.Metadata, "SourceSettingId") || string(entry.Metadata.SourceSettingId) ~= string(setting.Id)
                    continue
                end
                bound(end + 1) = setting.Path; %#ok<AGROW>
                if alias.Action == "move" && setting.Id == alias.Setting.Id
                    relocation = yamada.source.PositionAliasPlacement.moveEdits(document, alias, entry.LiteralValue);
                    deletions(end + 1) = relocation(1); %#ok<AGROW>
                    continue
                end
                if entry.ValueKind == "literal" && ~isequaln(entry.LiteralValue, setting.LiteralValue)
                    if isempty(setting.ValueSpan), edits = edits([]); return, end
                    edits(end + 1) = struct("Start", setting.ValueSpan.StartOffset, "End", setting.ValueSpan.EndOffset, ...
                        "Text", omal.LiteralEncoder.encode(entry.LiteralValue)); %#ok<AGROW>
                end
            end
            edits = [edits yamada.source.FactoryCallEditor.remove(statements(creationIndex), removed)];
            deletions = yamada.source.SourceFormatting.cleanDeletions(source, [deletions removals]);
            if alias.Action == "move"
                [point, separate] = yamada.source.SubtreeReparentSourceEdits.insertionPoint(source, deletions, relocation(2).End);
                if ~separate, edits = edits([]); return, end
                edits(end + 1) = struct("Start", point + 1, "End", point, "Text", relocation(2).Text);
            end

            % The root's settings must all run before its children exist, as the moved block orders them.
            childSequences = arrayfun(@(id) sequence(document.getComponent(id)), root.Children);
            if any(isnan(childSequences)), edits = edits([]); return, end
            limit = min([childSequences Inf]);
            last = record.SourceSpans.Creation.EndOffset;
            for setting = kept
                if setting.Sequence >= limit, edits = edits([]); return, end
                last = max(last, setting.SourceSpan.EndOffset);
            end

            missing = placementPaths(arrayfun(@(path) ~isempty(root.getProperty(path)) && ~any(bound == path), placementPaths));
            ending = string(newline);
            if document.LineEnding == "CRLF", ending = string(sprintf("\r\n")); end
            % A new Position follows the alias that decides the rectangle, as a property edit places it.
            if alias.Action == "add" && any(missing == "Position")
                slot = yamada.source.PositionAliasPlacement.anchorAfter(analysis, root, alias.Decider);
                [point, separate] = yamada.source.SubtreeReparentSourceEdits.insertionPoint(source, deletions, slot.Offset);
                if ~separate, edits = edits([]); return, end
                edits(end + 1) = struct("Start", point + 1, "End", point, "Text", ending + slot.Indent + ...
                    "app." + root.Name + ".Position = " + omal.LiteralEncoder.encode(root.getProperty("Position").LiteralValue) + ";");
                missing(missing == "Position") = [];
            end

            % Write other new placement values after the root's settings.
            if ~isempty(missing)
                last = yamada.source.SubtreeReparentSourceEdits.withTrailingComment(source, omal.SourceSpan(last, last)).EndOffset;
                % Indent new statements like the root's creation line.
                indent = regexp(char(extractBefore(source, start)), '(?:^|\n)([ \t]*)$', 'tokens', 'once');
                if isempty(indent), edits = edits([]); return, end
                indent = string(indent{1});
                text = "";
                for path = missing
                    text = text + ending + indent + "app." + root.Name + "." + path + " = " + ...
                        omal.LiteralEncoder.encode(root.getProperty(path).LiteralValue) + ";";
                end
                [last, separate] = yamada.source.SubtreeReparentSourceEdits.insertionPoint(source, deletions, last);
                if ~separate, edits = edits([]); return, end
                edits(end + 1) = struct("Start", last + 1, "End", last, "Text", text);
            end
            edits = [edits deletions];

            % The destination's children follow the unchanged creation order.
            [~, order] = sort([siblingSequences rootSequence]);
            members = [siblings root.Id];
            children = members(order);
        end

        function [deletions, insertion] = forwardEdits(document, analysis, root, parent)
            % forwardEdits Move a new parent's initialization to just before the moved root.
            %   The parent's creation and every setting but its child references
            %   move, keeping their text and order, to the line that creates the
            %   root. They must all run before the parent's first child, and its
            %   own parent must exist already. The overtaken statements must all
            %   be owned statements of createComponents, none may create a
            %   component that a moved statement names (namesBeforeCreation), and
            %   no sibling of the parent may be overtaken, so every parent keeps
            %   its child order. When a moved expression reads a value that an
            %   overtaken statement sets is not checked. It returns an empty
            %   INSERTION when any condition does not hold.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                analysis (1, 1) yamada.source.SourceAnalysis
                root (1, 1) yamada.model.ComponentRecord
                parent (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                deletions struct
                insertion struct
            end
            deletions = struct("Start", {}, "End", {}, "Text", {});
            insertion = deletions;
            source = document.CurrentText;
            statements = analysis.Statements;
            sequence = @yamada.source.SubtreeReparentSourceEdits.creationSequence;
            rootSequence = sequence(root);
            parentSequence = sequence(parent);

            % The parent's own parent must exist first, and no sibling may be overtaken.
            grand = document.getComponent(parent.ParentId);
            if isempty(grand) || ~(sequence(grand) < rootSequence), return, end
            others = grand.Children(grand.Children ~= parent.Id);
            otherSequences = arrayfun(@(id) sequence(document.getComponent(id)), others);
            if any(isnan(otherSequences)) || any(otherSequences > rootSequence & otherSequences < parentSequence), return, end

            % Collect the parent's statements; child references stay after the children they name.
            referencePaths = ["SelectedTab", "SelectedObject", "ContextMenu"];
            own = parent.SourceSpans.Creation;
            for setting = parent.Settings
                if setting.Method == "generated" || any(setting.Path == referencePaths), continue, end
                if ~setting.IsCertain || isempty(setting.SourceSpan), return, end
                own(end + 1) = setting.SourceSpan; %#ok<AGROW>
            end
            for property = parent.Properties
                if any(property.Path == referencePaths) || isempty(property.SourceSpan), continue, end
                own(end + 1) = property.SourceSpan; %#ok<AGROW>
            end
            [~, distinct] = unique([own.StartOffset]', 'stable');
            own = own(distinct);
            [~, order] = sort([own.StartOffset]);
            own = own(order);
            % The candidate already lists the root among the parent's children.
            firstChild = Inf;
            for id = parent.Children(parent.Children ~= root.Id)
                firstChild = min(firstChild, document.getComponent(id).SourceSpans.Creation.StartOffset);
            end
            direct = analysis.directInitializationScope();
            moved = zeros(1, 0);
            for span = own
                index = analysis.statementIndices(span);
                if ~isscalar(index) || ~direct(index) || span.EndOffset >= firstChild, return, end
                moved(end + 1) = index; %#ok<AGROW>
            end

            % Every overtaken statement must belong to a component of this document.
            first = root.SourceSpans.Creation.StartOffset;
            last = own(end).EndOffset;
            owned = zeros(1, 0);
            for component = document.Components
                owned(end + 1) = component.SourceSpans.Creation.StartOffset; %#ok<AGROW>
                for setting = component.Settings
                    if ~isempty(setting.SourceSpan), owned(end + 1) = setting.SourceSpan.StartOffset; end %#ok<AGROW>
                end
                for property = component.Properties
                    if ~isempty(property.SourceSpan), owned(end + 1) = property.SourceSpan.StartOffset; end %#ok<AGROW>
                end
            end
            starts = arrayfun(@(statement) statement.Span.StartOffset, statements);
            overtaken = setdiff(find(starts >= first & starts <= last), moved);
            if any(~direct(overtaken)) || any(~ismember(starts(overtaken), owned)), return, end
            % Each moved statement now runs before the statements it overtakes, so none may name what they create.
            if yamada.source.SubtreeReparentSourceEdits.namesBeforeCreation(document, analysis, moved, overtaken)
                return
            end

            % Insert the parent's statements as whole lines before the root's creation line.
            lineStart = first;
            while lineStart > 1 && any(extractBetween(source, lineStart - 1, lineStart - 1) == [" ", sprintf("\t")])
                lineStart = lineStart - 1;
            end
            if lineStart > 1 && ~any(extractBetween(source, lineStart - 1, lineStart - 1) == [string(newline), string(sprintf("\r"))])
                return
            end
            indent = extractBetween(source, lineStart, first - 1);
            if isempty(indent), indent = ""; end
            ending = string(newline);
            if document.LineEnding == "CRLF", ending = string(sprintf("\r\n")); end
            text = "";
            for span = own
                kept = yamada.source.SubtreeReparentSourceEdits.withTrailingComment(source, span);
                text = text + indent + extractBetween(source, kept.StartOffset, kept.EndOffset) + ending;
                deletions(end + 1) = struct("Start", kept.StartOffset, "End", kept.EndOffset, "Text", ""); %#ok<AGROW>
            end
            insertion = struct("Start", lineStart, "End", lineStart - 1, "Text", text);
        end

        function [anchor, keep, children] = partialScope(document, analysis, originals, repairedStatements)
            % partialScope Choose the part of a subtree that must move after its new parent's initialization.
            %   The anchor follows the last statement that creates or configures
            %   the new parent or sets the rectangle of one of its ancestors, so
            %   the moved root meets the same parent state as after a
            %   whole-subtree move. KEEP lists the subtree components created
            %   before the anchor; every statement of theirs must precede it,
            %   while the components created later keep their statements. No
            %   statement they move after may name a component they create
            %   (namesBeforeCreation), except REPAIREDSTATEMENTS, whose names the
            %   move replaces or removes; when an expression reads a value is not
            %   checked. A child-order-coupled parent with a later child keeps
            %   the root last instead. It returns a zero ANCHOR when the move
            %   does not apply.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                analysis (1, 1) yamada.source.SourceAnalysis
                originals struct
                repairedStatements (1, :) double
            end
            arguments (Output)
                anchor (1, 1) double
                keep string
                children string
            end
            anchor = 0;
            keep = strings(1, 0);
            children = strings(1, 0);
            source = document.CurrentText;
            direct = analysis.directInitializationScope();
            root = document.getComponent(originals(1).Id);
            destination = document.getComponent(root.ParentId);
            if root.isReleaseUnavailable() || destination.isReleaseUnavailable(), return, end

            % Find the new parent's last own statement and its ancestors' last rectangle.
            referencePaths = ["SelectedTab", "SelectedObject", "ContextMenu"];
            own = destination.SourceSpans.Creation;
            for setting = destination.Settings
                if setting.Method == "generated" || any(setting.Path == referencePaths), continue, end
                if ~setting.IsCertain || isempty(setting.SourceSpan), return, end
                own(end + 1) = setting.SourceSpan; %#ok<AGROW>
            end
            geometry = [yamada.model.PositionGeometry.RectanglePaths "AutoResizeChildren"];
            ancestor = document.getComponent(destination.ParentId);
            while ~isempty(ancestor)
                for setting = ancestor.Settings
                    if setting.Method == "generated" || ~any(setting.Path == geometry), continue, end
                    if ~setting.IsCertain || isempty(setting.SourceSpan), return, end
                    own(end + 1) = setting.SourceSpan; %#ok<AGROW>
                end
                ancestor = document.getComponent(ancestor.ParentId);
            end
            last = 0;
            for span = own
                index = analysis.statementIndices(span);
                if ~isscalar(index) || ~direct(index), return, end
                last = max(last, span.EndOffset);
            end
            if last < root.SourceSpans.Creation.StartOffset, return, end
            point = yamada.source.SubtreeReparentSourceEdits.withTrailingComment(source, omal.SourceSpan(last, last)).EndOffset;

            % Move the components created before the anchor, which must not configure them after it.
            moved = zeros(1, 0);
            for record = originals
                if record.SourceSpans.Creation.StartOffset > point, continue, end
                spans = record.SourceSpans.Creation;
                for property = record.Properties
                    if ~isempty(property.SourceSpan), spans(end + 1) = property.SourceSpan; end %#ok<AGROW>
                end
                for setting = record.Settings
                    if ~isempty(setting.Location.SourceSpan), spans(end + 1) = setting.Location.SourceSpan; end %#ok<AGROW>
                end
                if max([spans.EndOffset]) > point, keep = strings(1, 0); return, end
                for span = spans
                    index = analysis.statementIndices(span);
                    if ~isscalar(index) || ~direct(index), keep = strings(1, 0); return, end
                    moved(end + 1) = index; %#ok<AGROW>
                end
                keep(end + 1) = record.Id; %#ok<AGROW>
            end
            % Each moved statement now runs after the statements up to the anchor, so none of those may name what it creates.
            moved = unique(moved);
            starts = arrayfun(@(statement) statement.Span.StartOffset, analysis.Statements);
            crossed = setdiff(find(starts > min(starts(moved)) & starts <= point), [moved repairedStatements]);
            if yamada.source.SubtreeReparentSourceEdits.namesBeforeCreation(document, analysis, crossed, moved)
                keep = strings(1, 0); return
            end

            % The root joins the children created before the anchor.
            siblings = destination.Children(destination.Children ~= root.Id);
            starts = arrayfun(@(id) document.getComponent(id).SourceSpans.Creation.StartOffset, siblings);
            registry = yamada.model.ComponentRegistry.current();
            if (registry.couplesChildTopology(destination.Factory) || destination.Factory == "uigridlayout") && ...
                    any(starts > point)
                keep = strings(1, 0); return
            end
            children = [siblings(starts < point) root.Id siblings(starts > point)];
            anchor = point;
        end

        function result = keepsPlacement(candidate, root)
            % keepsPlacement Test whether the root's own placement statements decide its resolved placement.
            %   For each placement value the move writes, PropertyStateResolver
            %   must attribute the effective value to the last statement of that
            %   path, and the value must match the request
            %   (PositionAliasPolicy.decides). Geometry outside the alias rule,
            %   such as a container's InnerPosition, can still fail here; the
            %   whole-subtree move writes placement last instead.
            arguments (Input)
                candidate (1, 1) yamada.model.DocumentModel
                root (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = true;
            states = yamada.model.PropertyState.empty;
            for item = candidate.getEffectivePropertyStates(root.Id), states(end + 1) = item.Resolution; end %#ok<AGROW>
            for path = ["Position", "Layout.Row", "Layout.Column"]
                entry = root.getProperty(path);
                if isempty(entry), continue, end
                if ~yamada.model.PositionAliasPolicy.decides(states, path, entry.LiteralValue), result = false; return, end
            end
        end

        function value = creationSequence(component)
            % creationSequence Return a component's certain initialization creation step, or NaN when unknown.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                value (1, 1) double
            end
            value = NaN;
            metadata = component.Metadata;
            if isfield(metadata, "InitializationCreationSequence") && isfield(metadata, "InitializationCreationCertain") && ...
                    metadata.InitializationCreationCertain
                value = metadata.InitializationCreationSequence;
            end
        end

        function span = withTrailingComment(source, span)
            % withTrailingComment Keep a same-line comment attached to its relocated statement.
            arguments (Input)
                source (1, 1) string
                span (1, 1) omal.SourceSpan
            end
            arguments (Output)
                span (1, 1) omal.SourceSpan
            end
            tail = extractAfter(source, span.EndOffset);
            stop = regexp(char(tail), '\r?\n', 'start', 'once');
            if isempty(stop), stop = strlength(tail) + 1; end
            suffix = extractBefore(tail, stop);
            if ~isempty(regexp(suffix, '^[ \t]*%[^\r\n]*$', 'once'))
                span = omal.SourceSpan(span.StartOffset, span.EndOffset + strlength(suffix));
            end
        end

        function events = orderEvents(events)
            % orderEvents Keep source order while ensuring each owner and parent exists before use.
            %   A reference assignment waits for its owner and its proven target,
            %   and keeps its order among writes to the same property of the same
            %   owner. Other owner writes do not wait for it, so a reference to a
            %   child never delays the owner's placement that the child needs.
            arguments (Input)
                events (1, :) struct
            end
            arguments (Output)
                events (1, :) struct
            end
            ids = string({events.Id});
            creates = [events.Creates];
            edges = false(numel(events), numel(events));
            paths = string({events.Path});
            referenced = [events.Reference];
            sourceOrder = [events.SourceOrder];
            for index = 1:numel(events)
                owner = ids == events(index).Id;
                earlier = sourceOrder < events(index).SourceOrder;
                samePath = owner & ~creates & paths == events(index).Path & earlier;
                if events(index).Creates
                    edges(creates & ids == events(index).ParentId, index) = true;
                    edges([events.Placement] & ids == events(index).ParentId, index) = true;
                elseif events(index).Reference
                    edges(owner & creates, index) = true;
                    edges(samePath, index) = true;
                    if strlength(events(index).TargetId) > 0
                        edges(creates & ids == events(index).TargetId, index) = true;
                    end
                else
                    edges(owner & (creates | (earlier & ~referenced)), index) = true;
                    edges(samePath, index) = true;
                end
            end
            remaining = true(1, numel(events));
            order = zeros(1, numel(events));
            for index = 1:numel(events)
                ready = find(remaining & ~any(edges, 1));
                if isempty(ready)
                    error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "Relocated creation dependencies contain a cycle.");
                end
                [~, first] = min([events(ready).SourceOrder]);
                selected = ready(first);
                order(index) = selected;
                remaining(selected) = false;
                edges(selected, :) = false;
            end
            events = events(order);
        end

        function candidate = relocatedCandidate(document, edits, movedIds)
            % relocatedCandidate Parse and validate the source that the relocation edits produce.
            %   The published starting document binds every value to an owned
            %   statement. The move then writes only the root's placement values,
            %   which the relocation edits emit themselves (parsedInitialization
            %   or inPlaceEdits), so the source needs no added settings. A move
            %   that writes any other value must emit it there too; this step
            %   does not add it.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                edits struct
                movedIds string
            end
            arguments (Output)
                candidate (1, 1) yamada.model.DocumentModel
            end
            batch = yamada.source.SourcePatchBatch(document.CurrentText, edits);
            [candidate, ~] = document.editedSourceCandidate(batch.AfterText, edits, "", yamada.model.EvaluationBaseline.empty, movedIds);
            diagnostics = candidate.Diagnostics;
            if yamada.validation.ModelValidator.hasErrors(diagnostics)
                error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "%s", strjoin(string({diagnostics.Message}), newline));
            end
        end

        function range = parentNameRange(analysis, record)
            % parentNameRange Locate the static parent name of a creation relative to its first character.
            %   The parent argument precedes every name-value pair, so factory
            %   argument removals never move it within the creation text.
            arguments (Input)
                analysis (1, 1) yamada.source.SourceAnalysis
                record (1, 1) struct
            end
            arguments (Output)
                range (1, 2) double
            end

            index = analysis.statementIndices(record.SourceSpans.Creation);
            if ~isscalar(index)
                error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "The creation statement is not indexed.");
            end
            [~, parent] = yamada.source.PropertySettingSyntax.leadingReference(analysis.Statements(index));
            if isempty(parent)
                error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "The creation parent is not a static component reference.");
            end
            range = [parent.StartOffset parent.EndOffset] - record.SourceSpans.Creation.StartOffset + 1;
        end

        function text = applyRange(source, span, edits)
            % applyRange Apply token edits contained in an original source interval.
            arguments (Input)
                source (1, 1) string
                span (1, 1) omal.SourceSpan
                edits struct
            end
            arguments (Output)
                text (1, 1) string
            end
            text = extractBetween(source, span.StartOffset, span.EndOffset);
            edits = edits([edits.Start] >= span.StartOffset & [edits.End] <= span.EndOffset);
            [~, order] = sort([edits.Start], 'descend');
            for edit = edits(order)
                first = edit.Start - span.StartOffset + 1;
                last = edit.End - span.StartOffset + 1;
                text = extractBefore(text, first) + edit.Text + extractAfter(text, last);
            end
        end

        function result = namesBeforeCreation(document, analysis, readers, creators)
            % namesBeforeCreation Report whether a reordering lets statements name a component before its creation.
            %   READERS and CREATORS index statements of ANALYSIS, and the move
            %   runs every reader before every creator. The result is true when
            %   a reader names, as app.Name in code, a component whose creation
            %   statement is among CREATORS. Quoted text and comments name
            %   nothing. What value an expression reads is not compared.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                analysis (1, 1) yamada.source.SourceAnalysis
                readers (1, :) double
                creators (1, :) double
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = false;
            if isempty(readers) || isempty(creators), return, end

            % Name the components whose creation the readers would now precede.
            names = strings(1, 0);
            for component = document.Components
                if any(ismember(analysis.statementIndices(component.SourceSpans.Creation), creators))
                    names(end + 1) = component.Name; %#ok<AGROW>
                end
            end
            if isempty(names), return, end

            % Look for those names as static component references in each reader.
            statements = analysis.Statements;
            for index = readers
                found = yamada.source.ComponentReference.occurrences( ...
                    yamada.source.ComponentReference.statementReading(statements(index)), names);
                if any(yamada.source.ComponentNameRewriter.componentTargets(found))
                    result = true;
                    return
                end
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
