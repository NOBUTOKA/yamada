classdef (TestTags = {'preview', 'ui'}) NumericPreviewReuseTest < matlab.unittest.TestCase
    % NumericPreviewReuseTest Verify numeric Value updates retain native controls and layout equivalence.
    %   Incremental rendering must agree with an independent full renderer and
    %   reject unrelated changes, unknown constraints and stale native objects.
    methods (Test)
        function valueUpdatesMatchFullRenderingAcrossFitLayouts(testCase)
            % valueUpdatesMatchFullRenderingAcrossFitLayouts Reuse each owned native field while republishing geometry.
            % Guarantee: reusing native numeric controls for Value edits gives the same result as a full rebuild.
            % Failure mode: reuse skips a geometry republish or clamps Value differently from a fresh control.
            for layout = ["absolute", "flat", "nested"]
                [document, registry, first] = numericPreviewFixture(layout);
                figure = yamada.ui.createEditorFigure(Visible="off", Position=[100 100 1100 650]);
                cleanup = onCleanup(@() delete(figure));
                left = uipanel(figure, Position=[1 1 520 600]);
                right = uipanel(figure, Position=[550 1 520 600]);
                renderer = yamada.ui.PreviewRenderer();
                [handles, diagnostics] = renderer.render(document, left);
                testCase.assertEmpty(diagnostics);
                original = handles(first.Id);
                for value = [3 -2 1e6]
                    document.setProperty(first.Id, struct("Path", "Value", "Value", {value}));
                    document.validatePropertyCommit();
                    [applied, diagnostics, geometry] = renderer.synchronize(document, handles, ...
                        yamada.ui.RefreshRequest("properties", first.Id, "Value"));
                    testCase.verifyTrue(applied, layout);
                    testCase.verifyEmpty(diagnostics);
                    testCase.verifyFalse(geometry);
                    original = handles(first.Id);
                    testCase.verifyEqual(original.Value, value);
                end
                reference = yamada.ui.PreviewRenderer().render(document, right);
                % A fixed pause can end before the Grid Layout resize throttle relayouts the reference.
                drawnow;
                yamada.ui.waitForPreviewLayout(figure, right);
                testCase.verifyEqual(original.Value, reference(first.Id).Value);
                testCase.verifyEqual(original.Limits, reference(first.Id).Limits);
                if layout ~= "absolute"
                    testCase.verifyEqual(original.Position, reference(first.Id).Position, "AbsTol", 1);
                end
                clear cleanup
            end
        end

        % Guarantee: reuse applies only when the control was configured from identical inputs and is still alive.
        % Failure mode: a Limits, format, or parent change, or a deleted handle, is reused and Preview shows a wrongly configured or invalid control.
        %   Reached when Preview refreshes once after property commands that changed a constraint and the Value. The tests
        %   write those values directly, so the refresh sees both changes without intermediate source publications.
        function constraintFormatAndParentChangesFallBack(testCase)
            % constraintFormatAndParentChangesFallBack Never reuse a widget configured from different inputs.
            for kind = ["limits", "format", "parent"]
                [document, registry, first] = numericPreviewFixture("absolute");
                figure = uifigure(Visible="off");
                cleanup = onCleanup(@() delete(figure));
                renderer = yamada.ui.PreviewRenderer();
                handles = renderer.render(document, figure);
                if kind == "limits"
                    first.setProperty("Limits", [-10 10]);
                elseif kind == "format"
                    first.setProperty("ValueDisplayFormat", "%.4f");
                else
                    panel = document.insertComponent("uipanel", document.RootComponentId);
                    document.reparentSubtree(first.Id, panel.Id, [], [], [10 10 100 22]);
                end
                first.setProperty("Value", 4);
                applied = renderer.synchronize(document, handles, yamada.ui.RefreshRequest("properties", first.Id, "Value"));
                testCase.verifyFalse(applied, kind);
                clear cleanup
            end
        end

        function emptyRequestsAndDeadHandlesUseTheExistingRenderer(testCase)
            % emptyRequestsAndDeadHandlesUseTheExistingRenderer Keep unsupported values and disposed widgets outside reuse.
            for kind = ["deleted", "empty"]
                % An empty numeric Value needs a catalog that documents AllowEmpty.
                if kind == "empty", assumeCatalogSupports(testCase, "uieditfield-numeric", "AllowEmpty"); end
                [document, registry] = numericPreviewFixture("absolute");
                if kind == "empty"
                    source = replace(document.CurrentText, "app.First.Value = 1;", ...
                        "app.First.AllowEmpty = ""on"";" + newline + "app.First.Value = 1;");
                    document = yamada.source.AppSourceParser.parseText(source);
                end
                first = document.getComponentByName("First");
                figure = uifigure(Visible="off");
                cleanup = onCleanup(@() delete(figure));
                renderer = yamada.ui.PreviewRenderer();
                handles = renderer.render(document, figure);
                if kind == "empty"
                    document.setProperty(first.Id, struct("Path", "Value", "Value", {[]}));
                else
                    document.setProperty(first.Id, struct("Path", "Value", "Value", {4}));
                    delete(handles(first.Id));
                end
                applied = renderer.synchronize(document, handles, yamada.ui.RefreshRequest("properties", first.Id, "Value"));
                testCase.verifyEqual(applied, kind == "empty", kind);
                clear cleanup
            end
        end
    end
end

function [document, registry, first] = numericPreviewFixture(layout)
% numericPreviewFixture Parse typed numeric controls with known constraints and optional nested fit grids.
arguments (Input)
    layout (1, 1) string
end
arguments (Output)
    document (1, 1) yamada.model.DocumentModel
    registry (1, 1) yamada.model.ComponentRegistry
    first (1, 1) yamada.model.ComponentRecord
end
registry = yamada.model.ComponentRegistry.current();
declarations = ["UIFigure matlab.ui.Figure", "First matlab.ui.control.NumericEditField", ...
    "Second matlab.ui.control.Label"];
body = ["app.UIFigure = uifigure(Visible='off');", "app.UIFigure.Position = [100 100 480 500];"];
parent = "app.UIFigure";
if layout == "nested"
    for depth = 1:3
        name = "Outer" + depth;
        declarations(end + 1) = name + " matlab.ui.container.GridLayout"; %#ok<AGROW>
        body = [body, "app." + name + " = uigridlayout(" + parent + ",[1 1]);", ...
            "app." + name + ".RowHeight = {'1x'};", "app." + name + ".ColumnWidth = {'1x'};"]; %#ok<AGROW>
        parent = "app." + name;
    end
end
if layout ~= "absolute"
    declarations(end + 1) = "Grid matlab.ui.container.GridLayout";
    body = [body, "app.Grid = uigridlayout(" + parent + ",[2 1]);", ...
        "app.Grid.RowHeight = {'fit','1x'};", "app.Grid.ColumnWidth = {'fit'};"];
    parent = "app.Grid";
end
body = [body, "app.First = uieditfield(" + parent + ",'numeric');", "app.First.Value = 1;", ...
    "app.Second = uilabel(" + parent + ");", "app.Second.Text = 'Reference';"];
if layout ~= "absolute", body = [body, "app.First.Layout.Row = 1;", "app.Second.Layout.Row = 2;"]; end
source = strjoin(["classdef NumericPreviewFixture < handle", "properties", declarations, ...
    "end", "methods", "function app = NumericPreviewFixture", "createComponents(app);", "end", ...
    "function createComponents(app)", body, "end", "end", "end"], sprintf("\r\n"));
document = yamada.source.AppSourceParser.parseText(source);
first = document.getComponentByName("First");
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
