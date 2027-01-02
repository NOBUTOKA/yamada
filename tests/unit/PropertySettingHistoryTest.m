classdef (TestTags = {'fast', 'parser', 'model', 'generation'}) PropertySettingHistoryTest < matlab.unittest.TestCase
    % PropertySettingHistoryTest Verify shared source history and original-location edits.
    %   The tests parse owned source fixtures without constructing or executing
    %   the represented application and check immutable occurrence ownership.

    methods (Test)
        % Guarantee: an edit replaces only the effective occurrence of a property and keeps all earlier occurrences and their spelling.
        % Failure mode: an edit collapses repeated assignments, rewrites the constructor syntax, or drops an earlier opaque setting.
        function repeatedNumericEditsRetainEverySourceOccurrence(testCase)
            % repeatedNumericEditsRetainEverySourceOccurrence Replace only the final owned value in either syntax.
            for assignments = [false true]
                statements = "app.StatusLabel = uilabel(app.UIFigure, FontSize=17); % constructor";
                target = "FontSize=17";
                replacement = "FontSize=31";
                if assignments
                    statements = [statements, ...
                        "app.StatusLabel.FontSize = 19; % earlier", ...
                        "app.StatusLabel.FontSize = 21; % final"]; %#ok<AGROW>
                    target = "FontSize = 21";
                    replacement = "FontSize = 31";
                end
                source = testCase.fixture(statements);
                document = yamada.source.AppSourceParser.parseText(source);
                label = document.getComponentByName("StatusLabel");
                settings = label.Settings;
                document.setProperty(label.Id, struct("Path", "FontSize", "Value", {23}));
                document.setProperty(label.Id, ...
                    yamada.model.PropertyTransaction.singleChange("FontSize", 31));
                testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), ...
                    replace(source, target, replacement));
                testCase.verifyEqual(string({label.Settings.Id}), string({settings.Id}));
                testCase.verifyEqual([label.getSettings("FontSize").LiteralValue], [settings(1:end - 1).LiteralValue 31]);
                testCase.verifyEqual(document.OriginalText, source);
                document.undo();
                document.undo();
                testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), source);
            end
        end

        % Guarantee: an edit of a value that initialization reads on several visits gives every occurrence of that value the new value, also after Undo and Redo.
        % Failure mode: only the occurrence the editor shows takes the new value, so the model keeps the old text of the other visit beside the edited source.
        function editOfRepeatedlyRunValueUpdatesEveryVisit(testCase)
            % editOfRepeatedlyRunValueUpdatesEveryVisit Edit a label text that a helper method writes twice.
            source = strjoin(["classdef SettingApp < handle", "properties", "UIFigure", "StatusLabel", "end", ...
                "methods", "function app = SettingApp", "app.UIFigure = uifigure(""Visible"", ""off"");", ...
                "app.StatusLabel = uilabel(app.UIFigure);", "Run(app);", "Run(app);", "end", ...
                "function Run(app)", "app.StatusLabel.Text = ""inside"";", "end", "end", "end"], string(newline));
            document = yamada.source.AppSourceParser.parseText(source);
            opened = EditAssertions.capture(document);
            label = document.getComponentByName("StatusLabel");
            document.commitPropertyChanges(label.Id, struct("Path", "Text", "Value", {'edited'}));
            EditAssertions.verifySource(testCase, document);
            testCase.verifyEqual(string({label.getSettings("Text").LiteralValue}), ["edited" "edited"]);
            EditAssertions.verifyReplay(testCase, document, opened, EditAssertions.capture(document));
        end

        function subtreeDeletionRemovesAllHistoricalAssignments(testCase)
            % subtreeDeletionRemovesAllHistoricalAssignments Avoid leaving shadowed settings after deletion.
            % Guarantee: deleting a component removes every assignment to it.
            % Failure mode: a shadowed earlier assignment survives deletion and the saved app errors.

            source = testCase.fixture([ ...
                "app.StatusLabel = uilabel(app.UIFigure, Text=""First"");", ...
                "app.StatusLabel.Text = ""Second"";", ...
                "app.StatusLabel.Text = ""Third"";"]);
            document = yamada.source.AppSourceParser.parseText(source);
            component = document.getComponentByName("StatusLabel");
            document.removeSubtree(component.Id);
            generated = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyFalse(contains(generated, "app.StatusLabel"));
            document.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), source);
            testCase.verifyNumElements(document.getComponent(component.Id).getSettings("Text"), 3);
        end

        function retainsConstructorAndAllLaterAssignments(testCase)
            % retainsConstructorAndAllLaterAssignments Keep the last explicit setting as the editable projection.
            % Guarantee and failure mode: shared with repeatedNumericEditsRetainEverySourceOccurrence.

            source = testCase.fixture([ ...
                "app.StatusLabel = uilabel(app.UIFigure, Text=""First"");", ...
                "app.StatusLabel.Tooltip = ""Hint"";", ...
                "app.StatusLabel.Text = ""Second"";", ...
                "app.StatusLabel.Text = ""Third"";"]);
            document = yamada.source.AppSourceParser.parseText(source);
            component = document.getComponentByName("StatusLabel");
            settings = component.getSettings("Text");
            testCase.verifyEqual(string({settings.Method}), ["nameValue", "assignment", "assignment"]);
            testCase.verifyEqual([settings.LiteralValue], ["First", "Second", "Third"]);
            testCase.verifyEqual(component.getProperty("Text").LiteralValue, "Third");
            testCase.verifyTrue(all(diff([component.Settings.Sequence]) > 0));

            document.setProperty(component.Id, struct("Path", "Text", "Value", {"Updated"}));
            [generated, diagnostics] = yamada.source.RoundTripGenerator().generate(document);
            testCase.verifyFalse(yamada.validation.ModelValidator.hasErrors(diagnostics));
            testCase.verifyEqual(generated, replace(source, """Third""", """Updated"""));
            testCase.verifyEqual([component.getSettings("Text").LiteralValue], ["First", "Second", "Updated"]);
        end

        function constructorEditPreservesBothSyntaxSpellingsAndComments(testCase)
            % constructorEditPreservesBothSyntaxSpellingsAndComments Replace only the original argument value.

            for argument = ["Text=""First""", """Text"", ""First"""]
                source = testCase.fixture([ ...
                    "app.StatusLabel = uilabel(app.UIFigure, ... % keep constructor comment", ...
                    "    " + argument + "); % keep trailing comment"]);
                document = yamada.source.AppSourceParser.parseText(source);
                component = document.getComponentByName("StatusLabel");
                setting = component.getSettings("Text");
                document.setProperty(component.Id, struct("Path", "Text", "Value", {"Updated"}));
                generated = yamada.source.RoundTripGenerator().generate(document);
                testCase.verifyEqual(generated, replace(source, """First""", """Updated"""));
                testCase.verifyEqual(component.CreationArguments, {"Text", "Updated"});
                testCase.verifyEqual(setting.LiteralValue, "First");
                testCase.verifyNumElements(component.getSettings("Text"), 1);

                document.undo();
                testCase.verifyEqual(component.CreationArguments, {"Text", "First"});
                testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), source);
                document.redo();
                testCase.verifyEqual(component.getSettings("Text").Id, setting.Id);
                testCase.verifyEqual(component.getProperty("Text").LiteralValue, "Updated");
            end
        end

        function laterLiteralOverridesEarlierOpaqueSettingWithoutDiscardingIt(testCase)
            % laterLiteralOverridesEarlierOpaqueSettingWithoutDiscardingIt Separate source opacity from final certainty.

            source = testCase.fixture([ ...
                "app.StatusLabel = uilabel(app.UIFigure, Text=""Initial"" + ""Text"");", ...
                "app.StatusLabel.Text = ""Ready"";"]);
            document = yamada.source.AppSourceParser.parseText(source);
            component = document.getComponentByName("StatusLabel");
            settings = component.getSettings("Text");
            testCase.verifyNumElements(settings, 2);
            testCase.verifyEqual(settings(1).SourceExpression, """Initial"" + ""Text""");
            testCase.verifyTrue(component.getProperty("Text").IsEditable);
            document.setProperty(component.Id, struct("Path", "Text", "Value", {"Updated"}));
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), ...
                replace(source, """Ready""", """Updated"""));
        end

        function noEditPreservesCommentsInsideAssignmentValues(testCase)
            % noEditPreservesCommentsInsideAssignmentValues Compare parsed originals instead of reparsing raw trivia.
            % Guarantee: unchanged source round-trips with comments inside values.
            % Failure mode: comparison against a reparse treats trivia as a change and rewrites the value.

            source = testCase.fixture([ ...
                "app.StatusLabel = uilabel(app.UIFigure);", ...
                "app.StatusLabel.Position = [10 ... % keep inner comment", ...
                "    20 100 30];"]);
            document = yamada.source.AppSourceParser.parseText(source);
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), source);
        end

        function subtreeSnapshotsRetainHistoryAndIndependentRequestedValues(testCase)
            % subtreeSnapshotsRetainHistoryAndIndependentRequestedValues Copy source occurrences without live handles.
            % Guarantee: snapshots copy every setting occurrence with its identity, without live handles.
            % Failure mode: Paste keeps only the last occurrence or aliases a live setting.
            %   Paste materializes the snapshot and later property commands edit the copy.

            source = testCase.fixture([ ...
                "app.StatusLabel = uilabel(app.UIFigure, Text=""First"");", ...
                "app.StatusLabel.Text = ""Second"";"]);
            document = yamada.source.AppSourceParser.parseText(source);
            component = document.getComponentByName("StatusLabel");
            document.setProperty(component.Id, struct("Path", "Text", "Value", {"Requested"}));
            snapshot = yamada.model.SubtreeSnapshot(document, component.Id);
            restored = snapshot.materialize();
            restored.setProperty("Text", "Other");
            testCase.verifyEqual(component.getProperty("Text").LiteralValue, "Requested");
            testCase.verifyEqual([restored.getSettings("Text").LiteralValue], ["First", "Requested"]);
            restoredSettings = restored.getSettings("Text");
            originalSettings = component.getSettings("Text");
            testCase.verifyEqual(string({restoredSettings.Id}), string({originalSettings.Id}));
        end
    end

    methods (Static, Access = private)
        function source = fixture(body)
            % fixture Build a complete initializer with explicitly owned source settings.
            arguments (Input)
                body (1, :) string
            end
            arguments (Output)
                source (1, 1) string
            end

            source = strjoin(["classdef SettingApp < handle", ...
                "    properties", "        UIFigure matlab.ui.Figure", ...
                "        StatusLabel matlab.ui.control.Label", "    end", "    methods", ...
                "        function app = SettingApp", "            createComponents(app);", "        end", ...
                "        function createComponents(app)", "            app.UIFigure = uifigure(""Visible"", ""off"");", ...
                "            " + body, "        end", "    end", "end"], sprintf("\r\n"));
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
