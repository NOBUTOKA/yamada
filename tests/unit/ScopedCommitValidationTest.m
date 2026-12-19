classdef (TestTags = {'fast', 'model', 'generation'}) ScopedCommitValidationTest < matlab.unittest.TestCase
    % ScopedCommitValidationTest Verify committed changes retain complete diagnostic guarantees.
    %   Synthetic source is parsed without constructing its application or running callbacks.
    properties (TestParameter)
        % Layout - Parent arrangement used to test unrelated state reuse.
        %   The nested chain includes a direct grid parent, so a single-grid
        %   variant exercises no additional scope path.
        Layout = {"absolute", "nested"}
    end
    methods (Test)
        % Guarantee: scoped and chained validation give the same diagnostics as full validation.
        % Failure mode: a scoped check misses an affected field, or a pending scope is reused after another document write.
        function freshSettingsDoNotRevalidateUnrelatedFields(testCase, Layout)
            % freshSettingsDoNotRevalidateUnrelatedFields Compare scoped results with full validation after each insertion.
            registry = yamada.model.ComponentRegistry.current();
            [document, names] = makeFixture(registry, string(Layout));
            baseline = document.validatePropertyCommit();
            testCase.assertFalse(yamada.validation.ModelValidator.hasErrors(baseline));
            paths = ["Value", "Tooltip", "FontSize"];
            values = {2, "New hint", 17};
            for index = 1:3
                component = document.getComponentByName(names(index));
                testCase.assertEmpty(component.getProperty(paths(index)));
                document.setProperty(component.Id, struct("Path", paths(index), "Value", {values{index}}));
                actual = document.validatePropertyCommit();
                expected = yamada.validation.ModelValidator.validate(document);
                testCase.verifyEqual(actual, expected);
                testCase.verifyEqual(document.HistoryIndex, index);
                % No caller-owned diagnostic refresh can replace the retained proof.
                document.Diagnostics = yamada.model.Diagnostic("presentation", "warning", "Presentation only.");
                testCase.verifyEqual(document.validatePropertyCommit(), expected);
            end
            source = yamada.source.RoundTripGenerator().generate(document);
            parsed = yamada.source.AppSourceParser.parseText(source);
            for index = 1:3
                testCase.verifyEqual(parsed.getComponentByName(names(index)).getProperty(paths(index)).LiteralValue, values{index});
            end
        end

        function pendingScopesRejectChangedInputs(testCase)
            % pendingScopesRejectChangedInputs Never reuse a pending scope after another document or catalog write.
            for kind = ["command", "metadata", "history"]
                registry = yamada.model.ComponentRegistry.current();
                [document, names] = makeFixture(registry, "nested");
                document.validatePropertyCommit();
                target = document.getComponentByName(names(1));
                document.setProperty(target.Id, struct("Path", "Tooltip", "Value", {"Pending"}));
                switch kind
                    case "command"
                        other = document.getComponentByName(names(end));
                        document.setProperty(other.Id, struct("Path", "Value", "Value", {3}));
                    case "metadata"
                        document.Metadata.OtherWriter = true;
                    case "history"
                        document.undo();
                end
                actual = document.validatePropertyCommit();
                testCase.verifyEqual(actual, yamada.validation.ModelValidator.validate(document));
            end
        end

        function preparedCommitsCanChainFullProofs(testCase)
            % preparedCommitsCanChainFullProofs Reuse complete pre-commit proofs across distinct edits without a post-check.
            registry = yamada.model.ComponentRegistry.current();
            [document, names] = makeFixture(registry, "nested");
            document.validatePropertyCommit();
            document.setProperty(document.getComponentByName(names(1)).Id, struct("Path", "Tooltip", "Value", {"First"}));
            document.setProperty(document.getComponentByName(names(2)).Id, struct("Path", "Tooltip", "Value", {"Second"}));
            actual = document.validatePropertyCommit();
            testCase.verifyEqual(actual, yamada.validation.ModelValidator.validate(document));
        end

        % Guarantee: a validation limited to some owners replaces only the findings of the checks it ran, whether it found something or nothing.
        % Failure mode: checking one owner that has no findings publishes an empty list, so an unchecked owner's callback warning and every source warning disappear.
        function ownerScopedValidationKeepsOtherFindings(testCase)
            % ownerScopedValidationKeepsOtherFindings Validate one owner at a time, then resolve the other owner's warning.
            source = strjoin(["classdef ScopedFindingApp < handle", "properties", "UIFigure", "Button", "Target", "end", ...
                "methods", "function app = ScopedFindingApp", "createComponents(app);", "end", ...
                "function createComponents(app)", "app.UIFigure = uifigure('Visible','off');", ...
                "app.Button = uibutton(app.UIFigure);", "app.Target = uibutton(app.UIFigure);", ...
                "app.Target.ButtonPushedFcn = @app.Missing;", "app.Target.Text = message;", ...
                "end", "end", "end"], newline);
            document = yamada.source.AppSourceParser.parseText(source);
            expected = ["source-expression|Target", "missing-callback-method|Target"];
            testCase.assertEqual(scopedFindingKeys(document), expected);
            for name = ["Button", "Target"]
                yamada.validation.ModelValidator.validate(document, name);
                testCase.verifyEqual(scopedFindingKeys(document), expected, name);
            end
            % Removing the binding resolves only the callback warning.
            target = document.getComponentByName("Target");
            document.applyCallbackAction(target.Id, "ButtonPushedFcn", "Disconnect");
            testCase.verifyEqual(scopedFindingKeys(document), "source-expression|Target");
            EditAssertions.verifySource(testCase, document);
        end

        % Guarantee: an edit whose baseline has no complete validation certifies only the checks it ran, and checks the rest before reuse.
        % Failure mode: the edit certifies the published findings as a complete validation, so later commits drop a warning that is not published.
        function editWithoutProvenBaselineChecksTheRest(testCase)
            % editWithoutProvenBaselineChecksTheRest Insert after another writer, with the published findings stale, then commit.
            source = strjoin(["classdef UnprovenBaselineApp < handle", "properties", "UIFigure", "Button", "Target", "end", ...
                "methods", "function app = UnprovenBaselineApp", "createComponents(app);", "end", ...
                "function createComponents(app)", "app.UIFigure = uifigure('Visible','off');", ...
                "app.Button = uibutton(app.UIFigure);", "app.Target = uipanel(app.UIFigure);", ...
                "app.Target.Units = 'normalized';", "end", "end", "end"], newline);
            document = yamada.source.AppSourceParser.parseText(source);
            testCase.assertEqual(scopedFindingKeys(document), "auto-resize-nonpixel-units|Target");

            % Another writer leaves no proven validation, and the published list no longer holds the warning.
            document.Metadata.OtherWriter = true;
            document.Diagnostics = yamada.model.Diagnostic.empty;
            document.insertComponent("uilabel", document.RootComponentId);
            actual = document.validatePropertyCommit();
            testCase.verifyEqual(actual, yamada.validation.ModelValidator.validate(document));
            testCase.verifyEqual(string({actual.Code}), "auto-resize-nonpixel-units");
        end
    end
end

function keys = scopedFindingKeys(document)
% scopedFindingKeys Name each published finding by its code and owner name, in published order.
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

function [document, names, depth] = makeFixture(registry, layout)
% makeFixture Build independent numeric owners under zero, one, or several grid ancestors.
arguments (Input)
    registry (1, 1) yamada.model.ComponentRegistry
    layout (1, 1) string
end
arguments (Output)
    document (1, 1) yamada.model.DocumentModel
    names (1, :) string
    depth (1, 1) double
end
document = yamada.model.NewAppFactory.createEmpty("ScopedValidationFixture");
parent = document.RootComponentId;
depth = double(layout ~= "absolute");
if layout == "nested", depth = 4; end
for index = 1:depth
    grid = document.insertComponent("uigridlayout", parent);
    setFixtureValues(document, grid, "RowHeight", repmat({"1x"}, 1, 12));
    setFixtureValues(document, grid, "ColumnWidth", {"1x"});
    parent = grid.Id;
end
names = strings(1, 0);
for index = 1:12
    component = document.insertComponent("uieditfield", parent, {"numeric"});
    if depth > 0
        setFixtureValues(document, component, "Layout.Row", index);
        setFixtureValues(document, component, "Layout.Column", 1);
    end
    names(end + 1) = component.Name; %#ok<AGROW>
end
source = yamada.source.NewAppGenerator().generate(document);
document = yamada.source.AppSourceParser.parseText(source);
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
