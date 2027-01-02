classdef UpdateDialog < handle
    % UpdateDialog Report the result of an update check and the newer release notes.
    %   The dialog shows the outcome message, the CHANGELOG sections of newer
    %   releases as plain Markdown text, and a button to the release page, where
    %   users download and verify the Toolbox themselves.
    %
    %   Example:
    %       info = yamada.ui.ProductInfo.load();
    %       dialog = yamada.ui.UpdateDialog(yamada.ui.UpdateCheck.run(info));

    properties (Access = private)
        Figure matlab.ui.Figure
    end

    methods
        function obj = UpdateDialog(result, visible, openFcn)
            % UpdateDialog Create a modal window describing one update check result.
            arguments (Input)
                result (1, 1) yamada.ui.UpdateCheck
                visible (1, 1) logical = true
                openFcn (1, 1) function_handle = @(url) web(url, "-browser")
            end
            arguments (Output)
                obj (1, 1) yamada.ui.UpdateDialog
            end

            % Size the window for release notes only when there are notes to read.
            hasNotes = ~isempty(result.Notes);
            height = 140 + 300 * hasNotes;
            obj.Figure = uifigure("Name", "Check for Updates", "Visible", "off", ...
                "WindowStyle", "modal", "Resize", "on", "Position", [340 240 560 height], ...
                "Tag", "yamada-update", "CloseRequestFcn", @(~, ~) delete(obj));
            rows = {"fit", "1x", 30};
            if ~hasNotes
                rows = {"1x", 0, 30};
            end
            grid = uigridlayout(obj.Figure, [3 1], "RowHeight", rows);
            uilabel(grid, "Text", result.Message, "WordWrap", "on", "Tag", "yamada-update-message");

            % Release notes stay plain Markdown; File Exchange may lag the release page.
            notes = uitextarea(grid, "Editable", "off", "Tag", "yamada-update-notes", "Visible", hasNotes);
            if hasNotes
                notes.Value = [result.Notes; ""; ...
                    "If Add-On Manager does not offer this version yet, install the .mltbx from the release page."];
            end

            % Offer the release page whenever the check found a release.
            buttons = uigridlayout(grid, [1 3], "ColumnWidth", {"1x", "fit", 100}, "Padding", [0 0 0 0]);
            uilabel(buttons, "Text", "");
            if result.ReleaseUrl ~= ""
                url = result.ReleaseUrl;
                uibutton(buttons, "Text", "Open Release Page", "Tag", "yamada-update-release", ...
                    "ButtonPushedFcn", @(~, ~) openFcn(url));
            else
                uilabel(buttons, "Text", "");
            end
            uibutton(buttons, "Text", "Close", "ButtonPushedFcn", @(~, ~) delete(obj));
            obj.Figure.Visible = matlab.lang.OnOffSwitchState(visible);
        end

        function delete(obj)
            % delete Close the dialog window with its owner object.
            if ~isempty(obj.Figure) && isvalid(obj.Figure)
                delete(obj.Figure);
            end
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
