classdef (TestTags = {'fast', 'model', 'generation'}) SourceAnalysisTest < matlab.unittest.TestCase
    % SourceAnalysisTest Verify exact-source sharing without mutable model ownership.
    %   Cached lexical and initialization data must retain the independent
    %   compiler's results, including unsafe input and source-version changes.
    methods (Test)
        % Guarantee: a data call reads each argument alone, so a subtraction inside one is not two arguments.
        % Failure mode: double(3 -2) is read as a call with two literal arguments, so an edit rewrites a value the app never had.
        function literalDataCallReadsArgumentsAlone(testCase)
            % literalDataCallReadsArgumentsAlone Tell a subtraction inside an argument from two arguments.
            testCase.verifyFalse(yamada.source.InitializationSourceAnalyzer.isLiteralDataCall("double(3 -2)"));
            testCase.verifyTrue(yamada.source.InitializationSourceAnalyzer.isLiteralDataCall("zeros(2, [1 -2])"));
        end

        % Guarantee: incremental analysis gives the same statements, lookups, traces, and anchors as a full independent scan.
        % Failure mode: a bounded rescan misses a lexical change, such as an opened string or comment, and later edits use wrong offsets.
        function localPatchesMatchIndependentLexing(testCase)
            % localPatchesMatchIndependentLexing Rescan bounded windows while preserving all current code offsets.
            lines = "app.Field" + (1:50) + ".Value = 9;";
            source = strjoin(lines, string(sprintf("\r\n")));
            original = yamada.source.SourceAnalysis(source);
            values = strfind(source, " = 9");
            edits = [struct("Start", values(10) + 3, "End", values(10) + 3, "Text", "10000"), ...
                struct("Start", values(40) + 3, "End", values(40) + 3, "Text", "123")];
            batch = yamada.source.SourcePatchBatch(source, edits);
            [actual, local, statistics] = original.withPatches(batch);
            expected = yamada.source.SourceAnalysis(batch.AfterText);
            testCase.verifyTrue(local);
            testCase.verifyFalse(statistics.FullScan);
            testCase.verifyGreaterThan(statistics.ReusedStatements, 0);
            testCase.verifyLessThan(statistics.ScannedCharacters, strlength(batch.AfterText));
            testCase.verifyEqual(actual.Statements, expected.Statements);
            testCase.verifyEqual(actual.Layout, expected.Layout);
            testCase.verifyTrue(original.matches(source));
            testCase.verifyEqual(original.Statements, yamada.source.SourceAnalysis(source).Statements);
        end

        function insertDeleteAndLexicalBoundaryChangesMatchFullScan(testCase)
            % insertDeleteAndLexicalBoundaryChangesMatchFullScan Rebind inserted/deleted statements and reject fused guards.
            source = "a = 1;" + string(sprintf("\r\n")) + "b = 2;" + string(sprintf("\r\n")) + "c = 3;";
            original = yamada.source.SourceAnalysis(source);
            first = original.Statements(2).Span;
            batches = [yamada.source.SourcePatchBatch(source, struct("Start", first.StartOffset, ...
                "End", first.EndOffset, "Text", "")), ...
                yamada.source.SourcePatchBatch(source, struct("Start", first.StartOffset, ...
                "End", first.StartOffset - 1, "Text", "added = 12;" + string(sprintf("\r\n")))), ...
                yamada.source.SourcePatchBatch(source, struct("Start", strlength(source) + 1, ...
                "End", strlength(source), "Text", "tail = 4;"))];
            for batch = batches
                actual = original.withPatches(batch);
                expected = yamada.source.SourceAnalysis(batch.AfterText);
                testCase.verifyEqual(actual.Statements, expected.Statements);
                testCase.verifyEqual(actual.Layout, expected.Layout);
            end
            % Windows inside a method keep its blocks, around commands and an inserted method alike.
            crlf = string(sprintf("\r\n"));
            source = strjoin(["classdef C", "methods", "function f(app)", "disp a(b", "x = 1;", "end", "end", "end"], crlf);
            original = yamada.source.SourceAnalysis(source);
            assigned = strfind(source, "x = 1;");
            closing = strfind(source, "end" + crlf + "end" + crlf + "end");
            batches = [yamada.source.SourcePatchBatch(source, struct("Start", assigned, "End", assigned + 5, "Text", "disp c(d")), ...
                yamada.source.SourcePatchBatch(source, struct("Start", closing + 5, "End", closing + 4, ...
                "Text", strjoin(["function g(app)", "disp e(f", "end", ""], crlf)))];
            for batch = batches
                actual = original.withPatches(batch);
                expected = yamada.source.SourceAnalysis(batch.AfterText);
                testCase.verifyEqual(actual.Statements, expected.Statements);
                testCase.verifyEqual(actual.Layout, expected.Layout);
            end
            original = yamada.source.SourceAnalysis("abc");
            batch = yamada.source.SourcePatchBatch("abc", struct("Start", 4, "End", 3, "Text", "def"));
            [actual, local] = original.withPatches(batch);
            testCase.verifyFalse(local);
            testCase.verifyEqual(actual.Statements, yamada.source.SourceAnalysis("abcdef").Statements);
        end

        function numericStatementLookupsMatchIndependentSearch(testCase)
            % numericStatementLookupsMatchIndependentSearch Preserve start-only and complete-range ownership matching.
            document = yamada.source.AppSourceParser.parseText(analysisSource());
            for analysis = [yamada.source.SourceAnalysis(analysisSource()), document.sourceAnalysis()]
                statements = analysis.Statements;
                for statement = statements
                    span = statement.Span;
                    for matchEnd = [false true]
                        expected = find(arrayfun(@(item) item.Span.StartOffset == span.StartOffset && ...
                            (~matchEnd || item.Span.EndOffset == span.EndOffset), statements));
                        actual = analysis.statementIndices(span, matchEnd);
                        testCase.verifyEqual(actual, expected);
                        actual(:) = 0;
                        testCase.verifyEqual(analysis.statementIndices(span, matchEnd), expected);
                    end
                    shifted = omal.SourceSpan(span.StartOffset, span.EndOffset + 1);
                    testCase.verifyEmpty(analysis.statementIndices(shifted));
                    testCase.verifyEqual(analysis.statementIndices(shifted, false), ...
                        analysis.statementIndices(span, false));
                end
                testCase.verifyEmpty(analysis.statementIndices(omal.SourceSpan()));
            end
        end

        function tracesMatchIndependentCompilerAcrossOffsetInputs(testCase)
            % tracesMatchIndependentCompilerAcrossOffsetInputs Preserve trace keys and independent returned values.
            analysis = yamada.source.SourceAnalysis(analysisSource());
            statements = analysis.Statements;
            offsets = [statements(contains(string({statements.Text}), "= uifigure")).Span.StartOffset, ...
                statements(contains(string({statements.Text}), "= uilabel")).Span.StartOffset];
            testCase.verifyNumElements(offsets, 2);
            inputs = {[], offsets, offsets(1), fliplr(offsets), offsets};
            for input = inputs
                [order, diagnostics, certain, layout, returns] = ...
                    yamada.source.CallbackSourceAnalyzer.initializationStatements(statements, input{1});
                trace = analysis.initialization(input{1});
                testCase.verifyEqual(trace.Order, order);
                testCase.verifyEqual(trace.Diagnostics, diagnostics);
                testCase.verifyEqual(trace.Certain, certain);
                testCase.verifyEqual(trace.Returns, returns);
                testCase.verifyEqual(analysis.Layout, layout);
            end
            % Caller-owned output edits cannot corrupt the retained result.
            testCase.verifyNotEmpty(order);
            trace.Order(:) = 0;
            trace = analysis.initialization(offsets);
            testCase.verifyEqual(trace.Order, order);
            layout.Valid = ~layout.Valid;
            testCase.verifyNotEqual(analysis.Layout.Valid, layout.Valid);
        end

        function callbackInsertionMatchesIndependentStatementSearch(testCase)
            % callbackInsertionMatchesIndependentStatementSearch Preserve direct and uniquely owned anchors.
            source = analysisSource();
            sources = [source, replace(source, "app.Label = uilabel(app.UIFigure);", ...
                "if true" + newline + "app.Label = uilabel(app.UIFigure);" + newline + "end")];
            for current = sources
                analysis = yamada.source.SourceAnalysis(current);
                statements = analysis.Statements;
                spans = [statements.Span];
                offsets = [spans.StartOffset];
                creations = offsets(contains(string({statements.Text}), "= uifigure") | ...
                    contains(string({statements.Text}), "= uilabel"));
                inputs = {[], creations, fliplr(creations), creations(1), ...
                    [creations(1) creations(1)], [creations 0], [creations NaN], offsets, creations};
                for input = inputs
                    expected = originalCallbackInsertion(analysis, input{1});
                    testCase.verifyEqual(analysis.canInsertGenerated(input{1}), expected);
                    testCase.verifyEqual(analysis.canInsertGenerated(input{1}), expected);
                end
            end

            % A block left open after the class leaves no known structure to insert into.
            analysis = yamada.source.SourceAnalysis(source + newline + "if true");
            testCase.verifyFalse(analysis.Layout.Valid);
            testCase.verifyError(@() analysis.canInsertGenerated([]), "yamada:ClassSourceLayout:Unresolved");
        end

        % Guarantee: a local rescan whose window starts at an attached body rereads it from its outermost header without a full scan.
        % Failure mode: the window starts at "x -1" or at the inner header, so the body is read as a command or loses its mark, and only a fallback full scan hides the error.
        function attachedBodiesAreRereadFromTheirHeader(testCase)
            % attachedBodiesAreRereadFromTheirHeader Apply the patch of a class rename with a comment edit and compare it with a full scan.
            crlf = string(sprintf("\r\n"));
            source = strjoin(["classdef OldApp < handle", "    methods (Access = private)", "        function createComponents(app)", ...
                "            x = 3;", "            if(true)if(true)x -1;", "            end", "            % OldApp example", "            end", ...
                "        end", "    end", "    methods (Access = public)", "        function app = OldApp", "            createComponents(app)", ...
                "        end", "    end", "end", ""], crlf);
            [renamed, diagnostics] = yamada.source.AppClassIdentityRewriter.rewrite(source, "NewApp");
            testCase.assertEmpty(diagnostics);
            renamed = replace(renamed, "% OldApp example", "% NewApp example");
            batch = yamada.model.SourceHistoryRebaser.lineChanges(source, renamed);
            original = yamada.source.SourceAnalysis(source);

            % The comment edit lies after the inner end, so the window would start at the attached "x -1".
            comment = strfind(source, "% OldApp example");
            testCase.assertTrue(any([batch.Edits.Start] >= comment & [batch.Edits.Start] < comment + 16));
            body = find([original.Statements.Text] == "x -1");
            testCase.assertTrue(isscalar(body) && original.Statements(body).Attached && ...
                original.Statements(body + 1).Text == "end" && original.Statements(body + 1).Span.EndOffset < comment);

            [actual, local, statistics] = original.withPatches(batch);
            testCase.verifyTrue(local);
            testCase.verifyFalse(statistics.FullScan);
            expected = yamada.source.SourceAnalysis(batch.AfterText);
            testCase.verifyEqual(actual.Statements, expected.Statements);
            reread = actual.Statements(body - 2:body);
            testCase.verifyEqual([reread.Text], ["if(true)", "if(true)", "x -1"]);
            testCase.verifyEqual([reread.Attached], [false true true]);
            testCase.verifyEqual(reread(3).CommandStart, 0);
        end

        % Guarantee: shared analysis never shares mutable values, never applies to changed source, and keeps opaque values read-only.
        % Failure mode: a cache lets one candidate mutate another, survives a source change, or upgrades an opaque value to editable.
        function candidatesShareDerivedInputButNotComponentValues(testCase)
            % candidatesShareDerivedInputButNotComponentValues Keep shared analysis independent of mutable records.
            %   A property command writes its cloned candidate while sharing the published analysis.
            document = yamada.source.AppSourceParser.parseText(analysisSource());
            context = document.evaluationContext();
            analysis = document.sourceAnalysis();
            candidate = document.structuralCandidate();
            testCase.verifyEqual(candidate.sourceAnalysis(), analysis);
            candidate.getComponentByName("Label").setProperty("FontSize", 18);
            testCase.verifyEqual(document.getComponentByName("Label").getProperty("FontSize").LiteralValue, 12);
            testCase.verifyTrue(context.matches(document));
            testCase.verifyEqual(candidate.sourceAnalysis(), analysis);
        end

        function sourceChangesReplaceOnlyTheChangedDocumentAnalysis(testCase)
            % sourceChangesReplaceOnlyTheChangedDocumentAnalysis Reject a stale source while preserving the original.
            source = analysisSource();
            document = yamada.source.AppSourceParser.parseText(source);
            candidate = document.structuralCandidate();
            original = document.sourceAnalysis();
            candidate.OriginalText = source + newline + "% Changed source version";
            replacement = candidate.sourceAnalysis();
            testCase.verifyNotEqual(replacement, original);
            testCase.verifyTrue(original.matches(source));
            testCase.verifyTrue(replacement.matches(candidate.OriginalText));
            testCase.verifyEqual(document.sourceAnalysis(), original);
            [~, diagnostics] = yamada.source.RoundTripGenerator().generate(candidate);
            testCase.verifyTrue(any(string({diagnostics.Code}) == "stale-source-snapshot"));
        end

        function opaqueValuesRemainUnknownAndReadOnly(testCase)
            % opaqueValuesRemainUnknownAndReadOnly Never execute or upgrade opaque source through a shared cache.
            source = replace(analysisSource(), "app.Label.FontSize = 12;", ...
                "app.Label.FontSize = externalValue();");
            document = yamada.source.AppSourceParser.parseText(source);
            candidate = document.structuralCandidate();
            testCase.verifyEqual(document.sourceAnalysis(), candidate.sourceAnalysis());
            for current = [document, candidate]
                component = current.getComponentByName("Label");
                states = current.getEffectivePropertyStates(component.Id);
                state = states(arrayfun(@(item) item.Definition.Path == "FontSize", states)).Resolution;
                testCase.verifyFalse(state.IsKnown);
                testCase.verifyFalse(state.IsEditable);
            end
        end
    end
end

function result = originalCallbackInsertion(analysis, offsets)
% originalCallbackInsertion Retain the original exhaustive search as an independent reference.
arguments (Input)
    analysis (1, 1) yamada.source.SourceAnalysis
    offsets double
end
arguments (Output)
    result (1, 1) logical
end
layout = analysis.Layout;
statements = analysis.Statements;
result = layout.Valid && layout.MethodAnchor > 0 && ~isempty(offsets);
if ~result, return, end
for offset = reshape(offsets, 1, [])
    match = find(arrayfun(@(statement) statement.Span.StartOffset == offset, statements));
    if numel(match) ~= 1 || ~layout.Direct(match), result = false; return, end
end
end

function source = analysisSource()
% analysisSource Provide a minimal handle-based source fixture without executing application code.
arguments (Output)
    source (1, 1) string
end
source = join(["classdef AnalysisFixture < handle", ...
    "properties (Access = public)", "UIFigure matlab.ui.Figure", ...
    "Label matlab.ui.control.Label", "end", "methods (Access = private)", ...
    "function createComponents(app)", "app.UIFigure = uifigure();", ...
    "app.Label = uilabel(app.UIFigure);", "app.Label.FontSize = 12;", "end", "end", ...
    "methods (Access = public)", "function app = AnalysisFixture", ...
    "createComponents(app);", "end", "end", "end"], newline);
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
