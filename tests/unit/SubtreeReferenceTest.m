classdef (TestTags = {'fast', 'model', 'generation'}) SubtreeReferenceTest < matlab.unittest.TestCase
    % SubtreeReferenceTest Verify internal reference remapping and external reference scope.
    %   References are emitted after target creation without evaluating expressions.

    methods (Test)
        % Guarantee: references inside a copied subtree point to the copied targets, and deletion repairs them in the same undo step.
        % Failure mode: a copied group selects the original tab, or deleting its selected tab leaves a dangling reference.
        function selectedTabMapsToCopiedChildAndReopens(testCase)
            % selectedTabMapsToCopiedChildAndReopens Bind the copied group to its own copied tab.
            [document, registry, group] = SubtreeReferenceTest.fixture();
            clipboard = yamada.model.ComponentClipboard();
            clipboard.copy(document, group.Id);
            copied = clipboard.paste(document, document.RootComponentId);
            entry = copied.getProperty("SelectedTab");
            target = document.getComponent(entry.Metadata.SubtreeReferenceId);
            testCase.verifyEqual(target.ParentId, copied.Id);
            testCase.verifyNotEqual(target.Id, document.getComponentByName("SecondTab").Id);
            testCase.verifySubstring(document.GeneratedText, "app." + copied.Name + ".SelectedTab = app." + target.Name + ";");
            creation = strfind(document.GeneratedText, "app." + target.Name + " = uitab(");
            assignment = strfind(document.GeneratedText, "app." + copied.Name + ".SelectedTab =");
            testCase.verifyLessThan(creation, assignment);
            reopened = yamada.source.AppSourceParser.parseText(document.GeneratedText);
            testCase.verifyEqual(reopened.getComponentByName(copied.Name).getProperty("SelectedTab").SourceExpression, "app." + target.Name);
        end

        function dottedSpellingsMapToCopiedChildAndKeepComments(testCase)
            % dottedSpellingsMapToCopiedChildAndKeepComments Read spaced and continued references as their plain spelling.
            % Guarantee: spacing and continuations around a dot name the same component in parsing, Copy, Paste, and reopening, also after a rename.
            % Failure mode: the pasted group selects the original tab, loses its child, or drops a continuation comment.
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
            % Guarantee and failure mode: shared with selectedTabMapsToCopiedChildAndReopens.
            [document, registry, group] = SubtreeReferenceTest.fixture();
            clipboard = yamada.model.ComponentClipboard();
            clipboard.copy(document, group.Id);
            copied = clipboard.paste(document, document.RootComponentId);
            target = document.getComponent(copied.getProperty("SelectedTab").Metadata.SubtreeReferenceId);
            history = document.HistoryIndex;
            testCase.verifyError(@() document.reparentSubtree(target.Id, group.Id), "yamada:DocumentModel:UnsafeSubtreeEdit");
            testCase.verifyEqual(target.ParentId, copied.Id);
            before = document.CurrentText;
            previous = document.getComponent(copied.Children(1));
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

        % Guarantee: relocation emits references only after their targets exist, and otherwise rejects without change.
        % Failure mode: a move emits a forward reference or relocates an unsupported internal reference.
        function parsedGroupMovesWithReferenceAfterTargetCreation(testCase)
            % parsedGroupMovesWithReferenceAfterTargetCreation Preserve initialization dependency order when relocating a group.
            [document, registry, group] = SubtreeReferenceTest.fixture();
            panel = document.insertComponent("uipanel", document.RootComponentId);
            document.reparentSubtree(group.Id, panel.Id);
            source = document.GeneratedText;
            creation = strfind(source, "app.SecondTab = uitab(");
            assignment = strfind(source, "app." + group.Name + ".SelectedTab = app.SecondTab;");
            testCase.verifyLessThan(creation, assignment);
            reopened = yamada.source.AppSourceParser.parseText(source);
            testCase.verifyEqual(reopened.getComponentByName(group.Name).ParentId, reopened.getComponentByName(panel.Name).Id);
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
            source = replace(source, "            if isvalid(app), delete(app); end", dynamic + "            if isvalid(app), delete(app); end");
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
            original = yamada.model.NewAppFactory.createEmpty("ReferenceApp");
            group = yamada.model.ComponentRecord("group", "Group", "uitabgroup", "matlab.ui.container.TabGroup", "generated");
            group.setProperty("Position", [10 10 300 200]);
            original.addComponent(group, original.RootComponentId);
            first = yamada.model.ComponentRecord("first-tab", "FirstTab", "uitab", "matlab.ui.container.Tab", "generated");
            original.addComponent(first, group.Id);
            second = yamada.model.ComponentRecord("second-tab", "SecondTab", "uitab", "matlab.ui.container.Tab", "generated");
            original.addComponent(second, group.Id);
            entry = group.setProperty("SelectedTab", []);
            entry.setSourceExpression("app.SecondTab");
            entry.Metadata.SubtreeReferenceId = second.Id;
            definition = registry.get("uicontextmenu");
            menu = yamada.model.ComponentRecord("menu", "Menu", definition.Factory, definition.DeclaredType, "generated");
            original.addComponent(menu, original.RootComponentId);
            button = yamada.model.ComponentRecord("button", "Button", "uibutton", "matlab.ui.control.Button", "generated");
            button.setProperty("Position", [10 10 100 22]);
            original.addComponent(button, original.RootComponentId);
            entry = button.setProperty("ContextMenu", []);
            entry.setSourceExpression("app.Menu");
            entry.Metadata.SubtreeReferenceId = menu.Id;
            source = yamada.source.NewAppGenerator().generate(original);
            document = yamada.source.AppSourceParser.parseText(source);
            group = document.getComponentByName(group.Name);
            button = document.getComponentByName(button.Name);
            menu = document.getComponentByName(menu.Name);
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
