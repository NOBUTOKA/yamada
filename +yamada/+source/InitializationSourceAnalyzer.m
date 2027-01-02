classdef InitializationSourceAnalyzer
    % InitializationSourceAnalyzer Trace initialization through explicit instance calls.
    %   The constructor is the root. Callback registrations are not calls, and
    %   unsupported dynamic dispatch is reported without executing input source.
    %   Constructor-free fragments retain a diagnosed factory-owner fallback.

    methods (Static)
        function result = isLiteralDataCall(source, blockedNames)
            % isLiteralDataCall Recognize only reviewed data constructors with inert literal inputs.
            arguments (Input)
                source (1, 1) string
                blockedNames string = strings(1, 0)
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = false;
            call = regexp(char(strtrim(source)), '^(?<name>[A-Za-z]\w*)\s*\((?<arguments>[\s\S]*)\)$', 'names', 'once');
            if isempty(call) || any(blockedNames == string(call.name)), return, end
            allowed = ["zeros", "ones", "eye", "linspace", "logspace", "NaN", "nan", "Inf", "inf", ...
                "false", "true", "struct", "cell", "table", "string", "char", "double", "single", ...
                "logical", "int8", "int16", "int32", "int64", "uint8", "uint16", "uint32", "uint64", ...
                "datetime", "duration", "calendarDuration", "categorical", "sprintf", "disp", "fprintf"];
            if ~any(allowed == string(call.name)), return, end

            % Judge each argument alone, so white space inside one, as in double(3 -2),
            % stays part of that argument instead of separating cell elements.
            argumentText = string(call.arguments);
            tokens = omal.MatlabLexicalScanner.tokenizeText(argumentText);
            count = numel(tokens.Kind);
            if count == 0
                result = true;
                return
            end
            commas = omal.MatlabLexicalScanner.topLevelTokens(tokens, 1, count, ",");
            code = char(argumentText);
            bounds = [0, tokens.Start(commas), numel(code) + 1];
            for index = 1:numel(bounds) - 1
                [~, isLiteral] = omal.MatlabLiteralParser.parse(string(code(bounds(index) + 1:bounds(index + 1) - 1)));
                if ~isLiteral, return, end
            end
            result = true;
        end

        function key = role(statement, scopes, creation)
            % role Describe how one statement takes part in initialization tracing.
            %   The key is "" for a statement that the trace only visits: no
            %   call, return, or argument declaration. A statement the trace
            %   reads as a component creation (CREATION) is "creation". A call
            %   that analyze cannot follow is "diagnostic:" and its reason; the
            %   trace only visits it and reports the reason at it. Any other key
            %   names how analyze changes the order at the statement, so two
            %   statements with equal keys change the trace in the same way
            %   wherever they are visited. SCOPES is the layout analyze reads.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
                scopes (1, 1) struct
                creation (1, 1) logical
            end
            arguments (Output)
                key (1, 1) string
            end
            code = strtrim(statement.Text);
            if creation
                key = "creation";
            elseif ~isempty(regexp(code, '^arguments\s*(?:\(\s*(?:Input|Output|Repeating)\s*\))?\s*$', 'once')) || ...
                    any(statement.Blocks == "arguments")
                key = "declaration";
            elseif ~isempty(regexp(code, '^return\s*$', 'once'))
                key = "return";
            else
                % The same names as analyze, so the call reads as analyze reads it.
                names = unique(scopes.InstanceNames, 'stable');
                blockedNames = names;
                if isfield(scopes, "Methods"), blockedNames = unique([names string({scopes.Methods.Name})]); end
                [target, reason] = yamada.source.InitializationSourceAnalyzer.callTarget(statement, names, blockedNames);
                key = "";
                if strlength(target) > 0
                    key = "call:" + target + "|" + reason;
                elseif strlength(reason) > 0
                    key = "diagnostic:" + reason;
                end
            end
        end

        function trace = completeContinuation(trace, known, layout)
            % completeContinuation Derive the frame states of visits a projection added to a trace.
            %   KNOWN marks the visits whose Certain, Continues, and
            %   FrameCertain the projection kept from an analyzed trace. Every
            %   other visit must be an added statement that neither returns
            %   nor calls, so it leaves its frame as it found it: it
            %   continues, keeps the state its frame had before it, and runs
            %   as certainly as that state, the layout, and its own block
            %   allow, as analyze reads it. The frame state comes from the
            %   visit before it in the same frame, or from the call that
            %   opened the frame.
            arguments (Input)
                trace (1, 1) struct
                known (1, :) logical
                layout (1, 1) struct
            end
            arguments (Output)
                trace (1, 1) struct
            end
            count = numel(trace.Order);
            assert(numel(known) == count && isfield(trace, "Continues") && isfield(trace, "FrameCertain") && ...
                numel(trace.Continues) == count && numel(trace.FrameCertain) == count, ...
                "yamada:InitializationSourceAnalyzer:IncompleteTrace", "The trace does not keep the frame state of its visits.");
            trace.Certain = logical(trace.Certain(:)'); trace.Continues = logical(trace.Continues(:)');
            trace.FrameCertain = logical(trace.FrameCertain(:)');
            % Walk the visits with the state of each open frame; a call opens its callee with its own certainty.
            states = true; ends = inf;
            for visit = 1:count
                while visit > ends(end)
                    states(end) = []; ends(end) = [];
                end
                if ~known(visit)
                    assert(trace.Returns(visit) == visit, "yamada:InitializationSourceAnalyzer:IncompleteTrace", ...
                        "An added visit must not call another method.");
                    trace.Continues(visit) = true;
                    trace.FrameCertain(visit) = states(end);
                    trace.Certain(visit) = states(end) && layout.Valid && layout.StraightLine(trace.Order(visit));
                end
                states(end) = trace.FrameCertain(visit);
                if trace.Returns(visit) > visit
                    states(end + 1) = trace.Certain(visit); ends(end + 1) = trace.Returns(visit); %#ok<AGROW>
                end
            end
        end

        function limit = visitLimit()
            % visitLimit Return how many visits a trace holds before analyze stops it with initialization-trace-limit.
            arguments (Output)
                limit (1, 1) double
            end
            limit = 10000;
        end

        function [order, diagnostics, certain, returns, continues, frameCertain] = analyze(statements, scopes, creationOffsets)
            % analyze Return statement visits in conservative constructor call order.
            %   CONTINUES(v) is false when visit v ends its method, as a
            %   definite return does, and FRAMECERTAIN(v) tells whether the
            %   method that ran visit v certainly goes on past it. Both
            %   describe the frame of the visit itself, never a callee, so a
            %   statement inserted after visit v runs as certainly as
            %   FRAMECERTAIN(v) and its own block allow, whatever the
            %   certainty of visit v.
            arguments (Input)
                statements omal.SourceStatement
                scopes (1, 1) struct
                creationOffsets double
            end
            arguments (Output)
                order double
                diagnostics yamada.model.Diagnostic
                certain logical
                returns double
                continues logical
                frameCertain logical
            end

            names = unique(scopes.InstanceNames, 'stable');
            declarations = false(1, numel(statements));
            insideArguments = false;
            for declarationIndex = 1:numel(statements)
                code = strtrim(statements(declarationIndex).Text);
                if ~isempty(regexp(code, '^arguments\s*(?:\(\s*(?:Input|Output|Repeating)\s*\))?\s*$', 'once'))
                    insideArguments = true;
                end
                declarations(declarationIndex) = insideArguments;
                if insideArguments && code == "end", insideArguments = false; end
            end
            blockedNames = names;
            if isfield(scopes, "Methods"), blockedNames = unique([names string({scopes.Methods.Name})]); end
            roots = scopes.ClassName;
            diagnostics = yamada.model.Diagnostic.empty;
            order = [];
            certain = false(1, 0);
            returns = zeros(1, 0);
            continues = false(1, 0);
            frameCertain = false(1, 0);
            if ~any(names == roots)
                % Partial class fixtures have no executable entry point; disclose inference.
                creation = ismember(arrayfun(@(statement) statement.Span.StartOffset, statements), creationOffsets);
                roots = unique(scopes.Owner(creation & strlength(scopes.Owner) > 0));
                diagnostics(end + 1) = yamada.model.Diagnostic("initialization-constructor-missing", "warning", ...
                    "No explicit constructor is available. Components and initial values are inferred only when one factory-owning instance method is identifiable.");
                if ~isscalar(roots), return, end
            end
            % Bound repeated calls while retaining their order and detecting recursion.
            queue = struct("Name", roots, "Indices", find(scopes.Owner == roots), "Next", 1, "IsCertain", true, "Visit", 0);
            reported = [];
            while ~isempty(queue)
                frame = queue(end);
                if frame.Next > numel(frame.Indices)
                    if frame.Visit > 0, returns(frame.Visit) = numel(order); end
                    queue(end) = [];
                    continue
                end
                index = frame.Indices(frame.Next);
                queue(end).Next = frame.Next + 1;
                order(end + 1) = index; %#ok<AGROW>
                certain(end + 1) = frame.IsCertain && scopes.Valid && scopes.StraightLine(index); %#ok<AGROW>
                returns(end + 1) = numel(order); %#ok<AGROW>
                % A statement leaves its own frame as it found it unless it returns.
                continues(end + 1) = true; %#ok<AGROW>
                frameCertain(end + 1) = frame.IsCertain; %#ok<AGROW>
                if numel(order) > yamada.source.InitializationSourceAnalyzer.visitLimit()
                    diagnostics(end + 1) = yamada.model.Diagnostic("initialization-trace-limit", "warning", ...
                        "Initialization tracing exceeded its static visit limit. Components created and values set after this statement are not shown.", "", statements(index).Span); %#ok<AGROW>
                    return
                end
                % A definite return ends only this frame; a guarded return makes its tail uncertain.
                if ~isempty(regexp(strtrim(statements(index).Text), '^return\s*$', 'once'))
                    if scopes.StraightLine(index)
                        queue(end).Next = numel(frame.Indices) + 1;
                        continues(end) = false;
                    else
                        queue(end).IsCertain = false;
                    end
                    frameCertain(end) = false;
                    continue
                end
                % Registered outer factories are decoded separately, including opaque argument effects.
                if ismember(statements(index).Span.StartOffset, creationOffsets) || declarations(index), continue, end
                [target, reason] = yamada.source.InitializationSourceAnalyzer.callTarget(statements(index), names, blockedNames);
                if strlength(target) > 0 && any(string({queue.Name}) == target)
                    reason = "Recursive initialization cannot be expanded safely.";
                    target = "";
                end
                if strlength(reason) > 0 && ~ismember(index, reported)
                    diagnostics(end + 1) = yamada.model.Diagnostic("unresolved-initialization-call", "warning", ...
                        reason, "", statements(index).Span); %#ok<AGROW>
                    reported(end + 1) = index; %#ok<AGROW>
                end
                if strlength(target) > 0
                    queue(end + 1) = struct("Name", target, "Indices", find(scopes.Owner == target), ...
                        "Next", 1, "IsCertain", certain(end), "Visit", numel(order)); %#ok<AGROW>
                end
            end
        end
    end

    methods (Static, Access = private)
        function [target, reason] = callTarget(statement, names, blockedNames)
            % callTarget Resolve supported direct calls while excluding deferred callback bodies.
            %   The arguments of a command are text and never hold a call.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
                names string
                blockedNames string
            end
            arguments (Output)
                target (1, 1) string
                reason (1, 1) string
            end

            source = statement.Text;
            code = strtrim(string(yamada.source.ComponentNameRewriter.statementMask(statement)));
            target = "";
            reason = "";
            % Argument declarations are structural syntax, never executable instance calls.
            if ~isempty(regexp(code, '^(arguments|function|methods|properties|classdef)(?!\w)', 'once')), return, end
            % Dynamic initialization dispatch cannot be resolved without execution.
            if ~isempty(regexp(code, '^(?:(?:\[[^\]]*\]|\w+|app\s*\.\s*\w+)\s*=\s*)?(?:feval\s*\(|app\s*\.\s*\()', 'once'))
                reason = "Dynamic initialization dispatch cannot be resolved statically. Components it creates may be missing.";
                return
            end
            % A source-bound destruction listener registers deferred behavior only.
            if ~any(blockedNames == "addlistener") && ~isempty(regexp(strtrim(source), ...
                    '^addlistener\s*\(\s*app\.\w+\s*,\s*["'']ObjectBeingDestroyed["'']\s*,\s*@app\.\w+\s*\)$', 'once'))
                return
            end
            if ~contains(code, "@") && ~isempty(regexp(code, '(?<!\w)(eval|evalc|evalin|feval|str2func|subsref|subsasgn)\s*\(|(?<!\w)app\s*\.\s*\(', 'once'))
                reason = "Dynamic initialization dispatch cannot be resolved statically. Components it creates may be missing.";
                return
            end
            % A function reached through a class or package name can run any code on the app.
            if ~isempty(regexp(code, '^(?:(?:\[[^\]]*\]|\w+|app\s*\.\s*\w+)\s*=\s*)?(?!app\s*\.)[A-Za-z]\w*(?:\s*\.\s*\w+)+\s*\(\s*app\s*[,)]', 'once'))
                reason = "A qualified initialization call cannot be resolved statically. Components it creates may be missing.";
                return
            end
            pattern = '^(?:(?:\[[^\]]*\]|\w+|app\s*\.\s*\w+)\s*=\s*)?(?<receiver>app\s*\.\s*)?(?<name>\w+)\s*\((?<arguments>[\s\S]*)\)$';
            call = regexp(code, pattern, 'names', 'once');
            if isempty(call)
                % Registration and anonymous bodies are deferred; outer direct calls are not.
                if contains(code, "@"), return, end
                call = regexp(code, '^(?:(?:\[[^\]]*\]|\w+|app\s*\.\s*\w+)\s*=\s*)?(?<receiver>app\s*\.\s*)(?<name>\w+)$', 'names', 'once');
                if ~isempty(call), call.arguments = ''; end
            end
            if isempty(call)
                % Event pumps and unknown command forms can execute callbacks without an app argument.
                command = regexp(code, '^([A-Za-z]\w*)\s*$', 'tokens', 'once');
                structural = ["end", "else", "otherwise", "try", "catch", "return", "break", "continue", "tic", "toc", "clc"];
                if (~isempty(command) && ~any(string(command{1}) == structural)) || ...
                        ~isempty(regexp(code, '^(drawnow|pause|waitfor|uiwait)(?!\w)', 'once'))
                    reason = "An initialization command requires an explicit effect review.";
                    return
                end
                % Do not silently drop same-class calls embedded in unsupported expressions.
                reading = yamada.source.ComponentReference.statementReading(statement);
                for entry = yamada.source.ComponentReference.occurrences(reading, names)
                    % An app method call, or a call whose first argument starts with app.
                    member = entry.Dotted && entry.Owner == "app" && ~entry.OwnerQualified;
                    first = entry.Argument(1);
                    passed = ~entry.Dotted && ~entry.Handle && first <= entry.Argument(2) && ...
                        reading.Tokens.Kind(first) == "identifier" && ...
                        extractBetween(reading.Text, reading.Tokens.Start(first), reading.Tokens.Stop(first)) == "app";
                    if entry.Call && (member || passed) && ...
                            isempty(regexp(code, '^function(?!\w)', 'once'))
                        reason = "An embedded initialization call requires manual review. Components it creates may be missing.";
                        return
                    end
                end
                return
            end
            % A greedy call match must not absorb chained or compound expressions.
            delimiters = '';
            for character = char(call.arguments)
                if ismember(character, '([{')
                    delimiters(end + 1) = character; %#ok<AGROW>
                elseif ismember(character, ')]}')
                    closing = find(')]}' == character, 1);
                    opening = '([{';
                    if isempty(delimiters) || delimiters(end) ~= opening(closing)
                        reason = "A compound initialization call requires manual review. Components it creates may be missing.";
                        return
                    end
                    delimiters(end) = [];
                end
            end
            if ~isempty(delimiters)
                reason = "An incomplete initialization call requires manual review.";
                return
            end
            instance = ~isempty(call.receiver) || ~isempty(regexp(strtrim(call.arguments), '^app\s*(?:,|$)', 'once'));
            if ~instance
                % Passing an owned component permits arbitrary mutation by an opaque callee.
                if ~isempty(regexp(call.arguments, '(?<!\w)app\s*\.\s*\w+', 'once'))
                    reason = "A call receiving a component handle cannot be expanded statically.";
                else
                    raw = regexp(char(strtrim(source)), pattern, 'names', 'once');
                    inert = ~isempty(raw) && yamada.source.InitializationSourceAnalyzer.isLiteralDataCall( ...
                        string(raw.name) + "(" + string(raw.arguments) + ")", blockedNames);
                    if ~inert
                        reason = "Initialization call '" + string(call.name) + "' has no reviewed effect contract.";
                    end
                end
                return
            end
            if any(names == string(call.name))
                target = string(call.name);
            elseif ~any(string(call.name) == string(methods("handle"))')
                reason = "Initialization call '" + string(call.name) + "' cannot be resolved within this class. Components it creates may be missing.";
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
