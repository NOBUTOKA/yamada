classdef (TestTags = {'fast', 'model', 'generation'}) SubtreeWorkflowTest < matlab.unittest.TestCase
    % SubtreeWorkflowTest Verify composed subtree edits and their source ownership.
    %   Tests combine parsed and generated nodes without executing opened apps.

    methods (Test)
        % Guarantee: composed move, cut, and copy edits keep source ownership, and each Undo restores the exact earlier source.
        % Failure mode: a step loses original property ownership, deletes a moved child with its old parent, or shares clipboard data.
        function moveThenCutRestoresEachSourceState(testCase)
            % moveThenCutRestoresEachSourceState Preserve old property ownership after grid conversion.
            [document, registry, left, right, leaf] = SubtreeWorkflowTest.fixture();
            original = document.OriginalText;
            grid = document.insertComponent("uigridlayout", right.Id);
            document.reparentSubtree(leaf.Id, grid.Id);
            moved = document.GeneratedText;
            clipboard = yamada.model.ComponentClipboard();
            clipboard.cut(document, leaf.Id);
            reopened = yamada.source.AppSourceParser.parseText(document.GeneratedText);
            testCase.verifyEmpty(reopened.getComponentByName(leaf.Name));
            document.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), moved);
            document.undo();
            document.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), original);
            testCase.verifyEqual(leaf.ParentId, left.Id);
        end

        % Guarantee: on an older release, a copied container holding a newer component pastes with the newer source intact, the newer component's ContextMenu reference is checked with its own release, its available children stay editable with the running catalog, and Save and reopen keep both.
        % Failure mode: the paste evaluates available components with the newer catalog, rejects the mixed subtree, or loses or changes the newer component's source.
        function mixedReleaseCopyEditsWithRunningCatalog(testCase)
            % mixedReleaseCopyEditsWithRunningCatalog Copy, paste, edit, save, and reopen a mixed-release container.

            % Write the app with a newer catalog, then open it as R2023a, which has no Color Picker.
            useCatalogRelease(testCase, "R2026b");
            original = yamada.model.NewAppFactory.createEmpty("MixedReleaseApp");
            panel = original.insertComponent("uipanel", original.RootComponentId);
            newer = original.insertComponent("uicolorpicker", panel.Id);
            original.insertComponent("uibutton", panel.Id);
            % A context menu cannot be inserted, so the source declares and creates it beside the picker.
            definition = yamada.model.ComponentRegistry.current().get("uicontextmenu");
            root = original.getComponent(original.RootComponentId);
            source = original.CurrentText;
            declaration = regexp(source, "\n([ \t]*)" + newer.Name + " [^\n]*\n", "tokens", "once");
            testCase.assertNotEmpty(declaration);
            source = regexprep(source, "(\n[ \t]*" + newer.Name + " [^\n]*\n)", ...
                "$1" + declaration{1} + "Menu " + definition.DeclaredType + newline, "once");
            creation = regexp(source, "app\." + newer.Name + " = uicolorpicker\([^\n]*\n", "match", "once");
            testCase.assertNotEmpty(creation);
            reference = "app." + newer.Name + ".ContextMenu = app.Menu;";
            source = replace(source, creation, creation + "            app.Menu = uicontextmenu(app." + root.Name + ");" + ...
                newline + "            " + reference + newline);
            registry = useCatalogRelease(testCase, "R2023a");
            testCase.assertFalse(registry.contains("uicolorpicker"), "R2023a must lack the newer component.");
            document = yamada.source.AppSourceParser.parseText(source);
            testCase.assertNotEmpty(document.getComponentByName("Menu"), "The context menu fixture was not parsed.");
            panel = document.getComponentByName(panel.Name);

            % Copy the container and paste it beside the original.
            clipboard = yamada.model.ComponentClipboard();
            clipboard.copy(document, panel.Id);
            pasted = clipboard.paste(document, document.RootComponentId);
            children = arrayfun(@(id) document.getComponent(id), pasted.Children);
            picker = children(string({children.Factory}) == "uicolorpicker");
            button = children(string({children.Factory}) == "uibutton");
            testCase.verifyTrue(picker.isReleaseUnavailable());

            % Edit the available child with the running catalog, then save and reopen.
            document.setProperty(button.Id, struct("Path", "Text", "Value", {"Apply"}));
            reopened = yamada.source.AppSourceParser.parseText(document.GeneratedText);
            testCase.verifyEqual(reopened.getComponentByName(button.Name).getProperty("Text").LiteralValue, "Apply");
            reopenedPicker = reopened.getComponentByName(picker.Name);
            testCase.verifyTrue(reopenedPicker.isReleaseUnavailable());
            testCase.verifyEqual(reopenedPicker.ParentId, reopened.getComponentByName(pasted.Name).Id);
            testCase.verifyEqual(numel(regexp(document.GeneratedText, "uicolorpicker\(", "match")), 2);
            testCase.verifySubstring(document.GeneratedText, "app." + picker.Name + ".ContextMenu = app.Menu;");
        end

        function detachedChildSurvivesDeletionOfOriginalParent(testCase)
            % detachedChildSurvivesDeletionOfOriginalParent Ignore only the rewritten constructor parent reference.
            [document, registry, left, right, leaf] = SubtreeWorkflowTest.fixture();
            document.reparentSubtree(leaf.Id, right.Id);
            moved = document.GeneratedText;
            document.removeSubtree(left.Id);
            reopened = yamada.source.AppSourceParser.parseText(document.GeneratedText);
            testCase.verifyEmpty(reopened.getComponentByName(left.Name));
            testCase.verifyEqual(reopened.getComponentByName(leaf.Name).ParentId, reopened.getComponentByName(right.Name).Id);
            document.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), moved);
            document.redo();
            testCase.verifyEmpty(document.getComponent(left.Id));
        end

        function copiedTreeCanMoveThenCutAndUndoAllSteps(testCase)
            % copiedTreeCanMoveThenCutAndUndoAllSteps Keep independent clipboard data and one history step per edit.
            [document, registry, left, right] = SubtreeWorkflowTest.fixture();
            original = document.OriginalText;
            clipboard = yamada.model.ComponentClipboard();
            clipboard.copy(document, left.Id);
            pasted = clipboard.paste(document, document.RootComponentId);
            document.reparentSubtree(pasted.Id, right.Id);
            moved = document.GeneratedText;
            clipboard.cut(document, pasted.Id);
            document.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), moved);
            document.undo();
            document.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), original);
            testCase.verifyTrue(clipboard.hasContents());
        end

        % Guarantee: generated source creates each parent before initializing its relocated or pasted children.
        % Failure mode: a child is initialized before its new parent exists, so the saved app fails or reparses with the wrong parent.
        function parsedChildCanMoveUnderGeneratedParent(testCase)
            % parsedChildCanMoveUnderGeneratedParent Generate the new parent before relocated parsed initialization.
            [document, registry, ~, right, leaf] = SubtreeWorkflowTest.fixture();
            generated = document.insertComponent("uipanel", right.Id);
            document.reparentSubtree(leaf.Id, generated.Id);
            reopened = yamada.source.AppSourceParser.parseText(document.GeneratedText);
            testCase.verifyNotEmpty(reopened.getComponentByName(generated.Name));
            testCase.verifyNotEmpty(reopened.getComponentByName(leaf.Name));
            testCase.verifyEqual(reopened.getComponentByName(leaf.Name).ParentId, reopened.getComponentByName(generated.Name).Id);
        end

        function pasteUnderMovedParsedParentKeepsGenerationOrder(testCase)
            % pasteUnderMovedParsedParentKeepsGenerationOrder Insert generated descendants after their relocated parent.
            [document, registry, left, right, leaf] = SubtreeWorkflowTest.fixture();
            clipboard = yamada.model.ComponentClipboard();
            clipboard.copy(document, leaf.Id);
            document.reparentSubtree(left.Id, right.Id);
            pasted = clipboard.paste(document, left.Id);
            reopened = yamada.source.AppSourceParser.parseText(document.GeneratedText);
            testCase.verifyNotEmpty(reopened.getComponentByName(pasted.Name));
            testCase.verifyEqual(reopened.getComponentByName(pasted.Name).ParentId, reopened.getComponentByName(left.Name).Id);
            testCase.verifyEqual(numel(reopened.Components), numel(document.Components));
        end

   end

    methods (Static, Access = private)
        function [document, registry, left, right, leaf] = fixture()
            % fixture Parse a trusted generated source without constructing its application.
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                registry (1, 1) yamada.model.ComponentRegistry
                left (1, 1) yamada.model.ComponentRecord
                right (1, 1) yamada.model.ComponentRecord
                leaf (1, 1) yamada.model.ComponentRecord
            end
            registry = yamada.model.ComponentRegistry.current();
            original = yamada.model.NewAppFactory.createEmpty("WorkflowApp");
            left = original.insertComponent("uipanel", original.RootComponentId);
            leaf = original.insertComponent("uilabel", left.Id);
            right = original.insertComponent("uipanel", original.RootComponentId);
            source = yamada.source.NewAppGenerator().generate(original);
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
