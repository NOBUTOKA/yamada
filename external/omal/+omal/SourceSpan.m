classdef SourceSpan
    % SourceSpan Describe a range of code units in MATLAB source text.
    %   Objects are immutable. Offsets are one-based and include both ends.
    %
    %   Example:
    %       span = omal.SourceSpan(1, 25);

    properties (SetAccess = private)
        % StartOffset - One-based offset of the first code unit in the range.
        StartOffset double = 0
        % EndOffset - One-based offset of the last code unit in the range.
        EndOffset double = 0
    end

    methods
        function obj = SourceSpan(startOffset, endOffset)
            % SourceSpan Create a range from its first and last offsets.
            %
            %   Arguments:
            %     startOffset  Nonnegative integer scalar, optional. Offset of the
            %                  first code unit. Default: 0.
            %     endOffset    Integer scalar not less than startOffset, optional.
            %                  Offset of the last code unit. Default: 0.
            %
            %   Returns:
            %     obj  Scalar omal.SourceSpan.
            arguments (Input)
                startOffset = 0
                endOffset = 0
            end
            arguments (Output)
                obj (1, 1) omal.SourceSpan
            end

            % Reject invalid ranges before storing normalized double values.
            validateattributes(startOffset, "numeric", ...
                ["scalar", "integer", "nonnegative"]);
            validateattributes(endOffset, "numeric", ...
                {"scalar", "integer", ">=", startOffset});
            obj.StartOffset = double(startOffset);
            obj.EndOffset = double(endOffset);
        end
    end

end

%{
Copyright (C) 2026 Nobuto Kaitoh

This file is part of omal.

omal is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

omal is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with omal. If not, see <https://www.gnu.org/licenses/>.
%}
