classdef SubtreeReparentSourceEdits
    % SubtreeReparentSourceEdits Relocate proven initialization statements for moved subtrees.
    %   Existing callback methods remain untouched. Only direct createComponents
    %   statements with known ownership can be relocated.

    methods (Static)
        function [edits, movedIds, candidate, children] = build(document)
            % build Generate subtree relocation edits against the original source snapshot.
            %   The first method that safely meets the request is used. A root
            %   whose new parent is already initialized keeps its statements in
            %   place; otherwise the whole subtree moves after the owned
            %   initialization. MOVEDIDS lists the components whose statements
            %   the edits own, and CHILDREN gives the destination parent's
            %   children in the order the edited source creates them.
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
            selected = false;
            for index = 1:numel(document.PendingEdits)
                pending = document.PendingEdits{index};
                if ~isstruct(pending) || ~isfield(pending, "Kind") || pending.Kind ~= "reparent-subtree", continue, end
                requests = requests + 1;
                selected = selected || ~isfield(pending, "ParentSelectsRoot") || pending.ParentSelectsRoot;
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
            offsets = arrayfun(@(item) item.SourceSpans.Creation.StartOffset, document.Components);
            initialization = analysis.initialization(offsets);
            order = initialization.Order;
            certain = initialization.Certain;
            spans = omal.SourceSpan.empty;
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
            destination = document.getComponent(document.getComponent(originals(1).Id).ParentId);
            if isempty(destination)
                error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "Destination parent no longer exists.");
            end

            % Keep every statement in place when the new parent is already initialized. A selection
            % in the old parent that names the root is left to the whole-subtree move's checks.
            if requests == 1 && ~selected
                [inPlace, order] = yamada.source.SubtreeReparentSourceEdits.inPlaceEdits(document, analysis, originals(1));
                if ~isempty(order)
                    placed = yamada.source.SubtreeReparentSourceEdits.relocatedCandidate(document, inPlace, originals(1).Id);
                    % A later setting of the same rectangle or layout could override a value written in place.
                    if yamada.source.SubtreeReparentSourceEdits.keepsPlacement(placed, document.getComponent(originals(1).Id))
                        edits = inPlace;
                        movedIds = originals(1).Id;
                        children = order;
                        candidate = placed;
                        context.rememberConfiguration(key, candidate);
                        context.remember(key, struct("Edits", edits, "MovedIds", movedIds, "Children", children));
                        return
                    end
                end
            end

            % Insert after owned initialization, with all destination parents already created.
            anchor = 0;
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
            % Only known static references constrain the order; dynamic spellings stay as written.
            code = yamada.source.ComponentNameRewriter.codeMask(source, statements);
            found = yamada.source.ComponentReference.sourceOccurrences(source, statements, code, names);
            found = found(yamada.source.ComponentNameRewriter.componentTargets(found));
            if ~isempty(found)
                for position = [found.Start]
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
            edits = yamada.source.SourceFormatting.cleanDeletions(source, edits);
            edits(end + 1) = struct("Start", anchor + 1, "End", anchor, "Text", block);
            % The moved block follows every existing child, so the root stays last.
            children = destination.Children;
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

        function [direct, methodSpan] = directScope(statements)
            % directScope Recognize direct initialization scope with explicit block nesting.
            arguments (Input)
                statements omal.SourceStatement
            end
            arguments (Output)
                direct logical
                methodSpan omal.SourceSpan
            end
            direct = false(1, numel(statements));
            methodSpan = omal.SourceSpan.empty;
            stack = strings(1, 0);
            createDepth = 0;
            start = 0;
            count = 0;
            % Blocks open and close by the scanner's rule.
            kinds = strings(1, 0);
            for index = 1:numel(statements)
                text = char(strtrim(statements(index).Text));
                opened = numel(kinds);
                kinds = omal.MatlabLexicalScanner.nextBlocks(kinds, statements(index).Text);
                opened = numel(kinds) > opened;
                token = regexp(text, '^([A-Za-z]\w*)(?!\w)', 'tokens', 'once');
                if isempty(token), continue, end
                keyword = string(token{1});
                if strcmp(text, 'end')
                    if isempty(stack), error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "Source block nesting is ambiguous."); end
                    if createDepth > 0 && numel(stack) == createDepth
                        methodSpan = omal.SourceSpan(start, statements(index).Span.EndOffset);
                        createDepth = 0;
                    end
                    stack(end) = [];
                    continue
                end
                direct(index) = createDepth > 0 && numel(stack) == createDepth;
                if opened
                    stack(end + 1) = keyword; %#ok<AGROW>
                    if keyword == "methods" && ~isempty(regexp(text, '(?<!\w)(Static|Abstract|External)(?!\w)', 'once'))
                        stack(end) = "noninstance-methods";
                    end
                    if keyword == "function" && ~isempty(regexp(text, '^function\s+createComponents\s*\(app\)', 'once'))
                        if numel(stack) ~= 3 || stack(2) ~= "methods"
                            error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "Initialization must be an instance method.");
                        end
                        count = count + 1;
                        createDepth = numel(stack);
                        start = statements(index).Span.StartOffset;
                    end
                end
            end
            if ~isempty(stack) || count ~= 1 || isempty(methodSpan)
                error("yamada:SubtreeReparentSourceEdits:UnsafeSource", "Unique initialization method ownership cannot be proven.");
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

        function [edits, children] = inPlaceEdits(document, analysis, record)
            % inPlaceEdits Retarget a moved root where it stands when its new parent is already initialized.
            %   The root and its descendants keep their statements. Only the
            %   parent argument and the root's placement values change, so the
            %   result equals the whole-subtree move only if every statement of
            %   the new parent has already run, no later ancestor rectangle can
            %   reflow the root, and no child-order-coupled parent (selection
            %   groups and grids) gets the root before an existing child. The
            %   caller checks that no later setting overrides the root's
            %   placement. It returns empty CHILDREN when any condition does
            %   not hold.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                analysis (1, 1) yamada.source.SourceAnalysis
                record (1, 1) struct
            end
            arguments (Output)
                edits struct
                children string
            end
            edits = struct("Start", {}, "End", {}, "Text", {});
            children = strings(1, 0);
            source = document.CurrentText;
            statements = analysis.Statements;
            root = document.getComponent(record.Id);
            parent = document.getComponent(root.ParentId);
            sequence = @yamada.source.SubtreeReparentSourceEdits.creationSequence;
            rootSequence = sequence(root);
            if isnan(rootSequence) || isnan(sequence(parent)) || sequence(parent) >= rootSequence || ...
                    root.isReleaseUnavailable() || parent.isReleaseUnavailable()
                return
            end

            % The new parent's own statements must all have run before the root exists.
            referencePaths = ["SelectedTab", "SelectedObject", "ContextMenu"];
            for setting = parent.Settings
                if setting.Method == "generated" || any(setting.Path == referencePaths), continue, end
                if ~setting.IsCertain || setting.Sequence >= rootSequence, return, end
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

            % Name the new parent as its own creation statement assigns it.
            creationIndex = analysis.statementIndices(record.SourceSpans.Creation);
            parentIndex = analysis.statementIndices(parent.SourceSpans.Creation);
            if ~isscalar(creationIndex) || ~isscalar(parentIndex), return, end
            range = yamada.source.SubtreeReparentSourceEdits.parentNameRange(analysis, record);
            start = record.SourceSpans.Creation.StartOffset;
            edits(end + 1) = struct("Start", start + range(1) - 1, "End", start + range(2) - 1, ...
                "Text", yamada.source.ComponentReference.creationTargetText(statements(parentIndex).Text));

            % Update bound values and drop settings that the moved root no longer has.
            placementPaths = ["Position", "Layout.Row", "Layout.Column"];
            settings = root.Settings(string({root.Settings.Method}) ~= "generated");
            removed = yamada.model.PropertySetting.empty;
            deletions = struct("Start", {}, "End", {}, "Text", {});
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
                if entry.ValueKind == "literal" && ~isequaln(entry.LiteralValue, setting.LiteralValue)
                    if isempty(setting.ValueSpan), edits = edits([]); return, end
                    edits(end + 1) = struct("Start", setting.ValueSpan.StartOffset, "End", setting.ValueSpan.EndOffset, ...
                        "Text", omal.LiteralEncoder.encode(entry.LiteralValue)); %#ok<AGROW>
                end
            end
            edits = [edits yamada.source.FactoryCallEditor.remove(statements(creationIndex), removed)];
            deletions = yamada.source.SourceFormatting.cleanDeletions(source, deletions);

            % The root's settings must all run before its children exist, as the moved block orders them.
            childSequences = arrayfun(@(id) sequence(document.getComponent(id)), root.Children);
            if any(isnan(childSequences)), edits = edits([]); return, end
            limit = min([childSequences Inf]);
            last = record.SourceSpans.Creation.EndOffset;
            for setting = kept
                if setting.Sequence >= limit, edits = edits([]); return, end
                last = max(last, setting.SourceSpan.EndOffset);
            end

            % Write new placement values after the root's settings.
            missing = placementPaths(arrayfun(@(path) ~isempty(root.getProperty(path)) && ~any(bound == path), placementPaths));
            if ~isempty(missing)
                last = yamada.source.SubtreeReparentSourceEdits.withTrailingComment(source, omal.SourceSpan(last, last)).EndOffset;
                % Indent new statements like the root's creation line.
                indent = regexp(char(extractBefore(source, start)), '(?:^|\n)([ \t]*)$', 'tokens', 'once');
                if isempty(indent), edits = edits([]); return, end
                indent = string(indent{1});
                ending = string(newline);
                if document.LineEnding == "CRLF", ending = string(sprintf("\r\n")); end
                text = "";
                for path = missing
                    text = text + ending + indent + "app." + root.Name + "." + path + " = " + ...
                        omal.LiteralEncoder.encode(root.getProperty(path).LiteralValue) + ";";
                end
                % A removed line starting right there gives up its leading line break instead,
                % so the insertion and the removal only touch.
                shifted = find([deletions.Start] == last + 1, 1);
                if ~isempty(shifted)
                    width = strlength(ending);
                    after = deletions(shifted).End;
                    if after + width > strlength(source) || ...
                            extractBetween(source, after + 1, after + width) ~= ending || ...
                            extractBetween(source, last + 1, last + width) ~= ending
                        edits = edits([]); return
                    end
                    deletions(shifted).Start = deletions(shifted).Start + width;
                    deletions(shifted).End = after + width;
                end
                edits(end + 1) = struct("Start", last + 1, "End", last, "Text", text);
            end
            edits = [edits deletions];

            % The destination's children follow the unchanged creation order.
            [~, order] = sort([siblingSequences rootSequence]);
            members = [siblings root.Id];
            children = members(order);
        end

        function result = keepsPlacement(candidate, root)
            % keepsPlacement Test whether the root's own placement statements decide its resolved placement.
            %   For each placement value the move writes, PropertyStateResolver
            %   must attribute the effective value to the last statement of that
            %   path, and the value must match the request. A value that a later
            %   alias such as InnerPosition overrides fails even when the two
            %   happen to be equal, because the written statement does not
            %   decide it; the whole-subtree move writes placement last instead.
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
            available = string({states.Path});
            for path = ["Position", "Layout.Row", "Layout.Column"]
                entry = root.getProperty(path);
                if isempty(entry), continue, end
                match = find(available == path, 1);
                if isempty(match), result = false; return, end
                state = states(match);
                if state.LastSettingId == 0 || state.EffectSettingId ~= state.LastSettingId || ...
                        ~yamada.model.PropertyStateResolver.matchesRequested(state, entry.LiteralValue)
                    result = false;
                    return
                end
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
            [candidate, ~] = document.editedSourceCandidate(batch.AfterText, edits, "", struct(), movedIds);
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
