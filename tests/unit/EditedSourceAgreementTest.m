classdef (TestTags = {'fast', 'model', 'generation'}) EditedSourceAgreementTest < matlab.unittest.TestCase
    % EditedSourceAgreementTest Verify that edited documents read as a parse of their edited source.
    %   The sources write settings that run early, repeatedly, or without
    %   effect, or that other components read. Each edit, its Undo, and its
    %   Redo must leave the model that opening the resulting source gives.

    methods (Test)
        % Guarantee: renaming components preserves quoted text on a shared property line.
        % Failure mode: unlike single-declaration help, a percent sign in a later default becomes help after an adjacent rename.
        function adjacentRenameKeepsQuotedPercent(testCase)
            % adjacentRenameKeepsQuotedPercent Rename the root and then the component named in a literal.
            for separator = [string(newline), "; "]
                source = replace(appSource("", "Spare"), newline + "UIFigure" + newline, ...
                    newline + "UIFigure" + separator + "Extra; Note = '% Button';" + newline);
                document = yamada.source.AppSourceParser.parseText(source);
                document.renameComponent(document.RootComponentId, "MainFigure");
                document.renameComponent(document.getComponentByName("Button").Id, "Go");
                testCase.verifySubstring(document.CurrentText, "'% Button'");
            end
        end

        % Guarantee: a local function continues to reserve its name when a property of the same name goes away.
        % Failure mode: rename or deletion releases both reservations. Ordinary collision tests keep the declarations intact.
        function survivingFunctionReservesName(testCase)
            % survivingFunctionReservesName Try to claim the local function's name after editing its namesake.
            source = appSource("app.Other = uibutton(app.UIFigure);", "Other") + newline + "function Button()" + newline + "end";
            for remove = [false true]
                document = yamada.source.AppSourceParser.parseText(source);
                button = document.getComponentByName("Button").Id;
                other = document.getComponentByName("Other").Id;
                if remove
                    document.removeSubtree(button);
                else
                    document.renameComponent(button, "Launch");
                end
                testCase.verifyError(@() document.renameComponent(other, "Button"), "yamada:DocumentModel:ComponentNameCollision");
            end
        end

        % Guarantee: adding a property after a callback edit places it where reopening the edited source would.
        % Failure mode: a trailing comment shifts a neighboring insertion anchor across the callback or leaves it before the comment.
        function callbackKeepsCommentWithCreation(testCase)
            % callbackKeepsCommentWithCreation Insert a tooltip after adding or removing a callback beside a comment.
            for disconnect = [false true]
                creation = "app.Button = uibutton(app.UIFigure);";
                line = creation;
                if disconnect, line = line + " app.Button.ButtonPushedFcn = @app.Missing;"; end
                document = yamada.source.AppSourceParser.parseText(replace(appSource("", "Spare"), creation, line + " % keep"));
                button = document.getComponentByName("Button").Id;
                if disconnect
                    document.applyCallbackAction(button, "ButtonPushedFcn", "Disconnect", "");
                else
                    document.applyCallbackAction(button, "ButtonPushedFcn", "New", "Pushed");
                end

                % Apply the same follow-up edit to the live and reopened documents.
                opened = yamada.source.AppSourceParser.parseText(document.CurrentText);
                change = struct("Path", "Tooltip", "Value", 't');
                document.commitPropertyChanges(button, change);
                opened.commitPropertyChanges(opened.getComponentByName("Button").Id, change);
                testCase.verifyEqual(document.CurrentText, opened.CurrentText);
            end
        end

        % Guarantee: recursive initialization warnings stay in the order a reopened document reports.
        % Failure mode: a call that expands on its first visit is ordered before the earlier warning from the other frame.
        function renameKeepsRecursiveReportOrder(testCase)
            % renameKeepsRecursiveReportOrder Enter a cycle from both ends before and after a component rename.
            source = appSource("", "Spare", ["end", "function a(app)", "if false", "b(app);", "end", ...
                "end", "function b(app)", "if false", "a(app);", "end"]);
            source = replace(source, "createComponents(app);", "createComponents(app); a(app); b(app);");
            document = yamada.source.AppSourceParser.parseText(source);
            document.renameComponent(document.getComponentByName("Button").Id, "Launch");

            % Both warnings have the same message. Their spans identify the calls.
            opened = yamada.source.AppSourceParser.parseText(document.CurrentText);
            code = "unresolved-initialization-call";
            expected = opened.SourceDiagnostics(string({opened.SourceDiagnostics.Code}) == code);
            actual = document.SourceDiagnostics(string({document.SourceDiagnostics.Code}) == code);
            testCase.assertNumElements(expected, 2);
            testCase.verifyEqual([actual.SourceSpan], [expected.SourceSpan]);
        end


        % Guarantee: a callback edit keeps reading every other setting of its component as opening the source does, whether it runs before the creation, in a repeated method, or in a repeated creation.
        % Failure mode: the edit counts a setting that writes nothing or miscounts a repeated one, so later edits or Redo fail. Other callback tests edit components whose settings run once after their creation.
        function callbackEditKeepsSettingsOfUnusualRuns(testCase)
            % callbackEditKeepsSettingsOfUnusualRuns Bind a new callback beside early and repeated settings, then edit the label.
            early = appSource(["app.Target.Text = 'early';", "app.Target = uibutton(app.UIFigure);", "app.Target.Position = [1 2 30 20];"], "Target");
            repeated = appSource(["app.Target = uibutton(app.UIFigure);", "setup(app);", "setup(app);"], "Target", "app.Target.Text = 'a';");
            for source = [early, repeated]
                document = yamada.source.AppSourceParser.parseText(source);
                id = document.getComponentByName("Target").Id;
                testCase.verifyEdit(document, @() document.applyCallbackAction(id, "ButtonPushedFcn", "New", "Fresh"));
                testCase.verifyEdit(document, @() document.commitPropertyChanges(id, struct("Path", "Tooltip", "Value", 't')));
            end

            % The creation itself runs twice here, and the edit belongs to another component.
            document = yamada.source.AppSourceParser.parseText(appSource(["setup(app);", "setup(app);"], "Target", ...
                ["app.Target = uilabel(app.UIFigure, 'Text', 'a');", "app.Target.Tooltip = 't';"]));
            id = document.getComponentByName("Button").Id;
            testCase.verifyEdit(document, @() document.applyCallbackAction(id, "ButtonPushedFcn", "New", "Fresh"));
            reparsed = yamada.source.AppSourceParser.parseText(document.CurrentText);
            testCase.verifyEqual([document.getComponentByName("Target").Settings.Sequence], ...
                [reparsed.getComponentByName("Target").Settings.Sequence]);
            testCase.verifyEqual(document.getComponentByName("Target").Metadata.InitializationCreationSequence, ...
                reparsed.getComponentByName("Target").Metadata.InitializationCreationSequence);
        end

        % Guarantee: a callback edit leaves a property that the parent's layout manages read-only.
        % Failure mode: the edit makes the preserved assignment editable, so the Inspector offers a value that opening the source shows as read-only.
        function callbackEditKeepsManagedPropertyReadOnly(testCase)
            % callbackEditKeepsManagedPropertyReadOnly Bind a callback to a grid child that also assigns Position.
            document = yamada.source.AppSourceParser.parseText(appSource(["app.Grid = uigridlayout(app.UIFigure);", ...
                "app.Target = uibutton(app.Grid);", "app.Target.Position = [1 2 30 20];"], ["Grid", "Target"]));
            component = document.getComponentByName("Target");
            testCase.assertFalse(component.getProperty("Position").IsEditable);
            testCase.verifyEdit(document, @() document.applyCallbackAction(component.Id, "ButtonPushedFcn", "New", "Fresh"));
            testCase.verifyFalse(component.getProperty("Position").IsEditable);
        end

        % Guarantee: adding or removing a creation callback updates which values of every component are known, as opening the source does.
        % Failure mode: other components keep values read before the edit, so the Inspector shows as known a value the callback may change, or keeps it unknown after Undo. The other callback edits bind callbacks that run after construction.
        function creationCallbackUpdatesKnownValues(testCase)
            % creationCallbackUpdatesKnownValues Bind a CreateFcn to a grid child, then undo and redo it.
            document = yamada.source.AppSourceParser.parseText(appSource(["app.Grid = uigridlayout(app.UIFigure);", ...
                "app.Grid.ColumnWidth = {'1x', '1x'};", "app.Target = uilabel(app.Grid);", "app.Target.Text = 'a';"], ["Grid", "Target"]));
            id = document.getComponentByName("Target").Id;
            testCase.verifyEdit(document, @() document.applyCallbackAction(id, "CreateFcn", "New", "Fresh"));
        end

        % Guarantee: editing one property keeps an argument that the creation call names twice as uncertain as opening the source does.
        % Failure mode: the edit marks both arguments certain, so the editor shows a value for a property whose result is unknown. Parser tests check only the opened document.
        function editKeepsRepeatedArgumentUncertain(testCase)
            % editKeepsRepeatedArgumentUncertain Edit the font size of a label created with two Text arguments.
            document = yamada.source.AppSourceParser.parseText(appSource( ...
                ["app.Target = uilabel(app.UIFigure, 'Text', 'a', 'Text', 'b');", "app.Target.FontSize = 12;"], "Target"));
            id = document.getComponentByName("Target").Id;
            testCase.verifyEdit(document, @() document.commitPropertyChanges(id, struct("Path", "FontSize", "Value", 14)));
        end

        % Guarantee: the resize warning of a child follows its parent, that parent's name, and its AutoResizeChildren value.
        % Failure mode: the warning keeps the old parent name after a rename, or stays absent or stale after the parent's value changes or a move, its Undo, or its Redo gives the child another parent. Other validation tests change the component that the finding names.
        function childWarningFollowsItsParent(testCase)
            % childWarningFollowsItsParent Rename the parent of a normalized panel, turn its resizing off and on, then move the panel to a parent that does not resize.
            document = yamada.source.AppSourceParser.parseText(appSource(["app.Holder = uipanel(app.UIFigure);", ...
                "app.Fixed = uipanel(app.UIFigure);", "app.Fixed.AutoResizeChildren = 'off';", ...
                "app.Target = uipanel(app.Holder);", "app.Target.Units = 'normalized';", ...
                "app.Target.Position = [0.1 0.1 0.2 0.2];"], ["Holder", "Fixed", "Target"]));
            id = document.getComponentByName("Holder").Id;
            testCase.assertTrue(any(contains(string({document.Diagnostics.Message}), "Holder")));
            testCase.verifyEdit(document, @() document.renameComponent(id, "Frame"));
            for value = ["off", "on"]
                testCase.verifyEdit(document, @() document.commitPropertyChanges(id, struct("Path", "AutoResizeChildren", "Value", char(value))));
            end
            moved = [document.getComponentByName("Target").Id, document.getComponentByName("Fixed").Id];
            testCase.verifyEdit(document, @() document.reparentSubtree(moved(1), moved(2), [5 5 80 80]));
            testCase.verifyFalse(any(string({document.Diagnostics.Code}) == "auto-resize-nonpixel-units"));
        end

        % Guarantee: moving a component to another parent leaves the components in the order in which opening the source lists them.
        % Failure mode: the document lists the components by hierarchy until it is reopened. The other move tests compare the tree, not the document's component list.
        function moveKeepsComponentsInCreationOrder(testCase)
            % moveKeepsComponentsInCreationOrder Move a grid child into an earlier panel.
            document = yamada.source.AppSourceParser.parseText(appSource(["app.Holder = uipanel(app.UIFigure);", ...
                "app.Grid = uigridlayout(app.UIFigure);", "app.Target = uilabel(app.Grid);"], ["Holder", "Grid", "Target"]));
            ids = [document.getComponentByName("Target").Id, document.getComponentByName("Holder").Id];
            testCase.verifyEdit(document, @() document.reparentSubtree(ids(1), ids(2), [1 2 30 20]));
            reparsed = yamada.source.AppSourceParser.parseText(document.CurrentText);
            testCase.verifyEqual(string({document.Components.Name}), string({reparsed.Components.Name}));
        end

        % Guarantee: pasting a nested subtree lists the copies in the order in which opening the source lists them, also after Undo and Redo.
        % Failure mode: the document lists the copies by hierarchy until it is reopened. moveKeepsComponentsInCreationOrder covers existing components only, and the clipboard tests compare the tree.
        function pasteKeepsComponentsInCreationOrder(testCase)
            % pasteKeepsComponentsInCreationOrder Copy a group whose second tab is created before the first tab's child.
            document = yamada.source.AppSourceParser.parseText(appSource(["app.Group = uitabgroup(app.UIFigure);", ...
                "app.First = uitab(app.Group);", "app.Second = uitab(app.Group);", "app.Target = uilabel(app.First);"], ...
                ["Group", "First", "Second", "Target"]));
            clipboard = document.copySubtree(document.getComponentByName("Group").Id);
            testCase.verifyEdit(document, @() document.pasteSubtree(clipboard, document.RootComponentId));
            reparsed = yamada.source.AppSourceParser.parseText(document.CurrentText);
            expected = string({reparsed.Components.Name});
            testCase.verifyEqual(string({document.Components.Name}), expected);
            document.undo();
            document.redo();
            testCase.verifyEqual(string({document.Components.Name}), expected);
        end

        % Guarantee: pasting axes that command syntax configures applies the same command to the copy.
        % Failure mode: Paste stops with an index error, or the copied command configures other axes. Clipboard tests copy axes whose calls name them.
        function pasteCopiesAxesCommands(testCase)
            % pasteCopiesAxesCommands Copy axes followed by a grid command that names no axes.
            document = yamada.source.AppSourceParser.parseText(appSource( ...
                ["app.Target = uiaxes(app.UIFigure);", "grid on", "app.Target.Position = [1 1 90 90];"], "Target"));
            id = document.getComponentByName("Target").Id;
            clipboard = document.copySubtree(id);
            testCase.verifyEdit(document, @() document.pasteSubtree(clipboard, document.RootComponentId));
            copy = document.Components(end);
            testCase.assertEqual(copy.Factory, "uiaxes");
            testCase.verifyEqual(string(copy.getSettings("XGrid").LiteralValue), "on");
        end

        % Guarantee: a grid edit that requests the values the grid already has changes neither the source nor the history.
        % Failure mode: Undo gains a step that changes nothing. Other grid edit tests request different values.
        function gridEditOfHeldValuesAddsNoHistory(testCase)
            % gridEditOfHeldValuesAddsNoHistory Request the row heights the source already assigns.
            document = yamada.source.AppSourceParser.parseText(appSource( ...
                ["app.Target = uigridlayout(app.UIFigure);", "app.Target.RowHeight = {'1x', 40};"], "Target"));
            id = document.getComponentByName("Target").Id;
            opened = EditAssertions.capture(document);
            document.applyGridLayoutEdit(id, struct("ComponentId", {id}, "Path", {"RowHeight"}, "Value", {{'1x', 40}}));
            EditAssertions.verifyUnchanged(testCase, document, opened);
        end
    end

    methods (Access = private)
        function verifyEdit(testCase, document, edit)
            % verifyEdit Run one edit and compare it, its Undo, and its Redo with parses of their sources.
            arguments (Input)
                testCase (1, 1) EditedSourceAgreementTest
                document (1, 1) yamada.model.DocumentModel
                edit (1, 1) function_handle
            end
            before = EditAssertions.capture(document);
            edit();
            EditAssertions.verifySource(testCase, document, before);
            EditAssertions.verifyReplay(testCase, document, before, EditAssertions.capture(document));
        end
    end
end

function source = appSource(body, members, setup)
% appSource Write an app whose createComponents runs BODY and whose setup method runs SETUP.
arguments (Input)
    body (1, :) string
    members (1, :) string
    setup (1, :) string = strings(1, 0)
end
arguments (Output)
    source (1, 1) string
end
helper = strings(1, 0);
if ~isempty(setup), helper = ["function setup(app)", setup, "end"]; end
source = strjoin(["classdef AgreementApp < handle", "properties", "UIFigure", "Button", members, "end", ...
    "methods", "function app = AgreementApp", "createComponents(app);", "end", "function createComponents(app)", ...
    "app.UIFigure = uifigure('Visible', 'off');", "app.Button = uibutton(app.UIFigure);", body, "end", helper, "end", "end"], string(newline));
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
