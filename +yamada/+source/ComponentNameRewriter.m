classdef ComponentNameRewriter
    % ComponentNameRewriter Rename proven component and callback identifiers.
    %   This utility masks literals and comments before rewriting static app
    %   references and class members. Dynamic dispatch and app aliases are
    %   rejected before mutation. Only member help comments follow a rename.

    methods (Static)
        function code = codeMask(source, statements)
            % codeMask Mark where identifiers can occur in code, keeping source offsets.
            %   The mask is SOURCE with every code unit outside code blanked:
            %   comments, continuations and their trailing text, quoted text, and
            %   the arguments of commands. Line breaks are kept, as are the
            %   semicolons and commas that the scanner found to end statements.
            %   STATEMENTS are the lexical statements of SOURCE; they are split
            %   from SOURCE when omitted. The mask is an index of candidate
            %   positions; readers decide what a candidate is from the tokens of
            %   the statement that holds it.
            arguments (Input)
                source (1, 1) string
                statements yamada.omal.SourceStatement = yamada.omal.MatlabLexicalScanner.splitStatements(source)
            end
            arguments (Output)
                code char
            end

            % Start from a blank mask that keeps the line structure.
            text = char(source);
            breaks = text == newline | text == char(13);
            code = repmat(' ', 1, numel(text));
            code(breaks) = text(breaks);

            % Write back the code of each statement and the separator that ended it.
            for statement = statements
                offsets = statement.CodeOffsets;
                if isempty(offsets), continue, end
                code(offsets) = yamada.source.ComponentNameRewriter.statementMask(statement);
                if statement.Terminated
                    stop = statement.Span.EndOffset;
                    code(stop) = text(stop);
                end
            end
            code(breaks) = text(breaks);
        end

        function names = memberNames(statements)
            % memberNames Collect class property and method declarations without executing source.
            %   Every statement of a properties block directly inside classdef counts,
            %   including Constant and Dependent blocks and declarations with defaults.
            arguments (Input)
                statements yamada.omal.SourceStatement
            end
            arguments (Output)
                names string
            end

            % Read property names only inside class-level blocks whose end is known.
            names = strings(1, 0);
            [~, blocks] = yamada.source.ClassSourceLayout.analyze(statements);
            for block = blocks
                for index = block.Start + 1:block.End - 1
                    declaration = yamada.omal.PropertyDeclarationSyntax.read(statements(index).Text);
                    if declaration.Valid, names(end + 1) = declaration.Name; end %#ok<AGROW>
                end
            end
            % Reserve every function name, including local and nested functions.
            for statement = statements
                match = regexp(statement.Text, '^function(?!\w)\s*(?:(?:\[[^\]]*\]|\w+)\s*=\s*)?(\w+)', 'tokens', 'once');
                if ~isempty(match), names(end + 1) = string(match{1}); end %#ok<AGROW>
            end
        end

        function validate(source, oldName, newName, names)
            % validate Reject invalid names and class member collisions.
            %   Dynamic member access, aliases of app, and references through
            %   other objects are not reasons to refuse: rewrite updates only
            %   static app.<Name> references and leaves those spellings as written.
            arguments (Input)
                source (1, 1) string
                oldName (1, 1) string
                newName (1, 1) string
                names (1, 1) struct = struct()
            end

            if isempty(fieldnames(names)), names = yamada.source.ComponentNameRewriter.index(source); end
            if ~isvarname(newName) || iskeyword(newName)
                error("yamada:DocumentModel:InvalidComponentName", "Use a valid MATLAB identifier (at most %d characters).", namelengthmax);
            end
            if newName ~= oldName && any(names.Members == newName)
                error("yamada:DocumentModel:ComponentNameCollision", "The name '%s' is already a class member.", newName);
            end
        end

        function stem = defaultHandler(componentName, callbackName, handlerSuffix)
            % defaultHandler Return the same bounded stem used by callback generation.
            arguments (Input)
                componentName (1, 1) string
                callbackName (1, 1) string
                handlerSuffix (1, 1) string = ""
            end
            arguments (Output)
                stem (1, 1) string
            end

            if handlerSuffix == "", handlerSuffix = erase(callbackName, "Fcn"); end
            stem = string(matlab.lang.makeValidName(componentName + handlerSuffix));
            stem = extractBefore(stem, min(strlength(stem) + 1, namelengthmax - 8));
        end

        function result = canRenameHandler(found, code, methods)
            % canRenameHandler Reject local identifiers that shadow a candidate callback method.
            %   FOUND holds the occurrences of the handler name, as
            %   ComponentReference.statementOccurrences reports them for the
            %   statements SourceAnalysis.methodReferences indexes. The handler
            %   can be renamed when every reference to it that is not a member of
            %   another object is one that rewrite renames, as handlerTargets
            %   decides. CODE is the code mask of the source and METHODS the
            %   instance methods of its class layout.
            arguments (Input)
                found struct
                code char
                methods struct
            end
            arguments (Output)
                result (1, 1) logical
            end

            [~, blocking] = yamada.source.ComponentNameRewriter.handlerTargets(found, ...
                yamada.source.ComponentNameRewriter.className(code), methods);
            result = ~any(blocking);
        end

        function [rewritten, edits] = rewrite(source, mappings, names, declarations, analysis)
            % rewrite Apply simultaneous member renames and update their H1 help lines.
            %   DECLARATIONS lists the property declarations to rename as Name and
            %   Span pairs. Each Span is the recorded declaration statement, which
            %   is read with PropertyDeclarationSyntax to find the name.
            %   ANALYSIS is the SourceAnalysis of SOURCE; it is built when
            %   omitted. A component is renamed where app, not itself a member,
            %   owns it; a method where handlerTargets finds it among the
            %   statements that ANALYSIS indexes for its name.
            arguments (Input)
                source (1, 1) string
                mappings struct
                names (1, 1) struct = struct()
                declarations struct = struct("Name", {}, "Span", {})
                analysis yamada.source.SourceAnalysis = yamada.source.SourceAnalysis.empty
            end
            arguments (Output)
                rewritten (1, 1) string
                edits struct
            end

            edits = struct("Start", {}, "End", {}, "Text", {});
            rewritten = source;
            if isempty(mappings), return, end
            if isempty(analysis), analysis = yamada.source.SourceAnalysis(source); end
            statements = analysis.Statements;
            if isempty(fieldnames(names)), names = yamada.source.ComponentNameRewriter.index(source, statements); end
            text = char(source);
            code = names.Code;
            documentation = names.Documentation;
            className = yamada.source.ComponentNameRewriter.className(code);
            for mapping = mappings(:)'
                if mapping.OldName == mapping.NewName, continue, end
                token = regexptranslate('escape', char(mapping.OldName));
                if mapping.Kind == "method"
                    found = yamada.source.ComponentReference.statementOccurrences(statements, ...
                        analysis.methodReferences(mapping.OldName), mapping.OldName);
                    targets = yamada.source.ComponentNameRewriter.handlerTargets(found, className, analysis.Layout.Methods);
                else
                    found = yamada.source.ComponentReference.sourceOccurrences(source, statements, code, mapping.OldName);
                    targets = yamada.source.ComponentNameRewriter.componentTargets(found);
                end
                starts = [found(targets).Start];
                ends = [found(targets).Stop];
                if mapping.Kind ~= "method"
                    % Rename the name inside each recorded declaration statement.
                    for declaration = declarations(string({declarations.Name}) == mapping.OldName)
                        span = declaration.Span;
                        parts = yamada.omal.MatlabLexicalScanner.splitStatements( ...
                            extractBetween(source, span.StartOffset, span.EndOffset), ["classdef", "properties"]);
                        parsed = struct("Valid", false);
                        if isscalar(parts), parsed = yamada.omal.PropertyDeclarationSyntax.read(parts.Text); end
                        if ~parsed.Valid || parsed.Name ~= mapping.OldName
                            error("yamada:DocumentModel:UnsafeComponentRename", "The property declaration could not be read.");
                        end
                        first = span.StartOffset - 1 + parts.CodeOffsets(parsed.NameStart);
                        starts(end + 1) = first; %#ok<AGROW>
                        ends(end + 1) = first + numel(token) - 1; %#ok<AGROW>
                    end
                end
                for index = 1:numel(starts)
                    edits(end + 1) = struct("Start", starts(index), "End", ends(index), "Text", mapping.NewName); %#ok<AGROW>
                end
                % Update identifiers in class, method and property help, including examples.
                [helpStarts, helpEnds] = regexp(documentation, ['(?<!\w)' token '(?!\w)']);
                [helpStarts, helpEnds] = yamada.source.ComponentNameRewriter.excludeForeignMembers(documentation, helpStarts, helpEnds, className);
                for index = 1:numel(helpStarts)
                    edits(end + 1) = struct("Start", helpStarts(index), "End", helpEnds(index), "Text", mapping.NewName); %#ok<AGROW>
                end
            end
            rewritten = yamada.source.ComponentNameRewriter.applyEdits(text, edits);
        end

        function rewritten = rewriteExpression(expression, mappings)
            % rewriteExpression Apply member renames to one expression read by its own tokens.
            %   An expression is never read as a statement, so f -app.Button is a
            %   subtraction whose reference is renamed. Components and methods are
            %   chosen as rewrite chooses them in source.
            arguments (Input)
                expression (1, 1) string
                mappings struct
            end
            arguments (Output)
                rewritten (1, 1) string
            end
            edits = struct("Start", {}, "End", {}, "Text", {});
            reading = yamada.source.ComponentReference.expressionReading(expression);
            for mapping = mappings(:)'
                if mapping.OldName == mapping.NewName, continue, end
                found = yamada.source.ComponentReference.occurrences(reading, mapping.OldName);
                if isfield(mapping, "Kind") && mapping.Kind == "method"
                    targets = yamada.source.ComponentNameRewriter.handlerTargets(found, "", ...
                        struct("Name", {}, "Span", {}, "NameToken", {}));
                else
                    targets = yamada.source.ComponentNameRewriter.componentTargets(found);
                end
                for entry = found(targets)
                    edits(end + 1) = struct("Start", entry.Start, "End", entry.Stop, "Text", mapping.NewName); %#ok<AGROW>
                end
            end
            rewritten = yamada.source.ComponentNameRewriter.applyEdits(char(expression), edits);
        end
    end

    methods (Static)
        function names = index(source, statements)
            % index Capture declaration names and inert identifier masks at source loading.
            %   STATEMENTS are the lexical statements of SOURCE; they are split from
            %   SOURCE when omitted.
            arguments (Input)
                source (1, 1) string
                statements yamada.omal.SourceStatement = yamada.omal.MatlabLexicalScanner.splitStatements(source)
            end
            arguments (Output)
                names (1, 1) struct
            end
            names = struct("Code", yamada.source.ComponentNameRewriter.codeMask(source, statements), ...
                "Documentation", yamada.source.ComponentNameRewriter.documentationMask(source, statements), ...
                "Members", yamada.source.ComponentNameRewriter.memberNames(statements));
        end

        function names = projectIndex(names, batch, mappings, added, removed, analysis)
            % projectIndex Carry masks and reserved members through editor-owned patches only.
            %   ANALYSIS describes the source before BATCH; inserted lines are read
            %   as statements in the blocks open where they are inserted. A change
            %   within a line keeps a blank mask when it replaces text outside
            %   code, such as a literal or a command argument, and is otherwise
            %   masked as an expression.
            arguments (Input)
                names (1, 1) struct
                batch (1, 1) yamada.source.SourcePatchBatch
                mappings struct = struct("OldName", {}, "NewName", {})
                added string = strings(1, 0)
                removed string = strings(1, 0)
                analysis yamada.source.SourceAnalysis = yamada.source.SourceAnalysis.empty
            end
            arguments (Output)
                names (1, 1) struct
            end
            for edit = fliplr(batch.Edits)
                if contains(edit.Text, newline)
                    context = strings(1, 0);
                    if ~isempty(analysis), context = analysis.blocksAt(edit.Start); end
                    statements = yamada.omal.MatlabLexicalScanner.splitStatements(edit.Text, context);
                    code = yamada.source.ComponentNameRewriter.codeMask(edit.Text, statements);
                    help = yamada.source.ComponentNameRewriter.documentationMask(edit.Text, statements);
                elseif edit.End >= edit.Start && all(isspace(names.Code(edit.Start:edit.End)))
                    code = repmat(' ', 1, strlength(edit.Text));
                else
                    code = yamada.source.ComponentNameRewriter.expressionMask(edit.Text);
                end
                if ~contains(edit.Text, newline), help = repmat(' ', 1, strlength(edit.Text)); end
                if ~isempty(mappings) && edit.End >= edit.Start && any(~isspace(names.Documentation(edit.Start:edit.End)))
                    help = char(edit.Text);
                    code(~ismember(code, [newline char(13)])) = ' ';
                end
                names.Code = [names.Code(1:edit.Start - 1) code names.Code(edit.End + 1:end)];
                names.Documentation = [names.Documentation(1:edit.Start - 1) help names.Documentation(edit.End + 1:end)];
            end
            before = names.Members;
            for mapping = mappings, names.Members(before == mapping.OldName) = mapping.NewName; end
            names.Members = [names.Members(~ismember(names.Members, removed)) added];
        end
    end

    methods (Static, Access = {?yamada.source.InitializationSourceAnalyzer})
        function code = statementMask(statement)
            % statementMask Mask the text of one statement, blanking quoted text and command arguments.
            arguments (Input)
                statement (1, 1) yamada.omal.SourceStatement
            end
            arguments (Output)
                code char
            end
            code = yamada.source.ComponentNameRewriter.tokenMask(statement.Text, statement.tokens());
        end
    end

    methods (Static, Access = {?yamada.source.SubtreeReparentSourceEdits})
        function targets = componentTargets(found)
            % componentTargets Select the references that a component rename replaces.
            %   A component is a member owned by app where app is not itself a
            %   member, so app.Button is selected and other.app.Button is not.
            arguments (Input)
                found struct
            end
            arguments (Output)
                targets logical
            end
            targets = false(1, numel(found));
            for index = 1:numel(found)
                entry = found(index);
                targets(index) = entry.Dotted && entry.Owner == "app" && ~entry.OwnerQualified;
            end
        end

    end

    methods (Static, Access = private)
        function code = expressionMask(text)
            % expressionMask Mask expression text from its tokens, keeping offsets and line breaks.
            %   Only tokens other than quoted text are kept, so quoted text,
            %   comments, continuations with their trailing text, and white space
            %   are blank. TEXT may be taken from source and span lines.
            arguments (Input)
                text (1, 1) string
            end
            arguments (Output)
                code char
            end
            code = yamada.source.ComponentNameRewriter.tokenMask(text, ...
                yamada.omal.MatlabLexicalScanner.tokenizeText(text));
        end

        function code = tokenMask(text, tokens)
            % tokenMask Keep the code TOKENS of TEXT and blank everything else except line breaks.
            %   Quoted text and command arguments are text, not code, so they are blank.
            arguments (Input)
                text (1, 1) string
                tokens (1, 1) struct
            end
            arguments (Output)
                code char
            end
            source = char(text);
            breaks = source == newline | source == char(13);
            code = repmat(' ', 1, numel(source));
            code(breaks) = source(breaks);
            for index = find(~ismember(tokens.Kind, ["characters", "string", "unterminated", "command-argument"]))
                code(tokens.Start(index):tokens.Stop(index)) = source(tokens.Start(index):tokens.Stop(index));
            end
        end

        function [targets, blocking] = handlerTargets(found, className, methods)
            % handlerTargets Select the references that a handler rename replaces and those that forbid it.
            %   A member of another object is neither. A member of app or of the
            %   class, a function handle, a call whose first argument is exactly
            %   app, and the name in the header of an instance method in METHODS
            %   are targets. METHODS come from the class layout, which records
            %   the header's start and the token of its declared name, so an
            %   output named like the handler or a local function of that name
            %   is not a declaration of the handler. A name in any other function
            %   header is not a call either, so function ButtonPushed(app) after
            %   the class blocks the rename. Every other use, such as a local
            %   variable or a call with another first argument, blocks the
            %   rename. canRenameHandler and rewrite share this choice.
            arguments (Input)
                found struct
                className (1, 1) string
                methods struct
            end
            arguments (Output)
                targets logical
                blocking logical
            end
            targets = false(1, numel(found));
            blocking = false(1, numel(found));
            owners = "app";
            if strlength(className) > 0, owners(end + 1) = className; end
            for index = 1:numel(found)
                entry = found(index);
                if entry.Dotted && (entry.OwnerQualified || ~ismember(entry.Owner, owners)), continue, end
                % A name in a function header is declared there, never called, so only the
                % layout's record of the method header can make it a target.
                tokens = entry.Reading.Tokens;
                inHeader = tokens.Kind(1) == "identifier" && ...
                    extractBetween(entry.Reading.Text, tokens.Start(1), tokens.Stop(1)) == "function";
                directCall = false;
                if ~inHeader && entry.Call && entry.Argument(2) == entry.Argument(1)
                    first = entry.Argument(1);
                    directCall = tokens.Kind(first) == "identifier" && ...
                        extractBetween(entry.Reading.Text, tokens.Start(first), tokens.Stop(first)) == "app";
                end
                % A method's header starts the method's span, and the layout records its name token.
                header = methods(string({methods.Name}) == entry.Name);
                declaration = any(arrayfun(@(method) method.Span.StartOffset == entry.Reading.Offsets(1) && ...
                    method.NameToken == entry.Token, header));
                targets(index) = entry.Dotted || entry.Handle || declaration || directCall;
                blocking(index) = ~targets(index);
            end
        end

        function name = className(code)
            % className Return the class name declared in the code mask, or "".
            arguments (Input)
                code char
            end
            arguments (Output)
                name (1, 1) string
            end
            declaration = regexp(code, '^\s*classdef(?:\s*\([^)]*\))?\s+(\w+)', 'tokens', 'once');
            name = "";
            if ~isempty(declaration), name = string(declaration{1}); end
        end

        function text = applyEdits(text, edits)
            % applyEdits Replace edited ranges from the end so earlier offsets stay valid.
            arguments (Input)
                text char
                edits struct
            end
            arguments (Output)
                text (1, 1) string
            end
            if ~isempty(edits)
                [~, order] = sort([edits.Start], 'descend');
                for edit = edits(order)
                    text = [text(1:edit.Start - 1) char(edit.Text) text(edit.End + 1:end)];
                end
            end
            text = string(text);
        end

        function [starts, ends] = excludeForeignMembers(text, starts, ends, className)
            % excludeForeignMembers Preserve identically named members of other objects or namespaces.
            arguments (Input)
                text char
                starts double
                ends double
                className (1, 1) string
            end
            arguments (Output)
                starts double
                ends double
            end

            keep = true(size(starts));
            owner = "app";
            if strlength(className) > 0, owner = owner + "|" + regexptranslate('escape', className); end
            for index = 1:numel(starts)
                prefix = text(1:starts(index) - 1);
                if ~isempty(regexp(prefix, '\.\s*$', 'once'))
                    first = regexp(prefix, '(?<!\w)(' + owner + ')\s*\.\s*$', 'once');
                    keep(index) = ~isempty(first) && yamada.source.ComponentNameRewriter.isAppObject(char(text), first);
                end
            end
            starts = starts(keep);
            ends = ends(keep);
        end

        function result = isAppObject(code, first)
            % isAppObject Test whether an app token in help text denotes the app object rather than a member of another object.
            %   Code is judged by occurrences; help text has no tokens, so this
            %   test reads the text itself. CODE is masked text, so
            %   continuations and their comments are blank and only line breaks
            %   remain between them. FIRST indexes the token's first character.
            %   A dot before the token, across spaces, tabs, and continued lines,
            %   makes app a member, as in other. app; a dot that ends a number
            %   such as 1. does not.
            arguments (Input)
                code char
                first (1, 1) double {mustBeInteger, mustBePositive}
            end
            arguments (Output)
                result (1, 1) logical
            end

            prefix = code(1:first - 1);
            if ~isempty(regexp(prefix, '\w$', 'once'))
                result = false;
                return
            end
            result = isempty(regexp(prefix, '\.\s*$', 'once')) || ...
                ~isempty(regexp(prefix, '(?<![\w.])\d+\.\s*$', 'once'));
        end

        function documentation = documentationMask(source, statements)
            % documentationMask Identify the help that MATLAB shows for declarations.
            %   STATEMENTS are the lexical statements of SOURCE. Class and function
            %   help is the run of comment lines right after the header. Property
            %   help follows the help command: the unbroken run of lines that start
            %   with a percent sign right before the declaration, block comment
            %   markers included; or, only without such lines, the comment at the
            %   end of the physical line where the declaration starts first.
            arguments (Input)
                source (1, 1) string
                statements yamada.omal.SourceStatement = yamada.omal.MatlabLexicalScanner.splitStatements(source)
            end
            arguments (Output)
                documentation char
            end

            % Index the physical lines and those that start with a percent sign.
            text = char(source);
            documentation = repmat(' ', size(text));
            breaks = ismember(text, [newline char(13)]);
            documentation(breaks) = text(breaks);
            feeds = find(text == newline);
            starts = [1, feeds + 1];
            ends = [feeds - 1, numel(text)];
            returns = ends >= starts & ends >= 1;
            returns(returns) = text(ends(returns)) == char(13);
            ends(returns) = ends(returns) - 1;
            lineOf = zeros(1, numel(text));
            for index = 1:numel(starts), lineOf(starts(index):ends(index)) = index; end
            commented = false(1, numel(starts));
            for index = 1:numel(starts)
                commented(index) = ~isempty(regexp(text(starts(index):ends(index)), '^\s*%', 'once'));
            end
            % The last code on each line bounds where its trailing comment can start.
            lastCode = starts - 1;
            offsets = [statements.CodeOffsets];
            offsets = offsets(lineOf(offsets) > 0);
            if ~isempty(offsets)
                last = accumarray(lineOf(offsets)', offsets', [numel(starts) 1], @max)';
                lastCode = max(lastCode, last);
            end

            claimed = false(1, numel(starts));
            for statement = statements
                tokens = statement.tokens();
                if isempty(tokens.Kind), continue, end
                head = extractBetween(statement.Text, tokens.Start(1), tokens.Stop(1));
                if ismember(head, ["classdef", "function"]) && tokens.Kind(1) == "identifier" ...
                        && ~(~isempty(statement.Blocks) && statement.Blocks(end) == "properties")
                    % Class and function help follows the header, apart from block comment markers.
                    line = lineOf(statement.Span.EndOffset) + 1;
                    while line <= numel(starts) && commented(line) ...
                            && isempty(regexp(text(starts(line):ends(line)), '^\s*%[{}]\s*$', 'once'))
                        documentation(starts(line):ends(line)) = text(starts(line):ends(line));
                        line = line + 1;
                    end
                elseif ~isempty(statement.Blocks) && statement.Blocks(end) == "properties" && head ~= "end"
                    % Property help precedes the declaration without a break.
                    line = lineOf(statement.Span.StartOffset);
                    previous = line - 1;
                    while previous >= 1 && commented(previous)
                        documentation(starts(previous):ends(previous)) = text(starts(previous):ends(previous));
                        previous = previous - 1;
                    end
                    first = ~claimed(line);
                    claimed(line) = true;
                    if previous < line - 1 || ~first, continue, end
                    % Otherwise the trailing comment of the line where it starts first is its help,
                    % also after a continuation that carries the declaration to later lines.
                    comment = lastCode(line) + find(text(lastCode(line) + 1:ends(line)) == '%', 1);
                    if ~isempty(comment), documentation(comment:ends(line)) = text(comment:ends(line)); end
                end
            end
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
