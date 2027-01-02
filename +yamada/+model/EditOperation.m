classdef (Abstract) EditOperation
    % EditOperation Base class of the stateless edit operation groups.
    %   Each subclass in yamada.model.operation implements the bodies of one
    %   group of yamada.model.EditKind operations as static methods. A public
    %   entry point of yamada.model.DocumentModel or
    %   yamada.model.ComponentClipboard validates its arguments and passes one of
    %   those methods to yamada.model.EditTransaction.run. An operation keeps
    %   no state between calls: it reads and changes the document only through
    %   the document's own methods, which grant access to this class.
    %
    %   Example (inside a DocumentModel method):
    %       yamada.model.EditTransaction.run(obj, ...
    %           yamada.model.ComponentClipboard.empty, ...
    %           yamada.model.EditKind.RenameComponent, ...
    %           @() yamada.model.operation.ComponentEdit.rename(obj, id, name));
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
