classdef ValidationReuse
    % ValidationReuse Bind reusable validation results to the document and input revision that produced them.
    %   A document stores one ValidationReuse value. Readers ask whether
    %   the value is current for a document and catalog; a value issued for
    %   another document, an older input revision, or another catalog
    %   revision reads as absent, so writers need not clear it.
    %
    %   The value holds a yamada.validation.ValidationResult: the findings
    %   and the checks that produced them. It is complete only when those
    %   checks are every check a full validation of the document runs, so
    %   findings carried from a partial validation never certify a later
    %   edit.
    %
    %   Example:
    %       reuse = yamada.model.ValidationReuse(document, context, result, result.Completed);
    %       if reuse.isComplete(document), diagnostics = reuse.Diagnostics; end

    properties (GetAccess = ?yamada.model.DocumentModel, SetAccess = private)
        % Context - Evaluation context whose input token certifies these results.
        Context yamada.model.EvaluationContext = yamada.model.EvaluationContext.empty
        % Result - Model validation findings computed for Context's inputs, with the checks they answer.
        %   Source, load, and presentation findings are never reused as
        %   validation results, so every finding has its Check set.
        Result yamada.validation.ValidationResult = yamada.validation.ValidationResult.empty
        % Performed - Check keys that ran on Context's inputs. Result also holds checks carried from earlier inputs.
        Performed string = strings(1, 0)
    end

    properties (Dependent, GetAccess = ?yamada.model.DocumentModel)
        % Diagnostics - Model validation findings of Result.
        Diagnostics
    end

    properties (Access = private)
        Document yamada.model.DocumentModel = yamada.model.DocumentModel.empty
        % Covered records whether Result covers every check of the issuing document.
        Covered logical = false
    end

    methods
        function diagnostics = get.Diagnostics(obj)
            % get.Diagnostics Return the findings of Result.
            arguments (Input)
                obj (1, 1) yamada.model.ValidationReuse
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
            end
            diagnostics = obj.Result.Diagnostics;
        end
    end

    methods (Access = ?yamada.model.DocumentModel)
        function obj = ValidationReuse(document, context, result, performed)
            % ValidationReuse Issue results for one document and the input token of one evaluation context.
            %   PERFORMED lists the checks that ran on those inputs, so the end
            %   of an edit repeats the affected checks that were only carried.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                context (1, 1) yamada.model.EvaluationContext
                result (1, 1) yamada.validation.ValidationResult
                performed (1, :) string
            end
            arguments (Output)
                obj (1, 1) yamada.model.ValidationReuse
            end
            obj.Document = document; obj.Context = context;
            % A candidate can visit the same owners in hierarchy order instead of document order.
            obj.Result = result.inDocumentOrder(document); obj.Performed = performed;
            % The context certifies this document state, so coverage is decided once here.
            obj.Covered = result.covers(document);
        end

        function result = isCurrent(obj, document)
            % isCurrent Require the issuing document and an unchanged input and catalog token.
            arguments (Input)
                obj (1, 1) yamada.model.ValidationReuse
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = obj.Document == document && obj.Context.matches(document);
        end

        function result = isCovered(obj)
            % isCovered Report whether Result answers every check a full validation of the issuing document runs.
            arguments (Input)
                obj (1, 1) yamada.model.ValidationReuse
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = obj.Covered;
        end

        function result = isComplete(obj, document)
            % isComplete Require current results of every check, with no error.
            arguments (Input)
                obj (1, 1) yamada.model.ValidationReuse
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = obj.Covered && obj.isCurrent(document) && ...
                ~yamada.validation.ModelValidator.hasErrors(obj.Diagnostics);
        end

        function result = isTracked(obj)
            % isTracked Report whether the certifying context still follows a live write token.
            arguments (Input)
                obj (1, 1) yamada.model.ValidationReuse
            end
            arguments (Output)
                result (1, 1) logical
            end
            [~, result] = obj.Context.revisionToken();
        end

        function obj = withChecked(obj, checked)
            % withChecked Replace earlier findings by those of the checks CHECKED ran.
            arguments (Input)
                obj (1, 1) yamada.model.ValidationReuse
                checked (1, 1) yamada.validation.ValidationResult
            end
            arguments (Output)
                obj (1, 1) yamada.model.ValidationReuse
            end
            result = checked.combine(obj.Result, obj.Document);
            obj.Performed = union(obj.Performed, checked.Completed, "stable");
            obj.Result = result;
            obj.Covered = result.covers(obj.Document);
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
