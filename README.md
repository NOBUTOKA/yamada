# yamada - Yet Another MATLAB App Designer Alternative

[![GitHub release](https://img.shields.io/github/v/release/NOBUTOKA/yamada)](https://github.com/NOBUTOKA/yamada/releases/latest) [![View yamada on File Exchange](https://www.mathworks.com/matlabcentral/images/matlab-file-exchange.svg)](https://www.mathworks.com/matlabcentral/fileexchange/185225-yamada) [![License: GPL-3.0-or-later](https://img.shields.io/badge/license-GPL--3.0--or--later-blue)](LICENSE)

`yamada` is a visual editor for GUI classes that inherit from `handle` and own a `uifigure`. You can create or open ordinary MATLAB `.m` class files and edit their UI components graphically.

## Why yamada?

yamada keeps your whole app in an ordinary MATLAB class file, so it fits the tools you already use for the rest of your code:

- **Edit anywhere.** Edit the same file in the MATLAB Editor, another text editor, or with an AI agent, then reload it in yamada.
- **Readable history.** Changes to the layout appear as ordinary text diffs, so the app can live in Git or any other version control system alongside your other code.
- **Predictable source.** Values keep the type you entered: item data typed as `1`, `2`, `3` is saved as `[1 2 3]`, while `"1"` is saved as text. You can also review the code changes with **Edit > Diff Preview** before saving.

yamada does not replace App Designer's `.mlapp` workflow and cannot open `.mlapp` files. It is for people who want to build GUIs visually while keeping the source as plain MATLAB code.

## Example

This video shows yamada editing [SignalExplorer](https://github.com/NOBUTOKA/yamada/blob/main/examples/SignalExplorer.m), a demo in the GitHub repository. For an example included in the installed Toolbox, see [WelcomeApp](doc/GETTING_STARTED.md#edit-the-included-example).

https://github.com/user-attachments/assets/ef965c59-a430-4c2f-9f11-2f8f3395d9e0

## Important

`yamada` is under active development. Review the generated diff before saving, and keep the target file under version control or make a backup.

## Features

- Create a new MATLAB GUI app or open a supported `.m` class for editing.
- Add components, edit properties, and arrange components on the canvas or in a Grid Layout.
- Rename, copy, cut, paste, and move supported components and their children. Undo or redo edits.
- Connect callbacks to new or existing methods and disconnect them while retaining the method bodies.
- Preview supported UI components without running the input app or its callbacks.
- Review diagnostics and source changes before saving an ordinary MATLAB `.m` file.

## Supported Environment

- MATLAB R2023a through R2026b, with no additional toolboxes
- 64-bit Windows with a graphical session
- JVM enabled. R2026b installs no Java runtime, so install the MATLAB Support for OpenJDK add-on or another OpenJDK distribution first.
- MATLAB .NET support

On an older supported release, you can still open an app that uses newer components or settings. Those parts are shown as labeled placeholders and kept unchanged when you save. Running the saved app still requires a MATLAB release that supports them.

## Getting Started

To install, download the `.mltbx` file from the [latest GitHub Release](https://github.com/NOBUTOKA/yamada/releases/latest) or from [File Exchange](https://www.mathworks.com/matlabcentral/fileexchange/185225-yamada), open it in MATLAB, and follow the installation dialog. Then enter:

```matlab
yamada
```

You can also launch the installed app from MATLAB's **Apps** tab. See [Getting Started](doc/GETTING_STARTED.md) for a walkthrough, the included example, and update/removal instructions.

To run a development checkout, clone the repository or extract **Code > Download ZIP**, add only its root to the MATLAB path, and enter `yamada`. See the [contributing guide](https://github.com/NOBUTOKA/yamada/blob/main/CONTRIBUTING.md) for development setup.

## Basic Usage

### Create a new application

1. Select **File > New** and enter a MATLAB class name, such as `MyApp`.
2. Add components from the palette on the left.
3. Select a component on the canvas or in **Hierarchy**, then change its settings in the Property Inspector on the right. Drag components to move them, or drag their resize handles to change their size.
4. Review any problems shown in the diagnostics area. yamada checks the application after every edit.
5. Select **Edit > Diff Preview** to see the code changes before saving.
6. Select **File > Save** and choose where to save the `.m` file. Use **File > Save As** to save another copy.

An asterisk in the window title means you have unsaved changes. **Undo** and **Redo** let you step backward and forward through your edits.

### Edit an existing application

1. Select **File > Open** and choose a supported MATLAB application `.m` file. See [Scope and Limitations](#scope-and-limitations) for the supported application format.
2. Inspect its components on the canvas and in **Hierarchy**. Check any messages shown in the diagnostics area.
3. Edit the components and settings you need. Some settings may be read-only or unavailable for an existing application.
4. Check the diagnostics area and **Edit > Diff Preview**, then save. Choose **Save As** if you want to keep the original file.

The canvas shows a preview without running your application or its callbacks. It may not show everything that appears when you run the app in MATLAB.

### Arrange components in a Grid Layout

A Grid Layout arranges components in rows and columns. Select the grid or a component inside it to show its row and column controls.

- Click a row or column settings button beside the grid. Choose **Fit** to size it to its contents, a fixed pixel size, or a flexible weight such as `1x` to share the available space. The same controls let you insert or delete rows and columns.
- Drag a component to another cell. Drag its resize handles to make it cover more or fewer rows or columns.
- Use the Property Inspector to enter exact row and column positions, or to adjust spacing and padding.
- For a grid inside another grid, drag its frame or empty background to move the whole inner grid. Its row and column controls still edit the inner grid.

Some grid changes are unavailable when yamada cannot safely update the existing code. Review the explanation shown for the unavailable or rejected action. Moving components can leave them overlapping, so check the result on the canvas.

### Rename a component

Select a component in **Hierarchy** and press **F2**, or choose **Edit > Rename Component**. Type its new MATLAB name and press **Enter**; press **Escape** to cancel. If the name cannot be used, an explanation appears so you can correct it.

This changes the component's name in the MATLAB code, such as `app.Button`, and updates supported references in the same file. To change the text a user sees on a button or window, edit its **Text** or **Title** setting instead. References in other files are not updated.

### Copy, cut, and paste components

Select a component in **Hierarchy** or on the canvas, then use **Edit > Copy / Cut / Paste**, or **Ctrl+C / Ctrl+X / Ctrl+V**. You can also right-click a component in **Preview**. On R2023b and later, the same menu is available by right-clicking a component in **Hierarchy**.

- Copying or cutting a container includes the components inside it. **Cut** removes them immediately; **Undo** restores them.
- Select a component or container before pasting. When you choose **Paste**, yamada looks for the nearest compatible container and checks whether it has room. If the paste cannot proceed, the status line explains why.
- Pasted components receive names that do not conflict with existing components. You can paste the same copy more than once.
- **Copy** and **Cut** carry the component’s callback connections. Pasted components reuse the destination app’s existing methods. If a method is missing, yamada keeps the connection and shows a warning.
- **Delete** removes the component and its connections while keeping the methods. Components with a read-only Inspector can also be copied, cut, or deleted.
- **Delete** and **Cut** do not update code that you wrote elsewhere in the app, such as a callback that uses `app.Button`. Update or remove such references in MATLAB.

To paste a component into another app, copy or cut it, then open or create the destination app in the same yamada window. Select a container and choose **Edit > Paste**. Reloading a file also keeps the component clipboard intact.

Shortcuts inside text fields keep their normal text-editing behavior.

### Move components into another container

Drag a component on the canvas into a panel, tab, or other suitable container. Moving a container also moves the components inside it. A dashed guide shows the destination; red means the proposed move is unavailable. Release the mouse to finish, or press **Escape** to cancel.

In a Grid Layout, the component snaps to cells and can overlap existing components. yamada also reorders the creation code so that the new container is created first. One **Undo** reverses the whole move.

### Choose or disconnect callbacks

Callbacks let you run MATLAB code when a user interacts with your app, such as clicking a button.

1. Right-click the component in **Preview** and select **Manage Callbacks...**. On R2023b and later, you can also open this menu from **Hierarchy**.
2. Use the dropdown beside a callback to select an existing method, or choose `<New...>` and enter a name to create one.
3. Choose `<Disconnect>` to stop that callback from calling its method. **The method and its code stay in the file**, so you can reconnect it later. This dialog does not delete methods.

Changes take effect immediately, and **Close** does not cancel them; use **Undo** instead. When a dropdown is disabled, hover over it to see why. Edit callback code or delete unused methods in MATLAB.

### Edit code in MATLAB and reload it

1. Save your changes in yamada first.
2. Edit and save the app's `.m` file in MATLAB.
3. Return to yamada and use the toolbar **Refresh** button, **Edit > Reload Source**, or **F5**.

Reload reads the saved file, so unsaved changes in MATLAB's editor are not included. A successful reload clears yamada's Undo/Redo history.

If the file changed in MATLAB and you also have unsaved edits in yamada, choose **Save As** to keep both versions. yamada saves your edits in a different file, then reloads the original file with your MATLAB changes. See [Reload externally edited code](SPECIFICATION.md#reload-externally-edited-code) for all the choices.

## Scope and Limitations

Supported apps are ordinary `.m` classes that directly inherit from `handle` and own one `uifigure`, with all UI components inside that figure. `.mlapp` files and AppBase apps are not supported.

- yamada reads component creation and settings from the source without running it. Values computed by expressions or at run time may be read-only or missing from the preview.
- When a change cannot be applied safely, yamada explains why instead of applying it.
- Existing menus and context menus are kept in the source, but yamada does not show or edit them yet.
- R2026b lets radio and toggle buttons sit outside a `uibuttongroup` and adds `uiselectiongroup`. yamada does not support either yet: such a button is reported as having an invalid parent, and `uiselectiongroup` is kept in the source without a preview.

See the [product specification](SPECIFICATION.md) for the full list of supported syntax, operations, and limits.

## Documentation

- [Getting Started](doc/GETTING_STARTED.md) - Installation, first steps, example, updates, and removal
- [Changelog](CHANGELOG.md) - Changes by version
- [Product specification](SPECIFICATION.md) - Current scope, input and output contract, and safety limitations
- [Roadmap](https://github.com/NOBUTOKA/yamada/blob/main/ROADMAP.md) - Independent tasks planned beyond the current supported behavior
- [Contributing guide](https://github.com/NOBUTOKA/yamada/blob/main/CONTRIBUTING.md) - Issues, development setup, tests, and pull requests

## Feedback and Contributions

Bug reports, feature proposals, documentation improvements, and code contributions are welcome. Use [GitHub Issues](https://github.com/NOBUTOKA/yamada/issues) for reports and [GitHub Discussions](https://github.com/NOBUTOKA/yamada/discussions) for questions. For anything you cannot post publicly, email nobutoka@gmail.com. Read [CONTRIBUTING.md](https://github.com/NOBUTOKA/yamada/blob/main/CONTRIBUTING.md) before opening an issue or pull request. Please discuss large features and design changes in an issue before starting implementation.

## License

This project is licensed under the GNU General Public License version 3 or later (`GPL-3.0-or-later`). See [LICENSE](LICENSE) for details.

### Additional permission for generated application source

Under section 7 of the GNU General Public License version 3, the yamada copyright holders grant you permission, to the extent they have authority to do so, to use, modify, and distribute the template text and code fragments that yamada inserts into newly created or existing application source under terms of your choice. This includes the application skeleton that yamada inserts when creating a new app, the code that creates and configures components, and the callback methods that yamada generates.

This permission applies only to the copies of that template text and those code fragments that yamada inserts into application source. Except for those inserted copies, this permission does not apply to yamada itself or its source code, in whole or in part, including the files that contain the templates, even if edited using yamada. Any license terms that independently apply to your application or to third-party code in it continue to apply.

If you distribute a modified version of yamada, you may retain or remove this additional permission in your version.

## Trademarks

MATLAB is a registered trademark of The MathWorks, Inc. yamada is an independent project and is not affiliated with or endorsed by The MathWorks, Inc.
