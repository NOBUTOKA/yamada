classdef SourceClassifier < handle
    % SourceClassifier Apply the source rules to creation statements and initialization visits.
    %   The classifier decides, for each statement, which source findings its
    %   rules produce: a diagnostic, an unknown region, or both, keyed as
    %   yamada.model.SourceFinding records. It also derives the document
    %   flags that those statements contribute to: unresolved initialization
    %   and the explicit and implicit axes setting calls.
    %
    %   The rules never create components or record settings. A binder does:
    %   the parser's binder creates each record the rules accept and
    %   registers its settings, and the model binder of an edited document
    %   finds the record or setting that the edit already bound. Both bind
    %   through the same decisions, so a whole parse and the classification
    %   of an edited document apply one set of rules. A model binder that
    %   finds no record where the rules expect one raises
    %   yamada:SourceClassifier:UnboundStatement rather than guess.
    %
    %   Example:
    %       [findings, flags] = yamada.source.SourceClassifier.reclassify(document, carried);

    %#ok<*AGROW> Findings are accumulated in the order the rules apply.

    properties (Access = private)
        % Statements - Lexical statements of the classified source.
        Statements omal.SourceStatement = omal.SourceStatement.empty
        % Order - Statement index of each initialization visit.
        Order double = zeros(1, 0)
        % Certain - Whether each visit runs exactly once on straight-line code.
        Certain logical = false(1, 0)
        % Layout - Method layout of the classified source.
        Layout struct = struct()
        % PathDiagnostics - Diagnostics of the initialization order itself.
        PathDiagnostics yamada.model.Diagnostic = yamada.model.Diagnostic.empty
        % Occurrences - Occurrence identity of each statement.
        Occurrences string = strings(1, 0)
        % Prefix - Identity prefix for a position that starts no statement.
        Prefix string = ""
        % Document - Document whose records the binder creates or finds.
        Document
        % Catalog - Registries and availability of the classified source.
        Catalog struct = struct()
        % HasCatalog - Whether Catalog holds the source availability.
        HasCatalog logical = false
        % Declarations - Assignable component declarations by name.
        Declarations
        % HasDeclarations - Whether Declarations was read.
        HasDeclarations logical = false
        % Binder - Function handles that create or find what the rules accept.
        Binder struct = struct()
        % Names - Names of the records bound so far, in creation order.
        Names string = strings(1, 0)
        % Bound - Records bound so far, parallel to Names.
        Bound yamada.model.ComponentRecord = yamada.model.ComponentRecord.empty
        % BoundByName - Position in Bound of the first record bound under each name.
        BoundByName dictionary = dictionary(string([]), [])
        % BoundById - Position in Bound of the record with each identity.
        BoundById dictionary = dictionary(string([]), [])
        % RuleMemo - Memo of the registries this source is classified with, once read.
        RuleMemo yamada.source.SourceRuleMemo = yamada.source.SourceRuleMemo.empty
        % Unresolved - Whether a statement leaves initialization unresolved.
        Unresolved logical = false
        % CompletedStatements - Statements whose creation rules ran to the end.
        CompletedStatements double = zeros(1, 0)
        % CompletedVisits - Initialization visits whose rules ran to the end.
        CompletedVisits double = zeros(1, 0)
    end

    methods
        function obj = SourceClassifier(context, binder)
            % SourceClassifier Prepare the rules for one source and one binder.
            %   CONTEXT holds Statements, Order, Certain, Layout,
            %   PathDiagnostics, Occurrences, Prefix, and Document, and
            %   optionally Catalog and Declarations. BINDER holds the
            %   function handles Create, Creation, Assignment, Record, and
            %   Effects, and optionally RecordsSettings, true for a binder
            %   that records the factory settings of each creation it binds.
            arguments (Input)
                context (1, 1) struct
                binder (1, 1) struct
            end
            arguments (Output)
                obj (1, 1) yamada.source.SourceClassifier
            end
            obj.Statements = context.Statements;
            obj.Order = reshape(context.Order, 1, []);
            obj.Certain = reshape(logical(context.Certain), 1, []);
            obj.Layout = context.Layout;
            obj.PathDiagnostics = reshape(context.PathDiagnostics, 1, []);
            obj.Occurrences = context.Occurrences;
            obj.Prefix = context.Prefix;
            obj.Document = context.Document;
            if isfield(context, "Catalog"), obj.Catalog = context.Catalog; obj.HasCatalog = true; end
            if isfield(context, "Declarations"), obj.Declarations = context.Declarations; obj.HasDeclarations = true; end
            obj.Binder = binder;
        end

        function result = classify(obj)
            % classify Apply every rule to every statement and initialization visit.
            %   The result holds Findings, in the order initialization path,
            %   creation statements in creation order, and initialization
            %   visits; and the flags HasUnresolvedInitialization,
            %   HasAxesSettingCalls, and HasImplicitAxesCalls.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
            end
            arguments (Output)
                result (1, 1) struct
            end

            % The initialization order reports its own calls and returns first.
            findings = yamada.model.SourceFinding.empty(1, 0);
            for diagnostic = obj.PathDiagnostics
                occurrence = "";
                if ~isempty(diagnostic.SourceSpan), occurrence = obj.occurrenceAt(diagnostic.SourceSpan.StartOffset); end
                findings(end + 1) = yamada.model.SourceFinding(occurrence, "initialization-path", 0, diagnostic.Code, diagnostic);
            end

            % Creation statements are classified in initialization order, then in file order.
            obj.Names = strings(1, 0); obj.Bound = yamada.model.ComponentRecord.empty; obj.Unresolved = false;
            obj.BoundByName = dictionary(string([]), []); obj.BoundById = dictionary(string([]), []);
            creationOrder = unique(obj.Order, "stable");
            creationOrder = [creationOrder setdiff(1:numel(obj.Statements), creationOrder, "stable")];
            for index = creationOrder
                findings = [findings obj.creationFindings(index)];
                obj.CompletedStatements(end + 1) = index;
            end

            % Each initialization visit is classified with the state of the visits before it.
            [visitFindings, flags] = obj.visitAll();
            findings = [findings visitFindings];

            % Reviewed calls have a finite setting contract; their unresolved-call reports leave.
            unresolvedOffsets = obj.unresolvedOffsets();
            reviewed = arrayfun(@(finding) finding.Rule == "unresolved-initialization-call" && ...
                ~isempty(finding.Diagnostic) && ~isempty(finding.Diagnostic.SourceSpan) && ...
                any(flags.Reviewed == finding.Diagnostic.SourceSpan.StartOffset), findings);
            findings(reviewed) = [];
            result = struct("Findings", findings, ...
                "HasUnresolvedInitialization", obj.Unresolved || any(~ismember(unresolvedOffsets, flags.Reviewed)), ...
                "HasAxesSettingCalls", flags.HasAxesSettingCalls, "HasImplicitAxesCalls", flags.HasImplicitAxesCalls);
        end

        function completed = completed(obj)
            % completed Return the statements and visits whose rules ran to the end, in ascending order.
            %   A target appears once for each time its rules ran, so a
            %   target classified twice appears twice. A target with no
            %   finding is still completed: classification decided that it
            %   produces none.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
            end
            arguments (Output)
                completed (1, 1) struct
            end
            completed = struct("Statements", sort(obj.CompletedStatements), ...
                "Visits", sort(obj.CompletedVisits));
        end
    end

    methods (Static)
        function [findings, flags, completed] = reclassify(document, carried)
            % reclassify Classify every statement of an edited source against the records the edit published.
            %   CARRIED is the source part of the annotations that
            %   yamada.model.SourceLocationUpdate.annotations prepared before
            %   the edit: the analysis and initialization trace of the edited
            %   source, and the occurrence identity each edited statement
            %   keeps. DOCUMENT holds the edited records and settings. The
            %   rules run over every statement and visit as a parse runs
            %   them, so FINDINGS and FLAGS, the document flags the
            %   statements contribute, are those of a parse of the edited
            %   text. COMPLETED holds the Statements and Visits whose rules
            %   ran to the end.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                carried (1, 1) struct
            end
            arguments (Output)
                findings (1, :) yamada.model.SourceFinding
                flags (1, 1) struct
                completed (1, 1) struct
            end
            analysis = carried.Analysis;
            trace = carried.Trace;
            occurrences = yamada.source.SourceClassifier.carriedOccurrences(carried);
            context = struct("Statements", analysis.Statements, "Order", trace.Order, "Certain", trace.Certain, ...
                "Layout", analysis.Layout, "PathDiagnostics", trace.Diagnostics, "Occurrences", occurrences.Values, ...
                "Prefix", occurrences.Prefix, "Document", document);
            classifier = yamada.source.SourceClassifier(context, yamada.source.SourceClassifier.modelBinder(document));
            result = classifier.classify();
            findings = result.Findings;
            flags = rmfield(result, "Findings");
            completed = classifier.completed();
        end

        function binder = modelBinder(document)
            % modelBinder Return a binder that finds the records and settings an edited document already holds.
            %   Each statement the rules bind must already be bound: a
            %   creation to its record, an assignment visit to its setting,
            %   and a reviewed axes call to one setting per effect. Otherwise
            %   the binder raises yamada:SourceClassifier:UnboundStatement.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                binder (1, 1) struct
            end
            binder = struct("Create", @(plan) yamada.source.SourceClassifier.boundCreation(document, plan), ...
                "Creation", @(varargin) [], ...
                "Assignment", @yamada.source.SourceClassifier.boundAssignment, ...
                "Record", @(varargin) [], "Effects", @yamada.source.SourceClassifier.boundEffects);
        end

        function catalog = catalogContext(statements, runningRelease)
            % catalogContext Read the source availability that decides which factories a source may use.
            %   Availability is read when the registry projects a release
            %   catalog or a running release is given. A source that uses a
            %   factory the running catalog lacks is read with the catalog
            %   of the release that offers it.
            arguments (Input)
                statements omal.SourceStatement
                runningRelease (1, 1) string = ""
            end
            arguments (Output)
                catalog (1, 1) struct
            end
            registry = yamada.model.ComponentRegistry.current();
            catalog = struct("Registry", registry, "SourceRegistry", registry, "Availability", [], ...
                "UnavailableFactories", strings(1, 0), "Unavailable", struct("id", {}, "factory", {}, "releases", {}), ...
                "VariantIds", registry.listVariantIds(), "CreationOffsets", zeros(1, 0));
            catalogFolder = "";
            if strlength(registry.CatalogRoot) > 0 || strlength(runningRelease) > 0
                catalogRoot = registry.CatalogRoot;
                if catalogRoot == "", catalogRoot = yamada.catalog.ComponentCatalogLoader.defaultCatalogRoot(); end
                catalogFolder = fileparts(catalogRoot);
                indexPath = fullfile(catalogFolder, "availability.json");
                if isfile(indexPath)
                    catalog.Availability = jsondecode(fileread(indexPath));
                    catalog.Unavailable = catalog.Availability.variants(~ismember( ...
                        string({catalog.Availability.variants.id}), catalog.VariantIds));
                    catalog.UnavailableFactories = string({catalog.Unavailable.factory});
                end
            end
            % Only a recognized factory of a creation statement is an initialization creation.
            for index = 1:numel(statements)
                creation = yamada.source.SourceClassifier.creationMatch(statements(index).Text);
                if isempty(creation), continue, end
                if catalog.SourceRegistry == registry && any(catalog.UnavailableFactories == creation.Factory)
                    catalog.SourceRegistry = yamada.catalog.ComponentCatalogLoader.loadReference( ...
                        fullfile(catalogFolder, string(catalog.Availability.surfaceRelease)));
                end
                if registry.contains(creation.Factory) || catalog.SourceRegistry.contains(creation.Factory)
                    catalog.CreationOffsets(end + 1) = statements(index).Span.StartOffset;
                end
            end
        end

        function declarations = propertyDeclarations(statements, blocks)
            % propertyDeclarations Collect assignable property declarations by name.
            %   Only blocks directly inside classdef whose end is known and whose
            %   attributes allow assignment are read. Declarations with a default
            %   value are not component slots. An untyped declaration has an empty
            %   DeclaredType. A name declared more than once anywhere in the class,
            %   including in other blocks or with a default, is omitted because no
            %   single declaration can be bound to it.
            %   BLOCKS are the property blocks of
            %   yamada.source.ClassSourceLayout.analyze for STATEMENTS.
            arguments (Input)
                statements omal.SourceStatement
                blocks struct
            end
            arguments (Output)
                declarations dictionary
            end

            % Read class-level block statements, never method-local properties(app) calls.
            declarations = dictionary(string([]), struct("DeclaredType", {}, "Span", {}));
            declared = strings(1, 0);
            for block = blocks
                for index = block.Start + 1:block.End - 1
                    statement = statements(index);
                    declaration = omal.PropertyDeclarationSyntax.read(statement.Text);
                    if ~declaration.Valid, continue, end
                    declared(end + 1) = declaration.Name;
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
    end

    methods (Access = private)
        function findings = creationFindings(obj, index)
            % creationFindings Apply the creation rules to one statement and bind the component they accept.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                index (1, 1) double
            end
            arguments (Output)
                findings (1, :) yamada.model.SourceFinding
            end
            findings = yamada.model.SourceFinding.empty(1, 0);
            statement = obj.Statements(index);
            creation = obj.creationOf(statement.Text);
            if isempty(creation), return, end
            catalog = obj.catalog();
            registry = catalog.Registry;
            reached = ismember(index, obj.Order);
            syntax = obj.creationSyntax(statement);

            % An unregistered factory is preserved as source.
            if ~syntax.Registered
                findings(end + 1) = obj.finding(index, "creation", 0, "unsupported-factory", ...
                    "Component factory is not registered and was retained as source.", creation.Name, true);
                obj.assertUnbound(statement, creation.Name);
                return
            end
            if ~syntax.Supported
                obj.Unresolved = obj.Unresolved || reached;
                findings(end + 1) = obj.finding(index, "creation", 0, "nonliteral-creation-argument", ...
                    "Component creation has an unsupported argument and was retained as source.", creation.Name, true);
                obj.assertUnbound(statement, creation.Name);
                return
            end
            definition = syntax.Definition;
            parentName = syntax.ParentName;
            creationArguments = syntax.CreationArguments;
            skippedProperties = syntax.Skipped;

            % Resolve declaration metadata and parent identity before binding.
            declaredType = definition.DeclaredType;
            declarationSpan = omal.SourceSpan.empty;
            declarations = obj.declarations();
            if isKey(declarations, creation.Name)
                % An untyped declaration keeps the catalog type in the model only.
                declaration = declarations(creation.Name);
                if strlength(declaration.DeclaredType) > 0, declaredType = declaration.DeclaredType; end
                declarationSpan = declaration.Span;
            else
                findings(end + 1) = obj.finding(index, "creation", 0, "missing-component-declaration", ...
                    "Component creation has no matching property declaration.", creation.Name, false);
            end
            parentId = "";
            parent = yamada.model.ComponentRecord.empty;
            unavailableRelease = "";
            if ~any(catalog.VariantIds == definition.Id)
                entry = catalog.Unavailable(string({catalog.Unavailable.id}) == definition.Id);
                if ~isempty(entry) && isfield(entry.releases, "since")
                    unavailableRelease = string(entry.releases.since);
                end
            end
            if strlength(parentName) > 0
                parent = obj.boundNamed(parentName);
                if isempty(parent)
                    obj.Unresolved = obj.Unresolved || reached;
                    findings(end + 1) = obj.finding(index, "creation", 0, "missing-parent", ...
                        "Component parent is not available from supported prior source.", creation.Name, true);
                    obj.assertUnbound(statement, creation.Name);
                    return
                end
                parentId = parent.Id;
                if unavailableRelease == "" && parent.isReleaseUnavailable()
                    unavailableRelease = parent.Metadata.UnavailableRelease;
                end
            end
            if creation.Factory == "colorbar" && (parentId == "" || ...
                    ~yamada.model.SubtreePlacementPlanner.accepts(obj.Document, parent, definition, obj.unboundIds()))
                obj.Unresolved = true;
                findings(end + 1) = obj.finding(index, "creation", 0, "unresolved-colorbar-target", ...
                    "ColorBar has no unique supported axes target.", creation.Name, true);
                obj.assertUnbound(statement, creation.Name);
                return
            end

            % Bind the record only after all ownership is understood.
            plan = struct("Index", index, "Statement", statement, "Name", creation.Name, ...
                "Factory", creation.Factory, "Definition", definition, "DeclaredType", declaredType, ...
                "DeclarationSpan", declarationSpan, "ParentId", parentId, "CreationArguments", {creationArguments}, ...
                "Settings", obj.creationSettings(statement, definition), "UnavailableRelease", unavailableRelease, "Catalog", catalog);
            [component, failure] = obj.Binder.Create(plan);
            if isempty(component)
                obj.Unresolved = obj.Unresolved || reached;
                findings(end + 1) = obj.finding(index, "creation", 0, "invalid-component-creation", ...
                    failure, creation.Name, true);
                return
            end
            obj.Names(end + 1) = component.Name;
            obj.Bound(end + 1) = component;
            if ~isKey(obj.BoundByName, component.Name), obj.BoundByName(component.Name) = numel(obj.Bound); end
            obj.BoundById(component.Id) = numel(obj.Bound);
            for property = skippedProperties
                if registry.isUnavailableSourceProperty(definition.Id, property), continue, end
                findings(end + 1) = obj.finding(index, "creation", 0, "source-creation-property", ...
                    "Creation property was retained as source and omitted from Safe Preview.", component.Id, false);
            end
        end

        function [findings, flags] = visitAll(obj)
            % visitAll Apply the initialization rules to every visit in order.
            %   Each visit is recorded in CompletedVisits where its rules end,
            %   so a visit the loop skips or leaves early stays incomplete.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
            end
            arguments (Output)
                findings (1, :) yamada.model.SourceFinding
                flags (1, 1) struct
            end
            findings = yamada.model.SourceFinding.empty(1, 0);
            flags = struct("HasAxesSettingCalls", false, "HasImplicitAxesCalls", false, "Reviewed", zeros(1, 0));
            created = strings(1, 0);
            currentAxes = "";
            blockedCallNames = string({obj.Layout.Methods.Name});
            unresolvedOffsets = obj.unresolvedOffsets();
            passes = zeros(1, numel(obj.Statements));
            consumed = passes;
            visitCounts = accumarray(reshape(obj.Order, [], 1), 1, [numel(obj.Statements) 1])';
            for visit = 1:numel(obj.Order)
                index = obj.Order(visit);
                statement = obj.Statements(index);
                % The site is which run of this statement this visit is, so other statements never shift it.
                passes(index) = passes(index) + 1;
                pass = passes(index);
                single = obj.Certain(visit) && visitCounts(index) == 1;
                creation = obj.creationOf(statement.Text);
                if ~isempty(creation)
                    component = obj.boundNamed(creation.Name);
                    if ~isempty(component)
                        obj.Binder.Creation(component, visit, index, single);
                        created(end + 1) = component.Id;
                        if any(component.Factory == ["axes", "uiaxes", "polaraxes", "geoaxes"])
                            currentAxes = "";
                            if single, currentAxes = component.Name; end
                        elseif component.Factory == "uifigure"
                            currentAxes = "";
                        end
                    end
                end
                assignment = obj.assignmentOf(statement.Text);
                if ~isempty(assignment) && (assignment.Path == "CurrentAxes" || ...
                        any(unresolvedOffsets == statement.Span.StartOffset))
                    % An unmodeled selection or call invalidates the implicit target.
                    currentAxes = "";
                end
                if isempty(assignment)
                    % Capture reviewed call effects without executing source or granting write ownership.
                    call = yamada.source.AxesSettingPlacement.recognizeCall(statement, blockedCallNames);
                    command = call.Command; tokens = call.Tokens; target = call.Target;
                    if strlength(command) > 0 || contains(statement.Text, "(")
                        if call.IsSelection
                            selected = obj.boundNamed(target);
                            currentAxes = "";
                            if ~isempty(selected) && any(created == selected.Id) && ...
                                    any(selected.Factory == ["axes", "uiaxes", "polaraxes", "geoaxes"]) && single
                                currentAxes = target;
                                flags.Reviewed(end + 1) = statement.Span.StartOffset;
                            end
                            obj.CompletedVisits(end + 1) = visit;
                            continue
                        end
                        implicit = strlength(target) == 0;
                        if implicit && ~isempty(tokens)
                            flags.HasImplicitAxesCalls = true;
                            target = currentAxes;
                        end
                        if implicit && ~isempty(tokens) && (strlength(target) == 0 || ~obj.Certain(visit))
                            findings(end + 1) = obj.finding(index, "initialization", pass, "unresolved-axes-target", ...
                                "No unique axes target can be inferred for this setting.", "", false);
                        end
                        targetComponent = obj.boundNamed(target);
                        if ~isempty(tokens) && ~isempty(targetComponent) && any(created == targetComponent.Id) && ...
                                ~call.IsBlocked && single
                            effects = yamada.source.AxesSettingPlacement.callEffects(call, targetComponent.Factory, implicit);
                            if ~isempty(effects.Paths)
                                if implicit
                                    findings(end + 1) = obj.finding(index, "initialization", pass, "implicit-axes-target", ...
                                        "Axes setting uses an implicit target inferred as " + target + ".", targetComponent.Id, false);
                                end
                                flags.HasAxesSettingCalls = true;
                                obj.Binder.Effects(statement, index, targetComponent, effects, implicit, target);
                                flags.Reviewed(end + 1) = statement.Span.StartOffset;
                                obj.CompletedVisits(end + 1) = visit;
                                continue
                            end
                        end
                    end
                    % Report command syntax whose effects remain unmodeled, unless an unresolved target was reported.
                    if strlength(command) > 0 && (isempty(tokens) || strlength(target) > 0)
                        findings(end + 1) = obj.finding(index, "initialization", pass, "implicit-axes-target", ...
                            "Axes setting """ + command + """ has no explicit target; its effects are preserved but not modeled.", "", false);
                    end
                    if any(unresolvedOffsets == statement.Span.StartOffset)
                        currentAxes = "";
                    end
                    obj.CompletedVisits(end + 1) = visit;
                    continue
                end
                component = obj.boundNamed(assignment.ComponentName);
                isCreated = ~isempty(component) && any(created == component.Id);
                if isCreated, consumed(index) = consumed(index) + 1; end
                findings = [findings obj.assignmentFindings(statement, index, visit, pass, ...
                    assignment, component, isCreated, consumed(index))];
                obj.CompletedVisits(end + 1) = visit;
            end
        end

        function findings = assignmentFindings(obj, statement, index, visit, pass, assignment, component, created, ordinal)
            % assignmentFindings Apply the assignment rules to one visit and record the setting it writes.
            %   ORDINAL counts the visits of this statement that reached a
            %   created component, this one included.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                statement (1, 1) omal.SourceStatement
                index (1, 1) double
                visit (1, 1) double
                pass (1, 1) double
                assignment (1, 1) struct
                component yamada.model.ComponentRecord {mustBeScalarOrEmpty}
                created (1, 1) logical
                ordinal (1, 1) double
            end
            arguments (Output)
                findings (1, :) yamada.model.SourceFinding
            end
            findings = yamada.model.SourceFinding.empty(1, 0);
            registry = yamada.model.ComponentRegistry.current();
            if isempty(component)
                findings(end + 1) = obj.finding(index, "initialization", pass, "unknown-assignment-component", ...
                    "Property assignment has no supported component record.", assignment.ComponentName, true);
                return
            end

            % Preserve initialization writes that execute before supported creation.
            if ~created
                findings(end + 1) = obj.finding(index, "initialization", pass, "assignment-before-creation", ...
                    "Property assignment precedes supported component creation and was retained as source.", component.Id, true);
                return
            end

            % Preserve assignments outside the direct-parent surface as read-only source.
            parentFactory = "";
            if strlength(component.ParentId) > 0
                parent = obj.boundWithId(component.ParentId);
                if ~isempty(parent), parentFactory = parent.Factory; end
            end
            effectiveProperties = yamada.model.PropertyDefinition.empty;
            if ~component.isReleaseUnavailable()
                effectiveProperties = obj.effectiveProperties(registry, component, parentFactory);
            end
            % Certainty comes from the initialization order, so the rules never read it back from a record.
            certain = obj.Certain(visit);
            setting = obj.Binder.Assignment(statement, index, visit, component, assignment, certain, ordinal);
            if component.isReleaseUnavailable()
                obj.Binder.Record(component, setting, false);
                return
            end
            effectivePaths = string({effectiveProperties.Path});
            if setting.IsReleaseUnavailable && any(effectivePaths == assignment.Path)
                findings(end + 1) = obj.finding(index, "initialization", pass, "source-release-value", ...
                    "This property's value is unavailable in the loaded MATLAB catalog and was retained as source.", component.Id, false);
            end
            if ~any(effectivePaths == assignment.Path)
                obj.Binder.Record(component, setting, false);
                if ~setting.IsReleaseUnavailable && ~registry.isFigureTool(component.Factory)
                    findings(end + 1) = obj.finding(index, "initialization", pass, "context-inapplicable-property", ...
                        "Property assignment is preserved read-only outside its direct-parent context.", component.Id, false);
                end
                return
            end
            % Preserve every occurrence; conditional writes remain uncertain projections.
            obj.Binder.Record(component, setting, true);
            if ~certain
                findings(end + 1) = obj.finding(index, "initialization", pass, "conflicting-property-assignment", ...
                    "Initialization ownership is conditional or repeated; the setting remains read-only.", component.Id, true);
            end
            % Known deferred registrations retain source ownership without generic expression warnings.
            infrastructure = setting.ValueKind == "expression" && certain && ...
                component.Factory == "uifigure" && assignment.Path == "CloseRequestFcn" && ...
                yamada.source.CallbackSourceEdits.isDefaultClose(setting.SourceExpression);
            property = effectiveProperties(effectivePaths == assignment.Path);
            schema = property.ValueSchema;
            callbackBinding = setting.ValueKind == "expression" && certain && ...
                isfield(schema, "kind") && string(schema.kind) == "callback" && ...
                strlength(yamada.source.CallbackSourceAnalyzer.bindingHandler(setting.SourceExpression)) > 0;
            if setting.ValueKind == "expression" && ~infrastructure && ~callbackBinding
                findings(end + 1) = obj.finding(index, "initialization", pass, "source-expression", ...
                    "Property expression was retained as read-only source text.", component.Id, true);
            end
        end

        function finding = finding(obj, index, stage, site, rule, message, owner, preserved)
            % finding Key one rule's warning at a statement, with the statement as its region when it is preserved.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                index (1, 1) double
                stage (1, 1) string
                site (1, 1) double
                rule (1, 1) string
                message (1, 1) string
                owner (1, 1) string
                preserved (1, 1) logical
            end
            arguments (Output)
                finding (1, 1) yamada.model.SourceFinding
            end
            statement = obj.Statements(index);
            diagnostic = yamada.model.Diagnostic(rule, "warning", message, owner, statement.Span);
            region = yamada.model.UnknownSourceRegion.empty;
            if preserved, region = yamada.model.UnknownSourceRegion(statement.Text, statement.Span, rule); end
            finding = yamada.model.SourceFinding(obj.Occurrences(index), stage, site, rule, diagnostic, region);
        end

        function occurrence = occurrenceAt(obj, offset)
            % occurrenceAt Return the identity of the statement starting at OFFSET, or a positional one.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                offset (1, 1) double
            end
            arguments (Output)
                occurrence (1, 1) string
            end
            spans = [obj.Statements.Span];
            index = find([spans.StartOffset] == offset, 1);
            if isempty(index)
                occurrence = obj.Prefix + ":" + string(offset);
            else
                occurrence = obj.Occurrences(index);
            end
        end

        function offsets = unresolvedOffsets(obj)
            % unresolvedOffsets Return the starts of the calls the initialization order left unresolved.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
            end
            arguments (Output)
                offsets (1, :) double
            end
            offsets = zeros(1, 0);
            for diagnostic = obj.PathDiagnostics
                if diagnostic.Code ~= "unresolved-initialization-call" || isempty(diagnostic.SourceSpan), continue, end
                offsets(end + 1) = diagnostic.SourceSpan.StartOffset;
            end
        end

        function component = boundNamed(obj, name)
            % boundNamed Return the record bound under NAME so far, if any.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                name (1, 1) string
            end
            arguments (Output)
                component yamada.model.ComponentRecord {mustBeScalarOrEmpty}
            end
            component = yamada.model.ComponentRecord.empty;
            if strlength(name) == 0, return, end
            if isKey(obj.BoundByName, name), component = obj.Bound(obj.BoundByName(name)); end
        end

        function component = boundWithId(obj, id)
            % boundWithId Return the record bound so far with identity ID, if any.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                id (1, 1) string
            end
            arguments (Output)
                component yamada.model.ComponentRecord {mustBeScalarOrEmpty}
            end
            component = yamada.model.ComponentRecord.empty;
            if isKey(obj.BoundById, id), component = obj.Bound(obj.BoundById(id)); end
        end

        function ids = unboundIds(obj)
            % unboundIds Return the document's records that no creation statement has bound so far.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
            end
            arguments (Output)
                ids (1, :) string
            end
            ids = string({obj.Document.Components.Id});
            if ~isempty(obj.Bound), ids = setdiff(ids, string({obj.Bound.Id}), "stable"); end
            ids = reshape(ids, 1, []);
        end

        function assertUnbound(obj, statement, name)
            % assertUnbound Require that the document binds no record to a statement the rules preserve as source.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                statement (1, 1) omal.SourceStatement
                name (1, 1) string
            end
            for component = obj.Document.Components
                if component.Name ~= name || isempty(component.SourceSpans.Creation), continue, end
                if isequal(component.SourceSpans.Creation, statement.Span)
                    error("yamada:SourceClassifier:UnboundStatement", ...
                        "The record of %s is bound to a creation the source rules preserve as source.", name);
                end
            end
        end

        function creation = creationOf(obj, text)
            % creationOf Return creationMatch of TEXT, remembered by text.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                text (1, 1) string
            end
            arguments (Output)
                creation
            end
            creation = obj.memo().value("creation-match", text, @() yamada.source.SourceClassifier.creationMatch(text));
        end

        function assignment = assignmentOf(obj, text)
            % assignmentOf Return assignmentMatch of TEXT, remembered by text.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                text (1, 1) string
            end
            arguments (Output)
                assignment
            end
            assignment = obj.memo().value("assignment-match", text, @() yamada.source.SourceClassifier.assignmentMatch(text));
        end

        function syntax = creationSyntax(obj, statement)
            % creationSyntax Read the factory, definition, parent, and arguments of a creation statement, remembered by text.
            %   Registered is whether either registry offers the factory,
            %   and Supported whether every factory argument is supported.
            %   For a supported creation, Definition is the concrete
            %   definition its positional style selects, ParentName and
            %   CreationArguments are read with that definition, and Skipped
            %   lists the properties retained as source, those the release
            %   cannot apply included. None of these values carries a source position.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                statement (1, 1) omal.SourceStatement
            end
            arguments (Output)
                syntax (1, 1) struct
            end
            catalog = obj.catalog();
            syntax = obj.memo().value("creation-syntax", statement.Text, ...
                @() yamada.source.SourceClassifier.readCreationSyntax(statement, catalog));
        end

        function settings = creationSettings(obj, statement, definition)
            % creationSettings Return the factory settings of a creation statement for a binder that records them.
            %   The settings carry their source positions, so they are read
            %   anew and only for a binder that asks for them.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                statement (1, 1) omal.SourceStatement
                definition (1, 1) yamada.model.ComponentDefinition
            end
            arguments (Output)
                settings yamada.model.PropertySetting
            end
            settings = yamada.model.PropertySetting.empty;
            if ~isfield(obj.Binder, "RecordsSettings") || ~obj.Binder.RecordsSettings, return, end
            registry = obj.catalog().Registry;
            [~, ~, settings] = yamada.source.PropertySettingSyntax.factory(statement, definition, obj.Prefix);
            for settingIndex = 1:numel(settings)
                settings(settingIndex) = registry.protectSourceSetting(definition.Id, settings(settingIndex));
            end
        end

        function properties = effectiveProperties(obj, registry, component, parentFactory)
            % effectiveProperties Return the direct-parent property surface of a component, remembered by its catalog inputs.
            %   The surface depends only on the factory, the parent factory,
            %   the creation arguments, and the registry. Arguments that
            %   cannot be written as JSON are not remembered.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                registry (1, 1) yamada.model.ComponentRegistry
                component (1, 1) yamada.model.ComponentRecord
                parentFactory (1, 1) string
            end
            arguments (Output)
                properties yamada.model.PropertyDefinition
            end
            factory = component.Factory; creationArguments = component.CreationArguments;
            compute = @() registry.getEffectiveProperties(factory, parentFactory, creationArguments);
            memo = obj.memo();
            key = "";
            try
                key = factory + newline + parentFactory + newline + string(jsonencode(creationArguments));
            catch
            end
            if key == "" || registry ~= memo.Registry
                properties = compute();
            else
                properties = memo.value("effective-properties", key, compute);
            end
        end

        function memo = memo(obj)
            % memo Return the memo of the registries this source is classified with.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
            end
            arguments (Output)
                memo (1, 1) yamada.source.SourceRuleMemo
            end
            if isempty(obj.RuleMemo)
                catalog = obj.catalog();
                obj.RuleMemo = yamada.source.SourceRuleMemo.shared(catalog.Registry, catalog.SourceRegistry);
            end
            memo = obj.RuleMemo;
        end

        function catalog = catalog(obj)
            % catalog Return the source availability, reading it at the first creation statement.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
            end
            arguments (Output)
                catalog (1, 1) struct
            end
            if ~obj.HasCatalog
                obj.Catalog = yamada.source.SourceClassifier.catalogContext(obj.Statements);
                obj.HasCatalog = true;
            end
            catalog = obj.Catalog;
        end

        function declarations = declarations(obj)
            % declarations Return the assignable declarations, reading them at the first creation that needs them.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
            end
            arguments (Output)
                declarations dictionary
            end
            if ~obj.HasDeclarations
                blocks = struct("Start", {}, "End", {}, "Assignable", {});
                if isfield(obj.Layout, "PropertyBlocks"), blocks = obj.Layout.PropertyBlocks;
                else, [~, blocks] = yamada.source.ClassSourceLayout.analyze(obj.Statements); end
                obj.Declarations = yamada.source.SourceClassifier.propertyDeclarations(obj.Statements, blocks);
                obj.HasDeclarations = true;
            end
            declarations = obj.Declarations;
        end
    end

    methods (Static, Access = private)
        function syntax = readCreationSyntax(statement, catalog)
            % readCreationSyntax Read what creationSyntax remembers, from one statement and the catalog alone.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
                catalog (1, 1) struct
            end
            arguments (Output)
                syntax (1, 1) struct
            end
            syntax = struct("Registered", false, "Supported", false, "Definition", yamada.model.ComponentDefinition.empty, ...
                "ParentName", "", "CreationArguments", {{}}, "Skipped", strings(1, 0));
            creation = yamada.source.SourceClassifier.creationMatch(statement.Text);
            registry = catalog.Registry; sourceRegistry = catalog.SourceRegistry;
            if ~registry.contains(creation.Factory) && ~sourceRegistry.contains(creation.Factory), return, end
            syntax.Registered = true;

            % Recover an optional parent and safe name/value factory arguments.
            source = registry;
            if sourceRegistry.contains(creation.Factory) && any(catalog.UnavailableFactories == creation.Factory)
                source = sourceRegistry;
            end
            definition = source.get(creation.Factory);
            [parentName, creationArguments, settings, skippedProperties, isSupported] = ...
                yamada.source.PropertySettingSyntax.factory(statement, definition, "");
            if isSupported
                concrete = source.get(creation.Factory, creationArguments);
                usingSourceSurface = source ~= registry;
                usingRuntimeVariant = any(catalog.VariantIds == concrete.Id);
                if usingRuntimeVariant
                    concrete = registry.getById(concrete.Id);
                end
                if concrete.Id ~= definition.Id || (usingSourceSurface && usingRuntimeVariant)
                    % A positional style selects the property surface for subsequent named arguments.
                    [parentName, creationArguments, settings, skippedProperties, isSupported] = ...
                        yamada.source.PropertySettingSyntax.factory(statement, concrete, "");
                end
            end
            if ~isSupported, return, end
            definition = concrete;
            for settingIndex = 1:numel(settings)
                setting = registry.protectSourceSetting(definition.Id, settings(settingIndex));
                if setting.IsReleaseUnavailable && ~any(skippedProperties == setting.Path)
                    skippedProperties(end + 1) = setting.Path;
                end
            end
            syntax = struct("Registered", true, "Supported", true, "Definition", definition, ...
                "ParentName", parentName, "CreationArguments", {creationArguments}, "Skipped", string(skippedProperties));
        end

        function [component, failure] = boundCreation(document, plan)
            % boundCreation Find the record an edited document binds to an accepted creation statement.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                plan (1, 1) struct
            end
            arguments (Output)
                component yamada.model.ComponentRecord {mustBeScalarOrEmpty}
                failure (1, 1) string
            end
            failure = "";
            component = document.getComponentByName(plan.Name);
            if isempty(component) || ~isequal(component.SourceSpans.Creation, plan.Statement.Span)
                error("yamada:SourceClassifier:UnboundStatement", ...
                    "The edited document binds no record to the creation of %s.", plan.Name);
            end
        end

        function setting = boundAssignment(statement, ~, ~, component, assignment, ~, ordinal)
            % boundAssignment Find the setting an edited document binds to one visit of an assignment.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
                ~
                ~
                component (1, 1) yamada.model.ComponentRecord
                assignment (1, 1) struct
                ~
                ordinal (1, 1) double
            end
            arguments (Output)
                setting (1, 1) yamada.model.PropertySetting
            end
            settings = component.Settings;
            matches = settings(string({settings.Method}) == "assignment" & string({settings.Path}) == assignment.Path & ...
                arrayfun(@(item) isequal(item.SourceSpan, statement.Span), settings));
            if numel(matches) < ordinal
                error("yamada:SourceClassifier:UnboundStatement", ...
                    "The edited document binds no setting of %s.%s to this assignment.", component.Name, assignment.Path);
            end
            [~, order] = sort([matches.Sequence]);
            matches = matches(order);
            setting = matches(ordinal);
        end

        function boundEffects(statement, ~, target, effects, implicit, ~)
            % boundEffects Require the settings an edited document binds to each effect of a reviewed axes call.
            %   The target must hold, for every effect path, as many
            %   functionCall settings of this statement in the call's syntax
            %   as the call has effects on that path.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
                ~
                target (1, 1) yamada.model.ComponentRecord
                effects (1, 1) struct
                implicit (1, 1) logical
                ~
            end
            syntax = "call"; if implicit, syntax = "implicitCall"; end
            settings = target.Settings;
            bound = settings(string({settings.Method}) == "functionCall" & string({settings.Syntax}) == syntax & ...
                arrayfun(@(item) isequal(item.SourceSpan, statement.Span), settings));
            boundPaths = string({bound.Path});
            for path = unique(effects.Paths)
                if nnz(boundPaths == path) < nnz(effects.Paths == path)
                    error("yamada:SourceClassifier:UnboundStatement", ...
                        "The edited document binds no %s setting of %s to this axes call.", path, target.Name);
                end
            end
        end

        function occurrences = carriedOccurrences(carried)
            % carriedOccurrences Return each edited statement's identity, kept from the statement it maps to.
            arguments (Input)
                carried (1, 1) struct
            end
            arguments (Output)
                occurrences (1, 1) struct
            end
            statements = carried.Analysis.Statements;
            prefix = string(java.util.UUID.randomUUID());
            spans = [statements.Span];
            values = prefix + ":" + string([spans.StartOffset]);
            % An edited statement keeps the identity its findings had before the edit.
            for identity = carried.Identities
                values(identity.Index) = identity.Occurrence;
            end
            occurrences = struct("Values", reshape(values, 1, []), "Prefix", prefix);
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
