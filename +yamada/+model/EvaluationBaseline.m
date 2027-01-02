classdef EvaluationBaseline
    % EvaluationBaseline Read-only view of the last accepted evaluation state of a document.
    %   A structural candidate plans its validation against the evaluation
    %   state of the document it was copied from. The baseline exposes only
    %   the reads that planning needs, so a candidate cannot record values
    %   in, or inherit into, the source document's own evaluation context.
    %   Only EvaluationContext reads the wrapped context, to rebase states.
    %   A baseline taken from a completely validated state also keeps that
    %   validation as evidence, so planned validation of an edit can carry
    %   the checks the edit does not repeat; a baseline without evidence
    %   lets an edit certify only the checks it runs.
    %
    %   Example:
    %       baseline = yamada.model.EvaluationBaseline(context, evidence);
    %       impact = baseline.editImpact(candidate.evaluationContext());

    properties (Access = private)
        Context yamada.model.EvaluationContext = yamada.model.EvaluationContext.empty
        Evidence yamada.validation.ValidationResult = yamada.validation.ValidationResult.empty
    end

    methods
        function obj = EvaluationBaseline(context, evidence)
            % EvaluationBaseline Wrap one accepted evaluation context without copying it.
            %   evidence, when given, is the complete validation of that context's inputs.
            arguments (Input)
                context (1, 1) yamada.model.EvaluationContext
                evidence yamada.validation.ValidationResult = yamada.validation.ValidationResult.empty
            end
            arguments (Output)
                obj (1, 1) yamada.model.EvaluationBaseline
            end

            obj.Context = context;
            obj.Evidence = evidence;
        end

        function [token, tracked] = revisionToken(obj)
            % revisionToken Return the input and catalog identities of the baseline.
            arguments (Input)
                obj (1, 1) yamada.model.EvaluationBaseline
            end
            arguments (Output)
                token (1, 1) struct
                tracked (1, 1) logical
            end

            [token, tracked] = obj.Context.revisionToken();
        end

        function impact = editImpact(obj, context, named)
            % editImpact Compare the baseline's inputs with those CONTEXT captured after an edit.
            arguments (Input)
                obj (1, 1) yamada.model.EvaluationBaseline
                context (1, 1) yamada.model.EvaluationContext
                named (1, :) string = strings(1, 0)
            end
            arguments (Output)
                impact (1, 1) yamada.model.EditImpact
            end

            impact = yamada.model.EditImpact(obj.Context.inputs(), context.inputs(), named);
        end
    end

    methods (Access = ?yamada.model.DocumentModel)
        function evidence = validationEvidence(obj)
            % validationEvidence Return the complete validation of the baseline, or empty when none certified it.
            arguments (Input)
                obj (1, 1) yamada.model.EvaluationBaseline
            end
            arguments (Output)
                evidence yamada.validation.ValidationResult
            end

            evidence = obj.Evidence;
        end
    end

    methods (Access = ?yamada.model.EvaluationContext)
        function context = context(obj)
            % context Return the wrapped context for read-only state rebasing.
            arguments (Input)
                obj (1, 1) yamada.model.EvaluationBaseline
            end
            arguments (Output)
                context (1, 1) yamada.model.EvaluationContext
            end

            context = obj.Context;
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
