classdef (TestTags = {'fast', 'model', 'generation'}) PropertyEditTransactionTest < matlab.unittest.TestCase
    % PropertyEditTransactionTest Verify atomic source preflight and stable setting targets.
    %   The tests exercise requested values and history without executing the
    %   represented application or replacing its immutable source baseline.

    methods (Test)
        % Guarantee: edits are accepted only when the requested value is the effective value at every relevant source slot.
        % Failure mode: a later setter clamps the edit away, or a range valid at the end hides an assignment that errors earlier.
        function laterSetterCannotSilentlyDiscardARequestedValue(testCase)
            % laterSetterCannotSilentlyDiscardARequestedValue Preserve all live state when a replacement is clamped later.
            [document, registry, component] = testCase.sliderFixture();
            before = component.settingSnapshot();
            diagnostics = document.Diagnostics;
            testCase.verifyError(@() document.setProperty(component.Id, struct("Path", "Value", "Value", {30})), ...
                "yamada:DocumentModel:UnsafePropertyEdit");
            testCase.verifyEqual(component.getProperty("Value").LiteralValue, 20);
            testCase.verifyEqual(component.settingSnapshot(), before);
            testCase.verifyEqual(document.Diagnostics, diagnostics);
            testCase.verifyEqual(document.HistoryIndex, 0);
            testCase.verifyFalse(document.IsDirty);
        end

        function rawNoOpsStillCheckTheRequestedEffectiveValue(testCase)
            % rawNoOpsStillCheckTheRequestedEffectiveValue Do not silently accept the old literal when its actual effect differs.
            [document, registry, component] = testCase.sliderFixture();
            testCase.verifyError(@() document.setProperty(component.Id, struct("Path", "Value", "Value", {20})), ...
                "yamada:DocumentModel:UnsafePropertyEdit");
            changes = [yamada.model.PropertyTransaction.singleChange("Value", 20), ...
                yamada.model.PropertyTransaction.singleChange("Limits", [60 100])];
            testCase.verifyError(@() document.setProperty(component.Id, changes), ...
                "yamada:DocumentModel:UnsafePropertyEdit");
            testCase.verifyEqual(component.getProperty("Limits").LiteralValue, [50 100]);
            testCase.verifyEqual(document.HistoryIndex, 0);
        end

        % Guarantee: a batch is one history unit on the original occurrences, or changes nothing when rejected.
        % Failure mode: a batch creates several undo steps, appends new settings, or leaves partial values after rejection.
        function validBatchRetainsOneHistoryUnitAndOriginalSettingIds(testCase)
            % validBatchRetainsOneHistoryUnitAndOriginalSettingIds Resolve safe replacements through Undo and Redo.
            [document, registry, component] = testCase.sliderFixture();
            original = component.getSettings("Value");
            before = EditAssertions.capture(document);
            changes = [yamada.model.PropertyTransaction.singleChange("Value", 75), ...
                yamada.model.PropertyTransaction.singleChange("Limits", [60 100])];
            document.setProperty(component.Id, changes);
            EditAssertions.verifySource(testCase, document);
            after = EditAssertions.capture(document);
            testCase.verifyEqual(document.HistoryIndex, 1);
            states = document.getEffectivePropertyStates(component.Id);
            state = states(arrayfun(@(entry) entry.Definition.Path == "Value", states)).Resolution;
            testCase.verifyEqual(state.EffectiveValue, 75);
            testCase.verifyEqual(state.ExplicitValue, 75);
            testCase.verifyEqual(state.LastSettingId, original.Id);
            document.undo();
            states = document.getEffectivePropertyStates(component.Id);
            testCase.verifyEqual(states(arrayfun(@(entry) entry.Definition.Path == "Value", states)).Resolution.EffectiveValue, 50);
            testCase.verifyFalse(document.IsDirty);
            document.redo();
            testCase.verifyEqual(component.getSettings("Value").LiteralValue, 75);
            testCase.verifyEqual(component.getProperty("Value").LiteralValue, 75);
            EditAssertions.verifyReplay(testCase, document, before, after);
        end

        function finalRangeDoesNotHideAnInvalidIntermediateAssignment(testCase)
            % finalRangeDoesNotHideAnInvalidIntermediateAssignment Reject a value outside the range at its fixed source slot.
            % Guarantee and failure mode: shared with laterSetterCannotSilentlyDiscardARequestedValue.
            [document, registry, component] = testCase.sliderFixture();
            changes = [yamada.model.PropertyTransaction.singleChange("Value", 150), ...
                yamada.model.PropertyTransaction.singleChange("Limits", [120 200])];
            testCase.verifyError(@() document.setProperty(component.Id, changes), ...
                "yamada:DocumentModel:UnsafePropertyEdit");
            testCase.verifyEqual(document.HistoryIndex, 0);
        end

        function constructorBatchUsesItsFinalDomain(testCase)
            % constructorBatchUsesItsFinalDomain Keep constructor grouping distinct from sequential assignment checks.
            [document, registry, component] = testCase.sliderFixture( ...
                "app.Slider = uislider(app.UIFigure, Value=75, Limits=[50 100]);");
            changes = [yamada.model.PropertyTransaction.singleChange("Value", 150), ...
                yamada.model.PropertyTransaction.singleChange("Limits", [120 200])];
            document.setProperty(component.Id, changes);
            generated = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifySubstring(generated, "Value=150, Limits=[120 200]");
            testCase.verifyFalse(contains(generated, "app.Slider.Value ="));
            testCase.verifyEqual(document.HistoryIndex, 1);
        end

        % Guarantee: preflight handles edge documents and property-specific schemas.
        % Failure mode: a root-only document fails canvas resize, or table widths are validated as grid tracks.
        function rootOnlyDocumentsCanPreflightCanvasResize(testCase)
            % rootOnlyDocumentsCanPreflightCanvasResize Handle empty child collections independent of orientation.

            document = yamada.model.NewAppFactory.createEmpty("CanvasEdit");
            document.setProperty(document.RootComponentId, struct("Path", "Position", "Value", {[100 80 640 500]}));
            testCase.verifyEqual(document.getComponent(document.RootComponentId).getProperty("Position").LiteralValue, ...
                [100 80 640 500]);
            testCase.verifyEqual(document.HistoryIndex, 1);
        end

        function tableColumnWidthsUseTheirOwnSchema(testCase)
            % tableColumnWidthsUseTheirOwnSchema Distinguish table widths from grid track settings.

            document = yamada.model.NewAppFactory.createEmpty("TableWidths");
            component = document.insertComponent("uitable", document.RootComponentId);
            document.setProperty(component.Id, struct("Path", "Data", "Value", {reshape(1:6, 2, 3)}));
            changes = [yamada.model.PropertyTransaction.singleChange("ColumnWidth", 'fit'), ...
                yamada.model.PropertyTransaction.singleChange("ColumnEditable", true), ...
                yamada.model.PropertyTransaction.singleChange("ColumnSortable", true), ...
                yamada.model.PropertyTransaction.singleChange("ColumnFormat", {'bank'})];
            document.setProperty(component.Id, changes);
            testCase.verifyEqual(component.getProperty("ColumnWidth").LiteralValue, 'fit');
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors( ...
                yamada.validation.ModelValidator.validate(document)));
            grid = document.insertComponent("uigridlayout", document.RootComponentId);
            testCase.verifyError(@() document.setProperty(grid.Id, struct("Path", "ColumnWidth", "Value", {'fit'})), ...
                "yamada:DocumentModel:UnsafePropertyEdit");
        end

        function rejectedBatchDoesNotChangeLiveValuesHistoryOrDiagnostics(testCase)
            % rejectedBatchDoesNotChangeLiveValuesHistoryOrDiagnostics Keep candidate failures isolated.
            % Guarantee and failure mode: shared with validBatchRetainsOneHistoryUnitAndOriginalSettingIds.

            [document, registry, component] = testCase.fixture();
            originalDiagnostics = document.Diagnostics;
            before = component.settingSnapshot();
            captured = EditAssertions.capture(document);
            changes = [yamada.model.PropertyTransaction.singleChange("Text", "Changed"), ...
                yamada.model.PropertyTransaction.singleChange("Position", [1 2 3])];
            testCase.verifyError(@() document.setProperty(component.Id, changes), ...
                "yamada:DocumentModel:UnsafePropertyEdit");
            testCase.verifyEqual(component.getProperty("Text").LiteralValue, "First");
            testCase.verifyEqual(component.getProperty("Position").LiteralValue, [10 20 100 30]);
            testCase.verifyEqual(component.settingSnapshot(), before);
            testCase.verifyEqual(document.HistoryIndex, 0);
            testCase.verifyFalse(document.IsDirty);
            testCase.verifyEqual(document.Diagnostics, originalDiagnostics);
            testCase.verifyEqual(document.GeneratedText, "");
            EditAssertions.verifyUnchanged(testCase, document, captured);
            EditAssertions.verifySource(testCase, document);
        end

        function acceptedEditKeepsOriginalOccurrenceAndIgnoresNoOpRequests(testCase)
            % acceptedEditKeepsOriginalOccurrenceAndIgnoresNoOpRequests Record one change against the same source slot.

            [document, registry, component] = testCase.fixture();
            original = component.getSettings("Text");
            document.setProperty(component.Id, struct("Path", "Text", "Value", {"Changed"}));
            testCase.verifyEqual(component.getSettings("Text").Id, original.Id);
            testCase.verifyEqual(component.getSettings("Text").LiteralValue, "Changed");
            document.setProperty(component.Id, struct("Path", "Text", "Value", {"Changed"}));
            document.setProperty(component.Id, ...
                yamada.model.PropertyTransaction.singleChange("Text", "Changed"));
            testCase.verifyEqual(document.HistoryIndex, 1);
            document.undo();
            testCase.verifyEqual(component.getProperty("Text").LiteralValue, "First");
            testCase.verifyFalse(document.IsDirty);
        end

        % Guarantee: committing the value a coupled setting already has changes nothing, whatever edit came before.
        % Failure mode: the setting order of the earlier edit is applied a second time, and an internal assertion refuses the commit.
        function repeatedValueAfterAnotherEditChangesNothing(testCase)
            % repeatedValueAfterAnotherEditChangesNothing Commit unchanged limits after an insertion moved every later setting.
            source = join(["classdef RepeatApp < handle", "properties", "Figure", "Panel", "Slider", "end", ...
                "methods", "function app = RepeatApp", "app.Figure = uifigure();", "app.Panel = uipanel(app.Figure);", ...
                "app.Slider = uislider(app.Figure);", "app.Slider.Limits = [0 9];", "end", "end", "end"], newline);
            document = yamada.source.AppSourceParser.parseText(source);
            document.commitPropertyChanges(document.getComponentByName("Panel").Id, struct("Path", "Title", "Value", "Before"));
            edited = document.CurrentText;
            index = document.HistoryIndex;
            document.commitPropertyChanges(document.getComponentByName("Slider").Id, struct("Path", "Limits", "Value", [0 9]));
            testCase.verifyEqual(document.CurrentText, edited);
            testCase.verifyEqual(document.HistoryIndex, index);
        end

        % Guarantee: edits and history use token locations only from the matching source version.
        % Failure mode: a stale token location overwrites unrelated text after the source changed.
        function changedSourceBaselineIsRejectedBeforeUsingOldTokenLocations(testCase)
            % changedSourceBaselineIsRejectedBeforeUsingOldTokenLocations Detect a source-version mismatch.

            [document, registry, component] = testCase.fixture();
            document.OriginalText = "% changed outside parser" + newline + document.OriginalText;
            [source, diagnostics] = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyEqual(source, "");
            testCase.verifyTrue(any(string({diagnostics.Code}) == "stale-source-snapshot"));
            testCase.verifyError(@() document.setProperty(component.Id, struct("Path", "Text", "Value", {"Changed"})), ...
                "yamada:DocumentModel:UnsafePropertyEdit");
            testCase.verifyEqual(component.getProperty("Text").LiteralValue, "First");
            testCase.verifyEqual(document.HistoryIndex, 0);
            testCase.verifyFalse(document.IsDirty);
        end

        function historyRefusesAReboundSourceOccurrence(testCase)
            % historyRefusesAReboundSourceOccurrence Leave the history cursor unchanged on stale targets.

            [document, ~, component] = testCase.fixture();
            document.setProperty(component.Id, struct("Path", "Text", "Value", {"Changed"}));
            entry = component.getProperty("Text");
            entry.Metadata.SourceSettingId = entry.Metadata.SourceSettingId + 1000;
            testCase.verifyError(@() document.undo(), "yamada:DocumentModel:StalePropertySetting");
            testCase.verifyEqual(document.HistoryIndex, 1);
            testCase.verifyEqual(entry.LiteralValue, "Changed");
        end
    end

    methods (Static, Access = private)
        function [document, registry, component] = sliderFixture(initialization)
            % sliderFixture Parse an owned range-dependent component without executing its app.
            arguments (Input)
                initialization (1, :) string = ["app.Slider = uislider(app.UIFigure);", ...
                    "app.Slider.Value = 20;", "app.Slider.Limits = [50 100];"]
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                registry (1, 1) yamada.model.ComponentRegistry
                component (1, 1) yamada.model.ComponentRecord
            end
            registry = yamada.model.ComponentRegistry.current();
            source = strjoin(["classdef StateEditApp < handle", "properties", ...
                "UIFigure matlab.ui.Figure", "Slider matlab.ui.control.Slider", "end", "methods", ...
                "function app = StateEditApp", "createComponents(app);", "end", ...
                "function createComponents(app)", "app.UIFigure = uifigure(Visible='off');", ...
                initialization, "end", "end", "end"], sprintf("\r\n"));
            document = yamada.source.AppSourceParser.parseText(source);
            component = document.getComponentByName("Slider");
        end

        function [document, registry, component] = fixture()
            % fixture Parse an owned label initializer without constructing its UI.
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                registry (1, 1) yamada.model.ComponentRegistry
                component (1, 1) yamada.model.ComponentRecord
            end

            registry = yamada.model.ComponentRegistry.current();
            source = strjoin(["classdef EditApp < handle", ...
                "    properties", "        UIFigure matlab.ui.Figure", ...
                "        Label matlab.ui.control.Label", "    end", "    methods", ...
                "        function app = EditApp", "            createComponents(app);", "        end", ...
                "        function createComponents(app)", ...
                "            app.UIFigure = uifigure(""Visible"", ""off"");", ...
                "            app.Label = uilabel(app.UIFigure, Text=""First"");", ...
                "            app.Label.Position = [10 20 100 30];", ...
                "        end", "    end", "end"], sprintf("\r\n"));
            document = yamada.source.AppSourceParser.parseText(source);
            component = document.getComponentByName("Label");
        end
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
