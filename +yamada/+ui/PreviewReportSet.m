classdef PreviewReportSet
    % PreviewReportSet Hold the reports that describe one drawn Preview surface.
    %   Each report is keyed by the component and the item whose check produced
    %   it, so an update replaces exactly the reports of the checks it repeated:
    %   a check that now passes removes its report, and a report of an unchecked
    %   item stays. The set is a value; a caller changes a copy and adopts it only
    %   with the drawing it describes. Messages take the current component name.
    %
    %   Example:
    %       reports = yamada.ui.PreviewReportSet().addFailure("id", "Enable", "Invalid value.");
    %       diagnostics = reports.diagnostics(document);

    properties (Access = private)
        % Items lists the reports in drawing order. Item names the check: "configuration" of
        % the surface, or "position", "grid", "property", and "render" of one component.
        Items struct = struct("ComponentId", {}, "Item", {}, "Path", {}, "Detail", {})
        % Judged lists the drawn components whose placement was judged.
        Judged string = strings(1, 0)
    end

    methods
        function obj = retire(obj, ids)
            % retire Drop every report of components whose drawing was discarded.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewReportSet
                ids (1, :) string
            end
            arguments (Output)
                obj (1, 1) yamada.ui.PreviewReportSet
            end
            obj.Items(ismember(string({obj.Items.ComponentId}), ids)) = [];
            obj.Judged(ismember(obj.Judged, ids)) = [];
        end

        function obj = addConfigurationFailure(obj, detail)
            % addConfigurationFailure Report that the combined configuration of the surface is unknown.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewReportSet
                detail (1, 1) string
            end
            arguments (Output)
                obj (1, 1) yamada.ui.PreviewReportSet
            end
            obj = obj.add("", "configuration", "", detail);
        end

        function obj = addPlacement(obj, id, positionReason, gridReason)
            % addPlacement Record the placement judgment of one drawn component; an empty reason reports nothing.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewReportSet
                id (1, 1) string
                positionReason (1, 1) string
                gridReason (1, 1) string
            end
            arguments (Output)
                obj (1, 1) yamada.ui.PreviewReportSet
            end
            obj.Judged(end + 1) = id;
            if strlength(positionReason) > 0, obj = obj.add(id, "position", "", positionReason); end
            if strlength(gridReason) > 0, obj = obj.add(id, "grid", "", gridReason); end
        end

        function obj = addFailure(obj, id, path, detail)
            % addFailure Report a property that could not be applied, or the whole component when PATH is empty.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewReportSet
                id (1, 1) string
                path (1, 1) string
                detail (1, 1) string
            end
            arguments (Output)
                obj (1, 1) yamada.ui.PreviewReportSet
            end
            item = "property";
            if strlength(path) == 0, item = "render"; end
            obj = obj.add(id, item, path, detail);
        end

        function obj = clearWritten(obj, id, path)
            % clearWritten Drop the reports that a successful write of one property resolves.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewReportSet
                id (1, 1) string
                path (1, 1) string
            end
            arguments (Output)
                obj (1, 1) yamada.ui.PreviewReportSet
            end
            if isempty(obj.Items), return, end
            items = string({obj.Items.Item});
            resolved = items == "property" & string({obj.Items.Path}) == path;
            if path == "Position", resolved = resolved | items == "position"; end
            if any(path == ["RowHeight", "ColumnWidth", "Layout.Row", "Layout.Column"]), resolved = resolved | items == "grid"; end
            obj.Items(resolved & string({obj.Items.ComponentId}) == id) = [];
        end

        function result = hasFailure(obj, id, paths)
            % hasFailure Report whether a component failed to draw or to apply one of PATHS.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewReportSet
                id (1, 1) string
                paths (1, :) string
            end
            arguments (Output)
                result (1, 1) logical
            end
            items = obj.Items(string({obj.Items.ComponentId}) == id);
            result = any(string({items.Item}) == "render" | ...
                (string({items.Item}) == "property" & ismember(string({items.Path}), paths)));
        end

        function paths = failedPaths(obj, id)
            % failedPaths Return the properties a component failed to apply.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewReportSet
                id (1, 1) string
            end
            arguments (Output)
                paths (1, :) string
            end
            items = obj.Items(string({obj.Items.ComponentId}) == id & string({obj.Items.Item}) == "property");
            paths = reshape(string({items.Path}), 1, []);
        end

        function result = hasConfigurationFailure(obj)
            % hasConfigurationFailure Report whether the surface was drawn without its combined configuration.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewReportSet
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = any(string({obj.Items.Item}) == "configuration");
        end

        function [obj, valid] = settle(obj, document, affected)
            % settle Judge the placement of the AFFECTED drawn components again after a partial update.
            %   Placement depends on other components, such as an ancestor, so an
            %   edit can change it outside the scope it drew. AFFECTED names every
            %   component whose evaluated states may differ. A placement that
            %   became known without being drawn makes the surface stale; valid is
            %   then false and the surface must be drawn completely.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewReportSet
                document (1, 1) yamada.model.DocumentModel
                affected (1, :) string
            end
            arguments (Output)
                obj (1, 1) yamada.ui.PreviewReportSet
                valid (1, 1) logical
            end
            valid = true;
            affected = obj.Judged(ismember(obj.Judged, affected));
            placement = ismember(string({obj.Items.Item}), ["position", "grid"]) & ismember(string({obj.Items.ComponentId}), affected);
            earlier = obj.Items(placement);
            earlier = string({earlier.ComponentId}) + "|" + string({earlier.Item});
            obj.Items(placement) = [];
            obj.Judged(ismember(obj.Judged, affected)) = [];
            for id = affected
                states = document.getEffectivePropertyStates(id);
                obj = obj.addPlacement(id, yamada.model.PositionAliasPolicy.previewReason(states), ...
                    yamada.model.GridLayoutStatePolicy.previewReason(states));
            end
            current = string({obj.Items.ComponentId}) + "|" + string({obj.Items.Item});
            if ~all(ismember(earlier, current)), valid = false; return, end

            % Report in the order of a complete render: a component, its children, then its own failure.
            if numel(obj.Items) < 2, return, end
            [ids, first, last] = yamada.ui.PreviewReportSet.drawingOrder(document);
            order = zeros(numel(obj.Items), 2);
            for index = 1:numel(obj.Items)
                item = obj.Items(index);
                position = find(ids == item.ComponentId, 1);
                if isempty(position), continue, end
                order(index, :) = [first(position), find(["position", "grid", "property", "render"] == item.Item)];
                if item.Item == "render", order(index, 1) = last(position); end
            end
            [~, sorted] = sortrows(order);
            obj.Items = obj.Items(sorted);
        end

        function diagnostics = diagnostics(obj, document)
            % diagnostics Return the reports as warnings that name each component as it is named now.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewReportSet
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                diagnostics (1, :) yamada.model.Diagnostic
            end
            diagnostics = yamada.model.Diagnostic.empty(1, 0);
            for item = obj.Items
                name = "";
                component = document.getComponent(item.ComponentId);
                if ~isempty(component), name = component.Name; end
                switch item.Item
                    case "configuration"
                        code = "preview-grid-unknown"; message = "Cannot resolve combined grid initialization";
                    case "position"
                        code = "preview-position-unknown"; message = "Preview position is uncertain for " + name;
                    case "grid"
                        code = "preview-grid-unknown"; message = "Preview layout is uncertain for " + name;
                    case "property"
                        code = "preview-property-failed"; message = "Preview could not apply " + item.Path + " on " + name;
                    case "render"
                        code = "preview-render-failed"; message = "Preview could not render " + name;
                end
                diagnostics(end + 1) = yamada.model.Diagnostic(code, "warning", message + ": " + item.Detail, item.ComponentId); %#ok<AGROW>
            end
        end
    end

    methods (Access = private)
        function obj = add(obj, id, item, path, detail)
            % add Append one report in drawing order.
            arguments (Input)
                obj (1, 1) yamada.ui.PreviewReportSet
                id (1, 1) string
                item (1, 1) string
                path (1, 1) string
                detail (1, 1) string
            end
            arguments (Output)
                obj (1, 1) yamada.ui.PreviewReportSet
            end
            obj.Items(end + 1) = struct("ComponentId", id, "Item", item, "Path", path, "Detail", detail);
        end
    end

    methods (Static, Access = private)
        function [ids, first, last] = drawingOrder(document)
            % drawingOrder Return when a complete render starts and finishes each component.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                ids (1, :) string
                first (1, :) double
                last (1, :) double
            end
            ids = strings(1, 0); first = zeros(1, 0); last = zeros(1, 0);
            step = 0;
            visit(document.RootComponentId);

            function visit(id)
                % visit Number one component before and after its children.
                step = step + 1;
                position = numel(ids) + 1;
                ids(position) = id; first(position) = step; last(position) = step;
                for child = document.getComponent(id).Children
                    visit(child);
                end
                step = step + 1;
                last(position) = step;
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
