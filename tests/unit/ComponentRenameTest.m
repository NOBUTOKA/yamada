classdef (TestTags = {'fast', 'model', 'generation'}) ComponentRenameTest < matlab.unittest.TestCase
    % ComponentRenameTest Verify atomic component renaming and source preservation.
    %   These tests cover callback naming policy, member help, history, lexical
    %   references, and rejection of unresolved or conflicting names.

    methods (Test)
        % Guarantee: after a rename and its Undo, a reference written across a continuation shows the same expression as in the reopened source.
        % Failure mode: the expression takes over the continuation and its comment, so the Inspector shows source that a reopened document does not.
        function continuedReferenceReadsAsReopened(testCase)
            % continuedReferenceReadsAsReopened Compare a continued ContextMenu reference with a parse of the edited source.
            source = strjoin(["classdef ContinuedApp < handle", "properties", "UIFigure", "Menu", "Button", "end", "methods", ...
                "function app = ContinuedApp", "createComponents(app);", "end", "function createComponents(app)", ...
                "app.UIFigure = uifigure('Visible', 'off');", "app.Menu = uicontextmenu(app.UIFigure);", ...
                "app.Button = uibutton(app.UIFigure);", "app.Button.ContextMenu = app. ... note", "    Menu;", ...
                "end", "end", "end"], newline);
            document = yamada.source.AppSourceParser.parseText(source);
            shown = @(item) item.getComponentByName("Button").getProperty("ContextMenu").SourceExpression;
            opened = shown(document);
            document.renameComponent(document.getComponentByName("Menu").Id, "Actions");
            testCase.verifySubstring(document.CurrentText, "... note");
            testCase.verifyEqual(shown(document), shown(yamada.source.AppSourceParser.parseText(document.CurrentText)));
            document.undo();
            testCase.verifyEqual(shown(document), opened);
        end

        % Guarantee: only handlers proven to be default names follow a rename.
        % Failure mode: a custom or shared handler is renamed, breaking other bindings.
        function legacyGeneratedNamesMigrateOnlyDuringExplicitRename(testCase)
            % legacyGeneratedNamesMigrateOnlyDuringExplicitRename Preserve legacy source until a proven default method follows its owner.
            [document, button, registry] = ComponentRenameTest.newButton();
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(document, button.Id, "ButtonPushedFcn"));
            source = regexprep(document.CurrentText, '(?<!\w)ButtonPushed(?!\w)', "ButtonButtonPushed");
            parsed = yamada.source.AppSourceParser.parseText(source);
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(parsed), source);
            target = parsed.getComponentByName("Button");
            parsed.renameComponent(target.Id, "HogeButton");
            testCase.verifySubstring(parsed.CurrentText, "@app.HogeButtonPushed");
            testCase.verifySubstring(parsed.CurrentText, "function HogeButtonPushed(app, source, event)");
            parsed.undo();
            testCase.verifyEqual(parsed.CurrentText, source);
            parsed.redo();
            testCase.verifySubstring(parsed.CurrentText, "@app.HogeButtonPushed");
        end

        % Guarantee: a rename updates every static reference and default handler atomically, without touching literals.
        % Failure mode: a parent reference or help example keeps the old name, or a string literal containing the name is rewritten.
        function generatedCallbacksAndHistoryFollowTheName(testCase)
            % generatedCallbacksAndHistoryFollowTheName Rename the property and default handler atomically.
            [document, button, registry] = ComponentRenameTest.newButton();
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(document, button.Id, "ButtonPushedFcn"));
            document.markSaved();
            checkpoint = document.HistoryIndex;
            id = button.Id;
            captured = EditAssertions.capture(document);
            document.renameComponent(id, "RunButton");
            EditAssertions.verifySource(testCase, document);
            EditAssertions.verifyReplay(testCase, document, captured, EditAssertions.capture(document));
            testCase.verifyEqual(document.HistoryIndex, checkpoint + 1);
            testCase.verifyEqual(button.Id, id);
            testCase.verifySubstring(document.GeneratedText, "app.RunButton = uibutton(app.UIFigure)");
            testCase.verifySubstring(document.GeneratedText, "@app.RunButtonPushed");
            testCase.verifySubstring(document.GeneratedText, "% RunButtonPushed Handle");
            states = yamada.source.CallbackSourceAnalyzer.analyze(document, id);
            testCase.verifyEqual(states(string({states.Name}) == "ButtonPushedFcn").HandlerName, "RunButtonPushed");
            document.undo();
            testCase.verifyEqual(button.Name, "Button");
            testCase.verifyFalse(document.IsDirty);
            document.redo();
            testCase.verifyEqual(button.Name, "RunButton");
        end

        function parsedReferencesAndMemberHelpFollowWithoutChangingLiterals(testCase)
            % parsedReferencesAndMemberHelpFollowWithoutChangingLiterals Rewrite static uses and preserve literal text.
            [document, button, registry] = ComponentRenameTest.newButton();
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(document, button.Id, "ButtonPushedFcn"));
            source = yamada.source.NewAppGenerator().generate(document);
            generated = source;
            source = replace(source, "        Button matlab.ui.control.Button", ...
                "        %{" + newline + "        % Button - UI component handle." + newline + "        %}" + newline + ...
                "        Button matlab.ui.control.Button % Button trailing prose");
            source = replace(source, "% ButtonPushed Handle the ButtonPushedFcn callback.", ...
                "% ButtonPushed Handle the ButtonPushedFcn callback." + newline + ...
                "            %   Example: ButtonPushed(app, event); app.Button.Text = 'Run';");
            body = ["            x = app.Button.Position';"; ...
                "            y = app . Button.Text;"; ...
                "            a = 'app.Button'; b = ""app.Button"";"; ...
                "            % app.Button and ButtonPushed remain prose."; ...
                "            %{ "; "            app.Button is a block comment"; "            %}"; ...
                "            value = ""app.Button""'; after = app.Button.Text;"; ...
                "            continued = app. ..."; "                Button.Text;"; ...
                "            properties(app); Button = app.Button;"; ...
                "            Button.Text = 'Local alias';"; ...
                "            other.ButtonPushed = @(~, ~) [];"; ...
                "            other.ButtonPushed(app, event);"; ...
                "            other.app.Button.Text = 'Foreign';"; ...
                "            disp app.Button"; "            disp a""b"; "            quoted = app.Button.Text;"; ...
                "            v = x''; w = x.''; transposed = app.Button.Text;"; ...
                "            disp(1); %{"; "            inline = app.Button.Text;"; ...
                "            %{"; "            %{"; "            app.Button nested"; "            %}"; ...
                "            app.Button still nested"; "            %}"; ...
                "            %{"; "            %} app.Button still a comment"; "            app.Button after text"; "            %}"; ...
                "            properties char"; "            % Button stays prose after a command."; ...
                "            z = app.Button.Text;"];
            source = replace(source, "            % Add callback behavior here.", strjoin(body, newline));
            parsed = yamada.source.AppSourceParser.parseText(source);
            button = parsed.getComponentByName("Button");
            parsed.renameComponent(button.Id, "GoButton");
            result = parsed.GeneratedText;
            testCase.verifyEqual(parsed.OriginalText, source);
            % Property help is the run of percent lines before the declaration, block markers included.
            testCase.verifySubstring(result, "% GoButton - UI component handle.");
            testCase.verifySubstring(result, "GoButton matlab.ui.control.Button % Button trailing prose");
            testCase.verifySubstring(result, "% Button stays prose after a command.");
            testCase.verifySubstring(result, "x = app.GoButton.Position'");
            testCase.verifySubstring(result, "y = app . GoButton.Text");
            testCase.verifySubstring(result, "z = app.GoButton.Text");
            testCase.verifySubstring(result, "a = 'app.Button'; b = ""app.Button""");
            testCase.verifySubstring(result, "% app.Button and ButtonPushed remain prose.");
            testCase.verifySubstring(result, "app.Button is a block comment");
            testCase.verifySubstring(result, "after = app.GoButton.Text");
            testCase.verifySubstring(result, "                GoButton.Text;");
            testCase.verifySubstring(result, "properties(app); Button = app.GoButton;");
            testCase.verifySubstring(result, "Button.Text = 'Local alias';");
            testCase.verifySubstring(result, "other.ButtonPushed = @(~, ~) [];");
            testCase.verifySubstring(result, "other.ButtonPushed(app, event);");
            % An app that is itself a member of another object does not own the component.
            testCase.verifySubstring(result, "other.app.Button.Text = 'Foreign';");
            % Block comments open and close only on lines of their own, and they nest.
            testCase.verifySubstring(result, "inline = app.GoButton.Text;");
            % Command arguments are text, and neither they nor repeated transposes hide later references.
            testCase.verifySubstring(result, "disp app.Button");
            testCase.verifySubstring(result, "quoted = app.GoButton.Text;");
            testCase.verifySubstring(result, "transposed = app.GoButton.Text;");
            for comment = ["app.Button nested", "app.Button still nested", "%} app.Button still a comment", "app.Button after text"]
                testCase.verifySubstring(result, comment);
            end
            testCase.verifySubstring(result, "% GoButtonPushed Handle");
            testCase.verifySubstring(result, "%   Example: GoButtonPushed(app, event); app.GoButton.Text = 'Run';");
            parsed.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(parsed), source);
            % Without preceding help, the trailing comment of the line where a declaration starts first is its help.
            source = replace(generated, "        Button matlab.ui.control.Button", ...
                "        Button matlab.ui.control.Button % Button - Run button." + newline + ...
                "        Extra = ... % See Button here." + newline + "            1;");
            parsed = yamada.source.AppSourceParser.parseText(source);
            button = parsed.getComponentByName("Button");
            parsed.renameComponent(button.Id, "GoButton");
            testCase.verifySubstring(parsed.GeneratedText, "GoButton matlab.ui.control.Button % GoButton - Run button.");
            % A declaration continued to later lines takes the comment after the continuation on its first line.
            testCase.verifySubstring(parsed.GeneratedText, "Extra = ... % See GoButton here.");
        end

        function customAndSharedCallbackNamesRemainUnchanged(testCase)
            % customAndSharedCallbackNamesRemainUnchanged Preserve intentional handler identities.
            % Guarantee and failure mode: shared with legacyGeneratedNamesMigrateOnlyDuringExplicitRename.
            [document, button, registry] = ComponentRenameTest.newButton();
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(document, button.Id, "ButtonPushedFcn"));
            source = yamada.source.NewAppGenerator().generate(document);
            custom = replace(source, "ButtonPushed", "performAction");
            parsed = yamada.source.AppSourceParser.parseText(custom);
            button = parsed.getComponentByName("Button");
            parsed.renameComponent(button.Id, "GoButton");
            testCase.verifySubstring(parsed.GeneratedText, "@app.performAction");
            testCase.verifySubstring(parsed.GeneratedText, "% performAction Handle");
            shared = replace(source, "app.UIFigure.Position =", ...
                "app.UIFigure.CloseRequestFcn = @app.ButtonPushed;" + newline + "            app.UIFigure.Position =");
            parsed = yamada.source.AppSourceParser.parseText(shared);
            button = parsed.getComponentByName("Button");
            parsed.renameComponent(button.Id, "GoButton");
            testCase.verifySubstring(parsed.GeneratedText, "@app.ButtonPushed");
            testCase.verifySubstring(parsed.GeneratedText, "function ButtonPushed");
            shadowed = replace(source, "            % Add callback behavior here.", ...
                "            ButtonPushed = 1; data = who('ButtonPushed');");
            parsed = yamada.source.AppSourceParser.parseText(shadowed);
            button = parsed.getComponentByName("Button");
            parsed.renameComponent(button.Id, "GoButton");
            testCase.verifySubstring(parsed.GeneratedText, "@app.ButtonPushed");
            testCase.verifySubstring(parsed.GeneratedText, "ButtonPushed = 1; data = who('ButtonPushed');");
            % A use that ends a statement is not a direct call by the parentheses on the next line.
            separated = replace(source, "            % Add callback behavior here.", ...
                "            ButtonPushed" + newline + "            (app);");
            parsed = yamada.source.AppSourceParser.parseText(separated);
            button = parsed.getComponentByName("Button");
            parsed.renameComponent(button.Id, "GoButton");
            testCase.verifySubstring(parsed.GeneratedText, "@app.ButtonPushed");
            % A call that passes a component instead of the app is another use of the name.
            passed = replace(source, "            % Add callback behavior here.", "            ButtonPushed(app.Button);");
            parsed = yamada.source.AppSourceParser.parseText(passed);
            button = parsed.getComponentByName("Button");
            parsed.renameComponent(button.Id, "GoButton");
            testCase.verifySubstring(parsed.GeneratedText, "@app.ButtonPushed");
            testCase.verifySubstring(parsed.GeneratedText, "ButtonPushed(app.GoButton);");
            % Continued text keeps the call in one statement.
            continued = replace(source, "            % Add callback behavior here.", ...
                "            ButtonPushed ..." + newline + "                (app);");
            parsed = yamada.source.AppSourceParser.parseText(continued);
            button = parsed.getComponentByName("Button");
            parsed.renameComponent(button.Id, "GoButton");
            testCase.verifySubstring(parsed.GeneratedText, "GoButtonPushed ..." + newline + "                (app);");
            % An output named like the handler in another method's header is not the handler's declaration;
            % with no other use in that method, nothing else blocks the rename.
            output = replace(source, "            % Add callback behavior here.", "            % Add callback behavior here." + newline + ...
                "        end" + newline + newline + "        function ButtonPushed = unrelated(app)" + newline + ...
                "            % unrelated Declare an output under the handler's name.");
            parsed = yamada.source.AppSourceParser.parseText(output);
            button = parsed.getComponentByName("Button");
            parsed.renameComponent(button.Id, "GoButton");
            testCase.verifySubstring(parsed.GeneratedText, "@app.ButtonPushed");
            testCase.verifySubstring(parsed.GeneratedText, "function ButtonPushed = unrelated(app)");
            % A local function after the class is another function, even under the handler's name and
            % with app as its first argument, which its header declares rather than passes.
            lines = splitlines(source);
            last = find(strtrim(lines) == "end", 1, "last");
            for argument = ["value", "app"]
                local = strjoin([lines(1:last); ""; "function ButtonPushed(" + argument + ")"; ...
                    "% ButtonPushed Show a value."; "disp(" + argument + ")"; "end"; lines(last + 1:end)], newline);
                parsed = yamada.source.AppSourceParser.parseText(local);
                button = parsed.getComponentByName("Button");
                parsed.renameComponent(button.Id, "GoButton");
                testCase.verifySubstring(parsed.GeneratedText, "@app.ButtonPushed");
                testCase.verifySubstring(parsed.GeneratedText, "function ButtonPushed(" + argument + ")");
            end
        end

        % Guarantee: a rename rewrites a body attached to its header and keeps its mark.
        % Failure mode: rewriting a statement drops its attached mark, so a later local rescan reads it as a command.
        function attachedBodiesFollowTheRename(testCase)
            % attachedBodiesFollowTheRename Rename a component used in an attached body and compare with a fresh scan.
            [document, button] = ComponentRenameTest.newButton();
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(document, button.Id, "ButtonPushedFcn"));
            source = yamada.source.NewAppGenerator().generate(document);
            source = replace(source, "            % Add callback behavior here.", strjoin([ ...
                "            if(true)app.Button.Tag = ""a""; end", ...
                "            app.Button.Text = ""Go"";"], newline));
            parsed = yamada.source.AppSourceParser.parseText(source);
            button = parsed.getComponentByName("Button");
            parsed.renameComponent(button.Id, "GoButton");
            testCase.verifySubstring(parsed.GeneratedText, "if(true)app.GoButton.Tag = ""a""; end");
            testCase.verifySubstring(parsed.GeneratedText, "app.GoButton.Text = ""Go"";");
            actual = parsed.maintainedStatements();
            expected = yamada.source.SourceAnalysis(parsed.CurrentText).Statements;
            testCase.verifyEqual([actual.Text], [expected.Text]);
            testCase.verifyEqual([actual.Attached], [expected.Attached]);
            testCase.verifyEqual(nnz([actual.Attached] & [actual.Text] == "app.GoButton.Tag = ""a"""), 1);
        end

        % Guarantee: renames that would collide or that cannot be resolved statically are rejected without change.
        % Failure mode: a rename shadows a user member, misses a dynamic reference, or reuses a name still mapped in history.
        function rejectionLeavesAllStateUnchanged(testCase)
            % rejectionLeavesAllStateUnchanged Reject invalid, inherited and duplicate member names atomically.
            [document, button, registry] = ComponentRenameTest.newButton();
            before = document.History;
            captured = EditAssertions.capture(document);
            for name = ["bad name", "1Button", "end", "UIFigure", document.ClassName, "delete", "createComponents"]
                try
                    document.renameComponent(button.Id, name);
                    testCase.verifyFail("Accepted invalid or conflicting name: " + name);
                catch exception
                    testCase.verifyTrue(startsWith(string(exception.identifier), "yamada:DocumentModel:"));
                end
                testCase.verifyEqual(button.Name, "Button");
                testCase.verifyEqual(document.History, before);
            end
            EditAssertions.verifyUnchanged(testCase, document, captured);
            document.renameComponent(button.Id, "Button");
            testCase.verifyEqual(document.History, before);
            EditAssertions.verifyUnchanged(testCase, document, captured);
        end

        % Guarantee: a rename to an undeclared name whose settings, children, or axes calls it would take over is refused as a name collision.
        % Failure mode: the user sees an internal classification error, or the component silently gains settings another name was written for.
        function namesConfiguredWithoutAComponentAreRefused(testCase)
            % namesConfiguredWithoutAComponentAreRefused Refuse to take over source written for an undeclared name.
            for statement = ["app.Ghost.Title = 'g';", "app.Kid = uilabel(app.Ghost);", "title(app.Ghost, 'g');"]
                factory = "uipanel"; if startsWith(statement, "title"), factory = "uiaxes"; end
                document = ComponentRenameTest.withUndeclaredName(factory, statement);
                captured = EditAssertions.capture(document);
                testCase.verifyError(@() document.renameComponent(document.getComponentByName("Owner").Id, "Ghost"), ...
                    "yamada:DocumentModel:ComponentNameCollision", statement);
                EditAssertions.verifyUnchanged(testCase, document, captured);
            end
        end

        % Guarantee: after Undo of a rename to a name the source already used, a later edit writes what it writes without the rename.
        % Failure mode: Undo attributes the statements of the undeclared name to the component, so an inserted setting loses its separation from them.
        function undoneRenameLeavesUndeclaredNamesUnattributed(testCase)
            % undoneRenameLeavesUndeclaredNamesUnattributed Compare one edit after a rename and Undo with the same edit alone.
            texts = strings(1, 2);
            for renamed = [false true]
                document = ComponentRenameTest.withUndeclaredName("uipanel", "set(app.Ghost, 'Title', 'g');");
                owner = document.getComponentByName("Owner").Id;
                if renamed
                    document.renameComponent(owner, "Ghost");
                    document.undo();
                end
                document.commitPropertyChanges(owner, struct("Path", "Title", "Value", 't'));
                EditAssertions.verifySource(testCase, document);
                texts(renamed + 1) = document.CurrentText;
            end
            testCase.verifyEqual(texts(2), texts(1));
        end

        % Guarantee: a rename updates static references written across a continuation and leaves dynamic access and aliases as written.
        % Failure mode: a rename is refused because dynamic code exists elsewhere, or it drops a continuation comment or rewrites a dynamic spelling.
        function dynamicDispatchAndAliasesKeepTheirText(testCase)
            % dynamicDispatchAndAliasesKeepTheirText Rename only static references and keep every other spelling.
            [document, ~, registry] = ComponentRenameTest.newButton();
            source = yamada.source.NewAppGenerator().generate(document);
            kept = ["app.('Button').Text = 'x';", "alias = app;", "eval('app.Button.Text');", ...
                "state.owner = app;", "x.Button.Text = 'y';", "other.app.Button = 1;", "other. app.Button = 2;", ...
                "other. ... member" + newline + "                app.Button = 3;"];
            continued = ["y = app ..." + newline + "                .Button;", "z = app. ... keep" + newline + "                Button;"];
            % A dot that ends a number or a transpose leaves app as the object itself.
            other = ["v = [1. app.Button.Position];", "w = [1." + newline + "                app.Button.Position];", ...
                "t = [x.' app.Button.Position];"];
            lines = "            " + [kept continued other] + newline;
            text = replace(source, "            app.Button.Position", join(lines, "") + "            app.Button.Position");
            parsed = yamada.source.AppSourceParser.parseText(text);
            button = parsed.getComponentByName("Button");
            parsed.renameComponent(button.Id, "GoButton");
            testCase.verifyEqual(button.Name, "GoButton");
            for statement = kept
                testCase.verifySubstring(parsed.CurrentText, statement);
            end
            testCase.verifySubstring(parsed.CurrentText, "y = app ..." + newline + "                .GoButton;");
            testCase.verifySubstring(parsed.CurrentText, "z = app. ... keep" + newline + "                GoButton;");
            for statement = other
                testCase.verifySubstring(parsed.CurrentText, replace(statement, "app.Button", "app.GoButton"));
            end
        end

        function repeatedRenamesAndCallbackEditsKeepTheirOriginalAnchors(testCase)
            % repeatedRenamesAndCallbackEditsKeepTheirOriginalAnchors Compose renames with parsed callback disconnection and replacement.
            % Guarantee and failure mode: shared with generatedCallbacksAndHistoryFollowTheName.
            [document, button, registry] = ComponentRenameTest.newButton();
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(document, button.Id, "ButtonPushedFcn"));
            source = yamada.source.NewAppGenerator().generate(document);
            parsed = yamada.source.AppSourceParser.parseText(source);
            button = parsed.getComponentByName("Button");
            parsed.renameComponent(button.Id, "GoButton");
            parsed.renameComponent(button.Id, "RunButton");
            testCase.verifySubstring(parsed.GeneratedText, "% RunButtonPushed Handle");
            parsed.applyCallbackAction(button.Id, "ButtonPushedFcn", "Disconnect");
            testCase.verifyFalse(contains(parsed.GeneratedText, "@app.RunButtonPushed"));
            testCase.verifySubstring(parsed.GeneratedText, "function RunButtonPushed");
            parsed.undo();
            testCase.verifySubstring(yamada.source.RoundTripGenerator().generate(parsed), "@app.RunButtonPushed");
            parsed.applyCallbackAction(button.Id, "ButtonPushedFcn", "Disconnect");
            parsed.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(parsed, button.Id, "ButtonPushedFcn"));
            testCase.verifySubstring(parsed.GeneratedText, "@app.RunButtonPushed_2");
            parsed.renameComponent(button.Id, "ExecuteButton");
            testCase.verifySubstring(parsed.GeneratedText, "% ExecuteButtonPushed_2 Handle");
        end

        function parentReferencesAndLaterPropertyEditsUseCurrentNames(testCase)
            % parentReferencesAndLaterPropertyEditsUseCurrentNames Preserve parent links and combine literal edits with source renaming.
            [document, ~, registry] = ComponentRenameTest.newButton();
            source = yamada.source.NewAppGenerator().generate(document);
            parsed = yamada.source.AppSourceParser.parseText(source);
            root = parsed.getComponent(parsed.RootComponentId);
            parsed.renameComponent(root.Id, "MainWindow");
            testCase.verifySubstring(parsed.GeneratedText, "uibutton(app.MainWindow)");
            testCase.verifySubstring(parsed.GeneratedText, "addlistener(app.MainWindow, ""ObjectBeingDestroyed"", @app.figureDeleted)");
            testCase.verifySubstring(parsed.GeneratedText, "delete(app.MainWindow)");
            button = parsed.getComponentByName("Button");
            parsed.renameComponent(button.Id, "RunButton");
            parsed.setProperty(button.Id, struct("Path", "Text", "Value", {"Run"}));
            result = yamada.source.RoundTripGenerator().generate(parsed);
            testCase.verifySubstring(result, "app.RunButton.Text = ""Run""");
            testCase.verifyEqual(button.ParentId, root.Id);
        end

        function existingUserMembersAndHandlerCollisionsAreRespected(testCase)
            % existingUserMembersAndHandlerCollisionsAreRespected Reserve other class members and suffix generated handlers.
            % Guarantee and failure mode: shared with rejectionLeavesAllStateUnchanged.
            [document, button, registry] = ComponentRenameTest.newButton();
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(document, button.Id, "ButtonPushedFcn"));
            source = yamada.source.NewAppGenerator().generate(document);
            canonicalSource = source;
            source = replace(source, "    properties (Access = private)", ...
                "    properties (Access = private)" + newline + "        UserData double" + newline + "        RunButtonPushed double");
            parsed = yamada.source.AppSourceParser.parseText(source);
            button = parsed.getComponentByName("Button");
            testCase.verifyError(@() parsed.renameComponent(button.Id, "UserData"), "yamada:DocumentModel:ComponentNameCollision");
            parsed.renameComponent(button.Id, "RunButton");
            testCase.verifySubstring(parsed.GeneratedText, "@app.RunButtonPushed_2");
            testCase.verifySubstring(parsed.GeneratedText, "% RunButtonPushed_2 Handle");
            % A Save As identity can differ from the preserved source snapshot.
            parsed = yamada.source.AppSourceParser.parseText(canonicalSource);
            parsed.ClassName = "RunButtonPushed";
            button = parsed.getComponentByName("Button");
            parsed.renameComponent(button.Id, "RunButton");
            testCase.verifySubstring(parsed.GeneratedText, "@app.RunButtonPushed_2");
        end

        function insertionCannotReuseHistoricalSourceNames(testCase)
            % insertionCannotReuseHistoricalSourceNames Keep new components outside existing rename mappings.
            [document, button, registry] = ComponentRenameTest.newButton();
            document.renameComponent(button.Id, "RunButton");
            second = document.insertComponent("uibutton", document.RootComponentId);
            testCase.verifyEqual(second.Name, "Button2");
            source = yamada.source.RoundTripGenerator().generate(document);
            parsed = yamada.source.AppSourceParser.parseText(source);
            testCase.verifyNotEmpty(parsed.getComponentByName("RunButton"));
            testCase.verifyNotEmpty(parsed.getComponentByName("Button2"));
        end

        function defaultHandlerCallsAndHelpExamplesFollowTheRename(testCase)
            % defaultHandlerCallsAndHelpExamplesFollowTheRename Rename static method calls alongside an exclusive default binding.
            % Guarantee and failure mode: shared with generatedCallbacksAndHistoryFollowTheName.
            [document, button, registry] = ComponentRenameTest.newButton();
            document.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(document, button.Id, "ButtonPushedFcn"));
            source = yamada.source.NewAppGenerator().generate(document);
            source = replace(source, "            % Add callback behavior here.", ...
                "            ButtonPushed(app, event);");
            parsed = yamada.source.AppSourceParser.parseText(source);
            button = parsed.getComponentByName("Button");
            parsed.renameComponent(button.Id, "RunButton");
            testCase.verifySubstring(parsed.GeneratedText, "RunButtonPushed(app, event);");
            testCase.verifySubstring(parsed.GeneratedText, "% RunButtonPushed Handle");
        end

        % Guarantee: every declaration of every class-level properties block is a reserved member, and a sized typed declaration binds to its creation.
        % Failure mode: a rename reuses the second name of "A, B", a Constant property, a property declared after a method written as function[out]=name, or one whose validator holds a quoted bracket after a space, or a declaration with a size is reported as missing.
        function membersOfEveryPropertyBlockAreReserved(testCase)
            % membersOfEveryPropertyBlockAreReserved Reject names declared after commas and in Constant blocks.
            [document, ~, ~] = ComponentRenameTest.newButton();
            source = yamada.source.NewAppGenerator().generate(document);
            source = regexprep(source, '(\r?\n)(\s*)Button matlab\.ui\.control\.Button', ...
                '$1$2Button (1,1) matlab.ui.control.Button$1$2First, Second');
            source = regexprep(source, '(\r?\n)end(\s*)$', ['$1    methods (Access = private)$1        function[out]=probe(app)' ...
                '$1            out = app;$1        end$1    end$1    properties (Constant)$1        Limit = 3$1    end' ...
                '$1    properties$1        Reserved {mustBeMember(Reserved, [''a'' ''(''])} = ''a''$1    end$1end$2']);
            parsed = yamada.source.AppSourceParser.parseText(source);
            button = parsed.getComponentByName("Button");
            testCase.verifyNotEmpty(button.SourceSpans.Declaration);
            testCase.verifyEqual(button.DeclaredType, "matlab.ui.control.Button");
            testCase.verifyEmpty(parsed.Diagnostics(string({parsed.Diagnostics.Code}) == "missing-component-declaration"));
            for name = ["Second", "Limit", "Reserved"]
                testCase.verifyError(@() parsed.renameComponent(button.Id, name), "yamada:DocumentModel:ComponentNameCollision");
            end
            parsed.renameComponent(button.Id, "RunButton");
            testCase.verifySubstring(parsed.CurrentText, "RunButton (1,1) matlab.ui.control.Button");
        end

        % Guarantee: a declaration in a Dependent block is not a component slot, even when an attribute value holds a quoted bracket after a space.
        % Failure mode: a bracket inside quoted text hides the Dependent attribute and the creation claims the declaration.
        function dependentBlocksDoNotDeclareComponents(testCase)
            % dependentBlocksDoNotDeclareComponents Leave a creation unbound to a Dependent declaration.
            [document, ~, ~] = ComponentRenameTest.newButton();
            source = yamada.source.NewAppGenerator().generate(document);
            source = regexprep(source, '\r?\n\s*Button matlab\.ui\.control\.Button', '');
            source = regexprep(source, '(\r?\n)end(\s*)$', ['$1    properties (Hidden = strcmp([''a'' ''(''], ''x''), Dependent)' ...
                '$1        Button matlab.ui.control.Button$1    end$1end$2']);
            parsed = yamada.source.AppSourceParser.parseText(source);
            testCase.verifyEmpty(parsed.getComponentByName("Button").SourceSpans.Declaration);
            testCase.verifyTrue(any(string({parsed.Diagnostics.Code}) == "missing-component-declaration"));
        end

        % Guarantee: a creation binds to its untyped declaration, which a rename, reopening, and Delete with Undo keep untyped.
        % Failure mode: an untyped component cannot be renamed, the declaration gains a type, or an ordinary property or a method-local properties(app) call changes.
        function untypedDeclarationsFollowTheComponent(testCase)
            % untypedDeclarationsFollowTheComponent Rename, reopen, delete, and restore a component declared by name only.
            [document, ~, ~] = ComponentRenameTest.newButton();
            source = yamada.source.NewAppGenerator().generate(document);
            source = regexprep(source, '(\r?\n)(\s*)Button matlab\.ui\.control\.Button', '$1$2Button$1$2Count');
            source = regexprep(source, '(\r?\n)end(\s*)$', ['$1    methods (Access = private)$1        function listMembers(app)' ...
                '$1            properties(app)$1        end$1    end$1end$2']);
            parsed = yamada.source.AppSourceParser.parseText(source);
            button = parsed.getComponentByName("Button");
            testCase.verifyEqual(button.DeclaredType, "matlab.ui.control.Button");
            testCase.verifyEmpty(parsed.getComponentByName("Count"));
            testCase.verifyEmpty(parsed.Diagnostics(string({parsed.Diagnostics.Code}) == "missing-component-declaration"));

            % Rename and reopen: only the name changes and the creation still binds.
            parsed.renameComponent(button.Id, "RunButton");
            untyped = @(name) ['(\r?\n)\s*' name '\r?\n\s*Count\r?\n'];
            testCase.verifyMatches(parsed.CurrentText, untyped('RunButton'));
            testCase.verifySubstring(parsed.CurrentText, "            properties(app)");
            reopened = yamada.source.AppSourceParser.parseText(parsed.CurrentText);
            testCase.verifyNotEmpty(reopened.getComponentByName("RunButton").SourceSpans.Declaration);

            % Delete and Undo restore the untyped declaration bound to the same component.
            parsed.removeSubtree(button.Id);
            parsed.undo();
            restored = parsed.getComponentByName("RunButton");
            testCase.verifyNotEmpty(restored.SourceSpans.Declaration);
            parsed.renameComponent(restored.Id, "GoButton");
            testCase.verifyMatches(parsed.CurrentText, untyped('GoButton'));
        end

        % Guarantee: a name declared twice in the class binds to neither declaration, even when only one of them has a default.
        % Failure mode: the creation claims the declaration without a default although the name is not unique.
        function repeatedDeclarationsBindToNeither(testCase)
            % repeatedDeclarationsBindToNeither Leave a creation unbound when its name is declared twice.
            [document, ~, ~] = ComponentRenameTest.newButton();
            source = yamada.source.NewAppGenerator().generate(document);
            source = regexprep(source, '(\r?\n)(\s*)Button matlab\.ui\.control\.Button', '$1$2Button$1$2Button = []');
            parsed = yamada.source.AppSourceParser.parseText(source);
            testCase.verifyEmpty(parsed.getComponentByName("Button").SourceSpans.Declaration);
            testCase.verifyTrue(any(string({parsed.Diagnostics.Code}) == "missing-component-declaration"));
        end

        % Guarantee: two creations of one untyped name keep the duplicate-name error even when their factories differ.
        % Failure mode: one creation silently claims the declaration and the other becomes editable.
        function duplicateCreationsOfAnUntypedNameStayBlocked(testCase)
            % duplicateCreationsOfAnUntypedNameStayBlocked Report both records and refuse a rename.
            [document, ~, ~] = ComponentRenameTest.newButton();
            source = yamada.source.NewAppGenerator().generate(document);
            source = regexprep(source, '(\r?\n)(\s*)Button matlab\.ui\.control\.Button', '$1$2Button');
            source = regexprep(source, '(\r?\n)(\s*)(app\.Button = uibutton\(app\.UIFigure\);)', '$1$2$3$1$2app.Button = uilabel(app.UIFigure);');
            parsed = yamada.source.AppSourceParser.parseText(source);
            records = parsed.Components(string({parsed.Components.Name}) == "Button");
            testCase.verifyEqual(sort(string({records.DeclaredType})), ["matlab.ui.control.Button", "matlab.ui.control.Label"]);
            diagnostics = yamada.validation.ModelValidator.validate(parsed);
            testCase.verifyTrue(any(string({diagnostics.Code}) == "duplicate-component-name"));
            testCase.verifyError(@() parsed.renameComponent(records(1).Id, "RunButton"), "yamada:DocumentModel:UnsafeComponentRename");
        end
    end

    methods (Static, Access = private)
        function document = withUndeclaredName(factory, statement)
            % withUndeclaredName Parse an app that creates Owner and then runs a statement on the undeclared name Ghost.
            arguments (Input)
                factory (1, 1) string
                statement (1, 1) string
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
            end
            document = yamada.source.AppSourceParser.parseText(strjoin(["classdef GhostApp < handle", "    properties", ...
                "        UIFigure", "        Owner", "        Kid", "    end", "    methods", ...
                "        function app = GhostApp", "            createComponents(app);", "        end", ...
                "        function createComponents(app)", "            app.UIFigure = uifigure('Visible', 'off');", ...
                "            app.Owner = " + factory + "(app.UIFigure);", "            " + statement, ...
                "        end", "    end", "end", ""], newline));
        end

        function [document, button, registry] = newButton()
            % newButton Create a small new document with one editable button.
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                button (1, 1) yamada.model.ComponentRecord
                registry (1, 1) yamada.model.ComponentRegistry
            end

            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("RenameApp");
            button = document.insertComponent("uibutton", document.RootComponentId);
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
