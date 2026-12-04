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
            if ~contains(expression, "...")
                [name, first, last] = yamada.source.ComponentReference.expressionText(expression);
                return
            end
            % Continuations are normalized by the scanner exactly as in full parsing.
            statements = yamada.source.MatlabLexicalScanner.splitStatements(expression);
            if ~isscalar(statements), return, end
            [name, nameFirst, nameLast] = yamada.source.ComponentReference.expressionText(statements.Text);
            if strlength(name) == 0, return, end
            offsets = statements.CodeOffsets;
            first = offsets(nameFirst); last = offsets(nameLast);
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
                statement (1, 1) yamada.source.SourceStatement
                first (1, 1) double
                last (1, 1) double
            end
            arguments (Output)
                name (1, 1) string
                span yamada.model.SourceSpan
            end

            span = yamada.model.SourceSpan.empty;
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
                statement (1, 1) yamada.source.SourceStatement
            end
            arguments (Output)
                name (1, 1) string
                span yamada.model.SourceSpan
            end

            span = yamada.model.SourceSpan.empty;
            [name, first, last] = yamada.source.ComponentReference.creationTargetText(statement.Text);
            if strlength(name) > 0
                span = yamada.source.ComponentReference.span(statement, first, last);
            end
        end

        function [component, path, componentSpan, pathSpan] = propertyTarget(statement)
            % propertyTarget Read an assigned component and property path with their source ranges.
            arguments (Input)
                statement (1, 1) yamada.source.SourceStatement
            end
            arguments (Output)
                component (1, 1) string
                path (1, 1) string
                componentSpan yamada.model.SourceSpan
                pathSpan yamada.model.SourceSpan
            end

            componentSpan = yamada.model.SourceSpan.empty; pathSpan = yamada.model.SourceSpan.empty;
            [component, path, componentFirst, componentLast, pathFirst, pathLast] = ...
                yamada.source.ComponentReference.propertyTargetText(statement.Text);
            if strlength(component) > 0
                componentSpan = yamada.source.ComponentReference.span(statement, componentFirst, componentLast);
                pathSpan = yamada.source.ComponentReference.span(statement, pathFirst, pathLast);
            end
        end
    end

    methods (Static)
        function result = isAppObject(code, first)
            % isAppObject Test whether an app token denotes the app object rather than a member of another object.
            %   CODE is source masked by ComponentNameRewriter.codeMask, so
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
    end

    methods (Static, Access = private)
        function result = span(statement, first, last)
            % span Translate statement text indexes into original source offsets.
            arguments (Input)
                statement (1, 1) yamada.source.SourceStatement
                first (1, 1) double
                last (1, 1) double
            end
            arguments (Output)
                result (1, 1) yamada.model.SourceSpan
            end

            offsets = statement.CodeOffsets;
            if isempty(offsets)
                error("yamada:ComponentReference:MissingOffsets", "Name ownership requires scanner-provided offsets.");
            end
            result = yamada.model.SourceSpan(offsets(first), offsets(last));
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
