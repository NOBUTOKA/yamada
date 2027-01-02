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

            % Every finding comes from this one read; the file is not opened again.
            [bytes, readDiagnostic] = yamada.source.AppSourceParser.readBytes(filePath);
            if ~isempty(readDiagnostic)
                % Without the file's text, no finding about its contents is possible.
                diagnostics = readDiagnostic;
                document = yamada.source.AppSourceParser.refusedDocument(filePath, "", diagnostics);
                return
            end
            [document, diagnostics] = yamada.source.AppSourceParser.parseBytes(bytes, filePath);
        end

        function [document, diagnostics] = parseBytes(bytes, filePath)
            % parseBytes Parse the bytes a caller already read from a file, without opening that file.
            %   BYTES hold the whole file, including any byte order mark. FILEPATH
            %   names the document and the class name check; the file may have
            %   changed or disappeared since the bytes were read.
            arguments (Input)
                bytes (1, :) uint8
                filePath (1, 1) string
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                diagnostics yamada.model.Diagnostic
            end

            % Separate the byte order mark and validate UTF-8 without executing input source.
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
                diagnostics = yamada.source.AppSourceParser.diagnostic( ...
                    "invalid-utf8", "error", ...
                    "Input source is not valid UTF-8 and cannot be edited safely.", ...
                    "", omal.SourceSpan.empty);
                document = yamada.source.AppSourceParser.refusedDocument(filePath, source, diagnostics);
                return
            end

            % Refuse source that MATLAB rejects, keeping the text that was read.
            syntaxErrors = yamada.source.AppSourceParser.syntaxDiagnostics(fileBytes, filePath, source);
            if ~isempty(syntaxErrors)
                diagnostics = syntaxErrors;
                document = yamada.source.AppSourceParser.refusedDocument(filePath, source, diagnostics);
                return
            end

            % Parse decoded text and add the findings about the file afterwards.
            document = yamada.source.AppSourceParser.parseText( ...
                source, filePath, strings(1, 0), string(matlabRelease().Release));
            load = document.LoadDiagnostics;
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

            % Read which factories the source may use before constructing model records.
            catalog = yamada.source.SourceClassifier.catalogContext(statements, runningRelease);
            creationOffsets = catalog.CreationOffsets;
            [initializationOrder, initializationDiagnostics, initializationCertain, initializationLayout, initializationReturns, ...
                initializationContinues, initializationFrameCertain] = ...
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
            % Retain all recognized creations, including those that bind no component.
            spans = [statements.Span];
            analysis = yamada.source.SourceAnalysis.fromParsed(source, statements, initializationLayout, creationOffsets, ...
                struct("Order", initializationOrder, "Diagnostics", initializationDiagnostics, ...
                "Certain", initializationCertain, "Returns", initializationReturns, ...
                "Continues", initializationContinues, "FrameCertain", initializationFrameCertain));
            document.rememberSourceAnalysis(analysis);
            document.Metadata.InitializationContext = struct("Order", initializationOrder, ...
                "Certain", initializationCertain, "Returns", initializationReturns, "Layout", initializationLayout);
            % The shared rules classify every statement; this parse binds the records they accept.
            context = struct("Statements", statements, "Order", initializationOrder, ...
                "Certain", initializationCertain, "Layout", initializationLayout, ...
                "PathDiagnostics", initializationDiagnostics, ...
                "Occurrences", document.Metadata.SourceSnapshotId + ":" + string([spans.StartOffset]), ...
                "Prefix", document.Metadata.SourceSnapshotId, "Document", document, "Catalog", catalog, ...
                "Declarations", yamada.source.SourceClassifier.propertyDeclarations(statements, initializationLayout.PropertyBlocks));
            % Each component has its own number of settings, so each entry is one cell value.
            creationSettings = dictionary(string([]), {});
            definitions = dictionary(string([]), yamada.model.ComponentDefinition.empty);
            sequence = 0;
            binder = struct("Create", @createComponent, "Creation", @recordCreation, "Partial", @recordPartialWrite, ...
                "Assignment", @assignmentSetting, "Record", @recordSetting, "Effects", @recordEffects, ...
                "RecordsSettings", true);
            classifier = yamada.source.SourceClassifier(context, binder);
            classification = classifier.classify();
            classificationRecord = classifier.record();
            classificationRecord.Texts = string({statements.Text});
            document.Metadata.HasUnresolvedInitialization = classification.HasUnresolvedInitialization;
            document.Metadata.HasAxesSettingCalls = classification.HasAxesSettingCalls;
            document.Metadata.HasImplicitAxesCalls = classification.HasImplicitAxesCalls;
            % The classification of every statement is published at once, before validation reads it.
            document.publishSourceFindings(classification.Findings, classificationRecord);
            yamada.model.SourceEffectSummary.refresh(document);

            % Keep the Open-time range warning available to later model validation.
            if ~isempty(catalog.Availability) && strlength(runningRelease) > 0
                releaseDiagnostic = yamada.source.AppSourceParser.releaseDiagnostic( ...
                    statements, initializationOrder, catalog.SourceRegistry, catalog.Availability, runningRelease);
                if ~isempty(releaseDiagnostic), document.Metadata.SourceReleaseDiagnostic = releaseDiagnostic; end
            end
            % Every component exists now, and validation binds to the recorded targets.
            document.refreshReferenceTargets();
            % The release warning leads, then source findings, then this load's validation findings.
            validation = yamada.validation.ModelValidator.check(document, propertyNames);
            document.markSaved();
            document.finishParsedSource(validation, isempty(propertyNames));
            diagnostics = document.Diagnostics;

            function [component, failure] = createComponent(plan)
                % createComponent Create and attach the record of a creation statement the rules accept.
                %   A failure to attach returns no record and the reason.
                failure = "";
                component = yamada.model.ComponentRecord( ...
                    yamada.model.ComponentRecord.newId(), plan.Name, plan.Factory, ...
                    plan.DeclaredType, "parsed");
                component.CreationArguments = plan.CreationArguments;
                if plan.UnavailableRelease ~= ""
                    definition = plan.Definition;
                    component.IsEditable = false;
                    component.Metadata.UnavailableRelease = plan.UnavailableRelease;
                    component.Metadata.SourceDisplayName = definition.DisplayName;
                    component.Metadata.SourceVariantId = definition.Id;
                    component.Metadata.SourceCatalogRelease = string(plan.Catalog.Availability.surfaceRelease);
                    component.Metadata.SourceAllowedParents = definition.AllowedParentFactories;
                    callbacks = arrayfun(@(property) isfield(property.ValueSchema, "kind") && ...
                        string(property.ValueSchema.kind) == "callback", definition.Properties);
                    component.Metadata.SourceCallbackPaths = string({definition.Properties(callbacks).Path});
                end
                creationSettings{component.Id} = plan.Settings;
                definitions(component.Id) = plan.Definition;
                component.SourceSpans = struct( ...
                    "Declaration", plan.DeclarationSpan, "Creation", plan.Statement.Span);
                try
                    document.addComponent(component, plan.ParentId);
                catch exception
                    component = yamada.model.ComponentRecord.empty;
                    failure = string(exception.message);
                end
            end

            function recordCreation(component, ~, index, single)
                % recordCreation Record a creation visit and the factory arguments it sets.
                sequence = sequence + 1;
                component.Metadata.InitializationCreationSequence = sequence;
                component.Metadata.InitializationCreationCertain = single;
                placed = yamada.source.VisitSettings.creation(creationSettings{component.Id}, component.IsEditable, ...
                    yamada.source.VisitSettings.visit(index, initializationLayout, document.Metadata.SourceSnapshotId, sequence, single));
                for setting = placed, component.recordSetting(setting); end
                sequence = sequence + numel(placed);
            end

            function recordPartialWrite(component, path)
                % recordPartialWrite Remember a property that an indexed or dynamic write may change.
                %   Edits keep these statements and refuse the property, so the paths stay valid until the next parse.
                paths = path;
                if isfield(component.Metadata, "PartialWrites"), paths = [component.Metadata.PartialWrites path]; end
                component.Metadata.PartialWrites = unique(paths);
            end

            function setting = assignmentSetting(statement, index, ~, component, ~, certain, ~)
                % assignmentSetting Read the setting one assignment visit writes, at the next execution sequence.
                sequence = sequence + 1;
                setting = yamada.source.VisitSettings.assignment(statement, definitions(component.Id), ...
                    yamada.source.VisitSettings.visit(index, initializationLayout, document.Metadata.SourceSnapshotId, sequence, certain));
            end

            function recordSetting(component, setting, editable)
                % recordSetting Record an assignment's setting, read-only when the rules preserve it as source.
                if ~editable, setting = yamada.source.VisitSettings.readOnly(setting); end
                component.recordSetting(setting);
            end

            function recordEffects(statement, index, target, effects, implicit, inferred)
                % recordEffects Record the settings of a reviewed axes call on its explicit or inferred target.
                if implicit
                    % The statement belongs to the inferred axes, as an explicit call belongs to its target.
                    analysis.recordInferredOwner(index, inferred);
                end
                written = yamada.source.VisitSettings.effects(statement, effects, implicit, ...
                    yamada.source.VisitSettings.visit(index, initializationLayout, document.Metadata.SourceSnapshotId, sequence + 1, true));
                for setting = written, target.recordSetting(setting); end
                sequence = sequence + numel(written);
            end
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
                if yamada.source.SourceClassifier.declaresArgument(statement), continue, end
                creation = yamada.source.SourceClassifier.creationMatch(statement.Text);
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
                assignment = yamada.source.SourceClassifier.assignmentMatch(statement.Text);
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

        function document = refusedDocument(filePath, source, diagnostics)
            % refusedDocument Return an empty document that carries the reasons a file is not loaded.
            arguments (Input)
                filePath (1, 1) string
                source (1, 1) string
                diagnostics yamada.model.Diagnostic
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
            end
            document = yamada.model.DocumentModel("ParsedApp");
            document.FilePath = filePath;
            document.OriginalText = source;
            document.Encoding = "UTF-8";
            document.LineEnding = yamada.source.AppSourceParser.lineEnding(source);
            document.publishLoadFindings(diagnostics);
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
            % A file locked by another program can open and still refuse the read.
            [message, number] = ferror(fileId);
            if number ~= 0 && ~feof(fileId)
                bytes = uint8.empty;
                diagnostic = yamada.source.AppSourceParser.diagnostic( ...
                    "read-failed", "error", string(message), "", omal.SourceSpan.empty);
            end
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
