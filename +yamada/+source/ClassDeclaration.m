classdef ClassDeclaration
    % ClassDeclaration Read the class declaration that yamada supports.
    %   A supported declaration inherits directly from handle alone and may have
    %   class attributes, as in classdef (Sealed) App < handle. Opening a file and
    %   renaming its class both read the declaration here, so they agree on which
    %   statement declares the class and where its name stands.
    %
    %   Example:
    %       statements = omal.MatlabLexicalScanner.splitStatements(source);
    %       [name, span] = yamada.source.ClassDeclaration.read(statements);

    methods (Static)
        function [name, span] = read(statements)
            % read Return the declared class name and its source range.
            %   NAME is "" and SPAN is empty when the first class declaration has
            %   another form. Statements hold no comments, so a declaration inside
            %   a comment is never read.
            arguments (Input)
                statements (1, :) omal.SourceStatement
            end
            arguments (Output)
                name (1, 1) string
                span omal.SourceSpan
            end
            name = "";
            span = omal.SourceSpan.empty;
            for statement = statements
                if ~startsWith(strip(statement.Text), "classdef") || ~isempty(statement.Blocks), continue, end
                block = omal.SourceBlocks.analyze(statement).Blocks;
                if isempty(block), continue, end

                % Only handle may follow the name, and the attribute list must be one that can be read.
                tokens = statement.tokens();
                token = block.NameToken;
                if block.AttributesRead && token > 0 && numel(tokens.Kind) == token + 2 && ...
                        tokens.Kind(token + 1) == "<" && ...
                        extractBetween(statement.Text, tokens.Start(end), tokens.Stop(end)) == "handle"
                    name = block.Name;
                    offsets = statement.CodeOffsets;
                    span = omal.SourceSpan(offsets(tokens.Start(token)), offsets(tokens.Stop(token)));
                end
                return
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
