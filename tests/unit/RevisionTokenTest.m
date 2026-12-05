classdef (TestTags = {'fast', 'model'}) RevisionTokenTest < matlab.unittest.TestCase
    % RevisionTokenTest Verify that revision tokens compare handles by identity.
    %   Every cache that reuses results across catalog or input changes relies
    %   on RevisionToken.isSame to tell distinct owners apart.
    methods (Test)
        % Guarantee: tokens that name distinct handle objects never match, even when the objects hold equal values.
        % Failure mode: a cache compares tokens by value and reuses a result computed with another catalog or input clock whose contents happen to match.
        function distinctHandlesWithEqualValuesDoNotMatch(testCase)
            % distinctHandlesWithEqualValuesDoNotMatch Reject value-equal handles nested in structures and cell arrays.
            first = yamada.model.InputChangeClock();
            second = yamada.model.InputChangeClock();
            token = struct("Clock", first, "Revision", NaN, "Nested", {{struct("Owner", first)}});
            other = struct("Clock", second, "Revision", NaN, "Nested", {{struct("Owner", first)}});
            nested = struct("Clock", first, "Revision", NaN, "Nested", {{struct("Owner", second)}});

            % The fixture is meaningful only while value comparison cannot tell the handles apart.
            testCase.assertTrue(isequaln(first, second));
            testCase.assertTrue(isequaln(token, other));
            testCase.verifyFalse(yamada.model.RevisionToken.isSame(token, other));
            testCase.verifyFalse(yamada.model.RevisionToken.isSame(token, nested));

            % The same handles match, and values without identity still compare as isequaln does.
            same = struct("Clock", first, "Revision", NaN, "Nested", {{struct("Owner", first)}});
            testCase.verifyTrue(yamada.model.RevisionToken.isSame(token, same));
        end
    end
end

%{
Copyright (C) 2026 Nobuto Kaitoh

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
