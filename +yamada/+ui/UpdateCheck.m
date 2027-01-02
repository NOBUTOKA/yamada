classdef UpdateCheck
    % UpdateCheck Compare the running version with the latest GitHub release.
    %   UpdateCheck asks GitHub, the source that File Exchange mirrors, for the
    %   latest release and collects the CHANGELOG sections newer than the running
    %   version. It only reads public data and never installs anything.
    %
    %   Example:
    %       result = yamada.ui.UpdateCheck.run(yamada.ui.ProductInfo.load());
    %       disp(result.Message)

    properties (SetAccess = private)
        % Status Outcome: "available", "current", "development", or "failed".
        Status string = "failed"
        % LatestVersion Version of the latest release, or "" when unknown.
        LatestVersion string = ""
        % ReleaseUrl Web page of the latest release, or "" when unknown.
        ReleaseUrl string = ""
        % Notes CHANGELOG lines of the releases newer than the running version.
        Notes string = strings(0, 1)
        % Message Sentence that summarizes the outcome for users.
        Message string = ""
    end

    methods (Static)
        function result = run(info, fetchFcn)
            % run Query the latest release and describe how it relates to info.
            %   fetchFcn(url, format) returns a decoded JSON struct for format
            %   "json" and text for "text"; it errors when the request fails.
            arguments (Input)
                info (1, 1) yamada.ui.ProductInfo
                fetchFcn (1, 1) function_handle = @yamada.ui.UpdateCheck.fetch
            end
            arguments (Output)
                result (1, 1) yamada.ui.UpdateCheck
            end

            % Read the latest release; any failure leaves a readable message.
            result = yamada.ui.UpdateCheck();
            repository = extractAfter(info.ProjectUrl, "https://github.com/");
            try
                release = fetchFcn("https://api.github.com/repos/" + repository + "/releases/latest", "json");
                tag = string(release.tag_name);
                latest = yamada.ui.UpdateCheck.versionOfTag(tag);
                result.ReleaseUrl = string(release.html_url);
            catch
                result.Message = "Could not check for updates. Check your network connection and try again.";
                return
            end
            result.LatestVersion = latest;

            % A checkout is ahead of or between releases, so only report the release.
            if info.IsDevelopment
                result.Status = "development";
                result.Message = "This is a development version (" + info.DisplayVersion + ...
                    "). The latest release is " + latest + ".";
                return
            end
            if yamada.ui.UpdateCheck.compareVersions(latest, info.Version) <= 0
                result.Status = "current";
                result.Message = "yamada " + info.Version + " is the latest version.";
                return
            end
            result.Status = "available";
            result.Message = "yamada " + latest + " is available. You have " + info.Version + ".";

            % Notes are optional: a missing CHANGELOG still reports the update.
            try
                changelog = string(fetchFcn("https://raw.githubusercontent.com/" + repository + ...
                    "/" + tag + "/CHANGELOG.md", "text"));
                result.Notes = yamada.ui.UpdateCheck.newerSections( ...
                    splitlines(changelog), info.Version, latest);
            catch
                result.Notes = strings(0, 1);
            end
        end
    end

    methods (Static, Access = private)
        function value = fetch(url, format)
            % fetch Read one public web resource with a bounded wait.
            arguments (Input)
                url (1, 1) string
                format (1, 1) string
            end
            arguments (Output)
                value
            end

            options = weboptions("Timeout", 10, "ContentType", format);
            value = webread(url, options);
        end

        function version = versionOfTag(tag)
            % versionOfTag Read major.minor.patch from a v<version> release tag.
            arguments (Input)
                tag (1, 1) string
            end
            arguments (Output)
                version (1, 1) string
            end

            version = extractAfter(tag, 1);
            if ~startsWith(tag, "v") || isempty(regexp(version, "^\d+\.\d+\.\d+$", "once"))
                error("yamada:UpdateCheck:Tag", "Unexpected release tag %s.", tag);
            end
        end

        function order = compareVersions(left, right)
            % compareVersions Return the sign of left minus right in release order.
            arguments (Input)
                left (1, 1) string
                right (1, 1) string
            end
            arguments (Output)
                order (1, 1) double
            end

            difference = double(split(left, ".")) - double(split(right, "."));
            order = sign(difference(find(difference, 1)));
            if isempty(order)
                order = 0;
            end
        end

        function notes = newerSections(lines, current, latest)
            % newerSections Keep the "## <version>" sections after current up to latest.
            arguments (Input)
                lines (:, 1) string
                current (1, 1) string
                latest (1, 1) string
            end
            arguments (Output)
                notes (:, 1) string
            end

            % Each release heading switches inclusion for the lines below it.
            keep = false(size(lines));
            include = false;
            for index = 1:numel(lines)
                heading = regexp(lines(index), "^## (\d+\.\d+\.\d+)\s*$", "tokens", "once");
                if ~isempty(heading)
                    version = string(heading{1});
                    include = yamada.ui.UpdateCheck.compareVersions(version, current) > 0 && ...
                        yamada.ui.UpdateCheck.compareVersions(version, latest) <= 0;
                elseif startsWith(lines(index), "# ") || startsWith(lines(index), "## ")
                    include = false;
                end
                keep(index) = include;
            end
            notes = strip(lines(keep), "right");
            while ~isempty(notes) && notes(end) == ""
                notes(end) = [];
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
