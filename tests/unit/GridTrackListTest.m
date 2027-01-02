classdef (TestTags = {'fast', 'gridOverlay', 'model'}) GridTrackListTest < matlab.unittest.TestCase
    % GridTrackListTest Verify literal validation for R2024a GridLayout tracks.

    methods (Test)
        % Guarantee: only documented GridLayout track literals reach Preview, through the same validator editor commits use.
        % Failure mode: an invalid token or container shape is accepted and fails in native GridLayout, or commits bypass the model validator.
        function acceptsDocumentedLiteralContainers(testCase)
            % acceptsDocumentedLiteralContainers Accept fixed, fit, and weighted tracks.

            values = {{'1x', 'fit', 120}, [0 120], ...
                ["1x" "2.5x" "fit"], {"FIT", 0, '0x'}};
            for index = 1:numel(values)
                testCase.verifyEqual(yamada.model.GridTrackList.validate(values{index}), "");
            end
        end

        function rejectsUnsupportedTrackTokensAndContainers(testCase)
            % rejectsUnsupportedTrackTokensAndContainers Keep invalid source literals out of preview.

            testCase.verifyEqual(yamada.model.GridTrackList.validate('1x'), ...
                "Enter a numeric, string, or cell vector of track values.");
            testCase.verifyEqual(yamada.model.GridTrackList.validate({'-1x'}), ...
                "Track values must be nonnegative numbers, fit, or nonnegative x weights.");
            testCase.verifyEqual(yamada.model.GridTrackList.validate({'auto'}), ...
                "Track values must be nonnegative numbers, fit, or nonnegative x weights.");
            testCase.verifyEqual(yamada.model.GridTrackList.validate([-1 10]), ...
                "Fixed track sizes must be finite nonnegative numbers.");
            testCase.verifyEqual(yamada.model.GridTrackList.validate([]), ...
                "Enter a numeric, string, or cell vector of track values.");
            testCase.verifyEqual(yamada.model.GridTrackList.validate([1 2; 3 4]), ...
                "Enter a numeric, string, or cell vector of track values.");
        end

        function validatesTrackListsThroughPropertyTransactions(testCase)
            % validatesTrackListsThroughPropertyTransactions Reuse one model boundary for editor commits.

            definition = yamada.model.PropertyDefinition("ColumnWidth", [], false, true, ...
                struct("editor", "gridTrackList", "auditDisposition", "editable", ...
                "valueSchema", struct("kind", "gridTrackList", "allowsEmpty", true)));
            transaction = yamada.model.PropertyTransaction("ColumnWidth", {{'1x', 120}}, true);

            testCase.verifyEqual(yamada.validation.PropertyBatchValidator.validate( ...
                definition, transaction), "");
            transaction = transaction.stage("ColumnWidth", {'auto'});
            testCase.verifyEqual(yamada.validation.PropertyBatchValidator.validate( ...
                definition, transaction), ...
                "Track values must be nonnegative numbers, fit, or nonnegative x weights.");
        end

        % Guarantee: track editing reads and replaces tokens without changing the literal container needlessly.
        % Failure mode: a single-track edit rewrites numeric arrays as cell arrays or misclassifies fit and weighted tracks.
        function describesTrackTokensWithoutChangingTheirLiteralContainer(testCase)
            % describesTrackTokens Normalize tokens for a canvas without source evaluation.

            tracks = yamada.model.GridTrackList.describe({'fit', 80, '2.5x'});

            testCase.verifyEqual(string({tracks.kind}), ["fit", "fixed", "flexible"]);
            testCase.verifyEqual([tracks.value], [0 80 2.5]);
            testCase.verifyEqual(string({tracks.label}), ["fit", "80", "2.5x"]);
        end

        function replacesTrackTokensWithNaturalLiteralContainers(testCase)
            % replacesTrackTokensWithNaturalLiteralContainers Keep homogeneous edits compact and safe.

            testCase.verifyEqual(yamada.model.GridTrackList.replace([20 30], 2, "fixed", 40), ...
                [20 40]);
            testCase.verifyEqual(yamada.model.GridTrackList.replace({'1x', 'fit'}, 1, ...
                "flexible", 2.5), ["2.5x", "fit"]);
            testCase.verifyEqual(yamada.model.GridTrackList.replace([20 30], 1, "fit"), ...
                {"fit", 30});
            testCase.verifyError(@() yamada.model.GridTrackList.replace([20 30], 3, ...
                "fixed", 40), "yamada:GridTrackList:InvalidIndex");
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
