classdef GridLayoutOverlayDataBuilder
    % GridLayoutOverlayDataBuilder Build safe, geometry-backed grid overlay payloads.
    %   This utility combines model-owned IDs and literal placement data with
    %   public pixel geometry from editor-owned preview controls. It does not
    %   mutate a document, execute source code, or rely on MATLAB internals.
    %
    %   Example:
    %       data = builder.build(document, handles, panel, gridId, selectedId, 1);

    methods
        function [inputs, safe] = cacheInputs(~, document, gridId)
            % cacheInputs Project immutable model dependencies used by one grid overlay payload.
            arguments (Input)
                ~
                document (1, 1) yamada.model.DocumentModel
                gridId (1, 1) string
            end
            arguments (Output)
                inputs (1, 1) struct
                safe (1, 1) logical
            end
            % Record the catalog handle the document was evaluated with; distinct catalogs never share results.
            [token, ~] = document.evaluationContext().revisionToken();
            inputs = struct();
            grid = document.getComponent(gridId);
            safe = ~isempty(grid) && grid.Factory == "uigridlayout";
            if ~safe, return, end

            % Effective tracks retain initialization effects; child placement stays source-explicit.
            states = yamada.ui.GridLayoutOverlayDataBuilder.trackStates(document, grid, true);
            resolutions = yamada.model.PropertyState.empty;
            for state = states
                if any(state.Definition.Path == ["RowHeight", "ColumnWidth"])
                    resolutions(end + 1) = state.Resolution; %#ok<AGROW>
                end
            end
            children = struct("Id", {}, "Present", {}, "Editable", {}, "Row", {}, "Column", {});
            for id = reshape(grid.Children, 1, [])
                child = document.getComponent(id);
                item = struct("Id", id, "Present", ~isempty(child), "Editable", false, ...
                    "Row", struct(), "Column", struct());
                if ~isempty(child)
                    item.Editable = child.IsEditable;
                    item.Row = yamada.ui.GridLayoutOverlayDataBuilder.entryInputs(child, "Layout.Row");
                    item.Column = yamada.ui.GridLayoutOverlayDataBuilder.entryInputs(child, "Layout.Column");
                end
                children(end + 1) = item; %#ok<AGROW>
            end
            inputs = struct("Registry", token.Registry, "Id", grid.Id, ...
                "Editable", grid.IsEditable, "Tracks", resolutions, ...
                "Row", yamada.ui.GridLayoutOverlayDataBuilder.entryInputs(grid, "RowHeight"), ...
                "Column", yamada.ui.GridLayoutOverlayDataBuilder.entryInputs(grid, "ColumnWidth"), ...
                "Children", children);
        end

        function data = build(~, document, previewHandles, previewPanel, ...
                activeGridId, selectedComponentId, revision, resolveTracks, snapshot)
            % build Return one versioned overlay payload for the active Grid Layout.
            %   Track sizes are resolved from the model only when resolveTracks is true;
            %   otherwise the payload carries measured geometry without editable tracks.
            arguments (Input)
                ~
                document (1, 1) yamada.model.DocumentModel
                previewHandles dictionary
                previewPanel
                activeGridId (1, 1) string
                selectedComponentId (1, 1) string
                revision (1, 1) double
                resolveTracks (1, 1) logical = false
                snapshot (1, 1) struct = struct()
            end
            arguments (Output)
                data (1, 1) struct
            end

            data = yamada.ui.GridLayoutOverlayDataBuilder.emptyData(revision, activeGridId);
            grid = document.getComponent(activeGridId);
            if isempty(grid) || grid.Factory ~= "uigridlayout" || ...
                    ~isKey(previewHandles, activeGridId)
                data.readOnlyReason = "The selected Grid Layout is not available in Safe Preview.";
                return
            end
            preview = previewHandles(activeGridId);
            if ~isvalid(preview) || ~isa(preview, "matlab.ui.container.GridLayout")
                data.readOnlyReason = "The selected Grid Layout preview is unavailable.";
                return
            end

            if isempty(fieldnames(snapshot))
                snapshot = yamada.ui.GridLayoutOverlayDataBuilder.nativeInputs(previewHandles, previewPanel);
            end
            item = yamada.ui.GridLayoutOverlayDataBuilder.snapshotItem(snapshot, activeGridId);
            [outerBounds, innerBounds, geometryMessage] = ...
                yamada.ui.GridLayoutOverlayDataBuilder.gridBounds(item);
            if strlength(geometryMessage) > 0
                data.readOnlyReason = geometryMessage;
                data.geometryPending = true;
                return
            end
            data.outerBounds = outerBounds;
            data.innerBounds = innerBounds;

            % Both axes consume one model state; native geometry stays freshly measured.
            states = yamada.ui.GridLayoutOverlayDataBuilder.trackStates(document, grid, resolveTracks);
            [rowValue, rowEditable, rowReason] = ...
                yamada.ui.GridLayoutOverlayDataBuilder.trackValue(grid, item, "RowHeight", states, resolveTracks);
            [columnValue, columnEditable, columnReason] = ...
                yamada.ui.GridLayoutOverlayDataBuilder.trackValue(grid, item, "ColumnWidth", states, resolveTracks);
            if strlength(rowReason) > 0 || strlength(columnReason) > 0
                data.readOnlyReason = yamada.ui.GridLayoutOverlayDataBuilder.joinMessages( ...
                    [rowReason columnReason]);
                return
            end
            rowTracks = yamada.model.GridTrackList.describe(rowValue);
            columnTracks = yamada.model.GridTrackList.describe(columnValue);
            data.rowTracks = yamada.ui.GridLayoutOverlayDataBuilder.decorateTracks( ...
                rowTracks, rowEditable);
            data.columnTracks = yamada.ui.GridLayoutOverlayDataBuilder.decorateTracks( ...
                columnTracks, columnEditable);
            % Track read-only state belongs to each header; child placement remains independent.
            data.editable = grid.IsEditable;

            % Publish child rectangles even when track boundaries cannot be resolved.
            [data.children, expectedChildren] = yamada.ui.GridLayoutOverlayDataBuilder.children( ...
                document, previewHandles, snapshot, grid, selectedComponentId);
            measurementChildren = yamada.ui.GridLayoutOverlayDataBuilder.outerMeasurementChildren( ...
                data.children, snapshot);

            budget = tic;
            [rowBounds, rowMessage, rowPending] = yamada.ui.GridLayoutOverlayDataBuilder.trackBounds( ...
                rowTracks, innerBounds, double(item.RowSpacing), true, measurementChildren, expectedChildren, budget);
            [columnBounds, columnMessage, columnPending] = yamada.ui.GridLayoutOverlayDataBuilder.trackBounds( ...
                columnTracks, innerBounds, double(item.ColumnSpacing), false, measurementChildren, expectedChildren, budget);
            if strlength(rowMessage) > 0 || strlength(columnMessage) > 0
                data.readOnlyReason = yamada.ui.GridLayoutOverlayDataBuilder.joinMessages( ...
                    [rowMessage columnMessage]);
                data.geometryPending = rowPending || columnPending;
                return
            end
            data.rowBoundaries = rowBounds;
            data.columnBoundaries = columnBounds;
            for index = 1:size(rowBounds, 1)
                data.rowTracks(index).bounds = rowBounds(index, :);
            end
            for index = 1:size(columnBounds, 1)
                data.columnTracks(index).bounds = columnBounds(index, :);
            end
            data.geometryAvailable = true;
        end
    end

    methods (Static)
        function stamp = nativeInputs(previewHandles, previewPanel)
            % nativeInputs Capture raw dimensions and public pixel geometry used by grid measurements.
            arguments (Input)
                previewHandles dictionary
                previewPanel
            end
            arguments (Output)
                stamp (1, 1) struct
            end
            origin = [NaN NaN];
            reference = NaN(1, 4);
            safe = false;
            try
                reference = double(getpixelposition(previewPanel, true));
                origin = reference(1:2);
                safe = all(isfinite(reference));
            catch
                % Incomplete native reference geometry always invalidates cached measurements.
            end
            % Sorted identities keep stamps independent of handle insertion order.
            ids = sort(keys(previewHandles))';
            controls = cell(1, numel(ids));
            parents = {previewPanel};
            for index = 1:numel(ids)
                preview = previewHandles(ids(index));
                controls{index} = yamada.ui.GridLayoutOverlayDataBuilder.nativeItem(preview, ids(index), origin);
                safe = safe && controls{index}.pixelValid;
                if ~isvalid(preview), continue, end

                % Include unmapped preview surfaces and every intervening parent exactly once.
                parent = preview.Parent;
                while ~isempty(parent) && isvalid(parent)
                    if any(cellfun(@(item) item == parent, parents)), break, end
                    parents{end + 1} = parent; %#ok<AGROW>
                    parent = parent.Parent;
                end
            end
            ancestors = cell(1, numel(parents));
            for index = 1:numel(parents)
                match = find(cellfun(@(item) item.handle == parents{index}, controls), 1);
                if parents{index} == previewPanel
                    ancestors{index} = yamada.ui.GridLayoutOverlayDataBuilder.nativeItem( ...
                        parents{index}, string(index), origin, reference);
                elseif isempty(match)
                    ancestors{index} = yamada.ui.GridLayoutOverlayDataBuilder.nativeItem(parents{index}, string(index), origin);
                else
                    ancestors{index} = controls{match};
                end
                safe = safe && ancestors{index}.pixelValid;
            end
            stamp = struct("Controls", {controls}, "Ancestors", {ancestors}, "Cacheable", safe);
        end
        function item = snapshotItem(snapshot, id)
            % snapshotItem Resolve one measured component without reading native geometry again.
            arguments (Input)
                snapshot (1, 1) struct
                id (1, 1) string
            end
            arguments (Output)
                item (1, 1) struct
            end
            item = struct("pixelValid", false);
            for index = 1:numel(snapshot.Controls)
                if snapshot.Controls{index}.id == id
                    item = snapshot.Controls{index}; return
                end
            end
        end

    end

    methods (Static, Access = private)
        function inputs = entryInputs(component, path)
            % entryInputs Copy only explicit literal, expression, and editability inputs consumed by the overlay.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                path (1, 1) string
            end
            arguments (Output)
                inputs (1, 1) struct
            end
            entry = component.getProperty(path);
            inputs = struct("Present", ~isempty(entry), "Kind", "", "Value", [], ...
                "Expression", "", "Editable", false);
            if isempty(entry), return, end
            inputs.Kind = entry.ValueKind;
            inputs.Value = entry.LiteralValue;
            inputs.Expression = entry.SourceExpression;
            inputs.Editable = entry.IsEditable;
        end

        function states = trackStates(document, grid, resolveTracks)
            % trackStates Resolve both axes together only when at least one literal axis can be displayed.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                grid (1, 1) yamada.model.ComponentRecord
                resolveTracks (1, 1) logical
            end
            arguments (Output)
                states struct
            end
            states = struct([]);
            if resolveTracks
                rowEntry = grid.getProperty("RowHeight");
                columnEntry = grid.getProperty("ColumnWidth");
                if isempty(rowEntry) || rowEntry.ValueKind == "literal" || ...
                        isempty(columnEntry) || columnEntry.ValueKind == "literal"
                    states = document.getEffectivePropertyStates(grid.Id);
                end
            end
        end

        function item = nativeItem(preview, id, origin, absolutePixels)
            % nativeItem Retain native dimensions, fit decorations, track inputs, and parent identity.
            arguments (Input)
                preview
                id (1, 1) string
                origin (1, 2) double
                absolutePixels double = []
            end
            arguments (Output)
                item (1, 1) struct
            end
            item = struct("id", id, "valid", isvalid(preview), "pixels", [], "pixelValid", false, "handle", {preview});
            if ~item.valid, return, end
            try
                pixels = absolutePixels;
                if isempty(pixels), pixels = double(getpixelposition(preview, true)); end
                pixels(1:2) = pixels(1:2) - origin;
                item.pixels = pixels;
                item.pixelValid = all(isfinite(pixels));
            catch
                % A failed native observation prevents reuse until a complete observation succeeds.
            end
            if isprop(preview, "Parent"), item.parent = preview.Parent; end
            for property = yamada.model.PositionGeometry.RectanglePaths
                if isprop(preview, property), item.(property) = double(preview.(property)); end
            end
            if isprop(preview, "Units"), item.units = string(preview.Units); end
            if isprop(preview, "SelectedTab"), item.tab = preview.SelectedTab; end
            if isa(preview, "matlab.ui.container.GridLayout")
                item.RowHeight = preview.RowHeight;
                item.ColumnWidth = preview.ColumnWidth;
                item.RowSpacing = preview.RowSpacing;
                item.ColumnSpacing = preview.ColumnSpacing;
            end
        end

        function data = emptyData(revision, activeGridId)
            % emptyData Create a JSON-safe payload when no editable geometry is available.
            data = struct("revision", revision, "activeGridId", char(activeGridId), ...
                "editable", false, "readOnlyReason", "", ...
                "geometryAvailable", false, "geometryPending", false, ...
                "outerBounds", zeros(1, 4), "innerBounds", zeros(1, 4), ...
                "rowBoundaries", zeros(0, 4), "columnBoundaries", zeros(0, 4), ...
                "rowTracks", yamada.ui.GridLayoutOverlayDataBuilder.emptyTracks(), ...
                "columnTracks", yamada.ui.GridLayoutOverlayDataBuilder.emptyTracks(), ...
                "children", yamada.ui.GridLayoutOverlayDataBuilder.emptyChildren());
        end

        function tracks = emptyTracks()
            % emptyTracks Return a consistently shaped empty track collection.
            tracks = struct("index", {}, "kind", {}, "value", {}, "label", {}, ...
                "editable", {}, "bounds", {});
        end

        function children = emptyChildren()
            % emptyChildren Return a consistently shaped empty immediate-child collection.
            children = struct("id", {}, "rowStart", {}, "rowEnd", {}, ...
                "columnStart", {}, "columnEnd", {}, "bounds", {}, ...
                "placementMode", {}, "selected", {}, "editable", {});
        end

        function message = joinMessages(messages)
            % joinMessages Join only populated validation messages.
            arguments (Input)
                messages string
            end
            arguments (Output)
                message (1, 1) string
            end

            message = strjoin(messages(strlength(messages) > 0), " ");
        end

        function [outerBounds, innerBounds, message] = gridBounds(item)
            % gridBounds Convert one shared grid observation into inner and outer rectangles.
            outerBounds = zeros(1, 4);
            innerBounds = zeros(1, 4);
            message = "Grid geometry is not available yet.";
            if ~item.pixelValid || ~isfield(item, "InnerPosition") || ~isfield(item, "Position"), return, end
            outerBounds = item.pixels;
            innerPosition = item.InnerPosition;
            position = item.Position;
            if any(~isfinite([outerBounds innerPosition])) || any(outerBounds(3:4) <= 0) || ...
                    any(innerPosition(3:4) <= 0), return, end
            innerBounds = [outerBounds(1:2) + innerPosition(1:2) - position(1:2), innerPosition(3:4)];
            message = "";
        end

        function [value, editable, reason] = trackValue(grid, item, path, states, resolveTracks)
            % trackValue Prefer shared effective tracks while retaining explicit edit ownership.
            arguments (Input)
                grid (1, 1) yamada.model.ComponentRecord
                item (1, 1) struct
                path (1, 1) string
                states struct
                resolveTracks (1, 1) logical
            end
            arguments (Output)
                value
                editable (1, 1) logical
                reason (1, 1) string
            end

            value = [];
            editable = grid.IsEditable;
            reason = "";
            entry = grid.getProperty(path);
            if ~isempty(entry)
                if entry.ValueKind ~= "literal"
                    editable = false;
                    reason = path + " is source-backed and cannot be edited safely.";
                    return
                end
                value = entry.LiteralValue;
            else
                value = item.(char(path));
            end
            if resolveTracks
                state = states(arrayfun(@(item) item.Definition.Path == path, states));
                if isempty(state) || ~state.Resolution.IsKnown
                    editable = false;
                    reason = path + " depends on unresolved grid placement.";
                    return
                end
                value = state.Resolution.EffectiveValue;
                editable = editable && state.Resolution.IsEditable;
            end
            message = yamada.model.GridTrackList.validate(value);
            if strlength(message) > 0
                editable = false;
                reason = path + " is not a supported literal: " + message;
            end
        end

        function tracks = decorateTracks(descriptions, editable)
            % decorateTracks Add stable indices and canvas-editability to normalized tokens.
            tracks = yamada.ui.GridLayoutOverlayDataBuilder.emptyTracks();
            for index = 1:numel(descriptions)
                tracks(end + 1) = struct("index", index, ...
                    "kind", char(descriptions(index).kind), ...
                    "value", descriptions(index).value, ...
                    "label", char(descriptions(index).label), ...
                    "editable", editable, "bounds", zeros(1, 4)); %#ok<AGROW>
            end
        end

        function [bounds, message, pending] = trackBounds(tracks, innerBounds, spacing, rows, children, expectedChildren, budget)
            % trackBounds Reconstruct track rectangles from public Safe Preview measurements.
            arguments (Input)
                tracks struct
                innerBounds (1, 4) double
                spacing (1, 1) double
                rows (1, 1) logical
                children struct
                expectedChildren (1, 1) double
                budget (1, 1) uint64
            end
            arguments (Output)
                bounds double
                message (1, 1) string
                pending (1, 1) logical
            end
            bounds = zeros(0, 4);
            message = "";
            pending = false;
            if ~isfinite(spacing) || spacing < 0
                message = "Grid spacing is not available for boundary reconstruction.";
                return
            end
            if isempty(tracks)
                message = "The grid has no tracks.";
                return
            end
            if rows
                available = innerBounds(4);
            else
                available = innerBounds(3);
            end
            count = numel(tracks);
            if ~any(string({tracks.kind}) == "fit")
                [sizes, message] = yamada.ui.GridLayoutOverlayDataBuilder.nonFitTrackSizes( ...
                    tracks, available, spacing);
                if strlength(message) == 0
                    bounds = yamada.ui.GridLayoutOverlayDataBuilder.trackRectangles( ...
                        sizes, innerBounds, spacing, rows);
                end
                return
            end
            gaps = repmat(spacing, 1, count - 1);
            collapsed = false(1, count);
            if spacing > 0 && numel(children) == expectedChildren
                collapsed = yamada.ui.GridLayoutOverlayDataBuilder.collapsedSpanTracks(children, count, rows);
                gaps(collapsed(1:end-1)) = 0;
                if collapsed(end)
                    lastGap = find(gaps > 0, 1, "last");
                    gaps(lastGap) = 0;
                end
            end
            gapPrefix = [0, cumsum(gaps)];
            equations = zeros(0, count);
            values = zeros(0, 1);

            % Fixed literals are direct equations for their realized track sizes.
            for index = 1:numel(tracks)
                if tracks(index).kind == "fixed"
                    equation = zeros(1, count);
                    equation(index) = 1;
                    equations(end + 1, :) = equation; %#ok<AGROW>
                    values(end + 1, 1) = tracks(index).value; %#ok<AGROW>
                end
            end

            % Flexible literals share a common realized pixels-per-weight ratio.
            flexible = find(string({tracks.kind}) == "flexible");
            for index = 2:numel(flexible)
                first = flexible(1);
                current = flexible(index);
                equation = zeros(1, count);
                equation(first) = tracks(current).value;
                equation(current) = -tracks(first).value;
                equations(end + 1, :) = equation; %#ok<AGROW>
                values(end + 1, 1) = 0; %#ok<AGROW>
            end

            % Combine same-track child rectangles before creating one fit observation.
            [observed, extents, occupied, implicit] = ...
                yamada.ui.GridLayoutOverlayDataBuilder.measuredTrackExtents(children, count, rows);
            kinds = string({tracks.kind});
            fit = kinds == "fit";
            emptyFit = ~occupied & ~implicit;
            for index = 1:count
                if ~fit(index) && ~collapsed(index), continue, end
                equation = zeros(1, count);
                equation(index) = 1;
                if collapsed(index)
                    equations(end + 1, :) = equation; %#ok<AGROW>
                    values(end + 1, 1) = 0; %#ok<AGROW>
                end
                if ~fit(index), continue, end
                if observed(index)
                    equations(end + 1, :) = equation; %#ok<AGROW>
                    values(end + 1, 1) = extents(index); %#ok<AGROW>
                elseif emptyFit(index)
                    % An explicitly empty R2024a fit track has a collapsed extent.
                    equations(end + 1, :) = equation; %#ok<AGROW>
                    values(end + 1, 1) = 0; %#ok<AGROW>
                end
            end

            % Fit tracks may overflow the interior, leaving no space for flexible tracks.
            if ~isempty(flexible)
                interior = available - gapPrefix(end);
                minimum = sum([tracks(kinds == "fixed").value]) + sum(extents(fit & observed));
                equation = ones(1, count);
                if all(observed(fit) | emptyFit(fit) | collapsed(fit)) && minimum > interior
                    equation = zeros(1, count);
                    equation(flexible) = 1;
                    interior = 0;
                end
                equations(end + 1, :) = equation;
                values(end + 1, 1) = interior;
            end

            % Spanning children constrain their aggregate measured extent and occupied endpoints.
            endpoints = zeros(0, count);
            offsets = zeros(0, 1);
            for index = 1:numel(children)
                child = children(index);
                [start, finish, extent] = yamada.ui.GridLayoutOverlayDataBuilder.axisSpan( ...
                    child, rows);
                if start < 1 || finish <= start || finish > count || ~isfinite(extent)
                    continue
                end
                equation = zeros(1, count);
                equation(start:finish) = 1;
                equations(end + 1, :) = equation; %#ok<AGROW>
                values(end + 1, 1) = extent - (gapPrefix(finish) - gapPrefix(start));
                if rows
                    leading = innerBounds(2) + innerBounds(4) - (child.bounds(2) + extent);
                else
                    leading = child.bounds(1) - innerBounds(1);
                end
                equation = zeros(1, count);
                equation(1:start-1) = 1;
                endpoints(end + 1, :) = equation; %#ok<AGROW>
                offsets(end + 1, 1) = leading - gapPrefix(start); %#ok<AGROW>
            end

            if rank(equations) < count && numel(children) == expectedChildren
                equations = [equations; endpoints];
                values = [values; offsets];
            end
            tolerance = max(1.5, 1e-8 * max([available; abs(values); 1]));
            if rank(equations) < count
                if numel(children) < expectedChildren
                    message = "Track boundaries are waiting for realized child geometry.";
                    pending = true;
                    return
                end
                [sizes, resolved, timedOut] = yamada.ui.GridLayoutOverlayDataBuilder.distributeTracks( ...
                    equations, values, tolerance, budget);
                if ~resolved
                    message = "Track boundaries are unavailable because realized geometry is ambiguous.";
                    if timedOut
                        message = "Track boundary allocation did not converge within the layout budget.";
                    end
                    return
                end
            else
                sizes = equations \ values;
            end

            if any(~isfinite(sizes)) || any(sizes < -tolerance) || ...
                    norm(equations * max(sizes, 0) - values, inf) > tolerance
                message = "Track boundaries do not agree with realized grid geometry.";
                pending = true;
                return
            end
            sizes = max(sizes, 0).';

            bounds = yamada.ui.GridLayoutOverlayDataBuilder.trackRectangles( ...
                sizes, innerBounds, [gaps 0], rows);
        end

        function collapsed = collapsedSpanTracks(children, count, rows)
            % collapsedSpanTracks Infer zero extent between coincident measured span edges.
            arguments (Input)
                children struct
                count (1, 1) double
                rows (1, 1) logical
            end
            arguments (Output)
                collapsed (1, :) logical
            end
            % Index each edge by its boundary in the cumulative sequence of tracks.
            % A tied pair of distinct leading or trailing edges bounds a zero-length run.
            edges = NaN(count + 1, 2);
            axis = 1 + double(rows);
            for child = children
                [first, last, extent] = yamada.ui.GridLayoutOverlayDataBuilder.axisSpan(child, rows);
                if first < 1 || last <= first || last > count || ~isfinite(extent), continue, end
                leading = child.bounds(axis);
                trailing = leading + extent;
                if rows
                    [leading, trailing] = deal(trailing, leading);
                end
                edges(first, 1) = leading;
                edges(last+1, 2) = trailing;
            end
            collapsed = false(1, count);
            for side = 1:2
                known = find(isfinite(edges(:, side)));
                for index = 2:numel(known)
                    first = known(index-1);
                    last = known(index);
                    if abs(edges(first, side) - edges(last, side)) <= 1e-6
                        collapsed(first:last-1) = true;
                    end
                end
            end
        end

        function [sizes, resolved, timedOut] = distributeTracks(equations, values, tolerance, budget)
            % distributeTracks Split bounded ambiguous intervals while respecting measured spans.
            arguments (Input)
                equations double
                values (:, 1) double
                tolerance (1, 1) double
                budget (1, 1) uint64
            end
            arguments (Output)
                sizes (:, 1) double
                resolved (1, 1) logical
                timedOut (1, 1) logical
            end
            count = size(equations, 2);
            sizes = zeros(count, 1);
            resolved = false;
            timedOut = false;
            prefix = tril(ones(count));
            directions = null(equations);
            fixed = all(abs(prefix * directions) <= 1e-9 * count, 2);
            if ~fixed(end), return, end

            % Preserve every determined cumulative extent and prefer equal unknown sizes within it.
            inverse = pinv(equations);
            reference = inverse * values;
            boundaries = [0; find(fixed)];
            positions = [0; prefix(fixed, :) * reference];
            target = zeros(count, 1);
            for index = 2:numel(boundaries)
                range = boundaries(index-1)+1:boundaries(index);
                determined = all(abs(directions(range, :)) <= 1e-9 * count, 2);
                target(range(determined)) = reference(range(determined));
                unknown = range(~determined);
                if ~isempty(unknown)
                    target(unknown) = (positions(index) - positions(index-1) - ...
                        sum(target(range(determined)))) / numel(unknown);
                end
            end
            candidate = target + inverse * (values - equations * target);
            numericTolerance = 1e-8 * max(1, norm(candidate, inf));
            if any(~isfinite(candidate)) || norm(equations * candidate - values, inf) > tolerance
                return
            end
            if all(candidate >= -numericTolerance)
                sizes = max(candidate, 0);
                resolved = norm(equations * sizes - values, inf) <= tolerance;
                return
            end

            % Dykstra projection retains the equal-share objective under nonnegative bounds.
            % Project onto the affine set represented by the measured least-squares solution.
            fitted = equations * reference;
            current = target;
            affineCorrection = zeros(count, 1);
            boundCorrection = zeros(count, 1);
            bestDistance = inf;
            while toc(budget) < 0.5
                previous = current;
                input = current + affineCorrection;
                projected = input + inverse * (fitted - equations * input);
                affineCorrection = input - projected;
                input = projected + boundCorrection;
                current = max(input, 0);
                boundCorrection = input - current;
                residual = norm(equations * current - values, inf);
                if residual <= tolerance
                    distance = norm(current - target);
                    if distance < bestDistance
                        sizes = current;
                        resolved = true;
                        bestDistance = distance;
                    end
                end
                if norm(equations * current - fitted, inf) <= numericTolerance && ...
                        norm(current - previous, inf) <= numericTolerance
                    sizes = current;
                    resolved = residual <= tolerance;
                    return
                end
            end
            timedOut = true;
        end

        function [observed, extents, occupied, implicit] = measuredTrackExtents(children, trackCount, rows)
            % measuredTrackExtents Group nonspanning realized child rectangles by track.
            extents = zeros(1, trackCount);
            occupied = false(1, trackCount);
            implicit = false;
            lower = inf(1, trackCount);
            upper = -inf(1, trackCount);
            for index = 1:numel(children)
                child = children(index);
                [start, finish, ~] = yamada.ui.GridLayoutOverlayDataBuilder.axisSpan(child, rows);
                if start < 1 || finish < start || finish > trackCount
                    implicit = true;
                    continue
                end
                occupied(start:finish) = true;
                if start ~= finish
                    continue
                end
                if rows
                    childLower = child.bounds(2);
                    childUpper = child.bounds(2) + child.bounds(4);
                else
                    childLower = child.bounds(1);
                    childUpper = child.bounds(1) + child.bounds(3);
                end
                if ~isfinite(childLower) || ~isfinite(childUpper) || childUpper < childLower
                    implicit = true;
                    continue
                end
                lower(start) = min(lower(start), childLower);
                upper(start) = max(upper(start), childUpper);
            end
            observed = isfinite(lower) & isfinite(upper);
            extents(observed) = upper(observed) - lower(observed);
        end

        function measured = outerMeasurementChildren(children, snapshot)
            % outerMeasurementChildren Share decorated bounds and measured parent origins for fit tracks.
            measured = children;
            for index = 1:numel(measured)
                item = yamada.ui.GridLayoutOverlayDataBuilder.snapshotItem(snapshot, string(measured(index).id));
                if ~isfield(item, "OuterPosition") || ~isfield(item, "parent"), continue, end
                for parentIndex = 1:numel(snapshot.Ancestors)
                    parent = snapshot.Ancestors{parentIndex};
                    if parent.handle ~= item.parent || ~parent.pixelValid, continue, end
                    rectangle = item.OuterPosition;
                    rectangle(1:2) = rectangle(1:2) + parent.pixels(1:2) - 1;
                    if all(isfinite(rectangle)) && all(rectangle(3:4) > 0)
                        measured(index).bounds = rectangle;
                    end
                    break
                end
            end
        end

        function [sizes, message] = nonFitTrackSizes(tracks, available, spacing)
            % nonFitTrackSizes Reconstruct fixed and flexible tracks without control-size inference.
            sizes = zeros(1, numel(tracks));
            message = "";
            fixed = 0;
            weights = 0;
            for index = 1:numel(tracks)
                if tracks(index).kind == "fixed"
                    fixed = fixed + tracks(index).value;
                    sizes(index) = tracks(index).value;
                else
                    weights = weights + tracks(index).value;
                end
            end
            remaining = available - fixed - spacing * max(numel(tracks) - 1, 0);
            if remaining < -eps(max(available, 1))
                message = "Track sizes exceed the realized grid interior.";
                return
            end
            if any(string({tracks.kind}) == "flexible") && weights <= 0
                message = "Flexible track boundaries are ambiguous because their total weight is zero.";
                return
            end
            for index = 1:numel(tracks)
                if tracks(index).kind == "flexible"
                    sizes(index) = max(remaining, 0) * tracks(index).value / weights;
                end
            end
        end

        function bounds = trackRectangles(sizes, innerBounds, spacing, rows)
            % trackRectangles Convert ordered track sizes into preview-panel rectangles.
            bounds = zeros(numel(sizes), 4);
            if isscalar(spacing), spacing = repmat(spacing, size(sizes)); end
            if rows
                top = innerBounds(2) + innerBounds(4);
                for index = 1:numel(sizes)
                    top = top - sizes(index);
                    bounds(index, :) = [innerBounds(1), top, innerBounds(3), sizes(index)];
                    top = top - spacing(index);
                end
            else
                left = innerBounds(1);
                for index = 1:numel(sizes)
                    bounds(index, :) = [left, innerBounds(2), sizes(index), innerBounds(4)];
                    left = left + sizes(index) + spacing(index);
                end
            end
        end

        function [start, finish, extent] = axisSpan(child, rows)
            % axisSpan Return one explicit child span and its realized axis extent.
            if rows
                start = child.rowStart;
                finish = child.rowEnd;
                extent = child.bounds(4);
            else
                start = child.columnStart;
                finish = child.columnEnd;
                extent = child.bounds(3);
            end
        end

        function [children, expectedCount] = children(document, previewHandles, snapshot, grid, selectedComponentId)
            % children Publish realized bounds and literal placement of immediate grid children.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                previewHandles dictionary
                snapshot (1, 1) struct
                grid (1, 1) yamada.model.ComponentRecord
                selectedComponentId (1, 1) string
            end
            arguments (Output)
                children struct
                expectedCount (1, 1) double
            end
            children = yamada.ui.GridLayoutOverlayDataBuilder.emptyChildren();
            expectedCount = 0;
            for index = 1:numel(grid.Children)
                child = document.getComponent(grid.Children(index));
                if isempty(child) || ~isKey(previewHandles, child.Id)
                    continue
                end
                preview = previewHandles(child.Id);
                if ~isvalid(preview)
                    continue
                end
                expectedCount = expectedCount + 1;
                item = yamada.ui.GridLayoutOverlayDataBuilder.snapshotItem(snapshot, child.Id);
                if ~item.pixelValid || any(item.pixels(3:4) <= 0)
                    continue
                end
                bounds = item.pixels;
                [rowStart, rowEnd, rowMode, rowEditable] = ...
                    yamada.ui.GridLayoutOverlayDataBuilder.coordinate(child, "Layout.Row");
                [columnStart, columnEnd, columnMode, columnEditable] = ...
                    yamada.ui.GridLayoutOverlayDataBuilder.coordinate(child, "Layout.Column");
                mode = rowMode;
                if rowMode ~= columnMode
                    mode = "mixed";
                end
                children(end + 1) = struct("id", char(child.Id), ...
                    "rowStart", rowStart, "rowEnd", rowEnd, ...
                    "columnStart", columnStart, "columnEnd", columnEnd, ...
                    "bounds", bounds, "placementMode", char(mode), ...
                    "selected", child.Id == selectedComponentId, ...
                    "editable", child.IsEditable && rowEditable && columnEditable); %#ok<AGROW>
            end
        end

        function [start, finish, mode, editable] = coordinate(component, path)
            % coordinate Extract one explicit scalar or span without materializing implicit placement.
            start = 0;
            finish = 0;
            mode = "implicit";
            editable = false;
            entry = component.getProperty(path);
            if isempty(entry)
                return
            end
            if entry.ValueKind ~= "literal" || ~entry.IsEditable || ...
                    ~isnumeric(entry.LiteralValue) || ~isvector(entry.LiteralValue) || ...
                    isempty(entry.LiteralValue) || numel(entry.LiteralValue) > 2 || ...
                    any(~isfinite(entry.LiteralValue)) || any(entry.LiteralValue < 1) || ...
                    any(entry.LiteralValue ~= floor(entry.LiteralValue))
                mode = "locked";
                return
            end
            values = double(entry.LiteralValue);
            start = values(1);
            finish = values(end);
            mode = "explicit";
            editable = true;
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
