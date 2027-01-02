classdef EditKind
    % EditKind Enumerate the user operations that one edit transaction performs.
    %   Each public editing entry point names its operation when it enters
    %   yamada.model.EditTransaction. A member names what the user asked for,
    %   not the history format that replays it, so Cut stays one Cut even though
    %   it deletes a subtree, and Undo stays Undo whatever it replays.
    %
    %   Example:
    %       kind = yamada.model.EditKind.SetProperties;

    enumeration
        % SetProperties - Set one or more properties of one component.
        SetProperties
        % EditAxes - Set, share, or override an axes-specific setting.
        EditAxes
        % InsertComponent - Insert a new component, including a colorbar.
        InsertComponent
        % DeleteComponent - Delete a component subtree.
        DeleteComponent
        % RenameComponent - Rename a component and its owned references.
        RenameComponent
        % Copy - Copy a subtree to a clipboard without editing the document.
        Copy
        % Cut - Delete a subtree and place it on a clipboard.
        Cut
        % Paste - Insert a clipboard subtree into a document.
        Paste
        % Reparent - Move a subtree under another parent.
        Reparent
        % EditGrid - Change grid tracks or the placement of grid children.
        EditGrid
        % EditCallback - Create, connect, or disconnect a callback.
        EditCallback
        % Undo - Reverse the most recent applied history entry.
        Undo
        % Redo - Reapply the most recently reversed history entry.
        Redo
        % ConfirmSave - Attach a confirmed save to the document's source and history.
        ConfirmSave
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
