classdef (TestTags = {'fast', 'parser'}) CallbackSourceAnalyzerTest < matlab.unittest.TestCase
    % CallbackSourceAnalyzerTest Verify nonexecuting callback source ownership checks.
    %   Fixtures exercise whole method spans, ambiguous binding scopes and sharing
    %   while ensuring analysis does not change document source or history.

    methods (Test)
        % Guarantee: callback ownership results are per owner and per source version.
        % Failure mode: a cached result from changed source or another owner enables an unsafe edit.
        function queriesKeepParsedOwnersIndependent(testCase)
            % queriesKeepParsedOwnersIndependent Resolve callbacks across distinct owners and repeated queries.
            source = CallbackSourceAnalyzerTest.fixture("", "");
            source = replace(source, "Button matlab.ui.control.Button", ...
                "Button matlab.ui.control.Button" + newline + "Other matlab.ui.control.Button");
            source = replace(source, "app.Button = uibutton(app.UIFigure);", ...
                "app.Button = uibutton(app.UIFigure);" + newline + "app.Other = uibutton(app.UIFigure);");
            document = yamada.source.AppSourceParser.parseText(source);
            buttons = document.Components(string({document.Components.Factory}) == "uibutton");
            for repeat = 1:2
                for button = buttons
                    states = yamada.source.CallbackSourceAnalyzer.analyze(document, button.Id);
                    testCase.verifyTrue(all(string({states.State}) == "absent"));
                end
            end
        end

        % Guarantee: callback edits are refused whenever ownership is uncertain.
        % Failure mode: a dynamic reference, shared handler, capturing wrapper, or unbalanced scope is treated as owned and edited.
        function candidateFilteringRejectsIndirectAndDynamicReferences(testCase)
            % candidateFilteringRejectsIndirectAndDynamicReferences Reject unsafe references independently of statement order.
            indirect = "alias.ButtonPushedFcn = @app.Pressed;";
            dynamic = "feval('unknown');";
            for order = 1:2
                lines = [indirect; dynamic];
                if order == 2
                    lines = flip(lines);
                end
                [state, ~] = CallbackSourceAnalyzerTest.inspect(CallbackSourceAnalyzerTest.fixture(lines, ""));
                testCase.verifyEqual(state.State, "unsupported");
            end
            [state, ~] = CallbackSourceAnalyzerTest.inspect(CallbackSourceAnalyzerTest.fixture( ...
                "app.Other.ButtonPushedFcn = [];", ""));
            testCase.verifyEqual(state.State, "absent");
            [state, ~] = CallbackSourceAnalyzerTest.inspect(CallbackSourceAnalyzerTest.fixture( ...
                "text = ""app.Button.ButtonPushedFcn"";", ""));
            testCase.verifyEqual(state.State, "unsupported");
        end

        % Guarantee: quoted text that looks like dynamic dispatch, such as a label that shows eval(x), does not block callback edits; the same text as code does.
        % Failure mode: display text makes every callback of the app read-only, or a dispatch beside or inside quotes is no longer found.
        function quotedDispatchTextIsNotCode(testCase)
            % quotedDispatchTextIsNotCode Compare quoted and executed dispatch in otherwise equal apps.
            cases = {"app.Label.Text = 'Run eval(x)';", "absent"; "app.Label.Text = ""app.(name) or feval(f)"";", "absent"; ...
                "eval('Run(x)');", "unsupported"; "app.Label.Text = ['eval(' eval('x') ')'];", "unsupported"; ...
                "app.Label.Text = app.('Name');", "unsupported"; "value = data'; feval(data');", "unsupported"};
            for index = 1:size(cases, 1)
                source = CallbackSourceAnalyzerTest.fixture(cases{index, 1}, "");
                [state, document] = CallbackSourceAnalyzerTest.inspect(source);
                testCase.verifyEqual(state.State, cases{index, 2}, cases{index, 1});
                if state.State ~= "absent", continue, end
                document.applyCallbackAction(document.getComponentByName("Button").Id, "ButtonPushedFcn", "New", "onPushed");
                testCase.verifySubstring(document.CurrentText, cases{index, 1});
                testCase.verifySubstring(document.CurrentText, "function onPushed(");
            end
        end

        function changedSourceReplacesCandidateIndicesIndependently(testCase)
            % changedSourceReplacesCandidateIndicesIndependently Recompile changed text without poisoning another source owner.
            % Guarantee and failure mode: shared with queriesKeepParsedOwnersIndependent.
            source = CallbackSourceAnalyzerTest.fixture("", "");
            [state, document] = CallbackSourceAnalyzerTest.inspect(source);
            testCase.assertEqual(state.State, "absent");
            copy = document.structuralCandidate();
            document.OriginalText = replace(source, "app.Button = uibutton(app.UIFigure);", ...
                "app.Button = uibutton(app.UIFigure);" + newline + "app.Button.ButtonPushedFcn = @app.Pressed;");
            button = document.getComponentByName("Button");
            states = yamada.source.CallbackSourceAnalyzer.analyze(document, button.Id);
            testCase.verifyEqual(states(string({states.Name}) == "ButtonPushedFcn").State, "editable");
            button = copy.getComponentByName("Button");
            states = yamada.source.CallbackSourceAnalyzer.analyze(copy, button.Id);
            testCase.verifyEqual(states(string({states.Name}) == "ButtonPushedFcn").State, "absent");
            button.SourceSpans.Creation = omal.SourceSpan(1, 1);
            states = yamada.source.CallbackSourceAnalyzer.analyze(copy, button.Id);
            testCase.verifyTrue(all(string({states.State}) == "unsupported"));
        end

        % Guarantee: callback ownership after editor commands that patch source equals the ownership read from a fresh parse of the edited source.
        % Failure mode: the method reference index carried through a local patch keeps a statement's earlier position or membership, so a handler's references are counted in the wrong statements.
        function ownershipAfterLocalPatchesMatchesFreshParse(testCase)
            % ownershipAfterLocalPatchesMatchesFreshParse Compare callback states after property, rename, disconnect, connect, and new-callback edits with a reparse.
            source = CallbackSourceAnalyzerTest.fixture("app.Button.ButtonPushedFcn = @app.Pressed;", ...
                "app.Button.Text = ""Pressed"";");
            document = yamada.source.AppSourceParser.parseText(source);
            button = document.getComponentByName("Button");
            states = yamada.source.CallbackSourceAnalyzer.analyze(document, button.Id);
            testCase.assertEqual(states(string({states.Name}) == "ButtonPushedFcn").State, "editable");
            steps = {@() document.setProperty(button.Id, struct("Path", "Text", "Value", {"A label long enough to move every later statement"})), ...
                @() document.renameComponent(button.Id, "GoButton"), ...
                @() document.applyCallbackAction(button.Id, "ButtonPushedFcn", "Disconnect"), ...
                @() document.applyCallbackAction(button.Id, "ButtonPushedFcn", "Connect", "Pressed"), ...
                @() document.applyCallbackAction(button.Id, "ButtonPushedFcn", "Disconnect"), ...
                @() document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", ...
                yamada.source.CallbackMethodTargets.defaultName(document, button.Id, "ButtonPushedFcn"))};
            for step = steps
                step{1}();
                actual = yamada.source.CallbackSourceAnalyzer.analyze(document, button.Id);
                fresh = yamada.source.AppSourceParser.parseText(document.CurrentText);
                expected = yamada.source.CallbackSourceAnalyzer.analyze(fresh, fresh.getComponentByName(document.getComponent(button.Id).Name).Id);
                testCase.verifyEqual(string({actual.State}), string({expected.State}));
                testCase.verifyEqual(string({actual.HandlerName}), string({expected.HandlerName}));
                testCase.verifyEqual({actual.MethodSpan}, {expected.MethodSpan});
            end
        end

        % Guarantee: supported binding and method forms are recognized with complete spans.
        % Failure mode: a method end inside nested blocks, a continuation, or a forwarding wrapper is misread, so edits cut the method or binding.
        function recognizesOwnedMethodIncludingNestedBlocks(testCase)
            % recognizesOwnedMethodIncludingNestedBlocks Locate complete method help and body.
            evalin("base", "clear yamadaCallbackAnalyzerSentinel");
            source = CallbackSourceAnalyzerTest.fixture( ...
                "app.Button.ButtonPushedFcn = @app.Pressed;", ...
                ["if true"; "assignin('base','yamadaCallbackAnalyzerSentinel',true);"; "end"]);
            [state, document] = CallbackSourceAnalyzerTest.inspect(source);
            testCase.verifyEqual(state.State, "editable");
            testCase.verifyEqual(state.HandlerName, "Pressed");
            method = extractBetween(source, state.MethodSpan.StartOffset, state.MethodSpan.EndOffset);
            testCase.verifySubstring(method, "% Pressed Keep the test callback inert.");
            testCase.verifySubstring(method, "assignin('base','yamadaCallbackAnalyzerSentinel',true);");
            testCase.verifyTrue(endsWith(strtrim(method), "end"));
            testCase.verifyEqual(document.OriginalText, source);
            testCase.verifyEmpty(document.History);
            testCase.verifyFalse(document.IsDirty);
            generated = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyEqual(generated, source);
            testCase.verifyEqual(evalin("base", "exist('yamadaCallbackAnalyzerSentinel','var')"), 0);
        end

        function recognizesAbsentAndExplicitlyEmptyBindings(testCase)
            % recognizesAbsentAndExplicitlyEmptyBindings Retain replacement spans for empty assignments.
            [absent, ~] = CallbackSourceAnalyzerTest.inspect(CallbackSourceAnalyzerTest.fixture("", ""));
            testCase.verifyEqual(absent.State, "absent");
            testCase.verifyEmpty(absent.BindingSpan);
            testCase.verifyGreaterThan(absent.BindingAnchor, 0);
            testCase.verifyGreaterThan(absent.MethodAnchor, 0);
            [empty, ~] = CallbackSourceAnalyzerTest.inspect( ...
                CallbackSourceAnalyzerTest.fixture("app.Button.ButtonPushedFcn = [];", ""));
            testCase.verifyEqual(empty.State, "absent");
            testCase.verifyNotEmpty(empty.BindingSpan);
        end

        function rejectsAmbiguousAssignmentsAndReferences(testCase)
            % rejectsAmbiguousAssignmentsAndReferences Block both actions when source ownership is uncertain.
            % Guarantee and failure mode: shared with candidateFilteringRejectsIndirectAndDynamicReferences.
            binding = "app.Button.ButtonPushedFcn = @app.Pressed;";
            sources = [ ...
                CallbackSourceAnalyzerTest.fixture(["if true"; binding; "end"], ""); ...
                CallbackSourceAnalyzerTest.fixture([binding; binding], ""); ...
                CallbackSourceAnalyzerTest.fixture("app.Button.ButtonPushedFcn = @(src,event) disp(event);", ""); ...
                CallbackSourceAnalyzerTest.fixture(binding, "app.Pressed([]);"); ...
                CallbackSourceAnalyzerTest.fixture(binding, "feval('unknown');"); ...
                CallbackSourceAnalyzerTest.fixture("set(app.Button, 'ButtonPushedFcn', @app.Pressed);", ""); ...
                CallbackSourceAnalyzerTest.fixture("alias.ButtonPushedFcn = @app.Pressed;", ""); ...
                CallbackSourceAnalyzerTest.fixture([binding; "app.Other.ButtonPushedFcn = @app.Pressed;"], "")];
            for source = sources(:)'
                [state, document] = CallbackSourceAnalyzerTest.inspect(source);
                testCase.verifyEqual(state.State, "unsupported");
                testCase.verifyNotEmpty(state.Reason);
                testCase.verifyEqual(document.OriginalText, source);
            end
        end

        function recognizesDirectMethodHandlesAndMultilineBindings(testCase)
            % recognizesDirectMethodHandlesAndMultilineBindings Cover direct handles and continuation syntax.
            % Guarantee and failure mode: shared with recognizesOwnedMethodIncludingNestedBlocks.
            bindings = {"app.Button.ButtonPushedFcn = @app.Pressed;", ...
                ["app.Button.ButtonPushedFcn = ..."; "@app.Pressed;"]};
            for index = 1:numel(bindings)
                [state, ~] = CallbackSourceAnalyzerTest.inspect( ...
                    CallbackSourceAnalyzerTest.fixture(bindings{index}, ""));
                testCase.verifyEqual(state.State, "editable");
            end
        end

        function recognizesAnonymousMethodForwarding(testCase)
            % recognizesAnonymousMethodForwarding Preserve inert wrappers with omitted or forwarded inputs.
            expressions = ["@(~, event) app.Pressed(event)", "@(~,~) app.Pressed()", ...
                "@(source,event) app.Pressed(source,event)", "@(source,~) app.Pressed(source)", ...
                "@(source,event) app.Pressed(event)", "@(source,event) app.Pressed()", ...
                "@ ( ~ , data ) app . Pressed ( data )"];
            for expression = expressions
                source = CallbackSourceAnalyzerTest.fixture( ...
                    "app.Button.ButtonPushedFcn = " + expression + ";", "");
                [state, document] = CallbackSourceAnalyzerTest.inspect(source);
                testCase.verifyEqual(state.State, "editable", expression);
                testCase.verifyEqual(state.HandlerName, "Pressed", expression);
                testCase.verifyNotEmpty(state.MethodSpan, expression);
                testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), source);
                testCase.verifyEmpty(document.History);
            end
        end

        function handlerNamesMayContainCallbackPropertyNames(testCase)
            % handlerNamesMayContainCallbackPropertyNames Match callback identifiers without confusing handler suffixes.
            for name = ["ButtonPushedFcn", "CellEditCallback"]
                handler = "SampleTable" + name;
                source = CallbackSourceAnalyzerTest.fixture( ...
                    "app.Button." + name + " = @(~,event) app.Pressed(event);", "");
                source = replace(source, "Pressed", handler);
                if name == "CellEditCallback"
                    source = replace(source, "Button matlab.ui.control.Button", "Button matlab.ui.control.Table");
                    source = replace(source, "uibutton(app.UIFigure)", "uitable(app.UIFigure)");
                end
                document = yamada.source.AppSourceParser.parseText(source);
                component = document.getComponentByName("Button");
                states = yamada.source.CallbackSourceAnalyzer.analyze(document, component.Id);
                state = states(string({states.Name}) == name);
                testCase.verifyEqual(state.State, "editable", name);
                testCase.verifyEqual(state.HandlerName, handler);
                document.applyCallbackAction(component.Id, name, "Disconnect");
                removed = yamada.source.RoundTripGenerator().generate(document);
                testCase.verifyFalse(contains(removed, "app.Button." + name + " ="));
                testCase.verifySubstring(removed, "function " + handler + "(");
                document.undo();
                testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), source);
            end
        end

        function rejectsNonForwardingAnonymousBodies(testCase)
            % rejectsNonForwardingAnonymousBodies Reject captures, computed arguments, shadowing and compound calls.
            % Guarantee and failure mode: shared with candidateFilteringRejectsIndirectAndDynamicReferences.
            expressions = ["@(~,event) app.Pressed(other)", "@(~,event) app.Pressed(event.Value)", ...
                "@(~,event) app.Pressed(transform(event))", "@(~,event) app.Pressed(event) + 1", ...
                "@(app,event) app.Pressed(event)", "@(source,app) app.Pressed(source)", ...
                "@(event,event) app.Pressed(event)", "@(~,~) app.Pressed(~)", ...
                "@(source,event) app.Pressed(event,source)", "@(source,event) app.Pressed(event,event)", ...
                "@(event) app.Pressed(event)", "@(~,event) other.Pressed(event)"];
            for expression = expressions
                source = CallbackSourceAnalyzerTest.fixture( ...
                    "app.Button.ButtonPushedFcn = " + expression + ";", "");
                [state, document] = CallbackSourceAnalyzerTest.inspect(source);
                testCase.verifyEqual(state.State, "unsupported", expression);
                testCase.verifyNotEmpty(state.Reason, expression);
                testCase.verifyEqual(document.OriginalText, source);
            end
        end

        function forwardedHandlersStillRequireExclusiveOwnership(testCase)
            % forwardedHandlersStillRequireExclusiveOwnership Retain sharing and conditional-scope rejection.
            binding = "app.Button.ButtonPushedFcn = @(~,event) app.Pressed(event);";
            sources = [CallbackSourceAnalyzerTest.fixture([binding; ...
                "app.Other.ButtonPushedFcn = @(~,~) app.Pressed();"], ""); ...
                CallbackSourceAnalyzerTest.fixture(binding, "app.Pressed([]);"); ...
                CallbackSourceAnalyzerTest.fixture(["if true"; binding; "end"], "")];
            for source = sources'
                [state, ~] = CallbackSourceAnalyzerTest.inspect(source);
                testCase.verifyEqual(state.State, "unsupported");
            end
        end

        function rejectsConstructorBindings(testCase)
            % rejectsConstructorBindings Avoid unsafe edits of callbacks bound inside a constructor call.
            source = CallbackSourceAnalyzerTest.fixture("", "");
            source = replace(source, "app.Button = uibutton(app.UIFigure);", ...
                "app.Button = uibutton(app.UIFigure, ""ButtonPushedFcn"", @app.Pressed);");
            [state, ~] = CallbackSourceAnalyzerTest.inspect(source);
            testCase.verifyEqual(state.State, "unsupported");
        end

        function generatedInsertionRechecksChangedParsedAnchors(testCase)
            % generatedInsertionRechecksChangedParsedAnchors Share source analysis without sharing mutable eligibility.
            % Guarantee and failure mode: shared with queriesKeepParsedOwnersIndependent.
            document = yamada.source.AppSourceParser.parseText( ...
                CallbackSourceAnalyzerTest.fixture("", ""));
            generated = yamada.model.ComponentRecord("new-button", "NewButton", "uibutton", ...
                "matlab.ui.control.Button", "generated");
            document.addComponent(generated, document.RootComponentId);
            shared = document.sourceAnalysis();
            states = yamada.source.CallbackSourceAnalyzer.analyze(document, generated.Id);
            testCase.verifyTrue(all(string({states.State}) == "absent"));
            candidate = document.structuralCandidate();
            button = candidate.getComponentByName("Button");
            original = button.SourceSpans;
            for creation = {[], omal.SourceSpan(1, 1)}
                changed = original;
                changed.Creation = creation{1};
                button.SourceSpans = changed;
                rejected = yamada.source.CallbackSourceAnalyzer.analyze(candidate, generated.Id);
                testCase.verifyTrue(all(string({rejected.State}) == "unsupported"));
                testCase.verifyEqual(candidate.sourceAnalysis(), shared);
                retained = yamada.source.CallbackSourceAnalyzer.analyze(document, generated.Id);
                testCase.verifyEqual(retained, states);
            end
            button.SourceSpans = original;
            testCase.verifyEqual(yamada.source.CallbackSourceAnalyzer.analyze(candidate, generated.Id), states);
            reloaded = yamada.source.AppSourceParser.parseText( ...
                replace(document.OriginalText, "app.Button = uibutton(app.UIFigure);", ...
                "if true" + newline + "app.Button = uibutton(app.UIFigure);" + newline + "end"));
            replacement = yamada.model.ComponentRecord("new-button", "NewButton", "uibutton", ...
                "matlab.ui.control.Button", "generated");
            reloaded.addComponent(replacement, reloaded.RootComponentId);
            rejected = yamada.source.CallbackSourceAnalyzer.analyze(reloaded, replacement.Id);
            testCase.verifyTrue(all(string({rejected.State}) == "unsupported"));
            testCase.verifyNotEqual(reloaded.sourceAnalysis(), shared);
        end

        function newComponentCallbacksAreAbsentAndMissingHandlersAreUnsupported(testCase)
            % newComponentCallbacksAreAbsentAndMissingHandlersAreUnsupported Cover generated and unresolved records.
            % Guarantee and failure mode: shared with recognizesOwnedMethodIncludingNestedBlocks.
            document = yamada.model.DocumentModel("NewCallbackApp");
            component = yamada.model.ComponentRecord("button", "Button", "uibutton", ...
                "matlab.ui.control.Button", "generated");
            document.addComponent(component);
            states = yamada.source.CallbackSourceAnalyzer.analyze(document, component.Id);
            testCase.verifyTrue(all(string({states.State}) == "absent"));
            source = CallbackSourceAnalyzerTest.fixture( ...
                "app.Button.ButtonPushedFcn = @app.Missing;", "");
            [state, ~] = CallbackSourceAnalyzerTest.inspect(source);
            testCase.verifyEqual(state.State, "unsupported");
        end
    end

    methods (Static, Access = private)
        function source = fixture(binding, body)
            % fixture Build preserved handle-based text with a complete callback method.
            arguments (Input)
                binding string
                body string
            end
            arguments (Output)
                source (1, 1) string
            end
            lines = ["classdef CallbackFixture < handle"; ...
                "properties (Access = public)"; ...
                "UIFigure matlab.ui.Figure"; "Button matlab.ui.control.Button"; "end"; ...
                "methods (Access = private)"; "function createComponents(app)"; ...
                "app.UIFigure = uifigure('Visible', 'off');"; ...
                "app.Button = uibutton(app.UIFigure);"; binding(:); "end"; ...
                "function Pressed(app, source, event)"; "% Pressed Keep the test callback inert."; ...
                body(:); "end"; "end"; "end"];
            source = strjoin(lines, string(newline)) + newline;
        end

        function [state, document] = inspect(source)
            % inspect Parse fixture source and select its ButtonPushedFcn ownership result.
            arguments (Input)
                source (1, 1) string
            end
            arguments (Output)
                state (1, 1) yamada.model.CallbackState
                document (1, 1) yamada.model.DocumentModel
            end
            document = yamada.source.AppSourceParser.parseText(source);
            component = document.getComponentByName("Button");
            states = yamada.source.CallbackSourceAnalyzer.analyze(document, component.Id);
            state = states(string({states.Name}) == "ButtonPushedFcn");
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
