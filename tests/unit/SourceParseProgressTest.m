classdef (TestTags = {'ui', 'parser'}) SourceParseProgressTest < matlab.unittest.TestCase
    % SourceParseProgressTest Verify editor-owned parsing notifications.
    %   Notifications close on every exit, and a document's parses reach only the
    %   editor that follows that document.

    properties (Access = private)
        Counts double = [0 0]
        LastDialog matlab.ui.dialog.ProgressDialog = matlab.ui.dialog.ProgressDialog.empty
    end

    methods (Test)
        % Guarantee: a notification the editor shows closes on success and on errors, and never opens in a hidden editor.
        % Failure mode: an exception leaves a modal notification open over the editor, or a hidden programmatic editor opens one.
        function shownNotificationClosesOnEveryExit(testCase)
            % shownNotificationClosesOnEveryExit Release the notification through its cleanup.
            parent = uifigure("Visible", "on", "Position", [100 100 320 200]); cleanup = onCleanup(@() delete(parent));
            display = yamada.source.SourceParseProgress(parent);
            displayCleanup = onCleanup(@() delete(display));
            shown = display.show("Saving", "Validating source...");
            testCase.verifyNotEmpty(display.Dialog);
            testCase.verifyEqual(string(display.Dialog.Message), "Validating source...");
            clear shown
            testCase.verifyEmpty(display.Dialog);
            testCase.verifyError(@() SourceParseProgressTest.failWhileShown(display), "SourceParseProgressTest:Expected");
            testCase.verifyEmpty(display.Dialog);
            parent.Visible = "off";
            shown = display.show("Loading", "Loading source..."); %#ok<NASGU>
            testCase.verifyEmpty(display.Dialog);
        end

        % Guarantee: a notification that fails while it opens is closed, and the next one can open.
        % Failure mode: an error or Ctrl+C after the dialog is created, but before show returns its cleanup, leaves a modal dialog over the editor.
        function failedOpeningClosesNotification(testCase)
            % failedOpeningClosesNotification Raise an error from the drawing step that shows the dialog.
            parent = uifigure("Visible", "on", "Position", [100 100 320 200]); cleanup = onCleanup(@() delete(parent));
            display = yamada.source.SourceParseProgress(parent);
            displayCleanup = onCleanup(@() delete(display));
            listener = addlistener(display, "Started", @(~, ~) testCase.capture(display, 1)); %#ok<NASGU>

            % Shadow drawnow so that only the call made by the notification fails.
            testCase.applyFixture(matlab.unittest.fixtures.SuppressedWarningsFixture("MATLAB:dispatcher:nameConflict"));
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            writelines(["function drawnow(varargin)", ...
                "stack = dbstack;", ...
                "if numel(stack) > 1 && startsWith(stack(2).name, ""SourceParseProgress."")", ...
                "    error(""SourceParseProgressTest:Drawing"", ""Expected drawing failure."");", ...
                "end", ...
                "builtin(""drawnow"", varargin{:});", ...
                "end"], fullfile(folder, "drawnow.m"));
            shadow = matlab.unittest.fixtures.PathFixture(folder);
            shadow.setup();
            shadowCleanup = onCleanup(@() shadow.teardown());
            testCase.verifyError(@() display.show("Loading", "Loading source..."), "SourceParseProgressTest:Drawing");
            testCase.verifyEqual(testCase.Counts(1), 1);
            testCase.verifyEmpty(display.Dialog);
            % The owner drops its reference before closing, so check the dialog itself.
            testCase.assertNotEmpty(testCase.LastDialog);
            testCase.verifyFalse(isvalid(testCase.LastDialog));

            % The failed opening must not block the next notification.
            clear shadowCleanup
            shown = display.show("Loading", "Loading source..."); %#ok<NASGU>
            testCase.verifyNotEmpty(display.Dialog);
        end

        % Guarantee: parses run by a document's commands notify only the editor that follows that document, and close afterwards.
        % Failure mode: one editor's parse opens a notification in another editor, or the notification stays open after the command.
        function documentParsesReachOnlyTheFollowingEditor(testCase)
            % documentParsesReachOnlyTheFollowingEditor Rename on save reparses one document under two editors.
            root = fileparts(fileparts(mfilename("fullpath")));
            source = string(fileread(fullfile(root, "fixtures", "SmallPreviewFixtureApp.m")));
            first = yamada.source.AppSourceParser.parseText(source);
            second = yamada.source.AppSourceParser.parseText(source);
            parents = [uifigure("Visible", "on", "Position", [100 100 320 200]), ...
                uifigure("Visible", "on", "Position", [450 100 320 200])];
            cleanup = onCleanup(@() delete(parents));
            displays = [yamada.source.SourceParseProgress(parents(1)), yamada.source.SourceParseProgress(parents(2))];
            displayCleanup = onCleanup(@() delete(displays));
            displays(1).follow(first.ParseNotice);
            displays(2).follow(second.ParseNotice);
            listeners = [addlistener(displays(1), "Started", @(~, ~) testCase.capture(displays(1), 1)), ...
                addlistener(displays(2), "Started", @(~, ~) testCase.capture(displays(2), 2))]; %#ok<NASGU>

            % Saving under a new class name makes the document reparse its rebased source.
            renamed = yamada.source.AppClassIdentityRewriter.rewrite(first.CurrentText, "RenamedProgressApp");
            checkpoint = yamada.model.SavedSourceCheckpoint(first, renamed, "RenamedProgressApp.m");
            first.confirmSavedSource(checkpoint);
            testCase.verifyGreaterThan(testCase.Counts(1), 0);
            testCase.verifyEqual(testCase.Counts(2), 0);
            testCase.verifyEmpty(displays(1).Dialog);
        end
    end

    methods (Access = private)
        function capture(testCase, display, index)
            % capture Count notifications and keep the latest dialog while the synchronous parse is active.
            arguments (Input)
                testCase (1, 1) SourceParseProgressTest
                display (1, 1) yamada.source.SourceParseProgress
                index (1, 1) double
            end
            testCase.assertTrue(isvalid(display.Dialog));
            testCase.Counts(index) = testCase.Counts(index) + 1;
            testCase.LastDialog = display.Dialog;
        end
    end

    methods (Static, Access = private)
        function failWhileShown(display)
            % failWhileShown Raise an error while a notification is shown.
            arguments (Input)
                display (1, 1) yamada.source.SourceParseProgress
            end
            shown = display.show("Loading", "Loading source..."); %#ok<NASGU>
            error("SourceParseProgressTest:Expected", "Expected failure while the notification is shown.");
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
