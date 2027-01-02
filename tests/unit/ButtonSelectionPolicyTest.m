classdef (TestTags = {'fast', 'model', 'parser', 'generation', 'lifecycle'}) ButtonSelectionPolicyTest < matlab.unittest.TestCase
    % ButtonSelectionPolicyTest Verify group-wide state, source ordering, and atomic edits.
    %   Fixtures are parsed as data; native contracts live in the separate UI test.

    methods (Test)
        % Guarantee: group selection reports proven errors and unknown states, without hiding or inventing them.
        % Failure mode: a later valid Value masks an earlier error, or an unresolved reference falls back to a stale literal.
        function unreviewedLiteralDoesNotInvalidateGroupSelection(testCase)
            % unreviewedLiteralDoesNotInvalidateGroupSelection Allow unaudited stored literals without poisoning modeled selection.
            [document, registry] = fixture("app.Group.ContextMenu = [];");
            testCase.verifyEqual(values(document, registry), [1 0]);
            second = document.getComponentByName("Second");
            document.setProperty(second.Id, struct("Path", "Value", "Value", {1}));
            testCase.verifyEqual(values(document, registry), [0 1]);
        end

        function invalidIntermediateSelectionIsNotHidden(testCase)
            % invalidIntermediateSelectionIsNotHidden Retain proven errors even when a later Value selects a child.
            [document, registry] = fixture(["app.Group.SelectedObject = [];"; "app.First.Value = 1;"]);
            diagnostics = yamada.validation.ModelValidator.validate(document);
            testCase.verifyTrue(any(string({diagnostics.Code}) == "invalid-property-sequence"));
        end

        function forwardSelectionReferenceRetainsItsFailure(testCase)
            % forwardSelectionReferenceRetainsItsFailure A later valid Value cannot repair an earlier invalid handle.
            % The spaced spelling names the same child, so it reports the same failure.
            [~, ~, source] = fixture("app.Second.Value = 1;");
            for reference = ["app.Second", "app . Second"]
                text = replace(source, "app.Second = uiradiobutton(app.Group);", ...
                    "app.Group.SelectedObject = " + reference + ";" + newline + "app.Second = uiradiobutton(app.Group);");
                document = yamada.source.AppSourceParser.parseText(text);
                diagnostics = yamada.validation.ModelValidator.validate(document);
                testCase.verifyTrue(any(string({diagnostics.Code}) == "invalid-property-sequence"), reference);
            end
        end

        % Guarantee: the modeled selection follows MATLAB button-group semantics for creation order, later settings, zero values, and references.
        % Failure mode: the model uses Children order or ignores a later sibling setting, so the Inspector shows a different selection from run time.
        function firstCreatedChildIsSelectedWithoutExplicitValue(testCase)
            % firstCreatedChildIsSelectedWithoutExplicitValue Use creation order instead of Children order.
            [document, registry] = fixture("");
            testCase.verifyEqual(values(document, registry), [1 0]);
        end

        function laterSiblingSettingOverridesAnEarlierExplicitValue(testCase)
            % laterSiblingSettingOverridesAnEarlierExplicitValue Keep the original source occurrence intact.
            [document, registry] = fixture(["app.First.Value = 1;"; "app.Second.Value = 1;"]);
            testCase.verifyEqual(values(document, registry), [0 1]);
            first = document.getComponentByName("First");
            testCase.verifyEqual(first.getProperty("Value").LiteralValue, 1);
            testCase.verifyEqual(numel(first.getSettings("Value")), 1);
            testCase.verifyError(@() document.setProperty(first.Id, struct("Path", "Value", "Value", {1})), ...
                "yamada:DocumentModel:UnsafePropertyEdit");
            testCase.verifyFalse(document.IsDirty);
        end

        function zeroSelectsTheOtherChildByCreationOrder(testCase)
            % zeroSelectsTheOtherChildByCreationOrder Model the documented zero-value fallback.
            [document, registry] = fixture("app.First.Value = 0;");
            testCase.verifyEqual(values(document, registry), [0 1]);
        end

        % Guarantee: edits that change group selection emit source where it gives the modeled selection.
        % Failure mode: a new assignment is placed before the sibling it needs, or Paste emits the selection before all buttons exist.
        function deletionRetargetsSelectedObject(testCase)
            % deletionRetargetsSelectedObject Keep the surviving button selection source-owned and undoable.
            % Only the name is replaced, so the continuation and its comment survive.
            [document, registry] = fixture("app.Group.SelectedObject = app. ... keep" + newline + "Second;");
            before = document.CurrentText;
            group = document.getComponentByName("Group");
            second = document.getComponentByName("Second");
            document.removeSubtree(second.Id);
            testCase.verifySubstring(document.CurrentText, "app. ... keep" + newline + "First;");
            testCase.verifyEqual(yamada.source.ComponentReference.expressionName( ...
                group.getProperty("SelectedObject").SourceExpression), "First");
            document.undo();
            testCase.verifyEqual(document.CurrentText, before);
            document.redo();
            testCase.verifyEqual(yamada.source.ComponentReference.expressionName( ...
                group.getProperty("SelectedObject").SourceExpression), "First");
        end

        function ownedSelectedObjectReferenceDeterminesChildValues(testCase)
            % ownedSelectedObjectReferenceDeterminesChildValues Resolve a simple reference without evaluating it.
            % Guarantee and failure mode: shared with firstCreatedChildIsSelectedWithoutExplicitValue.
            % MATLAB reads spacing, tabs, and continuations around each dot as the same reference.
            [~, registry, plain] = fixture("app.Group.SelectedObject = app.Second;");
            spellings = [ ...
                replace(plain, "app.Group.SelectedObject = app.Second;", "app.Group.SelectedObject = app . Second;"), ...
                replace(plain, "app.Group.SelectedObject = app.Second;", "app.Group.SelectedObject = app." + char(9) + "Second;"), ...
                replace(plain, "app.Group.SelectedObject = app.Second;", "app.Group .SelectedObject = app.Second;"), ...
                replace(plain, "app.Group.SelectedObject = app.Second;", "app. ... keep" + newline + "Group.SelectedObject = app.Second;"), ...
                replace(plain, "app.Second = uiradiobutton(app.Group);", "app . Second = uiradiobutton(app . Group);")];
            for source = [plain spellings]
                document = yamada.source.AppSourceParser.parseText(source);
                testCase.verifyEqual(values(document, registry), [0 1], source);
                group = document.getComponentByName("Group");
                testCase.verifyNumElements(group.Children, 2, source);
                testCase.verifyEqual(group.getProperty("SelectedObject").ValueKind, "expression", source);
            end
        end

        function unresolvedReferenceInvalidatesChildrenUntilDefiniteSelection(testCase)
            % unresolvedReferenceInvalidatesChildrenUntilDefiniteSelection Never fall back to stale literals.
            % Guarantee and failure mode: shared with unreviewedLiteralDoesNotInvalidateGroupSelection.
            [document, registry] = fixture("app.Group.SelectedObject = [app.First];");
            first = document.getComponentByName("First");
            states = document.getEffectivePropertyStates(first.Id);
            testCase.verifyFalse(states(arrayfun(@(item) item.Definition.Path == "Value", states)).Resolution.IsKnown);
            [document, registry] = fixture(["app.Group.SelectedObject = [app.First];"; "app.First.Value = 1;"]);
            testCase.verifyEqual(values(document, registry), [1 0]);
        end

        function pendingSelectionUsesTheWholeEmittedCandidate(testCase)
            % pendingSelectionUsesTheWholeEmittedCandidate Share placement with generation and saved checkpoints.
            % Guarantee and failure mode: shared with deletionRetargetsSelectedObject.
            [document, registry] = fixture("");
            second = document.getComponentByName("Second");
            document.setProperty(second.Id, struct("Path", "Value", "Value", {1}));
            testCase.verifyEqual(values(document, registry), [0 1]);
            source = yamada.source.RoundTripGenerator().generate(document);
            checkpoint = yamada.model.SavedSourceCheckpoint(document, source, "SelectionApp.m");
            testCase.verifyNotEmpty(checkpoint);
            document.undo();
            testCase.verifyEqual(values(document, registry), [1 0]);
            document.redo();
            testCase.verifyEqual(values(document, registry), [0 1]);
        end

        function newZeroIsPlacedAfterAnotherSiblingExists(testCase)
            % newZeroIsPlacedAfterAnotherSiblingExists Reject invalid early slots and use a proven later slot.
            [document, registry] = fixture("");
            first = document.getComponentByName("First");
            document.setProperty(first.Id, struct("Path", "Value", "Value", {0}));
            testCase.verifyEqual(values(document, registry), [0 1]);
            source = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyLessThan(strfind(source, "app.Second = uiradiobutton"), ...
                strfind(source, "app.First.Value = 0;"));
        end

        function copiesEffectiveSelectionAfterAllSiblingCreations(testCase)
            % copiesEffectiveSelectionAfterAllSiblingCreations Preserve implicit selection and the original explicit assignment.
            [~, registry, source] = fixture("app.Second.Value = 1;");
            source = replace(source, "uibuttongroup(app.UIFigure)", "uibuttongroup(app.UIFigure, Position=[10 20 200 120])");
            document = yamada.source.AppSourceParser.parseText(source);
            group = document.getComponentByName("Group");
            snapshot = document.copySubtree(group.Id);
            pasted = document.pasteSubtree(snapshot, document.RootComponentId);
            children = document.Components(string({document.Components.ParentId}) == pasted.Id);
            first = children(1);
            second = children(2);
            states = document.getEffectivePropertyStates(first.Id);
            testCase.verifyEqual(states(arrayfun(@(item) item.Definition.Path == "Value", states)).Resolution.EffectiveValue, 0);
            states = document.getEffectivePropertyStates(second.Id);
            testCase.verifyEqual(states(arrayfun(@(item) item.Definition.Path == "Value", states)).Resolution.EffectiveValue, 1);
            source = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyEmpty(first.getSettings("Value"));
            testCase.verifyLessThan(strfind(source, "app." + second.Name + " = uiradiobutton"), ...
                strfind(source, "app." + second.Name + ".Value = 1;"));
        end

        function generatedLegacyConstructorValueParticipates(testCase)
            % generatedLegacyConstructorValueParticipates Replay raw constructor pairs before final assignments.
            % Guarantee and failure mode: shared with firstCreatedChildIsSelectedWithoutExplicitValue.
            % The new document has no source yet, so the new-app generator emits every record.
            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("LegacySelection");
            group = yamada.model.ComponentRecord("legacy-group", "Group", "uibuttongroup", ...
                registry.get("uibuttongroup").DeclaredType);
            document.addComponent(group, document.RootComponentId);
            definition = registry.get("uiradiobutton");
            first = yamada.model.ComponentRecord("legacy-first", "First", "uiradiobutton", definition.DeclaredType);
            document.addComponent(first, group.Id);
            second = yamada.model.ComponentRecord("legacy-second", "Second", "uiradiobutton", definition.DeclaredType);
            second.CreationArguments = {"Value", 1};
            document.addComponent(second, group.Id);
            states = document.getEffectivePropertyStates(second.Id);
            testCase.verifyEqual(states(arrayfun(@(item) item.Definition.Path == "Value", states)).Resolution.EffectiveValue, 1);
            source = yamada.source.NewAppGenerator().generate(document);
            parsed = yamada.source.AppSourceParser.parseText(source);
            copied = parsed.getComponentByName(second.Name);
            states = parsed.getEffectivePropertyStates(copied.Id);
            testCase.verifyEqual(states(arrayfun(@(item) item.Definition.Path == "Value", states)).Resolution.EffectiveValue, 1);
        end

        function toggleChildrenParticipateInTheSameSelection(testCase)
            % toggleChildrenParticipateInTheSameSelection Share the finite group contract across button types.
            [~, registry, source] = fixture("app.Second.Value = 1;");
            source = replace(source, "uiradiobutton", "uitogglebutton");
            source = replace(source, "matlab.ui.control.RadioButton", "matlab.ui.control.ToggleButton");
            document = yamada.source.AppSourceParser.parseText(source);
            testCase.verifyEqual(values(document, registry), [0 1]);
        end
    end
end

function [document, registry, source] = fixture(tail)
% fixture Build an owned group with two children and optional final source writes.
arguments (Input)
    tail string
end
arguments (Output)
    document (1, 1) yamada.model.DocumentModel
    registry (1, 1) yamada.model.ComponentRegistry
    source (1, 1) string
end
registry = yamada.model.ComponentRegistry.current();
source = strjoin(["classdef SelectionApp < handle"; "properties"; ...
    "UIFigure matlab.ui.Figure"; "Group matlab.ui.container.ButtonGroup"; ...
    "First matlab.ui.control.RadioButton"; "Second matlab.ui.control.RadioButton"; "end"; ...
    "methods"; "function app = SelectionApp"; "createComponents(app);"; "end"; ...
    "function createComponents(app)"; "app.UIFigure = uifigure(Visible='off');"; ...
    "app.Group = uibuttongroup(app.UIFigure);"; "app.First = uiradiobutton(app.Group);"; ...
    "app.Second = uiradiobutton(app.Group);"; reshape(tail, [], 1); "end"; "end"; "end"], newline) + newline;
document = yamada.source.AppSourceParser.parseText(source);
end

function result = values(document, registry)
% values Return known values in fixture declaration order rather than native child order.
arguments (Input)
    document (1, 1) yamada.model.DocumentModel
    registry (1, 1) yamada.model.ComponentRegistry
end
arguments (Output)
    result (1, 2) double
end
result = nan(1, 2);
names = ["First", "Second"];
for index = 1:2
    component = document.getComponentByName(names(index));
    states = document.getEffectivePropertyStates(component.Id);
    state = states(arrayfun(@(item) item.Definition.Path == "Value", states)).Resolution;
    if state.IsKnown, result(index) = state.EffectiveValue; end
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
