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
                statements yamada.source.SourceStatement = yamada.source.MatlabLexicalScanner.splitStatements(source)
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
                stop = statement.Span.EndOffset;
                if stop > offsets(end) && stop <= numel(text) && any(text(stop) == ';,') && ...
                        all(isspace(text(offsets(end) + 1:stop - 1)))
                    code(stop) = text(stop);
                end
            end
            code(breaks) = text(breaks);
        end

        function code = statementMask(statement)
            % statementMask Mask the text of one statement, blanking quoted text and command arguments.
            arguments (Input)
                statement (1, 1) yamada.source.SourceStatement
            end
            arguments (Output)
                code char
            end
            code = yamada.source.ComponentNameRewriter.expressionMask(statement.Text);
            if statement.CommandStart > 0
                range = statement.CommandStart:numel(code);
                code(range(code(range) ~= newline)) = ' ';
            end
        end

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
            source = char(text);
            breaks = source == newline | source == char(13);
            code = repmat(' ', 1, numel(source));
            code(breaks) = source(breaks);
            tokens = yamada.source.MatlabLexicalScanner.tokenize(text);
            for index = find(~ismember(tokens.Kind, ["characters", "string", "unterminated"]))
                code(tokens.Start(index):tokens.Stop(index)) = source(tokens.Start(index):tokens.Stop(index));
            end
        end

        function names = memberNames(statements)
            % memberNames Collect class property and method declarations without executing source.
            %   Every statement of a properties block directly inside classdef counts,
            %   including Constant and Dependent blocks and declarations with defaults.
            arguments (Input)
                statements yamada.source.SourceStatement
            end
            arguments (Output)
                names string
            end

            % Read property names only inside class-level blocks whose end is known.
            names = strings(1, 0);
            [~, blocks] = yamada.source.ClassSourceLayout.analyze(statements);
            for block = blocks
                for index = block.Start + 1:block.End - 1
                    declaration = yamada.source.PropertyDeclarationSyntax.read(statements(index).Text);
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

        function result = canRenameHandler(source, handler, code)
            % canRenameHandler Reject local identifiers that shadow a candidate callback method.
            arguments (Input)
                source (1, 1) string
                handler (1, 1) string
                code char = ''
            end
            arguments (Output)
                result (1, 1) logical
            end

            if isempty(code), code = yamada.source.ComponentNameRewriter.codeMask(source); end
            declaration = regexp(code, '^\s*classdef(?:\s*\([^)]*\))?\s+(\w+)', 'tokens', 'once');
            className = "";
            if ~isempty(declaration), className = string(declaration{1}); end
            [starts, ends] = regexp(code, '(?<!\w)' + regexptranslate('escape', handler) + '(?!\w)');
            [starts, ends] = yamada.source.ComponentNameRewriter.excludeForeignMembers(code, starts, ends, className);
            result = true;
            for index = 1:numel(starts)
                prefix = code(1:starts(index) - 1);
                suffix = code(ends(index) + 1:end);
                declarationName = ~isempty(regexp(prefix, ...
                    '(?m)^[ \t]*function\s+(?:(?:\[[^\]]*\]|\w+)\s*=\s*)?$', 'once'));
                handleName = ~isempty(regexp(prefix, '@\s*$', 'once'));
                qualifiedName = ~isempty(regexp(prefix, '\.\s*$', 'once'));
                directCall = ~isempty(regexp(suffix, '^\s*\(\s*app(?!\w)', 'once'));
                if ~(declarationName || handleName || qualifiedName || directCall)
                    result = false;
                    return
                end
            end
        end

        function [rewritten, edits] = rewrite(source, mappings, names, declarations)
            % rewrite Apply simultaneous member renames and update their H1 help lines.
            %   DECLARATIONS lists the property declarations to rename as Name and
            %   Span pairs. Each Span is the recorded declaration statement, which
            %   is read with PropertyDeclarationSyntax to find the name.
            arguments (Input)
                source (1, 1) string
                mappings struct
                names (1, 1) struct = struct()
                declarations struct = struct("Name", {}, "Span", {})
            end
            arguments (Output)
                rewritten (1, 1) string
                edits struct
            end

            edits = struct("Start", {}, "End", {}, "Text", {});
            rewritten = source;
            if isempty(mappings), return, end
            if isempty(fieldnames(names)), names = yamada.source.ComponentNameRewriter.index(source); end
            text = char(source);
            code = names.Code;
            documentation = names.Documentation;
            declaration = regexp(code, '^\s*classdef(?:\s*\([^)]*\))?\s+(\w+)', 'tokens', 'once');
            className = "";
            if ~isempty(declaration), className = string(declaration{1}); end
            for mapping = mappings(:)'
                if mapping.OldName == mapping.NewName, continue, end
                token = regexptranslate('escape', char(mapping.OldName));
                if mapping.Kind == "method"
                    % Proven unique handler names can also occur in calls and handles.
                    pattern = ['(?<!\w)' token '(?!\w)'];
                    [starts, ends] = regexp(code, pattern);
                    [starts, ends] = yamada.source.ComponentNameRewriter.excludeForeignMembers(code, starts, ends, className);
                else
                    [starts, ends] = regexp(code, ['(?<=\.)\s*' token '(?!\w)']);
                    keep = false(size(starts));
                    for index = 1:numel(starts)
                        prefix = code(1:starts(index) - 1);
                        % A static reference is the app object, then a dot, with only masked continuations between.
                        owner = regexp(prefix, '(?<!\w)app\s*\.$', 'once');
                        keep(index) = ~isempty(owner) && yamada.source.ComponentReference.isAppObject(code, owner);
                        starts(index) = ends(index) - numel(token) + 1;
                    end
                    starts = starts(keep);
                    ends = ends(keep);
                    % Rename the name inside each recorded declaration statement.
                    for declaration = declarations(string({declarations.Name}) == mapping.OldName)
                        span = declaration.Span;
                        statements = yamada.source.MatlabLexicalScanner.splitStatements( ...
                            extractBetween(source, span.StartOffset, span.EndOffset), ["classdef", "properties"]);
                        parsed = struct("Valid", false);
                        if isscalar(statements), parsed = yamada.source.PropertyDeclarationSyntax.read(statements.Text); end
                        if ~parsed.Valid || parsed.Name ~= mapping.OldName
                            error("yamada:DocumentModel:UnsafeComponentRename", "The property declaration could not be read.");
                        end
                        first = span.StartOffset - 1 + statements.CodeOffsets(parsed.NameStart);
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
            if ~isempty(edits)
                [~, order] = sort([edits.Start], 'descend');
                for edit = edits(order)
                    text = [text(1:edit.Start - 1) char(edit.Text) text(edit.End + 1:end)];
                end
            end
            rewritten = string(text);
        end
    end

    methods (Static)
        function names = index(source, statements)
            % index Capture declaration names and inert identifier masks at source loading.
            %   STATEMENTS are the lexical statements of SOURCE; they are split from
            %   SOURCE when omitted.
            arguments (Input)
                source (1, 1) string
                statements yamada.source.SourceStatement = yamada.source.MatlabLexicalScanner.splitStatements(source)
            end
            arguments (Output)
                names (1, 1) struct
            end
            names = struct("Code", yamada.source.ComponentNameRewriter.codeMask(source, statements), ...
                "Documentation", yamada.source.ComponentNameRewriter.documentationMask(source), ...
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
                    code = yamada.source.ComponentNameRewriter.codeMask(edit.Text, ...
                        yamada.source.MatlabLexicalScanner.splitStatements(edit.Text, context));
                elseif edit.End >= edit.Start && all(isspace(names.Code(edit.Start:edit.End)))
                    code = repmat(' ', 1, strlength(edit.Text));
                else
                    code = yamada.source.ComponentNameRewriter.expressionMask(edit.Text);
                end
                help = yamada.source.ComponentNameRewriter.documentationMask(edit.Text);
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

    methods (Static, Access = private)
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
                    keep(index) = ~isempty(first) && yamada.source.ComponentReference.isAppObject(char(text), first);
                end
            end
            starts = starts(keep);
            ends = ends(keep);
        end

        function documentation = documentationMask(source)
            % documentationMask Identify help immediately following declarations or preceding properties.
            arguments (Input)
                source (1, 1) string
            end
            arguments (Output)
                documentation char
            end

            text = char(source);
            code = yamada.source.ComponentNameRewriter.codeMask(source);
            documentation = code;
            documentation(~ismember(documentation, [newline char(13)])) = ' ';
            [starts, ends] = regexp(text, '[^\r\n]+');
            inHelp = false;
            inProperties = false;
            pending = [];
            for index = 1:numel(starts)
                line = text(starts(index):ends(index));
                codeLine = strtrim(code(starts(index):ends(index)));
                comment = ~isempty(regexp(line, '^\s*%(?![{}])', 'once'));
                if index > 1 && numel(regexp(text(ends(index - 1) + 1:starts(index) - 1), '\r\n|\n|\r', 'match')) > 1
                    inHelp = false;
                    pending = [];
                end
                if comment && inHelp
                    documentation(starts(index):ends(index)) = line;
                elseif ~comment
                    inHelp = ~isempty(regexp(codeLine, '^(classdef|function)(?!\w)', 'once'));
                end
                if ~isempty(regexp(codeLine, '^properties(?:\s*\([^)]*=[^)]*\))?\s*$', 'once'))
                    inProperties = true;
                elseif inProperties && strcmp(codeLine, 'end')
                    inProperties = false;
                    pending = [];
                elseif inProperties && comment
                    pending(end + 1) = index; %#ok<AGROW>
                elseif inProperties && ~isempty(codeLine)
                    for previous = pending
                        documentation(starts(previous):ends(previous)) = text(starts(previous):ends(previous));
                    end
                    pending = [];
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
