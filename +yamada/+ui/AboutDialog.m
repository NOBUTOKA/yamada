classdef AboutDialog < handle
    % AboutDialog Show the version, copyright, and license notices of yamada.
    %   The dialog provides the Appropriate Legal Notices that GPL-3.0 asks an
    %   interactive program to offer: a copyright notice, the absence of warranty,
    %   and the license text, together with notices of bundled libraries.
    %
    %   Example:
    %       dialog = yamada.ui.AboutDialog(yamada.ui.ProductInfo.load());

    properties (Access = private)
        Figure matlab.ui.Figure
    end

    methods
        function obj = AboutDialog(info, visible)
            % AboutDialog Create a modal window with About, License, and Third-Party tabs.
            arguments (Input)
                info (1, 1) yamada.ui.ProductInfo
                visible (1, 1) logical = true
            end
            arguments (Output)
                obj (1, 1) yamada.ui.AboutDialog
            end

            % Build the window hidden so it appears only once its content is complete.
            obj.Figure = uifigure("Name", "About yamada", "Visible", "off", ...
                "WindowStyle", "modal", "Resize", "on", "Position", [320 240 560 420], ...
                "Tag", "yamada-about", "CloseRequestFcn", @(~, ~) delete(obj));
            grid = uigridlayout(obj.Figure, [2 1], "RowHeight", {"1x", 30});
            tabs = uitabgroup(grid, "Tag", "yamada-about-tabs");

            % Summary tab: identity, copyright, no-warranty statement, and trademark notice.
            % The blank last label absorbs spare height, keeping the text together when resized.
            summary = uigridlayout(uitab(tabs, "Title", "About"), [8 1], ...
                "RowHeight", {"fit", "fit", "fit", "fit", "fit", "fit", "fit", "1x"}, "Scrollable", "on");
            uilabel(summary, "Text", info.Name, "FontWeight", "bold", "WordWrap", "on");
            uilabel(summary, "Text", "Version " + info.DisplayVersion, "Tag", "yamada-about-version");
            uilabel(summary, "Text", info.Copyright, "Tag", "yamada-about-copyright");
            uilabel(summary, "Interpreter", "html", "VerticalAlignment", "top", "Text", ...
                "File Exchange: <a href=""" + info.FileExchangeUrl + """>" + info.FileExchangeUrl + "</a><br>" + ...
                "GitHub: <a href=""" + info.ProjectUrl + """>" + info.ProjectUrl + "</a>");
            uilabel(summary, "WordWrap", "on", "Tag", "yamada-about-notice", "Text", ...
                "yamada is free software, licensed under the GNU General Public License, " + ...
                "version 3 or (at your option) any later version. It comes with ABSOLUTELY " + ...
                "NO WARRANTY. See the License tab for details.");
            % The README owns the terms of the additional permission; this summary links to them.
            permissionUrl = info.documentUrl("README.md") + "#additional-permission-for-generated-application-source";
            uilabel(summary, "WordWrap", "on", "Interpreter", "html", "Tag", "yamada-about-permission", "Text", ...
                "You may use, modify, and distribute the template text and code fragments that yamada " + ...
                "inserts when creating or editing an application under terms of your choice, subject to " + ...
                "<a href=""" + permissionUrl + """>Additional permission for generated application source</a> " + ...
                "in the README. Existing license terms for your application and any third-party code in it " + ...
                "continue to apply.");
            uilabel(summary, "Text", info.TrademarkNotice, "WordWrap", "on", ...
                "Tag", "yamada-about-trademark");
            uilabel(summary, "Text", "");

            % License tab: the full license text shipped with the distribution.
            license = uigridlayout(uitab(tabs, "Title", "License"), [1 1]);
            uitextarea(license, "Editable", "off", "Tag", "yamada-about-license", ...
                "Value", yamada.ui.AboutDialog.readText(fullfile(info.Root, "LICENSE")));

            % Third-party tab: one entry per bundled library. Their license files ship
            % with the distribution, so the tab lists notices instead of repeating texts.
            libraries = jsondecode(fileread(fullfile(info.Root, "resources", "third-party.json")));
            entries = strings(0, 1);
            for library = libraries'
                entries(end + 1, 1) = "<br><p><b>" + string(library.name) + "</b><br>" + ...
                    string(library.copyright) + "<br>Licensed under " + string(library.license) + ...
                    "<br><a href=""" + string(library.url) + """>" + string(library.url) + "</a></p>"; %#ok<AGROW>
            end
            thirdParty = uigridlayout(uitab(tabs, "Title", "Third-Party"), [2 1], ...
                "RowHeight", {"fit", "1x"}, "Scrollable", "on");
            uilabel(thirdParty, "WordWrap", "on", "Interpreter", "html", "VerticalAlignment", "top", ...
                "Tag", "yamada-about-third-party", "Text", ...
                "<p>yamada includes these libraries. Their license files are included in the distribution.</p>" + ...
                join(entries, ""));
            uilabel(thirdParty, "Text", "");

            uibutton(grid, "Text", "Close", "ButtonPushedFcn", @(~, ~) delete(obj));
            obj.Figure.Visible = matlab.lang.OnOffSwitchState(visible);
        end

        function delete(obj)
            % delete Close the dialog window with its owner object.
            if ~isempty(obj.Figure) && isvalid(obj.Figure)
                delete(obj.Figure);
            end
        end
    end

    methods (Static, Access = private)
        function lines = readText(path)
            % readText Read a bundled notice as lines for a read-only text area.
            arguments (Input)
                path (1, 1) string
            end
            arguments (Output)
                lines (:, 1) string
            end

            lines = readlines(path, "Encoding", "UTF-8");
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
