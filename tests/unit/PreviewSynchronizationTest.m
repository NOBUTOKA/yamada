classdef (TestTags = {'preview', 'ui'}) PreviewSynchronizationTest < matlab.unittest.TestCase
    % PreviewSynchronizationTest Verify capability-wide updates and coupled native transitions.
    %   Every registered variant participates; specific cases exercise policies
    %   with state transitions that cannot be represented by one plain setter.
    methods (Test)
        % Guarantee: incremental Preview updates give the same native values as a fresh render, only for the changed paths.
        % Failure mode: a native diff misses a variant's property or masks an unrelated write.
        function immediateValuesUpdateAndRejectUnrelatedChanges(testCase)
            % immediateValuesUpdateAndRejectUnrelatedChanges Apply source additions and replacements through native diffs.
            root = fileparts(fileparts(mfilename("fullpath")));
            source = string(fileread(fullfile(root, "fixtures", "SmallPreviewFixtureApp.m")));
            document = yamada.source.AppSourceParser.parseText(source);
            owner = document.getComponentByName("TopLeftLabel");
            figure = uifigure(Visible="off"); cleanup = onCleanup(@() delete(figure));
            renderer = yamada.ui.PreviewRenderer();
            handles = renderer.render(document, figure);
            for path = ["Text", "FontSize"]
                value = "Longer changed text";
                if path == "FontSize", value = 23; end
                document.setProperty(owner.Id, struct("Path", path, "Value", {value}));
                [handles, diagnostics] = synchronizePreview(renderer, document, handles, figure, ...
                    yamada.ui.RefreshRequest("properties", owner.Id, path));
                testCase.verifyEmpty(diagnostics);
                current = handles(owner.Id);
                if path == "Text"
                    testCase.verifyEqual(string(current.Text), value);
                else
                    testCase.verifyEqual(current.FontSize, value);
                end
            end
            document.setProperty(owner.Id, struct("Path", "Text", "Value", {"Another change"}));
            owner.Metadata.UnrelatedInput = true;
            applied = renderer.synchronize(document, handles, ...
                yamada.ui.RefreshRequest("properties", owner.Id, "Text"));
            testCase.verifyFalse(applied);

            % Compare a generated owner with a fresh renderer before testing an unrelated root write.
            delete(figure.Children);
            document = yamada.model.NewAppFactory.createEmpty("IncrementalFixture");
            owner = document.insertComponent("uilabel", document.RootComponentId);
            owner.setProperty("FontSize", 13);
            left = uipanel(figure, "Position", [1 1 300 300]);
            right = uipanel(figure, "Position", [301 1 300 300]);
            renderer = yamada.ui.PreviewRenderer();
            handles = renderer.render(document, left);
            document.setProperty(owner.Id, yamada.model.PropertyTransaction.singleChange("FontSize", 21));
            [applied, diagnostics, geometry] = renderer.synchronize(document, handles, ...
                yamada.ui.RefreshRequest("properties", owner.Id, "FontSize"));
            testCase.verifyTrue(applied);
            testCase.verifyEmpty(diagnostics);
            testCase.verifyFalse(geometry);
            reference = yamada.ui.PreviewRenderer().render(document, right);
            testCase.verifyEqual(handles(owner.Id).FontSize, reference(owner.Id).FontSize);
            document.setProperty(document.RootComponentId, struct("Path", "Color", "Value", {[0.2 0.3 0.4]}));
            document.setProperty(owner.Id, struct("Path", "FontSize", "Value", {23}));
            testCase.verifyFalse(renderer.synchronize(document, handles, ...
                yamada.ui.RefreshRequest("properties", owner.Id, "FontSize")));
        end
    end

    methods (Test, TestTags = {'exhaustive'})
        function appliesIndependentPropertiesAcrossAllCatalogVariants(testCase)
            % appliesIndependentPropertiesAcrossAllCatalogVariants Match independently rendered values across every eligible variant.
            registry = yamada.model.ComponentRegistry.current();
            variants = registry.listVariantIds();
            changes = 0;
            for variant = reshape(variants, 1, [])
                definition = registry.getById(variant);
                document = yamada.model.NewAppFactory.createEmpty("CatalogPreviewFixture");
                if definition.IsRoot
                    component = document.getComponent(document.RootComponentId);
                else
                    parentId = fixtureParent(document, registry, definition);
                    component = fixtureComponent(document, definition, parentId, "Subject");
                end
                figure = uifigure(Visible="off");
                cleanup = onCleanup(@() delete(figure));
                renderer = yamada.ui.PreviewRenderer();
                [handles, initialDiagnostics] = renderer.render(document, figure);
                original = [];
                if isKey(handles, component.Id), original = handles(component.Id); end
                if isempty(original) && ~definition.IsRoot && ~isempty(initialDiagnostics)
                    fprintf("CATALOG_NATIVE_DIAGNOSTIC %s: %s\n", variant, strjoin(string({initialDiagnostics.Message}), "; "));
                end
                exercised = 0;
                touched = strings(1, 0);
                for property = reshape(definition.Properties, 1, [])
                    if ~property.IsEditable || ~any(property.Application.EffectStatus == ["independent", "modeled"]), continue, end
                    if any(property.PreviewPolicy == ["skip", "notRendered"])
                        if exercised > 0, continue, end
                        value = "Preview metadata";
                    else
                        [valid, value] = propertyMutation(property, original, component.Id == document.RootComponentId);
                        if ~valid, continue, end
                    end
                    component.setProperty(property.Path, value);
                    [handles, diagnostics] = synchronizePreview(renderer, document, handles, figure, ...
                        yamada.ui.RefreshRequest("properties", component.Id, property.Path));
                    testCase.verifyEmpty(diagnostics, variant + "." + property.Path);
                    if isKey(handles, component.Id), original = handles(component.Id); end
                    touched(end + 1) = property.Path; %#ok<AGROW>
                    exercised = exercised + 1;
                    changes = changes + 1;
                end
                testCase.verifyGreaterThan(exercised, 0, variant);
                if ~isempty(original)
                    referenceFigure = uifigure(Visible="off");
                    referenceCleanup = onCleanup(@() delete(referenceFigure));
                    reference = yamada.ui.PreviewRenderer().render(document, referenceFigure);
                    drawnow;
                    for path = unique(touched)
                        testCase.verifyEqual(handles(component.Id).(path), reference(component.Id).(path), ...
                            variant + "." + path);
                    end
                    clear referenceCleanup
                end
                clear cleanup
            end
            fprintf("CATALOG_DELTA_COVERAGE Variants=%d Changes=%d\n", numel(variants), changes);
        end
    end

    methods (Test)
        % Guarantee: coupled native properties update as one resolved batch.
        % Failure mode: applying Limits and Value one at a time passes through an invalid native state and errors or clamps.
        %   Reached when a property command or Grid Layout edit changes several values before one Preview refresh. The tests
        %   write the values directly to combine owners and paths that one command would not change together.
        function movesDisjointRangesAndItemsAsResolvedBatches(testCase)
            % movesDisjointRangesAndItemsAsResolvedBatches Preserve final values through otherwise invalid intermediate states.
            registry = yamada.model.ComponentRegistry.current();
            for kind = ["numeric", "slider", "dropdown", "text"]
                document = yamada.model.NewAppFactory.createEmpty("CoupledPreviewFixture");
                if kind == "slider"
                    factory = "uislider"; args = {};
                elseif kind == "dropdown"
                    factory = "uidropdown"; args = {};
                else
                    factory = "uieditfield"; args = {char(kind)};
                end
                definition = registry.get(factory, args);
                component = fixtureComponent(document, definition, document.RootComponentId, "Subject");
                if kind == "dropdown"
                    component.setProperty("Items", ["Old A", "Old B"]);
                    component.setProperty("ItemsData", [1 2]);
                    component.setProperty("Value", 1);
                elseif kind == "text"
                    component.setProperty("CharacterLimits", [1 4]); component.setProperty("Value", "old");
                else
                    component.setProperty("Limits", [0 5]); component.setProperty("Value", 2);
                end
                figure = uifigure(Visible="off"); cleanup = onCleanup(@() delete(figure));
                renderer = yamada.ui.PreviewRenderer();
                handles = renderer.render(document, figure);
                if kind == "dropdown"
                    paths = ["Items", "ItemsData", "Value"];
                    values = {["New A", "New B", "New C"], [7 8 9], 8};
                elseif kind == "text"
                    paths = ["CharacterLimits", "Value"]; values = {[6 10], "new text"};
                else
                    paths = ["Limits", "Value"]; values = {[7 10], 8};
                end
                for index = 1:numel(paths), component.setProperty(paths(index), values{index}); end
                [handles, diagnostics] = synchronizePreview(renderer, document, handles, figure, ...
                    yamada.ui.RefreshRequest("properties", component.Id, paths));
                testCase.verifyEmpty(diagnostics, kind);
                original = handles(component.Id);
                if kind == "text"
                    testCase.verifyEqual(string(original.Value), string(values{end}), kind);
                else
                    testCase.verifyEqual(original.Value, values{end}, kind);
                end
                clear cleanup
            end
        end

        function keepsHeterogeneousBatchOwnershipExact(testCase)
            % keepsHeterogeneousBatchOwnershipExact Synchronize different paths without masking unrelated writes.
            % Guarantee and failure mode: shared with immediateValuesUpdateAndRejectUnrelatedChanges.
            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("BatchPreviewFixture");
            first = fixtureComponent(document, registry.get("uilabel"), document.RootComponentId, "First");
            second = fixtureComponent(document, registry.get("uilabel"), document.RootComponentId, "Second");
            figure = uifigure(Visible="off"); cleanup = onCleanup(@() delete(figure));
            renderer = yamada.ui.PreviewRenderer(); handles = renderer.render(document, figure);
            first.setProperty("FontColor", [0.2 0.3 0.4]); second.setProperty("Text", "Batch update");
            changes = [struct("ComponentId", first.Id, "Path", "FontColor"), ...
                struct("ComponentId", second.Id, "Path", "Text")];
            [handles, diagnostics] = synchronizePreview(renderer, document, handles, figure, yamada.ui.RefreshRequest.forChanges(changes));
            testCase.verifyEmpty(diagnostics);
            testCase.verifyEqual(string(handles(second.Id).Text), "Batch update");
            first.setProperty("FontColor", [0.4 0.3 0.2]); second.setProperty("Text", "Next batch");
            second.setProperty("FontColor", [0.1 0.1 0.1]);
            testCase.verifyFalse(renderer.synchronize(document, handles, yamada.ui.RefreshRequest.forChanges(changes)));
            clear cleanup
        end

        function reconstructsUncertainScopesToAcceptedValues(testCase)
            % reconstructsUncertainScopesToAcceptedValues Preserve accepted values and sibling ordering through reconstruction.
            % Guarantee and failure mode: shared with movesDisjointRangesAndItemsAsResolvedBatches.
            registry = yamada.model.ComponentRegistry.current();
            % The packaged catalog has no confirmed effect for this editable property, which
            % selects the uncertain-scope reconstruction. If a catalog update confirms its
            % effect, choose another editable property whose effectStatus is "unknown".
            properties = registry.getEffectiveProperties("uipanel", "uifigure");
            property = properties(string({properties.Path}) == "BorderWidth");
            testCase.assertNotEmpty(property, "The fixture property is no longer in the catalog.");
            testCase.assertTrue(property.IsEditable && isfield(property.Metadata, "application") && ...
                property.Metadata.application.effectStatus == "unknown", ...
                "uipanel.BorderWidth no longer has an unknown effect; choose another editable unknown property.");
            document = yamada.model.NewAppFactory.createEmpty("LocalRepairFixture");
            panel = fixtureComponent(document, registry.get("uipanel"), document.RootComponentId, "Subject");
            sibling = fixtureComponent(document, registry.get("uibutton"), document.RootComponentId, "Sibling");
            figure = uifigure(Visible="off"); cleanup = onCleanup(@() delete(figure));
            renderer = yamada.ui.PreviewRenderer(); handles = renderer.render(document, figure);
            panel.setProperty("BorderWidth", 3);
            [handles, diagnostics] = synchronizePreview(renderer, document, handles, figure, yamada.ui.RefreshRequest("properties", panel.Id, "BorderWidth"));
            testCase.verifyEmpty(diagnostics);
            testCase.verifyEqual(handles(panel.Id).BorderWidth, 3);
            currentSibling = handles(sibling.Id);
            testCase.verifyEqual(currentSibling.Parent.Children(1), currentSibling);
            clear cleanup
        end

        % Guarantee: incremental updates handle assets, reflow, grid placement, and root size like a fresh render.
        % Failure mode: old native content stays, or child geometry compounds earlier native resizing.
        %   Reached when a property command or Grid Layout edit changes its values before the Preview refresh. The tests
        %   write the values directly so a single refresh sees each transition.
        function adaptsAssetsAndClearsExistingNativeContent(testCase)
            % adaptsAssetsAndClearsExistingNativeContent Share catalog adaptation between full and incremental rendering.
            registry = yamada.model.ComponentRegistry.current();
            temporary = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            imwrite(uint8(ones(8, 8, 3) * 120), fullfile(temporary.Folder, "first.png"));
            imwrite(uint8(ones(4, 16, 3) * 200), fullfile(temporary.Folder, "second.png"));
            document = yamada.model.NewAppFactory.createEmpty("AssetPreviewFixture");
            document.FilePath = fullfile(temporary.Folder, "AssetPreviewFixture.m");
            image = fixtureComponent(document, registry.get("uiimage"), document.RootComponentId, "Subject");
            image.setProperty("ImageSource", "first.png");
            figure = uifigure(Visible="off"); cleanup = onCleanup(@() delete(figure));
            renderer = yamada.ui.PreviewRenderer(); handles = renderer.render(document, figure);
            for value = ["second.png", ""]
                image.setProperty("ImageSource", value);
                [handles, diagnostics] = synchronizePreview(renderer, document, handles, figure, yamada.ui.RefreshRequest("properties", image.Id, "ImageSource"));
                testCase.verifyEmpty(diagnostics);
                original = handles(image.Id);
                if strlength(value) > 0
                    testCase.verifyEqual(string(original.ImageSource), string(fullfile(temporary.Folder, value)));
                else
                    testCase.verifyTrue(isempty(original.ImageSource) || strlength(string(original.ImageSource)) == 0);
                end
            end
            clear cleanup
        end

        function restoresChildGeometryAfterParentReflow(testCase)
            % restoresChildGeometryAfterParentReflow Match fresh construction rather than compound prior native resizing.
            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("ContainerReflowFixture");
            panel = fixtureComponent(document, registry.get("uipanel"), document.RootComponentId, "Panel");
            panel.setProperty("Position", [10 10 300 200]); panel.setProperty("AutoResizeChildren", "on");
            label = fixtureComponent(document, registry.get("uilabel"), panel.Id, "Subject");
            label.setProperty("Position", [10 20 100 22]);
            figure = yamada.ui.createEditorFigure(Visible="on");
            cleanup = onCleanup(@() delete(figure));
            renderer = yamada.ui.PreviewRenderer(); handles = renderer.render(document, figure);
            panel.setProperty("Position", [20 20 500 300]);
            [handles, diagnostics] = synchronizePreview(renderer, document, handles, figure, yamada.ui.RefreshRequest("properties", panel.Id, "Position"));
            testCase.verifyEmpty(diagnostics);
            original = handles(label.Id);
            % Wait for native child geometry after the parent resize.
            drawnow;
            yamada.ui.waitForPreviewLayout(figure, original);
            testCase.verifyEqual(original.Position, [10 20 100 22]);
            clear cleanup
        end

        function updatesGridPlacementSelectionAndRootSurface(testCase)
            % updatesGridPlacementSelectionAndRootSurface Preserve grid placement, group selection, and root dimensions through coupled edits.
            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("LayoutPreviewFixture");
            root = document.getComponent(document.RootComponentId);
            grid = fixtureComponent(document, registry.get("uigridlayout"), root.Id, "Grid");
            grid.setProperty("RowHeight", {100, 100}); grid.setProperty("ColumnWidth", {'1x'});
            label = fixtureComponent(document, registry.get("uilabel"), grid.Id, "Label");
            label.setProperty("Layout.Row", 1); label.setProperty("Layout.Column", 1);
            group = fixtureComponent(document, registry.get("uibuttongroup"), root.Id, "Group");
            first = fixtureComponent(document, registry.get("uiradiobutton"), group.Id, "First");
            second = fixtureComponent(document, registry.get("uiradiobutton"), group.Id, "Second");
            first.setProperty("Value", true); second.setProperty("Value", false);
            figure = uifigure(Visible="off"); cleanup = onCleanup(@() delete(figure));
            renderer = yamada.ui.PreviewRenderer(); handles = renderer.render(document, figure);
            grid.setProperty("RowHeight", {150, 80});
            [handles, diagnostics] = synchronizePreview(renderer, document, handles, figure, yamada.ui.RefreshRequest("properties", grid.Id, "RowHeight"));
            testCase.verifyEmpty(diagnostics);
            label.setProperty("Layout.Row", 2);
            [handles, diagnostics] = synchronizePreview(renderer, document, handles, figure, yamada.ui.RefreshRequest("properties", label.Id, "Layout.Row"));
            testCase.verifyEmpty(diagnostics);
            testCase.verifyEqual(handles(label.Id).Layout.Row, 2);
            second.setProperty("Value", true);
            [handles, diagnostics] = synchronizePreview(renderer, document, handles, figure, yamada.ui.RefreshRequest("properties", second.Id, "Value"));
            testCase.verifyEmpty(diagnostics);
            testCase.verifyEqual(handles(group.Id).SelectedObject, handles(second.Id));
            testCase.verifyFalse(logical(handles(first.Id).Value));
            root.setProperty("Position", [100 100 720 480]);
            [~, diagnostics, canvas] = synchronizePreview(renderer, document, handles, figure, yamada.ui.RefreshRequest("properties", root.Id, "Position"));
            testCase.verifyEmpty(diagnostics);
            testCase.verifyEqual(canvas.Position(3:4), [720 480]);
            clear cleanup
        end

        % Guarantee: a component moved between existing siblings updates in place and stacks as a fresh render does.
        % Failure mode: the Preview redraws the whole surface for the move, or draws the moved component above
        % siblings created after it, unlike the reopened app.
        function relocationBetweenSiblingsKeepsNativeStacking(testCase)
            % relocationBetweenSiblingsKeepsNativeStacking Restack a relocated component beneath later siblings.
            body = ["app.Dest = uipanel(app.UIFigure);"; "app.Dest.Position = [1 1 400 300];"];
            body = [body; labelLines("Before", "Dest")];
            body = [body; "app.Source = uipanel(app.UIFigure);"; "app.Source.Position = [401 1 300 300];"];
            body = [body; labelLines("Moved", "Source"); labelLines("After", "Dest")];
            names = ["Dest matlab.ui.container.Panel"; "Before matlab.ui.control.Label"; ...
                "Source matlab.ui.container.Panel"; "Moved matlab.ui.control.Label"; "After matlab.ui.control.Label"];
            source = strjoin(["classdef StackFixture < handle"; "properties"; "UIFigure matlab.ui.Figure"; ...
                names; "end"; "methods"; "function app = StackFixture"; ...
                "createComponents(app);"; "end"; "function createComponents(app)"; ...
                "app.UIFigure = uifigure('Visible','off');"; body; "end"; "end"; "end"], string(sprintf("\r\n")));
            document = yamada.source.AppSourceParser.parseText(source);
            moved = document.getComponentByName("Moved");
            destination = document.getComponentByName("Dest");
            figure = uifigure(Visible="off"); cleanup = onCleanup(@() delete(figure));
            renderer = yamada.ui.PreviewRenderer(); handles = renderer.render(document, figure);
            document.reparentSubtree(moved.Id, destination.Id);
            testCase.assertEqual(arrayfun(@(id) string(document.getComponent(id).Name), destination.Children), ...
                ["Before" "Moved" "After"]);
            [applied, diagnostics, handles] = renderer.synchronizeStructure(document, handles, moved.Id);
            testCase.verifyTrue(applied);
            testCase.verifyEmpty(diagnostics);
            reference = uifigure(Visible="off"); referenceCleanup = onCleanup(@() delete(reference));
            fresh = yamada.ui.PreviewRenderer().render(document, reference);
            testCase.verifyEqual(string({handles(destination.Id).Children.Text}), ...
                string({fresh(destination.Id).Children.Text}));
            clear referenceCleanup cleanup
        end

        % Guarantee: after every editor command, the listed Preview reports are those of the current surface: one per
        %   remaining problem, in the order and with the names of a fresh render, whether the command drew all of it, a part, or nothing.
        % Failure mode: a partial update appends the reports of a scope it drew again, keeps a report whose cause was
        %   edited or moved away, drops reports of components it did not draw, or a rename keeps the old name.
        function reportsFollowTheDrawnScope(testCase)
            % reportsFollowTheDrawnScope Compare the listed Preview reports with a fresh render after real editor commands.
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            path = fullfile(folder.Folder, "PreviewReportFixture.m");
            yamada.source.SourceWriter.write(path, reportFixture(), "CRLF");
            service = yamada.ui.DocumentLifecycleService(struct("RequestOpenPathFcn", @() deal(true, path)));
            app = yamada(service, Visible="off"); cleanup = onCleanup(@() delete(app));
            editor = findall(0, "Tag", "yamada-editor");
            setappdata(editor, "yamadaPerformanceMeasurement", true);
            invokeMenu(editor, "Open...");
            invalid = "preview-property-failed|Invalid"; uncertain = "preview-position-unknown|Uncertain";
            verifyReports(testCase, app, editor, [invalid uncertain], "open");

            % An unrelated component is updated in place, so both reports stay.
            editProperty(app, editor, "Other", "Text", "Edited");
            verifyReports(testCase, app, editor, [invalid uncertain], "unrelated edit");
            renders = getappdata(editor, "yamadaPreviewStatistics").renders;

            % This property has no confirmed local effect, so the panel and its children are drawn again.
            editProperty(app, editor, "Panel", "BorderWidth", 3);
            verifyReports(testCase, app, editor, [invalid uncertain], "subtree rebuild");
            statistics = getappdata(editor, "yamadaPreviewStatistics");
            testCase.verifyEqual([statistics.renders statistics.subtreeRebuilds], [renders 1], ...
                "The edit no longer rebuilds only its subtree; choose another property with an unknown effect.");

            % A rename draws nothing, and a move draws the moved component alone.
            selectComponent(app, editor, "Invalid");
            tree = findall(editor, "Type", "uitree");
            editor.CurrentObject = tree.SelectedNodes;
            editor.WindowKeyPressFcn(editor, struct("Key", "f2", "Modifier", {{}}));
            field = findall(editor, "Tag", "yamada-hierarchy-rename");
            field.Value = "Renamed";
            field.ValueChangedFcn(field, struct("Value", "Renamed"));
            invalid = "preview-property-failed|Renamed";
            verifyReports(testCase, app, editor, [invalid uncertain], "rename");
            overlay = findall(editor, "Tag", "yamada-interaction-overlay");
            overlay.HTMLEventReceivedFcn(overlay, struct("HTMLEventName", "Reparent", "HTMLEventData", struct( ...
                "componentId", app.Document.getComponentByName("Renamed").Id, "parentId", app.Document.getComponentByName("Side").Id, ...
                "modelRevision", overlay.Data.reparentRevision, "targetCell", [], "targetPosition", [10 10 80 22])));
            testCase.assertEqual(app.Document.getComponentByName("Renamed").ParentId, app.Document.getComponentByName("Side").Id);
            verifyReports(testCase, app, editor, [uncertain invalid], "move");

            % Correcting the cause ends its report, and deleting the last owner empties the list.
            editProperty(app, editor, "Renamed", "Enable", true);
            verifyReports(testCase, app, editor, uncertain, "correction");
            testCase.verifyEqual(getappdata(editor, "yamadaPreviewStatistics").renders, renders, "A partial update became a full render.");
            selectComponent(app, editor, "Uncertain");
            invokeMenu(editor, "Delete");
            verifyReports(testCase, app, editor, strings(1, 0), "deletion");
            invokeMenu(editor, "Undo");
            verifyReports(testCase, app, editor, uncertain, "undo");
            clear cleanup
        end

        % Guarantee: Preview reports end with the surface they describe: a document that Open replaces, or whose editor
        %   closes, lists none, while canceling the replacement keeps the document and its reports.
        % Failure mode: only the document shown next is cleared, so a caller that holds the earlier one reads warnings
        %   about a surface that no longer exists, or a canceled replacement drops warnings that still apply.
        function reportsEndWithTheDocumentSurface(testCase)
            % reportsEndWithTheDocumentSurface Hold each document across a canceled Open, a completed Open, and closing.
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            path = fullfile(folder.Folder, "PreviewReportFixture.m");
            yamada.source.SourceWriter.write(path, reportFixture(), "CRLF");
            answer = containers.Map("Choice", "Cancel");
            service = yamada.ui.DocumentLifecycleService(struct("RequestOpenPathFcn", @() deal(true, path), ...
                "ConfirmUnsavedChangesFcn", @() string(answer("Choice"))));
            app = yamada(service, Visible="off"); cleanup = onCleanup(@() delete(app));
            editor = findall(0, "Tag", "yamada-editor");
            invokeMenu(editor, "Open...");
            replaced = app.Document;
            editProperty(app, editor, "Other", "Text", "Edited");
            expected = ["preview-property-failed|Invalid" "preview-position-unknown|Uncertain"];

            % The unsaved edit makes Open ask first, so the same command is canceled and then completed.
            invokeMenu(editor, "Open...");
            testCase.assertTrue(app.Document == replaced);
            verifyReports(testCase, app, editor, expected, "canceled replacement");
            answer("Choice") = "Discard";
            invokeMenu(editor, "Open...");
            closed = app.Document;
            testCase.assertFalse(closed == replaced);
            verifyReports(testCase, app, editor, expected, "completed replacement");
            testCase.verifyFalse(any(startsWith(string({replaced.Diagnostics.Code}), "preview-")));

            clear cleanup
            testCase.verifyFalse(any(startsWith(string({closed.Diagnostics.Code}), "preview-")));
        end
    end
end

function source = reportFixture()
% reportFixture Return an app with one value MATLAB rejects and one position Preview cannot resolve.
arguments (Output)
    source (1, 1) string
end
source = strjoin(["classdef PreviewReportFixture < handle"; "properties"; "UIFigure"; "Panel"; "Invalid"; "Uncertain"; "Other"; "Side"; "end"; ...
    "methods"; "function app = PreviewReportFixture"; "createComponents(app);"; "end"; "function createComponents(app)"; "app.UIFigure = uifigure(Visible='off');"; ...
    "app.UIFigure.Position = [100 100 500 400];"; "app.Panel = uipanel(app.UIFigure);"; "app.Panel.Position = [10 10 250 250];"; ...
    "app.Invalid = uibutton(app.Panel);"; "app.Invalid.Position = [10 10 80 22];"; "app.Invalid.Enable = 'maybe';"; ...
    "app.Uncertain = uilabel(app.Panel);"; "app.Uncertain.Position = labelPosition;"; ...
    "app.Other = uilabel(app.UIFigure);"; "app.Other.Position = [300 10 80 22];"; "app.Other.Text = 'Other';"; ...
    "app.Side = uipanel(app.UIFigure);"; "app.Side.Position = [300 100 150 150];"; "end"; "end"; "end"], newline);
end

function verifyReports(testCase, app, editor, expected, step)
% verifyReports Require the expected report owners, the reports of a fresh render, and an up-to-date list.
arguments (Input)
    testCase (1, 1) matlab.unittest.TestCase
    app (1, 1) yamada
    editor (1, 1) matlab.ui.Figure
    expected (1, :) string
    step (1, 1) string
end
listed = app.Document.Diagnostics;
reports = listed(startsWith(string({listed.Code}), "preview-"));
owners = arrayfun(@(report) report.Code + "|" + app.Document.getComponent(report.ComponentId).Name, reports);
testCase.verifyEqual(reshape(string(owners), 1, []), reshape(expected, 1, []), step);
parsed = yamada.source.AppSourceParser.parseText(app.Document.CurrentText);
parent = uifigure(Visible="off"); cleanup = onCleanup(@() delete(parent));
[~, fresh] = yamada.ui.PreviewRenderer().render(parsed, parent);
testCase.verifyEqual(string({reports.Message}), string({fresh.Message}), step);
tables = findall(editor, "Type", "uitable");
shown = tables(arrayfun(@(table) any(string(table.ColumnName) == "Severity"), tables));
testCase.verifyEqual(reshape(string(shown.Data(:, 2)), 1, []), reshape(string({listed.Code}), 1, []), step);
clear cleanup
end

function selectComponent(app, editor, name)
% selectComponent Select one component through its hierarchy node.
arguments (Input)
    app (1, 1) yamada
    editor (1, 1) matlab.ui.Figure
    name (1, 1) string
end
tree = findall(editor, "Type", "uitree");
nodes = findall(tree, "Type", "uitreenode");
node = nodes(arrayfun(@(item) string(item.NodeData) == app.Document.getComponentByName(name).Id, nodes));
tree.SelectedNodes = node;
tree.SelectionChangedFcn(tree, struct("SelectedNodes", node));
drawnow;
end

function editProperty(app, editor, name, path, value)
% editProperty Commit one value through its Inspector row.
arguments (Input)
    app (1, 1) yamada
    editor (1, 1) matlab.ui.Figure
    name (1, 1) string
    path (1, 1) string
    value
end
selectComponent(app, editor, name);
labels = findall(editor, "Type", "uilabel", "Tag", "yamada-inspector-property-label");
label = labels(string({labels.Text}) == path);
control = findall(label.Parent, "Tag", "yamada-inspector-property-editor");
control.Value = value;
control.ValueChangedFcn(control, struct());
end

function invokeMenu(editor, text)
% invokeMenu Run one editor menu command.
arguments (Input)
    editor (1, 1) matlab.ui.Figure
    text (1, 1) string
end
menus = findall(editor, "Type", "uimenu");
menu = menus(string({menus.Tag}) == "yamada-edit-" + lower(text));
if isempty(menu), menu = menus(erase(string({menus.Text}), "&") == text); end
menu.MenuSelectedFcn(menu, struct());
end

function lines = labelLines(name, parent)
% labelLines Return the statements that create one overlapping label named NAME in PARENT.
arguments (Input)
    name (1, 1) string
    parent (1, 1) string
end
arguments (Output)
    lines (3, 1) string
end
lines = ["app." + name + " = uilabel(app." + parent + ");"; "app." + name + ".Text = '" + name + "';"; ...
    "app." + name + ".Position = [10 10 100 22];"];
end

function [handles, diagnostics, surface] = synchronizePreview(renderer, document, handles, parent, request)
% synchronizePreview Exercise accepted preview results with the application's reconstruction fallback.
arguments (Input)
    renderer (1, 1) yamada.ui.PreviewRenderer
    document (1, 1) yamada.model.DocumentModel
    handles dictionary
    parent (1, 1) matlab.ui.Figure
    request (1, 1) yamada.ui.RefreshRequest
end
arguments (Output)
    handles dictionary
    diagnostics yamada.model.Diagnostic
    surface
end
surface = [];
[applied, diagnostics, ~, handles] = renderer.synchronize(document, handles, request);
if ~applied
    [handles, diagnostics, surface] = renderer.render(document, parent);
elseif nargout > 2
    root = document.getComponent(document.RootComponentId);
    surface = handles(root.Children(1)).Parent;
end
end

function component = fixtureComponent(document, definition, parentId, name)
% fixtureComponent Add one catalog record without broadening the product insertion UI.
arguments (Input)
    document (1, 1) yamada.model.DocumentModel
    definition (1, 1) yamada.model.ComponentDefinition
    parentId (1, 1) string
    name (1, 1) string
end
arguments (Output)
    component (1, 1) yamada.model.ComponentRecord
end
component = yamada.model.ComponentRecord("test-" + name, name, definition.Factory, definition.DeclaredType, "generated");
component.CreationArguments = definition.CreationArguments;
document.addComponent(component, parentId);
end

function id = fixtureParent(document, registry, definition)
% fixtureParent Recursively construct the minimal catalog-allowed native parent hierarchy.
arguments (Input)
    document (1, 1) yamada.model.DocumentModel
    registry (1, 1) yamada.model.ComponentRegistry
    definition (1, 1) yamada.model.ComponentDefinition
end
arguments (Output)
    id (1, 1) string
end
if any(definition.AllowedParentFactories == "uifigure"), id = document.RootComponentId; return, end
parent = registry.get(definition.AllowedParentFactories(1));
parentId = fixtureParent(document, registry, parent);
record = fixtureComponent(document, parent, parentId, "Parent" + numel(document.Components));
id = record.Id;
end

function [valid, value] = propertyMutation(property, native, root)
% propertyMutation Generate inert independent mutations from catalog value contracts.
arguments (Input)
    property (1, 1) yamada.model.PropertyDefinition
    native
    root (1, 1) logical
end
arguments (Output)
    valid (1, 1) logical
    value
end
valid = false; value = [];
if ~root && (isempty(native) || contains(property.Path, ".") || ~isprop(native, property.Path)), return, end
schema = property.ValueSchema;
if ~isfield(schema, "kind"), return, end
kind = string(schema.kind);
initial = [];
if ~isempty(native)
    initial = native.(property.Path);
    if isa(initial, "handle") || isa(initial, "function_handle"), return, end
end
if kind == "color"
    value = [0.15 0.35 0.55];
elseif kind == "text" || kind == "multilineText"
    value = initial;
    if root, value = "Updated preview"; end
elseif kind == "onOff"
    value = "off";
    if property.Application.EffectStatus == "modeled"
        value = initial;
    elseif ~isempty(initial) && string(initial) == "off"
        value = "on";
    end
elseif kind == "logical"
    value = initial;
elseif kind == "enum" && isfield(schema, "values") && ~isempty(schema.values)
    value = string(schema.values(end));
elseif kind == "numericArray" && isnumeric(initial) && ~isempty(initial) && numel(initial) <= 4 && all(isfinite(initial), "all")
    value = initial;
elseif kind == "number" && ~isempty(native)
    initial = native.(property.Path);
    if ~isnumeric(initial) || ~isscalar(initial) || ~isfinite(initial) || initial <= 0, return, end
    value = initial * 0.9;
    if isfield(schema, "integer") && schema.integer, value = initial; end
else
    return
end
valid = true;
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
