classdef (TestTags = {'fast', 'model', 'generation'}) PropertyEligibilityCarryTest < matlab.unittest.TestCase
    % PropertyEligibilityCarryTest Verify that literal edits keep the Copy and Delete conditions of the edited component.
    %   The conditions are read from the document each time, and an independent
    %   copy of the edited document must give the same answers.
    properties (TestParameter)
        % Scenario - Representative literal families and layout placements.
        Scenario struct = struct("absoluteText", struct("Depth", 0, "Setting", "Tooltip"), ...
            "absoluteNumber", struct("Depth", 0, "Setting", "FontSize"), ...
            "absoluteColor", struct("Depth", 0, "Setting", "FontColor"), ...
            "nestedText", struct("Depth", 4, "Setting", "Text"), ...
            "nestedNumber", struct("Depth", 4, "Setting", "FontSize"))
    end
    methods (Test)
        function newLiteralSettingsKeepCommandConditions(testCase, Scenario)
            % newLiteralSettingsKeepCommandConditions Compare the conditions before and after adding a literal setting.
            % Guarantee: adding a literal setting leaves Copy and Delete as available for the component as before.
            % Failure mode: the edit replaces or loses the component's record, so its commands are refused although it is still selected.
            [document, registry, source] = fixture(Scenario.Depth);
            Setting = Scenario.Setting;
            document.validatePropertyCommit();
            [copy, deletion] = conditions(document, source.Id, registry);
            testCase.assertEmpty(source.getProperty(string(Setting)));
            value = "Updated setting";
            if Setting == "FontSize", value = 17; end
            if Setting == "FontColor", value = [0.1 0.2 0.3]; end
            document.setProperty(source.Id, struct("Path", string(Setting), "Value", {value}));
            document.validatePropertyCommit();
            [actualCopy, actualDelete] = conditions(document, source.Id, registry);
            testCase.verifyEqual(actualCopy, copy);
            testCase.verifyEqual(actualDelete, deletion);
            independent = document.structuralCandidate();
            [expectedCopy, expectedDelete] = conditions(independent, source.Id, registry);
            testCase.verifyEqual(actualCopy, expectedCopy);
            testCase.verifyEqual(actualDelete, expectedDelete);
        end

    end
end

function [copy, deletion] = conditions(document, id, registry)
% conditions Read independent immutable command and destination answers for one component.
arguments (Input)
    document (1, 1) yamada.model.DocumentModel
    id (1, 1) string
    registry (1, 1) yamada.model.ComponentRegistry
end
arguments (Output)
    copy (1, 1) struct
    deletion (1, 1) struct
end
copy = yamada.model.DocumentEditAvailability.copying(document, id);
deletion = yamada.model.DocumentEditAvailability.deletion(document, id);
end

function [document, registry, source] = fixture(depth)
% fixture Parse an absolute or nested-grid label and a separate destination hierarchy.
arguments (Input)
    depth (1, 1) double {mustBeInteger, mustBeNonnegative}
end
arguments (Output)
    document (1, 1) yamada.model.DocumentModel
    registry (1, 1) yamada.model.ComponentRegistry
    source (1, 1) yamada.model.ComponentRecord
end
registry = yamada.model.ComponentRegistry.current();
document = yamada.model.NewAppFactory.createEmpty("EligibilityCarryFixture");
left = document.insertComponent("uipanel", document.RootComponentId);
right = document.insertComponent("uipanel", document.RootComponentId);
destination = document.insertComponent("uigridlayout", right.Id);
setFixtureValues(document, destination, "RowHeight", {"1x", "1x"});
setFixtureValues(document, destination, "ColumnWidth", {"1x", "1x"});
parent = left.Id;
for index = 1:depth
    grid = document.insertComponent("uigridlayout", parent);
    setFixtureValues(document, grid, "RowHeight", {"1x", "1x"});
    setFixtureValues(document, grid, "ColumnWidth", {"1x", "1x"});
    parent = grid.Id;
end
source = document.insertComponent("uilabel", parent);
if depth > 0
    setFixtureValues(document, source, "Layout.Row", 1);
    setFixtureValues(document, source, "Layout.Column", 1);
else
    setFixtureValues(document, source, "Position", [10 10 80 22]);
end
name = source.Name;
text = yamada.source.NewAppGenerator().generate(document);
document = yamada.source.AppSourceParser.parseText(text);
source = document.getComponentByName(name);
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
