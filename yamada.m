classdef yamada < handle
    % yamada Edit programmatic handle-based classes without executing them.
    %   This application coordinates the shared document model, conservative source
    %   parser, source generators, hierarchy browser, safe preview, property
    %   inspector, and diagnostics. It never instantiates an opened application.
    %
    %   Example:
    %       editor = yamada();

    properties (SetAccess = private)
        % Document - Current new or parsed handle-based document, when available.
        Document yamada.model.DocumentModel = yamada.model.DocumentModel.empty
        % SelectedComponentId - Stable identity selected in the hierarchy browser.
        SelectedComponentId string = ""
        % ActiveGridId - Nearest Grid Layout context used only by the canvas overlay.
        ActiveGridId string = ""
    end

    properties (Access = private)
        ParseProgress yamada.source.SourceParseProgress = yamada.source.SourceParseProgress.empty
        Registry yamada.model.ComponentRegistry
        DefaultValueProvider yamada.ui.inspector.DefaultValueProvider
        PreviewRenderer yamada.ui.PreviewRenderer
        GridLayoutOverlayDataBuilder yamada.ui.GridLayoutOverlayDataBuilder
        UIFigure matlab.ui.Figure
        EditorVisibility string
        MainGrid matlab.ui.container.GridLayout
        CommandGrid matlab.ui.container.GridLayout
        RightGrid matlab.ui.container.GridLayout
        PaletteTable matlab.ui.control.Table
        EditorToolbar matlab.ui.container.Toolbar
        UndoTool matlab.ui.container.toolbar.PushTool
        RedoTool matlab.ui.container.toolbar.PushTool
        RefreshTool matlab.ui.container.toolbar.PushTool
        ReloadMenuItem matlab.ui.container.Menu
        SaveMenuItem matlab.ui.container.Menu
        DeleteMenuItem matlab.ui.container.Menu
        EditUndoMenuItem matlab.ui.container.Menu
        EditRedoMenuItem matlab.ui.container.Menu
        Clipboard yamada.model.ComponentClipboard
        ClipboardMenuItems matlab.ui.container.Menu = matlab.ui.container.Menu.empty
        ReparentRevision double = 0
        Lifecycle yamada.ui.DocumentLifecycleService
        SavePathConfirmed logical = false
        SavedSourceText string = ""
        DismissedExternalSourceText string = string.empty
        IsCheckingExternalSource logical = false
        IsReloading logical = false
        IsClosingProgrammatically logical = false
        ActiveOperation string = ""
        CloseAfterOperation logical = false
        OperationProgress onCleanup = onCleanup.empty
        ProgressParent matlab.ui.Figure = matlab.ui.Figure.empty
        PendingFocus = []
        KeyboardFocusMoved logical = false
        PreviewOwnsKeyboard logical = false
        HierarchyPanel matlab.ui.container.Panel
        HierarchyGrid matlab.ui.container.GridLayout
        HierarchyTree matlab.ui.container.Tree
        HierarchyRenameField matlab.ui.control.EditField = matlab.ui.control.EditField.empty
        HierarchyRenameId string = ""
        HierarchyRenameText string = ""
        HierarchyClickId string = ""
        HierarchyClickLocation double = [0 0]
        HierarchyContextMenu yamada.ui.HierarchyContextMenu = yamada.ui.HierarchyContextMenu.empty
        CallbackDialog yamada.ui.CallbackManagerDialog = yamada.ui.CallbackManagerDialog.empty
        CallbackDialogTargetId string = ""
        AboutDialog yamada.ui.AboutDialog = yamada.ui.AboutDialog.empty
        UpdateDialog yamada.ui.UpdateDialog = yamada.ui.UpdateDialog.empty
        PreviewPanel matlab.ui.container.Panel
        PreviewScrollPanel matlab.ui.container.Panel
        PreviewVerticalDivider matlab.ui.container.Panel
        PreviewHorizontalDivider matlab.ui.container.Panel
        PreviewCanvas matlab.ui.container.Panel
        PreviewEditingBounds double = [0 0 1 1]
        PreviewGeometry struct = struct()
        NativeGeometryRevision double = 0
        PreviewUpdateDepth double = 0
        PreviewWriteDepth double = 0
        PreviewLayoutPending logical = false
        LastOverlayValue struct = struct()
        OverlayGeometryRevision double = 0
        InspectorPanel matlab.ui.container.Panel
        InspectorGrid matlab.ui.container.GridLayout
        InspectorView yamada.ui.inspector.InspectorView
        InspectorRows yamada.ui.inspector.InspectorPropertyRow = yamada.ui.inspector.InspectorPropertyRow.empty
        InspectorComponentId string = ""
        InspectorSurfaceKey string = ""
        InspectorViewState dictionary = dictionary(string([]), {})
        % Empty until the first render, then a dictionary from component ID to native handle.
        PreviewHandles
        PreviewTabSelections dictionary = dictionary(string([]), [])
        TabLayoutTimer timer = timer.empty
        TabLayoutGeneration uint64 = uint64(0)
        TabLayoutSignature struct = struct()
        TabLayoutStableCount double = 0
        TabLayoutPollCount double = 0
        InteractionOverlay matlab.ui.control.HTML
        RootResizeGuide matlab.ui.control.HTML
        InteractionOverlayRevision double = 0
        InteractionComponentId string = ""
        InteractionKind string = ""
        InteractionStartPoint double = [0 0]
        InteractionStartPosition double = [0 0 0 0]
        InteractionPosition double = [0 0 0 0]
        % Affine [scaleX scaleY offsetX offsetY] from gesture pixels to non-pixel Position units.
        InteractionUnitTransform double = []
        ResizeHandles matlab.ui.container.Panel = matlab.ui.container.Panel.empty
        ResizeTargetId string = ""
        ResizeKind string = ""
        ResizeStartPoint double = [0 0]
        ResizeStartPosition double = [0 0 0 0]
        DragComponentId string = ""
        DragStartPoint double = [0 0]
        DragStartPosition double = [0 0 0 0]
        DiagnosticsDrawer matlab.ui.container.Panel
        DiagnosticsGrid matlab.ui.container.GridLayout
        DiagnosticsSummaryLabel matlab.ui.control.Label
        DiagnosticsToggleButton matlab.ui.control.Button
        DiagnosticsTable matlab.ui.control.Table
        StatusLabel matlab.ui.control.Label
        DiagnosticsExpanded logical = false
        SelectedPaletteId string = ""
        PaletteVariantIds string = strings(1, 0)
    end

    methods
        function app = yamada(lifecycle, options)
            % yamada Create the editor shell and an empty document.
            %   yamada(Visible="off") keeps the editor figure hidden during
            %   programmatic inspection and callbacks.
            arguments (Input)
                lifecycle (1, 1) yamada.ui.DocumentLifecycleService = ...
                    yamada.ui.DocumentLifecycleService()
                options.Visible (1, 1) string {mustBeMember(options.Visible, ["on", "off"])} = "on"
            end
            arguments (Output)
                app (1, 1) yamada
            end

            % Keep capability definitions shared by New, Open, preview, and validation.
            app.Lifecycle = lifecycle;
            app.EditorVisibility = options.Visible;
            app.Registry = yamada.catalog.ComponentCatalogLoader.load();
            app.Clipboard = yamada.model.ComponentClipboard();
            app.DefaultValueProvider = yamada.ui.inspector.DefaultValueProvider();
            app.PreviewRenderer = yamada.ui.PreviewRenderer();
            app.GridLayoutOverlayDataBuilder = yamada.ui.GridLayoutOverlayDataBuilder();
            try
                app.createComponents();
                app.ParseProgress = yamada.source.SourceParseProgress(app.UIFigure);
                addlistener(app.UIFigure, "ObjectBeingDestroyed", @app.figureDeleted);
                app.createMenus();
                app.newDocument("UntitledApp");
                app.UIFigure.Visible = app.EditorVisibility;
            catch exception
                delete(app);
                rethrow(exception);
            end

            % Keep command-window ans unchanged while figure callbacks retain the owner.
            if ~nargout
                clear app
            end
        end

        function delete(app)
            % delete Release the editor figure when the application is deleted.
            % Stop deferred UI work before releasing the editor figure.
            app.IsClosingProgrammatically = true;
            if ~isempty(app.ParseProgress), delete(app.ParseProgress); end
            app.cancelOverlayRefresh();
            app.closeCallbackDialog();
            app.closeAboutDialog();
            app.closeUpdateDialog();
            if ~isempty(app.HierarchyContextMenu), delete(app.HierarchyContextMenu), end
            if ~isempty(app.TabLayoutTimer) && isvalid(app.TabLayoutTimer)
                stop(app.TabLayoutTimer);
                wait(app.TabLayoutTimer);
                delete(app.TabLayoutTimer);
                app.TabLayoutTimer = timer.empty;
            end

            % Avoid deleting a figure whose destruction already triggered owner cleanup.
            if ~isempty(app.UIFigure) && isvalid(app.UIFigure)
                delete(app.UIFigure);
            end
            app.endPreviewReports();
        end
    end

    methods (Access = private)
        function figureDeleted(app, ~, ~)
            % figureDeleted Release editor resources when its root figure is destroyed.
            arguments (Input)
                app (1, 1) yamada
                ~
                ~
            end
            if isvalid(app), delete(app); end
        end

        function createComponents(app)
            % createComponents Build the editor-owned interface controls.
            arguments (Input)
                app (1, 1) yamada
            end

            % Compose the command bar, browsers, preview, and diagnostic surfaces.
            app.UIFigure = yamada.ui.createEditorFigure("Visible", "off", ...
                "Name", "Yet Another MATLAB App Designer Alternative", ...
                "Position", [100 100 1280 760], ...
                "WindowKeyPressFcn", @(~, event) app.editorKeyPressed(event), ...
                "WindowButtonDownFcn", @(~, ~) app.editorPointerPressed(), ...
                "CloseRequestFcn", @(~, ~) app.closeRequest(), ...
                "Tag", "yamada-editor");
            addlistener(app.UIFigure, "FigureActivated", @(~, ~) app.checkExternalSource());
            app.MainGrid = uigridlayout(app.UIFigure, [3 3]);
            app.MainGrid.RowHeight = {38, "1x", 150};
            app.MainGrid.ColumnWidth = {230, "1x", 330};

            app.CommandGrid = uigridlayout(app.MainGrid, [1 1]);
            app.CommandGrid.Layout.Row = 1;
            app.CommandGrid.Layout.Column = [1 3];
            app.StatusLabel = uilabel(app.CommandGrid, "Text", "Ready", "Tag", "yamada-status");
            app.StatusLabel.Layout.Column = 1;
            app.EditorToolbar = uitoolbar(app.UIFigure);
            undoData = load(fullfile(matlabroot, "toolbox", "matlab", ...
                "icons", "undo.mat"));
            redoData = load(fullfile(matlabroot, "toolbox", "matlab", ...
                "icons", "redo.mat"));
            app.UndoTool = uipushtool(app.EditorToolbar, ...
                "CData", undoData.undoCData, "Tooltip", "Undo (Ctrl+Z)", ...
                "ClickedCallback", @(~, ~) app.undoButtonPushed());
            app.RedoTool = uipushtool(app.EditorToolbar, ...
                "CData", redoData.redoCData, "Tooltip", "Redo (Ctrl+R)", ...
                "ClickedCallback", @(~, ~) app.redoButtonPushed());
            app.RefreshTool = uipushtool(app.EditorToolbar, ...
                "CData", app.refreshToolIcon(), ...
                "Tooltip", "Refresh saved source (F5)", "Tag", "yamada-refresh-source", ...
                "ClickedCallback", @(~, ~) app.reloadSourceRequested());

            app.PaletteTable = uitable(app.MainGrid, ...
                "ColumnName", {"Component", "Category"}, ...
                "ColumnEditable", [false false], ...
                "CellSelectionCallback", @(~, event) ...
                app.paletteSelectionChanged(event), ...
                "DoubleClickedFcn", @(~, event) ...
                app.paletteDoubleClicked(event));
            app.PaletteTable.Layout.Row = 2;
            app.PaletteTable.Layout.Column = 1;

            app.PreviewPanel = uipanel(app.MainGrid, "Title", "Safe preview", ...
                "AutoResizeChildren", "off", ...
                "SizeChangedFcn", @(~, ~) app.layoutPreviewCanvas());
            app.PreviewPanel.Layout.Row = 2;
            app.PreviewPanel.Layout.Column = 2;
            innerSize = double(app.PreviewPanel.InnerPosition(3:4));
            app.PreviewScrollPanel = uipanel(app.PreviewPanel, ...
                "BorderType", "none", "Scrollable", "on", ...
                "AutoResizeChildren", "off", ...
                "BackgroundColor", [0.35 0.36 0.38], ...
                "Position", [1 1 innerSize], ...
                "Tag", "yamada-preview-scroll-host", ...
                "SizeChangedFcn", @(~, ~) app.layoutPreviewCanvas());
            app.PreviewVerticalDivider = uipanel(app.PreviewPanel, ...
                "BorderType", "none", "BackgroundColor", [0.35 0.36 0.38], ...
                "Position", [1 1 2 1], "Visible", "off", ...
                "Tag", "yamada-preview-vertical-scroll-divider");
            app.PreviewHorizontalDivider = uipanel(app.PreviewPanel, ...
                "BorderType", "none", "BackgroundColor", [0.35 0.36 0.38], ...
                "Position", [1 1 1 2], "Visible", "off", ...
                "Tag", "yamada-preview-horizontal-scroll-divider");

            app.RightGrid = uigridlayout(app.MainGrid, [2 1]);
            app.RightGrid.RowHeight = {"1x", "1x"};
            app.RightGrid.Layout.Row = 2;
            app.RightGrid.Layout.Column = 3;
            app.HierarchyPanel = uipanel(app.RightGrid, "Title", "Hierarchy");
            app.HierarchyPanel.Layout.Row = 1;
            app.HierarchyGrid = uigridlayout(app.HierarchyPanel, [1 1]);
            app.HierarchyGrid.Padding = [0 0 0 0];
            app.HierarchyTree = uitree(app.HierarchyGrid, ...
                "SelectionChangedFcn", @(~, event) app.hierarchySelectionChanged(event), ...
                "ClickedFcn", @(~, event) app.hierarchyClicked(event), ...
                "DoubleClickedFcn", @(~, event) app.beginHierarchyRename(event));

            app.InspectorPanel = uipanel(app.RightGrid, "Title", "Properties");
            app.InspectorPanel.Layout.Row = 2;
            app.InspectorGrid = uigridlayout(app.InspectorPanel, [1 1]);
            app.InspectorGrid.Padding = [0 0 0 0];
            app.InspectorView = yamada.ui.inspector.InspectorView(app.InspectorGrid);
            app.DiagnosticsDrawer = uipanel(app.MainGrid);
            app.DiagnosticsDrawer.Layout.Row = 3;
            app.DiagnosticsDrawer.Layout.Column = [1 3];
            app.DiagnosticsGrid = uigridlayout(app.DiagnosticsDrawer, [2 2]);
            app.DiagnosticsGrid.RowHeight = {30, "1x"};
            app.DiagnosticsGrid.ColumnWidth = {"1x", 100};
            app.DiagnosticsSummaryLabel = uilabel(app.DiagnosticsGrid, ...
                "Text", "Diagnostics: No diagnostics");
            app.DiagnosticsToggleButton = uibutton(app.DiagnosticsGrid, ...
                "Text", "Show", ...
                "ButtonPushedFcn", @(~, ~) app.toggleDiagnostics());
            app.DiagnosticsToggleButton.Layout.Column = 2;
            app.DiagnosticsTable = uitable(app.DiagnosticsGrid, ...
                "ColumnName", {"Severity", "Code", "Component", "Message"}, ...
                "ColumnEditable", [false false false false]);
            app.DiagnosticsTable.Layout.Row = 2;
            app.DiagnosticsTable.Layout.Column = [1 2];
            app.setDiagnosticsDrawer(false);
        end

        function createMenus(app)
            % createMenus Build the menu bar and keyboard accelerators.
            arguments (Input)
                app (1, 1) yamada
            end

            % Keep file actions separate from editing commands and shortcuts.
            fileMenu = uimenu(app.UIFigure, "Text", "&File");
            uimenu(fileMenu, "Text", "&New", "Accelerator", "N", ...
                "MenuSelectedFcn", @(~, ~) app.newButtonPushed());
            uimenu(fileMenu, "Text", "&Open...", "Accelerator", "O", ...
                "MenuSelectedFcn", @(~, ~) app.openButtonPushed());
            app.SaveMenuItem = uimenu(fileMenu, "Text", "&Save", ...
                "Accelerator", "S", "Enable", "off", ...
                "MenuSelectedFcn", @(~, ~) app.saveButtonPushed());
            uimenu(fileMenu, "Text", "Save As...", ...
                "MenuSelectedFcn", @(~, ~) app.saveAsButtonPushed());

            editMenu = uimenu(app.UIFigure, "Text", "&Edit");
            % Use native accelerators for the supported Ctrl-based menu shortcuts.
            shortcuts = ["C", "X", "V"];
            actions = ["Copy", "Cut", "Paste"];
            for index = 1:numel(actions)
                action = actions(index);
                app.ClipboardMenuItems(end + 1) = uimenu(editMenu, "Text", action, ...
                    "Accelerator", shortcuts(index), ...
                    "Tag", "yamada-edit-" + lower(action), "Enable", "off", ...
                    "MenuSelectedFcn", @(~, ~) app.clipboardCommand(action, app.SelectedComponentId));
            end
            app.DeleteMenuItem = uimenu(editMenu, "Text", "&Delete" + sprintf("\t\t\t") + "(Del)", "Tag", "yamada-edit-delete", ...
                "MenuSelectedFcn", @(~, ~) app.deleteComponentButtonPushed());
            app.EditUndoMenuItem = uimenu(editMenu, "Text", "&Undo", "Tag", "yamada-edit-undo", "Accelerator", "Z", ...
                "MenuSelectedFcn", @(~, ~) app.undoButtonPushed());
            app.EditRedoMenuItem = uimenu(editMenu, "Text", "&Redo", "Tag", "yamada-edit-redo", "Accelerator", "R", ...
                "MenuSelectedFcn", @(~, ~) app.redoButtonPushed());
            % Group the commands that review or reread the source.
            uimenu(editMenu, "Text", "Di&ff Preview", "Separator", "on", ...
                "MenuSelectedFcn", @(~, ~) app.diffButtonPushed());
            app.ReloadMenuItem = uimenu(editMenu, "Text", "Reload Source" + sprintf("\t") + "(F5)", ...
                "Tag", "yamada-reload-source", ...
                "MenuSelectedFcn", @(~, ~) app.reloadSourceRequested());

            % Online documents open at the running version; About shows the legal notices.
            helpMenu = uimenu(app.UIFigure, "Text", "&Help");
            uimenu(helpMenu, "Text", "&Getting Started", "Tag", "yamada-help-getting-started", ...
                "MenuSelectedFcn", @(~, ~) app.openHelpDocument("doc/GETTING_STARTED.md"));
            uimenu(helpMenu, "Text", "&User Guide", "Tag", "yamada-help-user-guide", ...
                "MenuSelectedFcn", @(~, ~) app.openHelpDocument("README.md"));
            uimenu(helpMenu, "Text", "Report an &Issue", "Tag", "yamada-help-issues", ...
                "MenuSelectedFcn", @(~, ~) app.openWebPage(yamada.ui.ProductInfo.load().issuesUrl()));
            uimenu(helpMenu, "Text", "Check for &Updates", "Separator", "on", "Tag", "yamada-help-updates", ...
                "MenuSelectedFcn", @(~, ~) app.checkForUpdates());
            uimenu(helpMenu, "Text", "&About yamada", "Tag", "yamada-help-about", ...
                "MenuSelectedFcn", @(~, ~) app.showAboutDialog());
        end

        function openHelpDocument(app, relativePath)
            % openHelpDocument Open one repository document matching the running version.
            arguments (Input)
                app (1, 1) yamada
                relativePath (1, 1) string
            end

            app.openWebPage(yamada.ui.ProductInfo.load().documentUrl(relativePath));
        end

        function openWebPage(~, url)
            % openWebPage Show a web page in the system browser instead of the MATLAB browser.
            arguments (Input)
                ~
                url (1, 1) string
            end

            web(url, "-browser");
        end

        function showAboutDialog(app)
            % showAboutDialog Open the About dialog, replacing any earlier instance.
            arguments (Input)
                app (1, 1) yamada
            end

            app.closeAboutDialog();
            app.AboutDialog = yamada.ui.AboutDialog(yamada.ui.ProductInfo.load(), ...
                app.EditorVisibility == "on");
        end

        function checkForUpdates(app)
            % checkForUpdates Ask GitHub for the latest release only when the user requests it.
            arguments (Input)
                app (1, 1) yamada
            end

            % The request blocks briefly, so show a busy pointer until it returns.
            app.closeUpdateDialog();
            pointer = app.UIFigure.Pointer;
            app.UIFigure.Pointer = "watch";
            drawnow;
            restorePointer = onCleanup(@() set(app.UIFigure, "Pointer", pointer));
            result = yamada.ui.UpdateCheck.run(yamada.ui.ProductInfo.load());
            clear restorePointer
            app.UpdateDialog = yamada.ui.UpdateDialog(result, app.EditorVisibility == "on");
        end

        function closeUpdateDialog(app)
            % closeUpdateDialog Release the update dialog with the editor.
            arguments (Input)
                app (1, 1) yamada
            end

            if ~isempty(app.UpdateDialog) && isvalid(app.UpdateDialog), delete(app.UpdateDialog), end
            app.UpdateDialog = yamada.ui.UpdateDialog.empty;
        end

        function closeAboutDialog(app)
            % closeAboutDialog Release the About dialog with the editor.
            arguments (Input)
                app (1, 1) yamada
            end

            if ~isempty(app.AboutDialog) && isvalid(app.AboutDialog), delete(app.AboutDialog), end
            app.AboutDialog = yamada.ui.AboutDialog.empty;
        end

        function newButtonPushed(app)
            % newButtonPushed Request a class name and start a new empty document.
            arguments (Input)
                app (1, 1) yamada
            end

            release = app.beginOperation("New");
            if isempty(release), return, end
            % Select and construct the replacement before prompting about unsaved work.
            [accepted, className] = app.Lifecycle.requestNewClassName();
            app.focusEditor();
            if ~accepted
                return
            end
            % Refuse a name that cannot become a class before building anything from it.
            if ~isscalar(className) || ~isvarname(className)
                app.setStatus("New failed; the current document is unchanged.");
                app.Lifecycle.reportLoadFailure("New Failed", """" + join(className, " ") + ...
                    """ is not a valid class name. Use letters, digits, and underscores, start with a letter, " + ...
                    "and do not use a MATLAB keyword.");
                return
            end
            document = yamada.model.NewAppFactory.create(className);
            if ~app.allowDocumentTransition(), return, end
            app.showDocument(document, "Created new document " + className);
        end

        function openButtonPushed(app)
            % openButtonPushed Select and parse an existing handle-based source file.
            arguments (Input)
                app (1, 1) yamada
            end

            release = app.beginOperation("Open");
            if isempty(release), return, end
            % Select the path first so canceling the native dialog has no side effects.
            [accepted, filePath] = app.Lifecycle.requestOpenPath();
            app.focusEditor();
            if ~accepted
                return
            end
            app.openDocument(filePath);
        end

        function completed = saveAsButtonPushed(app)
            % saveAsButtonPushed Generate safely and save source to a selected path.
            arguments (Input)
                app (1, 1) yamada
            end
            arguments (Output)
                completed (1, 1) logical
            end

            completed = false;
            release = app.beginOperation("Save As");
            if isempty(release), return, end
            completed = app.saveDocument(true);
        end

        function completed = saveButtonPushed(app)
            % saveButtonPushed Generate and save the current document to its known path.
            arguments (Input)
                app (1, 1) yamada
            end
            arguments (Output)
                completed (1, 1) logical
            end

            completed = false;
            release = app.beginOperation("Save");
            if isempty(release), return, end
            completed = app.saveDocument(false);
        end

        function diffButtonPushed(app)
            % diffButtonPushed Compare the original and committed source snapshots.
            arguments (Input)
                app (1, 1) yamada
            end

            % Diff reads the committed source without generating or revalidating it.
            source = app.Document.CurrentText;
            if strlength(source) == 0
                app.setStatus("Diff preview is unavailable while generation has errors.");
                app.focusEditor();
                return
            end
            window = uifigure("Name", "Source Diff Preview", "Position", [180 180 1100 650]);
            grid = uigridlayout(window, [1 1]);
            diffPath = fullfile(fileparts(mfilename("fullpath")), ...
                "resources", "SourceDiffPreview.html");
            uihtml(grid, "HTMLSource", diffPath, "Tag", "yamada-source-diff", ...
                "Data", struct("Original", app.Document.OriginalText, "Generated", source));
        end

        function newDocument(app, className)
            % newDocument Create and display a new empty shared document model.
            arguments (Input)
                app (1, 1) yamada
                className string
            end

            % The initial shell document does not need a replacement confirmation.
            document = yamada.model.NewAppFactory.create(className);
            app.swapDocument(document, "Created new document " + className);
        end

        function openDocument(app, filePath)
            % openDocument Parse one source file and display its supported model.
            arguments (Input)
                app (1, 1) yamada
                filePath string
            end

            % Parse before prompting about replacement so a failure retains this document.
            try
                shown = app.ParseProgress.show("Loading", "Loading source...");
                [document, diagnostics] = yamada.source.AppSourceParser.parseFile(filePath);
                clear shown
            catch exception
                clear shown
                app.setStatus("Open failed; the current document is unchanged.");
                reason = string(exception.message);
                if ~app.Lifecycle.fileExists(filePath)
                    reason = "The file does not exist. It may have been moved or deleted after you chose it.";
                end
                app.Lifecycle.reportLoadFailure("Open Failed", filePath + " could not be loaded:" + newline + "- " + reason);
                return
            end
            if yamada.validation.ModelValidator.hasErrors(diagnostics)
                app.setStatus("Open failed; the current document is unchanged.");
                app.reportLoadFailure("Open", filePath, diagnostics);
                return
            end
            [allowed, saved] = app.allowDocumentTransition();
            if ~allowed, return, end
            if saved
                % The save may have written this file under any spelling of its path, so read it again.
                try
                    shown = app.ParseProgress.show("Loading", "Loading source...");
                    [document, diagnostics] = yamada.source.AppSourceParser.parseFile(filePath);
                    clear shown
                catch exception
                    app.setStatus("Open failed; the saved document stays open: " + string(exception.message));
                    return
                end
                if yamada.validation.ModelValidator.hasErrors(diagnostics)
                    app.setStatus("Open failed; the saved document stays open.");
                    app.reportLoadFailure("Open", filePath, diagnostics);
                    return
                end
            end
            app.showDocument(document, "Opened " + filePath);
        end

        function showDocument(app, document, status)
            % showDocument Swap to a prepared document and report a view that could not be updated.
            %   The views are rebuilt once when the first update fails.
            arguments (Input)
                app (1, 1) yamada
                document (1, 1) yamada.model.DocumentModel
                status (1, 1) string
            end

            app.completeEdit(@() app.swapDocument(document, status), "", false);
        end

        function swapDocument(app, document, status)
            % swapDocument Display an already prepared document without prompting.
            arguments (Input)
                app (1, 1) yamada
                document (1, 1) yamada.model.DocumentModel
                status (1, 1) string
            end

            app.closeCallbackDialog();
            app.clearInspector();
            % The drawn surface ends with its document, also when a later view update fails.
            app.discardPreview();
            app.Document = document;
            % Parses that the displayed document's commands run show this editor's notification.
            app.ParseProgress.follow(document.ParseNotice);
            app.SavedSourceText = document.OriginalText;
            app.DismissedExternalSourceText = string.empty;
            if ~isempty(document.Components)
                app.SelectedComponentId = document.RootComponentId;
            else
                app.SelectedComponentId = "";
            end
            app.SavePathConfirmed = strlength(document.FilePath) > 0;
            app.refreshShell();
            app.setStatus(status);
        end

        function hierarchySelectionChanged(app, event)
            % hierarchySelectionChanged Select the component stored on a tree node.
            arguments (Input)
                app (1, 1) yamada
                event
            end

            % NodeData carries only the stable model identity, never a UI handle.
            if isempty(event.SelectedNodes) || isempty(event.SelectedNodes.NodeData)
                return
            end
            % A native tree selection also establishes ownership after keyboard navigation.
            app.KeyboardFocusMoved = false;
            app.UIFigure.CurrentObject = app.HierarchyTree;
            componentId = string(event.SelectedNodes.NodeData);
            if componentId ~= app.SelectedComponentId
                app.SelectedComponentId = componentId;
                app.refreshInspector();
            end
            app.completePreviewUpdate(false);
            app.refreshEditCommands();
        end

        function refreshShell(app, retainHierarchy, structureId)
            % refreshShell Rebuild document surfaces, optionally retaining the current tree.
            arguments (Input)
                app (1, 1) yamada
                retainHierarchy (1, 1) logical = false
                structureId (1, 1) string = ""
            end

            app.PreviewWriteDepth = app.PreviewWriteDepth + 1;
            batch = onCleanup(@() app.endPreviewWrites());
            % Set the drawer state before measuring the preview panel geometry.
            if ~retainHierarchy && strlength(app.HierarchyRenameId) > 0
                app.endHierarchyRename(false);
            end
            if ~retainHierarchy
                app.refreshHierarchy();
            end
            app.refreshPalette();
            app.refreshDiagnostics(app.Document.Diagnostics);
            drawnow;
            applied = false;
            if strlength(structureId) > 0
                app.cancelOverlayRefresh();
                app.PreviewGeometry = struct();
                app.ReparentRevision = app.ReparentRevision + 1;
                app.InteractionComponentId = "";
                app.InteractionKind = "";
                if ~isempty(app.RootResizeGuide) && isvalid(app.RootResizeGuide), delete(app.RootResizeGuide); end
                [applied, diagnostics, app.PreviewHandles] = app.PreviewRenderer.synchronizeStructure( ...
                    app.Document, app.PreviewHandles, structureId);
                if applied
                    app.publishPreviewReports(diagnostics);
                    app.restorePreviewTabSelections();
                end
            end
            if ~applied, app.refreshPreview(); end
            app.refreshInspector();
            app.refreshEditCommands();
            app.refreshTitle();
            if ~isempty(app.CallbackDialog) && isvalid(app.CallbackDialog)
                app.CallbackDialog.refresh();
            end
            % Publish one settled snapshot after all shell surfaces are updated.
            clear batch
            app.completePreviewUpdate(true);
        end

        function refreshViews(app, request)
            % refreshViews Update only invalidated surfaces after an accepted property transaction.
            arguments (Input)
                app (1, 1) yamada
                request (1, 1) yamada.ui.RefreshRequest
            end
            if request.Kind ~= "properties" || app.previewHandleCount() == 0
                app.refreshShell();
                return
            end
            app.PreviewWriteDepth = app.PreviewWriteDepth + 1;
            batch = onCleanup(@() app.endPreviewWrites());
            % Invalidate gestures before applying setters that can trigger native layout.
            app.ReparentRevision = app.ReparentRevision + 1;
            app.InteractionComponentId = "";
            app.InteractionKind = "";
            if ~isempty(app.RootResizeGuide) && isvalid(app.RootResizeGuide), delete(app.RootResizeGuide); end
            [applied, diagnostics, geometryChanged, app.PreviewHandles] = app.PreviewRenderer.synchronize( ...
                app.Document, app.PreviewHandles, request);
            if ~applied
                app.refreshPreview();
            else
                app.publishPreviewReports(diagnostics);
                % Scoped reconstruction retains the overlay but may replace tab-native handles.
                app.restorePreviewTabSelections();
            end
            app.refreshInspector();
            app.refreshEditCommands();
            app.refreshTitle();
            if ~isempty(app.CallbackDialog) && isvalid(app.CallbackDialog), app.CallbackDialog.refresh(); end
            % All native writes precede the single stable geometry publication.
            clear batch
            app.completePreviewUpdate(~applied || geometryChanged);
            if isappdata(app.UIFigure, "yamadaPerformanceMeasurement") && getappdata(app.UIFigure, "yamadaPerformanceMeasurement")
                setappdata(app.UIFigure, "yamadaPreviewStatistics", app.PreviewRenderer.statistics());
            end
        end

        function refreshPalette(app)
            % refreshPalette Populate the palette from eligible registry definitions.
            arguments (Input)
                app (1, 1) yamada
            end

            % Keep the palette deterministic while retaining registry categories.
            rows = cell(0, 2);
            paletteIds = strings(1, 0);
            variantIds = app.Registry.listVariantIds();
            for index = 1:numel(variantIds)
                variantId = variantIds(index);
                definition = app.Registry.getById(variantId);
                if ~app.isPaletteDefinition(definition)
                    continue
                end
                category = definition.Category;
                rows(end + 1, :) = {char(definition.DisplayName), char(category)}; %#ok<AGROW>
                paletteIds(end + 1) = variantId; %#ok<AGROW>
            end
            app.PaletteVariantIds = paletteIds;
            app.PaletteTable.Data = rows;
        end

        function paletteSelectionChanged(app, event)
            % paletteSelectionChanged Store the selected palette factory name.
            arguments (Input)
                app (1, 1) yamada
                event
            end

            % CellSelectionCallback may report an empty selection after refresh.
            app.SelectedPaletteId = "";
            if isempty(event.Indices)
                app.refreshEditCommands();
                return
            end
            row = event.Indices(1, 1);
            if row <= size(app.PaletteTable.Data, 1)
                app.SelectedPaletteId = app.PaletteVariantIds(row);
            end
            app.refreshEditCommands();
        end

        function paletteDoubleClicked(app, event)
            % paletteDoubleClicked Insert the explicitly double-clicked palette item.
            arguments (Input)
                app (1, 1) yamada
                event
            end

            interaction = event.InteractionInformation;
            row = interaction.Row;
            if isempty(row)
                return
            end
            if row >= 1 && row <= numel(app.PaletteVariantIds)
                app.SelectedPaletteId = app.PaletteVariantIds(row);
                app.addComponentButtonPushed();
            end
        end

        function addComponentButtonPushed(app)
            % addComponentButtonPushed Insert the selected palette component.
            arguments (Input)
                app (1, 1) yamada
            end

            if strlength(app.SelectedPaletteId) == 0
                return
            end
            release = app.beginOperation("Add", true);
            if isempty(release), return, end
            definition = app.Registry.getById(app.SelectedPaletteId);
            parent = app.insertionParent(app.SelectedPaletteId);
            if isempty(parent)
                app.setStatus("Select a compatible parent before adding a component.");
                return
            end
            try
                component = app.Document.insertComponent(definition.Factory, parent.Id, definition.CreationArguments);
            catch exception
                app.setStatus(string(exception.message));
                app.refreshEditCommands();
                return
            end
            app.SelectedComponentId = component.Id;
            app.completeEdit(@() app.refreshShell(false, component.Id), "Added " + component.Name);
            app.PreviewOwnsKeyboard = true;
            app.KeyboardFocusMoved = false;
            app.focusEditorControl(app.InteractionOverlay);
        end

        function deleteComponentButtonPushed(app, id)
            % deleteComponentButtonPushed Delete the selected component and its descendants.
            arguments (Input)
                app (1, 1) yamada
                id (1, 1) string = app.SelectedComponentId
            end

            release = app.beginOperation("Delete", true);
            if isempty(release), return, end
            app.deleteComponent(id);
        end

        function deleteComponent(app, id)
            % deleteComponent Delete one component subtree under the caller's operation claim.
            arguments (Input)
                app (1, 1) yamada
                id (1, 1) string
            end

            if isempty(app.Document), return, end
            component = app.Document.getComponent(id);
            if isempty(component)
                return
            end
            parentId = component.ParentId;
            selectedNode = app.HierarchyTree.SelectedNodes;
            retainHierarchy = isscalar(selectedNode) && isvalid(selectedNode) && ...
                string(selectedNode.NodeData) == component.Id && ...
                isa(selectedNode.Parent, "matlab.ui.container.TreeNode");
            try
                app.Document.removeSubtree(component.Id);
            catch exception
                app.setStatus(string(exception.message));
                app.refreshEditCommands();
                return
            end
            app.SelectedComponentId = parentId;
            app.completeEdit(@() app.refreshAfterDeletion(selectedNode, retainHierarchy), ...
                "Deleted " + component.Name);
        end

        function refreshAfterDeletion(app, selectedNode, retainHierarchy)
            % refreshAfterDeletion Update views after a deletion, keeping unaffected tree branches when possible.
            arguments (Input)
                app (1, 1) yamada
                selectedNode
                retainHierarchy (1, 1) logical
            end

            if retainHierarchy
                % Keep unaffected branches expanded and move selection to the parent.
                parentNode = selectedNode.Parent;
                delete(selectedNode);
                app.HierarchyTree.SelectedNodes = parentNode;
            end
            app.refreshShell(retainHierarchy);
            if retainHierarchy
                app.focusEditorControl(app.HierarchyTree);
            end
        end

        function state = clipboardAvailability(app, action, id)
            % clipboardAvailability Share model preflight and reasons across all UI entry points.
            arguments (Input)
                app (1, 1) yamada
                action (1, 1) string
                id (1, 1) string
            end
            arguments (Output)
                state (1, 1) struct
            end
            state = struct("Enabled", false, "Reason", "No component is available.");
            if action == "Add Colorbar"
                state = struct("Enabled",false,"Reason","Select an editable axes without a ColorBar.");
                if isempty(app.Document) || app.HierarchyRenameId ~= "" || app.IsReloading, return, end
                parent = app.Document.getComponent(id);
                if ~isempty(parent) && parent.IsEditable
                    definition = app.Registry.get("colorbar");
                    state.Enabled = yamada.model.SubtreePlacementPlanner.accepts(app.Document,parent,definition);
                end
                return
            end
            if isempty(app.Document) || strlength(app.HierarchyRenameId) > 0 || app.IsReloading, return, end
            if action == "Delete"
                state = yamada.model.DocumentEditAvailability.deletion(app.Document, id);
            else
                state = app.Clipboard.availability(action, app.Document, id);
            end
        end

        function position = clipboardPosition(app, id)
            % clipboardPosition Capture model-local preview pixels for grid-to-absolute paste.
            arguments (Input)
                app (1, 1) yamada
                id (1, 1) string
            end
            arguments (Output)
                position double
            end
            position = [];
            if app.previewHandleCount() == 0 || ~isKey(app.PreviewHandles, id), return, end
            preview = app.PreviewHandles(id);
            if ~isempty(preview) && isvalid(preview) && isprop(preview, "Position")
                value = double(preview.Position);
                if numel(value) == 4 && all(isfinite(value)) && all(value(3:4) > 0), position = value; end
            end
        end

        function clipboardCommand(app, action, id)
            % clipboardCommand Execute one revalidated action and refresh after successful mutation.
            arguments (Input)
                app (1, 1) yamada
                action (1, 1) string
                id (1, 1) string
            end
            % Claim before revalidating so the checked state stays current until the commit.
            release = app.beginOperation(action, true);
            if isempty(release), return, end
            state = app.clipboardAvailability(action, id);
            if ~state.Enabled
                app.setStatus(state.Reason);
                return
            end
            if action == "Delete"
                % The deletion runs under this claim rather than claiming again.
                app.deleteComponent(id);
                return
            end
            try
                if action == "Add Colorbar"
                    component = app.Document.insertComponent("colorbar",id,{},true);
                    app.SelectedComponentId = component.Id;
                    refresh = @() app.refreshShell();
                    status = "Added " + component.Name;
                elseif action == "Copy"
                    app.Clipboard.copy(app.Document, id, app.clipboardPosition(id));
                    refresh = @() app.refreshEditCommands();
                    status = action + " completed.";
                elseif action == "Cut"
                    parentId = app.Document.getComponent(id).ParentId;
                    app.Clipboard.cut(app.Document, id, app.clipboardPosition(id));
                    app.SelectedComponentId = parentId;
                    refresh = @() app.refreshShell();
                    status = action + " completed.";
                else
                    component = app.Clipboard.paste(app.Document, id);
                    app.SelectedComponentId = component.Id;
                    refresh = @() app.refreshShell(false, component.Id);
                    status = action + " completed.";
                end
            catch exception
                app.setStatus(string(exception.message));
                app.refreshEditCommands();
                return
            end
            app.completeEdit(refresh, status);
        end

        function undoButtonPushed(app)
            % undoButtonPushed Undo the most recent model edit.
            arguments (Input)
                app (1, 1) yamada
            end

            release = app.beginOperation("Undo", true);
            if isempty(release), return, end
            edit = struct("Kind", "");
            if app.Document.canUndo(), edit = app.Document.History{app.Document.HistoryIndex}; end
            try
                app.Document.undo();
            catch exception
                app.setStatus(string(exception.message));
                return
            end
            app.completeEdit(@() app.refreshAfterHistory(edit), "Undid last edit.");
        end

        function redoButtonPushed(app)
            % redoButtonPushed Redo the next model edit.
            arguments (Input)
                app (1, 1) yamada
            end

            release = app.beginOperation("Redo", true);
            if isempty(release), return, end
            edit = struct("Kind", "");
            if app.Document.canRedo(), edit = app.Document.History{app.Document.HistoryIndex + 1}; end
            try
                app.Document.redo();
            catch exception
                app.setStatus(string(exception.message));
                return
            end
            app.completeEdit(@() app.refreshAfterHistory(edit), "Redid edit.");
        end

        function refreshAfterHistory(app, edit)
            % refreshAfterHistory Update only the views that one replayed history entry invalidated.
            arguments (Input)
                app (1, 1) yamada
                edit (1, 1) struct
            end

            retainHierarchy = edit.Kind == "rename";
            app.ensureSelectionExists();
            if retainHierarchy, app.refreshHierarchyLabels(); end
            if edit.Kind == "axes-inspector"
                app.refreshViews(yamada.ui.RefreshRequest("properties",edit.ComponentId,edit.Paths));
            elseif any(edit.Kind == ["callback", "rename"]) && app.keepPreview(edit.Kind)
                % History already restored exact current source without rebuilding Preview.
                app.refreshSourceViews();
            else
                app.refreshShell(retainHierarchy);
            end
        end

        function editorKeyPressed(app, event)
            % editorKeyPressed Dispatch keys that cannot use native menu accelerators.
            arguments (Input)
                app (1, 1) yamada
                event
            end

            modifiers = string(event.Modifier);
            % Inline name editing owns its confirmation and cancellation keys.
            if strlength(app.HierarchyRenameId) > 0
                if strcmpi(event.Key, "escape")
                    app.endHierarchyRename();
                elseif strcmpi(event.Key, "return") || strcmpi(event.Key, "enter")
                    app.commitHierarchyRename();
                end
                return
            end
            % CurrentObject tracks clicks, so Tab invalidates its keyboard ownership.
            if strcmpi(event.Key, "tab")
                app.KeyboardFocusMoved = true;
                app.PreviewOwnsKeyboard = false;
                return
            end
            % Native uihtml clicks leave CurrentObject empty; retain the explicit surface owner.
            previewOwnsKeyboard = ~app.KeyboardFocusMoved && app.PreviewOwnsKeyboard;
            current = app.UIFigure.CurrentObject;
            while previewOwnsKeyboard && ~isempty(current) && isvalid(current)
                if isequal(current, app.InspectorPanel)
                    previewOwnsKeyboard = false;
                    break
                end
                if ~isprop(current, "Parent"), break, end
                current = current.Parent;
            end
            if strcmpi(event.Key, "f2") && isempty(modifiers) && ...
                    app.hierarchyOwnsKeyboard()
                app.beginHierarchyRename();
            elseif strcmpi(event.Key, "f5") && isempty(modifiers)
                app.reloadSourceRequested();
            elseif strcmpi(event.Key, "delete") && isempty(modifiers)
                if app.hierarchyOwnsKeyboard() || previewOwnsKeyboard, app.deleteComponentButtonPushed(); end
            end
        end

        function invokeAccelerator(app, key)
            % invokeAccelerator Forward iframe keys to the registered native menu action.
            arguments (Input)
                app (1, 1) yamada
                key (1, 1) string
            end
            % Keyboard events do not bubble from uihtml into the parent document.
            items = findall(app.UIFigure, "Type", "uimenu", "Accelerator", key);
            if isscalar(items) && string(items.Enable) == "on" && string(items.Visible) == "on"
                callback = items.MenuSelectedFcn;
                if isa(callback, "function_handle"), callback(items, []); end
            end
        end

        function editorPointerPressed(app)
            % editorPointerPressed Restore click-based keyboard ownership after a pointer action.
            arguments (Input)
                app (1, 1) yamada
            end

            app.KeyboardFocusMoved = false;
            app.PreviewOwnsKeyboard = false;
        end

        function result = hierarchyOwnsKeyboard(app)
            % hierarchyOwnsKeyboard Recognize both the tree and its clicked nodes as shortcut owners.
            arguments (Input)
                app (1, 1) yamada
            end
            arguments (Output)
                result (1, 1) logical
            end

            result = false;
            if app.KeyboardFocusMoved, return, end
            current = app.UIFigure.CurrentObject;
            while ~isempty(current) && isvalid(current)
                if isequal(current, app.HierarchyTree)
                    result = true;
                    return
                end
                if ~isprop(current, "Parent"), return, end
                current = current.Parent;
            end
        end

        function hierarchyClicked(app, event)
            % hierarchyClicked Start inline editing on a second click of the same selected node.
            arguments (Input)
                app (1, 1) yamada
                event
            end

            information = event.InteractionInformation;
            node = information.Node;
            if isempty(node), app.HierarchyClickId = ""; return, end
            id = string(node.NodeData);
            repeated = app.HierarchyClickId == id;
            app.HierarchyClickId = id;
            app.HierarchyClickLocation = information.Location;
            if repeated && app.SelectedComponentId == id
                app.beginHierarchyRename(event);
            end
        end

        function beginHierarchyRename(app, event)
            % beginHierarchyRename Overlay a name-only text editor within the hierarchy view.
            arguments (Input)
                app (1, 1) yamada
                event = []
            end

            app.endHierarchyRename(false);
            component = app.selectedComponent();
            if isempty(component) || ~component.IsEditable, return, end
            treePosition = getpixelposition(app.HierarchyTree);
            point = [16 treePosition(4) - 16];
            if ~isempty(event)
                information = event.InteractionInformation;
                if isempty(information.Node) || string(information.Node.NodeData) ~= component.Id, return, end
                point = information.Location;
            elseif app.HierarchyClickId == component.Id
                point = app.HierarchyClickLocation;
            end
            % Keep the editor reachable even after selection through Preview or the keyboard.
            height = 24;
            y = max(1, min(treePosition(4) - height, point(2) - height / 2));
            app.HierarchyRenameId = component.Id;
            app.HierarchyRenameText = component.Name;
            app.HierarchyRenameField = uieditfield(app.HierarchyPanel, "text", ...
                "Position", [treePosition(1) + 20 treePosition(2) + y max(30, treePosition(3) - 24) height], ...
                "Value", component.Name, "Tag", "yamada-hierarchy-rename", ...
                "ValueChangingFcn", @(~, change) app.hierarchyRenameChanging(change), ...
                "ValueChangedFcn", @(~, change) app.commitHierarchyRename(change.Value));
            app.refreshEditCommands();
            app.focusEditorControl(app.HierarchyRenameField);
        end

        function hierarchyRenameChanging(app, event)
            % hierarchyRenameChanging Retain live text for Enter before the native value commits.
            arguments (Input)
                app (1, 1) yamada
                event
            end

            app.HierarchyRenameText = string(event.Value);
        end

        function commitHierarchyRename(app, name)
            % commitHierarchyRename Apply one validated model transaction and retain the existing tree.
            arguments (Input)
                app (1, 1) yamada
                name (1, 1) string = app.HierarchyRenameText
            end

            if strlength(app.HierarchyRenameId) == 0, return, end
            release = app.beginOperation("Rename", true);
            if isempty(release), return, end
            try
                app.Document.renameComponent(app.HierarchyRenameId, name);
            catch exception
                app.setStatus(string(exception.message));
                app.HierarchyRenameField.Tooltip = string(exception.message);
                app.HierarchyRenameField.BackgroundColor = [1 0.88 0.88];
                app.focusEditorControl(app.HierarchyRenameField);
                return
            end
            app.completeEdit(@() app.refreshAfterRename(), "Renamed component to " + name + ".");
        end

        function refreshAfterRename(app)
            % refreshAfterRename Close the rename editor and update names without rebuilding the tree.
            arguments (Input)
                app (1, 1) yamada
            end

            app.endHierarchyRename();
            app.refreshHierarchyLabels();
            if app.keepPreview("rename")
                app.refreshSourceViews();
            else
                app.refreshShell(true);
            end
        end

        function endHierarchyRename(app, restoreFocus)
            % endHierarchyRename Cancel the text editor without changing document state.
            arguments (Input)
                app (1, 1) yamada
                restoreFocus (1, 1) logical = true
            end

            app.HierarchyRenameId = "";
            if ~isempty(app.HierarchyRenameField) && isvalid(app.HierarchyRenameField)
                delete(app.HierarchyRenameField);
            end
            app.HierarchyRenameField = matlab.ui.control.EditField.empty;
            app.refreshEditCommands();
            if restoreFocus
                app.KeyboardFocusMoved = false;
                app.UIFigure.CurrentObject = app.HierarchyTree;
                app.focusEditorControl(app.HierarchyTree);
            end
        end

        function refreshHierarchyLabels(app)
            % refreshHierarchyLabels Update names without losing expansion, selection or scroll position.
            arguments (Input)
                app (1, 1) yamada
            end

            nodes = findall(app.HierarchyTree, "Type", "uitreenode");
            for node = nodes(:)'
                component = app.Document.getComponent(string(node.NodeData));
                if ~isempty(component)
                    node.Text = component.Name + " (" + component.Factory + ")";
                end
            end
        end

        function refreshEditCommands(app)
            % refreshEditCommands Synchronize palette and edit command enablement.
            arguments (Input)
                app (1, 1) yamada
            end

            if isempty(app.Document)
                return
            end
            app.updateSaveState();
            app.updateReloadState();
            if strlength(app.HierarchyRenameId) > 0
                for item = app.ClipboardMenuItems(:)', item.Enable = "off"; end
                app.DeleteMenuItem.Enable = "off";
                app.EditUndoMenuItem.Enable = "off";
                app.EditRedoMenuItem.Enable = "off";
                app.UndoTool.Enable = "off";
                app.RedoTool.Enable = "off";
                return
            end
            component = app.selectedComponent();
            actions = ["Copy", "Cut", "Paste"];
            descriptions = strings(1, numel(actions));
            for index = 1:numel(actions)
                state = app.clipboardAvailability(actions(index), app.SelectedComponentId);
                app.ClipboardMenuItems(index).Enable = state.Enabled;
                app.ClipboardMenuItems(index).UserData = state;
                descriptions(index) = actions(index) + ": " + state.Reason;
                if state.Enabled, descriptions(index) = actions(index) + ": available"; end
            end
            app.StatusLabel.Tooltip = strjoin(descriptions, newline);
            canDelete = ~isempty(component) && component.Id ~= app.Document.RootComponentId;
            app.DeleteMenuItem.Enable = "off";
            if canDelete
                app.DeleteMenuItem.Enable = "on";
            end
            app.UndoTool.Enable = "off";
            app.RedoTool.Enable = "off";
            app.EditUndoMenuItem.Enable = "off";
            app.EditRedoMenuItem.Enable = "off";
            if app.Document.canUndo()
                app.UndoTool.Enable = "on";
                app.EditUndoMenuItem.Enable = "on";
            end
            if app.Document.canRedo()
                app.RedoTool.Enable = "on";
                app.EditRedoMenuItem.Enable = "on";
            end
        end

        function parent = insertionParent(app, variantId)
            % insertionParent Find the nearest selected ancestor accepting a variant.
            arguments (Input)
                app (1, 1) yamada
                variantId string
            end
            arguments (Output)
                parent
            end

            parent = [];
            if strlength(variantId) == 0 || isempty(app.Document)
                return
            end
            definition = app.Registry.getById(variantId);
            candidate = app.selectedComponent();
            while ~isempty(candidate)
                if any(definition.AllowedParentFactories == candidate.Factory)
                    parent = candidate;
                    return
                end
                if strlength(candidate.ParentId) == 0
                    return
                end
                candidate = app.Document.getComponent(candidate.ParentId);
            end
        end

        function result = isPaletteDefinition(~, definition)
            % isPaletteDefinition Report whether a variant is in the initial edit scope.
            arguments (Input)
                ~
                definition (1, 1) yamada.model.ComponentDefinition
            end
            arguments (Output)
                result (1, 1) logical
            end

            result = ~definition.IsRoot;
            result = result && ~definition.IsProgrammaticOnly && ...
                definition.Category ~= "FigureTools" && ...
                ~definition.RequiresParentComponent;
        end

        function ensureSelectionExists(app)
            % ensureSelectionExists Move selection to the root after undoable removal.
            arguments (Input)
                app (1, 1) yamada
            end
            if isempty(app.selectedComponent())
                app.SelectedComponentId = app.Document.RootComponentId;
            end
        end

        function refreshHierarchy(app)
            % refreshHierarchy Rebuild the component browser from parent links.
            arguments (Input)
                app (1, 1) yamada
            end

            % Delete old nodes so the browser cannot retain stale model identities.
            if isempty(app.HierarchyContextMenu)
                app.HierarchyContextMenu = yamada.ui.HierarchyContextMenu(app.UIFigure, ...
                    app.HierarchyTree, @() app.Document, ...
                    @(id) app.manageCallbacksRequested(id), ...
                    @(action, id) app.clipboardCommand(action, id), ...
                    @(action, id) app.clipboardAvailability(action, id));
            end
            app.HierarchyContextMenu.reset();
            delete(app.HierarchyTree.Children);
            if isempty(app.Document) || strlength(app.Document.RootComponentId) == 0
                return
            end
            root = app.Document.getComponent(app.Document.RootComponentId);
            app.addHierarchyNode([], root);
            app.synchronizeHierarchySelection();
        end

        function synchronizeHierarchySelection(app)
            % synchronizeHierarchySelection Reveal the selected component using existing tree nodes.
            arguments (Input)
                app (1, 1) yamada
            end

            % Selection does not rebuild branches or move keyboard focus from Preview.
            nodes = findall(app.HierarchyTree, "Type", "uitreenode");
            for node = nodes(:)'
                if ~isequal(string(node.NodeData), app.SelectedComponentId), continue, end
                parent = node.Parent;
                while isa(parent, "matlab.ui.container.TreeNode")
                    expand(parent);
                    parent = parent.Parent;
                end
                app.HierarchyTree.SelectedNodes = node;
                scroll(app.HierarchyTree, node);
                return
            end
        end

        function manageCallbacksRequested(app, componentId)
            % manageCallbacksRequested Resolve callback availability for the explicit context target.
            arguments (Input)
                app (1, 1) yamada
                componentId (1, 1) string
            end

            % Keep command routing independent of the active Inspector selection.
            component = app.Document.getComponent(componentId);
            if isempty(component), return, end
            if ~isempty(app.CallbackDialog) && isvalid(app.CallbackDialog) && ...
                    app.CallbackDialog.isOpen() && app.CallbackDialogTargetId == componentId
                app.CallbackDialog.focus();
                return
            end
            app.closeCallbackDialog();
            document = app.Document;
            app.CallbackDialogTargetId = componentId;
            app.CallbackDialog = yamada.ui.CallbackManagerDialog(component.Name, ...
                @() document.callbackStates(componentId), ...
                @(name, action, handler) app.callbackActionRequested(componentId, name, action, handler), ...
                @() app.Document == document && ~isempty(document.getComponent(componentId)), ...
                true, @() app.reloadSourceRequested(), ...
                @(name) document.callbackTargets(componentId, name), ...
                @(name) yamada.source.CallbackMethodTargets.defaultName(document, componentId, name), ...
                @yamada.ui.CallbackManagerDialog.promptName, @() document.callbackRevision());
        end

        function closeCallbackDialog(app)
            % closeCallbackDialog Release transient callback UI before replacing document state.
            arguments (Input)
                app (1, 1) yamada
            end
            if ~isempty(app.CallbackDialog) && isvalid(app.CallbackDialog), delete(app.CallbackDialog), end
            app.CallbackDialog = yamada.ui.CallbackManagerDialog.empty;
            app.CallbackDialogTargetId = "";
        end

        function message = callbackActionRequested(app, componentId, name, action, handler)
            % callbackActionRequested Apply one revision-checked callback transaction and refresh availability.
            arguments (Input)
                app (1, 1) yamada
                componentId (1, 1) string
                name (1, 1) string
                action (1, 1) string
                handler (1, 1) string = ""
            end
            arguments (Output)
                message (1, 1) string
            end
            message = "";
            release = app.beginOperation("Callback edit", true);
            if isempty(release)
                message = string(app.StatusLabel.Text);
                return
            end
            try
                app.Document.applyCallbackAction(componentId, name, action, handler);
            catch exception
                message = string(exception.message);
                return
            end
            app.completeEdit(@() app.refreshAfterCallbackEdit());
        end

        function refreshAfterCallbackEdit(app)
            % refreshAfterCallbackEdit Update source-dependent views after a callback edit.
            arguments (Input)
                app (1, 1) yamada
            end

            if app.keepPreview("callback")
                app.refreshSourceViews(false);
            else
                app.refreshShell(true);
            end
        end

        function refreshSourceViews(app, refreshDialog)
            % refreshSourceViews Refresh names and source-dependent controls while preserving preview geometry.
            arguments (Input)
                app (1, 1) yamada
                refreshDialog (1, 1) logical = true
            end
            % The model transaction has already published current source bindings and diagnostics.
            app.refreshInspector();
            app.refreshDiagnostics(app.Document.Diagnostics);
            app.refreshEditCommands();
            app.refreshTitle();
            root = app.Document.getComponent(app.Document.RootComponentId);
            if ~isempty(root)
                title = "Safe preview: " + root.Name;
                if string(app.PreviewPanel.Title) ~= title, app.PreviewPanel.Title = title; end
            end
            app.ReparentRevision = app.ReparentRevision + 1;
            app.InteractionComponentId = "";
            app.InteractionKind = "";
            % Publish only availability and command revisions using existing measured regions.
            if refreshDialog && ~isempty(app.CallbackDialog) && isvalid(app.CallbackDialog)
                app.CallbackDialog.refresh();
            end
            app.completePreviewUpdate(false);
        end

        function node = addHierarchyNode(app, parentNode, component)
            % addHierarchyNode Add a component and its descendants to the tree.
            arguments (Input)
                app (1, 1) yamada
                parentNode
                component (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                node matlab.ui.container.TreeNode
            end

            label = component.Name + " (" + component.Factory + ")";
            if isempty(parentNode)
                node = uitreenode(app.HierarchyTree, "Text", label, "NodeData", component.Id);
            else
                node = uitreenode(parentNode, "Text", label, "NodeData", component.Id);
            end
            % Menu branches are reserved for the dedicated menu editor.
            for childId = component.Children
                child = app.Document.getComponent(childId);
                if any(child.Factory == ["uimenu", "uicontextmenu"]), continue, end
                app.addHierarchyNode(node, child);
            end
        end

        function kept = keepPreview(app, kind)
            % keepPreview Keep the drawn Preview after a source-only edit and publish its reports with current names.
            arguments (Input)
                app (1, 1) yamada
                kind (1, 1) string {mustBeMember(kind, ["callback", "rename"])}
            end
            arguments (Output)
                kept (1, 1) logical
            end
            if kind == "rename"
                [kept, diagnostics] = app.PreviewRenderer.acknowledgeRenameChanges(app.Document);
            else
                [kept, diagnostics] = app.PreviewRenderer.acknowledgeCallbackChanges(app.Document);
            end
            if kept, app.Document.presentPreview(diagnostics); end
        end

        function publishPreviewReports(app, reports)
            % publishPreviewReports Show the reports of the surface just drawn.
            %   Call it before any further view work, because the surface stays on
            %   screen when that work fails.
            arguments (Input)
                app (1, 1) yamada
                reports yamada.model.Diagnostic
            end
            app.Document.presentPreview(reports);
            app.refreshDiagnostics(app.Document.Diagnostics);
        end

        function endPreviewReports(app)
            % endPreviewReports End the Preview reports of a document whose drawn surface the editor discards.
            %   A caller may still hold the document after the editor replaces it or closes.
            arguments (Input)
                app (1, 1) yamada
            end
            if ~isempty(app.Document) && isvalid(app.Document)
                app.Document.presentPreview(yamada.model.Diagnostic.empty);
            end
        end

        function discardPreview(app)
            % discardPreview Remove the drawn surface together with the reports that describe it.
            arguments (Input)
                app (1, 1) yamada
            end
            % Invalidate queued work before any of its native handles are released.
            app.cancelOverlayRefresh();
            app.PreviewGeometry = struct();
            app.PreviewLayoutPending = true;
            app.ReparentRevision = app.ReparentRevision + 1;
            app.InteractionComponentId = "";
            app.InteractionKind = "";
            if ~isempty(app.RootResizeGuide) && isvalid(app.RootResizeGuide), delete(app.RootResizeGuide); end

            % The preview is disposable editor state and never shares opened handles.
            delete(app.PreviewScrollPanel.Children);
            app.PreviewHandles = dictionary(string([]), gobjects(0));
            app.PreviewPanel.Title = "Safe preview";
            app.endPreviewReports();
        end

        function refreshPreview(app)
            % refreshPreview Render registered component data without running input code.
            arguments (Input)
                app (1, 1) yamada
            end
            % The reports end with the surface they describe, also when the new render fails.
            app.discardPreview();
            if isempty(app.Document), return, end
            if strlength(app.Document.RootComponentId) == 0
                app.refreshDiagnostics(app.Document.Diagnostics);
                return
            end
            root = app.Document.getComponent(app.Document.RootComponentId);
            app.PreviewPanel.Title = "Safe preview: " + root.Name;
            try
                [app.PreviewHandles, diagnostics, app.PreviewCanvas] = app.PreviewRenderer.render( ...
                    app.Document, app.PreviewScrollPanel);
            catch exception
                % An unfinished surface has no reports, so it is not shown.
                delete(app.PreviewScrollPanel.Children);
                rethrow(exception)
            end
            app.publishPreviewReports(diagnostics);
            app.restorePreviewTabSelections();
            app.createInteractionOverlay();
        end

        function layoutPreviewCanvas(app)
            % layoutPreviewCanvas Size the scroll host and center its padded canvas.
            arguments (Input)
                app (1, 1) yamada
            end

            if isempty(app.PreviewScrollPanel) || ~isvalid(app.PreviewScrollPanel)
                return
            end
            innerSize = double(app.PreviewPanel.InnerPosition(3:4));
            if any(double(app.PreviewScrollPanel.Position(3:4)) ~= innerSize)
                app.PreviewScrollPanel.Position(3:4) = innerSize;
            end
            if isempty(app.PreviewCanvas) || ~isvalid(app.PreviewCanvas)
                return
            end
            if ~isfield(app.PreviewGeometry, "Bounds"), return, end
            frame = app.PreviewCanvas.Parent;
            content = frame.Parent;
            viewport = double(app.PreviewScrollPanel.InnerPosition(3:4));
            app.PreviewEditingBounds = app.calculatePreviewEditingBounds();
            canvasSize = double(app.PreviewCanvas.Position(3:4));
            workspaceStart = min([-1 -1], app.PreviewEditingBounds(1:2));
            workspaceEnd = max(canvasSize + 1, ...
                app.PreviewEditingBounds(1:2) + app.PreviewEditingBounds(3:4));
            workspaceSize = workspaceEnd - workspaceStart;
            % Include stranded component outlines while preserving the actual figure size.
            contentSize = max(viewport, workspaceSize + 24);
            if ~isequal(double(content.Position(3:4)), contentSize)
                content.Position(3:4) = contentSize;
            end
            origin = floor((contentSize - workspaceSize) ./ 2) + 1;
            frameOrigin = origin - workspaceStart - 1;
            if ~isequal(double(frame.Position(1:2)), frameOrigin)
                frame.Position(1:2) = frameOrigin;
            end
            if ~isempty(app.InteractionOverlay) && isvalid(app.InteractionOverlay)
                canvasOrigin = frame.Position(1:2) + app.PreviewCanvas.Position(1:2) - 1;
                overlayPosition = [ ...
                    canvasOrigin + app.PreviewEditingBounds(1:2) ...
                    app.PreviewEditingBounds(3:4)];
                if ~isequal(double(app.InteractionOverlay.Position), overlayPosition)
                    app.InteractionOverlay.Position = overlayPosition;
                end
            end

            % Mark the fixed viewport boundary before the native scroll tracks.
            scrollbarWidth = 17; % Native R2024a Windows scroll track width.
            if contentSize(2) > viewport(2)
                app.PreviewVerticalDivider.Position = [max(1, innerSize(1) - ...
                    scrollbarWidth) 1 2 max(1, innerSize(2) - scrollbarWidth)];
                app.PreviewVerticalDivider.Visible = "on";
            else
                app.PreviewVerticalDivider.Visible = "off";
            end
            if contentSize(1) > viewport(1)
                app.PreviewHorizontalDivider.Position = [1 scrollbarWidth ...
                    max(1, innerSize(1) - scrollbarWidth) 2];
                app.PreviewHorizontalDivider.Visible = "on";
            else
                app.PreviewHorizontalDivider.Visible = "off";
            end
        end

        function bounds = calculatePreviewEditingBounds(app)
            % calculatePreviewEditingBounds Include visible components beyond the root figure.
            arguments (Input)
                app (1, 1) yamada
            end
            arguments (Output)
                bounds (1, 4) double
            end

            minimum = [0 0];
            maximum = double(app.PreviewCanvas.Position(3:4));
            activeGridId = yamada.model.ActiveGridResolver.resolve( ...
                app.Document, app.SelectedComponentId);
            if isa(app.PreviewHandles, "dictionary")
                ids = sort(keys(app.PreviewHandles))';
                for index = 1:numel(ids)
                    preview = app.PreviewHandles(ids(index));
                    if ~isvalid(preview) || ~isprop(preview, "Position") || ...
                            ~app.isVisibleInSelectedTab(ids(index))
                        continue
                    end
                    rectangle = app.previewBounds(ids(index));
                    if any(~isfinite(rectangle)) || any(rectangle(3:4) <= 0)
                        continue
                    end
                    % Keep active-grid settings buttons outside the figure's resize handles.
                    margin = 6;
                    if ids(index) == activeGridId
                        margin = 14;
                    end
                    minimum = min(minimum, floor(rectangle(1:2)) - margin);
                    maximum = max(maximum, ceil(rectangle(1:2) + rectangle(3:4)) + margin);
                end
            end
            bounds = [minimum maximum - minimum];
        end

        function createInteractionOverlay(app)
            % createInteractionOverlay Add the transparent SVG editing surface.
            arguments (Input)
                app (1, 1) yamada
            end

            % The overlay owns pointer capture and never changes preview controls.
            app.LastOverlayValue = struct();
            overlayPath = fullfile(fileparts(mfilename("fullpath")), ...
                "resources", "EditorInteractionOverlay.html");
            app.InteractionOverlay = uihtml(app.PreviewCanvas.Parent.Parent, ...
                "HTMLSource", overlayPath, ...
                "Tag", "yamada-interaction-overlay", ...
                "HTMLEventReceivedFcn", @(~, event) ...
                app.interactionOverlayEvent(event));
        end

        function createRootResizeGuide(app)
            % createRootResizeGuide Add a disposable draft above the scroll content.
            arguments (Input)
                app (1, 1) yamada
            end

            if ~isempty(app.RootResizeGuide) && isvalid(app.RootResizeGuide)
                delete(app.RootResizeGuide);
            end
            content = app.PreviewCanvas.Parent.Parent;
            guidePath = fullfile(fileparts(mfilename("fullpath")), ...
                "resources", "RootResizeGuide.html");
            app.RootResizeGuide = uihtml(content, "HTMLSource", guidePath, ...
                "Position", [1 1 1 1], "Visible", "off", ...
                "Tag", "yamada-root-resize-guide");
        end

        function updateRootResizeGuide(app)
            % updateRootResizeGuide Position the draft at the proposed UIFigure bounds.
            arguments (Input)
                app (1, 1) yamada
            end

            if isempty(app.RootResizeGuide) || ~isvalid(app.RootResizeGuide)
                return
            end
            if isequal(app.InteractionPosition, app.InteractionStartPosition)
                app.RootResizeGuide.Visible = "off";
                return
            end

            % Both positions use the scroll content's coordinate system.
            content = app.PreviewCanvas.Parent.Parent;
            canvasPosition = double(getpixelposition(app.PreviewCanvas, true));
            contentPosition = double(getpixelposition(content, true));
            canvasOrigin = canvasPosition(1:2) - contentPosition(1:2);
            originDelta = app.InteractionPosition(1:2) - ...
                app.InteractionStartPosition(1:2);
            app.RootResizeGuide.Position = [canvasOrigin + originDelta ...
                app.InteractionPosition(3:4)];
            app.RootResizeGuide.Visible = "on";
        end

        function updateInteractionOverlay(app, reuseGeometry, settled)
            % updateInteractionOverlay Publish geometry only when catalog or native layout inputs require it.
            arguments (Input)
                app (1, 1) yamada
                reuseGeometry (1, 1) logical = false
                settled (1, 1) logical = false
            end
            if (app.PreviewUpdateDepth > 0 || app.PreviewWriteDepth > 0 || app.PreviewLayoutPending) && ~settled, return, end
            if reuseGeometry && app.reuseInteractionGeometry(false), return, end

            if isempty(app.InteractionOverlay) || ~isvalid(app.InteractionOverlay) || ...
                    ~isa(app.PreviewHandles, "dictionary")
                return
            end
            % Reserve one version before native layout can reenter publication.
            generation = app.TabLayoutGeneration;
            previousRevision = app.InteractionOverlayRevision;
            revision = previousRevision + 1;
            app.InteractionOverlayRevision = revision;
            if ~isfield(app.PreviewGeometry, "Bounds"), app.capturePreviewGeometry(); end
            app.layoutPreviewCanvas();
            components = struct("id", {}, "x", {}, "y", {}, "width", {}, ...
                "height", {}, "shape", {}, "selected", {}, "tabGroup", {}, ...
                "tabTitles", {}, "tabSelected", {}, "depth", {}, "inGrid", {}, ...
                "resizeConstraint", {});
            gridSelectionTargets = struct("id", {}, "gridId", {}, "x", {}, ...
                "y", {}, "width", {}, "height", {}, "depth", {}, "sourceOnly", {});
            ids = sort(keys(app.PreviewHandles))';
            for index = 1:numel(ids)
                componentId = ids(index);
                component = app.Document.getComponent(componentId);
                if isempty(component) || component.Id == app.Document.RootComponentId || ...
                        strlength(component.ParentId) == 0 || component.Factory == "uitab" || ...
                        ~app.isVisibleInSelectedTab(component.Id)
                    continue
                end
                parent = app.Document.getComponent(component.ParentId);
                position = component.getProperty("Position");
                if ~isempty(parent) && parent.Factory == "uigridlayout"
                    rectangle = app.previewBounds(component.Id);
                    if all(isfinite(rectangle)) && all(rectangle(3:4) > 0)
                        gridSelectionTargets(end + 1) = struct( ...
                            "id", char(component.Id), "gridId", char(parent.Id), ...
                            "x", rectangle(1), "y", rectangle(2), ...
                            "width", rectangle(3), "height", rectangle(4), ...
                            "depth", app.componentNestingDepth(component.Id), ...
                            "sourceOnly", component.isReleaseUnavailable()); %#ok<AGROW>
                    end
                    continue
                end
                sourceOnly = component.isReleaseUnavailable();
                if isempty(parent) || (~sourceOnly && ( ...
                        isempty(position) || position.ValueKind ~= "literal" || ...
                        ~isnumeric(position.LiteralValue) || numel(position.LiteralValue) ~= 4))
                    continue
                end
                rectangle = app.previewBounds(componentId);
                if componentId == app.InteractionComponentId
                    rectangle = app.interactionDisplayPosition(componentId, rectangle);
                end
                shape = "rectangle";
                constraint = "none";
                if ~sourceOnly
                    definition = app.Registry.get(component.Factory, component.CreationArguments);
                    shape = definition.overlayShapeFor(component.CreationArguments);
                    constraint = app.previewResizeConstraint(component, definition);
                end
                tabTitles = strings(1, 0);
                tabSelected = 0;
                tabGroup = ~sourceOnly && component.Factory == "uitabgroup";
                if tabGroup
                    children = component.Children;
                    for childIndex = 1:numel(children)
                        child = app.Document.getComponent(children(childIndex));
                        title = child.getProperty("Title");
                        if ~isempty(title) && title.ValueKind == "literal" && ...
                                isstring(title.LiteralValue)
                            tabTitles(end + 1) = title.LiteralValue; %#ok<AGROW>
                        else
                            tabTitles(end + 1) = ""; %#ok<AGROW>
                        end
                    end
                    preview = app.PreviewHandles(componentId);
                    if ~isempty(preview.SelectedTab)
                        selected = find(preview.Children == preview.SelectedTab, 1);
                        if ~isempty(selected)
                            tabSelected = selected;
                        end
                    end
                end
                components(end + 1) = struct( ...
                    "id", char(component.Id), "x", rectangle(1), "y", rectangle(2), ...
                    "width", rectangle(3), "height", rectangle(4), ...
                    "shape", char(shape), ...
                    "selected", component.Id == app.SelectedComponentId, ...
                    "tabGroup", tabGroup, ...
                    "tabTitles", tabTitles, "tabSelected", tabSelected, ...
                    "depth", app.componentNestingDepth(component.Id), ...
                    "inGrid", app.hasGridAncestor(component.Id), ...
                    "resizeConstraint", char(constraint)); %#ok<AGROW>
            end
            % Paint ancestor silhouettes first so nested controls receive pointer events.
            if ~isempty(components)
                [~, paintOrder] = sort([components.depth]);
                components = components(paintOrder);
            end
            app.ActiveGridId = yamada.model.ActiveGridResolver.resolve( ...
                app.Document, app.SelectedComponentId);
            if strlength(app.ActiveGridId) > 0 && ...
                    ~app.isVisibleInSelectedTab(app.ActiveGridId)
                app.ActiveGridId = "";
            end
            gridEditor = app.gridOverlayData(app.ActiveGridId, revision);
            % A selected nested grid edits its tracks while moving in its parent grid.
            placementGridId = "";
            selected = app.Document.getComponent(app.SelectedComponentId);
            if ~isempty(selected) && selected.Factory == "uigridlayout" && ...
                    selected.Id == app.ActiveGridId
                parent = app.Document.getComponent(selected.ParentId);
                if ~isempty(parent) && parent.Factory == "uigridlayout"
                    placementGridId = parent.Id;
                end
            end
            gridPlacement = app.gridOverlayData(placementGridId, revision);
            innerPosition = double(app.PreviewCanvas.InnerPosition);
            root = app.Document.getComponent(app.Document.RootComponentId);
            rootPosition = root.getProperty("Position");
            rootEditable = root.IsEditable && ~isempty(rootPosition) && ...
                rootPosition.IsEditable && rootPosition.ValueKind == "literal" && ...
                isnumeric(rootPosition.LiteralValue) && numel(rootPosition.LiteralValue) == 4;
            [dragSource, reparentTargets] = yamada.ui.ReparentOverlayDataBuilder.build(app.Document, app.PreviewHandles, app.PreviewCanvas, app.SelectedComponentId, ...
                revision, @(id) app.isVisibleInSelectedTab(id), ...
                @(id) app.gridOverlayData(id, revision), @(id) app.previewBounds(id), app.PreviewGeometry.Stamp);
            % A newer callback owns publication if layout reentered this update.
            if revision ~= app.InteractionOverlayRevision
                return
            end
            data = struct("width", innerPosition(3), ...
                "height", innerPosition(4), "surfaceBounds", app.PreviewEditingBounds, ...
                "components", components, ...
                "gridSelectionTargets", gridSelectionTargets, "gridEditor", gridEditor, ...
                "gridPlacement", gridPlacement, ...
                "dragSource", dragSource, "reparentTargets", reparentTargets, ...
                "reparentRevision", app.ReparentRevision, ...
                "measureRender", isappdata(app.UIFigure, "yamadaPerformanceMeasurement") && ...
                    getappdata(app.UIFigure, "yamadaPerformanceMeasurement"), ...
                "selectedComponentId", char(app.SelectedComponentId), ...
                "rootId", char(root.Id), "rootSelected", root.Id == app.SelectedComponentId, ...
                "rootEditable", rootEditable);
            if generation ~= app.TabLayoutGeneration, return, end
            data.nativeGeometryRevision = app.NativeGeometryRevision;
            data.geometryRevision = revision;
            comparable = data;
            comparable.geometryRevision = 0;
            comparable.gridEditor.revision = 0;
            comparable.gridPlacement.revision = 0;
            for index = 1:numel(comparable.reparentTargets)
                if isfield(comparable.reparentTargets(index).grid, "revision")
                    comparable.reparentTargets(index).grid.revision = 0;
                end
            end
            if isequaln(comparable, app.LastOverlayValue)
                app.InteractionOverlayRevision = previousRevision;
                return
            end
            app.LastOverlayValue = comparable;
            app.OverlayGeometryRevision = revision;
            app.InteractionOverlay.Data = data;
        end

        function reused = reuseInteractionGeometry(app, requireReady)
            % reuseInteractionGeometry Retain measured regions while refreshing gesture eligibility and revision.
            arguments (Input)
                app (1, 1) yamada
                requireReady (1, 1) logical = true
            end
            arguments (Output)
                reused (1, 1) logical
            end
            reused = false;
            data = app.LastOverlayValue;
            if isempty(fieldnames(data)) || isempty(app.InteractionOverlay) || ~isvalid(app.InteractionOverlay) || ...
                    string(data.selectedComponentId) ~= app.SelectedComponentId || ...
                    (requireReady && ~isempty(app.TabLayoutTimer) && isvalid(app.TabLayoutTimer) && app.TabLayoutTimer.Running == "on")
                return
            end
            if requireReady && ((strlength(string(data.gridEditor.activeGridId)) > 0 && ~data.gridEditor.geometryAvailable) || ...
                    (strlength(string(data.gridPlacement.activeGridId)) > 0 && ~data.gridPlacement.geometryAvailable))
                return
            end
            % Reuse destination geometry; command eligibility is checked only on a drop.
            for index = 1:numel(data.reparentTargets)
                parent = app.Document.getComponent(string(data.reparentTargets(index).id));
                if ~isempty(parent), data.reparentTargets(index).name = char(parent.Name); end
            end
            revision = app.InteractionOverlayRevision + 1;
            data.reparentRevision = app.ReparentRevision;
            app.LastOverlayValue = data;
            data.geometryRevision = app.OverlayGeometryRevision;
            data.gridEditor.revision = revision;
            data.gridPlacement.revision = revision;
            for index = 1:numel(data.reparentTargets)
                if isfield(data.reparentTargets(index).grid, "revision")
                    data.reparentTargets(index).grid.revision = revision;
                end
            end
            app.InteractionOverlayRevision = revision;
            app.InteractionOverlay.Data = data;
            reused = true;
        end

        function capturePreviewGeometry(app, stamp)
            % capturePreviewGeometry Reuse canvas-relative transforms while native layout inputs match.
            arguments (Input)
                app (1, 1) yamada
                stamp (1, 1) struct = struct()
            end
            if isempty(fieldnames(stamp))
                stamp = yamada.ui.GridLayoutOverlayDataBuilder.nativeInputs(app.PreviewHandles, app.PreviewCanvas);
            end
            % Rectangles are 1-by-4 values, so each bounds entry is one cell value.
            geometry = struct("Stamp", {stamp}, ...
                "Bounds", dictionary(string([]), {}), ...
                "Grids", dictionary(string([]), struct("Inputs", {}, "Data", {}, "Token", {})));
            for index = 1:numel(stamp.Controls)
                item = stamp.Controls{index};
                if item.pixelValid, geometry.Bounds{item.id} = item.pixels; end
            end
            app.PreviewGeometry = geometry;
            app.NativeGeometryRevision = app.NativeGeometryRevision + 1;
        end

        function rectangle = previewBounds(app, id)
            % previewBounds Return a measured rectangle without repeating ancestor transforms.
            arguments (Input)
                app (1, 1) yamada
                id (1, 1) string
            end
            arguments (Output)
                rectangle (1, 4) double
            end
            rectangle = NaN(1, 4);
            if isfield(app.PreviewGeometry, "Bounds") && isKey(app.PreviewGeometry.Bounds, id)
                rectangle = app.PreviewGeometry.Bounds{id};
            end
        end

        function data = gridOverlayData(app, id, revision)
            % gridOverlayData Share grid measurements and update transient selection and version fields.
            arguments (Input)
                app (1, 1) yamada
                id (1, 1) string
                revision (1, 1) double
            end
            arguments (Output)
                data (1, 1) struct
            end
            if strlength(id) == 0
                data = app.GridLayoutOverlayDataBuilder.build(app.Document, app.PreviewHandles, ...
                    app.PreviewCanvas, id, app.SelectedComponentId, revision, true, app.PreviewGeometry.Stamp);
                return
            end
            present = isfield(app.PreviewGeometry, "Grids") && isKey(app.PreviewGeometry.Grids, id);
            saved = struct();
            if present, saved = app.PreviewGeometry.Grids(id); end
            [token, tracked] = app.Document.evaluationContext().revisionToken();
            cached = present && isfield(saved, "Data") && tracked && yamada.model.RevisionToken.isSame(saved.Token, token);
            if cached
                inputs = saved.Inputs;
                safe = true;
            else
                % Compare resolved dependencies after any semantic write; mutable inputs never reuse results.
                [inputs, safe] = app.GridLayoutOverlayDataBuilder.cacheInputs(app.Document, id);
                cached = present && isfield(saved, "Data") && safe && yamada.model.RevisionToken.isSame(saved.Inputs, inputs);
            end
            if cached
                data = saved.Data;
            else
                data = app.GridLayoutOverlayDataBuilder.build(app.Document, app.PreviewHandles, ...
                    app.PreviewCanvas, id, app.SelectedComponentId, revision, true, app.PreviewGeometry.Stamp);
            end
            % Each native snapshot owns one result per grid, including pending or read-only geometry.
            if isfield(app.PreviewGeometry, "Grids")
                if safe
                    app.PreviewGeometry.Grids(id) = struct("Inputs", inputs, "Data", data, ...
                        "Token", token);
                elseif present
                    app.PreviewGeometry.Grids(id) = [];
                end
            end
            data.revision = revision;
            for index = 1:numel(data.children)
                data.children(index).selected = string(data.children(index).id) == app.SelectedComponentId;
            end
        end

        function interactionOverlayEvent(app, event)
            % interactionOverlayEvent Process pointer events from the SVG overlay.
            arguments (Input)
                app (1, 1) yamada
                event
            end

            eventName = string(event.HTMLEventName);
            if eventName == "Rendered"
                data = event.HTMLEventData;
                if isappdata(app.UIFigure, "yamadaPerformanceMeasurement") && ...
                        getappdata(app.UIFigure, "yamadaPerformanceMeasurement") && ...
                        isstruct(data) && isfield(data, "revision") && ...
                        isequal(data.revision, app.InteractionOverlayRevision)
                    setappdata(app.UIFigure, "yamadaRenderedRevision", data.revision);
                end
                return
            end
            coordinateEvent = any(eventName == ["Pointer", "GridAction", "Reparent", "ContextMenu"]);
            tabSelection = eventName == "Pointer" && isstruct(event.HTMLEventData) && ...
                isfield(event.HTMLEventData, "phase") && string(event.HTMLEventData.phase) == "tabselect";
            if coordinateEvent && ~tabSelection && ...
                    (app.PreviewUpdateDepth > 0 || app.PreviewWriteDepth > 0 || app.PreviewLayoutPending)
                return
            end
            if eventName == "Pointer" && isstruct(event.HTMLEventData) && ...
                    isfield(event.HTMLEventData, "nativeGeometryRevision") && ...
                    ~isequal(event.HTMLEventData.nativeGeometryRevision, app.NativeGeometryRevision)
                return
            end
            if eventName == "Reparent"
                app.reparentDropEvent(event.HTMLEventData);
                return
            end
            % Preview requests act on the target and revision stamped when they were issued.
            if eventName == "Accelerator"
                data = event.HTMLEventData;
                stamp = yamada.ui.EventStamp.fromOverlay(data, false);
                if isscalar(stamp) && stamp.isCurrent(app.Document, app.InteractionOverlayRevision) && ...
                        isfield(data, "key") && any(string(data.key) == ["N", "O", "S"])
                    app.invokeAccelerator(string(data.key));
                end
                return
            end
            if eventName == "ContextMenu"
                data = event.HTMLEventData;
                stamp = yamada.ui.EventStamp.fromOverlay(data, true);
                if isscalar(stamp) && stamp.isCurrent(app.Document, app.InteractionOverlayRevision) && ...
                        all(isfield(data, ["x", "y"])) && ~isempty(app.HierarchyContextMenu) && ...
                        isnumeric(data.x) && isscalar(data.x) && isfinite(data.x) && ...
                        isnumeric(data.y) && isscalar(data.y) && isfinite(data.y)
                    bounds = getpixelposition(app.InteractionOverlay, true);
                    app.HierarchyContextMenu.openForComponent(stamp.ComponentId, ...
                        bounds(1:2) + [double(data.x), double(data.y)]);
                end
                return
            end
            if eventName == "Shortcut"
                % Undo, Redo, and Reload are document-wide; the revision alone decides currency.
                data = event.HTMLEventData;
                stamp = yamada.ui.EventStamp.fromOverlay(data, false);
                if isscalar(stamp) && stamp.isCurrent(app.Document, app.InteractionOverlayRevision) && ...
                        isfield(data, "action")
                    switch string(data.action)
                        case "Undo", app.invokeAccelerator("Z");
                        case "Redo", app.invokeAccelerator("R");
                        case "Reload", app.reloadSourceRequested();
                    end
                end
                return
            end
            if any(eventName == ["Clipboard", "DeleteSelection"])
                data = event.HTMLEventData;
                stamp = yamada.ui.EventStamp.fromOverlay(data, true);
                if ~isscalar(stamp) || ~stamp.isCurrent(app.Document, app.InteractionOverlayRevision), return, end
                action = "Delete";
                if eventName == "Clipboard"
                    if ~isfield(data, "action"), return, end
                    action = string(data.action);
                    if ~isscalar(action) || ~any(action == ["Copy", "Cut", "Paste"]), return, end
                end
                % The shared command revalidates availability for the stamped component.
                app.clipboardCommand(action, stamp.ComponentId);
                return
            end
            if eventName == "GridAction"
                app.gridActionEvent(event.HTMLEventData);
                return
            end
            if eventName ~= "Pointer"
                return
            end
            data = event.HTMLEventData;
            point = [double(data.x) double(data.y)];
            phase = string(data.phase);
            if phase == "tabselect"
                app.selectTabFromOverlay(string(data.componentId), double(data.tabIndex));
            elseif phase == "pointerdown"
                app.PreviewOwnsKeyboard = true;
                app.KeyboardFocusMoved = false;
                app.beginOverlayInteraction(string(data.componentId), ...
                    string(data.handle), point);
            elseif phase == "pointermove"
                app.moveOverlayInteraction(point);
            elseif phase == "pointerup"
                app.finishOverlayInteraction();
            elseif phase == "pointercancel"
                app.cancelOverlayInteraction();
            end
        end

        function cancelOverlayInteraction(app)
            % cancelOverlayInteraction Discard candidate geometry without creating history.
            arguments (Input)
                app (1, 1) yamada
            end
            app.InteractionComponentId = "";
            app.InteractionKind = "";
            if ~isempty(app.RootResizeGuide) && isvalid(app.RootResizeGuide), delete(app.RootResizeGuide); end
            app.updateInteractionOverlay();
        end

        function reparentDropEvent(app, data)
            % reparentDropEvent Revalidate one versioned drop and commit its complete placement atomically.
            arguments (Input)
                app (1, 1) yamada
                data
            end
            required = ["componentId", "parentId", "modelRevision", "targetCell", "targetPosition"];
            if ~isstruct(data) || ~all(isfield(data, required)) || ...
                    ~isnumeric(data.modelRevision) || ~isscalar(data.modelRevision) || ...
                    ~isnumeric(data.targetCell) || ~isnumeric(data.targetPosition)
                return
            end
            release = app.beginOperation("Move", true);
            if isempty(release), return, end
            % A drop moves the dragged component it names while the model is unchanged since the drag began.
            id = string(data.componentId);
            if ~isscalar(id) || strlength(id) == 0, return, end
            stamp = yamada.ui.EventStamp(yamada.model.DocumentModel.empty, id, double(data.modelRevision));
            if ~stamp.isCurrent(app.Document, app.ReparentRevision), return, end
            parentId = string(data.parentId);
            if ~isscalar(parentId), return, end
            app.InteractionComponentId = "";
            app.InteractionKind = "";
            try
                if strlength(parentId) == 0
                    error("yamada:yamada:InvalidDrop", "No valid destination is available at this point.");
                end
                app.Document.reparentSubtree(id, parentId, app.clipboardPosition(id), ...
                    double(data.targetCell), double(data.targetPosition));
            catch exception
                app.setStatus(string(exception.message));
                app.updateInteractionOverlay();
                return
            end
            app.SelectedComponentId = id;
            app.completeEdit(@() app.refreshShell(false, id), "Moved component subtree.");
        end

        function gridActionEvent(app, data)
            % gridActionEvent Validate and commit one semantic grid overlay action.
            arguments (Input)
                app (1, 1) yamada
                data
            end

            required = ["action", "revision", "activeGridId"];
            if ~isstruct(data) || ~all(isfield(data, required))
                return
            end
            action = string(data.action);
            stamp = yamada.ui.EventStamp.fromOverlay(data, false);
            if ~any(action == ["set-track", "insert-track", "delete-track", ...
                    "select-child", "move-child", "resize-span"]) || ...
                    ~isscalar(stamp) || ~stamp.isCurrent(app.Document, app.InteractionOverlayRevision)
                return
            end
            gridId = string(data.activeGridId);
            if action == "select-child"
                app.PreviewOwnsKeyboard = true;
                app.KeyboardFocusMoved = false;
                app.gridChildSelectionActionEvent(gridId, data);
                return
            end
            % Placing a child is a move or resize to the user; track edits change the grid itself.
            operation = "Grid edit";
            if action == "move-child", operation = "Move"; end
            if action == "resize-span", operation = "Resize"; end
            release = app.beginOperation(operation, true);
            if isempty(release), return, end
            if any(action == ["move-child", "resize-span"])
                % The placement targets the child the gesture was issued for, which must also be the selected child.
                if ~isfield(data, "childId"), return, end
                childId = string(data.childId);
                if ~isscalar(childId) || strlength(childId) == 0, return, end
                target = yamada.ui.EventStamp(yamada.model.DocumentModel.empty, childId, stamp.Revision);
                if ~target.isCurrent(app.Document, app.InteractionOverlayRevision), return, end
                % Only the selected child shows placement handles, so a gesture never moves another child.
                if childId ~= app.SelectedComponentId, return, end
                % Parent placement is permitted only for the active nested grid itself.
                child = app.Document.getComponent(childId);
                if gridId ~= app.ActiveGridId && (child.Factory ~= "uigridlayout" || ...
                        child.Id ~= app.ActiveGridId || child.ParentId ~= gridId)
                    return
                end
                app.gridChildActionEvent(action, gridId, data);
                return
            end
            if gridId ~= app.ActiveGridId
                return
            end
            trackRequired = ["axis", "index", "mode", "value"];
            if ~all(isfield(data, trackRequired))
                return
            end
            axis = string(data.axis);
            if ~any(axis == ["row", "column"]) || ~isnumeric(data.index) || ...
                    ~isscalar(data.index) || ~isnumeric(data.value) || ~isscalar(data.value)
                return
            end
            path = "RowHeight";
            if axis == "column"
                path = "ColumnWidth";
            end
            try
                grid = app.Document.getComponent(gridId);
                if isempty(grid) || grid.Factory ~= "uigridlayout" || ...
                        app.previewHandleCount() == 0 || ~isKey(app.PreviewHandles, gridId)
                    return
                end
                entry = grid.getProperty(path);
                if ~isempty(entry) && entry.ValueKind ~= "literal"
                    error("yamada:yamada:ReadOnlyGridTrack", ...
                        "%s is source-backed and cannot be edited safely.", path);
                end
                states = app.Document.getEffectivePropertyStates(gridId);
                state = states(arrayfun(@(item) item.Definition.Path == path, states));
                if isempty(state) || ~state.Resolution.IsKnown
                    error("yamada:yamada:ReadOnlyGridTrack", "%s depends on unresolved grid placement.", path);
                end
                value = state.Resolution.EffectiveValue;
                if action == "set-track"
                    replacement = yamada.model.GridTrackList.replace(value, double(data.index), ...
                        string(data.mode), double(data.value));
                    changes = struct("ComponentId", gridId, "Path", path, "Value", {replacement});
                elseif action == "insert-track"
                    changes = yamada.model.GridLayoutStructuralEditPlanner.insert( ...
                        app.Document, gridId, axis, double(data.index), value);
                else
                    changes = yamada.model.GridLayoutStructuralEditPlanner.delete( ...
                        app.Document, gridId, axis, double(data.index), value);
                end
                app.Document.applyGridLayoutEdit(gridId, changes);
            catch exception
                app.setStatus(string(exception.message));
                app.updateInteractionOverlay();
                return
            end
            app.completeEdit(@() app.refreshViews(yamada.ui.RefreshRequest.forChanges(changes)), ...
                "Updated " + path + ".");
        end

        function gridChildSelectionActionEvent(app, gridId, data)
            % gridChildSelectionActionEvent Select one visible immediate grid child without mutation.
            arguments (Input)
                app (1, 1) yamada
                gridId (1, 1) string
                data (1, 1) struct
            end

            if ~isfield(data, "childId")
                return
            end
            childId = string(data.childId);
            if ~isscalar(childId) || strlength(childId) == 0 || ...
                    app.previewHandleCount() == 0 || ~isKey(app.PreviewHandles, childId)
                return
            end
            grid = app.Document.getComponent(gridId);
            child = app.Document.getComponent(childId);
            if isempty(grid) || grid.Factory ~= "uigridlayout" || isempty(child) || ...
                    child.ParentId ~= gridId || ~app.isVisibleInSelectedTab(childId)
                return
            end
            preview = app.PreviewHandles(childId);
            if ~isvalid(preview)
                return
            end

            % Selection is disposable UI state and must not create an edit history entry.
            app.SelectedComponentId = childId;
            app.synchronizeHierarchySelection();
            app.refreshInspector();
            app.updateInteractionOverlay();
        end

        function gridChildActionEvent(app, action, gridId, data)
            % gridChildActionEvent Validate and commit one selected-child placement action.
            arguments (Input)
                app (1, 1) yamada
                action (1, 1) string
                gridId (1, 1) string
                data (1, 1) struct
            end

            required = ["childId", "rowStart", "rowEnd", "columnStart", "columnEnd"];
            if ~all(isfield(data, required))
                return
            end
            valueFields = {data.rowStart, data.rowEnd, data.columnStart, data.columnEnd};
            if ~all(cellfun(@(value) isnumeric(value) && isscalar(value), valueFields))
                return
            end
            values = [valueFields{:}];
            childId = string(data.childId);
            if numel(values) ~= 4 || ...
                    any(~isfinite(double(values))) || ...
                    any(double(values) ~= floor(double(values)))
                return
            end
            try
                overlay = app.GridLayoutOverlayDataBuilder.build(app.Document, ...
                    app.PreviewHandles, app.PreviewCanvas, gridId, childId, ...
                    app.InteractionOverlayRevision, true);
                if ~overlay.geometryAvailable || ~overlay.editable
                    return
                end
                childIndex = find(string({overlay.children.id}) == childId, 1);
                if isempty(childIndex) || ~overlay.children(childIndex).editable
                    return
                end
                current = overlay.children(childIndex);
                if isequal(double(values), [current.rowStart current.rowEnd ...
                        current.columnStart current.columnEnd])
                    return
                end
                rowCount = numel(overlay.rowTracks);
                columnCount = numel(overlay.columnTracks);
                if action == "move-child"
                    changes = yamada.model.GridChildPlacementPlanner.move(app.Document, ...
                        gridId, childId, double(values(1)), double(values(3)), ...
                        rowCount, columnCount);
                    message = "Moved grid child.";
                else
                    changes = yamada.model.GridChildPlacementPlanner.resize(app.Document, ...
                        gridId, childId, double(values(1)), double(values(2)), ...
                        double(values(3)), double(values(4)), rowCount, columnCount);
                    message = "Resized grid child span.";
                end
                app.Document.applyGridLayoutEdit(gridId, changes);
            catch exception
                app.setStatus(string(exception.message));
                app.updateInteractionOverlay();
                return
            end
            app.completeEdit(@() app.refreshViews(yamada.ui.RefreshRequest.forChanges(changes)), message);
        end

        function beginOverlayInteraction(app, componentId, handle, point)
            % beginOverlayInteraction Select a component and begin a move or resize.
            arguments (Input)
                app (1, 1) yamada
                componentId (1, 1) string
                handle (1, 1) string
                point (1, 2) double
            end

            component = app.Document.getComponent(componentId);
            if isempty(component)
                return
            end
            if component.isReleaseUnavailable()
                app.SelectedComponentId = componentId;
                app.synchronizeHierarchySelection();
                app.refreshInspector();
                app.updateInteractionOverlay();
                return
            end
            position = component.getProperty("Position");
            if isempty(position) || position.ValueKind ~= "literal" || ...
                    ~isnumeric(position.LiteralValue) || numel(position.LiteralValue) ~= 4
                return
            end
            if componentId == app.Document.RootComponentId
                if ~startsWith(handle, "root-") || ~component.IsEditable || ...
                        ~position.IsEditable
                    return
                end
            elseif startsWith(handle, "root-")
                return
            end
            app.SelectedComponentId = componentId;
            app.InteractionComponentId = componentId;
            app.InteractionKind = handle;
            if strlength(handle) == 0
                app.InteractionKind = "move";
            end
            app.InteractionStartPoint = point;
            % Gestures always run in parent pixels; non-pixel units convert on commit.
            [app.InteractionStartPosition, app.InteractionUnitTransform] = ...
                app.interactionPixelPosition(component, ...
                app.interactionInputPosition(component, position.LiteralValue));
            app.InteractionPosition = app.InteractionStartPosition;
            if startsWith(handle, "root-")
                app.createRootResizeGuide();
            end
            app.synchronizeHierarchySelection();
            app.refreshInspector();
            app.updateInteractionOverlay();
        end

        function selectTabFromOverlay(app, componentId, tabIndex)
            % selectTabFromOverlay Select a preview tab from an overlay click.
            arguments (Input)
                app (1, 1) yamada
                componentId (1, 1) string
                tabIndex (1, 1) double
            end

            if app.previewHandleCount() == 0 || ~isKey(app.PreviewHandles, componentId)
                return
            end
            group = app.PreviewHandles(componentId);
            if ~isa(group, "matlab.ui.container.TabGroup") || isempty(group.Children)
                return
            end
            tabCount = numel(group.Children);
            if ~isfinite(tabIndex) || tabIndex < 1 || tabIndex > tabCount
                return
            end
            tabIndex = round(tabIndex);
            try
                group.SelectedTab = group.Children(tabIndex);
                app.PreviewTabSelections(componentId) = tabIndex;
                % Wait once before publishing the newly active tab geometry.
                app.completePreviewUpdate(true);
            catch exception
                app.setStatus(string(exception.message));
            end
        end

        function visible = isVisibleInSelectedTab(app, componentId)
            % isVisibleInSelectedTab Check whether a component belongs to the active tab.
            arguments (Input)
                app (1, 1) yamada
                componentId string
            end
            arguments (Output)
                visible (1, 1) logical
            end

            visible = true;
            component = app.Document.getComponent(componentId);
            while ~isempty(component) && strlength(component.ParentId) > 0
                if component.Factory == "uitab"
                    group = app.Document.getComponent(component.ParentId);
                    if ~isempty(group) && group.Factory == "uitabgroup" && ...
                            isKey(app.PreviewHandles, group.Id) && ...
                            isKey(app.PreviewHandles, component.Id)
                        groupPreview = app.PreviewHandles(group.Id);
                        tabPreview = app.PreviewHandles(component.Id);
                        visible = isequal(groupPreview.SelectedTab, tabPreview);
                        if ~visible
                            return
                        end
                    end
                end
                component = app.Document.getComponent(component.ParentId);
            end
        end

        function depth = componentNestingDepth(app, componentId)
            % componentNestingDepth Return the component's ancestor depth for overlay hit testing.
            arguments (Input)
                app (1, 1) yamada
                componentId (1, 1) string
            end
            arguments (Output)
                depth (1, 1) double
            end

            depth = 0;
            component = app.Document.getComponent(componentId);
            while ~isempty(component) && strlength(component.ParentId) > 0
                depth = depth + 1;
                component = app.Document.getComponent(component.ParentId);
            end
        end

        function result = hasGridAncestor(app, componentId)
            % hasGridAncestor Identify absolute-position controls nested inside a grid child.
            arguments (Input)
                app (1, 1) yamada
                componentId (1, 1) string
            end
            arguments (Output)
                result (1, 1) logical
            end

            result = false;
            component = app.Document.getComponent(componentId);
            while ~isempty(component) && strlength(component.ParentId) > 0
                component = app.Document.getComponent(component.ParentId);
                if ~isempty(component) && component.Factory == "uigridlayout"
                    result = true;
                    return
                end
            end
        end

        function completePreviewUpdate(app, geometryChanged)
            % completePreviewUpdate Coalesce reentrant updates and publish only the latest settled geometry.
            arguments (Input)
                app (1, 1) yamada
                geometryChanged (1, 1) logical
            end
            app.PreviewLayoutPending = app.PreviewLayoutPending || geometryChanged;
            app.TabLayoutGeneration = app.TabLayoutGeneration + 1;
            if app.PreviewUpdateDepth > 0 || app.PreviewWriteDepth > 0, return, end
            app.PreviewUpdateDepth = app.PreviewUpdateDepth + 1;
            cleanup = onCleanup(@() app.endPreviewUpdate());
            while isvalid(app) && ~app.IsClosingProgrammatically && ~isempty(app.PreviewCanvas) && isvalid(app.PreviewCanvas)
                generation = app.TabLayoutGeneration;
                needsGeometry = app.PreviewLayoutPending || ~isfield(app.PreviewGeometry, "Bounds");
                app.PreviewLayoutPending = false;
                if needsGeometry
                    app.cancelOverlayRefresh();
                    generation = app.TabLayoutGeneration;
                    canvas = app.PreviewCanvas;
                    try
                        drawnow;
                        yamada.ui.waitForPreviewLayout(app.UIFigure, canvas);
                        drawnow;
                    catch exception
                        % Unsupported native versions retain the bounded legacy recovery path.
                        if ~isvalid(app) || app.IsClosingProgrammatically || ~isvalid(canvas), return, end
                        warning("yamada:PreviewLayout:Fallback", "Layout synchronization failed: %s", exception.message);
                        if generation ~= app.TabLayoutGeneration, app.PreviewLayoutPending = true; continue, end
                        app.capturePreviewGeometry();
                        app.updateInteractionOverlay(false, true);
                        app.scheduleOverlayRefresh();
                        return
                    end
                    if ~isvalid(app) || app.IsClosingProgrammatically || ~isvalid(canvas), return, end
                    if generation ~= app.TabLayoutGeneration || ~isequal(canvas, app.PreviewCanvas)
                        app.PreviewLayoutPending = true;
                        continue
                    end
                    app.capturePreviewGeometry();
                end
                if needsGeometry || ~app.reuseInteractionGeometry(false)
                    app.updateInteractionOverlay(false, true);
                end
                if generation == app.TabLayoutGeneration
                    % Incomplete native geometry retains explicit legacy recovery, never guessed rectangles.
                    if needsGeometry && app.hasPendingGridGeometry(), app.scheduleOverlayRefresh(); end
                    break
                end
            end
        end

        function pending = hasPendingGridGeometry(app)
            % hasPendingGridGeometry Recognize incomplete grid measurements that still need bounded recovery.
            arguments (Input)
                app (1, 1) yamada
            end
            arguments (Output)
                pending (1, 1) logical
            end
            data = app.LastOverlayValue;
            pending = false;
            if isempty(fieldnames(data)), return, end
            pending = data.gridEditor.geometryPending || data.gridPlacement.geometryPending;
            for target = reshape(data.reparentTargets, 1, [])
                if isfield(target.grid, "geometryPending"), pending = pending || target.grid.geometryPending; end
            end
        end

        function endPreviewWrites(app)
            % endPreviewWrites Release a native-write batch without publishing an intermediate view.
            arguments (Input)
                app (1, 1) yamada
            end
            if isvalid(app), app.PreviewWriteDepth = max(0, app.PreviewWriteDepth - 1); end
        end

        function endPreviewUpdate(app)
            % endPreviewUpdate Release the coordinator even after a failed native response.
            arguments (Input)
                app (1, 1) yamada
            end
            if isvalid(app), app.PreviewUpdateDepth = max(0, app.PreviewUpdateDepth - 1); end
        end

        function scheduleOverlayRefresh(app)
            % scheduleOverlayRefresh Refresh tab and active-grid geometry after layout completion.
            arguments (Input)
                app (1, 1) yamada
            end

            app.cancelOverlayRefresh();
            if isempty(app.Document) || (~any([app.Document.Components.Factory] == "uitabgroup") && ...
                    ~any([app.Document.Components.Factory] == "uigridlayout"))
                return
            end
            if isempty(app.TabLayoutTimer) || ~isvalid(app.TabLayoutTimer)
                app.TabLayoutTimer = timer("ExecutionMode", "fixedSpacing", ...
                    "Period", 0.05, "TasksToExecute", 40);
            end
            generation = app.TabLayoutGeneration;
            app.TabLayoutTimer.TimerFcn = @(timerObject, ~) ...
                app.refreshOverlayAfterTabLayout(timerObject, generation);
            app.TabLayoutTimer.ErrorFcn = @(timerObject, ~) ...
                app.stopOverlayRefresh(timerObject, generation);
            app.TabLayoutSignature = struct();
            app.TabLayoutStableCount = 0;
            app.TabLayoutPollCount = 0;
            start(app.TabLayoutTimer);
        end

        function cancelOverlayRefresh(app)
            % cancelOverlayRefresh Invalidate queued layout notifications before stopping their timer.
            arguments (Input)
                app (1, 1) yamada
            end
            app.TabLayoutGeneration = app.TabLayoutGeneration + 1;
            if ~isempty(app.TabLayoutTimer) && isvalid(app.TabLayoutTimer) && ...
                    strcmp(app.TabLayoutTimer.Running, "on")
                stop(app.TabLayoutTimer);
            end
        end

        function result = isCurrentOverlayRefresh(app, timerObject, generation)
            % isCurrentOverlayRefresh Identify the live request without trusting reused timer identity.
            arguments (Input)
                app (1, 1) yamada
                timerObject (1, 1) timer
                generation (1, 1) uint64
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = ~app.IsClosingProgrammatically && ...
                ~isempty(app.UIFigure) && isvalid(app.UIFigure) && ...
                ~isempty(app.TabLayoutTimer) && isvalid(app.TabLayoutTimer) && ...
                isequal(timerObject, app.TabLayoutTimer) && generation == app.TabLayoutGeneration;
        end

        function stopOverlayRefresh(app, timerObject, generation)
            % stopOverlayRefresh Stop only the request that owns the notification.
            arguments (Input)
                app (1, 1) yamada
                timerObject (1, 1) timer
                generation (1, 1) uint64
            end
            if app.isCurrentOverlayRefresh(timerObject, generation), stop(timerObject); end
        end

        function refreshOverlayAfterTabLayout(app, timerObject, generation)
            % refreshOverlayAfterTabLayout Update geometry after deferred tab or grid layout.
            arguments (Input)
                app (1, 1) yamada
                timerObject (1, 1) timer
                generation (1, 1) uint64
            end

            % A running operation updates the Preview itself; poll again after it finishes.
            if ~app.isCurrentOverlayRefresh(timerObject, generation) || ...
                    ~strcmp(timerObject.Running, "on") || strlength(app.ActiveOperation) > 0
                return
            end
            try
                drawnow;
                % Native dispatch may rebuild the Preview or schedule a newer request.
                if ~app.isCurrentOverlayRefresh(timerObject, generation), return, end
                signature = app.activeTabGeometrySignature();
            catch
                app.stopOverlayRefresh(timerObject, generation);
                return
            end
            if ~app.isCurrentOverlayRefresh(timerObject, generation), return, end
            app.TabLayoutPollCount = app.TabLayoutPollCount + 1;
            if isequaln(signature, app.TabLayoutSignature)
                app.TabLayoutStableCount = app.TabLayoutStableCount + 1;
            else
                app.TabLayoutSignature = signature;
                app.TabLayoutStableCount = 0;
            end
            if app.TabLayoutStableCount >= 2 || app.TabLayoutPollCount >= 40
                settled = app.gridGeometrySettled(signature);
                if ~app.isCurrentOverlayRefresh(timerObject, generation), return, end
                if settled || app.TabLayoutPollCount >= 40
                    app.stopOverlayRefresh(timerObject, generation);
                    if app.isCurrentOverlayRefresh(timerObject, generation), app.updateInteractionOverlay(); end
                else
                    app.TabLayoutStableCount = 0;
                end
            end
        end

        function settled = gridGeometrySettled(app, stamp)
            % gridGeometrySettled Keep polling while visible grids still report incomplete native geometry.
            arguments (Input)
                app (1, 1) yamada
                stamp (1, 1) struct
            end
            arguments (Output)
                settled (1, 1) logical
            end
            app.capturePreviewGeometry(stamp);
            settled = true;
            grids = app.Document.Components(string({app.Document.Components.Factory}) == "uigridlayout");
            for grid = reshape(grids, 1, [])
                if ~app.isVisibleInSelectedTab(grid.Id), continue, end
                data = app.gridOverlayData(grid.Id, app.InteractionOverlayRevision);
                if data.geometryPending, settled = false; end
            end
        end

        function signature = activeTabGeometrySignature(app)
            % activeTabGeometrySignature Compare native layout inputs without repeating canvas transforms.
            arguments (Input)
                app (1, 1) yamada
            end
            arguments (Output)
                signature (1, 1) struct
            end
            signature = yamada.ui.GridLayoutOverlayDataBuilder.nativeInputs(app.PreviewHandles, app.PreviewCanvas);
        end

        function count = previewHandleCount(app)
            % previewHandleCount Return the number of rendered native preview handles.
            arguments (Input)
                app (1, 1) yamada
            end
            arguments (Output)
                count (1, 1) double
            end

            % A dictionary is never empty as an object, so count its entries instead.
            count = 0;
            if isa(app.PreviewHandles, "dictionary"), count = numEntries(app.PreviewHandles); end
        end

        function restorePreviewTabSelections(app)
            % restorePreviewTabSelections Restore transient preview tab selections after rendering.
            arguments (Input)
                app (1, 1) yamada
            end

            if numEntries(app.PreviewTabSelections) == 0 || app.previewHandleCount() == 0
                return
            end
            for componentId = keys(app.PreviewTabSelections)'
                if ~isKey(app.PreviewHandles, componentId)
                    continue
                end
                group = app.PreviewHandles(componentId);
                if ~isa(group, "matlab.ui.container.TabGroup") || isempty(group.Children)
                    continue
                end
                tabIndex = app.PreviewTabSelections(componentId);
                if tabIndex >= 1 && tabIndex <= numel(group.Children)
                    group.SelectedTab = group.Children(tabIndex);
                end
            end
        end

        function moveOverlayInteraction(app, point)
            % moveOverlayInteraction Update the overlay-only candidate geometry.
            arguments (Input)
                app (1, 1) yamada
                point (1, 2) double
            end

            if strlength(app.InteractionComponentId) == 0
                return
            end
            delta = point - app.InteractionStartPoint;
            if startsWith(app.InteractionKind, "root-")
                app.InteractionPosition = app.resizedRootPosition( ...
                    app.InteractionStartPosition, delta, app.InteractionKind);
                app.updateRootResizeGuide();
            elseif app.InteractionKind == "move"
                app.InteractionPosition = app.movedPosition( ...
                    app.InteractionComponentId, app.InteractionStartPosition, delta);
            else
                position = app.resizedPosition(app.InteractionStartPosition, delta, ...
                    app.InteractionKind);
                app.InteractionPosition = app.applyResizePolicy(position, ...
                    app.InteractionStartPosition, app.InteractionKind);
            end
            app.updateInteractionOverlay();
        end

        function finishOverlayInteraction(app)
            % finishOverlayInteraction Commit one completed overlay gesture.
            arguments (Input)
                app (1, 1) yamada
            end

            if strlength(app.InteractionComponentId) == 0
                return
            end
            componentId = app.InteractionComponentId;
            position = app.InteractionPosition;
            startPosition = app.InteractionStartPosition;
            % Any handle other than the body resizes the component.
            operation = "Resize";
            if app.InteractionKind == "move", operation = "Move"; end
            if ~isempty(app.RootResizeGuide) && isvalid(app.RootResizeGuide)
                delete(app.RootResizeGuide);
            end
            app.InteractionComponentId = "";
            app.InteractionKind = "";
            transform = app.InteractionUnitTransform;
            app.InteractionUnitTransform = [];
            app.LastOverlayValue = struct();
            % A click without movement edits nothing, so it shows no progress.
            changed = ~isequal(position, startPosition);
            release = app.beginOperation(operation, changed);
            if isempty(release), return, end
            applied = false;
            if changed
                if ~isempty(transform)
                    position = app.interactionUnitPosition(position, transform);
                end
                applied = app.commitOverlayPosition(componentId, position);
            end
            app.completeEdit(@() app.refreshViews(yamada.ui.RefreshRequest("properties", componentId, "Position")), "", applied);
        end

        function accepted = commitOverlayPosition(app, componentId, position)
            % commitOverlayPosition Commit one finished gesture's Position as a validated property batch.
            arguments (Input)
                app (1, 1) yamada
                componentId (1, 1) string
                position (1, 4) double
            end
            arguments (Output)
                accepted (1, 1) logical
            end

            component = app.Document.getComponent(componentId);
            if isempty(component)
                app.setStatus("The moved component no longer exists.");
                accepted = false;
                return
            end
            message = app.commitPropertyBatch(component, struct("Path", "Position", "Value", position));
            accepted = strlength(message) == 0;
        end

        function position = movedPosition(app, componentId, startPosition, delta)
            % movedPosition Apply a bounded absolute-position translation.
            arguments (Input)
                app (1, 1) yamada
                componentId (1, 1) string
                startPosition (1, 4) double
                delta (1, 2) double
            end
            arguments (Output)
                position (1, 4) double
            end

            component = app.Document.getComponent(componentId);
            preview = app.PreviewHandles(componentId);
            parent = preview.Parent;
            if isprop(parent, "InnerPosition")
                bounds = double(parent.InnerPosition(3:4));
            else
                bounds = double(parent.Position(3:4));
            end
            position = startPosition;
            position(1:2) = round(startPosition(1:2) + delta);
            position(1) = max(0, min(position(1), bounds(1) - position(3)));
            position(2) = max(0, min(position(2), bounds(2) - position(4)));
            if isempty(component)
                position = startPosition;
            end
        end

        function rectangle = interactionDisplayPosition(app, componentId, actual)
            % interactionDisplayPosition Preserve runtime control dimensions while editing.
            arguments (Input)
                app (1, 1) yamada
                componentId (1, 1) string
                actual (1, 4) double
            end
            arguments (Output)
                rectangle (1, 4) double
            end

            rectangle = actual;
            if app.InteractionKind == "move"
                delta = app.InteractionPosition(1:2) - app.InteractionStartPosition(1:2);
                rectangle(1:2) = actual(1:2) + delta;
                return
            end
            rectangle(1:2) = actual(1:2) + ...
                (app.InteractionPosition(1:2) - app.InteractionStartPosition(1:2));
            rectangle(3:4) = app.InteractionPosition(3:4);
            component = app.Document.getComponent(componentId);
            definition = app.Registry.get(component.Factory, component.CreationArguments);
            property = definition.getProperty("Position");
            if ~isempty(property) && yamada.model.PositionGeometry.applies(property.Application.ValuePolicy)
                return
            end
            constraint = definition.resizeConstraintFor(component.CreationArguments);
            if constraint == "fixedHeight"
                % MATLAB keeps the slider-like control height independent of Position.
                rectangle(4) = actual(4);
            elseif constraint == "aspectRatio"
                rectangle(4) = rectangle(3) * actual(4) / max(actual(3), eps);
            end
            if contains(app.InteractionKind, "w")
                rectangle(1) = actual(1) + actual(3) - rectangle(3);
            end
        end

        function attachPreviewCallbacks(app)
            % attachPreviewCallbacks Attach editor-only selection callbacks to previews.
            arguments (Input)
                app (1, 1) yamada
            end

            if app.previewHandleCount() == 0
                return
            end
            for componentId = keys(app.PreviewHandles)'
                preview = app.PreviewHandles(componentId);
                if isprop(preview, "ButtonDownFcn")
                    preview.ButtonDownFcn = @(~, ~) ...
                        app.previewComponentButtonDown(componentId);
                end
            end
        end

        function refreshSelectionHandles(app)
            % refreshSelectionHandles Rebuild eight handles for an absolute selection.
            arguments (Input)
                app (1, 1) yamada
            end

            % Selection adornments are disposable editor-owned controls.
            if ~isempty(app.ResizeHandles)
                delete(app.ResizeHandles(isvalid(app.ResizeHandles)));
            end
            app.ResizeHandles = matlab.ui.container.Panel.empty;
            component = app.selectedComponent();
            if isempty(component) || component.Id == app.Document.RootComponentId || ...
                    strlength(component.ParentId) == 0 || app.previewHandleCount() == 0 || ...
                    ~isKey(app.PreviewHandles, component.Id)
                return
            end
            parent = app.Document.getComponent(component.ParentId);
            position = component.getProperty("Position");
            if isempty(position) || position.ValueKind ~= "literal" || ...
                    ~isnumeric(position.LiteralValue) || parent.Factory == "uigridlayout"
                return
            end
            displayPosition = app.previewBounds(component.Id);
            kinds = ["sw", "s", "se", "w", "e", "nw", "n", "ne"];
            for index = 1:numel(kinds)
                point = app.resizeHandlePosition(displayPosition, kinds(index));
                handle = uipanel(app.PreviewCanvas, "Position", [point 8 8], ...
                    "BorderType", "line", "BackgroundColor", [0.2 0.4 0.9], ...
                    "ButtonDownFcn", @(~, ~) ...
                    app.resizeHandleButtonDown(kinds(index)));
                app.ResizeHandles(end + 1) = handle;
            end
        end

        function position = resizeHandlePosition(~, target, kind)
            % resizeHandlePosition Place one 8-pixel handle at a rectangle corner.
            arguments (Input)
                ~
                target (1, 4) double
                kind (1, 1) string
            end
            arguments (Output)
                position (1, 2) double
            end

            if contains(kind, "e")
                x = target(1) + target(3) - 4;
            elseif ~contains(kind, "w")
                x = target(1) + target(3) / 2 - 4;
            else
                x = target(1) - 4;
            end
            if contains(kind, "n")
                y = target(2) + target(4) - 4;
            elseif ~contains(kind, "s")
                y = target(2) + target(4) / 2 - 4;
            else
                y = target(2) - 4;
            end
            position = [x y];
        end

        function resizeHandleButtonDown(app, kind)
            % resizeHandleButtonDown Begin one source-coordinate resize gesture.
            arguments (Input)
                app (1, 1) yamada
                kind (1, 1) string
            end

            component = app.selectedComponent();
            if isempty(component)
                return
            end
            position = component.getProperty("Position");
            if isempty(position) || position.ValueKind ~= "literal"
                return
            end
            app.ResizeTargetId = component.Id;
            app.ResizeKind = kind;
            app.ResizeStartPoint = double(app.UIFigure.CurrentPoint);
            app.ResizeStartPosition = app.interactionInputPosition(component, position.LiteralValue);
            app.UIFigure.WindowButtonMotionFcn = @(~, ~) app.resizeHandleMoved();
            app.UIFigure.WindowButtonUpFcn = @(~, ~) app.resizeHandleFinished();
        end

        function resizeHandleMoved(app)
            % resizeHandleMoved Update one resize handle gesture in the preview.
            arguments (Input)
                app (1, 1) yamada
            end

            if strlength(app.ResizeTargetId) == 0 || app.previewHandleCount() == 0
                return
            end
            key = app.ResizeTargetId;
            if ~isKey(app.PreviewHandles, key)
                return
            end
            delta = double(app.UIFigure.CurrentPoint) - app.ResizeStartPoint;
            position = app.resizedPosition(app.ResizeStartPosition, delta, app.ResizeKind);
            position = app.applyResizePolicy(position, app.ResizeStartPosition, app.ResizeKind);
            preview = app.PreviewHandles(key);
            displayPosition = position;
            % Set the size pair together; constrained controls otherwise emit
            % aspect-ratio warnings when Position is replaced.
            preview.Position(1:2) = displayPosition(1:2);
            preview.Position(3:4) = displayPosition(3:4);
        end

        function resizeHandleFinished(app)
            % resizeHandleFinished Commit one completed resize to the document model.
            arguments (Input)
                app (1, 1) yamada
            end

            if strlength(app.ResizeTargetId) == 0 || app.previewHandleCount() == 0
                return
            end
            componentId = app.ResizeTargetId;
            preview = app.PreviewHandles(componentId);
            position = round(double(preview.Position));
            app.UIFigure.WindowButtonMotionFcn = [];
            app.UIFigure.WindowButtonUpFcn = [];
            app.ResizeTargetId = "";
            app.ResizeKind = "";
            app.LastOverlayValue = struct();
            % A click without movement edits nothing, so it shows no progress.
            changed = ~isequal(position, app.ResizeStartPosition);
            release = app.beginOperation("Resize", changed);
            if isempty(release)
                % The running operation refreshes the Preview; drop this gesture's display change.
                preview.Position = app.ResizeStartPosition;
                return
            end
            applied = false;
            if changed
                applied = app.commitOverlayPosition(componentId, position);
                if ~applied
                    preview.Position = app.ResizeStartPosition;
                end
            end
            app.completeEdit(@() app.refreshViews(yamada.ui.RefreshRequest("properties", componentId, "Position")), "", applied);
        end

        function position = resizedRootPosition(~, startPosition, delta, kind)
            % resizedRootPosition Resize the figure while anchoring opposite edges.
            arguments (Input)
                ~
                startPosition (1, 4) double
                delta (1, 2) double
                kind (1, 1) string
            end
            arguments (Output)
                position (1, 4) double
            end

            direction = erase(kind, "root-");
            position = startPosition;
            if contains(direction, "w")
                position(3) = max(80, round(startPosition(3) - delta(1)));
                position(1) = startPosition(1) + startPosition(3) - position(3);
            elseif contains(direction, "e")
                position(3) = max(80, round(startPosition(3) + delta(1)));
            end
            if contains(direction, "s")
                position(4) = max(60, round(startPosition(4) - delta(2)));
                position(2) = startPosition(2) + startPosition(4) - position(4);
            elseif contains(direction, "n")
                position(4) = max(60, round(startPosition(4) + delta(2)));
            end
        end

        function position = resizedPosition(~, startPosition, delta, kind)
            % resizedPosition Apply one directional resize with a one-pixel minimum.
            arguments (Input)
                ~
                startPosition (1, 4) double
                delta (1, 2) double
                kind (1, 1) string
            end
            arguments (Output)
                position (1, 4) double
            end

            position = startPosition;
            if contains(kind, "w")
                position(1) = startPosition(1) + delta(1);
                position(3) = startPosition(3) - delta(1);
            elseif contains(kind, "e")
                position(3) = startPosition(3) + delta(1);
            end
            if contains(kind, "s")
                position(2) = startPosition(2) + delta(2);
                position(4) = startPosition(4) - delta(2);
            elseif contains(kind, "n")
                position(4) = startPosition(4) + delta(2);
            end
            if position(3) < 1
                position(1) = position(1) - (1 - position(3));
                position(3) = 1;
            end
            if position(4) < 1
                position(2) = position(2) - (1 - position(4));
                position(4) = 1;
            end
            position = round(position);
        end

        function position = interactionInputPosition(app, component, requested)
            % interactionInputPosition Start constrained gestures from the owned native rectangle.
            arguments (Input)
                app (1, 1) yamada
                component (1, 1) yamada.model.ComponentRecord
                requested (1, 4) double
            end
            arguments (Output)
                position (1, 4) double
            end
            position = requested;
            definition = app.Registry.get(component.Factory, component.CreationArguments);
            property = definition.getProperty("Position");
            if ~isempty(property) && yamada.model.PositionGeometry.applies(property.Application.ValuePolicy) && ...
                    component.Id ~= app.Document.RootComponentId && app.previewHandleCount() > 0 && ...
                    isKey(app.PreviewHandles, component.Id)
                position = double(app.PreviewHandles(component.Id).Position);
            end
        end

        function [position, transform] = interactionPixelPosition(app, component, requested)
            % interactionPixelPosition Express a non-pixel gesture start in parent-local pixels.
            arguments (Input)
                app (1, 1) yamada
                component (1, 1) yamada.model.ComponentRecord
                requested (1, 4) double
            end
            arguments (Output)
                position (1, 4) double
                transform double
            end
            position = requested;
            transform = [];
            if component.Id == app.Document.RootComponentId || app.previewHandleCount() == 0 || ...
                    ~isKey(app.PreviewHandles, component.Id)
                return
            end
            preview = app.PreviewHandles(component.Id);
            if ~isvalid(preview) || ~isprop(preview, "Units") || string(preview.Units) == "pixels"
                return
            end

            % Derive the native unit mapping from one native Position and its pixel rectangle.
            try
                native = double(preview.Position);
                pixels = double(getpixelposition(preview));
            catch
                return
            end
            if any(~isfinite([native pixels])) || any(pixels(3:4) <= 0) || any(native(3:4) <= 0)
                return
            end
            scale = native(3:4) ./ pixels(3:4);
            transform = [scale, native(1:2) - pixels(1:2) .* scale];
            position = round([(requested(1:2) - transform(3:4)) ./ scale, requested(3:4) ./ scale]);
        end

        function position = interactionUnitPosition(~, pixels, transform)
            % interactionUnitPosition Convert a committed pixel rectangle back to native Position units.
            arguments (Input)
                ~
                pixels (1, 4) double
                transform (1, 4) double
            end
            arguments (Output)
                position (1, 4) double
            end
            % Keep four decimals so normalized literals stay readable without losing pixel precision.
            scale = transform(1:2);
            position = round([pixels(1:2) .* scale + transform(3:4), pixels(3:4) .* scale], 4);
        end

        function constraint = previewResizeConstraint(app, component, definition)
            % previewResizeConstraint Publish orientation-aware handle affordances from shared constraints.
            arguments (Input)
                app (1, 1) yamada
                component (1, 1) yamada.model.ComponentRecord
                definition (1, 1) yamada.model.ComponentDefinition
            end
            arguments (Output)
                constraint (1, 1) string
            end
            constraint = definition.resizeConstraintFor(component.CreationArguments);
            property = definition.getProperty("Position");
            if isempty(property) || ~yamada.model.PositionGeometry.applies(property.Application.ValuePolicy), return, end
            orientation = "";
            if app.previewHandleCount() > 0 && isKey(app.PreviewHandles, component.Id)
                target = app.PreviewHandles(component.Id);
                if isprop(target, "Orientation"), orientation = string(target.Orientation); end
            end
            spec = yamada.model.PositionGeometry.constraint(property.Application.ValuePolicy, orientation, strlength(orientation) > 0);
            if ~spec.Known, return, end
            constraint = "free";
            if ~isnan(spec.Ratio), constraint = "aspectRatio"; end
            if spec.FixedIndex == 3, constraint = "fixedWidth"; end
            if spec.FixedIndex == 4, constraint = "fixedHeight"; end
        end

        function position = applyResizePolicy(app, position, startPosition, kind)
            % applyResizePolicy Apply registry-defined control size constraints.
            arguments (Input)
                app (1, 1) yamada
                position (1, 4) double
                startPosition (1, 4) double
                kind (1, 1) string
            end
            arguments (Output)
                position (1, 4) double
            end

            % Registry metadata captures documented MATLAB control constraints.
            component = app.selectedComponent();
            if isempty(component)
                return
            end
            definition = app.Registry.get(component.Factory, component.CreationArguments);
            property = definition.getProperty("Position");
            if ~isempty(property) && yamada.model.PositionGeometry.applies(property.Application.ValuePolicy)
                orientation = "";
                if app.previewHandleCount() > 0 && isKey(app.PreviewHandles, component.Id)
                    target = app.PreviewHandles(component.Id);
                    if isprop(target, "Orientation"), orientation = string(target.Orientation); end
                end
                spec = yamada.model.PositionGeometry.constraint(property.Application.ValuePolicy, ...
                    orientation, strlength(orientation) > 0);
                position = yamada.model.PositionGeometry.resize(position, startPosition, kind, spec);
                return
            end
            policy = definition.resizeConstraintFor(component.CreationArguments);
            if policy == "fixedHeight"
                position(2) = startPosition(2);
                position(4) = startPosition(4);
                return
            end
            if policy ~= "aspectRatio"
                return
            end
            ratio = startPosition(3) / max(startPosition(4), 1);
            if app.previewHandleCount() > 0 && isKey(app.PreviewHandles, component.Id)
                runtimePosition = app.previewBounds(component.Id);
                ratio = runtimePosition(3) / max(runtimePosition(4), eps);
            end
            horizontal = contains(kind, "e") || contains(kind, "w");
            vertical = contains(kind, "n") || contains(kind, "s");
            if horizontal && ~vertical
                position(4) = position(3) / max(ratio, eps);
            elseif vertical && ~horizontal
                position(3) = position(4) * ratio;
            else
                widthDelta = abs(position(3) - startPosition(3));
                heightDelta = abs(position(4) - startPosition(4));
                if widthDelta >= heightDelta * ratio
                    position(4) = position(3) / max(ratio, eps);
                else
                    position(3) = position(4) * ratio;
                end
            end
            if contains(kind, "w")
                position(1) = startPosition(1) + startPosition(3) - position(3);
            end
            position(3:4) = max(round(position(3:4)), 1);
        end

        function previewComponentButtonDown(app, componentId)
            % previewComponentButtonDown Select and begin absolute drag editing.
            arguments (Input)
                app (1, 1) yamada
                componentId string
            end

            component = app.Document.getComponent(componentId);
            if isempty(component)
                return
            end
            app.SelectedComponentId = componentId;
            app.refreshInspector();
            if component.Id == app.Document.RootComponentId || ...
                    strlength(component.ParentId) == 0
                return
            end
            parent = app.Document.getComponent(component.ParentId);
            position = component.getProperty("Position");
            if isempty(position) || position.ValueKind ~= "literal" || ...
                    ~isnumeric(position.LiteralValue) || parent.Factory == "uigridlayout"
                app.refreshEditCommands();
                return
            end
            app.DragComponentId = componentId;
            app.DragStartPoint = double(app.UIFigure.CurrentPoint);
            app.DragStartPosition = app.interactionInputPosition(component, position.LiteralValue);
            app.UIFigure.WindowButtonMotionFcn = @(~, ~) app.previewDragMoved();
            app.UIFigure.WindowButtonUpFcn = @(~, ~) app.previewDragFinished();
            app.refreshEditCommands();
        end

        function previewDragMoved(app)
            % previewDragMoved Move the preview handle while preserving source units.
            arguments (Input)
                app (1, 1) yamada
            end

            if strlength(app.DragComponentId) == 0 || app.previewHandleCount() == 0
                return
            end
            key = app.DragComponentId;
            if ~isKey(app.PreviewHandles, key)
                return
            end
            preview = app.PreviewHandles(key);
            delta = double(app.UIFigure.CurrentPoint) - app.DragStartPoint;
            position = app.DragStartPosition;
            position(1:2) = round(position(1:2) + delta(1:2));
            parent = preview.Parent;
            if isprop(parent, "InnerPosition")
                bounds = double(parent.InnerPosition);
            else
                bounds = double(parent.Position);
            end
            position(1) = max(0, min(position(1), bounds(3) - position(3)));
            position(2) = max(0, min(position(2), bounds(4) - position(4)));
            preview.Position = position;
        end

        function previewDragFinished(app)
            % previewDragFinished Commit one completed preview drag to the model.
            arguments (Input)
                app (1, 1) yamada
            end

            if strlength(app.DragComponentId) == 0 || app.previewHandleCount() == 0
                return
            end
            componentId = app.DragComponentId;
            preview = app.PreviewHandles(componentId);
            sourcePosition = double(preview.Position);
            sourcePosition = round(sourcePosition);
            app.UIFigure.WindowButtonMotionFcn = [];
            app.UIFigure.WindowButtonUpFcn = [];
            app.DragComponentId = "";
            app.LastOverlayValue = struct();
            % A click without movement edits nothing, so it shows no progress.
            changed = ~isequal(sourcePosition, app.DragStartPosition);
            release = app.beginOperation("Move", changed);
            if isempty(release)
                % The running operation refreshes the Preview; drop this gesture's display change.
                preview.Position = app.DragStartPosition;
                return
            end
            applied = false;
            if changed
                applied = app.commitOverlayPosition(componentId, sourcePosition);
                if ~applied
                    preview.Position = app.DragStartPosition;
                end
            end
            app.completeEdit(@() app.refreshViews(yamada.ui.RefreshRequest("properties", componentId, "Position")), "", applied);
        end

        function message = inspectorValueCommitted(app, componentId, path, value)
            % inspectorValueCommitted Parse and commit one native property-row value.
            arguments (Input)
                app (1, 1) yamada
                componentId (1, 1) string
                path (1, 1) string
                value
            end
            arguments (Output)
                message (1, 1) string
            end

            component = app.Document.getComponent(componentId);
            if isempty(component) || componentId ~= app.SelectedComponentId
                message = "Selection changed before the edit could be applied.";
                return
            end
            % Geographic limits arrive as one parsed latitude and longitude pair.
            if path == "GeographicLimits" && component.Factory == "geoaxes"
                message = app.commitAxesSetting(app.Document,componentId,path,value,"set");
                return
            end
            % An axis style arrives as the encoded keyword chosen in its drop-down.
            if path == "AxisStyle" && any(component.Factory == ["axes","uiaxes"])
                [value, safe] = omal.MatlabLiteralParser.parse(string(value));
                if ~safe, message = "Choose an axis style."; return, end
                message = app.commitAxesSetting(app.Document,componentId,path,value,"set");
                return
            end
            % The vis3d toggle arrives as the check box state.
            if path == "AxisVis3d" && any(component.Factory == ["axes","uiaxes"])
                message = app.commitAxesSetting(app.Document,componentId,path,logical(value),"set");
                return
            end
            if any(yamada.model.AxesInspectorProperties.paths(component.Factory) == path)
                if path == "TickLabelFormat"
                    [value, safe] = omal.MatlabLiteralParser.parse(string(value));
                    if ~safe, message = "Choose a geographic tick label format."; return, end
                end
                message = app.commitAxesSetting(app.Document,componentId,path,value,"set");
                return
            end
            definition = app.inspectorDefinition(component, path);
            allowsEmpty = isfield(definition.ValueSchema, "allowsEmpty") && ...
                definition.ValueSchema.allowsEmpty;
            % Honor the catalog contract before adapter-specific shape checks.
            isAllowedEmpty = isempty(value) && allowsEmpty;
            if ~isAllowedEmpty && any(definition.Editor == ["url", "asset"])
                if ~(ischar(value) && isrow(value)) && ~(isstring(value) && isscalar(value))
                    message = "Enter one path or URL as text.";
                    app.setStatus(message);
                    return
                end
                if contains(string(value), newline) || contains(string(value), char(13))
                    message = "URL must not contain line breaks.";
                    app.setStatus(message);
                    return
                end
            elseif ~isAllowedEmpty && definition.Editor == "text"
                if ~(ischar(value) && isrow(value)) && ~(isstring(value) && isscalar(value))
                    message = "Enter one text value.";
                    app.setStatus(message);
                    return
                end
            elseif ~isAllowedEmpty && definition.Editor ~= "multilineText" && ...
                    (ischar(value) || (isstring(value) && isscalar(value)))
                [value, isLiteral] = omal.MatlabLiteralParser.parse(string(value));
                if ~isLiteral
                    message = "Enter a supported MATLAB literal.";
                    app.setStatus(message);
                    return
                end
            end
            changes = yamada.model.PropertyTransaction.singleChange(path, value);
            message = app.inspectorValuesCommitted(componentId, changes);
        end

        function message = inspectorValuesCommitted(app, componentId, changes)
            % inspectorValuesCommitted Validate and apply a complete candidate property batch.
            arguments (Input)
                app (1, 1) yamada
                componentId (1, 1) string
                changes (1, :) struct
            end
            arguments (Output)
                message (1, 1) string
            end

            release = app.beginOperation("Property edit", true);
            if isempty(release)
                message = string(app.StatusLabel.Text);
                return
            end
            component = app.Document.getComponent(componentId);
            if isempty(component) || componentId ~= app.SelectedComponentId
                message = "Selection changed before the edit could be applied.";
                return
            end
            if isempty(changes) || ~isfield(changes, "Path") || ~isfield(changes, "Value")
                message = "Each property update must include a path and value.";
                app.setStatus(message);
                return
            end
            [message, paths] = app.commitPropertyBatch(component, changes);
            if ~isempty(paths)
                app.completeEdit(@() app.refreshViews(yamada.ui.RefreshRequest("properties", component.Id, paths)));
            end
        end

        function [message, paths] = commitPropertyBatch(app, component, changes)
            % commitPropertyBatch Validate and apply one requested property batch of a component.
            %   Inspector rows, editor dialogs, and overlay gestures all commit through
            %   this path, so every accepted request passes the same batch validation,
            %   dependent restatement, and post-commit validation. It reports any
            %   rejection in the status bar and returns the committed paths, which are
            %   empty when nothing changed.
            arguments (Input)
                app (1, 1) yamada
                component (1, 1) yamada.model.ComponentRecord
                changes (1, :) struct
            end
            arguments (Output)
                message (1, 1) string
                paths (1, :) string
            end

            paths = strings(1, 0);
            % Keep the unstaged snapshot as the only record of the starting values.
            initial = app.inspectorTransaction(component);
            % A request equal to the effective value is not an edit, whatever the source holds.
            unchanged = arrayfun(@(change) initial.matches(string(change.Path), change.Value), changes);
            changes = changes(~unchanged);
            if isempty(changes)
                message = "";
                return
            end
            draft = initial;
            try
                for index = 1:numel(changes)
                    draft = draft.stage(string(changes(index).Path), changes(index).Value);
                end
            catch exception
                message = string(exception.message);
                app.setStatus(message);
                return
            end
            for index = 1:numel(changes)
                entry = component.getProperty(string(changes(index).Path));
                if ~isempty(entry) && ~entry.IsEditable && ~yamada.source.AxesSettingPlacement.isImplied(entry)
                    message = "This source-backed property is read-only.";
                    app.setStatus(message);
                    return
                end
            end
            definitions = arrayfun(@(state) state.Definition, app.inspectorStates(component));
            draft = app.reconcileItemSelectionValues(initial, draft, definitions);
            message = yamada.validation.PropertyBatchValidator.validate(definitions, draft);
            if strlength(message) > 0
                app.setStatus(message);
                return
            end
            % Carry physical geometry across Units changes, then restate diverged dependents.
            batch = app.unitsGeometryChanges(component, draft.changes());
            batch = app.manualModeValueChanges(component, batch);
            % Measuring the Preview can dispatch queued input, so recheck the target it measured.
            current = app.Document.getComponent(component.Id);
            if isempty(current) || current ~= component
                message = "Selection changed before the edit could be applied.";
                app.setStatus(message);
                return
            end
            % The model restates dependents, applies, and validates as one edit; callers refresh views.
            try
                batch = app.Document.commitPropertyChanges(component.Id, batch);
            catch exception
                message = string(exception.message);
                app.setStatus(message);
                return
            end
            paths = string({batch.Path});
        end

        function changes = manualModeValueChanges(app, component, changes)
            % manualModeValueChanges Store the MATLAB-computed value when a Mode leaves auto without one.
            %   The Preview applies only the explicit source settings, so its live
            %   value is what MATLAB derives from them at this moment. Writing it
            %   beside 'manual' makes reopening the app show the same value.
            arguments (Input)
                app (1, 1) yamada
                component (1, 1) yamada.model.ComponentRecord
                changes (1, :) struct
            end
            arguments (Output)
                changes (1, :) struct
            end
            if app.previewHandleCount() == 0 || ~isKey(app.PreviewHandles, component.Id), return, end
            preview = app.PreviewHandles(component.Id);
            if ~isvalid(preview), return, end
            paths = string({changes.Path});
            for index = find(endsWith(paths, "Mode"))
                value = changes(index).Value;
                base = extractBefore(paths(index), strlength(paths(index)) - 3);
                if ~(ischar(value) || isstring(value)) || string(value) ~= "manual" || any(paths == base) || ...
                        ~isempty(component.getProperty(base)) || ~isprop(preview, base)
                    continue
                end
                % Read the live value only after pending automatic layout has settled.
                try
                    drawnow;
                    current = preview.(base);
                catch
                    continue
                end
                changes(end + 1) = struct("Path", base, "Value", {current}); %#ok<AGROW>
            end
        end

        function changes = unitsGeometryChanges(app, component, changes)
            % unitsGeometryChanges Convert stored geometry literals so a Units change keeps their extent.
            %   MATLAB reinterprets Position after Units in source order, so a new
            %   Units value is paired with the Preview's same rectangle measured in
            %   those units. Non-literal or unavailable geometry is left unchanged.
            arguments (Input)
                app (1, 1) yamada
                component (1, 1) yamada.model.ComponentRecord
                changes (1, :) struct
            end
            arguments (Output)
                changes (1, :) struct
            end
            paths = string({changes.Path});
            if ~any(paths == "Units") || app.previewHandleCount() == 0 || ~isKey(app.PreviewHandles, component.Id)
                return
            end
            preview = app.PreviewHandles(component.Id);
            if ~isvalid(preview) || ~isprop(preview, "Units"), return, end
            units = string(changes(paths == "Units").Value);
            original = preview.Units;

            % Measure each stored geometry literal in the new units, then restore the Preview.
            for path = yamada.model.PositionGeometry.RectanglePaths
                entry = component.getProperty(path);
                if any(paths == path) || isempty(entry) || ~entry.IsEditable || entry.ValueKind ~= "literal" || ...
                        ~isprop(preview, path)
                    continue
                end
                try
                    preview.Units = units;
                    converted = round(double(preview.(path)), 4);
                    preview.Units = original;
                catch
                    preview.Units = original;
                    continue
                end
                if isequal(size(converted), [1 4]) && all(isfinite(converted))
                    changes(end + 1) = struct("Path", path, "Value", {converted}); %#ok<AGROW>
                end
            end
        end

        function message = commitAxesSetting(app,document,id,path,value,action)
            % commitAxesSetting Commit axes Inspector input only for the current document and selection.
            arguments (Input)
                app (1,1) yamada
                document (1,1) yamada.model.DocumentModel
                id (1,1) string
                path (1,1) string
                value
                action (1,1) string
            end
            arguments (Output)
                message (1,1) string
            end
            message = "";
            % An axes setting is a property edit to the user, whichever object owns it.
            release = app.beginOperation("Property edit", true);
            if isempty(release)
                message = string(app.StatusLabel.Text);
                return
            end
            if isempty(app.Document) || app.Document ~= document || app.SelectedComponentId ~= id
                message = "Selection changed before the edit could be applied.";
                return
            end
            try
                [applied, paths] = document.editAxesInspector(id,path,value,action);
            catch exception
                message = string(exception.message);
                app.setStatus(message);
                return
            end
            if applied
                app.completeEdit(@() app.refreshViews(yamada.ui.RefreshRequest("properties",id,paths)));
            end
        end

        function openAxesTextSettings(app,id,group)
            % openAxesTextSettings Open a specialized Inspector editor or navigate to its owning axes.
            arguments (Input)
                app (1,1) yamada
                id (1,1) string
                group (1,1) string
            end
            if isempty(app.Document) || app.SelectedComponentId ~= id, return, end
            document = app.Document;
            if group == "Colormap"
                axesId = document.getComponent(id).ParentId;
                app.SelectedComponentId = axesId;
                app.synchronizeHierarchySelection();
                app.refreshInspector();
                picker = findall(app.InspectorView.contentGrid(),"Tag","yamada-colormap-preset");
                if isscalar(picker)
                    % Flush newly created Inspector controls before observing resize events.
                    drawnow;
                    if ~isvalid(app) || ~isvalid(picker) || app.SelectedComponentId ~= axesId, return, end
                    yamada.ui.waitForPreviewLayout(app.UIFigure, picker);
                    if isvalid(app) && isvalid(picker) && app.SelectedComponentId == axesId
                        app.InspectorView.reveal(picker.Parent);
                    end
                end
                app.refreshEditCommands();
                app.scheduleOverlayRefresh();
                return
            end
            if group == "EditColormap"
                component = document.getComponent(id);
                settings = component.getSettings("Colormap");
                if ~isempty(settings)
                    map = settings(end).LiteralValue;
                elseif ~isempty(app.PreviewHandles) && isKey(app.PreviewHandles,id)
                    native = app.PreviewHandles(id);
                    if ~isvalid(native), return, end
                    map = native.Colormap;
                else
                    return
                end
                yamada.ui.inspector.CustomColormapDialog.open(app.UIFigure,map, ...
                    @(value) app.commitAxesSetting(document,id,"Colormap",value,"set"));
                return
            end
            yamada.ui.inspector.AxesTextSettingsDialog.open(app.UIFigure,group, ...
                @() app.axesTextSettingsSnapshot(document,id,group), ...
                @(path,value,action) app.commitAxesSetting(document,id,path,value,action));
        end

        function rows = axesTextSettingsSnapshot(app,document,id,group)
            % axesTextSettingsSnapshot Copy current literal and native default values for the popup.
            arguments (Input)
                app (1,1) yamada
                document (1,1) yamada.model.DocumentModel
                id (1,1) string
                group (1,1) string
            end
            arguments (Output)
                rows (1,:) struct
            end
            rows = struct("Path",{},"Value",{},"Editable",{},"Shared",{},"CanShare",{});
            if isempty(app.Document) || app.Document ~= document || app.SelectedComponentId ~= id, return, end
            component = document.getComponent(id);
            for member = yamada.model.AxesInspectorProperties.Names
                path = group + "." + member;
                settings = component.getSettings(path);
                value = [];
                editable = component.IsEditable;
                if ~isempty(settings)
                    setting = settings(end);
                    editable = editable && setting.IsCertain && setting.ValueKind == "literal" && ...
                        (setting.IsEditable || setting.Method == "functionCall");
                    if editable, value = setting.LiteralValue; end
                elseif ~isempty(app.PreviewHandles) && isKey(app.PreviewHandles,id)
                    preview = app.PreviewHandles(id);
                    value = preview.(group).(member);
                end
                [shared, canShare, titleValue] = yamada.model.AxesInspectorProperties.subtitleLink(component,path);
                if shared, value = titleValue; end
                rows(end+1) = struct("Path",path,"Value",{value},"Editable",editable && ~shared, ...
                    "Shared",shared,"CanShare",canShare); %#ok<AGROW>
            end
        end

        function draft = reconcileItemSelectionValues(app, initial, draft, definitions)
            % reconcileItemSelectionValues Preserve selections across Items pair edits.
            %   ItemsData changes the value domain from display labels to paired
            %   literals. Translate the current selection by its item index from the
            %   unstaged initial candidates to the draft candidates and return the
            %   updated draft, preventing an out-of-domain stale Value.
            arguments (Input)
                app (1, 1) yamada
                initial (1, 1) yamada.model.PropertyTransaction
                draft (1, 1) yamada.model.PropertyTransaction
                definitions yamada.model.PropertyDefinition
            end
            arguments (Output)
                draft (1, 1) yamada.model.PropertyTransaction
            end

            % Translate only an item-selection Value after an Items pair edit.
            if isempty(app.Registry)
                return
            end
            changedPaths = draft.Paths(draft.IsStaged);
            if ~any(changedPaths == "Items") && ~any(changedPaths == "ItemsData")
                return
            end
            isSelection = arrayfun(@(definition) definition.Path == "Value" && ...
                definition.Editor == "itemSelection", definitions);
            if ~any(isSelection)
                return
            end
            % Both candidate lists must be known; an unknown ItemsData is not an absent one.
            if ~initial.hasValue("Items") || ~initial.hasValue("ItemsData") || ~draft.hasValue("Value")
                return
            end

            % Map the selected item indices from the starting candidates to the edited ones.
            [oldCandidates, oldValid] = itemSelectionCandidates( ...
                initial.value("Items"), initial.value("ItemsData"));
            [newCandidates, newValid] = itemSelectionCandidates( ...
                draft.value("Items"), draft.value("ItemsData"));
            if ~oldValid || ~newValid || isempty(newCandidates)
                return
            end
            selected = itemSelectionCells(draft.value("Value"));
            if isempty(selected)
                return
            end
            indices = itemSelectionIndices(selected, oldCandidates);
            if isempty(indices) || any(indices > numel(newCandidates))
                return
            end
            translated = itemSelectionOutput(newCandidates(indices));
            if ~isequaln(translated, draft.value("Value"))
                draft = draft.stage("Value", translated);
            end
        end
        function refreshInspector(app)
            % refreshInspector Rebuild or synchronize the current inspector surface.
            arguments (Input)
                app (1, 1) yamada
            end

            component = app.selectedComponent();
            if isempty(component)
                app.clearInspector();
                return
            end
            surfaceKey = app.inspectorSurfaceKey(component);
            if surfaceKey ~= app.InspectorSurfaceKey
                app.rebuildInspector(component, surfaceKey);
            else
                if component.Id ~= app.InspectorComponentId
                    app.saveInspectorViewState();
                    for row = app.InspectorRows, row.rebind(component.Id); end
                    app.InspectorComponentId = component.Id;
                    app.refreshInspectorValues(component);
                    app.restoreInspectorViewState(component.Id);
                    return
                end
                app.refreshInspectorValues(component);
            end
        end

        function rebuildInspector(app, component, surfaceKey)
            % rebuildInspector Replace inspector rows for a new effective surface.
            arguments (Input)
                app (1, 1) yamada
                component (1, 1) yamada.model.ComponentRecord
                surfaceKey (1, 1) string
            end

            % Rebuild all category and row controls for a changed surface only.
            states = app.inspectorStates(component);
            rows = app.inspectorRowsFor(component, states);
            categories = unique(string({rows.Category}), "stable");
            app.saveInspectorViewState();
            app.InspectorView.clear();
            app.InspectorRows = yamada.ui.inspector.InspectorPropertyRow.empty;
            content = app.InspectorView.contentGrid();
            content.RowHeight = repmat({"fit"}, 1, numel(categories));
            contentHeight = 0;
            for categoryIndex = 1:numel(categories)
                category = categories(categoryIndex);
                indices = find(string({rows.Category}) == category);
                rowHeights = zeros(1, numel(indices));
                for rowIndex = 1:numel(indices)
                    rowState = rows(indices(rowIndex));
                    heightDefinition = rowState;
                    if ~rowState.IsComposite
                        % Singleton rows retain the catalog definition needed by
                        % editor-specific sizing, such as two-value date limits.
                        heightDefinition = states(rowState.MemberIndices).Definition;
                    end
                    rowHeights(rowIndex) = ...
                        yamada.ui.inspector.InspectorPropertyRow.rowHeight(heightDefinition);
                end
                contentHeight = contentHeight + 40 + sum(rowHeights) + 3 * numel(indices);
                section = yamada.ui.inspector.InspectorCategorySection(content, category, numel(indices));
                section.setLayoutRow(categoryIndex);
                for rowIndex = 1:numel(indices)
                    rowState = rows(indices(rowIndex));
                    binding = rowState;
                    if ~rowState.IsComposite
                        binding = states(rowState.MemberIndices).Definition;
                    end
                    row = yamada.ui.inspector.InspectorPropertyRow(section.contentGrid(), rowIndex, ...
                        component.Id, binding, @(id, path, text) ...
                        app.inspectorValueCommitted(id, path, text), @(id, changes) ...
                        app.inspectorValuesCommitted(id, changes), @(id, group) app.openAxesTextSettings(id,group));
                    section.setRowHeight(rowIndex, rowHeights(rowIndex));
                    app.InspectorRows(end + 1) = row;
                end
            end
            app.InspectorView.setContentHeight(max(contentHeight, 1));
            app.synchronizeInspectorRows(component, states, rows);
            app.restoreInspectorViewState(component.Id);
            app.InspectorComponentId = component.Id;
            app.InspectorSurfaceKey = surfaceKey;
        end

        function refreshInspectorValues(app, component)
            % refreshInspectorValues Synchronize values without replacing the surface.
            arguments (Input)
                app (1, 1) yamada
                component (1, 1) yamada.model.ComponentRecord
            end

            % Preserve row controls when explicit values, history, or preview change.
            states = app.inspectorStates(component);
            rows = app.inspectorRowsFor(component, states);
            rowIds = string({rows.Id});
            existingIds = arrayfun(@(row) row.identifier(), app.InspectorRows);
            if numel(rows) ~= numel(app.InspectorRows) || ~isequal(rowIds, existingIds)
                app.rebuildInspector(component, app.inspectorSurfaceKey(component));
                return
            end
            app.synchronizeInspectorRows(component, states, rows);
        end

        function clearInspector(app)
            % clearInspector Remove transient inspector state for no selection.
            arguments (Input)
                app (1, 1) yamada
            end

            app.InspectorRows = yamada.ui.inspector.InspectorPropertyRow.empty;
            app.InspectorComponentId = "";
            app.InspectorSurfaceKey = "";
            app.InspectorViewState = dictionary(string([]), {});
            app.InspectorView.clear();
        end

        function saveInspectorViewState(app)
            % saveInspectorViewState Cache invalid drafts before the active row tree is destroyed.
            arguments (Input)
                app (1, 1) yamada
            end

            if strlength(app.InspectorComponentId) == 0 || isempty(app.InspectorRows)
                return
            end
            states = arrayfun(@(row) row.snapshotTransientState(), app.InspectorRows);
            app.InspectorViewState{app.InspectorComponentId} = states;
        end

        function restoreInspectorViewState(app, componentId)
            % restoreInspectorViewState Restore compatible invalid drafts for a rebuilt component.
            arguments (Input)
                app (1, 1) yamada
                componentId (1, 1) string
            end

            if ~isKey(app.InspectorViewState, componentId)
                return
            end
            states = app.InspectorViewState{componentId};
            for stateIndex = 1:numel(states)
                for rowIndex = 1:numel(app.InspectorRows)
                    app.InspectorRows(rowIndex).restoreTransientState(states(stateIndex));
                end
            end
        end

        function [states, categories] = sortedInspectorStates(~, states)
            % sortedInspectorStates Order effective definitions by declared category and order.
            arguments (Input)
                ~
                states
            end
            arguments (Output)
                states
                categories (1, :) string
            end

            categories = unique(arrayfun(@(state) state.Definition.Category, states), "stable");
            ordered = states([]);
            for category = categories
                members = states(arrayfun(@(state) state.Definition.Category == category, states));
                [~, order] = sort(arrayfun(@(state) state.Definition.Order, members));
                ordered = [ordered, members(order)]; %#ok<AGROW>
            end
            states = ordered;
        end

        function rows = inspectorRowsFor(app, component, states)
            % inspectorRowsFor Project one effective property surface into catalog-owned rows.
            arguments (Input)
                app (1, 1) yamada
                component (1, 1) yamada.model.ComponentRecord
                states
            end
            arguments (Output)
                rows (1, :) struct
            end

            parentFactory = "";
            if strlength(component.ParentId) > 0
                parent = app.Document.getComponent(component.ParentId);
                parentFactory = parent.Factory;
            end
            if component.isReleaseUnavailable()
                rows = yamada.ui.inspector.InspectorSurfaceBuilder.build("", parentFactory, states, ...
                    yamada.model.InspectorRowDefinition.empty);
            else
                definition = app.Registry.get(component.Factory, component.CreationArguments);
                rows = yamada.ui.inspector.InspectorSurfaceBuilder.build( ...
                    definition.Id, parentFactory, states, app.Registry.inspectorRows());
            end
        end

        function states = inspectorStates(app, component)
            % inspectorStates Append retained source-only entries to effective definitions.
            arguments (Input)
                app (1, 1) yamada
                component (1, 1) yamada.model.ComponentRecord
            end

            % Preserve unsupported source assignments without making them editable.
            states = app.Document.getEffectivePropertyStates(component.Id);
            if ~component.isReleaseUnavailable()
                definition = app.Registry.get(component.Factory, component.CreationArguments);
                style = definition.styleFor(component.CreationArguments);
                applicable = arrayfun(@(state) isempty(state.Definition.ApplicableStyles) || ...
                    any(state.Definition.ApplicableStyles == style), states) & ...
                    arrayfun(@(state) state.Definition.AuditDisposition ~= "omitted", states);
                groups = yamada.model.AxesInspectorProperties.groups(component.Factory);
                for index = 1:numel(states)
                    definition = states(index).Definition;
                    if isfield(definition.Metadata,"axesTextMember")
                        applicable(index) = definition.Metadata.axesTextMember == "String";
                    elseif any(groups == definition.Path)
                        applicable(index) = false;
                    end
                end
                states = states(applicable);
                if component.Factory == "colorbar"
                    mapDefinition = yamada.model.PropertyDefinition("AxesColormap",[],false,false, ...
                        struct("displayName","Colormap","category","Appearance","editor","colormapPreview"));
                    states(end+1) = struct("Definition",mapDefinition,"Entry",yamada.model.PropertyEntry.empty, ...
                        "IsExplicit",false,"Resolution",yamada.model.PropertyState(mapDefinition));
                end
            end
            effectivePaths = string(arrayfun(@(state) state.Definition.Path, states));
            for index = 1:numel(component.Properties)
                entry = component.Properties(index);
                if any(effectivePaths == entry.Path) || any(yamada.model.AxesInspectorProperties.paths(component.Factory) == entry.Path)
                    continue
                end
                metadata = struct("category", "Source", "order", index, ...
                    "auditDisposition", "readOnly", "displayName", entry.Path);
                sourceState = struct("Definition", yamada.model.PropertyDefinition( ...
                    entry.Path, [], false, false, metadata), "Entry", entry, ...
                    "IsExplicit", true, "Resolution", yamada.model.PropertyState());
                sourceState.Resolution = yamada.model.PropertyState(sourceState.Definition, entry);
                states(end + 1) = sourceState; %#ok<AGROW>
            end
        end

        function definition = inspectorDefinition(app, component, path)
            % inspectorDefinition Find one currently effective inspector definition.
            arguments (Input)
                app (1, 1) yamada
                component (1, 1) yamada.model.ComponentRecord
                path (1, 1) string
            end
            arguments (Output)
                definition (1, 1) yamada.model.PropertyDefinition
            end

            states = app.inspectorStates(component);
            index = find(arrayfun(@(state) state.Definition.Path == path, states), 1);
            if isempty(index)
                definition = yamada.model.PropertyDefinition(path, [], false, false, ...
                    struct("auditDisposition", "readOnly"));
            else
                definition = states(index).Definition;
            end
        end

        function transaction = inspectorTransaction(app, component)
            % inspectorTransaction Copy all current effective values into one candidate state.
            arguments (Input)
                app (1, 1) yamada
                component (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                transaction (1, 1) yamada.model.PropertyTransaction
            end

            states = app.inspectorStates(component);
            definitions = arrayfun(@(state) state.Definition, states);
            parentFactory = "";
            if strlength(component.ParentId) > 0
                parentFactory = app.Document.getComponent(component.ParentId).Factory;
            end
            if component.Factory == "colorbar"
                defaults = struct("Found",false(1,numel(definitions)),"Values",{cell(1,numel(definitions))});
                if ~isempty(app.PreviewHandles) && isKey(app.PreviewHandles,component.Id)
                    native = app.PreviewHandles(component.Id);
                    for index = 1:numel(definitions)
                        path = definitions(index).Path;
                        if isvalid(native) && isprop(native,path)
                            defaults.Found(index) = true;
                            defaults.Values{index} = native.(path);
                        end
                    end
                end
            else
                defaults = app.DefaultValueProvider.resolveAll(component, parentFactory, definitions);
            end
            values = cell(1, numel(states));
            known = false(1, numel(states));
            for index = 1:numel(states)
                entry = states(index).Entry;
                resolved = states(index).Resolution;
                if resolved.IsKnown
                    values{index} = resolved.EffectiveValue;
                    known(index) = true;
                elseif isempty(entry) && strlength(resolved.EffectKey) == 0 && defaults.Found(index) && ...
                        states(index).Definition.Application.EffectStatus ~= "unsupported"
                    values{index} = defaults.Values{index};
                    known(index) = true;
                end
            end
            transaction = yamada.model.PropertyTransaction( ...
                string({definitions.Path}), values, known);
        end

        function synchronizeInspectorRows(app, component, states, rows)
            % synchronizeInspectorRows Load current model values into stable native rows.
            arguments (Input)
                app (1, 1) yamada
                component (1, 1) yamada.model.ComponentRecord
                states
                rows (1, :) struct
            end

            parentFactory = "";
            if strlength(component.ParentId) > 0
                parentFactory = app.Document.getComponent(component.ParentId).Factory;
            end
            definitions = arrayfun(@(state) state.Definition, states);
            defaults = app.DefaultValueProvider.resolveAll(component, parentFactory, definitions);
            relatedTransaction = app.inspectorTransaction(component);
            relatedValues = struct("Paths", relatedTransaction.Paths, ...
                "Values", {relatedTransaction.DraftValues}, ...
                "KnownValues", relatedTransaction.KnownValues);
            % Stored inputs and setting order let composite rows present source-held values.
            members = repmat(struct("Path", "", "Value", "", "RawValue", [], ...
                "IsEditable", false, "IsKnown", false, "Reason", "", ...
                "StoredValue", [], "HasStoredValue", false, "StoredEditable", false, ...
                "Sequence", NaN, "Conflict", "", "Warning", ""), 1, numel(states));
            for index = 1:numel(states)
                entry = states(index).Entry;
                value = "";
                rawValue = [];
                isKnown = false;
                editable = states(index).Resolution.IsEditable;
                resolved = states(index).Resolution;
                if ~isempty(entry)
                    value = yamada.ui.InspectorValueFormatter.format(entry);
                    editable = editable && entry.IsEditable;
                end
                if resolved.IsReleaseUnavailable
                    rawValue = resolved.ExplicitValue;
                    editable = false;
                elseif resolved.IsKnown
                    rawValue = resolved.EffectiveValue;
                    isKnown = true;
                elseif isempty(entry) && strlength(resolved.EffectKey) == 0 && defaults.Found(index) && ...
                        states(index).Definition.Application.EffectStatus ~= "unsupported"
                    rawValue = defaults.Values{index};
                    isKnown = true;
                end
                % Only a value MATLAB defines but yamada could not read stays unknown here.
                probeFailed = ~resolved.IsReleaseUnavailable && ~resolved.IsKnown && isempty(entry) && ...
                    strlength(resolved.EffectKey) == 0 && ~defaults.Found(index) && ...
                    states(index).Definition.Application.EffectStatus ~= "unsupported";
                if isKnown
                    displayEntry = yamada.model.PropertyEntry(states(index).Definition.Path, rawValue);
                    value = yamada.ui.InspectorValueFormatter.format(displayEntry);
                elseif ~isempty(entry) && entry.ValueKind == "literal"
                    if states(index).Definition.Category ~= "Source", value = "<unresolved>"; end
                    editable = false;
                end
                if resolved.IsReleaseUnavailable
                    members(index).Reason = resolved.ReadOnlyReason;
                elseif ~isKnown
                    members(index).Reason = resolved.Reason;
                elseif ~editable
                    members(index).Reason = resolved.ReadOnlyReason;
                end
                if any(yamada.model.AxesInspectorProperties.paths(component.Factory) == states(index).Definition.Path)
                    settings = component.getSettings(states(index).Definition.Path);
                    editable = component.IsEditable && isempty(entry);
                    if ~isempty(settings)
                        setting = settings(end);
                        editable = component.IsEditable && setting.IsCertain && setting.ValueKind == "literal" && ...
                            (setting.IsEditable || setting.Method == "functionCall");
                        if editable
                            rawValue = setting.LiteralValue;
                            isKnown = true;
                            value = yamada.ui.InspectorValueFormatter.format( ...
                                yamada.model.PropertyEntry(setting.Path,rawValue));
                        end
                    end
                    if editable, members(index).Reason = ""; end
                end
                path = states(index).Definition.Path;
                if path == "AxesColormap" || (path == "Colormap" && isempty(entry))
                    axesId = component.Id;
                    if path == "AxesColormap", axesId = component.ParentId; end
                    if ~isempty(app.PreviewHandles) && isKey(app.PreviewHandles,axesId)
                        native = app.PreviewHandles(axesId);
                        if isvalid(native), rawValue = native.Colormap; isKnown = true; end
                    end
                end
                if path == "GeographicLimits" && component.Factory == "geoaxes"
                    % Pair source-requested limits with the extent MATLAB draws in Preview.
                    rawValue = struct("Requested",[],"Displayed",[]);
                    latitude = component.getSettings("RequestedLatitudeLimits");
                    longitude = component.getSettings("RequestedLongitudeLimits");
                    if ~isempty(latitude) && ~isempty(longitude)
                        rawValue.Requested = [latitude(end).LiteralValue;longitude(end).LiteralValue];
                    end
                    if ~isempty(app.PreviewHandles) && isKey(app.PreviewHandles,component.Id)
                        native = app.PreviewHandles(component.Id);
                        if isvalid(native) && isa(native,"matlab.graphics.axis.GeographicAxes")
                            [lat,lon] = geolimits(native);
                            rawValue.Displayed = [lat;lon];
                        end
                    end
                    isKnown = true;
                end
                if path == "Units" && resolved.IsKnown
                    % Mark non-pixel Units inside a container that resizes its children.
                    members(index).Warning = yamada.validation.ModelValidator.nonPixelUnitsWarning( ...
                        component, resolved, app.Document);
                end
                if path == "AxisStyle" && any(component.Factory == ["axes","uiaxes"])
                    % Show the last call's keyword and whether later settings override its effects.
                    [rawValue, editable, members(index).Conflict] = app.axisStyleState(component);
                    value = rawValue;
                    isKnown = true;
                    members(index).Reason = "";
                    if ~editable, members(index).Reason = "This axis call has no explicit target and is read-only."; end
                end
                if path == "AxisVis3d" && any(component.Factory == ["axes","uiaxes"])
                    % Show whether a vis3d keyword is in effect and whether its call can change.
                    [rawValue, editable] = app.axisVis3dState(component);
                    value = rawValue;
                    isKnown = true;
                    members(index).Reason = "";
                    if ~editable, members(index).Reason = "This vis3d keyword is not owned by one explicit axis call and is read-only."; end
                end
                if probeFailed && ~isKnown && editable
                    % Editing from a placeholder could write it as the value; the probe is incomplete.
                    editable = false;
                    members(index).Reason = "yamada could not read the current value of this property.";
                end
                members(index).Path = path;
                members(index).Value = value;
                members(index).RawValue = rawValue;
                members(index).IsEditable = editable;
                members(index).IsKnown = isKnown;
                members(index).StoredEditable = component.IsEditable && states(index).Definition.IsEditable && ...
                    ~resolved.IsReleaseUnavailable;
                % A call-implied value can be superseded by a new setting after its call.
                if ~isempty(entry) && ~yamada.source.AxesSettingPlacement.isImplied(entry)
                    members(index).StoredEditable = members(index).StoredEditable && ...
                        entry.IsEditable && entry.ValueKind == "literal";
                    if entry.ValueKind == "literal"
                        members(index).StoredValue = entry.LiteralValue;
                        members(index).HasStoredValue = true;
                    end
                end
                settings = component.getSettings(path);
                if ~isempty(settings), members(index).Sequence = settings(end).Sequence; end
            end
            % MATLAB ignores a manual plot box ratio that manual limits and data ratio overconstrain.
            if any(component.Factory == ["axes","uiaxes"])
                target = find(string({members.Path}) == "PlotBoxAspectRatio", 1);
                if ~isempty(target)
                    members(target).Conflict = yamada.ui.inspector.AspectRatioOverride.message(members);
                end
            end
            for index = 1:numel(rows)
                app.InspectorRows(index).synchronizeMembers( ...
                    members(rows(index).MemberIndices), relatedValues);
            end
        end

        function [style, editable, conflict] = axisStyleState(app, component)
            % axisStyleState Return the last axis style keyword, its editability and any override.
            %   A later setting of a path that the call writes, such as an explicit
            %   DataAspectRatio after axis equal, leaves the keyword partly without effect.
            arguments (Input)
                app (1, 1) yamada
                component (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                style (1, 1) string
                editable (1, 1) logical
                conflict (1, 1) string
            end

            editable = component.IsEditable;
            conflict = "";
            settings = component.getSettings("AxisStyle");
            style = yamada.model.AxesInspectorProperties.axisKeywordState(settings);
            if isempty(settings), return, end
            % The edited call holds the last style keyword, or else the last vis3d keyword.
            keywords = yamada.model.AxesInspectorProperties.axisKeywords(settings);
            styles = find(keywords ~= "vis3d");
            if isempty(styles), call = settings(end); else, call = settings(styles(end)); end
            text = app.Document.CurrentText;
            editable = editable && app.ownsAxisCall(component, call);

            % Name each effect that a later setting replaces.
            effects = component.Settings(arrayfun(@(setting) isequal(setting.SourceSpan, call.SourceSpan) && ...
                setting.Path ~= "AxisStyle", component.Settings));
            lines = strings(1, 0);
            for path = unique(string({effects.Path}), "stable")
                % A value and its Mode override each other, as an explicit value selects manual.
                related = unique([path, path + "Mode", replace(path, regexpPattern("Mode$"), "")]);
                latest = yamada.model.PropertySetting.empty;
                for other = related
                    found = component.getSettings(other);
                    if ~isempty(found) && (isempty(latest) || found(end).Sequence > latest.Sequence)
                        latest = found(end);
                    end
                end
                if isequal(latest.SourceSpan, call.SourceSpan), continue, end
                line = numel(regexp(extractBefore(text, latest.SourceSpan.StartOffset), "\n")) + 1;
                if latest.Path == path
                    lines(end + 1) = sprintf("%s is overridden on line %d.", path, line); %#ok<AGROW>
                else
                    lines(end + 1) = sprintf("%s is overridden by %s on line %d.", path, latest.Path, line); %#ok<AGROW>
                end
            end
            conflict = strjoin(lines, newline);
        end

        function [vis3d, editable] = axisVis3dState(app, component)
            % axisVis3dState Return whether vis3d is in effect and whether the toggle can edit it.
            %   Turning it on edits the last axis call, or writes a new one; turning it
            %   off edits the one call that holds the vis3d keywords in effect.
            arguments (Input)
                app (1, 1) yamada
                component (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                vis3d (1, 1) logical
                editable (1, 1) logical
            end

            settings = component.getSettings("AxisStyle");
            [~, vis3d, active] = yamada.model.AxesInspectorProperties.axisKeywordState(settings);
            editable = component.IsEditable;
            if isempty(settings), return, end
            if ~vis3d
                editable = editable && app.ownsAxisCall(component, settings(end));
                return
            end
            calls = settings(active);
            % An inferred-target vis3d is turned off by a new call after it.
            editable = editable && (any([calls.Syntax] == "implicitCall") || ...
                all(arrayfun(@(setting) isequal(setting.SourceSpan, calls(end).SourceSpan), calls)) && ...
                app.ownsAxisCall(component, calls(end)));
        end

        function owned = ownsAxisCall(app, component, call)
            % ownsAxisCall Report whether the Inspector can edit the keywords of an axis call.
            %   A certain call with an explicit target owns its keywords. A call whose
            %   target is only inferred is superseded by a new explicit call instead.
            arguments (Input)
                app (1, 1) yamada
                component (1, 1) yamada.model.ComponentRecord
                call (1, 1) yamada.model.PropertySetting
            end
            arguments (Output)
                owned (1, 1) logical
            end

            if call.Syntax == "implicitCall"
                owned = true;
                return
            end
            text = app.Document.CurrentText;
            statement = extractBetween(text, call.SourceSpan.StartOffset, call.SourceSpan.EndOffset);
            receiver = "app." + app.Document.getComponent(component.Id).Name;
            owned = call.IsCertain && ~isempty(call.ValueSpan) && ...
                startsWith(statement, regexpPattern("axis\s*\(\s*" + regexptranslate("escape", receiver) + "\s*,"));
        end

        function key = inspectorSurfaceKey(app, component)
            % inspectorSurfaceKey Identify one component's ordered editor surface.
            arguments (Input)
                app (1, 1) yamada
                component (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                key (1, 1) string
            end

            % Include parent context, style, and all definition-owned rows; app.Registry never changes while the app runs.
            if component.isReleaseUnavailable()
                key = strjoin(["source-only", component.Metadata.SourceVariantId, string({component.Properties.Path})], "|");
                return
            end
            parentFactory = "";
            if strlength(component.ParentId) > 0
                parent = app.Document.getComponent(component.ParentId);
                parentFactory = parent.Factory;
            end
            definition = app.Registry.get(component.Factory, component.CreationArguments);
            style = definition.styleFor(component.CreationArguments);
            definitions = app.Registry.getEffectiveProperties(component.Factory, ...
                parentFactory, component.CreationArguments);
            paths = string({definitions.Path});
            sourcePaths = strings(1, numel(component.Properties));
            sourcePathCount = 0;
            for index = 1:numel(component.Properties)
                entry = component.Properties(index);
                if ~any(paths == entry.Path)
                    sourcePathCount = sourcePathCount + 1;
                    sourcePaths(sourcePathCount) = entry.Path;
                elseif ~entry.IsEditable
                    settings = component.getSettings(entry.Path);
                    if ~isempty(settings) && settings(end).IsReleaseUnavailable
                        sourcePathCount = sourcePathCount + 1;
                        sourcePaths(sourcePathCount) = "unavailable:" + entry.Path;
                    end
                end
            end
            sourcePaths = sourcePaths(1:sourcePathCount);
            key = strjoin([component.Factory, parentFactory, style, ...
                paths, sourcePaths], "|");
        end
        function refreshDiagnostics(app, diagnostics)
            % refreshDiagnostics Present structured diagnostics in the bottom table.
            arguments (Input)
                app (1, 1) yamada
                diagnostics yamada.model.Diagnostic
            end

            % Keep errors and warnings visible without modal interruption.
            data = cell(numel(diagnostics), 4);
            for index = 1:numel(diagnostics)
                diagnostic = diagnostics(index);
                data{index, 1} = char(diagnostic.Severity);
                data{index, 2} = char(diagnostic.Code);
                data{index, 3} = char(diagnostic.ComponentId);
                data{index, 4} = char(diagnostic.Message);
            end
            app.DiagnosticsTable.Data = data;
            errorCount = 0;
            warningCount = 0;
            for index = 1:numel(diagnostics)
                errorCount = errorCount + (diagnostics(index).Severity == "error");
                warningCount = warningCount + (diagnostics(index).Severity == "warning");
            end
            if errorCount > 0 || warningCount > 0
                app.DiagnosticsSummaryLabel.Text = compose( ...
                    "Diagnostics: %d error(s), %d warning(s)", ...
                    errorCount, warningCount);
                app.setDiagnosticsDrawer(true);
            else
                app.DiagnosticsSummaryLabel.Text = "Diagnostics: No diagnostics";
                app.setDiagnosticsDrawer(false);
            end
        end

        function [source, diagnostics, reports] = generateSource(app, targetClassName)
            % generateSource Read the committed source with the requested class identity.
            %   diagnostics decides whether the source can be saved; reports
            %   are the findings of the class-name rewrite itself, which the
            %   document does not publish on its own. The document is only read.
            arguments (Input)
                app (1, 1) yamada
                targetClassName (1, 1) string
            end
            arguments (Output)
                source string
                diagnostics yamada.model.Diagnostic
                reports yamada.model.Diagnostic
            end

            % Shown documents start published, and every editor command publishes its source and the
            % findings of every check. A failed edit restores both, so saving needs no new validation.
            source = app.Document.CurrentText;
            reports = yamada.model.Diagnostic.empty;
            diagnostics = app.Document.ValidationDiagnostics;
            if strlength(source) == 0 || yamada.validation.ModelValidator.hasErrors(diagnostics)
                return
            end
            [source, reports] = yamada.source.AppClassIdentityRewriter.rewrite( ...
                source, targetClassName);
            diagnostics = [diagnostics reports];
        end

        function component = selectedComponent(app)
            % selectedComponent Return the selected record or an empty result.
            arguments (Input)
                app (1, 1) yamada
            end
            arguments (Output)
                component
            end

            % Guard the lookup for parse failures that produce no root component.
            component = [];
            if ~isempty(app.Document) && strlength(app.SelectedComponentId) > 0
                component = app.Document.getComponent(app.SelectedComponentId);
            end
        end

        function completed = saveDocument(app, forceSaveAs, protectedPath)
            % saveDocument Generate and write source, returning whether saving completed.
            arguments (Input)
                app (1, 1) yamada
                forceSaveAs (1, 1) logical
                protectedPath (1, 1) string = ""
            end
            arguments (Output)
                completed (1, 1) logical
            end

            completed = false;
            % Missing or unconfirmed targets use the same chooser and validation as Save As.
            needsSaveAs = forceSaveAs || ~app.SavePathConfirmed || ...
                strlength(app.Document.FilePath) == 0 || ...
                ~app.Lifecycle.fileExists(app.Document.FilePath);
            filePath = app.Document.FilePath;
            targetClassName = app.Document.ClassName;
            if needsSaveAs
                [accepted, filePath] = app.Lifecycle.requestSavePath( ...
                    app.Document.ClassName + ".m");
                app.focusEditor();
                if ~accepted
                    app.setStatus("Save canceled.");
                    return
                end
                if strlength(protectedPath) > 0 && ...
                        strcmpi(string(java.io.File(char(filePath)).getCanonicalPath()), ...
                        string(java.io.File(char(protectedPath)).getCanonicalPath()))
                    app.setStatus("Reload canceled; Save As must use a different file to protect external edits.");
                    return
                end
                [~, baseName, extension] = fileparts(filePath);
                targetClassName = string(baseName);
                if ~strcmpi(extension, ".m") || ...
                        ~isvarname(targetClassName) || iskeyword(targetClassName)
                    app.setStatus("Save As requires a .m filename with a valid MATLAB class name.");
                    return
                end
                if app.Lifecycle.fileExists(filePath) && ...
                        ~app.Lifecycle.confirmReplace(filePath)
                    app.setStatus("Save canceled; existing file was not replaced.");
                    return
                end
            end

            % Refuse a document with published errors or a class name the source cannot take.
            try
                [source, diagnostics, reports] = app.generateSource(targetClassName);
            catch exception
                app.setStatus("Save is blocked: " + string(exception.message));
                return
            end
            app.Document.presentOutput(string.empty, reports);
            app.refreshDiagnostics(app.Document.Diagnostics);
            if strlength(source) == 0 || yamada.validation.ModelValidator.hasErrors(diagnostics)
                app.setStatus("Save is blocked by errors.");
                return
            end

            % Reparse exact output before I/O, keeping saved and editable source epochs separate.
            try
                % Saving validates the exact output by reparsing it, which is not a load.
                shown = app.ParseProgress.show("Saving", "Validating source..."); %#ok<NASGU>
                checkpoint = yamada.model.SavedSourceCheckpoint(app.Document, source, filePath);
                clear shown
                source = checkpoint.SourceText;
            catch exception
                app.setStatus("Save is blocked: " + string(exception.message));
                return
            end

            % Leave the document unchanged if its target cannot be written.
            try
                app.Lifecycle.writeSource(filePath, source, app.Document.LineEnding);
            catch exception
                app.setStatus("Save failed: " + string(exception.message));
                return
            end

            % Commit confirmed metadata only after the complete write succeeds.
            try
                app.Document.confirmSavedSource(checkpoint);
            catch exception
                app.setStatus("File written, but the document changed while saving: " + string(exception.message));
                return
            end
            % Saving ends the BOM notice, so the list is shown again.
            app.Document.presentOutput(string.empty, reports);
            app.refreshDiagnostics(app.Document.Diagnostics);
            app.SavedSourceText = source;
            app.DismissedExternalSourceText = string.empty;
            app.SavePathConfirmed = true;
            app.updateSaveState();
            app.updateReloadState();
            app.refreshTitle();
            app.setStatus("Saved " + filePath);
            completed = true;
        end

        function icon = refreshToolIcon(~)
            % refreshToolIcon Build a small circular-arrow image with a transparent background.
            arguments (Input)
                ~
            end
            arguments (Output)
                icon double
            end
            [x, y] = meshgrid(1:16);
            radius = hypot(x - 8.5, y - 8.5);
            ring = radius >= 4.5 & radius <= 6.5 & ~(x >= 10 & y <= 7);
            arrow = y >= 3 & y <= 8 & x >= 11 & x <= 16 - (8 - y);
            mask = ring | arrow;
            icon = NaN(16, 16, 3);
            color = [0.2 0.45 0.65];
            for channel = 1:3
                layer = icon(:, :, channel);
                layer(mask) = color(channel);
                icon(:, :, channel) = layer;
            end
        end

        function checkExternalSource(app)
            % checkExternalSource Offer reload when activation reveals different saved source.
            arguments (Input)
                app (1, 1) yamada
            end
            % Activation during another operation leaves the check to the next activation.
            if app.IsCheckingExternalSource || app.IsReloading || isempty(app.Document) || ...
                    strlength(app.Document.FilePath) == 0 || strlength(app.ActiveOperation) > 0
                return
            end
            release = app.beginOperation("Reload"); %#ok<NASGU>
            app.IsCheckingExternalSource = true;
            cleanup = onCleanup(@() app.finishExternalSourceCheck());

            % Compare the last loaded or saved text without running source or changing edits.
            document = app.Document;
            try
                source = app.reloadText(app.Lifecycle.readSourceBytes(document.FilePath));
            catch
                return
            end
            if source == app.SavedSourceText, return, end
            if ~isempty(app.DismissedExternalSourceText) && source == app.DismissedExternalSourceText
                return
            end
            accepted = app.Lifecycle.confirmExternalSourceChange();
            if ~isvalid(app) || app.Document ~= document, return, end

            % Remember only explicit dismissal of the snapshot shown by this prompt.
            if accepted
                app.reloadSource();
            else
                app.DismissedExternalSourceText = source;
            end
        end

        function finishExternalSourceCheck(app)
            % finishExternalSourceCheck Release activation protection after dialogs or errors.
            arguments (Input)
                app (1, 1) yamada
            end
            if isvalid(app)
                app.IsCheckingExternalSource = false;
            end
        end

        function reloadSourceRequested(app)
            % reloadSourceRequested Reload the saved file unless another operation is running.
            arguments (Input)
                app (1, 1) yamada
            end
            release = app.beginOperation("Reload");
            if isempty(release), return, end
            app.reloadSource();
        end

        function reloadSource(app)
            % reloadSource Resolve local changes and atomically install freshly parsed disk source.
            arguments (Input)
                app (1, 1) yamada
            end
            if app.IsReloading || isempty(app.Document) || strlength(app.Document.FilePath) == 0
                return
            end
            app.IsReloading = true;
            cleanup = onCleanup(@() app.finishReload());
            app.refreshEditCommands();
            targetPath = app.Document.FilePath;
            selected = app.selectedComponent();
            selectedName = "";
            if ~isempty(selected), selectedName = selected.Name; end

            % Resolve conflicting edits, then parse the bytes this reload read; later changes are left to activation.
            try
                bytes = app.Lifecycle.readSourceBytes(targetPath);
                source = app.reloadText(bytes);
                if app.Document.IsDirty
                    if source ~= app.SavedSourceText
                        choice = app.Lifecycle.confirmReloadConflict();
                    else
                        choice = app.Lifecycle.confirmUnsavedChanges();
                    end
                    app.focusEditor();
                    if choice == "Save"
                        if ~isequal(bytes, app.Lifecycle.readSourceBytes(targetPath))
                            app.setStatus("Reload canceled; the saved file changed during confirmation. Retry to review the conflict.");
                            return
                        end
                        if ~app.saveDocument(false), return, end
                        % The save replaced the file, so the bytes read before it are out of date.
                        bytes = app.Lifecycle.readSourceBytes(targetPath);
                    elseif choice == "Save As"
                        if ~app.saveDocument(true, targetPath), return, end
                    elseif choice ~= "Discard"
                        app.setStatus("Reload canceled.");
                        return
                    end
                end

                shown = app.ParseProgress.show("Loading", "Loading source...");
                [document, diagnostics] = yamada.source.AppSourceParser.parseBytes(bytes, targetPath);
                clear shown
                if yamada.validation.ModelValidator.hasErrors(diagnostics)
                    app.setStatus("Reload failed; the current document stays open.");
                    app.reportLoadFailure("Reload", targetPath, diagnostics);
                    return
                end
            catch exception
                app.setStatus("Reload failed; the current document stays open: " + string(exception.message));
                return
            end

            % Install new history and source spans, retaining selection only by unique name.
            app.showDocument(document, "Reloaded " + targetPath);
            matches = document.Components([document.Components.Name] == selectedName);
            if isscalar(matches)
                app.SelectedComponentId = matches.Id;
                app.completeEdit(@() app.refreshShell(), "", false);
            end
        end

        function source = reloadText(~, bytes)
            % reloadText Decode bytes for snapshot comparisons while leaving validation to the parser.
            arguments (Input)
                ~
                bytes uint8
            end
            arguments (Output)
                source (1, 1) string
            end
            if numel(bytes) >= 3 && isequal(bytes(1:3), uint8([239 187 191]))
                bytes = bytes(4:end);
            end
            source = string(native2unicode(bytes, "UTF-8"));
        end

        function finishReload(app)
            % finishReload Release the reentrancy guard and restore command availability.
            arguments (Input)
                app (1, 1) yamada
            end
            if isvalid(app)
                app.IsReloading = false;
                app.refreshEditCommands();
            end
        end

        function [result, saved] = allowDocumentTransition(app)
            % allowDocumentTransition Guard New, Open, and Close against unsaved work.
            %   saved reports that the user's answer wrote the current document to a file.
            arguments (Input)
                app (1, 1) yamada
            end
            arguments (Output)
                result (1, 1) logical
                saved (1, 1) logical
            end

            result = true;
            saved = false;
            if isempty(app.Document) || ~app.Document.IsDirty
                return
            end
            switch app.Lifecycle.confirmUnsavedChanges()
                case "Save"
                    result = app.saveDocument(false);
                    saved = result;
                case "Discard"
                    result = true;
                otherwise
                    result = false;
            end
        end

        function closeRequest(app)
            % closeRequest Close the editor only after the shared transition guard allows it.
            arguments (Input)
                app (1, 1) yamada
            end

            if app.IsClosingProgrammatically
                if ~isempty(app.UIFigure) && isvalid(app.UIFigure)
                    delete(app.UIFigure);
                end
                return
            end
            % Close after a running operation instead of deleting state it still uses.
            if strlength(app.ActiveOperation) > 0
                if app.ActiveOperation ~= "Close"
                    app.CloseAfterOperation = true;
                    app.setStatus("The editor will close when " + app.ActiveOperation + " finishes.");
                end
                return
            end
            release = app.beginOperation("Close"); %#ok<NASGU>
            if app.allowDocumentTransition()
                app.IsClosingProgrammatically = true;
                delete(app);
            end
        end

        function refreshTitle(app)
            % refreshTitle Show document identity and the conservative dirty marker.
            arguments (Input)
                app (1, 1) yamada
            end

            if isempty(app.Document) || isempty(app.UIFigure) || ~isvalid(app.UIFigure)
                return
            end
            name = app.Document.ClassName;
            if strlength(app.Document.FilePath) > 0
                [~, base, extension] = fileparts(app.Document.FilePath);
                name = string(base) + string(extension);
            end
            marker = "";
            if app.Document.IsDirty
                marker = "*";
            end
            app.UIFigure.Name = name + marker + " - Yet Another MATLAB App Designer Alternative";
        end

        function release = beginOperation(app, name, showProgress)
            % beginOperation Claim the editor for one user operation, or refuse it while another runs.
            %   Edits and document file operations each hold the claim from their
            %   first check through their last view update. Input that MATLAB
            %   dispatches meanwhile, such as a click queued until a refresh or a
            %   command chosen while a file dialog is open, is refused with a
            %   status message instead of acting on a partly updated editor. An
            %   edit passes showProgress to show a progress dialog until the claim
            %   ends; file operations show their own dialogs. The progress shows
            %   over the window whose callback started the edit, as gcbf reports
            %   it: a modal dialog's edit blocks that dialog, because the editor
            %   behind it is already unreachable. An edit started outside a window
            %   callback, such as a direct call, shows it over the editor. The
            %   returned onCleanup releases the claim; it is empty on refusal.
            arguments (Input)
                app (1, 1) yamada
                name (1, 1) string
                showProgress (1, 1) logical = false
            end
            arguments (Output)
                release onCleanup {mustBeScalarOrEmpty}
            end

            release = onCleanup.empty;
            if strlength(app.ActiveOperation) > 0
                app.setStatus(name + " is unavailable while " + app.ActiveOperation + " is in progress.");
                return
            end
            app.ActiveOperation = name;
            % Register the release before any step that can raise or dispatch input.
            release = onCleanup(@() app.endOperation());
            if showProgress && ~isempty(app.ParseProgress)
                % Show the progress over the window the input came from; only yamada's windows start edits.
                source = gcbf;
                app.ProgressParent = matlab.ui.Figure.empty;
                if ~isempty(source) && source ~= app.UIFigure, app.ProgressParent = source; end
                app.OperationProgress = app.ParseProgress.show("Editing", ...
                    operationProgressMessage(name), app.ProgressParent);
            end
        end

        function endOperation(app)
            % endOperation Release the operation claim and repeat a Close requested meanwhile.
            arguments (Input)
                app (1, 1) yamada
            end

            if ~isvalid(app), return, end
            % Close the progress dialog before another operation can start.
            shown = ~isempty(app.OperationProgress);
            parent = app.ProgressParent;
            app.OperationProgress = onCleanup.empty;
            app.ProgressParent = matlab.ui.Figure.empty;
            app.ActiveOperation = "";
            if shown, app.restoreFocusAfterProgress(parent); end
            if ~app.CloseAfterOperation, return, end
            % Close from a new callback so no caller still running uses a deleted editor.
            app.CloseAfterOperation = false;
            closer = timer("StartDelay", 0, "TimerFcn", @(~, ~) app.closeAfterOperation(), ...
                "StopFcn", @(source, ~) delete(source));
            start(closer);
        end

        function restoreFocusAfterProgress(app, parent)
            % restoreFocusAfterProgress Return keyboard focus after the progress dialog closes.
            %   Closing a progress dialog leaves no component focused, so menu
            %   accelerators and key handlers would stop working. A modal dialog
            %   that showed the progress takes focus back while it stays open. In
            %   the editor, focus goes to the control the operation asked for.
            %   Otherwise it goes to the surface that owned the keyboard: the
            %   Preview overlay, whose keys reach MATLAB only through the overlay,
            %   or the hierarchy tree. Without an owner, the editor figure takes
            %   focus.
            arguments (Input)
                app (1, 1) yamada
                parent matlab.ui.Figure {mustBeScalarOrEmpty}
            end

            target = app.PendingFocus;
            app.PendingFocus = [];
            if ~isempty(parent)
                % The modal dialog still blocks the editor, so only the dialog can take focus.
                try
                    drawnow nocallbacks
                    if isvalid(parent), focus(parent); end
                catch
                    % A closed dialog leaves focus to the window MATLAB activates.
                end
                return
            end
            if isempty(target) || ~isvalid(target)
                if ~app.KeyboardFocusMoved && app.PreviewOwnsKeyboard
                    target = app.InteractionOverlay;
                elseif app.hierarchyOwnsKeyboard()
                    target = app.HierarchyTree;
                else
                    target = app.UIFigure;
                end
            end
            try
                % Let the client finish closing the dialog so it cannot take focus back.
                drawnow nocallbacks
                app.focusEditorControl(target);
            catch
                % A control that cannot take focus leaves the figure focused instead.
            end
        end

        function closeAfterOperation(app)
            % closeAfterOperation Repeat a Close request that waited for an operation.
            arguments (Input)
                app (1, 1) yamada
            end

            if isvalid(app) && ~app.IsClosingProgrammatically, app.closeRequest(); end
        end

        function completeEdit(app, refresh, status, applied)
            % completeEdit Update views after an edit or a document swap without reporting a view failure as its failure.
            %   When applied is true, the model has already committed the edit and
            %   its history. If the update fails, the status says so and every
            %   view is rebuilt once; the edit is not repeated. A gesture whose
            %   edit was rejected or changed nothing, and a document swap, pass
            %   applied as false, so a failure is not reported as an applied edit.
            arguments (Input)
                app (1, 1) yamada
                refresh (1, 1) function_handle
                status (1, 1) string = ""
                applied (1, 1) logical = true
            end

            % An applied edit ends the reports of the previous operation, such as a blocked save;
            % they described a document state that no longer exists. A gesture that changed nothing keeps them.
            if applied, app.Document.endReportsAfterEdit(); end
            try
                refresh();
            catch exception
                app.recoverViews(exception, applied);
                return
            end
            if strlength(status) > 0, app.setStatus(status); end
        end

        function recoverViews(app, exception, applied)
            % recoverViews Rebuild every view once after a view update following an edit or a document swap failed.
            arguments (Input)
                app (1, 1) yamada
                exception (1, 1) MException
                applied (1, 1) logical = true
            end

            message = "The editor view could not be updated: " + string(exception.message);
            if applied
                message = "The edit was applied, but the editor view could not be updated: " + ...
                    string(exception.message);
            end
            try
                app.refreshShell();
            catch
                % Keep Undo and the other commands usable even when the rebuild fails.
                try
                    app.refreshDiagnostics(app.Document.Diagnostics);
                    app.refreshEditCommands();
                catch
                end
            end
            app.setStatus(message);
        end

        function setStatus(app, message)
            % setStatus Update the concise editor status text.
            arguments (Input)
                app (1, 1) yamada
                message string
            end

            % Keep status text separate from persistent document diagnostics.
            app.StatusLabel.Text = message;
        end

        function reportLoadFailure(app, action, filePath, diagnostics)
            % reportLoadFailure Show the errors that kept a source file from being loaded.
            %   At most five errors are listed, followed by the number of the rest.
            arguments (Input)
                app (1, 1) yamada
                action (1, 1) string
                filePath (1, 1) string
                diagnostics yamada.model.Diagnostic
            end

            % List the error messages; the status line keeps its short summary.
            errors = diagnostics([diagnostics.Severity] == "error");
            shown = min(numel(errors), 5);
            lines = [filePath + " could not be loaded:", "- " + [errors(1:shown).Message]];
            if numel(errors) > shown
                lines(end + 1) = "...and " + (numel(errors) - shown) + " more.";
            end
            app.Lifecycle.reportLoadFailure(action + " Failed", strjoin(lines, newline));
        end

        function focusEditorControl(app, control)
            % focusEditorControl Focus a native control when the editor is visible.
            arguments (Input)
                app (1, 1) yamada
                control (1, 1)
            end

            % A progress dialog keeps focus until it closes; focus the control afterward.
            if ~isempty(app.OperationProgress) && isempty(app.ProgressParent)
                app.PendingFocus = control;
                return
            end
            % MATLAB cannot focus controls in a hidden editor.
            if app.UIFigure.Visible == "on"
                focus(control);
            end
        end

        function focusEditor(app)
            % focusEditor Bring the editor figure to the foreground after a dialog.
            arguments (Input)
                app (1, 1) yamada
            end

            % Restore the app window after native dialogs return focus to MATLAB.
            if app.EditorVisibility == "on" && ~isempty(app.UIFigure) && isvalid(app.UIFigure)
                app.UIFigure.Visible = "on";
                drawnow;
                figure(app.UIFigure);
                drawnow;
            end
        end

        function updateSaveState(app)
            % updateSaveState Enable Save for valid documents, including new unsaved documents.
            %   Only the published validation findings decide. Reports of an
            %   earlier save or of the preview describe that operation, so
            %   they never keep a valid document from being saved again.
            arguments (Input)
                app (1, 1) yamada
            end

            if ~isempty(app.Document) && ...
                    ~yamada.validation.ModelValidator.hasErrors(app.Document.ValidationDiagnostics)
                app.SaveMenuItem.Enable = "on";
            else
                app.SaveMenuItem.Enable = "off";
            end
        end

        function updateReloadState(app)
            % updateReloadState Enable both reload commands when the document has a file and no reload runs.
            %   Unlike saving, reloading does not depend on the validation findings.
            arguments (Input)
                app (1, 1) yamada
            end

            enabled = "off";
            if ~isempty(app.Document) && strlength(app.Document.FilePath) > 0 && ~app.IsReloading
                enabled = "on";
            end
            app.RefreshTool.Enable = enabled;
            app.ReloadMenuItem.Enable = enabled;
        end

        function toggleDiagnostics(app)
            % toggleDiagnostics Toggle the diagnostics drawer near its summary.
            arguments (Input)
                app (1, 1) yamada
            end

            % Preserve the current diagnostics while changing only the drawer state.
            app.setDiagnosticsDrawer(~app.DiagnosticsExpanded);
        end

        function setDiagnosticsDrawer(app, isExpanded)
            % setDiagnosticsDrawer Show or collapse the diagnostics table drawer.
            arguments (Input)
                app (1, 1) yamada
                isExpanded (1, 1) logical
            end

            % Resize the bottom grid row so collapsed diagnostics do not consume space.
            app.DiagnosticsExpanded = isExpanded;
            if isExpanded
                app.MainGrid.RowHeight = {38, "1x", 150};
                app.DiagnosticsTable.Visible = "on";
                app.DiagnosticsToggleButton.Text = "Hide";
            else
                app.MainGrid.RowHeight = {38, "1x", 42};
            app.DiagnosticsTable.Visible = "off";
            app.DiagnosticsToggleButton.Text = "Show";
            end
        end
    end
end

function message = operationProgressMessage(name)
% operationProgressMessage Describe a running edit in the progress dialog.
%   Refusal messages name the operation as a command; the progress dialog
%   says what the editor is doing.
arguments (Input)
    name (1, 1) string
end
arguments (Output)
    message (1, 1) string
end

names = ["Add", "Delete", "Copy", "Cut", "Paste", "Undo", "Redo", "Rename", ...
    "Callback edit", "Move", "Resize", "Grid edit", "Property edit"];
messages = ["Adding component...", "Deleting component...", "Copying...", "Cutting...", ...
    "Pasting...", "Undoing...", "Redoing...", "Renaming component...", "Updating callback...", ...
    "Moving component...", "Resizing component...", "Updating grid layout...", "Updating properties..."];
message = name + " in progress...";
match = find(names == name, 1);
if ~isempty(match), message = messages(match); end
end

function [candidates, valid] = itemSelectionCandidates(items, itemsData)
% itemSelectionCandidates Select the documented ItemData mapping when valid.
candidates = itemSelectionCells(items);
valid = ~isempty(candidates);
if ~isempty(itemsData)
    data = itemSelectionCells(itemsData);
    valid = valid && numel(data) == numel(candidates);
    if valid
        candidates = data;
    end
end
end

function cells = itemSelectionCells(value)
% itemSelectionCells Split a documented item or item-data vector into cells.
if iscell(value)
    cells = reshape(value, 1, []);
elseif ischar(value) && isrow(value)
    cells = {value};
elseif isstring(value) || isvector(value)
    cells = num2cell(reshape(value, 1, []));
else
    cells = cell(1, 0);
end
end

function indices = itemSelectionIndices(selected, candidates)
% itemSelectionIndices Locate each selected literal without type coercion.
indices = zeros(1, numel(selected));
for index = 1:numel(selected)
    candidate = find(cellfun(@(value) isequaln(value, selected{index}), candidates), 1);
    if isempty(candidate)
        indices = zeros(1, 0);
        return
    end
    indices(index) = candidate;
end
end

function value = itemSelectionOutput(values)
% itemSelectionOutput Recreate a natural MATLAB representation for selected values.
if isempty(values)
    value = [];
elseif isscalar(values)
    value = values{1};
elseif all(cellfun(@(item) isnumeric(item) && isscalar(item), values)) || ...
        all(cellfun(@(item) islogical(item) && isscalar(item), values))
    value = cell2mat(values);
elseif all(cellfun(@(item) ischar(item) && isrow(item), values))
    value = reshape(values, 1, []);
elseif all(cellfun(@(item) isstring(item) && isscalar(item), values))
    value = [values{:}];
else
    value = values;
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
