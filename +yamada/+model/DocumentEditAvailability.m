classdef DocumentEditAvailability
    % DocumentEditAvailability Answer whether Copy and Delete are available for a component.
    %   Both need only a selected component other than the root. The commands
    %   themselves validate their edit atomically before publishing it.
    methods (Static)
        function state = deletion(document, id)
            % deletion Enable deletion for any selected non-root component.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                id (1, 1) string
            end
            arguments (Output)
                state (1, 1) struct
            end
            state = struct("Enabled", false, "Reason", "");
            if id == document.RootComponentId
                state.Reason = "The document root cannot be removed.";
            elseif isempty(document.getComponent(id))
                state.Reason = "No component is selected.";
            else
                state.Enabled = true;
            end
        end

        function state = copying(document, id)
            % copying Apply the same selection rule as deletion.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                id (1, 1) string
            end
            arguments (Output)
                state (1, 1) struct
            end
            state = yamada.model.DocumentEditAvailability.deletion(document, id);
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
