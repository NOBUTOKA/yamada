classdef (TestTags = {'gridOverlay', 'preview'}) GridLayoutOverlayDataBuilderTest < matlab.unittest.TestCase
    % GridLayoutOverlayDataBuilderTest Verify public-geometry grid overlay payloads.

    methods (Test, TestTags = {'fast', 'ui'})
        % Guarantee: overlay track bounds align with the native child bounds for every track kind, span, and nesting.
        % Failure mode: reconstructed tracks drift from the rendered cells, so overlay clicks and drops land in the wrong cell.
        function publishesFixedTrackBoundsAndImmediateChildren(testCase)
            % publishesFixedTrackBoundsAndImmediateChildren Match fixed tracks to realized child bounds.

            [document, handles, panel, grid, first, second, cleanup] = ...
                testCase.renderGrid([40 50], [60 70]);
            testCase.addTeardown(@() delete(cleanup));
            builder = yamada.ui.GridLayoutOverlayDataBuilder();
            data = builder.build(document, handles, panel, grid.Id, second.Id, 7);

            firstIndex = find(string({data.children.id}) == first.Id, 1);
            secondIndex = find(string({data.children.id}) == second.Id, 1);
            testCase.verifyEqual(data.revision, 7);
            testCase.verifyEqual(string(data.activeGridId), grid.Id);
            testCase.verifyTrue(data.editable);
            testCase.verifyEqual(string({data.rowTracks.kind}), ["fixed", "fixed"]);
            testCase.verifyEqual(string({data.columnTracks.kind}), ["fixed", "fixed"]);
            testCase.verifyEqual(string(data.children(firstIndex).placementMode), "explicit");
            testCase.verifyTrue(data.children(secondIndex).selected);
            testCase.verifyEqual(data.children(secondIndex).rowStart, 2);
            testCase.verifyEqual(data.children(secondIndex).columnStart, 2);
            testCase.verifyEqual(data.children(firstIndex).bounds([2 4]), ...
                data.rowTracks(1).bounds([2 4]), "AbsTol", 1);
            testCase.verifyEqual(data.children(secondIndex).bounds([1 3]), ...
                data.columnTracks(2).bounds([1 3]), "AbsTol", 1);
        end
    end

    methods (Test, TestTags = {'ui'})
        % Guarantee: overlay data is cached only while its logical and native inputs are unchanged.
        % Failure mode: a cached payload survives fit growth or an ancestor change, and the overlay shows stale tracks.
        function sharedSnapshotRemainsIndependentOfLaterNativeGeometry(testCase)
            % sharedSnapshotRemainsIndependentOfLaterNativeGeometry Use one observation for all grid consumers.
            [document, handles, panel, grid, first, ~, cleanup, registry] = ...
                testCase.renderGrid([40 50], [60 70]);
            testCase.addTeardown(@() delete(cleanup));
            builder = yamada.ui.GridLayoutOverlayDataBuilder();
            snapshot = builder.nativeInputs(handles, panel);
            expected = builder.build(document, handles, panel, grid.Id, first.Id, 1, true, snapshot);
            preview = handles(grid.Id);
            preview.RowHeight = {80, 90};
            drawnow;
            yamada.ui.waitForPreviewLayout(ancestor(panel, "figure"), preview);
            drawnow;
            actual = builder.build(document, handles, panel, grid.Id, first.Id, 1, true, snapshot);
            testCase.verifyEqual(actual, expected);
            fresh = builder.build(document, handles, panel, grid.Id, first.Id, 1, true);
            testCase.verifyNotEqual(fresh.children, expected.children);
        end

        function cacheInputsReuseOnlyUnchangedLogicalGridState(testCase)
            % cacheInputsReuseOnlyUnchangedLogicalGridState Isolate track, placement, and editability dependencies from text.
            [document, handles, panel, grid, first, second, cleanup, registry] = ...
                testCase.renderGrid([40 50], [60 70]);
            testCase.addTeardown(@() delete(cleanup));
            builder = yamada.ui.GridLayoutOverlayDataBuilder();
            [before, safe] = builder.cacheInputs(document, grid.Id);
            testCase.assertTrue(safe);
            expected = builder.build(document, handles, panel, grid.Id, first.Id, 1, true);
            document.setProperty(first.Id, struct("Path", "Text", "Value", {"Independent text"}));
            [after, safe] = builder.cacheInputs(document, grid.Id);
            testCase.verifyTrue(safe);
            testCase.verifyEqual(after, before);
            testCase.verifyEqual(builder.build(document, handles, panel, grid.Id, first.Id, 1, true), expected);

            % A returned key owns values and cannot mutate the document or future reads.
            after.Children(1).Row.Value = 99;
            [again, ~] = builder.cacheInputs(document, grid.Id);
            testCase.verifyEqual(again, before);
            testCase.verifyEqual(first.getProperty("Layout.Row").LiteralValue, 1);
            document.setProperty(second.Id, struct("Path", "Layout.Row", "Value", {1}));
            [moved, ~] = builder.cacheInputs(document, grid.Id);
            testCase.verifyNotEqual(moved, before);
            second.IsEditable = false;
            [locked, ~] = builder.cacheInputs(document, grid.Id);
            testCase.verifyNotEqual(locked, moved);
        end

        function nativeInputsObserveFitTracksAndUnmappedAncestors(testCase)
            % nativeInputsObserveFitTracksAndUnmappedAncestors Track public pixel observations and unmapped parent inputs.
            [document, handles, panel, grid, first, ~, cleanup] = testCase.renderGrid([40 50], [60 70]);
            testCase.addTeardown(@() delete(cleanup));
            original = first.settingSnapshot();
            history = document.HistoryIndex;
            before = yamada.ui.GridLayoutOverlayDataBuilder.nativeInputs(handles, panel);
            testCase.verifyTrue(before.Cacheable);
            ids = cellfun(@(item) item.id, before.Controls);
            gridInput = before.Controls{find(ids == grid.Id, 1)};
            firstInput = before.Controls{find(ids == first.Id, 1)};
            testCase.verifyEqual(gridInput.RowSpacing, handles(grid.Id).RowSpacing);
            testCase.verifyEqual(gridInput.ColumnWidth, handles(grid.Id).ColumnWidth);
            testCase.verifyEqual(firstInput.OuterPosition, double(handles(first.Id).OuterPosition));
            expected = double(getpixelposition(handles(first.Id), true));
            reference = double(getpixelposition(panel, true));
            expected(1:2) = expected(1:2) - reference(1:2);
            testCase.verifyEqual(firstInput.pixels, expected);

            % A renderer-owned frame is absent from the component map but changes canvas coordinates.
            frame = findall(panel, "Tag", "yamada-preview-frame");
            frame.Position(1:2) = frame.Position(1:2) + [17 13];
            drawnow;
            moved = yamada.ui.GridLayoutOverlayDataBuilder.nativeInputs(handles, panel);
            for index = 1:numel(before.Controls)
                testCase.verifyEqual(moved.Controls{index}.Position, before.Controls{index}.Position);
                testCase.verifyEqual(moved.Controls{index}.pixels - before.Controls{index}.pixels, ...
                    [17 13 0 0], "AbsTol", 1e-6);
            end
            testCase.verifyNotEqual(moved.Ancestors, before.Ancestors);
            native = handles(grid.Id);
            native.RowSpacing = native.RowSpacing + 3;
            spaced = yamada.ui.GridLayoutOverlayDataBuilder.nativeInputs(handles, panel);
            testCase.verifyNotEqual(spaced, moved);
            testCase.verifyEqual(first.settingSnapshot(), original);
            testCase.verifyEqual(document.HistoryIndex, history);
        end

        % Guarantee: the overlay separates native geometry that has not settled from tracks that source makes uneditable.
        % Failure mode: a transient layout state locks the overlay, or an expression-backed track becomes editable.
        function distinguishesPendingNativeGeometryFromSourceAmbiguity(testCase)
            % distinguishesPendingNativeGeometryFromSourceAmbiguity Retry inconsistent realized spans without hiding source limits.
            [document, handles, panel, grid, first, ~, cleanup, registry] = ...
                testCase.renderGrid({"fit", "fit"}, [60 70]);
            testCase.addTeardown(@() delete(cleanup));
            builder = yamada.ui.GridLayoutOverlayDataBuilder();
            document.setProperty(first.Id, struct("Path", "Layout.Row", "Value", {[1 2]}));
            pending = builder.build(document, handles, panel, grid.Id, first.Id, 1, true);
            testCase.verifyFalse(pending.geometryAvailable);
            testCase.verifyTrue(pending.geometryPending);
            testCase.verifySubstring(pending.readOnlyReason, "do not agree");
            native = handles(first.Id);
            document.setProperty(first.Id, struct("Path", "Layout.Row", "Value", {1}));
            native.Layout.Row = 1;
            testCase.waitForLayout(handles(grid.Id));
            ready = builder.build(document, handles, panel, grid.Id, first.Id, 2, true);
            testCase.verifyTrue(ready.geometryAvailable);
            testCase.verifyFalse(ready.geometryPending);

            % Tracks that source sets by an expression stay locked without being reported as pending.
            [document, handles, panel, grid, first, ~, cleanup] = testCase.renderSource("unresolvedTracks", "{60, 70}");
            testCase.addTeardown(@() delete(cleanup));
            opaque = builder.build(document, handles, panel, grid.Id, first.Id, 3, true);
            testCase.verifyFalse(opaque.geometryAvailable);
            testCase.verifyFalse(opaque.geometryPending);
        end

        function nativeInputsFollowMultilineFitGrowthAndShrink(testCase)
            % nativeInputsFollowMultilineFitGrowthAndShrink Keep realized fit observations fresh without source edits.
            % Guarantee and failure mode: shared with sharedSnapshotRemainsIndependentOfLaterNativeGeometry.
            [document, handles, panel, grid, first, ~, cleanup, registry] = ...
                testCase.renderGrid({"fit", "1x"}, [60 70]);
            testCase.addTeardown(@() delete(cleanup));
            builder = yamada.ui.GridLayoutOverlayDataBuilder();
            baseline = builder.build(document, handles, panel, grid.Id, first.Id, 1, true);
            testCase.assertTrue(baseline.geometryAvailable);
            stamp = builder.nativeInputs(handles, panel);
            native = handles(first.Id);
            original = native.Text;
            native.Text = ["Line one"; "Line two"; "Line three"];
            testCase.waitForLayout(handles(grid.Id));
            grown = builder.build(document, handles, panel, grid.Id, first.Id, 2, true);
            testCase.assertTrue(grown.geometryAvailable);
            testCase.verifyGreaterThan(grown.rowTracks(1).bounds(4), baseline.rowTracks(1).bounds(4));
            testCase.verifyNotEqual(builder.nativeInputs(handles, panel), stamp);
            native.Text = original;
            testCase.waitForLayout(handles(grid.Id));
            shrunk = builder.build(document, handles, panel, grid.Id, first.Id, 3, true);
            testCase.assertTrue(shrunk.geometryAvailable);
            testCase.verifyEqual(shrunk.rowBoundaries, baseline.rowBoundaries, "AbsTol", 1);
        end

        function sharesAxisStatesWhilePreservingOpaqueTrackRejection(testCase)
            % sharesAxisStatesWhilePreservingOpaqueTrackRejection Read each grid once and keep expression-backed axes locked.
            % Guarantee and failure mode: shared with distinguishesPendingNativeGeometryFromSourceAmbiguity.
            builder = yamada.ui.GridLayoutOverlayDataBuilder();
            tracks = ["{40, 50}", "{60, 70}"];
            for opaqueCount = 0:2
                tracks(1:opaqueCount) = "unresolvedTracks";
                [document, handles, panel, grid, ~, second, cleanup] = testCase.renderSource(tracks(1), tracks(2));
                testCase.addTeardown(@() delete(cleanup));
                actual = builder.build(document, handles, panel, grid.Id, second.Id, 7, true);
                if opaqueCount == 0
                    testCase.verifyEqual(actual, builder.build(document, handles, panel, grid.Id, second.Id, 7));
                else
                    testCase.verifyFalse(actual.geometryAvailable);
                    testCase.verifySubstring(actual.readOnlyReason, "source-backed");
                end
            end
        end

        function alignsNestedFitTracksInAnOffsetParentCell(testCase)
            % alignsNestedFitTracksInAnOffsetParentCell Avoid adding nested grid coordinates twice.
            % Guarantee and failure mode: shared with publishesFixedTrackBoundsAndImmediateChildren.

            document = yamada.model.NewAppFactory.createEmpty("NestedFitGridApp");
            outer = document.insertComponent("uigridlayout", document.RootComponentId);
            document.setProperty(outer.Id, struct("Path", "RowHeight", "Value", {{180, "1x"}}));
            document.setProperty(outer.Id, struct("Path", "ColumnWidth", "Value", {{230, "1x"}}));
            document.setProperty(outer.Id, struct("Path", "Padding", "Value", {[13 17 19 23]}));
            inner = document.insertComponent("uigridlayout", outer.Id);
            document.setProperty(inner.Id, struct("Path", "Layout.Row", "Value", {2}));
            document.setProperty(inner.Id, struct("Path", "Layout.Column", "Value", {2}));
            document.setProperty(inner.Id, struct("Path", "RowHeight", "Value", {{"fit", "1x"}}));
            document.setProperty(inner.Id, struct("Path", "ColumnWidth", "Value", {{"fit", "1x"}}));
            document.setProperty(inner.Id, struct("Path", "Padding", "Value", {[5 7 11 13]}));
            label = document.insertComponent("uilabel", inner.Id);
            document.setProperty(label.Id, struct("Path", "Text", "Value", {"Nested fit label"}));
            button = document.insertComponent("uibutton", inner.Id);
            document.setProperty(button.Id, struct("Path", "Layout.Row", "Value", {2}));
            document.setProperty(button.Id, struct("Path", "Layout.Column", "Value", {2}));

            figure = yamada.ui.createEditorFigure("Visible", "on", "Position", [100 100 800 600]);
            cleanup = onCleanup(@() GridLayoutOverlayDataBuilderTest.deleteIfValid(figure));
            panel = uipanel(figure, "Position", [21 31 760 560]);
            renderer = yamada.ui.PreviewRenderer();
            [handles, diagnostics] = renderer.render(document, panel);
            testCase.verifyEmpty(diagnostics);
            GridLayoutOverlayDataBuilderTest.waitForLayout(handles(inner.Id));
            builder = yamada.ui.GridLayoutOverlayDataBuilder();
            data = builder.build( ...
                document, handles, panel, inner.Id, label.Id, 15);

            testCase.assertTrue(data.geometryAvailable, data.readOnlyReason);
            % Compare canvas boundaries with independent realized component rectangles.
            labelBounds = double(getpixelposition(handles(label.Id), true));
            panelBounds = double(getpixelposition(panel, true));
            labelBounds(1:2) = labelBounds(1:2) - panelBounds(1:2);
            testCase.verifyEqual(data.columnTracks(1).bounds([1 3]), ...
                labelBounds([1 3]), "AbsTol", 1);
            testCase.verifyEqual(data.rowTracks(1).bounds([2 4]), ...
                labelBounds([2 4]), "AbsTol", 1);
            testCase.verifyEqual(data.innerBounds(1), labelBounds(1), "AbsTol", 1);
            testCase.verifyEqual(data.innerBounds(2) + data.innerBounds(4), ...
                labelBounds(2) + labelBounds(4), "AbsTol", 1);
            clear cleanup
        end

        function reconstructsFitTrackGeometryFromRealizedChildren(testCase)
            % reconstructsFitTrackGeometryFromRealizedChildren Align fit tracks with public child bounds.

            [document, handles, panel, grid, ~, second, cleanup] = ...
                testCase.renderGrid({'fit', '1x'}, {'1x', '1x'});
            testCase.addTeardown(@() delete(cleanup));
            builder = yamada.ui.GridLayoutOverlayDataBuilder();
            data = builder.build(document, handles, panel, grid.Id, second.Id, 8);

            testCase.verifyTrue(data.editable);
            testCase.verifyTrue(data.geometryAvailable, data.readOnlyReason);
            testCase.verifyEqual(data.readOnlyReason, "");
            secondIndex = find(string({data.children.id}) == second.Id, 1);
            testCase.verifyEqual(data.children(secondIndex).bounds([2 4]), ...
                data.rowTracks(2).bounds([2 4]), "AbsTol", 1);
            testCase.verifyEqual(data.rowTracks(1).bounds(2) + ...
                data.rowTracks(1).bounds(4), data.innerBounds(2) + data.innerBounds(4), ...
                "AbsTol", 1);
        end

        function reconstructsFitOverflowWithCollapsedFlexibleTrack(testCase)
            % reconstructsFitOverflowWithCollapsedFlexibleTrack Follow native fit overflow below the grid interior.
            [document, handles, panel, grid, first, second, cleanup] = ...
                testCase.renderGrid({700, "fit", "1x"}, [60 70]);
            testCase.addTeardown(@() delete(cleanup));
            data = yamada.ui.GridLayoutOverlayDataBuilder().build(document, handles, panel, grid.Id, second.Id, 1);
            testCase.assertTrue(data.geometryAvailable, data.readOnlyReason);
            child = data.children(string({data.children.id}) == second.Id);
            testCase.verifyEqual(data.rowTracks(2).bounds([2 4]), child.bounds([2 4]), "AbsTol", 1);
            testCase.verifyEqual(data.rowTracks(3).bounds(4), 0, "AbsTol", 1e-8);
            testCase.verifyLessThan(data.rowTracks(3).bounds(2), data.innerBounds(2));
            testCase.verifyEqual(data.children(string({data.children.id}) == first.Id).bounds(4), 700, "AbsTol", 1);
        end

        function reconstructsAmbiguousFitSpans(testCase)
            % reconstructsAmbiguousFitSpans Preserve measured spans and publish usable inferred rows.
            root = fileparts(fileparts(mfilename("fullpath")));
            for name = ["DisjointSpans", "OverlapCross"]
                path = fullfile(root, "fixtures", "fit-spans", name + ".m");
                document = yamada.source.AppSourceParser.parseFile(path);
                grid = document.getComponentByName("Grid");
                figure = yamada.ui.createEditorFigure("Visible", "on", "Position", [100 100 800 600]);
                cleanup = onCleanup(@() GridLayoutOverlayDataBuilderTest.deleteIfValid(figure));
                panel = uipanel(figure, "Position", [1 1 760 560]);
                [handles, diagnostics, canvas] = yamada.ui.PreviewRenderer().render(document, panel);
                testCase.verifyEmpty(diagnostics);
                GridLayoutOverlayDataBuilderTest.waitForLayout(handles(grid.Id));
                data = yamada.ui.GridLayoutOverlayDataBuilder().build(document, handles, canvas, grid.Id, grid.Id, 1, true);
                testCase.assertTrue(data.geometryAvailable, name + ": " + data.readOnlyReason);
                testCase.verifyFalse(data.geometryPending);
                testCase.verifyGreaterThanOrEqual(data.rowBoundaries(:, 4), 0);
                for child = data.children
                    top = data.rowBoundaries(child.rowStart, 2) + data.rowBoundaries(child.rowStart, 4);
                    bottom = data.rowBoundaries(child.rowEnd, 2);
                    testCase.verifyEqual([bottom, top-bottom], child.bounds([2 4]), "AbsTol", 1.5);
                end
                if name == "DisjointSpans"
                    heights = data.rowBoundaries(:, 4);
                    testCase.verifyEqual(heights([1 3]), heights([2 4]), "AbsTol", 1e-8);
                end
                if name == "OverlapCross"
                    rows = data.rowBoundaries;
                    testCase.verifyEqual(rows([1 5], 4), [0; 0], "AbsTol", 1e-8);
                    gaps = rows(1:end-1, 2) - sum(rows(2:end, [2 4]), 2);
                    testCase.verifyEqual(gaps, [0; 10; 10; 0], "AbsTol", 1e-8);
                end
                clear cleanup
            end
        end

        function reconstructsFlexibleTrackRatiosWithPaddingAndSpacing(testCase)
            % reconstructsFlexibleTrackRatiosWithPaddingAndSpacing Preserve measured flexible proportions.

            [document, handles, panel, grid, ~, second, cleanup] = ...
                testCase.renderGrid({40, "1x"}, {"1x", "2x"});
            testCase.addTeardown(@() delete(cleanup));
            builder = yamada.ui.GridLayoutOverlayDataBuilder();
            data = builder.build(document, handles, panel, grid.Id, second.Id, 12);

            testCase.verifyTrue(data.geometryAvailable, data.readOnlyReason);
            testCase.verifyEqual(string({data.columnTracks.kind}), ["flexible", "flexible"]);
            testCase.verifyEqual(data.columnTracks(2).bounds(3) / ...
                data.columnTracks(1).bounds(3), 2, "AbsTol", 0.02);
            testCase.verifyEqual(data.columnTracks(1).bounds(1), data.innerBounds(1), ...
                "AbsTol", 1);
        end

        function publishesSpanningChildAgainstMeasuredTrackBounds(testCase)
            % publishesSpanningChildAgainstMeasuredTrackBounds Preserve an explicit span without size inference.

            document = yamada.model.NewAppFactory.createEmpty("SpanningGridOverlayApp");
            grid = document.insertComponent("uigridlayout", document.RootComponentId);
            document.setProperty(grid.Id, struct("Path", "RowHeight", "Value", {{40, "1x"}}));
            document.setProperty(grid.Id, struct("Path", "ColumnWidth", "Value", {{60, "1x"}}));
            document.setProperty(grid.Id, struct("Path", "RowSpacing", "Value", {8}));
            document.setProperty(grid.Id, struct("Path", "ColumnSpacing", "Value", {9}));
            document.setProperty(grid.Id, struct("Path", "Padding", "Value", {[5 6 7 8]}));
            child = document.insertComponent("uilabel", grid.Id);
            document.setProperty(child.Id, struct("Path", "Layout.Row", "Value", {[1 2]}));
            document.setProperty(child.Id, struct("Path", "Layout.Column", "Value", {[1 2]}));

            figure = yamada.ui.createEditorFigure("Visible", "on", "Position", [100 100 800 600]);
            cleanup = onCleanup(@() GridLayoutOverlayDataBuilderTest.deleteIfValid(figure));
            panel = uipanel(figure, "Position", [1 1 760 560]);
            renderer = yamada.ui.PreviewRenderer();
            [handles, diagnostics] = renderer.render(document, panel);
            testCase.verifyEmpty(diagnostics);
            GridLayoutOverlayDataBuilderTest.waitForLayout(handles(grid.Id));

            builder = yamada.ui.GridLayoutOverlayDataBuilder();
            data = builder.build(document, handles, panel, grid.Id, child.Id, 14);

            testCase.verifyTrue(data.geometryAvailable, data.readOnlyReason);
            testCase.verifyEqual(data.children(1).rowStart, 1);
            testCase.verifyEqual(data.children(1).rowEnd, 2);
            testCase.verifyEqual(data.children(1).columnStart, 1);
            testCase.verifyEqual(data.children(1).columnEnd, 2);
            testCase.verifyEqual(data.children(1).bounds(1), data.innerBounds(1), "AbsTol", 1);
            testCase.verifyEqual(data.children(1).bounds(2), data.innerBounds(2), "AbsTol", 1);
            clear cleanup
        end

        function reconstructsParsedCalculatorFitTracks(testCase)
            % reconstructsParsedCalculatorFitTracks Align parsed fit tracks with Safe Preview cells.

            testPath = mfilename("fullpath");
            projectRoot = fileparts(fileparts(fileparts(testPath)));
            document = yamada.source.AppSourceParser.parseFile(fullfile(projectRoot, ...
                "tests", "fixtures", "SimpleCalculatorApp.m"));
            grid = document.getComponentByName("GridLayout");
            figure = yamada.ui.createEditorFigure("Visible", "on", "Position", [100 100 800 600]);
            cleanup = onCleanup(@() GridLayoutOverlayDataBuilderTest.deleteIfValid(figure));
            panel = uipanel(figure, "Position", [1 1 760 560]);
            renderer = yamada.ui.PreviewRenderer();
            [handles, diagnostics] = renderer.render(document, panel);
            testCase.verifyEmpty(diagnostics);
            GridLayoutOverlayDataBuilderTest.waitForLayout(handles(grid.Id));

            builder = yamada.ui.GridLayoutOverlayDataBuilder();
            data = builder.build(document, handles, panel, grid.Id, grid.Id, 9);
            testCase.verifyTrue(data.geometryAvailable, data.readOnlyReason);
            testCase.verifyEqual(numel(data.rowTracks), 5);
            testCase.verifyEqual(numel(data.columnTracks), 2);
            testCase.verifyEqual(data.rowTracks(1).bounds(2) + ...
                data.rowTracks(1).bounds(4), data.innerBounds(2) + data.innerBounds(4), ...
                "AbsTol", 1);
            testCase.verifyEqual(data.columnTracks(1).bounds(1), data.innerBounds(1), ...
                "AbsTol", 1);
            testCase.verifyEqual(data.columnTracks(end).bounds(1) + ...
                data.columnTracks(end).bounds(3), data.innerBounds(1) + data.innerBounds(3), ...
                "AbsTol", 1);
            clear cleanup
        end

        function reconstructsParsedControlGalleryFitTracks(testCase)
            % reconstructsParsedControlGalleryFitTracks Include decorated control bounds in fit rows.

            document = yamada.source.AppSourceParser.parseFile(yamadaFixturePath("ControlGalleryApp.m"));
            grid = document.getComponentByName("FormGrid");
            selected = document.getComponentByName("DueDatePicker");
            figure = yamada.ui.createEditorFigure("Visible", "on", "Position", [100 100 800 600]);
            cleanup = onCleanup(@() GridLayoutOverlayDataBuilderTest.deleteIfValid(figure));
            panel = uipanel(figure, "Position", [1 1 760 560]);
            renderer = yamada.ui.PreviewRenderer();
            [handles, diagnostics] = renderer.render(document, panel);
            testCase.verifyEmpty(diagnostics);
            GridLayoutOverlayDataBuilderTest.waitForLayout(handles(grid.Id));

            builder = yamada.ui.GridLayoutOverlayDataBuilder();
            data = builder.build(document, handles, panel, grid.Id, selected.Id, 10);

            testCase.verifyTrue(data.geometryAvailable, data.readOnlyReason);
            testCase.verifyTrue(data.editable, data.readOnlyReason);
            testCase.verifyEqual(numel(data.rowTracks), 8);
            testCase.verifyEqual(string({data.rowTracks.kind}), repmat("fit", 1, 8));
            slider = document.getComponentByName("IntensitySlider");
            sliderPreview = handles(slider.Id);
            testCase.verifyGreaterThan(data.rowTracks(4).bounds(4), ...
                double(sliderPreview.Position(4)) + 20);
            testCase.verifyEqual(data.rowTracks(4).bounds(4), ...
                double(sliderPreview.OuterPosition(4)), "AbsTol", 1);
            for row = [6 7]
                rowChildren = data.children([data.children.rowStart] == row & ...
                    [data.children.rowEnd] == row);
                lower = min(arrayfun(@(child) child.bounds(2), rowChildren));
                upper = max(arrayfun(@(child) child.bounds(2) + child.bounds(4), rowChildren));
                testCase.verifyEqual(data.rowTracks(row).bounds(4), upper - lower, "AbsTol", 1);
            end
            clear cleanup
        end

        function publishesAdjacentCollapsedFitTracks(testCase)
            % publishesAdjacentCollapsedFitTracks Keep every adjacent empty fit track addressable.
            % Guarantee: empty fit tracks, alone or adjacent, stay addressable at zero size and in the correct position.
            % Failure mode: adjacent collapsed tracks get overlapping or shifted bounds, so the overlay addresses the wrong track.

            document = yamada.model.NewAppFactory.createEmpty("AdjacentCollapsedFitGridApp");
            grid = document.insertComponent("uigridlayout", document.RootComponentId);
            document.setProperty(grid.Id, struct("Path", "RowHeight", "Value", {{"fit", "fit", "1x"}}));
            document.setProperty(grid.Id, struct("Path", "ColumnWidth", "Value", {{"fit", "fit", "1x"}}));
            child = document.insertComponent("uilabel", grid.Id);
            document.setProperty(child.Id, struct("Path", "Layout.Row", "Value", {3}));
            document.setProperty(child.Id, struct("Path", "Layout.Column", "Value", {3}));

            figure = yamada.ui.createEditorFigure("Visible", "on", "Position", [100 100 800 600]);
            cleanup = onCleanup(@() GridLayoutOverlayDataBuilderTest.deleteIfValid(figure));
            panel = uipanel(figure, "Position", [1 1 760 560]);
            renderer = yamada.ui.PreviewRenderer();
            [handles, diagnostics] = renderer.render(document, panel);
            testCase.verifyEmpty(diagnostics);
            GridLayoutOverlayDataBuilderTest.waitForLayout(handles(grid.Id));

            builder = yamada.ui.GridLayoutOverlayDataBuilder();
            data = builder.build(document, handles, panel, grid.Id, child.Id, 13);

            testCase.verifyTrue(data.geometryAvailable, data.readOnlyReason);
            testCase.verifyEqual(data.rowTracks(1).bounds(4), 0, "AbsTol", 1);
            testCase.verifyEqual(data.rowTracks(2).bounds(4), 0, "AbsTol", 1);
            testCase.verifyEqual(data.rowTracks(1).bounds(2), ...
                data.innerBounds(2) + data.innerBounds(4), "AbsTol", 1);
            testCase.verifyEqual(data.columnTracks(1).bounds(3), 0, "AbsTol", 1);
            testCase.verifyEqual(data.columnTracks(2).bounds(3), 0, "AbsTol", 1);
            changes = yamada.model.GridChildPlacementPlanner.move( ...
                document, grid.Id, child.Id, 1, 1, 3, 3);
            document.applyGridLayoutEdit(grid.Id, changes);
            testCase.verifyEqual(child.getProperty("Layout.Row").LiteralValue, 1);
            testCase.verifyEqual(child.getProperty("Layout.Column").LiteralValue, 1);
            clear cleanup
        end
    end

    methods (Test, TestTags = {'fast'})
    end

    methods (Access = private)
        function [document, handles, panel, grid, first, second, cleanup, registry] = ...
                renderGrid(testCase, rowHeight, columnWidth)
            % renderGrid Render one stable safe-preview grid with two immediate children.
            arguments (Input)
                testCase (1, 1) GridLayoutOverlayDataBuilderTest
                rowHeight
                columnWidth
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                handles dictionary
                panel (1, 1) matlab.ui.container.Panel
                grid (1, 1) yamada.model.ComponentRecord
                first (1, 1) yamada.model.ComponentRecord
                second (1, 1) yamada.model.ComponentRecord
                cleanup (1, 1) onCleanup
                registry (1, 1) yamada.model.ComponentRegistry
            end

            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("GridOverlayApp");
            grid = document.insertComponent("uigridlayout", document.RootComponentId);
            document.setProperty(grid.Id, struct("Path", "RowHeight", "Value", {rowHeight}));
            document.setProperty(grid.Id, struct("Path", "ColumnWidth", "Value", {columnWidth}));
            document.setProperty(grid.Id, struct("Path", "RowSpacing", "Value", {8}));
            document.setProperty(grid.Id, struct("Path", "ColumnSpacing", "Value", {9}));
            document.setProperty(grid.Id, struct("Path", "Padding", "Value", {[5 6 7 8]}));
            first = document.insertComponent("uilabel", grid.Id);
            second = document.insertComponent("uilabel", grid.Id);
            document.setProperty(second.Id, struct("Path", "Layout.Row", "Value", {2}));
            document.setProperty(second.Id, struct("Path", "Layout.Column", "Value", {2}));

            figure = yamada.ui.createEditorFigure("Visible", "on", "Position", [100 100 800 600]);
            cleanup = onCleanup(@() GridLayoutOverlayDataBuilderTest.deleteIfValid(figure));
            panel = uipanel(figure, "Position", [1 1 760 560]);
            renderer = yamada.ui.PreviewRenderer();
            [handles, diagnostics] = renderer.render(document, panel);
            testCase.verifyEmpty(diagnostics);
            GridLayoutOverlayDataBuilderTest.waitForLayout(handles(grid.Id));
        end
    end

    methods (Access = private)
        function [document, handles, panel, grid, first, second, cleanup] = renderSource(testCase, rowHeight, columnWidth)
            % renderSource Render the renderGrid layout parsed from source whose tracks are the given source text.
            %   The fixture is source text only and its class is never executed.
            arguments (Input)
                testCase (1, 1) GridLayoutOverlayDataBuilderTest
                rowHeight (1, 1) string
                columnWidth (1, 1) string
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                handles dictionary
                panel (1, 1) matlab.ui.container.Panel
                grid (1, 1) yamada.model.ComponentRecord
                first (1, 1) yamada.model.ComponentRecord
                second (1, 1) yamada.model.ComponentRecord
                cleanup (1, 1) onCleanup
            end

            % Parse the same grid, spacing, and placements that renderGrid sets through commands.
            source = strjoin(["classdef GridOverlayApp < handle", "properties", "UIFigure", "Grid", "First", "Second", "end", ...
                "methods", "function app = GridOverlayApp", "createComponents(app);", "end", ...
                "function createComponents(app)", "app.UIFigure = uifigure(Visible='off');", ...
                "app.Grid = uigridlayout(app.UIFigure);", "app.Grid.RowHeight = " + rowHeight + ";", ...
                "app.Grid.ColumnWidth = " + columnWidth + ";", "app.Grid.RowSpacing = 8;", ...
                "app.Grid.ColumnSpacing = 9;", "app.Grid.Padding = [5 6 7 8];", ...
                "app.First = uilabel(app.Grid);", "app.Second = uilabel(app.Grid);", ...
                "app.Second.Layout.Row = 2;", "app.Second.Layout.Column = 2;", "end", "end", "end"], sprintf("\r\n"));
            document = yamada.source.AppSourceParser.parseText(source);
            grid = document.getComponentByName("Grid");
            first = document.getComponentByName("First");
            second = document.getComponentByName("Second");

            % Render in a visible editor figure so native layout settles.
            figure = yamada.ui.createEditorFigure("Visible", "on", "Position", [100 100 800 600]);
            cleanup = onCleanup(@() GridLayoutOverlayDataBuilderTest.deleteIfValid(figure));
            panel = uipanel(figure, "Position", [1 1 760 560]);
            handles = yamada.ui.PreviewRenderer().render(document, panel);
            GridLayoutOverlayDataBuilderTest.waitForLayout(handles(grid.Id));
        end
    end

    methods (Static, Access = private)
        function waitForLayout(grid)
            % waitForLayout Wait for native grid bounds and browser-delivered child positions.
            arguments (Input)
                grid (1, 1) matlab.ui.container.GridLayout
            end

            prior = zeros(1, 4);
            stableCount = 0;
            for index = 1:40
                drawnow;
                pause(0.05);
                current = double(grid.OuterPosition);
                if all(current(3:4) > 100) && isequal(current, prior)
                    stableCount = stableCount + 1;
                else
                    stableCount = 0;
                end
                if stableCount >= 2
                    % The outer bounds can settle before the throttled child updates.
                    yamada.ui.waitForPreviewLayout(ancestor(grid, "figure"), grid);
                    return
                end
                prior = current;
            end
            error("yamada:GridLayoutOverlayDataBuilderTest:UnstableLayout", ...
                "GridLayout geometry did not stabilize in the test figure.");
        end

        function deleteIfValid(value)
            % deleteIfValid Delete the editor-owned test figure when it remains valid.
            arguments (Input)
                value
            end

            if isvalid(value)
                delete(value);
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
