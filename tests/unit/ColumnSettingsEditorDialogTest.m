classdef (TestTags = {'dialog', 'inspector', 'ui'}) ColumnSettingsEditorDialogTest < matlab.unittest.TestCase
    % ColumnSettingsEditorDialogTest Verify staged UITable column-setting edits.

    methods (Test)
        % Guarantee: column settings stage only validated values, with width keywords round-tripping as typed.
        % Failure mode: malformed width text is staged, or "auto" is shown quoted and rewritten.
        function stagesPerColumnSettingsAsOneBatch(testCase)
            % stagesPerColumnSettingsAsOneBatch Preserve the complete candidate until Apply.

            owner = uifigure("Visible", "off");
            cleanup = onCleanup(@() deleteIfValid(owner));
            setappdata(owner, "changes", struct.empty);
            state = makeState();
            dialog = yamada.ui.inspector.PropertyEditDialog.show( ...
                yamada.ui.inspector.ColumnSettingsEditorDialog(state), @(changes) captureChanges(owner, changes), false);
            table = findall(dialog, "Tag", "yamada-column-settings-table");
            oneX = findall(dialog, "Tag", "yamada-column-settings-all-1x");
            oneX.ButtonPushedFcn(oneX, struct());
            testCase.verifyTrue(all(strcmp(table.Data(:, 4), '1x')));
            table.Data{1, 4} = 'fit';
            table.Data{1, 2} = true;
            table.Data{1, 3} = true;
            table.Data{1, 5} = '''bank''';
            rearrangeable = findall(dialog, "Tag", "yamada-column-settings-rearrangeable");
            rearrangeable.Value = true;
            apply = findall(dialog, "Tag", "yamada-column-settings-apply");
            apply.ButtonPushedFcn(apply, struct());

            changes = getappdata(owner, "changes");
            testCase.verifyEqual(string({changes.Path}), ...
                ["ColumnWidth", "ColumnEditable", "ColumnRearrangeable", "ColumnSortable", "ColumnFormat"]);
            testCase.verifyEqual(changes(1).Value, {'fit', '1x'});
            testCase.verifyEqual(changes(2).Value, [true false]);
            testCase.verifyTrue(changes(3).Value);
            testCase.verifyEqual(changes(4).Value, [true false]);
            testCase.verifyEqual(changes(5).Value, {'bank', []});
            testCase.verifyFalse(isvalid(dialog));
            clear cleanup
        end

        function rejectsInvalidWidthWithoutSubmitting(testCase)
            % rejectsInvalidWidthWithoutSubmitting Keep malformed width text local to the dialog.

            owner = uifigure("Visible", "off");
            cleanup = onCleanup(@() deleteIfValid(owner));
            setappdata(owner, "changes", struct.empty);
            dialog = yamada.ui.inspector.PropertyEditDialog.show( ...
                yamada.ui.inspector.ColumnSettingsEditorDialog(makeState()), @(changes) captureChanges(owner, changes), false);
            table = findall(dialog, "Tag", "yamada-column-settings-table");
            table.Data{1, 4} = 'wide';
            apply = findall(dialog, "Tag", "yamada-column-settings-apply");
            apply.ButtonPushedFcn(apply, struct());

            testCase.verifyEmpty(getappdata(owner, "changes"));
            testCase.verifyTrue(isvalid(dialog));
            deleteIfValid(dialog);
            clear cleanup
        end

        function showsWidthKeywordsWithoutQuotes(testCase)
            % showsWidthKeywordsWithoutQuotes Show width tokens unquoted and stage them as typed.

            owner = uifigure("Visible", "off");
            cleanup = onCleanup(@() deleteIfValid(owner));
            setappdata(owner, "changes", struct.empty);
            state = makeState();
            state.ColumnWidth = {'1x', '1x'};
            dialog = yamada.ui.inspector.PropertyEditDialog.show( ...
                yamada.ui.inspector.ColumnSettingsEditorDialog(state), @(changes) captureChanges(owner, changes), false);
            table = findall(dialog, "Tag", "yamada-column-settings-table");
            testCase.verifyEqual(string(table.Data(:, 4)), ["1x"; "1x"]);
            auto = findall(dialog, "Tag", "yamada-column-settings-all-auto");
            auto.ButtonPushedFcn(auto, struct());
            apply = findall(dialog, "Tag", "yamada-column-settings-apply");
            apply.ButtonPushedFcn(apply, struct());

            % The commit receives every setting; only ColumnWidth differs from the start.
            changes = getappdata(owner, "changes");
            width = changes(string({changes.Path}) == "ColumnWidth");
            testCase.verifyEqual(width.Value, {'auto', 'auto'});
            state.ColumnWidth = width.Value;
            dialog = yamada.ui.inspector.PropertyEditDialog.show( ...
                yamada.ui.inspector.ColumnSettingsEditorDialog(state), @(nextChanges) captureChanges(owner, nextChanges), false);
            table = findall(dialog, "Tag", "yamada-column-settings-table");
            testCase.verifyEqual(string(table.Data(:, 4)), ["auto"; "auto"]);
            delete(dialog);
            clear cleanup
        end

        % Guarantee: erasing every column format stages the 0-by-0 cell that source writes as {}.
        % Failure mode: a 1-by-0 cell is staged and source gains cell.empty(1, 0).
        function clearedFormatsStagePlainEmptyCell(testCase)
            % clearedFormatsStagePlainEmptyCell Erase the only explicit format and apply.

            owner = uifigure("Visible", "off");
            cleanup = onCleanup(@() deleteIfValid(owner));
            setappdata(owner, "changes", struct.empty);
            state = makeState();
            state.ColumnFormat = {'bank', []};
            dialog = yamada.ui.inspector.PropertyEditDialog.show( ...
                yamada.ui.inspector.ColumnSettingsEditorDialog(state), @(changes) captureChanges(owner, changes), false);
            table = findall(dialog, "Tag", "yamada-column-settings-table");
            table.Data(:, 5) = {''};
            apply = findall(dialog, "Tag", "yamada-column-settings-apply");
            apply.ButtonPushedFcn(apply, struct());

            changes = getappdata(owner, "changes");
            testCase.verifyEqual(changes(string({changes.Path}) == "ColumnFormat").Value, {});
            clear cleanup
        end

    end
end

function state = makeState()
% makeState Return a two-column supported table settings fixture.
state = struct();
state.Data = [1 2];
state.ColumnName = {'First', 'Second'};
state.ColumnWidth = 'auto';
state.ColumnEditable = false(1, 0);
state.ColumnRearrangeable = false;
state.ColumnSortable = false(1, 0);
state.ColumnFormat = cell(1, 0);
end

function message = captureChanges(owner, changes)
% captureChanges Record one accepted atomic batch for test assertions.
arguments (Input)
    owner (1, 1) matlab.ui.Figure
    changes (1, :) struct
end
arguments (Output)
    message (1, 1) string
end

setappdata(owner, "changes", changes);
message = "";
end

function deleteIfValid(value)
% deleteIfValid Delete one remaining hidden UI fixture.
if ~isempty(value) && isvalid(value)
    delete(value);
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
