classdef HierarchyContextMenu < handle
    % HierarchyContextMenu Route tree context actions independently of selection.
    %   This adapter owns one editor menu and a transient right-click target. It
    %   requests document state and commands through narrow injected callbacks.

    properties (Access = private)
        Tree matlab.ui.container.Tree
        Menu matlab.ui.container.ContextMenu
        CallbackItem matlab.ui.container.Menu
        Registry yamada.model.ComponentRegistry
        DocumentFcn function_handle
        CommandFcn function_handle
        EditCommandFcn function_handle
        AvailabilityFcn function_handle
        EditItems matlab.ui.container.Menu = matlab.ui.container.Menu.empty
        Target yamada.ui.EventStamp = yamada.ui.EventStamp.empty
    end

    methods
        function obj = HierarchyContextMenu(figure, tree, registry, documentFcn, commandFcn, editCommandFcn, availabilityFcn)
            % HierarchyContextMenu Attach one shared native menu to an editor tree.
            arguments (Input)
                figure (1, 1) matlab.ui.Figure
                tree (1, 1) matlab.ui.container.Tree
                registry (1, 1) yamada.model.ComponentRegistry
                documentFcn (1, 1) function_handle
                commandFcn (1, 1) function_handle
                editCommandFcn (1, 1) function_handle = @(action, id) []
                availabilityFcn (1, 1) function_handle = @(action, id) struct("Enabled", false, "Reason", "Clipboard commands are unavailable.")
            end
            arguments (Output)
                obj (1, 1) yamada.ui.HierarchyContextMenu
            end
            % Retain narrow command seams separately from transient menu targeting.
            obj.Tree = tree;
            obj.Registry = registry;
            obj.DocumentFcn = documentFcn;
            obj.CommandFcn = commandFcn;
            obj.EditCommandFcn = editCommandFcn;
            obj.AvailabilityFcn = availabilityFcn;
            % A shared tree menu receives the native hit node even when it is unselected.
            obj.Menu = uicontextmenu(figure, "Tag", "yamada-hierarchy-context", ...
                "ContextMenuOpeningFcn", @(~, event) obj.opening(event));
            obj.CallbackItem = uimenu(obj.Menu, "Text", "Manage Callbacks...", ...
                "Tag", "yamada-manage-callbacks", "Enable", "off", ...
                "MenuSelectedFcn", @(~, ~) obj.invoke());
            % Before R2023b a tree menu opens only outside nodes and reports no hit node, so
            % those releases offer the menu from Preview only.
            if ~isMATLABReleaseOlderThan("R2023b"), tree.ContextMenu = obj.Menu; end
            for action = ["Copy", "Cut", "Paste", "Delete", "Add Colorbar"]
                obj.EditItems(end + 1) = uimenu(obj.Menu, "Text", action, ...
                    "Tag", "yamada-context-" + replace(lower(action)," ","-"), "Enable", "off", ...
                    "MenuSelectedFcn", @(~, ~) obj.invokeEdit(action));
            end
        end

        function openForComponent(obj, id, position)
            % openForComponent Open the shared native menu for a Preview hit target.
            arguments (Input)
                obj (1, 1) yamada.ui.HierarchyContextMenu
                id (1, 1) string
                position (1, 2) double {mustBeFinite}
            end
            obj.prepare(id);
            if isscalar(obj.Target)
                open(obj.Menu, position(1), position(2));
            end
        end

        function reset(obj)
            % reset Invalidate a context target before hierarchy or document replacement.
            arguments (Input)
                obj (1, 1) yamada.ui.HierarchyContextMenu
            end
            obj.Target = yamada.ui.EventStamp.empty;
            if ~isempty(obj.CallbackItem) && isvalid(obj.CallbackItem)
                obj.CallbackItem.Enable = "off";
            end
            for item = obj.EditItems(:)'
                if isvalid(item), item.Enable = "off"; end
            end
        end

        function delete(obj)
            % delete Release the editor menu and its transient target.
            obj.reset();
            if ~isempty(obj.Menu) && isvalid(obj.Menu), delete(obj.Menu), end
        end
    end

    methods (Access = private)
        function opening(obj, event)
            % opening Capture native right-click event data without changing selection.
            arguments (Input)
                obj (1, 1) yamada.ui.HierarchyContextMenu
                event
            end
            obj.reset();
            info = event.InteractionInformation;
            node = info.Node;
            if isempty(node) || ~isscalar(node) || ~isvalid(node), return, end

            % Reject foreign nodes and resolve only the supplied native hit target.
            parent = node.Parent;
            while isa(parent, "matlab.ui.container.TreeNode"), parent = parent.Parent; end
            if parent ~= obj.Tree, return, end
            obj.prepare(string(node.NodeData));
        end

        function prepare(obj, id)
            % prepare Resolve one explicit target for both editor surfaces.
            arguments (Input)
                obj (1, 1) yamada.ui.HierarchyContextMenu
                id (1, 1) string
            end
            obj.reset();
            document = obj.DocumentFcn();
            if isempty(document), return, end
            component = document.getComponent(id);
            if isempty(component), return, end
            parentFactory = "";
            if strlength(component.ParentId) > 0
                parentComponent = document.getComponent(component.ParentId);
                if ~isempty(parentComponent), parentFactory = parentComponent.Factory; end
            end
            callbacks = yamada.model.PropertyDefinition.empty;
            if ~component.isReleaseUnavailable()
                callbacks = obj.Registry.getEffectiveCallbacks(component.Factory, parentFactory, component.CreationArguments);
            end
            % The menu holds its own target, so later selection changes cannot redirect it.
            obj.Target = yamada.ui.EventStamp(document, component.Id, []);
            if ~isempty(callbacks), obj.CallbackItem.Enable = "on"; end
            actions = ["Copy", "Cut", "Paste", "Delete", "Add Colorbar"];
            for index = 1:numel(actions)
                state = obj.AvailabilityFcn(actions(index), component.Id);
                obj.EditItems(index).Enable = state.Enabled;
                if actions(index) == "Add Colorbar"
                    obj.EditItems(index).Visible = any(component.Factory == yamada.model.ColorbarDefinition.Targets);
                end
                obj.EditItems(index).UserData = state;
            end
        end

        function invokeEdit(obj, action)
            % invokeEdit Revalidate right-click identity and availability before shared dispatch.
            arguments (Input)
                obj (1, 1) yamada.ui.HierarchyContextMenu
                action (1, 1) string
            end
            if ~obj.isTargetCurrent(), obj.reset(); return, end
            id = obj.Target.ComponentId;
            state = obj.AvailabilityFcn(action, id);
            if state.Enabled, obj.EditCommandFcn(action, id); end
        end

        function invoke(obj)
            % invoke Revalidate the captured document and component before dispatch.
            arguments (Input)
                obj (1, 1) yamada.ui.HierarchyContextMenu
            end
            if ~obj.isTargetCurrent(), obj.reset(); return, end
            obj.CommandFcn(obj.Target.ComponentId);
        end

        function tf = isTargetCurrent(obj)
            % isTargetCurrent Confirm the captured target still belongs to the displayed document.
            arguments (Input)
                obj (1, 1) yamada.ui.HierarchyContextMenu
            end
            arguments (Output)
                tf (1, 1) logical
            end
            document = obj.DocumentFcn();
            tf = isscalar(obj.Target) && ~isempty(document) && obj.Target.isCurrent(document, []);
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
