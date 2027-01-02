classdef (TestTags = {'dialog', 'fast'}) UpdateCheckTest < matlab.unittest.TestCase
    % UpdateCheckTest Verify update detection and the release notes it selects.
    %   A fake fetcher stands in for GitHub, so the tests never use the network.

    properties (Constant, Access = private)
        Changelog string = join([ ...
            "# Changelog"; ""; "For users deciding whether to update."; ""; ...
            "## 1.4.0"; ""; "- Newest change."; ""; ...
            "## 1.3.0"; ""; "### Area"; ""; "- Middle change."; ""; ...
            "## 1.2.1"; ""; "- Installed change."; ""; ...
            "## 1.2.0"; ""; "- Older change."], newline)
    end

    methods (Test)
        % Guarantee: an update lists the notes of every release newer than the running one, and only those.
        % Failure mode: a user skipping releases misses intermediate changes, or sees notes of the version already installed.
        function availableUpdateCollectsAllNewerSections(testCase)
            % availableUpdateCollectsAllNewerSections Gather sections between running and latest versions.
            info = testCase.installedInfo("1.2.1");
            result = yamada.ui.UpdateCheck.run(info, testCase.fetcher("v1.4.0", true));
            testCase.verifyEqual(result.Status, "available");
            testCase.verifyEqual(result.LatestVersion, "1.4.0");
            testCase.verifyEqual(result.Notes(1), "## 1.4.0");
            testCase.verifyTrue(any(result.Notes == "- Middle change."));
            testCase.verifyFalse(any(contains(result.Notes, ["Installed change", "Older change", "deciding"])));
            testCase.verifyNotEqual(result.Notes(end), "");
        end

        % Guarantee: the check reports the latest version, an unreachable server, and a missing CHANGELOG distinctly.
        % Failure mode: a network failure reads as "latest version", or a missing CHANGELOG hides an available update.
        function outcomesStayDistinctOnPartialFailure(testCase)
            % outcomesStayDistinctOnPartialFailure Separate current, failed, and note-less outcomes.
            info = testCase.installedInfo("1.4.0");
            result = yamada.ui.UpdateCheck.run(info, testCase.fetcher("v1.4.0", true));
            testCase.verifyEqual(result.Status, "current");
            testCase.verifyEmpty(result.Notes);

            result = yamada.ui.UpdateCheck.run(info, @(~, ~) error("test:offline", "Offline"));
            testCase.verifyEqual(result.Status, "failed");
            testCase.verifyEqual(result.ReleaseUrl, "");

            info = testCase.installedInfo("1.2.1");
            result = yamada.ui.UpdateCheck.run(info, testCase.fetcher("v1.4.0", false));
            testCase.verifyEqual(result.Status, "available");
            testCase.verifyEmpty(result.Notes);
            testCase.verifyNotEqual(result.ReleaseUrl, "");
        end
    end

    methods (Access = private)
        function info = installedInfo(testCase, version)
            % installedInfo Create an installed distribution root reporting one version.
            arguments (Input)
                testCase (1, 1) UpdateCheckTest
                version (1, 1) string
            end
            arguments (Output)
                info (1, 1) yamada.ui.ProductInfo
            end

            root = string(testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder);
            mkdir(fullfile(root, "resources"));
            source = fullfile(fileparts(fileparts(fileparts(mfilename("fullpath")))), "resources", "toolbox.json");
            metadata = jsondecode(fileread(source));
            metadata.version = char(version);
            writelines(string(jsonencode(metadata)), fullfile(root, "resources", "toolbox.json"));
            info = yamada.ui.ProductInfo.load(root);
        end

        function fcn = fetcher(testCase, tag, hasChangelog)
            % fetcher Fake GitHub responses for one latest release.
            arguments (Input)
                testCase (1, 1) UpdateCheckTest
                tag (1, 1) string
                hasChangelog (1, 1) logical
            end
            arguments (Output)
                fcn (1, 1) function_handle
            end

            changelog = testCase.Changelog;
            fcn = @respond;

            function value = respond(url, format)
                % respond Return release JSON or CHANGELOG text for a requested URL.
                if format == "json"
                    value = struct("tag_name", char(tag), ...
                        "html_url", "https://github.com/example/yamada/releases/tag/" + tag);
                elseif hasChangelog && endsWith(url, "/" + tag + "/CHANGELOG.md")
                    value = char(changelog);
                else
                    error("test:notFound", "Not found: %s", url);
                end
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
