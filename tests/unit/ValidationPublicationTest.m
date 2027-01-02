classdef (TestTags = {'fast', 'model', 'parser', 'generation'}) ValidationPublicationTest < matlab.unittest.TestCase
    % ValidationPublicationTest Preserve current semantic values and live identities across source publication and history.
    %   Independent parsing checks observable values and diagnostic locations;
    %   no parser, cache or validation-call strategy is prescribed by these tests.
    methods (Test)
        % Guarantee: after any source publication, history step, save, or external change, semantic states bind to the current records as a fresh parse would.
        % Failure mode: a published state keeps a pointer to a replaced setting, so later edits modify the wrong span or show outdated values.
        function structuralAndCallbackEditsRetainIndependentBindings(testCase)
            % structuralAndCallbackEditsRetainIndependentBindings Follow each source transition with a distinct ordinary setting edit.
            registry = yamada.model.ComponentRegistry.current();
            for operation = ["insert", "rename", "callback-add", "callback-delete", "grid", "reparent", "delete", "paste", "position"]
                document = fixture(registry); label = document.getComponentByName("TopLeftLabel");
                grid = document.getComponentByName("CenterGrid"); child = document.getComponentByName("CenterLabel");
                button = document.getComponentByName("BottomRightButton");
                switch operation
                    case "insert", document.insertComponent("uilabel", document.RootComponentId);
                    case "rename", document.renameComponent(label.Id, "RenamedLabel");
                    case "callback-add", document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(document, button.Id, "ButtonPushedFcn"));
                    case "callback-delete"
                        document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(document, button.Id, "ButtonPushedFcn"));
                        document.applyCallbackAction(button.Id, "ButtonPushedFcn", "Disconnect");
                    case "grid"
                        document.applyGridLayoutEdit(grid.Id, [struct("ComponentId", grid.Id, "Path", "RowHeight", "Value", {{20,30}}), ...
                            struct("ComponentId", child.Id, "Path", "Layout.Row", "Value", 2)]);
                    case "reparent"
                        panel = document.getComponentByName("CenterPanel");
                        document.reparentSubtree(label.Id, panel.Id, [10 205 110 22], [], [5 5 110 22]);
                    case "delete", document.removeSubtree(child.Id);
                    case "paste", document.pasteSubtree(document.copySubtree(label.Id), document.RootComponentId);
                    case "position", document.setProperty(label.Id, struct("Path", "Position", "Value", {[11 202 120 23]}));
                end
                verifyStateBindings(testCase, document, registry);
                document.setProperty(button.Id, struct("Path", "Tooltip", "Value", {"A different setting after " + operation}));
                document.validatePropertyCommit();
                verifyStateBindings(testCase, document, registry);
            end
        end

        function literalAndGridHistoryRetainCurrentSemanticStates(testCase)
            % literalAndGridHistoryRetainCurrentSemanticStates Keep implicit placement and source identities through both history directions.
            registry = yamada.model.ComponentRegistry.current();
            for operation = ["existing", "new", "position", "grid"]
                document = fixture(registry); label = document.getComponentByName("TopLeftLabel");
                before = document.CurrentText;
                switch operation
                    case "existing", document.setProperty(label.Id, struct("Path", "Text", "Value", {"Longer text"}));
                    case "new", document.setProperty(label.Id, struct("Path", "Tooltip", "Value", {"New setting"}));
                    case "position", document.setProperty(label.Id, struct("Path", "Position", "Value", {[12 200 111 24]}));
                    case "grid"
                        grid = document.getComponentByName("CenterGrid"); child = document.getComponentByName("CenterLabel");
                        document.applyGridLayoutEdit(grid.Id, [struct("ComponentId", grid.Id, "Path", "RowHeight", "Value", {{25,35}}), ...
                            struct("ComponentId", child.Id, "Path", "Layout.Row", "Value", 2)]);
                end
                document.validatePropertyCommit(); after = document.CurrentText;
                document.undo(); testCase.verifyEqual(document.CurrentText, before); verifyStateBindings(testCase, document, registry);
                document.redo(); testCase.verifyEqual(document.CurrentText, after); verifyStateBindings(testCase, document, registry);
                button = document.getComponentByName("BottomRightButton");
                document.setProperty(button.Id, struct("Path", "Tooltip", "Value", {"Another property after history"})); document.validatePropertyCommit();
                verifyStateBindings(testCase, document, registry);
            end
        end

        function saveAndSaveAsDoNotChangeLiveValueOwnership(testCase)
            % saveAndSaveAsDoNotChangeLiveValueOwnership Keep independently saved output and later edits bound to current records.
            registry = yamada.model.ComponentRegistry.current();
            for rename = [false true]
                document = fixture(registry); added = document.insertComponent("uilabel", document.RootComponentId);
                document.setProperty(added.Id, struct("Path", "Text", "Value", {"Added value before saving"})); document.validatePropertyCommit();
                source = document.CurrentText; className = document.ClassName;
                if rename, className = "LongerPublicationFixture"; source = yamada.source.AppClassIdentityRewriter.rewrite(source, className); end
                checkpoint = yamada.model.SavedSourceCheckpoint(document, source, fullfile(tempdir, className + ".m"));
                document.confirmSavedSource(checkpoint); verifyStateBindings(testCase, document, registry);
                document.setProperty(added.Id, struct("Path", "Tooltip", "Value", {"New value after saving"})); document.validatePropertyCommit();
                verifyStateBindings(testCase, document, registry);
                testCase.verifyEqual(checkpoint.SourceText, yamada.source.SourceWriter.normalize(source, document.LineEnding));
            end
        end

        function undoAndRedoKeepIndependentlyParsedSemantics(testCase)
            % undoAndRedoKeepIndependentlyParsedSemantics Keep independently parsed semantics across Undo and Redo.
            registry = yamada.model.ComponentRegistry.current(); document = fixture(registry);
            label = document.getComponentByName("TopLeftLabel");
            document.setProperty(label.Id, struct("Path", "Text", "Value", {"First replacement"})); document.validatePropertyCommit();
            document.undo(); document.validatePropertyCommit(); verifyStateBindings(testCase, document, registry);
            document.redo(); document.validatePropertyCommit(); verifyStateBindings(testCase, document, registry);
        end

        % Guarantee: committing, editing, generating, and saving replace only model validation findings, so the source findings of edited and unedited owners stay published, once each.
        % Failure mode: a reused or bounded validation result or a generation result is published over the whole list, so a source-expression warning disappears after a commit, a literal edit of its owner, a generation, or a save, or the reused result holds a source warning and Shadow verification rejects a correct edit.
        function validationKeepsSourceFindings(testCase)
            % validationKeepsSourceFindings Keep every source warning through validation, literal edits, generation, and saves.
            expected = ["source-expression|Button", "source-expression|Target"];
            for operation = ["commit", "same-owner", "pending-owner", "generate", "save", "save-as"]
                document = yamada.source.AppSourceParser.parseText(sourceFindingFixture());
                opened = EditAssertions.capture(document);
                testCase.assertEqual(findingKeys(document), expected);
                button = document.getComponentByName("Button"); target = document.getComponentByName("Target");
                switch operation
                    case "commit", document.validatePropertyCommit();
                    case "same-owner", document.setProperty(button.Id, struct("Path", "Position", "Value", {[20 30 110 23]}));
                    case "pending-owner"
                        % A new setting leaves its owner pending, and Shadow compares that owner's other findings.
                        document.setProperty(button.Id, struct("Path", "Position", "Value", {[20 30 110 23]}));
                        document.setProperty(target.Id, struct("Path", "Tooltip", "Value", {"tip"}));
                    case "generate"
                        % Generation reports to its caller; repeating it publishes nothing twice.
                        yamada.source.RoundTripGenerator().generate(document);
                        yamada.source.RoundTripGenerator().generate(document);
                    case {"save", "save-as"}
                        source = document.CurrentText; className = document.ClassName;
                        if operation == "save-as"
                            className = "RenamedSourceFindingApp";
                            source = yamada.source.AppClassIdentityRewriter.rewrite(source, className);
                        end
                        document.confirmSavedSource(yamada.model.SavedSourceCheckpoint(document, source, fullfile(tempdir, className + ".m")));
                end
                testCase.verifyEqual(findingKeys(document), expected, operation);
                EditAssertions.verifySource(testCase, document, opened);
                document.validatePropertyCommit();
                testCase.verifyEqual(findingKeys(document), expected, operation + " and commit");
            end
        end

        % Guarantee: a literal edit moves each source finding with its key, and its diagnostic and region together.
        % Failure mode: an edit moves a diagnostic and its region apart, rekeys a finding, or splits the two rules of one statement.
        function literalEditMovesSourceFindingsWhole(testCase)
            % literalEditMovesSourceFindingsWhole Keep each finding's key and pair its outputs across a shifting edit.
            source = strjoin(["classdef MovedApp < handle", "    properties", "        UIFigure matlab.ui.Figure", ...
                "        Other matlab.ui.control.Button", "        StatusLabel matlab.ui.control.Label", "    end", ...
                "    methods", "        function app = MovedApp", "            createComponents(app);", "        end", ...
                "        function createComponents(app)", "            app.UIFigure = uifigure();", ...
                "            app.Other = uibutton(app.UIFigure);", "            app.Other.Position = [1 2 3 4];", ...
                "            app.StatusLabel = uilabel(app.UIFigure);", "            app.Undeclared = uilabel(app.UIFigure);", ...
                "            if true", "                app.StatusLabel.Text = someText;", "            end", ...
                "        end", "    end", "end"], newline);
            document = yamada.source.AppSourceParser.parseText(source);
            before = document.SourceFindings;
            testCase.assertNotEmpty(before);
            other = document.getComponentByName("Other");

            text = document.CurrentText;
            document.setProperty(other.Id, struct("Path", "Position", "Value", {[100 200 300 400]}));

            % Keys stay; both outputs of a record move by the inserted length, and a region keeps its text.
            after = document.SourceFindings;
            testCase.assertEqual(numel(after), numel(before));
            testCase.verifyEqual([after.Occurrence; after.Stage; string([after.Site]); after.Rule], ...
                [before.Occurrence; before.Stage; string([before.Site]); before.Rule]);
            shift = strlength(document.CurrentText) - strlength(text);
            testCase.assertGreaterThan(shift, 0);
            for index = 1:numel(after)
                if ~isempty(before(index).Diagnostic.SourceSpan)
                    testCase.verifyEqual(after(index).Diagnostic.SourceSpan.StartOffset, ...
                        before(index).Diagnostic.SourceSpan.StartOffset + shift);
                end
                if isempty(before(index).Region), continue, end
                testCase.verifyEqual(after(index).Region.Span, after(index).Diagnostic.SourceSpan);
                testCase.verifyEqual(after(index).Region.Text, before(index).Region.Text);
            end
        end

        % Guarantee: after a deletion, its Undo, and its Redo, every remaining statement is classified as a parse of the current source classifies it, and the axes call flags describe the remaining calls.
        % Failure mode: an edit only moves or drops earlier findings, so an assignment keeps assignment-before-creation after its target is deleted, a deleted Button takes unrelated findings with it, or one of two rules of a remaining statement, or the axes flags stay set after the last axes call leaves. Undo restores an assignment inside a conditional block as certain, or rejects restoring an axes call whose target is implicit.
        function deletionClassifiesRemainingStatements(testCase)
            % deletionClassifiesRemainingStatements Compare source findings and axes flags with a parse at each history step.
            previous = yamada.validation.ShadowVerification.enable(true);
            restore = onCleanup(@() yamada.validation.ShadowVerification.enable(previous));
            cases = struct( ...
                "Body", {"app.Target.Text = 'hi';" + newline + "app.Target = uilabel(app.UIFigure);", ...
                "app.Target = uilabel(app.UIFigure);" + newline + "if true" + newline + "app.Target.Text = someText;" + newline + "end", ...
                "app.Target.Text = 1;", "app.Target = uineverknown(app.UIFigure);", ...
                "app.Target = uiaxes(app.UIFigure);" + newline + "xticks(app.Target, [1 2]);", ...
                "app.Target = uilabel(app.UIFigure);" + newline + "if true" + newline + "app.Target.Text = someText;" + newline + "end", ...
                "app.Target = uiaxes(app.UIFigure);" + newline + "xticks([1 2]);"}, ...
                "Deleted", {"Target", "Button", "Button", "Button", "Target", "Target", "Target"}, ...
                "Before", {"assignment-before-creation", ["conflicting-property-assignment", "source-expression"], ...
                "unknown-assignment-component", ["unresolved-initialization-call", "unsupported-factory"], strings(1, 0), ...
                ["conflicting-property-assignment", "source-expression"], "implicit-axes-target"}, ...
                "After", {"unknown-assignment-component", ["conflicting-property-assignment", "source-expression"], ...
                "unknown-assignment-component", ["unresolved-initialization-call", "unsupported-factory"], strings(1, 0), ...
                strings(1, 0), strings(1, 0)}, ...
                "Axes", {[false false], [false false], [false false], [false false], [true false], [false false], [true true]});
            for item = cases
                document = yamada.source.AppSourceParser.parseText(auditSource(item.Body));
                verifyClassified(testCase, document, item.Before, item.Axes, item.Body + " opened");
                document.removeSubtree(document.getComponentByName(item.Deleted).Id);
                verifyClassified(testCase, document, item.After, [false false], item.Body + " deleted");
                document.undo();
                verifyClassified(testCase, document, item.Before, item.Axes, item.Body + " undone");
                document.redo();
                verifyClassified(testCase, document, item.After, [false false], item.Body + " redone");
            end
            clear restore
        end

        % Guarantee: pasting a copy classifies the statements the paste adds, and its Undo and Redo match a parse of their source.
        % Failure mode: the copied statements, which had no findings before the paste, publish none, so their diagnostics and regions are missing until the file is reopened.
        function pasteClassifiesCopiedStatements(testCase)
            % pasteClassifiesCopiedStatements Paste a tab group whose selection keeps source findings.
            previous = yamada.validation.ShadowVerification.enable(true);
            restore = onCleanup(@() yamada.validation.ShadowVerification.enable(previous));
            document = yamada.source.AppSourceParser.parseText(sourceFindingFixture());
            document.pasteSubtree(document.copySubtree(document.getComponentByName("Target").Id), document.RootComponentId);
            testCase.verifyEqual(nnz([document.SourceDiagnostics.Code] == "source-expression"), 3);
            EditAssertions.verifySource(testCase, document);
            document.undo();
            testCase.verifyEqual(nnz([document.SourceDiagnostics.Code] == "source-expression"), 2);
            EditAssertions.verifySource(testCase, document);
            document.redo();
            testCase.verifyEqual(nnz([document.SourceDiagnostics.Code] == "source-expression"), 3);
            EditAssertions.verifySource(testCase, document);
            clear restore
        end

        % Guarantee: a literal edit beside a creation that binds no component classifies that creation as a parse does.
        % Failure mode: the edit reads the initialization order with the creations of bound components alone, so the failed creation also publishes unresolved-initialization-call and Shadow verification rejects the correct edit. literalEditMovesSourceFindingsWhole edits beside creations that all bind.
        function literalEditBesideFailedCreation(testCase)
            % literalEditBesideFailedCreation Edit a Button beside each creation rule that binds no component.
            previous = yamada.validation.ShadowVerification.enable(true);
            restore = onCleanup(@() yamada.validation.ShadowVerification.enable(previous));
            cases = struct("Body", {"app.Target = uilabel(app.Absent);", "app.Target = uibutton(app.UIFigure, style);", ...
                "app.Target = colorbar(app.UIFigure);"}, ...
                "Code", {"missing-parent", "nonliteral-creation-argument", "unresolved-colorbar-target"});
            for item = cases
                document = yamada.source.AppSourceParser.parseText(auditSource(item.Body));
                document.setProperty(document.getComponentByName("Button").Id, struct("Path", "Position", "Value", {[20 30 110 23]}));
                verifyClassified(testCase, document, item.Code, [false false], item.Body + " edited");
            end
            clear restore
        end

        % Guarantee: a failed factory assignment never calls a same-name method during an edit or its history.
        % Failure mode: literalEditBesideFailedCreation has no matching method. Filtering the factory's own
        % report still leaves extra visits and reports inside the method when the trace follows it.
        function failedFactorySkipsMatchingMethod(testCase)
            % failedFactorySkipsMatchingMethod Keep the factory's diagnostic alone through rename and replay.
            source = auditSource(join(["app.Target = uilabel(app);", "end", ...
                "function result = uilabel(app)", "drawnow;", "result = [];"], newline));
            document = yamada.source.AppSourceParser.parseText(source);
            code = "nonliteral-creation-argument";
            verifyClassified(testCase, document, code, [false false], "opened");

            % Check each published state against an independent parse.
            document.renameComponent(document.getComponentByName("Button").Id, "Renamed");
            verifyClassified(testCase, document, code, [false false], "renamed");
            document.undo();
            verifyClassified(testCase, document, code, [false false], "undone");
            document.redo();
            verifyClassified(testCase, document, code, [false false], "redone");
        end

        % Guarantee: a deletion, rename, or callback edit checks again the remaining owners whose reference it adds or removes a target of, so their reference warnings match a full validation after the edit, its Undo, and its Redo.
        % Failure mode: a deleted context menu leaves no missing-reference-target warning at the remaining ContextMenu expression, a SelectedTab or SelectedObject that names no component gets no warning, or Undo of disconnecting a missing handler does not restore missing-callback-method, or a new method or a renamed menu leaves the warning of another component that named it, because the edit only carries earlier validation findings.
        function referenceWarningsFollowTheirTargets(testCase)
            % referenceWarningsFollowTheirTargets Delete, disconnect, create, and rename the targets of references, then Undo and Redo.
            previous = yamada.validation.ShadowVerification.enable(true);
            restore = onCleanup(@() yamada.validation.ShadowVerification.enable(previous));
            menu = yamada.source.AppSourceParser.parseText(sourceFindingFixture());
            handler = yamada.source.AppSourceParser.parseText(auditSource( ...
                "app.Target = uibutton(app.UIFigure);" + newline + "app.Target.ButtonPushedFcn = @app.Missing;"));
            % Another component already names the method or menu that these edits create.
            shared = yamada.source.AppSourceParser.parseText(auditSource(join([ ...
                "app.Button.ButtonPushedFcn = @app.Missing;", "app.Target = uibutton(app.UIFigure);", ...
                "app.Target.ButtonPushedFcn = @app.Missing;"], newline)));
            named = yamada.source.AppSourceParser.parseText(auditSource(join([ ...
                "app.Target = uicontextmenu(app.UIFigure);", "app.Button.ContextMenu = app.Gone;"], newline)));
            % A selection names a child that exists only after this rename.
            tab = yamada.source.AppSourceParser.parseText(auditSource(join([ ...
                "app.Group = uitabgroup(app.UIFigure);", "app.Target = uitab(app.Group);", "app.Group.SelectedTab = app.Gone;"], newline)));
            radio = yamada.source.AppSourceParser.parseText(auditSource(join([ ...
                "app.Group = uibuttongroup(app.UIFigure);", "app.Target = uiradiobutton(app.Group);", "app.Group.SelectedObject = app.Gone;"], newline)));
            cases = struct("Document", {menu, handler, shared, named, tab, radio}, ...
                "Edit", {@(document) document.removeSubtree(document.getComponentByName("Menu").Id), ...
                @(document) document.applyCallbackAction(document.getComponentByName("Target").Id, "ButtonPushedFcn", "Disconnect"), ...
                @(document) document.applyCallbackAction(document.getComponentByName("Button").Id, "ButtonPushedFcn", "New", "Missing"), ...
                @(document) document.renameComponent(document.getComponentByName("Target").Id, "Gone"), ...
                @(document) document.renameComponent(document.getComponentByName("Target").Id, "Gone"), ...
                @(document) document.renameComponent(document.getComponentByName("Target").Id, "Gone")}, ...
                "Before", {["source-expression|Button", "source-expression|Target"], "missing-callback-method|Target", ...
                ["missing-callback-method|Button", "missing-callback-method|Target"], ...
                ["source-expression|Button", "missing-reference-target|Button"], ...
                ["missing-component-declaration|Group", "source-expression|Group", "missing-reference-target|Group"], ...
                ["missing-component-declaration|Group", "source-expression|Group", "missing-reference-target|Group"]}, ...
                "After", {["source-expression|Button", "source-expression|Target", "missing-reference-target|Button"], strings(1, 0), ...
                strings(1, 0), "source-expression|Button", ...
                ["missing-component-declaration|Group", "source-expression|Group"], ...
                ["missing-component-declaration|Group", "source-expression|Group"]});
            for item = cases
                document = item.Document;
                testCase.assertEqual(findingKeys(document), item.Before);
                before = EditAssertions.capture(document);
                item.Edit(document);
                testCase.verifyEqual(findingKeys(document), item.After, "edit");
                EditAssertions.verifySource(testCase, document);
                EditAssertions.verifyReplay(testCase, document, before, EditAssertions.capture(document));
                testCase.verifyEqual(findingKeys(document), item.After, "redo");
                document.undo();
                testCase.verifyEqual(findingKeys(document), item.Before, "undo");
            end
            clear restore
        end

        % Guarantee: a rename gives each region its statement's edited text as the parser records it, so the next correct edit passes Shadow verification.
        % Failure mode: a renamed region keeps the statement terminator, and Shadow verification rejects the next edit as a source findings mismatch.
        function renameKeepsRegionTextAsParsed(testCase)
            % renameKeepsRegionTextAsParsed Match a reparse after renaming a referenced component, then accept a literal edit.
            previous = yamada.validation.ShadowVerification.enable(true);
            restore = onCleanup(@() yamada.validation.ShadowVerification.enable(previous));
            document = yamada.source.AppSourceParser.parseText(sourceFindingFixture());
            document.renameComponent(document.getComponentByName("Menu").Id, "NewMenu");

            reference = yamada.source.AppSourceParser.parseText(document.CurrentText);
            testCase.verifyEqual(string({document.UnknownRegions.Text}), string({reference.UnknownRegions.Text}));
            testCase.verifyEqual([document.UnknownRegions.Span], [reference.UnknownRegions.Span]);
            testCase.verifySubstring(strjoin(string({document.UnknownRegions.Text}), newline), "app.NewMenu");

            % Shadow verification compares the regions with a reparse and raises on a mismatch.
            button = document.getComponentByName("Button");
            document.setProperty(button.Id, struct("Path", "Position", "Value", {[20 30 110 23]}));
            testCase.verifyEqual(button.getProperty("Position").LiteralValue, [20 30 110 23]);
            clear restore
        end

        % Guarantee: the BOM notice of an opened file stays through edits and validation and ends when the document is saved, which writes no BOM; the source findings stay throughout.
        % Failure mode: an edit or a validation drops the notice while the file still has its BOM, or the notice outlives the save that removed the BOM, or the save drops source findings with it.
        function byteOrderMarkNoticeEndsAtSave(testCase)
            % byteOrderMarkNoticeEndsAtSave Keep the BOM notice until a save writes the file without it.
            folder = string(testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder);
            path = fullfile(folder, "SourceFindingApp.m");
            file = fopen(path, "w"); closeFile = onCleanup(@() fclose(file));
            fwrite(file, [uint8([239 187 191]) unicode2native(sourceFindingFixture(), "UTF-8")]);
            clear closeFile
            document = yamada.source.AppSourceParser.parseFile(path);
            opened = ["source-expression|Button", "source-expression|Target", "utf8-bom|"];
            testCase.assertEqual(findingKeys(document), opened);

            % Edits and validation describe the source, not the bytes that were read.
            document.setProperty(document.getComponentByName("Button").Id, struct("Path", "Position", "Value", {[20 30 110 23]}));
            document.validatePropertyCommit();
            yamada.validation.ModelValidator.validate(document);
            testCase.verifyEqual(findingKeys(document), opened);

            % The saved file has no BOM, so only the notice ends.
            document.confirmSavedSource(yamada.model.SavedSourceCheckpoint(document, document.CurrentText, path));
            testCase.verifyEqual(findingKeys(document), opened(1:2));
        end

        % Guarantee: an operation's reports and a complete preview render replace their own earlier reports, so repeating either shows each report once, and validation keeps them.
        % Failure mode: a repeated save or render appends another copy of the same report, or validation erases the reports of the last render.
        function reportsReplaceOnlyTheirOwnReports(testCase)
            % reportsReplaceOnlyTheirOwnReports Repeat operation reports and complete renders without duplicating them.
            document = yamada.source.AppSourceParser.parseText(sourceFindingFixture());
            published = document.Diagnostics;
            report = yamada.model.Diagnostic("class-name-report", "warning", "Report of one save.");
            preview = yamada.model.Diagnostic("preview-position-unknown", "warning", "Report of one render.", ...
                document.getComponentByName("Button").Id);
            for attempt = 1:2
                document.presentOutput(string.empty, report);
                document.presentPreview(preview);
                testCase.verifyEqual(document.Diagnostics, [published report preview], "attempt " + attempt);
            end

            % Validation keeps both; a render without reports and an operation without reports clear only their own.
            yamada.validation.ModelValidator.validate(document);
            testCase.verifyEqual(document.Diagnostics, [published report preview]);
            document.presentPreview(yamada.model.Diagnostic.empty);
            testCase.verifyEqual(document.Diagnostics, [published report]);
            document.presentOutput(string.empty, yamada.model.Diagnostic.empty);
            testCase.verifyEqual(document.Diagnostics, published);
        end
    end
end

function source = sourceFindingFixture()
% sourceFindingFixture Return an app whose Button and Target each keep a source expression, without executing it.
arguments (Output)
    source (1, 1) string
end
source = strjoin(["classdef SourceFindingApp < handle", "properties", "UIFigure", "Menu", "Button", "Target", "end", ...
    "methods", "function app = SourceFindingApp", "createComponents(app);", "end", ...
    "function createComponents(app)", "app.UIFigure = uifigure('Visible','off');", ...
    "app.Menu = uicontextmenu(app.UIFigure);", "app.Button = uibutton(app.UIFigure);", ...
    "app.Button.Position = [10 10 100 22];", "app.Button.ContextMenu = app.Menu;", ...
    "app.Target = uilabel(app.UIFigure);", "app.Target.Text = someText;", "end", "end", "end"], sprintf("\r\n"));
end

function source = auditSource(body)
% auditSource Return an app whose initialization runs BODY after a figure and a Button, without executing it.
arguments (Input)
    body (1, 1) string
end
arguments (Output)
    source (1, 1) string
end
source = strjoin(["classdef AuditApp < handle", "properties", "UIFigure", "Button", "Target", "end", ...
    "methods", "function app = AuditApp", "createComponents(app);", "end", ...
    "function createComponents(app)", "app.UIFigure = uifigure('Visible','off');", ...
    "app.Button = uibutton(app.UIFigure);", "app.Button.Position = [10 10 100 22];", body, ...
    "end", "end", "end"], string(newline));
end

function verifyClassified(testCase, document, codes, axes, step)
% verifyClassified Require the source finding codes and axes call flags, and agreement with a parse of the current source.
arguments (Input)
    testCase (1, 1) matlab.unittest.TestCase
    document (1, 1) yamada.model.DocumentModel
    codes (1, :) string
    axes (1, 2) logical
    step (1, 1) string
end
actual = strings(1, 0);
for diagnostic = document.SourceDiagnostics, actual(end + 1) = diagnostic.Code; end %#ok<AGROW>
testCase.verifyEqual(actual, codes, step + ": source findings differ.");
testCase.verifyEqual([document.Metadata.HasAxesSettingCalls document.Metadata.HasImplicitAxesCalls], axes, ...
    step + ": axes call flags differ from the remaining calls.");
EditAssertions.verifySource(testCase, document);
end

function keys = findingKeys(document)
% findingKeys Name each published finding by its code and owner name, in published order.
arguments (Input)
    document (1, 1) yamada.model.DocumentModel
end
arguments (Output)
    keys (1, :) string
end
keys = strings(1, 0);
for diagnostic = document.Diagnostics
    owner = document.getComponent(diagnostic.ComponentId); name = diagnostic.ComponentId;
    if ~isempty(owner), name = owner.Name; end
    keys(end + 1) = diagnostic.Code + "|" + name; %#ok<AGROW>
end
end

function document = fixture(registry)
% fixture Parse the shared small preview source without executing its callbacks.
arguments (Input)
    registry (1, 1) yamada.model.ComponentRegistry
end
arguments (Output)
    document (1, 1) yamada.model.DocumentModel
end
root = fileparts(fileparts(mfilename("fullpath")));
document = yamada.source.AppSourceParser.parseText(string(fileread(fullfile(root, "fixtures", "SmallPreviewFixtureApp.m"))));
end

function verifyStateBindings(testCase, document, registry)
% verifyStateBindings Compare current values, source ownership and effect references against a fresh independent parse.
arguments (Input)
    testCase (1, 1) matlab.unittest.TestCase
    document (1, 1) yamada.model.DocumentModel
    registry (1, 1) yamada.model.ComponentRegistry
end
reference = yamada.source.AppSourceParser.parseText(document.CurrentText);
[actualSettings, ~] = document.settingsInSourceOrder(); [expectedSettings, ~] = reference.settingsInSourceOrder();
for owner = document.Components
    other = reference.getComponentByName(owner.Name);
    actual = document.getEffectivePropertyStates(owner.Id); expected = reference.getEffectivePropertyStates(other.Id);
    testCase.assertEqual(numel(actual), numel(expected));
    for index = 1:numel(actual)
        a = actual(index).Resolution; b = expected(index).Resolution;
        for field = ["IsKnown", "IsEditable", "EffectiveValue", "ExplicitKind", "ExplicitValue", "RequestedValue"]
            testCase.verifyEqual(a.(field), b.(field), owner.Name + "." + a.Path + "." + field);
        end
        owned = owner.getSettings(a.Path);
        if ~isempty(owned), testCase.verifyEqual(a.LastSettingId, owned(end).Id); end
        if b.EffectSettingId ~= 0
            source = expectedSettings([expectedSettings.Id] == b.EffectSettingId);
            target = actualSettings([actualSettings.Id] == a.EffectSettingId);
            testCase.assertNumElements(target, 1); testCase.verifyEqual(target.SourceSpan, source.SourceSpan);
        elseif startsWith(b.EffectKey, "creation:")
            origin = reference.getComponent(extractAfter(b.EffectKey, "creation:")); target = document.getComponentByName(origin.Name);
            testCase.verifyEqual(a.EffectKey, "creation:" + target.Id);
        end
    end
end
ids = string({document.Components.Id});
for diagnostic = document.Diagnostics
    testCase.verifyTrue(strlength(diagnostic.ComponentId) == 0 || any(ids == diagnostic.ComponentId));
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
