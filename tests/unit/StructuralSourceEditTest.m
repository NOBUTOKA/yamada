classdef (TestTags = {'fast', 'model', 'generation'}) StructuralSourceEditTest < matlab.unittest.TestCase
    % StructuralSourceEditTest Verify source ownership across component insertion and naming history.
    %   Public edits must preserve literal values, unrelated source, occurrence
    %   identities and subsequent edits after Undo, Redo and Save As.

    properties (TestParameter)
        Operation = {"insert", "delete", "callbackAdd", "callbackDelete", "reparent"}
    end

    methods (Test)
        % Guarantee: after structural commands, Save, and replay, every binding equals an independent source load.
        % Failure mode: a moved or pasted block keeps stale positions, so later edits patch the wrong text.
        function editsSubtreeWithUnavailableChild(testCase)
            % editsSubtreeWithUnavailableChild Keep a newer child through structural and clipboard edits.

            % Keep both the move and the child settings in one owned initializer.
            registry = useCatalogRelease(testCase, "R2023a");
            source = join(["classdef ReleaseExample < handle", "properties", ...
                "Figure matlab.ui.Figure", "Origin matlab.ui.container.Panel", ...
                "Destination matlab.ui.container.Panel", "Moved matlab.ui.container.Panel", ...
                "Grid matlab.ui.container.GridLayout", ...
                "Picker matlab.ui.control.ColorPicker", "end", "methods", ...
                "function createComponents(app)", "app.Figure = uifigure();", ...
                "app.Origin = uipanel(app.Figure);", "app.Destination = uipanel(app.Figure);", ...
                "app.Grid = uigridlayout(app.Destination, [2 2]);", ...
                "app.Moved = uipanel(app.Origin);", "app.Moved.Position = [10 10 80 40];", ...
                "app.Picker = uicolorpicker(app.Moved);", "app.Picker.Position = [5 10 45 25];", ...
                "app.Picker.Value = [0.1 0.2 0.3];", ...
                "end", "function app = ReleaseExample", "createComponents(app);", "end", "end", "end"], newline);
            document = yamada.source.AppSourceParser.parseText(source);
            moved = document.getComponentByName("Moved");
            destination = document.getComponentByName("Destination");
            document.reparentSubtree(moved.Id, destination.Id);
            testCase.verifyEqual(moved.ParentId, destination.Id);
            picker = document.getComponentByName("Picker");
            testCase.verifyTrue(picker.isReleaseUnavailable());
            testCase.verifyEqual(picker.ParentId, moved.Id);
            testCase.verifySubstring(document.CurrentText, "app.Picker = uicolorpicker(app.Moved);");
            testCase.verifySubstring(document.CurrentText, "app.Picker.Value = [0.1 0.2 0.3];");
            relocated = document.CurrentText;
            document.undo();
            testCase.verifyEqual(document.CurrentText, source);
            warning = document.Diagnostics(string({document.Diagnostics.Code}) == "source-release-component");
            testCase.assertNumElements(warning, 1);
            testCase.verifyEqual(warning.SourceSpan, document.getComponentByName("Picker").SourceSpans.Creation);
            document.redo();
            testCase.verifyEqual(document.CurrentText, relocated);
            warning = document.Diagnostics(string({document.Diagnostics.Code}) == "source-release-component");
            testCase.assertNumElements(warning, 1);
            testCase.verifyEqual(warning.SourceSpan, document.getComponentByName("Picker").SourceSpans.Creation);

            % The newer component itself can move while its other settings stay protected.
            document.reparentSubtree(picker.Id, destination.Id, [], [], [5 10 45 25]);
            picker = document.getComponentByName("Picker");
            testCase.verifyEqual(picker.ParentId, destination.Id);
            testCase.verifySubstring(document.CurrentText, "app.Picker = uicolorpicker(app.Destination);");
            testCase.verifySubstring(document.CurrentText, "app.Picker.Value = [0.1 0.2 0.3];");
            testCase.verifyEqual(picker.getSettings("Position").LiteralValue, [5 10 45 25]);
            testCase.verifyFalse(picker.getProperty("Position").IsEditable);
            reparented = document.CurrentText;
            document.reparentSubtree(picker.Id, destination.Id, [], [], [15 20 45 25]);
            testCase.verifyEqual(document.CurrentText, replace(reparented, "[5 10 45 25]", "[15 20 45 25]"));
            document.undo();
            testCase.verifyEqual(document.CurrentText, reparented);
            document.undo();
            testCase.verifyEqual(document.CurrentText, relocated);

            % Grid relocation writes only the destination coordinates and keeps the variant.
            grid = document.getComponentByName("Grid");
            document.reparentSubtree(picker.Id, grid.Id, [], [1 2]);
            picker = document.getComponentByName("Picker");
            testCase.verifyEqual(picker.ParentId, grid.Id);
            testCase.verifyEqual(picker.getSettings("Layout.Column").LiteralValue, 2);
            testCase.verifySubstring(document.CurrentText, "app.Picker.Value = [0.1 0.2 0.3];");
            document.reparentSubtree(picker.Id, grid.Id, [], [2 1]);
            testCase.verifyEqual(picker.getSettings("Layout.Row").LiteralValue, 2);
            testCase.verifyEqual(picker.getSettings("Layout.Column").LiteralValue, 1);

            % Copy a complete parent and cut/paste the restored newer child.
            document = yamada.source.AppSourceParser.parseText(source);
            moved = document.getComponentByName("Moved");
            destination = document.getComponentByName("Destination");
            clipboard = yamada.model.ComponentClipboard();
            testCase.verifyTrue(clipboard.availability("Copy", document, moved.Id).Enabled);
            clipboard.copy(document, moved.Id);
            copied = clipboard.paste(document, destination.Id);
            picker = document.getComponentByName("PickerCopy");
            testCase.verifyEqual(picker.ParentId, copied.Id);
            testCase.verifyTrue(picker.isReleaseUnavailable());
            testCase.verifyEqual(picker.getSettings("Value").LiteralValue, [0.1 0.2 0.3]);
            document.undo();
            testCase.verifyEqual(document.CurrentText, source);
            document.redo();
            testCase.verifyTrue(document.getComponentByName("PickerCopy").isReleaseUnavailable());

            % The copied child can be cut and pasted independently without renaming.
            picker = document.getComponentByName("PickerCopy");
            clipboard.cut(document, picker.Id);
            testCase.verifyEmpty(document.getComponentByName("PickerCopy"));
            pasted = clipboard.paste(document, destination.Id, [15 20 45 25]);
            testCase.verifyEqual(pasted.Name, "PickerCopy");
            testCase.verifyEqual(pasted.ParentId, destination.Id);
            testCase.verifyEqual(pasted.getSettings("Value").LiteralValue, [0.1 0.2 0.3]);

            % Cut carries the callback registration even on unsupported runtime components.
            callback = "app.Picker.ValueChangedFcn = @(~,~) disp(1);";
            source = replace(source, "app.Picker.Value = [0.1 0.2 0.3];", ...
                "app.Picker.Value = [0.1 0.2 0.3];" + newline + callback);
            document = yamada.source.AppSourceParser.parseText(source);
            picker = document.getComponentByName("Picker");
            destination = document.getComponentByName("Destination");
            clipboard.copy(document, picker.Id);
            testCase.verifyEqual(document.CurrentText, source);
            clipboard.cut(document, picker.Id);
            testCase.verifyEmpty(document.getComponentByName("Picker"));
            testCase.verifyFalse(contains(document.CurrentText, callback));
            pasted = clipboard.paste(document, destination.Id);
            testCase.verifyEqual(pasted.getSettings("ValueChangedFcn").SourceExpression, "@(~,~) disp(1)");
            testCase.verifySubstring(document.CurrentText, callback);
        end

        % Guarantee: a component that only its unavailable parent makes read-only cannot leave that parent by a move or a paste.
        % Failure mode: the source becomes available there while the document still reports the component unavailable and read-only.
        function childOfUnavailableParentCannotLeaveIt(testCase)
            % childOfUnavailableParentCannotLeaveIt Refuse edits that would change what the component is.
            useCatalogRelease(testCase, "R2023a");
            source = join(["classdef ReleaseExample < handle", "properties", "Figure", "Picker", "Inner", "end", ...
                "methods", "function app = ReleaseExample", "app.Figure = uifigure();", ...
                "app.Picker = uicolorpicker(app.Figure);", "app.Inner = uilabel(app.Picker);", ...
                "app.Inner.Position = [1 2 30 20];", "end", "end", "end"], newline);
            document = yamada.source.AppSourceParser.parseText(source);
            inner = document.getComponentByName("Inner");
            testCase.assertTrue(inner.isReleaseUnavailable());
            snapshot = document.copySubtree(inner.Id);
            testCase.verifyError(@() document.reparentSubtree(inner.Id, document.RootComponentId), ...
                "yamada:DocumentModel:UnsafeSubtreeEdit");
            testCase.verifyError(@() document.pasteSubtree(snapshot, document.RootComponentId), ...
                "yamada:SubtreePlacementPlanner:ParentUnavailable");
            testCase.verifyEqual(document.CurrentText, source);
        end

        function editorCommandsRetainBindingsAcrossSaveAndHistory(testCase, Operation)
            % editorCommandsRetainBindingsAcrossSaveAndHistory Compare every structural command with independent source loading.
            [document, registry] = fixture();
            source = replace(document.CurrentText, "uibutton(app.UIFigure, ""push"")", ...
                "uibutton(app.UIFigure, ""push"", FontSize=13)");
            document = yamada.source.AppSourceParser.parseText(source);
            button = document.getComponentByName("BottomRightButton");
            if Operation == "callbackDelete", document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(document, button.Id, "ButtonPushedFcn")); end
            switch Operation
                case "insert", document.insertComponent("uilabel", document.RootComponentId);
                case "delete", document.removeSubtree(button.Id);
                case "callbackAdd", document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(document, button.Id, "ButtonPushedFcn"));
                case "callbackDelete", document.applyCallbackAction(button.Id, "ButtonPushedFcn", "Disconnect");
                case "reparent", document.reparentSubtree(button.Id, document.getComponentByName("CenterPanel").Id);
            end
            verifyBindings(testCase, document, registry);
            document.ClassName = "SavedCommandHistory";
            source = yamada.source.AppClassIdentityRewriter.rewrite(document.CurrentText, document.ClassName);
            checkpoint = yamada.model.SavedSourceCheckpoint(document, source, document.ClassName + ".m");
            document.confirmSavedSource(checkpoint); saved = document.CurrentText;
            document.undo(); verifyBindings(testCase, document, registry);
            document.redo(); verifyBindings(testCase, document, registry);
            testCase.verifyEqual(document.CurrentText, saved);
        end

        function parentHistoryKeepsCurrentPositionsAcrossRepeatedReplay(testCase)
            % parentHistoryKeepsCurrentPositionsAcrossRepeatedReplay Rebind placement settings after a source block moves later.
            [document, registry] = fixture();
            root = document.getComponentByName("TopLeftLabel");
            original = document.CurrentText;
            document.reparentSubtree(root.Id, document.getComponentByName("CenterPanel").Id);
            moved = document.CurrentText;
            for iteration = 1:2
                document.undo(); testCase.verifyEqual(document.CurrentText, original);
                verifyBindings(testCase, document, registry);
                document.redo(); testCase.verifyEqual(document.CurrentText, moved);
                verifyBindings(testCase, document, registry);
            end
        end

        function deletionRefreshesExecutionEffectFlags(testCase)
            % deletionRefreshesExecutionEffectFlags Remove a source-only setter without leaving stale document restrictions.
            % Guarantee: deleting a source-only setter clears its document restrictions.
            % Failure mode: stale effect flags keep blocking edits after the cause is removed.
            [document, registry] = fixture();
            source = replace(document.CurrentText, "app.TopLeftLabel.Text = ""Top left"";", ...
                "app.TopLeftLabel.Text = ""Top left"";" + newline + "app.TopLeftLabel.UnrecognizedSetting = 1;");
            document = yamada.source.AppSourceParser.parseText(source);
            testCase.verifyTrue(document.Metadata.HasUnrecognizedSetter);
            label = document.getComponentByName("TopLeftLabel");
            document.removeSubtree(label.Id);
            testCase.verifyFalse(document.Metadata.HasUnrecognizedSetter);
            document.undo(); testCase.verifyTrue(document.Metadata.HasUnrecognizedSetter);
            document.redo(); testCase.verifyFalse(document.Metadata.HasUnrecognizedSetter);
        end

        function pastedSubtreeAndDistinctEditsRetainSourceBindings(testCase)
            % pastedSubtreeAndDistinctEditsRetainSourceBindings Compare nested copies and their later edits with independent parsing.
            % Guarantee and failure mode: shared with editsSubtreeWithUnavailableChild.
            [document, registry] = fixture();
            parent = document.getComponentByName("CenterPanel");
            before = document.CurrentText;
            pasted = document.pasteSubtree(document.copySubtree(parent.Id), document.RootComponentId);
            copied = document.getComponentByName("CenterLabelCopy");
            ids = [copied.Settings.Id]; afterPaste = document.CurrentText;
            verifyBindings(testCase, document, registry);
            document.renameComponent(pasted.Id, "LongerPanelName");
            verifyBindings(testCase, document, registry);
            document.setProperty(copied.Id, struct("Path", "Tooltip", "Value", {"A different, longer property"}));
            document.setProperty(copied.Id, struct("Path", "FontSize", "Value", {23}));
            verifyBindings(testCase, document, registry);
            testCase.verifyTrue(all(ismember(ids, [copied.Settings.Id])));
            for index = 1:3, document.undo(); verifyBindings(testCase, document, registry); end
            testCase.verifyEqual(document.CurrentText, afterPaste);
            document.undo(); testCase.verifyEqual(document.CurrentText, before);
            verifyBindings(testCase, document, registry);
            document.redo(); testCase.verifyEqual(document.getComponent(pasted.Id), pasted);
            testCase.verifyEqual([document.getComponentByName("CenterLabelCopy").Settings.Id], ids);
            verifyBindings(testCase, document, registry);
            for index = 1:3, document.redo(); verifyBindings(testCase, document, registry); end
        end

        % Guarantee: an inserted or pasted declaration stays inside a properties block, or the edit is refused unchanged.
        % Failure mode: the declaration follows the line that also ends the block, so the edited file is no longer valid MATLAB.
        function declarationsStayInsideTheirPropertiesBlock(testCase)
            % declarationsStayInsideTheirPropertiesBlock Insert into blocks whose end shares a line with a declaration.
            figureLine = "F matlab.ui.Figure"; panelLine = "P matlab.ui.container.Panel";

            % Insert and Paste refuse a source whose only block is one line.
            document = yamada.source.AppSourceParser.parseText( ...
                declarationSource("properties (Access = private), " + figureLine + ", " + panelLine + ", end"));
            before = EditAssertions.capture(document);
            testCase.verifyError(@() document.insertComponent("uibutton", document.RootComponentId, {'push'}), ...
                "yamada:DocumentModel:UnsafeSubtreeEdit");
            copied = document.copySubtree(document.getComponentByName("P").Id);
            testCase.verifyError(@() document.pasteSubtree(copied, document.RootComponentId), ...
                "yamada:DocumentModel:UnsafeSubtreeEdit");
            EditAssertions.verifyUnchanged(testCase, document, before);

            % An earlier declaration still offers a place when the line of the last one holds the end of
            % the block or the start of a statement that continues, also when it stands in another block.
            accepted = {["properties", figureLine, panelLine + "; end"], ...
                ["properties", figureLine, panelLine + ", Count (1, 1) ...", "double = 1", "end"], ...
                ["properties", figureLine, "end", "properties, " + panelLine + ", end"]};
            for lines = accepted
                document = yamada.source.AppSourceParser.parseText(declarationSource(lines{1}));
                before = EditAssertions.capture(document);
                document.insertComponent("uibutton", document.RootComponentId, {'push'});
                testCase.verifyNotEmpty(regexp(document.CurrentText, ...
                    figureLine + "\n\s*\w+ matlab\.ui\.control\.Button\n", "once"));
                EditAssertions.verifySource(testCase, document);
                EditAssertions.verifyReplay(testCase, document, before, EditAssertions.capture(document));
            end
        end

        % Guarantee: a value edit at the end of a statement without a terminator keeps every later position, so
        %   the next added setting follows the whole new value, with LF and CRLF line endings alike.
        % Failure mode: a one-character value grows and the statement's insertion position stays at its first
        %   character, so the next setting splits the value and Save, Undo, and Redo replay the broken text.
        function unterminatedValueEditKeepsLaterInsertions(testCase)
            % unterminatedValueEditKeepsLaterInsertions Lengthen a final one-digit value, add a setting, then save and replay.
            [document, registry] = fixture();
            crlf = string(sprintf("\r\n"));
            text = "app.TopLeftLabel.Text = ""Top left"";";
            for ending = [crlf, string(newline)]
                source = replace(replace(document.CurrentText, crlf, newline), newline, ending);
                source = replace(source, text, text + ending + "            app.TopLeftLabel.FontSize = 9");
                edited = yamada.source.AppSourceParser.parseText(source);
                label = edited.getComponentByName("TopLeftLabel");
                edited.setProperty(label.Id, struct("Path", "FontSize", "Value", 14));
                edited.setProperty(label.Id, struct("Path", "Tooltip", "Value", "Hi"));
                verifyBindings(testCase, edited, registry);
                reference = yamada.source.AppSourceParser.parseText(edited.CurrentText).getComponentByName("TopLeftLabel");
                testCase.verifyEqual(reference.getProperty("FontSize").LiteralValue, 14);
                testCase.verifyEqual(reference.getProperty("Tooltip").LiteralValue, "Hi");

                % Save under a new class name, then replay both edits backwards and forwards.
                savedClass = "SavedUnterminatedValue";
                saved = yamada.source.AppClassIdentityRewriter.rewrite(edited.CurrentText, savedClass);
                edited.confirmSavedSource(yamada.model.SavedSourceCheckpoint(edited, saved, savedClass + ".m"));
                testCase.verifyEqual(edited.ClassName, savedClass);
                final = edited.CurrentText;
                edited.undo(); verifyBindings(testCase, edited, registry);
                edited.undo(); verifyBindings(testCase, edited, registry);
                testCase.verifyEqual(edited.CurrentText, yamada.source.AppClassIdentityRewriter.rewrite(source, savedClass));
                testCase.verifyEqual(label.getProperty("FontSize").LiteralValue, 9);
                testCase.verifyEmpty(label.getProperty("Tooltip"));
                edited.redo(); edited.redo(); verifyBindings(testCase, edited, registry);
                testCase.verifyEqual(edited.CurrentText, final);
            end
        end

        % Guarantee: name reservations and class identity follow history, without altering literals.
        % Failure mode: Undo frees a name still used in source, or Save As changes restored values.
        function renameReservationsFollowHistoryAndKeepLiteralText(testCase)
            % renameReservationsFollowHistoryAndKeepLiteralText Reserve user members and pasted slots while leaving strings untouched.
            [document, registry] = fixture();
            source = replace(document.CurrentText, "    properties (Access = public)", ...
                "    properties (Access = public)" + newline + "        UserData double");
            document = yamada.source.AppSourceParser.parseText(source);
            owner = document.getComponentByName("TopLeftLabel");
            document.setProperty(owner.Id, struct("Path", "Tooltip", "Value", {"app.TopLeftLabel and UserData"}));
            before = document.CurrentText; history = document.HistoryIndex;
            testCase.verifyError(@() document.renameComponent(owner.Id, "UserData"), ...
                "yamada:DocumentModel:ComponentNameCollision");
            testCase.verifyEqual(document.CurrentText, before); testCase.verifyEqual(document.HistoryIndex, history);
            document.renameComponent(owner.Id, "LongerLabel");
            testCase.verifyEqual(owner.getProperty("Tooltip").LiteralValue, "app.TopLeftLabel and UserData");
            pasted = document.pasteSubtree(document.copySubtree(owner.Id), document.RootComponentId);
            testCase.verifyError(@() document.renameComponent(owner.Id, pasted.Name), ...
                "yamada:DocumentModel:ComponentNameCollision");
            verifyBindings(testCase, document, registry);
            document.undo(); document.undo(); verifyBindings(testCase, document, registry);
            document.redo(); document.redo(); verifyBindings(testCase, document, registry);
        end

        function savedClassIdentityPreservesPasteAndRenameHistory(testCase)
            % savedClassIdentityPreservesPasteAndRenameHistory Rebase primary patches without changing restored values or component handles.
            [document, registry] = fixture();
            owner = document.getComponentByName("BottomRightButton");
            document.applyCallbackAction(owner.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(document, owner.Id, "ButtonPushedFcn"));
            document.renameComponent(owner.Id, "ANameLongEnoughToMovePositions");
            pasted = document.pasteSubtree(document.copySubtree(owner.Id), document.RootComponentId);
            document.ClassName = "SavedWithADifferentClassName";
            source = yamada.source.RoundTripGenerator().generate(document);
            source = yamada.source.AppClassIdentityRewriter.rewrite(source, document.ClassName);
            checkpoint = yamada.model.SavedSourceCheckpoint(document, source, document.ClassName + ".m");
            document.confirmSavedSource(checkpoint);
            saved = document.CurrentText; verifyBindings(testCase, document, registry);
            document.undo(); verifyBindings(testCase, document, registry);
            document.undo(); verifyBindings(testCase, document, registry);
            document.redo(); verifyBindings(testCase, document, registry);
            document.redo(); verifyBindings(testCase, document, registry);
            testCase.verifyEqual(document.CurrentText, saved);
            testCase.verifyEqual(document.getComponent(pasted.Id), pasted);
        end

        % Guarantee: Save As under a class name of another length rebases the records a deletion restores, so its Undo and Redo return the axes and its implicit call with their identities.
        % Failure mode: the restored records keep positions of the source before Save As, and Undo of the deletion rejects the implicit xticks call or gives its settings new identities.
        function savedClassIdentityRebasesDeletedRecords(testCase)
            % savedClassIdentityRebasesDeletedRecords Delete axes with an implicit call, save under a longer name, then replay.
            source = strjoin(["classdef PlotApp < handle", "properties", "UIFigure", "Plot", "end", ...
                "methods", "function app = PlotApp", "app.UIFigure = uifigure('Visible','off');", ...
                "app.Plot = uiaxes(app.UIFigure);", "xticks([1 2]);", "end", "end", "end"], string(newline));
            document = yamada.source.AppSourceParser.parseText(source);
            registry = yamada.model.ComponentRegistry.current();
            opened = EditAssertions.capture(document);
            document.removeSubtree(document.getComponentByName("Plot").Id);
            deleted = EditAssertions.capture(document);
            name = "PlotAppSavedUnderALongerName";
            renamed = yamada.source.AppClassIdentityRewriter.rewrite(document.CurrentText, name);
            document.confirmSavedSource(yamada.model.SavedSourceCheckpoint(document, renamed, name + ".m"));
            document.undo(); verifyBindings(testCase, document, registry);
            testCase.verifyEqual(EditAssertions.capture(document).SettingIds, opened.SettingIds);
            document.redo(); verifyBindings(testCase, document, registry);
            testCase.verifyEqual(EditAssertions.capture(document).ComponentIds, deleted.ComponentIds);
            document.undo(); verifyBindings(testCase, document, registry);
            testCase.verifyEqual(EditAssertions.capture(document).SettingIds, opened.SettingIds);
        end

        % Guarantee: Save As of an app that builds its components in the constructor keeps every edit that inserts, rewrites, extends, or removes a setting replayable with the same settings.
        % Failure mode: history keeps the statement positions or the constructor name from before Save As, and Undo or Redo of the edit is rejected.
        function savedClassIdentityRebasesEditedSettings(testCase)
            % savedClassIdentityRebasesEditedSettings Edit properties, a grid, and axes calls, save under a longer name halfway, then replay.
            source = strjoin(["classdef PlotApp < handle", "properties", "UIFigure", "Grid", "First", "Second", "Plot", "end", ...
                "methods", "function app = PlotApp", "app.UIFigure = uifigure('Visible','off');", ...
                "app.Grid = uigridlayout(app.UIFigure);", "app.First = uibutton(app.Grid);", "app.Second = uibutton(app.Grid);", ...
                "app.Plot = uiaxes(app.Grid);", "title(app.Plot, 'Plot', 'Sub', Color=[1 0 0]);", "axis(app.Plot, 'equal');", ...
                "end", "end", "end"], string(newline));
            document = yamada.source.AppSourceParser.parseText(source);
            registry = yamada.model.ComponentRegistry.current();
            id = @(name) document.getComponentByName(name).Id;
            settingIds = @() arrayfun(@(component) {[component.Settings.Id]}, document.Components);

            % Each step records one history entry of a different source transition.
            steps = {@() document.setProperty(id("First"), struct("Path", "Text", "Value", {"Added"})), ...
                @() document.applyGridLayoutEdit(id("Grid"), struct("ComponentId", {id("First"), id("Second")}, ...
                    "Path", "Layout.Row", "Value", {2, 1})), ...
                @() document.editAxesInspector(id("Plot"), "XAxis.TickLabelFormat", "%.2f", "set"), ...
                @() document.editAxesInspector(id("Plot"), "AxisStyle", "square", "set"), ...
                @() document.editAxesInspector(id("Plot"), "Title.FontSize", 14, "set"), ...
                @() document.editAxesInspector(id("Plot"), "Subtitle.Color", [], "override"), ...
                @() document.editAxesInspector(id("Plot"), "Subtitle.Color", [], "share")};
            identities = {settingIds()};
            for step = 1:numel(steps)
                steps{step}();
                testCase.assertEqual(document.HistoryIndex, step);
                identities{step + 1} = settingIds();
            end

            % Save with both an Undo and a Redo branch, so each branch is rebased.
            for step = 1:4, document.undo(); end
            name = "PlotAppSavedUnderALongerName";
            renamed = yamada.source.AppClassIdentityRewriter.rewrite(document.CurrentText, name);
            document.confirmSavedSource(yamada.model.SavedSourceCheckpoint(document, renamed, name + ".m"));
            while document.canRedo(), document.redo(); end
            testCase.verifyEqual(settingIds(), identities{end});
            verifyBindings(testCase, document, registry);
            while document.canUndo()
                document.undo();
                testCase.verifyEqual(settingIds(), identities{document.HistoryIndex + 1});
            end
            verifyBindings(testCase, document, registry);
            while document.canRedo(), document.redo(); end
            testCase.verifyEqual(settingIds(), identities{end});
        end
    end
end

function [document, registry] = fixture()
% fixture Load a small app containing absolute and Grid-managed components.
arguments (Output)
    document (1, 1) yamada.model.DocumentModel
    registry (1, 1) yamada.model.ComponentRegistry
end
registry = yamada.model.ComponentRegistry.current();
root = fileparts(fileparts(mfilename("fullpath")));
document = yamada.source.AppSourceParser.parseText(string(fileread(fullfile(root, "fixtures", "SmallPreviewFixtureApp.m"))));
end

function source = declarationSource(properties)
% declarationSource Build an app with the given properties lines, a figure F, and a panel P.
arguments (Input)
    properties (1, :) string
end
arguments (Output)
    source (1, 1) string
end
source = join(["classdef Host < handle", properties, "methods", "function app = Host", ...
    "app.F = uifigure('Position', [100 100 400 300]);", "app.P = uipanel(app.F);", "end", "end", "end", ""], newline);
end

function verifyBindings(testCase, document, registry)
% verifyBindings Check public source, values and occurrence ownership against a fresh independent load.
arguments (Input)
    testCase (1, 1) matlab.unittest.TestCase
    document (1, 1) yamada.model.DocumentModel
    registry (1, 1) yamada.model.ComponentRegistry
end
reference = yamada.source.AppSourceParser.parseText(document.CurrentText);
actual = document.sourceAnalysis().Statements; expected = reference.sourceAnalysis().Statements;
testCase.assertNumElements(actual, numel(expected));
for index = 1:numel(actual)
    testCase.verifyEqual(actual(index).Text, expected(index).Text);
    testCase.verifyEqual(actual(index).Span, expected(index).Span);
    testCase.verifyEqual(actual(index).CodeOffsets, expected(index).CodeOffsets);
end
for owner = document.Components
    other = reference.getComponentByName(owner.Name); testCase.assertNotEmpty(other);
    testCase.verifyEqual(owner.SourceSpans, other.SourceSpans);
    testCase.assertNumElements(owner.Settings, numel(other.Settings));
    for index = 1:numel(owner.Settings)
        for field = ["Path", "LiteralValue", "ValueKind", "SourceExpression", "SourceSpan", ...
                "ValueSpan", "NameSpan", "PairSpan", "ScopeSpan", "Sequence", "OwnerMethod", "IsCertain"]
            testCase.verifyEqual(owner.Settings(index).(field), other.Settings(index).(field), owner.Name + "." + field);
        end
    end
    a = document.getEffectivePropertyStates(owner.Id);
    b = reference.getEffectivePropertyStates(other.Id);
    testCase.assertNumElements(a, numel(b));
    for index = 1:numel(a)
        for field = ["IsKnown", "IsEditable", "EffectiveValue", "ExplicitKind", "SourceExpression"]
            testCase.verifyEqual(a(index).Resolution.(field), b(index).Resolution.(field), owner.Name + "." + a(index).Definition.Path);
        end
    end
end
document.validatePropertyCommit();
testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(document.Diagnostics));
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
