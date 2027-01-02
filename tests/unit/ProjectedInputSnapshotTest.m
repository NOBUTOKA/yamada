classdef (TestTags = {'fast', 'model', 'generation', 'preview'}) ProjectedInputSnapshotTest < matlab.unittest.TestCase
    % ProjectedInputSnapshotTest Verify incremental inputs against full capture and independent source parsing.
    methods (Test)
        % Guarantee: incrementally projected inputs equal a full capture, keep literal classes, and keep the revision when nothing changed.
        % Failure mode: a projection keeps a stale source range, treats "" and '' or single and double as equal, or invalidates caches on a no-op.
        function distinctChangesAndHistoryMatchFullCapture(testCase)
            % distinctChangesAndHistoryMatchFullCapture Preserve all values and source ranges across replacements and insertions.
            root = fileparts(fileparts(fileparts(mfilename("fullpath"))));
            source = string(fileread(fullfile(root, "tests", "fixtures", "SmallPreviewFixtureApp.m")));
            document = yamada.source.AppSourceParser.parseText(source);
            operations = {"TopLeftLabel", "Text", "A much longer label"; ...
                "BottomRightButton", "Tooltip", "New tooltip"; ...
                "CenterLabel", "FontSize", 19; "TopLeftLabel", "FontColor", [0.1 0.2 0.3]};
            for index = 1:size(operations, 1)
                owner = document.getComponentByName(operations{index, 1});
                previous = document.evaluationContext();
                token = previous.revisionToken();
                before = previous.inputs();
                document.setProperty(owner.Id, struct("Path", operations{index, 2}, "Value", {operations{index, 3}}));
                current = document.evaluationContext();
                request = yamada.ui.RefreshRequest("properties", owner.Id, operations{index, 2});
                testCase.verifyTrue(current.isLiteralTransition(token, request));
                projected = current.inputs();
                fresh = yamada.model.EvaluationContext(document).inputs();
                testCase.verifyEqual(projected, fresh);
                testCase.verifyNotEqual(before.OriginalText, projected.OriginalText);
                projected.Components(1).Name = "Caller mutation";
                testCase.verifyEqual(document.evaluationContext().inputs(), fresh);
            end
            for index = 1:4
                document.undo();
                testCase.verifyEqual(document.evaluationContext().inputs(), ...
                    yamada.model.EvaluationContext(document).inputs());
            end
            for index = 1:4
                document.redo();
                testCase.verifyEqual(document.evaluationContext().inputs(), ...
                    yamada.model.EvaluationContext(document).inputs());
            end
        end

        function equalValuesOfDifferentClassesStillReplaceTheLiteral(testCase)
            % equalValuesOfDifferentClassesStillReplaceTheLiteral Preserve empty text and nested numeric storage types.
            cases = {[], ''; 1, single(1); {1}, {single(1)}; struct("Value", 1), struct("Value", single(1))};
            for index = 1:size(cases, 1)
                entry = yamada.model.PropertyEntry("Value", cases{index, 1}, "parsed");
                setting = yamada.model.PropertySetting("Value", cases{index, 2}, ...
                    struct("Id", 1, "Method", "assignment", "IsEditable", true));
                entry.applySourceSetting(setting);
                testCase.verifyEqual(entry.LiteralValue, cases{index, 2});
                if index == 1, testCase.verifyClass(entry.LiteralValue, "char"); end
                if index == 2, testCase.verifyClass(entry.LiteralValue, "single"); end
                if index == 3, testCase.verifyClass(entry.LiteralValue{1}, "single"); end
                if index == 4, testCase.verifyClass(entry.LiteralValue.Value, "single"); end
            end
        end

        function identicalSourceSettingsDoNotInvalidateInputs(testCase)
            % identicalSourceSettingsDoNotInvalidateInputs Retain the input revision when a current binding is reapplied.
            root = fileparts(fileparts(fileparts(mfilename("fullpath"))));
            document = yamada.source.AppSourceParser.parseText(string(fileread(fullfile(root, ...
                "tests", "fixtures", "SmallPreviewFixtureApp.m"))));
            owner = document.getComponentByName("TopLeftLabel");
            entry = owner.getProperty("Text");
            settings = owner.getSettings("Text");
            before = document.evaluationContext().revisionToken();
            entry.applySourceSetting(settings(end));
            after = document.evaluationContext().revisionToken();
            testCase.verifyEqual(after.Revision, before.Revision);
            testCase.verifyEqual(entry.LiteralValue, settings(end).LiteralValue);
        end

        % Guarantee: a transition token certifies only its own document and the state that issued it.
        % Failure mode: equal revision numbers from another document or after a direct mutation let a stale token skip revalidation.
        function foreignDocumentTokensNeverCertifyTransitions(testCase)
            % foreignDocumentTokensNeverCertifyTransitions Require exact clock ownership even for identical revision numbers.
            root = fileparts(fileparts(fileparts(mfilename("fullpath"))));
            source = string(fileread(fullfile(root, "tests", "fixtures", "SmallPreviewFixtureApp.m")));
            first = yamada.source.AppSourceParser.parseText(source);
            second = yamada.source.AppSourceParser.parseText(source);
            foreign = first.evaluationContext().revisionToken();
            own = second.evaluationContext().revisionToken();
            testCase.verifyEqual(foreign.Revision, own.Revision);
            % The same edit in both documents keeps the tokens equal by value; only clock identity tells them apart.
            first.setProperty(first.getComponentByName("TopLeftLabel").Id, struct("Path", "Text", "Value", {"Changed"}));
            owner = second.getComponentByName("TopLeftLabel");
            second.setProperty(owner.Id, struct("Path", "Text", "Value", {"Changed"}));
            testCase.assertTrue(isequaln(foreign, own));
            context = second.evaluationContext();
            request = yamada.ui.RefreshRequest("properties", owner.Id, "Text");
            testCase.verifyTrue(context.isLiteralTransition(own, request));
            testCase.verifyFalse(context.isLiteralTransition(foreign, request));
        end

        function directChangesRejectThePreviousTransitionToken(testCase)
            % directChangesRejectThePreviousTransitionToken Keep management-free input mutations on exact comparison.
            root = fileparts(fileparts(fileparts(mfilename("fullpath"))));
            document = yamada.source.AppSourceParser.parseText(string(fileread(fullfile(root, ...
                "tests", "fixtures", "SmallPreviewFixtureApp.m"))));
            owner = document.getComponentByName("TopLeftLabel");
            context = document.evaluationContext();
            token = context.revisionToken();
            document.setProperty(owner.Id, struct("Path", "Text", "Value", {"Changed"}));
            request = yamada.ui.RefreshRequest("properties", owner.Id, "Text");
            current = document.evaluationContext();
            testCase.verifyTrue(current.isLiteralTransition(token, request));
            owner.Metadata.DirectMutation = true;
            testCase.verifyFalse(current.isLiteralTransition(token, request));
            testCase.verifyEqual(document.evaluationContext().inputs(), ...
                yamada.model.EvaluationContext(document).inputs());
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
