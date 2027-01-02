classdef RoundTripGenerator
    % RoundTripGenerator Apply conservative localized edits to parsed handle-based source.
    %   This generator preserves an opened document byte-for-byte until an editable
    %   value changes. It only rewrites owned direct assignments and only inserts
    %   or removes components when declarations and initialization spans are known.

    properties (Access = private)
        Registry yamada.model.ComponentRegistry
        PreparedInsertions struct = struct([])
        PropertyValidationNames string = strings(1, 0)
    end

    methods
        function obj = RoundTripGenerator()
            % RoundTripGenerator Create a source-preserving generator.

            registry = yamada.model.ComponentRegistry.current();
            obj.Registry = registry;
        end

        function [source, diagnostics, edits] = generate(obj, document)
            % generate Produce a localized source preview for one parsed document.
            %   The validation it runs publishes only validation findings; the
            %   findings of generation itself are returned to the caller and
            %   never published, so other findings of the document stay.
            arguments (Input)
                obj (1, 1) yamada.source.RoundTripGenerator
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                source string
                diagnostics yamada.model.Diagnostic
                edits struct
            end
            % Fast commands declare any whole-document work they reach.
            yamada.validation.FastPathScope.check("generate");

            edits = struct("Start", {}, "End", {}, "Text", {});
            % New documents keep the canonical generator as their source owner.
            evaluationScope = document.evaluationContext().readScope(); %#ok<NASGU>
            if strlength(document.CurrentText) == 0
                [source, diagnostics] = yamada.source.NewAppGenerator().generate(document);
                return
            end
            if isfield(document.Metadata, "SourceSnapshotText") && ...
                    document.Metadata.SourceSnapshotText ~= document.CurrentText
                source = "";
                diagnostics = yamada.model.Diagnostic("stale-source-snapshot", "error", ...
                    "The source baseline changed without reparsing its setting locations.");
                return
            end
            source = document.CurrentText;
            diagnostics = yamada.model.Diagnostic.empty;
            % Only the insertion planner may defer validation until its complete source is parsed.
            if isempty(obj.PreparedInsertions)
                diagnostics = document.generationDiagnostics(obj.PropertyValidationNames);
            end
            if yamada.validation.ModelValidator.hasErrors(diagnostics)
                return
            end

            % A validated batch may already have emitted every statement for these exact inputs.
            if isempty(obj.PreparedInsertions)
                context = document.evaluationContext();
                [emitted, found] = context.lookup("complete-insertion-source");
                if found && context.matches(document)
                    source = emitted.Text;
                    edits = emitted.Edits;
                    document.GeneratedText = source;
                    return
                end
            end

            % Build source edits first, then apply them from the end backwards.
            edits = struct("Start", {}, "End", {}, "Text", {});

            % Rewrite only parsed assignment statements whose literal value changed.
            for index = 1:numel(document.Components)
                component = document.Components(index);
                if component.isReleaseUnavailable(), continue, end
                if yamada.source.PropertyInsertionPlanner.needsPlan(document, component)
                    try
                        if isempty(obj.PreparedInsertions)
                            insertionEdits = yamada.source.PropertyInsertionPlanner.generationEdits(document, component);
                        else
                            match = find(string({obj.PreparedInsertions.ComponentId}) == component.Id);
                            if ~isscalar(match)
                                error("yamada:RoundTripGenerator:MissingPreparedInsertion", ...
                                    "Every pending owner needs one prepared insertion plan.");
                            end
                            insertionEdits = obj.PreparedInsertions(match).Edits;
                        end
                        edits = [edits insertionEdits]; %#ok<AGROW>
                    catch exception
                        diagnostics(end + 1) = obj.error("unsafe-property-insertion", component, string(exception.message)); %#ok<AGROW>
                        source = "";
                        return
                    end
                end
                for propertyIndex = 1:numel(component.Properties)
                    entry = component.Properties(propertyIndex);
                    if obj.Registry.isReadOnlyProperty(component.Factory, entry.Path, component.CreationArguments)
                        % Catalog editability never authorizes removing existing source.
                        continue
                    end
                    pending = document.CallbackEdits(string({document.CallbackEdits.ComponentId}) == component.Id & ...
                        string({document.CallbackEdits.Name}) == entry.Path);
                    if ~isempty(pending), continue, end
                    if isfield(entry.Metadata, "SubtreeReferenceId"), continue, end
                    if entry.ValueKind ~= "literal"
                        continue
                    end
                    if isfield(entry.Metadata, "SourceSettingId")
                        settings = component.getSettings(entry.Path);
                        originalSetting = settings(string({settings.Id}) == string(entry.Metadata.SourceSettingId));
                        if isempty(originalSetting)
                            diagnostics(end + 1) = obj.error("ambiguous-property-setting", component, ...
                                "Property value ownership is unknown."); %#ok<AGROW>
                            source = "";
                            return
                        end
                        if ~isequaln(originalSetting(end).LiteralValue, entry.LiteralValue)
                            span = entry.Metadata.ValueSpan;
                            text = omal.LiteralEncoder.encode(entry.LiteralValue);
                            existing = [];
                            if originalSetting(end).Method == "functionCall"
                                % A call's vector argument is shared by its element effects; compose them.
                                existing = find([edits.Start] == span.StartOffset & [edits.End] == span.EndOffset, 1);
                                whole = extractBetween(source, span.StartOffset, span.EndOffset);
                                if ~isempty(existing), whole = edits(existing).Text; end
                                [text, valid] = yamada.source.AxesSettingPlacement.callValueText( ...
                                    whole, component.Factory, entry.Path, entry.LiteralValue);
                                if ~valid
                                    diagnostics(end + 1) = obj.error("invalid-call-value", component, ...
                                        "The value of " + entry.Path + " does not fit its call argument."); %#ok<AGROW>
                                    source = "";
                                    return
                                end
                            end
                            if isempty(existing)
                                edits(end + 1) = obj.edit(span, text); %#ok<AGROW>
                            else
                                edits(existing).Text = text;
                            end
                        end
                        continue
                    end
                    if obj.isKnownSpan(entry.SourceSpan)
                        original = extractBetween(source, entry.SourceSpan.StartOffset, ...
                            entry.SourceSpan.EndOffset);
                        if ~obj.isUnchangedLiteral(string(original), entry.LiteralValue)
                            replacement = obj.assignmentText(component, entry, source, ...
                                entry.SourceSpan.StartOffset);
                            edits(end + 1) = obj.edit(entry.SourceSpan, replacement); %#ok<AGROW>
                        end
                    end
                end
            end

            % Insert and Paste emit and bind every component they add within their own edit,
            % so a component without source here is a broken document; never drop it silently.
            unbound = document.Components(~arrayfun(@yamada.model.SourceOwnership.hasSource, document.Components));
            if ~isempty(unbound)
                diagnostics(end + 1) = obj.error("unbound-component", unbound(1), ...
                    "The component has no source statements to update.");
            end
            [callbackEdits, callbackDiagnostics] = yamada.source.CallbackSourceEdits.build(document);
            diagnostics = [diagnostics(:)' callbackDiagnostics(:)'];
            edits = yamada.source.CallbackSourceEdits.combineInsertions([edits callbackEdits]);
            edits = yamada.source.SourceFormatting.cleanDeletions(source, edits);
            edits = yamada.source.SourceFormatting.separateComponents(source, edits, document.sourceAnalysis());
            if yamada.validation.ModelValidator.hasErrors(diagnostics) || ...
                    ~obj.nonOverlapping(edits)
                if ~obj.nonOverlapping(edits)
                    diagnostics(end + 1) = yamada.model.Diagnostic("overlapping-source-edits", ...
                        "error", "Source edits overlap and cannot be applied safely.");
                end
                return
            end
            source = obj.applyEdits(source, edits);
            document.GeneratedText = source;
        end
    end

    methods (Access = {?yamada.model.operation.ComponentEdit, ?yamada.model.operation.SubtreeEdit})
        function edits = componentInsertionEdits(obj, document, components, fragments)
            % componentInsertionEdits Emit only new component syntax using the existing generation policies.
            arguments (Input)
                obj (1, 1) yamada.source.RoundTripGenerator
                document (1, 1) yamada.model.DocumentModel
                components yamada.model.ComponentRecord
                fragments (1, :) string = strings(1, 0)
            end
            arguments (Output)
                edits struct
            end
            source = document.CurrentText;
            [edits, diagnostics] = obj.additionEdits(source, document, components, fragments);
            if yamada.validation.ModelValidator.hasErrors(diagnostics)
                error("yamada:DocumentModel:UnsafeSubtreeEdit", "%s", strjoin(string({diagnostics.Message}), newline));
            end
            % Property declarations own the CR preceding their newline; insert after that whole line.
            declaration = edits(1); ending = obj.lineEnding(document);
            declaration.End = obj.lineEnd(source, declaration.End); declaration.Start = declaration.End + 1;
            declaration.Text = extractAfter(declaration.Text, strlength(ending)) + ending;
            edits(1) = declaration;
            edits = yamada.source.SourceFormatting.separateComponents(source, edits, document.sourceAnalysis());
        end

        function [source, diagnostics] = generatePropertyCandidate(obj, document, name)
            % generatePropertyCandidate Bound property validation for an otherwise proven document checkpoint.
            arguments (Input)
                obj (1, 1) yamada.source.RoundTripGenerator
                document (1, 1) yamada.model.DocumentModel
                name (1, 1) string
            end
            arguments (Output)
                source string
                diagnostics yamada.model.Diagnostic
            end
            obj.PropertyValidationNames = name;
            [source, diagnostics] = obj.generate(document);
        end
    end

    methods (Access = {?yamada.source.PropertyInsertionPlanner})
        function [source, diagnostics, edits] = generatePreparedInsertions(obj, document, plans)
            % generatePreparedInsertions Emit internal tentative source for mandatory candidate validation.
            %   The value generator keeps these plans private to this call. The caller
            %   must bind the emitted edits and verify every pending request.
            arguments (Input)
                obj (1, 1) yamada.source.RoundTripGenerator
                document (1, 1) yamada.model.DocumentModel
                plans struct
            end
            arguments (Output)
                source string
                diagnostics yamada.model.Diagnostic
                edits struct
            end
            obj.PreparedInsertions = plans;
            [source, diagnostics, edits] = obj.generate(document);
        end
    end

    methods (Access = private)
        function [edits, diagnostic] = additionEdits(obj, source, document, components, fragments)
            % additionEdits Append the declarations and initialization of inserted or pasted components safely.
            arguments (Input)
                obj (1, 1) yamada.source.RoundTripGenerator
                source (1, 1) string
                document (1, 1) yamada.model.DocumentModel
                components yamada.model.ComponentRecord
                fragments (1, :) string = strings(1, 0)
            end
            arguments (Output)
                edits struct
                diagnostic yamada.model.Diagnostic
            end
            edits = struct("Start", {}, "End", {}, "Text", {});
            diagnostic = yamada.model.Diagnostic.empty;
            parsed = document.Components(arrayfun(@yamada.model.SourceOwnership.hasSource, document.Components));
            if isempty(parsed)
                diagnostic = yamada.model.Diagnostic("ambiguous-component-insertion", ...
                    "error", "No parsed component section is available for safe insertion.");
                return
            end
            declarations = [parsed.SourceSpans];
            declarationSpans = [declarations.Declaration];
            creationSpans = [declarations.Creation];
            if isempty(declarationSpans) || isempty(creationSpans) || ...
                    any(~arrayfun(@(span) obj.isKnownSpan(span), declarationSpans)) || ...
                    any(~arrayfun(@(span) obj.isKnownSpan(span), creationSpans))
                diagnostic = yamada.model.Diagnostic("ambiguous-component-insertion", ...
                    "error", "Parsed component source spans are incomplete.");
                return
            end
            declarationOffset = obj.declarationAnchor(source, document.sourceAnalysis(), declarationSpans);
            if isempty(declarationOffset)
                diagnostic = yamada.model.Diagnostic("ambiguous-component-insertion", "error", ...
                    "No properties block has a place for the new declaration. Put the block's end on its own line.");
                return
            end
            try
                creationOffset = yamada.model.AncestorGeometryPolicy.creationAnchor(document);
            catch exception
                diagnostic = yamada.model.Diagnostic("ambiguous-component-insertion", "error", string(exception.message));
                return
            end
            eol = obj.lineEnding(document);
            declarationsText = "";
            creationText = "";
            deferredSelection = "";
            for index = 1:numel(components)
                component = components(index);
                parent = document.getComponent(component.ParentId);
                if isempty(parent) || ~yamada.model.SourceOwnership.hasSource(parent) && ...
                        ~any(string({components(1:index - 1).Id}) == parent.Id)
                    diagnostic = obj.error("ambiguous-component-insertion", component, ...
                        "Generated component parent initialization is not anchored.");
                    return
                end
                declarationsText = declarationsText + eol + obj.indent(source, declarationOffset) + ...
                    component.Name + " " + component.DeclaredType;
                % Pasted components bring their own initialization fragments.
                if ~isempty(fragments), continue, end
                arguments = "app." + parent.Name;
                for argumentIndex = 1:numel(component.CreationArguments)
                    arguments = arguments + ", " + omal.LiteralEncoder.encode( ...
                        component.CreationArguments{argumentIndex});
                end
                creationText = creationText + eol + obj.indent(source, creationOffset) + ...
                    "app." + component.Name + " = " + component.Factory + "(" + arguments + ");";
                pending = document.CallbackEdits(string({document.CallbackEdits.ComponentId}) == component.Id);
                for callback = pending(:)'
                    if any(callback.Action == ["New", "Connect"])
                        creationText = creationText + eol + obj.indent(source, creationOffset) + yamada.source.CallbackSourceEdits.bindingText(component.Name, callback.Name, callback.HandlerName, callback.BindingExpression);
                    end
                end
                entries = yamada.model.PropertyApplicationPlanner.forComponent( ...
                    component, document);
                for propertyIndex = 1:numel(entries)
                    entry = entries(propertyIndex);
                    if obj.Registry.isReadOnlyProperty(component.Factory, entry.Path, component.CreationArguments)
                        continue
                    end
                    % Insert sets only literal placement values on the records it adds.
                    if isfield(entry.Metadata, "SubtreeReferenceId"), continue, end
                    assignment = eol + obj.indent(source, creationOffset) + ...
                        obj.assignmentText(component, entry, source, creationOffset);
                    if yamada.model.ButtonSelectionPolicy.deferValue(component, entry.Path)
                        deferredSelection = deferredSelection + assignment;
                    else
                        creationText = creationText + assignment;
                    end
                end
            end
            creationText = creationText + deferredSelection;
            if ~isempty(fragments)
                prefix = eol + obj.indent(source, creationOffset);
                creationText = prefix + strjoin(fragments, prefix);
            else
                try
                    references = yamada.model.SubtreeReferencePolicy.assignments(document, components);
                    for reference = references
                        creationText = creationText + eol + obj.indent(source, creationOffset) + reference;
                    end
                catch exception
                    diagnostic = yamada.model.Diagnostic("unsafe-component-reference", "error", string(exception.message));
                    return
                end
            end
            edits = [obj.insertion(declarationOffset, declarationsText), ...
                obj.insertion(creationOffset, creationText)];
        end

        function offset = declarationAnchor(obj, source, analysis, spans)
            % declarationAnchor Find the last declaration whose next line still belongs to its properties block.
            %   New declarations start on the line after an existing one. That line
            %   is outside the block when its end shares the line of the
            %   declaration, and inside a statement when one continues there. OFFSET
            %   is the end of the declaration, or empty without a safe place.
            arguments (Input)
                obj (1, 1) yamada.source.RoundTripGenerator
                source (1, 1) string
                analysis (1, 1) yamada.source.SourceAnalysis
                spans (1, :) omal.SourceSpan
            end
            arguments (Output)
                offset double
            end
            offset = [];
            [~, order] = sort([spans.EndOffset], "descend");
            for span = spans(order)
                index = analysis.statementIndices(span);
                place = obj.lineEnd(source, span.EndOffset);
                if ~isscalar(index) || isempty(place), continue, end
                for block = analysis.Layout.PropertyBlocks
                    if index <= block.Start || index >= block.End, continue, end
                    following = [analysis.Statements(index + 1:block.End).Span];
                    started = [following.StartOffset] <= place;
                    if ~started(end) && all([following(started).EndOffset] <= place)
                        offset = span.EndOffset;
                        return
                    end
                end
            end
        end

        function offset = lineEnd(~, source, offset)
            % lineEnd Locate the newline that ends the line of an offset, or return empty without one.
            arguments (Input)
                ~
                source (1, 1) string
                offset (1, 1) double
            end
            arguments (Output)
                offset double
            end
            next = strfind(extractAfter(source, offset), newline);
            if isempty(next), offset = []; else, offset = offset + next(1); end
        end

        function text = assignmentText(~, component, entry, ~, ~)
            % assignmentText Format one direct assignment using local source indentation.
            text = "app." + component.Name + "." + ...
                entry.Path + " = " + omal.LiteralEncoder.encode(entry.LiteralValue) + ";";
        end

        function result = isUnchangedLiteral(~, statementText, value)
            % isUnchangedLiteral Compare one parsed assignment literal to model data.
            result = false;
            tokens = regexp(char(statementText), ...
                '^app\.[A-Za-z]\w*\.[A-Za-z]\w*(?:\.[A-Za-z]\w*)*\s*=\s*(?<value>[\s\S]+)$', ...
                "names", "once");
            if isempty(tokens)
                return
            end
            valueText = string(strtrim(tokens.value));
            if endsWith(valueText, ";")
                valueText = extractBefore(valueText, strlength(valueText));
            end
            [originalValue, isLiteral] = omal.MatlabLiteralParser.parse( ...
                valueText);
            result = isLiteral && isequaln(originalValue, value);
        end

        function result = indent(~, source, offset)
            % indent Recover the whitespace preceding one source offset on its line.
            result = yamada.source.SourceFormatting.indent(source, offset);
        end

        function result = lineEnding(~, document)
            % lineEnding Convert the document convention into text for an insertion.
            if document.LineEnding == "CRLF"
                result = sprintf("\r\n");
            else
                result = newline;
            end
        end

        function result = applyEdits(~, source, edits)
            % applyEdits Apply independent inclusive-offset replacements right to left.
            [~, order] = sort([edits.Start], "descend");
            result = source;
            for index = order
                edit = edits(index);
                result = extractBefore(result, edit.Start) + edit.Text + ...
                    extractAfter(result, edit.End);
            end
        end

        function result = nonOverlapping(~, edits)
            % nonOverlapping Check source replacements do not claim the same offsets.
            result = true;
            for first = 1:numel(edits)
                for second = first + 1:numel(edits)
                    if edits(first).Start <= edits(second).End && ...
                            edits(second).Start <= edits(first).End
                        result = false;
                        return
                    end
                end
            end
        end

        function result = isKnownSpan(~, span)
            % isKnownSpan Return false for an empty optional source span.
            result = ~isempty(span);
        end

        function result = edit(~, span, text)
            % edit Create one inclusive source replacement record.
            result = struct("Start", span.StartOffset, "End", span.EndOffset, ...
                "Text", string(text));
        end

        function result = insertion(~, offset, text)
            % insertion Create an insertion immediately after one source offset.
            result = struct("Start", offset + 1, "End", offset, "Text", string(text));
        end

        function result = error(~, code, component, message)
            % error Create one component-scoped source-generation error.
            result = yamada.model.Diagnostic(code, "error", message, component.Id);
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
