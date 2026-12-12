classdef EditAssertions
    % EditAssertions Compare edit outcomes with an independent reparse and with captured values.
    %   Tests capture observable document values before an edit, then check that a
    %   rejected edit changed none of them, that an accepted edit agrees with an
    %   independent parse of its source, and that Undo and Redo reproduce both states.
    %   Captures hold values only, never live handles, so later edits cannot alter them.
    %
    %   before = EditAssertions.capture(document);
    %   document.setProperty(id, changes);
    %   EditAssertions.verifySource(testCase, document);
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
            % Semantic values are keyed by tree position so generated IDs need no mapping.
            [model, states, components] = editAssertionModel(document);
            settingIds = cell(1, numel(components));
            for index = 1:numel(components)
                settingIds{index} = [components(index).Settings.Id];
            end
            % History contents are checked by replaying them, so only their shape is kept.
            state = struct("Text", document.CurrentText, "Model", model, "States", states, ...
                "Diagnostics", editAssertionDiagnostics(document.Diagnostics, components), ...
                "HistoryLength", numel(document.History), "HistoryIndex", document.HistoryIndex, ...
                "CanUndo", document.canUndo(), "CanRedo", document.canRedo(), ...
                "IsDirty", document.IsDirty, "ComponentIds", {string({components.Id})}, ...
                "SettingIds", {settingIds});
        end

        function verifySource(testCase, document)
            % verifySource Require the live model to equal an independent parse of its current source.
            arguments (Input)
                testCase (1, 1) matlab.unittest.TestCase
                document (1, 1) yamada.model.DocumentModel
            end
            % The reparse uses the same running catalog and never executes the app.
            reparsed = yamada.source.AppSourceParser.parseText(document.CurrentText);
            [liveModel, liveStates, liveComponents] = editAssertionModel(document);
            [parsedModel, parsedStates, parsedComponents] = editAssertionModel(reparsed);
            testCase.verifyEqual(liveModel, parsedModel, "Live model differs from the reparsed source.");
            testCase.verifyEqual(liveStates, parsedStates, "Live effective states differ from the reparsed source.");
            testCase.verifyEqual(editAssertionDiagnostics(document.Diagnostics, liveComponents), ...
                editAssertionDiagnostics(reparsed.Diagnostics, parsedComponents), ...
                "Live diagnostics differ from the reparsed source.");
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
            %   History position and Dirty follow their own Undo and Redo rules, so the
            %   calling test checks them; this method compares source and meaning only.
            arguments (Input)
                testCase (1, 1) matlab.unittest.TestCase
                document (1, 1) yamada.model.DocumentModel
                before (1, 1) struct
                after (1, 1) struct
            end
            % Undo returns to the state before the edit.
            document.undo();
            editAssertionVerifyMeaning(testCase, EditAssertions.capture(document), before, "Undo");
            EditAssertions.verifySource(testCase, document);
            % Redo returns to the state after the edit.
            document.redo();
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
components = yamada.model.ComponentRecord.empty(1, 0);
keys = strings(1, 0);
parents = strings(1, 0);
pending = {document.RootComponentId, "", ""};
while ~isempty(pending)
    id = pending{1, 1}; parentKey = pending{1, 2}; ordinal = pending{1, 3};
    pending(1, :) = [];
    component = document.getComponent(id);
    if isempty(component), continue, end
    % A duplicate name keeps its own key through its position among the siblings.
    key = component.Name + ordinal;
    if strlength(parentKey) > 0, key = parentKey + "/" + key; end
    components(end + 1) = component; %#ok<AGROW>
    keys(end + 1) = key; %#ok<AGROW>
    parents(end + 1) = parentKey; %#ok<AGROW>
    children = cell(numel(component.Children), 3);
    for index = 1:numel(component.Children)
        children(index, :) = {component.Children(index), key, "[" + index + "]"};
    end
    pending = [children; pending]; %#ok<AGROW>
end

% Settings keep their occurrence order and every meaning-bearing field.
model = struct("Key", {}, "Name", {}, "Factory", {}, "Parent", {}, "Settings", {});
states = struct("Key", {}, "Values", {});
for index = 1:numel(components)
    component = components(index);
    settings = struct("Path", {}, "ValueKind", {}, "LiteralValue", {}, "SourceExpression", {}, ...
        "Method", {}, "Syntax", {}, "IsCertain", {}, "IsEditable", {}, "IsReleaseUnavailable", {});
    for setting = component.Settings
        settings(end + 1) = struct("Path", setting.Path, "ValueKind", setting.ValueKind, ...
            "LiteralValue", {setting.LiteralValue}, "SourceExpression", setting.SourceExpression, ...
            "Method", setting.Method, "Syntax", setting.Syntax, "IsCertain", setting.IsCertain, ...
            "IsEditable", setting.IsEditable, "IsReleaseUnavailable", setting.IsReleaseUnavailable); %#ok<AGROW>
    end
    model(end + 1) = struct("Key", keys(index), "Name", component.Name, "Factory", component.Factory, ...
        "Parent", parents(index), "Settings", settings); %#ok<AGROW>
    states(end + 1) = struct("Key", keys(index), ...
        "Values", editAssertionStateValues(document.getEffectivePropertyStates(component.Id))); %#ok<AGROW>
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
% editAssertionDiagnostics Describe diagnostics by kind, severity, owner position, and selected text.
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
    label = "";
    if ~isempty(owner), label = owner + ":" + names(owner); end
    keys(end + 1) = strjoin([diagnostic.Code, diagnostic.Severity, label, diagnostic.Message], "|"); %#ok<AGROW>
end
keys = sort(keys);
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
