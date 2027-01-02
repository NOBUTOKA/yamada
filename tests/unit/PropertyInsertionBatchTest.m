classdef (TestTags = {'parser', 'model', 'generation'}) PropertyInsertionBatchTest < matlab.unittest.TestCase
    % PropertyInsertionBatchTest Verify shared candidate evaluation across pending source owners.
    %   All fixtures are synthetic handle-based text and are never executed. Candidate
    %   sharing must preserve source ownership, setting order and caller isolation.
    %   Several owners hold pending values together inside a Grid Layout edit whose immediate
    %   path cannot prove the change locally and falls back to whole-source generation. Whether
    %   an input source makes that path fall back depends on its shape, so most tests write the
    %   owners' pending values through the record setters instead of reproducing the fallback.
    properties (Access = private)
        Registry yamada.model.ComponentRegistry
    end

    methods (TestClassSetup)
        function loadRegistry(testCase)
            % loadRegistry Load the release catalog used by placement and state checks.
            testCase.Registry = yamada.model.ComponentRegistry.current();
        end
    end

    methods (Test, TestTags = {'fast'})
        % Guarantee: one shared candidate places every owner's pending values as independent placement would.
        % Failure mode: one owner's insertion in a shared batch displaces another owner's slot or drops an existing occurrence.
        %   A Grid Layout edit that places several children reaches the shared batch. The other tests write the
        %   pending values of its candidate directly, which also covers properties that edit never changes.
        function pendingValuesRoundTripAcrossOwners(testCase)
            % pendingValuesRoundTripAcrossOwners Preserve distinct pending values across source owners.
            document = testCase.numericFixture(3, "grid");
            grid = document.getComponentByName("Grid1");
            changes = struct("ComponentId", {}, "Path", {}, "Value", {});
            for index = 1:3
                changes(end + 1) = struct("ComponentId", document.getComponentByName("Field" + index).Id, ...
                    "Path", "Layout.Row", "Value", 4 - index); %#ok<AGROW>
            end
            document.applyGridLayoutEdit(grid.Id, changes);
            [source, diagnostics] = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
            parsed = yamada.source.AppSourceParser.parseText(source);
            for index = 1:3
                testCase.verifyEqual(parsed.getComponentByName("Field" + index).getProperty("Layout.Row").LiteralValue, 4 - index);
            end
            testCase.verifyEqual(document.HistoryIndex, 1);
        end

        % Guarantee: shared batches follow the current inputs and history state.
        % Failure mode: a later write or Undo reuses a batch from another state.
        function cachedGenerationFollowsLaterWrites(testCase)
            % cachedGenerationFollowsLaterWrites Reuse edits until a later write changes the inputs.
            for count = [1 3]
                document = testCase.numericFixture(count);
                for index = 1:count
                    document.getComponentByName("Field" + index).setProperty("Value", index + 1);
                end
                first = document.getComponentByName("Field1");
                yamada.source.PropertyInsertionPlanner.plan(document, first);
                validation = yamada.validation.ModelValidator.validate(document);
                testCase.assertFalse(yamada.validation.ModelValidator.hasErrors(validation));
                [source, diagnostics] = yamada.source.RoundTripGenerator().generate(document);
                testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
                parsed = yamada.source.AppSourceParser.parseText(source);
                for index = 1:count
                    testCase.verifyEqual(parsed.getComponentByName("Field" + index).getProperty("Value").LiteralValue, index + 1);
                end
                retained = yamada.source.PropertyInsertionPlanner.plan(document, first);
                testCase.verifyEqual(retained.Component.getProperty("Value").LiteralValue, 2);
                first.setProperty("Value", 7);
                changed = yamada.source.RoundTripGenerator().generate(document);
                reparsed = yamada.source.AppSourceParser.parseText(changed);
                testCase.verifyEqual(reparsed.getComponentByName("Field1").getProperty("Value").LiteralValue, 7);
            end
        end

        function committedInsertionsAdvanceThePrivateSourceBasis(testCase)
            % committedInsertionsAdvanceThePrivateSourceBasis Avoid replaying earlier owners without saving to disk.
            document = testCase.numericFixture(3);
            original = document.OriginalText;
            generator = yamada.source.RoundTripGenerator();
            for index = 1:3
                component = document.getComponentByName("Field" + index);
                document.setProperty(component.Id, struct("Path", "Value", "Value", {index + 1}));
                source = generator.generate(document);
                parsed = yamada.source.AppSourceParser.parseText(source);
                for earlier = 1:index
                    testCase.verifyEqual(parsed.getComponentByName("Field" + earlier).getProperty("Value").LiteralValue, earlier + 1);
                end
                testCase.verifyEqual(document.OriginalText, original);
                testCase.verifyEqual(document.HistoryIndex, index);
            end
            document.undo();
            undone = generator.generate(document);
            testCase.verifyFalse(contains(undone, "app.Field3.Value ="));
            document.redo();
            testCase.verifyEqual(generator.generate(document), source);
            document.setProperty(document.getComponentByName("Field1").Id, struct("Path", "Value", "Value", {9}));
            replaced = yamada.source.AppSourceParser.parseText(generator.generate(document));
            testCase.verifyEqual(replaced.getComponentByName("Field1").getProperty("Value").LiteralValue, 9);
        end

        function placementsMatchIndependentOwners(testCase)
            % placementsMatchIndependentOwners Place each owner of a shared batch as it would be placed alone.
            document = testCase.numericFixture(2);
            for index = 1:2
                document.getComponentByName("Field" + index).setProperty("Value", index + 2);
            end
            for index = 1:2
                isolated = yamada.source.AppSourceParser.parseText(document.OriginalText);
                single = isolated.getComponentByName("Field" + index);
                single.setProperty("Value", index + 2);
                reference = yamada.source.PropertyInsertionPlanner.plan(isolated, single);
                component = document.getComponentByName("Field" + index);
                plan = yamada.source.PropertyInsertionPlanner.plan(document, component);
                testCase.verifyEqual(plan.Edits, reference.Edits);
                testCase.verifyEqual(plan.Placements, reference.Placements);
            end
            document.getComponentByName("Field1").setProperty("Value", 7);
            refreshed = yamada.source.PropertyInsertionPlanner.plan(document, document.getComponentByName("Field2"));
            testCase.verifyEqual(refreshed.Document.getComponentByName("Field1").getProperty("Value").LiteralValue, 7);
        end

        function retainsExistingOccurrencesAndOtherUnsavedRequests(testCase)
            % retainsExistingOccurrencesAndOtherUnsavedRequests Preserve every original setting while replacing only the last.
            % Guarantee and failure mode: shared with pendingValuesRoundTripAcrossOwners.
            document = testCase.fixture(["First", "Second"], ...
                ["app.First = uieditfield(app.UIFigure,'numeric');", ...
                "app.First.FontSize = 10; % earlier setting", ...
                "app.First.FontSize = 12; % latest setting", ...
                "app.Second = uieditfield(app.UIFigure,'numeric');"]);
            first = document.getComponentByName("First");
            second = document.getComponentByName("Second");
            first.setProperty("FontSize", 18);
            first.setProperty("Value", 3);
            second.setProperty("Value", 4);
            source = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifySubstring(source, "app.First.FontSize = 10; % earlier setting");
            testCase.verifySubstring(source, "app.First.FontSize = 18; % latest setting");
            parsed = yamada.source.AppSourceParser.parseText(source);
            testCase.verifyNumElements(parsed.getComponentByName("First").getSettings("FontSize"), 2);
            testCase.verifyEqual(parsed.getComponentByName("First").getProperty("Value").LiteralValue, 3);
            testCase.verifyEqual(parsed.getComponentByName("Second").getProperty("Value").LiteralValue, 4);
        end

        function preservesConstructorStyleAndAssignmentPrerequisites(testCase)
            % preservesConstructorStyleAndAssignmentPrerequisites Validate both constructor grouping and execution order.
            document = testCase.fixture(["First", "Second"], ...
                ["app.First = uidropdown(app.UIFigure, Items=[""A"" ""B""], ItemsData=[10 20]);", ...
                "app.Second = uidropdown(app.UIFigure);", ...
                "app.Second.Items = [""A"" ""B""];", ...
                "app.Second.ItemsData = [10 20];"]);
            document.getComponentByName("First").setProperty("Value", 20);
            document.getComponentByName("Second").setProperty("Value", 10);
            [source, diagnostics] = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
            parsed = yamada.source.AppSourceParser.parseText(source);
            first = parsed.getComponentByName("First");
            second = parsed.getComponentByName("Second");
            testCase.verifyEqual(first.getSettings("Value").Method, "nameValue");
            testCase.verifyEqual(second.getSettings("Value").Method, "assignment");
            testCase.verifyGreaterThan(second.getSettings("Value").SourceSpan.StartOffset, ...
                second.getSettings("ItemsData").SourceSpan.EndOffset);
            testCase.verifyEqual(first.getProperty("Value").LiteralValue, 20);
            testCase.verifyEqual(second.getProperty("Value").LiteralValue, 10);
        end

        % Guarantee: a failed tentative batch falls back to the later valid slot search.
        % Failure mode: one invalid first attempt rejects an edit that a later slot would accept.
        function failedTentativeBatchKeepsTheEstablishedLaterSlotSearch(testCase)
            % failedTentativeBatchKeepsTheEstablishedLaterSlotSearch Preserve legal setter clamping and fallback.
            document = testCase.fixture(["First", "Second"], ...
                ["app.First = uislider(app.UIFigure);", "app.First.Value = 20;", ...
                "app.Second = uieditfield(app.UIFigure,'numeric');"]);
            document.getComponentByName("First").setProperty("Limits", [50 100]);
            document.getComponentByName("Second").setProperty("Value", 3);
            [source, diagnostics] = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
            parsed = yamada.source.AppSourceParser.parseText(source);
            first = parsed.getComponentByName("First");
            testCase.verifyGreaterThan(first.getSettings("Limits").SourceSpan.StartOffset, ...
                first.getSettings("Value").SourceSpan.EndOffset);
            states = parsed.getEffectivePropertyStates(first.Id);
            value = states(arrayfun(@(state) state.Definition.Path == "Value", states)).Resolution;
            testCase.verifyEqual(value.EffectiveValue, 50);
            testCase.verifyEqual(parsed.getComponentByName("Second").getProperty("Value").LiteralValue, 3);
        end

        function aggregatedOwnersMayFollowPrerequisitesBeyondOpaqueCode(testCase)
            % aggregatedOwnersMayFollowPrerequisitesBeyondOpaqueCode Respect dependency-directed insertion for every owner.
            % Guarantee and failure mode: shared with pendingValuesRoundTripAcrossOwners.
            document = testCase.fixture(["First", "Second"], ...
                ["app.First = uidropdown(app.UIFigure);", "observed = app.First.Value;", ...
                "app.First.Items = [""A"" ""B""];", "app.First.ItemsData = [10 20];", ...
                "app.Second = uieditfield(app.UIFigure,'numeric');"]);
            original = document.OriginalText;
            document.getComponentByName("First").setProperty("Value", 20);
            document.getComponentByName("Second").setProperty("Value", 3);
            [~, diagnostics] = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
            testCase.verifyEqual(document.OriginalText, original);
            testCase.verifyEmpty(document.History);
        end

        function undoAndRedoRebuildTheCorrectOwnerSet(testCase)
            % undoAndRedoRebuildTheCorrectOwnerSet Never reuse a batch from a later history state.
            % Guarantee and failure mode: shared with cachedGenerationFollowsLaterWrites.
            document = testCase.numericFixture(2);
            first = document.getComponentByName("Field1");
            second = document.getComponentByName("Field2");
            document.setProperty(first.Id, struct("Path", "Value", "Value", {3}));
            document.setProperty(second.Id, struct("Path", "Value", "Value", {4}));
            generator = yamada.source.RoundTripGenerator();
            both = generator.generate(document);
            document.undo();
            one = generator.generate(document);
            testCase.verifySubstring(one, "app.Field1.Value = 3;");
            testCase.verifyFalse(contains(one, "app.Field2.Value ="));
            document.redo();
            testCase.verifyEqual(generator.generate(document), both);
            testCase.verifyEqual(document.HistoryIndex, 2);
        end

        % Guarantee: a batch of several owners validates and records the complete emitted source, components that
        %   Insert added included, and the record is valid only for its inputs.
        % Failure mode: the proof omits an inserted component, records a partial placement plan, returns reused
        %   source without the edits that produce it, or certifies source for since-changed values. Insert and Paste publish their records' source, so the proof emits no
        %   initialization statement. These tests insert by command.
        function generatedComponentsParticipateInOneCompletePlacementProof(testCase)
            % generatedComponentsParticipateInOneCompletePlacementProof Include published additions while sharing all owned requests.
            for layout = ["absolute", "flat", "nested"]
                document = testCase.numericFixture(2, layout);
                first = document.getComponentByName("Field1");
                second = document.getComponentByName("Field2");
                added = document.insertComponent("uilabel", first.ParentId);
                first.setProperty("Value", 3); second.setProperty("Value", 4);
                original = document.OriginalText;
                plan = yamada.source.PropertyInsertionPlanner.plan(document, first);
                other = yamada.source.PropertyInsertionPlanner.plan(document, second);
                testCase.verifyEqual(plan.Component.getProperty("Value").LiteralValue, 3);
                testCase.verifyEqual(other.Component.getProperty("Value").LiteralValue, 4);
                testCase.verifyNotEmpty(plan.Document.getComponentByName(added.Name));
                expected = plan.Document.OriginalText;
                [retained, found] = document.evaluationContext().configuration("combined", added.Name);
                testCase.verifyTrue(found, layout);
                testCase.verifyEqual(retained.Document.getComponentByName(second.Name).getProperty("Value").LiteralValue, 4);
                [source, diagnostics] = yamada.source.RoundTripGenerator().generate(document);
                testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
                testCase.verifyEqual(source, expected, layout);
                testCase.verifyEqual(document.OriginalText, original);
                testCase.verifyEqual(document.HistoryIndex, 1);
            end
        end

        function generatedComponentsKeepTheLaterSlotFallback(testCase)
            % generatedComponentsKeepTheLaterSlotFallback Reject an invalid first batch without losing a valid later placement.
            % Guarantee and failure mode: shared with failedTentativeBatchKeepsTheEstablishedLaterSlotSearch.
            document = testCase.fixture(["First", "Second"], ...
                ["app.First = uieditfield(app.UIFigure,'numeric');", "app.First.Value = 20;", ...
                "app.Second = uieditfield(app.UIFigure,'numeric');"]);
            added = document.insertComponent("uilabel", document.RootComponentId);
            document.getComponentByName("First").setProperty("Limits", [50 100]);
            document.getComponentByName("Second").setProperty("Value", 3);
            [source, diagnostics] = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
            parsed = yamada.source.AppSourceParser.parseText(source);
            first = parsed.getComponentByName("First");
            testCase.verifyGreaterThan(first.getSettings("Limits").SourceSpan.StartOffset, ...
                first.getSettings("Value").SourceSpan.EndOffset);
            testCase.verifyNotEmpty(parsed.getComponentByName(added.Name));
            testCase.verifyEqual(parsed.getComponentByName("Second").getProperty("Value").LiteralValue, 3);
        end

    end

    methods (Test, TestTags = {'fast'})
        % Guarantee: emitted source is reused only for identical, validated inputs.
        % Failure mode: generation returns an earlier emission after values or the registry changed.
        function combinedPlansReuseExactCompleteEmissions(testCase)
            % combinedPlansReuseExactCompleteEmissions Parse and assemble one complete candidate across every layout.
            for layout = ["absolute", "flat", "nested"]
                document = testCase.numericFixture(2, layout);
                first = document.getComponentByName("Field1");
                added = document.insertComponent("uilabel", first.ParentId);
                first.setProperty("Value", 3);
                document.getComponentByName("Field2").setProperty("Value", 4);
                original = document.OriginalText;
                plan = yamada.source.PropertySourcePlan.combined(document, first);
                testCase.verifyEqual(plan.Component.getProperty("Value").LiteralValue, 3);
                testCase.verifyNotEmpty(plan.Document.getComponentByName(added.Name));
                expected = plan.Document.OriginalText;
                retained = yamada.source.PropertySourcePlan.combined(document, first);
                testCase.verifyEqual(retained.Document.OriginalText, expected);
                testCase.verifyEqual(retained.Document.getComponentByName("Field2").getProperty("Value").LiteralValue, 4);
                testCase.verifyEqual(document.OriginalText, original);
            end
        end

        function publicGenerationReusesEmissionAfterInputValidation(testCase)
            % publicGenerationReusesEmissionAfterInputValidation Preserve validation while avoiding a second assembly.
            document = testCase.numericFixture(2);
            document.insertComponent("uilabel", document.RootComponentId);
            first = document.getComponentByName("Field1");
            first.setProperty("Value", 3);
            document.getComponentByName("Field2").setProperty("Value", 4);
            plan = yamada.source.PropertyInsertionPlanner.plan(document, first);
            expected = plan.Document.OriginalText;
            [source, diagnostics] = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
            testCase.verifyEqual(source, expected);
            testCase.verifyEqual(document.GeneratedText, expected);
        end

        function changedInputsCannotReuseAnEarlierEmission(testCase)
            % changedInputsCannotReuseAnEarlierEmission Reject stale source after values change.
            document = testCase.numericFixture(2);
            document.insertComponent("uilabel", document.RootComponentId);
            first = document.getComponentByName("Field1");
            first.setProperty("Value", 3);
            second = document.getComponentByName("Field2");
            second.setProperty("Value", 4);
            yamada.source.PropertyInsertionPlanner.plan(document, first);
            [~, found] = document.evaluationContext().lookup("complete-insertion-source");
            testCase.verifyTrue(found);
            second.setProperty("Value", 5);
            [~, found] = document.evaluationContext().lookup("complete-insertion-source");
            testCase.verifyFalse(found);
            [source, diagnostics] = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
            parsed = yamada.source.AppSourceParser.parseText(source);
            testCase.verifyEqual(parsed.getComponentByName("Field2").getProperty("Value").LiteralValue, 5);
        end

        function batchRecordsOnlyTheCompleteEmission(testCase)
            % batchRecordsOnlyTheCompleteEmission Record the complete emitted source, never a partial placement plan.
            % Guarantee and failure mode: shared with generatedComponentsParticipateInOneCompletePlacementProof.
            document = testCase.numericFixture(2);
            first = document.getComponentByName("Field1");
            first.setProperty("Value", 3);
            document.getComponentByName("Field2").setProperty("Value", 4);
            yamada.source.PropertyInsertionPlanner.plan(document, first);
            [emitted, found] = document.evaluationContext().lookup("complete-insertion-source");
            testCase.assertTrue(found);
            [source, diagnostics, edits] = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
            testCase.verifyEqual(emitted.Text, source);
            % Publication applies the returned edits, so the reused emission must carry them.
            testCase.verifyEqual(yamada.source.SourcePatchBatch(document.CurrentText, edits).AfterText, source);
            plan = yamada.source.PropertySourcePlan.combined(document, first);
            testCase.verifyEqual(plan.Component.getProperty("Value").LiteralValue, 3);
            testCase.verifyEqual(plan.Document.getComponentByName("Field2").getProperty("Value").LiteralValue, 4);
        end
    end

    methods (Access = private)
        function document = numericFixture(testCase, count, layout)
            % numericFixture Create controls without explicit Value settings for owner-scaling coverage.
            arguments (Input)
                testCase (1, 1) PropertyInsertionBatchTest
                count (1, 1) double
                layout (1, 1) string = "absolute"
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
            end
            fields = "Field" + (1:count);
            names = fields;
            initialization = strings(1, 0);
            parent = "UIFigure";
            if layout ~= "absolute"
                depth = 1;
                if layout == "nested", depth = 3; end
                for index = 1:depth
                    grid = "Grid" + index;
                    names(end + 1) = grid; %#ok<AGROW>
                    initialization(end + 1) = "app." + grid + " = uigridlayout(app." + parent + ",[2 1]);"; %#ok<AGROW>
                    parent = grid;
                end
            end
            initialization = [initialization "app." + fields + " = uieditfield(app." + parent + ",'numeric');"];
            document = testCase.fixture(names, initialization);
        end

        function document = fixture(testCase, names, initialization)
            % fixture Parse owned source while preserving original lines and constructor grouping.
            arguments (Input)
                testCase (1, 1) PropertyInsertionBatchTest
                names (1, :) string
                initialization (1, :) string
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
            end
            source = strjoin(["classdef BatchInsertionFixture < handle", ...
                "properties", "UIFigure matlab.ui.Figure", names, "end", "methods", ...
                "function app = BatchInsertionFixture", "createComponents(app);", "end", ...
                "function createComponents(app)", "app.UIFigure = uifigure(Visible='off');", ...
                initialization, "end", "end", "end"], sprintf("\r\n"));
            document = yamada.source.AppSourceParser.parseText(source);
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
