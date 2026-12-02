classdef (TestTags = {'fast', 'catalog', 'model'}) PropertyApplicationPolicyTest < matlab.unittest.TestCase
    % PropertyApplicationPolicyTest Verify initialization policies and dependency ordering.
    %   These nonvisual tests cover declarative validation and graph semantics,
    %   independently of MATLAB setters or Inspector presentation order.

    methods (Test)
        function legacyPolicyRetainsConservativeDefaults(testCase)
            % legacyPolicyRetainsConservativeDefaults Preserve unknown setter effects without a constructor-support flag.
            % Guarantee: catalog entries without policy metadata get conservative, unknown-effect defaults.
            % Failure mode: missing metadata is read as "no effects", allowing unsafe reordering or omission of assignments.

            policy = yamada.model.PropertyApplicationPolicy();
            testCase.verifyEmpty(policy.OrderedPaths);
            testCase.verifyTrue(policy.AffectsAll);
            testCase.verifyFalse(isprop(policy, "NameValue"));
            testCase.verifyEqual(policy.ValuePolicy, "none");
            testCase.verifyEqual(policy.EffectStatus, "unknown");
            testCase.verifyEmpty(policy.AffectedPaths);
            definitions = [yamada.model.PropertyDefinition("Value"), ...
                yamada.model.PropertyDefinition("Items")];
            testCase.verifyEqual(yamada.model.PropertyApplicationPolicy.orderDefinitions(definitions), [1 2]);
        end

        % Guarantee: property application follows declared prerequisites in stable order and rejects cyclic graphs.
        % Failure mode: a dependent property is applied before its prerequisite, independent order churns, or a cycle hangs or is silently broken.
        function ordersDependenciesStablyAcrossIndependentProperties(testCase)
            % ordersDependenciesStablyAcrossIndependentProperties Respect prerequisites while retaining ready-node order.

            definitions = [ ...
                yamada.model.PropertyDefinition("Value"), ...
                yamada.model.PropertyDefinition("Text"), ...
                yamada.model.PropertyDefinition("ItemsData", [], false, true, ...
                    struct("application", struct("effectStatus", "modeled", "affectedPaths", {{struct("path", "Value", "effect", "constrain")}}))), ...
                yamada.model.PropertyDefinition("Items", [], false, true, ...
                    struct("application", struct("effectStatus", "modeled", "affectedPaths", {{struct("path", "ItemsData", "effect", "constrain"), ...
                    struct("path", "Value", "effect", "constrain")}})))];
            testCase.verifyEqual(yamada.model.PropertyApplicationPolicy.orderDefinitions(definitions), [2 4 3 1]);
        end

        function rejectsInvalidShapesDuplicatesAndSymbols(testCase)
            % rejectsInvalidShapesDuplicatesAndSymbols Reject malformed policies before application.
            % Guarantee: malformed policy data fails at load time.
            % Failure mode: a malformed or duplicate policy entry is accepted and misdirects application later.

            invalid = {[], struct("effectStatus", "modeled", "applyAfter", {{"Items"}}), struct("effectStatus", "modeled", "affectedPaths", "some"), ...
                struct("effectStatus", "modeled", "affectedPaths", {{struct("path", "Items", "applyAfter", "yes")}}), ...
                struct("effectStatus", "modeled", "affectedPaths", {{struct("path", "Items", "order", 1)}}), ...
                struct("effectStatus", "modeled", "affectedPaths", {{struct("path", "Items", "effect", "arbitrary")}}), ...
                struct("effectStatus", "modeled", "nameValue", "supported"), ...
                struct("effectStatus", "modeled", "valuePolicy", "arbitrary"), struct("effectStatus", "modeled", "execute", "system"), ...
                struct("effectStatus", "approved"), struct("effectStatus", "modeled", "effectReason", ""), ...
                struct("effectStatus", "modeled", "affectedPaths", {{"A", "A"}}), struct("effectStatus", "modeled", "affectedPaths", {{"bad path"}}), ...
                struct("effectStatus", "modeled", "affectedPaths", {{struct("path", "Items", "orderRequiredBy", "convention")}})};
            for index = 1:numel(invalid)
                testCase.verifyError(@() yamada.model.PropertyApplicationPolicy(invalid{index}), ...
                    "yamada:ComponentCatalogLoader:InvalidCatalog");
            end
        end

        function readsEffectKindsPerRelation(testCase)
            % readsEffectKindsPerRelation Select targets by the declared effect of each relation.
            % Guarantee: a reader that handles one effect sees only the relations declared with it.
            % Failure mode: an unrelated target of the same writer, such as a Mode, receives another effect.

            policy = yamada.model.PropertyApplicationPolicy(struct("effectStatus", "modeled", "affectedPaths", ...
                {{struct("path", "FontSizeMode", "effect", "setManualMode"), ...
                struct("path", "Title.FontSize", "effect", "setAutomaticValue"), "Other"}}));
            testCase.verifyEqual(policy.effectTargets("setAutomaticValue"), "Title.FontSize");
            testCase.verifyEqual(policy.effectTargets("setManualMode"), "FontSizeMode");
            testCase.verifyEqual(policy.effectTargets("invalidate"), "Other");
        end

        % Guarantee: an axes FontSize whose catalog policy is unknown, or affects every state, expands without narrowing that boundary.
        % Failure mode: Axes expansion fails on the "all" boundary or replaces it with only the text sizes.
        function keepsUnreviewedAxesFontSizeAffectingAll(testCase)
            % keepsUnreviewedAxesFontSizeAffectingAll Leave an all-affecting FontSize as declared.

            for application = {struct("effectStatus", "unknown"), struct("effectStatus", "unknown", "affectedPaths", "all")}
                font = yamada.model.PropertyDefinition("FontSize", 10, true, true, struct("application", application{1}));
                expanded = yamada.model.AxesInspectorProperties.extend("axes", font);
                policy = expanded(string({expanded.Path}) == "FontSize").Application;
                testCase.verifyTrue(policy.AffectsAll);
                testCase.verifyEmpty(policy.effectTargets("setAutomaticValue"));
            end
        end

        function ordersOnlyByOrderingEffects(testCase)
            % ordersOnlyByOrderingEffects Derive order from effect kinds and required orders, ignoring self and unknown effects.
            % Guarantee: only effects with an ordering basis or an orderRequiredBy source order new settings, and a
            % value/Mode pair orders through setManualMode even though its Mode declares applyMode back.
            % Failure mode: an applyMode or invalidate relation reorders settings, a documented order is dropped
            % with its unknown effect, or a valid cycle is rejected.

            definitions = [ ...
                yamada.model.PropertyDefinition("XLimMode", [], false, true, struct("application", struct( ...
                    "effectStatus", "modeled", "affectedPaths", {{struct("path", "XLim", "effect", "applyMode")}}))), ...
                yamada.model.PropertyDefinition("XLim", [], false, true, struct("application", struct( ...
                    "effectStatus", "modeled", "affectedPaths", {{struct("path", "XLimMode", "effect", "setManualMode"), ...
                    struct("path", "XLim", "effect", "reference"), "Other"}}))), ...
                yamada.model.PropertyDefinition("Other", [], false, true, struct("application", struct( ...
                    "effectStatus", "modeled", "affectedPaths", {{"XLim"}}))), ...
                yamada.model.PropertyDefinition("Documented", [], false, true, struct("application", struct( ...
                    "effectStatus", "modeled", "affectedPaths", {{struct("path", "Other", "orderRequiredBy", "documentation")}})))];
            testCase.verifyEqual(yamada.model.PropertyApplicationPolicy.orderDefinitions(definitions), [2 1 4 3]);

            % The required order travels with the relation when the policy is encoded again.
            documented = definitions(4).Application;
            testCase.verifyEqual(documented.Effects, "invalidate");
            encoded = documented.relationData();
            testCase.verifyEqual(string(encoded{1}.orderRequiredBy), "documentation");
        end

        function rejectsSelfReferenceAndIndirectCycles(testCase)
            % rejectsSelfReferenceAndIndirectCycles Reject both immediate and transitive graph failures.
            % Guarantee and failure mode: shared with ordersDependenciesStablyAcrossIndependentProperties.

            make = @(name, follower) yamada.model.PropertyDefinition(name, [], false, true, ...
                struct("application", struct("effectStatus", "modeled", "affectedPaths", {{struct("path", follower, "effect", "constrain")}})));
            testCase.verifyEqual(yamada.model.PropertyApplicationPolicy.orderDefinitions(make("A", "A")), 1);
            definitions = [make("A", "B"), make("B", "C"), make("C", "A")];
            testCase.verifyError(@() yamada.model.PropertyApplicationPolicy.orderDefinitions(definitions), ...
                "yamada:ComponentCatalogLoader:InvalidCatalog");
        end

        function parsesOnlyAuditedInertDefaults(testCase)
            % parsesOnlyAuditedInertDefaults Keep seeds separate from source and reject executable expressions.
            % Guarantee: catalog initial values are parsed only from audited inert forms.
            % Failure mode: an executable catalog expression is evaluated as an initial value, breaking the no-arbitrary-code invariant.
            policy = yamada.model.PropertyApplicationPolicy(struct("effectStatus", "modeled", "defaultLiteral", "[-Inf Inf]"));
            testCase.verifyTrue(policy.HasInitialValue);
            testCase.verifyEqual(policy.InitialValue, [-Inf Inf]);
            policy = yamada.model.PropertyApplicationPolicy(struct("effectStatus", "modeled", "defaultLiteral", "NaT"));
            testCase.verifyTrue(isnat(policy.InitialValue));
            for invalid = ["", "createSomething()", "1+2"]
                testCase.verifyError(@() yamada.model.PropertyApplicationPolicy( ...
                    struct("effectStatus", "modeled", "defaultLiteral", invalid)), "yamada:ComponentCatalogLoader:InvalidCatalog");
            end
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
