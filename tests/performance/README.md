# Editor performance measurements

For contributors measuring editor changes, this guide explains how to run repeatable benchmarks and interpret their output.

The runners open a separate MATLAB process for each case and operate editor-owned fixtures; input application code and callbacks are never run.

## Before measuring

- Run from the project root in a licensed graphical MATLAB session.
- Record the baseline and candidate revisions, and use matching source trees, fixtures, and workload hashes.
- Run the checks relevant to the behavior being measured, in a different MATLAB session from the timing runs.
- Run one measurement workload at a time, keep other MATLAB processes idle, and use a new output folder for every run.

## Choosing a workload

- The default interactive workload edits a different component/property pair each time, with selection measured separately from each commit. Include mixed property paths and value kinds where the fixture allows.
- Distinct numeric fields edited once each are a valid focused workload, but they do not cover mixed property kinds.
- Repeated changes to the same property of one component are diagnostic controls for cache, reuse, or history behavior. Label them, and never report their warmed latency as ordinary editing performance.
- Compare layouts only across the matched generated cases; a different component count is not a grid-only change.

## Interactive benchmark

`runYamadaPerformance` visits a different eligible component for every ordinary property sample and records `property-selection` separately. The number of property samples is capped by the eligible targets, so use a larger fixture for more samples.

```powershell
& tests/performance/runYamadaPerformance.ps1 -Samples 4 `
    -OutputFolder testResults/performance/comparison
```

### Cases

| Case | Content |
| --- | --- |
| `absolute` | 12 labels and three panels with absolute positions |
| `flatgrid` | The same controls in three single-level grids |
| `nestedgrid` | The same controls in grids under a common outer grid |
| `gallery`, `navigation` | Optional; open preserved product fixtures and select font-capable controls |

In `gallery` and `navigation`, a property that source safety makes read-only is recorded in `excluded-operations.json` and its samples are omitted. Disabled controls are never forced through a commit.

### Options

| Option | Effect |
| --- | --- |
| `-ComponentCount` | Number of labels; the panels and grids do not change |
| `-NestedDepth` | Maximum grid ancestors in `nestedgrid` (default 2). 4 and 8 add one-cell outer grids; report the resulting grid and model counts. Other cases ignore it. |
| `-PropertyPath Text` | Edit Label `Text`, which takes the full validation path, instead of `FontSize`. Keep it apart from numeric re-edits. |
| `-Profile` | Save MATLAB profiles, excluded from elapsed-time statistics |
| `-RepeatedSelections` | Select the current target again |
| `-AlternatingSelections` | Switch between two targets, exercising Inspector rebinding |
| `-DocumentCycles` | Reopen the fixture through the unsaved-change guard with Discard |
| `-PropertyChanges` | Cycle five `FontSize` values and check each commit, recorded as `retention-property` |
| `-AlternatingPropertyChanges` | Alternate new `FontSize` settings between two font-capable siblings; with `-Profile`, also save `profile-property-multiple.mat` |
| `-EnduranceOnly` | Skip the normal selection and property samples, still measuring startup and Open; cannot be combined with `-Profile` |
| `-OperationTimeoutSeconds`, `-ProfileTimeoutSeconds`, `-CaseTimeoutSeconds` | Watchdog limits; defaults 30, 90, and 300 seconds |

`runYamadaPerformance(RenderAck=false)` measures MATLAB-only time without the HTML render acknowledgement.

```powershell
# Larger samples and endurance runs.
& tests/performance/runYamadaPerformance.ps1 -Samples 20 `
    -OutputFolder testResults/performance/distribution
& tests/performance/runYamadaPerformance.ps1 -Samples 4 `
    -RepeatedSelections 100 -AlternatingSelections 100 -DocumentCycles 5 `
    -OutputFolder testResults/performance/endurance
& tests/performance/runYamadaPerformance.ps1 -EnduranceOnly -DocumentCycles 100 `
    -OutputFolder testResults/performance/document-endurance
& tests/performance/runYamadaPerformance.ps1 -EnduranceOnly -PropertyChanges 100 `
    -OutputFolder testResults/performance/property-endurance
& tests/performance/runYamadaPerformance.ps1 -EnduranceOnly -AlternatingPropertyChanges 6 `
    -OutputFolder testResults/performance/pending-siblings

# Bound larger fixtures with one sample before increasing it.
& tests/performance/runYamadaPerformance.ps1 -ComponentCount 200 -Samples 1 `
    -OutputFolder testResults/performance/scale-200
& tests/performance/runYamadaPerformance.ps1 -Cases nestedgrid -ComponentCount 50 `
    -NestedDepth 8 -Samples 3 -Profile -OutputFolder testResults/performance/depth-8

# Label Text edits and profiles.
& tests/performance/runYamadaPerformance.ps1 -PropertyPath Text -Samples 4 `
    -OutputFolder testResults/performance/text-comparison
& tests/performance/runYamadaPerformance.ps1 -Samples 2 -Profile `
    -OutputFolder testResults/performance/profile
```

### Output

- `source-manifest.json`: target commit, working-tree status, options, timeout limits, and SHA-256 of tracked and newly added MATLAB, HTML, JSON, and runner source.
- `harness-source/`: the exact benchmark and runner sources of the run.
- `<case>/measurements.json`: every completed callback and settled sample, grouped by first target, revisit, same target, and first or warm property edit, with startup and Open apart. Summaries give count, median, and nearest-rank p95.
- `<case>/progress.jsonl`: operation boundaries, including the start of an operation that later times out. Completed samples are saved immediately.
- `<case>/resources.jsonl`: one-second samples of CPU seconds, private bytes, working set, and OS handles for the owned process and its descendants, not shared services or the GPU.
- `preview-statistics.json`: full Preview renders and incremental synchronizations after the normal property samples.
- `profile-selection.mat`, `profile-property.mat`, and `profile-property-warm.mat`: raw profiles with `-Profile`; the warm one profiles a further edit of the same component when at least two property samples completed.
- `document-lifetime.json`: snapshot identities and destruction events of documents installed by Open and reopen. It checks observed document lifetimes, not every internal allocation.
- `outcomes.json` and `<case>/matlab.log`: success, failure, or timeout, with diagnostics.

Native object and timer counts and the serialized overlay payload size are captured after timing stops. The payload size is not a count of transferred bytes.

### Reading the results

- Settled time includes pending editor layout timers and the HTML overlay's two-animation-frame acknowledgement. It measures the browser render pipeline, not when the display shows the frame. Ordinary editor use has the acknowledgement off.
- A timeout is a failure or limit observation, never a zero-duration sample or a pass. The watchdog stops only the process tree it started. For longer runs, raise the limits explicitly and report those runs apart from capped ones.
- Four samples are exploratory: they establish neither a stable p95 nor a latency guarantee. Keep each run's manifest and separate first from warm samples when combining runs.
- Profiler times do not replace latency samples, and inclusive times must not be added across parent and child calls. Do not attribute a total-time change to rendering without the matching profile.
- Repeated selections and reopenings are outside the normal latency distribution. Read their object and timer counts with the resource trends to investigate retention; process memory alone neither proves nor rules out a leak.
- Incomplete endurance cycles are partial results, not a completed endurance test.

## Value updates and insertions

`runYamadaUpdateDistribution.ps1` uses a separate synthetic fixture: three panels, the requested number of numeric edit fields, and one Label, in absolute, flat-grid, and nested-grid layouts. All declarations are typed, so ordinary insertion anchors exist.

```powershell
& tests/performance/runYamadaUpdateDistribution.ps1 -ComponentCount 12 -NestedDepth 8 -Samples 12 -Additions 6 -Profile
& tests/performance/runYamadaUpdateDistribution.ps1 -Cases flatgrid,nestedgrid -Samples 3 -Additions 2 -Trace:$true
& tests/performance/runYamadaUpdateDistribution.ps1 -Cases absolute,nestedgrid -Samples 100 -Additions 0 -Comparisons:$false
& tests/performance/runYamadaUpdateDistribution.ps1 -Samples 0 -Additions 12 -Comparisons:$false -ParentEachAddition:$false -Profile
& tests/performance/runYamadaUpdateDistribution.ps1 -Cases absolute,nestedgrid -Samples 0 -Additions 0 -Comparisons:$false -ExplicitValues:$false -AlternatingValueChanges 24 -Profile
```

| Option | Effect |
| --- | --- |
| `Samples` | Value changes to the same numeric field; repeated after insertions when positive |
| `Comparisons` | Also measure up to four Label `FontSize` and `Text` changes |
| `Additions` | Insert Labels through the Palette, with parent selection timed separately |
| `ParentEachAddition` | Default true selects the parent before each insertion; false keeps the new Label selected, measuring consecutive sibling insertion |
| `ExplicitValues` | False omits the numeric `Value` assignments, so edits insert new settings |
| `AlternatingValueChanges`, `AlternatingTargetCount` | Change fields in turn and check each commit; samples record `pendingValueOwners`, the `Value` settings not yet in the source |
| `Fit` | Default true; false uses flexible tracks only |
| `SurfaceHeight` | Default 650 pixels, with a 1000-pixel source width; keep it equal across layouts |
| `Profile` | Profile the enabled operations, excluded from ordinary distributions |
| `ProfileParentSelection` | Profile each parent selection before an addition as `profile-selection-add-parent`; default false |
| `Trace` | Default false. A 50 ms timer records when published geometry becomes unavailable and available again; use it only in separate diagnostic runs |

Each requested value and insertion count is checked, and after timing the final source is parsed and compared with the live document. A failed final audit fails the case even when earlier samples were saved.

- Samples record callback and settled time, layout poll count, native object and timer counts, history index, status, and geometry state. `grid-state.json` keeps the final grid payload.
- A rejected post-insertion edit is recorded in `rejected-operation.json` and excluded from edit latency. Keep partial results, and classify startup and harness failures separately.
- The supervisor saves hashes, its harness, progress, profiles, and resource samples. Its limits default to 300 seconds per operation, 600 per profile, and 3600 per case; the settling loop has its own 240-second limit. None of them is a latency goal.
- At very large counts, fit tracks can overflow the viewport. Report such runs as geometry stress tests, not as successful boundary reconstruction.
- The render acknowledgement belongs to the HTML overlay and can be reused when an update leaves the overlay unchanged. Report results as MATLAB, layout, and overlay completion, not as the time each native control finishes painting.

`probeYamadaGridGeometry(FixturePath=..., OutputFolder=...)` renders a fixture's controls without running the input class and rebuilds grid boundary data at several settled times. It compares measured fit and fixed sizes plus spacing with the available height, which separates a reconstruction limit from stale cached geometry.

## Source update strategy prototype

`SourceStrategyExperiment` is a detached prototype that compares two ways of updating source; it is not production code.

- Deferred mode keeps the original source and coalesced patches, and caches the emitted result until the next edit.
- Eager mode rewrites the current source and shifts its own position index after each edit.

To run it, execute `python tests/performance/prepareSourceStrategyVariants.py` from the project root. It builds two detached copies of `yamada.m` with fixtures under `testResults/performance/source-strategy-20261031`. Then run `tests/performance/runSourceStrategyComparison.ps1`, and run it again with `-Phase profiles -Profiled -Rounds 1` for call graphs. Existing output folders are never overwritten.

The harness drives real selection, Inspector edits, Preview updates, and Save on 200-field fixtures without grids, with single-level grids, and with eight nested grid levels, for 10, 50, and 100 edits. Its save path is experimental: it lacks Save As, external-change protection, and full Undo/Redo. Report these limits with any result, and before adopting a strategy, test invalid-literal atomicity and every retained source position. `writeSourceStrategyProfile` combines the per-edit profiles.
