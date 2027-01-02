classdef FastPathScope
    % FastPathScope Detect whole-document work that runs inside a fast command.
    %   A fast command opens a scope with enter. Each whole-document entry
    %   point (whole-source parsing, whole-model validation, round-trip
    %   generation, and property preflight) calls check first. Inside a scope,
    %   a call is legitimate only under a fallback opened with allowFallback;
    %   otherwise, while shadow verification is on, check raises
    %   yamada:validation:FullPathInFastCommand. Commands and fallback reasons
    %   are fixed lists in this class, so every new one appears in a diff.
    %   Calls inside a scope are counted by fallback reason so that tests can
    %   require eligible commands to perform no whole-document work. A
    %   fallback opened inside another keeps the enclosing reason, so the
    %   count names what first permitted the work; a shadow replay's own
    %   fallbacks count as shadow verification.
    %
    %   Example:
    %       scope = yamada.validation.FastPathScope.enter("property");
    %       fallback = yamada.validation.FastPathScope.allowFallback("unproven-baseline");

    properties (Constant)
        % Commands Fast commands that may open a scope.
        Commands = ["property", "property-batch", "callback", "rename"]

        % Reasons Fallbacks under which a fast command may run whole-document work.
        Reasons = ["unproven-baseline", "initial-source", "shadow-verification"]

        % Entries Whole-document entry points that report themselves through check.
        Entries = ["parseText", "validate", "generate", "preflight"]
    end

    methods (Static)
        function cleanup = enter(command)
            % enter Open a fast-command scope until the returned cleanup object is destroyed.
            arguments (Input)
                command (1, 1) string
            end
            arguments (Output)
                cleanup (1, 1) onCleanup
            end
            if ~any(yamada.validation.FastPathScope.Commands == command)
                error("yamada:validation:UnknownFastCommand", "Unknown fast command ""%s"".", command);
            end
            yamada.validation.FastPathScope.state("enter", command);
            cleanup = onCleanup(@() yamada.validation.FastPathScope.state("leave", command));
        end

        function cleanup = allowFallback(reason)
            % allowFallback Permit whole-document work for one listed reason until cleanup.
            arguments (Input)
                reason (1, 1) string
            end
            arguments (Output)
                cleanup (1, 1) onCleanup
            end
            if ~any(yamada.validation.FastPathScope.Reasons == reason)
                error("yamada:validation:UnknownFastPathFallback", "Unknown fast-path fallback ""%s"".", reason);
            end
            yamada.validation.FastPathScope.state("allow", reason);
            cleanup = onCleanup(@() yamada.validation.FastPathScope.state("disallow", reason));
        end

        function check(entry)
            % check Count whole-document work inside a fast command and reject it without a fallback.
            arguments (Input)
                entry (1, 1) string
            end
            yamada.validation.FastPathScope.state("check", entry);
        end

        function counts = calls()
            % calls Return whole-document calls inside fast commands since the last reset, keyed by reason.
            %   Calls without a fallback are keyed "none".
            arguments (Output)
                counts (1, 1) dictionary
            end
            [~, counts] = yamada.validation.FastPathScope.state("calls", "");
        end

        function resetCalls()
            % resetCalls Clear the per-reason call counts.
            yamada.validation.FastPathScope.state("reset", "");
        end
    end

    methods (Static, Access = private)
        function [inside, counts] = state(operation, value)
            % state Hold the scope depth, fallback stack, and call counts in persistent values.
            arguments (Input)
                operation (1, 1) string
                value (1, 1) string
            end
            arguments (Output)
                inside (1, 1) logical
                counts (1, 1) dictionary
            end
            persistent depth commands fallbacks tally
            if isempty(depth)
                depth = 0; commands = strings(1, 0); fallbacks = strings(1, 0);
                tally = dictionary(string([]), []);
            end
            inside = depth > 0; counts = tally;

            % The check outside any scope is the common case and returns at once.
            switch operation
                case "check"
                    if depth == 0, return, end
                    reason = "none";
                    if ~isempty(fallbacks), reason = fallbacks(end); end
                    if isKey(tally, reason), tally(reason) = tally(reason) + 1; else, tally(reason) = 1; end
                    if reason == "none" && yamada.validation.ShadowVerification.isEnabled()
                        error("yamada:validation:FullPathInFastCommand", ...
                            "The fast command ""%s"" reached %s without a declared fallback.", commands(end), value);
                    end
                case "enter"
                    depth = depth + 1; commands(end + 1) = value;
                case "leave"
                    depth = depth - 1; commands(end) = [];
                case "allow"
                    % The enclosing fallback already declared the work below it.
                    if ~isempty(fallbacks), value = fallbacks(1); end
                    fallbacks(end + 1) = value;
                case "disallow"
                    fallbacks(end) = [];
                case "reset"
                    tally = dictionary(string([]), []);
                case "calls"
                    counts = tally;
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
