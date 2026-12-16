classdef (Abstract) ComponentEdit < yamada.model.EditOperation
    % ComponentEdit Implement the edits that rename or insert a component.
    %   The static methods are the bodies of the RenameComponent and
    %   InsertComponent operations. Only yamada.model.DocumentModel calls
    %   them, inside the yamada.model.EditTransaction of its public entry
    %   point, so each body runs once per edit with the document already
    %   claimed and captured.
    %
    %   Example (inside a DocumentModel method):
    %       yamada.model.EditTransaction.run(obj, ...
    %           yamada.model.ComponentClipboard.empty, ...
    %           yamada.model.EditKind.RenameComponent, ...
    %           @() yamada.model.operation.ComponentEdit.rename(obj, id, name));

    methods (Static, Access = ?yamada.model.DocumentModel)
        function rename(document, componentId, newName)
            % rename Rename a component property and its exclusively owned default callback methods.
            %   The declaration and every reference the source analysis can
            %   attribute follow the new name; other text stays unchanged.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                componentId (1, 1) string
                newName (1, 1) string
            end

            registry = yamada.model.ComponentRegistry.current();
            document.ensureCurrentSource();

            % Direct builder writes without a source binding are first staged in
            % a candidate, which renames on its own and supplies one combined patch.
            [base, staged] = document.prepareStagedLiterals();
            if ~isempty(staged)
                before = document.CurrentSource; oldName = document.getComponent(componentId).Name;
                base.renameComponent(componentId, newName);
                if oldName == newName, return, end
                edit = base.History{end};
                combined = document.sourceDifference(before.Text, base.CurrentText);
                edit.StagedEdit = staged; edit.IdentifierForward = edit.SourceForward; edit.IdentifierInverse = edit.SourceInverse;
                edit.SourceForward = combined.Edits; edit.SourceInverse = combined.InverseEdits;
                edit.SourceBeforeId = before.StateId;
                component = document.getComponent(componentId); component.Name = newName;
                document.publishParsedSource(base.CurrentSource, base, true);
                document.recordPublishedEdit(edit); return
            end

            % A rename rewrites identifiers locally; whole-document work needs a declared fallback.
            scope = yamada.validation.FastPathScope.enter("rename"); %#ok<NASGU>

            % Validate the complete current source before changing authoritative state.
            component = document.getComponent(componentId);
            if isempty(component) || ~component.IsEditable
                error("yamada:DocumentModel:UnsafeComponentRename", "This component cannot be renamed safely.");
            end
            if yamada.model.SourceOwnership.hasSource(component) && ...
                    (isempty(component.SourceSpans.Declaration) || ...
                    isempty(component.SourceSpans.Creation))
                error("yamada:DocumentModel:UnsafeComponentRename", "Component declaration or creation ownership is unknown.");
            end
            oldName = component.Name;
            if oldName == newName, return, end
            source = document.CurrentText; diagnostics = document.validatePropertyCommit();
            analysis = document.sourceAnalysis(); names = analysis.nameIndex();
            if yamada.validation.ModelValidator.hasErrors(diagnostics)
                error("yamada:DocumentModel:UnsafeComponentRename", "Resolve source generation errors before renaming.");
            end
            yamada.source.ComponentNameRewriter.validate(source, oldName, newName, names);
            inherited = [string(properties("handle")); string(methods("handle"))];
            if any(inherited == newName) || newName == document.ClassName || ...
                    any(string({document.Components.Name}) == newName)
                error("yamada:DocumentModel:ComponentNameCollision", "The name '%s' is already reserved.", newName);
            end
            after = yamada.model.operation.ComponentEdit.updatedRenameMappings( ...
                struct("ComponentId", {}, "Kind", {}, "OldName", {}, "NewName", {}), ...
                componentId, "property", oldName, newName);

            % Only exclusively owned default handler names follow the component.
            states = yamada.source.CallbackSourceAnalyzer.analyze(document, componentId);
            parentFactory = "";
            if component.ParentId ~= "", parentFactory = document.getComponent(component.ParentId).Factory; end
            definitions = registry.getEffectiveCallbacks(component.Factory, parentFactory, component.CreationArguments);
            members = names.Members;
            code = names.Code;
            identifiers = string(regexp(code, '[A-Za-z]\w*', 'match'));
            used = [members, identifiers, newName, document.ClassName, "createComponents", "delete", "figureDeleted"];
            for state = states(:)'
                handler = state.HandlerName;
                if strlength(handler) == 0, continue, end
                if state.State ~= "editable"
                    % Extra static calls may prevent deletion without preventing a rename.
                    found = yamada.source.ComponentReference.statementOccurrences(analysis.Statements, ...
                        analysis.methodReferences(handler), handler);
                    handles = arrayfun(@(entry) entry.Handle && (~entry.Dotted || ...
                        (entry.Owner == "app" && ~entry.OwnerQualified)), found);
                    if ~any(members == handler) || nnz(handles) ~= 1 || ...
                            ~yamada.source.ComponentNameRewriter.canRenameHandler(found, code, analysis.Layout.Methods)
                        continue
                    end
                end
                definition = definitions(string({definitions.Path}) == state.Name);
                stems = unique([yamada.source.ComponentNameRewriter.defaultHandler(oldName, state.Name, definition.HandlerSuffix), ...
                    yamada.source.ComponentNameRewriter.defaultHandler(oldName, state.Name)], "stable");
                stem = "";
                for candidate = stems
                    if handler == candidate || ~isempty(regexp(handler, "^" + candidate + "_(?:[2-9][0-9]*|1[0-9]+)$", 'once'))
                        stem = candidate; break
                    end
                end
                if stem == "", continue, end
                suffix = extractAfter(handler, strlength(stem));
                newStem = yamada.source.ComponentNameRewriter.defaultHandler(newName, state.Name, definition.HandlerSuffix);
                newHandler = newStem + suffix;
                number = 1;
                while any(used(used ~= handler) == newHandler) || any(inherited == newHandler)
                    number = number + 1;
                    newHandler = newStem + "_" + number;
                end
                used(used == handler) = newHandler;
                after = yamada.model.operation.ComponentEdit.updatedRenameMappings( ...
                    after, componentId, "method", handler, newHandler);
            end

            % Plan one identifier patch for the declaration and every attributed reference.
            declarations = struct("Name", {}, "Span", {});
            if ~isempty(component.SourceSpans.Declaration)
                declarations = struct("Name", oldName, "Span", component.SourceSpans.Declaration);
            end
            [~, edits] = yamada.source.ComponentNameRewriter.rewrite(source, after, names, declarations, analysis);
            batch = yamada.source.SourcePatchBatch(source, edits);
            execution = analysis.executionIndex();
            [projected, ~] = analysis.withLiteralPatches(batch, omal.SourceStatement.empty, ...
                [], [], zeros(size(execution.Counts)), execution, strings(1, 0), after);

            % Publish the patch and record it as one reversible history step.
            sourceBefore = document.CurrentSource;
            document.publishIdentifierPatch(batch, projected, after, componentId, newName);
            edit = struct("Kind", "rename", "ComponentId", componentId, ...
                "OldName", oldName, "NewName", newName, "After", after, ...
                "IndexedRename", true, "StagedEdit", struct([]), ...
                "IdentifierForward", batch.Edits, "IdentifierInverse", batch.InverseEdits, ...
                "SourceForward", batch.Edits, "SourceInverse", batch.InverseEdits, ...
                "SourceBeforeId", sourceBefore.StateId, "SourceAfterId", document.CurrentSource.StateId);
            document.recordPublishedEdit(edit);
        end

        function component = insert(document, factory, parentId, creationArguments, axesAttachment)
            % insert Create and insert one registry-approved component variant.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                factory string
                parentId string
                creationArguments cell = {}
                axesAttachment (1,1) logical = false
            end
            arguments (Output)
                component (1, 1) yamada.model.ComponentRecord
            end

            registry = yamada.model.ComponentRegistry.current();
            document.ensureCurrentSource();
            % Validate the factory and parent before changing document state.
            definition = registry.get(factory, creationArguments);
            isColorbar = factory == "colorbar" && axesAttachment;
            if ~isColorbar && (definition.IsRoot || definition.IsProgrammaticOnly || ...
                    definition.Category == "FigureTools" || definition.RequiresParentComponent)
                error("yamada:DocumentModel:UnsupportedInsertion", ...
                    "Factory ""%s"" is not eligible for palette insertion.", factory);
            end
            parent = document.getComponent(parentId);
            if isempty(parent)
                error("yamada:DocumentModel:UnknownParent", ...
                    "Parent component ID ""%s"" does not exist.", parentId);
            end
            if ~yamada.model.SubtreePlacementPlanner.accepts(document, parent, definition)
                error("yamada:DocumentModel:InvalidInsertionParent", ...
                    "Factory ""%s"" cannot be inserted under ""%s"".", ...
                    factory, parent.Factory);
            end

            % Choose a stable MATLAB property name and safe initial geometry.
            baseName = yamada.model.operation.ComponentEdit.displayName(factory);
            if isColorbar, baseName = definition.DisplayName; end
            name = yamada.model.operation.ComponentEdit.uniqueComponentName(document, baseName);
            component = yamada.model.ComponentRecord(yamada.model.ComponentRecord.newId(), name, ...
                definition.Factory, definition.DeclaredType, "generated");
            component.CreationArguments = definition.CreationArguments;
            effectiveProperties = registry.getEffectiveProperties(definition.Factory, parent.Factory, ...
                definition.CreationArguments);
            effectivePaths = string({effectiveProperties([effectiveProperties.IsEditable]).Path});
            if any(effectivePaths == "Layout.Row")
                component.setProperty("Layout.Row", 1);
            end
            if any(effectivePaths == "Layout.Column")
                component.setProperty("Layout.Column", 1);
            end
            if any(effectivePaths == "Position")
                component.setProperty("Position", yamada.model.operation.ComponentEdit.nextAbsolutePosition(parent, definition.DefaultSize));
            end
            [base, staged] = document.prepareStagedLiterals();
            before = document.CurrentSource; beforeChildren = parent.Children;
            if isempty(staged)
                % Without staged builder values, the record is added to the live document and checked there.
                [state, batch] = document.publishAppliedComponentPatches(component.Name, strings(1, 0), ...
                    @() yamada.model.operation.ComponentEdit.attached(document, component, parentId));
                frozen = yamada.model.SubtreeSnapshot(document, component.Id, false);
                inserted = component;
            else
                candidate = base.structuralCandidate(); candidate.addComponent(component, parentId);
                edits = yamada.source.RoundTripGenerator().componentInsertionEdits(candidate, component);
                batch = yamada.source.SourcePatchBatch(base.CurrentText, edits);
                [candidate, state] = base.prepareComponentPublication(candidate, batch, component.Name, "", document);
                frozen = yamada.model.SubtreeSnapshot(candidate, component.Id, false);
                inserted = frozen.materialize(); component = inserted(1);
                document.addComponentAt(component, parentId, numel(document.Components) + 1);
                document.publishParsedSource(state, candidate, true);
            end
            combined = batch;
            if ~isempty(staged), combined = document.sourceDifference(before.Text, state.Text); end
            edit = struct("Kind", "source-subtree-insert", "ParentId", parentId, ...
                "Snapshot", frozen, "InsertedComponents", inserted, "BeforeChildren", beforeChildren, "AfterChildren", parent.Children, ...
                "SourceForward", combined.Edits, "SourceInverse", combined.InverseEdits, ...
                "ComponentForward", batch.Edits, "ComponentInverse", batch.InverseEdits, "StagedEdit", staged, ...
                "SourceBeforeId", before.StateId, "SourceAfterId", document.CurrentSource.StateId);
            document.recordPublishedEdit(edit);
        end
    end

    methods (Static, Access = private)
        function batch = attached(document, component, parentId)
            % attached Add an inserted record to the live document and emit its source block.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                parentId (1, 1) string
            end
            arguments (Output)
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            document.addComponentAt(component, parentId, numel(document.Components) + 1);
            edits = yamada.source.RoundTripGenerator().componentInsertionEdits(document, component);
            batch = yamada.source.SourcePatchBatch(document.CurrentText, edits);
        end

        function mappings = updatedRenameMappings(mappings, componentId, kind, oldName, newName)
            % updatedRenameMappings Retarget all historical aliases without cascading source edits.
            arguments (Input)
                mappings struct
                componentId (1, 1) string
                kind (1, 1) string
                oldName (1, 1) string
                newName (1, 1) string
            end
            arguments (Output)
                mappings struct
            end

            % An alias that already ends at the old name now ends at the new one.
            for index = 1:numel(mappings)
                if mappings(index).ComponentId == componentId && mappings(index).Kind == kind && mappings(index).NewName == oldName
                    mappings(index).NewName = newName;
                end
            end
            existing = find(string({mappings.OldName}) == oldName & string({mappings.Kind}) == kind, 1);
            if isempty(existing)
                mappings(end + 1) = struct("ComponentId", componentId, "Kind", kind, "OldName", oldName, "NewName", newName);
            else
                mappings(existing).NewName = newName;
            end
        end

        function name = uniqueComponentName(document, base)
            % uniqueComponentName Make a valid MATLAB property name that no component or rename history uses.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                base (1, 1) string
            end
            arguments (Output)
                name (1, 1) string
            end

            % Names a retained rename used stay reserved so Undo can restore them.
            name = string(matlab.lang.makeValidName(char(base)));
            suffix = 1;
            reserved = strings(1, 0);
            for item = document.History
                edit = item{1};
                if edit.Kind == "rename", reserved = [reserved edit.OldName edit.NewName]; end %#ok<AGROW>
            end
            while ~isempty(document.getComponentByName(name)) || any(reserved == name)
                suffix = suffix + 1;
                name = string(matlab.lang.makeValidName(char(base + suffix)));
            end
        end

        function name = displayName(factory)
            % displayName Convert a factory name into a readable property base.
            arguments (Input)
                factory (1, 1) string
            end
            arguments (Output)
                name (1, 1) string
            end
            base = regexprep(char(factory), "^ui", "");
            name = string(upper(base(1)) + string(base(2:end)));
        end

        function position = nextAbsolutePosition(parent, defaultSize)
            % nextAbsolutePosition Choose a visible nonoverlapping default rectangle.
            arguments (Input)
                parent (1, 1) yamada.model.ComponentRecord
                defaultSize (1, 2) double = [100 30]
            end
            arguments (Output)
                position (1, 4) double
            end

            % Each existing child shifts the default origin diagonally.
            position = [20 20 defaultSize];
            count = numel(parent.Children);
            position(1:2) = position(1:2) + [20 20] * count;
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
