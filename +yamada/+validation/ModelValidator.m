classdef ModelValidator
    % ModelValidator Validate shared handle-based document and component models.
    %   This static utility checks identifiers, hierarchy, registry support, and
    %   property edit safety. It reports structured diagnostics without mutating
    %   component values or generating source.

    methods (Static)
        function [diagnostics, validatedIds] = validate(document, propertyNames)
            % validate Check the document and publish the findings of the checks that ran.
            %   Optional property names bound state checks; structural checks remain document-wide.
            %   The document replaces only the earlier findings of the checks
            %   this run completed, so source, load, and presentation findings
            %   and the findings of owners outside the property scope remain.
            %   The returned diagnostics are this run's findings after the
            %   Open-time release warning, which validation does not produce.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                propertyNames (1, :) string = strings(1, 0)
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
                validatedIds (1, :) string
            end
            [result, validatedIds] = yamada.validation.ModelValidator.check(document, propertyNames);
            document.publishValidationResult(result);
            diagnostics = result.Diagnostics;
            if isfield(document.Metadata, "SourceReleaseDiagnostic")
                diagnostics = [document.Metadata.SourceReleaseDiagnostic diagnostics];
            end
        end

        function [result, validatedIds] = check(document, propertyNames)
            % check Check names, hierarchy, registry support, and edit safety without publishing.
            %   Optional property names bound state checks to the named owners,
            %   their descendants, and their ancestors; structural checks remain
            %   document-wide. A name that is not a component, or no names,
            %   checks every owner. validatedIds lists the owners in the
            %   property scope; result.Completed lists the checks that ran.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                propertyNames (1, :) string = strings(1, 0)
            end
            arguments (Output)
                result (1, 1) yamada.validation.ValidationResult
                validatedIds (1, :) string
            end
            % Fast commands declare any whole-document work they reach.
            registry = yamada.model.ComponentRegistry.current();
            yamada.validation.FastPathScope.check("validate");

            % Validate the class identity before traversing component records.
            evaluationScope = document.evaluationContext().readScope(); %#ok<NASGU>
            diagnostics = yamada.model.Diagnostic.empty;
            completed = ["class|", "roots|"];
            if ~isvarname(document.ClassName) || iskeyword(document.ClassName)
                diagnostics(end + 1) = yamada.model.Diagnostic( ...
                    "invalid-class-name", "error", ...
                    sprintf("Class name ""%s"" is not a valid MATLAB identifier.", ...
                    document.ClassName)).fromCheck("class");
            end

            % Track identities, names, and roots while validating each component.
            propertyNames = yamada.validation.ModelValidator.propertyScope(document, propertyNames);
            selected = document.Components;
            if ~isempty(propertyNames), selected = selected(ismember(string({selected.Name}), propertyNames)); end
            validatedIds = reshape(string({selected.Id}), 1, []);
            names = strings(1, 0);
            ids = strings(1, 0);
            roots = 0;
            for index = 1:numel(document.Components)
                component = document.Components(index);
                % Component identifiers and MATLAB property names must be unique.
                if any(ids == component.Id)
                    diagnostics(end + 1) = yamada.validation.ModelValidator.error( ...
                        "duplicate-component-id", "Component IDs must be unique.", component.Id).fromCheck("uniqueness"); %#ok<AGROW>
                end
                ids(end + 1) = component.Id; %#ok<AGROW>
                if ~isvarname(component.Name) || iskeyword(component.Name)
                    diagnostics(end + 1) = yamada.validation.ModelValidator.error( ...
                        "invalid-component-name", ...
                        sprintf("Component name ""%s"" is not a valid MATLAB identifier.", ...
                        component.Name), component.Id).fromCheck("identity"); %#ok<AGROW>
                elseif any(names == component.Name)
                    diagnostics(end + 1) = yamada.validation.ModelValidator.error( ...
                        "duplicate-component-name", ...
                        sprintf("Component name ""%s"" is duplicated.", component.Name), ...
                        component.Id).fromCheck("identity"); %#ok<AGROW>
                end
                names(end + 1) = component.Name; %#ok<AGROW>
                completed = [completed, ["uniqueness|", "identity|", "availability|"] + component.Id]; %#ok<AGROW>
                if component.isReleaseUnavailable()
                    diagnostics(end + 1) = yamada.validation.ModelValidator.unavailableComponent(component).fromCheck("availability"); %#ok<AGROW>
                    continue
                end

                % A selection group accepts one exclusive member factory at a time.
                members = registry.selectionMembers(component.Factory);
                if ~isempty(members)
                    children = document.Components(string({document.Components.ParentId}) == component.Id & ...
                        ismember(string({document.Components.Factory}), members));
                    if numel(unique(string({children.Factory}))) > 1
                        diagnostics(end + 1) = yamada.validation.ModelValidator.error( ...
                            "mixed-button-group", "RadioButton and ToggleButton cannot share one ButtonGroup.", component.Id).fromCheck("selection"); %#ok<AGROW>
                    end
                end
                completed = [completed, ["selection|", "registration|"] + component.Id]; %#ok<AGROW>
                % Registry membership controls component-specific behavior.
                if ~registry.contains(component.Factory)
                    diagnostics(end + 1) = yamada.validation.ModelValidator.error( ...
                        "unsupported-factory", ...
                        sprintf("Factory ""%s"" is not registered.", component.Factory), ...
                        component.Id).fromCheck("registration"); %#ok<AGROW>
                    continue
                end
                definition = registry.get(component.Factory, component.CreationArguments);
                % Resolve and validate the component's hierarchy location.
                if strlength(component.ParentId) == 0
                    roots = roots + 1;
                    if ~definition.IsRoot
                        diagnostics(end + 1) = yamada.validation.ModelValidator.error( ...
                            "invalid-root", "This component cannot be a root.", component.Id).fromCheck("hierarchy"); %#ok<AGROW>
                    end
                else
                    parent = document.getComponent(component.ParentId);
                    if isempty(parent)
                        diagnostics(end + 1) = yamada.validation.ModelValidator.error( ...
                            "missing-parent", "The parent component does not exist.", component.Id).fromCheck("hierarchy"); %#ok<AGROW>
                    elseif ~any(definition.AllowedParentFactories == parent.Factory)
                        diagnostics(end + 1) = yamada.validation.ModelValidator.error( ...
                            "invalid-parent", ...
                            sprintf("Factory ""%s"" cannot be parented by ""%s"".", ...
                            component.Factory, parent.Factory), component.Id).fromCheck("hierarchy"); %#ok<AGROW>
                    end
                end
                completed(end + 1) = "hierarchy|" + component.Id; %#ok<AGROW>

                % Retain global structural checks while bounding property-state evaluation.
                if ~isempty(propertyNames) && ~any(propertyNames == component.Name), continue, end
                diagnostics = [diagnostics yamada.validation.ModelValidator.properties(component, document).fromCheck("properties")]; %#ok<AGROW>
                completed(end + 1) = "properties|" + component.Id; %#ok<AGROW>
            end

            % Require one resolvable registered root for every app document.
            if roots ~= 1 || strlength(document.RootComponentId) == 0 || ...
                    isempty(document.getComponent(document.RootComponentId))
                diagnostics(end + 1) = yamada.model.Diagnostic( ...
                    "invalid-root-count", "error", ...
                    "A document must have exactly one registered root component.").fromCheck("roots");
            end
            result = yamada.validation.ValidationResult(diagnostics, completed);
        end

        function [diagnostics, result] = validateOwners(document, ids, checkStructure)
            % validateOwners Check accepted inputs and local constraints without rechecking the whole document structure.
            %   result.Completed lists the owner checks that ran; the
            %   document-wide name, identity, and root checks never do.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                ids (1, :) string
                checkStructure (1, 1) logical = false
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
                result (1, 1) yamada.validation.ValidationResult
            end
            registry = yamada.model.ComponentRegistry.current();
            scope = document.evaluationContext().readScope(); %#ok<NASGU>
            diagnostics = yamada.model.Diagnostic.empty;
            completed = strings(1, 0);
            for component = document.Components(ismember(string({document.Components.Id}), ids))
                completed(end + 1) = "availability|" + component.Id; %#ok<AGROW>
                if component.isReleaseUnavailable()
                    diagnostics(end + 1) = yamada.validation.ModelValidator.unavailableComponent(component).fromCheck("availability"); %#ok<AGROW>
                    continue
                end
                completed(end + 1) = "registration|" + component.Id; %#ok<AGROW>
                if ~registry.contains(component.Factory)
                    diagnostics(end + 1) = yamada.validation.ModelValidator.error("unsupported-factory", ...
                        "The edited component factory is not registered.", component.Id).fromCheck("registration"); %#ok<AGROW>
                    continue
                end
                if checkStructure
                    if ~isvarname(component.Name) || iskeyword(component.Name)
                        diagnostics(end + 1) = yamada.validation.ModelValidator.error("invalid-component-name", ...
                            "Use a valid component identifier.", component.Id).fromCheck("identity"); %#ok<AGROW>
                    elseif nnz(string({document.Components.Name}) == component.Name) ~= 1
                        diagnostics(end + 1) = yamada.validation.ModelValidator.error("duplicate-component-name", ...
                            "The edited component name is already in use.", component.Id).fromCheck("identity"); %#ok<AGROW>
                    end
                    parent = document.getComponent(component.ParentId);
                    definition = registry.get(component.Factory, component.CreationArguments);
                    if component.ParentId ~= "" && (isempty(parent) || ~any(definition.AllowedParentFactories == parent.Factory))
                        diagnostics(end + 1) = yamada.validation.ModelValidator.error("invalid-parent", ...
                            "The destination does not accept this component.", component.Id).fromCheck("hierarchy"); %#ok<AGROW>
                    end
                    completed = [completed, ["identity|", "hierarchy|"] + component.Id]; %#ok<AGROW>
                end
                members = registry.selectionMembers(component.Factory);
                if ~isempty(members)
                    children = document.Components(string({document.Components.ParentId}) == component.Id & ...
                        ismember(string({document.Components.Factory}), members));
                    if numel(unique(string({children.Factory}))) > 1
                        diagnostics(end + 1) = yamada.validation.ModelValidator.error("mixed-button-group", ...
                            "RadioButton and ToggleButton cannot share one ButtonGroup.", component.Id).fromCheck("selection"); %#ok<AGROW>
                    end
                end
                diagnostics = [diagnostics yamada.validation.ModelValidator.properties(component, document).fromCheck("properties")]; %#ok<AGROW>
                completed = [completed, ["selection|", "properties|"] + component.Id]; %#ok<AGROW>
            end
            result = yamada.validation.ValidationResult(diagnostics, completed);
            diagnostics = result.Diagnostics;
        end

        function message = nonPixelUnitsWarning(component, unitsState, document)
            % nonPixelUnitsWarning Return the auto-resize warning text for one child's Units, or "".
            %   The Inspector uses this to mark the Units editor with the same rule as validation.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                unitsState (1, 1) yamada.model.PropertyState
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                message (1, 1) string
            end

            message = "";
            parent = document.getComponent(component.ParentId);
            if isempty(parent), return, end
            diagnostic = yamada.validation.ModelValidator.autoResizeUnits( ...
                component, parent, unitsState, document);
            if ~isempty(diagnostic), message = diagnostic.Message; end
        end

        function result = hasErrors(diagnostics)
            % hasErrors Return true when any diagnostic has error severity.
            arguments (Input)
                diagnostics yamada.model.Diagnostic
            end
            arguments (Output)
                result (1, 1) logical
            end

            % Stop at the first blocking diagnostic.
            result = false;
            for index = 1:numel(diagnostics)
                if diagnostics(index).isError()
                    result = true;
                    return
                end
            end
        end
    end

    methods (Static, Access = ?yamada.model.DocumentModel)
        function result = prepareIndependentProperties(component, definitions, states, previous, paths, diagnostics, batch)
            % prepareIndependentProperties Complete unaffected effective states and validate only the proven changed closure.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                definitions yamada.model.PropertyDefinition
                states yamada.model.PropertyState
                previous yamada.model.PropertyState
                paths (1, :) string
                diagnostics yamada.model.Diagnostic
                batch (1, 1) yamada.source.SourcePatchBatch
            end
            arguments (Output)
                result (1, 1) struct
            end
            result = struct("Ready", false);
            if numel(states) ~= numel(previous) || ...
                    ~isequal(string({states.Path}), string({previous.Path})) || ...
                    any(string({diagnostics.ComponentId}) == component.Id)
                return
            end
            affected = paths;
            for path = paths
                definition = definitions([definitions.Path] == path);
                affected = union(affected, definition.Application.AffectedPaths, "stable");
            end
            % A finite owner-local setter can change followers without adding explicit source settings.
            % Compare already-resolved local results; retain document-dependent states from the proven baseline.
            % An unknown value can change why it is unknown, such as a text size that the axes FontSize
            % returns to automatic, so the reason is compared as well.
            localPaths = yamada.model.PropertyStateResolver.ownerLocalPaths(definitions);
            for index = find(ismember(string({states.Path}), localPaths))
                current = states(index); old = previous(index);
                if current.IsKnown ~= old.IsKnown || current.IsEditable ~= old.IsEditable || ...
                        ~isequaln(current.EffectiveValue, old.EffectiveValue) || current.EffectKey ~= old.EffectKey || ...
                        current.ReadOnlyReason ~= old.ReadOnlyReason || current.ReasonCode ~= old.ReasonCode || ...
                        current.Reason ~= old.Reason
                    affected = union(affected, current.Path, "stable");
                end
            end
            dependent = [yamada.model.GridLayoutStatePolicy.InputPropertyPaths, ...
                yamada.model.AncestorGeometryPolicy.InputPropertyPaths];
            if any(ismember(affected, dependent)), return, end
            for index = 1:numel(states)
                if any(affected == states(index).Path), continue, end
                old = previous(index);
                states(index) = states(index).withEffective(old.EffectiveValue, old.IsKnown, ...
                    old.EffectKey, old.Reason, old.ReasonCode);
                if ~old.IsEditable, states(index) = states(index).withReadOnly(old.ReadOnlyReason); end
            end
            % The baseline validated every other property and document structure already.
            transaction = yamada.model.PropertyStateResolver.transaction(states);
            for entry = component.Properties
                if ~any(affected == entry.Path), continue, end
                index = find([definitions.Path] == entry.Path, 1);
                if isempty(index) || entry.ValueKind ~= "literal", return, end
                state = states(index);
                requested = any(paths == entry.Path);
                if requested && (~state.IsKnown || ~state.IsEditable), return, end
                if state.IsKnown && definitions(index).IsEditable && definitions(index).AuditDisposition == "editable"
                    value = state.EffectiveValue;
                    if requested, value = entry.LiteralValue; end
                    transaction = transaction.stage(entry.Path, value);
                end
                diagnostic = yamada.validation.ModelValidator.validateGeometry(entry, component.Id, component.Factory, definitions(index));
                assert(isempty(diagnostic), "yamada:SourceLiteralTransaction:InvalidValue", ...
                    "The prepared geometry must satisfy the existing model contract.");
            end
            message = yamada.validation.PropertyBatchValidator.validate(definitions, transaction);
            assert(strlength(message) == 0, "yamada:SourceLiteralTransaction:InvalidValue", "%s", message);
            diagnostics = yamada.model.SourceLocationUpdate.relocateDiagnostics(diagnostics, batch);
            result = struct("Ready", true, "States", states, "Definitions", definitions, ...
                "StateDiagnostics", yamada.model.Diagnostic.empty, "Diagnostics", diagnostics);
        end
    end

    methods (Static, Access = private)
        function names = propertyScope(document, requested)
            % propertyScope Include target descendants and ancestors without expanding unrelated sibling branches.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                requested (1, :) string
            end
            arguments (Output)
                names (1, :) string
            end
            names = strings(1, 0);
            if isempty(requested), return, end
            records = document.Components;
            if ~all(ismember(requested, string({records.Name}))), return, end
            targets = records(ismember(string({records.Name}), requested));
            pending = string({targets.Id});
            visited = strings(1, 0);
            while ~isempty(pending)
                id = pending(1); pending(1) = [];
                if any(visited == id), continue, end
                visited(end + 1) = id; %#ok<AGROW>
                record = document.getComponent(id);
                if isempty(record), continue, end
                names(end + 1) = record.Name; %#ok<AGROW>
                pending = [pending reshape(record.Children, 1, [])]; %#ok<AGROW>
            end
            pending = string({targets.ParentId});
            while ~isempty(pending)
                id = pending(1); pending(1) = [];
                if strlength(id) == 0 || any(visited == id), continue, end
                visited(end + 1) = id; %#ok<AGROW>
                record = document.getComponent(id);
                if isempty(record), continue, end
                names(end + 1) = record.Name; %#ok<AGROW>
                pending(end + 1) = record.ParentId; %#ok<AGROW>
            end
            names = unique(names, "stable");
        end

        function [transaction, states, diagnostics] = propertyTransaction(component, definitions, document)
            % propertyTransaction Resolve audited state before validating the current values.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                definitions yamada.model.PropertyDefinition
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                transaction (1, 1) yamada.model.PropertyTransaction
                states yamada.model.PropertyState
                diagnostics yamada.model.Diagnostic
            end

            [states, diagnostics] = yamada.model.PropertyStateResolver.resolve(component, definitions, document);
            transaction = yamada.model.PropertyStateResolver.transaction(states);
        end
        function diagnostics = properties(component, document)
            % properties Validate one owner's effective setting values and supported property schemas.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
            end
            registry = yamada.model.ComponentRegistry.current();
            diagnostics = yamada.model.Diagnostic.empty;
            parent = document.getComponent(component.ParentId);
            % Resolve direct-parent applicability before reporting unknown paths.
            parentFactory = "";
            if strlength(component.ParentId) > 0 && ~isempty(parent)
                parentFactory = parent.Factory;
            end
            effectiveProperties = registry.getEffectiveProperties(component.Factory, parentFactory, ...
                component.CreationArguments);
            supportedPaths = [effectiveProperties.Path];
            [transaction, resolved, stateDiagnostics] = yamada.validation.ModelValidator.propertyTransaction( ...
                component, effectiveProperties, document);
            diagnostics = [diagnostics stateDiagnostics];
            % Warn when a resizing parent lays out a non-pixel direct child.
            if ~isempty(parent)
                unitsIndex = find(supportedPaths == "Units", 1);
                if ~isempty(unitsIndex)
                    diagnostics = [diagnostics yamada.validation.ModelValidator.autoResizeUnits( ...
                        component, parent, resolved(unitsIndex), document)]; %#ok<AGROW>
                end
            end
            for propertyIndex = 1:numel(component.Properties)
                entry = component.Properties(propertyIndex);
                if ~any(supportedPaths == entry.Path)
                    settings = component.getSettings(entry.Path);
                    % Geographic call arguments are stored for source ownership, not native setters.
                    geographicArgument = component.Factory == "geoaxes" && ...
                        any(entry.Path == ["RequestedLatitudeLimits","RequestedLongitudeLimits","GeographicLimitsMode"]) && ...
                        ~isempty(settings) && all(string({settings.Method}) == "functionCall");
                    if geographicArgument || any([settings.IsReleaseUnavailable]) || ...
                            registry.isFigureTool(component.Factory)
                        continue
                    end
                    diagnostics(end + 1) = yamada.model.Diagnostic( ...
                        "unsupported-property", "warning", ...
                        sprintf("Property ""%s"" is not editable for factory ""%s"".", ...
                        entry.Path, component.Factory), component.Id, entry.SourceSpan); %#ok<AGROW>
                elseif entry.ValueKind == "expression" && entry.IsEditable
                    diagnostics(end + 1) = yamada.validation.ModelValidator.error( ...
                        "editable-expression", ...
                        "Source expressions cannot be marked editable.", component.Id); %#ok<AGROW>
                elseif entry.ValueKind == "literal"
                    definition = effectiveProperties( ...
                        find(supportedPaths == entry.Path, 1));
                    state = resolved(find(supportedPaths == entry.Path, 1));
                    if definition.IsEditable && definition.AuditDisposition == "editable" && state.IsKnown
                        transaction = transaction.stage(entry.Path, state.EffectiveValue);
                        message = yamada.validation.PropertyBatchValidator.validate( ...
                            effectiveProperties, transaction);
                        if strlength(message) > 0
                            diagnostics(end + 1) = yamada.validation.ModelValidator.error( ...
                                "invalid-catalog-property", message, component.Id); %#ok<AGROW>
                        end
                    end
                    geometryDiagnostic = yamada.validation.ModelValidator.validateGeometry( ...
                        entry, component.Id, component.Factory, definition);
                    if ~isempty(geometryDiagnostic)
                        diagnostics(end + 1) = geometryDiagnostic; %#ok<AGROW>
                    end
                end
            end
            diagnostics = [diagnostics yamada.validation.ModelValidator.referenceWarnings(component, document, parentFactory)];
        end

        function diagnostics = referenceWarnings(component, document, parentFactory)
            % referenceWarnings Warn about copied references whose targets the class does not define.
            %   A pasted ContextMenu reference and a callback binding are copied as
            %   written, and keeping their targets is the source author's
            %   responsibility. A missing target only warns, so editing and saving
            %   continue until the author connects or removes it.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                document (1, 1) yamada.model.DocumentModel
                parentFactory (1, 1) string
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
            end

            registry = yamada.model.ComponentRegistry.current();
            diagnostics = yamada.model.Diagnostic.empty;
            defined = strings(1, 0);
            % Only catalog callback properties bind handlers; another property may hold any function handle.
            callbacks = registry.getEffectiveCallbacks(component.Factory, parentFactory, component.CreationArguments);
            callbackPaths = string({callbacks.Path});
            for entry = component.Properties(arrayfun(@(item) item.ValueKind == "expression", component.Properties))
                % A static context menu reference must name a context menu of this document.
                if entry.Path == "ContextMenu"
                    name = yamada.source.ComponentReference.expressionName(entry.SourceExpression);
                    if strlength(name) == 0, continue, end
                    target = document.getComponentByName(name);
                    if isempty(target) || target.Factory ~= "uicontextmenu"
                        diagnostics(end + 1) = yamada.model.Diagnostic("missing-reference-target", "warning", ...
                            sprintf("ContextMenu refers to ""%s"", which is not a context menu of this app.", name), ...
                            component.Id, entry.SourceSpan); %#ok<AGROW>
                    end
                    continue
                end
                % A callback binding must name a method of the class or one pending creation.
                if ~any(callbackPaths == entry.Path), continue, end
                handler = yamada.source.CallbackSourceAnalyzer.bindingHandler(entry.SourceExpression);
                if strlength(handler) == 0 || any(handler == ["delete", "createComponents"]), continue, end
                if isempty(defined)
                    analysis = document.sourceAnalysis();
                    if isfield(analysis.Layout, "Methods"), defined = string({analysis.Layout.Methods.Name}); end
                    defined = [defined string({document.CallbackEdits.HandlerName})]; %#ok<AGROW>
                end
                if ~any(defined == handler)
                    diagnostics(end + 1) = yamada.model.Diagnostic("missing-callback-method", "warning", ...
                        sprintf("%s refers to method ""%s"", which this app does not define.", entry.Path, handler), ...
                        component.Id, entry.SourceSpan); %#ok<AGROW>
                end
            end
        end

        function diagnostics = autoResizeUnits(component, parent, unitsState, document)
            % autoResizeUnits Report a non-pixel child of a container that resizes its children.
            %   Child Units must be known. A parent without an AutoResizeChildren setting keeps the native 'on',
            %   as in AncestorGeometryPolicy; the catalog decides which parents have the property.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                parent (1, 1) yamada.model.ComponentRecord
                unitsState (1, 1) yamada.model.PropertyState
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
            end

            % Skip pixel or unresolved child units before resolving the parent.
            registry = yamada.model.ComponentRegistry.current();
            diagnostics = yamada.model.Diagnostic.empty;
            if ~unitsState.IsKnown || strcmpi(string(unitsState.EffectiveValue), "pixels") || ...
                    parent.isReleaseUnavailable() || ~registry.contains(parent.Factory)
                return
            end
            grandparentFactory = "";
            grandparent = document.getComponent(parent.ParentId);
            if ~isempty(grandparent), grandparentFactory = grandparent.Factory; end
            parentProperties = registry.getEffectiveProperties(parent.Factory, grandparentFactory, ...
                parent.CreationArguments);
            autoDefinition = parentProperties([parentProperties.Path] == "AutoResizeChildren");
            if isempty(autoDefinition), return, end

            % An absent setting keeps the native 'on'; an unresolved explicit setting reports nothing.
            autoState = yamada.model.PropertyStateResolver.resolve(parent, autoDefinition, document);
            if isempty(autoState), return, end
            if autoState(1).IsKnown
                isOn = strcmpi(string(autoState(1).EffectiveValue), "on");
            else
                isOn = autoState(1).ExplicitKind == "absent";
            end
            if ~isOn, return, end
            diagnostics = yamada.model.Diagnostic("auto-resize-nonpixel-units", "warning", ...
                sprintf("AutoResizeChildren 'on' in ""%s"" is recommended only with pixel Units; " + ...
                "non-pixel Units might cause unexpected behavior. " + ...
                "Set it to 'off' or use pixels.", parent.Name), component.Id);
        end

        function diagnostic = validateGeometry(entry, componentId, factory, definition)
            % validateGeometry Check literal Position and grid coordinates.
            arguments (Input)
                entry (1, 1) yamada.model.PropertyEntry
                componentId string
                factory (1, 1) string
                definition (1, 1) yamada.model.PropertyDefinition
            end
            arguments (Output)
                diagnostic yamada.model.Diagnostic
            end

            diagnostic = yamada.model.Diagnostic.empty;
            value = entry.LiteralValue;
            if entry.Path == "Position"
                % Reviewed aliases have native support for zero-sized controls.
                zeroAllowed = yamada.model.PositionAliasPolicy.applies(definition);
                sizeRequirement = "positive";
                if zeroAllowed, sizeRequirement = "nonnegative"; end
                if ~isnumeric(value) || ~isreal(value) || ~isequal(size(value), [1 4]) || ...
                        any(~isfinite(value)) || any(value(3:4) < 0) || (~zeroAllowed && any(value(3:4) == 0))
                    diagnostic = yamada.validation.ModelValidator.error( ...
                        "invalid-position", ...
                        "Position must be a finite real numeric 1-by-4 value with " + sizeRequirement + " size.", ...
                        componentId);
                end
            elseif any(entry.Path == ["Layout.Row", "Layout.Column"])
                if ~isnumeric(value) || ~isvector(value) || isempty(value) || ...
                    numel(value) > 2 || any(~isfinite(value)) || ...
                        any(value < 1) || any(value ~= floor(value))
                    diagnostic = yamada.validation.ModelValidator.error( ...
                        "invalid-grid-coordinate", ...
                        "Grid row and column values must be positive integer scalars or spans.", ...
                        componentId);
                end
            elseif factory == "uigridlayout" && any(entry.Path == ["RowHeight", "ColumnWidth"])
                message = yamada.model.GridTrackList.validate(value);
                if strlength(message) > 0
                    diagnostic = yamada.validation.ModelValidator.error( ...
                        "invalid-grid-track-list", message, componentId);
                end
            end
        end

        function diagnostic = unavailableComponent(component)
            % unavailableComponent Report source-only components on every relevant validation.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                diagnostic (1, 1) yamada.model.Diagnostic
            end

            diagnostic = yamada.model.Diagnostic("source-release-component", "warning", ...
                component.Metadata.SourceDisplayName + " is unavailable in this runtime Preview context (MATLAB " + ...
                component.Metadata.UnavailableRelease + " or later).", component.Id, component.SourceSpans.Creation);
        end

        function diagnostic = error(code, message, componentId)
            % error Create a component-scoped blocking diagnostic.
            arguments (Input)
                code string
                message string
                componentId string
            end
            arguments (Output)
                diagnostic (1, 1) yamada.model.Diagnostic
            end

            diagnostic = yamada.model.Diagnostic( ...
                code, "error", message, componentId);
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
