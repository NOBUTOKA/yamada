classdef AppClassIdentityRewriter
    % AppClassIdentityRewriter Align a handle-based class identity with its saved filename.
    %   This utility changes the class declaration, constructor declaration,
    %   self types in arguments blocks, and the class and constructor help. Other
    %   source text, including other comments, string literals, and component
    %   properties, is preserved.

    methods (Static)
        function [rewritten, diagnostics] = rewrite(source, className)
            % rewrite Return source with its class identity changed to className.
            %   An error diagnostic reports a name that the class cannot take, and
            %   REWRITTEN is then the unchanged source.
            arguments (Input)
                source (1, 1) string
                className (1, 1) string
            end
            arguments (Output)
                rewritten (1, 1) string
                diagnostics yamada.model.Diagnostic
            end

            [names, diagnostics] = yamada.source.AppClassIdentityRewriter.identityNames(source, className);
            rewritten = yamada.source.AppClassIdentityRewriter.replaceNames(source, names, className);
        end

        function [names, diagnostics] = identityNames(source, className)
            % identityNames Locate every place where SOURCE names its class and must name CLASSNAME instead.
            %   NAMES is empty when the class has that name already, and when an
            %   error diagnostic reports that the class cannot take it.
            arguments (Input)
                source (1, 1) string
                className (1, 1) string
            end
            arguments (Output)
                names omal.SourceSpan
                diagnostics yamada.model.Diagnostic
            end

            names = omal.SourceSpan.empty;
            diagnostics = yamada.model.Diagnostic.empty;
            if ~isvarname(className) || iskeyword(className)
                diagnostics(end + 1) = yamada.model.Diagnostic( ...
                    "invalid-class-name", "error", ...
                    "The Save As filename must be a valid MATLAB class name.");
                return
            end

            % Locate the declaration as the parser does, and require known method ranges.
            statements = omal.MatlabLexicalScanner.splitStatements(source);
            [oldName, declaration] = yamada.source.ClassDeclaration.read(statements);
            if oldName == className, return, end
            if oldName ~= "", layout = yamada.source.ClassSourceLayout.analyze(statements); end
            if oldName == "" || ~layout.Valid
                diagnostics(end + 1) = yamada.model.Diagnostic( ...
                    "class-rename-unsupported", "error", ...
                    "The handle-based class declaration could not be renamed safely.");
                return
            end
            if any(yamada.source.ComponentNameRewriter.memberNames(statements, layout.PropertyBlocks) == className)
                diagnostics(end + 1) = yamada.model.Diagnostic( ...
                    "class-name-collision", "error", ...
                    compose("The class cannot be named '%s', because a property or function in the file has that name.", className));
                return
            end

            % Collect only declaration, type, and help positions belonging to this class.
            spans = [statements.Span];
            starts = [spans.StartOffset];
            names = [declaration, yamada.source.AppClassIdentityRewriter.typeNames(statements, oldName), ...
                yamada.source.AppClassIdentityRewriter.helpNames(source, declaration.EndOffset, oldName, false)];
            for method = layout.Methods(string({layout.Methods.Name}) == oldName)
                header = statements(starts == method.Span.StartOffset);
                tokens = header.tokens();
                names = [names, omal.SourceSpan(header.CodeOffsets(tokens.Start(method.NameToken)), ...
                    header.CodeOffsets(tokens.Stop(method.NameToken))), ...
                    yamada.source.AppClassIdentityRewriter.helpNames(source, header.Span.EndOffset, oldName, true)]; %#ok<AGROW>
            end
        end

        function text = replaceNames(source, names, className)
            % replaceNames Write CLASSNAME at the places that identityNames located.
            arguments (Input)
                source (1, 1) string
                names omal.SourceSpan
                className (1, 1) string
            end
            arguments (Output)
                text (1, 1) string
            end
            % Replace from the end so that earlier positions stay valid.
            text = source;
            if isempty(names), return, end
            [~, order] = sort([names.StartOffset], "descend");
            code = char(source);
            for span = names(order)
                code = [code(1:span.StartOffset - 1), char(className), code(span.EndOffset + 1:end)];
            end
            text = string(code);
        end
    end

    methods (Static, Access = private)
        function spans = typeNames(statements, name)
            % typeNames Find the arguments block declarations whose class is NAME.
            arguments (Input)
                statements (1, :) omal.SourceStatement
                name (1, 1) string
            end
            arguments (Output)
                spans omal.SourceSpan
            end
            spans = omal.SourceSpan.empty;
            for statement = statements
                if isempty(statement.Blocks) || statement.Blocks(end) ~= "arguments" || ~contains(statement.Text, name), continue, end
                % A declaration is an argument name, an optional size, and the class.
                tokens = statement.tokens();
                token = 2;
                if numel(tokens.Kind) >= token && tokens.Kind(token) == "(", token = tokens.Partner(token) + 1; end
                if token < 2 || token > numel(tokens.Kind) || ~any(tokens.Kind(1) == ["identifier", "~"]) || ...
                        extractBetween(statement.Text, tokens.Start(token), tokens.Stop(token)) ~= name || ...
                        token < numel(tokens.Kind) && tokens.Kind(token + 1) == "."
                    continue
                end
                offsets = statement.CodeOffsets;
                spans(end + 1) = omal.SourceSpan(offsets(tokens.Start(token)), offsets(tokens.Stop(token))); %#ok<AGROW>
            end
        end

        function spans = helpNames(source, offset, name, separated)
            % helpNames Find NAME in the help that follows the header ending at OFFSET.
            %   Help is the run of comment lines right after the header. It names the
            %   class as the first word of a line, or in an example such as
            %   app = Name(). With SEPARATED, a run that leads straight into a
            %   statement describes that statement instead of the function, so it is
            %   help only before an empty line or an arguments block.
            arguments (Input)
                source (1, 1) string
                offset (1, 1) double
                name (1, 1) string
                separated (1, 1) logical
            end
            arguments (Output)
                spans omal.SourceSpan
            end
            spans = omal.SourceSpan.empty;
            text = char(extractAfter(source, offset));
            header = regexp(text, '^[^\r\n]*(?:\r\n|\n|\r)', 'end', 'once');
            if isempty(header), return, end

            % Block comment markers end the run, because the lines they enclose need no percent sign.
            help = regexp(text(header + 1:end), ...
                '^(?:[ \t]*%(?![{}][ \t]*(?:[\r\n]|$))[^\r\n]*(?:\r\n|\n|\r|$))+', 'match', 'once');
            following = text(header + numel(help) + 1:end);
            if isempty(help) || separated && isempty(regexp(following, ...
                    '^[ \t]*(?:[\r\n]|arguments[ \t]*(?:\(|%|[\r\n]))', 'once'))
                return
            end
            escaped = regexptranslate('escape', char(name));
            lasts = regexp(help, ['(?:^|[\r\n])[ \t]*%[ \t]+(?:' escaped '(?=[ \t\r\n]|$)|' ...
                '[A-Za-z]\w*[ \t]*=[ \t]*' escaped '(?=\())'], 'end');
            for last = offset + header + lasts
                spans(end + 1) = omal.SourceSpan(last - strlength(name) + 1, last); %#ok<AGROW>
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
