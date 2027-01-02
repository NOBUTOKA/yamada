function setFixtureValues(document, component, path, value)
% setFixtureValues Set fixture property values through the property command.
%   Tests build their starting documents with the same commands the editor
%   uses, so every value they set is also recorded in the current source.
%   Pass path-value pairs; each pair is one undoable property edit.
%
%   Example:
%       grid = document.insertComponent("uigridlayout", document.RootComponentId);
%       setFixtureValues(document, grid, "RowHeight", {"1x", "1x"}, "ColumnWidth", {"1x"});
arguments (Input)
    document (1, 1) yamada.model.DocumentModel
    component (1, 1) yamada.model.ComponentRecord
end
arguments (Input, Repeating)
    path (1, 1) string
    value
end

% Apply the pairs in order so later values may depend on earlier ones.
for index = 1:numel(path)
    document.setProperty(component.Id, struct("Path", path{index}, "Value", {value{index}}));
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
