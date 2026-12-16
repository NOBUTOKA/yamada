classdef (TestTags = {'fast', 'model', 'generation'}) EvaluationContextTest < matlab.unittest.TestCase
    % EvaluationContextTest Verify exact-input caching without shared mutable results.
    %   Direct changes and history branching must not reuse an obsolete evaluation.
    methods (Test)
        % Guarantee: cached resolutions are reused only within exactly equal dependency scopes.
        % Failure mode: scope equality treats NaN or empty shapes incorrectly, or reuse spreads to unrelated groups.
        function manyChildrenShareExactNestedDependencyScopes(testCase)
            % manyChildrenShareExactNestedDependencyScopes Bound repeated traversals while preserving fresh resolver results.
            document = yamada.model.NewAppFactory.createEmpty("SharedScopeFixture");
            outer = document.insertComponent("uigridlayout", document.RootComponentId);
            inner = document.insertComponent("uigridlayout", outer.Id);
            nestedGroup = document.insertComponent("uibuttongroup", inner.Id);
            document.insertComponent("uiradiobutton", nestedGroup.Id);
            separate = document.insertComponent("uigridlayout", document.RootComponentId);
            group = document.insertComponent("uibuttongroup", document.RootComponentId);
            document.insertComponent("uiradiobutton", group.Id);
            absolute = document.insertComponent("uilabel", document.RootComponentId);
            leaves = yamada.model.ComponentRecord.empty;
            for index = 1:32
                parentId = inner.Id;
                if mod(index, 2) == 0, parentId = separate.Id; end
                leaves(end + 1) = document.insertComponent("uilabel", parentId); %#ok<AGROW>
            end
            for component = document.Components
                document.getEffectivePropertyStates(component.Id);
            end
            candidate = document.structuralCandidate();
            % Snapshot traversal may reorder records, so warm the actual candidate before measuring inheritance.
            for component = candidate.Components
                candidate.getEffectivePropertyStates(component.Id);
            end
            candidate.getComponent(leaves(1).Id).setProperty("FontSize", 19);
            context = candidate.evaluationContext();
            for id = [outer.Id, inner.Id, nestedGroup.Id, leaves(1).Id]
                [~, found] = context.lookup("states:" + id);
                testCase.verifyFalse(found);
            end
            for id = [separate.Id, leaves(2).Id, group.Id, absolute.Id]
                [~, found] = context.lookup("states:" + id);
                testCase.verifyTrue(found);
            end
            fresh = candidate.structuralCandidate();
            for component = candidate.Components
                [actual, diagnostics] = candidate.getEffectivePropertyStates(component.Id);
                [expected, expectedDiagnostics] = fresh.getEffectivePropertyStates(component.Id);
                testCase.verifyEqual([actual.Resolution], [expected.Resolution], component.Name);
                testCase.verifyEqual(diagnostics, expectedDiagnostics, component.Name);
            end
        end

        function nestedGridInheritanceKeepsUnrelatedScopes(testCase)
            % nestedGridInheritanceKeepsUnrelatedScopes Invalidate coupled descendants while retaining separate groups.
            % Guarantee and failure mode: shared with manyChildrenShareExactNestedDependencyScopes.
            document = yamada.model.NewAppFactory.createEmpty("NestedInheritanceFixture");
            outer = document.insertComponent("uigridlayout", document.RootComponentId);
            inner = document.insertComponent("uigridlayout", outer.Id);
            first = document.insertComponent("uilabel", inner.Id);
            sibling = document.insertComponent("uilabel", inner.Id);
            separate = document.insertComponent("uigridlayout", document.RootComponentId);
            other = document.insertComponent("uilabel", separate.Id);
            absolute = document.insertComponent("uilabel", document.RootComponentId);
            ids = [first.Id, sibling.Id, outer.Id, other.Id, absolute.Id];
            for id = ids
                document.getEffectivePropertyStates(id);
            end
            history = document.HistoryIndex;
            candidate = document.structuralCandidate();
            context = candidate.evaluationContext();
            for id = ids
                [~, found] = context.lookup("states:" + id);
                testCase.assertTrue(found);
            end

            % A local setter invalidates every overlapping grid scope, not independent siblings.
            candidate.getComponent(first.Id).setProperty("FontSize", 19);
            context = candidate.evaluationContext();
            for id = [first.Id, sibling.Id, outer.Id]
                [~, found] = context.lookup("states:" + id);
                testCase.verifyFalse(found);
            end
            for id = [other.Id, absolute.Id]
                [~, found] = context.lookup("states:" + id);
                testCase.verifyTrue(found);
            end
            testCase.verifyEmpty(first.getProperty("FontSize"));
            testCase.verifyEqual(candidate.getComponent(first.Id).getProperty("FontSize").LiteralValue, 19);
            testCase.verifyEqual(document.HistoryIndex, history);
        end

        function inheritedScopesPreserveNestedValueEquality(testCase)
            % inheritedScopesPreserveNestedValueEquality Keep NaN equality and distinguish empty-array shapes.
            document = yamada.model.NewAppFactory.createEmpty("ValueInheritanceFixture");
            first = document.insertComponent("uilabel", document.RootComponentId);
            second = document.insertComponent("uilabel", document.RootComponentId);
            first.Metadata.EqualityFixture = struct("Samples", [NaN Inf], ...
                "Empty", zeros(0, 2), "Cell", {{[], strings(0, 1)}});
            document.getEffectivePropertyStates(first.Id);
            document.getEffectivePropertyStates(second.Id);
            candidate = document.structuralCandidate();
            copied = candidate.getComponent(first.Id);
            copied.Metadata.EqualityFixture.Samples = [NaN Inf];
            context = candidate.evaluationContext();
            [~, found] = context.lookup("states:" + first.Id);
            testCase.verifyTrue(found);

            % Equal empty contents with a different shape still change the complete input.
            copied.Metadata.EqualityFixture.Empty = zeros(0, 3);
            context = candidate.evaluationContext();
            [~, found] = context.lookup("states:" + first.Id);
            testCase.verifyFalse(found);
            [~, found] = context.lookup("states:" + second.Id);
            testCase.verifyTrue(found);
            testCase.verifySize(first.Metadata.EqualityFixture.Empty, [0 2]);
            testCase.verifySize(copied.Metadata.EqualityFixture.Empty, [0 3]);
        end

        function isolatedCandidatesRetainOnlyUnaffectedStates(testCase)
            % isolatedCandidatesRetainOnlyUnaffectedStates Reuse value resolutions without sharing editable records.
            document = yamada.model.NewAppFactory.createEmpty("CandidateFixture");
            first = document.insertComponent("uilabel", document.RootComponentId);
            second = document.insertComponent("uilabel", document.RootComponentId);
            first.setProperty("FontSize", 13);
            document.getEffectivePropertyStates(first.Id);
            document.getEffectivePropertyStates(second.Id);
            history = document.HistoryIndex;
            dirty = document.IsDirty;
            candidate = document.structuralCandidate();
            context = candidate.evaluationContext();
            [~, found] = context.lookup("states:" + second.Id);
            testCase.verifyTrue(found);
            candidate.getComponent(first.Id).setProperty("FontSize", 21);
            context = candidate.evaluationContext();
            [~, found] = context.lookup("states:" + first.Id);
            testCase.verifyFalse(found);
            [~, found] = context.lookup("states:" + second.Id);
            testCase.verifyTrue(found);
            testCase.verifyEqual(first.getProperty("FontSize").LiteralValue, 13);
            testCase.verifyEqual(candidate.getComponent(first.Id).getProperty("FontSize").LiteralValue, 21);
            testCase.verifyEqual(document.HistoryIndex, history);
            testCase.verifyEqual(document.IsDirty, dirty);
        end

        function candidateGridChangesDiscardCoupledStates(testCase)
            % candidateGridChangesDiscardCoupledStates Preserve the existing conservative grid dependency scope.
            % Guarantee and failure mode: shared with invalidIdentityGraphsKeepConservativeScopeBehavior.
            document = yamada.model.NewAppFactory.createEmpty("CandidateGridFixture");
            grid = document.insertComponent("uigridlayout", document.RootComponentId);
            setFixtureValues(document, grid, "RowHeight", {"1x", "1x"});
            label = document.insertComponent("uilabel", grid.Id);
            document.getEffectivePropertyStates(label.Id);
            candidate = document.structuralCandidate();
            context = candidate.evaluationContext();
            [~, found] = context.lookup("states:" + label.Id);
            testCase.verifyTrue(found);
            candidate.getComponent(grid.Id).setProperty("RowHeight", {40, 80});
            context = candidate.evaluationContext();
            [~, found] = context.lookup("states:" + label.Id);
            testCase.verifyFalse(found);
            testCase.verifyEqual(grid.getProperty("RowHeight").LiteralValue, {"1x", "1x"});
        end

        % Guarantee: revisions observe every write, including direct, nested, and restored writes, and only for their owner.
        % Failure mode: a record write that a command makes, such as a nested, collection, or restored write, goes unnoticed, or a candidate write invalidates the original.
        function writesInvalidateAnAccidentallyHeldReadScope(testCase)
            % writesInvalidateAnAccidentallyHeldReadScope Do not hide tracked writes behind a read lease.
            document = yamada.model.NewAppFactory.createEmpty("CacheFixture");
            context = document.evaluationContext();
            lease = context.readScope(); %#ok<NASGU>
            document.Metadata.Changed = true;
            testCase.verifyFalse(context.isReading());
            testCase.verifyNotEqual(document.evaluationContext(), context);
        end

        function buttonGroupSiblingChangesDiscardResolverValues(testCase)
            % buttonGroupSiblingChangesDiscardResolverValues Preserve the exclusive-selection dependency scope.
            % Guarantee and failure mode: shared with invalidIdentityGraphsKeepConservativeScopeBehavior.
            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("CacheFixture");
            group = document.insertComponent("uibuttongroup", document.RootComponentId);
            first = document.insertComponent("uiradiobutton", group.Id);
            second = document.insertComponent("uiradiobutton", group.Id);
            definitions = registry.getEffectiveProperties(second.Factory, group.Factory, second.CreationArguments);
            yamada.model.PropertyStateResolver.resolve(second, definitions, document);
            first.setProperty("Value", true);
            context = document.evaluationContext();
            [~, found] = context.lookup("states:" + second.Id);
            testCase.verifyFalse(found);
        end

        function sourceChangesDiscardAllResolverValues(testCase)
            % sourceChangesDiscardAllResolverValues Keep source and global initialization inputs authoritative.
            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("CacheFixture");
            root = document.getComponent(document.RootComponentId);
            definitions = registry.getEffectiveProperties(root.Factory, "", root.CreationArguments);
            yamada.model.PropertyStateResolver.resolve(root, definitions, document);
            document.Metadata.HasUnresolvedInitialization = true;
            context = document.evaluationContext();
            [~, found] = context.lookup("states:" + root.Id);
            testCase.verifyFalse(found);
            states = yamada.model.PropertyStateResolver.resolve(root, definitions, document);
            testCase.verifyTrue(any([states.IsKnown]));
        end

        function unchangedAbsoluteSiblingRetainsResolverValues(testCase)
            % unchangedAbsoluteSiblingRetainsResolverValues Reuse an unchanged dependency scope after a local write.
            % Guarantee and failure mode: shared with manyChildrenShareExactNestedDependencyScopes.
            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("CacheFixture");
            first = document.insertComponent("uilabel", document.RootComponentId);
            second = document.insertComponent("uilabel", document.RootComponentId);
            definitions = registry.getEffectiveProperties(second.Factory, document.getComponent(second.ParentId).Factory, second.CreationArguments);
            [expected, diagnostics] = yamada.model.PropertyStateResolver.resolve(second, definitions, document);
            before = document.evaluationContext();
            [~, found] = before.lookup("states:" + second.Id);
            testCase.verifyTrue(found);
            first.setProperty("FontSize", 19);
            after = document.evaluationContext();
            [cached, found] = after.lookup("states:" + second.Id);
            testCase.verifyTrue(found);
            testCase.verifyEqual(cached.States, expected);
            testCase.verifyEqual(cached.Diagnostics, diagnostics);
        end

        function ancestorAndCoupledSiblingChangesDiscardResolverValues(testCase)
            % ancestorAndCoupledSiblingChangesDiscardResolverValues Include geometry and grid members in invalidation.
            % Guarantee and failure mode: shared with invalidIdentityGraphsKeepConservativeScopeBehavior.
            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("CacheFixture");
            grid = document.insertComponent("uigridlayout", document.RootComponentId);
            first = document.insertComponent("uilabel", grid.Id);
            second = document.insertComponent("uilabel", grid.Id);
            definitions = registry.getEffectiveProperties(second.Factory, document.getComponent(second.ParentId).Factory, second.CreationArguments);
            yamada.model.PropertyStateResolver.resolve(second, definitions, document);
            first.setProperty("FontSize", 19);
            context = document.evaluationContext();
            [~, found] = context.lookup("states:" + second.Id);
            testCase.verifyFalse(found);
            yamada.model.PropertyStateResolver.resolve(second, definitions, document);
            document.getComponent(document.RootComponentId).setProperty("Position", [1 1 900 700]);
            context = document.evaluationContext();
            [~, found] = context.lookup("states:" + second.Id);
            testCase.verifyFalse(found);
        end

        function changedThenRestoredValueStillInvalidatesRevision(testCase)
            % changedThenRestoredValueStillInvalidatesRevision Observe writes without rescanning equal final values.
            % Guarantee and failure mode: shared with writesInvalidateAnAccidentallyHeldReadScope.
            document = yamada.model.NewAppFactory.createEmpty("CacheFixture");
            context = document.evaluationContext();
            document.ClassName = "TemporaryName";
            document.ClassName = "CacheFixture";
            testCase.verifyFalse(context.matches(document));
        end

        function nestedAssignmentsInvalidateAllOwners(testCase)
            % nestedAssignmentsInvalidateAllOwners Observe public struct and cell subscript writes.
            document = yamada.model.NewAppFactory.createEmpty("CacheFixture");
            root = document.getComponent(document.RootComponentId);
            entry = root.getProperty("Name");
            context = document.evaluationContext();
            root.Metadata.Nested.Value = 1;
            testCase.verifyFalse(context.matches(document));
            context = document.evaluationContext();
            entry.Metadata.Nested.Value = 2;
            testCase.verifyFalse(context.matches(document));
            context = document.evaluationContext();
            document.PendingEdits{end + 1} = struct("Example", 3);
            testCase.verifyFalse(context.matches(document));
        end

        function collectionChangesAttachNewEntries(testCase)
            % collectionChangesAttachNewEntries Track entries introduced after the first evaluation.
            document = yamada.model.NewAppFactory.createEmpty("CacheFixture");
            root = document.getComponent(document.RootComponentId);
            previous = document.evaluationContext();
            entry = root.setProperty("Tooltip", "first");
            testCase.verifyFalse(previous.matches(document));
            current = document.evaluationContext();
            entry.setLiteral("second");
            testCase.verifyFalse(current.matches(document));
            current = document.evaluationContext();
            root.removeProperty("Tooltip");
            testCase.verifyFalse(current.matches(document));
            % A record added through the document joins the tracked collection.
            document.addComponent(yamada.model.ComponentRecord("column-label", "ColumnLabel", ...
                "uilabel", "matlab.ui.control.Label"), root.Id);
            current = document.evaluationContext();
            root.setProperty("Name", "After collection replacement");
            testCase.verifyFalse(current.matches(document));
        end

        function sharedRecordsUseExactComparisonForBothDocuments(testCase)
            % sharedRecordsUseExactComparisonForBothDocuments Do not lose writes through another owner.
            first = yamada.model.NewAppFactory.createEmpty("CacheFixture");
            old = first.evaluationContext();
            second = yamada.model.DocumentModel("CacheFixture");
            for record = first.Components, second.addComponent(record); end
            other = second.evaluationContext();
            % Sharing ownership may invalidate an unchanged cache; both owners must still observe writes.
            root = first.getComponent(first.RootComponentId);
            root.Name = "SharedRoot";
            testCase.verifyFalse(old.matches(first));
            testCase.verifyFalse(other.matches(second));
        end

        function candidateWritesDoNotInvalidateOriginal(testCase)
            % candidateWritesDoNotInvalidateOriginal Keep revision ownership separate across deep copies.
            document = yamada.model.NewAppFactory.createEmpty("CacheFixture");
            original = document.evaluationContext();
            candidate = document.structuralCandidate();
            candidate.evaluationContext();
            candidate.getComponent(candidate.RootComponentId).setProperty("Name", "Candidate");
            testCase.verifyTrue(original.matches(document));
        end

        function detectsDirectEntryChangesWithoutHistory(testCase)
            % detectsDirectEntryChangesWithoutHistory Compare current values even outside document commands.
            document = yamada.model.NewAppFactory.createEmpty("CacheFixture");
            label = document.insertComponent("uilabel", document.RootComponentId);
            label.setProperty("FontSize", 13);
            context = document.evaluationContext();
            context.remember("sample", struct("value", 13));
            [value, found] = context.lookup("sample");
            testCase.verifyTrue(found);
            testCase.verifyEqual(value.value, 13);
            label.getProperty("FontSize").setLiteral(17);
            testCase.verifyFalse(context.matches(document));
            replacement = document.evaluationContext();
            [~, found] = replacement.lookup("sample");
            testCase.verifyFalse(found);
        end

        function derivedOutputsDoNotInvalidateInputs(testCase)
            % derivedOutputsDoNotInvalidateInputs Exclude generated text and display diagnostics.
            % Guarantee: generated text and diagnostics are not inputs.
            % Failure mode: regenerating text invalidates every cache on each edit.
            document = yamada.model.NewAppFactory.createEmpty("CacheFixture");
            context = document.evaluationContext();
            document.GeneratedText = "derived output";
            document.Diagnostics = yamada.model.Diagnostic("example", "warning", "Derived diagnostic.");
            testCase.verifyTrue(context.matches(document));
            document.Metadata.DirectInput = 1;
            testCase.verifyFalse(context.matches(document));
        end

        % Guarantee: tokens and projections are accepted only for current, owned inputs.
        % Failure mode: a stale or foreign token certifies a projection of another document or revision.
        function revisionTokensFollowWritesWithoutOwningRecords(testCase)
            % revisionTokensFollowWritesWithoutOwningRecords Reject stale revisions and untracked live data.
            document = yamada.model.NewAppFactory.createEmpty("RevisionTokenFixture");
            root = document.getComponent(document.RootComponentId);
            context = document.evaluationContext();
            [before, tracked] = context.revisionToken();
            testCase.assertTrue(tracked);
            root.setProperty("Name", "Changed title");
            [~, tracked] = context.revisionToken();
            testCase.verifyFalse(tracked);
            [after, tracked] = document.evaluationContext().revisionToken();
            testCase.verifyTrue(tracked);
            testCase.verifyEqual(after.Clock, before.Clock);
            testCase.verifyGreaterThan(after.Revision, before.Revision);
        end

        % Guarantee: results evaluated with one catalog are never reused after another catalog becomes current.
        % Failure mode: unchanged document inputs let validation or Preview reuse results computed with the previous catalog.
        function catalogChangeRejectsEarlierResults(testCase)
            % catalogChangeRejectsEarlierResults Compare the evaluating catalog by handle, not by its contents or a counter.
            document = yamada.model.NewAppFactory.createEmpty("CatalogChangeFixture");
            context = document.evaluationContext();
            [before, tracked] = context.revisionToken();
            testCase.assertTrue(tracked);
            testCase.assertTrue(context.matches(document));

            % Make another packaged release current without touching the document inputs.
            release = "R2023a";
            if yamada.catalog.ComponentCatalogLoader.defaultRelease() == release, release = "R2024a"; end
            registry = useCatalogRelease(testCase, release);
            testCase.assertNotSameHandle(registry, before.Registry);
            testCase.verifyFalse(context.matches(document));
            [after, tracked] = document.evaluationContext().revisionToken();
            testCase.verifyTrue(tracked);
            testCase.verifySameHandle(after.Registry, registry);
            testCase.verifyFalse(yamada.model.RevisionToken.isSame(after, before));
        end

        function gridProjectionKeepsValueAndPublicPlanIndependence(testCase)
            % gridProjectionKeepsValueAndPublicPlanIndependence Avoid model copies while isolating returned grid values.
            document = yamada.model.NewAppFactory.createEmpty("GridProjectionFixture");
            grid = document.insertComponent("uigridlayout", document.RootComponentId);
            child = document.insertComponent("uilabel", grid.Id);
            grid.setProperty("RowHeight", {40, "fit", "1x"});
            child.setProperty("Layout.Row", 3);
            context = document.evaluationContext();
            context.rememberConfiguration("plan", document);

            [result, found] = context.configurationGridState("plan", grid, document, grid);
            testCase.assertTrue(found);
            testCase.verifyTrue(result.TrackKnown(1));
            testCase.verifyTrue(yamada.model.GridLayoutStatePolicy.equivalent(result.Tracks{1}, {40, "fit", "1x"}));
            testCase.verifyEqual(result.ChildIds, child.Id);
            testCase.verifyEqual(result.Coordinates{1, 1}, 3);
            expected = result;

            % Neither caller-owned values nor the public mutable plan can change the private projection.
            result.Tracks{1}{1} = 999;
            [copy, found] = context.configuration("plan", grid.Name);
            testCase.assertTrue(found);
            copy.Component.setProperty("RowHeight", {999});
            [again, found] = context.configurationGridState("plan", grid, document, grid);
            testCase.verifyTrue(found);
            testCase.verifyEqual(again, expected);
            testCase.verifyNotEqual(result.Tracks, expected.Tracks);
        end

        function gridProjectionRejectsMissingPlannedOwner(testCase)
            % gridProjectionRejectsMissingPlannedOwner Keep the original named source-plan ownership guard.
            document = yamada.model.NewAppFactory.createEmpty("GridProjectionFixture");
            grid = document.insertComponent("uigridlayout", document.RootComponentId);
            child = document.insertComponent("uilabel", grid.Id);
            incomplete = document.structuralCandidate();
            incomplete.removeSubtree(child.Id);
            context = document.evaluationContext();
            context.rememberConfiguration("plan", incomplete);
            [publicPlan, found] = context.configuration("plan", child.Name);
            testCase.verifyFalse(found);
            testCase.verifyEmpty(fieldnames(publicPlan));
            [values, found] = context.configurationGridState("plan", grid, document, child);
            testCase.verifyFalse(found);
            testCase.verifyEmpty(fieldnames(values));
        end

        function gridProjectionRejectsStaleOrUnownedInputs(testCase)
            % gridProjectionRejectsStaleOrUnownedInputs Require current ownership, input state, and catalog.
            for kind = ["foreign", "direct", "missing", "non-grid"]
                document = yamada.model.NewAppFactory.createEmpty("GridProjectionFixture");
                grid = document.insertComponent("uigridlayout", document.RootComponentId);
                context = document.evaluationContext();
                context.rememberConfiguration("plan", document);
                name = "plan";
                switch kind
                    case "foreign"
                        copy = document.structuralCandidate();
                        grid = copy.getComponent(grid.Id);
                    case "direct"
                        grid.setProperty("RowHeight", {90});
                    case "missing"
                        name = "missing";
                    case "non-grid"
                        grid = document.getComponent(document.RootComponentId);
                end
                [result, found] = context.configurationGridState(name, grid, document, grid);
                testCase.verifyFalse(found, kind);
                testCase.verifyEmpty(fieldnames(result), kind);
            end
        end

        % Guarantee: callers never receive mutable shared cache state.
        % Failure mode: a caller modifies a returned plan and corrupts later results.
        function doesNotExposeSharedConfigurationHandles(testCase)
            % doesNotExposeSharedConfigurationHandles Copy a cached plan for each mutable caller.
            document = yamada.model.NewAppFactory.createEmpty("CacheFixture");
            context = document.evaluationContext();
            context.rememberConfiguration("plan", document);
            [first, found] = context.configuration("plan", "UIFigure");
            testCase.verifyTrue(found);
            first.Component.setProperty("Name", "Changed privately");
            [second, found] = context.configuration("plan", "UIFigure");
            testCase.verifyTrue(found);
            testCase.verifyNotEqual(second.Component.getProperty("Name").LiteralValue, "Changed privately");
        end

        function configurationStatesKeepStoredAndReturnedValuesIndependent(testCase)
            % configurationStatesKeepStoredAndReturnedValuesIndependent Read immutable values without cloning model records.
            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("ValueReadFixture");
            root = document.getComponent(document.RootComponentId);
            definitions = registry.getEffectiveProperties(root.Factory, "", root.CreationArguments);
            context = document.evaluationContext();
            context.rememberConfiguration("plan", document);
            expected = yamada.model.PropertyStateResolver.resolve(root, definitions, document);
            [states, ids, found] = context.configurationStates("plan", root, definitions, document);
            testCase.assertTrue(found);
            testCase.verifyEqual(states, expected);
            testCase.verifySize(ids, size(states));

            % Public document retrieval remains independently mutable after value reads.
            [copy, found] = context.configuration("plan", root.Name);
            testCase.assertTrue(found);
            copy.Component.setProperty("Name", "Caller mutation");
            states(1) = states(1).withEffective("Caller value", true, "", "", "");
            [again, ~, found] = context.configurationStates("plan", root, definitions, document);
            testCase.verifyTrue(found);
            testCase.verifyEqual(states(1).EffectiveValue, "Caller value");
            testCase.verifyEqual(again, expected);
        end

        function configurationStatesRejectStaleInputsAndForeignRecords(testCase)
            % configurationStatesRejectStaleInputsAndForeignRecords Require current document ownership and inputs.
            % Guarantee and failure mode: shared with revisionTokensFollowWritesWithoutOwningRecords.
            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("StaleReadFixture");
            root = document.getComponent(document.RootComponentId);
            definitions = registry.getEffectiveProperties(root.Factory, "", root.CreationArguments);
            context = document.evaluationContext();
            context.rememberConfiguration("plan", document);
            copy = document.structuralCandidate();
            [states, ids, found] = context.configurationStates("plan", copy.getComponent(root.Id), definitions, document);
            testCase.verifyFalse(found);
            testCase.verifyEmpty(states); testCase.verifyEmpty(ids);
            root.setProperty("Name", "Direct edit");
            [~, ~, found] = context.configurationStates("plan", root, definitions, document);
            testCase.verifyFalse(found);
        end

        function historyBranchAndSourceConventionsInvalidateContext(testCase)
            % historyBranchAndSourceConventionsInvalidateContext Never identify input by history index alone.
            % Guarantee and failure mode: shared with invalidIdentityGraphsKeepConservativeScopeBehavior.
            document = yamada.model.NewAppFactory.createEmpty("CacheFixture");
            label = document.insertComponent("uilabel", document.RootComponentId);
            document.setProperty(label.Id, struct("Path", "FontSize", "Value", {17}));
            previous = document.evaluationContext();
            previous.remember("sample", 17);
            index = document.HistoryIndex;
            document.undo();
            document.setProperty(label.Id, struct("Path", "FontSize", "Value", {21}));
            testCase.verifyEqual(document.HistoryIndex, index);
            testCase.verifyFalse(previous.matches(document));
            current = document.evaluationContext();
            document.LineEnding = "LF";
            testCase.verifyFalse(current.matches(document));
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
