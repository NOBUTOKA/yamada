classdef AxesSettingPlacement
    % AxesSettingPlacement Decide how axes settings are written to source.
    %   Applies one priority for every axes family setting:
    %   1. An existing owned value is replaced where it was written.
    %   2. A dependent setting of a group, such as Title.Color, follows the
    %      method of its main path, adding a call option where one exists.
    %   3. Otherwise a reviewed single-path call form is preferred over
    %      constructor arguments and assignments.
    %   The class also defines which recognized call effects own a token.
    %
    %   Example:
    %       form = yamada.source.AxesSettingPlacement.callForm( ...
    %           "uiaxes", "XLim", [0 1]);

    methods (Static)
        function call = recognizeCall(statement, blockedNames)
            % recognizeCall Read one statement as a catalogued axes call, independent of execution context.
            %   This is the syntax half of the parser's call recognition, shared by every
            %   reader of source. blockedNames lists class method names, which a call may
            %   invoke instead of a catalogued function. Target is empty for command
            %   syntax and for a call without an explicit axes argument; the caller
            %   resolves such an implicit target from its own execution context.
            arguments (Input)
                statement (1, 1) omal.SourceStatement
                blockedNames (1, :) string
            end
            arguments (Output)
                call (1, 1) struct
            end
            call = struct("Name", "", "Target", "", "Command", "", "Tokens", strings(1, 0), ...
                "ValueSpans", omal.SourceSpan.empty, "Forms", {{}}, "IsSelection", false, "IsBlocked", false);
            % Command syntax such as "axis tight" always targets the current axes implicitly.
            command = yamada.source.PropertySettingSyntax.axesCommand(statement);
            if any(blockedNames == command), command = ""; end
            call.Command = command;
            if strlength(command) == 0 && ~contains(statement.Text, "("), return, end
            if strlength(command) > 0
                [call.Name, call.Tokens, call.ValueSpans, call.Forms] = ...
                    yamada.source.PropertySettingSyntax.axesCommandCall(statement);
            else
                [call.Name, call.Target, call.Tokens, call.ValueSpans, call.Forms] = ...
                    yamada.source.PropertySettingSyntax.axesCall(statement);
            end
            call.IsBlocked = any(blockedNames == call.Name);
            call.IsSelection = call.Name == "axes" && ~call.IsBlocked && strlength(call.Target) > 0 && isempty(call.Tokens);
        end

        function name = restoredImplicitOwner(document, names, statement)
            % restoredImplicitOwner Return the record among NAMES that already holds the implicit call STATEMENT.
            %   History that restores a component also restores its records
            %   with the settings an implicit axes call gave them, at the
            %   spans of the source it restores. A record that holds
            %   implicitCall settings at exactly the span of STATEMENT is the
            %   target the call had; any other inserted statement has none.
            %   NAME is empty unless exactly one record of NAMES holds them.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                names (1, :) string
                statement (1, 1) omal.SourceStatement
            end
            arguments (Output)
                name (1, 1) string
            end
            name = "";
            owners = strings(1, 0);
            for candidate = names
                component = document.getComponentByName(candidate);
                if isempty(component) || isempty(component.Settings), continue, end
                settings = component.Settings;
                held = string({settings.Method}) == "functionCall" & string({settings.Syntax}) == "implicitCall" & ...
                    arrayfun(@(setting) isequal(setting.SourceSpan, statement.Span), settings);
                if any(held), owners(end + 1) = candidate; end %#ok<AGROW>
            end
            if isscalar(owners), name = owners; end
        end

        function effects = callEffects(call, factory, implicit)
            % callEffects Return the catalogued effects of a recognized call on an axes of one factory.
            %   Paths is empty when no reviewed form accepts the tokens. Explicit targets
            %   own their replaceable value tokens; implied effects and implicit targets own none.
            arguments (Input)
                call (1, 1) struct
                factory (1, 1) string
                implicit (1, 1) logical
            end
            arguments (Output)
                effects (1, 1) struct
            end
            effects = struct("Paths", strings(1, 0), "Values", {{}}, "OwnedSpans", {{}}, "Editable", false(1, 0));
            if isempty(call.Tokens) || call.IsBlocked, return, end
            [paths, values, argumentsUsed, owned, elements] = yamada.catalog.AxesSettingFunctionCatalog.match( ...
                call.Forms, factory, call.Tokens, implicit);
            if isempty(paths), return, end
            [ownedSpans, editable] = yamada.source.AxesSettingPlacement.ownership( ...
                factory, paths, owned, argumentsUsed, call.Tokens, call.ValueSpans, elements);
            effects = struct("Paths", paths, "Values", {values}, "OwnedSpans", {ownedSpans}, "Editable", editable & ~implicit);
        end

        function [text, valid] = callValueText(whole, factory, path, value)
            % callValueText Encode a call-owned value, rewriting only its slice of a shared vector argument.
            %   whole is the current text of the owned token, including earlier changes
            %   in the same edit. An element effect, such as XLim of axis(ax, [x1 x2 y1 y2]),
            %   replaces its own elements; valid is false when the value does not fit
            %   the slice or the vector no longer satisfies its argument kind.
            arguments (Input)
                whole (1, 1) string
                factory (1, 1) string
                path (1, 1) string
                value
            end
            arguments (Output)
                text (1, 1) string
                valid (1, 1) logical
            end
            text = omal.LiteralEncoder.encode(value); valid = true;
            [current, safe] = omal.MatlabLiteralParser.parse(whole);
            if ~safe, return, end
            slice = yamada.catalog.AxesSettingFunctionCatalog.elementSlice(factory, path, current);
            if isempty(slice), return, end
            % The slice must keep its size, and the composed vector must remain a valid argument.
            valid = numel(value) == numel(slice);
            if ~valid, return, end
            current(slice) = value;
            valid = ~isempty(yamada.catalog.AxesSettingFunctionCatalog.elementSlice(factory, path, current));
            if valid, text = omal.LiteralEncoder.encode(current); end
        end

        function [valueSpans, editable] = ownership(factory, paths, owned, argumentsUsed, tokens, spans, elements)
            % ownership Return each call effect's value token and whether it is replaceable in place.
            %   An implied literal effect owns no token, nor does an effect sharing its token
            %   with other paths. An owned effect is replaceable only when its single-line
            %   token belongs to it alone, or to effects owning disjoint element slices of it,
            %   and no specialized Inspector editor owns the path.
            arguments (Input)
                factory (1, 1) string
                paths (1, :) string
                owned (1, :) logical
                argumentsUsed (1, :) double
                tokens (1, :) string
                spans omal.SourceSpan
                elements cell = {}
            end
            arguments (Output)
                valueSpans cell
                editable (1, :) logical
            end

            count = numel(paths);
            valueSpans = cell(1, count);
            editable = false(1, count);
            specialized = [yamada.model.AxesInspectorProperties.paths(factory), ...
                "RequestedLatitudeLimits", "RequestedLongitudeLimits", "AxisStyle"];
            for effect = 1:count
                if ~owned(effect), valueSpans{effect} = omal.SourceSpan.empty; continue, end
                argument = argumentsUsed(effect);
                valueSpans{effect} = spans(argument);
                sharing = find(owned & argumentsUsed == argument);
                shared = numel(sharing) > 1;
                % Element effects share a vector token only when their slices are disjoint.
                if shared && numel(elements) == count
                    slices = elements(sharing);
                    taken = [slices{:}];
                    shared = any(cellfun(@isempty, slices)) || numel(unique(taken)) ~= numel(taken);
                end
                multiline = contains(tokens(argument), [string(newline), string(char(13))]);
                isSpecialized = any(specialized == paths(effect));
                % A token that sets several paths, such as "tight" of axis, cannot change for one
                % of them; like an implied effect, it owns no span and is superseded after the call.
                if shared && ~isSpecialized
                    valueSpans{effect} = omal.SourceSpan.empty;
                end
                editable(effect) = ~shared && ~multiline && ~isSpecialized;
            end
        end

        function form = callForm(factory, path, value, requested)
            % callForm Return the reviewed call form preferred for a new setting, or an empty struct.
            %   requested lists the other values of the same edit, which a companion form
            %   must imply exactly.
            arguments (Input)
                factory (1, 1) string
                path (1, 1) string
                value
                requested struct = struct("Path", {}, "Value", {})
            end
            arguments (Output)
                form struct
            end

            registry = yamada.model.ComponentRegistry.current();
            form = struct([]);
            if ~any(factory == ["axes", "uiaxes", "polaraxes", "geoaxes"]) || strlength(registry.CatalogRoot) == 0, return, end
            form = yamada.catalog.AxesSettingFunctionCatalog.insertionForm(factory, path, value, requested);
        end

        function [prefix, suffix] = callText(form, receiver)
            % callText Return the text around the encoded argument of an inserted call.
            arguments (Input)
                form (1, 1) struct
                receiver (1, 1) string
            end
            arguments (Output)
                prefix (1, 1) string
                suffix (1, 1) string
            end
            prefix = string(form.name) + "(" + receiver + ", ";
            suffix = ")";
        end

        function settings = callSettings(factory, form, value, path, sourceSpan, valueSpan, snapshot)
            % callSettings Build the owned and implied occurrences of one inserted call.
            arguments (Input)
                factory (1, 1) string
                form (1, 1) struct
                value
                path (1, 1) string
                sourceSpan (1, 1) omal.SourceSpan
                valueSpan (1, 1) omal.SourceSpan
                snapshot (1, 1) string
            end
            arguments (Output)
                settings yamada.model.PropertySetting
            end

            [paths, values, owned] = yamada.catalog.AxesSettingFunctionCatalog.effects(form, value);
            [~, editable] = yamada.source.AxesSettingPlacement.ownership(factory, paths, owned, ...
                ones(size(paths)), "", valueSpan);
            settings = yamada.model.PropertySetting.empty;
            for effect = 1:numel(paths)
                location = struct("Method", "functionCall", "Syntax", "call", "SourceSpan", sourceSpan, ...
                    "SourceSnapshotId", snapshot, "IsEditable", false);
                if owned(effect)
                    location.ValueSpan = valueSpan;
                    location.IsEditable = editable(effect) && paths(effect) == path;
                end
                settings(end + 1) = yamada.model.PropertySetting(paths(effect), values{effect}, location); %#ok<AGROW>
            end
        end

        function [edit, settings, callEnd] = optionMerge(document, component, path, value, form)
            % optionMerge Add one option to an existing call of the main path's function.
            %   The last certain call that declares the option exactly is preferred; earlier
            %   calls of the same function follow. An empty edit means no call can hold it.
            %   callEnd is the end of the extended call statement before the edit.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
                component (1, 1) yamada.model.ComponentRecord
                path (1, 1) string
                value
                form (1, 1) struct
            end
            arguments (Output)
                edit struct
                settings yamada.model.PropertySetting
                callEnd (1, 1) double
            end

            edit = struct("Start", {}, "End", {}, "Text", {});
            settings = yamada.model.PropertySetting.empty;
            callEnd = 0;
            calls = component.Settings(string({component.Settings.Method}) == "functionCall" & [component.Settings.IsCertain]);
            if isempty(calls), return, end
            analysis = document.sourceAnalysis();
            source = document.CurrentText;
            % Visit each owned call statement once, from the latest to the earliest.
            starts = arrayfun(@(item) item.SourceSpan.StartOffset, calls);
            [~, first] = unique(starts, "last");
            calls = calls(sort(first, "descend"));
            for call = calls
                index = analysis.statementIndices(call.SourceSpan);
                if ~isscalar(index), continue, end
                statement = analysis.Statements(index);
                [name, target, tokens, spans, forms] = yamada.source.PropertySettingSyntax.axesCall(statement);
                if name ~= string(form.name) || target ~= document.getComponent(component.Id).Name || isempty(spans)
                    continue
                end
                matched = yamada.source.AxesSettingPlacement.matchedForm(forms, component.Factory, tokens);
                if isempty(matched), continue, end
                option = yamada.catalog.AxesSettingFunctionCatalog.optionName(matched, path);
                if strlength(option) == 0, continue, end
                same = component.Settings(arrayfun(@(item) isequal(item.SourceSpan, call.SourceSpan), component.Settings));
                if any(string({same.Path}) == path), continue, end

                % Follow the call's existing option syntax and keep its trailing trivia.
                encoded = omal.LiteralEncoder.encode(value);
                if any(~cellfun(@isempty, regexp(cellstr(tokens), '^[A-Za-z]\w*\s*=', 'once')))
                    pair = option + "=" + encoded;
                    valueOffset = strlength(option + "=");
                else
                    pair = omal.LiteralEncoder.encode(option) + ", " + encoded;
                    valueOffset = strlength(omal.LiteralEncoder.encode(option) + ", ");
                end
                offset = spans(end).EndOffset;
                inserted = ", " + pair;
                edit = struct("Start", offset + 1, "End", offset, "Text", inserted);
                batch = yamada.source.SourcePatchBatch(source, edit);
                [span, valid] = batch.mapSpan(call.SourceSpan);
                assert(valid, "yamada:AxesSettingPlacement:Ownership", "The call range cannot hold a new option.");
                valueFirst = offset + strlength(", ") + valueOffset + 1;
                location = struct("Method", "functionCall", "Syntax", "call", "SourceSpan", span, ...
                    "ValueSpan", omal.SourceSpan(valueFirst, valueFirst + strlength(encoded) - 1), ...
                    "SourceSnapshotId", call.SourceSnapshotId, "IsEditable", false);
                setting = yamada.model.PropertySetting(path, value, location);
                [scope, valid] = batch.mapSpan(call.ScopeSpan);
                assert(valid);
                settings = setting.withScope(call.OwnerMethod, scope);
                callEnd = call.SourceSpan.EndOffset;
                return
            end
        end

        function form = matchedForm(forms, factory, tokens)
            % matchedForm Return the unique catalog form that recognized a call's tokens.
            arguments (Input)
                forms cell
                factory (1, 1) string
                tokens (1, :) string
            end
            arguments (Output)
                form struct
            end

            form = struct([]);
            for item = forms
                candidate = item{1};
                if isempty(yamada.catalog.AxesSettingFunctionCatalog.match({candidate}, factory, tokens, false)), continue, end
                if ~isempty(form), form = struct([]); return, end
                form = candidate;
            end
        end

        function result = isImplied(entry)
            % isImplied Identify a call value that a new setting supersedes instead of a rewrite.
            %   The value is implied by a recognized call without a token of its own, or
            %   set by a call whose axes target is only inferred, as in axis equal.
            arguments (Input)
                entry yamada.model.PropertyEntry
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = isscalar(entry) && isfield(entry.Metadata, "SettingMethod") && ...
                entry.Metadata.SettingMethod == "functionCall" && isfield(entry.Metadata, "ValueSpan") && ...
                (isempty(entry.Metadata.ValueSpan) || ...
                (isfield(entry.Metadata, "SettingSyntax") && entry.Metadata.SettingSyntax == "implicitCall"));
        end

        function result = isImpliedSetting(setting)
            % isImpliedSetting Apply the isImplied rule to one source occurrence.
            %   Its call keeps setting the recorded value while a later setting supersedes it,
            %   so a requested change never rewrites the occurrence's value.
            arguments (Input)
                setting (1, 1) yamada.model.PropertySetting
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = setting.Method == "functionCall" && (isempty(setting.ValueSpan) || setting.Syntax == "implicitCall");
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
