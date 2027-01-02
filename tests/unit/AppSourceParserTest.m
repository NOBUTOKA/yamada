classdef (TestTags = {'fast', 'parser'}) AppSourceParserTest < matlab.unittest.TestCase
    % AppSourceParserTest Verify conservative read-only handle-based source parsing.
    %   This test class parses fixtures without running their constructors and
    %   verifies component hierarchy, literals, source expressions, diagnostics,
    %   and source-span retention.

    methods (Test)
        % Guarantee: source using features outside the running release is preserved with a warning and stays editable elsewhere.
        % Failure mode: a newer property or style is dropped, replayed on an older release, or blocks unrelated edits.
        function retainsReleaseWarningWhenEditingRangeSlider(testCase)
            % retainsReleaseWarningWhenEditingRangeSlider Keep newer Step settings out of runtime diagnostics.

            % Load a recognized range slider with settings unavailable until R2024a.
            registry = useCatalogRelease(testCase, "R2023b");
            source = join(["classdef ReleaseExample < handle", "properties", "Figure", "Slider", "end", ...
                "methods", "function app = ReleaseExample", "app.Figure = uifigure();", ...
                "app.Slider = uislider(app.Figure, ""range"");", ...
                "app.Slider.Limits = [0 100];", "app.Slider.Step = 5;", ...
                "app.Slider.StepMode = ""manual"";", "end", "end", "end"], newline);
            [document, diagnostics] = yamada.source.AppSourceParser.parseText(source, "", strings(1, 0), "R2023b");
            testCase.assertNotEmpty(diagnostics);
            testCase.verifyEqual(diagnostics(1).Code, "source-release-range");
            testCase.verifyFalse(any(ismember(string({diagnostics.Code}), ["unsupported-property", "context-inapplicable-property"])));

            % Revalidate the editing transaction and regenerate without touching the newer settings.
            slider = document.getComponentByName("Slider");
            document.setProperty(slider.Id, struct("Path", "Limits", "Value", {[0 120]}));
            diagnostics = document.validatePropertyCommit();
            testCase.assertNotEmpty(diagnostics);
            testCase.verifyEqual(diagnostics(1).Code, "source-release-range");
            testCase.verifyFalse(any(string({diagnostics.Code}) == "unsupported-property"));
            [generated, diagnostics] = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyEqual(generated, replace(source, "[0 100]", "[0 120]"));
            testCase.assertNotEmpty(diagnostics);
            testCase.verifyEqual(diagnostics(1).Code, "source-release-range");
            entries = yamada.model.PropertyApplicationPlanner.forPreview(slider, document);
            testCase.verifyFalse(any(ismember(string({entries.Path}), ["Step", "StepMode"])));
        end

        function preservesUnavailableEnumWithoutReplayingIt(testCase)
            % preservesUnavailableEnumWithoutReplayingIt Keep unsupported enum literals in both source forms.

            % An older UIFigure must keep the docked spelling and preview without it.
            registry = useCatalogRelease(testCase, "R2023a");
            constructors = ["app.Figure = uifigure(WindowStyle='docked');", ...
                "app.Figure = uifigure();" + newline + "app.Figure.WindowStyle = 'docked';"];
            for constructor = constructors
                source = join(["classdef ReleaseExample < handle", "properties", "Figure", "end", ...
                    "methods", "function app = ReleaseExample", constructor, ...
                    "app.Figure.Name = 'Before';", "end", "end", "end"], newline);
                [document, diagnostics] = yamada.source.AppSourceParser.parseText(source);
                testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
                figure = document.getComponentByName("Figure");
                testCase.verifyTrue(figure.getSettings("WindowStyle").IsReleaseUnavailable);
                testCase.verifyFalse(figure.getProperty("WindowStyle").IsEditable);
                states = document.getEffectivePropertyStates(figure.Id);
                style = states(arrayfun(@(state) state.Definition.Path == "WindowStyle", states)).Resolution;
                testCase.verifyTrue(style.IsReleaseUnavailable);
                testCase.verifyEqual(string(style.ExplicitValue), "docked");
                testCase.verifyEmpty(yamada.model.PropertyApplicationPlanner.forPreviewArguments(figure));
                entries = yamada.model.PropertyApplicationPlanner.forPreview(figure, document);
                testCase.verifyFalse(any(string({entries.Path}) == "WindowStyle"));

                % The adjacent supported edit only changes its own source token.
                document.setProperty(figure.Id, struct("Path", "Name", "Value", {"After"}));
                testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), ...
                    replace(source, "'Before'", omal.LiteralEncoder.encode("After")));
            end
        end

        function editsSupportedSettingAlongsideUnavailableProperty(testCase)
            % editsSupportedSettingAlongsideUnavailableProperty Preserve explicit newer settings during local edits.

            % Exercise both source locations with the older runtime capability surface.
            registry = useCatalogRelease(testCase, "R2023a");
            constructors = ["app.Table = uitable(app.Figure, DisplaySelection=false);", ...
                "app.Table = uitable(app.Figure);" + newline + "app.Table.DisplaySelection = false;"];
            for constructor = constructors
                source = join(["classdef ReleaseExample < handle", ...
                    "properties", "Figure", "Table", "end", ...
                    "methods", "function app = ReleaseExample", ...
                    "app.Figure = uifigure();", constructor, ...
                    "app.Table.RowStriping = 'on';", "end", "end", "end"], newline);
                [document, diagnostics] = yamada.source.AppSourceParser.parseText(source);
                testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
                table = document.getComponentByName("Table");
                testCase.verifyFalse(table.getProperty("DisplaySelection").IsEditable);
                testCase.verifyError(@() document.setProperty(table.Id, struct("Path", "DisplaySelection", "Value", {true})), ...
                    "yamada:DocumentModel:ReadOnlyProperty");

                % Prove the edit changes only the supported occurrence and remains reversible.
                document.setProperty(table.Id, struct("Path", "RowStriping", "Value", {"off"}));
                actual = yamada.source.RoundTripGenerator().generate(document);
                testCase.verifyEqual(actual, replace(source, "'on'", ...
                    omal.LiteralEncoder.encode("off")));
                document.undo();
                testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), source);
            end
        end

        function warnsAtBothBoundsOfExplicitPropertyUsage(testCase)
            % warnsAtBothBoundsOfExplicitPropertyUsage Honor constructor and assignment availability.

            % Combine one introduced property and one removed property on a known factory.
            source = join(["classdef ReleaseExample < handle", ...
                "methods", "function app = ReleaseExample", ...
                "app.Figure = uifigure();", ...
                "app.Table = uitable(app.Figure, DisplaySelection=false);", ...
                "app.Table.Extent = app.Table.Extent;", ...
                "end", "end", "end"], newline);
            for release = ["R2023a", "R2023b", "R2024b", "R2025a"]
                registry = useCatalogRelease(testCase, release);
                [~, diagnostics] = yamada.source.AppSourceParser.parseText( ...
                    source, "", strings(1, 0), release);

                % Both endpoints in the inferred range are compatible.
                if any(release == ["R2023b", "R2024b"])
                    testCase.verifyFalse(any(string({diagnostics.Code}) == "source-release-range"));
                else
                    testCase.assertNotEmpty(diagnostics);
                    testCase.verifyEqual(diagnostics(1).Code, "source-release-range");
                    testCase.verifyEqual(diagnostics(1).Severity, "warning");
                    testCase.verifySubstring(diagnostics(1).Message, "R2023b through R2024b");
                end
            end
        end

        function detectsUnavailableFactoryAndStyle(testCase)
            % detectsUnavailableFactoryAndStyle Diagnose recognized variants outside the runtime catalog.

            % Compare preserved fixture variants without automatic release selection.
            registry = useCatalogRelease(testCase, "R2023a");
            fixtureRoot = fileparts(AppSourceParserTest.fixturePath("SimpleCalculatorApp.m"));
            folders = [fullfile(fixtureRoot, "R2023a"), fullfile(fixtureRoot, "R2023b"), fixtureRoot];
            minimums = ["", "R2023b", "R2024a"];
            for index = 1:numel(folders)
                source = string(fileread(fullfile(folders(index), "ControlGalleryApp.m")));
                [document, diagnostics] = yamada.source.AppSourceParser.parseText( ...
                    source, "", strings(1, 0), "R2023a");
                testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
                unavailable = document.Components(arrayfun(@(part) part.isReleaseUnavailable(), document.Components));
                testCase.verifyNumElements(unavailable, index - 1);
                slider = document.getComponentByName("IntensitySlider");
                testCase.verifyEqual(slider.isReleaseUnavailable(), index > 1);
                if index > 1
                    testCase.verifyEqual(slider.Metadata.SourceVariantId, "uislider-range");
                    testCase.verifyEqual(slider.ParentId, document.getComponentByName("FormGrid").Id);
                    testCase.verifyFalse(slider.getProperty("Value").IsEditable);
                    testCase.verifyError(@() document.setProperty(slider.Id, struct("Path", "Value", "Value", {[10 20]})), ...
                        "yamada:DocumentModel:ReadOnlyProperty");
                end
                testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), source);
                if index == 3
                    button = document.getComponentByName("SaveButton");
                    grid = document.getComponentByName("FormGrid");
                    testCase.verifyTrue(yamada.model.DocumentEditAvailability.deletion(document, slider.Id).Enabled);
                    document.removeSubtree(slider.Id);
                    testCase.verifyEmpty(document.getComponentByName("IntensitySlider"));
                    testCase.verifyFalse(contains(document.CurrentText, "app.IntensitySlider"));
                    document.undo();
                    testCase.verifyEqual(document.CurrentText, source);
                    testCase.verifyTrue(yamada.model.DocumentEditAvailability.deletion(document, grid.Id).Enabled);
                    document.removeSubtree(grid.Id);
                    testCase.verifyEmpty(document.getComponentByName("AccentColorPicker"));
                    document.undo();
                    testCase.verifyEqual(document.CurrentText, source);
                    testCase.verifyEqual(document.HistoryIndex, 0);
                    document.setProperty(button.Id, struct("Path", "Text", "Value", {"Save preferences"}));
                    diagnostics = document.validatePropertyCommit();
                    codes = string({diagnostics.Code});
                    testCase.verifyEqual(codes(1), "source-release-range");
                    testCase.verifyEqual(nnz(codes == "source-release-component"), 2);
                    testCase.verifyFalse(any(codes == "unsupported-factory"));
                    testCase.verifyTrue(document.getComponentByName("IntensitySlider").isReleaseUnavailable());
                    testCase.verifyTrue(document.getComponentByName("AccentColorPicker").isReleaseUnavailable());
                    scoped = yamada.validation.ModelValidator.validateOwners(document, slider.Id);
                    testCase.verifyEqual(string({scoped.Code}), "source-release-component");
                    edited = yamada.source.RoundTripGenerator().generate(document);
                    testCase.verifyEqual(edited, replace(source, "Save settings", "Save preferences"));
                    document.undo();
                    testCase.verifyEqual(document.CurrentText, source);
                    document.redo();
                    testCase.verifyEqual(document.CurrentText, edited);

                    % A newer callback registration is removed with its owner.
                    callbackSource = replace(source, ...
                        "app.AccentColorPicker = uicolorpicker(app.FormGrid);", ...
                        "app.AccentColorPicker = uicolorpicker(app.FormGrid, ValueChangedFcn=@(~,~) disp(1));");
                    testCase.assertNotEqual(callbackSource, source);
                    protected = yamada.source.AppSourceParser.parseText(callbackSource);
                    picker = protected.getComponentByName("AccentColorPicker");
                    testCase.verifyTrue(yamada.model.DocumentEditAvailability.deletion(protected, picker.Id).Enabled);
                    protected.removeSubtree(picker.Id);
                    testCase.verifyEmpty(protected.getComponent(picker.Id));
                    protected.undo();
                    testCase.verifyEqual(protected.CurrentText, callbackSource);
                end
                if minimums(index) == ""
                    testCase.verifyFalse(any(string({diagnostics.Code}) == "source-release-range"));
                else
                    testCase.assertNotEmpty(diagnostics);
                    testCase.verifyEqual(diagnostics(1).Code, "source-release-range");
                    testCase.verifySubstring(diagnostics(1).Message, minimums(index));
                end
            end
        end

        % Guarantee: supported source forms parse into the shared model, and a file that loads without errors is already published.
        % Failure mode: a supported fixture, continuation, or large real source no longer parses, or an opened document reaches the editor with a model its source does not record.
        function parsesSimpleCalculatorFixtureIntoSharedModel(testCase)
            % parsesSimpleCalculatorFixtureIntoSharedModel Parse supported fixture.

            % Read the preserved fixture without adding it to the MATLAB path.
            fixturePath = AppSourceParserTest.fixturePath("SimpleCalculatorApp.m");
            [document, diagnostics] = yamada.source.AppSourceParser.parseFile( ...
                fixturePath);

            % Verify class identity, source preservation, and hierarchy recovery.
            testCase.verifyEqual(document.ClassName, "SimpleCalculatorApp");
            testCase.verifyEqual(document.FilePath, fixturePath);
            testCase.verifySubstring(document.OriginalText, ...
                "classdef SimpleCalculatorApp < handle");
            testCase.verifyEqual(document.LineEnding, "CRLF");
            testCase.verifyEqual(numel(document.Components), 11);
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
            testCase.verifyTrue(document.hasPublishedModel(), "An opened document must start published.");

            root = document.getComponentByName("UIFigure");
            grid = document.getComponentByName("GridLayout");
            label = document.getComponentByName("LeftValueLabel");
            testCase.verifyEqual(root.Factory, "uifigure");
            testCase.verifyEqual(grid.ParentId, root.Id);
            testCase.verifyEqual(label.ParentId, grid.Id);
            testCase.verifyNotEmpty(root.SourceSpans.Declaration);
            testCase.verifyNotEmpty(root.SourceSpans.Creation);
        end

        function parsesSafeLiteralsAndRetainsCallbackExpression(testCase)
            % parsesSafeLiteralsAndRetainsCallbackExpression Check value handling.

            % Parse values from the same fixture through the shared document model.
            fixturePath = AppSourceParserTest.fixturePath("SimpleCalculatorApp.m");
            document = yamada.source.AppSourceParser.parseFile(fixturePath);
            label = document.getComponentByName("LeftValueLabel");
            dropDown = document.getComponentByName("OperatorDropDown");
            button = document.getComponentByName("CalculateButton");

            % Editable literals preserve their values and assignment source spans.
            text = label.getProperty("Text");
            items = dropDown.getProperty("Items");
            testCase.verifyEqual(text.LiteralValue, 'Left value');
            testCase.verifyNotEmpty(text.SourceSpan);
            testCase.verifyEqual(items.LiteralValue, ...
                {'Add', 'Subtract', 'Multiply', 'Divide'});

            % Callback code remains source-backed and cannot become editable.
            callback = button.getProperty("ButtonPushedFcn");
            testCase.verifyEqual(callback.ValueKind, "expression");
            testCase.verifyFalse(callback.IsEditable);
            testCase.verifySubstring(callback.SourceExpression, ...
                "@app.CalculateButtonPushed");
            warnings = document.Diagnostics(string({document.Diagnostics.Code}) == "source-expression");
            testCase.verifyFalse(any(string({warnings.ComponentId}) == button.Id));
            regions = document.UnknownRegions(string({document.UnknownRegions.Reason}) == "source-expression");
            testCase.verifyFalse(any(arrayfun(@(region) ...
                region.Span.StartOffset == callback.SourceSpan.StartOffset, regions)));
        end

        % Guarantee: expression warnings appear exactly for source outside proven callback syntax.
        % Failure mode: every callback binding warns, or an uncertain expression is silently accepted.
        function recognizedCallbackBindingsDoNotProduceExpressionWarnings(testCase)
            % recognizedCallbackBindingsDoNotProduceExpressionWarnings Distinguish known registrations from data expressions.
            evalin("base", "clear yamadaCallbackDiagnosticSentinel");
            expressions = ["@app.Pressed", "@(~, event) app.Pressed(event)", ...
                "@(~,~) app.Pressed()", "@(source,event) app.Pressed(source,event)"];
            for expression = expressions
                source = AppSourceParserTest.callbackFixture(expression);
                [document, diagnostics] = yamada.source.AppSourceParser.parseText(source);
                button = document.getComponentByName("Button");
                label = document.getComponentByName("Label");
                callback = button.getProperty("ButtonPushedFcn");
                testCase.verifyEqual(callback.ValueKind, "expression");
                testCase.verifyEqual(callback.SourceExpression, expression);
                testCase.verifyFalse(callback.IsEditable);
                warnings = diagnostics(string({diagnostics.Code}) == "source-expression");
                testCase.verifyNumElements(warnings, 1);
                testCase.verifyEqual(warnings.ComponentId, label.Id);
                regions = document.UnknownRegions(string({document.UnknownRegions.Reason}) == "source-expression");
                testCase.verifyNumElements(regions, 1);
                testCase.verifySubstring(regions.Text, "app.Label.Text = message");
                states = yamada.source.CallbackSourceAnalyzer.analyze(document, button.Id);
                testCase.verifyEqual(states(string({states.Name}) == "ButtonPushedFcn").State, "editable");
                testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), source);
                testCase.verifyEqual(evalin("base", "exist('yamadaCallbackDiagnosticSentinel','var')"), 0);
            end
        end

        function unsupportedOrUncertainCallbackExpressionsKeepWarnings(testCase)
            % unsupportedOrUncertainCallbackExpressionsKeepWarnings Retain diagnostics outside proven callback syntax.
            expressions = ["@(source,event) disp(event)", "@(~,event) app.Pressed(event.Value)", ...
                "@(~,event) app.Pressed(captured)"];
            for expression = expressions
                [document, diagnostics] = yamada.source.AppSourceParser.parseText( ...
                    AppSourceParserTest.callbackFixture(expression));
                button = document.getComponentByName("Button");
                warnings = diagnostics(string({diagnostics.Code}) == "source-expression");
                testCase.verifyTrue(any(string({warnings.ComponentId}) == button.Id));
            end
            source = AppSourceParserTest.callbackFixture("@(~,event) app.Pressed(event)");
            binding = "app.Button.ButtonPushedFcn = @(~,event) app.Pressed(event);";
            source = replace(source, binding, strjoin(["if true"; binding; "end"], newline));
            [document, diagnostics] = yamada.source.AppSourceParser.parseText(source);
            button = document.getComponentByName("Button");
            warnings = diagnostics(string({diagnostics.Code}) == "source-expression");
            testCase.verifyTrue(any(string({warnings.ComponentId}) == button.Id));
            testCase.verifyFalse(button.getSettings("ButtonPushedFcn").IsCertain);

            % A method-handle expression on an ordinary data property is still unsupported source.
            source = replace(AppSourceParserTest.callbackFixture("@app.Pressed"), ...
                "app.Label.Text = message;", "app.Label.Text = @app.Pressed;");
            [document, diagnostics] = yamada.source.AppSourceParser.parseText(source);
            label = document.getComponentByName("Label");
            warnings = diagnostics(string({diagnostics.Code}) == "source-expression");
            testCase.verifyTrue(any(string({warnings.ComponentId}) == label.Id));
        end

        function parsesContinuationSeparatedCreationArguments(testCase)
            % parsesContinuationSeparatedCreationArguments Parse multiline safe factory values.
            % Guarantee and failure mode: shared with parsesSimpleCalculatorFixtureIntoSharedModel.

            % Keep the continuation inside parentheses to match normal handle-based formatting.
            source = strjoin([ ...
                "classdef ContinuedApp < handle", ...
                "    properties", ...
                "        UIFigure matlab.ui.Figure", ...
                "    end", ...
                "    methods", ...
                "        function createComponents(app)", ...
                "            app.UIFigure = uifigure(""Visible"", ""off"", ...", ...
                "                ""Position"", [100 100 320 240]);", ...
                "        end", ...
                "    end", ...
                "end"], newline);
            [document, diagnostics] = yamada.source.AppSourceParser.parseText(source);

            % Recover the root and its literal constructor values without evaluation.
            root = document.getComponentByName("UIFigure");
            testCase.verifyFalse(isempty(root));
            testCase.verifyEqual(root.Factory, "uifigure");
            testCase.verifyEqual(root.CreationArguments, ...
                {"Visible", "off", "Position", [100 100 320 240]});
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
        end

        % Guarantee: ambiguous or unknown source is retained without dropping its component.
        % Failure mode: a conditional or unknown constructor pair overwrites an expression or removes the component.
        function retainsConditionalAssignmentsWithoutOverwritingExpressions(testCase)
            % retainsConditionalAssignmentsWithoutOverwritingExpressions Preserve branch ambiguity.

            % Model both branches without evaluating which assignment executes at runtime.
            source = strjoin([ ...
                "classdef ConditionalApp < handle", ...
                "    properties", ...
                "        UIFigure matlab.ui.Figure", ...
                "        StatusLabel matlab.ui.control.Label", ...
                "    end", ...
                "    methods", ...
                "        function createComponents(app)", ...
                "            app.UIFigure = uifigure();", ...
                "            app.StatusLabel = uilabel(app.UIFigure);", ...
                "            if true", ...
                "                app.StatusLabel.Text = compose(""Count %d"", 1);", ...
                "            else", ...
                "                app.StatusLabel.Text = ""Ready"";", ...
                "            end", ...
                "        end", ...
                "    end", ...
                "end"], newline);
            [document, diagnostics] = yamada.source.AppSourceParser.parseText(source);

            % Retain both conditional occurrences without claiming a definite final value.
            statusLabel = document.getComponentByName("StatusLabel");
            entry = statusLabel.getProperty("Text");
            testCase.verifyEqual(entry.ValueKind, "expression");
            testCase.verifyFalse(entry.IsEditable);
            settings = statusLabel.getSettings("Text");
            testCase.verifyNumElements(settings, 2);
            testCase.verifyEqual(settings(1).SourceExpression, "compose(""Count %d"", 1)");
            testCase.verifyEqual(settings(2).LiteralValue, "Ready");
            testCase.verifyFalse(any([settings.IsCertain]));
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
            testCase.verifyTrue(any([diagnostics.Code] == ...
                "conflicting-property-assignment"));
        end

        % Guarantee: each source finding keys one rule's diagnostic and region by statement occurrence, stage, and execution site.
        % Failure mode: two rules on one statement, or two runs of one statement, collapse into one finding, or a diagnostic is paired with another rule's region.
        function sourceFindingsKeyRulesBySite(testCase)
            % sourceFindingsKeyRulesBySite Keep separate records for each rule and each execution of a statement.
            source = strjoin(["classdef KeyedApp < handle", "    properties", "        UIFigure matlab.ui.Figure", ...
                "        StatusLabel matlab.ui.control.Label", "    end", "    methods", ...
                "        function createComponents(app)", "            app.UIFigure = uifigure();", ...
                "            app.StatusLabel = uilabel(app.UIFigure);", "            app.Undeclared = uilabel(app.UIFigure);", ...
                "            if true", "                app.StatusLabel.Text = compose(""Count %d"", 1);", "            end", ...
                "            setTip(app);", "            setTip(app);", "        end", ...
                "        function setTip(app)", "            app.StatusLabel.Tooltip = someText;", "        end", ...
                "    end", "end"], newline);
            document = yamada.source.AppSourceParser.parseText(source);
            findings = document.SourceFindings([document.SourceFindings.Stage] ~= "initialization-path");

            % The undeclared creation has a diagnostic and no region.
            testCase.verifyEqual([findings.Stage; findings.Rule], ["creation", "initialization", "initialization", ...
                "initialization", "initialization"; "missing-component-declaration", "conflicting-property-assignment", ...
                "source-expression", "source-expression", "source-expression"]);
            testCase.verifyEmpty(findings(1).Region);
            % Two rules classify the conditional statement at one site, each with its own region.
            testCase.verifyEqual(findings(2).Occurrence, findings(3).Occurrence);
            testCase.verifyEqual(findings(2).Site, findings(3).Site);
            % The helper runs twice, so its statement has one record per execution site.
            testCase.verifyEqual(findings(4).Occurrence, findings(5).Occurrence);
            testCase.verifyEqual([findings(4:5).Site], [1 2]);
            for finding = findings(2:end)
                testCase.verifyEqual(finding.Region.Reason, finding.Rule);
                testCase.verifyEqual(finding.Region.Span, finding.Diagnostic.SourceSpan);
            end
            testCase.verifyEqual(document.SourceDiagnostics, [document.SourceFindings.Diagnostic]);
            testCase.verifyEqual(document.UnknownRegions, [findings(2:end).Region]);
        end

        % Guarantee: a statement in command syntax ends where MATLAB ends it, so later components and settings are read.
        % Failure mode: an open bracket or double quote in a command argument swallows the following statements, and the button after it is missing from the model.
        function commandArgumentsDoNotHideLaterComponents(testCase)
            % commandArgumentsDoNotHideLaterComponents Read components created after command-syntax statements.
            for command = ["disp a(b", "disp a""b", "if true disp a(b" + newline + "            end"]
                source = strjoin([ ...
                    "classdef CommandApp < handle", ...
                    "    properties", ...
                    "        UIFigure matlab.ui.Figure", ...
                    "        Button matlab.ui.control.Button", ...
                    "    end", ...
                    "    methods", ...
                    "        function createComponents(app)", ...
                    "            app.UIFigure = uifigure();", ...
                    "            " + command, ...
                    "            app.Button = uibutton(app.UIFigure);", ...
                    "            app.Button.Text = 'Run';", ...
                    "        end", ...
                    "    end", ...
                    "end"], newline);
                document = yamada.source.AppSourceParser.parseText(source);
                button = document.getComponentByName("Button");
                testCase.assertNotEmpty(button, command);
                testCase.verifyEqual(string(button.getSettings("Text").LiteralValue), "Run", command);
                testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), source, command);
            end
        end

        function retainsSafeCreationPairsWhileSkippingCallbackPairs(testCase)
            % retainsSafeCreationPairsWhileSkippingCallbackPairs Preserve renderable inputs.

            % Keep safe constructor pairs while leaving callbacks unevaluated and absent.
            source = strjoin([ ...
                "classdef CreationPairApp < handle", ...
                "    properties", ...
                "        UIFigure matlab.ui.Figure", ...
                "        RunButton matlab.ui.control.Button", ...
                "        ResultTable matlab.ui.control.Table", ...
                "    end", ...
                "    methods", ...
                "        function createComponents(app)", ...
                "            app.UIFigure = uifigure();", ...
                "            app.RunButton = uibutton(app.UIFigure, ""Text"", ""Run"", ...", ...
                "                ""ButtonPushedFcn"", @(~, ~) disp(""run""));", ...
                "            app.ResultTable = uitable(app.UIFigure, ...", ...
                "                ""ColumnEditable"", [true false]);", ...
                "        end", ...
                "    end", ...
                "end"], newline);
            [document, diagnostics] = yamada.source.AppSourceParser.parseText(source);

            % Confirm source callbacks do not prevent the renderable control model.
            runButton = document.getComponentByName("RunButton");
            resultTable = document.getComponentByName("ResultTable");
            testCase.verifyFalse(isempty(runButton));
            testCase.verifyEqual(runButton.CreationArguments, {"Text", "Run"});
            testCase.verifyFalse(isempty(resultTable));
            testCase.verifyEqual(resultTable.CreationArguments, ...
                {"ColumnEditable", [true false]});
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
            testCase.verifyTrue(any([diagnostics.Code] == "source-creation-property"));
        end

        function parsesExtendedComponentFixtures(testCase)
            % parsesExtendedComponentFixtures Parse representative component sets.
            % Guarantee and failure mode: shared with parsesSimpleCalculatorFixtureIntoSharedModel.

            % Keep each registry category covered by a non-executing source fixture.
            fixtureNames = ["ControlGalleryApp.m", "NavigationDataApp.m", ...
                "AxesExplorerApp.m", "FigureToolsApp.m"];
            expectedComponentCounts = [16 19 5 9];

            % Verify class identity and lossless structural recovery per fixture.
            for index = 1:numel(fixtureNames)
                fixturePath = AppSourceParserTest.fixturePath(fixtureNames(index));
                [document, diagnostics] = yamada.source.AppSourceParser.parseFile( ...
                    fixturePath);
                expectedClassName = erase(fixtureNames(index), ".m");
                testCase.verifyEqual(document.ClassName, expectedClassName);
                testCase.verifyEqual(numel(document.Components), ...
                    expectedComponentCounts(index));
                testCase.verifyFalse( ...
                    yamada.validation.ModelValidator.hasErrors(diagnostics));
            end
        end

        function retainsUnknownCreationPairsWithoutDroppingComponent(testCase)
            % retainsUnknownCreationPairsWithoutDroppingComponent Preserve unknown callbacks.
            % Guarantee and failure mode: shared with retainsConditionalAssignmentsWithoutOverwritingExpressions.

            % Unknown factory properties must not discard an otherwise supported control.
            source = strjoin([ ...
                "classdef UnknownCreationPairApp < handle", ...
                "    properties", ...
                "        UIFigure matlab.ui.Figure", ...
                "    end", ...
                "    methods", ...
                "        function createComponents(app)", ...
                "            app.UIFigure = uifigure(""Name"", ""Example"", ...", ...
                "                ""WindowKeyPressFcn"", @(~, event) disp(event.Key));", ...
                "        end", ...
                "    end", ...
                "end"], newline);
            [document, diagnostics] = yamada.source.AppSourceParser.parseText(source);

            % Keep supported literals while retaining the callback as opaque source.
            root = document.getComponentByName("UIFigure");
            testCase.verifyNotEmpty(root);
            testCase.verifyEqual(root.CreationArguments, {"Name", "Example"});
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
            testCase.verifyTrue(any([diagnostics.Code] == "source-creation-property"));
        end

        function parsesEditorOwnHandleSource(testCase)
            % parsesEditorOwnHandleSource Verify the large editor source parses without execution.
            %   yamada does not edit its own source: the editor creates its figure
            %   through yamada.ui.createEditorFigure, which is not a component
            %   factory, so the only error is the missing registered root.
            % Guarantee and failure mode: shared with parsesSimpleCalculatorFixtureIntoSharedModel.

            % Use the production source as a regression fixture without executing it.
            projectRoot = fileparts(fileparts(fileparts(mfilename("fullpath"))));
            sourcePath = string(fullfile(projectRoot, "yamada.m"));
            [document, diagnostics] = yamada.source.AppSourceParser.parseFile(sourcePath);

            % Recover the class and report only the root diagnostic as an error.
            testCase.verifyEqual(document.ClassName, "yamada");
            testCase.verifyEmpty(document.getComponentByName("UIFigure"));
            errors = diagnostics(arrayfun(@(diagnostic) string(diagnostic.Severity), diagnostics) == "error");
            testCase.verifyEqual(unique(arrayfun(@(diagnostic) string(diagnostic.Code), errors)), "invalid-root-count");
        end

        function parserNeverExecutesInputSource(testCase)
            % parserNeverExecutesInputSource Check parsing remains read-only.
            % Guarantee: parsing never executes input source, including argument validators in callback signatures.
            % Failure mode: a parser or signature-analysis change evaluates user code, breaking the core safety invariant.

            % Include a constructor and a validator that would fail immediately if executed.
            source = [ ...
                "classdef NonExecutingApp < handle", newline, ...
                "    properties", newline, ...
                "        UIFigure matlab.ui.Figure", newline, ...
                "    end", newline, ...
                "    methods", newline, ...
                "        function app = NonExecutingApp", newline, ...
                "            createComponents(app);", newline, ...
                "            error(""AppSourceParserTest:Executed"", ""Must not run"");", newline, ...
                "        end", newline, ...
                "        function createComponents(app)", newline, ...
                "            app.UIFigure = uifigure(""Visible"", ""off"");", newline, ...
                "        end", newline, ...
                "        function run(app, src, event)", newline, ...
                "            arguments (Input)", newline, ...
                "                app NonExecutingApp", newline, ...
                "                src matlab.ui.control.Button", newline, ...
                "                event (1, 1) matlab.ui.eventdata.ButtonPushedData {error(""AppSourceParserTest:Executed"", ""Must not run"")}", newline, ...
                "            end", newline, ...
                "        end", newline, ...
                "    end", newline, ...
                "end", newline];
            document = yamada.source.AppSourceParser.parseText(source);

            % Successful recovery proves the source was inspected rather than run.
            testCase.verifyEqual(document.ClassName, "NonExecutingApp");
            testCase.verifyNotEmpty(document.getComponentByName("UIFigure"));
            methods = document.sourceAnalysis().Layout.Methods;
            signature = methods(string({methods.Name}) == "run").Signature;
            testCase.verifyEqual(signature.Unchecked, [false false true]);
        end

        % Guarantee: file input is validated and decoded losslessly.
        % Failure mode: invalid UTF-8 is decoded lossily and saved back, or LF files are converted on save.
        function parseFileRejectsMissingPathsAndDirectories(testCase)
            % parseFileRejectsMissingPathsAndDirectories Validate file inputs early.

            % Supply a nonexistent path and a directory instead of a source file.
            missingPath = string(tempname) + ".m";
            inputPaths = [missingPath string(tempdir)];

            % Confirm argument validation rejects both invalid file-path forms.
            for inputPath = inputPaths
                caughtException = MException.empty;
                try
                    yamada.source.AppSourceParser.parseFile(inputPath);
                catch exception
                    caughtException = exception;
                end
                testCase.verifyNotEmpty(caughtException);
            end
        end

        function parseFileRejectsInvalidUtf8(testCase)
            % parseFileRejectsInvalidUtf8 Block source that cannot decode losslessly.

            % Write a malformed byte after an otherwise plausible handle-based header.
            sourceBytes = [unicode2native( ...
                "classdef EncodingApp < handle", "UTF-8") ...
                uint8(255)];
            fixturePath = AppSourceParserTest.writeTemporaryBytes(sourceBytes);
            cleanup = onCleanup(@() deleteIfPresent(fixturePath));

            % Report an error without constructing editable component records.
            [document, diagnostics] = yamada.source.AppSourceParser.parseFile( ...
                fixturePath);
            encodingDiagnostic = diagnostics([diagnostics.Code] == "invalid-utf8");
            testCase.verifyEqual(encodingDiagnostic.Severity, "error");
            testCase.verifyEmpty(document.Components);
            clear cleanup
        end

        function parseFilePreservesLfLineEndings(testCase)
            % parseFilePreservesLfLineEndings Keep the opened source convention.

            % Store a valid UTF-8 handle-based source using LF line endings only.
            source = strjoin(["classdef LfApp < handle", ...
                "properties", "UIFigure matlab.ui.Figure", "end", "methods", ...
                "function createComponents(app)", ...
                "app.UIFigure = uifigure();", "end", "end", "end"], newline) + ...
                newline;
            fixturePath = AppSourceParserTest.writeTemporaryBytes( ...
                unicode2native(source, "UTF-8"));
            cleanup = onCleanup(@() deleteIfPresent(fixturePath));

            % Do not normalize an opened LF source to the new-document default.
            document = yamada.source.AppSourceParser.parseFile(fixturePath);
            testCase.verifyEqual(document.LineEnding, "LF");
            clear cleanup
        end

        % Guarantee: a file MATLAB reports as erroneous, or whose block structure yamada cannot determine, is refused at load with its location.
        % Failure mode: a file with a syntax error or an unreadable block structure opens as an editable model, and later edits rewrite methods at the wrong place.
        function parseFileRefusesSourceWithSyntaxErrors(testCase)
            % parseFileRefusesSourceWithSyntaxErrors Report MATLAB's error with its line and keep the read bytes.
            source = strjoin(["classdef SyntaxErrorApp < handle", "methods", ...
                "function app = SyntaxErrorApp", "x = (1;", "end", "end", "end"], newline) + newline;
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            fixturePath = fullfile(string(folder), "SyntaxErrorApp.m");
            yamada.source.SourceWriter.write(fixturePath, source, "LF");
            [document, diagnostics] = yamada.source.AppSourceParser.parseFile(fixturePath);
            syntax = diagnostics([diagnostics.Code] == "matlab-syntax-error");
            testCase.verifyNotEmpty(syntax);
            testCase.verifyEqual(unique([syntax.Severity]), "error");
            testCase.verifyTrue(startsWith(syntax(1).Message, "Line 4:"));
            testCase.verifyEqual(document.OriginalText, source);
            testCase.verifyEmpty(document.Components);
        end

        function parseFileRefusesClassNameThatDiffersFromFileName(testCase)
            % parseFileRefusesClassNameThatDiffersFromFileName Read a class file the way MATLAB resolves it.
            source = strjoin(["classdef OtherName < handle", "end"], newline) + newline;
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            fixturePath = fullfile(string(folder), "FileName.m");
            yamada.source.SourceWriter.write(fixturePath, source, "LF");
            [~, diagnostics] = yamada.source.AppSourceParser.parseFile(fixturePath);
            testCase.verifyTrue(any([diagnostics.Code] == "matlab-syntax-error"));
        end

        function sourceThatCannotBeCheckedIsRefused(testCase)
            % sourceThatCannotBeCheckedIsRefused Refuse a file when Code Analyzer itself fails on it.
            source = strjoin(["classdef TextApp < handle", "end"], newline) + newline;
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            fixturePath = fullfile(string(folder), "TextApp.txt");
            yamada.source.SourceWriter.write(fixturePath, source, "LF");
            [document, diagnostics] = yamada.source.AppSourceParser.parseFile(fixturePath);
            testCase.verifyEqual([diagnostics.Code], "syntax-check-failed");
            testCase.verifyEqual(document.OriginalText, source);
        end

        function unresolvedBlockStructureIsRefused(testCase)
            % unresolvedBlockStructureIsRefused Refuse a shell escape that MATLAB accepts but yamada cannot place.
            % The escape hides the ends after it, so the method it is in is the block left open.
            source = strjoin(["classdef BangApp < handle", "methods", ...
                "function app = BangApp", "!echo (", "end", "end", "end"], newline) + newline;
            folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
            fixturePath = fullfile(string(folder), "BangApp.m");
            yamada.source.SourceWriter.write(fixturePath, source, "LF");
            [~, fileDiagnostics] = yamada.source.AppSourceParser.parseFile(fixturePath);
            [~, textDiagnostics] = yamada.source.AppSourceParser.parseText(source);
            for diagnostics = {fileDiagnostics, textDiagnostics}
                codes = [diagnostics{1}.Code];
                testCase.verifyFalse(any(codes == "matlab-syntax-error"));
                unresolved = diagnostics{1}(codes == "method-layout-unresolved");
                testCase.verifyNumElements(unresolved, 1);
                testCase.verifyEqual(unresolved.Severity, "error");
                testCase.verifyTrue(startsWith(unresolved.Message, "Line 3:"));
                testCase.verifySubstring(unresolved.Message, "function app = BangApp");
            end
        end

        % Guarantee: property accessors written with white space or a continuation around the dot are read as the methods MATLAB defines.
        % Failure mode: such a class is refused as having an unknown block structure, or its accessor is recorded under another name.
        function spacedAccessorNamesAreRead(testCase)
            % spacedAccessorNamesAreRead Record get.Value and set.Value whatever separates their parts.
            source = strjoin(["classdef AccessorApp < handle", "properties", "Value", "end", "methods", ...
                "function v = get . Value(obj)", "v = obj.Value;", "end", ...
                "function set ...", ".Value(obj, v)", "obj.Value = v;", "end", "end", "end"], newline) + newline;
            statements = omal.MatlabLexicalScanner.splitStatements(source);
            layout = yamada.source.ClassSourceLayout.analyze(statements);
            testCase.verifyTrue(layout.Valid);
            testCase.verifyEqual(sort([layout.Methods.Name]), ["get.Value", "set.Value"]);
        end
    end

    methods (Static, Access = private)
        function source = callbackFixture(expression)
            % callbackFixture Build inert source with one callback registration and one unrelated expression.
            arguments (Input)
                expression (1, 1) string
            end
            arguments (Output)
                source (1, 1) string
            end
            lines = ["classdef CallbackDiagnosticApp < handle"; "properties"; ...
                "UIFigure matlab.ui.Figure"; "Button matlab.ui.control.Button"; ...
                "Label matlab.ui.control.Label"; "end"; "methods"; ...
                "function app = CallbackDiagnosticApp"; "createComponents(app);"; "end"; ...
                "function createComponents(app)"; "app.UIFigure = uifigure('Visible','off');"; ...
                "app.Button = uibutton(app.UIFigure);"; "app.Label = uilabel(app.UIFigure);"; ...
                "app.Label.Text = message;"; "app.Button.ButtonPushedFcn = " + expression + ";"; ...
                "end"; "function Pressed(app, varargin)"; ...
                "assignin('base','yamadaCallbackDiagnosticSentinel',true);"; "end"; "end"; "end"];
            source = strjoin(lines, newline) + newline;
        end

        function result = fixturePath(name)
            % fixturePath Resolve one preserved parser fixture by file name.
            arguments (Input)
                name string
            end
            arguments (Output)
                result string
            end

            % Resolve from this test location so tests run from any work folder.
            testPath = mfilename("fullpath");
            testRoot = fileparts(fileparts(testPath));
            result = string(fullfile(testRoot, "fixtures", name));
            % Shared fixtures may have variants for older release catalogs.
            if isfile(result), result = yamadaFixturePath(name); end
        end

        function filePath = writeTemporaryBytes(bytes)
            % writeTemporaryBytes Create one isolated raw-byte parser fixture.
            arguments (Input)
                bytes uint8
            end
            arguments (Output)
                filePath string
            end

            % Preserve the requested test bytes without text-mode translation.
            filePath = string(tempname) + ".m";
            fileId = fopen(filePath, "wb");
            cleanup = onCleanup(@() fclose(fileId));
            fwrite(fileId, bytes, "uint8");
            clear cleanup
        end
    end
end

function deleteIfPresent(filePath)
% deleteIfPresent Remove a temporary parser fixture when it remains on disk.
arguments (Input)
    filePath string
end

% Keep cleanup idempotent after a test interruption or partial setup.
if isfile(filePath)
    delete(filePath);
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
