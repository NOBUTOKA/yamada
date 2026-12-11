% omal - A lexer for the MATLAB language
% Version 1.0.0 11-Dec-2026
%
% Statements and tokens
%   omal.MatlabLexicalScanner      - Lexical scanner for MATLAB source text.
%   omal.SourceStatement           - One complete statement in the source.
%   omal.SourceSpan                - Range of code units in the source.
%
% Blocks
%   omal.SourceBlocks              - Block structure of a list of statements.
%
% Declarations and literals
%   omal.PropertyDeclarationSyntax - Reader for the parts of a property declaration.
%   omal.MatlabLiteralParser       - Parser from literal text to its value, without evaluation.
%   omal.LiteralEncoder            - Encoder from a supported value to literal text.

%{
Copyright (C) 2026 Nobuto Kaitoh

This file is part of omal.

omal is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

omal is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with omal. If not, see <https://www.gnu.org/licenses/>.
%}
