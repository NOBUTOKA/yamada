classdef PositionAliasPlacement
    % PositionAliasPlacement Decide where a position alias must be written to decide its shared rectangle.
    %   The properties that PositionAliasPolicy.applies accepts are views of
    %   one rectangle, and the last write decides it. A value written before a
    %   later alias is lost, so it must be written right after that alias. The
    %   plan is read from the settings and the analysis of the unedited source
    %   alone. It tries no candidate and changes nothing; the edit that uses
    %   it combines the patches, publishes them, and checks the result.
    %
    %   Example:
    %       plan = yamada.source.PositionAliasPlacement.plan(document, component, definitions, "Position");
    %       if plan.Action == "move"
    %           edits = yamada.source.PositionAliasPlacement.moveEdits(document, plan, [10 20 100 22]);
    %       end

    methods (Static)
        function plan = plan(document, component, definitions, path)
            % plan Choose how a write of PATH comes to decide the rectangle that COMPONENT's aliases share.
            %   Action is one of these:
            %   "none"       No other alias takes part, or the rule does not
            %                cover this property here. The ordinary rules apply.
            %   "replace"    The last setting of PATH decides the rectangle,
            %                so its value is replaced in place.
            %   "move"       The later alias Decider decides it, so the last
            %                setting of PATH, Setting, moves right after it.
            %   "add"        Decider decides it and PATH has no setting, so a
            %                new assignment follows Decider.
            %   "unresolved" No safe place is proven; Reason says why.
            %   COMPONENT may hold requested values, which its settings ignore.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                definitions yamada.model.PropertyDefinition
                path (1, 1) string
            end
            arguments (Output)
                plan (1, 1) struct
            end
            plan = struct("Action", "none", "Setting", yamada.model.PropertySetting.empty, ...
                "Decider", yamada.model.PropertySetting.empty, "Reason", "");
            writes = yamada.model.PositionAliasPolicy.writes(component, definitions, path);
            if isempty(writes) || all(string({writes.Path}) == path), return, end

            % The last write decides the rectangle for every alias.
            plan.Decider = writes(end);
            own = writes(string({writes.Path}) == path);
            if ~isempty(own), plan.Setting = own(end); end
            if plan.Decider.Path == path, plan.Action = "replace"; return, end

            analysis = document.sourceAnalysis();
            % Nothing can be placed after a write that may not run, or may run again.
            [decider, proven] = yamada.source.PositionAliasPlacement.placed(analysis, component, plan.Decider);
            if ~plan.Decider.IsCertain || ~proven
                plan.Action = "unresolved";
                plan.Reason = "Whether " + plan.Decider.Path + " runs last is uncertain.";
                return
            end
            if isempty(own), plan.Action = "add"; return, end

            % Only an owned literal assignment of its own can move, within one initializer.
            [index, proven] = yamada.source.PositionAliasPlacement.placed(analysis, component, plan.Setting);
            if ~proven || plan.Setting.Method ~= "assignment" || plan.Decider.Method ~= "assignment" || ...
                    ~plan.Setting.IsEditable || isempty(plan.Setting.ValueSpan) || ...
                    nnz(arrayfun(@(item) isequal(item.SourceSpan, plan.Setting.SourceSpan), component.Settings)) ~= 1 || ...
                    analysis.Layout.Owner(index) ~= analysis.Layout.Owner(decider)
                plan.Action = "unresolved";
                plan.Reason = "The setting of " + path + " cannot move after it.";
                return
            end

            % Code that shares the line after the decider must still be code after the moved text.
            following = extractAfter(document.CurrentText, analysis.Facts.AnchorOffset(decider));
            following = regexp(char(following), '^[^\r\n]*', 'match', 'once');
            if strlength(strtrim(following)) > 0 && ...
                    ~yamada.source.PositionAliasPlacement.canPrecedeCode(document, index)
                plan.Action = "unresolved";
                plan.Reason = "Other code follows " + plan.Decider.Path + " on its line.";
                return
            end
            plan.Action = "move";
        end

        function anchor = anchorAfter(analysis, component, setting)
            % anchorAfter Return the insertion slot right after a planned decider's statement.
            %   The slot has the fields that PropertyInsertionPlanner gives its
            %   own slots. A decider whose value is an expression bounds those
            %   slots, but its write is certain, so a later write still decides.
            arguments (Input)
                analysis (1, 1) yamada.source.SourceAnalysis
                component (1, 1) yamada.model.ComponentRecord
                setting (1, 1) yamada.model.PropertySetting
            end
            arguments (Output)
                anchor (1, 1) struct
            end
            [index, proven] = yamada.source.PositionAliasPlacement.placed(analysis, component, setting);
            assert(proven, "yamada:PositionAliasPlacement:Unplaced", "The plan names a setting without a proven statement.");
            initialization = analysis.initialization();
            visit = find(initialization.Order == index);
            anchor = struct("Offset", analysis.Facts.AnchorOffset(index), "Visit", initialization.Returns(visit), ...
                "OwnerMethod", analysis.Layout.Owner(index), "Indent", analysis.Facts.Indent(index), "Owned", true);
        end

        function edits = moveEdits(document, plan, value)
            % moveEdits Return the removal and the insertion that move a planned setting with a new value.
            %   The statement keeps its spelling and its trailing comment; only
            %   its value token changes. The removal comes first and covers no
            %   surrounding blanks, which the caller cleans with its own removals.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                plan (1, 1) struct
                value
            end
            arguments (Output)
                edits (1, 2) struct
            end
            assert(plan.Action == "move", "yamada:PositionAliasPlacement:NoMove", "The plan does not move a setting.");
            analysis = document.sourceAnalysis();
            index = analysis.statementIndices(plan.Setting.SourceSpan);
            decider = analysis.statementIndices(plan.Decider.SourceSpan);
            text = yamada.source.PositionAliasPlacement.movedText(document, index);

            % Replace the value token inside the moved text.
            start = analysis.Statements(index).Span.StartOffset;
            first = plan.Setting.ValueSpan.StartOffset - start + 1;
            last = plan.Setting.ValueSpan.EndOffset - start + 1;
            moved = extractBefore(text, first) + omal.LiteralEncoder.encode(value) + extractAfter(text, last);
            ending = string(newline);
            if document.LineEnding == "CRLF", ending = string(sprintf("\r\n")); end
            anchor = analysis.Facts.AnchorOffset(decider);
            edits = struct("Start", {start, anchor + 1}, "End", {start + strlength(text) - 1, anchor}, ...
                "Text", {"", ending + analysis.Facts.Indent(decider) + moved});
        end
    end

    methods (Static, Access = private)
        function [index, proven] = placed(analysis, component, setting)
            % placed Find a setting's statement and prove that it runs exactly once in straight-line code.
            %   A constructor argument is placed by the creation statement that holds it.
            arguments (Input)
                analysis (1, 1) yamada.source.SourceAnalysis
                component (1, 1) yamada.model.ComponentRecord
                setting (1, 1) yamada.model.PropertySetting
            end
            arguments (Output)
                index (1, :) double
                proven (1, 1) logical
            end
            span = setting.SourceSpan;
            if setting.Method == "nameValue", span = component.SourceSpans.Creation; end
            index = zeros(1, 0);
            if ~isempty(span), index = analysis.statementIndices(span); end
            proven = isscalar(index) && analysis.Layout.Valid;
            if ~proven, return, end
            initialization = analysis.initialization();
            visit = find(initialization.Order == index);
            proven = isscalar(visit) && initialization.Certain(visit) && ...
                analysis.Layout.StraightLine(index) && ~analysis.Facts.Structural(index);
        end

        function text = movedText(document, index)
            % movedText Return a statement with its trailing comment.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                index (1, 1) double
            end
            arguments (Output)
                text (1, 1) string
            end
            analysis = document.sourceAnalysis();
            text = strip(extractBetween(document.CurrentText, analysis.Statements(index).Span.StartOffset, ...
                analysis.Facts.AnchorOffset(index)), "right");
        end

        function result = canPrecedeCode(document, index)
            % canPrecedeCode Test whether other code can follow a statement's moved text on the same line.
            %   The scanner tells whether a semicolon or comma ends the
            %   statement. The text of a comment can end with either one, so the
            %   end of the moved text proves nothing.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                index (1, 1) double
            end
            arguments (Output)
                result (1, 1) logical
            end
            analysis = document.sourceAnalysis();
            statement = analysis.Statements(index);
            result = statement.Terminated;
            if ~result, return, end
            % The anchor passes the statement's end only over blanks and a comment.
            trailing = extractBetween(document.CurrentText, statement.Span.EndOffset + 1, analysis.Facts.AnchorOffset(index));
            result = strlength(strtrim(trailing)) == 0;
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
