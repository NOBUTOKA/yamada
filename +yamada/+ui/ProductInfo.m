classdef ProductInfo
    % ProductInfo Describe the running yamada distribution and its online documents.
    %   ProductInfo reads the packaged release metadata and, in a Git checkout,
    %   the commit the checkout is on. The About dialog and the Help menu use it
    %   to show the version and to open documents matching that version.
    %
    %   Example:
    %       info = yamada.ui.ProductInfo.load();
    %       disp(info.DisplayVersion)

    properties (SetAccess = private)
        % Name Display name of the distribution.
        Name string = ""
        % Version Release version in major.minor.patch form.
        Version string = ""
        % Copyright Copyright notice of the distribution.
        Copyright string = ""
        % License SPDX identifier of the distribution license.
        License string = ""
        % ProjectUrl Web address of the project repository.
        ProjectUrl string = ""
        % FileExchangeUrl Web address of the File Exchange listing.
        FileExchangeUrl string = ""
        % TrademarkNotice Trademark and non-affiliation notice shown in the About dialog.
        TrademarkNotice string = ""
        % Root Folder that contains yamada.m and the packaged resources.
        Root string = ""
        % IsDevelopment Whether yamada runs from a Git checkout instead of an installed Toolbox.
        IsDevelopment logical = false
        % Revision Full commit hash of a development checkout, or "" when unknown.
        Revision string = ""
    end

    properties (Dependent, SetAccess = private)
        % DisplayVersion Version text shown to users, marking development checkouts.
        DisplayVersion string
    end

    methods (Static)
        function info = load(root)
            % load Read release metadata and checkout identity below one distribution root.
            arguments (Input)
                root (1, 1) string = yamada.ui.ProductInfo.defaultRoot()
            end
            arguments (Output)
                info (1, 1) yamada.ui.ProductInfo
            end

            % Read the release metadata that the Toolbox packages under resources.
            metadata = jsondecode(fileread(fullfile(root, "resources", "toolbox.json")));
            info = yamada.ui.ProductInfo();
            info.Name = string(metadata.name);
            info.Version = string(metadata.version);
            info.Copyright = string(metadata.copyright);
            info.License = string(metadata.license);
            info.FileExchangeUrl = string(metadata.fileExchangeUrl);
            info.TrademarkNotice = string(metadata.trademarkNotice);
            info.ProjectUrl = string(metadata.projectUrl);
            info.Root = root;

            % Only the distribution root itself identifies a checkout, so an installed
            % Toolbox stored inside an unrelated repository still reads as installed.
            gitPath = fullfile(root, ".git");
            info.IsDevelopment = isfolder(gitPath) || isfile(gitPath);
            if info.IsDevelopment
                info.Revision = yamada.ui.ProductInfo.readRevision(root, gitPath);
            end
        end
    end

    methods
        function text = get.DisplayVersion(obj)
            % get.DisplayVersion Append the development marker and short commit when known.
            arguments (Input)
                obj (1, 1) yamada.ui.ProductInfo
            end
            arguments (Output)
                text (1, 1) string
            end

            text = obj.Version;
            if ~obj.IsDevelopment
                return
            end
            text = text + "+dev";
            if obj.Revision ~= ""
                text = text + " (" + extractBefore(obj.Revision, 9) + ")";
            end
        end

        function url = documentUrl(obj, relativePath)
            % documentUrl Address one repository document at the running version.
            arguments (Input)
                obj (1, 1) yamada.ui.ProductInfo
                relativePath (1, 1) string
            end
            arguments (Output)
                url (1, 1) string
            end

            % Installed copies match their release tag. A checkout's commit may exist
            % only locally, so checkouts use main, which always exists on GitHub.
            if obj.IsDevelopment
                ref = "main";
            else
                ref = "v" + obj.Version;
            end
            url = obj.ProjectUrl + "/blob/" + ref + "/" + relativePath;
        end

        function url = issuesUrl(obj)
            % issuesUrl Address the repository issue list so users can search before reporting.
            arguments (Input)
                obj (1, 1) yamada.ui.ProductInfo
            end
            arguments (Output)
                url (1, 1) string
            end

            url = obj.ProjectUrl + "/issues";
        end
    end

    methods (Static, Access = private)
        function root = defaultRoot()
            % defaultRoot Locate the folder that contains yamada.m and resources.
            arguments (Output)
                root (1, 1) string
            end

            root = string(fileparts(fileparts(fileparts(mfilename("fullpath")))));
        end

        function revision = readRevision(root, gitPath)
            % readRevision Resolve HEAD from Git files without starting a Git process.
            %   Reading files keeps the About dialog independent of a Git installation.
            %   Any layout this reader does not understand yields "" instead of an error.
            arguments (Input)
                root (1, 1) string
                gitPath (1, 1) string
            end
            arguments (Output)
                revision (1, 1) string
            end

            revision = "";
            try
                % A linked worktree stores a gitdir pointer file instead of a folder.
                gitDir = gitPath;
                if isfile(gitPath)
                    pointer = strtrim(string(fileread(gitPath)));
                    if ~startsWith(pointer, "gitdir:")
                        return
                    end
                    gitDir = yamada.ui.ProductInfo.resolvePath(root, strtrim(extractAfter(pointer, "gitdir:")));
                end
                commonDir = gitDir;
                commonFile = fullfile(gitDir, "commondir");
                if isfile(commonFile)
                    commonDir = yamada.ui.ProductInfo.resolvePath(gitDir, strtrim(string(fileread(commonFile))));
                end

                % HEAD either names a ref or holds a detached commit.
                head = strtrim(string(fileread(fullfile(gitDir, "HEAD"))));
                if ~startsWith(head, "ref:")
                    revision = yamada.ui.ProductInfo.validHash(head);
                    return
                end
                ref = strtrim(extractAfter(head, "ref:"));

                % Loose refs win over packed refs, as in Git.
                for folder = [gitDir, commonDir]
                    loose = fullfile(folder, ref);
                    if isfile(loose)
                        revision = yamada.ui.ProductInfo.validHash(strtrim(string(fileread(loose))));
                        return
                    end
                end
                packed = fullfile(commonDir, "packed-refs");
                if isfile(packed)
                    lines = splitlines(string(fileread(packed)));
                    match = lines(endsWith(lines, " " + ref));
                    if ~isempty(match)
                        revision = yamada.ui.ProductInfo.validHash(extractBefore(match(1), " "));
                    end
                end
            catch
                revision = "";
            end
        end

        function path = resolvePath(base, path)
            % resolvePath Interpret a Git path relative to the file that names it.
            arguments (Input)
                base (1, 1) string
                path (1, 1) string
            end
            arguments (Output)
                path (1, 1) string
            end

            if ~(startsWith(path, ["/", "\"]) || ~isempty(regexp(path, "^[A-Za-z]:", "once")))
                path = fullfile(base, path);
            end
        end

        function hash = validHash(text)
            % validHash Accept only SHA-1 or SHA-256 object names.
            arguments (Input)
                text (1, 1) string
            end
            arguments (Output)
                hash (1, 1) string
            end

            hash = "";
            if ~isempty(regexp(text, "^([0-9a-f]{40}|[0-9a-f]{64})$", "once"))
                hash = text;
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
