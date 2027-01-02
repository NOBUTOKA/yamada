classdef GridLayoutStatePolicyTest < matlab.unittest.TestCase
    % GridLayoutStatePolicyTest Verify finite grid effects and source-edit safety.
    %   Fixtures keep explicit source occurrences independent of effective tracks,
    %   default child placement, Copy/Paste, and Preview projection.

    methods (Test, TestTags = {'fast', 'model', 'parser', 'generation', 'roundtrip'})
        % Guarantee: shared grid results are invalidated by source, membership, and coupled changes.
        % Failure mode: a cached grid state survives a change and certifies placement on stale tracks.
        function committedPlacementProjectsPrivateGridValues(testCase)
            % committedPlacementProjectsPrivateGridValues Pad grid tracks for a committed placement and keep it in source.
            [document, registry, grid] = testCase.fixture(["app.Grid = uigridlayout(app.UIFigure);", ...
                "app.First = uibutton(app.Grid);", "app.Second = uibutton(app.Grid);"]);
            first = document.getComponentByName("First");
            document.setProperty(first.Id, struct("Path", "Layout.Row", "Value", {3}));

            actual = testCase.state(document, registry, grid, "RowHeight");
            testCase.verifyTrue(actual.IsKnown);
            testCase.verifyTrue(yamada.model.GridLayoutStatePolicy.equivalent(actual.EffectiveValue, {"1x", "1x", "1x"}));
            testCase.verifyEqual(testCase.state(document, registry, first, "Layout.Row").EffectiveValue, 3);
            source = yamada.source.RoundTripGenerator().generate(document);
            parsed = yamada.source.AppSourceParser.parseText(source);
            parsedFirst = parsed.getComponentByName("First");
            testCase.verifyEqual(testCase.state(parsed, registry, parsedFirst, "Layout.Row").EffectiveValue, 3);
        end

        function independentPendingSettingsDoNotCombineGridSource(testCase)
            % independentPendingSettingsDoNotCombineGridSource Keep independent additions out of shared placement plans.
            [document, registry, grid] = testCase.fixture(["app.Grid = uigridlayout(app.UIFigure, [2 2]);", ...
                "app.First = uibutton(app.Grid);", "app.Second = uibutton(app.Grid);"]);
            first = document.getComponentByName("First");
            second = document.getComponentByName("Second");
            document.setProperty(first.Id, struct("Path", "FontSize", "Value", {14}));
            document.setProperty(second.Id, struct("Path", "FontSize", "Value", {15}));
            testCase.verifyFalse(yamada.model.GridLayoutStatePolicy.requiresCombinedPlan(first, document));
            testCase.verifyTrue(testCase.state(document, registry, grid, "RowHeight").IsKnown);
            testCase.verifyEqual(testCase.state(document, registry, second, "Layout.Column").EffectiveValue, 2);
            source = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyEqual(count(source, "app.First.FontSize"), 1);
            testCase.verifyEqual(count(source, "app.Second.FontSize"), 1);
            testCase.verifyEqual(document.HistoryIndex, 2);
            document.undo();
            testCase.verifyEmpty(second.getProperty("FontSize"));
            document.redo();
            testCase.verifyEqual(second.getProperty("FontSize").LiteralValue, 15);
            parsed = yamada.source.AppSourceParser.parseText(source);
            testCase.verifyEqual(parsed.getComponentByName("First").getProperty("FontSize").LiteralValue, 14);
            testCase.verifyEqual(parsed.getComponentByName("Second").getProperty("FontSize").LiteralValue, 15);
        end

        function logicalChangesInvalidateIndependentGridPlan(testCase)
            % logicalChangesInvalidateIndependentGridPlan Recompute shared plans when coupled settings are introduced.
            % Guarantee and failure mode: shared with committedPlacementProjectsPrivateGridValues.
            [document, registry, grid] = testCase.fixture(["app.Grid = uigridlayout(app.UIFigure, [2 2]);", ...
                "app.First = uibutton(app.Grid);", "app.Second = uibutton(app.Grid);"]);
            first = document.getComponentByName("First");
            second = document.getComponentByName("Second");
            document.setProperty(first.Id, struct("Path", "FontSize", "Value", {14}));
            document.setProperty(second.Id, struct("Path", "FontSize", "Value", {15}));
            document.applyGridLayoutEdit(grid.Id, [struct("ComponentId", first.Id, "Path", "Layout.Row", "Value", 3), ...
                struct("ComponentId", second.Id, "Path", "Layout.Column", "Value", 3)]);
            source = yamada.source.RoundTripGenerator().generate(document);
            parsed = yamada.source.AppSourceParser.parseText(source);
            actual = parsed.getComponentByName("Grid");
            for path = ["RowHeight", "ColumnWidth"]
                before = testCase.state(document, registry, grid, path);
                after = testCase.state(parsed, registry, actual, path);
                testCase.verifyTrue(before.IsKnown && after.IsKnown);
                testCase.verifyTrue(yamada.model.GridLayoutStatePolicy.equivalent(before.EffectiveValue, after.EffectiveValue));
            end
        end

        function unreviewedMemberEffectKeepsCoupledTracksUnknown(testCase)
            % unreviewedMemberEffectKeepsCoupledTracksUnknown Do not overwrite conservative shared state.
            [document, registry, grid] = testCase.fixture(["app.Grid = uigridlayout(app.UIFigure);", ...
                "app.First = uibutton(app.Grid);", "app.First.Layout = layoutValue;"]);
            result = testCase.state(document, registry, grid, "RowHeight");
            testCase.verifyFalse(result.IsKnown);
            testCase.verifyEqual(result.ReasonCode, "unreviewed-effect");
        end

        function trackComparisonRequiresTheAuditedPolicy(testCase)
            % trackComparisonRequiresTheAuditedPolicy Keep similarly named table properties in their own schema.
            ordinary = yamada.model.PropertyState(yamada.model.PropertyDefinition("ColumnWidth"));
            ordinary = ordinary.withEffective("fit", true);
            testCase.verifyTrue(yamada.model.PropertyStateResolver.matchesRequested(ordinary, 'fit'));
            ordinary = ordinary.withEffective({100, 200}, true);
            testCase.verifyFalse(yamada.model.PropertyStateResolver.matchesRequested(ordinary, [100 200]));
            definition = yamada.model.PropertyDefinition("ColumnWidth", [], false, true, ...
                struct("application", struct("effectStatus", "modeled", "valuePolicy", "gridTracks")));
            audited = yamada.model.PropertyState(definition).withEffective({100, 200}, true);
            testCase.verifyTrue(yamada.model.PropertyStateResolver.matchesRequested(audited, [100 200]));
        end

        % Guarantee: modeled grid state follows native padding, automatic placement, and creation order.
        % Failure mode: the model fills earlier holes, uses file order, or ignores implicit tracks that MATLAB adds.
        function creationOrderUsesTheInitializerTraceRatherThanFileOrder(testCase)
            % creationOrderUsesTheInitializerTraceRatherThanFileOrder Record creation events even without named arguments.
            body = ["createGrid(app);", "createChildren(app);", "end", "function createChildren(app)", ...
                "app.First = uibutton(app.Grid);", "app.Second = uibutton(app.Grid);", "end", ...
                "function createGrid(app)", "app.Grid = uigridlayout(app.UIFigure, [1 1]);"];
            [document, registry, grid] = testCase.fixture(body);
            first = document.getComponentByName("First");
            second = document.getComponentByName("Second");
            testCase.verifyLessThan(grid.Metadata.InitializationCreationSequence, first.Metadata.InitializationCreationSequence);
            testCase.verifyGreaterThan(grid.SourceSpans.Creation.StartOffset, first.SourceSpans.Creation.StartOffset);
            testCase.verifyEqual(testCase.state(document, registry, second, "Layout.Row").EffectiveValue, 2);
            testCase.verifyEqual(testCase.state(document, registry, grid, "RowHeight").EffectiveValue, {"1x", "1x"});
        end

        function occupiedTracksArePaddedWithoutChangingTheirSource(testCase)
            % occupiedTracksArePaddedWithoutChangingTheirSource Resolve occupancy rather than trusting the last literal.
            for axis = ["Row", "Column"]
                path = "RowHeight";
                if axis == "Column", path = "ColumnWidth"; end
                body = ["app.Grid = uigridlayout(app.UIFigure, [2 2]);", ...
                    "app.First = uibutton(app.Grid);", "app.First.Layout." + axis + " = [2 4];", ...
                    "app.Grid." + path + " = {50};"];
                [document, registry, grid] = testCase.fixture(body);
                before = grid.settingSnapshot();
                state = testCase.state(document, registry, grid, path);
                testCase.verifyTrue(state.IsKnown);
                testCase.verifyEqual(state.ExplicitValue, {50});
                testCase.verifyEqual(state.EffectiveValue, {50, "1x", "1x", "1x"});
                testCase.verifyEqual(SourceAssertions.retained(grid.settingSnapshot(), before), SourceAssertions.semantics(before));
                testCase.verifyFalse(document.IsDirty);
                testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), document.OriginalText);
                testCase.verifyFalse(yamada.model.PropertyStateResolver.matchesRequested(state, {50}));
            end
        end

        function movingOutReleasesImplicitTracksAndRetainsFitTokens(testCase)
            % movingOutReleasesImplicitTracksAndRetainsFitTokens Recompute padding from current occupancy.
            body = ["app.Grid = uigridlayout(app.UIFigure, RowHeight={'fit', 200}, ColumnWidth={110, 210});", ...
                "app.First = uibutton(app.Grid);", "app.First.Layout.Row = 4;", ...
                "app.First.Layout.Row = 1;"];
            [document, registry, grid] = testCase.fixture(body);
            testCase.verifyEqual(testCase.state(document, registry, grid, "RowHeight").EffectiveValue, {'fit', 200});
            body(end + 1) = "app.Grid.RowHeight = {50};";
            [document, registry, grid] = testCase.fixture(body);
            testCase.verifyEqual(testCase.state(document, registry, grid, "RowHeight").EffectiveValue, {50});
            body = [body(1:3), "app.Grid.RowHeight = {60};", "app.First.Layout.Row = 1;"];
            [document, registry, grid] = testCase.fixture(body);
            testCase.verifyEqual(testCase.state(document, registry, grid, "RowHeight").EffectiveValue, {60});
        end

        function automaticPlacementFollowsTheLastOccupiedCell(testCase)
            % automaticPlacementFollowsTheLastOccupiedCell Preserve creation order and do not fill earlier holes.
            body = ["app.Grid = uigridlayout(app.UIFigure, [2 2]);", "app.First = uibutton(app.Grid);", ...
                "app.First.Layout.Row = 2;", "app.First.Layout.Column = 2;", "app.Second = uibutton(app.Grid);", ...
                "app.Third = uibutton(app.Grid);"];
            [document, registry, grid] = testCase.fixture(body);
            second = document.getComponentByName("Second");
            third = document.getComponentByName("Third");
            testCase.verifyEqual(testCase.state(document, registry, second, "Layout.Row").EffectiveValue, 3);
            testCase.verifyEqual(testCase.state(document, registry, second, "Layout.Column").EffectiveValue, 1);
            testCase.verifyEqual(testCase.state(document, registry, third, "Layout.Row").EffectiveValue, 3);
            testCase.verifyEqual(testCase.state(document, registry, third, "Layout.Column").EffectiveValue, 2);
            testCase.verifyEqual(testCase.state(document, registry, grid, "RowHeight").EffectiveValue, {"1x", "1x", "1x"});
            testCase.verifyEmpty(second.getProperty("Layout.Row"));
            testCase.verifyLessThan(grid.Metadata.InitializationCreationSequence, second.Metadata.InitializationCreationSequence);
        end

        function positionalSizeAndConstructorTrackOverridesAreResolved(testCase)
            % positionalSizeAndConstructorTrackOverridesAreResolved Distinguish positional shape from later named setters.
            body = "app.Grid = uigridlayout(app.UIFigure, [3 4], RowHeight={55}, ColumnWidth=[65 75]);";
            [document, registry, grid] = testCase.fixture(body);
            testCase.verifyEqual(testCase.state(document, registry, grid, "RowHeight").EffectiveValue, {55});
            state = testCase.state(document, registry, grid, "ColumnWidth");
            testCase.verifyEqual(state.EffectiveValue, {65, 75});
            testCase.verifyTrue(yamada.model.PropertyStateResolver.matchesRequested(state, [65 75]));
            body = "app.Grid = uigridlayout(app.UIFigure, [3 4]);";
            [document, registry, grid] = testCase.fixture(body);
            testCase.verifyNumElements(testCase.state(document, registry, grid, "RowHeight").EffectiveValue, 3);
            testCase.verifyNumElements(testCase.state(document, registry, grid, "ColumnWidth").EffectiveValue, 4);
        end

        function uncertainPlacementInvalidatesOnlyAffectedTracks(testCase)
            % uncertainPlacementInvalidatesOnlyAffectedTracks Do not replace unknown expressions with earlier literals.
            body = ["app.Grid = uigridlayout(app.UIFigure, RowHeight={100}, ColumnWidth={200});", ...
                "app.First = uibutton(app.Grid);", "app.First.Layout.Row = 1 + 0;"];
            [document, registry, grid] = testCase.fixture(body);
            first = document.getComponentByName("First");
            testCase.verifyFalse(testCase.state(document, registry, grid, "RowHeight").IsKnown);
            testCase.verifyEqual(testCase.state(document, registry, grid, "RowHeight").ReasonCode, "grid-layout");
            testCase.verifyTrue(testCase.state(document, registry, grid, "ColumnWidth").IsKnown);
            testCase.verifyFalse(testCase.state(document, registry, first, "Layout.Row").IsKnown);
            body(end + 1) = "app.First.Layout.Row = 1;";
            [document, registry, grid] = testCase.fixture(body);
            testCase.verifyEqual(testCase.state(document, registry, grid, "RowHeight").EffectiveValue, {100});
        end

        % Guarantee: grid edits whose result would be overridden by occupancy are rejected atomically.
        % Failure mode: a shrink is accepted although occupied tracks restore it at run time.
        function editsLostToOccupancyAreRejectedAtomically(testCase)
            % editsLostToOccupancyAreRejectedAtomically Keep the original setter and user history intact on failure.
            body = ["app.Grid = uigridlayout(app.UIFigure);", "app.Grid.RowHeight = {100, 200};", ...
                "app.First = uibutton(app.Grid);", "app.First.Layout.Row = 2;"];
            [document, registry, grid] = testCase.fixture(body);
            before = grid.settingSnapshot();
            testCase.verifyError(@() document.setProperty(grid.Id, struct("Path", "RowHeight", "Value", {{50}})), ...
                "yamada:DocumentModel:UnsafePropertyEdit");
            testCase.verifyEqual(SourceAssertions.retained(grid.settingSnapshot(), before), SourceAssertions.semantics(before));
            testCase.verifyEqual(grid.getProperty("RowHeight").LiteralValue, {100, 200});
            testCase.verifyEqual(document.HistoryIndex, 0);
            testCase.verifyFalse(document.IsDirty);
            document.setProperty(grid.Id, struct("Path", "RowHeight", "Value", {{50, 60}}));
            source = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyTrue(contains(source, "app.Grid.RowHeight = {50, 60};"));
            testCase.verifyEqual(grid.getSettings("RowHeight").Id, before(1).Location.Id);
            document.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), document.OriginalText);
            document.redo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), source);
        end

        function newTrackSettingsUseVerifiedStyleAndRejectImpossibleSizes(testCase)
            % newTrackSettingsUseVerifiedStyleAndRejectImpossibleSizes Share candidate insertion with final grid-state checks.
            bodies = {"app.Grid = uigridlayout(app.UIFigure, ColumnWidth={100});", ...
                ["app.Grid = uigridlayout(app.UIFigure);", "app.Grid.ColumnWidth = {100};"], ...
                ["app.Grid = uigridlayout(app.UIFigure, ColumnWidth={100});", "app.Grid.Padding = [1 2 3 4];"]};
            for index = 1:numel(bodies)
                [document, registry, grid] = testCase.fixture(bodies{index});
                document.setProperty(grid.Id, struct("Path", "RowHeight", "Value", {{50}}));
                source = yamada.source.RoundTripGenerator().generate(document);
                parsed = yamada.source.AppSourceParser.parseText(source);
                configured = parsed.getComponentByName("Grid");
                method = "assignment";
                if index == 1, method = "nameValue"; end
                testCase.verifyEqual(configured.getSettings("RowHeight").Method, method);
                testCase.verifyEqual(testCase.state(document, registry, grid, "RowHeight").EffectiveValue, {50});
            end
            body = ["app.Grid = uigridlayout(app.UIFigure, ColumnWidth={100});", ...
                "app.First = uibutton(app.Grid);", "app.First.Layout.Row = 2;"];
            [document, registry, grid] = testCase.fixture(body);
            testCase.verifyError(@() document.setProperty(grid.Id, struct("Path", "RowHeight", "Value", {{50}})), ...
                "yamada:DocumentModel:UnsafePropertyEdit");
            testCase.verifyEmpty(grid.getProperty("RowHeight"));
            testCase.verifyEqual(document.HistoryIndex, 0);
            testCase.verifyFalse(document.IsDirty);
        end

        % Guarantee: pending placements are resolved with the source that will actually be emitted.
        % Failure mode: a new child is resolved as created last while generation inserts it earlier.
        function pendingChildPlacementUsesItsActualInsertionBeforeLaterChildren(testCase)
            % pendingChildPlacementUsesItsActualInsertionBeforeLaterChildren Resolve siblings through the same candidate source.
            body = ["app.Grid = uigridlayout(app.UIFigure, [2 2]);", ...
                "app.First = uibutton(app.Grid);", "app.Second = uibutton(app.Grid);"];
            [document, registry, grid] = testCase.fixture(body);
            first = document.getComponentByName("First");
            second = document.getComponentByName("Second");
            document.setProperty(first.Id, struct("Path", "Layout.Row", "Value", {3}));
            testCase.verifyEqual(testCase.state(document, registry, second, "Layout.Row").EffectiveValue, 3);
            testCase.verifyEqual(testCase.state(document, registry, second, "Layout.Column").EffectiveValue, 2);
            testCase.verifyNumElements(testCase.state(document, registry, grid, "RowHeight").EffectiveValue, 3);
            source = yamada.source.RoundTripGenerator().generate(document);
            parsed = yamada.source.AppSourceParser.parseText(source);
            testCase.verifyEqual(testCase.state(document, registry, second, "Layout.Row").EffectiveValue, ...
                testCase.state(parsed, registry, parsed.getComponentByName("Second"), "Layout.Row").EffectiveValue);
        end

        function gridBatchChecksCombinedPlacementsBeforeMutation(testCase)
            % gridBatchChecksCombinedPlacementsBeforeMutation Reject a lost shrink and accept a single atomic move-and-shrink.
            % Guarantee and failure mode: shared with editsLostToOccupancyAreRejectedAtomically.
            body = ["app.Grid = uigridlayout(app.UIFigure);", "app.Grid.RowHeight = {100, 200};", ...
                "app.First = uibutton(app.Grid);", "app.First.Layout.Row = 2;"];
            [document, registry, grid] = testCase.fixture(body);
            first = document.getComponentByName("First");
            changes = struct("ComponentId", grid.Id, "Path", "RowHeight", "Value", {{50}});
            testCase.verifyError(@() document.applyGridLayoutEdit(grid.Id, changes), ...
                "yamada:DocumentModel:UnsafePropertyEdit");
            testCase.verifyEqual(document.HistoryIndex, 0);
            changes(end + 1) = struct("ComponentId", first.Id, "Path", "Layout.Row", "Value", 1);
            document.applyGridLayoutEdit(grid.Id, changes);
            testCase.verifyEqual(testCase.state(document, registry, grid, "RowHeight").EffectiveValue, {50});
            testCase.verifyEqual(document.HistoryIndex, 1);
            document.undo();
            testCase.verifyEqual(first.getProperty("Layout.Row").LiteralValue, 2);
            testCase.verifyEqual(grid.getProperty("RowHeight").LiteralValue, {100, 200});
            document.redo();
            testCase.verifyEqual(testCase.state(document, registry, grid, "RowHeight").EffectiveValue, {50});
        end

        function pendingSettingsUseCombinedSource(testCase)
            % pendingSettingsUseCombinedSource Resolve complete emitted initialization without changing source ownership.
            % Guarantee and failure mode: shared with pendingChildPlacementUsesItsActualInsertionBeforeLaterChildren.
            body = ["app.Grid = uigridlayout(app.UIFigure, ColumnWidth={100});", "app.First = uibutton(app.Grid);"];
            [document, registry, grid] = testCase.fixture(body);
            first = document.getComponentByName("First");
            changes = [struct("ComponentId", grid.Id, "Path", "RowHeight", "Value", {{50, 60}}), ...
                struct("ComponentId", first.Id, "Path", "Layout.Row", "Value", 2)];
            document.applyGridLayoutEdit(grid.Id, changes);
            testCase.verifyEqual(document.HistoryIndex, 1);
            state = testCase.state(document, registry, grid, "RowHeight");
            testCase.verifyTrue(state.IsKnown);
            testCase.verifyEqual(state.EffectiveValue, {50, 60});
            testCase.verifyEqual(state.RequestedValue, {50, 60});
            testCase.verifyEqual(state.ExplicitKind, "literal");
            testCase.verifyFalse(isfield(document.Metadata, "ResolvingCombinedPropertySource"));
            source = yamada.source.RoundTripGenerator().generate(document);
            parsed = yamada.source.AppSourceParser.parseText(source);
            testCase.verifyEqual(testCase.state(parsed, registry, parsed.getComponentByName("Grid"), "RowHeight").EffectiveValue, {50, 60});
            checkpoint = yamada.model.SavedSourceCheckpoint(document, source, fullfile(tempdir, "GridStateFixture.m"));
            testCase.verifyEqual(checkpoint.SourceText, source);
            document.undo();
            testCase.verifyEmpty(grid.getProperty("RowHeight"));
            testCase.verifyEmpty(first.getProperty("Layout.Row"));
        end

        % Guarantee: Copy and Preview use the same effective grid layout without adding settings.
        % Failure mode: Paste or Preview loses implicit placement, or materializes it as explicit source.
        function copyRetainsImplicitPlacementsAndPaddedTracks(testCase)
            % copyRetainsImplicitPlacementsAndPaddedTracks Retain the source inputs that produced the effective grid layout.
            body = ["app.Grid = uigridlayout(app.UIFigure, RowHeight={100}, ColumnWidth={100});", ...
                "app.First = uibutton(app.Grid);", "app.Second = uibutton(app.Grid);"];
            [document, registry, grid] = testCase.fixture(body);
            before = grid.settingSnapshot();
            snapshot = document.copySubtree(grid.Id);
            copied = document.pasteSubtree(snapshot, document.RootComponentId);
            child = document.getComponent(copied.Children(1));
            testCase.verifyEmpty(child.getSettings("Layout.Row"));
            testCase.verifyEqual(testCase.state(document, registry, child, "Layout.Row").EffectiveValue, 1);
            testCase.verifyEqual(testCase.state(document, registry, copied, "RowHeight").EffectiveValue, {100, "1x"});
            testCase.verifyEqual(SourceAssertions.retained(grid.settingSnapshot(), before), SourceAssertions.semantics(before));
            testCase.verifyEqual(document.HistoryIndex, 1);
        end
    end

    methods (Test, TestTags = {'ui', 'model', 'preview'})
        function copyAndPreviewShareCombinedPendingGridState(testCase)
            % copyAndPreviewShareCombinedPendingGridState Preserve user edits across copy, native projection, and overlay data.
            body = ["app.Grid = uigridlayout(app.UIFigure, ColumnWidth={100});", "app.First = uibutton(app.Grid);"];
            [document, registry, grid] = testCase.fixture(body);
            first = document.getComponentByName("First");
            changes = [struct("ComponentId", grid.Id, "Path", "RowHeight", "Value", {{50, 60}}), ...
                struct("ComponentId", first.Id, "Path", "Layout.Row", "Value", 2)];
            document.applyGridLayoutEdit(grid.Id, changes);
            before = grid.settingSnapshot();
            snapshot = document.copySubtree(grid.Id);
            copiedGrid = document.pasteSubtree(snapshot, document.RootComponentId);
            copiedChild = document.getComponentByName(first.Name + "Copy");
            testCase.verifyEqual(testCase.state(document, registry, copiedGrid, "RowHeight").EffectiveValue, {50, 60});
            testCase.verifyEqual(testCase.state(document, registry, copiedChild, "Layout.Row").EffectiveValue, 2);
            document.undo();
            figure = uifigure("Visible", "off");
            cleanup = onCleanup(@() delete(figure));
            [handles, diagnostics] = yamada.ui.PreviewRenderer().render(document, figure);
            drawnow;
            testCase.verifyEmpty(diagnostics);
            testCase.verifyEqual(handles(first.Id).Layout.Row, 2);
            testCase.verifyTrue(yamada.model.GridLayoutStatePolicy.equivalent(handles(grid.Id).RowHeight, {50, 60}));
            overlay = yamada.ui.GridLayoutOverlayDataBuilder().build(document, handles, figure, grid.Id, first.Id, 1, true);
            testCase.verifyNumElements(overlay.rowTracks, 2);
            testCase.verifyEqual([overlay.rowTracks.value], [50 60]);
            testCase.verifyEqual(SourceAssertions.retained(grid.settingSnapshot(), before), SourceAssertions.semantics(before));
            testCase.verifyEqual(document.HistoryIndex, 1);
        end

        function nativeGettersAgreeWithOwnedSourceFixtures(testCase)
            % nativeGettersAgreeWithOwnedSourceFixtures Compare known grid effects with native R2024a objects.
            % Guarantee: modeled grid effects match native objects.
            % Failure mode: a release changes padding or placement rules and the model no longer matches run time.
            fixtureBodies = {["app.Grid = uigridlayout(app.UIFigure, [2 2]);", ...
                "app.First = uibutton(app.Grid);", "app.First.Layout.Row = [2 4];", "app.Grid.RowHeight = {50};"], ...
                ["app.Grid = uigridlayout(app.UIFigure, [2 2]);", "app.First = uibutton(app.Grid);", ...
                "app.First.Layout.Row = 2;", "app.First.Layout.Column = 2;", ...
                "app.Second = uibutton(app.Grid);", "app.Third = uibutton(app.Grid);"], ...
                ["app.Grid = uigridlayout(app.UIFigure, RowHeight={100, 200}, ColumnWidth={110, 210});", ...
                "app.First = uibutton(app.Grid);", "app.First.Layout.Row = 4;", ...
                "app.Grid.RowHeight = {50};", "app.First.Layout.Row = 1;"]};
            for fixtureBody = fixtureBodies
                [document, registry, grid] = testCase.fixture(fixtureBody{1});
                figure = uifigure("Visible", "off");
                cleanup = onCleanup(@() delete(figure));
                % Execute only this test's literal fixture, never opened application source.
                app = struct("UIFigure", figure);
                for line = fixtureBody{1}, eval(line); end
                for path = ["RowHeight", "ColumnWidth"]
                    testCase.verifyTrue(yamada.model.GridLayoutStatePolicy.equivalent( ...
                        testCase.state(document, registry, grid, path).EffectiveValue, app.Grid.(path)));
                end
                for childId = grid.Children
                    child = document.getComponent(childId);
                    for axis = ["Row", "Column"]
                        testCase.verifyEqual(testCase.state(document, registry, child, "Layout." + axis).EffectiveValue, ...
                            app.(child.Name).Layout.(axis));
                    end
                end
                clear cleanup
            end
        end

        function previewProjectsEffectiveLayoutWithoutAddingSettings(testCase)
            % previewProjectsEffectiveLayoutWithoutAddingSettings Render implicit child positions from the shared resolver.
            % Guarantee and failure mode: shared with copyRetainsImplicitPlacementsAndPaddedTracks.
            body = ["app.Grid = uigridlayout(app.UIFigure, RowHeight={100, 200}, ColumnWidth={100, 200});", "app.First = uibutton(app.Grid);", ...
                "app.First.Layout.Row = 2;", "app.First.Layout.Column = 2;", "app.Second = uibutton(app.Grid);"];
            [document, registry, grid] = testCase.fixture(body);
            second = document.getComponentByName("Second");
            before = second.settingSnapshot();
            figure = uifigure("Visible", "off");
            cleanup = onCleanup(@() delete(figure));
            renderer = yamada.ui.PreviewRenderer();
            [handles, diagnostics] = renderer.render(document, figure);
            drawnow;
            testCase.verifyEmpty(diagnostics);
            testCase.verifyEqual(handles(second.Id).Layout.Row, 3);
            testCase.verifyEqual(handles(second.Id).Layout.Column, 1);
            testCase.verifyTrue(yamada.model.GridLayoutStatePolicy.equivalent(handles(grid.Id).RowHeight, {100, 200, "1x"}));
            overlay = yamada.ui.GridLayoutOverlayDataBuilder().build(document, handles, figure, grid.Id, second.Id, 1, true);
            testCase.verifyNumElements(overlay.rowTracks, 3);
            testCase.verifyEqual(string({overlay.rowTracks.kind}), ["fixed", "fixed", "flexible"]);
            testCase.verifyEqual(second.settingSnapshot(), before);
            testCase.verifyEmpty(second.getProperty("Layout.Row"));
        end
    end

    methods (Static, Access = private)
        function [document, registry, grid] = fixture(body)
            % fixture Parse a literal owned handle-based initializer with up to three controls.
            arguments (Input)
                body string
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                registry (1, 1) yamada.model.ComponentRegistry
                grid (1, 1) yamada.model.ComponentRecord
            end
            registry = yamada.model.ComponentRegistry.current();
            source = strjoin(["classdef GridStateFixture < handle", "properties", ...
                "UIFigure matlab.ui.Figure", "Grid matlab.ui.container.GridLayout", ...
                "First matlab.ui.control.Button", "Second matlab.ui.control.Button", "Third matlab.ui.control.Button", ...
                "end", "methods", "function app = GridStateFixture", "createComponents(app);", "end", ...
                "function createComponents(app)", "app.UIFigure = uifigure(Visible='off');", body, "end", "end", "end"], sprintf('\r\n'));
            document = yamada.source.AppSourceParser.parseText(source);
            grid = document.getComponentByName("Grid");
        end

        function resolution = state(document, registry, component, path)
            % state Select one shared effective state from the document projection.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                registry (1, 1) yamada.model.ComponentRegistry
                component (1, 1) yamada.model.ComponentRecord
                path (1, 1) string
            end
            arguments (Output)
                resolution (1, 1) yamada.model.PropertyState
            end
            states = document.getEffectivePropertyStates(component.Id);
            index = find(arrayfun(@(state) state.Definition.Path == path, states), 1);
            resolution = states(index).Resolution;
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
