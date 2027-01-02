classdef (TestTags = {'fast', 'model', 'generation'}) EditAvailabilityTest < matlab.unittest.TestCase
    % EditAvailabilityTest Verify condition-based command eligibility and execution-time checks.
    %   Queries must leave document and clipboard state intact, reject structural
    %   constraints, and avoid source generation even with a populated clipboard.
    methods (Test)
        function queriesDoNotGenerateOrReparseCandidateSource(testCase)
            % queriesDoNotGenerateOrReparseCandidateSource Preserve query results, source, history, and clipboard contents.
            % Guarantee: availability queries are side-effect free and cheap.
            % Failure mode: menu refreshes generate candidate source or alter history and clipboard.
            [document, registry, left, right, leaf] = EditAvailabilityTest.fixture(true);
            clipboard = yamada.model.ComponentClipboard();
            clipboard.copy(document, leaf.Id);
            before = document.GeneratedText;
            history = document.HistoryIndex;
            copied = clipboard.availability("Copy", document, leaf.Id);
            cut = clipboard.availability("Cut", document, leaf.Id);
            pasted = clipboard.availability("Paste", document, right.Id);
            deleted = yamada.model.DocumentEditAvailability.deletion(document, leaf.Id);
            testCase.verifyTrue(copied.Enabled);
            testCase.verifyTrue(cut.Enabled);
            testCase.verifyTrue(pasted.Enabled);
            testCase.verifyTrue(deleted.Enabled);
            testCase.verifyTrue(EditAvailabilityTest.movable(document, leaf.Id, right.Id, registry));
            testCase.verifyEqual(document.GeneratedText, before);
            testCase.verifyEqual(document.HistoryIndex, history);
            testCase.verifyTrue(clipboard.hasContents());
        end

        % Guarantee: each command is enabled exactly when its catalog and model conditions hold, with a reason otherwise.
        % Failure mode: a valid command is disabled, such as Copy for read-only or opaque components, or an invalid one is enabled and fails.
        function readOnlyStateOnlyRestrictsMoving(testCase)
            % readOnlyStateOnlyRestrictsMoving Allow copying and deletion of indexed read-only components.
            [document, registry, left, right, leaf] = EditAvailabilityTest.fixture(false);
            clipboard = yamada.model.ComponentClipboard();
            testCase.verifyTrue(clipboard.availability("Copy", document, left.Id).Enabled);
            leaf.IsEditable = false;
            testCase.verifyTrue(clipboard.availability("Copy", document, left.Id).Enabled);
            testCase.verifyTrue(yamada.model.DocumentEditAvailability.deletion(document, left.Id).Enabled);
            testCase.verifyFalse(EditAvailabilityTest.movable(document, left.Id, right.Id, registry));
            leaf.IsEditable = true;
            testCase.verifyFalse(EditAvailabilityTest.movable(document, left.Id, leaf.Id, registry));
            testCase.verifyTrue(EditAvailabilityTest.movable(document, left.Id, right.Id, registry));
        end

        function rootAndMissingTargetsHaveReasons(testCase)
            % rootAndMissingTargetsHaveReasons Disable invalid commands without throwing from query APIs.
            [document, registry] = EditAvailabilityTest.fixture(false);
            clipboard = yamada.model.ComponentClipboard();
            for id = [document.RootComponentId "missing"]
                for action = ["Copy" "Cut" "Paste"]
                    state = clipboard.availability(action, document, id);
                    testCase.verifyFalse(state.Enabled);
                    testCase.verifyNotEmpty(state.Reason);
                end
                state = yamada.model.DocumentEditAvailability.deletion(document, id);
                testCase.verifyFalse(state.Enabled);
                testCase.verifyNotEmpty(state.Reason);
            end
        end

        % Guarantee: commands recheck their conditions at execution and remain atomic.
        % Failure mode: a command enabled from an earlier query runs after the model changed and breaks a reference or overfills a grid.
        function fullGridIsRejectedAtPaste(testCase)
            % fullGridIsRejectedAtPaste Keep the command available and check available cells at execution.
            [document, registry, ~, right, leaf] = EditAvailabilityTest.fixture(false);
            grid = document.insertComponent("uigridlayout", right.Id);
            setFixtureValues(document, grid, "RowHeight", {"1x"});
            setFixtureValues(document, grid, "ColumnWidth", {"1x"});
            clipboard = yamada.model.ComponentClipboard();
            clipboard.copy(document, leaf.Id);
            testCase.verifyTrue(clipboard.availability("Paste", document, grid.Id).Enabled);
            inserted = clipboard.paste(document, grid.Id);
            testCase.verifyTrue(clipboard.availability("Paste", document, grid.Id).Enabled);
            document.removeSubtree(inserted.Id);
            testCase.verifyTrue(clipboard.availability("Paste", document, grid.Id).Enabled);
        end

        function tabGroupsAcceptOnlyTabs(testCase)
            % tabGroupsAcceptOnlyTabs Check catalog, insertion, paste, and reparenting for tab groups.
            % Guarantee and failure mode: shared with readOnlyStateOnlyRestrictsMoving.
            [document, registry, ~, right, leaf] = EditAvailabilityTest.fixture(false);
            for id = registry.listVariantIds()
                definition = registry.getById(id);
                testCase.verifyEqual(any(definition.AllowedParentFactories == "uitabgroup"), ...
                    definition.Factory == "uitab", id);
            end

            % Reject direct placement and resolve paste through the usual ancestor fallback.
            group = document.insertComponent("uitabgroup", right.Id);
            history = document.HistoryIndex;
            testCase.verifyError(@() document.insertComponent("uilabel", group.Id), ...
                "yamada:DocumentModel:InvalidInsertionParent");
            testCase.verifyError(@() document.reparentSubtree(leaf.Id, group.Id), ...
                "yamada:DocumentModel:UnsafeSubtreeEdit");
            testCase.verifyEqual(document.HistoryIndex, history);
            clipboard = yamada.model.ComponentClipboard();
            clipboard.copy(document, leaf.Id);
            pasted = clipboard.paste(document, group.Id);
            testCase.verifyEqual(pasted.ParentId, right.Id);

            % Allow placing tabs in a group and controls inside a tab.
            tab = document.insertComponent("uitab", group.Id);
            testCase.verifyEqual(tab.ParentId, group.Id);
            pasted = clipboard.paste(document, tab.Id);
            testCase.verifyEqual(pasted.ParentId, tab.Id);
            document.reparentSubtree(leaf.Id, tab.Id);
            testCase.verifyEqual(leaf.ParentId, tab.Id);
        end

        function conditionalSelectionKeepsItsTab(testCase)
            % conditionalSelectionKeepsItsTab Refuse to move a tab whose selection yamada cannot repair.
            % Guarantee and failure mode: shared with fullGridIsRejectedAtPaste. A destination group created
            % before the selected tab lets the move keep the tab's statements in place, and one created later
            % lets it move the destination forward; neither may leave the old group selecting the moved tab.
            registry = yamada.model.ComponentRegistry.current();
            selecting = ["app.Group = uitabgroup(app.UIFigure);", "app.Group.Position = [10 10 200 150];", ...
                "app.Selected = uitab(app.Group);", ...
                "if isvalid(app)", "app.Group.SelectedTab = app.Selected;", "end"];
            destination = ["app.SecondGroup = uitabgroup(app.Right);", "app.SecondGroup.Position = [10 10 200 150];"];
            for body = {[selecting destination], [destination selecting]}
                source = strjoin(["classdef ReferenceFixture < handle", "properties", ...
                    "UIFigure matlab.ui.Figure", "Right matlab.ui.container.Panel", ...
                    "Group matlab.ui.container.TabGroup", "Selected matlab.ui.container.Tab", ...
                    "SecondGroup matlab.ui.container.TabGroup", "end", ...
                    "methods", "function app = ReferenceFixture", "createComponents(app);", "end", ...
                    "function createComponents(app)", "app.UIFigure = uifigure(Visible='off');", ...
                    "app.Right = uipanel(app.UIFigure);", "app.Right.Position = [10 10 300 200];", body{1}, ...
                    "end", "end", "end"], sprintf("\r\n"));
                document = yamada.source.AppSourceParser.parseText(source);
                group = document.getComponentByName("Group");
                tab = document.getComponentByName("Selected");
                second = document.getComponentByName("SecondGroup");
                testCase.verifyFalse(EditAvailabilityTest.movable(document, tab.Id, second.Id, registry));
                testCase.verifyTrue(yamada.model.DocumentEditAvailability.deletion(document, group.Id).Enabled);
                captured = EditAssertions.capture(document);
                testCase.verifyError(@() document.reparentSubtree(tab.Id, second.Id), "yamada:DocumentModel:UnsafeSubtreeEdit");
                EditAssertions.verifyUnchanged(testCase, document, captured);
                testCase.verifyEqual(document.HistoryIndex, 0);
            end
        end

        function measuredGeometryParticipatesInReparentConditions(testCase)
            % measuredGeometryParticipatesInReparentConditions Require measured bounds when moving a grid child to an absolute parent.
            % Guarantee and failure mode: shared with readOnlyStateOnlyRestrictsMoving.
            [document, registry, ~, right, leaf] = EditAvailabilityTest.fixture(false);
            grid = document.insertComponent("uigridlayout", document.RootComponentId);
            document.reparentSubtree(leaf.Id, grid.Id);
            testCase.verifyFalse(EditAvailabilityTest.movable(document, leaf.Id, right.Id, registry));
            testCase.verifyTrue(EditAvailabilityTest.movable(document, leaf.Id, right.Id, registry, [10 20 90 25]));
            testCase.verifyFalse(EditAvailabilityTest.movable(document, leaf.Id, right.Id, registry));
        end

        function constructorConditionsSurviveDiagnosticRefresh(testCase)
            % constructorConditionsSurviveDiagnosticRefresh Keep copy available with opaque constructor settings.
            [original, registry, ~, ~, leaf] = EditAvailabilityTest.fixture(true);
            source = replace(original.OriginalText, "app." + leaf.Name + " = uilabel(app.Panel);", ...
                "app." + leaf.Name + " = uilabel(app.Panel, 'UnknownSetting', 17);");
            document = yamada.source.AppSourceParser.parseText(source);
            leaf = document.getComponentByName(leaf.Name);
            before = yamada.model.DocumentEditAvailability.copying(document, leaf.Id);
            % An editor refresh validates again and replaces the presented reports.
            yamada.validation.ModelValidator.validate(document);
            document.presentOutput(string.empty, yamada.model.Diagnostic.empty);
            state = yamada.model.DocumentEditAvailability.copying(document, leaf.Id);
            testCase.verifyTrue(state.Enabled);
            testCase.verifyEqual(state, before);
        end

        function chosenCommandsRemainAtomicAndUndoable(testCase)
            % chosenCommandsRemainAtomicAndUndoable Execute permitted edits only after the query returns.
            % Guarantee and failure mode: shared with fullGridIsRejectedAtPaste.
            [document, registry, ~, right, leaf] = EditAvailabilityTest.fixture(true);
            before = document.OriginalText;
            history = document.HistoryIndex;
            testCase.assertTrue(EditAvailabilityTest.movable(document, leaf.Id, right.Id, registry));
            document.reparentSubtree(leaf.Id, right.Id);
            testCase.verifyEqual(document.HistoryIndex, history + 1);
            document.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), before);
            testCase.assertTrue(yamada.model.DocumentEditAvailability.deletion(document, leaf.Id).Enabled);
            document.removeSubtree(leaf.Id);
            testCase.verifyEmpty(document.getComponent(leaf.Id));
            document.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), before);
        end
    end

    methods (Static, Access = private)
        function result = movable(document, id, parentId, registry, measured)
            % movable Report whether the drop-time reparent command accepts a destination on an independent candidate.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                id (1, 1) string
                parentId (1, 1) string
                registry (1, 1) yamada.model.ComponentRegistry
                measured double = []
            end
            arguments (Output)
                result (1, 1) logical
            end
            candidate = document.structuralCandidate();
            try
                candidate.reparentSubtree(id, parentId, measured);
                result = true;
            catch
                result = false;
            end
        end

        function [document, registry, left, right, leaf] = fixture(parsed)
            % fixture Create compatible absolute parents and an optional parsed source checkpoint.
            arguments (Input)
                parsed (1, 1) logical
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                registry (1, 1) yamada.model.ComponentRegistry
                left (1, 1) yamada.model.ComponentRecord
                right (1, 1) yamada.model.ComponentRecord
                leaf (1, 1) yamada.model.ComponentRecord
            end
            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("AvailabilityFixture");
            left = document.insertComponent("uipanel", document.RootComponentId);
            right = document.insertComponent("uipanel", document.RootComponentId);
            leaf = document.insertComponent("uilabel", left.Id);
            if ~parsed, return, end
            source = yamada.source.NewAppGenerator().generate(document);
            document = yamada.source.AppSourceParser.parseText(source);
            left = document.getComponentByName(left.Name);
            right = document.getComponentByName(right.Name);
            leaf = document.getComponentByName(leaf.Name);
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
