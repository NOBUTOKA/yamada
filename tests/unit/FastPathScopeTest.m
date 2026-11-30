classdef (TestTags = {'fast', 'model', 'generation'}) FastPathScopeTest < matlab.unittest.TestCase
    % FastPathScopeTest Verify that eligible fast commands perform no whole-document work.
    %   Each public command runs inside a fast-command scope opened by the
    %   test, so a fast attempt that falls back to whole-document preflight,
    %   validation, generation, or parsing is counted by its fallback reason.

    methods (Test)
        % Guarantee: local text and numeric edits and callback edits with their follow-up commit validation, and renames, reach no whole-document entry point on a validated document.
        % Failure mode: an eligible command falls back to whole-document preflight, generation, or parsing, or its commit validation can no longer reuse the edit's proof and checks the whole document, making editing slow.
        function eligibleCommandsAvoidWholeDocumentWork(testCase)
            % eligibleCommandsAvoidWholeDocumentWork Count whole-document calls across representative fast commands.
            [document, labels, button, registry] = FastPathScopeTest.fixture();
            document.validatePropertyCommit(registry);
            yamada.validation.FastPathScope.resetCalls();
            for label = labels
                for text = ["First edit", "quoted ""text""; % end"]
                    FastPathScopeTest.edit(document, registry, "property", @() document.setProperty(label.Id, "Text", text, registry));
                end
                FastPathScopeTest.edit(document, registry, "property", @() document.setProperty(label.Id, "FontSize", 23, registry));
                FastPathScopeTest.edit(document, registry, "property-batch", @() document.setPropertyBatch(label.Id, ...
                    yamada.model.PropertyTransaction.singleChange("FontSize", 31), registry));
                testCase.verifyEqual(label.getProperty("FontSize").LiteralValue, 31);
            end
            FastPathScopeTest.edit(document, registry, "callback", @() document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", registry, ...
                yamada.source.CallbackMethodTargets.defaultName(document, button.Id, "ButtonPushedFcn", registry)));
            FastPathScopeTest.command("rename", @() document.renameComponent(button.Id, "RunButton", registry));
            testCase.verifySubstring(document.CurrentText, "app.RunButton");

            % The shadow replay is the test harness's own comparison, not command work.
            calls = yamada.validation.FastPathScope.calls();
            if isKey(calls, "shadow-verification"), calls("shadow-verification") = []; end
            testCase.verifyEqual(numEntries(calls), 0, "Whole-document calls: " + strjoin(keys(calls), ", "));
        end

        % Guarantee: a rename without a current validation proof runs the complete check under its declared fallback.
        % Failure mode: the unproven rename either skips validation or is rejected as undeclared whole-document work.
        function unprovenRenameUsesDeclaredFallback(testCase)
            % unprovenRenameUsesDeclaredFallback Require the unproven-baseline reason after a rejected rename.
            % A rejected rename discards the validation proof that the next rename would reuse.
            [document, ~, button, registry] = FastPathScopeTest.fixture();
            document.validatePropertyCommit(registry);
            testCase.verifyError(@() document.renameComponent(button.Id, "bad name", registry), ...
                "yamada:DocumentModel:InvalidComponentName");
            yamada.validation.FastPathScope.resetCalls();
            FastPathScopeTest.command("rename", @() document.renameComponent(button.Id, "RunButton", registry));
            calls = yamada.validation.FastPathScope.calls();
            testCase.verifyEqual(keys(calls), "unproven-baseline");
            testCase.verifySubstring(document.CurrentText, "app.RunButton");
        end
    end

    methods (Static, Access = private)
        function edit(document, registry, name, action)
            % edit Run one public edit and the commit validation that the Inspector follows it with, inside one scope.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                registry (1, 1) yamada.model.ComponentRegistry
                name (1, 1) string
                action (1, 1) function_handle
            end
            scope = yamada.validation.FastPathScope.enter(name); %#ok<NASGU>
            action();
            document.validatePropertyCommit(registry);
        end

        function command(name, action)
            % command Run one public command inside a fast-command scope.
            arguments (Input)
                name (1, 1) string
                action (1, 1) function_handle
            end
            scope = yamada.validation.FastPathScope.enter(name); %#ok<NASGU>
            action();
        end

        function [document, labels, button, registry] = fixture()
            % fixture Parse an absolute label, a grid label, and a button from generated source.
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                labels (1, :) yamada.model.ComponentRecord
                button (1, 1) yamada.model.ComponentRecord
                registry (1, 1) yamada.model.ComponentRegistry
            end
            registry = yamada.model.ComponentRegistry.createDefault();
            document = yamada.model.NewAppFactory.createEmpty("FastPathScopeFixture", registry);
            absolute = document.insertComponent(registry, "uilabel", document.RootComponentId);
            absolute.setProperty("Position", [10 10 80 22]);
            grid = document.insertComponent(registry, "uigridlayout", document.RootComponentId);
            grid.setProperty("RowHeight", {"fit", "1x"});
            grid.setProperty("ColumnWidth", {"1x"});
            nested = document.insertComponent(registry, "uilabel", grid.Id);
            nested.setProperty("Layout.Row", 1);
            nested.setProperty("Layout.Column", 1);
            pushed = document.insertComponent(registry, "uibutton", document.RootComponentId);
            names = [absolute.Name, nested.Name, pushed.Name];
            text = yamada.source.NewAppGenerator(registry).generate(document);
            document = yamada.source.AppSourceParser.parseText(text, registry);
            labels = [document.getComponentByName(names(1)), document.getComponentByName(names(2))];
            button = document.getComponentByName(names(3));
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
