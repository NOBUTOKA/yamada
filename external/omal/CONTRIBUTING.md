# Contributing to omal

For contributors proposing or submitting changes, this guide explains the development setup, compatibility rules, and checks required for a change.

## Before You Start

- Search existing issues for the same problem or proposal.
- Discuss new features, behavior changes, large refactorings, and expansions of the source omal reads in an issue before implementation.
- Keep each issue or change focused on one reviewable purpose.

## Reporting Bugs

Include as much of the following information as possible in a reproducible bug report:

- MATLAB release, as reported by `version("-release")`
- The shortest MATLAB source that reproduces the problem, and confirmation that MATLAB accepts it without a syntax error
- The omal call you made
- The statements, tokens, blocks, or values you expected, and what omal returned
- The complete MATLAB error message, if omal raised one

Before attaching source, make sure it does not contain secrets, personal information, or code that you are not allowed to redistribute.

## Development Environment

Development needs a supported MATLAB release, as listed in the [README](README.md#requirements), with no additional toolboxes. Project-owned MATLAB source must run on every supported release; see [MATLAB Release Compatibility](#matlab-release-compatibility). After cloning the repository, add its root to the MATLAB path:

```matlab
addpath("/path/to/omal");
```

Use the [architecture reference](doc/ARCHITECTURE.md) for how omal reads source and the conditions each part must preserve. Update it when a change affects those conditions.

## Repository Layout

| Path | Purpose |
| --- | --- |
| `+omal` | The `omal` namespace: scanner, statements, blocks, literals, and property declarations |
| `Contents.m` | Version and class summary that `help omal` and `ver` display |
| `doc/ARCHITECTURE.md` | Developer reference for how omal reads source and the conditions to preserve |
| `resources/LEXICAL_CASES.md` | Recorded lexical cases with MATLAB's observed behavior |
| `tests` | MATLAB unit tests |
| `tools/probeLexicalCases.m` | Developer tool that runs the lexical cases in MATLAB and compares the observations with the record |

Folders whose names begin with `.`, at any depth, are reserved for tool configuration and local working material. They are not project-owned source: project conventions and their checks do not apply to them, so do not place project-owned MATLAB files there.

## MATLAB Code Conventions

Project-owned MATLAB source follows the source conventions in [AGENTS.md](AGENTS.md#source-conventions). Follow the formatting of existing code, and do not include unrelated formatting or line-ending changes in a change.

## MATLAB Release Compatibility

Compatibility has two meanings in omal:

| Meaning | Requirement |
| --- | --- |
| Running | omal's own source runs on every supported release |
| Reading | omal reads source as every supported release reads it |

### Running on Every Release

- Project-owned MATLAB source must run on MATLAB R2023a and every later release. Use only functions, syntax, options, and argument validators that exist in R2023a.
- Do not branch on the running release. omal's results must not depend on the release that runs it.
- If code must still differ between releases, isolate the difference behind one adapter with a bounded fallback, gate it with `isMATLABReleaseOlderThan`, and record the verified releases in the [architecture reference](doc/ARCHITECTURE.md#release-compatibility). Do not parse `version` output or call `ver` or `verLessThan`.
- Verify MATLAB source changes on the minimum release R2023a as well as on the newest supported release.

### Reading as Every Release

- The source omal reads may target any supported release, so omal must not assume that the release running it is the release the source was written for.
- Base each reading rule on MATLAB's observed behavior, not on documentation alone. Record the case in `resources/LEXICAL_CASES.md` and run `tools/probeLexicalCases.m` on R2023a and on the newest supported release.
- The probe executes the recorded sources, so run it only on a copy of `LEXICAL_CASES.md` you trust.
- When supported releases read the same text differently, report what was found and leave the decision to the caller rather than following one release. Record the difference and the verified releases in the [architecture reference](doc/ARCHITECTURE.md#release-compatibility).
- When a new release is added to the supported range, rerun the probe on it and review every reading rule tied to a release, such as the keyword list.

### Features Unavailable in R2023a

The following items come from the MATLAB release notes for R2023b through R2026b. R2025b was a quality and stability release whose notes list no language changes. The list covers the areas that project source uses; check the release notes for any other new function before adopting it.

Dictionaries:

- Do not use `configureDictionary`, `lookup`, `insert`, or `remove` (R2023b), or `readdictionary` and `writedictionary` (R2024b).
- Instead of `configureDictionary`, create an empty typed dictionary from typed empty inputs, for example `dictionary(string([]), {})` or `dictionary(string([]), [])`. Instead of `insert`, `lookup`, and `remove`, use indexed assignment, `isKey` with indexing, and `d(key) = []`.

Classes, metaclasses, and argument validation:

- Use the `meta.*` metaclass names, such as `meta.class`, `meta.property`, `meta.method`, and `meta.package`. The `matlab.metadata.*` names start in R2024a, and `metafunction`, `namespaceFunctions`, `namespaceClasses`, and `innerNamespaces` start in R2026a. From R2024a, `?ClassName` and `meta.class.fromName` return `matlab.metadata.Class`, which is still a `meta.class`; test with `isa(value, "meta.class")` and never compare `class(?ClassName)` with a string.
- Do not read `GetMethod` or `SetMethod` handles from metaclass property objects; this warns from R2026a and will error for non-dynamic properties.
- `?ClassName` access lists, such as `methods (Access = ?omal.SourceStatement)`, behave the same in all supported releases.
- In a constructor `arguments` block, R2023a `.?ClassName` name-value arguments do not accept properties with `SetAccess = immutable`; that support starts in R2024a. Declare such options explicitly.
- Do not use the validators `mustBeSparse` (R2023b), `mustBeMatrix`, `mustBeRow`, or `mustBeColumn` (R2024b), `mustBeBetween` (R2025a), `mustBeSorted` (R2026a), or `mustBeScalar` and `mustBeVectorOrEmpty` (R2026b), and do not pass multiple type names to `mustBeUnderlyingType` (R2024a). Use size constraints such as `(1, :)` or validators that exist in R2023a.
- From R2026a, comparison and sign validators such as `mustBePositive`, `mustBeInteger`, and `mustBeGreaterThan` also accept nonnumeric input. Add `mustBeNumeric` or `mustBeReal` when the argument must be numeric.
- Do not use `matlab.lang.WeakReference` or the `WeakHandle` property attribute (R2024b), the custom element serialization mixins (R2024b), `createArray` (R2024a), `onCleanup` cancellation or `matlab.lang.Workspace` (R2025a), or `matlabProcessID` (R2025a).
- Give enumeration-typed properties and `matlab.mixin.Scalar`-typed properties an explicit default value. Their implicit defaults changed in R2024b and R2026a.

General language behavior:

- Pass only scalar operands to the colon operator, for example `1:numel(values)`. Nonscalar operands warn from R2024a and error from R2025a.
- Do not depend on the orientation of the result after deleting elements with an all-false logical index; from R2026b it is a row vector.
- Do not call `min` or `max` with a character array as the second input; it errors from R2024b.

Testing:

- Do not use `TestSuite.fromNamespace`, `CodeCoveragePlugin.forNamespace`, or the `IncludingInnerNamespaces` and `IncludeInnerNamespaces` options (R2024a); the earlier package-named forms still work. Do not use `TestRunner.withDefaultPlugins` (R2025a).
- Pass logical values to the `runtests` option `UseParallel`; the text values `"off"`, `"auto"`, and `"on"` start in R2026b.

## Testing

Prefer small tests of behavior; avoid assertions that constrain replaceable implementation details.

Add a test when it protects a behavior that matters to a documented contract, an invariant, or a fixed defect against a concrete failure mode that existing tests do not adequately detect. Do not add tests that only confirm the code just written or duplicate existing coverage.

Begin each new test with two comment lines immediately before its declaration: `Guarantee:` states the property it protects, and `Failure mode:` names the concrete defect that would break it. Tests that check the same failure mode may share one pair. The comment explains why the test is needed, not how the implementation works.

```matlab
% Guarantee: a comma or semicolon outside brackets ends a statement.
% Failure mode: "if x, y, end" is read as one statement, so its block never closes.
function separatorsSplitStatements(testCase)
```

### Test Admission

Apply these rules when adding a test and when reviewing existing tests. A test that fails one of them is not added, or is removed, unless the maintainer has approved it as an exception, naming the test and the reason. An approved exception is kept within the scope of that approval.

- **Reachable failure modes only.** The failure mode must be reachable from a public method or from input source. Do not add a test whose failure requires private state or a direct assignment that no public method performs. When a test needs such a state, review the code that handles it: remove that code, or make the state unrepresentable through access restrictions or documented preconditions.
- **No mirrored implementation or data.** Do not compare internal tables, such as the keyword list, or internal routing verbatim, because such a test fails on every intentional edit and detects nothing else. Reviewed records of MATLAB behavior, such as `resources/LEXICAL_CASES.md`, are contracts and remain allowed.
- **No duplicate guarantees.** Do not add a test whose failure mode an existing test already detects. Before adding a test, search `tests` for the public entry point it exercises, such as `splitStatements` or `SourceBlocks.analyze`. If a test exercises the same entry point, extend it with a case or state in the new comment what the new test detects that it does not. If no test exercises it, no reference is needed.
- **Scratch checks stay local.** Checks written to observe behavior while developing are not regression tests. Commit a test only when it satisfies the rules above.
- **Documented exceptions.** Record an approved exception in the same comment block as the test's `Guarantee:` and `Failure mode:` lines: start a line with `Admission exception:`, name the rule the test violates, and explain why it is kept. The MATLAB help immediately after the declaration still starts with the method name. A change that adds an exception, designates an existing test as one for the first time, or widens an existing exception names it in its commit message.

### Running Tests

From the repository root, run all tests with:

```matlab
addpath(pwd);
results = runtests("tests");
assertSuccess(results);
```

To run one test file:

```matlab
results = runtests("tests/SourceBlocksTest.m");
assertSuccess(results);
```

Before each commit, run the tests that cover the changed code. Run all tests on R2023a and on the newest supported release when a change affects MATLAB source.

## License

Accepted contributions are distributed under the same GNU General Public License version 3 or later (`GPL-3.0-or-later`) as the project. Make sure you have the right to provide your contribution under this license.
