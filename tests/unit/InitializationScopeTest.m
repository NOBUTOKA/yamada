classdef (TestTags = {'fast', 'parser', 'generation'}) InitializationScopeTest < matlab.unittest.TestCase
    % InitializationScopeTest Separate initial properties from runtime callback writes.
    %   These tests preserve callback source without executing it and verify
    %   that constructor-reachable assignments own editable initial values.

    methods (Test)
        % Guarantee: return statements limit initialization ownership exactly to reachable code.
        % Failure mode: settings after a return are treated as initial values, or a guarded return makes the caller's later calls uncertain.
        function aConditionalCallDoesNotMakeItsDefiniteReturnFallThrough(testCase)
            % aConditionalCallDoesNotMakeItsDefiniteReturnFallThrough Distinguish call certainty from local control flow.
            source = testCase.returnFixture(["if app.UIFigure.Visible == ""on""", "configure(app);", ...
                "end", "finalize(app);"], ["app.Options.Value = ""Second"";", "return;", ...
                "app.Options.Value = ""Third"";"]);
            document = yamada.source.AppSourceParser.parseText(source);
            component = document.getComponentByName("Options");
            testCase.verifyNumElements(component.getSettings("Value"), 2);
            testCase.verifyFalse(component.getProperty("Value").IsEditable);
            testCase.verifyEqual(component.getProperty("Tooltip").LiteralValue, "Final");
        end

        function helperReturnStopsItsTailButNotItsCaller(testCase)
            % helperReturnStopsItsTailButNotItsCaller Keep the enclosing constructor's later calls reachable.
            source = testCase.returnFixture(["configure(app);", "finalize(app);"], ...
                ["app.Options.Value = ""Second"";", "return;", "app.Options.Value = ""Third"";"]);
            document = yamada.source.AppSourceParser.parseText(source);
            component = document.getComponentByName("Options");
            testCase.verifyEqual(component.getProperty("Value").LiteralValue, "Second");
            testCase.verifyEqual(component.getProperty("Tooltip").LiteralValue, "Final");
            testCase.verifyNumElements(component.getSettings("Value"), 2);
        end

        function constructorReturnDoesNotVisitLaterHelpers(testCase)
            % constructorReturnDoesNotVisitLaterHelpers Do not own settings in unreachable initializer calls.
            source = testCase.returnFixture(["return;", "configure(app);", "finalize(app);"], ...
                "app.Options.Value = ""Second"";");
            document = yamada.source.AppSourceParser.parseText(source);
            component = document.getComponentByName("Options");
            testCase.verifyEqual(component.getProperty("Value").LiteralValue, "First");
            testCase.verifyEmpty(component.getProperty("Tooltip"));
            testCase.verifyNumElements(component.getSettings("Value"), 1);
        end

        function guardedReturnMakesOnlyTheCurrentMethodTailUncertain(testCase)
            % guardedReturnMakesOnlyTheCurrentMethodTailUncertain Preserve conditional ownership without contaminating caller certainty.
            source = testCase.returnFixture(["configure(app);", "finalize(app);"], ...
                ["if app.UIFigure.Visible == ""on""", "return;", "end", "app.Options.Value = ""Second"";"]);
            document = yamada.source.AppSourceParser.parseText(source);
            component = document.getComponentByName("Options");
            testCase.verifyFalse(component.getProperty("Value").IsEditable);
            testCase.verifyTrue(component.getProperty("Tooltip").IsEditable);
            testCase.verifyEqual(component.getProperty("Tooltip").LiteralValue, "Final");
        end

        % Guarantee: only initialization writes define model values; callback writes are runtime behavior.
        % Failure mode: a literal written in a callback replaces the initial value and its span, so edits rewrite callback code.
        function callbackExpressionsDoNotLockInitialValues(testCase)
            % callbackExpressionsDoNotLockInitialValues Ignore runtime writes in either method order and nested functions.
            for placement = ["before", "after", "nested"]
                [source, callback] = InitializationScopeTest.fixture(placement, false);
                [document, diagnostics] = yamada.source.AppSourceParser.parseText(source);
                options = document.getComponentByName("Options");
                testCase.assertNotEmpty(options, placement);
                for path = ["Value", "Items"]
                    entry = options.getProperty(path);
                    testCase.verifyTrue(entry.IsEditable, placement + ": " + path);
                    testCase.verifyEqual(entry.ValueKind, "literal");
                    owned = extractBetween(source, entry.SourceSpan.StartOffset, entry.SourceSpan.EndOffset);
                    testCase.verifyFalse(contains(owned, "event."));
                end
                testCase.verifyEqual(options.getProperty("Value").LiteralValue, "First");
                testCase.verifyEqual(options.getProperty("Items").LiteralValue, ["First", "Second"]);
                testCase.verifyFalse(any(ismember(string({diagnostics.Code}), ...
                    ["source-expression", "assignment-before-creation", "unknown-assignment-component"])));
                testCase.verifyEqual(document.OriginalText, source);

                % Edit only the initialized value while preserving the entire callback body.
                document.setProperty(options.Id, struct("Path", "Value", "Value", {"Second"}));
                [generated, generatedDiagnostics] = yamada.source.RoundTripGenerator().generate(document);
                testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(generatedDiagnostics));
                testCase.verifySubstring(generated, callback);
                testCase.verifySubstring(generated, "app.Options.Value = ""Second"";");
            end
        end

        function callbackLiteralsDoNotReplaceInitialValuesOrSpans(testCase)
            % callbackLiteralsDoNotReplaceInitialValuesOrSpans Keep later literal runtime values out of the model.
            [source, callback] = InitializationScopeTest.fixture("after", true);
            document = yamada.source.AppSourceParser.parseText(source);
            options = document.getComponentByName("Options");
            testCase.verifyEqual(options.getProperty("Value").LiteralValue, "First");
            testCase.verifyEqual(options.getProperty("Items").LiteralValue, ["First", "Second"]);
            document.setProperty(options.Id, struct("Path", "Items", "Value", {["First", "Second", "Third"]}));
            generated = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifySubstring(generated, callback);
            testCase.verifySubstring(generated, 'app.Options.Items = ["First" "Second" "Third"];');
        end

        function initializationExpressionsRemainReadOnly(testCase)
            % initializationExpressionsRemainReadOnly Preserve unsafe initialization even when a callback writes literals.
            [source, ~] = InitializationScopeTest.fixture("after", true);
            source = replace(source, 'app.Options.Value = "First";', 'app.Options.Value = initialValue(app);');
            [document, diagnostics] = yamada.source.AppSourceParser.parseText(source);
            options = document.getComponentByName("Options");
            entry = options.getProperty("Value");
            testCase.verifyFalse(entry.IsEditable);
            testCase.verifyEqual(entry.SourceExpression, "initialValue(app)");
            testCase.verifyTrue(any(string({diagnostics.Code}) == "source-expression"));
            testCase.verifyFalse(any(string({diagnostics.Code}) == "conflicting-property-assignment"));
        end

        function constructorInitializationRemainsSupported(testCase)
            % constructorInitializationRemainsSupported Preserve direct constructor values while excluding callbacks.
            [source, ~] = InitializationScopeTest.fixture("after", false);
            source = replace(source, "function createComponents(app)", "function app = ScopeApp");
            document = yamada.source.AppSourceParser.parseText(source);
            options = document.getComponentByName("Options");
            testCase.verifyEqual(options.getProperty("Value").LiteralValue, "First");
            testCase.verifyTrue(options.getProperty("Value").IsEditable);
            testCase.verifyEqual(options.getProperty("Items").LiteralValue, ["First", "Second"]);
        end

        % Guarantee: initialization is found by tracing calls from the constructor, not by method names or file order.
        % Failure mode: an unreachable createComponents is treated as initialization, or a renamed helper is missed.
        function followsRenamedHelpersInCallOrderAndPreservesCallbacks(testCase)
            % followsRenamedHelpersInCallOrderAndPreservesCallbacks Trace multiple levels independently of file order.
            [source, callback] = InitializationScopeTest.fixture("after", false);
            source = replace(source, "createComponents", "buildWidgets");
            helpers = strjoin(["        function app = ScopeApp"; ...
                "            app.bootstrap();"; ...
                "            app.Options.Value = ""First"";"; "        end"; ...
                "        function bootstrap(app)"; ...
                "            buildWidgets(app);"; "            app.chooseInitial();"; "        end"; ...
                "        function chooseInitial(app)"; ...
                "            app.Options.Value = ""Second"";"; "        end"], newline);
            source = replace(source, "    methods (Access = private)", "    methods (Access = private)" + newline + helpers);
            [document, diagnostics] = yamada.source.AppSourceParser.parseText(source);
            options = document.getComponentByName("Options");
            testCase.verifyEqual(options.getProperty("Value").LiteralValue, "First");
            testCase.verifyTrue(options.getProperty("Items").IsEditable);
            testCase.verifyFalse(any(string({diagnostics.Code}) == "assignment-before-creation"));
            owned = extractBetween(source, options.getProperty("Value").SourceSpan.StartOffset, options.getProperty("Value").SourceSpan.EndOffset);
            testCase.verifyEqual(strtrim(owned), "app.Options.Value = ""First"";");
            document.setProperty(options.Id, struct("Path", "Value", "Value", {"Second"}));
            generated = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifySubstring(generated, callback);
        end

        function unreachableConventionalNameIsNotAnInitializer(testCase)
            % unreachableConventionalNameIsNotAnInitializer Do not privilege the createComponents spelling.
            [source, ~] = InitializationScopeTest.fixture("after", false);
            source = replace(source, "createComponents", "buildWidgets");
            helpers = strjoin(["        function app = ScopeApp"; "            buildWidgets(app);"; ...
                "            listener = @(~, event) changed(app, event);"; "        end"; ...
                "        function createComponents(app)"; ...
                "            app.Options.Value = shouldNotRun(app);"; "        end"], newline);
            source = replace(source, "    methods (Access = private)", "    methods (Access = private)" + newline + helpers);
            document = yamada.source.AppSourceParser.parseText(source);
            options = document.getComponentByName("Options");
            testCase.verifyTrue(options.getProperty("Value").IsEditable);
            testCase.verifyEqual(options.getProperty("Value").LiteralValue, "First");
        end

        function calledCallbacksAndHelpersAreInitialization(testCase)
            % calledCallbacksAndHelpersAreInitialization Include ordinary same-class function and method calls.
            for call = ["changed(app, []);", "app.changed([]);"]
                [source, ~] = InitializationScopeTest.fixture("after", false);
                helpers = strjoin(["        function app = ScopeApp"; ...
                    "            createComponents(app);"; "            " + call; "        end"], newline);
                source = replace(source, "    methods (Access = private)", "    methods (Access = private)" + newline + helpers);
                document = yamada.source.AppSourceParser.parseText(source);
                options = document.getComponentByName("Options");
                testCase.verifyFalse(options.getProperty("Value").IsEditable, call);
                testCase.verifyEqual(options.getProperty("Items").SourceExpression, "event.Source.UserData");
            end
        end

        % Guarantee: tracing terminates and reports unresolved execution without running code.
        % Failure mode: recursion hangs the parser, or registering a callback is treated as executing it.
        function repeatedCallsAndRecursionAreBounded(testCase)
            % repeatedCallsAndRecursionAreBounded Preserve repeated visits and diagnose cycles without executing code.
            [source, ~] = InitializationScopeTest.fixture("after", false);
            helpers = strjoin(["        function app = ScopeApp"; ...
                "            createComponents(app);"; "            second(app);"; ...
                "            first(app);"; "            second(app);"; "        end"; ...
                "        function second(app)"; "            app.Options.Value = ""Second"";"; "        end"; ...
                "        function first(app)"; "            app.Options.Value = ""First"";"; "        end"], newline);
            source = replace(source, "    methods (Access = private)", "    methods (Access = private)" + newline + helpers);
            document = yamada.source.AppSourceParser.parseText(source);
            testCase.verifyEqual(document.getComponentByName("Options").getProperty("Value").LiteralValue, "Second");
            recursive = replace(source, "function first(app)", "function first(app)" + newline + "            first(app);");
            [~, diagnostics] = yamada.source.AppSourceParser.parseText(recursive);
            testCase.verifyTrue(any(string({diagnostics.Code}) == "unresolved-initialization-call"));
        end

        function dynamicCallsAreDiagnosedButDeferredBodiesAreNot(testCase)
            % dynamicCallsAreDiagnosedButDeferredBodiesAreNot Report unresolved execution without treating registration as execution.
            [source, ~] = InitializationScopeTest.fixture("after", false);
            helpers = strjoin(["        function app = ScopeApp"; ...
                "            createComponents(app);"; ...
                "            handler = @(~, ~) eval('unsafe');"; ...
                "            feval(@changed, app, []);"; "        end"], newline);
            source = replace(source, "    methods (Access = private)", "    methods (Access = private)" + newline + helpers);
            [~, diagnostics] = yamada.source.AppSourceParser.parseText(source);
            unresolved = diagnostics(string({diagnostics.Code}) == "unresolved-initialization-call");
            testCase.verifyEqual(numel(unresolved), 1);
            testCase.verifySubstring(extractBetween(source, unresolved.SourceSpan.StartOffset, unresolved.SourceSpan.EndOffset), "feval");
            % Command arguments are text, so a command is reviewed as a command and never as an embedded call.
            command = replace(source, "            feval(@changed, app, []);", "            disp createComponents(app);");
            [~, diagnostics] = yamada.source.AppSourceParser.parseText(command);
            unresolved = diagnostics(string({diagnostics.Code}) == "unresolved-initialization-call");
            testCase.verifyEqual(numel(unresolved), 1);
            testCase.verifyEqual(unresolved.Message, "An initialization command requires an explicit effect review.");
        end

        function directCallsMayReceiveHandlesWithoutInvokingThem(testCase)
            % directCallsMayReceiveHandlesWithoutInvokingThem Execute the outer initializer, not its callback argument.
            % Guarantee and failure mode: shared with followsRenamedHelpersInCallOrderAndPreservesCallbacks.
            [source, ~] = InitializationScopeTest.fixture("after", false);
            source = replace(source, "function createComponents(app)", "function buildWidgets(app, varargin)");
            helpers = strjoin(["        function app = ScopeApp"; ...
                "            buildWidgets(app, @(~, event)changed(app, event));"; ...
                "            callback = @app.changed;"; ...
                "            buildWidgets(app, callback);"; "        end"], newline);
            source = replace(source, "    methods (Access = private)", "    methods (Access = private)" + newline + helpers);
            [document, diagnostics] = yamada.source.AppSourceParser.parseText(source);
            options = document.getComponentByName("Options");
            testCase.verifyTrue(options.getProperty("Value").IsEditable);
            testCase.verifyEqual(options.getProperty("Value").LiteralValue, "First");
            testCase.verifyFalse(any(string({diagnostics.Code}) == "unresolved-initialization-call"));
        end

        % Guarantee: a creation becomes a component exactly when initialization runs it, and an argument default never does.
        % Failure mode: a creation in an uncalled method or an arguments block adds, duplicates, or unroots a component, or a conditional or helper creation is lost.
        function onlyCreationsInitializationRunsBecomeComponents(testCase)
            % onlyCreationsInitializationRunsBecomeComponents Read creations and assignments in the same scope.
            creation = "app.Button = uibutton(app.UIFigure);";
            defaults = ["arguments", "app.Button = uibutton();", "end"];
            cases = { ...
                "uncalled method", "", ["function later(app)", creation, "end"], 0; ...
                "uncalled method without a parent", "", ["function later(app)", "app.Button = uibutton();", "end"], 0; ...
                "also initialized", creation, ["function later(app)", creation, "end"], 1; ...
                "after a return", ["return;", creation], strings(1, 0), 0; ...
                "conditional", ["if app.UIFigure.Visible == ""on""", creation, "end"], strings(1, 0), 1; ...
                "called helper", "later(app);", ["function later(app)", creation, "end"], 1; ...
                "uncalled argument default", "", ["function later(app)", defaults, "end"], 0; ...
                "called argument default", [creation, "app.later();"], ["function later(self, app)", ...
                "arguments", "self", "app.Button = uibutton();", "end", "end"], 1};
            for index = 1:size(cases, 1)
                source = testCase.creationFixture(cases{index, 2}, cases{index, 3});
                [document, diagnostics] = yamada.source.AppSourceParser.parseText(source);
                testCase.verifyEqual(nnz([document.Components.Name] == "Button"), cases{index, 4}, cases{index, 1});
                testCase.verifyEqual(nnz(ismember([document.Components.Name], ["UIFigure", "Label"])), 2, cases{index, 1});
                testCase.verifyEmpty(diagnostics, cases{index, 1});
                testCase.verifyEqual(document.OriginalText, source, cases{index, 1});
            end
        end

        % Guarantee: createComponents creates components only when the constructor runs it, whatever its name suggests.
        % Failure mode: the figure of an uncalled createComponents becomes the root, so an app that creates no figure opens as editable.
        function uncalledCreateComponentsCreatesNoFigure(testCase)
            % uncalledCreateComponentsCreatesNoFigure Report the missing root instead of reading an uncalled initializer.
            source = replace(testCase.creationFixture("", strings(1, 0)), "createComponents(app);", "");
            [document, diagnostics] = yamada.source.AppSourceParser.parseText(source);
            testCase.verifyEmpty(document.getComponentByName("UIFigure"));
            testCase.verifyEmpty(document.Components);
            testCase.verifyEqual(string({diagnostics.Code}), "invalid-root-count");
            testCase.verifyEqual(document.OriginalText, source);
        end

        % Guarantee: a call that initialization tracing cannot follow warns that components may be missing.
        % Failure mode: a component created by a static method or a function the class does not hold disappears without a report.
        function unfollowedCallsWarnOfMissingComponents(testCase)
            % unfollowedCallsWarnOfMissingComponents Disclose creations that tracing cannot reach.
            for call = ["CreationScopeApp.build(app);", "tools.build(app, 1);", "build(app);"]
                source = testCase.creationFixture(call, strings(1, 0));
                [~, diagnostics] = yamada.source.AppSourceParser.parseText(source);
                testCase.assertEqual(string({diagnostics.Code}), "unresolved-initialization-call", call);
                testCase.verifySubstring(diagnostics.Message, "Components it creates may be missing.", call);
            end
        end

        % Guarantee: edits, Undo, and Redo keep a creation outside initialization as source, as a parse of the edited text reads it.
        % Failure mode: an edit binds the runtime creation, or a new component declares again the member that the creation assigns.
        function editsKeepRuntimeCreationsAsSource(testCase)
            % editsKeepRuntimeCreationsAsSource Compare each edit and its replay with an independent parse.
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            path = fullfile(folder, "CreationScopeApp.m");
            runtime = ["function later(app)", "app.Button = uibutton(app.UIFigure);", "end"];
            edits = {@(document) document.insertComponent("uibutton", document.RootComponentId), ...
                @(document) document.renameComponent(document.RootComponentId, "MainFigure"), ...
                @(document) document.applyCallbackAction(document.RootComponentId, "SizeChangedFcn", "Connect", "later")};
            for index = 1:numel(edits)
                source = testCase.creationFixture("", runtime);
                writelines(source, path, LineEnding="\r\n");
                document = yamada.source.AppSourceParser.parseFile(path);
                before = EditAssertions.capture(document);
                edit = edits{index};
                edit(document);
                testCase.verifyNotEqual(document.CurrentText, before.Text);
                testCase.verifyEmpty(document.getComponentByName("Button"));
                testCase.verifyEmpty(document.Diagnostics);
                EditAssertions.verifySource(testCase, document, before);
                EditAssertions.verifyReplay(testCase, document, before, EditAssertions.capture(document));
            end
        end
    end

    methods (Static, Access = private)
        function source = creationFixture(tail, extra)
            % creationFixture Build an app whose constructor runs TAIL after creating its figure and label, with EXTRA methods.
            arguments (Input)
                tail (1, :) string
                extra (1, :) string
            end
            arguments (Output)
                source (1, 1) string
            end
            source = strjoin(["classdef CreationScopeApp < handle", "properties", ...
                "UIFigure matlab.ui.Figure", "Label matlab.ui.control.Label", "Button matlab.ui.control.Button", "end", "methods", ...
                "function app = CreationScopeApp", "createComponents(app);", tail, "end", ...
                "function createComponents(app)", "app.UIFigure = uifigure();", ...
                "app.Label = uilabel(app.UIFigure);", "app.Label.Text = ""Scope"";", "end", extra, "end", "end"], sprintf("\r\n"));
        end

        function source = returnFixture(tail, configure)
            % returnFixture Build owned control-flow text without evaluating constructor conditions.
            arguments (Input)
                tail (1, :) string
                configure (1, :) string
            end
            arguments (Output)
                source (1, 1) string
            end
            source = strjoin(["classdef ReturnScopeApp < handle", "properties", ...
                "UIFigure matlab.ui.Figure", "Options matlab.ui.control.DropDown", "end", "methods", ...
                "function app = ReturnScopeApp", "createComponents(app);", tail, "end", ...
                "function createComponents(app)", "app.UIFigure = uifigure(Visible='off');", ...
                "app.Options = uidropdown(app.UIFigure);", "app.Options.Items = [""First"" ""Second""];", ...
                "app.Options.Value = ""First"";", "end", "function configure(app)", configure, "end", ...
                "function finalize(app)", "app.Options.Tooltip = ""Final"";", "end", "end", "end"], sprintf("\r\n"));
        end

        function [source, callback] = fixture(placement, literalWrites)
            % fixture Create an unexecuted handle-based source with runtime property mutations.
            arguments (Input)
                placement (1, 1) string {mustBeMember(placement, ["before", "after", "nested"])}
                literalWrites (1, 1) logical
            end
            arguments (Output)
                source (1, 1) string
                callback (1, 1) string
            end

            writes = ["            app.Options.Items = event.Source.UserData;"; ...
                "            app.Options.Value = chooseValue(app.Options);"];
            if literalWrites
                writes = ["            app.Options.Items = [""Runtime""];"; ...
                    "            app.Options.Value = ""Runtime"";"];
            end
            callback = strjoin(["        function changed(app, event)"; ...
                writes; "        end"], newline);
            initialization = ["        function createComponents(app)"; ...
                "            app.UIFigure = uifigure();"; ...
                "            app.Options = uidropdown(app.UIFigure);"; ...
                "            app.Options.Items = [""First"", ""Second""];"; ...
                "            app.Options.Value = ""First"";"];
            if placement == "nested", initialization(end + 1) = callback; end
            initialization(end + 1) = "        end";
            methods = strjoin(initialization, newline);
            if placement == "before"
                methods = callback + newline + methods;
            elseif placement == "after"
                methods = methods + newline + callback;
            end
            source = strjoin(["classdef ScopeApp < handle"; ...
                "    properties"; "        UIFigure matlab.ui.Figure"; ...
                "        Options matlab.ui.control.DropDown"; ...
                "    end"; ...
                "    methods (Access = private)"; methods; "    end"; "end"], newline) + newline;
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
