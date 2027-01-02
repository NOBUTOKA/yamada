classdef Diagnostic
    % Diagnostic Describe one model, parsing, validation, or generation issue.
    %   This value class carries severity, user-facing text, and optional model
    %   and source locations. It does not decide whether an operation proceeds.

    properties (SetAccess = private)
        % Code - Stable machine-readable diagnostic identifier.
        Code string = ""
        % Severity - Diagnostic level: info, warning, or error.
        Severity string = "warning"
        % Message - User-facing explanation of the issue.
        Message string = ""
        % ComponentId - Optional stable identity of the related component.
        ComponentId string = ""
        % SourceSpan - Optional omal.SourceSpan associated with the issue.
        SourceSpan omal.SourceSpan = omal.SourceSpan.empty
        % Check - Model validation check that produced the issue, or "".
        %   Only yamada.validation.ModelValidator sets it. A nonempty value
        %   marks a model validation result, which a later run of the same
        %   check on the same owner replaces; parser, load, generation, and
        %   presentation findings keep "".
        Check string = ""
    end

    methods
        function obj = Diagnostic(code, severity, message, componentId, sourceSpan)
            % Diagnostic Create a structured diagnostic for a model location.
            arguments (Input)
                code string = ""
                severity string = "warning"
                message string = ""
                componentId string = ""
                sourceSpan omal.SourceSpan = omal.SourceSpan.empty
            end
            arguments (Output)
                obj (1, 1) yamada.model.Diagnostic
            end

            % Preserve property defaults for the no-input constructor.
            if nargin == 0
                return
            end

            % Normalize the required diagnostic fields.
            severity = string(validatestring(severity, ["info", "warning", "error"]));
            obj.Code = code;
            obj.Severity = severity;
            obj.Message = message;

            % Attach optional model and source locations when supplied.
            if nargin >= 4
                obj.ComponentId = componentId;
            end
            if nargin >= 5
                obj.SourceSpan = sourceSpan;
            end
        end

        function result = isError(obj)
            % isError Return true when this diagnostic blocks generation.
            arguments (Input)
                obj (1, 1) yamada.model.Diagnostic
            end
            arguments (Output)
                result (1, 1) logical
            end

            result = obj.Severity == "error";
        end

        function result = isValidation(obj)
            % isValidation Return true for each diagnostic that model validation produced.
            arguments (Input)
                obj yamada.model.Diagnostic
            end
            arguments (Output)
                result logical
            end

            result = reshape(arrayfun(@(item) strlength(item.Check) > 0, obj), size(obj));
        end

        function obj = relocated(obj, componentId, sourceSpan)
            % relocated Return the same finding at another component identity and source position.
            %   Moving a finding keeps its code, text, and producing check.
            arguments (Input)
                obj (1, 1) yamada.model.Diagnostic
                componentId (1, 1) string
                sourceSpan omal.SourceSpan
            end
            arguments (Output)
                obj (1, 1) yamada.model.Diagnostic
            end

            obj.ComponentId = componentId;
            obj.SourceSpan = sourceSpan;
        end
    end

    methods (Access = ?yamada.validation.ModelValidator)
        function obj = fromCheck(obj, check)
            % fromCheck Mark each diagnostic as the result of one model validation check.
            arguments (Input)
                obj yamada.model.Diagnostic
                check (1, 1) string {mustBeNonzeroLengthText}
            end
            arguments (Output)
                obj yamada.model.Diagnostic
            end

            for index = 1:numel(obj)
                obj(index).Check = check;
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
