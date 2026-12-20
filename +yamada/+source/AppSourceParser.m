classdef AppSourceParser
    % AppSourceParser Parse a conservative handle-based source subset without running it.
    %   This static parser reads handle-based inheritance, component declarations,
    %   registry-supported factory calls, parent links, and direct property
    %   assignments into a shared DocumentModel. Unsupported expressions remain
    %   source-backed and are reported rather than evaluated or discarded.
    %
    %   Example:
    %       document = yamada.source.AppSourceParser.parseFile("ExampleApp.m");

    %#ok<*AGROW> Parsed source findings are intentionally accumulated in source order.

    methods (Static)
        function [document, diagnostics] = parseFile(filePath)
            % parseFile Read UTF-8 handle-based source and parse it without execution.
            arguments (Input)
                filePath (1, 1) string {mustBeFile}
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                diagnostics yamada.model.Diagnostic
            end

            % Read and validate UTF-8 bytes without executing input source.
            [bytes, readDiagnostic] = yamada.source.AppSourceParser.readBytes(filePath);
            fileBytes = bytes;
            hasBom = numel(bytes) >= 3 && ...
                isequal(bytes(1:3), uint8([239 187 191]));
            if hasBom
                bytes = bytes(4:end);
            end
            isValidUtf8 = yamada.source.AppSourceParser.isValidUtf8(bytes);
            source = string(native2unicode(bytes, "UTF-8"));

            % Block editing when decoding would irreversibly replace input bytes.
            if ~isValidUtf8
                document = yamada.model.DocumentModel("ParsedApp");
                document.FilePath = filePath;
                document.OriginalText = source;
                document.Encoding = "UTF-8";
                document.LineEnding = yamada.source.AppSourceParser.lineEnding(source);
                diagnostics = yamada.source.AppSourceParser.diagnostic( ...
                    "invalid-utf8", "error", ...
                    "Input source is not valid UTF-8 and cannot be edited safely.", ...
                    "", omal.SourceSpan.empty);
                document.publishLoadFindings(diagnostics);
                return
            end

            % Refuse source that MATLAB rejects, keeping the text that was read for the caller's checks.
            syntaxErrors = yamada.model.Diagnostic.empty;
            if isempty(readDiagnostic)
                syntaxErrors = yamada.source.AppSourceParser.syntaxDiagnostics(fileBytes, filePath, source);
            end
            if ~isempty(syntaxErrors)
                document = yamada.model.DocumentModel("ParsedApp");
                document.FilePath = filePath;
                document.OriginalText = source;
                document.Encoding = "UTF-8";
                document.LineEnding = yamada.source.AppSourceParser.lineEnding(source);
                diagnostics = syntaxErrors;
                document.publishLoadFindings(diagnostics);
                return
            end

            % Parse decoded text and add the findings about the file afterwards.
            document = yamada.source.AppSourceParser.parseText( ...
                source, filePath, strings(1, 0), string(matlabRelease().Release));
            load = document.LoadDiagnostics;
            if ~isempty(readDiagnostic)
                load(end + 1) = readDiagnostic;
            end
            if hasBom
                load(end + 1) = yamada.source.AppSourceParser.diagnostic( ...
                    "utf8-bom", "warning", ...
                    "Input source has a UTF-8 BOM; it is retained only in diagnostics.", ...
                    "", omal.SourceSpan.empty);
            end
            document.publishLoadFindings(load);
            diagnostics = document.Diagnostics;

            % A loaded file reaches the editor published, like a new document.
            if ~yamada.validation.ModelValidator.hasErrors(diagnostics), document.initializeSource(); end
        end

        function [document, diagnostics] = parseText(source, filePath, propertyNames, runningRelease)
            % parseText Parse handle-based source text into the shared document model.
            %   Whole-source parsing is expensive. Avoid calls outside file loading and
            %   saving; editor changes should use maintained indexes and local updates.
            %   Property names may bound semantic validation of an internally proven candidate.
            %   A running release enables source availability diagnostics on file load.
            arguments (Input)
                source string
                filePath string = ""
                propertyNames (1, :) string = strings(1, 0)
                runningRelease (1, 1) string = ""
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                diagnostics yamada.model.Diagnostic
            end
            % Fast commands declare any whole-document work they reach.
            registry = yamada.model.ComponentRegistry.current();
            yamada.validation.FastPathScope.check("parseText");

            % Split source lexically before applying limited structural recognition.
            source = join(reshape(source, 1, []), "");
            statements = omal.MatlabLexicalScanner.splitStatements(source);
            [className, isHandle] = yamada.source.AppSourceParser.findHandleClass( ...
                statements);
            if strlength(className) == 0
                className = "ParsedApp";
            end
            document = yamada.model.DocumentModel(className);
            document.FilePath = filePath;
            document.OriginalText = source;
            document.Encoding = "UTF-8";
            document.LineEnding = yamada.source.AppSourceParser.lineEnding(source);
            document.Metadata.SourceSnapshotId = string(java.util.UUID.randomUUID());
            document.Metadata.SourceSnapshotText = source;
            diagnostics = yamada.model.Diagnostic.empty;
            if ~isHandle
                diagnostics(end + 1) = yamada.source.AppSourceParser.diagnostic( ...
                    "not-handle-class", "error", ...
                    "Source does not declare a class derived from handle.", ...
                    "", omal.SourceSpan.empty);
                document.publishLoadFindings(diagnostics);
                return
            end

            % Collect declared component types before constructing model records.
            declarations = yamada.source.AppSourceParser.propertyDeclarations(statements);
            availability = [];
            sourceRegistry = registry;
            variantIds = registry.listVariantIds();
            unavailableFactories = strings(1, 0);
            if strlength(registry.CatalogRoot) > 0 || strlength(runningRelease) > 0
                catalogRoot = registry.CatalogRoot;
                if catalogRoot == "", catalogRoot = yamada.catalog.ComponentCatalogLoader.defaultCatalogRoot(); end
                catalogFolder = fileparts(catalogRoot);
                indexPath = fullfile(catalogFolder, "availability.json");
                if isfile(indexPath)
                    availability = jsondecode(fileread(indexPath));
                    unavailable = availability.variants(~ismember(string({availability.variants.id}), variantIds));
                    unavailableFactories = string({unavailable.factory});
                end
            end
            creationOffsets = [];
            for index = 1:numel(statements)
                creation = yamada.source.AppSourceParser.creationMatch(statements(index).Text);
                if isempty(creation), continue, end
                if sourceRegistry == registry && any(unavailableFactories == creation.Factory)
                    sourceRegistry = yamada.catalog.ComponentCatalogLoader.loadReference( ...
                        fullfile(catalogFolder, string(availability.surfaceRelease)));
                end
                if registry.contains(creation.Factory) || sourceRegistry.contains(creation.Factory)
                    creationOffsets(end + 1) = statements(index).Span.StartOffset;
                end
            end
            [initializationOrder, initializationDiagnostics, initializationCertain, initializationLayout, initializationReturns] = ...
                yamada.source.CallbackSourceAnalyzer.initializationStatements(statements, creationOffsets);
            % Refuse a class whose method ranges are not known, at the statement that decided it.
            if ~initializationLayout.Valid
                diagnostics(end + 1) = yamada.source.AppSourceParser.diagnostic( ...
                    "method-layout-unresolved", "error", ...
                    yamada.source.AppSourceParser.unresolvedLayoutMessage(source, statements(initializationLayout.Unresolved)), ...
                    "", statements(initializationLayout.Unresolved).Span);
                document.publishLoadFindings(diagnostics);
                return
            end
            analysis = yamada.source.SourceAnalysis.fromParsed(source, statements, initializationLayout, creationOffsets, ...
                struct("Order", initializationOrder, "Diagnostics", initializationDiagnostics, ...
                "Certain", initializationCertain, "Returns", initializationReturns));
            document.rememberSourceAnalysis(analysis);
            document.Metadata.InitializationContext = struct("Order", initializationOrder, ...
                "Certain", initializationCertain, "Returns", initializationReturns, "Layout", initializationLayout);
            % Each source finding is keyed by its statement occurrence, stage, execution site, and rule.
            findings = yamada.model.SourceFinding.empty(1, 0);
            for diagnostic = reshape(initializationDiagnostics, 1, [])
                occurrence = "";
                if ~isempty(diagnostic.SourceSpan)
                    occurrence = document.Metadata.SourceSnapshotId + ":" + string(diagnostic.SourceSpan.StartOffset);
                end
                findings(end + 1) = yamada.model.SourceFinding(occurrence, "initialization-path", 0, ...
                    diagnostic.Code, diagnostic); %#ok<AGROW>
            end
            unresolved = initializationDiagnostics(string({initializationDiagnostics.Code}) == "unresolved-initialization-call");
            document.Metadata.HasUnresolvedInitialization = false;
            creationOrder = unique(initializationOrder, 'stable');
            creationOrder = [creationOrder setdiff(1:numel(statements), creationOrder, 'stable')];
            % Each component has its own number of settings, so each entry is one cell value.
            creationSettings = dictionary(string([]), {});
            definitions = dictionary(string([]), yamada.model.ComponentDefinition.empty);

            % Recover reachable creations first so parent discovery follows initialization calls.
            for index = creationOrder
                statement = statements(index);
                creation = yamada.source.AppSourceParser.creationMatch(statement.Text);
                if isempty(creation)
                    continue
                end
                if ~registry.contains(creation.Factory) && ~sourceRegistry.contains(creation.Factory)
                    findings(end + 1) = yamada.source.AppSourceParser.classified(document, statement, "creation", 0, ...
                        yamada.source.AppSourceParser.diagnostic( ...
                        "unsupported-factory", "warning", ...
                        "Component factory is not registered and was retained as source.", ...
                        creation.Name, statement.Span), ...
                        yamada.model.UnknownSourceRegion( ...
                        statement.Text, statement.Span, "unsupported-factory"));
                    continue
                end

                % Recover an optional parent and safe name/value factory arguments.
                catalog = registry;
                if sourceRegistry.contains(creation.Factory) && any(unavailableFactories == creation.Factory)
                    catalog = sourceRegistry;
                end
                definition = catalog.get(creation.Factory);
                [parentName, creationArguments, settings, skippedProperties, isSupported] = ...
                    yamada.source.PropertySettingSyntax.factory(statement, definition, document.Metadata.SourceSnapshotId);
                if isSupported
                    concrete = catalog.get(creation.Factory, creationArguments);
                    usingSourceSurface = catalog ~= registry;
                    usingRuntimeVariant = any(variantIds == concrete.Id);
                    if usingRuntimeVariant
                        concrete = registry.getById(concrete.Id);
                    end
                    if concrete.Id ~= definition.Id || (usingSourceSurface && usingRuntimeVariant)
                        % A positional style selects the property surface for subsequent named arguments.
                        [parentName, creationArguments, settings, skippedProperties, isSupported] = ...
                            yamada.source.PropertySettingSyntax.factory(statement, concrete, document.Metadata.SourceSnapshotId);
                    end
                end
                if ~isSupported
                    if ismember(index, initializationOrder), document.Metadata.HasUnresolvedInitialization = true; end
                    findings(end + 1) = yamada.source.AppSourceParser.classified(document, statement, "creation", 0, ...
                        yamada.source.AppSourceParser.diagnostic( ...
                        "nonliteral-creation-argument", "warning", ...
                        "Component creation has an unsupported argument and was retained as source.", ...
                        creation.Name, statement.Span), ...
                        yamada.model.UnknownSourceRegion( ...
                        statement.Text, statement.Span, "nonliteral-creation-argument"));
                    continue
                end
                definition = concrete;
                for settingIndex = 1:numel(settings)
                    settings(settingIndex) = registry.protectSourceSetting(definition.Id, settings(settingIndex));
                    if settings(settingIndex).IsReleaseUnavailable && ~any(skippedProperties == settings(settingIndex).Path)
                        skippedProperties(end + 1) = settings(settingIndex).Path;
                    end
                end

                % Resolve declaration metadata and parent identity before mutation.
                declaredType = definition.DeclaredType;
                declarationSpan = omal.SourceSpan.empty;
                if isKey(declarations, creation.Name)
                    % An untyped declaration keeps the catalog type in the model only.
                    declaration = declarations(creation.Name);
                    if strlength(declaration.DeclaredType) > 0, declaredType = declaration.DeclaredType; end
                    declarationSpan = declaration.Span;
                else
                    findings(end + 1) = yamada.source.AppSourceParser.classified(document, statement, "creation", 0, ...
                        yamada.source.AppSourceParser.diagnostic( ...
                        "missing-component-declaration", "warning", ...
                        "Component creation has no matching property declaration.", ...
                        creation.Name, statement.Span));
                end
                parentId = "";
                unavailableRelease = "";
                if ~any(variantIds == definition.Id)
                    entry = unavailable(string({unavailable.id}) == definition.Id);
                    if ~isempty(entry) && isfield(entry.releases, "since")
                        unavailableRelease = string(entry.releases.since);
                    end
                end
                if strlength(parentName) > 0
                    parent = document.getComponentByName(parentName);
                    if isempty(parent)
                        if ismember(index, initializationOrder), document.Metadata.HasUnresolvedInitialization = true; end
                        findings(end + 1) = yamada.source.AppSourceParser.classified(document, statement, "creation", 0, ...
                            yamada.source.AppSourceParser.diagnostic( ...
                            "missing-parent", "warning", ...
                            "Component parent is not available from supported prior source.", ...
                            creation.Name, statement.Span), ...
                            yamada.model.UnknownSourceRegion( ...
                            statement.Text, statement.Span, "missing-parent"));
                        continue
                    end
                    parentId = parent.Id;
                    if unavailableRelease == "" && parent.isReleaseUnavailable()
                        unavailableRelease = parent.Metadata.UnavailableRelease;
                    end
                end

                if creation.Factory == "colorbar" && ...
                        (parentId == "" || ~yamada.model.SubtreePlacementPlanner.accepts(document,parent,definition))
                    document.Metadata.HasUnresolvedInitialization = true;
                    findings(end + 1) = yamada.source.AppSourceParser.classified(document, statement, "creation", 0, ...
                        yamada.source.AppSourceParser.diagnostic( ...
                        "unresolved-colorbar-target","warning","ColorBar has no unique supported axes target.", ...
                        creation.Name,statement.Span), ...
                        yamada.model.UnknownSourceRegion( ...
                        statement.Text,statement.Span,"unresolved-colorbar-target"));
                    continue
                end

                % Create an editable record only after all ownership is understood.
                component = yamada.model.ComponentRecord( ...
                    yamada.model.ComponentRecord.newId(), creation.Name, creation.Factory, ...
                    declaredType, "parsed");
                component.CreationArguments = creationArguments;
                if unavailableRelease ~= ""
                    component.IsEditable = false;
                    component.Metadata.UnavailableRelease = unavailableRelease;
                    component.Metadata.SourceDisplayName = definition.DisplayName;
                    component.Metadata.SourceVariantId = definition.Id;
                    component.Metadata.SourceCatalogRelease = string(availability.surfaceRelease);
                    component.Metadata.SourceAllowedParents = definition.AllowedParentFactories;
                    callbacks = arrayfun(@(property) isfield(property.ValueSchema, "kind") && ...
                        string(property.ValueSchema.kind) == "callback", definition.Properties);
                    component.Metadata.SourceCallbackPaths = string({definition.Properties(callbacks).Path});
                end
                creationSettings{component.Id} = settings;
                definitions(component.Id) = definition;
                component.SourceSpans = struct( ...
                    "Declaration", declarationSpan, "Creation", statement.Span);
                try
                    document.addComponent(component, parentId);
                    for propertyIndex = 1:numel(skippedProperties)
                        if registry.isUnavailableSourceProperty(definition.Id, skippedProperties(propertyIndex)), continue, end
                        findings(end + 1) = yamada.source.AppSourceParser.classified(document, statement, "creation", 0, ...
                            yamada.source.AppSourceParser.diagnostic( ...
                            "source-creation-property", "warning", ...
                            "Creation property was retained as source and omitted from Safe Preview.", ...
                            component.Id, statement.Span));
                    end
                catch exception
                    if ismember(index, initializationOrder), document.Metadata.HasUnresolvedInitialization = true; end
                    findings(end + 1) = yamada.source.AppSourceParser.classified(document, statement, "creation", 0, ...
                        yamada.source.AppSourceParser.diagnostic( ...
                        "invalid-component-creation", "warning", exception.message, ...
                        creation.Name, statement.Span), ...
                        yamada.model.UnknownSourceRegion( ...
                        statement.Text, statement.Span, "invalid-component-creation"));
                end
            end

            % Recover initial writes in execution order, rather than file declaration order.
            created = strings(1, 0);
            currentAxes = "";
            blockedCallNames = string({initializationLayout.Methods.Name});
            unresolvedOffsets = arrayfun(@(item) item.SourceSpan.StartOffset, unresolved);
            reviewedAxesOffsets = [];
            document.Metadata.HasAxesSettingCalls = false;
            document.Metadata.HasImplicitAxesCalls = false;
            sequence = 0;
            for visit = 1:numel(initializationOrder)
                index = initializationOrder(visit);
                % Runtime callback writes never determine editable initial values or source spans.
                statement = statements(index);
                % The site is which run of this statement this visit is, so other statements never shift it.
                pass = nnz(initializationOrder(1:visit) == index);
                creation = yamada.source.AppSourceParser.creationMatch(statement.Text);
                if ~isempty(creation)
                    component = document.getComponentByName(creation.Name);
                    if ~isempty(component)
                        sequence = sequence + 1;
                        component.Metadata.InitializationCreationSequence = sequence;
                        component.Metadata.InitializationCreationCertain = initializationCertain(visit) && ...
                            nnz(initializationOrder == index) == 1;
                        created(end + 1) = component.Id;
                        if any(component.Factory == ["axes","uiaxes","polaraxes","geoaxes"])
                            currentAxes = "";
                            if component.Metadata.InitializationCreationCertain, currentAxes = component.Name; end
                        elseif component.Factory == "uifigure"
                            currentAxes = "";
                        end
                        for setting = creationSettings{component.Id}
                            sequence = sequence + 1;
                            record = setting.toStruct();
                            record.Location.Sequence = sequence;
                            record.Location.IsCertain = setting.IsCertain && initializationCertain(visit) && ...
                                nnz(initializationOrder == index) == 1;
                            record.Location.IsEditable = record.Location.IsEditable && component.IsEditable;
                            captured = yamada.model.PropertySetting(record.Path, record.Value, record.Location);
                            component.recordSetting(yamada.source.AppSourceParser.scopedSetting(captured, initializationLayout, index));
                        end
                    end
                end
                assignment = yamada.source.AppSourceParser.assignmentMatch(statement.Text);
                if ~isempty(assignment) && (assignment.Path == "CurrentAxes" || ...
                        any(unresolvedOffsets == statement.Span.StartOffset))
                    % An unmodeled selection or call invalidates the implicit target.
                    currentAxes = "";
                end
                if isempty(assignment)
                    % Capture reviewed call effects without executing source or granting write ownership.
                    call = yamada.source.AxesSettingPlacement.recognizeCall(statement, blockedCallNames);
                    command = call.Command; tokens = call.Tokens; target = call.Target;
                    if strlength(command) > 0 || contains(statement.Text,"(")
                        if call.IsSelection
                            selected = document.getComponentByName(target);
                            currentAxes = "";
                            if ~isempty(selected) && any(created == selected.Id) && ...
                                    any(selected.Factory == ["axes","uiaxes","polaraxes","geoaxes"]) && ...
                                    initializationCertain(visit) && nnz(initializationOrder == index) == 1
                                currentAxes = target;
                                reviewedAxesOffsets(end + 1) = statement.Span.StartOffset;
                            end
                            continue
                        end
                        implicit = strlength(target) == 0;
                        if implicit && ~isempty(tokens)
                            document.Metadata.HasImplicitAxesCalls = true;
                            target = currentAxes;
                        end
                        if implicit && ~isempty(tokens) && ...
                                (strlength(target) == 0 || ~initializationCertain(visit))
                            findings(end + 1) = yamada.source.AppSourceParser.classified(document, statement, "initialization", pass, ...
                                yamada.source.AppSourceParser.diagnostic( ...
                                "unresolved-axes-target", "warning", ...
                                "No unique axes target can be inferred for this setting.", "", statement.Span));
                        end
                        targetComponent = document.getComponentByName(target);
                        if ~isempty(tokens) && ~isempty(targetComponent) && any(created == targetComponent.Id) && ...
                                ~call.IsBlocked && initializationCertain(visit) && nnz(initializationOrder == index) == 1
                            effects = yamada.source.AxesSettingPlacement.callEffects(call, targetComponent.Factory, implicit);
                            paths = effects.Paths; values = effects.Values;
                            if ~isempty(paths)
                                if implicit
                                    findings(end + 1) = yamada.source.AppSourceParser.classified(document, statement, "initialization", pass, ...
                                        yamada.source.AppSourceParser.diagnostic( ...
                                        "implicit-axes-target", "warning", ...
                                        "Axes setting uses an implicit target inferred as " + target + ".", ...
                                        targetComponent.Id, statement.Span));
                                    % The statement belongs to the inferred axes, as an explicit call belongs to its target.
                                    analysis.recordInferredOwner(index, target);
                                end
                                document.Metadata.HasAxesSettingCalls = true;
                                ownedSpans = effects.OwnedSpans; editable = effects.Editable;
                                for effect = 1:numel(paths)
                                    sequence = sequence + 1;
                                    % An implicit target is only inferred, so a later explicit setting supersedes its values.
                                    syntax = "call"; if implicit, syntax = "implicitCall"; end
                                    location = struct("Method", "functionCall", "Syntax", syntax, ...
                                        "SourceSpan", statement.Span, "ValueSpan", ownedSpans{effect}, ...
                                        "SourceSnapshotId", document.Metadata.SourceSnapshotId, ...
                                        "Sequence", sequence, "IsEditable", editable(effect));
                                    setting = yamada.model.PropertySetting(paths(effect), values{effect}, location);
                                    targetComponent.recordSetting(yamada.source.AppSourceParser.scopedSetting(setting, initializationLayout, index));
                                end
                                reviewedAxesOffsets(end + 1) = statement.Span.StartOffset;
                                continue
                            end
                        end
                    end
                    % Report command syntax whose effects remain unmodeled, unless an unresolved target was reported.
                    if strlength(command) > 0 && (isempty(tokens) || strlength(target) > 0)
                        findings(end + 1) = yamada.source.AppSourceParser.classified(document, statement, "initialization", pass, ...
                            yamada.source.AppSourceParser.diagnostic( ...
                            "implicit-axes-target", "warning", ...
                            "Axes setting """ + command + """ has no explicit target; its effects are preserved but not modeled.", ...
                            "", statement.Span));
                    end
                    if any(unresolvedOffsets == statement.Span.StartOffset)
                        currentAxes = "";
                    end
                    continue
                end
                component = document.getComponentByName(assignment.ComponentName);
                if isempty(component)
                    findings(end + 1) = yamada.source.AppSourceParser.classified(document, statement, "initialization", pass, ...
                        yamada.source.AppSourceParser.diagnostic( ...
                        "unknown-assignment-component", "warning", ...
                        "Property assignment has no supported component record.", ...
                        assignment.ComponentName, statement.Span), ...
                        yamada.model.UnknownSourceRegion( ...
                        statement.Text, statement.Span, "unknown-assignment-component"));
                    continue
                end

                % Preserve initialization writes that execute before supported creation.
                if ~any(created == component.Id)
                    findings(end + 1) = yamada.source.AppSourceParser.classified(document, statement, "initialization", pass, ...
                        yamada.source.AppSourceParser.diagnostic( ...
                        "assignment-before-creation", "warning", ...
                        "Property assignment precedes supported component creation and was retained as source.", ...
                        component.Id, statement.Span), ...
                        yamada.model.UnknownSourceRegion( ...
                        statement.Text, statement.Span, "assignment-before-creation"));
                    continue
                end

                % Preserve assignments outside the direct-parent surface as read-only source.
                parentFactory = "";
                if strlength(component.ParentId) > 0
                    parent = document.getComponent(component.ParentId);
                    if ~isempty(parent), parentFactory = parent.Factory; end
                end
                variant = definitions(component.Id);
                effectiveProperties = yamada.model.PropertyDefinition.empty;
                if ~component.isReleaseUnavailable()
                    effectiveProperties = registry.getEffectiveProperties(component.Factory, parentFactory, ...
                        component.CreationArguments);
                end
                sequence = sequence + 1;
                setting = yamada.source.PropertySettingSyntax.assignment(statement, ...
                    document.Metadata.SourceSnapshotId, sequence, initializationCertain(visit));
                setting = registry.protectSourceSetting(variant.Id, setting);
                setting = yamada.source.AppSourceParser.scopedSetting(setting, initializationLayout, index);
                if component.isReleaseUnavailable()
                    record = setting.toStruct();
                    record.Location.IsEditable = false;
                    component.recordSetting(yamada.model.PropertySetting(record.Path, record.Value, record.Location));
                    continue
                end
                if setting.IsReleaseUnavailable && any(string({effectiveProperties.Path}) == assignment.Path)
                    findings(end + 1) = yamada.source.AppSourceParser.classified(document, statement, "initialization", pass, ...
                        yamada.source.AppSourceParser.diagnostic( ...
                        "source-release-value", "warning", ...
                        "This property's value is unavailable in the loaded MATLAB catalog and was retained as source.", ...
                        component.Id, statement.Span));
                end
                if ~any(string({effectiveProperties.Path}) == assignment.Path)
                    record = setting.toStruct();
                    record.Location.IsEditable = false;
                    component.recordSetting(yamada.model.PropertySetting(record.Path, record.Value, record.Location));
                    if ~setting.IsReleaseUnavailable && ~registry.isFigureTool(component.Factory)
                        findings(end + 1) = yamada.source.AppSourceParser.classified(document, statement, "initialization", pass, ...
                            yamada.source.AppSourceParser.diagnostic( ...
                            "context-inapplicable-property", "warning", ...
                            "Property assignment is preserved read-only outside its direct-parent context.", ...
                            component.Id, statement.Span));
                    end
                    continue
                end
                % Preserve every occurrence; conditional writes remain uncertain projections.
                component.recordSetting(setting);
                if ~setting.IsCertain
                    findings(end + 1) = yamada.source.AppSourceParser.classified(document, statement, "initialization", pass, ...
                        yamada.source.AppSourceParser.diagnostic( ...
                        "conflicting-property-assignment", "warning", ...
                        "Initialization ownership is conditional or repeated; the setting remains read-only.", ...
                        component.Id, statement.Span), ...
                        yamada.model.UnknownSourceRegion( ...
                        statement.Text, statement.Span, "conflicting-property-assignment"));
                end
                % Known deferred registrations retain source ownership without generic expression warnings.
                infrastructure = setting.ValueKind == "expression" && setting.IsCertain && ...
                    component.Factory == "uifigure" && assignment.Path == "CloseRequestFcn" && ...
                    yamada.source.CallbackSourceEdits.isDefaultClose(setting.SourceExpression);
                property = effectiveProperties(string({effectiveProperties.Path}) == assignment.Path);
                schema = property.ValueSchema;
                callbackBinding = setting.ValueKind == "expression" && setting.IsCertain && ...
                    isfield(schema, "kind") && string(schema.kind) == "callback" && ...
                    strlength(yamada.source.CallbackSourceAnalyzer.bindingHandler(setting.SourceExpression)) > 0;
                if setting.ValueKind == "expression" && ~infrastructure && ~callbackBinding
                    findings(end + 1) = yamada.source.AppSourceParser.classified(document, statement, "initialization", pass, ...
                        yamada.source.AppSourceParser.diagnostic( ...
                        "source-expression", "warning", ...
                        "Property expression was retained as read-only source text.", ...
                        component.Id, statement.Span), ...
                        yamada.model.UnknownSourceRegion( ...
                        statement.Text, statement.Span, "source-expression"));
                end
            end

            % Reviewed calls have a finite setting contract; preserve diagnostics for all other calls.
            reviewed = arrayfun(@(finding) finding.Rule == "unresolved-initialization-call" && ...
                ~isempty(finding.Diagnostic) && ~isempty(finding.Diagnostic.SourceSpan) && ...
                any(reviewedAxesOffsets == finding.Diagnostic.SourceSpan.StartOffset), findings);
            findings(reviewed) = [];
            document.Metadata.HasUnresolvedInitialization = document.Metadata.HasUnresolvedInitialization || any( ...
                ~ismember(unresolvedOffsets, reviewedAxesOffsets));
            % The classification of every statement is published at once, before validation reads it.
            document.publishSourceFindings(findings);
            yamada.model.SourceEffectSummary.refresh(document);

            % Keep the Open-time range warning available to later model validation.
            if ~isempty(availability) && strlength(runningRelease) > 0
                releaseDiagnostic = yamada.source.AppSourceParser.releaseDiagnostic( ...
                    statements, initializationOrder, sourceRegistry, availability, runningRelease);
                if ~isempty(releaseDiagnostic), document.Metadata.SourceReleaseDiagnostic = releaseDiagnostic; end
            end
            % The release warning leads, then source findings, then this load's validation findings.
            validation = yamada.validation.ModelValidator.check(document, propertyNames);
            document.markSaved();
            document.finishParsedSource(validation, isempty(propertyNames));
            diagnostics = document.Diagnostics;
        end
    end

    methods (Static, Access = private)
        function diagnostic = releaseDiagnostic(statements, order, sourceRegistry, availability, runningRelease)
            % releaseDiagnostic Intersect catalog availability of recognizable initialization syntax.
            arguments (Input)
                statements omal.SourceStatement
                order double
                sourceRegistry (1, 1) yamada.model.ComponentRegistry
                availability (1, 1) struct
                runningRelease (1, 1) string
            end
            arguments (Output)
                diagnostic yamada.model.Diagnostic
            end

            % Recover source variant identities and explicit paths even if the runtime cannot use them.
            registry = yamada.model.ComponentRegistry.current();
            variants = dictionary(string([]), string([]));
            usedVariants = strings(1, 0);
            usedProperties = strings(1, 0);
            for index = reshape(unique(order, "stable"), 1, [])
                statement = statements(index);
                creation = yamada.source.AppSourceParser.creationMatch(statement.Text);
                if ~isempty(creation)
                    catalog = sourceRegistry;
                    if ~catalog.contains(creation.Factory), catalog = registry; end
                    if ~catalog.contains(creation.Factory), continue, end
                    definition = catalog.get(creation.Factory);
                    [~, args, settings, ~, supported] = ...
                        yamada.source.PropertySettingSyntax.factory(statement, definition, "");
                    if supported
                        definition = catalog.get(creation.Factory, args);
                    elseif ~isempty(definition.SupportedStyles)
                        continue
                    end
                    variants(creation.Name) = definition.Id;
                    usedVariants(end + 1) = definition.Id;
                    usedProperties = [usedProperties definition.Id + "." + string({settings.Path})];
                    continue
                end
                assignment = yamada.source.AppSourceParser.assignmentMatch(statement.Text);
                if ~isempty(assignment) && isKey(variants, assignment.ComponentName)
                    usedProperties(end + 1) = variants(assignment.ComponentName) + "." + assignment.Path;
                end
            end

            % Derive inclusive lower and exclusive upper bounds from matched entries.
            minimum = "";
            before = "";
            for entry = reshape(availability.variants, 1, [])
                if any(usedVariants == string(entry.id))
                    [minimum, before] = yamada.source.AppSourceParser.intersectReleases(minimum, before, entry.releases);
                end
            end
            for entry = reshape(availability.properties, 1, [])
                if any(usedProperties == string(entry.variantId) + "." + string(entry.path))
                    [minimum, before] = yamada.source.AppSourceParser.intersectReleases(minimum, before, entry.releases);
                end
            end

            % Keep compatible and unbounded releases quiet. Conflicting evidence gets its own warning.
            diagnostic = yamada.model.Diagnostic.empty(1, 0);
            if minimum ~= "" && before ~= "" && minimum >= before
                message = "The component and property usage has no common MATLAB release in the catalog.";
            elseif (minimum ~= "" && runningRelease < minimum) || (before ~= "" && runningRelease >= before)
                lower = "no known minimum";
                upper = "no known maximum";
                if minimum ~= "", lower = minimum; end
                if before ~= ""
                    releases = sort(string({availability.releases.release}));
                    earlier = releases(releases < before);
                    upper = "earlier than " + before;
                    if ~isempty(earlier), upper = earlier(end); end
                end
                message = "Running MATLAB " + runningRelease + ...
                    " is outside the range indicated by this app's components and properties (" + lower + ...
                    " through " + upper + ").";
            else
                return
            end
            diagnostic = yamada.source.AppSourceParser.diagnostic("source-release-range", "warning", ...
                message, "", omal.SourceSpan.empty);
        end

        function [minimum, before] = intersectReleases(minimum, before, bounds)
            % intersectReleases Narrow accumulated bounds using one availability record.
            arguments (Input)
                minimum (1, 1) string
                before (1, 1) string
                bounds (1, 1) struct
            end
            arguments (Output)
                minimum (1, 1) string
                before (1, 1) string
            end

            if isfield(bounds, "since") && string(bounds.since) > minimum
                minimum = string(bounds.since);
            end
            if isfield(bounds, "before") && (before == "" || string(bounds.before) < before)
                before = string(bounds.before);
            end
        end

        function setting = scopedSetting(setting, layout, index)
            % scopedSetting Attach a proven original initializer method to one occurrence.
            arguments (Input)
                setting (1, 1) yamada.model.PropertySetting
                layout (1, 1) struct
                index (1, 1) double
            end
            arguments (Output)
                setting (1, 1) yamada.model.PropertySetting
            end
            owner = layout.Owner(index);
            span = omal.SourceSpan.empty;
            match = find(string({layout.Methods.Name}) == owner);
            if isscalar(match), span = layout.Methods(match).Span; end
            setting = setting.withScope(owner, span);
        end
        function diagnostics = syntaxDiagnostics(bytes, filePath, source)
            % syntaxDiagnostics Report the errors MATLAB's Code Analyzer finds in the bytes that were read.
            %   codeIssues reads files only, so BYTES are written to a new
            %   temporary folder under the name of FILEPATH, so that the class
            %   name matches the file name, and the folder is deleted afterwards.
            %   Reading the original file again could see a later change. The
            %   factory configuration keeps user settings out of the check, and
            %   only issues of severity "error" are reported, each with its
            %   range in SOURCE, the decoded text without a byte order mark. The
            %   check never runs the source. When the copy cannot be written
            %   completely or Code Analyzer fails, one error reports that the
            %   source could not be checked, so unchecked source is never parsed.
            arguments (Input)
                bytes uint8
                filePath (1, 1) string
                source (1, 1) string
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
            end
            diagnostics = yamada.model.Diagnostic.empty;

            % Write every byte that was read into a folder of their own, and check that copy.
            folder = string(tempname);
            [~, name, extension] = fileparts(filePath);
            copy = fullfile(folder, name + extension);
            cleanup = onCleanup(@() yamada.source.AppSourceParser.removeFolder(folder));
            fileId = -1;
            try
                [created, message] = mkdir(folder);
                if ~created, error("yamada:AppSourceParser:SyntaxCheckCopy", "%s", message); end
                [fileId, message] = fopen(copy, "wb");
                if fileId < 0, error("yamada:AppSourceParser:SyntaxCheckCopy", "%s", message); end
                written = fwrite(fileId, bytes, "uint8");
                closed = fclose(fileId);
                fileId = -1;
                if written ~= numel(bytes) || closed ~= 0
                    error("yamada:AppSourceParser:SyntaxCheckCopy", "The copy of the source could not be written completely.");
                end
                issues = codeIssues(copy, CodeAnalyzerConfiguration="factory").Issues;
            catch exception
                % Close a copy left open by a failed write, so the folder can be removed.
                if fileId >= 0, fclose(fileId); end
                diagnostics = yamada.source.AppSourceParser.diagnostic("syntax-check-failed", "error", ...
                    "The source could not be checked for syntax errors: " + string(exception.message), "", omal.SourceSpan.empty);
                return
            end

            % Report each error with its range in the decoded text.
            issues = issues(issues.Severity == "error", :);
            code = char(source);
            lineStarts = [1, find(code == newline) + 1];
            for index = 1:height(issues)
                first = min(issues.LineStart(index), numel(lineStarts));
                last = min(issues.LineEnd(index), numel(lineStarts));
                startOffset = min(lineStarts(first) + max(issues.ColumnStart(index), 1) - 1, max(numel(code), 1));
                endOffset = min(max(lineStarts(last) + issues.ColumnEnd(index) - 1, startOffset), max(numel(code), 1));
                diagnostics(end + 1) = yamada.source.AppSourceParser.diagnostic("matlab-syntax-error", "error", ...
                    "Line " + issues.LineStart(index) + ": " + string(issues.Description(index)), "", ...
                    omal.SourceSpan(startOffset, endOffset)); %#ok<AGROW>
            end
            clear cleanup
        end

        function message = unresolvedLayoutMessage(source, statement)
            % unresolvedLayoutMessage Name the line and text of the statement that left the block structure unknown.
            arguments (Input)
                source (1, 1) string
                statement (1, 1) omal.SourceStatement
            end
            arguments (Output)
                message (1, 1) string
            end
            code = char(source);
            line = 1 + nnz(code(1:statement.Span.StartOffset - 1) == newline);
            text = strtrim(statement.Text);
            if strlength(text) > 60, text = extractBefore(text, 58) + "..."; end
            message = "Line " + line + ": yamada could not determine the block structure of the class at """ + text + ...
                """: an end without a block, a function name it cannot read, or a block whose end it cannot find. " + ...
                "Its methods cannot be edited safely.";
        end

        function removeFolder(folder)
            % removeFolder Delete a temporary folder and its files when it exists.
            arguments (Input)
                folder (1, 1) string
            end
            if isfolder(folder), rmdir(folder, "s"); end
        end

        function [bytes, diagnostic] = readBytes(filePath)
            % readBytes Read a file in binary mode without source execution.
            arguments (Input)
                filePath string
            end
            arguments (Output)
                bytes uint8
                diagnostic yamada.model.Diagnostic
            end

            % Return a structured error only when the input file cannot be read.
            bytes = uint8.empty;
            diagnostic = yamada.model.Diagnostic.empty;
            [fileId, message] = fopen(filePath, "rb");
            if fileId < 0
                diagnostic = yamada.source.AppSourceParser.diagnostic( ...
                    "read-failed", "error", string(message), "", ...
                    omal.SourceSpan.empty);
                return
            end
            cleanup = onCleanup(@() fclose(fileId));
            bytes = fread(fileId, Inf, "*uint8")';
            clear cleanup
        end

        function result = isValidUtf8(bytes)
            % isValidUtf8 Return true when bytes round-trip through UTF-8 unchanged.
            arguments (Input)
                bytes uint8
            end
            arguments (Output)
                result (1, 1) logical
            end

            % Reject input that decoding would replace with a different byte sequence.
            decoded = native2unicode(bytes, "UTF-8");
            encoded = unicode2native(decoded, "UTF-8");
            result = isequal(bytes, encoded);
        end

        function [className, isHandle] = findHandleClass(statements)
            % findHandleClass Locate a supported handle-based class declaration.
            arguments (Input)
                statements omal.SourceStatement
            end
            arguments (Output)
                className string
                isHandle logical
            end

            % Match only one declaration form and leave all others unsupported.
            className = "";
            isHandle = false;
            pattern = '^classdef\s+(?<name>[A-Za-z]\w*)\s*<\s*handle\s*$';
            for index = 1:numel(statements)
                tokens = regexp(char(statements(index).Text), pattern, "names", "once");
                if ~isempty(tokens)
                    className = string(tokens.name);
                    isHandle = true;
                    return
                end
            end
        end

        function declarations = propertyDeclarations(statements)
            % propertyDeclarations Collect assignable property declarations by name.
            %   Only blocks directly inside classdef whose end is known and whose
            %   attributes allow assignment are read. Declarations with a default
            %   value are not component slots. An untyped declaration has an empty
            %   DeclaredType. A name declared more than once anywhere in the class,
            %   including in other blocks or with a default, is omitted because no
            %   single declaration can be bound to it.
            arguments (Input)
                statements omal.SourceStatement
            end
            arguments (Output)
                declarations dictionary
            end

            % Read class-level block statements, never method-local properties(app) calls.
            declarations = dictionary(string([]), struct("DeclaredType", {}, "Span", {}));
            declared = strings(1, 0);
            [~, blocks] = yamada.source.ClassSourceLayout.analyze(statements);
            for block = blocks
                for index = block.Start + 1:block.End - 1
                    statement = statements(index);
                    declaration = omal.PropertyDeclarationSyntax.read(statement.Text);
                    if ~declaration.Valid, continue, end
                    declared(end + 1) = declaration.Name; %#ok<AGROW>
                    if block.Assignable && ~declaration.HasDefault
                        declarations(declaration.Name) = struct( ...
                            "DeclaredType", declaration.Type, "Span", statement.Span);
                    end
                end
            end
            % Leave repeated names unbound so their creations report a missing declaration.
            [names, ~, groups] = unique(declared);
            repeated = names(accumarray(groups(:), 1) > 1);
            for name = reshape(repeated, 1, [])
                if isKey(declarations, name), declarations(name) = []; end
            end
        end

        function creation = creationMatch(text)
            % creationMatch Match one direct app component factory assignment.
            arguments (Input)
                text string
            end
            arguments (Output)
                creation
            end

            % Require a complete direct assignment to avoid partial source claims.
            creation = [];
            [name, ~, ~, separator] = yamada.source.ComponentReference.creationTargetText(text);
            if strlength(name) == 0, return, end
            value = extractAfter(text, separator);
            pattern = '^\s*(?<factory>[A-Za-z]\w*)\s*\((?<arguments>[\s\S]*)\)$';
            tokens = regexp(char(value), pattern, "names", "once");
            if ~isempty(tokens)
                creation = struct( ...
                    "Name", name, ...
                    "Factory", string(tokens.factory), ...
                    "Arguments", string(tokens.arguments));
            end
        end

        function assignment = assignmentMatch(text)
            % assignmentMatch Match one direct app component property assignment.
            arguments (Input)
                text string
            end
            arguments (Output)
                assignment
            end

            % Restrict matches to direct paths so callbacks and arbitrary code stay opaque.
            assignment = [];
            [component, path, ~, ~, ~, ~, separator] = yamada.source.ComponentReference.propertyTargetText(text);
            value = strtrim(extractAfter(text, separator));
            if strlength(component) > 0 && strlength(value) > 0
                assignment = struct( ...
                    "ComponentName", component, ...
                    "Path", path, ...
                    "ValueText", value);
            end
        end

        function result = lineEnding(source)
            % lineEnding Identify the source line-ending convention without rewrite.
            arguments (Input)
                source string
            end
            arguments (Output)
                result string
            end

            % Record the observed convention for later no-edit round-trip work.
            if contains(source, sprintf("\r\n"))
                result = "CRLF";
            elseif contains(source, newline)
                result = "LF";
            else
                result = "None";
            end
        end

        function result = diagnostic(code, severity, message, componentId, span)
            % diagnostic Create one parser diagnostic with optional source context.
            arguments (Input)
                code string
                severity string
                message string
                componentId string
                span omal.SourceSpan
            end
            arguments (Output)
                result (1, 1) yamada.model.Diagnostic
            end

            result = yamada.model.Diagnostic( ...
                code, severity, message, componentId, span);
        end

        function finding = classified(document, statement, stage, site, diagnostic, region)
            % classified Key one rule's outputs by the statement occurrence, stage, and execution site.
            %   The occurrence uses the identity scheme of the statement's
            %   settings, and the rule is the code of the diagnostic.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                statement (1, 1) omal.SourceStatement
                stage (1, 1) string
                site (1, 1) double
                diagnostic (1, 1) yamada.model.Diagnostic
                region yamada.model.UnknownSourceRegion {mustBeScalarOrEmpty} = ...
                    yamada.model.UnknownSourceRegion.empty
            end
            arguments (Output)
                finding (1, 1) yamada.model.SourceFinding
            end

            occurrence = document.Metadata.SourceSnapshotId + ":" + string(statement.Span.StartOffset);
            finding = yamada.model.SourceFinding(occurrence, stage, site, diagnostic.Code, diagnostic, region);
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
