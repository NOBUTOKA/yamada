classdef ValidationResult
    % ValidationResult Report one model validation run with the checks it completed.
    %   yamada.validation.ModelValidator returns this value. Diagnostics holds
    %   only model validation findings, each marked with the check that
    %   produced it. Completed names every check that ran to its end,
    %   including checks that found nothing, so a check that found nothing
    %   differs from a check that did not run. A check that the validator
    %   skipped, such as the property check of a component unavailable in
    %   this release, is absent from Completed.
    %
    %   merge combines this run with earlier findings. An earlier finding is
    %   replaced only when this run completed the same check on the same
    %   owner, or dropped when the check no longer applies: its owner left the
    %   document, or a full validation no longer runs the check on the owner.
    %   A check this run merely skipped keeps its finding. A run limited to some owners therefore keeps the findings
    %   of every other owner. combine does the same with an earlier result
    %   and also keeps the earlier completed checks, so reusable evidence
    %   states exactly which checks its findings answer. covers reports
    %   whether those checks are every check a full validation of the
    %   document runs.
    %
    %   Example:
    %       result = yamada.validation.ModelValidator.check(document, "Button");
    %       diagnostics = result.merge(previous, document);

    properties (SetAccess = private)
        % Diagnostics - Model validation findings of this run, in validation order.
        Diagnostics yamada.model.Diagnostic = yamada.model.Diagnostic.empty
        % Completed - Checks this run completed, as "<check>|<component ID>".
        %   A document-wide check has an empty component ID.
        Completed string = strings(1, 0)
    end

    properties (Constant, Access = private)
        % Checks that apply to one owner, in the order a full validation runs them.
        OwnerChecks = ["uniqueness", "identity", "availability", "selection", "registration", "hierarchy", "properties"]
    end

    methods (Access = {?yamada.validation.ModelValidator, ?yamada.model.DocumentModel, ?yamada.model.DocumentValidationProof})
        function obj = ValidationResult(diagnostics, completed)
            % ValidationResult Bind the findings of one run to the checks it completed.
            %   Besides ModelValidator, only the holders of reusable evidence
            %   construct a result: they carry earlier findings and completed
            %   checks to relocated findings or rebound owners.
            arguments (Input)
                diagnostics yamada.model.Diagnostic
                completed (1, :) string
            end
            arguments (Output)
                obj (1, 1) yamada.validation.ValidationResult
            end
            assert(all(diagnostics.isValidation()), "yamada:ValidationResult:UnmarkedFinding", ...
                "A validation result holds only findings of model validation checks.");
            obj.Diagnostics = reshape(diagnostics, 1, []);
            obj.Completed = unique(completed, "stable");
        end
    end

    methods
        function result = isCompleted(obj, check, componentId)
            % isCompleted Report whether this run completed one check, for one owner or the document.
            arguments (Input)
                obj (1, 1) yamada.validation.ValidationResult
                check (1, 1) string
                componentId (1, 1) string = ""
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = any(obj.Completed == check + "|" + componentId);
        end

        function diagnostics = merge(obj, previous, document)
            % merge Replace earlier findings of the checks this run completed and keep the rest.
            %   previous holds earlier model validation findings of document.
            %   The result lists the findings in the order a full validation
            %   reports them.
            arguments (Input)
                obj (1, 1) yamada.validation.ValidationResult
                previous yamada.model.Diagnostic
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
            end

            % Other findings have their own lifetimes and never enter a validation result.
            assert(all(previous.isValidation()), "yamada:ValidationResult:UnmarkedFinding", ...
                "Only model validation findings can be merged with a validation result.");

            % A finding stays until its check runs again on its owner or no longer applies to the document.
            ids = string({document.Components.Id});
            applicable = yamada.validation.ModelValidator.requiredChecks(document);
            keep = true(1, numel(previous));
            for index = 1:numel(previous)
                item = previous(index);
                applies = any(applicable == item.Check + "|" + item.ComponentId);
                keep(index) = applies && ~obj.isCompleted(item.Check, item.ComponentId);
            end
            diagnostics = yamada.validation.ValidationResult.inOrder( ...
                [reshape(previous(keep), 1, []) obj.Diagnostics], ids);
        end

        function result = combine(obj, previous, document)
            % combine Merge this run into an earlier result, keeping the earlier checks it did not repeat.
            %   The findings merge as merge does. The completed checks are this
            %   run's checks and the earlier checks that still apply to the document.
            arguments (Input)
                obj (1, 1) yamada.validation.ValidationResult
                previous (1, 1) yamada.validation.ValidationResult
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                result (1, 1) yamada.validation.ValidationResult
            end
            diagnostics = obj.merge(previous.Diagnostics, document);

            % A check that a full validation no longer runs answers nothing about the document.
            live = ismember(previous.Completed, yamada.validation.ModelValidator.requiredChecks(document));
            result = yamada.validation.ValidationResult(diagnostics, [previous.Completed(live) obj.Completed]);
        end

        function result = covers(obj, document)
            % covers Report whether the completed checks include every check a full validation of document runs.
            arguments (Input)
                obj (1, 1) yamada.validation.ValidationResult
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = all(ismember(yamada.validation.ModelValidator.requiredChecks(document), obj.Completed));
        end
    end

    methods (Access = ?yamada.model.ValidationReuse)
        function obj = inDocumentOrder(obj, document)
            % inDocumentOrder Keep check evidence while ordering findings for the receiving document.
            arguments (Input)
                obj (1, 1) yamada.validation.ValidationResult
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                obj (1, 1) yamada.validation.ValidationResult
            end
            if numel(obj.Diagnostics) < 2, return, end
            obj.Diagnostics = yamada.validation.ValidationResult.inOrder(obj.Diagnostics, string({document.Components.Id}));
        end
    end

    methods (Static, Access = private)
        function diagnostics = inOrder(diagnostics, ids)
            % inOrder Sort findings by owner in document order, then by check, keeping each check's own order.
            arguments (Input)
                diagnostics yamada.model.Diagnostic
                ids (1, :) string
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
            end
            if numel(diagnostics) < 2, return, end
            checks = yamada.validation.ValidationResult.OwnerChecks;
            keys = zeros(numel(diagnostics), 3);
            for index = 1:numel(diagnostics)
                item = diagnostics(index);
                % The class name precedes every owner, and the root count follows them.
                position = numel(ids) + 1;
                if item.Check == "class"
                    position = 0;
                elseif item.Check ~= "roots"
                    found = find(ids == item.ComponentId, 1);
                    if ~isempty(found), position = found; end
                end
                rank = find(checks == item.Check, 1);
                if isempty(rank), rank = 0; end
                keys(index, :) = [position rank index];
            end
            [~, order] = sortrows(keys);
            diagnostics = diagnostics(order);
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
