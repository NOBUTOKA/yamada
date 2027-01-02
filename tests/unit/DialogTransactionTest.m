classdef (TestTags = {'dialog', 'inspector', 'ui'}) DialogTransactionTest < matlab.unittest.TestCase
    % DialogTransactionTest Verify existing modal editors use staged property batches.
    %   These tests construct hidden native dialogs, invoke their owned callbacks,
    %   and check the typed batch that Apply submits. PropertyEditDialogTest
    %   covers the shared Apply and Cancel contract.

    methods (Test)
        % Guarantee: modal editors stage typed values, with paired properties together and Clear staged as an empty value.
        % Failure mode: Items and ItemsData are staged separately and fail validation in between, or text is staged untyped.
        function itemsDataClearStagesUntilApply(testCase)
            % itemsDataClearStagesUntilApply Keep Clear local until the user applies it.

            owner = uifigure("Visible", "off");
            cleanup = onCleanup(@() deleteIfValid(owner));
            yamada.ui.inspector.PropertyEditDialog.show( ...
                yamada.ui.inspector.ItemsDataEditorDialog("data", struct( ...
                "Items", ["One", "Two"], "ItemsData", [1 2], "Path", "ItemsData")), ...
                @(changes) captureBatch(owner, changes));
            dialog = dialogByName("Edit item data");
            dialog.Visible = "off";
            buttons = findall(dialog, "Type", "uibutton");
            clearButton = buttons(string({buttons.Text}) == "Clear");
            applyButton = buttons(string({buttons.Text}) == "Apply");
            clearButton.ButtonPushedFcn(clearButton, struct());

            testCase.verifyFalse(isappdata(owner, "batch"));
            table = findall(dialog, "Type", "uitable");
            testCase.verifyTrue(all(string(table.Data(:, 2)) == ""));
            applyButton.ButtonPushedFcn(applyButton, struct());
            changes = getappdata(owner, "batch");
            testCase.verifyEqual(changes.Path, "ItemsData");
            testCase.verifyEmpty(changes.Value);
            testCase.verifyFalse(isvalid(dialog));
            clear cleanup
        end

        function compositeItemsDialogStagesBothProperties(testCase)
            % compositeItemsDialogStagesBothProperties Commit paired labels and data as one batch.

            owner = uifigure("Visible", "off");
            cleanup = onCleanup(@() deleteIfValid(owner));
            state = struct();
            state.Items = ["One", "Two"];
            state.ItemsData = [1 2];
            yamada.ui.inspector.PropertyEditDialog.show( ...
                yamada.ui.inspector.ItemsDataEditorDialog("paired", state), @(changes) captureBatch(owner, changes), false);
            dialog = findall(0, "Tag", "yamada-items-editor-dialog");
            table = findall(dialog, "Tag", "yamada-items-editor-table");
            table.Data(1, 1) = "Updated";
            table.Data(1, 2) = "5";
            apply = findall(dialog, "Tag", "yamada-items-editor-apply");
            apply.ButtonPushedFcn(apply, struct());

            changes = getappdata(owner, "batch");
            testCase.verifyEqual(string({changes.Path}), ["Items", "ItemsData"]);
            testCase.verifyEqual(changes(1).Value, ["Updated", "Two"]);
            testCase.verifyEqual(changes(2).Value, [5 2]);
            testCase.verifyFalse(isvalid(dialog));
            clear cleanup
        end
    end

    methods (Test, TestTags = {'fast'})
        function structuredDataApplyEmitsOneTypedBatch(testCase)
            % structuredDataApplyEmitsOneTypedBatch Route a finite literal through the shared transaction.

            owner = uifigure("Visible", "off");
            cleanup = onCleanup(@() deleteIfValid(owner));
            yamada.ui.inspector.PropertyEditDialog.show( ...
                yamada.ui.inspector.StructuredDataEditorDialog([1 2], "NodeData"), ...
                @(changes) captureBatch(owner, changes));
            dialog = dialogByName("Edit data");
            dialog.Visible = "off";
            area = findall(dialog, "Type", "uitextarea");
            area.Value = {'[3 4]'};
            buttons = findall(dialog, "Type", "uibutton");
            applyButton = buttons(string({buttons.Text}) == "Apply");
            applyButton.ButtonPushedFcn(applyButton, struct());

            changes = getappdata(owner, "batch");
            testCase.verifyEqual(changes.Path, "NodeData");
            testCase.verifyEqual(changes.Value, [3 4]);
            testCase.verifyFalse(isvalid(dialog));
            clear cleanup
        end
    end
end

function dialog = dialogByName(name)
% dialogByName Return exactly one current native dialog with the requested title.
arguments (Input)
    name (1, 1) string
end
arguments (Output)
    dialog (1, 1) matlab.ui.Figure
end

drawnow;
dialogs = findall(0, "Type", "figure", "Name", name);
assert(isscalar(dialogs), "yamada:DialogTransactionTest:MissingDialog", ...
    "Expected one dialog named ""%s"".", name);
dialog = dialogs;
end

function message = captureBatch(owner, changes)
% captureBatch Retain one emitted batch for a focused dialog interaction test.
arguments (Input)
    owner (1, 1) matlab.ui.Figure
    changes (1, :) struct
end
arguments (Output)
    message (1, 1) string
end

setappdata(owner, "batch", changes);
message = "";
end

function deleteIfValid(value)
% deleteIfValid Delete one owned test UI fixture when it remains valid.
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
