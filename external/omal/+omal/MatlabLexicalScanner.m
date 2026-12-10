classdef MatlabLexicalScanner
    % MatlabLexicalScanner Split MATLAB source without evaluating it.
    %   This static utility recognizes quoted text, line comments, block comments,
    %   balanced delimiters, and continuations while locating complete statements,
    %   and splits text into tokens with paired brackets. It is lexical only and
    %   does not claim to parse arbitrary MATLAB grammar.
    %
    %   Tokens come from two entry points that share one set of rules:
    %     SourceStatement.tokens  for a statement that splitStatements returned.
    %                             The arguments of a statement in command
    %                             syntax become command-argument tokens.
    %     tokenizeText            for text read in function syntax, such as an
    %                             expression or an argument list. The text may
    %                             contain comments and continuations, but it
    %                             must not contain a statement in command
    %                             syntax, whose arguments would be split as code.
    %   Both report positions in the text that was read: the statement's Text,
    %   or TEXT. SourceStatement.CodeOffsets maps a position in Text to the
    %   source.
    %
    %   Example:
    %       statements = omal.MatlabLexicalScanner.splitStatements(source);
    %       tokens = statements(1).tokens();
    %       tokens = omal.MatlabLexicalScanner.tokenizeText("a(1) + 2");

    properties (Constant, Access = private)
        % Keywords - Reserved words, as iskeyword lists them in R2023a through R2026b; none starts a command.
        Keywords = ["break", "case", "catch", "classdef", "continue", "else", "elseif", "end", ...
            "for", "function", "global", "if", "otherwise", "parfor", "persistent", "return", ...
            "spmd", "switch", "try", "while"]
    end

    methods (Static)
        function statements = splitStatements(source, blocks, options)
            % splitStatements Return complete statements with original offsets and their block context.
            %   BLOCKS lists the kinds of the blocks open where SOURCE starts,
            %   outermost first, as SourceStatement.Blocks records them; it is
            %   empty at the top of a file. The innermost block decides how each
            %   statement is read: inside a function or a control block a statement
            %   may use command syntax, which MATLAB recognizes from the characters
            %   after its first word, and its arguments then follow the command
            %   rules for quotes, brackets, separators, comments, and
            %   continuations. Class blocks and declaration blocks are read in
            %   function syntax only. After each statement the blocks are updated
            %   by nextBlocks, so a fragment starting inside a method is read as in
            %   the whole file when it receives the blocks recorded there. A
            %   control statement whose body starts on its own line without a
            %   separator, as in "if true disp x", ends before its body. A body that
            %   touches its header, as in "if(true)x -1", is attached: it cannot use
            %   command syntax, so it is read as an expression.
            %
            %   splitStatements(..., FileOmitsFunctionEnds=true) reads a function file
            %   whose functions omit their end: a function statement directly
            %   inside a function at the top of the file ends that function, and
            %   the last function ends with the file. Such a function statement
            %   records the blocks open after the function it ends, none, so it
            %   stands at the top of the file as it would after an end. MATLAB requires every
            %   function of a file to end with end or none to, so the caller tells
            %   which. The default reads functions that end with end.
            arguments (Input)
                source string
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
                [after, ended] = omal.MatlabLexicalScanner.nextBlocks(blocks, code, options.FileOmitsFunctionEnds);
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

        function [blocks, ended] = nextBlocks(blocks, text, fileOmitsFunctionEnds)
            % nextBlocks Return the blocks open after a statement with TEXT read inside BLOCKS.
            %   BLOCKS lists block kinds, outermost first. A class opens
            %   "classdef"; inside it "methods", "properties", "events", and
            %   "enumeration" open blocks. A function opens "function" at the top
            %   of a file, inside a methods block, or in a function body; it stays
            %   "function" while arguments blocks may still open and becomes
            %   "function-body" at its first other statement. At the top of a file
            %   and inside a function body, if, for, parfor, while, switch, try, and
            %   spmd open blocks of their own kind. A statement that is exactly "end" closes the
            %   innermost block. Every other statement leaves the blocks as they
            %   are; in particular "properties" or "methods" inside a function body
            %   is a function call, not a block.
            %
            %   With FILEOMITSFUNCTIONENDS, the file omits the end of its functions: a function
            %   statement directly inside a function at the top of the file ends
            %   that function and opens its own, and ENDED is true. ENDED is false
            %   for every other statement.
            arguments (Input)
                blocks (1, :) string
                text (1, 1) string
                fileOmitsFunctionEnds (1, 1) logical = false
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
            if fileOmitsFunctionEnds && keyword == "function" && isequal(blocks, "function-body")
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
            % tokenizeText Split text read in function syntax into lexical tokens without evaluating it.
            %   TEXT must not contain a statement in command syntax: its arguments
            %   would be split as code, not as the text MATLAB passes. For a statement
            %   that splitStatements returned, use SourceStatement.tokens, which reads
            %   command syntax.
            %
            %   TOKENS holds one entry per token in four row vectors of equal length:
            %   Kind, Start, Stop, and Partner. Start and Stop are code-unit offsets in
            %   TEXT.
            %   Kind is "identifier", "number", "characters", "string", "transpose",
            %   "newline", "unterminated" for quoted text without its closing quote,
            %   or "command-argument", which only SourceStatement.tokens reports.
            %   Every other token is punctuation whose Kind is its own text, such as
            %   "(", ",", "=", "==", "~", or "-". An opening bracket and its closing
            %   bracket name each other in Partner; Partner is 0 for every other token
            %   and for an unmatched or mismatched bracket. A closing bracket without a
            %   match also leaves every bracket open before it unpaired.
            %
            %   Quotes follow the rule of splitStatements: a single quote directly after
            %   an identifier, number, closing bracket, quoted text, transpose, or dot
            %   is a transpose, except after a keyword that starts a statement or
            %   after the parameter list of an anonymous function, and quoted text
            %   consumes its doubled quotes. A statement starts at the start of TEXT,
            %   after a semicolon, comma, or line break outside brackets, and where a
            %   control header's body starts on its line, as splitStatements finds
            %   it. A newline is
            %   a token because it separates rows inside brackets. An ellipsis and the
            %   rest of its line, including the newline, are white space, as MATLAB
            %   reads a continuation. Comments are white space under the rules of
            %   splitStatements: a line comment ends before its newline, and a block
            %   comment, including the newline of its closing line, is skipped. So text
            %   taken from source, such as an expression spanning lines, can be read
            %   as well as the comment-free text of a statement. White space only
            %   separates tokens; a reader that
            %   needs to know whether two tokens touch compares their offsets. The
            %   tokens do not decide what brackets build or which white space separates
            %   elements; the reader of each statement form decides that.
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
            % topLevelTokens Find tokens of KIND between FIRST and LAST outside nested brackets.
            %   A bracket pair is skipped as a whole. An unmatched opening bracket ends
            %   the search, because everything after it is nested.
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
            %   The text before COMMANDSTART, or all of TEXT when it is 0, is read
            %   as tokenizeText describes. From COMMANDSTART on, each command
            %   argument is one command-argument token, split as MATLAB splits
            %   them: white space outside brackets and quoted text separates
            %   arguments, and quoted text opens at a single quote outside
            %   brackets, as splitStatements reads it. CONTINUATIONS marks the
            %   positions of TEXT that stand for a continuation; there bracket depth
            %   returns to zero and the argument ends, as MATLAB reads it.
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
            %   MATLAB reads a statement as a command when it starts with a name
            %   that is not a keyword, followed by horizontal white space and a
            %   character that cannot continue an expression there. A name followed
            %   by "(", ")", "=", an ellipsis, or the end of the statement is read
            %   in function syntax. Before ".name" or "{", the rest of the line is
            %   searched for an equals sign outside quotes and brackets, which
            %   makes an assignment or comparison. An operator whose meaning
            %   depends on white space selects function syntax when white space
            %   follows it and more code follows on the line, as in "x - 1",
            %   while "x -1" and "x -" are commands.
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
            %   Outside quoted text, brackets of every kind count one depth up or
            %   down, and a single quote at depth zero opens quoted text, even in
            %   the middle of an argument. Inside quoted text a doubled quote is one
            %   quote and every other character, including separators and percent
            %   signs, is argument text. Outside quoted text a line break ends the
            %   statement, as a semicolon does at any depth and a comma at depth
            %   zero; a percent sign starts a line comment; and an ellipsis
            %   continues the statement on the next line, where depth counts from
            %   zero again. A double quote is an ordinary argument character.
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
            %   INDEX is the start of a statement. When it starts with a control
            %   keyword whose body follows without a separator, BODYSTART is the
            %   offset of the body's first character; it is 0 when the statement
            %   is not a control statement or has no such body. Source that MATLAB
            %   rejects is refused when it is loaded, so only accepted syntax is
            %   read here. The header is read
            %   and continuations as tokenizeText does, and the body is not read:
            %     else, otherwise, try   the header is the keyword alone.
            %     catch                  one identifier alone before the end of
            %                            the statement names the exception; any
            %                            other text after catch is the body.
            %     spmd                   the keyword and an optional parenthesized
            %                            argument list.
            %     switch                 the value ends before case or otherwise.
            %     if, elseif, while,     after an operand and white space outside
            %     for, parfor            brackets, the next token either continues
            %                            the condition or starts the body,
            %                            as headerEnd describes.
            %   A case value is read to its separator, since MATLAB rejects a body
            %   after it without one. These rules follow R2023a and R2026b.
            %   CLASSES comes from characterClasses(TEXT).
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
            %   Outside brackets, after an operand, with or without white space
            %   before the next token, a binary operator, a member dot, or a
            %   transpose continues the expression, and an identifier, a number,
            %   quoted text, an opening square bracket, a unary ~, or a shell escape
            %   ! starts the body. What follows depends on the operand. A name, or a
            %   closing bracket of an index into one, can be indexed again, so a
            %   parenthesis or a brace continues the expression, and an @ continues
            %   it as a call of a superclass method, as in f@Super(obj). A dynamic
            %   field name, as in s.(f), counts as a name. After any other operand
            %   (a parenthesized group, a closing square bracket, quoted text, a
            %   number, or a transpose), a parenthesis, a brace, or an @ starts the
            %   body. BODYSTART is 0 when the header ends at a separator, a line
            %   break, or the end of TEXT outside brackets. With
            %   GROUP, POSITION is an opening parenthesis and BODYSTART is the
            %   position after its matching parenthesis. Tokens come from nextToken,
            %   so a comment inside brackets is skipped like any other white space.
            %   POSITION follows a keyword, which is not an operand, so a quote
            %   there opens text.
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
            %   White space, line comments, block comments, and continuations
            %   before the token are skipped; this is the one place where they
            %   are recognized between tokens, shared by tokenizeText and the reading
            %   of control headers. KIND is "" at the end of CODE. A line comment
            %   ends before its line break, which is a "newline" token, and a
            %   continuation consumes the rest of its line with its line break.
            %   PREVIOUS and PREVIOUSSTOP describe the token before, which decides
            %   whether a single quote is a transpose. CLASSES comes from
            %   characterClasses(CODE). The kinds are those of tokenizeText.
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
            %   A double quote always opens text. A single quote is a transpose only when it
            %   directly follows an expression-ending character; whitespace before it makes it
            %   open text, as in ['a' '(']. A preceding single quote outside text ends a
            %   transpose, because splitStatements consumes doubled quotes inside text
            %   first, so a'', a.'' and a''' are repeated transposes. A quote right
            %   after a keyword that starts the statement opens text; the callers
            %   check that case with afterKeyword. tokenizeText applies the same rule to
            %   its tokens.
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
