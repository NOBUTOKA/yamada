classdef (TestTags = {'fast', 'parser'}) LexicalParsingTest < matlab.unittest.TestCase
    % LexicalParsingTest Verify non-evaluating source scanning and literals.
    %   This test class covers statement boundaries around quoted text, comments,
    %   continuations, and the conservative literal subset used by source parsing.

    properties (TestParameter)
        % statementCase - Sources whose statement boundaries were observed in MATLAB R2023a and R2026b.
        statementCase = LexicalParsingTest.statementCases()
    end

    methods (Test)
        % Guarantee: statements split where MATLAB R2023a and R2026b end them, with code offsets into the source, and the block structure nests each statement in the blocks the scanner records.
        % Failure mode: a comment or command form hides or merges later statements, so components after it are not read or a rename misses or invents references, or a class member is read in the wrong block.
        function scannerSplitsStatementsAsMatlab(testCase, statementCase)
            % scannerSplitsStatementsAsMatlab Compare statement texts with the observed boundaries.
            statements = yamada.omal.MatlabLexicalScanner.splitStatements(statementCase.Source, statementCase.Context);
            testCase.verifyEqual([statements.Text], statementCase.Texts);
            if ~isempty(statementCase.Commands)
                testCase.verifyEqual([statements.CommandStart] > 0, statementCase.Commands);
            end
            if ~isempty(statementCase.Blocks)
                testCase.verifyEqual(arrayfun(@(statement) strjoin(statement.Blocks, "/"), statements), statementCase.Blocks);
            end

            % The block structure places each statement inside the blocks it was read in.
            structure = yamada.omal.SourceBlocks.analyze(statements);
            for index = 1:numel(statements)
                chain = strings(1, 0);
                block = structure.Innermost(index);
                while block > 0
                    chain = [structure.Blocks(block).Kind chain]; %#ok<AGROW>
                    block = structure.Blocks(block).Parent;
                end
                testCase.verifyEqual(chain, replace(statements(index).Blocks, "function-body", "function"));
            end
            if ~isempty(statementCase.Terminated)
                testCase.verifyEqual([statements.Terminated], statementCase.Terminated);
            end
            if ~isempty(statementCase.Readings)
                readings = repmat("", size(statements));
                readings([statements.Attached]) = "attached";
                testCase.verifyEqual(readings, statementCase.Readings);
            end

            % Every code unit of a statement maps to the same source unit, except continuation spaces.
            source = char(statementCase.Source);
            for statement = statements
                text = char(statement.Text);
                testCase.verifyTrue(all(source(statement.CodeOffsets) == text | text == ' '));
                % A statement that the scanner ended with a separator ends its span with it.
                if statement.Terminated, testCase.verifyTrue(any(source(statement.Span.EndOffset) == ';,')); end
            end
        end

        % Guarantee: encoded literals parse back to equal values of the same class and shape.
        % Failure mode: an edit writes source that reparses differently, such as cell(0,2) as {}, strings as char, Inf as a name, or dates with time.
        function literalEncoderRoundTripsEmptyCells(testCase)
            % literalEncoderRoundTripsEmptyCells Preserve canonical empty cells and nested cell elements.
            original = {};
            source = yamada.omal.LiteralEncoder.encode(original);
            [parsed, isLiteral] = yamada.omal.MatlabLiteralParser.parse(source);
            testCase.verifyEqual(source, "{}");
            testCase.verifyTrue(isLiteral);
            testCase.verifyEqual(parsed, original);
            nested = {{}, "value"};
            [parsed, isLiteral] = yamada.omal.MatlabLiteralParser.parse( ...
                yamada.omal.LiteralEncoder.encode(nested));
            testCase.verifyTrue(isLiteral);
            testCase.verifyEqual(parsed, nested);
            testCase.verifyError(@() yamada.omal.LiteralEncoder.encode(cell(0, 2)), ...
                "omal:LiteralEncoder:UnsupportedValue");
        end

        % Guarantee: statement scanning respects quotes, comments, and continuations.
        % Failure mode: a semicolon in a string or a continued line splits a statement, so later spans and edits target the wrong text.
        function scannerIgnoresQuotedDelimitersAndComments(testCase)
            % scannerIgnoresQuotedDelimitersAndComments Check lexical boundaries.

            % Include semicolons and percent signs that must remain inside text.
            source = "app.Label.Text = 'a; % b'; % ignored" + newline + ...
                "app.Value = [1 2; 3 4];";
            statements = yamada.omal.MatlabLexicalScanner.splitStatements(source);

            testCase.verifyEqual(numel(statements), 2);
            testCase.verifyEqual(statements(1).Text, ...
                "app.Label.Text = 'a; % b'");
            testCase.verifyEqual(statements(2).Text, ...
                "app.Value = [1 2; 3 4]");
            testCase.verifyGreaterThan(statements(2).Span.StartOffset, ...
                statements(1).Span.EndOffset);

            % A statement ended by a CRLF line break stops before the CR.
            source = "app.Value = 1" + sprintf('\r\n') + "app.Other = 2";
            statements = yamada.omal.MatlabLexicalScanner.splitStatements(source);
            testCase.verifyEqual(numel(statements), 2);
            testCase.verifyEqual(statements(1).Span.EndOffset, strlength("app.Value = 1"));

            % A top-level comma separates statements, also in command syntax, and stays in the span;
            % commas inside brackets, parentheses, or text do not.
            source = "app.Value = [1, 2], app.Text = 'a, b', axis equal, max(1, 2)";
            statements = yamada.omal.MatlabLexicalScanner.splitStatements(source);
            testCase.verifyEqual([statements.Text], ...
                ["app.Value = [1, 2]", "app.Text = 'a, b'", "axis equal", "max(1, 2)"]);
            testCase.verifyEqual(statements(1).Span.EndOffset, strlength("app.Value = [1, 2],"));

            % A quote after a transpose is another transpose, so it neither opens text nor swallows
            % the following statements.
            source = "x=a''; y=4;" + newline + "z=a.''; w=a''';" + newline + "v=5";
            statements = yamada.omal.MatlabLexicalScanner.splitStatements(source);
            testCase.verifyEqual([statements.Text], ["x=a''", "y=4", "z=a.''", "w=a'''", "v=5"]);
        end

        function scannerKeepsBalancedContinuationAsOneStatement(testCase)
            % scannerKeepsBalancedContinuationAsOneStatement Check continuation.

            % Keep a callback expression intact without attempting to interpret it.
            source = "app.Button.ButtonPushedFcn = ..." + ...
                newline + "    @app.Callback;";
            statements = yamada.omal.MatlabLexicalScanner.splitStatements(source);

            testCase.verifyEqual(numel(statements), 1);
            testCase.verifySubstring(statements.Text, "@app.Callback");
            testCase.verifyFalse(contains(statements.Text, "..."));

            % Text after an ellipsis is ignored as MATLAB does, and the code before it continues.
            source = "app.Value = 1 + ... first term" + newline + "    2;";
            statements = yamada.omal.MatlabLexicalScanner.splitStatements(source);
            testCase.verifyEqual(numel(statements), 1);
            testCase.verifyEqual(statements.Text, "app.Value = 1 +      2");
        end

        % Guarantee: each argument of a statement in command syntax is one token, split where MATLAB splits the arguments it passes.
        % Failure mode: a reader takes a word inside a command argument for code, so a rename or an effect check acts on text that MATLAB passes as characters.
        function commandArgumentsAreSplitAsMatlab(testCase)
            % commandArgumentsAreSplitAsMatlab Compare argument tokens with the arguments MATLAB passes.
            n = newline;
            cases = {"show [1 2]", "[1 2]"; "show x(a b) c", ["x(a b)", "c"]; ...
                "show a'b c'd", "a'b c'd"; "show 'a b'c", "'a b'c"; "show ""a b""", ["""a", "b"""]; ...
                "show a) b", "a) b"; "show a ..." + n + " b", ["a", "b"]; ...
                "show [a ..." + n + " b] c", ["[a ", "b] c"]; ...
                "show a( b) c) d", ["a( b)", "c) d"]; "show a(' b) c", ["a(' b)", "c"]; ...
                "show a(b ... x" + n + " c) d", ["a(b ", "c) d"]; "show a" + char(9) + "( b", ["a", "( b"]};
            for index = 1:size(cases, 1)
                statement = yamada.omal.MatlabLexicalScanner.splitStatements(cases{index, 1});
                testCase.assertNumElements(statement, 1);
                tokens = statement.tokens();
                testCase.verifyEqual(tokens.Kind, ["identifier" repmat("command-argument", 1, numel(cases{index, 2}))]);
                passed = arrayfun(@(k) extractBetween(statement.Text, tokens.Start(k), tokens.Stop(k)), 2:numel(tokens.Kind));
                testCase.verifyEqual(passed, cases{index, 2}, cases{index, 1});
            end
        end

        % Guarantee: statement tokens keep quoted text whole, tell transposes from text, and pair brackets.
        % Failure mode: a declaration, attribute, or literal reader splits inside quoted text, opens text at a transpose, or reads past an unmatched bracket.
        function tokenizerSeparatesQuotedTextTransposesAndBrackets(testCase)
            % tokenizerSeparatesQuotedTextTransposesAndBrackets Check representative and edge tokens.
            scanner = @yamada.omal.MatlabLexicalScanner.tokenizeText;

            % Doubled quotes stay inside their text, and brackets inside text never pair.
            tokens = scanner("f('it''s', ""say """"hi"""""", {x(1), [2; 3]}, '(')");
            testCase.verifyEqual(nnz(tokens.Kind == "characters"), 2);
            testCase.verifyEqual(nnz(tokens.Kind == "string"), 1);
            testCase.verifyEqual(tokens.Stop(3) - tokens.Start(3) + 1, strlength("'it''s'"));
            testCase.verifyEqual(tokens.Partner(2), numel(tokens.Kind));
            % Every bracket outside text pairs with its own kind, symmetrically.
            openers = ["(", "[", "{"];
            closers = [")", "]", "}"];
            brackets = find(ismember(tokens.Kind, [openers closers]));
            testCase.verifyNumElements(brackets, 8);
            testCase.assertTrue(all(tokens.Partner(brackets) > 0));
            testCase.verifyEqual(tokens.Partner(tokens.Partner(brackets)), brackets);
            opened = brackets(ismember(tokens.Kind(brackets), openers));
            [~, kind] = ismember(tokens.Kind(opened), openers);
            testCase.verifyEqual(tokens.Kind(tokens.Partner(opened)), closers(kind));

            % A quote after white space opens text; one touching an expression end is a transpose.
            tokens = scanner("['a' '('] + a''' + b.'");
            testCase.verifyEqual(nnz(tokens.Kind == "characters"), 2);
            testCase.verifyEqual(nnz(tokens.Kind == "transpose"), 4);
            testCase.verifyEqual(tokens.Partner(1), find(tokens.Kind == "]"));

            % A transpose may follow a number; a continuation is white space and a newline is a token.
            tokens = scanner("[1.'" + newline + "4 ... it's" + newline + " -5]");
            testCase.verifyEqual(nnz(tokens.Kind == "transpose"), 1);
            testCase.verifyEqual(nnz(tokens.Kind == "newline"), 1);
            testCase.verifyEqual(tokens.Partner(1), numel(tokens.Kind));

            % Comments in an expression taken from source are white space, and a newline stays a row break.
            tokens = scanner("[x % fake(1)" + newline + "2 %{ line" + newline + "%{" + newline + "fake(2)" + newline + "%}" + newline + "3]");
            testCase.verifyEqual(tokens.Kind, ["[", "identifier", "newline", "number", "newline", "number", "]"]);

            % Unterminated text and mismatched brackets leave brackets unpaired.
            tokens = scanner("(a, 'b)");
            testCase.verifyEqual(tokens.Kind, ["(", "identifier", ",", "unterminated"]);
            testCase.verifyEqual(tokens.Partner(1), 0);
            testCase.verifyEqual(scanner("(]").Partner, [0 0]);
            testCase.verifyEqual(scanner("{f(x])}").Partner, zeros(1, 7));
            testCase.verifyFalse(yamada.omal.PropertyDeclarationSyntax.read("Button {mustBeNonempty(Button])}").Valid);
        end

        % Guarantee: only allowlisted literal forms are parsed as values; everything else stays opaque.
        % Failure mode: the parser evaluates or accepts a function call, breaking the no-arbitrary-code invariant, or rejects a documented literal.
        function literalParserAcceptsSafeValuesWithoutEvaluation(testCase)
            % literalParserAcceptsSafeValuesWithoutEvaluation Check safe literals.

            % Parse representative values that the source generator can round-trip.
            [matrix, isMatrix] = yamada.omal.MatlabLiteralParser.parse("[1 2; 3 4]");
            [items, isItems] = yamada.omal.MatlabLiteralParser.parse( ...
                "{'Add', 'Subtract'}");
            [stringItems, isStringItems] = yamada.omal.MatlabLiteralParser.parse( ...
                '["Add", "Subtract"]');
            [stringLines, isStringLines] = yamada.omal.MatlabLiteralParser.parse( ...
                '["First"; "Second"]');
            [logicalValues, isLogicalValues] = yamada.omal.MatlabLiteralParser.parse( ...
                "[true false true]");
            [text, isText] = yamada.omal.MatlabLiteralParser.parse("'It''s ready'");
            [emptyCharacters, isEmptyCharacters] = yamada.omal.MatlabLiteralParser.parse("''");
            [emptyArray, isEmptyArray] = yamada.omal.MatlabLiteralParser.parse("[]");
            [characters, isCharacters] = yamada.omal.MatlabLiteralParser.parse("['ab'; 'cd']");
            [infiniteValues, isInfiniteValues] = yamada.omal.MatlabLiteralParser.parse("[-Inf Inf]");
            [notANumber, isNotANumber] = yamada.omal.MatlabLiteralParser.parse("NaN");
            [lowerInfinity, isLowerInfinity] = yamada.omal.MatlabLiteralParser.parse("inf");

            testCase.verifyTrue(isMatrix);
            testCase.verifyEqual(matrix, [1 2; 3 4]);
            testCase.verifyTrue(isItems);
            testCase.verifyEqual(items, {'Add', 'Subtract'});
            testCase.verifyTrue(isStringItems);
            testCase.verifyEqual(stringItems, ["Add", "Subtract"]);
            testCase.verifyTrue(isStringLines);
            testCase.verifyEqual(stringLines, ["First"; "Second"]);
            testCase.verifyTrue(isLogicalValues);
            testCase.verifyEqual(logicalValues, [true false true]);
            testCase.verifyTrue(isText);
            testCase.verifyEqual(text, 'It''s ready');
            testCase.verifyTrue(isEmptyCharacters);
            testCase.verifyEqual(emptyCharacters, '');
            testCase.verifyTrue(isEmptyArray);
            testCase.verifyEmpty(emptyArray);
            testCase.verifyTrue(isCharacters);
            testCase.verifyEqual(characters, ['ab'; 'cd']);
            testCase.verifyTrue(isInfiniteValues);
            testCase.verifyEqual(infiniteValues, [-Inf Inf]);
            testCase.verifyTrue(isNotANumber);
            testCase.verifyClass(notANumber, "double");
            testCase.verifyTrue(isnan(notANumber));
            testCase.verifyTrue(isLowerInfinity);
            testCase.verifyEqual(lowerInfinity, Inf);
        end

        % Guarantee: a bracket of constants is split into the elements MATLAB builds, and a bracket holding any operation stays source text.
        % Failure mode: [1-2] is read as [1 -2], ['a' 'b'] as a quoted fragment, [1,2,] as an expression, [datetime.empty(1,1)] aborts loading, or double(3 -2) as a call with two literal arguments, so an edit rewrites a value the app never had.
        function literalParserSplitsOnlyConstantElements(testCase)
            % literalParserSplitsOnlyConstantElements Check element splitting against MATLAB's values.
            parse = @yamada.omal.MatlabLiteralParser.parse;

            % A sign starts an element only when it touches its number after a separator or white space.
            read = {"[1 -2]", [1 -2]; "[1 +2]", [1 2]; "[1e-2 -3]", [1e-2 -3]; ...
                "[1 ..." + newline + " -2]", [1 -2]; "['a' 'b']", 'ab'; "{'a' 'b'}", {'a', 'b'}; ...
                "{1 -2}", {1, -2}; "[datetime(2025,1,2), NaT]", [datetime(2025, 1, 2), NaT]; ...
                "{matlab.lang.OnOffSwitchState.off}", {matlab.lang.OnOffSwitchState.off}; ...
                "[1,2,]", [1 2]; "[1,2," + newline + "3,4,]", [1 2; 3 4]; "{1,}", {1}};
            for row = 1:size(read, 1)
                [value, isLiteral] = parse(read{row, 1});
                testCase.verifyTrue(isLiteral, read{row, 1});
                testCase.verifyTrue(isequaln(value, read{row, 2}), read{row, 1});
                testCase.verifyClass(value, class(read{row, 2}));
            end

            % Operations, transposes, unsupported numbers, and mixed classes stay source text.
            % An empty datetime without a zero dimension, or with a size MATLAB cannot use, stays source text.
            for source = ["[1 - 2]", "[1-2]", "[2 *3]", "[a'' b]", "[1' 2]", "[- 2]", "[65 'a']", "[1i 2]", ...
                    "[1,,2]", "[,1]", "datetime.empty(1,1)", "[datetime.empty(1,1)]", ...
                    "datetime.empty(0, " + string(repmat('9', 1, 400)) + ")"]
                [~, isLiteral] = parse(source);
                testCase.verifyFalse(isLiteral, source);
            end

            % A data call reads each argument alone, so a subtraction inside one is not two arguments.
            testCase.verifyFalse(yamada.source.InitializationSourceAnalyzer.isLiteralDataCall("double(3 -2)"));
            testCase.verifyTrue(yamada.source.InitializationSourceAnalyzer.isLiteralDataCall("zeros(2, [1 -2])"));
        end

        function literalParserRejectsExpressions(testCase)
            % literalParserRejectsExpressions Keep executable expressions opaque.

            % Confirm parsing never evaluates an expression to discover its value.
            [value, isLiteral] = yamada.omal.MatlabLiteralParser.parse( ...
                "loadItems(app)");

            testCase.verifyFalse(isLiteral);
            testCase.verifyEmpty(value);
        end

        function literalEncoderRoundTripsStringArrays(testCase)
            % literalEncoderRoundTripsStringArrays Preserve typed string vectors used by ItemsData.
            % Guarantee and failure mode: shared with literalEncoderRoundTripsEmptyCells.

            original = ["Low", "High"];
            source = yamada.omal.LiteralEncoder.encode(original);
            [parsed, isLiteral] = yamada.omal.MatlabLiteralParser.parse(source);
            testCase.verifyEqual(source, "[""Low"" ""High""]");
            testCase.verifyTrue(isLiteral);
            testCase.verifyEqual(parsed, original);
        end

        function literalParserRoundTripsInfiniteNumericValues(testCase)
            % literalParserRoundTripsInfiniteNumericValues Preserve documented unbounded UI limits.

            original = [-Inf Inf];
            source = yamada.omal.LiteralEncoder.encode(original);
            [parsed, isLiteral] = yamada.omal.MatlabLiteralParser.parse(source);
            testCase.verifyEqual(source, "[-Inf Inf]");
            testCase.verifyTrue(isLiteral);
            testCase.verifyEqual(parsed, original);
        end

        function literalParserRoundTripsAllowlistedDateOnlyValues(testCase)
            % literalParserRoundTripsAllowlistedDateOnlyValues Preserve generated calendar dates without eval.

            original = [datetime(2024, 2, 29) datetime(2024, 3, 1)];
            source = yamada.omal.LiteralEncoder.encode(original);
            [parsed, isLiteral] = yamada.omal.MatlabLiteralParser.parse(source);
            emptySource = yamada.omal.LiteralEncoder.encode(datetime.empty(0, 1));
            [emptyDates, isEmptyLiteral] = yamada.omal.MatlabLiteralParser.parse(emptySource);
            [missingDate, isMissingLiteral] = yamada.omal.MatlabLiteralParser.parse("NaT");
            [invalidDate, isInvalidLiteral] = yamada.omal.MatlabLiteralParser.parse( ...
                "datetime(2024, 2, 30)");

            testCase.verifyEqual(source, "[datetime(2024, 2, 29) datetime(2024, 3, 1)]");
            testCase.verifyTrue(isLiteral);
            testCase.verifyEqual(parsed, original);
            testCase.verifyEqual(emptySource, "datetime.empty(0, 1)");
            testCase.verifyTrue(isEmptyLiteral);
            testCase.verifySize(emptyDates, [0 1]);
            testCase.verifyTrue(isMissingLiteral);
            testCase.verifyTrue(isnat(missingDate));
            testCase.verifyFalse(isInvalidLiteral);
            testCase.verifyEmpty(invalidDate);
        end
    end

    methods (Static, Access = private)
        function cases = statementCases()
            % statementCases Build sources with the statement texts MATLAB R2023a and R2026b read from them.
            arguments (Output)
                cases (1, 1) struct
            end
            n = newline;
            crlf = string(sprintf('\r\n'));
            cases = struct();

            % Block comments open and close only on lines of their own, nest, and hide whole lines.
            cases.ownLineBlockComment = statementCase("q a" + n + "%{" + n + "q inside" + n + "%}" + n + "q after", ...
                ["q a", "q after"]);
            cases.midLineBlockOpenIsLineComment = statementCase("disp(1); %{" + n + "q next", ["disp(1)", "q next"]);
            cases.nestedBlockComment = statementCase("%{" + n + "%{" + n + "q x" + n + "%}" + n + "q still" + n + "%}" + n + "q after", ...
                "q after");
            cases.closeWithTextStaysInComment = statementCase("%{" + n + "%} still" + n + "q x" + n + "%}" + n + "q after", "q after");
            cases.indentedDelimiters = statementCase("  %{  " + n + "q x" + n + sprintf('\t%%}\t') + n + "q after", "q after");
            cases.crlfBlockComment = statementCase("%{" + crlf + "q x" + crlf + "%}" + crlf + "q after", "q after");
            cases.blockCommentInsideBrackets = statementCase("x = [1" + n + "%{" + n + "2" + n + "%}" + n + "3];", "x = [1" + n + "3]");
            cases.continuationAcrossBlockComment = statementCase("y = 1 + ..." + n + "%{" + n + "q x" + n + "%}" + n + "2", "y = 1 +  2");

            % Command arguments do not open brackets or double-quoted text across lines.
            cases.commandOpenParenthesis = statementCase("disp a(b" + n + "q x", ["disp a(b", "q x"], [true true]);
            cases.commandDoubleQuote = statementCase("disp a""b" + n + "q x", ["disp a""b", "q x"], [true true]);
            cases.commandClosingBrackets = statementCase("disp ]" + n + "disp }" + n + "q .5", ["disp ]", "disp }", "q .5"], [true true true]);

            % White space after the first word and after an operator selects the syntax.
            spacing = ["q -1", "q - 1", "q +", "q + % c", "q ++ 1", "q ./1", "q ~ 1", "q (1)", "q =1", "q == 1", "q ==1", "q ? double"];
            cases.operatorSpacing = statementCase(join(spacing, n), replace(spacing, " % c", ""), ...
                [true false true true true true true false false false true true]);
            cases.continuedBinaryOperator = statementCase("q + ..." + n + "1", "q +  1", false);
            cases.keywordIsNotCommand = statementCase("global a b", "global a b", false);

            % Before .name or {, an equals sign later on the line outside quotes and brackets selects function syntax.
            lookahead = ["q .foo = 6", "q {1} = 2", "q .foo ==1", "q {1}==1", "q . ('foo') = 6", "x {1''} == 8", ...
                "q .foo < 1", "q .foo(1 == 2)", "q .foo 'a = 6'", "q .foo ""a = 6""", "q a = 6", "q .('foo') = 6", "q {1'} == 8"];
            cases.dotAndBraceLookahead = statementCase(join(lookahead, n), lookahead, [false(1, 6) true(1, 7)]);

            % Single quotes open text in command arguments only outside brackets.
            cases.quotedSeparators = statementCase("q a.';b'" + n + "q 'a;b'" + n + "q 'a''b'" + n + "q ['a' b] x" + n + "q .'a;b'" + n + "q @(x) x", ...
                ["q a.';b'", "q 'a;b'", "q 'a''b'", "q ['a' b] x", "q .'a;b'", "q @(x) x"], true(1, 6));
            cases.quotedPercentInBrackets = statementCase("q ['a%b']", "q ['a", true);
            cases.quoteAfterNegativeDepth = statementCase("q a)'b; q 'c'", ["q a)'b", "q 'c'"], [true true]);
            cases.quoteAfterClosedBracket = statementCase("q [a]'b;c', disp(456)", ["q [a]'b;c'", "disp(456)"], [true false]);
            cases.continuationResetsDepth = statementCase("q a[..." + n + "'b;c', disp(456)" + n + "q a)..." + n + "'b;c', disp(456)", ...
                ["q a[ 'b;c'", "disp(456)", "q a) 'b;c'", "disp(456)"], [true false true false]);

            % A semicolon ends a command at any depth and a comma only at depth zero.
            cases.commandSeparators = statementCase("q a(x; disp(456)" + n + "q a(1,2) b, disp(456)" + n + "q a(x], disp(456)" + n + "q a)q, disp(456)", ...
                ["q a(x", "disp(456)", "q a(1,2) b", "disp(456)", "q a(x]", "disp(456)", "q a)q, disp(456)"], [true false true false true false true]);
            cases.continuedSeparator = statementCase("q hello ..." + n + "; disp(456);" + n + "x = 1 % a;", ["q hello", "disp(456)", "x = 1"], ...
                [true false false], strings(1, 0), strings(1, 0), [true true false]);
            cases.commandContinuationAndComment = statementCase("q a..." + n + "b" + n + "q a %{ x" + n + "q b", ["q a b", "q a", "q b"], [true true true]);

            % A control statement ends before a body that follows on its line without a separator.
            bodies = ["if true q a(b", "if 1 -1 q a(b", "for k = 1:2 q a(b", "for (k = 1) q a(b", "while k<1 q a(b", "if s.t q a(b"];
            for index = 1:numel(bodies)
                header = extractBefore(bodies(index), " q a(b");
                cases.("sameLineBody" + index) = statementCase(bodies(index) + n + "end", [header, "q a(b", "end"], [false true false]);
            end
            cases.elseAndTryBodies = statementCase("if false" + n + "elseif true q a(b" + n + "else q c" + n + "end" + n + ...
                "try q a(b" + n + "catch q c(d" + n + "end" + n + "switch 1" + n + "otherwise q a(b" + n + "end", ...
                ["if false", "elseif true", "q a(b", "else", "q c", "end", "try", "q a(b", "catch", "q c(d", "end", ...
                "switch 1", "otherwise", "q a(b", "end"]);
            cases.catchNames = statementCase("try" + n + "catch ME" + n + "end" + n + "try" + n + "catch ME, q a(b" + n + "end" + n + ...
                "try" + n + "catch ME q a(b" + n + "end", ...
                ["try", "catch ME", "end", "try", "catch ME", "q a(b", "end", "try", "catch", "ME q a(b", "end"]);
            cases.catchBodies = statementCase("try, error('x'), catch q(1), end" + n + "try, catch q (1), end" + n + "try, catch q=1, end", ...
                ["try", "error('x')", "catch", "q(1)", "end", "try", "catch", "q (1)", "end", "try", "catch", "q=1", "end"]);
            cases.catchContinuations = statementCase("try, catch ME ..." + n + ", q(1), end" + n + "try, catch ME ..." + n + "= 32, end" + n + ...
                "try, catch q ..." + n + "(31), end", ...
                ["try", "catch ME", "q(1)", "end", "try", "catch", "ME  = 32", "end", "try", "catch", "q  (31)", "end"]);

            % After an operand and white space, the next token continues a condition or starts the body.
            continuing = ["if x (1) q a(b", "if 1 -1 q a(b", "if x {1} a=1", "if x .ok, a=1", "if x . ok a=1", "if x .' a=1", "if 1 :3 a=1", ...
                "for k = 1 :1 a=1", "if x ==1 a=1", "if x ~= 1 a=1"];
            headers = ["if x (1)", "if 1 -1", "if x {1}", "if x .ok", "if x . ok", "if x .'", "if 1 :3", "for k = 1 :1", "if x ==1", "if x ~= 1"];
            bodies = ["q a(b", "q a(b", "a=1", "a=1", "a=1", "a=1", "a=1", "a=1", "a=1", "a=1"];
            starting = ["if true [a,b] = deal(1,2)", "if true ~isempty([])", "if (true) @sin", "if 1 @sin", "if 'a' @sin", "if true .5", ...
                "if true 'hello'", "if x ""hello""", "if x !echo y", "if x' a=1"];
            headers = [headers, "if true", "if true", "if (true)", "if 1", "if 'a'", "if true", "if true", "if x", "if x", "if x'"];
            bodies = [bodies, "[a,b] = deal(1,2)", "~isempty([])", "@sin", "@sin", "@sin", ".5", "'hello'", """hello""", "!echo y", "a=1"];
            texts = strings(1, 0);
            for index = 1:numel(headers), texts = [texts, headers(index), bodies(index), "end"]; end %#ok<AGROW>
            cases.conditionBoundaries = statementCase(join([continuing, starting] + n + "end", n), texts);
            cases.superclassCallCondition = statementCase("if f@SuperProbe(obj), v=7; end", ["if f@SuperProbe(obj)", "v=7", "end"]);

            % A switch value ends before case or otherwise; a case value ends at its separator; spmd takes one argument list.
            cases.switchCaseAndSpmd = statementCase("switch 1 case 1, a=1; end" + n + "switch 1 otherwise a=1; end" + n + ...
                "switch 1; case 1 a=1; end" + n + "spmd (1) a=1; end" + n + "spmd(1) a=1; end" + n + "spmd a=1; end", ...
                ["switch 1", "case 1", "a=1", "end", "switch 1", "otherwise", "a=1", "end", "switch 1", "case 1 a=1", "end", ...
                "spmd (1)", "a=1", "end", "spmd(1)", "a=1", "end", "spmd", "a=1", "end"]);

            % A comment inside the square brackets of a header is white space, so the body after them still starts a statement.
            cases.headerBracketComment = statementCase("if all([a % note" + n + "b]) disp(11)" + n + "switch [a % note" + n + "] case 1, end" + n + "while [a % note" + n + "] disp(14), end", ...
                ["if all([a " + n + "b])", "disp(11)", "switch [a " + n + "]", "case 1", "end", "while [a " + n + "]", "disp(14)", "end"]);

            % A keyword that starts a statement is not an operand, so a quote right after it opens text; end inside an index is one.
            cases.quoteAfterKeyword = statementCase("if'(' disp a(b" + n + "end" + n + "marker = 456;" + n + "a = 1; if a(end'), marker = 7; end", ...
                ["if'('", "disp a(b", "end", "marker = 456", "a = 1", "if a(end')", "marker = 7", "end"], [false true false(1, 6)]);

            % A body may start without white space; it is then attached and reads no command syntax, but keywords as usual.
            cases.attachedBodies = statementCase(join(["if(true)app.Button = 2;", "end", "if x(1)y=4; end", "if c{1}y=4; end", ...
                "if 1.2.3, end", "if(true)x -1; end", "if(true)global z; y=4; end", "if(true)if(true)x -1; end; end"], n), ...
                ["if(true)", "app.Button = 2", "end", "if x(1)", "y=4", "end", "if c{1}", "y=4", "end", "if 1.2", ".3", "end", ...
                "if(true)", "x -1", "end", "if(true)", "global z", "y=4", "end", "if(true)", "if(true)", "x -1", "end", "end"], ...
                false(1, 24), strings(1, 0), strings(1, 0), false(1, 0), ...
                ["", "attached", "", "", "attached", "", "", "attached", "", "", "attached", "", "", "attached", "", ...
                "", "attached", "", "", "", "attached", "attached", "", ""]);

            % An index into a name, a dynamic field, or an index continues the condition; after a group, only operators and transposes do.
            cases.indexAndGroupOperands = statementCase("if s.(f)(2), m = 7; end" + n + "if c{1}(2), m = 7; end" + n + "if c{1} (2), m = 7; end" + n + "if (x) .' disp a(b" + n + "end", ...
                ["if s.(f)(2)", "m = 7", "end", "if c{1}(2)", "m = 7", "end", "if c{1} (2)", "m = 7", "end", "if (x) .'", "disp a(b", "end"], [false(1, 10) true false]);

            % Declarations never use command syntax, so the blocks open where reading starts matter.
            cases.declarationContext = statementCase("Value double = [1" + n + "2]", "Value double = [1" + n + "2]", false, ["classdef", "properties"]);
            cases.executableContext = statementCase("Value double = [1" + n + "2]", ["Value double = [1", "2]"], [true false]);

            % Blocks open by keyword and context; arguments blocks open only before other statements.
            cases.classBlocks = statementCase(join(["classdef C", "properties", "A", "end", "methods", "function f(app)", ...
                "arguments", "app", "end", "arguments (Output)", "end", "disp a(b", "properties x", "arguments", "end", "end", "end"], n), ...
                ["classdef C", "properties", "A", "end", "methods", "function f(app)", "arguments", "app", "end", ...
                "arguments (Output)", "end", "disp a(b", "properties x", "arguments", "end", "end", "end"], ...
                [false(1, 11) true true false false false false], strings(1, 0), ...
                ["", "classdef", "classdef/properties", "classdef/properties", "classdef", "classdef/methods", ...
                "classdef/methods/function", "classdef/methods/function/arguments", "classdef/methods/function/arguments", ...
                "classdef/methods/function", "classdef/methods/function/arguments", "classdef/methods/function", ...
                "classdef/methods/function-body", "classdef/methods/function-body", "classdef/methods/function-body", ...
                "classdef/methods", "classdef"]);
        end
    end
end

function value = statementCase(source, texts, commands, context, blocks, terminated, readings)
% statementCase Pair a source with the statements expected from it.
%   COMMANDS tells which statements use command syntax, CONTEXT gives the
%   blocks open where reading starts, and BLOCKS joins the blocks each
%   statement records with "/". TERMINATED tells which statements end with
%   a separator. READINGS is "attached" for a control body that starts
%   directly after its header, and "" otherwise. An empty COMMANDS, BLOCKS, TERMINATED, or
%   READINGS is not checked.
arguments (Input)
    source (1, 1) string
    texts (1, :) string
    commands (1, :) logical = false(1, 0)
    context (1, :) string = strings(1, 0)
    blocks (1, :) string = strings(1, 0)
    terminated (1, :) logical = false(1, 0)
    readings (1, :) string = strings(1, 0)
end
arguments (Output)
    value (1, 1) struct
end
value = struct("Source", source, "Texts", texts, "Commands", commands, "Context", context, "Blocks", blocks, "Terminated", terminated, "Readings", readings);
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
