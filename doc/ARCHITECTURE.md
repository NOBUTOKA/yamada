# yamada Architecture

For contributors about to read or change yamada's source, this reference explains the internal structure and conditions to preserve during development. It assumes general MATLAB knowledge and briefly explains anything else a reader needs, including terms that only the source reveals and techniques that rely on undocumented MATLAB behavior.

Each section starts with **Conditions to preserve**, the rules a change must not break, followed by **Details** that explain how the current code meets them. Conditions do not depend on the current mechanism; that belongs in Details. Read the conditions of every section your change touches; read the details when you need to change the mechanism itself.

## Where to Look

To get the overall picture before a first change, read these in order:

1. [Architectural Principles](#architectural-principles): the rules every change keeps.
2. [Terms](#terms): skim it now and come back when a word is unclear.
3. [System Map](#system-map): the layers and the package that owns each one.
4. [A Typical Property Edit](#a-typical-property-edit): one user action followed through those layers.

To make a specific change, find it in the first column. Read the main section, then the related sections whose conditions the change also relies on.

| Change | Main section | Also read |
| --- | --- | --- |
| Add a component or property, or change its capabilities | [Component Catalog](#component-catalog) | [Effective values](#effective-values-and-effect-status), [Add or change a component or property](#add-or-change-a-component-or-property) |
| Support another MATLAB release | [Release boundaries](#release-boundaries) | [Catalog release selection](#catalog-release-selection), [Preview Layout Completion](#preview-layout-completion), [Figure host](#figure-host) |
| Open or parse more source syntax | [Opened documents](#opened-documents) | [Statement scanning](#statement-scanning), [Extend source syntax](#extend-source-syntax) |
| Reload or detect external changes | [Reload and external changes](#reload-and-external-changes) | [Source publication and history](#source-publication-and-history) |
| Open an app that uses a newer release | [Release-unavailable source](#release-unavailable-source) | [Catalog release selection](#catalog-release-selection) |
| Change where a new setting is written | [Setting placement](#setting-placement) | [Ordering of new settings](#ordering-of-new-settings), [Insertion proof](#insertion-proof-and-validation-scope) |
| Change axes setting calls such as `xlim` or `axis` | [Axes setting calls](#axes-setting-calls) | [Value modes and automatic followers](#value-modes-and-automatic-followers) |
| Change a property policy or effective value | [Property Resolution and Geometry](#property-resolution-and-geometry) | [Validation and Diagnostics](#validation-and-diagnostics) |
| Change Position, aliases, or size rules | [Position geometry](#position-geometry) | [Position editing](#position-editing), [Copied and moved geometry](#copied-and-moved-geometry) |
| Add or change an Inspector editor | [Property Inspector](#property-inspector) | [Add an Inspector editor](#add-an-inspector-editor), [Property transactions](#property-transactions) |
| Change Copy, Cut, Paste, Delete, or Move | [Subtree Editing](#subtree-editing) | [Source Transactions](#source-transactions-and-incremental-evaluation) |
| Change Rename | [Paste and rename publication](#paste-and-rename-publication) | [Component references](#component-references) |
| Change callback management | [Callback Management](#callback-management) | [Source publication and history](#source-publication-and-history) |
| Change Preview rendering | [Safe Preview and Canvas Overlay](#safe-preview-and-canvas-overlay) | [Preview synchronization](#preview-synchronization), [Preview Layout Completion](#preview-layout-completion) |
| Change canvas gestures or the HTML overlay | [Canvas overlay](#canvas-overlay) | [Overlay revisions and tabs](#overlay-revisions-and-tabs) |
| Change Grid Layout editing | [Grid Layout Visual Editor](#grid-layout-visual-editor) | [Grid track state](#grid-track-state) |
| Change source edits or Undo/Redo | [Source Transactions](#source-transactions-and-incremental-evaluation) | [Shared Document Model](#shared-document-model) |
| Change generation, Diff, or Save | [Generation, Diff, and Save](#generation-diff-and-save) | [Saved-source checkpoints](#saved-source-checkpoints) |
| Change packaging or resources | [Resources and Packaging](#resources-and-packaging) | [Release boundaries](#release-boundaries) |
| Add or change tests | [Verification Boundaries](#verification-boundaries) | The Testing section of [CONTRIBUTING.md](../CONTRIBUTING.md#testing) |

## Architectural Principles

**Conditions to preserve**

- Ordinary MATLAB `.m` class files are the persistent source of truth. The project does not read or write the private `.mlapp` format.
- New and opened applications share the same `DocumentModel`, registry, validation, Inspector, Preview, and generation pipeline.
- Opening a source file is static. The input class, its constructor, callbacks, helper methods, and arbitrary expressions are never executed.
- Preview handles, Inspector controls, hierarchy nodes, and overlay state are disposable views. Only model state is used for source generation.
- yamada rewrites a part of existing source only when it has proved which component and purpose that part belongs to. Unsupported or ambiguous source is preserved and can block an unsafe edit or save.
- Component and property capabilities are declarative JSON data. Executable behavior is chosen only through fixed MATLAB allowlists.

## Terms

These words have a narrower meaning here than in general MATLAB use, and each keeps that meaning throughout this document. Names of UI features, such as the row and column settings buttons, keep their everyday meaning.

| Term | Meaning |
| --- | --- |
| Setting, occurrence | One place in the source that sets a property: an assignment, a name-value argument, or an effect of an axes call such as `xlim`. [`PropertySetting`](../+yamada/+model/PropertySetting.m) records it. A *pending* setting is one yamada will add and is not in the source yet. |
| Literal, expression | A literal is a value yamada reads without evaluation, such as `[10 20 100 22]` or `"on"`; it is editable. Anything else is an expression, kept as read-only text. |
| Certain | Set by straight-line constructor code: not inside a branch, loop, `try`, or a call yamada cannot follow. Only certain literals are editable. |
| Owner | The component a setting, statement, or source token configures. |
| Owned | Proven to belong to one component and one purpose, so yamada may rewrite it. Source that is not owned is never changed. |
| Source span | The character range of a statement or token in the source text. |
| Effective value | The value a property has once construction finishes, resolved from settings, catalog defaults, and setter effects without running code. It is *unknown* when the source does not decide it. |
| Effect | What writing one property does to other properties, such as `XLim` switching `XLimMode` to manual. The catalog lists effects in `affectedPaths`. |
| Mode | A MATLAB property such as `XLimMode` whose `auto` or `manual` value decides whether its partner property is computed or kept. |
| Batch | The set of property changes one command submits together. It is validated as a whole and becomes one Undo step. |
| Candidate | A trial copy of the document or source with an edit applied. It is validated before anything reaches the live document. |
| Publish | Make an accepted edit's source and state the live document's, from a candidate or from the edit applied to the live document. |
| Patch | An exact text replacement at a source span. History stores each edit's forward and inverse patches. |
| Full path, fast path | The full path regenerates, reparses, and validates the whole source. A fast path updates only what known patches change, and must give the same result. |
| Proof | The recorded result of a full check, reused by a fast path only while every input it depended on is unchanged. |
| Evaluation context | The cache of resolved states and proofs for one exact set of document inputs and one catalog. |
| Revision | A counter or token that advances on each change, so a late request can see that it is stale. |
| Ledger, catalog | The ledger is the audited component research under `dev/component-data`, written for the *surface release* (currently R2026b). Each release's runtime catalog is generated from it as a *release projection*. |
| Variant | One factory with distinguishing creation arguments, such as a discrete `uiknob`. |
| Parent context | Properties added or removed by the direct parent; a Grid Layout parent adds `Layout.Row` and removes `Position`. |
| Safe Preview | The editor-owned controls drawn from the model on the canvas. They never run the app's code. |
| Overlay | The transparent HTML layer over the canvas that handles selection and pointer gestures. |

## System Map

**Conditions to preserve**

- Parsing, model mutation, validation, rendering, and generation stay separate, so none of them infers document state from live UI handles.
- Only a successful write updates the file path and save checkpoint of the shown document.
- Each package keeps to its responsibility in the table below.

**Details**

```text
New App ──> NewAppFactory ───────────────┐
                                         v
Open App ─> AppSourceParser ───────> DocumentModel
                                         │
                    ┌────────────────────┼────────────────────┐
                    v                    v                    v
          ComponentRegistry       ModelValidator        Editor views
          + release catalog  + PropertyBatchValidator   hierarchy/Inspector
                    │                    │               Preview/diagnostics
                    └────────────────────┼────────────────────┘
                                         v
                              RoundTripGenerator
                                ├─ NewAppGenerator
                                └─ source-span edits
                                         │
                                         v
                                  diff and save
```

| Path | Responsibility |
| --- | --- |
| [`yamada.m`](../yamada.m) | Application shell, commands, selection, view synchronization, and save coordination |
| [`+yamada/+model`](../+yamada/+model) | Document state, catalog value objects, property transactions, and Undo/Redo history |
| [`+yamada/+catalog`](../+yamada/+catalog) | Strict JSON loading and allowlisted behavior identifiers |
| [`external/omal/+omal`](../external/omal/+omal) | Source ranges, lexical scanning, statement splitting, block structure, and the conservative literal subset, from the bundled omal library. It is free of yamada concepts. |
| [`+yamada/+source`](../+yamada/+source) | App-class parsing, new-source generation, and localized edits |
| [`+yamada/+validation`](../+yamada/+validation) | Document invariants and candidate property validation |
| [`+yamada/+ui`](../+yamada/+ui) | Safe Preview and Inspector presentation |
| [`resources/component-catalog/<release>`](../resources/component-catalog) | Runtime catalog of each release, generated from the ledger |
| [`resources/EditorInteractionOverlay.html`](../resources/EditorInteractionOverlay.html) | Transparent HTML/SVG pointer and selection layer over the canvas |
| [`dev/component-data`](../dev/component-data) | Audited ledger, design data, and catalog generation scripts |
| [`tests`](../tests) | Tests and preserved input fixtures |

Save, Save As, New, Open, and closing the editor go through the injected [`DocumentLifecycleService`](../+yamada/+ui/DocumentLifecycleService.m). The native implementation uses MATLAB dialogs and writes UTF-8 bytes; tests replace its dialog, existence, and write functions to cover cancellation and failures. The editor title is derived from the document identity and `IsDirty`.

## A Typical Property Edit

This walk-through follows one value typed into the Inspector, for example a new `Text` for a label, through the layers above. Each step names the section that states its conditions.

1. The Inspector row converts the user's input into a typed property value and hands it to `yamada.inspectorValuesCommitted` as a one-change batch. Editor dialogs and overlay gestures enter the same path through `commitPropertyBatch`. See [Property transactions](#property-transactions).
2. A value equal to the known effective value is dropped as no edit. The rest is staged in a `PropertyTransaction`, which reconciles dependent values, and checked by `PropertyBatchValidator`. A rejection is reported in the status bar and commits nothing.
3. The editor adds dependent changes, such as geometry carried across a `Units` change, and submits the batch to `DocumentModel.commitPropertyChanges`. Inside one `SetProperties` transaction, `PropertyEdit.commitChanges` has the model restate dependent values, applies the batch, and validates the committed document.
4. The model finds the setting that owns the value. When the edit can be proved local, `SourceLiteralTransaction` replaces only that literal in the source text and updates the affected positions and states. Otherwise, the full path first generates, reparses, and validates a candidate to prove the edit is safe. Either path rejects an edit whose result has validation errors, before the document changes. The candidate is used only for validation; the model then applies the change to the live property records, and `RoundTripGenerator` writes the changes into the source as localized edits. Both paths publish consistent source and model states. See [Property setting history](#property-setting-history) and [Source Transactions](#source-transactions-and-incremental-evaluation).
5. The model records the batch as one history step. Undo, Redo, and rollback on failure all operate at the same batch boundary. See [Source publication and history](#source-publication-and-history).
6. The commit validation in step 3 publishes its findings, such as warnings, as diagnostics. It does not itself reject the edit; an error thrown during the commit rolls it back.
7. After the commit, the editor refreshes the views from the model: the Preview updates the affected controls, and the Inspector and diagnostics are redrawn. No view writes back to the model. See [Validation and Diagnostics](#validation-and-diagnostics).
8. Save writes the resulting source through `DocumentLifecycleService`. Source outside the owned edit spans is preserved.

## Shared Document Model

**Conditions to preserve**

- [`DocumentModel`](../+yamada/+model/DocumentModel.m) is the authoritative state for new and parsed applications. Parent relationships use stable model IDs, not Preview handles or hierarchy nodes.
- A supported [`PropertyEntry`](../+yamada/+model/PropertyEntry.m) value is either an editable literal or a read-only source expression that keeps its exact text. Document state stays separate from catalog capabilities.
- `DocumentModel` owns the Undo/Redo history and makes each edit all-or-nothing. A batch becomes one history entry; its requests are parsed and planned against the unchanged document before any change is applied. A parsed deletion keeps enough intent for Undo to restore the source.
- A failed edit returns the source and every state related to it to what they were immediately before the edit: components and property values, the setting store, Undo/Redo history with its save point and `IsDirty`, and the clipboard. The failed edit leaves no history entry.
- If that rollback cannot be completed, the document refuses further edits and saving with `yamada:EditTransaction:Unrecoverable` until the source is reloaded.
- Every public edit of a document, and every clipboard Copy, Cut, and Paste, runs as one [`EditTransaction`](../+yamada/+model/EditTransaction.m) named by an [`EditKind`](../+yamada/+model/EditKind.m) member. While it runs, the document and the clipboard refuse any other edit with `yamada:EditTransaction:Busy`.
- Overlay move and resize gestures commit `Position` through the same batch path as Inspector rows and dialogs, so they get the same validation.
- Only `DocumentModel` changes component membership, order, and hierarchy links. `ComponentRecord.ParentId`, `addChild`, `removeChild`, and `replaceChildren` are restricted to the document and to the builders that link detached records.
- Value and source-binding writes are restricted to the document, its operation classes, the parser, the new-app builder, and tests, which use them to set up model states for focused checks. They are `ComponentRecord.setProperty`, `removeProperty`, `restoreProperties`, `restoreSettings`, `recordSetting`, and `synchronizeSourceSettings`, `PropertyEntry.setLiteral`, `setSourceExpression`, and `applySourceSetting`, `DocumentModel.addComponent`, and the publication steps `SourceLiteralTransaction.applyModel`, `SourceLiteralBatchTransaction.applyModel`, and `SourceLocationUpdate.applyValidated`. A published document therefore changes only through a command that publishes the matching source, and no later command has to carry an unpublished value.
- A published document lists its components in the order in which its source creates them, as a parse does, whatever edit added or moved them.
- Every change of component membership, order, or hierarchy advances the document's structure revision. Value edits do not.
- A cached component lookup never returns a wrong record, even when its index is stale.

**Details**

### Document state

Setting `Components`, `ParentId`, or `Children` advances the structure revision itself, so a new structural mutator cannot forget it. The `getComponent` index is keyed by that revision and confirms the record's `Id`, so a stale index costs only a scan.

`DocumentModel` owns:

- the class name, file path, encoding, and line-ending policy;
- the original text and the latest generated text;
- the ordered components and the root, which only `DocumentModel` assigns;
- the load findings, the source classification with its unknown source regions, and the validation findings; and
- bounded Undo/Redo history with a saved-history checkpoint and the `IsDirty` flag.

[`ComponentRecord`](../+yamada/+model/ComponentRecord.m) represents one component. Its ID is assigned at random by `ComponentRecord.newId` to every new, inserted, pasted, and parsed component, so no document content decides it and it never recurs in another document. The record also stores the member name, factory, declared type, creation arguments, parent and child IDs, origin, source spans, and ordered `PropertyEntry` objects.

### Edit operations

A public edit method validates its arguments, claims the document through `EditTransaction.run`, and calls the body of the operation. A body never calls another public edit method of the same document; Cut calls the copy and deletion bodies inside its own transaction. A listener woken during an edit, such as one following `ParseNotice`, therefore cannot change a half-finished edit. Candidates and shadow copies are separate documents with their own claims.

Operation bodies live in stateless classes in [`+yamada/+model/+operation`](../+yamada/+model/+operation), one class per group of `EditKind` members. Each class derives from [`EditOperation`](../+yamada/+model/EditOperation.m) and implements its bodies as static methods that only the calling entry point's class may call. An operation keeps no state between calls.

| Operation class | `EditKind` members | Entry point owners |
|---|---|---|
| `ComponentEdit` | RenameComponent, InsertComponent | `DocumentModel` |
| `CallbackEdit` | EditCallback | `DocumentModel` |
| `PropertyEdit` | SetProperties, EditAxes, EditGrid | `DocumentModel` |
| `SubtreeEdit` | DeleteComponent, Copy, Cut, Paste, Reparent | `DocumentModel`, `ComponentClipboard` |
| `HistoryEdit` | Undo, Redo | `DocumentModel` |

`yamada.model.operation.CallbackEdit` is distinct from `yamada.model.CallbackEdit`, the callback intention a history entry records; source names the operation class in full.

`ComponentClipboard` may call `SubtreeEdit.copy`, `remove`, and `paste`; only `DocumentModel` may call `reparent`. Cut is the body `ComponentClipboard.cutCore`, which calls the copy and removal bodies and then updates the clipboard.

Operation classes read document state and use the methods of `ComponentRecord` and other model objects to edit individual records. `DocumentModel` owns changes to component membership, order, hierarchy links, source publication, history position, and the dirty state. It grants access to shared operations through `EditOperation` and restricts specialized methods to the operation classes that need them.

`ComponentClipboard` owns the clipboard contents and paste count. It calls `SubtreeEdit` within the same transaction that updates the clipboard.

### Document state invariants

These conditions let a reader of the code reason about any sequence of edits from the operation boundaries alone. They apply from the moment the editor adopts a document and to every subsequent edit. The editor adopts documents from `NewAppFactory.create`, or from `AppSourceParser.parseFile` or `AppSourceParser.parseBytes` when the parser returns no error diagnostics.

Models returned directly by `createEmpty` or `parseText`, candidates, shadow copies, history entries, and a document marked unrecoverable are outside the scope of these conditions.

A document is *published* when `DocumentModel.hasPublishedModel` holds: it has a current source, and no model input has changed since that source was published. The check compares the input revision with the one stamped at publication and never scans the document.

The model inputs are the properties whose setters advance the input revision. They are the document's class name, file path, encoding, line ending, original text, metadata, unknown regions, components, root, current source, and callback intentions; every record and entry property except `Diagnostics`; and a record's settings. The setting store changes its records only inside the document's publication steps, which advance the revision themselves. History, the history position and save point, `IsDirty`, `GeneratedText`, the diagnostics, and derived caches are not inputs, so writing them leaves a published document published. No edit or check reads `GeneratedText`, and diagnostics never accept or reject an edit.

Each guarantee a published document gives rests on its own code:

| Guarantee | What holds it |
| --- | --- |
| No model input has changed since publication | `hasPublishedModel` |
| The callback intentions are empty | `publishCurrentSource`, which empties them when it stamps the revision |
| No component is *unbound*, that is, lacks its source statements | The publication steps of Insert, Paste, and the other edits that add components, which bind each new component to its statements |
| No value is *unpublished*, that is, differs from its source setting | The publication steps of each operation, which write the values it changed into the source |

`hasPublishedModel` checks only the first guarantee. The others hold because only publication steps stamp the revision, and each establishes them before it stamps. The boundary completes the analysis results, as [Analysis results at an edit boundary](#analysis-results-at-an-edit-boundary) describes, but does not compare them with the source again.

These conditions keep every edit boundary of a document in scope published:

| Condition | What holds it |
| --- | --- |
| Initial | `NewAppFactory.create` publishes the source of a new document. Both `parseFile` and `parseBytes` return a published document on success. |
| Closed writes | Every state write is restricted to named classes: the parser and new-app factory during construction, the operation classes and publication steps during an edit, and the planners on their own candidates. `getComponent` returns live records, but their setters are closed in the same way. |
| Exclusive | An edit claims its document and clipboard, and a save confirmation, which runs in `EditTransaction.run` as `ConfirmSave`, claims its document; each refuses to start while the document is claimed. Control leaves an edit body or a save confirmation only through `ParseNotice` listeners, which the claim refuses. |
| Published boundary | `EditTransaction.run` fails an edit or a save confirmation that leaves a published document unpublished with `yamada:EditTransaction:UnpublishedResult`, and restores it. It enforces only the first guarantee. |
| Rollback | A failed edit or save confirmation restores the state before it, which was published. |
| Isolation | Candidates and shadow copies are separate documents with their own records and claims. History entries and snapshots may hold the live document's record and entry handles, including removed records kept for Redo, but write them only inside an edit: Undo and Redo apply history, and a failed edit's restore writes captured values back, as [Transaction and rollback](#transaction-and-rollback) describes. |

By induction over the edits, every document the editor reads between commands is published and gives all four guarantees. Preview, the Inspector, and saving read only at those boundaries.

Inside an edit, from its first write until its publication, the live document may hold unbound components, which Insert and Paste add before binding their statements, and unpublished values, which a property or Grid Layout edit writes before generating source. An edit binds the components it adds before it ends, so no edit starts with an unbound component, and unpublished values belong to the owners the current edit changed. Candidates derive their own such state from a published document.

To show that a branch is unreachable from user commands, name each caller and the document it receives. A caller that runs at a boundary on the live document may assume all four guarantees. A caller inside an edit or on a candidate may assume only what the edits that reach it establish before the call, case by case. Unpublished models remain possible inputs unless the branch is limited to the editor's documents. A change that weakens a condition here must revisit the code and tests that rely on it.

### Analysis results at an edit boundary

Every document the editor adopts is published with complete analysis results. Each successful edit preserves these guarantees:

- The source analysis, the classification record, and the owner of each statement describe the current text.
- The validation findings answer every check that a full validation of the document runs, for the current inputs and catalog.
- No cached evaluation, validation, callback preparation, or component lookup of an earlier revision is kept. A missing cache is computed when it is next read.

`EditTransaction.run` calls `DocumentModel.finishAnalysisUpdate` after the edit body, before it checks that the document is published. The method handles every `EditKind` member and refuses one it does not name. Copy must leave the document's inputs unchanged; every other kind completes the results the same way.

The operations update the results they know to change, but the boundary step does not rely on their choice. `EditImpact` compares the model inputs that `EvaluationContext` captured before and after the edit and decides which components' checks and evaluated states may differ. It holds every rule about what `ModelValidator` and `PropertyStateResolver` read, and the operations use the same rules, so no operation has rules of its own.

- `ValidationReuse.Performed` lists the checks that ran on the current inputs. The step repeats each affected check that is not in it.
- `EvaluationContext` marks the states it carried from an earlier context. The step removes each affected state that has the mark.
- Without a current validation that answers every check, the step runs the full check. None of these parses the source.

`EditImpact` ignores source positions and compares the execution order of the remaining settings instead. When a check or a policy starts to read another input, add that input there. An operation may name components it changed; that only widens the result. The step refuses source results of another text, and the refusal rolls the edit back.

A failed edit restores the published findings but discards the validation evidence with the caches. The next edit or commit runs the full check again.

### Transaction and rollback

To save the state before an edit, `EditTransaction` captures a [`DocumentSnapshot`](../+yamada/+model/DocumentSnapshot.m) before the body runs. A capture that fails leaves the edit unexecuted. The snapshot holds the document fields, including the history with its save point, the setting store, and the clipboard contents. It also holds the original `ComponentRecord` and `PropertyEntry` handles with their field values: the live components and the removed records that history keeps for Undo and Redo. Each class that owns state implements its own `captureEditState` and `restoreEditState` pair, open only to `DocumentSnapshot`.

To roll back a failed edit, `EditTransaction` restores the snapshot and rethrows the original error. Edit bodies therefore write no rollback of their own. The restore writes the captured values back into the original handles and records no history, so a view or history entry that holds a handle reads the restored values.

The restore writes the setting store first, then entries, then records, then the document, and the clipboard last. While it writes `Components`, the document skips its usual detach and rebind of records, because each record already has its captured binding. Evaluation, validation, and lookup caches are discarded and rebuilt on demand.

Input and setting-store revisions only advance, so no result computed during the failed edit becomes current again. A source that was current at capture is current again after the restore. A restore that fails throws `yamada:EditTransaction:RestoreFailed` with both errors as causes and marks the document unrecoverable.

### Property setting history

**Conditions to preserve**

- Positional arguments and construction styles stay distinct from named property settings.
- Source occurrence history is separate from user Undo/Redo. Editing a value keeps the setting's identity; repeated edits do not add occurrences. Adding an unset property creates one pending setting, and later edits update it.
- Existing settings keep their location and form. If an in-place change would fail at an intermediate setter or lose its final value, the edit is rejected; yamada does not change their form or add a compensating assignment. The only setting it moves is a position alias that a later alias overrides, as [Position geometry](#position-geometry) defines.
- A final expression or uncertain setting never exposes an earlier literal as the editable value.
- Initialization order follows proven same-class calls, not file order. A creation or an assignment counts only where initialization visits it, so creations and writes inside runtime callbacks are not part of the initial model. A statement of an `arguments` block is a declaration even in a visited method, and creates no component. Implicit defaults and setter effects belong to resolved state, not to source history.

**Details**

[`PropertySetting`](../+yamada/+model/PropertySetting.m) is the immutable record of one original occurrence or one pending generated setting. An original occurrence keeps its literal or expression, its syntax, its source spans, its source snapshot, its initializer, its execution order, and its certainty. A pending setting has no source spans.

One value token in the source can produce several occurrences. A statement that initialization runs more than once, as in a helper method called twice, records one occurrence per visit, each with its own identity, execution order, and certainty. One call argument can also give several paths their values, as `axis` gives `XLim` and `YLim` elements of one vector. The editor names one occurrence as the target of an edit, but the token is the value of each occurrence of the same path and method that reads it, so a literal edit writes the requested value into every one of them. An occurrence of a component the edit does not bind would keep its old value, so such an edit takes the wider path.

`ComponentRecord.getSettings(path)` returns a property's occurrences. `PropertyEntry` owns the current requested value and its link to the target setting; `CreationArguments` projects factory inputs from that state.

`RoundTripGenerator` replaces an owned value token, and [`FactoryCallEditor`](../+yamada/+source/FactoryCallEditor.m) keeps the surrounding constructor tokens, comments, and unknown arguments.

### Setting placement

**Conditions to preserve**

- A new setting goes before existing settings of the properties that must follow it, when that position validates.
- Otherwise it may follow them. Each dependent whose final value the later setter changes is then restated, that is, its intended value is written again in its own owned literal, in the same history step. A dependent that cannot be restated rejects that position.
- Both the full path and the fast literal path judge positions with the same `PropertyInsertionPlanner` rules, so they choose the same position and restatements.
- A restated dependent is named by its `SettingId` in the request and in history, because a later call can own the same path, as `xlim` does for `XLimMode`.
- Trial candidates never reserve the document's setting identities. Only the chosen patch reserves them when it is prepared for publication.
- Inserted source separates component blocks with one blank line.
- `SourceFormatting.statementOwner` is the one rule for which component a statement configures: an assignment's left side, a call's explicit `app.<Name>` first argument, or, for an axes call without one, the target the parser inferred.

**Details**

Each candidate position is checked in three steps: the requested values must survive initialization, diverged dependents are restated by `dependentRewrites`, and the candidate is checked again with those restatements requested.

- The full path takes candidate states from a reparsed candidate document with its own identity store.
- The fast path takes them from an owner-local projection of the patch (`SourceLiteralTransaction.trial`), without reparsing. A restated dependent outside that owner, such as `Position` after `Units`, needs the full path.

`DocumentModel.restateDependentChanges` then handles values constrained by the edit:

- a transitive `boundedValue` or `numericValue` dependent keeps its current effective value when the new domain still accepts it, with a setting added if needed;
- a later stored `Value` outside new `Limits` is restated clamped into them; and
- every remaining owned literal dependent that the batch leaves diverged gets its candidate effective value, so in-place prerequisite edits follow the same rule.

[`PropertyEditPlanner`](../+yamada/+model/PropertyEditPlanner.m) decides these dependents from catalog effects and current states before any candidate is built. It collects the edges that reach each dependent from the batch, each naming a writer, a target, and an effect, and judges the dependent from all of its edges. Only the dependents it cannot decide are evaluated on a candidate document.

- A stored bounded `Value` against new `Limits` is kept or clamped directly when each of the two properties has at most one dot assignment and the current value is known.
- A dependent that is neither a stored literal nor a bounded or numeric value is skipped, because no rule above can change it.
- A stored literal is skipped when every edge leaves it: a `setManualMode` edge to a stored `manual`, or a `copyIfAutomatic`, `deriveIfAutomatic`, or own-Mode `applyMode` edge while the value's Mode stays manual. The literal must equal its effective value, and the writers, the target, and its Mode must each have at most one dot assignment.
- An edge whose effect replaces the target's value leaves the stored literal when the target's own assignment certainly runs after every write that reaches it. This applies only to a target without a `valuePolicy`, because such a policy can make the later assignment depend on the writer. A new setting, or a whole-surface write upstream, leaves the edge unproven.
- Only that rule needs execution order, which [`PropertyInsertionPlanner.settingVisits`](../+yamada/+source/PropertyInsertionPlanner.m) reads from the initialization trace that placement uses. The planner first judges without it and reads it only when a dependent remains that the order could prove.
- An expression, a constructor argument, several occurrences, or an unknown value leaves the dependent to the candidate trial.
- The planner judges the final batch, including the automatic Modes that `setProperty` adds for edited `autoParameter` paths. Each round judges again from the request, and the plan is used only when a round reproduces the additions it assumed; otherwise every dependent is tried.

Before this, an Inspector `Units` change adds geometry literals measured on the Preview handle in the new units. Overlay gestures on non-pixel components work in pixels and convert back through the Preview mapping.

### Ordering of new settings

**Conditions to preserve**

- Inspector display order, value constraints, and effect dependencies are separate contracts. The loader rejects broken graph references and cycles after expanding variants, groups, and contexts.
- Setter access, product disposition, parent applicability, literal safety, source ownership, and full candidate validation each constrain insertion on their own.
- A creation statement that sets properties only through named arguments may get more named arguments only when ownership, writable direct properties, dependencies, and reference availability are proven. Positional or mixed initialization never implies that permission.
- Constructor arguments follow their own application policy; they are not assumed to behave like a sequence of assignments.
- Unknown statements bound insertion intervals. Adding a setting never moves existing code, and the effects of unknown calls belong to the user. Without a valid owned position, insertion is rejected.
- Insertions at the same offset are combined in stable dependency order.

**Details**

[`PropertyApplicationPlanner`](../+yamada/+model/PropertyApplicationPlanner.m) orders new settings by the catalog's `metadata.application.affectedPaths`. Each property lists the targets its write can change, with an `effect` for each:

| Effect | What the write does to the target |
| --- | --- |
| `setManualMode` | Selects the target's manual Mode |
| `setAutomaticValue` | Returns a target without a Mode to a runtime-derived value |
| `constrain` | Revalidates the target against the new domain |
| `convertUnits` | Converts the target to the new units |
| `reorient` | Swaps the target's dimensions |
| `deriveIfAutomatic` | Lets MATLAB derive the target again while it is automatic |
| `copyIfAutomatic` | Copies the writer's value while the target is automatic |
| `applyMode` | Makes the written Mode decide whether the target keeps its value |
| `applyModeInConstructor` | Like `applyMode`, but only for constructor arguments; assignments keep the value |
| `syncGeometry` | Rewrites another view of the same rectangle |
| `reference` | Re-resolves a component reference |
| `invalidate` (default) | Only makes the target's previous state unusable |

Ordering rules:

- A target of an effect in `PropertyApplicationPolicy.OrderingEffects`, or of a relation with `orderRequiredBy`, is written after its writer when both are new. Parsed source keeps its own order.
- `invalidate` gives no order. `deriveIfAutomatic` was measured to give the same state in either order. `applyMode` points against the order that `setManualMode` already gives a value/Mode pair.
- `orderRequiredBy: "documentation"` records an order that MATLAB documentation prescribes regardless of effect, such as `WindowStyle` before `Position`, or slider and gauge `MajorTickLabels` after `MajorTicks` and before `MajorTicksMode`.
- Ordering relations must not form cycles; other relations may. A relation to the writer itself adds no edge, and neither does one whose target the parent context suppresses.

[`PropertyApplicationPolicy.prerequisites`](../+yamada/+model/PropertyApplicationPolicy.m) is the single source of these edges for generation, insertion, dependent restatement, grid independence, and Preview update order. Code that implements one effect selects targets with `PropertyApplicationPolicy.effectTargets` instead of matching property names. Code that reuses states treats every relation as invalidation.

The effect kinds and `orderRequiredBy` sources are code vocabulary, not release data. [`resources/application-effects.json`](../resources/application-effects.json) defines them once; `PropertyApplicationPolicy` and the generation scripts (through `ApplicationPolicy.ps1`) read it, and `tests/verifyApplicationPolicy.ps1` checks that the ledger schema enums match. Changing it needs a MATLAB restart like a code change, so it is not part of the catalog fingerprint.

All registered factories document name-value construction for their writable properties, as the [constructor syntax review](../dev/component-data/R2026b/CONSTRUCTOR_SYNTAX_REVIEW.json) records, so there is no per-property constructor flag.

[`PropertyInsertionPlanner`](../+yamada/+source/PropertyInsertionPlanner.m) finds a proven interval for new settings while existing occurrences stay fixed:

- New components use assignments after construction; constructor-only components use name-value arguments.
- Without constructor permission, assignments go after their prerequisites and before relevant downstream setters.
- The default interval ends at the next unknown statement. Prerequisites may select a later interval, which ends at its own next unknown statement.

### Axes setting calls

**Conditions to preserve**

- A recognized call owns a replaceable value token only when the token comes from an argument or option, is on one line, belongs to that effect alone (or to effects owning disjoint `elements` of it), and the call's target is explicit.
- An element effect, such as `XLim` of `axis(ax, [x1 x2 y1 y2])`, is edited by rewriting the whole vector with its elements replaced. Changes in one batch combine into one replacement, which must still fit the argument kind.
- Implied effects, such as `XLimMode` of `xlim(ax, [0 1])`, and effects sharing their token with other paths, such as `XLimitMethod` of `axis(ax, "tight")`, are never rewritten. A change supersedes them with a new setting after the call.
- Effects of a call whose target is only inferred, including command syntax, carry the `implicitCall` syntax and are superseded the same way.
- Placement priority: replace an existing owned value in place; else a dependent path of a catalog `settingGroups` entry follows the method of its main path's last setting; else an `insertion` form comes before constructor arguments and assignments. Setting groups currently exist only for axes text objects.
- A dependent setting whose main path is a call joins the last certain call of that function that declares exactly one option for the path, then an earlier one. A new call that would restate the main value is not emitted.
- An `insertion` form has one argument, owns exactly one path, and implies only what an assignment of that path would. Forms that change other properties, such as `xticklabels`, `grid`, `xlim("tight")`, the `tickformat` functions, `title` with a subtitle, and every `axis` form, are never chosen for new settings.
- A `companionInsertion` form, such as `xlim(ax, "padded")`, is used only when every value it implies is requested in the same edit. It replaces the first such pending value and follows every setting those values supersede.
- Call insertions, option additions, and their Undo use the indexed literal path without reparsing or whole-source validation.

**Details**

[`AxesSettingFunctionCatalog`](../+yamada/+catalog/AxesSettingFunctionCatalog.m) loads each release's `axes-setting-functions.json` once per catalog root and indexes forms, insertion forms, and setting groups. [`AxesSettingPlacement`](../+yamada/+source/AxesSettingPlacement.m) holds the ownership rule and builds call text. [`AxesInspectorEdits`](../+yamada/+source/AxesInspectorEdits.m) applies the rules to the specialized text, ruler, and geographic rows; the insertion planner applies insertion forms to ordinary rows such as limits, ticks, scales, and `Box`.

**`axis` style keywords**

- The aspect-ratio forms own a pseudo path, `AxisStyle`, that holds their keyword token. It has no native property and is skipped in Preview.
- These forms are `composable`: a call listing several keywords records each keyword's effects in order. Every ordered pair of `equal`, `image`, `square`, `normal`, `vis3d`, `tight`, and `fill` matched the keywords applied one by one, for axes and UI axes in 2-D and 3-D, on R2023a through R2026b.
- `AxesInspectorProperties.axisKeywordState` derives the style row (the last keyword other than `vis3d`) and the `AxisVis3d` toggle (on while `vis3d` follows the last `normal`).
- Changing either row rewrites one call's keyword list in its quote style and swaps the call's recorded effects in one indexed transaction. A call left without keywords is removed.
- For a call without an explicit target, a style or `vis3d` change inserts a new explicit `axis` call; turning `vis3d` off restates the style after `normal`.
- The Inspector marks the keyword when a later setting of one of its paths, or of the paired value or Mode, follows the call.

**Text size and weight**

- Axes text sizes and weights have hidden Modes, so their parameters cannot select automatic text. `AxesInspectorProperties.automaticTexts` names the values that `TitleFontSizeMultiplier`, `LabelFontSizeMultiplier`, `TitleFontWeight`, and `SubtitleFontWeight` shape; such a parameter is read-only while every one of them is explicit.
- The resolver returns explicit text sizes to automatic (reason `automatic-text`) when the axes `FontSize` is set, and for the catalog `automaticPaths` of a call, such as a label's `FontSize` and, from R2024b, `FontWeight` for `xlabel`. An edit of such a size is written after every certain setting.

**Other rules**

- The ruler format editor uses its `companionInsertion` form while the implied tick label Mode is not known to be `auto`.
- Insertion after a statement without a terminator goes before its line break, because the scanner ends such a statement at the line.
- When a change needs the full model proof, the batch replaces the read-only entry with a pending value and records it for Undo.
- Each new or extended statement reports its event count to the execution index. Removing an option keeps the statement while another of its occurrences survives.

## Component Catalog

### Catalog capability queries

**Conditions to preserve**

- Variant selection prefers an exact creation-argument match, then the most specific prefix, then the unstyled default.
- `PropertyDefinition` never stores an instance value. Every consumer gets the effective property surface through `ComponentRegistry.getEffectiveProperties`.
- Catalog JSON is data, not executable configuration. The loader rejects unknown fields, broken references, duplicate ownership, invalid ordering, and unknown behavior identifiers.
- Code asks the registry about component capabilities instead of listing factory names:
  - `figureTool` marks `uicontextmenu`, `uimenu`, `uitoolbar`, `uipushtool`, and `uitoggletool`. yamada keeps their source but does not render them, edit them, or probe their defaults (`ComponentRegistry.isFigureTool`).
  - `childStateCoupling` (`uigridlayout`, `uibuttongroup`) makes an evaluation scope include the container's whole subtree.
  - `childTopologyCoupling` (`uigridlayout`, `uibuttongroup`, `uitabgroup`) rechecks the container when its children change, and keeps Preview from reusing children in place unless the container can show that reuse is safe (only Grid Layout children with literal cells).
  - `selectionMembers` (`uiradiobutton` and `uitogglebutton` in `uibuttongroup`) lists the children that share exclusive selection. A group holds members of one factory at a time, and each member must accept the group as its parent.
- Every catalog that sets `childStateCoupling` also sets `childTopologyCoupling`; `CatalogCouplingTest` checks this for committed catalogs.
- How scopes close and undetermined cases fall back stays in `EvaluationContext` and `ButtonSelectionPolicy`, not in the catalog.

**Details**

[`ComponentRegistry`](../+yamada/+model/ComponentRegistry.m) is the runtime query boundary. `ComponentRegistry.current()` returns the current catalog, which [`ComponentCatalogLoader`](../+yamada/+catalog/ComponentCatalogLoader.m) sets when it loads a packaged release catalog.

- Code reads `ComponentRegistry.current()` itself rather than taking a registry argument, so a new catalog check never adds a parameter to its callers.
- Each component resolves in the catalog of its own release. Only an unavailable component's own definition comes from its recorded release through `sourceDefinition`; everything else uses the current catalog.
- Open also reads the bundled surface catalog to recognize source variants and infer the source release range.
- Evaluation caches record the catalog they used and are not reused after it changes. `PreviewRenderer` keeps the catalog it was constructed with, so code that changes the current catalog must construct a new renderer. Only development and tests change it after startup.

The schema-version 2 manifest references component variants, property groups, category-order profiles, Inspector composite-row templates, and direct-parent context rules.

- `ComponentDefinition` describes one factory variant: creation arguments, declared type, allowed parents, palette data, Preview outline, and resize constraints.
- `PropertyDefinition` describes one property capability: path, default, editability, category and order, value schema, style scope, Preview and reset policies, audit disposition, and symbolic editor and validator IDs.
- `ParentContextRule` composes the effective surface from the component and its direct parent. For example, a Grid Layout parent removes absolute `Position` and adds `Layout.Row` and `Layout.Column`.
- `PropertyBehaviorRegistry` holds the allowlists that map symbolic IDs to project-owned MATLAB code.

### Ledger validation and review evidence

**Conditions to preserve**

- The development pipeline validates every complete component document against the release schema before writing outputs. Application graph, source evidence, and grouping parity checks stay separate.
- Accepted MATLAB classes stay JSON arrays even for one class; their order has no meaning.
- Passing the schema does not mean a property's setter effects were audited.
- Native setter access and product disposition are separate catalog facts.
- The setter-access review applicator validates all observations before writing, rejects duplicate targets and conflicts with documented read-only access, and carries runtime access through grouping and promotion. Detailed `runtimeObservations` stay development evidence.

**Details**

`Assert-ComponentLedgerSchema` in `dev/component-data/ComponentLedger.ps1` runs before policy application, grouping, design, and promotion. The review applicator can record release-specific `setterAccess` evidence without completing an effect review. For example, Checkbox Tree `Position` is writable, `InnerPosition` is writable but omitted from the Inspector, and `OuterPosition` has a restricted setter.

### Catalog release selection

**Conditions to preserve**

- Each catalog lives in a release-named folder under `resources/component-catalog`. The loader selects the newest release not newer than the running MATLAB, so a newer MATLAB uses an older catalog until its own exists. A release older than every catalog is rejected.
- Each manifest names its release, and every property-group and Inspector-row file must name the same release.

**Details**

`ComponentCatalogLoader.load` runs when yamada starts and on the first use of `ComponentRegistry.current()`. It selects the release projection before validating its files.

### Catalog load reuse

**Conditions to preserve**

- The loader reuses a validated catalog only when the fingerprint of the whole catalog folder is unchanged. Any edited, added, or unreadable file forces full validation, and a failed load is never remembered.
- Loads of unchanged files return one shared registry. Only the loader constructs, changes, or deletes a registry.
- `load(release)` makes a catalog current. `loadReference(reference)` reads one without making it current: a release name is fingerprinted only on its first load in a session, and a folder path on every call.
- A registry carries its axes setting call forms; lookups read them from the current catalog and need no cache of their own.
- A registry never changes after loading, so it has no revision. A result reused across catalog changes records the registry handle it used and is reused only for the same handle (`==`).
- Revision tokens and cache keys that hold handles are compared with `yamada.model.RevisionToken.isSame`, never `isequal` or `isequaln`, which treat distinct handles with equal contents as equal.

**Details**

Successful loads are remembered in memory, one per catalog folder, keyed by a SHA-256 fingerprint of every file's path and bytes. Nothing is written to disk. Because the current catalog and release references skip the fingerprint after their first load, a catalog edited during a session takes effect after `clear classes` or a restart.

## New and Open Workflows

### New documents

**Conditions to preserve**

- `NewAppFactory.createEmpty` creates a `DocumentModel` with one generated root `uifigure`.
- The editor creates documents with `NewAppFactory.create`, which also publishes the initial generated source. `createEmpty` returns an unpublished model for callers that add components before the first source is generated.

**Details**

Palette insertion asks the registry for the selected variant and allowed parent, fills required creation arguments and layout defaults, and records the insertion in history.

### Opened documents

**Conditions to preserve**

- Open and Reload require valid UTF-8, detect the line-ending convention, and keep the exact decoded text.
- A file opens only when MATLAB would accept it. Any `codeIssues` issue of severity `error` refuses the file with one `matlab-syntax-error` diagnostic per issue, and no model is built. So yamada never edits source that MATLAB rejects.
- The supported app directly inherits from `handle` and owns one `uifigure`. Zero or several recognized roots produce diagnostics. AppBase input has no conversion path. That other components descend from the figure is a user precondition, not a separate check.
- Callback values, expressions, unsupported statements, and uncertain regions are kept as source-backed data or `UnknownSourceRegion` records.
- Constructor tracing follows ordinary same-class calls only. Parsing never uses `eval` and never constructs the application.
- Each kind of source reading belongs to one class:
  - [`MatlabLexicalScanner`](../external/omal/+omal/MatlabLexicalScanner.m) alone decides quoted text, transposes, escaped quotes, and bracket pairs.
  - [`SourceBlocks`](../external/omal/+omal/SourceBlocks.m) alone reads block nesting, names, and attribute lists; [`ClassSourceLayout`](../+yamada/+source/ClassSourceLayout.m) alone interprets them as class members.
  - [`PropertyDeclarationSyntax`](../external/omal/+omal/PropertyDeclarationSyntax.m) alone reads one property declaration.
  - [`ClassDeclaration`](../+yamada/+source/ClassDeclaration.m) alone decides which class declaration is supported and where its name stands, for opening a file and for renaming its class.
- A class whose layout is not valid is refused with a `method-layout-unresolved` diagnostic, so readers of a maintained layout can assert `Layout.Valid`.
- Open and Reload must publish the source and complete the [analysis results](#analysis-results-at-an-edit-boundary) before the editor adopts the document.

**Details**

Open calls `parseFile`, which reads the file once and passes the bytes to `parseBytes`. If the read fails, `parseFile` returns only a `read-failed` diagnostic. Reload calls `parseBytes` directly with the bytes it already read.

`parseBytes` copies the bytes under the original file name into a new temporary folder and runs `codeIssues` there with the factory configuration. The check sees exactly the parsed bytes and reports a mismatch between the class and file names as MATLAB does.

After `parseText` returns, `parseBytes` adds the load findings. If there are no error diagnostics, it calls `DocumentModel.initializeSource` to publish the document for either entry point.

Open and Reload keep the current document when loading fails. A candidate refused with diagnostics is reported through `DocumentLifecycleService.reportLoadFailure`. An exception raised before a candidate exists, as when Reload cannot read its file, is reported in the status line.

The parser recognizes the supported handle-class subset:

- class inheritance;
- component property declarations;
- direct registered factory calls;
- parent relationships; and
- direct component property assignments with supported literals.

A constructor try/catch that only deletes the app object and rethrows is traced on its successful path; other guarded initialization stays uncertain.

**Class layout**

- `Layout.Valid` means yamada knows every method range. When it is false, `Layout.Unresolved` names the deciding statement: an `end` without a block, an unreadable function header, or a block left open. MATLAB accepts some such sources, such as `!echo (`.
- A `properties` statement opens a block only directly inside `classdef`, so `properties(app)` in a method is a call. A block counts only when its `end` is found.
- Accessor names are read across spaces and continuations around the dot (`get . Value`). `function[out]=name(app)` is accepted as MATLAB accepts it.
- Block attributes are read without evaluation: no list, `Name`, `~Name`, `Name = true`, and `Name = false`, separated at top-level commas. A `Constant` or `Dependent` block, or one with an attribute that needs evaluation, is not assignable.
- The property block list comes only from whole-source analysis and is not stored in `SourceAnalysis.Layout`.

**Property declarations**

- A declaration is a name, then an optional size, class, validators, and default, none of them evaluated.
- Declaration collection, reserved-name checks, declaration renames, and recovery after Undo all use this reader.
- Every declaration of every class-level block reserves its name, including `A, B`, `C; D`, `Constant` blocks, and declarations with defaults.
- A component binds only to a declaration without a default in an assignable block, and only when the name is declared once in the class.
- A declaration may omit the class. The record then takes `DeclaredType` from the factory's catalog definition, and the name-only declaration is kept through renames, Save, and Undo.

### Statement scanning

**Conditions to preserve**

- Source is read with the bundled [omal](../external/omal/README.md) library, which owns statement boundaries, command syntax, control headers, tokens, block tracking, and the literal subset. Its [architecture](../external/omal/doc/ARCHITECTURE.md) states those rules.
- Readers of yamada's statement forms are small grammars over omal tokens and never rescan characters. No reader builds a syntax tree or interprets arbitrary MATLAB.
- A statement with an unmatched bracket is rejected by its reader and kept as source text. Valid MATLAB can contain one, such as `disp a(b`, so it is not a reason to refuse the file.

**Details**

- A reader of a statement uses `SourceStatement.tokens`, so command arguments arrive as `command-argument` tokens and are never read as names or calls. `tokenizeText` reads expressions and argument lists taken from source.
- An attached command, such as `if(true)disp a(b`, is a syntax error and is refused at load.
- `SourceAnalysis.rescanStatements` rereads the window around each edit with omal: the edited statements and one complete neighbor on each side. Editor projections and literal edits both use it; yamada chooses the windows and joins the result with the unchanged statements.
- A window starting at an attached statement moves back to its header, repeatedly for nested bodies. Editor edits insert or remove whole statements, so the window's end never needs extending.
- Indentation depends on the prefix of the first physical line. The insertion anchor depends on the suffix of the last line, including any trailing comment. A statement keeps these facts only when the edit leaves its text and both line boundaries intact.
- `InitializationSourceAnalyzer.isLiteralDataCall` parses each top-level argument of an allowlisted data call alone with `MatlabLiteralParser`, so `double(3 -2)` holds a subtraction and is not literal.

**Updating the library.** omal is vendored from [its own repository](https://github.com/NOBUTOKA/omal) at a released tag; make changes there. Update it with `git subtree pull --prefix=external/omal --squash https://github.com/NOBUTOKA/omal.git <tag>` and keep the subtree merge commits. The Toolbox input list includes its runtime files and license, and `resources/third-party.json` holds its entry for the About dialog.

### Source loading progress

**Conditions to preserve**

- Whole-source parsing in a visible editor uses one progress dialog, closed on success or error. Nested parses reuse it.
- Model-only callers, hidden figures, and partial fragment scans do not show a dialog.

**Details**

`AppSourceParser.parseText` is the shared whole-source entry and creates no UI. Each editor owns one `SourceParseProgress`, which shows an indeterminate `uiprogressdlg` while the editor is visible:

- `Loading source...` for Open and Reload, and `Validating source...` for the Save checkpoint, around parses the editor starts itself.
- Parses a document runs for its own commands go through `DocumentModel.parseSource` and are announced on its `SourceParseNotice`. Candidates and shadow copies share their origin's notice, and the editor follows the notice of the document it displays.

### Reload and external changes

**Conditions to preserve**

- Each candidate document comes from one read of its file. Its text, line endings, byte order mark notice, syntax check, and findings all describe those bytes, which the file may no longer hold when the document is shown.
- Neither Open nor Reload watches the file while it parses. A later change of the text is found by the comparison on window activation.
- Reload reads its target once and then resolves unsaved changes through `DocumentLifecycleService`. Discard and Save As parse the bytes already read.
- Save during a reload first reads the target again and stops when it changed during the question, so an external edit is not overwritten. After the save, Reload reads the target again and parses the new bytes.
- Open parses the chosen file before it asks about unsaved changes, so an unusable file raises no question. When the answer saves the document, Open reads the file again, because the save may have written that file. It never compares paths to decide. If the second read fails, the saved document stays open.
- The reload target stays the original file, even if conflict handling saved local edits elsewhere.
- A separate saved-source snapshot records the last successful Open, Reload, or Save. `OriginalText` is the comparison image of the opened file; `CurrentText` owns current editing positions.
- All reload entry points share one reentrancy guard. Read failures leave the document untouched, and a separate guard prevents reentry from dialogs.
- On window activation, a file that differs from the saved-source snapshot offers Reload or Cancel. Local saves do not trigger the prompt.
- Cancel keeps edits and remembers the dismissed text; later activations prompt only for a different revision. Successful New, Open, Reload, and Save clear the dismissal; failures keep it. Manual Reload ignores it, and a failed Reload is not recorded as a dismissal.

**Details**

MATLAB exposes window activation only through `FigureActivated`, an undocumented figure event. Its use is confined to the shell listener.

### Release-unavailable source

**Conditions to preserve**

- A source variant unavailable in the running release keeps its identity, hierarchy, settings, and spans as a read-only node.
- Properties and enum values excluded by the selected release stay source settings. They are not written to native Preview and do not produce generic unsupported-property diagnostics.
- Delete and Cut remove the source ranges owned by the subtree, including unavailable descendants and their callback registrations. Callback methods stay. A surviving parent's owned child reference is repaired in the same edit.
- Moving a container keeps its unavailable descendants and their parent relationships.
- Moving an unavailable component itself checks the destination with its source catalog. A move within its parent needs owned, explicit placement literals and patches only their values.
- `SubtreePlacementPlanner` refuses to move or paste a component outside its parent when only that parent makes it unavailable, because its availability, and with it every check of the component, would change.
- Paste resolves each component in its own release's catalog. An unavailable component uses its recorded catalog only for its own definition; available components, the destination, generation, and Preview use the running catalog.
- Availability never implies release-specific setter interactions; source changes still pass the ownership and transaction checks.
- Open and Reload intersect the catalog availability ranges of recognized variants and explicit properties; missing bounds stay open. A running release outside the range, or conflicting bounds, produces a range diagnostic reported before all others. The range reflects observed features, not a compatibility proof.

**Details**

A runtime catalog uses the bundled surface catalog to identify a variant absent from its release. Descendants of an unavailable container stay in the hierarchy, and Preview draws the subtree as one editor-owned label at its certain literal placement. Copies of such components are source-backed like every other copy. The inferred range is kept as document metadata, and revalidation reports its diagnostic first, also after edits.

## Property Resolution and Geometry

### Effective values and effect status

**Conditions to preserve**

- Each property's effect status is `independent`, `modeled`, `unsupported`, or `unknown`, separate from constructor syntax and product editability. Older catalogs default to `unknown`.
- Every catalog property declares `application` with an `effectStatus`, so an unreviewed write says `"unknown"`. `valuePolicy: none` alone never grants independence.
- An unknown status does not disable editing or invalidate other states for certain literal writes. Product access, value validation, and source ownership are separate gates.
- Unsupported writes and source-uncertain unknown writes invalidate their declared paths, or all states of the component when `affectedPaths` is `"all"`. An unknown or unsupported policy without `affectedPaths` means `"all"`; an empty list affects nothing.
- Unexpanded initialization, a nonempty constructor `CreateFcn`, uncataloged setters, and unsupported `Parent`/`Children` writes remove document-level guarantees while keeping the source. Later setters do not erase these upstream effects.
- A later reviewed independent setter can restore its own stored value. Unknown explicit calls stay bounded; only allowlisted data constructors with inert literal arguments pass the execution barrier.
- On/off states are read only through [`OnOffState`](../+yamada/+model/OnOffState.m), given the [`OnOffForm`](../+yamada/+model/OnOffForm.m) forms the place accepts: every form for assignments and name-value arguments, and the catalog's `onOffForms` for an axes function argument. No form implies another.
- An edited on/off state keeps the logical, numeric, or enumeration form of the value it replaces, and is written as `"on"` or `"off"` otherwise.

**Details**

For an unknown property, the resolver projects stored inputs and catalog defaults and keeps `PropertyState.EffectStatus == "unknown"`. `IsKnown` is a model result, not evidence of reviewed independence. Untouched Inspector values may use the editor-owned default fixture without adding source settings. Hierarchy writes can affect sibling components, so a local unknown state is not enough to prove safety.

### Position geometry

**Conditions to preserve**

- Position policies never compute aliases that depend on decoration. Request comparison tolerates only floating-point roundoff.
- Preview rendering and both resize paths use the same geometry rules. Existing occurrences are still edited at their own value spans, and Paste checks root placement against the same size constraints.
- An unknown alias invalidates its group until a later certain literal restores it. Grid-managed aliases stay unknown with a layout reason. Unknown geometry produces a diagnostic instead of using an earlier value.
- The alias family does not describe decorated sliders, knobs, containers, or axes. Original constructor arguments and ownership stay unchanged.
- A written alias must decide the rectangle: its last setting must be the one that the effective value comes from. Equal values do not prove this, because a later alias of the same value would override the next edit.

**Details**

- `PositionGeometry` owns rectangle normalization, linked fields, fixed slider thickness, and resize anchors.
- `switchPosition` and `semicircularPosition` use Orientation-aware ratios and replay the native size swap in actual setter order, including constructor arguments. `linearPosition` keeps independent dimensions while replaying the swap; its resize capability is `free`.
- `positionAlias` and `squarePositionAlias` cover 14 reviewed simple controls. `PositionAliasPolicy` carries a public setter's value and setting identity across the shared getters without changing their inputs. A lamp uses its smaller size for both dimensions.
- [`PositionAliasPlacement`](../+yamada/+source/PositionAliasPlacement.m) chooses the place of a written alias from the component's source settings and the analysis of the unedited source. The *decider* is the last alias setting in execution order. The plan tries no candidate and changes nothing. A property edit and a move to another parent share it:

  | Last setting of the written path | Action |
  | --- | --- |
  | It is the decider | Replace its value in place. |
  | It precedes the decider | Move its statement right after the decider, with the new value. |
  | None, but another alias is the decider | Add a setting right after the decider. |
  | None, and no alias is set | Use the ordinary insertion rules. |

- A statement moves only when it is an owned literal assignment that sets nothing else, it and the decider are assignments of the same initializer, and both certainly run exactly once in straight-line code. The decider's value may be an expression.
- When other code follows the decider on its line, the moved statement must also end with a semicolon or comma and have no trailing comment. The plan reads this from the scanned statement, never from the last character of its text, which can belong to a comment.
- When the decider is a named argument, a property edit can add `Position` as the next named argument. A move always adds an assignment, right after the creation statement.
- Without a proven place, a property edit is rejected. A move instead relocates the initialization and writes `Position` after the retained aliases, and is rejected only when that relocation is unsafe.
- Moving a statement does not consider the expressions between the two places, which may then read another `Position`. The setting keeps its identity.
- The published result is checked against the decider rule. A failure restores the document; no other place is tried.
- Preview drops skipped named arguments before calling native factories and applies known alias geometry once through `Position`. Named `ImageSource` values use the asset adapter after construction.

### Grid track state

**Conditions to preserve**

- Unknown placement affects the matching track state; later certain literals can restore it.
- Pixel geometry and `fit` measurements are outside the track state policy, even for logically independent font or text settings.
- `PropertyState.ValuePolicy` limits normalized track comparison to this family; a table's `ColumnWidth` keeps its own comparison.
- The shared resolver exposes final tracks and implicit placements without adding source occurrences.
- Pending changes keep their actual initialization position and account for effects on other grid members. Grid batches verify requested tracks and placements before committing one history record, so shrinking an occupied track cannot silently change the requested size.

**Details**

`gridTracks` selects `GridLayoutStatePolicy`. The parser records an initialization sequence and certainty for each creation, including calls without named properties. The policy merges these events with track and child placement writes:

- it keeps requested track baselines, pads occupied rows and columns with `1x`, and releases that padding when children move out;
- default placement follows the last occupied cell in row-major order; and
- a positional grid size comes before named track overrides.

Preview, the grid overlay, and track actions use the same effective values. History stores a track list as one scalar field, so a list change is one Undo step.

### Button group selection

**Conditions to preserve**

- Source occurrences stay intact. New-component generation writes selection assignments after the siblings exist; Paste keeps copied statements in their order.
- Copy keeps the children's own selection statements rather than computing selection values. Mixed radio/toggle groups and unresolved handles are not generalized.

**Details**

`ButtonSelectionPolicy` replays the parent's `SelectedObject` references, sibling creation, and `Value` events. Preview selects the resolved child after drawing all siblings.

### Ancestor geometry

**Conditions to preserve**

- `AncestorGeometryPolicy` invalidates child geometry after a later ancestor position write, unless the ancestor's `AutoResizeChildren` was explicitly off. It does not compute native reflow.
- Pending ancestor changes use the same complete emitted candidate as other cross-component policies. A later ancestor setter in a different unresolved insertion context causes refusal; existing settings are not moved to make room.

**Details**

New subtree creation shares an execution-order anchor with grid event replay.

### Value modes and automatic followers

**Conditions to preserve**

- `PropertyStateResolver` keeps original explicit values, requested replacements, and effective values separate.
- The explicit values of a component follow the order in which its settings first name their paths, after an edit as after a parse. `ComponentRecord.synchronizeSourceSettings` keeps that order.
- In new initialization, a requested final Mode is written after its value. Parsed settings keep their order and token ownership.
- Copy keeps automatic-mode inputs and Mode statements without claiming a computed value.
- The `valueMode` rule does not extend to color modes, width followers, camera properties, or unreviewed geographic behavior.
- Held defaults carry the Mode occurrence that decides them without becoming source writes. The insertion planner keeps existing manual hold points before new upstream settings.
- Paste keeps the order of explicit width and Mode setters; the copy derives implicit widths from its retained inputs.

**Details**

**Value/Mode pairs.** Reviewed pairs, such as axes font, tick, limit, map, and slider tick pairs, are relations, not value policies. The value declares `setManualMode` on its Mode; the Mode declares `applyMode` on the value when returning to auto makes the value runtime-derived. An automatic or unevaluated Mode then makes the value unknown. `PropertyApplicationPolicy.modeEffect` reads which relation a pair declares.

**Aspect ratios.** `DataAspectRatio` and `PlotBoxAspectRatio` of axes and UI axes are `valueMode` pairs. With a manual `DataAspectRatio` and two or more manual limits, MATLAB replaces a manual `PlotBoxAspectRatio` while its Mode stays manual (verified on R2023a through R2026b, axes and UI axes, 2-D and 3-D). The resolver keeps the requested value, and `AspectRatioOverride` marks the row instead of refusing the setting.

**Width followers.** A width declares `copyIfAutomatic` on each width that copies it, such as `LineWidth` on `GridLineWidth` and `GridLineWidth` on `MinorGridLineWidth`. A follower's automatic value is its source's value. `PropertyApplicationPolicy.copyRelations` returns pairs with sources first, so constructor arguments finish the copies in that order. `axisWidth` resolves the chain using audited defaults and manual holds. Constructor arguments set values before followers synchronize; assignments update followers at each setter.

**Colors and alphas.** A reviewed color or alpha whose stored value survives returning to auto declares no relation from its Mode.

- From R2025a, UIAxes colors and alphas declare `applyModeInConstructor`: only constructor arguments that restore auto after the value make it runtime-derived, while assignments keep it.
- From R2026a, axis colors declare `applyMode` because returning to auto replaces them in both forms.
- Release overrides for these differences change the Mode's `affectedPaths`.

**Auto parameters.** `autoParameter` marks a setting, such as `XLimitMethod`, that only shapes the automatic value of its one `affectedPaths` entry. A batch that edits it also requests that value's Mode as `auto`, unless the batch sets the Mode or it is already known to be automatic.

### Copied and moved geometry

**Conditions to preserve**

- Copy keeps the original `Position` alias statements and records the root position resolved in its original context. Paste places the root from that position, or from supplied measured geometry, and checks the change against native size constraints first.
- A move keeps the original alias statements, reparses the generated output, and checks each requested placement before committing. A `Position` is written after every kept alias, as [Position geometry](#position-geometry) defines.
- Native-verified zero sizes are valid for these alias families in validation and placement. Other families keep their size constraints.

**Details**

When a grid child moves to an absolute parent, Paste uses the supplied measured geometry.

## Property Inspector

### Defaults and Inspector rows

**Conditions to preserve**

- [`DefaultValueProvider`](../+yamada/+ui/+inspector/DefaultValueProvider.m) resolves implicit values without changing the document and never constructs the application being edited.
- Composite rows change only presentation; each property's contract stays independent.
- Source assignments outside the effective catalog surface are shown as read-only rows instead of being dropped.
- A value/Mode row shows the stored literal, takes Auto from the effective Mode, and commits through the batch route.
- Turning Auto off without a stored value also commits the value read from the Preview handle, placed before the Mode setting. The value editor stays locked until that commit is accepted.
- A Mode setting that comes before its value setting makes the Auto button read-only rather than moving source.

**Details**

The Inspector starts from `DocumentModel.getEffectivePropertyStates`, which joins catalog definitions with instance entries. [`InspectorSurfaceBuilder`](../+yamada/+ui/+inspector/InspectorSurfaceBuilder.m) turns property states into singleton or composite rows.

`DefaultValueProvider` uses catalog or class metadata first. When needed, it constructs one hidden, editor-owned fixture for the allowlisted factory and parent context, cached by release and catalog surface.

`RowHeight` and `ColumnWidth` have the `gridTrackList` capability and are edited on the canvas, not in the Inspector. The Grid Layout Inspector keeps `RowSpacing`, `ColumnSpacing`, `Padding`, `BackgroundColor`, `Visible`, and `Scrollable`; a child's Inspector keeps `Layout.Row` and `Layout.Column`.

### Position editing

**Conditions to preserve**

- Factory binding, draft capture, and stale-callback guards stay in the existing Inspector infrastructure.

**Details**

`PositionEditor` is one panel in the Inspector row with four numeric fields (X, Y, W, H) and two link labels. It derives constraints from the property policy and the related `Orientation`, sets tooltips on fixed fields, updates linked sizes locally, and sends one complete `Position` vector. Vertical sliders show fixed-width handles. See also [Position geometry](#position-geometry).

### Property transactions

**Conditions to preserve**

- Editors never change records themselves; every change goes through `PropertyTransaction` to `DocumentModel`.
- A batch that changes values is one history record and updates the affected views. A rejected request commits nothing.
- A requested value equal to the known effective value is not an edit: it adds no setting or history step. A value in a different representation, such as a cell instead of a character vector, still commits.
- A row whose value MATLAB defines but yamada could not read is read-only, with the reason as its tooltip. This indicates a catalog or probe defect. A value unknown because other settings may change it stays editable.

**Details**

A `PropertyTransaction` reconciles dependent values such as `Items`, `ItemsData`, and `Value`, validates with `PropertyBatchValidator`, and submits to `DocumentModel.commitPropertyChanges`. That entry restates dependents, applies the batch, and validates the commit in one `SetProperties` transaction. Validation warnings become diagnostics and do not reject the edit. Values the editor reads from the Safe Preview, such as geometry for a `Units` change, are measured before the commit, and the target is checked again after measuring. `inspectorValuesCommitted` drops unchanged values before validation. `CatalogDefaultProbeTest` requires the default probe to read every editable property outside the figure tools.

[`PropertyEditorFactory`](../+yamada/+ui/+inspector/PropertyEditorFactory.m) maps an allowlisted editor ID to a native control or dialog.

[`InspectorView.reveal`](../+yamada/+ui/+inspector/InspectorView.m) centers a row by moving an empty label, a direct child of the scroll host, over the row padded to the viewport height, and scrolling to that label.

- Numeric `scroll(container, x, y)` is not used: on R2024a and R2024b the client never receives it. From R2024a the client resolves scroll targets only among the host's direct children, so the nested row cannot be the target. Verified on R2023a, R2024a, R2024b, and R2025a.
- On R2023a and R2023b, a repeated reveal of the same row would not move the view after the user scrolled, because the client keeps the last location sent. When the location equals the previous reveal, `reveal` nudges it by one pixel through numeric `scroll`, gated by `isMATLABReleaseOlderThan("R2024a")`. Verified on R2023a and R2023b.

## Editing and View Synchronization

**Conditions to preserve**

- The editor uses stable component IDs for hierarchy selection and Preview mapping. Views follow the accepted model change and never rebuild document state from UI handles.
- Insertion eligibility comes from catalog metadata and the selected or nearest eligible parent.
- Deletion is explicit for any non-root component and removes only owned source ranges. References in user-written code do not block it.
- `GridChildPlacementPlanner` accepts only an editable literal placement of a direct child, rejects new overlaps and out-of-range targets, and returns one change set for `DocumentModel.applyGridLayoutEdit`.
- The model owns source-coordinate geometry. The editor converts between the Preview scale and source pixels and applies the catalog's resize constraint before committing.
- One editor operation runs at a time. An edit or a New, Open, Save, Save As, Reload, or Close holds the editor claim from its first check through its last view update. A command that arrives meanwhile is refused with a status message. A Close is the exception: it runs after the operation finishes. An edit shows a progress dialog while it holds the claim; file operations show their own dialogs. The progress shows over the window whose callback started the edit, as `gcbf` reports it, so a modal dialog's edit blocks that dialog. An edit started outside a window callback shows it over the editor. A modal property dialog also ignores Apply and close requests until the commit returns.
- A failed view update after a committed edit does not undo or repeat the edit. The status reports the failure, and every view is rebuilt once.

**Details**

After an accepted command, `yamada` updates the affected hierarchy, palette, diagnostics, Safe Preview, Inspector, and command state.

MATLAB runs callbacks one at a time, but a `drawnow` in a view update, or a dialog that waits for the user, dispatches queued input inside the running callback. The editor claim, taken by `beginOperation` in `yamada`, keeps such input from acting on a partly updated editor. It complements the model's `EditTransaction`, which protects only the document. Each command claims once at its outermost handler and calls unclaimed bodies, such as `deleteComponent` and `reloadSource`, from there. The deferred-layout timer skips its poll while an operation runs, because that operation refreshes the Preview itself.

Absolute canvas gestures keep a temporary rectangle in editor state and commit one `Position` change on release. A Grid Layout child instead uses the grid overlay: HTML owns the cell-snapped draft, and release sends a proposed move or span for MATLAB to validate.

## Subtree Editing

Copy, Cut, Paste, Delete, and Move act on a component and its descendants.

### Subtree transactions

**Conditions to preserve**

- Structural edits change only owned source and record history only after the edited document is validated.
- Paste and Move plan placement against the live destination. Delete and Cut take removal ranges from existing bindings. Delete, Cut, and a Move to another parent repair the owned selection of the parent that loses the child in the same transaction.
- Insert, Paste, Delete, and Cut change the live membership first and then rebase, bind, and check it there against the accepted state, without a cloned candidate. A failed check rejects the command, and `EditTransaction` restores the document; the command is not retried on another route. Move keeps the cloned candidate.
- Delete and Cut plan the parent repair and the removal as one patch on the source before the edit. The repaired parent is a changed owner: its edited statements keep their owner, kind, and execution events, and it is checked with the removed components. Undo and Redo replay that patch.
- Delete and Cut prepare their own Undo on the edited document, as history replay prepares it, before recording the edit. A deletion whose inverse patch would not bind and validate is rejected, so no recorded deletion fails only when it is undone.
- Before a deletion changes anything, it records the document as a `RestoreRecord`. Its prepared Undo must give that document back: after rebinding, the source, component order, hierarchy, settings with their whole recorded identity, and explicit values; after classification and validation, the findings, unsupported regions, and initialization trace. A difference rejects the deletion, naming the first field that differs.
- A move that repairs a selection makes the same comparison with its own Undo, prepared as `applyRecordedHistory` replays it, and always classifies and validates that candidate. It matches components by ID, because the history step records their order. A move that repairs no selection skips this check.
- When the recorded document held a complete validation without errors, a deletion's prepared Undo that passes the rebind comparison needs no classification or validation, because both read only the source, its initialization trace, the catalog, and the compared values. That preflight rebinds a candidate that inherits no evaluation states, and never classifies, validates, or publishes it. With Shadow verification on, the preflight classifies and validates a full candidate as well.
- The initialization trace records for each visit whether its method goes on past the statement and how certainly, apart from the certainty of the visit itself. A statement the patch adds runs as certainly as the frame state its anchor leaves and only where its own block is straight-line, so Undo restores an assignment inside a conditional block as uncertain and a creation after a closed block as certain. An anchor that ends its method, or that runs other than once, places the statement by a trace of the edited source instead.
- An added axes call needs an explicit target among the inserted components, except when history restores an implicit call: exactly one restored record must hold `implicitCall` settings at that statement, and classification then requires the inferred target to bind them. A new copy still needs an explicit target.
- A changed owner's settings are read again from the edited source before that source is published. Each keeps the identity of the setting whose statement the patch carries to its own. Undo restores the owner's settings recorded with the edit. A preserved region on an edited statement takes that statement's edited text.
- History restores the records of a subtree with the settings they recorded. Each rebound setting takes the identity of the one recorded occurrence of its path and method at its own statement, told apart by its value range when the statement sets the path twice, and every recorded occurrence must return; otherwise the restore is rejected. A new Insert or Paste issues new identities, and its Redo restores those.
- A rebound component applies its settings in initialization order, as a parse records them, and reads an assignment outside its direct-parent property surface as read-only, by the rule the classifier applies (`SourceClassifier.isEditableAssignment`).
- A statement the patch adds normally runs after the visit of the statement it is inserted before. When that statement has no single visit, as when the edit emptied the method the insertion returns to, the trace of the edited statements places the addition, and the surviving visits must keep their order.
- A retargeted name lies inside a statement of the parent, and lexical statement splitting keeps that statement apart from every removed one, so a repair never overlaps a removal.
- A candidate never shares mutable component handles with the live document. It reads the accepted evaluation state only through the read-only `EvaluationBaseline` and owns its own `EvaluationContext`. It shares the published `SourceAnalysis` and the registry, and a published analysis rejects changes to its cached execution events.
- Only an edit whose patched source binds and validates produces a history record, clipboard update, and selection change. A failure changes nothing: document, diagnostics, source, history, clipboard, and selection stay as they were.
- Commands recheck the current document even when availability was computed earlier.

**Details**

| Owner | Responsibility |
| --- | --- |
| [`SubtreeSnapshot`](../+yamada/+model/SubtreeSnapshot.m) | Capture independent values parent-first; reject missing components, cycles, and repeated children |
| [`SubtreePlacementPlanner`](../+yamada/+model/SubtreePlacementPlanner.m) | Check construction style and destination; plan root placement in absolute and Grid parents |
| [`SubtreeReferencePolicy`](../+yamada/+model/SubtreeReferencePolicy.m) | Check static component references without evaluation |
| `SubtreeSourceEdits` / `SubtreeReparentSourceEdits` | Remove or relocate owned declarations and initialization, keeping other source |
| [`SubtreeEdit`](../+yamada/+model/+operation/SubtreeEdit.m) | Coordinate subtree capture, deletion, placement, insertion, and reparenting, check the edited document or its full candidate, and prepare the corresponding history entry |
| `DocumentModel` | Apply membership, hierarchy, and ordering changes, publish source, and record the edit in history |
| [`ComponentClipboard`](../+yamada/+model/ComponentClipboard.m) | Hold the copied or cut subtree, updated only after Copy or Cut succeeds, and track repeated pastes |
| `yamada`, Hierarchy, HTML overlay | Resolve command targets, show availability, and refresh views after success |

### Clipboard identity and lifetime

**Conditions to preserve**

- Move keeps IDs. Paste allocates new IDs and unique member names before remapping internal references. Copy names use a `Copy` suffix; Cut keeps names unless they collide.
- Paste is one transaction, not an insertion followed by a move. Undo/Redo restores IDs, order, properties, and source, but never rewinds the clipboard.
- Copy leaves the document and history unchanged. Cut puts its snapshot on the clipboard only after the deletion succeeds. Paste keeps the snapshot for reuse.
- The clipboard belongs to the editor window. New, Open, and Reload keep it, and pasting into another document follows the same rules.

**Details**

The snapshot holds independent record data and the owned initialization fragments in execution order, with relative ranges for the tokens Paste may rewrite. It keeps no reference to its source document, and the registry is shared by the window, so Paste needs no document check.

- Copy, Cut, and Delete use the same non-root selection rule. Paste checks clipboard and selection for availability, and resolves destination, free space, and names when run.
- Copy reads the committed source. Every editor command publishes its source through `publishCurrentSource`, so ordinary edits are always in the text Copy reads.
- Copy fails before the clipboard changes, and Cut before deleting, when there is no current source or a record has no owned creation span. Paste rejects a snapshot without fragments.
- Deletion removes owned declaration and initialization spans. The ledger's `metadata.referencesDirectChild` becomes `ComponentDefinition.ReferencesDirectChild`, and at commit the surviving parent's owned selection is retargeted or removed in the same history entry.

### Subtree placement

**Conditions to preserve**

- A drop validates only the requested destination through the model transaction. A rejected drop changes nothing.
- Paste searches from its target toward the nearest compatible ancestor and keeps its free-cell policy. Move uses the chosen destination without substituting an ancestor.
- `SubtreePlacementPlanner` changes only the root's parent-dependent placement and keeps internal layouts. A move into a grid may overlap and trims the span to the tracks left from the drop cell; it neither searches for free cells nor adds tracks.
- Conversion to absolute placement needs known model geometry or verified Preview measurements fixed in the plan. Unresolved placement is rejected, never silently dropped.

**Details**

- Destination-grid occupancy reads one hierarchy capture for the exact document and catalog, instead of capturing each child's subtree. If the whole capture cannot be proved, the planner falls back to per-child capture, so unrelated invalid data cannot cause a new refusal.
- The occupancy projection keeps the original coordinate validation and does not share native rectangles.
- Preview destination regions describe visible container geometry only, without precomputing eligibility or snapshots. The dragged component and its descendants are excluded by parent links.

### Subtree references and callbacks

**Conditions to preserve**

- Static `SelectedTab` and `SelectedObject` refer to eligible direct children. Static `ContextMenu` refers to a context menu under the document root.
- Paste maps internal references to new identities. An external reference follows its target when the destination still contains it under the same rule; otherwise it keeps its text.
- `ModelValidator` warns (`missing-reference-target`, `missing-callback-method`) about a reference or callback whose target the document does not define, without blocking edits or Save.
- These warnings read other components and methods, so an edit checks again every owner whose reference names a component it adds, removes, renames, or retypes, or a method that only one side of the edit defines. Undo and Redo follow the same rule; a warning is never carried only because its statement survived.
- Copy and Cut keep callback registrations, constructor arguments, and opaque settings. Paste reuses existing callback methods and gives the inserted settings new identities. Delete and Cut remove the owned registration and keep the method.
- A move requires a bound document, as every published document is. At its start no callback edit is pending and every value has an owned statement, so it relocates those statements and never regenerates the source.
- The only values a move writes are the root's `Position`, `Layout.Row`, and `Layout.Column`. Relocation emits them into the moved statements themselves and adds no other value, so a move that writes another value must emit it there too. The selection repair writes no value: it edits the old parent's statements, whose settings are read again from the edited source.
- A move uses the first of these methods whose conditions hold, so it moves no more source than the result needs:

  | Method | Source change | Used when |
  |---|---|---|
  | In place | Retargets the root's creation and patches or adds its own placement statements. | The destination is created and configured before the root, and the property state resolver attributes each placement value the move writes to the root's last statement for that path. |
  | Destination forward | Also moves the destination's creation and settings, except its child references, to just before the root. | The destination is created after the root, overtakes only owned statements, overtakes none of its own siblings, and none of its moved statements names a component that an overtaken statement creates. |
  | Partial | Moves the subtree components created before the destination's last configuring statement to just after it. | None of those components has a statement after that point, and no statement they now follow names one of them. |
  | Whole subtree | Moves the subtree to the end of the owned initialization. | No other method applies; its own checks may still refuse the move. |

- Every method keeps the requested parent and placement, the existing sibling order, the modeled effective values with the setting order they need, and the creation of each statically named component before its use.
- No method makes a statement name a component, as `app.Name` in code, before the statement that creates it. `namesBeforeCreation` checks the statements the destination-forward method overtakes and those the partial method crosses. The partial and whole-subtree methods also refuse when an unmoved statement before the insertion point names a moved component.
- These checks see only names written as `app.Name`. An indirect reference, such as `app.('Name')`, is not resolved, so a move can place it before the creation of the component it reaches.
- Inside the moved block, the destination-forward method keeps the original order. The partial and whole-subtree methods create each component after its parent and before static references to it, and refuse when another expression names a moved component.
- No method tracks what a non-literal expression reads at run time. An expression keeps its text, but a move may run it before or after a statement that sets a value it reads, so no method is skipped or refused for that reason alone. [SPECIFICATION.md](../SPECIFICATION.md#limits-of-modeled-values) states this limit for users.
- A child-order-coupled destination, such as a tab group or a grid, must get the root as its last child, so the other methods apply there only when they keep it last.
- A move to another parent first plans the repair of the old parent's owned selections of the root with the rule Delete uses (`childReferenceDeletionEdits`): each names the nearest remaining child that exists by then, or is removed. A selection that is not an owned, certain assignment refuses the move.
- Every method adds that repair to its own patch on the same source. A repaired statement no longer names the root, so the ordering checks ignore it and the choice of method does not depend on the selection. The new parent's selections are never rewritten.
- When the statement a move would insert after is itself moved or removed, the insertion follows the last statement or comment before it that stays in the source. It therefore does not overtake any remaining statement.
- The destination lists its children in the order the edited source creates them, so a kept root may sit before or between existing children. Save and reload therefore yield the same child order, and Undo and Redo restore it from history.
- [`SubtreeReferencePolicy`](../+yamada/+model/SubtreeReferencePolicy.m) alone holds the rules for `SelectedTab`, `SelectedObject` (children listed in the group's `selectionMembers`), and `ContextMenu`. It reads the owner's `sourceDefinition`, so an unavailable component is checked against its own release. `findTarget` returns no target instead of failing.
- `DocumentModel.refreshReferenceTargets` alone records the target ID of these references, for every owner and from the current names and hierarchy. A deletion, rename, or paste can change a target while the owner's statement stays, so the refresh does not depend on which statements an edit changed. Parsing and each publication run it before validation, and the edit boundary runs it again.
- Move places each owned reference assignment in the same ordered plan as creations and other settings:
  - a static right-hand side follows its target's creation; a dynamic one keeps its text;
  - writes to the same property of the same owner keep their order;
  - other writes do not wait for a reference, so a reference never delays a child's required placement;
  - when these cannot all hold, Move refuses before changing anything.

**Details**

Reference analysis distinguishes internal, outgoing, and incoming references. Paste rewrites recognized references with clipboard identities; unknown expressions stay text and Preview never evaluates them.

### Component references

**Conditions to preserve**

- [`ComponentReference`](../+yamada/+source/ComponentReference.m) is the only reader of `app.<Name>` in creation targets, assignment targets, parent arguments, and stored right-hand sides.
- It accepts the spacing and `...` continuations MATLAB allows around the dot, returns the name with its source range, and consults neither the catalog nor the hierarchy.
- Parsing, projection, Paste, setting rebinding, insertion anchors, Delete, and Move all use it, so a statement reads the same after Open, an edit, Paste, or Reload.
- Copy, Paste, Delete, and Move replace only the name range.

**Details**

Stored `SourceExpression` text can carry continuations after a rename recovers it from the source; the reader normalizes both forms.

### Subtree command dispatch

**Conditions to preserve**

- Menu commands, shortcuts, and Hierarchy context commands share the same dispatch and availability rules.
- A context target is independent of selection and is cleared on tree rebuild or document change.
- Preview forwards clipboard keys only outside text editing, popovers, and active gestures.
- A delayed UI request, such as an overlay drop or a context-menu action, acts only if the state it was issued against is still current. It never re-reads its target from the selection.
- Moving to a new parent is exposed only through Preview drag gestures. The figure, unsupported construction families, the OS clipboard, and multiple selection keep the limits stated in the product specification.

**Details**

The shell resolves targets and availability. Hierarchy and the overlay forward context actions and keys to the same model commands.

Each delayed request carries a `yamada.ui.EventStamp` captured when it was issued, and the receiver acts only while `isCurrent` holds:

- overlay requests stamp the target and overlay revision (a move drop also stamps the model revision);
- context menus stamp their document and target;
- Inspector rows stamp their component and binding generation; and
- the callback dialog stamps its listed revision.

## Callback Management

### Menu and dialog ownership

**Conditions to preserve**

- Context actions target the clicked component without changing the selection.
- Dispatch checks document identity and component existence again; hierarchy rebuilds reset the context target.
- `CallbackManagerDialog` owns only its modal figure, rows, explanations, and injected functions.

**Details**

`HierarchyContextMenu` owns one shared native menu and a context target. The clicked node comes from `ContextMenuOpeningFcn.InteractionInformation.Node`.

Before R2023b a tree-level menu does not open over nodes and its event names no node (verified on R2023a), so those releases offer the menu only from a Preview right-click. A menu per node was measured at four to five times the rebuild time and is not used.

The dialog shows immutable `CallbackState` results from `CallbackSourceAnalyzer`. The catalog's `valueSchema.kind` identifies callbacks, so they need no special Inspector rows.

### Callback signatures and handler names

**Conditions to preserve**

- An empty event class name produces an untyped event; there is no universal `event.EventData` assumption. Type names are checked as identifiers and never evaluated.
- New stubs use the effective variant and parent definition; existing methods stay untouched.
- Every maintained ledger callback declares a nonempty handler suffix; the loader rejects malformed values. Older catalogs without one keep the original naming rule. Creation and rename share this resolver.
- Rename recognizes reviewed and legacy default stems under the ownership checks and keeps collision suffixes and custom or shared handlers. Open, Reload, and Save never rename methods.

**Details**

Event argument contracts come from the ledger and are promoted as `metadata.callbackSignature.eventArgument` (`className` and `shape`). `PropertyDefinition.CallbackSignature` is an immutable value. Handler names use the callback definition's `handlerSuffix`.

### Target eligibility and binding actions

**Conditions to preserve**

- Input constraints are text; user defaults and validators never run.
- Only directly declared positional instance methods with one to three inputs are eligible. Two-input methods receive the event; receiver-only methods receive nothing. Ignored inputs (`~`) count toward the same convention.
- Proven source or event type mismatches are excluded; unresolved constraints are marked unchecked.
- Binding safety is a separate question from owning the method body. Connect and replace change only the assignment.
- New checks the name and creates the method and assignment as one history step. Canceling the name prompt sends no command.
- The model accepts only New, Connect, and Disconnect. Callback commands never delete methods.

**Details**

Targets come from immutable `CallbackMethodSignature` values compiled with the method layout. Patches keep signatures of unaffected methods and compile only inserted methods; the dialog reads this cache. Labels omit the receiver class and keep MATLAB's name-before-class order for typed inputs. The dialog uses binding-only discovery and one dropdown per callback.

### Callback source publication

**Conditions to preserve**

- A successful callback command publishes the exact resulting source and bindings and stores forward and inverse patches in history. `CurrentText` and positions advance together, so later commands never replay pending changes.
- Original binding ownership stays available for Undo/Redo and stale-source rejection. Preparation uses the maintained indexes; a missing proof is rejected rather than falling back to whole-source parsing.
- The original input never runs, and preserved expressions never reach Safe Preview.
- A callback command requires a bound document, in which the source records every model value and no request is pending. Every published document is bound, so the command patches only its own binding and handler and never regenerates other values.

**Details**

`DocumentModel.applyCallbackAction` delegates to `yamada.model.operation.CallbackEdit`, which prepares immutable `yamada.model.CallbackEdit` records against `CurrentText`. `CallbackSourceEdits` owns registrations and handler templates and is used by every generation path:

- New three-input stubs use `@app.Handler`; eligible two-input and receiver-only methods use inert forwarding wrappers.
- A new method goes at the start of the line that closes the first instance methods block, after a blank line, so that line keeps its indentation. When code precedes that `end` on its line, the method goes directly before the `end`.
- The default close binding is infrastructure: New creates a handler containing `delete(app)`, and Disconnect restores the fallback and keeps the method.
- `RoundTripGenerator` combines the replacements at shared anchors and rejects overlaps. Reopening reparses the file and creates fresh spans.

### Callback revision checks

**Conditions to preserve**

- Name reservation covers inherited `handle` members, generated members, and user members.
- Dropdown commands keep the listed model, source, and catalog revision and refresh instead of acting if it changed, also while the name prompt is open. New names still get identifier and collision checks.
- Publication and Undo/Redo refresh the edited owner and carry other states and diagnostics forward. Template correctness and retention of other method bodies are implementation contracts, not checks repeated per command.

**Details**

`DocumentModel.callbackStates` and `callbackTargets` prepare lists for an exact revision. Commands apply `CallbackSourceEdits` through guarded patches instead of general generation and whole-document validation.

## Safe Preview and Canvas Overlay

**Conditions to preserve**

- `PreviewRenderer` creates only registered factories, applies only editable literals that each `PreviewPolicy` allows, skips expressions and callbacks, and reports individual failures as warnings.
- Certain literal effects of recognized axes calls are replayed in source order like assignments; the call itself is never run.
- Reusing a control never makes its native state authoritative for generation.
- Pointer events, hit targets, and grid measurements use canvas-local pixels.
- Resizing the editor window moves the fixed-size canvas without changing the document. Source-backed root positions stay read-only.
- The HTML/SVG layer never changes the document. MATLAB rejects actions with a stale revision, a different active grid, unsupported ownership, or an invalid final placement.
- `EditorInteractionOverlay.html` and `yamada.m` must agree on the overlay `Data` structure and event format.
- Tab content geometry is sent to the overlay only after layout settles. Children of inactive tabs get no outlines, and the shown tab stays Preview state unless a model property is edited.
- During a gesture MATLAB handles scaling, resize constraints, and the proposed rectangle; the completed gesture is one model change and one history step.

**Details**

[`PreviewRenderer`](../+yamada/+ui/PreviewRenderer.m) projects model state into disposable editor-owned controls and returns a map from component IDs to handles. Menus and toolbars are not drawn. Callbacks and HTML sources stay in the code and are skipped.

Geographic limits: the call catalog records latitude and longitude as separate arguments of one call. Preview pairs them by occurrence and calls the allowlisted operation in initialization order, with automatic and manual calls as separate operations. Displayed limits come from MATLAB and are never treated as source. The Inspector shows the displayed extent under each field; an edit writes both arguments, starting from the displayed extent when no call exists.

### Canvas layout

**Conditions to preserve**

- The canvas has the root `UIFigure.Position(3:4)` client size and clips native controls at the figure boundary.
- Component outlines stay selectable outside a shrunken figure.

**Details**

- The Preview panel keeps a light heading over a dark-gray scroll host. A padded dark content panel keeps all four figure edges visible at the scroll limits, and two dark dividers mark the viewport next to visible scroll tracks.
- The scroll content covers the figure and visible component bounds, with room for resize handles. The figure frame adds a one-pixel border.
- The transparent overlay is a sibling of the figure frame. Its `surfaceBounds` gives its extent in canvas pixels; SVG viewBox and layer offsets keep those coordinates when the area extends beyond the canvas.
- Eight root resize handles appear when the root has an editable literal `Position`, also in an empty document. West and south drags also move the screen origin to keep the opposite edge fixed.
- During a root drag, a disposable HTML guide in the scroll content shows the dashed proposed bounds, which may extend beyond the canvas. No size label is shown.

### Canvas overlay

**Conditions to preserve**

- Canvas selection, dragging, eight-direction resizing, and tab selection are handled by the overlay, not by native Preview components.

**Details**

`yamada` builds the transparent [`EditorInteractionOverlay.html`](../resources/EditorInteractionOverlay.html) `uihtml` layer from the renderer's handle map.

- MATLAB sends canvas size, component IDs, positions, outline shapes, selection, and tab information through `InteractionOverlay.Data`.
- For the nearest selected Grid Layout, `GridLayoutOverlayDataBuilder` also sends versioned geometry, track headers, child occupancy, and editability.
- HTML draws outlines and handles, owns pointer capture and grid drafts, converts coordinates to a bottom-left origin, and sends the pointer phase, coordinates, target, and handle back through `sendEventToMATLAB`.

Browser gesture tests are the `tests/*.test.cjs` files; editor integration tests include `tests/unit/EditorPreviewCanvasTest.m` and `tests/unit/EditorGridActionTest.m`.

### Preview synchronization

**Conditions to preserve**

- `PreviewRenderer.synchronize` handles ordinary property changes for all catalog variants without allowlists. Invalidation membership and setter order are separate graphs.
- Safe Preview never installs callbacks. `acknowledgeCallbackChanges` accepts a new input only when every visual input and the registry are identical, so a callback change cannot hide another change.
- `acknowledgeRenameChanges` allows only component names to differ; identities, order, hierarchy, properties, source, and catalog must match. Anything else gets a full refresh.
- Settings skipped by Preview never cause native writes.
- Reconstruction keeps unchanged sibling handles, stacking and tab order, and the shown tab. If a child order cannot be restored, the enclosing scope is rebuilt. Unrelated changes, untracked values, and registry changes rebuild fully. Rebuilding never changes the model or adds a second edit trial.
- `synchronizeStructure` updates the surface only after an accepted insertion, Paste, or move. It draws the new subtree under the existing parent handle and, for a move, first deletes the old handles. Delete and Cut rebuild fully.
- The structural path requires current inputs, surface, root, and registry, and no combined configuration or unresolved execution. Every later sibling of the root must already be a direct native child of the parent handle; the drawn root is then restacked beneath them, so it stacks as a fresh render would.
- These fall back to a full rebuild: menu, toolbar, colorbar, and context-menu roots; documents with a colorbar; unavailable, Button Group, or Tab Group parents; Grid parents with a non-literal child `Layout.Row` or `Layout.Column`; and any native failure.

**Details**

`PreviewUpdatePlanner` derives a local dependency closure from the catalog and resolved effects, compares native values only in that closure, and orders the final writes. Range and selection policies supply valid intermediate states; automatic modes, group selection, grid placement, and geometry reuse model resolution. Figure size and color use the panel-based surface; window chrome is not represented.

- Callback commands and their history use a source-only path: the editor refreshes Inspector, diagnostics, save, history, availability, and overlay revisions without rebuilding controls or remeasuring.
- Validated renames use the same source-only refresh and update hierarchy labels, the root panel title, and drop-target names.
- Asset adaptation follows the same catalog policy in full and incremental rendering; clearing a local image uses the native empty value.
- Setters incompatible with UIFigure on R2024a, such as panel `ShadowColor`, stay source-only with ledger observations.
- Unresolved local effects and native write failures rebuild the affected ownership subtree, enlarged as needed for grid and button group dependencies.

### Preview reports

**Conditions to preserve**

- The Preview reports describe the current surface and nothing else. `PreviewRenderer` owns them in one [`PreviewReportSet`](../+yamada/+ui/PreviewReportSet.m), returns all of them after every complete or partial update, and `DocumentModel.presentPreview` replaces the earlier ones.
- Each report is keyed by its component and by the check that produced it: the combined configuration of the surface, or the position, the grid layout, one property, or the drawing of a component. The text of a report never decides what it belongs to.
- An update changes a copy of the set and adopts it only when its drawing is accepted. A rejected update leaves no partial result, and a complete render starts from an empty set.
- Drawing a subtree again first drops every report of its components. A successful write of one property drops the reports that write resolves. Every other report stays.
- An earlier failure of a component that depends on the edited property, and that the update did not write again, needs a subtree rebuild.
- Position and grid reports are judged again for each component whose states the edit may change, as `EditImpact` decides. When one becomes known on a component the update did not place, the surface is stale and is drawn completely.
- The editor discards the surface and its reports together, so a render that fails leaves neither. It does so before it replaces a document, so no later view failure can leave the earlier document's surface on screen, and a replaced or closed document keeps no reports. It refreshes the diagnostics list after every update, also when reports only disappear.
- The editor publishes the reports right after it accepts a drawing, before it restores tab selections or builds the overlay. When that later work fails, the surface on screen keeps its reports. An unfinished drawing is removed.
- A view failure after an edit or a document swap rebuilds the views once and shows the reason in the status line. The edit or the swap is not repeated.

**Details**

Callback changes and renames that keep the drawing also return the reports. Messages are composed from the current component names, and the order is that of a complete render.

### Geometry invalidation

**Conditions to preserve**

- Mixed updates carry exact component/property pairs in `RefreshRequest.forChanges`, so one component's property cannot be hidden behind another's of the same name.
- Performance work must cover the full capability; a minimal first test does not justify keeping component or property allowlists.
- Group equality, generated entries, and parent-context properties keep both `gridGeometryImpact` and `absoluteGeometryImpact`. `geometryEvidence` stays development-only and separates documented facts, inference, and runtime observations.
- Missing metadata means a full refresh. Neither `affectsDisplay` nor initialization independence proves geometry stability; unknown properties keep a full refresh.
- Availability and revisions still advance; HTML keeps its regions and updates event revisions. Pending layout, missing measurements, selection or structural changes, and full rebuilds keep the normal measurement path.

**Details**

The ledger gives each property `gridGeometryImpact` (`none`, `fit`, or `required`) and `absoluteGeometryImpact` (boolean). `RefreshRequest.affectsGeometry` resolves them through the catalog and actual placement; fit-dependent properties check the row and column settings of grid ancestors without reading pixels. Safe incremental setters with unchanged geometry reuse measured bounds, grid boundaries, selection frames, and pointer regions. The Inspector, grid editing, and position gestures use the same update path.

### Overlay revisions and tabs

**Conditions to preserve**

- On a tab switch, the editor removes outlines of the hidden tab at once and then refreshes settled geometry. Visibility is checked through every enclosing Tab Group; a selected grid on a hidden tab is not active.
- Each overlay update reserves one revision before native layout can reenter, and every payload section uses it. A superseded update discards its result; stale incoming actions still fail the revision check.
- Current source offsets are guarded by the source revision and exact expected patch text; a setting's `SourceSnapshotId` only records where it was allocated.
- A source-only acknowledgement needs an exact published history transition and an unchanged input stamp, then compares visual inputs without source coordinates.
- Catalog geometry effects decide bounds, measured rectangles, selection outlines, and click targets.

**Details**

Geometry may change after Open or a tab switch, so the editor sends an initial overlay and schedules a bounded refresh once grid and child rectangles settle. Preview invalidation separates source-coordinate changes from visual changes.

### Grid Layout Visual Editor

**Conditions to preserve**

- Preview and HTML are disposable views of document state.
- `SelectedComponentId` drives the hierarchy and Inspector; the nearest selected Grid Layout (`ActiveGridId`) drives track controls. Selecting a nested grid edits its own tracks and children.
- Selection targets for visible grid children are sent to the overlay independently of the active grid. Selecting a child changes only view state.
- The Inspector stays on the selected component. The popover owns only the draft; MATLAB validates the action, and `DocumentModel.applyGridLayoutEdit` commits it with every affected child placement as one Undo step.
- Tracks or placements backed by expressions stay locked when ownership cannot be proved.
- Inserting or deleting a track remaps explicit child placements in the same transaction. Deleting a track that a single-track child occupies is rejected.
- Existing overlaps are kept; a canvas drop that creates a new overlap is rejected. The Inspector can still set overlapping placements on purpose.
- With ambiguous geometry, `GridLayoutOverlayDataBuilder` withholds geometry-dependent editing rather than showing a plausible wrong boundary.
- An empty `fit` track can have zero size and keep its index. Its row or column settings button stays reachable, and a temporary drop band during a move changes neither Preview nor source.

**Details**

The flow is model, canvas, model: `DocumentModel` holds tracks and placements, `PreviewRenderer` draws controls, `GridLayoutOverlayDataBuilder` combines model values with measured geometry, and the overlay sends a proposed action that `yamada` validates and commits.

- Child targets are needed because an opened document selects `UIFigure` first. They are painted from outer to inner grids in one background layer, so inner children win hit testing without covering track controls.
- The editing surface reserves space around the active grid for its row and column settings buttons, outside the grid edges and apart from figure resize handles. Buttons and popovers may use the dark area outside the figure.
- Tracks use explicit Fit, Fixed, and Flexible modes instead of boundary dragging, which would silently turn a fit or weighted track into a fixed size. Spacing and padding stay in the Inspector.
- Span handles can be dragged even over spacing or padding. The moving edge snaps at the midpoint between valid track edges.

**Track boundaries.** MATLAB exposes control geometry but not every track's rectangle. The builder reconstructs boundaries from literals, spacing, and settled measurements. For `fit` it prefers a child's `OuterPosition`, which includes decorations missing from `Position`, as with a Range Slider; hit targets still use ordinary bounds. The result may not align every separator exactly. Invisible nested grids as cell probes were tried and rejected: they changed the native layout.

## Preview Layout Completion

A uifigure is drawn by an embedded browser, and MATLAB learns final component positions only after the browser finishes layout and reports back. `drawnow` does not wait for this. yamada needs settled positions to draw outlines and grid boundaries, so it waits for layout through the bundled [waitForFigureLayout](../+yamada/+ui/+layoutwait/README.md) library.

**Conditions to preserve**

- The editor applies native Preview changes and surrounding UI changes before awaiting `yamada.ui.waitForPreviewLayout`. Then it takes one canvas-relative snapshot, shares it between component bounds and the grid overlay, and sends the final geometry to the views once.
- The fixed canvas and every size-changing native write must happen before the wait, because the wait alone does not guarantee delivery of a pending OS resize notification.
- Changes that cannot affect geometry keep the existing snapshot. A reentrant change invalidates the older generation, so a late response never applies an old snapshot.
- Source offsets are published by the source transaction and never wait for layout.
- The wait never runs opened app code. Do not replace it with a fixed delay.
- On a wait failure or unsettled grid geometry, the editor uses its bounded geometry-recovery path.

**Details**

`waitForPreviewLayout` delegates to `waitForFigureLayout`. The library relies on undocumented MATLAB internals: it runs JavaScript in the figure's browser window and sends a reply to MATLAB behind the position notifications already queued, so MATLAB-side positions are final when the wait returns. Its README explains the mechanism and its limits.

It waits for 220 ms without a resize, because Grid Layouts delay their last relayout by up to 200 ms on every release from R2023a through R2026b. The reply's `watched` field counts the containers the script observes; tests require it to be positive for any figure with a container.

The route was verified on R2023a through R2026b with fit content, tables, axes, HTML, tabs, nested grids, icons, images, and text areas.

**Updating the library.** It is vendored from [waitForFigureLayout](https://github.com/NOBUTOKA/waitForFigureLayout) at a released tag. Update it with `git subtree pull --prefix=+yamada/+ui/+layoutwait --squash https://github.com/NOBUTOKA/waitForFigureLayout.git <tag>` and keep the subtree merge commits. The Toolbox input list includes its runtime files and license. `resources/third-party.json` lists its copyright, license, and source for the About dialog; keep that entry current, and add one for any other vendored library.

**Before supporting another MATLAB release:**

1. Check that the library supports the release; its checks of the browser bundle, such as the Grid Layout throttle delay, live upstream.
2. Run `tests/unit/PreviewLayoutStabilizationTest.m` and check the layouts listed above.
3. Follow [Figure host](#figure-host) to check the desktop session.

### Figure host

**Conditions to preserve**

- Layout completion runs only through a verified figure host and keeps the bounded recovery when that host is unavailable.
- Before widening release support or changing the adapter, verify layout completion and the editor in a desktop session as well as in batch tests.
- When changing the adapter, check docking, focus and activation, and closing in desktop MATLAB, especially shortcuts, external-change checks on activation, and return from file dialogs.

**Details**

The *figure host* is the internal layer that decides how a uifigure's browser view is embedded. The wait works only when the figure has its own browser window, where MATLAB can run scripts.

- Under `matlab -batch`, and in the desktop through R2024b, every uifigure has its own window.
- From R2025a the desktop draws uifigures inside its own page, where MATLAB cannot run scripts.
- So `yamada.ui.createEditorFigure`, the one adapter for this, calls `uifigure` before R2025a and the undocumented `matlab.ui.internal.uifigureIsolated` from R2025a, falling back to `uifigure` if that fails. An isolated figure gets its own window whenever the local browser is available.
- `uifigureIsolated` builds the figure through the same internal implementation as `uifigure`, with the same defaults, Figure model, and controller; only an isolation flag differs, and it reaches the layer that chooses the figure host. So the isolated editor figure behaves as a `uifigure` apart from having its own window. Observed in R2025a through R2026b; the host internals differ between R2025 and R2026 releases, so recheck this on a new release.
- Verified in desktop sessions of R2025a, R2025b, R2026a, and R2026b, including a resize burst inside the throttle window.
- Because the editor figure is not created by a `uifigure` call, `yamada.m` is not an editable yamada document.

`waitForPreviewLayout` detects the host, not the release. A figure without its own window raises `yamada:PreviewLayout:NoFigureWindow`, and the editor falls back with a `yamada:PreviewLayout:Fallback` warning. Tests that call the wait create figures through the adapter. The regular suite runs under `-batch`, so it cannot catch a desktop-only regression: run `tests/unit/PreviewLayoutStabilizationTest.m` with `runtests` in a desktop session and launch the editor there to confirm no fallback warning appears.

**Focus.** The host owns docking, focus, activation, and closing. Native pickers such as `uisetcolor` can activate the MATLAB desktop when they close, so callers return focus through `yamada.ui.DialogFocus.restore`, which raises the editor before the dialog; focusing a modal dialog alone leaves the editor behind other applications.

## Source Transactions and Incremental Evaluation

Here an *execution event* is one step of constructor initialization: a creation, an assignment, or a method call or return. An *opaque boundary* is a statement whose effects yamada cannot follow.

Editor commands update the source and the model locally from known patches instead of reparsing and revalidating the whole file. The sections below state what each shortcut must prove. Whenever a proof is missing or stale, the command takes the full path or is rejected.

### Source publication and history

**Conditions to preserve**

- Undo/Redo apply the inverse and forward patches through the same source indexes.
- Editor commands publish only an exact, current, validated result. A missing proof rejects publication rather than silently reparsing the whole source.
- User history keeps primary source patches and semantic edits, never a candidate document or a transient full source.
- Property Undo/Redo derive state from the patches, reuse only unaffected dependency scopes, and keep the full validation baseline after checking the changed scope. Derived state and positions are never stored in history.
- A replay that changes the model before its source reads the accepted state before the first change and checks only what differs from it. Without a complete validation of that state every check runs. The accepted state lives only for the replay. Only a callback replay may keep an error outside its impact.
- A validation proof carried to the live document must match its catalog revision, components, values, and source positions, and never makes candidate objects live. Stale or untracked inputs take the normal validation route.

**Details**

`recordHistory` and `publishParsedSource` enforce the candidate check; a structural edit applied to the live document asserts its current validation before `recordPublishedEdit`. `DocumentValidationProof` is the carried proof; it maps references onto live IDs.

- Literal replacements and insertions use `SourceLiteralTransaction` and `IndexedSettingEdit`, which derive settings, method membership, and execution events from the known edits and reread only the edited statements.
- A literal edit whose policies read other owners or the document is applied to the live document first and then checked there against the accepted state, without a cloned candidate. A failed check rejects the request, and `EditTransaction` restores the document; the request is not retried on another route.
- `SourceLocationUpdate` is the common writer of surviving positions; statement code offsets are relative to their statement.
- Structural commands bind their patches from the loaded lexical, scope, and call indexes. `EditorSourceProjection` rescans changed statement windows, compiles only inserted callback methods, and keeps established call expansions and opaque boundaries.
- A projected initialization trace replaces tracing only while it reads as a trace of the whole initialization. A trace that tracing stopped at its static visit limit, or a projection longer than that limit, is never projected, so such an edit takes the full path or is rejected.
- A recursive call can expand on one visit and report on another. Competing reports in a trace with repeat visits take their order from the first report for each statement in the edited call frames.
- Source classification reads the execution order and certainty from the projected trace, so an edit that adds, removes, or moves statements compares its projection with the trace `InitializationSourceAnalyzer.analyze` reads from the edited statements: visits, certainty, returns, the frame state each visit leaves, and call diagnostics. A mismatch rejects the projection; an edit that keeps every statement one to one needs no comparison, because the projection already proved that each statement keeps its method, block, and role.
- Insertion, Delete, Cut, callbacks, and moves publish their exact patches and bindings without reparsing the class.
- `DocumentValidationProof` carries validated definitions, states, and diagnostics across exact publication, indexed candidates, and confirmed saves.

### Setting identity and indexed edits

**Conditions to preserve**

- Positive setting IDs stay stable across value changes, position updates, and Undo/Redo. Deleted records leave tombstones that are never reused, and `NextId` is a high-water mark that history does not rewind.
- Negative IDs are temporary tokens for detached records, replaced before they enter the store.
- A numeric ID alone does not identify a setting across documents or Reload. Snapshot reuse also checks source provenance, and candidates map their references back to the owning document. Imported IDs are reserved before detached additions get new ones.
- Initializer event order is separate from physical order. It covers creation, assignments, method calls and returns, certainty, and opaque boundaries. A statement inserted after a call runs after the call returns, not inside it.
- Source text, statement-local offsets, method membership, and provenance are independent values.
- Paste adds fresh copies of the snapshot records; a snapshot's or candidate's component or property handle never becomes a second live owner.
- `PropertySetting` is a value class. A bound `ComponentRecord.Settings` is a revision-guarded derived view; detached components and snapshots keep independent values.
- History never stores complete `Settings` arrays, position updates, execution numbering, or derived indexes. These are derived from the primary patches, never separate history entries.
- All freshness checks come before publication. Constructor argument order follows physical source order, independent of IDs and execution order.
- Position-only publication does not reapply literal values. Source and positions are still updated at once; this does not delay generation or weaken setter and order checks.

**Details**

`SourceSettingStore.Records(id)` is the address space of one live document. A separate `Active` vector records current membership, because the same immutable setting value can also appear in historical or detached snapshots.

- Each component keeps its list of owned IDs, and `SourceOrder` orders active IDs by statement and value-token position.
- The private store maintains five range indexes (`SourceSpan`, `ValueSpan`, `NameSpan`, `PairSpan`, `ScopeSpan`), component ID lists, and physical order.
- Parsing establishes these facts once. A literal edit rereads the statements around its edits, pairs them in source order with the statements it edits and the ones it plans to add, and shifts the other positions in one vector transform. A property edit whose statements do not pair takes the full path.
- `IndexedSettingEdit` updates only the edited owner's records; maintained maps shift statement positions, execution visits, return boundaries, and sequence numbers.
- `PropertyState.LastSettingId` and `EffectSettingId` are occurrence references. `EffectKey` names the cause of a value more generally, including creation and pending effects.

Property history keeps exact forward and inverse patches, occurrence guards, added and removed identities, typed old and new values, and insertion recipes. Typed values avoid decoding source during replay, and both directions use the same indexed path. Structural history also keeps detached subtree values or command-specific changes. Save As rebases the patches. The temporary-token allocator keeps only a counter.

A validated local command carries its prepared positions into the preceding `EvaluationContext` key. Only the edited component is captured again; the rest stay shared values with updated locations. `PropertyEntry.applySourceSetting` assigns only changed fields.

The local transaction checks input-clock ownership and revision; the evaluation context also checks catalog identity and tracking. The view accepts a local transition only for the exact preceding token and all changed paths, then normalizes only the changed owner. Direct writes, foreign clocks, untracked data, and unsupported transitions take the complete comparison route.

### Local property preflight

**Conditions to preserve**

- A local preflight proof is reused only for the exact inputs and catalog revision that passed complete generation, parsing, and validation.
- The shared plan is materialized as an independent document before mutation; partial insertion plans never stand in for a complete proof. The live file path is restored so relative resources resolve.
- Eligibility comes from the catalog and literal contract, not allowlists. An eligible setting needs reviewed independence, no ordering or effect dependencies or extra constraints, a known owned literal occurrence, valid values, and exact encode/decode equality.
- Numeric `Value` settings use the `numericValue` policy and the complete constraint transaction for every implementation of that policy.
- These keep the full source preflight: layout-changing settings on components with children, unresolved effects, missing spans, stale inputs, unsupported representations, and line breaks in unproven syntax.
- A failed private update restores its previous values. Results stay independent, history stays atomic, and Save still reparses and verifies the complete output.

**Details**

A complete matching configuration proves owned occurrences across components and paths, so selecting another component or property does not require a new whole-source trial. Preflight may reuse its private checkpoint or a cached `combined` configuration (the parsed result of the complete source with every pending setting placed) that passed the full checks for the same inputs and catalog.

### Complete emission proof reuse

**Conditions to preserve**

- A reusable emission proof must validate the complete output and match every pending literal. Partial placement plans, live records, and mutable candidates never establish it.
- A failed joint candidate falls back to the per-owner placement search. Deleted or moved source and callback edits keep their own proof paths.
- Public generation still validates its inputs before reusing a proof; tentative generation cannot. A `combined` configuration may reuse a parsed document only when its source and the recorded emission both equal the new output.
- Input or catalog changes discard the proof.

**Details**

When several owners need new settings, the planner tentatively places them all and emits the complete formatted source before validating it once, so the proof covers the exact text that generation publishes. A friend-only method of `RoundTripGenerator` receives these temporary plans. A batch that validates the complete source keeps that text, with the edits that produce it, in the evaluation context, so a later generation of the same inputs returns both; the planner reparses the text and matches every pending literal before keeping a `combined` configuration.

### Insertion proof and validation scope

**Conditions to preserve**

- Exact inputs and the catalog revision determine the evaluation context; without a proof, the normal placement search and validation run.
- Public `PropertyInsertionPlanner.plan` results keep independent documents and records, even after generation reused their edits. Proof reuse covers every eligible owner and setting without allowlists.
- `DocumentModel` accepts a property request only after it validates the result, on a cloned candidate or on the applied live document. Validation preserves ownership, intermediate-state rules, and the requested result: a valid final value cannot hide an invalid earlier assignment or a later overwrite. Rejected requests change nothing: an edit applied to the live document is rolled back.
- The resolver supplies independent values; consumers never expose shared candidate records or mix offsets from different snapshots.
- Insertion validation checks values and setter order for the component and its necessary hierarchy context, including the parent subtree when siblings may change. Structural checks stay document-wide. Effects of arbitrary user code are outside the proof.
- Source, history, external writes, or catalog changes invalidate a stored validation result.
- Parent-before-child creation, deferred references, and final root visibility stay separate generation duties. A move keeps all original occurrences; copies get new IDs and ownership.
- Direct, certain moves splice the emitted statements into the existing indexes; unmoved settings keep their identities. Other shapes use the general projection.
- Save uses the separate `SavedSourceCheckpoint` and leaves the edit basis and Undo/Redo intact.

**Details**

[`PropertySourcePlan`](../+yamada/+source/PropertySourcePlan.m) supplies the placement configuration for effective-state consumers and keeps original identities apart from candidate identities. Retrieving cached edits does not build an unused parsed document per owner, and generation takes only the value edits of a successful proof through a restricted entry point.

A literal edit publishes its validation before it ends: a complete matching proof as it is, or else the checks of the edited owner on the applied values. With a complete baseline and modeled effects, only the component and its hierarchy context are checked; the validator reports what it checked so the document can keep unaffected diagnostics.

Effect classifications and evidence per property are in the [application effect review](../dev/component-data/R2026b/APPLICATION_EFFECT_REVIEW.json).

### Incremental evaluation inputs

**Conditions to preserve**

- Limited parsing never establishes a whole-document baseline, and candidate-only states are never treated as complete.
- Changed closures that touch layout, ancestor geometry, or unsupported coupling keep the broader validation. Registry changes, unmanaged writes, missing baselines, and unresolved proofs invalidate reuse.
- Grid configuration and unresolved-effect results are inherited only when their dependencies are proven unchanged; pixel and fit measurements keep their own invalidation.
- After all freshness checks pass, source, settings, effective states, and diagnostics are published together.
- Callers without an analysis use the scanner path; a stale analysis is rejected.
- Reused validation results are accepted only for the same document and an unchanged evaluation context. Publishing a different source state invalidates them.

**Details**

Reusable validation results are one `ValidationReuse` value naming its document, the evaluation context token that certifies it, and the checks that ran on those inputs. It holds a `ValidationResult`: validation findings only, so reusing it never restores or removes another finding, with the checks they answer. It reads as complete only when those checks are every check a full validation of the document runs. `validatePropertyCommit` reuses a current result only when its checks are complete in that sense, and `generationDiagnostics` bounds its check only on a completely validated baseline; otherwise each validates fully. A reader given another document or token sees it as absent, and writers replace the whole value. Publishing a source state whose text or history identity differs advances the token; establishing the first state or republishing the same one does not.

Full parsing binds its diagnostics and states to the final input and catalog revision. For eligible literals, `SourceLiteralTransaction` validates the emitted settings before publication, reuses unaffected states from that baseline, and prepares diagnostics, which `validatePropertyCommit` then publishes without validating again. Component separator formatting scans only the inserted text and its neighbors through the statement indexes of the exact `SourceAnalysis`.

### Owner validation and atomic batches

**Conditions to preserve**

- Owner-local effects are checked on detached owner values; unchanged document-dependent states come from the validated baseline. Implicit followers and Modes advance with the edit even without a source setting. Geometry, hierarchy, references, and sibling selection keep their document-wide proof.
- A literal batch that spans several components, including grid track and child changes, is planned against one source and validated as a whole before publication.
- Its history keeps the primary patches per component; positions and execution indexes are derived again on Undo/Redo.

**Details**

`SourceLiteralBatchTransaction` handles such batches: it plans every component against the same source, updates the shared indexes once, and validates the combined model. Its history stores typed values, insertion recipes, and setting identities alongside the patches.

`PropertyStateResolver.ownerLocalPaths` lists reviewed effects that stay inside one component, such as domain-backed values, text constraints, tick and value modes, and width followers.

### Structural publication and validation footprint

**Conditions to preserve**

- States and diagnostics outside an accepted edit's footprint, the components and properties it can affect, are kept; dependent derived states are recomputed when needed.
- A change to catalog rules or document-wide unresolved-execution flags invalidates the wider state on purpose. This is no reason to recheck unrelated structural invariants on every edit.
- A full validation runs at load boundaries, on the reparsed output of a save, and wherever no complete earlier validation answers the checks an edit does not repeat.
- A move removes or replaces parent-dependent settings in its plan. Final placement writes follow the owner's kept settings and come before its descendants' creation.

**Details**

Editor edits carry a known footprint through binding and publication. `EditImpact` separates owners whose inputs need checking from owners whose derived states are invalidated, and `ModelValidator.validateOwners` checks those inputs; name, ID, and root invariants come from the edit plan. A move compiles the final root placement into the moved block and is bound and published once, without regenerating and reevaluating the document. Grid structural edits likewise compile track and child changes together.

### Paste and rename publication

**Conditions to preserve**

- Renames check the member list, MATLAB identifiers, and inherited members. Dynamic member access, aliases of `app`, and members of other objects keep their text and do not block a rename.
- A rename binds no new setting or child. A name the source uses without a component is accepted while the renamed component takes over none of its statements, so a reference to it resolves. Otherwise the rename is refused as a name collision.
- A rename and its Undo change the owner of a statement only where the parser inferred it. A statement that names its owner keeps the name written in it.
- Only static `app.<Name>` references (including across continuations), owned default callback names, and their help text are replaced.
- Rename and Move read references through `ComponentReference`, which reports facts about each identifier: the object before its dot and whether that object is a member, a preceding `@`, a following call and its first argument, and its tokens. Each caller decides from these facts:
  - `app.Button` follows a rename; `other.app.Button` does not.
  - A handler rename uses one choice of targets both to check and to rewrite, so `handler(app)` follows it and `handler(app.Button)` blocks it.
  - A handler's declaration is the name token the class layout records for each method header. An output or local function with the handler's name is another use and blocks the rename.
  - Move ignores dynamic code outside the moved statements and refuses only when it cannot find the parent argument or a known reference would run before its target exists.
- Declaration insertions go after complete line terminators, keeping CRLF intact. Paste is validated before it is recorded, on the applied live document or on its candidate, and a missing or stale proof is rejected.
- Undo/Redo derives spans, settings, and indexes through the same local paths. Save As may reparse and rebase patches; later paste and rename replay stays local.

**Details**

Loading records member names and inert code and help masks in `SourceAnalysis`.

- **Code mask.** Built per statement: comments, quoted text, and command arguments are blank, and only a statement-ending terminator (`SourceStatement.Terminated`) is kept.
- **Reference reading.** An expression is read from its own tokens; a statement from its tokens before command arguments; whole source by finding candidates in the mask and reading the statement holding each. So a call never spans statements, command arguments never hold references, and value expressions are never read as commands.
- **Method index.** `SourceAnalysis.methodReferences` lists the statements that mention each method name. Handler renames, their check, and callback ownership use it. It stores statement positions, so a patch keeps unchanged statements and rereads only new or changed ones.
- **Help mask.** Follows MATLAB's `help`: class and function help is the comment block after the header; property help is the unbroken `%` lines right before the declaration, or else the trailing comment of its first line.
- Edits reuse masked code when statement text, command syntax, and relative code offsets agree. Help uses all statements sharing a physical line and the adjacent comment runs.
- Each property and function declaration reserves its name independently. Edits read reservations from the current statements and property blocks, including local and nested functions that share a property name.
- Invalid names are rejected before publication with the red rename field and a tooltip.

Paste emits new declarations and the copied fragments in execution order, rewriting only owner, parent, reference, and placement tokens. The fragments are scanned and bound locally, and the method layout, initialization trace, and indexes are spliced. Paste history keeps primary patches, an independent subtree snapshot, and the detached handles needed to restore identity. Rename history keeps identifier patches and name mappings.

## Generation, Diff, and Save

### Generation entry and source preservation

**Conditions to preserve**

- A new document uses the same source transactions as an opened one. Constructor values and later assignments of the same property keep distinct identities.
- The candidate must pass complete model and value validation before handles and source are published. Generation reads `CurrentText`.
- New components need unambiguous declaration and creation anchors. Edits are rejected when spans are missing, deletion ownership is ambiguous, or edits overlap.
- Only Insert and Paste emit new components, through `RoundTripGenerator.componentInsertionEdits`, and they bind them before their edit ends. `RoundTripGenerator.generate` therefore emits no component itself: it rejects a component without source statements with `unbound-component` rather than leaving it out of the source.
- Catalog editability controls which changes are allowed, not whether existing source is removed. Restricted or unresolved setter access keeps original assignments, constructor arguments, and callback registrations. Only an explicit, validated source edit may remove them.
- New generated initialization omits catalog read-only properties.

**Details**

`RoundTripGenerator` is the generation entry point. Before a new document appears, `NewAppGenerator` writes its skeleton once, and the declarations, factories, and assignments are bound to the known model through `SourceAnalysis` without `AppSourceParser.parseText`.

### Application source conventions

**Conditions to preserve**

- Generated class and callback templates use concise documentation for app authors, not yamada's coding conventions.
- Edits keep user documentation, formatting, and license notices outside supported changes. Project license headers are never added to generated apps.

**Details**

`NewAppGenerator` owns class documentation through `resources/NewAppTemplate.txt`, and `CallbackSourceEdits` owns callback templates. Templates omit long property help and routine comments.

### Figure lifetime

**Conditions to preserve**

- A generated app stays alive when launched without an output variable. Deciding to close is separate from cleanup: canceling close keeps the app alive, and explicit deletion still releases it.
- Figure destruction releases a live app object without replacing user `DeleteFcn` code. Cleanup tolerates a figure already being destroyed and guards reentry.
- Constructor failure deletes the partly built app object and rethrows the original error. Destructors have no argument validation block.

**Details**

Figure-side callback registrations keep the app object reachable, without AppBase services. `CloseRequestFcn` decides whether to close and calls `delete(app)` on acceptance; the destructor only releases resources. A figure-bound `ObjectBeingDestroyed` listener deletes a still-valid app object. The editor manages its own figure the same way.

### Diff presentation

**Conditions to preserve**

- The two Diff panes share scroll positions. Line-ending styles compare equal, and source is shown as literal text.

**Details**

Diff Preview passes `OriginalText` and `CurrentText` to an HTML viewer without generating or validating. The viewer aligns matching lines, pairs replacements in each change block, and leaves gaps opposite unpaired lines.

### Save bytes and protected writing

**Conditions to preserve**

- Save is enabled while the published validation findings contain no errors. Reports of an earlier operation or of Preview never disable it.
- Save writes in place only after Open or Save As confirms a path; otherwise it asks for one as Save As does.
- Text is written as UTF-8 without a BOM. New documents use the host line ending; opened source keeps CRLF or LF.
- After replacement, the writer compares the file's ACL with the original and restores it if Windows added explicit rules. If it cannot restore and verify the ACL, including inheritance, it keeps the backup and reports a recovery error. Windows may still update its auto-inheritance flag.
- There is no truncate-in-place or copy-and-delete fallback.
- A failed replacement moves a displaced original back without overwriting; if the destination exists, it keeps the recovery file and reports its path. Temporary cleanup never turns a committed save into a reported failure.
- The folder must allow creating a sibling file and native replacement. Durability against power loss is outside this contract.

**Details**

`SourceWriter`, which requires Windows and .NET, creates a sibling staging file with `System.IO.FileStream`, writes the bytes, calls `Flush(true)`, and closes it. An existing file is replaced with `System.IO.File.Replace` and a sibling backup; a new file is created with the non-overwriting `System.IO.File.Move`. `SourceWriter` also offers explicit line-ending normalization.

### Saved-source checkpoints

**Conditions to preserve**

- Until its confirmation, a save changes nothing in the document except its operation reports and derived caches. It takes the published source and validation findings, and validates only the reparsed output. A canceled, rejected, or failed save therefore leaves the inputs and analysis results unchanged.
- `SavedSourceCheckpoint` verifies the component set, parent links, and known effective states before writing. Unknown values stay unknown.
- Only after a successful write does `DocumentModel.confirmSavedSource` attach the checkpoint and advance the saved history position. Text, history identity, catalog and input context, identities, and known values guard the save; no second source is generated.
- `confirmSavedSource` runs as an edit transaction. It rejects a document while an edit or another save confirmation is running, or after a failed restore, before it changes anything; it claims the document while it runs, so a listener woken by its reparse cannot start an edit; and a confirmation that fails partway restores the document.
- `OriginalText` serves the original side of Diff, not current offsets. `CurrentSourceState` keeps a publication revision separate from the history `StateId`.
- Save As rebases class identity, history patches, and setting ranges across Undo/Redo without adding an Undo step. Output normalization keeps its own saved positions and never replaces the working source.
- The rename changes the class declaration, the constructor, self types in `arguments` blocks, and the help of the class and constructor. It refuses a name that a property or function of the class has in the current source or in a source that Undo or Redo restores.
- `SavedSourceCheckpoint` renames the history before the file is written, so a history that cannot follow the new name blocks the save. The records a deletion or insertion restores move to the renamed source before or after that step and must select the same statements there. Confirming the save adopts the renamed history only while the history is still the one the checkpoint renamed.
- `SourceHistoryRebaser` must carry every source position a history entry records, and every method name that may be the constructor, which the rename also changes. A replay reads a position in the source it starts from or in the one it produces, so each field follows the rename of its own side.

**Details**

`SavedSourceCheckpoint` reparses the exact output without running it. Its value-only snapshot owns the saved settings under a fresh source version, and `ComponentMap` joins those parsed identities to the document's component identities.

## Validation and Diagnostics

**Conditions to preserve**

- `ModelValidator` checks document-wide invariants: valid unique names, one registered root, resolvable parents, allowed hierarchy, applicable properties, editable/source-backed consistency, typed values, and supported geometry.
- `PropertyBatchValidator` validates one complete candidate property state.
- An error refuses the operation that finds it: Open or Reload keeps the current document, and an edit is rejected. Save is refused for published validation errors and for errors in its own output.
- Generation reports an error only through its diagnostics. The text it returns with an error is the unchanged source or empty, depending on where it stopped, so callers check the diagnostics before they use the text.
- The diagnostics drawer, status line, generators, and tests use the same diagnostic model.
- Every validation finding names the check that produced it, and every validation run reports the checks it completed for each owner, including checks that found nothing. A skipped check is not completed.
- Publishing a run replaces only the earlier findings of the checks it completed for the same owners, and drops findings of removed components. Every other validation finding stays.
- Validation never replaces source, load, generation, or presentation findings, and reusable validation results and proofs hold validation findings only. The Open-time release warning is load evidence that `validate` reports before its findings.
- `DocumentModel.Diagnostics` is a read-only join of parts that the document holds apart: the Open-time release warning, the source findings, the validation findings, the other load findings, the latest operation's reports, and the preview reports, in that order. Each part has its own writer, so no writer can replace or erase another part.
- The source classification is a list of `SourceFinding` records. Each record keys one rule's diagnostic, region, or both by the statement occurrence, the analysis stage, and the execution site. Several rules may classify one occurrence, and a statement that initialization runs twice has a record per run. `SourceDiagnostics` and `UnknownRegions` are read-only views of the records.
- The parser and the source update of each edit publish the classification, before the edit's input revision is settled; validation, generation, and presentation never write it. Both apply the rules of `SourceClassifier`, so an edit classifies each statement as a parse of the edited text would.
- An edit classifies the edited text in the order a parse uses. The creation rules of each statement and the initialization rules of each visit form one target, and the unresolved-initialization and axes-call flags are derived from what the targets contribute.
- Parsing and editing use the same catalog of recognized factory assignments to trace initialization. Even when an assignment binds no component record, it remains a creation for tracing. It neither reports an unresolved call nor invokes a same-named method. Explicit queries with other creation offsets leave the document trace intact.
- A target takes its result from the classification before the edit only when every input its rules read then reads the same value now. The result then equals what the rules would produce. Every other target is classified again, so a statement whose text the edit left still changes its records when an input it reads changes.
- Classification keeps a *target log*: for each target, the inputs its rules read with their values, the records it produced, its contribution to the flags, and its effects on later targets. The effects are the component record it bound, the component record whose creation it ran, the axes an implicit call targets after it, and how many visits of its statement reached a created component record.
- The document keeps the target log of the classification it publishes. A failed edit restores it with the classification, and a target log made for other statement text is never reused.
- Facts of a statement or of the whole source are compared by fingerprint, so a run of targets whose facts are unchanged is checked at once. They are the text, whether the statement may create a component, how often and how certainly initialization runs it, whether it starts an unresolved call, the catalog, the method names, and the property blocks.
- State that earlier targets write reads as before while the targets keep the earlier order and no effect before them changed. A target classified again with other effects, or an earlier target that no longer runs, marks the state it writes, and a target that reads marked state compares each value it read.
- A reused target binds as the rules would. The binder finds its component record from the edited statement as whole classification asks it, and that component record must keep the identity and the attributes the rules read. A statement that bound none must still have none, and each setting it read must still be bound with the same kind, expression, and availability. Otherwise the target is classified again, so the binder rejects what it would reject.
- A target whose rules read the document beyond these inputs, such as a ColorBar searching for its axes, is always classified again.
- Values that a rule reads from one statement's text and the catalog alone, such as a creation's factory, parent, and arguments, are remembered by text in `SourceRuleMemo` for the current registries. A remembered value equals the value computed anew, so the memo changes how long classification takes, never what it decides. Values that carry a source position are not remembered.
- A statement that the edit maps or moves to an edited statement passes its occurrence identity on, whether or not it has records, so the records classification derives for it keep their keys. Save As does the same for the parse it adopts. A region keeps its statement's text as the parser records it, without the terminator.
- A statement that an edit removed and Undo or Redo brings back may receive a new occurrence identity in the classification. Setting identities are separate: history restores the recorded ones.
- An edit classifies against the records and settings it published. The edit is rejected when the document binds no record to an accepted creation, no setting to an accepted assignment visit, or fewer settings than a reviewed axes call has effects.
- Before it publishes the classification, `DocumentModel` checks the edit's grounds and rejects an edit that fails any of them. The decisions must have been made against the source text the edit publishes, and they must cover exactly the records the document holds.
- A source state that an edit prepared is published only when the document holds a classification checked for that same state, under the current catalog, with component records and settings that read to the binder as they did at the check, and with the records and classification flags the check accepted. A candidate's classification moves to the document with the state it was checked for, only when the candidate still holds the records and flags its check accepted and the document holds the source text and the records the candidate's decisions started from. A parse of the published text counts as such a check. Renames, Undo, and Redo publish under the same condition. An edit that classifies and publishes its own document does both in `publishReclassifiedSource`, with nothing between the check and the publication, so that publication does not compare the records, findings, and flags with the stamp again; every other publication of an edited state does.
- Each record before the edit is decided by its statement's state alone: a record of a deleted statement is dropped, and classification replaces every other one. `SourceLocationUpdate` records once, in order, which statement each record starts, and `resolveStatements` alone settles the states. The document checks that every statement has a settled state that agrees with the batch's map, and does not derive the states again. A statement the edit maps to no edited statement is moved when the component record or setting that owned it owns an edited statement, deleted when it had an owner that no longer exists and an edit inserting nothing covers it whole, and unmatched otherwise. An edit that moves a statement removes and inserts it, so only the owners tell a move from a deletion. The owners before the edit are those the records named when the source was published or the edit began, because an edit may remove records before it classifies. The owners after the edit are read once, when the states are settled, and are kept as the published owners of that source state.
- Classification completes every statement and visit of the edited source exactly once, including those that produce no record. A target enters the target log only where its rules end or its replay succeeds, and the check compares the log with the creation order and visits the edited analysis gives, so one skipped, classified twice, or taken for another visit of its statement fails. Every published record belongs to a statement of the edited source or to none.
- The target log holds exactly one entry for each statement and visit. Rules record finding templates and flag contributions in the target they classify and return nothing else. `SourceClassifier.assemble` composes the published records and flags from the path diagnostics and the target log alone, for a parse as for an edit, and an edit composes them only after the check accepted its target log, so no record or flag reaches publication except through a checked target.
- Load findings describe the file as read, so edits and validation keep them. The BOM notice ends when a save succeeds, because saving writes no BOM.
- Operation and preview reports are presentation data. Candidates, snapshots, history, and checks neither copy nor read them. An operation's reports replace the previous operation's. A recorded edit, Undo, or Redo ends them; a gesture that changes nothing keeps them. Whether an edit was recorded comes from the model, never from the history position, which stays when a full history drops its oldest edit. The Preview reports follow the drawn surface, as [Preview reports](#preview-reports) describes.
- Reusable validation results and proofs certify only the checks their findings answer. An edit carries checks only from a complete validation of the state it started from, and runs every check it cannot carry before its result is reused.

**Details**

Candidate validation covers dependent contracts such as limits and values, or items, item data, multiselect, and selection. It returns user-facing messages. Document validation reports `Diagnostic` objects with severity, code, component, and source span where available. Warnings can describe state that is preserved but cannot be edited or drawn.

`ModelValidator.check` computes a `ValidationResult` without publishing it: its findings, each with `Diagnostic.Check` set, and the completed checks per owner. The checks are the class name and root count for the document, and uniqueness, identity, availability, selection, registration, hierarchy, and properties for each owner. `validate` checks every owner's structure and the properties of its scope, then publishes through the document. `validateOwners` checks only the owners it names, with the same findings a full validation reports for them; with structure checks it also completes their uniqueness, identity, and hierarchy, never the class name or root count.

`ValidationResult.merge` keeps findings in the order of a full validation, so a bounded result equals a full one when nothing outside its checks changed. `combine` also keeps the earlier completed checks. Both drop the findings, and `combine` the completed checks, that a full validation of the document no longer runs, because the owner left or the check stopped applying to it; a check that a bounded run merely skipped is kept. `covers` compares the completed checks with those a full validation of the document runs.

When a document adopts a validation result, it orders the findings by its own component order and check order. Candidates may traverse the same components in hierarchy order. Findings within the same check and owner retain their order and multiplicity.

Planned validation of an edit reads the evidence its `EvaluationBaseline` carries, which exists only when the baseline was completely validated. With evidence, the changed owners repeat their owner checks, owners the evidence never covered also run their structure checks, and the evidence answers the rest. Without evidence, the edit runs a full check under the `unproven-baseline` fallback.

A property edit proven independent completes the owner's property check again and carries the rest; a callback edit or rename carries the checks whose inputs it keeps, and rejects an invalid or colliding name.

Callback edits, renames, and their Undo and Redo take the owners to check again from `EditImpact`, like any other edit. A callback edit changes no property, so an error on a component outside its impact predates it and does not reject it.

## Resources and Packaging

**Conditions to preserve**

- Reference default and value strings record API facts but are not semantic inputs. Enum normalization uses `valueContract.values`, and multiline text uses the reviewed kind and classes.
- Refreshing presentation text never changes capabilities, category order, source safety, or Preview behavior.
- The distribution keeps the relative layout of `yamada.m`, `+yamada`, and runtime resources. Only the distribution root goes on the MATLAB path; tests, tools, and documents are never runtime search folders.
- Static dependency analysis misses HTML, JavaScript, and catalog resources, so packaging uses an explicit inclusion list.
- Build manifests, candidates, and checksums are local outputs. Signing happens after acceptance and does not modify the `.mltbx`.

**Details**

Runtime resources, resolved relative to the project root:

- the newest catalog projection available to the running release, with `availability.json` giving release bounds; parsing also loads the surface projection for a variant missing from the runtime catalog;
- `resources/EditorInteractionOverlay.html`, `resources/RootResizeGuide.html`, and `resources/SourceDiffPreview.html`, loaded by `yamada`;
- `resources/NewAppTemplate.txt`, the new-app skeleton, whose leading `#` lines (including the license notice) never reach generated source; and
- `+yamada/+ui/+layoutwait/waitForFigureLayout.js`, run only in the editor-owned figure window.

Ledgers and scripts under `dev/component-data` are not runtime dependencies. The ledger is the review surface for catalog research; promotion generates the runtime catalog, and tests check that it reconstructs the audited property surfaces. Property descriptions are written by `dev/component-data/ProjectPropertyText.ps1` from API identifiers and reviewed contracts, so stale reference headings never become help text.

`dev/release/yamadaToolboxFiles.m` lists the user documents, example, runtime MATLAB files, and resources to package. `resources/toolbox.json` supplies the version and Toolbox identity. It lives under `resources` so that the installed copy can read it: `yamada.ui.ProductInfo` reads it for the About dialog and for Help links. A `.git` file or folder directly beside `yamada.m` marks a development checkout; `ProductInfo` then reads the commit from Git's files rather than starting a Git process, so About works without Git installed. `yamada.ui.UpdateCheck` is the only code that uses the network. It runs only from **Help > Check for Updates** and reads GitHub, which File Exchange mirrors with occasional delay: the latest-release API and `CHANGELOG.md` at that release's tag. Its fetcher is injectable, so tests never reach the network. The Apps gallery runs `yamada.m` directly. `buildYamadaToolbox` records input hashes and source identity, builds through the packager, and checks that inputs did not change meanwhile.

### Release boundaries

**Conditions to preserve**

- The editor needs MATLAB's JVM for UUIDs and path comparisons, and a graphical session for UI and the layout adapter. MATLAB's own files and internal modules are dependencies, never copied into the Toolbox.
- The support contract is R2023a through R2026b on Windows. Each target release is verified with the full suite; widening it needs independent validation. Catching layout-adapter errors is not a compatibility promise for other releases.
- Project MATLAB source outside the catalog runs on R2023a and later. Release-specific component facts, including default positions, live only in each release's catalog, and source does not branch on the release to reproduce them. A release without a projection uses the newest older catalog.
- A difference that cannot be catalog data stays in one adapter with a bounded fallback, and this reference records its verified releases. Current adapters: [Preview layout completion](#preview-layout-completion), the [figure host](#figure-host), [Inspector reveal](#property-transactions), the [Hierarchy context menu](#menu-and-dialog-ownership), and the custom colormap dialog, which uses a button and the desktop picker before `uicolorpicker` exists in R2024a.
- The distributed catalog is trusted product data and is never replaced by unreviewed executable definitions.

**Details**

Release-specific integration points are the undocumented `FigureActivated` event and the internals the layout library uses. The activation listener and the `icons/undo.mat` and `icons/redo.mat` loads happen during shell construction, where a failure aborts construction and cleans up.

The packager rejects a maximum release newer than the running one, so the Toolbox is built, and packaging tests run, only on R2026b. The R2026b packager adds its own `resources/extensions.json` and `resources/mpackage.json`.

Catalogs are projections of one audited ledger onto each release, as the [catalog generation guide](../dev/component-data/README.md#releases-and-projection) describes; the R2026b catalog, for example, records the new default positions of radio and toggle buttons. Features unavailable in R2023a are listed in [CONTRIBUTING.md](../CONTRIBUTING.md#matlab-release-compatibility). The `feval` calls in component and default construction invoke only approved catalog factories, never the input app's code.

## Extending the Architecture

### Add or change a component or property

**Conditions to preserve**

- Edit the audited ledger under `dev/component-data/<surface release>` and record other releases as availability ranges or overrides with evidence. Regenerate every catalog with `dev/component-data/RegenerateReleaseCatalogs.ps1`; never add inventory to `ComponentRegistry.m` or edit a generated catalog.
- Add only the allowlisted executable behavior that a new editor, validator, Preview adapter, or reset policy needs.
- Test loader failures, registry parity, parent-context projection, Inspector behavior, Preview safety, validation, and generation.

### Add an Inspector editor

**Conditions to preserve**

- Define a typed value schema and symbolic editor and validator IDs, and add them to the behavior allowlists.
- Commit through `PropertyTransaction` and the shared batch validator; never change a record from a UI callback. Keep source-backed values, and test rejected drafts, atomic history, Preview refresh, and output.
- A modal draft editor subclasses [`PropertyEditDialog`](../+yamada/+ui/+inspector/PropertyEditDialog.m) and implements only `buildContent` and `read`. The base class holds the commit function privately and owns the frame, Apply, Cancel, closing, and keeping the draft after a rejection, so a subclass cannot change the document.
- A draft that stages nothing closes without a commit. An editor that normalizes its starting value, such as the date-list and weekday editors, compares its draft with that normalized start itself.

**Details**

Put the native adapter or dialog in `+yamada/+ui/+inspector`. The list, data, Items, table, column-settings, date-list, and weekday editors are draft editors. The axes text settings dialog commits each row immediately and the colormap dialog commits one value, so neither is.

### Add an edit operation

**Conditions to preserve**

- Name the operation in `EditKind`, and run its body only through `EditTransaction.run` in a public method of `DocumentModel` or `ComponentClipboard`. Write the body in the operation class of its group, and write no rollback: the transaction restores a failed edit.
- If the operation changes the source, publish the edited source inside the body, through the publication steps the other operations use. They bind added components, write changed values, and stamp the revision, which together establish the guarantees of [Document state invariants](#document-state-invariants).
- Publish every source with a classification checked against that source and its inputs. `publishParsedSource` and `publishPlannedSource` adopt the one of their checked candidate; `publishReclassifiedSource` classifies the live document. `publishCurrentSource` refuses any other.
- Add the kind to `DocumentModel.finishAnalysisUpdate`, which refuses a kind it does not name. If a check or a policy starts to read a new input, add that input to `EditImpact`, never to the operation.
- If the user can undo the operation, record one history entry for each accepted change, with its forward and inverse patches and the source states they join. Reuse an existing format when its replay restores everything the edit changed.
- Give a new format a replay in `HistoryEdit`. If an entry records source positions or method names, add them to `SourceHistoryRebaser`, as [Saved-source checkpoints](#saved-source-checkpoints) requires.

**Details**

Not every `EditKind` changes the source or adds a history entry:

| Operation | Source publication | History |
|---|---|---|
| Undoable edit | Publishes the edited source | Adds one entry |
| Undo and Redo | Publish the replayed source | Move the history position |
| Save confirmation | Publishes a changed source only when the class name changes | Marks the saved position, and rebases the entries when the class name changes |
| Copy | None | None |

`EditTransactionTest` runs every `EditKind` member through its public method and fails for a member without a case, so add the case there. Test the operation itself with `EditAssertions`: `verifySource` compares an accepted edit with an independent parse, `verifyReplay` checks Undo and Redo of an undoable edit, and `verifyUnchanged` checks a rejection. For a new history format, also replay it after Save As under a longer class name.

### Extend source syntax

**Conditions to preserve**

- Extend the lexical and parser contract together with the ownership model. Generation must still prove exact ownership and insertion anchors before rewriting.

**Details**

A form may be parsed only to be preserved, without becoming editable.

## Verification Boundaries

**Conditions to preserve**

- Choose the `quick`, `area`, or `full` profile or a single tag of `tests/runYamadaTests.m` for the change, and run focused files while iterating.
- Known failures and unfinished capabilities belong in [ROADMAP.md](../ROADMAP.md), not here.
- Synthetic DOM events do not prove OS mouse or keyboard behavior.
- Preserved input apps live directly under `tests/fixtures/` with their notices and provenance.
- Tests that touch the model or generation run with shadow verification, which checks that every fast literal commit leaves the same result as the full path.
- A fast command does whole-document work only under a declared fallback reason. Under shadow verification, any other whole-document call fails the test.

**Details**

`yamada.validation.ShadowVerification` replays each fast literal commit of `setProperty` and `applyGridLayoutEdit` on an independent copy with every fast path off. It requires equal source, component model, validation findings, and retained effective states, and only reads the committed document. The committed findings must all be validation findings. It is on in the `full` profile, single-tag runs, `runYamadaFullTestPartition`, `area` runs that include `model` or `generation`, and with `YAMADA_SHADOW=1`.

The full path on the copy can share a defect with the fast path, so shadow verification compares the committed source classification with an independent parse of the committed text instead. The records must agree in order, stage, execution site, rule, diagnostic, and region, for every owner.

`yamada.validation.FastPathScope` marks fast commands. Whole-document work there (`AppSourceParser.parseText`, `ModelValidator.validate`, `RoundTripGenerator.generate`, `DocumentModel.preflightPropertyChanges`) needs the fallback `unproven-baseline`, `initial-source`, or `shadow-verification`; otherwise it raises `yamada:validation:FullPathInFastCommand`.

Tests are organized by boundary:

- parser and lexical tests prove static, non-evaluating recovery;
- model and transaction tests prove atomic changes and reversible history;
- loader and registry tests prove strict catalog expansion and parity;
- Inspector and editor tests build real hidden UI fixtures and delete them;
- Preview tests prove allowlisted rendering without running the input app;
- generation tests cover output, localized edits, preservation, encoding, and line endings; and
- convention tests check encoding, line endings, declarations, and license notices of project MATLAB files; documentation and type conventions are reviewed, not tested.

`FastPathScope` counts calls by reason, so a test can require that an eligible edit, with the validation the Inspector runs after it, does no whole-document work. A fallback opened inside another counts under the enclosing reason, so work inside a shadow replay counts as shadow verification. HTML overlay tests cover pointer and key dispatch through the real iframe and MATLAB bridge, plus isolated Node gesture tests. See the Testing section of [CONTRIBUTING.md](../CONTRIBUTING.md#testing) for how shadow verification failures are diagnosed.
