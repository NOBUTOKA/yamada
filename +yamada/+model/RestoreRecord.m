classdef RestoreRecord
    % RestoreRecord Values of a published document that replaying history must give back.
    %   A deletion, or a move that repairs the old parent's selection,
    %   records the document it is applied to before changing it. Its
    %   Undo, prepared before the edit is committed, must give
    %   back the same document: the same components in the same order and
    %   hierarchy, each setting with its identity, range, execution order,
    %   value, and editability, the same explicit property values, and,
    %   once the candidate is classified and validated, the same findings
    %   and unsupported regions. A successful rebind or validation alone
    %   does not prove that.
    %
    %   Example:
    %       restored = yamada.model.RestoreRecord(document);
    %       % ... delete a subtree, then prepare its Undo as candidate ...
    %       restored.assertBinding(candidate, state);
    %       restored.assertPublication(candidate);

    properties (Access = private)
        % Text, the current source text.
        Text string = ""
        % Components holds the structure, settings, and explicit values of every component, in document order.
        Components struct = struct([])
        % Findings holds the source and validation findings, unsupported regions, and the initialization trace.
        Findings struct = struct([])
        % Validated tells whether the document held a complete validation of its current inputs.
        Validated logical = false
        % Reusable tells whether that validation found no error, so a document with the same inputs needs no other.
        Reusable logical = false
    end

    methods (Access = ?yamada.model.operation.SubtreeEdit)
        function obj = RestoreRecord(document)
            % RestoreRecord Record the values of DOCUMENT that its history must give back.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                obj (1, 1) yamada.model.RestoreRecord
            end
            obj.Text = document.CurrentText;
            obj.Components = yamada.model.RestoreRecord.componentValues(document);
            obj.Findings = yamada.model.RestoreRecord.findingValues(document);
            obj.Validated = document.hasCurrentValidation();
            obj.Reusable = obj.Validated && ~yamada.validation.ModelValidator.hasErrors(document.ValidationDiagnostics);
        end
    end

    methods (Access = ?yamada.model.DocumentModel)
        function assertBinding(obj, candidate, state, anyOrder)
            % assertBinding Require CANDIDATE, rebound on the source STATE, to hold the recorded source, components, settings, and explicit values.
            %   With ANYORDER, components are matched by ID, for a replay that
            %   puts them in the order its history step recorded.
            arguments (Input)
                obj (1, 1) yamada.model.RestoreRecord
                candidate (1, 1) yamada.model.DocumentModel
                state (1, 1) yamada.model.CurrentSourceState
                anyOrder (1, 1) logical = false
            end
            yamada.model.RestoreRecord.assertSame(state.Text == obj.Text, "the source text");
            % Classification reads the initialization trace with the source. It derives the axes-call
            % flag from the setting syntaxes compared below, so that flag is compared after it.
            actual = yamada.model.RestoreRecord.findingValues(candidate);
            yamada.model.RestoreRecord.assertSame(isequaln(actual.Trace, obj.Findings.Trace), "the initialization trace");
            actual = yamada.model.RestoreRecord.componentValues(candidate);
            if anyOrder && numel(actual) == numel(obj.Components)
                [~, order] = ismember(string({obj.Components.Id}), string({actual.Id}));
                if all(order), actual = actual(order); end
            end
            yamada.model.RestoreRecord.assertSame(numel(actual) == numel(obj.Components) && ...
                isequal(string({actual.Id}), string({obj.Components.Id})), "the components or their order");
            for index = 1:numel(actual)
                for field = string(fieldnames(actual(index)))'
                    if isequaln(actual(index).(field), obj.Components(index).(field)), continue, end
                    yamada.model.RestoreRecord.assertSame(false, actual(index).Name + "." + field + ...
                        yamada.model.RestoreRecord.firstDifference(actual(index).(field), obj.Components(index).(field)));
                end
            end
        end

        function reusable = provesPublication(obj)
            % provesPublication Return whether a candidate that passed assertBinding needs no classification or validation.
            %   Classification and validation read only the source, its
            %   initialization trace, the catalog, and the values
            %   assertBinding compares, so a candidate that holds them
            %   reproduces the recorded document's findings. That document
            %   was published classified; its validation must be complete
            %   and without errors to stand for the candidate's.
            arguments (Input)
                obj (1, 1) yamada.model.RestoreRecord
            end
            arguments (Output)
                reusable (1, 1) logical
            end
            reusable = obj.Reusable;
        end

        function assertPublication(obj, candidate, anyOrder)
            % assertPublication Require the classified and validated CANDIDATE to hold the recorded findings.
            %   Validation findings are compared when both documents hold a
            %   complete validation of their inputs. With ANYORDER they are
            %   compared without order, because publication puts them in the
            %   component order of the receiving document.
            arguments (Input)
                obj (1, 1) yamada.model.RestoreRecord
                candidate (1, 1) yamada.model.DocumentModel
                anyOrder (1, 1) logical = false
            end
            actual = yamada.model.RestoreRecord.findingValues(candidate);
            for field = string(fieldnames(actual))'
                if field == "Validation" && ~(obj.Validated && candidate.hasCurrentValidation()), continue, end
                recorded = obj.Findings.(field); found = actual.(field);
                if field == "Validation" && anyOrder, recorded = sort(recorded); found = sort(found); end
                yamada.model.RestoreRecord.assertSame(isequaln(found, recorded), "the " + field);
            end
        end
    end

    methods (Static, Access = private)
        function values = componentValues(document)
            % componentValues Return the structure, settings, and explicit values of each component as plain values.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                values (1, :) struct
            end
            values = struct("Id", {}, "Name", {}, "Factory", {}, "DeclaredType", {}, "Origin", {}, ...
                "IsEditable", {}, "ParentId", {}, "Children", {}, "SourceSpans", {}, "Creation", {}, ...
                "Settings", {}, "Properties", {}, "Diagnostics", {}, "Metadata", {});
            for component = document.Components
                % Explicit values name the setting they come from, and keep their own findings.
                properties = struct("Path", {}, "ValueKind", {}, "LiteralValue", {}, "SourceExpression", {}, ...
                    "IsEditable", {}, "Origin", {}, "SourceSpan", {}, "SettingId", {}, "Diagnostics", {});
                for entry = component.Properties
                    settingId = "";
                    if isfield(entry.Metadata, "SourceSettingId"), settingId = string(entry.Metadata.SourceSettingId); end
                    properties(end + 1) = struct("Path", entry.Path, "ValueKind", entry.ValueKind, ... %#ok<AGROW>
                        "LiteralValue", {entry.LiteralValue}, "SourceExpression", entry.SourceExpression, ...
                        "IsEditable", entry.IsEditable, "Origin", entry.Origin, "SourceSpan", entry.SourceSpan, ...
                        "SettingId", settingId, "Diagnostics", yamada.model.RestoreRecord.diagnosticKeys(entry.Diagnostics));
                end
                values(end + 1) = struct("Id", component.Id, "Name", component.Name, "Factory", component.Factory, ... %#ok<AGROW>
                    "DeclaredType", component.DeclaredType, "Origin", component.Origin, "IsEditable", component.IsEditable, ...
                    "ParentId", component.ParentId, "Children", component.Children, "SourceSpans", component.SourceSpans, ...
                    "Creation", {component.CreationArguments}, "Settings", component.settingSnapshot(), ...
                    "Properties", properties, "Diagnostics", yamada.model.RestoreRecord.diagnosticKeys(component.Diagnostics), ...
                    "Metadata", component.Metadata);
            end
        end

        function values = findingValues(document)
            % findingValues Return the findings, unsupported regions, and initialization trace of DOCUMENT as plain values.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                values (1, 1) struct
            end
            regions = document.UnknownRegions;
            trace = struct("Order", [], "Certain", [], "Returns", []);
            if isfield(document.Metadata, "InitializationContext")
                context = document.Metadata.InitializationContext;
                trace = struct("Order", context.Order, "Certain", context.Certain, "Returns", context.Returns);
            end
            implicit = isfield(document.Metadata, "HasImplicitAxesCalls") && document.Metadata.HasImplicitAxesCalls;
            spans = strings(1, numel(regions));
            for index = 1:numel(regions)
                spans(index) = regions(index).Span.StartOffset + ":" + regions(index).Span.EndOffset;
            end
            values = struct("Source", yamada.model.RestoreRecord.diagnosticKeys(document.SourceDiagnostics), ...
                "Validation", yamada.model.RestoreRecord.diagnosticKeys(document.ValidationDiagnostics), ...
                "Regions", [string({regions.Reason}); string({regions.Text}); spans], ...
                "Trace", trace, "ImplicitAxesCalls", implicit);
        end

        function keys = diagnosticKeys(diagnostics)
            % diagnosticKeys Return each diagnostic's fields as text, in order and with multiplicity.
            arguments (Input)
                diagnostics yamada.model.Diagnostic
            end
            arguments (Output)
                keys (1, :) string
            end
            keys = strings(1, numel(diagnostics));
            for index = 1:numel(diagnostics)
                diagnostic = diagnostics(index); offsets = "";
                if ~isempty(diagnostic.SourceSpan)
                    offsets = diagnostic.SourceSpan.StartOffset + ":" + diagnostic.SourceSpan.EndOffset;
                end
                keys(index) = strjoin([diagnostic.Code, diagnostic.Severity, diagnostic.ComponentId, ...
                    diagnostic.Check, offsets, diagnostic.Message], "|");
            end
        end

        function where = firstDifference(actual, recorded)
            % firstDifference Name the first element and field where two equally typed values differ, or "".
            arguments (Input)
                actual
                recorded
            end
            arguments (Output)
                where (1, 1) string
            end
            where = "";
            if ~isstruct(actual) || ~isstruct(recorded) || numel(actual) ~= numel(recorded) || ...
                    ~isequal(sort(fieldnames(actual)), sort(fieldnames(recorded)))
                return
            end
            for index = 1:numel(actual)
                for field = string(fieldnames(actual))'
                    if isequaln(actual(index).(field), recorded(index).(field)), continue, end
                    where = "(" + index + ")." + field + ...
                        yamada.model.RestoreRecord.firstDifference(actual(index).(field), recorded(index).(field));
                    return
                end
            end
        end

        function assertSame(same, what)
            % assertSame Reject a restore that does not give back WHAT.
            arguments (Input)
                same (1, 1) logical
                what (1, 1) string
            end
            if ~same
                error("yamada:DocumentModel:UnsafeSubtreeEdit", "Undo would not restore %s.", what);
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
