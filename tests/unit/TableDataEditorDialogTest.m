classdef (TestTags = {'dialog', 'inspector', 'ui'}) TableDataEditorDialogTest < matlab.unittest.TestCase
    % TableDataEditorDialogTest Verify typed table drafts use nearby structural actions and one batch.

    methods (Test, TestTags = {'fast'})
        % Guarantee: row, column, and name edits stage Data, names, and indexed column settings that agree in size.
        % Failure mode: a deleted row or column is staged with stale names, or a column change leaves ColumnWidth with the wrong length.
        function addDeleteAndApplyCommitOneTableBatch(testCase)
            % addDeleteAndApplyCommitOneTableBatch Retain all row and column edits until Apply.

            owner = uifigure("Visible", "off");
            cleanup = onCleanup(@() deleteIfValid(owner));
            setappdata(owner, "changes", struct.empty);
            state = struct("Data", {num2cell([1 2; 3 4])}, ...
                "ColumnName", {{'First', 'Second'}}, "RowName", {{'One', 'Two'}}, ...
                "HasData", true, "HasColumnName", true, "HasRowName", true);
            dialog = yamada.ui.inspector.PropertyEditDialog.show( ...
                yamada.ui.inspector.TableDataEditorDialog(state), @(changes) captureChanges(owner, changes), false);
            deleteRows = findall(dialog, "Tag", "yamada-table-data-delete-row");
            deleteRow = deleteRows([deleteRows.UserData] == 1);
            deleteRow.ButtonPushedFcn(deleteRow, struct());
            addRow = findall(dialog, "Tag", "yamada-table-data-add-row");
            addRow.ButtonPushedFcn(addRow, struct());
            deleteColumns = findall(dialog, "Tag", "yamada-table-data-delete-column");
            deleteColumn = deleteColumns([deleteColumns.UserData] == 1);
            deleteColumn.ButtonPushedFcn(deleteColumn, struct());
            addColumn = findall(dialog, "Tag", "yamada-table-data-add-column");
            addColumn.ButtonPushedFcn(addColumn, struct());
            table = findall(dialog, "Tag", "yamada-table-data-editor-table");
            table.Data(2:3, 2:3) = ["true", """Updated"""; "1", "'last'"];
            applyButton = findall(dialog, "Tag", "yamada-table-data-apply");
            applyButton.ButtonPushedFcn(applyButton, struct());

            changes = getappdata(owner, "changes");
            testCase.verifyEqual(string({changes.Path}), ["Data", "ColumnName", "RowName"]);
            data = changes([changes.Path] == "Data").Value;
            testCase.verifyEqual(data, {true, 'Updated'; 1, 'last'});
            testCase.verifyFalse(isvalid(dialog));
            deleteIfValid(dialog);
            clear cleanup
        end
    end

    methods (Test)

        function keepsTableActionsInsideTheScrollableTableSurface(testCase)
            % keepsTableActionsInsideTheScrollableTableSurface Keep every structural action on one scroll canvas.
            % Guarantee: structural actions stay reachable for large tables.
            % Failure mode: add and delete controls are placed outside the scrollable area and become unreachable.

            owner = uifigure("Visible", "off");
            cleanup = onCleanup(@() deleteIfValid(owner));
            state = struct("Data", {num2cell(zeros(30, 7))}, "ColumnName", "numbered", ...
                "RowName", "numbered", "HasData", true, ...
                "HasColumnName", true, "HasRowName", true);
            dialog = yamada.ui.inspector.PropertyEditDialog.show( ...
                yamada.ui.inspector.TableDataEditorDialog(state), @(~) "", false);
            drawnow;
            host = findall(dialog, "Tag", "yamada-table-data-scroll-host");
            content = findall(dialog, "Tag", "yamada-table-data-scroll-content");
            table = findall(dialog, "Tag", "yamada-table-data-editor-table");
            rowActions = findall(dialog, "Tag", "yamada-table-data-row-actions");
            columnActions = findall(dialog, "Tag", "yamada-table-data-column-actions");

            testCase.verifyEqual(string(host.Scrollable), "on");
            testCase.verifyGreaterThan(content.Position(4), host.Position(4));
            testCase.verifyEqual(table.Parent, content);
            testCase.verifyEqual(rowActions.Parent, content);
            testCase.verifyEqual(columnActions.Parent, content);
            deleteIfValid(dialog);
            clear cleanup
        end

        function appliesNamesEditedInTheLeadingTableCells(testCase)
            % appliesNamesEditedInTheLeadingTableCells Commit first-row and first-column names with the data body.
            % Guarantee and failure mode: shared with addDeleteAndApplyCommitOneTableBatch.

            owner = uifigure("Visible", "off");
            cleanup = onCleanup(@() deleteIfValid(owner));
            setappdata(owner, "changes", struct.empty);
            state = struct("Data", 1, "ColumnName", "numbered", "RowName", "numbered", ...
                "HasData", true, "HasColumnName", true, "HasRowName", true);
            dialog = yamada.ui.inspector.PropertyEditDialog.show( ...
                yamada.ui.inspector.TableDataEditorDialog(state), @(changes) captureChanges(owner, changes), false);
            table = findall(dialog, "Tag", "yamada-table-data-editor-table");
            testCase.verifyEqual(table.Data(1, 2), "Column 1");
            testCase.verifyEqual(table.Data(2, 1), "Row 1");
            table.Data(1, 2) = "Amount";
            table.Data(2, 1) = "Total";
            table.Data(2, 2) = "3";
            applyButton = findall(dialog, "Tag", "yamada-table-data-apply");
            applyButton.ButtonPushedFcn(applyButton, struct());

            changes = getappdata(owner, "changes");
            testCase.verifyEqual(changes([changes.Path] == "Data").Value, 3);
            testCase.verifyEqual(changes([changes.Path] == "ColumnName").Value, {'Amount'});
            testCase.verifyEqual(changes([changes.Path] == "RowName").Value, {'Total'});
            deleteIfValid(dialog);
            clear cleanup
        end

        function appliesNumberedNamesFromDedicatedControls(testCase)
            % appliesNumberedNamesFromDedicatedControls Retain the documented numbered marker on Apply.

            owner = uifigure("Visible", "off");
            cleanup = onCleanup(@() deleteIfValid(owner));
            setappdata(owner, "changes", struct.empty);
            state = struct("Data", 1, "ColumnName", {{'Amount'}}, "RowName", {{'Total'}}, ...
                "HasData", true, "HasColumnName", true, "HasRowName", true);
            dialog = yamada.ui.inspector.PropertyEditDialog.show( ...
                yamada.ui.inspector.TableDataEditorDialog(state), @(changes) captureChanges(owner, changes), false);
            rowButton = findall(dialog, "Tag", "yamada-table-data-numbered-rows");
            rowButton.Value = true;
            rowButton.ValueChangedFcn(rowButton, struct());
            columnButton = findall(dialog, "Tag", "yamada-table-data-numbered-columns");
            columnButton.Value = true;
            columnButton.ValueChangedFcn(columnButton, struct());
            applyButton = findall(dialog, "Tag", "yamada-table-data-apply");
            applyButton.ButtonPushedFcn(applyButton, struct());

            changes = getappdata(owner, "changes");
            testCase.verifyEqual(changes([changes.Path] == "ColumnName").Value, 'numbered');
            testCase.verifyEqual(changes([changes.Path] == "RowName").Value, 'numbered');
            deleteIfValid(dialog);
            clear cleanup
        end

        function clearStagesEmptyTableSurfacesUntilApply(testCase)
            % clearStagesEmptyTableSurfacesUntilApply Keep Clear local until the complete table batch applies.

            owner = uifigure("Visible", "off");
            cleanup = onCleanup(@() deleteIfValid(owner));
            setappdata(owner, "changes", struct.empty);
            state = struct("Data", {num2cell([1 2])}, "ColumnName", {{'A', 'B'}}, ...
                "RowName", {{'One'}}, "HasData", true, "HasColumnName", true, "HasRowName", true);
            dialog = yamada.ui.inspector.PropertyEditDialog.show( ...
                yamada.ui.inspector.TableDataEditorDialog(state), @(changes) captureChanges(owner, changes), false);
            clearButton = findall(dialog, "Tag", "yamada-table-data-clear");
            clearButton.ButtonPushedFcn(clearButton, struct());

            testCase.verifyEmpty(getappdata(owner, "changes"));
            applyButton = findall(dialog, "Tag", "yamada-table-data-apply");
            applyButton.ButtonPushedFcn(applyButton, struct());
            changes = getappdata(owner, "changes");
            testCase.verifyEqual(string({changes.Path}), ["Data", "ColumnName", "RowName"]);
            testCase.verifyEmpty(changes([changes.Path] == "Data").Value);
            testCase.verifyEmpty(changes([changes.Path] == "ColumnName").Value);
            testCase.verifyEmpty(changes([changes.Path] == "RowName").Value);
            deleteIfValid(dialog);
            clear cleanup
        end

        function structuralColumnEditReconcilesExplicitColumnSettings(testCase)
            % structuralColumnEditReconcilesExplicitColumnSettings Resize indexed settings in one batch.

            owner = uifigure("Visible", "off");
            cleanup = onCleanup(@() deleteIfValid(owner));
            setappdata(owner, "changes", struct.empty);
            state = struct("Data", {num2cell([1 2])}, "ColumnName", {{'A', 'B'}}, ...
                "RowName", {{'One'}}, "HasData", true, "HasColumnName", true, ...
                "HasRowName", true, "ColumnWidth", {{'fit', 'auto'}}, ...
                "ColumnEditable", [true false], "ColumnSortable", [false true], ...
                "ColumnFormat", {{'bank', 'char'}}, "HasColumnWidth", true, ...
                "HasColumnEditable", true, "HasColumnSortable", true, ...
                "HasColumnFormat", true);
            dialog = yamada.ui.inspector.PropertyEditDialog.show( ...
                yamada.ui.inspector.TableDataEditorDialog(state), @(changes) captureChanges(owner, changes), false);
            buttons = findall(dialog, "Tag", "yamada-table-data-delete-column");
            button = buttons([buttons.UserData] == 1);
            button.ButtonPushedFcn(button, struct());
            apply = findall(dialog, "Tag", "yamada-table-data-apply");
            apply.ButtonPushedFcn(apply, struct());

            changes = getappdata(owner, "changes");
            testCase.verifyEqual(changes([changes.Path] == "Data").Value, {2});
            testCase.verifyEqual(changes([changes.Path] == "ColumnWidth").Value, {'auto'});
            testCase.verifyEqual(changes([changes.Path] == "ColumnEditable").Value, false);
            testCase.verifyEqual(changes([changes.Path] == "ColumnSortable").Value, true);
            testCase.verifyEqual(changes([changes.Path] == "ColumnFormat").Value, {'char'});

            % Deleting the last column too stages the plain empties that source writes as {} and [].
            dialog = yamada.ui.inspector.PropertyEditDialog.show( ...
                yamada.ui.inspector.TableDataEditorDialog(state), @(changes) captureChanges(owner, changes), false);
            for remaining = 2:-1:1
                buttons = findall(dialog, "Tag", "yamada-table-data-delete-column");
                button = buttons([buttons.UserData] == remaining);
                button.ButtonPushedFcn(button, struct());
            end
            apply = findall(dialog, "Tag", "yamada-table-data-apply");
            apply.ButtonPushedFcn(apply, struct());
            changes = getappdata(owner, "changes");
            for path = ["ColumnWidth", "ColumnFormat"]
                testCase.verifyEqual(changes([changes.Path] == path).Value, {});
            end
            for path = ["ColumnEditable", "ColumnSortable"]
                testCase.verifyEqual(changes([changes.Path] == path).Value, []);
            end
            clear cleanup
        end

        function rejectsUnsupportedTableData(testCase)
            % rejectsUnsupportedTableData Defer table-class values instead of coercing them through the UI.
            % Guarantee: table-class data is not edited through the cell editor.
            % Failure mode: the dialog coerces table data to a cell array and changes its type.

            state = struct("Data", table([1; 2]), "ColumnName", [], "RowName", [], ...
                "HasData", true, "HasColumnName", false, "HasRowName", false);
            testCase.verifyError(@() yamada.ui.inspector.PropertyEditDialog.show( ...
                yamada.ui.inspector.TableDataEditorDialog(state), @(~) "", false), "yamada:TableDataEditorDialog:UnsupportedData");
        end

    end
end

function message = captureChanges(owner, changes)
% captureChanges Record one table dialog batch while reporting it was accepted.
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
% deleteIfValid Delete one hidden UI fixture when it remains valid.
arguments (Input)
    value
end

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
