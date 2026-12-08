classdef MatlabLexicalScanner
    % MatlabLexicalScanner Split MATLAB source without evaluating it.
    %   This static utility recognizes quoted text, line comments, block comments,
    %   balanced delimiters, and continuations while locating complete statements,
    %   and splits the text of one statement into tokens with paired brackets. It
    %   is lexical only and does not claim to parse arbitrary MATLAB grammar.
    %
    %   Example:
    %       statements = yamada.source.MatlabLexicalScanner.splitStatements(source);
    %       tokens = yamada.source.MatlabLexicalScanner.tokenize(statements(1).Text);

    properties (Constant, Access = private)
        % Keywords - Reserved words, as iskeyword lists them in R2023a through R2026b; none starts a command.
        Keywords = ["break", "case", "catch", "classdef", "continue", "else", "elseif", "end", ...
            "for", "function", "global", "if", "otherwise", "parfor", "persistent", "return", ...
            "spmd", "switch", "try", "while"]
    end

    methods (Static)
        function statements = splitStatements(source, blocks)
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
            %   command syntax, and in command form MATLAB rejects it, so it is
            %   kept unread up to the end of its line.
            arguments (Input)
                source string
                blocks (1, :) string = strings(1, 0)
            end
            arguments (Output)
                statements yamada.source.SourceStatement
            end

            % Work with code units so every reported offset maps to the source.
            text = char(source);
            statements = yamada.source.SourceStatement.empty;
            [opens, closes] = yamada.source.MatlabLexicalScanner.blockCommentLines(text);
            classes = yamada.source.MatlabLexicalScanner.characterClasses(text);
            index = 1;
            attached = false;

            % Read one statement per pass in the syntax its first characters select.
            while true
                index = yamada.source.MatlabLexicalScanner.statementStart(text, index, opens, closes);
                if index > numel(text), break, end
                commands = yamada.source.MatlabLexicalScanner.readsCommands(blocks);
                argumentStart = 0;
                bodyStart = 0;
                unreadable = false;
                if commands
                    bodyStart = yamada.source.MatlabLexicalScanner.headerBody(text, index, opens, closes, classes);
                    if bodyStart == 0
                        argumentStart = yamada.source.MatlabLexicalScanner.commandArguments(text, index);
                    end
                end
                if attached && argumentStart > 0
                    % A body attached to its header cannot use command syntax. Where an
                    % expression continues, as in "x -1", it is read as one; otherwise
                    % MATLAB rejects the line, which stays unread up to its end.
                    unreadable = yamada.source.MatlabLexicalScanner.startsOperand(text, argumentStart);
                    if ~unreadable, argumentStart = 0; end
                end
                if bodyStart > 0
                    % Read only the header of a control statement; its body is the next statement.
                    [buffer, offsets] = yamada.source.MatlabLexicalScanner.expressionEnd( ...
                        text(1:bodyStart - 1), index, opens(1:bodyStart - 1), closes(1:bodyStart - 1));
                    stop = offsets(find(~isspace(buffer), 1, "last"));
                    next = bodyStart;
                    terminated = false;
                elseif argumentStart > 0
                    [buffer, offsets, stop, next, terminated] = yamada.source.MatlabLexicalScanner.commandEnd( ...
                        text, index, argumentStart, opens, closes);
                else
                    [buffer, offsets, stop, next, terminated] = yamada.source.MatlabLexicalScanner.expressionEnd( ...
                        text, index, opens, closes);
                end

                % Trim the statement text; it starts at code, so only its end can hold white space.
                last = find(~isspace(buffer), 1, "last");
                commandStart = 0;
                if argumentStart > 0 && ~unreadable, commandStart = argumentStart - index + 1; end
                statement = yamada.source.SourceStatement(string(buffer(1:last)), ...
                    yamada.model.SourceSpan(index, stop), offsets(1:last), blocks, commandStart, terminated, ...
                    attached, unreadable);

                statements(end + 1) = statement; %#ok<AGROW>
                blocks = yamada.source.MatlabLexicalScanner.nextBlocks(blocks, statement.Text);
                % The next statement is attached when the body follows the header directly.
                attached = bodyStart > 0 && bodyStart == stop + 1;
                index = next;
            end
        end

        function blocks = nextBlocks(blocks, text)
            % nextBlocks Return the blocks open after a statement with TEXT read inside BLOCKS.
            %   BLOCKS lists block kinds, outermost first. A class opens
            %   "classdef"; inside it "methods", "properties", "events", and
            %   "enumeration" open blocks. A function opens "function" at the top
            %   of a file, inside a methods block, or in a function body; it stays
            %   "function" while arguments blocks may still open and becomes
            %   "function-body" at its first other statement. Inside a function
            %   body, if, for, parfor, while, switch, try, and spmd open blocks of
            %   their own kind. A statement that is exactly "end" closes the
            %   innermost block. Every other statement leaves the blocks as they
            %   are; in particular "properties" or "methods" inside a function body
            %   is a function call, not a block.
            arguments (Input)
                blocks (1, :) string
                text (1, 1) string
            end
            arguments (Output)
                blocks (1, :) string
            end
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
            if code == "end"
                if ~isempty(blocks), blocks(end) = []; end
                return
            end

            % Open the block that the innermost context allows for this keyword.
            opened = "";
            if top == ""
                if any(keyword == ["classdef", "function"]), opened = keyword; end
            elseif top == "classdef"
                if any(keyword == ["methods", "properties", "events", "enumeration"]), opened = keyword; end
            elseif top == "methods"
                if keyword == "function", opened = keyword; end
            elseif yamada.source.MatlabLexicalScanner.readsCommands(blocks)
                if any(keyword == ["function", "if", "for", "parfor", "while", "switch", "try", "spmd"])
                    opened = keyword;
                end
            end
            if opened ~= "", blocks(end + 1) = opened; end
        end

        function tokens = tokenize(text)
            % tokenize Split statement or expression text into lexical tokens without evaluating it.
            %   TOKENS holds one entry per token in four row vectors of equal length:
            %   Kind, Start, Stop, and Partner. Start and Stop are code-unit offsets in
            %   TEXT; use SourceStatement.CodeOffsets to map them to the source.
            %   Kind is "identifier", "number", "characters", "string", "transpose",
            %   "newline", or "unterminated" for quoted text without its closing quote.
            %   Every other token is punctuation whose Kind is its own text, such as
            %   "(", ",", "=", "==", "~", or "-". An opening bracket and its closing
            %   bracket name each other in Partner; Partner is 0 for every other token
            %   and for an unmatched or mismatched bracket. A closing bracket without a
            %   match also leaves every bracket open before it unpaired.
            %
            %   Quotes follow the rule of splitStatements: a single quote directly after
            %   an identifier, number, closing bracket, quoted text, transpose, or dot
            %   is a transpose, except after a keyword that starts TEXT, and quoted
            %   text consumes its doubled quotes. A newline is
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
            %   elements; readers of the few statement forms yamada owns decide that.
            %
            %   Example:
            %       tokens = yamada.source.MatlabLexicalScanner.tokenize("x = a(1)'");
            %       tokens.Kind   % ["identifier" "=" "identifier" "(" "number" ")" "transpose"]
            arguments (Input)
                text (1, 1) string
            end
            arguments (Output)
                tokens (1, 1) struct
            end

            code = char(text);
            count = numel(code);
            kinds = strings(1, count);
            starts = zeros(1, count);
            stops = zeros(1, count);
            total = 0;
            position = 1;
            classes = yamada.source.MatlabLexicalScanner.characterClasses(code);
            [opens, closes] = yamada.source.MatlabLexicalScanner.blockCommentLines(code);

            % Read one token per pass; white space, comments, and continuations produce none.
            % A keyword that starts the text is not an operand, so a quote right after it opens text.
            previous = "";
            previousStop = 0;
            keywordQuote = yamada.source.MatlabLexicalScanner.afterKeyword(code, 1);
            while true
                [kind, first, last] = yamada.source.MatlabLexicalScanner.nextToken( ...
                    code, position, opens, closes, classes, previous, previousStop);
                if kind == "", break, end
                total = total + 1;
                kinds(total) = kind;
                starts(total) = first;
                stops(total) = last;
                previous = kind;
                previousStop = last;
                if last + 1 == keywordQuote, previous = ""; end
                position = last + 1;
            end
            kinds = kinds(1:total);
            starts = starts(1:total);
            stops = stops(1:total);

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

    methods (Static, Access = {?yamada.source.ComponentNameRewriter})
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
                    index = yamada.source.MatlabLexicalScanner.blockCommentEnd(text, index, opens, closes);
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
            if any(strcmp(text(index:last), yamada.source.MatlabLexicalScanner.Keywords)), return, end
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
                if yamada.source.MatlabLexicalScanner.equalsAhead(text, position), return, end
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

        function result = startsOperand(text, position)
            % startsOperand Tell whether the code at POSITION starts an operand instead of continuing an expression.
            %   A name, a number, quoted text, an opening square bracket, an @, a
            %   unary ~, or a shell escape ! starts an operand, which cannot follow
            %   another operand in an expression.
            arguments (Input)
                text char
                position (1, 1) double
            end
            arguments (Output)
                result (1, 1) logical
            end
            character = text(position);
            following = char(0);
            if position < numel(text), following = text(position + 1); end
            result = isletter(character) || (character >= '0' && character <= '9') || ...
                any(character == '''"[@!') || (character == '~' && following ~= '=') || ...
                (character == '.' && following >= '0' && following <= '9');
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
                    position = yamada.source.MatlabLexicalScanner.blockCommentEnd(text, position, opens, closes);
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
            %   is not a control statement, has no such body, or is a form MATLAB
            %   rejects, which then stays one statement. The header is read
            %   token by token with nextToken, which skips white space, comments,
            %   and continuations as tokenize does, and the body is not read:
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
                    [kind, first] = yamada.source.MatlabLexicalScanner.nextToken(text, position, opens, closes, classes, "", stop);
                    if ~yamada.source.MatlabLexicalScanner.endsHeader(kind), bodyStart = first; end
                case 'catch'
                    [kind, first, last] = yamada.source.MatlabLexicalScanner.nextToken(text, position, opens, closes, classes, "", stop);
                    if yamada.source.MatlabLexicalScanner.endsHeader(kind), return, end
                    if kind ~= "identifier"
                        bodyStart = first;
                        return
                    end
                    [after, next] = yamada.source.MatlabLexicalScanner.nextToken(text, last + 1, opens, closes, classes, kind, last);
                    % A line break inside the gap belongs to a continuation, since a
                    % line break that ends the statement is a token of its own.
                    continued = any(text(last + 1:next - 1) == newline);
                    % A name continued by another name is rejected by MATLAB and stays one statement.
                    if ~yamada.source.MatlabLexicalScanner.endsHeader(after) && ...
                            ~(continued && after == "identifier")
                        bodyStart = first;
                    end
                case 'spmd'
                    [kind, first] = yamada.source.MatlabLexicalScanner.nextToken(text, position, opens, closes, classes, "", stop);
                    if yamada.source.MatlabLexicalScanner.endsHeader(kind), return, end
                    if kind == "("
                        position = yamada.source.MatlabLexicalScanner.headerEnd(text, first, opens, closes, classes, true);
                        if position == 0, return, end
                        [kind, first] = yamada.source.MatlabLexicalScanner.nextToken(text, position, opens, closes, classes, ")", position - 1);
                        if yamada.source.MatlabLexicalScanner.endsHeader(kind), return, end
                    end
                    bodyStart = first;
                case 'switch'
                    bodyStart = yamada.source.MatlabLexicalScanner.headerEnd(text, position, opens, closes, classes, false);
                    if bodyStart > 0 && isempty(regexp(text(bodyStart:min(numel(text), bodyStart + 9)), ...
                            '^(case|otherwise)(?!\w)', 'once'))
                        bodyStart = 0;
                    end
                otherwise
                    bodyStart = yamada.source.MatlabLexicalScanner.headerEnd(text, position, opens, closes, classes, false);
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
            %   parenthesis or a brace continues the expression and an @ is
            %   rejected by MATLAB. A dynamic field name, as in s.(f), counts as a
            %   name. After any other operand (a parenthesized group,
            %   a closing square bracket, quoted text, a number, or a transpose), a
            %   parenthesis, a brace, or an @ starts the body. A number directly
            %   followed by a name is rejected by MATLAB. A rejected form stays one
            %   statement, so BODYSTART is then 0, as it is when the header ends at
            %   a separator, a line break, or the end of TEXT outside brackets. With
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
            previous = "";
            previousStop = position - 1;
            bodyStart = 0;
            while true
                [kind, first, stop] = yamada.source.MatlabLexicalScanner.nextToken( ...
                    text, position, opens, closes, classes, previous, previousStop);
                if kind == "" || kind == "unterminated" || ...
                        (depth == 0 && yamada.source.MatlabLexicalScanner.endsHeader(kind))
                    return
                end

                % Decide whether a token after an operand starts the body.
                if depth == 0 && last ~= ""
                    if last == "number" && kind == "identifier" && first == previousStop + 1
                        return
                    end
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
                    case "number"
                        last = "number";
                    case {"characters", "string", "transpose"}
                        last = "operand";
                    case {"(", "[", "{"}
                        depth = depth + 1;
                        indexes(end + 1) = kind ~= "[" && (last == "indexable" || (kind == "(" && previous == ".")); %#ok<AGROW>
                        last = "";
                    case {")", "]", "}"}
                        depth = depth - 1;
                        last = "operand";
                        if ~isempty(indexes)
                            if indexes(end), last = "indexable"; end
                            indexes(end) = [];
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
            keywordQuote = yamada.source.MatlabLexicalScanner.afterKeyword(text, index);
            while index <= count
                % Skip a block comment, which only a line holding nothing but its opening starts.
                if opens(index) && ~inCharacterVector && ~inString
                    index = yamada.source.MatlabLexicalScanner.blockCommentEnd(text, index, opens, closes);
                    continue
                end
                character = text(index);
                nextCharacter = char(0);
                if index < count
                    nextCharacter = text(index + 1);
                end

                % An ellipsis continues the statement: MATLAB ignores the rest of its line,
                % including any text after it, and reads the ellipsis as one space.
                if ~inCharacterVector && ~inString && character == '.' && ...
                        index + 2 <= count && all(text(index + 1:index + 2) == '.')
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
                    isTranspose = ~inCharacterVector && index ~= keywordQuote && ...
                        ~yamada.source.MatlabLexicalScanner.opensQuotedText(text, index);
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
                        case ')'
                            parenDepth = max(parenDepth - 1, 0);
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

            % Retain a final unterminated statement for conservative diagnostics.
            stop = count;
            next = count + 1;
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
            %   are recognized between tokens, shared by tokenize and the reading
            %   of control headers. KIND is "" at the end of CODE. A line comment
            %   ends before its line break, which is a "newline" token, and a
            %   continuation consumes the rest of its line with its line break.
            %   PREVIOUS and PREVIOUSSTOP describe the token before, which decides
            %   whether a single quote is a transpose. CLASSES comes from
            %   characterClasses(CODE). The kinds are those of tokenize.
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
                    position = yamada.source.MatlabLexicalScanner.blockCommentEnd(code, position, opens, closes);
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
                last = yamada.source.MatlabLexicalScanner.numberEnd(code, classes.Digits, position);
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
            if any(strcmp(word, yamada.source.MatlabLexicalScanner.Keywords))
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
            %   check that case with afterKeyword. tokenize applies the same rule to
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
            %   an imaginary suffix or a hexadecimal or binary literal with its type
            %   suffix stays one token. A dot before an element-wise operator, a
            %   transpose, or another dot is not part of the number.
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
                    suffix = regexp(code(last + 1:min(count, last + 3)), '^[su](?:8|16|32|64)', 'match', 'once');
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
                        ~(last + 2 <= count && any(code(last + 2) == '*/\^''.'))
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
            if last < count && any(code(last + 1) == 'ijIJ')
                last = last + 1;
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
