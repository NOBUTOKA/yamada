classdef (TestTags = {'fast', 'model', 'generation', 'gridOverlay'}) SubtreeReparentTest < matlab.unittest.TestCase
    % SubtreeReparentTest Verify identity-preserving atomic subtree parent changes.
    %   Tests cover layout conversion, source relocation and history restoration.

    properties (TestParameter)
        % Existing - Where the destination's existing children are created relative to the moved root.
        Existing = {"before", "between", "after"}
    end

    methods (Test)
        % Guarantee: a move into an already initialized parent keeps every statement in place, and the model
        % lists the destination's children in the order the source creates them.
        % Failure mode: the model appends the root while the source still creates it before an existing child,
        % so the reopened app orders the children differently, or the move rewrites other statements.
        function initializedDestinationKeepsStatementsInPlace(testCase, Existing)
            % initializedDestinationKeepsStatementsInPlace Retarget only the parent argument of the moved root.
            labels = ["app.First = uilabel(app.Dest);"; "app.First.Position = [1 1 50 20];"; ...
                "app.Second = uilabel(app.Dest);"; "app.Second.Position = [60 1 50 20];"];
            moved = ["app.Source = uipanel(app.UIFigure);"; "app.Source.Position = [401 1 300 300];"; ...
                "app.Moved = uipanel(app.Source);"; "app.Moved.Position = [5 6 120 90];"; ...
                "app.Leaf = uibutton(app.Moved);"; "app.Leaf.Position = [7 8 30 20];"];
            switch Existing
                case "before", body = [moved; labels]; expected = ["Moved" "First" "Second"];
                case "between", body = [labels(1:2); moved; labels(3:4)]; expected = ["First" "Moved" "Second"];
                case "after", body = [labels; moved]; expected = ["First" "Second" "Moved"];
            end
            source = strjoin(["classdef InPlaceFixture < handle"; "properties"; "UIFigure matlab.ui.Figure"; ...
                "Dest matlab.ui.container.Panel"; "First matlab.ui.control.Label"; "Second matlab.ui.control.Label"; ...
                "Source matlab.ui.container.Panel"; "Moved matlab.ui.container.Panel"; "Leaf matlab.ui.control.Button"; ...
                "end"; "methods"; "function app = InPlaceFixture"; "createComponents(app);"; "end"; ...
                "function createComponents(app)"; "app.UIFigure = uifigure('Visible','off');"; ...
                "app.UIFigure.Position = [100 100 800 600];"; "app.Dest = uipanel(app.UIFigure);"; ...
                "app.Dest.Position = [1 1 400 300];"; body; "end"; "end"; "end"], string(sprintf("\r\n")));
            document = yamada.source.AppSourceParser.parseText(source);
            root = document.getComponentByName("Moved");
            destination = document.getComponentByName("Dest");
            captured = EditAssertions.capture(document);
            document.reparentSubtree(root.Id, destination.Id);
            EditAssertions.verifySource(testCase, document);
            EditAssertions.verifyReplay(testCase, document, captured, EditAssertions.capture(document));
            names = arrayfun(@(id) string(document.getComponent(id).Name), destination.Children);
            testCase.verifyEqual(names, expected);
            % Only the root's creation names a different parent; every other line stays where it was.
            before = splitlines(source); after = splitlines(document.CurrentText);
            testCase.assertSize(after, size(before));
            changed = find(before ~= after);
            testCase.verifySize(changed, [1 1]);
            testCase.verifyTrue(startsWith(strtrim(after(changed)), "app.Moved = uipanel("));
            moved = document.CurrentText;
            document.undo(); testCase.verifyEqual(document.CurrentText, source);
            document.redo(); testCase.verifyEqual(document.CurrentText, moved);
        end

        % Guarantee: a reparent is one undoable step that keeps identities and restores exact parent, order, and placement fields.
        % Failure mode: Undo restores the parent but not Position or Layout, reorders siblings, or loses source ownership after repeated moves.
        function movesNestedSubtreeAndRestoresExactOrder(testCase)
            % movesNestedSubtreeAndRestoresExactOrder Keep handles and identities across one undoable move.
            [document, registry, left, right, nested, leaf] = SubtreeReparentTest.fixture();
            before = document.Components;
            leftChildren = left.Children;
            beforePosition = nested.getProperty("Position").LiteralValue;
            document.markSaved();
            history = document.HistoryIndex;
            captured = EditAssertions.capture(document);
            document.reparentSubtree(nested.Id, right.Id);
            EditAssertions.verifySource(testCase, document);
            EditAssertions.verifyReplay(testCase, document, captured, EditAssertions.capture(document));
            testCase.verifyEqual(nested.ParentId, right.Id);
            testCase.verifyEqual(leaf.ParentId, nested.Id);
            testCase.verifyEqual(nested.getProperty("Position").LiteralValue, beforePosition);
            testCase.verifyEqual(document.HistoryIndex, history + 1);
            testCase.verifyEqual(document.getComponent(nested.Id), nested);
            testCase.verifyLessThan(find(document.Components == right), find(document.Components == nested));
            document.undo();
            testCase.verifyEqual(document.Components, before);
            testCase.verifyEqual(left.Children, leftChildren);
            testCase.verifyEmpty(right.Children);
            testCase.verifyEqual(nested.ParentId, left.Id);
            testCase.verifyFalse(document.IsDirty);
            document.redo();
            testCase.verifyEqual(nested.ParentId, right.Id);
        end

        function movesAcrossAbsoluteAndGridBoundaries(testCase)
            % movesAcrossAbsoluteAndGridBoundaries Restore both parent and placement fields on undo.
            [document, registry, left, right, ~, leaf] = SubtreeReparentTest.fixture();
            grid = document.insertComponent("uigridlayout", right.Id);
            original = leaf.getProperty("Position").LiteralValue;
            document.reparentSubtree(leaf.Id, grid.Id);
            testCase.verifyEmpty(leaf.getProperty("Position"));
            testCase.verifyEqual(leaf.getProperty("Layout.Row").LiteralValue, 1);
            document.undo();
            testCase.verifyEqual(leaf.getProperty("Position").LiteralValue, original);
            document.redo();
            document.reparentSubtree(leaf.Id, left.Id, [10 20 90 25]);
            testCase.verifyEmpty(leaf.getProperty("Layout.Row"));
            testCase.verifyEqual(leaf.getProperty("Position").LiteralValue, [10 20 90 25]);
            document.undo();
            testCase.verifyEqual(leaf.ParentId, grid.Id);
            testCase.verifyEmpty(leaf.getProperty("Position"));
        end

        % Guarantee: moving parsed components relocates their initialization correctly and keeps callbacks, and the saved source reopens the same.
        % Failure mode: initialization stays before its new parent, a handler is rewritten, or an obsolete Position remains under a grid.
        function parsedMoveUnderLaterParentRoundTrips(testCase)
            % parsedMoveUnderLaterParentRoundTrips Relocate initialization after a later destination safely.
            [original, registry, ~, right, nested, leaf] = SubtreeReparentTest.fixture();
            source = yamada.source.NewAppGenerator().generate(original);
            document = yamada.source.AppSourceParser.parseText(source);
            nested = document.getComponentByName(nested.Name);
            right = document.getComponentByName(right.Name);
            document.reparentSubtree(nested.Id, right.Id);
            after = document.GeneratedText;
            reopened = yamada.source.AppSourceParser.parseText(after);
            testCase.verifyEqual(reopened.getComponentByName(nested.Name).ParentId, reopened.getComponentByName(right.Name).Id);
            testCase.verifyEqual(reopened.getComponentByName(leaf.Name).ParentId, reopened.getComponentByName(nested.Name).Id);
            document.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), source);
            document.redo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), after);
        end

        function preservesCallbackMethodsAndBindings(testCase)
            % preservesCallbackMethodsAndBindings Keep existing handler text while moving initialization.
            [original, registry, left, right] = SubtreeReparentTest.fixture();
            button = original.insertComponent("uibutton", left.Id);
            original.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(original, button.Id, "ButtonPushedFcn"));
            source = yamada.source.NewAppGenerator().generate(original);
            source = replace(source, "% Add callback behavior here.", "error('callback-must-not-run');");
            document = yamada.source.AppSourceParser.parseText(source);
            button = document.getComponentByName(button.Name);
            right = document.getComponentByName(right.Name);
            document.reparentSubtree(button.Id, right.Id);
            testCase.verifySubstring(document.GeneratedText, "error('callback-must-not-run');");
            testCase.verifySubstring(document.GeneratedText, ".ButtonPushedFcn = @app.");
        end

        % Guarantee: relocation that would change dependencies or conditional scope is rejected without mutation.
        % Failure mode: statements are moved out of an if block or before code they depend on, changing app behavior.
        function dependentInitializationRejectsWithoutMutation(testCase)
            % dependentInitializationRejectsWithoutMutation Keep all live state intact when relocation changes dependencies.
            [original, registry, ~, right, nested] = SubtreeReparentTest.fixture();
            source = yamada.source.NewAppGenerator().generate(original);
            marker = "app." + right.Name + " = uipanel(app.UIFigure);";
            source = replace(source, marker, "disp(app." + nested.Name + ");" + newline + "            " + marker);
            document = yamada.source.AppSourceParser.parseText(source);
            nested = document.getComponentByName(nested.Name);
            right = document.getComponentByName(right.Name);
            parent = nested.ParentId;
            before = document.Components;
            history = document.HistoryIndex;
            captured = EditAssertions.capture(document);
            testCase.verifyError(@() document.reparentSubtree(nested.Id, right.Id), ...
                "yamada:DocumentModel:UnsafeSubtreeEdit");
            EditAssertions.verifyUnchanged(testCase, document, captured);
            testCase.verifyEqual(nested.ParentId, parent);
            testCase.verifyEqual(document.Components, before);
            testCase.verifyEqual(document.HistoryIndex, history);
        end

        function gridTransferPreservesSpanAndIsAtomic(testCase)
            % gridTransferPreservesSpanAndIsAtomic Move explicit spans between independent grid parents.
            % Guarantee and failure mode: shared with movesNestedSubtreeAndRestoresExactOrder.
            [document, registry, left, right] = SubtreeReparentTest.fixture();
            first = document.insertComponent("uigridlayout", left.Id);
            second = document.insertComponent("uigridlayout", right.Id);
            leaf = document.insertComponent("uilabel", first.Id);
            document.setProperty(leaf.Id, struct("Path", "Layout.Column", "Value", {[1 2]}));
            history = document.HistoryIndex;
            document.reparentSubtree(leaf.Id, second.Id);
            testCase.verifyEqual(document.HistoryIndex, history + 1);
            testCase.verifyEqual(leaf.ParentId, second.Id);
            testCase.verifyEqual(leaf.getProperty("Layout.Column").LiteralValue, [1 2]);
            document.undo();
            testCase.verifyEqual(leaf.ParentId, first.Id);
            testCase.verifyEqual(leaf.getProperty("Layout.Column").LiteralValue, [1 2]);
        end

        function parsedLayoutConversionRemovesOwnedPosition(testCase)
            % parsedLayoutConversionRemovesOwnedPosition Remove obsolete source assignments and reopen new placement.
            % Guarantee and failure mode: shared with parsedMoveUnderLaterParentRoundTrips.
            [original, registry, ~, right, ~, leaf] = SubtreeReparentTest.fixture();
            grid = original.insertComponent("uigridlayout", right.Id);
            source = yamada.source.NewAppGenerator().generate(original);
            document = yamada.source.AppSourceParser.parseText(source);
            leaf = document.getComponentByName(leaf.Name);
            grid = document.getComponentByName(grid.Name);
            document.reparentSubtree(leaf.Id, grid.Id);
            after = document.GeneratedText;
            testCase.verifyFalse(contains(after, "app." + leaf.Name + ".Position ="));
            reopened = yamada.source.AppSourceParser.parseText(after);
            testCase.verifyEqual(reopened.getComponentByName(leaf.Name).ParentId, reopened.getComponentByName(grid.Name).Id);
            testCase.verifyEqual(reopened.getComponentByName(leaf.Name).getProperty("Layout.Row").LiteralValue, 1);
            document.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), source);
        end

        function conditionalInitializationIsRejected(testCase)
            % conditionalInitializationIsRejected Do not relocate statements out of conditional scope.
            % Guarantee and failure mode: shared with dependentInitializationRejectsWithoutMutation.
            [original, registry, ~, right, nested] = SubtreeReparentTest.fixture();
            source = yamada.source.NewAppGenerator().generate(original);
            marker = "app." + nested.Name + " = uipanel(app.Panel);";
            testCase.assertTrue(contains(source, marker));
            source = replace(source, marker, "if true" + newline + "            " + marker + newline + "            end");
            document = yamada.source.AppSourceParser.parseText(source);
            nested = document.getComponentByName(nested.Name);
            right = document.getComponentByName(right.Name);
            parent = nested.ParentId;
            testCase.verifyError(@() document.reparentSubtree(nested.Id, right.Id), ...
                "yamada:DocumentModel:UnsafeSubtreeEdit");
            testCase.verifyEqual(nested.ParentId, parent);
        end

        function repeatedMovesRemainUndoable(testCase)
            % repeatedMovesRemainUndoable Retain original source ownership through repeated parent changes.
            % Guarantee and failure mode: shared with movesNestedSubtreeAndRestoresExactOrder.
            [original, registry, left, right, nested] = SubtreeReparentTest.fixture();
            source = yamada.source.NewAppGenerator().generate(original);
            document = yamada.source.AppSourceParser.parseText(source);
            nested = document.getComponentByName(nested.Name);
            left = document.getComponentByName(left.Name);
            right = document.getComponentByName(right.Name);
            document.reparentSubtree(nested.Id, right.Id);
            first = document.GeneratedText;
            document.reparentSubtree(nested.Id, left.Id);
            reopened = yamada.source.AppSourceParser.parseText(document.GeneratedText);
            testCase.verifyEqual(reopened.getComponentByName(nested.Name).ParentId, reopened.getComponentByName(left.Name).Id);
            document.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), first);
        end
    end

    methods (Static, Access = private)
        function [document, registry, left, right, nested, leaf] = fixture()
            % fixture Create a subtree before its eventual destination in generation order.
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                registry (1, 1) yamada.model.ComponentRegistry
                left (1, 1) yamada.model.ComponentRecord
                right (1, 1) yamada.model.ComponentRecord
                nested (1, 1) yamada.model.ComponentRecord
                leaf (1, 1) yamada.model.ComponentRecord
            end
            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("ReparentApp");
            left = document.insertComponent("uipanel", document.RootComponentId);
            nested = document.insertComponent("uipanel", left.Id);
            leaf = document.insertComponent("uilabel", nested.Id);
            right = document.insertComponent("uipanel", document.RootComponentId);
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
