function registry = useCatalogRelease(testCase, release)
% useCatalogRelease Make a packaged release catalog current for one test.
%   Tests that reproduce an older MATLAB release load its catalog as the
%   current catalog, so code that reads the current catalog behaves as it
%   would on that release. A teardown restores the running release, so later
%   tests in the same MATLAB session never run against the replaced catalog.
%
%   Example:
%       registry = useCatalogRelease(testCase, "R2023a");
arguments (Input)
    testCase (1, 1) matlab.unittest.TestCase
    release (1, 1) string
end
arguments (Output)
    registry (1, 1) yamada.model.ComponentRegistry
end

% Register the restoration before replacing the catalog, so a failed load still restores it.
testCase.addTeardown(@() yamada.catalog.ComponentCatalogLoader.load());
registry = yamada.catalog.ComponentCatalogLoader.load(release);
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
