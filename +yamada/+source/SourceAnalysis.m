classdef SourceAnalysis < handle
    % SourceAnalysis Share read-only lexical input and bounded source proofs.
    %   This derived cache retains source values only, without document, record,
    %   registry, or native UI references. Trace results are keyed by exact factory
    %   offsets and returned by value. Input application code is never executed.
    %
    %   Example:
    %       analysis = document.sourceAnalysis();
    %       statements = analysis.Statements;
    properties (SetAccess = private)
        % Statements - Immutable lexical statements with original source offsets.
        Statements omal.SourceStatement = omal.SourceStatement.empty
        % Layout - Value-only method and scope layout for the exact input source.
        Layout struct = struct()
        % Facts - Load-time statement classification and insertion trivia, projected by known edits.
        Facts struct = struct()
    end

    properties (Access = private)
        Source string = ""
        TraceOffsets double = []
        Trace struct = struct()
        Execution struct = struct()
        Published logical = false
        HasTrace logical = false
        CallbackDirectOffsets double = []
        HasCallbackIndex logical = false
        CallbackCreationOffsets double = []
        CallbackInsertion logical = false
        HasCallbackInsertion logical = false
        CallbackCandidates dictionary = dictionary(string([]), {})
        MethodReferences dictionary = dictionary(string([]), {})
        NameIndex struct = struct()
        StatementStarts double = []
        StatementEnds double = []
    end

    methods
        function obj = SourceAnalysis(source)
            % SourceAnalysis Compile one exact source without evaluating its contents.
            arguments (Input)
                source string = ""
            end
            arguments (Output)
                obj (1, 1) yamada.source.SourceAnalysis
            end
            obj.Source = source;
            obj.Statements = omal.MatlabLexicalScanner.splitStatements(source);
            obj.indexStatements();
            obj.Layout = yamada.source.ClassSourceLayout.analyze(obj.Statements);
            obj.compileStatementFacts();
            obj.NameIndex = yamada.source.ComponentNameRewriter.index(source, obj.Statements);
        end

        function blocks = blocksAt(obj, offset)
            % blocksAt Return the blocks open at OFFSET between or at the start of statements.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                offset (1, 1) double
            end
            arguments (Output)
                blocks (1, :) string
            end
            blocks = strings(1, 0);
            starting = find(obj.StatementStarts == offset, 1);
            if ~isempty(starting)
                blocks = obj.Statements(starting).Blocks;
                return
            end
            previous = find(obj.StatementEnds < offset, 1, "last");
            if ~isempty(previous), blocks = obj.Statements(previous).blocksAfter(); end
        end

        function names = nameIndex(obj)
            % nameIndex Read load-time declaration and identifier data projected through owned edits.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
            end
            arguments (Output)
                names (1, 1) struct
            end
            names = obj.NameIndex;
        end

        function result = executionIndex(obj)
            % executionIndex Read the exact-source execution event index without interpreting statements.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
            end
            arguments (Output)
                result (1, 1) struct
            end
            result = obj.Execution;
        end

        function rememberExecution(obj, result)
            % rememberExecution Cache value-only execution events for this immutable source revision.
            %   A command may refine the events of an analysis it is still preparing.
            %   Once a document publishes the analysis as its current source, the
            %   document and its structural candidates share it, so a different
            %   result can only come from records that the text does not determine.
            %   Such a result is rejected rather than allowed to replace the shared value.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                result (1, 1) struct
            end

            if obj.Published && ~isempty(fieldnames(obj.Execution)) && ~isequaln(obj.Execution, result)
                error("yamada:SourceAnalysis:ConflictingExecution", ...
                    "Execution events of one source revision cannot change.");
            end
            obj.Execution = result;
        end

        function [analysis, execution, mapping, addedPositions] = withLiteralPatches(obj, batch, additions, anchors, removed, constructorDelta, execution, addedOwner, mappings, addedKinds, addedCounts)
            % withLiteralPatches Apply editor-owned literal patches, rescanning only their statements, without rediscovering ownership.
            %   ADDITIONS gives the planned range of each added statement in the edited source;
            %   the statements themselves are read from that source.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                batch (1, 1) yamada.source.SourcePatchBatch
                additions omal.SourceSpan
                anchors double
                removed double
                constructorDelta double
                execution (1, 1) struct
                addedOwner (1, :) string
                mappings struct = struct("OldName", {}, "NewName", {})
                addedKinds (1, :) string = repmat("assignment", 1, numel(additions))
                addedCounts (1, :) double = ones(1, numel(additions))
            end
            arguments (Output)
                analysis (1, 1) yamada.source.SourceAnalysis
                execution (1, 1) struct
                mapping double
                addedPositions double
            end
            batch.apply(obj.Source);
            % Owned edits stay inside one kept statement, or remove or add whole statements, so no
            % edit crosses the boundary of a statement that survives.
            keep = true(size(obj.Statements)); keep(removed) = false;
            edits = batch.Edits;
            for edit = edits([edits.End] >= [edits.Start])
                owner = find(keep & obj.StatementStarts <= edit.End & obj.StatementEnds >= edit.Start);
                assert(isempty(owner) || (isscalar(owner) && edit.Start >= obj.StatementStarts(owner) && ...
                    edit.End <= obj.StatementEnds(owner)), "yamada:SourceLiteralTransaction:WiderProof", ...
                    "An owned edit must stay inside one statement.");
            end
            % Read the edited statements and their neighbors again, as a full scan would.
            [statements, tags, rescanned, local] = obj.rescanStatements(batch, true);
            assert(local, "yamada:SourceLiteralTransaction:WiderProof", "An owned edit changed a neighboring statement.");
            % Pair each statement read anew with the kept statement it edits or the planned addition,
            % in source order, so the known owners, events and settings carry over.
            edited = setdiff(find(keep), tags(tags > 0));
            starts = zeros(1, numel(edited));
            for index = 1:numel(edited)
                [boundary, valid] = batch.mapBoundary(obj.StatementStarts(edited(index)) - 1, "right");
                assert(valid, "yamada:SourceLiteralTransaction:WiderProof", "An owned edit replaced the start of a statement.");
                starts(index) = boundary + 1;
            end
            addedStarts = reshape(arrayfun(@(item) item.StartOffset, additions), 1, []);
            addedEnds = reshape(arrayfun(@(item) item.EndOffset, additions), 1, []);
            [expected, order] = sort([starts addedStarts]);
            expectedTags = [edited -(1:numel(additions))]; expectedTags = expectedTags(order);
            fresh = find(tags == 0);
            freshStarts = reshape(arrayfun(@(item) item.Span.StartOffset, statements(fresh)), 1, []);
            freshEnds = reshape(arrayfun(@(item) item.Span.EndOffset, statements(fresh)), 1, []);
            planned = expectedTags < 0;
            assert(numel(fresh) == numel(expected) && isequal(freshStarts, expected) && ...
                isequal(freshEnds(planned), addedEnds(-expectedTags(planned))), ...
                "yamada:SourceLiteralTransaction:WiderProof", "The edited source does not read as the planned statements.");
            tags(fresh) = expectedTags;
            parents = tags; parents(tags < 0) = anchors(-tags(tags < 0));
            mapping = zeros(1, numel(obj.Statements)); mapping(tags(tags > 0)) = find(tags > 0);
            addedPositions = zeros(1, numel(additions));
            addedPositions(-tags(tags < 0)) = find(tags < 0);
            % Method membership and straight-line certainty are unchanged by literal writes.
            layout = obj.Layout;
            for field = ["Owner", "Direct", "StraightLine"], layout.(field) = layout.(field)(parents); end
            if ~isempty(layout.Methods)
                [methodSpans, valid] = batch.mapSpanCells(arrayfun(@(item) {item.Span}, layout.Methods));
                assert(all(valid));
                for index = 1:numel(layout.Methods), layout.Methods(index).Span = methodSpans{index}; end
            end
            [layout.MethodAnchor, valid] = batch.mapBoundary(layout.MethodAnchor, "right"); assert(valid);
            trace = execution.Trace;
            beforeOrder = trace.Order;
            counts = execution.Counts;
            counts = counts + constructorDelta;
            insertionVisits = zeros(size(anchors));
            for index = 1:numel(anchors)
                if addedKinds(index) == "declaration", continue, end
                anchor = find(beforeOrder == anchors(index));
                assert(isscalar(anchor), "yamada:SourceLiteralTransaction:WiderProof", "Insertion needs one execution visit.");
                insertionVisits(index) = trace.Returns(anchor);
            end
            surviving = find(mapping(beforeOrder) > 0);
            executable = find(addedKinds ~= "declaration");
            insertionVisits = insertionVisits(executable);
            visitKeys = [surviving insertionVisits];
            added = [false(size(surviving)) true(size(insertionVisits))];
            [~, order] = sortrows([visitKeys(:) added(:) (1:numel(visitKeys))'], [1 2 3]);
            physical = [mapping(beforeOrder(surviving)) addedPositions(executable)];
            currentOrder = physical(order);
            certain = [trace.Certain(surviving) trace.Certain(insertionVisits)]; certain = certain(order);
            currentCounts = [counts(surviving) addedCounts(executable)]; currentCounts = currentCounts(order);
            creation = [execution.Creation(surviving) > 0 addedKinds(executable) == "creation"]; creation = creation(order);
            assignment = [execution.Assignment(surviving) > 0 addedKinds(executable) == "assignment"]; assignment = assignment(order);
            oldVisit = zeros(size(beforeOrder));
            oldPositions = find(~added(order)); oldVisit(surviving) = oldPositions;
            newPositions = zeros(size(insertionVisits));
            newPositions(order(added(order)) - numel(surviving)) = find(added(order));
            previousRetained = cummax(oldVisit);
            returns = 1:numel(currentOrder);
            returns(oldPositions) = previousRetained(trace.Returns(surviving));
            % An inserted caller statement follows the callee return; it is not part of that callee.
            for visit = surviving(trace.Returns(surviving) > surviving)
                target = trace.Returns(visit);
                owner = obj.Layout.Owner(beforeOrder(target));
                extend = find(insertionVisits == target & obj.Layout.Owner(anchors(executable)) == owner);
                if ~isempty(extend), returns(oldVisit(visit)) = max([returns(oldVisit(visit)) newPositions(extend)]); end
            end
            diagnostics = yamada.model.SourceLocationUpdate.relocateDiagnostics(trace.Diagnostics, batch);
            trace = struct("Order", currentOrder, "Certain", certain, "Returns", returns, "Diagnostics", diagnostics);
            last = cumsum(currentCounts);
            previousExecution = execution;
            execution.Trace = trace; execution.Counts = currentCounts;
            execution.Creation = zeros(size(last)); execution.Assignment = zeros(size(last));
            execution.Creation(creation) = last(creation) - currentCounts(creation) + 1;
            execution.Assignment(assignment) = last(assignment) - currentCounts(assignment) + 1;
            sequenceMap = zeros(1, sum(previousExecution.Counts));
            for visit = surviving
                first = max(previousExecution.Creation(visit), previousExecution.Assignment(visit));
                if first == 0, continue, end
                current = max(execution.Creation(oldVisit(visit)), execution.Assignment(oldVisit(visit)));
                if previousExecution.Creation(visit) > 0
                    length = previousExecution.Counts(visit);
                    sequenceMap(first:first + length - 1) = current + (0:length - 1);
                else
                    length = previousExecution.Counts(visit);
                    sequenceMap(first:first + length - 1) = current + (0:length - 1);
                end
            end
            execution.SequenceMap = sequenceMap;
            execution.Owners = [mapping(execution.Owners) addedPositions(addedKinds == "creation")];
            execution.Owners = execution.Owners(execution.Owners > 0);
            [uniqueStatements, ~, groups] = unique(currentOrder);
            occurrences = accumarray(groups(:), 1);
            uniqueStatements = uniqueStatements(occurrences == 1);
            [~, visits] = ismember(uniqueStatements, currentOrder);
            ranges = [statements(uniqueStatements).Span];
            execution.RangeStarts = [ranges.StartOffset]; execution.RangeEnds = [ranges.EndOffset]; execution.Visits = visits;
            analysis = yamada.source.SourceAnalysis();
            analysis.Source = batch.AfterText; analysis.Statements = statements; analysis.Layout = layout;
            facts = obj.Facts;
            for field = ["Structural", "SafeLocal", "ComponentName", "Indent"]
                facts.(field) = facts.(field)(parents);
            end
            % Anchors outside the rescanned windows move with their unchanged statements.
            [anchorSpans, valid] = batch.mapSpanCells(arrayfun(@(offset) {omal.SourceSpan(offset, offset)}, obj.Facts.AnchorOffset));
            facts.AnchorOffset = zeros(1, numel(statements));
            for position = find(~rescanned)
                assert(valid(tags(position)));
                facts.AnchorOffset(position) = anchorSpans{tags(position)}.StartOffset;
            end
            % Edited, added and neighboring statements take their insertion trivia from the edited source.
            text = char(batch.AfterText); lines = [0 find(text == newline) numel(text) + 1];
            for position = find(rescanned)
                [facts.AnchorOffset(position), facts.Indent(position)] = analysis.insertionTrivia(position, lines);
            end
            assert(numel(addedOwner) == numel(addedPositions));
            for additionIndex = 1:numel(addedPositions)
                position = addedPositions(additionIndex);
                facts.Structural(position) = false; facts.SafeLocal(position) = false;
                facts.ComponentName(position) = addedOwner(additionIndex);
            end
            beforeNames = facts.ComponentName;
            for rename = mappings
                facts.ComponentName(beforeNames == rename.OldName) = rename.NewName;
                if isfield(rename, "Kind") && rename.Kind == "method"
                    analysisOwner = layout.Owner == rename.OldName;
                    layout.Owner(analysisOwner) = rename.NewName;
                    for methodIndex = find(string({layout.Methods.Name}) == rename.OldName)
                        layout.Methods(methodIndex).Name = rename.NewName;
                    end
                end
            end
            analysis.Layout = layout;
            analysis.NameIndex = yamada.source.ComponentNameRewriter.projectIndex(obj.NameIndex, batch, mappings, strings(1, 0), strings(1, 0), obj);
            analysis.Facts = facts;
            analysis.indexStatements(); analysis.Trace = trace; analysis.HasTrace = true;
            [offsets, valid] = batch.mapSpanCells(arrayfun(@(offset) {omal.SourceSpan(offset, offset)}, obj.TraceOffsets));
            analysis.TraceOffsets = sort([cellfun(@(item) item.StartOffset, offsets(valid)) ...
                arrayfun(@(item) item.StartOffset, additions(addedKinds == "creation"))]);
            analysis.Execution = execution;
            analysis.projectMethodReferences(obj, mapping);
        end

        function [analysis, additions] = withComponentPatches(obj, batch, names, document, relocating, changed)
            % withComponentPatches Splice only emitted declarations and initializer statements into maintained indexes.
            %   CHANGED names surviving components whose own statements the
            %   batch also edits. Their assignments may be removed or
            %   inserted whole, and any statement may be edited in place
            %   when it keeps its owner, kind, and execution event count.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                batch (1, 1) yamada.source.SourcePatchBatch
                names (1, :) string
                document (1, 1) yamada.model.DocumentModel
                relocating (1, 1) logical = false
                changed (1, :) string = strings(1, 0)
            end
            arguments (Output)
                analysis yamada.source.SourceAnalysis
                additions omal.SourceStatement
            end
            registry = yamada.model.ComponentRegistry.current();
            additions = omal.SourceStatement.empty;
            anchors = []; owners = strings(1, 0); kinds = strings(1, 0); counts = [];
            removed = []; kept = []; keptShapes = struct("Owner", {}, "Kind", {}, "Count", {});
            % Inspect only statements intersecting each actual removal.
            for edit = batch.Edits
                if edit.End < edit.Start, continue, end
                if strlength(edit.Text) > 0
                    % A replacement stays inside one statement; its shape is compared after the rescan.
                    index = find(obj.StatementStarts <= edit.Start & obj.StatementEnds >= edit.End);
                    assert(isscalar(index), "yamada:SourceAnalysis:StructuralPatch", "A replacement must stay inside one statement.");
                    shape = yamada.source.SourceAnalysis.statementShape(obj.Statements(index), document);
                    assert(any([names changed] == shape.Owner), "yamada:SourceAnalysis:StructuralPatch", ...
                        "Only statements of changed components may be edited in place.");
                    kept(end + 1) = index; keptShapes(end + 1) = shape; %#ok<AGROW>
                    continue
                end
                [~, first] = obj.statementNeighbors(edit.Start - 1);
                for index = first:numel(obj.Statements)
                    if obj.StatementStarts(index) > edit.End, break, end
                    if edit.End >= obj.Statements(index).CodeOffsets(end)
                        assert(strlength(edit.Text) == 0, "yamada:SourceAnalysis:StructuralPatch", "Only complete emitted statements may be removed.");
                        removed(end + 1) = index; %#ok<AGROW>
                    end
                end
            end
            shift = 0;
            for edit = batch.Edits
                if strlength(edit.Text) == 0, shift = shift - (edit.End - edit.Start + 1); continue, end
                if edit.End >= edit.Start, shift = shift + strlength(edit.Text) - (edit.End - edit.Start + 1); continue, end
                assert(edit.End < edit.Start, "yamada:SourceAnalysis:StructuralPatch", "Component publication only inserts complete statements.");
                [anchor, ~] = obj.statementNeighbors(edit.End);
                assert(isscalar(anchor), "yamada:SourceAnalysis:StructuralPatch", "An insertion needs a known lexical neighbor.");
                fragmentText = edit.Text;
                tail = extractAfter(batch.AfterText, edit.Start + shift + strlength(edit.Text) - 1);
                terminator = regexp(char(tail), '^[ \t\r]*\n', 'match', 'once');
                if ~isempty(terminator), fragmentText = fragmentText + string(terminator); end
                % Emitted statements continue the blocks open after their anchor.
                fragment = omal.MatlabLexicalScanner.splitStatements(fragmentText, ...
                    obj.Statements(anchor).blocksAfter());
                for emitted = fragment
                    span = emitted.Span;
                    statement = emitted.withSpan(omal.SourceSpan( ...
                        edit.Start + shift + span.StartOffset - 1, edit.Start + shift + span.EndOffset - 1));
                    code = statement.Text;
                    % Pasted statements keep their original spacing, so use the shared reader.
                    kind = "declaration";
                    owner = yamada.source.ComponentReference.creationTargetText(code);
                    if strlength(owner) > 0
                        kind = "creation";
                    else
                        owner = yamada.source.ComponentReference.propertyTargetText(code);
                        if strlength(owner) > 0, kind = "assignment"; end
                    end
                    direct = strlength(owner) > 0;
                    if direct
                        % A changed component may regain an assignment, but never a creation or declaration.
                        assert(any(names == owner) || (kind == "assignment" && any(changed == owner)), ...
                            "yamada:SourceAnalysis:StructuralPatch", "Emitted statements must belong to inserted components.");
                    else
                        % A call such as axis(app.Axes, 'tight') also reads as a name-only
                        % declaration, so only an inserted component's name declares a slot.
                        declared = omal.PropertyDeclarationSyntax.read(code);
                        if ~declared.Valid || declared.HasDefault || ~any(names == declared.Name)
                            [~, owner, tokens, ~, forms] = yamada.source.PropertySettingSyntax.axesCall(statement);
                            component = document.getComponentByName(owner);
                            assert(any(names == owner) && ~isempty(component), "yamada:SourceAnalysis:StructuralPatch", ...
                                "A copied axes call needs an explicit inserted target.");
                            paths = yamada.catalog.AxesSettingFunctionCatalog.match(forms, component.Factory, tokens, false);
                            assert(~isempty(paths), "yamada:SourceAnalysis:StructuralPatch", "Unrecognized copied axes call.");
                            kind = "assignment";
                        end
                    end
                    additions(end + 1) = statement; anchors(end + 1) = anchor; %#ok<AGROW>
                    count = 1;
                    if ~direct && kind == "assignment", count = numel(paths); end
                    if kind == "creation"
                        component = document.getComponentByName(owner);
                        definition = registry.sourceDefinition(component);
                        [~, ~, settings, ~, supported] = yamada.source.PropertySettingSyntax.factory(statement, definition, "candidate");
                        assert(supported); count = count + numel(settings);
                    end
                    owners(end + 1) = owner; kinds(end + 1) = kind; counts(end + 1) = count; %#ok<AGROW>
                end
                shift = shift + strlength(edit.Text);
            end
            execution = obj.Execution;
            if relocating
                % Reuse the exact execution slot only for a direct, certain splice.
                [direct, ~] = obj.directInitializationScope();
                [present, visits] = ismember(anchors, execution.Trace.Order);
                uniqueVisits = arrayfun(@(anchor) nnz(execution.Trace.Order == anchor) == 1, unique(anchors));
                if ~all(present) || ~all(uniqueVisits) || ~all(direct(anchors)) || ~all(execution.Trace.Certain(visits))
                    analysis = yamada.source.SourceAnalysis.empty;
                    return
                end
                creationSpans = [document.Components.SourceSpans];
                factorySpans = [creationSpans.Creation];
                [known, oldFactories] = ismember([factorySpans.StartOffset], obj.StatementStarts);
                if numel(oldFactories) ~= numel(document.Components) || ~all(known)
                    analysis = yamada.source.SourceAnalysis.empty;
                    return
                end
            end
            addedSpans = omal.SourceSpan.empty;
            if ~isempty(additions), addedSpans = [additions.Span]; end
            [analysis, projected, mapping, addedPositions] = obj.withLiteralPatches(batch, addedSpans, anchors, unique(removed), ...
                zeros(size(execution.Counts)), execution, owners, struct("OldName", {}, "NewName", {}), kinds, counts);
            % Kept statements carry their owner and events over, so each edit must preserve them.
            for index = 1:numel(kept)
                shape = yamada.source.SourceAnalysis.statementShape(analysis.Statements(mapping(kept(index))), document);
                assert(isequal(shape, keptShapes(index)), "yamada:SourceAnalysis:StructuralPatch", ...
                    "An in-place edit changed the owner, kind, or events of its statement.");
            end
            if relocating
                % Publication needs creation owners in the candidate's component order.
                factories = mapping(oldFactories);
                [found, slots] = ismember(owners(kinds == "creation"), string({document.Components.Name}));
                assert(all(found) && all(factories(slots) == 0));
                factories(slots) = addedPositions(kinds == "creation");
                assert(all(factories > 0));
                projected.Owners = factories;
                analysis.rememberExecution(projected);
                return
            end
            inserted = names;
            if isempty(additions), inserted = strings(1, 0); end
            deleted = strings(1, 0);
            if ~isempty(removed), deleted = names; end
            analysis.NameIndex = yamada.source.ComponentNameRewriter.projectIndex(obj.NameIndex, batch, ...
                struct("OldName", {}, "NewName", {}), inserted, deleted, obj);
        end

        function [analysis, local, statistics] = withPatches(obj, batch, editorOwned)
            % withPatches Rescan complete changed windows and relocate unaffected lexical statements.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                batch (1, 1) yamada.source.SourcePatchBatch
                editorOwned (1, 1) logical = false
            end
            arguments (Output)
                analysis (1, 1) yamada.source.SourceAnalysis
                local (1, 1) logical
                statistics (1, 1) struct
            end
            batch.apply(obj.Source);
            statistics = struct("ScannedCharacters", 0, "ReusedStatements", 0, "FullScan", false);
            if isempty(batch.Edits)
                analysis = obj;
                local = true;
                statistics.ReusedStatements = numel(obj.Statements);
                return
            end
            if isempty(obj.Statements)
                assert(~editorOwned, "yamada:EditorSourceProjection:MissingBaseline", "Editor patches require loaded lexical ownership.");
                analysis = yamada.source.SourceAnalysis(batch.AfterText);
                local = false;
                statistics.FullScan = true;
                statistics.ScannedCharacters = strlength(batch.AfterText);
                return
            end
            [statements, origin, rescanned, local, statistics] = obj.rescanStatements(batch, editorOwned);
            if ~local
                assert(~editorOwned, "yamada:EditorSourceProjection:InvalidBoundary", "Editor patches must preserve neighboring statements.");
                analysis = yamada.source.SourceAnalysis(batch.AfterText);
                statistics.FullScan = true;
                statistics.ScannedCharacters = statistics.ScannedCharacters + strlength(batch.AfterText);
                statistics.ReusedStatements = 0;
                return
            end
            % The reference index follows only statements outside the rescanned windows.
            origin(rescanned) = 0;
            analysis = yamada.source.SourceAnalysis();
            analysis.Source = batch.AfterText;
            analysis.Statements = statements;
            analysis.indexStatements();
            if editorOwned
                analysis.Layout = yamada.source.EditorSourceProjection.layout(obj, analysis, batch);
                mapping = yamada.source.EditorSourceProjection.statementMap(obj, analysis, batch);
                old = [string({obj.Layout.Methods.Name}) yamada.source.EditorSourceProjection.changedMembers(obj, find(mapping == 0))];
                current = [string({analysis.Layout.Methods.Name}) yamada.source.EditorSourceProjection.changedMembers(analysis, ...
                    setdiff(1:numel(analysis.Statements), mapping(mapping > 0)))];
                analysis.NameIndex = yamada.source.ComponentNameRewriter.projectIndex(obj.NameIndex, batch, ...
                    struct("OldName", {}, "NewName", {}), setdiff(current, old), setdiff(old, current), obj);
            else
                analysis.Layout = yamada.source.ClassSourceLayout.analyze(statements);
                analysis.NameIndex = yamada.source.ComponentNameRewriter.index(batch.AfterText, statements);
            end
            if editorOwned, analysis.compileStatementFacts(obj, batch);
            else, analysis.compileStatementFacts(); end
            mapping = zeros(1, numel(obj.Statements));
            mapping(origin(origin > 0)) = find(origin > 0);
            analysis.projectMethodReferences(obj, mapping);
            % Source-bound trace/callback caches are rebuilt lazily from this exact lexical revision.
        end

        function analysis = withEditorPatches(obj, batch, components)
            % withEditorPatches Project known editor commands without parsing the class or retracing initialization.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                batch (1, 1) yamada.source.SourcePatchBatch
                components yamada.model.ComponentRecord
            end
            arguments (Output)
                analysis (1, 1) yamada.source.SourceAnalysis
            end
            [analysis, local] = obj.withPatches(batch, true); assert(local);
            % An empty batch returns this shared analysis, whose cached events already describe its text.
            if analysis == obj && ~isempty(fieldnames(obj.Execution)) && obj.HasTrace, return, end
            analysis.rememberExecution(yamada.source.EditorSourceProjection.execution(obj, analysis, batch, components));
            analysis.Trace = analysis.Execution.Trace; analysis.HasTrace = true;
            owners = analysis.Execution.Owners;
            analysis.TraceOffsets = sort(arrayfun(@(item) item.Span.StartOffset, analysis.Statements(owners(owners > 0))));
        end

        function result = matches(obj, source)
            % matches Require exact text equality before sharing derived source analysis.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                source string
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = isequaln(obj.Source, source);
        end

        function indices = statementIndices(obj, span, matchEnd)
            % statementIndices Find exact source ranges without repeated statement-object traversal.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                span (1, 1) omal.SourceSpan
                matchEnd (1, 1) logical = true
            end
            arguments (Output)
                indices (1, :) double
            end
            matching = obj.StatementStarts == span.StartOffset;
            if matchEnd, matching = matching & obj.StatementEnds == span.EndOffset; end
            indices = find(matching);
        end

        function [before, after] = statementNeighbors(obj, boundary)
            % statementNeighbors Find adjacent complete statements by binary search in immutable position indexes.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                boundary (1, 1) double {mustBeInteger, mustBeNonnegative}
            end
            arguments (Output)
                before double
                after double
            end
            % Both index arrays are monotonic because lexical statements do not overlap.
            left = 1; right = numel(obj.StatementEnds); previous = 0;
            while left <= right
                middle = floor((left + right) / 2);
                if obj.StatementEnds(middle) <= boundary
                    previous = middle; left = middle + 1;
                else
                    right = middle - 1;
                end
            end
            left = 1; right = numel(obj.StatementStarts); following = right + 1;
            while left <= right
                middle = floor((left + right) / 2);
                if obj.StatementStarts(middle) > boundary
                    following = middle; right = middle - 1;
                else
                    left = middle + 1;
                end
            end
            before = previous; after = following;
            if previous == 0, before = zeros(1, 0); end
            if following > numel(obj.StatementStarts), after = zeros(1, 0); end
        end

        function [direct, span] = directInitializationScope(obj)
            % directInitializationScope Read the unique direct initializer proof from the exact-source layout.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
            end
            arguments (Output)
                direct logical
                span (1, 1) omal.SourceSpan
            end
            methods = obj.Layout.Methods; matches = find(string({methods.Name}) == "createComponents");
            assert(obj.Layout.Valid && isscalar(matches), "yamada:SubtreeReparentSourceEdits:UnsafeSource", ...
                "Unique initialization method ownership cannot be proven.");
            span = methods(matches).Span; [~, header] = obj.statementNeighbors(span.StartOffset - 1);
            assert(isscalar(header) && ~isempty(regexp(obj.Statements(header).Text, ...
                '^function\s+createComponents\s*\(app\)', 'once')), "yamada:SubtreeReparentSourceEdits:UnsafeSource", ...
                "Initialization must be a supported instance method.");
            direct = obj.Layout.Direct;
        end

        function result = canInsertGenerated(obj, creationOffsets)
            % canInsertGenerated Share direct-anchor eligibility for an exact parsed creation set.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                creationOffsets double
            end
            arguments (Output)
                result (1, 1) logical
            end
            if obj.HasCallbackInsertion && isequaln(obj.CallbackCreationOffsets, creationOffsets)
                result = obj.CallbackInsertion;
                return
            end
            assert(obj.Layout.Valid, "yamada:ClassSourceLayout:Unresolved", "Loaded and edited source keeps a known block structure.");
            result = obj.Layout.MethodAnchor > 0 && ~isempty(creationOffsets);
            if result
                % Build a value-only index once; ambiguous statement offsets are excluded.
                if ~obj.HasCallbackIndex
                    spans = [obj.Statements.Span];
                    [offsets, first, groups] = unique([spans.StartOffset]);
                    counts = accumarray(groups(:), 1);
                    direct = reshape(obj.Layout.Direct(first), 1, []);
                    obj.CallbackDirectOffsets = offsets(counts(:)' == 1 & direct);
                    obj.HasCallbackIndex = true;
                end
                result = all(ismember(creationOffsets, obj.CallbackDirectOffsets), "all");
            end
            % Retain only one scalar answer and its numeric key, never document handles.
            obj.CallbackCreationOffsets = creationOffsets;
            obj.CallbackInsertion = result;
            obj.HasCallbackInsertion = true;
        end

        function trace = initialization(obj, creationOffsets)
            % initialization Return a value-only trace for the exact factory-offset input.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                creationOffsets double = []
            end
            arguments (Output)
                trace (1, 1) struct
            end
            creationOffsets = sort(creationOffsets);
            if obj.HasTrace && isequaln(obj.TraceOffsets, creationOffsets)
                trace = obj.Trace;
                return
            end
            % Replace the single retained trace only after analysis succeeds.
            [order, diagnostics, certain, returns] = yamada.source.InitializationSourceAnalyzer.analyze( ...
                obj.Statements, obj.Layout, creationOffsets);
            trace = struct("Order", order, "Diagnostics", diagnostics, ...
                "Certain", certain, "Returns", returns);
            obj.Trace = trace;
            obj.TraceOffsets = creationOffsets;
            obj.HasTrace = true;
        end
    end

    methods (Access = ?yamada.model.DocumentModel)
        function markPublished(obj)
            % markPublished Freeze cached execution events once a document publishes this analysis.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
            end

            obj.Published = true;
        end
    end

    methods (Access = ?yamada.source.AppSourceParser)
        function recordInferredOwner(obj, index, name)
            % recordInferredOwner Attribute an axes call without an explicit target to the axes the parser inferred.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                index (1, 1) double {mustBePositive, mustBeInteger}
                name (1, 1) string
            end
            obj.Facts.ComponentName(index) = name;
        end
    end

    methods (Access = ?yamada.model.SourceSettingRebinder)
        function projected = inheritInitialization(obj, previous, batch, offsets, name)
            % inheritInitialization Reuse the exact prior trace only after proving component-local inert syntax changes.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                previous (1, 1) yamada.source.SourceAnalysis
                batch (1, 1) yamada.source.SourcePatchBatch
                offsets double
                name (1, 1) string
            end
            arguments (Output)
                projected (1, 1) logical
            end
            offsets = sort(offsets);
            projected = false;
            if obj.HasTrace || ~previous.HasTrace || ~previous.matches(batch.BeforeText) || ~obj.matches(batch.AfterText), return, end
            [mapped, valid] = batch.mapSpanCells(arrayfun(@(offset) {omal.SourceSpan(offset, offset)}, previous.TraceOffsets));
            if ~all(valid), return, end
            starts = cellfun(@(span) span.StartOffset, mapped);
            if ~isequal(starts, offsets), return, end
            [trace, projected] = yamada.source.SourceInitializationProjection.project(previous, obj, batch, previous.Trace, name);
            if ~projected, return, end
            obj.Trace = trace;
            obj.TraceOffsets = offsets;
            obj.HasTrace = true;
        end
    end

    methods (Access = private)
        function [statements, origin, rescanned, local, statistics] = rescanStatements(obj, batch, editorOwned)
            % rescanStatements Read the windows around each edit with omal and relocate every other statement.
            %   A window extends to one complete neighboring statement on both sides, and back to the
            %   header of an attached body. ORIGIN gives, for each returned statement, the earlier
            %   statement it repeats unchanged, or 0 for a statement that the edits changed or added.
            %   RESCANNED marks the statements read from a window. LOCAL is false when a neighbor in a
            %   window no longer reads as before; the caller then decides how to proceed.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                batch (1, 1) yamada.source.SourcePatchBatch
                editorOwned (1, 1) logical
            end
            arguments (Output)
                statements omal.SourceStatement
                origin (1, :) double
                rescanned (1, :) logical
                local (1, 1) logical
                statistics (1, 1) struct
            end
            statistics = struct("ScannedCharacters", 0, "ReusedStatements", 0, "FullScan", false);
            if isempty(batch.Edits)
                statements = obj.Statements; origin = 1:numel(statements);
                rescanned = false(1, numel(statements)); local = true;
                statistics.ReusedStatements = numel(statements);
                return
            end
            % Keep one complete neighboring statement on both sides as lexical guards.
            windows = zeros(0, 2);
            for edit = batch.Edits
                touched = find(obj.StatementStarts <= edit.End + 1 & obj.StatementEnds >= edit.Start - 1);
                if isempty(touched)
                    touched = [find(obj.StatementEnds < edit.Start, 1, "last"), ...
                        find(obj.StatementStarts > edit.End, 1)];
                end
                first = max(1, min(touched) - 1);
                % An attached body is read only after its header, so start at the header.
                while first > 1 && obj.Statements(first).Attached
                    first = first - 1;
                end
                last = min(numel(obj.Statements), max(touched) + 1);
                windows(end + 1, :) = [min(obj.StatementStarts(first), edit.Start), ...
                    max(obj.StatementEnds(last), edit.End)]; %#ok<AGROW>
            end
            windows = sortrows(windows, 1);
            merged = windows(1, :);
            for index = 2:size(windows, 1)
                if windows(index, 1) <= merged(end, 2) + 1
                    merged(end, 2) = max(merged(end, 2), windows(index, 2));
                else
                    merged(end + 1, :) = windows(index, :); %#ok<AGROW>
                end
            end
            statements = omal.SourceStatement.empty;
            removed = false(size(obj.Statements));
            for index = 1:size(merged, 1)
                first = merged(index, 1);
                last = merged(index, 2);
                removed = removed | (obj.StatementStarts <= last & obj.StatementEnds >= first);
                [startBoundary, startValid] = batch.mapBoundary(first - 1, "left");
                [endBoundary, endValid] = batch.mapBoundary(last, "right");
                assert(startValid && endValid);
                if startBoundary == endBoundary, continue, end
                fragment = extractBetween(batch.AfterText, startBoundary + 1, endBoundary);
                % Read the window in the blocks open where it starts, as the whole source would.
                context = obj.blocksAt(first);
                scanned = omal.MatlabLexicalScanner.splitStatements(fragment, context);
                % Owned edits add or remove whole blocks, so the blocks open after the
                % window are those the retained statement after it recorded.
                following = find(obj.StatementStarts > last, 1);
                if ~isempty(following)
                    after = context;
                    if ~isempty(scanned), after = scanned(end).blocksAfter(); end
                    assert(isequal(after, obj.Statements(following).Blocks), "yamada:SourceAnalysis:StructuralPatch", ...
                        "A local rescan must leave the blocks after it unchanged.");
                end
                statistics.ScannedCharacters = statistics.ScannedCharacters + strlength(fragment);
                for statement = scanned
                    span = statement.Span;
                    statements(end + 1) = statement.withSpan(omal.SourceSpan( ...
                        span.StartOffset + startBoundary, span.EndOffset + startBoundary)); %#ok<AGROW>
                end
            end
            % Transform the maintained ranges once, then check only the lexical guard window.
            [mapped, mappedValid] = batch.mapSpanCells(arrayfun(@(item) {item.Span}, obj.Statements));
            local = true;
            origin = zeros(1, numel(statements));
            for index = find(removed)
                old = obj.Statements(index);
                changed = false;
                for edit = batch.Edits
                    changed = changed || (edit.End >= edit.Start && ...
                        old.Span.StartOffset <= edit.End && old.Span.EndOffset >= edit.Start) || ...
                        (edit.End < edit.Start && edit.Start > old.Span.StartOffset && edit.Start <= old.Span.EndOffset);
                end
                if changed, continue, end
                matches = [];
                if mappedValid(index) && ~isempty(statements)
                    spans = [statements.Span];
                    span = mapped{index};
                    matches = find([spans.StartOffset] == span.StartOffset & [spans.EndOffset] == span.EndOffset);
                end
                if numel(matches) ~= 1 && editorOwned && ~isempty(old.CodeOffsets)
                    [code, survived] = batch.mapSpan(omal.SourceSpan(old.CodeOffsets(1), old.CodeOffsets(end)));
                    if survived
                        matches = find(arrayfun(@(item) ~isempty(item.CodeOffsets) && ...
                            item.CodeOffsets(1) == code.StartOffset && item.CodeOffsets(end) == code.EndOffset, statements));
                    end
                end
                if numel(matches) ~= 1 || statements(matches).Text ~= old.Text || ...
                        statements(matches).Attached ~= old.Attached
                    local = false;
                    break
                end
                origin(matches) = index;
            end
            retained = ~removed;
            assert(all(mappedValid(retained)));
            rescanned = [true(1, numel(statements)) false(1, nnz(retained))];
            origin = [origin find(retained)];
            statements = [statements obj.Statements(retained).withSpans(mapped(retained))];
            statistics.ReusedStatements = nnz(retained);
            if ~isempty(statements)
                spans = [statements.Span];
                [~, order] = sort([spans.StartOffset]);
                statements = statements(order);
                origin = origin(order);
                rescanned = rescanned(order);
            end
        end

        function [anchor, indent] = insertionTrivia(obj, index, lines)
            % insertionTrivia Read where a following statement is inserted and the indentation of one statement.
            %   The anchor is the statement's end, extended to the end of its line when only spaces
            %   or a comment follow. LINES holds the newline offsets of the source, framed by 0 and
            %   its length plus one.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                index (1, 1) double {mustBePositive, mustBeInteger}
                lines (1, :) double
            end
            arguments (Output)
                anchor (1, 1) double
                indent (1, 1) string
            end
            source = char(obj.Source); statement = obj.Statements(index);
            ending = statement.Span.EndOffset;
            % A statement without a terminator ends at its line, so its span can include the CR.
            if source(ending) == char(13), ending = ending - 1; end
            following = lines(find(lines > ending, 1));
            last = following - 1;
            if last > ending && source(last) == char(13), last = last - 1; end
            suffix = string(source(ending + 1:last));
            if ~isempty(regexp(suffix, '^\s*(%[^\r\n]*)?$', 'once')), ending = last; end
            anchor = ending;
            beginning = lines(find(lines < statement.Span.StartOffset, 1, 'last'));
            prefix = string(source(beginning + 1:statement.Span.StartOffset - 1));
            indent = "";
            leading = regexp(char(prefix), '^[ \t]*', 'match', 'once');
            if ~isempty(leading), indent = string(leading); end
        end

        function compileStatementFacts(obj, previous, batch)
            % compileStatementFacts Classify opaque boundaries and record insertion trivia once while reading source.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                previous yamada.source.SourceAnalysis = yamada.source.SourceAnalysis.empty
                batch yamada.source.SourcePatchBatch = yamada.source.SourcePatchBatch.empty
            end
            count = numel(obj.Statements);
            facts = struct("Structural", false(1, count), "SafeLocal", false(1, count), ...
                "ComponentName", strings(1, count), "AnchorOffset", zeros(1, count), "Indent", strings(1, count));
            refresh = true(1, count); inferred = strings(1, count);
            if ~isempty(previous)
                mapping = yamada.source.EditorSourceProjection.statementMap(previous, obj, batch);
                [anchors, valid] = batch.mapSpanCells(arrayfun(@(offset) {omal.SourceSpan(offset, offset)}, previous.Facts.AnchorOffset));
                % The indentation of a statement lies before it on its line, outside its text,
                % so a statement whose line start an edit reaches is read again.
                before = char(previous.Source); breaks = [0 find(before == newline)];
                lineStarts = breaks(discretize(previous.StatementStarts, [breaks numel(before) + 1]));
                prefixEdited = false(size(lineStarts));
                for edit = batch.Edits
                    prefixEdited = prefixEdited | (edit.Start <= previous.StatementStarts & edit.End >= lineStarts);
                end
                for old = find(mapping > 0 & valid)
                    current = mapping(old);
                    % A rewritten value token keeps a target the parser inferred for its call.
                    inferred(current) = previous.Facts.ComponentName(old);
                    if prefixEdited(old) || previous.Statements(old).Text ~= obj.Statements(current).Text, continue, end
                    for field = ["Structural", "SafeLocal", "ComponentName", "Indent"]
                        facts.(field)(current) = previous.Facts.(field)(old);
                    end
                    facts.AnchorOffset(current) = anchors{old}.StartOffset; refresh(current) = false;
                end
            end
            source = char(obj.Source); lines = [0 find(source == newline) numel(source) + 1];
            for index = find(refresh)
                statement = obj.Statements(index); code = strtrim(statement.Text);
                facts.Structural(index) = ~isempty(regexp(code, '^(end|arguments|function|return)(?!\w)', 'once'));
                facts.ComponentName(index) = yamada.source.SourceFormatting.statementOwner(code, inferred(index));
                local = regexp(code, '^[A-Za-z]\w*\s*=\s*(.*)$', 'tokens', 'once');
                if ~isempty(local), [~, facts.SafeLocal(index)] = omal.MatlabLiteralParser.parse(string(local{1})); end
                [facts.AnchorOffset(index), facts.Indent(index)] = obj.insertionTrivia(index, lines);
            end
            obj.Facts = facts;
        end

        function indexStatements(obj)
            % indexStatements Retain immutable numeric offsets for the exact lexical statement snapshot.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
            end
            if isempty(obj.Statements)
                obj.StatementStarts = zeros(1, 0);
                obj.StatementEnds = zeros(1, 0);
                return
            end
            spans = [obj.Statements.Span];
            obj.StatementStarts = [spans.StartOffset];
            obj.StatementEnds = [spans.EndOffset];
        end
    end

    methods (Access = ?yamada.source.CallbackSourceAnalyzer)
        function indices = callbackCandidates(obj, name)
            % callbackCandidates Share source-only candidate indices for one literal callback identifier.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                name (1, 1) string
            end
            arguments (Output)
                indices (1, :) double
            end
            if ~isKey(obj.CallbackCandidates, name)
                obj.CallbackCandidates{name} = yamada.source.CallbackSourceAnalyzer.sourceCallbackCandidates(obj.Statements, name);
            end
            indices = obj.CallbackCandidates{name};
        end
    end

    methods (Access = {?yamada.source.ComponentNameRewriter, ?yamada.source.CallbackSourceAnalyzer, ?yamada.model.operation.ComponentEdit})
        function indices = methodReferences(obj, name)
            % methodReferences Return the statements whose text mentions the method NAME.
            %   The indices are candidates: ComponentReference.statementOccurrences
            %   reads each statement's tokens to tell references from quoted text
            %   and command arguments. They are found once per source revision and
            %   carried through local patches by projectMethodReferences.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                name (1, 1) string
            end
            arguments (Output)
                indices (1, :) double
            end
            if ~isKey(obj.MethodReferences, name)
                obj.MethodReferences{name} = yamada.source.SourceAnalysis.mentioning(obj.Statements, name);
            end
            indices = obj.MethodReferences{name};
        end
    end

    methods (Access = private)
        function projectMethodReferences(obj, previous, mapping)
            % projectMethodReferences Carry the method reference index of PREVIOUS through a local patch.
            %   MAPPING gives the index in OBJ of each statement of PREVIOUS, or 0
            %   for a removed one. Whether a statement mentions a name depends only
            %   on its text, so a statement whose text is unchanged keeps its
            %   membership under its new index and only new or changed statements
            %   are read again. Offsets are never stored, so a shift elsewhere in
            %   the source needs no correction.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                previous (1, 1) yamada.source.SourceAnalysis
                mapping (1, :) double
            end
            if numEntries(previous.MethodReferences) == 0, return, end
            origin = zeros(1, numel(obj.Statements));
            kept = find(mapping > 0);
            origin(mapping(kept)) = kept;
            same = origin > 0;
            same(same) = [obj.Statements(same).Text] == [previous.Statements(origin(same)).Text];
            fresh = find(~same);
            for name = reshape(keys(previous.MethodReferences), 1, [])
                carried = find(same & ismember(origin, previous.MethodReferences{name}));
                found = fresh(yamada.source.SourceAnalysis.mentioning(obj.Statements(fresh), name));
                obj.MethodReferences{name} = sort([carried found]);
            end
        end
    end

    methods (Static, Access = private)
        function shape = statementShape(statement, document)
            % statementShape Read the component owner, statement kind, and execution event count of one statement.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                shape (1, 1) struct
            end
            code = statement.Text;
            owner = yamada.source.ComponentReference.creationTargetText(code);
            kind = "creation"; count = 1;
            if strlength(owner) == 0
                owner = yamada.source.ComponentReference.propertyTargetText(code); kind = "assignment";
            end
            component = yamada.model.ComponentRecord.empty;
            if strlength(owner) > 0, component = document.getComponentByName(owner); end
            assert(~isempty(component), "yamada:SourceAnalysis:StructuralPatch", "An in-place edit needs a statement of a known component.");
            if kind == "creation"
                % Factory arguments are events of the creation, so their number is part of its shape.
                definition = yamada.model.ComponentRegistry.current().sourceDefinition(component);
                [~, ~, settings, ~, supported] = yamada.source.PropertySettingSyntax.factory(statement, definition, "candidate");
                assert(supported, "yamada:SourceAnalysis:StructuralPatch", "An in-place edit needs a supported creation.");
                count = count + numel(settings);
            end
            shape = struct("Owner", owner, "Kind", kind, "Count", count);
        end

        function indices = mentioning(statements, name)
            % mentioning Return the positions in STATEMENTS whose text holds NAME as a whole identifier.
            arguments (Input)
                statements omal.SourceStatement
                name (1, 1) string
            end
            arguments (Output)
                indices (1, :) double
            end
            indices = zeros(1, 0);
            if isempty(statements), return, end
            matches = regexp([statements.Text], "(?<!\w)" + regexptranslate("escape", name) + "(?!\w)", "once");
            if ~iscell(matches), matches = {matches}; end
            indices = reshape(find(~cellfun(@isempty, matches)), 1, []);
        end
    end

    methods (Static, Access = ?yamada.source.AppSourceParser)
        function obj = fromParsed(source, statements, layout, offsets, trace)
            % fromParsed Retain the parser's completed analysis without compiling it again.
            arguments (Input)
                source string
                statements omal.SourceStatement
                layout (1, 1) struct
                offsets double
                trace (1, 1) struct
            end
            arguments (Output)
                obj (1, 1) yamada.source.SourceAnalysis
            end
            obj = yamada.source.SourceAnalysis();
            obj.Source = source;
            obj.Statements = statements;
            obj.indexStatements();
            obj.Layout = layout;
            obj.compileStatementFacts();
            obj.NameIndex = yamada.source.ComponentNameRewriter.index(source, statements);
            obj.TraceOffsets = sort(offsets);
            obj.Trace = trace;
            obj.HasTrace = true;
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
