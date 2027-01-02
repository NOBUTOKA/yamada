classdef (TestTags = {'packaging', 'lifecycle', 'ui'}) ToolboxPackagingTest < matlab.unittest.TestCase
    % ToolboxPackagingTest Verify shipped inputs and generated Toolbox registration.
    %   A real package build checks archive bytes and native metadata instead of
    %   asserting only the settings passed to the packaging function. The build
    %   uses a fixed source identity, so these checks do not depend on Git; the
    %   Git provenance itself belongs to buildYamadaToolbox and the release gate.

    properties (Constant, Access = private)
        SourceCommit = string(repmat('0', 1, 40))
        % PackagerEntries Archive payload files that the packager generates itself.
        %   R2026b adds the MATLAB package metadata files to every Toolbox.
        PackagerEntries = ["resources/extensions.json", "resources/mpackage.json"]
    end

    properties (Access = private)
        ProjectRoot string
        Artifacts struct
        Metadata struct
        Files string
        ExtractedRoot string
    end

    methods (TestClassSetup)
        function buildCandidate(testCase)
            % buildCandidate Build one isolated archive for all distribution contract checks.
            testCase.ProjectRoot = string(fileparts(fileparts(fileparts(mfilename("fullpath")))));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(testCase.ProjectRoot, "dev", "release")));
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            [testCase.Files, testCase.Metadata] = yamadaToolboxFiles(testCase.ProjectRoot);
            % Packages are built only on the maximum release target; other releases cannot check them.
            try
                testCase.Artifacts = packageYamadaToolbox(fullfile(string(folder.Folder), "candidate"), ...
                    @() testCase.fixedSource());
            catch exception
                if exception.identifier ~= "yamada:Release:UnsupportedBuildHost", rethrow(exception); end
                testCase.assumeFail(string(exception.message));
            end
            testCase.ExtractedRoot = fullfile(string(folder.Folder), "extracted");
            unzip(testCase.Artifacts.toolbox, testCase.ExtractedRoot);
        end
    end

    methods (Test)
        function payloadMatchesSelectedSourceExactly(testCase)
            % payloadMatchesSelectedSourceExactly Reject undeclared or changed archive payload files.
            % Guarantee: the Toolbox contains exactly the declared source files, unmodified.
            % Failure mode: tests, development files, or local changes are shipped, or a required file is missing.
            entries = dir(fullfile(testCase.ExtractedRoot, "fsroot", "**", "*"));
            entries = entries(~[entries.isdir]);
            payloadRoot = fullfile(testCase.ExtractedRoot, "fsroot");
            actual = replace(string(fullfile({entries.folder}, {entries.name})), "\", "/");
            actual = extractAfter(actual, strlength(payloadRoot) + 1);
            relative = replace(extractAfter(testCase.Files, strlength(testCase.ProjectRoot) + 1), "\", "/");
            testCase.verifyFalse(any(ismember(testCase.PackagerEntries, relative)));
            generated = intersect(actual(:), testCase.PackagerEntries(:));
            testCase.verifyEqual(sort(actual(:)), sort([relative; "DesktopToolset.xml"; generated]));
            % Ship exactly the layout wait runtime and license under the subtree path.
            prefix = "+yamada/+ui/+layoutwait/";
            layoutWaitFiles = prefix + ["FigureLayoutWaitReply.m"; "LICENSE"; ...
                "waitForFigureLayout.js"; "waitForFigureLayout.m"];
            testCase.verifyEqual(sort(reshape(actual(startsWith(actual, prefix)), [], 1)), sort(layoutWaitFiles));
            % The About dialog tells users that each bundled library ships its license.
            testCase.verifyTrue(ismember("external/omal/LICENSE", actual));
            for filePath = testCase.Files'
                name = extractAfter(filePath, strlength(testCase.ProjectRoot) + 1);
                shipped = fullfile(payloadRoot, name);
                testCase.verifyEqual(readBytes(shipped), readBytes(filePath), name);
            end
            testCase.verifyFalse(any(startsWith(actual, ["tests/", "dev/", ".git/", "testResults/", "build/"])));
        end

        function metadataAndGalleryDescribeTheSupportedRelease(testCase)
            % metadataAndGalleryDescribeTheSupportedRelease Check installed identity and no-output launch metadata.
            % Guarantee: packaged metadata and gallery entries match the project metadata and supported release range.
            % Failure mode: a stale version, release range, or local path is shipped in the Toolbox, or its MATLAB path misses a source folder such as external/omal.
            root = testCase.ExtractedRoot;
            core = string(fileread(fullfile(root, "metadata", "coreProperties.xml")));
            addon = string(fileread(fullfile(root, "metadata", "addonProperties.xml")));
            requirements = string(fileread(fullfile(root, "metadata", "systemRequirements.xml")));
            paths = string(fileread(fullfile(root, "metadata", "configuration.xml")));
            gallery = string(fileread(fullfile(root, "fsroot", "DesktopToolset.xml")));
            package = jsondecode(fileread(fullfile(root, "fsroot", "resources", "mpackage.json")));
            testCase.verifyEqual(string(package.name), "yamada");
            testCase.verifyEqual(string(package.readme), "doc/PACKAGE_OVERVIEW.md");
            testCase.verifyNotEmpty(package.tags);
            testCase.verifyEqual(sort(string(package.tags(:))), sort(string(testCase.Metadata.tags(:))));
            testCase.verifyEqual(string(package.displayName), string(testCase.Metadata.name));
            testCase.verifyEqual(string(package.id), string(testCase.Metadata.identifier));
            testCase.verifySubstring(core, "<cp:version>" + testCase.Metadata.version + "</cp:version>");
            testCase.verifySubstring(addon, string(testCase.Metadata.identifier));
            testCase.verifySubstring(requirements, 'MATLABOnline="false" linux="false" mac="false" win="true"');
            testCase.verifySubstring(requirements, "end=""" + testCase.Metadata.maximumMatlabRelease + """ start=""" + testCase.Metadata.minimumMatlabRelease + """");
            % The packager writes the root as "/" alone and as an empty entry beside other folders.
            testCase.verifyTrue(contains(paths, "<matlabPath>/</matlabPath>") || contains(paths, "<matlabPath></matlabPath>"));
            testCase.verifySubstring(paths, "<matlabPath>/external/omal</matlabPath>");
            testCase.verifySubstring(gallery, '<callback>yamada</callback>');
            testCase.verifySubstring(gallery, 'label="yamada"');
            testCase.verifyFalse(contains(core + addon + requirements + paths + gallery, testCase.ProjectRoot));
        end

        function manifestAndChecksumMatchActualArtifact(testCase)
            % manifestAndChecksumMatchActualArtifact Check independent SHA-256 and immutable candidate output.
            % Guarantee: the manifest and checksum describe the actual artifact, and existing output is never overwritten.
            % Failure mode: a release publishes a checksum or source commit that does not match the built Toolbox.
            manifest = jsondecode(fileread(testCase.Artifacts.manifest));
            testCase.verifyEqual(string(manifest.sourceCommit), testCase.SourceCommit);
            testCase.verifyFalse(manifest.sourceDirty);
            bytes = readBytes(testCase.Artifacts.toolbox);
            digest = System.Security.Cryptography.SHA256.Create();
            digestCleanup = onCleanup(@() digest.Dispose());
            hash = uint8(digest.ComputeHash(NET.convertArray(bytes, "System.Byte")));
            expected = lower(string(reshape(dec2hex(hash, 2)', 1, [])));
            testCase.verifyEqual(string(manifest.toolboxSha256), expected);
            testCase.verifyEqual(numel(manifest.files), numel(testCase.Files));
            testCase.verifyEqual(testCase.Artifacts.checksums, testCase.Artifacts.toolbox + ".sha256");
            checksums = strip(string(fileread(testCase.Artifacts.checksums)));
            testCase.verifyEqual(checksums, expected + "  yamada-" + testCase.Metadata.version + ".mltbx");
            testCase.verifyError(@() packageYamadaToolbox(fileparts(testCase.Artifacts.toolbox), ...
                @() testCase.fixedSource()), "yamada:Release:OutputExists");
            testCase.verifyEqual(readBytes(testCase.Artifacts.toolbox), bytes);
        end
    end

    methods (Access = private)
        function source = fixedSource(testCase)
            % fixedSource Return the deterministic clean source identity used by these builds.
            arguments (Input)
                testCase (1, 1) ToolboxPackagingTest
            end
            arguments (Output)
                source (1, 1) struct
            end
            source = struct("commit", testCase.SourceCommit, "dirty", false);
        end
    end
end

function bytes = readBytes(filePath)
% readBytes Read exact payload bytes for independent archive comparison.
arguments (Input)
    filePath (1, 1) string
end
arguments (Output)
    bytes (:, 1) uint8
end
[fileId, message] = fopen(filePath, "rb");
assert(fileId >= 0, "%s", message);
cleanup = onCleanup(@() fclose(fileId));
bytes = fread(fileId, Inf, "*uint8");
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
