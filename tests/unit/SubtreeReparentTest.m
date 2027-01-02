classdef (TestTags = {'fast', 'model', 'generation', 'gridOverlay'}) SubtreeReparentTest < matlab.unittest.TestCase
    % SubtreeReparentTest Verify identity-preserving atomic subtree parent changes.
    %   Tests cover layout conversion, source relocation and history restoration.

    properties (TestParameter)
        % Existing - Where the destination's existing children are created relative to the moved root.
        Existing = {"before", "between", "after"}
        % Blocker - Whether a sibling of the later destination is created between the moved root and it.
        Blocker = {"none", "sibling"}
        % Split - Which descendants the source creates before the later destination.
        Split = {"rootOnly", "rootAndFirstChild"}
        % ValueRead - Which statement reads a component whose write the later destination's forward move reorders with it.
        ValueRead = {"destinationReadsWrittenParent", "statementReadsDestination"}
        % Creation - Which component created before the later destination its own setting names.
        Creation = {"laterComponent", "root"}
        % Destination - Where the new parent is created, which decides how the move relocates the root.
        Destination = {"before", "after", "afterSibling", "beforeWithLaterChild"}
        % Selection - Which children the old parent keeps when the child it selects leaves.
        Selection = {"previousTab", "onlyTab", "onlyTabSelectedLast", "previousButton"}
    end

    methods (Test)
        % Guarantee: a move into an already initialized parent keeps every statement in place, and the model
        % lists the destination's children in the order the source creates them.
        % Failure mode: the model appends the root while the source still creates it before an existing child,
        % so the reopened app orders the children differently, or the move rewrites other statements.
        function initializedDestinationKeepsStatementsInPlace(testCase, Existing)
            % initializedDestinationKeepsStatementsInPlace Retarget only the parent argument of the moved root.
            labels = ["app.First = uilabel(app.Dest);"; "app.First.Position = [1 1 50 20];"; ...
                "app.Second = uilabel(app.Dest);"; "app.Second.Position = [60 1 50 20];"];
            moved = ["app.Source = uipanel(app.UIFigure);"; "app.Source.Position = [401 1 300 300];"; ...
                "app.Moved = uipanel(app.Source);"; "app.Moved.Position = [5 6 120 90];"; ...
                "app.Leaf = uibutton(app.Moved);"; "app.Leaf.Position = [7 8 30 20];"];
            switch Existing
                case "before", body = [moved; labels]; expected = ["Moved" "First" "Second"];
                case "between", body = [labels(1:2); moved; labels(3:4)]; expected = ["First" "Moved" "Second"];
                case "after", body = [labels; moved]; expected = ["First" "Second" "Moved"];
            end
            [document, source] = SubtreeReparentTest.parseBody( ...
                ["app.Dest = uipanel(app.UIFigure);"; "app.Dest.Position = [1 1 400 300];"; body]);
            root = document.getComponentByName("Moved");
            destination = document.getComponentByName("Dest");
            captured = EditAssertions.capture(document);
            document.reparentSubtree(root.Id, destination.Id);
            EditAssertions.verifySource(testCase, document);
            EditAssertions.verifyReplay(testCase, document, captured, EditAssertions.capture(document));
            names = arrayfun(@(id) string(document.getComponent(id).Name), destination.Children);
            testCase.verifyEqual(names, expected);
            % Only the root's creation names a different parent; every other line stays where it was.
            before = splitlines(source); after = splitlines(document.CurrentText);
            testCase.assertSize(after, size(before));
            changed = find(before ~= after);
            testCase.verifySize(changed, [1 1]);
            testCase.verifyTrue(startsWith(strtrim(after(changed)), "app.Moved = uipanel("));
            moved = document.CurrentText;
            document.undo(); testCase.verifyEqual(document.CurrentText, source);
            document.redo(); testCase.verifyEqual(document.CurrentText, moved);
        end

        % Guarantee: a move into a parent created later moves that parent's own initialization ahead of the root and
        % keeps every other statement in place, unless the parent would overtake a sibling; then the subtree moves after it.
        % Failure mode: the parent overtakes a sibling and the reopened app orders the siblings differently, or the
        % moved parent's statements run in another order.
        function laterDestinationMovesForwardUnlessItOvertakesASibling(testCase, Blocker)
            % laterDestinationMovesForwardUnlessItOvertakesASibling Choose between moving the parent and moving the subtree.
            body = ["app.Source = uipanel(app.UIFigure);"; "app.Source.Position = [1 1 300 300];"; ...
                "app.Moved = uipanel(app.Source);"; "app.Moved.Position = [5 6 120 90];"; ...
                "app.Leaf = uibutton(app.Moved);"; "app.Leaf.Position = [7 8 30 20];"];
            siblings = ["Source" "Dest"];
            if Blocker == "sibling"
                body = [body; "app.Other = uipanel(app.UIFigure);"; "app.Other.Position = [301 301 50 50];"];
                siblings = ["Source" "Other" "Dest"];
            end
            [document, source] = SubtreeReparentTest.parseBody([body; ...
                "app.Dest = uipanel(app.UIFigure);"; "app.Dest.Title = 'Destination';"; "app.Dest.Position = [401 1 300 300];"]);
            root = document.getComponentByName("Moved");
            destination = document.getComponentByName("Dest");
            captured = EditAssertions.capture(document);
            document.reparentSubtree(root.Id, destination.Id);
            EditAssertions.verifySource(testCase, document);
            EditAssertions.verifyReplay(testCase, document, captured, EditAssertions.capture(document));
            figure = document.getComponent(document.RootComponentId);
            testCase.verifyEqual(arrayfun(@(id) string(document.getComponent(id).Name), figure.Children), siblings);
            % Source order decides creation order: the destination still follows its siblings and precedes the root.
            lines = strtrim(splitlines(document.CurrentText));
            at = @(text) find(lines == text, 1);
            testCase.verifyLessThan(at("app.Source = uipanel(app.UIFigure);"), at("app.Dest = uipanel(app.UIFigure);"));
            testCase.verifyLessThan(at("app.Dest = uipanel(app.UIFigure);"), at("app.Dest.Title = 'Destination';"));
            testCase.verifyLessThan(at("app.Dest.Title = 'Destination';"), at("app.Dest.Position = [401 1 300 300];"));
            testCase.verifyLessThan(at("app.Dest.Position = [401 1 300 300];"), at("app.Moved = uipanel(app.Dest);"));
            testCase.verifyLessThan(at("app.Moved = uipanel(app.Dest);"), at("app.Leaf = uibutton(app.Moved);"));
            if Blocker == "sibling"
                testCase.verifyLessThan(at("app.Other = uipanel(app.UIFigure);"), at("app.Dest = uipanel(app.UIFigure);"));
            else
                % The destination's statements land right before the root, which stays inside the old block.
                testCase.verifyEqual(at("app.Dest = uipanel(app.UIFigure);"), at("app.Source.Position = [1 1 300 300];") + 1);
                testCase.verifyEqual(at("app.Moved = uipanel(app.Dest);"), at("app.Dest.Position = [401 1 300 300];") + 1);
                testCase.verifyEqual(numel(lines), numel(splitlines(source)));
            end
            moved = document.CurrentText;
            document.undo(); testCase.verifyEqual(document.CurrentText, source);
            document.redo(); testCase.verifyEqual(document.CurrentText, moved);
        end

        % Guarantee: naming a component that another statement writes, or reading a value through an expression,
        % does not stop the later destination from moving forward, and every statement keeps its text.
        % Failure mode: the move falls back to moving more of the subtree only to keep when a statement reads a
        % value, which yamada does not guarantee, or it rewrites the statement.
        function laterDestinationMovesForwardPastValueReads(testCase, ValueRead)
            % laterDestinationMovesForwardPastValueReads Move a later destination forward whatever its expressions read.
            body = ["app.Source = uipanel(app.UIFigure);"; "app.Source.Position = [1 1 300 300];"; ...
                "app.Moved = uibutton(app.Source);"; "app.Moved.Position = [10 20 130 35];"];
            switch ValueRead
                case "destinationReadsWrittenParent"
                    body = [body; "app.UIFigure.Name = 'new';"; "app.Dest = uipanel(app.UIFigure);"; ...
                        "app.Dest.Title = app.UIFigure.Name;"];
                    overtaken = "app.UIFigure.Name = 'new';";
                case "statementReadsDestination"
                    body = [body; "app.Dest = uipanel(app.UIFigure);"; "app.Source.Title = app.Dest.Title;"; ...
                        "app.Dest.Title = 'new';"];
                    overtaken = "app.Source.Title = app.Dest.Title;";
            end
            [document, source] = SubtreeReparentTest.parseBody(body);
            captured = EditAssertions.capture(document);
            document.reparentSubtree(document.getComponentByName("Moved").Id, document.getComponentByName("Dest").Id);
            EditAssertions.verifySource(testCase, document);
            EditAssertions.verifyReplay(testCase, document, captured, EditAssertions.capture(document));
            % The destination's statements land right before the root, which keeps its own lines before the
            % statement the destination overtook; moving the root after the destination would put it last.
            lines = strtrim(splitlines(document.CurrentText));
            at = @(text) find(lines == text);
            testCase.verifyEqual(numel(lines), numel(splitlines(source)));
            testCase.verifyEqual(at("app.Dest = uipanel(app.UIFigure);"), at("app.Source.Position = [1 1 300 300];") + 1);
            testCase.verifyEqual(at("app.Moved.Position = [10 20 130 35];"), at("app.Moved = uibutton(app.Dest);") + 1);
            testCase.verifySize(at(overtaken), [1 1]);
            testCase.verifyGreaterThan(at(overtaken), at("app.Moved.Position = [10 20 130 35];"));
            moved = document.CurrentText;
            document.undo(); testCase.verifyEqual(document.CurrentText, source);
            document.redo(); testCase.verifyEqual(document.CurrentText, moved);
        end

        % Guarantee: a move never makes a statement name a component before the statement that creates it; a later
        % destination naming a component created after the root moves the subtree after itself instead, and one
        % naming the root refuses the move.
        % Failure mode: the destination's setting moves ahead of the creation of the component it names, so the
        % saved app fails while initializing, or a refused move changes the document or its history.
        function laterDestinationNeverNamesComponentBeforeCreation(testCase, Creation)
            % laterDestinationNeverNamesComponentBeforeCreation Keep each named component created before its use.
            body = ["app.Source = uipanel(app.UIFigure);"; "app.Source.Position = [1 1 300 300];"; ...
                "app.Moved = uibutton(app.Source);"; "app.Moved.Position = [10 20 130 35];"];
            switch Creation
                case "laterComponent"
                    body = [body; "app.Note = uilabel(app.Source);"; "app.Dest = uipanel(app.UIFigure);"; ...
                        "app.Dest.Title = app.Note.Text;"];
                case "root"
                    body = [body; "app.Dest = uipanel(app.UIFigure);"; "app.Dest.Title = app.Moved.Text;"];
            end
            [document, source] = SubtreeReparentTest.parseBody(body);
            root = document.getComponentByName("Moved");
            destination = document.getComponentByName("Dest");
            captured = EditAssertions.capture(document);
            if Creation == "root"
                history = document.HistoryIndex;
                testCase.verifyError(@() document.reparentSubtree(root.Id, destination.Id), ...
                    "yamada:DocumentModel:UnsafeSubtreeEdit");
                EditAssertions.verifyUnchanged(testCase, document, captured);
                testCase.verifyEqual(document.HistoryIndex, history);
                return
            end
            document.reparentSubtree(root.Id, destination.Id);
            EditAssertions.verifySource(testCase, document);
            EditAssertions.verifyReplay(testCase, document, captured, EditAssertions.capture(document));
            % Only the root moves, right after the destination's setting, which still follows the label's creation.
            lines = strtrim(splitlines(document.CurrentText));
            at = @(text) find(lines == text);
            testCase.verifyEqual(numel(lines), numel(splitlines(source)));
            testCase.verifyLessThan(at("app.Note = uilabel(app.Source);"), at("app.Dest.Title = app.Note.Text;"));
            testCase.verifyEqual(at("app.Moved = uibutton(app.Dest);"), at("app.Dest.Title = app.Note.Text;") + 1);
            moved = document.CurrentText;
            document.undo(); testCase.verifyEqual(document.CurrentText, source);
            document.redo(); testCase.verifyEqual(document.CurrentText, moved);
        end

        % Guarantee: when the later destination cannot move forward, only the subtree components created before it
        % move, right after its initialization; descendants created after it and all later statements stay in place.
        % Failure mode: the move carries descendants or overtakes later statements it does not need to, or a kept
        % descendant runs before its moved parent exists.
        function laterDestinationReceivesOnlyEarlierComponents(testCase, Split)
            % laterDestinationReceivesOnlyEarlierComponents Move the part of a subtree created before its new parent.
            first = ["app.First = uibutton(app.Moved);"; "app.First.Position = [7 8 30 20];"];
            second = ["app.Second = uibutton(app.Moved);"; "app.Second.Position = [40 8 30 20];"];
            later = ["app.Other = uipanel(app.UIFigure);"; "app.Other.Position = [301 301 50 50];"; ...
                "app.Dest = uipanel(app.UIFigure);"; "app.Dest.Position = [401 1 300 300];"];
            body = ["app.Source = uipanel(app.UIFigure);"; "app.Source.Position = [1 1 300 300];"; ...
                "app.Moved = uipanel(app.Source);"; "app.Moved.Position = [5 6 120 90];"];
            if Split == "rootOnly"
                body = [body; later; first; second]; stay = [first; second];
            else
                body = [body; first; later; second]; stay = second;
            end
            stay = [stay; "app.Tail = uipanel(app.UIFigure);"; "app.Tail.Position = [1 401 50 50];"];
            [document, source] = SubtreeReparentTest.parseBody([body; stay(end - 1:end)]);
            captured = EditAssertions.capture(document);
            document.reparentSubtree(document.getComponentByName("Moved").Id, document.getComponentByName("Dest").Id);
            EditAssertions.verifySource(testCase, document);
            EditAssertions.verifyReplay(testCase, document, captured, EditAssertions.capture(document));
            before = strtrim(splitlines(source)); after = strtrim(splitlines(document.CurrentText));
            testCase.assertSize(after, size(before));
            % Statements of the components created after the destination keep their lines.
            for text = reshape(stay, 1, [])
                testCase.verifyEqual(find(after == text), find(before == text), text);
            end
            at = @(text) find(after == text, 1);
            testCase.verifyEqual(at("app.Moved = uipanel(app.Dest);"), at("app.Dest.Position = [401 1 300 300];") + 1);
            if Split == "rootAndFirstChild"
                testCase.verifyLessThan(at("app.First.Position = [7 8 30 20];"), at("app.Second = uibutton(app.Moved);"));
            end
            moved = document.CurrentText;
            document.undo(); testCase.verifyEqual(document.CurrentText, source);
            document.redo(); testCase.verifyEqual(document.CurrentText, moved);
        end

        % Guarantee: moving the tab its old group selects repairs every selection of it in the same step, however the
        % move relocates the tab: a selection made before another tab exists is removed, and a later one names the
        % nearest remaining tab. The new group's own selection stays, and Undo restores each setting identity.
        % Failure mode: one relocation method refuses the move, leaves a selection of the moved tab, drops the repair,
        % moves statements that could stay, or loses the group's other findings, or Undo binds the restored selection to a new identity.
        function movedSelectedTabLeavesNoSelectionBehind(testCase, Destination)
            % movedSelectedTabLeavesNoSelectionBehind Repair the old group's selections with each relocation method.
            old = ["app.Old = uitabgroup(app.UIFigure);"; "app.Old.Position = [1 1 200 150];"; ...
                "app.Moved = uitab(app.Old);"; "app.Old.SelectedTab = app.Moved;"; "app.Old.Tag = app.UIFigure.Name;"; ...
                "app.Kept = uitab(app.Old);"; "app.Old.SelectedTab = app.Moved;"];
            new = ["app.Dest = uitabgroup(app.UIFigure);"; "app.Dest.Position = [210 1 200 150];"];
            child = ["app.Child = uitab(app.Dest);"; "app.Dest.SelectedTab = app.Child;"];
            switch Destination
                case "before", body = [new; child; old]; expected = ["Child" "Moved"];
                case "after", body = [old; new]; expected = "Moved";
                case "afterSibling"
                    % Only the tab has to move; its button, created after another component, stays there.
                    stay = ["app.Tail = uipanel(app.UIFigure);"; "app.Inner = uibutton(app.Moved);"];
                    body = [old; "app.Other = uipanel(app.UIFigure);"; new; stay]; expected = "Moved";
                case "beforeWithLaterChild", body = [new; old; child]; expected = ["Child" "Moved"];
            end
            [document, source] = SubtreeReparentTest.parseBody(body);
            group = document.getComponentByName("Old");
            destination = document.getComponentByName("Dest");
            ids = [group.getSettings("SelectedTab").Id];
            captured = EditAssertions.capture(document);
            document.reparentSubtree(document.getComponentByName("Moved").Id, destination.Id);
            EditAssertions.verifySource(testCase, document);
            testCase.verifyEqual(arrayfun(@(id) document.getComponent(id).Name, destination.Children), expected);
            testCase.verifyEqual(string({group.getSettings("SelectedTab").SourceExpression}), "app.Kept");
            testCase.verifyEqual([group.getSettings("SelectedTab").Id], ids(2));
            testCase.verifyEqual(contains(document.CurrentText, "app.Dest.SelectedTab = app.Child;"), any(expected == "Child"));
            if Destination == "afterSibling"
                testCase.verifySubstring(document.CurrentText, strjoin(stay, string(sprintf("\r\n"))));
            end
            testCase.verifyEqual(document.HistoryIndex, 1);
            EditAssertions.verifyReplay(testCase, document, captured, EditAssertions.capture(document));
            document.undo();
            testCase.verifyEqual(document.CurrentText, source);
            testCase.verifyEqual([group.getSettings("SelectedTab").Id], ids);
        end

        % Guarantee: the old parent's selection moves to the nearest earlier child, disappears when no child is left,
        % and follows the same rule for button groups.
        % Failure mode: a move picks another child than Delete does, keeps a selection in an empty group, repairs
        % tab groups only, or is refused because it places the tab relative to a selection that it removes.
        function movedSelectedChildPassesSelectionOn(testCase, Selection)
            % movedSelectedChildPassesSelectionOn Select the remaining child that a deletion would select.
            groupFactory = "uitabgroup"; factory = "uitab"; path = "SelectedTab";
            if Selection == "previousButton", groupFactory = "uibuttongroup"; factory = "uiradiobutton"; path = "SelectedObject"; end
            names = ["First" "Previous" "Moved" "Next"];
            if startsWith(Selection, "onlyTab"), names = "Moved"; end
            body = ["app.Dest = " + groupFactory + "(app.UIFigure);"; "app.Dest.Position = [210 1 200 150];"; ...
                "app.Old = " + groupFactory + "(app.UIFigure);"; "app.Old.Position = [1 1 200 150];"];
            for name = names
                body(end + 1, 1) = "app." + name + " = " + factory + "(app.Old);"; %#ok<AGROW>
                if factory ~= "uitab"
                    body(end + 1, 1) = "app." + name + ".Position = [10 " + 30 * find(names == name) + " 90 22];"; %#ok<AGROW>
                end
            end
            body(end + 1, 1) = "app.Old." + path + " = app.Moved;";
            if Selection == "onlyTabSelectedLast"
                % A later child of the destination makes the tab move after the last statement.
                body = [body(1:end - 1); "app.Child = uitab(app.Dest);"; body(end) + "  "];
            end
            document = SubtreeReparentTest.parseBody(body);
            deleted = SubtreeReparentTest.parseBody(body);
            deleted.removeSubtree(deleted.getComponentByName("Moved").Id);
            captured = EditAssertions.capture(document);
            document.reparentSubtree(document.getComponentByName("Moved").Id, document.getComponentByName("Dest").Id);
            EditAssertions.verifySource(testCase, document);
            EditAssertions.verifyReplay(testCase, document, captured, EditAssertions.capture(document));
            settings = document.getComponentByName("Old").getSettings(path);
            expected = "app.Previous"; if startsWith(Selection, "onlyTab"), expected = strings(1, 0); end
            testCase.verifyEqual(reshape(string({settings.SourceExpression}), 1, []), expected);
            remaining = deleted.getComponentByName("Old").getSettings(path);
            testCase.verifyEqual(string({settings.SourceExpression}), string({remaining.SourceExpression}));
        end

        % Guarantee: a reparent is one undoable step that keeps identities and restores exact parent, order, and placement fields.
        % Failure mode: Undo restores the parent but not Position or Layout, reorders siblings, or loses source ownership after repeated moves.
        function movesNestedSubtreeAndRestoresExactOrder(testCase)
            % movesNestedSubtreeAndRestoresExactOrder Keep handles and identities across one undoable move.
            [document, registry, left, right, nested, leaf] = SubtreeReparentTest.fixture();
            before = document.Components;
            leftChildren = left.Children;
            beforePosition = nested.getProperty("Position").LiteralValue;
            document.markSaved();
            history = document.HistoryIndex;
            captured = EditAssertions.capture(document);
            document.reparentSubtree(nested.Id, right.Id);
            EditAssertions.verifySource(testCase, document);
            EditAssertions.verifyReplay(testCase, document, captured, EditAssertions.capture(document));
            testCase.verifyEqual(nested.ParentId, right.Id);
            testCase.verifyEqual(leaf.ParentId, nested.Id);
            testCase.verifyEqual(nested.getProperty("Position").LiteralValue, beforePosition);
            testCase.verifyEqual(document.HistoryIndex, history + 1);
            testCase.verifyEqual(document.getComponent(nested.Id), nested);
            testCase.verifyLessThan(find(document.Components == right), find(document.Components == nested));
            document.undo();
            testCase.verifyEqual(document.Components, before);
            testCase.verifyEqual(left.Children, leftChildren);
            testCase.verifyEmpty(right.Children);
            testCase.verifyEqual(nested.ParentId, left.Id);
            testCase.verifyFalse(document.IsDirty);
            document.redo();
            testCase.verifyEqual(nested.ParentId, right.Id);
        end

        function movesAcrossAbsoluteAndGridBoundaries(testCase)
            % movesAcrossAbsoluteAndGridBoundaries Restore both parent and placement fields on undo.
            [document, registry, left, right, ~, leaf] = SubtreeReparentTest.fixture();
            grid = document.insertComponent("uigridlayout", right.Id);
            original = leaf.getProperty("Position").LiteralValue;
            document.reparentSubtree(leaf.Id, grid.Id);
            testCase.verifyEmpty(leaf.getProperty("Position"));
            testCase.verifyEqual(leaf.getProperty("Layout.Row").LiteralValue, 1);
            document.undo();
            testCase.verifyEqual(leaf.getProperty("Position").LiteralValue, original);
            document.redo();
            document.reparentSubtree(leaf.Id, left.Id, [10 20 90 25]);
            testCase.verifyEmpty(leaf.getProperty("Layout.Row"));
            testCase.verifyEqual(leaf.getProperty("Position").LiteralValue, [10 20 90 25]);
            document.undo();
            testCase.verifyEqual(leaf.ParentId, grid.Id);
            testCase.verifyEmpty(leaf.getProperty("Position"));
        end

        % Guarantee: moving parsed components relocates their initialization correctly and keeps callbacks, and the saved source reopens the same.
        % Failure mode: initialization stays before its new parent, a handler is rewritten, or an obsolete Position remains under a grid.
        function parsedMoveUnderLaterParentRoundTrips(testCase)
            % parsedMoveUnderLaterParentRoundTrips Relocate initialization after a later destination safely.
            [original, registry, ~, right, nested, leaf] = SubtreeReparentTest.fixture();
            source = yamada.source.NewAppGenerator().generate(original);
            document = yamada.source.AppSourceParser.parseText(source);
            nested = document.getComponentByName(nested.Name);
            right = document.getComponentByName(right.Name);
            document.reparentSubtree(nested.Id, right.Id);
            after = document.GeneratedText;
            reopened = yamada.source.AppSourceParser.parseText(after);
            testCase.verifyEqual(reopened.getComponentByName(nested.Name).ParentId, reopened.getComponentByName(right.Name).Id);
            testCase.verifyEqual(reopened.getComponentByName(leaf.Name).ParentId, reopened.getComponentByName(nested.Name).Id);
            document.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), source);
            document.redo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), after);
        end

        function preservesCallbackMethodsAndBindings(testCase)
            % preservesCallbackMethodsAndBindings Keep existing handler text while moving initialization.
            [original, registry, left, right] = SubtreeReparentTest.fixture();
            button = original.insertComponent("uibutton", left.Id);
            original.applyCallbackAction(button.Id, "ButtonPushedFcn", "New", yamada.source.CallbackMethodTargets.defaultName(original, button.Id, "ButtonPushedFcn"));
            source = yamada.source.NewAppGenerator().generate(original);
            source = replace(source, "% Add callback behavior here.", "error('callback-must-not-run');");
            document = yamada.source.AppSourceParser.parseText(source);
            button = document.getComponentByName(button.Name);
            right = document.getComponentByName(right.Name);
            document.reparentSubtree(button.Id, right.Id);
            testCase.verifySubstring(document.GeneratedText, "error('callback-must-not-run');");
            testCase.verifySubstring(document.GeneratedText, ".ButtonPushedFcn = @app.");
        end

        % Guarantee: relocation that would change dependencies or conditional scope is rejected without mutation.
        % Failure mode: statements are moved out of an if block or before code they depend on, changing app behavior.
        function dependentInitializationRejectsWithoutMutation(testCase)
            % dependentInitializationRejectsWithoutMutation Keep all live state intact when relocation changes dependencies.
            [original, registry, ~, right, nested] = SubtreeReparentTest.fixture();
            source = yamada.source.NewAppGenerator().generate(original);
            marker = "app." + right.Name + " = uipanel(app.UIFigure);";
            source = replace(source, marker, "disp(app." + nested.Name + ");" + newline + "            " + marker);
            document = yamada.source.AppSourceParser.parseText(source);
            nested = document.getComponentByName(nested.Name);
            right = document.getComponentByName(right.Name);
            parent = nested.ParentId;
            before = document.Components;
            history = document.HistoryIndex;
            captured = EditAssertions.capture(document);
            testCase.verifyError(@() document.reparentSubtree(nested.Id, right.Id), ...
                "yamada:DocumentModel:UnsafeSubtreeEdit");
            EditAssertions.verifyUnchanged(testCase, document, captured);
            testCase.verifyEqual(nested.ParentId, parent);
            testCase.verifyEqual(document.Components, before);
            testCase.verifyEqual(document.HistoryIndex, history);
        end

        function gridTransferPreservesSpanAndIsAtomic(testCase)
            % gridTransferPreservesSpanAndIsAtomic Move explicit spans between independent grid parents.
            % Guarantee and failure mode: shared with movesNestedSubtreeAndRestoresExactOrder.
            [document, registry, left, right] = SubtreeReparentTest.fixture();
            first = document.insertComponent("uigridlayout", left.Id);
            second = document.insertComponent("uigridlayout", right.Id);
            leaf = document.insertComponent("uilabel", first.Id);
            document.setProperty(leaf.Id, struct("Path", "Layout.Column", "Value", {[1 2]}));
            history = document.HistoryIndex;
            document.reparentSubtree(leaf.Id, second.Id);
            testCase.verifyEqual(document.HistoryIndex, history + 1);
            testCase.verifyEqual(leaf.ParentId, second.Id);
            testCase.verifyEqual(leaf.getProperty("Layout.Column").LiteralValue, [1 2]);
            document.undo();
            testCase.verifyEqual(leaf.ParentId, first.Id);
            testCase.verifyEqual(leaf.getProperty("Layout.Column").LiteralValue, [1 2]);
        end

        function parsedLayoutConversionRemovesOwnedPosition(testCase)
            % parsedLayoutConversionRemovesOwnedPosition Remove obsolete source assignments and reopen new placement.
            % Guarantee and failure mode: shared with parsedMoveUnderLaterParentRoundTrips.
            [original, registry, ~, right, ~, leaf] = SubtreeReparentTest.fixture();
            grid = original.insertComponent("uigridlayout", right.Id);
            source = yamada.source.NewAppGenerator().generate(original);
            document = yamada.source.AppSourceParser.parseText(source);
            leaf = document.getComponentByName(leaf.Name);
            grid = document.getComponentByName(grid.Name);
            document.reparentSubtree(leaf.Id, grid.Id);
            after = document.GeneratedText;
            testCase.verifyFalse(contains(after, "app." + leaf.Name + ".Position ="));
            reopened = yamada.source.AppSourceParser.parseText(after);
            testCase.verifyEqual(reopened.getComponentByName(leaf.Name).ParentId, reopened.getComponentByName(grid.Name).Id);
            testCase.verifyEqual(reopened.getComponentByName(leaf.Name).getProperty("Layout.Row").LiteralValue, 1);
            document.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), source);
        end

        function conditionalInitializationIsRejected(testCase)
            % conditionalInitializationIsRejected Do not relocate statements out of conditional scope.
            % Guarantee and failure mode: shared with dependentInitializationRejectsWithoutMutation.
            [original, registry, ~, right, nested] = SubtreeReparentTest.fixture();
            source = yamada.source.NewAppGenerator().generate(original);
            marker = "app." + nested.Name + " = uipanel(app.Panel);";
            testCase.assertTrue(contains(source, marker));
            source = replace(source, marker, "if true" + newline + "            " + marker + newline + "            end");
            document = yamada.source.AppSourceParser.parseText(source);
            nested = document.getComponentByName(nested.Name);
            right = document.getComponentByName(right.Name);
            parent = nested.ParentId;
            testCase.verifyError(@() document.reparentSubtree(nested.Id, right.Id), ...
                "yamada:DocumentModel:UnsafeSubtreeEdit");
            testCase.verifyEqual(nested.ParentId, parent);
        end

        function repeatedMovesRemainUndoable(testCase)
            % repeatedMovesRemainUndoable Retain original source ownership through repeated parent changes.
            % Guarantee and failure mode: shared with movesNestedSubtreeAndRestoresExactOrder.
            [original, registry, left, right, nested] = SubtreeReparentTest.fixture();
            source = yamada.source.NewAppGenerator().generate(original);
            document = yamada.source.AppSourceParser.parseText(source);
            nested = document.getComponentByName(nested.Name);
            left = document.getComponentByName(left.Name);
            right = document.getComponentByName(right.Name);
            document.reparentSubtree(nested.Id, right.Id);
            first = document.GeneratedText;
            document.reparentSubtree(nested.Id, left.Id);
            reopened = yamada.source.AppSourceParser.parseText(document.GeneratedText);
            testCase.verifyEqual(reopened.getComponentByName(nested.Name).ParentId, reopened.getComponentByName(left.Name).Id);
            document.undo();
            testCase.verifyEqual(yamada.source.RoundTripGenerator().generate(document), first);
        end
    end

    methods (Static, Access = private)
        function [document, source] = parseBody(body)
            % parseBody Parse an app whose createComponents runs BODY after creating its figure.
            arguments (Input)
                body string
            end
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                source (1, 1) string
            end
            % Declare every component that BODY creates.
            names = strings(0, 1);
            for line = reshape(body, 1, [])
                token = regexp(line, '^app\.(\w+) = \w+\(', 'tokens', 'once');
                if ~isempty(token), names(end + 1, 1) = token{1}; end %#ok<AGROW>
            end
            source = strjoin(["classdef BodyFixture < handle"; "properties"; "UIFigure matlab.ui.Figure"; names; ...
                "end"; "methods"; "function app = BodyFixture"; "createComponents(app);"; "end"; ...
                "function createComponents(app)"; "app.UIFigure = uifigure('Visible','off');"; ...
                "app.UIFigure.Position = [100 100 800 600];"; reshape(body, [], 1); "end"; "end"; "end"], string(sprintf("\r\n")));
            document = yamada.source.AppSourceParser.parseText(source);
        end

        function [document, registry, left, right, nested, leaf] = fixture()
            % fixture Create a subtree before its eventual destination in generation order.
            arguments (Output)
                document (1, 1) yamada.model.DocumentModel
                registry (1, 1) yamada.model.ComponentRegistry
                left (1, 1) yamada.model.ComponentRecord
                right (1, 1) yamada.model.ComponentRecord
                nested (1, 1) yamada.model.ComponentRecord
                leaf (1, 1) yamada.model.ComponentRecord
            end
            registry = yamada.model.ComponentRegistry.current();
            document = yamada.model.NewAppFactory.createEmpty("ReparentApp");
            left = document.insertComponent("uipanel", document.RootComponentId);
            nested = document.insertComponent("uipanel", left.Id);
            leaf = document.insertComponent("uilabel", nested.Id);
            right = document.insertComponent("uipanel", document.RootComponentId);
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
