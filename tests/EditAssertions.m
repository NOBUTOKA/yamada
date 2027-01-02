classdef EditAssertions
    % EditAssertions Compare edit outcomes with an independent reparse and with captured values.
    %   Tests capture observable document values before an edit, then check that a
    %   rejected edit changed none of them, that an accepted edit agrees with an
    %   independent parse of its source, and that Undo and Redo reproduce both states.
    %   Diagnostics and unsupported regions are compared in published order with their
    %   offsets and duplicates, so a lost, stale, reordered, or moved result is detected.
    %   Diagnostics that only opening a file produces, the BOM notice and the Open-time
    %   release estimate, are left out of the reparse comparison. An edit, Undo, and Redo
    %   must keep them as captured at Open; pass that capture to verifySource to check it.
    %   Captures hold values only, never live handles, so later edits cannot alter them.
    %
    %   before = EditAssertions.capture(document);
    %   document.setProperty(id, changes);
    %   EditAssertions.verifySource(testCase, document, before);
    %   EditAssertions.verifyReplay(testCase, document, before, EditAssertions.capture(document));
    methods (Static)
        function state = capture(document)
            % capture Record observable source, model, history, and identity values of a document.
            arguments (Input)
                document (1, 1) yamada.model.DocumentModel
            end
            arguments (Output)
                state (1, 1) struct
            end
            % A new document has no source until it is initialized, so it has nothing to compare.
            if strlength(document.CurrentText) == 0
                error("EditAssertions:NoSource", "Call initializeSource before capturing a new document.");
            end
            % Read the published analysis before resolving states or callbacks below.
            diagnostics = document.Diagnostics;
            regions = editAssertionRegions(document);
            % Semantic values are keyed by tree position so generated IDs need no mapping.
            [model, states, components] = editAssertionModel(document);
            [evidence, keys] = editAssertionLoadEvidence(document, diagnostics, components);
            settingIds = cell(1, numel(components));
            for index = 1:numel(components)
                settingIds{index} = [components(index).Settings.Id];
            end
            % History contents are checked by replaying them, so only their shape is kept.
            state = struct("Text", document.CurrentText, "Model", model, "States", states, ...
                "Diagnostics", keys, "LoadEvidence", evidence, "UnknownRegions", regions, ...
                "HistoryLength", numel(document.History), "HistoryIndex", document.HistoryIndex, ...
                "CanUndo", document.canUndo(), "CanRedo", document.canRedo(), ...
                "IsDirty", document.IsDirty, "ComponentIds", {string({components.Id})}, ...
                "SettingIds", {settingIds});
        end

        function verifySource(testCase, document, opened)
            % verifySource Require the live model to equal an independent parse of its current source.
            %   With opened, a capture taken when the file was opened, the diagnostics of
            %   opening the file must also equal the ones captured then.
            arguments (Input)
                testCase (1, 1) matlab.unittest.TestCase
                document (1, 1) yamada.model.DocumentModel
                opened struct = struct([])
            end
            % Read the published analysis first, since resolving states or callbacks below
            % must not be able to change what the edit itself published.
            liveDiagnostics = document.Diagnostics;
            liveRegions = editAssertionRegions(document);

            % The reparse uses the same running catalog and never executes the app.
            reparsed = yamada.source.AppSourceParser.parseText(document.CurrentText);
            [liveModel, liveStates, liveComponents] = editAssertionModel(document);
            [parsedModel, parsedStates, parsedComponents] = editAssertionModel(reparsed);
            testCase.verifyEqual(liveModel, parsedModel, "Live model differs from the reparsed source.");
            testCase.verifyEqual(liveStates, parsedStates, "Live effective states differ from the reparsed source.");

            % Diagnostics and regions keep their order, multiplicity, and offsets, so a
            % missing, stale, reordered, or moved result differs from the reparse. A text
            % parse cannot reproduce what only opening the file reports, so that is left out.
            [liveEvidence, liveKeys] = editAssertionLoadEvidence(document, liveDiagnostics, liveComponents);
            [~, parsedKeys] = editAssertionLoadEvidence(reparsed, reparsed.Diagnostics, parsedComponents);
            testCase.verifyEqual(liveKeys, parsedKeys, "Live diagnostics differ from the reparsed source.");
            if ~isempty(opened)
                testCase.verifyEqual(liveEvidence, opened.LoadEvidence, ...
                    "Live diagnostics of opening the file differ from those at Open.");
            end
            testCase.verifyEqual(liveRegions, editAssertionRegions(reparsed), ...
                "Live unsupported regions differ from the reparsed source.");
            % Positions may legitimately move, so compare the text they select instead.
            if numel(liveComponents) ~= numel(parsedComponents), return, end
            for index = 1:numel(liveComponents)
                live = liveComponents(index).Settings;
                parsed = parsedComponents(index).Settings;
                if numel(live) ~= numel(parsed), continue, end
                for slot = 1:numel(live)
                    label = liveModel(index).Key + "." + live(slot).Path;
                    testCase.verifyEqual(editAssertionSpanText(document.CurrentText, live(slot).SourceSpan), ...
                        editAssertionSpanText(reparsed.CurrentText, parsed(slot).SourceSpan), ...
                        "Setting source span selects other text: " + label);
                    testCase.verifyEqual(editAssertionSpanText(document.CurrentText, live(slot).ValueSpan), ...
                        editAssertionSpanText(reparsed.CurrentText, parsed(slot).ValueSpan), ...
                        "Setting value span selects other text: " + label);
                end
            end
        end

        function verifyUnchanged(testCase, document, before)
            % verifyUnchanged Require every captured value of a document to be unchanged.
            arguments (Input)
                testCase (1, 1) matlab.unittest.TestCase
                document (1, 1) yamada.model.DocumentModel
                before (1, 1) struct
            end
            testCase.verifyEqual(EditAssertions.capture(document), before, ...
                "The document changed although the edit was rejected.");
        end

        function verifyReplay(testCase, document, before, after)
            % verifyReplay Undo and Redo once and require the captured source and meaning of each side.
            %   A step that raises or leaves the history position in place fails on its own.
            %   Dirty and the absolute history position follow their own Undo and Redo rules,
            %   so the calling test checks them; this method compares source and meaning only.
            arguments (Input)
                testCase (1, 1) matlab.unittest.TestCase
                document (1, 1) yamada.model.DocumentModel
                before (1, 1) struct
                after (1, 1) struct
            end
            % The edit itself keeps what opening the file reported.
            testCase.verifyEqual(after.LoadEvidence, before.LoadEvidence, ...
                "The edit changed the diagnostics of opening the file.");
            % Undo returns to the state before the edit.
            if ~editAssertionStep(testCase, document, "Undo"), return, end
            editAssertionVerifyMeaning(testCase, EditAssertions.capture(document), before, "Undo");
            EditAssertions.verifySource(testCase, document);
            % Redo returns to the state after the edit.
            if ~editAssertionStep(testCase, document, "Redo"), return, end
            editAssertionVerifyMeaning(testCase, EditAssertions.capture(document), after, "Redo");
            EditAssertions.verifySource(testCase, document);
        end
    end
end

function editAssertionVerifyMeaning(testCase, actual, expected, step)
% editAssertionVerifyMeaning Compare source, model, and effective states of two captures.
arguments (Input)
    testCase (1, 1) matlab.unittest.TestCase
    actual (1, 1) struct
    expected (1, 1) struct
    step (1, 1) string
end
testCase.verifyEqual(actual.Text, expected.Text, step + " did not restore the source.");
testCase.verifyEqual(actual.Model, expected.Model, step + " did not restore the model.");
testCase.verifyEqual(actual.States, expected.States, step + " did not restore the effective states.");
testCase.verifyEqual(actual.LoadEvidence, expected.LoadEvidence, ...
    step + " did not keep the diagnostics of opening the file.");
% History replays one document, so each component and setting keeps the identity it had.
testCase.verifyEqual(actual.ComponentIds, expected.ComponentIds, step + " did not restore the component identities.");
testCase.verifyEqual(actual.SettingIds, expected.SettingIds, step + " did not restore the setting identities.");
end

function completed = editAssertionStep(testCase, document, step)
% editAssertionStep Replay one history step and report whether it raised or left history in place.
%   A step that raises and a step that returns without moving through history are
%   different failures, and the later comparisons would only obscure either one.
arguments (Input)
    testCase (1, 1) matlab.unittest.TestCase
    document (1, 1) yamada.model.DocumentModel
    step (1, 1) string
end
arguments (Output)
    completed (1, 1) logical
end
index = document.HistoryIndex;
expected = index - 1;
if step == "Redo", expected = index + 1; end

% Report an exception from the replay itself as the failure of this step.
try
    if step == "Undo", document.undo(); else, document.redo(); end
catch exception
    testCase.verifyFail(step + " raised " + exception.identifier + ": " + exception.message);
    completed = false;
    return
end
completed = document.HistoryIndex == expected;
testCase.verifyTrue(completed, step + " returned without moving through history.");
end

function [model, states, components] = editAssertionModel(document)
% editAssertionModel Project components in tree order with position keys, settings, and states.
arguments (Input)
    document (1, 1) yamada.model.DocumentModel
end
arguments (Output)
    model (1, :) struct
    states (1, :) struct
    components (1, :) yamada.model.ComponentRecord
end
% Traverse from the root so both documents list components in the same order.
[visited, keys, parents] = editAssertionTree(document.RootComponentId, ...
    @(id) document.getComponent(id), numel(document.Components));
components = yamada.model.ComponentRecord.empty(1, 0);
for index = 1:numel(visited)
    components(end + 1) = visited{index}; %#ok<AGROW>
end

% Settings keep their occurrence order and every meaning-bearing field.
model = struct("Key", {}, "Name", {}, "Factory", {}, "Parent", {}, "Settings", {}, "Callbacks", {});
states = struct("Key", {}, "Values", {});
for index = 1:numel(components)
    component = components(index);
    settings = struct("Path", {}, "ValueKind", {}, "LiteralValue", {}, "SourceExpression", {}, ...
        "Method", {}, "Syntax", {}, "IsCertain", {}, "IsEditable", {}, "IsReleaseUnavailable", {}, ...
        "Sequence", {}, "Span", {});
    % The execution sequence and source range tell repeated settings of one path apart.
    for setting = component.Settings
        settings(end + 1) = struct("Path", setting.Path, "ValueKind", setting.ValueKind, ...
            "LiteralValue", {setting.LiteralValue}, "SourceExpression", setting.SourceExpression, ...
            "Method", setting.Method, "Syntax", setting.Syntax, "IsCertain", setting.IsCertain, ...
            "IsEditable", setting.IsEditable, "IsReleaseUnavailable", setting.IsReleaseUnavailable, ...
            "Sequence", setting.Sequence, "Span", editAssertionSpanRange(setting.SourceSpan)); %#ok<AGROW>
    end
    % Callback bindings and handler methods are read from source like every other setting.
    callbacks = struct("Name", {}, "State", {}, "Reason", {}, "HandlerName", {});
    for callback = reshape(yamada.source.CallbackSourceAnalyzer.analyze(document, component.Id), 1, [])
        callbacks(end + 1) = struct("Name", callback.Name, "State", callback.State, ...
            "Reason", callback.Reason, "HandlerName", callback.HandlerName); %#ok<AGROW>
    end
    model(end + 1) = struct("Key", keys(index), "Name", component.Name, "Factory", component.Factory, ...
        "Parent", parents(index), "Settings", settings, "Callbacks", callbacks); %#ok<AGROW>
    states(end + 1) = struct("Key", keys(index), ...
        "Values", editAssertionStateValues(document.getEffectivePropertyStates(component.Id))); %#ok<AGROW>
end
end

function [components, keys, parents] = editAssertionTree(rootId, lookup, total)
% editAssertionTree List components depth-first and fail on any break in the component tree.
%   A comparison of a broken tree would hide the break, so a child ID that names no
%   component, a component reached twice, a cycle, a ParentId that disagrees with its
%   parent's Children, or a component unreachable from the root raises an error.
arguments (Input)
    rootId (1, 1) string
    lookup (1, 1) function_handle
    total (1, 1) double
end
arguments (Output)
    components (1, :) cell
    keys (1, :) string
    parents (1, :) string
end
components = cell(1, 0);
keys = strings(1, 0);
parents = strings(1, 0);
ids = strings(1, 0);
pending = {rootId, "", "", ""};
while ~isempty(pending)
    id = pending{1, 1}; parentKey = pending{1, 2}; ordinal = pending{1, 3}; parentId = pending{1, 4};
    pending(1, :) = [];
    % Each listed child must name one component that lists the parent back.
    component = lookup(id);
    if isempty(component)
        error("EditAssertions:BrokenTree", "Child ID %s of %s names no component.", id, parentKey);
    end
    if any(ids == id)
        error("EditAssertions:BrokenTree", "Component %s is reached more than once.", id);
    end
    if component.ParentId ~= parentId
        error("EditAssertions:BrokenTree", "Component %s has ParentId %s but is listed under %s.", ...
            id, component.ParentId, parentId);
    end
    % A duplicate name keeps its own key through its position among the siblings.
    key = component.Name + ordinal;
    if strlength(parentKey) > 0, key = parentKey + "/" + key; end
    components{end + 1} = component; %#ok<AGROW>
    ids(end + 1) = id; %#ok<AGROW>
    keys(end + 1) = key; %#ok<AGROW>
    parents(end + 1) = parentKey; %#ok<AGROW>
    children = cell(numel(component.Children), 4);
    for index = 1:numel(component.Children)
        children(index, :) = {component.Children(index), key, "[" + index + "]", id};
    end
    pending = [children; pending]; %#ok<AGROW>
end
% Every stored component must hang from the root.
if numel(ids) ~= total
    error("EditAssertions:BrokenTree", "%d of %d components are reachable from the root.", numel(ids), total);
end
end

function values = editAssertionStateValues(states)
% editAssertionStateValues Project effective states without occurrence identities.
arguments (Input)
    states
end
arguments (Output)
    values (1, :) struct
end
values = struct("Path", {}, "ValuePolicy", {}, "EffectStatus", {}, "ExplicitKind", {}, ...
    "IsReleaseUnavailable", {}, "ExplicitValue", {}, "SourceExpression", {}, ...
    "EffectiveValue", {}, "IsKnown", {}, "IsEditable", {}, "ReasonCode", {});
for entry = reshape(states, 1, [])
    state = entry.Resolution;
    values(end + 1) = struct("Path", state.Path, "ValuePolicy", state.ValuePolicy, ...
        "EffectStatus", state.EffectStatus, "ExplicitKind", state.ExplicitKind, ...
        "IsReleaseUnavailable", state.IsReleaseUnavailable, "ExplicitValue", {state.ExplicitValue}, ...
        "SourceExpression", state.SourceExpression, "EffectiveValue", {state.EffectiveValue}, ...
        "IsKnown", state.IsKnown, "IsEditable", state.IsEditable, "ReasonCode", state.ReasonCode); %#ok<AGROW>
end
end

function keys = editAssertionDiagnostics(diagnostics, components)
% editAssertionDiagnostics Describe diagnostics in published order by kind, severity, owner, offsets, and message.
%   An owner that names a component is keyed by its tree position, so generated IDs
%   need no mapping; an owner that names no component, such as an unresolved name,
%   is kept as written. Order and duplicates are kept because both are observable.
arguments (Input)
    diagnostics yamada.model.Diagnostic
    components (1, :) yamada.model.ComponentRecord
end
arguments (Output)
    keys (1, :) string
end
ids = string({components.Id});
names = string({components.Name});
keys = strings(1, 0);
for diagnostic = reshape(diagnostics, 1, [])
    owner = find(ids == diagnostic.ComponentId, 1);
    label = "?" + diagnostic.ComponentId;
    if diagnostic.ComponentId == "", label = ""; end
    if ~isempty(owner), label = owner + ":" + names(owner); end
    keys(end + 1) = strjoin([diagnostic.Code, diagnostic.Severity, label, ...
        editAssertionSpanRange(diagnostic.SourceSpan), diagnostic.Message], "|"); %#ok<AGROW>
end
end

function [evidence, others] = editAssertionLoadEvidence(document, diagnostics, components)
% editAssertionLoadEvidence Split described diagnostics into those of opening the file and all others.
%   Only parseFile reports the BOM notice, and model validation repeats the release
%   estimate that the file's Open stored in Metadata. Both keep their published order.
arguments (Input)
    document (1, 1) yamada.model.DocumentModel
    diagnostics yamada.model.Diagnostic
    components (1, :) yamada.model.ComponentRecord
end
arguments (Output)
    evidence (1, :) string
    others (1, :) string
end
keys = editAssertionDiagnostics(diagnostics, components);
release = strings(1, 0);
if isfield(document.Metadata, "SourceReleaseDiagnostic")
    release = editAssertionDiagnostics(document.Metadata.SourceReleaseDiagnostic, components);
end
isEvidence = startsWith(keys, "utf8-bom|");
for index = find(~isEvidence)
    % Each stored release diagnostic accounts for one published copy.
    match = find(release == keys(index), 1);
    if isempty(match), continue, end
    isEvidence(index) = true;
    release(match) = [];
end
evidence = keys(isEvidence);
others = keys(~isEvidence);
end

function regions = editAssertionRegions(document)
% editAssertionRegions Describe preserved unsupported source in order by reason, offsets, and text.
arguments (Input)
    document (1, 1) yamada.model.DocumentModel
end
arguments (Output)
    regions (1, :) string
end
regions = strings(1, 0);
for region = reshape(document.UnknownRegions, 1, [])
    regions(end + 1) = strjoin([region.Reason, editAssertionSpanRange(region.Span), region.Text], "|"); %#ok<AGROW>
end
end

function range = editAssertionSpanRange(span)
% editAssertionSpanRange Return the offsets of a span, or a marker for no span.
arguments (Input)
    span omal.SourceSpan
end
arguments (Output)
    range (1, 1) string
end
range = "-";
if isempty(span), return, end
range = span.StartOffset + ":" + span.EndOffset;
end

function text = editAssertionSpanText(source, span)
% editAssertionSpanText Return the source text a span selects, or a marker for no span.
arguments (Input)
    source (1, 1) string
    span omal.SourceSpan
end
arguments (Output)
    text (1, 1) string
end
text = "<no span>";
if isempty(span), return, end
text = extractBetween(source, span.StartOffset, span.EndOffset);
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
