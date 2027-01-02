classdef PropertySettingSyntax
    % PropertySettingSyntax Recover explicit setting tokens with original offsets.
    %   This utility shares the lexical scanner's code-to-source mapping. It
    %   recognizes factory arguments and assignments without evaluating code.

    methods (Static)
        function [parent, factoryArguments, settings, skipped, supported] = factory(statement, definition, snapshotId)
            % factory Parse positional arguments and both name-value argument spellings.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
                definition (1, 1) yamada.model.ComponentDefinition
                snapshotId (1, 1) string
            end
            arguments (Output)
                parent (1, 1) string
                factoryArguments cell
                settings yamada.model.PropertySetting
                skipped (1, :) string
                supported (1, 1) logical
            end

            parent = "";
            factoryArguments = {};
            settings = yamada.model.PropertySetting.empty;
            skipped = strings(1, 0);
            supported = true;
            text = char(statement.Text);
            opening = find(text == '(', 1);
            ranges = yamada.source.PropertySettingSyntax.argumentRanges(text, opening + 1, numel(text) - 1);
            index = 1;
            while index <= size(ranges, 1)
                first = ranges(index, 1);
                last = ranges(index, 2);
                token = string(text(first:last));
                parentToken = yamada.source.ComponentReference.expressionText(token);
                if index == 1 && strlength(parentToken) > 0
                    parent = parentToken;
                    index = index + 1;
                    continue
                end

                % Named syntax is recognized before attempting safe positional literals.
                named = regexp(token, '^(?<name>[A-Za-z]\w*)\s*=(?!=)', 'names', 'once');
                if ~isempty(named)
                    path = string(named.name);
                    separator = first + find(text(first:last) == '=', 1) - 1;
                    nameLast = first + strlength(path) - 1;
                    valueFirst = separator + 1;
                    while valueFirst <= last && isspace(text(valueFirst)), valueFirst = valueFirst + 1; end
                    nameSpan = yamada.source.PropertySettingSyntax.span(statement, first, nameLast);
                    syntax = "nameEquals";
                    consumed = 1;
                else
                    [literal, safe] = omal.MatlabLiteralParser.parse(token);
                    if ~safe
                        supported = false;
                        return
                    end
                    scalarText = (isstring(literal) && isscalar(literal)) || ...
                        (ischar(literal) && isrow(literal));
                    isName = scalarText && ~any(definition.SupportedStyles == string(literal)) && ...
                        index < size(ranges, 1);
                    if ~isName
                        factoryArguments{end + 1} = literal; %#ok<AGROW>
                        index = index + 1;
                        continue
                    end
                    path = string(literal);
                    nameSpan = yamada.source.PropertySettingSyntax.span(statement, first, last);
                    valueFirst = ranges(index + 1, 1);
                    last = ranges(index + 1, 2);
                    syntax = "quotedPair";
                    consumed = 2;
                end

                % Unsupported values retain their precise source ownership as expressions.
                valueText = string(text(valueFirst:last));
                [value, safe] = omal.MatlabLiteralParser.parse(valueText);
                property = definition.getProperty(path);
                location = struct("Method", "nameValue", "Syntax", syntax, ...
                    "SourceSpan", statement.Span, "NameSpan", nameSpan, ...
                    "ValueSpan", yamada.source.PropertySettingSyntax.span(statement, valueFirst, last), ...
                    "PairSpan", yamada.source.PropertySettingSyntax.span(statement, first, last), ...
                    "SourceSnapshotId", snapshotId, "IsEditable", ~isempty(property) && property.IsEditable);
                if ~safe, location.SourceExpression = valueText; end
                if safe && ~isempty(property)
                    location.FactoryArgumentIndex = numel(factoryArguments) + 2;
                    factoryArguments(end + 1:end + 2) = {path, value};
                else
                    skipped(end + 1) = path; %#ok<AGROW>
                end
                settings(end + 1) = yamada.model.PropertySetting(path, value, location); %#ok<AGROW>
                index = index + consumed;
            end

            if definition.Factory == "colorbar"
                % A creation must name its axes. Positional removal commands are opaque.
                supported = parent ~= "" && numel(factoryArguments) == 2*nnz([settings.FactoryArgumentIndex] > 0);
            end

            % Duplicate keys in one constructor are not treated as ordinary sequential writes.
            certain = yamada.source.PropertySettingSyntax.certainArguments(string({settings.Path}));
            for index = find(~certain)
                record = settings(index).toStruct();
                record.Location.IsCertain = false;
                settings(index) = yamada.model.PropertySetting(record.Path, record.Value, record.Location);
            end
        end

        function certain = certainArguments(paths)
            % certainArguments Return which name-value arguments of one factory call set their property by themselves.
            %   A name that one call repeats leaves every occurrence uncertain.
            arguments (Input)
                paths (1, :) string
            end
            arguments (Output)
                certain (1, :) logical
            end
            certain = arrayfun(@(path) nnz(paths == path) == 1, paths);
        end

        function [name, target, tokens, spans, forms] = axesCall(statement)
            % axesCall Tokenize an exact catalogued axes call or an axes selection.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
            end
            arguments (Output)
                name (1, 1) string
                target (1, 1) string
                tokens (1, :) string
                spans omal.SourceSpan
                forms cell
            end

            name = ""; target = ""; tokens = strings(1,0);
            spans = omal.SourceSpan.empty; forms = {};
            text = char(statement.Text);
            [prefix, match] = regexp(text,'^(?<name>[A-Za-z]\w*)\s*\(','end','names','once');
            if isempty(prefix) || text(end) ~= ')', return, end
            forms = yamada.catalog.AxesSettingFunctionCatalog.forName(string(match.name));
            if isempty(forms) && ~strcmp(match.name,'axes'), return, end

            % Keep each argument and its original value range independently.
            ranges = yamada.source.PropertySettingSyntax.argumentRanges(text,prefix+1,numel(text)-1);
            if isempty(ranges), return, end
            first = text(ranges(1,1):ranges(1,2));
            component = yamada.source.ComponentReference.expressionText(string(first));
            if strlength(component) > 0
                target = component;
                ranges(1,:) = [];
            end
            if strcmp(match.name,'axes') && (strlength(target) == 0 || ~isempty(ranges)), return, end
            name = string(match.name);
            for index = 1:size(ranges,1)
                left = ranges(index,1); right = ranges(index,2);
                token = text(left:right);
                option = regexp(token,'^[A-Za-z]\w*\s*=\s*(?=\S)','end','once');
                if ~isempty(option), left = left + option; end
                tokens(end+1) = string(token); %#ok<AGROW>
                spans(end+1) = yamada.source.PropertySettingSyntax.span(statement,left,right); %#ok<AGROW>
            end
        end

        function name = axesCommand(statement)
            % axesCommand Return the name of a catalogued axes function used without parentheses.
            %   Command syntax such as "axis tight" or a bare "box" has no target argument.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
            end
            arguments (Output)
                name (1, 1) string
            end

            name = "";
            % MATLAB character classes need an escaped parenthesis.
            match = regexp(char(statement.Text), '^([A-Za-z]\w*)(\s+[^\s=\(].*)?$', 'tokens', 'once');
            if isempty(match), return, end
            if ~isempty(yamada.catalog.AxesSettingFunctionCatalog.forName(string(match{1})))
                name = string(match{1});
            end
        end

        function [name, tokens, spans, forms] = axesCommandCall(statement)
            % axesCommandCall Tokenize catalogued command syntax as character-vector arguments.
            %   Each word of "axis equal vis3d" becomes the token 'equal' or 'vis3d',
            %   as MATLAB passes it. Words with quotes, brackets, or other punctuation
            %   yield no tokens, so their effects stay unmodeled.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
            end
            arguments (Output)
                name (1, 1) string
                tokens (1, :) string
                spans omal.SourceSpan
                forms cell
            end

            tokens = strings(1,0); spans = omal.SourceSpan.empty; forms = {};
            name = yamada.source.PropertySettingSyntax.axesCommand(statement);
            if strlength(name) == 0, return, end
            forms = yamada.catalog.AxesSettingFunctionCatalog.forName(name);

            % Accept only plain words so that each argument text is exactly the passed value.
            text = char(statement.Text);
            [firsts, lasts] = regexp(text, '\S+', 'start', 'end');
            if numel(firsts) < 2, return, end
            for index = 2:numel(firsts)
                if isempty(regexp(text(firsts(index):lasts(index)), '^[A-Za-z]\w*$', 'once'))
                    tokens = strings(1,0); spans = omal.SourceSpan.empty;
                    return
                end
                tokens(end+1) = "'" + string(text(firsts(index):lasts(index))) + "'"; %#ok<AGROW>
                spans(end+1) = yamada.source.PropertySettingSyntax.span(statement, firsts(index), lasts(index)); %#ok<AGROW>
            end
        end

        function setting = assignment(statement, snapshotId, sequence, certain)
            % assignment Capture one direct component-property assignment and its value range.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
                snapshotId (1, 1) string
                sequence (1, 1) double
                certain (1, 1) logical = true
            end
            arguments (Output)
                setting (1, 1) yamada.model.PropertySetting
            end

            text = char(statement.Text);
            % The shared reader tolerates spacing and continuations around each dot.
            [~, path, ~, ~, pathFirst, pathLast, separator] = ...
                yamada.source.ComponentReference.propertyTargetText(statement.Text);
            if strlength(path) == 0
                error("yamada:PropertySettingSyntax:InvalidAssignment", "Expected a direct property assignment.");
            end
            valueFirst = separator + 1;
            while valueFirst <= numel(text) && isspace(text(valueFirst)), valueFirst = valueFirst + 1; end
            valueText = string(text(valueFirst:end));
            [value, safe] = omal.MatlabLiteralParser.parse(valueText);
            location = struct("Method", "assignment", "Syntax", "dot", ...
                "SourceSpan", statement.Span, "PairSpan", statement.Span, ...
                "ValueSpan", yamada.source.PropertySettingSyntax.span(statement, valueFirst, numel(text)), ...
                "NameSpan", yamada.source.PropertySettingSyntax.span(statement, pathFirst, pathLast), ...
                "SourceSnapshotId", snapshotId, "Sequence", sequence, "IsCertain", certain);
            if ~safe, location.SourceExpression = valueText; end
            setting = yamada.model.PropertySetting(path, value, location);
        end

        function text = valueText(statement, span)
            % valueText Read a value range of a statement as a parse records it, without comments and line breaks.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
                span (1, 1) omal.SourceSpan
            end
            arguments (Output)
                text (1, 1) string
            end
            offsets = statement.CodeOffsets;
            text = extractBetween(statement.Text, find(offsets == span.StartOffset, 1), find(offsets == span.EndOffset, 1, "last"));
        end
    end

    methods (Static)
        function [name, span] = leadingReference(statement)
            % leadingReference Read the component named by the entire first call argument.
            %   factory and axesCall read their parent or target with the same
            %   argument split and ComponentReference rule, so Copy and Move
            %   locate exactly the name the parser recognized. A reference inside
            %   another argument, such as label text, is never returned.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
            end
            arguments (Output)
                name (1, 1) string
                span omal.SourceSpan
            end

            name = "";
            span = omal.SourceSpan.empty;
            text = char(statement.Text);
            opening = find(text == '(', 1);
            if isempty(opening) || text(end) ~= ')', return, end
            ranges = yamada.source.PropertySettingSyntax.argumentRanges(text, opening + 1, numel(text) - 1);
            if isempty(ranges), return, end
            [name, span] = yamada.source.ComponentReference.argument(statement, ranges(1, 1), ranges(1, 2));
        end
    end

    methods (Static, Access = private)
        function result = span(statement, first, last)
            % span Translate normalized token offsets into the original source snapshot.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
                first (1, 1) double
                last (1, 1) double
            end
            arguments (Output)
                result (1, 1) omal.SourceSpan
            end

            if isempty(statement.CodeOffsets) || first > last
                error("yamada:PropertySettingSyntax:MissingOffsets", "Token ownership requires scanner-provided offsets.");
            end
            result = omal.SourceSpan(statement.CodeOffsets(first), statement.CodeOffsets(last));
        end

        function ranges = argumentRanges(text, first, last)
            % argumentRanges Split top-level arguments while retaining normalized token ranges.
            arguments (Input)
                text char
                first (1, 1) double
                last (1, 1) double
            end
            arguments (Output)
                ranges (:, 2) double
            end

            ranges = zeros(0, 2);
            start = first;
            depth = 0;
            quote = char(0);
            index = first;
            while index <= last
                character = text(index);
                if quote ~= char(0)
                    if character == quote
                        if index < last && text(index + 1) == quote
                            index = index + 2;
                            continue
                        end
                        quote = char(0);
                    end
                elseif character == '"' || character == ''''
                    transpose = character == '''' && index > first && ...
                        ~isempty(regexp(text(index - 1), '[\w\]\)}."]', 'once'));
                    if ~transpose, quote = character; end
                elseif any(character == '([{')
                    depth = depth + 1;
                elseif any(character == ')]}')
                    depth = depth - 1;
                elseif character == ',' && depth == 0
                    ranges(end + 1, :) = [start index - 1]; %#ok<AGROW>
                    start = index + 1;
                end
                index = index + 1;
            end
            ranges(end + 1, :) = [start last];
            for index = size(ranges, 1):-1:1
                left = ranges(index, 1);
                right = ranges(index, 2);
                while left <= right && isspace(text(left)), left = left + 1; end
                while right >= left && isspace(text(right)), right = right - 1; end
                if left > right, ranges(index, :) = []; else, ranges(index, :) = [left right]; end
            end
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
