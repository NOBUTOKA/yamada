classdef (TestTags = {'fast', 'model', 'generation'}) SubtreeDeletionTest < matlab.unittest.TestCase
    % SubtreeDeletionTest Verify atomic subtree deletion and conservative source ownership.
    %   Tests exercise generated and opened documents without running application code.

    methods (Test)
        function deletesNestedTreeAsOneHistoryStep(testCase)
            % deletesNestedTreeAsOneHistoryStep Preserve exact collection and child ordering on undo.
            % Guarantee: deleting a subtree is one undo step that restores exact collection and child order.
            % Failure mode: Undo restores children in a different order or needs several steps.
            [document, registry, panel] = SubtreeDeletionTest.fixture();
            sibling = document.insertComponent("uilabel", document.RootComponentId);
            before = document.Components;
            children = document.getComponent(document.RootComponentId).Children;
            document.markSaved();
            history = document.HistoryIndex;
            captured = EditAssertions.capture(document);
            document.removeSubtree(panel.Id);
            EditAssertions.verifySource(testCase, document);
            EditAssertions.verifyReplay(testCase, document, captured, EditAssertions.capture(document));
            testCase.verifyEqual(document.HistoryIndex, history + 1);
            testCase.verifyEqual(string({document.Components.Id}), [document.RootComponentId sibling.Id]);
            document.undo();
            testCase.verifyEqual(document.Components, before);
            testCase.verifyEqual(document.getComponent(document.RootComponentId).Children, children);
            testCase.verifyFalse(document.IsDirty);
            document.redo();
            testCase.verifyEmpty(document.getComponent(panel.Id));
        end

        % Guarantee: deletion removes exactly the subtree's owned source and treats only real code as external references.
        % Failure mode: deletion leaves dangling app.<Name> lines, refuses because of a comment or string mention, or uses ownership changed after planning.
        function openedSourceAllowsInternalParentReferences(testCase)
            % openedSourceAllowsInternalParentReferences Remove all owned subtree spans together.
            [original, registry, panel] = SubtreeDeletionTest.fixture();
            source = yamada.source.NewAppGenerator().generate(original);
            document = yamada.source.AppSourceParser.parseText(source);
            panel = document.getComponentByName(panel.Name);
            before = document.OriginalText;
            document.removeSubtree(panel.Id);
            [after, diagnostics] = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
            testCase.verifyFalse(contains(after, "app." + panel.Name));
            reopened = yamada.source.AppSourceParser.parseText(after);
            testCase.verifyEqual(numel(reopened.Components), 1);
            document.undo();
            restored = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyEqual(restored, before);
            document.redo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), after);
        end

        function commentsAndStringsAreNotExternalReferences(testCase)
            % commentsAndStringsAreNotExternalReferences Ignore textual mentions while preserving their bytes.
            [original, registry, panel] = SubtreeDeletionTest.fixture();
            source = yamada.source.NewAppGenerator().generate(original);
            marker = "app." + panel.Name;
            source = replace(source, "delete(app.UIFigure);", ...
                "disp(""" + marker + """); % " + marker + newline + "            delete(app.UIFigure);");
            document = yamada.source.AppSourceParser.parseText(source);
            panel = document.getComponentByName(panel.Name);
            document.removeSubtree(panel.Id);
            testCase.verifySubstring(document.GeneratedText, "disp(""" + marker + """); % " + marker);
        end

        function frozenOwnershipSurvivesLaterModelChanges(testCase)
            % frozenOwnershipSurvivesLaterModelChanges Preserve deletion proof from independent source values.
            [original, registry, panel] = SubtreeDeletionTest.fixture();
            name = panel.Name;
            source = yamada.source.NewAppGenerator().generate(original);
            document = yamada.source.AppSourceParser.parseText(source);
            panel = document.getComponentByName(name);
            subtree = yamada.model.SubtreeSnapshot(document, panel.Id);
            records = document.Components(ismember(string({document.Components.Id}), string({subtree.Records.Id})));
            ownership = yamada.model.SourceOwnership.snapshot(records);
            expected = yamada.source.SubtreeSourceEdits.deletion(ownership);
            for record = records
                record.Name = record.Name + "Changed";
                record.SourceSpans = struct("Declaration", omal.SourceSpan.empty, "Creation", omal.SourceSpan.empty);
            end
            actual = yamada.source.SubtreeSourceEdits.deletion(ownership);
            testCase.verifyEqual(actual, expected);
            result = yamada.source.SourcePatchBatch(source, actual).AfterText;
            parsed = yamada.source.AppSourceParser.parseText(result);
            testCase.verifyEmpty(parsed.getComponentByName(name));
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(parsed.Diagnostics));
        end

        function candidateDoesNotShareComponentOrPropertyHandles(testCase)
            % candidateDoesNotShareComponentOrPropertyHandles Isolate speculative changes from the real document.
            % Guarantee: speculative deletion candidates do not share handles with the document.
            % Failure mode: a rejected candidate mutates the real document through a shared handle.
            %   Delete with a parent repair and Move edit a cloned candidate before publishing.
            [document, ~, panel] = SubtreeDeletionTest.fixture();
            document.setProperty(panel.Id, struct("Path", "Title", "Value", {"Before"}));
            candidate = document.structuralCandidate();
            copy = candidate.getComponent(panel.Id);
            copy.setProperty("Title", "After");
            copy.Name = "Changed";
            testCase.verifyEqual(panel.getProperty("Title").LiteralValue, "Before");
            testCase.verifyNotEqual(panel.Name, copy.Name);
        end

        function rootIsProtectedAndReadOnlyDescendantsCanBeDeleted(testCase)
            % rootIsProtectedAndReadOnlyDescendantsCanBeDeleted Check the complete subtree before mutation.
            % Guarantee: the root is never deletable, while read-only descendants are deleted with their parent.
            % Failure mode: the root is deleted, or a read-only child blocks deletion of its container.
            [document, registry, panel] = SubtreeDeletionTest.fixture();
            captured = EditAssertions.capture(document);
            testCase.verifyError(@() document.removeSubtree(document.RootComponentId), ...
                "yamada:DocumentModel:RootDeletion");
            EditAssertions.verifyUnchanged(testCase, document, captured);
            document.getComponent(panel.Children(1)).IsEditable = false;
            document.removeSubtree(panel.Id);
            testCase.verifyEmpty(document.getComponent(panel.Id));
            document.undo();
            testCase.verifyNotEmpty(document.getComponent(panel.Id));
        end
    end

    methods (Static, Access = private)
        function [document, registry, panel] = fixture()
            % fixture Build a complete nested panel subtree with one leaf.
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                registry (1, 1) yamada.model.ComponentRegistry
                panel (1, 1) yamada.model.ComponentRecord
            end
            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("SubtreeApp");
            panel = document.insertComponent("uipanel", document.RootComponentId);
            nested = document.insertComponent("uipanel", panel.Id);
            document.insertComponent("uilabel", nested.Id);
        end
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
