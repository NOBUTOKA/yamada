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
    %       record = yamada.source.SourceClassifier.reclassify(document, carried);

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
        % Previous - Record of the classification this one may reuse, as record returns it.
        Previous struct = struct([])
        % PreviousMapping - Edited statement each statement of Previous maps to, 0 for none.
        PreviousMapping double = zeros(1, 0)
        % PreviousCreations - Creation target of Previous for each edited statement it maps to.
        PreviousCreations dictionary = dictionary(double([]), double([]))
        % PreviousVisits - Visit target of Previous for each edited statement and run.
        PreviousVisits dictionary = dictionary(string([]), double([]))
        % Logging - Whether reads are being recorded for the target under evaluation.
        Logging logical = false
        % LogKeys - Inputs the target under evaluation read.
        LogKeys string = strings(1, 0)
        % LogValues - Value of each input when it was read.
        LogValues string = strings(1, 0)
        % Templates - Arguments of each finding the target under evaluation produced.
        Templates struct = struct("Stage", {}, "Site", {}, "Rule", {}, "Message", {}, "Owner", {}, "Preserved", {})
        % Creations - Record of each creation target, in creation order.
        Creations struct = struct([])
        % Visits - Record of each visit target, in visit order.
        Visits struct = struct([])
        % Created - Records whose creation a visit before the current one ran.
        Created dictionary = dictionary(string([]), true(0))
        % CurrentAxes - Name of the axes an implicit call targets at the current visit.
        CurrentAxes string = ""
        % Consumed - Visits of each statement that reached a created record so far.
        Consumed double = zeros(1, 0)
        % VisitCounts - Number of visits of each statement.
        VisitCounts double = zeros(1, 0)
        % Targets - The creation order and the pass of each visit (targetsOf), derived once per classification.
        Targets struct = struct([])
        % Contribution - What the visit under evaluation contributes to the flags.
        Contribution struct = struct("Implicit", false, "AxesSetting", false, "Reviewed", false)
        % Bindings - Binder requests of the visit under evaluation, replayed when it is reused.
        Bindings struct = struct("Kind", {}, "RecordId", {}, "Assignment", {}, "Certain", {}, ...
            "Ordinal", {}, "Effects", {}, "Implicit", {}, "Target", {}, "Key", {})
        % Tracking - Whether the targets keep the order of Previous, so state that no target changed reads as before.
        Tracking logical = false
        % Diverged - State keys whose value may differ from the value at the same point of Previous.
        Diverged dictionary = dictionary(string([]), true(0))
        % MayCreate - Whether each statement may create a component: the initialization order runs it and it declares no argument.
        MayCreate logical = false(1, 0)
        % UnresolvedAt - Whether each statement starts a call the initialization order left unresolved.
        UnresolvedAt logical = false(1, 0)
        % Facts - Per-statement fingerprint of the facts the rules read, and the source-wide keys, as record stores them.
        Facts struct = struct()
        % Replayable - Whether each creation target of Previous may be replayed in a run: its statement and the source-wide facts are unchanged.
        ReplayCreation logical = false(1, 0)
        % ReplayVisit - Whether each visit of Previous may be replayed in a run, by visit of Previous.
        ReplayVisit logical = false(1, 0)
        % SettingIndex - Settings the binder holds by record, path, and span, once read.
        SettingIndex
        % HasSettingIndex - Whether SettingIndex was read.
        HasSettingIndex logical = false
        % RecordKeys - recordKey of each record read so far, by identity.
        RecordKeys dictionary = dictionary(string([]), string([]))
        % MethodNames - Names of the class's methods, once read.
        MethodNames string = strings(1, 0)
        % MethodKey - MethodNames joined, as reads record it.
        MethodKey string = ""
        % HasMethodNames - Whether MethodNames was read.
        HasMethodNames logical = false
        % CreatedNow - Record whose creation the visit under evaluation ran, if any.
        CreatedNow string = ""
        % AxesWritten - Whether the visit under evaluation set CurrentAxes.
        AxesWritten logical = false
        % Reused - Number of creation and visit targets whose recorded result was reused.
        Reused double = [0 0]
        % UnresolvedStarts - Starts of the calls the initialization order left unresolved, once read.
        UnresolvedStarts double = zeros(1, 0)
        % HasUnresolvedStarts - Whether UnresolvedStarts was read.
        HasUnresolvedStarts logical = false
        % CatalogKey - Identity of the catalog this source is classified with, once read.
        CatalogKey string = ""
        % RuleMemo - Memo of the registries this source is classified with, once read.
        RuleMemo yamada.source.SourceRuleMemo = yamada.source.SourceRuleMemo.empty
        % Unresolved - Whether a statement leaves initialization unresolved.
        Unresolved logical = false
    end

    methods
        function obj = SourceClassifier(context, binder)
            % SourceClassifier Prepare the rules for one source and one binder.
            %   CONTEXT holds Statements, Order, Certain, Layout,
            %   PathDiagnostics, Occurrences, Prefix, and Document, and
            %   optionally Catalog, Declarations, and Previous with Mapping:
            %   the record of an earlier classification and, for each of its
            %   statements, the edited statement it maps to (0 for none).
            %   BINDER holds the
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
            if isfield(context, "Previous") && ~isempty(context.Previous)
                obj.adoptPrevious(context.Previous, context.Mapping);
            end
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

            obj.classifyTargets();

            % The findings and flags are composed from the target log alone, as an edit publishes them.
            [findings, flags] = yamada.source.SourceClassifier.assemble(obj.Statements, obj.PathDiagnostics, obj.record());
            result = struct("Findings", findings, "HasUnresolvedInitialization", flags.HasUnresolvedInitialization, ...
                "HasAxesSettingCalls", flags.HasAxesSettingCalls, "HasImplicitAxesCalls", flags.HasImplicitAxesCalls);
        end

        function classifyTargets(obj)
            % classifyTargets Apply the rules to every creation target and visit, recording each in the target log.
            %   Creation statements are classified in initialization order,
            %   then in file order, and each visit with the state of the
            %   visits before it. The rules record what each target reads,
            %   its finding templates, its contribution to the flags, and
            %   its effects; nothing else of a target is kept, so record
            %   holds everything its findings and flags are composed from.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
            end
            obj.Names = strings(1, 0); obj.Bound = yamada.model.ComponentRecord.empty; obj.Unresolved = false;
            obj.BoundByName = dictionary(string([]), []); obj.BoundById = dictionary(string([]), []);
            obj.Targets = yamada.source.SourceClassifier.targetsOf(numel(obj.Statements), obj.Order);
            creationOrder = obj.Targets.Creations;
            obj.Creations = struct("Statement", {}, "Keys", {}, "Values", {}, "Templates", {}, ...
                "Unresolved", {}, "RecordId", {}, "RecordName", {}, "RecordKey", {}, "StateKeys", {}, "Replayable", {});
            obj.Facts = obj.facts();
            if ~isempty(obj.Previous), obj.prepareReuse(creationOrder); end
            position = 1;
            while position <= numel(creationOrder)
                % A run of targets whose inputs are all unchanged is replayed at once.
                last = obj.replayableRun(creationOrder, position);
                if last >= position
                    position = position + obj.replayCreations(creationOrder(position:last));
                    if position > last, continue, end
                end
                obj.creationTarget(creationOrder(position));
                position = position + 1;
            end
            obj.visitAll();
        end

        function record = record(obj)
            % record Return what a later classification needs to reuse this one's results.
            %   Creations and Visits hold, for each target, the inputs its
            %   rules read with their values, the findings it produced as
            %   templates, its contribution to the flags, and its effects on
            %   the state of later targets. Reused counts the creation and
            %   visit targets this classification took from an earlier one.
            %   Occurrences and Prefix are the statement identities the
            %   findings were keyed with, so assemble keys them the same way.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
            end
            arguments (Output)
                record (1, 1) struct
            end
            record = struct("Creations", {obj.Creations}, "Visits", {obj.Visits}, "Reused", obj.Reused, ...
                "Facts", obj.Facts, "Certain", obj.Certain, "Occurrences", obj.Occurrences, "Prefix", obj.Prefix);
        end
    end

    methods (Static)
        function record = withIdentities(record, joined)
            % withIdentities Give a parse's classification record the identities of the live records JOINED pairs with its records.
            %   JOINED maps each record identity of the parse to a live one,
            %   as for the findings the parse published. The inputs a target
            %   read name records by identity too, inside their keys and
            %   values, so a later classification can reuse the target only
            %   when those are replaced as well.
            arguments (Input)
                record (1, 1) struct
                joined dictionary
            end
            arguments (Output)
                record (1, 1) struct
            end
            from = keys(joined); to = values(joined);
            if isempty(from) || isequal(from, to), return, end
            for field = ["Creations", "Visits"]
                targets = record.(field);
                named = intersect(["Keys", "Values", "StateKeys", "RecordId", "RecordKey", "CreatedId"], string(fieldnames(targets)));
                for index = 1:numel(targets)
                    for name = reshape(named, 1, [])
                        targets(index).(name) = replace(targets(index).(name), from, to);
                    end
                    % Findings name their owner, and binder requests the record they bind.
                    for item = 1:numel(targets(index).Templates)
                        targets(index).Templates(item).Owner = replace(targets(index).Templates(item).Owner, from, to);
                    end
                    if field == "Creations", continue, end
                    for item = 1:numel(targets(index).Bindings)
                        targets(index).Bindings(item).RecordId = replace(targets(index).Bindings(item).RecordId, from, to);
                    end
                end
                record.(field) = targets;
            end
        end

        function record = reclassify(document, carried, previous)
            % reclassify Classify every statement of an edited source against the records the edit published.
            %   CARRIED is the source part of the annotations that
            %   yamada.model.SourceLocationUpdate.annotations prepared before
            %   the edit: the analysis and initialization trace of the edited
            %   source, and the occurrence identity each edited statement
            %   keeps. DOCUMENT holds the edited records and settings. The
            %   rules run over every statement and visit as a parse runs
            %   them, so FINDINGS and FLAGS, the document flags the
            %   statements contribute, are those of a parse of the edited
            %   text. PREVIOUS
            %   is the record of the classification of the source before the
            %   edit, or empty; CARRIED.Mapping maps its statements to the
            %   edited ones. RECORD is this classification's own record.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                carried (1, 1) struct
                previous struct = struct([])
            end
            arguments (Output)
                record (1, 1) struct
            end
            analysis = carried.Analysis;
            trace = carried.Trace;
            occurrences = yamada.source.SourceClassifier.carriedOccurrences(carried);
            context = struct("Statements", analysis.Statements, "Order", trace.Order, "Certain", trace.Certain, ...
                "Layout", analysis.Layout, "PathDiagnostics", trace.Diagnostics, "Occurrences", occurrences.Values, ...
                "Prefix", occurrences.Prefix, "Document", document);
            if ~isempty(previous)
                context.Previous = previous; context.Mapping = carried.Mapping;
            end
            classifier = yamada.source.SourceClassifier(context, yamada.source.SourceClassifier.modelBinder(document));
            classifier.classifyTargets();
            record = classifier.record();
        end

        function targets = targetsOf(count, order)
            % targetsOf Return the targets a classification of COUNT statements and the visit ORDER has, in its order.
            %   Creations lists the statements in the order their creation
            %   rules run: those the initialization reaches, in the order it
            %   first reaches them, then the others in file order, whose
            %   rules accept no creation. Passes holds, for each visit,
            %   which run of its statement the visit is.
            arguments (Input)
                count (1, 1) double
                order (1, :) double
            end
            arguments (Output)
                targets (1, 1) struct
            end
            creations = unique(order, "stable");
            creations = [creations setdiff(1:count, creations, "stable")];
            passes = zeros(1, count);
            pass = zeros(1, numel(order));
            for visit = 1:numel(order)
                passes(order(visit)) = passes(order(visit)) + 1;
                pass(visit) = passes(order(visit));
            end
            targets = struct("Creations", reshape(creations, 1, []), "Passes", pass);
        end

        function [findings, flags] = assemble(statements, pathDiagnostics, record)
            % assemble Compose the findings and flags a classification publishes from its record alone.
            %   CARRIED is what reclassify classified and RECORD what its
            %   classification returned. The findings are the path findings
            %   of the trace, then each creation target's findings in record
            %   order, then each visit's, keyed with the recorded statement
            %   identities; reports of unresolved calls that a visit reviewed
            %   leave, as classify removes them. The flags are those each
            %   target contributed. No rule runs, so a published result that
            %   differs from this one was not produced by the recorded targets.
            arguments (Input)
                statements omal.SourceStatement
                pathDiagnostics yamada.model.Diagnostic
                record (1, 1) struct
            end
            arguments (Output)
                findings (1, :) yamada.model.SourceFinding
                flags (1, 1) struct
            end
            occurrences = record.Occurrences;
            findings = yamada.source.SourceClassifier.pathFindings(pathDiagnostics, statements, ...
                occurrences, record.Prefix);

            % Each target's findings come from its templates at its statement.
            targets = [num2cell(reshape(record.Creations, 1, [])) num2cell(reshape(record.Visits, 1, []))];
            for target = targets
                for template = reshape(target{1}.Templates, 1, [])
                    findings(end + 1) = yamada.source.SourceClassifier.findingAt( ...
                        statements(target{1}.Statement), occurrences(target{1}.Statement), template); %#ok<AGROW>
                end
            end

            % Reviewed calls leave their unresolved-call reports, as in classify.
            visits = record.Visits;
            reviewed = zeros(1, 0);
            for visit = reshape(visits([visits.Reviewed]), 1, [])
                reviewed(end + 1) = statements(visit.Statement).Span.StartOffset; %#ok<AGROW>
            end
            unresolvedStarts = zeros(1, 0);
            for diagnostic = reshape(pathDiagnostics, 1, [])
                if diagnostic.Code ~= "unresolved-initialization-call" || isempty(diagnostic.SourceSpan), continue, end
                unresolvedStarts(end + 1) = diagnostic.SourceSpan.StartOffset; %#ok<AGROW>
            end
            leaving = arrayfun(@(finding) finding.Rule == "unresolved-initialization-call" && ...
                ~isempty(finding.Diagnostic) && ~isempty(finding.Diagnostic.SourceSpan) && ...
                any(reviewed == finding.Diagnostic.SourceSpan.StartOffset), findings);
            findings(leaving) = [];
            flags = struct("HasUnresolvedInitialization", any([record.Creations.Unresolved]) || ...
                any(~ismember(unresolvedStarts, reviewed)), ...
                "HasAxesSettingCalls", any([visits.AxesSetting]), "HasImplicitAxesCalls", any([visits.Implicit]));
        end

        function digest = bindingDigest(document)
            % bindingDigest Describe every attribute of DOCUMENT's records and settings that the model binder reads.
            %   Two documents with the same digest bind every statement to
            %   records and settings with the same attributes, so a
            %   classification checked against one holds for the other.
            %   Each record contributes its recordKey and creation span, and
            %   each setting its method, path, syntax, span, sequence, and
            %   settingKey. The binder finds records by name and identity and
            %   orders settings by Sequence, so neither the order of the
            %   records nor that of their settings is part of the digest.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                digest (1, 1) string
            end
            components = reshape(document.Components, 1, []);
            parts = strings(1, numel(components));
            for position = 1:numel(components)
                component = components(position);
                creation = component.SourceSpans.Creation;
                span = "";
                if ~isempty(creation), span = string(creation.StartOffset) + "-" + string(creation.EndOffset); end
                settings = reshape(component.Settings, 1, []);
                rows = strings(1, numel(settings));
                for index = 1:numel(settings)
                    setting = settings(index);
                    where = "";
                    if ~isempty(setting.SourceSpan)
                        where = string(setting.SourceSpan.StartOffset) + "-" + string(setting.SourceSpan.EndOffset);
                    end
                    rows(index) = strjoin([setting.Method, setting.Path, string(setting.Syntax), where, ...
                        string(setting.Sequence), yamada.source.SourceClassifier.settingKey(setting)], "|");
                end
                parts(position) = yamada.source.SourceClassifier.recordKey(component) + "|" + span + "{" + strjoin(sort(rows), ";") + "}";
            end
            digest = strjoin(sort(parts), newline);
        end

        function binder = modelBinder(document)
            % modelBinder Return a binder that finds the records and settings an edited document already holds.
            %   Each statement the rules bind must already be bound: a
            %   creation to its record, an assignment visit to its setting,
            %   and a reviewed axes call to one setting per effect. Otherwise
            %   the binder raises yamada:SourceClassifier:UnboundStatement.
            %   Creations are found by name in an index of the records the
            %   document holds when the binder is made. Classification reads
            %   the records and changes none, so the index stays valid for
            %   the binder's one classification, and is not kept after it.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                binder (1, 1) struct
            end
            positions = yamada.source.SourceClassifier.namePositions(document.Components);
            binder = struct("Create", @(plan) yamada.source.SourceClassifier.boundCreation(document, plan, positions), ...
                "Creation", @(varargin) [], ...
                "Assignment", @yamada.source.SourceClassifier.boundAssignment, ...
                "Record", @(varargin) [], "Effects", @yamada.source.SourceClassifier.boundEffects, ...
                "SettingIndex", @() yamada.source.SourceClassifier.settingIndex(document));
        end

        function editable = editableOnSurface(component, properties, path)
            % editableOnSurface Return whether PATH lies on the direct-parent property surface PROPERTIES of an available component.
            arguments (Input)
                component (1, 1) yamada.model.ComponentRecord
                properties yamada.model.PropertyDefinition
                path (1, 1) string
            end
            arguments (Output)
                editable (1, 1) logical
            end
            editable = ~component.isReleaseUnavailable() && any(string({properties.Path}) == path);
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
                    catalog.Availability = yamada.source.SourceClassifier.readAvailability(indexPath);
                    catalog.Unavailable = catalog.Availability.variants(~ismember( ...
                        string({catalog.Availability.variants.id}), catalog.VariantIds));
                    catalog.UnavailableFactories = string({catalog.Unavailable.factory});
                end
            end
            % Only a recognized factory of a creation statement is an initialization creation.
            for index = 1:numel(statements)
                creation = yamada.source.SourceClassifier.creationMatch(statements(index).Text);
                if isempty(creation) || yamada.source.SourceClassifier.declaresArgument(statements(index)), continue, end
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

        function diagnostics = parsedPathDiagnostics(statements, diagnostics)
            % parsedPathDiagnostics Leave the path reports a parse does not make at creation statements.
            %   A parse reads the initialization order with every statement
            %   that assigns a recognized factory (catalogContext) as a
            %   creation, so it reports no unresolved call there, even when
            %   the creation fails and binds no record. An edit reads the
            %   order with the creations of the records alone, which leaves
            %   a failed creation as an unresolved call. The order is the
            %   same, since a factory call names no method the order could
            %   follow; only these reports differ, and they are removed here
            %   so the edit classifies with the reports of a parse.
            arguments (Input)
                statements omal.SourceStatement
                diagnostics yamada.model.Diagnostic
            end
            arguments (Output)
                diagnostics yamada.model.Diagnostic
            end
            if isempty(diagnostics) || isempty(statements), return, end
            spans = [statements.Span];
            starts = [spans.StartOffset];
            % Only the statements with an unresolved-call report are read against the catalog.
            reported = false(1, numel(diagnostics));
            indices = zeros(1, numel(diagnostics));
            for position = 1:numel(diagnostics)
                diagnostic = diagnostics(position);
                if diagnostic.Code ~= "unresolved-initialization-call" || isempty(diagnostic.SourceSpan), continue, end
                index = find(starts == diagnostic.SourceSpan.StartOffset, 1);
                if isempty(index) || isempty(yamada.source.SourceClassifier.creationMatch(statements(index).Text)), continue, end
                reported(position) = true; indices(position) = index;
            end
            if ~any(reported), return, end
            candidates = unique(indices(reported));
            catalog = yamada.source.SourceClassifier.catalogContext(statements(candidates));
            creations = false(1, numel(diagnostics));
            creations(reported) = ismember(starts(indices(reported)), catalog.CreationOffsets);
            diagnostics(creations) = [];
        end

        function result = declaresArgument(statement)
            % declaresArgument Tell whether a statement of an arguments block declares an argument.
            %   A default value such as app.Button = uibutton() in the block
            %   reads as a creation by its text alone, but creates nothing.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = any(statement.Blocks == "arguments");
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
        function applyCreationRules(obj, index)
            % applyCreationRules Apply the creation rules to one statement and bind the component they accept.
            %   As for assignments, only a statement the initialization runs
            %   takes part. Any other creation is runtime behavior or a
            %   declaration, so it stays source without a finding.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                index (1, 1) double
            end
            statement = obj.Statements(index);
            creation = obj.creationOf(statement.Text);
            if isempty(creation), return, end
            if ~obj.mayCreate(index)
                obj.assertUnbound(statement, creation.Name);
                return
            end
            catalog = obj.catalog();
            registry = catalog.Registry;
            syntax = obj.creationSyntax(statement);

            % An unregistered factory is preserved as source.
            if ~syntax.Registered
                obj.report("creation", 0, "unsupported-factory", ...
                    "Component factory is not registered and was retained as source.", creation.Name, true);
                obj.assertUnbound(statement, creation.Name);
                return
            end
            if ~syntax.Supported
                obj.Unresolved = true;
                obj.report("creation", 0, "nonliteral-creation-argument", ...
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
            declared = isKey(declarations, creation.Name);
            declaredKey = "none";
            if declared, declaredKey = "type:" + declarations(creation.Name).DeclaredType; end
            obj.note("declaration:" + creation.Name, declaredKey);
            if declared
                % An untyped declaration keeps the catalog type in the model only.
                declaration = declarations(creation.Name);
                if strlength(declaration.DeclaredType) > 0, declaredType = declaration.DeclaredType; end
                declarationSpan = declaration.Span;
            else
                obj.report("creation", 0, "missing-component-declaration", ...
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
                    obj.Unresolved = true;
                    obj.report("creation", 0, "missing-parent", ...
                        "Component parent is not available from supported prior source.", creation.Name, true);
                    obj.assertUnbound(statement, creation.Name);
                    return
                end
                parentId = parent.Id;
                if unavailableRelease == "" && parent.isReleaseUnavailable()
                    unavailableRelease = parent.Metadata.UnavailableRelease;
                end
            end
            % The target of a ColorBar depends on the document's records, which no recorded input names.
            if creation.Factory == "colorbar", obj.note("document", string(java.util.UUID.randomUUID())); end
            if creation.Factory == "colorbar" && (parentId == "" || ...
                    ~yamada.model.SubtreePlacementPlanner.accepts(obj.Document, parent, definition, obj.unboundIds()))
                obj.Unresolved = true;
                obj.report("creation", 0, "unresolved-colorbar-target", ...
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
                obj.Unresolved = true;
                obj.report("creation", 0, "invalid-component-creation", ...
                    failure, creation.Name, true);
                return
            end
            obj.bind(component);
            for property = skippedProperties
                if registry.isUnavailableSourceProperty(definition.Id, property), continue, end
                obj.report("creation", 0, "source-creation-property", ...
                    "Creation property was retained as source and omitted from Safe Preview.", component.Id, false);
            end
        end

        function visitAll(obj)
            % visitAll Apply the initialization rules to every visit in order.
            %   A visit enters the target log only where its rules end or
            %   its replay succeeds, so a visit the loop skips or leaves
            %   early is missing from it.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
            end
            obj.Created = dictionary(string([]), true(0));
            obj.CurrentAxes = "";
            passes = zeros(1, numel(obj.Statements));
            obj.Consumed = passes;
            obj.Visits = struct("Statement", {}, "Pass", {}, "Keys", {}, "Values", {}, "Templates", {}, ...
                "CreatedId", {}, "AxesWritten", {}, "AxesAfter", {}, "Consumed", {}, "Implicit", {}, "AxesSetting", {}, "Reviewed", {}, ...
                "Bindings", {}, "StateKeys", {}, "Replayable", {});
            % The site is which run of its statement each visit is, so other statements never shift it.
            pass = obj.Targets.Passes;
            visit = 1;
            while visit <= numel(obj.Order)
                % A run of visits whose inputs are all unchanged is replayed at once.
                last = obj.replayableVisits(visit, pass);
                if last >= visit
                    visit = visit + obj.replayVisits(visit:last, pass(visit:last));
                    if visit > last, continue, end
                end
                obj.visitTarget(visit, obj.Order(visit), pass(visit));
                visit = visit + 1;
            end
        end

        function creationTarget(obj, index)
            % creationTarget Classify one creation target, reusing its earlier result when every input it read is unchanged.
            %   The rules read the state only through recorded reads, so a
            %   target whose recorded inputs all read the same again takes
            %   the same path and produces the same findings, contribution,
            %   and binding. Otherwise the rules run again and record anew.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                index (1, 1) double
            end
            earlier = [];
            if ~isempty(obj.Previous) && isKey(obj.PreviousCreations, index)
                earlier = obj.Previous.Creations(obj.PreviousCreations(index));
                [component, valid] = obj.reboundRecord(earlier, index);
                if valid && obj.readsAgain(earlier.Keys, earlier.Values, index, 0)
                    % Replay the binding; the findings are composed from the recorded templates.
                    if ~isempty(component)
                        % The record keeps its identity and attributes, so later targets read it as before.
                        obj.bind(component);
                    else
                        creation = obj.creationOf(obj.Statements(index).Text);
                        if ~isempty(creation), obj.assertUnbound(obj.Statements(index), creation.Name); end
                    end
                    earlier.Statement = index;
                    obj.Creations(end + 1) = earlier;
                    obj.Reused(1) = obj.Reused(1) + 1;
                    return
                end
            end
            obj.startReads();
            obj.note("text", obj.Statements(index).Text);
            obj.Unresolved = false;
            bound = numel(obj.Bound);
            obj.applyCreationRules(index);
            recordId = ""; recordName = ""; recordKey = "none";
            if numel(obj.Bound) > bound
                recordId = obj.Bound(end).Id; recordName = obj.Bound(end).Name; recordKey = obj.keyOf(obj.Bound(end));
            end
            [stateKeys, replayable] = yamada.source.SourceClassifier.stateKeys(obj.LogKeys);
            obj.Creations(end + 1) = struct("Statement", index, "Keys", obj.LogKeys, "Values", obj.LogValues, ...
                "Templates", obj.Templates, "Unresolved", obj.Unresolved, "RecordId", recordId, ...
                "RecordName", recordName, "RecordKey", recordKey, "StateKeys", stateKeys, "Replayable", replayable);
            obj.Unresolved = false;
            obj.Logging = false;
            % A binding that differs from the earlier one changes what later targets read.
            if obj.Tracking
                target = obj.Creations(end);
                if isempty(earlier) || earlier.RecordId ~= target.RecordId || earlier.RecordKey ~= target.RecordKey || ...
                        earlier.RecordName ~= target.RecordName
                    obj.diverge(yamada.source.SourceClassifier.creationEffects(target));
                    if ~isempty(earlier), obj.diverge(yamada.source.SourceClassifier.creationEffects(earlier)); end
                end
            end
        end

        function visitTarget(obj, visit, index, pass)
            % visitTarget Classify one visit, reusing its earlier result when every input it read is unchanged.
            %   A reused visit replays its effects on the visit state: the
            %   record it created, the axes an implicit call targets after
            %   it, and whether it reached a created record.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                visit (1, 1) double
                index (1, 1) double
                pass (1, 1) double
            end
            key = string(index) + ":" + string(pass);
            earlier = [];
            if ~isempty(obj.Previous) && isKey(obj.PreviousVisits, key)
                earlier = obj.Previous.Visits(obj.PreviousVisits(key));
                if obj.readsAgain(earlier.Keys, earlier.Values, index, visit) && ...
                        obj.bindsAgain(earlier.Bindings, index, visit)
                    if earlier.CreatedId ~= "", obj.Created(earlier.CreatedId) = true; end
                    if earlier.AxesWritten, obj.CurrentAxes = earlier.AxesAfter; end
                    obj.Consumed(index) = obj.Consumed(index) + earlier.Consumed;
                    earlier.Statement = index;
                    obj.Visits(end + 1) = earlier;
                    obj.Reused(2) = obj.Reused(2) + 1;
                    return
                end
            end
            obj.startReads();
            obj.Bindings = obj.Bindings([]);
            obj.note("text", obj.Statements(index).Text);
            obj.note("visit", obj.visitKey(index, visit));
            obj.Contribution = struct("Implicit", false, "AxesSetting", false, "Reviewed", false);
            obj.AxesWritten = false;
            obj.CreatedNow = "";
            consumedBefore = obj.Consumed(index);
            obj.visitOne(visit, index, pass);
            createdId = obj.CreatedNow;
            % Only a visit that set the current axes keeps their name, since any other visit's would age unread.
            axesAfter = "";
            if obj.AxesWritten, axesAfter = obj.CurrentAxes; end
            [stateKeys, replayable] = yamada.source.SourceClassifier.stateKeys(obj.LogKeys);
            obj.Visits(end + 1) = struct("Statement", index, "Pass", pass, "Keys", obj.LogKeys, ...
                "Values", obj.LogValues, "Templates", obj.Templates, "CreatedId", createdId, ...
                "AxesWritten", obj.AxesWritten, "AxesAfter", axesAfter, "Consumed", obj.Consumed(index) - consumedBefore, ...
                "Implicit", obj.Contribution.Implicit, "AxesSetting", obj.Contribution.AxesSetting, ...
                "Reviewed", obj.Contribution.Reviewed, "Bindings", obj.Bindings, ...
                "StateKeys", stateKeys, "Replayable", replayable);
            obj.Logging = false;
            % Effects that differ from the earlier visit's change what later visits read.
            if obj.Tracking
                target = obj.Visits(end);
                if isempty(earlier) || earlier.CreatedId ~= target.CreatedId || earlier.AxesWritten ~= target.AxesWritten || ...
                        earlier.AxesAfter ~= target.AxesAfter || earlier.Consumed ~= target.Consumed
                    obj.diverge(yamada.source.SourceClassifier.visitEffects(target, index));
                    if ~isempty(earlier), obj.diverge(yamada.source.SourceClassifier.visitEffects(earlier, index)); end
                end
            end
        end

        function visitOne(obj, visit, index, pass)
            % visitOne Apply the initialization rules to one visit, updating the visit state.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                visit (1, 1) double
                index (1, 1) double
                pass (1, 1) double
            end
            statement = obj.Statements(index);
            single = obj.Certain(visit) && obj.VisitCounts(index) == 1;
            unresolvedCall = obj.isUnresolvedCall(index);
            creation = obj.creationOf(statement.Text);
            if ~isempty(creation) && obj.mayCreate(index)
                component = obj.boundNamed(creation.Name);
                if ~isempty(component)
                    obj.Binder.Creation(component, visit, index, single);
                    obj.Created(component.Id) = true;
                    obj.CreatedNow = component.Id;
                    if any(component.Factory == ["axes", "uiaxes", "polaraxes", "geoaxes"])
                        obj.writeAxes("");
                        if single, obj.writeAxes(component.Name); end
                    elseif component.Factory == "uifigure"
                        obj.writeAxes("");
                    end
                end
            end
            assignment = obj.assignmentOf(statement.Text);
            if ~isempty(assignment) && (assignment.Path == "CurrentAxes" || unresolvedCall)
                % An unmodeled selection or call invalidates the implicit target.
                obj.writeAxes("");
            end
            if isempty(assignment)
                % Capture reviewed call effects without executing source or granting write ownership.
                call = yamada.source.AxesSettingPlacement.recognizeCall(statement, obj.methodNames());
                command = call.Command; tokens = call.Tokens; target = call.Target;
                if strlength(command) > 0 || contains(statement.Text, "(")
                    if call.IsSelection
                        selected = obj.boundNamed(target);
                        obj.writeAxes("");
                        if ~isempty(selected) && obj.isCreated(selected.Id) && ...
                                any(selected.Factory == ["axes", "uiaxes", "polaraxes", "geoaxes"]) && single
                            obj.writeAxes(target);
                            obj.Contribution.Reviewed = true;
                        end
                        return
                    end
                    implicit = strlength(target) == 0;
                    if implicit && ~isempty(tokens)
                        obj.Contribution.Implicit = true;
                        target = obj.currentAxes();
                    end
                    if implicit && ~isempty(tokens) && (strlength(target) == 0 || ~obj.Certain(visit))
                        obj.report("initialization", pass, "unresolved-axes-target", ...
                            "No unique axes target can be inferred for this setting.", "", false);
                    end
                    targetComponent = obj.boundNamed(target);
                    if ~isempty(tokens) && ~isempty(targetComponent) && ...
                            yamada.source.VisitSettings.bindsCall(call, obj.isCreated(targetComponent.Id), single)
                        effects = yamada.source.AxesSettingPlacement.callEffects(call, targetComponent.Factory, implicit);
                        if ~isempty(effects.Paths)
                            if implicit
                                obj.report("initialization", pass, "implicit-axes-target", ...
                                    "Axes setting uses an implicit target inferred as " + target + ".", targetComponent.Id, false);
                            end
                            obj.Contribution.AxesSetting = true;
                            obj.bindEffects(index, targetComponent, effects, implicit, target);
                            obj.Contribution.Reviewed = true;
                            return
                        end
                    end
                end
                % Report command syntax whose effects remain unmodeled, unless an unresolved target was reported.
                if strlength(command) > 0 && (isempty(tokens) || strlength(target) > 0)
                    obj.report("initialization", pass, "implicit-axes-target", ...
                        "Axes setting """ + command + """ has no explicit target; its effects are preserved but not modeled.", "", false);
                end
                if unresolvedCall
                    obj.writeAxes("");
                end
                return
            end
            component = obj.boundNamed(assignment.ComponentName);
            isCreated = ~isempty(component) && obj.isCreated(component.Id);
            if isCreated, obj.Consumed(index) = obj.Consumed(index) + 1; end
            obj.applyAssignmentRules(statement, index, visit, pass, ...
                assignment, component, isCreated, obj.Consumed(index));
        end

        function writeAxes(obj, name)
            % writeAxes Set the axes an implicit call targets after this visit, recording that the visit set it.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                name (1, 1) string
            end
            obj.CurrentAxes = name;
            obj.AxesWritten = true;
        end

        function startReads(obj)
            % startReads Begin recording the reads and findings of one target.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
            end
            obj.Logging = true;
            obj.LogKeys = strings(1, 0);
            obj.LogValues = strings(1, 0);
            obj.Templates = obj.Templates([]);
        end

        function note(obj, key, value)
            % note Record that the target under evaluation read KEY with VALUE.
            %   The first read of a key is kept: the state a target reads
            %   does not change while its rules run, except for state the
            %   target itself writes after reading it.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                key (1, 1) string
                value (1, 1) string
            end
            if ~obj.Logging || any(obj.LogKeys == key), return, end
            obj.LogKeys(end + 1) = key;
            obj.LogValues(end + 1) = value;
        end

        function same = readsAgain(obj, keys, values, index, visit)
            % readsAgain Tell whether every recorded input reads the same value in the current state.
            %   INDEX is the target's statement and VISIT its visit, 0 for a
            %   creation target. An input this classifier cannot read again
            %   never matches.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                keys (1, :) string
                values (1, :) string
                index (1, 1) double
                visit (1, 1) double
            end
            arguments (Output)
                same (1, 1) logical
            end
            same = false;
            % Reads that check a record are not reads of the target under evaluation.
            logging = obj.Logging; obj.Logging = false;
            restore = onCleanup(@() obj.setLogging(logging)); %#ok<NASGU>
            for position = 1:numel(keys)
                key = keys(position);
                kind = key; name = ""; if contains(key, ":"), kind = extractBefore(key, ":"); name = extractAfter(key, ":"); end
                % State that no target changed since Previous reads as it did then.
                if obj.Tracking && any(kind == ["ordinal", "axes", "created", "bound", "bound-id"])
                    stateKey = key;
                    if kind == "ordinal", stateKey = "ordinal:" + string(index); end
                    if ~isKey(obj.Diverged, stateKey), continue, end
                end
                switch kind
                    case "text", current = obj.Statements(index).Text;
                    case "visit", current = string(obj.Certain(visit)) + "|" + string(obj.VisitCounts(index));
                    case "may-create", current = string(obj.MayCreate(index));
                    case "unresolved", current = string(obj.UnresolvedAt(index));
                    case "ordinal", current = string(obj.Consumed(index) + 1);
                    case "catalog", current = obj.CatalogKey;
                    case "methods", current = obj.MethodKey;
                    case "axes", current = obj.CurrentAxes;
                    case "created", current = string(isKey(obj.Created, name));
                    case "bound", current = obj.keyOf(obj.boundNamed(name));
                    case "bound-id", current = obj.keyOf(obj.boundWithId(name));
                    case "declaration"
                        declarations = obj.declarations();
                        current = "none";
                        if isKey(declarations, name), current = "type:" + declarations(name).DeclaredType; end
                    otherwise
                        return
                end
                if current ~= values(position), return, end
            end
            same = true;
        end

        function setLogging(obj, value)
            % setLogging Restore whether reads are recorded.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                value (1, 1) logical
            end
            obj.Logging = value;
        end

        function key = visitKey(obj, index, visit)
            % visitKey Describe the visit facts the rules read: its certainty and how often its statement runs.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                index (1, 1) double
                visit (1, 1) double
            end
            arguments (Output)
                key (1, 1) string
            end
            key = string(obj.Certain(visit)) + "|" + string(obj.VisitCounts(index));
        end

        function result = mayCreate(obj, index)
            % mayCreate Tell, recording the read, whether a creation statement may create a component.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                index (1, 1) double
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = obj.MayCreate(index);
            obj.note("may-create", string(result));
        end

        function result = isUnresolvedCall(obj, index)
            % isUnresolvedCall Tell, recording the read, whether the initialization order left a call of this statement unresolved.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                index (1, 1) double
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = any(obj.unresolvedOffsets() == obj.Statements(index).Span.StartOffset);
            obj.note("unresolved", string(result));
        end

        function result = isCreated(obj, id)
            % isCreated Tell, recording the read, whether a visit before this one created the record ID.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                id (1, 1) string
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = isKey(obj.Created, id);
            obj.note("created:" + id, string(result));
        end

        function name = currentAxes(obj)
            % currentAxes Return, recording the read, the axes an implicit call targets at this visit.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
            end
            arguments (Output)
                name (1, 1) string
            end
            name = obj.CurrentAxes;
            obj.note("axes", name);
        end

        function names = methodNames(obj)
            % methodNames Return, recording the read, the names of the class's methods, which shadow call names.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
            end
            arguments (Output)
                names (1, :) string
            end
            if ~obj.HasMethodNames
                obj.MethodNames = reshape(string({obj.Layout.Methods.Name}), 1, []);
                obj.MethodKey = strjoin(obj.MethodNames, ",");
                obj.HasMethodNames = true;
            end
            names = obj.MethodNames;
            obj.note("methods", obj.MethodKey);
        end

        function key = keyOf(obj, component)
            % keyOf Return recordKey of a bound record, computed once per record in this classification.
            %   The records a classification reads do not change while it
            %   runs, so one key per identity serves every read.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                component yamada.model.ComponentRecord {mustBeScalarOrEmpty}
            end
            arguments (Output)
                key (1, 1) string
            end
            if isempty(component), key = "none"; return, end
            if isKey(obj.RecordKeys, component.Id), key = obj.RecordKeys(component.Id); return, end
            key = yamada.source.SourceClassifier.recordKey(component);
            obj.RecordKeys(component.Id) = key;
        end

        function bind(obj, component)
            % bind Add a record to the records bound so far.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                component (1, 1) yamada.model.ComponentRecord
            end
            obj.Names(end + 1) = component.Name;
            obj.Bound(end + 1) = component;
            if ~isKey(obj.BoundByName, component.Name), obj.BoundByName(component.Name) = numel(obj.Bound); end
            obj.BoundById(component.Id) = numel(obj.Bound);
        end

        function [component, valid] = reboundRecord(obj, earlier, index)
            % reboundRecord Bind again, as the rules bind it, the record an earlier creation target bound.
            %   The binder is asked for the record of the creation the
            %   edited statement names, exactly as the rules ask it, so a
            %   reused target binds only what whole classification binds.
            %   The record must keep the identity and the attributes the
            %   earlier target bound (recordKey), because the rules read
            %   those attributes; otherwise the target is not valid and its
            %   rules run again. A target that bound nothing is valid with
            %   an empty record; its callers require that the statement is
            %   still unbound. Reuse happens only with the model binder of
            %   reclassify, which finds records and creates none.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                earlier (1, 1) struct
                index (1, 1) double
            end
            arguments (Output)
                component yamada.model.ComponentRecord {mustBeScalarOrEmpty}
                valid (1, 1) logical
            end
            component = yamada.model.ComponentRecord.empty;
            valid = earlier.RecordId == "";
            if valid, return, end

            % The statement must still create the record under the name the earlier target bound.
            statement = obj.Statements(index);
            creation = obj.creationOf(statement.Text);
            if isempty(creation) || creation.Name ~= earlier.RecordName, return, end

            % The binder of whole classification finds the record, or refuses as it refuses the rules.
            try
                component = obj.Binder.Create(struct("Name", creation.Name, "Statement", statement));
            catch exception
                if exception.identifier ~= "yamada:SourceClassifier:UnboundStatement", rethrow(exception), end
                component = yamada.model.ComponentRecord.empty;
                return
            end
            valid = ~isempty(component) && component.Id == earlier.RecordId && obj.keyOf(component) == earlier.RecordKey;
        end

        function setting = bindAssignment(obj, index, visit, component, assignment, certain, ordinal)
            % bindAssignment Ask the binder for the setting of one assignment visit, recording the request.
            %   The setting's value kind, expression, and availability are
            %   inputs of the rules, so they are recorded with the request.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                index (1, 1) double
                visit (1, 1) double
                component (1, 1) yamada.model.ComponentRecord
                assignment (1, 1) struct
                certain (1, 1) logical
                ordinal (1, 1) double
            end
            arguments (Output)
                setting (1, 1) yamada.model.PropertySetting
            end
            setting = obj.Binder.Assignment(obj.Statements(index), index, visit, component, assignment, certain, ordinal);
            if ~obj.Logging, return, end
            obj.Bindings(end + 1) = struct("Kind", "assignment", "RecordId", component.Id, "Assignment", assignment, ...
                "Certain", certain, "Ordinal", ordinal, "Effects", [], "Implicit", false, "Target", "", ...
                "Key", yamada.source.SourceClassifier.settingKey(setting));
        end

        function bindEffects(obj, index, target, effects, implicit, targetName)
            % bindEffects Ask the binder to check the settings of a reviewed axes call, recording the request.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                index (1, 1) double
                target (1, 1) yamada.model.ComponentRecord
                effects (1, 1) struct
                implicit (1, 1) logical
                targetName (1, 1) string
            end
            obj.Binder.Effects(obj.Statements(index), index, target, effects, implicit, targetName);
            if ~obj.Logging, return, end
            % The value spans hold for this source only, and a repeated request needs none, so they are not kept.
            effects.OwnedSpans = {};
            obj.Bindings(end + 1) = struct("Kind", "effects", "RecordId", target.Id, "Assignment", [], ...
                "Certain", false, "Ordinal", 0, "Effects", effects, "Implicit", implicit, "Target", targetName, "Key", "");
        end

        function same = bindsAgain(obj, bindings, index, visit)
            % bindsAgain Repeat a reused visit's binder requests and tell whether each binds as before.
            %   A binder that cannot bind raises, as it does when the rules
            %   run, so a reused visit is checked as strictly as a
            %   classified one.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                bindings struct
                index (1, 1) double
                visit (1, 1) double
            end
            arguments (Output)
                same (1, 1) logical
            end
            same = false;
            logging = obj.Logging; obj.Logging = false;
            restore = onCleanup(@() obj.setLogging(logging)); %#ok<NASGU>
            for binding = reshape(bindings, 1, [])
                component = obj.boundWithId(binding.RecordId);
                if isempty(component), return, end
                if binding.Kind == "assignment"
                    setting = obj.bindAssignment(index, visit, component, binding.Assignment, ...
                        binding.Certain, binding.Ordinal);
                    if yamada.source.SourceClassifier.settingKey(setting) ~= binding.Key, return, end
                else
                    obj.bindEffects(index, component, binding.Effects, binding.Implicit, binding.Target);
                end
            end
            same = true;
        end

        function prepareReuse(obj, creationOrder)
            % prepareReuse Read once the facts every reuse check compares, and find where state may differ from Previous.
            %   Tracking holds when the targets that map to Previous run in
            %   its order. Then a state key differs from its value at the
            %   same point of Previous only through a target whose effects
            %   differ: one classified anew with other effects, or one of
            %   Previous that no longer runs. The effects of the latter are
            %   marked diverged from the start.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                creationOrder (1, :) double
            end
            count = numel(obj.Statements);

            % Each target that maps to Previous must keep its relative order.
            earlierCreations = zeros(1, 0);
            for index = creationOrder
                if isKey(obj.PreviousCreations, index), earlierCreations(end + 1) = obj.PreviousCreations(index); end
            end
            passes = zeros(1, count);
            visitKeys = strings(1, numel(obj.Order));
            earlierVisits = zeros(1, 0);
            for visit = 1:numel(obj.Order)
                index = obj.Order(visit);
                passes(index) = passes(index) + 1;
                visitKeys(visit) = string(index) + ":" + string(passes(index));
                if isKey(obj.PreviousVisits, visitKeys(visit)), earlierVisits(end + 1) = obj.PreviousVisits(visitKeys(visit)); end
            end
            obj.Tracking = all(diff(earlierCreations) > 0) && all(diff(earlierVisits) > 0);
            if ~obj.Tracking, return, end

            % A target replays in a run when its statement's facts and the source-wide facts are unchanged.
            before = obj.Previous.Facts;
            if isfield(before, "Statements") && before.Catalog == obj.Facts.Catalog && ...
                    before.Methods == obj.Facts.Methods && before.Declarations == obj.Facts.Declarations
                mapping = obj.PreviousMapping;
                same = false(1, numel(before.Statements));
                mapped = find(mapping(1:min(end, numel(same))) > 0);
                same(mapped) = before.Statements(mapped) == obj.Facts.Statements(mapping(mapped));
                creations = obj.Previous.Creations;
                old = [creations.Statement];
                obj.ReplayCreation = same(old) & [creations.Replayable];
                visits = obj.Previous.Visits;
                old = [visits.Statement];
                obj.ReplayVisit = same(old) & [visits.Replayable];
            end

            % The effects of targets of Previous that no longer run differ from the start.
            for position = setdiff(1:numel(obj.Previous.Creations), earlierCreations)
                obj.diverge(yamada.source.SourceClassifier.creationEffects(obj.Previous.Creations(position)));
            end
            for position = setdiff(1:numel(obj.Previous.Visits), earlierVisits)
                target = obj.Previous.Visits(position);
                index = NaN;
                if target.Statement <= numel(obj.PreviousMapping) && obj.PreviousMapping(target.Statement) > 0
                    index = obj.PreviousMapping(target.Statement);
                end
                obj.diverge(yamada.source.SourceClassifier.visitEffects(target, index));
            end
        end

        function diverge(obj, keys)
            % diverge Mark state keys whose value may differ from Previous at this point and later.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                keys (1, :) string
            end
            for key = keys
                obj.Diverged(key) = true;
            end
        end

        function facts = facts(obj)
            % facts Fingerprint the facts the rules read of each statement, and the source-wide ones.
            %   A statement's fingerprint joins its text, whether it may
            %   create a component, whether it starts a call that the
            %   initialization order left unresolved, and how often it runs. The
            %   source-wide facts are the catalog, the method names, and the
            %   text of the property blocks the declarations come from.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
            end
            arguments (Output)
                facts (1, 1) struct
            end
            count = numel(obj.Statements);
            % One count of visits per statement serves the facts, the creation rules, and the visit rules.
            obj.VisitCounts = accumarray(reshape(obj.Order, [], 1), 1, [count 1])';
            obj.MayCreate = obj.VisitCounts > 0;
            if count == 0
                starts = zeros(1, 0);
            else
                spans = [obj.Statements.Span]; starts = [spans.StartOffset];
            end
            obj.UnresolvedAt = ismember(starts, obj.unresolvedOffsets());
            texts = reshape(string({obj.Statements.Text}), 1, []);
            % Only the statements after an arguments header can declare arguments, so the rest are not read.
            for header = find(startsWith(strip(texts), "arguments"))
                index = header + 1;
                while index <= count && yamada.source.SourceClassifier.declaresArgument(obj.Statements(index))
                    obj.MayCreate(index) = false;
                    index = index + 1;
                end
            end
            statements = texts + char(1) + string(obj.MayCreate) + char(1) + string(obj.UnresolvedAt) + char(1) + string(obj.VisitCounts);
            obj.catalog();
            obj.methodNames();
            blocks = struct("Start", {}, "End", {}, "Assignable", {});
            if isfield(obj.Layout, "PropertyBlocks"), blocks = obj.Layout.PropertyBlocks; end
            declarations = strings(1, 0);
            for block = reshape(blocks, 1, [])
                declarations(end + 1) = string(block.Assignable) + char(2) + strjoin(texts(block.Start + 1:block.End - 1), char(1));
            end
            if ~isfield(obj.Layout, "PropertyBlocks")
                % Declarations read without known blocks are not fingerprinted, so they never match.
                declarations = string(java.util.UUID.randomUUID());
            end
            facts = struct("Statements", statements, "Catalog", obj.CatalogKey, "Methods", obj.MethodKey, ...
                "Declarations", strjoin(declarations, char(3)));
        end

        function last = replayableRun(obj, order, first)
            % replayableRun Return the last position of the run of creation targets from FIRST that replay, FIRST - 1 for none.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                order (1, :) double
                first (1, 1) double
            end
            arguments (Output)
                last (1, 1) double
            end
            last = first - 1;
            if isempty(obj.ReplayCreation), return, end
            checkState = numEntries(obj.Diverged) > 0;
            for position = first:numel(order)
                index = order(position);
                if ~isKey(obj.PreviousCreations, index), return, end
                earlier = obj.PreviousCreations(index);
                if ~obj.ReplayCreation(earlier), return, end
                if checkState && obj.readsDiverged(obj.Previous.Creations(earlier).StateKeys, index), return, end
                last = position;
            end
        end

        function last = replayableVisits(obj, first, pass)
            % replayableVisits Return the last visit of the run from FIRST that replays, FIRST - 1 for none.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                first (1, 1) double
                pass (1, :) double
            end
            arguments (Output)
                last (1, 1) double
            end
            last = first - 1;
            if isempty(obj.ReplayVisit), return, end
            checkState = numEntries(obj.Diverged) > 0;
            before = obj.Previous.Certain;
            for visit = first:numel(obj.Order)
                index = obj.Order(visit);
                key = string(index) + ":" + string(pass(visit));
                if ~isKey(obj.PreviousVisits, key), return, end
                earlier = obj.PreviousVisits(key);
                if ~obj.ReplayVisit(earlier) || before(earlier) ~= obj.Certain(visit), return, end
                if checkState && obj.readsDiverged(obj.Previous.Visits(earlier).StateKeys, index), return, end
                last = visit;
            end
        end

        function result = readsDiverged(obj, keys, index)
            % readsDiverged Tell whether a target reads a state key marked diverged.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                keys (1, :) string
                index (1, 1) double
            end
            arguments (Output)
                result (1, 1) logical
            end
            keys(keys == "ordinal") = "ordinal:" + string(index);
            result = ~isempty(keys) && any(isKey(obj.Diverged, keys));
        end

        function replayed = replayCreations(obj, indices)
            % replayCreations Replay a run of creation targets of Previous at the edited statements INDICES.
            %   A record a target bound must bind again as reboundRecord
            %   requires; the run stops before a target whose record does
            %   not, and the rules classify that target. A statement
            %   that bound none must still have no record, as the binder
            %   requires when the rules run. REPLAYED counts the targets
            %   replayed.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                indices (1, :) double
            end
            arguments (Output)
                replayed (1, 1) double
            end
            positions = obj.PreviousCreations(indices);
            targets = obj.Previous.Creations(positions);
            replayed = numel(targets);
            % Only targets that bound a record, produced findings, or left a creation as source have anything to replay.
            active = find(string({targets.RecordId}) ~= "" | ...
                arrayfun(@(target) ~isempty(target.Templates) || any(target.Keys == "may-create"), targets));
            for k = active
                target = targets(k);
                index = indices(k);
                if target.RecordId ~= ""
                    [component, valid] = obj.reboundRecord(target, index);
                    if ~valid, replayed = k - 1; break, end
                    obj.bind(component);
                else
                    creation = obj.creationOf(obj.Statements(index).Text);
                    if ~isempty(creation), obj.assertUnbound(obj.Statements(index), creation.Name); end
                end
            end
            targets = targets(1:replayed);
            statements = num2cell(indices(1:replayed));
            [targets.Statement] = statements{:};
            obj.Creations = [obj.Creations targets];
            obj.Reused(1) = obj.Reused(1) + replayed;
        end

        function replayed = replayVisits(obj, visits, passes)
            % replayVisits Replay a run of visits of Previous, with their effects on the visit state.
            %   Each binder request a visit made is checked again; the run
            %   stops before a visit whose settings no longer bind as before,
            %   and the rules classify that visit. REPLAYED counts the
            %   visits replayed.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                visits (1, :) double
                passes (1, :) double
            end
            arguments (Output)
                replayed (1, 1) double
            end
            indices = obj.Order(visits);
            keys = string(indices) + ":" + string(passes);
            positions = obj.PreviousVisits(keys);
            targets = obj.Previous.Visits(positions);
            % The run ends before the first visit whose settings no longer bind as before.
            bound = obj.bindsQuickly(targets, indices, visits);
            replayed = numel(targets);
            if ~all(bound), replayed = find(~bound, 1) - 1; end
            targets = targets(1:replayed);
            indices = indices(1:replayed);
            if replayed == 0, return, end
            % Apply the run's effects on the visit state in the order the visits made them.
            created = string({targets.CreatedId});
            created = created(created ~= "");
            if ~isempty(created), obj.Created(created) = true; end
            written = find([targets.AxesWritten], 1, "last");
            if ~isempty(written), obj.CurrentAxes = targets(written).AxesAfter; end
            obj.Consumed = obj.Consumed + reshape(accumarray(reshape(indices, [], 1), ...
                reshape([targets.Consumed], [], 1), [numel(obj.Consumed) 1]), 1, []);
            statements = num2cell(indices);
            [targets.Statement] = statements{:};
            obj.Visits = [obj.Visits targets];
            obj.Reused(2) = obj.Reused(2) + replayed;
        end

        function bound = bindsQuickly(obj, targets, indices, visits)
            % bindsQuickly Check the binder requests of replayed visits against the settings the binder holds.
            %   BOUND tells, for each visit, whether each request binds as
            %   before. A binder that offers an index of its assignment
            %   settings is read once per classification; other requests
            %   are repeated through the binder.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                targets struct
                indices (1, :) double
                visits (1, :) double
            end
            arguments (Output)
                bound (1, :) logical
            end
            bound = true(1, numel(targets));
            counts = arrayfun(@(target) numel(target.Bindings), targets);
            if ~any(counts), return, end
            bindings = [targets.Bindings];
            owners = repelem(1:numel(targets), reshape(counts, 1, []));
            indexed = isfield(obj.Binder, "SettingIndex");
            assignment = string({bindings.Kind}) == "assignment" & indexed;
            if any(assignment)
                if ~obj.HasSettingIndex
                    obj.SettingIndex = obj.Binder.SettingIndex();
                    obj.HasSettingIndex = true;
                end
                selected = bindings(assignment);
                spans = [obj.Statements(indices(owners(assignment))).Span];
                paths = arrayfun(@(binding) binding.Assignment.Path, selected);
                keys = string({selected.RecordId}) + "|" + paths + "|" + string([spans.StartOffset]) + "|" + ...
                    string([spans.EndOffset]) + "|" + string([selected.Ordinal]);
                same = isKey(obj.SettingIndex, keys);
                same(same) = obj.SettingIndex(keys(same)) == string({selected(same).Key});
                failed = accumarray(reshape(owners(assignment), [], 1), reshape(~same, [], 1), [numel(targets) 1], @any);
                bound = bound & ~reshape(failed, 1, []);
            end
            for k = reshape(unique(owners(~assignment)), 1, [])
                bound(k) = bound(k) && obj.bindsAgain(targets(k).Bindings, indices(k), visits(k));
            end
        end

        function adoptPrevious(obj, previous, mapping)
            % adoptPrevious Index an earlier classification's targets by the edited statements they map to.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                previous (1, 1) struct
                mapping (1, :) double
            end
            obj.Previous = previous;
            obj.PreviousMapping = mapping;
            for position = 1:numel(previous.Creations)
                old = previous.Creations(position).Statement;
                if old <= numel(mapping) && mapping(old) > 0
                    obj.PreviousCreations(mapping(old)) = position;
                end
            end
            for position = 1:numel(previous.Visits)
                old = previous.Visits(position).Statement;
                if old <= numel(mapping) && mapping(old) > 0
                    obj.PreviousVisits(string(mapping(old)) + ":" + string(previous.Visits(position).Pass)) = position;
                end
            end
        end

        function applyAssignmentRules(obj, statement, index, visit, pass, assignment, component, created, ordinal)
            % applyAssignmentRules Apply the assignment rules to one visit and record the setting it writes.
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
            registry = obj.catalog().Registry;
            if isempty(component)
                obj.report("initialization", pass, "unknown-assignment-component", ...
                    "Property assignment has no supported component record.", assignment.ComponentName, true);
                return
            end

            % Preserve initialization writes that execute before supported creation.
            if ~created
                obj.report("initialization", pass, "assignment-before-creation", ...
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
            obj.note("ordinal", string(ordinal));
            setting = obj.bindAssignment(index, visit, component, assignment, certain, ordinal);
            if component.isReleaseUnavailable()
                obj.Binder.Record(component, setting, false);
                return
            end
            effectivePaths = string({effectiveProperties.Path});
            if setting.IsReleaseUnavailable && any(effectivePaths == assignment.Path)
                obj.report("initialization", pass, "source-release-value", ...
                    "This property's value is unavailable in the loaded MATLAB catalog and was retained as source.", component.Id, false);
            end
            if ~yamada.source.SourceClassifier.editableOnSurface(component, effectiveProperties, assignment.Path)
                obj.Binder.Record(component, setting, false);
                if ~setting.IsReleaseUnavailable && ~registry.isFigureTool(component.Factory)
                    obj.report("initialization", pass, "context-inapplicable-property", ...
                        "Property assignment is preserved read-only outside its direct-parent context.", component.Id, false);
                end
                return
            end
            % Preserve every occurrence; conditional writes remain uncertain projections.
            obj.Binder.Record(component, setting, true);
            if ~certain
                obj.report("initialization", pass, "conflicting-property-assignment", ...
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
                obj.report("initialization", pass, "source-expression", ...
                    "Property expression was retained as read-only source text.", component.Id, true);
            end
        end

        function report(obj, stage, site, rule, message, owner, preserved)
            % report Record one rule's warning in the template of the target being classified.
            %   assemble makes the finding at the target's statement, with
            %   the statement as its region when it is preserved. Rules run
            %   only inside a target, which logs its templates.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
                stage (1, 1) string
                site (1, 1) double
                rule (1, 1) string
                message (1, 1) string
                owner (1, 1) string
                preserved (1, 1) logical
            end
            assert(obj.Logging, "yamada:SourceClassifier:UnloggedRule", "A rule ran outside a classification target.");
            obj.Templates(end + 1) = struct("Stage", stage, "Site", site, "Rule", rule, ...
                "Message", message, "Owner", owner, "Preserved", preserved);
        end

        function offsets = unresolvedOffsets(obj)
            % unresolvedOffsets Return the starts of the calls the initialization order left unresolved.
            arguments (Input)
                obj (1, 1) yamada.source.SourceClassifier
            end
            arguments (Output)
                offsets (1, :) double
            end
            if ~isempty(obj.UnresolvedStarts) || obj.HasUnresolvedStarts
                offsets = obj.UnresolvedStarts;
                return
            end
            offsets = zeros(1, 0);
            for diagnostic = obj.PathDiagnostics
                if diagnostic.Code ~= "unresolved-initialization-call" || isempty(diagnostic.SourceSpan), continue, end
                offsets(end + 1) = diagnostic.SourceSpan.StartOffset;
            end
            obj.UnresolvedStarts = offsets; obj.HasUnresolvedStarts = true;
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
            if obj.Logging, obj.note("bound:" + name, obj.keyOf(component)); end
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
            if obj.Logging, obj.note("bound-id:" + id, obj.keyOf(component)); end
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
            settings = yamada.source.VisitSettings.factory(statement, definition, obj.Prefix);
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
            if obj.CatalogKey == ""
                obj.CatalogKey = yamada.source.SourceClassifier.catalogKey(catalog);
            end
            obj.note("catalog", obj.CatalogKey);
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
        function key = recordKey(component)
            % recordKey Describe the attributes of a bound record that the rules read.
            %   Arguments that cannot be written as JSON give a key that
            %   never matches another, so such a record is never reused.
            arguments (Input)
                component yamada.model.ComponentRecord {mustBeScalarOrEmpty}
            end
            arguments (Output)
                key (1, 1) string
            end
            if isempty(component), key = "none"; return, end
            try
                arguments = string(jsonencode(component.CreationArguments));
            catch
                arguments = "unwritable:" + string(java.util.UUID.randomUUID());
            end
            key = strjoin([component.Id, component.Name, component.Factory, component.ParentId, arguments, ...
                string(component.isReleaseUnavailable())], "|");
        end

        function availability = readAvailability(indexPath)
            % readAvailability Read an availability index, once per file and modification time.
            arguments (Input)
                indexPath (1, 1) string
            end
            arguments (Output)
                availability
            end
            persistent cache
            if isempty(cache), cache = dictionary(string([]), {}); end
            listing = dir(indexPath);
            key = indexPath + "|" + string(listing.datenum) + "|" + string(listing.bytes);
            if isKey(cache, key), availability = cache(key); availability = availability{1}; return, end
            availability = jsondecode(fileread(indexPath));
            if numEntries(cache) > 64, cache = dictionary(string([]), {}); end
            cache(key) = {availability};
        end

        function [keys, replayable] = stateKeys(keys)
            % stateKeys Return the state keys among recorded reads, and whether every read is of a kind a run can replay.
            %   A run replays a target whose other reads are facts of its
            %   statement or of the whole source, which the run compares
            %   by fingerprint.
            arguments (Input)
                keys (1, :) string
            end
            arguments (Output)
                keys (1, :) string
                replayable (1, 1) logical
            end
            kinds = keys;
            hasName = contains(keys, ":");
            kinds(hasName) = extractBefore(keys(hasName), ":");
            replayable = all(ismember(kinds, ["text", "visit", "may-create", "unresolved", "catalog", "methods", ...
                "declaration", "ordinal", "axes", "created", "bound", "bound-id"]));
            keys = keys(ismember(kinds, ["ordinal", "axes", "created", "bound", "bound-id"]));
        end

        function index = settingIndex(document)
            % settingIndex Return the settingKey of each assignment setting an edited document holds.
            %   The key joins the record, the path, the span, and the
            %   setting's place among the settings of that record, path, and
            %   span in Sequence order, so the ORDINAL-th visit reads the
            %   entry boundAssignment returns for it.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                index dictionary
            end
            index = dictionary(string([]), string([]));
            components = document.Components;
            groups = arrayfun(@(component) component.Settings, components, "UniformOutput", false);
            counts = cellfun(@numel, groups);
            settings = [groups{:}];
            if isempty(settings), return, end
            owners = repelem(string({components.Id}), counts);
            keep = string({settings.Method}) == "assignment" & ~arrayfun(@(item) isempty(item.SourceSpan), settings);
            settings = settings(keep);
            owners = owners(keep);
            if isempty(settings), return, end
            spans = [settings.SourceSpan];
            groupKeys = owners + "|" + string({settings.Path}) + "|" + string([spans.StartOffset]) + "|" + string([spans.EndOffset]);
            % Rank each setting within its group by Sequence.
            [~, order] = sortrows([reshape(findgroups(groupKeys), [], 1) reshape([settings.Sequence], [], 1)]);
            groupKeys = groupKeys(order); settings = settings(order);
            ranks = ones(1, numel(groupKeys));
            for k = 2:numel(groupKeys)
                if groupKeys(k) == groupKeys(k - 1), ranks(k) = ranks(k - 1) + 1; end
            end
            values = string({settings.ValueKind}) + "|" + string({settings.SourceExpression}) + "|" + string([settings.IsReleaseUnavailable]);
            index(groupKeys + "|" + string(ranks)) = values;
        end

        function keys = creationEffects(target)
            % creationEffects Return the state keys a creation target's binding writes.
            arguments (Input)
                target (1, 1) struct
            end
            arguments (Output)
                keys (1, :) string
            end
            keys = strings(1, 0);
            if target.RecordId ~= "", keys = ["bound:" + target.RecordName, "bound-id:" + target.RecordId]; end
        end

        function keys = visitEffects(target, index)
            % visitEffects Return the state keys a visit writes; INDEX is its edited statement, NaN for none.
            %   A statement that maps to no edited statement has no later
            %   visit whose count could read the difference.
            arguments (Input)
                target (1, 1) struct
                index (1, 1) double
            end
            arguments (Output)
                keys (1, :) string
            end
            keys = strings(1, 0);
            if target.CreatedId ~= "", keys(end + 1) = "created:" + target.CreatedId; end
            if target.AxesWritten, keys(end + 1) = "axes"; end
            if target.Consumed > 0
                if ~isnan(index), keys(end + 1) = "ordinal:" + string(index); end
            end
        end

        function key = settingKey(setting)
            % settingKey Describe the attributes of a bound setting that the rules read.
            arguments (Input)
                setting (1, 1) yamada.model.PropertySetting
            end
            arguments (Output)
                key (1, 1) string
            end
            key = setting.ValueKind + "|" + setting.SourceExpression + "|" + string(setting.IsReleaseUnavailable);
        end

        function key = catalogKey(catalog)
            % catalogKey Identify a source catalog: its registries and the availability read for the source.
            arguments (Input)
                catalog (1, 1) struct
            end
            arguments (Output)
                key (1, 1) string
            end
            memo = yamada.source.SourceRuleMemo.shared(catalog.Registry, catalog.SourceRegistry);
            key = strjoin([memo.Id, strjoin(string(catalog.UnavailableFactories), ","), ...
                strjoin(string(catalog.VariantIds), ",")], "|");
        end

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

        function [component, failure] = boundCreation(document, plan, positions)
            % boundCreation Find the record an edited document binds to an accepted creation statement.
            %   POSITIONS maps each record name of DOCUMENT to the position of
            %   the first record with that name (namePositions), the record
            %   DocumentModel.getComponentByName returns. Only that record can
            %   bind the creation; a later record with the same name is not
            %   searched.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                plan (1, 1) struct
                positions dictionary
            end
            arguments (Output)
                component yamada.model.ComponentRecord {mustBeScalarOrEmpty}
                failure (1, 1) string
            end
            failure = "";
            component = yamada.model.ComponentRecord.empty;
            name = string(plan.Name);
            if isKey(positions, name), component = document.Components(positions(name)); end
            if isempty(component) || ~isequal(component.SourceSpans.Creation, plan.Statement.Span)
                error("yamada:SourceClassifier:UnboundStatement", ...
                    "The edited document binds no record to the creation of %s.", plan.Name);
            end
        end

        function positions = namePositions(components)
            % namePositions Map each record name to the position of the first record with that name.
            %   Names compare exactly, case included, as
            %   DocumentModel.getComponentByName compares them.
            arguments (Input)
                components yamada.model.ComponentRecord
            end
            arguments (Output)
                positions dictionary
            end
            positions = dictionary(string([]), double([]));
            if isempty(components), return, end
            [names, first] = unique(string({components.Name}), "stable");
            positions = dictionary(names(:), first(:));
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
            % Compare spans only of the settings that the method and path already select.
            settings = component.Settings;
            matches = settings(string({settings.Method}) == "assignment" & string({settings.Path}) == assignment.Path);
            matches = matches(arrayfun(@(item) isequal(item.SourceSpan, statement.Span), matches));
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

        function finding = findingAt(statement, occurrence, template)
            % findingAt Make the finding a rule's TEMPLATE describes at STATEMENT, keyed with its OCCURRENCE.
            %   The statement is the diagnostic's span, and also the region
            %   of a preserved finding.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
                occurrence (1, 1) string
                template (1, 1) struct
            end
            arguments (Output)
                finding (1, 1) yamada.model.SourceFinding
            end
            diagnostic = yamada.model.Diagnostic(template.Rule, "warning", template.Message, template.Owner, statement.Span);
            region = yamada.model.UnknownSourceRegion.empty;
            if template.Preserved, region = yamada.model.UnknownSourceRegion(statement.Text, statement.Span, template.Rule); end
            finding = yamada.model.SourceFinding(occurrence, template.Stage, template.Site, template.Rule, diagnostic, region);
        end

        function findings = pathFindings(diagnostics, statements, occurrences, prefix)
            % pathFindings Report each diagnostic of the initialization order, keyed by the statement it starts.
            %   A diagnostic at no statement start is keyed by PREFIX and its
            %   offset, and one without a span by no statement.
            arguments (Input)
                diagnostics yamada.model.Diagnostic
                statements omal.SourceStatement
                occurrences (1, :) string
                prefix (1, 1) string
            end
            arguments (Output)
                findings (1, :) yamada.model.SourceFinding
            end
            findings = yamada.model.SourceFinding.empty(1, 0);
            if isempty(diagnostics), return, end
            spans = [statements.Span];
            starts = [spans.StartOffset];
            for diagnostic = reshape(diagnostics, 1, [])
                occurrence = "";
                if ~isempty(diagnostic.SourceSpan)
                    offset = diagnostic.SourceSpan.StartOffset;
                    index = find(starts == offset, 1);
                    if isempty(index), occurrence = prefix + ":" + string(offset); else, occurrence = occurrences(index); end
                end
                findings(end + 1) = yamada.model.SourceFinding(occurrence, "initialization-path", 0, diagnostic.Code, diagnostic); %#ok<AGROW>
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
