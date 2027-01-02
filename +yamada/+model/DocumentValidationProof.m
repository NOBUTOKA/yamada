classdef DocumentValidationProof
    % DocumentValidationProof Retain independent validated values for one exact source and catalog.
    %   Publication maps parser/candidate occurrence identities onto live records.
    %   No component, property or evaluation-context handle is retained or adopted.
    properties (Access = private)
        SourceText string
        ClassName string
        RootName string
        Catalog yamada.model.ComponentRegistry
        Owners struct
        Diagnostics yamada.model.Diagnostic
        Completed string
    end
    methods (Access = ?yamada.model.DocumentModel)
        function obj = DocumentValidationProof(document, result)
            % DocumentValidationProof Capture immutable states only after the document certifies its full validation baseline.
            %   result is that complete validation: its findings and the checks they answer.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                result (1, 1) yamada.validation.ValidationResult
            end
            arguments (Output)
                obj (1, 1) yamada.model.DocumentValidationProof
            end
            registry = yamada.model.ComponentRegistry.current();
            % A proof certifies complete model validation only; source, load, and presentation findings never enter.
            assert(result.covers(document), "yamada:DocumentValidationProof:IncompleteValidation", ...
                "A validation proof requires every check of the document.");
            obj.SourceText = document.CurrentText; obj.ClassName = document.ClassName;
            obj.RootName = document.getComponent(document.RootComponentId).Name;
            obj.Catalog = registry;
            obj.Diagnostics = result.Diagnostics; obj.Completed = result.Completed;
            obj.Owners = struct("Id", {}, "Name", {}, "Factory", {}, "DeclaredType", {}, "ParentName", {}, "ChildNames", {}, ...
                "CreationArguments", {}, "IsEditable", {}, "Spans", {}, "Settings", {}, "Properties", {}, "Resolved", {});
            context = document.evaluationContext();
            for owner = document.Components
                [resolved, found] = context.lookup("states:" + owner.Id);
                assert(found, "yamada:DocumentValidationProof:MissingState", "A full proof must retain every supported owner's states.");
                parent = document.getComponent(owner.ParentId); parentName = "";
                if ~isempty(parent), parentName = parent.Name; end
                childNames = strings(1, 0);
                for id = owner.Children
                    child = document.getComponent(id); if isempty(child), childNames(end + 1) = ""; else, childNames(end + 1) = child.Name; end %#ok<AGROW>
                end
                obj.Owners(end + 1) = struct("Id", owner.Id, "Name", owner.Name, "Factory", owner.Factory, ...
                    "DeclaredType", owner.DeclaredType, "ParentName", parentName, "ChildNames", sort(childNames), "CreationArguments", {owner.CreationArguments}, "IsEditable", owner.IsEditable, ...
                    "Spans", owner.SourceSpans, "Settings", owner.Settings, ...
                    "Properties", yamada.model.DocumentValidationProof.propertyValues(owner), "Resolved", resolved);
            end
        end

        function [owners, result, ready] = rebind(obj, document)
            % rebind Guard the exact semantic join before returning values with live owner and setting identities.
            %   result holds the proven findings and completed checks bound to the live owners.
            arguments (Input)
                obj (1, 1) yamada.model.DocumentValidationProof
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                owners (1, :) struct
                result yamada.validation.ValidationResult
                ready (1, 1) logical
            end
            registry = yamada.model.ComponentRegistry.current();
            owners = struct("ComponentId", {}, "Resolved", {}); result = yamada.validation.ValidationResult.empty; ready = false;
            if obj.Catalog ~= registry || ...
                    obj.ClassName ~= document.ClassName || numel(obj.Owners) ~= numel(document.Components), return, end
            mapping = yamada.source.SourcePatchBatch.empty;
            if obj.SourceText ~= document.CurrentText
                % Saved output normalizes line endings; current history keeps its exact original text.
                if yamada.source.SourceWriter.normalize(obj.SourceText, "LF") ~= ...
                        yamada.source.SourceWriter.normalize(document.CurrentText, "LF"), return, end
                mapping = yamada.model.SourceHistoryRebaser.lineChanges(obj.SourceText, document.CurrentText);
            end
            root = document.getComponent(document.RootComponentId);
            if isempty(root) || root.Name ~= obj.RootName, return, end
            sourceOwners = string({obj.Owners.Id}); targetOwners = strings(size(sourceOwners));
            [found, positions] = ismember(string({obj.Owners.Name}), string({document.Components.Name}));
            if ~all(found) || numel(unique(positions)) ~= numel(positions), return, end
            sourceIds = zeros(1, 0); targetIds = sourceIds;
            % Join semantic inputs independently of component and occurrence ID allocation.
            for index = 1:numel(obj.Owners)
                original = obj.Owners(index); owner = document.Components(positions(index));
                spans = original.Spans;
                if ~isempty(mapping)
                    for field = reshape(string(fieldnames(spans)), 1, [])
                        [spans.(field), valid] = mapping.mapSpan(spans.(field));
                        if ~valid, return, end
                    end
                end
                if isempty(owner) || owner.Factory ~= original.Factory || owner.DeclaredType ~= original.DeclaredType || ...
                        owner.IsEditable ~= original.IsEditable || ...
                        ~isequaln(owner.CreationArguments, original.CreationArguments) || ~isequaln(owner.SourceSpans, spans) || ...
                        ~isequaln(yamada.model.DocumentValidationProof.propertyValues(owner), original.Properties)
                    return
                end
                parent = document.getComponent(owner.ParentId); parentName = "";
                if ~isempty(parent), parentName = parent.Name; end
                if parentName ~= original.ParentName, return, end
                childNames = strings(1, 0);
                for id = owner.Children
                    child = document.getComponent(id); if isempty(child), return, end
                    childNames(end + 1) = child.Name; %#ok<AGROW>
                end
                if ~isequal(sort(childNames), original.ChildNames), return, end
                current = owner.Settings; expected = original.Settings;
                if numel(current) ~= numel(expected), return, end
                for field = ["Path", "ValueKind", "LiteralValue", "SourceExpression", "Method", "Syntax", "Sequence", ...
                        "SourceSpan", "ValueSpan", "NameSpan", "PairSpan", "ScopeSpan", "IsCertain", "IsEditable", "FactoryArgumentIndex"]
                    values = {expected.(field)};
                    if endsWith(field, "Span") && ~isempty(mapping)
                        [values, valid] = mapping.mapSpanCells(values);
                        if ~all(valid), return, end
                    end
                    if ~isequaln({current.(field)}, values), return, end
                end
                targetOwners(index) = owner.Id;
                sourceIds = [sourceIds [expected.Id]]; targetIds = [targetIds [current.Id]]; %#ok<AGROW>
            end
            for index = 1:numel(obj.Owners)
                resolved = obj.Owners(index).Resolved;
                [resolved.States, valid] = resolved.States.remapIdentities(sourceIds, targetIds, sourceOwners, targetOwners);
                if ~valid, return, end
                if ~isempty(mapping), resolved.Diagnostics = yamada.model.SourceLocationUpdate.relocateDiagnostics(resolved.Diagnostics, mapping); end
                [resolved.Diagnostics, valid] = yamada.model.DocumentValidationProof.mapDiagnostics(resolved.Diagnostics, sourceOwners, targetOwners);
                if ~valid, return, end
                owners(end + 1) = struct("ComponentId", targetOwners(index), "Resolved", resolved); %#ok<AGROW>
            end
            diagnostics = obj.Diagnostics;
            if ~isempty(mapping), diagnostics = yamada.model.SourceLocationUpdate.relocateDiagnostics(diagnostics, mapping); end
            [diagnostics, valid] = yamada.model.DocumentValidationProof.mapDiagnostics(diagnostics, sourceOwners, targetOwners);
            if ~valid, return, end

            % The completed checks follow their owners to the live identities.
            checked = extractAfter(obj.Completed, "|");
            [found, positions] = ismember(checked, sourceOwners);
            if ~all(found | checked == ""), owners = struct("ComponentId", {}, "Resolved", {}); return, end
            completed = obj.Completed;
            completed(found) = extractBefore(completed(found), "|") + "|" + targetOwners(positions(found));
            result = yamada.validation.ValidationResult(diagnostics, completed); ready = true;
        end
    end
    methods (Static, Access = private)
        function values = propertyValues(owner)
            % propertyValues Compare stored primary values without retaining handles or identity-dependent metadata.
            arguments (Input)
                owner (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                values (1, :) struct
            end
            values = struct("Path", {}, "Kind", {}, "Value", {}, "Expression", {}, "Editable", {});
            for entry = owner.Properties
                values(end + 1) = struct("Path", entry.Path, "Kind", entry.ValueKind, "Value", {entry.LiteralValue}, ...
                    "Expression", entry.SourceExpression, "Editable", entry.IsEditable); %#ok<AGROW>
            end
            if ~isempty(values), [~, order] = sort(string({values.Path})); values = values(order); end
        end

        function [diagnostics, valid] = mapDiagnostics(diagnostics, source, target)
            % mapDiagnostics Bind structured diagnostic locations to live component identities without changing text offsets.
            arguments (Input)
                diagnostics yamada.model.Diagnostic
                source (1, :) string
                target (1, :) string
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
                valid (1, 1) logical
            end
            valid = true;
            for index = 1:numel(diagnostics)
                item = diagnostics(index); if strlength(item.ComponentId) == 0, continue, end
                owner = find(source == item.ComponentId, 1);
                if isempty(owner), valid = false; return, end
                diagnostics(index) = item.relocated(target(owner), item.SourceSpan);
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
