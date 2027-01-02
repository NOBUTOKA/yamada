classdef (TestTags = {'preview', 'ui'}) PreviewLayoutStabilizationTest < matlab.unittest.TestCase
    % PreviewLayoutStabilizationTest Verify request isolation and real fit-layout completion.
    properties (TestParameter)
        % Widget - Native asynchronous and nested-container geometry under test.
        Widget = {"table", "axes", "html", "tabs"}
    end
    methods (Test)
        % Guarantee: each layout wait completes only on its own reply, once.
        % Failure mode: a stale or late reply from an earlier request completes a new wait before layout settles.
        function matchingReplyCompletesOnlyOnce(testCase)
            % matchingReplyCompletesOnlyOnce Reject stale tokens and retain the first matching response.
            reply = yamada.ui.layoutwait.FigureLayoutWaitReply("current");
            reply.accept(struct("token", "obsolete"));
            testCase.verifyFalse(reply.Done);
            reply.accept(struct("token", "current", "value", 1));
            reply.accept(struct("token", "current", "value", 2));
            reply.expire();
            testCase.verifyTrue(reply.Done);
            testCase.verifyEqual(reply.Data.value, 1);
        end

        function expiredReplyCannotBeReplaced(testCase)
            % expiredReplyCannotBeReplaced Ignore a native response that arrives after request expiry.
            reply = yamada.ui.layoutwait.FigureLayoutWaitReply("expired");
            reply.expire();
            expected = reply.Data;
            reply.accept(struct("token", "expired", "value", 1));
            testCase.verifyTrue(reply.Done);
            testCase.verifyEqual(reply.Data, expected);
            testCase.verifyTrue(isfield(expected, "error"));
        end

        % Guarantee: layout waits return only after native layout, including throttled relayouts, has settled.
        % Failure mode: geometry is measured before fit tracks or asynchronous widgets settle, or the wait falls back to polling or image capture.
        function mixedWidgetLayoutsSettleBeforeMeasurement(testCase, Widget)
            % mixedWidgetLayoutsSettleBeforeMeasurement Check fit content, resize, and native asynchronous widgets.
            figure = yamada.ui.createEditorFigure("Visible", "on", "Position", [100 100 500 400]);
            cleanup = onCleanup(@() delete(figure));
            canvas = uipanel(figure, "BorderType", "none", "AutoResizeChildren", "off", ...
                "Position", [1 1 500 400]);
            grid = uigridlayout(canvas, [2 1], "RowHeight", {"fit", "1x"});
            label = uilabel(grid, "Text", "Initial");
            switch Widget
                case "table"
                    target = uitable(grid, "Data", ones(2, 3));
                case "axes"
                    target = uiaxes(grid);
                case "html"
                    target = uihtml(grid);
                case "tabs"
                    target = uitabgroup(grid);
                    uitab(target, "Title", "First");
                    tab = uitab(target, "Title", "Second");
                    panel = uipanel(tab, "Units", "normalized", "Position", [0.1 0.1 0.8 0.8]);
                    nested = uilabel(panel, "Position", [10 10 160 40]);
            end
            drawnow;
            canvas.Position(3:4) = [600 500];
            label.Text = ["A larger first line"; "Second line"];
            label.FontSize = 26;
            if Widget == "table", target.Data = ones(12, 5); end
            if Widget == "axes", target.FontSize = 24; ylabel(target, "Changed axis label"); end
            if Widget == "tabs", target.SelectedTab = tab; nested.FontSize = 24; end
            drawnow;
            yamada.ui.waitForPreviewLayout(figure, grid);
            drawnow;
            immediate = [label.Position target.Position];
            if Widget == "tabs", immediate = [immediate getpixelposition(nested, true)]; end
            if isprop(target, "OuterPosition"), immediate = [immediate target.OuterPosition]; end
            pause(0.3); drawnow;
            later = [label.Position target.Position];
            if Widget == "tabs", later = [later getpixelposition(nested, true)]; end
            if isprop(target, "OuterPosition"), later = [later target.OuterPosition]; end
            testCase.verifyEqual(later, immediate, "AbsTol", 1e-8);
        end

        function repeatedWaitObservesResizeBurst(testCase)
            % repeatedWaitObservesResizeBurst Await a throttled trailing relayout in a later wait on one figure.
            %   A resize inside the Grid Layout throttle window defers the
            %   relayout to the trailing call, which only the quiet period
            %   observes; this fails when no container controller is hooked.
            figure = yamada.ui.createEditorFigure("Visible", "on", "Position", [100 100 500 400]);
            cleanup = onCleanup(@() delete(figure));
            canvas = uipanel(figure, "BorderType", "none", "AutoResizeChildren", "off", ...
                "Position", [1 1 500 400]);
            grid = uigridlayout(canvas, [2 1], "RowHeight", {"fit", "1x"});
            label = uilabel(grid, "Text", "Initial");
            target = uitabgroup(grid);
            uitab(target, "Title", "First");
            drawnow;
            first = yamada.ui.waitForPreviewLayout(figure, grid);
            testCase.verifyGreaterThan(first.hooked, 0);
            pause(0.5); drawnow;
            % The first resize opens the throttle window and the second lands inside it.
            canvas.Position(3:4) = [550 450];
            drawnow; pause(0.05);
            canvas.Position(3:4) = [600 500];
            label.FontSize = 26;
            drawnow;
            second = yamada.ui.waitForPreviewLayout(figure, grid);
            drawnow;
            immediate = [label.Position target.Position];
            pause(0.3); drawnow;
            testCase.verifyEqual([label.Position target.Position], immediate, "AbsTol", 1e-8);
            testCase.verifyGreaterThan(second.watched, 0);
            testCase.verifyTrue(second.quieted);
        end

        function fitLayoutCompletesWithoutImageCaptureOrPolling(testCase)
            % fitLayoutCompletesWithoutImageCaptureOrPolling Compare acknowledged geometry with a later independent read.
            figure = yamada.ui.createEditorFigure("Visible", "on", "Position", [100 100 500 400]);
            cleanup = onCleanup(@() delete(figure));
            grid = uigridlayout(figure, [2 1], "RowHeight", {"fit", "1x"});
            label = uilabel(grid, "Text", "Initial");
            uieditfield(grid, "numeric");
            drawnow;
            label.FontSize = 28;
            label.Text = ["First line"; "Second line"];
            drawnow;
            before = timerfindall();
            response = yamada.ui.waitForPreviewLayout(figure, grid);
            drawnow;
            immediate = label.Position;
            pause(0.2); drawnow;
            testCase.verifyEqual(label.Position, immediate, "AbsTol", 1e-8);
            testCase.verifyTrue(response.framed);
            testCase.verifyEqual(numel(timerfindall()), numel(before));
        end

        function editorFigureProvidesLayoutWaitWindow(testCase)
            % editorFigureProvidesLayoutWaitWindow Run the wait in an editor figure of the current session.
            %   Under matlab -batch every uifigure has its own window; run this
            %   file from a desktop session to check the R2025a+ desktop host.
            figure = yamada.ui.createEditorFigure("Visible", "on", "Position", [100 100 500 400]);
            cleanup = onCleanup(@() delete(figure));
            grid = uigridlayout(figure, [1 1]);
            uilabel(grid, "Text", "Label");
            drawnow;
            response = yamada.ui.waitForPreviewLayout(figure, grid);
            testCase.verifyGreaterThan(response.watched, 0);
            testCase.verifyTrue(response.quieted);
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
