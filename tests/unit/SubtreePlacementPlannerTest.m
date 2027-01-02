classdef (TestTags = {'fast', 'model', 'gridOverlay'}) SubtreePlacementPlannerTest < matlab.unittest.TestCase
    % SubtreePlacementPlannerTest Verify destination and layout conversion planning.
    %   These tests exercise grid spans and failure atomicity without preview UI.

    methods (Test)
        function absolutePositionIsPreservedWithOptionalOffset(testCase)
            % absolutePositionIsPreservedWithOptionalOffset Keep parent-local geometry deterministic.
            % Guarantee: moves between absolute parents keep parent-local geometry, plus an explicit offset.
            % Failure mode: planning recomputes Position and shifts the moved component.
            [document, registry, left, right, leaf] = SubtreePlacementPlannerTest.fixture();
            snapshot = yamada.model.SubtreeSnapshot(document, leaf.Id);
            before = leaf.getProperty("Position").LiteralValue;
            plan = yamada.model.SubtreePlacementPlanner.prepare(document, snapshot, right.Id, leaf.Id, [], [10 20]);
            testCase.verifyEqual(plan.ParentId, right.Id);
            testCase.verifyEqual(plan.Changes.Value, before + [10 20 0 0]);
            testCase.verifyEqual(leaf.ParentId, left.Id);
            testCase.verifyEqual(leaf.getProperty("Position").LiteralValue, before);
        end

        function rejectsCyclesRootAndInvalidParent(testCase)
            % rejectsCyclesRootAndInvalidParent Check root and construction parent restrictions.
            % Guarantee: placement into a descendant, the root, or a parent that cannot construct the child is rejected.
            % Failure mode: a reparent creates a cycle or a parent that MATLAB rejects at run time.
            [document, registry, left, ~, leaf] = SubtreePlacementPlannerTest.fixture();
            snapshot = yamada.model.SubtreeSnapshot(document, left.Id);
            testCase.verifyError(@() yamada.model.SubtreePlacementPlanner.prepare(document, snapshot, leaf.Id, ...
                string({snapshot.Records.Id})), "yamada:SubtreePlacementPlanner:CyclicParent");
            snapshot = yamada.model.SubtreeSnapshot(document, leaf.Id);
            testCase.verifyError(@() yamada.model.SubtreePlacementPlanner.prepare(document, snapshot, leaf.Id), ...
                "yamada:SubtreePlacementPlanner:InvalidParent");
            snapshot = yamada.model.SubtreeSnapshot(document, document.RootComponentId);
            testCase.verifyError(@() yamada.model.SubtreePlacementPlanner.prepare(document, snapshot, left.Id), ...
                "yamada:SubtreePlacementPlanner:RootOperation");
        end

        % Guarantee: grid destinations get a free cell or the requested cell, keep span, and never change tracks.
        % Failure mode: a move overlaps an occupied cell, silently picks another cell than the drop target, or leaves an obsolete Position.
        function absoluteToGridFindsFreeCellAndRemovesPosition(testCase)
            % absoluteToGridFindsFreeCellAndRemovesPosition Choose a free cell without altering tracks.
            [document, registry, ~, right, leaf] = SubtreePlacementPlannerTest.fixture();
            grid = document.insertComponent("uigridlayout", right.Id);
            setFixtureValues(document, grid, "RowHeight", {"1x", "1x"});
            setFixtureValues(document, grid, "ColumnWidth", {"1x", "1x"});
            existing = document.insertComponent("uilabel", grid.Id);
            snapshot = yamada.model.SubtreeSnapshot(document, leaf.Id);
            plan = yamada.model.SubtreePlacementPlanner.prepare(document, snapshot, grid.Id, leaf.Id);
            testCase.verifyEqual(plan.Changes(1).Value, 1);
            testCase.verifyEqual(plan.Changes(2).Value, 2);
            testCase.verifyEqual(plan.Changes(3).Path, "Position");
            testCase.verifyTrue(plan.Changes(3).Remove);
            testCase.verifyEqual(existing.getProperty("Layout.Column").LiteralValue, 1);
        end

        function gridToGridPreservesSpanAndRejectsFullDestination(testCase)
            % gridToGridPreservesSpanAndRejectsFullDestination Preserve span extent and reject no-space moves.
            [document, registry, left, right] = SubtreePlacementPlannerTest.fixture();
            first = document.insertComponent("uigridlayout", left.Id);
            second = document.insertComponent("uigridlayout", right.Id);
            setFixtureValues(document, second, "RowHeight", {"1x", "1x"});
            setFixtureValues(document, second, "ColumnWidth", {"1x", "1x"});
            leaf = document.insertComponent("uilabel", first.Id);
            setFixtureValues(document, leaf, "Layout.Row", [1 2]);
            snapshot = yamada.model.SubtreeSnapshot(document, leaf.Id);
            plan = yamada.model.SubtreePlacementPlanner.prepare(document, snapshot, second.Id, leaf.Id);
            testCase.verifyEqual(plan.Changes(1).Value, [1 2]);
            occupied = document.insertComponent("uilabel", second.Id);
            setFixtureValues(document, occupied, "Layout.Row", [1 2]);
            setFixtureValues(document, occupied, "Layout.Column", [1 2]);
            testCase.verifyError(@() yamada.model.SubtreePlacementPlanner.prepare(document, snapshot, second.Id, leaf.Id), ...
                "yamada:SubtreePlacementPlanner:NoSpace");
        end

        % Guarantee: placement that cannot be computed without guessing or evaluation is rejected without mutation.
        % Failure mode: the planner guesses pixels from grid cells or drops an expression-backed placement.
        function gridToAbsoluteRequiresVerifiedGeometry(testCase)
            % gridToAbsoluteRequiresVerifiedGeometry Require explicit geometry rather than guessing grid pixels.
            [document, registry, left, right] = SubtreePlacementPlannerTest.fixture();
            grid = document.insertComponent("uigridlayout", left.Id);
            leaf = document.insertComponent("uilabel", grid.Id);
            snapshot = yamada.model.SubtreeSnapshot(document, leaf.Id);
            testCase.verifyError(@() yamada.model.SubtreePlacementPlanner.prepare(document, snapshot, right.Id, leaf.Id), ...
                "yamada:SubtreePlacementPlanner:MissingGeometry");
            plan = yamada.model.SubtreePlacementPlanner.prepare(document, snapshot, right.Id, leaf.Id, [5 6 80 22]);
            testCase.verifyEqual(plan.Changes(end).Value, [5 6 80 22]);
            testCase.verifyTrue(all([plan.Changes(1:2).Remove]));
        end

        function resolvesGridConstructionAndCatalogDefaults(testCase)
            % resolvesGridConstructionAndCatalogDefaults Resolve tracks without requiring preview controls.
            % Guarantee and failure mode: shared with absoluteToGridFindsFreeCellAndRemovesPosition.
            [document, registry, ~, right, leaf] = SubtreePlacementPlannerTest.fixture();
            grid = document.insertComponent("uigridlayout", right.Id);
            snapshot = yamada.model.SubtreeSnapshot(document, leaf.Id);
            plan = yamada.model.SubtreePlacementPlanner.prepare(document, snapshot, grid.Id, leaf.Id);
            testCase.verifyEqual([plan.Changes(1:2).Value], [1 1]);
            document.setProperty(grid.Id, struct("Path", "RowHeight", "Value", {{100}}));
            document.setProperty(grid.Id, struct("Path", "ColumnWidth", "Value", {{100, 100, 100}}));
            existing = document.insertComponent("uilabel", grid.Id);
            setFixtureValues(document, existing, "Layout.Column", [1 2]);
            plan = yamada.model.SubtreePlacementPlanner.prepare(document, snapshot, grid.Id, leaf.Id);
            testCase.verifyEqual([plan.Changes(1:2).Value], [1 3]);
        end

        function requestedCellNeverFallsBackFromOccupiedRectangle(testCase)
            % requestedCellNeverFallsBackFromOccupiedRectangle Honor explicit drop cells without choosing another free cell.
            [document, registry, ~, right, leaf] = SubtreePlacementPlannerTest.fixture();
            grid = document.insertComponent("uigridlayout", right.Id);
            document.insertComponent("uilabel", grid.Id);
            snapshot = yamada.model.SubtreeSnapshot(document, leaf.Id);
            plan = yamada.model.SubtreePlacementPlanner.prepare(document, snapshot, grid.Id, leaf.Id, [], [0 0], [2 2]);
            testCase.verifyEqual(plan.Changes(1).Value, 2);
            testCase.verifyEqual(plan.Changes(2).Value, 2);
            history = document.HistoryIndex;
            testCase.verifyError(@() yamada.model.SubtreePlacementPlanner.prepare(document, snapshot, grid.Id, ...
                leaf.Id, [], [0 0], [1 1]), "yamada:SubtreePlacementPlanner:NoSpace");
            testCase.verifyEqual(document.HistoryIndex, history);
            testCase.verifyError(@() yamada.model.SubtreePlacementPlanner.prepare(document, snapshot, grid.Id, ...
                leaf.Id, [], [0 0], [3 1]), "yamada:SubtreePlacementPlanner:InvalidCell");
        end

        function expressionPlacementRejectsWithoutMutation(testCase)
            % expressionPlacementRejectsWithoutMutation Do not silently discard unevaluated placement.
            % Guarantee and failure mode: shared with gridToAbsoluteRequiresVerifiedGeometry.
            source = strjoin(["classdef PlacementApp < handle", "properties", "UIFigure", "Left", "Right", "Leaf", "end", ...
                "methods", "function app = PlacementApp", "createComponents(app);", "end", ...
                "function createComponents(app)", "app.UIFigure = uifigure(Visible='off');", ...
                "app.Left = uipanel(app.UIFigure);", "app.Right = uipanel(app.UIFigure);", ...
                "app.Leaf = uilabel(app.Left);", "app.Leaf.Position = computePosition(app);", ...
                "end", "end", "end"], sprintf("\r\n"));
            document = yamada.source.AppSourceParser.parseText(source);
            left = document.getComponentByName("Left");
            right = document.getComponentByName("Right");
            leaf = document.getComponentByName("Leaf");
            snapshot = yamada.model.SubtreeSnapshot(document, leaf.Id);
            testCase.verifyError(@() yamada.model.SubtreePlacementPlanner.prepare(document, snapshot, right.Id, leaf.Id), ...
                "yamada:SubtreePlacementPlanner:ImplicitPlacement");
            testCase.verifyEqual(leaf.ParentId, left.Id);
            testCase.verifyEqual(leaf.getProperty("Position").SourceExpression, "computePosition(app)");
        end
    end

    methods (Static, Access = private)
        function [document, registry, left, right, leaf] = fixture()
            % fixture Create two compatible absolute containers and one movable leaf.
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                registry (1, 1) yamada.model.ComponentRegistry
                left (1, 1) yamada.model.ComponentRecord
                right (1, 1) yamada.model.ComponentRecord
                leaf (1, 1) yamada.model.ComponentRecord
            end
            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("PlacementApp");
            left = document.insertComponent("uipanel", document.RootComponentId);
            right = document.insertComponent("uipanel", document.RootComponentId);
            leaf = document.insertComponent("uilabel", left.Id);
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
