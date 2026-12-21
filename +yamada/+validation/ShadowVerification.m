classdef ShadowVerification
    % ShadowVerification Compare each fast-path commit with the full path on an independent copy.
    %   When enabled, the document takes an independent copy before a fast
    %   property commit, replays the same request on the copy with every fast
    %   path disabled, and asks this class to compare the two results. The
    %   comparison covers the generated source, the component model that
    %   Preview renders, the model validation findings, and the cached effective
    %   states that the Inspector and Preview read, including replayed axes
    %   call effects. Source findings are compared with an independent parse of
    %   the committed text instead, so a defect that both paths share still
    %   differs. It reads the committed document only; all full-path work runs
    %   on the copy or the independent parse. Every source analysis a document
    %   publishes after preparing it from an earlier one is also compared with
    %   a parse of its text (verifyAnalysis), whatever edit produced it, and
    %   reachedPaths names the publishing functions that were compared. After
    %   every edit of a published document, its source findings and the flags
    %   its statements contribute are compared with the same parse
    %   (verifyClassification). A
    %   mismatch raises yamada:validation:ShadowMismatch. The switch is off by
    %   default and is intended for tests.
    %
    %   Example:
    %       previous = yamada.validation.ShadowVerification.enable(true);
    %       cleanup = onCleanup(@() yamada.validation.ShadowVerification.enable(previous));

    methods (Static)
        function previous = enable(value)
            % enable Set the process-wide switch and return its previous value.
            arguments (Input)
                value (1, 1) logical
            end
            arguments (Output)
                previous (1, 1) logical
            end
            previous = yamada.validation.ShadowVerification.switchState(true, value);
        end

        function paths = reachedPaths(reset)
            % reachedPaths Return the functions whose published analyses were compared since the last reset.
            %   Pass true to clear the record after reading it.
            arguments (Input)
                reset (1, 1) logical = false
            end
            arguments (Output)
                paths (1, :) string
            end
            paths = yamada.validation.ShadowVerification.reachedState(false, "");
            if reset, yamada.validation.ShadowVerification.reachedState(false, "", true); end
        end

        function result = isEnabled()
            % isEnabled Return whether fast-path commits are compared with the full path.
            arguments (Output)
                result (1, 1) logical
            end
            result = yamada.validation.ShadowVerification.switchState(false, false);
        end
    end

    methods (Static, Access = {?yamada.model.DocumentModel, ?yamada.model.EditTransaction})
        function verify(document, candidate, replay)
            % verify Replay a committed request on the copy and require identical observable results.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                candidate (1, 1) yamada.model.DocumentModel
                replay (1, 1) function_handle
            end
            % Full-path work runs only on the independent copy.
            replay(candidate);
            full = candidate.shadowView(true);
            fast = document.shadowView(false);

            % Compare source and model first; they decide every derived view.
            mismatches = strings(1, 0);
            if fast.Text ~= full.Text
                mismatches(end + 1) = "generated source (" + yamada.validation.ShadowVerification.firstDifference(splitlines(fast.Text), splitlines(full.Text), "line") + ")";
            end
            if ~isequaln(fast.Model, full.Model)
                mismatches(end + 1) = "component model (" + yamada.validation.ShadowVerification.firstDifference(fast.Model, full.Model, "Model") + ")";
            end

            % Validation findings are compared only when the fast path certified them.
            if fast.HasDiagnostics
                % Certified results are model validation findings, pending owners included.
                if any(string({fast.Diagnostics.Check}) == "")
                    mismatches(end + 1) = "validation findings (other findings certified)";
                end
                skip = fast.Pending;
                if ~isequal(yamada.validation.ShadowVerification.diagnosticKeys(fast.Diagnostics, skip), ...
                        yamada.validation.ShadowVerification.diagnosticKeys(full.Diagnostics, skip))
                    mismatches(end + 1) = "diagnostics";
                end
            end

            % Source findings are compared with an independent parse of the committed text,
            % because the full path on the copy can share a defect with the fast path.
            % Validation never writes them, so pending owners are compared too.
            reference = yamada.source.AppSourceParser.parseText(fast.Text);
            live = yamada.validation.ShadowVerification.sourceKeys(document, document.SourceFindings);
            parsed = yamada.validation.ShadowVerification.sourceKeys(reference, reference.SourceFindings);
            if ~isequal(live, parsed)
                mismatches(end + 1) = "source findings (" + ...
                    yamada.validation.ShadowVerification.firstDifference(live, parsed, "Findings") + ")";
            end

            % Every state the fast path retained must equal an independent resolution.
            for index = 1:numel(fast.States)
                retained = fast.States(index);
                if ~retained.Found, continue, end
                position = find(string({full.States.Name}) == retained.Name, 1);
                if isempty(position)
                    mismatches(end + 1) = "states of " + retained.Name; %#ok<AGROW>
                else
                    % A retained entry may hold only the paths its consumer resolved.
                    resolved = full.States(position).Values;
                    [present, positions] = ismember(string({retained.Values.Path}), string({resolved.Path}));
                    if ~all(present)
                        mismatches(end + 1) = "states of " + retained.Name + " (unresolved paths)"; %#ok<AGROW>
                    elseif ~isequaln(retained.Values, resolved(positions))
                        mismatches(end + 1) = "states of " + retained.Name + " (" + ...
                            yamada.validation.ShadowVerification.firstDifference(retained.Values, resolved(positions), "States") + ")"; %#ok<AGROW>
                    end
                end
            end
            if ~isempty(mismatches)
                error("yamada:validation:ShadowMismatch", ...
                    "A fast-path commit differs from the full path in: %s.", strjoin(mismatches, ", "));
            end
        end

        function verifyAnalysis(state, caller)
            % verifyAnalysis Require a published source analysis to equal a parse of its text.
            %   Only a state prepared from an earlier one is compared, since a
            %   parsed state holds the parse itself. The parse runs on its own
            %   document. CALLER, the edit path that called the document's
            %   publication entry, is recorded for reachedPaths; the
            %   document names it, so helpers inside the publication do not
            %   change it.
            arguments (Input)
                state (1, 1) yamada.model.CurrentSourceState
                caller (1, 1) string
            end
            yamada.validation.ShadowVerification.reachedState(true, caller);

            % Parse the published text independently, with the execution index its records give.
            fallback = yamada.validation.FastPathScope.allowFallback("shadow-verification"); %#ok<NASGU>
            reference = yamada.validation.ShadowVerification.parsed(state.Text);
            execution = struct();
            if ~isempty(fieldnames(state.Analysis.executionIndex())), execution = reference.shadowExecution(); end
            labels = state.Analysis.differencesFrom(reference.sourceAnalysis(), execution);
            if ~isempty(labels)
                error("yamada:validation:ShadowMismatch", ...
                    "The source analysis published by %s differs from a parse of its text in: %s.", caller, strjoin(labels, ", "));
            end
        end

        function verifyClassification(document)
            % verifyClassification Require an edited document's source findings and flags to equal a parse of its text.
            %   The findings are compared by their keys and content, and the
            %   unresolved-initialization and axes-call flags by value. The
            %   parse is shared with verifyAnalysis for the same text.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
            end
            fallback = yamada.validation.FastPathScope.allowFallback("shadow-verification"); %#ok<NASGU>
            reference = yamada.validation.ShadowVerification.parsed(document.CurrentText);
            mismatches = strings(1, 0);
            live = yamada.validation.ShadowVerification.sourceKeys(document, document.SourceFindings);
            parsed = yamada.validation.ShadowVerification.sourceKeys(reference, reference.SourceFindings);
            if ~isequal(live, parsed)
                mismatches(end + 1) = "source findings (" + ...
                    yamada.validation.ShadowVerification.firstDifference(live, parsed, "Findings") + ")";
            end
            for flag = ["HasUnresolvedInitialization", "HasAxesSettingCalls", "HasImplicitAxesCalls"]
                own = isfield(document.Metadata, flag) && document.Metadata.(flag);
                other = isfield(reference.Metadata, flag) && reference.Metadata.(flag);
                if own ~= other, mismatches(end + 1) = flag; end %#ok<AGROW>
            end
            if ~isempty(mismatches)
                error("yamada:validation:ShadowMismatch", ...
                    "An edited document differs from a parse of its text in: %s.", strjoin(mismatches, ", "));
            end
        end

        function values = stateValues(states)
            % stateValues Project effective states onto their observable fields, excluding occurrence identities.
            arguments (Input)
                states yamada.model.PropertyState
            end
            arguments (Output)
                values (1, :) struct
            end
            values = struct("Path", {}, "ValuePolicy", {}, "EffectStatus", {}, "ExplicitKind", {}, ...
                "IsReleaseUnavailable", {}, "ExplicitValue", {}, "SourceExpression", {}, ...
                "RequestedValue", {}, "HasRequestedValue", {}, "EffectiveValue", {}, "IsKnown", {}, ...
                "IsEditable", {}, "ReasonCode", {}, "ReadOnlyReason", {});
            for state = reshape(states, 1, [])
                values(end + 1) = struct("Path", state.Path, "ValuePolicy", state.ValuePolicy, ...
                    "EffectStatus", state.EffectStatus, "ExplicitKind", state.ExplicitKind, ...
                    "IsReleaseUnavailable", state.IsReleaseUnavailable, "ExplicitValue", {state.ExplicitValue}, ...
                    "SourceExpression", state.SourceExpression, "RequestedValue", {state.RequestedValue}, ...
                    "HasRequestedValue", state.HasRequestedValue, "EffectiveValue", {state.EffectiveValue}, ...
                    "IsKnown", state.IsKnown, "IsEditable", state.IsEditable, ...
                    "ReasonCode", state.ReasonCode, "ReadOnlyReason", state.ReadOnlyReason); %#ok<AGROW>
            end
        end
    end

    methods (Static, Access = private)
        function previous = switchState(assign, value)
            % switchState Hold the process-wide switch in one persistent value.
            arguments (Input)
                assign (1, 1) logical
                value (1, 1) logical
            end
            arguments (Output)
                previous (1, 1) logical
            end
            persistent enabled
            if isempty(enabled), enabled = false; end
            previous = enabled;
            if assign, enabled = value; end
        end

        function reference = parsed(text)
            % parsed Return an independent parse of TEXT, reusing the last one for the same text.
            %   The parse is only read, so the comparisons that follow one
            %   edit share it.
            arguments (Input)
                text (1, 1) string
            end
            arguments (Output)
                reference (1, 1) yamada.model.DocumentModel
            end
            persistent lastText lastReference lastRegistry
            registry = yamada.model.ComponentRegistry.current();
            if isempty(lastReference) || lastText ~= text || lastRegistry ~= registry
                lastReference = yamada.source.AppSourceParser.parseText(text);
                lastText = text; lastRegistry = registry;
            end
            reference = lastReference;
        end

        function paths = reachedState(add, caller, reset)
            % reachedState Hold the functions whose published analyses were compared.
            arguments (Input)
                add (1, 1) logical
                caller (1, 1) string
                reset (1, 1) logical = false
            end
            arguments (Output)
                paths (1, :) string
            end
            persistent reached
            if isempty(reached) || reset, reached = strings(1, 0); end
            if add && ~any(reached == caller), reached(end + 1) = caller; end
            paths = reached;
        end

        function where = firstDifference(fast, full, where)
            % firstDifference Name the first field, element, or line at which two projections differ.
            arguments (Input)
                fast
                full
                where (1, 1) string
            end
            arguments (Output)
                where (1, 1) string
            end
            if ~strcmp(class(fast), class(full)) || ~isequal(size(fast), size(full))
                where = where + ": " + class(fast) + mat2str(size(fast)) + " vs " + class(full) + mat2str(size(full)); return
            end
            if isstruct(fast)
                for index = 1:numel(fast)
                    for field = reshape(string(fieldnames(fast)), 1, [])
                        label = where + "(" + index + ")." + field;
                        if isfield(fast(index), "Name"), label = where + "(" + string(fast(index).Name) + ")." + field; end
                        if isfield(fast(index), "Path"), label = where + "(" + string(fast(index).Path) + ")." + field; end
                        if ~isequaln(fast(index).(field), full(index).(field))
                            where = yamada.validation.ShadowVerification.firstDifference(fast(index).(field), full(index).(field), label); return
                        end
                    end
                end
            elseif iscell(fast)
                % Recurse into the contents, since a one-element cell would compare as itself again.
                for index = 1:numel(fast)
                    if ~isequaln(fast{index}, full{index})
                        where = yamada.validation.ShadowVerification.firstDifference(fast{index}, full{index}, where + "{" + index + "}"); return
                    end
                end
            elseif isstring(fast) && ~isscalar(fast)
                for index = 1:numel(fast)
                    if ~isequaln(fast(index), full(index))
                        where = yamada.validation.ShadowVerification.firstDifference(fast(index), full(index), where + "(" + index + ")"); return
                    end
                end
            else
                where = where + ": " + strtrim(formattedDisplayText(fast)) + " vs " + strtrim(formattedDisplayText(full));
            end
        end

        function keys = diagnosticKeys(diagnostics, skip)
            % diagnosticKeys Order diagnostics by content, excluding the checks a pending owner still awaits.
            %   A pending owner awaits only the owner checks of its bounded
            %   recheck; its name, hierarchy, and document-wide findings are
            %   compared like any other.
            arguments (Input)
                diagnostics (1, :) struct
                skip (1, :) string
            end
            arguments (Output)
                keys (1, :) string
            end
            keys = strings(1, 0);
            for diagnostic = diagnostics
                if any(diagnostic.Owner == skip) && ...
                        any(diagnostic.Check == ["availability", "registration", "selection", "properties"])
                    continue
                end
                keys(end + 1) = strjoin([diagnostic.Code, diagnostic.Severity, diagnostic.Owner, diagnostic.Message], "|"); %#ok<AGROW>
            end
            keys = sort(keys);
        end

        function keys = sourceKeys(document, findings)
            % sourceKeys Describe source findings in order by stage, site, rule, diagnostic, and region.
            %   The diagnostic part is its code, severity, owner, offsets, and
            %   message; the region part is its reason, offsets, and text. An
            %   owner that names no component of the document, such as an
            %   unresolved name, is kept as written after a question mark. The
            %   occurrence identity is left out: it is assigned per parse.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                findings yamada.model.SourceFinding
            end
            arguments (Output)
                keys (1, :) string
            end
            ids = string({document.Components.Id}); names = string({document.Components.Name});
            keys = strings(1, 0);
            for finding = reshape(findings, 1, [])
                parts = [finding.Stage, string(finding.Site), finding.Rule];
                diagnostic = finding.Diagnostic;
                if isempty(diagnostic)
                    parts(end + 1) = "-"; %#ok<AGROW>
                else
                    owner = names(ids == diagnostic.ComponentId);
                    if isempty(owner), owner = "?" + diagnostic.ComponentId; end
                    parts = [parts, diagnostic.Code, diagnostic.Severity, owner(1), ...
                        yamada.validation.ShadowVerification.spanKey(diagnostic.SourceSpan), diagnostic.Message]; %#ok<AGROW>
                end
                region = finding.Region;
                if isempty(region)
                    parts(end + 1) = "-"; %#ok<AGROW>
                else
                    parts = [parts, region.Reason, yamada.validation.ShadowVerification.spanKey(region.Span), region.Text]; %#ok<AGROW>
                end
                keys(end + 1) = strjoin(parts, "|"); %#ok<AGROW>
            end
        end

        function key = spanKey(span)
            % spanKey Describe a source span by its offsets, or "-" when it is absent.
            arguments (Input)
                span omal.SourceSpan {mustBeScalarOrEmpty}
            end
            arguments (Output)
                key (1, 1) string
            end
            key = "-";
            if ~isempty(span), key = span.StartOffset + ":" + span.EndOffset; end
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
