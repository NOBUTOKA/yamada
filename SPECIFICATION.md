# yamada Product Specification

For users evaluating or using yamada, this specification defines the supported behavior, application format, and safety limits of version 1.2.1.

## Purpose

`yamada` is a visual editor for `handle` applications that treats ordinary MATLAB class files (`.m`) as the source of truth.

Users can create a new handle class from an empty canvas or open an existing handle class, then inspect and edit supported UI components and properties graphically. `yamada` does not depend on the private internal format of `.mlapp` files.

## Supported Environment

| Item | Requirement |
| --- | --- |
| MATLAB release | R2023a through R2026b |
| Platform | 64-bit Windows with a graphical session |
| Java | JVM enabled. R2026b installs no Java runtime, so install the MATLAB Support for OpenJDK add-on or another OpenJDK distribution first. |
| .NET | MATLAB .NET support |
| Products | MATLAB only, without additional toolboxes |
| Launch | `yamada`, without parentheses or an output assignment |
| Distribution | MATLAB Toolbox (`.mltbx`) with an Apps gallery entry |
| Input | A `.m` file defining a class derived from `handle` |
| Output | A `.m` file defining an ordinary MATLAB class |

Other MATLAB releases, macOS, Linux, MATLAB Online, and headless operation are outside the 1.2.1 support contract. MATLAB remains required; no standalone executable is planned.

### Apps that use newer releases

An app can be opened on an older supported release when the bundled catalogs recognize its newer features.

- Unavailable components stay in the hierarchy as read-only records. Safe Preview shows a labeled stand-in at the component's placement when that placement is known.
- Unavailable properties and values stay in the source unchanged.
- Supported settings can be edited under the normal rules, as long as the edit leaves protected source intact.
- The saved app keeps its newer MATLAB requirements.
- A warning appears first in the diagnostics when the running release is outside the release range inferred from the source, or when the inferred requirements conflict. The range reflects recognized features only; it does not guarantee that the app runs on every release in it.

## Supported Operations

### New applications

- Create an empty handle class with a valid MATLAB class name and a root `uifigure`.
- A new document starts without unsaved changes; the first edit marks it as changed.
- Add supported components from the palette.
- Inspect the component hierarchy and Safe Preview.
- Edit supported properties in the typed Property Inspector.
- Move and resize absolutely positioned components.
- Explicitly delete components, and undo or redo changes.
- Review the diagnostics and the source diff, and save a runnable handle `.m` file.

### Grid Layouts

- Select a Grid Layout or one of its children to show its row and column settings buttons. Buttons along the figure boundary appear in the dark margin outside the UIFigure.
- A row or column can be `fit`, a fixed pixel size, or a flexible `x` weight.
- A component added from the palette to a Grid Layout is placed at row 1, column 1 with explicit `Layout.Row` and `Layout.Column` values, even when that cell is occupied. It does not search for a free cell or add rows or columns.
- Rows and columns can be inserted or deleted when the result for every affected child is certain.
- Drag a direct child to another cell, or resize its row and column span. The Property Inspector sets exact `Layout.Row` and `Layout.Column` values.
- `RowSpacing`, `ColumnSpacing`, `Padding`, `BackgroundColor`, `Visible`, and `Scrollable` are edited in the Property Inspector. `Padding` uses MATLAB's order `[left bottom right top]`.
- Visual editing accepts only literal track and placement values that yamada owns in the source. Expressions, implicit placements, unclear geometry, and out-of-range placements are rejected without a partial update.
- Moving and resizing children can make them overlap, as MATLAB allows.

### Existing applications

Supported input classes directly inherit from `handle` and own exactly one `uifigure`. All other UI components must be descendants of that figure. Applications outside this hierarchy, arbitrary inheritance graphs, dynamic construction, and AppBase input are unsupported.

yamada currently does not support source files containing a line whose first non-whitespace character is `!`, such as `!echo hello`.

- Open a handle `.m` file with a common App Designer-like or programmatic structure.
- Read supported declarations, creation calls, parent relationships, and property assignments from the source. Initialization may span helpers in the same class called from the constructor. Dynamic or recursive initialization may leave some components and settings unresolved, and yamada reports the calls it cannot follow.
- A creation call becomes a component only when initialization runs it, even conditionally. A creation in a method that initialization does not call, such as a runtime callback, stays unchanged source. A default value in an `arguments` block is never a component.
- Display parsed components in the hierarchy browser, Safe Preview, and Property Inspector.
- Edit property assignments and components whose source ownership can be determined safely.
- **Edit > Diff Preview** compares the source as it was opened or last reloaded with the current source, including unsaved edits. Saving does not change the opened side, which is empty for a new application.
- In Diff Preview, the panes scroll together and highlight added, deleted, and modified lines. A map beside them shows all changes and the visible range; click it to jump.
- Save to a new path or to an explicitly confirmed path.
- Track unsaved edits in the editor title. New, Open, and closing the editor offer Save, Discard, or Cancel when needed; a canceled or failed save leaves the document open. Opening the current file again and choosing Save shows the file as it was just saved.

### Diagnostics

- Diagnostics report unsupported or ambiguous structures.
- yamada validates the document when it is created, opened, or reloaded, and after every edit, Undo, and Redo. The listed diagnostics are current without a separate command.
- A file with errors, such as a syntax error, an invalid parent, or an invalid `Position`, is not opened, and the errors are shown. Unsupported or unresolved settings alone do not prevent opening.
- An edit that yamada finds invalid is rejected with a message and leaves the document unchanged.
- **Save** is available while the current document has no validation errors. An earlier rejected save or a Preview problem does not disable it.
- Preview warnings describe the Safe Preview shown now. Each remaining problem is listed once under the current component name, and its warning disappears when the cause is corrected or the component is deleted.
- A warning reports a component whose `Units` are not `pixels`, such as `normalized`, inside a parent that resizes its children automatically (`AutoResizeChildren` is `'on'`, which is the default). MATLAB recommends automatic resizing only for pixel layouts, and Safe Preview may not show the resulting problem. Set the parent's `AutoResizeChildren` to `'off'` or use pixel units.
  - The Inspector also tints that component's Units editor yellow and explains the risk on hover.
  - No warning appears when either value cannot be resolved from the source.

### Axes settings

yamada reads literal axes setup calls supported by the release catalog, such as titles, labels, limits, ticks, grid settings, and geographic tick formats. Unsupported forms stay in the source. A call without an explicit axes target, such as `xlabel("Time")`, is reported with a warning.

**Text and colorbars**

- Edit axes titles, subtitles, and labels, including multiline text and supported text styling. Subtitle styling can share or override settings of a common title call.
- `TitleFontWeight` and `SubtitleFontWeight` are read-only while the title or subtitle has its own `FontWeight`, because they have no effect then. The Inspector shows the reason.
- An explicit text size stops applying when a later setting resets it: setting the axes `FontSize` resets every title and label, and an `xlabel`, `ylabel`, or `zlabel` call resets its label (from R2024b, its `FontWeight` too). Editing such a size writes the new value after the resetting setting.
- Add a ColorBar through the axes context menu, and edit it beneath its axes in the hierarchy. The Colormap editor belongs to the axes and supports built-in palettes and custom color stops.

**Values with an Auto button**

- A value with an automatic mode, such as `XLim` with `XLimMode`, is edited in one row with an Auto button. The field accepts input only while Auto is off.
- The field shows the value written in the source, or the current value when the source has none.
- Turning Auto on or off changes only the mode setting, so an existing value comes back when Auto is turned off. When the source has no value, turning Auto off also writes the value MATLAB computes at that moment.
- When the mode setting comes before the value setting in the source, the Auto button is read-only; its tooltip explains why.
- Editing a setting that only shapes an automatic value also turns that value's Auto on, because the setting has no effect otherwise. For example, `XLimitMethod` turns on Auto for `XLim`, and a tick label format turns on Auto for its tick labels. When Auto was off, both are written as one call, such as `xlim(app.UIAxes, "padded")`. Undo restores both.
- `DataAspectRatio` and `PlotBoxAspectRatio` have Auto buttons too. When `DataAspectRatio` and two or more axis limits are manual, MATLAB ignores a manual `PlotBoxAspectRatio`; yamada accepts it and marks the row with the settings that override it.

**Axis style**

- Choose the `axis` style of axes and UI axes (`normal`, `equal`, `image`, or `square`), and turn `vis3d` on or off beside it.
- The style row shows the last style keyword, or `normal` when there is none. `vis3d` is on while a `vis3d` keyword follows the last `normal`.
- A marker beside the style lists effects of its call that later settings override, such as an explicit `DataAspectRatio` after `axis(app.UIAxes, "equal")`.
- Choosing a style rewrites only that keyword. Turning `vis3d` on adds it to the end of the last call; turning it off removes it, and removes a call left without keywords. Without any call, a new one is written after the existing settings.

**Other axes values**

- Edit the requested latitude and longitude ranges of geographic axes, each shown with the extent Safe Preview displays. Editing either range writes both in one call. Existing geographic limit mode calls are kept and applied in source order.
- Edit numeric ruler details: tick label formats, exponents, and secondary labels for X, Y, and Z, and tick label formats and angular rotation for polar axes.
- Grid line widths follow upstream widths in automatic mode and keep their values in manual mode.
- Color and transparency modes keep the stored value separate from the displayed appearance.
- A value paired with a mode follows the original initialization order. When a later automatic mode makes the value unknown, yamada keeps the source value and reports the uncertainty.

### Copy, cut, paste, delete, and move

**Availability and undo**

- These operations act on a component and everything inside it.
- Copy, Cut, and Delete are available in Hierarchy for every component except the figure, including components with a read-only Inspector. Paste needs a selection and clipboard contents.
- Cut, Paste, Delete, and each move are one Undo step. Undo leaves the clipboard available.
- Copy does not mark the document as changed.
- A rejected or canceled operation leaves the document and clipboard unchanged.

**Names, placement, and clipboard**

- Pasted copies get unique names with a `Copy` suffix. Paste after Cut keeps the original names, adding a number on a collision.
- Cut selects the former parent; Paste selects the inserted component.
- The clipboard belongs to the editor window and survives New, Open, and Reload, so a component can be pasted into another document.
- Paste uses the closest compatible container. It offsets absolutely positioned components and looks for free grid cells without adding rows or columns.
- Drag a component on the canvas to change its parent. The move places its initialization after the new parent is created. A grid drop uses the indicated cell, may overlap, and trims the span to the remaining tracks.

**Source handled with the component**

- Copy and Cut keep the component's initialization statements in order, including constructor arguments and settings that yamada cannot interpret.
- Paste updates names, parent, placement, and references within the copied components. A reference to a component outside them, such as a `ContextMenu`, keeps pointing to it when the destination contains it; otherwise the text is kept and validation warns.
- Callback connections are copied with the component and reuse the existing methods. A connection to a method that the destination does not define is kept with a warning and can be fixed in the Callbacks dialog.
- Delete removes the component's declaration, initialization, and callback connections, and keeps the callback methods. A parent's selection of the deleted child is adjusted in the same Undo step.
- Moving a component to another parent adjusts the old parent's selection of it in the same way. The new parent's selection settings stay as written. The move is refused when yamada cannot adjust the old selection safely, for example inside an `if` block.
- References in your own code, and initialization yamada does not recognize, are not updated.
- A move never places a statement that names a component directly, as `app.Button` does, before the statement that creates that component. It does not check indirect references such as `app.('Button')`, so make sure they still follow the creation after a move.
- A move may change when an expression runs. For example, if `app.Panel.Title = app.UIFigure.Name` moves after `app.UIFigure.Name = 'new'`, the running app shows the new name. See [Limits of modeled values](#limits-of-modeled-values).
- Components unavailable in the running release keep their source settings through these operations. Moving one within its parent still requires explicit placement settings that yamada owns. A component that is read-only only because its parent is unavailable cannot be moved or pasted outside that parent.

### Callback management

Right-click a component in **Hierarchy** and choose **Manage Callbacks**. The dialog does not change the current selection.

- Each row offers **New**, **Disconnect**, and the compatible existing methods. A method can be connected to several callbacks.
- **New** creates a named method and connects it. A new close handler starts with `delete(app)`.
- **Disconnect** removes the connection and keeps the method. Disconnecting the close handler of a new app restores the default close behavior.
- Changes apply immediately. Close the dialog to keep them, or use Undo to reverse one.
- Supported connections are method handles and forwarding functions such as `@(~, event) app.SomeButtonPushed(event)`, which pass their inputs in order or no arguments.
- Other forms, such as computed or captured arguments or incompatible signatures, cannot be edited. The dialog explains why, and shows when argument types could not be checked.
- Edit or remove method bodies in MATLAB's editor.

### Reload externally edited code

Use **Edit > Reload Source**, the toolbar refresh button, or **F5** after saving the file in MATLAB.

- These commands are available as soon as the document has a file, including right after the first save of a new application.
- Reload reads the file on disk, closes callback dialogs, and clears Undo/Redo.
- Open and Reload show the file as it was when they read it. yamada does not watch the file; when its text has changed since, yamada offers to reload it the next time its window is activated.
- The selection is kept when its component name still identifies one component.
- A failed reload leaves the current document open and shows the reason.

If you have unsaved edits in yamada, the choices depend on whether the file's text has changed since you last opened, reloaded, or saved it.

| File on disk | Choices | How to keep your edits |
| --- | --- | --- |
| Unchanged | Save, Discard, Cancel | **Save** writes your edits to the current file and reloads it. |
| Changed outside yamada | Save As, Discard, Cancel | **Save As** writes your edits to a different file, then reloads the original file with the external changes. |

In either case, **Discard** drops your edits when the reload succeeds. **Cancel** keeps your edits and stops the reload.

If the file changes while the prompt is open, choosing **Save** cancels the reload to avoid overwriting that change.

### Help and license notices

The **Help** menu opens the Getting Started guide, the User Guide (the README), and the issue list in the system web browser.

- An installed Toolbox opens documents at its release tag. A Git checkout opens them on `main`, because its commit may not be on GitHub.
- **Help > About yamada** shows the version, copyright, the no-warranty notice, the additional permission for text that yamada inserts into application source, the full GPL-3.0 text, the notices of bundled libraries, and the MATLAB trademark notice.
- A Git checkout shows its version with `+dev` and the short commit hash.
- **Help > Check for Updates** asks GitHub for the latest release only when chosen. It shows the CHANGELOG sections of every newer release and opens the release page on request. It never downloads or installs a Toolbox.

## Standard Component Catalog

The catalog includes the following persistent MATLAB UI components:

| Group | Components |
| --- | --- |
| Basic controls | `uilabel`, `uibutton`, `uicheckbox`, `uicolorpicker`, `uidatepicker`, `uidropdown`, `uieditfield`, `uihyperlink`, `uiimage`, `uilistbox`, `uiradiobutton`, `uislider`, `uispinner`, `uitable`, `uitextarea`, `uitogglebutton` |
| Containers and layout | `uifigure`, `uipanel`, `uigridlayout`, `uitabgroup`, `uitab`, `uibuttongroup` |
| Trees | `uitree`, `uitreenode` |
| Axes | `uiaxes`, `axes`, `geoaxes`, `polaraxes` |
| Instrumentation | `uigauge`, `uiknob`, `uilamp`, `uiswitch` |
| Display and figure tools | `uihtml`, `uicontextmenu`, `uimenu`, `uitoolbar`, `uipushtool`, `uitoggletool` |

- Each release offers only what that release provides. `uicolorpicker` requires R2024a, the range slider requires R2023b, and some properties are likewise limited to particular releases.
- Being in the catalog does not mean every operation is supported. The parent, creation variant, or a property value may limit insertion, Preview, layout, or editing. Unsupported state stays read-only where possible and is reported in diagnostics.
- A Tab Group accepts only Tabs as children; add controls to a Tab.
- Menu and context-menu branches are kept in the source but omitted from the Hierarchy.
- Dialogs such as `uialert`, `uiconfirm`, `uiprogressdlg`, `uisetcolor`, and file selection are out of scope because they are not persistent components.

**R2026b changes not supported yet**

- R2026b lets radio and toggle buttons sit outside a button group, adds their read-only `Group` property, and introduces `uiselectiongroup`, making `uibuttongroup` not recommended.
- In every release, yamada accepts `uiradiobutton` and `uitogglebutton` only inside `uibuttongroup`. A button elsewhere is reported as having an invalid parent.
- `uiselectiongroup` is kept in the source as an unsupported component and is not previewed. Editing apps that use these features is outside the supported contract.
- R2026b also places new radio and toggle buttons at a different default position.

## Static Parsing and Safe Preview

`yamada` does not execute an input application to discover its UI structure.

- It does not call the input class constructor, callbacks, or helper methods.
- It does not evaluate arbitrary MATLAB expressions through `eval` or an equivalent mechanism.
- Safe Preview applies only catalog-approved components and values that can be interpreted safely. Callbacks and HTML sources stay in the code and are skipped in the preview. Supported local image files can appear.
- Unmanaged callbacks, expressions, and unsupported statements stay in the source where possible. Callback management changes only connections and methods it has identified.
- An expression such as `app.Label.Text = app.UIFigure.Name` is stored as its text. yamada does not compute the value it reads when the app runs; see [Limits of modeled values](#limits-of-modeled-values).
- Diagnostics distinguish state that cannot be previewed from state that cannot be preserved safely.

Safe Preview therefore may not match the running app exactly. It shows what could be parsed safely and is not a substitute for running the app.

### Component references

- A component reference is read as MATLAB reads it: `app.Second`, `app . Second`, and a reference split by a `...` continuation around the dot all name the same component. Three or more consecutive periods start a continuation, so `app....` is not a reference.
- This applies to creation targets, parent arguments, assignment targets, and the values of `SelectedTab`, `SelectedObject`, and `ContextMenu`.
- Renaming such a reference replaces only the name and keeps spacing, continuations, and comments.
- Your code may use a name that no component has. Renaming a component to that name is refused when the code sets a property, creates a child, or changes axes through it after the component is created, because that code would then act on the renamed component. Code that only reads the name stays as written and then refers to the renamed component.
- Dynamic forms such as `app.(name)`, `getfield(app, name)`, or text passed to `eval` are kept as written and are not updated by Rename, Paste, or Move.

### Canvas

- Safe Preview draws the figure at its configured pixel size. Scroll to reach parts outside the visible pane.
- Resizing the editor window changes only the viewing area. Drag a figure resize handle to change the app window size when its Position is editable; a dashed outline shows the new bounds, and each drag is one Undo step.
- Components outside the figure stay reachable as outlines on the dark background, for example after the figure shrinks, and can be dragged back in.

## Property Setting Effects

### Where an edit is written

- An edit replaces the value where it was set: a constructor name-value argument, a later assignment, or an argument of a recognized axes call such as `xlim(app.UIAxes, [0 1])`. Earlier settings and nearby comments are kept.
- A value that a call sets without its own argument, such as the manual `XLimMode` of `xlim(app.UIAxes, [0 1])`, is changed by a new setting after that call. The same applies to calls that set several properties at once, such as `grid(app.UIAxes, "on")` or `axis(app.UIAxes, "tight")`.
- In `axis(app.UIAxes, [0 1 2 3])`, editing `XLim` rewrites its two elements and keeps the others.
- Calls without an explicit axes target, such as `axis("equal")`, are never rewritten. An edit of a value they set adds an explicit call after them, such as `axis(app.UIAxes, "square")`.
- Axes calls in command syntax, such as `grid on` or `axis equal vis3d`, are read like calls without a target. A command with other words, such as `xlim [0 1]`, or one matching no reviewed form is kept without modeling and reported with a warning.

### Where a new setting is placed

- A setting that others depend on, such as `Units` before `Position` or `Limits` before `Value`, is added before them when possible.
- When such a setting changes a dependent value, for example by clamping `Value`, that value's literal is rewritten in the same edit. A `Value` setting is added when the source has none.
- `Value` keeps its current value when a new `Limits` still allows it, as in a running app. A later wider `Limits` therefore does not revive a clamped `Value`, and a narrower one clamps a later `Value` instead of being rejected.
- Text formatting such as `Title.Color` joins an existing `title(app.UIAxes, "A")` call as a name-value option, or follows an assignment of `Title.String`.
- Otherwise, an axes setting uses a reviewed function that sets exactly that property, such as `xlim`, `xticks`, `box`, `title`, or `geotickformat`, joining an existing call when possible. Functions that also change other properties, such as `xticklabels`, `grid`, `xtickformat`, or `axis`, are not used for new settings.
- Other settings become constructor name-value arguments when the creation statement uses only those, and assignments otherwise.

### On/off values

- An on/off property such as `Enable` or `Visible` accepts every form MATLAB accepts: `"on"` or `"off"` in any case, `true` or `false`, a `matlab.lang.OnOffSwitchState` member, or a numeric scalar that is on when nonzero.
- An edit keeps a logical, numeric, or enumeration form, such as `true`, `1`, or `matlab.lang.OnOffSwitchState.on`. Text and new settings are written as `"on"` or `"off"`.
- The `axis`, `grid`, and `box` functions accept these forms:

| Release | `grid`, `box` | `axis` |
| --- | --- | --- |
| R2024a and later | Text in any case, logical, `OnOffSwitchState`, finite numeric scalar | Same as `grid` |
| R2023b | Text in any case, logical, `OnOffSwitchState` | Text in any case |
| R2023a | Text in any case, logical, `OnOffSwitchState` | Lowercase text |

- Other states, such as `NaN` or a vector, are kept without modeling and reported with a warning.

### Axis style calls

- Recognized `axis` forms include `equal`, `image`, `square`, `normal`, and `vis3d`, alone or together. Their fixed ratios, modes, and limit methods are recorded as values the call sets. Ratios derived from the data or the axes size remain automatic.
- `axis fill` is not modeled, because its effect depends on the current modes.
- `axis(app.UIAxes, "off")` is edited in place.
- Turning `vis3d` off and on can move it after the style: `axis(app.UIAxes, "vis3d", "square")` becomes `axis(app.UIAxes, "square", "vis3d")`, which keeps `DataAspectRatioMode` manual.
- Turning `vis3d` off after a call without an axes target writes `normal` and then the current style, because only `normal` returns its modes to automatic.

### Limits of modeled values

- yamada models recognized initialization settings, not the effects of arbitrary code. A literal can still have effects yamada does not model; the Inspector then shows the stored value. Settings with known unsupported effects can block an edit.
- yamada cannot always determine which function MATLAB will call when the app runs. If a user-defined function or method shadows a MATLAB function such as `zeros`, yamada may miss its side effects or show an initial value that differs from the running app.
- Unknown initialization calls are kept and reported, and their effects are the user's responsibility. They do not make every component uneditable.
- Non-literal expressions, local variables, and function results are kept as written, not evaluated. yamada does not guarantee the value an expression reads when the app runs or the order in which it reads values. An edit keeps the expression's text but may change when it runs.
- An indexed or dynamic assignment, such as `app.Button.Position(1) = 5` or `app.Button.("Text") = 'Go'`, is kept and reported. The properties it can change are unknown and read-only; the component's other properties stay editable.
- Nonempty construction callbacks, uncataloged setters, and unsupported `Parent` or `Children` assignments remove guarantees about initial values, including those of sibling components. Registering a callback does not imply that its body ran.
- A `Parent` or `Children` assignment and an uncataloged menu or toolbar setting are reported with the statement that makes the properties of other components read-only.
- Radio and toggle button selection follows the button group and the creation order of the buttons. Mixed radio/toggle groups and unresolved selection references are outside the supported contract. There is no editor for handle references.
- Mismatched `Items` and `ItemsData` lengths are outside the supported editing scope.
- Unknown values stay unknown rather than approximated: getters that depend on decoration, child positions affected by later ancestor resizing, axes camera coupling, and unresolved tree or tab references.

### Position and geometry

- The Position row shows `X`, `Y`, `W`, and `H` in MATLAB vector order.
- An aspect-link marker shows a fixed width-to-height ratio; editing one size adjusts both in one Undo step.
- Reviewed size rules cover square lamps, knobs, and gauges, all switch styles, and the semicircular gauge. A lamp uses its smaller requested dimension for both sides.
- A slider's thickness is fixed by its orientation and shown read-only. Linear gauge width and height are independent; changing `Orientation` swaps them.
- `Position`, `InnerPosition`, and the read-only `OuterPosition` of simple controls describe one geometry. The last writable one in the source decides it, and each keeps its own source text. Edits support finite nonnegative sizes, including zero.
- When another alias decides the geometry, an edit writes `Position` right after that alias. The alias keeps its text, and an existing `Position` statement moves there with its trailing comment. An expression between the two places may then read a different `Position`.
- Such an edit is rejected without changing history when the place is not certain. Examples are an alias set inside an `if` block, an overridden `Position` that is a constructor argument, and other code after the alias on its line that the moved statement's comment would take in.
- A move to another parent writes `Position` in the same place when the component's statements can stay where they are. Otherwise it moves the component's initialization and writes `Position` after its aliases, even where an edit is rejected. It is rejected when that initialization cannot move safely, for example when an alias is set inside an `if` block.
- Copies and moves keep the effective geometry, and a move checks it before committing.
- Grid Layout children get their geometry from the layout. Grid tracks keep their explicit values, and implicit child positions are resolved from initialization order. `fit` stays a stored keyword rather than a predicted size.
- Axes, polar axes, and geographic axes accept `Units` edits. Changing `Units` converts existing `Position`, `InnerPosition`, and `OuterPosition` values so the component keeps its size and location. Canvas edits are written in the current units.
- Checkbox trees support literal `Position` edits and keep existing `InnerPosition` settings.
- Grid-managed and natively read-only Position properties keep their restrictions.

## Editing and Source Preservation

- Generating an existing source file without edits does not change its text.
- Edits change only declarations, creation statements, and assignments whose ownership can be determined safely. They keep the existing statement order and do not interpret unknown code.
- An edit is rejected with a message when its insertion point or ownership range is ambiguous.
- Move and save check the settings and component relationships yamada supports.
- Deletion happens only after an explicit user action.

`yamada` prioritizes source preservation, but it does not guarantee complete round-tripping of arbitrary MATLAB syntax. Use version control such as Git or create a backup before editing an existing file.

## Output

**Generated code**

- Output is ordinary handle `.m` source that can be reviewed and compared as text.
- A new file includes the class and component declarations, initialization, and cleanup needed to run.
- Generated apps stay open when launched without an output variable and release their window when closed.
- Generated callback methods receive `(app, source, event)`.
- Generated comments and help text, including the class and method documentation of new apps, are in English.
- Edits keep user-written documentation and formatting except where a supported edit requires a change. yamada's own coding conventions are not applied to user source.
- yamada does not add, replace, or remove license notices in user applications.

**Files**

- Files are written as UTF-8 without a BOM.
- New files use the platform's standard line ending; existing files keep their CRLF or LF convention.
- Save As asks before replacing an existing file. Save writes to the current confirmed path without asking again, and asks for a path when there is none or the file no longer exists.
- Before writing, yamada checks that the output still represents the supported settings and hierarchy. A save that fails this check, or whose class name cannot be changed safely, writes nothing and shows the reason.
- Save keeps Undo/Redo. Reopening or reloading starts a new history.

**Failed saves**

- If writing the temporary copy fails, the existing file is unchanged.
- If Windows moves the original during a failed replacement, yamada tries to restore it and reports where it is if needed.
- A failed save keeps your unsaved edits and the last successful save state. Keep backups against power loss or storage failure.

## Out of Scope

- Reading, writing, or reproducing the internal format of `.mlapp` files
- Full compatibility with App Designer
- Semantic analysis or rewriting of arbitrary MATLAB code
- Recovery of every dynamically created component
- Complete round-tripping of arbitrary MATLAB syntax
- Preview by executing the input application
- Visual editing of application-specific computational logic
