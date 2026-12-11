classdef MatlabLexicalScanner
    % MatlabLexicalScanner Split MATLAB source without evaluating it.
    %   All methods are static. Choose one by the text you have:
    %     splitStatements  Source text. Returns its statements, whose tokens
    %                      method splits each one into tokens.
    %     tokenizeText     An expression or argument list on its own.
    %
    %   Example:
    %       statements = omal.MatlabLexicalScanner.splitStatements("x = a(1); disp big");
    %       [statements.Text]               % ["x = a(1)" "disp big"]
    %       tokens = statements(1).tokens();
    %       tokens.Kind                     % ["identifier" "=" "identifier" "(" "number" ")"]

    properties (Constant, Access = private)
        % Keywords - Reserved words, as iskeyword lists them in R2023a through R2026b; none starts a command.
        Keywords = ["break", "case", "catch", "classdef", "continue", "else", "elseif", "end", ...
            "for", "function", "global", "if", "otherwise", "parfor", "persistent", "return", ...
            "spmd", "switch", "try", "while"]
    end

    methods (Static)
        function statements = splitStatements(source, blocks, options)
            % splitStatements Split source text into the statements MATLAB executes.
            %   statements = splitStatements(source, blocks, Name=Value) removes
            %   comments and returns one object per statement.
            %
            %   Arguments:
            %     source  String scalar or character vector. MATLAB source text, not
            %             a file name; read a file with fileread first.
            %     blocks  String row vector, optional. Kinds of the blocks open where
            %             source starts, outermost first, as SourceStatement.Blocks
            %             records them. Pass them to read a fragment as in its whole
            %             file. Default: empty, the top of a file.
            %
            %   Name-value arguments:
            %     FileOmitsFunctionEnds  Logical scalar. Whether the functions of the
            %                            file omit their end. MATLAB requires all or
            %                            none of them to have one. Default: false.
            %
            %   Returns:
            %     statements  Row vector of omal.SourceStatement in source order,
            %                 empty when source holds no statement.
            %
            %   Example:
            %       statements = omal.MatlabLexicalScanner.splitStatements("x = 1; y = 2;");
            %       [statements.Text]   % ["x = 1" "y = 2"]
            arguments (Input)
                source (1, 1) string
                blocks (1, :) string = strings(1, 0)
                options.FileOmitsFunctionEnds (1, 1) logical = false
            end
            arguments (Output)
                statements (1, :) omal.SourceStatement
            end

            % Work with code units so every reported offset maps to the source. Line endings
            % are read as LF or CR LF; statement text keeps the source's code units.
            original = char(source);
            text = omal.MatlabLexicalScanner.lineBreaks(original);
            statements = omal.SourceStatement.empty;
            [opens, closes] = omal.MatlabLexicalScanner.blockCommentLines(text);
            classes = omal.MatlabLexicalScanner.characterClasses(text);
            index = 1;
            attached = false;

            % Read one statement per pass in the syntax its first characters select.
            while true
                index = omal.MatlabLexicalScanner.statementStart(text, index, opens, closes);
                if index > numel(text), break, end
                commands = omal.MatlabLexicalScanner.readsCommands(blocks);
                argumentStart = 0;
                bodyStart = 0;
                if commands
                    bodyStart = omal.MatlabLexicalScanner.headerBody(text, index, opens, closes, classes);
                    if bodyStart == 0
                        argumentStart = omal.MatlabLexicalScanner.commandArguments(text, index);
                    end
                end
                if attached
                    % A body attached to its header cannot use command syntax, so "x -1" subtracts.
                    argumentStart = 0;
                end
                if bodyStart > 0
                    % Read only the header of a control statement; its body is the next statement.
                    [buffer, offsets] = omal.MatlabLexicalScanner.expressionEnd( ...
                        text(1:bodyStart - 1), index, opens(1:bodyStart - 1), closes(1:bodyStart - 1));
                    stop = offsets(find(~isspace(buffer), 1, "last"));
                    next = bodyStart;
                    terminated = false;
                elseif argumentStart > 0
                    [buffer, offsets, stop, next, terminated] = omal.MatlabLexicalScanner.commandEnd( ...
                        text, index, argumentStart, opens, closes);
                else
                    [buffer, offsets, stop, next, terminated] = omal.MatlabLexicalScanner.expressionEnd( ...
                        text, index, opens, closes);
                end

                % Trim the statement text; it starts at code, so only its end can hold white space.
                last = find(~isspace(buffer), 1, "last");
                breaks = buffer == newline | buffer == char(13);
                buffer(breaks) = original(offsets(breaks));
                commandStart = 0;
                if argumentStart > 0, commandStart = argumentStart - index + 1; end
                code = string(buffer(1:last));
                [after, ended] = omal.MatlabLexicalScanner.nextBlocks( ...
                    blocks, code, FileOmitsFunctionEnds=options.FileOmitsFunctionEnds);
                if ended
                    % A function statement that ends the function before it stands at the top of the file.
                    blocks = strings(1, 0);
                end
                statement = omal.SourceStatement(code, ...
                    omal.SourceSpan(index, stop), offsets(1:last), blocks, commandStart, terminated, ...
                    attached, options.FileOmitsFunctionEnds);

                statements(end + 1) = statement; %#ok<AGROW>
                blocks = after;
                % The next statement is attached when the body follows the header directly.
                attached = bodyStart > 0 && bodyStart == stop + 1;
                index = next;
            end
        end

        function [blocks, ended] = nextBlocks(blocks, text, options)
            % nextBlocks Return the blocks open after a statement.
            %   [blocks, ended] = nextBlocks(blocks, text, Name=Value) opens or
            %   closes a block only where MATLAB does, so "properties(obj)" in a
            %   function body opens none.
            %
            %   Arguments:
            %     blocks  String row vector. Kinds of the blocks open before the
            %             statement, outermost first. A function is "function" while
            %             arguments blocks may still open in it, and "function-body"
            %             from its first other statement on.
            %     text    String scalar. Text of one statement, without comments.
            %
            %   Name-value arguments:
            %     FileOmitsFunctionEnds  Logical scalar. Whether the functions of the
            %                            file omit their end. Default: false.
            %
            %   Returns:
            %     blocks  String row vector. Kinds of the blocks open after it.
            %     ended   Logical scalar. Whether the statement is a function
            %             statement that ends the function before it, which happens
            %             only when FileOmitsFunctionEnds is true.
            %
            %   Example:
            %       omal.MatlabLexicalScanner.nextBlocks("function-body", "if x")
            %       % ["function-body" "if"]
            arguments (Input)
                blocks (1, :) string
                text (1, 1) string
                options.FileOmitsFunctionEnds (1, 1) logical = false
            end
            arguments (Output)
                blocks (1, :) string
                ended (1, 1) logical
            end
            ended = false;
            code = strtrim(text);
            keyword = string(regexp(code, '^[A-Za-z]\w*', 'match', 'once'));
            top = "";
            if ~isempty(blocks), top = blocks(end); end

            % Arguments blocks may open only before the first other statement of a function.
            if top == "function"
                if keyword == "arguments" && ~isempty(regexp(code, '^arguments\s*(\(.*\))?$', 'once'))
                    blocks(end + 1) = "arguments";
                    return
                end
                blocks(end) = "function-body";
                top = "function-body";
            end
            if options.FileOmitsFunctionEnds && keyword == "function" && isequal(blocks, "function-body")
                % Without end, the next function ends the one before it.
                blocks = "function";
                ended = true;
                return
            end
            if code == "end"
                if ~isempty(blocks), blocks(end) = []; end
                return
            end

            % Open the block that the innermost context allows for this keyword.
            opened = "";
            if top == ""
                % The top of a script runs statements, so control blocks open there as in a function body.
                if any(keyword == ["classdef", "function", "if", "for", "parfor", "while", "switch", "try", "spmd"])
                    opened = keyword;
                end
            elseif top == "classdef"
                if any(keyword == ["methods", "properties", "events", "enumeration"]), opened = keyword; end
            elseif top == "methods"
                if keyword == "function", opened = keyword; end
            elseif omal.MatlabLexicalScanner.readsCommands(blocks)
                if any(keyword == ["function", "if", "for", "parfor", "while", "switch", "try", "spmd"])
                    opened = keyword;
                end
            end
            if opened ~= "", blocks(end + 1) = opened; end
        end

        function tokens = tokenizeText(text)
            % tokenizeText Split an expression or argument list into tokens.
            %   tokens = tokenizeText(text) reads text in function syntax. Comments
            %   and continuations count as white space. For a whole statement, which
            %   may use command syntax, use SourceStatement.tokens instead.
            %
            %   Arguments:
            %     text  String scalar or character vector. MATLAB code, not a file
            %           name. It must not contain a statement in command syntax.
            %
            %   Returns:
            %     tokens  Scalar struct of four row vectors, one element per token:
            %       Kind     "identifier", "number", "characters", "string",
            %                "transpose", "newline", "unterminated" for quoted text
            %                without its closing quote, or the punctuation itself,
            %                such as "(" or "=="
            %       Start    Position of the first code unit in text
            %       Stop     Position of the last code unit in text
            %       Partner  Index of the matching bracket, or 0
            %
            %   Example:
            %       tokens = omal.MatlabLexicalScanner.tokenizeText("x = a(1)'");
            %       tokens.Kind   % ["identifier" "=" "identifier" "(" "number" ")" "transpose"]
            arguments (Input)
                text (1, 1) string
            end
            arguments (Output)
                tokens (1, 1) struct
            end
            tokens = omal.MatlabLexicalScanner.scanTokens(text, 0, false(1, 0));
        end

        function indices = topLevelTokens(tokens, first, last, kind)
            % topLevelTokens Find tokens of one kind outside nested brackets.
            %   indices = topLevelTokens(tokens, first, last, kind) skips each bracket
            %   pair as a whole. An unmatched opening bracket ends the search.
            %
            %   Arguments:
            %     tokens  Scalar struct from tokenizeText or SourceStatement.tokens.
            %     first   Numeric scalar. Index of the first token to search.
            %     last    Numeric scalar. Index of the last token to search.
            %     kind    String scalar. Token kind to find, such as ",".
            %
            %   Returns:
            %     indices  Numeric row vector. Indices of the tokens found.
            %
            %   Example:
            %       tokens = omal.MatlabLexicalScanner.tokenizeText("a, f(b, c), d");
            %       omal.MatlabLexicalScanner.topLevelTokens(tokens, 1, numel(tokens.Kind), ",")
            %       % [2 9]
            arguments (Input)
                tokens (1, 1) struct
                first (1, 1) double
                last (1, 1) double
                kind (1, 1) string
            end
            arguments (Output)
                indices (1, :) double
            end
            indices = zeros(1, 0);
            index = first;
            while index <= last
                if any(tokens.Kind(index) == ["(", "[", "{"])
                    if tokens.Partner(index) == 0, return, end
                    index = tokens.Partner(index);
                elseif tokens.Kind(index) == kind
                    indices(end + 1) = index; %#ok<AGROW>
                end
                index = index + 1;
            end
        end
    end

    methods (Static, Access = {?omal.MatlabLexicalScanner, ?omal.SourceStatement})
        function tokens = scanTokens(text, commandStart, continuations)
            % scanTokens Split text into tokens, reading command arguments from COMMANDSTART.
            %   Text before COMMANDSTART, or all of TEXT when it is 0, is read as
            %   tokenizeText describes. After it, each command argument is one token:
            %     - White space outside brackets and quoted text separates arguments.
            %     - A single quote outside brackets opens quoted text.
            %     - A position marked in CONTINUATIONS stands for a continuation: it
            %       ends the argument and returns the bracket depth to zero.
            arguments (Input)
                text (1, 1) string
                commandStart (1, 1) double
                continuations (1, :) logical
            end
            arguments (Output)
                tokens (1, 1) struct
            end

            % Every line ending is read as LF or CR LF; the replacement keeps every offset.
            code = omal.MatlabLexicalScanner.lineBreaks(char(text));
            count = numel(code);
            if commandStart > 0, count = commandStart - 1; end
            % Tokens are read only from the text before the command arguments.
            prefix = code(1:count);
            kinds = strings(1, count);
            starts = zeros(1, count);
            stops = zeros(1, count);
            total = 0;
            position = 1;
            classes = omal.MatlabLexicalScanner.characterClasses(prefix);
            [opens, closes] = omal.MatlabLexicalScanner.blockCommentLines(prefix);

            % Read one token per pass; white space, comments, and continuations produce none.
            % A keyword that starts a statement is not an operand, so a quote right after it
            % opens text, and neither is the parameter list of an anonymous function, as in @()'a'.
            % A statement starts at the start of the text, after a separator or line break
            % outside brackets, and at the body that a control header has on its own line.
            previous = "";
            previousStop = 0;
            parameters = false(1, 0);
            statementStart = true;
            bodyStart = 0;
            while true
                [kind, first, last] = omal.MatlabLexicalScanner.nextToken( ...
                    prefix, position, opens, closes, classes, previous, previousStop);
                if kind == "", break, end
                total = total + 1;
                kinds(total) = kind;
                starts(total) = first;
                stops(total) = last;
                previous = kind;
                previousStop = last;
                if (statementStart || first == bodyStart) && kind == "identifier" && ...
                        any(strcmp(prefix(first:last), omal.MatlabLexicalScanner.Keywords))
                    % The keyword starts its statement whether or not a body follows on its line;
                    % headerBody is 0 for a header without one and for a keyword that is no header.
                    previous = "";
                    bodyStart = omal.MatlabLexicalScanner.headerBody(prefix, first, opens, closes, classes);
                end
                if any(kind == ["(", "[", "{"])
                    parameters(end + 1) = kind == "(" && total > 1 && kinds(total - 1) == "@"; %#ok<AGROW>
                elseif any(kind == [")", "]", "}"]) && ~isempty(parameters)
                    if parameters(end), previous = ""; end
                    parameters(end) = [];
                end
                statementStart = isempty(parameters) && any(kind == [";", ",", "newline"]);
                position = last + 1;
            end
            kinds = kinds(1:total);
            starts = starts(1:total);
            stops = stops(1:total);
            if commandStart > 0
                [first, last] = omal.MatlabLexicalScanner.commandArgumentRanges( ...
                    code, commandStart, continuations);
                kinds = [kinds repmat("command-argument", size(first))];
                starts = [starts first];
                stops = [stops last];
                total = numel(kinds);
            end

            % Pair brackets. A closing bracket that does not match the innermost opening one
            % stays unpaired and leaves every bracket still open unpaired, so no later closing
            % bracket can pair across it.
            partners = zeros(1, total);
            open = zeros(1, 0);
            for index = 1:total
                switch kinds(index)
                    case {"(", "[", "{"}
                        open(end + 1) = index; %#ok<AGROW>
                    case {")", "]", "}"}
                        if ~isempty(open) && kinds(open(end)) == ...
                                replace(kinds(index), [")", "]", "}"], ["(", "[", "{"])
                            partners(open(end)) = index;
                            partners(index) = open(end);
                            open(end) = [];
                        else
                            open = zeros(1, 0);
                        end
                end
            end
            tokens = struct("Kind", kinds, "Start", starts, "Stop", stops, "Partner", partners);
        end

        function [first, last] = commandArgumentRanges(code, commandStart, continuations)
            % commandArgumentRanges Locate the command arguments of CODE from COMMANDSTART.
            arguments (Input)
                code char
                commandStart (1, 1) double
                continuations (1, :) logical
            end
            arguments (Output)
                first (1, :) double
                last (1, :) double
            end
            first = zeros(1, 0);
            last = zeros(1, 0);
            count = numel(code);
            start = 0;
            depth = 0;
            quoted = false;
            position = commandStart;
            while position <= count
                character = code(position);
                if quoted
                    % A doubled quote stays inside quoted text; a single one closes it.
                    if character == ''''
                        if position < count && code(position + 1) == ''''
                            position = position + 1;
                        else
                            quoted = false;
                        end
                    end
                elseif (position <= numel(continuations) && continuations(position)) || ...
                        (isspace(character) && depth == 0)
                    % A separator ends the argument; a continuation also resets the depth.
                    if position <= numel(continuations) && continuations(position), depth = 0; end
                    if start > 0
                        first(end + 1) = start; %#ok<AGROW>
                        last(end + 1) = position - 1; %#ok<AGROW>
                        start = 0;
                    end
                    position = position + 1;
                    continue
                elseif character == '''' && depth == 0
                    quoted = true;
                elseif any(character == '([{')
                    depth = depth + 1;
                elseif any(character == ')]}')
                    depth = depth - 1;
                end
                if start == 0, start = position; end
                position = position + 1;
            end
            if start > 0
                first(end + 1) = start;
                last(end + 1) = count;
            end
        end
    end

    methods (Static, Access = private)
        function [opens, closes] = blockCommentLines(text)
            % blockCommentLines Mark the first code unit of each line that opens or closes a block comment.
            %   A line is a block comment delimiter only when it holds %{ or %} and
            %   nothing else except horizontal white space, as MATLAB reads it; a
            %   delimiter that shares its line with other text is a line comment.
            %   OPENS and CLOSES are logical rows as long as TEXT.
            arguments (Input)
                text char
            end
            arguments (Output)
                opens (1, :) logical
                closes (1, :) logical
            end
            opens = false(1, numel(text));
            closes = opens;
            opens(regexp(text, '(?m)^[ \t]*%\{[ \t]*\r?$', 'start')) = true;
            closes(regexp(text, '(?m)^[ \t]*%\}[ \t]*\r?$', 'start')) = true;
        end

        function next = blockCommentEnd(text, index, opens, closes)
            % blockCommentEnd Return the code unit after the line that closes the block comment opened at INDEX.
            %   Block comments nest: each opening line inside the comment needs its
            %   own closing line. The closing line's line break belongs to the
            %   comment, so a continued statement resumes on the next code line. An
            %   unclosed comment runs to the end of TEXT.
            arguments (Input)
                text char
                index (1, 1) double
                opens (1, :) logical
                closes (1, :) logical
            end
            arguments (Output)
                next (1, 1) double
            end
            % Walk whole lines from the opening line, counting nested delimiters.
            breaks = find(text == newline);
            line = find(breaks >= index, 1);
            depth = 0;
            next = index;
            while next <= numel(text)
                depth = depth + opens(next) - closes(next);
                if isempty(line) || line > numel(breaks)
                    next = numel(text) + 1;
                    return
                end
                next = breaks(line) + 1;
                line = line + 1;
                if depth == 0, return, end
            end
        end
    end

    methods (Static, Access = private)
        function result = readsCommands(blocks)
            % readsCommands Tell whether a statement inside BLOCKS may use command syntax.
            %   The top of a file, a function body, and the control blocks inside it
            %   execute statements; class blocks and declaration blocks do not.
            arguments (Input)
                blocks (1, :) string
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = isempty(blocks) || any(blocks(end) == ["function", "function-body", ...
                "if", "for", "parfor", "while", "switch", "try", "spmd"]);
        end

        function index = statementStart(text, index, opens, closes)
            % statementStart Skip white space, separators, comments, and empty continuations before a statement.
            arguments (Input)
                text char
                index (1, 1) double
                opens (1, :) logical
                closes (1, :) logical
            end
            arguments (Output)
                index (1, 1) double
            end
            count = numel(text);
            while index <= count
                character = text(index);
                if opens(index)
                    index = omal.MatlabLexicalScanner.blockCommentEnd(text, index, opens, closes);
                elseif isspace(character) || character == ';' || character == ','
                    index = index + 1;
                elseif character == '%' || (character == '.' && index + 2 <= count && all(text(index + 1:index + 2) == '.'))
                    % A line comment or a continuation with nothing before it holds no code.
                    while index <= count && text(index) ~= newline
                        index = index + 1;
                    end
                else
                    return
                end
            end
        end

        function argumentStart = commandArguments(text, index)
            % commandArguments Return where command arguments start for the statement at INDEX, or 0.
            %   A command starts with a name that is not a keyword, then horizontal
            %   white space, then a character that cannot continue an expression:
            %     - "(", ")", "=", an ellipsis, or the end of the statement after the
            %       name selects function syntax.
            %     - Before ".name" or "{", an equals sign later on the line, outside
            %       quotes and brackets, selects function syntax.
            %     - An operator that depends on white space selects function syntax
            %       when white space and more code follow it, as in "x - 1"; "x -1"
            %       and "x -" are commands.
            arguments (Input)
                text char
                index (1, 1) double
            end
            arguments (Output)
                argumentStart (1, 1) double
            end
            argumentStart = 0;
            count = numel(text);
            letter = @(c) (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
            if ~letter(text(index)), return, end

            % Read the first name and reject keywords.
            last = index;
            while last < count && (letter(text(last + 1)) || text(last + 1) == '_' || ...
                    (text(last + 1) >= '0' && text(last + 1) <= '9'))
                last = last + 1;
            end
            if any(strcmp(text(index:last), omal.MatlabLexicalScanner.Keywords)), return, end
            position = last + 1;
            if position > count || ~any(text(position) == [' ', char(9)]), return, end
            while position <= count && any(text(position) == [' ', char(9)])
                position = position + 1;
            end

            % Characters that end the statement or continue an expression select function syntax.
            if position > count, return, end
            character = text(position);
            following = char(0);
            if position < count, following = text(position + 1); end
            if any(character == [newline, char(13), '%', ',', ';', '(', ')']) || ...
                    (character == '=' && following ~= '=') || ...
                    (position + 2 <= count && all(text(position:position + 2) == '...'))
                return
            end
            if character == '{' || (character == '.' && (letter(following) || any(following == [' ', char(9)])))
                if omal.MatlabLexicalScanner.equalsAhead(text, position), return, end
                argumentStart = position;
                return
            end

            % An operator followed by white space and more code on the line is binary.
            operators = ["&&", "||", "==", "~=", "<=", ">=", ".*", "./", ".\", ".^", ...
                "+", "-", "*", "/", "\", "^", "&", "|", "<", ">", ":"];
            for operator = operators
                width = strlength(operator);
                if position + width - 1 <= count && strcmp(text(position:position + width - 1), operator)
                    after = position + width;
                    if after <= count && any(text(after) == [' ', char(9)])
                        while after <= count && any(text(after) == [' ', char(9)])
                            after = after + 1;
                        end
                        if after <= count && ~any(text(after) == [newline, char(13), '%', ',', ';'])
                            return
                        end
                    end
                    break
                end
            end
            argumentStart = position;
        end

        function found = equalsAhead(text, position)
            % equalsAhead Tell whether an equals sign follows on the line outside quotes and brackets.
            %   Any quote outside quoted text opens text of its own kind here, even
            %   where an expression would read a transpose, and a doubled quote stays
            %   inside the text. The search ends at a line break, a comment, a
            %   continuation, or a separator outside brackets.
            arguments (Input)
                text char
                position (1, 1) double
            end
            arguments (Output)
                found (1, 1) logical
            end
            found = false;
            count = numel(text);
            quote = char(0);
            depth = 0;
            while position <= count
                character = text(position);
                if quote ~= char(0)
                    if any(character == [newline, char(13)]), return, end
                    if character == quote
                        if position < count && text(position + 1) == quote
                            position = position + 2;
                            continue
                        end
                        quote = char(0);
                    end
                elseif any(character == [newline, char(13), '%']) || ...
                        (position + 2 <= count && all(text(position:position + 2) == '...')) || ...
                        (any(character == ',;') && depth <= 0)
                    return
                elseif any(character == '''"')
                    quote = character;
                elseif any(character == '([{')
                    depth = depth + 1;
                elseif any(character == ')]}')
                    depth = depth - 1;
                elseif character == '=' && depth <= 0
                    found = true;
                    return
                end
                position = position + 1;
            end
        end

        function [buffer, offsets, stop, next, terminated] = commandEnd(text, index, argumentStart, opens, closes)
            % commandEnd Read a command statement from INDEX whose arguments start at ARGUMENTSTART.
            %   Outside quoted text:
            %     - Brackets of every kind count one depth up or down.
            %     - A single quote at depth zero opens quoted text, even in the
            %       middle of an argument. A double quote is an ordinary character.
            %     - A line break, a semicolon at any depth, or a comma at depth zero
            %       ends the statement, and a percent sign starts a line comment.
            %     - An ellipsis continues on the next line, with depth zero again.
            %   Inside quoted text a doubled quote is one quote, and every other
            %   character is argument text.
            arguments (Input)
                text char
                index (1, 1) double
                argumentStart (1, 1) double
                opens (1, :) logical
                closes (1, :) logical
            end
            arguments (Output)
                buffer char
                offsets (1, :) double
                stop (1, 1) double
                next (1, 1) double
                terminated (1, 1) logical
            end
            count = numel(text);
            terminated = false;
            buffer = text(index:argumentStart - 1);
            offsets = index:argumentStart - 1;
            position = argumentStart;
            depth = 0;
            quoted = false;
            while position <= count
                if opens(position) && ~quoted
                    position = omal.MatlabLexicalScanner.blockCommentEnd(text, position, opens, closes);
                    continue
                end
                character = text(position);
                if character == newline
                    % A line break ends the statement, also inside unterminated quoted text.
                    stop = position - 1;
                    if stop >= 1 && text(stop) == char(13), stop = stop - 1; end
                    next = position + 1;
                    return
                end
                if quoted
                    if character == ''''
                        if position < count && text(position + 1) == ''''
                            buffer = [buffer ''''''];  %#ok<AGROW>
                            offsets = [offsets position position + 1]; %#ok<AGROW>
                            position = position + 2;
                            continue
                        end
                        quoted = false;
                    end
                elseif character == '%'
                    while position <= count && text(position) ~= newline
                        position = position + 1;
                    end
                    continue
                elseif character == '.' && position + 2 <= count && all(text(position + 1:position + 2) == '.')
                    % Read the continuation as one space and resume counting brackets from zero.
                    buffer = [buffer ' ']; %#ok<AGROW>
                    offsets(end + 1) = position; %#ok<AGROW>
                    while position <= count && text(position) ~= newline
                        position = position + 1;
                    end
                    position = position + 1;
                    depth = 0;
                    continue
                elseif character == ';' || (character == ',' && depth == 0)
                    stop = position;
                    next = position + 1;
                    terminated = true;
                    return
                elseif character == '''' && depth == 0
                    quoted = true;
                elseif any(character == '([{')
                    depth = depth + 1;
                elseif any(character == ')]}')
                    depth = depth - 1;
                end
                buffer = [buffer character]; %#ok<AGROW>
                offsets(end + 1) = position; %#ok<AGROW>
                position = position + 1;
            end
            stop = count;
            next = count + 1;
        end

        function bodyStart = headerBody(text, index, opens, closes, classes)
            % headerBody Find where the body of a control statement starts on its header's line.
            %   INDEX is the start of a statement. BODYSTART is the offset of a body
            %   that follows its control header without a separator, or 0 when there
            %   is none. CLASSES comes from characterClasses(TEXT).
            %
            %   The header ends by its keyword:
            %     else, otherwise, try   After the keyword.
            %     catch                  After one identifier that stands alone before
            %                            the end of the statement; any other text is
            %                            the body.
            %     spmd                   After an optional parenthesized argument list.
            %     switch                 Before case or otherwise.
            %     if, elseif, while,     Where headerEnd ends the condition.
            %     for, parfor
            %     case                   At its separator, since MATLAB rejects a body
            %                            without one.
            %   These rules follow R2023a and R2026b. Source that MATLAB rejects is
            %   not considered.
            arguments (Input)
                text char
                index (1, 1) double
                opens (1, :) logical
                closes (1, :) logical
                classes (1, 1) struct
            end
            arguments (Output)
                bodyStart (1, 1) double
            end
            bodyStart = 0;
            keyword = regexp(text(index:min(numel(text), index + 9)), ...
                '^(else|otherwise|try|catch|spmd|switch|if|elseif|while|for|parfor)(?!\w)', 'match', 'once');
            if isempty(keyword), return, end
            position = index + numel(keyword);
            stop = position - 1;
            switch keyword
                case {'else', 'otherwise', 'try'}
                    [kind, first] = omal.MatlabLexicalScanner.nextToken(text, position, opens, closes, classes, "", stop);
                    if ~omal.MatlabLexicalScanner.endsHeader(kind), bodyStart = first; end
                case 'catch'
                    [kind, first, last] = omal.MatlabLexicalScanner.nextToken(text, position, opens, closes, classes, "", stop);
                    if omal.MatlabLexicalScanner.endsHeader(kind), return, end
                    if kind ~= "identifier"
                        bodyStart = first;
                        return
                    end
                    after = omal.MatlabLexicalScanner.nextToken(text, last + 1, opens, closes, classes, kind, last);
                    if ~omal.MatlabLexicalScanner.endsHeader(after), bodyStart = first; end
                case 'spmd'
                    [kind, first] = omal.MatlabLexicalScanner.nextToken(text, position, opens, closes, classes, "", stop);
                    if omal.MatlabLexicalScanner.endsHeader(kind), return, end
                    if kind == "("
                        position = omal.MatlabLexicalScanner.headerEnd(text, first, opens, closes, classes, true);
                        if position == 0, return, end
                        [kind, first] = omal.MatlabLexicalScanner.nextToken(text, position, opens, closes, classes, ")", position - 1);
                        if omal.MatlabLexicalScanner.endsHeader(kind), return, end
                    end
                    bodyStart = first;
                case 'switch'
                    bodyStart = omal.MatlabLexicalScanner.headerEnd(text, position, opens, closes, classes, false);
                otherwise
                    bodyStart = omal.MatlabLexicalScanner.headerEnd(text, position, opens, closes, classes, false);
            end
        end

        function result = endsHeader(kind)
            % endsHeader Tell whether a token of KIND outside brackets ends a control header's statement.
            arguments (Input)
                kind (1, 1) string
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = any(kind == ["", "newline", ",", ";", "unterminated"]);
        end

        function bodyStart = headerEnd(text, position, opens, closes, classes, group)
            % headerEnd Read a control header expression and return where a same-line body starts.
            %   POSITION follows the keyword, which is not an operand, so a quote
            %   there opens text. BODYSTART is 0 when the header ends at a separator,
            %   a line break, or the end of TEXT. With GROUP, POSITION is an opening
            %   parenthesis and BODYSTART is the position after its match.
            %
            %   After an operand outside brackets, the next token decides, with or
            %   without white space before it:
            %     - A binary operator, member dot, or transpose continues the header.
            %     - An identifier, number, quoted text, "[", unary "~", or shell
            %       escape "!" starts the body.
            %     - "(", "{", or "@" continues the header after a name, a dynamic
            %       field s.(f), or an index into one, as in f@Super(obj). After any
            %       other operand it starts the body.
            arguments (Input)
                text char
                position (1, 1) double
                opens (1, :) logical
                closes (1, :) logical
                classes (1, 1) struct
                group (1, 1) logical
            end
            arguments (Output)
                bodyStart (1, 1) double
            end
            depth = 0;
            last = "";
            indexes = false(1, 0);
            parameters = false(1, 0);
            previous = "";
            previousStop = position - 1;
            bodyStart = 0;
            while true
                [kind, first, stop] = omal.MatlabLexicalScanner.nextToken( ...
                    text, position, opens, closes, classes, previous, previousStop);
                if kind == "" || kind == "unterminated" || ...
                        (depth == 0 && omal.MatlabLexicalScanner.endsHeader(kind))
                    return
                end

                % Decide whether a token after an operand starts the body.
                if depth == 0 && last ~= ""
                    starts = any(kind == ["identifier", "number", "characters", "string", "!", "[", "~"]) || ...
                        (last ~= "indexable" && any(kind == ["(", "{", "@"]));
                    if starts
                        bodyStart = first;
                        return
                    end
                end

                % Remember whether the token ends an operand and whether it can be indexed.
                switch kind
                    case "identifier"
                        last = "indexable";
                    case {"number", "characters", "string", "transpose"}
                        last = "operand";
                    case {"(", "[", "{"}
                        depth = depth + 1;
                        indexes(end + 1) = kind ~= "[" && (last == "indexable" || (kind == "(" && previous == ".")); %#ok<AGROW>
                        parameters(end + 1) = kind == "(" && previous == "@"; %#ok<AGROW>
                        last = "";
                    case {")", "]", "}"}
                        depth = depth - 1;
                        last = "operand";
                        if ~isempty(indexes)
                            if indexes(end), last = "indexable"; end
                            % The parameter list of an anonymous function is followed by its body.
                            if parameters(end), last = ""; kind = ""; end
                            indexes(end) = [];
                            parameters(end) = [];
                        end
                        if group && depth == 0
                            bodyStart = stop + 1;
                            return
                        end
                    case "newline"
                        % A line break inside brackets separates rows and keeps the last operand.
                    otherwise
                        last = "";
                end
                previous = kind;
                previousStop = stop;
                position = stop + 1;
            end
        end

        function [buffer, offsets, stop, next, terminated] = expressionEnd(text, index, opens, closes)
            % expressionEnd Read a statement in function syntax from INDEX to its end.
            %   Quoted text, line comments, block comments, and continuations are
            %   recognized; a semicolon, comma, or line break outside brackets and
            %   quoted text ends the statement. A comma or semicolon stays in the
            %   span, so a setting inserted after the statement follows it.
            arguments (Input)
                text char
                index (1, 1) double
                opens (1, :) logical
                closes (1, :) logical
            end
            arguments (Output)
                buffer char
                offsets (1, :) double
                stop (1, 1) double
                next (1, 1) double
                terminated (1, 1) logical
            end
            count = numel(text);
            terminated = false;
            buffer = '';
            offsets = zeros(1, 0);
            parenDepth = 0;
            bracketDepth = 0;
            braceDepth = 0;
            inCharacterVector = false;
            inString = false;
            % A keyword that starts the statement is not an operand, so a quote right after it opens text.
            % Neither is the parameter list of an anonymous function, so @()'a' holds text.
            keywordQuote = omal.MatlabLexicalScanner.afterKeyword(text, index);
            parameterQuote = 0;
            parameters = false(1, 0);
            while index <= count
                % Skip a block comment, which only a line holding nothing but its opening starts.
                if opens(index) && ~inCharacterVector && ~inString
                    index = omal.MatlabLexicalScanner.blockCommentEnd(text, index, opens, closes);
                    continue
                end
                character = text(index);
                nextCharacter = char(0);
                if index < count
                    nextCharacter = text(index + 1);
                end

                % An ellipsis continues the statement: MATLAB ignores the rest of its line,
                % including any text after it, and reads the ellipsis as one space.
                % After an integer's digits, the first dot is its decimal point instead.
                if ~inCharacterVector && ~inString && character == '.' && ...
                        index + 2 <= count && all(text(index + 1:index + 2) == '.') && ...
                        ~omal.MatlabLexicalScanner.dotEndsNumber(text, index)
                    buffer = [buffer ' ']; %#ok<AGROW>
                    offsets(end + 1) = index; %#ok<AGROW>
                    while index <= count && text(index) ~= newline
                        index = index + 1;
                    end
                    index = index + 1;
                    continue
                end

                % Ignore line comments while allowing the newline to finish code. A %{ or %}
                % that shares its line with other text also starts a line comment.
                if ~inCharacterVector && ~inString && character == '%'
                    while index <= count && text(index) ~= newline
                        index = index + 1;
                    end
                    continue
                end

                % Respect MATLAB's doubled quote escaping in both text forms.
                if character == '''' && ~inString
                    if inCharacterVector && nextCharacter == ''''
                        buffer = [buffer '''''']; %#ok<AGROW>
                        offsets = [offsets index index + 1]; %#ok<AGROW>
                        index = index + 2;
                        continue
                    end
                    % Adjacent expression-ending characters distinguish transpose from text.
                    isTranspose = ~inCharacterVector && index ~= keywordQuote && index ~= parameterQuote && ...
                        ~omal.MatlabLexicalScanner.opensQuotedText(text, index);
                    if ~isTranspose, inCharacterVector = ~inCharacterVector; end
                elseif character == '"' && ~inCharacterVector
                    if inString && nextCharacter == '"'
                        buffer = [buffer '""']; %#ok<AGROW>
                        offsets = [offsets index index + 1]; %#ok<AGROW>
                        index = index + 2;
                        continue
                    end
                    inString = ~inString;
                end

                % Count delimiters only outside quoted text.
                if ~inCharacterVector && ~inString
                    switch character
                        case '('
                            parenDepth = parenDepth + 1;
                            code = buffer(find(~isspace(buffer), 1, "last"));
                            parameters(end + 1) = ~isempty(code) && code == '@'; %#ok<AGROW>
                        case ')'
                            parenDepth = max(parenDepth - 1, 0);
                            if ~isempty(parameters)
                                if parameters(end), parameterQuote = index + 1; end
                                parameters(end) = [];
                            end
                        case '['
                            bracketDepth = bracketDepth + 1;
                        case ']'
                            bracketDepth = max(bracketDepth - 1, 0);
                        case '{'
                            braceDepth = braceDepth + 1;
                        case '}'
                            braceDepth = max(braceDepth - 1, 0);
                    end
                end
                topLevel = ~inCharacterVector && ~inString && ...
                    parenDepth == 0 && bracketDepth == 0 && braceDepth == 0;

                % A top-level semicolon or comma always completes the current statement.
                if (character == ';' || character == ',') && topLevel
                    stop = index;
                    next = index + 1;
                    terminated = true;
                    return
                end

                % A top-level newline completes a statement. The CR of a CRLF line ending
                % belongs to the line break, so a setting inserted at the end of the line
                % stays outside this span.
                if character == newline && topLevel
                    stop = index - 1;
                    if stop >= 1 && text(stop) == char(13), stop = stop - 1; end
                    next = index + 1;
                    return
                end

                buffer = [buffer character]; %#ok<AGROW>
                offsets(end + 1) = index; %#ok<AGROW>
                index = index + 1;
            end

            % The end of the text ends the last statement, as after a final end without a line break.
            stop = count;
            next = count + 1;
        end

        function code = lineBreaks(code)
            % lineBreaks Write every line ending of CODE as LF or CR LF, as MATLAB reads them.
            %   MATLAB ends a line at LF, CR, VT, or FF, and reads CR LF and LF CR,
            %   paired from the left, as one line ending. A pair becomes CR LF, whose
            %   CR the readers skip as white space before the line break, and every
            %   other ending becomes LF. Each code unit is replaced by one, so no
            %   offset changes.
            arguments (Input)
                code char
            end
            arguments (Output)
                code char
            end
            ends = find(code >= char(10) & code <= char(13));
            paired = 0;
            for index = ends
                if index == paired, continue, end
                following = char(0);
                if index < numel(code), following = code(index + 1); end
                if (code(index) == char(13) && following == newline) || ...
                        (code(index) == newline && following == char(13))
                    code(index:index + 1) = [char(13) newline];
                    paired = index + 1;
                else
                    code(index) = newline;
                end
            end
        end

        function classes = characterClasses(code)
            % characterClasses Classify the code units of CODE once for nextToken.
            arguments (Input)
                code char
            end
            arguments (Output)
                classes (1, 1) struct
            end
            digits = code >= '0' & code <= '9';
            letters = (code >= 'a' & code <= 'z') | (code >= 'A' & code <= 'Z');
            classes = struct("Digits", digits, "Letters", letters, "WordUnits", letters | digits | code == '_');
        end

        function [kind, first, last] = nextToken(code, position, opens, closes, classes, previous, previousStop)
            % nextToken Read the token that starts at or after POSITION.
            %   White space, comments, and continuations before the token are skipped.
            %   Only this function recognizes them between tokens, for tokenizeText
            %   and for control headers alike:
            %     - A line comment ends before its line break, a "newline" token.
            %     - A continuation consumes the rest of its line and its line break.
            %   KIND is a kind of tokenizeText, or "" at the end of CODE. PREVIOUS and
            %   PREVIOUSSTOP describe the token before, which decides whether a single
            %   quote is a transpose. CLASSES comes from characterClasses(CODE).
            arguments (Input)
                code char
                position (1, 1) double
                opens (1, :) logical
                closes (1, :) logical
                classes (1, 1) struct
                previous (1, 1) string
                previousStop (1, 1) double
            end
            arguments (Output)
                kind (1, 1) string
                first (1, 1) double
                last (1, 1) double
            end
            count = numel(code);

            % Skip white space, comments, and continuations before the token.
            while position <= count
                character = code(position);
                if opens(position)
                    position = omal.MatlabLexicalScanner.blockCommentEnd(code, position, opens, closes);
                elseif character == newline
                    break
                elseif character == ' ' || character == char(9) || character == char(13) || isspace(character)
                    position = position + 1;
                elseif character == '%'
                    while position <= count && code(position) ~= newline
                        position = position + 1;
                    end
                elseif character == '.' && position + 2 <= count && code(position + 1) == '.' && code(position + 2) == '.'
                    while position <= count && code(position) ~= newline
                        position = position + 1;
                    end
                    position = position + 1;
                else
                    break
                end
            end
            first = position;
            last = position;
            if position > count
                kind = "";
                return
            end

            % Classify the token at POSITION.
            character = code(position);
            if character == newline
                kind = "newline";
            elseif character == '"' || (character == '''' && ~(previousStop == position - 1 && any(previous == ...
                    ["identifier", "number", ")", "]", "}", "characters", "string", "transpose", "."])))
                % Quoted text ends at the first quote that is not doubled.
                kind = "unterminated";
                last = count;
                scan = position + 1;
                while scan <= count
                    if code(scan) == character
                        if scan < count && code(scan + 1) == character
                            scan = scan + 2;
                            continue
                        end
                        kind = "characters";
                        if character == '"', kind = "string"; end
                        last = scan;
                        break
                    end
                    scan = scan + 1;
                end
            elseif character == ''''
                kind = "transpose";
            elseif classes.Digits(position) || (character == '.' && position < count && classes.Digits(position + 1))
                kind = "number";
                last = omal.MatlabLexicalScanner.numberEnd(code, classes.Digits, position);
            elseif classes.Letters(position)
                kind = "identifier";
                while last < count && classes.WordUnits(last + 1)
                    last = last + 1;
                end
            elseif position < count && any(string(code(position:position + 1)) == ...
                    ["==", "~=", "<=", ">=", "&&", "||", ".*", "./", ".\", ".^"])
                last = position + 1;
                kind = string(code(position:last));
            else
                kind = string(character);
            end
        end

        function result = dotEndsNumber(text, index)
            % dotEndsNumber Tell whether the dot at INDEX is the decimal point of the integer before it, with another dot after it.
            %   MATLAB reads a dot right after an integer as its decimal point even
            %   when another dot follows, so 2..^x is 2. .^ x, 1.... is 1. and a
            %   continuation, and 1... is an error. An exponent takes no decimal point,
            %   so in 1e+2... the dots are a continuation.
            arguments (Input)
                text char
                index (1, 1) double
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = false;
            if index < 2 || index + 1 > numel(text) || ~all(text(index:index + 1) == '.'), return, end
            % The digits before the dot must start a number, not end a name such as x1.
            first = index - 1;
            while first >= 1 && text(first) >= '0' && text(first) <= '9'
                first = first - 1;
            end
            if first == index - 1, return, end
            if first >= 3 && any(text(first) == '+-') && any(text(first - 1) == 'eEdD')
                % Digits after an exponent sign end the exponent, which takes no decimal point.
                mantissa = first - 2;
                while mantissa >= 1 && (isstrprop(text(mantissa), 'digit') || text(mantissa) == '.')
                    mantissa = mantissa - 1;
                end
                if mantissa < first - 2 && any(isstrprop(text(mantissa + 1:first - 2), 'digit')) && ...
                        (mantissa < 1 || ~(isletter(text(mantissa)) || text(mantissa) == '_'))
                    return
                end
            end
            result = first < 1 || ~(isletter(text(first)) || text(first) == '_' || text(first) == '.');
        end

        function position = afterKeyword(text, index)
            % afterKeyword Return the position right after a keyword that starts at INDEX, or 0.
            arguments (Input)
                text char
                index (1, 1) double
            end
            arguments (Output)
                position (1, 1) double
            end
            position = 0;
            word = regexp(text(index:min(numel(text), index + 15)), '^[A-Za-z]\w*', 'match', 'once');
            if any(strcmp(word, omal.MatlabLexicalScanner.Keywords))
                position = index + numel(word);
            end
        end

        function opens = opensQuotedText(text, index)
            % opensQuotedText Tell whether the quote at INDEX of code outside quoted text opens text.
            %     - A double quote always opens text.
            %     - A single quote is a transpose when it directly follows a character
            %       that ends an expression, and opens text otherwise, as after the
            %       white space in ['a' '('].
            %     - A preceding single quote outside text ends a transpose, so a'' and
            %       a.'' are repeated transposes; doubled quotes inside text are
            %       consumed before this function sees them.
            %   A quote right after a keyword that starts the statement also opens
            %   text; the callers check that case with afterKeyword.
            arguments (Input)
                text char
                index (1, 1) double
            end
            arguments (Output)
                opens (1, 1) logical
            end
            opens = text(index) == '"' || (text(index) == '''' && (index == 1 || ...
                isempty(regexp(text(index - 1), '[\w\]\)}."'''']', 'once'))));
        end

        function last = numberEnd(code, digits, position)
            % numberEnd Return the last code unit of the number that starts at POSITION.
            %   The number is read in MATLAB's units: an exponent keeps its sign, and
            %   a lowercase imaginary suffix or a hexadecimal or binary literal with its type
            %   suffix stays one token. A dot before an element-wise operator, a
            %   or transpose is not part of the number, but a dot before another dot
            %   is its decimal point, as in 2..^x and 1.... before a continuation.
            %   DIGITS marks the decimal digits of CODE.
            arguments (Input)
                code char
                digits logical
                position (1, 1) double
            end
            arguments (Output)
                last (1, 1) double
            end
            count = numel(code);
            last = position;

            % Read hexadecimal and binary literals with an optional integer type suffix.
            if code(position) == '0' && position + 2 <= count && any(code(position + 1) == 'xXbB')
                digits = '0123456789abcdefABCDEF';
                if any(code(position + 1) == 'bB'), digits = '01'; end
                if any(code(position + 2) == digits)
                    last = position + 2;
                    while last < count && any(code(last + 1) == digits)
                        last = last + 1;
                    end
                    suffix = regexp(code(last + 1:min(count, last + 3)), '^[suSU](?:8|16|32|64)', 'match', 'once');
                    last = last + strlength(string(suffix));
                    return
                end
            end

            % Read the integer and fraction digits.
            if code(position) ~= '.'
                while last < count && digits(last + 1)
                    last = last + 1;
                end
                if last < count && code(last + 1) == '.' && ...
                        ~(last + 2 <= count && any(code(last + 2) == '*/\^'''))
                    last = last + 1;
                end
            end
            while last < count && digits(last + 1)
                last = last + 1;
            end

            % Read the exponent with its sign, then an imaginary suffix.
            if last < count && any(code(last + 1) == 'eEdD')
                digit = last + 2;
                if digit <= count && any(code(digit) == '+-'), digit = digit + 1; end
                if digit <= count && digits(digit)
                    last = digit;
                    while last < count && digits(last + 1)
                        last = last + 1;
                    end
                end
            end
            if last < count && any(code(last + 1) == 'ij')
                last = last + 1;
            end
        end
    end
end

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
