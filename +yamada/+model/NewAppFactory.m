classdef NewAppFactory
    % NewAppFactory Create registry-backed intermediate models for new apps.
    %   This static factory is responsible for initializing a document and its
    %   root UIFigure with safe editable defaults. create also publishes the
    %   document's initial source, so an editor receives a published document;
    %   createEmpty leaves the model unpublished for callers that add
    %   components before the first source is generated. Neither saves source.
    %
    %   Example:
    %       document = yamada.model.NewAppFactory.create("ExampleApp");

    methods (Static)
        function document = create(className)
            % create Create a new document whose initial source is already published.
            arguments (Input)
                className string
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
            end
            document = yamada.model.NewAppFactory.createEmpty(className);
            document.initializeSource();
        end

        function document = createEmpty(className)
            % createEmpty Create a new document with one editable UIFigure root.
            arguments (Input)
                className string
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
            end

            % Build the root from the current catalog.
            registry = yamada.model.ComponentRegistry.current();

            % Create the shared document and registry-backed root record.
            definition = registry.get("uifigure");
            document = yamada.model.DocumentModel(className);
            document.LineEnding = yamada.model.NewAppFactory.defaultLineEnding();
            root = yamada.model.ComponentRecord( ...
                yamada.model.ComponentRecord.newId(), "UIFigure", ...
                definition.Factory, definition.DeclaredType, "generated");
            root.CreationArguments = definition.CreationArguments;

            % Seed only safe editable literals needed by a minimal app.
            root.setProperty("Position", [100 100 640 480]);
            root.setProperty("Name", className);
            root.setProperty("Visible", "on");
            document.addComponent(root);
            % Treat the editor-provided empty canvas as clean until the user edits it.
            document.markSaved();
        end
    end

    methods (Static, Access = private)
        function result = defaultLineEnding()
            % defaultLineEnding Return the host platform convention for new files.
            arguments (Output)
                result (1, 1) string
            end

            % Match the conventional line ending used for new local text files.
            if ispc
                result = "CRLF";
            else
                result = "LF";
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
