classdef (TestTags = {'fast', 'model', 'generation'}) SettingIndexTest < matlab.unittest.TestCase
    % SettingIndexTest Verify canonical value ownership, maintained indexes and primary-only property history.
    methods (Test)
        % Guarantee: maintained setting indexes stay ordered, independent of callers, and equal to a full parse through edits and history.
        % Failure mode: an index update misses an owner, exposes a mutable view, or diverges after Paste and Undo.
        function sourceViewsAreIndependentAndRemainOrdered(testCase)
            % sourceViewsAreIndependentAndRemainOrdered Keep source order distinct from component membership and caller copies.
            [document, registry] = fixture();
            [values, owners] = document.settingsInSourceOrder();
            before = values;
            testCase.verifyFalse(isa(values, "handle"));
            testCase.verifyEqual(numel(values), sum(arrayfun(@(item) numel(item.Settings), document.Components)));
            starts = arrayfun(@(item) item.SourceSpan.StartOffset, values);
            testCase.verifyGreaterThanOrEqual(diff(starts), zeros(1, numel(starts) - 1));
            for owner = document.Components
                selected = values(owners == owner.Id);
                testCase.verifyEqual(sort(string({selected.Id})), sort(string({owner.Settings.Id})));
            end
            owner = document.getComponentByName("TopLeftLabel");
            document.setProperty(owner.Id, struct("Path", "Text", "Value", {"A longer value"}));
            testCase.verifyEqual(values, before);
            current = owner.Settings;
            record = current(1).toStruct();
            independent = yamada.model.PropertySetting(record.Path, record.Value, record.Location);
            independent = independent.withLiteral("Independent copy");
            testCase.verifyNotEqual(owner.Settings(1).LiteralValue, independent.LiteralValue);
            verifyIndexes(testCase, document, registry);
        end

        function pastedValuesRemainIndependentAcrossHistory(testCase)
            % pastedValuesRemainIndependentAcrossHistory Preserve canonical source views and frozen copy data after publication.
            for name = ["TopLeftLabel", "CenterPanel"]
                [document, registry] = fixture();
                original = document.getComponentByName(name);
                snapshot = document.copySubtree(original.Id);
                frozen = snapshot.Records;
                before = document.CurrentText;
                entry = original.getProperty("BackgroundColor");
                hadColor = ~isempty(entry); value = [];
                if hadColor, value = entry.LiteralValue; end
                pasted = document.pasteSubtree(snapshot, original.ParentId);
                verifyIndexes(testCase, document, registry);
                document.setProperty(pasted.Id, struct("Path", "BackgroundColor", "Value", {[0.11 0.22 0.33]}));
                testCase.verifyEqual(snapshot.Records, frozen);
                if hadColor
                    testCase.verifyEqual(original.getProperty("BackgroundColor").LiteralValue, value);
                else
                    testCase.verifyEmpty(original.getProperty("BackgroundColor"));
                end
                verifyIndexes(testCase, document, registry);
                document.undo(); document.undo();
                testCase.verifyEqual(document.CurrentText, before);
                verifyIndexes(testCase, document, registry);
                document.redo(); verifyIndexes(testCase, document, registry);
                document.redo(); verifyIndexes(testCase, document, registry);
            end
        end

        function historyRetainsPrimaryPatchesAndOnlyNewOccurrenceIdentities(testCase)
            % historyRetainsPrimaryPatchesAndOnlyNewOccurrenceIdentities Exclude derived positions and whole setting snapshots.
            % Guarantee: history stores only primary patches and new identities, not derived snapshots.
            % Failure mode: history stores whole setting snapshots that become stale, or memory grows with document size per edit.
            [document, registry] = fixture();
            initial = document.CurrentText;
            owner = document.getComponentByName("TopLeftLabel");
            originalIds = string({owner.Settings.Id});
            document.setProperty(owner.Id, struct("Path", "Text", "Value", {"Longer text"}));
            replaced = document.History{end};
            testCase.verifyEqual(replaced.Kind, "source-property");
            testCase.verifyFalse(isfield(replaced, "BeforeSettings"));
            testCase.verifyFalse(isfield(replaced, "AfterSettings"));
            testCase.verifyFalse(isfield(replaced, "BeforeArguments"));
            testCase.verifyEmpty(replaced.SettingIdentities.Added);
            testCase.verifyEmpty(replaced.SettingIdentities.Removed);
            document.setProperty(owner.Id, struct("Path", "Tooltip", "Value", {"New setting"}));
            inserted = document.History{end};
            testCase.verifyEqual(numel(inserted.SettingIdentities.Added), 1);
            testCase.verifyFalse(any(isfield(inserted.SettingIdentities.Added, ...
                ["SourceSpan", "ValueSpan", "ScopeSpan", "Sequence", "Location", "Value"])));
            saved = document.CurrentText;
            ids = string({owner.Settings.Id});
            document.undo(); document.undo();
            testCase.verifyEqual(document.CurrentText, initial);
            testCase.verifyEqual(string({owner.Settings.Id}), originalIds);
            verifyIndexes(testCase, document, registry);
            document.redo(); document.redo();
            testCase.verifyEqual(document.CurrentText, saved);
            testCase.verifyEqual(string({owner.Settings.Id}), ids);
            verifyIndexes(testCase, document, registry);
        end

        function distinctEditsAndHistoryMatchFullParse(testCase)
            % distinctEditsAndHistoryMatchFullParse Preserve current values and every range after different owner edits.
            % Guarantee and failure mode: shared with sourceViewsAreIndependentAndRemainOrdered.
            [document, registry] = fixture();
            operations = {"TopLeftLabel", "Text", "Long replacement"; "CenterLabel", "Tooltip", "New tooltip"; ...
                "BottomRightButton", "FontSize", 23; "TopLeftLabel", "FontColor", [0.1 0.2 0.3]};
            for index = 1:size(operations, 1)
                owner = document.getComponentByName(operations{index, 1});
                document.setProperty(owner.Id, struct("Path", operations{index, 2}, "Value", {operations{index, 3}}));
                verifyIndexes(testCase, document, registry);
            end
            for index = 1:4, document.undo(); verifyIndexes(testCase, document, registry); end
            for index = 1:4, document.redo(); verifyIndexes(testCase, document, registry); end
        end

        % Guarantee: an edit, Undo, or Redo may leave the document without any setting.
        % Failure mode: emptying the only storage slot raises a sorting error, so the edit or its Undo fails.
        function theOnlySettingCanBeAddedAndRemoved(testCase)
            % theOnlySettingCanBeAddedAndRemoved Cross between one setting and none in both directions.
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            path = fullfile(folder, "OneSettingApp.m");
            panel = @(document) document.getComponentByName("Panel").Id;
            cases = { ...
                "", @(document) document.setProperty(panel(document), struct("Path", "Title", "Value", {"New"})), 1; ...
                "", @(document) document.applyCallbackAction(document.RootComponentId, "SizeChangedFcn", "New", "resized"), 1; ...
                "app.Panel.Title = ""Only"";", @(document) document.removeSubtree(panel(document)), 0};
            for index = 1:size(cases, 1)
                writelines(["classdef OneSettingApp < handle", "properties", "UIFigure matlab.ui.Figure", ...
                    "Panel matlab.ui.container.Panel", "end", "methods", "function app = OneSettingApp", ...
                    "createComponents(app);", "end", "function createComponents(app)", "app.UIFigure = uifigure();", ...
                    "app.Panel = uipanel(app.UIFigure);", cases{index, 1}, "end", "end", "end"], path);
                document = yamada.source.AppSourceParser.parseFile(path);
                before = EditAssertions.capture(document);
                testCase.assertNumElements([document.Components.Settings], 1 - cases{index, 3});
                edit = cases{index, 2};
                edit(document);
                testCase.verifyNumElements([document.Components.Settings], cases{index, 3});
                EditAssertions.verifySource(testCase, document, before);
                EditAssertions.verifyReplay(testCase, document, before, EditAssertions.capture(document));
            end
        end

        % Guarantee: recycled storage slots never affect order or expose deleted values.
        % Failure mode: a reused slot reorders constructor arguments or returns a deleted setting's value.
        function constructorOrderDoesNotFollowRecycledSlotNumbers(testCase)
            % constructorOrderDoesNotFollowRecycledSlotNumbers Derive constructor ordinals from physical pair order.
            store = yamada.model.SourceSettingStore();
            dummy = yamada.model.PropertySetting("Text", "temporary", struct("SourceSpan", omal.SourceSpan(1, 9)));
            released = store.replace("removed", zeros(1, 0), dummy);
            location = struct("Method", "nameValue", "Syntax", "quotedPair", "StatementId", "factory", ...
                "SourceSpan", omal.SourceSpan(20, 80), "SourceSnapshotId", "epoch");
            location.Id = 1; location.ValueSpan = omal.SourceSpan(40, 43);
            first = yamada.model.PropertySetting("Text", "first", location);
            location.Id = 3; location.ValueSpan = omal.SourceSpan(60, 63);
            last = yamada.model.PropertySetting("Tooltip", "last", location);
            slots = store.replace("owner", zeros(1, 0), [first last]);
            store.replace("removed", released, yamada.model.PropertySetting.empty);
            location.Id = 2; location.ValueSpan = omal.SourceSpan(50, 53);
            middle = yamada.model.PropertySetting("Tag", "middle", location);
            slots = store.replace("owner", slots, [first middle last]);
            testCase.verifyEqual(slots, [store.get(slots).Id]);
            batch = yamada.source.SourcePatchBatch(string(repmat('x', 1, 100)));
            execution = struct("RangeStarts", 20, "RangeEnds", 80, "Visits", 1, "Assignment", 0, "Creation", 10);
            projection = store.prepare(batch, execution, "unrelated");
            store.publish(projection);
            current = store.get(slots);
            testCase.verifyEqual([current.Sequence], [11 12 13]);
        end

        function storesReleaseRemovedSlotsWithoutSharingValues(testCase)
            % storesReleaseRemovedSlotsWithoutSharingValues Reuse storage slots without exposing deleted settings or stale order.
            store = yamada.model.SourceSettingStore();
            first = yamada.model.PropertySetting("Text", "first", struct("SourceSpan", omal.SourceSpan(10, 30)));
            second = yamada.model.PropertySetting("Text", "second", struct("SourceSpan", omal.SourceSpan(2, 8)));
            a = store.replace("a", zeros(1, 0), first);
            b = store.replace("b", zeros(1, 0), second);
            [values, owners] = store.inSourceOrder();
            testCase.verifyEqual(owners, ["b", "a"]);
            store.replace("a", a, yamada.model.PropertySetting.empty);
            c = store.replace("c", zeros(1, 0), first);
            testCase.verifyGreaterThan(c, max([a b]));
            testCase.verifyEqual(store.get(b).LiteralValue, second.LiteralValue);
            testCase.verifyEqual([values.LiteralValue], [second.LiteralValue first.LiteralValue]);
            [~, owners] = store.inSourceOrder();
            testCase.verifyEqual(owners, ["b", "c"]);
        end
    end
end

function [document, registry] = fixture()
% fixture Parse an owned handle-app input with one document-owned setting store.
arguments (Output)
    document (1, 1) yamada.model.DocumentModel
    registry (1, 1) yamada.model.ComponentRegistry
end
registry = yamada.model.ComponentRegistry.current();
root = fileparts(fileparts(fileparts(mfilename("fullpath"))));
document = yamada.source.AppSourceParser.parseText(string(fileread(fullfile(root, ...
    "tests", "fixtures", "SmallPreviewFixtureApp.m"))));
end

function verifyIndexes(testCase, document, registry)
% verifyIndexes Compare canonical membership, settings and source spans with independent full parsing.
arguments (Input)
    testCase (1, 1) matlab.unittest.TestCase
    document (1, 1) yamada.model.DocumentModel
    registry (1, 1) yamada.model.ComponentRegistry
end
[settings, owners] = document.settingsInSourceOrder();
parsed = yamada.source.AppSourceParser.parseText(document.CurrentText);
for owner = document.Components
    other = parsed.getComponentByName(owner.Name);
    testCase.verifyEqual(owner.SourceSpans, other.SourceSpans);
    testCase.verifyEqual(numel(owner.Settings), numel(other.Settings));
    testCase.verifyEqual(sort(string({settings(owners == owner.Id).Id})), sort(string({owner.Settings.Id})));
    for index = 1:numel(owner.Settings)
        actual = owner.Settings(index); expected = other.Settings(index);
        for field = ["Path", "LiteralValue", "ValueKind", "SourceSpan", "ValueSpan", "NameSpan", "PairSpan", "ScopeSpan", "Sequence", "IsCertain"]
            testCase.verifyEqual(actual.(field), expected.(field));
        end
    end
end
testCase.verifyEqual(document.evaluationContext().inputs(), yamada.model.EvaluationContext(document).inputs());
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
