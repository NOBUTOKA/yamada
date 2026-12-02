classdef (TestTags = {'fast', 'catalog'}) ComponentCatalogLoaderTest < matlab.unittest.TestCase
    % ComponentCatalogLoaderTest Verify strict JSON catalog loading and rejection.
    %   These tests create isolated temporary catalogs so loader validation proves
    %   its manifest-relative I/O, ordered group expansion, symbolic behavior
    %   checks, and fail-closed diagnostics without depending on the standard
    %   versioned runtime catalog and its strict validation boundary.

    methods (Test)
        function selectsNewestCatalogNotNewerThanRunningRelease(testCase)
            % selectsNewestCatalogNotNewerThanRunningRelease Reuse older catalogs on newer releases and reject older ones.
            % Guarantee: the loader picks the newest catalog not newer than the running release.
            % Failure mode: a newer release loads no catalog, or an older release loads a catalog with components it lacks.
            available = ["R2024a", "R2023a"];
            select = @(running) yamada.catalog.ComponentCatalogLoader.selectRelease(available, running);
            testCase.verifyEqual(select("R2023a"), "R2023a");
            testCase.verifyEqual(select("R2023b"), "R2023a");
            testCase.verifyEqual(select("R2024a"), "R2024a");
            testCase.verifyEqual(select("R2026b"), "R2024a");
            testCase.verifyError(@() select("R2022b"), "yamada:ComponentCatalogLoader:UnsupportedRelease");
            % The packaged default follows the same rule for the running release.
            release = yamada.catalog.ComponentCatalogLoader.defaultRelease();
            testCase.verifyTrue(release <= string(matlabRelease().Release));
            [~, folder] = fileparts(yamada.catalog.ComponentCatalogLoader.defaultCatalogRoot());
            testCase.verifyEqual(string(folder), release);
        end

        % Guarantee: malformed catalog data fails at load time with its file and field.
        % Failure mode: a typo, cycle, or duplicate is accepted and causes wrong behavior later, far from its cause.
        function rejectsMalformedManifestRelease(testCase)
            % rejectsMalformedManifestRelease Require a release name in the manifest.
            root = testCase.createCatalog();
            manifest = testCase.readJson(root, "catalog.json");
            manifest.matlabRelease = "latest";
            testCase.writeJson(root, "catalog.json", manifest);
            exception = testCase.verifyCatalogFailure(root);
            testCase.verifySubstring(string(exception.message), "Expected a MATLAB release name");
        end

        function rejectsCallbackSignaturesOnOrdinaryProperties(testCase)
            % rejectsCallbackSignaturesOnOrdinaryProperties Keep callback argument contracts independent of literal value schemas.
            root = testCase.createCatalog();
            component = testCase.readJson(root, "components/uilabel.json");
            component.properties{2}.metadata.callbackSignature = struct("eventArgument", struct("className", "double", "shape", []));
            testCase.writeJson(root, "components/uilabel.json", component);
            exception = testCase.verifyCatalogFailure(root);
            testCase.verifySubstring(string(exception.message), "Callback signatures require a callback property");
        end

        % Guarantee: valid catalog data loads into the typed definitions the application uses.
        % Failure mode: a field is dropped or mapped incorrectly, or application order changes Inspector order.
        function loadsAndValidatesGeometryMetadata(testCase)
            % loadsAndValidatesGeometryMetadata Reject unsafe classification data and default old catalogs conservatively.
            root = testCase.createCatalog();
            component = testCase.readJson(root, "components/uilabel.json");
            component.properties{2}.metadata.gridGeometryImpact = "fit";
            component.properties{2}.metadata.absoluteGeometryImpact = false;
            testCase.writeJson(root, "components/uilabel.json", component);
            definition = yamada.catalog.ComponentCatalogLoader.loadReference(root).get("uilabel");
            testCase.verifyEqual(definition.getProperty("Text").GridGeometryImpact, "fit");
            testCase.verifyFalse(definition.getProperty("Text").AbsoluteGeometryImpact);
            testCase.verifyEqual(definition.getProperty("Position").GridGeometryImpact, "required");
            testCase.verifyTrue(definition.getProperty("Position").AbsoluteGeometryImpact);
            component.properties{2}.metadata.gridGeometryImpact = "guess";
            testCase.writeJson(root, "components/uilabel.json", component);
            testCase.verifyCatalogFailure(root);
            component.properties{2}.metadata.gridGeometryImpact = "none";
            component.properties{2}.metadata.absoluteGeometryImpact = 0;
            testCase.writeJson(root, "components/uilabel.json", component);
            testCase.verifyCatalogFailure(root);
        end

        % Guarantee: loads of unchanged files share one registry that no consumer can change or delete, a registry is complete when it is first shared, and changed files are revalidated.
        % Failure mode: one consumer changes or deletes a registry that every other consumer shares, a later load completes a registry that a reference caller already holds, or an invalid edit is hidden by the cache.
        function reusedLoadsShareOneFrozenRegistry(testCase)
            % reusedLoadsShareOneFrozenRegistry Return the same unchangeable registry for unchanged files.
            root = testCase.createCatalog();
            first = yamada.catalog.ComponentCatalogLoader.loadReference(root);
            second = yamada.catalog.ComponentCatalogLoader.loadReference(root);
            testCase.verifySameHandle(second, first);
            testCase.verifyError(@() first.setParentContextRules(yamada.model.ParentContextRule.empty), ...
                "MATLAB:class:MethodRestricted");
            testCase.verifyError(@() first.register(first.getById("uilabel")), "MATLAB:class:MethodRestricted");
            testCase.verifyError(@() delete(first), ?MException);
            testCase.verifyTrue(isvalid(first));

            % A fresh root has never been made current, so only the loader can have added the
            % code-defined colorbar definition, before it shared the registry.
            testCase.verifyTrue(first.contains("colorbar"));
        end

        function changedFilesAreRevalidatedAfterReuse(testCase)
            % changedFilesAreRevalidatedAfterReuse Reload valid edits and reject invalid edits after a successful load.
            root = testCase.createCatalog();
            original = yamada.catalog.ComponentCatalogLoader.loadReference(root).get("uilabel");
            testCase.assertNotEqual(original.getProperty("Text").GridGeometryImpact, "fit");
            component = testCase.readJson(root, "components/uilabel.json");
            component.properties{2}.metadata.gridGeometryImpact = "fit";
            component.properties{2}.metadata.absoluteGeometryImpact = false;
            testCase.writeJson(root, "components/uilabel.json", component);
            edited = yamada.catalog.ComponentCatalogLoader.loadReference(root).get("uilabel");
            testCase.verifyEqual(edited.getProperty("Text").GridGeometryImpact, "fit");

            % An invalid edit must fail even though a valid registry was remembered.
            component.properties{2}.metadata.gridGeometryImpact = "guess";
            testCase.writeJson(root, "components/uilabel.json", component);
            testCase.verifyCatalogFailure(root);

            % Restoring valid files loads again, and an unreferenced new file still forces validation.
            component.properties{2}.metadata.gridGeometryImpact = "fit";
            testCase.writeJson(root, "components/uilabel.json", component);
            testCase.verifyEqual(yamada.catalog.ComponentCatalogLoader.loadReference(root) ...
                .get("uilabel").getProperty("Text").GridGeometryImpact, "fit");
            testCase.writeJson(root, "unreferenced.json", struct("note", "unused"));
            testCase.verifyEqual(yamada.catalog.ComponentCatalogLoader.loadReference(root) ...
                .get("uilabel").getProperty("Text").GridGeometryImpact, "fit");
        end

        % Guarantee: a registry carries the axes setting call forms read with its catalog, and a later load reads edited forms.
        % Failure mode: an edited axes setting catalog keeps serving the forms of an earlier load of the same root.
        function axesSettingFormsBelongToTheirRegistry(testCase)
            % axesSettingFormsBelongToTheirRegistry Remove a call form between two loads of one root.
            % Call forms belong to a release root with an availability index, like a packaged catalog.
            release = "R2024a";
            folder = string(tempname);
            mkdir(folder);
            testCase.addTeardown(@() rmdir(folder, "s"));
            root = fullfile(folder, release);
            copyfile(testCase.createCatalog(), root);
            testCase.writeJson(folder, "availability.json", struct("properties", {{}}, "values", {{}}));
            packaged = jsondecode(fileread(fullfile(yamada.catalog.ComponentCatalogLoader.defaultCatalogRoot(), ...
                "axes-setting-functions.json")));
            forms = packaged.forms;
            if ~iscell(forms), forms = num2cell(forms); end
            names = string(cellfun(@(form) string(form.name), forms, "UniformOutput", false));
            calls = struct("schemaVersion", 1, "matlabRelease", release, ...
                "settingGroups", {{}}, "forms", {forms(names == "title")});
            testCase.writeJson(root, "axes-setting-functions.json", calls);
            first = yamada.catalog.ComponentCatalogLoader.loadReference(root);
            testCase.assertTrue(isKey(first.axesSettingCatalog().ByName, "title"));

            % A load after the edit reads the new forms; the earlier registry keeps its own.
            calls.forms = {};
            testCase.writeJson(root, "axes-setting-functions.json", calls);
            second = yamada.catalog.ComponentCatalogLoader.loadReference(root);
            testCase.verifyFalse(isKey(second.axesSettingCatalog().ByName, "title"));
            testCase.verifyTrue(isKey(first.axesSettingCatalog().ByName, "title"));
        end

        function loadsApplicationPolicyWithoutChangingInspectorOrder(testCase)
            % loadsApplicationPolicyWithoutChangingInspectorOrder Keep execution and presentation distinct.
            % Guarantee and failure mode: shared with loadsAndValidatesGeometryMetadata.

            root = testCase.createCatalog();
            component = testCase.readJson(root, "components/uilabel.json");
            component.properties{2}.metadata.application = struct("effectStatus", "modeled", ...
                "affectedPaths", {{struct("path", "Visible", "effect", "constrain")}}, "valuePolicy", "none");
            testCase.writeJson(root, "components/uilabel.json", component);
            definition = yamada.catalog.ComponentCatalogLoader.loadReference(root).get("uilabel");
            testCase.verifyEqual(string({definition.Properties.Path}), ...
                ["Position", "Visible", "Text", "Layout.Row", "Layout.Column"]);
            policy = definition.getProperty("Text").Application;
            testCase.verifyEqual(policy.OrderedPaths, "Visible");
            testCase.verifyFalse(isprop(policy, "NameValue"));
        end

        function rejectsMissingAndCyclicApplicationDependencies(testCase)
            % rejectsMissingAndCyclicApplicationDependencies Validate references across expanded groups.
            % Guarantee and failure mode: shared with rejectsMalformedManifestRelease.

            root = testCase.createCatalog();
            component = testCase.readJson(root, "components/uilabel.json");
            component.properties{2}.metadata.application = struct("effectStatus", "modeled", ...
                "affectedPaths", {{struct("path", "Missing", "effect", "constrain")}});
            testCase.writeJson(root, "components/uilabel.json", component);
            exception = testCase.verifyCatalogFailure(root);
            testCase.verifySubstring(string(exception.message), "Unknown affected property path");

            component.properties{2}.metadata.application.affectedPaths = {struct("path", "Visible", "effect", "constrain")};
            testCase.writeJson(root, "components/uilabel.json", component);
            group = testCase.readJson(root, "property-groups/common.json");
            group.entries(2).metadata = struct("application", struct("effectStatus", "modeled", ...
                "affectedPaths", {{struct("path", "Text", "effect", "constrain")}}));
            testCase.writeJson(root, "property-groups/common.json", group);
            exception = testCase.verifyCatalogFailure(root);
            testCase.verifySubstring(string(exception.message), "Cyclic application dependencies");
        end

        function dropsApplicationOrderSuppressedByParent(testCase)
            % dropsApplicationOrderSuppressedByParent Project ordered relations through parent suppression.
            % Guarantee: a relation whose target a parent suppresses orders nothing under that parent.
            % Failure mode: the projected surface keeps an edge to an absent property, or loading rejects a valid catalog.

            root = testCase.createCatalog();
            component = testCase.readJson(root, "components/uilabel.json");
            component.allowedParentFactories = {"uigridlayout"};
            component.properties{2}.metadata.application = struct("effectStatus", "modeled", ...
                "affectedPaths", {{struct("path", "Position", "effect", "constrain")}});
            testCase.writeJson(root, "components/uilabel.json", component);
            registry = yamada.catalog.ComponentCatalogLoader.loadReference(root);
            testCase.verifyEqual(registry.get("uilabel").getProperty("Text").Application.OrderedPaths, "Position");
            definitions = registry.getEffectiveProperties("uilabel", "uigridlayout", {});
            text = definitions(string({definitions.Path}) == "Text");
            testCase.verifyEmpty(text.Application.OrderedPaths);
            testCase.verifyEmpty(text.Application.AffectedPaths);
        end

        function rejectsMalformedApplicationPolicyWithSourceContext(testCase)
            % rejectsMalformedApplicationPolicyWithSourceContext Retain the offending file and metadata field.

            root = testCase.createCatalog();
            component = testCase.readJson(root, "components/uilabel.json");
            component.properties{2}.metadata.application = struct("effectStatus", "modeled", "valuePolicy", "executeUserCode");
            testCase.writeJson(root, "components/uilabel.json", component);
            exception = testCase.verifyCatalogFailure(root);
            testCase.verifySubstring(string(exception.message), "components/uilabel.json");
            testCase.verifySubstring(string(exception.message), "application.valuePolicy");
        end

        % Guarantee: every catalog property states its application review status, so an omitted policy or status is rejected at load.
        % Failure mode: an omitted policy silently means an unreviewed write that affects everything, which Axes expansion then fails to narrow.
        function rejectsOmittedApplicationPolicyOrStatus(testCase)
            % rejectsOmittedApplicationPolicyOrStatus Require application metadata and its effectStatus.

            root = testCase.createCatalog();
            component = testCase.readJson(root, "components/uilabel.json");
            component.properties{2}.metadata = rmfield(component.properties{2}.metadata, "application");
            testCase.writeJson(root, "components/uilabel.json", component);
            exception = testCase.verifyCatalogFailure(root);
            testCase.verifySubstring(string(exception.message), "Text.metadata.application");

            component.properties{2}.metadata.application = struct("affectedPaths", {{}});
            testCase.writeJson(root, "components/uilabel.json", component);
            exception = testCase.verifyCatalogFailure(root);
            testCase.verifySubstring(string(exception.message), "application.effectStatus");
        end

        function loadsOrderedGroupsAndStyleOverrides(testCase)
            % loadsOrderedGroupsAndStyleOverrides Build typed definitions from a valid fixture catalog.
            % Guarantee and failure mode: shared with loadsAndValidatesGeometryMetadata.

            % Load one component whose property sequence mixes group and local entries.
            root = testCase.createCatalog();
            registry = yamada.catalog.ComponentCatalogLoader.loadReference(root);
            definition = registry.get("uilabel");
            testCase.verifyEqual(definition.Factory, "uilabel");
            testCase.verifyEqual(string({definition.Properties.Path}), ...
                ["Position", "Visible", "Text", "Layout.Row", "Layout.Column"]);
            testCase.verifyEqual(definition.SupportedStyles, "standard");
            testCase.verifyTrue(isfield(definition.Metadata, "StyleOverrides"));
            testCase.verifyTrue(isfield(definition.Metadata.StyleOverrides, "standard"));
            effective = registry.getEffectiveProperties("uilabel", "uigridlayout");
            testCase.verifyFalse(any(string({effective.Path}) == "Position"));
        end

        function rejectsUnknownFieldsWithCatalogContext(testCase)
            % rejectsUnknownFieldsWithCatalogContext Reject a manifest typo with its file path.
            % Guarantee and failure mode: shared with rejectsMalformedManifestRelease.

            % Mutate only the manifest after creating a known-valid temporary catalog.
            root = testCase.createCatalog();
            manifest = testCase.readJson(root, "catalog.json");
            manifest.unexpected = true;
            testCase.writeJson(root, "catalog.json", manifest);
            exception = testCase.verifyCatalogFailure(root);
            testCase.verifySubstring(string(exception.message), "catalog.json.unexpected");
        end

        function rejectsPropertyGroupCycles(testCase)
            % rejectsPropertyGroupCycles Reject recursive group expansion before registry creation.

            % Add a self-referential group and make the component depend on it.
            root = testCase.createCatalog();
            manifest = testCase.readJson(root, "catalog.json");
            manifest.propertyGroupFiles{end + 1} = "property-groups/cycle.json";
            testCase.writeJson(root, "catalog.json", manifest);
            testCase.writeJson(root, "property-groups/cycle.json", struct( ...
                "name", "cycle", "entries", {{struct("group", "cycle")} }));
            component = testCase.readJson(root, "components/uilabel.json");
            component.properties{1} = struct("group", "cycle");
            testCase.writeJson(root, "components/uilabel.json", component);
            exception = testCase.verifyCatalogFailure(root);
            testCase.verifySubstring(string(exception.message), "Property group cycle");
        end

        function rejectsUnknownBehaviorIdentifiers(testCase)
            % rejectsUnknownBehaviorIdentifiers Reject symbolic names outside the MATLAB allowlist.
            % Guarantee: catalog behavior names are limited to the MATLAB allowlist.
            % Failure mode: catalog data names an arbitrary function that the application would call.

            % Preserve valid shape while replacing one property editor token.
            root = testCase.createCatalog();
            component = testCase.readJson(root, "components/uilabel.json");
            component.properties{2}.metadata.editor = "arbitraryCode";
            testCase.writeJson(root, "components/uilabel.json", component);
            exception = testCase.verifyCatalogFailure(root);
            testCase.verifySubstring(string(exception.message), ".editor");
        end

        function loadsTypedInspectorPresentationMetadata(testCase)
            % loadsTypedInspectorPresentationMetadata Project JSON presentation metadata into definitions.
            % Guarantee and failure mode: shared with loadsAndValidatesGeometryMetadata.

            % Annotate one fixture property with the metadata consumed by native rows.
            root = testCase.createCatalog();
            component = testCase.readJson(root, "components/uilabel.json");
            component.properties{2}.metadata.displayName = "Caption";
            component.properties{2}.metadata.category = "Content";
            component.properties{2}.metadata.order = 30;
            component.properties{2}.metadata.valueSchema = struct("kind", "string");
            component.properties{2}.metadata.applicableStyles = "standard";
            component.properties{2}.metadata.auditDisposition = "readOnly";
            testCase.writeJson(root, "components/uilabel.json", component);
            definition = yamada.catalog.ComponentCatalogLoader.loadReference(root).get("uilabel").Properties(3);
            testCase.verifyEqual(definition.DisplayName, "Caption");
            testCase.verifyEqual(definition.Category, "Content");
            testCase.verifyEqual(definition.Order, 30);
            testCase.verifyEqual(string(definition.ValueSchema.kind), "string");
            testCase.verifyEqual(definition.ApplicableStyles, "standard");
            testCase.verifyEqual(definition.AuditDisposition, "readOnly");
        end

        function rejectsInvalidInspectorPresentationMetadata(testCase)
            % rejectsInvalidInspectorPresentationMetadata Fail closed for invalid presentation shapes.
            % Guarantee and failure mode: shared with rejectsMalformedManifestRelease.

            % A display order must remain a scalar finite number in catalog JSON.
            root = testCase.createCatalog();
            component = testCase.readJson(root, "components/uilabel.json");
            component.properties{2}.metadata.order = [10, 20];
            testCase.writeJson(root, "components/uilabel.json", component);
            exception = testCase.verifyCatalogFailure(root);
            testCase.verifySubstring(string(exception.message), ".order");
        end

        function rejectsSelectionMembersOutsideTheGroup(testCase)
            % rejectsSelectionMembersOutsideTheGroup Require selection members that exist and accept the group as a parent.
            % Guarantee and failure mode: shared with rejectsMalformedManifestRelease.

            root = testCase.createCatalog();
            component = testCase.readJson(root, "components/uilabel.json");
            component.capabilities.selectionMembers = {"uiradiobutton"};
            testCase.writeJson(root, "components/uilabel.json", component);
            exception = testCase.verifyCatalogFailure(root);
            testCase.verifySubstring(string(exception.message), "Unknown factory ""uiradiobutton""");
            component.capabilities.selectionMembers = {"uilabel"};
            testCase.writeJson(root, "components/uilabel.json", component);
            exception = testCase.verifyCatalogFailure(root);
            testCase.verifySubstring(string(exception.message), "does not accept ""uilabel"" as its parent");
        end

        function rejectsDuplicateExpandedProperties(testCase)
            % rejectsDuplicateExpandedProperties Reject duplicate paths after group expansion.

            % Repeat a common property locally so validation sees the effective sequence.
            root = testCase.createCatalog();
            component = testCase.readJson(root, "components/uilabel.json");
            component.properties{end + 1} = struct("path", "Position");
            testCase.writeJson(root, "components/uilabel.json", component);
            exception = testCase.verifyCatalogFailure(root);
            testCase.verifySubstring(string(exception.message), "Expanded property paths must be unique");
        end
    end

    methods (Access = private)
        function root = createCatalog(testCase)
            % createCatalog Create and schedule cleanup for one minimal valid catalog root.
            arguments (Input)
                testCase (1, 1) ComponentCatalogLoaderTest
            end
            arguments (Output)
                root (1, 1) string
            end

            % Keep every mutation inside a unique temporary test directory.
            root = string(tempname);
            mkdir(root);
            mkdir(fullfile(root, "property-groups"));
            mkdir(fullfile(root, "components"));
            testCase.addTeardown(@() rmdir(root, "s"));
            manifest = struct("schemaVersion", 1, "matlabRelease", "R2024a", ...
                "propertyGroupFiles", {{"property-groups/common.json", ...
                "property-groups/layout.json"}}, "parentContextRules", ...
                {{struct("parentFactories", {{"uigridlayout"}}, "kind", "grid")}}, "componentFiles", ...
                {{"components/uilabel.json"}});
            testCase.writeJson(root, "catalog.json", manifest);
            % Every catalog property declares its application policy; these touch nothing else.
            independent = struct("application", struct("effectStatus", "independent", "affectedPaths", {{}}));
            testCase.writeJson(root, "property-groups/common.json", struct( ...
                "name", "common", "entries", {{struct("path", "Position", "metadata", independent), ...
                struct("path", "Visible", "metadata", independent)}}));
            testCase.writeJson(root, "property-groups/layout.json", struct( ...
                "name", "layout", "entries", {{struct("path", "Layout.Row", "metadata", independent), ...
                struct("path", "Layout.Column", "metadata", independent)}}));
            component = struct("factory", "uilabel", ...
                "declaredType", "matlab.ui.control.Label", ...
                "allowedParentFactories", {{"uifigure"}}, "isRoot", false, ...
                "creationArguments", [], "properties", {{struct("group", "common"), ...
                struct("path", "Text", "metadata", struct("editor", "text", ...
                "validator", "none", "previewPolicy", "apply", "resetPolicy", "remove", ...
                "application", independent.application)), ...
                struct("group", "layout")}}, "capabilities", struct( ...
                "displayName", "Label", "category", "Common", ...
                "supportedStyles", {{"standard"}}, "defaultStyle", "standard", ...
                "declaredTypesByStyle", struct("standard", "matlab.ui.control.Label")), ...
                "styleOverrides", struct("standard", struct("addProperties", {{}}, ...
                "excludeProperties", {{}}, "overrides", struct())));
            testCase.writeJson(root, "components/uilabel.json", component);
        end

        function exception = verifyCatalogFailure(testCase, root)
            % verifyCatalogFailure Assert the common fail-closed catalog error identifier.
            arguments (Input)
                testCase (1, 1) ComponentCatalogLoaderTest
                root (1, 1) string
            end
            arguments (Output)
                exception (1, 1) MException
            end

            % Capture the exception so each test can verify its actionable context.
            try
                yamada.catalog.ComponentCatalogLoader.loadReference(root);
                testCase.assertFail("Expected catalog loading to fail.");
            catch exception
                testCase.verifyEqual(string(exception.identifier), ...
                    "yamada:ComponentCatalogLoader:InvalidCatalog");
            end
        end

        function value = readJson(~, root, relativePath)
            % readJson Read one temporary test catalog document.
            arguments (Input)
                ~
                root (1, 1) string
                relativePath (1, 1) string
            end
            arguments (Output)
                value (1, 1) struct
            end

            % Test documents are generated by writeJson and therefore must decode cleanly.
            value = jsondecode(fileread(fullfile(root, relativePath)));
        end

        function writeJson(~, root, relativePath, value)
            % writeJson Write one temporary catalog document as UTF-8 JSON.
            arguments (Input)
                ~
                root (1, 1) string
                relativePath (1, 1) string
                value
            end

            % Keep test-only I/O local to the temporary fixture root.
            filePath = fullfile(root, relativePath);
            fileId = fopen(filePath, "w", "n", "UTF-8");
            cleanup = onCleanup(@() fclose(fileId));
            fprintf(fileId, "%s", jsonencode(value, PrettyPrint=true));
            clear cleanup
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
