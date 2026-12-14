classdef (TestTags = {'fast', 'model', 'generation'}) EditTransactionTest < matlab.unittest.TestCase
    % EditTransactionTest Verify that every user edit runs as one exclusive transaction.
    %   Each yamada.model.EditKind member has a public operation case, and an
    %   edit that arrives while another edit of the same document runs is refused.

    properties (TestParameter)
        Kind = cellstr(string(enumeration("yamada.model.EditKind")))'
    end

    methods (Test)
        % Guarantee: every operation kind has a public entry point that commits its request with the expected history and clipboard effect.
        % Failure mode: an operation kind is added without a public case, or an entry point commits nothing, several history steps, or a stray clipboard change.
        function everyKindCommitsThroughItsPublicOperation(testCase, Kind)
            % everyKindCommitsThroughItsPublicOperation Run the public case of one operation kind.
            [document, clipboard] = EditTransactionTest.fixture();
            root = document.RootComponentId;
            button = document.getComponentByName("Button");
            panel = document.getComponentByName("Panel");
            count = numel(document.Components);
            history = document.HistoryIndex;
            switch Kind
                case "SetProperties"
                    document.setProperty(button.Id, struct("Path", "Text", "Value", {"Go"}));
                    testCase.verifyEqual(button.getProperty("Text").LiteralValue, "Go");
                    steps = 1;
                case "EditAxes"
                    axes = document.getComponentByName("UIAxes");
                    document.editAxesInspector(axes.Id, "XAxis.TickLabelFormat", "%.2f", "set");
                    testCase.verifySubstring(document.CurrentText, "%.2f");
                    steps = 1;
                case "InsertComponent"
                    inserted = document.insertComponent("uibutton", root);
                    testCase.verifyEqual(inserted.ParentId, root);
                    testCase.verifyNumElements(document.Components, count + 1);
                    steps = 1;
                case "DeleteComponent"
                    document.removeSubtree(panel.Id);
                    testCase.verifyEmpty(document.getComponentByName("Panel"));
                    steps = 1;
                case "RenameComponent"
                    document.renameComponent(button.Id, "GoButton");
                    testCase.verifyEqual(document.getComponent(button.Id).Name, "GoButton");
                    steps = 1;
                case "Copy"
                    clipboard.copy(document, button.Id);
                    testCase.verifyTrue(clipboard.hasContents());
                    testCase.verifyNumElements(document.Components, count);
                    steps = 0;
                case "Cut"
                    clipboard.cut(document, panel.Id);
                    testCase.verifyTrue(clipboard.hasContents());
                    testCase.verifyEmpty(document.getComponentByName("Panel"));
                    steps = 1;
                case "Paste"
                    clipboard.copy(document, button.Id);
                    pasted = clipboard.paste(document, root);
                    testCase.verifyEqual(pasted.ParentId, root);
                    testCase.verifyNumElements(document.Components, count + 1);
                    steps = 1;
                case "Reparent"
                    document.reparentSubtree(button.Id, panel.Id);
                    testCase.verifyEqual(document.getComponent(button.Id).ParentId, panel.Id);
                    steps = 1;
                case "EditGrid"
                    grid = document.getComponentByName("Grid");
                    document.applyGridLayoutEdit(grid.Id, ...
                        struct("ComponentId", grid.Id, "Path", "RowHeight", "Value", {{50, 60}}));
                    testCase.verifyEqual(grid.getProperty("RowHeight").LiteralValue, {50, 60});
                    steps = 1;
                case "EditCallback"
                    document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", "ButtonPushed");
                    testCase.verifySubstring(document.CurrentText, "function ButtonPushed(");
                    steps = 1;
                case "Undo"
                    document.setProperty(button.Id, struct("Path", "Text", "Value", {"Go"}));
                    history = document.HistoryIndex;
                    document.undo();
                    testCase.verifyEqual(button.getProperty("Text").LiteralValue, "Run");
                    steps = -1;
                case "Redo"
                    document.setProperty(button.Id, struct("Path", "Text", "Value", {"Go"}));
                    document.undo();
                    history = document.HistoryIndex;
                    document.redo();
                    testCase.verifyEqual(button.getProperty("Text").LiteralValue, "Go");
                    steps = 1;
                otherwise
                    testCase.assertFail(sprintf("EditKind ""%s"" has no public operation case.", Kind));
            end
            testCase.verifyEqual(document.HistoryIndex, history + steps);
            EditAssertions.verifySource(testCase, document);
        end

        % Guarantee: an edit that arrives while another edit of the same document runs is refused, and the running edit completes.
        % Failure mode: a listener woken by the running edit's parse notification changes the document part-way through that edit.
        function reentrantEditIsRefusedWhileAnEditRuns(testCase)
            % reentrantEditIsRefusedWhileAnEditRuns Reenter from the parse notification an editor follows.
            [document, clipboard] = EditTransactionTest.fixture(["axes(app.UIAxes);", "xlabel(""x"");"]);
            existing = document.getComponentByName("Button");
            identifiers = strings(1, 0);
            listener = addlistener(document.ParseNotice, "Started", @(~, ~) reenter()); %#ok<NASGU>
            inserted = document.insertComponent("uibutton", document.RootComponentId);
            testCase.assertNotEmpty(identifiers);
            testCase.verifyEqual(unique(identifiers), "yamada:EditTransaction:Busy");
            testCase.verifyEqual(document.HistoryIndex, 1);
            testCase.verifyEqual(document.getComponent(inserted.Id), inserted);
            EditAssertions.verifySource(testCase, document);

            % The released document accepts the next edit.
            clear listener
            document.undo();
            testCase.verifyEmpty(document.getComponent(inserted.Id));
            testCase.verifyFalse(clipboard.hasContents());
            testCase.verifyNotEmpty(document.getComponent(existing.Id));

            function reenter()
                % reenter Attempt an Undo and a clipboard Cut, and record how each was refused.
                for attempt = {@() document.undo(), @() clipboard.cut(document, existing.Id)}
                    try
                        attempt{1}();
                        identifiers(end + 1) = "accepted"; %#ok<AGROW>
                    catch exception
                        identifiers(end + 1) = string(exception.identifier); %#ok<AGROW>
                    end
                end
            end
        end
    end

    methods (Static, Access = private)
        function [document, clipboard] = fixture(axesStatements)
            % fixture Parse an app with one component of each kind the operation cases edit.
            arguments (Input)
                axesStatements (1, :) string = string.empty(1, 0)
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                clipboard (1, 1) yamada.model.ComponentClipboard
            end
            source = strjoin(["classdef KindApp < handle", "properties", ...
                "UIFigure matlab.ui.Figure", "Button matlab.ui.control.Button", ...
                "Panel matlab.ui.container.Panel", "Grid matlab.ui.container.GridLayout", ...
                "Label matlab.ui.control.Label", "UIAxes matlab.ui.control.UIAxes", "end", "methods", ...
                "function app = KindApp", "createComponents(app);", "end", ...
                "function createComponents(app)", "app.UIFigure = uifigure(Visible='off');", ...
                "app.Button = uibutton(app.UIFigure);", "app.Button.Text = ""Run"";", "app.Button.Position = [10 10 100 22];", ...
                "app.Panel = uipanel(app.UIFigure);", "app.Panel.Position = [200 20 300 200];", "app.Grid = uigridlayout(app.UIFigure, [2 2]);", ...
                "app.Label = uilabel(app.Grid);", "app.UIAxes = uiaxes(app.UIFigure);", ...
                axesStatements, "end", "end", "end"], sprintf("\r\n"));
            document = yamada.source.AppSourceParser.parseText(source);
            clipboard = yamada.model.ComponentClipboard();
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
