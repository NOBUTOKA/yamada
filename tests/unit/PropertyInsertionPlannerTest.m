classdef (TestTags = {'fast', 'parser', 'model', 'generation'}) PropertyInsertionPlannerTest < matlab.unittest.TestCase
    % PropertyInsertionPlannerTest Verify dependency-aware, source-preserving additions.
    %   The fixtures are owned handle-based text. Candidate parsing never executes
    %   the represented app, including its opaque calls or expressions.

    properties (Access = private)
        Registry yamada.model.ComponentRegistry
    end

    methods (TestClassSetup)
        function loadRegistry(testCase)
            % loadRegistry Load one read-only release catalog for the fixture class.
            testCase.Registry = yamada.model.ComponentRegistry.current();
        end
    end

    methods (Test)
        % Guarantee: insertion plans follow later writes, place source where the model assumes, and leave nothing on rejection.
        % Failure mode: generated source and modeled state use different slots, or a rejected insertion leaves history.
        %   A property command plans its insertions on its candidate after writing the requested values. These tests
        %   write those values directly to plan each placement without the rest of the command.
        function cachedPlansInvalidateOnLaterWrites(testCase)
            % cachedPlansInvalidateOnLaterWrites Reuse an exact plan until a later write changes the value.
            [document, component] = testCase.fixture("app.Control = uidropdown(app.UIFigure);");
            component.setProperty("Tooltip", "first");
            first = yamada.source.PropertyInsertionPlanner.plan(document, component);
            source = first.Edits;
            second = yamada.source.PropertyInsertionPlanner.plan(document, component);
            testCase.verifyEqual(second.Edits, source);
            testCase.verifyEqual(string(second.Component.getProperty("Tooltip").LiteralValue), "first");
            component.setProperty("Tooltip", "second");
            third = yamada.source.PropertyInsertionPlanner.plan(document, component);
            testCase.verifyEqual(string(third.Component.getProperty("Tooltip").LiteralValue), "second");
        end

        function sourceGenerationAndEffectiveStateUseTheSamePlacement(testCase)
            % sourceGenerationAndEffectiveStateUseTheSamePlacement Keep transactional edits and source output aligned.
            [document, component] = testCase.fixture(["app.Control = uidropdown(app.UIFigure);", ...
                "app.Control.Items = [""A"" ""B""];", "app.Control.ItemsData = [10 20];"]);
            document.setProperty(component.Id, struct("Path", "Value", "Value", {20}));
            source = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyGreaterThan(strfind(source, "app.Control.Value = 20;"), strfind(source, "app.Control.ItemsData = [10 20];"));
            states = document.getEffectivePropertyStates(component.Id);
            value = states(arrayfun(@(state) state.Definition.Path == "Value", states)).Resolution;
            testCase.verifyEqual(value.EffectiveValue, 20);
            testCase.verifyEqual(value.ExplicitKind, "literal");
            testCase.verifyEqual(value.LastSettingId, component.getSettings("Value").Id);
            document.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), document.OriginalText);
            document.redo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), source);
        end

        function constructorAdditionsRemainEditableAfterReparse(testCase)
            % constructorAdditionsRemainEditableAfterReparse Bind the added token to a fresh immutable source occurrence.
            [document, component] = testCase.fixture("app.Control = uidropdown(app.UIFigure, Items=[""A"" ""B""], ItemsData=[10 20]);");
            document.setProperty(component.Id, struct("Path", "Value", "Value", {20}));
            source = yamada.source.RoundTripGenerator().generate(document);
            reopened = yamada.source.AppSourceParser.parseText(source);
            selected = reopened.getComponentByName("Control");
            testCase.verifyEqual(selected.getSettings("Value").Method, "nameValue");
            reopened.setProperty(selected.Id, struct("Path", "Value", "Value", {10}));
            modified = yamada.source.RoundTripGenerator().generate(reopened);
            testCase.verifySubstring(modified, "Value=10");
            testCase.verifyFalse(contains(modified, "app.Control.Value ="));
            reopened.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(reopened), source);
        end

        function invalidInsertionLeavesDocumentAndHistoryUntouched(testCase)
            % invalidInsertionLeavesDocumentAndHistoryUntouched Reject invalid values without mutating history.
            [document, component] = testCase.fixture(["app.Control = uidropdown(app.UIFigure);", ...
                "observed = app.Control.Value;", "app.Control.Items = [""A"" ""B""];", ...
                "app.Control.ItemsData = [10 20];"]);
            before = component.settingSnapshot();
            testCase.verifyError(@() document.setProperty(component.Id, struct("Path", "Value", "Value", {30})), ...
                "yamada:DocumentModel:UnsafePropertyEdit");
            testCase.verifyEqual(component.settingSnapshot(), before);
            testCase.verifyEmpty(component.getProperty("Value"));
            testCase.verifyEqual(document.HistoryIndex, 0);
            testCase.verifyFalse(document.IsDirty);
        end

        % Guarantee: new settings are inserted after their prerequisites and before their dependents.
        % Failure mode: Value is inserted before ItemsData, or Units after Position, changing run-time results.
        function positionalInitializationAddsAfterTheLastPrerequisite(testCase)
            % positionalInitializationAddsAfterTheLastPrerequisite Place Value after both item-domain settings.
            [document, component] = testCase.fixture(["app.Control = uidropdown(app.UIFigure);", ...
                "app.Control.Items = [""A"" ""B""];", "app.Control.ItemsData = [10 20];"]);
            component.setProperty("Value", 20);
            plan = yamada.source.PropertyInsertionPlanner.plan(document, component);
            testCase.verifyEqual(plan.Placements.Method, "assignment");
            testCase.verifyGreaterThanOrEqual(plan.Placements.Offset, component.getSettings("ItemsData").SourceSpan.EndOffset);
            testCase.verifyEqual(plan.Component.getProperty("Value").LiteralValue, 20);
            testCase.verifyFalse(contains(document.OriginalText, "app.Control.Value ="));
        end

        function prerequisitesPrecedeExistingDependentAssignments(testCase)
            % prerequisitesPrecedeExistingDependentAssignments Insert Units before an existing Position setter.
            [document, component] = testCase.fixture(["app.Control = geoaxes(app.UIFigure);", ...
                "app.Control.Position = [400 20 340 180];", "app.Control.Tag = ""map"";"]);
            document.setProperty(component.Id, struct("Path", "Units", "Value", {"pixels"}));
            source = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyLessThan(strfind(source, "app.Control.Units ="), ...
                strfind(source, "app.Control.Position = [400 20 340 180];"));
            testCase.verifySubstring(source, "app.Control.Position = [400 20 340 180];");
        end

        function prerequisitesPrecedeExistingDependentArguments(testCase)
            % prerequisitesPrecedeExistingDependentArguments Insert a Units argument before an existing Position argument.
            [document, component] = testCase.fixture( ...
                "app.Control = polaraxes(app.UIFigure, Position=[20 20 340 180]);");
            document.setProperty(component.Id, struct("Path", "Units", "Value", {"pixels"}));
            source = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyLessThan(strfind(source, "Units="), strfind(source, "Position=[20 20 340 180]"));
        end

        % Guarantee: insertions follow the existing source style and change only inserted text.
        % Failure mode: insertion rebuilds a constructor, moves a trailing comment, or drops opaque arguments.
        function constructorStylesReceiveDocumentedNameValueArguments(testCase)
            % constructorStylesReceiveDocumentedNameValueArguments Preserve both original name-value spellings.
            cases = ["app.Control = uidropdown(app.UIFigure, Items=[""A"" ""B""], ItemsData=[10 20]);", ...
                "app.Control = uidropdown(app.UIFigure, 'Items', {'A','B'}, 'ItemsData', [10 20]);"];
            for creation = cases
                [document, component] = testCase.fixture(creation);
                component.setProperty("Value", 20);
                plan = yamada.source.PropertyInsertionPlanner.plan(document, component);
                testCase.verifyEqual(plan.Placements.Method, "nameValue");
                testCase.verifyEqual(plan.Component.getSettings("Value").Method, "nameValue");
                testCase.verifyEqual(plan.Component.getSettings("Value").Syntax, component.Settings(1).Syntax);
                testCase.verifyFalse(contains(plan.Document.OriginalText, "app.Control.Value ="));
            end
        end

        function mixedSettingsKeepNewValuesInTheAssignmentPhase(testCase)
            % mixedSettingsKeepNewValuesInTheAssignmentPhase Do not turn mixed initialization into constructor-only style.
            [document, component] = testCase.fixture([ ...
                "app.Control = uidropdown(app.UIFigure, Items=[""A"" ""B""]);", ...
                "app.Control.ItemsData = [10 20];"]);
            component.setProperty("Value", 20);
            plan = yamada.source.PropertyInsertionPlanner.plan(document, component);
            testCase.verifyEqual(plan.Placements.Method, "assignment");
        end

        function documentedPropertiesUseTheExistingConstructorStyle(testCase)
            % documentedPropertiesUseTheExistingConstructorStyle Insert ordinary properties without a per-property support flag.
            [document, component] = testCase.fixture("app.Control = uidropdown(app.UIFigure, Items=[""A"" ""B""]);");
            component.setProperty("Tooltip", "Hint");
            plan = yamada.source.PropertyInsertionPlanner.plan(document, component);
            testCase.verifyEqual(plan.Placements.Method, "nameValue");
            testCase.verifySubstring(plan.Document.OriginalText, "Tooltip=""Hint""");
        end

        function simultaneousAdditionsUseOneStableDependencyOrder(testCase)
            % simultaneousAdditionsUseOneStableDependencyOrder Keep same-offset insertions from reversing their order.
            % Guarantee and failure mode: shared with positionalInitializationAddsAfterTheLastPrerequisite.
            [document, component] = testCase.fixture("app.Control = uidropdown(app.UIFigure, FontSize=14);");
            component.setProperty("Value", 20);
            component.setProperty("ItemsData", [10 20]);
            component.setProperty("Items", ["A" "B"]);
            plan = yamada.source.PropertyInsertionPlanner.plan(document, component);
            testCase.verifyEqual(string({plan.Placements.Path}), ["Items", "ItemsData", "Value"]);
            testCase.verifyEqual(string({plan.Component.Settings.Path}), ["Items", "ItemsData", "Value", "FontSize"]);
        end

        % Guarantee: inserting a range keeps dependent values as they were, restating them in the same undo step when needed.
        % Failure mode: a new Limits clamps or invalidates an existing Value, or a widened range releases a value the native control had clamped.
        function aNewRangeCanRepairAnEarlierOutOfDefaultValue(testCase)
            % aNewRangeCanRepairAnEarlierOutOfDefaultValue Validate the candidate sequence rather than pending-at-end fiction.
            [document, component] = testCase.fixture(["app.Control = uislider(app.UIFigure);", "app.Control.Value = 150;"]);
            component.setProperty("Limits", [120 200]);
            plan = yamada.source.PropertyInsertionPlanner.plan(document, component);
            testCase.verifyLessThan(plan.Placements.Offset, component.getSettings("Value").SourceSpan.StartOffset);
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(plan.Document.Diagnostics));
        end

        function aLaterRangeSetterRestatesTheClampedValue(testCase)
            % aLaterRangeSetterRestatesTheClampedValue Rewrite an earlier literal to the value a later setter leaves.
            [document, component] = testCase.fixture(["app.Control = uislider(app.UIFigure);", "app.Control.Value = 20;"]);
            component.setProperty("Limits", [50 100]);
            plan = yamada.source.PropertyInsertionPlanner.plan(document, component);
            testCase.verifyGreaterThanOrEqual(plan.Placements.Offset, component.getSettings("Value").SourceSpan.EndOffset);
            states = plan.Document.getEffectivePropertyStates(plan.Component.Id);
            testCase.verifyEqual(states(arrayfun(@(state) state.Definition.Path == "Value", states)).Resolution.EffectiveValue, 50);
            testCase.verifyEqual(plan.Component.getSettings("Value").LiteralValue, 50);
            testCase.verifySubstring(plan.Document.OriginalText, "app.Control.Value = 50;");
        end

        function restatedDependentsUndoWithTheInsertion(testCase)
            % restatedDependentsUndoWithTheInsertion Keep the insertion and its restatement in one history step.
            [document, component] = testCase.fixture(["app.Control = uislider(app.UIFigure);", "app.Control.Value = 20;"]);
            original = document.CurrentText;
            document.setProperty(component.Id, struct("Path", "Limits", "Value", {[50 100]}));
            edited = document.CurrentText;
            testCase.verifySubstring(edited, "app.Control.Value = 50;");
            document.undo();
            testCase.verifyEqual(document.CurrentText, original);
            document.redo();
            testCase.verifyEqual(document.CurrentText, edited);
        end

        function widenedPrerequisitesKeepTheClampedDependent(testCase)
            % widenedPrerequisitesKeepTheClampedDependent Keep a restated value when its range widens again.
            [document, component] = testCase.fixture(["app.Control = uislider(app.UIFigure);", "app.Control.Value = 20;"]);
            document.setProperty(component.Id, struct("Path", "Limits", "Value", {[50 100]}));
            testCase.verifySubstring(document.CurrentText, "app.Control.Value = 50;");
            component = document.getComponentByName("Control");
            changes = yamada.model.PropertyTransaction.singleChange("Limits", [10 100]);
            changes = document.restateDependentChanges(component.Id, changes);
            document.setProperty(component.Id, changes);
            testCase.verifySubstring(document.CurrentText, "app.Control.Value = 50;");
            testCase.verifySubstring(document.CurrentText, "app.Control.Limits = [10 100];");
            component = document.getComponentByName("Control");
            states = document.getEffectivePropertyStates(component.Id);
            testCase.verifyEqual(states(arrayfun(@(state) state.Definition.Path == "Value", states)).Resolution.EffectiveValue, 50);

            % A stored Value that an existing later range already clamps is restated before widening.
            [document, component] = testCase.fixture(["app.Control = uislider(app.UIFigure);", ...
                "app.Control.Value = 80;", "app.Control.Limits = [0 50];"]);
            changes = yamada.model.PropertyTransaction.singleChange("Limits", [0 100]);
            changes = document.restateDependentChanges(component.Id, changes);
            document.setProperty(component.Id, changes);
            testCase.verifySubstring(document.CurrentText, "app.Control.Value = 50;");
            testCase.verifySubstring(document.CurrentText, "app.Control.Limits = [0 100];");
        end

        function widenedPrerequisitesKeepAnUnstoredBoundedValue(testCase)
            % widenedPrerequisitesKeepAnUnstoredBoundedValue Store a clamped default before widening its range.
            testCase.assumeFalse(isMATLABReleaseOlderThan("R2023b"), "Range sliders require R2023b or later.");
            [document, component] = testCase.fixture("app.Control = uislider(app.UIFigure, ""range"");");
            document.setProperty(component.Id, struct("Path", "Limits", "Value", {[20 100]}));
            testCase.verifyEmpty(strfind(document.CurrentText, "app.Control.Value"));
            component = document.getComponentByName("Control");
            changes = yamada.model.PropertyTransaction.singleChange("Limits", [10 100]);
            changes = document.restateDependentChanges(component.Id, changes);
            document.setProperty(component.Id, changes);
            testCase.verifySubstring(document.CurrentText, "app.Control.Value = [20 100];");
            component = document.getComponentByName("Control");
            states = document.getEffectivePropertyStates(component.Id);
            testCase.verifyEqual(states(arrayfun(@(state) state.Definition.Path == "Value", states)).Resolution.EffectiveValue, [20 100]);
        end

        function widenedLimitsKeepAnUnstoredNumericValue(testCase)
            % widenedLimitsKeepAnUnstoredNumericValue Store a clamped spinner default before widening its range.
            [document, component] = testCase.fixture("app.Control = uispinner(app.UIFigure);");
            document.setProperty(component.Id, struct("Path", "Limits", "Value", {[5 10]}));
            component = document.getComponentByName("Control");
            changes = yamada.model.PropertyTransaction.singleChange("Limits", [0 10]);
            changes = document.restateDependentChanges(component.Id, changes);
            document.setProperty(component.Id, changes);
            testCase.verifySubstring(document.CurrentText, "app.Control.Value = 5;");
            component = document.getComponentByName("Control");
            states = document.getEffectivePropertyStates(component.Id);
            testCase.verifyEqual(states(arrayfun(@(state) state.Definition.Path == "Value", states)).Resolution.EffectiveValue, 5);
        end

        function narrowedLimitsClampALaterStoredValue(testCase)
            % narrowedLimitsClampALaterStoredValue Restate a later Value that new Limits would reject.
            [document, component] = testCase.fixture(["app.Control = uislider(app.UIFigure);", ...
                "app.Control.Limits = [10 100];", "app.Control.Value = 50;"]);
            changes = yamada.model.PropertyTransaction.singleChange("Limits", [60 100]);
            changes = document.restateDependentChanges(component.Id, changes);
            document.setProperty(component.Id, changes);
            testCase.verifySubstring(document.CurrentText, "app.Control.Limits = [60 100];");
            testCase.verifySubstring(document.CurrentText, "app.Control.Value = 60;");
        end

        % Guarantee: new Limits after a constructor Value store the clamped value once, with both changes in one undo step.
        % Failure mode: the request and the placement both replace the same constructor literal, so the edit fails with overlapping edits. narrowedLimitsClampALaterStoredValue places no new setting.
        function narrowedLimitsClampAConstructorValue(testCase)
            % narrowedLimitsClampAConstructorValue Insert Limits after an assignment that blocks a constructor argument.
            for factory = ["uislider" "uispinner" "uiknob"]
                [document, component] = testCase.fixture(["app.Control = " + factory + "(app.UIFigure,""Value"",50);", ...
                    "app.Control.Visible = 'on';"]);
                before = document.CurrentText;
                document.commitPropertyChanges(component.Id, struct("Path", "Limits", "Value", [0 10]));
                after = document.CurrentText;
                testCase.verifySubstring(after, factory + "(app.UIFigure,""Value"",10);");
                testCase.verifySubstring(after, "app.Control.Visible = 'on';");
                testCase.verifySubstring(after, "app.Control.Limits = [0 10];");
                testCase.verifyEqual(document.HistoryIndex, 1);
                document.undo();
                testCase.verifyEqual(document.CurrentText, before);
                document.redo();
                testCase.verifyEqual(document.CurrentText, after);
            end
        end

        % Guarantee: a dependent is left unrestated only when its manual Mode or a later assignment keeps it, is restated whenever its Mode or copy source can still change it, and a kept dependent is decided without any candidate trial.
        % Failure mode: a planner skips the restatement of a dependent whose stored Mode or literal the edit changes, restates one it keeps, or falls back to whole-document candidate trials for a dependent the catalog already decides, making the edit slow.
        function restatementsFollowModesAndAutomaticCopies(testCase)
            % restatementsFollowModesAndAutomaticCopies Compare kept and restated Mode and copy dependents.
            cases = {
                ["app.Control = uiaxes(app.UIFigure);", "app.Control.XLim = [0 10];", "app.Control.XLimMode = 'manual';"], ...
                    struct("Path", "XLim", "Value", [0 20]), "app.Control.XLimMode = 'manual';", true
                ["app.Control = uiaxes(app.UIFigure);", "app.Control.XLimMode = 'manual';", "app.Control.XLim = [0 10];"], ...
                    struct("Path", "XLim", "Value", [0 20]), "app.Control.XLimMode = 'manual';", true
                ["app.Control = uiaxes(app.UIFigure);", "app.Control.XLimMode = 'auto';", "app.Control.XLim = [0 10];"], ...
                    struct("Path", "XLim", "Value", [0 20]), "app.Control.XLimMode = ""manual"";", false
                ["app.Control = uiaxes(app.UIFigure);", "app.Control.GridLineWidth = 2;"], ...
                    struct("Path", "LineWidth", "Value", 3), "app.Control.GridLineWidth = 2;", true
                ["app.Control = uiaxes(app.UIFigure);", "app.Control.GridLineWidth = 2;", "app.Control.GridLineWidthMode = 'auto';"], ...
                    struct("Path", "LineWidth", "Value", 3), "app.Control.GridLineWidth = 3;", false
                ["app.Control = uislider(app.UIFigure);", "app.Control.MajorTicks = [0 50 100];", "app.Control.MajorTickLabels = {'a','b','c'};"], ...
                    struct("Path", "MajorTicks", "Value", [0 25 100]), "app.Control.MajorTickLabels = {'a','b','c'};", true
                ["app.Control = uiaxes(app.UIFigure);", "app.Control.GridAlpha = 0.2;", "app.Control.GridAlphaMode = 'auto';"], ...
                    struct("Path", "GridAlpha", "Value", 0.4), "app.Control.GridAlphaMode = 'auto';", true
                };
            for index = 1:size(cases, 1)
                [document, component] = testCase.fixture(cases{index, 1});

                % A dependent the catalog decides must not reach the whole-document candidate trial.
                %   Only those cases run inside the scope: with shadow verification on, a trial
                %   inside it raises an error that the restatement would catch.
                if cases{index, 4}
                    yamada.validation.FastPathScope.resetCalls();
                    scope = yamada.validation.FastPathScope.enter("property"); %#ok<NASGU>
                    changes = document.restateDependentChanges(component.Id, cases{index, 2});
                    clear scope
                    testCase.verifyEqual(numEntries(yamada.validation.FastPathScope.calls()), 0, cases{index, 3});
                else
                    changes = document.restateDependentChanges(component.Id, cases{index, 2});
                end

                % The committed edit must keep the requested value and the expected dependent source.
                document.setProperty(component.Id, changes);
                testCase.verifySubstring(document.CurrentText, cases{index, 3}, cases{index, 3});
                EditAssertions.verifySource(testCase, document);
            end
        end

        % Guarantee: insertion slots follow execution order across helpers and opaque calls.
        % Failure mode: a slot chosen by file offset runs before its prerequisite or in a helper that runs several times.
        function prerequisitesPermitInsertionBeyondOpaqueBoundaries(testCase)
            % prerequisitesPermitInsertionBeyondOpaqueBoundaries Preserve unknown code while following later prerequisites.
            [document, component] = testCase.fixture(["app.Control = uidropdown(app.UIFigure);", ...
                "observed = app.Control.Value;", "app.Control.Items = [""A"" ""B""];", ...
                "app.Control.ItemsData = [10 20];"]);
            component.setProperty("Value", 20);
            plan = yamada.source.PropertyInsertionPlanner.plan(document, component);
            testCase.verifyGreaterThanOrEqual(plan.Placements.Offset, component.getSettings("ItemsData").SourceSpan.EndOffset);
            testCase.verifyEqual(plan.Component.getProperty("Value").LiteralValue, 20);
            testCase.verifySubstring(plan.Document.OriginalText, "observed = app.Control.Value;");
        end

        function helperOrderUsesExecutionRatherThanFileOffsets(testCase)
            % helperOrderUsesExecutionRatherThanFileOffsets Allow a later initializer that is declared earlier in the file.
            [document, component] = testCase.helperFixture(false);
            component.setProperty("Value", 20);
            plan = yamada.source.PropertyInsertionPlanner.plan(document, component);
            testCase.verifyEqual(plan.Placements.OwnerMethod, "configure");
            testCase.verifyLessThan(plan.Placements.Offset, component.SourceSpans.Creation.StartOffset);
            setting = component.getSettings("Items");
            testCase.verifyEqual(setting.OwnerMethod, "configure");
            testCase.verifyNotEmpty(setting.ScopeSpan);
            testCase.verifyNotEmpty(setting.InitializationScopeId);
        end

        function opaqueCallUsesTheDependencySelectedInterval(testCase)
            % opaqueCallUsesTheDependencySelectedInterval Keep independent edits before calls and dependent edits after them.
            [document, component] = testCase.fixture(["app.Control = uidropdown(app.UIFigure);", ...
                "observe(app.Control);", "app.Control.Items = [""A"" ""B""];", ...
                "observeAgain(app.Control);"]);
            component.setProperty("Value", "B");
            plan = yamada.source.PropertyInsertionPlanner.plan(document, component);
            testCase.verifyGreaterThanOrEqual(plan.Placements.Offset, component.getSettings("Items").SourceSpan.EndOffset);
            testCase.verifyLessThan(plan.Placements.Offset, strfind(char(document.OriginalText), 'observeAgain('));
            testCase.verifyEqual(plan.Component.getProperty("Value").LiteralValue, "B");
        end

        function helperReturnKeepsLaterCallerInitializationReachable(testCase)
            % helperReturnKeepsLaterCallerInitializationReachable Continue insertion planning after a callee returns.
            [original, ~] = testCase.helperFixture(false);
            source = replace(original.OriginalText, "app.Control = uidropdown(app.UIFigure);", ...
                "app.Control = uidropdown(app.UIFigure);" + sprintf("\r\n") + "return;");
            document = yamada.source.AppSourceParser.parseText(source);
            component = document.getComponentByName("Control");
            component.setProperty("Value", 20);
            plan = yamada.source.PropertyInsertionPlanner.plan(document, component);
            testCase.verifyEqual(plan.Placements.OwnerMethod, "configure");
            testCase.verifyEqual(plan.Component.getProperty("Value").LiteralValue, 20);
        end

        function repeatedHelpersUseTheFinalUniqueCallSite(testCase)
            % repeatedHelpersUseTheFinalUniqueCallSite Avoid inserting one source setting into multiple execution visits.
            [document, component] = testCase.helperFixture(true);
            component.setProperty("Value", 20);
            plan = yamada.source.PropertyInsertionPlanner.plan(document, component);
            testCase.verifyEqual(plan.Placements.OwnerMethod, "PlacementApp");
            testCase.verifyNumElements(plan.Component.getSettings("Value"), 1);
        end

        function trailingFactoryCommentsKeepTheirOriginalLine(testCase)
            % trailingFactoryCommentsKeepTheirOriginalLine Do not attach an existing trailing comment to a new assignment.
            % Guarantee and failure mode: shared with constructorStylesReceiveDocumentedNameValueArguments.
            [document, component] = testCase.fixture("app.Control = uislider(app.UIFigure); % creation note");
            component.setProperty("Value", 75);
            plan = yamada.source.PropertyInsertionPlanner.plan(document, component);
            testCase.verifySubstring(plan.Document.OriginalText, ...
                "uislider(app.UIFigure); % creation note" + sprintf("\r\n") + "app.Control.Value = 75;");
        end

        function multilineConstructorArgumentsRetainOpaqueAndCommentTokens(testCase)
            % multilineConstructorArgumentsRetainOpaqueAndCommentTokens Edit only the inserted argument text.
            creation = ["app.Control = uidropdown(app.UIFigure, ... % factory", ...
                "    'Items', {'A','B'}, ... % labels", "    'ItemsData', [10 20] ... % data", "    );"];
            [document, component] = testCase.fixture(creation);
            component.setProperty("Value", 20);
            plan = yamada.source.PropertyInsertionPlanner.plan(document, component);
            testCase.verifyEqual(plan.Placements.Method, "nameValue");
            testCase.verifySubstring(plan.Document.OriginalText, "... % factory");
            testCase.verifySubstring(plan.Document.OriginalText, "... % labels");
            testCase.verifySubstring(plan.Document.OriginalText, "... % data");
            testCase.verifyEqual(plan.Component.getProperty("Value").LiteralValue, 20);
        end

        function opaqueNamedArgumentsAreKeptWithoutEvaluation(testCase)
            % opaqueNamedArgumentsAreKeptWithoutEvaluation Do not rebuild a constructor from its safe literal subset.
            [document, component] = testCase.fixture( ...
                "app.Control = uidropdown(app.UIFigure, Items=[""A"" ""B""], ItemsData=[10 20], Tooltip=""Opaque"" + ""Hint"");");
            component.setProperty("Value", 20);
            plan = yamada.source.PropertyInsertionPlanner.plan(document, component);
            testCase.verifySubstring(plan.Document.OriginalText, "Tooltip=""Opaque"" + ""Hint""");
            testCase.verifyEqual(plan.Component.getProperty("Tooltip").SourceExpression, """Opaque"" + ""Hint""");
            testCase.verifyEqual(plan.Component.getProperty("Value").LiteralValue, 20);
        end
    end

    methods (Access = private)
        function [document, component] = fixture(testCase, initialization)
            % fixture Parse owned initialization text without running the represented app.
            arguments (Input)
                testCase (1, 1) PropertyInsertionPlannerTest
                initialization (1, :) string
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
            end
            source = strjoin(["classdef PlacementApp < handle", "properties", ...
                "UIFigure matlab.ui.Figure", "Control", "end", "methods", ...
                "function app = PlacementApp", "createComponents(app);", "end", ...
                "function createComponents(app)", "app.UIFigure = uifigure(Visible='off');", ...
                initialization, "end", "end", "end"], sprintf("\r\n"));
            document = yamada.source.AppSourceParser.parseText(source);
            component = document.getComponentByName("Control");
        end

        function [document, component] = helperFixture(testCase, repeated)
            % helperFixture Keep helper declaration order different from the constructor call trace.
            arguments (Input)
                testCase (1, 1) PropertyInsertionPlannerTest
                repeated (1, 1) logical
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
            end
            calls = ["createComponents(app);", "configure(app);"];
            if repeated, calls(end + 1) = "configure(app);"; end
            source = strjoin(["classdef PlacementApp < handle", "properties", ...
                "UIFigure matlab.ui.Figure", "Control", "end", "methods", ...
                "function app = PlacementApp", calls, "end", ...
                "function configure(app)", "app.Control.Items = [""A"" ""B""];", ...
                "app.Control.ItemsData = [10 20];", "end", ...
                "function createComponents(app)", "app.UIFigure = uifigure(Visible='off');", ...
                "app.Control = uidropdown(app.UIFigure);", "end", "end", "end"], sprintf("\r\n"));
            document = yamada.source.AppSourceParser.parseText(source);
            component = document.getComponentByName("Control");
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
