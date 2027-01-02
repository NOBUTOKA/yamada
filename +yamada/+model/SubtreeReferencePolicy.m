classdef SubtreeReferencePolicy
    % SubtreeReferencePolicy Validate allowlisted component references without evaluation.
    %   SelectedTab references must target direct tabs; SelectedObject references
    %   must target direct children whose kind shares the group's exclusive
    %   selection; ContextMenu references must target a context menu owned by
    %   the same document root. Names are read by ComponentReference, which
    %   accepts the spacing and continuations MATLAB allows around the dot.

    properties (Constant)
        % Paths - Properties whose value is a static reference to another component.
        Paths string = ["SelectedTab", "SelectedObject", "ContextMenu"]
    end

    methods (Static)
        function id = resolve(document, owner, path, expression)
            % resolve Identify one static app member and prove its property-specific scope.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                owner (1, 1) yamada.model.ComponentRecord
                path (1, 1) string
                expression (1, 1) string
            end
            arguments (Output)
                id (1, 1) string
            end
            name = yamada.source.ComponentReference.expressionName(expression);
            if strlength(name) == 0
                error("yamada:SubtreeReferencePolicy:UnsafeReference", "The reference is not a static component member.");
            end
            target = document.getComponentByName(name);
            if isempty(target)
                error("yamada:SubtreeReferencePolicy:UnsafeReference", "The referenced component does not exist.");
            end
            yamada.model.SubtreeReferencePolicy.validate(document, owner, path, target);
            id = target.Id;
        end

        function target = findTarget(document, owner, path, expression)
            % findTarget Return the recognized static reference target, or empty when the rules do not admit one.
            %   Unlike resolve, findTarget never throws, so callers that run after a
            %   source edit can drop an identity instead of failing the edit.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                owner (1, 1) yamada.model.ComponentRecord
                path (1, 1) string
                expression (1, 1) string
            end
            arguments (Output)
                target yamada.model.ComponentRecord
            end

            target = yamada.model.ComponentRecord.empty;
            name = yamada.source.ComponentReference.expressionName(expression);
            if strlength(name) == 0, return, end
            candidate = document.getComponentByName(name);
            if isempty(candidate) || ~yamada.model.SubtreeReferencePolicy.admits(document, owner, path, candidate), return, end
            target = candidate;
        end

        function result = admits(document, owner, path, target)
            % admits Test the property, type, hierarchy, and writability rules for one reference.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                owner (1, 1) yamada.model.ComponentRecord
                path (1, 1) string
                target (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                result (1, 1) logical
            end

            % The owner's source definition carries the catalog of its recorded release,
            % so a component unavailable in the running release is still checked.
            definition = yamada.model.ComponentRegistry.current().sourceDefinition(owner);
            switch path
                case "SelectedTab"
                    result = owner.Factory == "uitabgroup" && target.Factory == "uitab" && target.ParentId == owner.Id;
                case "SelectedObject"
                    result = target.ParentId == owner.Id && any(definition.SelectionMembers == target.Factory);
                case "ContextMenu"
                    result = target.Factory == "uicontextmenu" && target.ParentId == document.RootComponentId;
                otherwise
                    result = false;
            end
            if ~result, return, end
            property = definition.Properties(string({definition.Properties.Path}) == path);
            result = isscalar(property) && property.IsEditable;
        end

        function validate(document, owner, path, target)
            % validate Check the narrow property and hierarchy rules for one reference.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                owner (1, 1) yamada.model.ComponentRecord
                path (1, 1) string
                target (1, 1) yamada.model.ComponentRecord
            end
            if ~yamada.model.SubtreeReferencePolicy.admits(document, owner, path, target)
                error("yamada:SubtreeReferencePolicy:UnsafeReference", "The reference has an unsupported property, type or hierarchy scope.");
            end
        end

        function lines = assignments(document, components)
            % assignments Emit validated generated references after all target creation calls.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                components yamada.model.ComponentRecord
            end
            arguments (Output)
                lines string
            end
            lines = strings(1, 0);
            for owner = components
                for entry = owner.Properties
                    if ~isfield(entry.Metadata, "SubtreeReferenceId"), continue, end
                    target = document.getComponent(string(entry.Metadata.SubtreeReferenceId));
                    if isempty(target)
                        error("yamada:SubtreeReferencePolicy:UnsafeReference", "The reference target no longer exists.");
                    end
                    yamada.model.SubtreeReferencePolicy.validate(document, owner, entry.Path, target);
                    lines(end + 1) = "app." + owner.Name + "." + entry.Path + " = app." + target.Name + ";"; %#ok<AGROW>
                end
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
