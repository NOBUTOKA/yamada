classdef (TestTags = {'lifecycle', 'ui'}) EditorLifecycleTest < matlab.unittest.TestCase
    % EditorLifecycleTest Verify injectable Save, Save As, and editor-close decisions.
    %   These tests use the real editor menu and close callbacks while replacing
    %   only native dialogs and filesystem decisions through the lifecycle service.

    methods (Test)
        % Guarantee: source from a newer release round-trips through the editor on an older release.
        % Failure mode: an unavailable enum or control is replaced or dropped on Save.
        function inspectorShowsProtectedEnumFromSource(testCase)
            % inspectorShowsProtectedEnumFromSource Show an unavailable literal in a disabled enum row.

            % Use a removed enum value to exercise the same source-backed row on the current release.
            testCase.assumeFalse(isMATLABReleaseOlderThan("R2025a"));
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            target = fullfile(string(folder.Folder), "EnumExample.m");
            source = join(["classdef EnumExample < handle", "properties", "Figure", "First", "Second", ...
                "end", "methods", "function app = EnumExample", "app.Figure = uifigure();", ...
                "app.First = uibuttongroup(app.Figure);", "app.First.TitlePosition = 'leftbottom';", ...
                "app.Second = uibuttongroup(app.Figure);", "app.Second.TitlePosition = 'lefttop';", ...
                "end", "end", "end"], newline);
            yamada.source.SourceWriter.write(target, source, "CRLF");
            app = yamada(lifecycleForTest(struct("OpenPath", target)), Visible="off");
            cleanup = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Open...");

            % Selecting the supported sibling must restore the runtime's enum choices.
            window = editorFigure();
            tree = findall(window, "Type", "uitree");
            nodes = findall(tree, "Type", "uitreenode");
            paths = string({nodes.NodeData});
            for name = ["First", "Second"]
                node = nodes(paths == app.Document.getComponentByName(name).Id);
                tree.SelectedNodes = node;
                tree.SelectionChangedFcn(tree, struct("SelectedNodes", node));
                labels = findall(window, "Tag", "yamada-inspector-property-label");
                label = labels(erase(string({labels.Text}), " ") == "TitlePosition");
                testCase.assertNumElements(label, 1);
                dropdown = findall(label.Parent, "Tag", "yamada-inspector-property-editor");
                testCase.assertNumElements(dropdown, 1);
                if name == "First"
                    testCase.verifyEqual(string(dropdown.Value), "leftbottom");
                    testCase.verifyEqual(string(dropdown.Enable), "off");
                else
                    testCase.verifyEqual(string(dropdown.Value), "lefttop");
                    testCase.verifyFalse(any(string(dropdown.Items) == "leftbottom"));
                    testCase.verifyEqual(string(dropdown.Enable), "on");
                end
            end
            clear cleanup
        end

        function savesAndReloadsNewerGalleryOnOlderMatlab(testCase)
            % savesAndReloadsNewerGalleryOnOlderMatlab Exercise source-owned placeholders through the editor.

            % Use the shared newer fixture explicitly and keep the original class filename.
            runtime = yamada.model.ComponentRegistry.current();
            testCase.assumeFalse(runtime.contains("uicolorpicker"));
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            fixture = fullfile(fileparts(fileparts(mfilename("fullpath"))), "fixtures", "ControlGalleryApp.m");
            target = fullfile(string(folder.Folder), "ControlGalleryApp.m");
            copyfile(fixture, target);
            app = yamada(lifecycleForTest(struct("OpenPath", target)), Visible="off");
            cleanup = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Open...");
            original = app.Document.OriginalText;
            picker = app.Document.getComponentByName("AccentColorPicker");
            testCase.assertTrue(picker.isReleaseUnavailable());
            window = editorFigure();
            labels = findall(window, "Type", "uilabel");
            testCase.verifyTrue(any(contains(string({labels.Text}), "Color Picker (MATLAB R2024a")));
            tree = findall(window, "Type", "uitree");
            nodes = findall(tree, "Type", "uitreenode");
            paths = string({nodes.NodeData});
            node = nodes(paths == picker.Id);
            tree.SelectedNodes = node;
            tree.SelectionChangedFcn(tree, struct("SelectedNodes", node));
            node = nodes(paths == app.Document.getComponentByName("SaveButton").Id);
            tree.SelectedNodes = node;
            tree.SelectionChangedFcn(tree, struct("SelectedNodes", node));

            % Commit through the Inspector and use the real Save and Reload commands.
            labels = findall(window, "Tag", "yamada-inspector-property-label");
            textLabel = labels(string({labels.Text}) == "Text");
            testCase.assertNumElements(textLabel, 1);
            editor = findall(textLabel.Parent, "Tag", "yamada-inspector-property-editor");
            testCase.assertNumElements(editor, 1);
            editor.Value = "Save preferences";
            editor.ValueChangedFcn(editor, struct());
            edited = replace(original, "Save settings", "Save preferences");
            testCase.verifyEqual(app.Document.CurrentText, edited);
            invokeEditorMenu("Save");
            invokeEditorMenu("Reload Source" + string(char(9)) + "(F5)");
            testCase.verifyEqual(app.Document.OriginalText, edited);
            testCase.verifyTrue(app.Document.getComponentByName("AccentColorPicker").isReleaseUnavailable());

            % The saved source restores the native component identity in the newer catalog.
            useCatalogRelease(testCase, "R2026b");
            reloaded = yamada.source.AppSourceParser.parseFile(target);
            testCase.verifyFalse(reloaded.getComponentByName("AccentColorPicker").isReleaseUnavailable());
            testCase.verifyEqual(reloaded.getComponentByName("SaveButton").getProperty("Text").LiteralValue, "Save preferences");
            clear cleanup
        end

        function diffPreviewReceivesOriginalAndCommittedSource(testCase)
            % diffPreviewReceivesOriginalAndCommittedSource Open the comparison from the Edit menu.
            % Guarantee: the diff view compares original and current source.
            % Failure mode: the diff shows generated text from a different state, or the documented Edit command is missing.
            [target, ~] = reloadFixture();
            fileCleanup = onCleanup(@() deleteTemporaryFile(target));
            app = yamada(lifecycleForTest(struct("OpenPath", target)), Visible="off");
            appCleanup = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Open...");
            addPaletteComponent("Button");
            original = app.Document.OriginalText;
            generated = app.Document.CurrentText;
            testCase.assertNotEqual(original, generated);

            % The editor has no other menu for document commands.
            menus = findall(editorFigure(), "Type", "uimenu");
            command = menus(erase(string({menus.Text}), "&") == "Diff Preview");
            testCase.assertNumElements(command, 1);
            testCase.verifyEqual(erase(string(command.Parent.Text), "&"), "Edit");
            testCase.verifyEmpty(menus(ismember(erase(string({menus.Text}), "&"), ["Tools", "Validate"])));

            invokeEditorMenu("Diff Preview");
            window = findall(0, "Type", "figure", "Name", "Source Diff Preview");
            testCase.addTeardown(@() delete(window));
            testCase.assertNumElements(window, 1);
            preview = findall(window, "Tag", "yamada-source-diff");
            testCase.assertNumElements(preview, 1);
            testCase.verifyTrue(isfile(preview.HTMLSource));
            testCase.verifyEqual(preview.Data.Original, original);
            testCase.verifyEqual(preview.Data.Generated, generated);
        end

        % Guarantee: external changes are detected and reloaded only after the user resolves unsaved edits.
        % Failure mode: reload discards edits, keeps stale history, or Save As overwrites the externally changed file.
        function activationRemembersOnlyDismissedRevision(testCase)
            % activationRemembersOnlyDismissedRevision Suppress repeats while retaining manual reload and resets.
            [target, source] = reloadFixture();
            fileCleanup = onCleanup(@() deleteTemporaryFile(target));
            [confirm, count] = externalPromptCounter();
            service = yamada.ui.DocumentLifecycleService(struct( ...
                "RequestOpenPathFcn", @() deal(true, target), ...
                "ConfirmExternalSourceChangeFcn", confirm));
            app = yamada(service, Visible="off");
            appCleanup = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Open...");
            window = editorFigure();
            original = app.Document;
            notify(window, "FigureActivated");
            testCase.verifyEqual(count(), 0);

            % Repeated activation of one dismissed revision leaves model and history intact.
            revisionA = source + "% Revision A" + newline;
            revisionB = source + "% Revision B" + newline;
            yamada.source.SourceWriter.write(target, revisionA, "CRLF");
            notify(window, "FigureActivated");
            notify(window, "FigureActivated");
            testCase.verifyEqual(count(), 1);
            testCase.verifyTrue(app.Document == original);
            yamada.source.SourceWriter.write(target, revisionB, "CRLF");
            notify(window, "FigureActivated");
            testCase.verifyEqual(count(), 2);

            % Explicit reload bypasses dismissal and replaces the document normally.
            invokeEditorMenu("Reload Source" + string(char(9)) + "(F5)");
            testCase.verifyFalse(app.Document == original);
            testCase.verifyEqual(app.Document.OriginalText, string(fileread(target)));
            yamada.source.SourceWriter.write(target, revisionA, "CRLF");
            notify(window, "FigureActivated");
            testCase.verifyEqual(count(), 3);

            % Save clears the dismissed revision even when its text returns later.
            invokeEditorMenu("Save");
            yamada.source.SourceWriter.write(target, revisionA, "CRLF");
            notify(window, "FigureActivated");
            testCase.verifyEqual(count(), 4);
            notify(window, "FigureActivated");
            testCase.verifyEqual(count(), 4);

            % Reopening establishes a new comparison and dismissal scope.
            yamada.source.SourceWriter.write(target, revisionB, "CRLF");
            invokeEditorMenu("Open...");
            yamada.source.SourceWriter.write(target, revisionA, "CRLF");
            notify(window, "FigureActivated");
            testCase.verifyEqual(count(), 5);
        end

        function activationChecksOriginalSourceAndPreservesCanceledEdits(testCase)
            % activationChecksOriginalSourceAndPreservesCanceledEdits Exercise the real figure event listener.
            for accepted = [false true]
                [target, source] = reloadFixture();
                fileCleanup = onCleanup(@() deleteTemporaryFile(target));
                app = yamada(lifecycleForTest(struct("OpenPath", target, ...
                    "ExternalAccepted", accepted, "ReloadChoice", "Discard")), Visible="off");
                appCleanup = onCleanup(@() deleteIfValid(app));
                invokeEditorMenu("Open...");
                original = app.Document;
                window = editorFigure();
                notify(window, "FigureActivated");
                testCase.verifyTrue(app.Document == original);
                addPaletteComponent("Button");
                yamada.source.SourceWriter.write(target, source + "% External revision" + newline, "CRLF");
                notify(window, "FigureActivated");
                if accepted
                    testCase.verifyFalse(app.Document == original);
                    testCase.verifySubstring(app.Document.OriginalText, "% External revision");
                    testCase.verifyFalse(app.Document.IsDirty);
                else
                    testCase.verifyTrue(app.Document == original);
                    testCase.verifyTrue(app.Document.IsDirty);
                end
                invokeEditorMenu("Save");
                saved = app.Document;
                notify(window, "FigureActivated");
                testCase.verifyTrue(app.Document == saved);
                deleteTemporaryFile(target);
                notify(window, "FigureActivated");
                clear appCleanup fileCleanup
            end
        end

        function reloadDirtySaveAndDiscardResetToFreshHistory(testCase)
            % reloadDirtySaveAndDiscardResetToFreshHistory Resolve dirty changes before reading the replacement.
            for choice = ["Save", "Discard"]
                [target, ~] = reloadFixture();
                fileCleanup = onCleanup(@() deleteTemporaryFile(target));
                app = yamada(lifecycleForTest(struct("OpenPath", target, "UnsavedChoice", choice)), Visible="off");
                appCleanup = onCleanup(@() deleteIfValid(app));
                invokeEditorMenu("Open...");
                addPaletteComponent("Button");
                invokeEditorMenu("Reload Source" + string(char(9)) + "(F5)");
                testCase.verifyFalse(app.Document.IsDirty);
                testCase.verifyFalse(app.Document.canUndo());
                if choice == "Save"
                    testCase.verifyEqual(numel(app.Document.Components), 3);
                else
                    testCase.verifyEqual(numel(app.Document.Components), 2);
                end
                clear appCleanup fileCleanup
            end
        end

        % Guarantee: Reload shows the text and the findings of the bytes it read, and the next activation offers a later
        %   change of the text, but not a byte order mark alone.
        % Failure mode: the parser opens the file again, so the document mixes two versions, or the reload is refused.
        function reloadUsesTheBytesItRead(testCase)
            % reloadUsesTheBytesItRead Replace the file right after each reload reads it, without and with local edits.
            for dirty = [false true]
                [target, source] = reloadFixture();
                fileCleanup = onCleanup(@() deleteTemporaryFile(target));
                change = containers.Map("KeyType", "char", "ValueType", "any");
                change("Bytes") = uint8.empty;
                [confirm, count] = externalPromptCounter();
                service = yamada.ui.DocumentLifecycleService(struct("RequestOpenPathFcn", @() deal(true, target), ...
                    "ReadSourceBytesFcn", @(path) readThenReplace(path, change), "ConfirmUnsavedChangesFcn", @() "Discard", ...
                    "ConfirmExternalSourceChangeFcn", confirm));
                app = yamada(service, Visible="off");
                appCleanup = onCleanup(@() deleteIfValid(app));
                invokeEditorMenu("Open...");
                read = string(fileread(target));

                % The replacement differs in its text and has a byte order mark; the next one differs in the mark alone.
                for text = [source + "% Later revision" + newline, read]
                    if dirty, addPaletteComponent("Button"); end
                    previous = app.Document;
                    change("Bytes") = [uint8([239 187 191]) unicode2native(text, "UTF-8")];
                    writeBytes(target, unicode2native(read, "UTF-8"));
                    before = count();
                    invokeEditorMenu("Reload Source" + string(char(9)) + "(F5)");
                    testCase.assertFalse(app.Document == previous);
                    testCase.verifyEqual(app.Document.OriginalText, read);
                    testCase.verifyFalse(any(string({app.Document.Diagnostics.Code}) == "utf8-bom"));
                    notify(editorFigure(), "FigureActivated");
                    testCase.verifyEqual(count() - before, double(text ~= read));
                end
                clear appCleanup fileCleanup
            end
        end

        % Guarantee: choosing Save during a reload keeps an external change made while the question was open, and the local edits.
        % Failure mode: the save overwrites the external change without a warning.
        function reloadSaveKeepsAChangeMadeDuringTheQuestion(testCase)
            % reloadSaveKeepsAChangeMadeDuringTheQuestion Change the file from inside the confirmation, then answer Save.
            [target, source] = reloadFixture();
            fileCleanup = onCleanup(@() deleteTemporaryFile(target));
            external = unicode2native(source + "% External revision" + newline, "UTF-8");
            service = yamada.ui.DocumentLifecycleService(struct("RequestOpenPathFcn", @() deal(true, target), ...
                "ConfirmUnsavedChangesFcn", @() changeAndSave(target, external)));
            app = yamada(service, Visible="off");
            appCleanup = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Open...");
            addPaletteComponent("Button");
            edited = app.Document;
            invokeEditorMenu("Reload Source" + string(char(9)) + "(F5)");
            testCase.verifyTrue(app.Document == edited);
            testCase.verifyTrue(app.Document.IsDirty);
            testCase.verifySubstring(string(fileread(target)), "% External revision");
        end

        function reloadSaveFailureRetainsCurrentState(testCase)
            % reloadSaveFailureRetainsCurrentState Keep the edited document when the save before a reload fails.
            [target, ~] = reloadFixture();
            fileCleanup = onCleanup(@() deleteTemporaryFile(target));
            app = yamada(lifecycleForTest(struct("OpenPath", target, "UnsavedChoice", "Save", "WriteSucceeds", false)), Visible="off");
            appCleanup = onCleanup(@() deleteIfValid(app));
            tool = findall(editorFigure(), "Tag", "yamada-refresh-source");
            testCase.verifyEqual(string(tool.Enable), "off");
            invokeEditorMenu("Open...");
            original = app.Document;
            addPaletteComponent("Button");
            invokeEditorMenu("Reload Source" + string(char(9)) + "(F5)");
            testCase.verifyTrue(app.Document == original);
            testCase.verifyTrue(app.Document.IsDirty);
            testCase.verifyEqual(string(tool.Enable), "on");
        end

        % Guarantee: Reload Source and Refresh are disabled while a reload runs and enabled once it ends, also during an inline rename.
        % Failure mode: an open rename editor freezes both commands, so they stay enabled during a reload or disabled after
        %   a reload that saved the document and then failed.
        function reloadCommandsFollowTheReloadDuringRename(testCase)
            % reloadCommandsFollowTheReloadDuringRename Cancel a reload, then save into a broken file, with the rename editor open.
            [target, ~] = reloadFixture();
            fileCleanup = onCleanup(@() deleteTemporaryFile(target));
            seen = containers.Map("KeyType", "double", "ValueType", "any");
            choices = ["Cancel" "Save"];
            service = yamada.ui.DocumentLifecycleService(struct("RequestOpenPathFcn", @() deal(true, target), ...
                "ConfirmUnsavedChangesFcn", @() recordReloadCommands(seen, choices), "ReportLoadFailureFcn", @(~, ~) [], ...
                "WriteSourceFcn", @(path, ~, lineEnding) yamada.source.SourceWriter.write(path, "not a class", lineEnding)));
            app = yamada(service, Visible="off");
            appCleanup = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Open...");
            addPaletteComponent("Button");
            edited = app.Document;
            figure = editorFigure();
            figure.CurrentObject = findall(figure, "Type", "uitree");
            figure.WindowKeyPressFcn(figure, struct("Key", "f2", "Modifier", {{}}));

            % The first reload stops at the question; the second saves, and the file is broken when it is read back.
            for attempt = 1:2
                invokeEditorMenu("Reload Source" + string(char(9)) + "(F5)");
                testCase.assertNumElements(findall(figure, "Tag", "yamada-hierarchy-rename"), 1);
                testCase.assertEqual(double(seen.Count), attempt);
                testCase.verifyEqual(seen(attempt), ["off" "off"]);
                testCase.verifyEqual(reloadCommandStates(), ["on" "on"]);
            end
            testCase.verifyTrue(app.Document == edited);
            testCase.verifyFalse(app.Document.IsDirty);
        end

        function reloadEntriesReadFreshSourceAndResetHistory(testCase)
            % reloadEntriesReadFreshSourceAndResetHistory Exercise menu, toolbar and F5 dispatch.
            [target, source] = reloadFixture();
            fileCleanup = onCleanup(@() deleteTemporaryFile(target));
            app = yamada(lifecycleForTest(struct("OpenPath", target)), Visible="off");
            appCleanup = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Open...");
            for entry = 1:3
                yamada.source.SourceWriter.write(target, source + "% Revision " + entry + newline, "CRLF");
                if entry == 1
                    invokeEditorMenu("Reload Source" + string(char(9)) + "(F5)");
                elseif entry == 2
                    tool = findall(editorFigure(), "Tag", "yamada-refresh-source");
                    tool.ClickedCallback(tool, []);
                else
                    figure = editorFigure();
                    figure.WindowKeyPressFcn(figure, struct("Key", "f5", "Modifier", {{}}));
                end
                testCase.verifySubstring(app.Document.OriginalText, "% Revision " + entry);
                testCase.verifyFalse(app.Document.IsDirty);
                testCase.verifyFalse(app.Document.canUndo());
            end
        end

        function reloadFailuresRetainDocument(testCase)
            % reloadFailuresRetainDocument Preserve model and history on unsuccessful reloads.
            [target, ~] = reloadFixture();
            fileCleanup = onCleanup(@() deleteTemporaryFile(target));
            app = yamada(lifecycleForTest(struct("OpenPath", target)), Visible="off");
            appCleanup = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Open...");
            original = app.Document;
            yamada.source.SourceWriter.write(target, "not an handle-based class", "CRLF");
            invokeEditorMenu("Reload Source" + string(char(9)) + "(F5)");
            testCase.verifyTrue(app.Document == original);
            addPaletteComponent("Button");
            invokeEditorMenu("Reload Source" + string(char(9)) + "(F5)");
            testCase.verifyTrue(app.Document == original);
            delete(target);
            invokeEditorMenu("Reload Source" + string(char(9)) + "(F5)");
            testCase.verifyTrue(app.Document == original);
            testCase.verifyTrue(app.Document.canUndo());
        end

        % Guarantee: Open and Reload refuse a file with a MATLAB syntax error, keep the current document, and report the error.
        % Failure mode: the erroneous file replaces the document, or the refusal is silent.
        function syntaxErrorsAreRefusedAndReported(testCase)
            % syntaxErrorsAreRefusedAndReported Keep the open document when Open or Reload meets a syntax error.
            [target, source] = reloadFixture();
            fileCleanup = onCleanup(@() deleteTemporaryFile(target));
            failures = containers.Map("KeyType", "double", "ValueType", "any");
            app = yamada(lifecycleForTest(struct("OpenPath", target, "LoadFailures", failures)), Visible="off");
            appCleanup = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Open...");
            original = app.Document;
            broken = regexprep(source, "^(\s*)end", "$1x = (1;\n$1end", "once", "lineanchors");
            yamada.source.SourceWriter.write(target, broken, "CRLF");
            invokeEditorMenu("Reload Source" + string(char(9)) + "(F5)");
            testCase.verifyTrue(app.Document == original);
            invokeEditorMenu("Open...");
            testCase.verifyTrue(app.Document == original);
            testCase.verifyEqual(double(failures.Count), 2);
            reports = [failures(1); failures(2)];
            testCase.verifyEqual(reports(:, 1), ["Reload Failed"; "Open Failed"]);
            testCase.verifyTrue(all(contains(reports(:, 2), "Line ")));
        end

        % Guarantee: New with an unusable class name and Open of a file that disappeared report the reason and keep the document and its history.
        % Failure mode: the failure escapes the menu callback, so the user sees no report of why nothing was created or opened.
        function newAndOpenReportInputFailures(testCase)
            % newAndOpenReportInputFailures Request keyword, malformed and missing inputs after one edit.
            failures = containers.Map("KeyType", "double", "ValueType", "any");
            names = ["end" "1App" "My App"];
            missing = string(tempname) + ".m";
            options = struct("OpenPath", missing, "LoadFailures", failures, "ConfirmMustNotRun", true);
            for name = names
                options.NewClassName = name;
                app = yamada(lifecycleForTest(options), Visible="off");
                appCleanup = onCleanup(@() deleteIfValid(app));
                addPaletteComponent("Button");
                original = app.Document;
                source = original.CurrentText;
                invokeEditorMenu("New");
                report = failures(double(failures.Count));
                testCase.verifyEqual(report(1), "New Failed");
                testCase.verifySubstring(report(2), """" + name + """ is not a valid class name");
                invokeEditorMenu("Open...");
                report = failures(double(failures.Count));
                testCase.verifyEqual(report(1), "Open Failed");
                testCase.verifySubstring(report(2), "does not exist");
                testCase.verifyTrue(app.Document == original);
                testCase.verifyEqual(app.Document.CurrentText, source);
                testCase.verifyEqual(app.Document.HistoryIndex, 1);
                clear appCleanup
            end
            testCase.verifyEqual(double(failures.Count), 2 * numel(names));
        end

        % Guarantee: a file that cannot be read is refused with the read failure alone, and the current document stays.
        %   Reload names that failure in the status line.
        % Failure mode: the unread text is judged as an empty source, so the user is told that a valid class is not a handle class.
        function unreadableFileReportsOnlyTheReadFailure(testCase)
            % unreadableFileReportsOnlyTheReadFailure Open and parse a file another program holds, then retry after its release.
            [target, ~] = reloadFixture();
            fileCleanup = onCleanup(@() deleteTemporaryFile(target));
            failures = containers.Map("KeyType", "double", "ValueType", "any");
            app = yamada(lifecycleForTest(struct("OpenPath", target, "LoadFailures", failures)), Visible="off");
            appCleanup = onCleanup(@() deleteIfValid(app));
            original = app.Document;

            % One lock refuses to open the file; the other opens it and refuses the read.
            for wholeFile = [true false]
                if wholeFile
                    stream = System.IO.FileStream(target, System.IO.FileMode.Open, ...
                        System.IO.FileAccess.Read, System.IO.FileShare.None);
                else
                    stream = System.IO.FileStream(target, System.IO.FileMode.Open, ...
                        System.IO.FileAccess.ReadWrite, System.IO.FileShare.ReadWrite);
                    stream.Lock(0, stream.Length);
                end
                streamCleanup = onCleanup(@() stream.Dispose());
                [candidate, diagnostics] = yamada.source.AppSourceParser.parseFile(target);
                testCase.verifyEqual(string({diagnostics.Code}), "read-failed");
                testCase.verifyEqual(string({candidate.Diagnostics.Code}), "read-failed");
                invokeEditorMenu("Open...");
                testCase.verifyTrue(app.Document == original);
                clear streamCleanup
            end
            testCase.verifyEqual(double(failures.Count), 2);
            testCase.verifyFalse(any(contains(string(failures(1)), "handle")));

            invokeEditorMenu("Open...");
            testCase.verifyEqual(app.Document.FilePath, target);

            % Reload stops at its own read, so nothing about the contents may be claimed.
            opened = app.Document;
            stream = System.IO.FileStream(target, System.IO.FileMode.Open, System.IO.FileAccess.Read, System.IO.FileShare.None);
            streamCleanup = onCleanup(@() stream.Dispose());
            [file, reason] = fopen(target, "rb");
            testCase.assertEqual(file, -1);
            invokeEditorMenu("Reload Source" + string(char(9)) + "(F5)");
            testCase.verifyTrue(app.Document == opened);
            labels = findall(editorFigure(), "Type", "uilabel");
            texts = arrayfun(@(label) strjoin(string(label.Text), " "), labels);
            testCase.verifyEqual(texts(startsWith(texts, "Reload failed")), "Reload failed; the current document stays open: " + string(reason));
            clear streamCleanup
        end

        function reloadConflictProtectsExternalFileDuringSaveAs(testCase)
            % reloadConflictProtectsExternalFileDuringSaveAs Reject same-path saving and retain the original reload target.
            [target, source] = reloadFixture();
            fileCleanup = onCleanup(@() deleteTemporaryFile(target));
            separate = string(fullfile(tempdir, "ReloadSavedLocalApp.m"));
            separateCleanup = onCleanup(@() deleteTemporaryFile(separate));
            for saveTarget = [target, separate]
                service = lifecycleForTest(struct("OpenPath", target, "SavePath", saveTarget, "ReloadChoice", "Save As"));
                app = yamada(service, Visible="off");
                appCleanup = onCleanup(@() deleteIfValid(app));
                invokeEditorMenu("Open...");
                addPaletteComponent("Button");
                yamada.source.SourceWriter.write(target, source + "% External edit" + newline, "CRLF");
                invokeEditorMenu("Reload Source" + string(char(9)) + "(F5)");
                testCase.verifySubstring(string(fileread(target)), "% External edit");
                if saveTarget == target
                    testCase.verifyTrue(app.Document.IsDirty);
                else
                    testCase.verifyTrue(isfile(separate));
                    testCase.verifyEqual(app.Document.FilePath, target);
                    testCase.verifyFalse(app.Document.IsDirty);
                    testCase.verifySubstring(app.Document.OriginalText, "% External edit");
                end
                clear appCleanup
                yamada.source.SourceWriter.write(target, source, "CRLF");
            end
        end

        % Guarantee: Save and Save As follow their target and replacement policies.
        % Failure mode: Save writes to a removed path, prompts twice for replacement, or accepts an invalid class file name.
        function saveNewDocumentRequestsTarget(testCase)
            % saveNewDocumentRequestsTarget Offer Save As through ordinary Save for a new document.
            target = string(tempname) + ".m";
            cleanupFile = onCleanup(@() deleteTemporaryFile(target));
            app = yamada(lifecycleForTest(struct("SavePath", target)), Visible="off");
            cleanupApp = onCleanup(@() deleteIfValid(app));
            addPaletteComponent("Button");
            item = findall(editorFigure(), "Type", "uimenu", "Accelerator", "S");
            testCase.verifyEqual(string(item.Enable), "on");
            reload = findall(editorFigure(), "Tag", "yamada-reload-source");
            refresh = findall(editorFigure(), "Tag", "yamada-refresh-source");
            testCase.verifyEqual([string(reload.Enable) string(refresh.Enable)], ["off" "off"]);
            invokeEditorMenu("Save");
            % The confirmed path makes the file reloadable without a further edit or selection.
            testCase.verifyEqual([string(reload.Enable) string(refresh.Enable)], ["on" "on"]);
            testCase.verifyTrue(isfile(target));
            testCase.verifyEqual(app.Document.FilePath, target);
            [~, name] = fileparts(target);
            testCase.verifyEqual(app.Document.ClassName, string(name));
            testCase.verifyFalse(app.Document.IsDirty);
        end

        function saveMissingTargetRequestsAnotherPath(testCase)
            % saveMissingTargetRequestsAnotherPath Use Save As when a confirmed file was removed externally.
            original = reloadFixture();
            target = string(tempname) + ".m";
            cleanupFiles = onCleanup(@() cleanupTemporaryPaths([original target]));
            app = yamada(lifecycleForTest(struct("OpenPath", original, "SavePath", target)), Visible="off");
            cleanupApp = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Open...");
            app.Document.setProperty(app.Document.RootComponentId, struct("Path", "Name", "Value", {"Edited before saving"}));
            deleteTemporaryFile(original);
            invokeEditorMenu("Save");
            testCase.verifyFalse(isfile(original));
            testCase.verifyTrue(isfile(target));
            testCase.verifyEqual(app.Document.FilePath, target);
            testCase.verifyFalse(app.Document.IsDirty);
            testCase.verifySubstring(string(fileread(target)), "Edited before saving");
        end

        function canceledSaveMissingTargetKeepsState(testCase)
            % canceledSaveMissingTargetKeepsState Keep the document and checkpoint when automatic Save As is canceled.
            original = reloadFixture();
            cleanupFile = onCleanup(@() deleteTemporaryFile(original));
            app = yamada(lifecycleForTest(struct("OpenPath", original, "SaveAccepted", false)), Visible="off");
            cleanupApp = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Open...");
            app.Document.setProperty(app.Document.RootComponentId, struct("Path", "Name", "Value", {"Unsaved edit"}));
            className = app.Document.ClassName;
            checkpoint = app.Document.SavedSource;
            history = app.Document.HistoryIndex;
            deleteTemporaryFile(original);
            invokeEditorMenu("Save");
            testCase.verifyFalse(isfile(original));
            testCase.verifyEqual(app.Document.FilePath, original);
            testCase.verifyEqual(app.Document.ClassName, className);
            testCase.verifyEqual(app.Document.SavedSource, checkpoint);
            testCase.verifyEqual(app.Document.HistoryIndex, history);
            testCase.verifyTrue(app.Document.IsDirty);
        end

        function saveExistingTargetSkipsChooser(testCase)
            % saveExistingTargetSkipsChooser Preserve direct Save for an existing confirmed file.
            target = reloadFixture();
            cleanupFile = onCleanup(@() deleteTemporaryFile(target));
            service = yamada.ui.DocumentLifecycleService(struct( ...
                "RequestOpenPathFcn", @() deal(true, target), ...
                "RequestSavePathFcn", @(~) error("yamada:EditorLifecycleTest:UnexpectedSaveAs", "Existing Save must not open a chooser.")));
            app = yamada(service, Visible="off");
            cleanupApp = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Open...");
            app.Document.setProperty(app.Document.RootComponentId, struct("Path", "Name", "Value", {"Direct Save"}));
            invokeEditorMenu("Save");
            testCase.verifyEqual(app.Document.FilePath, target);
            testCase.verifyFalse(app.Document.IsDirty);
            testCase.verifySubstring(string(fileread(target)), "Direct Save");
        end

        function saveAsReplacementAndNormalSaveFollowTheirSeparatePolicies(testCase)
            % saveAsReplacementAndNormalSaveFollowTheirSeparatePolicies Verify replacement prompts occur once.

            target = string(tempname) + ".m";
            cleanup = onCleanup(@() deleteTemporaryFile(target));
            yamada.source.SourceWriter.write(target, "original", "CRLF");
            refused = lifecycleForTest(struct("SavePath", target, ...
                "SaveAccepted", true, "FileExists", true, "ReplaceAccepted", false));
            app = yamada(refused, Visible="off");
            appCleanup = onCleanup(@() deleteIfValid(app));
            addPaletteComponent("Button");

            invokeEditorMenu("Save As...");
            testCase.verifyTrue(app.Document.IsDirty);
            testCase.verifyEqual(string(fileread(target)), "original");

            clear appCleanup
            delete(app);
            service = lifecycleForTest(struct("SavePath", target, ...
                "SaveAccepted", true, "FileExists", true, "ReplaceAccepted", true));
            app = yamada(service, Visible="off");
            appCleanup = onCleanup(@() deleteIfValid(app));
            testCase.verifyEqual(string(editorFigure().Name), ...
                "UntitledApp - Yet Another MATLAB App Designer Alternative");
            invokeEditorMenu("Save As...");
            testCase.verifyFalse(app.Document.IsDirty);
            testCase.verifyEqual(app.Document.FilePath, target);
            figure = editorFigure();
            [~, base, extension] = fileparts(target);
            testCase.verifyEqual(app.Document.ClassName, string(base));
            savedSource = string(fileread(target));
            testCase.verifySubstring(savedSource, "classdef " + string(base) + ...
                " < handle");
            testCase.verifySubstring(savedSource, "function app = " + string(base));
            testCase.verifySubstring(savedSource, "app (1, 1) " + string(base));
            testCase.verifyFalse(contains(savedSource, "app (1, 1) UntitledApp"));
            testCase.verifyEqual(string(figure.Name), string(base) + string(extension) + ...
                " - Yet Another MATLAB App Designer Alternative");

            addPaletteComponent("Button");
            testCase.verifyTrue(app.Document.IsDirty);
            testCase.verifyEqual(string(editorFigure().Name), string(base) + ...
                string(extension) + "* - Yet Another MATLAB App Designer Alternative");
            invokeEditorMenu("Save");
            testCase.verifyFalse(app.Document.IsDirty);
            testCase.verifySubstring(string(fileread(target)), ...
                "classdef " + string(base) + " < handle");
            clear appCleanup
        end

        % Guarantee: Save As renames the class consistently, and later saves and history keep that identity.
        % Failure mode: a later Save reverts the class name, or history breaks after Save As.
        function saveAsRenamesOpenedClassAndLaterSaveKeepsItsIdentity(testCase)
            % saveAsRenamesOpenedClassAndLaterSaveKeepsItsIdentity Preserve parsed source edits across saves.
            fixture = string(fullfile(fileparts(fileparts(mfilename("fullpath"))), ...
                "fixtures", "SimpleCalculatorApp.m"));
            target = string(tempname) + ".m";
            cleanupFile = onCleanup(@() deleteTemporaryFile(target));
            service = lifecycleForTest(struct("OpenPath", fixture, "SavePath", target));
            app = yamada(service, Visible="off");
            cleanupApp = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Open...");
            testCase.verifyEqual(app.Document.ClassName, "SimpleCalculatorApp");

            invokeEditorMenu("Save As...");
            [~, baseName] = fileparts(target);
            testCase.verifyEqual(app.Document.ClassName, string(baseName));
            source = string(fileread(target));
            testCase.verifySubstring(source, "classdef " + string(baseName) + ...
                " < handle");
            testCase.verifySubstring(source, "function app = " + string(baseName));
            testCase.verifyFalse(contains(source, "function app = SimpleCalculatorApp"));

            label = app.Document.getComponentByName("LeftValueLabel");
            app.Document.setProperty(label.Id, struct("Path", "Text", "Value", {"Changed after Save As"}));
            invokeEditorMenu("Save");
            source = string(fileread(target));
            testCase.verifySubstring(source, "classdef " + string(baseName) + ...
                " < handle");
            testCase.verifySubstring(source, "Changed after Save As");
            clear cleanupApp cleanupFile
        end

        function propertyHistorySurvivesMenuSaveAndReopen(testCase)
            % propertyHistorySurvivesMenuSaveAndReopen Keep source ownership across Save As, Undo/Redo, and fresh parsing.
            originalPath = fullfile(testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder, "SaveHistoryFixture.m");
            target = string(tempname) + ".m";
            targetCleanup = onCleanup(@() deleteTemporaryFile(target));
            source = strjoin(["classdef SaveHistoryFixture < handle", "properties", ...
                "UIFigure matlab.ui.Figure", "Choice matlab.ui.control.DropDown", "end", "methods", ...
                "function app = SaveHistoryFixture", "createComponents(app);", "end", ...
                "function createComponents(app)", "app.UIFigure = uifigure(Visible='off');", ...
                "app.Choice = uidropdown(app.UIFigure, Items=[""A"" ""B""], Value='A');", ...
                "app.Choice.Value = 'B';", "end", "end", "end"], sprintf('\r\n'));
            yamada.source.SourceWriter.write(originalPath, source, "CRLF");
            app = yamada(lifecycleForTest(struct("OpenPath", originalPath, "SavePath", target)), Visible="off");
            appCleanup = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Open...");
            control = app.Document.getComponentByName("Choice");
            settings = control.settingSnapshot();
            app.Document.setProperty(control.Id, struct("Path", "Value", "Value", {'A'}));
            invokeEditorMenu("Save As...");
            testCase.verifyFalse(app.Document.IsDirty);
            testCase.verifyEqual(app.Document.SavedSource.SourceText, string(fileread(target)));
            testCase.verifyEqual(app.Document.OriginalText, source);
            testCase.verifyEqual([control.Settings.Id], arrayfun(@(record) record.Location.Id, settings));
            testCase.verifyEqual([control.getSettings("Value").LiteralValue], 'AA');
            app.Document.undo();
            invokeEditorMenu("Save");
            testCase.verifyFalse(app.Document.IsDirty);
            testCase.verifySubstring(string(fileread(target)), "app.Choice.Value = 'B';");
            app.Document.redo();
            invokeEditorMenu("Save");
            testCase.verifyFalse(app.Document.IsDirty);
            testCase.verifySubstring(string(fileread(target)), "app.Choice.Value = 'A';");
            testCase.verifyEqual([control.Settings.Id], arrayfun(@(record) record.Location.Id, settings));
            testCase.verifyEqual([control.getSettings("Value").LiteralValue], 'AA');
            clear appCleanup

            app = yamada(lifecycleForTest(struct("OpenPath", target)), Visible="off");
            appCleanup = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Open...");
            control = app.Document.getComponentByName("Choice");
            testCase.verifyNumElements(control.getSettings("Value"), 2);
            app.Document.setProperty(control.Id, struct("Path", "Value", "Value", {'B'}));
            invokeEditorMenu("Save");
            testCase.verifyFalse(app.Document.IsDirty);
            testCase.verifyEqual(app.Document.SavedSource.SourceText, string(fileread(target)));
            testCase.verifySubstring(string(fileread(target)), "Value='A'");
            testCase.verifySubstring(string(fileread(target)), "app.Choice.Value = 'B';");
        end

        % Guarantee: a failed or cancelled save keeps the document dirty with its last confirmed checkpoint.
        % Failure mode: the editor marks the document clean after a failed write, and changes are lost on close.
        function failedSecondWriteKeepsConfirmedCheckpoint(testCase)
            % failedSecondWriteKeepsConfirmedCheckpoint Retain saved source, dirty intentions, and history on write failure.
            target = string(tempname) + ".m";
            targetCleanup = onCleanup(@() deleteTemporaryFile(target));
            service = yamada.ui.DocumentLifecycleService(struct( ...
                "RequestSavePathFcn", @(~) deal(true, target), ...
                "WriteSourceFcn", failingSecondWriter()));
            app = yamada(service, Visible="off");
            appCleanup = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Save As...");
            testCase.verifyFalse(app.Document.IsDirty);
            first = app.Document.SavedSource;
            root = app.Document.getComponent(app.Document.RootComponentId);
            app.Document.setProperty(root.Id, struct("Path", "Name", "Value", {"Unsaved change"}));
            history = app.Document.HistoryIndex;
            generated = app.Document.GeneratedText;
            diagnostics = app.Document.Diagnostics;
            invokeEditorMenu("Save");
            testCase.verifyTrue(app.Document.IsDirty);
            testCase.verifyEqual(app.Document.HistoryIndex, history);
            testCase.verifyEqual(app.Document.GeneratedText, generated);
            testCase.verifyEqual(app.Document.Diagnostics, diagnostics);
            testCase.verifyEqual(root.getProperty("Name").LiteralValue, "Unsaved change");
            testCase.verifyEqual(app.Document.SavedSource.SourceSnapshotId, first.SourceSnapshotId);
            testCase.verifyEqual(app.Document.SavedSource.SourceText, first.SourceText);
            testCase.verifyEqual(string(fileread(target)), first.SourceText);
        end

        function lockedFileKeepsCheckpointAndAllowsRetry(testCase)
            % lockedFileKeepsCheckpointAndAllowsRetry Keep edits and history until native replacement succeeds.
            target = string(tempname) + ".m";
            targetCleanup = onCleanup(@() deleteTemporaryFile(target));
            service = yamada.ui.DocumentLifecycleService(struct( ...
                "RequestSavePathFcn", @(~) deal(true, target)));
            app = yamada(service, Visible="off");
            appCleanup = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Save As...");
            first = app.Document.SavedSource;
            root = app.Document.getComponent(app.Document.RootComponentId);
            app.Document.setProperty(root.Id, struct("Path", "Name", "Value", {"Retry after lock"}));
            history = app.Document.HistoryIndex;
            current = app.Document.CurrentText;
            stream = System.IO.FileStream(target, System.IO.FileMode.Open, ...
                System.IO.FileAccess.Read, System.IO.FileShare.Read);
            streamCleanup = onCleanup(@() stream.Dispose());

            invokeEditorMenu("Save");
            testCase.verifyTrue(app.Document.IsDirty);
            testCase.verifyEqual(app.Document.HistoryIndex, history);
            testCase.verifyEqual(app.Document.CurrentText, current);
            testCase.verifyEqual(app.Document.SavedSource.SourceSnapshotId, first.SourceSnapshotId);
            testCase.verifyEqual(string(fileread(target)), first.SourceText);

            % Retry the same pending save after releasing the real filesystem lock.
            clear streamCleanup
            invokeEditorMenu("Save");
            testCase.verifyFalse(app.Document.IsDirty);
            testCase.verifyEqual(app.Document.HistoryIndex, history);
            testCase.verifySubstring(string(fileread(target)), "Retry after lock");
        end

        function canceledAndFailedSavesKeepTheDocumentDirty(testCase)
            % canceledAndFailedSavesKeepTheDocumentDirty Preserve state after unsuccessful writes.

            canceled = lifecycleForTest(struct("SaveAccepted", false));
            app = yamada(canceled, Visible="off");
            cleanup = onCleanup(@() deleteIfValid(app));
            addPaletteComponent("Button");
            invokeEditorMenu("Save As...");
            testCase.verifyTrue(app.Document.IsDirty);
            testCase.verifyEqual(app.Document.FilePath, "");
            testCase.verifyEqual(app.Document.ClassName, "UntitledApp");
            clear cleanup
            delete(app);

            target = string(tempname) + ".m";
            cleanupFile = onCleanup(@() deleteTemporaryFile(target));
            failed = lifecycleForTest(struct("SavePath", target, ...
                "SaveAccepted", true, "WriteSucceeds", false));
            app = yamada(failed, Visible="off");
            cleanup = onCleanup(@() deleteIfValid(app));
            addPaletteComponent("Button");
            invokeEditorMenu("Save As...");
            testCase.verifyTrue(app.Document.IsDirty);
            testCase.verifyEqual(app.Document.FilePath, "");
            testCase.verifyEqual(app.Document.ClassName, "UntitledApp");
            testCase.verifyFalse(isfile(target));
            testCase.verifyEmpty(app.Document.SavedSource);
            clear cleanup
            delete(app);
            clear cleanupFile


        end

        function invalidSaveAsFilenameDoesNotChangeDocument(testCase)
            % invalidSaveAsFilenameDoesNotChangeDocument Require a valid MATLAB class file name.
            % Guarantee and failure mode: shared with saveNewDocumentRequestsTarget.
            target = string(tempname) + " invalid.m";
            service = lifecycleForTest(struct("SavePath", target));
            app = yamada(service, Visible="off");
            cleanup = onCleanup(@() deleteIfValid(app));

            invokeEditorMenu("Save As...");

            testCase.verifyEqual(app.Document.ClassName, "UntitledApp");
            testCase.verifyEqual(app.Document.FilePath, "");
            testCase.verifyFalse(isfile(target));
            clear cleanup
        end

        % Guarantee: New, Open, and Close act only after the user's choice about unsaved changes.
        % Failure mode: the document is replaced or closed before the user chooses, losing edits.
        function newAndOpenUseOneDiscardOrCancelGuard(testCase)
            % newAndOpenUseOneDiscardOrCancelGuard Preserve or replace only after the selected answer.

            fixture = fullfile(fileparts(fileparts(mfilename("fullpath"))), ...
                "fixtures", "SimpleCalculatorApp.m");
            canceled = lifecycleForTest(struct("NewClassName", "NextApp", ...
                "OpenPath", fixture, "UnsavedChoice", "Cancel"));
            app = yamada(canceled, Visible="off");
            cleanup = onCleanup(@() deleteIfValid(app));
            addPaletteComponent("Button");
            invokeEditorMenu("New");
            testCase.verifyEqual(app.Document.ClassName, "UntitledApp");
            invokeEditorMenu("Open...");
            testCase.verifyEqual(app.Document.ClassName, "UntitledApp");
            clear cleanup
            delete(app);

            discarded = lifecycleForTest(struct("NewClassName", "NextApp", ...
                "OpenPath", fixture, "UnsavedChoice", "Discard"));
            app = yamada(discarded, Visible="off");
            cleanup = onCleanup(@() deleteIfValid(app));
            addPaletteComponent("Button");
            invokeEditorMenu("New");
            testCase.verifyEqual(app.Document.ClassName, "NextApp");
            addPaletteComponent("Button");
            invokeEditorMenu("Open...");
            testCase.verifyEqual(app.Document.ClassName, "SimpleCalculatorApp");
            testCase.verifyFalse(app.Document.IsDirty);
            clear cleanup
        end

        % Guarantee: opening the current file again and choosing Save shows the file just saved, also when it had a BOM,
        %   and a file that cannot be loaded after that save leaves the saved document open.
        % Failure mode: Open shows the source it read before the save, so the next save silently removes the saved edits.
        function reopeningTheFileKeepsEditsSavedByTheGuard(testCase)
            % reopeningTheFileKeepsEditsSavedByTheGuard Save through Open's question, edit again, and save again.
            [target, source] = reloadFixture();
            fileCleanup = onCleanup(@() deleteTemporaryFile(target));
            file = fopen(target, "w");
            fwrite(file, [239 187 191 unicode2native(source, "UTF-8")], "uint8");
            fclose(file);
            broken = containers.Map("Value", false);
            service = yamada.ui.DocumentLifecycleService(struct("RequestOpenPathFcn", @() deal(true, target), ...
                "WriteSourceFcn", @(path, text, lineEnding) writeOrBreak(path, text, lineEnding, broken), ...
                "ReportLoadFailureFcn", @(~, ~) [], "ConfirmUnsavedChangesFcn", @() "Save"));
            app = yamada(service, Visible="off");
            appCleanup = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Open...");
            testCase.assertTrue(any(string({app.Document.Diagnostics.Code}) == "utf8-bom"));
            count = numel(app.Document.Components);

            addPaletteComponent("Button");
            edited = app.Document;
            invokeEditorMenu("Open...");
            testCase.verifyFalse(app.Document == edited);
            testCase.verifyEqual(numel(app.Document.Components), count + 1);
            testCase.verifyFalse(app.Document.IsDirty || app.Document.canUndo());
            testCase.verifyFalse(any(string({app.Document.Diagnostics.Code}) == "utf8-bom"));
            addPaletteComponent("Label");
            invokeEditorMenu("Save");
            testCase.verifyEqual(numel(yamada.source.AppSourceParser.parseFile(target).Components), count + 2);

            % The file is broken as soon as it is saved.
            addPaletteComponent("Button");
            edited = app.Document;
            broken("Value") = true;
            invokeEditorMenu("Open...");
            testCase.verifyTrue(app.Document == edited);
            testCase.verifyFalse(app.Document.IsDirty);
            testCase.verifyTrue(app.Document.canUndo());
        end

        function closeGuardSupportsCancelSaveDiscardAndCleanClose(testCase)
            % closeGuardSupportsCancelSaveDiscardAndCleanClose Exercise all editor close decisions.

            canceled = lifecycleForTest(struct("UnsavedChoice", "Cancel"));
            app = yamada(canceled, Visible="off");
            addPaletteComponent("Button");
            figure = editorFigure();
            figure.CloseRequestFcn(figure, struct());
            testCase.verifyTrue(isvalid(app));
            delete(app);

            target = string(tempname) + ".m";
            cleanupFile = onCleanup(@() deleteTemporaryFile(target));
            saved = lifecycleForTest(struct("UnsavedChoice", "Save", ...
                "SavePath", target, "SaveAccepted", true));
            app = yamada(saved, Visible="off");
            addPaletteComponent("Button");
            testCase.verifyTrue(app.Document.IsDirty);
            figure = editorFigure();
            figure.CloseRequestFcn(figure, struct());
            testCase.verifyEmpty(findall(0, "Type", "figure", "Tag", "yamada-editor"));
            testCase.verifyTrue(isfile(target));

            discarded = lifecycleForTest(struct("UnsavedChoice", "Discard"));
            app = yamada(discarded, Visible="off");
            addPaletteComponent("Button");
            testCase.verifyTrue(app.Document.IsDirty);
            figure = editorFigure();
            figure.CloseRequestFcn(figure, struct());
            testCase.verifyEmpty(findall(0, "Type", "figure", "Tag", "yamada-editor"));

            clean = lifecycleForTest(struct("SavePath", target, ...
                "SaveAccepted", true, "ConfirmMustNotRun", true));
            app = yamada(clean, Visible="off");
            invokeEditorMenu("Save As...");
            testCase.verifyFalse(app.Document.IsDirty);
            figure = editorFigure();
            figure.CloseRequestFcn(figure, struct());
            testCase.verifyEmpty(findall(0, "Type", "figure", "Tag", "yamada-editor"));
            clear cleanupFile
        end

        % Guarantee: commands chosen while Close asks about unsaved work are refused and leave the document unchanged.
        % Failure mode: Undo chosen while the decision is open changes the document the decision is about.
        function commandsWaitWhileCloseAsksAboutUnsavedWork(testCase)
            % commandsWaitWhileCloseAsksAboutUnsavedWork Refuse an edit chosen during the Close decision.

            observed = containers.Map("KeyType", "char", "ValueType", "any");
            service = lifecycleForTest(struct("UnsavedChoice", @() undoDuringDecision(observed)));
            app = yamada(service, Visible="off");
            cleanup = onCleanup(@() deleteIfValid(app));
            observed("App") = app;
            addPaletteComponent("Button");
            testCase.assertEqual(app.Document.HistoryIndex, 1);

            % Canceling the decision keeps the editor and the edit Undo tried to revert.
            figure = editorFigure();
            figure.CloseRequestFcn(figure, struct());
            testCase.verifyTrue(isvalid(app));
            testCase.verifyEqual(observed("HistoryIndex"), 1);
            testCase.verifyTrue(contains(observed("Status"), "Close"));
            testCase.verifyEqual(app.Document.HistoryIndex, 1);

            % The claim ends with the decision, so the same command then runs.
            invokeEditorMenu("Undo");
            testCase.verifyEqual(app.Document.HistoryIndex, 0);
            clear cleanup
        end

        % Guarantee: an applied edit ends the reports of the previous operation, such as a blocked save, and a gesture that changes nothing keeps them; neither the reports nor their end changes whether Save is available.
        % Failure mode: a save report stays listed after an edit changed the document it described, a rename to the same name drops it, or a blocked save leaves Save disabled in a valid document.
        function appliedEditEndsOperationReports(testCase)
            % appliedEditEndsOperationReports Keep reports through a same-name rename and drop them once Undo applies.
            [target, source] = reloadFixture();
            fileCleanup = onCleanup(@() deleteTemporaryFile(target));
            % The parser accepts a continued class declaration that the class-name rewrite of a save refuses.
            split = replace(source, "classdef ReloadFixture < handle", "classdef ReloadFixture < ..." + newline + "        handle");
            testCase.assertNotEqual(split, source);
            yamada.source.SourceWriter.write(target, split, "CRLF");
            bytes = fileread(target);
            app = yamada(lifecycleForTest(struct("OpenPath", target)), Visible="off");
            cleanup = onCleanup(@() deleteIfValid(app));
            invokeEditorMenu("Open...");
            addPaletteComponent("Button");
            testCase.assertEqual(app.Document.HistoryIndex, 1);
            menus = findall(editorFigure(), "Type", "uimenu");
            save = menus(erase(string({menus.Text}), "&") == "Save");

            % The save is blocked before it writes, and changes neither the document nor its findings.
            before = {app.Document.CurrentText, app.Document.ValidationDiagnostics, app.Document.SourceDiagnostics};
            invokeEditorMenu("Save");
            reported = @() any(string({app.Document.Diagnostics.Code}) == "class-rename-unsupported");
            testCase.assertTrue(reported());
            testCase.verifyEqual(fileread(target), bytes);
            testCase.verifyTrue(app.Document.IsDirty);
            testCase.verifyEqual({app.Document.CurrentText, app.Document.ValidationDiagnostics, app.Document.SourceDiagnostics}, before);
            testCase.verifyEqual(string(save.Enable), "on");

            % Committing the inline rename with the same name changes nothing.
            figure = editorFigure();
            tree = findall(figure, "Type", "uitree");
            node = tree.SelectedNodes;
            tree.SelectionChangedFcn(tree, struct("SelectedNodes", node));
            figure.CurrentObject = node;
            figure.WindowKeyPressFcn(figure, struct("Key", "f2", "Modifier", {{}}));
            testCase.assertNumElements(findall(figure, "Tag", "yamada-hierarchy-rename"), 1);
            figure.WindowKeyPressFcn(figure, struct("Key", "return", "Modifier", {{}}));
            testCase.verifyEqual(app.Document.HistoryIndex, 1);
            testCase.verifyTrue(reported());
            testCase.verifyEqual(string(save.Enable), "on");

            invokeEditorMenu("Undo");
            testCase.verifyEqual(app.Document.HistoryIndex, 0);
            testCase.verifyFalse(reported());
            testCase.verifyEqual(string(save.Enable), "on");
            clear cleanup
        end

        % Guarantee: Close chosen while Save As waits for its target runs after the save completes.
        % Failure mode: the editor is deleted while Save As still uses it, or the Close request is lost.
        function closeChosenDuringSaveAsRunsAfterTheSave(testCase)
            % closeChosenDuringSaveAsRunsAfterTheSave Defer Close requested from inside the Save As chooser.

            target = string(tempname) + ".m";
            cleanupFile = onCleanup(@() deleteTemporaryFile(target));
            observed = containers.Map("KeyType", "char", "ValueType", "any");
            service = lifecycleForTest(struct("SavePath", @() closeDuringChooser(observed, target), ...
                "ConfirmMustNotRun", true));
            app = yamada(service, Visible="off");
            cleanup = onCleanup(@() deleteIfValid(app));
            observed("App") = app;
            addPaletteComponent("Button");

            % The save completes first; the deferred Close then finds a clean document.
            invokeEditorMenu("Save As...");
            testCase.verifyTrue(observed("ValidDuringSave"));
            testCase.verifyTrue(isfile(target));
            deadline = tic;
            while isvalid(app) && toc(deadline) < 10
                pause(0.05);
            end
            testCase.verifyFalse(isvalid(app));
            testCase.verifyEmpty(findall(0, "Type", "figure", "Tag", "yamada-editor"));
            clear cleanup cleanupFile
        end
    end
end

function writer = failingSecondWriter()
% failingSecondWriter Return an owned writer that fails before changing the second target.
arguments (Output)
    writer (1, 1) function_handle
end
count = 0;
writer = @write;
    function write(path, source, lineEnding)
        % write Write the first output and inject a failure for later writes.
        count = count + 1;
        if count > 1
            error("yamada:EditorLifecycleTest:WriteFailed", "Injected second write failure.");
        end
        yamada.source.SourceWriter.write(path, source, lineEnding);
    end
end

function bytes = readThenReplace(path, change)
% readThenReplace Return the bytes of a file, then store the pending replacement in it once.
arguments (Input)
    path (1, 1) string
    change containers.Map
end
arguments (Output)
    bytes uint8
end
file = fopen(path, "rb");
bytes = fread(file, Inf, "*uint8")';
fclose(file);
if ~isempty(change("Bytes"))
    writeBytes(path, change("Bytes"));
    change("Bytes") = uint8.empty;
end
end

function writeBytes(path, bytes)
% writeBytes Replace a file with exact bytes.
arguments (Input)
    path (1, 1) string
    bytes uint8
end
file = fopen(path, "wb");
fwrite(file, bytes, "uint8");
fclose(file);
end

function choice = changeAndSave(path, bytes)
% changeAndSave Change the file while the question is open, then answer Save.
arguments (Input)
    path (1, 1) string
    bytes uint8
end
arguments (Output)
    choice (1, 1) string
end
writeBytes(path, bytes);
choice = "Save";
end

function writeOrBreak(path, source, lineEnding, broken)
% writeOrBreak Save the source, or store text that is not a class once the flag is set.
arguments (Input)
    path (1, 1) string
    source (1, 1) string
    lineEnding (1, 1) string
    broken containers.Map
end
if broken("Value"), source = "not a class"; end
yamada.source.SourceWriter.write(path, source, lineEnding);
end

function [target, source] = reloadFixture()
% reloadFixture Write a source-only application for lifecycle verification.
arguments (Output)
    target (1, 1) string
    source (1, 1) string
end
document = yamada.model.NewAppFactory.createEmpty("ReloadFixture");
document.insertComponent("uibutton", document.RootComponentId);
source = yamada.source.RoundTripGenerator().generate(document);
folder = string(tempname);
mkdir(folder);
target = fullfile(folder, "ReloadFixture.m");
yamada.source.SourceWriter.write(target, source, "CRLF");
end

function choice = recordReloadCommands(seen, choices)
% recordReloadCommands Record the reload commands' states and return the next answer.
arguments (Input)
    seen containers.Map
    choices (1, :) string
end
arguments (Output)
    choice (1, 1) string
end
seen(double(seen.Count) + 1) = reloadCommandStates();
choice = choices(double(seen.Count));
end

function states = reloadCommandStates()
% reloadCommandStates Return the enablement of the Refresh tool and the Reload Source menu item.
arguments (Output)
    states (1, 2) string
end
figure = editorFigure();
items = findall(figure, "Type", "uimenu");
item = items(startsWith(string({items.Text}), "Reload Source"));
states = [string(findall(figure, "Tag", "yamada-refresh-source").Enable) string(item.Enable)];
end

function service = lifecycleForTest(options)
% lifecycleForTest Create deterministic lifecycle callbacks from one options structure.
arguments (Input)
    options (1, 1) struct
end

defaults = struct("NewClassName", "NextApp", "OpenPath", "", ...
    "SavePath", "", "SaveAccepted", true, "UnsavedChoice", "Cancel", ...
    "FileExists", [], "ReplaceAccepted", true, "WriteSucceeds", true, ...
    "ConfirmMustNotRun", false, "ReloadChoice", "Cancel", "ExternalAccepted", false, ...
    "LoadFailures", containers.Map("KeyType", "double", "ValueType", "any"));
names = string(fieldnames(defaults));
for index = 1:numel(names)
    name = names(index);
    if ~isfield(options, name)
        options.(name) = defaults.(name);
    end
end
callbacks = struct( ...
    "RequestNewClassNameFcn", @() selectedText(options.NewClassName), ...
    "RequestOpenPathFcn", @() selectedText(options.OpenPath), ...
    "RequestSavePathFcn", @(~) selectedPath(options.SavePath, options.SaveAccepted), ...
    "ConfirmUnsavedChangesFcn", @() unsavedChoice(options), ...
    "ConfirmReloadConflictFcn", @() options.ReloadChoice, ...
    "ConfirmExternalSourceChangeFcn", @() options.ExternalAccepted, ...
    "ConfirmReplaceFcn", @(~) options.ReplaceAccepted, ...
    "FileExistsFcn", @(path) fileExistsForTest(path, options.FileExists), ...
    "WriteSourceFcn", @(path, source, lineEnding) writeForTest( ...
    path, source, lineEnding, options.WriteSucceeds), ...
    "ReportLoadFailureFcn", @(title, message) recordLoadFailure(options.LoadFailures, title, message));
service = yamada.ui.DocumentLifecycleService(callbacks);
end

function result = fileExistsForTest(path, override)
% fileExistsForTest Use real file state unless a test overrides its existence.
arguments (Input)
    path (1, 1) string
    override logical
end
arguments (Output)
    result (1, 1) logical
end
if isempty(override)
    result = isfile(path);
else
    result = override;
end
end

function cleanupTemporaryPaths(paths)
% cleanupTemporaryPaths Remove only the explicitly created test outputs.
arguments (Input)
    paths (1, :) string
end
for path = paths
    deleteTemporaryFile(path);
end
end

function [accepted, text] = selectedText(text)
% selectedText Return an accepted nonempty test dialog value.
text = string(text);
accepted = strlength(text) > 0;
end

function [accepted, path] = selectedPath(path, accepted)
% selectedPath Return the configured Save As selection result.
%   A function handle stands for the user's actions while the chooser is open.
if isa(path, "function_handle")
    path = path();
end
path = string(path);
accepted = logical(accepted);
end

function choice = unsavedChoice(options)
% unsavedChoice Return one configured unsaved-document response.
if options.ConfirmMustNotRun
    error("yamada:EditorLifecycleTest:UnexpectedConfirmation", ...
        "A clean document must not ask about unsaved changes.");
end
% A function handle stands for the user's actions while the decision is open.
if isa(options.UnsavedChoice, "function_handle")
    choice = string(options.UnsavedChoice());
else
    choice = string(options.UnsavedChoice);
end
end

function writeForTest(path, source, lineEnding, succeeds)
% writeForTest Write source or raise the configured injected failure.
if ~succeeds
    error("yamada:EditorLifecycleTest:WriteFailed", "Injected write failure.");
end
yamada.source.SourceWriter.write(path, source, lineEnding);
end

function choice = undoDuringDecision(observed)
% undoDuringDecision Choose Undo while the unsaved-changes decision is open, then cancel it.
invokeEditorMenu("Undo");
app = observed("App");
observed("HistoryIndex") = app.Document.HistoryIndex;
observed("Status") = string(findall(editorFigure(), "Tag", "yamada-status").Text);
choice = "Cancel";
end

function path = closeDuringChooser(observed, target)
% closeDuringChooser Request Close while the Save As chooser is open, then choose the target.
figure = editorFigure();
figure.CloseRequestFcn(figure, struct());
observed("ValidDuringSave") = isvalid(observed("App"));
path = target;
end

function invokeEditorMenu(text)
% invokeEditorMenu Trigger one editor menu callback by its visible text.
menus = findall(editorFigure(), "Type", "uimenu");
menu = menus(erase(string({menus.Text}), "&") == text);
assert(isscalar(menu), "yamada:EditorLifecycleTest:MissingMenu", ...
    "Expected one editor menu named ""%s"".", text);
menu.MenuSelectedFcn(menu, struct());
drawnow;
end

function addPaletteComponent(name)
% addPaletteComponent Insert a component through the real palette callback.
palette = findall(editorFigure(), "Type", "uitable");
palette = palette(arrayfun(@(candidate) any(string(candidate.ColumnName) == "Component") && ...
    any(string(candidate.ColumnName) == "Category"), palette));
row = find(string(palette.Data(:, 1)) == name, 1);
assert(~isempty(row), "yamada:EditorLifecycleTest:MissingPaletteComponent", ...
    "Expected palette component ""%s"".", name);
palette.DoubleClickedFcn(palette, struct("InteractionInformation", struct("Row", row)));
drawnow;
end

function [confirm, count] = externalPromptCounter()
% externalPromptCounter Count native prompt requests while deterministically canceling them.
arguments (Output)
    confirm (1, 1) function_handle
    count (1, 1) function_handle
end
requests = 0;
confirm = @dismiss;
count = @currentCount;

    function accepted = dismiss()
        % dismiss Record one external-source prompt and leave the document unchanged.
        requests = requests + 1;
        accepted = false;
    end

    function value = currentCount()
        % currentCount Return the number of prompt decisions requested so far.
        value = requests;
    end
end

function figure = editorFigure()
% editorFigure Return the one stable-tag editor figure.
figure = findall(0, "Type", "figure", "Tag", "yamada-editor");
assert(isscalar(figure), "yamada:EditorLifecycleTest:MissingEditor", ...
    "Expected one editor figure.");
end

function deleteIfValid(value)
% deleteIfValid Delete a still-valid editor test fixture without prompting.
if ~isempty(value) && isvalid(value)
    delete(value);
end
end

function recordLoadFailure(failures, title, message)
% recordLoadFailure Keep a reported load failure instead of showing a dialog.
arguments (Input)
    failures containers.Map
    title (1, 1) string
    message (1, 1) string
end
failures(failures.Count + 1) = [title, message];
end

function deleteTemporaryFile(path)
% deleteTemporaryFile Remove one exact temporary test file when it exists.
arguments (Input)
    path (1, 1) string
end
if isfile(path)
    delete(path);
end

% Remove the fixture folder that reloadFixture created once it holds nothing else.
folder = fileparts(path);
if startsWith(folder, string(tempdir)) && isfolder(folder) && folder ~= fileparts(string(tempname)) ...
        && numel(dir(folder)) == 2
    rmdir(folder);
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
