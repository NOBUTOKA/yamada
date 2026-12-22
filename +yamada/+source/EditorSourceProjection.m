classdef EditorSourceProjection
    % EditorSourceProjection Project editor-owned syntax changes through existing method and call indexes.
    %   Only inserted method fragments and new factory/assignment tokens are
    %   interpreted. Existing call expansions and unaffected scopes stay intact.
    methods (Static)
        function mapping = statementMap(before, after, batch)
            % statementMap Join surviving statement ranges without comparing or parsing their bodies.
            %   AFTER derives the map once for its inputs and returns it to
            %   every later reader of the same update.
            arguments (Input)
                before (1, 1) yamada.source.SourceAnalysis
                after (1, 1) yamada.source.SourceAnalysis
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                mapping (1, :) double
            end
            mapping = after.recallStatementMap(before, batch, ...
                @() yamada.source.EditorSourceProjection.deriveStatementMap(before, after, batch));
        end

        function names = changedMembers(analysis, positions)
            % changedMembers Read only changed class property declarations outside method bodies.
            arguments (Input)
                analysis (1, 1) yamada.source.SourceAnalysis
                positions (1, :) double
            end
            arguments (Output)
                names (1, :) string
            end
            names = strings(1, 0);
            for index = positions
                if analysis.Layout.Owner(index) ~= "", continue, end
                token = regexp(analysis.Statements(index).Text, '^(\w+)(?:\s+[A-Za-z]\w*(?:\.\w+)*|$)', 'tokens', 'once');
                if ~isempty(token) && isvarname(token{1}) && ~iskeyword(token{1})
                    names(end + 1) = string(token{1}); %#ok<AGROW>
                end
            end
        end

        function execution = execution(before, after, batch, components)
            % execution Reuse established call expansions and count only changed owned source events.
            arguments (Input)
                before (1, 1) yamada.source.SourceAnalysis
                after (1, 1) yamada.source.SourceAnalysis
                batch (1, 1) yamada.source.SourcePatchBatch
                components yamada.model.ComponentRecord
            end
            arguments (Output)
                execution (1, 1) struct
            end
            registry = yamada.model.ComponentRegistry.current();
            previous = before.executionIndex(); trace = previous.Trace;
            mapping = yamada.source.EditorSourceProjection.statementMap(before, after, batch);
            assert(~isempty(trace.Order), "yamada:EditorSourceProjection:MissingTrace", "Editor publication requires a loaded initialization trace.");
            calls = yamada.source.EditorSourceProjection.addedCalls(after, mapping, components);
            projected = yamada.source.EditorSourceProjection.frame(before, after, mapping, trace, 1, numel(trace.Order), true, calls);
            diagnostics = yamada.model.SourceLocationUpdate.relocateDiagnostics(trace.Diagnostics, batch);
            current = struct("Order", projected.Order, "Certain", projected.Certain, ...
                "Returns", projected.Returns, "Diagnostics", diagnostics, ...
                "Continues", true(size(projected.Order)), "FrameCertain", false(size(projected.Order)));
            % Kept visits leave their methods as before; an added assignment leaves the state it found.
            kept = projected.OldRows > 0;
            current.Continues(kept) = trace.Continues(projected.OldRows(kept));
            current.FrameCertain(kept) = trace.FrameCertain(projected.OldRows(kept));
            current = yamada.source.InitializationSourceAnalyzer.completeContinuation(current, kept, after.Layout);
            count = numel(current.Order); counts = zeros(1, count);
            creation = zeros(1, count); assignment = zeros(1, count); owners = zeros(1, numel(components));
            creationCounts = zeros(size(owners));
            added = setdiff(unique(current.Order), mapping(mapping > 0));
            for index = 1:numel(components)
                component = components(index); [span, valid] = batch.mapSpan(component.SourceSpans.Creation);
                statement = [];
                if valid && ~isempty(span), statement = after.statementIndices(span); end
                if ~isscalar(statement) && ~isempty(component.SourceSpans.Creation)
                    old = before.statementIndices(component.SourceSpans.Creation);
                    if isscalar(old) && mapping(old) > 0, statement = mapping(old); end
                end
                if ~isscalar(statement)
                    for position = added
                        if yamada.source.ComponentReference.creationTargetText(after.Statements(position).Text) == component.Name
                            statement = position; break
                        end
                    end
                end
                if isempty(statement) && isempty(component.SourceSpans.Creation), continue, end
                assert(isscalar(statement), "yamada:EditorSourceProjection:MissingFactory", "Every retained factory needs a current indexed occurrence.");
                owners(index) = statement;
                old = find(mapping == statement, 1);
                if ~isempty(old) && before.Statements(old).Text == after.Statements(statement).Text
                    creationCounts(index) = yamada.source.VisitSettings.perCreation(component);
                else
                    definition = registry.sourceDefinition(component);
                    [~, ~, settings, ~, supported] = yamada.source.PropertySettingSyntax.factory(after.Statements(statement), definition, "editor");
                    assert(supported); creationCounts(index) = numel(settings);
                end
            end
            % As in a parse, only a visit after the creation of its component writes settings of it.
            names = string({components.Name}); sequence = 0; created = strings(1, 0);
            for visit = 1:count
                statement = current.Order(visit); owner = find(owners == statement, 1);
                if ~isempty(owner)
                    counts(visit) = 1 + creationCounts(owner); creation(visit) = sequence + 1;
                    created(end + 1) = names(owner); %#ok<AGROW>
                elseif any(created == after.Facts.ComponentName(statement))
                    old = projected.OldRows(visit);
                    if old > 0 && previous.Assignment(old) > 0
                        counts(visit) = previous.Counts(old);
                    elseif calls.Counts(statement) > 0
                        % A new reviewed call records one event per catalogued effect when it certainly runs once.
                        if current.Certain(visit) && nnz(current.Order == statement) == 1, counts(visit) = calls.Counts(statement); end
                    elseif strlength(yamada.source.ComponentReference.propertyTargetText(after.Statements(statement).Text)) > 0
                        counts(visit) = 1;
                    end
                    if counts(visit) > 0, assignment(visit) = sequence + 1; end
                end
                sequence = sequence + counts(visit);
            end
            sequenceMap = zeros(1, sum(previous.Counts));
            for visit = find(projected.OldRows > 0)
                old = projected.OldRows(visit); first = max(previous.Creation(old), previous.Assignment(old));
                target = max(creation(visit), assignment(visit));
                if first == 0 || target == 0, continue, end
                length = min(previous.Counts(old), counts(visit));
                sequenceMap(first:first + length - 1) = target + (0:length - 1);
            end
            [uniqueStatements, ~, groups] = unique(current.Order); occurrences = accumarray(groups(:), 1);
            uniqueStatements = uniqueStatements(occurrences == 1); [~, visits] = ismember(uniqueStatements, current.Order);
            ranges = [after.Statements(uniqueStatements).Span];
            execution = struct("Trace", current, "Creation", creation, "Assignment", assignment, ...
                "Owners", owners, "Counts", counts, "SequenceMap", sequenceMap, ...
                "RangeStarts", [ranges.StartOffset], "RangeEnds", [ranges.EndOffset], "Visits", visits);
        end
    end
    methods (Static)
        function calls = addedCalls(after, mapping, components)
            % addedCalls Recognize new statements that are reviewed axes calls on an explicit component target.
            %   The parser's shared recognition decides the effects. A name that a class
            %   method also uses is a method call, so it is rejected at this boundary too,
            %   independently of the planner that wrote the statement. Counts holds the
            %   event count per after statement, and Owners the target component name.
            arguments (Input)
                after (1, 1) yamada.source.SourceAnalysis
                mapping (1, :) double
                components yamada.model.ComponentRecord
            end
            arguments (Output)
                calls (1, 1) struct
            end
            count = numel(after.Statements);
            calls = struct("Counts", zeros(1, count), "Owners", strings(1, count));
            blocked = string({after.Layout.Methods.Name});
            names = string({components.Name});
            for statement = setdiff(1:count, mapping(mapping > 0))
                call = yamada.source.AxesSettingPlacement.recognizeCall(after.Statements(statement), blocked);
                if strlength(call.Target) == 0 || call.IsBlocked || call.IsSelection, continue, end
                target = components(names == call.Target);
                if ~isscalar(target), continue, end
                effects = yamada.source.AxesSettingPlacement.callEffects(call, target.Factory, false);
                if isempty(effects.Paths), continue, end
                calls.Counts(statement) = numel(effects.Paths); calls.Owners(statement) = call.Target;
            end
        end
    end

    methods (Static, Access = private)
        function mapping = deriveStatementMap(before, after, batch)
            % deriveStatementMap Join surviving statement ranges, as statementMap returns them.
            arguments (Input)
                before (1, 1) yamada.source.SourceAnalysis
                after (1, 1) yamada.source.SourceAnalysis
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                mapping (1, :) double
            end
            [spans, valid] = batch.mapSpanCells(arrayfun(@(item) {item.Span}, before.Statements));
            ranges = [after.Statements.Span];
            starts = [ranges.StartOffset]; ends = [ranges.EndOffset];
            mapping = zeros(1, numel(spans));
            % Statements do not overlap, so a range names at most one edited statement.
            if any(valid)
                mapped = [spans{valid}];
                [~, match] = ismember([[mapped.StartOffset]; [mapped.EndOffset]]', [starts; ends]', "rows");
                mapping(valid) = match';
            end
            % A neighboring insertion may change only the CR/trivia owned by a statement end.
            for index = find(mapping == 0)
                offsets = before.Statements(index).CodeOffsets;
                if isempty(offsets), continue, end
                [span, survives] = batch.mapSpan(omal.SourceSpan(offsets(1), offsets(end)));
                if ~survives, continue, end
                for candidate = find(starts == span.StartOffset)
                    current = after.Statements(candidate).CodeOffsets;
                    if ~isempty(current) && current(end) == span.EndOffset, mapping(index) = candidate; break, end
                end
            end
        end

        function result = frame(before, after, mapping, trace, first, last, certain, calls)
            % frame Project one already-proven method invocation, retaining its existing nested calls.
            %   A new statement is admitted only as an assignment or as a reviewed axes call
            %   that addedCalls accepted; neither expands into a nested frame.
            arguments (Input)
                before (1, 1) yamada.source.SourceAnalysis
                after (1, 1) yamada.source.SourceAnalysis
                mapping (1, :) double
                trace (1, 1) struct
                first (1, 1) double
                last (1, 1) double
                certain (1, 1) logical
                calls (1, 1) struct
            end
            arguments (Output)
                result (1, 1) struct
            end
            rows = []; cursor = first;
            while cursor <= last, rows(end + 1) = cursor; cursor = trace.Returns(cursor) + 1; end %#ok<AGROW>
            owner = before.Layout.Owner(trace.Order(first));
            result = struct("Order", [], "Certain", false(1, 0), "Returns", [], "OldRows", []);
            for statement = find(after.Layout.Owner == owner)
                old = rows(mapping(trace.Order(rows)) == statement);
                if isempty(old)
                    if any(mapping == statement), continue, end
                    code = after.Statements(statement).Text;
                    assert(strlength(yamada.source.ComponentReference.targetName(code)) > 0 || calls.Counts(statement) > 0, ...
                        "yamada:EditorSourceProjection:ChangedCall", "An editor patch must not introduce initialization calls or control flow.");
                    old = 0; known = certain && after.Layout.StraightLine(statement);
                else
                    assert(isscalar(old)); known = trace.Certain(old);
                end
                position = numel(result.Order) + 1;
                result.Order(end + 1) = statement; result.Certain(end + 1) = known;
                result.Returns(end + 1) = position; result.OldRows(end + 1) = old;
                if old > 0 && trace.Returns(old) > old
                    child = yamada.source.EditorSourceProjection.frame(before, after, mapping, trace, old + 1, trace.Returns(old), known, calls);
                    result.Order = [result.Order child.Order]; result.Certain = [result.Certain child.Certain];
                    result.Returns = [result.Returns child.Returns + position]; result.OldRows = [result.OldRows child.OldRows];
                    result.Returns(position) = numel(result.Order);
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
