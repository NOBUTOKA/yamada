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
        % The statement map last derived into this analysis, with the inputs it was derived from, until it is published.
        StatementMapMemo struct = struct([])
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
            % The events must visit statements of this analysis before any reader shares them.
            obj.assertExecution(result, "yamada:SourceAnalysis:IncompleteUpdate");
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
            mapping = zeros(1, numel(obj.Statements)); mapping(tags(tags > 0)) = find(tags > 0);
            addedPositions = zeros(1, numel(additions));
            addedPositions(-tags(tags < 0)) = find(tags < 0);
            trace = execution.Trace;
            previousTrace = trace; previousOwners = execution.Owners;
            beforeOrder = trace.Order;
            counts = execution.Counts;
            counts = counts + constructorDelta;
            % An insertion runs right after its anchor only when the anchor runs once and its method
            % goes on past it; the frame state, not the anchor's own certainty, says how certainly.
            insertionVisits = zeros(size(anchors));
            anchored = true;
            for index = 1:numel(anchors)
                if addedKinds(index) == "declaration", continue, end
                anchor = find(beforeOrder == anchors(index));
                if ~isscalar(anchor) || ~trace.Continues(anchor), anchored = false; break, end
                insertionVisits(index) = trace.Returns(anchor);
            end
            surviving = find(mapping(beforeOrder) > 0);
            % Each entry is one visit of an added statement; EXECUTABLE names its addition.
            executable = find(addedKinds ~= "declaration");
            insertionVisits = insertionVisits(executable);
            ranks = 1:numel(surviving) + numel(executable);
            traced = struct([]);
            if ~anchored
                % The statement before an insertion does not run it, as when an edit emptied the
                % method it returns to, so the edited source places it as the initialization runs it.
                [insertionVisits, traced, placed, visited] = yamada.source.SourceAnalysis.tracedInsertions( ...
                    statements, obj.TraceOffsets, batch, additions(addedKinds == "creation"), ...
                    mapping(beforeOrder(surviving)), surviving, addedPositions(executable));
                % An added statement of a method that runs more than once has a visit in every run.
                executable = executable(visited);
                ranks = [1:numel(surviving) placed];
            end
            visitKeys = [surviving insertionVisits];
            added = [false(size(surviving)) true(size(insertionVisits))];
            [~, order] = sortrows([visitKeys(:) added(:) ranks(:)], [1 2 3]);
            physical = [mapping(beforeOrder(surviving)) addedPositions(executable)];
            currentOrder = physical(order);
            certain = [trace.Certain(surviving) false(size(insertionVisits))]; certain = certain(order);
            continues = [trace.Continues(surviving) true(size(insertionVisits))]; continues = continues(order);
            frameCertain = [trace.FrameCertain(surviving) false(size(insertionVisits))]; frameCertain = frameCertain(order);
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
            % A trace of the edited source already knows where every call returns.
            if ~isempty(traced), returns = traced.Returns; end
            diagnostics = yamada.model.SourceLocationUpdate.relocateDiagnostics(trace.Diagnostics, batch);
            trace = struct("Order", currentOrder, "Certain", certain, "Returns", returns, "Diagnostics", diagnostics, ...
                "Continues", continues, "FrameCertain", frameCertain);
            analysis = yamada.source.SourceAnalysis();
            analysis.Source = batch.AfterText; analysis.Statements = statements;
            analysis.indexStatements();
            % The layout is compiled again from the edited statements; it needs no proof of what the edits left.
            analysis.Layout = yamada.source.ClassSourceLayout.analyze(statements);
            % An added statement runs as certainly as the frame state it follows, and only on a
            % straight line of its own block, as yamada.source.InitializationSourceAnalyzer.analyze
            % reads it; a trace of the edited source already read that for each added visit.
            if ~isempty(newPositions)
                if isempty(traced)
                    trace = yamada.source.InitializationSourceAnalyzer.completeContinuation( ...
                        trace, ~added(order), analysis.Layout);
                else
                    trace.Certain(newPositions) = traced.Certain;
                    trace.Continues(newPositions) = traced.Continues;
                    trace.FrameCertain(newPositions) = traced.FrameCertain;
                end
            end
            % An assignment or call writes settings only to a component an earlier visit created.
            names = obj.Facts.ComponentName(beforeOrder(surviving));
            for rename = mappings, names(names == rename.OldName) = rename.NewName; end
            names = [names addedOwner(executable)]; names = names(order);
            touched = unique(addedOwner(executable));
            currentCounts = yamada.source.SourceAnalysis.settledCounts( ...
                currentCounts, creation, names, touched, statements, trace);
            assignment = ~creation & currentCounts > 0;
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
                if current == 0, continue, end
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
            % Facts carry over only for statements whose text and line start the batch left, as for editor patches.
            assert(numel(addedOwner) == numel(addedPositions));
            analysis.compileStatementFacts(obj, batch);
            % A renamed component keeps the statements the parser attributed to it by inference. A statement
            % that names its owner was read from its text: it may name what no component has, as after Undo.
            beforeNames = analysis.Facts.ComponentName;
            for rename = mappings
                attributed = find(beforeNames == rename.OldName);
                inferred = arrayfun(@(index) yamada.source.SourceFormatting.statementOwner( ...
                    analysis.Statements(index).Text) == "", attributed);
                analysis.Facts.ComponentName(attributed(inferred)) = rename.NewName;
            end
            analysis.NameIndex = yamada.source.ComponentNameRewriter.projectIndex(obj.NameIndex, batch, mappings, strings(1, 0), strings(1, 0), obj);
            analysis.refreshCodeMask(obj, mapping);
            analysis.Trace = trace; analysis.HasTrace = true;
            [offsets, valid] = batch.mapSpanCells(arrayfun(@(offset) {omal.SourceSpan(offset, offset)}, obj.TraceOffsets));
            analysis.TraceOffsets = sort([cellfun(@(item) item.StartOffset, offsets(valid)) ...
                arrayfun(@(item) item.StartOffset, additions(addedKinds == "creation"))]);
            analysis.Execution = execution;
            analysis.projectMethodReferences(obj, mapping);
            % The projected trace holds only while no edit changes how the trace reads a statement.
            [grounded, reason] = obj.inheritsTrace(analysis, mapping, previousTrace, execution.Trace, previousOwners, execution.Owners, mappings);
            assert(grounded, "yamada:SourceLiteralTransaction:WiderProof", "%s", reason);
            execution.Trace.Diagnostics = obj.refreshCallDiagnostics(analysis, mapping, execution.Trace, execution.Owners);
            analysis.Trace = execution.Trace; analysis.Execution = execution;
            % The classifier reads this trace, so it must be the one a parse of the edited source reads.
            [confirmed, reason] = analysis.confirmsTrace(execution.Trace, mapping);
            assert(confirmed, "yamada:SourceLiteralTransaction:WiderProof", "%s", reason);
            analysis.assertConsistent();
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
            anchors = []; owners = strings(1, 0); kinds = strings(1, 0); counts = []; inferred = false(1, 0);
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
                    kind = "declaration"; implicit = false;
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
                            if strlength(owner) == 0
                                % History restores an implicit call together with the record that held it.
                                owner = yamada.source.AxesSettingPlacement.restoredImplicitOwner(document, names, statement);
                                implicit = strlength(owner) > 0;
                            end
                            component = document.getComponentByName(owner);
                            assert(any(names == owner) && ~isempty(component), "yamada:SourceAnalysis:StructuralPatch", ...
                                "A copied axes call needs an explicit inserted target.");
                            if implicit
                                methods = strings(1, 0);
                                if isfield(obj.Layout, "Methods"), methods = string({obj.Layout.Methods.Name}); end
                                call = yamada.source.AxesSettingPlacement.recognizeCall(statement, methods);
                                effects = yamada.source.AxesSettingPlacement.callEffects(call, component.Factory, true);
                                paths = effects.Paths;
                            else
                                paths = yamada.catalog.AxesSettingFunctionCatalog.match(forms, component.Factory, tokens, false);
                            end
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
                    owners(end + 1) = owner; kinds(end + 1) = kind; counts(end + 1) = count; inferred(end + 1) = implicit; %#ok<AGROW>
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
            % A restored implicit call belongs to the axes it targets, as the parser infers it.
            for position = find(inferred)
                analysis.recordInferredOwner(addedPositions(position), owners(position));
            end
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
            % Only declared names are members: a component created without a declaration reserves none.
            inserted = yamada.source.EditorSourceProjection.changedMembers(analysis, ...
                setdiff(1:numel(analysis.Statements), mapping(mapping > 0)));
            deleted = yamada.source.EditorSourceProjection.changedMembers(obj, find(mapping == 0));
            analysis.NameIndex = yamada.source.ComponentNameRewriter.projectIndex(obj.NameIndex, batch, ...
                struct("OldName", {}, "NewName", {}), inserted, deleted, obj);
            analysis.refreshCodeMask(obj, mapping);
            analysis.assertConsistent();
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
            % The layout is compiled again from the edited statements; it needs no proof of what the edits left.
            analysis.Layout = yamada.source.ClassSourceLayout.analyze(statements);
            if editorOwned
                mapping = yamada.source.EditorSourceProjection.statementMap(obj, analysis, batch);
                old = [string({obj.Layout.Methods.Name}) yamada.source.EditorSourceProjection.changedMembers(obj, find(mapping == 0))];
                current = [string({analysis.Layout.Methods.Name}) yamada.source.EditorSourceProjection.changedMembers(analysis, ...
                    setdiff(1:numel(analysis.Statements), mapping(mapping > 0)))];
                analysis.NameIndex = yamada.source.ComponentNameRewriter.projectIndex(obj.NameIndex, batch, ...
                    struct("OldName", {}, "NewName", {}), setdiff(current, old), setdiff(old, current), obj);
                analysis.refreshCodeMask(obj, mapping);
            else
                analysis.NameIndex = yamada.source.ComponentNameRewriter.index(batch.AfterText, statements);
            end
            if editorOwned, analysis.compileStatementFacts(obj, batch);
            else, analysis.compileStatementFacts(); end
            mapping = zeros(1, numel(obj.Statements));
            mapping(origin(origin > 0)) = find(origin > 0);
            analysis.projectMethodReferences(obj, mapping);
            % Source-bound trace/callback caches are rebuilt lazily from this exact lexical revision.
            analysis.assertConsistent();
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
            previous = obj.executionIndex();
            execution = yamada.source.EditorSourceProjection.execution(obj, analysis, batch, components);
            % The projected trace holds only while no edit changes how the trace reads a statement.
            mapping = yamada.source.EditorSourceProjection.statementMap(obj, analysis, batch);
            [grounded, reason] = obj.inheritsTrace(analysis, mapping, previous.Trace, execution.Trace, previous.Owners, execution.Owners);
            assert(grounded, "yamada:EditorSourceProjection:ChangedCall", "%s", reason);
            execution.Trace.Diagnostics = obj.refreshCallDiagnostics(analysis, mapping, execution.Trace, execution.Owners);
            analysis.rememberExecution(execution);
            analysis.Trace = analysis.Execution.Trace; analysis.HasTrace = true;
            owners = analysis.Execution.Owners;
            analysis.TraceOffsets = sort(arrayfun(@(item) item.Span.StartOffset, analysis.Statements(owners(owners > 0))));
            % The classifier reads this trace, so it must be the one a parse of the edited source reads.
            [confirmed, reason] = analysis.confirmsTrace(analysis.Trace, mapping);
            assert(confirmed, "yamada:EditorSourceProjection:ChangedCall", "%s", reason);
            analysis.assertTraced();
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
            [order, diagnostics, certain, returns, continues, frameCertain] = yamada.source.InitializationSourceAnalyzer.analyze( ...
                obj.Statements, obj.Layout, creationOffsets);
            trace = struct("Order", order, "Diagnostics", diagnostics, ...
                "Certain", certain, "Returns", returns, "Continues", continues, "FrameCertain", frameCertain);
            obj.Trace = trace;
            obj.TraceOffsets = creationOffsets;
            obj.HasTrace = true;
        end
    end

    methods (Access = ?yamada.model.DocumentModel)
        function markPublished(obj)
            % markPublished Freeze cached execution events once a document publishes this analysis.
            %   The statement map the update to this analysis derived is
            %   shared only while that update is prepared. Publication ends
            %   it, so the map, which holds the analysis before the update,
            %   is dropped: a published analysis keeps no earlier analysis
            %   alive beyond what the document's history holds.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
            end

            obj.Published = true;
            obj.StatementMapMemo = struct([]);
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
            [trace, projected, mapping] = yamada.source.SourceInitializationProjection.project(previous, obj, batch, previous.Trace, name);
            if ~projected, return, end
            % The classifier reads this trace, so a projection a parse would not read is analyzed afresh instead.
            obj.TraceOffsets = offsets;
            if ~obj.confirmsTrace(trace, mapping), projected = false; return, end
            obj.Trace = trace;
            obj.TraceOffsets = offsets;
            obj.HasTrace = true;
            obj.assertConsistent();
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

        function [grounded, reason] = inheritsTrace(obj, current, mapping, trace, projected, owners, currentOwners, renames)
            % inheritsTrace Return whether a trace of OBJ projected to CURRENT keeps the reading of every statement.
            %   MAPPING gives the statement of CURRENT each statement of OBJ
            %   corresponds to, or 0. TRACE is the trace of OBJ the projection
            %   started from, PROJECTED the trace projected to CURRENT, and
            %   OWNERS and CURRENTOWNERS the creation statements that key the
            %   trace before and after the edit.
            %   RENAMES maps renamed methods and components.
            %
            %   The trace reads a statement by its method, its straight-line
            %   certainty, and its role (yamada.source.InitializationSourceAnalyzer.role).
            %   A projection is grounded when every corresponding statement
            %   keeps its method and certainty, every statement of a traced
            %   method that the edit changed keeps its role or changes only
            %   between roles that leave the order alone, every one it added
            %   or removed has such a role, and every statement that names a
            %   method the edit added or removed keeps its role. The roles that
            %   leave the order alone are "", "creation", and a diagnostic,
            %   whose report refreshCallDiagnostics rebuilds. Statements of
            %   methods the trace never visits are read only once a traced
            %   statement calls them, which the roles cover.
            %
            %   A trace analyze stopped at its visit limit holds only the
            %   visits before the limit, so neither it nor a projection longer
            %   than the limit reads as a trace of the whole initialization.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                current (1, 1) yamada.source.SourceAnalysis
                mapping (1, :) double
                trace (1, 1) struct
                projected (1, 1) struct
                owners (1, :) double
                currentOwners (1, :) double
                renames struct = struct("OldName", {}, "NewName", {})
            end
            arguments (Output)
                grounded (1, 1) logical
                reason (1, 1) string
            end
            grounded = false;
            renamed = @(names) yamada.source.SourceAnalysis.renamed(names, renames);

            % Only a whole trace projects to a whole trace; analyze stops one past its visit limit.
            limit = yamada.source.InitializationSourceAnalyzer.visitLimit();
            if any(arrayfun(@(diagnostic) diagnostic.Code == "initialization-trace-limit", trace.Diagnostics)) || ...
                    numel(projected.Order) > limit
                reason = "The trace reaches the static visit limit.";
                return
            end

            % Every corresponding statement keeps its method and straight-line certainty.
            kept = find(mapping > 0);
            if ~isequal(renamed(obj.Layout.Owner(kept)), current.Layout.Owner(mapping(kept))) || ...
                    ~isequal(obj.Layout.StraightLine(kept), current.Layout.StraightLine(mapping(kept))) || ...
                    ~isequal(obj.Layout.Direct(kept), current.Layout.Direct(mapping(kept)))
                reason = "A kept statement changed its method or straight-line certainty.";
                return
            end
            oldCreation = false(1, numel(obj.Statements)); oldCreation(owners(owners > 0)) = true;
            newCreation = false(1, numel(current.Statements)); newCreation(currentOwners(currentOwners > 0)) = true;
            if ~isequal(oldCreation(kept), newCreation(mapping(kept)))
                reason = "A kept statement changed whether the trace reads it as a creation.";
                return
            end

            % Roles matter in the methods the trace visits, and in those a changed name may reach.
            traced = unique(obj.Layout.Owner(trace.Order));
            traced = traced(strlength(traced) > 0);
            same = false(size(mapping));
            if ~isempty(kept)
                same(kept) = string({obj.Statements(kept).Text}) == string({current.Statements(mapping(kept)).Text});
            end
            oldRole = @(index) yamada.source.SourceAnalysis.renamedRole( ...
                yamada.source.InitializationSourceAnalyzer.role(obj.Statements(index), obj.Layout, oldCreation(index)), renames);
            newRole = @(index) yamada.source.InitializationSourceAnalyzer.role( ...
                current.Statements(index), current.Layout, newCreation(index));
            inert = @(key) any(key == ["", "creation"]) || startsWith(key, "diagnostic:");
            for index = kept(~same(kept))
                before = oldRole(index); after = newRole(mapping(index));
                if any(traced == obj.Layout.Owner(index)) && before ~= after && ~(inert(before) && inert(after))
                    reason = "An edited statement changed its role from '" + before + "' to '" + after + "'.";
                    return
                end
            end
            for index = find(mapping == 0)
                if any(traced == obj.Layout.Owner(index)) && ~inert(oldRole(index))
                    reason = "A removed statement had the role '" + oldRole(index) + "'.";
                    return
                end
            end
            added = setdiff(1:numel(current.Statements), mapping(kept));
            for index = added
                if any(renamed(traced) == current.Layout.Owner(index)) && ~inert(newRole(index))
                    reason = "An added statement has the role '" + newRole(index) + "'.";
                    return
                end
            end

            % A statement that names a method the edit added or removed may call it now, or no longer.
            oldNames = renamed(unique([obj.Layout.InstanceNames string({obj.Layout.Methods.Name})]));
            newNames = unique([current.Layout.InstanceNames string({current.Layout.Methods.Name})]);
            for name = setxor(oldNames, newNames)
                for index = kept(same(kept))
                    if ~contains(obj.Statements(index).Text, name) && ~contains(current.Statements(mapping(index)).Text, name), continue, end
                    if oldRole(index) ~= newRole(mapping(index))
                        reason = "A statement naming the added or removed method '" + name + "' changed its role.";
                        return
                    end
                end
            end
            grounded = true;
            reason = "";
        end

        function refreshCodeMask(obj, previous, mapping)
            % refreshCodeMask Write the code mask of every statement an edit added or changed as a parse writes it.
            %   The mask holds each statement's code at its code offsets and
            %   its ending separator, and is blank elsewhere except at line
            %   breaks, so the mask of a statement depends on that statement
            %   alone. MAPPING gives the statement of OBJ each statement of
            %   PREVIOUS corresponds to. A statement whose counterpart has the
            %   same text and code offsets relative to its start keeps the
            %   mask the projection moved with it.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                previous (1, 1) yamada.source.SourceAnalysis
                mapping (1, :) double
            end
            kept = obj.keptStatements(previous, mapping);
            text = char(obj.Source);
            code = obj.NameIndex.Code;
            for statement = obj.Statements(~kept)
                range = statement.Span.StartOffset:statement.Span.EndOffset;
                breaks = text(range) == newline | text(range) == char(13);
                segment = repmat(' ', 1, numel(range)); segment(breaks) = text(range(breaks));
                code(range) = segment;
                if ~isempty(statement.CodeOffsets)
                    code(statement.CodeOffsets) = yamada.source.ComponentNameRewriter.statementMask(statement);
                end
                if statement.Terminated, code(statement.Span.EndOffset) = text(statement.Span.EndOffset); end
                code(range(breaks)) = text(range(breaks));
            end
            obj.NameIndex.Code = code;
            obj.refreshDocumentationMask(previous, mapping, kept);
        end

        function kept = keptStatements(obj, previous, mapping)
            % keptStatements Mark the statements whose counterpart in PREVIOUS has the same text and code offsets relative to its start.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                previous (1, 1) yamada.source.SourceAnalysis
                mapping (1, :) double
            end
            arguments (Output)
                kept (1, :) logical
            end
            kept = false(1, numel(obj.Statements));
            for index = find(mapping > 0)
                before = previous.Statements(index); after = obj.Statements(mapping(index));
                kept(mapping(index)) = before.Text == after.Text && before.Terminated == after.Terminated && ...
                    isequal(before.CodeOffsets - before.Span.StartOffset, after.CodeOffsets - after.Span.StartOffset);
            end
        end

        function refreshDocumentationMask(obj, previous, mapping, kept)
            % refreshDocumentationMask Write the help mask around every edited statement as a parse writes it.
            %   Help is read from the comment lines between a statement and
            %   its neighbors: after a class or function header, before a
            %   property declaration, or at the end of the declaration's line.
            %   Whether a comment is help therefore depends on the statements
            %   on both sides of it. Each statement that is not KEPT, and each
            %   neighbor of a statement the edit removed, opens a window from
            %   the statement before it to the statement after it, and the
            %   mask of every window is read again from the statements in it.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                previous (1, 1) yamada.source.SourceAnalysis
                mapping (1, :) double
                kept (1, :) logical
            end
            count = numel(obj.Statements);
            if count == 0, return, end
            affected = find(~kept);
            % A removed statement leaves a gap between the kept statements around it.
            for index = find(mapping == 0)
                before = find(mapping(1:index - 1) > 0, 1, "last");
                after = index + find(mapping(index + 1:end) > 0, 1);
                if ~isempty(before), affected(end + 1) = mapping(before); end %#ok<AGROW>
                if ~isempty(after), affected(end + 1) = mapping(after); end %#ok<AGROW>
            end
            if isempty(affected), return, end
            inWindow = false(1, count);
            for index = unique(affected)
                inWindow(max(1, index - 1):min(count, index + 1)) = true;
            end

            % Read the help of the window statements once, and keep it only inside their windows.
            text = char(obj.Source);
            help = yamada.source.ComponentNameRewriter.documentationMask(obj.Source, obj.Statements(inWindow));
            documentation = obj.NameIndex.Documentation;
            feeds = [0 find(text == newline) numel(text) + 1];
            edges = diff([false inWindow false]);
            for window = [find(edges == 1); find(edges == -1) - 1]
                first = obj.Statements(window(1)).Span.StartOffset;
                last = obj.Statements(window(2)).Span.EndOffset;
                first = feeds(find(feeds < first, 1, "last")) + 1;
                last = feeds(find(feeds > last, 1)) - 1;
                documentation(first:last) = help(first:last);
            end
            obj.NameIndex.Documentation = documentation;
        end

        function diagnostics = refreshCallDiagnostics(obj, current, mapping, trace, currentOwners)
            % refreshCallDiagnostics Report the unfollowed calls of a projected trace as a trace read anew would.
            %   TRACE is the trace of CURRENT projected from OBJ, with the
            %   diagnostics of OBJ moved by the edit. Each statement TRACE
            %   visits that the edit added or changed loses the call reports
            %   moved into it and gets the report its role gives. A followed
            %   call keeps a moved report, which says the call is recursive,
            %   because inheritsTrace proved its role unchanged. Reports are
            %   then ordered by the first visit of their statements, as
            %   yamada.source.InitializationSourceAnalyzer.analyze emits them.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                current (1, 1) yamada.source.SourceAnalysis
                mapping (1, :) double
                trace (1, 1) struct
                currentOwners (1, :) double
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
            end
            code = "unresolved-initialization-call";
            creation = false(1, numel(current.Statements)); creation(currentOwners(currentOwners > 0)) = true;
            unchanged = false(1, numel(current.Statements));
            for index = find(mapping > 0)
                if obj.Statements(index).Text == current.Statements(mapping(index)).Text, unchanged(mapping(index)) = true; end
            end
            diagnostics = reshape(trace.Diagnostics, 1, []);
            starts = arrayfun(@(item) yamada.source.SourceAnalysis.spanStart(item.SourceSpan), diagnostics);
            codes = strings(1, numel(diagnostics));
            for position = 1:numel(diagnostics), codes(position) = diagnostics(position).Code; end

            % Report each added or changed visited statement as its role reads.
            visited = unique(trace.Order);
            for index = visited(~unchanged(visited))
                span = current.Statements(index).Span;
                inside = codes == code & starts >= span.StartOffset & starts <= span.EndOffset;
                moved = diagnostics(inside);
                diagnostics(inside) = []; starts(inside) = []; codes(inside) = [];
                key = yamada.source.InitializationSourceAnalyzer.role(current.Statements(index), current.Layout, creation(index));
                message = "";
                if startsWith(key, "diagnostic:")
                    message = extractAfter(key, "diagnostic:");
                elseif startsWith(key, "call:")
                    message = extractAfter(key, "|");
                    if strlength(message) == 0 && ~isempty(moved), message = moved(1).Message; end
                end
                if strlength(message) == 0, continue, end
                diagnostics(end + 1) = yamada.model.Diagnostic(code, "warning", message, "", span); %#ok<AGROW>
                starts(end + 1) = span.StartOffset; codes(end + 1) = code; %#ok<AGROW>
            end

            % Order the reports as the trace emits them: before any visit, then by first visit.
            [~, first] = unique(trace.Order, "first");
            firstVisit = inf(1, numel(current.Statements)); firstVisit(unique(trace.Order)) = first;
            keys = zeros(size(diagnostics));
            for position = find(isfinite(starts))
                statement = find(current.StatementStarts <= starts(position) & current.StatementEnds >= starts(position), 1);
                keys(position) = inf;
                if ~isempty(statement), keys(position) = firstVisit(statement); end
                if diagnostics(position).Code == "initialization-trace-limit", keys(position) = inf; end
            end
            [~, order] = sort(keys);
            diagnostics = diagnostics(order);
        end

        function [confirmed, reason] = confirmsTrace(obj, trace, mapping)
            % confirmsTrace Return whether TRACE is the trace a parse of OBJ reads with its trace offsets.
            %   MAPPING gives the statement of OBJ each statement before the
            %   edit corresponds to, or 0. An edit that keeps every statement
            %   in place, one to one, changes no statement's method, block,
            %   or role, which inheritsTrace proved, so the analysis would
            %   repeat the projected trace. Any other edit adds, removes, or
            %   moves statements, so the projection is compared with the
            %   trace yamada.source.InitializationSourceAnalyzer.analyze
            %   reads from the edited statements: the visits, their
            %   certainty, their returns, the frame state each leaves, and
            %   the call diagnostics.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                trace (1, 1) struct
                mapping (1, :) double
            end
            arguments (Output)
                confirmed (1, 1) logical
                reason (1, 1) string
            end
            confirmed = true; reason = "";
            if isequal(mapping, 1:numel(obj.Statements)), return, end

            % Read the edited statements as a parse reads them with the same creations.
            [order, diagnostics, certain, returns, continues, frameCertain] = yamada.source.InitializationSourceAnalyzer.analyze( ...
                obj.Statements, obj.Layout, obj.TraceOffsets);
            key = @yamada.source.SourceAnalysis.diagnosticKeys;
            if ~isequal(double(trace.Order(:)'), double(order(:)'))
                confirmed = false; reason = "The projected trace visits other statements than the edited source runs.";
            elseif ~isequal(logical(trace.Certain(:)'), logical(certain(:)'))
                confirmed = false; reason = "The projected trace reads another execution certainty than the edited source has.";
            elseif ~isequal(double(trace.Returns(:)'), double(returns(:)'))
                confirmed = false; reason = "The projected trace returns from calls elsewhere than the edited source does.";
            elseif ~isequal(logical(trace.Continues(:)'), logical(continues(:)')) || ...
                    ~isequal(logical(trace.FrameCertain(:)'), logical(frameCertain(:)'))
                confirmed = false; reason = "The projected trace continues its methods otherwise than the edited source does.";
            elseif ~isequal(key(trace.Diagnostics), key(diagnostics))
                confirmed = false; reason = "The projected trace reports other initialization calls than the edited source has.";
            end
        end

        function assertTraced(obj)
            % assertTraced Require the trace an editor projection attached to key existing statements.
            %   withEditorPatches calls it last. withPatches checked the
            %   statements, layout, facts, and name masks of the analysis,
            %   and nothing it calls afterwards writes them;
            %   rememberExecution checked the execution index and its
            %   trace, which the trace is then set to. Only the trace
            %   offsets are left to check.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
            end
            assert(all(ismember(obj.TraceOffsets, obj.StatementStarts)), "yamada:SourceAnalysis:IncompleteUpdate", ...
                "The trace is keyed by a position that starts no statement.");
        end

        function assertConsistent(obj)
            % assertConsistent Require every maintained input of this analysis to describe its exact source.
            %   Each statement's code must read as the source between its code
            %   offsets, the statements must be in source order without
            %   overlap, and the layout, facts, and name masks must have one
            %   entry per statement or character. A retained trace or
            %   execution index must visit existing statements. An update
            %   that leaves any of them incomplete raises
            %   yamada:SourceAnalysis:IncompleteUpdate rather than publish it.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
            end
            id = "yamada:SourceAnalysis:IncompleteUpdate";
            count = numel(obj.Statements);
            length = strlength(obj.Source);

            % Statements read as the source in their ranges, in order and without overlap.
            if count > 0
                spans = [obj.Statements.Span];
                assert(isequal(obj.StatementStarts, [spans.StartOffset]) && isequal(obj.StatementEnds, [spans.EndOffset]) && ...
                    all(obj.StatementStarts >= 1) && all(obj.StatementEnds <= length) && ...
                    all(obj.StatementStarts(2:end) > obj.StatementEnds(1:end - 1)), id, ...
                    "Statement ranges do not lie in order within the source.");
                % Text is the code at its offsets, where a continuation reads as spaces.
                text = char(obj.Source);
                for statement = obj.Statements
                    offsets = statement.CodeOffsets; code = char(statement.Text);
                    read = text(offsets);
                    assert(numel(offsets) == numel(code) && all(diff(offsets) > 0) && ...
                        (isempty(offsets) || (offsets(1) >= statement.Span.StartOffset && offsets(end) <= statement.Span.EndOffset)) && ...
                        all(read == code | code == ' '), id, ...
                        "The statement '%s' does not read as the source in its range.", statement.Text);
                end
            end

            % Layout and facts hold one entry per statement, and name masks one per character.
            layout = obj.Layout;
            assert(isfield(layout, "Owner") && numel(layout.Owner) == count && numel(layout.Direct) == count && ...
                numel(layout.StraightLine) == count, id, "The layout does not cover every statement.");
            facts = obj.Facts;
            for field = ["Structural", "SafeLocal", "ComponentName", "AnchorOffset", "Indent"]
                assert(isfield(facts, field) && numel(facts.(field)) == count, id, "The statement facts do not cover every statement.");
            end
            if isfield(obj.NameIndex, "Code")
                assert(numel(obj.NameIndex.Code) == length && numel(obj.NameIndex.Documentation) == length, id, ...
                    "The name masks do not cover the source.");
            end

            % A retained trace and execution index visit existing statements and agree.
            if obj.HasTrace
                obj.assertTrace(obj.Trace, id);
                assert(all(ismember(obj.TraceOffsets, obj.StatementStarts)), id, "The trace is keyed by a position that starts no statement.");
            end
            if ~isempty(fieldnames(obj.Execution))
                obj.assertExecution(obj.Execution, id);
            end
        end

        function assertTrace(obj, trace, id)
            % assertTrace Require an initialization trace to visit existing statements with complete fields.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                trace (1, 1) struct
                id (1, 1) string
            end
            count = numel(trace.Order);
            assert(numel(trace.Certain) == count && numel(trace.Returns) == count && ...
                isfield(trace, "Continues") && isfield(trace, "FrameCertain") && ...
                numel(trace.Continues) == count && numel(trace.FrameCertain) == count && ...
                all(trace.Order >= 1 & trace.Order <= numel(obj.Statements)) && ...
                all(trace.Returns >= 1:count & trace.Returns <= count), id, ...
                "The initialization trace visits a statement that does not exist.");
        end

        function assertExecution(obj, execution, id)
            % assertExecution Require an execution index to describe visits of this analysis.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                execution (1, 1) struct
                id (1, 1) string
            end
            obj.assertTrace(execution.Trace, id);
            count = numel(execution.Trace.Order);
            assert(numel(execution.Creation) == count && numel(execution.Assignment) == count && ...
                numel(execution.Counts) == count && all(execution.Owners >= 0 & execution.Owners <= numel(obj.Statements)), id, ...
                "The execution index does not cover every visit.");
            if obj.HasTrace, assert(isequaln(execution.Trace, obj.Trace), id, "The execution index follows another trace."); end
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
                olds = find(mapping > 0 & valid);
                currents = mapping(olds);
                % A rewritten value token keeps a target the parser inferred for its call.
                inferred(currents) = previous.Facts.ComponentName(olds);
                same = string({previous.Statements(olds).Text}) == string({obj.Statements(currents).Text});
                keep = same & ~prefixEdited(olds);
                olds = olds(keep); currents = currents(keep);
                for field = ["Structural", "SafeLocal", "ComponentName", "Indent"]
                    facts.(field)(currents) = previous.Facts.(field)(olds);
                end
                kept = [anchors{olds}];
                if ~isempty(kept), facts.AnchorOffset(currents) = [kept.StartOffset]; end
                refresh(currents) = false;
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

    methods (Access = ?yamada.validation.ShadowVerification)
        function labels = differencesFrom(obj, reference, execution)
            % differencesFrom Name every input in which this analysis differs from REFERENCE, a parse of the same text.
            %   The comparison covers what later stages read: the source,
            %   each statement's text, range, code offsets, blocks, and form,
            %   the layout, the statement facts, the name masks, and each
            %   cached method reference set. The trace, its keys, and the
            %   execution index are compared when this analysis holds them;
            %   otherwise they are computed on demand by the same functions a
            %   parse runs. EXECUTION is the execution index of the parse. An
            %   empty result means no later stage can tell the two analyses apart.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                reference (1, 1) yamada.source.SourceAnalysis
                execution (1, 1) struct
            end
            arguments (Output)
                labels (1, :) string
            end
            labels = strings(1, 0);
            if obj.Source ~= reference.Source, labels(end + 1) = "source"; return, end
            if ~isequaln(yamada.source.SourceAnalysis.statementValues(obj.Statements), ...
                    yamada.source.SourceAnalysis.statementValues(reference.Statements))
                labels(end + 1) = "statements"; return
            end
            if ~isequaln(obj.Layout, reference.Layout), labels(end + 1) = "layout"; end
            for field = reshape(string(fieldnames(reference.Facts)), 1, [])
                if ~isfield(obj.Facts, field) || ~isequaln(obj.Facts.(field), reference.Facts.(field))
                    labels(end + 1) = "facts." + field; %#ok<AGROW>
                end
            end
            % Members are read only as a set of reserved names, so their order and repeats do not matter.
            for field = reshape(string(fieldnames(reference.NameIndex)), 1, [])
                live = []; if isfield(obj.NameIndex, field), live = obj.NameIndex.(field); end
                parsed = reference.NameIndex.(field);
                if field == "Members", live = unique(live); parsed = unique(parsed); end
                if isequaln(live, parsed), continue, end
                label = "name index." + field;
                if ischar(live) && ischar(parsed) && numel(live) == numel(parsed)
                    at = find(live ~= parsed, 1);
                    window = max(1, at - 20):min(numel(live), at + 20);
                    label = label + " at " + at + " ('" + string(live(window)) + "' vs '" + string(parsed(window)) + "')";
                end
                labels(end + 1) = label; %#ok<AGROW>
            end
            if numEntries(obj.MethodReferences) > 0
                for name = reshape(keys(obj.MethodReferences), 1, [])
                    if ~isequal(obj.MethodReferences{name}, yamada.source.SourceAnalysis.mentioning(reference.Statements, name))
                        labels(end + 1) = "method references of " + name; %#ok<AGROW>
                    end
                end
            end

            % A retained trace and execution index must equal those of the parse.
            if obj.HasTrace
                if ~reference.HasTrace
                    labels(end + 1) = "trace (the parse holds none)";
                else
                    if ~isequal(obj.TraceOffsets, reference.TraceOffsets), labels(end + 1) = "trace keys"; end
                    if ~isequaln(yamada.source.SourceAnalysis.traceValue(obj.Trace), yamada.source.SourceAnalysis.traceValue(reference.Trace))
                        labels(end + 1) = "trace";
                    end
                end
            end
            if ~isempty(fieldnames(obj.Execution))
                for field = reshape(string(fieldnames(execution)), 1, [])
                    live = obj.Execution.(field); parsed = execution.(field);
                    if field == "Trace"
                        live = yamada.source.SourceAnalysis.traceValue(live); parsed = yamada.source.SourceAnalysis.traceValue(parsed);
                    elseif field == "Owners"
                        % Owners follow the component order of the document that indexed them.
                        live = sort(live); parsed = sort(parsed);
                    end
                    if isequaln(live, parsed), continue, end
                    label = "execution." + field;
                    if isnumeric(live) && isnumeric(parsed) && numel(live) + numel(parsed) <= 40
                        label = label + " (" + mat2str(live) + " vs " + mat2str(parsed) + ")";
                    end
                    labels(end + 1) = label; %#ok<AGROW>
                end
            end
        end
    end

    methods (Access = ?yamada.source.EditorSourceProjection)
        function mapping = recallStatementMap(obj, before, batch, derive)
            % recallStatementMap Return the statement map from BEFORE through BATCH to this analysis, derived once.
            %   The map is a value of its inputs: the statements of BEFORE,
            %   the batch, and the statements of this analysis. It is
            %   derived by DERIVE the first time and returned again while
            %   all three read the same, so every reader of one update
            %   shares the same map and its rules for ambiguous ranges.
            %   A published analysis does not remember it: markPublished
            %   drops it with the analysis before the update, nothing is
            %   remembered after publication, and a later reader derives
            %   it again.
            arguments (Input)
                obj (1, 1) yamada.source.SourceAnalysis
                before (1, 1) yamada.source.SourceAnalysis
                batch (1, 1) yamada.source.SourcePatchBatch
                derive (1, 1) function_handle
            end
            arguments (Output)
                mapping (1, :) double
            end
            memo = obj.StatementMapMemo;
            if ~isempty(memo) && memo.Before == before && isequal(memo.BeforeStarts, before.StatementStarts) && ...
                    isequal(memo.BeforeEnds, before.StatementEnds) && isequal(memo.Starts, obj.StatementStarts) && ...
                    isequal(memo.Ends, obj.StatementEnds) && isequal(memo.Batch, batch)
                mapping = memo.Mapping; return
            end
            mapping = derive();
            if obj.Published, return, end
            obj.StatementMapMemo = struct("Before", before, "BeforeStarts", before.StatementStarts, ...
                "BeforeEnds", before.StatementEnds, "Starts", obj.StatementStarts, "Ends", obj.StatementEnds, ...
                "Batch", batch, "Mapping", mapping);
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
        function counts = settledCounts(counts, creation, names, touched, statements, trace)
            % settledCounts Count the settings each visit writes, as the parser counts them, after an edit placed visits.
            %   COUNTS holds what each visit writes once its component exists.
            %   CREATION marks the creation visits of recognized components,
            %   and NAMES the component each visit configures. Only visits of
            %   TOUCHED components can change, because the edit neither adds
            %   nor moves a statement of any other component. A visit before
            %   the creation of its component writes nothing, an assignment
            %   after it writes one setting, and a call writes only when it
            %   certainly runs and runs once.
            arguments (Input)
                counts (1, :) double
                creation (1, :) logical
                names (1, :) string
                touched (1, :) string
                statements omal.SourceStatement
                trace (1, 1) struct
            end
            arguments (Output)
                counts (1, :) double
            end
            for name = touched(strlength(touched) > 0)
                created = false;
                for visit = find(names == name)
                    if creation(visit), created = true; continue, end
                    index = trace.Order(visit);
                    direct = strlength(yamada.source.ComponentReference.propertyTargetText(statements(index).Text)) > 0;
                    if ~created || (~direct && ~(trace.Certain(visit) && nnz(trace.Order == index) == 1))
                        counts(visit) = 0;
                    elseif direct
                        counts(visit) = 1;
                    end
                end
            end
        end

        function [keys, states, placed, visited] = tracedInsertions(statements, traceOffsets, batch, creations, survivingStatements, survivingVisits, addedStatements)
            % tracedInsertions Place added statements where the edited initialization runs them.
            %   The edited STATEMENTS are traced with the creations the edit
            %   keeps (TRACEOFFSETS carried by BATCH) and adds (CREATIONS).
            %   SURVIVINGVISITS are the visits before the edit whose statements,
            %   SURVIVINGSTATEMENTS after it, survive, in their order. Each of
            %   ADDEDSTATEMENTS has one entry per visit, in execution order.
            %   VISITED names the statement by its position in
            %   ADDEDSTATEMENTS, and KEYS the surviving visit it runs after,
            %   or 0 before all of them. STATES holds the Certain execution
            %   of the visit and the Continues and FrameCertain state it
            %   leaves its method in, with the Returns of every edited visit.
            %   PLACED is the position of the visit among the edited visits.
            %   The surviving visits must run in the same order, and each
            %   added statement at least once, or the edit needs a wider
            %   proof.
            arguments (Input)
                statements omal.SourceStatement
                traceOffsets double
                batch (1, 1) yamada.source.SourcePatchBatch
                creations omal.SourceSpan
                survivingStatements (1, :) double
                survivingVisits (1, :) double
                addedStatements (1, :) double
            end
            arguments (Output)
                keys (1, :) double
                states (1, 1) struct
                placed (1, :) double
                visited (1, :) double
            end
            % Trace the edited statements with the creations the edit keeps and adds.
            [offsets, valid] = batch.mapSpanCells(arrayfun(@(offset) {omal.SourceSpan(offset, offset)}, traceOffsets));
            offsets = sort([cellfun(@(item) item.StartOffset, offsets(valid)) arrayfun(@(item) item.StartOffset, creations)]);
            layout = yamada.source.ClassSourceLayout.analyze(statements);
            [order, ~, visitCertain, visitReturns, visitContinues, visitFrameCertain] = ...
                yamada.source.InitializationSourceAnalyzer.analyze(statements, layout, offsets);

            % Walk the edited visits, matching the surviving ones in order.
            keys = zeros(1, 0); placed = zeros(1, 0); visited = zeros(1, 0);
            states = struct("Certain", false(1, 0), "Continues", false(1, 0), "FrameCertain", false(1, 0), "Returns", visitReturns);
            next = 1; last = 0;
            for visit = 1:numel(order)
                if next <= numel(survivingStatements) && order(visit) == survivingStatements(next)
                    last = survivingVisits(next); next = next + 1;
                    continue
                end
                position = find(addedStatements == order(visit));
                assert(isscalar(position), "yamada:SourceLiteralTransaction:WiderProof", ...
                    "The edited initialization runs a statement the edit neither kept nor added.");
                visited(end + 1) = position; keys(end + 1) = last; placed(end + 1) = visit; %#ok<AGROW>
                states.Certain(end + 1) = visitCertain(visit); states.Continues(end + 1) = visitContinues(visit);
                states.FrameCertain(end + 1) = visitFrameCertain(visit);
            end
            assert(next > numel(survivingStatements) && numel(unique(visited)) == numel(addedStatements), "yamada:SourceLiteralTransaction:WiderProof", ...
                "The edited initialization runs the kept or added statements in another order.");
        end

        function keys = diagnosticKeys(diagnostics)
            % diagnosticKeys Return the code, message, and span of each diagnostic as sorted comparable text.
            arguments (Input)
                diagnostics yamada.model.Diagnostic
            end
            arguments (Output)
                keys (1, :) string
            end
            keys = strings(1, numel(diagnostics));
            for index = 1:numel(diagnostics)
                span = diagnostics(index).SourceSpan; offsets = "";
                if ~isempty(span), offsets = span.StartOffset + ":" + span.EndOffset; end
                keys(index) = diagnostics(index).Code + "|" + diagnostics(index).Message + "|" + offsets;
            end
            keys = sort(keys);
        end

        function values = statementValues(statements)
            % statementValues Return the text, range, code offsets, blocks, and form of each statement as plain values.
            arguments (Input)
                statements omal.SourceStatement
            end
            arguments (Output)
                values (1, :) struct
            end
            values = struct("Text", {}, "Start", {}, "End", {}, "CodeOffsets", {}, "Blocks", {}, ...
                "CommandStart", {}, "Terminated", {}, "Attached", {});
            for statement = reshape(statements, 1, [])
                values(end + 1) = struct("Text", statement.Text, "Start", statement.Span.StartOffset, ...
                    "End", statement.Span.EndOffset, "CodeOffsets", statement.CodeOffsets, "Blocks", {statement.Blocks}, ...
                    "CommandStart", statement.CommandStart, "Terminated", statement.Terminated, ...
                    "Attached", statement.Attached); %#ok<AGROW>
            end
        end

        function value = traceValue(trace)
            % traceValue Return an initialization trace with its diagnostics as plain values.
            arguments (Input)
                trace (1, 1) struct
            end
            arguments (Output)
                value (1, 1) struct
            end
            value = trace;
            diagnostics = struct("Code", {}, "Message", {}, "Start", {}, "End", {});
            for diagnostic = reshape(trace.Diagnostics, 1, [])
                start = NaN; finish = NaN;
                if ~isempty(diagnostic.SourceSpan), start = diagnostic.SourceSpan.StartOffset; finish = diagnostic.SourceSpan.EndOffset; end
                diagnostics(end + 1) = struct("Code", diagnostic.Code, "Message", diagnostic.Message, ...
                    "Start", start, "End", finish); %#ok<AGROW>
            end
            value.Diagnostics = diagnostics;
        end

        function start = spanStart(span)
            % spanStart Return the start of an optional source span, or NaN when it is empty.
            arguments (Input)
                span omal.SourceSpan
            end
            arguments (Output)
                start (1, 1) double
            end
            start = NaN;
            if ~isempty(span), start = span.StartOffset; end
        end

        function names = renamed(names, renames)
            % renamed Apply the method renames of one edit to method names before it.
            arguments (Input)
                names string
                renames struct
            end
            arguments (Output)
                names string
            end
            if ~isfield(renames, "Kind"), return, end
            before = names;
            for rename = reshape(renames, 1, [])
                if rename.Kind == "method", names(before == rename.OldName) = rename.NewName; end
            end
        end

        function key = renamedRole(key, renames)
            % renamedRole Apply the method renames of one edit to the call target a role names.
            arguments (Input)
                key (1, 1) string
                renames struct
            end
            arguments (Output)
                key (1, 1) string
            end
            if ~startsWith(key, "call:"), return, end
            parts = split(extractAfter(key, "call:"), "|");
            target = yamada.source.SourceAnalysis.renamed(parts(1), renames);
            key = "call:" + target + "|" + strjoin(parts(2:end), "|");
        end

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
