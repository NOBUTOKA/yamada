classdef (TestTags = {'fast', 'model', 'generation'}) SubtreeReferenceTest < matlab.unittest.TestCase
    % SubtreeReferenceTest Verify internal reference remapping and external reference scope.
    %   References are emitted after target creation without evaluating expressions.

    methods (Test)
        function dottedSpellingsMapToCopiedChildAndKeepComments(testCase)
            % dottedSpellingsMapToCopiedChildAndKeepComments Read spaced and continued references as their plain spelling.
            % Guarantee: spacing and continuations around a dot name the same component in parsing, Copy, Paste, and reopening, also after a rename, and a pasted group selects its own copied tab only after creating it.
            % Failure mode: the pasted group selects the original tab or selects its tab before creating it, loses its child, or drops a continuation comment.
            [original, ~, group] = SubtreeReferenceTest.fixture();
            source = replace(original.OriginalText, "app." + group.Name + ".SelectedTab = app.SecondTab;", ...
                "app . " + group.Name + ".SelectedTab = app. ... keep" + newline + "            SecondTab;");
            source = replace(source, "app.SecondTab = uitab(app." + group.Name, ...
                "app . SecondTab = uitab(app . ... parent" + newline + "            " + group.Name);
            testCase.assertSubstring(source, "... keep");
            testCase.assertSubstring(source, "... parent");
            document = yamada.source.AppSourceParser.parseText(source);
            group = document.getComponentByName(group.Name);
            tab = document.getComponentByName("SecondTab");
            testCase.verifyEqual(tab.ParentId, group.Id);
            document.renameComponent(tab.Id, "RenamedTab");
            testCase.verifySubstring(document.CurrentText, "app. ... keep" + newline + "            RenamedTab;");
            clipboard = yamada.model.ComponentClipboard();
            clipboard.copy(document, group.Id);
            copied = clipboard.paste(document, document.RootComponentId);
            target = document.getComponent(copied.getProperty("SelectedTab").Metadata.SubtreeReferenceId);
            testCase.verifyEqual(target.ParentId, copied.Id);
            testCase.verifyNotEqual(target.Id, tab.Id);
            testCase.verifySubstring(document.CurrentText, "app. ... keep" + newline + "            " + target.Name + ";");
            testCase.verifySubstring(document.CurrentText, "app . ... parent" + newline + "            " + copied.Name);
            creation = strfind(document.CurrentText, target.Name + " = uitab(");
            assignment = strfind(document.CurrentText, copied.Name + ".SelectedTab =");
            testCase.assertNumElements([creation assignment], 2);
            testCase.verifyLessThan(creation, assignment);
            reopened = yamada.source.AppSourceParser.parseText(document.CurrentText);
            reopenedGroup = reopened.getComponentByName(copied.Name);
            testCase.verifyEqual(reopened.getComponentByName(target.Name).ParentId, reopenedGroup.Id);
            testCase.verifyEqual(yamada.source.ComponentReference.expressionName( ...
                reopenedGroup.getProperty("SelectedTab").SourceExpression), target.Name);
        end

        function externalContextMenuSurvivesTargetRename(testCase)
            % externalContextMenuSurvivesTargetRename Keep external identity while resolving its current name.
            % Guarantee: references outside the subtree follow the target's identity through renames.
            % Failure mode: Paste emits the old name of a renamed context menu and the source no longer runs.
            [document, registry, ~, button, menu] = SubtreeReferenceTest.fixture();
            clipboard = yamada.model.ComponentClipboard();
            clipboard.copy(document, button.Id);
            document.renameComponent(menu.Id, "RenamedMenu");
            copied = clipboard.paste(document, document.RootComponentId);
            testCase.verifyEqual(copied.getProperty("ContextMenu").Metadata.SubtreeReferenceId, menu.Id);
            testCase.verifySubstring(document.GeneratedText, "app." + copied.Name + ".ContextMenu = app.RenamedMenu;");
            testCase.verifyEqual(button.getProperty("ContextMenu").SourceExpression, "app.RenamedMenu");
        end

        function deletionRetargetsCopiedSelectedTab(testCase)
            % deletionRetargetsCopiedSelectedTab Repair a surviving group selection in the same undoable deletion.
            % Guarantee: deleting or moving away the tab a copied group selects retargets the selection in the same undo step.
            % Failure mode: the edit leaves a dangling SelectedTab reference or needs a second undo step.
            [document, registry, group] = SubtreeReferenceTest.fixture();
            clipboard = yamada.model.ComponentClipboard();
            clipboard.copy(document, group.Id);
            copied = clipboard.paste(document, document.RootComponentId);
            target = document.getComponent(copied.getProperty("SelectedTab").Metadata.SubtreeReferenceId);
            history = document.HistoryIndex;
            before = document.CurrentText;
            previous = document.getComponent(copied.Children(1));
            document.reparentSubtree(target.Id, group.Id);
            testCase.verifyEqual(target.ParentId, group.Id);
            testCase.verifyEqual(copied.getProperty("SelectedTab").Metadata.SubtreeReferenceId, previous.Id);
            testCase.verifyEqual(document.HistoryIndex, history + 1);
            document.undo();
            testCase.verifyEqual(document.CurrentText, before);
            testCase.verifyEqual(copied.getProperty("SelectedTab").Metadata.SubtreeReferenceId, target.Id);
            document.removeSubtree(target.Id);
            after = document.CurrentText;
            testCase.verifyEqual(copied.getProperty("SelectedTab").SourceExpression, "app." + previous.Name);
            testCase.verifyEqual(copied.getProperty("SelectedTab").Metadata.SubtreeReferenceId, previous.Id);
            testCase.verifyEqual(document.HistoryIndex, history + 1);
            document.undo();
            testCase.verifyEqual(document.CurrentText, before);
            testCase.verifyEqual(copied.getProperty("SelectedTab").Metadata.SubtreeReferenceId, target.Id);
            document.redo();
            testCase.verifyEqual(document.CurrentText, after);
            document.removeSubtree(previous.Id);
            testCase.verifyEmpty(copied.Children);
            testCase.verifyEmpty(copied.getProperty("SelectedTab"));
            document.undo();
            testCase.verifyEqual(document.CurrentText, after);
        end

        % Guarantee: after a deletion and its Undo and Redo, a pasted reference records the component it names now: another button of the group, or none when its context menu is gone.
        % Failure mode: the pasted component keeps the ID of the deleted button or menu, because only SelectedTab or only owners with a changed statement are read again.
        function deletionLeavesNoTargetToRemovedComponent(testCase)
            % deletionLeavesNoTargetToRemovedComponent Check the targets of SelectedObject and ContextMenu references.
            [document, ~, ~, button, menu] = SubtreeReferenceTest.fixture();
            source = replace(document.OriginalText, "app." + button.Name + " = uibutton(", ...
                "app.Choice = uibuttongroup(app.UIFigure);" + newline + "app.ChoiceA = uiradiobutton(app.Choice);" + newline + ...
                "app.ChoiceB = uiradiobutton(app.Choice);" + newline + "app.Choice.SelectedObject = app.ChoiceB;" + newline + ...
                "app." + button.Name + " = uibutton(");
            source = replace(source, "properties", "properties" + newline + "Choice" + newline + "ChoiceA" + newline + "ChoiceB");
            document = yamada.source.AppSourceParser.parseText(source);
            button = document.getComponentByName(button.Name); menu = document.getComponentByName(menu.Name);
            choice = document.getComponentByName("Choice");

            % The group statement names another button after the deletion.
            copied = document.pasteSubtree(document.copySubtree(choice.Id), document.RootComponentId);
            [kept, removed] = deal(copied.Children(1), copied.Children(2));
            target = @() string(copied.getProperty("SelectedObject").Metadata.SubtreeReferenceId);
            testCase.assertEqual(target(), removed);
            document.removeSubtree(removed); testCase.verifyEqual(target(), kept);
            document.undo(); testCase.verifyEqual(target(), removed);
            document.redo(); testCase.verifyEqual(target(), kept);

            % The button statement stays, but the menu it names is gone.
            copied = document.pasteSubtree(document.copySubtree(button.Id), document.RootComponentId);
            recorded = @() isfield(copied.getProperty("ContextMenu").Metadata, "SubtreeReferenceId");
            testCase.assertTrue(recorded());
            document.removeSubtree(menu.Id); testCase.verifyFalse(recorded());
            document.undo(); testCase.verifyEqual(string(copied.getProperty("ContextMenu").Metadata.SubtreeReferenceId), menu.Id);
            document.redo(); testCase.verifyFalse(recorded());
        end

        % Guarantee: the last tab of a group can be deleted when the source sets other group properties after SelectedTab, and Undo and Redo return the same source.
        % Failure mode: the deletion is refused because Undo would return the values of the group in another order.
        function lastTabLeavesGroupWithLaterSettings(testCase)
            % lastTabLeavesGroupWithLaterSettings Delete the only tab of a group whose Position follows its selection.
            source = strjoin(["classdef LastTabApp < handle", "properties", "UIFigure", "Group", "Tab", "end", "methods", ...
                "function app = LastTabApp", "createComponents(app);", "end", "function createComponents(app)", ...
                "app.UIFigure = uifigure('Visible', 'off');", "app.Group = uitabgroup(app.UIFigure);", ...
                "app.Tab = uitab(app.Group);", "app.Group.SelectedTab = app.Tab;", "app.Group.Position = [10 10 200 100];", ...
                "end", "end", "end"], newline);
            document = yamada.source.AppSourceParser.parseText(source);
            document.removeSubtree(document.getComponentByName("Tab").Id);
            deleted = document.CurrentText;
            group = document.getComponentByName("Group");
            testCase.verifyEmpty(group.Children);
            testCase.verifyEmpty(group.getProperty("SelectedTab"));
            document.undo();
            testCase.verifyEqual(document.CurrentText, source);
            testCase.verifyEqual(group.getProperty("SelectedTab").SourceExpression, "app.Tab");
            document.redo();
            testCase.verifyEqual(document.CurrentText, deleted);
        end

        % Guarantee: deleting a tab that several writes select removes each write made before any other tab exists, retargets each later write keeping its setting identity, preserves its edited statement text after the deletion and Redo, and undoes both in one step.
        % Failure mode: one write keeps the deleted name, the retargeted write takes the removed write's identity, its preserved region keeps the deleted name, or Undo or Redo binds stale settings or new identities.
        function deletionRepairsEveryWriteOfTheSelection(testCase)
            % deletionRepairsEveryWriteOfTheSelection Remove early selections and retarget later ones in one deletion.
            [original, ~, group] = SubtreeReferenceTest.fixture();
            crlf = sprintf("\r\n");
            source = replace(original.OriginalText, "app.FirstTab = uitab(app.Group);" + crlf + ...
                "app.SecondTab = uitab(app.Group);" + crlf + "app.Group.SelectedTab = app.SecondTab;", ...
                "app.FirstTab = uitab(app.Group);" + crlf + "app.Group.SelectedTab = app.FirstTab;" + crlf + ...
                "app.SecondTab = uitab(app.Group);" + crlf + "app.Group.SelectedTab = app.FirstTab;");
            document = yamada.source.AppSourceParser.parseText(source);
            group = document.getComponentByName(group.Name);
            history = document.HistoryIndex;
            before = document.CurrentText;
            ids = [group.getSettings("SelectedTab").Id];

            % One deletion drops the early write and retargets the later one.
            document.removeSubtree(document.getComponentByName("FirstTab").Id);
            after = document.CurrentText;
            testCase.verifyEqual(count(after, "SelectedTab"), 1);
            testCase.verifyEqual(string({group.getSettings("SelectedTab").SourceExpression}), "app.SecondTab");
            testCase.verifyEqual([group.getSettings("SelectedTab").Id], ids(2));
            testCase.verifyEqual(document.HistoryIndex, history + 1);
            reopened = yamada.source.AppSourceParser.parseText(after);
            testCase.verifyEqual(string({reopened.getComponentByName(group.Name).getSettings("SelectedTab").SourceExpression}), ...
                "app.SecondTab");
            testCase.verifyEqual(string({document.UnknownRegions.Text}), string({reopened.UnknownRegions.Text}));

            % Undo restores both writes in place, and Redo repeats the same patch.
            document.undo();
            testCase.verifyEqual(document.CurrentText, before);
            testCase.verifyEqual(string({group.getSettings("SelectedTab").SourceExpression}), ["app.FirstTab", "app.FirstTab"]);
            testCase.verifyEqual([group.getSettings("SelectedTab").Id], ids);
            document.redo();
            testCase.verifyEqual(document.CurrentText, after);
            testCase.verifyEqual(string({group.getSettings("SelectedTab").SourceExpression}), "app.SecondTab");
            testCase.verifyEqual([group.getSettings("SelectedTab").Id], ids(2));
            testCase.verifyEqual(string({document.UnknownRegions.Text}), string({reopened.UnknownRegions.Text}));
        end

        % Guarantee: a moved owner keeps its static and dynamic writes to one reference property in source order, each after the targets it names.
        % Failure mode: the static reference is deferred past a later dynamic write, so the moved group selects a different tab.
        function movedSelectionKeepsSamePropertyOrder(testCase)
            % movedSelectionKeepsSamePropertyOrder Order a static SelectedTab write before a later dynamic one after a move.
            [original, ~, group] = SubtreeReferenceTest.fixture();
            static = "app." + group.Name + ".SelectedTab = app.SecondTab;";
            dynamic = "app." + group.Name + ".SelectedTab = app.('FirstTab');";
            source = replace(original.OriginalText, static, static + newline + "            " + dynamic);
            testCase.assertSubstring(source, dynamic);
            document = yamada.source.AppSourceParser.parseText(source);
            group = document.getComponentByName(group.Name);
            panel = document.insertComponent("uipanel", document.RootComponentId);
            document.reparentSubtree(group.Id, panel.Id);
            moved = document.CurrentText;
            creation = strfind(moved, "app.SecondTab = uitab(");
            first = strfind(moved, static);
            second = strfind(moved, dynamic);
            testCase.assertNumElements([creation first second], 3);
            testCase.verifyLessThan(creation, first);
            testCase.verifyLessThan(first, second);
            reopened = yamada.source.AppSourceParser.parseText(moved);
            testCase.verifyEqual(reopened.getComponentByName(group.Name).ParentId, reopened.getComponentByName(panel.Name).Id);
        end

        function continuedParentMovesBesideDynamicAccess(testCase)
            % continuedParentMovesBesideDynamicAccess Rename only the parent name and keep unrelated dynamic code.
            % Guarantee: a move rewrites a spaced or continued parent argument in place, and aliases or dynamic access elsewhere do not block it.
            % Failure mode: the move is refused, drops the continuation comment, or leaves the group under its old parent.
            [original, ~, group] = SubtreeReferenceTest.fixture();
            source = replace(original.OriginalText, "app." + group.Name + " = uitabgroup(app.UIFigure", ...
                "app . " + group.Name + " = uitabgroup(app. ... parent" + newline + "            UIFigure");
            dynamic = "            alias = app;" + newline + "            probe = app.('" + group.Name + "');" + newline;
            source = replace(source, "app.Button.ContextMenu = app.Menu;", "app.Button.ContextMenu = app.Menu;" + newline + dynamic);
            testCase.assertSubstring(source, "... parent");
            testCase.assertSubstring(source, "alias = app;");
            document = yamada.source.AppSourceParser.parseText(source);
            group = document.getComponentByName(group.Name);
            panel = document.insertComponent("uipanel", document.RootComponentId);
            document.reparentSubtree(group.Id, panel.Id);
            testCase.verifySubstring(document.CurrentText, "uitabgroup(app. ... parent" + newline + "            " + panel.Name);
            testCase.verifySubstring(document.CurrentText, dynamic);
            reopened = yamada.source.AppSourceParser.parseText(document.CurrentText);
            testCase.verifyEqual(reopened.getComponentByName(group.Name).ParentId, reopened.getComponentByName(panel.Name).Id);
        end

        function unsupportedInternalReferenceBlocksRelocation(testCase)
            % unsupportedInternalReferenceBlocksRelocation Preserve opaque dependencies rather than emitting forward references.
            % Guarantee: a move that would relocate an unsupported internal reference is rejected without change.
            % Failure mode: the move emits an opaque reference before the target it names.
            [original, registry, group] = SubtreeReferenceTest.fixture();
            source = replace(original.OriginalText, ".SelectedTab = app.SecondTab;", ".UserData = app.SecondTab;");
            document = yamada.source.AppSourceParser.parseText(source);
            group = document.getComponentByName(group.Name);
            panel = document.insertComponent("uipanel", document.RootComponentId);
            parentId = group.ParentId;
            history = document.HistoryIndex;
            testCase.verifyError(@() document.reparentSubtree(group.Id, panel.Id), "yamada:DocumentModel:UnsafeSubtreeEdit");
            testCase.verifyEqual(group.ParentId, parentId);
            testCase.verifyEqual(document.HistoryIndex, history);
        end
    end

    methods (Static, Access = private)
        function [document, registry, group, button, menu] = fixture()
            % fixture Create and parse direct SelectedTab and ContextMenu references.
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                registry (1, 1) yamada.model.ComponentRegistry
                group (1, 1) yamada.model.ComponentRecord
                button (1, 1) yamada.model.ComponentRecord
                menu (1, 1) yamada.model.ComponentRecord
            end
            registry = yamada.model.ComponentRegistry.current();
            source = strjoin(["classdef ReferenceApp < handle", "properties", ...
                "UIFigure matlab.ui.Figure", "Group matlab.ui.container.TabGroup", ...
                "FirstTab matlab.ui.container.Tab", "SecondTab matlab.ui.container.Tab", ...
                "Menu matlab.ui.container.ContextMenu", "Button matlab.ui.control.Button", "end", ...
                "methods", "function app = ReferenceApp", "createComponents(app);", "end", ...
                "function createComponents(app)", "app.UIFigure = uifigure(Visible='off');", ...
                "app.Group = uitabgroup(app.UIFigure);", "app.Group.Position = [10 10 300 200];", ...
                "app.FirstTab = uitab(app.Group);", "app.SecondTab = uitab(app.Group);", ...
                "app.Group.SelectedTab = app.SecondTab;", "app.Menu = uicontextmenu(app.UIFigure);", ...
                "app.Button = uibutton(app.UIFigure);", "app.Button.Position = [10 10 100 22];", ...
                "app.Button.ContextMenu = app.Menu;", "end", "end", "end"], sprintf("\r\n"));
            document = yamada.source.AppSourceParser.parseText(source);
            group = document.getComponentByName("Group");
            button = document.getComponentByName("Button");
            menu = document.getComponentByName("Menu");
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
