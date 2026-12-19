classdef (TestTags = {'fast', 'model', 'parser', 'generation'}) ValidationPublicationTest < matlab.unittest.TestCase
    % ValidationPublicationTest Preserve current semantic values and live identities across source publication and history.
    %   Independent parsing checks observable values and diagnostic locations;
    %   no parser, cache or validation-call strategy is prescribed by these tests.
    methods (Test)
        % Guarantee: after any source publication, history step, save, or external change, semantic states bind to the current records as a fresh parse would.
        % Failure mode: a published state keeps a pointer to a replaced setting, so later edits modify the wrong span or show outdated values.
        function structuralAndCallbackEditsRetainIndependentBindings(testCase)
            % structuralAndCallbackEditsRetainIndependentBindings Follow each source transition with a distinct ordinary setting edit.
            registry = yamada.model.ComponentRegistry.current();
            for operation = ["insert", "rename", "callback-add", "callback-delete", "grid", "reparent", "delete", "paste", "position"]
                document = fixture(registry); label = document.getComponentByName("TopLeftLabel");
                grid = document.getComponentByName("CenterGrid"); child = document.getComponentByName("CenterLabel");
                button = document.getComponentByName("BottomRightButton");
                switch operation
                    case "insert", document.insertComponent("uilabel", document.RootComponentId);
                    case "rename", document.renameComponent(label.Id, "RenamedLabel");
                    case "callback-add", document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(document, button.Id, "ButtonPushedFcn"));
                    case "callback-delete"
                        document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(document, button.Id, "ButtonPushedFcn"));
                        document.applyCallbackAction(button.Id, "ButtonPushedFcn", "Disconnect");
                    case "grid"
                        document.applyGridLayoutEdit(grid.Id, [struct("ComponentId", grid.Id, "Path", "RowHeight", "Value", {{20,30}}), ...
                            struct("ComponentId", child.Id, "Path", "Layout.Row", "Value", 2)]);
                    case "reparent"
                        panel = document.getComponentByName("CenterPanel");
                        document.reparentSubtree(label.Id, panel.Id, [10 205 110 22], [], [5 5 110 22]);
                    case "delete", document.removeSubtree(child.Id);
                    case "paste", document.pasteSubtree(document.copySubtree(label.Id), document.RootComponentId);
                    case "position", document.setProperty(label.Id, struct("Path", "Position", "Value", {[11 202 120 23]}));
                end
                verifyStateBindings(testCase, document, registry);
                document.setProperty(button.Id, struct("Path", "Tooltip", "Value", {"A different setting after " + operation}));
                document.validatePropertyCommit();
                verifyStateBindings(testCase, document, registry);
            end
        end

        function literalAndGridHistoryRetainCurrentSemanticStates(testCase)
            % literalAndGridHistoryRetainCurrentSemanticStates Keep implicit placement and source identities through both history directions.
            registry = yamada.model.ComponentRegistry.current();
            for operation = ["existing", "new", "position", "grid"]
                document = fixture(registry); label = document.getComponentByName("TopLeftLabel");
                before = document.CurrentText;
                switch operation
                    case "existing", document.setProperty(label.Id, struct("Path", "Text", "Value", {"Longer text"}));
                    case "new", document.setProperty(label.Id, struct("Path", "Tooltip", "Value", {"New setting"}));
                    case "position", document.setProperty(label.Id, struct("Path", "Position", "Value", {[12 200 111 24]}));
                    case "grid"
                        grid = document.getComponentByName("CenterGrid"); child = document.getComponentByName("CenterLabel");
                        document.applyGridLayoutEdit(grid.Id, [struct("ComponentId", grid.Id, "Path", "RowHeight", "Value", {{25,35}}), ...
                            struct("ComponentId", child.Id, "Path", "Layout.Row", "Value", 2)]);
                end
                document.validatePropertyCommit(); after = document.CurrentText;
                document.undo(); testCase.verifyEqual(document.CurrentText, before); verifyStateBindings(testCase, document, registry);
                document.redo(); testCase.verifyEqual(document.CurrentText, after); verifyStateBindings(testCase, document, registry);
                button = document.getComponentByName("BottomRightButton");
                document.setProperty(button.Id, struct("Path", "Tooltip", "Value", {"Another property after history"})); document.validatePropertyCommit();
                verifyStateBindings(testCase, document, registry);
            end
        end

        function saveAndSaveAsDoNotChangeLiveValueOwnership(testCase)
            % saveAndSaveAsDoNotChangeLiveValueOwnership Keep independently saved output and later edits bound to current records.
            registry = yamada.model.ComponentRegistry.current();
            for rename = [false true]
                document = fixture(registry); added = document.insertComponent("uilabel", document.RootComponentId);
                document.setProperty(added.Id, struct("Path", "Text", "Value", {"Added value before saving"})); document.validatePropertyCommit();
                source = document.CurrentText; className = document.ClassName;
                if rename, className = "LongerPublicationFixture"; source = yamada.source.AppClassIdentityRewriter.rewrite(source, className); end
                checkpoint = yamada.model.SavedSourceCheckpoint(document, source, fullfile(tempdir, className + ".m"));
                document.confirmSavedSource(checkpoint); verifyStateBindings(testCase, document, registry);
                document.setProperty(added.Id, struct("Path", "Tooltip", "Value", {"New value after saving"})); document.validatePropertyCommit();
                verifyStateBindings(testCase, document, registry);
                testCase.verifyEqual(checkpoint.SourceText, yamada.source.SourceWriter.normalize(source, document.LineEnding));
            end
        end

        function undoAndRedoKeepIndependentlyParsedSemantics(testCase)
            % undoAndRedoKeepIndependentlyParsedSemantics Keep independently parsed semantics across Undo and Redo.
            registry = yamada.model.ComponentRegistry.current(); document = fixture(registry);
            label = document.getComponentByName("TopLeftLabel");
            document.setProperty(label.Id, struct("Path", "Text", "Value", {"First replacement"})); document.validatePropertyCommit();
            document.undo(); document.validatePropertyCommit(); verifyStateBindings(testCase, document, registry);
            document.redo(); document.validatePropertyCommit(); verifyStateBindings(testCase, document, registry);
        end

        % Guarantee: committing, editing, and saving replace only model validation findings, so the source findings of edited and unedited owners stay published.
        % Failure mode: a reused or bounded validation result is published over the whole list, so a source-expression warning disappears after a commit, a literal edit of its owner, or a save, or the reused result holds a source warning and Shadow verification rejects a correct edit.
        function validationKeepsSourceFindings(testCase)
            % validationKeepsSourceFindings Keep every source warning through validation, literal edits, and saves.
            expected = ["source-expression|Button", "source-expression|Target"];
            for operation = ["commit", "same-owner", "pending-owner", "save", "save-as"]
                document = yamada.source.AppSourceParser.parseText(sourceFindingFixture());
                opened = EditAssertions.capture(document);
                testCase.assertEqual(findingKeys(document), expected);
                button = document.getComponentByName("Button"); target = document.getComponentByName("Target");
                switch operation
                    case "commit", document.validatePropertyCommit();
                    case "same-owner", document.setProperty(button.Id, struct("Path", "Position", "Value", {[20 30 110 23]}));
                    case "pending-owner"
                        % A new setting leaves its owner pending, and Shadow compares that owner's other findings.
                        document.setProperty(button.Id, struct("Path", "Position", "Value", {[20 30 110 23]}));
                        document.setProperty(target.Id, struct("Path", "Tooltip", "Value", {"tip"}));
                    case {"save", "save-as"}
                        source = document.CurrentText; className = document.ClassName;
                        if operation == "save-as"
                            className = "RenamedSourceFindingApp";
                            source = yamada.source.AppClassIdentityRewriter.rewrite(source, className);
                        end
                        document.confirmSavedSource(yamada.model.SavedSourceCheckpoint(document, source, fullfile(tempdir, className + ".m")));
                end
                testCase.verifyEqual(findingKeys(document), expected, operation);
                EditAssertions.verifySource(testCase, document, opened);
                document.validatePropertyCommit();
                testCase.verifyEqual(findingKeys(document), expected, operation + " and commit");
            end
        end
    end
end

function source = sourceFindingFixture()
% sourceFindingFixture Return an app whose Button and Target each keep a source expression, without executing it.
arguments (Output)
    source (1, 1) string
end
source = strjoin(["classdef SourceFindingApp < handle", "properties", "UIFigure", "Menu", "Button", "Target", "end", ...
    "methods", "function app = SourceFindingApp", "createComponents(app);", "end", ...
    "function createComponents(app)", "app.UIFigure = uifigure('Visible','off');", ...
    "app.Menu = uicontextmenu(app.UIFigure);", "app.Button = uibutton(app.UIFigure);", ...
    "app.Button.Position = [10 10 100 22];", "app.Button.ContextMenu = app.Menu;", ...
    "app.Target = uilabel(app.UIFigure);", "app.Target.Text = someText;", "end", "end", "end"], sprintf("\r\n"));
end

function keys = findingKeys(document)
% findingKeys Name each published finding by its code and owner name, in published order.
arguments (Input)
    document (1, 1) yamada.model.DocumentModel
end
arguments (Output)
    keys (1, :) string
end
keys = strings(1, 0);
for diagnostic = document.Diagnostics
    owner = document.getComponent(diagnostic.ComponentId); name = diagnostic.ComponentId;
    if ~isempty(owner), name = owner.Name; end
    keys(end + 1) = diagnostic.Code + "|" + name; %#ok<AGROW>
end
end

function document = fixture(registry)
% fixture Parse the shared small preview source without executing its callbacks.
arguments (Input)
    registry (1, 1) yamada.model.ComponentRegistry
end
arguments (Output)
    document (1, 1) yamada.model.DocumentModel
end
root = fileparts(fileparts(mfilename("fullpath")));
document = yamada.source.AppSourceParser.parseText(string(fileread(fullfile(root, "fixtures", "SmallPreviewFixtureApp.m"))));
end

function verifyStateBindings(testCase, document, registry)
% verifyStateBindings Compare current values, source ownership and effect references against a fresh independent parse.
arguments (Input)
    testCase (1, 1) matlab.unittest.TestCase
    document (1, 1) yamada.model.DocumentModel
    registry (1, 1) yamada.model.ComponentRegistry
end
reference = yamada.source.AppSourceParser.parseText(document.CurrentText);
[actualSettings, ~] = document.settingsInSourceOrder(); [expectedSettings, ~] = reference.settingsInSourceOrder();
for owner = document.Components
    other = reference.getComponentByName(owner.Name);
    actual = document.getEffectivePropertyStates(owner.Id); expected = reference.getEffectivePropertyStates(other.Id);
    testCase.assertEqual(numel(actual), numel(expected));
    for index = 1:numel(actual)
        a = actual(index).Resolution; b = expected(index).Resolution;
        for field = ["IsKnown", "IsEditable", "EffectiveValue", "ExplicitKind", "ExplicitValue", "RequestedValue"]
            testCase.verifyEqual(a.(field), b.(field), owner.Name + "." + a.Path + "." + field);
        end
        owned = owner.getSettings(a.Path);
        if ~isempty(owned), testCase.verifyEqual(a.LastSettingId, owned(end).Id); end
        if b.EffectSettingId ~= 0
            source = expectedSettings([expectedSettings.Id] == b.EffectSettingId);
            target = actualSettings([actualSettings.Id] == a.EffectSettingId);
            testCase.assertNumElements(target, 1); testCase.verifyEqual(target.SourceSpan, source.SourceSpan);
        elseif startsWith(b.EffectKey, "creation:")
            origin = reference.getComponent(extractAfter(b.EffectKey, "creation:")); target = document.getComponentByName(origin.Name);
            testCase.verifyEqual(a.EffectKey, "creation:" + target.Id);
        end
    end
end
ids = string({document.Components.Id});
for diagnostic = document.Diagnostics
    testCase.verifyTrue(strlength(diagnostic.ComponentId) == 0 || any(ids == diagnostic.ComponentId));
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
