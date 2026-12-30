# Getting Started with yamada

For users new to yamada, this guide covers installation, a first edit, updates, and removal.

`yamada` edits MATLAB GUI applications stored as ordinary `.m` class files. Its canvas previews supported UI components without running your app or its callbacks.

## Install and launch

Check the [Supported Environment](../README.md#supported-environment) first. On R2026b, also install the MATLAB Support for OpenJDK add-on or another OpenJDK distribution, because R2026b installs no Java runtime.

To install, download the `.mltbx` file from the [latest GitHub Release](https://github.com/NOBUTOKA/yamada/releases/latest). Open the downloaded file in MATLAB and follow the installation dialog.

In the Command Window, enter:

```matlab
yamada
```

You can also select **yamada** in MATLAB's **Apps** tab. You do not need to add the source repository or its subfolders to the path after installing the Toolbox.

## Create your first app

1. Choose **File > New** and name your class `MyFirstApp`.
2. Add a **Label** and a **Button** from the palette.
3. Select the label and change its **Text** in the Property Inspector.
4. Move and resize the components on the canvas.
5. Review any messages in the diagnostics area, then choose **Edit > Diff Preview** to inspect the code.
6. Choose **File > Save** and save `MyFirstApp.m` in a writable folder of your own.
7. In MATLAB, change to that folder and enter `MyFirstApp` to run it. Close the app's window when finished.

![The yamada editor with a new document](images/new-document.png)

## Edit the included example

The installed Toolbox includes the [WelcomeApp example](../examples/WelcomeApp.m). In MATLAB, locate it with:

```matlab
fullfile(fileparts(which("yamada")), "examples", "WelcomeApp.m")
```

1. Open that file using **File > Open** in yamada.
2. Select **GreetingLabel** in **Hierarchy** and change its **Text** or **FontSize**.
3. Select **GreetButton** and change its **Text** or position.
4. Review the diagnostics area and **Edit > Diff Preview**, then use **Save As** to save your own copy as `MyWelcomeApp.m` outside the installation folder.
5. Change to your saved folder in MATLAB and enter `MyWelcomeApp` to run it. The button's callback runs in the finished application; clicking the preview does not execute it.

![The WelcomeApp example opened in yamada](images/welcome-example.png)

## Tips

- Use **Undo** and **Redo** to step through edits.
- An asterisk in the window title means the document has unsaved changes.
- When you switch documents or close yamada, a prompt asks whether to Save, Discard, or Cancel.

## Update or remove

Before updating, save your work and close yamada. Open the newer `.mltbx` in MATLAB and follow the update dialog. Keep your own applications outside the installed Toolbox folder.

To remove yamada, find its installed entry and choose **Uninstall**. In R2023a through R2024b, open **Home > Add-Ons > Manage Add-Ons**. In R2025a through R2026b, open the **Add-Ons** panel from the desktop sidebar. MATLAB removes the Toolbox path and Apps entry when it uninstalls the Toolbox. Your separately saved applications remain your own files.

## Scope and help

yamada edits apps that directly inherit from `handle` and own one `uifigure`. `.mlapp` files and AppBase apps are not supported. See the [README](../README.md#scope-and-limitations) and the [specification](../SPECIFICATION.md) for details.

You can open an app that uses features from a newer MATLAB release. Features your release lacks are kept in the source and shown read-only, and the diagnostics list them. Run the saved app on a release that has those features.

- Keep your apps under version control or make backups. Saving does not protect against power loss or storage failure.
- Report bugs in [GitHub Issues](https://github.com/NOBUTOKA/yamada/issues) with your MATLAB version, Windows version, and steps to reproduce.
- Ask questions in [GitHub Discussions](https://github.com/NOBUTOKA/yamada/discussions). For anything you cannot post publicly, email nobutoka@gmail.com.
