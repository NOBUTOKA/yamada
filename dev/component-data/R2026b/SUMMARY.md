# R2026b component ledger

For contributors maintaining the R2026b catalog, this page identifies the release inputs and commands to regenerate the runtime catalog.

| Input | Purpose |
| --- | --- |
| [`components/`](components) and [`schema.json`](schema.json) | Concrete component variants and property contracts |
| [`runtime-component-metadata.json`](runtime-component-metadata.json) | Factory construction, palette, overlay, and resize capabilities |
| [`parent-context-rules.json`](parent-context-rules.json) | Parent-dependent property surfaces |
| [`inspector-rows.json`](inspector-rows.json) | Composite Inspector row definitions |
| [`axes-setting-functions.json`](axes-setting-functions.json) | Recognized axes setting calls such as `xlim` and `axis`, and their effects |
| [`category-scope-classification.json`](category-scope-classification.json) and [`grouping-design-input.json`](grouping-design-input.json) | Reviewed grouping scope, ownership, and ordering inputs |
| [`grouping/`](grouping) | Generated grouping candidates, expansion data, and parity results in JSON |

The ledger records documented facts and runtime observations separately. The [setter-access review](SETTER_ACCESS_RUNTIME_REVIEW.json), [constructor syntax review](CONSTRUCTOR_SYNTAX_REVIEW.json), and [enum review decisions](ENUM_REVIEW_DECISIONS.json) supply reviewed evidence for those fields.

After reviewing changes to these inputs, regenerate every release catalog from the repository root with PowerShell 7:

```powershell
& ./dev/component-data/RegenerateReleaseCatalogs.ps1
```

It refreshes presentation text, projects this ledger onto each verified release, and writes their catalogs, projection reports, and the availability index. It also writes this release's grouping review artifacts back into [`grouping/`](grouping).

Inspect `grouping/JUDGMENT_CANDIDATES.json` when reviewing possible grouping changes and `grouping/EXPANSION_PARITY.json` when checking the resulting design. See the [catalog generation guide](../README.md) for the contracts and verification commands.
