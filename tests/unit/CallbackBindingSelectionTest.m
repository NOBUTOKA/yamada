classdef (TestTags = {'fast', 'parser', 'generation'}) CallbackBindingSelectionTest < matlab.unittest.TestCase
    % CallbackBindingSelectionTest Verify binding-only callback transactions and cached method selection.
    %   Tests cover binding replacement, retained method bodies and atomic history.

    methods (Test)
        % Guarantee: New, Connect, and Disconnect change only binding assignments and inserted methods, each as one undo step.
        % Failure mode: the first callback on a New document rewrites root values, a replacement edits another binding that shares the handler, or Undo needs several steps.
        function firstCallbackCreationPreservesRootAndHistory(testCase)
            % firstCallbackCreationPreservesRootAndHistory Preserve root values, identity and clean Undo on the first callback creation.
            document = yamada.model.NewAppFactory.createEmpty("FirstCallbackFixture");
            root = document.getComponent(document.RootComponentId);
            document.applyCallbackAction(root.Id, "SizeChangedFcn", "New", "RootSized");
            document.undo();
            testCase.verifyFalse(document.IsDirty);
            document.redo();
            testCase.verifyEqual(document.getComponent(root.Id), root);
            testCase.verifyEqual(root.getProperty("Visible").LiteralValue, "on");
            testCase.verifySubstring(document.CurrentText, "SizeChangedFcn = @app.RootSized;");
            testCase.verifyEqual(document.HistoryIndex, 1);
        end

        % Guarantee: listed method choices are compatible and follow the current source and history.
        % Failure mode: a method with an extra required input is offered, or the list is stale after edits and Undo.
        function candidatesUseCachedSignaturesAndFixedArity(testCase)
            % candidatesUseCachedSignaturesAndFixedArity Exclude optional fourth inputs and retain unknown constraints.
            [document, registry, button] = CallbackBindingSelectionTest.fixture();
            analysis = document.sourceAnalysis();
            targets = yamada.source.CallbackMethodTargets.list(document, button.Id, "ButtonPushedFcn");
            names = string({targets.Name});
            testCase.verifyTrue(all(ismember(["run0", "run1", "run2", "unknown", "baseEvent", "ignoredSource", "ignoredEvent"], names)));
            testCase.verifyFalse(any(ismember(["four", "variadic", "wrongSource", "wrongEvent", "delete", "createComponents", document.ClassName], names)));
            testCase.verifyEqual(targets(names == "run0").Expression, "@(~, ~) app.run0()");
            testCase.verifyEqual(targets(names == "run1").Expression, "@(~, event) app.run1(event)");
            testCase.verifyEqual(targets(names == "run2").Expression, "@app.run2");
            testCase.verifyEqual(targets(names == "ignoredSource").Label, ...
                "ignoredSource(app, ~, event matlab.ui.eventdata.ButtonPushedData)");
            testCase.verifyEqual(targets(names == "ignoredEvent").Label, ...
                "ignoredEvent(app, src matlab.ui.control.Button, ~)");
            testCase.verifyEqual(targets(names == "ignoredSource").Expression, "@app.ignoredSource");
            testCase.verifyTrue(targets(names == "unknown").Unchecked);
            testCase.verifySubstring(targets(names == "unknown").Label, "[unchecked]");
            [accepted, known] = yamada.source.CallbackMethodTargets.compatible("matlab.ui.eventdata.ButtonPushedData", "event.EventData");
            testCase.verifyTrue(accepted && known);
            [accepted, known] = yamada.source.CallbackMethodTargets.compatible("double", "event.EventData");
            testCase.verifyTrue(~accepted && known);
            testCase.verifyError(@() document.applyCallbackAction(button.Id, "ButtonPushedFcn", "Connect", "missing"), ...
                "yamada:DocumentModel:UnsafeCallbackTarget");
            for index = 1:3
                testCase.verifyEqual(yamada.source.CallbackMethodTargets.list(document, button.Id, "ButtonPushedFcn"), targets);
                testCase.verifyEqual(document.sourceAnalysis(), analysis);
            end
        end

        function preparedChoicesFollowSourceAndHistory(testCase)
            % preparedChoicesFollowSourceAndHistory Refresh listed methods and binding ownership after edits and replay.
            [document, registry, button] = CallbackBindingSelectionTest.fixture();
            before = document.callbackRevision();
            targets = document.callbackTargets(button.Id, "ButtonPushedFcn");
            testCase.verifyFalse(any(string({targets.Name}) == "CreatedByChoice"));
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", "CreatedByChoice");
            testCase.verifyNotEqual(document.callbackRevision(), before);
            targets = document.callbackTargets(button.Id, "ButtonPushedFcn");
            testCase.verifyTrue(any(string({targets.Name}) == "CreatedByChoice"));
            document.undo();
            targets = document.callbackTargets(button.Id, "ButtonPushedFcn");
            testCase.verifyFalse(any(string({targets.Name}) == "CreatedByChoice"));
            document.redo();
            states = document.callbackStates(button.Id);
            selected = states(string({states.Name}) == "ButtonPushedFcn");
            testCase.verifyEqual(selected.HandlerName, "CreatedByChoice");
        end

        % Guarantee: later edits after a callback binding keep the binding and setting identities through Save As and replay.
        % Failure mode: Save As renames the class without rebasing the callback history entry, so Undo applies offsets from before the rename.
        function callbackThenLiteralEditSurvivesSaveAndHistory(testCase)
            % callbackThenLiteralEditSurvivesSaveAndHistory Preserve current callback and value bindings through Save As and replay.
            [document, registry, button] = CallbackBindingSelectionTest.fixture();
            initial = document.CurrentText;
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", "CreatedThenEdited");
            connected = document.CurrentText;
            document.setProperty(button.Id, struct("Path", "Text", "Value", {"Changed after callback"}));
            source = document.CurrentText;
            savedClass = "SavedCallbackThenLiteral";
            source = yamada.source.AppClassIdentityRewriter.rewrite(source, savedClass);
            checkpoint = yamada.model.SavedSourceCheckpoint(document, source, savedClass + ".m");
            document.confirmSavedSource(checkpoint);
            saved = document.CurrentText;
            document.undo();
            testCase.verifyEqual(document.CurrentText, yamada.source.AppClassIdentityRewriter.rewrite(connected, document.ClassName));
            document.undo();
            testCase.verifyEqual(document.CurrentText, yamada.source.AppClassIdentityRewriter.rewrite(initial, document.ClassName));
            document.redo(); document.redo();
            testCase.verifyEqual(document.CurrentText, saved);
            testCase.verifyEqual(button.getProperty("Text").LiteralValue, "Changed after callback");
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(document.validatePropertyCommit()));
        end

        function replaceAndDisconnectKeepEveryMethodBody(testCase)
            % replaceAndDisconnectKeepEveryMethodBody Edit only assignments even when another callback shares the target.
            % Guarantee and failure mode: shared with firstCallbackCreationPreservesRootAndHistory.
            [document, registry, button] = CallbackBindingSelectionTest.fixture();
            other = document.insertComponent("uibutton", document.RootComponentId);
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "Connect", "run0");
            document.applyCallbackAction(other.Id, "ButtonPushedFcn", "Connect", "run0");
            states = yamada.source.CallbackSourceAnalyzer.analyze(document, button.Id, true);
            testCase.verifyEqual(states([states.Name] == "ButtonPushedFcn").State, "editable");
            before = document.CurrentText;
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "Connect", "run1");
            replacement = document.CurrentText;
            testCase.verifySubstring(replacement, "app." + button.Name + ".ButtonPushedFcn = @(~, event) app.run1(event);");
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "Disconnect");
            testCase.verifySubstring(document.CurrentText, "function run0(app)");
            testCase.verifySubstring(document.CurrentText, "function run1(app, event)");
            testCase.verifySubstring(document.CurrentText, "app." + other.Name + ".ButtonPushedFcn = @(~, ~) app.run0();");
            document.undo(); testCase.verifyEqual(document.CurrentText, replacement);
            document.undo(); testCase.verifyEqual(document.CurrentText, before);
            document.redo(); document.redo();
            count = document.HistoryIndex;
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "Disconnect");
            testCase.verifyEqual(document.HistoryIndex, count);
        end

        % Guarantee: Connect, New, and Disconnect keep a comment that follows the binding, with or without a semicolon.
        % Failure mode: a statement without a semicolon spans its line, so replacing or removing that span deletes the comment.
        function bindingEditsKeepTrailingComments(testCase)
            % bindingEditsKeepTrailingComments Compare the whole binding line after each action and its replay.
            [document, ~, button] = CallbackBindingSelectionTest.fixture();
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "Connect", "run0");
            name = button.Name;
            original = "app." + name + ".ButtonPushedFcn = @(~, ~) app.run0();";
            figure = "app." + document.getComponent(document.RootComponentId).Name + ".CloseRequestFcn = ";
            defaultClose = figure + "@(~, ~) delete(app);";
            testCase.assertEqual(count(document.CurrentText, defaultClose), 1);
            for terminator = [";", "", " ..." + newline + "    ;"]
                comment = terminator + "   % keep: a = 'b';";
                source = replace(document.CurrentText, original, ...
                    "app." + name + ".ButtonPushedFcn=@(~, ~) app.run0()" + comment);
                source = replace(source, defaultClose, figure + "@app.run2" + comment);
                for action = ["Connect", "New", "Disconnect", "Close"]
                    opened = yamada.source.AppSourceParser.parseText(source);
                    component = opened.getComponentByName(name);
                    switch action
                        case "Connect"
                            opened.applyCallbackAction(component.Id, "ButtonPushedFcn", "Connect", "run1");
                            expected = replace(source, "=@(~, ~) app.run0()", "=@(~, event) app.run1(event)");
                        case "New"
                            opened.applyCallbackAction(component.Id, "ButtonPushedFcn", "New", "Created");
                            expected = replace(source, "=@(~, ~) app.run0()", "=@app.Created");
                        case "Disconnect"
                            opened.applyCallbackAction(component.Id, "ButtonPushedFcn", "Disconnect");
                            expected = replace(source, "app." + name + ".ButtonPushedFcn=@(~, ~) app.run0()" + terminator, "");
                        case "Close"
                            opened.applyCallbackAction(opened.RootComponentId, "CloseRequestFcn", "Disconnect");
                            expected = replace(source, figure + "@app.run2", figure + "@(~, ~) delete(app)");
                    end
                    edited = opened.CurrentText;
                    if action == "New"
                        testCase.verifySubstring(edited, "ButtonPushedFcn=@app.Created" + comment, terminator);
                    else
                        testCase.verifyEqual(edited, expected, action + terminator);
                    end
                    opened.undo();
                    testCase.verifyEqual(opened.CurrentText, source, action + terminator);
                    opened.redo();
                    testCase.verifyEqual(opened.CurrentText, edited, action + terminator);
                end
            end
        end

        function newIsAtomicAndDisconnectRetainsItsBody(testCase)
            % newIsAtomicAndDisconnectRetainsItsBody Preserve generated bodies independently of save state.
            [document, registry, button] = CallbackBindingSelectionTest.fixture();
            initial = document.CurrentText;
            count = document.HistoryIndex;
            for invalid = ["run0", "delete", "bad-name", "end", document.ClassName]
                testCase.verifyError(@() document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", invalid), ...
                    "yamada:DocumentModel:CallbackNameCollision");
                testCase.verifyEqual(document.CurrentText, initial);
                testCase.verifyEqual(document.HistoryIndex, count);
            end
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", "CustomPushed");
            created = document.CurrentText;
            testCase.verifySubstring(created, "function CustomPushed(app, source, event)");
            document.undo(); testCase.verifyEqual(document.CurrentText, initial);
            document.redo(); testCase.verifyEqual(document.CurrentText, created);
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "Disconnect");
            testCase.verifySubstring(document.CurrentText, "function CustomPushed(app, source, event)");
            testCase.verifyFalse(contains(document.CurrentText, "ButtonPushedFcn = @app.CustomPushed"));
            reopened = yamada.source.AppSourceParser.parseText(document.CurrentText);
            targets = yamada.source.CallbackMethodTargets.list(reopened, reopened.getComponentByName(button.Name).Id, "ButtonPushedFcn");
            testCase.verifyTrue(any(string({targets.Name}) == "CustomPushed"));
        end

        % Guarantee: a new callback method is added as whole lines before the line that closes its methods block, and the edited source reads as a full scan would read it.
        % Failure mode: the method goes between the closing end and its indentation, leaving a line of spaces and the end at column 0, while the edited statements keep their old indentation. newIsAtomicAndDisconnectRetainsItsBody checks only that the method exists.
        function newMethodKeepsTheClosingLine(testCase)
            % newMethodKeepsTheClosingLine Keep every original line, and read the edited source as a full scan does.
            document = yamada.model.NewAppFactory.createEmpty("ClosingLineFixture");
            button = document.insertComponent("uibutton", document.RootComponentId);
            before = splitlines(document.CurrentText);
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", "LaidOut");
            % Remove the binding, the method and the blank line before it; the original lines remain.
            after = splitlines(document.CurrentText);
            after(contains(after, "ButtonPushedFcn = @app.LaidOut;")) = [];
            first = find(contains(after, "function LaidOut("), 1);
            indent = extractBefore(after(first), "function");
            last = first + find(after(first + 1:end) == indent + "end", 1);
            testCase.verifyEqual(after(first - 1), "");
            testCase.verifyEqual(after([1:first - 2, last + 1:end]), before);
            % Statement facts follow the edit and its replay as a full scan finds them.
            for step = ["edit", "undo", "redo"]
                if step == "undo", document.undo(); elseif step == "redo", document.redo(); end
                analysis = document.sourceAnalysis();
                fresh = yamada.source.SourceAnalysis(document.CurrentText);
                testCase.verifyEqual(analysis.Facts.Indent, fresh.Facts.Indent, step);
                testCase.verifyEqual(analysis.Facts.AnchorOffset, fresh.Facts.AnchorOffset, step);
            end
        end

    end

    methods (Static, Access = private)
        function [document, registry, button] = fixture()
            % fixture Load owned app text containing fixed, optional and unknown method signatures.
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                registry (1, 1) yamada.model.ComponentRegistry
                button (1, 1) yamada.model.ComponentRecord
            end
            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("CallbackSelectionFixture");
            button = document.insertComponent("uibutton", document.RootComponentId);
            source = document.CurrentText;
            anchor = document.sourceAnalysis().Layout.MethodAnchor;
            methods = [""; "function run0(app)"; "disp('retained marker')"; "end"; ...
                "function run1(app, event)"; "end"; "function run2(app, src, event)"; "end"; ...
                "function ignoredSource(app, ~, event)"; "arguments"; "app CallbackSelectionFixture"; "~"; ...
                "event matlab.ui.eventdata.ButtonPushedData"; "end"; "end"; ...
                "function ignoredEvent(app, src, ~)"; "arguments"; "app CallbackSelectionFixture"; ...
                "src matlab.ui.control.Button"; "~"; "end"; "end"; ...
                "function wrongSource(app, src, event)"; "arguments"; "app"; "src matlab.ui.control.Label"; "event"; "end"; "end"; ...
                "function wrongEvent(app, event)"; "arguments"; "app"; "event matlab.ui.eventdata.ValueChangedData"; "end"; "end"; ...
                "function baseEvent(app, event)"; "arguments"; "app"; "event event.EventData"; "end"; "end"; ...
                "function unknown(app, event)"; "arguments"; "app"; "event project.CustomEvent"; "end"; "end"; ...
                "function four(app, src, event, optional)"; "arguments"; "app"; "src"; "event"; "optional = dangerous()"; "end"; "end"; ...
                "function variadic(app, varargin)"; "end"; ""];
            batch = yamada.source.SourcePatchBatch(source, struct("Start", anchor + 1, "End", anchor, "Text", strjoin(methods, newline)));
            buttonName = button.Name;
            document = yamada.source.AppSourceParser.parseText(batch.AfterText);
            button = document.getComponentByName(buttonName);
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
