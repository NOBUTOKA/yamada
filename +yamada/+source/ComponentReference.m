classdef ComponentReference
    % ComponentReference Read static app component references from statement text.
    %   This utility is the single reader of the spellings app.Name, app . Name,
    %   and app. ... (newline) Name, which MATLAB treats as the same member
    %   reference. It returns component names and the original source offsets
    %   of those names, so that edits can replace the name alone and preserve
    %   spacing, continuations, and their comments. It does not consult the
    %   catalog or the component hierarchy, and it never reads dynamic member
    %   references such as app.(name).
    %
    %   Example:
    %       name = yamada.source.ComponentReference.expressionName("app . Second");

    methods (Static)
        function [name, first, last] = expressionName(expression)
            % expressionName Return the component named by an entire stored expression.
            %   The expression may retain line continuations and their comments,
            %   as values recovered from the current source do. First and last
            %   locate the name in the given expression text, so that an edit can
            %   replace the name alone.
            arguments (Input)
                expression string
            end
            arguments (Output)
                name (1, 1) string
                first (1, 1) double
                last (1, 1) double
            end

            name = ""; first = 0; last = -1;
            if ~isscalar(expression) || ismissing(expression) || strlength(expression) == 0, return, end
            % An expression is not a statement: read its tokens, in which continuations and comments are white space.
            tokens = omal.MatlabLexicalScanner.tokenizeText(expression);
            code = char(expression);
            if ~isequal(tokens.Kind, ["identifier", ".", "identifier"]) || ...
                    ~strcmp(code(tokens.Start(1):tokens.Stop(1)), 'app')
                return
            end
            name = string(code(tokens.Start(3):tokens.Stop(3)));
            first = tokens.Start(3); last = tokens.Stop(3);
        end

        function [name, first, last] = expressionText(text)
            % expressionText Match normalized text that is exactly one static component reference.
            arguments (Input)
                text (1, 1) string
            end
            arguments (Output)
                name (1, 1) string
                first (1, 1) double
                last (1, 1) double
            end

            name = ""; first = 0; last = -1;
            [token, extent] = regexp(char(text), '^\s*app\s*\.\s*([A-Za-z]\w*)\s*$', 'tokens', 'tokenExtents', 'once');
            if isempty(token), return, end
            name = string(token{1});
            first = extent(1); last = extent(2);
        end

        function [name, span] = argument(statement, first, last)
            % argument Read a statement text range that is exactly one component reference.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
                first (1, 1) double
                last (1, 1) double
            end
            arguments (Output)
                name (1, 1) string
                span omal.SourceSpan
            end

            span = omal.SourceSpan.empty;
            text = char(statement.Text);
            [name, nameFirst, nameLast] = yamada.source.ComponentReference.expressionText(string(text(first:last)));
            if strlength(name) == 0, return, end
            span = yamada.source.ComponentReference.span(statement, first + nameFirst - 1, first + nameLast - 1);
        end

        function [name, first, last, separator] = creationTargetText(text)
            % creationTargetText Read the component assigned by a statement such as app.Name = value.
            arguments (Input)
                text (1, 1) string
            end
            arguments (Output)
                name (1, 1) string
                first (1, 1) double
                last (1, 1) double
                separator (1, 1) double
            end

            name = ""; first = 0; last = -1; separator = 0;
            [token, extent, finish] = regexp(char(text), '^app\s*\.\s*([A-Za-z]\w*)\s*=(?!=)', ...
                'tokens', 'tokenExtents', 'end', 'once');
            if isempty(token), return, end
            name = string(token{1});
            first = extent(1); last = extent(2); separator = finish;
        end

        function [component, path, componentFirst, componentLast, pathFirst, pathLast, separator] = propertyTargetText(text)
            % propertyTargetText Read the component and property path of app.Name.Path = value.
            %   The returned path has the whitespace between its members removed.
            arguments (Input)
                text (1, 1) string
            end
            arguments (Output)
                component (1, 1) string
                path (1, 1) string
                componentFirst (1, 1) double
                componentLast (1, 1) double
                pathFirst (1, 1) double
                pathLast (1, 1) double
                separator (1, 1) double
            end

            component = ""; path = ""; componentFirst = 0; componentLast = -1;
            pathFirst = 0; pathLast = -1; separator = 0;
            [tokens, extents, finish] = regexp(char(text), ...
                '^app\s*\.\s*([A-Za-z]\w*)\s*\.\s*([A-Za-z]\w*(?:\s*\.\s*[A-Za-z]\w*)*)\s*=(?!=)', ...
                'tokens', 'tokenExtents', 'end', 'once');
            if isempty(tokens), return, end
            component = string(tokens{1});
            path = string(regexprep(tokens{2}, '\s', ''));
            componentFirst = extents(1, 1); componentLast = extents(1, 2);
            pathFirst = extents(2, 1); pathLast = extents(2, 2); separator = finish;
        end

        function target = partialTarget(statement)
            % partialTarget Read the target of an assignment that indexes a property or names one dynamically.
            %   TARGET holds Component and Path, as in app.Name.Path(1) = value or
            %   app.Name.("Path") = value. A name that only running the source can
            %   give is "*". An index or field of the property's value ends Path.
            %   TARGET is empty for every other statement, including an indexed app
            %   property with no member, such as app.Data(3) = value.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
            end
            arguments (Output)
                target struct {mustBeScalarOrEmpty}
            end

            target = struct("Component", {}, "Path", {});
            % Most statements are not such an assignment, so check the text before reading tokens.
            text = char(statement.Text);
            if isempty(regexp(text, '^app\s*\.[^=]*[({].*=', 'once')), return, end
            tokens = statement.tokens();
            kinds = tokens.Kind;
            names = strings(1, 0);
            partial = false; closed = false;
            index = 2;
            while index <= numel(kinds) && kinds(index) ~= "="
                following = "";
                if index < numel(kinds), following = kinds(index + 1); end
                if kinds(index) == "." && following == "identifier"
                    name = string(text(tokens.Start(index + 1):tokens.Stop(index + 1)));
                    last = index + 1;
                elseif kinds(index) == "." && following == "("
                    partial = true;
                    name = "*";
                    last = tokens.Partner(index + 1);
                    if last == index + 3 && any(kinds(index + 2) == ["string", "characters"])
                        name = string(text(tokens.Start(index + 2) + 1:tokens.Stop(index + 2) - 1));
                    end
                elseif any(kinds(index) == ["(", "{"])
                    partial = true;
                    closed = closed || numel(names) > 1;
                    name = "";
                    last = tokens.Partner(index);
                else
                    return
                end
                if last == 0, return, end
                if ~closed && name ~= "", names(end + 1) = name; end %#ok<AGROW>
                index = last + 1;
            end
            if ~partial || index > numel(kinds) || numel(names) < 2, return, end
            target = struct("Component", names(1), "Path", strjoin(names(2:end), "."));
        end

        function name = targetName(text)
            % targetName Return the component written by a creation or property assignment.
            arguments (Input)
                text (1, 1) string
            end
            arguments (Output)
                name (1, 1) string
            end

            name = yamada.source.ComponentReference.creationTargetText(text);
            if strlength(name) == 0
                name = yamada.source.ComponentReference.propertyTargetText(text);
            end
        end

        function [name, span] = creationTarget(statement)
            % creationTarget Read the assigned component name and its original source range.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
            end
            arguments (Output)
                name (1, 1) string
                span omal.SourceSpan
            end

            span = omal.SourceSpan.empty;
            [name, first, last] = yamada.source.ComponentReference.creationTargetText(statement.Text);
            if strlength(name) > 0
                span = yamada.source.ComponentReference.span(statement, first, last);
            end
        end

        function [component, path, componentSpan, pathSpan] = propertyTarget(statement)
            % propertyTarget Read an assigned component and property path with their source ranges.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
            end
            arguments (Output)
                component (1, 1) string
                path (1, 1) string
                componentSpan omal.SourceSpan
                pathSpan omal.SourceSpan
            end

            componentSpan = omal.SourceSpan.empty; pathSpan = omal.SourceSpan.empty;
            [component, path, componentFirst, componentLast, pathFirst, pathLast] = ...
                yamada.source.ComponentReference.propertyTargetText(statement.Text);
            if strlength(component) > 0
                componentSpan = yamada.source.ComponentReference.span(statement, componentFirst, componentLast);
                pathSpan = yamada.source.ComponentReference.span(statement, pathFirst, pathLast);
            end
        end
    end

    methods (Static)
        function reading = expressionReading(expression)
            % expressionReading Read the tokens of an expression for reference queries.
            %   READING holds the expression Text, its Tokens from
            %   MatlabLexicalScanner.tokenizeText, and Offsets, the position of each
            %   code unit of Text, here its own index. Continuations and comments
            %   in the expression are white space.
            arguments (Input)
                expression (1, 1) string
            end
            arguments (Output)
                reading (1, 1) struct
            end
            reading = struct("Text", expression, ...
                "Tokens", omal.MatlabLexicalScanner.tokenizeText(expression), ...
                "Offsets", 1:strlength(expression));
        end

        function reading = statementReading(statement)
            % statementReading Read the tokens of a statement, whose command arguments are text.
            %   The arguments of a command are command-argument tokens, so no
            %   identifier is reported from them. Offsets map each code unit of
            %   Text to the source.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
            end
            arguments (Output)
                reading (1, 1) struct
            end
            reading = struct("Text", statement.Text, "Tokens", statement.tokens(), ...
                "Offsets", statement.CodeOffsets);
        end

        function found = occurrences(reading, names)
            % occurrences Report facts about each identifier token of a reading.
            %   NAMES limits the report to those identifiers; when it is omitted,
            %   every identifier is reported. Each entry records neutral facts and
            %   leaves the decision to the caller:
            %     Name, Start, Stop   the identifier and its offsets in the source
            %                         (or in the expression for expressionReading).
            %     Token, ChainStart   its token index and the index of the first
            %                         name of the dotted chain that ends with it.
            %     Dotted              a dot precedes it.
            %     Owner               the identifier before that dot, or "".
            %     OwnerQualified      a dot also precedes the owner, as in other.app.
            %     Handle              an @ precedes the dotted chain, as in @app.f.
            %     Call                an opening parenthesis follows it.
            %     Argument            the first and last token of its first call
            %                         argument, or [0 -1] without a call.
            %     Reading             the reading, so that callers can inspect the
            %                         surrounding tokens without reading them again.
            %
            %   Example:
            %       reading = yamada.source.ComponentReference.expressionReading("@app.f");
            %       found = yamada.source.ComponentReference.occurrences(reading, "f");
            %       [found.Owner, found.Handle]   % "app", true
            arguments (Input)
                reading (1, 1) struct
                names string = strings(1, 0)
            end
            arguments (Output)
                found struct
            end
            tokens = reading.Tokens;
            kinds = tokens.Kind;
            text = char(reading.Text);
            found = struct("Name", {}, "Start", {}, "Stop", {}, "Token", {}, "ChainStart", {}, "Dotted", {}, ...
                "Owner", {}, "OwnerQualified", {}, "Handle", {}, "Call", {}, "Argument", {}, "Reading", {});
            identifiers = find(kinds == "identifier");
            if isempty(identifiers), return, end
            words = strings(1, numel(kinds));
            for index = identifiers, words(index) = string(text(tokens.Start(index):tokens.Stop(index))); end
            selected = identifiers;
            if ~isempty(names), selected = identifiers(ismember(words(identifiers), names)); end

            % Record the neighboring tokens of each selected identifier.
            for index = selected
                dotted = index > 1 && kinds(index - 1) == ".";
                owner = "";
                qualified = false;
                if dotted && index > 2 && kinds(index - 2) == "identifier"
                    owner = words(index - 2);
                    qualified = index > 3 && kinds(index - 3) == ".";
                end
                chain = index;
                while chain > 2 && kinds(chain - 1) == "." && kinds(chain - 2) == "identifier"
                    chain = chain - 2;
                end
                handle = chain > 1 && kinds(chain - 1) == "@";
                call = index < numel(kinds) && kinds(index + 1) == "(";
                argument = [0 -1];
                if call
                    % The first argument ends before a top-level comma or the closing parenthesis.
                    close = tokens.Partner(index + 1);
                    if close == 0, close = numel(kinds) + 1; end
                    stop = close - 1;
                    commas = omal.MatlabLexicalScanner.topLevelTokens(tokens, index + 2, close - 1, ",");
                    if ~isempty(commas), stop = commas(1) - 1; end
                    argument = [index + 2, stop];
                end
                found(end + 1) = struct("Name", words(index), ... %#ok<AGROW>
                    "Start", reading.Offsets(tokens.Start(index)), "Stop", reading.Offsets(tokens.Stop(index)), ...
                    "Token", index, "ChainStart", chain, "Dotted", dotted, "Owner", owner, "OwnerQualified", qualified, ...
                    "Handle", handle, "Call", call, "Argument", argument, "Reading", reading);
            end
        end

        function found = statementOccurrences(statements, indices, names)
            % statementOccurrences Report identifier facts for names in the statements at INDICES.
            %   Each statement is read by statementReading, so command arguments,
            %   comments, and quoted text never report a name. INDICES usually
            %   comes from an index of candidate statements such as
            %   SourceAnalysis.methodReferences. The entries are those of
            %   occurrences.
            arguments (Input)
                statements omal.SourceStatement
                indices (1, :) double
                names string
            end
            arguments (Output)
                found struct
            end
            found = yamada.source.ComponentReference.occurrences( ...
                yamada.source.ComponentReference.expressionReading(""), "");
            for index = indices
                entries = yamada.source.ComponentReference.occurrences( ...
                    yamada.source.ComponentReference.statementReading(statements(index)), names);
                found = [found, entries]; %#ok<AGROW>
            end
        end

        function found = sourceOccurrences(source, statements, code, names)
            % sourceOccurrences Report identifier facts for names throughout a source.
            %   CODE, the mask of ComponentNameRewriter.codeMask, locates candidate
            %   positions of NAMES. Each candidate is judged by the tokens of the
            %   statement in STATEMENTS that holds it, read by statementReading, so
            %   command arguments, comments, and quoted text never report a name.
            %   The entries are those of occurrences.
            arguments (Input)
                source (1, 1) string
                statements omal.SourceStatement
                code char
                names string
            end
            arguments (Output)
                found struct
            end
            found = yamada.source.ComponentReference.occurrences( ...
                yamada.source.ComponentReference.expressionReading(""), "");
            if isempty(statements) || isempty(names) || strlength(source) == 0, return, end
            pattern = '(?<!\w)(' + strjoin(regexptranslate('escape', names), '|') + ')(?!\w)';
            starts = regexp(code, pattern);
            if isempty(starts), return, end

            % Find the statement holding each candidate and read each statement once.
            spans = [statements.Span];
            firsts = [spans.StartOffset];
            % Statement starts ascend, so discretize finds each holder by binary search.
            holders = discretize(starts, [firsts Inf]);
            holders(isnan(holders)) = 0;
            % Candidates ascend, so the candidates of one statement form one run.
            runs = [find([true, diff(holders) ~= 0]), numel(holders) + 1];
            for run = 1:numel(runs) - 1
                holder = holders(runs(run));
                if holder == 0, continue, end
                reading = yamada.source.ComponentReference.statementReading(statements(holder));
                entries = yamada.source.ComponentReference.occurrences(reading, names);
                if isempty(entries), continue, end
                found = [found, entries(ismember([entries.Start], starts(runs(run):runs(run + 1) - 1)))]; %#ok<AGROW>
            end
        end
    end

    methods (Static, Access = private)
        function result = span(statement, first, last)
            % span Translate statement text indexes into original source offsets.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
                first (1, 1) double
                last (1, 1) double
            end
            arguments (Output)
                result (1, 1) omal.SourceSpan
            end

            offsets = statement.CodeOffsets;
            if isempty(offsets)
                error("yamada:ComponentReference:MissingOffsets", "Name ownership requires scanner-provided offsets.");
            end
            result = omal.SourceSpan(offsets(first), offsets(last));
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
