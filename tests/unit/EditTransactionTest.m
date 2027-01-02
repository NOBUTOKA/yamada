classdef (TestTags = {'fast', 'model', 'generation'}) EditTransactionTest < matlab.unittest.TestCase
    % EditTransactionTest Verify that every user edit runs as one exclusive transaction.
    %   Each yamada.model.EditKind member has a public operation case, and an
    %   edit that arrives while another edit or a save confirmation of the same
    %   document runs is refused.
    %   A completed edit undone by its snapshot leaves every participant as before.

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
                case "ConfirmSave"
                    document.setProperty(button.Id, struct("Path", "Text", "Value", {"Go"}));
                    history = document.HistoryIndex;
                    document.confirmSavedSource(yamada.model.SavedSourceCheckpoint(document, document.CurrentText, ...
                        fullfile(tempdir, document.ClassName + ".m")));
                    testCase.verifyFalse(document.IsDirty);
                    steps = 0;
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

        % Guarantee: an edit that arrives while a save confirmation of the same document runs is refused, and the confirmation completes with the document published.
        % Failure mode: a listener woken by the reparse of a Save As under a new class name changes the document between the confirmation's checks and its writes.
        function reentrantEditIsRefusedWhileASaveIsConfirmed(testCase)
            % reentrantEditIsRefusedWhileASaveIsConfirmed Reenter from the parse notification of a renaming save confirmation.
            document = EditTransactionTest.fixture();
            button = document.getComponentByName("Button");
            renamed = yamada.source.AppClassIdentityRewriter.rewrite(document.CurrentText, "RenamedKindApp");
            checkpoint = yamada.model.SavedSourceCheckpoint(document, renamed, fullfile(tempdir, "RenamedKindApp.m"));
            identifiers = strings(1, 0);
            listener = addlistener(document.ParseNotice, "Started", @(~, ~) reenter()); %#ok<NASGU>
            document.confirmSavedSource(checkpoint);
            testCase.assertNotEmpty(identifiers);
            testCase.verifyEqual(unique(identifiers), "yamada:EditTransaction:Busy");
            testCase.verifyEqual(document.ClassName, "RenamedKindApp");
            testCase.verifyEqual(button.getProperty("Text").LiteralValue, "Run");
            testCase.verifyFalse(document.IsDirty);
            testCase.verifyTrue(document.hasPublishedModel());
            EditAssertions.verifySource(testCase, document);

            % The released document accepts the next edit.
            clear listener
            document.setProperty(button.Id, struct("Path", "Text", "Value", {"Next"}));
            testCase.verifyEqual(button.getProperty("Text").LiteralValue, "Next");
            EditAssertions.verifySource(testCase, document);

            function reenter()
                % reenter Attempt a property edit and record how it was refused.
                try
                    document.setProperty(button.Id, struct("Path", "Text", "Value", {"Reentered"}));
                    identifiers(end + 1) = "accepted"; %#ok<AGROW>
                catch exception
                    identifiers(end + 1) = string(exception.identifier); %#ok<AGROW>
                end
            end
        end

        % Guarantee: a snapshot captured before an edit of any kind and restored after it returns the source, components, property values, history with its save point and Redo branch, and clipboard to their state before the edit, and the same edit then succeeds.
        % Failure mode: a field that an edit changes is missing from the snapshot or restored in the wrong order, so a failed edit leaves a changed model, history, save point, or clipboard behind.
        % Admission exception: Reachable failure modes only. No public command can make an edit body fail after it has
        % changed state, so the test calls DocumentSnapshot.capture and restore directly around a completed real edit.
        % It checks what a snapshot holds, not that EditTransaction uses it; failedBodyIsRestoredByTheTransaction checks
        % that. The state this forces is one the product should never reach; the test exists because the architecture
        % guarantees the state before the edit if it ever does. Approved by the maintainer.
        function restoreReturnsEveryParticipantAfterAnEdit(testCase, Kind)
            % restoreReturnsEveryParticipantAfterAnEdit Restore the snapshot after one completed edit of each kind.
            [document, clipboard] = EditTransactionTest.preparedFixture();
            [control, controlClipboard] = EditTransactionTest.preparedFixture();
            button = document.getComponentByName("Button");
            before = EditAssertions.capture(document);

            % Complete the edit between capture and restore, as a body that throws at its end would.
            snapshot = yamada.model.DocumentSnapshot.capture(document, clipboard);
            EditTransactionTest.operate(Kind, document, clipboard);
            snapshot.restore();

            % The model and its original handles read the values before the edit.
            EditAssertions.verifyUnchanged(testCase, document, before);
            EditAssertions.verifySource(testCase, document);
            testCase.verifyEqual(button.getProperty("Text").LiteralValue, "Saved");

            % The Redo branch and the save point behave as in an untouched document.
            document.redo(); control.redo();
            testCase.verifyEqual(document.CurrentText, control.CurrentText);
            document.undo(); control.undo();
            testCase.verifyEqual(document.IsDirty, control.IsDirty, "The save point was not restored.");

            % The clipboard pastes the same contents at the same offset.
            clipboard.paste(document, document.RootComponentId);
            controlClipboard.paste(control, control.RootComponentId);
            testCase.verifyEqual(document.CurrentText, control.CurrentText, "The clipboard was not restored.");
            document.undo(); control.undo();

            % The same edit then succeeds as it does on the untouched document.
            EditTransactionTest.operate(Kind, document, clipboard);
            EditTransactionTest.operate(Kind, control, controlClipboard);
            testCase.verifyEqual(document.CurrentText, control.CurrentText);
            EditAssertions.verifySource(testCase, document);
        end

        % Guarantee: when an edit body fails after changing state, or returns leaving a published document without its matching source, the transaction rethrows the error, restores the document, its records, and the clipboard, and releases both claims; while the body runs, the document refuses another edit and a save confirmation; when the restore also fails, it reports both errors and the document refuses later edits and saving.
        % Failure mode: the transaction captures after the body, skips the restore, leaves a claim, replaces the body's error, accepts an unpublished result, lets a save confirmation rewrite the document mid-edit, or lets a document that could not be restored be edited or saved again.
        % Admission exception: Reachable failure modes only. No public command can make an edit body fail after it has
        % changed state, so the test passes EditTransaction.run a body of its own that changes records through the
        % record setters open to tests and then throws or returns, or deletes a captured record so that the restore fails. A body
        % cannot call a public edit, which the claim refuses, so restoreReturnsEveryParticipantAfterAnEdit checks the
        % snapshot's completeness instead. Approved by the maintainer.
        function failedBodyIsRestoredByTheTransaction(testCase)
            % failedBodyIsRestoredByTheTransaction Fail a body after it changes records, then fail a restore.
            [document, clipboard] = EditTransactionTest.preparedFixture();
            [control, controlClipboard] = EditTransactionTest.preparedFixture();
            button = document.getComponentByName("Button");
            before = EditAssertions.capture(document);

            % The body changes a record and observes both claims and the save confirmation before it throws.
            checkpoint = yamada.model.SavedSourceCheckpoint(document, document.CurrentText, fullfile(tempdir, "KindApp.m"));
            refused = strings(1, 0);
            testCase.verifyError(@() yamada.model.EditTransaction.run(document, clipboard, ...
                yamada.model.EditKind.SetProperties, @changeThenFail), "EditTransactionTest:BodyFailed");
            testCase.verifyEqual(refused, repmat("yamada:EditTransaction:Busy", 1, 3));

            % The records, model, and clipboard read their values before the edit.
            testCase.verifyEqual(button.Name, "Button");
            testCase.verifyEqual(button.getProperty("Text").LiteralValue, "Saved");
            EditAssertions.verifyUnchanged(testCase, document, before);
            EditAssertions.verifySource(testCase, document);
            clipboard.paste(document, document.RootComponentId);
            controlClipboard.paste(control, control.RootComponentId);
            testCase.verifyEqual(document.CurrentText, control.CurrentText, "The clipboard was not restored.");

            % A body that returns after changing a record without publishing its source is refused and restored.
            testCase.assertTrue(document.hasPublishedModel());
            published = EditAssertions.capture(document);
            testCase.verifyError(@() yamada.model.EditTransaction.run(document, clipboard, ...
                yamada.model.EditKind.SetProperties, @changeWithoutPublishing), "yamada:EditTransaction:UnpublishedResult");
            testCase.verifyEqual(button.getProperty("Text").LiteralValue, "Saved");
            testCase.verifyTrue(document.hasPublishedModel());
            EditAssertions.verifyUnchanged(testCase, document, published);

            % A restore that cannot write a deleted record reports both errors and stops the document.
            % The body runs without outputs, as a public edit without a result calls it.
            label = document.getComponentByName("Label").Id;
            failure = MException.empty;
            try
                yamada.model.EditTransaction.run(document, clipboard, yamada.model.EditKind.SetProperties, @deleteThenFail);
            catch failure
            end
            testCase.assertNotEmpty(failure, "A failed restore was not reported.");
            testCase.verifyEqual(string(failure.identifier), "yamada:EditTransaction:RestoreFailed");
            testCase.verifyNumElements(failure.cause, 2);
            causes = cellfun(@(cause) string(cause.identifier), failure.cause);
            testCase.verifyTrue(any(causes == "EditTransactionTest:BodyFailed"), "The body's error was lost.");
            testCase.verifyNotEmpty(document.RestoreFailure);
            testCase.verifyError(@() document.setProperty(label, struct("Path", "Text", "Value", {"X"})), ...
                "yamada:EditTransaction:Unrecoverable");
            testCase.verifyError(@() yamada.model.SavedSourceCheckpoint(document, document.CurrentText, ...
                fullfile(tempdir, "KindApp.m")), "yamada:EditTransaction:Unrecoverable");
            testCase.verifyError(@() document.confirmSavedSource(checkpoint), "yamada:EditTransaction:Unrecoverable");

            function changeThenFail()
                % changeThenFail Change a record, try to reenter both participants, and throw.
                %   The clipboard is tried with the untouched document, so only its own claim can refuse it.
                button.Name = "Broken";
                button.setProperty("Text", "Broken");
                controlButton = control.getComponentByName("Button").Id;
                for attempt = {@() document.undo(), @() clipboard.copy(control, controlButton), @() document.confirmSavedSource(checkpoint)}
                    try
                        attempt{1}();
                    catch exception
                        refused(end + 1) = string(exception.identifier); %#ok<AGROW>
                    end
                end
                error("EditTransactionTest:BodyFailed", "The test body failed after changing state.");
            end

            function changeWithoutPublishing()
                % changeWithoutPublishing Change a record value and return without publishing source.
                button.setProperty("Text", "Unpublished");
            end

            function deleteThenFail()
                % deleteThenFail Delete a captured record so that its restore throws, then throw.
                delete(document.getComponentByName("Panel"));
                error("EditTransactionTest:BodyFailed", "The test body failed after deleting a record.");
            end
        end
    end

    methods (Static, Access = private)
        function [document, clipboard] = preparedFixture()
            % preparedFixture Parse the fixture and give it a pasted copy, a save point, and a Redo branch above it.
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                clipboard (1, 1) yamada.model.ComponentClipboard
            end
            [document, clipboard] = EditTransactionTest.fixture();
            button = document.getComponentByName("Button");
            clipboard.copy(document, button.Id);
            clipboard.paste(document, document.RootComponentId);
            document.setProperty(button.Id, struct("Path", "Text", "Value", {"Saved"}));
            document.markSaved();
            document.setProperty(button.Id, struct("Path", "Text", "Value", {"Branch"}));
            document.undo();
        end

        function operate(kind, document, clipboard)
            % operate Run the public operation of one edit kind on a prepared fixture.
            arguments (Input)
                kind (1, 1) string
                document (1, 1) yamada.model.DocumentModel
                clipboard (1, 1) yamada.model.ComponentClipboard
            end
            button = document.getComponentByName("Button").Id;
            panel = document.getComponentByName("Panel").Id;
            grid = document.getComponentByName("Grid").Id;
            switch kind
                case "SetProperties"
                    document.setProperty(button, struct("Path", {"Text", "FontSize"}, "Value", {"Go", 20}));
                case "EditAxes"
                    document.editAxesInspector(document.getComponentByName("UIAxes").Id, "XAxis.TickLabelFormat", "%.2f", "set");
                case "InsertComponent"
                    document.insertComponent("uibutton", document.RootComponentId);
                case "DeleteComponent"
                    document.removeSubtree(panel);
                case "RenameComponent"
                    document.renameComponent(button, "GoButton");
                case "Copy"
                    clipboard.copy(document, panel);
                case "Cut"
                    clipboard.cut(document, panel);
                case "Paste"
                    clipboard.paste(document, document.RootComponentId);
                case "Reparent"
                    document.reparentSubtree(button, panel);
                case "EditGrid"
                    document.applyGridLayoutEdit(grid, struct("ComponentId", {grid, document.getComponentByName("Label").Id}, ...
                        "Path", {"RowHeight", "Layout.Row"}, "Value", {{50, 60}, 2}));
                case "EditCallback"
                    document.applyCallbackAction(button, "ButtonPushedFcn", "New", "ButtonPushed");
                case "Undo"
                    document.undo();
                case "Redo"
                    document.redo();
                case "ConfirmSave"
                    document.confirmSavedSource(yamada.model.SavedSourceCheckpoint(document, document.CurrentText, ...
                        fullfile(tempdir, document.ClassName + ".m")));
                otherwise
                    error("EditTransactionTest:NoOperation", "EditKind ""%s"" has no operation case.", kind);
            end
        end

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
