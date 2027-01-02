classdef RevisionToken
    % RevisionToken Compare revision tokens and cache keys that hold handle objects.
    %   MATLAB isequal and isequaln treat two distinct handle objects as equal
    %   when their property values are equal, so a token that names a catalog,
    %   an input clock, or another owner by its handle cannot be compared with
    %   them. isSame compares every handle by identity and every other value
    %   with isequaln, walking structures and cell arrays of any shape.
    %
    %   Example:
    %       [token, tracked] = document.evaluationContext().revisionToken();
    %       reusable = tracked && yamada.model.RevisionToken.isSame(saved, token);

    methods (Static)
        function result = isSame(first, second)
            % isSame Return true when both values match with handles compared by identity.
            arguments (Input)
                first
                second
            end
            arguments (Output)
                result (1, 1) logical
            end

            % Handles match only as the same objects, never by their contents.
            if isa(first, "handle") || isa(second, "handle")
                result = isa(first, "handle") && isa(second, "handle") && ...
                    strcmp(class(first), class(second)) && isequal(size(first), size(second)) && ...
                    all(first(:) == second(:));
                return
            end

            % Structures match field by field so that nested handles keep identity semantics.
            if isstruct(first) || isstruct(second)
                result = isstruct(first) && isstruct(second) && isequal(size(first), size(second));
                if ~result, return, end
                names = fieldnames(first);
                result = isequal(sort(names), sort(fieldnames(second)));
                for index = 1:numel(first)
                    for name = string(names)'
                        if ~result, return, end
                        result = yamada.model.RevisionToken.isSame(first(index).(name), second(index).(name));
                    end
                end
                return
            end

            % Cell arrays match element by element for the same reason.
            if iscell(first) || iscell(second)
                result = iscell(first) && iscell(second) && isequal(size(first), size(second));
                for index = 1:numel(first)
                    if ~result, return, end
                    result = yamada.model.RevisionToken.isSame(first{index}, second{index});
                end
                return
            end

            % Other values carry no identity and compare by value.
            result = isequaln(first, second);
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
