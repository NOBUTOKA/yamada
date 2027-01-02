classdef SourceFinding
    % SourceFinding Record what one rule concluded about one statement occurrence.
    %   A source classification is a list of these records. Each record is
    %   keyed by the statement occurrence, the analysis stage, the execution
    %   site, and the rule, and holds that rule's outputs there: a
    %   diagnostic, an unknown region, or both. Several rules may classify
    %   the same occurrence, and a statement that initialization runs more
    %   than once has one record per visit, so neither the finding count
    %   nor the region count is tied to the statement count.
    %
    %   The key is identity, not display data: relocating or rebinding a
    %   record replaces its outputs and keeps its key.
    %
    %   Example:
    %       finding = yamada.model.SourceFinding("snapshot:120", ...
    %           "initialization", 3, "source-expression", diagnostic, region);

    properties (SetAccess = private)
        % Occurrence - Identity of the classified statement occurrence, or "".
        %   It is assigned when the statement is classified, with the scheme
        %   of PropertySetting.StatementId, and kept when the statement moves.
        %   A finding about no single statement has "".
        Occurrence string = ""
        % Stage - Analysis stage that applied the rule.
        %   "creation" classifies each creation statement once,
        %   "initialization" each visit of the initialization order, and
        %   "initialization-path" the calls and returns of that order.
        Stage string = ""
        % Site - Which run of the statement in the initialization order, or 0.
        %   The first run is 1. Statements added or removed elsewhere do not
        %   change it. A stage that classifies each statement once uses 0.
        Site double = 0
        % Rule - Identifier of the rule that produced the outputs.
        Rule string = ""
        % Diagnostic - The rule's diagnostic at this site, if it reports one.
        Diagnostic yamada.model.Diagnostic = yamada.model.Diagnostic.empty
        % Region - The rule's unknown region at this site, if it preserves one.
        Region yamada.model.UnknownSourceRegion = yamada.model.UnknownSourceRegion.empty
    end

    methods
        function obj = SourceFinding(occurrence, stage, site, rule, diagnostic, region)
            % SourceFinding Create the record of one rule's outputs at one site.
            arguments (Input)
                occurrence (1, 1) string
                stage (1, 1) string
                site (1, 1) double {mustBeInteger, mustBeNonnegative}
                rule (1, 1) string
                diagnostic yamada.model.Diagnostic {mustBeScalarOrEmpty}
                region yamada.model.UnknownSourceRegion {mustBeScalarOrEmpty} = ...
                    yamada.model.UnknownSourceRegion.empty
            end
            arguments (Output)
                obj (1, 1) yamada.model.SourceFinding
            end

            % A classification is a source result, never a model validation result.
            assert(~isempty(diagnostic) || ~isempty(region), "yamada:SourceFinding:NoOutput", ...
                "A source finding holds a diagnostic, a region, or both.");
            assert(isempty(diagnostic) || ~diagnostic.isValidation(), ...
                "yamada:SourceFinding:ValidationFinding", "Validation findings are not source findings.");
            obj.Occurrence = occurrence;
            obj.Stage = stage;
            obj.Site = site;
            obj.Rule = rule;
            obj.Diagnostic = diagnostic;
            obj.Region = region;
        end

        function obj = withOutputs(obj, diagnostic, region)
            % withOutputs Return the same record with relocated or rebound outputs.
            %   Each output may only be kept, moved, or dropped; a record
            %   cannot gain an output its rule did not produce.
            arguments (Input)
                obj (1, 1) yamada.model.SourceFinding
                diagnostic yamada.model.Diagnostic {mustBeScalarOrEmpty}
                region yamada.model.UnknownSourceRegion {mustBeScalarOrEmpty}
            end
            arguments (Output)
                obj (1, 1) yamada.model.SourceFinding
            end

            assert((isempty(diagnostic) || ~isempty(obj.Diagnostic)) && (isempty(region) || ~isempty(obj.Region)), ...
                "yamada:SourceFinding:NewOutput", "Relocation cannot add an output.");
            assert(~isempty(diagnostic) || ~isempty(region), "yamada:SourceFinding:NoOutput", ...
                "A source finding holds a diagnostic, a region, or both.");
            obj.Diagnostic = diagnostic;
            obj.Region = region;
        end

        function obj = withOccurrence(obj, occurrence)
            % withOccurrence Return the same record for the statement occurrence that another parse named OCCURRENCE.
            arguments (Input)
                obj (1, 1) yamada.model.SourceFinding
                occurrence (1, 1) string
            end
            arguments (Output)
                obj (1, 1) yamada.model.SourceFinding
            end
            obj.Occurrence = occurrence;
        end

        function values = diagnostics(obj)
            % diagnostics Return the diagnostics of the records, in record order.
            arguments (Input)
                obj yamada.model.SourceFinding
            end
            arguments (Output)
                values (1, :) yamada.model.Diagnostic
            end

            values = yamada.model.Diagnostic.empty(1, 0);
            for finding = reshape(obj, 1, [])
                values = [values finding.Diagnostic]; %#ok<AGROW>
            end
        end

        function values = regions(obj)
            % regions Return the unknown regions of the records, in record order.
            arguments (Input)
                obj yamada.model.SourceFinding
            end
            arguments (Output)
                values (1, :) yamada.model.UnknownSourceRegion
            end

            values = yamada.model.UnknownSourceRegion.empty(1, 0);
            for finding = reshape(obj, 1, [])
                values = [values finding.Region]; %#ok<AGROW>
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
