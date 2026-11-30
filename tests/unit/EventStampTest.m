classdef (TestTags = {'fast', 'ui'}) EventStampTest < matlab.unittest.TestCase
    % EventStampTest Verify when a stamped UI request is still current.
    %   Every editor surface that issues delayed requests shares these rules, so
    %   they are checked once here and the surfaces keep only wiring tests.

    methods (Test)
        % Guarantee: a stamped request is current only for its revision, its issuing document, and an existing target.
        % Failure mode: a delayed request from an older revision, a replaced document, or for a removed component edits whatever is current instead.
        function staleOrForeignRequestsAreNotCurrent(testCase)
            % staleOrForeignRequestsAreNotCurrent Reject each way a stamp can become obsolete.
            registry = yamada.model.ComponentRegistry.createDefault();
            document = yamada.model.NewAppFactory.createEmpty("EventStampFixture", registry);
            button = document.insertComponent(registry, "uibutton", document.RootComponentId);
            stamp = yamada.ui.EventStamp(document, button.Id, 3);
            testCase.verifyTrue(stamp.isCurrent(document, 3));
            testCase.verifyFalse(stamp.isCurrent(document, 4));
            other = yamada.model.NewAppFactory.createEmpty("EventStampFixture", registry);
            testCase.verifyFalse(stamp.isCurrent(other, 3));
            testCase.verifyFalse(stamp.isCurrent(yamada.model.DocumentModel.empty, 3));

            % A stamp without a document scope follows the displayed document but still needs its target.
            unscoped = yamada.ui.EventStamp(yamada.model.DocumentModel.empty, button.Id, 3);
            testCase.verifyTrue(unscoped.isCurrent(document, 3));
            document.removeSubtree(button.Id, registry);
            testCase.verifyFalse(unscoped.isCurrent(document, 3));
            testCase.verifyFalse(stamp.isCurrent(document, 3));
            testCase.verifyTrue(yamada.ui.EventStamp(document, "", 3).isCurrent(document, 3));
        end

        % Guarantee: a Preview request without a usable revision or required target produces no stamp.
        % Failure mode: a malformed overlay message is treated as current and dispatched.
        function malformedOverlayRequestsHaveNoStamp(testCase)
            % malformedOverlayRequestsHaveNoStamp Read stamps only from well-formed overlay data.
            testCase.verifyEmpty(yamada.ui.EventStamp.fromOverlay("text", false));
            testCase.verifyEmpty(yamada.ui.EventStamp.fromOverlay(struct("revision", "1"), false));
            testCase.verifyEmpty(yamada.ui.EventStamp.fromOverlay(struct("revision", 1), true));
            testCase.verifyEmpty(yamada.ui.EventStamp.fromOverlay(struct("revision", 1, "componentId", ""), true));
            stamp = yamada.ui.EventStamp.fromOverlay(struct("revision", 1, "componentId", 'id'), true);
            testCase.verifyEqual(stamp.ComponentId, "id");
            testCase.verifyEqual(stamp.Revision, 1);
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
