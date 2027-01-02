classdef (TestTags = {'dialog', 'fast'}) ProductInfoTest < matlab.unittest.TestCase
    % ProductInfoTest Verify the version identity shown in About and used by Help links.
    %   Temporary distribution roots stand in for installed Toolboxes and for
    %   Git checkouts in the layouts that Git writes.

    properties (Constant, Access = private)
        Hash string = "0123456789abcdef0123456789abcdef01234567"
    end

    methods (Test)
        % Guarantee: an installed copy shows its release version and links documents at its release tag.
        % Failure mode: Help opens documents of a newer main branch that describe features the installed version lacks.
        function installedCopyUsesReleaseTag(testCase)
            % installedCopyUsesReleaseTag Treat a root without Git metadata as an installed Toolbox.
            root = testCase.distributionRoot();
            info = yamada.ui.ProductInfo.load(root);
            version = info.Version;
            testCase.verifyFalse(info.IsDevelopment);
            testCase.verifyEqual(info.DisplayVersion, version);
            testCase.verifyEqual(info.documentUrl("README.md"), ...
                info.ProjectUrl + "/blob/v" + version + "/README.md");
        end

        % Guarantee: a development checkout shows the commit it runs from in every layout Git writes, and links main.
        % Failure mode: a worktree or packed ref reads as unknown, About crashes, or Help opens a commit missing from GitHub.
        function checkoutResolvesCommitInGitLayouts(testCase)
            % checkoutResolvesCommitInGitLayouts Read loose, packed, worktree, and detached HEADs.
            hash = testCase.Hash;
            layouts = ["loose", "packed", "worktree", "detached"];
            for layout = layouts
                root = testCase.distributionRoot();
                testCase.writeGitLayout(root, layout, hash);
                info = yamada.ui.ProductInfo.load(root);
                testCase.verifyTrue(info.IsDevelopment, layout);
                testCase.verifyEqual(info.DisplayVersion, info.Version + "+dev (01234567)", layout);
                testCase.verifyEqual(info.documentUrl("README.md"), ...
                    info.ProjectUrl + "/blob/main/README.md", layout);
            end

            % An unreadable checkout still reads as development.
            root = testCase.distributionRoot();
            mkdir(fullfile(root, ".git"));
            info = yamada.ui.ProductInfo.load(root);
            testCase.verifyEqual(info.DisplayVersion, info.Version + "+dev");
            testCase.verifySubstring(info.documentUrl("README.md"), "/blob/main/");
        end
    end

    methods (Access = private)
        function root = distributionRoot(testCase)
            % distributionRoot Create a temporary root holding the real release metadata.
            arguments (Input)
                testCase (1, 1) ProductInfoTest
            end
            arguments (Output)
                root (1, 1) string
            end

            root = string(testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder);
            mkdir(fullfile(root, "resources"));
            source = fullfile(fileparts(fileparts(fileparts(mfilename("fullpath")))), "resources", "toolbox.json");
            copyfile(source, fullfile(root, "resources", "toolbox.json"));
        end

        function writeGitLayout(testCase, root, layout, hash)
            % writeGitLayout Write the Git files of one checkout layout below root.
            arguments (Input)
                testCase (1, 1) ProductInfoTest %#ok<INUSA>
                root (1, 1) string
                layout (1, 1) string
                hash (1, 1) string
            end

            ref = "refs/heads/feature/example";
            switch layout
                case "loose"
                    gitDir = fullfile(root, ".git");
                    writeFile(fullfile(gitDir, "HEAD"), "ref: " + ref);
                    writeFile(fullfile(gitDir, ref), hash);
                case "packed"
                    gitDir = fullfile(root, ".git");
                    writeFile(fullfile(gitDir, "HEAD"), "ref: " + ref);
                    writeFile(fullfile(gitDir, "packed-refs"), "# pack-refs with: peeled fully-peeled sorted" + ...
                        newline + hash + " " + ref);
                case "worktree"
                    % Git writes a relative commondir and an absolute gitdir pointer.
                    common = fullfile(root, "main-repository", ".git");
                    gitDir = fullfile(common, "worktrees", "example");
                    writeFile(fullfile(root, ".git"), "gitdir: " + gitDir);
                    writeFile(fullfile(gitDir, "commondir"), "../..");
                    writeFile(fullfile(gitDir, "HEAD"), "ref: " + ref);
                    writeFile(fullfile(common, ref), hash);
                case "detached"
                    writeFile(fullfile(root, ".git", "HEAD"), hash);
            end
        end
    end
end

function writeFile(path, text)
% writeFile Write one Git metadata file, creating its folder.
arguments (Input)
    path (1, 1) string
    text (1, 1) string
end

folder = fileparts(path);
if ~isfolder(folder)
    mkdir(folder);
end
writelines(text, path);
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
