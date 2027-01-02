classdef SubtreeSourceEdits
    % SubtreeSourceEdits Capture and patch owned subtree source without execution.

    methods (Static)
        function edits = deletion(components)
            % deletion Collect only the source spans already bound to removed components.
            arguments (Input)
                components
            end
            arguments (Output)
                edits struct
            end

            % Accept live API inputs at the boundary; command state retains source-only values.
            if ~isstruct(components), components = yamada.model.SourceOwnership.snapshot(components); end
            % Use only the spans the model already owns.
            spans = omal.SourceSpan.empty;
            for component = components
                if ~yamada.model.SourceOwnership.hasSource(component), continue, end
                own = [component.SourceSpans.Declaration component.SourceSpans.Creation];
                for entry = component.Properties
                    if isempty(entry.SourceSpan), continue, end
                    own(end + 1) = entry.SourceSpan; %#ok<AGROW>
                end
                for setting = component.Settings
                    if ~isempty(setting.SourceSpan)
                        own(end + 1) = setting.SourceSpan;
                    end %#ok<AGROW>
                end
                spans = [spans own]; %#ok<AGROW>
            end
            edits = struct("Start", {}, "End", {}, "Text", {});
            if isempty(spans), return, end
            [~, uniqueSpans] = unique([[spans.StartOffset]' [spans.EndOffset]'], "rows", "stable");
            spans = spans(uniqueSpans);

            for span = spans
                edits(end + 1) = struct("Start", span.StartOffset, "End", span.EndOffset, "Text", ""); %#ok<AGROW>
            end
        end

        function fragments = capture(document, snapshot)
            % capture Freeze owned initializer text with relative offsets for known references.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                snapshot (1, 1) yamada.model.SubtreeSnapshot
            end
            arguments (Output)
                fragments (1, :) struct
            end
            source = document.CurrentText;
            analysis = document.sourceAnalysis();
            fragments = struct("Offset", {}, "Owner", {}, "Text", {}, "Name", {}, ...
                "Parent", {}, "References", {}, "Path", {}, "PlacementArguments", {}, "AxesCall", {}, "CommandWords", {}, "Sequence", {});
            placement = [yamada.model.PositionGeometry.RectanglePaths, "Layout.Row", "Layout.Column"];
            for record = snapshot.Records
                % Use the statement index to deduplicate factory name-value settings.
                current = document.getComponent(record.Id).Settings;
                spans = [record.SourceSpans.Creation [current.SourceSpan]];
                [~, distinct] = unique([spans.StartOffset], "stable");
                for span = spans(distinct)
                    indices = analysis.statementIndices(span, false);
                    assert(isscalar(indices), "yamada:SubtreeSourceEdits:MissingStatement", "The owned statement is missing from the current index.");
                    statement = analysis.Statements(indices(1));
                    code = char(statement.Text);
                    start = statement.Span.StartOffset;
                    stop = max(statement.Span.EndOffset, statement.CodeOffsets(end));
                    raw = extractBetween(source, start, stop);
                    raw = strip(raw, "right");
                    % Preserve the original delimiter and multiline comments.
                    if stop < strlength(source) && extractBetween(source, stop + 1, stop + 1) == ";"
                        raw = raw + ";";
                    end
                    % Record only the name of each reference, so that Paste keeps the
                    % spacing, continuations, and comments around its dot.
                    [name, nameSpan] = yamada.source.ComponentReference.creationTarget(statement);
                    if strlength(name) == 0
                        [name, ~, nameSpan] = yamada.source.ComponentReference.propertyTarget(statement);
                    end
                    nameRange = []; words = zeros(0, 2);
                    if strlength(name) > 0
                        nameRange = [nameSpan.StartOffset nameSpan.EndOffset] - start + 1;
                    end
                    parentRange = []; path = "";
                    references = struct("Range", {}, "Target", {}, "Path", {});
                    placementArguments = struct("Start", {}, "End", {}, "Text", {}, "Path", {});
                    settings = current(arrayfun(@(item) ~isempty(item.SourceSpan) && ...
                        item.SourceSpan.StartOffset == start, current));
                    if isempty(nameRange)
                        % Reviewed axes calls retain their arguments, with an explicit copied target.
                        command = yamada.source.PropertySettingSyntax.axesCommand(statement);
                        open = find(code == '(', 1);
                        [~, target] = yamada.source.PropertySettingSyntax.leadingReference(statement);
                        if strlength(command) > 0
                            % Command syntax cannot name a target, so its copy is the equivalent call.
                            [~, ~, arguments] = yamada.source.PropertySettingSyntax.axesCommandCall(statement);
                            words = [[arguments.StartOffset]' [arguments.EndOffset]'] - start + 1;
                            boundary = statement.CodeOffsets(strlength(command)) - start + 2;
                            nameRange = [boundary boundary - 1];
                        elseif isempty(target)
                            boundary = statement.CodeOffsets(open) - start + 2;
                            nameRange = [boundary boundary - 1];
                        else
                            nameRange = [target.StartOffset target.EndOffset] - start + 1;
                        end
                    elseif start == record.SourceSpans.Creation.StartOffset
                        [~, parentSpan] = yamada.source.PropertySettingSyntax.leadingReference(statement);
                        if ~isempty(parentSpan)
                            parentRange = [parentSpan.StartOffset parentSpan.EndOffset] - start + 1;
                        end
                        if record.Id == snapshot.RootId
                            for setting = settings(ismember(string({settings.Path}), placement))
                                removals = yamada.source.FactoryCallEditor.remove(statement, setting);
                                for removal = removals
                                    placementArguments(end + 1) = struct("Start", removal.Start - start + 1, ...
                                        "End", removal.End - start + 1, "Text", "", "Path", setting.Path); %#ok<AGROW>
                                end
                            end
                        end
                    elseif isscalar(settings)
                        setting = settings(1);
                        path = setting.Path;
                    end
                    % Only recognized component references are retargeted. Opaque RHS text stays intact.
                    for setting = settings(ismember(string({settings.Path}), ["SelectedTab", "SelectedObject", "ContextMenu"]))
                        if setting.ValueKind ~= "expression", continue, end
                        target = yamada.model.SubtreeReferencePolicy.findTarget( ...
                            document, document.getComponent(record.Id), setting.Path, setting.SourceExpression);
                        if isempty(target), continue, end
                        valueText = extractBetween(source, setting.ValueSpan.StartOffset, setting.ValueSpan.EndOffset);
                        [~, first, last] = yamada.source.ComponentReference.expressionName(valueText);
                        if last < first, continue, end
                        range = setting.ValueSpan.StartOffset - start + [first last];
                        references(end + 1) = struct("Range", range, "Target", target.Id, "Path", setting.Path); %#ok<AGROW>
                    end
                    sequence = record.Metadata.InitializationCreationSequence;
                    if ~isempty(settings), sequence = min([settings.Sequence]); end
                    fragments(end + 1) = struct("Offset", start, "Owner", record.Id, "Text", raw, ...
                        "Name", nameRange, "Parent", parentRange, "References", references, ...
                        "Path", path, "PlacementArguments", placementArguments, ...
                        "AxesCall", strlength(name) == 0, "CommandWords", words, "Sequence", sequence); %#ok<AGROW>
                end
            end
            [~, order] = sortrows([[fragments.Sequence]' [fragments.Offset]']);
            fragments = reshape(fragments(order), 1, []);
        end

        function texts = insertion(snapshot, document, names, parentId, changes)
            % insertion Retarget the copied statements without interpreting their other expressions.
            arguments (Input)
                snapshot (1, 1) yamada.model.SubtreeSnapshot
                document (1, 1) yamada.model.DocumentModel
                names (1, :) string
                parentId (1, 1) string
                changes (1, :) struct
            end
            arguments (Output)
                texts (1, :) string
            end
            ids = string({snapshot.Records.Id});
            paths = string({changes.Path});
            removed = string({changes([changes.Remove]).Path});
            if any(removed == "Position"), paths = [paths "InnerPosition" "OuterPosition"]; end
            texts = strings(1, 0);
            for fragment = snapshot.SourceFragments
                owner = find(ids == fragment.Owner, 1);
                if owner == 1 && any(fragment.Path == paths), continue, end
                name = names(owner);
                if fragment.AxesCall && fragment.Name(2) < fragment.Name(1)
                    % An axes call that omitted its target receives an explicit copied one.
                    name = "app." + name + ", ";
                    if ~isempty(fragment.CommandWords), name = "(" + strip(name); end
                end
                edits = struct("Start", fragment.Name(1), "End", fragment.Name(2), "Text", name);
                % Each word of a command is the character vector MATLAB passes.
                for word = 1:size(fragment.CommandWords, 1)
                    range = fragment.CommandWords(word, :);
                    closing = "',"; if word == size(fragment.CommandWords, 1), closing = "')"; end
                    edits = [edits struct("Start", {range(1), range(2) + 1}, "End", {range(1) - 1, range(2)}, ...
                        "Text", {"'", closing})]; %#ok<AGROW>
                end
                if ~isempty(fragment.Parent)
                    if owner == 1
                        parent = document.getComponent(parentId).Name;
                    else
                        parent = names(ids == snapshot.Records(owner).ParentId);
                    end
                    edits(end + 1) = struct("Start", fragment.Parent(1), "End", fragment.Parent(2), "Text", parent);
                end
                % Internal references follow their renamed copies, and an external target that
                % the destination still holds follows its current name. Component identities are
                % random, so a found identity is the copied target itself; it must still pass the
                % rule Copy applied. Otherwise the reference keeps its copied text and its target
                % is the author's responsibility.
                for reference = fragment.References
                    mapped = find(ids == reference.Target, 1);
                    if isempty(mapped)
                        target = document.getComponent(reference.Target);
                        if isempty(target) || reference.Path ~= "ContextMenu" || ...
                                target.Factory ~= "uicontextmenu" || target.ParentId ~= document.RootComponentId
                            continue
                        end
                        name = target.Name;
                    else
                        name = names(mapped);
                    end
                    edits(end + 1) = struct("Start", reference.Range(1), "End", reference.Range(2), ...
                        "Text", name); %#ok<AGROW>
                end
                removals = fragment.PlacementArguments;
                if ~isempty(removals)
                    edits = [edits rmfield(removals(ismember(string({removals.Path}), paths)), "Path")]; %#ok<AGROW>
                end
                batch = yamada.source.SourcePatchBatch(fragment.Text, edits);
                texts(end + 1) = batch.AfterText; %#ok<AGROW>
            end
            for change = changes
                if change.Remove, continue, end
                texts(end + 1) = "app." + names(1) + "." + change.Path + " = " + ...
                    omal.LiteralEncoder.encode(change.Value) + ";"; %#ok<AGROW>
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
